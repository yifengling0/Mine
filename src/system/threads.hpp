// SPDX-License-Identifier: MIT
#pragma once
#include "../../sdk/include/mine/thread_abi.h"
#include "../../sdk/include/mach/thread_info.h"
#include "../../sdk/include/mach/thread_policy.h"
#include <cstdint>
#include <signal.h>
#include <string>

namespace mine {
struct MachThreadScheduling {
    int importance = 0;
    int latency_tier = 0, throughput_tier = 0;
    bool aperiodic_deadline = false;
};

inline unsigned native_thread_policy_words(thread_policy_flavor_t flavor) {
    switch (flavor) {
    case THREAD_EXTENDED_POLICY: return THREAD_EXTENDED_POLICY_COUNT;
    case THREAD_TIME_CONSTRAINT_POLICY: return THREAD_TIME_CONSTRAINT_POLICY_COUNT;
    case THREAD_PRECEDENCE_POLICY: return THREAD_PRECEDENCE_POLICY_COUNT;
    case THREAD_LATENCY_QOS_POLICY: return THREAD_LATENCY_QOS_POLICY_COUNT;
    case THREAD_THROUGHPUT_QOS_POLICY: return THREAD_THROUGHPUT_QOS_POLICY_COUNT;
    default: return 0;
    }
}

inline unsigned native_thread_info_words(thread_flavor_t flavor) {
    switch (flavor) {
    case THREAD_BASIC_INFO: return THREAD_BASIC_INFO_COUNT;
    case THREAD_IDENTIFIER_INFO: return THREAD_IDENTIFIER_INFO_COUNT;
    default: return 0;
    }
}

struct NativeThreadStats {
    uint64_t user_ticks = 0, system_ticks = 0, start_ticks = 0;
    uint64_t sampled_at_ns = 0;
    uint64_t policy = 0;
    char state = 0;
};

struct NativeThreadUsage {
    uint64_t sampled_at_ns = 0, cpu_ticks = 0;
    integer_t rate = 0;
};

kern_return_t sample_native_thread(uint64_t tid, NativeThreadStats &stats);
void write_native_thread_info(thread_flavor_t flavor, uint64_t tid, uint64_t tsd,
                              const NativeThreadStats &stats, NativeThreadUsage &usage, thread_info_t out);

// Host-only state owned by one translated Cpu, not a guest pthread layout.
// Callers validate the guest pthread in the Cpu registry and serialize access.
struct NativeThreadScheduleState {
    mine_thread_schedule guest{1, mine_thread_default_priority, 10};
    int applied_policy = -1, applied_priority = 0, legacy_priority = -1;
    int baseline_nice = 0;
    bool initialized = false;
    uint8_t qos_class = 0;
    int8_t qos_relative = 0;
    MachThreadScheduling mach;
};
int guest_native_thread_get_schedule(uint64_t, NativeThreadScheduleState *, mine_thread_schedule *);
int guest_native_thread_set_schedule(uint64_t, NativeThreadScheduleState *, const mine_thread_schedule *);
int guest_native_thread_apply_qos(uint64_t, NativeThreadScheduleState *, uint32_t, int);
kern_return_t guest_native_thread_set_policy(uint64_t, NativeThreadScheduleState &, thread_policy_flavor_t,
                                            const integer_t *, mach_msg_type_number_t, uint32_t, int);
kern_return_t guest_native_thread_get_policy(uint64_t, const NativeThreadScheduleState &, thread_policy_flavor_t,
                                            integer_t *, mach_msg_type_number_t *, boolean_t *);
void initialize_main_thread();
void threads_fork_prepare();
void threads_fork_parent();
void threads_fork_child();
bool threads_fork_child_is_single();
int set_process_disk_priority(int priority);
int get_process_disk_priority(int *priority);
void retire_guest_main_thread(void *result);
int invoke_guest_main(int (*entry)(int, char **, char **, char **), int argc, char **argv,
                      char **envp, char **apple);
bool thread_cancel_pending();
void *guest_thread_identity();
// These return Darwin error numbers. The timer interrupts only the specified
// Linux thread and is owned by the caller after a successful start.
int prepare_thread_cancel_interrupt();
int start_thread_cancel_interrupt(pid_t tid, timer_t &timer);
bool is_task_special_port(uint32_t port);
bool guest_host_port_valid(uint32_t port);
// Prepare a race-free interruptible poll using the existing private signal.
// Returns 1 when guarded, 0 for a non-guest caller, or a negative native error.
int thread_poll_wait_begin(sigset_t *saved, sigset_t *wait);
void thread_poll_wait_end(const sigset_t *saved);
int thread_wait_io_cancelable(int fd, short events);
uint64_t thread_sampling_epoch();
void clear_thread_tls();
uintptr_t thread_symbol(const std::string &name);
} // namespace mine
