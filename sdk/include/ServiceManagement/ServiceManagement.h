/* SPDX-License-Identifier: MIT */
#pragma once
#include <CoreFoundation/CFArray.h>
#include <CoreFoundation/CFString.h>
#include <CoreFoundation/CFDictionary.h>
#include <CoreFoundation/CFError.h>
typedef struct AuthorizationOpaqueRef *AuthorizationRef;
#ifdef __cplusplus
extern "C" {
#endif
extern const CFStringRef kSMDomainUserLaunchd, kSMDomainSystemLaunchd;
Boolean SMJobSubmit(CFStringRef,CFDictionaryRef,AuthorizationRef,CFErrorRef *);
Boolean SMJobRemove(CFStringRef,CFStringRef,AuthorizationRef,Boolean,CFErrorRef *);
CFDictionaryRef SMJobCopyDictionary(CFStringRef,CFStringRef);
CFArrayRef SMCopyAllJobDictionaries(CFStringRef);
Boolean SMLoginItemSetEnabled(CFStringRef identifier, Boolean enabled);
#ifdef __cplusplus
}
#endif
