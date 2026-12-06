/* SPDX-License-Identifier: MIT */
#import <Foundation/Foundation.h>
#include <Security/Security.h>
#include "MineCSSMProvider.h"
#include <mbedtls/platform_util.h>
#include <limits.h>
#include <stdlib.h>
#include <string.h>

extern SecKeyRef mineCopyKeyForCSSMReference(const CSSM_KEY *);

@interface MineCSSMAsymmetricContext : NSObject {
@public
    SecKeyRef key;
    uint32_t padding;
    uint32_t mode;
}
@end

@implementation MineCSSMAsymmetricContext
- (void)dealloc {
    if (key) CFRelease(key);
    [super dealloc];
}
@end

static NSMutableDictionary *contexts;
static uintptr_t nextContext = 0x2000;

static SecKeyRef copyKey(const CSSM_KEY *descriptor) {
    if (!descriptor || descriptor->KeyHeader.HeaderVersion != CSSM_KEYHEADER_VERSION ||
        descriptor->KeyHeader.AlgorithmId != CSSM_ALGID_RSA) return NULL;
    if (descriptor->KeyHeader.BlobType == CSSM_KEYBLOB_REFERENCE)
        return mineCopyKeyForCSSMReference(descriptor);
    if (descriptor->KeyHeader.BlobType != CSSM_KEYBLOB_RAW ||
        (descriptor->KeyHeader.Format != CSSM_KEYBLOB_RAW_FORMAT_PKCS1 &&
         descriptor->KeyHeader.Format != CSSM_KEYBLOB_RAW_FORMAT_PKCS8 &&
         descriptor->KeyHeader.Format != CSSM_KEYBLOB_RAW_FORMAT_SPKI) ||
        !descriptor->KeyData.Data || !descriptor->KeyData.Length ||
        descriptor->KeyHeader.KeyClass > CSSM_KEYCLASS_PRIVATE_KEY) return NULL;

    NSData *bytes = [NSData dataWithBytes:descriptor->KeyData.Data length:descriptor->KeyData.Length];
    if (!bytes) return NULL;
    CFStringRef keyClass = descriptor->KeyHeader.KeyClass == CSSM_KEYCLASS_PRIVATE_KEY ?
        kSecAttrKeyClassPrivate : kSecAttrKeyClassPublic;
    return SecKeyCreateWithData((CFDataRef)bytes, (CFDictionaryRef)@{
        (id)kSecAttrKeyType: (id)kSecAttrKeyTypeRSA,
        (id)kSecAttrKeyClass: (id)keyClass,
    }, NULL);
}

CSSM_RETURN CSSM_CSP_CreateAsymmetricContext(CSSM_CSP_HANDLE provider, uint32_t algorithm,
    const CSSM_ACCESS_CREDENTIALS *credentials, const CSSM_KEY *descriptor, uint32_t padding,
    CSSM_CC_HANDLE *result) {
    if (!result) return CSSMERR_CSP_INVALID_OUTPUT_POINTER;
    *result = CSSM_INVALID_HANDLE;
    if (provider != MINE_SECURITY_RSA_CSP_HANDLE) return CSSMERR_CSSM_INVALID_ADDIN_HANDLE;
    if (algorithm != CSSM_ALGID_RSA) return CSSMERR_CSP_INVALID_ALGORITHM;
    if (credentials) return CSSMERR_CSP_FUNCTION_NOT_IMPLEMENTED;
    if (padding != CSSM_PADDING_NONE && padding != CSSM_PADDING_PKCS1)
        return CSSMERR_CSP_INVALID_ATTR_PADDING;
    @autoreleasepool {
        SecKeyRef key = copyKey(descriptor);
        if (!key) return CSSMERR_CSP_INVALID_KEY;
        MineCSSMAsymmetricContext *context = [[[MineCSSMAsymmetricContext alloc] init] autorelease];
        if (!context) { CFRelease(key); return CSSMERR_CSP_MEMORY_ERROR; }
        context->key = key;
        context->padding = padding;
        @synchronized(MineCSSMAsymmetricContext.class) {
            if (nextContext >= INTPTR_MAX) return CSSMERR_CSP_MEMORY_ERROR;
            if (!contexts) contexts = [NSMutableDictionary new];
            CSSM_CC_HANDLE handle = (CSSM_CC_HANDLE)nextContext++;
            contexts[@(handle)] = context;
            *result = handle;
        }
        return CSSM_OK;
    }
}

CSSM_RETURN CSSM_UpdateContextAttributes(CSSM_CC_HANDLE handle, uint32_t count,
                                         const CSSM_CONTEXT_ATTRIBUTE *attributes) {
    if (count && !attributes) return CSSMERR_CSP_INVALID_INPUT_POINTER;
    @autoreleasepool {
        @synchronized(MineCSSMAsymmetricContext.class) {
            MineCSSMAsymmetricContext *context = contexts[@(handle)];
            if (!context) return CSSMERR_CSP_INVALID_CONTEXT_HANDLE;
            uint32_t mode = context->mode;
            uint32_t padding = context->padding;
            for (uint32_t index = 0; index < count; index++) {
                CSSM_CONTEXT_ATTRIBUTE attribute = attributes[index];
                if (attribute.AttributeLength != sizeof(uint32_t)) return CSSMERR_CSSM_INVALID_ATTRIBUTE;
                uint32_t value = attribute.Attribute.Uint32;
                switch (attribute.AttributeType) {
                case CSSM_ATTRIBUTE_MODE:
                    if (value != CSSM_ALGMODE_NONE && value != CSSM_ALGMODE_PKCS1_EME_OAEP)
                        return CSSMERR_CSP_INVALID_ATTR_MODE;
                    mode = value;
                    break;
                case CSSM_ATTRIBUTE_PADDING:
                    if (value != CSSM_PADDING_NONE && value != CSSM_PADDING_PKCS1)
                        return CSSMERR_CSP_INVALID_ATTR_PADDING;
                    padding = value;
                    break;
                default:
                    return CSSMERR_CSSM_INVALID_ATTRIBUTE;
                }
            }
            context->mode = mode;
            context->padding = padding;
            return CSSM_OK;
        }
    }
}

CSSM_RETURN CSSM_DeleteContext(CSSM_CC_HANDLE handle) {
    // These handles still belong to the legacy digest, symmetric, signature and keygen entry points.
    if (handle == 1 || handle == 2 || handle == 4 || handle == 5) return CSSM_OK;
    @autoreleasepool {
        @synchronized(MineCSSMAsymmetricContext.class) {
            if (!contexts[@(handle)]) return CSSMERR_CSP_INVALID_CONTEXT_HANDLE;
            [contexts removeObjectForKey:@(handle)];
            return CSSM_OK;
        }
    }
}

static CSSM_RETURN rsaData(CSSM_CC_HANDLE handle, const CSSM_DATA *input, uint32_t inputCount,
    CSSM_DATA *output, uint32_t outputCount, CSSM_SIZE *length, CSSM_DATA *remainder, BOOL decrypt) {
    if (!length) return CSSMERR_CSP_INVALID_OUTPUT_POINTER;
    *length = 0;
    if (remainder) *remainder = (CSSM_DATA){0};
    if (!input || !inputCount) return CSSMERR_CSP_INVALID_INPUT_POINTER;
    if (!output || !outputCount) return CSSMERR_CSP_INVALID_OUTPUT_POINTER;
    @autoreleasepool {
        MineCSSMAsymmetricContext *context;
        SecPadding padding;
        @synchronized(MineCSSMAsymmetricContext.class) {
            context = [[contexts objectForKey:@(handle)] retain];
            if (!context) return CSSMERR_CSP_INVALID_CONTEXT_HANDLE;
            padding = context->mode == CSSM_ALGMODE_PKCS1_EME_OAEP ? kSecPaddingOAEP :
                context->padding == CSSM_PADDING_PKCS1 ? kSecPaddingPKCS1 : kSecPaddingNone;
        }
        size_t block = SecKeyGetBlockSize(context->key);
        size_t inputLength = 0;
        CSSM_RETURN result = CSSM_OK;
        for (uint32_t index = 0; index < inputCount; index++) {
            if ((input[index].Length && !input[index].Data) || input[index].Length > block - inputLength) {
                result = CSSMERR_CSP_INVALID_INPUT_POINTER;
                break;
            }
            inputLength += input[index].Length;
        }
        uint8_t *joined = result ? NULL : malloc(block);
        uint8_t *encoded = result ? NULL : malloc(block);
        if (!result && (!joined || !encoded)) result = CSSMERR_CSP_MEMORY_ERROR;
        size_t produced = block;
        if (!result) {
            size_t offset = 0;
            for (uint32_t index = 0; index < inputCount; index++) {
                if (input[index].Length) memcpy(joined + offset, input[index].Data, input[index].Length);
                offset += input[index].Length;
            }
            OSStatus status = decrypt ? SecKeyDecrypt(context->key, padding, joined, inputLength, encoded, &produced) :
                SecKeyEncrypt(context->key, padding, joined, inputLength, encoded, &produced);
            if (status) result = CSSMERR_CSP_VERIFY_FAILED;
        }
        if (!result && outputCount == 1 && !output[0].Data && !output[0].Length) {
            output[0].Data = malloc(produced ? produced : 1);
            if (output[0].Data) output[0].Length = produced;
            else result = CSSMERR_CSP_MEMORY_ERROR;
        }
        if (!result) {
            size_t available = 0;
            for (uint32_t index = 0; index < outputCount; index++) {
                if (output[index].Length && !output[index].Data) {
                    result = CSSMERR_CSP_INVALID_OUTPUT_POINTER;
                    break;
                }
                size_t remaining = produced - available;
                available += output[index].Length < remaining ? output[index].Length : remaining;
            }
            if (!result && available < produced) result = CSSMERR_CSP_OUTPUT_LENGTH_ERROR;
        }
        if (!result) {
            size_t copied = 0;
            for (uint32_t index = 0; index < outputCount; index++) {
                size_t remaining = produced - copied;
                size_t count = output[index].Length < remaining ? output[index].Length : remaining;
                if (count) memcpy(output[index].Data, encoded + copied, count);
                output[index].Length = count;
                copied += count;
            }
            *length = copied;
        }
        if (joined) mbedtls_platform_zeroize(joined, block);
        if (encoded) mbedtls_platform_zeroize(encoded, block);
        free(joined);
        free(encoded);
        [context release];
        return result;
    }
}

CSSM_RETURN CSSM_EncryptData(CSSM_CC_HANDLE c, const CSSM_DATA *i, uint32_t n, CSSM_DATA *o,
                            uint32_t m, CSSM_SIZE *length, CSSM_DATA *remaining) {
    return rsaData(c, i, n, o, m, length, remaining, NO);
}

CSSM_RETURN CSSM_DecryptData(CSSM_CC_HANDLE c, const CSSM_DATA *i, uint32_t n, CSSM_DATA *o,
                            uint32_t m, CSSM_SIZE *length, CSSM_DATA *remaining) {
    return rsaData(c, i, n, o, m, length, remaining, YES);
}
