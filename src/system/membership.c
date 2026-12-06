/* SPDX-License-Identifier: MIT */
#include <errno.h>
#include <membership.h>
#include <mine/acl_wire.h>
#include <stdint.h>
#include <string.h>

// Directory Services documents these reversible UUID prefixes for principals
// whose system account record does not carry its own UUID.
static int encode_identifier(uint32_t identifier, int type, uuid_t out) {
    if (!out) return EINVAL;
    memcpy(out, mine_local_id_uuid_prefixes[type], sizeof(mine_local_id_uuid_prefixes[type]));
    for (unsigned byte = 0; byte < 4; ++byte)
        out[12 + byte] = (uint8_t)(identifier >> (24 - 8 * byte));
    return 0;
}

int mbr_uid_to_uuid(uid_t uid, uuid_t out) { return encode_identifier(uid, ID_TYPE_UID, out); }
int mbr_gid_to_uuid(gid_t gid, uuid_t out) { return encode_identifier(gid, ID_TYPE_GID, out); }

int mbr_uuid_to_id(const uuid_t uuid, id_t *identifier, int *type) {
    if (!uuid || !identifier || !type) return EINVAL;
    for (int current = ID_TYPE_UID; current <= ID_TYPE_GID; ++current) {
        if (memcmp(uuid, mine_local_id_uuid_prefixes[current], sizeof(mine_local_id_uuid_prefixes[current]))) continue;
        *identifier = (uint32_t)uuid[12] << 24 | (uint32_t)uuid[13] << 16 | (uint32_t)uuid[14] << 8 | uuid[15];
        *type = current;
        return 0;
    }
    return ENOENT;
}
