/* SPDX-License-Identifier: MIT */
#import <CoreFoundation/CoreFoundation.h>
#import "cocoa_check.h"
#include <errno.h>
#include <fcntl.h>
#include <unistd.h>

typedef struct {
    unsigned calls, retained, released;
    CFOptionFlags expected;
} Probe;

static const void *retainProbe(const void *value) {
    ((Probe *)value)->retained++;
    return value;
}
static void releaseProbe(const void *value) {
    ((Probe *)value)->released++;
}
static void ready(CFFileDescriptorRef descriptor, CFOptionFlags flags, void *info) {
    Probe *probe = info;
    CHECK(flags == probe->expected);
    if (flags & kCFFileDescriptorReadCallBack) {
        char byte;
        CHECK(read(CFFileDescriptorGetNativeDescriptor(descriptor), &byte, 1) == 1 && byte == 'x');
    }
    ++probe->calls;
}

int main(void) {
    int descriptors[2];
    CHECK(pipe(descriptors) == 0);
    CFRunLoopRef loop = CFRunLoopGetCurrent();
    Probe readProbe = {.expected = kCFFileDescriptorReadCallBack};
    CFFileDescriptorContext context = {0, &readProbe, retainProbe, releaseProbe, NULL};
    CFFileDescriptorRef reader = CFFileDescriptorCreate(NULL, descriptors[0], 1, ready, &context);
    CHECK(reader && CFGetTypeID(reader) == CFFileDescriptorGetTypeID());
    CFFileDescriptorContext copied;
    CFFileDescriptorGetContext(reader, &copied);
    CHECK(copied.info == &readProbe && readProbe.retained == 1);
    CFRunLoopSourceRef source = CFFileDescriptorCreateRunLoopSource(NULL, reader, 1);
    CFRunLoopSourceRef cached = CFFileDescriptorCreateRunLoopSource(NULL, reader, 2);
    CHECK(source && cached == source);
    CFRelease(cached);
    CFRunLoopAddSource(loop, source, kCFRunLoopDefaultMode);
    CHECK(write(descriptors[1], "xx", 2) == 2);
    CFFileDescriptorEnableCallBacks(reader, readProbe.expected);
    CFFileDescriptorDisableCallBacks(reader, readProbe.expected);
    CFRunLoopRunInMode(kCFRunLoopDefaultMode, 0.04, 1);
    CHECK(readProbe.calls == 0);
    CFFileDescriptorEnableCallBacks(reader, readProbe.expected);
    CFRunLoopRunInMode(kCFRunLoopDefaultMode, 1, 1);
    CHECK(readProbe.calls == 1);
    CFRunLoopRunInMode(kCFRunLoopDefaultMode, 0.04, 1);
    CHECK(readProbe.calls == 1);
    CFFileDescriptorEnableCallBacks(reader, readProbe.expected);
    CFRunLoopRunInMode(kCFRunLoopDefaultMode, 1, 1);
    CHECK(readProbe.calls == 2);

    Probe writeProbe = {.expected = kCFFileDescriptorWriteCallBack};
    CFFileDescriptorContext writeContext = {0, &writeProbe, NULL, NULL, NULL};
    CFFileDescriptorRef writer = CFFileDescriptorCreate(NULL, descriptors[1], 0, ready, &writeContext);
    CFRunLoopSourceRef output = CFFileDescriptorCreateRunLoopSource(NULL, writer, 0);
    CHECK(writer && output);
    CFRunLoopAddSource(loop, output, kCFRunLoopDefaultMode);
    CFFileDescriptorEnableCallBacks(writer, writeProbe.expected);
    CFRunLoopRunInMode(kCFRunLoopDefaultMode, 1, 1);
    CHECK(writeProbe.calls == 1);

    CFFileDescriptorInvalidate(reader);
    CHECK(!CFFileDescriptorIsValid(reader) && !CFRunLoopSourceIsValid(source));
    CHECK(CFFileDescriptorGetNativeDescriptor(reader) == -1);
    CHECK(fcntl(descriptors[0], F_GETFD) == -1 && errno == EBADF);
    CFRelease(source);
    CFRelease(reader);
    CHECK(readProbe.released == 1);
    CFFileDescriptorInvalidate(writer);
    CHECK(fcntl(descriptors[1], F_GETFD) >= 0);
    CFRelease(output);
    CFRelease(writer);
    close(descriptors[1]);
    puts("cf-file-descriptor: readiness, rearm, cancellation and ownership");
    return 0;
}
