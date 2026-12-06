/* SPDX-License-Identifier: MIT */
#import "FoundationPrivate.h"
#include <Block.h>
#import <Foundation/NSDictionary.h>
#import <Foundation/NSThread.h>
#include <errno.h>
#import <objc/message.h>
#include <pthread.h>
#include <stdlib.h>
#include <time.h>

@interface NSThread ()
- (instancetype)mineInitWithPthread:(pthread_t)thread;
- (void)mineClearPthread;
- (void)mineRun;
@end

static pthread_once_t threadOnce = PTHREAD_ONCE_INIT;
static pthread_key_t threadKey;
static NSThread *mainThreadObject;
static void releaseThread(void *object) {
    NSThread *thread = object;
    [thread mineClearPthread];
    [thread release];
}
static void initializeThreads(void) {
    if (pthread_key_create(&threadKey, releaseThread))
        abort();
    mainThreadObject = [[NSThread alloc] mineInitWithPthread:pthread_main_thread_np()];
}

static double threadPriority(pthread_t thread) {
    struct sched_param param;
    int policy;
    if (!thread || pthread_getschedparam(thread, &policy, &param))
        return 0.5;
    int minimum = sched_get_priority_min(policy);
    int maximum = sched_get_priority_max(policy);
    if (maximum <= minimum)
        return 0.5;
    double priority = (double)(param.sched_priority - minimum) / (maximum - minimum);
    return priority < 0 ? 0 : priority > 1 ? 1 : priority;
}

static BOOL setThreadPriority(pthread_t thread, double priority) {
    struct sched_param param;
    int policy;
    if (!thread || !(priority >= 0 && priority <= 1) ||
        pthread_getschedparam(thread, &policy, &param))
        return NO;
    int minimum = sched_get_priority_min(policy);
    int maximum = sched_get_priority_max(policy);
    if (maximum <= minimum)
        return NO;
    param.sched_priority = minimum + (int)(priority * (maximum - minimum) + 0.5);
    return pthread_setschedparam(thread, policy, &param) == 0;
}

static void *invokeThread(void *pointer) {
    NSThread *thread = pointer;
    // The pthread key owns the retain from start and releases it at exit.
    if (pthread_setspecific(threadKey, thread)) {
        releaseThread(thread);
        return NULL;
    }
    @autoreleasepool {
        [thread mineRun];
    }
    return NULL;
}
@implementation NSThread {
    NSMutableDictionary *_dictionary;
    pthread_t _pthread;
    NSString *_name;
    id _target, _argument;
    SEL _selector;
    void (^_block)(void);
    BOOL _started, _finished, _cancelled;
}
- (instancetype)mineInitWithPthread:(pthread_t)thread {
    if ((self = [super init])) {
        _pthread = thread;
        _started = YES;
    }
    return self;
}
- (instancetype)initWithTarget:(id)target selector:(SEL)selector object:(id)argument {
    if (!target || !selector)
        mineRaise(NSInvalidArgumentException, @"Thread requires a target and selector");
    if ((self = [super init])) {
        _target = [target retain];
        _selector = selector;
        _argument = [argument retain];
    }
    return self;
}
- (instancetype)initWithBlock:(void (^)(void))block {
    if (!block) mineRaise(NSInvalidArgumentException, @"Thread requires a block");
    if ((self = [super init])) _block = Block_copy(block);
    return self;
}
- (void)start {
    pthread_once(&threadOnce, initializeThreads);
    @synchronized(self) {
        if (_started || _finished)
            mineRaise(NSInternalInconsistencyException, @"Thread has already started or finished");
        if (_cancelled) {
            _finished = YES;
            return;
        }
        pthread_attr_t attr;
        int error = pthread_attr_init(&attr);
        if (!error) {
            error = pthread_attr_setdetachstate(&attr, PTHREAD_CREATE_DETACHED);
            if (!error) {
                [self retain];
                error = pthread_create(&_pthread, &attr, invokeThread, self);
                if (error) [self release];
            }
            pthread_attr_destroy(&attr);
        }
        if (error) mineRaise(NSInternalInconsistencyException, @"Could not create detached thread");
        _started = YES;
    }
}
- (void)mineRun {
    NSString *name = self.name;
    if (name) pthread_setname_np(name.UTF8String);
    [self main];
}
- (void)main {
    if (_block) _block();
    else if (_target) ((void (*)(id, SEL, id))objc_msgSend)(_target, _selector, _argument);
}
- (void)mineClearPthread {
    id target, argument;
    void (^block)(void);
    @synchronized(self) {
        _pthread = NULL;
        _finished = YES;
        target = _target;
        argument = _argument;
        block = _block;
        _target = nil;
        _argument = nil;
        _block = nil;
    }
    [target release];
    [argument release];
    if (block) Block_release(block);
}
- (void)cancel { @synchronized(self) { _cancelled = YES; } }
- (BOOL)isCancelled { @synchronized(self) { return _cancelled; } }
- (BOOL)isExecuting { @synchronized(self) { return _started && !_finished; } }
- (BOOL)isFinished { @synchronized(self) { return _finished; } }
- (NSString *)name { @synchronized(self) { return [[_name retain] autorelease]; } }
- (void)setName:(NSString *)name {
    @synchronized(self) {
        NSString *previous = _name;
        _name = [name copy];
        [previous release];
        if (_pthread && pthread_equal(_pthread, pthread_self())) pthread_setname_np(_name ? _name.UTF8String : "");
    }
}
- (NSMutableDictionary *)threadDictionary {
    @synchronized(self) {
        if (!_dictionary)
            _dictionary = [NSMutableDictionary new];
        return _dictionary;
    }
}
- (void)dealloc {
    [_dictionary release];
    [_name release];
    [_target release];
    [_argument release];
    if (_block) Block_release(_block);
    [super dealloc];
}
+ (NSThread *)mainThread {
    pthread_once(&threadOnce, initializeThreads);
    return mainThreadObject;
}
+ (NSThread *)currentThread {
    pthread_once(&threadOnce, initializeThreads);
    if (pthread_main_np())
        return mainThreadObject;
    NSThread *thread = pthread_getspecific(threadKey);
    if (!thread) {
        thread = [[NSThread alloc] mineInitWithPthread:pthread_self()];
        if (pthread_setspecific(threadKey, thread)) {
            [thread release];
            abort();
        }
    }
    return thread;
}
+ (double)threadPriority {
    return threadPriority(pthread_self());
}
+ (BOOL)setThreadPriority:(double)priority {
    return setThreadPriority(pthread_self(), priority);
}
- (double)threadPriority {
    @synchronized(self) {
        return threadPriority(_pthread);
    }
}
- (void)setThreadPriority:(double)priority {
    @synchronized(self) {
        setThreadPriority(_pthread, priority);
    }
}
+ (BOOL)isMainThread {
    return pthread_main_np() ? YES : NO;
}
- (BOOL)isMainThread {
    return self == [NSThread mainThread];
}
+ (BOOL)isMultiThreaded {
    return pthread_is_threaded_np() ? YES : NO;
}
+ (void)detachNewThreadSelector:(SEL)selector toTarget:(id)target withObject:(id)argument {
    NSThread *thread = [[NSThread alloc] initWithTarget:target selector:selector object:argument];
    @try { [thread start]; }
    @finally { [thread release]; }
}
+ (void)detachNewThreadWithBlock:(void (^)(void))block {
    NSThread *thread = [[NSThread alloc] initWithBlock:block];
    @try { [thread start]; }
    @finally { [thread release]; }
}
+ (void)sleepForTimeInterval:(double)seconds {
    while (seconds > 0) {
        double portion = seconds < 86400.0 ? seconds : 86400.0;
        long whole = (long)portion;
        struct timespec delay = {whole, (long)((portion - (double)whole) * 1.0e9)};
        while (nanosleep(&delay, &delay))
            if (errno != EINTR)
                return;
        seconds -= portion;
    }
}
@end
