// SPDX-License-Identifier: MIT
// HarmonyOS MbedTLS-backed Security trust verifier, anchor enumerator,
// SHA-256 digest provider, and CommonCrypto symmetric cipher backend.
#include "../../../sdk/include/mine/codesign_cms_abi.h"
#include "../../../sdk/include/mine/crypto_abi.h"
#include "../../../sdk/include/mine/crypto_digest.h"
#include "../../../sdk/include/mine/trust_abi.h"
#include "bridge/allocation.hpp"
#include <algorithm>
#include <atomic>
#include <climits>
#include <cstdio>
#include <cstdlib>
#include <cstring>
#include <memory>
#include <mutex>
#include <optional>
#include <string_view>
#include <unordered_map>
#include <vector>
#include <mbedtls/cipher.h>
#include <mbedtls/platform_util.h>
#include <mbedtls/sha256.h>
#include <mbedtls/x509_crt.h>

namespace mine::ohos {
namespace {
constexpr int32_t kTrustParamError = -50;
constexpr int32_t kTrustAllocError = -108;
constexpr int32_t kTrustDecodeError = -26275;
constexpr int32_t kTrustUnavailableError = -25291;
constexpr const char *kOhosCaBundlePath = "/etc/ssl/certs/cacert.pem";

struct CertChain {
    mbedtls_x509_crt crt;
    CertChain() { mbedtls_x509_crt_init(&crt); }
    ~CertChain() { mbedtls_x509_crt_free(&crt); }
    CertChain(const CertChain &) = delete;
    CertChain &operator=(const CertChain &) = delete;
};

const mbedtls_x509_crt *systemCaBundle() {
    static std::once_flag once;
    static CertChain bundle;
    static bool loaded = false;
    std::call_once(once, [] {
        const char *envPath = std::getenv("SSL_CERT_FILE");
        if (envPath && *envPath && mbedtls_x509_crt_parse_file(&bundle.crt, envPath) >= 0 && bundle.crt.raw.len > 0) {
            loaded = true;
            return;
        }
        if (mbedtls_x509_crt_parse_file(&bundle.crt, kOhosCaBundlePath) >= 0 && bundle.crt.raw.len > 0) {
            loaded = true;
        }
    });
    return loaded ? &bundle.crt : nullptr;
}

void appendU32(std::vector<uint8_t> &packet, uint32_t value) {
    packet.push_back(uint8_t(value & 0xff));
    packet.push_back(uint8_t((value >> 8) & 0xff));
    packet.push_back(uint8_t((value >> 16) & 0xff));
    packet.push_back(uint8_t((value >> 24) & 0xff));
}

void appendCertRecord(std::vector<uint8_t> &packet, const uint8_t *der, size_t len, uint32_t flags) {
    appendU32(packet, uint32_t(len));
    appendU32(packet, flags);
    packet.insert(packet.end(), der, der + len);
}

int32_t nativeTrustCopyAnchors(mine_trust_result *result, void **output) {
    if (output) *output = nullptr;
    if (!result || !output) return kTrustParamError;
    *result = {};
    result->size = sizeof(*result);
    const auto *ca = systemCaBundle();
    if (!ca) return kTrustUnavailableError;
    try {
        std::vector<uint8_t> packet;
        uint32_t count = 0;
        for (const mbedtls_x509_crt *cur = ca; cur; cur = cur->next) {
            if (!cur->raw.p || !cur->raw.len || cur->raw.len > UINT32_MAX) continue;
            const uint32_t flags = MINE_TRUST_CERT_ANCHOR | MINE_TRUST_CERT_ROOT |
                                   MINE_TRUST_ANCHOR_TLS_SERVER | MINE_TRUST_ANCHOR_TLS_CLIENT |
                                   MINE_TRUST_ANCHOR_UNRESTRICTED;
            appendCertRecord(packet, cur->raw.p, cur->raw.len, flags);
            ++count;
        }
        if (!packet.empty()) {
            void *memory = guest_malloc(packet.size());
            if (!memory) return kTrustAllocError;
            std::memcpy(memory, packet.data(), packet.size());
            *output = memory;
        }
        result->certificate_count = count;
        result->packet_size = packet.size();
        return 0;
    } catch (const std::bad_alloc &) {
        return kTrustAllocError;
    }
}

int32_t nativeTrustEvaluate(const mine_trust_request *request, mine_trust_result *result, void **output) {
    if (output) *output = nullptr;
    if (!result || !output || !request ||
        (request->size != MINE_TRUST_REQUEST_V1_SIZE && request->size != MINE_TRUST_REQUEST_V2_SIZE) ||
        !request->certificate_count || !request->certificates ||
        (request->anchor_count && !request->anchors)) {
        return kTrustParamError;
    }
    *result = {};
    result->size = sizeof(*result);
    try {
        CertChain chain;
        for (uint64_t i = 0; i < request->certificate_count; ++i) {
            const auto &der = request->certificates[i];
            if (!der.bytes || !der.length || der.length > INT_MAX) return kTrustParamError;
            if (mbedtls_x509_crt_parse_der(&chain.crt, static_cast<const unsigned char *>(der.bytes),
                                           size_t(der.length)) != 0) {
                return kTrustDecodeError;
            }
        }
        CertChain customAnchors;
        bool useCustom = false;
        if (request->anchor_count || (request->flags & MINE_TRUST_ANCHORS_ONLY)) {
            useCustom = true;
            if (!(request->flags & MINE_TRUST_ANCHORS_ONLY)) {
                const char *envPath = std::getenv("SSL_CERT_FILE");
                if (envPath && *envPath)
                    mbedtls_x509_crt_parse_file(&customAnchors.crt, envPath);
                else
                    mbedtls_x509_crt_parse_file(&customAnchors.crt, kOhosCaBundlePath);
            }
            for (uint64_t i = 0; i < request->anchor_count; ++i) {
                const auto &der = request->anchors[i];
                if (!der.bytes || !der.length || der.length > INT_MAX) return kTrustParamError;
                if (mbedtls_x509_crt_parse_der(&customAnchors.crt, static_cast<const unsigned char *>(der.bytes),
                                               size_t(der.length)) != 0) {
                    return kTrustDecodeError;
                }
            }
        }
        const mbedtls_x509_crt *trustCa = useCustom ? &customAnchors.crt : systemCaBundle();
        if (!trustCa && !(request->flags & MINE_TRUST_ANCHORS_ONLY)) return kTrustUnavailableError;

        uint32_t verifyFlags = 0;
        const char *hostname = (request->hostname && *request->hostname) ? request->hostname : nullptr;
        const int rc = mbedtls_x509_crt_verify_with_profile(
            &chain.crt, const_cast<mbedtls_x509_crt *>(trustCa), nullptr,
            &mbedtls_x509_crt_profile_default, hostname, &verifyFlags, nullptr, nullptr);

        uint32_t failures = 0;
        if (verifyFlags & (MBEDTLS_X509_BADCERT_EXPIRED | MBEDTLS_X509_BADCRL_EXPIRED))
            failures |= MINE_TRUST_EXPIRED;
        if (verifyFlags & (MBEDTLS_X509_BADCERT_FUTURE | MBEDTLS_X509_BADCRL_FUTURE))
            failures |= MINE_TRUST_FUTURE;
        if (verifyFlags & MBEDTLS_X509_BADCERT_CN_MISMATCH)
            failures |= MINE_TRUST_HOSTNAME;
        if (verifyFlags & MBEDTLS_X509_BADCERT_NOT_TRUSTED)
            failures |= MINE_TRUST_UNTRUSTED;
        if (verifyFlags & (MBEDTLS_X509_BADCERT_BAD_MD | MBEDTLS_X509_BADCERT_BAD_PK | MBEDTLS_X509_BADCERT_BAD_KEY))
            failures |= MINE_TRUST_SIGNATURE;
        if (verifyFlags & MBEDTLS_X509_BADCERT_REVOKED)
            failures |= MINE_TRUST_REVOKED;
        if (rc != 0 && failures == 0)
            failures |= MINE_TRUST_POLICY;

        result->failures = failures;
        result->native_error = rc;
        result->error_depth = 0;

        if (failures) {
            std::fprintf(stderr, "mine: SecTrust host certs=%llu anchors=%llu host=%.128s failures=0x%x rc=%d flags=0x%x\n",
                         (unsigned long long)request->certificate_count,
                         (unsigned long long)request->anchor_count,
                         hostname ? hostname : "", failures, rc, verifyFlags);
        }

        std::vector<uint8_t> packet;
        uint32_t count = 0;
        for (const mbedtls_x509_crt *cur = &chain.crt; cur; cur = cur->next) {
            if (!cur->raw.p || !cur->raw.len) continue;
            appendCertRecord(packet, cur->raw.p, cur->raw.len, 0);
            ++count;
        }
        if (!packet.empty()) {
            void *memory = guest_malloc(packet.size());
            if (!memory) return kTrustAllocError;
            std::memcpy(memory, packet.data(), packet.size());
            *output = memory;
        }
        result->certificate_count = count;
        result->packet_size = packet.size();
        return 0;
    } catch (const std::bad_alloc &) {
        return kTrustAllocError;
    }
}

int32_t nativeCodesignVerifyCms(const void *, size_t, const void *, size_t, mine_codesign_cms_facts *facts) {
    if (facts) std::memset(facts, 0, sizeof(*facts));
    return MINE_CODESIGN_UNAVAILABLE;
}

int32_t nativePkcs12Decode(const mine_pkcs12_request *, mine_pkcs12_result *result, void **output) {
    if (output) *output = nullptr;
    if (result) {
        *result = {};
        result->size = sizeof(*result);
    }
    return kTrustUnavailableError;
}

// ---- CommonCrypto SHA-256 & streaming digest (MbedTLS) ----

int nativeSha256(const void *bytes, size_t count, unsigned char *output) {
    if (!output || (count && !bytes)) return 0;
    return mbedtls_sha256(static_cast<const unsigned char *>(bytes), count, output, 0) == 0 ? 1 : 0;
}

std::atomic<uint64_t> digestLive{0};
struct DigestCtx {
    mbedtls_sha256_context ctx;
    std::mutex mutex;
    DigestCtx() {
        mbedtls_sha256_init(&ctx);
        ++digestLive;
    }
    ~DigestCtx() {
        mbedtls_sha256_free(&ctx);
        --digestLive;
    }
};
std::mutex digestMutex;
std::unordered_map<uint64_t, std::shared_ptr<DigestCtx>> digestRegistry;
uint64_t digestNext = 1;

int nativeDigestCreate(uint32_t algorithm, uint64_t *out) {
    if (out) *out = 0;
    if (!out) return kCCParamError;
    if (algorithm != MINE_DIGEST_SHA256) return kCCUnimplemented;
    auto entry = std::make_shared<DigestCtx>();
    if (mbedtls_sha256_starts(&entry->ctx, 0) != 0) return kCCUnspecifiedError;
    std::lock_guard lock(digestMutex);
    const uint64_t id = digestNext++;
    digestRegistry.emplace(id, std::move(entry));
    *out = id;
    return kCCSuccess;
}

int nativeDigestClone(uint64_t handle, uint64_t *out) {
    if (out) *out = 0;
    if (!out) return kCCParamError;
    std::shared_ptr<DigestCtx> src;
    {
        std::lock_guard lock(digestMutex);
        auto it = digestRegistry.find(handle);
        if (it == digestRegistry.end()) return kCCParamError;
        src = it->second;
    }
    auto copy = std::make_shared<DigestCtx>();
    {
        std::lock_guard lock(src->mutex);
        mbedtls_sha256_clone(&copy->ctx, &src->ctx);
    }
    std::lock_guard lock(digestMutex);
    const uint64_t id = digestNext++;
    digestRegistry.emplace(id, std::move(copy));
    *out = id;
    return kCCSuccess;
}

int nativeDigestUpdate(uint64_t handle, const void *bytes, size_t count) {
    if (count && !bytes) return kCCParamError;
    std::shared_ptr<DigestCtx> entry;
    {
        std::lock_guard lock(digestMutex);
        auto it = digestRegistry.find(handle);
        if (it == digestRegistry.end()) return kCCParamError;
        entry = it->second;
    }
    std::lock_guard lock(entry->mutex);
    if (!count) return kCCSuccess;
    return mbedtls_sha256_update(&entry->ctx, static_cast<const unsigned char *>(bytes), count) == 0
        ? kCCSuccess : kCCUnspecifiedError;
}

int nativeDigestSnapshot(uint64_t handle, void *bytes, size_t capacity, size_t *written) {
    if (written) *written = 0;
    if (!written || (capacity && !bytes)) return kCCParamError;
    if (capacity < 32) return kCCBufferTooSmall;
    std::shared_ptr<DigestCtx> entry;
    {
        std::lock_guard lock(digestMutex);
        auto it = digestRegistry.find(handle);
        if (it == digestRegistry.end()) return kCCParamError;
        entry = it->second;
    }
    mbedtls_sha256_context copy;
    mbedtls_sha256_init(&copy);
    {
        std::lock_guard lock(entry->mutex);
        mbedtls_sha256_clone(&copy, &entry->ctx);
    }
    const int rc = mbedtls_sha256_finish(&copy, static_cast<unsigned char *>(bytes));
    mbedtls_sha256_free(&copy);
    if (rc != 0) return kCCUnspecifiedError;
    *written = 32;
    return kCCSuccess;
}

int nativeDigestRelease(uint64_t handle) {
    std::shared_ptr<DigestCtx> drop;
    {
        std::lock_guard lock(digestMutex);
        auto it = digestRegistry.find(handle);
        if (it == digestRegistry.end()) return kCCParamError;
        drop = std::move(it->second);
        digestRegistry.erase(it);
    }
    return kCCSuccess;
}

uint64_t nativeDigestLive() { return digestLive.load(); }

// ---- CommonCrypto symmetric cipher (MbedTLS AES-128/192/256) ----

std::atomic<uint64_t> ccLive{0};
struct CipherCtx {
    mbedtls_cipher_context_t ctx;
    std::mutex mutex;
    uint32_t operation = 0, mode = 0, padding = 0;
    uint64_t input = 0, output = 0;
    bool finished = false;
    CipherCtx() {
        mbedtls_cipher_init(&ctx);
        ++ccLive;
    }
    ~CipherCtx() {
        mbedtls_cipher_free(&ctx);
        --ccLive;
    }
    bool blocked() const { return mode == kCCModeECB || mode == kCCModeCBC; }
};
std::mutex ccMutex;
std::unordered_map<uint64_t, std::shared_ptr<CipherCtx>> ccRegistry;
uint64_t ccNext = 1;

mbedtls_cipher_type_t selectAesCipher(uint32_t mode, size_t keyLen) {
    switch (mode) {
    case kCCModeECB:
        return keyLen == 16 ? MBEDTLS_CIPHER_AES_128_ECB
             : keyLen == 24 ? MBEDTLS_CIPHER_AES_192_ECB
                            : MBEDTLS_CIPHER_AES_256_ECB;
    case kCCModeCBC:
        return keyLen == 16 ? MBEDTLS_CIPHER_AES_128_CBC
             : keyLen == 24 ? MBEDTLS_CIPHER_AES_192_CBC
                            : MBEDTLS_CIPHER_AES_256_CBC;
    case kCCModeCFB:
        return keyLen == 16 ? MBEDTLS_CIPHER_AES_128_CFB128
             : keyLen == 24 ? MBEDTLS_CIPHER_AES_192_CFB128
                            : MBEDTLS_CIPHER_AES_256_CFB128;
    case kCCModeCTR:
        return keyLen == 16 ? MBEDTLS_CIPHER_AES_128_CTR
             : keyLen == 24 ? MBEDTLS_CIPHER_AES_192_CTR
                            : MBEDTLS_CIPHER_AES_256_CTR;
    case kCCModeOFB:
        return keyLen == 16 ? MBEDTLS_CIPHER_AES_128_OFB
             : keyLen == 24 ? MBEDTLS_CIPHER_AES_192_OFB
                            : MBEDTLS_CIPHER_AES_256_OFB;
    default:
        return MBEDTLS_CIPHER_NONE;
    }
}

int nativeCcCreate(const mine_cc_parameters *p, uint64_t *out) {
    if (out) *out = 0;
    if (!out || !p || p->struct_size != sizeof(*p) || p->reserved || p->operation > 1 || !p->key)
        return kCCParamError;
    if (p->algorithm != 0) return kCCUnimplemented;
    if (p->key_length != 16 && p->key_length != 24 && p->key_length != 32) return kCCKeySizeError;
    if (p->rounds || p->tweak || p->tweak_length) return kCCUnimplemented;
    if (p->padding > 1) return kCCParamError;
    if (p->mode == kCCModeCTR ? p->options != kCCModeOptionCTR_BE : p->options != 0)
        return kCCUnimplemented;
    const auto type = selectAesCipher(p->mode, size_t(p->key_length));
    if (type == MBEDTLS_CIPHER_NONE) return kCCUnimplemented;
    const auto *info = mbedtls_cipher_info_from_type(type);
    if (!info) return kCCUnimplemented;

    auto c = std::make_shared<CipherCtx>();
    c->operation = p->operation;
    c->mode = p->mode;
    c->padding = p->padding;
    if (!c->blocked() && p->padding != 0) return kCCParamError;

    if (mbedtls_cipher_setup(&c->ctx, info) != 0) return kCCMemoryFailure;
    const auto op = p->operation == kCCEncrypt ? MBEDTLS_ENCRYPT : MBEDTLS_DECRYPT;
    if (mbedtls_cipher_setkey(&c->ctx, static_cast<const unsigned char *>(p->key),
                              int(p->key_length * 8), op) != 0)
        return kCCUnspecifiedError;
    if (p->mode == kCCModeCBC) {
        const auto pad = p->padding ? MBEDTLS_PADDING_PKCS7 : MBEDTLS_PADDING_NONE;
        if (mbedtls_cipher_set_padding_mode(&c->ctx, pad) != 0) return kCCUnspecifiedError;
    }
    if (p->mode != kCCModeECB) {
        unsigned char zeroIv[16]{};
        const auto *iv = p->iv ? static_cast<const unsigned char *>(p->iv) : zeroIv;
        if (mbedtls_cipher_set_iv(&c->ctx, iv, 16) != 0) return kCCUnspecifiedError;
    }
    if (mbedtls_cipher_reset(&c->ctx) != 0) return kCCUnspecifiedError;

    std::lock_guard lock(ccMutex);
    const uint64_t id = ccNext++;
    ccRegistry.emplace(id, std::move(c));
    *out = id;
    return kCCSuccess;
}

int nativeCcUpdate(uint64_t handle, const void *input, size_t n, void *output, size_t capacity, size_t *moved) {
    if (moved) *moved = 0;
    if (!moved || (n && !input)) return kCCParamError;
    std::shared_ptr<CipherCtx> c;
    {
        std::lock_guard lock(ccMutex);
        auto it = ccRegistry.find(handle);
        if (it == ccRegistry.end()) return kCCParamError;
        c = it->second;
    }
    std::lock_guard lock(c->mutex);
    if (c->finished) return kCCCallSequenceError;
    if (n > UINT64_MAX - c->input) return kCCOverflow;
    const uint64_t total = c->input + n;
    uint64_t expected = total;
    if (c->blocked()) {
        expected = (total / 16) * 16;
        if (c->padding && c->operation == kCCDecrypt)
            expected = total ? (((total - 1) / 16) * 16) : 0;
    }
    if (expected < c->output) return kCCOverflow;
    const size_t required = size_t(expected - c->output);
    if (capacity < required) return kCCBufferTooSmall;
    if (required && !output) return kCCParamError;
    if (!n) return kCCSuccess;

    // MbedTLS ECB processes single 16-byte blocks; handle ECB buffering directly or via update.
    if (c->mode == kCCModeECB) {
        // Use standard cipher_update block-by-block for aligned chunks
        const auto *src = static_cast<const unsigned char *>(input);
        auto *dst = static_cast<unsigned char *>(output);
        if (n % 16 != 0) return kCCUnimplemented;
        size_t totalOut = 0;
        for (size_t off = 0; off < n; off += 16) {
            size_t olen = 0;
            if (mbedtls_cipher_update(&c->ctx, src + off, 16, dst + totalOut, &olen) != 0)
                return kCCUnspecifiedError;
            totalOut += olen;
        }
        c->input = total;
        c->output += totalOut;
        *moved = totalOut;
        return kCCSuccess;
    }

    unsigned char scratch[32]{};
    auto *dst = required ? static_cast<unsigned char *>(output) : scratch;
    size_t olen = 0;
    if (mbedtls_cipher_update(&c->ctx, static_cast<const unsigned char *>(input), n, dst, &olen) != 0)
        return kCCUnspecifiedError;
    c->input = total;
    c->output += olen;
    *moved = olen;
    return kCCSuccess;
}

int nativeCcFinal(uint64_t handle, void *output, size_t capacity, size_t *moved) {
    if (moved) *moved = 0;
    if (!moved) return kCCParamError;
    std::shared_ptr<CipherCtx> c;
    {
        std::lock_guard lock(ccMutex);
        auto it = ccRegistry.find(handle);
        if (it == ccRegistry.end()) return kCCParamError;
        c = it->second;
    }
    std::lock_guard lock(c->mutex);
    if (c->finished) return kCCCallSequenceError;
    if (c->blocked() && (!c->padding || c->operation == kCCDecrypt) && (c->input % 16) != 0) {
        c->finished = true;
        return kCCAlignmentError;
    }
    unsigned char block[32]{};
    size_t olen = 0;
    const int rc = mbedtls_cipher_finish(&c->ctx, block, &olen);
    c->finished = true;
    if (rc != 0) {
        mbedtls_platform_zeroize(block, sizeof(block));
        return (c->padding && c->operation == kCCDecrypt) ? kCCDecodeError : kCCUnspecifiedError;
    }
    if (capacity < olen) {
        mbedtls_platform_zeroize(block, sizeof(block));
        return kCCBufferTooSmall;
    }
    if (olen && !output) {
        mbedtls_platform_zeroize(block, sizeof(block));
        return kCCParamError;
    }
    if (olen) std::memcpy(output, block, olen);
    mbedtls_platform_zeroize(block, sizeof(block));
    c->output += olen;
    *moved = olen;
    return kCCSuccess;
}

int nativeCcReset(uint64_t handle, const void *iv) {
    std::shared_ptr<CipherCtx> c;
    {
        std::lock_guard lock(ccMutex);
        auto it = ccRegistry.find(handle);
        if (it == ccRegistry.end()) return kCCParamError;
        c = it->second;
    }
    std::lock_guard lock(c->mutex);
    if (c->mode != kCCModeCBC && c->mode != kCCModeCTR) return kCCUnimplemented;
    unsigned char zeroIv[16]{};
    const auto *nextIv = iv ? static_cast<const unsigned char *>(iv) : zeroIv;
    if (mbedtls_cipher_set_iv(&c->ctx, nextIv, 16) != 0 || mbedtls_cipher_reset(&c->ctx) != 0)
        return kCCUnspecifiedError;
    c->input = c->output = 0;
    c->finished = false;
    return kCCSuccess;
}

int nativeCcRelease(uint64_t handle) {
    std::shared_ptr<CipherCtx> drop;
    {
        std::lock_guard lock(ccMutex);
        auto it = ccRegistry.find(handle);
        if (it == ccRegistry.end()) return kCCParamError;
        drop = std::move(it->second);
        ccRegistry.erase(it);
    }
    return kCCSuccess;
}

uint64_t nativeCcLive() { return ccLive.load(); }
} // namespace

std::optional<uintptr_t> nativeCryptoTrustExport(std::string_view name) {
    if (name == "_mine_host_trust_evaluate") return uintptr_t(&nativeTrustEvaluate);
    if (name == "_mine_host_trust_copy_anchors") return uintptr_t(&nativeTrustCopyAnchors);
    if (name == "_mine_host_codesign_verify_detached_cms") return uintptr_t(&nativeCodesignVerifyCms);
    if (name == "_mine_host_pkcs12_decode") return uintptr_t(&nativePkcs12Decode);
    if (name == "_mine_host_cc_sha256") return uintptr_t(&nativeSha256);
    if (name == "_mine_host_arm64_digest_create") return uintptr_t(&nativeDigestCreate);
    if (name == "_mine_host_arm64_digest_clone") return uintptr_t(&nativeDigestClone);
    if (name == "_mine_host_arm64_digest_update") return uintptr_t(&nativeDigestUpdate);
    if (name == "_mine_host_arm64_digest_snapshot") return uintptr_t(&nativeDigestSnapshot);
    if (name == "_mine_host_arm64_digest_release") return uintptr_t(&nativeDigestRelease);
    if (name == "_mine_host_arm64_digest_live_contexts") return uintptr_t(&nativeDigestLive);
    if (name == "_mine_host_arm64_cc_create") return uintptr_t(&nativeCcCreate);
    if (name == "_mine_host_arm64_cc_update") return uintptr_t(&nativeCcUpdate);
    if (name == "_mine_host_arm64_cc_final") return uintptr_t(&nativeCcFinal);
    if (name == "_mine_host_arm64_cc_reset") return uintptr_t(&nativeCcReset);
    if (name == "_mine_host_arm64_cc_release") return uintptr_t(&nativeCcRelease);
    if (name == "_mine_host_arm64_cc_live_contexts") return uintptr_t(&nativeCcLive);
    return std::nullopt;
}
} // namespace mine::ohos
