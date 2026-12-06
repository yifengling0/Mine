// SPDX-License-Identifier: MIT
#pragma once
#include "darwin_errno.hpp"
#include "namespace_path.hpp"
#include "../../sdk/include/copyfile.h"
#include "../../sdk/include/mine/file_abi.h"
#include <array>
#include <cerrno>
#include <climits>
#include <cstdint>
#include <cstring>
#include <string>
#include <mutex>
#include <string_view>
#include <vector>
#include <sys/xattr.h>

namespace mine {
inline constexpr char mine_birth_native_attribute[] = "user.org.mine.birth-time.v1";
inline constexpr char mine_birth_logical_attribute[] = "org.mine.birth-time.v1";
inline constexpr std::array<char, 8> mine_birth_magic{'M','I','N','E','B','T','0','1'};
struct StoredBirth {
    std::array<char, 8> magic;
    mine_file_time value;
    uint64_t reserved;
};
static_assert(sizeof(StoredBirth) == 32);

inline bool valid_birth(const StoredBirth &record) {
    return record.magic == mine_birth_magic && !record.reserved &&
           record.value.nanoseconds >= 0 && record.value.nanoseconds < 1000000000;
}

inline int attribute_error(int error) {
    guest_errno = darwin_errno(error);
    return -1;
}
inline int native_file_is_alias(const char *path) {
    unsigned char finderInfo[32];
    const auto size = ::lgetxattr(path, "user.com.apple.FinderInfo", finderInfo, sizeof(finderInfo));
    if (size < 0) {
        if (errno == ENODATA || errno == ENOTSUP) return 0;
        return attribute_error(errno);
    }
    return size == sizeof(finderInfo) && (finderInfo[8] & 0x80) ? 1 : 0;
}
inline bool attribute_name(const char *name,std::string &native) {
    if(!name||!*name){attribute_error(EINVAL);return false;}
    if(!std::strcmp(name,mine_birth_logical_attribute)){guest_errno=93;return false;}
    native="user.";native+=name;
    return true;
}
inline long native_file_read_attribute(const char *path,const char *attribute,void *bytes,uint64_t capacity,unsigned nofollow) {
    if(nofollow>1||capacity>SSIZE_MAX||(!bytes&&capacity))return attribute_error(EINVAL);
    std::string native;
    if(!attribute_name(attribute,native))return -1;
    auto result=nofollow?::lgetxattr(path,native.c_str(),bytes,capacity)
                        : ::getxattr(path,native.c_str(),bytes,capacity);
    // Darwin distinguishes a missing attribute from a stream with no data.
    if(result<0&&errno==ENODATA){guest_errno=93;return -1;}
    return result < 0 ? attribute_error(errno) : result;
}
inline int native_file_write_attribute(const char *path,const char *attribute,const void *bytes,uint64_t size,unsigned nofollow) {
    if(nofollow>1||size>SSIZE_MAX||(!bytes&&size))return attribute_error(EINVAL);
    std::string native;
    if(!attribute_name(attribute,native))return -1;
    const int result = nofollow ? ::lsetxattr(path,native.c_str(),bytes,size,0)
                                : ::setxattr(path,native.c_str(),bytes,size,0);
    return result < 0 ? attribute_error(errno) : result;
}
inline int native_file_remove_attribute(const char *path,const char *attribute,unsigned nofollow) {
    if(nofollow>1)return attribute_error(EINVAL);
    std::string native;
    if(!attribute_name(attribute,native))return -1;
    int result=nofollow?::lremovexattr(path,native.c_str())
                       : ::removexattr(path,native.c_str());
    if(result<0&&errno==ENODATA){guest_errno=93;return -1;}
    return result < 0 ? attribute_error(errno) : result;
}
inline constexpr int xattr_nofollow = 0x01, xattr_create = 0x02, xattr_replace = 0x04;
inline constexpr int xattr_nodefault = 0x10, xattr_showcompression = 0x20;
inline constexpr std::string_view resource_fork = "com.apple.ResourceFork";

inline bool guest_attribute(std::string_view name) {
    return name.starts_with("user.") && name.size() > 5 && name.size() <= 132 &&
           name != mine_birth_native_attribute;
}

inline int copyfile_check_metadata(const char *source, unsigned flags, const namespace_paths::Root &root) {
    if (!source) return attribute_error(EINVAL);
    if (flags & ~(COPYFILE_ALL | COPYFILE_CHECK | COPYFILE_NOFOLLOW | COPYFILE_EXCL))
        return attribute_error(ENOTSUP);
    const bool follow = !(flags & COPYFILE_NOFOLLOW_SRC);
    NamespacePath path(source, AT_FDCWD, follow, root);
    if (path.error()) return attribute_error(path.error());
    struct stat info{};
    if ((follow ? ::stat(path.get(), &info) : ::lstat(path.get(), &info)) < 0)
        return attribute_error(errno);
    if (!(flags & (COPYFILE_XATTR | COPYFILE_ACL))) return 0;

    try {
        std::vector<char> names(65536);
        ssize_t count = follow ? ::listxattr(path.get(), names.data(), names.size())
                               : ::llistxattr(path.get(), names.data(), names.size());
        if (count < 0) return errno == ENOTSUP ? 0 : attribute_error(errno);
        int result = 0;
        for (const char *entry = names.data(), *end = entry + count; entry < end;) {
            std::string_view name(entry);
            entry += name.size() + 1;
            if ((flags & COPYFILE_XATTR) && guest_attribute(name)) result |= COPYFILE_XATTR;
            if ((flags & COPYFILE_ACL) && name == "system.posix_acl_access") result |= COPYFILE_ACL;
        }
        return result;
    } catch (const std::bad_alloc &) {
        return attribute_error(ENOMEM);
    }
}

inline int xattr_error(int error) {
    if (error != ENODATA) return attribute_error(error);
    guest_errno = 93; // Darwin ENOATTR.
    return -1;
}

struct XattrTarget {
    int fd;
    bool nofollow;
    NamespacePath path;

    XattrTarget(const char *value, int descriptor, int options, const namespace_paths::Root &root)
        : fd(descriptor), nofollow(options & xattr_nofollow), path(value, AT_FDCWD, !nofollow, root) {}

    ssize_t get(const char *name, void *data, size_t size) const {
        if (fd != -1) return ::fgetxattr(fd, name, data, size);
        return nofollow ? ::lgetxattr(path.get(), name, data, size) : ::getxattr(path.get(), name, data, size);
    }
    int set(const char *name, const void *data, size_t size, int flags) const {
        if (fd != -1) return ::fsetxattr(fd, name, data, size, flags);
        return nofollow ? ::lsetxattr(path.get(), name, data, size, flags) : ::setxattr(path.get(), name, data, size, flags);
    }
    int remove(const char *name) const {
        if (fd != -1) return ::fremovexattr(fd, name);
        return nofollow ? ::lremovexattr(path.get(), name) : ::removexattr(path.get(), name);
    }
    ssize_t list(char *data, size_t size) const {
        if (fd != -1) return ::flistxattr(fd, data, size);
        return nofollow ? ::llistxattr(path.get(), data, size) : ::listxattr(path.get(), data, size);
    }
};

enum class XattrOp : int { Get, Set, Remove, List };
inline long native_guest_xattr(int operation, const char *path, int fd, const char *key, void *data, size_t size,
                uint32_t position, int options, const namespace_paths::Root &root) {
    const auto op = static_cast<XattrOp>(operation);
    const int allowed = xattr_nodefault | (fd == -1 ? xattr_nofollow : 0) |
                        (op == XattrOp::Set ? xattr_create | xattr_replace : 0) |
                        (op == XattrOp::Get || op == XattrOp::List ? xattr_showcompression : 0);
    if (options & ~allowed || (options & (xattr_create | xattr_replace)) == (xattr_create | xattr_replace))
        return attribute_error(EINVAL);
    if (!path && fd < 0) return attribute_error(fd == -1 ? EFAULT : EBADF);
    if (size > SSIZE_MAX || (op == XattrOp::Set && !data && size)) return attribute_error(EINVAL);
    try {
        XattrTarget target(path, fd, options, root);
        if (target.path.error()) return attribute_error(target.path.error());
        if (op == XattrOp::List) {
            // Linux also exposes security/system/trusted attributes. Guest
            // metadata shares the same user. namespace as Foundation.
            std::vector<char> names(65536);
            const ssize_t count = target.list(names.data(), names.size());
            if (count < 0) return attribute_error(errno);
            constexpr std::string_view prefix = "user.";
            size_t written = 0;
            for (const char *entry = names.data(), *end = entry + count; entry < end;) {
                std::string_view name(entry);
                entry += name.size() + 1;
                if (!guest_attribute(name)) continue;
                name.remove_prefix(prefix.size());
                std::memmove(names.data() + written, name.data(), name.size() + 1);
                written += name.size() + 1;
            }
            if (data && size) {
                if (written > size) return attribute_error(ERANGE);
                std::memcpy(data, names.data(), written);
            }
            return written;
        }

        if (!key) return attribute_error(EFAULT);
        if (std::strlen(key) > 127) return attribute_error(ENAMETOOLONG);
        std::string name;
        if (!attribute_name(key, name)) return -1;
        const bool resource = key == resource_fork;
        if (position && !resource) return attribute_error(EINVAL);
        // Serialize updates to the fork value, including whole-value writes
        // and removal, with positioned read/modify/write operations.
        static std::mutex resource_fork_lock;
        std::unique_lock resource_guard(resource_fork_lock, std::defer_lock);
        if (resource && op != XattrOp::Get) resource_guard.lock();
        if (op == XattrOp::Remove) {
            int status = target.remove(name.c_str());
            return status < 0 ? xattr_error(errno) : status;
        }
        if (op == XattrOp::Get && (!resource || (!position && !data))) {
            auto count = target.get(name.c_str(), data, data ? size : 0);
            return count < 0 ? xattr_error(errno) : count;
        }
        int native = options & xattr_create ? XATTR_CREATE : options & xattr_replace ? XATTR_REPLACE : 0;
        if (op == XattrOp::Set && !position) {
            int status = target.set(name.c_str(), data, size, native);
            return status < 0 ? xattr_error(errno) : status;
        }

        // A nonzero resource-fork position addresses a byte range within the
        // value. A kernel xattr replacement remains atomic for other readers.
        std::vector<char> bytes(65536);
        ssize_t count = target.get(name.c_str(), bytes.data(), bytes.size());
        if (count < 0) {
            if (op != XattrOp::Set || errno != ENODATA || native == XATTR_REPLACE)
                return xattr_error(errno);
            count = 0;
        }
        if (op == XattrOp::Get) {
            size_t available = position < count ? size_t(count) - position : 0;
            if (!data) return available;
            available = std::min(available, size);
            if (available) std::memcpy(data, bytes.data() + position, available);
            return available;
        }
        if (position > bytes.size() || size > bytes.size() - position) return attribute_error(E2BIG);
        if (size) std::memcpy(bytes.data() + position, data, size);
        const int status = target.set(name.c_str(), bytes.data(), std::max<size_t>(count, position + size), native);
        return status < 0 ? xattr_error(errno) : status;
    } catch (const std::bad_alloc &) {
        return attribute_error(ENOMEM);
    }
}
} // namespace mine
