/* SPDX-License-Identifier: MIT */
#import "FoundationPrivate.h"
#include <Block.h>
#import <Foundation/NSFileManager.h>
#import <Foundation/NSPathUtilities.h>
#import <Foundation/NSProcessInfo.h>
#import <Foundation/NSTask.h>
#import <Foundation/NSThread.h>
#include <dispatch/dispatch.h>
#include <errno.h>
#include <mine/task_abi.h>
#include <signal.h>
#include <unistd.h>
#include <vector>
NSNotificationName const NSTaskDidTerminateNotification = @"NSTaskDidTerminateNotification";
static const char *argument(NSString *s) {
    if (![s isKindOfClass:NSString.class] || !s.fileSystemRepresentation)
        mineRaise(NSInvalidArgumentException, @"Task arguments must be strings without NUL");
    return s.UTF8String;
}
@implementation NSTask {
    mine_task_process _child;
    dispatch_group_t _finished;
    BOOL _launched, _running;
    int _status, _signal;
    NSQualityOfService _qualityOfService;
    void (^_completion)(NSTask *);
    NSString *_launchPath, *_currentDirectoryPath;
    NSArray *_arguments;
    NSDictionary *_environment;
    id _standardInput, _standardOutput, _standardError;
}
- (instancetype)init {
    if ((self = [super init])) {
        _finished = dispatch_group_create();
        _arguments = [@[] copy];
        _qualityOfService = NSQualityOfServiceDefault;
        _child = {0, 0, -1, -1};
    }
    return self;
}
- (void)mineConfigurable {
    if (_launched)
        mineRaise(NSInvalidArgumentException, @"Task has already launched");
}
- (NSQualityOfService)qualityOfService {
    @synchronized(self) {
        return _qualityOfService;
    }
}
- (void)setQualityOfService:(NSQualityOfService)quality {
    @synchronized(self) {
        [self mineConfigurable];
        switch (quality) {
        case NSQualityOfServiceDefault:
        case NSQualityOfServiceUserInteractive:
        case NSQualityOfServiceUserInitiated:
        case NSQualityOfServiceUtility:
        case NSQualityOfServiceBackground:
            _qualityOfService = quality;
            return;
        }
        mineRaise(NSInvalidArgumentException, @"Invalid task quality of service");
    }
}
#define TASK_PROP(T, get, Name, storage, method)                                                   \
    -(T)get {                                                                                      \
        @synchronized(self) {                                                                      \
            return [[storage retain] autorelease];                                                 \
        }                                                                                          \
    }                                                                                              \
    -(void)set##Name : (T)v {                                                                      \
        @synchronized(self) {                                                                      \
            [self mineConfigurable];                                                               \
            T old = storage;                                                                       \
            storage = [v method];                                                                  \
            [old release];                                                                         \
        }                                                                                          \
    }
TASK_PROP(NSString *, launchPath, LaunchPath, _launchPath, copy)
    TASK_PROP(NSArray *, arguments, Arguments, _arguments, copy)
        TASK_PROP(id, standardInput, StandardInput, _standardInput, retain)
            TASK_PROP(id, standardOutput, StandardOutput, _standardOutput, retain)
                TASK_PROP(id, standardError, StandardError, _standardError, retain)
#undef TASK_PROP
    - (NSString *)currentDirectoryPath {
    @synchronized(self) {
        return [[_currentDirectoryPath retain] autorelease]
                   ?: NSFileManager.defaultManager.currentDirectoryPath;
    }
}
- (void)setCurrentDirectoryPath:(NSString *)s {
    @synchronized(self) {
        [self mineConfigurable];
        NSString *old = _currentDirectoryPath;
        _currentDirectoryPath = [s copy];
        [old release];
    }
}
- (NSDictionary *)environment {
    @synchronized(self) {
        return [[_environment retain] autorelease] ?: NSProcessInfo.processInfo.environment;
    }
}
- (void)setEnvironment:(NSDictionary *)v {
    @synchronized(self) {
        [self mineConfigurable];
        NSDictionary *old = _environment;
        _environment = [v copy];
        [old release];
    }
}
- (NSURL *)executableURL {
    NSString *s = self.launchPath;
    return s ? [NSURL fileURLWithPath:s isDirectory:NO] : nil;
}
- (void)setExecutableURL:(NSURL *)u {
    if (u && !u.fileURL)
        mineRaise(NSInvalidArgumentException, @"Expected a file executable URL");
    self.launchPath = u.path;
}
- (NSURL *)currentDirectoryURL {
    return [NSURL fileURLWithPath:self.currentDirectoryPath isDirectory:YES];
}
- (void)setCurrentDirectoryURL:(NSURL *)u {
    if (u && !u.fileURL)
        mineRaise(NSInvalidArgumentException, @"Expected a file directory URL");
    self.currentDirectoryPath = u.path;
}
- (void)setTerminationHandler:(void (^)(NSTask *))b {
    @synchronized(self) {
        void (^old)(NSTask *) = _completion;
        _completion = b ? Block_copy(b) : (void (^)(NSTask *))nil;
        if (old)
            Block_release(old);
    }
}
- (void (^)(NSTask *))terminationHandler {
    @synchronized(self) {
        return _completion ? (void (^)(NSTask *))[(id)Block_copy(_completion) autorelease]
                           : (void (^)(NSTask *))nil;
    }
}
- (void)mineReap {
    int32_t status = 0, signaled = 0;
    int err = mine_task_wait(_child, &status, &signaled);
    void (^handler)(NSTask *) = NULL;
    @synchronized(self) {
        _running = NO;
        _status = err ? -1 : status;
        _signal = signaled;
        if (_child.signal_fd >= 0) {
            close(_child.signal_fd);
            _child.signal_fd = -1;
        }
        handler = _completion ? Block_copy(_completion) : (void (^)(NSTask *))nil;
        dispatch_group_leave(_finished);
    }
    @try {
        if (handler)
            handler(self);
        [NSNotificationCenter.defaultCenter postNotificationName:NSTaskDidTerminateNotification
                                                          object:self];
    } @finally {
        if (handler)
            Block_release(handler);
    }
}
- (BOOL)mineLaunchAndReturnError:(NSError **)error serviceSignals:(BOOL)serviceSignals {
    NSMutableArray *closeAfter = [NSMutableArray array];
    @synchronized(self) {
        [self mineConfigurable];
        if (!_launchPath.length) {
            mineFileError(error, _launchPath, ENOENT, NO);
            return NO;
        }
        const char *path = argument(_launchPath),
                   *cwd = _currentDirectoryPath ? argument(_currentDirectoryPath) : NULL;
        std::vector<const char *> args{path}, env;
        NSMutableArray *entries = [NSMutableArray array];
        for (NSString *s in _arguments)
            args.push_back(argument(s));
        args.push_back(NULL);
        NSDictionary *environment = self.environment;
        for (NSString *key in environment) {
            argument(key);
            NSString *value = environment[key];
            argument(value);
            if (!key.length || [key containsString:@"="])
                mineRaise(NSInvalidArgumentException, @"Invalid task environment key");
            NSString *entry = [NSString stringWithFormat:@"%@=%@", key, value];
            [entries addObject:entry];
            env.push_back(entry.UTF8String);
        }
        env.push_back(NULL);
        id io[] = {_standardInput, _standardOutput, _standardError};
        int32_t fds[] = {-1, -1, -1};
        for (unsigned i = 0; i < 3; i++) {
            id h = io[i];
            if ([h isKindOfClass:NSPipe.class]) {
                h = i ? [h fileHandleForWriting] : [h fileHandleForReading];
                if (![closeAfter containsObject:h])
                    [closeAfter addObject:h];
            }
            if (h) {
                if (![h isKindOfClass:NSFileHandle.class])
                    mineRaise(NSInvalidArgumentException, @"Expected a pipe or file handle");
                fds[i] = [h fileDescriptor];
            }
        }
        int err = serviceSignals ? mine_task_launch_service(path, args.data(), env.data(), cwd, fds, &_child)
                                 : mine_task_launch(path, args.data(), env.data(), cwd, fds, &_child);
        if (err) {
            mineFileError(error, _launchPath, err, NO);
            return NO;
        }
        _running = _launched = YES;
        dispatch_group_enter(_finished);
    }
    @try {
        for (NSFileHandle *h in closeAfter)
            [h closeFile];
    } @finally {
        @try {
            [NSThread detachNewThreadWithBlock:^{
              [self mineReap];
            }];
        } @catch (id problem) {
            [self mineReap];
        }
    }
    return YES;
}
- (BOOL)launchAndReturnError:(NSError **)error {
    return [self mineLaunchAndReturnError:error serviceSignals:NO];
}
- (BOOL)mineLaunchApplicationServiceAndReturnError:(NSError **)error {
    return [self mineLaunchAndReturnError:error serviceSignals:YES];
}
- (void)launch {
    NSError *e = nil;
    if (![self launchAndReturnError:&e])
        mineRaise(NSInvalidArgumentException, e.localizedDescription);
}
+ (NSTask *)launchedTaskWithLaunchPath:(NSString *)path arguments:(NSArray *)args {
    NSTask *task = [[[self alloc] init] autorelease];
    task.launchPath = path;
    task.arguments = args;
    [task launch];
    return task;
}
+ (NSTask *)launchedTaskWithExecutableURL:(NSURL *)u
                                arguments:(NSArray *)args
                                    error:(NSError **)e
                       terminationHandler:(void (^)(NSTask *))b {
    NSTask *task = [[[self alloc] init] autorelease];
    task.executableURL = u;
    task.arguments = args;
    task.terminationHandler = b;
    return [task launchAndReturnError:e] ? task : nil;
}
- (int)processIdentifier {
    @synchronized(self) {
        return _child.process;
    }
}
- (BOOL)isRunning {
    @synchronized(self) {
        return _running;
    }
}
- (void)mineEnded {
    if (!_launched || _running)
        mineRaise(NSInvalidArgumentException, @"Task has not terminated");
}
- (int)terminationStatus {
    @synchronized(self) {
        [self mineEnded];
        return _status;
    }
}
- (NSTaskTerminationReason)terminationReason {
    @synchronized(self) {
        [self mineEnded];
        return _signal ? NSTaskTerminationReasonUncaughtSignal : NSTaskTerminationReasonExit;
    }
}
- (void)waitUntilExit {
    @synchronized(self) {
        if (!_launched)
            mineRaise(NSInvalidArgumentException, @"Task has not launched");
    }
    dispatch_group_wait(_finished, DISPATCH_TIME_FOREVER);
}
- (BOOL)mineSignal:(int)s {
    @synchronized(self) {
        return _running && mine_task_signal(_child, s) == 0;
    }
}
- (void)terminate {
    [self mineSignal:SIGTERM];
}
- (void)interrupt {
    [self mineSignal:SIGINT];
}
- (BOOL)suspend {
    return [self mineSignal:SIGSTOP];
}
- (BOOL)resume {
    return [self mineSignal:SIGCONT];
}
- (void)dealloc {
    [_launchPath release];
    [_arguments release];
    [_currentDirectoryPath release];
    [_environment release];
    [_standardInput release];
    [_standardOutput release];
    [_standardError release];
    if (_completion)
        Block_release(_completion);
    if (_finished)
        dispatch_release(_finished);
    [super dealloc];
}
@end
