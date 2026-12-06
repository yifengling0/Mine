/* SPDX-License-Identifier: MIT */
#include <errno.h>
#include <membership.h>
#include <stdio.h>
#include <stdlib.h>
#include <sys/acl.h>
#include <unistd.h>

#define CHECK(value) do { \
    if (!(value)) { fprintf(stderr, "ACL line %d failed (errno %d)\n", __LINE__, errno); return 1; } \
} while (0)

int main(void) {
    uuid_t principal;
    id_t identity;
    int kind;
    const uid_t reader = getuid() == 60001 ? 60002 : 60001;
    CHECK(!mbr_uid_to_uuid(reader, principal));
    CHECK(!mbr_uuid_to_id(principal, &identity, &kind) && identity == reader && kind == ID_TYPE_UID);
    CHECK(!mbr_gid_to_uuid(0x01020304, principal));
    CHECK(!mbr_uuid_to_id(principal, &identity, &kind) && identity == 0x01020304 && kind == ID_TYPE_GID);
    CHECK(!mbr_uid_to_uuid(reader, principal));

    char path[] = "/tmp/mine-file-acl-XXXXXX";
    int fd = mkstemp(path);
    CHECK(fd >= 0);
    CHECK(!unlink(path));
    acl_t value = acl_init(1);
    acl_entry_t entry;
    acl_permset_t permissions;
    CHECK(value && !acl_create_entry(&value, &entry) && !acl_set_tag_type(entry, ACL_EXTENDED_ALLOW));
    CHECK(!acl_set_qualifier(entry, principal) && !acl_get_permset(entry, &permissions));
    CHECK(!acl_add_perm(permissions, ACL_READ_DATA) && !acl_set_fd(fd, value));
    acl_flagset_t flags;
    CHECK(!acl_get_flagset_np(entry, &flags) && !acl_add_flag_np(flags, ACL_ENTRY_FILE_INHERIT));
    CHECK(acl_set_fd(fd, value) == -1 && errno == ENOTSUP);
    CHECK(!acl_clear_flags_np(flags) && !acl_set_tag_type(entry, ACL_EXTENDED_DENY));
    CHECK(acl_set_fd(fd, value) == -1 && errno == ENOTSUP);
    CHECK(!acl_free(value));

    value = acl_get_fd(fd);
    acl_tag_t tag;
    CHECK(value && !acl_get_entry(value, ACL_FIRST_ENTRY, &entry));
    CHECK(!acl_get_tag_type(entry, &tag) && tag == ACL_EXTENDED_ALLOW);
    CHECK(!acl_get_permset(entry, &permissions) && acl_get_perm_np(permissions, ACL_READ_DATA) == 1);
    CHECK(acl_get_perm_np(permissions, ACL_WRITE_DATA) == 0);
    void *qualifier = acl_get_qualifier(entry);
    CHECK(qualifier && !mbr_uuid_to_id(qualifier, &identity, &kind) && identity == reader && kind == ID_TYPE_UID);
    CHECK(!acl_free(qualifier) && !acl_free(value));
    value = acl_init(0);
    CHECK(value && !acl_set_fd(fd, value) && !acl_free(value));
    value = acl_get_fd(fd);
    CHECK(value && acl_get_entry(value, ACL_FIRST_ENTRY, &entry) == -1 && !acl_free(value));
    CHECK(!close(fd));
    puts("file-acl: UUID roundtrip, fd access ACL, unsupported ACE leaves policy intact");
    return 0;
}
