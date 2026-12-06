/* SPDX-License-Identifier: MIT */
#include <errno.h>
#include <fcntl.h>
#include <string.h>
#include <sys/attr.h>
#include <sys/fsgetpath.h>
#include <sys/stat.h>
#include <sys/xattr.h>
#include <unistd.h>

#if defined(__arm64__)
#define mine_host_getattrlist mine_host_arm64_getattrlist
#define mine_host_getattrlistbulk mine_host_arm64_getattrlistbulk
#define mine_host_fsgetpath mine_host_arm64_fsgetpath
#define mine_host_fpathconf mine_host_arm64_fpathconf
#endif
extern int mine_host_getattrlist(int, const char *, const struct attrlist *, void *, size_t, uint64_t);
extern int mine_host_getattrlistbulk(int, const struct attrlist *, void *, size_t, uint64_t);
extern ssize_t mine_host_fsgetpath(char *, size_t, const void *, uint64_t);
extern long mine_host_fpathconf(int, int);

int getattrlist(const char *path, void *attrs, void *buffer, size_t size, unsigned long options) {
    return mine_host_getattrlist(AT_FDCWD, path, attrs, buffer, size, options);
}
int getattrlistat(int directory, const char *path, void *attrs, void *buffer, size_t size,
                  unsigned long options) {
    return mine_host_getattrlist(directory, path, attrs, buffer, size, options);
}
int fgetattrlist(int fd, void *attrs, void *buffer, size_t size, unsigned long options) {
    return mine_host_getattrlist(fd, NULL, attrs, buffer, size, options);
}

static int setFileAttributes(int fd, const char *path, const struct attrlist *attrs,
                             const void *buffer, size_t size, unsigned long options) {
    const attrgroup_t supported = ATTR_CMN_MODTIME | ATTR_CMN_ACCTIME | ATTR_CMN_FNDRINFO |
                                  ATTR_CMN_OWNERID | ATTR_CMN_GRPID | ATTR_CMN_ACCESSMASK;
    if (!attrs || attrs->bitmapcount != ATTR_BIT_MAP_COUNT || (options & ~FSOPT_NOFOLLOW)) {
        errno = EINVAL;
        return -1;
    }
    attrgroup_t fields = attrs->commonattr;
    if ((fields & ~supported) || attrs->volattr || attrs->dirattr || attrs->fileattr || attrs->forkattr) {
        errno = ENOTSUP;
        return -1;
    }
    const unsigned char *input = buffer;
    struct timespec times[2] = {{0, UTIME_OMIT}, {0, UTIME_OMIT}};
    unsigned char finder[32];
    uint32_t owner = (uid_t)-1, group = (gid_t)-1, mode = 0;
#define READ_FIELD(bit, value) do {                        \
    if (fields & (bit)) {                                  \
        if (!input || size < sizeof(value)) {              \
            errno = EINVAL;                                \
            return -1;                                    \
        }                                                 \
        memcpy(&(value), input, sizeof(value));           \
        input += sizeof(value);                           \
        size -= sizeof(value);                            \
    }                                                     \
} while (0)
    READ_FIELD(ATTR_CMN_MODTIME, times[1]);
    READ_FIELD(ATTR_CMN_ACCTIME, times[0]);
    READ_FIELD(ATTR_CMN_FNDRINFO, finder);
    READ_FIELD(ATTR_CMN_OWNERID, owner);
    READ_FIELD(ATTR_CMN_GRPID, group);
    READ_FIELD(ATTR_CMN_ACCESSMASK, mode);
#undef READ_FIELD
    if (((fields & ATTR_CMN_MODTIME) && (unsigned long)times[1].tv_nsec >= 1000000000UL) ||
        ((fields & ATTR_CMN_ACCTIME) && (unsigned long)times[0].tv_nsec >= 1000000000UL)) {
        errno = EINVAL;
        return -1;
    }

    int flags = options & FSOPT_NOFOLLOW ? AT_SYMLINK_NOFOLLOW : 0;
    if (fields & (ATTR_CMN_OWNERID | ATTR_CMN_GRPID)) {
        if (path ? fchownat(AT_FDCWD, path, owner, group, flags) : fchown(fd, owner, group)) return -1;
    }
    if (fields & ATTR_CMN_ACCESSMASK) {
        mode_t permissions = mode & 07777;
        if (path ? fchmodat(AT_FDCWD, path, permissions, flags) : fchmod(fd, permissions)) return -1;
    }
    if (fields & ATTR_CMN_FNDRINFO) {
        if (path ? setxattr(path, XATTR_FINDERINFO_NAME, finder, sizeof(finder), 0, flags ? XATTR_NOFOLLOW : 0)
                 : fsetxattr(fd, XATTR_FINDERINFO_NAME, finder, sizeof(finder), 0, 0)) return -1;
    }
    if (fields & (ATTR_CMN_MODTIME | ATTR_CMN_ACCTIME)) {
        if (path ? utimensat(AT_FDCWD, path, times, flags) : futimens(fd, times)) return -1;
    }
    if (!fields) {
        struct stat info;
        return path ? fstatat(AT_FDCWD, path, &info, flags) : fstat(fd, &info);
    }
    return 0;
}

int setattrlist(const char *path, void *attrs, void *buffer, size_t size, unsigned long options) {
    if (!path) {
        errno = EFAULT;
        return -1;
    }
    return setFileAttributes(AT_FDCWD, path, attrs, buffer, size, options);
}

int fsetattrlist(int fd, void *attrs, void *buffer, size_t size, unsigned long options) {
    return setFileAttributes(fd, NULL, attrs, buffer, size, options);
}

int getattrlistbulk(int fd, void *attrs, void *buffer, size_t size, uint64_t options) {
    return mine_host_getattrlistbulk(fd, attrs, buffer, size, options);
}
ssize_t fsgetpath(char *buffer, size_t size, fsid_t *fs, uint64_t inode) {
    return mine_host_fsgetpath(buffer, size, fs, inode);
}
long fpathconf(int fd, int name) { return mine_host_fpathconf(fd, name); }
