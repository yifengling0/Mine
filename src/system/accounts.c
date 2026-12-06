/* SPDX-License-Identifier: MIT */
#include <errno.h>
#include <grp.h>
#include <mine/passwd_abi.h>
#include <pwd.h>
#include <stddef.h>
_Static_assert(sizeof(struct passwd) == 72 && sizeof(struct mine_passwd) == 72,
               "Darwin passwd layout");
_Static_assert(offsetof(struct passwd, pw_change) == 24 && offsetof(struct passwd, pw_dir) == 48 &&
                   offsetof(struct passwd, pw_expire) == 64,
               "Darwin passwd fields");
extern int mine_host_getpasswd_r(uid_t, const char *, struct passwd *, char *, size_t, int *);
extern struct passwd *mine_host_getpasswd(uid_t, const char *);
extern int mine_host_getgroup_r(gid_t, const char *, struct group *, char *, size_t, struct group **);
extern struct group *mine_host_getgroup(gid_t, const char *);
extern struct passwd *mine_host_getpwent(void);
extern void mine_host_setpwent(void);
extern void mine_host_endpwent(void);

int getpwuid_r(uid_t uid, struct passwd *entry, char *buffer, size_t size, struct passwd **result) {
    if (!result)
        return EINVAL;
    *result = NULL;
    int found = 0;
    int error = mine_host_getpasswd_r(uid, NULL, entry, buffer, size, &found);
    if (!error && found)
        *result = entry;
    return error;
}
int getpwnam_r(const char *name, struct passwd *entry, char *buffer, size_t size,
               struct passwd **result) {
    if (!result)
        return EINVAL;
    *result = NULL;
    if (!name)
        return EINVAL;
    int found = 0;
    int error = mine_host_getpasswd_r(0, name, entry, buffer, size, &found);
    if (!error && found)
        *result = entry;
    return error;
}
struct passwd *getpwuid(uid_t uid) {
    return mine_host_getpasswd(uid, NULL);
}
struct passwd *getpwnam(const char *name) {
    if (!name) {
        errno = EINVAL;
        return NULL;
    }
    return mine_host_getpasswd(0, name);
}
struct group *getgrgid(gid_t groupID) { return mine_host_getgroup(groupID, NULL); }
struct group *getgrnam(const char *name) {
    if (!name) { errno = EINVAL; return NULL; }
    return mine_host_getgroup(0, name);
}
int getgrgid_r(gid_t groupID, struct group *entry, char *buffer, size_t size, struct group **result) {
    return mine_host_getgroup_r(groupID, NULL, entry, buffer, size, result);
}
int getgrnam_r(const char *name, struct group *entry, char *buffer, size_t size, struct group **result) {
    if (!name) { if (result) *result = NULL; return EINVAL; }
    return mine_host_getgroup_r(0, name, entry, buffer, size, result);
}
struct passwd *getpwent(void) { return mine_host_getpwent(); }
void setpwent(void) { mine_host_setpwent(); }
void endpwent(void) { mine_host_endpwent(); }
