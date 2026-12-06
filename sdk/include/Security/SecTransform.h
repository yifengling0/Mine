/* SPDX-License-Identifier: MIT */
#pragma once
#include <CoreFoundation/CFError.h>
#include <CoreFoundation/CFStream.h>
#ifdef __cplusplus
extern "C" {
#endif

typedef CFTypeRef SecTransformRef;
typedef CFTypeRef SecGroupTransformRef;
SecGroupTransformRef SecTransformCreateGroupTransform(void) __attribute__((cf_returns_retained));
SecTransformRef SecTransformCreateReadTransformWithReadStream(CFReadStreamRef) __attribute__((cf_returns_retained));
SecGroupTransformRef SecTransformConnectTransforms(SecTransformRef, CFStringRef, SecTransformRef,
                                                   CFStringRef, SecGroupTransformRef, CFErrorRef *);
extern CFStringRef const kSecTransformInputAttributeName;
extern CFStringRef const kSecTransformOutputAttributeName;
extern CFStringRef const kSecTransformErrorDomain;

enum {
    kSecTransformErrorAttributeNotFound = 1,
    kSecTransformErrorNotInitializedCorrectly = 3,
    kSecTransformErrorMoreThanOneOutput = 4,
    kSecTransformErrorInvalidType = 8,
    kSecTransformErrorInvalidInput = 10,
    kSecTransformErrorUnsupportedAttribute = 12,
    kSecTransformInvalidArgument = 21
};
Boolean SecTransformSetAttribute(SecTransformRef transform, CFStringRef key, CFTypeRef value, CFErrorRef *error);
CFTypeRef SecTransformGetAttribute(SecTransformRef transform, CFStringRef key);
CFTypeRef SecTransformExecute(SecTransformRef transform, CFErrorRef *error) __attribute__((cf_returns_retained));

#ifdef __cplusplus
}
#endif
