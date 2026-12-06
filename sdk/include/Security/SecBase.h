/* SPDX-License-Identifier: MIT -- public status code and opaque reference ABI facts. */
#pragma once
#include <CoreFoundation/CFBase.h>
#include <CoreFoundation/CFString.h>
#include <stdint.h>
typedef int32_t OSStatus;
#define errSecSuccess 0
#define errSecBufferTooSmall (-25301)
#define errSecUnimplemented (-4)
#define errSecParam (-50)
#define errSecAllocate (-108)
#define errSecUnknownFormat (-25257)
#define errSecDecode (-26275)
#define errSecVerifyFailed (-67808)
#define errSecTrustNotAvailable (-25245)
#define errSecInvalidCertificateRef (-67690)

#define errSecInvalidSearchRef (-25305)
#define errSecPolicyNotFound (-25241)

/* Public status ABI values, not results synthesized by a storage backend. */
#define errSecNotAvailable (-25291)
#define errSecAuthFailed (-25293)
#define errSecDuplicateItem (-25299)
#define errSecItemNotFound (-25300)
#define errSecDataTooLarge (-25302)
#define errSecNoSuchAttr (-25303)
#define errSecInvalidItemRef (-25304)
#define errSecNoTrustSettings (-25263)
#define errSecInteractionNotAllowed (-25308)
#define errSecMissingEntitlement (-34018)

#ifdef __cplusplus
extern "C" {
#endif
CFStringRef SecCopyErrorMessageString(OSStatus status, void *reserved);
#ifdef __cplusplus
}
#endif

#define errSecIO (-36)
#define errSecInternalComponent (-2070)

#define errSecNoSuchKeychain (-25294)
#define errSecInvalidKeychain (-25295)
#define errSecDuplicateKeychain (-25296)
#define errSecDuplicateCallback (-25297)
#define errSecInvalidCallback (-25298)
