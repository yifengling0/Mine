// SPDX-License-Identifier: MIT
#include "threads.hpp"
#include "../../sdk/include/mach/kern_return.h"
#include <algorithm>
#include <cerrno>
#include <charconv>
#include <climits>
#include <cstdio>
#include <cstring>
#include <fcntl.h>
#include <linux/sched.h>
#include <sched.h>
#include <time.h>
#include <unistd.h>

namespace mine {
namespace {
long thread_stat_ticks() {
    static const long ticks = sysconf(_SC_CLK_TCK);
    return ticks;
}

integer_t native_run_state(char state) {
    switch (state) {
    case 'R': return TH_STATE_RUNNING;
    case 'T': case 't': case 'P': return TH_STATE_STOPPED;
    case 'S': case 'I': return TH_STATE_WAITING;
    case 'D': return TH_STATE_UNINTERRUPTIBLE;
    case 'Z': case 'X': case 'x': return TH_STATE_HALTED;
    default: return 0;
    }
}
} // namespace

kern_return_t sample_native_thread(uint64_t tid, NativeThreadStats &stats) {
    if (!tid || tid > INT_MAX) return KERN_TERMINATED;
    if (thread_stat_ticks() <= 0) return KERN_FAILURE;

    char path[64];
    std::snprintf(path, sizeof(path), "/proc/self/task/%llu/stat", static_cast<unsigned long long>(tid));
    int fd;
    do { fd = open(path, O_RDONLY | O_CLOEXEC); } while (fd < 0 && errno == EINTR);
    if (fd < 0) return errno == ENOENT || errno == ESRCH ? KERN_TERMINATED : KERN_FAILURE;

    char buffer[2048];
    ssize_t length;
    do { length = read(fd, buffer, sizeof(buffer) - 1); } while (length < 0 && errno == EINTR);
    const int read_error = errno;
    close(fd);
    if (length <= 0)
        return length == 0 || read_error == ESRCH ? KERN_TERMINATED : KERN_FAILURE;
    buffer[length] = '\0';

    // Field 2 is a parenthesized comm and may itself contain spaces, ')' or newlines.
    const char *name_end = std::strrchr(buffer, ')');
    if (!name_end || name_end[1] != ' ' || !name_end[2] || name_end[3] != ' ')
        return KERN_FAILURE;
    stats.state = name_end[2];
    const char *field = name_end + 4;
    for (unsigned index = 4; index <= 41; ++index) {
        const char *end = std::strchr(field, ' ');
        if (!end) return KERN_FAILURE;
        uint64_t *value = nullptr;
        switch (index) {
        case 14: value = &stats.user_ticks; break;
        case 15: value = &stats.system_ticks; break;
        case 22: value = &stats.start_ticks; break;
        case 41: value = &stats.policy; break;
        }
        if (value) {
            const auto parsed = std::from_chars(field, end, *value);
            if (parsed.ec != std::errc{} || parsed.ptr != end) return KERN_FAILURE;
        }
        field = end + 1;
    }
    timespec now{};
    if (clock_gettime(CLOCK_BOOTTIME, &now)) return KERN_FAILURE;
    stats.sampled_at_ns = uint64_t(now.tv_sec) * 1'000'000'000 + now.tv_nsec;
    return KERN_SUCCESS;
}

void write_native_thread_info(thread_flavor_t flavor, uint64_t tid, uint64_t tsd,
                              const NativeThreadStats &stats, NativeThreadUsage &usage, thread_info_t out) {
    if (flavor == THREAD_IDENTIFIER_INFO) {
        // cthread_self is the guest's pthread TSD base. Mine's libdispatch
        // stores its queue in compiler TLS, so no reserved TSD queue slot exists.
        const thread_identifier_info_data_t identifier{tid, tsd, 0};
        std::memcpy(out, &identifier, sizeof(identifier));
        return;
    }

    const auto hz = uint64_t(thread_stat_ticks());
    auto time_value = [hz](uint64_t ticks) -> time_value_t {
        const auto seconds = ticks / hz;
        if (seconds > INT_MAX) return {INT_MAX, 999999};
        return {integer_t(seconds), integer_t(ticks % hz * 1'000'000 / hz)};
    };
    const auto ticks = stats.user_ticks + stats.system_ticks;
    const double ns_per_tick = 1'000'000'000.0 / double(hz);
    auto update_rate = [&](uint64_t elapsed_cpu, double elapsed_ns) {
        const auto rate = TH_USAGE_SCALE * double(elapsed_cpu) * ns_per_tick / elapsed_ns;
        usage = {stats.sampled_at_ns, ticks, integer_t(std::clamp(rate, 0.0, double(TH_USAGE_SCALE)))};
    };
    if (!usage.sampled_at_ns) {
        // Take a lifetime average until we have two observations of this thread.
        const auto elapsed = double(stats.sampled_at_ns) - double(stats.start_ticks) * ns_per_tick;
        update_rate(ticks, std::max(ns_per_tick, elapsed));
    } else if (stats.sampled_at_ns > usage.sampled_at_ns && ticks >= usage.cpu_ticks) {
        // Accumulate sub-tick queries to keep the rate stable during rapid polling.
        const auto elapsed = stats.sampled_at_ns - usage.sampled_at_ns;
        if (elapsed >= 100'000'000)
            update_rate(ticks - usage.cpu_ticks, double(elapsed));
    }
    thread_basic_info_data_t basic{};
    basic.user_time = time_value(stats.user_ticks);
    basic.system_time = time_value(stats.system_ticks);
    basic.cpu_usage = usage.rate;
    basic.policy = stats.policy == SCHED_FIFO ? POLICY_FIFO :
                   stats.policy == SCHED_RR || stats.policy == SCHED_DEADLINE ? POLICY_RR : POLICY_TIMESHARE;
    basic.run_state = native_run_state(stats.state);
    std::memcpy(out, &basic, sizeof(basic));
}

} // namespace mine
