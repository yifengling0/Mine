/* SPDX-License-Identifier: MIT */
#import <CoreFoundation/CFMessagePort.h>
#import <CoreFoundation/CFMachPort.h>
#import <Foundation/Foundation.h>
#import "CFPrivate.h"
#include <mach/mach.h>
#include <servers/bootstrap.h>
#include <math.h>
#include <string.h>

extern void mineCFMachPortSetDispatchQueue(CFMachPortRef, dispatch_queue_t);

// Darwin CFMessagePort's 64-bit Mach message layout. The inline layout
// reserves the same header space as the single out-of-line descriptor.
typedef struct {
    mach_msg_base_t base;
    mach_msg_ool_descriptor_t descriptor;
    uint32_t magic;
    int32_t identifier, conversation, length;
    unsigned char data[];
} Message;
_Static_assert(offsetof(Message, magic) == 44, "CFMessagePort Mach ABI");
enum { InlineLimit = 4000, MessageMagic = 0xf0f2f4f8 };

static mach_msg_timeout_t timeoutMilliseconds(CFTimeInterval seconds) {
    if (!(seconds > 0)) return 0;
    return (mach_msg_timeout_t)fmin(UINT32_MAX, ceil(seconds * 1000));
}

static mach_msg_return_t transmit(mach_port_t destination, mach_port_t reply, int conversation,
                                  SInt32 identifier, NSData *data, CFTimeInterval timeout) {
    if (data.length > INT32_MAX) return MACH_SEND_TOO_LARGE;
    union {
        mach_msg_header_t alignment;
        unsigned char bytes[sizeof(Message) + InlineLimit];
    } storage = {0};
    Message *message = (Message *)&storage;
    const NSUInteger length = data.length;
    const BOOL inlineData = length <= InlineLimit;
    mach_msg_header_t *header = &message->base.header;
    *header = (mach_msg_header_t){
        .msgh_bits = MACH_MSGH_BITS(conversation < 0 ? MACH_MSG_TYPE_MOVE_SEND_ONCE : MACH_MSG_TYPE_COPY_SEND,
                                    reply ? MACH_MSG_TYPE_MAKE_SEND_ONCE : 0),
        .msgh_size = (mach_msg_size_t)(sizeof(Message) + (inlineData ? (length + 7) & ~(NSUInteger)7 : 0)),
        .msgh_remote_port = destination, .msgh_local_port = reply, .msgh_id = 1,
    };
    message->magic = MessageMagic;
    message->identifier = identifier;
    message->conversation = conversation;
    message->length = data ? (int32_t)length : -1;
    if (inlineData) {
        if (length) memcpy(message->data, data.bytes, length);
    } else {
        header->msgh_bits |= MACH_MSGH_BITS_COMPLEX;
        message->base.body.msgh_descriptor_count = 1;
        message->descriptor = (mach_msg_ool_descriptor_t){.address = (void *)data.bytes,
            .copy = MACH_MSG_VIRTUAL_COPY, .type = MACH_MSG_OOL_DESCRIPTOR, .size = (mach_msg_size_t)length};
    }
    return mach_msg(header, MACH_SEND_MSG | MACH_SEND_TIMEOUT, header->msgh_size, 0, MACH_PORT_NULL,
                    timeoutMilliseconds(timeout), MACH_PORT_NULL);
}

static BOOL decode(Message *message, CFIndex size, NSData **data) {
    if (size < (CFIndex)sizeof(*message) || message->base.header.msgh_id != 1 ||
        message->magic != MessageMagic || message->length < -1) return NO;
    const BOOL complex = (message->base.header.msgh_bits & MACH_MSGH_BITS_COMPLEX) != 0;
    if (complex) {
        if (message->base.body.msgh_descriptor_count != 1 || message->descriptor.type != MACH_MSG_OOL_DESCRIPTOR ||
            message->length < 0 || message->descriptor.size != (uint32_t)message->length ||
            (message->length && !message->descriptor.address)) return NO;
        *data = [NSData dataWithBytes:message->descriptor.address length:message->descriptor.size];
    } else {
        if (size > (CFIndex)(sizeof(*message) + InlineLimit) || message->length > size - (CFIndex)sizeof(*message))
            return NO;
        *data = message->length < 0 ? nil : [NSData dataWithBytes:message->data length:message->length];
    }
    return YES;
}

@interface MessagePortContext : NSObject {
@public
    CFMessagePortContext value;
}
@end
@implementation MessagePortContext
- (void)dealloc {
    if (value.release) value.release(value.info);
    [super dealloc];
}
@end

@interface MineCFMessagePort : NSObject {
@public
    NSString *name;
    BOOL active, remote;
    CFMachPortRef receiver;
    mach_port_t destination;
    dispatch_source_t death;
    MessagePortContext *context;
    CFMessagePortCallBack callback;
    CFMessagePortInvalidationCallBack invalidation;
}
- (void)closeAndNotify:(BOOL)notify;
@end

@interface MessageReceiver : NSObject {
@public
    __weak MineCFMessagePort *owner;
    NSData *reply;
    SInt32 identifier;
    BOOL received;
}
@end
@implementation MessageReceiver
- (void)dealloc { [reply release]; [super dealloc]; }
@end

static NSMapTable *localPorts, *remotePorts;
static MineCFMessagePort *checked(CFMessagePortRef value) {
    return [(id)value isKindOfClass:MineCFMessagePort.class] ? (MineCFMessagePort *)value : nil;
}
static const char *serviceName(NSString *name) {
    const char *bytes = name.UTF8String;
    const NSUInteger length = [name lengthOfBytesUsingEncoding:NSUTF8StringEncoding];
    return bytes && length && length < BOOTSTRAP_MAX_NAME_LEN && strlen(bytes) == length ? bytes : NULL;
}
static BOOL hasSendRight(mach_port_t port) {
    mach_port_type_t rights = 0;
    return mach_port_type(mach_task_self(), port, &rights) == KERN_SUCCESS && (rights & MACH_PORT_TYPE_SEND);
}

@implementation MineCFMessagePort
- (void)closeAndNotify:(BOOL)notify {
    MessagePortContext *saved;
    CFMessagePortInvalidationCallBack call;
    CFMachPortRef port;
    mach_port_t sendRight;
    @synchronized (MineCFMessagePort.class) {
        @synchronized (self) {
            if (!active) return;
            active = NO;
            NSMapTable *table = remote ? remotePorts : localPorts;
            if (name && [table objectForKey:name] == self) [table removeObjectForKey:name];
            if (name && !remote) bootstrap_register(bootstrap_port, serviceName(name), MACH_PORT_NULL);
            saved = context;
            context = nil;
            call = invalidation;
            port = receiver;
            receiver = NULL;
            sendRight = destination;
            destination = MACH_PORT_NULL;
            if (death) {
                dispatch_source_cancel(death);
                dispatch_release(death);
                death = NULL;
            }
        }
    }
    if (port) {
        CFMachPortInvalidate(port);
        CFRelease(port);
    }
    if (sendRight) mach_port_deallocate(mach_task_self(), sendRight);
    @try {
        if (notify && call) call((CFMessagePortRef)self, saved ? saved->value.info : NULL);
    } @finally { [saved release]; }
}
- (void)dealloc {
    [self closeAndNotify:NO];
    [name release];
    [context release];
    if (receiver) CFRelease(receiver);
    [super dealloc];
}
@end

static const void *retainReceiver(const void *value) { return [(id)value retain]; }
static void releaseReceiver(const void *value) { [(id)value release]; }
static void delivered(CFMachPortRef port, void *bytes, CFIndex size, void *info) {
    (void)port;
    Message *message = bytes;
    MessageReceiver *state = info;
    NSData *data = nil;
    @try {
        if (!decode(message, size, &data) || !message->conversation) return;
        if (message->conversation < 0) {
            if (message->conversation == -1 && message->identifier == state->identifier && !state->received) {
                state->reply = [data retain];
                state->received = YES;
            }
            return;
        }
        MineCFMessagePort *owner = [state->owner retain];
        CFMessagePortCallBack call = NULL;
        MessagePortContext *context = nil;
        @synchronized (owner) {
            if (owner && owner->active) { call = owner->callback; context = [owner->context retain]; }
        }
        CFDataRef response = NULL;
        @try {
            if (!call) return;
            response = call((CFMessagePortRef)owner, message->identifier, (CFDataRef)data,
                            context ? context->value.info : NULL);
            mach_port_t reply = message->base.header.msgh_remote_port;
            // Out-of-line transfers wait for the receiving Mach queue to admit the descriptor.
            const CFTimeInterval sendTimeout = [(NSData *)response length] > InlineLimit ? 1.0 : 0;
            if (reply && transmit(reply, MACH_PORT_NULL, -message->conversation, message->identifier,
                                  (NSData *)response, sendTimeout) == MACH_MSG_SUCCESS)
                message->base.header.msgh_remote_port = MACH_PORT_NULL;
        } @finally {
            if (response) CFRelease(response);
            [context release];
            [owner release];
        }
    } @finally { mach_msg_destroy(&message->base.header); }
}

static CFMachPortRef openReceiver(MessageReceiver *state) {
    CFMachPortContext callbacks = { .info = state, .retain = retainReceiver, .release = releaseReceiver };
    return CFMachPortCreate(NULL, delivered, &callbacks, NULL);
}

CFTypeID CFMessagePortGetTypeID(void) { return (CFTypeID)MineCFMessagePort.class; }
CFMessagePortRef CFMessagePortCreateLocal(CFAllocatorRef allocator, CFStringRef name, CFMessagePortCallBack call,
                                          CFMessagePortContext *config, Boolean *unused) {
    if (unused) *unused = true;
    if (!mineCFSystemAllocator(allocator) || !call || (config && config->version) || (name && !serviceName((id)name)))
        return NULL;
    @synchronized (MineCFMessagePort.class) {
        if (!localPorts) localPorts = [[NSMapTable strongToWeakObjectsMapTable] retain];
        MineCFMessagePort *existing = name ? [localPorts objectForKey:(id)name] : nil;
        if (existing) return (CFMessagePortRef)[existing retain];
        MineCFMessagePort *port = [MineCFMessagePort new];
        port->name = [(id)name copy];
        port->callback = call;
        MessageReceiver *route = [MessageReceiver new];
        route->owner = port;
        port->receiver = openReceiver(route);
        [route release];
        if (!port->receiver || (name && bootstrap_register(bootstrap_port, serviceName(port->name),
                CFMachPortGetPort(port->receiver)) != BOOTSTRAP_SUCCESS)) {
            [port release];
            return NULL;
        }
        port->active = YES;
        if (config) {
            port->context = [MessagePortContext new];
            port->context->value = *config;
            if (config->retain) port->context->value.info = (void *)config->retain(config->info);
        }
        if (name) [localPorts setObject:port forKey:port->name];
        if (unused) *unused = false;
        return (CFMessagePortRef)port;
    }
}

CFMessagePortRef CFMessagePortCreateRemote(CFAllocatorRef allocator, CFStringRef name) {
    const char *key = serviceName((id)name);
    if (!mineCFSystemAllocator(allocator) || !key) return NULL;
    @synchronized (MineCFMessagePort.class) {
        if (!remotePorts) remotePorts = [[NSMapTable strongToWeakObjectsMapTable] retain];
        MineCFMessagePort *previous = [[remotePorts objectForKey:(id)name] retain];
        if (previous && hasSendRight(previous->destination)) return (CFMessagePortRef)previous;
        [previous release];
        mach_port_t destination = MACH_PORT_NULL;
        if (bootstrap_look_up(bootstrap_port, key, &destination) != BOOTSTRAP_SUCCESS) return NULL;
        MineCFMessagePort *port = [MineCFMessagePort new];
        port->name = [(id)name copy];
        port->destination = destination;
        port->remote = port->active = YES;
        port->death = dispatch_source_create(DISPATCH_SOURCE_TYPE_MACH_SEND, destination, DISPATCH_MACH_SEND_DEAD,
                                             dispatch_get_global_queue(DISPATCH_QUEUE_PRIORITY_DEFAULT, 0));
        if (port->death) {
            __weak MineCFMessagePort *weakPort = port;
            dispatch_source_set_event_handler(port->death, ^{
                MineCFMessagePort *target = [weakPort retain];
                [target closeAndNotify:YES];
                [target release];
            });
            dispatch_resume(port->death);
        }
        [remotePorts setObject:port forKey:port->name];
        return (CFMessagePortRef)port;
    }
}

Boolean CFMessagePortIsRemote(CFMessagePortRef value) {
    MineCFMessagePort *port = checked(value);
    return port && port->remote;
}
CFStringRef CFMessagePortGetName(CFMessagePortRef value) {
    MineCFMessagePort *port = checked(value);
    @synchronized (port) { return port ? (CFStringRef)[[port->name retain] autorelease] : NULL; }
}
Boolean CFMessagePortSetName(CFMessagePortRef value, CFStringRef newName) {
    MineCFMessagePort *port = checked(value);
    const char *key = serviceName((id)newName);
    if (!port || !key) return false;
    @synchronized (MineCFMessagePort.class) {
        @synchronized (port) {
            if (!port->active || port->remote) return false;
            if ([port->name isEqual:(id)newName]) return true;
            if (bootstrap_register(bootstrap_port, key, CFMachPortGetPort(port->receiver)) != BOOTSTRAP_SUCCESS)
                return false;
            if (port->name) {
                bootstrap_register(bootstrap_port, serviceName(port->name), MACH_PORT_NULL);
                [localPorts removeObjectForKey:port->name];
                [port->name release];
            }
            port->name = [(id)newName copy];
            [localPorts setObject:port forKey:port->name];
            return true;
        }
    }
}
void CFMessagePortGetContext(CFMessagePortRef value, CFMessagePortContext *out) {
    MineCFMessagePort *port = checked(value);
    if (!port || !out || out->version) return;
    @synchronized (port) { *out = port->context ? port->context->value : (CFMessagePortContext){0}; }
}
void CFMessagePortInvalidate(CFMessagePortRef value) {
    MineCFMessagePort *port = [checked(value) retain];
    @try { [port closeAndNotify:YES]; } @finally { [port release]; }
}
Boolean CFMessagePortIsValid(CFMessagePortRef value) {
    MineCFMessagePort *port = checked(value);
    @synchronized (port) {
        if (!port || !port->active) return false;
        if (port->remote ? hasSendRight(port->destination) : CFMachPortIsValid(port->receiver)) return true;
    }
    CFMessagePortInvalidate(value);
    return false;
}
CFMessagePortInvalidationCallBack CFMessagePortGetInvalidationCallBack(CFMessagePortRef value) {
    MineCFMessagePort *port = checked(value);
    @synchronized (port) { return port ? port->invalidation : NULL; }
}
void CFMessagePortSetInvalidationCallBack(CFMessagePortRef value, CFMessagePortInvalidationCallBack callback) {
    MineCFMessagePort *port = checked(value);
    if (!port) return;
    BOOL notify;
    @synchronized (port) {
        notify = !port->active && callback && !port->invalidation;
        port->invalidation = callback;
    }
    if (notify) callback(value, NULL);
}

SInt32 CFMessagePortSendRequest(CFMessagePortRef value, SInt32 identifier, CFDataRef data,
                               CFTimeInterval sendTimeout, CFTimeInterval receiveTimeout,
                               CFStringRef mode, CFDataRef *returnData) {
    if (returnData) *returnData = NULL;
    MineCFMessagePort *port = checked(value);
    if (!port || !port->remote || !CFMessagePortIsValid(value)) return kCFMessagePortIsInvalid;
    mach_port_t destination;
    @synchronized (port) {
        destination = port->destination;
        if (!port->active || mach_port_mod_refs(mach_task_self(), destination, MACH_PORT_RIGHT_SEND, 1) != KERN_SUCCESS)
            return kCFMessagePortBecameInvalidError;
    }
    CFRunLoopRef loop = NULL;
    CFMachPortRef receiver = NULL;
    CFRunLoopSourceRef source = NULL;
    MessageReceiver *state = nil;
    @try {
        if (mode) {
            state = [MessageReceiver new];
            state->identifier = identifier;
            receiver = openReceiver(state);
            source = receiver ? CFMachPortCreateRunLoopSource(NULL, receiver, 0) : NULL;
            if (!source) return kCFMessagePortTransportError;
            loop = CFRunLoopGetCurrent();
            CFRunLoopAddSource(loop, source, mode);
        }
        const mach_msg_return_t result = transmit(destination, receiver ? CFMachPortGetPort(receiver) : MACH_PORT_NULL,
                                                  1, identifier, (NSData *)data, sendTimeout);
        if (result == MACH_SEND_TIMED_OUT) return kCFMessagePortSendTimeout;
        if (result == MACH_SEND_INVALID_DEST) {
            CFMessagePortInvalidate(value);
            return kCFMessagePortBecameInvalidError;
        }
        if (result != MACH_MSG_SUCCESS) return kCFMessagePortTransportError;
        if (!mode) return kCFMessagePortSuccess;
        const NSTimeInterval start = NSProcessInfo.processInfo.systemUptime;
        do {
            const NSTimeInterval remaining = receiveTimeout - (NSProcessInfo.processInfo.systemUptime - start);
            SInt32 event = CFRunLoopRunInMode(mode, fmin(0.05, fmax(0, remaining)), true);
            if (state->received) {
                if (returnData) *returnData = (CFDataRef)[state->reply retain];
                return kCFMessagePortSuccess;
            }
            if (!CFMessagePortIsValid(value)) return kCFMessagePortBecameInvalidError;
            if (!(remaining > 0) || event == kCFRunLoopRunStopped || event == kCFRunLoopRunFinished)
                break;
        } while (true);
        return kCFMessagePortReceiveTimeout;
    } @finally {
        if (source) {
            CFRunLoopRemoveSource(loop, source, mode);
            CFRelease(source);
        }
        if (receiver) { CFMachPortInvalidate(receiver); CFRelease(receiver); }
        [state release];
        mach_port_deallocate(mach_task_self(), destination);
    }
}

CFRunLoopSourceRef CFMessagePortCreateRunLoopSource(CFAllocatorRef allocator, CFMessagePortRef value, CFIndex order) {
    MineCFMessagePort *port = checked(value);
    @synchronized (port) {
        return port && port->active && !port->remote ? CFMachPortCreateRunLoopSource(allocator, port->receiver, order) : NULL;
    }
}
void CFMessagePortSetDispatchQueue(CFMessagePortRef value, dispatch_queue_t queue) {
    MineCFMessagePort *port = checked(value);
    @synchronized (port) {
        if (port && port->active && !port->remote) mineCFMachPortSetDispatchQueue(port->receiver, queue);
    }
}
