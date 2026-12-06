/* SPDX-License-Identifier: MIT */
#import "FoundationPrivate.h"
#import <Foundation/NSPathUtilities.h>
#import <Foundation/NSProcessInfo.h>
#import <Foundation/NSUUID.h>
#import <Foundation/NSNotification.h>
#include <dispatch/dispatch.h>
#include <crt_externs.h>
#include <libkern/OSThermalNotification.h>
#include <mine/thermal.h>
#include <notify.h>
#include <mine/task_abi.h>
#include <mine/guest_identity.h>
#include <mine/power_abi.h>
#include <IOKit/pwr_mgt/IOPMLib.h>
#include <string.h>
#include <sys/sysctl.h>
#include <time.h>
#include <unistd.h>

NSNotificationName const NSProcessInfoThermalStateDidChangeNotification =
    @"NSProcessInfoThermalStateDidChangeNotification";

@interface MineProcessActivity : NSObject
- (instancetype)initWithOptions:(NSActivityOptions)options reason:(NSString *)reason;
- (void)end;
@end
@implementation MineProcessActivity {
    uint32_t _idleAssertion, _displayAssertion;
}
- (instancetype)initWithOptions:(NSActivityOptions)options reason:(NSString *)reason {
    if ((self = [super init])) {
        if (options & NSActivityIdleSystemSleepDisabled)
            mine_power_create(MINE_POWER_IDLE, kIOPMAssertionLevelOn, reason.UTF8String, &_idleAssertion);
        if (options & NSActivityIdleDisplaySleepDisabled)
            mine_power_create(MINE_POWER_DISPLAY, kIOPMAssertionLevelOn, reason.UTF8String, &_displayAssertion);
    }
    return self;
}
- (void)end {
    @synchronized(self) {
        if (_idleAssertion) mine_power_release(_idleAssertion);
        if (_displayAssertion) mine_power_release(_displayAssertion);
        _idleAssertion = _displayAssertion = 0;
    }
}
- (void)dealloc {
    [self end];
    [super dealloc];
}
@end

static NSProcessInfoThermalState thermalStateForPressure(uint64_t pressure) {
    switch (pressure) {
    case kOSThermalPressureLevelNominal: return NSProcessInfoThermalStateNominal;
    case kOSThermalPressureLevelModerate: return NSProcessInfoThermalStateFair;
    case kOSThermalPressureLevelHeavy: return NSProcessInfoThermalStateSerious;
    default: return NSProcessInfoThermalStateCritical;
    }
}
@interface NSProcessInfo (MineThermal)
- (void)mineThermalStateChanged:(NSProcessInfoThermalState)value;
@end
@implementation NSProcessInfo {
    NSString *_processName;
    NSArray *_arguments;
    int _thermalNotifyToken;
    NSProcessInfoThermalState _lastThermalState;
}
+ (NSProcessInfo *)processInfo {
    static NSProcessInfo *instance;
    @synchronized(NSProcessInfo.class) {
        if (!instance)
            instance = [NSProcessInfo new];
        return instance;
    }
}
- (id<NSObject>)beginActivityWithOptions:(NSActivityOptions)options reason:(NSString *)reason {
    if (![reason isKindOfClass:NSString.class] || !reason.length)
        mineRaise(NSInvalidArgumentException, @"A process activity requires a nonempty reason");
    return [[[MineProcessActivity alloc] initWithOptions:options reason:reason] autorelease];
}
- (void)endActivity:(id<NSObject>)activity {
    if ([(id)activity isKindOfClass:MineProcessActivity.class]) [(MineProcessActivity *)activity end];
}
- (void)performActivityWithOptions:(NSActivityOptions)options reason:(NSString *)reason
                        usingBlock:(void (^)(void))block {
    if (!block) mineRaise(NSInvalidArgumentException, @"A process activity requires a block");
    id<NSObject> activity = [self beginActivityWithOptions:options reason:reason];
    @try {
        block();
    } @finally {
        [self endActivity:activity];
    }
}
- (instancetype)init {
    if ((self = [super init])) {
        _thermalNotifyToken = NOTIFY_TOKEN_INVALID;
        int count = *_NSGetArgc();
        char **args = *_NSGetArgv();
        NSMutableArray *list = [NSMutableArray arrayWithCapacity:count];
        for (int i = 0; i < count; i++) {
            NSString *s = [NSString stringWithUTF8String:args[i]];
            [list addObject:s ?: @""];
        }
        _arguments = [list copy];
        _processName = [[(NSString *)list.firstObject lastPathComponent] copy];
    }
    return self;
}
- (NSArray *)arguments {
    return _arguments;
}
- (NSString *)processName {
    @synchronized(self) {
        return [[_processName retain] autorelease];
    }
}
- (void)setProcessName:(NSString *)name {
    @synchronized(self) {
        NSString *old = _processName;
        _processName = [name copy];
        [old release];
    }
}
- (NSDictionary *)environment {
    // The bridge takes a complete snapshot while holding libSystem's environment lock.
    size_t bytes = mine_task_environment(NULL, 0);
    if (!bytes)
        return @{};
    char *buffer = NULL;
    for (;;) {
        buffer = mineAlloc(bytes, 1);
        size_t size = mine_task_environment(buffer, bytes);
        if (size <= bytes) {
            bytes = size;
            break;
        }
        free(buffer);
        bytes = size;
    }
    NSMutableDictionary *env = [NSMutableDictionary dictionary];
    @try {
        for (size_t offset = 0; offset < bytes;) {
            const char *s = buffer + offset;
            size_t n = strlen(s);
            offset += n + 1;
            const char *equals = strchr(s, '=');
            if (!equals || equals == s)
                continue;
            NSString *key = [[[NSString alloc] initWithBytes:s
                                                      length:equals - s
                                                    encoding:NSUTF8StringEncoding] autorelease],
                     *value = [NSString stringWithUTF8String:equals + 1];
            if (key && value)
                [env setObject:value forKey:key];
        }
    } @finally {
        free(buffer);
    }
    return [[env copy] autorelease];
}
- (int)processIdentifier {
    return getpid();
}
- (NSUInteger)processorCount {
    // Darwin reports the number of schedulable logical CPUs here (hw.ncpu /
    // hw.logicalcpu). The physical core count is a different key and must not
    // be published, because activeProcessorCount can exceed physical cores on
    // an SMT host.
    size_t size = sizeof(uint32_t);
    uint32_t cpus = 0;
    if (sysctlbyname("hw.logicalcpu", &cpus, &size, NULL, 0) == 0 && cpus)
        return cpus;
    size = sizeof(uint32_t);
    if (sysctlbyname("hw.ncpu", &cpus, &size, NULL, 0) == 0 && cpus)
        return cpus;
    long n = sysconf(_SC_NPROCESSORS_CONF);
    return n > 0 ? (NSUInteger)n : 1;
}
- (NSUInteger)activeProcessorCount {
    size_t size = sizeof(uint32_t);
    uint32_t cores = 0;
    NSUInteger active = 0;
    if (sysctlbyname("hw.logicalcpu", &cores, &size, NULL, 0) == 0 && cores)
        active = cores;
    else {
        long n = sysconf(_SC_NPROCESSORS_ONLN);
        active = n > 0 ? (NSUInteger)n : 1;
    }
    // activeProcessorCount is never larger than processorCount.
    NSUInteger total = self.processorCount;
    return active > total ? total : active;
}
- (unsigned long long)physicalMemory {
    return mine_task_physical_memory();
}
- (NSTimeInterval)systemUptime {
    return clock_gettime_nsec_np(CLOCK_UPTIME_RAW) / 1e9;
}
- (NSProcessInfoThermalState)thermalState {
    uint64_t pressure;
    BOOL available = mine_read_thermal_pressure(&pressure);
    @synchronized(self) {
        NSProcessInfoThermalState value = available ? thermalStateForPressure(pressure) : _lastThermalState;
        if (_thermalNotifyToken == NOTIFY_TOKEN_INVALID) {
            _lastThermalState = value;
            __weak NSProcessInfo *owner = self;
            notify_register_dispatch(kOSThermalNotificationPressureLevelName, &_thermalNotifyToken,
                dispatch_get_main_queue(), ^(int token) {
                    uint64_t updated;
                    if (!notify_get_state(token, &updated)) [owner mineThermalStateChanged:thermalStateForPressure(updated)];
                });
        }
        return value;
    }
}
- (void)mineThermalStateChanged:(NSProcessInfoThermalState)value {
    @synchronized(self) {
        if (value == _lastThermalState) return;
        _lastThermalState = value;
    }
    [NSNotificationCenter.defaultCenter
        postNotificationName:NSProcessInfoThermalStateDidChangeNotification object:self];
}
- (NSString *)hostName {
    char name[256];
    return gethostname(name, sizeof(name)) == 0 ? [NSString stringWithUTF8String:name] : nil;
}
- (NSString *)globallyUniqueString {
    return NSUUID.UUID.UUIDString;
}
- (NSUInteger)operatingSystem {
    return NSMACHOperatingSystem;
}
- (NSString *)operatingSystemName {
    return @"NSMACHOperatingSystem";
}
- (NSOperatingSystemVersion)operatingSystemVersion {
    const struct mine_guest_identity *p=mine_guest_identity_profile();
    return (NSOperatingSystemVersion){p->mac_major,p->mac_minor,p->mac_patch};
}
- (NSString *)operatingSystemVersionString {
    const struct mine_guest_identity *p=mine_guest_identity_profile();
    return [NSString stringWithFormat:@"Version %u.%u.%u (Mine)",p->mac_major,p->mac_minor,p->mac_patch];
}
- (BOOL)isOperatingSystemAtLeastVersion:(NSOperatingSystemVersion)v {
    NSOperatingSystemVersion current = self.operatingSystemVersion;
    if (v.majorVersion != current.majorVersion)
        return current.majorVersion > v.majorVersion;
    if (v.minorVersion != current.minorVersion)
        return current.minorVersion > v.minorVersion;
    return current.patchVersion >= v.patchVersion;
}
- (void)dealloc {
    if (_thermalNotifyToken != NOTIFY_TOKEN_INVALID) notify_cancel(_thermalNotifyToken);
    [_processName release];
    [_arguments release];
    [super dealloc];
}
@end
