// SPDX-License-Identifier: MIT
#pragma once
#include <cstddef>
#ifdef __OHOS__
#include <mbedtls/sha256.h>
#else
#include <openssl/sha.h>
#endif

namespace mine {
inline constexpr std::size_t sha256Size = 32;

inline bool sha256(const unsigned char *bytes, std::size_t length, unsigned char *digest) {
#ifdef __OHOS__
    return mbedtls_sha256(bytes, length, digest, 0) == 0;
#else
    return SHA256(bytes, length, digest) != nullptr;
#endif
}
}
