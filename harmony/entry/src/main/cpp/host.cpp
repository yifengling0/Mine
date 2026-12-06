// SPDX-License-Identifier: MIT
#include "platform/ohos/native_image.hpp"
#include "launcher/bundle.hpp"
#include "loader/macho.hpp"
#include "frameworks/CoreGraphics/ImageDecode.h"
#include "session_bus.hpp"
#ifdef MINE_OHOS_DISK_IMAGE
#include "disk_image.hpp"
#endif
#ifdef MINE_OHOS_WINDOW_CLIENT
#include "native_drawable.h"
#include "wayland_probe.h"
#include <native_window/external_window.h>
#endif
#include <AbilityKit/native_child_process.h>
#include <IPCKit/ipc_cremote_object.h>
#include <IPCKit/ipc_cskeleton.h>
#include <hilog/log.h>
#include <napi/native_api.h>
#include <algorithm>
#include <array>
#include <atomic>
#include <cerrno>
#include <chrono>
#include <cmath>
#include <condition_variable>
#include <cstdio>
#include <cstring>
#include <dlfcn.h>
#include <fcntl.h>
#include <filesystem>
#include <iterator>
#include <memory>
#include <mutex>
#include <poll.h>
#include <signal.h>
#include <stdexcept>
#include <string>
#include <sys/socket.h>
#include <sys/stat.h>
#include <sys/syscall.h>
#include <sys/un.h>
#include <sys/random.h>
#include <unordered_map>
#include <unistd.h>
#include <utility>
#include <vector>

namespace {
using mine::session::Frame;
using mine::session::Message;
constexpr int timeoutMs = 10000;
constexpr int commandTimeoutMs = 20 * 60 * 1000;
constexpr std::string_view greeting = "mine-native-arm64";
struct Descriptor {
    int value = -1;
    explicit Descriptor(int fd = -1) : value(fd) {}
    Descriptor(const Descriptor &) = delete;
    Descriptor &operator=(const Descriptor &) = delete;
    Descriptor(Descriptor &&other) noexcept : value(std::exchange(other.value, -1)) {}
    Descriptor &operator=(Descriptor &&other) noexcept {
        if (this != &other) {
            reset();
            value = std::exchange(other.value, -1);
        }
        return *this;
    }
    ~Descriptor() { reset(); }
    void reset() {
        if (value >= 0) close(value);
        value = -1;
    }
};
struct ChildDescriptors {
    Descriptor control, image, output, wayland;
    uint64_t drawableSession = 0;
};

struct ManagedTask {
    uint64_t owner;
    Descriptor report;
    Descriptor process;
};
std::mutex taskMutex;
std::unordered_map<int32_t, ManagedTask> managedTasks;
std::atomic<uint64_t> nextTaskOwner{1};

void managedTaskExited(int32_t pid, int32_t signal) {
    auto task = [&] {
        std::lock_guard lock(taskMutex);
        return managedTasks.extract(pid);
    }();
    if (!task.empty() && signal > 0)
        mine::session::send(task.mapped().report.value, Message::taskExited, 0,
                            "signal=" + std::to_string(signal));
}

bool reportsTaskSignals() {
    static const bool registered = [] {
        using Register = decltype(&OH_Ability_RegisterNativeChildProcessExitCallback);
        auto callback = reinterpret_cast<Register>(
            dlsym(RTLD_DEFAULT, "OH_Ability_RegisterNativeChildProcessExitCallback"));
        return callback && callback(managedTaskExited) == NCP_NO_ERROR;
    }();
    return registered;
}

void stopManagedTask(int32_t pid) {
    using Stop = decltype(&OH_Ability_KillChildProcess);
    const auto stop = reinterpret_cast<Stop>(dlsym(RTLD_DEFAULT, "OH_Ability_KillChildProcess"));
    if (stop) stop(pid);
}

void stopManagedTasks(uint64_t owner) {
    std::vector<int32_t> fallback;
    {
        std::lock_guard lock(taskMutex);
        for (auto it = managedTasks.begin(); it != managedTasks.end();) {
            if (it->second.owner != owner) { ++it; continue; }
            auto task = managedTasks.extract(it++);
#ifdef SYS_pidfd_send_signal
            const int descriptor = task.mapped().process.value;
            if (descriptor >= 0 &&
                (!syscall(SYS_pidfd_send_signal, descriptor, SIGKILL, nullptr, 0) || errno == ESRCH))
                continue;
#endif
            fallback.push_back(task.key());
        }
    }
    for (const auto pid : fallback) stopManagedTask(pid);
}

bool withinGuest(const std::filesystem::path &entry, const std::filesystem::path &root) {
    const auto relative = entry.lexically_relative(root);
    return !relative.empty() && !relative.is_absolute() && *relative.begin() != "..";
}

void launchManagedTask(uint64_t owner, const std::filesystem::path &application, const Frame &frame,
                       const std::array<int, mine::session::taskDescriptors> &received) {
    Descriptor report{received[0]}, input{received[1]}, output{received[2]}, errorOutput{received[3]};
    auto fail = [&](int error, const char *step) {
        OH_LOG_Print(LOG_APP, LOG_WARN, 0x1200, "MineTask", "Guest task failed at %{public}s, errno=%{public}d",
                     step, error);
        mine::session::send(report.value, Message::taskStarted, 0, std::to_string(-error));
    };
    mine::session::TaskCommand task;
    if (!mine::session::decodeTask(frame.payload, task)) { fail(EINVAL, "decode command"); return; }
    std::error_code error;
    const auto executable = std::filesystem::canonical(task.path, error);
    if (error) { fail(error.value(), "resolve executable"); return; }
    const auto working = std::filesystem::canonical(task.directory, error);
    if (error) { fail(error.value(), "resolve working directory"); return; }
    const auto root = mine::ohos::guestRoot(application);
    if (!withinGuest(executable, root) || !withinGuest(working, root)) { fail(EACCES, "guest namespace check"); return; }
    if (!std::filesystem::is_directory(working, error)) { fail(error ? error.value() : ENOTDIR, "working directory check"); return; }
    if (access(executable.c_str(), X_OK)) { fail(errno, "check execute permission"); return; }
    Descriptor image{open(executable.c_str(), O_RDONLY | O_CLOEXEC | O_NOFOLLOW | O_NONBLOCK)};
    if (image.value < 0) { fail(errno, "open executable"); return; }
    struct stat info;
    if (fstat(image.value, &info)) { fail(errno, "stat executable"); return; }
    if (!S_ISREG(info.st_mode)) { fail(EACCES, "check executable type"); return; }
    const auto imageDescriptor = "/proc/self/fd/" + std::to_string(image.value);
    if (std::filesystem::canonical(imageDescriptor, error) != executable || error) { fail(EACCES, "verify executable descriptor"); return; }
    try {
        const mine::MachO metadata(imageDescriptor, mine::cpu_arm64);
        if (metadata.cpu != mine::cpu_arm64 || metadata.filetype != 2 || metadata.encrypted ||
            metadata.legacy_relocations || mine::arm64e_subtype(metadata.subtype) || !metadata.entry) {
            fail(ENOEXEC, "check Mach-O executable");
            return;
        }
    } catch (const std::exception &) { fail(ENOEXEC, "read Mach-O executable"); return; }
    task.guestRoot = root.string();
    task.path = executable.string();
    task.directory = working.string();
    std::string command;
    if (!mine::session::encodeTask(task, command)) { fail(E2BIG, "encode command"); return; }
    int channels[2];
    if (socketpair(AF_UNIX, SOCK_SEQPACKET | SOCK_CLOEXEC, 0, channels)) { fail(errno, "create task channel"); return; }
    Descriptor gateSender{channels[0]}, gateReceiver{channels[1]};
    char reportName[] = "task-report", imageName[] = "image", gateName[] = "task-gate";
    char inputName[] = "task-stdin", outputName[] = "task-stdout", errorName[] = "task-stderr";
    char childCommand[] = "task";
    NativeChildProcess_Fd errorFD{errorName, errorOutput.value, nullptr};
    NativeChildProcess_Fd outputFD{outputName, output.value, &errorFD};
    NativeChildProcess_Fd inputFD{inputName, input.value, &outputFD};
    NativeChildProcess_Fd gateFD{gateName, gateReceiver.value, &inputFD};
    NativeChildProcess_Fd imageFD{imageName, image.value, &gateFD};
    NativeChildProcess_Fd reportFD{reportName, report.value, &imageFD};
    NativeChildProcess_Args args{childCommand, {&reportFD}};
    NativeChildProcess_Options options{};
    int32_t pid = -1;
    const bool monitorSignal = reportsTaskSignals();
    Descriptor signalReport{monitorSignal ? fcntl(report.value, F_DUPFD_CLOEXEC, 0) : -1};
    if (monitorSignal && signalReport.value < 0) { fail(errno, "duplicate task report channel"); return; }
    const auto result = OH_Ability_StartNativeChildProcess("libmine_ohos_host.so:MineManagedTaskChild",
                                                            args, options, &pid);
    if (result != NCP_NO_ERROR || pid <= 0) {
        OH_LOG_Print(LOG_APP, LOG_WARN, 0x1200, "MineTask", "Native child start status=%{public}d", result);
        int mappedError = EIO;
        if (result == NCP_ERR_MAX_CHILD_PROCESSES_REACHED || result == NCP_ERR_BUSY) mappedError = EAGAIN;
        if (result == NCP_ERR_NOT_SUPPORTED || result == NCP_ERR_MULTI_PROCESS_DISABLED) mappedError = ENOTSUP;
        fail(mappedError, "start native child");
        return;
    }
    Descriptor process;
#ifdef SYS_pidfd_open
    process.value = int(syscall(SYS_pidfd_open, pid, 0));
#endif
    if (monitorSignal) {
        std::lock_guard lock(taskMutex);
        managedTasks.insert_or_assign(pid, ManagedTask{owner, std::move(signalReport),
            Descriptor{process.value < 0 ? -1 : fcntl(process.value, F_DUPFD_CLOEXEC, 0)}});
    }
    const auto processAttachment = process.value >= 0 ? std::span<const int>{&process.value, 1} : std::span<const int>{};
    if (!mine::session::send(report.value, Message::taskStarted, 0, std::to_string(pid), processAttachment) ||
        !mine::session::send(gateSender.value, Message::runProbe, 0, command))
        stopManagedTask(pid);
}

bool receiveGuestFrame(int control, uint64_t owner, const std::filesystem::path &application, Frame &result, int timeout) {
    using namespace std::chrono;
    const auto deadline = steady_clock::now() + milliseconds(timeout);
    for (;;) {
        const auto wait = std::max<int64_t>(0, duration_cast<milliseconds>(deadline - steady_clock::now()).count());
        std::array<int, mine::session::taskDescriptors> fds{};
        if (!mine::session::receive(control, result, int(wait), fds)) return false;
        if (result.type != Message::taskLaunch) return true;
        launchManagedTask(owner, application, result, fds);
    }
}

// HSM's GPU children use the Binder-backed NCP entry point. The same
// handoff can carry Mine's existing session and Wayland descriptors.
constexpr uint32_t configureChild = 1;
constexpr uint32_t attachDrawable = 2;
constexpr uint32_t detachDrawable = 3;
constexpr int32_t childProtocolVersion = 2;
using Parcel = std::unique_ptr<OHIPCParcel, decltype(&OH_IPCParcel_Destroy)>;
using Proxy = std::unique_ptr<OHIPCRemoteProxy, decltype(&OH_IPCRemoteProxy_Destroy)>;
struct ChildLaunch {
    std::mutex mutex;
    std::condition_variable changed;
    Proxy proxy{nullptr, OH_IPCRemoteProxy_Destroy};
    bool pending = false, waiting = false;
    int error = 0;
} childLaunch;
struct BinderChild {
    std::mutex mutex;
    std::condition_variable changed;
    ChildDescriptors descriptors;
    bool configured = false, expired = false;
} binderChild;

void childStarted(int status, OHIPCRemoteProxy *remote) {
    Proxy proxy{remote, OH_IPCRemoteProxy_Destroy};
    std::lock_guard lock(childLaunch.mutex);
    if (childLaunch.waiting) {
        childLaunch.error = status;
        childLaunch.proxy = std::move(proxy);
    }
    childLaunch.pending = false;
    childLaunch.changed.notify_all();
}

Proxy createGraphicsChild(int control, int image, int output, int wayland, int32_t &pid,
                          uint64_t drawableSession) {
    using namespace std::chrono_literals;
    Proxy proxy{nullptr, OH_IPCRemoteProxy_Destroy};
    std::unique_lock lock(childLaunch.mutex);
    if (childLaunch.pending || childLaunch.waiting) return proxy;
    childLaunch.pending = childLaunch.waiting = true;
    lock.unlock();
    int status = OH_Ability_CreateNativeChildProcess("libmine_ohos_host.so", childStarted);
    lock.lock();
    if (status) {
        childLaunch.pending = false;
    } else if (!childLaunch.changed.wait_for(lock, 4s, [] { return !childLaunch.pending; })) {
        status = ETIMEDOUT;
    } else {
        status = childLaunch.error;
    }
    childLaunch.waiting = false;
    proxy = std::move(childLaunch.proxy);
    lock.unlock();
    if (!status && !proxy) status = EIO;
    if (!status) {
        Parcel request{OH_IPCParcel_Create(), OH_IPCParcel_Destroy};
        Parcel reply{OH_IPCParcel_Create(), OH_IPCParcel_Destroy};
        if (!request || !reply) {
            status = ENOMEM;
        } else {
            status = OH_IPCParcel_WriteInt32(request.get(), childProtocolVersion);
            for (const int fd : {control, image, output, wayland}) {
                if (!status) status = OH_IPCParcel_WriteFileDescriptor(request.get(), fd);
            }
            if (!status) status = OH_IPCParcel_WriteUint64(request.get(), drawableSession);
            const OH_IPC_MessageOption option{OH_IPC_REQUEST_MODE_SYNC, 0, nullptr};
            if (!status)
                status = OH_IPCRemoteProxy_SendRequest(proxy.get(), configureChild, request.get(), reply.get(), &option);
            if (!status) status = OH_IPCParcel_ReadInt32(reply.get(), &pid);
            if (!status && pid <= 0) status = EIO;
        }
    }
    if (status) proxy.reset();
    OH_LOG_Print(LOG_APP, LOG_INFO, 0x1200, "MineGpu", "CreateNativeChildProcess status=%{public}d", status);
    return proxy;
}

int configureGraphicsChild(uint32_t code, const OHIPCParcel *data, OHIPCParcel *reply, void *) {
    if (!data || !reply || OH_IPCSkeleton_GetCallingUid() != getuid()) return EINVAL;
#ifdef MINE_OHOS_WINDOW_CLIENT
    if (code == attachDrawable || code == detachDrawable) {
        uint32_t surface = 0;
        uint64_t generation = 0;
        if (OH_IPCParcel_ReadUint32(data, &surface) || OH_IPCParcel_ReadUint64(data, &generation) ||
            !surface || !generation) return EINVAL;
        bool accepted = true;
        if (code == attachDrawable) {
            uint32_t width = 0, height = 0;
            NativeWindow *window = nullptr;
            if (OH_IPCParcel_ReadUint32(data, &width) || OH_IPCParcel_ReadUint32(data, &height) ||
                !width || !height || width > 4096 || height > 4096 ||
                OH_NativeWindow_ReadFromParcel(const_cast<OHIPCParcel *>(data), &window) || !window)
                return EINVAL;
            accepted = mine::ohos::AttachDrawable(surface, generation, width, height, window);
            if (!accepted) OH_NativeWindow_DestroyNativeWindow(window);
        } else {
            mine::ohos::DetachDrawable(surface, generation);
        }
        return OH_IPCParcel_WriteInt32(reply, accepted ? 0 : EBUSY);
    }
#endif
    int32_t version = 0;
    if (code != configureChild ||
        OH_IPCParcel_ReadInt32(data, &version) || version != childProtocolVersion) return EINVAL;
    std::lock_guard lock(binderChild.mutex);
    if (binderChild.configured || binderChild.expired) return EBUSY;
    ChildDescriptors received;
    for (auto *fd : {&received.control, &received.image, &received.output, &received.wayland}) {
        if (OH_IPCParcel_ReadFileDescriptor(data, &fd->value) || fd->value < 0) return EINVAL;
    }
    if (OH_IPCParcel_ReadUint64(data, &received.drawableSession)) return EINVAL;
    const int status = OH_IPCParcel_WriteInt32(reply, getpid());
    if (status) return status;
    binderChild.descriptors = std::move(received);
    binderChild.configured = true;
    binderChild.changed.notify_one();
    return 0;
}
#ifdef MINE_OHOS_WINDOW_CLIENT
std::mutex drawableSessionsMutex;
std::unordered_map<std::string, OHIPCRemoteProxy *> drawableSessions;

std::string drawableAppId(uint64_t session) {
    return std::string(mine::ohos::drawableAppIdPrefix) + std::to_string(session);
}

struct DrawableSessionRegistration {
    std::string appId;
    DrawableSessionRegistration(uint64_t session, OHIPCRemoteProxy *remote) {
        if (!session || !remote) return;
        appId = drawableAppId(session);
        std::lock_guard lock(drawableSessionsMutex);
        drawableSessions.emplace(appId, remote);
    }
    ~DrawableSessionRegistration() {
        if (appId.empty()) return;
        std::lock_guard lock(drawableSessionsMutex);
        drawableSessions.erase(appId);
    }
};

bool sendDrawable(std::string_view appId, uint32_t surface, uint64_t generation,
                  uint32_t width, uint32_t height, NativeWindow *window) {
    std::lock_guard lock(drawableSessionsMutex);
    const auto session = drawableSessions.find(std::string(appId));
    if (session == drawableSessions.end()) return false;
    Parcel request{OH_IPCParcel_Create(), OH_IPCParcel_Destroy};
    Parcel reply{OH_IPCParcel_Create(), OH_IPCParcel_Destroy};
    if (!request || !reply || OH_IPCParcel_WriteUint32(request.get(), surface) ||
        OH_IPCParcel_WriteUint64(request.get(), generation) ||
        (window && (OH_IPCParcel_WriteUint32(request.get(), width) ||
                    OH_IPCParcel_WriteUint32(request.get(), height) ||
                    OH_NativeWindow_WriteToParcel(window, request.get())))) return false;
    const OH_IPC_MessageOption option{OH_IPC_REQUEST_MODE_SYNC, 0, nullptr};
    int32_t status = EIO;
    return !OH_IPCRemoteProxy_SendRequest(session->second, window ? attachDrawable : detachDrawable,
                                           request.get(), reply.get(), &option) &&
           !OH_IPCParcel_ReadInt32(reply.get(), &status) && !status;
}
#endif
#ifdef MINE_OHOS_WINDOW_CLIENT
std::mutex inputMutex;
std::unordered_map<uint64_t, int> inputWriters;
struct DetachedSession {
    uint64_t desktop;
    int status = 0;
};
std::unordered_map<uint64_t, DetachedSession> detachedSessions;
std::unordered_map<uint64_t, std::string> desktopSockets;
struct DesktopApplication {
    uint64_t desktop;
    uint64_t session;
    int control;
    int32_t pid;
    std::string key;
    std::string menu;
    bool forceQuitRequested = false;
};
std::unordered_map<std::string, DesktopApplication> desktopApplications;
std::unordered_map<uint64_t, std::string> desktopActive;
std::unordered_map<uint64_t, std::vector<FullscreenWindow>> desktopFullscreenWindows;
#endif

struct Job {
    Descriptor importSource;
    napi_async_work work = nullptr;
    napi_deferred promise = nullptr;
    std::string file, value, error;
    std::vector<std::string> arguments;
    bool diagnoseCalls = false;
    bool readIcon = false;
    bool readTitle = false;
    int iconWidth = 0, iconHeight = 0;
#ifdef MINE_OHOS_WINDOW_CLIENT
    uint64_t surface = 0;
    Descriptor input, inputWriter;
    std::string desktopSocket;
    std::string applicationKey;
    bool desktop = false;
    ~Job() {
        if (inputWriter.value < 0) return;
        std::lock_guard lock(inputMutex);
        if (desktop) desktopSockets.erase(surface);
        inputWriters.erase(surface);
        std::erase_if(detachedSessions, [this](const auto &entry) { return entry.second.desktop == surface; });
    }
#endif
};

void expect(bool valid, const char *message) {
    if (!valid) throw std::runtime_error(message);
}

int descriptorNamed(NativeChildProcess_FdList list, const char *name) {
    unsigned count = 0;
    for (auto *entry = list.head; entry && count++ < 16; entry = entry->next)
        if (entry->fdName && !strcmp(entry->fdName, name)) return entry->fd;
    return -1;
}

struct GuestProgress {
    off_t offset = 0;
    std::string lineBuffer;
    std::string applicationException;
    bool discardPartial = false;

    void emitLine(std::string_view line) {
        if (line.ends_with("fork: Operation not supported (45)")) {
            OH_LOG_Print(LOG_APP, LOG_INFO, 0x1200, "MineLaunch", "Guest fork unavailable");
        }
        constexpr std::string_view exceptionPrefix = "mine: exception leaving application run: ";
        if (line.starts_with(exceptionPrefix)) {
            const auto exception = line.substr(exceptionPrefix.size());
            // Show the exception class. Its reason can contain document data.
            const auto delimiter = exception.find(':');
            constexpr std::string_view nameCharacters = "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789_";
            const auto name = exception.substr(0, delimiter);
            if (!name.empty() && name.size() <= 96 && name.find_first_not_of(nameCharacters) == name.npos)
                applicationException = name;
        }
        if (line.starts_with("  Running ") || line.starts_with("Mine guest thread ") ||
            line.starts_with("Running Multiple CPU Render Test") ||
            line.starts_with("Running Single CPU Render Test") ||
            line.starts_with("Rendering...") || line.starts_with("Minimum test duration:") ||
            line.starts_with("CB ") || line.starts_with("CINEBENCH started") ||
            line.starts_with("Mine WebKit: ") ||
            line.starts_with("mine: open-document ") ||
            line.starts_with("mine: bundle lookup ") ||
            line.starts_with("mine: paint ") ||
            line.starts_with("mine: damage ") ||
            line.starts_with("mine: pointer ") ||
            line.starts_with("mine: menu command ") ||
            line.starts_with("mine: Desktop menu ") ||
            line.starts_with("mine: GLES NativeImage ") ||
            line.starts_with("mine: Wayland bitmap ") ||
            line.starts_with("mine: Wayland window ") ||
            line.starts_with("mine: GPU UI ") ||
            line.starts_with("mine: CGL ") ||
            line.starts_with("mine: image ") ||
            line.starts_with("mine: Metal ") ||
            line.starts_with("mine: IOSurface ") ||
            line.starts_with("mine: unresolved import ") ||
            line.starts_with("mine: nib ") ||
            line.starts_with("mine: exception ") || line.starts_with("libc++abi:") ||
            line.starts_with("libc++abi.dylib:") ||
            line.starts_with("mine: abort frame ") ||
            line.starts_with("mine: throw frame ") ||
            line.starts_with("Assertion failed: ") ||
            line.starts_with("  #") ||
            line.starts_with("mine: layout ") ||
            line.starts_with("mine: http ") ||
            line.starts_with("mine: SecTrust ") ||
            line.starts_with("Command line arguments :") ||
            line == "Single-Core" || line == "Multi-Core") {
            OH_LOG_Print(LOG_APP, LOG_INFO, 0x1200, "MineGuest", "%{public}.*s",
                         int(std::min<size_t>(line.size(), 512)), line.data());
        }
    }

    bool read(int report, size_t limit = 4096) {
        const int savedError = errno;
        char buffer[4096];
        ssize_t size;
        do { size = pread(report, buffer, std::min(limit, sizeof(buffer)), offset); }
        while (size < 0 && errno == EINTR);
        if (size > 0) {
            offset += size;
            lineBuffer.append(buffer, size);
            size_t start = 0;
            for (auto end = lineBuffer.find('\n'); end != std::string::npos; end = lineBuffer.find('\n', start)) {
                const auto line = std::string_view(lineBuffer).substr(start, end - start);
                start = end + 1;
                if (discardPartial) { discardPartial = false; continue; }
                emitLine(line);
            }
            lineBuffer.erase(0, start);
            if (lineBuffer.size() > sizeof(buffer)) {
                lineBuffer.clear();
                discardPartial = true;
            }
        }
        errno = savedError;
        return size > 0;
    }

    void drainFailure(int report) {
        // A crashing child may close the control socket before we catch up
        // with its stderr. Read the last 48 KiB without replaying old lines.
        const int savedError = errno;
        struct stat info{};
        if (fstat(report, &info) == 0 && info.st_size > offset) {
            constexpr off_t tailSize = 48 * 1024;
            if (info.st_size - offset > tailSize) {
                offset = info.st_size - tailSize;
                lineBuffer.clear();
                char previous = 0;
                discardPartial = pread(report, &previous, 1, offset - 1) != 1 || previous != '\n';
            }
            while (offset < info.st_size && read(report, size_t(info.st_size - offset))) {}
        }
        if (!discardPartial && !lineBuffer.empty())
            emitLine(lineBuffer);
        lineBuffer.clear();
        errno = savedError;
    }
};

bool receiveCommandResult(int control, uint64_t owner, int report, int budget, Frame &result,
                          const std::filesystem::path &file) {
    using namespace std::chrono;
    const auto deadline = steady_clock::now() + milliseconds(budget);
    GuestProgress progress;
    for (;;) {
        const auto remaining = duration_cast<milliseconds>(deadline - steady_clock::now()).count();
        if (remaining <= 0) { errno = ETIMEDOUT; return false; }
        const bool ready = receiveGuestFrame(control, owner, file, result, int(std::min<int64_t>(remaining, 1000)));
        progress.read(report);
        if (ready || errno != ETIMEDOUT) return ready;
    }
}

#ifdef MINE_OHOS_WINDOW_CLIENT
void drainRenderLog(int fd, std::string &pending) {
    char buffer[2048];
    for (ssize_t size; (size = read(fd, buffer, sizeof(buffer))) > 0;) {
        pending.append(buffer, size);
        size_t start = 0;
        for (auto end = pending.find('\n'); end != std::string::npos; end = pending.find('\n', start)) {
            OH_LOG_Print(LOG_APP, LOG_INFO, 0x1200, "MineRender", "%{public}.*s",
                         int(std::min<size_t>(end - start, 1024)), pending.data() + start);
            start = end + 1;
        }
        pending.erase(0, start);
        if (pending.size() > sizeof(buffer)) pending.clear();
    }
}

std::string runDesktop(const Job &job) {
    int logs[2];
    expect(pipe2(logs, O_NONBLOCK | O_CLOEXEC) == 0, "Unable to create the desktop log");
    Descriptor reader{logs[0]}, writer{logs[1]};
    std::string renderLog;
    const auto keymap = std::filesystem::path(job.file).parent_path() / "us.xkb";
    WaylandProbe display(job.file.c_str(), writer.value, -1, job.input.value, keymap.c_str(),
                         -1, true, job.surface);
    if (!display) {
        drainRenderLog(reader.value, renderLog);
        throw std::runtime_error("Unable to open the HSM desktop compositor");
    }
    {
        std::lock_guard lock(inputMutex);
        desktopSockets.emplace(job.surface, job.file);
        desktopActive.emplace(job.surface, "");
    }
    while (!display.StopRequested()) {
        display.Dispatch();
        {
            auto active = display.ActiveApplication();
            auto fullscreen = display.FullscreenWindows();
            std::lock_guard lock(inputMutex);
            desktopFullscreenWindows[job.surface] = std::move(fullscreen);
            auto &current = desktopActive[job.surface];
            if (current != active) {
                OH_LOG_Print(LOG_APP, LOG_INFO, 0x1200, "MineMenu", "Wayland focus %{public}s", active.c_str());
                current = std::move(active);
            }
        }
        drainRenderLog(reader.value, renderLog);
        GuestWindowEvent event;
        while (recv(job.inputWriter.value, &event, sizeof(event), MSG_DONTWAIT) == sizeof(event)) {
            if (event.action != GuestWindowAction::Rehosted) continue;
            std::lock_guard lock(inputMutex);
            const auto output = detachedSessions.find(event.surface);
            if (output != detachedSessions.end() && output->second.desktop == job.surface)
                output->second.status = event.width;
        }
        if (!display.StopRequested()) display.WaitForEvents(50);
    }
    {
        std::lock_guard lock(inputMutex);
        desktopSockets.erase(job.surface);
        desktopActive.erase(job.surface);
        desktopFullscreenWindows.erase(job.surface);
    }
    return "桌面已关闭";
}
#endif

std::string run(const Job &job) {
#ifdef MINE_OHOS_WINDOW_CLIENT
    if (job.desktop) return runDesktop(job);
#endif
    const auto &file = job.file;
    const int executable = open(file.c_str(), O_RDONLY | O_CLOEXEC | O_NOFOLLOW);
    expect(executable >= 0, "Unable to open the installed Mach-O probe");
    Descriptor image{executable};
    int sockets[2];
    expect(socketpair(AF_UNIX, SOCK_SEQPACKET | SOCK_CLOEXEC, 0, sockets) == 0,
           "Unable to create the native child control socket");
    Descriptor host{sockets[0]}, child{sockets[1]};
    Descriptor wayland;
#ifdef MINE_OHOS_WINDOW_CLIENT
    Descriptor renderLog, renderReader;
    std::unique_ptr<WaylandProbe> display;
    if (!job.desktopSocket.empty()) {
        sockaddr_un address{.sun_family = AF_UNIX};
        expect(job.desktopSocket.size() < sizeof(address.sun_path), "Desktop socket path is too long");
        std::memcpy(address.sun_path, job.desktopSocket.c_str(), job.desktopSocket.size() + 1);
        wayland.value = socket(AF_UNIX, SOCK_STREAM | SOCK_CLOEXEC, 0);
        expect(wayland.value >= 0 && connect(wayland.value, reinterpret_cast<sockaddr *>(&address), sizeof(address)) == 0,
               "The desktop compositor is unavailable");
    } else if (job.surface) {
        int waylandSockets[2];
        expect(socketpair(AF_UNIX, SOCK_STREAM | SOCK_CLOEXEC, 0, waylandSockets) == 0,
               "Unable to create the Wayland transport");
        Descriptor server{waylandSockets[0]};
        wayland.value = waylandSockets[1];
        int logs[2];
        expect(pipe2(logs, O_NONBLOCK | O_CLOEXEC) == 0, "Unable to create the compositor log");
        renderReader.value = logs[0];
        renderLog.value = logs[1];
        const auto keymap = mine::ohos::guestRoot(file) / "us.xkb";
        display = std::make_unique<WaylandProbe>(nullptr, renderLog.value, -1, job.input.value,
                                                 keymap.c_str(), -1, false, job.surface);
        expect(*display && display->ConnectClient(server.value), "Unable to initialize the HSM compositor");
        server.value = -1;
    }
#endif
    Descriptor log;
    struct OutputPath {
        std::string value;
        ~OutputPath() { if (!value.empty()) unlink(value.c_str()); }
    } logPath;
    bool captureOutput = job.diagnoseCalls || !job.arguments.empty();
#ifdef MINE_OHOS_WINDOW_CLIENT
    captureOutput |= job.surface != 0;
#endif
    if (captureOutput) {
        auto path = (std::filesystem::path(file).parent_path() / "mine-output-XXXXXX").string();
        log.value = mkostemp(path.data(), O_CLOEXEC);
        expect(log.value >= 0, "Unable to capture the guest command output");
        logPath.value = std::move(path);
    }
    char imageName[] = "image", controlName[] = "control", logName[] = "output";
    char waylandName[] = "wayland", command[] = "probe";
    NativeChildProcess_Fd logFd{logName, log.value, nullptr};
    NativeChildProcess_Fd waylandFd{waylandName, wayland.value, log.value < 0 ? nullptr : &logFd};
    NativeChildProcess_Fd socketFd{controlName, child.value,
        wayland.value >= 0 ? &waylandFd : log.value >= 0 ? &logFd : nullptr};
    NativeChildProcess_Fd imageFd{imageName, image.value, &socketFd};
    NativeChildProcess_Args args{command, {&imageFd}};
    NativeChildProcess_Options options{};
    int32_t pid = -1;
    Proxy graphicsChild{nullptr, OH_IPCRemoteProxy_Destroy};
    uint64_t drawableSession = 0;
    if (getrandom(&drawableSession, sizeof(drawableSession), GRND_NONBLOCK) != sizeof(drawableSession))
        drawableSession = 0;
    if (wayland.value >= 0 && log.value >= 0)
        graphicsChild = createGraphicsChild(child.value, image.value, log.value, wayland.value, pid, drawableSession);
#ifdef MINE_OHOS_WINDOW_CLIENT
    DrawableSessionRegistration drawableRegistration(drawableSession, graphicsChild.get());
#endif
    const int status = graphicsChild ? 0 : OH_Ability_StartNativeChildProcess(
        "libmine_ohos_host.so:MineNativeChild", args, options, &pid);
    child.reset();
    image.reset();
    wayland.reset();
    if (status) throw std::runtime_error("Native child start failed with code " + std::to_string(status));
    Frame incoming;
    expect(mine::session::receive(host.value, incoming, timeoutMs) && incoming.type == Message::hello &&
           !incoming.request && incoming.payload == greeting, "Native child protocol handshake failed");
    std::string request(1, job.diagnoseCalls ? '1' : '0');
#ifdef MINE_OHOS_WINDOW_CLIENT
    request += job.desktopSocket;
#endif
    request += '\0';
#ifdef MINE_OHOS_WINDOW_CLIENT
    const auto desktopId = job.desktopSocket.empty() || !drawableSession ? "" :
        std::string(mine::ohos::desktopAppIdPrefix) + std::to_string(drawableSession);
    request += desktopId;
#endif
    request += '\0';
    for (const auto &argument : job.arguments) {
        request += argument;
        request += '\0';
    }
    expect(mine::session::send(host.value, Message::helloReply, 0, greeting) &&
           mine::session::send(host.value, Message::runProbe, 1, request),
           "Unable to send the probe request");
    const int resultBudget = log.value < 0 ? timeoutMs
        : (!job.arguments.empty() && job.arguments.front() == "--sysinfo") ? 30000 : commandTimeoutMs;
    bool received = false;
    std::string applicationException;
    struct StopTasks {
        uint64_t owner;
        ~StopTasks() { stopManagedTasks(owner); }
    } stopTasks{nextTaskOwner.fetch_add(1, std::memory_order_relaxed)};
#ifdef MINE_OHOS_WINDOW_CLIENT
    uint64_t frames = 0;
    if (display) {
        using namespace std::chrono;
        std::string renderLog;
        GuestProgress progress;
        const bool application = mine::ohos::guestRoot(file) != std::filesystem::path(file).parent_path();
        const auto deadline = steady_clock::now() + (application ? minutes(30) : seconds(75));
        while (steady_clock::now() < deadline && !display->StopRequested()) {
            pollfd events[] {{host.value, POLLIN, 0}, {display->EventFd(), POLLIN, 0},
                             {job.input.value, POLLIN, 0}};
            const auto ready = poll(events, 3, 50);
            if (ready < 0 && errno != EINTR) break;
            display->Dispatch();
            drainRenderLog(renderReader.value, renderLog);
            if (log.value >= 0) progress.read(log.value);
            if (events[0].revents) {
                received = receiveGuestFrame(host.value, stopTasks.owner, file, incoming, 0);
                if (received || errno != ETIMEDOUT) break;
            }
        }
        frames = display->SubmittedFrames();
        if (!received) errno = display->StopRequested() ? ECANCELED : ETIMEDOUT;
    } else if (!job.desktopSocket.empty()) {
        const auto &id = desktopId;
        if (drawableSession && !job.applicationKey.empty()) {
            std::lock_guard lock(inputMutex);
            desktopApplications.emplace(id, DesktopApplication{job.surface, drawableSession, host.value, pid,
                                                                 job.applicationKey, {}});
            OH_LOG_Print(LOG_APP, LOG_INFO, 0x1200, "MineMenu", "Registered %{public}s", id.c_str());
        }
        GuestProgress progress;
        for (;;) {
            received = receiveGuestFrame(host.value, stopTasks.owner, file, incoming, 200);
            const int receiveError = errno;
            progress.read(log.value);
            errno = receiveError;
            if (received && incoming.type == Message::mainMenuSync) {
                std::lock_guard lock(inputMutex);
                if (const auto app = desktopApplications.find(id); app != desktopApplications.end()) {
                    if (app->second.menu.empty())
                        OH_LOG_Print(LOG_APP, LOG_INFO, 0x1200, "MineMenu", "Received first app menu %{public}s", id.c_str());
                    app->second.menu = std::move(incoming.payload);
                }
                continue;
            }
            if (received || errno != ETIMEDOUT) break;
            std::lock_guard lock(inputMutex);
            const auto desktop = desktopSockets.find(job.surface);
            if (desktop == desktopSockets.end() || desktop->second != job.desktopSocket) {
                errno = ECANCELED;
                break;
            }
        }
        int result = errno;
        {
            std::lock_guard lock(inputMutex);
            const auto app = desktopApplications.find(id);
            if (app != desktopApplications.end()) {
                if (!received && app->second.forceQuitRequested) result = ECANCELED;
                desktopApplications.erase(app);
            }
        }
        if ((!received && result != ECANCELED) ||
            (received && (incoming.type != Message::probeResult || !incoming.payload.starts_with("exit=")))) {
            progress.drainFailure(log.value);
            applicationException = std::move(progress.applicationException);
        }
        errno = result;
    } else
#endif
    {
        received = log.value < 0 ? receiveGuestFrame(host.value, stopTasks.owner, file, incoming, resultBudget)
            : receiveCommandResult(host.value, stopTasks.owner, log.value, resultBudget, incoming, file);
    }
    const bool timedOut = !received && errno == ETIMEDOUT;
    const bool canceled = !received && errno == ECANCELED;
    if (!received && pid > 0) kill(pid, SIGTERM);
#ifdef MINE_OHOS_WINDOW_CLIENT
    if ((display || !job.desktopSocket.empty()) && canceled) return "窗口已关闭";
#endif
    std::string output;
    if (log.value >= 0) {
        const off_t size = lseek(log.value, 0, SEEK_END);
        if (size > 0) {
            const off_t length = std::min<off_t>(size, 48 * 1024);
            output.resize(length);
            const auto bytes = pread(log.value, output.data(), output.size(), size - length);
            output.resize(bytes < 0 ? 0 : size_t(bytes));
            if (!output.empty()) output.insert(0, "\n");
        }
    }
    if (!received || incoming.type != Message::probeResult || incoming.request != 1) {
        const char *error = timedOut ? "Native child timed out" : "Native child did not return a probe result";
        if (!applicationException.empty())
            throw std::runtime_error("应用启动或运行异常（" + applicationException + "）" + output);
        throw std::runtime_error(error + output);
    }
    if (!incoming.payload.starts_with("exit=")) throw std::runtime_error(incoming.payload + output);
    std::string summary = "NCP " + std::to_string(pid) + " | MineSessionBus v1 | " + incoming.payload;
#ifdef MINE_OHOS_WINDOW_CLIENT
    if (display) summary += " | Wayland frames=" + std::to_string(frames);
#endif
    return summary + output;
}

std::string importBundle(int directory, const std::filesystem::path &destination) {
    namespace fs = std::filesystem;
    const auto source = fs::path("/proc/self/fd") / std::to_string(directory);
    fs::path bundle = destination;
    if (fs::is_directory(source)) {
        expect(destination.extension() == ".app", "请选择完整的 macOS .app 目录");
        fs::copy(source / ".", destination, fs::copy_options::recursive | fs::copy_options::copy_symlinks);
    } else {
#ifdef MINE_OHOS_DISK_IMAGE
        expect(fs::is_regular_file(source) && destination.filename() == "Applications",
               "请选择 macOS 应用的 .dmg 文件");
        bundle = mine::ohos::extractDiskImageApplication(directory, destination);
#else
        throw std::runtime_error("请先解开 DMG，再选择里面的 .app 文件夹");
#endif
    }
    const auto root = fs::canonical(bundle);
    for (const auto &entry : fs::recursive_directory_iterator(root)) {
        if (!entry.is_symlink()) {
            expect(entry.is_directory() || entry.is_regular_file(), "应用包含不支持的文件类型");
            continue;
        }
        const auto target = fs::read_symlink(entry.path());
        const auto resolved = fs::weakly_canonical(entry.path().parent_path() / target).lexically_relative(root);
        expect(!target.is_absolute() && !resolved.empty() && *resolved.begin() != "..",
               "应用内符号链接指向包外");
    }
    std::string title, identifier;
    const auto executable = mine::application(root, nullptr, &title, &identifier);
    const mine::MachO image(executable, mine::cpu_arm64);
    expect(image.cpu == mine::cpu_arm64 && image.filetype == 2 && !image.encrypted,
           "应用需要可直接运行的 macOS ARM64 可执行文件");
    if (title.empty()) title = root.stem().string();
    const auto relative = executable.lexically_relative(root.parent_path().parent_path());
    return "{\"title\":" + mine::json(title) + ",\"identifier\":" + mine::json(identifier) +
           ",\"executable\":" + mine::json(relative.generic_string()) + "}";
}

void readBundleIcon(Job &job) {
    namespace fs = std::filesystem;
    const auto root = fs::canonical(job.file);
    std::string name;
    mine::application(root, nullptr, nullptr, nullptr, &name);
    const auto lowerAscii = [](std::string text) {
        for (char &ch : text) {
            if (ch >= 'A' && ch <= 'Z') ch = static_cast<char>(ch - 'A' + 'a');
        }
        return text;
    };
    const auto resources = root / "Contents/Resources";
    std::error_code error;
    fs::path icon;
    const auto tryCandidate = [&](const fs::path &candidate) -> bool {
        std::error_code ec;
        const auto resolved = fs::canonical(candidate, ec);
        if (ec || !fs::is_regular_file(resolved, ec)) return false;
        const auto rel = resolved.lexically_relative(root);
        if (rel.empty() || *rel.begin() == "..") return false;
        icon = resolved;
        return true;
    };
    const bool validName = !name.empty() && fs::path(name).filename() == name && name != "." && name != "..";
    if (validName) {
        if (!tryCandidate(resources / name) &&
            !tryCandidate(resources / (name + ".icns")) &&
            !tryCandidate(resources / (name + ".png"))) {
            const std::string want = lowerAscii(name);
            const std::string wantIcns = want + ".icns";
            const std::string wantPng = want + ".png";
            for (const auto &entry : fs::directory_iterator(resources, error)) {
                if (error) break;
                const std::string fname = lowerAscii(entry.path().filename().string());
                if ((fname == want || fname == wantIcns || fname == wantPng) && tryCandidate(entry.path())) break;
            }
        }
    }
    if (icon.empty()) {
        fs::path bestIcns;
        uintmax_t bestSize = 0;
        error.clear();
        for (const auto &entry : fs::directory_iterator(resources, error)) {
            if (error) break;
            const std::string fname = lowerAscii(entry.path().filename().string());
            if (fname.size() > 5 && fname.compare(fname.size() - 5, 5, ".icns") == 0) {
                if (fname == "appicon.icns" && tryCandidate(entry.path())) break;
                std::error_code szErr;
                const auto sz = entry.file_size(szErr);
                if (!szErr && sz > bestSize && sz <= 16 * 1024 * 1024) {
                    bestSize = sz;
                    bestIcns = entry.path();
                }
            }
        }
        if (icon.empty() && !bestIcns.empty()) tryCandidate(bestIcns);
    }
    if (icon.empty()) return;
    const auto size = fs::file_size(icon, error);
    if (error || !size || size > 16 * 1024 * 1024) return;
    std::string bytes(size, '\0');
    if (!std::ifstream(icon, std::ios::binary).read(bytes.data(), bytes.size())) return;
    int width = 0, height = 0;
    std::unique_ptr<uint32_t, decltype(&free)> pixels(
        mineDecodeBitmap(bytes.data(), bytes.size(), &width, &height), free);
    if (!pixels || width <= 0 || height <= 0) return;
    constexpr int kTargetMax = 256;
    const int longest = std::max({width, height, kTargetMax});
    job.iconWidth = std::max(1, width * kTargetMax / longest);
    job.iconHeight = std::max(1, height * kTargetMax / longest);
    job.value.resize(static_cast<size_t>(job.iconWidth) * job.iconHeight * 4);
    auto *out = reinterpret_cast<unsigned char *>(job.value.data());
    for (int y = 0; y < job.iconHeight; ++y) {
        const int y0 = y * height / job.iconHeight;
        const int y1 = std::max(y0 + 1, (y + 1) * height / job.iconHeight);
        for (int x = 0; x < job.iconWidth; ++x) {
            const int x0 = x * width / job.iconWidth;
            const int x1 = std::max(x0 + 1, (x + 1) * width / job.iconWidth);
            uint64_t sr = 0, sg = 0, sb = 0, sa = 0;
            uint64_t count = 0;
            for (int sy = y0; sy < y1; ++sy) {
                const uint32_t *row = pixels.get() + static_cast<size_t>(sy) * width;
                for (int sx = x0; sx < x1; ++sx) {
                    const uint32_t p = row[sx];
                    sr += (p >> 16) & 0xffu;
                    sg += (p >> 8) & 0xffu;
                    sb += p & 0xffu;
                    sa += (p >> 24) & 0xffu;
                    ++count;
                }
            }
            *out++ = static_cast<unsigned char>(sr / count);
            *out++ = static_cast<unsigned char>(sg / count);
            *out++ = static_cast<unsigned char>(sb / count);
            *out++ = static_cast<unsigned char>(sa / count);
        }
    }
}

void execute(napi_env, void *data) {
    auto &job = *static_cast<Job *>(data);
    try {
        if (job.readIcon) readBundleIcon(job);
        else if (job.readTitle) {
            const auto bundle = std::filesystem::canonical(job.file);
            mine::application(bundle, nullptr, &job.value);
            if (job.value.empty()) job.value = bundle.stem().string();
        }
        else job.value = job.importSource.value >= 0 ? importBundle(job.importSource.value, job.file) : run(job);
    }
    catch (const std::exception &error) { job.error = error.what(); }
}

void complete(napi_env env, napi_status status, void *data) {
    std::unique_ptr<Job> job(static_cast<Job *>(data));
    if (status != napi_ok && job->error.empty()) job->error = "The native probe did not complete";
    napi_value message;
    const auto &body = job->error.empty() ? job->value : job->error;
    if (job->readIcon && job->error.empty()) {
        napi_get_undefined(env, &message);
        if (!body.empty()) {
            void *data = nullptr;
            napi_value buffer, width, height;
            if (napi_create_arraybuffer(env, body.size(), &data, &buffer) == napi_ok &&
                napi_create_int32(env, job->iconWidth, &width) == napi_ok &&
                napi_create_int32(env, job->iconHeight, &height) == napi_ok &&
                napi_create_object(env, &message) == napi_ok) {
                std::memcpy(data, body.data(), body.size());
                napi_set_named_property(env, message, "pixels", buffer);
                napi_set_named_property(env, message, "width", width);
                napi_set_named_property(env, message, "height", height);
            }
        }
    } else {
        napi_create_string_utf8(env, body.data(), body.size(), &message);
    }
    if (job->error.empty()) {
        napi_resolve_deferred(env, job->promise, message);
    } else {
        napi_value error;
        napi_create_error(env, nullptr, message, &error);
        napi_reject_deferred(env, job->promise, error);
    }
    napi_delete_async_work(env, job->work);
}

napi_value scheduleJob(napi_env env, std::unique_ptr<Job> job) {
    napi_value promise, name;
    if (napi_create_promise(env, &job->promise, &promise) != napi_ok ||
        napi_create_string_utf8(env, "Mine guest application", NAPI_AUTO_LENGTH, &name) != napi_ok ||
        napi_create_async_work(env, nullptr, name, execute, complete, job.get(), &job->work) != napi_ok) {
        napi_throw_error(env, nullptr, "Unable to schedule the guest application task");
        return nullptr;
    }
    if (napi_queue_async_work(env, job->work) != napi_ok) {
        napi_delete_async_work(env, job->work);
        napi_throw_error(env, nullptr, "Unable to start the guest application task");
        return nullptr;
    }
    job.release();
    return promise;
}

template <bool ReadIcon>
napi_value applicationPresentation(napi_env env, napi_callback_info info) {
    size_t count = 1, length = 0;
    napi_value argument;
    char path[4096];
    if (napi_get_cb_info(env, info, &count, &argument, nullptr, nullptr) != napi_ok || count != 1 ||
        napi_get_value_string_utf8(env, argument, nullptr, 0, &length) != napi_ok ||
        !length || length >= sizeof(path) ||
        napi_get_value_string_utf8(env, argument, path, sizeof(path), &length) != napi_ok ||
        std::memchr(path, '\0', length)) {
        napi_throw_type_error(env, nullptr, "Invalid application bundle path");
        return nullptr;
    }
    auto job = std::make_unique<Job>();
    job->readIcon = ReadIcon;
    job->readTitle = !ReadIcon;
    job->file.assign(path, length);
    return scheduleJob(env, std::move(job));
}

napi_value copyApplication(napi_env env, napi_callback_info info) {
    size_t count = 2, length = 0;
    napi_value arguments[2];
    int32_t source;
    char destination[4096];
    if (napi_get_cb_info(env, info, &count, arguments, nullptr, nullptr) != napi_ok || count != 2 ||
        napi_get_value_int32(env, arguments[0], &source) != napi_ok || source < 0 ||
        napi_get_value_string_utf8(env, arguments[1], nullptr, 0, &length) != napi_ok ||
        !length || length >= sizeof(destination) ||
        napi_get_value_string_utf8(env, arguments[1], destination, sizeof(destination), &length) != napi_ok ||
        std::memchr(destination, '\0', length)) {
        napi_throw_type_error(env, nullptr, "Invalid application import paths");
        return nullptr;
    }
    auto job = std::make_unique<Job>();
    job->importSource.value = fcntl(source, F_DUPFD_CLOEXEC, 0);
    if (job->importSource.value < 0) {
        napi_throw_error(env, nullptr, "Unable to open the selected application");
        return nullptr;
    }
    job->file.assign(destination, length);
    return scheduleJob(env, std::move(job));
}

napi_value diskImageImportAvailable(napi_env env, napi_callback_info) {
#ifdef MINE_OHOS_DISK_IMAGE
    constexpr bool available = true;
#else
    constexpr bool available = false;
#endif
    napi_value result;
    return napi_get_boolean(env, available, &result) == napi_ok ? result : nullptr;
}

napi_value openGuestDocument(napi_env env, napi_callback_info info) {
    size_t count = 3, rootLength = 0, relativeLength = 0;
    napi_value arguments[3];
    char root[4096], relative[4096];
    bool directory;
    if (napi_get_cb_info(env, info, &count, arguments, nullptr, nullptr) != napi_ok || count != 3 ||
        napi_get_value_string_utf8(env, arguments[0], root, sizeof(root), &rootLength) != napi_ok ||
        !rootLength || rootLength >= sizeof(root) - 1 || std::memchr(root, '\0', rootLength) ||
        napi_get_value_string_utf8(env, arguments[1], relative, sizeof(relative), &relativeLength) != napi_ok ||
        relativeLength >= sizeof(relative) - 1 || std::memchr(relative, '\0', relativeLength) ||
        napi_get_value_bool(env, arguments[2], &directory) != napi_ok) {
        napi_throw_type_error(env, nullptr, "文档路径无效");
        return nullptr;
    }
    constexpr int dirFlags = O_RDONLY | O_CLOEXEC | O_DIRECTORY | O_NOFOLLOW;
    Descriptor fd(open(root, dirFlags));
    for (const char *parent : {"guest", "home", "Documents"}) {
        if (fd.value < 0) break;
        fd = Descriptor(openat(fd.value, parent, dirFlags));
    }
    const std::filesystem::path path(relative);
    for (auto component = path.begin(); component != path.end() && fd.value >= 0; ++component) {
        const auto &name = *component;
        if (name.empty() || name == "." || name == ".." || name == "/") {
            fd.reset();
            break;
        }
        const bool isParent = std::next(component) != path.end();
        fd = Descriptor(openat(fd.value, name.c_str(), isParent || directory ? dirFlags :
            O_RDONLY | O_CLOEXEC | O_NOFOLLOW | O_NONBLOCK));
    }
    struct stat details{};
    if (fd.value < 0 || fstat(fd.value, &details) ||
        !(directory ? S_ISDIR(details.st_mode) : S_ISREG(details.st_mode))) {
        napi_throw_error(env, nullptr, "文档或目录已不可访问");
        return nullptr;
    }
    napi_value result;
    if (napi_create_int32(env, fd.value, &result) != napi_ok) return nullptr;
    fd.value = -1;
    return result;
}

napi_value runProbe(napi_env env, napi_callback_info info) {
    size_t count = 6, length = 0;
    napi_value arguments[6];
    if (napi_get_cb_info(env, info, &count, arguments, nullptr, nullptr) != napi_ok || !count ||
        napi_get_value_string_utf8(env, arguments[0], nullptr, 0, &length) != napi_ok ||
        length == 0 || length > 4096) {
        napi_throw_type_error(env, nullptr, "Provide the installed Mach-O probe path");
        return nullptr;
    }
    auto job = std::make_unique<Job>();
    if (count >= 2 && napi_get_value_bool(env, arguments[1], &job->diagnoseCalls) != napi_ok) {
        napi_throw_type_error(env, nullptr, "Invalid probe binding mode");
        return nullptr;
    }
    job->file.resize(length + 1);
    if (napi_get_value_string_utf8(env, arguments[0], job->file.data(), job->file.size(), &length) != napi_ok) {
        napi_throw_type_error(env, nullptr, "Invalid Mach-O probe path");
        return nullptr;
    }
    job->file.resize(length);
    if (count >= 3) {
        uint32_t argumentCount;
        if (napi_get_array_length(env, arguments[2], &argumentCount) != napi_ok || argumentCount > 32) {
            napi_throw_type_error(env, nullptr, "Provide up to 32 guest arguments");
            return nullptr;
        }
        for (uint32_t index = 0; index < argumentCount; ++index) {
            napi_value argument;
            char value[1025];
            if (napi_get_element(env, arguments[2], index, &argument) != napi_ok ||
                napi_get_value_string_utf8(env, argument, nullptr, 0, &length) != napi_ok || length >= sizeof(value) ||
                napi_get_value_string_utf8(env, argument, value, sizeof(value), &length) != napi_ok ||
                std::memchr(value, '\0', length)) {
                napi_throw_type_error(env, nullptr, "Invalid guest argument");
                return nullptr;
            }
            job->arguments.emplace_back(value, length);
        }
    }
    if (count >= 4) {
#ifdef MINE_OHOS_WINDOW_CLIENT
        int32_t mode = 0;
        if (count >= 5 && (napi_get_value_int32(env, arguments[4], &mode) != napi_ok || mode < 0 || mode > 2)) {
            napi_throw_type_error(env, nullptr, "Invalid compositor session mode");
            return nullptr;
        }
        job->desktop = mode == 1;
        std::lock_guard lock(inputMutex);
        char surface[24];
        if (napi_get_value_string_utf8(env, arguments[3], surface, sizeof(surface), &length) != napi_ok ||
            !length || length > 20 ||
            std::string_view(surface, length).find_first_not_of("0123456789") != std::string_view::npos ||
            !(errno = 0, job->surface = strtoull(surface, nullptr, 10)) || errno) {
            napi_throw_error(env, nullptr, "The Harmony surface is invalid");
            return nullptr;
        }
        if (mode == 2) {
            const auto desktop = desktopSockets.find(job->surface);
            if (desktop == desktopSockets.end()) {
                napi_throw_error(env, nullptr, "The desktop compositor is starting or closed");
                return nullptr;
            }
            job->desktopSocket = desktop->second;
            if (count >= 6) {
                char key[4096];
                if (napi_get_value_string_utf8(env, arguments[5], key, sizeof(key), &length) != napi_ok ||
                    !length || length >= sizeof(key) - 1 || std::memchr(key, '\0', length)) {
                    napi_throw_type_error(env, nullptr, "Invalid desktop application key");
                    return nullptr;
                }
                job->applicationKey.assign(key, length);
            }
        } else {
            int inputs[2];
            if (inputWriters.contains(job->surface) ||
                socketpair(AF_UNIX, SOCK_SEQPACKET | SOCK_NONBLOCK | SOCK_CLOEXEC, 0, inputs)) {
                napi_throw_error(env, nullptr, "Unable to create the window input channel");
                return nullptr;
            }
            job->input.value = inputs[0];
            job->inputWriter.value = inputs[1];
            inputWriters.emplace(job->surface, job->inputWriter.value);
        }
#else
        napi_throw_error(env, nullptr, "Wayland support is unavailable in this build");
        return nullptr;
#endif
    }
    return scheduleJob(env, std::move(job));
}

#ifdef MINE_OHOS_WINDOW_CLIENT
std::string readText(napi_env env, napi_value value, size_t limit) {
    size_t length = 0;
    if (napi_get_value_string_utf8(env, value, nullptr, 0, &length) != napi_ok || !length || length > limit)
        return {};
    std::string result(length, '\0');
    if (napi_get_value_string_utf8(env, value, result.data(), length + 1, &length) != napi_ok ||
        result.find('\0') != std::string::npos) return {};
    return result;
}

// The caller holds inputMutex. A fullscreen menu belongs to its window even
// when the desktop and the fullscreen page have different focused guests.
DesktopApplication *menuApplication(uint64_t desktop, const std::string &token) {
    std::string appId;
    if (token.empty()) {
        const auto active = desktopActive.find(desktop);
        if (active != desktopActive.end()) appId = active->second;
    } else {
        const auto fullscreen = desktopFullscreenWindows.find(desktop);
        if (fullscreen != desktopFullscreenWindows.end()) {
            for (const auto &window : fullscreen->second) {
                if (std::to_string(window.token) == token) {
                    appId = window.appId;
                    break;
                }
            }
        }
    }
    const auto app = desktopApplications.find(appId);
    return app != desktopApplications.end() && app->second.desktop == desktop ? &app->second : nullptr;
}

napi_value desktopMenu(napi_env env, napi_callback_info info) {
    napi_value args[2], result;
    size_t count = 2;
    std::string menu, key;
    if (napi_get_cb_info(env, info, &count, args, nullptr, nullptr) == napi_ok && count) {
        const auto surface = readText(env, args[0], 20);
        const auto token = count == 2 ? readText(env, args[1], 20) : std::string{};
        std::lock_guard lock(inputMutex);
        if (const auto *app = menuApplication(strtoull(surface.c_str(), nullptr, 10), token)) {
            key = app->key;
            menu = app->menu;
        }
    }
    const auto snapshot = "{\"key\":" + mine::json(key) + ",\"menu\":" + (menu.empty() ? "null" : menu) + "}";
    napi_create_string_utf8(env, snapshot.data(), snapshot.size(), &result);
    return result;
}

napi_value desktopMenuAction(napi_env env, napi_callback_info info) {
    napi_value args[4], result;
    size_t count = 4;
    bool accepted = false;
    if (napi_get_cb_info(env, info, &count, args, nullptr, nullptr) == napi_ok && count >= 3) {
        const auto surface = readText(env, args[0], 20);
        const auto key = readText(env, args[1], 4096);
        const auto action = readText(env, args[2], 240);
        const auto token = count == 4 ? readText(env, args[3], 20) : std::string{};
        const auto desktop = strtoull(surface.c_str(), nullptr, 10);
        std::lock_guard lock(inputMutex);
        if (!key.empty() && !action.empty()) {
            const auto *app = menuApplication(desktop, token);
            if (app && app->key == key)
                accepted = mine::session::send(app->control, Message::menuAction, 0, action);
        }
    }
    napi_get_boolean(env, accepted, &result);
    return result;
}

napi_value desktopOpenDocument(napi_env env, napi_callback_info info) {
    napi_value args[3], result;
    size_t count = 3;
    bool accepted = false;
    if (napi_get_cb_info(env, info, &count, args, nullptr, nullptr) == napi_ok && count == 3) {
        const auto surface = readText(env, args[0], 20);
        const auto key = readText(env, args[1], 4096);
        const auto document = readText(env, args[2], 4096);
        const auto desktop = strtoull(surface.c_str(), nullptr, 10);
        if (!key.empty() && document.starts_with("home/Documents/import-")) {
            std::lock_guard lock(inputMutex);
            for (const auto &[id, app] : desktopApplications) {
                if (app.desktop != desktop || app.key != key) continue;
                accepted = mine::session::send(app.control, Message::appleEvent, 0, document);
                break;
            }
        }
    }
    napi_get_boolean(env, accepted, &result);
    return result;
}

napi_value activateDesktopApplication(napi_env env, napi_callback_info info) {
    napi_value args[2], result;
    size_t count = 2;
    bool accepted = false;
    if (napi_get_cb_info(env, info, &count, args, nullptr, nullptr) == napi_ok && count == 2) {
        const auto surface = readText(env, args[0], 20);
        const auto key = readText(env, args[1], 4096);
        const auto desktop = strtoull(surface.c_str(), nullptr, 10);
        std::lock_guard lock(inputMutex);
        const auto writer = inputWriters.find(desktop);
        if (writer != inputWriters.end() && !key.empty()) {
            for (const auto &[id, app] : desktopApplications) {
                if (app.desktop != desktop || app.key != key) continue;
                WaylandInputEvent event{};
                event.control = WaylandControl::ActivateApplication;
                event.detachedSurface = app.session;
                accepted = send(writer->second, &event, sizeof(event), MSG_DONTWAIT | MSG_NOSIGNAL) == sizeof(event);
                if (accepted) mine::session::send(app.control, Message::menuAction, 0, "activate");
                break;
            }
        }
    }
    napi_get_boolean(env, accepted, &result);
    return result;
}

napi_value terminateDesktopApplication(napi_env env, napi_callback_info info) {
    napi_value args[3], result;
    size_t count = 3;
    bool accepted = false, force = false;
    if (napi_get_cb_info(env, info, &count, args, nullptr, nullptr) == napi_ok && count == 3 &&
        napi_get_value_bool(env, args[2], &force) == napi_ok) {
        const auto surface = readText(env, args[0], 20);
        const auto key = readText(env, args[1], 4096);
        const auto desktop = strtoull(surface.c_str(), nullptr, 10);
        std::lock_guard lock(inputMutex);
        for (auto &[id, app] : desktopApplications) {
            if (!desktop || key.empty() || app.desktop != desktop || app.key != key) continue;
            accepted = force ? (app.pid > 0 && kill(app.pid, SIGKILL) == 0)
                             : mine::session::send(app.control, Message::menuAction, 0, "quit");
            if (accepted && force) app.forceQuitRequested = true;
            break;
        }
    }
    napi_get_boolean(env, accepted, &result);
    return result;
}

bool SendInput(const char *id, WaylandInputEvent event) {
    errno = 0;
    const auto surface = strtoull(id, nullptr, 10);
    if (errno) return false;
    std::lock_guard lock(inputMutex);
    const auto detached = detachedSessions.find(surface);
    if (detached != detachedSessions.end()) event.detachedSurface = surface;
    const auto writer = inputWriters.find(detached == detachedSessions.end() ? surface : detached->second.desktop);
    return writer != inputWriters.end() &&
        send(writer->second, &event, sizeof(event), MSG_DONTWAIT | MSG_NOSIGNAL) == sizeof(event);
}

napi_value desktopFullscreen(napi_env env, napi_callback_info info) {
    napi_value args[2], result;
    size_t count = 2;
    std::string tokens;
    if (napi_get_cb_info(env, info, &count, args, nullptr, nullptr) == napi_ok && count) {
        const auto surface = readText(env, args[0], 20);
        const auto key = count == 2 ? readText(env, args[1], 4096) : std::string{};
        const auto desktop = strtoull(surface.c_str(), nullptr, 10);
        std::lock_guard lock(inputMutex);
        const auto found = desktopFullscreenWindows.find(desktop);
        if (found != desktopFullscreenWindows.end()) {
            for (const auto &window : found->second) {
                if (!key.empty()) {
                    const auto app = desktopApplications.find(window.appId);
                    if (app == desktopApplications.end() || app->second.desktop != desktop || app->second.key != key)
                        continue;
                }
                if (!tokens.empty()) tokens += ',';
                tokens += std::to_string(window.token);
            }
        }
    }
    napi_create_string_utf8(env, tokens.data(), tokens.size(), &result);
    return result;
}

napi_value rehostWindow(napi_env env, napi_callback_info info) {
    size_t count = 4;
    napi_value args[4], result;
    auto readSurface = [&](napi_value argument) -> uint64_t {
        size_t length = 0;
        char id[22];
        if (napi_get_value_string_utf8(env, argument, id, sizeof(id), &length) != napi_ok ||
            !length || length > 20 || strspn(id, "0123456789") != length) return 0;
        errno = 0;
        const auto value = strtoull(id, nullptr, 10);
        return errno ? 0 : value;
    };
    bool accepted = false, detach = false;
    if (napi_get_cb_info(env, info, &count, args, nullptr, nullptr) == napi_ok && count >= 3 &&
        napi_get_value_bool(env, args[2], &detach) == napi_ok) {
        const auto desktop = readSurface(args[0]), output = readSurface(args[1]);
        std::lock_guard lock(inputMutex);
        const auto writer = inputWriters.find(desktop);
        if (output && desktopSockets.contains(desktop) && writer != inputWriters.end()) {
            WaylandInputEvent event {};
            event.control = detach ? WaylandControl::DetachWindow : WaylandControl::ReturnWindow;
            event.detachedSurface = output;
            if (count == 4) event.windowToken = readSurface(args[3]);
            accepted = send(writer->second, &event, sizeof(event), MSG_DONTWAIT | MSG_NOSIGNAL) == sizeof(event);
            if (accepted && detach) detachedSessions.insert_or_assign(output, DetachedSession{desktop});
            if (accepted && !detach) detachedSessions.erase(output);
        }
    }
    napi_get_boolean(env, accepted, &result);
    return result;
}

napi_value detachedWindowStatus(napi_env env, napi_callback_info info) {
    size_t count = 1, length = 0;
    napi_value argument, result;
    char id[22];
    int status = -1;
    if (napi_get_cb_info(env, info, &count, &argument, nullptr, nullptr) == napi_ok && count == 1 &&
        napi_get_value_string_utf8(env, argument, id, sizeof(id), &length) == napi_ok &&
        length && length <= 20 && strspn(id, "0123456789") == length) {
        std::lock_guard lock(inputMutex);
        const auto found = detachedSessions.find(strtoull(id, nullptr, 10));
        if (found != detachedSessions.end()) status = found->second.status;
    }
    napi_create_int32(env, status, &result);
    return result;
}

// Scroll and key translation from HSM's native ArkUI input entry points.
napi_value SendScroll(napi_env env, napi_callback_info info)
{
    size_t count = 9, length = 0;
    napi_value args[9], result;
    char id[22];
    WaylandInputEvent event {};
    event.control = WaylandControl::Scroll;
    const bool valid = napi_get_cb_info(env, info, &count, args, nullptr, nullptr) == napi_ok && count == 9 &&
        napi_get_value_string_utf8(env, args[0], id, sizeof(id), &length) == napi_ok &&
        length && length <= 20 && strspn(id, "0123456789") == length &&
        napi_get_value_double(env, args[1], &event.x) == napi_ok &&
        napi_get_value_double(env, args[2], &event.y) == napi_ok &&
        napi_get_value_double(env, args[3], &event.width) == napi_ok &&
        napi_get_value_double(env, args[4], &event.height) == napi_ok &&
        napi_get_value_double(env, args[5], &event.scrollX) == napi_ok &&
        napi_get_value_double(env, args[6], &event.scrollY) == napi_ok &&
        napi_get_value_bool(env, args[7], &event.wheel) == napi_ok &&
        napi_get_value_bool(env, args[8], &event.scrollEnd) == napi_ok &&
        std::isfinite(event.x) && std::isfinite(event.y) &&
        std::isfinite(event.width) && std::isfinite(event.height) &&
        event.width > 0 && event.height > 0 &&
        std::isfinite(event.scrollX) && std::isfinite(event.scrollY);
    if (valid) {
        event.scrollX = std::clamp(event.scrollX, -4096.0, 4096.0);
        event.scrollY = std::clamp(event.scrollY, -4096.0, 4096.0);
    }
    napi_get_boolean(env, valid && SendInput(id, event), &result);
    return result;
}

int EvdevKey(int code)
{
    constexpr int letters[] {30, 48, 46, 32, 18, 33, 34, 35, 23, 36, 37, 38, 50,
                             49, 24, 25, 16, 19, 31, 20, 22, 47, 17, 45, 21, 44};
    if (code >= 2017 && code <= 2042) return letters[code - 2017];
    if (code >= 2000 && code <= 2009) return code == 2000 ? 11 : code - 1999;
    if (code >= 2090 && code <= 2099) return code - 2031;
    switch (code) {
    case 2012: return 103;
    case 2013: return 108;
    case 2014: return 105;
    case 2015: return 106;
    case 2043: return 51;
    case 2044: return 52;
    case 2045: return 56;
    case 2046: return 100;
    case 2047: return 42;
    case 2048: return 54;
    case 2049: return 15;
    case 2050: return 57;
    case 2054: return 28;
    case 2055: return 14;
    case 2056: return 41;
    case 2057: return 12;
    case 2058: return 13;
    case 2059: return 26;
    case 2060: return 27;
    case 2061: return 43;
    case 2062: return 39;
    case 2063: return 40;
    case 2064: return 53;
    case 2068: return 104;
    case 2069: return 109;
    case 2070: return 1;
    case 2071: return 111;
    case 2072: return 29;
    case 2073: return 97;
    case 2074: return 58;
    case 2076: return 125;
    case 2077: return 126;
    case 2081: return 102;
    case 2082: return 107;
    case 2083: return 110;
    case 2100: return 87;
    case 2101: return 88;
    case 2119: return 96;
    default: return 0;
    }
}

napi_value SendKey(napi_env env, napi_callback_info info)
{
    size_t count = 3, length = 0;
    napi_value args[3];
    char id[22];
    int32_t code = 0;
    bool down = false;
    bool accepted = false;
    if (napi_get_cb_info(env, info, &count, args, nullptr, nullptr) == napi_ok && count == 3 &&
        napi_get_value_string_utf8(env, args[0], id, sizeof(id), &length) == napi_ok &&
        length && length <= 20 && strspn(id, "0123456789") == length &&
        napi_get_value_int32(env, args[1], &code) == napi_ok &&
        napi_get_value_bool(env, args[2], &down) == napi_ok) {
        if (const int key = EvdevKey(code)) {
            WaylandInputEvent event {};
            event.keyboard = true;
            event.code = down ? key : -key;
            accepted = SendInput(id, event);
        }
    }
    napi_value result = nullptr;
    napi_get_boolean(env, accepted, &result);
    return result;
}

napi_value sendWindowInput(napi_env env, napi_callback_info info) {
    size_t argc = 6, length = 0;
    napi_value argv[6];
    char surface[24];
    double fields[5];
    if (napi_get_cb_info(env, info, &argc, argv, nullptr, nullptr) != napi_ok || argc != 6 ||
        napi_get_value_string_utf8(env, argv[0], surface, sizeof(surface), &length) != napi_ok ||
        !length || length > 20 || strspn(surface, "0123456789") != length) return nullptr;
    for (size_t i = 0; i < 5; ++i)
        if (napi_get_value_double(env, argv[i + 1], &fields[i]) != napi_ok || !std::isfinite(fields[i]))
            return nullptr;
    WaylandInputEvent event{};
    event.x = fields[0];
    event.y = fields[1];
    event.width = fields[2];
    event.height = fields[3];
    if (fields[4] == 1) event.control = WaylandControl::Stop;
    else if (fields[4] == 2) event.control = WaylandControl::ResizeViewport;
    else if (fields[4] == 3) event.control = WaylandControl::SuspendOutput;
    else if (fields[4] == 4) event.control = WaylandControl::ResumeOutput;
    else if (fields[4] == 5) event.control = WaylandControl::RefreshOutput;
    else if (fields[4] == 6) event.control = WaylandControl::ReleaseInput;
    else if (fields[4] == 7) event.control = WaylandControl::ToggleFullscreen;
    else if (fields[4] == 8) event.control = WaylandControl::ToggleMaximized;
    else if (event.width > 0 && event.height > 0 && std::trunc(fields[4]) == fields[4] &&
             (fields[4] == 0 || (fields[4] >= 0x110 && fields[4] <= 0x112) ||
              (fields[4] <= -0x110 && fields[4] >= -0x112))) event.code = int32_t(fields[4]);
    else return nullptr;
    napi_value result;
    napi_get_boolean(env, SendInput(surface, event), &result);
    return result;
}

napi_value desktopReady(napi_env env, napi_callback_info info) {
    size_t count = 1, length = 0;
    napi_value argument, result;
    char surface[24];
    bool ready = false;
    if (napi_get_cb_info(env, info, &count, &argument, nullptr, nullptr) == napi_ok && count == 1 &&
        napi_get_value_string_utf8(env, argument, surface, sizeof(surface), &length) == napi_ok &&
        length > 0 && length <= 20 && strspn(surface, "0123456789") == length) {
        std::lock_guard lock(inputMutex);
        errno = 0;
        const auto id = strtoull(surface, nullptr, 10);
        ready = !errno && desktopSockets.contains(id);
    }
    napi_get_boolean(env, ready, &result);
    return result;
}
#endif

napi_value init(napi_env env, napi_value exports) {
    napi_property_descriptor properties[] = {
        {"runProbe", nullptr, runProbe, nullptr, nullptr, nullptr, napi_default, nullptr},
        {"copyApplication", nullptr, copyApplication, nullptr, nullptr, nullptr, napi_default, nullptr},
        {"diskImageImportAvailable", nullptr, diskImageImportAvailable, nullptr, nullptr, nullptr, napi_default, nullptr},
        {"openGuestDocument", nullptr, openGuestDocument, nullptr, nullptr, nullptr, napi_default, nullptr},
        {"applicationIcon", nullptr, applicationPresentation<true>, nullptr, nullptr, nullptr, napi_default, nullptr},
        {"applicationTitle", nullptr, applicationPresentation<false>, nullptr, nullptr, nullptr, napi_default, nullptr},
#ifdef MINE_OHOS_WINDOW_CLIENT
        {"sendWindowInput", nullptr, sendWindowInput, nullptr, nullptr, nullptr, napi_default, nullptr},
        {"sendKey", nullptr, SendKey, nullptr, nullptr, nullptr, napi_default, nullptr},
        {"sendScroll", nullptr, SendScroll, nullptr, nullptr, nullptr, napi_default, nullptr},
        {"desktopReady", nullptr, desktopReady, nullptr, nullptr, nullptr, napi_default, nullptr},
        {"desktopMenu", nullptr, desktopMenu, nullptr, nullptr, nullptr, napi_default, nullptr},
        {"desktopMenuAction", nullptr, desktopMenuAction, nullptr, nullptr, nullptr, napi_default, nullptr},
        {"desktopOpenDocument", nullptr, desktopOpenDocument, nullptr, nullptr, nullptr, napi_default, nullptr},
        {"activateDesktopApplication", nullptr, activateDesktopApplication, nullptr, nullptr, nullptr, napi_default, nullptr},
        {"terminateDesktopApplication", nullptr, terminateDesktopApplication, nullptr, nullptr, nullptr, napi_default, nullptr},
        {"rehostWindow", nullptr, rehostWindow, nullptr, nullptr, nullptr, napi_default, nullptr},
        {"detachedWindowStatus", nullptr, detachedWindowStatus, nullptr, nullptr, nullptr, napi_default, nullptr},
        {"desktopFullscreen", nullptr, desktopFullscreen, nullptr, nullptr, nullptr, napi_default, nullptr},
#endif
    };
    napi_define_properties(env, exports, sizeof(properties) / sizeof(properties[0]), properties);
    return exports;
}

napi_module module = {1, 0, nullptr, init, "mine_ohos_host", nullptr, {nullptr}};
}
extern "C" __attribute__((constructor)) void RegisterMineHost() { napi_module_register(&module); }

namespace {
void runNativeChild(ChildDescriptors &descriptors) {
    auto &[control, image, log, wayland, drawableSession] = descriptors;
    if (control.value < 0 || image.value < 0) return;
    try {
        if (wayland.value >= 0) {
            expect(setenv("WAYLAND_SOCKET", std::to_string(wayland.value).c_str(), 1) == 0,
                   "Unable to set the Wayland connection descriptor");
            wayland.value = -1;
        }
        Frame frame;
        expect(mine::session::send(control.value, Message::hello, 0, greeting) &&
               mine::session::receive(control.value, frame, timeoutMs) && frame.type == Message::helloReply &&
               !frame.request && frame.payload == greeting, "Host handshake failed");
        expect(mine::session::receive(control.value, frame, timeoutMs) &&
               frame.type == Message::runProbe && frame.request == 1 &&
               !frame.payload.empty() && (frame.payload.front() == '0' || frame.payload.front() == '1'),
               "Unexpected native child command");
        std::vector<std::string> commandLine;
        const auto socketEnd = frame.payload.find('\0', 1);
        expect(socketEnd != std::string::npos, "Missing desktop connection path");
        const auto identityEnd = frame.payload.find('\0', socketEnd + 1);
        expect(identityEnd != std::string::npos, "Missing desktop application identity");
        const auto identity = frame.payload.substr(socketEnd + 1, identityEnd - socketEnd - 1);
#ifdef MINE_OHOS_WINDOW_CLIENT
        if (!identity.empty()) mine::ohos::SetWindowApplicationId(identity);
        else if (drawableSession) mine::ohos::SetWindowApplicationId(drawableAppId(drawableSession));
#endif
#ifdef MINE_HAVE_OHOS_CLIPBOARD
        if (socketEnd > 1) {
            const auto socket = frame.payload.substr(1, socketEnd - 1);
            expect(setenv("MINE_WAYLAND_CLIPBOARD_SOCKET", socket.c_str(), 1) == 0,
                   "Unable to set the desktop clipboard connection");
        }
#endif
        for (size_t offset = identityEnd + 1; offset < frame.payload.size();) {
            const auto end = frame.payload.find('\0', offset);
            expect(end != std::string::npos, "Unterminated guest argument");
            commandLine.emplace_back(frame.payload, offset, end - offset);
            offset = end + 1;
        }
        if (log.value >= 0) {
            expect(dup2(log.value, STDOUT_FILENO) >= 0 && dup2(log.value, STDERR_FILENO) >= 0,
                   "Unable to redirect the guest output");
        }
        const auto failure = +[](int descriptor, std::string_view message) {
            mine::session::send(descriptor, Message::probeResult, 1, message);
        };
        const int result = mine::ohos::runProbeImage("/proc/self/fd/" + std::to_string(image.value),
            frame.payload.front() == '1', control.value, failure, std::move(commandLine), !identity.empty());
        if (log.value >= 0) std::fflush(nullptr);
        mine::session::send(control.value, Message::probeResult, 1, "exit=" + std::to_string(result));
    } catch (const mine::Error &error) {
        mine::session::send(control.value, Message::probeResult, 1, error.code + ": " + error.what());
    } catch (const std::exception &error) {
        mine::session::send(control.value, Message::probeResult, 1, error.what());
    }
}
}

#ifdef MINE_OHOS_WINDOW_CLIENT
bool mine::ohos::OfferDrawable(std::string_view appId, uint32_t surface, uint64_t generation,
                              uint32_t width, uint32_t height, NativeWindow *window) {
    return window && sendDrawable(appId, surface, generation, width, height, window);
}

bool mine::ohos::RevokeDrawable(std::string_view appId, uint32_t surface, uint64_t generation) {
    return sendDrawable(appId, surface, generation, 0, 0, nullptr);
}
#endif

extern "C" __attribute__((visibility("default"))) void MineNativeChild(NativeChildProcess_Args args) {
    ChildDescriptors descriptors{Descriptor{descriptorNamed(args.fdList, "control")},
                                 Descriptor{descriptorNamed(args.fdList, "image")},
                                 Descriptor{descriptorNamed(args.fdList, "output")},
                                 Descriptor{descriptorNamed(args.fdList, "wayland")}};
    runNativeChild(descriptors);
}

extern "C" __attribute__((visibility("default"))) void MineManagedTaskChild(NativeChildProcess_Args args) {
    Descriptor report{descriptorNamed(args.fdList, "task-report")};
    Descriptor executable{descriptorNamed(args.fdList, "image")};
    Descriptor gate{descriptorNamed(args.fdList, "task-gate")};
    Descriptor input{descriptorNamed(args.fdList, "task-stdin")};
    Descriptor output{descriptorNamed(args.fdList, "task-stdout")};
    Descriptor error{descriptorNamed(args.fdList, "task-stderr")};
    if (report.value < 0 || executable.value < 0 || gate.value < 0 ||
        input.value < 0 || output.value < 0 || error.value < 0) return;
    const auto completion = +[](int fd, std::string_view value) {
        mine::session::send(fd, Message::taskExited, 0, value);
    };
    try {
        Frame frame;
        mine::session::TaskCommand task;
        expect(mine::session::receive(gate.value, frame, timeoutMs) && frame.type == Message::runProbe &&
               mine::session::decodeTask(frame.payload, task), "Invalid guest task command");
        gate.reset();
        // Stabilize the descriptors before replacing any of the standard slots.
        Descriptor stableInput{fcntl(input.value, F_DUPFD_CLOEXEC, 10)};
        Descriptor stableOutput{fcntl(output.value, F_DUPFD_CLOEXEC, 10)};
        Descriptor stableError{fcntl(error.value, F_DUPFD_CLOEXEC, 10)};
        input.reset();
        output.reset();
        error.reset();
        expect(stableInput.value >= 0 && stableOutput.value >= 0 && stableError.value >= 0 &&
               dup2(stableInput.value, STDIN_FILENO) >= 0 && dup2(stableOutput.value, STDOUT_FILENO) >= 0 &&
               dup2(stableError.value, STDERR_FILENO) >= 0, "Unable to install guest task descriptors");
        stableInput.reset();
        stableOutput.reset();
        stableError.reset();
        const int result = mine::ohos::runManagedTaskImage("/proc/self/fd/" + std::to_string(executable.value),
                                                         report.value, completion, std::move(task));
        completion(report.value, "exit=" + std::to_string(result & 255));
    } catch (const mine::Error &error) {
        OH_LOG_Print(LOG_APP, LOG_WARN, 0x1200, "MineTask", "Guest task loader failed: %{public}s", error.code.c_str());
        if (error.code == "image_symbol") {
            const std::string_view symbols(error.what());
            OH_LOG_Print(LOG_APP, LOG_WARN, 0x1200, "MineTask", "%{public}.*s",
                         int(std::min<size_t>(symbols.size(), 768)), symbols.data());
        }
        completion(report.value, error.what());
    } catch (const std::exception &error) {
        OH_LOG_Print(LOG_APP, LOG_WARN, 0x1200, "MineTask", "Guest task setup failed");
        completion(report.value, error.what());
    }
}

extern "C" __attribute__((visibility("default"))) OHIPCRemoteStub *NativeChildProcess_OnConnect() {
    return OH_IPCRemoteStub_Create("com.pomelotech.hsm.MineNativeChild", configureGraphicsChild, nullptr, nullptr);
}

extern "C" __attribute__((visibility("default"))) void NativeChildProcess_MainProc() {
    std::unique_lock lock(binderChild.mutex);
    if (!binderChild.changed.wait_for(lock, std::chrono::seconds(8), [] { return binderChild.configured; })) {
        binderChild.expired = true;
        return;
    }
    lock.unlock();
    runNativeChild(binderChild.descriptors);
}
