/* SPDX-License-Identifier: MIT */
#pragma once
#include <Security/SecTransform.h>
#ifdef __cplusplus
extern "C" {
#endif

extern CFStringRef const kSecBase64Encoding;
extern CFStringRef const kSecBase32Encoding;
extern CFStringRef const kSecEncodeTypeAttribute;
extern CFStringRef const kSecEncodeLineLengthAttribute;
extern CFStringRef const kSecLineLength64;
extern CFStringRef const kSecLineLength76;

SecTransformRef SecEncodeTransformCreate(CFTypeRef encoding, CFErrorRef *error);

#ifdef __cplusplus
}
#endif
