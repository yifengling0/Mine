// SPDX-License-Identifier: MIT
#pragma once
#include <algorithm>
#include <array>
#include <cstdint>
#include <optional>
#include <string>
#include <string_view>
#ifdef __OHOS__
#include <mbedtls/sha1.h>
#else
#include <openssl/sha.h>
#endif

namespace mine {
using DisplayUuid = std::array<uint8_t, 16>;

inline std::optional<DisplayUuid> displayUuidForName(std::string_view displayName) {
    static constexpr DisplayUuid urlNamespace{
        0x6b, 0xa7, 0xb8, 0x11, 0x9d, 0xad, 0x11, 0xd1,
        0x80, 0xb4, 0x00, 0xc0, 0x4f, 0xd4, 0x30, 0xc8};
    std::string name(reinterpret_cast<const char *>(urlNamespace.data()), urlNamespace.size());
    name.append(displayName);
    const auto *bytes = reinterpret_cast<const uint8_t *>(name.data());
    uint8_t digest[20];
#ifdef __OHOS__
    if (mbedtls_sha1(bytes, name.size(), digest) != 0) return std::nullopt;
#else
    if (!SHA1(bytes, name.size(), digest)) return std::nullopt;
#endif
    DisplayUuid uuid;
    std::copy_n(digest, uuid.size(), uuid.begin());
    uuid[6] = (uuid[6] & 0x0f) | 0x50;
    uuid[8] = (uuid[8] & 0x3f) | 0x80;
    return uuid;
}
} // namespace mine
