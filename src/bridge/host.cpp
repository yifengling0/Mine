// SPDX-License-Identifier: MIT
#include "../../sdk/include/mine/unwind_abi.h"
#include "../../sdk/include/mine/lapack.h"
#include "../../sdk/include/mine/loaded_signature.h"
#include "../../sdk/include/mine/speech_recognition_abi.h"
#include "../system/threads.hpp"
#include "allocation.hpp"
#include "namespace_path.hpp"
#include "diagnostics.hpp"
#include "darwin_errno.hpp"
#include "loader.hpp"
#include "native_tls.hpp"
#include "ipc.hpp"
#include "kqueue.hpp"
#include "sockets.hpp"
#include <poll.h>
#include <search.h>
#include <sys/uio.h>
#include <sys/ioctl.h>
#include <syslog.h>
#include "locale.hpp"
#include "process.hpp"
#include "signals.hpp"
#include "vm.hpp"
#include <atomic>
#include <cerrno>
#include <cstdio>
#include <cstdlib>
#include <cstring>
#include <mutex>
#include <pthread.h>
#include <unistd.h>

namespace mine {
uintptr_t format_symbol(const std::string &name);
uintptr_t character_symbol(const std::string &name);
uintptr_t multibyte_symbol(const std::string &name);
uintptr_t filesystem_symbol(const std::string &name);
uintptr_t app_discovery_symbol(const std::string &name);
uintptr_t javascriptcore_symbol(const std::string &name);
uintptr_t ldap_symbol(const std::string &name);
uintptr_t opencl_symbol(const std::string &name);
uintptr_t hypervisor_symbol(const std::string &name);
uintptr_t gss_symbol(const std::string &name);
uintptr_t asset_reader_symbol(const std::string &name);
uintptr_t asset_export_symbol(const std::string &name);
uintptr_t displays_symbol(const std::string &name);
uintptr_t xar_symbol(const std::string &name);
uintptr_t status_symbol(const std::string &name);
uintptr_t guest_target_symbol(const std::string &name);
uintptr_t pasteboard_symbol(const std::string &name);
uintptr_t login_items_symbol(const std::string &name);
uintptr_t workspace_symbol(const std::string &name);
uintptr_t user_notification_symbol(const std::string &name);
uintptr_t local_auth_symbol(const std::string &name);
uintptr_t bluetooth_symbol(const std::string &name);
uintptr_t midi_symbol(const std::string &name);
uintptr_t force_feedback_symbol(const std::string &name);
uintptr_t sandbox_symbol(const std::string &);
uintptr_t terminal_symbol(const std::string &name);
uintptr_t gamepad_symbol(const std::string &);
uintptr_t spelling_symbol(const std::string &);
uintptr_t token_watcher_symbol(const std::string &name);
uintptr_t sound_symbol(const std::string &name);
uintptr_t sound_file_symbol(const std::string &name);
uintptr_t opengl_symbol(const std::string &name);
uintptr_t metal_symbol(const std::string &name);
uintptr_t decode_symbol(const std::string &name);
uintptr_t encode_symbol(const std::string &name);
uintptr_t capture_symbol(const std::string &name);
uintptr_t task_symbol(const std::string &name);
uintptr_t spawn_symbol(const std::string &name);
uintptr_t http_symbol(const std::string &name);
uintptr_t xml_symbol(const std::string &name);
uintptr_t iokit_symbol(const std::string &name);
uintptr_t power_symbol(const std::string &name);
uintptr_t socket_symbol(const std::string &name);
uintptr_t network_interfaces_symbol(const std::string &name);
uintptr_t network_state_symbol(const std::string &name);
uintptr_t ifaddrs_symbol(const std::string &name);
uintptr_t kernel_identity_symbol(const std::string &name);
uintptr_t glob_symbol(const std::string &name);
uintptr_t pdf_symbol(const std::string &name);
uintptr_t distributed_symbol(const std::string &name);
uintptr_t dnssd_symbol(const std::string &name);
uintptr_t account_symbol(const std::string &name);
uintptr_t stream_symbol(const std::string &name);
uintptr_t calendar_symbol(const std::string &name);
uintptr_t catalog_symbol(const std::string &name);
uintptr_t catalog_search_symbol(const std::string &name);
uintptr_t dispatch_backend_symbol(const std::string &name);
uintptr_t window_symbol(const std::string &name);
uintptr_t font_symbol(const std::string &name);
uintptr_t commoncrypto_symbol(const std::string &name);
uintptr_t secret_symbol(const std::string &name);
uintptr_t trust_symbol(const std::string &name);
uintptr_t markdown_symbol(const std::string &name);
uintptr_t ui_gpu_bridge_symbol(const std::string &name);
static long result(long v) {
    return v < 0 ? -darwin_errno(errno) : v;
}
static long host_write(int fd, const void *p, size_t n) {
    if (n) {
        if (int err = thread_wait_io_cancelable(fd, POLLOUT))
            return -darwin_errno(err);
    }
    return result(socket_aware_write(fd, p, n));
}
static long host_read(int fd, void *p, size_t n) {
    if (n) {
        if (int err = thread_wait_io_cancelable(fd, POLLIN))
            return -darwin_errno(err);
    }
    return result(::read(fd, p, n));
}
static_assert(sizeof(iovec) == 16 && offsetof(iovec, iov_len) == 8);
static long host_readv(int fd, const iovec *iov, int count) {
    if (count > 0) {
        if (int err = thread_wait_io_cancelable(fd, POLLIN))
            return -darwin_errno(err);
    }
    return result(::readv(fd, iov, count));
}
static long host_writev(int fd, const iovec *iov, int count) {
    if (count > 0) {
        if (int err = thread_wait_io_cancelable(fd, POLLOUT))
            return -darwin_errno(err);
    }
    return result(socket_aware_writev(fd, iov, count));
}
static_assert(sizeof(winsize) == 8 && offsetof(winsize, ws_col) == 2);
static int host_winsize(int fd, void *out) { return result(::ioctl(fd, TIOCGWINSZ, out)); }
static int host_close(int fd) {
    return int(result(socket_aware_close(fd)));
}
static int host_guarded_close(int fd, const uint64_t *guard) {
    return int(result(guarded_close(fd, guard)));
}
static int host_change_fdguard(int fd, const uint64_t *oldGuard, unsigned oldFlags,
                               const uint64_t *newGuard, unsigned newFlags, int *fdFlags) {
    return int(result(change_fdguard(fd, oldGuard, oldFlags, newGuard, newFlags, fdFlags)));
}
static int *host_error() {
    return &guest_errno;
}
static int host_nanosleep(long seconds, long nanoseconds, long *remaining_seconds,
                          long *remaining_nanoseconds) {
    timespec request{seconds, nanoseconds}, remaining{};
    for (;;) {
        auto epoch = thread_sampling_epoch();
        if (!::nanosleep(&request, &remaining))
            return 0;
        if (errno == EINTR && epoch != thread_sampling_epoch()) {
            // A private register-sampling interrupt is not a guest signal.
            request = remaining;
            continue;
        }
        int error = darwin_errno(errno);
        if (error == 4) {
            *remaining_seconds = remaining.tv_sec;
            *remaining_nanoseconds = remaining.tv_nsec;
        }
        return error;
    }
}
static int host_sched_yield() {
    return ::sched_yield() ? darwin_errno(errno) : 0;
}
static int host_remove(const char *path) {
    NamespacePath name(path, AT_FDCWD, false);
    if (name.error()) return darwin_errno(name.error());
    return ::remove(name.get()) ? darwin_errno(errno) : 0;
}
static int host_atexit(void (*fn)(void *), void *arg, void *dso, int plain) {
    try {
        std::lock_guard lock(active_loader->mutex);
        active_loader->finalizers.push_back({fn, arg, dso, plain != 0});
        return 0;
    } catch (...) {
        return -1;
    }
}
static void host_finalize(void *dso) {
    active_loader->finalize(dso);
}
[[noreturn]] static void host_exit(int status, int finalize) {
    if (finalize) {
        active_loader->finish();
        ::fflush(nullptr);
    }
    ::_exit(status);
}
thread_local std::string dl_message, dl_return;
static void *host_dlopen(const char *name, int mode, const void *caller) {
    try {
        return active_loader->open(name, mode, reinterpret_cast<uintptr_t>(caller));
    } catch (const std::exception &e) {
        dl_message = e.what();
        if (std::getenv("MINE_TRACE_DLOPEN"))
            std::fprintf(stderr, "mine: dlopen(%s, 0x%x): %s\n", name ? name : "(main)", mode,
                         dl_message.c_str());
        return nullptr;
    }
}
static void *host_dlsym(void *handle, const char *name, const void *caller) {
    try {
        return active_loader->symbol(handle, name, false, reinterpret_cast<uintptr_t>(caller));
    } catch (const std::exception &e) {
        dl_message = e.what();
        return nullptr;
    }
}
static int host_dlclose(void *handle) {
    try {
        return active_loader->close(handle);
    } catch (const std::exception &e) {
        dl_message = e.what();
        return -1;
    }
}
static char *host_dlerror() {
    if (dl_message.empty())
        return nullptr;
    dl_return = std::move(dl_message);
    dl_message.clear();
    return dl_return.data();
}
static int host_unwind_sections(void *address, dyld_unwind_sections *info) {
    return info && active_loader->find_unwind_sections(reinterpret_cast<uintptr_t>(address), *info);
}
// All four fields of Darwin Dl_info are pointers; no native dladdr is used.
struct GuestDlInfo {
    const char *file;
    void *base;
    const char *symbol;
    void *address;
};
static int host_dladdr(const void *address, GuestDlInfo *info) {
    if (!info)
        return 0;
    *info = {};
    auto pc = reinterpret_cast<uintptr_t>(address);
    std::lock_guard lock(active_loader->mutex);
    const auto *image = active_loader->image_containing(pc);
    if (!image)
        return 0;
    auto [name, target] = image->symbol_at_address(pc);
    *info = {image->file.path.c_str(), reinterpret_cast<void *>(image->header), name,
             reinterpret_cast<void *>(target)};
    return 1;
}
static unsigned host_image_count() {
    std::lock_guard lock(active_loader->mutex);
    return unsigned(active_loader->images.size());
}
static const void *host_image_header(unsigned i) {
    std::lock_guard lock(active_loader->mutex);
    return i < active_loader->images.size()
               ? reinterpret_cast<void *>(active_loader->images[i]->header)
               : nullptr;
}
static long host_image_slide(unsigned i) {
    std::lock_guard lock(active_loader->mutex);
    return i < active_loader->images.size() ? long(active_loader->images[i]->slide) : 0;
}
static const char *host_image_name(unsigned i) {
    std::lock_guard lock(active_loader->mutex);
    return i < active_loader->images.size() ? active_loader->images[i]->file.path.c_str() : nullptr;
}
static void *host_execute_header() {
    std::lock_guard lock(active_loader->mutex);
    return reinterpret_cast<void *>(active_loader->images.front()->header);
}
static const void *host_image_containing(const void *address, int header) {
    return active_loader->image_location(reinterpret_cast<uintptr_t>(address), header != 0);
}
static bool host_image_immutable(const void *address, size_t length) {
    return active_loader->image_immutable(reinterpret_cast<uintptr_t>(address), length);
}
static bool host_program_sdk_at_least(uint32_t platform, uint32_t version) {
    // Own macOS-only mapping of two public release-set facts used by Swift.
    // This compares the main image SDK, never the selected execution profile.
    if (platform == 0xffffffff && version == 0x07e50301) {
        platform = 1; version = 0x000b0300; // spring2021 -> macOS SDK11.3
    } else if (platform == 0xffffffff && version == 0x07e70901) {
        platform = 1; version = 0x000e0000; // fall2023 -> macOS SDK14.0
    }
    if (platform == 0xffffffff) {
        static constexpr char message[] =
            "{\"error\":\"dyld_version_set\",\"category\":\"unsupported\","
            "\"message\":\"unknown dyld release-set queries are not implemented\"}\n";
        (void)::write(2, message, sizeof(message) - 1);
        ::_exit(125);
    }
    std::lock_guard lock(active_loader->mutex);
    const auto &main = active_loader->images.front()->file;
    return platform == main.platform && main.sdk && main.sdk >= version;
}
static void host_objc_notify_register(Loader::ObjcMapped mapped, Loader::ObjcImage init,
                                      Loader::ObjcImage unmapped) {
    try {
        active_loader->register_objc(mapped, init, unmapped);
    } catch (const std::exception &error) {
        auto message = "{\"error\":\"objc_callback\",\"message\":" + json(error.what()) + "}\n";
        (void)::write(2, message.data(), message.size());
        ::_exit(125);
    }
}
static int host_executable_path(char *out, unsigned *size) {
    auto &p = active_loader->executable.native();
    auto need = p.size() + 1;
    if (!size)
        return -1;
    if (!out || *size < need) {
        *size = unsigned(need);
        return -1;
    }
    std::memcpy(out, p.c_str(), need);
    return 0;
}
extern "C" void mine_stub_sse(), mine_stub_avx(), mine_stub_avx512();
extern "C" uintptr_t mine_resolve_stub(uintptr_t cookie, uint64_t offset) {
    try {
        return active_loader->resolve_stub(cookie, offset);
    } catch (const Error &e) {
        auto message = "{\"error\":" + json(e.code) + ",\"category\":" + json(e.category) +
                       ",\"message\":" + json(e.what()) + "}\n";
        ::write(2, message.data(), message.size());
    } catch (const std::exception &e) {
        std::fprintf(stderr, "lazy binding failed: %s\n", e.what());
    }
    ::_exit(125);
}
static void host_register_add_image(Loader::ImageCallback callback) {
    try {
        active_loader->register_add_image(callback);
    } catch (const std::exception &e) {
        // The Darwin registration API has no error result. A failed
        // registration cannot be reported as a successful no-op.
        (void)e;
        ::_exit(125);
    }
}
static void host_register_remove_image(Loader::ImageCallback callback) {
    try {
        active_loader->register_remove_image(callback);
    } catch (const std::exception &) {
        ::_exit(125);
    }
}
static std::mutex log_mutex;
static std::string log_identity;
static int log_facility(int value) {
    // Darwin assigns these facilities to Apple services. Preserve the tag
    // when logging them under the host daemon facility.
    int facility = value & LOG_FACMASK;
    return ((facility >= (12 << 3) && facility <= (15 << 3)) || facility == (24 << 3))
        ? LOG_DAEMON : facility;
}
static void host_openlog(const char *identity, int options, int facility) {
    std::lock_guard lock(log_mutex);
    try {
        std::string next = identity ? identity : "";
        ::closelog();
        log_identity.swap(next);
        ::openlog(identity ? log_identity.c_str() : nullptr, options, log_facility(facility));
    } catch (const std::bad_alloc &) {
        guest_errno = darwin_errno(ENOMEM);
    }
}
static void host_closelog() {
    std::lock_guard lock(log_mutex);
    ::closelog();
    log_identity.clear();
}
static void host_syslog(int priority, const char *message) {
    std::lock_guard lock(log_mutex);
    ::syslog(log_facility(priority) | LOG_PRI(priority), "%s", message);
}
uintptr_t bridge_symbol(const std::string &name) {
    if (name == "dyld_stub_binder") {
        if (__builtin_cpu_supports("avx512f"))
            return reinterpret_cast<uintptr_t>(&mine_stub_avx512);
        if (__builtin_cpu_supports("avx"))
            return reinterpret_cast<uintptr_t>(&mine_stub_avx);
        return reinterpret_cast<uintptr_t>(&mine_stub_sse);
    }
#define BRIDGE(symbol, fn)                                                                         \
    if (name == "_mine_host_" symbol)                                                              \
    return reinterpret_cast<uintptr_t>(&fn)
    BRIDGE("winsize", host_winsize);
    BRIDGE("writev", host_writev);
    BRIDGE("readv", host_readv);
    BRIDGE("write", host_write);
    BRIDGE("read", host_read);
    BRIDGE("close", host_close);
    BRIDGE("guarded_close_np", host_guarded_close);
    BRIDGE("change_fdguard_np", host_change_fdguard);
    BRIDGE("openlog", host_openlog);
    BRIDGE("closelog", host_closelog);
    BRIDGE("setlogmask", ::setlogmask);
    BRIDGE("syslog", host_syslog);
    BRIDGE("error", host_error);
    BRIDGE("nanosleep", host_nanosleep);
    BRIDGE("sched_yield", host_sched_yield);
    BRIDGE("remove", host_remove);
    BRIDGE("atexit", host_atexit);
    BRIDGE("finalize", host_finalize);
    BRIDGE("exit", host_exit);
    BRIDGE("dlopen", host_dlopen);
    BRIDGE("dlsym", host_dlsym);
    BRIDGE("dlclose", host_dlclose);
    BRIDGE("dlerror", host_dlerror);
    BRIDGE("dladdr", host_dladdr);
    BRIDGE("unwind_sections", host_unwind_sections);
    static_assert(preorder == 0 && postorder == 1 && endorder == 2 && leaf == 3);
    BRIDGE("tsearch", ::tsearch);
    BRIDGE("tfind", ::tfind);
    BRIDGE("tdelete", ::tdelete);
    BRIDGE("twalk", ::twalk);
    BRIDGE("qsort", std::qsort);
    BRIDGE("qsort_with_context", ::qsort_r);
    BRIDGE("tlv", mine_tlv_thunk);
    BRIDGE("image_count", host_image_count);
    BRIDGE("image_header", host_image_header);
    BRIDGE("image_slide", host_image_slide);
    BRIDGE("image_name", host_image_name);
    BRIDGE("execute_header", host_execute_header);
    BRIDGE("image_containing", host_image_containing);
    BRIDGE("image_immutable", host_image_immutable);
    BRIDGE("loaded_signature", mine_host_loaded_signature);
    BRIDGE("program_sdk_at_least", host_program_sdk_at_least);
    BRIDGE("objc_notify_register", host_objc_notify_register);
    BRIDGE("executable_path", host_executable_path);
    BRIDGE("register_add_image", host_register_add_image);
    BRIDGE("register_remove_image", host_register_remove_image);
#undef BRIDGE
    if (auto symbol = diagnostics_symbol(name))
        return symbol;
    if (auto symbol = dispatch_backend_symbol(name))
        return symbol;
    if (auto symbol = kqueue_symbol(name))
        return symbol;
    if (auto symbol = window_symbol(name))
        return symbol;
    if (auto symbol = font_symbol(name))
        return symbol;
    if (auto symbol = secret_symbol(name)) return symbol;
    if (auto symbol = trust_symbol(name)) return symbol;
    if (auto symbol = markdown_symbol(name)) return symbol;
    if (auto symbol = commoncrypto_symbol(name))
        return symbol;
    if (auto symbol = ui_gpu_bridge_symbol(name))
        return symbol;
    if (auto symbol = signal_symbol(name))
        return symbol;
    if (auto symbol = process_symbol(name))
        return symbol;
    if (auto symbol = spawn_symbol(name))
        return symbol;
    if (auto symbol = thread_symbol(name))
        return symbol;
    if (auto symbol = format_symbol(name))
        return symbol;
    if (auto symbol = locale_symbol(name))
        return symbol;
    if (auto symbol = character_symbol(name))
        return symbol;
    if (auto symbol = multibyte_symbol(name))
        return symbol;
    if (auto symbol = filesystem_symbol(name))
        return symbol;
    if (auto symbol = catalog_search_symbol(name)) return symbol;
    if (auto symbol = app_discovery_symbol(name)) return symbol;
    if (name.starts_with("_mine_host_jsc_")) return javascriptcore_symbol(name);
    if (name == "_mine_host_lapack") return reinterpret_cast<uintptr_t>(&mine_host_lapack);
    if (name == "_mine_host_lapack64") return reinterpret_cast<uintptr_t>(&mine_host_lapack64);
    if (name == "_mine_host_sgemm") return reinterpret_cast<uintptr_t>(&mine_host_sgemm);
    if (name == "_mine_host_dgemv") return reinterpret_cast<uintptr_t>(&mine_host_dgemv);
    if (name.starts_with("_mine_host_ldap_")) return ldap_symbol(name);
    if (name.starts_with("_mine_host_opencl_")) return opencl_symbol(name);
    if (name.starts_with("_mine_host_hv_")) return hypervisor_symbol(name);
    if (name.starts_with("_mine_host_gss_")) return gss_symbol(name);
    if (name.starts_with("_mine_host_asset_reader_")) return asset_reader_symbol(name);
    if (name.starts_with("_mine_host_asset_export_")) return asset_export_symbol(name);
    if (name == "_mine_host_asr_available") return reinterpret_cast<uintptr_t>(&mine_host_asr_available);
    if (name == "_mine_host_asr_open") return reinterpret_cast<uintptr_t>(&mine_host_asr_open);
    if (name == "_mine_host_asr_step") return reinterpret_cast<uintptr_t>(&mine_host_asr_step);
    if (name == "_mine_host_asr_copy_result") return reinterpret_cast<uintptr_t>(&mine_host_asr_copy_result);
    if (name == "_mine_host_asr_close") return reinterpret_cast<uintptr_t>(&mine_host_asr_close);
    if (auto symbol = displays_symbol(name)) return symbol;
    if (auto symbol = xar_symbol(name)) return symbol;
    if (auto symbol = status_symbol(name)) return symbol;
    if (auto symbol = guest_target_symbol(name)) return symbol;
    if (auto symbol = pasteboard_symbol(name)) return symbol;
    if (auto symbol = login_items_symbol(name)) return symbol;
    if (auto symbol = workspace_symbol(name)) return symbol;
    if (name.starts_with("_mine_host_notification_")) return user_notification_symbol(name);
    if (name.starts_with("_mine_host_auth_")) return local_auth_symbol(name);
    if (name.starts_with("_mine_host_bt_")) return bluetooth_symbol(name);
    if (name.starts_with("_mine_host_midi_")) return midi_symbol(name);
    if (name.starts_with("_mine_host_ff_")) return force_feedback_symbol(name);
    if (name=="_mine_host_sandbox_profile") return sandbox_symbol(name);
    if (name=="_mine_host_terminal" || name=="_mine_host_terminal_control") return terminal_symbol(name);
    if (name.starts_with("_mine_host_gamepad")) return gamepad_symbol(name);
    if (name=="_mine_host_spelling") return spelling_symbol(name);
    if (name=="_mine_host_token_snapshot") return token_watcher_symbol(name);
    if (auto symbol = sound_symbol(name)) return symbol;
    if (auto symbol = sound_file_symbol(name)) return symbol;
    if (auto symbol = opengl_symbol(name)) return symbol;
    if (auto symbol = metal_symbol(name)) return symbol;
    if (auto symbol = decode_symbol(name)) return symbol;
    if (auto symbol = encode_symbol(name)) return symbol;
    if (auto symbol = capture_symbol(name)) return symbol;
    if (auto symbol = task_symbol(name))
        return symbol;
    if (auto symbol = distributed_symbol(name))
        return symbol;
    if (auto symbol = dnssd_symbol(name)) return symbol;
    if (auto symbol = http_symbol(name))
        return symbol;
    if (auto symbol = xml_symbol(name))
        return symbol;
    if (auto symbol = iokit_symbol(name))
        return symbol;
    if (auto symbol = power_symbol(name))
        return symbol;
    if (auto symbol = socket_symbol(name)) return symbol;
    if (auto symbol = network_interfaces_symbol(name)) return symbol;
    if (auto symbol = network_state_symbol(name)) return symbol;
    if (auto symbol = ifaddrs_symbol(name)) return symbol;
    if (auto symbol = kernel_identity_symbol(name)) return symbol;
    if (auto symbol = glob_symbol(name)) return symbol;
    if (auto symbol=pdf_symbol(name))
        return symbol;
    if (auto symbol = account_symbol(name))
        return symbol;
    if (auto symbol = stream_symbol(name))
        return symbol;
    if (auto symbol = calendar_symbol(name))
        return symbol;
    if (auto symbol = catalog_symbol(name))
        return symbol;
    if (auto symbol = allocation_symbol(name))
        return symbol;
    if (auto symbol = ipc_symbol(name))
        return symbol;
    if (auto symbol = vm_symbol(name))
        return symbol;
    return system_symbol(name);
}
} // namespace mine
