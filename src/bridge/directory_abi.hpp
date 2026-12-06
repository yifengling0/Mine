// SPDX-License-Identifier: MIT
#pragma once
#include "../../sdk/include/mine/file_abi.h"
#include <cstddef>
#include <cstring>
#include <dirent.h>

namespace mine {
struct DirectoryPrefix {
    int fd;
    size_t position, size;
    char *buffer;
    int length;
    long seek, padding;
    int flags;
    long mutex_signature;
    char mutex_opaque[56];
    void *positions;
};
static_assert(sizeof(DirectoryPrefix) == MINE_DIRECTORY_PREFIX_SIZE);

inline void convert_dirent(const dirent &entry, mine_dirent64 &out) {
    out = {};
    out.inode = entry.d_ino;
    out.offset = entry.d_off;
    out.type = entry.d_type;
    out.name_length = std::strlen(entry.d_name);
    out.record_length = (offsetof(mine_dirent64, name) + out.name_length + 1 + 3) & ~3;
    std::memcpy(out.name, entry.d_name, out.name_length + 1);
}
} // namespace mine
