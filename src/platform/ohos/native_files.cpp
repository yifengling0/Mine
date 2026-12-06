// SPDX-License-Identifier: MIT
#include "native_files.hpp"
#include "bridge/allocation.hpp"
#include "bridge/darwin_errno.hpp"
#include "bridge/directory_abi.hpp"
#include "bridge/file_abi.hpp"
#include "bridge/file_attribute_bridge.hpp"
#include "bridge/file_control.hpp"
#include "bridge/sockets.hpp"
#include "../../../sdk/include/mine/file_abi.h"
#include "../../../sdk/include/mine/file_security.h"
#include "../../../sdk/include/mine/acl_wire.h"
#include "../../../sdk/include/mine/workspace_abi.h"
#include "../../../sdk/include/sys/attr.h"
#include <cstdio>
#include <memory>
#include <linux/stat.h>
#include <sys/file.h>
#include <sys/syscall.h>
#include <sys/vfs.h>
#include <unordered_map>

namespace mine::ohos {
namespace {
const namespace_paths::Root *guestPaths = nullptr;
const fs::path *guestExecutable = nullptr;

std::string findBundleResource(const char *path) {
    auto resource = guestExecutable ? readonly_bundle_resource(path, *guestExecutable) : std::string{};
    errno = ENOENT;
    return resource;
}

int fail(int error = errno) {
    guest_errno = darwin_errno(error);
    return -1;
}
const namespace_paths::Root &fileSecurityRoot() { return *guestPaths; }
#include "bridge/file_security.inc"
int directoryFd(int fd) { return fd == -2 ? AT_FDCWD : fd; }

void guestBirthTime(int fd, const char *path, int flags, struct statx &status) {
    if (!S_ISREG(status.stx_mode) && !S_ISDIR(status.stx_mode)) return;
    StoredBirth record{};
    const int saved = errno;
    ssize_t size;
    if (!path) {
        char descriptor[64];
        std::snprintf(descriptor, sizeof(descriptor), "/proc/self/fd/%d", fd);
        size = ::getxattr(descriptor, mine_birth_native_attribute, &record, sizeof(record));
        if (size < 0 && (errno == ENOENT || errno == ENOTDIR || errno == EACCES))
            size = ::fgetxattr(fd, mine_birth_native_attribute, &record, sizeof(record));
    } else {
        char relative[PATH_MAX + 64];
        if (*path != '/' && fd != AT_FDCWD) {
            const int length = std::snprintf(relative, sizeof(relative), "/proc/self/fd/%d/%s", fd, path);
            if (length < 0 || size_t(length) >= sizeof(relative)) { errno = saved; return; }
            path = relative;
        }
        size = flags & AT_SYMLINK_NOFOLLOW ? ::lgetxattr(path, mine_birth_native_attribute, &record, sizeof(record)) :
            ::getxattr(path, mine_birth_native_attribute, &record, sizeof(record));
    }
    if (size == sizeof(record) && valid_birth(record)) {
        status.stx_btime.tv_sec = record.value.seconds;
        status.stx_btime.tv_nsec = uint32_t(record.value.nanoseconds);
        status.stx_mask |= STATX_BTIME;
    }
    errno = saved;
}

int setGuestBirthTime(const char *path, const mine_file_time *time, unsigned nofollow) try {
    if (!path || !time) return fail(EFAULT);
    const StoredBirth record{mine_birth_magic, *time, 0};
    if (nofollow > 1 || !valid_birth(record)) return fail(EINVAL);
    XattrTarget target(path, -1, nofollow ? xattr_nofollow : 0, *guestPaths);
    if (target.path.error()) return fail(target.path.error());
    StoredBirth previous{};
    if (target.get(mine_birth_native_attribute, &previous, sizeof(previous)) < 0 && errno != ENODATA && errno != ERANGE)
        return fail(errno);
    return target.set(mine_birth_native_attribute, &record, sizeof(record), 0) < 0 ? fail(errno) : 0;
} catch (const std::bad_alloc &) {
    return fail(ENOMEM);
}

int setGuestFileTimes(int fd, const char *path, const mine_file_time *times, int flags) try {
    timespec native[2];
    if ((flags & ~0x20) || !convert_file_times(times, native)) return fail(EINVAL);
    const auto *timestamps = times ? native : nullptr;
    if (!path) return ::futimens(fd, timestamps) < 0 ? fail(errno) : 0;
    fd = directoryFd(fd);
    NamespacePath target(path, fd, !flags, *guestPaths);
    if (target.error()) return fail(target.error());
    return ::utimensat(fd, target.get(), timestamps, flags ? AT_SYMLINK_NOFOLLOW : 0) < 0 ? fail(errno) : 0;
} catch (const std::bad_alloc &) {
    return fail(ENOMEM);
}

struct NativeFileControl {
    static long call(long number, long a, long b, long c, long d, long e, long f) {
        return syscall(number, a, b, c, d, e, f);
    }
    static int duplicate(int fd, int command, int minimum) { return socket_aware_fcntl_dup(fd, command, minimum); }
    static int checked(int result) { return result < 0 ? fail(errno) : result; }
    static int fail(int error = errno) { return mine::ohos::fail(error); }
    static int openFlags(int flags) {
        const int native = native_open_flags(flags);
        return native < 0 ? fail(EINVAL) : native;
    }
    static ssize_t readLink(const char *path, char *out, size_t size) { return readlink(path, out, size); }
    static int stat(int fd, const char *path, int flags, unsigned mask, struct statx *out) {
        return syscall(SYS_statx, fd, path, flags, mask, out);
    }
    static std::string logicalPath(const char *path) { return guestPaths->logical(path); }
    static int writePath(const std::string &path, uintptr_t out, size_t bytes) {
        std::memcpy(reinterpret_cast<void *>(out), path.c_str(), bytes);
        return 0;
    }
};

int setGuestImmutable(const char *path, unsigned enabled, unsigned nofollow) try {
    if (!path) return fail(EFAULT);
    if (enabled > 1 || nofollow > 1) return fail(EINVAL);
    NamespacePath target(path, AT_FDCWD, !nofollow, *guestPaths);
    if (target.error()) return fail(target.error());
    return NativeFileControl::checked(native_set_file_immutable(target.get(), enabled, nofollow, NativeFileControl::stat));
} catch (const std::bad_alloc &) {
    return fail(ENOMEM);
}

int statGuestVfs(const char *path, int fd, mine_statvfs *out) try {
    if (!out) return fail(EFAULT);
    NamespacePath name(path, AT_FDCWD, true, *guestPaths);
    if (name.error()) return fail(name.error());
    return NativeFileControl::checked(native_statvfs(path ? name.get() : nullptr, fd, out));
} catch (const std::bad_alloc &) {
    return fail(ENOMEM);
}

int openGuestFile(int fd, const char *path, int flags, unsigned mode) try {
    const int native = native_open_flags(flags);
    if (native < 0) return fail(EINVAL);
    if (!path) return fail(EFAULT);
    fd = directoryFd(fd);
    NamespacePath filename(path, fd, !(native & O_NOFOLLOW) && !((native & O_CREAT) && (native & O_EXCL)),
                           *guestPaths);
    if (filename.error()) return fail(filename.error());
    int result = openat(fd, filename.get(), native, mode);
    if (result < 0 && errno == ENOENT && (native & O_ACCMODE) == O_RDONLY &&
        !(native & (O_CREAT | O_TRUNC | O_APPEND))) {
        const auto resource = findBundleResource(filename.get());
        if (!resource.empty()) result = openat(fd, resource.c_str(), native, mode);
    }
    return NativeFileControl::checked(native_open_lock(result, flags));
} catch (const std::bad_alloc &) {
    return fail(ENOMEM);
}

int statGuestFile(int fd, const char *path, mine_stat64 *out, int flags) try {
    if (flags & ~0x20) return fail(EINVAL);
    if (!out) return fail(EFAULT);
    fd = directoryFd(fd);
    NamespacePath filename(path, fd, !(flags & 0x20), *guestPaths);
    if (filename.error()) return fail(filename.error());
    int nativeFlags = flags & 0x20 ? AT_SYMLINK_NOFOLLOW : 0;
    if (!path) nativeFlags |= AT_EMPTY_PATH;
    struct statx value {};
    const char *physical = path ? filename.get() : nullptr;
    std::string bundledResource;
    long result = syscall(SYS_statx, fd, physical ? physical : "", nativeFlags,
                          STATX_BASIC_STATS | STATX_BTIME, &value);
    if (result && path && errno == ENOENT) {
        bundledResource = findBundleResource(filename.get());
        if (!bundledResource.empty()) {
            physical = bundledResource.c_str();
            result = syscall(SYS_statx, fd, physical, nativeFlags, STATX_BASIC_STATS | STATX_BTIME, &value);
        }
    }
    if (result) return fail(errno);
    guestBirthTime(fd, physical, nativeFlags, value);
    return convert_file_stat(value, out);
} catch (const std::bad_alloc &) {
    return fail(ENOMEM);
}

ssize_t readGuestSymlink(const char *path, char *buffer, size_t capacity) try {
    if (!path) return fail(EFAULT);
    NamespacePath filename(path, AT_FDCWD, false, *guestPaths);
    if (filename.error()) return fail(filename.error());
    const auto result = readlink(filename.get(), buffer, capacity);
    return result < 0 ? fail(errno) : result;
} catch (const std::bad_alloc &) {
    return fail(ENOMEM);
}

int accessGuestFile(const char *path, int mode) try {
    if (!path) return fail(EFAULT);
    NamespacePath filename(path, AT_FDCWD, true, *guestPaths);
    if (filename.error()) return fail(filename.error());
    int result = access(filename.get(), mode);
    if (result && errno == ENOENT && !(mode & W_OK)) {
        const auto resource = findBundleResource(filename.get());
        if (!resource.empty()) result = access(resource.c_str(), mode);
    }
    return result ? fail(errno) : 0;
} catch (const std::bad_alloc &) {
    return fail(ENOMEM);
}

char *realGuestPath(const char *path, char *out) try {
    if (!path || !out) { fail(EINVAL); return nullptr; }
    NamespacePath name(path, AT_FDCWD, true, *guestPaths);
    if (name.error()) { fail(name.error()); return nullptr; }
    std::unique_ptr<char, decltype(&std::free)> physical(realpath(name.get(), nullptr), std::free);
    if (!physical) { fail(errno); return nullptr; }
    const auto logical = name.mapped() ? guestPaths->logical(physical.get()) : std::string(physical.get());
    if (logical.size() >= 1024) { fail(ENAMETOOLONG); return nullptr; }
    std::memcpy(out, logical.c_str(), logical.size() + 1);
    return out;
} catch (const std::bad_alloc &) {
    fail(ENOMEM);
    return nullptr;
}

char *guestWorkingDirectory(char *out, size_t capacity) try {
    if (!out || !capacity) { fail(EINVAL); return nullptr; }
    int error;
    const auto physical = namespace_paths::working_directory(error);
    if (error) { fail(error); return nullptr; }
    const auto logical = guestPaths->logical(physical);
    if (logical.size() >= capacity) { fail(ERANGE); return nullptr; }
    std::memcpy(out, logical.c_str(), logical.size() + 1);
    return out;
} catch (const std::bad_alloc &) {
    fail(ENOMEM);
    return nullptr;
}

int removeGuestFile(int fd, const char *path, int flags) try {
    if (flags & ~0x80) return fail(EINVAL);
    if (!path) return fail(EFAULT);
    fd = directoryFd(fd);
    NamespacePath filename(path, fd, false, *guestPaths);
    if (filename.error()) return fail(filename.error());
    return unlinkat(fd, filename.get(), flags ? AT_REMOVEDIR : 0) ? fail(errno) : 0;
} catch (const std::bad_alloc &) {
    return fail(ENOMEM);
}

int makeGuestDirectory(int fd, const char *path, unsigned mode) try {
    if (!path) return fail(EFAULT);
    fd = directoryFd(fd);
    NamespacePath filename(path, fd, false, *guestPaths);
    if (filename.error()) return fail(filename.error());
    return mkdirat(fd, filename.get(), mode) ? fail(errno) : 0;
} catch (const std::bad_alloc &) {
    return fail(ENOMEM);
}

int makeGuestSymlink(const char *target, int fd, const char *path) try {
    if (!target || !path) return fail(EFAULT);
    fd = directoryFd(fd);
    NamespacePath filename(path, fd, false, *guestPaths);
    if (filename.error()) return fail(filename.error());
    return NativeFileControl::checked(symlinkat(target, fd, filename.get()));
} catch (const std::bad_alloc &) {
    return fail(ENOMEM);
}

int makeGuestHardlink(int fromFd, const char *from, int toFd, const char *to, int flags) try {
    if (!from || !to) return fail(EFAULT);
    if (flags & ~0x40) return fail(EINVAL);
    fromFd = directoryFd(fromFd);
    toFd = directoryFd(toFd);
    const bool follow = (flags & 0x40) != 0;
    NamespacePath source(from, fromFd, follow, *guestPaths), destination(to, toFd, false, *guestPaths);
    if (source.error()) return fail(source.error());
    if (destination.error()) return fail(destination.error());
    return NativeFileControl::checked(linkat(fromFd, source.get(), toFd, destination.get(),
                                               follow ? AT_SYMLINK_FOLLOW : 0));
} catch (const std::bad_alloc &) {
    return fail(ENOMEM);
}

int changeGuestOwnerAt(int fd, const char *path, uid_t owner, gid_t group, int flags) try {
    if (!path) return fail(EFAULT);
    if (flags & ~0x20) return fail(EINVAL);
    fd = directoryFd(fd);
    const bool noFollow = (flags & 0x20) != 0;
    NamespacePath filename(path, fd, !noFollow, *guestPaths);
    if (filename.error()) return fail(filename.error());
    return NativeFileControl::checked(fchownat(fd, filename.get(), owner, group,
                                                noFollow ? AT_SYMLINK_NOFOLLOW : 0));
} catch (const std::bad_alloc &) {
    return fail(ENOMEM);
}

int changeGuestModeAt(int fd, const char *path, unsigned mode, int flags) try {
    if (flags & ~0x20) return fail(EINVAL);
    if (!path) return NativeFileControl::checked(fchmod(fd, mode));
    fd = directoryFd(fd);
    const bool noFollow = (flags & 0x20) != 0;
    NamespacePath filename(path, fd, !noFollow, *guestPaths);
    if (filename.error()) return fail(filename.error());
    return NativeFileControl::checked(fchmodat(fd, filename.get(), mode, noFollow ? AT_SYMLINK_NOFOLLOW : 0));
} catch (const std::bad_alloc &) {
    return fail(ENOMEM);
}

int renameGuestFile(int fromFd, const char *from, int toFd, const char *to, unsigned flags) try {
    if (!from || !to) return fail(EFAULT);
    if (flags != 0 && flags != 2 && flags != 4) return fail(ENOTSUP);
    fromFd = directoryFd(fromFd);
    toFd = directoryFd(toFd);
    NamespacePath source(from, fromFd, false, *guestPaths), destination(to, toFd, false, *guestPaths);
    if (source.error()) return fail(source.error());
    if (destination.error()) return fail(destination.error());
    const int result = flags ? syscall(SYS_renameat2, fromFd, source.get(), toFd, destination.get(),
                                       flags == 2 ? RENAME_EXCHANGE : RENAME_NOREPLACE)
                             : renameat(fromFd, source.get(), toFd, destination.get());
    return result ? fail(errno) : 0;
} catch (const std::bad_alloc &) {
    return fail(ENOMEM);
}

int changeGuestDirectory(const char *path) try {
    if (!path) return fail(EFAULT);
    NamespacePath filename(path, AT_FDCWD, true, *guestPaths);
    if (filename.error()) return fail(filename.error());
    return chdir(filename.get()) ? fail(errno) : 0;
} catch (const std::bad_alloc &) {
    return fail(ENOMEM);
}

int makeGuestTemporary(char *path, int directory) try {
    if (!path) return fail(EFAULT);
    NamespacePath name(path, AT_FDCWD, false, *guestPaths);
    if (name.error()) return fail(name.error());
    std::string mapped;
    if (name.mapped()) mapped = name.storage();
    char *pattern = name.mapped() ? mapped.data() : path;
    const int result = directory ? (mkdtemp(pattern) ? 0 : -1) : mkstemp(pattern);
    if (result < 0) return fail(errno);
    if (name.mapped())
        std::memcpy(path + std::strlen(path) - 6, pattern + mapped.size() - 6, 6);
    return result;
} catch (const std::bad_alloc &) {
    return fail(ENOMEM);
}

int statGuestVolume(const char *path, mine_statfs *out) try {
    if (!path || !out) return fail(EFAULT);
    NamespacePath name(path, AT_FDCWD, true, *guestPaths);
    if (name.error()) return fail(name.error());
    const int fd = open(name.get(), O_PATH | O_CLOEXEC);
    if (fd < 0) return fail(errno);
    const int result = convert_file_statfs(fd, out, NativeFileControl::stat);
    close(fd);
    return result;
} catch (const std::bad_alloc &) {
    return fail(ENOMEM);
}

int listGuestMounts(mine_statfs *out, int capacity) {
    // The desktop currently exposes the sandbox volume through the Mach-O host.
    // Report its real filesystem statistics without enumerating system mounts.
    if (!out) return 1;
    if (capacity < 1) return 0;
    return statGuestVolume(guestPaths->physical.c_str(), out) == 0 ? 1 : -1;
}

int guestFileIsAlias(const char *path) try {
    if (!path) return fail(EFAULT);
    NamespacePath name(path, AT_FDCWD, false, *guestPaths);
    if (name.error()) return fail(name.error());
    return native_file_is_alias(name.get());
} catch (const std::bad_alloc &) {
    return fail(ENOMEM);
}

char *copyGuestString(const char *value) {
    if (!value || !*value) return nullptr;
    const size_t length = std::strlen(value) + 1;
    auto *copy = static_cast<char *>(guest_malloc(length));
    if (copy) std::memcpy(copy, value, length);
    return copy;
}

int guestWorkspaceFile(const char *path, mine_workspace_info *out) try {
    if (!path || !out) return darwin_errno(EINVAL);
    *out = {};
    mine_statfs volume{};
    if (statGuestVolume(path, &volume)) return guest_errno;
    auto filename = fs::path(path).lexically_normal();
    if (!filename.has_filename() && filename.has_parent_path()) filename = filename.parent_path();
    const auto name = filename.has_filename() ? filename.filename() : filename;
    out->name = copyGuestString(name.c_str());
    out->filesystem = copyGuestString(volume.f_fstypename);
    out->volume = copyGuestString(volume.f_mntonname);
    if ((!name.empty() && !out->name) || (*volume.f_fstypename && !out->filesystem) ||
        (*volume.f_mntonname && !out->volume)) {
        guest_free(out->name);
        guest_free(out->filesystem);
        guest_free(out->volume);
        *out = {};
        return darwin_errno(ENOMEM);
    }
    if (!(volume.f_flags & 1)) out->flags |= MINE_VOLUME_WRITABLE;
    return 0;
} catch (const std::bad_alloc &) {
    return darwin_errno(ENOMEM);
}

struct Directory {
    DirectoryPrefix guest{};
    DIR *native = nullptr;
    mine_dirent64 entry{};
};

Directory *openGuestDirectory(const char *path, int fd) try {
    auto directory = std::make_unique<Directory>();
    NamespacePath filename(path, AT_FDCWD, true, *guestPaths);
    if (filename.error()) { fail(filename.error()); return nullptr; }
    directory->native = path ? opendir(filename.get()) : fdopendir(fd);
    if (!directory->native) { fail(errno); return nullptr; }
    directory->guest.fd = dirfd(directory->native);
    return directory.release();
} catch (const std::bad_alloc &) {
    fail(ENOMEM);
    return nullptr;
}

mine_dirent64 *readGuestDirectory(Directory *directory) {
    if (!directory) { fail(EBADF); return nullptr; }
    errno = 0;
    const auto *entry = readdir(directory->native);
    if (!entry) {
        if (errno) fail(errno);
        return nullptr;
    }
    convert_dirent(*entry, directory->entry);
    return &directory->entry;
}

int closeGuestDirectory(Directory *directory) {
    if (!directory) return fail(EBADF);
    const int status = closedir(directory->native);
    const int error = errno;
    delete directory;
    return status ? fail(error) : 0;
}

long positionGuestDirectory(Directory *directory, int operation, long offset) {
    if (!directory) return fail(EBADF);
    if (operation == 0) {
        const long status = telldir(directory->native);
        return status < 0 ? fail(errno) : status;
    }
    if (operation == 1) seekdir(directory->native, offset);
    else rewinddir(directory->native);
    return 0;
}
const namespace_paths::Root &fileAttributeRoot() { return *guestPaths; }

long filesystem_syscall(long number, long a, long b, long c, long d, long e, long f) {
    return ::syscall(number, a, b, c, d, e, f);
}

ssize_t filesystem_readlink(const char *path, char *buffer, size_t size) {
    return ::readlink(path, buffer, size);
}

int filesystem_statx(int fd, const char *path, int flags, unsigned mask, struct statx *out) {
    const int result = NativeFileControl::stat(fd, path, flags, mask, out);
    if (!result && (mask & STATX_BTIME))
        guestBirthTime(fd, (flags & AT_EMPTY_PATH) && !*path ? nullptr : path, flags, *out);
    return result;
}

int host_fstatfs(int fd, mine_statfs *out) {
    return convert_file_statfs(fd, out, NativeFileControl::stat);
}

#include "bridge/file_attributes.inc"
} // namespace

GuestFiles::GuestFiles(const fs::path &sessionRoot, const fs::path &runtime, const fs::path &executable)
    : previous(guestPaths), previousExecutable(guestExecutable) {
    paths.physical = runtime.native();
    paths.applications = (sessionRoot / "Applications").native();
    guestPaths = &paths;
    guestExecutable = &executable;
}
GuestFiles::~GuestFiles() {
    guestPaths = previous;
    guestExecutable = previousExecutable;
}
const namespace_paths::Root &guestFileRoot() { return *guestPaths; }

std::optional<uintptr_t> nativeFileExport(std::string_view name) {
    if (name == "file_security_read") return uintptr_t(&host_file_security_read);
    if (name == "file_security_write") return uintptr_t(&host_file_security_write);
    if (name == "getmntinfo") return uintptr_t(&listGuestMounts);
    if (name == "file_is_alias") return uintptr_t(&guestFileIsAlias);
    if (name == "file_set_birth_time") return uintptr_t(&setGuestBirthTime);
    if (name == "file_set_immutable") return uintptr_t(&setGuestImmutable);
    if (name == "utimensat") return uintptr_t(&setGuestFileTimes);
    if (name == "workspace_file") return uintptr_t(&guestWorkspaceFile);
    if (name == "openat") return uintptr_t(&openGuestFile);
    if (name == "fcntl") return uintptr_t(+[](int fd, int command, uintptr_t argument) {
        return file_control(fd, command, argument, NativeFileControl{});
    });
    if (name == "stat_at") return uintptr_t(&statGuestFile);
    if (name == "statvfs") return uintptr_t(&statGuestVfs);
    if (name == "statfs") return uintptr_t(&statGuestVolume);
    if (name == "fstatfs") return uintptr_t(&host_fstatfs);
    if (name == "getattrlist") return uintptr_t(&host_getattrlist);
    if (name == "getattrlistbulk") return uintptr_t(&host_getattrlistbulk);
    if (name == "fsgetpath") return uintptr_t(&host_fsgetpath);
    if (name == "access") return uintptr_t(&accessGuestFile);
    if (name == "realpath") return uintptr_t(&realGuestPath);
    if (name == "getcwd") return uintptr_t(&guestWorkingDirectory);
    if (name == "readlink") return uintptr_t(&readGuestSymlink);
    if (name == "unlinkat") return uintptr_t(&removeGuestFile);
    if (name == "mkdirat") return uintptr_t(&makeGuestDirectory);
    if (name == "symlinkat") return uintptr_t(&makeGuestSymlink);
    if (name == "linkat") return uintptr_t(&makeGuestHardlink);
    if (name == "temporary") return uintptr_t(&makeGuestTemporary);
    if (name == "xattr") return uintptr_t(+[](int operation, const char *path, int fd, const char *key,
                                             void *data, size_t size, uint32_t position, int options) {
        return native_guest_xattr(operation, path, fd, key, data, size, position, options, *guestPaths);
    });
    if (name == "read_attribute") return uintptr_t(+[](const char *path, const char *key, void *out,
                                                        size_t size, unsigned nofollow) -> long {
        NamespacePath target(path, AT_FDCWD, !nofollow, *guestPaths);
        return target.error() ? fail(target.error()) :
            native_file_read_attribute(target.get(), key, out, size, nofollow);
    });
    if (name == "write_attribute") return uintptr_t(+[](const char *path, const char *key, const void *data,
                                                         size_t size, unsigned nofollow) {
        NamespacePath target(path, AT_FDCWD, !nofollow, *guestPaths);
        return target.error() ? fail(target.error()) :
            native_file_write_attribute(target.get(), key, data, size, nofollow);
    });
    if (name == "remove_attribute") return uintptr_t(+[](const char *path, const char *key, unsigned nofollow) {
        NamespacePath target(path, AT_FDCWD, !nofollow, *guestPaths);
        return target.error() ? fail(target.error()) :
            native_file_remove_attribute(target.get(), key, nofollow);
    });
    if (name == "chown") return uintptr_t(+[](const char *path, uid_t owner, gid_t group) {
        return changeGuestOwnerAt(AT_FDCWD, path, owner, group, 0);
    });
    if (name == "fchownat") return uintptr_t(&changeGuestOwnerAt);
    if (name == "fchown") return uintptr_t(+[](int fd, uid_t owner, gid_t group) {
        return NativeFileControl::checked(fchown(fd, owner, group));
    });
    if (name == "chmodat") return uintptr_t(&changeGuestModeAt);
    if (name == "renameatx") return uintptr_t(&renameGuestFile);
    if (name == "chdir") return uintptr_t(&changeGuestDirectory);
    if (name == "pthread_chdir_np") return uintptr_t(+[](const char *path) {
        if (const int error = changeThreadDirectory(path, *guestPaths)) return fail(error);
        return 0;
    });
    if (name == "pthread_fchdir_np") return uintptr_t(+[](int fd) {
        if (const int error = namespace_paths::set_thread_directory(fd)) return fail(error);
        return 0;
    });
    if (name == "fchdir") return uintptr_t(+[](int fd) { return fchdir(fd) ? fail(errno) : 0; });
    if (name == "open_directory") return uintptr_t(&openGuestDirectory);
    if (name == "read_directory") return uintptr_t(&readGuestDirectory);
    if (name == "close_directory") return uintptr_t(&closeGuestDirectory);
    if (name == "directory_position") return uintptr_t(&positionGuestDirectory);
    return std::nullopt;
}
} // namespace mine::ohos
