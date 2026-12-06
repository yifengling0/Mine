// SPDX-License-Identifier: MIT
#pragma once
#include <cstddef>
#include <cstring>

namespace mine {
inline size_t copyEnvironment(char *const *environment, char *out, size_t capacity) {
    size_t size = 0;
    for (auto entry = environment; entry && *entry; ++entry) {
        const size_t length = std::strlen(*entry) + 1;
        if (out && size <= capacity && length <= capacity - size)
            std::memcpy(out + size, *entry, length);
        size += length;
    }
    return size;
}
} // namespace mine
