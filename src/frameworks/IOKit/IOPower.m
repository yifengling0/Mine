/* SPDX-License-Identifier: MIT */
#import <Foundation/Foundation.h>
#include <IOKit/pwr_mgt/IOPMLib.h>
#include <IOKit/IOMessage.h>
#include <IOKit/ps/IOPowerSources.h>
#include <IOKit/ps/IOPSKeys.h>
#include <dispatch/dispatch.h>
#include <mine/power_abi.h>
#include <errno.h>
#include <fcntl.h>
#include <stdlib.h>
#include <unistd.h>
const CFStringRef kIOPMAssertionTypeNoDisplaySleep=(CFStringRef)@"NoDisplaySleepAssertion";
const CFStringRef kIOPMAssertionTypeNoIdleSleep=(CFStringRef)@"NoIdleSleepAssertion";
const CFStringRef kIOPMAssertionTypePreventSystemSleep=(CFStringRef)@"PreventSystemSleep";
const CFStringRef kIOPMAssertionTypePreventUserIdleDisplaySleep=(CFStringRef)@"PreventUserIdleDisplaySleep";
const CFStringRef kIOPMAssertionTypePreventUserIdleSystemSleep=(CFStringRef)@"PreventUserIdleSystemSleep";
static BOOL string(CFStringRef value) { return [(id)value isKindOfClass:NSString.class]; }
static NSMutableDictionary<NSNumber *, NSDictionary *> *assertionProperties;

IOReturn IOPMAssertionCreateWithName(CFStringRef type,IOPMAssertionLevel level,CFStringRef name,IOPMAssertionID *out) {
    if(!out)return kIOReturnBadArgument;
    *out=0;
    if(!string(type) || !string(name) || [(NSString *)name length]>128 ||
       (level!=kIOPMAssertionLevelOff && level!=kIOPMAssertionLevelOn))return kIOReturnBadArgument;
    uint32_t kind;
    if([(id)type isEqual:(id)kIOPMAssertionTypeNoDisplaySleep] || [(id)type isEqual:(id)kIOPMAssertionTypePreventUserIdleDisplaySleep])kind=MINE_POWER_DISPLAY;
    else if([(id)type isEqual:(id)kIOPMAssertionTypeNoIdleSleep] || [(id)type isEqual:(id)kIOPMAssertionTypePreventUserIdleSystemSleep])kind=MINE_POWER_IDLE;
    else if([(id)type isEqual:(id)kIOPMAssertionTypePreventSystemSleep])kind=MINE_POWER_SLEEP;
    else return kIOReturnUnsupported;
    @autoreleasepool {
        NSString *assertionName = [[(NSString *)name copy] autorelease];
        NSString *assertionType = [[(NSString *)type copy] autorelease];
        IOReturn result = mine_power_create(kind, level, assertionName.UTF8String, out);
        if (result) return result;
        NSDictionary *properties = @{
            (id)kIOPMAssertionNameKey: assertionName,
            (id)kIOPMAssertionTypeKey: assertionType,
            (id)kIOPMAssertionLevelKey: @(level),
            @"AssertId": @(*out),
        };
        @synchronized(NSProcessInfo.class) {
            if (!assertionProperties) assertionProperties = [NSMutableDictionary new];
            assertionProperties[@(*out)] = properties;
        }
        return kIOReturnSuccess;
    }
}

IOReturn IOPMAssertionRelease(IOPMAssertionID assertion) {
    IOReturn result = mine_power_release(assertion);
    if (!result) {
        @autoreleasepool {
            @synchronized(NSProcessInfo.class) {
                [assertionProperties removeObjectForKey:@(assertion)];
            }
        }
    }
    return result;
}

CFDictionaryRef IOPMAssertionCopyProperties(IOPMAssertionID assertion) {
    @autoreleasepool {
        @synchronized(NSProcessInfo.class) {
            return (CFDictionaryRef)[assertionProperties[@(assertion)] retain];
        }
    }
}

IOReturn IOPMCopyAssertionsByProcess(CFDictionaryRef *output) {
    if (!output) return kIOReturnBadArgument;
    @autoreleasepool {
        NSMutableArray *active = [NSMutableArray array];
        @synchronized(NSProcessInfo.class) {
            for (NSDictionary *properties in assertionProperties.allValues) {
                if ([properties[(id)kIOPMAssertionLevelKey] unsignedIntValue] == kIOPMAssertionLevelOn)
                    [active addObject:properties];
            }
        }
        *output = (CFDictionaryRef)[(active.count ? @{@(getpid()): [[active copy] autorelease]} : @{}) copy];
        return kIOReturnSuccess;
    }
}
IOReturn IOPMAssertionDeclareUserActivity(CFStringRef name,IOPMUserActiveType user,IOPMAssertionID *inout) {
    if(!inout || !string(name) || [(NSString *)name length]>128 ||
       (user!=kIOPMUserActiveLocal && user!=kIOPMUserActiveRemote))return kIOReturnBadArgument;
    return mine_power_activity([(NSString *)name UTF8String],user,inout);
}
CFTimeInterval IOPSGetTimeRemainingEstimate(void) { return mine_power_time_remaining(); }

CFDictionaryRef IOPSCopyExternalPowerAdapterDetails(void) {
    @autoreleasepool {
        struct mine_power_adapter adapter = {-1, -1};
        if (mine_power_external_adapter(&adapter) != 1) return NULL;
        NSMutableDictionary *details = [NSMutableDictionary dictionary];
        if (adapter.watts >= 0) details[@kIOPSPowerAdapterWattsKey] = @(adapter.watts);
        if (adapter.milliamps >= 0) details[@kIOPSPowerAdapterCurrentKey] = @(adapter.milliamps);
        return (CFDictionaryRef)[details copy];
    }
}

static unsigned long readFrequency(NSString *path) {
    int fd = open(path.fileSystemRepresentation, O_RDONLY | O_CLOEXEC);
    if (fd < 0) return 0;
    char text[48];
    ssize_t length;
    do { length = read(fd, text, sizeof(text) - 1); } while (length < 0 && errno == EINTR);
    close(fd);
    if (length <= 0 || text[0] < '0' || text[0] > '9') return 0;
    text[length] = 0;
    char *end;
    errno = 0;
    unsigned long frequency = strtoul(text, &end, 10);
    return !errno && (!*end || *end == '\n') ? frequency : 0;
}
IOReturn IOPMCopyCPUPowerStatus(CFDictionaryRef *output) {
    if (!output) return kIOReturnBadArgument;
    *output = NULL;
    @autoreleasepool {
        NSMutableDictionary *limits = [NSMutableDictionary dictionary];
        long available = sysconf(_SC_NPROCESSORS_ONLN);
        if (available > 0) limits[@kIOPMCPUPowerLimitProcessorCountKey] = @(available);
        NSString *root = @"/sys/devices/system/cpu/cpufreq";
        NSInteger limit = -1;
        for (NSString *entry in [NSFileManager.defaultManager contentsOfDirectoryAtPath:root error:NULL]) {
            if (![entry hasPrefix:@"policy"]) continue;
            NSString *policy = [root stringByAppendingPathComponent:entry];
            unsigned long maximum = readFrequency([policy stringByAppendingPathComponent:@"cpuinfo_max_freq"]);
            unsigned long allowed = readFrequency([policy stringByAppendingPathComponent:@"scaling_max_freq"]);
            if (!maximum || !allowed) continue;
            NSInteger percentage = allowed >= maximum ? 100 : (NSInteger)(100.0 * allowed / maximum);
            if (limit < 0 || percentage < limit) limit = percentage;
        }
        if (limit >= 0) limits[@kIOPMCPUPowerLimitProcessorSpeedKey] = @(limit);
        if (!limits.count) return kIOReturnNotFound;
        *output = (CFDictionaryRef)[limits copy];
        return kIOReturnSuccess;
    }
}

@interface MinePowerSourceInfo : NSObject {
  @public
    NSArray *descriptions;
}
@end
@implementation MinePowerSourceInfo
- (void)dealloc {
    [descriptions release];
    [super dealloc];
}
@end

CFTypeRef IOPSCopyPowerSourcesInfo(void) {
    @autoreleasepool {
        int count = mine_power_sources(NULL, 0), available = 0;
        if (count < 0) return NULL;
        struct mine_power_source *sources = NULL;
        for (;;) {
            if (count > available) {
                void *updated = realloc(sources, (size_t)count * sizeof(*sources));
                if (!updated) { free(sources); return NULL; }
                sources = updated;
                available = count;
            }
            count = mine_power_sources(sources, available);
            if (count <= available) break;
        }
        if (count < 0) { free(sources); return NULL; }
        NSMutableArray *entries = [NSMutableArray arrayWithCapacity:count];
        @try {
            for (int i = 0; i < count; ++i) {
                const struct mine_power_source *source = sources + i;
                NSString *name = [NSString stringWithUTF8String:source->name];
                if (!name) continue;
                BOOL battery = source->type == MINE_POWER_SOURCE_BATTERY;
                NSMutableDictionary *entry = [NSMutableDictionary dictionaryWithDictionary:@{
                    @kIOPSNameKey: name,
                    @kIOPSTypeKey: battery ? @kIOPSInternalBatteryType : @kIOPSUPSType,
                    @kIOPSIsPresentKey: (id)(source->flags & MINE_POWER_SOURCE_PRESENT ? kCFBooleanTrue : kCFBooleanFalse),
                }];
                if (!(source->flags & MINE_POWER_SUPPLY_UNKNOWN))
                    entry[@kIOPSPowerSourceStateKey] = source->flags & MINE_POWER_SOURCE_AC ? @kIOPSACPowerValue : @kIOPSBatteryPowerValue;
                if (!(source->flags & MINE_POWER_CHARGING_UNKNOWN))
                    entry[@kIOPSIsChargingKey] = (id)(source->flags & MINE_POWER_SOURCE_CHARGING ? kCFBooleanTrue : kCFBooleanFalse);
                if (battery) entry[@kIOPSTransportTypeKey] = @kIOPSInternalType;
                if (source->capacity >= 0) {
                    entry[@kIOPSCurrentCapacityKey] = @(source->capacity);
                    entry[@kIOPSMaxCapacityKey] = @100;
                }
                if (source->empty_minutes >= 0) entry[@kIOPSTimeToEmptyKey] = @(source->empty_minutes);
                if (source->full_minutes >= 0) entry[@kIOPSTimeToFullChargeKey] = @(source->full_minutes);
                if (source->voltage_mv >= 0) entry[@kIOPSVoltageKey] = @(source->voltage_mv);
                [entries addObject:[[entry copy] autorelease]];
            }
        } @finally { free(sources); }
        MinePowerSourceInfo *info = [MinePowerSourceInfo new];
        info->descriptions = [entries copy];
        return (CFTypeRef)info;
    }
}
CFArrayRef IOPSCopyPowerSourcesList(CFTypeRef value) {
    MinePowerSourceInfo *info = (id)value;
    return [info isKindOfClass:MinePowerSourceInfo.class] ? (CFArrayRef)[info->descriptions copy] : NULL;
}
CFStringRef IOPSGetProvidingPowerSourceType(CFTypeRef snapshot) {
    @autoreleasepool {
        MinePowerSourceInfo *info = (id)snapshot;
        if (!info) info = [(id)IOPSCopyPowerSourcesInfo() autorelease];
        CFStringRef provider = CFSTR(kIOPSACPowerValue);
        if (![info isKindOfClass:MinePowerSourceInfo.class]) return provider;
        for (NSDictionary *source in info->descriptions) {
            if (![source[@kIOPSIsPresentKey] boolValue] ||
                ![source[@kIOPSPowerSourceStateKey] isEqual:@kIOPSBatteryPowerValue]) continue;
            if ([source[@kIOPSTypeKey] isEqual:@kIOPSUPSType]) return CFSTR(kIOPSUPSPowerValue);
            provider = CFSTR(kIOPSBatteryPowerValue);
        }
        return provider;
    }
}
CFDictionaryRef IOPSGetPowerSourceDescription(CFTypeRef value, CFTypeRef handle) {
    MinePowerSourceInfo *info = (id)value;
    if (![info isKindOfClass:MinePowerSourceInfo.class]) return NULL;
    for (id entry in info->descriptions)
        if (entry == (id)handle) return (CFDictionaryRef)entry;
    return NULL;
}

@interface MinePowerSourceNotification : NSObject {
  @public
    IOPowerSourceCallbackType callback;
    void *context;
    __weak id source;
    NSMapTable *loops;
    dispatch_source_t events;
    IOServiceInterestCallback interest;
    io_connect_t connection;
    io_object_t notifier;
    NSMutableData *sleepChanges;
}
- (void)powerChanged;
- (void)collectSleepChanges;
- (void)stop;
- (void)deliver;
@end
@implementation MinePowerSourceNotification
- (void)powerChanged {
    @synchronized(self) {
        id owner = source;
        if (!owner || !loops.count) return;
        CFRunLoopSourceSignal((CFRunLoopSourceRef)owner);
        for (id loop in loops)
            CFRunLoopWakeUp((CFRunLoopRef)loop);
    }
}
- (void)stop {
    @synchronized(self) {
        if (events) {
            const struct mine_sleep_change *items = sleepChanges.bytes;
            for (size_t i = 0; i < sleepChanges.length / sizeof(*items); ++i)
                if (items[i].state == MINE_SLEEP_PREPARING)
                    mine_power_sleep_acknowledge(connection, items[i].token);
            dispatch_source_cancel(events);
            dispatch_release(events);
            events = NULL;
            [sleepChanges setLength:0];
        }
    }
}
- (void)deliver {
    if (!interest) {
        callback(context);
        return;
    }
    NSData *changes;
    @synchronized(self) {
        if (!events || !sleepChanges.length) return;
        changes = [sleepChanges copy];
        [sleepChanges setLength:0];
    }
    const struct mine_sleep_change *items = changes.bytes;
    @try {
        for (size_t i = 0; i < changes.length / sizeof(*items); ++i) {
            struct mine_sleep_change change = items[i];
            @synchronized(self) {
                if (!events) {
                    if (change.state == MINE_SLEEP_PREPARING)
                        mine_power_sleep_acknowledge(connection, change.token);
                    continue;
                }
            }
            if (change.state == MINE_SLEEP_PREPARING)
                interest(context, connection, kIOMessageSystemWillSleep, (void *)change.token);
            else if (change.state == MINE_SLEEP_RESUMED)
                interest(context, connection, kIOMessageSystemHasPoweredOn, NULL);
        }
    } @finally {
        [changes release];
    }
}
- (void)collectSleepChanges {
    struct mine_sleep_change change;
    while (mine_power_sleep_read(notifier, &change)) {
        @synchronized(self) {
            if (events && loops.count) {
                [sleepChanges appendBytes:&change length:sizeof(change)];
                [self powerChanged];
            } else if (change.state == MINE_SLEEP_PREPARING)
                mine_power_sleep_acknowledge(connection, change.token);
        }
    }
}
- (void)dealloc {
    [self stop];
    [sleepChanges release];
    [loops release];
    [super dealloc];
}
@end
static const void *retainNotification(const void *info) { return [(id)info retain]; }
static void releaseNotification(const void *info) { [(id)info release]; }
static void scheduleNotification(void *info, CFRunLoopRef loop, CFStringRef mode) {
    (void)mode;
    MinePowerSourceNotification *watch = info;
    @synchronized(watch) {
        NSUInteger count = [[watch->loops objectForKey:(id)loop] unsignedIntegerValue];
        [watch->loops setObject:@(count + 1) forKey:(id)loop];
    }
}
static void cancelNotification(void *info, CFRunLoopRef loop, CFStringRef mode) {
    (void)mode;
    MinePowerSourceNotification *watch = info;
    @synchronized(watch) {
        NSUInteger count = [[watch->loops objectForKey:(id)loop] unsignedIntegerValue];
        if (count > 1) [watch->loops setObject:@(count - 1) forKey:(id)loop];
        else [watch->loops removeObjectForKey:(id)loop];
    }
}
static void deliverNotification(void *info) {
    [(MinePowerSourceNotification *)info deliver];
}
static CFRunLoopSourceRef makePowerSource(MinePowerSourceNotification *watch) {
    watch->loops = [[NSMapTable alloc] initWithKeyOptions:NSMapTableWeakMemory | NSMapTableObjectPointerPersonality
                                           valueOptions:NSMapTableStrongMemory capacity:1];
    CFRunLoopSourceContext sourceContext = {0, watch, retainNotification, releaseNotification,
        NULL, NULL, NULL, scheduleNotification, cancelNotification, deliverNotification};
    CFRunLoopSourceRef source = CFRunLoopSourceCreate(NULL, 0, &sourceContext);
    watch->source = (id)source;
    return source;
}
CFRunLoopSourceRef IOPSNotificationCreateRunLoopSource(IOPowerSourceCallbackType callback, void *context) {
    if (!callback) return NULL;
    int fd = mine_power_watch_open();
    if (fd < 0) return NULL;
    dispatch_source_t events = dispatch_source_create(DISPATCH_SOURCE_TYPE_READ, fd, 0,
        dispatch_get_global_queue(DISPATCH_QUEUE_PRIORITY_DEFAULT, 0));
    if (!events) { close(fd); return NULL; }
    MinePowerSourceNotification *watch = [MinePowerSourceNotification new];
    watch->callback = callback;
    watch->context = context;
    watch->events = events;
    CFRunLoopSourceRef source = makePowerSource(watch);
    __weak MinePowerSourceNotification *owner = watch;
    dispatch_source_set_event_handler(events, ^{
        @autoreleasepool {
            if (mine_power_watch_drain(fd) > 0) {
                MinePowerSourceNotification *current = [owner retain];
                [current powerChanged];
                [current release];
            }
        }
    });
    dispatch_source_set_cancel_handler(events, ^{ close(fd); });
    dispatch_resume(events);
    [watch release];
    return source;
}

struct IONotificationPort {
    CFRunLoopSourceRef source;
    MinePowerSourceNotification *watch;
};
static NSMutableDictionary *sleepRegistrations;

io_connect_t IORegisterForSystemPower(void *context, IONotificationPortRef *out,
    IOServiceInterestCallback callback, io_object_t *notifier) {
    if (out) *out = NULL;
    if (notifier) *notifier = IO_OBJECT_NULL;
    if (!out || !notifier || !callback) return IO_OBJECT_NULL;
    IONotificationPortRef port = calloc(1, sizeof(*port));
    if (!port) return IO_OBJECT_NULL;
    MinePowerSourceNotification *watch = [MinePowerSourceNotification new];
    int fd = -1;
    if (mine_power_sleep_open(&watch->connection, &watch->notifier, &fd) != kIOReturnSuccess) {
        [watch release];
        free(port);
        return IO_OBJECT_NULL;
    }
    watch->interest = callback;
    watch->context = context;
    watch->sleepChanges = [NSMutableData new];
    port->watch = watch;
    port->source = makePowerSource(watch);
    dispatch_source_t events = dispatch_source_create(DISPATCH_SOURCE_TYPE_READ, fd, 0,
        dispatch_get_global_queue(DISPATCH_QUEUE_PRIORITY_DEFAULT, 0));
    if (!port->source || !events) {
        if (events) { dispatch_activate(events); dispatch_release(events); }
        close(fd);
        mine_power_sleep_deregister(watch->notifier);
        IOServiceClose(watch->connection);
        IONotificationPortDestroy(port);
        return IO_OBJECT_NULL;
    }
    watch->events = events;
    __weak MinePowerSourceNotification *owner = watch;
    dispatch_source_set_event_handler(events, ^{
        @autoreleasepool { [owner collectSleepChanges]; }
    });
    dispatch_source_set_cancel_handler(events, ^{ close(fd); });
    @synchronized(MinePowerSourceNotification.class) {
        if (!sleepRegistrations) sleepRegistrations = [NSMutableDictionary new];
        [sleepRegistrations setObject:watch forKey:@(watch->notifier)];
    }
    dispatch_activate(events);
    *out = port;
    *notifier = watch->notifier;
    return watch->connection;
}
CFRunLoopSourceRef IONotificationPortGetRunLoopSource(IONotificationPortRef port) {
    return port ? port->source : NULL;
}
void IONotificationPortDestroy(IONotificationPortRef port) {
    if (!port) return;
    [port->watch stop];
    if (port->source) {
        CFRunLoopSourceInvalidate(port->source);
        CFRelease(port->source);
    }
    [port->watch release];
    free(port);
}
IOReturn IODeregisterForSystemPower(io_object_t *notifier) {
    if (!notifier || !*notifier) return kIOReturnBadArgument;
    @synchronized(MinePowerSourceNotification.class) {
        NSNumber *key = @(*notifier);
        MinePowerSourceNotification *watch = [sleepRegistrations objectForKey:key];
        [watch stop];
        IOReturn result = mine_power_sleep_deregister(*notifier);
        if (result) return result;
        [sleepRegistrations removeObjectForKey:key];
        *notifier = IO_OBJECT_NULL;
        return kIOReturnSuccess;
    }
}
IOReturn IOAllowPowerChange(io_connect_t connection, intptr_t token) {
    return mine_power_sleep_acknowledge(connection, (uintptr_t)token);
}
IOReturn IOCancelPowerChange(io_connect_t connection, intptr_t token) {
    return connection && token ? kIOReturnUnsupported : kIOReturnBadArgument;
}
