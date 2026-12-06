/* SPDX-License-Identifier: MIT */
#pragma once
#include <CoreFoundation/CFData.h>
#include <CoreFoundation/CFRunLoop.h>
#if __has_include(<dispatch/dispatch.h>)
#include <dispatch/dispatch.h>
#endif

#ifdef __cplusplus
extern "C" {
#endif
typedef struct __CFMessagePort *CFMessagePortRef;
typedef struct {
    CFIndex version;
    void *info;
    const void *(*retain)(const void *);
    void (*release)(const void *);
    CFStringRef (*copyDescription)(const void *);
} CFMessagePortContext;
typedef CFDataRef (*CFMessagePortCallBack)(CFMessagePortRef, SInt32, CFDataRef, void *);
typedef void (*CFMessagePortInvalidationCallBack)(CFMessagePortRef, void *);
enum {
    kCFMessagePortSuccess = 0, kCFMessagePortSendTimeout = -1, kCFMessagePortReceiveTimeout = -2,
    kCFMessagePortIsInvalid = -3, kCFMessagePortTransportError = -4, kCFMessagePortBecameInvalidError = -5
};

CFTypeID CFMessagePortGetTypeID(void);
CFMessagePortRef CFMessagePortCreateLocal(CFAllocatorRef, CFStringRef, CFMessagePortCallBack,
                                          CFMessagePortContext *, Boolean *);
CFMessagePortRef CFMessagePortCreateRemote(CFAllocatorRef, CFStringRef);
Boolean CFMessagePortIsRemote(CFMessagePortRef);
CFStringRef CFMessagePortGetName(CFMessagePortRef);
Boolean CFMessagePortSetName(CFMessagePortRef, CFStringRef);
void CFMessagePortGetContext(CFMessagePortRef, CFMessagePortContext *);
void CFMessagePortInvalidate(CFMessagePortRef);
Boolean CFMessagePortIsValid(CFMessagePortRef);
CFMessagePortInvalidationCallBack CFMessagePortGetInvalidationCallBack(CFMessagePortRef);
void CFMessagePortSetInvalidationCallBack(CFMessagePortRef, CFMessagePortInvalidationCallBack);
SInt32 CFMessagePortSendRequest(CFMessagePortRef, SInt32, CFDataRef, CFTimeInterval,
                               CFTimeInterval, CFStringRef, CFDataRef *);
CFRunLoopSourceRef CFMessagePortCreateRunLoopSource(CFAllocatorRef, CFMessagePortRef, CFIndex);
#if __has_include(<dispatch/dispatch.h>)
void CFMessagePortSetDispatchQueue(CFMessagePortRef, dispatch_queue_t);
#endif
#ifdef __cplusplus
}
#endif
