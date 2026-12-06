// SPDX-License-Identifier: MIT
// Reader for Darwin's network-order *nazgul* catalog format, not glibc's .cat ABI.
#include "darwin_errno.hpp"
#include "locale.hpp"
#ifdef __OHOS__
#include "../platform/ohos/native_files.hpp"
#else
#include "process.hpp"
#endif
#include <cerrno>
#include <cstdint>
#include <cstdlib>
#include <cstring>
#include <fcntl.h>
#include <map>
#include <memory>
#include <optional>
#include <string>
#include <sys/stat.h>
#include <unistd.h>
#include <unordered_set>
#include <vector>

namespace mine {
extern thread_local int guest_errno;
#ifdef __OHOS__
namespace ohos {
std::optional<std::string> guestEnvironmentValue(const char *name);
}
#endif
namespace {
std::optional<std::string> catalogEnvironment(const char *name) {
#ifdef __OHOS__
    return ohos::guestEnvironmentValue(name);
#else
    if (const auto *value = process_getenv(name)) return std::string(value);
    return std::nullopt;
#endif
}

struct Catalog {
    std::vector<unsigned char> bytes;
    std::map<uint64_t, size_t> messages;
    bool contains(uint64_t offset, uint64_t size) const {
        return offset <= bytes.size() && size <= bytes.size() - offset;
    }
    uint64_t integer(size_t offset, unsigned size) const {
        uint64_t value = 0;
        for (unsigned i = 0; i < size; ++i)
            value = (value << 8) | bytes[offset + i];
        return value;
    }
    bool parse() {
        if (!contains(0, 32) || std::memcmp(bytes.data(), "*nazgul*", 8) || integer(8, 4) != 1)
            return false;
        uint64_t sets = integer(20, 4), offset = integer(24, 8);
        if (!sets || sets > bytes.size() / 40)
            return false;
        std::unordered_set<uint64_t> visited;
        uint32_t previous_set = 0;
        for (uint64_t valid = 0; valid < sets;) {
            if (!contains(offset, 40) || !visited.insert(offset).second)
                return false;
            uint64_t next = integer(offset + 4, 8);
            if (!integer(offset + 36, 4)) {
                uint32_t set = integer(offset, 4);
                uint64_t table = integer(offset + 12, 8), data = integer(offset + 20, 8);
                uint64_t length = integer(offset + 28, 4), count = integer(offset + 32, 4);
                if (set <= previous_set || set > INT32_MAX || !contains(data, length) ||
                    count > bytes.size() / 16)
                    return false;
                previous_set = set;
                uint32_t previous_message = 0;
                for (uint64_t read = 0; read < count; table += 16) {
                    if (!contains(table, 16))
                        return false;
                    if (integer(table + 12, 4))
                        continue;
                    uint32_t message = integer(table, 4);
                    uint64_t relative = integer(table + 4, 8);
                    if (message <= previous_message || message > INT32_MAX || relative >= length ||
                        !std::memchr(bytes.data() + data + relative, 0, length - relative))
                        return false;
                    previous_message = message;
                    messages.emplace((uint64_t(set) << 32) | message, data + relative);
                    ++read;
                }
                ++valid;
            }
            offset = next;
        }
        return true;
    }
};
Catalog *const invalid = reinterpret_cast<Catalog *>(-1);
std::unique_ptr<Catalog> read_catalog(const std::string &path) {
    const char *filename = path.c_str();
#ifdef __OHOS__
    NamespacePath target(filename, AT_FDCWD, true, ohos::guestFileRoot());
    if (target.error()) {
        guest_errno = darwin_errno(target.error());
        return nullptr;
    }
    filename = target.get();
#endif
    int fd = ::open(filename, O_RDONLY | O_CLOEXEC);
    if (fd == -1) {
        guest_errno = darwin_errno(errno);
        return nullptr;
    }
    struct Close {
        int fd;
        ~Close() {
            ::close(fd);
        }
    } close{fd};
    struct stat status{};
    if (::fstat(fd, &status)) {
        guest_errno = darwin_errno(errno);
        return nullptr;
    }
    auto result = std::make_unique<Catalog>();
    if (!S_ISREG(status.st_mode) || status.st_size < 32 ||
        uint64_t(status.st_size) > result->bytes.max_size()) {
        guest_errno = 79;
        return nullptr;
    }
    result->bytes.resize(status.st_size);
    size_t offset = 0;
    while (offset < result->bytes.size()) {
        ssize_t count = ::read(fd, result->bytes.data() + offset, result->bytes.size() - offset);
        if (count == -1 && errno == EINTR)
            continue;
        if (count <= 0) {
            guest_errno = count ? darwin_errno(errno) : 79;
            return nullptr;
        }
        offset += count;
    }
    if (!result->parse()) {
        guest_errno = 79;
        return nullptr;
    }
    return result;
}
Catalog *host_catopen(const char *name, int mode) {
    if (!name || !*name) {
        guest_errno = 22;
        return invalid;
    }
    try {
        if (std::strchr(name, '/')) {
            auto catalog = read_catalog(name);
            return catalog ? catalog.release() : invalid;
        }
        LocaleScope locale(current_locale_token());
        if (!locale)
            return invalid;
        std::string complete;
        if (mode == 1) {
            if (const auto *name = locale.category_name(6)) complete = name;
        } else {
            complete = catalogEnvironment("LANG").value_or("");
        }
        if (complete.empty()) complete = "C";
        if (complete.find('/') != std::string::npos || complete == "." || complete == "..")
            complete = "C";
        std::string language = complete.substr(0, complete.find('@')), territory, encoding;
        if (auto dot = language.find('.'); dot != std::string::npos) {
            encoding = language.substr(dot + 1);
            language.resize(dot);
        }
        if (auto underscore = language.find('_'); underscore != std::string::npos) {
            territory = language.substr(underscore + 1);
            language.resize(underscore);
        }
        const std::string search = catalogEnvironment("NLSPATH").value_or(
            "/usr/share/nls/%L/%N.cat:/usr/share/nls/%N/%L:/usr/local/share/nls/%L/%N.cat:/usr/local/share/nls/%N/%L");
        int saved_error = guest_errno;
        for (size_t start = 0;;) {
            size_t end = search.find(':', start);
            auto pattern = search.substr(start, end == std::string::npos ? end : end - start);
            std::string path;
            for (size_t i = 0; i < pattern.size(); ++i) {
                if (pattern[i] != '%' || i + 1 == pattern.size()) {
                    path += pattern[i];
                    continue;
                }
                switch (pattern[++i]) {
                case 'N':
                    path += name;
                    break;
                case 'L':
                    path += complete;
                    break;
                case 'l':
                    path += language;
                    break;
                case 't':
                    path += territory;
                    break;
                case 'c':
                    path += encoding;
                    break;
                case '%':
                    path += '%';
                    break;
                default:
                    break;
                }
            }
            if (pattern.empty())
                path = name;
            if (auto catalog = read_catalog(path)) {
                guest_errno = saved_error;
                return catalog.release();
            }
            if (end == std::string::npos)
                break;
            start = end + 1;
        }
        return invalid;
    } catch (const std::bad_alloc &) {
        guest_errno = 12;
        return invalid;
    }
}
char *host_catgets(Catalog *catalog, int set, int message, const char *fallback) {
    if (!catalog || catalog == invalid || set <= 0 || message <= 0)
        return const_cast<char *>(fallback);
    auto found = catalog->messages.find((uint64_t(set) << 32) | unsigned(message));
    return found == catalog->messages.end()
               ? const_cast<char *>(fallback)
               : reinterpret_cast<char *>(catalog->bytes.data() + found->second);
}
int host_catclose(Catalog *catalog) {
    if (!catalog || catalog == invalid) {
        guest_errno = 9;
        return -1;
    }
    delete catalog;
    return 0;
}
} // namespace
uintptr_t catalog_symbol(const std::string &name) {
#define CATALOG(symbol)                                                                            \
    if (name == "_mine_host_" #symbol)                                                             \
    return reinterpret_cast<uintptr_t>(&host_##symbol)
    CATALOG(catopen);
    CATALOG(catgets);
    CATALOG(catclose);
#undef CATALOG
    return 0;
}
} // namespace mine
