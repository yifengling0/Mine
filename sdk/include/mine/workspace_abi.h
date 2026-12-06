/* SPDX-License-Identifier: MIT */
#pragma once
#include <stddef.h>
#ifdef __cplusplus
extern "C" {
#endif
enum {
    MINE_VOLUME_REMOVABLE = 1,
    MINE_VOLUME_WRITABLE = 2,
    MINE_VOLUME_UNMOUNTABLE = 4,
    MINE_VOLUME_MEDIA_REMOVABLE = 8,
    MINE_VOLUME_MEDIA_REMOVABLE_KNOWN = 16,
    MINE_VOLUME_EJECTABLE = 32,
    MINE_VOLUME_EJECTABLE_KNOWN = 64,
    MINE_VOLUME_HIDDEN = 128,
};
enum { MINE_WORKSPACE_SLEEP=1, MINE_WORKSPACE_WAKE=2, MINE_WORKSPACE_SHUTDOWN=4,
       MINE_WORKSPACE_VOLUMES_UNCHANGED=8, MINE_WORKSPACE_SESSION_ACTIVE=16,
       MINE_WORKSPACE_SESSION_INACTIVE=32 };
struct mine_workspace_info {
    char *name, *mime, *filesystem, *volume;
    unsigned flags;
};
struct mine_workspace_volume { char *path, *name; unsigned flags; };
/* Returned buffers and strings belong to the guest allocator. */
int mine_workspace_file(const char *path, struct mine_workspace_info *out);
int mine_workspace_icon(const char *value, int content_type, void **png, size_t *length);
int mine_workspace_open(const char *uri);
int mine_workspace_reveal(const char *const *uris, size_t count);
int mine_workspace_trash(const char *path);
int mine_workspace_trash_item(const char *path, char **result);
int mine_workspace_volumes(struct mine_workspace_volume **out, size_t *count);
int mine_workspace_eject(const char *path, int force);
void *mine_workspace_monitor_open(void);
unsigned mine_workspace_monitor_poll(void *monitor);
/* Removes one real GIO pre-unmount event. Caller owns both returned strings. */
int mine_workspace_monitor_take_unmount(void *monitor, char **path, char **name);
void mine_workspace_monitor_close(void *monitor);
/* The fd is readable when a compositor reports a real active space change. */
void *mine_workspace_spaces_open(void);
int mine_workspace_spaces_fd(void *monitor);
void mine_workspace_spaces_close(void *monitor);
#ifdef __cplusplus
}
#endif
