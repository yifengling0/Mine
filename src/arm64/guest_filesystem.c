/* SPDX-License-Identifier: MIT */
#include <sys/mount.h>
#include <sys/clonefile.h>
#include <sys/file.h>
#include <sys/stat.h>
#include <sys/statvfs.h>
#include <sys/time.h>
#include <sys/xattr.h>
#include <copyfile.h>
#include <errno.h>
#include <fcntl.h>
#include <limits.h>
#include <sys/ioctl.h>
#include <stdarg.h>

extern long mine_host_arm64_pathconf(const char *, int);
long pathconf(const char *path, int name) { return mine_host_arm64_pathconf(path, name); }

extern int mine_host_arm64_terminal_size(int, struct winsize *);
extern int mine_dispatch_ioctl(int, unsigned long, void *);
int ioctl(int fd, unsigned long request, ...) {
    if (request != TIOCGWINSZ && request != TIOCSWINSZ && request != FIONBIO && request != FIONREAD) {
        errno = ENOTTY;
        return -1;
    }
    va_list args;
    va_start(args, request);
    if (request == TIOCSWINSZ) {
        const struct winsize *value = va_arg(args, const struct winsize *);
        va_end(args);
        return mine_dispatch_ioctl(fd, request, (void *)value);
    }
    if (request != TIOCGWINSZ) {
        int *value = va_arg(args, int *);
        va_end(args);
        return mine_dispatch_ioctl(fd, request, value);
    }
    struct winsize *size = va_arg(args, struct winsize *);
    va_end(args);
    return mine_host_arm64_terminal_size(fd, size);
}
#include <mine/file_abi.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <unistd.h>

extern int mine_host_arm64_access(const char *, int);
extern int mine_host_arm64_faccessat(int, const char *, int, int);
extern int mine_host_arm64_unlinkat(int, const char *, int);
extern int mine_host_arm64_chdir(const char *);
extern int mine_host_arm64_pthread_chdir_np(const char *);
extern int mine_host_arm64_pthread_fchdir_np(int);
extern int mine_host_arm64_fchdir(int);
extern int mine_host_arm64_chown(const char *, uid_t, gid_t);
extern int mine_host_arm64_fchownat(int, const char *, uid_t, gid_t, int);
extern int mine_host_arm64_mkdirat(int, const char *, unsigned);
extern int mine_host_arm64_renameatx(int, const char *, int, const char *, unsigned);
extern int mine_host_arm64_chmodat(int, const char *, unsigned, int);
extern int mine_host_arm64_fchown(int, uid_t, gid_t);
extern int mine_host_arm64_linkat(int, const char *, int, const char *, int);
extern int mine_host_arm64_symlinkat(const char *, int, const char *);
extern ssize_t mine_host_arm64_readlinkat(int, const char *, char *, size_t);
extern int mine_host_arm64_statvfs(const char *, int, struct statvfs *);
extern int mine_host_arm64_statfs(const char *, struct statfs *);
extern int mine_host_arm64_fstatfs(int, struct statfs *);
extern int mine_host_arm64_flock(int, int);
extern int mine_host_arm64_utimensat(int, const char *, const struct timespec *, int);
extern char *mine_host_arm64_getcwd(char *, size_t);
extern char *mine_host_arm64_realpath(const char *, char *);
extern int mine_host_arm64_temporary(char *, int);
extern int mine_host_arm64_fcopyfile(int, int, copyfile_flags_t, off_t *);
extern int mine_host_arm64_copyfile(const char *, const char *, copyfile_flags_t, off_t *);
extern int mine_host_arm64_truncate(const char *, off_t);
extern int mine_host_arm64_mkfifoat(int, const char *, mode_t);
extern int mine_host_arm64_clonefile(int, const char *, int, const char *, uint32_t);
extern int mine_host_arm64_file_upload_snapshot(int, int, int, const uint64_t *, uint64_t);
extern int mine_host_arm64_file_is_alias(const char *);
extern int mine_host_arm64_file_set_birth_time(const char *,const struct mine_file_time *,unsigned);
extern int mine_host_arm64_file_set_immutable(const char *,unsigned,unsigned);
extern int mine_host_arm64_file_reference_create(const char *,struct mine_file_reference *);
extern long mine_host_arm64_file_reference_path(const struct mine_file_reference *,char *,uint64_t);
extern long mine_host_arm64_read_attribute(const char *, const char *, void *, size_t, unsigned);
extern int mine_host_arm64_write_attribute(const char *, const char *, const void *, size_t, unsigned);
extern int mine_host_arm64_remove_attribute(const char *, const char *, unsigned);

_Static_assert(sizeof(struct statfs) == sizeof(struct mine_statfs), "Darwin statfs");
_Static_assert(sizeof(struct statvfs) == sizeof(struct mine_statvfs), "Darwin statvfs");

int access(const char *path, int how) { return mine_host_arm64_access(path, how); }
int faccessat(int fd, const char *path, int mode, int flags) {
    return mine_host_arm64_faccessat(fd, path, mode, flags);
}
int unlinkat(int fd, const char *path, int flags) { return mine_host_arm64_unlinkat(fd, path, flags); }
int unlink(const char *path) { return unlinkat(AT_FDCWD, path, 0); }
int rmdir(const char *path) { return unlinkat(AT_FDCWD, path, AT_REMOVEDIR); }
// POSIX remove() unlinks a file, or a directory when the path is one. Try the
// file case first so the errno a caller sees describes the attempted operation.
int remove(const char *path) {
    if (!path) { errno = EFAULT; return -1; }
    if (!unlinkat(AT_FDCWD, path, 0)) return 0;
    if (errno != EPERM && errno != EISDIR) return -1;
    return unlinkat(AT_FDCWD, path, AT_REMOVEDIR);
}
int chdir(const char *path) { return mine_host_arm64_chdir(path); }
int pthread_chdir_np(const char *path) { return mine_host_arm64_pthread_chdir_np(path); }
int pthread_fchdir_np(int fd) { return mine_host_arm64_pthread_fchdir_np(fd); }
int fchdir(int fd) { return mine_host_arm64_fchdir(fd); }
int chown(const char *path, uid_t uid, gid_t gid) { return mine_host_arm64_chown(path, uid, gid); }
int fchownat(int fd, const char *path, uid_t uid, gid_t gid, int flags) {
    return mine_host_arm64_fchownat(fd, path, uid, gid, flags);
}
int lchown(const char *path, uid_t uid, gid_t gid) {
    return fchownat(AT_FDCWD, path, uid, gid, AT_SYMLINK_NOFOLLOW);
}
int mkdirat(int fd, const char *path, mode_t mode) { return mine_host_arm64_mkdirat(fd, path, mode); }
int mkdir(const char *path, mode_t mode) { return mkdirat(AT_FDCWD, path, mode); }
int renameatx_np(int from, const char *path, int to, const char *newPath, unsigned flags) {
    return mine_host_arm64_renameatx(from, path, to, newPath, flags);
}
int renameat(int from, const char *path, int to, const char *newPath) {
    return renameatx_np(from, path, to, newPath, 0);
}
int renamex_np(const char *from, const char *to, unsigned flags) {
    return renameatx_np(AT_FDCWD, from, AT_FDCWD, to, flags);
}
int rename(const char *from, const char *to) { return renamex_np(from, to, 0); }
int fchmodat(int fd, const char *path, mode_t mode, int flags) {
    return mine_host_arm64_chmodat(fd, path, mode, flags);
}
int chmod(const char *path, mode_t mode) { return fchmodat(AT_FDCWD, path, mode, 0); }
int lchmod(const char *path, mode_t mode) { return fchmodat(AT_FDCWD, path, mode, AT_SYMLINK_NOFOLLOW); }
int fchmod(int fd, mode_t mode) { return fchmodat(fd, NULL, mode, 0); }
int fchown(int fd, uid_t uid, gid_t gid) { return mine_host_arm64_fchown(fd, uid, gid); }
int linkat(int from, const char *source, int to, const char *dest, int flags) {
    return mine_host_arm64_linkat(from, source, to, dest, flags);
}
int link(const char *from, const char *to) {
    return linkat(AT_FDCWD, from, AT_FDCWD, to, 0);
}
int symlinkat(const char *target, int fd, const char *path) {
    return mine_host_arm64_symlinkat(target, fd, path);
}
int symlink(const char *target, const char *path) {
    return symlinkat(target, AT_FDCWD, path);
}
ssize_t readlinkat(int fd, const char *path, char *output, size_t capacity) {
    return mine_host_arm64_readlinkat(fd, path, output, capacity);
}
int statvfs(const char *path, struct statvfs *out) { return mine_host_arm64_statvfs(path, -1, out); }
int fstatvfs(int fd, struct statvfs *out) { return mine_host_arm64_statvfs(NULL, fd, out); }
int statfs(const char *path, struct statfs *out) { return mine_host_arm64_statfs(path, out); }
int fstatfs(int fd, struct statfs *out) { return mine_host_arm64_fstatfs(fd, out); }
int flock(int fd, int operation) { return mine_host_arm64_flock(fd, operation); }
int truncate(const char *path, off_t length) { return mine_host_arm64_truncate(path, length); }
int mkfifoat(int fd, const char *path, mode_t mode) { return mine_host_arm64_mkfifoat(fd, path, mode); }
int mkfifo(const char *path, mode_t mode) { return mkfifoat(AT_FDCWD, path, mode); }
int utimensat(int fd, const char *path, const struct timespec times[2], int flags) {
    return mine_host_arm64_utimensat(fd, path, times, flags);
}
int futimens(int fd, const struct timespec times[2]) { return utimensat(fd, NULL, times, 0); }
char *getcwd(char *out, size_t capacity) {
    if (out) return mine_host_arm64_getcwd(out, capacity);
    // Allocate the result in the translated address space.
    size_t bytes = capacity ? capacity : PATH_MAX;
    char *buffer = malloc(bytes);
    if (!buffer) return NULL;
    if (mine_host_arm64_getcwd(buffer, bytes)) return buffer;
    int error = errno;
    free(buffer);
    errno = error;
    return NULL;
}
char *realpath(const char *path, char *out) {
    if (out) return mine_host_arm64_realpath(path, out);
    char buffer[PATH_MAX];
    return mine_host_arm64_realpath(path, buffer) ? strdup(buffer) : NULL;
}
char *mkdtemp(char *path) { return mine_host_arm64_temporary(path, 1) == 0 ? path : NULL; }
int mkstemp(char *path) { return mine_host_arm64_temporary(path, 0); }
struct _copyfile_state {
    int source, destination;
    off_t copied;
    char *source_name, *destination_name;
    const void *context;
};
copyfile_state_t copyfile_state_alloc(void) {
    copyfile_state_t state = calloc(1, sizeof(*state));
    if (state) state->source = state->destination = -1;
    return state;
}
int copyfile_state_free(copyfile_state_t state) {
    if (state) {
        free(state->source_name);
        free(state->destination_name);
    }
    free(state);
    return 0;
}
int copyfile_state_get(copyfile_state_t state, uint32_t flag, void *value) {
    if (state && value) switch (flag) {
        case COPYFILE_STATE_SRC_FD: *(int *)value = state->source; return 0;
        case COPYFILE_STATE_DST_FD: *(int *)value = state->destination; return 0;
        case COPYFILE_STATE_COPIED: *(off_t *)value = state->copied; return 0;
        case COPYFILE_STATE_SRC_FILENAME: *(const char **)value = state->source_name; return 0;
        case COPYFILE_STATE_DST_FILENAME: *(const char **)value = state->destination_name; return 0;
        case COPYFILE_STATE_STATUS_CTX: *(const void **)value = state->context; return 0;
        case COPYFILE_STATE_STATUS_CB: *(copyfile_callback_t *)value = NULL; return 0;
    }
    errno = EINVAL;
    return -1;
}
int copyfile_state_set(copyfile_state_t state, uint32_t flag, const void *value) {
    if (!state) { errno = EINVAL; return -1; }
    switch (flag) {
    case COPYFILE_STATE_SRC_FD:
    case COPYFILE_STATE_DST_FD:
        if (!value) { errno = EINVAL; return -1; }
        if (flag == COPYFILE_STATE_SRC_FD) state->source = *(const int *)value;
        else state->destination = *(const int *)value;
        return 0;
    case COPYFILE_STATE_SRC_FILENAME:
    case COPYFILE_STATE_DST_FILENAME: {
        char **slot = flag == COPYFILE_STATE_SRC_FILENAME ? &state->source_name : &state->destination_name;
        char *name = value ? strdup(value) : NULL;
        if (value && !name) return -1;
        free(*slot);
        *slot = name;
        return 0;
    }
    case COPYFILE_STATE_STATUS_CTX:
        state->context = value;
        return 0;
    case COPYFILE_STATE_STATUS_CB:
        if (!value) return 0;
        errno = ENOTSUP;
        return -1;
    default:
        errno = EINVAL;
        return -1;
    }
}
int fcopyfile(int from, int to, copyfile_state_t state, copyfile_flags_t flags) {
    if (state) {
        state->source = from;
        state->destination = to;
        state->copied = 0;
    }
    return mine_host_arm64_fcopyfile(from, to, flags, state ? &state->copied : NULL);
}
int copyfile(const char *from, const char *to, copyfile_state_t state, copyfile_flags_t flags) {
    if (!from || (!to && !(flags & COPYFILE_CHECK))) { errno = EINVAL; return -1; }
    if (state) {
        char *source = strdup(from);
        if (!source) return -1;
        char *destination = to ? strdup(to) : NULL;
        if (to && !destination) { free(source); return -1; }
        free(state->source_name);
        free(state->destination_name);
        state->source_name = source;
        state->destination_name = destination;
        state->copied = 0;
        from = source;
        to = destination;
    }
    return mine_host_arm64_copyfile(from, to, flags, state ? &state->copied : NULL);
}
int clonefile(const char *from, const char *to, uint32_t flags) {
    return clonefileat(AT_FDCWD, from, AT_FDCWD, to, flags);
}
int clonefileat(int fromfd, const char *from, int tofd, const char *to, uint32_t flags) {
    if (!from) { errno = EINVAL; return -1; }
    return mine_host_arm64_clonefile(fromfd, from, tofd, to, flags);
}
int fclonefileat(int source, int tofd, const char *to, uint32_t flags) {
    return mine_host_arm64_clonefile(source, NULL, tofd, to, flags);
}
int mine_file_upload_snapshot(int source, int destination, int staging, const uint64_t *cancel, uint64_t generation) {
    return mine_host_arm64_file_upload_snapshot(source, destination, staging, cancel, generation);
}
int mine_file_is_alias(const char *path) { return mine_host_arm64_file_is_alias(path); }
int mine_file_set_birth_time(const char *path,const struct mine_file_time *time,unsigned nofollow) {
    return mine_host_arm64_file_set_birth_time(path,time,nofollow);
}
int mine_file_set_immutable(const char *path,unsigned enabled,unsigned nofollow) {
    return mine_host_arm64_file_set_immutable(path,enabled,nofollow);
}
_Static_assert(sizeof(struct mine_file_reference)==32 && offsetof(struct mine_file_reference,volume)==8,
               "File reference boundary ABI");
int mine_file_reference_create(const char *path,struct mine_file_reference *out) {
    return mine_host_arm64_file_reference_create(path,out);
}
long mine_file_reference_path(const struct mine_file_reference *reference,char *out,uint64_t capacity) {
    return mine_host_arm64_file_reference_path(reference,out,capacity);
}
long mine_file_read_attribute(const char *path, const char *name, void *out, uint64_t length, unsigned nofollow) {
    return mine_host_arm64_read_attribute(path, name, out, length, nofollow);
}
int mine_file_write_attribute(const char *path, const char *name, const void *data, uint64_t length,
                              unsigned nofollow) {
    return mine_host_arm64_write_attribute(path, name, data, length, nofollow);
}
int mine_file_remove_attribute(const char *path, const char *name, unsigned nofollow) {
    return mine_host_arm64_remove_attribute(path, name, nofollow);
}
