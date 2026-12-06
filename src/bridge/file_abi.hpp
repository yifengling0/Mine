// SPDX-License-Identifier: MIT
#pragma once
#include <cstdint>
#include <string>

struct mine_stat64;
struct mine_statfs;
struct mine_statvfs;
struct mine_file_time;
struct statx;
struct timespec;

namespace mine {
bool device_name(uint32_t major, uint32_t minor, int32_t &name);
int convert_file_stat(const struct statx &, mine_stat64 *);
using FileStatx = int (*)(int, const char *, int, unsigned, struct statx *);
int convert_file_statfs(int fd, mine_statfs *out, FileStatx statx);
bool convert_file_times(const mine_file_time *source, timespec *destination);
int native_statvfs(const char *path, int fd, mine_statvfs *out);
int native_set_file_immutable(const char *path, bool enabled, bool nofollow, FileStatx statx);
std::string mount_field(const std::string &encoded);
int native_open_flags(int darwin_flags);
int native_open_lock(int descriptor, int darwin_flags);
int darwin_open_flags(int native_flags);
long guest_sysconf(int name);
}
