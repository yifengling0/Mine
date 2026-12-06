/* SPDX-License-Identifier: MIT */
#include <copyfile.h>
#include <sys/clonefile.h>
#include <dirent.h>
#include <errno.h>
#include <fcntl.h>
#include <limits.h>
#include <mine/file_abi.h>
#include <stdarg.h>
#include <stdlib.h>
#include <string.h>
#include <sys/stat.h>
#include <sys/file.h>
#include <sys/statvfs.h>
#include <sys/mount.h>
#include <sys/xattr.h>
#include <sys/time.h>
#include <sys/uio.h>
#include <poll.h>
#include <unistd.h>
_Static_assert(sizeof(struct stat) == sizeof(struct mine_stat64), "Darwin stat64");
_Static_assert(offsetof(struct stat, st_size) == 96 &&
                   offsetof(struct stat, st_birthtimespec) == 80,
               "Darwin stat fields");
_Static_assert(sizeof(struct statvfs) == sizeof(struct mine_statvfs), "Darwin statvfs");
_Static_assert(sizeof(struct dirent) == sizeof(struct mine_dirent64) && sizeof(DIR) == 136,
               "Darwin directory ABI");
extern int mine_host_openat(int, const char *, int, unsigned);
extern int mine_host_file_flock(int, int);
_Static_assert(sizeof(struct flock)==24 && offsetof(struct flock,l_pid)==16 && offsetof(struct flock,l_type)==20,"Darwin record-lock ABI");
int flock(int fd,int operation){return mine_host_file_flock(fd,operation);}
extern int mine_host_statat(int, const char *, struct stat *, int);
extern int mine_host_statvfs(const char *, int, struct statvfs *);
extern DIR *mine_host_opendir(const char *, int);
extern struct dirent *mine_host_readdir(DIR *);
extern int mine_host_closedir(DIR *);
extern long mine_host_directory_position(DIR *, int, long);
extern int mine_host_isatty(int);
extern off_t mine_host_lseek(int, off_t, int);
extern ssize_t mine_host_pread(int, void *, size_t, off_t);
extern ssize_t mine_host_pwrite(int, const void *, size_t, off_t);
extern int mine_host_access(const char *, int);
extern int mine_host_unlinkat(int, const char *, int);
extern int mine_host_chdir(const char *);
extern int mine_host_pthread_chdir_np(const char *);
extern int mine_host_pthread_fchdir_np(int);

int pthread_chdir_np(const char *path) { return mine_host_pthread_chdir_np(path); }
int pthread_fchdir_np(int fd) { return mine_host_pthread_fchdir_np(fd); }
extern int mine_host_chown(const char *, uid_t, gid_t);
extern int mine_host_fchown(int, uid_t, gid_t);
extern char *mine_host_getcwd(char *, size_t);
extern char *mine_host_realpath(const char *, char *);
extern ssize_t mine_host_readlink(const char *, char *, size_t);
extern int mine_host_symlink(const char *, const char *);
extern int mine_host_link(const char *, const char *);
extern int mine_host_renameatx(int, const char *, int, const char *, unsigned);
extern int mine_host_truncate(const char *, int, off_t);
extern int mine_host_mkdirat(int, const char *, unsigned);
extern int mine_host_fchmodat(int, const char *, unsigned, int);
extern int mine_host_file_is_alias(const char *);
int mine_file_is_alias(const char *path) { return mine_host_file_is_alias(path); }
extern int mine_host_file_set_birth_time(const char *,const struct mine_file_time *,unsigned);
extern int mine_host_file_set_immutable(const char *,unsigned,unsigned);
int mine_file_set_birth_time(const char *path,const struct mine_file_time *time,unsigned nofollow) {
    return mine_host_file_set_birth_time(path,time,nofollow);
}
int mine_file_set_immutable(const char *path,unsigned enabled,unsigned nofollow) {
    return mine_host_file_set_immutable(path,enabled,nofollow);
}
_Static_assert(sizeof(struct mine_file_reference)==32 && offsetof(struct mine_file_reference,volume)==8,
               "File reference boundary ABI");
extern int mine_host_file_reference_create(const char *,struct mine_file_reference *);
extern long mine_host_file_reference_path(const struct mine_file_reference *,char *,uint64_t);
int mine_file_reference_create(const char *path,struct mine_file_reference *out) {
    return mine_host_file_reference_create(path,out);
}
long mine_file_reference_path(const struct mine_file_reference *reference,char *out,uint64_t capacity) {
    return mine_host_file_reference_path(reference,out,capacity);
}
extern long mine_host_file_read_attribute(const char *,const char *,void *,uint64_t,unsigned);
extern int mine_host_file_write_attribute(const char *,const char *,const void *,uint64_t,unsigned);
extern int mine_host_file_remove_attribute(const char *,const char *,unsigned);
long mine_file_read_attribute(const char *path,const char *name,void *bytes,uint64_t capacity,unsigned nofollow) {
    return mine_host_file_read_attribute(path,name,bytes,capacity,nofollow);
}
int mine_file_write_attribute(const char *path,const char *name,const void *bytes,uint64_t size,unsigned nofollow) {
    return mine_host_file_write_attribute(path,name,bytes,size,nofollow);
}
int mine_file_remove_attribute(const char *path,const char *name,unsigned nofollow) {
    return mine_host_file_remove_attribute(path,name,nofollow);
}

extern unsigned mine_host_umask(unsigned);
extern int mine_host_utimensat(int, const char *, const struct timespec *, int);
extern long mine_host_pathconf(const char *, int);
extern char *mine_host_mkdtemp(char *);
extern int mine_host_mkstemp(char *);
extern int mine_host_dup(int, int);
extern int mine_host_pipe(int *);
extern int mine_host_fsync(int);
extern copyfile_state_t mine_host_copyfile_state_alloc(void);
extern int mine_host_copyfile_state_free(copyfile_state_t);
extern int mine_host_copyfile_state_get(copyfile_state_t, unsigned, void *);
extern int mine_host_copyfile_state_set(copyfile_state_t, unsigned, const void *);
extern int mine_host_fcopyfile(int, int, copyfile_state_t, unsigned);
extern int mine_host_copyfile(const char *, const char *, copyfile_state_t, unsigned);
extern int mine_host_clonefile(int, const char *, int, const char *, unsigned);
extern int mine_host_file_upload_snapshot(int, int, int, const uint64_t *, uint64_t);
int open(const char *path, int flags, ...) {
    va_list args;
    va_start(args, flags);
    unsigned mode = flags & O_CREAT ? va_arg(args, int) : 0;
    va_end(args);
    return mine_host_openat(AT_FDCWD, path, flags, mode);
}
int openat(int fd, const char *path, int flags, ...) {
    va_list args;
    va_start(args, flags);
    unsigned mode = flags & O_CREAT ? va_arg(args, int) : 0;
    va_end(args);
    return mine_host_openat(fd, path, flags, mode);
}
int creat(const char *path, mode_t mode) {
    return open(path, O_CREAT | O_TRUNC | O_WRONLY, mode);
}
int chown(const char *path, uid_t uid, gid_t gid) {
    return mine_host_chown(path, uid, gid);
}
int fchown(int fd,uid_t uid,gid_t gid){return mine_host_fchown(fd,uid,gid);}
int pipe(int descriptors[2]) { return mine_host_pipe(descriptors); }
int stat(const char *path, struct stat *out) {
    return mine_host_statat(AT_FDCWD, path, out, 0);
}
int lstat(const char *path, struct stat *out) {
    return mine_host_statat(AT_FDCWD, path, out, AT_SYMLINK_NOFOLLOW);
}
int fstat(int fd, struct stat *out) {
    return mine_host_statat(fd, NULL, out, 0);
}
int fstatat(int fd, const char *path, struct stat *out, int flags) {
    return mine_host_statat(fd, path, out, flags);
}
extern int mine_host_fstatfs(int, struct statfs *);
int fstatfs(int fd, struct statfs *out) { return mine_host_fstatfs(fd, out); }
int statvfs(const char *path, struct statvfs *out) {
    return mine_host_statvfs(path, -1, out);
}
int fstatvfs(int fd, struct statvfs *out) {
    return mine_host_statvfs(NULL, fd, out);
}
/* Adapted from Mine's MIT metal-framework-opendir2-private leaf: reuse the
 * existing cursor, entry conversion, seek cookies and Native errno bridge.
 * Linux supplies the merged namespace; no BSD union-stack cache is invented. */
DIR *__opendir2(const char *path, int flags) {
    if (flags & ~(DTF_HIDEW|DTF_NODUP|DTF_REWIND)) { errno=ENOTSUP;return NULL; }
    if (!path) { errno=EFAULT;return NULL; }
    DIR *directory=mine_host_opendir(path,-1);
    if(directory)directory->__dd_flags=flags;
    return directory;
}
DIR *opendir(const char *path) {
    return __opendir2(path,DTF_HIDEW|DTF_NODUP);
}
DIR *fdopendir(int fd) {
    DIR *directory=mine_host_opendir(NULL,fd);
    if(directory)directory->__dd_flags=DTF_HIDEW|DTF_NODUP;
    return directory;
}
struct dirent *readdir(DIR *directory) {
    struct dirent *entry;
    do{entry=mine_host_readdir(directory);}
    while(entry && (directory->__dd_flags&DTF_HIDEW) && entry->d_type==DT_WHT);
    return entry;
}
int readdir_r(DIR *directory, struct dirent *out, struct dirent **result) {
    int saved_error = errno;
    errno = 0;
    struct dirent *entry = readdir(directory);
    int error = errno;
    errno = saved_error;
    if (entry)
        memcpy(out, entry, sizeof(*out));
    *result = entry ? out : NULL;
    return error;
}
int closedir(DIR *directory) {
    return mine_host_closedir(directory);
}
void rewinddir(DIR *directory) {
    mine_host_directory_position(directory, 2, 0);
}
/* Keep older unsuffixed callers on the same INODE64 directory object. */
void mine_rewinddir_legacy(DIR *) __asm("_rewinddir");
void mine_rewinddir_legacy(DIR *directory) { rewinddir(directory); }
long telldir(DIR *directory) {
    return mine_host_directory_position(directory, 0, 0);
}
void seekdir(DIR *directory, long position) {
    mine_host_directory_position(directory, 1, position);
}
int dirfd(DIR *directory) {
    return directory->__dd_fd;
}
int isatty(int fd) {
    return mine_host_isatty(fd);
}
off_t lseek(int fd, off_t offset, int origin) {
    return mine_host_lseek(fd, offset, origin);
}
ssize_t pread(int fd, void *buffer, size_t count, off_t offset) {
    return mine_host_pread(fd, buffer, count, offset);
}
ssize_t pwrite(int fd, const void *buffer, size_t count, off_t offset) {
    return mine_host_pwrite(fd, buffer, count, offset);
}
int access(const char *path, int mode) {
    return mine_host_access(path, mode);
}
int unlink(const char *path) {
    return mine_host_unlinkat(AT_FDCWD, path, 0);
}
int rmdir(const char *path) {
    return mine_host_unlinkat(AT_FDCWD, path, AT_REMOVEDIR);
}
int unlinkat(int fd, const char *path, int flags) {
    return mine_host_unlinkat(fd, path, flags);
}
int chdir(const char *path) {
    return mine_host_chdir(path);
}
char *getcwd(char *buffer, size_t size) {
    return mine_host_getcwd(buffer, size);
}
char *realpath(const char *path, char *buffer) {
    return mine_host_realpath(path, buffer);
}
ssize_t readlink(const char *path, char *buffer, size_t size) {
    return mine_host_readlink(path, buffer, size);
}
int symlink(const char *target, const char *path) {
    return mine_host_symlink(target, path);
}
int link(const char *target, const char *path) {
    return mine_host_link(target, path);
}
int rename(const char *from, const char *to) {
    return mine_host_renameatx(AT_FDCWD, from, AT_FDCWD, to, 0);
}
int renameat(int fromfd, const char *from, int tofd, const char *to) {
    return mine_host_renameatx(fromfd, from, tofd, to, 0);
}
int renamex_np(const char *from, const char *to, unsigned flags) {
    return mine_host_renameatx(AT_FDCWD, from, AT_FDCWD, to, flags);
}
int renameatx_np(int fromfd, const char *from, int tofd, const char *to, unsigned flags) {
    return mine_host_renameatx(fromfd, from, tofd, to, flags);
}
int truncate(const char *path, off_t size) {
    return mine_host_truncate(path, -1, size);
}
int ftruncate(int fd, off_t size) {
    return mine_host_truncate(NULL, fd, size);
}
int mkdir(const char *path, mode_t mode) {
    return mine_host_mkdirat(AT_FDCWD, path, mode);
}
int mkdirat(int fd, const char *path, mode_t mode) {
    return mine_host_mkdirat(fd, path, mode);
}
int chmod(const char *path, mode_t mode) {
    return mine_host_fchmodat(AT_FDCWD, path, mode, 0);
}
int lchmod(const char *path, mode_t mode) {
    return mine_host_fchmodat(AT_FDCWD, path, mode, AT_SYMLINK_NOFOLLOW);
}
int fchmod(int fd, mode_t mode) {
    return mine_host_fchmodat(fd, NULL, mode, 0);
}
int fchmodat(int fd, const char *path, mode_t mode, int flags) {
    return mine_host_fchmodat(fd, path, mode, flags);
}
mode_t umask(mode_t mask) {
    return (mode_t)mine_host_umask(mask);
}
int utimensat(int fd, const char *path, const struct timespec times[2], int flags) {
    return mine_host_utimensat(fd, path, times, flags);
}
int futimens(int fd, const struct timespec times[2]) {
    return mine_host_utimensat(fd, NULL, times, 0);
}
long pathconf(const char *path, int name) {
    return mine_host_pathconf(path, name);
}
extern long mine_host_sysconf(int);
long sysconf(int name) {
    return mine_host_sysconf(name);
}
char *mkdtemp(char *path) {
    return mine_host_mkdtemp(path);
}
int mkstemp(char *path) {
    return mine_host_mkstemp(path);
}
int dup(int fd) {
    return mine_host_dup(fd, -1);
}
int dup2(int fd, int target) {
    return mine_host_dup(fd, target);
}
int fsync(int fd) {
    return mine_host_fsync(fd);
}
copyfile_state_t copyfile_state_alloc(void) {
    return mine_host_copyfile_state_alloc();
}
int copyfile_state_free(copyfile_state_t state) {
    return mine_host_copyfile_state_free(state);
}
int copyfile_state_get(copyfile_state_t state, uint32_t flag, void *out) {
    return mine_host_copyfile_state_get(state, flag, out);
}
int copyfile_state_set(copyfile_state_t state, uint32_t flag, const void *value) {
    return mine_host_copyfile_state_set(state, flag, value);
}
int fcopyfile(int from, int to, copyfile_state_t state, copyfile_flags_t flags) {
    return mine_host_fcopyfile(from, to, state, flags);
}
int copyfile(const char *from, const char *to, copyfile_state_t state, copyfile_flags_t flags) {
    return mine_host_copyfile(from, to, state, flags);
}
int clonefile(const char *from, const char *to, uint32_t flags) {
    return clonefileat(AT_FDCWD, from, AT_FDCWD, to, flags);
}
int clonefileat(int fromfd, const char *from, int tofd, const char *to, uint32_t flags) {
    if (!from) { errno = EINVAL; return -1; }
    return mine_host_clonefile(fromfd, from, tofd, to, flags);
}
int fclonefileat(int source, int tofd, const char *to, uint32_t flags) {
    return mine_host_clonefile(source, NULL, tofd, to, flags);
}
int mine_file_upload_snapshot(int source, int destination, int staging, const uint64_t *cancel, uint64_t generation) {
    return mine_host_file_upload_snapshot(source, destination, staging, cancel, generation);
}

extern int mine_host_poll(struct pollfd *, nfds_t, int);
int poll(struct pollfd *fds, nfds_t count, int timeout) {
    pthread_testcancel();
    int result = mine_host_poll(fds, count, timeout);
    pthread_testcancel();
    return result;
}
extern int mine_host_faccessat(int, const char *, int, int);
extern int mine_host_fchdir(int);
extern int mine_host_fchownat(int, const char *, uid_t, gid_t, int);
extern int mine_host_linkat(int, const char *, int, const char *, int);
extern int mine_host_symlinkat(const char *, int, const char *);
extern ssize_t mine_host_readlinkat(int, const char *, char *, size_t);
extern int mine_host_mkfifoat(int, const char *, mode_t);
int faccessat(int fd, const char *path, int mode, int flags) {
    return mine_host_faccessat(fd, path, mode, flags);
}
int fchdir(int fd) { return mine_host_fchdir(fd); }
int fchownat(int fd, const char *path, uid_t owner, gid_t group, int flags) {
    return mine_host_fchownat(fd, path, owner, group, flags);
}
int lchown(const char *path, uid_t owner, gid_t group) {
    return mine_host_fchownat(AT_FDCWD, path, owner, group, AT_SYMLINK_NOFOLLOW);
}
int linkat(int fd1, const char *name1, int fd2, const char *name2, int flags) {
    return mine_host_linkat(fd1, name1, fd2, name2, flags);
}
int symlinkat(const char *target, int fd, const char *path) {
    return mine_host_symlinkat(target, fd, path);
}
ssize_t readlinkat(int fd, const char *path, char *buffer, size_t size) {
    return mine_host_readlinkat(fd, path, buffer, size);
}
int mkfifoat(int fd, const char *path, mode_t mode) {
    return mine_host_mkfifoat(fd, path, mode);
}
int mkfifo(const char *path, mode_t mode) {
    return mine_host_mkfifoat(AT_FDCWD, path, mode);
}
struct mine_legacy_stat {
    dev_t st_dev;
    uint32_t st_ino;
    mode_t st_mode;
    nlink_t st_nlink;
    uid_t st_uid;
    gid_t st_gid;
    dev_t st_rdev;
    struct timespec st_atimespec, st_mtimespec, st_ctimespec;
    off_t st_size;
    blkcnt_t st_blocks;
    blksize_t st_blksize;
    uint32_t st_flags, st_gen;
    int32_t st_lspare;
    int64_t st_qspare[2];
};
_Static_assert(sizeof(struct mine_legacy_stat) == 120, "Darwin legacy stat ABI");

static void fill_legacy_stat(struct mine_legacy_stat *out, const struct stat *in) {
    memset(out, 0, sizeof(*out));
    out->st_dev = in->st_dev;
    out->st_ino = (uint32_t)in->st_ino;
    out->st_mode = in->st_mode;
    out->st_nlink = in->st_nlink;
    out->st_uid = in->st_uid;
    out->st_gid = in->st_gid;
    out->st_rdev = in->st_rdev;
    out->st_atimespec = in->st_atimespec;
    out->st_mtimespec = in->st_mtimespec;
    out->st_ctimespec = in->st_ctimespec;
    out->st_size = in->st_size;
    out->st_blocks = in->st_blocks;
    out->st_blksize = in->st_blksize;
    out->st_flags = in->st_flags;
    out->st_gen = in->st_gen;
}
int mine_stat_legacy(const char *path, struct mine_legacy_stat *out) __asm("_stat");
int mine_stat_legacy(const char *path, struct mine_legacy_stat *out) {
    if (!out) { errno = EFAULT; return -1; }
    struct stat full;
    if (stat(path, &full)) return -1;
    fill_legacy_stat(out, &full);
    return 0;
}
int mine_fstat_legacy(int fd, struct mine_legacy_stat *out) __asm("_fstat");
int mine_fstat_legacy(int fd, struct mine_legacy_stat *out) {
    if (!out) { errno = EFAULT; return -1; }
    struct stat full;
    if (fstat(fd, &full)) return -1;
    fill_legacy_stat(out, &full);
    return 0;
}

struct mine_legacy_dirent {
    uint32_t d_ino;
    uint16_t d_reclen;
    uint8_t d_type;
    uint8_t d_namlen;
    char d_name[256];
};
_Static_assert(sizeof(struct mine_legacy_dirent) == 264, "Darwin legacy dirent ABI");

static void fill_legacy_dirent(struct mine_legacy_dirent *out, const struct dirent *in) {
    out->d_ino = (uint32_t)in->d_ino;
    out->d_type = in->d_type;
    size_t len = in->d_namlen < 255 ? in->d_namlen : 255;
    out->d_namlen = (uint8_t)len;
    memcpy(out->d_name, in->d_name, len);
    out->d_name[len] = 0;
    out->d_reclen = (uint16_t)((8 + len + 1 + 3) & ~(size_t)3);
}
DIR *mine_opendir_legacy(const char *path) __asm("_opendir");
DIR *mine_opendir_legacy(const char *path) { return opendir(path); }
struct mine_legacy_dirent *mine_readdir_legacy(DIR *dir) __asm("_readdir");
struct mine_legacy_dirent *mine_readdir_legacy(DIR *dir) {
    static _Thread_local struct mine_legacy_dirent legacy;
    struct dirent *entry = readdir(dir);
    if (!entry) return NULL;
    fill_legacy_dirent(&legacy, entry);
    return &legacy;
}
int mine_readdir_r_legacy(DIR *dir, struct mine_legacy_dirent *out, struct mine_legacy_dirent **res) __asm("_readdir_r");
int mine_readdir_r_legacy(DIR *dir, struct mine_legacy_dirent *out, struct mine_legacy_dirent **res) {
    struct dirent full, *found = NULL;
    int err = readdir_r(dir, &full, &found);
    if (!err && found && out) {
        fill_legacy_dirent(out, found);
        if (res) *res = out;
    } else if (res) {
        *res = NULL;
    }
    return err;
}
