// SPDX-License-Identifier: MIT
#pragma once
#include "../loader/loader.hpp"
#include <algorithm>
#include <cerrno>
#include <cstdio>
#include <cstdlib>
#include <cstring>
#include <deque>
#include <fcntl.h>
#include <limits.h>
#include <memory>
#include <string>
#include <string_view>
#include <sys/stat.h>
#include <unistd.h>

namespace mine {
namespace namespace_paths {
inline bool prefix(std::string_view text, std::string_view base) {
    return text == base || (text.size() > base.size() && text.starts_with(base) &&
                            text[base.size()] == '/');
}
struct Root {
    const Loader *loader = nullptr;
    static constexpr std::string_view font_mount = "/System/Library/Fonts";
    std::string configured, physical, applications, fonts;
    std::string native(const std::string &logical) const {
        if (!applications.empty() && prefix(logical,"/Applications"))
            return applications+logical.substr(sizeof("/Applications")-1);
        if (!fonts.empty() && prefix(logical, font_mount))
            return fonts + logical.substr(font_mount.size());
        if (prefix(logical, "/System") || prefix(logical, "/usr/lib"))
            return physical + logical;
        // /usr/bin is shared with Linux. A tool supplied by the selected
        // runtime must have the same identity for stat/access/open and exec.
        if (logical.starts_with("/usr/bin/") && logical.find('/', 9) == std::string::npos) {
            std::string bundled=physical+logical;
            struct stat info{};
            if (!::lstat(bundled.c_str(),&info)) return bundled;
        }
        return logical;
    }
    std::string logical(const std::string &path) const {
        if (!applications.empty() && prefix(path,applications)) return "/Applications"+path.substr(applications.size());
        if (!fonts.empty() && prefix(path, fonts))
            return std::string(font_mount) + path.substr(fonts.size());
        for (std::string_view mount : {"/System", "/usr/lib", "/usr/bin"}) {
            std::string mapped = physical + std::string(mount);
            if (prefix(path, mapped)) return std::string(mount) + path.substr(mapped.size());
        }
        return path;
    }
};
inline const Root &root() {
    static thread_local Root cached;
    if (!active_loader) return cached;
    const auto &configured = active_loader->runtime.native();
    if (cached.loader != active_loader || cached.configured != configured) {
        cached.loader = active_loader;
        cached.configured = configured;
        std::error_code error;
        auto value = fs::weakly_canonical(active_loader->runtime, error);
        cached.physical = (error ? active_loader->runtime : value).native();
        // Font URLs returned by CoreText must resolve through all filesystem APIs.
        // ARM installations can share the font data with their sibling runtime.
        cached.fonts.clear();
        if (active_loader->cpu == cpu_arm64) {
            auto fonts = fs::canonical(active_loader->font_directory(), error);
            if (!error) cached.fonts = fonts.native();
        }
        // A Linux machine without a system-wide Applications directory uses
        // the per-user Mine data directory for normal Darwin app installs.
        cached.applications.clear();
        struct stat systemApps{};
        if (::lstat("/Applications",&systemApps)<0 && errno==ENOENT) {
            const char *data=std::getenv("XDG_DATA_HOME"), *home=std::getenv("HOME");
            fs::path base;
            if (data && *data=='/') base=data;
            else if (home && *home=='/') base=fs::path(home)/".local/share";
            if (!base.empty()) cached.applications=(base/"mine/Applications").lexically_normal().native();
        }
        while (cached.physical.size() > 1 && cached.physical.back() == '/')
            cached.physical.pop_back();
    }
    return cached;
}
struct ThreadDirectory {
    int fd = -1;
    ~ThreadDirectory() { if (fd >= 0) ::close(fd); }
    void replace(int next) {
        if (fd >= 0) ::close(fd);
        fd = next;
    }
};
inline thread_local ThreadDirectory thread_directory;

inline int set_thread_directory(int fd) {
    if (fd == -1) {
        if (thread_directory.fd < 0) return EBADF;
        thread_directory.replace(-1);
        return 0;
    }
    const int copy = ::fcntl(fd, F_DUPFD_CLOEXEC, 0);
    if (copy < 0) return errno;
    struct stat status;
    const int error = ::fstat(copy, &status) ? errno :
        !S_ISDIR(status.st_mode) ? ENOTDIR :
        ::faccessat(copy, ".", X_OK, AT_EACCESS) ? errno : 0;
    if (error) {
        ::close(copy);
        return error;
    }
    thread_directory.replace(copy);
    return 0;
}

inline std::string descriptor_directory(int fd) {
    char link[64], path[PATH_MAX + 1];
    if (fd == AT_FDCWD) std::snprintf(link, sizeof(link), "/proc/self/cwd");
    else std::snprintf(link, sizeof(link), "/proc/self/fd/%d", fd);
    auto length = ::readlink(link, path, PATH_MAX);
    if (length < 0 || length == PATH_MAX) return {};
    path[length] = 0;
    std::string value(path);
    // A deleted directory descriptor remains useful to *at syscalls. Do not
    // replace it with a pathname which can no longer name that directory.
    if (value.ends_with(" (deleted)")) return {};
    struct stat type{};
    if (fd != AT_FDCWD && (::fstat(fd, &type) || !S_ISDIR(type.st_mode))) return {};
    return value;
}
inline std::string working_directory(int &error) {
    if (thread_directory.fd >= 0) {
        auto path = descriptor_directory(thread_directory.fd);
        error = path.empty() ? ENOENT : 0;
        return path;
    }
    std::unique_ptr<char, decltype(&std::free)> path(::getcwd(nullptr, 0), std::free);
    error = path ? 0 : errno;
    return path ? path.get() : std::string{};
}
inline void prepend(std::deque<std::string> &pending, std::string_view path) {
    std::deque<std::string> parts;
    for (size_t start = 0; start < path.size();) {
        while (start < path.size() && path[start] == '/') ++start;
        auto end = path.find('/', start);
        if (end == path.npos) end = path.size();
        if (end > start) parts.emplace_back(path.substr(start, end - start));
        start = end;
    }
    while (!parts.empty()) {
        pending.push_front(std::move(parts.back()));
        parts.pop_back();
    }
}
inline void parent(std::string &path) {
    auto slash = path.rfind('/');
    path.resize(slash == 0 || slash == path.npos ? 1 : slash);
}
inline std::string append(const std::string &base, const std::string &part) {
    return base == "/" ? base + part : base + "/" + part;
}
inline bool starts_system_namespace(const char *path) {
    // This is only an eligibility check. Actual resolution below still checks
    // every preceding component before processing '..'. An unrelated Linux
    // pathname containing a directory called System or lib is not a mount.
    if (!std::strstr(path, "System") && !std::strstr(path, "lib") && !std::strstr(path, "bin") && !std::strstr(path, "Applications")) return false;
    std::deque<std::string> parts;
    prepend(parts, path);
    std::string current = "/";
    while (!parts.empty()) {
        auto part = std::move(parts.front()); parts.pop_front();
        if (part == ".") continue;
        if (part == "..") parent(current);
        else current = append(current, part);
        if (current == "/System" || current == "/usr/lib" || current == "/usr/bin" || current == "/Applications") return true;
    }
    return false;
}
} // namespace namespace_paths

// Resolve the Darwin system mounts and installed guest tools. Other absolute
// paths stay untouched. Walk components before collapsing '..': a preceding
// symlink can change its meaning, and an absolute symlink target can reenter a
// Darwin mount. Relative *at paths retain their real descriptor outside a mount.
class NamespacePath {
    const char *original_;
    std::string native_;
    bool mapped_ = false;
    int error_ = 0;
  public:
    explicit NamespacePath(const char *path, int fd = AT_FDCWD, bool follow_last = true)
        : NamespacePath(path, fd, follow_last, namespace_paths::root()) {}
    NamespacePath(const char *path, int fd, bool follow_last, const namespace_paths::Root &root)
        : original_(path) {
        if (!path || !*path) return;
        if (*path != '/' && fd == AT_FDCWD && namespace_paths::thread_directory.fd >= 0) {
            fd = namespace_paths::thread_directory.fd;
            native_ = "/proc/self/fd/" + std::to_string(fd) + "/" + path;
            mapped_ = true;
        }
        if (root.physical.empty()) return;
        if (*path == '/' && !namespace_paths::starts_system_namespace(path)) return;
        std::string current;
        bool entered = false;
        if (*path == '/') {
            current = "/";
        } else {
            auto directory = namespace_paths::descriptor_directory(fd);
            if (directory.empty()) return;
            current = root.logical(directory);
            entered = current != directory;
            if (!entered && current != "/usr/bin" && current != "/usr" && current != "/") return;
        }
        std::deque<std::string> pending;
        namespace_paths::prepend(pending, path);
        unsigned links = 0;
        bool trailing = path[std::strlen(path) - 1] == '/';
        while (!pending.empty()) {
            std::string part = std::move(pending.front());
            pending.pop_front();
            if (part == ".") continue;
            if (part == "..") { namespace_paths::parent(current); continue; }
            auto candidate = namespace_paths::append(current, part);
            auto physical = root.native(candidate);
            struct stat type{};
            int found = ::lstat(physical.c_str(), &type);
            if (found && errno == ENOENT && candidate == "/Applications" && !root.applications.empty()) {
                std::error_code createError;
                fs::create_directories(root.applications,createError);
                if (createError) { error_=createError.value(); return; }
                found = ::lstat(physical.c_str(), &type);
            }
            entered |= physical != candidate;
            if (found) {
                // Let the real operation produce its normal ENOENT, ENOTDIR,
                // permissions, or creation result. Preserve unvisited '..'.
                while (!pending.empty()) {
                    candidate += "/" + pending.front(); pending.pop_front();
                }
                if (entered) {
                    native_ = root.native(candidate);
                    if (trailing) native_ += '/';
                    mapped_ = true;
                }
                return;
            }
            if (S_ISLNK(type.st_mode) && (!pending.empty() || follow_last || trailing)) {
                if (++links > 40) { error_ = ELOOP; return; }
                char target[PATH_MAX + 1];
                auto n = ::readlink(physical.c_str(), target, PATH_MAX);
                if (n < 0 || n == PATH_MAX) { error_ = n < 0 ? errno : ENAMETOOLONG; return; }
                target[n] = 0;
                std::string value(target);
                if (pending.empty() && value.ends_with('/')) trailing = true;
                if (!value.empty() && value[0] == '/') {
                    value = root.logical(value);
                    current = "/";
                }
                namespace_paths::prepend(pending, value);
            } else {
                if ((!pending.empty() || trailing) && !S_ISDIR(type.st_mode)) {
                    while (!pending.empty()) {
                        candidate += "/" + pending.front(); pending.pop_front();
                    }
                    if (entered) {
                        native_ = root.native(candidate);
                        if (trailing) native_ += '/';
                        mapped_ = true;
                    }
                    return;
                }
                current = std::move(candidate);
            }
        }
        if (entered) {
            native_ = root.native(current);
            if (trailing && native_.back() != '/') native_ += '/';
            mapped_ = true;
        }
    }
    const char *get() const { return mapped_ ? native_.c_str() : original_; }
    bool mapped() const { return mapped_; }
    int error() const { return error_; }
    std::string &storage() { return native_; }
};

inline int changeThreadDirectory(const char *path, const namespace_paths::Root &root) try {
    if (!path) return EFAULT;
    NamespacePath name(path, AT_FDCWD, true, root);
    if (name.error()) return name.error();
    const int fd = ::open(name.get(), O_PATH | O_DIRECTORY | O_CLOEXEC);
    if (fd < 0) return errno;
    const int error = namespace_paths::set_thread_directory(fd);
    ::close(fd);
    return error;
} catch (const std::bad_alloc &) {
    return ENOMEM;
}
// Some bundles were authored on a case-insensitive macOS volume. After an
// exact read fails, search the existing parent for a uniquely named resource.
// Bundle executables and paths outside the active bundle keep host semantics.
inline std::string readonly_bundle_resource(const char *path, const fs::path &executable) {
    if (!path || *path != '/')
        return {};
    auto macOS = executable.parent_path();
    auto contents = macOS.parent_path();
    if (macOS.filename() != "MacOS" || contents.filename() != "Contents" ||
        contents.parent_path().extension() != ".app")
        return {};
    std::string_view requested(path);
    if (!namespace_paths::prefix(requested, contents.native()) ||
        namespace_paths::prefix(requested, macOS.native()) ||
        requested.find("/../") != requested.npos)
        return {};
    fs::path resource(path);
    if (resource.filename().empty() || resource.filename() == "." || resource.filename() == "..")
        return {};
    struct stat exact{};
    if (!::lstat(path, &exact) || errno != ENOENT)
        return {};
    auto asciiLower = [](unsigned char c) { return c >= 'A' && c <= 'Z' ? c + 'a' - 'A' : c; };
    auto filename = resource.filename().string();
    std::error_code error;
    std::string match;
    for (fs::directory_iterator entry(resource.parent_path(), error), end;
         !error && entry != end; entry.increment(error)) {
        auto candidate = entry->path().filename().string();
        if (!std::equal(filename.begin(), filename.end(), candidate.begin(), candidate.end(),
                        [&](unsigned char a, unsigned char b) { return asciiLower(a) == asciiLower(b); }))
            continue;
        if (!match.empty())
            return {};
        match = entry->path().native();
    }
    return error ? std::string{} : match;
}
inline std::string readonly_bundle_resource(const char *path) {
    return active_loader ? readonly_bundle_resource(path, active_loader->executable) : std::string{};
}
} // namespace mine
