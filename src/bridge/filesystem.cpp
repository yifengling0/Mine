// SPDX-License-Identifier: MIT
#include "directory_abi.hpp"
#include "file_control.hpp"
#include "../../sdk/include/mine/file_abi.h"
#include "../../sdk/include/mine/file_security.h"
#include "../../sdk/include/mine/acl_wire.h"
#include "../../sdk/include/copyfile.h"
#include "../../sdk/include/sys/clonefile.h"
#include "../../sdk/include/sys/attr.h"
#include "../launcher/supervisor.hpp"
#include "../launcher/native_arena.h"
#include "allocation.hpp"
#include "filesystem.hpp"
#include "file_abi.hpp"
#include "file_attribute_bridge.hpp"
#include "file_reference.hpp"
#include "sockets.hpp"
#include "namespace_path.hpp"
#include "../system/threads.hpp"
#include "../platform/font_resources.hpp"
#include <algorithm>
#include <archive.h>
#include <archive_entry.h>
#include <array>
#include <atomic>
#include <cerrno>
#include <climits>
#include <cstddef>
#include <cstdio>
#include <cstdlib>
#include <cstring>
#include <dirent.h>
#include <fcntl.h>
#include <linux/fs.h>
#include <linux/magic.h>
#include <locale.h>
#include <memory>
#include <mutex>
#include <string>
#include <sys/file.h>
#include <sys/acl.h>
#include <sys/ioctl.h>
#include <sys/stat.h>
#include <sys/syscall.h>
#include <sys/xattr.h>
#include <sys/statvfs.h>
#include <sys/uio.h>
#include <sys/vfs.h>
#include <string_view>
#include <fstream>
#include <sstream>
#include <poll.h>
#include <sys/resource.h>
#include <vector>
#include <unistd.h>
#include <unordered_map>

struct _copyfile_state {
    int source_fd = -2, destination_fd = -2;
    std::string source_name, destination_name;
    copyfile_callback_t callback = nullptr;
    void *context = nullptr;
    int64_t copied = 0;
    const char *xattr = nullptr;
};

namespace mine {
extern thread_local int guest_errno;
namespace {
static_assert(sizeof(mine_stat64) == 144 && offsetof(mine_stat64, size) == 96);
static_assert(sizeof(mine_statvfs) == 64 && sizeof(mine_dirent64) == 1048);
int fail(int native_error = errno) {
    guest_errno = darwin_errno(native_error);
    return -1;
}
template <class T> T checked(T result) {
    if (result == static_cast<T>(-1))
        fail();
    return result;
}
int directory_fd(int fd) {
    return fd == -2 ? AT_FDCWD : fd;
}
// Linux cannot change statx's kernel birth time. Keep Mine's explicitly set
// Darwin creation time on the inode, shared by every stat/attribute reader and
// by metadata copying. This private record never appears in Darwin xattrs.
constexpr auto &birth_attribute = mine_birth_native_attribute;
std::atomic<uint64_t> birth_generation{1};
struct BirthKey {
    uint64_t inode, generation;
    int64_t change_seconds, kernel_birth_seconds;
    uint32_t major, minor, change_nanoseconds, kernel_birth_nanoseconds;
    bool kernel_birth;
    bool operator==(const BirthKey &) const = default;
};
struct BirthCache { BirthKey key{}; mine_file_time value{}; bool valid=false, present=false; };
thread_local std::array<BirthCache,64> birth_cache;
ssize_t birth_query(int fd,const char *path,bool nofollow,StoredBirth &record) {
    if(mine_native_bridge_fast_enabled()) {
        const long number=fd>=0?SYS_fgetxattr:nofollow?SYS_lgetxattr:SYS_getxattr;
        return mine_native_bridge_syscall(number,fd>=0?long(fd):reinterpret_cast<long>(path),
            reinterpret_cast<long>(birth_attribute),reinterpret_cast<long>(&record),sizeof(record),0,0);
    }
    if(fd>=0)return ::fgetxattr(fd,birth_attribute,&record,sizeof(record));
    return nofollow?::lgetxattr(path,birth_attribute,&record,sizeof(record))
                   : ::getxattr(path,birth_attribute,&record,sizeof(record));
}
ssize_t read_birth(int fd, const char *path, int flags, StoredBirth &record) {
    if (flags & AT_EMPTY_PATH && !*path) {
        // O_PATH fds cannot be passed to fgetxattr. Procfs addresses either
        // kind of open inode with one xattr query, including an unlinked file.
        char descriptor[64];
        std::snprintf(descriptor,sizeof(descriptor),"/proc/self/fd/%d",fd);
        const auto n=birth_query(-1,descriptor,false,record);
        if(n<0 && (errno==ENOENT || errno==ENOTDIR || errno==EACCES))
            return birth_query(fd,nullptr,false,record);
        return n;
    }
    char relative[PATH_MAX+64];
    if (*path != '/' && fd != AT_FDCWD) {
        int count=std::snprintf(relative,sizeof(relative),"/proc/self/fd/%d/%s",fd,path);
        if(count<0 || size_t(count)>=sizeof(relative)) { errno=ENAMETOOLONG;return -1; }
        path=relative;
    }
    return birth_query(-1,path,flags & AT_SYMLINK_NOFOLLOW,record);
}
void apply_birth(int fd,const char *path,int flags,struct statx &status) {
    if (!S_ISREG(status.stx_mode) && !S_ISDIR(status.stx_mode)) return;
    const BirthKey key{status.stx_ino,birth_generation.load(std::memory_order_relaxed),
        status.stx_ctime.tv_sec,status.stx_btime.tv_sec,status.stx_dev_major,status.stx_dev_minor,
        status.stx_ctime.tv_nsec,status.stx_btime.tv_nsec,bool(status.stx_mask & STATX_BTIME)};
    auto &entry=birth_cache[(key.inode ^ (uint64_t(key.major)<<32) ^ key.minor) & (birth_cache.size()-1)];
    const bool cacheable=(status.stx_mask & (STATX_INO|STATX_CTIME)) == (STATX_INO|STATX_CTIME);
    auto put=[&](const mine_file_time &value) {
        status.stx_btime.tv_sec=value.seconds;status.stx_btime.tv_nsec=uint32_t(value.nanoseconds);
        status.stx_mask |= STATX_BTIME;
    };
    if(cacheable && entry.valid && entry.key==key) { if(entry.present)put(entry.value);return; }
    const int saved=errno;
    StoredBirth record{};const auto count=read_birth(fd,path,flags,record);const int error=errno;
    const bool present=count==sizeof(record) && valid_birth(record);
    if(present)put(record.value);
    // Permission/I/O errors are not cached. They leave the real kernel btime
    // available, rather than making an otherwise valid stat fail.
    if(cacheable && (count>=0 || error==ENODATA || error==ENOTSUP || error==ERANGE))
        entry={key,record.value,true,present};
    errno=saved;
}
int write_birth_fd(int fd,const mine_file_time &value) {
    const StoredBirth record{mine_birth_magic,value,0};
    if(::fsetxattr(fd,birth_attribute,&record,sizeof(record),0))return -1;
    birth_generation.fetch_add(1,std::memory_order_relaxed);
    return 0;
}
int filesystem_statx(int fd, const char *path, int flags, unsigned mask, struct statx *out) {
    int result;
    if (!mine_native_bridge_fast_enabled()) result=::statx(fd,path,flags,mask,out);
    else {
        result=int(mine_native_bridge_syscall(SYS_statx,fd,reinterpret_cast<long>(path),
            flags,mask,reinterpret_cast<long>(out),0));
        // Preserve libc's compatibility path if the host denies this syscall.
        if(result<0 && errno==ENOSYS)result=::statx(fd,path,flags,mask,out);
    }
    if(!result && mask & STATX_BTIME)apply_birth(fd,path,flags,*out);
    return result;
}
ssize_t filesystem_readlink(const char *path, char *buffer, size_t size) {
    if (!mine_native_bridge_fast_enabled()) return ::readlink(path, buffer, size);
    return mine_native_bridge_syscall(SYS_readlink, reinterpret_cast<long>(path),
        reinterpret_cast<long>(buffer), size, 0, 0, 0);
}
long filesystem_syscall(long n, long a, long b, long c, long d, long e, long f) {
    if (!mine_native_bridge_fast_enabled()) return ::syscall(n, a, b, c, d, e, f);
    return mine_native_bridge_syscall(n, a, b, c, d, e, f);
}
int host_chown(const char *path, uint32_t uid, uint32_t gid) {
    NamespacePath name(path);
    if (name.error()) return fail(name.error());
    return checked(::chown(name.get(), uid, gid));
}
int host_fchown(int fd,uint32_t uid,uint32_t gid){return checked(::fchown(fd,uid,gid));}
}
namespace {
int open_flags(int flags) {
    int native = native_open_flags(flags);
    return native < 0 ? fail(EINVAL) : native;
}
int host_openat(int fd, const char *path, int flags, unsigned mode) {
    int native = open_flags(flags);
    if (native == -1)
        return -1;
    NamespacePath name(path, directory_fd(fd), !(native & O_NOFOLLOW) && !((native & O_CREAT) && (native & O_EXCL)));
    if (name.error()) return fail(name.error());
    int result = int(filesystem_syscall(SYS_openat, directory_fd(fd), reinterpret_cast<long>(name.get()),
        native, mode, 0, 0));
    if (result == -1 && errno == ENOENT && (native & O_ACCMODE) == O_RDONLY &&
        !(native & (O_CREAT | O_TRUNC | O_APPEND))) {
        auto resource = readonly_bundle_resource(name.get());
        if (resource.empty()) resource = readonly_font_resource(path);
        errno = ENOENT;
        if (!resource.empty())
            result = int(filesystem_syscall(SYS_openat, directory_fd(fd),
                reinterpret_cast<long>(resource.c_str()), native, mode, 0, 0));
    }
    return checked(native_open_lock(result, flags));
}
int host_file_flock(int fd,int operation) {
    if(operation & ~(LOCK_SH|LOCK_EX|LOCK_NB|LOCK_UN))return fail(EINVAL);
    return checked(int(filesystem_syscall(SYS_flock, fd, operation, 0, 0, 0, 0)));
}
struct FileControlOperations {
    static auto call(long number, long a, long b, long c, long d, long e, long f) {
        return filesystem_syscall(number, a, b, c, d, e, f);
    }
    static int duplicate(int fd, int command, int minimum) {
        return socket_aware_fcntl_dup(fd, command, minimum);
    }
    static int checked(int result) { return mine::checked(result); }
    static int fail(int error = errno) { return mine::fail(error); }
    static int openFlags(int flags) { return open_flags(flags); }
    static ssize_t readLink(const char *name, char *out, size_t size) { return filesystem_readlink(name, out, size); }
    static int stat(int fd, const char *name, int flags, unsigned mask, struct statx *out) {
        return filesystem_statx(fd, name, flags, mask, out);
    }
    static std::string logicalPath(const char *path) { return namespace_paths::root().logical(path); }
    static int writePath(const std::string &path, uintptr_t output, size_t bytes) {
        iovec local{const_cast<char *>(path.data()), bytes}, remote{reinterpret_cast<void *>(output), bytes};
        long pid = filesystem_syscall(SYS_getpid, 0, 0, 0, 0, 0, 0);
        return filesystem_syscall(SYS_process_vm_writev, pid, reinterpret_cast<long>(&local), 1,
            reinterpret_cast<long>(&remote), 1, 0) == static_cast<long>(bytes) ? 0 : fail(EFAULT);
    }
};
int host_fcntl(int fd, int command, uintptr_t argument) {
    return file_control(fd, command, argument, FileControlOperations{});
}
int host_statat(int fd, const char *path, mine_stat64 *out, int flags) {
    if (flags & ~0x20)
        return fail(EINVAL);
    if (!out)
        return fail(EFAULT);
    struct statx value{};
    int native_flags = flags & 0x20 ? AT_SYMLINK_NOFOLLOW : 0;
    NamespacePath name(path, directory_fd(fd), !(flags & 0x20));
    if (name.error()) return fail(name.error());
    // NULL path denotes fstat, which acts on the descriptor even if it was unlinked.
    const char *native_path = name.get();
    if (!path) {
        native_path = "";
        native_flags |= AT_EMPTY_PATH;
    }
    int result = filesystem_statx(directory_fd(fd), native_path, native_flags, STATX_BASIC_STATS | STATX_BTIME, &value);
    if (result && errno == ENOENT) {
        auto resource = readonly_bundle_resource(name.get());
        if (resource.empty()) resource = readonly_font_resource(path);
        errno = ENOENT;
        if (!resource.empty()) result = filesystem_statx(directory_fd(fd), resource.c_str(), native_flags, STATX_BASIC_STATS | STATX_BTIME, &value);
    }
    if (result) return fail();
    return convert_file_stat(value, out);
}
int host_fstatfs(int fd, mine_statfs *out) {
    return convert_file_statfs(fd, out, filesystem_statx);
}
int host_statfs(const char *path, mine_statfs *out) {
    if (!path || !out)
        return fail(EFAULT);
    NamespacePath name(path);
    if (name.error()) return fail(name.error());
    int fd = ::open(name.get(), O_PATH | O_CLOEXEC);
    if (fd < 0)
        return fail();
    int result = host_fstatfs(fd, out);
    ::close(fd);
    return result;
}
int host_getmntinfo(mine_statfs *out, int capacity) {
    std::vector<std::string> mounts;
    std::ifstream input("/proc/self/mountinfo");
    if (!input)
        return fail();
    std::string line;
    while (std::getline(input, line)) {
        std::istringstream fields(line);
        uint64_t id;
        std::string parent, dev, root, mount, options;
        if (!(fields >> id >> parent >> dev >> root >> mount))
            continue;
        while (fields >> options && options != "-") {
        }
        mounts.push_back(mount_field(mount));
    }
    if (!out)
        return static_cast<int>(mounts.size());
    int written = 0;
    for (const auto &mount : mounts) {
        if (written == capacity)
            break;
        if (!host_statfs(mount.c_str(), out + written))
            ++written;
    }
    return written;
}
int host_poll(pollfd *guest, unsigned count, int timeout) {
    static_assert(sizeof(pollfd) == 8 && POLLRDNORM == 0x40 && POLLRDBAND == 0x80);
    if (count && !guest) return fail(EFAULT);
    rlimit limit;
    if (!getrlimit(RLIMIT_NOFILE, &limit) && count > limit.rlim_cur) return fail(EINVAL);
    try {
        if(thread_cancel_pending())return fail(EINTR);
        std::vector<pollfd> native(count);
        for (unsigned i = 0; i < count; ++i) {
            short events = guest[i].events;
            if (guest[i].fd >= 0 && (events & ~0x1ff)) return fail(ENOTSUP);
            native[i] = {guest[i].fd, short((events & 0xff) | ((events & 0x100) ? POLLWRBAND : 0)), 0};
        }
        sigset_t saved{}, wait{};
        int guarded = timeout == 0 ? 0 : thread_poll_wait_begin(&saved, &wait);
        if(guarded < 0)return fail(-guarded);
        struct WaitScope {
            int active;
            const sigset_t *saved;
            ~WaitScope() {if(active)thread_poll_wait_end(saved);}
        } scope{guarded, &saved};
        if(thread_cancel_pending())return fail(EINTR);
        timespec duration{timeout > 0 ? timeout / 1000 : 0,
                          timeout > 0 ? (timeout % 1000) * 1000000L : 0};
        int ready = timeout == 0 ? ::poll(native.data(), native.size(), 0)
                                : ::ppoll(native.data(), native.size(), timeout < 0 ? nullptr : &duration,
                                          guarded ? &wait : nullptr);
        if(thread_cancel_pending())return fail(EINTR);
        if (ready < 0) return fail();
        for (unsigned i = 0; i < count; ++i) {
            short events = native[i].revents;
            guest[i].revents = (events & 0xff) | ((events & POLLWRBAND) ? 0x100 : 0);
        }
        return ready;
    } catch (const std::bad_alloc &) { return fail(ENOMEM); }
}
int host_statvfs(const char *path, int fd, mine_statvfs *out) {
    if (!out)
        return fail(EFAULT);
    NamespacePath name(path);
    if (name.error()) return fail(name.error());
    return checked(native_statvfs(path ? name.get() : nullptr, fd, out));
}
struct Directory {
    DirectoryPrefix guest;
    DIR *native;
    mine_dirent64 entry;
};
Directory *host_opendir(const char *path, int fd) {
    auto *result = static_cast<Directory *>(std::calloc(1, sizeof(Directory)));
    if (!result) {
        fail(ENOMEM);
        return nullptr;
    }
    NamespacePath name(path);
    if (name.error()) { std::free(result); fail(name.error()); return nullptr; }
    result->native = path ? ::opendir(name.get()) : ::fdopendir(fd);
    if (!result->native) {
        int error = errno;
        std::free(result);
        fail(error);
        return nullptr;
    }
    result->guest.fd = ::dirfd(result->native);
    result->guest.mutex_signature = 0x32aaaba7;
    return result;
}
mine_dirent64 *host_readdir(Directory *directory) {
    errno = 0;
    auto *entry = ::readdir(directory->native);
    if (!entry) {
        if (errno)
            fail();
        return nullptr;
    }
    auto &converted = directory->entry;
    convert_dirent(*entry, converted);
    return &converted;
}
int host_closedir(Directory *directory) {
    int result = checked(::closedir(directory->native));
    std::free(directory);
    return result;
}
long host_directory_position(Directory *directory, int operation, long offset) {
    if (operation == 0)
        return checked(::telldir(directory->native));
    if (operation == 1)
        ::seekdir(directory->native, offset);
    else
        ::rewinddir(directory->native);
    return 0;
}
int host_isatty(int fd) {
    int value = ::isatty(fd);
    if (!value)
        fail();
    return value;
}
long long host_lseek(int fd, long long offset, int origin) {
    if (origin == 3) origin = SEEK_HOLE;
    else if (origin == 4) origin = SEEK_DATA;
    return checked(::lseek(fd, offset, origin));
}
long host_pread(int fd, void *buffer, size_t count, long long offset) {
    return checked(::pread(fd, buffer, count, offset));
}
long host_pwrite(int fd, const void *buffer, size_t count, long long offset) {
    return checked(::pwrite(fd, buffer, count, offset));
}
int host_pipe(int *descriptors) { return checked(::pipe(descriptors)); }
int host_access(const char *path, int mode) {
    NamespacePath name(path);
    if (name.error()) return fail(name.error());
    int result=::access(name.get(),mode);
    if(result && errno==ENOENT && !(mode & ~R_OK)) {
        auto resource = readonly_bundle_resource(name.get());
        if (resource.empty()) resource = readonly_font_resource(path);
        errno = ENOENT;
        if(!resource.empty())result=::access(resource.c_str(),mode);
    }
    return checked(result);
}
int host_unlinkat(int fd, const char *path, int flags) {
    if (flags & ~0x80)
        return fail(EINVAL);
    NamespacePath name(path, directory_fd(fd), false);
    if (name.error()) return fail(name.error());
    return checked(::unlinkat(directory_fd(fd), name.get(), flags ? AT_REMOVEDIR : 0));
}
int host_chdir(const char *path) {
    NamespacePath name(path);
    if (name.error()) return fail(name.error());
    return checked(::chdir(name.get()));
}
char *host_getcwd(char *buffer, size_t size) {
    int error;
    const auto physical = namespace_paths::working_directory(error);
    if (error) { fail(error); return nullptr; }
    const auto logical = active_loader ? namespace_paths::root().logical(physical) : physical;
    if (size && logical.size() + 1 > size) { fail(ERANGE); return nullptr; }
    if (buffer) {
        if (!size) { fail(EINVAL); return nullptr; }
        std::memcpy(buffer, logical.c_str(), logical.size() + 1); return buffer;
    }
    auto *value = ::strdup(logical.c_str());
    if (!value) { fail(ENOMEM); return nullptr; }
    return static_cast<char *>(adopt_guest_allocation(value));
}
char *host_realpath(const char *path, char *buffer) {
    NamespacePath name(path);
    if (name.error()) { fail(name.error()); return nullptr; }
    auto *value = ::realpath(name.get(), nullptr);
    if (!value) {
        fail();
        return nullptr;
    }
    if (name.mapped()) {
        auto logical = namespace_paths::root().logical(value);
        if (logical != value) {
            std::free(value); value = ::strdup(logical.c_str());
            if (!value) { fail(ENOMEM); return nullptr; }
        }
    }
    if (!buffer)
        return static_cast<char *>(adopt_guest_allocation(value));
    size_t size = std::strlen(value) + 1;
    if (size > 1024) {
        std::free(value);
        fail(ENAMETOOLONG);
        return nullptr;
    }
    std::memcpy(buffer, value, size);
    std::free(value);
    return buffer;
}
long host_readlink(const char *path, char *buffer, size_t size) {
    NamespacePath name(path, AT_FDCWD, false);
    if (name.error()) return fail(name.error());
    return checked(filesystem_readlink(name.get(), buffer, size));
}
int host_symlink(const char *target, const char *path) {
    NamespacePath name(path, AT_FDCWD, false);
    if (name.error()) return fail(name.error());
    return checked(::symlink(target, name.get()));
}
int host_link(const char *target, const char *path) {
    NamespacePath source(target, AT_FDCWD, false), destination(path, AT_FDCWD, false);
    if (source.error() || destination.error()) return fail(source.error() ? source.error() : destination.error());
    return checked(::link(source.get(), destination.get()));
}
int host_renameatx(int fromfd, const char *from, int tofd, const char *to, unsigned flags) {
    unsigned native = 0;
    if (flags == 4)
        native = RENAME_NOREPLACE;
    else if (flags == 2)
        native = RENAME_EXCHANGE;
    else if (flags)
        return fail(ENOTSUP);
    fromfd = directory_fd(fromfd);
    tofd = directory_fd(tofd);
    NamespacePath source(from, fromfd, false), destination(to, tofd, false);
    if (source.error() || destination.error()) return fail(source.error() ? source.error() : destination.error());
    return checked(native ? ::renameat2(fromfd, source.get(), tofd, destination.get(), native)
                          : ::renameat(fromfd, source.get(), tofd, destination.get()));
}
int host_rename(const char *from, const char *to) { return host_renameatx(-2, from, -2, to, 0); }
int host_renamex(const char *from, const char *to, unsigned flags) { return host_renameatx(-2, from, -2, to, flags); }
int host_truncate(const char *path, int fd, long long size) {
    NamespacePath name(path);
    if (name.error()) return fail(name.error());
    return checked(path ? ::truncate(name.get(), size) : ::ftruncate(fd, size));
}
int host_mkdirat(int fd, const char *path, unsigned mode) {
    NamespacePath name(path, directory_fd(fd), false);
    if (name.error()) return fail(name.error());
    return checked(::mkdirat(directory_fd(fd), name.get(), mode));
}
int host_fchmodat(int fd, const char *path, unsigned mode, int flags) {
    if (flags & ~0x20)
        return fail(EINVAL);
    NamespacePath name(path, directory_fd(fd), !(flags & 0x20));
    if (name.error()) return fail(name.error());
    return checked(path ? ::fchmodat(directory_fd(fd), name.get(), mode, flags ? AT_SYMLINK_NOFOLLOW : 0)
                        : ::fchmod(fd, mode));
}
struct FileReferenceDescriptor {
    int value=-1;
    ~FileReferenceDescriptor() { if (value>=0) ::close(value); }
};
static_assert(sizeof(mine_file_reference)==32 && offsetof(mine_file_reference,volume)==8);
bool validFileReference(const mine_file_reference *reference) {
    return reference && reference->size==sizeof(*reference) &&
        reference->version==MINE_FILE_REFERENCE_VERSION && !reference->reserved &&
        !(reference->flags & ~MINE_FILE_REFERENCE_DIRECTORY);
}
int host_file_reference_create(const char *path,mine_file_reference *out) {
    if (!path || !out) return fail(EFAULT);
    if (!validFileReference(out)) return fail(EINVAL);
    try {
        NamespacePath mapped(path,AT_FDCWD,false);
        if (mapped.error()) return fail(mapped.error());
        std::string named=mapped.get();
        if (named.empty()) return fail(ENOENT);
        while (named.size()>1 && named.back()=='/') named.pop_back();
        const auto slash=named.rfind('/');
        std::string parent=slash==std::string::npos ? "." : slash ? named.substr(0,slash) : "/";
        std::string leaf=slash==std::string::npos ? named : named.substr(slash+1);
        std::unique_ptr<char,decltype(&::free)> canonical(::realpath(
            leaf=="." || leaf==".." ? named.c_str() : parent.c_str(),nullptr),&::free);
        if (!canonical) return fail();
        // Resolve the parent, preserving the leaf itself, including symlinks
        // and literal names ending in " (deleted)". A concurrent move may
        // fail registration, but must never identify a different hard link.
        std::string known=canonical.get();
        if (!leaf.empty() && leaf!="." && leaf!="..") {
            if (known.back()!='/') known+='/';
            known+=leaf;
        }
        FileReferenceToken token{};
        FileReferenceType type=FileReferenceType::Other;
        if (int error=create_file_reference(known,&token,&type)) return fail(error);
        *out={sizeof(*out),MINE_FILE_REFERENCE_VERSION,token.volume,token.link,
            type==FileReferenceType::Directory?unsigned(MINE_FILE_REFERENCE_DIRECTORY):0u,0};
        return 0;
    } catch (const std::bad_alloc &) { return fail(ENOMEM); }
}
long host_file_reference_path(const mine_file_reference *reference,char *out,uint64_t capacity) {
    if (!reference || (!out && capacity)) return fail(EFAULT);
    if (!validFileReference(reference) || !reference->link) return fail(EINVAL);
    try {
        std::string physical;
        if (int error=resolve_file_reference({reference->volume,reference->link},physical)) return fail(error);
        const auto path=namespace_paths::root().logical(physical);
        if (path.size()>=MINE_FILE_REFERENCE_PATH_CAPACITY) return fail(ENAMETOOLONG);
        // A reference can arrive from a process using a different runtime.
        // Its current logical path must still address the retained entry;
        // /usr/bin overlays must not redirect it to another runtime's tool.
        NamespacePath visible(path.c_str(),AT_FDCWD,false);
        if (visible.error()) return fail(visible.error());
        if (physical!=visible.get()) {
            FileReferenceDescriptor descriptor{::open(visible.get(),O_PATH|O_NOFOLLOW|O_CLOEXEC)};
            if (descriptor.value<0) return fail();
            char actual[MINE_FILE_REFERENCE_PATH_CAPACITY];
            const auto link="/proc/self/fd/"+std::to_string(descriptor.value);
            const auto length=filesystem_readlink(link.c_str(),actual,sizeof(actual));
            if (length<0) return fail();
            if (length==sizeof(actual)) return fail(ENAMETOOLONG);
            if (std::string_view(actual,length)!=physical) return fail(ENOENT);
        }
        const auto required=path.size()+1;
        if (!capacity) return required;
        if (capacity<required) return fail(ERANGE);
        std::memcpy(out,path.c_str(),required);
        return required;
    } catch (const std::bad_alloc &) { return fail(ENOMEM); }
}
int host_file_is_alias(const char *path) {
    NamespacePath name(path, AT_FDCWD, false);
    if (name.error()) return fail(name.error());
    return native_file_is_alias(name.get());
}
int host_file_set_birth_time(const char *path,const mine_file_time *value,unsigned nofollow) {
    if(!value || !path)return fail(EFAULT);
    if(nofollow>1 || value->nanoseconds<0 || value->nanoseconds>=1000000000)return fail(EINVAL);
    NamespacePath name(path,AT_FDCWD,!nofollow);
    if(name.error())return fail(name.error());
    // A write-only inode may accept a user xattr while none of our stat
    // readers can retrieve it. Do not report an unobservable creation time.
    StoredBirth previous{};
    if(birth_query(-1,name.get(),nofollow,previous)<0 && errno!=ENODATA && errno!=ERANGE)
        return fail();
    const StoredBirth record{mine_birth_magic,*value,0};
    int result=nofollow ? ::lsetxattr(name.get(),birth_attribute,&record,sizeof(record),0)
                        : ::setxattr(name.get(),birth_attribute,&record,sizeof(record),0);
    if(result)return fail();
    birth_generation.fetch_add(1,std::memory_order_relaxed);
    return 0;
}
int host_file_set_immutable(const char *path,unsigned enabled,unsigned nofollow) {
    if(!path)return fail(EFAULT);
    if(enabled>1 || nofollow>1)return fail(EINVAL);
    NamespacePath name(path,AT_FDCWD,!nofollow);
    if(name.error())return fail(name.error());
    return native_set_file_immutable(name.get(), enabled, nofollow, filesystem_statx) ? fail() : 0;
}
const namespace_paths::Root &fileAttributeRoot() {
    static const namespace_paths::Root unmapped;
    return active_loader ? namespace_paths::root() : unmapped;
}
#include "file_attributes.inc"

long host_file_read_attribute(const char *path, const char *attribute, void *bytes, uint64_t capacity,
                              unsigned nofollow) {
    NamespacePath name(path, AT_FDCWD, !nofollow);
    if (name.error()) return fail(name.error());
    return native_file_read_attribute(name.get(), attribute, bytes, capacity, nofollow);
}
int host_file_write_attribute(const char *path, const char *attribute, const void *bytes, uint64_t size,
                              unsigned nofollow) {
    NamespacePath name(path, AT_FDCWD, !nofollow);
    if (name.error()) return fail(name.error());
    return native_file_write_attribute(name.get(), attribute, bytes, size, nofollow);
}
int host_file_remove_attribute(const char *path, const char *attribute, unsigned nofollow) {
    NamespacePath name(path, AT_FDCWD, !nofollow);
    if (name.error()) return fail(name.error());
    return native_file_remove_attribute(name.get(), attribute, nofollow);
}
const namespace_paths::Root &fileSecurityRoot() { return namespace_paths::root(); }
#include "file_security.inc"
unsigned host_umask(unsigned mask) {
    return ::umask(mask);
}
int host_utimensat(int fd, const char *path, const mine_file_time *times, int flags) {
    if (flags & ~0x20)
        return fail(EINVAL);
    timespec native[2];
    if (!convert_file_times(times, native)) return fail(EINVAL);
    NamespacePath name(path, directory_fd(fd), !(flags & 0x20));
    if (name.error()) return fail(name.error());
    return checked(path ? ::utimensat(directory_fd(fd), name.get(), times ? native : nullptr,
                                      flags ? AT_SYMLINK_NOFOLLOW : 0)
                        : ::futimens(fd, times ? native : nullptr));
}
int native_pathconf_name(int name) {
    switch (name) {
    case 1: return _PC_LINK_MAX;
    case 2: return _PC_MAX_CANON;
    case 3: return _PC_MAX_INPUT;
    case 4: return _PC_NAME_MAX;
    case 5: return _PC_PATH_MAX;
    case 6: return _PC_PIPE_BUF;
    case 7: return _PC_CHOWN_RESTRICTED;
    case 8: return _PC_NO_TRUNC;
    case 9: return _PC_VDISABLE;
    case 15: return _PC_2_SYMLINKS;
    case 16: return _PC_ALLOC_SIZE_MIN;
    case 17: return _PC_ASYNC_IO;
    case 18: return _PC_FILESIZEBITS;
    case 19: return _PC_PRIO_IO;
    case 20: return _PC_REC_INCR_XFER_SIZE;
    case 21: return _PC_REC_MAX_XFER_SIZE;
    case 22: return _PC_REC_MIN_XFER_SIZE;
    case 23: return _PC_REC_XFER_ALIGN;
    case 24: return _PC_SYMLINK_MAX;
    case 25: return _PC_SYNC_IO;
    default: return -1;
    }
}
long host_fpathconf(int fd, int name) {
    if (int native = native_pathconf_name(name); native >= 0) {
        errno = 0;
        long value = ::fpathconf(fd, native);
        return value == -1 && errno ? fail() : value;
    }
    if (name != 11 && name != 12) return fail(EINVAL);
    struct statfs fs{};
    if (::fstatfs(fd, &fs)) return fail();
    if (name == 12) return 1;
    if (fs.f_type == MSDOS_SUPER_MAGIC || fs.f_type == EXFAT_SUPER_MAGIC) return 0;
    int flags = 0;
    if (!::ioctl(fd, FS_IOC_GETFLAGS, &flags) && (flags & FS_CASEFOLD_FL)) return 0;
    return 1;
}
long host_pathconf(const char *path, int name) {
    errno = 0;
    NamespacePath mapped(path);
    if (mapped.error()) return fail(mapped.error());
    int native = native_pathconf_name(name);
    if (native < 0) {
        if (name != 11 && name != 12) return fail(EINVAL);
        int fd = ::open(mapped.get(), O_RDONLY | O_NONBLOCK | O_CLOEXEC);
        if (fd < 0) return fail();
        long value = host_fpathconf(fd, name);
        ::close(fd);
        return value;
    }
    long value = ::pathconf(mapped.get(), native);
    if (value == -1 && errno)
        fail();
    return value;
}
char *host_mkdtemp(char *path) {
    NamespacePath name(path, AT_FDCWD, false);
    if (name.error()) { fail(name.error()); return nullptr; }
    auto *result = ::mkdtemp(name.mapped() ? name.storage().data() : path);
    if (!result) fail();
    else if (name.mapped()) std::memcpy(path + std::strlen(path) - 6, result + std::strlen(result) - 6, 6);
    return result ? path : nullptr;
}
int host_mkstemp(char *path) {
    NamespacePath name(path, AT_FDCWD, false);
    if (name.error()) return fail(name.error());
    int result = ::mkstemp(name.mapped() ? name.storage().data() : path);
    if (result >= 0 && name.mapped()) std::memcpy(path + std::strlen(path) - 6, name.storage().data() + name.storage().size() - 6, 6);
    return checked(result);
}
int host_dup(int fd, int target) {
    return checked(socket_aware_dup(fd, target));
}
int host_fsync(int fd) {
    return checked(::fsync(fd));
}
_copyfile_state *host_copyfile_state_alloc() {
    auto *state = new (std::nothrow) _copyfile_state;
    if (!state) fail(ENOMEM);
    return state;
}
int host_copyfile_state_free(_copyfile_state *state) {
    delete state;
    return 0;
}
int host_copyfile_state_get(_copyfile_state *state, unsigned flag, void *out) {
    if (!state || !out) return fail(EINVAL);
    switch (flag) {
    case COPYFILE_STATE_SRC_FD: *static_cast<int *>(out) = state->source_fd; break;
    case COPYFILE_STATE_DST_FD: *static_cast<int *>(out) = state->destination_fd; break;
    case COPYFILE_STATE_SRC_FILENAME:
        *static_cast<const char **>(out) = state->source_name.empty() ? nullptr : state->source_name.c_str();
        break;
    case COPYFILE_STATE_DST_FILENAME:
        *static_cast<const char **>(out) = state->destination_name.empty() ? nullptr : state->destination_name.c_str();
        break;
    case COPYFILE_STATE_STATUS_CB: *static_cast<copyfile_callback_t *>(out) = state->callback; break;
    case COPYFILE_STATE_STATUS_CTX: *static_cast<void **>(out) = state->context; break;
    case COPYFILE_STATE_COPIED: *static_cast<int64_t *>(out) = state->copied; break;
    case COPYFILE_STATE_XATTRNAME: *static_cast<const char **>(out) = state->xattr; break;
    default: return fail(EINVAL);
    }
    return 0;
}
int host_copyfile_state_set(_copyfile_state *state, unsigned flag, const void *value) {
    if (!state) return fail(EINVAL);
    try {
        switch (flag) {
        case COPYFILE_STATE_SRC_FD:
        case COPYFILE_STATE_DST_FD:
            if (!value) return fail(EINVAL);
            (flag == COPYFILE_STATE_SRC_FD ? state->source_fd : state->destination_fd) =
                *static_cast<const int *>(value);
            break;
        case COPYFILE_STATE_SRC_FILENAME:
        case COPYFILE_STATE_DST_FILENAME:
            (flag == COPYFILE_STATE_SRC_FILENAME ? state->source_name : state->destination_name) =
                value ? static_cast<const char *>(value) : "";
            break;
        case COPYFILE_STATE_STATUS_CB: state->callback = reinterpret_cast<copyfile_callback_t>(value); break;
        case COPYFILE_STATE_STATUS_CTX: state->context = const_cast<void *>(value); break;
        default: return fail(EINVAL);
        }
    } catch (const std::bad_alloc &) { return fail(ENOMEM); }
    return 0;
}
int copy_progress(_copyfile_state &state, int kind, int error = 0) {
    if (!state.callback) return error;
    if (error) guest_errno = darwin_errno(error);
    int action = state.callback(kind, error ? COPYFILE_ERR : COPYFILE_PROGRESS, &state,
        state.source_name.empty() ? nullptr : state.source_name.c_str(),
        state.destination_name.empty() ? nullptr : state.destination_name.c_str(), state.context);
    if (action == COPYFILE_QUIT) return ECANCELED;
    return error && action != COPYFILE_SKIP ? error : 0;
}
struct FileCopyCancellation {
    const uint64_t *generation;
    uint64_t expected;
    bool cancelled() const { return __atomic_load_n(generation, __ATOMIC_RELAXED) != expected; }
};
int copy_data(int from, int to, _copyfile_state &state, const FileCopyCancellation *cancel = nullptr) {
    bool use_buffer = state.callback != nullptr;
    if (!use_buffer) {
        for (;;) {
            if (cancel && cancel->cancelled()) return ECANCELED;
            ssize_t count = ::copy_file_range(from, nullptr, to, nullptr, 1u << 20, 0);
            if (count > 0) { state.copied += count; continue; }
            if (count == 0) break;
            if (errno == EINTR) continue;
            if (errno == ENOSYS || errno == EXDEV || errno == EINVAL || errno == EOPNOTSUPP) {
                use_buffer = true;
                break;
            }
            return errno;
        }
    }
    if (use_buffer) {
        char buffer[65536];
        for (;;) {
            if (cancel && cancel->cancelled()) return ECANCELED;
            ssize_t count = ::read(from, buffer, sizeof(buffer));
            if (count < 0) {
                if (errno == EINTR) continue;
                return copy_progress(state, COPYFILE_COPY_DATA, errno);
            }
            if (!count) break;
            for (ssize_t offset = 0; offset < count;) {
                ssize_t written = ::write(to, buffer + offset, count - offset);
                if (written < 0) {
                    if (errno == EINTR) continue;
                    return copy_progress(state, COPYFILE_COPY_DATA, errno);
                }
                if (!written) return copy_progress(state, COPYFILE_COPY_DATA, EIO);
                offset += written;
                state.copied += written;
                if (int error = copy_progress(state, COPYFILE_COPY_DATA)) return error;
            }
        }
    }
    auto end = ::lseek(to, 0, SEEK_CUR);
    return end < 0 || ::ftruncate(to, end) ? errno : 0;
}
int copy_xattrs(int from, int to, _copyfile_state &state) {
    ssize_t size = ::flistxattr(from, nullptr, 0);
    if (size <= 0) return size < 0 && errno != ENOTSUP ? errno : 0;
    std::vector<char> names(size);
    size = ::flistxattr(from, names.data(), names.size());
    if (size < 0) return errno;
    std::vector<char> data;
    for (const char *key = names.data(); key < names.data() + size; key += std::strlen(key) + 1) {
        if (std::strncmp(key, "user.", 5) || !std::strcmp(key,birth_attribute)) continue;
        ssize_t bytes = ::fgetxattr(from, key, nullptr, 0);
        if (bytes < 0 && errno == ENODATA) continue;
        int error = bytes < 0 ? errno : 0;
        if (!error) {
            data.resize(std::max<ssize_t>(bytes, 1));
            bytes = ::fgetxattr(from, key, data.data(), data.size());
            if (bytes < 0 || ::fsetxattr(to, key, data.data(), bytes, 0)) error = errno;
        }
        state.xattr = key + 5;
        error = copy_progress(state, COPYFILE_COPY_XATTR, error);
        state.xattr = nullptr;
        if (error) return error;
    }
    return 0;
}
int copy_metadata(int from, int to, const struct stat &source, _copyfile_state &state, unsigned flags) {
    if (flags & COPYFILE_XATTR) {
        if (int error = copy_xattrs(from, to, state)) return error;
    }
    if (flags & COPYFILE_STAT) {
        if (::fchown(to, source.st_uid, source.st_gid) && errno != EPERM) return errno;
        struct statx birthStatus{};
        if(filesystem_statx(from,"",AT_EMPTY_PATH,STATX_BASIC_STATS|STATX_BTIME,&birthStatus))return errno;
        if(birthStatus.stx_mask & STATX_BTIME) {
            mine_file_time birth{birthStatus.stx_btime.tv_sec,birthStatus.stx_btime.tv_nsec};
            if(write_birth_fd(to,birth))return errno;
        }
        if (::fchmod(to, source.st_mode & 01777)) return errno;
        timespec dates[] = {source.st_atim, source.st_mtim};
        if (::futimens(to, dates)) return errno;
    }
    if (flags & COPYFILE_ACL) {
        auto acl = ::acl_get_fd(from);
        if (!acl) return errno == ENOTSUP ? 0 : errno;
        int error = ::acl_set_fd(to, acl) ? errno : 0;
        ::acl_free(acl);
        return error;
    }
    return 0;
}
int copy_regular(int from, int to, _copyfile_state &state, unsigned flags) {
    struct stat source{}, target{};
    if (::fstat(from, &source) || ::fstat(to, &target)) return errno;
    if (!S_ISREG(source.st_mode) || !S_ISREG(target.st_mode)) return ENOTSUP;
    if (source.st_ino == target.st_ino && source.st_dev == target.st_dev) return EINVAL;
    state.copied = 0;
    if (flags & COPYFILE_DATA) {
        if (int error = copy_data(from, to, state)) return error;
    }
    return copy_metadata(from, to, source, state, flags);
}
int host_fcopyfile(int from, int to, _copyfile_state *state, unsigned flags) {
    if (flags & COPYFILE_CHECK) return fail(EINVAL);
    if (flags & ~COPYFILE_ALL) return fail(ENOTSUP);
    try {
        _copyfile_state local;
        auto &job = state ? *state : local;
        if (from == -2) from = job.source_fd;
        if (to == -2) to = job.destination_fd;
        if (from < 0 || to < 0) return fail(EBADF);
        job.source_fd = from;
        job.destination_fd = to;
        if (int error = copy_regular(from, to, job, flags)) return fail(error);
        return 0;
    } catch (const std::bad_alloc &) { return fail(ENOMEM); }
}
struct CopyFileFD {
    int value;
    ~CopyFileFD() { if (value >= 0) ::close(value); }
};

int archive_error(archive *writer) {
    int error = archive_errno(writer);
    return error > 0 ? error : EIO;
}
bool same_inode(const struct stat &a, const struct stat &b) {
    return a.st_dev == b.st_dev && a.st_ino == b.st_ino;
}
struct UploadArchive {
    archive *writer;
    const FileCopyCancellation &cancel;
    const struct stat &staging;
    std::array<char, 65536> buffer;

    int directory(int fd, const std::string &prefix) {
        CopyFileFD scan{::openat(fd, ".", O_RDONLY | O_DIRECTORY | O_CLOEXEC)};
        if (scan.value < 0) return errno;
        auto *stream = ::fdopendir(scan.value);
        if (!stream) return errno;
        scan.value = -1;
        auto close_directory = [](DIR *directory) { ::closedir(directory); };
        std::unique_ptr<DIR, decltype(close_directory)> entries(stream, close_directory);
        for (;;) {
            if (cancel.cancelled()) return ECANCELED;
            errno = 0;
            const auto *item = ::readdir(entries.get());
            if (!item) return errno;
            auto name = item->d_name;
            if (!std::strcmp(name, ".") || !std::strcmp(name, "..")) continue;
            if (int error = add(fd, name, prefix + name)) return error;
        }
    }

    int add(int parent, const char *name, const std::string &path) {
        struct stat status{};
        if (::fstatat(parent, name, &status, AT_SYMLINK_NOFOLLOW)) return errno;
        if (same_inode(status, staging)) return 0;
        const bool is_directory = S_ISDIR(status.st_mode);
        const bool is_link = S_ISLNK(status.st_mode);
        if (!is_directory && !is_link && !S_ISREG(status.st_mode)) return ENOTSUP;
        CopyFileFD input{-1};
        std::unique_ptr<archive_entry, decltype(&archive_entry_free)> entry(archive_entry_new(), archive_entry_free);
        if (!entry) return ENOMEM;
        archive_entry_set_pathname_utf8(entry.get(), path.c_str());
        if (is_link) {
            std::array<char, PATH_MAX + 1> link{};
            ssize_t length = ::readlinkat(parent, name, link.data(), PATH_MAX);
            if (length < 0) return errno;
            if (length == PATH_MAX) return ENAMETOOLONG;
            archive_entry_set_symlink_utf8(entry.get(), link.data());
        } else {
            input.value = ::openat(parent, name, O_RDONLY | O_NOFOLLOW | O_CLOEXEC |
                                                O_NONBLOCK | (is_directory ? O_DIRECTORY : 0));
            if (input.value < 0) return errno;
            struct stat opened{};
            if (::fstat(input.value, &opened)) return errno;
            if (!same_inode(status, opened)) return ESTALE;
            status = opened;
        }
        archive_entry_copy_stat(entry.get(), &status);
        if (is_directory || is_link) archive_entry_set_size(entry.get(), 0);
        if (archive_write_header(writer, entry.get()) != ARCHIVE_OK) return archive_error(writer);
        if (!is_directory && !is_link) {
            for (off_t remaining = status.st_size; remaining > 0;) {
                if (cancel.cancelled()) return ECANCELED;
                auto count = ::read(input.value, buffer.data(), std::min<off_t>(remaining, buffer.size()));
                if (count < 0 && errno == EINTR) continue;
                if (count <= 0) return count < 0 ? errno : EIO;
                auto written = archive_write_data(writer, buffer.data(), count);
                if (written != count) return written < 0 ? archive_error(writer) : EIO;
                remaining -= count;
            }
        }
        if (archive_write_finish_entry(writer) != ARCHIVE_OK) return archive_error(writer);
        return is_directory ? directory(input.value, path + '/') : 0;
    }
};
int write_upload_zip(int source, int destination, const struct stat &staging, const FileCopyCancellation &cancel) {
    // Give libarchive a UTF-8 codeset even in a guest launched with LC_ALL=C.
    // The locale change is confined to this host thread.
    struct ZipLocale {
        locale_t utf8 = ::newlocale(LC_CTYPE_MASK, "C.UTF-8", nullptr);
        locale_t previous = utf8 ? ::uselocale(utf8) : nullptr;
        ~ZipLocale() {
            if (previous) ::uselocale(previous);
            if (utf8) ::freelocale(utf8);
        }
    } locale;
    if (!locale.previous) return errno;
    std::unique_ptr<archive, decltype(&archive_write_free)> writer(archive_write_new(), archive_write_free);
    if (!writer) return ENOMEM;
    auto *zip = writer.get();
    if (archive_write_set_format_zip(zip) != ARCHIVE_OK ||
        archive_write_set_format_option(zip, "zip", "hdrcharset", "UTF-8") != ARCHIVE_OK ||
        archive_write_set_format_option(zip, "zip", "compression-level", "1") != ARCHIVE_OK ||
        archive_write_open_fd(zip, destination) != ARCHIVE_OK)
        return archive_error(zip);
    UploadArchive upload{zip, cancel, staging, {}};
    if (int error = upload.directory(source, "")) {
        archive_write_fail(zip);
        return error;
    }
    return archive_write_close(zip) == ARCHIVE_OK ? 0 : archive_error(zip);
}
// Cross-volume upload snapshots can use the copier even when the volumes
// cannot share extents. Copy only data extents so holes do not consume space.
int copy_upload_file(int source, int destination, off_t size, const FileCopyCancellation &cancel) {
    bool kernel_copy = true;
    std::array<char, 65536> buffer;
    for (off_t next = 0; next < size;) {
        if (cancel.cancelled()) return ECANCELED;
        off_t offset = ::lseek(source, next, SEEK_DATA);
        if (offset < 0) {
            if (errno == ENXIO) break;
            if (next == 0 && (errno == EINVAL || errno == EOPNOTSUPP)) {
                _copyfile_state state;
                return copy_data(source, destination, state, &cancel);
            }
            return errno;
        }
        off_t hole = ::lseek(source, offset, SEEK_HOLE);
        if (hole < 0) return errno;
        if (hole <= offset) return EIO;
        const off_t end = std::min(hole, size);
        while (offset < end) {
            if (cancel.cancelled()) return ECANCELED;
            if (kernel_copy) {
                off_t target = offset;
                ssize_t count = ::copy_file_range(source, &offset, destination, &target,
                                                   std::min<off_t>(end - offset, 1u << 20), 0);
                if (count > 0 || (count < 0 && errno == EINTR)) continue;
                if (!count) return EIO;
                if (errno != EXDEV && errno != EINVAL && errno != EOPNOTSUPP && errno != ENOSYS) return errno;
                kernel_copy = false;
            }
            ssize_t count = ::pread(source, buffer.data(), std::min<off_t>(end - offset, buffer.size()), offset);
            if (count < 0 && errno == EINTR) continue;
            if (count <= 0) return count < 0 ? errno : EIO;
            for (ssize_t done = 0; done < count;) {
                ssize_t written = ::pwrite(destination, buffer.data() + done, count - done, offset + done);
                if (written < 0 && errno == EINTR) continue;
                if (written <= 0) return written < 0 ? errno : EIO;
                done += written;
            }
            offset += count;
        }
        next = hole;
    }
    return ::ftruncate(destination, size) ? errno : 0;
}
int host_file_upload_snapshot(int source, int destination, int stage, const uint64_t *generation, uint64_t expected) {
    if (!generation || uintptr_t(generation) % alignof(uint64_t)) return fail(EINVAL);
    FileCopyCancellation cancel{generation, expected};
    if (cancel.cancelled()) return fail(ECANCELED);
    struct stat input{}, output{}, staging{};
    if (::fstat(source, &input) || ::fstat(destination, &output) || ::fstat(stage, &staging)) return fail();
    if (!S_ISREG(output.st_mode) || !S_ISDIR(staging.st_mode) || same_inode(input, output) ||
        same_inode(input, staging)) return fail(EINVAL);
    try {
        if (S_ISDIR(input.st_mode)) {
            int error = write_upload_zip(source, destination, staging, cancel);
            if (error) return fail(error);
        } else if (S_ISREG(input.st_mode)) {
            if (::ioctl(destination, FICLONE, source)) {
                int error = errno;
                if (error != EOPNOTSUPP && error != ENOTTY && error != EXDEV && error != EINVAL && error != ENOSYS)
                    return fail(error);
                if (int error = copy_upload_file(source, destination, input.st_size, cancel)) return fail(error);
            }
            // Keep the staging file private even if the original is shared.
            timespec dates[] = {input.st_atim, input.st_mtim};
            if (::futimens(destination, dates)) return fail();
        } else return fail(ENOTSUP);
        return cancel.cancelled() ? fail(ECANCELED) : 0;
    } catch (const std::bad_alloc &) { return fail(ENOMEM); }
}
int host_copyfile(const char *from, const char *to, _copyfile_state *state, unsigned flags) {
    if (flags & COPYFILE_CHECK) {
        if (state) state->copied = 0;
        return copyfile_check_metadata(from, flags, namespace_paths::root());
    }
    if (!from || !to) return fail(EINVAL);
    if (flags & ~(COPYFILE_ALL | COPYFILE_EXCL | COPYFILE_NOFOLLOW)) return fail(ENOTSUP);
    try {
        _copyfile_state local;
        auto &job = state ? *state : local;
        job.source_name = from;
        job.destination_name = to;
        NamespacePath source(from, AT_FDCWD, !(flags & COPYFILE_NOFOLLOW_SRC));
        NamespacePath target(to, AT_FDCWD, !(flags & COPYFILE_NOFOLLOW_DST));
        if (source.error() || target.error()) return fail(source.error() ? source.error() : target.error());
        int source_flags = O_RDONLY | O_CLOEXEC | O_NONBLOCK;
        int target_flags = O_WRONLY | O_CLOEXEC | O_NONBLOCK;
        if (flags & COPYFILE_NOFOLLOW_SRC) source_flags |= O_NOFOLLOW;
        if (flags & COPYFILE_NOFOLLOW_DST) target_flags |= O_NOFOLLOW;
        CopyFileFD input{::open(source.get(), source_flags)};
        if (input.value < 0) return fail();
        struct stat source_status{};
        if (::fstat(input.value, &source_status)) return fail();
        if (!S_ISREG(source_status.st_mode)) return fail(ENOTSUP);
        const mode_t mode = source_status.st_mode & 0777;
        bool exclusive = (flags & COPYFILE_EXCL) != 0;
        CopyFileFD output{::open(target.get(), target_flags | O_CREAT | O_EXCL, mode)};
        bool created = output.value >= 0;
        if (!created && errno == EEXIST && !exclusive)
            output.value = ::open(target.get(), target_flags | O_CREAT, mode);
        if (output.value < 0) return fail();
        int previous_from = job.source_fd, previous_to = job.destination_fd;
        job.source_fd = input.value;
        job.destination_fd = output.value;
        int error;
        try { error = copy_regular(input.value, output.value, job, flags); }
        catch (const std::bad_alloc &) { error = ENOMEM; }
        job.source_fd = previous_from;
        job.destination_fd = previous_to;
        if (error && created) {
            struct stat file{}, current{};
            if (!::fstat(output.value, &file) && !::lstat(target.get(), &current) &&
                file.st_dev == current.st_dev && file.st_ino == current.st_ino)
                ::unlink(target.get());
        }
        return error ? fail(error) : 0;
    } catch (const std::bad_alloc &) { return fail(ENOMEM); }
}
int host_clonefile(int from_fd, const char *from, int to_fd, const char *to, unsigned flags) {
    if (!to || (flags & ~(CLONE_NOFOLLOW | CLONE_NOOWNERCOPY | CLONE_ACL))) return fail(EINVAL);
    try {
        from_fd = directory_fd(from_fd);
        to_fd = directory_fd(to_fd);
        NamespacePath source(from, from_fd, !(flags & CLONE_NOFOLLOW));
        NamespacePath target(to, to_fd, false);
        if (source.error() || target.error()) return fail(source.error() ? source.error() : target.error());
        CopyFileFD input{from ? ::openat(from_fd, source.get(), O_RDONLY | O_CLOEXEC | O_NONBLOCK |
                          (flags & CLONE_NOFOLLOW ? O_NOFOLLOW : 0)) : -1};
        int fd = from ? input.value : from_fd;
        if (fd < 0) return from ? fail() : fail(EBADF);
        struct stat status{};
        if (::fstat(fd, &status)) return fail();
        if (!S_ISREG(status.st_mode)) return fail(ENOTSUP);
        std::string path(target.get());
        auto slash = path.rfind('/');
        std::string parent = slash == path.npos ? "." : slash ? path.substr(0, slash) : "/";
        const char *leaf = path.c_str() + (slash == path.npos ? 0 : slash + 1);
        if (!*leaf) return fail(ENOENT);
        CopyFileFD directory{::openat(to_fd, parent.c_str(), O_DIRECTORY | O_PATH | O_CLOEXEC)};
        if (directory.value < 0) return fail();
        struct stat existing{};
        if (::fstatat(directory.value, leaf, &existing, AT_SYMLINK_NOFOLLOW) == 0) return fail(EEXIST);
        if (errno != ENOENT) return fail();
        CopyFileFD output{::openat(directory.value, ".", O_TMPFILE | O_WRONLY | O_CLOEXEC, 0600)};
        if (output.value < 0) return fail(errno == EISDIR ? ENOTSUP : errno);
        int error = ::ioctl(output.value, FICLONE, fd) ? errno : 0;
        if (!error) {
            _copyfile_state state;
            if (flags & CLONE_NOOWNERCOPY) {
                struct stat owner{};
                if (::fstat(output.value, &owner)) error = errno;
                else { status.st_uid = owner.st_uid; status.st_gid = owner.st_gid; }
            }
            if (!error) {
                try { error = copy_metadata(fd, output.value, status, state, COPYFILE_STAT | COPYFILE_XATTR |
                                            (flags & CLONE_ACL ? COPYFILE_ACL : 0)); }
                catch (const std::bad_alloc &) { error = ENOMEM; }
            }
        }
        if (!error && ::linkat(output.value, "", directory.value, leaf, AT_EMPTY_PATH)) {
            // A normal process can publish its own unnamed file via procfs
            // without the capability required by some AT_EMPTY_PATH kernels.
            if (errno != ENOENT && errno != EPERM) error = errno;
            else {
                char source_path[64];
                std::snprintf(source_path, sizeof(source_path), "/proc/self/fd/%d", output.value);
                if (::linkat(AT_FDCWD, source_path, directory.value, leaf, AT_SYMLINK_FOLLOW)) error = errno;
            }
        }
        return error ? fail(error == ENOTTY ? ENOTSUP : error) : 0;
    } catch (const std::bad_alloc &) { return fail(ENOMEM); }
}
} // namespace
int guest_stat_at(int fd, const char *path, mine_stat64 *output, int flags) {
    return host_statat(fd, path, output, flags);
}
int guest_fcntl(int fd, int command, uintptr_t argument) {
    return host_fcntl(fd, command, argument);
}
int guest_getattrlist(int fd, const char *path, const attrlist *attrs, void *out, size_t size, uint64_t options) {
    return host_getattrlist(fd, path, attrs, out, size, options);
}
int guest_getattrlistbulk(int fd, const attrlist *attrs, void *out, size_t size, uint64_t options) {
    return host_getattrlistbulk(fd, attrs, out, size, options);
}
ssize_t guest_fsgetpath(char *out, size_t size, const void *id, uint64_t inode) {
    return host_fsgetpath(out, size, id, inode);
}
long guest_fpathconf(int fd, int name) { return host_fpathconf(fd, name); }
void *guest_open_directory(const char *path, int fd, int &descriptor) {
    auto *directory = host_opendir(path, fd);
    if (directory) descriptor = directory->guest.fd;
    return directory;
}
const mine_dirent64 *guest_read_directory(void *handle) {
    return host_readdir(static_cast<Directory *>(handle));
}
int guest_close_directory(void *handle) {
    return host_closedir(static_cast<Directory *>(handle));
}
long guest_directory_position(void *handle, int operation, long offset) {
    return host_directory_position(static_cast<Directory *>(handle), operation, offset);
}
ssize_t guest_readlink(const char *path, char *out, size_t capacity) {
    return host_readlink(path, out, capacity);
}
int guest_access(const char *path, int mode) { return host_access(path, mode); }
int guest_unlinkat(int fd, const char *path, int flags) { return host_unlinkat(fd, path, flags); }
int guest_chdir(const char *path) { return host_chdir(path); }
int guest_pthread_chdir(const char *path) {
    const int error = changeThreadDirectory(path, namespace_paths::root());
    return error ? fail(error) : 0;
}
int guest_pthread_fchdir(int fd) {
    const int error = namespace_paths::set_thread_directory(fd);
    return error ? fail(error) : 0;
}
int guest_chown(const char *path, uint32_t uid, uint32_t gid) { return host_chown(path, uid, gid); }
int guest_mkdirat(int fd, const char *path, unsigned mode) { return host_mkdirat(fd, path, mode); }
int guest_renameatx(int fromFd, const char *from, int toFd, const char *to, unsigned flags) {
    return host_renameatx(fromFd, from, toFd, to, flags);
}
int guest_chmodat(int fd, const char *path, unsigned mode, int flags) {
    return host_fchmodat(fd, path, mode, flags);
}
int guest_link(const char *target, const char *path) { return host_link(target, path); }
int guest_symlink(const char *target, const char *path) { return host_symlink(target, path); }
int guest_statvfs(const char *path, int fd, mine_statvfs *out) { return host_statvfs(path, fd, out); }
int guest_statfs(const char *path, mine_statfs *out) { return host_statfs(path, out); }
int guest_fstatfs(int fd, mine_statfs *out) { return host_fstatfs(fd, out); }
int guest_flock(int fd, int operation) { return host_file_flock(fd, operation); }
int guest_utimensat(int fd, const char *path, const mine_file_time *times, int flags) {
    return host_utimensat(fd, path, times, flags);
}
char *guest_getcwd(char *out, size_t capacity) { return host_getcwd(out, capacity); }
char *guest_realpath(const char *path, char *out) { return host_realpath(path, out); }
char *guest_mkdtemp(char *path) { return host_mkdtemp(path); }
int guest_mkstemp(char *path) { return host_mkstemp(path); }
int guest_fcopyfile(int from, int to, unsigned flags, int64_t *copied) {
    _copyfile_state state;
    int result = host_fcopyfile(from, to, &state, flags);
    if (copied) *copied = state.copied;
    return result;
}
int guest_copyfile(const char *from, const char *to, unsigned flags, int64_t *copied) {
    _copyfile_state state;
    int result = host_copyfile(from, to, &state, flags);
    if (copied) *copied = state.copied;
    return result;
}
int guest_truncate(const char *path, int64_t length) {
    if (!path) return fail(EFAULT);
    return host_truncate(path, -1, length);
}
int guest_file_upload_snapshot(int source, int destination, int staging, const uint64_t *cancel, uint64_t generation) {
    return host_file_upload_snapshot(source, destination, staging, cancel, generation);
}
int guest_clonefile(int fromfd, const char *from, int tofd, const char *to, unsigned flags) {
    return host_clonefile(fromfd, from, tofd, to, flags);
}
long guest_xattr(int operation, const char *path, int fd, const char *name, void *data,
                 size_t length, uint32_t position, int options) {
    return native_guest_xattr(operation, path, fd, name, data, length, position, options,
                              namespace_paths::root());
}
int guest_file_is_alias(const char *path) { return host_file_is_alias(path); }
int guest_file_set_birth_time(const char *path,const mine_file_time *value,unsigned nofollow) {
    return host_file_set_birth_time(path,value,nofollow);
}
int guest_file_set_immutable(const char *path,unsigned enabled,unsigned nofollow) {
    return host_file_set_immutable(path,enabled,nofollow);
}
int guest_file_reference_create(const char *path,mine_file_reference *out) {
    return host_file_reference_create(path,out);
}
long guest_file_reference_path(const mine_file_reference *reference,char *out,uint64_t capacity) {
    return host_file_reference_path(reference,out,capacity);
}
long guest_read_attribute(const char *path, const char *name, void *out, size_t length, unsigned nofollow) {
    return host_file_read_attribute(path, name, out, length, nofollow);
}
int guest_write_attribute(const char *path, const char *name, const void *data, size_t length, unsigned nofollow) {
    return host_file_write_attribute(path, name, data, length, nofollow);
}
int guest_remove_attribute(const char *path, const char *name, unsigned nofollow) {
    return host_file_remove_attribute(path, name, nofollow);
}
namespace {
int host_faccessat(int fd, const char *path, int mode, int flags) {
    if (!path) return fail(EFAULT);
    if (flags & ~(0x10 | 0x20)) return fail(EINVAL);
    int nflags = (flags & 0x10 ? AT_EACCESS : 0) | (flags & 0x20 ? AT_SYMLINK_NOFOLLOW : 0);
    NamespacePath name(path, directory_fd(fd), !(flags & 0x20));
    if (name.error()) return fail(name.error());
    return checked(::faccessat(directory_fd(fd), name.get(), mode, nflags));
}
int host_fchdir(int fd) { return checked(::fchdir(fd)); }
int host_fchownat(int fd, const char *path, uid_t owner, gid_t group, int flags) {
    if (!path) return fail(EFAULT);
    if (flags & ~0x20) return fail(EINVAL);
    int nflags = flags & 0x20 ? AT_SYMLINK_NOFOLLOW : 0;
    NamespacePath name(path, directory_fd(fd), !(flags & 0x20));
    if (name.error()) return fail(name.error());
    return checked(::fchownat(directory_fd(fd), name.get(), owner, group, nflags));
}
int host_linkat(int fd1, const char *name1, int fd2, const char *name2, int flags) {
    if (!name1 || !name2) return fail(EFAULT);
    if (flags & ~0x40) return fail(EINVAL);
    int nflags = flags & 0x40 ? AT_SYMLINK_FOLLOW : 0;
    NamespacePath p1(name1, directory_fd(fd1), (flags & 0x40) != 0);
    if (p1.error()) return fail(p1.error());
    NamespacePath p2(name2, directory_fd(fd2), false);
    if (p2.error()) return fail(p2.error());
    return checked(::linkat(directory_fd(fd1), p1.get(), directory_fd(fd2), p2.get(), nflags));
}
int host_symlinkat(const char *target, int fd, const char *path) {
    if (!target || !path) return fail(EFAULT);
    NamespacePath name(path, directory_fd(fd), false);
    if (name.error()) return fail(name.error());
    return checked(::symlinkat(target, directory_fd(fd), name.get()));
}
ssize_t host_readlinkat(int fd, const char *path, char *buffer, size_t size) {
    if (!path || !buffer) return fail(EFAULT);
    NamespacePath name(path, directory_fd(fd), false);
    if (name.error()) return fail(name.error());
    return checked(::readlinkat(directory_fd(fd), name.get(), buffer, size));
}
int host_mkfifoat(int fd, const char *path, mode_t mode) {
    if (!path) return fail(EFAULT);
    NamespacePath name(path, directory_fd(fd), false);
    if (name.error()) return fail(name.error());
    return checked(::mkfifoat(directory_fd(fd), name.get(), mode));
}
int host_mknodat(int fd, const char *path, mode_t mode, dev_t dev) {
    if (!path) return fail(EFAULT);
    NamespacePath name(path, directory_fd(fd), false);
    if (name.error()) return fail(name.error());
    return checked(::mknodat(directory_fd(fd), name.get(), mode, dev));
}
ssize_t host_preadv(int fd, const iovec *iov, int count, off_t offset) {
    return checked(::preadv(fd, iov, count, offset));
}
ssize_t host_pwritev(int fd, const iovec *iov, int count, off_t offset) {
    return checked(::pwritev(fd, iov, count, offset));
}
void host_sync() { ::sync(); }
int host_chroot(const char *path) {
    if (!path) return fail(EFAULT);
    NamespacePath name(path, AT_FDCWD, true);
    if (name.error()) return fail(name.error());
    return checked(::chroot(name.get()));
}
} // namespace
int guest_mkfifoat(int fd, const char *path, unsigned mode) {
    return host_mkfifoat(fd, path, mode);
}
uintptr_t filesystem_symbol(const std::string &name) {
#define FILESYSTEM(symbol)                                                                         \
    if (name == "_mine_host_" #symbol)                                                             \
    return reinterpret_cast<uintptr_t>(&host_##symbol)
    FILESYSTEM(openat);
    FILESYSTEM(fcntl);
    FILESYSTEM(getattrlist);
    FILESYSTEM(getattrlistbulk);
    FILESYSTEM(fsgetpath);
    FILESYSTEM(fpathconf);
    FILESYSTEM(file_flock);
    FILESYSTEM(statat);
    FILESYSTEM(poll);
    FILESYSTEM(fstatfs);
    FILESYSTEM(statvfs);
    FILESYSTEM(opendir);
    FILESYSTEM(readdir);
    FILESYSTEM(closedir);
    FILESYSTEM(directory_position);
    FILESYSTEM(isatty);
    FILESYSTEM(lseek);
    FILESYSTEM(pread);
    FILESYSTEM(pwrite);
    FILESYSTEM(pipe);
    FILESYSTEM(access);
    FILESYSTEM(unlinkat);
    FILESYSTEM(chdir);
    if (name == "_mine_host_pthread_chdir_np") return uintptr_t(&guest_pthread_chdir);
    if (name == "_mine_host_pthread_fchdir_np") return uintptr_t(&guest_pthread_fchdir);
    FILESYSTEM(chown);
    FILESYSTEM(fchown);
    FILESYSTEM(getcwd);
    FILESYSTEM(realpath);
    FILESYSTEM(readlink);
    FILESYSTEM(symlink);
    FILESYSTEM(link);
    FILESYSTEM(rename);
    FILESYSTEM(renamex);
    FILESYSTEM(renameatx);
    FILESYSTEM(truncate);
    FILESYSTEM(mkdirat);
    FILESYSTEM(fchmodat);
    FILESYSTEM(file_is_alias);
    FILESYSTEM(file_set_birth_time);
    FILESYSTEM(file_set_immutable);
    FILESYSTEM(file_reference_create);
    FILESYSTEM(file_reference_path);
    FILESYSTEM(file_security_read);
    FILESYSTEM(file_security_write);
    FILESYSTEM(file_read_attribute);
    FILESYSTEM(file_write_attribute);
    FILESYSTEM(file_remove_attribute);
    if (name == "_mine_host_xattr") return reinterpret_cast<uintptr_t>(&guest_xattr);
    FILESYSTEM(umask);
    FILESYSTEM(utimensat);
    FILESYSTEM(pathconf);
    FILESYSTEM(mkdtemp);
    FILESYSTEM(mkstemp);
    FILESYSTEM(dup);
    FILESYSTEM(fsync);
    FILESYSTEM(copyfile_state_alloc);
    FILESYSTEM(copyfile_state_free);
    FILESYSTEM(copyfile_state_get);
    FILESYSTEM(copyfile_state_set);
    FILESYSTEM(fcopyfile);
    FILESYSTEM(copyfile);
    FILESYSTEM(clonefile);
    FILESYSTEM(file_upload_snapshot);
    if (name == "_mine_host_sysconf") return reinterpret_cast<uintptr_t>(&guest_sysconf);
    FILESYSTEM(statfs);
    FILESYSTEM(getmntinfo);
    FILESYSTEM(faccessat);
    FILESYSTEM(fchdir);
    FILESYSTEM(fchownat);
    FILESYSTEM(linkat);
    FILESYSTEM(symlinkat);
    FILESYSTEM(readlinkat);
    FILESYSTEM(mkfifoat);
    FILESYSTEM(mknodat);
    FILESYSTEM(preadv);
    FILESYSTEM(pwritev);
    FILESYSTEM(sync);
    FILESYSTEM(chroot);
#undef FILESYSTEM
    return 0;
}
} // namespace mine
