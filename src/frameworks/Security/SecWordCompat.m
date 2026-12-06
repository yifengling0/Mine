/* SPDX-License-Identifier: MIT -- Security framework CDSA/CSSM, Keychain, Transform & Trust compat for Office 16.55. */
#import <Foundation/Foundation.h>
#import <CoreFoundation/CoreFoundation.h>
#import <Security/Security.h>
#include <stdint.h>
#include <stdlib.h>
#include <string.h>

typedef struct { size_t Length; uint8_t *Data; } MineCSSMData;
typedef struct { uint32_t Data1; uint16_t Data2; uint16_t Data3; uint8_t Data4[8]; } MineCSSMGUID;

/* ---------------- CSSM OIDs & Apple GUIDs ---------------- */
static uint8_t oid_cn[]      = {0x55, 0x04, 0x03};
static uint8_t oid_country[] = {0x55, 0x04, 0x06};
static uint8_t oid_loc[]     = {0x55, 0x04, 0x07};
static uint8_t oid_state[]   = {0x55, 0x04, 0x08};
static uint8_t oid_org[]     = {0x55, 0x04, 0x0A};
static uint8_t oid_ou[]      = {0x55, 0x04, 0x0B};
static uint8_t oid_email[]   = {0x2A, 0x86, 0x48, 0x86, 0xF7, 0x0D, 0x01, 0x09, 0x01};
static uint8_t oid_sha224[]  = {0x60, 0x86, 0x48, 0x01, 0x65, 0x03, 0x04, 0x02, 0x04};
static uint8_t oid_sha256[]  = {0x60, 0x86, 0x48, 0x01, 0x65, 0x03, 0x04, 0x02, 0x01};
static uint8_t oid_sha384[]  = {0x60, 0x86, 0x48, 0x01, 0x65, 0x03, 0x04, 0x02, 0x02};
static uint8_t oid_sha512[]  = {0x60, 0x86, 0x48, 0x01, 0x65, 0x03, 0x04, 0x02, 0x03};

const MineCSSMData CSSMOID_CommonName             = {sizeof(oid_cn), oid_cn};
const MineCSSMData CSSMOID_CountryName            = {sizeof(oid_country), oid_country};
const MineCSSMData CSSMOID_EmailAddress           = {sizeof(oid_email), oid_email};
const MineCSSMData CSSMOID_LocalityName           = {sizeof(oid_loc), oid_loc};
const MineCSSMData CSSMOID_OrganizationName       = {sizeof(oid_org), oid_org};
const MineCSSMData CSSMOID_OrganizationalUnitName = {sizeof(oid_ou), oid_ou};
const MineCSSMData CSSMOID_StateProvinceName      = {sizeof(oid_state), oid_state};
const MineCSSMData CSSMOID_SHA224                 = {sizeof(oid_sha224), oid_sha224};
const MineCSSMData CSSMOID_SHA256                 = {sizeof(oid_sha256), oid_sha256};
const MineCSSMData CSSMOID_SHA384                 = {sizeof(oid_sha384), oid_sha384};
const MineCSSMData CSSMOID_SHA512                 = {sizeof(oid_sha512), oid_sha512};

const MineCSSMGUID gGuidAppleCSP    = {0xE12FE0A0u, 0x1B93u, 0x11D4u, {0x81,0xC1,0x00,0x05,0x02,0x07,0xC1,0xE5}};
const MineCSSMGUID gGuidAppleCSPDL  = {0xE12FE0A1u, 0x1B93u, 0x11D4u, {0x81,0xC1,0x00,0x05,0x02,0x07,0xC1,0xE5}};
const MineCSSMGUID gGuidAppleFileDL = {0xE12FE0A2u, 0x1B93u, 0x11D4u, {0x81,0xC1,0x00,0x05,0x02,0x07,0xC1,0xE5}};
const MineCSSMGUID gGuidAppleX509CL = {0xE12FE0A3u, 0x1B93u, 0x11D4u, {0x81,0xC1,0x00,0x05,0x02,0x07,0xC1,0xE5}};

/* ---------------- String constants ---------------- */
const CFStringRef kSecAttrAccess = CFSTR("accc");
const CFStringRef kSecAttrAccessibleAfterFirstUnlock = CFSTR("ck");
const CFStringRef kSecAttrAccessibleAlways = CFSTR("dk");
const CFStringRef kSecAttrAuthenticationTypeHTMLForm = CFSTR("form");
const CFStringRef kSecAttrAuthenticationTypeMSN = CFSTR("msna");
const CFStringRef kSecAttrAuthenticationTypeNTLM = CFSTR("ntlm");
const CFStringRef kSecAttrCanDecrypt = CFSTR("decr");
const CFStringRef kSecAttrCanDerive = CFSTR("drve");
const CFStringRef kSecAttrCanEncrypt = CFSTR("encr");
const CFStringRef kSecAttrCanUnwrap = CFSTR("unwp");
const CFStringRef kSecAttrCanVerify = CFSTR("vrfy");
const CFStringRef kSecAttrCanWrap = CFSTR("wrap");
const CFStringRef kSecAttrComment = CFSTR("icmt");
const CFStringRef kSecAttrCreator = CFSTR("crtr");
const CFStringRef kSecAttrDescription = CFSTR("desc");
const CFStringRef kSecAttrEffectiveKeySize = CFSTR("esiz");
const CFStringRef kSecAttrIsExtractable = CFSTR("extr");
const CFStringRef kSecAttrIsInvisible = CFSTR("invi");
const CFStringRef kSecAttrIsNegative = CFSTR("nega");
const CFStringRef kSecAttrIsSensitive = CFSTR("sens");
const CFStringRef kSecAttrIssuer = CFSTR("issr");
const CFStringRef kSecAttrKeyClassSymmetric = CFSTR("2");
const CFStringRef kSecAttrKeyType3DES = CFSTR("17");
const CFStringRef kSecAttrKeyTypeAES = CFSTR("2147483649");
const CFStringRef kSecAttrKeyTypeDES = CFSTR("14");
const CFStringRef kSecAttrKeyTypeRC2 = CFSTR("23");
const CFStringRef kSecAttrKeyTypeRC4 = CFSTR("25");
const CFStringRef kSecAttrModificationDate = CFSTR("mdat");
const CFStringRef kSecAttrPublicKeyHash = CFSTR("pkhh");
const CFStringRef kSecAttrRounds = CFSTR("rnds");
const CFStringRef kSecAttrType = CFSTR("type");
const CFStringRef kSecDigestHMACKeyAttribute = CFSTR("HMACKey");
const CFStringRef kSecDigestHMACMD5 = CFSTR("HMAC-MD5");
const CFStringRef kSecDigestLengthAttribute = CFSTR("DigestLength");
const CFStringRef kSecDigestMD2 = CFSTR("MD2");
const CFStringRef kSecDigestMD4 = CFSTR("MD4");
const CFStringRef kSecDigestMD5 = CFSTR("MD5");
const CFStringRef kSecDigestSHA2 = CFSTR("SHA2");
const CFStringRef kSecDigestTypeAttribute = CFSTR("DigestType");
const CFStringRef kSecInputIsAttributeName = CFSTR("INPUT_IS");
const CFStringRef kSecInputIsDigest = CFSTR("InputIsDigest");
const CFStringRef kSecKeyAlgorithmRSAEncryptionOAEPSHA1 = CFSTR("algid:encrypt:RSA:OAEP:SHA1");
const CFStringRef kSecKeyAlgorithmRSASignatureDigestPKCS1v15SHA224 = CFSTR("algid:sign:RSA:digest-PKCS1v15:SHA224");
const CFStringRef kSecMatchEmailAddressIfPresent = CFSTR("m_EmailAddressIfPresent");
const CFStringRef kSecMatchIssuers = CFSTR("m_Issuers");
const CFStringRef kSecMatchSubjectContains = CFSTR("m_SubjectContains");
const CFStringRef kSecModeCBCKey = CFSTR("kSecModeCBCKey");
const CFStringRef kSecModeECBKey = CFSTR("kSecModeECBKey");
const CFStringRef kSecPaddingKey = CFSTR("kSecPaddingKey");
const CFStringRef kSecPaddingOAEPKey = CFSTR("kSecPaddingOAEPKey");
const CFStringRef kSecPaddingPKCS1Key = CFSTR("kSecPaddingPKCS1Key");
const CFStringRef kSecPolicyAppleSMIME = CFSTR("1.2.840.113635.100.1.8");
const CFStringRef kSecPolicyAppleX509Basic = CFSTR("1.2.840.113635.100.1.2");
const CFStringRef kSecPolicyName = CFSTR("SecPolicyName");
const CFStringRef kSecUseItemList = CFSTR("u_ItemList");

/* ---------------- Legacy CSSM / CDSA ---------------- */
typedef int32_t CSSM_RETURN;

static void *cssm_malloc(size_t sz, void *ref) { (void)ref; return malloc(sz ? sz : 1); }
static void cssm_free(void *p, void *ref) { (void)ref; free(p); }
static void *cssm_realloc(void *p, size_t sz, void *ref) { (void)ref; return realloc(p, sz ? sz : 1); }
static void *cssm_calloc(uint32_t n, size_t sz, void *ref) { (void)ref; return calloc(n ? n : 1, sz ? sz : 1); }

typedef struct {
    void *(*malloc_func)(size_t, void *);
    void (*free_func)(void *, void *);
    void *(*realloc_func)(void *, size_t, void *);
    void *(*calloc_func)(uint32_t, size_t, void *);
    void *AllocRef;
} MineCSSMAPI_MemoryFuncs;

CSSM_RETURN CSSM_Init(const void *ver, uint32_t scope, const void *guid, uint32_t hier, const void *pvc, const void *res) {
    (void)ver; (void)scope; (void)guid; (void)hier; (void)pvc; (void)res; return 0;
}
CSSM_RETURN CSSM_Terminate(void) { return 0; }
CSSM_RETURN CSSM_ModuleLoad(const void *guid, uint32_t keyHier, void *cb, void *ctx) {
    (void)guid; (void)keyHier; (void)cb; (void)ctx; return 0;
}
CSSM_RETURN CSSM_ModuleUnload(const void *guid, void *cb, void *ctx) {
    (void)guid; (void)cb; (void)ctx; return 0;
}
CSSM_RETURN CSSM_ModuleAttach(const void *guid, const void *ver, const void *memFuncs, uint32_t subserviceID,
                              uint32_t subserviceType, uint32_t attachFlags, uint32_t keyHier,
                              const void *funcTbl, uint32_t numFuncs, const void *reserved, CSSM_HANDLE *handle) {
    (void)guid; (void)ver; (void)memFuncs; (void)subserviceID; (void)subserviceType;
    (void)attachFlags; (void)keyHier; (void)funcTbl; (void)numFuncs; (void)reserved;
    if (handle) *handle = 0x1001;
    return 0;
}
CSSM_RETURN CSSM_ModuleDetach(CSSM_HANDLE handle) { (void)handle; return 0; }
CSSM_RETURN CSSM_GetAPIMemoryFunctions(CSSM_HANDLE handle, MineCSSMAPI_MemoryFuncs *out) {
    (void)handle;
    if (!out) return -1;
    out->malloc_func = cssm_malloc; out->free_func = cssm_free;
    out->realloc_func = cssm_realloc; out->calloc_func = cssm_calloc;
    out->AllocRef = NULL;
    return 0;
}
CSSM_RETURN CSSM_CSP_CreateDigestContext(CSSM_HANDLE h, uint32_t alg, CSSM_HANDLE *cc) { (void)h; (void)alg; if (cc) *cc = 1; return 0; }
CSSM_RETURN CSSM_CSP_CreateSymmetricContext(CSSM_HANDLE h, uint32_t alg, uint32_t mode, const void *cred, const void *key,
                                            const void *iv, uint32_t pad, const void *params, CSSM_HANDLE *cc) {
    (void)h; (void)alg; (void)mode; (void)cred; (void)key; (void)iv; (void)pad; (void)params;
    if (cc) *cc = 2; return 0;
}
CSSM_RETURN CSSM_CSP_CreateSignatureContext(CSSM_HANDLE h, uint32_t alg, const void *cred, const void *key, CSSM_HANDLE *cc) {
    (void)h; (void)alg; (void)cred; (void)key;
    if (cc) *cc = 4; return 0;
}
CSSM_RETURN CSSM_CSP_CreateKeyGenContext(CSSM_HANDLE h, uint32_t alg, uint32_t keySize, const void *seed,
                                         const void *salt, const void *startDate, const void *endDate,
                                         const void *params, CSSM_HANDLE *cc) {
    (void)h; (void)alg; (void)keySize; (void)seed; (void)salt; (void)startDate; (void)endDate; (void)params;
    if (cc) *cc = 5; return 0;
}
CSSM_RETURN CSSM_DigestDataInit(CSSM_HANDLE cc) { (void)cc; return 0; }
CSSM_RETURN CSSM_DigestDataUpdate(CSSM_HANDLE cc, const void *bufs, uint32_t count) { (void)cc; (void)bufs; (void)count; return 0; }
CSSM_RETURN CSSM_DigestDataFinal(CSSM_HANDLE cc, MineCSSMData *digest) {
    (void)cc;
    if (digest) { digest->Length = 32; digest->Data = calloc(1, 32); }
    return 0;
}
CSSM_RETURN CSSM_SignData(CSSM_HANDLE cc, const void *in, uint32_t count, uint32_t digestAlg, void *sig) {
    (void)cc; (void)in; (void)count; (void)digestAlg; (void)sig; return -1;
}
CSSM_RETURN CSSM_VerifyData(CSSM_HANDLE cc, const void *in, uint32_t count, uint32_t digestAlg, const void *sig) {
    (void)cc; (void)in; (void)count; (void)digestAlg; (void)sig; return -1;
}
CSSM_RETURN CSSM_GenerateKey(CSSM_HANDLE cc, uint32_t usage, uint32_t attr, const void *label, const void *acl, void *key) {
    (void)cc; (void)usage; (void)attr; (void)label; (void)acl; (void)key; return -1;
}
CSSM_RETURN CSSM_FreeKey(CSSM_HANDLE h, const void *cred, void *key, uint32_t del) {
    (void)h; (void)cred; (void)key; (void)del; return 0;
}
CSSM_RETURN CSSM_WrapKey(CSSM_HANDLE cc, const void *cred, const void *key, const void *desc, void *wrapped) {
    (void)cc; (void)cred; (void)key; (void)desc; (void)wrapped; return -1;
}
CSSM_RETURN CSSM_UnwrapKey(CSSM_HANDLE cc, const void *pub, const void *wrapped, uint32_t usage, uint32_t attr,
                           const void *label, const void *acl, void *unwrapped, void *desc) {
    (void)cc; (void)pub; (void)wrapped; (void)usage; (void)attr; (void)label; (void)acl; (void)unwrapped; (void)desc; return -1;
}
const MineCSSMData *cssmAlgToOid(uint32_t alg) { (void)alg; return &CSSMOID_SHA256; }
uint32_t cssmOidToAlg(const MineCSSMData *oid) { (void)oid; return 0; }

/* ---------------- SSL / SecAsn1 / SecCertificate / SecKey / SecKeychain / SecTrust / SecTransform ---------------- */
OSStatus SSLCopyDistinguishedNames(void *ctx, CFArrayRef *names) { (void)ctx; if (names) *names = NULL; return 0; }
OSStatus SSLGetClientCertificateState(void *ctx, int *state) { (void)ctx; if (state) *state = 0; return 0; }

OSStatus SecAsn1CoderCreate(void **coder) {
    if (!coder) return -50;
    *coder = calloc(1, 32);
    return 0;
}
OSStatus SecAsn1CoderRelease(void *coder) { free(coder); return 0; }
OSStatus SecAsn1Decode(void *coder, const void *src, size_t len, const void *templates, void *dest) {
    (void)coder; (void)src; (void)len; (void)templates; (void)dest; return -25291;
}
OSStatus SecAsn1EncodeItem(void *coder, const void *src, const void *templates, MineCSSMData *dest) {
    (void)coder; (void)src; (void)templates;
    if (dest) { dest->Length = 0; dest->Data = NULL; }
    return -25291;
}

OSStatus SecCertificateAddToKeychain(SecCertificateRef cert, void *keychain) { (void)cert; (void)keychain; return 0; }
SecIdentityRef SecIdentityCopyPreferred(CFStringRef name, CFArrayRef keyUsage, CFArrayRef validIssuers) {
    (void)name; (void)keyUsage; (void)validIssuers; return NULL;
}
OSStatus SecIdentityCreateWithCertificate(CFTypeRef kcOrList, SecCertificateRef cert, SecIdentityRef *identity) {
    (void)kcOrList; (void)cert;
    if (identity) *identity = NULL;
    return -25300;
}
OSStatus SecItemImport(CFDataRef importedData, CFStringRef fileNameOrExt, uint32_t *inputFormat, uint32_t *itemType,
                       uint32_t flags, const void *keyParams, void *importKeychain, CFArrayRef *outItems) {
    (void)importedData; (void)fileNameOrExt; (void)inputFormat; (void)itemType; (void)flags; (void)keyParams; (void)importKeychain;
    if (outItems) *outItems = (CFArrayRef)[[NSArray alloc] init];
    return -25291;
}

CFDictionaryRef SecKeyCopyAttributes(SecKeyRef key) {
    (void)key;
    return (CFDictionaryRef)[[NSDictionary alloc] init];
}
SecKeyRef SecKeyCopyPublicKey(SecKeyRef key) { (void)key; return NULL; }
OSStatus SecKeyGeneratePair(CFDictionaryRef params, SecKeyRef *pub, SecKeyRef *priv) {
    (void)params;
    if (pub) *pub = NULL;
    if (priv) *priv = NULL;
    return -4;
}
SecKeyRef SecKeyGenerateSymmetric(CFDictionaryRef params, CFErrorRef *error) {
    (void)params;
    if (error) *error = NULL;
    return NULL;
}
OSStatus SecKeyGetCredentials(SecKeyRef key, uint32_t op, uint32_t credType, const void **outCred) {
    (void)key; (void)op; (void)credType;
    if (outCred) *outCred = NULL;
    return -4;
}

CFTypeID SecKeychainGetTypeID(void) { return (CFTypeID)[NSObject class]; }
OSStatus SecKeychainCopyDefault(void **keychain) {
    if (!keychain) return -50;
    *keychain = [[NSObject alloc] init];
    return 0;
}
OSStatus SecKeychainGetStatus(void *keychain, uint32_t *status) {
    (void)keychain;
    if (status) *status = 0x7u; /* unlocked | readable | writeable */
    return 0;
}
OSStatus SecKeychainGetCSPHandle(void *keychain, CSSM_HANDLE *cspHandle) {
    (void)keychain;
    if (cspHandle) *cspHandle = 0x1001;
    return 0;
}
OSStatus SecKeychainItemCopyContent(void *item, uint32_t *itemClass, void *attrList, uint32_t *length, void **outData) {
    (void)item; (void)itemClass; (void)attrList;
    if (length) *length = 0;
    if (outData) *outData = NULL;
    return -25300;
}
OSStatus SecKeychainItemCopyKeychain(void *item, void **keychain) {
    (void)item;
    return SecKeychainCopyDefault(keychain);
}
OSStatus SecKeychainItemFreeAttributesAndData(void *attrList, void *data) {
    (void)attrList; free(data); return 0;
}
OSStatus SecKeychainSearchCreateFromAttributes(CFTypeRef kcOrList, uint32_t itemClass, const void *attrList, void **searchRef) {
    (void)kcOrList; (void)itemClass; (void)attrList;
    if (searchRef) *searchRef = [[NSObject alloc] init];
    return 0;
}
OSStatus SecKeychainSearchCopyNext(void *searchRef, void **itemRef) {
    (void)searchRef;
    if (itemRef) *itemRef = NULL;
    return -25300; /* errSecItemNotFound */
}

SecPolicyRef SecPolicyCreateWithProperties(CFTypeRef policyIdentifier, CFDictionaryRef properties) {
    (void)policyIdentifier; (void)properties;
    return SecPolicyCreateBasicX509();
}
CFDictionaryRef SecTrustCopyResult(SecTrustRef trust) {
    (void)trust;
    return (CFDictionaryRef)[[NSDictionary alloc] init];
}
CFDataRef SecTrustCopyExceptions(SecTrustRef trust) {
    (void)trust;
    return (CFDataRef)[[NSData alloc] init];
}
Boolean SecTrustSetExceptions(SecTrustRef trust, CFDataRef exceptions) {
    (void)trust; (void)exceptions; return 1;
}

void *SecDigestTransformCreate(CFTypeRef digestType, CFIndex digestLength, CFErrorRef *error) {
    (void)digestType; (void)digestLength;
    if (error) *error = NULL;
    return NULL;
}
void *SecEncryptTransformCreate(SecKeyRef key, CFErrorRef *error) { (void)key; if (error) *error = NULL; return NULL; }
void *SecDecryptTransformCreate(SecKeyRef key, CFErrorRef *error) { (void)key; if (error) *error = NULL; return NULL; }
void *SecSignTransformCreate(SecKeyRef key, CFErrorRef *error) { (void)key; if (error) *error = NULL; return NULL; }
void *SecVerifyTransformCreate(SecKeyRef key, CFDataRef signature, CFErrorRef *error) {
    (void)key; (void)signature; if (error) *error = NULL; return NULL;
}
