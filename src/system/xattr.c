/* SPDX-License-Identifier: MIT */
#include <errno.h>
#include <sys/xattr.h>

#if defined(__arm64__)
#define mine_host_xattr mine_host_arm64_xattr
#endif
enum { XattrGet, XattrSet, XattrRemove, XattrList };
extern long mine_host_xattr(int, const char *, int, const char *, void *, size_t, uint32_t, int);

ssize_t getxattr(const char *path, const char *name, void *data, size_t size, uint32_t position, int options) {
    return mine_host_xattr(XattrGet, path, -1, name, data, size, position, options);
}
ssize_t fgetxattr(int fd, const char *name, void *data, size_t size, uint32_t position, int options) {
    if (fd < 0) { errno = EBADF; return -1; }
    return mine_host_xattr(XattrGet, NULL, fd, name, data, size, position, options);
}
int setxattr(const char *path, const char *name, const void *data, size_t size, uint32_t position, int options) {
    return (int)mine_host_xattr(XattrSet, path, -1, name, (void *)data, size, position, options);
}
int fsetxattr(int fd, const char *name, const void *data, size_t size, uint32_t position, int options) {
    if (fd < 0) { errno = EBADF; return -1; }
    return (int)mine_host_xattr(XattrSet, NULL, fd, name, (void *)data, size, position, options);
}
int removexattr(const char *path, const char *name, int options) {
    return (int)mine_host_xattr(XattrRemove, path, -1, name, NULL, 0, 0, options);
}
int fremovexattr(int fd, const char *name, int options) {
    if (fd < 0) { errno = EBADF; return -1; }
    return (int)mine_host_xattr(XattrRemove, NULL, fd, name, NULL, 0, 0, options);
}
ssize_t listxattr(const char *path, char *data, size_t size, int options) {
    return mine_host_xattr(XattrList, path, -1, NULL, data, size, 0, options);
}
ssize_t flistxattr(int fd, char *data, size_t size, int options) {
    if (fd < 0) { errno = EBADF; return -1; }
    return mine_host_xattr(XattrList, NULL, fd, NULL, data, size, 0, options);
}
