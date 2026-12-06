/* SPDX-License-Identifier: MIT -- real Native cryptor transitions. */
#include <mine/crypto_abi.h>
CCCryptorStatus CCCryptorCreateWithMode(CCOperation op,CCMode mode,CCAlgorithm alg,CCPadding padding,
 const void *iv,const void *key,size_t keyLength,const void *tweak,size_t tweakLength,
 int rounds,CCModeOptions options,CCCryptorRef *out) {
 if(!out)return kCCParamError;*out=NULL;uint64_t handle=0;
 mine_cc_parameters p={sizeof(p),op,mode,alg,padding,(uint32_t)rounds,options,0,iv,key,tweak,keyLength,tweakLength};
 int status=mine_host_cc_create(&p,&handle);if(!status)*out=(CCCryptorRef)(uintptr_t)handle;return status;
}
CCCryptorStatus CCCryptorUpdate(CCCryptorRef ref,const void *in,size_t n,void *out,size_t capacity,size_t *moved){return mine_host_cc_update((uintptr_t)ref,in,n,out,capacity,moved);}
CCCryptorStatus CCCryptorFinal(CCCryptorRef ref,void *out,size_t capacity,size_t *moved){return mine_host_cc_final((uintptr_t)ref,out,capacity,moved);}
CCCryptorStatus CCCryptorReset(CCCryptorRef ref,const void *iv){return mine_host_cc_reset((uintptr_t)ref,iv);}
CCCryptorStatus CCCryptorRelease(CCCryptorRef ref){return mine_host_cc_release((uintptr_t)ref);}
CCCryptorStatus CCCrypt(CCOperation op,CCAlgorithm alg,CCOptions options,const void *key,size_t keyLength,
 const void *iv,const void *dataIn,size_t dataInLength,void *dataOut,size_t dataOutAvailable,size_t *dataOutMoved) {
 if(dataOutMoved)*dataOutMoved=0;
 CCMode mode=(options&kCCOptionECBMode)?kCCModeECB:kCCModeCBC;
 CCPadding pad=(options&kCCOptionPKCS7Padding)?ccPKCS7Padding:ccNoPadding;
 CCCryptorRef ref=NULL;
 CCCryptorStatus status=CCCryptorCreateWithMode(op,mode,alg,pad,iv,key,keyLength,NULL,0,0,0,&ref);
 if(status)return status;
 size_t moved=0,total=0;
 status=CCCryptorUpdate(ref,dataIn,dataInLength,dataOut,dataOutAvailable,&moved);
 if(!status){total=moved;status=CCCryptorFinal(ref,(unsigned char *)dataOut+total,dataOutAvailable-total,&moved);if(!status)total+=moved;}
 CCCryptorRelease(ref);
 if(!status&&dataOutMoved)*dataOutMoved=total;
 return status;
}

#include <CommonCrypto/CommonDigest.h>
#include <CommonCrypto/CommonHMAC.h>
#include <string.h>

typedef struct {
    CCHmacAlgorithm algorithm;
    unsigned blockSize, digestSize;
    unsigned char outerPad[CC_SHA512_BLOCK_BYTES];
    union {
        CC_MD5_CTX md5;
        CC_SHA1_CTX sha1;
        CC_SHA256_CTX sha256;
        CC_SHA512_CTX sha512;
    } digest;
} HMACState;
_Static_assert(sizeof(HMACState) <= sizeof(CCHmacContext), "Darwin HMAC context ABI");

#define HMAC_DIGESTS(operation) \
    operation(MD5, md5) operation(SHA1, sha1) \
    operation(SHA224, sha256) operation(SHA256, sha256) \
    operation(SHA384, sha512) operation(SHA512, sha512)

static void digestInit(HMACState *state) {
    switch (state->algorithm) {
#define INIT(name, field) case kCCHmacAlg##name: CC_##name##_Init(&state->digest.field); break;
        HMAC_DIGESTS(INIT)
#undef INIT
    }
}
static void digestUpdate(HMACState *state, const void *bytes, size_t length) {
    const unsigned char *data = bytes;
    while (length) {
        CC_LONG count = length > UINT32_MAX ? UINT32_MAX : (CC_LONG)length;
        switch (state->algorithm) {
#define UPDATE(name, field) case kCCHmacAlg##name: CC_##name##_Update(&state->digest.field, data, count); break;
            HMAC_DIGESTS(UPDATE)
#undef UPDATE
        }
        length -= count;
        data += count;
    }
}
static void digestFinal(HMACState *state, unsigned char *result) {
    switch (state->algorithm) {
#define FINAL(name, field) case kCCHmacAlg##name: CC_##name##_Final(result, &state->digest.field); break;
        HMAC_DIGESTS(FINAL)
#undef FINAL
    }
}

static void hmacInit(HMACState *state, CCHmacAlgorithm algorithm, const void *key, size_t length) {
    *state = (HMACState){.algorithm = algorithm};
    static const unsigned sizes[] = {
#define SIZE(name, field) [kCCHmacAlg##name] = CC_##name##_DIGEST_LENGTH,
        HMAC_DIGESTS(SIZE)
#undef SIZE
    };
    if (algorithm >= sizeof(sizes) / sizeof(sizes[0]) || (length && !key))
        return;
    state->digestSize = sizes[algorithm];
    state->blockSize = algorithm == kCCHmacAlgSHA384 || algorithm == kCCHmacAlgSHA512
        ? CC_SHA512_BLOCK_BYTES : CC_SHA256_BLOCK_BYTES;
    unsigned char innerPad[CC_SHA512_BLOCK_BYTES] = {0};
    if (length > state->blockSize) {
        digestInit(state);
        digestUpdate(state, key, length);
        digestFinal(state, innerPad);
    } else if (length) {
        memcpy(innerPad, key, length);
    }
    for (unsigned i = 0; i < state->blockSize; ++i) {
        state->outerPad[i] = innerPad[i] ^ 0x5c;
        innerPad[i] ^= 0x36;
    }
    digestInit(state);
    digestUpdate(state, innerPad, state->blockSize);
    memset(innerPad, 0, sizeof(innerPad));
}
static void hmacFinal(HMACState *state, void *result) {
    unsigned char inner[CC_SHA512_DIGEST_LENGTH];
    digestFinal(state, inner);
    digestInit(state);
    digestUpdate(state, state->outerPad, state->blockSize);
    digestUpdate(state, inner, state->digestSize);
    digestFinal(state, result);
    memset(inner, 0, sizeof(inner));
    memset(state, 0, sizeof(*state));
}

void CCHmacInit(CCHmacContext *context, CCHmacAlgorithm algorithm, const void *key, size_t length) {
    if (!context)
        return;
    HMACState state;
    hmacInit(&state, algorithm, key, length);
    // Darwin's public storage has only 32-bit alignment.
    memset(context, 0, sizeof(*context));
    memcpy(context, &state, sizeof(state));
    memset(&state, 0, sizeof(state));
}
void CCHmacUpdate(CCHmacContext *context, const void *data, size_t length) {
    if (!context || !data || !length)
        return;
    HMACState state;
    memcpy(&state, context, sizeof(state));
    if (state.digestSize) {
        digestUpdate(&state, data, length);
        memcpy(context, &state, sizeof(state));
    }
    memset(&state, 0, sizeof(state));
}
void CCHmacFinal(CCHmacContext *context, void *result) {
    if (!context || !result)
        return;
    HMACState state;
    memcpy(&state, context, sizeof(state));
    if (state.digestSize)
        hmacFinal(&state, result);
    memset(context, 0, sizeof(*context));
}
void CCHmac(CCHmacAlgorithm algorithm, const void *key, size_t keyLength,
            const void *data, size_t length, void *result) {
    if (!result || (length && !data))
        return;
    HMACState state;
    hmacInit(&state, algorithm, key, keyLength);
    if (state.digestSize) {
        digestUpdate(&state, data, length);
        hmacFinal(&state, result);
    }
}
#undef HMAC_DIGESTS

int CCKeyDerivationPBKDF(CCPBKDFAlgorithm algorithm, const char *password, size_t passwordLength,
                        const uint8_t *salt, size_t saltLength, CCPseudoRandomAlgorithm prf,
                        unsigned rounds, uint8_t *derivedKey, size_t derivedLength) {
    if (algorithm != kCCPBKDF2 || (prf != kCCPRFHmacAlgSHA1 && prf != kCCPRFHmacAlgSHA256) ||
        !rounds || !derivedKey || !derivedLength || (passwordLength && !password) || (saltLength && !salt))
        return kCCParamError;
    CCHmacAlgorithm hash = prf == kCCPRFHmacAlgSHA1 ? kCCHmacAlgSHA1 : kCCHmacAlgSHA256;
    unsigned digestSize = hash == kCCHmacAlgSHA1 ? CC_SHA1_DIGEST_LENGTH : CC_SHA256_DIGEST_LENGTH;
    if ((derivedLength - 1) / digestSize >= UINT32_MAX)
        return kCCParamError;
    HMACState initial;
    hmacInit(&initial, hash, password, passwordLength);
    unsigned char u[CC_SHA256_DIGEST_LENGTH], t[CC_SHA256_DIGEST_LENGTH];
    for (uint32_t index = 1; derivedLength; ++index) {
        const unsigned char counter[] = {index >> 24, index >> 16, index >> 8, index};
        HMACState state = initial;
        digestUpdate(&state, salt, saltLength);
        digestUpdate(&state, counter, sizeof(counter));
        hmacFinal(&state, u);
        memcpy(t, u, digestSize);
        for (unsigned round = 1; round < rounds; ++round) {
            state = initial;
            digestUpdate(&state, u, digestSize);
            hmacFinal(&state, u);
            for (unsigned i = 0; i < digestSize; ++i)
                t[i] ^= u[i];
        }
        size_t count = derivedLength < digestSize ? derivedLength : digestSize;
        memcpy(derivedKey, t, count);
        derivedKey += count;
        derivedLength -= count;
    }
    memset(&initial, 0, sizeof(initial));
    memset(u, 0, sizeof(u));
    memset(t, 0, sizeof(t));
    return kCCSuccess;
}

extern void arc4random_buf(void *, size_t);
int CCRandomGenerateBytes(void *bytes, size_t count) {
    if (count && !bytes) return kCCParamError;
    if (count) arc4random_buf(bytes, count);
    return kCCSuccess;
}
