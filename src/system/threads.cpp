// SPDX-License-Identifier: MIT
#include "threads.hpp"
#include "../../sdk/include/mine/thread_abi.h"
#include "../../sdk/include/sys/qos.h"
#include "../bridge/thread_entry.h"
#include "../bridge/vm.hpp"
#include "../bridge/ipc.hpp"
#include "../launcher/supervisor.hpp"
#include "../launcher/syscall_dispatch.hpp"
#include "../launcher/native_arena.h"
#include "loader.hpp"
#include <algorithm>
#include <array>
#include <asm/prctl.h>
#include <atomic>
#include <cerrno>
#include <chrono>
#include <climits>
#include <condition_variable>
#include <cstdio>
#include <csignal>
#include "../bridge/signals.hpp"
#include <cstddef>
#include <cstring>
#include <fcntl.h>
#include <fstream>
#include <linux/futex.h>
#include <poll.h>
#include <pthread.h>
#include <sys/prctl.h>
#include <linux/sched.h>
#include <sys/resource.h>
#include <sys/syscall.h>
#include <set>
#include <time.h>
#include <ucontext.h>
#include <unistd.h>

namespace mine {
extern thread_local int guest_errno;
namespace {
constexpr size_t tsd_offset = mine_pthread_tsd_offset, tsd_count = mine_pthread_tsd_slots,
                 dynamic_first = mine_pthread_dynamic_key_first,
                 static_first = mine_pthread_static_key_first;
constexpr int destructor_iterations = 4;
constexpr int sample_idle = 0, sample_requested = 1, sample_writing = 2, sample_ready = 3,
              sample_terminated = 4;
static_assert(std::atomic<int>::is_always_lock_free);
static_assert(std::atomic<uint64_t>::is_always_lock_free);
static_assert(std::atomic<void *>::is_always_lock_free);
long native_sys(long n, long a=0, long b=0, long c=0, long d=0, long e=0, long f=0) {
    if (!mine_native_bridge_fast_enabled())
        return syscall(n, a, b, c, d, e, f);
    return mine_native_bridge_syscall(n, a, b, c, d, e, f);
}
static_assert(sizeof(x86_thread_state64_t) == x86_THREAD_STATE64_COUNT * sizeof(natural_t));
static_assert(THREAD_BASIC_INFO_COUNT == 10 && THREAD_IDENTIFIER_INFO_COUNT == 6);
static_assert(sizeof(mine_pthread) == 8192);
static_assert(offsetof(mine_pthread, __cleanup_stack) == 8);
static_assert(tsd_offset + tsd_count * sizeof(void *) <= sizeof(mine_pthread));
constexpr unsigned cancel_enabled = 1, cancel_async = 2, cancel_requested = 4;
constexpr unsigned async_pending = cancel_enabled | cancel_async | cancel_requested;
constexpr int darwin_deferred = 2, darwin_async = 0;
constexpr int guest_timeshare = 1, guest_rr = 2, guest_fifo = 4;
constexpr int lowest_reported = mine_thread_default_priority - mine_thread_priority_span;
int baseline_nice = 0;
int process_disk_priority = -1;
struct ThreadScheduling {
    mine_thread_schedule guest{guest_timeshare, mine_thread_default_priority, 10};
    int applied_policy = -1, applied_priority = 0;
    int legacy_priority = -1;
    MachThreadScheduling mach;
};
struct ThreadQoS {
    qos_class_t qos = QOS_CLASS_UNSPECIFIED;
    int relative = 0;
    auto operator<=>(const ThreadQoS &) const = default;
};
struct QoSOverride;
struct Thread {
    mine_pthread guest{};
    pthread_t native{};
    ThreadScheduling scheduling{};
    NativeThreadUsage usage{};
    ThreadQoS requested_qos;
    QoSOverride *qos_overrides = nullptr;
    bool explicit_schedule = false;
    int start_error = 0;
    uint64_t id = 0;
    uint32_t port = 0;
    uint32_t port_refs = 1; // The runtime's cached self-port reference.
    bool cached_port_ref = true;
    std::atomic<int> sample_state{sample_idle};
    std::atomic<unsigned> signal_users{0};
    x86_thread_state64_t sampled{};
    unsigned long old_gs = 0;
    sigset_t inherited_signals{};
    void *(*function)(void *) = nullptr;
    void *argument = nullptr, *result = nullptr;
    bool join_native = false;
    bool detached = false, joining = false, completed = false, ready = false;
    std::atomic<unsigned> cancel_flags{cancel_enabled};
    timer_t cancel_timer{};
    bool cancel_timer_live = false, cancel_waiting = false; // Protected by registry_mutex.
    bool exiting = false; // Only accessed by this thread.
    std::array<char, 64> name{}; // Darwin stores 63 bytes, independent of Linux comm.
    void **slots() {
        return reinterpret_cast<void **>(reinterpret_cast<char *>(&guest) + tsd_offset);
    }
};
struct QoSOverride {
    std::weak_ptr<Thread> thread;
    ThreadQoS value;
    QoSOverride *next;
    uint64_t generation;
};
static_assert(offsetof(Thread, guest) == 0);
constexpr unsigned signal_exiting = 1u << 31;
std::mutex registry_mutex;
std::condition_variable thread_changed;
std::unordered_map<mine_pthread *, std::shared_ptr<Thread>> threads;
std::unordered_map<mach_port_t, std::shared_ptr<Thread>> ports;
std::atomic<uint64_t> qos_fork_generation{0};
std::shared_ptr<Thread> main_thread;
size_t running_threads = 0;
bool ever_threaded = false; // Protected by registry_mutex; never reset on join.
// Process-local thread port names. The thread endpoint is managed by Mine;
// these names are not Linux thread IDs or native pthread pointers.
// Darwin inline unfair-lock operations reserve the low bit for contention.
// Keep all owner names odd, nonzero, and distinct from the dead-port sentinel.
constexpr mach_port_t bootstrap_endpoint = 0x102;
constexpr mach_port_t host_endpoint = 0x100;
mach_port_urefs_t bootstrap_refs = 0, host_refs = 0;
mach_port_urefs_t *special_refs(mach_port_t name) {
    if (name == bootstrap_endpoint) return &bootstrap_refs;
    if (name == host_endpoint) return &host_refs;
    return nullptr;
}
mach_port_urefs_t taskExtraRefs = 0;
uint32_t next_thread_port = mine_pthread_main_port;
thread_local std::shared_ptr<Thread> current_thread;
// The handler touches only a pre-existing record and lock-free atomics. It must
// never access shared_ptr, the port registry, malloc or native pthread locks.
thread_local std::atomic<Thread *> signal_thread{nullptr};
thread_local std::atomic<uint64_t> sampling_epoch{0};
std::mutex sampling_mutex;
int sampling_signal = 0;

[[noreturn]] void host_thread_exit(void *result);
[[noreturn]] void deliver_async_cancel() {
    // Darwin's PTHREAD_CANCELED is the pointer value 1.
    host_thread_exit(reinterpret_cast<void *>(1));
}
void async_cancel_handler(int, siginfo_t *info, void *context) {
    Thread *target = signal_thread.load(std::memory_order_relaxed);
    if (!target || !info || info->si_code != SI_TIMER)
        return;
    unsigned flags = async_pending;
    auto &regs = static_cast<ucontext_t *>(context)->uc_mcontext.gregs;
    // Let a native bridge return with its lock/RAII state intact. A timer only
    // exists for a pending request and retries while the target is in native code.
    if (target->cancel_flags.load(std::memory_order_acquire) != flags ||
        !sud_guest_pc(regs[REG_RIP]) ||
        !target->cancel_flags.compare_exchange_strong(flags, flags & ~cancel_enabled,
                                                     std::memory_order_acq_rel))
        return;
    // rt_sigreturn restores the original mask before any guest cleanup runs.
    // Preserve the interrupted AMD64 red zone and enter with SysV stack alignment.
    regs[REG_RSP] = ((regs[REG_RSP] - 128) & ~greg_t(15)) - sizeof(void *);
    regs[REG_RIP] = reinterpret_cast<greg_t>(&deliver_async_cancel);
}
std::once_flag cancel_signal_once;
int cancel_signal_error = 0, cancel_signal = 0;
int prepare_async_cancel() {
    std::call_once(cancel_signal_once, [] {
        cancel_signal = SIGRTMAX - 1;
        struct sigaction previous{}, action{};
        if (sigaction(cancel_signal, nullptr, &previous)) {
            cancel_signal_error = darwin_errno(errno);
        } else if (previous.sa_handler != SIG_DFL) {
            cancel_signal_error = 45;
        } else {
            action.sa_sigaction = async_cancel_handler;
            action.sa_flags = SA_SIGINFO;
            sigemptyset(&action.sa_mask);
            if (sigaction(cancel_signal, &action, nullptr))
                cancel_signal_error = darwin_errno(errno);
        }
    });
    if (cancel_signal_error)
        return cancel_signal_error;
    sigset_t mask;
    sigemptyset(&mask);
    sigaddset(&mask, cancel_signal);
    return darwin_errno(pthread_sigmask(SIG_UNBLOCK, &mask, nullptr));
}
void clear_cancel_timer(Thread &thread) {
    if (thread.cancel_timer_live) {
        timer_delete(thread.cancel_timer);
        thread.cancel_timer_live = false;
    }
}
int arm_cancel_timer(Thread &thread) {
    if (thread.cancel_timer_live)
        return 0;
    int error = start_thread_cancel_interrupt(static_cast<pid_t>(thread.id), thread.cancel_timer);
    thread.cancel_timer_live = !error;
    return error;
}
void sample_handler(int, siginfo_t *, void *context) {
    int saved_errno = errno;
    sampling_epoch.fetch_add(1, std::memory_order_relaxed);
    Thread *thread = signal_thread.load(std::memory_order_relaxed);
    int expected = sample_requested;
    if (thread && thread->sample_state.compare_exchange_strong(expected, sample_writing,
                                                               std::memory_order_acquire)) {
        const auto *uc = static_cast<const ucontext_t *>(context);
        const auto &r = uc->uc_mcontext.gregs;
        auto &s = thread->sampled;
        s.__rax = r[REG_RAX];
        s.__rbx = r[REG_RBX];
        s.__rcx = r[REG_RCX];
        s.__rdx = r[REG_RDX];
        s.__rdi = r[REG_RDI];
        s.__rsi = r[REG_RSI];
        s.__rbp = r[REG_RBP];
        s.__rsp = r[REG_RSP];
        s.__r8 = r[REG_R8];
        s.__r9 = r[REG_R9];
        s.__r10 = r[REG_R10];
        s.__r11 = r[REG_R11];
        s.__r12 = r[REG_R12];
        s.__r13 = r[REG_R13];
        s.__r14 = r[REG_R14];
        s.__r15 = r[REG_R15];
        s.__rip = r[REG_RIP];
        s.__rflags = r[REG_EFL];
        uint64_t selectors = r[REG_CSGSFS];
        s.__cs = selectors & 0xffff;
        s.__gs = (selectors >> 16) & 0xffff;
        s.__fs = (selectors >> 32) & 0xffff;
        thread->sample_state.store(sample_ready, std::memory_order_release);
        native_sys(SYS_futex, reinterpret_cast<long>(&thread->sample_state), FUTEX_WAKE_PRIVATE, 1, 0, 0, 0);
    }
    errno = saved_errno;
}
void initialize_sampling() {
    sampling_signal = SIGRTMAX;
    struct sigaction previous{}, action{};
    if (sigaction(sampling_signal, nullptr, &previous) || previous.sa_handler != SIG_DFL)
        throw Error("thread_sampling", "reserved sampling signal is unavailable", "host");
    action.sa_sigaction = sample_handler;
    action.sa_flags = SA_SIGINFO | SA_RESTART;
    sigemptyset(&action.sa_mask);
    if (sigaction(sampling_signal, &action, nullptr))
        throw Error("thread_sampling", "unable to install thread sampling handler", "host");
}
struct Key {
    bool allocated = false;
    void (*destructor)(void *) = nullptr;
};
std::mutex keys_mutex;
std::array<Key, tsd_count> keys;

void *get_slot(Thread &thread, size_t key) {
    return __atomic_load_n(thread.slots() + key, __ATOMIC_RELAXED);
}
void set_slot(Thread &thread, size_t key, const void *value) {
    __atomic_store_n(thread.slots() + key, const_cast<void *>(value), __ATOMIC_RELAXED);
}
int apply_qos(const Thread &thread, ThreadQoS requested);
void attach_thread(const std::shared_ptr<Thread> &thread) {
    current_thread = thread;
    signal_thread.store(thread.get(), std::memory_order_relaxed);
    sigset_t sampling_mask;
    sigemptyset(&sampling_mask);
    sigaddset(&sampling_mask, sampling_signal);
    if (pthread_sigmask(SIG_UNBLOCK, &sampling_mask, nullptr))
        throw Error("thread_sampling", "unable to unblock thread sampling signal", "host");
    thread->guest.__sig = 0x54485244;
    thread->id = uint64_t(syscall(SYS_gettid));
    // Apple's x86_64 direct thread-id accessor reads GS:-8.
    std::memcpy(reinterpret_cast<char *>(&thread->guest) + tsd_offset - 8, &thread->id, 8);
    set_slot(*thread, 0, &thread->guest);
    set_slot(*thread, 1, &guest_errno);
    if (syscall(SYS_arch_prctl, ARCH_GET_GS, &thread->old_gs) ||
        syscall(SYS_arch_prctl, ARCH_SET_GS, thread->slots()))
        throw Error("thread_tls", "unable to establish Darwin GS thread storage", "host");
    // Linux cancellation uses forced unwinding, which must not cross guest code.
    pthread_setcancelstate(PTHREAD_CANCEL_DISABLE, nullptr);
    std::lock_guard lock(registry_mutex);
    if (thread->requested_qos.qos != QOS_CLASS_UNSPECIFIED)
        thread->start_error = apply_qos(*thread, thread->requested_qos);
    if (!thread->start_error && process_disk_priority >= 0 && native_sys(SYS_ioprio_set, 1, 0, process_disk_priority))
        thread->start_error = darwin_errno(errno);
    if (thread->start_error) {
        thread->ready = true;
        --running_threads;
        threads.erase(&thread->guest);
        thread_changed.notify_all();
        return;
    }
    if (!next_thread_port || next_thread_port == UINT32_MAX)
        throw Error("thread_port", "thread port namespace exhausted", "host");
    thread->port = next_thread_port;
    next_thread_port += 2;
    ports.emplace(thread->port, thread);
    set_slot(*thread, 3, reinterpret_cast<void *>(uintptr_t(thread->port)));
    sud_thread_enter();
    thread->ready = true;
    thread_changed.notify_all();
}
void clean_key(Thread &thread, size_t index) {
    void (*destructor)(void *) = nullptr;
    void *value = nullptr;
    {
        std::lock_guard lock(keys_mutex);
        if (keys[index].allocated) {
            value = get_slot(thread, index);
            set_slot(thread, index, nullptr);
            destructor = keys[index].destructor;
        }
    }
    if (value && destructor)
        destructor(value);
}
void run_cleanup() {
    auto &thread = *current_thread;
    {
        std::lock_guard lock(registry_mutex);
        thread.cancel_flags.fetch_and(~cancel_enabled, std::memory_order_acq_rel);
        clear_cancel_timer(thread);
        thread.exiting = true;
    }
    while (auto *handler = thread.guest.__cleanup_stack) {
        thread.guest.__cleanup_stack = handler->__next;
        handler->__routine(handler->__arg);
    }
    // Darwin runs dynamic keys before fixed framework keys on each pass.
    for (int pass = 0; pass < destructor_iterations; ++pass) {
        for (size_t key = dynamic_first; key < tsd_count; ++key)
            clean_key(thread, key);
        for (size_t key = static_first; key < dynamic_first; ++key)
            clean_key(thread, key);
    }
    auto reply = mach_port_t(reinterpret_cast<uintptr_t>(get_slot(thread, mine_pthread_mig_reply_slot)));
    if (MACH_PORT_VALID(reply)) {
        set_slot(thread, mine_pthread_mig_reply_slot, nullptr);
        ipc_modify_refs(current_task_port, reply, MACH_PORT_RIGHT_RECEIVE, -1);
    }
    clear_thread_tls();
}
void complete_thread(void *result) {
    auto &thread = *current_thread;
    // Keep the native TID alive until in-flight asynchronous sends finish.
    thread.signal_users.fetch_or(signal_exiting, std::memory_order_acq_rel);
    while (thread.signal_users.load(std::memory_order_acquire) != signal_exiting)
        sched_yield();
    std::lock_guard lock(registry_mutex);
    thread.result = result;
    thread.completed = true;
    thread.cancel_waiting = false;
    if (thread.cached_port_ref) {
        thread.cached_port_ref = false;
        --thread.port_refs;
    }
    ipc_external_send_event(thread.port, thread.port_refs ? SendRightEvent::dead : SendRightEvent::deleted);
    if (!thread.port_refs)
        ports.erase(thread.port);
    int pending = sample_requested;
    if (thread.sample_state.compare_exchange_strong(pending, sample_terminated,
                                                    std::memory_order_release))
        native_sys(SYS_futex, reinterpret_cast<long>(&thread.sample_state), FUTEX_WAKE_PRIVATE, 1, 0, 0, 0);
    --running_threads;
    if (thread.detached)
        threads.erase(&thread.guest);
    thread_changed.notify_all();
}
// Linux sched_attr version 0. The syscall keeps class, RT priority and nice
// changes atomic and works on glibc releases without sched_setattr wrappers.
struct KernelSchedule {
    uint32_t size = sizeof(KernelSchedule), policy = 0;
    uint64_t flags = 0;
    int32_t nice = 0;
    uint32_t priority = 0;
    uint64_t runtime = 0, deadline = 0, period = 0;
};
static_assert(sizeof(KernelSchedule) == 48);
struct KernelQoSSchedule {
    KernelSchedule base;
    uint32_t minimum = UINT32_MAX, maximum = UINT32_MAX;
};
static_assert(sizeof(KernelQoSSchedule) == 56);
int apply_kernel_schedule(pid_t tid, KernelQoSSchedule settings) {
    if (native_sys(SYS_sched_setattr, tid, reinterpret_cast<long>(&settings), 0) == 0)
        return 0;
    if (errno != EOPNOTSUPP || !(settings.base.flags & SCHED_FLAG_UTIL_CLAMP))
        return darwin_errno(errno);

    // Kernels built without CONFIG_UCLAMP_TASK still support the base
    // scheduling policy. Keep guest QoS bookkeeping on those hosts.
    settings.base.size = sizeof(KernelSchedule);
    settings.base.flags &= ~uint64_t(SCHED_FLAG_UTIL_CLAMP);
    if (native_sys(SYS_sched_setattr, tid, reinterpret_cast<long>(&settings), 0) < 0)
        return darwin_errno(errno);
    return 0;
}
void apply_mach_qos_clamps(KernelQoSSchedule &native, const MachThreadScheduling &policy) {
    if (!policy.importance && !policy.latency_tier && !policy.throughput_tier)
        return;
    constexpr int utilization_scale = 1024;
    constexpr int tier_count = 6;
    const int boost = std::clamp(policy.importance, -32, 32) * 16;
    const int latency = policy.latency_tier ? (tier_count + 1 - (policy.latency_tier & 0xff)) * 64 : 0;
    const int limit = policy.throughput_tier
        ? utilization_scale - ((policy.throughput_tier & 0xff) - 1) * 128 : utilization_scale;
    if (native.minimum == UINT32_MAX) native.minimum = 0;
    native.maximum = std::min({native.maximum, uint32_t(limit),
                               uint32_t(utilization_scale + std::min(0, boost))});
    native.minimum = std::min(native.maximum,
                              std::max(native.minimum, uint32_t(std::max(latency, boost))));
}
void fill_effective_qos_clamps(KernelQoSSchedule &native, ThreadQoS effective, int legacy_priority) {
    native.base.size = sizeof(native);
    native.base.flags |= SCHED_FLAG_UTIL_CLAMP;
    const int reduction = -effective.relative * 8;
    switch (effective.qos) {
    case QOS_CLASS_BACKGROUND: native.minimum = 0; native.maximum = 512 - reduction; break;
    case QOS_CLASS_UTILITY: native.minimum = 0; native.maximum = 768 - reduction; break;
    case QOS_CLASS_DEFAULT: native.minimum = 0; native.maximum = 1024 - reduction; break;
    case QOS_CLASS_USER_INITIATED: native.minimum = 384 - reduction; native.maximum = 1024; break;
    case QOS_CLASS_USER_INTERACTIVE: native.minimum = 640 - reduction; native.maximum = 1024; break;
    default:
        if (legacy_priority >= 0) {
            const int delta = (legacy_priority - mine_thread_default_priority) * 24;
            native.minimum = std::max(0, delta);
            native.maximum = 1024 + std::min(0, delta);
        }
        break;
    }
}
ThreadQoS effective_qos(const Thread &thread, ThreadQoS requested) {
    auto effective = requested;
    for (auto *item = thread.qos_overrides; item; item = item->next)
        effective = std::max(effective, item->value);
    return effective;
}
int apply_schedule(pid_t tid, ThreadScheduling &state, const mine_thread_schedule &guest,
                   const Thread *thread = nullptr, bool legacy = false, int baseline = baseline_nice) {
    if (guest.priority < 0 || guest.priority > 79)
        return 22;
    KernelQoSSchedule settings;
    auto &native = settings.base;
    switch (guest.policy) {
    case guest_timeshare:
        native.policy = SCHED_OTHER;
        if (legacy) {
            // Utilization hints keep legacy priorities reversible for users
            // without permission to restore a decreased nice value.
            errno = 0;
            native.nice = getpriority(PRIO_PROCESS, tid);
            if (errno) return darwin_errno(errno);
        } else {
            native.nice = std::clamp(baseline + mine_thread_default_priority - guest.priority,
                                     -20, 19);
        }
        break;
    case guest_fifo:
    case guest_rr: {
        native.policy = guest.policy == guest_fifo ? SCHED_FIFO : SCHED_RR;
        int minimum = sched_get_priority_min(native.policy);
        int maximum = sched_get_priority_max(native.policy);
        if (minimum < 0 || maximum < minimum)
            return darwin_errno(errno);
        constexpr int span = 2 * mine_thread_priority_span;
        int level = std::clamp(guest.priority - lowest_reported, 0, span);
        native.priority = minimum + (level * (maximum - minimum) + span / 2) / span;
        break;
    }
    default:
        return 22;
    }
    const int legacy_priority = legacy && guest.policy == guest_timeshare ? guest.priority : -1;
    if (thread && (legacy || state.legacy_priority >= 0)) {
        fill_effective_qos_clamps(settings, effective_qos(*thread, legacy ? ThreadQoS{} : thread->requested_qos),
                                  legacy_priority);
        apply_mach_qos_clamps(settings, state.mach);
    }
    if (const int error = apply_kernel_schedule(tid, settings))
        return error;
    state.guest = guest;
    state.applied_policy = int(native.policy);
    state.applied_priority = native.policy == SCHED_OTHER ? native.nice : int(native.priority);
    state.legacy_priority = legacy_priority;
    return 0;
}
int host_thread_set_schedule(mine_pthread *id, const mine_thread_schedule *schedule) {
    if (!schedule)
        return 22;
    std::lock_guard lock(registry_mutex);
    auto it = threads.find(id);
    if (it == threads.end() || !it->second->ready || it->second->completed)
        return 3;
    return apply_schedule(it->second->id, it->second->scheduling, *schedule, it->second.get());
}
bool valid_qos(ThreadQoS value) {
    return value.relative >= QOS_MIN_RELATIVE_PRIORITY && value.relative <= 0 &&
        (value.qos == QOS_CLASS_BACKGROUND || value.qos == QOS_CLASS_UTILITY ||
         value.qos == QOS_CLASS_DEFAULT || value.qos == QOS_CLASS_USER_INITIATED ||
         value.qos == QOS_CLASS_USER_INTERACTIVE);
}
int apply_qos(const Thread &thread, ThreadQoS requested) {
    // Keep the thread's scheduling policy and nice value. Utilization hints
    // allow an unprivileged caller to raise and later restore a worker's QoS.
    KernelQoSSchedule native;
    native.base.flags = SCHED_FLAG_KEEP_ALL;
    fill_effective_qos_clamps(native, effective_qos(thread, requested), thread.scheduling.legacy_priority);
    apply_mach_qos_clamps(native, thread.scheduling.mach);
    return apply_kernel_schedule(thread.id, native);
}
int host_thread_get_qos(mine_pthread *id, qos_class_t *qos, int *relative) {
    std::lock_guard lock(registry_mutex);
    auto it = threads.find(id);
    if (it == threads.end() || !it->second->ready || it->second->completed) return 3;
    if (qos) *qos = it->second->requested_qos.qos;
    if (relative) *relative = it->second->requested_qos.relative;
    return 0;
}
int host_thread_set_self_qos(qos_class_t qos, int relative) {
    ThreadQoS requested{qos, relative};
    if (!valid_qos(requested)) return 22;
    std::lock_guard lock(registry_mutex);
    if (int error = apply_qos(*current_thread, requested)) return error;
    current_thread->requested_qos = requested;
    return 0;
}
int host_thread_set_qos(mine_pthread *id, qos_class_t qos, int relative) {
    ThreadQoS requested{qos,relative};
    // Foundation restores a pool thread's original unspecified policy after
    // scoped work. The public self setter continues to accept named classes.
    if (!(qos==QOS_CLASS_UNSPECIFIED && relative==0) && !valid_qos(requested)) return 22;
    std::lock_guard lock(registry_mutex);
    auto it=threads.find(id);
    if (it==threads.end() || !it->second->ready || it->second->completed) return 3;
    if (it->second->requested_qos==requested) return 0;
    if (int error=apply_qos(*it->second,requested)) return error;
    it->second->requested_qos=requested;
    return 0;
}
QoSOverride *host_thread_start_qos_override(mine_pthread *id, qos_class_t qos, int relative) {
    ThreadQoS requested{qos, relative};
    if (!valid_qos(requested)) return nullptr;
    std::lock_guard lock(registry_mutex);
    auto it = threads.find(id);
    if (it == threads.end() || !it->second->ready || it->second->completed) return nullptr;
    auto &thread = *it->second;
    auto override = std::unique_ptr<QoSOverride>(new (std::nothrow) QoSOverride{
        it->second, requested, thread.qos_overrides, qos_fork_generation.load(std::memory_order_relaxed)});
    if (!override) return nullptr;
    thread.qos_overrides = override.get();
    if (apply_qos(thread, thread.requested_qos)) {
        thread.qos_overrides = override->next;
        return nullptr;
    }
    return override.release();
}
int host_thread_end_qos_override(QoSOverride *override) {
    if (!override) return 22;
    std::unique_ptr<QoSOverride> owned(override);
    if (override->generation != qos_fork_generation.load(std::memory_order_relaxed)) return 0;
    std::lock_guard lock(registry_mutex);
    auto thread = override->thread.lock();
    if (!thread || thread->completed) return 0;
    auto **link = &thread->qos_overrides;
    while (*link && *link != override) link = &(*link)->next;
    if (!*link) return 22;
    *link = override->next;
    return apply_qos(*thread, thread->requested_qos);
}
kern_return_t mach_schedule_result(int error) {
    switch (error) {
    case 0: return KERN_SUCCESS;
    case 1: case 13: return KERN_POLICY_LIMIT;
    case 16: return KERN_POLICY_LIMIT;
    case 3: return KERN_TERMINATED;
    case 12: return KERN_RESOURCE_SHORTAGE;
    case 22: return KERN_INVALID_ARGUMENT;
    case 45: case 78: return KERN_NOT_SUPPORTED;
    default: return KERN_FAILURE;
    }
}
kern_return_t unknown_mach_policy(thread_policy_flavor_t flavor) {
    return flavor == THREAD_AFFINITY_POLICY ? KERN_NOT_SUPPORTED : KERN_INVALID_POLICY;
}
kern_return_t set_mach_thread_policy(pid_t tid, MachThreadScheduling &state, thread_policy_flavor_t flavor,
                                    const integer_t *words, mach_msg_type_number_t count, ThreadQoS qos,
                                    int legacy_priority) {
    const auto required = native_thread_policy_words(flavor);
    if (!required) return unknown_mach_policy(flavor);
    if ((count < required && flavor != THREAD_EXTENDED_POLICY) || (count && !words))
        return KERN_INVALID_ARGUMENT;

    auto requested = state;
    KernelQoSSchedule settings;
    auto &native = settings.base;
    switch (flavor) {
    case THREAD_EXTENDED_POLICY: {
        if (native_sys(SYS_sched_getattr, tid, reinterpret_cast<long>(&native), sizeof(native), 0) < 0)
            return mach_schedule_result(darwin_errno(errno));
        const bool timeshare = count == 0 || words[0] == TRUE;
        if ((timeshare && native.policy == SCHED_OTHER) ||
            (!timeshare && (native.policy == SCHED_RR || native.policy == SCHED_FIFO)))
            return KERN_SUCCESS;
        const auto nice = native.nice;
        native = {};
        native.policy = timeshare ? SCHED_OTHER : SCHED_RR;
        native.nice = nice;
        if (!timeshare) {
            const int priority = sched_get_priority_min(SCHED_RR);
            if (priority < 0) return mach_schedule_result(darwin_errno(errno));
            native.priority = uint32_t(priority);
        }
        break;
    }
    case THREAD_TIME_CONSTRAINT_POLICY: {
        thread_time_constraint_policy_data_t info;
        static_assert(sizeof(info) == THREAD_TIME_CONSTRAINT_POLICY_COUNT * sizeof(integer_t));
        std::memcpy(&info, words, sizeof(info));
        if (!info.computation || info.constraint < info.computation ||
            (info.period && info.period < info.constraint)) return KERN_INVALID_ARGUMENT;
        if (!info.preemptible) return KERN_NOT_SUPPORTED;
        // Mine's Mach absolute timebase and Linux's deadline parameters both use nanoseconds.
        native.policy = SCHED_DEADLINE;
        native.flags = SCHED_FLAG_RESET_ON_FORK;
        native.runtime = info.computation;
        native.deadline = info.constraint;
        native.period = info.period ? info.period : info.constraint;
        requested.aperiodic_deadline = !info.period;
        break;
    }
    case THREAD_PRECEDENCE_POLICY:
        requested.importance = words[0];
        native.flags = SCHED_FLAG_KEEP_ALL;
        break;
    case THREAD_LATENCY_QOS_POLICY:
    case THREAD_THROUGHPUT_QOS_POLICY: {
        const bool latency = flavor == THREAD_LATENCY_QOS_POLICY;
        const int tier_base = latency ? 0xff0000 : 0xfe0000;
        const int tier = words[0];
        if (tier && (tier < tier_base + 1 || tier > tier_base + 6))
            return KERN_INVALID_ARGUMENT;
        (latency ? requested.latency_tier : requested.throughput_tier) = tier;
        native.flags = SCHED_FLAG_KEEP_ALL;
        break;
    }
    }
    if (native.flags & SCHED_FLAG_KEEP_ALL) {
        fill_effective_qos_clamps(settings, qos, legacy_priority);
        apply_mach_qos_clamps(settings, requested);
    }
    if (const int error = apply_kernel_schedule(tid, settings))
        return mach_schedule_result(error);
    state = requested;
    return KERN_SUCCESS;
}
kern_return_t get_mach_thread_policy(pid_t tid, const MachThreadScheduling &state, thread_policy_flavor_t flavor,
                                    integer_t *words, mach_msg_type_number_t *count, boolean_t *get_default) {
    const auto required = native_thread_policy_words(flavor);
    if (!required) return unknown_mach_policy(flavor);
    if (!count || !get_default || *count < required || !words) return KERN_INVALID_ARGUMENT;
    switch (flavor) {
    case THREAD_EXTENDED_POLICY:
    case THREAD_TIME_CONSTRAINT_POLICY: {
        KernelSchedule native;
        if (!*get_default && native_sys(SYS_sched_getattr, tid, reinterpret_cast<long>(&native),
                                       sizeof(native), 0) < 0)
            return mach_schedule_result(darwin_errno(errno));
        const bool deadline = !*get_default && native.policy == SCHED_DEADLINE;
        if (flavor == THREAD_EXTENDED_POLICY) {
            if (deadline) *get_default = TRUE;
            words[0] = *get_default || (native.policy != SCHED_RR && native.policy != SCHED_FIFO);
        } else {
            *get_default = !deadline;
            const thread_time_constraint_policy_data_t info{
                deadline && !state.aperiodic_deadline ? uint32_t(native.period) : 0,
                deadline ? uint32_t(native.runtime) : 1000000,
                deadline ? uint32_t(native.deadline) : 2000000,
                TRUE,
            };
            std::memcpy(words, &info, sizeof(info));
        }
        break;
    }
    case THREAD_PRECEDENCE_POLICY: words[0] = *get_default ? 0 : state.importance; break;
    case THREAD_LATENCY_QOS_POLICY: words[0] = *get_default ? 0 : state.latency_tier; break;
    case THREAD_THROUGHPUT_QOS_POLICY: words[0] = *get_default ? 0 : state.throughput_tier; break;
    }
    *count = required;
    return KERN_SUCCESS;
}
kern_return_t host_thread_policy_set(thread_act_t port, thread_policy_flavor_t flavor, thread_policy_t words,
                                     mach_msg_type_number_t count) {
    std::lock_guard lock(registry_mutex);
    auto it = ports.find(port);
    if (it == ports.end() || !it->second->port_refs) return MACH_SEND_INVALID_DEST;
    auto &thread = *it->second;
    if (thread.completed) return KERN_TERMINATED;
    return set_mach_thread_policy(thread.id, thread.scheduling.mach, flavor, words, count,
                                  effective_qos(thread, thread.requested_qos), thread.scheduling.legacy_priority);
}
kern_return_t host_thread_policy_get(thread_act_t port, thread_policy_flavor_t flavor, thread_policy_t words,
                                     mach_msg_type_number_t *count, boolean_t *get_default) {
    std::lock_guard lock(registry_mutex);
    auto it = ports.find(port);
    if (it == ports.end() || !it->second->port_refs) return MACH_SEND_INVALID_DEST;
    const auto &thread = *it->second;
    if (thread.completed) return KERN_TERMINATED;
    return get_mach_thread_policy(thread.id, thread.scheduling.mach, flavor, words, count, get_default);
}
kern_return_t host_thread_policy(thread_act_t port, policy_t policy, policy_base_t base,
                                 mach_msg_type_number_t count, boolean_t set_limit) {
    if (policy != POLICY_TIMESHARE && policy != POLICY_RR && policy != POLICY_FIFO)
        return KERN_INVALID_POLICY;
    if (!base || count != (policy == POLICY_RR ? POLICY_RR_BASE_COUNT : 1))
        return KERN_INVALID_ARGUMENT;
    constexpr int max_user_priority = 63, max_kernel_priority = 127;
    if (!set_limit && base[0] > max_user_priority) return KERN_POLICY_LIMIT;
    if (base[0] < 0 || base[0] > max_kernel_priority) return KERN_INVALID_ARGUMENT;
    std::lock_guard lock(registry_mutex);
    auto it = ports.find(port);
    if (it == ports.end() || !it->second->port_refs) return KERN_INVALID_ARGUMENT;
    auto &thread = *it->second;
    if (thread.completed) return KERN_TERMINATED;
    // XNU's obsolete interface validates set_limit but does not install a
    // new maximum. The effective priority remains bounded by the task.
    const mine_thread_schedule schedule{policy, std::min(base[0], max_user_priority),
                                       policy == POLICY_RR ? base[1] : 10};
    int error = apply_schedule(thread.id, thread.scheduling, schedule, &thread, true);
    if (!error) thread.requested_qos = {};
    return mach_schedule_result(error);
}
int read_schedule(pid_t tid, const ThreadScheduling &state, mine_thread_schedule *out, int baseline) {
    KernelSchedule native{};
    if (native_sys(SYS_sched_getattr, tid, reinterpret_cast<long>(&native), sizeof(native), 0, 0, 0) < 0)
        return darwin_errno(errno);
    int effective = native.policy == SCHED_OTHER ? native.nice : int(native.priority);
    if (state.applied_policy == int(native.policy) && state.applied_priority == effective) {
        *out = state.guest;
        return 0;
    }
    if (native.policy == SCHED_OTHER || native.policy == SCHED_BATCH || native.policy == SCHED_IDLE) {
        *out = {guest_timeshare, mine_thread_default_priority + baseline - native.nice, 10};
        return 0;
    }
    if (native.policy != SCHED_FIFO && native.policy != SCHED_RR)
        return 45;
    int minimum = sched_get_priority_min(native.policy), maximum = sched_get_priority_max(native.policy);
    if (minimum < 0 || maximum <= minimum)
        return 45;
    int level = ((effective - minimum) * (2 * mine_thread_priority_span) +
                 (maximum - minimum) / 2) / (maximum - minimum);
    *out = {native.policy == SCHED_FIFO ? guest_fifo : guest_rr, lowest_reported + level, 10};
    return 0;
}
int host_thread_get_schedule(mine_pthread *id, mine_thread_schedule *out) {
    if (!out)
        return 22;
    std::lock_guard lock(registry_mutex);
    auto it = threads.find(id);
    if (it == threads.end() || !it->second->ready || it->second->completed)
        return 3;
    return read_schedule(it->second->id, it->second->scheduling, out, baseline_nice);
}
void *start_thread(void *argument) {
    // All native workers are detached. Mine joins the guest completion state;
    // this also allows another guest thread to join the guest main thread.
    std::unique_ptr<std::shared_ptr<Thread>> start(
        static_cast<std::shared_ptr<Thread> *>(argument));
    auto record = *start;
    start.reset();
    if (record->explicit_schedule) {
        int error = apply_schedule(0, record->scheduling, record->scheduling.guest);
        if (error) {
            std::lock_guard lock(registry_mutex);
            record->start_error = error;
            record->ready = true;
            --running_threads;
            threads.erase(&record->guest);
            thread_changed.notify_all();
            return nullptr;
        }
    }
    try {
        attach_thread(record);
    } catch (const Error &) {
        static const char message[] =
            "{\"error\":\"thread_tls\",\"category\":\"host\","
            "\"message\":\"unable to establish Darwin GS thread storage\"}\n";
        (void)::write(2, message, sizeof(message) - 1);
        ::_exit(125);
    }
    if (record->start_error) {
        syscall(SYS_arch_prctl, ARCH_SET_GS, record->old_gs);
        signal_thread.store(nullptr, std::memory_order_relaxed);
        current_thread.reset();
        return nullptr;
    }
    void *result = nullptr;
    pthread_sigmask(SIG_SETMASK, &record->inherited_signals, nullptr);
    if (!mine_invoke_thread(record->function, record->argument, &result))
        run_cleanup();
    sigset_t guest_signals = native_signal_set(0x7fffffff);
    pthread_sigmask(SIG_BLOCK, &guest_signals, nullptr);
    complete_thread(result);
    syscall(SYS_arch_prctl, ARCH_SET_GS, record->old_gs);
    signal_thread.store(nullptr, std::memory_order_relaxed);
    current_thread.reset();
    sud_thread_retire();
    return nullptr;
}
int create_thread(mine_pthread **id, void *(*function)(void *), void *argument,
                  size_t stack_size, size_t guard_size, int detached,
                  const mine_thread_schedule *schedule, ThreadQoS qos, void *stack_base = nullptr) {
    if (!id || !function || (detached != 1 && detached != 2))
        return 22;
    try {
        auto thread = std::make_shared<Thread>();
        thread->function = function;
        thread->argument = argument;
        thread->detached = detached == 2;
        // A caller-supplied stack must remain in use until host pthread teardown.
        thread->join_native = stack_base && !thread->detached;
        thread->requested_qos = qos;
        auto start = std::make_unique<std::shared_ptr<Thread>>(thread);
        pthread_attr_t attr;
        int error = pthread_attr_init(&attr);
        if (error)
            return darwin_errno(error);
        error = pthread_attr_setdetachstate(&attr, thread->join_native ? PTHREAD_CREATE_JOINABLE :
                                                                        PTHREAD_CREATE_DETACHED);
        if (!error) {
            if (stack_base) error = pthread_attr_setstack(&attr, stack_base, stack_size);
            else error = pthread_attr_setstacksize(&attr, stack_size);
        }
        if (!error)
            error = pthread_attr_setguardsize(&attr, guard_size);
        if (error) {
            pthread_attr_destroy(&attr);
            return darwin_errno(error);
        }
        std::unique_lock lock(registry_mutex);
        if (schedule) {
            thread->scheduling.guest = *schedule;
            thread->explicit_schedule = true;
        } else {
            thread->scheduling = current_thread->scheduling;
        }
        threads.emplace(&thread->guest, thread);
        // The child can receive guest callbacks only after its Darwin GS and
        // thread identity exist. Preserve the creator's actual signal mask.
        sigset_t guest_signals = native_signal_set(0x7fffffff);
        pthread_sigmask(SIG_BLOCK, &guest_signals, &thread->inherited_signals);
        error = pthread_create(&thread->native, &attr, start_thread, start.get());
        pthread_attr_destroy(&attr);
        if (error) {
            threads.erase(&thread->guest);
            lock.unlock();
            pthread_sigmask(SIG_SETMASK, &thread->inherited_signals, nullptr);
            return darwin_errno(error);
        }
        start.release();
        ever_threaded = true;
        ++running_threads;
        *id = &thread->guest;
        lock.unlock();
        pthread_sigmask(SIG_SETMASK, &thread->inherited_signals, nullptr);
        lock.lock();
        thread_changed.wait(lock, [&thread] { return thread->ready; });
        if (thread->start_error) {
            *id = nullptr;
            if (thread->join_native) {
                lock.unlock();
                pthread_join(thread->native, nullptr);
            }
        }
        return thread->start_error;
    } catch (const std::bad_alloc &) {
        return 12;
    }
}
int host_create_scheduled(mine_pthread **id, void *(*function)(void *), void *argument,
                          size_t stack_size, size_t guard_size, int detached,
                          const mine_thread_schedule *schedule) {
    return create_thread(id, function, argument, stack_size, guard_size, detached, schedule, {});
}
int host_create_qos(mine_pthread **id, void *(*function)(void *), void *argument,
                    size_t stack_size, size_t guard_size, int detached, qos_class_t qos, int relative) {
    ThreadQoS requested{qos, relative};
    if (!valid_qos(requested)) return 22;
    return create_thread(id, function, argument, stack_size, guard_size, detached, nullptr, requested);
}
int host_create(mine_pthread **id, void *(*function)(void *), void *argument, size_t stack_size,
                size_t guard_size, int detached) {
    return create_thread(id, function, argument, stack_size, guard_size, detached, nullptr, {});
}
int host_create_on_stack(mine_pthread **id, void *(*function)(void *), void *argument,
                         const mine_thread_stack *stack) {
    if (!stack || !stack->base) return 22;
    const ThreadQoS qos{qos_class_t(stack->qos), stack->relative_priority};
    if (stack->qos && !valid_qos(qos)) return 22;
    return create_thread(id, function, argument, stack->size, 0, stack->detached,
                         stack->explicit_schedule ? &stack->schedule : nullptr, qos, stack->base);
}
int host_join(mine_pthread *id, void **result) {
    if (id == &current_thread->guest)
        return 11;
    std::unique_lock lock(registry_mutex);
    auto found = threads.find(id);
    if (found == threads.end())
        return 3;
    auto thread = found->second;
    if (thread->joining || thread->detached)
        return 22;
    thread->joining = true;
    while (!thread->completed && !thread_cancel_pending())
        thread_changed.wait(lock);
    if (thread_cancel_pending()) {
        thread->joining = false;
        return -1; // Internal cancellation marker; guest wrapper must not return it.
    }
    if (thread->join_native) {
        lock.unlock();
        const int error = pthread_join(thread->native, nullptr);
        lock.lock();
        if (error) {
            thread->joining = false;
            return darwin_errno(error);
        }
    }
    if (result)
        *result = thread->result;
    threads.erase(id);
    return 0;
}
int host_detach(mine_pthread *id) {
    std::lock_guard lock(registry_mutex);
    auto found = threads.find(id);
    if (found == threads.end())
        return 3;
    auto &thread = *found->second;
    if (thread.detached || thread.joining)
        return 22;
    if (thread.join_native) {
        const int error = pthread_detach(thread.native);
        if (error) return darwin_errno(error);
        thread.join_native = false;
    }
    thread.detached = true;
    if (thread.completed)
        threads.erase(found);
    return 0;
}
[[noreturn]] void host_thread_exit(void *result) {
    run_cleanup();
    mine_leave_thread(result);
}
mine_pthread *host_self() {
    return &current_thread->guest;
}
mine_pthread *host_main_thread() {
    return &main_thread->guest;
}
int host_thread_is_threaded() {
    std::lock_guard lock(registry_mutex);
    return ever_threaded;
}
int host_thread_getname(mine_pthread *id, char *buffer, size_t capacity) {
    std::lock_guard lock(registry_mutex);
    auto found = threads.find(id);
    if (found == threads.end())
        return 3;
    if (capacity) {
        size_t size = std::min(capacity - 1, std::strlen(found->second->name.data()));
        std::memcpy(buffer, found->second->name.data(), size);
        buffer[size] = 0;
    }
    return 0;
}
int host_thread_setname(const char *name) {
    size_t length = name ? std::strlen(name) : 0;
    if (length > 63) {
        guest_errno = 63; // XNU PROC_SELFSET_THREADNAME: ENAMETOOLONG.
        return -1;
    }
    // PR_SET_NAME truncates Linux's visible comm to 15 bytes. Keep the complete
    // Darwin name in the guest thread record and never read it back from Linux.
    if (prctl(PR_SET_NAME, name ? name : "")) {
        guest_errno = darwin_errno(errno);
        return -1;
    }
    std::lock_guard lock(registry_mutex);
    current_thread->name.fill(0);
    if (length)
        std::memcpy(current_thread->name.data(), name, length);
    return 0;
}
int host_thread_id(mine_pthread *id, uint64_t *value) {
    if (!value)
        return 22;
    std::lock_guard lock(registry_mutex);
    auto found = threads.find(id ? id : &current_thread->guest);
    if (found == threads.end())
        return 3;
    *value = found->second->id;
    return 0;
}
uint32_t host_thread_port(mine_pthread *id) {
    std::lock_guard lock(registry_mutex);
    auto found = threads.find(id);
    return found == threads.end() || found->second->completed ? 0 : found->second->port;
}
mine_pthread *host_thread_from_port(mach_port_t port) {
    std::lock_guard lock(registry_mutex);
    auto found = ports.find(port);
    return found == ports.end() || found->second->completed ? nullptr : &found->second->guest;
}
int host_thread_time_constraint_parallelism(unsigned long flags) {
    constexpr unsigned long physical = 1;
    if (flags & ~physical) { guest_errno = EINVAL;return -1; }
    try {
        std::vector<unsigned long> affinity(16);
        long bytes;
        for (;;) {
            bytes=native_sys(SYS_sched_getaffinity,0,affinity.size()*sizeof(unsigned long),
                             reinterpret_cast<long>(affinity.data()));
            if (bytes>=0) break;
            if (errno!=EINVAL || affinity.size()>=16384) {
                guest_errno=darwin_errno(errno);return -1;
            }
            affinity.resize(affinity.size()*2);
        }
        const auto count=(size_t)bytes/sizeof(unsigned long);
        constexpr unsigned bits=sizeof(unsigned long)*8;
        int logical=0,unknown=0;
        std::set<std::pair<int,int>> cores;
        for (size_t i=0;i<count;++i) {
            unsigned long available=affinity[i];
            logical+=__builtin_popcountl(available);
            if (!(flags&physical)) continue;
            while (available) {
                unsigned bit=__builtin_ctzl(available);
                available&=available-1;
                const auto topology="/sys/devices/system/cpu/cpu"+std::to_string(i*bits+bit)+"/topology/";
                int package,core;
                if (std::ifstream(topology+"physical_package_id")>>package &&
                    std::ifstream(topology+"core_id")>>core && package>=0 && core>=0)
                    cores.emplace(package,core);
                else ++unknown;
            }
        }
        return flags&physical ? (int)cores.size()+unknown : logical;
    } catch (const std::bad_alloc &) {
        guest_errno=ENOMEM;return -1;
    }
}
mach_port_t host_mach_thread_self() {
    std::lock_guard lock(registry_mutex);
    if (current_thread->completed || current_thread->port_refs == UINT32_MAX)
        return MACH_PORT_NULL;
    try {
        ports.emplace(current_thread->port, current_thread);
    } catch (const std::bad_alloc &) {
        return MACH_PORT_NULL;
    }
    ++current_thread->port_refs;
    return current_thread->port;
}
mach_port_t host_mach_host_self() {
    std::lock_guard lock(registry_mutex);
    if (host_refs == UINT32_MAX) return MACH_PORT_NULL;
    ++host_refs;
    return host_endpoint;
}
kern_return_t host_task_get_special_port(task_t task, int which, mach_port_t *port) {
    if (task != current_task_port)
        return KERN_INVALID_TASK;
    if (!port)
        return KERN_INVALID_ARGUMENT;
    if (which != TASK_BOOTSTRAP_PORT)
        return KERN_NOT_SUPPORTED;
    std::lock_guard lock(registry_mutex);
    if (bootstrap_refs == UINT32_MAX)
        return KERN_UREFS_OVERFLOW;
    ++bootstrap_refs;
    *port = bootstrap_endpoint;
    return KERN_SUCCESS;
}

kern_return_t host_mach_port_deallocate(task_t task, mach_port_t port) {
    if (task != current_task_port)
        return KERN_INVALID_TASK;
    if (!MACH_PORT_VALID(port))
        return KERN_SUCCESS;
    if (ipc_name(port)) return ipc_drop_send(port);
    std::lock_guard lock(registry_mutex);
    // mach_task_self_ owns the original borrowed reference. Additional
    // references acquired with mach_port_mod_refs can be released normally.
    if (port == current_task_port) {
        if (!taskExtraRefs) return KERN_NOT_SUPPORTED;
        --taskExtraRefs;
        return KERN_SUCCESS;
    }
    if (auto *refs = special_refs(port)) {
        if (!*refs) return KERN_INVALID_NAME;
        if (!--*refs) ipc_external_send_event(port, SendRightEvent::deleted);
        return KERN_SUCCESS;
    }
    auto found = ports.find(port);
    if (found == ports.end() || !found->second->port_refs)
        return KERN_INVALID_NAME;
    auto &thread = *found->second;
    if (--thread.port_refs == 0) {
        ipc_external_send_event(port, SendRightEvent::deleted);
        // A caller can consume the borrowed pthread port too. Do not subtract
        // that reference again on exit or retain a name with no rights.
        thread.cached_port_ref = false;
        if (thread.completed)
            ports.erase(found);
    }
    return KERN_SUCCESS;
}
kern_return_t host_mach_port_type(task_t task, mach_port_t port, mach_port_type_t *type) {
    if (task != current_task_port)
        return KERN_INVALID_TASK;
    if (!type)
        return KERN_INVALID_ARGUMENT;
    if (ipc_name(port)) return ipc_type(port, type);
    if (port == MACH_PORT_DEAD) {
        *type = MACH_PORT_TYPE_DEAD_NAME;
        return KERN_SUCCESS;
    }
    std::lock_guard lock(registry_mutex);
    auto found = ports.find(port);
    if (auto *special = special_refs(port); special && *special) {
        *type = MACH_PORT_TYPE_SEND;
        return KERN_SUCCESS;
    }
    if (port != current_task_port && (found == ports.end() || !found->second->port_refs))
        return KERN_INVALID_NAME;
    *type = port == current_task_port || !found->second->completed ? MACH_PORT_TYPE_SEND
                                                                   : MACH_PORT_TYPE_DEAD_NAME;
    return KERN_SUCCESS;
}
kern_return_t host_mach_port_get_refs(task_t task, mach_port_t port, mach_port_right_t right,
                                      mach_port_urefs_t *refs) {
    if (task != current_task_port)
        return KERN_INVALID_TASK;
    if (!refs)
        return KERN_INVALID_ARGUMENT;
    if (right >= MACH_PORT_RIGHT_NUMBER)
        return KERN_INVALID_VALUE;
    if (ipc_name(port)) return ipc_refs(port, right, refs);
    if (!MACH_PORT_VALID(port)) {
        if (right != MACH_PORT_RIGHT_SEND && right != MACH_PORT_RIGHT_SEND_ONCE)
            return KERN_INVALID_NAME;
        *refs = 1;
        return KERN_SUCCESS;
    }
    std::lock_guard lock(registry_mutex);
    auto found = ports.find(port);
    if (auto *special = special_refs(port); special && *special) {
        *refs = right == MACH_PORT_RIGHT_SEND ? *special : 0;
        return KERN_SUCCESS;
    }
    if (port == current_task_port) {
        *refs = right == MACH_PORT_RIGHT_SEND ? 1 + taskExtraRefs : 0;
        return KERN_SUCCESS;
    }
    if (found == ports.end() || !found->second->port_refs)
        return KERN_INVALID_NAME;
    auto &thread = *found->second;
    unsigned actual = thread.completed ? MACH_PORT_RIGHT_DEAD_NAME : MACH_PORT_RIGHT_SEND;
    *refs = right == actual ? thread.port_refs : 0;
    return KERN_SUCCESS;
}
kern_return_t host_mach_port_object_type(task_t task, mach_port_t port, ipc_info_object_type_t *type) {
    if (task != current_task_port) return KERN_INVALID_TASK;
    if (!type) return KERN_INVALID_ARGUMENT;
    if (ipc_name(port)) return ipc_port_object_type(port, type);
    std::lock_guard lock(registry_mutex);
    if (port == current_task_port) *type = IPC_OTYPE_TASK_CONTROL;
    else if (auto *refs = special_refs(port); refs && *refs)
        *type = port == host_endpoint ? IPC_OTYPE_HOST : IPC_OTYPE_UNKNOWN;
    else if (auto iter = ports.find(port); iter != ports.end() && iter->second->port_refs) {
        if (iter->second->completed) return KERN_INVALID_RIGHT;
        *type = IPC_OTYPE_THREAD_CONTROL;
    } else return KERN_INVALID_NAME;
    return KERN_SUCCESS;
}
kern_return_t host_task_threads(task_t task, thread_act_array_t *list,
                                mach_msg_type_number_t *count) {
    if (task != current_task_port)
        return KERN_INVALID_TASK;
    if (!list || !count)
        return KERN_INVALID_ARGUMENT;
    std::lock_guard lock(registry_mutex);
    unsigned number = 0;
    for (const auto &[port, thread] : ports) {
        (void)port;
        if (!thread->completed && thread->ready) {
            if (thread->port_refs == UINT32_MAX)
                return KERN_UREFS_OVERFLOW;
            ++number;
        }
    }
    vm_address_t address = 0;
    auto result =
        allocate_guest_vm(task, &address, number * sizeof(mach_port_t), VM_FLAGS_ANYWHERE);
    if (result)
        return result;
    auto *output = reinterpret_cast<mach_port_t *>(address);
    unsigned index = 0;
    for (const auto &[port, thread] : ports) {
        if (!thread->completed && thread->ready) {
            output[index++] = port;
            ++thread->port_refs;
        }
    }
    *list = output;
    *count = number;
    return KERN_SUCCESS;
}
kern_return_t host_thread_info(thread_act_t port, thread_flavor_t flavor, thread_info_t info,
                               mach_msg_type_number_t *count) {
    const auto words = native_thread_info_words(flavor);
    if (!words || !info || !count || *count < words) return KERN_INVALID_ARGUMENT;

    std::unique_lock lock(registry_mutex);
    auto found = ports.find(port);
    if (found == ports.end() || !found->second->port_refs) return MACH_SEND_INVALID_DEST;
    const auto target = found->second;
    if (target->completed) return KERN_TERMINATED;
    const auto tid = target->id;
    NativeThreadStats stats{};
    if (flavor == THREAD_BASIC_INFO) {
        lock.unlock();
        const auto result = sample_native_thread(tid, stats);
        lock.lock();
        // A completed native thread may already have had its TID recycled.
        if (target->completed || target->id != tid) return KERN_TERMINATED;
        if (!target->port_refs) return MACH_SEND_INVALID_DEST;
        if (result) return result;
    }
    write_native_thread_info(flavor, tid, reinterpret_cast<uintptr_t>(target->slots()),
                             stats, target->usage, info);
    *count = words;
    return KERN_SUCCESS;
}
kern_return_t host_thread_get_state(thread_t port, thread_state_flavor_t flavor,
                                    thread_state_t state, mach_msg_type_number_t *count) {
    if (!state || !count || flavor != x86_THREAD_STATE64 || *count < x86_THREAD_STATE64_COUNT)
        return KERN_INVALID_ARGUMENT;
    // Serialize requests, including callers sampling one another. The signal
    // handler never takes this lock, even when the target is waiting for it.
    std::lock_guard sample_lock(sampling_mutex);
    std::shared_ptr<Thread> thread;
    {
        std::lock_guard lock(registry_mutex);
        auto found = ports.find(port);
        if (found == ports.end() || !found->second->port_refs || found->second->completed)
            return MACH_SEND_INVALID_DEST;
        thread = found->second;
        thread->sample_state.store(sample_requested, std::memory_order_release);
        // Completion takes registry_mutex. Therefore this TID cannot have exited
        // and been reused between the liveness check and tgkill.
        if (syscall(SYS_tgkill, getpid(), thread->id, sampling_signal)) {
            thread->sample_state.store(sample_idle, std::memory_order_relaxed);
            return errno == ESRCH ? MACH_SEND_INVALID_DEST : KERN_FAILURE;
        }
    }
    auto deadline = std::chrono::steady_clock::now() + std::chrono::seconds(2);
    for (;;) {
        int status = thread->sample_state.load(std::memory_order_acquire);
        if (status == sample_ready) {
            std::memcpy(state, &thread->sampled, sizeof(thread->sampled));
            *count = x86_THREAD_STATE64_COUNT;
            thread->sample_state.store(sample_idle, std::memory_order_relaxed);
            return KERN_SUCCESS;
        }
        if (status == sample_terminated) {
            thread->sample_state.store(sample_idle, std::memory_order_relaxed);
            return MACH_SEND_INVALID_DEST;
        }
        if (status == sample_requested && std::chrono::steady_clock::now() >= deadline) {
            if (thread->sample_state.compare_exchange_strong(status, sample_idle,
                                                             std::memory_order_acquire))
                return KERN_ABORTED;
            continue; // A handler that began writing must finish before reuse.
        }
        timespec interval{0, 100000000};
        native_sys(SYS_futex, reinterpret_cast<long>(&thread->sample_state), FUTEX_WAIT_PRIVATE, status,
            reinterpret_cast<long>(&interval), 0, 0);
    }
}
int host_is_exiting() {
    return current_thread->exiting;
}
int host_stack_info(mine_pthread *id, void **top, size_t *size) {
    std::lock_guard lock(registry_mutex);
    auto found = threads.find(id);
    if (found == threads.end() || found->second->completed)
        return 3;
    pthread_attr_t attr;
    int error = pthread_getattr_np(found->second->native, &attr);
    if (error)
        return darwin_errno(error);
    void *base = nullptr;
    error = pthread_attr_getstack(&attr, &base, size);
    pthread_attr_destroy(&attr);
    if (!error)
        *top = static_cast<char *>(base) + *size; // Darwin returns the upper end.
    return darwin_errno(error);
}
int host_key_create(unsigned long *key, void (*destructor)(void *)) {
    if (!key)
        return 22;
    std::lock_guard lock(keys_mutex);
    for (size_t index = dynamic_first; index < tsd_count; ++index) {
        if (!keys[index].allocated) {
            keys[index] = {true, destructor};
            *key = index;
            return 0;
        }
    }
    return 35;
}
int host_key_delete(unsigned long key) {
    if (key < dynamic_first || key >= tsd_count)
        return 22;
    std::lock_guard lock(keys_mutex);
    if (!keys[key].allocated)
        return 22;
    keys[key] = {};
    std::lock_guard threads_lock(registry_mutex);
    for (const auto &[id, thread] : threads) {
        (void)id;
        set_slot(*thread, key, nullptr);
    }
    return 0;
}
int host_key_init(int key, void (*destructor)(void *)) {
    if (key < int(static_first) || key >= int(dynamic_first))
        return 22;
    std::lock_guard lock(keys_mutex);
    if (!keys[key].allocated)
        keys[key] = {true, destructor};
    return 0;
}
int host_set_specific(unsigned long key, const void *value) {
    if (key < static_first || key >= tsd_count)
        return 22;
    std::lock_guard lock(keys_mutex);
    if (key >= dynamic_first && !keys[key].allocated)
        return 22;
    keys[key].allocated = true;
    set_slot(*current_thread, key, value);
    return 0;
}
void *host_get_specific(unsigned long key) {
    if (key >= tsd_count)
        return nullptr;
    return get_slot(*current_thread, key);
}
int host_cancel(mine_pthread *id) {
    bool cancel_self = false;
    int error = 0;
    {
        std::lock_guard lock(registry_mutex);
        auto found = threads.find(id);
        if (found == threads.end())
            return 3;
        auto &thread = *found->second;
        if (thread.completed || thread.exiting)
            return 0;
        unsigned flags = thread.cancel_flags.load(std::memory_order_acquire);
        if ((flags & (cancel_enabled | cancel_async)) == (cancel_enabled | cancel_async)) {
            cancel_self = &thread == current_thread.get();
            if (!cancel_self && (error = arm_cancel_timer(thread)))
                return error;
        }
        thread.cancel_flags.fetch_or(cancel_requested, std::memory_order_release);
        if (thread.cancel_waiting &&
            syscall(SYS_tgkill, ::getpid(), thread.id, sampling_signal) < 0)
            error = darwin_errno(errno);
        thread_changed.notify_all();
    }
    if (cancel_self)
        deliver_async_cancel();
    return error;
}
void set_cancel_flag(unsigned flag, bool on, int on_value, int off_value, int *old) {
    unsigned flags;
    {
        std::lock_guard lock(registry_mutex);
        auto &thread = *current_thread;
        flags = thread.cancel_flags.load(std::memory_order_relaxed);
        if (old)
            *old = (flags & flag) ? on_value : off_value;
        flags = on ? (flags | flag) : (flags & ~flag);
        thread.cancel_flags.store(flags, std::memory_order_release);
        if (flags != async_pending)
            clear_cancel_timer(thread);
    }
    if (flags == async_pending)
        deliver_async_cancel();
}
int host_cancel_state(int enabled, int *old) {
    if (enabled != 0 && enabled != 1)
        return 22;
    set_cancel_flag(cancel_enabled, enabled != 0, 1, 0, old);
    return 0;
}
int host_cancel_type(int type, int *old) {
    if (type != darwin_async && type != darwin_deferred)
        return 22;
    if (type == darwin_async) {
        int error = prepare_async_cancel();
        if (error)
            return error;
    }
    set_cancel_flag(cancel_async, type == darwin_async, darwin_async, darwin_deferred, old);
    return 0;
}
int host_cancel_pending() {
    return thread_cancel_pending();
}
int host_thread_kill(mine_pthread *thread, int signal) {
    int native = native_signal_number(signal);
    if (native < 0) return signal == 7 ? 45 : 22;
    if (!thread) return 3;
    if (native == 0) {
        // Darwin pthread_kill(t, 0) safely probes exited/detached handles and
        // returns ESRCH instead of dereferencing reclaimed Thread storage.
        pid_t tid = 0;
        {
            std::lock_guard lock(registry_mutex);
            auto it = threads.find(thread);
            if (it == threads.end() || it->second->completed ||
                (it->second->signal_users.load(std::memory_order_acquire) & signal_exiting))
                return 3;
            tid = static_cast<pid_t>(it->second->id);
        }
        return syscall(SYS_tgkill, getpid(), tid, 0) < 0 ? darwin_errno(errno) : 0;
    }
    // POSIX requires a live pthread handle; joined/detached expired handles
    // are invalid. A valid handle pins this record through its guest lifetime.
    // No registry lock or allocation is permitted in a signal handler.
    auto &target = *reinterpret_cast<Thread *>(thread);
    unsigned users = target.signal_users.load(std::memory_order_acquire);
    do {
        if (users & signal_exiting) return 3;
    } while (!target.signal_users.compare_exchange_weak(users, users + 1,
        std::memory_order_acquire, std::memory_order_relaxed));
    int result = syscall(SYS_tgkill, getpid(), target.id, native) < 0 ? darwin_errno(errno) : 0;
    target.signal_users.fetch_sub(1, std::memory_order_release);
    return result;
}
// These existing waits used raw syscall(), so they are not libc cancellation points.
// Keep the old path byte-for-behavior when the explicit process opt-in is off.
static long lock_futex(uint32_t *state,int operation,uint32_t value){
    return native_sys(SYS_futex,reinterpret_cast<long>(state),operation,value,0,0,0);
}
int host_once_wait(unsigned *state) {
    if (lock_futex(state, FUTEX_WAIT_PRIVATE, 1) == 0 ||
        errno == EAGAIN || errno == EINTR)
        return 0;
    return darwin_errno(errno);
}
void host_once_wake(unsigned *state) {
    lock_futex(state, FUTEX_WAKE_PRIVATE, 0x7fffffff);
}
int host_lock_wait(uint32_t *state, uint32_t expected) {
    if (lock_futex(state, FUTEX_WAIT_PRIVATE, expected) == 0 ||
        errno == EAGAIN || errno == EINTR)
        return 0;
    return darwin_errno(errno);
}
int host_lock_wake(uint32_t *state) {
    return lock_futex(state, FUTEX_WAKE_PRIVATE, 1) < 0
               ? darwin_errno(errno)
               : 0;
}
struct MainCall {
    int (*function)(int, char **, char **, char **);
    int argc;
    char **argv, **envp, **apple;
};
void *call_main(void *argument) {
    auto *call = static_cast<MainCall *>(argument);
    return reinterpret_cast<void *>(
        intptr_t(call->function(call->argc, call->argv, call->envp, call->apple)));
}
} // namespace
namespace {
int initialize_native_schedule(uint64_t tid, NativeThreadScheduleState &state) {
    if (!tid || tid > INT_MAX)
        return 3;
    if (state.initialized)
        return 0;
    KernelSchedule native{};
    if (native_sys(SYS_sched_getattr, tid, reinterpret_cast<long>(&native), sizeof(native), 0, 0, 0) < 0)
        return darwin_errno(errno);
    state.baseline_nice = native.nice;
    state.initialized = true;
    return 0;
}
struct PreserveSchedulingErrno {
    int saved = errno;
    ~PreserveSchedulingErrno() { errno = saved; }
};
} // namespace
int guest_native_thread_get_schedule(uint64_t tid, NativeThreadScheduleState *state,
                                     mine_thread_schedule *out) {
    if (!state || !out)
        return 22;
    PreserveSchedulingErrno saved;
    if (const int error = initialize_native_schedule(tid, *state))
        return error;
    const ThreadScheduling internal{state->guest, state->applied_policy,
                                    state->applied_priority, state->legacy_priority, state->mach};
    return read_schedule(pid_t(tid), internal, out, state->baseline_nice);
}
int guest_native_thread_set_schedule(uint64_t tid, NativeThreadScheduleState *state,
                                     const mine_thread_schedule *value) {
    if (!state || !value)
        return 22;
    PreserveSchedulingErrno saved;
    if (const int error = initialize_native_schedule(tid, *state))
        return error;
    ThreadScheduling internal{state->guest, state->applied_policy,
                              state->applied_priority, state->legacy_priority, state->mach};
    const int error = apply_schedule(pid_t(tid), internal, *value, nullptr, false, state->baseline_nice);
    if (!error) {
        state->guest = internal.guest;
        state->applied_policy = internal.applied_policy;
        state->applied_priority = internal.applied_priority;
        state->legacy_priority = internal.legacy_priority;
    }
    return error;
}
int guest_native_thread_apply_qos(uint64_t tid, NativeThreadScheduleState *state,
                                  uint32_t qos, int relative) {
    const ThreadQoS requested{qos_class_t(qos), relative};
    if (!state || (!(qos == QOS_CLASS_UNSPECIFIED && relative == 0) && !valid_qos(requested)))
        return 22;
    PreserveSchedulingErrno saved;
    if (const int error = initialize_native_schedule(tid, *state))
        return error;
    KernelQoSSchedule native;
    native.base.flags = SCHED_FLAG_KEEP_ALL;
    fill_effective_qos_clamps(native, requested, state->legacy_priority);
    apply_mach_qos_clamps(native, state->mach);
    return apply_kernel_schedule(pid_t(tid), native);
}
kern_return_t guest_native_thread_set_policy(uint64_t tid, NativeThreadScheduleState &state,
                                            thread_policy_flavor_t flavor, const integer_t *words,
                                            mach_msg_type_number_t count, uint32_t qos, int relative) {
    if (!tid || tid > INT_MAX) return KERN_TERMINATED;
    PreserveSchedulingErrno saved;
    return set_mach_thread_policy(pid_t(tid), state.mach, flavor, words, count,
                                  {qos_class_t(qos), relative}, state.legacy_priority);
}
kern_return_t guest_native_thread_get_policy(uint64_t tid, const NativeThreadScheduleState &state,
                                            thread_policy_flavor_t flavor, integer_t *words,
                                            mach_msg_type_number_t *count, boolean_t *get_default) {
    if (!tid || tid > INT_MAX) return KERN_TERMINATED;
    PreserveSchedulingErrno saved;
    return get_mach_thread_policy(pid_t(tid), state.mach, flavor, words, count, get_default);
}
void initialize_main_thread() {
    baseline_nice = getpriority(PRIO_PROCESS, 0);
    initialize_sampling();
    main_thread = std::make_shared<Thread>();
    main_thread->native = pthread_self();
    attach_thread(main_thread);
    threads.emplace(&main_thread->guest, main_thread);
    running_threads = 1;
}
void threads_fork_prepare() {
    sampling_mutex.lock();
    keys_mutex.lock();
    registry_mutex.lock();
}
void threads_fork_parent() {
    registry_mutex.unlock();
    keys_mutex.unlock();
    sampling_mutex.unlock();
}
void threads_fork_child() {
    auto &thread = *current_thread;
    qos_fork_generation.fetch_add(1, std::memory_order_relaxed);
    if (process_disk_priority >= 0)
        (void)native_sys(SYS_ioprio_set, 1, 0, process_disk_priority);
    thread.id = ::gettid();
    thread.usage = {};
    if (thread.qos_overrides) {
        thread.qos_overrides = nullptr;
        (void)apply_qos(thread, thread.requested_qos);
    }
    std::memcpy(reinterpret_cast<char *>(&thread.guest) + tsd_offset - 8, &thread.id, 8);
    thread.native = pthread_self();
    set_slot(thread, mine_pthread_mig_reply_slot, nullptr);
    thread.detached = thread.joining = thread.completed = thread.exiting = false;
    thread.cancel_timer_live = thread.cancel_waiting = false;
    thread.cancel_flags.fetch_and(~cancel_requested, std::memory_order_relaxed);
    thread.signal_users.store(0, std::memory_order_relaxed);
    thread.sample_state.store(sample_idle, std::memory_order_relaxed);
    std::erase_if(threads, [&](auto &entry) { return entry.first != &thread.guest; });
    std::erase_if(ports, [&](auto &entry) { return entry.first != thread.port; });
    main_thread = current_thread;
    running_threads = 1;
    ever_threaded = false;
    new (&thread_changed) std::condition_variable;
    new (&registry_mutex) std::mutex;
    new (&keys_mutex) std::mutex;
    new (&sampling_mutex) std::mutex;
}
bool threads_fork_child_is_single() {
    std::lock_guard lock(registry_mutex);
    return !ever_threaded;
}
int set_process_disk_priority(int priority) {
    std::lock_guard lock(registry_mutex);
    const pid_t process = getpid();
    // Linux I/O priorities are per TID. A process policy updates all admitted
    // threads and is applied to workers registered after this change.
    constexpr int by_tid = 1;
    if (native_sys(SYS_ioprio_set, by_tid, process, priority)) return errno;
    process_disk_priority = priority;
    for (const auto &[id, thread] : threads) {
        (void)id;
        if (!thread->ready || thread->completed) continue;
        if (thread->id != unsigned(process) &&
            native_sys(SYS_ioprio_set, by_tid, thread->id, priority)) {
            if (errno != ESRCH) return errno;
            continue;
        }
    }
    return 0;
}
int get_process_disk_priority(int *priority) {
    std::lock_guard lock(registry_mutex);
    if (process_disk_priority >= 0) {
        *priority = process_disk_priority;
        return 0;
    }
    long value = native_sys(SYS_ioprio_get, 1, getpid());
    if (value < 0) return errno;
    *priority = int(value);
    return 0;
}
int invoke_guest_main(int (*entry)(int, char **, char **, char **), int argc, char **argv,
                      char **envp, char **apple) {
    MainCall call{entry, argc, argv, envp, apple};
    void *result = nullptr;
    if (!mine_invoke_thread(call_main, &call, &result))
        return int(reinterpret_cast<intptr_t>(result));
    retire_guest_main_thread(result);
    return 0;
}
void retire_guest_main_thread(void *result) {
    complete_thread(result);
    // pthread_exit in main preserves worker execution and the mapped guest.
    // The last guest thread's exit terminates the process with status zero.
    std::unique_lock lock(registry_mutex);
    thread_changed.wait(lock, [] { return running_threads == 0; });
}
int prepare_thread_cancel_interrupt() {
    return prepare_async_cancel();
}
int start_thread_cancel_interrupt(pid_t tid, timer_t &timer) {
    struct sigevent event{};
    event.sigev_notify = SIGEV_THREAD_ID;
    event.sigev_signo = cancel_signal;
    event._sigev_un._tid = tid;
    if (timer_create(CLOCK_MONOTONIC, &event, &timer))
        return darwin_errno(errno);
    struct itimerspec spec{};
    spec.it_value.tv_nsec = 1;
    spec.it_interval.tv_nsec = 2000000;
    if (timer_settime(timer, 0, &spec, nullptr)) {
        int error = darwin_errno(errno);
        timer_delete(timer);
        return error;
    }
    return 0;
}
bool thread_cancel_pending() {
    if (!current_thread || current_thread->exiting)
        return false;
    constexpr unsigned pending = cancel_enabled | cancel_requested;
    return (current_thread->cancel_flags.load(std::memory_order_acquire) & pending) == pending;
}
void *guest_thread_identity() {
    return current_thread ? &current_thread->guest : nullptr;
}
int thread_poll_wait_begin(sigset_t *saved, sigset_t *wait) {
    if(!current_thread)return 0;
    sigset_t blocked;
    sigemptyset(&blocked);
    sigaddset(&blocked, sampling_signal);
    int error = pthread_sigmask(SIG_BLOCK, &blocked, saved);
    if(error)return -error;
    *wait = *saved;
    sigdelset(wait, sampling_signal);
    std::lock_guard lock(registry_mutex);
    // host_cancel either observes this publication and signals, or leaves a
    // pending request that the caller checks before the atomic ppoll unblock.
    current_thread->cancel_waiting =
        (current_thread->cancel_flags.load(std::memory_order_acquire) & cancel_enabled) &&
        !current_thread->exiting;
    return 1;
}
void thread_poll_wait_end(const sigset_t *saved) {
    {
        std::lock_guard lock(registry_mutex);
        current_thread->cancel_waiting = false;
    }
    pthread_sigmask(SIG_SETMASK, saved, nullptr);
}
int thread_wait_io_cancelable(int fd, short events) {
    if (thread_cancel_pending())
        return EINTR;
    if (!current_thread || fd < 0)
        return 0;
    const int flags = ::fcntl(fd, F_GETFL);
    if (flags < 0 || (flags & O_NONBLOCK))
        return 0;
    pollfd pfd{fd, events, 0};
    // Fast-path: regular files or already-ready pipes/sockets avoid sigmask/lock overhead.
    if (::poll(&pfd, 1, 0) != 0)
        return 0;
    sigset_t saved{}, wait{};
    const int guarded = thread_poll_wait_begin(&saved, &wait);
    if (guarded < 0)
        return -guarded;
    if (!guarded)
        return 0;
    struct Guard {
        const sigset_t *saved;
        ~Guard() { thread_poll_wait_end(saved); }
    } guard{&saved};
    for (;;) {
        if (thread_cancel_pending())
            return EINTR;
        const auto epoch = thread_sampling_epoch();
        pfd.revents = 0;
        const int ready = ::ppoll(&pfd, 1, nullptr, &wait);
        if (thread_cancel_pending())
            return EINTR;
        if (ready >= 0)
            return 0;
        if (errno == EINTR && epoch != thread_sampling_epoch())
            continue;
        return errno;
    }
}
uint64_t thread_sampling_epoch() {
    return sampling_epoch.load(std::memory_order_relaxed);
}
int thread_open_send_watch(mach_port_t name) {
    std::lock_guard lock(registry_mutex);
    if (name == MACH_PORT_DEAD) return ipc_attach_external_send_watch(name, true);
    auto *special = special_refs(name);
    if (name == current_task_port || (special && *special))
        return ipc_attach_external_send_watch(name, false);
    auto it = ports.find(name);
    if (it == ports.end() || !it->second->port_refs) { guest_errno = 2; return -1; }
    return ipc_attach_external_send_watch(name, it->second->completed);
}
kern_return_t thread_modify_send_refs(mach_port_t name, mach_port_right_t right, int32_t delta) {
    if (!MACH_PORT_VALID(name))
        return right == MACH_PORT_RIGHT_SEND || right == MACH_PORT_RIGHT_SEND_ONCE
             ? KERN_SUCCESS : KERN_INVALID_RIGHT;
    std::lock_guard lock(registry_mutex);
    auto it = ports.find(name);
    if (name == current_task_port) {
        if (right != MACH_PORT_RIGHT_SEND) return KERN_INVALID_RIGHT;
        int64_t total = static_cast<int64_t>(taskExtraRefs) + delta;
        if (total < 0) return KERN_NOT_SUPPORTED;
        if (total >= UINT32_MAX) return KERN_UREFS_OVERFLOW;
        taskExtraRefs = static_cast<uint32_t>(total);
        return KERN_SUCCESS;
    }
    auto *special = special_refs(name);
    const bool fixed = special && *special;
    if (!fixed && (it == ports.end() || !it->second->port_refs)) return KERN_INVALID_NAME;
    unsigned actual = !fixed && it->second->completed ? MACH_PORT_RIGHT_DEAD_NAME : MACH_PORT_RIGHT_SEND;
    if (right != actual) return KERN_INVALID_RIGHT;
    auto &refs = fixed ? *special : it->second->port_refs;
    int64_t total = static_cast<int64_t>(refs) + delta;
    if (total < 0) return KERN_INVALID_VALUE;
    if (total > UINT32_MAX) return KERN_UREFS_OVERFLOW;
    refs = static_cast<uint32_t>(total);
    if (!refs) {
        ipc_external_send_event(name, SendRightEvent::deleted);
        if (!fixed) {
            it->second->cached_port_ref = false;
            if (it->second->completed) ports.erase(it);
        }
    }
    return KERN_SUCCESS;
}
bool is_task_special_port(uint32_t name) {
    return name == bootstrap_endpoint || name == host_endpoint || name == current_task_port;
}
bool guest_host_port_valid(uint32_t name) {
    std::lock_guard lock(registry_mutex);
    return name == host_endpoint && host_refs != 0;
}
uintptr_t thread_symbol(const std::string &name) {
#define THREAD_BRIDGE(symbol, function)                                                            \
    if (name == "_mine_host_" symbol)                                                              \
    return reinterpret_cast<uintptr_t>(&function)
    THREAD_BRIDGE("thread_create", host_create);
    THREAD_BRIDGE("thread_create_scheduled", host_create_scheduled);
    THREAD_BRIDGE("thread_create_qos", host_create_qos);
    THREAD_BRIDGE("thread_create_on_stack", host_create_on_stack);
    THREAD_BRIDGE("thread_get_schedule", host_thread_get_schedule);
    THREAD_BRIDGE("thread_set_schedule", host_thread_set_schedule);
    THREAD_BRIDGE("thread_get_qos", host_thread_get_qos);
    THREAD_BRIDGE("thread_set_self_qos", host_thread_set_self_qos);
    THREAD_BRIDGE("thread_set_qos", host_thread_set_qos);
    THREAD_BRIDGE("thread_start_qos_override", host_thread_start_qos_override);
    THREAD_BRIDGE("thread_end_qos_override", host_thread_end_qos_override);
    THREAD_BRIDGE("thread_policy", host_thread_policy);
    THREAD_BRIDGE("thread_policy_set", host_thread_policy_set);
    THREAD_BRIDGE("thread_policy_get", host_thread_policy_get);
    THREAD_BRIDGE("thread_join", host_join);
    THREAD_BRIDGE("thread_detach", host_detach);
    THREAD_BRIDGE("thread_exit", host_thread_exit);
    THREAD_BRIDGE("thread_self", host_self);
    THREAD_BRIDGE("main_thread", host_main_thread);
    THREAD_BRIDGE("thread_id", host_thread_id);
    THREAD_BRIDGE("thread_is_threaded", host_thread_is_threaded);
    THREAD_BRIDGE("thread_getname", host_thread_getname);
    THREAD_BRIDGE("thread_setname", host_thread_setname);
    THREAD_BRIDGE("thread_port", host_thread_port);
    THREAD_BRIDGE("thread_from_port", host_thread_from_port);
    THREAD_BRIDGE("thread_time_constraint_parallelism", host_thread_time_constraint_parallelism);
    THREAD_BRIDGE("mach_thread_self", host_mach_thread_self);
    THREAD_BRIDGE("mach_host_self", host_mach_host_self);
    THREAD_BRIDGE("task_get_special_port", host_task_get_special_port);
    THREAD_BRIDGE("mach_port_deallocate", host_mach_port_deallocate);
    THREAD_BRIDGE("mach_port_get_refs", host_mach_port_get_refs);
    THREAD_BRIDGE("mach_port_object_type", host_mach_port_object_type);
    THREAD_BRIDGE("mach_port_type", host_mach_port_type);
    THREAD_BRIDGE("task_threads", host_task_threads);
    THREAD_BRIDGE("thread_info", host_thread_info);
    THREAD_BRIDGE("thread_get_state", host_thread_get_state);
    THREAD_BRIDGE("stack_info", host_stack_info);
    THREAD_BRIDGE("thread_is_exiting", host_is_exiting);
    THREAD_BRIDGE("key_create", host_key_create);
    THREAD_BRIDGE("key_delete", host_key_delete);
    THREAD_BRIDGE("key_init", host_key_init);
    THREAD_BRIDGE("set_specific", host_set_specific);
    THREAD_BRIDGE("get_specific", host_get_specific);
    THREAD_BRIDGE("thread_cancel", host_cancel);
    THREAD_BRIDGE("thread_kill", host_thread_kill);
    THREAD_BRIDGE("cancel_state", host_cancel_state);
    THREAD_BRIDGE("cancel_type", host_cancel_type);
    THREAD_BRIDGE("cancel_pending", host_cancel_pending);
    THREAD_BRIDGE("once_wait", host_once_wait);
    THREAD_BRIDGE("once_wake", host_once_wake);
    THREAD_BRIDGE("lock_wait", host_lock_wait);
    THREAD_BRIDGE("lock_wake", host_lock_wake);
#undef THREAD_BRIDGE
    return 0;
}
} // namespace mine
