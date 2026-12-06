// SPDX-License-Identifier: MIT
#pragma once
#include <cstddef>
#include <cstdint>
#include <sys/types.h>
struct mine_stat64;
struct mine_dirent64;
struct mine_statfs;
struct mine_statvfs;
struct mine_file_time;
struct mine_file_reference;
struct attrlist;

namespace mine {
// Translate the Darwin open() flag bits to Linux, or return -1 for invalid bits.
int native_open_flags(int darwin_flags);
int guest_stat_at(int fd, const char *path, mine_stat64 *output, int flags);
int guest_fcntl(int fd, int command, uintptr_t argument);
int guest_getattrlist(int, const char *, const attrlist *, void *, size_t, uint64_t);
int guest_getattrlistbulk(int, const attrlist *, void *, size_t, uint64_t);
ssize_t guest_fsgetpath(char *, size_t, const void *, uint64_t);
long guest_fpathconf(int, int);
long guest_sysconf(int name);
void *guest_open_directory(const char *, int, int &descriptor);
const mine_dirent64 *guest_read_directory(void *);
int guest_close_directory(void *);
long guest_directory_position(void *, int, long);
ssize_t guest_readlink(const char *, char *, size_t);
int guest_access(const char *, int);
int guest_unlinkat(int, const char *, int);
int guest_chdir(const char *);
int guest_pthread_chdir(const char *);
int guest_pthread_fchdir(int);
int guest_chown(const char *, uint32_t, uint32_t);
int guest_mkdirat(int, const char *, unsigned);
int guest_renameatx(int, const char *, int, const char *, unsigned);
int guest_chmodat(int, const char *, unsigned, int);
int guest_link(const char *, const char *);
int guest_symlink(const char *, const char *);
int guest_statvfs(const char *, int, mine_statvfs *);
int guest_statfs(const char *, mine_statfs *);
int guest_fstatfs(int, mine_statfs *);
int guest_flock(int, int);
int guest_utimensat(int, const char *, const mine_file_time *, int);
char *guest_getcwd(char *, size_t);
char *guest_realpath(const char *, char *);
char *guest_mkdtemp(char *);
int guest_mkstemp(char *);
int guest_fcopyfile(int, int, unsigned, int64_t *);
int guest_copyfile(const char *, const char *, unsigned, int64_t *);
int guest_truncate(const char *, int64_t);
int guest_mkfifoat(int, const char *, unsigned);
int guest_file_upload_snapshot(int, int, int, const uint64_t *, uint64_t);
int guest_clonefile(int, const char *, int, const char *, unsigned);
long guest_xattr(int, const char *, int, const char *, void *, size_t, uint32_t, int);
int guest_file_is_alias(const char *);
int guest_file_set_birth_time(const char *, const mine_file_time *, unsigned);
int guest_file_set_immutable(const char *, unsigned, unsigned);
int guest_file_reference_create(const char *, mine_file_reference *);
long guest_file_reference_path(const mine_file_reference *, char *, uint64_t);
long guest_read_attribute(const char *, const char *, void *, size_t, unsigned);
int guest_write_attribute(const char *, const char *, const void *, size_t, unsigned);
int guest_remove_attribute(const char *, const char *, unsigned);
}
