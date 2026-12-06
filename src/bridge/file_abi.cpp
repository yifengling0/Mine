// SPDX-License-Identifier: MIT
#include "file_abi.hpp"
#include "darwin_errno.hpp"
#include "../../sdk/include/mine/file_abi.h"
#include <cerrno>
#include <cstdio>
#include <cstring>
#include <fcntl.h>
#include <fstream>
#include <linux/fs.h>
#include <linux/stat.h>
#include <mutex>
#include <sstream>
#include <sys/file.h>
#include <sys/ioctl.h>
#include <sys/stat.h>
#include <sys/statfs.h>
#include <sys/statvfs.h>
#include <unordered_map>
#include <unistd.h>

namespace mine {
int native_statvfs(const char *path, int fd, mine_statvfs *out) {
    if (!out) { errno = EFAULT; return -1; }
    struct statvfs value {};
    if (path ? ::statvfs(path, &value) : ::fstatvfs(fd, &value)) return -1;
    for (auto count : {value.f_blocks, value.f_bfree, value.f_bavail, value.f_files, value.f_ffree, value.f_favail}) {
        if (count > UINT32_MAX) { errno = EOVERFLOW; return -1; }
    }
    *out = {value.f_bsize, value.f_frsize, uint32_t(value.f_blocks), uint32_t(value.f_bfree),
            uint32_t(value.f_bavail), uint32_t(value.f_files), uint32_t(value.f_ffree), uint32_t(value.f_favail),
            value.f_fsid, value.f_flag & (ST_RDONLY | ST_NOSUID), value.f_namemax};
    return 0;
}

bool convert_file_times(const mine_file_time *source, timespec *destination) {
    if (!source) return true;
    for (int index = 0; index < 2; ++index) {
        auto nanos = source[index].nanoseconds;
        if (nanos < -2 || nanos >= 1000000000) return false;
        destination[index] = {source[index].seconds, nanos == -1 ? UTIME_NOW : nanos == -2 ? UTIME_OMIT : nanos};
    }
    return true;
}

int native_set_file_immutable(const char *path, bool enabled, bool nofollow, FileStatx statx) {
    struct statx status{};
    if (statx(AT_FDCWD, path, nofollow ? AT_SYMLINK_NOFOLLOW : 0, STATX_BASIC_STATS, &status)) return -1;
    if ((status.stx_attributes_mask & STATX_ATTR_IMMUTABLE) &&
        bool(status.stx_attributes & STATX_ATTR_IMMUTABLE) == enabled) return 0;
    int fd = ::open(path, O_RDONLY | O_NONBLOCK | O_CLOEXEC | (nofollow ? O_NOFOLLOW : 0));
    if (fd < 0) return -1;
    unsigned long flags = 0;
    int result = ::ioctl(fd, FS_IOC_GETFLAGS, &flags);
    if (!result && bool(flags & FS_IMMUTABLE_FL) != enabled) {
        flags = enabled ? flags | FS_IMMUTABLE_FL : flags & ~FS_IMMUTABLE_FL;
        result = ::ioctl(fd, FS_IOC_SETFLAGS, &flags);
    }
    const int saved = errno;
    ::close(fd);
    errno = saved;
    return result;
}

namespace {
constexpr int guest_bits[] = {4,     8,     0x40,    0x80,     0x100,    0x200,
                              0x400, 0x800, 0x20000, 0x100000, 0x400000, 0x1000000};
constexpr int native_bits[] = {O_NONBLOCK, O_APPEND, O_ASYNC,  O_SYNC,      O_NOFOLLOW, O_CREAT,
                               O_TRUNC,    O_EXCL,   O_NOCTTY, O_DIRECTORY, O_DSYNC,    O_CLOEXEC};
}
bool device_name(uint32_t major, uint32_t minor, int32_t &name) {
    // Linux NVMe commonly uses major 259; Darwin has only eight major bits.
    // Device identities are Mine-owned names, stable and unique in this process.
    if (!major && !minor) {
        name = 0;
        return true;
    }
    static std::mutex mutex;
    static std::unordered_map<uint64_t, int32_t> names;
    try {
        std::lock_guard lock(mutex);
        uint64_t key = (uint64_t(major) << 32) | minor;
        auto found = names.find(key);
        if (found != names.end()) {
            name = found->second;
            return true;
        }
        if (names.size() >= INT32_MAX) {
            guest_errno = darwin_errno(EOVERFLOW);
            return false;
        }
        name = static_cast<int32_t>(names.size() + 1);
        names.emplace(key, name);
        return true;
    } catch (const std::bad_alloc &) {
        guest_errno = darwin_errno(ENOMEM);
        return false;
    }
}
int native_open_flags(int flags) {
    // Event-only descriptors carry file identity and metadata, not data I/O.
    if(flags & 0x8000) {
        constexpr int allowed=0x8000|0x1000000|0x100000|0x200000;
        if(flags & ~allowed)return -1;
        return O_PATH|((flags & 0x1000000)?O_CLOEXEC:0)|((flags & 0x100000)?O_DIRECTORY:0)
                     |((flags & 0x200000)?O_NOFOLLOW:0);
    }
    int allowed = 3 | 0x10 | 0x20, native = flags & 3;
    for (size_t i = 0; i < sizeof(guest_bits) / sizeof(*guest_bits); ++i) {
        allowed |= guest_bits[i];
        if (flags & guest_bits[i])
            native |= native_bits[i];
    }
    if ((flags & ~allowed) || (flags & 3) == 3 || (flags & 0x30) == 0x30)
        return -1;
    return native;
}

int native_open_lock(int descriptor, int flags) {
    if (descriptor < 0 || !(flags & 0x30)) return descriptor;
    int operation = flags & 0x20 ? LOCK_EX : LOCK_SH;
    if (flags & 4) operation |= LOCK_NB;
    if (::flock(descriptor, operation) == 0) return descriptor;
    const int error = errno;
    ::close(descriptor);
    errno = error;
    return -1;
}

int darwin_open_flags(int flags) {
    int guest = flags & O_ACCMODE;
    if (flags & O_PATH) guest |= 0x8000;
    for (size_t i = 0; i < sizeof(guest_bits) / sizeof(*guest_bits); ++i)
        if ((flags & native_bits[i]) == native_bits[i])
            guest |= guest_bits[i];
    return guest;
}

int convert_file_stat(const struct statx &value, mine_stat64 *out) {
    if (value.stx_nlink > UINT16_MAX || value.stx_size > INT64_MAX ||
        value.stx_blocks > INT64_MAX || value.stx_blksize > INT32_MAX) {
        guest_errno = darwin_errno(EOVERFLOW);
        return -1;
    }
    mine_stat64 converted{};
    if (!device_name(value.stx_dev_major, value.stx_dev_minor, converted.device) ||
        !device_name(value.stx_rdev_major, value.stx_rdev_minor, converted.rdevice))
        return -1;
    converted.inode = value.stx_ino;
    converted.mode = value.stx_mode;
    converted.links = value.stx_nlink;
    converted.uid = value.stx_uid;
    converted.gid = value.stx_gid;
    converted.access = {value.stx_atime.tv_sec, value.stx_atime.tv_nsec};
    converted.modification = {value.stx_mtime.tv_sec, value.stx_mtime.tv_nsec};
    converted.change = {value.stx_ctime.tv_sec, value.stx_ctime.tv_nsec};
    if (value.stx_mask & STATX_BTIME)
        converted.birth = {value.stx_btime.tv_sec, value.stx_btime.tv_nsec};
    converted.size = value.stx_size;
    converted.blocks = value.stx_blocks;
    converted.block_size = value.stx_blksize;
    if (value.stx_attributes & STATX_ATTR_NODUMP)
        converted.flags |= 1;
    if (value.stx_attributes & STATX_ATTR_IMMUTABLE)
        converted.flags |= 2;
    if (value.stx_attributes & STATX_ATTR_APPEND)
        converted.flags |= 4;
    *out = converted;
    return 0;
}

long guest_sysconf(int name) {
    int native;
    switch (name) {
    case 3:
        native = _SC_CLK_TCK;
        break;
    case 5:
        native = _SC_OPEN_MAX;
        break;
    case 29:
        native = _SC_PAGESIZE;
        break;
    case 57:
        native = _SC_NPROCESSORS_CONF;
        break;
    case 58:
        native = _SC_NPROCESSORS_ONLN;
        break;
    default:
        guest_errno = darwin_errno(EINVAL);
        return -1;
    }
    errno = 0;
    const long value = ::sysconf(native);
    if (value == -1 && errno)
        guest_errno = darwin_errno(errno);
    return value;
}
static int file_statfs_error(int error) {
    guest_errno = darwin_errno(error);
    return -1;
}

// Linux mountinfo octal-escapes spaces, tabs, newlines and backslashes.
std::string mount_field(const std::string &encoded) {
    std::string result;
    for (size_t i = 0; i < encoded.size(); ++i) {
        if (encoded[i] == '\\' && i + 3 < encoded.size() &&
            encoded.find_first_not_of("01234567", i+1) >= i+4) {
            result.push_back(char((encoded[i+1]-'0')*64 + (encoded[i+2]-'0')*8 + encoded[i+3]-'0'));
            i += 3;
        } else result.push_back(encoded[i]);
    }
    return result;
}
int convert_file_statfs(int fd, mine_statfs *out, FileStatx statx) {
    static_assert(sizeof(mine_statfs) == 2168 && offsetof(mine_statfs, f_flags) == 64);
    if (!out) return file_statfs_error(EFAULT);
    struct statfs native{};
    if (::fstatfs(fd, &native)) return file_statfs_error(errno);
    mine_statfs result{};
    result.f_bsize = native.f_frsize ? native.f_frsize : native.f_bsize;
    result.f_iosize = native.f_bsize;
    result.f_blocks = native.f_blocks;
    result.f_bfree = native.f_bfree;
    result.f_bavail = native.f_bavail;
    result.f_files = native.f_files;
    result.f_ffree = native.f_ffree;
    std::memcpy(&result.f_fsid, &native.f_fsid, sizeof(result.f_fsid));
    result.f_type = uint32_t(native.f_type);
    auto flags = native.f_flags;
    result.f_flags = ((flags & ST_RDONLY) ? 1 : 0) | ((flags & ST_SYNCHRONOUS) ? 2 : 0) |
                     ((flags & ST_NOEXEC) ? 4 : 0) | ((flags & ST_NOSUID) ? 8 : 0) |
                     ((flags & ST_NODEV) ? 16 : 0) | ((flags & ST_NOATIME) ? 0x10000000 : 0);
    struct statx st{};
    if (statx(fd, "", AT_EMPTY_PATH, STATX_MNT_ID, &st) == 0 && (st.stx_mask & STATX_MNT_ID)) {
        std::ifstream mounts("/proc/self/mountinfo");
        std::string line;
        while (std::getline(mounts, line)) {
            std::istringstream fields(line);
            uint64_t id;
            if (!(fields >> id) || id != st.stx_mnt_id) continue;
            std::string parent, dev, root, mount, options, type, source;
            fields >> parent >> dev >> root >> mount;
            while (fields >> options && options != "-") {}
            if (!(fields >> type >> source)) break;
            std::snprintf(result.f_fstypename, sizeof(result.f_fstypename), "%s", type.c_str());
            std::snprintf(result.f_mntonname, sizeof(result.f_mntonname), "%s", mount_field(mount).c_str());
            std::snprintf(result.f_mntfromname, sizeof(result.f_mntfromname), "%s", mount_field(source).c_str());
            if (source.starts_with("/dev/") || type == "tmpfs" || type == "overlay" || type == "ramfs")
                result.f_flags |= 0x1000;
            break;
        }
    }
    *out = result;
    return 0;
}
} // namespace mine
