// SPDX-License-Identifier: MIT
#include "native_imports.hpp"
#include "native_files.hpp"
#include "native_threads.hpp"
#include "../../../sdk/include/mine/display_abi.h"
#include "../../../sdk/include/mine/font_registration_abi.h"
#include "../../../sdk/include/mine/network_state_abi.h"
#include "../../../sdk/include/mine/wifi_abi.h"
#include "../../../sdk/include/mine/secret_abi.h"
#include "../../../sdk/include/mine/spelling.h"
#include "../../../sdk/include/mach/vm_param.h"
#include "bridge/accounts.hpp"
#include "bridge/allocation.hpp"
#include "bridge/calendar.hpp"
#include "bridge/darwin_errno.hpp"
#include "bridge/dispatch_backend.hpp"
#include "bridge/dispatch_resource.hpp"
#include "bridge/environment_snapshot.hpp"
#include "bridge/file_abi.hpp"
#include "bridge/guest_target.hpp"
#include "bridge/hardware.hpp"
#include "bridge/ifaddrs.hpp"
#include "bridge/ipc.hpp"
#include "bridge/kqueue.hpp"
#include "bridge/locale.hpp"
#include "bridge/network_events.hpp"
#include "bridge/process.hpp"
#include "bridge/process_snapshot.hpp"
#include "bridge/signals.hpp"
#include "bridge/sockets.hpp"
#include "bridge/streams.hpp"
#include "bridge/vm.hpp"
#include "frameworks/AppKit/LinearLayout.hpp"
#include "loader/native_tls.hpp"
#include "platform/iokit.hpp"
#include "platform/http.hpp"
#include "system/sync.hpp"
#include "system/threads.hpp"
#include <cerrno>
#include <atomic>
#include <bit>
#include <climits>
#include <cstdio>
#include <cstdlib>
#include <cstring>
#include <ctime>
#include <cwchar>
#include <arpa/inet.h>
#include <iconv.h>
#include <net/if.h>
#include <poll.h>
#include <linux/futex.h>
#include <memory>
#include <mutex>
#include <sched.h>
#include <sys/auxv.h>
#include <sys/file.h>
#include <syslog.h>
#include <sys/mman.h>
#include <sys/time.h>
#include <sys/uio.h>
#include <unordered_map>
#include <unistd.h>
#include <vector>

struct mine_resolver_config;
extern "C" void mine_native_chkstk();

namespace mine {
uintptr_t catalog_symbol(const std::string &);
uintptr_t distributed_symbol(const std::string &);
uintptr_t network_state_symbol(const std::string &);
#ifdef MINE_OHOS_COMMONCRYPTO
uintptr_t commoncrypto_symbol(const std::string &);
#endif
#ifdef MINE_OHOS_XAR
uintptr_t xar_symbol(const std::string &);
#endif
uintptr_t mach_statistics_symbol(const std::string &);
#ifdef MINE_HAVE_OHOS_CLIPBOARD
uintptr_t pasteboard_symbol(const std::string &);
#endif
#ifdef MINE_OHOS_FONTS
uintptr_t font_symbol(const std::string &);
#endif
#ifdef MINE_OHOS_WINDOW_CLIENT
uintptr_t window_symbol(const std::string &);
uintptr_t opengl_symbol(const std::string &);
uintptr_t ui_gpu_bridge_symbol(const std::string &);
int wayland_visit_displays(mine_display_visitor, void *);
int wayland_copy_display_uuid(uint32_t, uint8_t *);
uint32_t wayland_find_display_uuid(const uint8_t *);
int wayland_display_mode(uint32_t, mine_display_mode_info *);
int wayland_visit_display_timings(uint32_t, mine_display_timing_visitor, void *);
// Window activation groups are owned by the Harmony compositor.
uint64_t active_workspace_token() { return 0; }
#endif
}

namespace mine::ohos {
uintptr_t nativeJavaScriptExport(std::string_view name);
uintptr_t nativeSoundExport(std::string_view name);
std::optional<uintptr_t> nativeMetalExport(std::string_view);
int nativeResolverSnapshot(mine_resolver_config *);
int nativeNetworkPrimaryIPv4(mine_primary_ipv4 *);
int nativeNetworkPathSnapshot(mine_network_path *, mine_network_interface *, uint32_t);
size_t nativeWifiInterfaces(const char *, mine_wifi_interface *, size_t);
std::optional<uintptr_t> nativeCryptoTrustExport(std::string_view);
std::optional<uintptr_t> nativeCompatExport(std::string_view);
namespace {
template <typename T>
T posixResult(T result) {
    if (result < 0) guest_errno = darwin_errno(errno);
    return result;
}

int *errorAddress() { return &guest_errno; }
void simpleLog(int, const char *facility, const char *message, const char *program) {
    if (!message) return;
    const int saved = errno;
    std::fprintf(stderr, "%s%s%s: %s\n", program ? program : "Mine guest",
                 facility ? "/" : "", facility ? facility : "", message);
    errno = saved;
}
std::mutex logMutex;
std::string logIdentity;

int logFacility(int value) {
    const int facility = value & LOG_FACMASK;
    return ((facility >= (12 << 3) && facility <= (15 << 3)) || facility == (24 << 3))
        ? LOG_DAEMON : facility;
}

void openGuestLog(const char *identity, int options, int facility) try {
    std::lock_guard lock(logMutex);
    std::string next = identity ? identity : "";
    closelog();
    logIdentity.swap(next);
    openlog(identity ? logIdentity.c_str() : nullptr, options, logFacility(facility));
} catch (const std::bad_alloc &) {
    guest_errno = darwin_errno(ENOMEM);
}

void closeGuestLog() {
    std::lock_guard lock(logMutex);
    closelog();
    logIdentity.clear();
}

void guestLogMessage(int priority, const char *message) {
    const int saved = errno;
    std::lock_guard lock(logMutex);
    if (message) syslog(logFacility(priority) | LOG_PRI(priority), "%s", message);
    errno = saved;
}
int secureExecution() {
    static std::atomic<bool> tainted{false};
    if (getauxval(AT_SECURE) || getuid() != geteuid() || getgid() != getegid())
        tainted.store(true, std::memory_order_relaxed);
    return tainted.load(std::memory_order_relaxed);
}
template <typename Parse>
uint64_t numericResult(Parse parse) {
    const int saved = errno;
    errno = 0;
    const uint64_t value = parse();
    if (errno) guest_errno = darwin_errno(errno);
    errno = saved;
    return value;
}
uint64_t parseInteger(const char *text, char **end, int base, int signedValue) {
    return numericResult([&] { return signedValue ? uint64_t(strtol(text, end, base)) : strtoul(text, end, base); });
}
uint64_t parseWideInteger(const wchar_t *text, wchar_t **end, int base, int signedValue) {
    return numericResult([&] { return signedValue ? uint64_t(wcstol(text, end, base)) : wcstoul(text, end, base); });
}
uint64_t parseReal(const void *text, void *end, int wide, int single) {
    return numericResult([&]() -> uint64_t {
        if (wide) {
            const auto *input = static_cast<const wchar_t *>(text);
            auto **tail = static_cast<wchar_t **>(end);
            return single ? std::bit_cast<uint32_t>(wcstof(input, tail)) : std::bit_cast<uint64_t>(wcstod(input, tail));
        }
        const auto *input = static_cast<const char *>(text);
        auto **tail = static_cast<char **>(end);
        return single ? std::bit_cast<uint32_t>(strtof(input, tail)) : std::bit_cast<uint64_t>(strtod(input, tail));
    });
}
iconv_t openConverter(const char *to, const char *from) {
    const auto invalid = reinterpret_cast<iconv_t>(-1);
    if (!to || !from) { guest_errno = darwin_errno(EINVAL); return invalid; }
    const auto handle = iconv_open(*to ? to : "UTF-8", *from ? from : "UTF-8");
    if (handle == invalid) guest_errno = darwin_errno(errno);
    return handle;
}
size_t convertEncoding(iconv_t handle, char **input, size_t *left, char **output, size_t *space) {
    const auto result = iconv(handle, input, left, output, space);
    if (result == size_t(-1)) guest_errno = darwin_errno(errno);
    return result;
}
ssize_t readFile(int fd, void *buffer, size_t length) { return posixResult(read(fd, buffer, length)); }
ssize_t writeFile(int fd, const void *buffer, size_t length) { return posixResult(socket_aware_write(fd, buffer, length)); }
ssize_t readFileAt(int fd, void *buffer, size_t length, off_t offset) {
    return posixResult(pread(fd, buffer, length, offset));
}
ssize_t writeFileAt(int fd, const void *buffer, size_t length, off_t offset) {
    return posixResult(pwrite(fd, buffer, length, offset));
}
int closeFile(int fd) { return posixResult(socket_aware_close(fd)); }
int duplicateFile(int fd) { return posixResult(socket_aware_dup(fd, -1)); }
int duplicateFileTo(int fd, int to) { return posixResult(socket_aware_dup(fd, to)); }
int createPipe(int *fds) { return posixResult(pipe(fds)); }
int fillEntropy(void *data, size_t length) { return posixResult(getentropy(data, length)); }
int truncateFile(int fd, off_t size) { return posixResult(ftruncate(fd, size)); }
int syncFile(int fd) { return posixResult(fsync(fd)); }
off_t seekFile(int fd, off_t offset, int origin) { return posixResult(lseek(fd, offset, origin)); }
int fileIsTerminal(int fd) {
    const int status = isatty(fd);
    if (!status) guest_errno = darwin_errno(errno);
    return status;
}
char *findGuestEnvironment(const char *key, char **environment) {
    if (!environment || !key || !*key || strchr(key, '=')) return nullptr;
    const size_t length = strlen(key);
    for (auto **entry = environment; *entry; ++entry)
        if (strncmp(*entry, key, length) == 0 && (*entry)[length] == '=') return *entry + length + 1;
    return nullptr;
}
std::mutex environmentMutex;
char ***guestEnvironmentSlot = nullptr;
std::vector<char *> guestEnvironmentEntries;
std::unordered_map<std::string, std::unique_ptr<char[]>> ownedGuestVariables;

char *guestGetenv(const char *key, char **environment) {
    std::lock_guard lock(environmentMutex);
    return findGuestEnvironment(key, guestEnvironmentSlot ? *guestEnvironmentSlot : environment);
}

size_t guestEnvironmentSnapshot(char *out, size_t capacity) {
    std::lock_guard lock(environmentMutex);
    return copyEnvironment(guestEnvironmentSlot ? *guestEnvironmentSlot : nullptr, out, capacity);
}

int updateGuestEnvironment(int operation, const char *name, const char *value, int overwrite, char ***slot) try {
    if (!name || !*name || !slot || operation < 0 || operation > 2 || (operation == 0 && !value) ||
        ((operation == 2) != (std::strchr(name, '=') != nullptr))) {
        guest_errno = darwin_errno(EINVAL);
        return -1;
    }
    std::lock_guard lock(environmentMutex);
    guestEnvironmentSlot = slot;
    const std::string variable(name, operation == 2 ? std::strchr(name, '=') - name : std::strlen(name));
    if (variable.empty()) {
        guest_errno = darwin_errno(EINVAL);
        return -1;
    }
    if (operation == 0 && !overwrite && findGuestEnvironment(variable.c_str(), *slot)) return 0;
    std::unique_ptr<char[]> owned;
    char *replacement = nullptr;
    if (operation == 0) {
        const std::string assignment = variable + '=' + value;
        owned = std::make_unique<char[]>(assignment.size() + 1);
        std::memcpy(owned.get(), assignment.c_str(), assignment.size() + 1);
        replacement = owned.get();
    } else if (operation == 2) {
        replacement = const_cast<char *>(name);
    }
    std::vector<char *> next;
    bool found = false;
    for (char **entry = *slot; entry && *entry; ++entry) {
        if (std::strncmp(*entry, variable.c_str(), variable.size()) != 0 || (*entry)[variable.size()] != '=') {
            next.push_back(*entry);
            continue;
        }
        if (!found && replacement) next.push_back(replacement);
        found = true;
    }
    if (!found && replacement) next.push_back(replacement);
    next.push_back(nullptr);
    if (owned) {
        ownedGuestVariables.insert_or_assign(variable, std::move(owned));
    } else if (const auto old = ownedGuestVariables.find(variable);
               old != ownedGuestVariables.end() && old->second.get() != replacement) {
        ownedGuestVariables.erase(old);
    }
    guestEnvironmentEntries = std::move(next);
    *slot = guestEnvironmentEntries.data();
    // Calendar calls use the native libc's per-process timezone.
    if (variable == "TZ") {
        const char *zone = findGuestEnvironment("TZ", *slot);
        if (zone) setenv("TZ", zone, 1);
        else unsetenv("TZ");
    }
    return 0;
} catch (const std::bad_alloc &) {
    guest_errno = darwin_errno(ENOMEM);
    return -1;
}
void guestTimezone(long *secondsWest, int *daylightSaving, char **names) {
    std::lock_guard lock(environmentMutex);
    tzset();
    *secondsWest = timezone;
    *daylightSaving = daylight;
    names[0] = tzname[0];
    names[1] = tzname[1];
}
uintptr_t authenticateCallback(uintptr_t entry) { return entry; } // The loader accepts ARM64, excluding arm64e.
int condition(int operation, void *object, void *mutex, long seconds, long nanoseconds) {
    return host_arm_cond(operation, object, mutex, seconds, nanoseconds, nullptr, GuestThreads::threadIdentity());
}
int waitLock(uint32_t *word, uint32_t expected) {
    const int result = dispatch_bridge::host_dispatch_futex(word, FUTEX_WAIT_PRIVATE, expected, nullptr, nullptr, 0);
    return result < 0 && errno != EAGAIN && errno != EINTR ? guest_errno : 0;
}
int wakeLock(uint32_t *word, int count) {
    return dispatch_bridge::host_dispatch_futex(word, FUTEX_WAKE_PRIVATE, count, nullptr, nullptr, 0) < 0
        ? guest_errno : 0;
}
int yieldThread() { return posixResult(sched_yield()); }
int sleepThread(const timespec *requested, timespec *remaining) {
    return posixResult(nanosleep(requested, remaining));
}
struct DarwinTimeval { int64_t seconds; int32_t micros, padding; };
int systemTime(DarwinTimeval *out, struct timezone *zone) {
    timeval value{};
    const int result = posixResult(gettimeofday(&value, zone));
    if (result == 0 && out) *out = {value.tv_sec, int32_t(value.tv_usec), 0};
    return result;
}

void *mapGuestMemory(void *hint, size_t size, int protection, int flags, int fd, int64_t offset) {
    if (protection & VM_PROT_EXECUTE) {
        guest_errno = darwin_errno(EACCES);
        return MAP_FAILED;
    }
    return map_translated_posix(hint, size, protection, flags, fd, offset);
}
int protectGuestMemory(void *address, size_t size, int protection) {
    if (protection & VM_PROT_EXECUTE) {
        guest_errno = darwin_errno(EACCES);
        return -1;
    }
    return protect_translated_posix(address, size, protection);
}
int machProtect(task_t task, vm_address_t address, vm_size_t size, boolean_t maximum,
                vm_prot_t protection) {
    if (size && (protection & VM_PROT_EXECUTE)) return KERN_PROTECTION_FAILURE;
    return protect_guest_vm(task, address, size, maximum, protection);
}
static kern_return_t machRemap(task_t task, vm_address_t *target, vm_size_t size, vm_address_t mask,
                               int flags, task_t sourceTask, vm_address_t source, boolean_t copy,
                               vm_prot_t *current, vm_prot_t *maximum, vm_inherit_t inheritance) {
    return remap_guest_vm(task, target, size, mask, flags, sourceTask, source, copy,
                          current, maximum, inheritance, PAGE_SIZE);
}
int machDrop(task_t task, mach_port_t port) {
    if (task != current_task_port) return KERN_INVALID_TASK;
    return ipc_name(port) ? ipc_drop_send(port) : GuestThreads::dropPort(port);
}
int machType(task_t task, mach_port_t name, mach_port_type_t *type) {
    if (task != current_task_port) return KERN_INVALID_TASK;
    if (!type) return KERN_INVALID_ARGUMENT;
    return ipc_name(name) ? ipc_type(name, type) : GuestThreads::portType(name, type);
}
int machRefs(task_t task, mach_port_t name, mach_port_right_t right, mach_port_urefs_t *refs) {
    if (task != current_task_port) return KERN_INVALID_TASK;
    if (!refs) return KERN_INVALID_ARGUMENT;
    if (right >= MACH_PORT_RIGHT_NUMBER) return KERN_INVALID_VALUE;
    return ipc_name(name) ? ipc_refs(name, right, refs) : GuestThreads::portRefs(name, right, refs);
}
int machObjectType(task_t task, mach_port_t name, ipc_info_object_type_t *type) {
    if (task != current_task_port) return KERN_INVALID_TASK;
    if (!type) return KERN_INVALID_ARGUMENT;
    return ipc_name(name) ? ipc_port_object_type(name, type) : GuestThreads::portObjectType(name, type);
}
kern_return_t taskInfo(task_t task, task_flavor_t flavor, task_info_t out, mach_msg_type_number_t *count) {
    using Info = kern_return_t (*)(task_t, task_flavor_t, task_info_t, mach_msg_type_number_t *);
    static const auto info = reinterpret_cast<Info>(mach_statistics_symbol("_mine_host_task_info"));
    auto result = info(task, flavor, out, count);
    if (result == KERN_SUCCESS && flavor == TASK_VM_INFO)
        reinterpret_cast<task_vm_info_data_t *>(out)->page_size = PAGE_SIZE;
    return result;
}
kern_return_t hostInfo(host_t host, host_flavor_t flavor, host_info_t out, mach_msg_type_number_t *count) {
    using Info = kern_return_t (*)(host_t, host_flavor_t, host_info_t, mach_msg_type_number_t *,
                                   cpu_type_t, cpu_subtype_t);
    static const auto info = reinterpret_cast<Info>(mach_statistics_symbol("_mine_host_host_info"));
    return info(host, flavor, out, count, CPU_TYPE_ARM64, CPU_SUBTYPE_ARM64_ALL);
}
kern_return_t hostPageSize(host_t host, vm_size_t *out) {
    if (!guest_host_port_valid(host)) return KERN_INVALID_HOST;
    if (!out) return KERN_INVALID_ARGUMENT;
    *out = PAGE_SIZE;
    return KERN_SUCCESS;
}
kern_return_t hostStatistics(host_t host, host_flavor_t flavor, host_info_t out,
                             mach_msg_type_number_t *count, unsigned wide) {
    using Stats = kern_return_t (*)(host_t, host_flavor_t, host_info_t, mach_msg_type_number_t *, uint64_t, bool);
    static const auto stats = reinterpret_cast<Stats>(
        mach_statistics_symbol("_mine_host_host_statistics_for_page_size"));
    return stats(host, flavor, out, count, PAGE_SIZE, wide);
}
int32_t requestSecret(const uint8_t *, uint64_t, uint64_t *lease, uint64_t *size) {
    if (lease) *lease = 0;
    if (size) *size = 0;
    // This host has no SecItem storage provider.
    return lease && size ? MINE_SECRET_UNAVAILABLE : MINE_SECRET_PARAM;
}
int solveLayoutEquations(size_t variables, const layout::EquationView *rows, size_t rowCount,
                         const layout::Term *terms, size_t termCount, double *output) {
    if (variables > PTRDIFF_MAX / sizeof(double) || (variables && !output) ||
        (rowCount && !rows) || (termCount && !terms)) return -1;
    try {
        layout::System system(variables, {}, {});
        for (const auto &term : std::span(terms, termCount))
            if (term.variable >= variables) return -1;
        for (const auto &row : std::span(rows, rowCount)) {
            if (row.first > termCount || row.count > termCount - row.first ||
                row.relation < -1 || row.relation > 1 ||
                (row.priority < 1000 ? row.error >= variables : row.error != SIZE_MAX)) return -1;
            layout::Terms coefficients;
            if (row.count) coefficients.assign(terms + row.first, terms + row.first + row.count);
            system.addBounds({std::move(coefficients), int(row.relation), row.constant, row.priority}, row.error);
        }
        layout::Row values;
        if (!system.solveLocal(values)) return 0;
        if (!values.empty()) std::copy(values.begin(), values.end(), output);
        return 1;
    } catch (const std::bad_alloc &) { return -1; }
}
void invalidateCache(char *address, size_t length) {
    if (length && uintptr_t(address) <= UINTPTR_MAX - length)
        __builtin___clear_cache(address, address + length);
}
#ifdef MINE_OHOS_FONTS
template <bool Register>
int32_t updateGuestFont(const char *path) {
    if (!path || path[0] != '/') return MINE_FONT_REGISTER_PATH;
    NamespacePath mapped(path, AT_FDCWD, true, guestFileRoot());
    if (mapped.error() == EACCES || mapped.error() == EPERM) return MINE_FONT_REGISTER_NO_PERMISSION;
    if (mapped.error() == ENOENT || mapped.error() == ENOTDIR)
        return Register ? MINE_FONT_REGISTER_NOT_FOUND : MINE_FONT_REGISTER_NOT_REGISTERED;
    if (mapped.error()) return MINE_FONT_REGISTER_PATH;
    using Update = int32_t (*)(const char *);
    static const auto update = reinterpret_cast<Update>(font_symbol(Register ?
        "_mine_host_font_register_file" : "_mine_host_font_unregister_file"));
    return update ? update(mapped.get()) : MINE_FONT_REGISTER_FAILED;
}

int guestFontFileFixedPitch(const char *path, int64_t index) {
    NamespacePath mapped(path, AT_FDCWD, true, guestFileRoot());
    if (mapped.error()) return -1;
    using Read = int (*)(const char *, int64_t);
    static const auto read = reinterpret_cast<Read>(font_symbol("_mine_host_font_file_fixed_pitch"));
    return read ? read(mapped.get(), index) : -1;
}
#endif
}

std::optional<uintptr_t> nativeHostExport(std::string_view name) {
#ifdef MINE_OHOS_XAR
    if (name.starts_with("_mine_host_xar_"))
        if (auto address = xar_symbol(std::string(name))) return address;
#endif
    constexpr std::string_view jscPrefix = "_mine_host_jsc_";
    if (name.starts_with(jscPrefix)) {
        if (const auto address = nativeJavaScriptExport(name.substr(jscPrefix.size()))) return address;
        if (const auto fallback = nativeCompatExport(name)) return fallback;
        return std::nullopt;
    }
    if (name == "_mine_host_wifi_interfaces") return uintptr_t(&nativeWifiInterfaces);
#ifdef MINE_OHOS_COMMONCRYPTO
    if (name.starts_with("_mine_host_arm64_cc_") || name.starts_with("_mine_host_arm64_digest_"))
        if (auto address = commoncrypto_symbol("_mine_host_" + std::string(name.substr(17)))) return address;
#endif
    if (const auto cryptoTrust = nativeCryptoTrustExport(name)) return cryptoTrust;
    if (name == "__tlv_bootstrap") return uintptr_t(&mine_tlv_thunk);
    if (name == "_mine_host_arm64_chkstk") return uintptr_t(&mine_native_chkstk);
    if (name == "_mine_host_getmntinfo") return nativeFileExport("getmntinfo");
    if (name == "_mine_host_secret_request") return uintptr_t(&requestSecret);
    if (name == "_mine_host_secret_copy_result")
        return uintptr_t(+[](uint64_t, uint8_t *, uint64_t) -> int32_t { return MINE_SECRET_PARAM; });
    if (name == "_mine_host_secret_release_result") return uintptr_t(+[](uint64_t) {});
    if (name.starts_with("_mine_host_fsevents_"))
        if (auto address = dispatch_resource_symbol(std::string(name))) return address;
#ifdef MINE_OHOS_FONTS
    if (name == "_mine_host_font_register_file") return uintptr_t(&updateGuestFont<true>);
    if (name == "_mine_host_font_unregister_file") return uintptr_t(&updateGuestFont<false>);
    if (name == "_mine_host_font_file_fixed_pitch") return uintptr_t(&guestFontFileFixedPitch);
#endif
    if (auto address = nativeMetalExport(name)) return address;
#ifdef MINE_OHOS_WINDOW_CLIENT
    if (name.starts_with("_mine_host_cgl_") || name.starts_with("_mine_host_gl_") || name == "_mine_host_glu_proc")
        if (const auto address = opengl_symbol(std::string(name))) return address;
    if (name == "_mine_host_arm64_cgl_video_stats") return opengl_symbol("_mine_host_cgl_video_stats");
    if (name == "_mine_host_arm64_visit_displays") return uintptr_t(&wayland_visit_displays);
    if (name == "_mine_host_arm64_copy_display_uuid") return uintptr_t(&wayland_copy_display_uuid);
    if (name == "_mine_host_arm64_find_display_uuid") return uintptr_t(&wayland_find_display_uuid);
    if (name == "_mine_host_arm64_get_display_mode") return uintptr_t(&wayland_display_mode);
    if (name == "_mine_host_arm64_visit_display_timings") return uintptr_t(&wayland_visit_display_timings);
    constexpr std::string_view guestUi = "_mine_host_arm64_ui_gpu_";
    if (name.starts_with(guestUi))
        if (auto address = ui_gpu_bridge_symbol("_mine_host_ui_gpu_" + std::string(name.substr(guestUi.size()))))
            return address;
    if (name.starts_with("_mine_host_window_")) {
        if (const auto address = window_symbol(std::string(name))) return address;
    }
    if (name.starts_with("_mine_host_arm64_window_")) {
        if (const auto address = window_symbol("_mine_host_" + std::string(name.substr(17)))) return address;
    }
    constexpr std::string_view nativeArmHost = "_mine_host_arm64_";
    if (name.starts_with("_mine_host_arm64_cgl_") || name.starts_with("_mine_host_arm64_gl_") ||
        name == "_mine_host_arm64_glu_proc") {
        if (const auto address = opengl_symbol("_mine_host_" + std::string(name.substr(nativeArmHost.size()))))
            return address;
    }
#endif
    constexpr std::string_view prefix = "_mine_host_arm64_";
    if (!name.starts_with(prefix)) return nativeCompatExport(name);
    const auto suffix = name.substr(prefix.size());
    if (suffix == "catopen" || suffix == "catgets" || suffix == "catclose")
        return catalog_symbol("_mine_host_" + std::string(suffix));
    if (suffix == "network_select" || suffix == "network_setpriority")
        return network_state_symbol("_mine_host_" + std::string(suffix));
    if (suffix.starts_with("sound_")) {
        if (const auto address = nativeSoundExport(suffix.substr(6))) return address;
    }
#ifdef MINE_HAVE_OHOS_CLIPBOARD
    if (suffix.starts_with("clipboard_"))
        if (const auto address = pasteboard_symbol("_mine_host_" + std::string(suffix))) return address;
#endif
    if (suffix.starts_with("distributed_"))
        return distributed_symbol("_mine_host_" + std::string(suffix));
#ifdef MINE_OHOS_FONTS
    if (suffix.starts_with("font_"))
        if (const auto address = font_symbol("_mine_host_" + std::string(suffix))) return address;
#endif
    if (suffix == "kqueue" || suffix == "kevent" || suffix == "kevent64")
        return kqueue_symbol("_mine_host_" + std::string(suffix));
    const struct { std::string_view name; uintptr_t address; } static exports[] = {
        {"error", uintptr_t(&errorAddress)},
        {"issetugid", uintptr_t(&secureExecution)},
        {"abort", uintptr_t(&std::abort)},
        {"simple_log", uintptr_t(&simpleLog)},
        {"openlog", uintptr_t(&openGuestLog)},
        {"closelog", uintptr_t(&closeGuestLog)},
        {"setlogmask", uintptr_t(&setlogmask)},
        {"syslog", uintptr_t(&guestLogMessage)},
        {"alarm", uintptr_t(&alarm)},
        {"authenticate_callback", uintptr_t(&authenticateCallback)},
        {"getenv", uintptr_t(&guestGetenv)},
        {"environment", uintptr_t(&updateGuestEnvironment)},
        {"task_environment", uintptr_t(&guestEnvironmentSnapshot)},
        {"timezone", uintptr_t(&guestTimezone)},
        {"iconv_open", uintptr_t(&openConverter)},
        {"iconv", uintptr_t(&convertEncoding)},
        {"iconv_close", uintptr_t(+[](iconv_t handle) { return posixResult(iconv_close(handle)); })},
        {"locale_printf_check", uintptr_t(&guest_locale_printf_check)},
        {"parse_integer", uintptr_t(&parseInteger)},
        {"parse_wide_integer", uintptr_t(&parseWideInteger)},
        {"parse_real", uintptr_t(&parseReal)},
        {"localeconv", uintptr_t(&copy_guest_locale_conventions)},
        {"locale_integer", uintptr_t(+[](const char *text, char **end, int base, void *locale, int isSigned) -> uint64_t {
            if (isSigned) {
                using Parse = long (*)(const char *, char **, int, void *);
                static const auto parse = reinterpret_cast<Parse>(character_symbol("_mine_host_strtol"));
                return uint64_t(parse(text, end, base, locale));
            }
            using Parse = unsigned long (*)(const char *, char **, int, void *);
            static const auto parse = reinterpret_cast<Parse>(character_symbol("_mine_host_strtoul"));
            return parse(text, end, base, locale);
        })},
        {"strtof_l", uintptr_t(+[](const char *text, char **end, void *locale) {
            using Parse = float (*)(const char *, char **, void *);
            static const auto parse = reinterpret_cast<Parse>(character_symbol("_mine_host_strtof"));
            return std::bit_cast<uint32_t>(parse(text, end, locale));
        })},
        {"strtod_l", uintptr_t(+[](const char *text, char **end, void *locale) {
            return std::bit_cast<uint64_t>(guest_strtod_l(text, end, locale));
        })},
        {"getpid", uintptr_t(&getpid)},
        {"proc_pid_rusage", uintptr_t(&snapshot_self_rusage)},
        {"gethostname", uintptr_t(+[](char *out, size_t size) { return posixResult(gethostname(out, size)); })},
        {"resolver_snapshot", uintptr_t(&nativeResolverSnapshot)},
        {"hardware_value", uintptr_t(&host_hardware_value)},
        {"task_physical_memory", uintptr_t(&host_physical_memory)},
        {"identity", uintptr_t(&copy_guest_identity)},
        {"kernel_uname", kernel_identity_symbol("_mine_host_kernel_uname")},
        // An isolated NCP exposes a single sandbox volume and no space or
        // power event provider. Cocoa accepts an absent monitor.
        {"workspace_monitor_open", uintptr_t(+[]() -> uintptr_t { return 0; })},
        {"workspace_monitor_poll", uintptr_t(+[](uintptr_t) -> unsigned { return 0; })},
        {"workspace_monitor_take_unmount", uintptr_t(+[](uintptr_t, char **, char **) { return -1; })},
        {"workspace_monitor_close", uintptr_t(+[](uintptr_t) {})},
        {"workspace_spaces_open", uintptr_t(+[]() -> uintptr_t { return 0; })},
        {"workspace_icon", uintptr_t(+[](const char *, int, void **png, size_t *length) {
            if (!png || !length) return darwin_errno(EINVAL);
            *png = nullptr;
            *length = 0;
            return darwin_errno(ENOTSUP);
        })},
        // AppKit keeps the status item locally when the host has no presenter.
        {"status_open", uintptr_t(+[]() -> void * { return nullptr; })},
        {"status_update", uintptr_t(+[](void *, const void *, size_t) { return -1; })},
        {"status_event", uintptr_t(+[](void *, int64_t *) { return -1; })},
        {"status_event_fd", uintptr_t(+[](void *) { return -1; })},
        {"status_close", uintptr_t(+[](void *) {})},
        {"workspace_open", uintptr_t(+[](const char *) {
            guest_errno = darwin_errno(ENOTSUP);
            return -1;
        })},
        // Dynamic browser sessions are unavailable until an ArkWeb transport is attached.
        {"web_session_open", uintptr_t(+[](int, int, const char *, uint32_t, int32_t *) {
            guest_errno = darwin_errno(ENOTSUP);
            return -1;
        })},
        {"lock_wait", uintptr_t(&waitLock)},
        {"lock_wake", uintptr_t(+[](uint32_t *word) { return wakeLock(word, 1); })},
        {"lock_wake_all", uintptr_t(+[](uint32_t *word) { return wakeLock(word, INT_MAX); })},
        {"getppid", uintptr_t(&getppid)},
        {"getuid", uintptr_t(&getuid)},
        {"geteuid", uintptr_t(&geteuid)},
        {"getgid", uintptr_t(&getgid)},
        {"getegid", uintptr_t(&getegid)},
        {"getpasswd_r", uintptr_t(&guest_getpasswd_r)},
        {"getpwent", uintptr_t(&guest_copy_next_passwd)},
        {"setpwent", uintptr_t(&guest_setpwent)},
        {"endpwent", uintptr_t(&guest_endpwent)},
        {"getgroup_r", uintptr_t(&guest_getgroup_r)},
        {"getgrent_r", uintptr_t(&guest_getgrent_r)},
        {"setgrent", uintptr_t(&guest_setgrent)},
        {"endgrent", uintptr_t(&guest_endgrent)},
        {"read", uintptr_t(&readFile)},
        {"write", uintptr_t(&writeFile)},
        {"readv", uintptr_t(+[](int fd, const iovec *entries, int count) { return posixResult(readv(fd, entries, count)); })},
        {"writev", uintptr_t(+[](int fd, const iovec *entries, int count) { return posixResult(socket_aware_writev(fd, entries, count)); })},
        {"guarded_close_np", uintptr_t(+[](int fd, const uint64_t *guard) {
            return posixResult(guarded_close(fd, guard));
        })},
        {"change_fdguard_np", uintptr_t(+[](int fd, const uint64_t *oldGuard, unsigned oldFlags,
                                            const uint64_t *newGuard, unsigned newFlags, int *fdFlags) {
            return posixResult(change_fdguard(fd, oldGuard, oldFlags, newGuard, newFlags, fdFlags));
        })},
        {"if_nametoindex", uintptr_t(&if_nametoindex)},
        {"if_indextoname", uintptr_t(&if_indextoname)},
        {"ifaddrs_create", uintptr_t(&guest_ifaddrs_create)},
        {"ifaddrs_copy", uintptr_t(&guest_ifaddrs_copy)},
        {"ifaddrs_release", uintptr_t(&guest_ifaddrs_release)},
        {"ptsname_r", uintptr_t(+[](int fd, char *buffer, size_t size) {
            // ptsname_r returns an errno value instead of setting the guest slot.
            return darwin_errno(ptsname_r(fd, buffer, size));
        })},
        {"inet_pton", uintptr_t(&guest_inet_pton)},
        {"inet_addr", uintptr_t(&inet_addr)},
        {"inet_aton", uintptr_t(&inet_aton)},
        {"poll", uintptr_t(+[](pollfd *entries, uint32_t count, int timeout) { return posixResult(poll(entries, count, timeout)); })},
        {"pread", uintptr_t(&readFileAt)},
        {"pwrite", uintptr_t(&writeFileAt)},
        {"close", uintptr_t(&closeFile)},
        {"dup", uintptr_t(&duplicateFile)},
        {"dup2", uintptr_t(&duplicateFileTo)},
        {"pipe", uintptr_t(&createPipe)},
        {"entropy", uintptr_t(&fillEntropy)},
        {"random_buf", uintptr_t(&arc4random_buf)},
        {"ftruncate", uintptr_t(&truncateFile)},
        {"fsync", uintptr_t(&syncFile)},
        {"flock", uintptr_t(+[](int fd, int operation) { return posixResult(flock(fd, operation)); })},
        {"lseek", uintptr_t(&seekFile)},
        {"isatty", uintptr_t(&fileIsTerminal)},
        {"sysconf", uintptr_t(&guest_sysconf)},
        {"memcpy", uintptr_t(&memcpy)},
        {"memmove", uintptr_t(&memmove)},
        {"memset", uintptr_t(&memset)},
        {"memcmp", uintptr_t(&memcmp)},
        {"strlen", uintptr_t(&strlen)},
        {"malloc", uintptr_t(&guest_malloc)},
        {"calloc", uintptr_t(&guest_calloc)},
        {"realloc", uintptr_t(&guest_realloc)},
        {"free", uintptr_t(&guest_free)},
        {"posix_memalign", uintptr_t(&guest_posix_memalign)},
        {"malloc_size", uintptr_t(&guest_allocation_size)},
        {"malloc_good_size", uintptr_t(&guest_good_size)},
        {"purgeable_allocate", uintptr_t(&guest_arm64_purgeable_allocate)},
        {"purgeable_size", uintptr_t(&guest_arm64_purgeable_size)},
        {"purgeable_statistics", uintptr_t(&guest_arm64_purgeable_statistics)},
        {"purgeable_pressure_relief", uintptr_t(&guest_purgeable_pressure_relief)},
        {"heap_statistics", uintptr_t(&guest_allocation_statistics)},
        {"mutex", uintptr_t(&host_mutex)},
        {"mutexattr_protocol", uintptr_t(&host_mutexattr_protocol)},
        {"mutex_init_protocol", uintptr_t(&host_mutex_init_protocol)},
        {"cond", uintptr_t(&condition)},
        {"rwlock", uintptr_t(&host_rwlock)},
        {"clock", uintptr_t(&host_clock)},
        {"nanosleep", uintptr_t(&sleepThread)},
        {"gettimeofday", uintptr_t(&systemTime)},
        {"time", uintptr_t(+[](time_t *out) { return posixResult(std::time(out)); })},
        {"calendar", uintptr_t(&arm64_calendar)},
        {"make_time", uintptr_t(&arm64_make_time)},
        {"sched_yield", uintptr_t(&yieldThread)},
        {"resource_limit", uintptr_t(&host_resource_limit)},
        {"getrusage", uintptr_t(&host_getrusage)},
        {"network_primary_ipv4", uintptr_t(&nativeNetworkPrimaryIPv4)},
        {"network_path_snapshot", uintptr_t(&nativeNetworkPathSnapshot)},
        {"network_events_open", uintptr_t(&openNetworkEvents)},
        {"network_events_drain", uintptr_t(&drainNetworkEvents)},
        {"posix_map", uintptr_t(&mapGuestMemory)},
        {"posix_unmap", uintptr_t(&unmap_translated_posix)},
        {"posix_protect", uintptr_t(&protectGuestMemory)},
        {"posix_sync", uintptr_t(&sync_translated_posix)},
        {"mincore", uintptr_t(&guest_memory_residency)},
        {"vm_allocate", uintptr_t(&allocate_translated_vm)},
        {"vm_deallocate", uintptr_t(&deallocate_guest_vm)},
        {"vm_protect", uintptr_t(&machProtect)},
        {"make_memory_entry", uintptr_t(+[](task_t task, uint64_t *size, uint64_t offset, vm_prot_t access,
                                             mach_port_t *handle, mach_port_t parent) {
            if (access & VM_PROT_EXECUTE) return KERN_PROTECTION_FAILURE;
            return make_memory_entry(task, size, offset, access, handle, parent, PAGE_SIZE);
        })},
        {"map_memory_entry", uintptr_t(+[](task_t task, uintptr_t *address, uintptr_t size, uintptr_t mask,
                                            int flags, mach_port_t handle, uint64_t offset, boolean_t copy,
                                            vm_prot_t current, vm_prot_t maximum, vm_inherit_t inheritance) {
            if ((current | maximum) & VM_PROT_EXECUTE) return KERN_PROTECTION_FAILURE;
            return map_memory_entry(task, address, size, mask, flags, handle, offset, copy,
                                    current, maximum, inheritance, PAGE_SIZE);
        })},
        {"vm_remap", uintptr_t(&machRemap)},
        {"vm_purgable_control", uintptr_t(&control_guest_purgeable)},
        {"task_info", uintptr_t(&taskInfo)},
        {"host_info", uintptr_t(&hostInfo)},
        {"host_page_size", uintptr_t(&hostPageSize)},
        {"host_statistics", uintptr_t(&hostStatistics)},
        {"icache_invalidate", uintptr_t(&invalidateCache)},
        {"mach_port_type", uintptr_t(&machType)},
        {"mach_port_object_type", uintptr_t(&machObjectType)},
        {"mach_port_get_set_status", uintptr_t(+[](task_t task, mach_port_name_t name,
                mach_port_name_array_t *members, mach_msg_type_number_t *count) {
            return ipc_get_port_set_status(task, name, members, count, true);
        })},
        {"mach_port_get_refs", uintptr_t(&machRefs)},
        {"mach_port_deallocate", uintptr_t(&machDrop)},
        {"layout_equations", uintptr_t(&solveLayoutEquations)},
        {"spelling", uintptr_t(+[](unsigned operation, const char *, const char *, char *, uint32_t) {
            // No system dictionary provider is installed in the native child.
            return operation == MINE_SPELL_HAS_DICTIONARY ? 0 : -ENODEV;
        })},
        {"stdio_init", uintptr_t(&attach_standard_streams)},
        {"fread", uintptr_t(&read_stream)},
        {"fwrite", uintptr_t(&write_stream)},
        {"fcharacter", uintptr_t(&stream_character)},
        {"wide_stream", uintptr_t(&stream_wide_character)},
        {"tlv", uintptr_t(&mine_tlv_thunk)},
    };
    for (const auto &entry : exports)
        if (entry.name == suffix) return entry.address;
    if (suffix == "madvise" || suffix == "mlock" || suffix == "vm_region" || suffix == "vm_region_recurse")
        return vm_symbol("_mine_host_" + std::string(suffix));
    if (suffix == "classify" || suffix == "case" || suffix == "wcwidth" ||
        suffix == "strcoll" || suffix == "wcscoll" || suffix == "strxfrm" ||
        suffix == "wcsxfrm" || suffix == "text_language")
        if (auto address = character_symbol("_mine_host_" + std::string(suffix))) return address;
    if (auto address = locale_symbol("_mine_host_" + std::string(suffix))) return address;
    if (auto address = multibyte_symbol("_mine_host_" + std::string(suffix))) return address;
    if (suffix == "strftime" || suffix == "wcsftime" || suffix == "strptime" || suffix == "clock_ticks")
        if (auto address = calendar_symbol("_mine_host_" + std::string(suffix))) return address;
    if (suffix == "fopen" || suffix == "fmemopen" || suffix == "fclose" || suffix == "freopen" ||
        suffix == "fflush" || suffix == "fstatus" || suffix == "fposition" || suffix == "fbuffer")
        if (auto address = stream_symbol("_mine_host_" + std::string(suffix))) return address;
    if (suffix.starts_with("dispatch_"))
        if (auto address = dispatch_backend_symbol("_mine_host_" + std::string(suffix))) return address;
    if (suffix.starts_with("dispatch_resource_"))
        if (auto address = dispatch_resource_symbol("_mine_host_" + std::string(suffix))) return address;
    if (suffix.starts_with("iokit_"))
        if (auto address = iokit_symbol("_mine_host_" + std::string(suffix))) return address;
    if (suffix == "signal_action_authenticated") return signal_symbol("_mine_host_signal_action");
    if (suffix.starts_with("signal_") && suffix != "signal_mask")
        if (auto address = signal_symbol("_mine_host_" + std::string(suffix))) return address;
    if (auto address = socket_symbol("_mine_host_" + std::string(suffix))) return address;
    if (suffix == "getsockopt") return uintptr_t(&dispatch_bridge::host_getsockopt);
    if (suffix.starts_with("http_"))
        if (auto address = http_symbol("_mine_host_" + std::string(suffix))) return address;
    if (suffix.starts_with("mach_port_") || suffix == "mach_msg" ||
        suffix.starts_with("semaphore_") || suffix.starts_with("dispatch_mach_") ||
        suffix == "bootstrap_service" || suffix.starts_with("fileport_")) {
        if (auto address = ipc_symbol("_mine_host_" + std::string(suffix))) return address;
    }
    if (auto file = nativeFileExport(suffix)) return file;
    if (auto thread = nativeThreadExport(name)) return thread;
    return nativeCompatExport(name);
}
std::optional<std::string> guestEnvironmentValue(const char *name) {
    std::lock_guard lock(environmentMutex);
    if (auto *value = findGuestEnvironment(name, guestEnvironmentSlot ? *guestEnvironmentSlot : nullptr))
        return std::string(value);
    return std::nullopt;
}
void setGuestEnvironmentSlot(char ***slot) {
    std::lock_guard lock(environmentMutex);
    guestEnvironmentSlot = slot;
}
} // namespace mine::ohos
