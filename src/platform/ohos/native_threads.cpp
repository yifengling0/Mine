// SPDX-License-Identifier: MIT
#include "native_threads.hpp"
#include "bridge/darwin_arm64_syscall.hpp"
#include "bridge/sockets.hpp"
#include "bridge/darwin_errno.hpp"
#include "bridge/darwin_signal_abi.hpp"
#include "bridge/ipc.hpp"
#include "bridge/vm.hpp"
#include "loader/image.hpp"
#include "loader/native_tls.hpp"
#include "system/threads.hpp"
#include "../../../sdk/include/mach/arm/thread_status.h"
#include "../../../sdk/include/mine/thread_abi.h"
#include "../../../sdk/include/sys/qos.h"
#include <algorithm>
#include <atomic>
#include <cerrno>
#include <chrono>
#include <condition_variable>
#include <cstring>
#include <fcntl.h>
#include <mutex>
#include <poll.h>
#include <pthread.h>
#include <qos/qos.h>
#include <signal.h>
#include <sys/syscall.h>
#include <thread>
#include <ucontext.h>
#include <unistd.h>

namespace mine::ohos {
namespace {
constexpr uint32_t readTpidrro = 0xd53bd060;
constexpr uint32_t guestBreakpoint = 0xd4200000 | (0x4d54 << 5);
constexpr unsigned pureInstructions = 0x80000000;
constexpr mach_port_t hostPort = 0x100;
constexpr int darwinTimeshare = 1, darwinRoundRobin = 2, darwinFifo = 4;
enum class ThreadCapture { Idle, Requested, Capturing, Ready };
static_assert(std::atomic<ThreadCapture>::is_always_lock_free);

struct Thread {
    mine_pthread guest{};
    pthread_t native{};
    std::atomic<pid_t> tid{0};
    std::atomic<uintptr_t> sampledPc{0}, sampledLr{0};
    std::atomic<ThreadCapture> capture{ThreadCapture::Idle};
    arm_thread_state64_t registers{};
    uint32_t port = 0, refs = 1;
    bool cachedPortRef = true;
    NativeThreadUsage usage{};
    qos_class_t requestedQos = QOS_CLASS_UNSPECIFIED;
    int qosRelative = 0;
    int startError = 0;
    bool started = false;
    bool completed = false;
    bool cancelEnabled = true, cancelRequested = false;
    Thread *next = nullptr;
    void *(*entry)(void *) = nullptr;
    void *argument = nullptr;
    void *stackBase = nullptr;
    size_t stackSize = 0;
    bool joining = false, joined = false, detached = false;

    unsigned char *slots() {
        return reinterpret_cast<unsigned char *>(&guest) + mine_pthread_tsd_offset;
    }
    void initialize(uint32_t port) {
        this->port = port;
        guest.__sig = 0x54485244;
        const uintptr_t initial[] = {uintptr_t(&guest), uintptr_t(&guest_errno), 0, port};
        std::memcpy(slots(), initial, sizeof(initial));
        tid.store(pid_t(syscall(SYS_gettid)), std::memory_order_release);
    }
};
thread_local Thread *currentThread = nullptr;
thread_local uint32_t trapMask = 0;

int maskGuestSignals(int how, const uint32_t *mask, uint32_t *old) {
    if (mask && (how < 1 || how > 3)) return EINVAL;
    const int operation = how == 1 ? SIG_BLOCK : how == 2 ? SIG_UNBLOCK : SIG_SETMASK;
    sigset_t native{}, previous{};
    sigemptyset(&native);
    if (mask) {
        for (unsigned number = 1; number < darwin_signal_map.size(); ++number) {
            const int signal = darwin_signal_map[number];
            if (signal > 0 && signal != SIGTRAP && (*mask & (1u << (number - 1)))) sigaddset(&native, signal);
        }
    }
    const int error = pthread_sigmask(operation, mask ? &native : nullptr, &previous);
    if (error) return darwin_errno(error);
    if (old) {
        *old = trapMask;
        for (unsigned number = 1; number < darwin_signal_map.size(); ++number) {
            const int signal = darwin_signal_map[number];
            if (signal > 0 && signal != SIGTRAP && sigismember(&previous, signal) == 1) *old |= 1u << (number - 1);
        }
    }
    // Synchronous loader traps remain unmasked in musl. The Darwin mask
    // still reports the trap bit requested by the guest.
    constexpr uint32_t bit = 1u << (5 - 1);
    if (mask) {
        const uint32_t requested = *mask & bit;
        if (how == 1) trapMask |= requested;
        else if (how == 2) trapMask &= ~requested;
        else trapMask = requested;
    }
    return 0;
}

void dispatchDarwinSyscall(mcontext_t &cpu) {
    auto &registers = cpu.regs;
    const uint64_t number = registers[16] ? registers[16] : registers[0];
    const auto *arguments = registers + (registers[16] ? 0 : 1);
    int64_t result = 0;
    uint64_t secondResult = 0;
    int error = 0;
    switch (number) {
    case 3: case 396:
        result = read(int(arguments[0]), reinterpret_cast<void *>(arguments[1]), size_t(arguments[2]));
        break;
    case 4: case 397:
        result = write(int(arguments[0]), reinterpret_cast<const void *>(arguments[1]), size_t(arguments[2]));
        break;
    case 6: case 399:
        result = socket_aware_close(int(arguments[0]));
        break;
    default:
        if (!darwin_arm64_process_syscall(number, result, secondResult)) error = ENOSYS;
        break;
    }
    if (result < 0) error = errno;
    cpu.pstate = (cpu.pstate & ~darwin_arm64_carry) | (error ? darwin_arm64_carry : 0);
    registers[0] = error ? uint64_t(darwin_errno(error)) : uint64_t(result);
    registers[1] = error ? 0 : secondResult;
}
} // namespace

void patchGuestTraps(Image &image, GuestTraps &traps) {
    for (const auto &segment : image.file.segments) {
        if (!(segment.prot & 4)) continue;
        for (const auto &section : segment.sections) {
            if (!(section.flags & pureInstructions) || (section.address & 3)) continue;
            auto *code = image.address(section.address, section.size);
            for (size_t offset = 0; offset + 4 <= section.size; offset += 4) {
                uint32_t word;
                std::memcpy(&word, code + offset, sizeof(word));
                if ((word & ~31u) != readTpidrro && word != darwin_arm64_svc) continue;
                traps.push_back({uintptr_t(code + offset), word, {}});
                std::memcpy(code + offset, &guestBreakpoint, sizeof(guestBreakpoint));
            }
        }
    }
}

uintptr_t patchUnavailableImport(Image &image, uint64_t stub, std::string_view name, GuestTraps &traps) {
    auto *code = image.address(stub, sizeof(guestBreakpoint));
    const auto pc = uintptr_t(code);
    const auto found = std::find_if(traps.begin(), traps.end(), [pc](const auto &trap) {
        return trap.pc == pc;
    });
    if (found == traps.end()) {
        auto message = "未实现的 ARM64 宿主调用 " + std::string(name);
        traps.push_back({pc, 0, std::move(message)});
        std::memcpy(code, &guestBreakpoint, sizeof(guestBreakpoint));
    }
    return pc;
}

struct GuestThreads::State {
    static inline std::atomic<State *> active{nullptr};
    static_assert(decltype(active)::is_always_lock_free);
    static_assert(std::atomic<Thread *>::is_always_lock_free && std::atomic<pid_t>::is_always_lock_free);
    State(GuestTraps input, int control, GuestFailure failure, bool sampleThreads)
        : head(&main), control(control), failure(failure) {
        publishTraps(std::move(input));
        main.native = pthread_self();
        main.initialize(mine_pthread_main_port);
        State *empty = nullptr;
        if (!active.compare_exchange_strong(empty, this))
            throw Error("thread_session", "The native child already has a guest thread session.", "host");
        struct sigaction action {};
        action.sa_sigaction = trap;
        action.sa_flags = SA_SIGINFO;
        sigemptyset(&action.sa_mask);
        if (sigaction(SIGTRAP, &action, &previous)) {
            active.store(nullptr);
            throw Error("guest_trap", "Could not install the Darwin instruction handler.", "host");
        }
        sampleSignal = SIGRTMIN + 3;
        action.sa_sigaction = sampleRegister;
        action.sa_flags |= SA_RESTART;
        if (sigaction(sampleSignal, nullptr, &previousSample) || previousSample.sa_handler != SIG_DFL ||
            sigaction(sampleSignal, &action, nullptr)) sampleSignal = 0;
        diagnostics = sampleThreads;
        currentThread = &main;
    }

    void addTraps(GuestTraps input) {
        if (input.empty()) return;
        // Load and publication are serialized by the image session. An old
        // table can still be in use by the signal handler on another thread.
        const auto &previous = *trapVersions.back();
        input.insert(input.end(), previous.begin(), previous.end());
        publishTraps(std::move(input));
    }

    void removeTraps(const Image &image) {
        const auto &previous = *trapVersions.back();
        GuestTraps remaining;
        remaining.reserve(previous.size());
        std::copy_if(previous.begin(), previous.end(), std::back_inserter(remaining),
                     [&](const auto &trap) { return !image.contains(trap.pc); });
        if (remaining.size() != previous.size()) publishTraps(std::move(remaining));
    }

    void publishTraps(GuestTraps input) {
        std::sort(input.begin(), input.end(), [](const auto &a, const auto &b) { return a.pc < b.pc; });
        trapVersions.push_back(std::make_unique<const GuestTraps>(std::move(input)));
        trapTable.store(trapVersions.back().get(), std::memory_order_release);
    }

    ~State() {
        // Guest threads may still be returning through mapped Mach-O code.
        for (size_t index = 0;; ++index) {
            Thread *thread;
            {
                std::unique_lock lock(mutex);
                stopping = true;
                if (index == workers.size()) break;
                thread = workers[index].get();
                joinFinished.wait(lock, [thread] { return !thread->joining; });
                if (thread->joined) continue;
                if (thread->detached) {
                    joinFinished.wait(lock, [thread] { return thread->completed; });
                    continue;
                }
            }
            pthread_join(thread->native, nullptr);
        }
        sigaction(SIGTRAP, &previous, nullptr);
        if (sampleSignal) sigaction(sampleSignal, &previousSample, nullptr);
        currentThread = nullptr;
        active.store(nullptr);
    }

    static void sampleRegister(int, siginfo_t *, void *context) {
        auto *thread = currentThread;
        if (!thread) return;
        const auto &cpu = static_cast<ucontext_t *>(context)->uc_mcontext;
        thread->sampledLr.store(cpu.regs[30], std::memory_order_relaxed);
        thread->sampledPc.store(cpu.pc, std::memory_order_release);
        auto requested = ThreadCapture::Requested;
        if (!thread->capture.compare_exchange_strong(requested, ThreadCapture::Capturing)) return;
        auto &state = thread->registers;
        for (size_t i = 0; i < std::size(state.__x); ++i) state.__x[i] = cpu.regs[i];
        state.__fp = cpu.regs[29];
        state.__lr = cpu.regs[30];
        state.__sp = cpu.sp;
        state.__pc = cpu.pc;
        state.__cpsr = uint32_t(cpu.pstate) & 0xf0000000u;
        thread->capture.store(ThreadCapture::Ready, std::memory_order_release);
    }

    std::vector<GuestThreadSample> sample() {
        if (!diagnostics || !sampleSignal) return {};
        std::vector<Thread *> targets;
        {
            std::lock_guard lock(mutex);
            targets.reserve(workers.size() + 1);
            for (auto *thread = head.load(); thread; thread = thread->next) {
                const auto tid = thread->tid.load();
                if (!tid) continue;
                thread->sampledPc.store(0, std::memory_order_relaxed);
                if (!syscall(SYS_tgkill, getpid(), tid, sampleSignal)) targets.push_back(thread);
            }
        }
        std::this_thread::sleep_for(std::chrono::milliseconds(100));
        std::vector<GuestThreadSample> samples;
        for (auto *thread : targets) {
            const auto pc = thread->sampledPc.load(std::memory_order_acquire);
            if (pc) samples.push_back({thread->tid.load(), pc, thread->sampledLr.load(std::memory_order_relaxed)});
        }
        return samples;
    }

    static void trap(int signal, siginfo_t *info, void *context) {
        const int savedErrno = errno;
        auto *session = active.load(std::memory_order_acquire);
        if (!session) return;
        auto &cpu = static_cast<ucontext_t *>(context)->uc_mcontext;
        const auto &traps = *session->trapTable.load(std::memory_order_acquire);
        const auto found = std::lower_bound(traps.begin(), traps.end(), cpu.pc,
            [](const auto &read, uintptr_t pc) { return read.pc < pc; });
        if (info->si_code == TRAP_BRKPT && found != traps.end() && found->pc == cpu.pc) {
            const auto tid = pid_t(syscall(SYS_gettid));
            for (auto *thread = session->head.load(std::memory_order_acquire); thread; thread = thread->next) {
                if (thread->tid.load(std::memory_order_acquire) != tid) continue;
                if (!found->unavailable.empty()) {
                    if (session->failure) session->failure(session->control, found->unavailable);
                    _exit(127);
                }
                if (found->instruction == darwin_arm64_svc) {
                    dispatchDarwinSyscall(cpu);
                } else {
                    const unsigned destination = found->instruction & 31;
                    if (destination != 31) cpu.regs[destination] = uintptr_t(thread->slots());
                }
                cpu.pc += 4;
                errno = savedErrno;
                return;
            }
        }
        errno = savedErrno;
        const auto &action = session->previous;
        if (action.sa_handler == SIG_IGN) return;
        if (action.sa_handler == SIG_DFL) {
            sigaction(signal, &action, nullptr);
            raise(signal);
        } else if (action.sa_flags & SA_SIGINFO) {
            action.sa_sigaction(signal, info, context);
        } else {
            action.sa_handler(signal);
        }
    }

    static int create(mine_pthread **out, void *(*entry)(void *), void *arg,
                      size_t stack, size_t guard, int detached) {
        return createWorker(out, entry, arg, stack, guard, detached, QOS_CLASS_UNSPECIFIED, 0);
    }

    static int createQos(mine_pthread **out, void *(*entry)(void *), void *arg,
                         size_t stack, size_t guard, int detached, qos_class_t qos, int relative) {
        if (!qosLevel(qos) || relative > 0 || relative < QOS_MIN_RELATIVE_PRIORITY) return EINVAL;
        return createWorker(out, entry, arg, stack, guard, detached, qos, relative);
    }

    static int createOnStack(mine_pthread **out, void *(*entry)(void *), void *arg,
                             const mine_thread_stack *stack) {
        if (!stack || !stack->base || (stack->detached != 1 && stack->detached != 2)) return EINVAL;
        if (stack->explicit_schedule) return darwin_errno(ENOTSUP);
        const auto qos = static_cast<qos_class_t>(stack->qos);
        if (qos && (!qosLevel(qos) || stack->relative_priority > 0 ||
                           stack->relative_priority < QOS_MIN_RELATIVE_PRIORITY)) return EINVAL;
        return createWorker(out, entry, arg, stack->size, 0, stack->detached == 2,
                            qos, stack->relative_priority, stack->base);
    }

    static int createWorker(mine_pthread **out, void *(*entry)(void *), void *arg,
                            size_t stack, size_t guard, int detached, qos_class_t qos, int relative,
                            void *stackBase = nullptr) {
        if (!out || !entry) return EINVAL;
        auto &session = *active.load();
        std::unique_lock lock(session.mutex);
        if (session.stopping) return darwin_errno(EAGAIN);
        try {
            session.workers.reserve(session.workers.size() + 1);
            auto thread = std::make_unique<Thread>();
            thread->entry = entry;
            thread->argument = arg;
            thread->detached = detached != 0;
            thread->requestedQos = qos;
            thread->qosRelative = relative;
            thread->stackBase = stackBase;
            thread->stackSize = stack;
            pthread_attr_t attributes;
            int error = pthread_attr_init(&attributes);
            if (error) return darwin_errno(error);
            if (stackBase) error = pthread_attr_setstack(&attributes, stackBase, stack);
            else if (stack) error = pthread_attr_setstacksize(&attributes, stack);
            if (!error) error = pthread_attr_setguardsize(&attributes, guard);
            if (!error && detached) error = pthread_attr_setdetachstate(&attributes, PTHREAD_CREATE_DETACHED);
            if (!error) {
                error = pthread_create(&thread->native, &attributes, [](void *argument) -> void * {
                    auto &thread = *static_cast<Thread *>(argument);
                    auto &owner = *active.load();
                    const auto level = qosLevel(thread.requestedQos);
                    const int startError = level && OH_QoS_SetThreadQoS(*level) ? darwin_errno(EIO) : 0;
                    {
                        std::lock_guard lock(owner.mutex);
                        thread.startError = startError;
                        thread.started = true;
                        owner.joinFinished.notify_all();
                        if (startError) return nullptr;
                        thread.next = owner.head.load();
                        thread.initialize(owner.nextPort);
                        owner.nextPort += 4;
                        owner.head.store(&thread, std::memory_order_release);
                    }
                    currentThread = &thread;
                    void *result;
                    pthread_cleanup_push(finishWorker, &thread);
                    result = thread.entry(thread.argument);
                    pthread_cleanup_pop(1);
                    return result;
                }, thread.get());
            }
            pthread_attr_destroy(&attributes);
            if (error) return darwin_errno(error);
            auto *worker = thread.get();
            session.workers.push_back(std::move(thread));
            if (qos != QOS_CLASS_UNSPECIFIED) {
                session.joinFinished.wait(lock, [&] { return worker->started; });
                if (const int startError = worker->startError) {
                    const auto failed = std::find_if(session.workers.begin(), session.workers.end(),
                        [worker](const auto &entry) { return entry.get() == worker; });
                    auto failedThread = std::move(*failed);
                    session.workers.erase(failed);
                    lock.unlock();
                    if (!detached) pthread_join(failedThread->native, nullptr);
                    return startError;
                }
            }
            *out = &worker->guest;
            return 0;
        } catch (const std::bad_alloc &) {
            return ENOMEM;
        }
    }

    static void finishWorker(void *argument) {
        auto &thread = *static_cast<Thread *>(argument);
        auto &session = *active.load();
        clear_thread_tls();
        currentThread = nullptr;
        thread.tid.store(0, std::memory_order_release);
        std::lock_guard lock(session.mutex);
        thread.completed = true;
        if (thread.cachedPortRef) {
            thread.cachedPortRef = false;
            --thread.refs;
        }
        ipc_external_send_event(thread.port, thread.refs ? SendRightEvent::dead : SendRightEvent::deleted);
        session.joinFinished.notify_all();
    }

    static int join(mine_pthread *guest, void **result) {
        auto &session = *active.load();
        std::unique_lock lock(session.mutex);
        auto found = std::find_if(session.workers.begin(), session.workers.end(),
            [guest](const auto &thread) { return &thread->guest == guest; });
        if (found == session.workers.end()) return darwin_errno(guest == &session.main.guest ? EDEADLK : ESRCH);
        auto &thread = **found;
        if (&thread == currentThread) return darwin_errno(EDEADLK);
        if (thread.detached || thread.joining || thread.joined || session.stopping) return EINVAL;
        thread.joining = true;
        session.joinFinished.wait(lock, [&] { return thread.completed || cancellationPending(); });
        if (cancellationPending()) {
            thread.joining = false;
            session.joinFinished.notify_all();
            return darwin_errno(EINTR);
        }
        lock.unlock();
        const int error = pthread_join(thread.native, result);
        lock.lock();
        thread.joining = false;
        thread.joined = !error;
        session.joinFinished.notify_all();
        return darwin_errno(error);
    }

    static int detach(mine_pthread *guest) {
        auto &session = *active.load();
        std::lock_guard lock(session.mutex);
        auto *thread = session.findThread(guest);
        if (!thread) return darwin_errno(ESRCH);
        if (thread == &session.main || thread->detached || thread->joining || thread->joined || session.stopping)
            return EINVAL;
        const int error = pthread_detach(thread->native);
        if (!error) thread->detached = true;
        return darwin_errno(error);
    }

    Thread *findThread(const mine_pthread *guest) {
        if (guest == &main.guest) return &main;
        for (const auto &thread : workers)
            if (&thread->guest == guest) return thread.get();
        return nullptr;
    }

    static int threadId(mine_pthread *guest, uint64_t *out) {
        if (!out) return EINVAL;
        auto &session = *active.load();
        std::lock_guard lock(session.mutex);
        const auto *thread = guest ? session.findThread(guest) : currentThread;
        const auto tid = thread ? thread->tid.load() : 0;
        if (!tid) return darwin_errno(ESRCH);
        *out = uint64_t(tid);
        return 0;
    }

    static int getThreadName(mine_pthread *guest, char *out, size_t capacity) {
        if (!out || !capacity) return darwin_errno(EINVAL);
        auto &session = *active.load();
        std::lock_guard lock(session.mutex);
        const auto *thread = session.findThread(guest);
        if (!thread || thread->completed) return darwin_errno(ESRCH);
        char name[16];
        const int error = pthread_getname_np(thread->native, name, sizeof(name));
        if (error) return darwin_errno(error);
        const size_t length = std::strlen(name) + 1;
        if (length > capacity) return darwin_errno(ERANGE);
        std::memcpy(out, name, length);
        return 0;
    }

    static int setThreadName(const char *name) {
        return darwin_errno(name ? pthread_setname_np(pthread_self(), name) : EINVAL);
    }

    static int getSchedule(mine_pthread *guest, mine_thread_schedule *out) {
        if (!out) return darwin_errno(EINVAL);
        auto &session = *active.load();
        std::lock_guard lock(session.mutex);
        const auto *thread = session.findThread(guest);
        if (!thread || thread->completed) return darwin_errno(ESRCH);
        int policy = SCHED_OTHER;
        sched_param parameters{};
        if (const int error = pthread_getschedparam(thread->native, &policy, &parameters))
            return darwin_errno(error);
        if (policy == SCHED_FIFO || policy == SCHED_RR)
            *out = {policy == SCHED_FIFO ? darwinFifo : darwinRoundRobin, parameters.sched_priority, 10};
        else
            *out = {darwinTimeshare, mine_thread_default_priority, 10};
        return 0;
    }

    static int setSchedule(mine_pthread *guest, const mine_thread_schedule *schedule) {
        if (!schedule) return darwin_errno(EINVAL);
        auto &session = *active.load();
        std::lock_guard lock(session.mutex);
        const auto *thread = session.findThread(guest);
        if (!thread || thread->completed) return darwin_errno(ESRCH);
        // HarmonyOS controls application thread priority through QoS.
        if (schedule->policy != darwinTimeshare ||
            schedule->priority != mine_thread_default_priority)
            return darwin_errno(ENOTSUP);
        int policy = SCHED_OTHER;
        sched_param parameters{};
        if (const int error = pthread_getschedparam(thread->native, &policy, &parameters))
            return darwin_errno(error);
        if (policy == SCHED_OTHER) return 0;
        return darwin_errno(ENOTSUP);
    }

    static int getQos(mine_pthread *guest, qos_class_t *qos, int *relative) {
        auto &session = *active.load();
        std::lock_guard lock(session.mutex);
        const auto *thread = session.findThread(guest);
        if (!thread || thread->completed) return darwin_errno(ESRCH);
        if (qos) *qos = thread->requestedQos;
        if (relative) *relative = thread->qosRelative;
        return 0;
    }

    static std::optional<QoS_Level> qosLevel(qos_class_t qos) {
        switch (qos) {
        case QOS_CLASS_BACKGROUND: return QOS_BACKGROUND;
        case QOS_CLASS_UTILITY: return QOS_UTILITY;
        case QOS_CLASS_DEFAULT: return QOS_DEFAULT;
        case QOS_CLASS_USER_INITIATED: return QOS_USER_INITIATED;
        case QOS_CLASS_USER_INTERACTIVE: return QOS_USER_INTERACTIVE;
        default: return std::nullopt;
        }
    }

    static int setQos(mine_pthread *guest, qos_class_t qos, int relative) {
        const auto level = qosLevel(qos);
        if (relative > 0 || relative < QOS_MIN_RELATIVE_PRIORITY ||
            (!level && (qos != QOS_CLASS_UNSPECIFIED || relative))) return EINVAL;
        auto &session = *active.load();
        std::lock_guard lock(session.mutex);
        auto *thread = session.findThread(guest);
        if (!thread || thread->completed) return darwin_errno(ESRCH);
        if (thread->requestedQos == qos && thread->qosRelative == relative) return 0;
        if (thread != currentThread) return darwin_errno(ENOTSUP);
        const int result = level ? OH_QoS_SetThreadQoS(*level) : OH_QoS_ResetThreadQoS();
        if (result) return darwin_errno(EIO);
        thread->requestedQos = qos;
        thread->qosRelative = relative;
        return 0;
    }

    static int setSelfQos(qos_class_t qos, int relative) {
        if (qos == QOS_CLASS_UNSPECIFIED) return EINVAL;
        return currentThread ? setQos(&currentThread->guest, qos, relative) : darwin_errno(ESRCH);
    }

    static uintptr_t threadStack(mine_pthread *guest, int address) {
        auto &session = *active.load();
        std::lock_guard lock(session.mutex);
        const auto *thread = session.findThread(guest);
        if (!thread || thread->completed) return 0;
        if (thread->stackBase)
            return address ? uintptr_t(thread->stackBase) + thread->stackSize : thread->stackSize;
        pthread_attr_t attributes;
        if (pthread_getattr_np(thread->native, &attributes)) return 0;
        void *base = nullptr;
        size_t size = 0;
        const int error = pthread_attr_getstack(&attributes, &base, &size);
        pthread_attr_destroy(&attributes);
        if (error) return 0;
        return address ? uintptr_t(base) + size : size;
    }

    static int isThreaded() {
        auto &session = *active.load();
        std::lock_guard lock(session.mutex);
        return !session.workers.empty();
    }

    static bool cancellationPending() {
        return currentThread && currentThread->cancelEnabled && currentThread->cancelRequested;
    }

    static int cancel(mine_pthread *guest) {
        auto &session = *active.load();
        std::lock_guard lock(session.mutex);
        auto *thread = session.findThread(guest);
        if (!thread || thread->completed) return darwin_errno(ESRCH);
        thread->cancelRequested = true;
        session.joinFinished.notify_all();
        return 0;
    }

    static int setCancelState(int state, int *old) {
        if (!currentThread || (state != 0 && state != 1)) return EINVAL;
        auto &session = *active.load();
        std::lock_guard lock(session.mutex);
        if (old) *old = currentThread->cancelEnabled;
        currentThread->cancelEnabled = state == 1;
        return 0;
    }

    static int setCancelType(int type, int *old, void (*)(void)) {
        if (type != 2) return darwin_errno(type == 0 ? ENOTSUP : EINVAL);
        if (old) *old = 2;
        return 0;
    }

    static int checkCancellation() {
        auto &session = *active.load();
        std::lock_guard lock(session.mutex);
        if (!cancellationPending()) return 0;
        currentThread->cancelEnabled = false;
        return 1;
    }

    [[noreturn]] static void exitThread(void *result) { pthread_exit(result); }

    static void clearKey(unsigned key) {
        if (key < mine_pthread_dynamic_key_first || key >= mine_pthread_tsd_slots) return;
        auto &session = *active.load();
        std::lock_guard lock(session.mutex);
        for (auto *thread = session.head.load(); thread; thread = thread->next) {
            auto *slot = reinterpret_cast<uintptr_t *>(thread->slots()) + key;
            __atomic_store_n(slot, uintptr_t(0), __ATOMIC_RELAXED);
        }
    }

    static mine_pthread *mainThread() { return &active.load()->main.guest; }
    Thread *findPort(uint32_t port) {
        if (!MACH_PORT_VALID(port)) return nullptr;
        if (main.port == port) return &main;
        for (const auto &thread : workers)
            if (thread->port == port) return thread.get();
        return nullptr;
    }
    uint32_t *findPortRefs(mach_port_t port, mach_port_right_t &right) {
        right = MACH_PORT_RIGHT_SEND;
        if (port == current_task_port) return &taskRefs;
        if (port == 0x102) return &bootstrapRefs;
        if (port == hostPort) return &hostRefs;
        auto *thread = findPort(port);
        if (!thread) return nullptr;
        if (thread->completed) right = MACH_PORT_RIGHT_DEAD_NAME;
        return &thread->refs;
    }
    kern_return_t changePortRefs(mach_port_t port, std::optional<mach_port_right_t> right, int32_t delta) {
        std::lock_guard lock(mutex);
        mach_port_right_t actual;
        auto *refs = findPortRefs(port, actual);
        if (!refs || !*refs) return KERN_INVALID_NAME;
        if (right && *right != actual) return KERN_INVALID_RIGHT;
        const int64_t updated = int64_t(*refs) + delta;
        if (updated < (port == current_task_port ? 1 : 0)) return KERN_INVALID_VALUE;
        if (updated > UINT32_MAX) return KERN_UREFS_OVERFLOW;
        *refs = uint32_t(updated);
        if (!*refs) {
            if (auto *thread = findPort(port)) thread->cachedPortRef = false;
            ipc_external_send_event(port, SendRightEvent::deleted);
        }
        return KERN_SUCCESS;
    }
    static mach_port_t threadPort(const mine_pthread *guest) {
        auto &session = *active.load();
        std::lock_guard lock(session.mutex);
        auto *thread = session.findThread(guest);
        return thread ? thread->port : MACH_PORT_NULL;
    }
    static mine_pthread *threadFromPort(mach_port_t port) {
        auto &session = *active.load();
        std::lock_guard lock(session.mutex);
        auto *thread = session.findPort(port);
        return thread && thread->refs && !thread->completed ? &thread->guest : nullptr;
    }
    static kern_return_t taskThreads(task_t task, thread_act_array_t *out, mach_msg_type_number_t *count) try {
        if (task != current_task_port) return KERN_INVALID_TASK;
        if (!out || !count) return KERN_INVALID_ARGUMENT;
        auto &session = *active.load();
        std::lock_guard lock(session.mutex);
        std::vector<Thread *> threads;
        for (auto *thread = session.head.load(); thread; thread = thread->next) {
            if (!thread->tid.load()) continue;
            if (thread->refs == UINT32_MAX) return KERN_UREFS_OVERFLOW;
            threads.push_back(thread);
        }
        vm_address_t address = 0;
        const auto status = allocate_translated_vm(task, &address, threads.size() * sizeof(thread_t), VM_FLAGS_ANYWHERE);
        if (status != KERN_SUCCESS) return status;
        auto *ports = reinterpret_cast<thread_t *>(address);
        for (size_t i = 0; i < threads.size(); ++i) {
            ports[i] = threads[i]->port;
            ++threads[i]->refs;
        }
        *out = ports;
        *count = static_cast<mach_msg_type_number_t>(threads.size());
        return KERN_SUCCESS;
    } catch (const std::bad_alloc &) {
        return KERN_RESOURCE_SHORTAGE;
    }
    static kern_return_t portNames(task_t task, mach_port_t **names, mach_msg_type_number_t *nameCount,
                                   mach_port_type_t **types, mach_msg_type_number_t *typeCount) try {
        if (task != current_task_port) return KERN_INVALID_TASK;
        if (!names || !nameCount || !types || !typeCount) return KERN_INVALID_ARGUMENT;
        std::vector<std::pair<mach_port_t, mach_port_type_t>> rights;
        auto &session = *active.load();
        {
            std::lock_guard lock(session.mutex);
            rights.emplace_back(current_task_port, MACH_PORT_TYPE_SEND);
            if (session.hostRefs) rights.emplace_back(hostPort, MACH_PORT_TYPE_SEND);
            if (session.bootstrapRefs) rights.emplace_back(0x102, MACH_PORT_TYPE_SEND);
            for (auto *thread = session.head.load(); thread; thread = thread->next) {
                if (thread->refs) rights.emplace_back(thread->port,
                    thread->completed ? MACH_PORT_TYPE_DEAD_NAME : MACH_PORT_TYPE_SEND);
            }
            ipc_port_types(rights);
        }
        if (rights.size() > UINT32_MAX) return KERN_RESOURCE_SHORTAGE;
        const auto nameBytes = rights.size() * sizeof(mach_port_t);
        const auto typeBytes = rights.size() * sizeof(mach_port_type_t);
        vm_address_t nameAddress = 0, typeAddress = 0;
        auto result = allocate_translated_vm(task, &nameAddress, nameBytes, VM_FLAGS_ANYWHERE);
        if (result != KERN_SUCCESS) return result;
        result = allocate_translated_vm(task, &typeAddress, typeBytes, VM_FLAGS_ANYWHERE);
        if (result != KERN_SUCCESS) {
            deallocate_guest_vm(task, nameAddress, nameBytes);
            return result;
        }
        auto *nameStorage = reinterpret_cast<mach_port_t *>(nameAddress);
        auto *typeStorage = reinterpret_cast<mach_port_type_t *>(typeAddress);
        for (size_t i = 0; i < rights.size(); ++i) {
            nameStorage[i] = rights[i].first;
            typeStorage[i] = rights[i].second;
        }
        *names = nameStorage;
        *types = typeStorage;
        *nameCount = *typeCount = static_cast<mach_msg_type_number_t>(rights.size());
        return KERN_SUCCESS;
    } catch (const std::bad_alloc &) {
        return KERN_RESOURCE_SHORTAGE;
    }
    static kern_return_t threadInfo(thread_t port, thread_flavor_t flavor, thread_info_t out,
                                    mach_msg_type_number_t *count) {
        const auto words = native_thread_info_words(flavor);
        if (!words || !out || !count || *count < words) return KERN_INVALID_ARGUMENT;
        auto &session = *active.load();
        std::lock_guard lock(session.mutex);
        auto *thread = session.findPort(port);
        if (!thread || !thread->refs) return MACH_SEND_INVALID_DEST;
        const auto tid = thread->tid.load();
        if (!tid) return KERN_TERMINATED;
        NativeThreadStats stats{};
        if (flavor == THREAD_BASIC_INFO) {
            const auto status = sample_native_thread(tid, stats);
            if (status != KERN_SUCCESS) return status;
            if (thread->tid.load() != tid) return KERN_TERMINATED;
        }
        write_native_thread_info(flavor, tid, uintptr_t(thread->slots()), stats, thread->usage, out);
        *count = words;
        return KERN_SUCCESS;
    }
    static kern_return_t threadPolicy(thread_t port, thread_policy_flavor_t flavor, const integer_t *policy,
                                      mach_msg_type_number_t count, integer_t *out = nullptr,
                                      boolean_t *getDefault = nullptr) {
        const auto words = native_thread_policy_words(flavor);
        if (!words && flavor != THREAD_AFFINITY_POLICY) return KERN_INVALID_POLICY;
        const auto required = flavor == THREAD_AFFINITY_POLICY ? THREAD_AFFINITY_POLICY_COUNT : words;
        const bool setTimeshareDefault = !out && flavor == THREAD_EXTENDED_POLICY && count == 0;
        if (!setTimeshareDefault && (count < required || (!out && !policy))) return KERN_INVALID_ARGUMENT;
        auto &session = *active.load();
        std::lock_guard lock(session.mutex);
        auto *thread = session.findPort(port);
        if (!thread || !thread->refs) return MACH_SEND_INVALID_DEST;
        if (!thread->tid.load()) return KERN_TERMINATED;
        // The sandbox provides QoS through its own APIs and cannot apply Mach scheduling hints.
        if (flavor != THREAD_EXTENDED_POLICY) return KERN_NOT_SUPPORTED;
        int scheduler = SCHED_OTHER;
        sched_param parameters{};
        if ((!getDefault || !*getDefault) && pthread_getschedparam(thread->native, &scheduler, &parameters))
            return KERN_FAILURE;
        const bool timeshare = scheduler != SCHED_FIFO && scheduler != SCHED_RR;
        if (out) *out = timeshare;
        else if (timeshare != (setTimeshareDefault || policy[0] == TRUE)) return KERN_NOT_SUPPORTED;
        return KERN_SUCCESS;
    }
    static kern_return_t threadPolicySet(thread_t port, thread_policy_flavor_t flavor, thread_policy_t policy,
                                         mach_msg_type_number_t count) {
        return threadPolicy(port, flavor, policy, count);
    }
    static kern_return_t threadPolicyGet(thread_t port, thread_policy_flavor_t flavor, thread_policy_t out,
                                         mach_msg_type_number_t *count, boolean_t *getDefault) {
        if (!out || !count || !getDefault) return KERN_INVALID_ARGUMENT;
        const auto result = threadPolicy(port, flavor, nullptr, *count, out, getDefault);
        if (result == KERN_SUCCESS) *count = THREAD_EXTENDED_POLICY_COUNT;
        return result;
    }
    static kern_return_t threadGetState(thread_t port, thread_state_flavor_t flavor, thread_state_t out,
                                        mach_msg_type_number_t *count) {
        if (flavor != ARM_THREAD_STATE64 || !out || !count || *count < ARM_THREAD_STATE64_COUNT)
            return KERN_INVALID_ARGUMENT;
        auto &session = *active.load();
        if (!session.sampleSignal) return KERN_NOT_SUPPORTED;
        std::lock_guard lock(session.mutex);
        auto *thread = session.findPort(port);
        if (!thread || !thread->refs) return MACH_SEND_INVALID_DEST;
        const auto tid = thread->tid.load();
        if (!tid) return KERN_TERMINATED;
        auto &capture = thread->capture;
        if (capture.load(std::memory_order_acquire) == ThreadCapture::Capturing) return KERN_ABORTED;
        capture.store(ThreadCapture::Requested, std::memory_order_release);
        const int result = syscall(SYS_tgkill, getpid(), tid, session.sampleSignal);
        using namespace std::chrono;
        const auto deadline = steady_clock::now() + milliseconds(50);
        if (!result) {
            while (capture.load(std::memory_order_acquire) != ThreadCapture::Ready && steady_clock::now() < deadline)
                std::this_thread::sleep_for(milliseconds(1));
        }
        if (capture.load(std::memory_order_acquire) != ThreadCapture::Ready) {
            auto requested = ThreadCapture::Requested;
            capture.compare_exchange_strong(requested, ThreadCapture::Idle);
            return thread->tid.load() == tid ? KERN_ABORTED : KERN_TERMINATED;
        }
        std::memcpy(out, &thread->registers, sizeof(thread->registers));
        capture.store(ThreadCapture::Idle, std::memory_order_release);
        *count = ARM_THREAD_STATE64_COUNT;
        return KERN_SUCCESS;
    }
    static mach_port_t selfPort() {
        auto &session = *active.load();
        const auto tid = pid_t(syscall(SYS_gettid));
        std::lock_guard lock(session.mutex);
        for (auto *thread = session.head.load(); thread; thread = thread->next) {
            if (thread->tid.load() != tid) continue;
            if (thread->refs == UINT32_MAX) return MACH_PORT_NULL;
            ++thread->refs;
            return thread->port;
        }
        return MACH_PORT_NULL;
    }

    std::vector<std::unique_ptr<const GuestTraps>> trapVersions;
    std::atomic<const GuestTraps *> trapTable{nullptr};
    Thread main;
    std::atomic<Thread *> head;
    std::mutex mutex;
    std::condition_variable joinFinished;
    std::vector<std::unique_ptr<Thread>> workers;
    struct sigaction previous {};
    struct sigaction previousSample {};
    int sampleSignal = 0;
    bool diagnostics = false;
    uint32_t nextPort = mine_pthread_main_port + 4;
    uint32_t bootstrapRefs = 1, taskRefs = 1, hostRefs = 0;
    bool stopping = false;
    int control;
    GuestFailure failure;
};

GuestThreads::GuestThreads(GuestTraps traps, int control, GuestFailure failure, bool sampleThreads)
    : state(std::make_unique<State>(std::move(traps), control, failure, sampleThreads)) {}
GuestThreads::~GuestThreads() = default;
void GuestThreads::addTraps(GuestTraps traps) { state->addTraps(std::move(traps)); }
void GuestThreads::removeTraps(const Image &image) { state->removeTraps(image); }
std::vector<GuestThreadSample> GuestThreads::sample() { return state->sample(); }
void *GuestThreads::threadIdentity() { return currentThread ? &currentThread->guest : nullptr; }

int GuestThreads::attachPortWatch(uint32_t port) {
    if (port == MACH_PORT_DEAD) return ipc_attach_external_send_watch(port, true);
    auto &session = *State::active.load();
    std::lock_guard lock(session.mutex);
    mach_port_right_t right;
    auto *refs = session.findPortRefs(port, right);
    if (refs && *refs) return ipc_attach_external_send_watch(port, right == MACH_PORT_RIGHT_DEAD_NAME);
    guest_errno = darwin_errno(ENOENT);
    return -1;
}

int GuestThreads::portType(uint32_t port, uint32_t *type) {
    if (port == MACH_PORT_DEAD) {
        *type = MACH_PORT_TYPE_DEAD_NAME;
        return KERN_SUCCESS;
    }
    auto &session = *State::active.load();
    std::lock_guard lock(session.mutex);
    mach_port_right_t right;
    auto *refs = session.findPortRefs(port, right);
    if (!refs || !*refs) return KERN_INVALID_NAME;
    *type = MACH_PORT_TYPE(right);
    return KERN_SUCCESS;
}

int GuestThreads::portRefs(uint32_t port, unsigned right, uint32_t *refs) {
    if (!MACH_PORT_VALID(port)) {
        if (right != MACH_PORT_RIGHT_SEND && right != MACH_PORT_RIGHT_SEND_ONCE)
            return KERN_INVALID_NAME;
        *refs = 1;
        return KERN_SUCCESS;
    }
    auto &session = *State::active.load();
    std::lock_guard lock(session.mutex);
    mach_port_right_t actual;
    auto *count = session.findPortRefs(port, actual);
    if (!count || !*count) return KERN_INVALID_NAME;
    *refs = right == actual ? *count : 0;
    return KERN_SUCCESS;
}

int GuestThreads::portObjectType(uint32_t port, uint32_t *type) {
    auto &session = *State::active.load();
    std::lock_guard lock(session.mutex);
    mach_port_right_t right;
    auto *refs = session.findPortRefs(port, right);
    if (!refs || !*refs) return KERN_INVALID_NAME;
    if (right != MACH_PORT_RIGHT_SEND) return KERN_INVALID_RIGHT;
    if (port == current_task_port) *type = IPC_OTYPE_TASK_CONTROL;
    else if (port == hostPort) *type = IPC_OTYPE_HOST;
    else if (port == 0x102) *type = IPC_OTYPE_UNKNOWN;
    else *type = IPC_OTYPE_THREAD_CONTROL;
    return KERN_SUCCESS;
}

int GuestThreads::dropPort(uint32_t port) {
    if (!MACH_PORT_VALID(port)) return KERN_SUCCESS;
    return State::active.load()->changePortRefs(port, std::nullopt, -1);
}

int GuestThreads::modifyPortRefs(uint32_t port, unsigned right, int32_t delta) {
    if (!MACH_PORT_VALID(port))
        return right == MACH_PORT_RIGHT_SEND || right == MACH_PORT_RIGHT_SEND_ONCE
            ? KERN_SUCCESS : KERN_INVALID_RIGHT;
    return State::active.load()->changePortRefs(port, right, delta);
}

int GuestThreads::specialPort(uint32_t task, int kind, uint32_t *port) {
    if (task != current_task_port) return KERN_INVALID_TASK;
    if (!port) return KERN_INVALID_ARGUMENT;
    if (kind != TASK_BOOTSTRAP_PORT) return KERN_NOT_SUPPORTED;
    auto &session = *State::active.load();
    std::lock_guard lock(session.mutex);
    if (session.bootstrapRefs == UINT32_MAX) return KERN_UREFS_OVERFLOW;
    ++session.bootstrapRefs;
    *port = 0x102;
    return KERN_SUCCESS;
}

bool GuestThreads::hostPortValid(uint32_t port) {
    auto *session = State::active.load();
    if (!session || port != hostPort) return false;
    std::lock_guard lock(session->mutex);
    return session->hostRefs != 0;
}

std::optional<uintptr_t> nativeThreadExport(std::string_view name) {
    if (name == "_mine_host_arm64_mach_host_self") {
        return uintptr_t(+[]() -> mach_port_t {
            auto &session = *GuestThreads::State::active.load();
            std::lock_guard lock(session.mutex);
            if (session.hostRefs == UINT32_MAX) return MACH_PORT_NULL;
            ++session.hostRefs;
            return hostPort;
        });
    }
    if (name == "_mine_host_arm64_thread_slots")
        return uintptr_t(+[]() -> void * { return currentThread ? currentThread->slots() : nullptr; });
    if (name == "_pthread_self")
        return uintptr_t(+[]() -> mine_pthread * { return currentThread ? &currentThread->guest : nullptr; });
    if (name == "_pthread_getspecific") {
        return uintptr_t(+[](unsigned long key) -> void * {
            if (!currentThread || key >= mine_pthread_tsd_slots) return nullptr;
            auto *slot = reinterpret_cast<const uintptr_t *>(currentThread->slots()) + key;
            return reinterpret_cast<void *>(__atomic_load_n(slot, __ATOMIC_RELAXED));
        });
    }
    if (name == "_mine_host_arm64_thread_create") return uintptr_t(&GuestThreads::State::create);
    if (name == "_mine_host_arm64_thread_create_qos") return uintptr_t(&GuestThreads::State::createQos);
    if (name == "_mine_host_arm64_thread_create_on_stack") return uintptr_t(&GuestThreads::State::createOnStack);
    if (name == "_mine_host_arm64_thread_join") return uintptr_t(&GuestThreads::State::join);
    if (name == "_mine_host_arm64_signal_mask") return uintptr_t(&maskGuestSignals);
    if (name == "_mine_host_arm64_thread_detach") return uintptr_t(&GuestThreads::State::detach);
    if (name == "_mine_host_arm64_thread_id") return uintptr_t(&GuestThreads::State::threadId);
    if (name == "_mine_host_arm64_thread_port") return uintptr_t(&GuestThreads::State::threadPort);
    if (name == "_mine_host_arm64_thread_from_port") return uintptr_t(&GuestThreads::State::threadFromPort);
    if (name == "_mine_host_arm64_task_threads") return uintptr_t(&GuestThreads::State::taskThreads);
    if (name == "_mine_host_arm64_mach_port_names") return uintptr_t(&GuestThreads::State::portNames);
    if (name == "_mine_host_arm64_thread_info") return uintptr_t(&GuestThreads::State::threadInfo);
    if (name == "_mine_host_arm64_thread_policy_set") return uintptr_t(&GuestThreads::State::threadPolicySet);
    if (name == "_mine_host_arm64_thread_policy_get") return uintptr_t(&GuestThreads::State::threadPolicyGet);
    if (name == "_mine_host_arm64_thread_get_state") return uintptr_t(&GuestThreads::State::threadGetState);
    if (name == "_mine_host_arm64_get_thread_name") return uintptr_t(&GuestThreads::State::getThreadName);
    if (name == "_mine_host_arm64_set_thread_name") return uintptr_t(&GuestThreads::State::setThreadName);
    if (name == "_mine_host_arm64_thread_stack") return uintptr_t(&GuestThreads::State::threadStack);
    if (name == "_mine_host_arm64_thread_get_qos") return uintptr_t(&GuestThreads::State::getQos);
    if (name == "_mine_host_arm64_thread_get_schedule") return uintptr_t(&GuestThreads::State::getSchedule);
    if (name == "_mine_host_arm64_thread_set_schedule") return uintptr_t(&GuestThreads::State::setSchedule);
    if (name == "_mine_host_arm64_thread_set_qos") return uintptr_t(&GuestThreads::State::setQos);
    if (name == "_mine_host_arm64_thread_set_self_qos") return uintptr_t(&GuestThreads::State::setSelfQos);
    if (name == "_mine_host_arm64_is_threaded") return uintptr_t(&GuestThreads::State::isThreaded);
    if (name == "_mine_host_arm64_thread_exit") return uintptr_t(&GuestThreads::State::exitThread);
    if (name == "_mine_host_arm64_thread_cancel") return uintptr_t(&GuestThreads::State::cancel);
    if (name == "_mine_host_arm64_clear_thread_key") return uintptr_t(&GuestThreads::State::clearKey);
    if (name == "_mine_host_arm64_cancel_pending") return uintptr_t(&GuestThreads::State::checkCancellation);
    if (name == "_mine_host_arm64_setcancelstate") return uintptr_t(&GuestThreads::State::setCancelState);
    if (name == "_mine_host_arm64_setcanceltype") return uintptr_t(&GuestThreads::State::setCancelType);
    if (name == "_mine_host_arm64_main_thread") return uintptr_t(&GuestThreads::State::mainThread);
    if (name == "_mine_host_arm64_mach_thread_self") return uintptr_t(&GuestThreads::State::selfPort);
    if (name == "_mine_host_arm64_task_get_special_port") return uintptr_t(&GuestThreads::specialPort);
    return std::nullopt;
}

int waitGuestSocket(int fd, short events) {
    if (!currentThread) return 0;
    const int flags = fcntl(fd, F_GETFL);
    if (flags < 0) return errno;
    if (flags & O_NONBLOCK) return 0;
    auto &session = *GuestThreads::State::active.load();
    pollfd descriptor{fd, events, 0};
    for (;;) {
        {
            std::lock_guard lock(session.mutex);
            if (GuestThreads::State::cancellationPending()) return EINTR;
            if (!currentThread->cancelEnabled) return 0;
        }
        const int status = poll(&descriptor, 1, 100);
        if (status) return status < 0 ? errno : 0;
    }
}

bool GuestThreads::cancellationPending() {
    auto *session = State::active.load();
    if (!session || !currentThread) return false;
    std::lock_guard lock(session->mutex);
    return State::cancellationPending();
}
} // namespace mine::ohos

namespace mine {
bool guest_host_port_valid(uint32_t port) { return ohos::GuestThreads::hostPortValid(port); }
int thread_open_send_watch(mach_port_t name) { return ohos::GuestThreads::attachPortWatch(name); }
kern_return_t thread_modify_send_refs(mach_port_t name, mach_port_right_t right, int32_t delta) {
    return ohos::GuestThreads::modifyPortRefs(name, right, delta);
}
// The OHOS backend does not interrupt threads to sample their Linux registers.
uint64_t thread_sampling_epoch() { return 0; }
bool thread_cancel_pending() { return ohos::GuestThreads::cancellationPending(); }
}
