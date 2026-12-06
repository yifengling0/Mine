/* SPDX-License-Identifier: MIT */
#pragma once
#include <stddef.h>
#include <stdint.h>

enum { MINE_ACL_WIRE_MAGIC = 0x4d4e4143, MINE_ACL_WIRE_ENTRIES = 128, MINE_POSIX_ACL_VERSION = 2 };
static const unsigned char mine_local_id_uuid_prefixes[2][12] = {
    {0xff, 0xff, 0xee, 0xee, 0xdd, 0xdd, 0xcc, 0xcc, 0xbb, 0xbb, 0xaa, 0xaa},
    {0xaa, 0xaa, 0xbb, 0xbb, 0xcc, 0xcc, 0xdd, 0xdd, 0xee, 0xee, 0xff, 0xff},
};
enum {
    MINE_POSIX_ACL_OWNER = 1, MINE_POSIX_ACL_USER = 2, MINE_POSIX_ACL_GROUP_OWNER = 4,
    MINE_POSIX_ACL_GROUP = 8, MINE_POSIX_ACL_MASK = 16, MINE_POSIX_ACL_OTHER = 32,
};
struct mine_posix_acl_entry { uint16_t tag, permissions; uint32_t id; };
struct mine_acl_wire_entry { uint32_t tag, flags, permissions; unsigned char uuid[16]; };
struct mine_acl_wire {
    uint32_t magic, count, flags;
    struct mine_acl_wire_entry entries[MINE_ACL_WIRE_ENTRIES];
};
static inline size_t mine_acl_wire_size(uint32_t count) {
    return offsetof(struct mine_acl_wire, entries) + (size_t)count * sizeof(struct mine_acl_wire_entry);
}
