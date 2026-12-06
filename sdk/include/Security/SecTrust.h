/* SPDX-License-Identifier: MIT -- public certificate trust evaluation ABI. */
#pragma once
#include <Security/SecBase.h>
#include <Security/SecCertificate.h>
#include <CoreFoundation/CFArray.h>
#include <CoreFoundation/CFDate.h>
#include <CoreFoundation/CFError.h>
#include <stdbool.h>
typedef const struct __SecTrust *SecTrustRef;
typedef uint32_t SecTrustResultType;
typedef struct CSSM_TP_APPLE_EVIDENCE_INFO {
    uint32_t StatusBits, NumStatusCodes;
    CSSM_RETURN *StatusCodes;
    uint32_t Index;
    CSSM_DL_DB_HANDLE DlDbHandle;
    void *UniqueRecord;
} CSSM_TP_APPLE_EVIDENCE_INFO;
#define kSecTrustResultInvalid 0
#define kSecTrustResultProceed 1
#define kSecTrustResultConfirm 2
#define kSecTrustResultDeny 3
#define kSecTrustResultUnspecified 4
#define kSecTrustResultRecoverableTrustFailure 5
#define kSecTrustResultFatalTrustFailure 6
#define kSecTrustResultOtherError 7
typedef uint32_t SecTrustOptionFlags;
#define kSecTrustOptionAllowExpired 0x00000001
#define kSecTrustOptionLeafIsCA 0x00000002
#define kSecTrustOptionFetchIssuerFromNet 0x00000004
#define kSecTrustOptionAllowExpiredRoot 0x00000008
#define kSecTrustOptionRequireRevPerCert 0x00000010
#define kSecTrustOptionUseTrustSettings 0x00000020
#define kSecTrustOptionImplicitAnchors 0x00000040
#ifdef __cplusplus
extern "C" {
#endif
OSStatus SecTrustCreateWithCertificates(CFTypeRef,CFTypeRef,SecTrustRef *);
CFTypeID SecTrustGetTypeID(void);
OSStatus SecTrustEvaluate(SecTrustRef,SecTrustResultType *);
bool SecTrustEvaluateWithError(SecTrustRef,CFErrorRef *);
OSStatus SecTrustGetTrustResult(SecTrustRef,SecTrustResultType *);
CFIndex SecTrustGetCertificateCount(SecTrustRef);
SecCertificateRef SecTrustGetCertificateAtIndex(SecTrustRef,CFIndex);
CFArrayRef SecTrustCopyCertificateChain(SecTrustRef);
extern const CFStringRef kSecPropertyTypeTitle, kSecPropertyTypeError;
CFArrayRef SecTrustCopyProperties(SecTrustRef);
SecKeyRef SecTrustCopyKey(SecTrustRef);
SecKeyRef SecTrustCopyPublicKey(SecTrustRef);
OSStatus SecTrustSetPolicies(SecTrustRef,CFTypeRef);
OSStatus SecTrustCopyPolicies(SecTrustRef,CFArrayRef *);
OSStatus SecTrustSetVerifyDate(SecTrustRef,CFDateRef);
CFAbsoluteTime SecTrustGetVerifyTime(SecTrustRef);
OSStatus SecTrustGetCssmResultCode(SecTrustRef,OSStatus *);
OSStatus SecTrustGetResult(SecTrustRef,SecTrustResultType *,CFArrayRef *,CSSM_TP_APPLE_EVIDENCE_INFO **);
OSStatus SecTrustSetAnchorCertificates(SecTrustRef,CFArrayRef);
OSStatus SecTrustSetAnchorCertificatesOnly(SecTrustRef,Boolean);
OSStatus SecTrustSetKeychains(SecTrustRef,CFTypeRef);
OSStatus SecTrustSetOCSPResponse(SecTrustRef,CFTypeRef);
OSStatus SecTrustSetParameters(SecTrustRef,CSSM_TP_ACTION,CFDataRef);
OSStatus SecTrustSetOptions(SecTrustRef,SecTrustOptionFlags);
OSStatus SecTrustSetNetworkFetchAllowed(SecTrustRef,Boolean);
OSStatus SecTrustGetNetworkFetchAllowed(SecTrustRef,Boolean *);
OSStatus SecTrustSetSignedCertificateTimestamps(SecTrustRef,CFArrayRef);
OSStatus SecTrustSettingsCopyCertificates(uint32_t,CFArrayRef *);
OSStatus SecTrustSettingsCopyTrustSettings(SecCertificateRef,uint32_t,CFArrayRef *);
#ifdef __cplusplus
}
#endif
