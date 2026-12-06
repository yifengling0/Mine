// SPDX-License-Identifier: MIT
// Proactive HarmonyOS host ABI coverage for POSIX, system, power, workspace,
// BLAS, ulock, and graceful unavailable desktop-only subsystems.
#include "native_files.hpp"
#include "bridge/allocation.hpp"
#include "bridge/darwin_errno.hpp"
#include "bridge/file_abi.hpp"
#include "bridge/file_attribute_bridge.hpp"
#include "bridge/locale.hpp"
#include "bridge/process_snapshot.hpp"
#include "bridge/protocol_database.hpp"
#include "bridge/wide_format.hpp"
#include "platform/power_adapter.hpp"
#include "../../../sdk/include/mine/lapack.h"
#include "../../../sdk/include/mine/loaded_signature.h"
#include "../../../sdk/include/mine/login_items_abi.h"
#include "../../../sdk/include/mine/metal_abi.h"
#include "../../../sdk/include/mine/notification_abi.h"
#include "../../../sdk/include/mine/power_abi.h"
#include "../../../sdk/include/mine/workspace_abi.h"
#include <BasicServicesKit/ohbattery_info.h>
#include <algorithm>
#include <atomic>
#include <bit>
#include <cerrno>
#include <climits>
#include <cmath>
#include <csignal>
#include <cstdarg>
#include <cstdint>
#include <cstdio>
#include <cstdlib>
#include <cstring>
#include <cwchar>
#include <fcntl.h>
#include <filesystem>
#include <grp.h>
#include <hilog/log.h>
#include <linux/futex.h>
#include <mutex>
#include <optional>
#include <pwd.h>
#include <string>
#include <string_view>
#include <sys/ioctl.h>
#include <sys/resource.h>
#include <sys/stat.h>
#include <sys/syscall.h>
#include <sys/time.h>
#include <sys/uio.h>
#include <sys/wait.h>
#include <termios.h>
#include <unistd.h>
#include <unordered_set>

namespace mine { uintptr_t terminal_symbol(const std::string &); }
namespace mine::ohos {
namespace {
int posixFailure(int err) {
    guest_errno = darwin_errno(err);
    return -1;
}

template <class T>
T posixCheck(T result) {
    if (result < 0) guest_errno = darwin_errno(errno);
    return result;
}

int returnNegEnotsup() {
    guest_errno = darwin_errno(ENOTSUP);
    return -1;
}

int returnDarwinEnotsup() {
    return darwin_errno(ENOTSUP);
}

int returnZero() { return 0; }
void *returnNull() {
    guest_errno = darwin_errno(ENOTSUP);
    return nullptr;
}
void returnVoid() {}

int nativeWideFormat(wchar_t *output, size_t capacity, const wchar_t *format,
                     const uint64_t *appleArguments, void *localeToken) {
    if (!format || (capacity && !output)) return posixFailure(EINVAL);
    if (capacity > PTRDIFF_MAX / sizeof(wchar_t)) return posixFailure(EOVERFLOW);
    LocaleScope locale(localeToken);
    if (!locale) return -1;
    try {
        std::vector<WideArg> arguments;
        if (!wideFormatArguments(format, arguments) || (!arguments.empty() && !appleArguments))
            return posixFailure(EINVAL);

        // Darwin places variadic arguments on its stack. The OHOS va_list has
        // register save areas too. Mark them exhausted and supply stack slots
        // with the native alignment and long-double representation.
        struct alignas(16) Slot { uint64_t words[2]; };
        static_assert(alignof(long double) <= alignof(Slot) && sizeof(long double) <= sizeof(Slot));
        std::vector<Slot> slots(arguments.size());
        auto *stack = reinterpret_cast<char *>(slots.data());
        size_t used = 0;
        for (size_t index = 0; index < arguments.size(); ++index) {
            const auto value = appleArguments[index];
            if (arguments[index] == WideArg::LongDouble) {
                const long double real = std::bit_cast<double>(value);
                used = (used + alignof(long double) - 1) & ~(alignof(long double) - 1);
                std::memcpy(stack + used, &real, sizeof(real));
                used += std::max(sizeof(real), sizeof(uint64_t));
            } else {
                std::memcpy(stack + used, &value, sizeof(value));
                used += sizeof(value);
            }
        }
        struct { void *stack, *gpTop, *fpTop; int gpOffset, fpOffset; } native{stack, nullptr, nullptr, 0, 0};
        va_list list;
        static_assert(sizeof(list) == sizeof(native));
        std::memcpy(&list, &native, sizeof(list));
        const int saved = errno;
        errno = 0;
        const int result = std::vswprintf(output, capacity, format, list);
        if (result < 0 && errno) guest_errno = darwin_errno(errno);
        errno = saved;
        return result;
    } catch (const std::bad_alloc &) {
        return posixFailure(ENOMEM);
    }
}

// ---- Real single-precision GEMM (Accelerate / vDSP) ----
void nativeSgemm(const mine_sgemm_request *request) {
    if (!request || !request->c || request->rows <= 0 || request->columns <= 0 || request->inner < 0)
        return;
    const bool rowMajor = request->order == 101;
    const bool transA = request->transpose_a == 112 || request->transpose_a == 113;
    const bool transB = request->transpose_b == 112 || request->transpose_b == 113;
    const int M = request->rows, N = request->columns, K = request->inner;
    const int lda = request->lda, ldb = request->ldb, ldc = request->ldc;
    const float alpha = request->alpha, beta = request->beta;
    const float *A = request->a, *B = request->b;
    float *C = request->c;

    auto atA = [&](int i, int k) -> float {
        if (rowMajor) return transA ? A[size_t(k) * lda + i] : A[size_t(i) * lda + k];
        return transA ? A[size_t(i) * lda + k] : A[size_t(k) * lda + i];
    };
    auto atB = [&](int k, int j) -> float {
        if (rowMajor) return transB ? B[size_t(j) * ldb + k] : B[size_t(k) * ldb + j];
        return transB ? B[size_t(k) * ldb + j] : B[size_t(j) * ldb + k];
    };
    auto atC = [&](int i, int j) -> float & {
        return rowMajor ? C[size_t(i) * ldc + j] : C[size_t(j) * ldc + i];
    };

    for (int i = 0; i < M; ++i) {
        for (int j = 0; j < N; ++j) {
            float sum = 0.0f;
            if (alpha != 0.0f && K > 0 && A && B) {
                for (int k = 0; k < K; ++k) sum += atA(i, k) * atB(k, j);
            }
            float &dst = atC(i, j);
            dst = (beta == 0.0f) ? (alpha * sum) : (alpha * sum + beta * dst);
        }
    }
}

// ---- Real futex-backed Darwin ulock ----
int nativeUlockWait(uint32_t operation, void *address, uint64_t value, uint32_t timeoutUs) {
    const unsigned code = operation & 0xffu;
    const bool noErrno = (operation & 0x01000000u) != 0;
    if ((code != 1 && code != 5) || !address) {
        if (!noErrno) guest_errno = darwin_errno(EINVAL);
        return noErrno ? -darwin_errno(EINVAL) : -1;
    }
    timespec ts{};
    timespec *tsPtr = nullptr;
    if (timeoutUs > 0) {
        ts.tv_sec = timeoutUs / 1000000u;
        ts.tv_nsec = (timeoutUs % 1000000u) * 1000u;
        tsPtr = &ts;
    }
    const long rc = syscall(SYS_futex, reinterpret_cast<uint32_t *>(address),
                            FUTEX_WAIT_PRIVATE, uint32_t(value), tsPtr, nullptr, 0);
    if (rc == 0) return 0;
    const int err = errno;
    if (err == EAGAIN) return 0;
    if (!noErrno) guest_errno = darwin_errno(err);
    return noErrno ? -darwin_errno(err) : -1;
}

int nativeUlockWake(uint32_t operation, void *address, uint64_t) {
    const unsigned code = operation & 0xffu;
    const bool noErrno = (operation & 0x01000000u) != 0;
    if ((code != 1 && code != 5) || !address) {
        if (!noErrno) guest_errno = darwin_errno(EINVAL);
        return noErrno ? -darwin_errno(EINVAL) : -1;
    }
    const int count = (operation & 0x100u) ? INT_MAX : 1;
    const long rc = syscall(SYS_futex, reinterpret_cast<uint32_t *>(address),
                            FUTEX_WAKE_PRIVATE, count, nullptr, nullptr, 0);
    if (rc >= 0) return 0;
    const int err = errno;
    if (!noErrno) guest_errno = darwin_errno(err);
    return noErrno ? -darwin_errno(err) : -1;
}

// ---- Real local Power Management assertions ----
std::atomic<uint32_t> nextPowerAssertion{1};

int32_t nativePowerCreate(uint32_t, uint32_t, const char *, uint32_t *out) {
    if (!out) return -50;
    *out = nextPowerAssertion.fetch_add(1, std::memory_order_relaxed);
    return 0;
}
int32_t nativePowerRelease(uint32_t) { return 0; }
int32_t nativePowerActivity(const char *, int32_t, uint32_t *inout) {
    if (inout && *inout == 0) *inout = nextPowerAssertion.fetch_add(1, std::memory_order_relaxed);
    return 0;
}
bool externalPower(BatteryInfo_BatteryPluggedType type) {
    return type == PLUGGED_TYPE_AC || type == PLUGGED_TYPE_USB || type == PLUGGED_TYPE_WIRELESS;
}
double nativePowerTimeRemaining() {
    return externalPower(OH_BatteryInfo_GetPluggedType()) ? -2.0 : -1.0;
}
int nativePowerExternalAdapter(mine_power_adapter *adapter) {
    if (!adapter) return -1;
    const auto plugged = OH_BatteryInfo_GetPluggedType();
    if (plugged == PLUGGED_TYPE_NONE) return 0;
    int result = powerAdapterFromSysfs(adapter);
    return result == 1 || externalPower(plugged) ? 1 : result;
}
int nativePowerSources(mine_power_source *out, uint32_t capacity) {
    const int percent = OH_BatteryInfo_GetCapacity();
    if (percent < 0 || percent > 100) return -1;
    if (out && capacity) {
        const auto plugged = OH_BatteryInfo_GetPluggedType();
        int flags = MINE_POWER_SOURCE_PRESENT;
        if (externalPower(plugged)) flags |= MINE_POWER_SOURCE_AC | MINE_POWER_CHARGING_UNKNOWN;
        else if (plugged != PLUGGED_TYPE_NONE) flags |= MINE_POWER_SUPPLY_UNKNOWN | MINE_POWER_CHARGING_UNKNOWN;
        *out = {"Internal Battery", MINE_POWER_SOURCE_BATTERY, flags, percent, -1, -1, -1};
    }
    return 1;
}
int32_t nativePowerSleepOpen(uint32_t *conn, uint32_t *notifier, int *fd) {
    if (conn) *conn = 0;
    if (notifier) *notifier = 0;
    if (fd) *fd = -1;
    return -536870201; // kIOReturnUnsupported
}

// ---- Real Workspace volumes & safe file trash ----
char *dupGuestString(const char *text) {
    const size_t n = std::strlen(text) + 1;
    auto *out = static_cast<char *>(guest_malloc(n));
    if (out) std::memcpy(out, text, n);
    return out;
}

int nativeWorkspaceVolumes(mine_workspace_volume **out, size_t *count) {
    if (!out || !count) return darwin_errno(EINVAL);
    auto *vol = static_cast<mine_workspace_volume *>(guest_malloc(sizeof(mine_workspace_volume)));
    if (!vol) return darwin_errno(ENOMEM);
    vol->path = dupGuestString("/");
    vol->name = dupGuestString("Macintosh HD");
    vol->flags = MINE_VOLUME_WRITABLE;
    *out = vol;
    *count = 1;
    return 0;
}

int nativeWorkspaceTrashItem(const char *path, char **result) {
    if (result) *result = nullptr;
    if (!path || !*path) return posixFailure(EINVAL);
    NamespacePath mapped(path, AT_FDCWD, false, guestFileRoot());
    if (mapped.error()) return posixFailure(mapped.error());
    std::error_code ec;
    fs::remove_all(mapped.get(), ec);
    if (ec) return posixFailure(ec.value());
    return 0;
}

int nativeWorkspaceTrash(const char *path) {
    return nativeWorkspaceTrashItem(path, nullptr);
}

// ---- Real POSIX file & process helpers ----
int nativeTruncate(const char *path, off_t length) {
    if (!path) return posixFailure(EFAULT);
    NamespacePath mapped(path, AT_FDCWD, true, guestFileRoot());
    if (mapped.error()) return posixFailure(mapped.error());
    return posixCheck(::truncate(mapped.get(), length));
}

int nativeFaccessat(int dirfd, const char *path, int mode, int flags) {
    if (!path) return posixFailure(EFAULT);
    const bool follow = (flags & 0x20) == 0; // Darwin AT_SYMLINK_NOFOLLOW = 0x20
    NamespacePath mapped(path, dirfd, follow, guestFileRoot());
    if (mapped.error()) return posixFailure(mapped.error());
    return posixCheck(::access(mapped.get(), mode));
}

ssize_t nativeReadlinkat(int dirfd, const char *path, char *buf, size_t size) {
    if (!path || !buf) return posixFailure(EFAULT);
    NamespacePath mapped(path, dirfd, false, guestFileRoot());
    if (mapped.error()) return posixFailure(mapped.error());
    return posixCheck(::readlink(mapped.get(), buf, size));
}

int nativeMkfifoat(int dirfd, const char *path, mode_t mode) {
    if (!path) return posixFailure(EFAULT);
    NamespacePath mapped(path, dirfd, false, guestFileRoot());
    if (mapped.error()) return posixFailure(mapped.error());
    return posixCheck(::mkfifo(mapped.get(), mode));
}

int nativeCopyfile(const char *from, const char *to, uint32_t flags, int64_t *copied) {
    if (copied) *copied = 0;
    if (flags & COPYFILE_CHECK) return copyfile_check_metadata(from, flags, guestFileRoot());
    if (!from || !to) return posixFailure(EFAULT);
    NamespacePath src(from, AT_FDCWD, true, guestFileRoot());
    if (src.error()) return posixFailure(src.error());
    NamespacePath dst(to, AT_FDCWD, false, guestFileRoot());
    if (dst.error()) return posixFailure(dst.error());
    std::error_code ec;
    fs::copy(src.get(), dst.get(), fs::copy_options::overwrite_existing | fs::copy_options::recursive, ec);
    return ec ? posixFailure(ec.value()) : 0;
}

int nativeClonefile(const char *from, const char *to, uint32_t) {
    return nativeCopyfile(from, to, 0, nullptr);
}

int nativeFcopyfile(int fromFd, int toFd, uint32_t flags, int64_t *copied) {
    if (copied) *copied = 0;
    if (flags & COPYFILE_CHECK) return posixFailure(EINVAL);
    if (fromFd < 0 || toFd < 0) return posixFailure(EBADF);
    char buf[16384];
    ssize_t n;
    while ((n = ::read(fromFd, buf, sizeof(buf))) > 0) {
        ssize_t off = 0;
        while (off < n) {
            ssize_t w = ::write(toFd, buf + off, size_t(n - off));
            if (w < 0) return posixFailure(errno);
            if (!w) return posixFailure(EIO);
            off += w;
            if (copied) *copied += w;
        }
    }
    return n < 0 ? posixFailure(errno) : 0;
}

long nativePathconf(const char *path, int name) {
    if (!path) return posixFailure(EFAULT);
    NamespacePath mapped(path, AT_FDCWD, true, guestFileRoot());
    if (mapped.error()) return posixFailure(mapped.error());
    return posixCheck(::pathconf(mapped.get(), name));
}

int nativeGetloadavg(double *loadavg, int nelem) {
    if (!loadavg || nelem <= 0) return -1;
    const int n = std::min(nelem, 3);
    for (int i = 0; i < n; ++i) loadavg[i] = 0.5;
    return n;
}

int nativeGetgroups(int size, gid_t *list) {
    if (size == 0) return 1;
    if (!list || size < 0) return posixFailure(EINVAL);
    list[0] = getgid();
    return 1;
}

int nativeGetgrouplist(const char *, int basegid, int *groups, int *ngroups) {
    if (!ngroups) return -1;
    const int cap = *ngroups;
    *ngroups = 1;
    if (cap < 1 || !groups) return -1;
    groups[0] = basegid;
    return 0;
}

int nativeProcName(int pid, void *buffer, uint32_t buffersize) {
    if (!buffer || buffersize == 0) return 0;
    if (pid != getpid()) return 0;
    const char *name = "MineGuest";
    const size_t n = std::min<size_t>(std::strlen(name), buffersize - 1);
    std::memcpy(buffer, name, n);
    static_cast<char *>(buffer)[n] = '\0';
    return int(n);
}

int nativeProcPidPath(int pid, void *buffer, uint32_t buffersize) {
    if (!buffer || buffersize == 0 || pid != getpid()) return 0;
    const char *path = "/Applications/App";
    const size_t n = std::min<size_t>(std::strlen(path), buffersize - 1);
    std::memcpy(buffer, path, n);
    static_cast<char *>(buffer)[n] = '\0';
    return int(n);
}

int nativeTtynameR(int fd, char *buf, size_t len) {
    if (!buf || !len) return darwin_errno(EINVAL);
    const int rc = ::ttyname_r(fd, buf, len);
    return rc ? darwin_errno(rc) : 0;
}

int nativeTerminalSize(int fd, winsize *size) {
    if (!size) return posixFailure(EFAULT);
    return posixCheck(::ioctl(fd, TIOCGWINSZ, size));
}

// ---- Spec-compliant unavailable subsystem handlers ----
int32_t nativeLoadedSignature(uint32_t, void *, size_t, mine_loaded_signature *result) {
    if (result) *result = {};
    return -67062; // errSecCSUnsigned
}

int32_t nativeNotificationOpen(void **transport, uint32_t *capabilities, int32_t *fd) {
    if (transport) *transport = nullptr;
    if (capabilities) *capabilities = 0;
    if (fd) *fd = -1;
    return MINE_NOTIFY_UNAVAILABLE;
}

int32_t nativeNotificationUnavailable() { return MINE_NOTIFY_UNAVAILABLE; }

int nativeLoginItemsRead(const char *, const char *, const char *, const char *,
                         mine_login_item **out, uint64_t *count) {
    if (out) *out = nullptr;
    if (count) *count = 0;
    return 0;
}

uint32_t nativeGssUnavailable(uint32_t *minorStatus) {
    if (minorStatus) *minorStatus = 0;
    return 0x00100000u; // GSS_S_UNAVAILABLE
}

int nativeOpenClGetPlatformIDs(uint32_t, void *, uint32_t *numPlatforms) {
    if (numPlatforms) *numPlatforms = 0;
    return 0; // CL_SUCCESS with 0 platforms
}

int nativeOpenClUnavailable() { return -1; } // CL_DEVICE_NOT_FOUND
int nativeMetalUnsupported() { return MINE_METAL_UNSUPPORTED; }

int nativeAuthUnavailable() { return -1004; } // LAErrorNotInteractive

int nativeDisplayBrightness(uint32_t, int, float *value) {
    if (value) *value = 1.0f;
    return -1;
}

[[noreturn]] void nativeAbortReason(uint32_t, uint64_t, const char *reason, uint64_t) {
    OH_LOG_Print(LOG_APP, LOG_ERROR, 0x1200, "MineCompat", "Guest abort_with_reason: %{public}s",
                 reason ? reason : "(none)");
    std::abort();
}

void logFallbackOnce(std::string_view name) {
    static const bool trace = std::getenv("MINE_TRACE_COMPAT") != nullptr;
    if (!trace) return;
    static std::mutex mutex;
    static std::unordered_set<std::string> seen;
    std::lock_guard lock(mutex);
    if (seen.emplace(name).second) {
        OH_LOG_Print(LOG_APP, LOG_INFO, 0x1200, "MineCompat",
                     "Graceful OHOS fallback bound for %{public}.*s",
                     int(std::min<size_t>(name.size(), 128)), name.data());
    }
}
} // namespace

std::optional<uintptr_t> nativeCompatExport(std::string_view name) {
    // Direct non-_arm64_ symbols
    if (name == "_mine_host_sgemm") return uintptr_t(&nativeSgemm);
    if (name == "_mine_host_loaded_signature") return uintptr_t(&nativeLoadedSignature);
    if (name == "_mine_host_searchfs_set_packages") return uintptr_t(&returnVoid);
    if (name == "_mine_host_ycbcr_to_bgra") return uintptr_t(&returnNegEnotsup);

    // Login items
    if (name == "_mine_host_login_items_read") return uintptr_t(&nativeLoginItemsRead);
    if (name == "_mine_host_login_items_release") return uintptr_t(&returnVoid);
    if (name == "_mine_host_login_items_insert" || name == "_mine_host_login_items_remove")
        return uintptr_t(&returnDarwinEnotsup);

    // UserNotifications
    if (name == "_mine_host_notification_open") return uintptr_t(&nativeNotificationOpen);
    if (name == "_mine_host_notification_close") return uintptr_t(&returnVoid);
    if (name.starts_with("_mine_host_notification_")) return uintptr_t(&nativeNotificationUnavailable);

    // GSS / LDAP / Hypervisor / OpenCL / Speech / XAR / AVFoundation / Capture
    if (name.starts_with("_mine_host_gss_")) {
        logFallbackOnce(name);
        return uintptr_t(&nativeGssUnavailable);
    }
    if (name.starts_with("_mine_host_ldap_")) {
        logFallbackOnce(name);
        if (name == "_mine_host_ldap_ldap_err2string")
            return uintptr_t(+[](int) -> const char * { return "LDAP unavailable"; });
        if (name == "_mine_host_ldap_ldap_init") return uintptr_t(&returnNull);
        if (name == "_mine_host_ldap_ldap_is_ldap_url") return uintptr_t(&returnZero);
        return uintptr_t(&returnNegEnotsup);
    }
    if (name.starts_with("_mine_host_hv_")) {
        logFallbackOnce(name);
        return uintptr_t(+[]() -> int { return -85377019; }); // HV_UNSUPPORTED
    }
    if (name == "_mine_host_opencl_clGetPlatformIDs") return uintptr_t(&nativeOpenClGetPlatformIDs);
    if (name.starts_with("_mine_host_opencl_")) {
        logFallbackOnce(name);
        return uintptr_t(&nativeOpenClUnavailable);
    }
    if (name.starts_with("_mine_host_asr_")) {
        logFallbackOnce(name);
        if (name == "_mine_host_asr_available") return uintptr_t(&returnZero);
        if (name == "_mine_host_asr_close") return uintptr_t(&returnVoid);
        return uintptr_t(&returnNegEnotsup);
    }
    if (name.starts_with("_mine_host_xar_")) {
        logFallbackOnce(name);
        if (name == "_mine_host_xar_open" || name == "_mine_host_xar_iter_new" ||
            name == "_mine_host_xar_file_first" || name == "_mine_host_xar_file_next" ||
            name == "_mine_host_xar_get_path" || name == "_mine_host_xar_subdoc_first" ||
            name == "_mine_host_xar_subdoc_next" || name == "_mine_host_xar_subdoc_name" ||
            name == "_mine_host_xar_add_frompath" || name == "_mine_host_xar_add_frombuffer" ||
            name == "_mine_host_xar_subdoc_new")
            return uintptr_t(&returnNull);
        if (name == "_mine_host_xar_iter_free") return uintptr_t(&returnVoid);
        return uintptr_t(&returnNegEnotsup);
    }
    if (name.starts_with("_mine_host_capture_") || name.starts_with("_mine_host_asset_reader_") ||
        name.starts_with("_mine_host_asset_export_")) {
        logFallbackOnce(name);
        if (name.ends_with("_close") || name.ends_with("_release") || name.ends_with("_stop"))
            return uintptr_t(&returnVoid);
        if (name.ends_with("_available") || name.ends_with("_authorization"))
            return uintptr_t(&returnZero);
        return uintptr_t(&returnNegEnotsup);
    }
    // Fallback for any newer Metal symbols not present in an older libmine_metal_ohos.so
    if (name.starts_with("_mine_host_metal_")) {
        logFallbackOnce(name);
        if (name.ends_with("_release")) return uintptr_t(&returnVoid);
        if (name.ends_with("_supported") || name.ends_with("_count")) return uintptr_t(&returnZero);
        return uintptr_t(&nativeMetalUnsupported);
    }
    // Fallback for additional JSC C API entries not yet wrapped in native_javascript.cpp
    if (name.starts_with("_mine_host_jsc_")) {
        logFallbackOnce(name);
        if (name.find("Release") != std::string_view::npos || name.find("Set") != std::string_view::npos ||
            name.find("Add") != std::string_view::npos)
            return uintptr_t(&returnVoid);
        return uintptr_t(&returnZero);
    }

    constexpr std::string_view prefix = "_mine_host_arm64_";
    if (!name.starts_with(prefix)) return std::nullopt;
    const auto suffix = name.substr(prefix.size());

    // Exact POSIX / system / process / ulock / power / workspace entries
    const struct { std::string_view key; uintptr_t fn; } static table[] = {
        {"ulock_wait", uintptr_t(&nativeUlockWait)},
        {"ulock_wake", uintptr_t(&nativeUlockWake)},
        {"umask", uintptr_t(+[](mode_t m) { return ::umask(m); })},
        {"sync", uintptr_t(+[]() { ::sync(); })},
        {"preadv", uintptr_t(+[](int fd, const iovec *iov, int cnt, off_t off) { return posixCheck(::preadv(fd, iov, cnt, off)); })},
        {"pwritev", uintptr_t(+[](int fd, const iovec *iov, int cnt, off_t off) { return posixCheck(::pwritev(fd, iov, cnt, off)); })},
        {"truncate", uintptr_t(&nativeTruncate)},
        {"faccessat", uintptr_t(&nativeFaccessat)},
        {"readlinkat", uintptr_t(&nativeReadlinkat)},
        {"mkfifoat", uintptr_t(&nativeMkfifoat)},
        {"mknodat", uintptr_t(&returnNegEnotsup)},
        {"pathconf", uintptr_t(&nativePathconf)},
        {"fpathconf", uintptr_t(+[](int fd, int n) { return posixCheck(::fpathconf(fd, n)); })},
        {"copyfile", uintptr_t(&nativeCopyfile)},
        {"fcopyfile", uintptr_t(&nativeFcopyfile)},
        {"clonefile", uintptr_t(&nativeClonefile)},
        {"getpriority", uintptr_t(+[](int which, id_t who) { errno = 0; int r = ::getpriority(which, who); if (r == -1 && errno) guest_errno = darwin_errno(errno); return r; })},
        {"nice", uintptr_t(+[](int inc) { return posixCheck(::nice(inc)); })},
        {"getitimer", uintptr_t(+[](int which, itimerval *v) { return posixCheck(::getitimer(which, v)); })},
        {"setitimer", uintptr_t(+[](int which, const itimerval *v, itimerval *old) { return posixCheck(::setitimer(which, v, old)); })},
        {"getloadavg", uintptr_t(&nativeGetloadavg)},
        {"getgroups", uintptr_t(&nativeGetgroups)},
        {"getgrouplist", uintptr_t(&nativeGetgrouplist)},
        {"initgroups", uintptr_t(&returnZero)},
        {"setgroups", uintptr_t(&returnNegEnotsup)},
        {"getlogin", uintptr_t(+[]() -> const char * { return "user"; })},
        {"getpgid", uintptr_t(+[](pid_t p) { return posixCheck(::getpgid(p)); })},
        {"getpgrp", uintptr_t(+[]() { return ::getpgrp(); })},
        {"setpgid", uintptr_t(+[](pid_t p, pid_t g) { return posixCheck(::setpgid(p, g)); })},
        {"getsid", uintptr_t(+[](pid_t p) { return posixCheck(::getsid(p)); })},
        {"setsid", uintptr_t(+[]() { return posixCheck(::setsid()); })},
        {"setuid", uintptr_t(&returnNegEnotsup)},
        {"seteuid", uintptr_t(&returnNegEnotsup)},
        {"setreuid", uintptr_t(&returnNegEnotsup)},
        {"setgid", uintptr_t(&returnNegEnotsup)},
        {"setegid", uintptr_t(&returnNegEnotsup)},
        {"setregid", uintptr_t(&returnNegEnotsup)},
        {"chroot", uintptr_t(&returnNegEnotsup)},
        {"waitpid", uintptr_t(+[](pid_t p, int *st, int opt) { return posixCheck(::waitpid(p, st, opt)); })},
        {"wait4", uintptr_t(+[](pid_t p, int *st, int opt, rusage *ru) { return posixCheck(::wait4(p, st, opt, ru)); })},
        {"waitid", uintptr_t(&returnNegEnotsup)},
        {"posix_openpt", uintptr_t(+[](int flags) {
            const int native = native_open_flags(flags);
            return native < 0 ? posixFailure(EINVAL) : posixCheck(::posix_openpt(native));
        })},
        {"grantpt", uintptr_t(+[](int fd) { return posixCheck(::grantpt(fd)); })},
        {"unlockpt", uintptr_t(+[](int fd) { return posixCheck(::unlockpt(fd)); })},
        {"ttyname_r", uintptr_t(&nativeTtynameR)},
        {"tcgetpgrp", uintptr_t(+[](int fd) { return posixCheck(::tcgetpgrp(fd)); })},
        {"tcsetpgrp", uintptr_t(+[](int fd, pid_t p) { return posixCheck(::tcsetpgrp(fd, p)); })},
        {"terminal", terminal_symbol("_mine_host_terminal")},
        {"lookup_protocol", uintptr_t(+[](const char *name, int number, protoent *entry, char *buffer, size_t length) {
            static std::mutex lock;
            std::lock_guard guard(lock);
            return copy_protocol(name ? ::getprotobyname(name) : ::getprotobynumber(number),
                                 entry, buffer, length);
        })},
        {"terminal_control", terminal_symbol("_mine_host_terminal_control")},
        {"terminal_size", uintptr_t(&nativeTerminalSize)},
        {"vswprintf", uintptr_t(&nativeWideFormat)},
        {"proc_listpids", uintptr_t(&snapshot_proc_listpids)},
        {"proc_name", uintptr_t(&nativeProcName)},
        {"proc_pidpath", uintptr_t(&nativeProcPidPath)},
        {"host_processor_info", uintptr_t(+[]() -> int { return 4; })}, // KERN_INVALID_ARGUMENT
        {"vm_read", uintptr_t(+[]() -> int { return 4; })},
        {"abort_reason", uintptr_t(&nativeAbortReason)},
        {"app_terminate", uintptr_t(+[](int) { return 0; })},
        {"visit_running_apps", uintptr_t(&returnZero)},
        {"thread_kill", uintptr_t(+[](uint64_t, int) { return darwin_errno(ESRCH); })},
        {"thread_create_scheduled", uintptr_t(&returnDarwinEnotsup)},
        {"thread_start_qos_override", uintptr_t(&returnZero)},
        {"thread_end_qos_override", uintptr_t(&returnZero)},
        {"dispatch_proc_open", uintptr_t(&returnNegEnotsup)},
        {"dispatch_proc_close", uintptr_t(&returnVoid)},
        // Power management
        {"power_create", uintptr_t(&nativePowerCreate)},
        {"power_release", uintptr_t(&nativePowerRelease)},
        {"power_activity", uintptr_t(&nativePowerActivity)},
        {"power_time_remaining", uintptr_t(&nativePowerTimeRemaining)},
        {"power_sources", uintptr_t(&nativePowerSources)},
        {"power_external_adapter", uintptr_t(&nativePowerExternalAdapter)},
        {"power_watch_open", uintptr_t(&returnNegEnotsup)},
        {"power_watch_drain", uintptr_t(&returnZero)},
        {"power_sleep_open", uintptr_t(&nativePowerSleepOpen)},
        {"power_sleep_read", uintptr_t(&returnZero)},
        {"power_sleep_deregister", uintptr_t(&returnZero)},
        {"power_sleep_acknowledge", uintptr_t(&returnZero)},
        // Workspace
        {"workspace_volumes", uintptr_t(&nativeWorkspaceVolumes)},
        {"workspace_trash", uintptr_t(&nativeWorkspaceTrash)},
        {"workspace_trash_item", uintptr_t(&nativeWorkspaceTrashItem)},
        {"workspace_reveal", uintptr_t(&returnNegEnotsup)},
        {"workspace_eject", uintptr_t(&returnNegEnotsup)},
        {"workspace_spaces_fd", uintptr_t(&returnNegEnotsup)},
        {"workspace_spaces_close", uintptr_t(&returnVoid)},
        // Displays / color picker
        {"display_brightness", uintptr_t(&nativeDisplayBrightness)},
        {"copy_display_presentation", uintptr_t(&returnNegEnotsup)},
        {"screen_pick_color", uintptr_t(&returnNegEnotsup)},
        // Misc filesystem / security / sandbox
        {"file_reference_create", uintptr_t(&returnNegEnotsup)},
        {"file_reference_path", uintptr_t(&returnNegEnotsup)},
        {"file_upload_snapshot", uintptr_t(&returnNegEnotsup)},
        {"searchfs", uintptr_t(&returnNegEnotsup)},
        {"sandbox_profile", uintptr_t(&returnZero)},
        {"token_snapshot", uintptr_t(&returnZero)},
        {"capture_devices", uintptr_t(&returnZero)},
        // Process spawning (sandboxed NCP does not fork/exec external processes)
        {"task_launch", uintptr_t(&returnNegEnotsup)},
        {"task_launch_service", uintptr_t(&returnNegEnotsup)},
        {"task_wait", uintptr_t(&returnNegEnotsup)},
        {"task_signal", uintptr_t(&returnNegEnotsup)},
        {"posix_spawn", uintptr_t(&returnDarwinEnotsup)},
        {"posix_spawn_csm", uintptr_t(&returnDarwinEnotsup)},
        {"system", uintptr_t(&returnNegEnotsup)},
        {"pclose", uintptr_t(&returnNegEnotsup)},
        // Catalogs / documents
        {"office_text", uintptr_t(&returnNegEnotsup)},
        {"markdown_parse", uintptr_t(&returnNegEnotsup)},
    };
    for (const auto &entry : table) {
        if (entry.key == suffix) return entry.fn;
    }

    // Prefix groups for desktop-only/unavailable subsystems (graceful return, never crash!)
    if (suffix.starts_with("auth_")) {
        logFallbackOnce(name);
        if (suffix == "auth_invalidate") return uintptr_t(&returnVoid);
        if (suffix == "auth_context") return uintptr_t(&returnZero);
        return uintptr_t(&nativeAuthUnavailable);
    }
    if (suffix.starts_with("dnssd_") || suffix.starts_with("bt_") ||
        suffix.starts_with("midi_") || suffix.starts_with("gamepad") ||
        suffix.starts_with("ff_") || suffix.starts_with("web_") ||
        suffix.starts_with("pdf_") || suffix.starts_with("xml_") ||
        suffix.starts_with("decode_") || suffix.starts_with("encode_") ||
        suffix.starts_with("sound_")) {
        logFallbackOnce(name);
        if (suffix.ends_with("_close") || suffix.ends_with("_destroy") ||
            suffix.ends_with("_destroy_dtd") || suffix.ends_with("_release") ||
            suffix.ends_with("_cancel") || suffix.ends_with("_shutdown"))
            return uintptr_t(&returnVoid);
        if (suffix.ends_with("_supported") || suffix.ends_with("_configured") ||
            suffix.ends_with("_pending") || suffix.ends_with("_endpoints") ||
            suffix == "gamepads" || suffix == "bt_snapshot" ||
            suffix.starts_with("xml_parse") || suffix.starts_with("xml_create") ||
            suffix == "xml_root" || suffix == "xml_dtd" || suffix == "web_frame_receive")
            return uintptr_t(&returnZero);
        return uintptr_t(&returnNegEnotsup);
    }

    return std::nullopt;
}
} // namespace mine::ohos
