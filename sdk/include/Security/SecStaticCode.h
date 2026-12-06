/* SPDX-License-Identifier: MIT */
#pragma once
#include <CoreFoundation/CFError.h>
#include <CoreFoundation/CFURL.h>
#include <Security/SecBase.h>

typedef const struct __SecStaticCode *SecStaticCodeRef;
typedef const struct __SecCode *SecCodeRef;
typedef const struct __SecRequirement *SecRequirementRef;
typedef uint32_t SecCSFlags;
enum { kSecCSDefaultFlags=0, kSecCSInternalInformation=1, kSecCSSigningInformation=2,
       kSecCSRequirementInformation=4, kSecCSDynamicInformation=8, kSecCSContentInformation=16,
       kSecCSSkipResourceDirectory=32, kSecCSCalculateCMSDigest=64 };
enum { kSecCSNoNetworkAccess = 1u << 29 };
enum { errSecCSInvalidObjectRef=-67071, errSecCSNoSuchCode=-67065, errSecCSUnsigned=-67062,
       errSecCSSignatureFailed=-67061, errSecCSBadObjectFormat=-67049, errSecCSNotSupported=-67037 };
enum { errSecCSInvalidFlags=-67070, errSecCSReqInvalid=-67052,
       errSecCSReqUnsupported=-67051, errSecCSReqFailed=-67050 };
enum { errSecCSUnsupportedGuestAttributes=-67067, errSecCSInvalidAttributeValues=-67066,
       errSecCSNotAHost=-67046 };

#ifdef __cplusplus
extern "C" {
#endif
extern const CFStringRef kSecCodeInfoIdentifier, kSecCodeInfoFlags, kSecCodeInfoTeamIdentifier;
extern const CFStringRef kSecCodeInfoMainExecutable, kSecCodeInfoUnique, kSecCodeInfoDigestAlgorithm, kSecCodeInfoCMS;
extern const CFStringRef kSecCodeInfoEntitlements, kSecCodeInfoEntitlementsDict;
extern const CFStringRef kSecCodeSignerEntitlements;
extern const CFStringRef kSecCodeSignerIdentity;
extern const CFStringRef kSecCodeSignerFlags;
extern const CFStringRef kSecCodeInfoPList;
extern const CFStringRef kSecGuestAttributePid;
extern const CFStringRef kSecGuestAttributeAudit;
extern const CFStringRef kSecGuestAttributeDynamicCode;
extern const CFStringRef kSecGuestAttributeDynamicCodeInfoPlist;
extern const CFStringRef kSecCFErrorResourceMissing;
extern const CFStringRef kSecCFErrorResourceAltered;
extern const CFStringRef kSecCodeInfoCertificates;
CFTypeID SecCodeGetTypeID(void);
CFTypeID SecStaticCodeGetTypeID(void);
OSStatus SecCodeCopySelf(SecCSFlags, SecCodeRef *);
OSStatus SecCodeCopyGuestWithAttributes(SecCodeRef, CFDictionaryRef, SecCSFlags, SecCodeRef *);
OSStatus SecCodeCopyDesignatedRequirement(SecCodeRef, SecCSFlags, SecRequirementRef *);
OSStatus SecCodeCopySigningInformation(SecStaticCodeRef, SecCSFlags, CFDictionaryRef *);
OSStatus SecCodeCheckValidity(SecCodeRef, SecCSFlags, SecRequirementRef);
OSStatus SecCodeCheckValidityWithErrors(SecCodeRef, SecCSFlags, SecRequirementRef, CFErrorRef *);
OSStatus SecStaticCodeCreateWithPath(CFURLRef, SecCSFlags, SecStaticCodeRef *);
OSStatus SecRequirementCreateWithString(CFStringRef, SecCSFlags, SecRequirementRef *);
CFTypeID SecRequirementGetTypeID(void);
OSStatus SecRequirementCopyString(SecRequirementRef, SecCSFlags, CFStringRef *);
OSStatus SecStaticCodeCheckValidityWithErrors(SecStaticCodeRef, SecCSFlags, SecRequirementRef,
                                             CFErrorRef *);
OSStatus SecStaticCodeCheckValidity(SecStaticCodeRef, SecCSFlags, SecRequirementRef);
#ifdef __cplusplus
}
#endif
