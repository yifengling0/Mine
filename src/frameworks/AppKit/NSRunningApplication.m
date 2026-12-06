/* SPDX-License-Identifier: MIT */
#import <AppKit/NSRunningApplication.h>
#import <AppKit/NSApplication.h>
#include <mach/machine.h>
#include <mine/app_discovery.h>
#include <string.h>
@interface NSRunningApplication ()
- (instancetype)mineInit:(pid_t)pid bundle:(NSBundle *)bundle;
@end
typedef struct {
    NSString *identifier;
    int wantedPID;
    NSMutableArray *apps;
} Lookup;
static int collect(const char *path, int pid, void *p) {
    Lookup *q = p;
    if (q->wantedPID && q->wantedPID != pid)
        return 0;
    NSString *name = [NSFileManager.defaultManager stringWithFileSystemRepresentation:path
                                                                               length:strlen(path)];
    NSBundle *bundle = [NSBundle bundleWithPath:name];
    if (q->identifier && ![q->identifier isEqual:bundle.bundleIdentifier])
        return 0;
    NSRunningApplication *app = [[[NSRunningApplication alloc] mineInit:pid
                                                                 bundle:bundle] autorelease];
    if (app)
        [q->apps addObject:app];
    return q->wantedPID != 0;
}
@implementation NSRunningApplication {
    NSBundle *_bundle;
    uint64_t _start;
}
- (instancetype)mineInit:(pid_t)pid bundle:(NSBundle *)bundle {
    if ((self = [super init])) {
        _start = mine_app_start_ticks(pid);
        if (!_start) {
            [self release];
            return nil;
        }
        _processIdentifier = pid;
        _bundle = [bundle retain];
    }
    return self;
}
+ (NSRunningApplication *)currentApplication {
    static NSRunningApplication *current;
    @synchronized(self) {
        if (!current)
            current = [[self alloc] mineInit:NSProcessInfo.processInfo.processIdentifier
                                      bundle:NSBundle.mainBundle];
        return current;
    }
}
+ (NSRunningApplication *)runningApplicationWithProcessIdentifier:(pid_t)pid {
    if (pid <= 0)
        return nil;
    if (pid == NSProcessInfo.processInfo.processIdentifier)
        return self.currentApplication;
    Lookup q = {nil, pid, [NSMutableArray array]};
    mine_visit_running_apps(collect, &q);
    return q.apps.firstObject;
}
+ (NSArray *)runningApplicationsWithBundleIdentifier:(NSString *)identifier {
    if (!identifier.length)
        return @[];
    Lookup q = {identifier, 0, [NSMutableArray array]};
    mine_visit_running_apps(collect, &q);
    return [[q.apps copy] autorelease];
}
+ (NSArray *)mineRunningApplications {
    Lookup q = {nil, 0, [NSMutableArray array]};
    mine_visit_running_apps(collect, &q);
    return [[q.apps copy] autorelease];
}
- (NSString *)bundleIdentifier {
    return _bundle.bundleIdentifier;
}
- (NSString *)localizedName {
    return [_bundle objectForInfoDictionaryKey:@"CFBundleDisplayName"] ?: [_bundle objectForInfoDictionaryKey:@"CFBundleName"] ?: _bundle.executablePath.lastPathComponent;
}
- (NSURL *)bundleURL {
    return _bundle.bundleURL;
}
- (NSURL *)executableURL {
    return _bundle.executableURL;
}
- (NSInteger)executableArchitecture {
    if (_processIdentifier != NSProcessInfo.processInfo.processIdentifier) return 0;
#if defined(__aarch64__)
    return CPU_TYPE_ARM64;
#elif defined(__x86_64__)
    return CPU_TYPE_X86_64;
#else
    return 0;
#endif
}
- (BOOL)isTerminated {
    return mine_app_start_ticks(_processIdentifier) != _start;
}
- (BOOL)isActive {
    if (_processIdentifier == NSProcessInfo.processInfo.processIdentifier) {
        return NSApp ? [NSApp isActive] : YES;
    }
    return NO;
}
- (BOOL)isHidden {
    if (_processIdentifier == NSProcessInfo.processInfo.processIdentifier) {
        return NSApp ? [NSApp isHidden] : NO;
    }
    return NO;
}
- (BOOL)isFinishedLaunching {
    return _processIdentifier == NSProcessInfo.processInfo.processIdentifier;
}
- (BOOL)ownsMenuBar {
    return [self isActive];
}
- (NSApplicationActivationPolicy)activationPolicy {
    if (_processIdentifier == NSProcessInfo.processInfo.processIdentifier && NSApp) {
        return [NSApp activationPolicy];
    }
    return NSApplicationActivationPolicyRegular;
}
- (BOOL)hide {
    if (_processIdentifier == NSProcessInfo.processInfo.processIdentifier && NSApp) {
        [NSApp hide:nil];
        return YES;
    }
    return NO;
}
- (BOOL)unhide {
    if (_processIdentifier == NSProcessInfo.processInfo.processIdentifier && NSApp) {
        [NSApp unhide:nil];
        return YES;
    }
    return NO;
}
- (BOOL)activateWithOptions:(NSUInteger)options {
    if (_processIdentifier == NSProcessInfo.processInfo.processIdentifier && NSApp) {
        [NSApp activateIgnoringOtherApps:(options & 2) != 0];
        return YES;
    }
    return NO;
}
- (BOOL)terminate { return NO; }
- (BOOL)forceTerminate { return NO; }
- (BOOL)isEqual:(id)other {
    if (![other isKindOfClass:NSRunningApplication.class])
        return NO;
    NSRunningApplication *app = other;
    return _start == app->_start && _processIdentifier == app.processIdentifier;
}
- (NSUInteger)hash {
    return _processIdentifier ^ (NSUInteger)_start;
}
- (void)dealloc {
    [_bundle release];
    [super dealloc];
}
@end
