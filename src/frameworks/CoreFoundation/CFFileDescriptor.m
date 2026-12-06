/* SPDX-License-Identifier: MIT */
#import "CFPrivate.h"
#import "../Foundation/MineRunLoop.h"
#import <CoreFoundation/CFFileDescriptor.h>
#include <dispatch/dispatch.h>
#include <errno.h>
#include <fcntl.h>
#include <unistd.h>

@interface MineCFFileDescriptor : NSObject {
  @public
    int descriptor;
    BOOL active, closeOnInvalidate;
    CFFileDescriptorCallBack callback;
    CFFileDescriptorContext context;
    CFOptionFlags ready;
    __weak MineRunLoopParticipant *runLoopSource;
    dispatch_source_t watchers[2];
}
- (void)arm:(unsigned)index;
- (void)disarm:(unsigned)index;
- (void)invalidate;
- (void)perform;
@end

@implementation MineCFFileDescriptor
- (void)arm:(unsigned)index {
    if (watchers[index]) return;
    int watched;
    do watched = fcntl(descriptor, F_DUPFD_CLOEXEC, 0); while (watched < 0 && errno == EINTR);
    if (watched < 0) return;
    dispatch_queue_t queue = dispatch_get_global_queue(DISPATCH_QUEUE_PRIORITY_DEFAULT, 0);
    dispatch_source_t source = dispatch_source_create(index == 0 ? DISPATCH_SOURCE_TYPE_READ :
                                                       DISPATCH_SOURCE_TYPE_WRITE, (uintptr_t)watched, 0, queue);
    if (!source) {
        close(watched);
        return;
    }
    watchers[index] = source;
    __weak MineCFFileDescriptor *weakSelf = self;
    uintptr_t identity = (uintptr_t)source;
    // The watcher has its own descriptor until the reactor has removed it.
    dispatch_source_set_cancel_handler(source, ^{ close(watched); });
    dispatch_source_set_event_handler(source, ^{
        @autoreleasepool {
            MineCFFileDescriptor *owner = [[weakSelf retain] autorelease];
            if (!owner) return;
            @synchronized (owner) {
                if (!owner->active || (uintptr_t)owner->watchers[index] != identity) return;
                [owner disarm:index];
                owner->ready |= (CFOptionFlags)1 << index;
                [owner->runLoopSource signalSourceAndWakeLoops];
            }
        }
    });
    dispatch_resume(source);
}
- (void)disarm:(unsigned)index {
    dispatch_source_t watcher = watchers[index];
    if (!watcher) return;
    watchers[index] = NULL;
    dispatch_source_cancel(watcher);
    dispatch_release(watcher);
}
- (void)perform {
    CFOptionFlags flags;
    @synchronized (self) {
        if (!active || !ready) return;
        flags = ready;
        ready = 0;
    }
    callback((CFFileDescriptorRef)self, flags, context.info);
}
- (void)invalidate {
    MineRunLoopParticipant *source;
    @synchronized (self) {
        if (!active) return;
        active = NO;
        ready = 0;
        source = [runLoopSource retain];
        runLoopSource = nil;
        [self disarm:0];
        [self disarm:1];
        if (closeOnInvalidate) close(descriptor);
        descriptor = -1;
    }
    [source invalidate];
    [source release];
}
- (void)dealloc {
    [self invalidate];
    if (context.release) context.release(context.info);
    [super dealloc];
}
@end

static MineCFFileDescriptor *fileDescriptor(CFFileDescriptorRef value) {
    return [(id)value isKindOfClass:MineCFFileDescriptor.class] ? (id)value : nil;
}
static void perform(void *info) {
    [(MineCFFileDescriptor *)info perform];
}

CFTypeID CFFileDescriptorGetTypeID(void) { return (CFTypeID)MineCFFileDescriptor.class; }

CFFileDescriptorRef CFFileDescriptorCreate(CFAllocatorRef allocator, CFFileDescriptorNativeDescriptor fd,
        Boolean closeOnInvalidate, CFFileDescriptorCallBack callback, const CFFileDescriptorContext *context) {
    if (!mineCFSystemAllocator(allocator) || !callback || fd < 0 ||
        (context && context->version != 0)) return NULL;
    int valid;
    do valid = fcntl(fd, F_GETFD); while (valid < 0 && errno == EINTR);
    if (valid < 0) return NULL;
    MineCFFileDescriptor *object = [MineCFFileDescriptor new];
    object->descriptor = fd;
    object->active = YES;
    object->closeOnInvalidate = closeOnInvalidate;
    object->callback = callback;
    if (context) {
        object->context = *context;
        if (context->retain) object->context.info = (void *)context->retain(context->info);
    }
    return (CFFileDescriptorRef)object;
}

CFFileDescriptorNativeDescriptor CFFileDescriptorGetNativeDescriptor(CFFileDescriptorRef value) {
    MineCFFileDescriptor *object = fileDescriptor(value);
    if (!object) return -1;
    @synchronized (object) { return object->descriptor; }
}
void CFFileDescriptorGetContext(CFFileDescriptorRef value, CFFileDescriptorContext *context) {
    MineCFFileDescriptor *object = fileDescriptor(value);
    if (object && context) *context = object->context;
}
void CFFileDescriptorEnableCallBacks(CFFileDescriptorRef value, CFOptionFlags flags) {
    MineCFFileDescriptor *object = fileDescriptor(value);
    if (!object) return;
    @synchronized (object) {
        if (!object->active) return;
        for (unsigned index = 0; index < 2; ++index)
            if (flags & ~object->ready & ((CFOptionFlags)1 << index)) [object arm:index];
    }
}
void CFFileDescriptorDisableCallBacks(CFFileDescriptorRef value, CFOptionFlags flags) {
    MineCFFileDescriptor *object = fileDescriptor(value);
    if (!object) return;
    @synchronized (object) {
        object->ready &= ~flags;
        for (unsigned index = 0; index < 2; ++index)
            if (flags & ((CFOptionFlags)1 << index)) [object disarm:index];
    }
}
void CFFileDescriptorInvalidate(CFFileDescriptorRef value) { [fileDescriptor(value) invalidate]; }
Boolean CFFileDescriptorIsValid(CFFileDescriptorRef value) {
    return CFFileDescriptorGetNativeDescriptor(value) >= 0;
}
CFRunLoopSourceRef CFFileDescriptorCreateRunLoopSource(CFAllocatorRef allocator, CFFileDescriptorRef value, CFIndex order) {
    MineCFFileDescriptor *object = fileDescriptor(value);
    if (!mineCFSystemAllocator(allocator) || !object) return NULL;
    @synchronized (object) {
        if (!object->active) return NULL;
        MineRunLoopParticipant *source = [object->runLoopSource retain];
        if (source.isValid) return (CFRunLoopSourceRef)source;
        [source release];
        CFRunLoopSourceContext context = {0, object, (const void *(*)(const void *))CFRetain, CFRelease,
                                          NULL, NULL, NULL, NULL, NULL, perform};
        source = (id)CFRunLoopSourceCreate(allocator, order, &context);
        object->runLoopSource = source;
        if (object->ready) [source signalSourceAndWakeLoops];
        return (CFRunLoopSourceRef)source;
    }
}
