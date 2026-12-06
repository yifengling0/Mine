/* SPDX-License-Identifier: MIT */
#include <errno.h>
#include <mine/file_abi.h>

static int set_file_flags(const char *path, unsigned flags, unsigned nofollow) {
    // Darwin UF_IMMUTABLE maps to the immutable flag of the backing filesystem.
    const unsigned user_immutable = 0x00000002;
    if (flags & ~user_immutable) { errno = ENOTSUP; return -1; }
    return mine_file_set_immutable(path, (flags & user_immutable) != 0, nofollow);
}

int chflags(const char *path, unsigned flags) {
    return set_file_flags(path, flags, 0);
}

int lchflags(const char *path, unsigned flags) {
    return set_file_flags(path, flags, 1);
}
