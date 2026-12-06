// SPDX-License-Identifier: MIT
#include "native_image.hpp"
#include "session_bus.hpp"
#include "native_files.hpp"
#include "native_imports.hpp"
#include "native_threads.hpp"
#include "bridge/bootstrap_channel.hpp"
#include "bridge/darwin_errno.hpp"
#include "bridge/allocation.hpp"
#include "bridge/guest_target.hpp"
#include "bridge/process_snapshot.hpp"
#include "bridge/signals.hpp"
#include "loader/image.hpp"
#include "loader/loaded_signature.hpp"
#include "loader/native_tls.hpp"
#include "platform/iokit.hpp"
#include "../../../sdk/include/mine/app_discovery.h"
#include "../../../sdk/include/mine/workspace_abi.h"
#include "../../../sdk/include/mine/task_abi.h"
#include <limits>
#include <algorithm>
#include <atomic>
#include <cerrno>
#include <charconv>
#include <chrono>
#include <cstdio>
#include <cstdlib>
#include <cstring>
#include <dlfcn.h>
#include <hilog/log.h>
#include <map>
#include <mutex>
#include <poll.h>
#include <pthread.h>
#include <sys/mman.h>
#include <sys/prctl.h>
#include <sys/stat.h>
#include <sys/statvfs.h>
#include <sys/socket.h>
#include <sys/syscall.h>
#include <thread>
#include <unistd.h>
#include <utility>

namespace mine::ohos {
extern "C" void mine_lazy_bind_thunk();

fs::path guestRoot(const fs::path &executable) {
    const auto directory = executable.parent_path();
    const auto contents = directory.parent_path();
    const auto bundle = contents.parent_path();
    const auto applications = bundle.parent_path();
    if (directory.filename() == "MacOS" && contents.filename() == "Contents" &&
        bundle.extension() == ".app" && applications.filename() == "Applications")
        return applications.parent_path();
    return directory;
}

namespace {
bool within(const fs::path &path, const fs::path &root) {
    auto relative = path.lexically_relative(root);
    return !relative.empty() && !relative.is_absolute() && *relative.begin() != "..";
}

fs::path enclosingFramework(fs::path path) {
    while (path.has_relative_path() && path.extension() != ".framework") path = path.parent_path();
    return path.extension() == ".framework" ? path : fs::path{};
}

uint64_t nativePageMask() {
    static const long pageSize = sysconf(_SC_PAGESIZE);
    if (pageSize <= 0 || (pageSize & (pageSize - 1)))
        throw Error("host_page_size", "Unable to determine the native page size.", "host");
    return uint64_t(pageSize) - 1;
}

void protectImageSegment(const Image &image, const Segment &segment, int protection, const char *errorCode) {
    const uint64_t mask = nativePageMask();
    const uint64_t length = (segment.size + mask) & ~mask;
    auto *memory = image.address(segment.address, segment.size);
    if (mprotect(memory, length, protection) == 0) return;
    const int error = errno;
    throw Error(errorCode, image.file.path.filename().string() + " " + segment.name +
        " (bytes " + std::to_string(length) + ", protection " + std::to_string(protection) +
        ", errno " + std::to_string(error) + "): " + strerror(error), "host");
}

class NativeImageSession {
public:
    NativeImageSession(const fs::path &file, bool diagnoseCalls, int control, GuestFailure failure,
                       std::vector<std::string> arguments, bool desktopMenu,
                       std::optional<session::TaskCommand> task = std::nullopt)
        : start(fs::canonical(file)), root(task ? fs::path(task->guestRoot) : guestRoot(start)),
          runtime(root / "runtime/arm64"),
          diagnoseCalls(diagnoseCalls), desktopMenu(desktopMenu), control(control), failure(failure),
          commandLine(std::move(arguments)), task(std::move(task)), taskImage(this->task ? file : fs::path{}) {}
    ~NativeImageSession() {
        for (const auto &image : images)
            if (image->tls_key) unregister_tls(image->tls_key);
    }
    int run();
    static uintptr_t resolveNativeStub(uint64_t offset, uintptr_t cookie);
private:
    fs::path start, root, runtime;
    bool diagnoseCalls;
    bool desktopMenu;
    int control;
    GuestFailure failure;
    std::unordered_map<std::string, Image *> loaded;
    std::vector<std::unique_ptr<Image>> images;
    std::recursive_mutex imageQueries;
    std::unordered_map<void *, size_t> handles;
    struct Finalizer { uintptr_t function; void *argument, *dso; bool plain; };
    std::vector<Finalizer> finalizers;
    using ImageCallback = void (*)(const void *, long);
    using ObjcMapped = void (*)(unsigned, const char *const *, const void *const *);
    using ObjcImage = void (*)(const char *, const void *);
    std::vector<ImageCallback> addCallbacks, removeCallbacks;
    ObjcMapped objcMapped = nullptr;
    ObjcImage objcInitialize = nullptr, objcUnmap = nullptr;
    bool objcBootstrapped = false;
    GuestThreads *threads = nullptr;
    std::string programName, applePath;
    std::vector<std::string> commandLine;
    std::optional<session::TaskCommand> task;
    fs::path taskImage;
    std::vector<char *> arguments;
    std::array<char *, 2> apple{};
    std::vector<std::string> environmentValues;
    std::vector<char *> environment;
    static inline NativeImageSession *current = nullptr;
    static int launchTask(const char *, const char *const *, const char *const *,
                          const char *, const int32_t *, mine_task_process *);
    static int waitTask(mine_task_process, int32_t *, int32_t *);
    static int signalTask(mine_task_process, int32_t);
    static inline void (*guestThrow)(void *, void *, void (*)(void *)) = nullptr;
    static void traceThrow(void *, void *, void (*)(void *));
    static void traceGuestFrames(const char *reason, uintptr_t frame, bool logFrames);
    [[noreturn]] static void exitGuest(int status, int normal);
    [[noreturn]] static void abortGuest();
    static inline thread_local std::string loaderError, returnedError, failedImage, failedImageCode;
    static inline thread_local std::string lastInitializedImage, lastMissingSymbol;

    Image &load(const fs::path &, const std::vector<fs::path> &inherited, bool executable = false);
    void map(Image &);
    GuestTraps prepare(size_t first);
    void initialize(Image &);
    bool containsCode(uintptr_t) const;
    std::optional<uintptr_t> resolve(Image &, const std::string &, int);
    static std::optional<uintptr_t> hostExport(const std::string &);
    [[noreturn]] void exitProcess(int status, bool normal, const char *origin);
    static const Image *imageAt(unsigned);
    const Image *imageContaining(uintptr_t) const;
    static void *open(const char *name, int mode);
    static void *symbol(void *handle, const char *name, int);
    static char *error();
    static int close(void *handle);
    static int registerFinalizer(uintptr_t function, void *argument, void *dso, int plain);
    void finalize(void *dso, const Image *owner = nullptr);
    bool unloadable(const Image &) const;
    void bootstrapObjc();
    void notifyObjcMapped();
    void notifyAdded(size_t first);
    void sampleQuietCommand(const std::atomic<bool> &stop);
    static void registerAdd(ImageCallback);
    static void registerRemove(ImageCallback);
    static void registerObjc(ObjcMapped, ObjcImage, ObjcImage);
};

const Image *NativeImageSession::imageAt(unsigned index) {
    return index < current->images.size() ? current->images[index].get() : nullptr;
}
const Image *NativeImageSession::imageContaining(uintptr_t address) const {
    auto found = std::find_if(images.begin(), images.end(),
                              [address](const auto &image) { return image->contains(address); });
    return found == images.end() ? nullptr : found->get();
}

std::optional<uintptr_t> NativeImageSession::hostExport(const std::string &name) {
    if (name == "_mine_host_arm64_task_launch" || name == "_mine_host_arm64_task_launch_service")
        return uintptr_t(&launchTask);
    if (name == "_mine_host_arm64_task_wait") return uintptr_t(&waitTask);
    if (name == "_mine_host_arm64_task_signal") return uintptr_t(&signalTask);
    if (name == "_mine_host_loaded_signature") {
        return uintptr_t(+[](uint32_t validate, void *output, size_t capacity, mine_loaded_signature *result) {
            std::lock_guard lock(current->imageQueries);
            const auto *image = imageAt(0);
            const auto bytes = image ? image->file.bytes().data : std::span<const uint8_t>{};
            // The native loader patches instructions in memory. It cannot attest to the
            // running image with the Linux loader's executable-page verifier.
            return copyLoadedSignature(image, {bytes.data(), bytes.size()}, validate, output,
                                       capacity, result, nullptr);
        });
    }
    if (name == "_mine_host_arm64_app_start_ticks") {
        return uintptr_t(+[](int pid) -> uint64_t {
            return pid == getpid() ? process_start_ticks("/proc/self/stat") : 0;
        });
    }
    if (name == "_mine_host_arm64_visit_running_apps") {
        return uintptr_t(+[](mine_app_visitor visitor, void *context) {
            const auto bundle = current->start.parent_path().parent_path().parent_path();
            if (visitor && bundle.extension() == ".app") visitor(bundle.c_str(), getpid(), context);
        });
    }
    if (name == "_mine_host_arm64_workspace_volumes") {
        return uintptr_t(+[](mine_workspace_volume **out, size_t *count) {
            if (!out || !count) return -1;
            *out = nullptr;
            *count = 0;
            struct statvfs storage {};
            if (statvfs(current->root.c_str(), &storage)) return -1;
            auto *volume = static_cast<mine_workspace_volume *>(guest_calloc(1, sizeof(mine_workspace_volume)));
            if (!volume) return -1;
            volume->path = static_cast<char *>(guest_malloc(2));
            constexpr char label[] = "Mine";
            volume->name = static_cast<char *>(guest_malloc(sizeof(label)));
            if (!volume->path || !volume->name) {
                guest_free(volume->path);
                guest_free(volume->name);
                guest_free(volume);
                return -1;
            }
            std::memcpy(volume->path, "/", 2);
            std::memcpy(volume->name, label, sizeof(label));
            volume->flags = storage.f_flag & ST_RDONLY ? 0 : MINE_VOLUME_WRITABLE;
            *out = volume;
            *count = 1;
            return 0;
        });
    }
    if (name == "_mine_host_arm64_gethostuuid") {
        return uintptr_t(+[](unsigned char *uuid) {
            return host_uuid((current->root / ".mine-machine-id").c_str(), uuid);
        });
    }
    if (name == "_mine_host_arm64_current_kinfo") {
        return uintptr_t(+[](kinfo_proc *record) {
            const auto executable = current->start.filename().string();
            return current_kinfo(record, executable.c_str());
        });
    }
    if (name == "_mine_host_arm64_proc_pidinfo") {
        return uintptr_t(+[](int pid, int flavor, uint64_t arg, void *buffer, int size) {
            const std::string_view executable = current->start.native();
            const auto filename = executable.substr(executable.find_last_of('/') + 1);
            return snapshot_proc_pidinfo(pid, flavor, arg, buffer, size, filename, false);
        });
    }
    if (name == "_mine_host_arm64_proc_pidfdinfo")
        return uintptr_t(&snapshot_proc_pidfdinfo);
    if (name == "_mine_host_arm64_proc_regionfilename")
        return uintptr_t(&snapshot_proc_regionfilename);
    if (name == "_mine_host_arm64_exit") return uintptr_t(&exitGuest);
    if (name == "_mine_host_arm64_abort") return uintptr_t(&abortGuest);
    if (name == "_mine_host_arm64_execute_header")
        return uintptr_t(+[] { return reinterpret_cast<const void *>(imageAt(0)->header); });
    if (name == "_mine_host_arm64_image_count")
        return uintptr_t(+[] {
            std::lock_guard lock(current->imageQueries);
            return unsigned(current->images.size());
        });
    if (name == "_mine_host_arm64_image_header")
        return uintptr_t(+[](unsigned index) -> const void * {
            std::lock_guard lock(current->imageQueries);
            auto *image = imageAt(index);
            return image ? reinterpret_cast<void *>(image->header) : nullptr;
        });
    if (name == "_mine_host_arm64_image_slide")
        return uintptr_t(+[](unsigned index) -> intptr_t {
            std::lock_guard lock(current->imageQueries);
            auto *image = imageAt(index);
            return image ? intptr_t(image->slide) : 0;
        });
    if (name == "_mine_host_arm64_image_name")
        return uintptr_t(+[](unsigned index) -> const char * {
            std::lock_guard lock(current->imageQueries);
            auto *image = imageAt(index);
            return image ? image->file.path.c_str() : nullptr;
        });
    if (name == "_mine_host_arm64_image_containing")
        return uintptr_t(+[](uintptr_t address, bool header) -> const void * {
            std::lock_guard lock(current->imageQueries);
            auto *image = current->imageContaining(address);
            if (!image) return nullptr;
            return header ? reinterpret_cast<void *>(image->header)
                          : static_cast<const void *>(image->file.path.c_str());
        });
    if (name == "_mine_host_arm64_image_immutable")
        return uintptr_t(+[](uintptr_t address, size_t length) {
            std::lock_guard lock(current->imageQueries);
            auto *image = current->imageContaining(address);
            if (!image || !image->fixed) return false;
            for (const auto &segment : image->file.segments) {
                const auto start = image->slide + segment.address;
                if (segment.name != "__PAGEZERO" && (segment.prot & 3) == 1 && address >= start &&
                    address - start < segment.size && length <= segment.size - (address - start))
                    return true;
            }
            return false;
        });
    if (name == "_mine_host_arm64_program_sdk_at_least")
        return uintptr_t(+[](uint32_t platform, uint32_t version) {
            const auto &file = imageAt(0)->file;
            return platform == file.platform && file.sdk && file.sdk >= version;
        });
    if (name == "_mine_host_arm64_executable_path")
        return uintptr_t(+[](char *output, uint32_t *capacity) {
            if (!capacity) return -1;
            const auto &path = current->start.native();
            const auto length = uint32_t(path.size() + 1);
            if (!output || *capacity < length) {
                *capacity = length;
                return -1;
            }
            std::memcpy(output, path.c_str(), length);
            return 0;
        });
    if (name == "_mine_host_arm64_unwind_sections")
        return uintptr_t(+[](uintptr_t address, dyld_unwind_sections *out) {
            if (!out) return false;
            std::lock_guard lock(current->imageQueries);
            auto *image = current->imageContaining(address);
            *out = image ? image->unwind_sections() : dyld_unwind_sections{};
            return image != nullptr;
        });
    if (name == "_mine_host_arm64_dladdr") {
        struct Info { const char *path; void *header; const char *symbol; void *address; };
        return uintptr_t(+[](uintptr_t address, Info *out) {
            if (!out) return 0;
            *out = {};
            std::lock_guard lock(current->imageQueries);
            auto *image = current->imageContaining(address);
            if (!image) return 0;
            auto [symbol, value] = image->symbol_at_address(address);
            *out = {image->file.path.c_str(), reinterpret_cast<void *>(image->header),
                    symbol, reinterpret_cast<void *>(value)};
            return 1;
        });
    }
    if (name == "_mine_host_arm64_dlopen") return uintptr_t(&open);
    if (name == "_mine_host_arm64_dlsym") return uintptr_t(&symbol);
    if (name == "_mine_host_arm64_dlerror") return uintptr_t(&error);
    if (name == "_mine_host_arm64_dlclose") return uintptr_t(&close);
    if (name == "_mine_host_arm64_atexit") return uintptr_t(&registerFinalizer);
    if (name == "_mine_host_arm64_finalize")
        return uintptr_t(+[](void *dso) { current->finalize(dso); });
    if (name == "_mine_host_arm64_register_add_image") return uintptr_t(&registerAdd);
    if (name == "_mine_host_arm64_register_remove_image") return uintptr_t(&registerRemove);
    if (name == "_mine_host_arm64_objc_notify_register") return uintptr_t(&registerObjc);
    if (name == "_mine_host_arm64_resolve_stub") return uintptr_t(&mine_lazy_bind_thunk);
    return nativeHostExport(name);
}

static bool parseTaskNumber(std::string_view text, int &value) {
    const auto [end, error] = std::from_chars(text.data(), text.data() + text.size(), value);
    return error == std::errc{} && end == text.data() + text.size();
}

int NativeImageSession::launchTask(const char *path, const char *const *argv, const char *const *env,
                                   const char *cwd, const int32_t *io, mine_task_process *child) try {
    if (!child || !path || !argv || !argv[0]) return darwin_errno(EINVAL);
    *child = {-1, -1, -1, -1};
    if (!current || current->control < 0 || current->task) return darwin_errno(ENOTSUP);
    if (!*path) return darwin_errno(ENOENT);
    NamespacePath directory(cwd ? cwd : ".", AT_FDCWD, true, guestFileRoot());
    if (directory.error()) return darwin_errno(directory.error());
    std::error_code error;
    auto working = fs::canonical(directory.get(), error);
    if (error) return darwin_errno(error.value());
    if (!within(working, current->root)) return darwin_errno(EACCES);
    if (!fs::is_directory(working, error)) return darwin_errno(error ? error.value() : ENOTDIR);
    const auto resolved = working / path;
    NamespacePath executable(resolved.c_str(), AT_FDCWD, true, guestFileRoot());
    if (executable.error()) return darwin_errno(executable.error());
    auto physical = fs::canonical(executable.get(), error);
    if (error) return darwin_errno(error.value());
    if (!within(physical, current->root)) return darwin_errno(EACCES);
    session::TaskCommand request{physical.string(), working.string(), {}, {}, {}};
    size_t length = request.path.size() + request.directory.size();
    auto append = [&](const char *const *values, std::vector<std::string> &out) {
        for (; values && *values; ++values) {
            constexpr size_t limit = 64 * 1024;
            const size_t bytes = strnlen(*values, limit);
            if (bytes >= limit || bytes + 1 > limit || length > limit - bytes - 1) return false;
            length += bytes + 1;
            out.emplace_back(*values, bytes);
        }
        return true;
    };
    std::string payload;
    if (!append(argv, request.arguments) || !append(env, request.environment) ||
        !session::encodeTask(request, payload)) return darwin_errno(E2BIG);
    int pair[2];
    if (socketpair(AF_UNIX, SOCK_SEQPACKET | SOCK_CLOEXEC, 0, pair)) return darwin_errno(errno);
    struct ReplyPair {
        int (&fds)[2];
        int process = -1;
        ~ReplyPair() {
            for (int fd : fds) if (fd >= 0) ::close(fd);
            if (process >= 0) ::close(process);
        }
    } reply{pair};
    std::array<int, session::taskDescriptors> attachments{pair[1], 0, 1, 2};
    for (size_t i = 0; io && i < 3; ++i)
        if (io[i] >= 0) attachments[i + 1] = io[i];
    if (!session::send(current->control, session::Message::taskLaunch, 0, payload, attachments))
        return darwin_errno(errno ? errno : EIO);
    ::close(std::exchange(pair[1], -1));
    using namespace std::chrono;
    const auto deadline = steady_clock::now() + seconds(15);
    session::Frame result;
    if (!session::receive(pair[0], result, 15000, {&reply.process, 1}))
        return darwin_errno(errno == ECONNRESET ? EIO : errno);
    int outcome;
    if (result.type != session::Message::taskStarted || !parseTaskNumber(result.payload, outcome) || !outcome)
        return darwin_errno(EIO);
    if (outcome < 0) return darwin_errno(-outcome);
    const auto remaining = std::max<int64_t>(0, duration_cast<milliseconds>(deadline - steady_clock::now()).count());
    if (!session::receive(pair[0], result, int(remaining)))
        return darwin_errno(errno == ECONNRESET ? ENOEXEC : errno);
    if (result.type != session::Message::taskReady || !result.payload.empty()) return darwin_errno(ENOEXEC);
    child->process = outcome;
    child->report = std::exchange(pair[0], -1);
    child->signal_fd = std::exchange(reply.process, -1);
    return 0;
} catch (const std::bad_alloc &) { return darwin_errno(ENOMEM); }

int NativeImageSession::waitTask(mine_task_process child, int32_t *status, int32_t *signaled) {
    if (child.report < 0 || !status || !signaled) return darwin_errno(EINVAL);
    session::Frame result;
    int timeout = std::numeric_limits<int>::max();
    if (child.signal_fd >= 0) {
        pollfd descriptors[] = {{child.report, POLLIN, 0}, {child.signal_fd, POLLIN, 0}};
        int ready;
        do ready = poll(descriptors, 2, -1); while (ready < 0 && errno == EINTR);
        if (ready < 0) {
            const int error = errno;
            ::close(child.report);
            return darwin_errno(error);
        }
        // The exit callback can follow the kernel notification. Wait for its
        // final status without keeping a dead helper's report alive forever.
        if (descriptors[1].revents) timeout = 1000;
    }
    const bool received = session::receive(child.report, result, timeout);
    const int error = errno;
    ::close(child.report);
    if (!received) return darwin_errno(error == ECONNRESET || error == ETIMEDOUT ? EIO : error);
    int code;
    if (result.type != session::Message::taskExited) return darwin_errno(EIO);
    if (result.payload.starts_with("exit=") && parseTaskNumber(std::string_view(result.payload).substr(5), code)) {
        *status = code;
        *signaled = 0;
    } else if (result.payload.starts_with("signal=") &&
               parseTaskNumber(std::string_view(result.payload).substr(7), code) && code > 0) {
        *status = guest_signal_number(code);
        *signaled = 1;
    } else {
        return darwin_errno(EIO);
    }
    return 0;
}

int NativeImageSession::signalTask(mine_task_process child, int32_t signum) {
#ifdef SYS_pidfd_send_signal
    if (child.signal_fd < 0) return darwin_errno(ENOTSUP);
    const int native = native_signal_number(signum);
    if (native <= 0) return darwin_errno(EINVAL);
    return syscall(SYS_pidfd_send_signal, child.signal_fd, native, nullptr, 0) ? darwin_errno(errno) : 0;
#else
    (void)child;
    (void)signum;
    return darwin_errno(ENOTSUP);
#endif
}

[[noreturn]] void NativeImageSession::exitGuest(int status, int normal) {
    const char *origin = normal ? "exit" : "_exit";
    if (status) traceGuestFrames(origin, uintptr_t(__builtin_frame_address(0)), true);
    current->exitProcess(status, normal, origin);
}

[[noreturn]] void NativeImageSession::exitProcess(int status, bool normal, const char *origin) {
    if (status) {
        OH_LOG_Print(LOG_APP, LOG_WARN, 0x1200, "MineLaunch",
                     "Guest %{public}s status=%{public}d", origin, status);
    }
    if (status && !failedImageCode.empty()) {
        OH_LOG_Print(LOG_APP, LOG_WARN, 0x1200, "MineLaunch",
                     "Guest exit=%{public}u after dlopen %{public}.96s failed with %{public}.64s",
                     unsigned(status) & 255, failedImage.c_str(), failedImageCode.c_str());
    }
    if (status && (!lastInitializedImage.empty() || !lastMissingSymbol.empty())) {
        OH_LOG_Print(LOG_APP, LOG_WARN, 0x1200, "MineLaunch",
                     "Guest exit=%{public}u last initialized image=%{public}.96s last failed dlsym=%{public}.96s",
                     unsigned(status) & 255, lastInitializedImage.c_str(), lastMissingSymbol.c_str());
    }
    if (normal) {
        finalize(nullptr);
        std::fflush(nullptr);
    }
    if (failure) failure(control, "exit=" + std::to_string(status & 255));
    // Each NCP runs one executable. The kernel reclaims mappings and workers
    // together, including dispatch queues whose lifetime follows the process.
    _exit(status);
}

void *NativeImageSession::open(const char *name, int mode) try {
    auto &session = *current;
    std::lock_guard lock(session.imageQueries);
    constexpr int local = 4, noLoad = 0x10, nodelete = 0x80, first = 0x100;
    if (mode & ~0x19f) throw Error("dlopen_mode", "Unsupported dlopen flags.");
    auto acquire = [&](Image &image) -> void * {
        if (image.unloading) throw Error("library_unloading", "The image is being unloaded.");
        if (!(mode & local)) image.hidden_exports = false;
        if (mode & nodelete) image.nodelete = true;
        auto handle = reinterpret_cast<void *>(uintptr_t(&image) | bool(mode & first));
        ++session.handles[handle];
        return handle;
    };
    auto &main = *session.images.front();
    if (!name) return acquire(main);
    const std::string_view requested(name);
    const bool leaf = !requested.empty() && requested.front() != '@' && requested.find('/') == requested.npos;
    for (const auto &loaded : session.images)
        if (((mode & noLoad) && (loaded->file.install_name == name || loaded->file.path == name)) ||
            (leaf && loaded->file.install_name == "@rpath/" + std::string(requested)))
            return acquire(*loaded);
    auto *caller = session.imageContaining(uintptr_t(__builtin_return_address(0)));
    if (!caller) caller = &main;
    fs::path path;
    try {
        path = fs::canonical(locate_image_dependency(name, *caller, &main, session.runtime, session.start, true));
    } catch (const Error &error) {
        if (error.code == "missing_library") {
            if (auto *mapped = loaded_runpath_image(name, session.images)) return acquire(*mapped);
        }
        throw;
    }
    if (auto loaded = session.loaded.find(path.native()); loaded != session.loaded.end())
        return acquire(*loaded->second);
    if (mode & noLoad) throw Error("library_not_loaded", "RTLD_NOLOAD image is not loaded.");
    auto initialCount = session.images.size();
    Image *image;
    try {
        image = &session.load(path, caller->runpaths);
        if (initialCount == session.images.size()) return acquire(*image);
        image->hidden_exports = mode & local;
        session.threads->addTraps(session.prepare(initialCount));
    } catch (...) {
        while (session.images.size() > initialCount) {
            auto &last = *session.images.back();
            if (last.tls_key) unregister_tls(last.tls_key);
            std::erase_if(session.loaded, [&last](const auto &entry) { return entry.second == &last; });
            session.images.pop_back();
        }
        throw;
    }
    session.bootstrapObjc();
    session.notifyObjcMapped();
    session.notifyAdded(initialCount);
    session.initialize(*image);
    lastInitializedImage = image->file.path.filename().string();
    return acquire(*image);
} catch (const Error &failure) {
    loaderError = failure.what();
    const std::string_view file = name ? name : "";
    failedImage = file.substr(file.find_last_of('/') + 1);
    failedImageCode = failure.code;
    return nullptr;
} catch (const std::exception &failure) {
    loaderError = failure.what();
    return nullptr;
}

void *NativeImageSession::symbol(void *handle, const char *symbolName, int) try {
    auto &session = *current;
    if (symbolName && std::string_view(symbolName) == "mine_desktop_menu_fd" && session.desktopMenu)
        return reinterpret_cast<void *>(+[]() -> int { return current->control; });
    if (symbolName && std::string_view(symbolName) == "mine_desktop_menu_exchange" && session.desktopMenu) {
        return reinterpret_cast<void *>(+[](const char *snapshot, size_t length, char *action, size_t capacity) -> int {
            if (snapshot)
                return mine::session::send(current->control, mine::session::Message::mainMenuSync, 0,
                                           std::string_view(snapshot, length)) ? 1 : -1;
            mine::session::Frame frame;
            if (!action || !capacity) return 0;
            if (!mine::session::receive(current->control, frame, 0))
                return errno == ECONNRESET || errno == EBADF ? -1 : 0;
            if (frame.type == mine::session::Message::appleEvent) {
                if (!frame.payload.starts_with("home/Documents/import-")) return 0;
                std::error_code error;
                const auto document = fs::canonical(current->root / frame.payload, error);
                if (error || !within(document, current->root / "home/Documents") ||
                    !fs::is_regular_file(document, error)) return 0;
                frame.payload = "document:" + document.string();
            } else if (frame.type != mine::session::Message::menuAction) {
                return 0;
            }
            if (frame.payload.size() >= capacity) return 0;
            std::memcpy(action, frame.payload.data(), frame.payload.size());
            return static_cast<int>(frame.payload.size());
        });
    }
    std::lock_guard lock(session.imageQueries);
    if (!symbolName) throw Error("missing_symbol", "No symbol name was supplied.");
    const std::string name = "_" + std::string(symbolName);
    const bool next = handle == reinterpret_cast<void *>(-1), self = handle == reinterpret_cast<void *>(-3);
    const auto callerAddress = uintptr_t(__builtin_return_address(0));
    auto address = [&]() -> std::optional<uintptr_t> {
        if (handle == reinterpret_cast<void *>(-2))
            return session.resolve(*session.images.front(), name, -2);
        Image *image;
        if (next || self) {
            image = const_cast<Image *>(session.imageContaining(callerAddress));
            if (!image) throw Error("dl_handle", "Unknown caller for relative symbol lookup.");
        } else {
            if (!session.handles.contains(handle)) throw Error("dl_handle", "Invalid dlopen handle.");
            image = reinterpret_cast<Image *>(uintptr_t(handle) & ~uintptr_t(1));
            if (uintptr_t(handle) & 1) {
                std::unordered_set<Image *> seen;
                return image_export(*image, name, seen, hostExport);
            }
            if (image == session.images.front().get()) return session.resolve(*image, name, -2);
        }
        return search_image_dependencies(*image, name, hostExport, !next);
    }();
    if (!address) {
        constexpr std::string_view identifier =
            "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789_.$";
        if (name.size() <= 96 && name.find_first_not_of(identifier) == name.npos)
            lastMissingSymbol = name;
        throw Error("missing_symbol", "Unable to resolve " + name);
    }
    return reinterpret_cast<void *>(*address);
} catch (const std::exception &failure) {
    loaderError = failure.what();
    return nullptr;
}

char *NativeImageSession::error() {
    if (loaderError.empty()) return nullptr;
    returnedError = std::exchange(loaderError, {});
    return returnedError.data();
}

int NativeImageSession::registerFinalizer(uintptr_t function, void *argument, void *dso, int plain) try {
    auto &session = *current;
    std::lock_guard lock(session.imageQueries);
    if (!session.containsCode(function)) return -1;
    session.finalizers.push_back({function, argument, dso, plain != 0});
    return 0;
} catch (const std::bad_alloc &) {
    return -1;
}

void NativeImageSession::finalize(void *dso, const Image *owner) {
    for (;;) {
        Finalizer entry;
        {
            std::lock_guard lock(imageQueries);
            auto found = std::find_if(finalizers.rbegin(), finalizers.rend(), [&](const Finalizer &item) {
                if (owner) return item.dso == dso || owner->contains(item.function);
                return !dso || item.dso == dso;
            });
            if (found == finalizers.rend()) return;
            entry = *found;
            finalizers.erase(std::next(found).base());
        }
        if (entry.plain) reinterpret_cast<void (*)()>(entry.function)();
        else reinterpret_cast<void (*)(void *)>(entry.function)(entry.argument);
    }
}

bool NativeImageSession::unloadable(const Image &image) const {
    if (!image.initialized || image.initializing || image.unloading || image.nodelete ||
        image.has_objc || image.tls_key || &image == images.front().get())
        return false;
    const auto address = uintptr_t(&image);
    if (handles.contains(reinterpret_cast<void *>(address)) ||
        handles.contains(reinterpret_cast<void *>(address | 1)))
        return false;
    for (const auto &other : images)
        if (other.get() != &image && !other->unloading)
            for (const auto &dependency : other->deps)
                if (dependency.image == &image) return false;
    return true;
}

int NativeImageSession::close(void *handle) try {
    auto &session = *current;
    std::lock_guard lock(session.imageQueries);
    const auto found = session.handles.find(handle);
    if (found == session.handles.end()) throw Error("dl_handle", "Invalid dlopen handle.");
    if (--found->second) return 0;
    session.handles.erase(found);
    auto *image = reinterpret_cast<Image *>(uintptr_t(handle) & ~uintptr_t(1));
    std::vector<Image *> pending{image}, teardown;
    pending.reserve(session.images.size());
    teardown.reserve(session.images.size());
    while (!pending.empty()) {
        auto *candidate = pending.back();
        pending.pop_back();
        if (!session.unloadable(*candidate)) continue;
        teardown.push_back(candidate);
        candidate->unloading = true;
        for (const auto &dependency : candidate->deps)
            if (dependency.image) pending.push_back(dependency.image);
    }
    for (auto *item : teardown) {
        session.finalize(reinterpret_cast<void *>(item->header), item);
        image_terminators(*item, [&](uintptr_t function) {
            if (!session.containsCode(function)) malformed("invalid native termination function");
            reinterpret_cast<void (*)()>(function)();
            return true;
        });
        if (item->add_notified) {
            const auto callbacks = session.removeCallbacks;
            for (auto callback : callbacks)
                callback(reinterpret_cast<const void *>(item->header), long(item->slide));
        }
        session.threads->removeTraps(*item);
        std::erase_if(session.loaded, [item](const auto &entry) { return entry.second == item; });
        std::erase_if(session.images, [item](const auto &entry) { return entry.get() == item; });
    }
    return 0;
} catch (const std::exception &failure) {
    loaderError = failure.what();
    return -1;
}

void NativeImageSession::registerAdd(ImageCallback callback) {
    if (!callback) return;
    auto &session = *current;
    std::lock_guard lock(session.imageQueries);
    session.addCallbacks.push_back(callback);
    const size_t count = session.images.size();
    for (size_t i = 0; i < std::min(count, session.images.size()); ++i) {
        const auto &image = *session.images[i];
        if (image.add_notified && !image.unloading)
            callback(reinterpret_cast<const void *>(image.header), long(image.slide));
    }
}

void NativeImageSession::registerRemove(ImageCallback callback) {
    if (!callback) return;
    std::lock_guard lock(current->imageQueries);
    current->removeCallbacks.push_back(callback);
}

void NativeImageSession::notifyAdded(size_t first) {
    const auto callbacks = addCallbacks;
    const size_t count = images.size();
    for (size_t i = first; i < std::min(count, images.size()); ++i) {
        auto &image = *images[i];
        if (image.add_notified || !image.fixed) continue;
        image.add_notified = true;
        for (auto callback : callbacks)
            callback(reinterpret_cast<const void *>(image.header), long(image.slide));
    }
}

void NativeImageSession::registerObjc(ObjcMapped mapped, ObjcImage initialize, ObjcImage unmap) {
    auto &session = *current;
    std::lock_guard lock(session.imageQueries);
    if (!mapped || !initialize || !unmap || session.objcMapped)
        throw Error("objc_callback", "Invalid Objective-C image notification registration.");
    session.objcMapped = mapped;
    session.objcInitialize = initialize;
    session.objcUnmap = unmap;
    session.notifyObjcMapped();
    for (auto &image : session.images) {
        if (!image->initialized || !image->objc_mapped || image->objc_initialized) continue;
        image->objc_initialized = true;
        initialize(image->file.path.c_str(), reinterpret_cast<const void *>(image->header));
    }
}

void NativeImageSession::notifyObjcMapped() {
    if (!objcMapped) return;
    std::vector<const char *> paths;
    std::vector<const void *> headers;
    for (auto &image : images) {
        if (!image->fixed || !image->has_objc || image->objc_mapped) continue;
        paths.push_back(image->file.path.c_str());
        headers.push_back(reinterpret_cast<const void *>(image->header));
        image->objc_mapped = true;
    }
    if (!headers.empty()) objcMapped(unsigned(headers.size()), paths.data(), headers.data());
}

void NativeImageSession::bootstrapObjc() {
    if (objcBootstrapped ||
        std::none_of(images.begin(), images.end(), [](const auto &image) { return image->has_objc; })) return;
    uintptr_t initializeObjc = 0, initializeSystem = 0;
    for (const auto &image : images) {
        std::unordered_set<Image *> seen;
        if (image->file.install_name == "/usr/lib/libobjc.A.dylib")
            initializeObjc = image_export(*image, "__objc_init", seen, hostExport).value_or(0);
        else if (image->file.install_name == "/usr/lib/libSystem.B.dylib") {
            initializeSystem = image_export(*image, "_mine_libsystem_init", seen, hostExport).value_or(0);
            seen.clear();
            if (const auto slot = image_export(*image, "_environ", seen, hostExport))
                setGuestEnvironmentSlot(reinterpret_cast<char ***>(*slot));
        }
    }
    if (!initializeObjc) return;
    if (!initializeSystem) throw Error("system_bootstrap", "Mine libSystem has no early initialization hook.");
    objcBootstrapped = true;
    reinterpret_cast<void (*)(int, char **, char **)>(initializeSystem)(
        int(arguments.size() - 1), arguments.data(), environment.data());
    reinterpret_cast<void (*)()>(initializeObjc)();
}

void NativeImageSession::map(Image &image) {
    const auto &macho = image.file;
    const uint64_t mask = nativePageMask();
    uint64_t low = UINT64_MAX, high = 0;

    std::vector<std::pair<uint64_t, uint64_t>> intervals;
    for (const auto &segment : macho.segments) {
        if (segment.name == "__PAGEZERO" || !segment.size) continue;
        if ((segment.address & mask) || segment.address > UINT64_MAX - mask ||
            segment.size > UINT64_MAX - segment.address - mask ||
            segment.prot > 7 || (segment.prot & 6) == 6)
            throw Error("probe_segment", "The Mach-O segment cannot be mapped with native page protections.", "input");
        const uint64_t end = (segment.address + segment.size + mask) & ~mask;
        intervals.emplace_back(segment.address, end);
        low = std::min(low, segment.address);
        high = std::max(high, end);
    }
    std::sort(intervals.begin(), intervals.end());
    for (size_t i = 1; i < intervals.size(); ++i)
        if (intervals[i].first < intervals[i - 1].second)
            throw Error("probe_overlap", "Mach-O segments overlap after page alignment.", "input");
    if (high <= low || high - low > 512 * 1024 * 1024)
        throw Error("image_span", "Unsupported native image VM span.", "input");
    image.mapping_size = high - low;
    image.low = low;
    void *allocation = mmap(nullptr, image.mapping_size, PROT_NONE, MAP_PRIVATE | MAP_ANONYMOUS, -1, 0);
    if (allocation == MAP_FAILED) throw Error("image_map", strerror(errno), "host");
    image.mapping = allocation;
    image.slide = reinterpret_cast<uintptr_t>(allocation) - low;
    image.release_mapping = [](Image &item) noexcept { munmap(item.mapping, item.mapping_size); };
    // Give the system crash reporter a module name for anonymous Mach-O code.
    std::string label = macho.filetype == 2 ? "Mine-main-" : "Mine-";
    label += macho.path.filename().string();
    for (char &c : label) {
        if (c < ' ' || c > '~' || std::strchr("[\x5c]$`", c)) c = '_';
    }
    label.resize(std::min<size_t>(label.size(), 79));
    (void)prctl(PR_SET_VMA, PR_SET_VMA_ANON_NAME, allocation, image.mapping_size, label.c_str());
    for (const auto &segment : macho.segments) {
        if (segment.name == "__PAGEZERO" || !segment.size) continue;
        auto *destination = image.address(segment.address, segment.size);
        protectImageSegment(image, segment, PROT_READ | PROT_WRITE, "image_write_protection");
        if (segment.file_size)
            memcpy(destination, macho.bytes().sub(segment.offset, segment.file_size).data.data(), segment.file_size);
        if (!segment.offset && segment.file_size >= 32) image.header = reinterpret_cast<uintptr_t>(destination);
    }
    if (!image.header) malformed("image has no mapped Mach-O header");
}

Image &NativeImageSession::load(const fs::path &path, const std::vector<fs::path> &inherited, bool executable) {
    const bool useTransferredImage = executable && task.has_value();
    const auto canonical = useTransferredImage ? start : fs::canonical(path);
    if (!within(canonical, root))
        throw Error("image_path", "The Mach-O dependency is outside its installed runtime.", "input");
    auto found = loaded.find(canonical.native());
    if (found != loaded.end()) return *found->second;
    auto image = std::make_unique<Image>(useTransferredImage ? taskImage : canonical, cpu_arm64);
    auto &file = image->file;
    file.path = canonical;
    if (file.filetype != (executable ? 2u : 6u) || file.encrypted ||
        file.legacy_relocations || arm64e_subtype(file.subtype))
        throw Error("image_type", "The native loader requires an unencrypted ARM64 executable or dylib.", "input");
    // ZIP staging materializes framework symlinks as ordinary files. Coalesce
    // identical images in the same framework so initializers and classes run once.
    const auto framework = enclosingFramework(canonical);
    if (!executable && !framework.empty() && !file.install_name.empty()) {
        for (const auto &mapped : images) {
            if (mapped->file.install_name != file.install_name ||
                enclosingFramework(mapped->file.path) != framework) continue;
            const auto previous = mapped->file.bytes().data, candidate = file.bytes().data;
            if (std::equal(previous.begin(), previous.end(), candidate.begin(), candidate.end())) {
                loaded.emplace(canonical.native(), mapped.get());
                return *mapped;
            }
        }
    }
    auto &result = *image;
    map(result);
    read_image_exports(result);
    if (canonical == runtime / "usr/lib/libSystem.B.dylib") {
        for (const auto *symbol : {"_pthread_getspecific", "_pthread_self"}) {
            auto entry = result.exports.find(symbol);
            if (entry != result.exports.end() && entry->second.flags == 0) {
                // Each native thread owns its Darwin TSD slots.
                entry->second.value = nativeThreadExport(symbol).value();
                entry->second.flags = 2; // Absolute native address.
            }
        }
    }
    result.has_objc = image_has_objc(result);
    loaded.emplace(canonical.native(), image.get());
    images.push_back(std::move(image));
    configure_image_runpaths(result, start, inherited);
    for (const auto &dependency : file.dependencies) {
        const auto &name = dependency.name;
        if (name == "/usr/lib/mine/libArmHost.dylib") {
            result.deps.push_back({nullptr, true});
            continue;
        }
        fs::path candidate;
        try {
            candidate = locate_image_dependency(name, result, images.front().get(), runtime, start, false);
        } catch (const Error &error) {
            if (error.code == "missing_library") {
                if (auto *mapped = loaded_runpath_image(name, images)) {
                    result.deps.push_back({mapped, false});
                    continue;
                }
            }
            if (!dependency.weak || error.code != "missing_library") throw;
            result.deps.push_back({});
            continue;
        }
        result.deps.push_back({&load(candidate, result.runpaths), false});
    }
    return result;
}

std::optional<uintptr_t> NativeImageSession::resolve(Image &image, const std::string &name,
                                                     int ordinal) {
    std::unordered_set<Image *> seen;
    std::optional<uintptr_t> found;
    if (ordinal > 0) {
        if (size_t(ordinal) > image.deps.size()) malformed("native bind ordinal out of range");
        const auto &dependency = image.deps[ordinal - 1];
        if (dependency.host) found = hostExport(name);
        else if (dependency.image) found = image_export(*dependency.image, name, seen, hostExport);
    } else if (ordinal == 0) {
        found = image_export(image, name, seen, hostExport);
    } else if (ordinal == -1) {
        found = image_export(*images.front(), name, seen, hostExport);
    } else if (ordinal < -3) {
        malformed("invalid native bind ordinal");
    }
    if (!found && (ordinal > 0 || ordinal == -2 || ordinal == -3)) {
        for (const auto &candidate : images) {
            if (candidate->hidden_exports && candidate.get() != &image) continue;
            seen.clear();
            found = image_export(*candidate, name, seen, hostExport);
            if (found) break;
        }
    }
    if (diagnoseCalls && found && name == "___cxa_throw") {
        guestThrow = reinterpret_cast<decltype(guestThrow)>(*found);
        return uintptr_t(&traceThrow);
    }
    return found;
}

void NativeImageSession::traceGuestFrames(const char *reason, uintptr_t frame, bool logFrames) {
    std::unique_lock lock(current->imageQueries, std::try_to_lock);
    if (!lock) return;
    pthread_attr_t attributes;
    void *stack = nullptr;
    size_t bytes = 0;
    if (!pthread_getattr_np(pthread_self(), &attributes)) {
        pthread_attr_getstack(&attributes, &stack, &bytes);
        pthread_attr_destroy(&attributes);
    }
    const auto low = uintptr_t(stack), high = low + bytes;
    for (unsigned index = 0; index < 24 && bytes >= 16 && frame >= low && frame <= high - 16; ++index) {
        if (frame & 15) break;
        const auto *record = reinterpret_cast<const uintptr_t *>(frame);
        if (const auto *image = current->imageContaining(record[1])) {
            if (logFrames && index < 12)
                OH_LOG_Print(LOG_APP, LOG_WARN, 0x1200, "MineException",
                             "%{public}s %{public}u %{public}.96s 0x%{public}lx", reason, index,
                             image->file.path.filename().c_str(), (unsigned long)(record[1] - image->slide));
            std::fprintf(stderr, "mine: %s frame %u %s+0x%lx\n", reason, index,
                         image->file.path.filename().c_str(), (unsigned long)(record[1] - image->slide));
        }
        if (record[0] <= frame) break;
        frame = record[0];
    }
}

void NativeImageSession::traceThrow(void *object, void *type, void (*destructor)(void *)) {
    traceGuestFrames("throw", uintptr_t(__builtin_frame_address(0)), current->diagnoseCalls);
    [[clang::musttail]] return guestThrow(object, type, destructor);
}

[[noreturn]] void NativeImageSession::abortGuest() {
    traceGuestFrames("abort", uintptr_t(__builtin_frame_address(0)), current->diagnoseCalls);
    std::abort();
}


bool NativeImageSession::containsCode(uintptr_t address) const {
    if (address & 3) return false;
    for (const auto &image : images)
        for (const auto &segment : image->file.segments) {
            const uintptr_t start = image->slide + segment.address;
            if ((segment.prot & PROT_EXEC) && address >= start && address - start < segment.file_size)
                return true;
        }
    return false;
}

void NativeImageSession::initialize(Image &image) {
    if (image.initialized || image.initializing) return;
    image.initializing = true;
    for (size_t i = 0; i < image.deps.size(); ++i)
        if (image.deps[i].image && !image.file.dependencies[i].upward)
            initialize(*image.deps[i].image);
    if (objcInitialize && image.objc_mapped && !image.objc_initialized) {
        image.objc_initialized = true;
        objcInitialize(image.file.path.c_str(), reinterpret_cast<const void *>(image.header));
    }
    image_initializers(image, [&](uintptr_t function) {
        if (!containsCode(function)) malformed("native initializer must refer to mapped executable code");
        reinterpret_cast<void (*)(int, char **, char **, char **)>(function)(
            int(arguments.size() - 1), arguments.data(), environment.data(), apple.data());
        return true;
    });
    image.initialized = true;
    image.initializing = false;
}

uintptr_t NativeImageSession::resolveNativeStub(uint64_t offset, uintptr_t cookie) {
    auto &session = *current;
    std::lock_guard lock(session.imageQueries);
    const auto *image = session.imageContaining(cookie);
    if (image) {
        auto binding = image->lazy_binds.find(offset);
        if (binding != image->lazy_binds.end()) {
            const auto target = __atomic_load_n(binding->second.slot, __ATOMIC_ACQUIRE);
            if (target && target != binding->second.helper) return target;
        }
    }
    if (session.failure) session.failure(session.control, "Invalid Darwin lazy stub record");
    _exit(127);
}

GuestTraps NativeImageSession::prepare(size_t first) {
    GuestTraps traps;
    std::map<std::string, std::string> missing;
    const bool applicationRuntime = desktopMenu || task.has_value();
    const ImportResolver resolveImport = [this, &missing, &traps, applicationRuntime](
        Image &image, const std::string &symbol, int ordinal, bool weak, bool exact) {
        auto address = resolve(image, symbol, ordinal);
        if (!address && !weak && ordinal != -3) {
            // A verified function stub can report an unavailable system API
            // on use. Guest bundle dependencies and non-function bindings
            // still require a matching export.
            if ((applicationRuntime || diagnoseCalls) && exact && ordinal > 0 && size_t(ordinal) <= image.deps.size()) {
                const auto &dependency = image.deps[ordinal - 1];
                const auto path = dependency.image ? dependency.image->file.path.lexically_relative(runtime)
                    .generic_string() : std::string{};
                if (dependency.host || (applicationRuntime && (path.starts_with("System/Library/") ||
                                                                path.starts_with("usr/lib/")))) {
                    if (auto stub = image.file.import_stub(symbol))
                        return std::optional<uintptr_t>(patchUnavailableImport(image, *stub, symbol, traps));
                }
            }
            missing.try_emplace(symbol, image.file.path.filename().string());
        }
        return address;
    };
    for (size_t index = first; index < images.size(); ++index) {
        auto &image = images[index];
        rebase_image(*image);
        bind_image(*image, image->file.bind, false, false, false, resolveImport);
        bind_image(*image, image->file.lazy_bind, true, false, true, resolveImport);
        bind_image(*image, image->file.lazy_bind, true, false, false, resolveImport);
        bind_image(*image, image->file.weak_bind, false, true, false, resolveImport);
        fixup_chained_image(*image, resolveImport, {});
    }
    if (!missing.empty()) {
        std::string message = std::to_string(missing.size()) + " unresolved strong imports";
        const size_t maxDiagnostics = (diagnoseCalls || desktopMenu) ? 256 : 6;
        size_t reported = 0;
        for (const auto &[symbol, image] : missing) {
            if (reported < 6) message += "\n" + image + "  " + symbol;
            if (diagnoseCalls || desktopMenu)
                std::fprintf(stderr, "mine: unresolved import %s  %s\n", image.c_str(), symbol.c_str());
            if (++reported == maxDiagnostics) break;
        }
        if ((diagnoseCalls || desktopMenu) && reported < missing.size()) {
            std::fprintf(stderr, "mine: unresolved import report omitted %zu entries\n", missing.size() - reported);
        }
        throw Error("image_symbol", message);
    }
    for (size_t index = first; index < images.size(); ++index) {
        auto &image = images[index];
        patchGuestTraps(*image, traps);
        auto tls = image_tls_template(*image);
        for (auto function : tls.initializers)
            if (!containsCode(function)) malformed("TLS initializer must refer to mapped executable code");
        if (tls.size)
            image->tls_key = register_tls(image->address(tls.address, tls.size), tls.size, tls.alignment,
                                          std::move(tls.initializers));
        install_image_tlv(*image, tls.size, reinterpret_cast<uintptr_t>(&mine_tlv_thunk));
        for (const auto &segment : image->file.segments) {
            if (segment.name == "__PAGEZERO" || !segment.size) continue;
            auto *data = reinterpret_cast<char *>(image->address(segment.address, segment.size));
            if (segment.prot & PROT_EXEC) __builtin___clear_cache(data, data + segment.size);
            protectImageSegment(*image, segment, int(segment.prot), "image_protection");
        }
        image->fixed = true;
    }
    return traps;
}

void NativeImageSession::sampleQuietCommand(const std::atomic<bool> &stop) {
    using namespace std::chrono;
    using namespace std::chrono_literals;
    struct stat output{};
    if (fstat(STDERR_FILENO, &output) || !S_ISREG(output.st_mode)) return;
    auto lastOutput = steady_clock::now();
    off_t previousSize = output.st_size;
    while (!stop.load(std::memory_order_acquire)) {
        std::this_thread::sleep_for(1s);
        if (stop.load(std::memory_order_acquire) || fstat(STDERR_FILENO, &output)) break;
        if (output.st_size != previousSize) {
            previousSize = output.st_size;
            lastOutput = steady_clock::now();
        }
        const auto quietInterval = root == start.parent_path() ? 90s : 12s;
        if (steady_clock::now() - lastOutput < quietInterval) continue;
        const auto snapshots = threads->sample();
        std::unique_lock lock(imageQueries, std::try_to_lock);
        if (!lock) continue;
        const auto print = [&](const char *label, uintptr_t address) {
            if (const auto *image = imageContaining(address)) {
                std::fprintf(stderr, " %s=%s+0x%lx", label, image->file.path.filename().c_str(),
                             (unsigned long)(address - image->slide));
            } else {
                Dl_info info{};
                if (dladdr(reinterpret_cast<void *>(address), &info) && info.dli_fname) {
                    const auto *name = std::strrchr(info.dli_fname, '/');
                    std::fprintf(stderr, " %s=%s+0x%lx", label, name ? name + 1 : info.dli_fname,
                                 (unsigned long)(address - uintptr_t(info.dli_fbase)));
                }
            }
        };
        for (auto snapshot : snapshots) {
            std::fprintf(stderr, "Mine guest thread %d", snapshot.tid);
            print("PC", snapshot.pc);
            print("LR", snapshot.lr);
            std::fputc('\n', stderr);
        }
        lastOutput = steady_clock::now();
    }
}

int NativeImageSession::run() {
    if (const int error = initialize_guest_signals())
        throw Error("guest_signals", strerror(error), "host");
    auto &main = load(start, {}, true);
    select_guest_target_for_image(main.file.minimum_os, {}, main.file.cpu);
    auto traps = prepare(0);
    struct Scope {
        explicit Scope(NativeImageSession &session) { current = &session; }
        ~Scope() {
            setGuestEnvironmentSlot(nullptr);
            current = nullptr;
        }
    } scope(*this);
    GuestFiles files(root, runtime, start);
    if (::chdir(task ? task->directory.c_str() : root.c_str()))
        throw Error("guest_cwd", strerror(errno), "host");
    const auto home = root / "home", temporary = root / "tmp";
    fs::create_directory(home);
    fs::create_directory(temporary);
    // Native distributed notification sockets live in the app's private cache.
    const auto sharedCache = root.parent_path().parent_path();
    if (::setenv("XDG_RUNTIME_DIR", sharedCache.c_str(), 1))
        throw Error("guest_runtime", strerror(errno), "host");
    ::setenv("SSL_CERT_FILE", "/etc/ssl/certs/cacert.pem", 0);
    environmentValues = {"HOME=" + home.string(), "CFFIXED_USER_HOME=" + home.string(),
                         "TMPDIR=" + temporary.string(), "PATH=/usr/bin:/bin", "LANG=C.UTF-8",
                         "SSL_CERT_FILE=/etc/ssl/certs/cacert.pem",
                         "MINE_BUNDLED_HTML_ONLY=1"};
    if (task) environmentValues = std::move(task->environment);
    if (!std::getenv("MINE_WAYLAND_CLIPBOARD_SOCKET"))
        environmentValues.emplace_back("MINE_PASTEBOARD_LOCAL=1");
    if (diagnoseCalls) environmentValues.emplace_back("MINE_TRACE_EXCEPTIONS=1");
    if (diagnoseCalls && std::getenv("WAYLAND_SOCKET")) {
        environmentValues.emplace_back("MINE_TRACE_INPUT=1");
        environmentValues.emplace_back("MINE_TRACE_LAYOUT_PERF=1");
        environmentValues.emplace_back("MINE_TRACE_WINDOW_DAMAGE=1");
        environmentValues.emplace_back("MINE_TRACE_GPU_UI=1");
        ::setenv("MINE_TRACE_GPU_UI", "1", 1);
        ::setenv("MINE_TRACE_GPU_BATCH", "1", 1);
    }
    constexpr std::string_view openDocument = "--mine-open-document=";
    if (!task && !commandLine.empty() && commandLine.front().starts_with(openDocument)) {
        const auto document = fs::canonical(root / commandLine.front().substr(openDocument.size()));
        if (!within(document, root) || !fs::is_regular_file(document))
            throw Error("open_document", "The launch document is outside the staged guest files.", "input");
        environmentValues.emplace_back("MINE_OPEN_DOCUMENT=" + document.string());
        if (diagnoseCalls) {
            environmentValues.emplace_back("MINE_TRACE_BUNDLE_LOOKUP=1");
            environmentValues.emplace_back("MINE_TRACE_EXCEPTION_STACKS=1");
            environmentValues.emplace_back("MINE_TRACE_METAL_ERRORS=1");
            ::setenv("MINE_TRACE_CGL", "1", 1);
        }
        commandLine.erase(commandLine.begin());
    }
    environment.reserve(environmentValues.size() + 1);
    for (auto &value : environmentValues) environment.push_back(value.data());
    environment.push_back(nullptr);
    iokit_set_machine_id_path(root / ".mine-machine-id");
    bootstrap_set_directory(root.native());
    const bool sampleThreads = diagnoseCalls && (!commandLine.empty() || root != start.parent_path());
    GuestThreads threadSession(std::move(traps), control, failure, sampleThreads);
    threads = &threadSession;
    if (!main.file.entry) throw Error("image_entry", "Native executable has no LC_MAIN.", "input");
    uint64_t entryOffset = *main.file.entry;
    for (const auto &segment : main.file.segments) {
        if (!(segment.prot & PROT_EXEC) || entryOffset < segment.offset ||
            entryOffset - segment.offset >= segment.file_size) continue;
        const uint64_t entryAddress = segment.address + entryOffset - segment.offset;
        if (entryAddress & 3) break;
        using Entry = int (*)(int, char **, char **, char **);
        auto entry = reinterpret_cast<Entry>(main.address(entryAddress, 4));
        programName = task ? task->arguments.front() : start.string();
        applePath = "executable_path=" + start.string();
        arguments.reserve(commandLine.size() + 2);
        arguments.push_back(programName.data());
        for (auto &argument : commandLine) arguments.push_back(argument.data());
        arguments.push_back(nullptr);
        apple[0] = applePath.data();
        bootstrapObjc();
        notifyObjcMapped();
        notifyAdded(0);
        if (task && !session::send(control, session::Message::taskReady, 0, {}))
            throw Error("guest_task_start", strerror(errno), "host");
        initialize(main);
        struct Sampler {
            std::atomic<bool> stop{false};
            std::thread thread;
            ~Sampler() {
                if (!thread.joinable()) return;
                stop.store(true, std::memory_order_release);
                thread.join();
            }
        } sampler;
        if (sampleThreads) sampler.thread = std::thread([&] { sampleQuietCommand(sampler.stop); });
        const int status = entry(int(arguments.size() - 1), arguments.data(), environment.data(), apple.data());
        exitProcess(status, true, "LC_MAIN return");
    }
    throw Error("image_entry", "The Mach-O entry is outside executable memory.", "input");
}
} // namespace

extern "C" uintptr_t mine_resolve_native_stub(uint64_t offset, uintptr_t cookie) {
    return NativeImageSession::resolveNativeStub(offset, cookie);
}

int runProbeImage(const std::filesystem::path &file, bool diagnoseCalls, int control, GuestFailure failure,
                  std::vector<std::string> arguments, bool desktopMenu) {
    return NativeImageSession(file, diagnoseCalls, control, failure, std::move(arguments), desktopMenu).run();
}
int runManagedTaskImage(const std::filesystem::path &file, int report, GuestFailure failure,
                        session::TaskCommand task) {
    std::vector<std::string> arguments(task.arguments.begin() + 1, task.arguments.end());
    return NativeImageSession(file, false, report, failure, std::move(arguments), false, std::move(task)).run();
}
} // namespace mine::ohos
