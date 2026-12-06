/* SPDX-License-Identifier: MIT -- Foundation ports over the shared Mach transport. */
#import "FoundationPrivate.h"
#import <CoreFoundation/CFMachPort.h>
#import <Foundation/NSData.h>
#import <Foundation/NSPort.h>
#include <dispatch/dispatch.h>
#include <dlfcn.h>
#include <mach/mach.h>
#include <math.h>
#include <servers/bootstrap.h>
#include <string.h>

NSNotificationName const NSPortDidBecomeInvalidNotification = @"NSPortDidBecomeInvalidNotification";

@implementation NSPort {
    __weak id<NSPortDelegate> _delegate;
    BOOL _invalid;
}
+ (NSPort *)port {
    Class type = self == NSPort.class ? NSMachPort.class : self;
    return [[[type alloc] init] autorelease];
}
- (void)invalidate {
    @synchronized (self) {
        if (_invalid) return;
        _invalid = YES;
    }
    [NSNotificationCenter.defaultCenter postNotificationName:NSPortDidBecomeInvalidNotification object:self];
}
- (BOOL)isValid { @synchronized (self) { return !_invalid; } }
- (id<NSPortDelegate>)delegate { return _delegate; }
- (void)setDelegate:(id<NSPortDelegate>)delegate { _delegate = delegate; }
- (NSUInteger)reservedSpaceLength { return 0; }
- (void)scheduleInRunLoop:(NSRunLoop *)loop forMode:(NSRunLoopMode)mode { (void)loop; (void)mode; }
- (void)removeFromRunLoop:(NSRunLoop *)loop forMode:(NSRunLoopMode)mode { (void)loop; (void)mode; }
- (BOOL)sendBeforeDate:(NSDate *)date components:(NSMutableArray *)components from:(NSPort *)receivePort
              reserved:(NSUInteger)reserved {
    return [self sendBeforeDate:date msgid:0 components:components from:receivePort reserved:reserved];
}
- (BOOL)sendBeforeDate:(NSDate *)date msgid:(NSUInteger)msgid components:(NSMutableArray *)components
                  from:(NSPort *)receivePort reserved:(NSUInteger)reserved {
    (void)date; (void)msgid; (void)components; (void)receivePort; (void)reserved;
    return NO;
}
- (id)copyWithZone:(NSZone *)zone { (void)zone; return [self retain]; }
@end

// CoreFoundation already depends on Foundation. Resolve its Mach port and run-loop
// source entry points only when a Foundation port is first scheduled.
static struct {
    __typeof__(&CFMachPortCreateWithPort) open;
    __typeof__(&CFMachPortCreateRunLoopSource) source;
    __typeof__(&CFMachPortInvalidate) close;
    __typeof__(&CFMachPortSetInvalidationCallBack) onInvalid;
    __typeof__(&CFRunLoopAddSource) add;
    __typeof__(&CFRunLoopRemoveSource) remove;
} portAPI;

static BOOL loadPortAPI(void) {
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        void *library = dlopen("/System/Library/Frameworks/CoreFoundation.framework/Versions/A/CoreFoundation",
                               RTLD_LAZY | RTLD_LOCAL);
        if (!library) return;
        portAPI.open = dlsym(library, "CFMachPortCreateWithPort");
        portAPI.source = dlsym(library, "CFMachPortCreateRunLoopSource");
        portAPI.close = dlsym(library, "CFMachPortInvalidate");
        portAPI.onInvalid = dlsym(library, "CFMachPortSetInvalidationCallBack");
        portAPI.add = dlsym(library, "CFRunLoopAddSource");
        portAPI.remove = dlsym(library, "CFRunLoopRemoveSource");
    });
    return portAPI.open && portAPI.source && portAPI.close && portAPI.onInvalid && portAPI.add && portAPI.remove;
}

@interface MineMachPortContext : NSObject {
@public
    __weak NSMachPort *port;
}
@end
@implementation MineMachPortContext
@end

// Mine's own message format for NSData components between its guest processes.
// Raw Mach messages still reach NSMachPortDelegate without decoding.
typedef struct {
    mach_msg_header_t header;
    uint32_t magic;
    uint32_t count;
} PortMessageHeader;
enum { PortMessageMagic = 0x4d4e504d, PortMessageLimit = 64 * 1024, PortComponentLimit = 256 };

static NSArray *decodeComponents(const PortMessageHeader *message, size_t length) {
    if (length < sizeof(*message) || message->magic != PortMessageMagic || message->count > PortComponentLimit)
        return nil;
    const unsigned char *bytes = (const unsigned char *)(message + 1);
    size_t available = length - sizeof(*message);
    NSMutableArray *components = [NSMutableArray arrayWithCapacity:message->count];
    for (uint32_t i = 0; i < message->count; ++i) {
        uint32_t size;
        if (available < sizeof(size)) return nil;
        memcpy(&size, bytes, sizeof(size));
        bytes += sizeof(size);
        available -= sizeof(size);
        if (size > available) return nil;
        [components addObject:[NSData dataWithBytes:bytes length:size]];
        bytes += size;
        available -= size;
    }
    return available <= 3 ? components : nil;
}

static const void *retainContext(const void *info) { return [(id)info retain]; }
static void releaseContext(const void *info) { [(id)info release]; }
static void didInvalidate(CFMachPortRef port, void *info) {
    (void)port;
    @autoreleasepool {
        if (info) [((MineMachPortContext *)info)->port invalidate];
    }
}
static void didReceive(CFMachPortRef source, void *bytes, CFIndex length, void *info) {
    (void)source;
    PortMessageHeader *packet = bytes;
    NSMachPort *receiver = info ? ((MineMachPortContext *)info)->port : nil;
    id<NSMachPortDelegate> delegate = (id)receiver.delegate;
    if ([delegate respondsToSelector:@selector(handleMachMessage:)]) {
        [delegate handleMachMessage:&packet->header];
        return;
    }
    @try {
        if (![delegate respondsToSelector:@selector(handlePortMessage:)] ||
            (packet->header.msgh_bits & MACH_MSGH_BITS_COMPLEX)) return;
        NSArray *components = decodeComponents(packet, length);
        if (!components) return;
        NSPort *sender = nil;
        if (MACH_PORT_VALID(packet->header.msgh_remote_port)) {
            sender = [NSMachPort portWithMachPort:packet->header.msgh_remote_port options:NSMachPortDeallocateSendRight];
            if (sender) packet->header.msgh_remote_port = MACH_PORT_NULL;
        }
        NSPortMessage *message = [[[NSPortMessage alloc] initWithSendPort:sender receivePort:receiver
                                                              components:components] autorelease];
        message.msgid = (uint32_t)packet->header.msgh_id;
        [delegate handlePortMessage:message];
    } @finally {
        mach_msg_destroy(&packet->header);
    }
}

@implementation NSMachPort {
    mach_port_t _name;
    NSMachPortOptions _options;
    CFMachPortRef _receiver;
    CFRunLoopSourceRef _source;
}
+ (NSPort *)portWithMachPort:(mach_port_t)port { return [self portWithMachPort:port options:0]; }
+ (NSPort *)portWithMachPort:(mach_port_t)port options:(NSMachPortOptions)options {
    return [[[self alloc] initWithMachPort:port options:options] autorelease];
}
- (instancetype)init {
    mach_port_t port = MACH_PORT_NULL;
    if (mach_port_allocate(mach_task_self(), MACH_PORT_RIGHT_RECEIVE, &port) != KERN_SUCCESS ||
        mach_port_insert_right(mach_task_self(), port, port, MACH_MSG_TYPE_MAKE_SEND) != KERN_SUCCESS) {
        if (port) mach_port_destroy(mach_task_self(), port);
        [self release];
        return nil;
    }
    self = [self initWithMachPort:port options:NSMachPortDeallocateSendRight | NSMachPortDeallocateReceiveRight];
    if (!self) mach_port_destroy(mach_task_self(), port);
    return self;
}
- (instancetype)initWithMachPort:(mach_port_t)port { return [self initWithMachPort:port options:0]; }
- (instancetype)initWithMachPort:(mach_port_t)port options:(NSMachPortOptions)options {
    if (!(self = [super init])) return nil;
    mach_port_type_t type = 0;
    if (options & ~(NSMachPortDeallocateSendRight | NSMachPortDeallocateReceiveRight) ||
        mach_port_type(mach_task_self(), port, &type) != KERN_SUCCESS ||
        !(type & (MACH_PORT_TYPE_SEND | MACH_PORT_TYPE_SEND_ONCE | MACH_PORT_TYPE_RECEIVE))) {
        [self release];
        return nil;
    }
    _name = port;
    _options = options;
    return self;
}
- (mach_port_t)machPort { @synchronized (self) { return _name; } }
- (BOOL)isValid {
    mach_port_type_t type = 0;
    return mach_port_type(mach_task_self(), self.machPort, &type) == KERN_SUCCESS &&
        (type & (MACH_PORT_TYPE_SEND | MACH_PORT_TYPE_SEND_ONCE | MACH_PORT_TYPE_RECEIVE));
}
- (void)mineClose {
    CFMachPortRef receiver;
    CFRunLoopSourceRef source;
    mach_port_t name;
    @synchronized (self) {
        name = _name;
        _name = MACH_PORT_NULL;
        receiver = _receiver;
        _receiver = NULL;
        source = _source;
        _source = NULL;
    }
    if (receiver) portAPI.close(receiver);
    [(id)source release];
    [(id)receiver release];
    if (!MACH_PORT_VALID(name)) return;
    if (_options & NSMachPortDeallocateSendRight) mach_port_deallocate(mach_task_self(), name);
    if (_options & NSMachPortDeallocateReceiveRight) mach_port_mod_refs(mach_task_self(), name, MACH_PORT_RIGHT_RECEIVE, -1);
}
- (void)invalidate {
    [self mineClose];
    [super invalidate];
}
- (void)dealloc {
    [self mineClose];
    [super dealloc];
}
- (void)scheduleInRunLoop:(NSRunLoop *)loop forMode:(NSRunLoopMode)mode {
    if (!loop || !mode || !loadPortAPI()) return;
    @synchronized (self) {
        if (!_name) return;
        if (!_receiver) {
            mach_port_type_t type = 0;
            if (mach_port_type(mach_task_self(), _name, &type) != KERN_SUCCESS || !(type & MACH_PORT_TYPE_RECEIVE)) return;
            MineMachPortContext *owner = [[MineMachPortContext alloc] init];
            owner->port = self;
            CFMachPortContext context = {.info = owner, .retain = retainContext, .release = releaseContext};
            Boolean unused = true;
            CFMachPortRef receiver = portAPI.open(NULL, _name, didReceive, &context, &unused);
            [owner release];
            if (!receiver || unused) {
                [(id)receiver release];
                return;
            }
            _receiver = receiver;
            portAPI.onInvalid(_receiver, didInvalidate);
        }
        if (!_source) _source = portAPI.source(NULL, _receiver, 0);
        if (_source) portAPI.add(loop.getCFRunLoop, _source, (CFStringRef)mode);
    }
}
- (void)removeFromRunLoop:(NSRunLoop *)loop forMode:(NSRunLoopMode)mode {
    @synchronized (self) {
        if (_source && loop && mode) portAPI.remove(loop.getCFRunLoop, _source, (CFStringRef)mode);
    }
}
- (BOOL)sendBeforeDate:(NSDate *)date msgid:(NSUInteger)msgid components:(NSMutableArray *)components
                  from:(NSPort *)receivePort reserved:(NSUInteger)reserved {
    if (reserved || msgid > UINT32_MAX || components.count > PortComponentLimit || !date ||
        (receivePort && ![receivePort isKindOfClass:NSMachPort.class])) return NO;
    mach_port_t destination = self.machPort;
    mach_port_type_t rights = 0;
    if (mach_port_type(mach_task_self(), destination, &rights) != KERN_SUCCESS) return NO;
    unsigned disposition = (rights & MACH_PORT_TYPE_SEND) ? MACH_MSG_TYPE_COPY_SEND : MACH_MSG_TYPE_MOVE_SEND_ONCE;
    if (!(rights & (MACH_PORT_TYPE_SEND | MACH_PORT_TYPE_SEND_ONCE))) return NO;
    mach_port_t reply = [(NSMachPort *)receivePort machPort];
    NSMutableData *data = [NSMutableData dataWithLength:sizeof(PortMessageHeader)];
    for (id component in components) {
        if (![component isKindOfClass:NSData.class] || data.length > PortMessageLimit - sizeof(uint32_t) ||
            [component length] > PortMessageLimit - sizeof(uint32_t) - data.length) return NO;
        uint32_t size = (uint32_t)[component length];
        [data appendBytes:&size length:sizeof(size)];
        [data appendData:component];
    }
    data.length = (data.length + 3) & ~(NSUInteger)3;
    PortMessageHeader *message = data.mutableBytes;
    message->header = (mach_msg_header_t){
        .msgh_bits = MACH_MSGH_BITS(disposition, reply ? MACH_MSG_TYPE_MAKE_SEND : 0),
        .msgh_size = (mach_msg_size_t)data.length, .msgh_remote_port = destination, .msgh_local_port = reply,
        .msgh_id = (mach_msg_id_t)msgid
    };
    message->magic = PortMessageMagic;
    message->count = (uint32_t)components.count;
    double delay = ceil(date.timeIntervalSinceNow * 1000);
    mach_msg_timeout_t timeout = (mach_msg_timeout_t)fmin(UINT32_MAX, fmax(0, delay));
    return mach_msg(&message->header, MACH_SEND_MSG | MACH_SEND_TIMEOUT, message->header.msgh_size, 0,
                    MACH_PORT_NULL, timeout, MACH_PORT_NULL) == MACH_MSG_SUCCESS;
}
@end

@implementation NSPortMessage
- (instancetype)initWithSendPort:(NSPort *)sendPort receivePort:(NSPort *)receivePort components:(NSArray *)components {
    if ((self = [super init])) {
        _sendPort = [sendPort retain];
        _receivePort = [receivePort retain];
        _components = [components copy];
    }
    return self;
}
- (BOOL)sendBeforeDate:(NSDate *)date {
    return [_sendPort sendBeforeDate:date msgid:_msgid components:[[_components mutableCopy] autorelease]
                              from:_receivePort reserved:_sendPort.reservedSpaceLength];
}
- (void)dealloc {
    [_components release];
    [_receivePort release];
    [_sendPort release];
    [super dealloc];
}
@end

@implementation NSPortNameServer
+ (instancetype)systemDefaultPortNameServer { return [NSMachBootstrapServer sharedInstance]; }
- (NSPort *)portForName:(NSString *)name { return [self portForName:name host:nil]; }
- (NSPort *)portForName:(NSString *)name host:(NSString *)host { (void)name; (void)host; return nil; }
- (BOOL)registerPort:(NSPort *)port name:(NSString *)name { (void)port; (void)name; return NO; }
- (BOOL)removePortForName:(NSString *)name { (void)name; return NO; }
@end

@implementation NSMachBootstrapServer
+ (instancetype)sharedInstance {
    static NSMachBootstrapServer *server;
    static dispatch_once_t once;
    dispatch_once(&once, ^{ server = [NSMachBootstrapServer new]; });
    return (id)server;
}
- (NSPort *)servicePortWithName:(NSString *)name {
    mach_port_t port = MACH_PORT_NULL;
    if (!name.length || bootstrap_look_up(bootstrap_port, name.UTF8String, &port) != BOOTSTRAP_SUCCESS) return nil;
    NSPort *result = [NSMachPort portWithMachPort:port options:NSMachPortDeallocateSendRight];
    if (!result) mach_port_deallocate(mach_task_self(), port);
    return result;
}
- (NSPort *)portForName:(NSString *)name host:(NSString *)host {
    return !host.length || [host isEqualToString:@"localhost"] ? [self servicePortWithName:name] : nil;
}
- (BOOL)registerPort:(NSPort *)port name:(NSString *)name {
    if (!name.length || ![port isKindOfClass:NSMachPort.class]) return NO;
    return bootstrap_register(bootstrap_port, name.UTF8String, [(NSMachPort *)port machPort]) == BOOTSTRAP_SUCCESS;
}
- (BOOL)removePortForName:(NSString *)name {
    return name.length && bootstrap_register(bootstrap_port, name.UTF8String, MACH_PORT_NULL) == BOOTSTRAP_SUCCESS;
}
@end
