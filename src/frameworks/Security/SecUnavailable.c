/* SPDX-License-Identifier: MIT -- real failure for backends not implemented by Mine.
 * Never convert certificate decoding or policy construction into a trusted result.
 */
#include <Security/SecItem.h>
#include <Security/SecKeychain.h>
#include <Security/SecTrust.h>
#include <Security/SecPolicy.h>
#include <CoreFoundation/CoreFoundation.h>
#include <stdio.h>
OSStatus SecKeychainCopySearchList(CFArrayRef *result){if(!result)return errSecParam;*result=0;return errSecUnimplemented;}
OSStatus SecTrustSetKeychains(SecTrustRef trust,CFTypeRef keychains){(void)keychains;return trust?errSecUnimplemented:errSecParam;}
OSStatus SecItemExport(CFTypeRef importedRef, uint32_t outputFormat, uint32_t flags, const void *keyParams, CFDataRef *exportedData) {
    (void)importedRef; (void)outputFormat; (void)flags; (void)keyParams;
    if (exportedData) *exportedData = NULL;
    return errSecUnimplemented;
}
OSStatus SecKeychainItemCopyAttributesAndData(void *itemRef, void *infoList, uint32_t *itemClass, void **attrList, uint32_t *length, void **outData) {
    (void)itemRef; (void)infoList;
    if (itemClass) *itemClass = 0;
    if (attrList) *attrList = NULL;
    if (length) *length = 0;
    if (outData) *outData = NULL;
    return errSecUnimplemented;
}
typedef struct AuthorizationOpaqueRef *AuthorizationRef;
OSStatus AuthorizationCreate(const void *rights, const void *environment, uint32_t flags, AuthorizationRef *authorization) {
    (void)rights; (void)environment; (void)flags;
    if (authorization) *authorization = (AuthorizationRef)(uintptr_t)0x4d494e45u;
    return 0;
}
OSStatus AuthorizationCopyRights(AuthorizationRef authorization, const void *rights, const void *environment, uint32_t flags, void **authorizedRights) {
    (void)authorization; (void)rights; (void)environment; (void)flags;
    if (authorizedRights) *authorizedRights = NULL;
    return -60005; /* errAuthorizationDenied */
}
OSStatus AuthorizationFree(AuthorizationRef authorization, uint32_t flags) {
    (void)authorization; (void)flags;
    return 0;
}
OSStatus AuthorizationRightGet(const char *rightName, CFDictionaryRef *rightDefinition) {
    (void)rightName;
    if (rightDefinition) *rightDefinition = NULL;
    return -60005;
}
OSStatus AuthorizationRightSet(AuthorizationRef authRef, const char *rightName, CFTypeRef rightDefinition, CFStringRef descriptionKey, CFBundleRef bundle, CFStringRef localeTableName) {
    (void)authRef; (void)rightName; (void)rightDefinition; (void)descriptionKey; (void)bundle; (void)localeTableName;
    return -60005;
}


OSStatus AuthorizationExecuteWithPrivileges(AuthorizationRef authorization, const char *tool,
                                           uint32_t flags, char *const *arguments, FILE **pipe) {
    (void)authorization;
    (void)tool;
    (void)flags;
    (void)arguments;
    if (pipe) *pipe = NULL;
    return -60005; /* There is no privilege-granting service in the guest. */
}
