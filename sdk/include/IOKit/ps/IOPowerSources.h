/* SPDX-License-Identifier: MIT */
#pragma once
#include <CoreFoundation/CoreFoundation.h>
#include <CoreFoundation/CFRunLoop.h>
#ifdef __cplusplus
extern "C" {
#endif
#define kIOPSTimeRemainingUnknown ((CFTimeInterval)-1.0)
#define kIOPSTimeRemainingUnlimited ((CFTimeInterval)-2.0)
CFTimeInterval IOPSGetTimeRemainingEstimate(void);
typedef void (*IOPowerSourceCallbackType)(void *);
CFTypeRef IOPSCopyPowerSourcesInfo(void);
CFDictionaryRef IOPSCopyExternalPowerAdapterDetails(void);
CFArrayRef IOPSCopyPowerSourcesList(CFTypeRef);
CFStringRef IOPSGetProvidingPowerSourceType(CFTypeRef);
CFDictionaryRef IOPSGetPowerSourceDescription(CFTypeRef, CFTypeRef);
CFRunLoopSourceRef IOPSNotificationCreateRunLoopSource(IOPowerSourceCallbackType, void *);
#ifdef __cplusplus
}
#endif
