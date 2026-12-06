/* SPDX-License-Identifier: MIT -- opaque file ACL handles. */
#pragma once
#include <stdint.h>
#include <sys/types.h>
typedef struct _acl *acl_t;
typedef struct _acl_entry *acl_entry_t;
typedef struct _acl_permset *acl_permset_t;
typedef struct _acl_flagset *acl_flagset_t;
typedef uint64_t acl_permset_mask_t;
typedef enum { ACL_TYPE_ACCESS=0, ACL_TYPE_DEFAULT=1, ACL_TYPE_EXTENDED=0x100 } acl_type_t;
typedef enum { ACL_FIRST_ENTRY=0, ACL_NEXT_ENTRY=-1, ACL_LAST_ENTRY=-2 } acl_entry_id_t;
typedef enum { ACL_UNDEFINED_TAG=0, ACL_EXTENDED_ALLOW=1, ACL_EXTENDED_DENY=2 } acl_tag_t;
typedef enum {
    ACL_READ_DATA=1<<1, ACL_LIST_DIRECTORY=ACL_READ_DATA,
    ACL_WRITE_DATA=1<<2, ACL_ADD_FILE=ACL_WRITE_DATA,
    ACL_EXECUTE=1<<3, ACL_SEARCH=ACL_EXECUTE, ACL_DELETE=1<<4,
    ACL_APPEND_DATA=1<<5, ACL_ADD_SUBDIRECTORY=ACL_APPEND_DATA,
    ACL_DELETE_CHILD=1<<6, ACL_READ_ATTRIBUTES=1<<7, ACL_WRITE_ATTRIBUTES=1<<8,
    ACL_READ_EXTATTRIBUTES=1<<9, ACL_WRITE_EXTATTRIBUTES=1<<10, ACL_READ_SECURITY=1<<11,
    ACL_WRITE_SECURITY=1<<12, ACL_CHANGE_OWNER=1<<13, ACL_SYNCHRONIZE=1<<20,
} acl_perm_t;
typedef enum {
    ACL_FLAG_DEFER_INHERIT=1<<0, ACL_FLAG_NO_INHERIT=1<<17, ACL_ENTRY_INHERITED=1<<4,
    ACL_ENTRY_FILE_INHERIT=1<<5, ACL_ENTRY_DIRECTORY_INHERIT=1<<6, ACL_ENTRY_LIMIT_INHERIT=1<<7,
    ACL_ENTRY_ONLY_INHERIT=1<<8,
} acl_flag_t;
#define ACL_MAX_ENTRIES 128
#ifdef __cplusplus
extern "C" {
#endif
acl_t acl_init(int);
acl_t acl_dup(acl_t);
int acl_free(void *);
int acl_create_entry(acl_t *, acl_entry_t *);
int acl_create_entry_np(acl_t *, acl_entry_t *, int);
int acl_get_entry(acl_t, int, acl_entry_t *);
int acl_copy_entry(acl_entry_t, acl_entry_t);
int acl_delete_entry(acl_t, acl_entry_t);
int acl_valid(acl_t);
void *acl_get_qualifier(acl_entry_t);
int acl_set_qualifier(acl_entry_t, const void *);
int acl_get_tag_type(acl_entry_t, acl_tag_t *);
int acl_set_tag_type(acl_entry_t, acl_tag_t);
int acl_get_permset(acl_entry_t, acl_permset_t *);
int acl_set_permset(acl_entry_t, acl_permset_t);
int acl_get_perm_np(acl_permset_t, acl_perm_t);
int acl_add_perm(acl_permset_t, acl_perm_t);
int acl_delete_perm(acl_permset_t, acl_perm_t);
int acl_clear_perms(acl_permset_t);
int acl_get_permset_mask_np(acl_entry_t, acl_permset_mask_t *);
int acl_set_permset_mask_np(acl_entry_t, acl_permset_mask_t);
int acl_maximal_permset_mask_np(acl_permset_mask_t *);
int acl_get_flagset_np(void *, acl_flagset_t *);
int acl_set_flagset_np(void *, acl_flagset_t);
int acl_get_flag_np(acl_flagset_t, acl_flag_t);
int acl_add_flag_np(acl_flagset_t, acl_flag_t);
int acl_delete_flag_np(acl_flagset_t, acl_flag_t);
int acl_clear_flags_np(acl_flagset_t);
int acl_delete_def_file(const char *);
acl_t acl_get_fd(int);
acl_t acl_get_fd_np(int, acl_type_t);
int acl_set_fd(int, acl_t);
int acl_set_fd_np(int, acl_t, acl_type_t);
acl_t acl_get_file(const char *,acl_type_t);
acl_t acl_get_link_np(const char *,acl_type_t);
int acl_set_file(const char *,acl_type_t,acl_t);
int acl_set_link_np(const char *,acl_type_t,acl_t);
#ifdef __cplusplus
}
#endif
