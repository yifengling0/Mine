// SPDX-License-Identifier: MIT
#pragma once
#include "darwin_errno.hpp"
#include <cerrno>
#include <cstddef>
#include <cstdint>
#include <cstring>
#include <netdb.h>

namespace mine {
inline int copy_protocol(const protoent *protocol, protoent *entry, char *buffer, size_t length) {
    static_assert(sizeof(protoent) == 24 && offsetof(protoent, p_proto) == 16);
    if (!entry || !buffer) return -darwin_errno(EINVAL);
    if (!protocol) return 0;
    size_t count = 0;
    while (protocol->p_aliases && protocol->p_aliases[count]) ++count;
    const size_t padding = (0 - reinterpret_cast<uintptr_t>(buffer)) & (alignof(char *) - 1);
    if (padding > length || count >= (length - padding) / sizeof(char *))
        return -darwin_errno(ERANGE);
    auto **aliases = reinterpret_cast<char **>(buffer + padding);
    auto *text = reinterpret_cast<char *>(aliases + count + 1);
    size_t remaining = length - static_cast<size_t>(text - buffer);
    auto copy = [&](const char *value) -> char * {
        if (!value) return nullptr;
        const size_t bytes = std::strlen(value) + 1;
        if (bytes > remaining) return nullptr;
        auto *start = text;
        std::memcpy(text, value, bytes);
        text += bytes;
        remaining -= bytes;
        return start;
    };
    auto *name = copy(protocol->p_name);
    if (!name) return -darwin_errno(ERANGE);
    for (size_t i = 0; i < count; ++i) {
        aliases[i] = copy(protocol->p_aliases[i]);
        if (!aliases[i]) return -darwin_errno(ERANGE);
    }
    aliases[count] = nullptr;
    *entry = {name, aliases, protocol->p_proto};
    return 1;
}
}
