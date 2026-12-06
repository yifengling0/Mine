/* SPDX-License-Identifier: MIT -- independent public LP64 CSSM ABI declarations. */
#pragma once
#include <stddef.h>
#include <stdint.h>
typedef intptr_t CSSM_HANDLE;
typedef CSSM_HANDLE CSSM_CL_HANDLE;
typedef CSSM_HANDLE CSSM_CC_HANDLE;
typedef CSSM_HANDLE CSSM_CSP_HANDLE;
typedef CSSM_HANDLE CSSM_DL_HANDLE, CSSM_DB_HANDLE;
typedef struct { CSSM_DL_HANDLE DLHandle; CSSM_DB_HANDLE DBHandle; } CSSM_DL_DB_HANDLE;
typedef int32_t CSSM_RETURN;
typedef size_t CSSM_SIZE;
typedef struct cssm_data {size_t Length;uint8_t *Data;} CSSM_DATA;
typedef CSSM_DATA CSSM_OID;
typedef struct cssm_field { CSSM_OID FieldOid; CSSM_DATA FieldValue; } CSSM_FIELD;
typedef CSSM_DATA *CSSM_DATA_PTR;
typedef struct { uint32_t Data1; uint16_t Data2, Data3; uint8_t Data4[8]; } CSSM_GUID;
typedef struct cssm_keyheader {
    uint32_t HeaderVersion;
    CSSM_GUID CspId;
    uint32_t BlobType, Format, AlgorithmId, KeyClass, LogicalKeySizeInBits, KeyAttr, KeyUsage;
    uint8_t StartDate[8], EndDate[8];
    uint32_t WrapAlgorithmId, WrapMode, Reserved;
} CSSM_KEYHEADER;
typedef struct cssm_key { CSSM_KEYHEADER KeyHeader; CSSM_DATA KeyData; } CSSM_KEY;
typedef struct cssm_context_attribute {
    uint32_t AttributeType, AttributeLength;
    union { uint32_t Uint32, Padding; CSSM_KEY *Key; CSSM_DATA *Data; const void *Pointer; } Attribute;
} CSSM_CONTEXT_ATTRIBUTE;
typedef struct cssm_access_credentials CSSM_ACCESS_CREDENTIALS;
enum {
    CSSM_KEYHEADER_VERSION = 2,
    CSSM_KEYBLOB_RAW = 0,
    CSSM_KEYBLOB_REFERENCE = 2,
    CSSM_KEYBLOB_RAW_FORMAT_PKCS1 = 1,
    CSSM_KEYBLOB_RAW_FORMAT_PKCS8 = 10,
    CSSM_KEYBLOB_RAW_FORMAT_SPKI = 11,
    CSSM_KEYBLOB_REF_FORMAT_INTEGER = 0,
    CSSM_KEYCLASS_PUBLIC_KEY = 0,
    CSSM_KEYCLASS_PRIVATE_KEY = 1,
    CSSM_ALGID_RSA = 42,
    CSSM_ALGMODE_NONE = 0,
    CSSM_ALGMODE_PKCS1_EME_OAEP = 39,
    CSSM_PADDING_NONE = 0,
    CSSM_PADDING_PKCS1 = 10,
    CSSM_ATTRIBUTE_PADDING = 0x10000006,
    CSSM_ATTRIBUTE_MODE = 0x10000013,
};
#define CSSM_OK ((CSSM_RETURN)0)
#define CSSM_INVALID_HANDLE ((CSSM_HANDLE)0)

typedef uint32_t CSSM_CERT_TYPE, CSSM_CERT_ENCODING;
#define CSSM_CERT_X_509v1 1
#define CSSM_CERT_X_509v2 2
#define CSSM_CERT_X_509v3 3
#define CSSM_CERT_ENCODING_BER 2
#define CSSM_CERT_ENCODING_DER 3

typedef uint32_t CSSM_TP_ACTION;
#define CSSM_TP_ACTION_DEFAULT 0
