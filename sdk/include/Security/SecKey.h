/* SPDX-License-Identifier: MIT -- public RSA key and operation ABI. */
#pragma once
#include <stddef.h>
#include <CoreFoundation/CFData.h>
#include <CoreFoundation/CFError.h>
#include <Security/SecItem.h>
#ifdef __cplusplus
extern "C" {
#endif
#include <Security/cssmtype.h>
typedef struct __SecKey *SecKeyRef;
typedef CFStringRef SecKeyAlgorithm;
extern const SecKeyAlgorithm kSecKeyAlgorithmRSAEncryptionPKCS1;
extern const SecKeyAlgorithm kSecKeyAlgorithmRSASignatureDigestPKCS1v15SHA256;
extern const CFStringRef kSecKeyAlgorithmECDSASignatureMessageX962SHA256;
extern const CFStringRef kSecKeyAlgorithmRSASignatureRaw;
extern const CFStringRef kSecKeyAlgorithmRSASignatureDigestPKCS1v15SHA1;
extern const CFStringRef kSecKeyAlgorithmRSASignatureMessagePKCS1v15SHA1;
extern const CFStringRef kSecKeyAlgorithmECDSASignatureDigestX962SHA1;
extern const CFStringRef kSecKeyAlgorithmRSASignatureDigestPSSSHA256;
extern const CFStringRef kSecKeyAlgorithmRSASignatureDigestPSSSHA384;
extern const CFStringRef kSecKeyAlgorithmRSASignatureDigestPSSSHA512;
extern const CFStringRef kSecKeyAlgorithmRSASignatureDigestPKCS1v15SHA512;
extern const CFStringRef kSecKeyAlgorithmECDSASignatureDigestX962SHA256;
extern const CFStringRef kSecKeyAlgorithmRSASignatureDigestPKCS1v15SHA384;
extern const CFStringRef kSecKeyAlgorithmECDSASignatureDigestX962SHA384;
extern const CFStringRef kSecKeyAlgorithmECDSASignatureDigestX962SHA512;
typedef CFIndex SecKeyOperationType;
enum { kSecKeyOperationTypeSign=0,kSecKeyOperationTypeVerify,kSecKeyOperationTypeEncrypt,kSecKeyOperationTypeDecrypt,kSecKeyOperationTypeKeyExchange };
Boolean SecKeyIsAlgorithmSupported(SecKeyRef,SecKeyOperationType,SecKeyAlgorithm);
typedef uint32_t SecPadding;
enum {
    kSecPaddingNone = 0, kSecPaddingPKCS1 = 1, kSecPaddingOAEP = 2,
    kSecPaddingPKCS1MD5 = 0x8001, kSecPaddingPKCS1SHA1, kSecPaddingPKCS1SHA224,
    kSecPaddingPKCS1SHA256, kSecPaddingPKCS1SHA384, kSecPaddingPKCS1SHA512
};
CFTypeID SecKeyGetTypeID(void);
SecKeyRef SecKeyCreateFromData(CFDictionaryRef, CFDataRef, CFErrorRef *);
SecKeyRef SecKeyCreateRandomKey(CFDictionaryRef, CFErrorRef *);
CFDataRef SecKeyCopyExternalRepresentation(SecKeyRef, CFDictionaryRef);
size_t SecKeyGetBlockSize(SecKeyRef);
OSStatus SecKeyGetCSPHandle(SecKeyRef, CSSM_CSP_HANDLE *);
OSStatus SecKeyGetCSSMKey(SecKeyRef, const CSSM_KEY **);
OSStatus SecKeyEncrypt(SecKeyRef, SecPadding, const uint8_t *, size_t, uint8_t *, size_t *);
OSStatus SecKeyDecrypt(SecKeyRef, SecPadding, const uint8_t *, size_t, uint8_t *, size_t *);
OSStatus SecKeyRawSign(SecKeyRef, SecPadding, const uint8_t *, size_t, uint8_t *, size_t *);
OSStatus SecKeyRawVerify(SecKeyRef, SecPadding, const uint8_t *, size_t, const uint8_t *, size_t);
CFDataRef SecKeyCreateDecryptedData(SecKeyRef, SecKeyAlgorithm, CFDataRef, CFErrorRef *);
CFDataRef SecKeyCreateSignature(SecKeyRef, SecKeyAlgorithm, CFDataRef, CFErrorRef *);
SecKeyRef SecKeyCreateWithData(CFDataRef, CFDictionaryRef, CFErrorRef *);
CFDataRef SecKeyCreateEncryptedData(SecKeyRef, SecKeyAlgorithm, CFDataRef, CFErrorRef *);
Boolean SecKeyVerifySignature(SecKeyRef, SecKeyAlgorithm, CFDataRef, CFDataRef, CFErrorRef *);
#ifdef __cplusplus
}
#endif
