/* SPDX-License-Identifier: MIT */
#pragma once
#include <CoreFoundation/CoreFoundation.h>
#include <Security/SecKeychain.h>
#include <Security/SecStaticCode.h>
typedef const struct __SecACL *SecACLRef;
typedef const struct __SecTrustedApplication *SecTrustedApplicationRef;
typedef uint16_t SecKeychainPromptSelector;
#ifdef __cplusplus
extern "C" {
#endif
extern const CFStringRef kSecACLAuthorizationAny, kSecACLAuthorizationChangeACL;
extern const CFStringRef kSecACLAuthorizationEncrypt, kSecACLAuthorizationDecrypt;
extern const CFStringRef kSecACLAuthorizationSign, kSecACLAuthorizationMAC, kSecACLAuthorizationDerive;
extern const CFStringRef kSecACLAuthorizationExportClear, kSecACLAuthorizationExportWrapped;
CFTypeID SecAccessGetTypeID(void);
CFTypeID SecACLGetTypeID(void);
CFTypeID SecTrustedApplicationGetTypeID(void);
OSStatus SecAccessCreate(CFStringRef, CFArrayRef, SecAccessRef *);
OSStatus SecAccessCopyACLList(SecAccessRef, CFArrayRef *);
CFArrayRef SecAccessCopyMatchingACLList(SecAccessRef, CFTypeRef);
OSStatus SecACLCopyContents(SecACLRef, CFArrayRef *, CFStringRef *, SecKeychainPromptSelector *);
OSStatus SecACLSetContents(SecACLRef, CFArrayRef, CFStringRef, SecKeychainPromptSelector);
CFArrayRef SecACLCopyAuthorizations(SecACLRef);
OSStatus SecTrustedApplicationCreateFromPath(const char *, SecTrustedApplicationRef *);
OSStatus SecTrustedApplicationCreateFromRequirement(const char *, SecRequirementRef, SecTrustedApplicationRef *);
OSStatus SecTrustedApplicationCopyData(SecTrustedApplicationRef, CFDataRef *);
OSStatus SecTrustedApplicationCopyRequirement(SecTrustedApplicationRef, SecRequirementRef *);
#ifdef __cplusplus
}
#endif
