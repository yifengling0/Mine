/* SPDX-License-Identifier: MIT -- ordinary public objects/ownership and failures. */
#import <Foundation/Foundation.h>
#import <CoreFoundation/CoreFoundation.h>
#import <Security/Security.h>
#include <string.h>
#include <stdlib.h>
#include <stdio.h>
#include "security-certificate-der.h"
static int checks,failed;
#define CHECK(x) do {checks++;if(!(x)){failed++;fprintf(stderr,"failed %d: %s\n",__LINE__,#x);}} while(0)
static int item(const unsigned char **cursor,const unsigned char *end,unsigned char tag,
                const unsigned char **bytes,size_t *size) {
    const unsigned char *p=*cursor;
    if(p>=end || *p++!=tag || p>=end)return 0;
    size_t n=*p++;
    if(n&128){unsigned count=n&127;n=0;if(!count||count>sizeof(n)||(size_t)(end-p)<count)return 0;while(count--)n=(n<<8)|*p++;}
    if(n>(size_t)(end-p))return 0;
    *bytes=p;*size=n;*cursor=p+n;return 1;
}

static void checkAccess(void) {
    SecRequirementRef requirement = NULL;
    CHECK(SecRequirementCreateWithString(CFSTR("identifier \"mine.test\""), 0, &requirement) == 0 && requirement);
    SecTrustedApplicationRef app = NULL;
    CHECK(SecTrustedApplicationCreateFromRequirement(NULL, requirement, &app) == 0 && app);
    CHECK(app && CFGetTypeID(app) == SecTrustedApplicationGetTypeID());
    if (!app || !requirement) return;
    SecRequirementRef recovered = NULL;
    CHECK(SecTrustedApplicationCopyRequirement(app, &recovered) == 0 && recovered == requirement);
    if (recovered) CFRelease(recovered);
    CFDataRef data = NULL;
    CHECK(SecTrustedApplicationCopyData(app, &data) == 0 && data &&
          CFDataGetLength(data) == 9 && !strcmp((const char *)CFDataGetBytePtr(data), "csreq://"));
    if (data) CFRelease(data);
    CFRelease(requirement);

    NSMutableArray *applications = [NSMutableArray arrayWithObject:(id)app];
    SecAccessRef access = NULL;
    CHECK(SecAccessCreate(CFSTR("Example item"), (CFArrayRef)applications, &access) == 0 && access);
    CHECK(access && CFGetTypeID(access) == SecAccessGetTypeID());
    [applications removeAllObjects];
    if (!access) { CFRelease(app); return; }
    CFArrayRef entries = NULL;
    CHECK(SecAccessCopyACLList(access, &entries) == 0 && entries && CFArrayGetCount(entries) == 3);
    if (entries) CFRelease(entries);
    CFArrayRef matching = SecAccessCopyMatchingACLList(access, kSecACLAuthorizationDecrypt);
    CHECK(matching && CFArrayGetCount(matching) == 1);
    if (matching && CFArrayGetCount(matching) == 1) {
        SecACLRef acl = (SecACLRef)CFArrayGetValueAtIndex(matching, 0);
        CHECK(CFGetTypeID(acl) == SecACLGetTypeID());
        CFArrayRef apps = NULL;
        CFStringRef description = NULL;
        SecKeychainPromptSelector prompt = 0xa5a5;
        CHECK(SecACLCopyContents(acl, &apps, &description, &prompt) == 0 &&
              apps && CFArrayGetCount(apps) == 1 && CFArrayGetValueAtIndex(apps, 0) == app &&
              description && CFEqual(description, CFSTR("Example item")) && prompt == 0);
        if (apps) CFRelease(apps);
        if (description) CFRelease(description);
        CHECK(SecACLSetContents(acl, (CFArrayRef)@[@"invalid"], CFSTR("invalid"), 0) == errSecParam);
        CHECK(SecACLSetContents(acl, (CFArrayRef)@[], CFSTR("Changed"), 1) == 0);
        struct { SecKeychainPromptSelector value, guard; } typed = {0, 0xace1};
        CHECK(SecACLCopyContents(acl, &apps, &description, &typed.value) == 0 &&
              apps && CFArrayGetCount(apps) == 0 && CFEqual(description, CFSTR("Changed")) &&
              typed.value == 1 && typed.guard == 0xace1);
        if (apps) CFRelease(apps);
        if (description) CFRelease(description);
    }
    if (matching) CFRelease(matching);
    CFRelease(access);
    CFRelease(app);
}

static void checkAsymmetric(const char *privatePath, const char *publicPath) {
    _Static_assert(sizeof(CSSM_KEYHEADER) == 76 && sizeof(CSSM_KEY) == 96, "CSSM key ABI");
    _Static_assert(sizeof(CSSM_CONTEXT_ATTRIBUTE) == 16, "CSSM context attribute ABI");
    const char *paths[] = {publicPath, privatePath};
    const CFStringRef classes[] = {kSecAttrKeyClassPublic, kSecAttrKeyClassPrivate};
    CSSM_CC_HANDLE contexts[2] = {0};
    CSSM_CONTEXT_ATTRIBUTE mode = {CSSM_ATTRIBUTE_MODE, sizeof(uint32_t), {.Uint32 = CSSM_ALGMODE_PKCS1_EME_OAEP}};
    for (unsigned index = 0; index < 2; index++) {
        NSData *data = [NSData dataWithContentsOfFile:[NSString stringWithUTF8String:paths[index]]];
        SecKeyRef key = SecKeyCreateWithData((CFDataRef)data, (CFDictionaryRef)@{
            (id)kSecAttrKeyType: (id)kSecAttrKeyTypeRSA, (id)kSecAttrKeyClass: (id)classes[index]
        }, NULL);
        CHECK(key != NULL);
        if (!key) break;
        const CSSM_KEY *descriptor = NULL;
        CSSM_CSP_HANDLE provider = 0;
        CHECK(SecKeyGetCSPHandle(key, &provider) == 0 && provider);
        CHECK(SecKeyGetCSSMKey(key, &descriptor) == 0 && descriptor &&
              descriptor->KeyHeader.BlobType == CSSM_KEYBLOB_REFERENCE &&
              descriptor->KeyHeader.KeyClass == index && descriptor->KeyData.Length == sizeof(uint64_t));
        CHECK(CSSM_CSP_CreateAsymmetricContext(provider, CSSM_ALGID_RSA, NULL, descriptor,
                                              CSSM_PADDING_PKCS1, &contexts[index]) == 0);
        CFRelease(key);
        CHECK(CSSM_UpdateContextAttributes(contexts[index], 1, &mode) == 0);
        CSSM_CONTEXT_ATTRIBUTE invalid[] = {
            {CSSM_ATTRIBUTE_MODE, sizeof(uint32_t), {.Uint32 = CSSM_ALGMODE_NONE}},
            {CSSM_ATTRIBUTE_PADDING, sizeof(uint32_t), {.Uint32 = 99}},
        };
        CHECK(CSSM_UpdateContextAttributes(contexts[index], 2, invalid) == CSSMERR_CSP_INVALID_ATTR_PADDING);
    }
    if (contexts[0] && contexts[1]) {
        uint8_t first[] = "Mine", second[] = " CSSM";
        CSSM_DATA input[] = {{sizeof(first) - 1, first}, {sizeof(second) - 1, second}};
        CSSM_DATA cipher = {0}, remainder = {0};
        size_t written = 0;
        CHECK(CSSM_EncryptData(contexts[0], input, 2, &cipher, 1, &written, &remainder) == 0 &&
              cipher.Data && cipher.Length == written && written == 256 && !remainder.Length);
        if (cipher.Data) {
            uint8_t firstPart[4] = {0}, secondPart[8] = {0};
            CSSM_DATA clear[] = {{sizeof(firstPart), firstPart}, {sizeof(secondPart), secondPart}};
            CHECK(CSSM_DecryptData(contexts[1], &cipher, 1, clear, 2, &written, NULL) == 0 && written == 9 &&
                  clear[0].Length == 4 && clear[1].Length == 5 &&
                  !memcmp(firstPart, first, 4) && !memcmp(secondPart, second, 5));
            free(cipher.Data);
        }
    }
    for (unsigned index = 0; index < 2; index++) {
        if (!contexts[index]) continue;
        CHECK(CSSM_DeleteContext(contexts[index]) == 0);
        CHECK(CSSM_UpdateContextAttributes(contexts[index], 1, &mode) == CSSMERR_CSP_INVALID_CONTEXT_HANDLE);
    }
}

int main(int argc, char **argv){@autoreleasepool{
    checkAccess();
    if (argc == 3) checkAsymmetric(argv[1], argv[2]);
    CHECK(sizeof(CSSM_X509_NAME)==16 && sizeof(CSSM_X509_RDN)==16 && sizeof(CSSM_X509_TYPE_VALUE_PAIR)==40);
    unsigned char *owned=malloc(sizeof(certificate_der));memcpy(owned,certificate_der,sizeof(certificate_der));
    CSSM_DATA der={sizeof(certificate_der),owned};SecCertificateRef certificate=NULL,duplicate=NULL;
    CHECK(SecCertificateCreateFromData(&der,3,2,&certificate)==0 && certificate);free(owned);
    der=(CSSM_DATA){sizeof(certificate_der),(uint8_t *)certificate_der};
    CHECK(SecCertificateCreateFromData(&der,3,3,&duplicate)==0 && duplicate);
    if(!certificate||!duplicate)return 1;
    CHECK(CFGetTypeID(certificate)==SecCertificateGetTypeID());
    CHECK(CFEqual(certificate,duplicate) && [(id)certificate hash]==[(id)duplicate hash]);
    CHECK(!CFEqual(certificate,CFSTR("other")));
    CSSM_DATA borrowed={0,NULL};CHECK(SecCertificateGetData(certificate,&borrowed)==0 && borrowed.Length==sizeof(certificate_der) && !memcmp(borrowed.Data,certificate_der,sizeof(certificate_der)));
    CFDataRef copy=SecCertificateCopyData(certificate);CHECK(copy && CFGetTypeID(copy)==CFDataGetTypeID() && CFDataGetLength(copy)==sizeof(certificate_der));
    const CSSM_X509_NAME *subject=NULL;
    CHECK(SecCertificateGetSubject(certificate,&subject)==0 && subject && subject->numberOfRDNs==1);
    CHECK(subject->RelativeDistinguishedName[0].numberOfPairs==1);
    const CSSM_X509_TYPE_VALUE_PAIR *pair=subject->RelativeDistinguishedName[0].AttributeTypeAndValue;
    const unsigned char common_name[]={0x55,4,3};
    CHECK(pair->type.Length==3 && !memcmp(pair->type.Data,common_name,3));
    CHECK(pair->value.Length==strlen("Mine CSSM source fixture") && !memcmp(pair->value.Data,"Mine CSSM source fixture",pair->value.Length));
    CSSM_CL_HANDLE cl=0;CHECK(SecCertificateGetCLHandle(certificate,&cl)==0 && cl);
    CHECK(CSSM_CL_CertVerify(cl, 0, &borrowed, &borrowed, NULL, 0) == CSSM_OK);
    CHECK(CSSM_CL_CertVerify(cl, 0, &borrowed, NULL, NULL, 0) == CSSMERR_CL_INVALID_CONTEXT_HANDLE);
    CHECK(CSSM_CL_CertVerify(cl, 42, &borrowed, &borrowed, NULL, 0) == CSSMERR_CL_INVALID_CONTEXT_HANDLE);
    CHECK(CSSM_CL_CertVerify(cl, 0, &borrowed, &borrowed, NULL, 1) == CSSMERR_CL_SCOPE_NOT_SUPPORTED);
    uint8_t invalidSignature[sizeof(certificate_der)];
    memcpy(invalidSignature, certificate_der, sizeof(invalidSignature));
    invalidSignature[sizeof(invalidSignature) - 1] ^= 1;
    CSSM_DATA tampered = {sizeof(invalidSignature), invalidSignature};
    CHECK(CSSM_CL_CertVerify(cl, 0, &tampered, &borrowed, NULL, 0) == CSSMERR_CSP_VERIFY_FAILED);
    tampered.Length--;
    CHECK(CSSM_CL_CertVerify(cl, 0, &tampered, &borrowed, NULL, 0) == CSSMERR_CL_UNKNOWN_FORMAT);
    CSSM_HANDLE cached=0;CHECK(CSSM_CL_CertCache(cl,&borrowed,&cached)==0 && cached);CHECK(CSSM_CL_CertAbortCache(cl,cached)==0);
    CFErrorRef error=NULL;CFDataRef issuer=SecCertificateCopyNormalizedIssuerContent(certificate,&error);
    CHECK(issuer && !error);
    if(issuer){
        const unsigned char *p=CFDataGetBytePtr(issuer),*end=p+CFDataGetLength(issuer),*set,*sequence,*oid,*value;size_t ns,nq,no,nv;
        CHECK(item(&p,end,0x31,&set,&ns) && p==end);
        p=set;CHECK(item(&p,set+ns,0x30,&sequence,&nq) && p==set+ns);
        p=sequence;CHECK(item(&p,sequence+nq,6,&oid,&no) && no==3 && !memcmp(oid,common_name,3));
        CHECK(item(&p,sequence+nq,12,&value,&nv) && p==sequence+nq && nv==strlen("MINE CSSM SOURCE FIXTURE") && !memcmp(value,"MINE CSSM SOURCE FIXTURE",nv));
        CFRelease(issuer);
    }
    error=NULL;CHECK(!SecCertificateCopyNormalizedIssuerContent(NULL,&error) && error && CFGetTypeID(error)==CFErrorGetTypeID() && [(NSError *)error code]==errSecInvalidCertificateRef);if(error)CFRelease(error);
    SecCertificateRef bad=(void *)1;CSSM_DATA truncated={sizeof(certificate_der)-1,(uint8_t *)certificate_der};
    CHECK(SecCertificateCreateFromData(&truncated,3,3,&bad)==errSecDecode && !bad);
    CHECK(SecCertificateCreateFromData(&der,99,3,&bad)==errSecUnknownFormat && !bad);
    CHECK(SecCertificateCreateFromData(&der,3,99,&bad)==errSecUnknownFormat && !bad);
    CHECK(SecCertificateGetData(NULL,&borrowed)==errSecInvalidCertificateRef && !borrowed.Data && !borrowed.Length);
    CHECK(SecCertificateGetSubject(NULL,&subject)==errSecInvalidCertificateRef && !subject);
    CHECK(SecCertificateGetCLHandle(NULL,&cl)==errSecInvalidCertificateRef && !cl);
    CFRetain(certificate);CFRelease(certificate);CFDataRef retainedCopy=SecCertificateCopyData(certificate);CHECK(retainedCopy!=NULL);if(retainedCopy)CFRelease(retainedCopy);
    CFRelease(certificate);CFRelease(duplicate);CHECK(!memcmp(CFDataGetBytePtr(copy),certificate_der,sizeof(certificate_der)));CFRelease(copy);
    const struct {CFStringRef key;const char *value;} keys[]={
        {kSecAttrSubject,"subj"},{kSecClass,"class"},{kSecClassCertificate,"cert"},{kSecMatchLimit,"m_Limit"},
        {kSecMatchLimitAll,"m_LimitAll"},{kSecMatchSearchList,"m_SearchList"},{kSecReturnRef,"r_Ref"},
        {kSecPolicyOid,"SecPolicyOid"},{kSecPolicyAppleSSL,"1.2.840.113635.100.1.3"}
    };
    for(unsigned i=0;i<sizeof(keys)/sizeof(keys[0]);i++)CHECK(CFGetTypeID(keys[i].key)==CFStringGetTypeID() && [(id)keys[i].key isEqual:[NSString stringWithUTF8String:keys[i].value]]);
    NSMutableString *host=[NSMutableString stringWithString:@"example.test"];
    SecPolicyRef policy=SecPolicyCreateSSL(YES,(CFStringRef)host);[host setString:@"changed.test"];
    CHECK(policy && CFGetTypeID(policy)==SecPolicyGetTypeID());
    CFDictionaryRef properties=SecPolicyCopyProperties(policy);
    CHECK(properties && [[(NSDictionary *)properties objectForKey:(id)kSecPolicyOid]isEqual:(id)kSecPolicyAppleSSL]);
    CHECK([[(NSDictionary *)properties objectForKey:@"SecPolicyName"]isEqual:@"example.test"] && ![[(NSDictionary *)properties objectForKey:@"SecPolicyClient"]boolValue]);CFRelease(properties);CFRelease(policy);
    policy=SecPolicyCreateRevocation(19);properties=SecPolicyCopyProperties(policy);
    CHECK(policy && [[(NSDictionary *)properties objectForKey:@"SecPolicyRevocationFlags"]unsignedLongValue]==19);CFRelease(properties);CFRelease(policy);
    CHECK(!SecPolicyCreateRevocation((CFOptionFlags)1<<20));
    SecPolicySearchRef search=NULL;CSSM_DATA options={4,(uint8_t *)"test"};
    CHECK(SecPolicySearchCreate(3,&CSSMOID_APPLE_TP_REVOCATION_CRL,&options,&search)==0 && search);
    policy=NULL;CHECK(SecPolicySearchCopyNext(search,&policy)==0 && policy);
    SecPolicyRef exhausted=(void *)1;CHECK(SecPolicySearchCopyNext(search,&exhausted)==errSecPolicyNotFound && !exhausted);
    CFRelease(search);properties=SecPolicyCopyProperties(policy);CHECK([[(NSDictionary *)properties objectForKey:(id)kSecPolicyOid]isEqual:@"1.2.840.113635.100.1.6"]);CFRelease(properties);CFRelease(policy);
    CHECK(SecPolicySearchCreate(3,&CSSMOID_MD5WithRSA,NULL,&search)==errSecPolicyNotFound && !search);
    CFTypeRef result=(void *)1;CHECK(SecItemCopyMatching((CFDictionaryRef)@{(id)kSecClass:(id)kSecClassCertificate},&result)==errSecUnimplemented && !result);
    CHECK(SecItemCopyMatching((CFDictionaryRef)CFSTR("bad"),&result)==errSecParam && !result);
    CFArrayRef list=(void *)1;CHECK(SecKeychainCopySearchList(&list)==errSecUnimplemented && !list);
    SecKeychainRef keychain=(void *)1;CHECK(SecKeychainOpen("/tmp/mine-no-keychain",&keychain)==errSecNoSuchKeychain && !keychain);
    SecTrustRef trust=(void *)1;CHECK(SecTrustCreateWithCertificates(CFSTR("not-a-certificate"),NULL,&trust)==errSecParam && !trust);
    SecCertificateRef trustCertificate=NULL;CHECK(SecCertificateCreateFromData(&der,3,3,&trustCertificate)==0);CHECK(SecTrustCreateWithCertificates(trustCertificate,NULL,&trust)==0 && trust);CFRelease(trustCertificate);
    CFArrayRef trustProperties = SecTrustCopyProperties(trust);
    CHECK(trustProperties && !CFArrayGetCount(trustProperties));
    if (trustProperties) CFRelease(trustProperties);
    SecKeyRef modernKey = SecTrustCopyKey(trust);
    SecKeyRef legacyKey = SecTrustCopyPublicKey(trust);
    CHECK(SecTrustGetCertificateCount(trust)==1 && modernKey && legacyKey);
    trustProperties = SecTrustCopyProperties(trust);
    NSArray *evaluatedProperties = (NSArray *)trustProperties;
    CHECK(evaluatedProperties.count == 1);
    NSDictionary *leaf = evaluatedProperties.firstObject;
    CHECK([leaf[(id)kSecPropertyTypeTitle] isEqual:@"Mine CSSM source fixture"]);
    CHECK([leaf[(id)kSecPropertyTypeError] length] > 0);
    if (trustProperties) CFRelease(trustProperties);
    CFRelease(trust);
    if (modernKey) CFRelease(modernKey);
    if (legacyKey) CFRelease(legacyKey);
    SecTrustResultType verdict=1;CHECK(SecTrustEvaluate(NULL,&verdict)==errSecParam && verdict==kSecTrustResultInvalid);
    list=(void *)1;CHECK(SecTrustSettingsCopyCertificates(0,&list)==errSecNoTrustSettings && !list);
    CHECK(SecTrustSettingsCopyCertificates(99,&list)==errSecParam && !list);
    printf("Security certificate/policy: checks=%d failed=%d\n",checks,failed);return failed?1:0;
}}
