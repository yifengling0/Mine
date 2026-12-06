/* SPDX-License-Identifier: MIT -- local RSA and elliptic-curve keys using the locked Mbed TLS provider. */
#import <Foundation/Foundation.h>
#include <Security/SecKey.h>
#include "MineCSSMProvider.h"
#include <mbedtls/asn1.h>
#include <mbedtls/bignum.h>
#include <mbedtls/pk.h>
#include <mbedtls/rsa.h>
#include <mbedtls/ecp.h>
#include <mbedtls/md.h>
#include <mbedtls/platform_util.h>
#include <string.h>
#include <stdbool.h>
#include <stdlib.h>

const SecKeyAlgorithm kSecKeyAlgorithmRSAEncryptionPKCS1=CFSTR("algid:encrypt:RSA:PKCS1");
const SecKeyAlgorithm kSecKeyAlgorithmRSASignatureDigestPKCS1v15SHA256=CFSTR("algid:sign:RSA:digest-PKCS1v15:SHA256");

@interface MineSecKey : NSObject {
@public
    mbedtls_pk_context key;
    NSLock *operationLock;
    BOOL privateKey;
    CSSM_KEY cssmKey;
    uint64_t cssmIdentity;
}
@end
static NSMapTable *cssmKeys;
static uint64_t nextCSSMIdentity = 1;
@implementation MineSecKey
- (instancetype)init {
    if ((self=[super init])) {
        mbedtls_pk_init(&key);
        operationLock=[NSLock new];
        if (!operationLock) { [self release]; return nil; }
    }
    return self;
}
- (void)dealloc {
    if (cssmIdentity) {
        @autoreleasepool {
            @synchronized(MineSecKey.class) { [cssmKeys removeObjectForKey:@(cssmIdentity)]; }
        }
    }
    mbedtls_pk_free(&key);
    [operationLock release];
    [super dealloc];
}
@end

// A certificate carries SubjectPublicKeyInfo. The public import API accepts
// other encodings too, including X9.63 points for elliptic-curve callers.
__attribute__((visibility("hidden")))
OSStatus mineCertificatePublicKey(const unsigned char *der, size_t length, SecKeyRef *out) {
    MineSecKey *value = [MineSecKey new];
    if (!value) return errSecAllocate;
    int status = mbedtls_pk_parse_public_key(&value->key, der, length);
    if (status) {
        [value release];
        return status == MBEDTLS_ERR_PK_ALLOC_FAILED ? errSecAllocate : errSecDecode;
    }
    *out = (SecKeyRef)value;
    return errSecSuccess;
}

static MineSecKey *keyObject(SecKeyRef reference) {
    id object=(id)reference;
    return [object isKindOfClass:MineSecKey.class] ? object : nil;
}

OSStatus SecKeyGetCSPHandle(SecKeyRef reference, CSSM_CSP_HANDLE *result) {
    if (!result) return errSecParam;
    *result = CSSM_INVALID_HANDLE;
    MineSecKey *key = keyObject(reference);
    if (!key) return errSecParam;
    if (mbedtls_pk_get_type(&key->key) != MBEDTLS_PK_RSA) return errSecUnimplemented;
    *result = MINE_SECURITY_RSA_CSP_HANDLE;
    return errSecSuccess;
}

OSStatus SecKeyGetCSSMKey(SecKeyRef reference, const CSSM_KEY **result) {
    if (!result) return errSecParam;
    *result = NULL;
    CSSM_CSP_HANDLE provider;
    OSStatus status = SecKeyGetCSPHandle(reference, &provider);
    if (status) return status;
    MineSecKey *key = (MineSecKey *)reference;
    @autoreleasepool {
        @synchronized(MineSecKey.class) {
            if (!key->cssmIdentity) {
                if (!nextCSSMIdentity) return errSecAllocate;
                if (!cssmKeys) cssmKeys = [[NSMapTable strongToWeakObjectsMapTable] retain];
                key->cssmIdentity = nextCSSMIdentity++;
                key->cssmKey.KeyHeader = (CSSM_KEYHEADER){
                    .HeaderVersion = CSSM_KEYHEADER_VERSION,
                    .CspId = {0xe12fe0a0, 0x1b93, 0x11d4, {0x81,0xc1,0,5,2,7,0xc1,0xe5}},
                    .BlobType = CSSM_KEYBLOB_REFERENCE,
                    .Format = CSSM_KEYBLOB_REF_FORMAT_INTEGER,
                    .AlgorithmId = CSSM_ALGID_RSA,
                    .KeyClass = key->privateKey ? CSSM_KEYCLASS_PRIVATE_KEY : CSSM_KEYCLASS_PUBLIC_KEY,
                    .LogicalKeySizeInBits = (uint32_t)mbedtls_pk_get_bitlen(&key->key),
                };
                key->cssmKey.KeyData = (CSSM_DATA){sizeof(key->cssmIdentity), (uint8_t *)&key->cssmIdentity};
                [cssmKeys setObject:key forKey:@(key->cssmIdentity)];
            }
            *result = &key->cssmKey;
        }
    }
    return errSecSuccess;
}

__attribute__((visibility("hidden")))
SecKeyRef mineCopyKeyForCSSMReference(const CSSM_KEY *key) {
    uint64_t identifier;
    if (key->KeyHeader.Format != CSSM_KEYBLOB_REF_FORMAT_INTEGER ||
        !key->KeyData.Data || key->KeyData.Length != sizeof(identifier)) return NULL;
    memcpy(&identifier, key->KeyData.Data, sizeof(identifier));
    @autoreleasepool {
        @synchronized(MineSecKey.class) {
            MineSecKey *value = [cssmKeys objectForKey:@(identifier)];
            if (!value || memcmp(&key->KeyHeader, &value->cssmKey.KeyHeader, sizeof(key->KeyHeader))) return NULL;
            return (SecKeyRef)[value retain];
        }
    }
}
static void keyError(CFErrorRef *out, OSStatus status, NSString *description) {
    if (out)
        *out=(CFErrorRef)[[NSError alloc] initWithDomain:NSOSStatusErrorDomain code:status
                                              userInfo:@{NSLocalizedDescriptionKey:description}];
}
static BOOL matchesAttribute(id value, CFStringRef text, int number) {
    if ([value isKindOfClass:NSString.class])
        return [value isEqualToString:(NSString *)text];
    return [value isKindOfClass:NSNumber.class] && [value doubleValue]==number;
}
static BOOL matchesAlgorithm(SecKeyAlgorithm candidate, SecKeyAlgorithm expected) {
    return [(id)candidate isKindOfClass:NSString.class] &&
           [(NSString *)candidate isEqualToString:(NSString *)expected];
}
static int randomPadding(void *context, unsigned char *bytes, size_t count) {
    (void)context;
    arc4random_buf(bytes,count);
    return 0;
}

CFTypeID SecKeyGetTypeID(void) {
    return (CFTypeID)MineSecKey.class;
}

static SecKeyRef importEC(NSData *bytes, NSNumber *size, BOOL isPrivate, CFErrorRef *error) {
    size_t length=bytes.length,coordinate=(length-1)/(isPrivate?3u:2u);
    const uint8_t *data=bytes.bytes;
    mbedtls_ecp_group_id group=coordinate==32?MBEDTLS_ECP_DP_SECP256R1:
        coordinate==48?MBEDTLS_ECP_DP_SECP384R1:coordinate==66?MBEDTLS_ECP_DP_SECP521R1:MBEDTLS_ECP_DP_NONE;
    if(group==MBEDTLS_ECP_DP_NONE || length!=1+coordinate*(isPrivate?3u:2u) || data[0]!=4 ||
       (size && size.doubleValue!=(coordinate==66?521:coordinate*8))) {
        keyError(error,errSecParam,@"Invalid X9.63 key or curve size.");return NULL;
    }
    MineSecKey *value=[MineSecKey new];if(!value){keyError(error,errSecAllocate,@"Cannot allocate the key.");return NULL;}
    value->privateKey=isPrivate;
    int status=mbedtls_pk_setup(&value->key,mbedtls_pk_info_from_type(MBEDTLS_PK_ECKEY));
    if(!status) {
        mbedtls_ecp_keypair *key=mbedtls_pk_ec(value->key);
        size_t publicLength=1+2*coordinate;
        if(isPrivate) {
            status=mbedtls_ecp_read_key(group,key,data+publicLength,coordinate);
            if(!status)status=mbedtls_ecp_keypair_calc_public(key,randomPadding,NULL);
            uint8_t publicData[133]; size_t written=0;
            if(!status)status=mbedtls_ecp_write_public_key(key,MBEDTLS_ECP_PF_UNCOMPRESSED,&written,publicData,sizeof(publicData));
            if(!status && (written!=publicLength || memcmp(publicData,data,written)))status=MBEDTLS_ERR_ECP_INVALID_KEY;
        } else {
            mbedtls_ecp_group curve;mbedtls_ecp_point point;mbedtls_ecp_group_init(&curve);mbedtls_ecp_point_init(&point);
            status=mbedtls_ecp_group_load(&curve,group);
            if(!status)status=mbedtls_ecp_point_read_binary(&curve,&point,data,publicLength);
            if(!status)status=mbedtls_ecp_check_pubkey(&curve,&point);
            if(!status)status=mbedtls_ecp_set_public_key(group,key,&point);
            mbedtls_ecp_point_free(&point);mbedtls_ecp_group_free(&curve);
        }
    }
    if(status){[value release];keyError(error,errSecParam,@"Invalid elliptic-curve point or private scalar.");return NULL;}
    return (SecKeyRef)value;
}

SecKeyRef SecKeyCreateWithData(CFDataRef data, CFDictionaryRef parameters, CFErrorRef *error) {
    if (error) *error=NULL;
    NSData *bytes=(NSData *)data;
    NSDictionary *attributes=(NSDictionary *)parameters;
    if (![bytes isKindOfClass:NSData.class] || !bytes.length || bytes.length>16384 ||
        ![attributes isKindOfClass:NSDictionary.class]) {
        keyError(error,errSecParam,@"RSA key data and attributes are required.");
        return NULL;
    }
    id type=[attributes objectForKey:(id)kSecAttrKeyType];
    id keyClass=[attributes objectForKey:(id)kSecAttrKeyClass];
    id size=[attributes objectForKey:(id)kSecAttrKeySizeInBits];
    BOOL isPrivate=matchesAttribute(keyClass,kSecAttrKeyClassPrivate,1);
    BOOL ec=matchesAttribute(type,kSecAttrKeyTypeECSECPrimeRandom,73);
    if ((!ec && !matchesAttribute(type,kSecAttrKeyTypeRSA,42)) ||
        (!isPrivate && !matchesAttribute(keyClass,kSecAttrKeyClassPublic,0)) ||
        (size && ![size isKindOfClass:NSNumber.class])) {
        keyError(error,errSecParam,@"Expected public or private key attributes.");
        return NULL;
    }
    if (attributes.count!=(size ? 3 : 2)) {
        keyError(error,errSecUnimplemented,@"Only in-memory key attributes are supported.");
        return NULL;
    }

    if(ec)return importEC(bytes,size,isPrivate,error);
    unsigned char *cursor=(unsigned char *)bytes.bytes;
    const unsigned char *end=cursor+bytes.length;
    size_t payloadLength;
    if (mbedtls_asn1_get_tag(&cursor,end,&payloadLength,
                            MBEDTLS_ASN1_CONSTRUCTED|MBEDTLS_ASN1_SEQUENCE) ||
        payloadLength!=(size_t)(end-cursor)) {
        keyError(error,errSecParam,@"The RSA key has invalid DER framing.");
        return NULL;
    }
    MineSecKey *value=[MineSecKey new];
    if (!value) {
        keyError(error,errSecAllocate,@"Cannot allocate an RSA key.");
        return NULL;
    }
    value->privateKey=isPrivate;
    int status=isPrivate ? mbedtls_pk_parse_key(&value->key,bytes.bytes,bytes.length,NULL,0,randomPadding,NULL)
                         : mbedtls_pk_parse_public_key(&value->key,bytes.bytes,bytes.length);
    if (status || mbedtls_pk_get_type(&value->key)!=MBEDTLS_PK_RSA ||
        (size && [size doubleValue]!=mbedtls_pk_get_bitlen(&value->key))) {
        [value release];
        keyError(error,status==MBEDTLS_ERR_PK_ALLOC_FAILED ? errSecAllocate : errSecParam,
                 @"The RSA key or requested size is invalid.");
        return NULL;
    }
    return (SecKeyRef)value;
}

SecKeyRef SecKeyCreateFromData(CFDictionaryRef attributes, CFDataRef data, CFErrorRef *error) {
    return SecKeyCreateWithData(data, attributes, error);
}

size_t SecKeyGetBlockSize(SecKeyRef reference) {
    MineSecKey *key=keyObject(reference);
    return key ? mbedtls_pk_get_len(&key->key) : 0;
}

static int rsaPadding(mbedtls_rsa_context *rsa, SecPadding padding) {
    return mbedtls_rsa_set_padding(rsa, padding == kSecPaddingOAEP ? MBEDTLS_RSA_PKCS_V21 : MBEDTLS_RSA_PKCS_V15,
                                   padding == kSecPaddingOAEP ? MBEDTLS_MD_SHA1 : MBEDTLS_MD_NONE);
}

/* Work in private scratch space so overlapping input/output is valid and a
 * padding or buffer error never exposes partial plaintext to the caller. */
static OSStatus copyResult(int status, unsigned char *scratch, size_t length, uint8_t *output, size_t *capacity) {
    OSStatus result=errSecSuccess;
    if (status) { *capacity=0; result=errSecDecode; }
    else if (*capacity<length) { *capacity=length; result=errSecBufferTooSmall; }
    else { if(length)memcpy(output,scratch,length); *capacity=length; }
    mbedtls_platform_zeroize(scratch,MBEDTLS_MPI_MAX_SIZE);
    return result;
}

static int rawRSA(mbedtls_rsa_context *rsa, BOOL secret, const uint8_t *input, size_t length, uint8_t *output) {
    size_t modulus=mbedtls_rsa_get_len(rsa);
    if (!length || length>modulus || modulus>MBEDTLS_MPI_MAX_SIZE) return MBEDTLS_ERR_RSA_BAD_INPUT_DATA;
    uint8_t padded[MBEDTLS_MPI_MAX_SIZE]={0};
    memcpy(padded+modulus-length,input,length);
    int status=secret ? mbedtls_rsa_private(rsa,randomPadding,NULL,padded,output) : mbedtls_rsa_public(rsa,padded,output);
    mbedtls_platform_zeroize(padded,sizeof(padded));
    return status;
}

OSStatus SecKeyEncrypt(SecKeyRef ref,SecPadding padding,const uint8_t *input,size_t length,uint8_t *output,size_t *capacity) {
    MineSecKey *key=keyObject(ref);size_t modulus=SecKeyGetBlockSize(ref);
    if(!key || mbedtls_pk_get_type(&key->key)!=MBEDTLS_PK_RSA || key->privateKey || (!input&&length) || !output || !capacity || padding>kSecPaddingOAEP ||
        !modulus || modulus>MBEDTLS_MPI_MAX_SIZE) return errSecParam;
    size_t overhead=padding==kSecPaddingOAEP?42:padding==kSecPaddingPKCS1?11:0;
    if(modulus<overhead || length>modulus-overhead) return errSecParam;
    unsigned char scratch[MBEDTLS_MPI_MAX_SIZE];
    mbedtls_rsa_context *rsa=mbedtls_pk_rsa(key->key);
    [key->operationLock lock];
    int status=rsaPadding(rsa,padding);
    if(!status) {
        if(padding==kSecPaddingNone)status=rawRSA(rsa,NO,input,length,scratch);
        else status=mbedtls_rsa_pkcs1_encrypt(rsa,randomPadding,NULL,length,input,scratch);
    }
    [key->operationLock unlock];
    return copyResult(status,scratch,modulus,output,capacity);
}

OSStatus SecKeyDecrypt(SecKeyRef ref,SecPadding padding,const uint8_t *input,size_t length,uint8_t *output,size_t *capacity) {
    MineSecKey *key=keyObject(ref);size_t modulus=SecKeyGetBlockSize(ref);
    if(!key || mbedtls_pk_get_type(&key->key)!=MBEDTLS_PK_RSA || !key->privateKey || !input || !output || !capacity || padding>kSecPaddingOAEP ||
        !length || length>modulus || modulus>MBEDTLS_MPI_MAX_SIZE) return errSecParam;
    unsigned char scratch[MBEDTLS_MPI_MAX_SIZE],encoded[MBEDTLS_MPI_MAX_SIZE]={0};
    memcpy(encoded+modulus-length,input,length);
    size_t actual=modulus;
    mbedtls_rsa_context *rsa=mbedtls_pk_rsa(key->key);
    [key->operationLock lock];
    int status=rsaPadding(rsa,padding);
    if(!status) {
        if(padding==kSecPaddingNone)status=mbedtls_rsa_private(rsa,randomPadding,NULL,encoded,scratch);
        else status=mbedtls_rsa_pkcs1_decrypt(rsa,randomPadding,NULL,&actual,encoded,scratch,sizeof(scratch));
    }
    [key->operationLock unlock];
    mbedtls_platform_zeroize(encoded,sizeof(encoded));
    return copyResult(status,scratch,actual,output,capacity);
}

static BOOL digestForPadding(SecPadding padding,size_t length,mbedtls_md_type_t *algorithm) {
    if(padding==kSecPaddingPKCS1 || padding==kSecPaddingNone){*algorithm=MBEDTLS_MD_NONE;return YES;}
    static const mbedtls_md_type_t digests[]={MBEDTLS_MD_MD5,MBEDTLS_MD_SHA1,MBEDTLS_MD_SHA224,
        MBEDTLS_MD_SHA256,MBEDTLS_MD_SHA384,MBEDTLS_MD_SHA512};
    if(padding<kSecPaddingPKCS1MD5 || padding>kSecPaddingPKCS1SHA512)return NO;
    *algorithm=digests[padding-kSecPaddingPKCS1MD5];
    const mbedtls_md_info_t *info=mbedtls_md_info_from_type(*algorithm);
    return info && length==mbedtls_md_get_size(info);
}
OSStatus SecKeyRawSign(SecKeyRef ref,SecPadding padding,const uint8_t *input,size_t length,uint8_t *output,size_t *capacity) {
    MineSecKey *key=keyObject(ref);size_t modulus=SecKeyGetBlockSize(ref);mbedtls_md_type_t digest;
    if(!key || mbedtls_pk_get_type(&key->key)!=MBEDTLS_PK_RSA || !key->privateKey || !input || !output || !capacity || !modulus || modulus>MBEDTLS_MPI_MAX_SIZE ||
       length>modulus || !digestForPadding(padding,length,&digest))return errSecParam;
    uint8_t scratch[MBEDTLS_MPI_MAX_SIZE];
    mbedtls_rsa_context *rsa=mbedtls_pk_rsa(key->key);
    [key->operationLock lock];
    int status=rsaPadding(rsa,kSecPaddingPKCS1);
    if(!status)status=padding==kSecPaddingNone ? rawRSA(rsa,YES,input,length,scratch) :
        mbedtls_rsa_rsassa_pkcs1_v15_sign(rsa,randomPadding,NULL,digest,(unsigned)length,input,scratch);
    [key->operationLock unlock];
    return copyResult(status,scratch,modulus,output,capacity);
}

OSStatus SecKeyRawVerify(SecKeyRef ref,SecPadding padding,const uint8_t *input,size_t length,const uint8_t *signature,size_t sigLength) {
    MineSecKey *key=keyObject(ref);size_t modulus=SecKeyGetBlockSize(ref);mbedtls_md_type_t digest;
    if(!key || mbedtls_pk_get_type(&key->key)!=MBEDTLS_PK_RSA || key->privateKey || !input || !signature || !modulus || modulus>MBEDTLS_MPI_MAX_SIZE ||
       length>modulus || !digestForPadding(padding,length,&digest))return errSecParam;
    if(sigLength!=modulus)return errSecVerifyFailed;
    mbedtls_rsa_context *rsa=mbedtls_pk_rsa(key->key);
    [key->operationLock lock];
    int status=rsaPadding(rsa,kSecPaddingPKCS1);
    if(!status && padding==kSecPaddingNone) {
        uint8_t plain[MBEDTLS_MPI_MAX_SIZE];
        status=mbedtls_rsa_public(rsa,signature,plain);
        if(!status) {
            for(size_t i=0;i<modulus-length;i++)status|=plain[i];
            if(memcmp(plain+modulus-length,input,length))status=1;
        }
        mbedtls_platform_zeroize(plain,sizeof(plain));
    } else if(!status) status=mbedtls_rsa_rsassa_pkcs1_v15_verify(rsa,digest,(unsigned)length,input,signature);
    [key->operationLock unlock];
    return status?errSecVerifyFailed:errSecSuccess;
}

typedef OSStatus (*RSAOperation)(SecKeyRef,SecPadding,const uint8_t *,size_t,uint8_t *,size_t *);
static CFDataRef keyDataOperation(SecKeyRef key,SecKeyAlgorithm requested,SecKeyAlgorithm expected,
                                  SecPadding padding,CFDataRef data,CFErrorRef *error,RSAOperation operation) {
    if(error)*error=NULL;
    if(![(id)data isKindOfClass:NSData.class] || !matchesAlgorithm(requested,expected)) {
        keyError(error,errSecParam,@"Invalid input data or RSA algorithm.");return NULL;
    }
    unsigned char output[MBEDTLS_MPI_MAX_SIZE];size_t count=sizeof(output);
    OSStatus status=operation(key,padding,[(NSData *)data bytes],[(NSData *)data length],output,&count);
    NSData *result=status?nil:[[NSData alloc]initWithBytes:output length:count];
    mbedtls_platform_zeroize(output,sizeof(output));
    if(!result)keyError(error,status?:errSecAllocate,@"The RSA operation could not be completed.");
    return (CFDataRef)result;
}

CFDataRef SecKeyCreateEncryptedData(SecKeyRef key,SecKeyAlgorithm algorithm,CFDataRef data,CFErrorRef *error) {
    return keyDataOperation(key,algorithm,kSecKeyAlgorithmRSAEncryptionPKCS1,kSecPaddingPKCS1,data,error,SecKeyEncrypt);
}
CFDataRef SecKeyCreateDecryptedData(SecKeyRef key,SecKeyAlgorithm algorithm,CFDataRef data,CFErrorRef *error) {
    return keyDataOperation(key,algorithm,kSecKeyAlgorithmRSAEncryptionPKCS1,kSecPaddingPKCS1,data,error,SecKeyDecrypt);
}
typedef enum { SignatureRaw,SignaturePKCS1,SignaturePSS,SignatureEC } SignatureKind;
typedef struct { SignatureKind kind;mbedtls_md_type_t digest;SecPadding padding;BOOL message; } Signature;
static BOOL signatureAlgorithm(MineSecKey *key,SecKeyAlgorithm requested,Signature *out) {
    if(!key)return NO;
    struct { const SecKeyAlgorithm *algorithm;Signature value; } entries[]={
        {&kSecKeyAlgorithmRSASignatureRaw,{SignatureRaw,MBEDTLS_MD_NONE,kSecPaddingNone,NO}},
        {&kSecKeyAlgorithmRSASignatureDigestPKCS1v15SHA1,{SignaturePKCS1,MBEDTLS_MD_SHA1,kSecPaddingPKCS1SHA1,NO}},
        {&kSecKeyAlgorithmRSASignatureMessagePKCS1v15SHA1,{SignaturePKCS1,MBEDTLS_MD_SHA1,kSecPaddingPKCS1SHA1,YES}},
        {&kSecKeyAlgorithmRSASignatureDigestPKCS1v15SHA256,{SignaturePKCS1,MBEDTLS_MD_SHA256,kSecPaddingPKCS1SHA256,NO}},
        {&kSecKeyAlgorithmRSASignatureDigestPKCS1v15SHA384,{SignaturePKCS1,MBEDTLS_MD_SHA384,kSecPaddingPKCS1SHA384,NO}},
        {&kSecKeyAlgorithmRSASignatureDigestPKCS1v15SHA512,{SignaturePKCS1,MBEDTLS_MD_SHA512,kSecPaddingPKCS1SHA512,NO}},
        {&kSecKeyAlgorithmRSASignatureDigestPSSSHA256,{SignaturePSS,MBEDTLS_MD_SHA256,0,NO}},
        {&kSecKeyAlgorithmRSASignatureDigestPSSSHA384,{SignaturePSS,MBEDTLS_MD_SHA384,0,NO}},
        {&kSecKeyAlgorithmRSASignatureDigestPSSSHA512,{SignaturePSS,MBEDTLS_MD_SHA512,0,NO}},
        {&kSecKeyAlgorithmECDSASignatureDigestX962SHA1,{SignatureEC,MBEDTLS_MD_SHA1,0,NO}},
        {&kSecKeyAlgorithmECDSASignatureDigestX962SHA256,{SignatureEC,MBEDTLS_MD_SHA256,0,NO}},
        {&kSecKeyAlgorithmECDSASignatureDigestX962SHA384,{SignatureEC,MBEDTLS_MD_SHA384,0,NO}},
        {&kSecKeyAlgorithmECDSASignatureDigestX962SHA512,{SignatureEC,MBEDTLS_MD_SHA512,0,NO}},
        {&kSecKeyAlgorithmECDSASignatureMessageX962SHA256,{SignatureEC,MBEDTLS_MD_SHA256,0,YES}}
    };
    for(size_t i=0;i<sizeof(entries)/sizeof(*entries);i++) {
        if(!matchesAlgorithm(requested,*entries[i].algorithm))continue;
        *out=entries[i].value;
        return (out->kind==SignatureEC)==(mbedtls_pk_get_type(&key->key)==MBEDTLS_PK_ECKEY);
    }
    return NO;
}
Boolean SecKeyIsAlgorithmSupported(SecKeyRef ref,SecKeyOperationType operation,SecKeyAlgorithm algorithm) {
    MineSecKey *key=keyObject(ref);if(!key)return false;
    Signature sig;
    if(operation==kSecKeyOperationTypeSign || operation==kSecKeyOperationTypeVerify)
        return key->privateKey==(operation==kSecKeyOperationTypeSign) && signatureAlgorithm(key,algorithm,&sig);
    return (operation==kSecKeyOperationTypeEncrypt || operation==kSecKeyOperationTypeDecrypt) &&
        key->privateKey==(operation==kSecKeyOperationTypeDecrypt) && mbedtls_pk_get_type(&key->key)==MBEDTLS_PK_RSA &&
        matchesAlgorithm(algorithm,kSecKeyAlgorithmRSAEncryptionPKCS1);
}
static OSStatus signOrVerify(MineSecKey *key,SecKeyAlgorithm algorithm,NSData *input,NSData *signature,
                             BOOL sign,uint8_t *output,size_t capacity,size_t *written) {
    Signature sig;
    if(!key || key->privateKey!=sign || !signatureAlgorithm(key,algorithm,&sig) || ![input isKindOfClass:NSData.class] ||
       (!sign && ![signature isKindOfClass:NSData.class]))return errSecParam;
    const uint8_t *bytes=input.bytes;
    size_t n=input.length;
    unsigned char hash[MBEDTLS_MD_MAX_SIZE];
    if(sig.digest!=MBEDTLS_MD_NONE) {
        const mbedtls_md_info_t *info=mbedtls_md_info_from_type(sig.digest);if(!info)return errSecUnimplemented;
        size_t expected=mbedtls_md_get_size(info);
        if(sig.message){if(mbedtls_md(info,bytes,n,hash))return errSecParam;bytes=hash;n=expected;}
        else if(n!=expected)return errSecParam;
    }
    if(sig.kind==SignaturePKCS1 || sig.kind==SignatureRaw) {
        if(sign){*written=capacity;return SecKeyRawSign((SecKeyRef)key,sig.padding,bytes,n,output,written);}
        return SecKeyRawVerify((SecKeyRef)key,sig.padding,bytes,n,signature.bytes,signature.length);
    }
    [key->operationLock lock];
    int status=0;
    if(sig.kind==SignatureEC) {
        status=sign?mbedtls_pk_sign(&key->key,sig.digest,bytes,n,output,capacity,written,randomPadding,NULL):
                    mbedtls_pk_verify(&key->key,sig.digest,bytes,n,signature.bytes,signature.length);
    } else {
        mbedtls_rsa_context *rsa=mbedtls_pk_rsa(key->key);size_t size=mbedtls_rsa_get_len(rsa);
        status=mbedtls_rsa_set_padding(rsa,MBEDTLS_RSA_PKCS_V21,sig.digest);
        if(!status && sign && capacity>=size) {
            status=mbedtls_rsa_rsassa_pss_sign_ext(rsa,randomPadding,NULL,sig.digest,n,bytes,n,output);*written=size;
        } else if(!status && !sign && signature.length==size) {
            status=mbedtls_rsa_rsassa_pss_verify_ext(rsa,sig.digest,n,bytes,sig.digest,n,signature.bytes);
        } else status=MBEDTLS_ERR_RSA_BAD_INPUT_DATA;
    }
    [key->operationLock unlock];
    return status?(sign?errSecParam:errSecVerifyFailed):errSecSuccess;
}
CFDataRef SecKeyCreateSignature(SecKeyRef ref,SecKeyAlgorithm algorithm,CFDataRef data,CFErrorRef *error) {
    if(error)*error=NULL;
    uint8_t result[MBEDTLS_MPI_MAX_SIZE];size_t length=0;
    OSStatus status=signOrVerify(keyObject(ref),algorithm,(NSData *)data,nil,YES,result,sizeof(result),&length);
    if(status){keyError(error,status,@"The key could not sign using this algorithm.");return NULL;}
    return (CFDataRef)[[NSData alloc]initWithBytes:result length:length];
}
Boolean SecKeyVerifySignature(SecKeyRef ref,SecKeyAlgorithm algorithm,CFDataRef data,CFDataRef signature,CFErrorRef *error) {
    if(error)*error=NULL;
    OSStatus status=signOrVerify(keyObject(ref),algorithm,(NSData *)data,(NSData *)signature,NO,NULL,0,NULL);
    if(status)keyError(error,status,@"Signature verification failed.");return status==errSecSuccess;
}

const CFStringRef kSecKeyAlgorithmECDSASignatureMessageX962SHA256 = CFSTR("algid:sign:ECDSA:message-X962:SHA256");
const CFStringRef kSecKeyAlgorithmRSASignatureRaw = CFSTR("algid:sign:RSA:raw");
const CFStringRef kSecKeyAlgorithmRSASignatureDigestPKCS1v15SHA1 = CFSTR("algid:sign:RSA:digest-PKCS1v15:SHA1");
const CFStringRef kSecKeyAlgorithmRSASignatureMessagePKCS1v15SHA1 = CFSTR("algid:sign:RSA:message-PKCS1v15:SHA1");
const CFStringRef kSecKeyAlgorithmECDSASignatureDigestX962SHA1 = CFSTR("algid:sign:ECDSA:digest-X962:SHA1");
const CFStringRef kSecKeyAlgorithmRSASignatureDigestPSSSHA256 = CFSTR("algid:sign:RSA:digest-PSS:SHA256:SHA256:32");
const CFStringRef kSecKeyAlgorithmRSASignatureDigestPSSSHA384 = CFSTR("algid:sign:RSA:digest-PSS:SHA384:SHA384:48");
const CFStringRef kSecKeyAlgorithmRSASignatureDigestPSSSHA512 = CFSTR("algid:sign:RSA:digest-PSS:SHA512:SHA512:64");
const CFStringRef kSecKeyAlgorithmRSASignatureDigestPKCS1v15SHA512 = CFSTR("algid:sign:RSA:digest-PKCS1v15:SHA512");
const CFStringRef kSecKeyAlgorithmECDSASignatureDigestX962SHA256 = CFSTR("algid:sign:ECDSA:digest-X962:SHA256");
const CFStringRef kSecKeyAlgorithmRSASignatureDigestPKCS1v15SHA384 = CFSTR("algid:sign:RSA:digest-PKCS1v15:SHA384");
const CFStringRef kSecKeyAlgorithmECDSASignatureDigestX962SHA384 = CFSTR("algid:sign:ECDSA:digest-X962:SHA384");
const CFStringRef kSecKeyAlgorithmECDSASignatureDigestX962SHA512 = CFSTR("algid:sign:ECDSA:digest-X962:SHA512");

/* Private copies for TLS own an independent signing state and never share a
 * mutable Mbed TLS key between simultaneous handshakes. */
SecKeyRef mineSecKeyCreatePrivateDER(const void *bytes, size_t length, OSStatus *error) {
    if (error)
        *error = errSecDecode;
    if (!bytes || !length)
        return NULL;
    MineSecKey *value = [MineSecKey new];
    if (!value) {
        if (error)
            *error = errSecAllocate;
        return NULL;
    }
    int status = mbedtls_pk_parse_key(&value->key, bytes, length, NULL, 0, randomPadding, NULL);
    mbedtls_pk_type_t type = mbedtls_pk_get_type(&value->key);
    if (!status && type != MBEDTLS_PK_RSA && type != MBEDTLS_PK_ECKEY && type != MBEDTLS_PK_ECDSA)
        status = -1;
    if (status) {
        [value release];
        return NULL;
    }
    value->privateKey = YES;
    if (error)
        *error = 0;
    return (SecKeyRef)value;
}
NSMutableData *mineSecKeyCopyPrivateDER(SecKeyRef reference) {
    MineSecKey *value = keyObject(reference);
    if (!value || !value->privateKey)
        return nil;
    [value->operationLock lock];
    size_t capacity = mbedtls_pk_get_len(&value->key) * 8 + 1024;
    NSMutableData *data = [[NSMutableData alloc] initWithLength:capacity];
    int length = data ? mbedtls_pk_write_key_der(&value->key, data.mutableBytes, capacity) : -1;
    if (length > 0) {
        memmove(data.mutableBytes, (char *)data.mutableBytes + capacity - length, length);
        mbedtls_platform_zeroize((char *)data.mutableBytes + length, capacity - length);
        [data setLength:length];
    } else {
        if (data.length)
            mbedtls_platform_zeroize(data.mutableBytes, data.length);
        [data release];
        data = nil;
    }
    [value->operationLock unlock];
    return data;
}

SecKeyRef SecKeyCreateRandomKey(CFDictionaryRef attributes, CFErrorRef *error) {
    if (error) *error=NULL;
    NSDictionary *parameters=(NSDictionary *)attributes;
    if (![parameters isKindOfClass:NSDictionary.class]) {
        keyError(error,errSecParam,@"Key attributes are required.");return NULL;
    }
    id type=[parameters objectForKey:(id)kSecAttrKeyType];
    id size=[parameters objectForKey:(id)kSecAttrKeySizeInBits];
    if (![size isKindOfClass:NSNumber.class] ||
        (!matchesAttribute(type,kSecAttrKeyTypeECSECPrimeRandom,73) &&
         !matchesAttribute(type,kSecAttrKeyTypeRSA,42))) {
        keyError(error,errSecParam,@"An elliptic-curve or RSA key type and size are required.");return NULL;
    }
    MineSecKey *value=[MineSecKey new];
    if (!value) {keyError(error,errSecAllocate,@"Cannot allocate the key.");return NULL;}
    int status=-1;
    double requested=[size doubleValue];
    // RSA generation needs prime machinery outside the pinned guest Mbed TLS
    // object set; imported RSA keys still sign and verify. Elliptic-curve
    // generation covers the generation callers macOS apps actually use.
    if (!matchesAttribute(type,kSecAttrKeyTypeECSECPrimeRandom,73)) {
        [value release];
        keyError(error,errSecUnimplemented,
                 @"Only elliptic-curve random key generation is supported; import RSA keys instead.");
        return NULL;
    }
    mbedtls_ecp_group_id group=requested==256?MBEDTLS_ECP_DP_SECP256R1:
        requested==384?MBEDTLS_ECP_DP_SECP384R1:
        requested==521?MBEDTLS_ECP_DP_SECP521R1:MBEDTLS_ECP_DP_NONE;
    if (group!=MBEDTLS_ECP_DP_NONE) {
        status=mbedtls_pk_setup(&value->key,mbedtls_pk_info_from_type(MBEDTLS_PK_ECKEY));
        if(!status)status=mbedtls_ecp_gen_key(group,mbedtls_pk_ec(value->key),randomPadding,NULL);
    }
    if (status) {
        [value release];
        keyError(error,errSecParam,@"The requested key type or size is not supported.");
        return NULL;
    }
    value->privateKey=YES;
    return (SecKeyRef)value;
}

CFDataRef SecKeyCopyExternalRepresentation(SecKeyRef reference, CFDictionaryRef parameters) {
    (void)parameters;
    MineSecKey *value=keyObject(reference);
    if (!value) return NULL;
    [value->operationLock lock];
    NSMutableData *data=nil;
    mbedtls_pk_type_t type=mbedtls_pk_get_type(&value->key);
    if (type==MBEDTLS_PK_ECKEY || type==MBEDTLS_PK_ECDSA) {
        // X9.63 raw form: 0x04||X||Y for public keys, plus the private scalar
        // appended for private ones -- exactly the SecKeyCreateWithData form.
        mbedtls_ecp_keypair *key=mbedtls_pk_ec(value->key);
        mbedtls_ecp_group curve;mbedtls_ecp_point point;mbedtls_mpi scalar;
        mbedtls_ecp_group_init(&curve);mbedtls_ecp_point_init(&point);mbedtls_mpi_init(&scalar);
        int status=mbedtls_ecp_export(key,&curve,value->privateKey?&scalar:NULL,&point);
        size_t coordinate=0,publicLength=0,capacity=0,written=0;
        if (!status) {
            coordinate=(mbedtls_pk_get_bitlen(&value->key)+7)/8;
            publicLength=1+2*coordinate;
            capacity=publicLength+(value->privateKey?coordinate:0);
            data=[[NSMutableData alloc]initWithLength:capacity];
            status=data?0:MBEDTLS_ERR_ECP_ALLOC_FAILED;
        }
        if (!status)
            status=mbedtls_ecp_point_write_binary(&curve,&point,MBEDTLS_ECP_PF_UNCOMPRESSED,
                                                  &written,data.mutableBytes,capacity);
        if (!status && value->privateKey) {
            status=mbedtls_mpi_write_binary(&scalar,(unsigned char *)data.mutableBytes+publicLength,coordinate);
            if (!status)written=capacity;
        }
        if (status) { [data release];data=nil; }
        else [data setLength:written];
        mbedtls_mpi_free(&scalar);mbedtls_ecp_point_free(&point);mbedtls_ecp_group_free(&curve);
    } else {
        size_t capacity=mbedtls_pk_get_len(&value->key)*8+1024;
        data=[[NSMutableData alloc]initWithLength:capacity];
        int length=data?(value->privateKey?mbedtls_pk_write_key_der(&value->key,data.mutableBytes,capacity)
                                          :mbedtls_pk_write_pubkey_der(&value->key,data.mutableBytes,capacity)):-1;
        if (length>0) {
            memmove(data.mutableBytes,(char *)data.mutableBytes+capacity-length,length);
            mbedtls_platform_zeroize((char *)data.mutableBytes+length,capacity-length);
            [data setLength:length];
        } else {
            [data release];data=nil;
        }
    }
    [value->operationLock unlock];
    return (CFDataRef)data;
}
