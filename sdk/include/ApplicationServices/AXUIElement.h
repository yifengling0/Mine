/* SPDX-License-Identifier: MIT */
#pragma once
#include <CoreFoundation/CoreFoundation.h>
#include <CoreGraphics/CoreGraphics.h>
#include <sys/types.h>

typedef struct __AXUIElement *AXUIElementRef;
typedef const struct __AXValue *AXValueRef;
typedef const struct __AXTextMarker *AXTextMarkerRef;
typedef const struct __AXTextMarkerRange *AXTextMarkerRangeRef;
typedef int32_t AXError;
typedef uint32_t AXValueType;
enum {
    kAXErrorSuccess = 0,
    kAXErrorFailure = -25200,
    kAXErrorIllegalArgument = -25201,
    kAXErrorInvalidUIElement = -25202,
    kAXErrorCannotComplete = -25204,
    kAXErrorAttributeUnsupported = -25205,
    kAXErrorActionUnsupported = -25206,
    kAXErrorNoValue = -25212,
    kAXErrorParameterizedAttributeUnsupported = -25213,
};
enum {
    kAXValueIllegalType = 0,
    kAXValueCGPointType = 1,
    kAXValueCGSizeType = 2,
    kAXValueCGRectType = 3,
    kAXValueCFRangeType = 4,
    kAXValueAXErrorType = 5,
};

#ifdef __cplusplus
extern "C" {
#endif
Boolean AXAPIEnabled(void);
Boolean AXIsProcessTrusted(void);
CFTypeID AXUIElementGetTypeID(void);
AXUIElementRef AXUIElementCreateApplication(pid_t);
AXError AXUIElementGetPid(AXUIElementRef, pid_t *);
AXError AXUIElementCopyAttributeNames(AXUIElementRef, CFArrayRef *);
AXError AXUIElementCopyAttributeValue(AXUIElementRef, CFStringRef, CFTypeRef *);
AXError AXUIElementCopyParameterizedAttributeNames(AXUIElementRef, CFArrayRef *);
AXError AXUIElementCopyParameterizedAttributeValue(AXUIElementRef, CFStringRef, CFTypeRef, CFTypeRef *);
AXError AXUIElementCopyActionNames(AXUIElementRef, CFArrayRef *);
AXError AXUIElementPerformAction(AXUIElementRef, CFStringRef);
AXError AXUIElementGetAttributeValueCount(AXUIElementRef, CFStringRef, CFIndex *);
AXError AXUIElementCopyAttributeValues(AXUIElementRef, CFStringRef, CFIndex, CFIndex, CFArrayRef *);
AXError AXUIElementIsAttributeSettable(AXUIElementRef, CFStringRef, Boolean *);
AXError AXUIElementSetAttributeValue(AXUIElementRef, CFStringRef, CFTypeRef);
AXError AXUIElementCopyElementAtPosition(AXUIElementRef, float, float, AXUIElementRef *);
CFTypeID AXValueGetTypeID(void);
AXValueRef AXValueCreate(AXValueType, const void *);
AXValueType AXValueGetType(AXValueRef);
Boolean AXValueGetValue(AXValueRef, AXValueType, void *);
CFTypeID AXTextMarkerGetTypeID(void);
AXTextMarkerRef AXTextMarkerCreate(CFAllocatorRef, const UInt8 *, CFIndex);
const UInt8 *AXTextMarkerGetBytePtr(AXTextMarkerRef);
CFIndex AXTextMarkerGetLength(AXTextMarkerRef);
CFTypeID AXTextMarkerRangeGetTypeID(void);
AXTextMarkerRangeRef AXTextMarkerRangeCreate(CFAllocatorRef, AXTextMarkerRef, AXTextMarkerRef);
AXTextMarkerRef AXTextMarkerRangeCopyStartMarker(AXTextMarkerRangeRef);
AXTextMarkerRef AXTextMarkerRangeCopyEndMarker(AXTextMarkerRangeRef);
#ifdef __cplusplus
}
#endif
