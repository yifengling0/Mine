/* SPDX-License-Identifier: MIT */
#include <mine/file_acl.h>
#include <mine/acl_wire.h>
#include <membership.h>
#include <errno.h>
#include <stdlib.h>
#include <string.h>

enum { ACL_HANDLE = 0x4d41434c, ENTRY_HANDLE = 0x4d414345 };
static const uint32_t permissionMask = 0x00103ffe;
static const uint32_t flagMask = 0x000201f1;
struct _acl_permset { uint32_t value; };
struct _acl_flagset { uint32_t value; };
struct _acl_entry {
    uint32_t magic;
    struct _acl_permset permissions;
    struct _acl_flagset flags;
    acl_tag_t tag;
    uuid_t qualifier;
};
struct _acl {
    uint32_t magic;
    int count, cursor;
    struct _acl_flagset flags;
    struct _acl_entry entries[ACL_MAX_ENTRIES];
    struct mine_acl_wire wire;
};

static int fail(int error) { errno = error; return -1; }
static int valid_handle(acl_t acl) { return (uintptr_t)acl > 1 && acl->magic == ACL_HANDLE; }
static int valid_entry(acl_entry_t entry) { return entry && entry->magic == ENTRY_HANDLE; }

acl_t acl_init(int count) {
    if (count < 0 || count > ACL_MAX_ENTRIES) { fail(EINVAL); return NULL; }
    acl_t acl = calloc(1, sizeof(*acl));
    if (acl) { acl->magic = ACL_HANDLE; acl->cursor = -1; }
    return acl;
}
acl_t acl_dup(acl_t acl) {
    if (acl == (acl_t)1) return acl;
    if (!valid_handle(acl)) { fail(EINVAL); return NULL; }
    acl_t copy = malloc(sizeof(*copy));
    if (copy) { *copy = *acl; copy->cursor = -1; }
    return copy;
}
int acl_free(void *memory) {
    if ((uintptr_t)memory > 1) free(memory);
    return 0;
}
int acl_create_entry_np(acl_t *acl, acl_entry_t *entry, int index) {
    if (!acl || !valid_handle(*acl) || !entry) return fail(EINVAL);
    acl_t value = *acl;
    if (index == ACL_LAST_ENTRY) index = value->count;
    if (index < 0 || index > value->count) return fail(EINVAL);
    if (value->count == ACL_MAX_ENTRIES) return fail(ENOMEM);
    memmove(value->entries + index + 1, value->entries + index,
            (size_t)(value->count - index) * sizeof(*value->entries));
    *entry = value->entries + index;
    **entry = (struct _acl_entry){.magic = ENTRY_HANDLE};
    ++value->count;
    value->cursor = -1;
    return 0;
}
int acl_create_entry(acl_t *acl, acl_entry_t *entry) { return acl_create_entry_np(acl, entry, ACL_LAST_ENTRY); }
int acl_get_entry(acl_t acl, int id, acl_entry_t *entry) {
    if (!valid_handle(acl) || !entry) return fail(EINVAL);
    int index = id == ACL_NEXT_ENTRY ? acl->cursor + 1 : id == ACL_LAST_ENTRY ? acl->count - 1 : id;
    if (index < 0 || index >= acl->count) return fail(EINVAL);
    *entry = acl->entries + index;
    acl->cursor = index;
    return 0;
}
int acl_copy_entry(acl_entry_t destination, acl_entry_t source) {
    if (!valid_entry(destination) || !valid_entry(source) || destination == source) return fail(EINVAL);
    *destination = *source;
    return 0;
}
int acl_delete_entry(acl_t acl, acl_entry_t entry) {
    if (!valid_handle(acl) || !entry) return fail(EINVAL);
    for (int i = 0; i < acl->count; ++i) {
        if (&acl->entries[i] != entry) continue;
        --acl->count;
        memmove(entry, entry + 1, (size_t)(acl->count - i) * sizeof(*entry));
        acl->entries[acl->count].magic = 0;
        acl->cursor = -1;
        return 0;
    }
    return fail(EINVAL);
}
int acl_valid(acl_t acl) {
    if (!valid_handle(acl)) return fail(EINVAL);
    for (int i = 0; i < acl->count; ++i)
        if (acl->entries[i].tag != ACL_EXTENDED_ALLOW && acl->entries[i].tag != ACL_EXTENDED_DENY)
            return fail(EINVAL);
    return 0;
}

void *acl_get_qualifier(acl_entry_t entry) {
    if (!valid_entry(entry) || entry->tag == ACL_UNDEFINED_TAG) { fail(EINVAL); return NULL; }
    void *copy = malloc(sizeof(entry->qualifier));
    return copy ? memcpy(copy, entry->qualifier, sizeof(entry->qualifier)) : NULL;
}
int acl_set_qualifier(acl_entry_t entry, const void *qualifier) {
    if (!valid_entry(entry) || !qualifier) return fail(EINVAL);
    memcpy(entry->qualifier, qualifier, sizeof(entry->qualifier));
    return 0;
}
int acl_get_tag_type(acl_entry_t entry, acl_tag_t *tag) {
    if (!valid_entry(entry) || !tag) return fail(EINVAL);
    *tag = entry->tag;
    return 0;
}
int acl_set_tag_type(acl_entry_t entry, acl_tag_t tag) {
    if (!valid_entry(entry) || (tag != ACL_EXTENDED_ALLOW && tag != ACL_EXTENDED_DENY)) return fail(EINVAL);
    entry->tag = tag;
    return 0;
}
int acl_get_permset(acl_entry_t entry, acl_permset_t *permissions) {
    if (!valid_entry(entry) || !permissions) return fail(EINVAL);
    *permissions = &entry->permissions;
    return 0;
}
int acl_set_permset(acl_entry_t entry, acl_permset_t permissions) {
    if (!valid_entry(entry) || !permissions || permissions->value & ~permissionMask) return fail(EINVAL);
    entry->permissions = *permissions;
    return 0;
}
int acl_get_perm_np(acl_permset_t set, acl_perm_t bits) {
    return !set || bits & ~permissionMask ? fail(EINVAL) : (set->value & bits) == (uint32_t)bits;
}
int acl_add_perm(acl_permset_t set, acl_perm_t bits) {
    if (!set || bits & ~permissionMask) return fail(EINVAL);
    set->value |= bits;
    return 0;
}
int acl_delete_perm(acl_permset_t set, acl_perm_t bits) {
    if (!set || bits & ~permissionMask) return fail(EINVAL);
    set->value &= ~(uint32_t)bits;
    return 0;
}
int acl_clear_perms(acl_permset_t set) {
    if (!set) return fail(EINVAL);
    set->value = 0;
    return 0;
}
int acl_get_permset_mask_np(acl_entry_t entry, acl_permset_mask_t *mask) {
    if (!valid_entry(entry) || !mask) return fail(EINVAL);
    *mask = entry->permissions.value;
    return 0;
}
int acl_set_permset_mask_np(acl_entry_t entry, acl_permset_mask_t mask) {
    if (!valid_entry(entry) || mask & ~(uint64_t)permissionMask) return fail(EINVAL);
    entry->permissions.value = (uint32_t)mask;
    return 0;
}
int acl_maximal_permset_mask_np(acl_permset_mask_t *mask) {
    if (!mask) return fail(EINVAL);
    *mask = permissionMask;
    return 0;
}
int acl_get_flagset_np(void *object, acl_flagset_t *set) {
    if ((uintptr_t)object <= 1 || !set) return fail(EINVAL);
    switch (*(const uint32_t *)object) {
    case ACL_HANDLE: *set = &((acl_t)object)->flags; return 0;
    case ENTRY_HANDLE: *set = &((acl_entry_t)object)->flags; return 0;
    default: return fail(EINVAL);
    }
}
int acl_set_flagset_np(void *object, acl_flagset_t set) {
    acl_flagset_t target;
    if (!set || set->value & ~flagMask) return fail(EINVAL);
    if (acl_get_flagset_np(object, &target)) return -1;
    *target = *set;
    return 0;
}
int acl_get_flag_np(acl_flagset_t set, acl_flag_t bits) {
    return !set || bits & ~flagMask ? fail(EINVAL) : (set->value & bits) == (uint32_t)bits;
}
int acl_add_flag_np(acl_flagset_t set, acl_flag_t bits) {
    if (!set || bits & ~flagMask) return fail(EINVAL);
    set->value |= bits;
    return 0;
}
int acl_delete_flag_np(acl_flagset_t set, acl_flag_t bits) {
    if (!set || bits & ~flagMask) return fail(EINVAL);
    set->value &= ~(uint32_t)bits;
    return 0;
}
int acl_clear_flags_np(acl_flagset_t set) {
    if (!set) return fail(EINVAL);
    set->value = 0;
    return 0;
}

acl_t mine_acl_from_bytes(const void *bytes, size_t size) {
    if (size && (!bytes || size < sizeof(uint32_t))) { fail(EINVAL); return NULL; }
    acl_t acl = acl_init(0);
    if (!acl || !size) return acl;
    uint32_t rawVersion;
    memcpy(&rawVersion, bytes, sizeof(rawVersion));
    if (rawVersion == MINE_ACL_WIRE_MAGIC) {
        if (size < offsetof(struct mine_acl_wire, entries) || size > sizeof(acl->wire)) goto invalid;
        memcpy(&acl->wire, bytes, size);
        if (acl->wire.count > ACL_MAX_ENTRIES || acl->wire.flags & ~flagMask ||
            size != mine_acl_wire_size(acl->wire.count)) goto invalid;
        acl->flags.value = acl->wire.flags;
        for (uint32_t i = 0; i < acl->wire.count; ++i) {
            const struct mine_acl_wire_entry *record = acl->wire.entries + i;
            acl_entry_t entry = acl->entries + acl->count++;
            if (record->flags & ~flagMask || record->permissions & ~permissionMask) goto invalid;
            *entry = (struct _acl_entry){.magic = ENTRY_HANDLE, .tag = (acl_tag_t)record->tag,
                .flags.value = record->flags, .permissions.value = record->permissions};
            memcpy(entry->qualifier, record->uuid, sizeof(entry->qualifier));
        }
        if (acl_valid(acl)) goto invalid;
    } else if (rawVersion == MINE_POSIX_ACL_VERSION) {
        if ((size - sizeof(rawVersion)) % sizeof(struct mine_posix_acl_entry)) goto invalid;
        const unsigned char *cursor = (const unsigned char *)bytes + sizeof(rawVersion);
        const unsigned char *end = (const unsigned char *)bytes + size;
        uint16_t mask = 7;
        for (const unsigned char *position = cursor; position < end; position += sizeof(struct mine_posix_acl_entry)) {
            struct mine_posix_acl_entry entry;
            memcpy(&entry, position, sizeof(entry));
            if (entry.tag == MINE_POSIX_ACL_MASK) mask = entry.permissions & 7;
        }
        for (; cursor < end; cursor += sizeof(struct mine_posix_acl_entry)) {
            struct mine_posix_acl_entry record;
            memcpy(&record, cursor, sizeof(record));
            if (record.tag != MINE_POSIX_ACL_USER && record.tag != MINE_POSIX_ACL_GROUP) continue;
            if (acl->count == ACL_MAX_ENTRIES) goto invalid;
            acl_entry_t entry = acl->entries + acl->count++;
            *entry = (struct _acl_entry){.magic = ENTRY_HANDLE, .tag = ACL_EXTENDED_ALLOW};
            if (record.tag == MINE_POSIX_ACL_USER) mbr_uid_to_uuid(record.id, entry->qualifier);
            else mbr_gid_to_uuid(record.id, entry->qualifier);
            const uint16_t rights = record.permissions & mask;
            entry->permissions.value = (rights & 4 ? ACL_READ_DATA : 0) | (rights & 2 ? ACL_WRITE_DATA : 0) |
                                       (rights & 1 ? ACL_EXECUTE : 0);
        }
    } else goto invalid;
    return acl;
invalid:
    acl_free(acl);
    fail(EINVAL);
    return NULL;
}

int mine_acl_bytes(acl_t acl, const void **bytes, size_t *size) {
    if (!bytes || !size || acl_valid(acl)) return fail(EINVAL);
    acl->wire.magic = MINE_ACL_WIRE_MAGIC;
    acl->wire.count = (uint32_t)acl->count;
    acl->wire.flags = acl->flags.value;
    for (int i = 0; i < acl->count; ++i) {
        const acl_entry_t entry = acl->entries + i;
        struct mine_acl_wire_entry *record = acl->wire.entries + i;
        *record = (struct mine_acl_wire_entry){.tag = entry->tag, .flags = entry->flags.value,
                                             .permissions = entry->permissions.value};
        memcpy(record->uuid, entry->qualifier, sizeof(record->uuid));
    }
    *bytes = &acl->wire;
    *size = mine_acl_wire_size(acl->wire.count);
    return 0;
}
