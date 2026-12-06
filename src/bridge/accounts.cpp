// SPDX-License-Identifier: MIT
#include "../../sdk/include/mine/passwd_abi.h"
#include "accounts.hpp"
#include "allocation.hpp"
#include "darwin_errno.hpp"
#include <array>
#include <cerrno>
#include <cstddef>
#include <cstring>
#include <grp.h>
#include <new>
#include <mutex>
#include <optional>
#include <pwd.h>
#include <string>
#include <vector>

namespace mine {
extern thread_local int guest_errno;
namespace {
static_assert(sizeof(mine_passwd) == 72 && offsetof(mine_passwd, directory) == 48);
int lookup(uint32_t uid, const char *name, mine_passwd *out, char *buffer, size_t size,
           int *found) {
    if (!found) return EINVAL;
    *found = 0;
    if (!out || !buffer)
        return EINVAL;
    if (size < 2)
        return ERANGE;
    // NSS owns no returned storage: every native string is placed in the
    // caller's buffer. Reserve one byte for Darwin's absent login class.
    passwd native{}, *result = nullptr;
    int status = name ? ::getpwnam_r(name, &native, buffer, size - 1, &result)
                      : ::getpwuid_r(uid, &native, buffer, size - 1, &result);
    if (status || !result)
        return status;
    buffer[size - 1] = 0;
    *out = {native.pw_name,    native.pw_passwd, native.pw_uid, native.pw_gid,   0,
            buffer + size - 1, native.pw_gecos,  native.pw_dir, native.pw_shell, 0};
    *found = 1;
    return 0;
}
int host_getpasswd_r(uint32_t uid, const char *name, mine_passwd *out, char *buffer, size_t size,
                     int *found) {
    int error = lookup(uid, name, out, buffer, size, found);
    return error ? darwin_errno(error) : 0;
}
mine_passwd *host_getpasswd(uint32_t uid, const char *name) {
    // Non-reentrant lookup borrows per-thread storage until the next ordinary
    // lookup. Reentrant calls and lookups in other threads cannot overwrite it.
    struct Storage {
        mine_passwd entry{};
        std::vector<char> bytes;
    };
    thread_local Storage storage;
    try {
        if (storage.bytes.empty())
            storage.bytes.resize(1024);
        for (;;) {
            int found = 0;
            int error = lookup(uid, name, &storage.entry, storage.bytes.data(),
                               storage.bytes.size(), &found);
            if (error != ERANGE) {
                if (error)
                    guest_errno = darwin_errno(error);
                return !error && found ? &storage.entry : nullptr;
            }
            if (storage.bytes.size() > storage.bytes.max_size() / 2)
                throw std::bad_alloc();
            storage.bytes.resize(storage.bytes.size() * 2);
        }
    } catch (const std::bad_alloc &) {
        guest_errno = 12;
        return nullptr;
    }
}
// Darwin and the Linux host use the same LP64 group layout. NSS allocates its
// result in the supplied character buffer.
static_assert(sizeof(group) == 32 && offsetof(group, gr_mem) == 24);
int host_getgroup_r(uint32_t gid, const char *name, group *out, char *buffer, size_t size, group **found) {
    if (!found) return darwin_errno(EINVAL);
    *found = nullptr;
    if (!out || !buffer) return darwin_errno(EINVAL);
    int error = name ? getgrnam_r(name, out, buffer, size, found)
                     : getgrgid_r(gid, out, buffer, size, found);
    return error ? darwin_errno(error) : 0;
}
group *host_getgroup(uint32_t gid, const char *name) {
    struct Storage { group entry{}; std::vector<char> bytes; };
    thread_local Storage storage;
    try {
        if (storage.bytes.empty()) storage.bytes.resize(1024);
        for (;;) {
            group *found = nullptr;
            int error = host_getgroup_r(gid, name, &storage.entry, storage.bytes.data(), storage.bytes.size(), &found);
            if (error != darwin_errno(ERANGE)) {
                if (error) guest_errno = error;
                return found;
            }
            if (storage.bytes.size() > storage.bytes.max_size() / 2) throw std::bad_alloc();
            storage.bytes.resize(storage.bytes.size() * 2);
        }
    } catch (const std::bad_alloc &) {
        guest_errno = darwin_errno(ENOMEM);
        return nullptr;
    }
}
std::mutex passwordEnumeration;
mine_passwd *host_getpwent() {
    std::lock_guard guard(passwordEnumeration);
    struct Storage { mine_passwd entry{}; std::string name, pass, gecos, dir, shell; char empty = 0; };
    thread_local Storage storage;
    errno = 0;
    passwd *native = ::getpwent();
    if (!native) {
        if (errno) guest_errno = darwin_errno(errno);
        return nullptr;
    }
    try {
        storage.name = native->pw_name ? native->pw_name : "";
        storage.pass = native->pw_passwd ? native->pw_passwd : "";
        storage.gecos = native->pw_gecos ? native->pw_gecos : "";
        storage.dir = native->pw_dir ? native->pw_dir : "";
        storage.shell = native->pw_shell ? native->pw_shell : "";
    } catch (const std::bad_alloc &) {
        guest_errno = darwin_errno(ENOMEM);
        return nullptr;
    }
    storage.entry = {storage.name.data(), storage.pass.data(), native->pw_uid, native->pw_gid, 0,
                     &storage.empty, storage.gecos.data(), storage.dir.data(), storage.shell.data(), 0};
    return &storage.entry;
}
void host_setpwent() { std::lock_guard guard(passwordEnumeration); ::setpwent(); }
void host_endpwent() { std::lock_guard guard(passwordEnumeration); ::endpwent(); }

std::mutex groupEnumeration;
struct GroupRecord {
    std::string name, password;
    gid_t id;
    std::vector<std::string> members;

    explicit GroupRecord(const group &entry)
        : name(entry.gr_name ? entry.gr_name : ""), password(entry.gr_passwd ? entry.gr_passwd : ""),
          id(entry.gr_gid) {
        for (const auto *member = entry.gr_mem; member && *member; ++member)
            members.emplace_back(*member);
    }

    int write(group &out, char *buffer, size_t size) const {
        size_t padding = (0 - reinterpret_cast<uintptr_t>(buffer)) & (alignof(char *) - 1);
        if (padding > size || members.size() >= (size - padding) / sizeof(char *))
            return ERANGE;
        auto **list = reinterpret_cast<char **>(buffer + padding);
        auto *text = reinterpret_cast<char *>(list + members.size() + 1);
        size_t remaining = size - static_cast<size_t>(text - buffer);
        auto copy = [&](const std::string &value) -> char * {
            if (value.size() >= remaining) return nullptr;
            const size_t bytes = value.size() + 1;
            char *result = text;
            std::memcpy(text, value.c_str(), bytes);
            text += bytes;
            remaining -= bytes;
            return result;
        };
        group result{copy(name), copy(password), id, list};
        if (!result.gr_name || !result.gr_passwd) return ERANGE;
        for (size_t i = 0; i < members.size(); ++i) {
            list[i] = copy(members[i]);
            if (!list[i]) return ERANGE;
        }
        list[members.size()] = nullptr;
        out = result;
        return 0;
    }
};
std::optional<GroupRecord> pendingGroup;
} // namespace
int guest_getpasswd_r(uint32_t uid, const char *name, mine_passwd *out, char *buffer, size_t size,
                      int *found) {
    return host_getpasswd_r(uid, name, out, buffer, size, found);
}
mine_passwd *guest_copy_next_passwd() {
    const auto *entry = host_getpwent();
    if (!entry) return nullptr;
    auto result = *entry;
    const std::array fields{&result.name, &result.password, &result.login_class,
                            &result.gecos, &result.directory, &result.shell};
    size_t bytes = sizeof(result);
    for (const auto field : fields) bytes += std::strlen(*field) + 1;
    auto *copy = static_cast<mine_passwd *>(guest_malloc(bytes));
    if (!copy) return nullptr;
    auto *offset = reinterpret_cast<char *>(copy + 1);
    for (auto field : fields) {
        const size_t length = std::strlen(*field) + 1;
        std::memcpy(offset, *field, length);
        *field = offset;
        offset += length;
    }
    *copy = result;
    return copy;
}
void guest_setpwent() { host_setpwent(); }
void guest_endpwent() { host_endpwent(); }
int guest_getgroup_r(uint32_t gid, const char *name, group *out, char *buffer, size_t size,
                     group **found) {
    return host_getgroup_r(gid, name, out, buffer, size, found);
}
int guest_getgrent_r(group *out, char *buffer, size_t size, group **found) {
    if (!found) return darwin_errno(EINVAL);
    *found = nullptr;
    if (!out || !buffer) return darwin_errno(EINVAL);
    std::lock_guard lock(groupEnumeration);
    if (!pendingGroup) {
        const int saved = errno;
        errno = 0;
        const group *entry = ::getgrent();
        const int result = errno;
        errno = saved;
        if (!entry) return result ? darwin_errno(result) : 0;
        try {
            pendingGroup.emplace(*entry);
        } catch (const std::bad_alloc &) {
            return darwin_errno(ENOMEM);
        }
    }
    if (int error = pendingGroup->write(*out, buffer, size)) return darwin_errno(error);
    pendingGroup.reset();
    *found = out;
    return 0;
}
void guest_setgrent() {
    std::lock_guard lock(groupEnumeration);
    pendingGroup.reset();
    ::setgrent();
}
void guest_endgrent() {
    std::lock_guard lock(groupEnumeration);
    pendingGroup.reset();
    ::endgrent();
}
uintptr_t account_symbol(const std::string &name) {
    if (name == "_mine_host_getpasswd_r")
        return reinterpret_cast<uintptr_t>(&host_getpasswd_r);
    if (name == "_mine_host_getpasswd")
        return reinterpret_cast<uintptr_t>(&host_getpasswd);
    if (name == "_mine_host_getgroup_r")
        return reinterpret_cast<uintptr_t>(&host_getgroup_r);
    if (name == "_mine_host_getgroup")
        return reinterpret_cast<uintptr_t>(&host_getgroup);
    if (name == "_mine_host_getgrent_r")
        return reinterpret_cast<uintptr_t>(&guest_getgrent_r);
    if (name == "_mine_host_setgrent")
        return reinterpret_cast<uintptr_t>(&guest_setgrent);
    if (name == "_mine_host_endgrent")
        return reinterpret_cast<uintptr_t>(&guest_endgrent);
    if (name == "_mine_host_getpwent")
        return reinterpret_cast<uintptr_t>(&host_getpwent);
    if (name == "_mine_host_setpwent")
        return reinterpret_cast<uintptr_t>(&host_setpwent);
    if (name == "_mine_host_endpwent")
        return reinterpret_cast<uintptr_t>(&host_endpwent);
    return 0;
}
} // namespace mine
