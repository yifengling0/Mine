/* SPDX-License-Identifier: MIT */
#include <mine/file_acl.h>
#include <errno.h>
#include <fcntl.h>
#include <stdio.h>
#include <stdlib.h>

#if defined(__arm64__)
#define mine_host_file_security_read mine_host_arm64_file_security_read
#define mine_host_file_security_write mine_host_arm64_file_security_write
#endif
extern int mine_host_file_security_read(const char *, struct mine_file_security *, void *, size_t, unsigned);
extern int mine_host_file_security_write(const char *, const struct mine_file_security *, const void *, unsigned);

static int result(int status) {
    if (status > 0) errno = status;
    return status ? -1 : 0;
}
static int fail(int error) { errno = error; return -1; }

int mine_file_security_read(const char *path, struct mine_file_security *security, void *acl, size_t capacity) {
    return result(mine_host_file_security_read(path, security, acl, capacity, 1));
}
int mine_file_security_write(const char *path, const struct mine_file_security *security, const void *acl) {
    return result(mine_host_file_security_write(path, security, acl, 1));
}

static acl_t read_acl(const char *path, acl_type_t type, unsigned nofollow) {
    if (type != ACL_TYPE_EXTENDED && type != ACL_TYPE_ACCESS) { fail(EINVAL); return NULL; }
    unsigned char *buffer = malloc(MINE_SEC_ACL_MAX);
    if (!buffer) return NULL;
    struct mine_file_security info;
    acl_t acl = NULL;
    if (!result(mine_host_file_security_read(path, &info, buffer, MINE_SEC_ACL_MAX, nofollow))) {
        if (info.fields & MINE_SEC_ACL) acl = mine_acl_from_bytes(buffer, info.acl_size);
        else fail(ENOTSUP);
    }
    int error = errno;
    free(buffer);
    errno = error;
    return acl;
}
static int write_acl(const char *path, acl_type_t type, acl_t acl, unsigned nofollow) {
    if (type != ACL_TYPE_EXTENDED && type != ACL_TYPE_ACCESS) return fail(EINVAL);
    const void *bytes = NULL;
    size_t size = 0;
    if (acl != (acl_t)1 && mine_acl_bytes(acl, &bytes, &size)) return -1;
    struct mine_file_security info = {.fields = MINE_SEC_ACL, .acl_size = (uint32_t)size};
    return result(mine_host_file_security_write(path, &info, bytes, nofollow));
}
acl_t acl_get_file(const char *path, acl_type_t type) { return read_acl(path, type, 0); }
acl_t acl_get_link_np(const char *path, acl_type_t type) { return read_acl(path, type, 1); }
int acl_set_file(const char *path, acl_type_t type, acl_t acl) { return write_acl(path, type, acl, 0); }
int acl_set_link_np(const char *path, acl_type_t type, acl_t acl) { return write_acl(path, type, acl, 1); }

acl_t acl_get_fd_np(int fd, acl_type_t type) {
    if (fcntl(fd, F_GETFD) < 0) return NULL;
    char path[64];
    snprintf(path, sizeof(path), "/proc/self/fd/%d", fd);
    return read_acl(path, type, 0);
}
acl_t acl_get_fd(int fd) { return acl_get_fd_np(fd, ACL_TYPE_EXTENDED); }
int acl_set_fd_np(int fd, acl_t acl, acl_type_t type) {
    if (fcntl(fd, F_GETFD) < 0) return -1;
    char path[64];
    snprintf(path, sizeof(path), "/proc/self/fd/%d", fd);
    return write_acl(path, type, acl, 0);
}
int acl_set_fd(int fd, acl_t acl) { return acl_set_fd_np(fd, acl, ACL_TYPE_EXTENDED); }
int acl_delete_def_file(const char *path) { (void)path; return fail(ENOTSUP); }
