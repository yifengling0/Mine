/* SPDX-License-Identifier: MIT */
#include <errno.h>
#include <grp.h>
#include <mine/passwd_abi.h>
#include <pwd.h>
#include <stdlib.h>
#include <unistd.h>

extern int mine_host_arm64_getpasswd_r(uid_t, const char *, struct passwd *, char *, size_t, int *);
extern int mine_host_arm64_getgroup_r(gid_t, const char *, struct group *, char *, size_t, struct group **);
extern int mine_host_arm64_gethostname(char *, size_t);
_Static_assert(sizeof(struct passwd) == sizeof(struct mine_passwd), "Darwin passwd transport");
_Static_assert(sizeof(struct group) == 32, "Darwin group transport");

int gethostname(char *name, size_t size) { return mine_host_arm64_gethostname(name, size); }

int getpwuid_r(uid_t uid, struct passwd *entry, char *buffer, size_t size, struct passwd **result) {
    if (!result) return EINVAL;
    *result = NULL;
    int found = 0;
    int error = mine_host_arm64_getpasswd_r(uid, NULL, entry, buffer, size, &found);
    if (!error && found) *result = entry;
    return error;
}
int getpwnam_r(const char *name, struct passwd *entry, char *buffer, size_t size, struct passwd **result) {
    if (!result) return EINVAL;
    *result = NULL;
    if (!name) return EINVAL;
    int found = 0;
    int error = mine_host_arm64_getpasswd_r(0, name, entry, buffer, size, &found);
    if (!error && found) *result = entry;
    return error;
}
int getgrgid_r(gid_t gid, struct group *entry, char *buffer, size_t size, struct group **result) {
    return mine_host_arm64_getgroup_r(gid, NULL, entry, buffer, size, result);
}
int getgrnam_r(const char *name, struct group *entry, char *buffer, size_t size, struct group **result) {
    if (!name) { if (result) *result = NULL; return EINVAL; }
    return mine_host_arm64_getgroup_r(0, name, entry, buffer, size, result);
}

// Ordinary NSS lookups borrow storage in the calling guest thread. All native
// strings and group member pointers are written into this registered buffer.
static _Thread_local struct passwd passwdEntry;
static _Thread_local struct group groupEntry;
static _Thread_local char *passwdBuffer, *groupBuffer;
static _Thread_local size_t passwdCapacity, groupCapacity;

static int grow(char **buffer, size_t *capacity) {
    if (*capacity > SIZE_MAX / 2) { errno = ENOMEM; return -1; }
    size_t size = *capacity ? *capacity * 2 : 1024;
    char *replacement = realloc(*buffer, size);
    if (!replacement) { errno = ENOMEM; return -1; }
    *buffer = replacement;
    *capacity = size;
    return 0;
}
static struct passwd *password(uid_t uid, const char *name) {
    if (!passwdBuffer && grow(&passwdBuffer, &passwdCapacity)) return NULL;
    for (;;) {
        int found = 0;
        int error = mine_host_arm64_getpasswd_r(uid, name, &passwdEntry, passwdBuffer, passwdCapacity, &found);
        if (error != ERANGE) {
            if (error) errno = error;
            return !error && found ? &passwdEntry : NULL;
        }
        if (grow(&passwdBuffer, &passwdCapacity)) return NULL;
    }
}
static struct group *group(gid_t gid, const char *name) {
    if (!groupBuffer && grow(&groupBuffer, &groupCapacity)) return NULL;
    for (;;) {
        struct group *found = NULL;
        int error = mine_host_arm64_getgroup_r(gid, name, &groupEntry, groupBuffer, groupCapacity, &found);
        if (error != ERANGE) {
            if (error) errno = error;
            return !error ? found : NULL;
        }
        if (grow(&groupBuffer, &groupCapacity)) return NULL;
    }
}
struct passwd *getpwuid(uid_t uid) { return password(uid, NULL); }
struct passwd *getpwnam(const char *name) {
    if (!name) { errno = EINVAL; return NULL; }
    return password(0, name);
}
struct group *getgrgid(gid_t gid) { return group(gid, NULL); }
struct group *getgrnam(const char *name) {
    if (!name) { errno = EINVAL; return NULL; }
    return group(0, name);
}

extern struct passwd *mine_host_arm64_getpwent(void);
extern void mine_host_arm64_setpwent(void);
extern void mine_host_arm64_endpwent(void);
static _Thread_local struct passwd *enumeratedPassword;

struct passwd *getpwent(void) {
    struct passwd *next = mine_host_arm64_getpwent();
    free(enumeratedPassword);
    enumeratedPassword = next;
    return next;
}

void setpwent(void) { mine_host_arm64_setpwent(); }

void endpwent(void) {
    mine_host_arm64_endpwent();
    free(enumeratedPassword);
    enumeratedPassword = NULL;
}
