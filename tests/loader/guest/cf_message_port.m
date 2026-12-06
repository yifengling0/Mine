/* SPDX-License-Identifier: MIT */
#include <CoreFoundation/CoreFoundation.h>
#include <dispatch/dispatch.h>
#include <stdio.h>
#include <string.h>
#include <unistd.h>

static unsigned invalidations;
static CFDataRef answer(CFMessagePortRef port, SInt32 identifier, CFDataRef data, void *info) {
    if (CFGetTypeID(port) != CFMessagePortGetTypeID() || info != &invalidations || identifier != -37) return NULL;
    return data ? (CFDataRef)CFRetain(data) : NULL;
}
static void invalidated(CFMessagePortRef port, void *info) {
    if (info == &invalidations && !CFMessagePortIsValid(port)) ++invalidations;
}

int main(void) {
    char identifier[80];
    snprintf(identifier, sizeof(identifier), "org.mine.test.message-port.%d", getpid());
    CFStringRef name = CFStringCreateWithCString(NULL, identifier, kCFStringEncodingUTF8);
    CFMessagePortContext context = {.info = &invalidations};
    Boolean unused = true;
    CFMessagePortRef local = CFMessagePortCreateLocal(NULL, name, answer, &context, &unused);
    if (!local || unused || CFMessagePortIsRemote(local)) return 1;
    CFMessagePortSetInvalidationCallBack(local, invalidated);
    CFMessagePortRef remote = CFMessagePortCreateRemote(NULL, name);
    if (!remote || !CFMessagePortIsRemote(remote)) return 2;
    CFRunLoopSourceRef source = CFMessagePortCreateRunLoopSource(NULL, local, 0);
    if (!source) return 3;
    CFRunLoopAddSource(CFRunLoopGetCurrent(), source, kCFRunLoopDefaultMode);
    const UInt8 sample[] = {0, 1, 0xff, 0};
    CFDataRef input = CFDataCreate(NULL, sample, sizeof(sample)), output = NULL;
    if (CFMessagePortSendRequest(remote, -37, input, 1, 2, kCFRunLoopDefaultMode, &output) ||
        !output || !CFEqual(input, output)) return 4;
    CFRelease(input);
    CFRelease(output);
    dispatch_queue_t queue = dispatch_queue_create("org.mine.test.cfmessageport", DISPATCH_QUEUE_SERIAL);
    CFMessagePortSetDispatchQueue(local, queue);
    if (CFRunLoopSourceIsValid(source)) return 5;
    CFRelease(source);
    SInt32 status = CFMessagePortSendRequest(remote, -37, NULL, 1, 2, kCFRunLoopDefaultMode, &output);
    if (status || output) {
        fprintf(stderr, "dispatch empty response status %d\n", (int)status);
        return 6;
    }
    UInt8 large[4600];
    memset(large, 0xa7, sizeof(large));
    input = CFDataCreate(NULL, large, sizeof(large));
    status = CFMessagePortSendRequest(remote, -37, input, 1, 2, kCFRunLoopDefaultMode, &output);
    if (status || !output || !CFEqual(input, output)) {
        fprintf(stderr, "dispatch out-of-line response status %d length %ld\n", (int)status,
                output ? CFDataGetLength(output) : -1L);
        return 6;
    }
    CFRelease(input);
    CFRelease(output);
    CFMessagePortInvalidate(local);
    if (invalidations != 1 || CFMessagePortIsValid(local) ||
        CFMessagePortSendRequest(remote, -37, NULL, 0, 0, NULL, NULL) >= 0) return 7;
    CFRelease(remote);
    CFRelease(local);
    CFRelease(name);
    dispatch_release(queue);
    puts("cf-message-port: request, out-of-line reply, dispatch and invalidation");
    return 0;
}
