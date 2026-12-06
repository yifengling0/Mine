/* SPDX-License-Identifier: MIT */
#pragma once
#include <sys/types.h>
#include <uuid/uuid.h>

#define ID_TYPE_UID 0
#define ID_TYPE_GID 1

#ifdef __cplusplus
extern "C" {
#endif
int mbr_uid_to_uuid(uid_t, uuid_t);
int mbr_gid_to_uuid(gid_t, uuid_t);
int mbr_uuid_to_id(const uuid_t, id_t *, int *);
#ifdef __cplusplus
}
#endif
