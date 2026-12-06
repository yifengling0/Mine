/* SPDX-License-Identifier: MIT -- own key/query values, no account or secret operations. */
#import <Foundation/Foundation.h>
#import <CoreFoundation/CoreFoundation.h>
#import <Security/Security.h>
#include <mach/mach.h>
#include <stdio.h>
#include <string.h>
#include <unistd.h>
_Static_assert(sizeof(OSStatus)==4,"OSStatus ABI");
_Static_assert(sizeof(CFStringRef)==8,"CFStringRef LP64 ABI");
_Static_assert(errSecItemNotFound==-25300 && errSecDuplicateItem==-25299,"public item status ABI");
_Static_assert(errSecNotAvailable==-25291 && errSecAuthFailed==-25293,"public service status ABI");
_Static_assert(errSecInteractionNotAllowed==-25308 && errSecMissingEntitlement==-34018,"public authorization status ABI");
static unsigned checks,failed;
#define CHECK(x) do {checks++;if(!(x)){failed++;fprintf(stderr,"line %d: %s\n",__LINE__,#x);}}while(0)

static void checkRunningCode(void) {
    audit_token_t token = {0};
    mach_msg_type_number_t count = TASK_AUDIT_TOKEN_COUNT;
    CHECK(task_info(mach_task_self(), TASK_AUDIT_TOKEN, (task_info_t)&token, &count) == KERN_SUCCESS);
    CHECK(count == TASK_AUDIT_TOKEN_COUNT && token.val[5] == (uint32_t)getpid());

    NSDictionary *byPID = @{(id)kSecGuestAttributePid: @(getpid())};
    NSDictionary *byAudit = @{(id)kSecGuestAttributeAudit: [NSData dataWithBytes:&token length:sizeof(token)]};
    SecCodeRef selfCode = NULL;
    CHECK(SecCodeCopySelf(0, &selfCode) == errSecSuccess && selfCode);
    for (NSDictionary *attributes in @[byPID, byAudit]) {
        SecCodeRef guest = NULL;
        CHECK(SecCodeCopyGuestWithAttributes(NULL, (CFDictionaryRef)attributes, 0, &guest) == errSecSuccess);
        CHECK(guest && CFGetTypeID(guest) == SecCodeGetTypeID());
        if (guest) CFRelease(guest);
    }

    SecCodeRef unchanged = selfCode;
    token.val[5] ^= 1;
    NSDictionary *otherAudit = @{(id)kSecGuestAttributeAudit: [NSData dataWithBytes:&token length:sizeof(token)]};
    NSDictionary *otherPID = @{(id)kSecGuestAttributePid: @(getpid() + 1)};
    NSDictionary *fractionalPID = @{(id)kSecGuestAttributePid: @1.5};
    CHECK(SecCodeCopyGuestWithAttributes(NULL, (CFDictionaryRef)otherAudit, 0, &unchanged) == errSecCSNoSuchCode);
    CHECK(SecCodeCopyGuestWithAttributes(NULL, (CFDictionaryRef)otherPID, 0, &unchanged) == errSecCSNoSuchCode);
    CHECK(SecCodeCopyGuestWithAttributes(NULL, (CFDictionaryRef)fractionalPID, 0, &unchanged) == errSecCSInvalidAttributeValues);
    CHECK(unchanged == selfCode);
    CFErrorRef error = NULL;
    OSStatus status = SecCodeCheckValidity(selfCode, 0, NULL);
    CHECK(SecCodeCheckValidityWithErrors(selfCode, 0, NULL, &error) == status);
    CHECK(status ? error && CFErrorGetCode(error) == status &&
                   CFEqual(CFErrorGetDomain(error), (CFStringRef)NSOSStatusErrorDomain) : !error);
    if (error) CFRelease(error);
    if (selfCode) CFRelease(selfCode);
}

int main(void){@autoreleasepool{
    checkRunningCode();
    const struct {CFStringRef key;const char *literal;} facts[]={
        {kSecAttrAccessGroup,"agrp"},{kSecAttrAccessible,"pdmn"},{kSecAttrAccessibleWhenUnlocked,"ak"},
        {kSecAttrAccount,"acct"},{kSecAttrGeneric,"gena"},{kSecAttrService,"svce"},{kSecAttrSynchronizable,"sync"},
        {kSecClassGenericPassword,"genp"},{kSecClassKey,"keys"},{kSecMatchLimitOne,"m_LimitOne"},
        {kSecReturnAttributes,"r_Attributes"},{kSecReturnData,"r_Data"},{kSecValueData,"v_Data"}};
    CFMutableDictionaryRef dictionary=CFDictionaryCreateMutable(NULL,0,&kCFTypeDictionaryKeyCallBacks,&kCFTypeDictionaryValueCallBacks);
    CHECK(dictionary!=NULL);
    for(unsigned i=0;i<sizeof(facts)/sizeof(facts[0]);i++){
        char bytes[48]={0};
        CHECK(facts[i].key && CFGetTypeID(facts[i].key)==CFStringGetTypeID());
        CHECK(CFStringGetCString(facts[i].key,bytes,sizeof(bytes),kCFStringEncodingUTF8) && !strcmp(bytes,facts[i].literal));
        CFStringRef independent=CFStringCreateWithCString(NULL,facts[i].literal,kCFStringEncodingUTF8);
        CFTypeRef retained=CFRetain(facts[i].key);CHECK(retained==facts[i].key && CFEqual(independent,facts[i].key));CFRelease(retained);
        CFDictionarySetValue(dictionary,independent,facts[i].key);CFRelease(independent);
    }
    CHECK(CFDictionaryGetCount(dictionary)==13);
    for(unsigned i=0;i<sizeof(facts)/sizeof(facts[0]);i++)CHECK(CFEqual(CFDictionaryGetValue(dictionary,facts[i].key),facts[i].key));
    CFRelease(dictionary);
    /* This value-only probe must not contact a real keychain service.
       Certificate storage remains explicitly unavailable; generic-password
       behavior is exercised only by the isolated real-service controller. */
    NSDictionary *query=@{(id)kSecClass:(id)kSecClassCertificate,(id)kSecAttrAccount:@"mine-own-fixture-account",
        (id)kSecAttrService:@"mine-own-fixture-service",(id)kSecReturnAttributes:@YES};
    CFTypeRef result=(void *)1;
    CHECK(SecItemCopyMatching((CFDictionaryRef)query,&result)==errSecUnimplemented && !result);
    result=(void *)1;CHECK(SecItemCopyMatching(NULL,&result)==errSecParam && !result);
    result=(void *)1;CHECK(SecItemCopyMatching((CFDictionaryRef)CFSTR("not a query"),&result)==errSecParam && !result);
    CHECK(SecItemCopyMatching((CFDictionaryRef)query,NULL)==errSecUnimplemented);
    CHECK(CFEqual(kSecAttrAccessGroup,CFSTR("agrp")) && CFEqual(kSecReturnAttributes,CFSTR("r_Attributes")));
    printf("Security public key values: checks=%u failed=%u; keychain unavailable as required\n",checks,failed);
    return failed?1:0;
}}
