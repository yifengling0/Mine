/* SPDX-License-Identifier: MIT -- local CF callbacks and distributed IPC. */
#import <Foundation/Foundation.h>
#include <CoreFoundation/CFNotificationCenter.h>
#include <notify.h>
@class MineCFNotificationCenter;

typedef enum { MineLocal, MineDistributed, MineDarwin } MineDelivery;

@interface MineCFNotificationRegistration : NSObject {
@public
    const void *observer;
    const void *localSender;
    CFNotificationCallback callback;
    NSString *name, *sender;
    __weak MineCFNotificationCenter *center;
    BOOL active;
    int token;
}
- (void)receive:(NSNotification *)note;
@end

@interface MineCFNotificationCenter : NSObject {
@public
    MineDelivery delivery;
    NSDistributedNotificationCenter *backend;
    NSMutableArray *registrations;
}
- (instancetype)initWithDelivery:(MineDelivery)kind;
@end

@implementation MineCFNotificationCenter
- (instancetype)initWithDelivery:(MineDelivery)kind {
    if ((self = [super init])) {
        delivery = kind;
        if (delivery == MineDistributed) {
            backend = [[NSDistributedNotificationCenter defaultCenter] retain];
            if (!backend) {
                [self release];
                return nil;
            }
        }
        registrations = [NSMutableArray new];
    }
    return self;
}
- (void)dealloc {
    for (MineCFNotificationRegistration *registration in registrations) {
        registration->active = NO;
        if (registration->token != NOTIFY_TOKEN_INVALID) notify_cancel(registration->token);
        [backend removeObserver:registration];
    }
    [registrations release];
    [backend release];
    [super dealloc];
}
@end

@implementation MineCFNotificationRegistration
- (void)receive:(NSNotification *)note {
    MineCFNotificationCenter *owner = center;
    if (active && owner)
        callback((CFNotificationCenterRef)owner, (void *)observer, (CFNotificationName)note.name,
                 (const void *)note.object, (CFDictionaryRef)note.userInfo);
}
- (void)dealloc {
    [name release];
    [sender release];
    [super dealloc];
}
@end

static void invalid(NSString *reason) {
    @throw [NSException exceptionWithName:NSInvalidArgumentException reason:reason userInfo:nil];
}

static MineCFNotificationCenter *checked(CFNotificationCenterRef center) {
    if (!center || ![(id)center isKindOfClass:MineCFNotificationCenter.class])
        invalid(@"A CF notification center is required");
    return (MineCFNotificationCenter *)center;
}

static void checkFilter(MineCFNotificationCenter *center, CFNotificationName name, const void *object) {
    if (name && ![(id)name isKindOfClass:NSString.class])
        invalid(@"Notifications require a string name");
    if (center->delivery == MineDistributed && object && ![(id)object isKindOfClass:NSString.class])
        invalid(@"Distributed notifications require string objects");
}

static CFNotificationCenterRef sharedCenter(MineDelivery delivery) {
    @autoreleasepool {
        static MineCFNotificationCenter *centers[3];
        @synchronized (MineCFNotificationCenter.class) {
            if (!centers[delivery])
                centers[delivery] = [[MineCFNotificationCenter alloc] initWithDelivery:delivery];
            return (CFNotificationCenterRef)centers[delivery];
        }
    }
}

CFTypeID CFNotificationCenterGetTypeID(void) {
    return (CFTypeID)MineCFNotificationCenter.class;
}

CFNotificationCenterRef CFNotificationCenterGetLocalCenter(void) {
    return sharedCenter(MineLocal);
}

CFNotificationCenterRef CFNotificationCenterGetDarwinNotifyCenter(void) {
    return sharedCenter(MineDarwin);
}

CFNotificationCenterRef CFNotificationCenterGetDistributedCenter(void) {
    return sharedCenter(MineDistributed);
}

void CFNotificationCenterAddObserver(CFNotificationCenterRef value, const void *observer,
                                    CFNotificationCallback callback, CFStringRef name,
                                    const void *object, CFNotificationSuspensionBehavior behavior) {
    @autoreleasepool {
        MineCFNotificationCenter *center = checked(value);
        checkFilter(center, name, object);
        if (center->delivery == MineDarwin && !name) return;
        if (!callback || (center->delivery == MineDistributed && (behavior < 1 || behavior > 4)))
            invalid(@"A notification callback and valid suspension behavior are required");
        MineCFNotificationRegistration *registration = [MineCFNotificationRegistration new];
        registration->observer = observer;
        registration->callback = callback;
        registration->name = [(NSString *)name copy];
        registration->center = center;
        registration->active = YES;
        registration->token = NOTIFY_TOKEN_INVALID;
        if (center->delivery == MineLocal)
            registration->localSender = object;
        else if (center->delivery == MineDistributed)
            registration->sender = [(NSString *)object copy];
        @try {
            @synchronized (center) {
                if (center->delivery == MineDarwin) {
                    uint32_t status = notify_register_dispatch(registration->name.UTF8String,
                        &registration->token, dispatch_get_main_queue(), ^(int token) {
                            @synchronized (center) {
                                if (!registration->active) return;
                            }
                            callback(value, (void *)observer, (CFNotificationName)registration->name, NULL, NULL);
                        });
                    if (status != NOTIFY_STATUS_OK) return;
                }
                [center->backend addObserver:registration selector:@selector(receive:)
                    name:registration->name object:registration->sender
                    suspensionBehavior:(NSNotificationSuspensionBehavior)behavior];
                [center->registrations addObject:registration];
            }
        } @finally {
            [registration release];
        }
    }
}

void CFNotificationCenterRemoveObserver(CFNotificationCenterRef value, const void *observer,
                                       CFNotificationName name, const void *object) {
    @autoreleasepool {
        MineCFNotificationCenter *center = checked(value);
        checkFilter(center, name, object);
        @synchronized (center) {
            for (MineCFNotificationRegistration *registration in [[center->registrations copy] autorelease]) {
                if (registration->observer != observer || (name && ![registration->name isEqual:(id)name]))
                    continue;
                if (object && center->delivery != MineDarwin && (center->delivery == MineLocal ? registration->localSender != object
                                            : ![registration->sender isEqual:(id)object]))
                    continue;
                registration->active = NO;
                if (registration->token != NOTIFY_TOKEN_INVALID) notify_cancel(registration->token);
                [center->backend removeObserver:registration];
                [center->registrations removeObjectIdenticalTo:registration];
            }
        }
    }
}

void CFNotificationCenterRemoveEveryObserver(CFNotificationCenterRef center, const void *observer) {
    CFNotificationCenterRemoveObserver(center, observer, NULL, NULL);
}

static void postLocal(MineCFNotificationCenter *center, CFNotificationName name,
                      const void *object, CFDictionaryRef info) {
    NSArray *snapshot;
    @synchronized (center) {
        snapshot = [center->registrations copy];
    }
    NSString *heldName = [(NSString *)name retain];
    NSDictionary *heldInfo = [(NSDictionary *)info retain];
    @try {
        for (MineCFNotificationRegistration *registration in snapshot) {
            BOOL deliver;
            @synchronized (center) {
                deliver = registration->active &&
                    (!registration->name || [registration->name isEqual:heldName]) &&
                    (!registration->localSender || registration->localSender == object);
            }
            if (deliver)
                registration->callback((CFNotificationCenterRef)center, (void *)registration->observer,
                                       (CFNotificationName)heldName, object, (CFDictionaryRef)heldInfo);
        }
    } @finally {
        [heldInfo release];
        [heldName release];
        [snapshot release];
    }
}

void CFNotificationCenterPostNotificationWithOptions(CFNotificationCenterRef value, CFNotificationName name,
                                                     const void *object, CFDictionaryRef info, CFOptionFlags options) {
    @autoreleasepool {
        MineCFNotificationCenter *center = checked(value);
        checkFilter(center, name, object);
        if (!name || (center->delivery != MineDarwin && (options & ~(CFOptionFlags)3)))
            invalid(@"A notification name and supported delivery options are required");
        if (center->delivery == MineDarwin)
            notify_post([(NSString *)name UTF8String]);
        else if (center->delivery == MineLocal)
            postLocal(center, name, object, info);
        else
            [center->backend postNotificationName:(NSString *)name object:(NSString *)object
                userInfo:(NSDictionary *)info options:(NSDistributedNotificationOptions)options];
    }
}

void CFNotificationCenterPostNotification(CFNotificationCenterRef center, CFNotificationName name,
                                          const void *object, CFDictionaryRef info, Boolean immediate) {
    CFNotificationCenterPostNotificationWithOptions(center, name, object, info,
                                                      immediate ? kCFNotificationDeliverImmediately : 0);
}
