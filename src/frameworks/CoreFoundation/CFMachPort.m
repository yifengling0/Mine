/* SPDX-License-Identifier: MIT */
#import <CoreFoundation/CFMachPort.h>
#import <Foundation/Foundation.h>
#import "CFPrivate.h"
#import "../Foundation/MineRunLoop.h"
#include <dispatch/dispatch.h>
#include <mach/mach.h>
#include <stdlib.h>

@class MineCFMachPort;
@interface MineCFMachPortSource : NSObject {
  @public
    MineCFMachPort *owner;
    __weak id source;
    NSMapTable *loops;
}
- (void)signal;
@end

@interface MineCFMachContext : NSObject {
  @public
    CFMachPortContext value;
}
@end
@implementation MineCFMachContext
- (void)dealloc {
    if (value.release) value.release(value.info);
    [super dealloc];
}
@end

@interface MineCFMachPort : NSObject {
  @public
    mach_port_t name;
    BOOL active, ownsRights, receiveSuspended;
    NSUInteger sourceGeneration;
    CFMachPortCallBack callback;
    CFMachPortInvalidationCallBack invalidation;
    MineCFMachContext *context;
    __weak MineCFMachPortSource *current;
    dispatch_source_t receive, death;
    dispatch_queue_t callbackQueue;
}
- (void)invalidate;
- (void)startReceive;
- (void)stopReceive;
- (void)deliver:(MineCFMachPortSource *)registration generation:(NSUInteger)generation;
@end

static NSMapTable *ports;
static dispatch_queue_t watchQueue;
static dispatch_queue_t portWatchQueue(void) {
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        watchQueue = dispatch_queue_create("org.mine.CFMachPort", DISPATCH_QUEUE_SERIAL);
    });
    return watchQueue;
}
static BOOL checkPort(mach_port_t port, mach_port_type_t *rights) {
    mach_port_type_t actual = 0;
    if (mach_port_type(mach_task_self(), port, &actual) != KERN_SUCCESS)
        return NO;
    if (rights) *rights = actual;
    return (actual & (MACH_PORT_TYPE_SEND | MACH_PORT_TYPE_RECEIVE | MACH_PORT_TYPE_SEND_ONCE)) != 0 &&
           !(actual & MACH_PORT_TYPE_DEAD_NAME);
}
static void releaseWatch(dispatch_source_t watch, BOOL suspended) {
    if (!watch) return;
    dispatch_source_cancel(watch);
    if (suspended) dispatch_resume(watch);
    dispatch_release(watch);
}
static void releaseRights(mach_port_t port) {
    mach_port_mod_refs(mach_task_self(), port, MACH_PORT_RIGHT_SEND, -1);
    mach_port_mod_refs(mach_task_self(), port, MACH_PORT_RIGHT_RECEIVE, -1);
}

@implementation MineCFMachPort
- (void)dealloc {
    releaseWatch(receive, receiveSuspended);
    releaseWatch(death, NO);
    if (callbackQueue) dispatch_release(callbackQueue);
    if (ownsRights) releaseRights(name);
    [context release];
    [super dealloc];
}
- (void)invalidate {
    [self retain];
    MineCFMachContext *saved = nil;
    MineCFMachPortSource *registration = nil;
    CFMachPortInvalidationCallBack notify = NULL;
    BOOL dropRights = NO;
    @synchronized (MineCFMachPort.class) {
        @synchronized (self) {
            if (active) {
                active = NO;
                NSNumber *key = @(name);
                if ([ports objectForKey:key] == self) [ports removeObjectForKey:key];
                saved = context;
                context = nil;
                registration = [current retain];
                current = nil;
                notify = invalidation;
                releaseWatch(receive, receiveSuspended);
                releaseWatch(death, NO);
                receive = death = NULL;
                if (callbackQueue) dispatch_release(callbackQueue);
                callbackQueue = NULL;
                receiveSuspended = NO;
                dropRights = ownsRights;
                ownsRights = NO;
            }
        }
    }
    @try {
        if (notify) notify((CFMachPortRef)self, saved ? saved->value.info : NULL);
    } @finally {
        CFRunLoopSourceRef source = registration ? (CFRunLoopSourceRef)[registration->source retain] : NULL;
        if (source) {
            CFRunLoopSourceInvalidate(source);
            CFRelease(source);
        }
        if (dropRights) releaseRights(name);
        [registration release];
        [saved release];
        [self release];
    }
}
- (void)startReceive {
    if (!active || receive || !callback) return;
    dispatch_queue_t queue = callbackQueue ?: portWatchQueue();
    receive = dispatch_source_create(DISPATCH_SOURCE_TYPE_MACH_RECV, name, 0, queue);
    if (!receive) return;
    const NSUInteger generation = ++sourceGeneration;
    const BOOL direct = callbackQueue != NULL;
    __weak MineCFMachPort *weakPort = self;
    dispatch_source_set_event_handler(receive, ^{
        MineCFMachPort *port = [weakPort retain];
        if (!port) return;
        if (direct) {
            @autoreleasepool { [port deliver:nil generation:generation]; }
        } else @synchronized (port) {
            MineCFMachPortSource *registration = port->current;
            if (port->active && port->receive && port->sourceGeneration == generation &&
                !port->receiveSuspended && registration) {
                port->receiveSuspended = YES;
                dispatch_suspend(port->receive);
                [registration signal];
            }
        }
        [port release];
    });
    dispatch_resume(receive);
}
- (void)stopReceive {
    ++sourceGeneration;
    releaseWatch(receive, receiveSuspended);
    receive = NULL;
    receiveSuspended = NO;
}
- (void)deliver:(MineCFMachPortSource *)registration generation:(NSUInteger)generation {
    MineCFMachContext *saved = nil;
    CFMachPortCallBack call = NULL;
    @synchronized (self) {
        if (active && (registration ? current == registration :
                       callbackQueue && sourceGeneration == generation)) {
            saved = [context retain];
            call = callback;
        }
    }
    if (!call) return;

    union {
        mach_msg_header_t align;
        unsigned char bytes[1024];
    } initial;
    mach_msg_header_t *message = &initial.align;
    const mach_msg_option_t options = MACH_RCV_MSG | MACH_RCV_TIMEOUT | MACH_RCV_LARGE;
    mach_msg_return_t status = mach_msg(message, options, 0, sizeof(initial), name, 0, MACH_PORT_NULL);
    if (status == MACH_RCV_TOO_LARGE && message->msgh_size <= UINT32_MAX - sizeof(mach_msg_trailer_t)) {
        mach_msg_size_t size = message->msgh_size + sizeof(mach_msg_trailer_t);
        mach_msg_header_t *larger = malloc(size);
        if (larger) {
            message = larger;
            status = mach_msg(message, options, 0, size, name, 0, MACH_PORT_NULL);
        }
    }
    if (status == MACH_RCV_TOO_LARGE) {
        // If the receive buffer cannot be allocated, retire the queued record.
        // A permanently unreadable head otherwise keeps a level watch awake.
        mach_msg(&initial.align, MACH_RCV_MSG | MACH_RCV_TIMEOUT, 0, sizeof(initial), name, 0, MACH_PORT_NULL);
    }
    @try {
        if (status == MACH_MSG_SUCCESS)
            call((CFMachPortRef)self, message, message->msgh_size, saved ? saved->value.info : NULL);
        else if (status == MACH_RCV_INVALID_NAME || status == MACH_RCV_PORT_DIED)
            [self invalidate];
    } @finally {
        if (message != &initial.align) free(message);
        [saved release];
        @synchronized (self) {
            if (registration && active && current == registration && receiveSuspended) {
                receiveSuspended = NO;
                dispatch_resume(receive);
            }
        }
    }
}
@end

@implementation MineCFMachPortSource
- (instancetype)init {
    if ((self = [super init])) loops = [[NSMapTable weakToStrongObjectsMapTable] retain];
    return self;
}
- (void)dealloc {
    @synchronized (owner) {
        if (owner->current == self) {
            owner->current = nil;
            [owner stopReceive];
        }
    }
    [loops release];
    [owner release];
    [super dealloc];
}
- (void)signal {
    id item = source;
    if (item) {
        CFRunLoopSourceSignal((CFRunLoopSourceRef)item);
        for (NSRunLoop *loop in loops.keyEnumerator)
            CFRunLoopWakeUp((CFRunLoopRef)loop);
    }
}
@end

static void scheduled(void *info, CFRunLoopRef runLoop, CFStringRef mode) {
    MineCFMachPortSource *registration = info;
    MineCFMachPort *port = registration->owner;
    @synchronized (port) {
        CFRunLoopSourceRef source = (CFRunLoopSourceRef)registration->source;
        if (port->current == registration && CFRunLoopContainsSource(runLoop, source, mode)) {
            NSUInteger count = [[registration->loops objectForKey:(id)runLoop] unsignedIntegerValue];
            [registration->loops setObject:@(count + 1) forKey:(id)runLoop];
            [port startReceive];
        }
    }
}
static void cancelled(void *info, CFRunLoopRef runLoop, CFStringRef mode) {
    (void)mode;
    MineCFMachPortSource *registration = info;
    MineCFMachPort *port = registration->owner;
    @synchronized (port) {
        NSUInteger count = [[registration->loops objectForKey:(id)runLoop] unsignedIntegerValue];
        if (count > 1) [registration->loops setObject:@(count - 1) forKey:(id)runLoop];
        else [registration->loops removeObjectForKey:(id)runLoop];
        if (port->current == registration && !registration->loops.count)
            [port stopReceive];
    }
}
static void perform(void *info) {
    MineCFMachPortSource *registration = info;
    [registration->owner deliver:registration generation:0];
}

static CFMachPortRef createPort(CFAllocatorRef allocator, mach_port_t name, BOOL owns,
                                CFMachPortCallBack callback, CFMachPortContext *context, Boolean *unused) {
    if (unused) *unused = true;
    mach_port_type_t rights;
    if (!mineCFSystemAllocator(allocator) || (context && context->version) || !checkPort(name, &rights))
        return NULL;
    NSNumber *key = @(name);
    @synchronized (MineCFMachPort.class) {
        MineCFMachPort *existing = [ports objectForKey:key];
        if (existing) {
            if (owns) {
                @synchronized (existing) { existing->ownsRights = YES; }
            }
            return (CFMachPortRef)[existing retain];
        }
    }

    MineCFMachPort *port = [MineCFMachPort new];
    port->name = name;
    port->callback = callback;
    if (context) {
        port->context = [MineCFMachContext new];
        port->context->value = *context;
        if (context->retain) port->context->value.info = (void *)context->retain(context->info);
    }
    @synchronized (MineCFMachPort.class) {
        if (!ports) ports = [[NSMapTable strongToWeakObjectsMapTable] retain];
        MineCFMachPort *existing = [[ports objectForKey:key] retain];
        if (existing) {
            if (owns) {
                @synchronized (existing) { existing->ownsRights = YES; }
            }
            [port release];
            return (CFMachPortRef)existing;
        }
        port->active = YES;
        port->ownsRights = owns;
        [ports setObject:port forKey:key];
        if (rights & MACH_PORT_TYPE_SEND) {
            port->death = dispatch_source_create(DISPATCH_SOURCE_TYPE_MACH_SEND, name, DISPATCH_MACH_SEND_DEAD,
                                                 portWatchQueue());
            if (port->death) {
                __weak MineCFMachPort *weakPort = port;
                dispatch_source_set_event_handler(port->death, ^{
                    MineCFMachPort *target = [weakPort retain];
                    if (target && !checkPort(target->name, NULL)) [target invalidate];
                    [target release];
                });
                dispatch_resume(port->death);
            }
        }
    }
    if (unused) *unused = false;
    return (CFMachPortRef)port;
}

CFTypeID CFMachPortGetTypeID(void) { return (CFTypeID)MineCFMachPort.class; }
CFMachPortRef CFMachPortCreate(CFAllocatorRef allocator, CFMachPortCallBack callback,
                              CFMachPortContext *context, Boolean *unused) {
    if (unused) *unused = true;
    mach_port_t name = MACH_PORT_NULL;
    if (mach_port_allocate(mach_task_self(), MACH_PORT_RIGHT_RECEIVE, &name) != KERN_SUCCESS)
        return NULL;
    if (mach_port_insert_right(mach_task_self(), name, name, MACH_MSG_TYPE_MAKE_SEND) != KERN_SUCCESS) {
        mach_port_destroy(mach_task_self(), name);
        return NULL;
    }
    CFMachPortRef port = createPort(allocator, name, YES, callback, context, unused);
    if (!port) mach_port_destroy(mach_task_self(), name);
    return port;
}
CFMachPortRef CFMachPortCreateWithPort(CFAllocatorRef allocator, mach_port_t name, CFMachPortCallBack callback,
                                      CFMachPortContext *context, Boolean *unused) {
    return createPort(allocator, name, NO, callback, context, unused);
}
static MineCFMachPort *checked(CFMachPortRef value) {
    return [(id)value isKindOfClass:MineCFMachPort.class] ? (MineCFMachPort *)value : nil;
}
mach_port_t CFMachPortGetPort(CFMachPortRef value) {
    MineCFMachPort *port = checked(value);
    return port ? port->name : MACH_PORT_NULL;
}
void CFMachPortGetContext(CFMachPortRef value, CFMachPortContext *context) {
    MineCFMachPort *port = checked(value);
    if (!port || !context || context->version) return;
    @synchronized (port) {
        *context = port->context ? port->context->value : (CFMachPortContext){0};
    }
}
Boolean CFMachPortIsValid(CFMachPortRef value) {
    MineCFMachPort *port = checked(value);
    @synchronized (port) {
        return port && port->active && checkPort(port->name, NULL);
    }
}
void CFMachPortInvalidate(CFMachPortRef value) { [checked(value) invalidate]; }
CFMachPortInvalidationCallBack CFMachPortGetInvalidationCallBack(CFMachPortRef value) {
    MineCFMachPort *port = checked(value);
    @synchronized (port) {
        return port ? port->invalidation : NULL;
    }
}
void CFMachPortSetInvalidationCallBack(CFMachPortRef value, CFMachPortInvalidationCallBack call) {
    MineCFMachPort *port = checked(value);
    if (!port) return;
    BOOL notify = NO;
    @synchronized (port) {
        if (port->active || !call) port->invalidation = call;
        else if (!port->invalidation) {
            port->invalidation = call;
            notify = YES;
        }
    }
    if (notify) call(value, NULL);
}
CFIndex CFMachPortGetQueuedMessageCount(CFMachPortRef value) {
    MineCFMachPort *port = checked(value);
    if (!CFMachPortIsValid(value)) return 0;
    mach_port_seqno_t sequence = 0;
    CFIndex count = 0;
    while (count < MACH_PORT_QLIMIT_MAX) {
        mach_msg_size_t size;
        mach_msg_id_t id;
        mach_msg_trailer_t trailer;
        mach_msg_type_number_t bytes = sizeof(trailer);
        if (mach_port_peek(mach_task_self(), port->name, 0, &sequence, &size, &id,
                           (mach_msg_trailer_info_t)&trailer, &bytes) != KERN_SUCCESS)
            break;
        ++count;
        if (!++sequence) break;
    }
    return count;
}
CFRunLoopSourceRef CFMachPortCreateRunLoopSource(CFAllocatorRef allocator, CFMachPortRef value, CFIndex order) {
    MineCFMachPort *port = checked(value);
    if (!port || !mineCFSystemAllocator(allocator)) return NULL;
    @synchronized (port) {
        mach_port_type_t rights;
        if (!port->active || port->callbackQueue || !checkPort(port->name, &rights) || !(rights & MACH_PORT_TYPE_RECEIVE))
            return NULL;
        MineCFMachPortSource *old = port->current;
        CFRunLoopSourceRef source = old ? (CFRunLoopSourceRef)[old->source retain] : NULL;
        if (source) {
            if (CFRunLoopSourceIsValid(source)) return source;
            CFRelease(source);
        }
        [port stopReceive];
        MineCFMachPortSource *registration = [MineCFMachPortSource new];
        registration->owner = [port retain];
        CFRunLoopSourceContext context = {0, registration, (const void *(*)(const void *))CFRetain, CFRelease,
            NULL, NULL, NULL, scheduled, cancelled, perform};
        source = CFRunLoopSourceCreate(allocator, order, &context);
        if (source) {
            registration->source = (id)source;
            port->current = registration;
        }
        [registration release];
        return source;
    }
}

__attribute__((visibility("hidden"))) void mineCFMachPortSetDispatchQueue(CFMachPortRef value, dispatch_queue_t queue) {
    MineCFMachPort *port = checked(value);
    if (!port) return;
    CFRunLoopSourceRef source = NULL;
    @synchronized (port) {
        if (!port->active || port->callbackQueue == queue) return;
        [port stopReceive];
        MineCFMachPortSource *registration = port->current;
        if (registration) source = (CFRunLoopSourceRef)[registration->source retain];
        port->current = nil;
        if (queue) dispatch_retain(queue);
        if (port->callbackQueue) dispatch_release(port->callbackQueue);
        port->callbackQueue = queue;
        if (queue) [port startReceive];
    }
    if (source) {
        CFRunLoopSourceInvalidate(source);
        CFRelease(source);
    }
}
