/* SPDX-License-Identifier: MIT */
#include <errno.h>
#include <time.h>

#if defined(__arm64__)
#define mine_host_clock mine_host_arm64_clock
#endif
extern int mine_host_clock(int, long *, long *);

static int mine_clock_id_valid(int clock) {
    return clock == CLOCK_REALTIME || clock == CLOCK_MONOTONIC_RAW || clock == CLOCK_MONOTONIC ||
           clock == CLOCK_UPTIME_RAW || clock == CLOCK_PROCESS_CPUTIME_ID ||
           clock == CLOCK_THREAD_CPUTIME_ID;
}
int clock_gettime(int clock, struct timespec *time) {
    if (!time) {
        errno = EFAULT;
        return -1;
    }
    if (!mine_clock_id_valid(clock)) {
        errno = EINVAL;
        return -1;
    }
    int error = mine_host_clock(clock, &time->tv_sec, &time->tv_nsec);
    if (error) {
        errno = error;
        return -1;
    }
    return 0;
}
int clock_getres(int clock, struct timespec *resolution) {
    if (!mine_clock_id_valid(clock)) {
        errno = EINVAL;
        return -1;
    }
    long seconds = 0, nanoseconds = 0;
    int error = mine_host_clock(clock | 0x10000, &seconds, &nanoseconds);
    if (error) {
        errno = error;
        return -1;
    }
    if (resolution) {
        resolution->tv_sec = seconds;
        resolution->tv_nsec = nanoseconds;
    }
    return 0;
}
uint64_t clock_gettime_nsec_np(clockid_t clock) {
    struct timespec now;
    if (clock_gettime(clock, &now))
        return 0;
    return (uint64_t)now.tv_sec * UINT64_C(1000000000) + (uint64_t)now.tv_nsec;
}
int clock_settime(clockid_t clock, const struct timespec *time) {
    if (!time) { errno = EFAULT; return -1; }
    if (!mine_clock_id_valid((int)clock) || time->tv_nsec < 0 || time->tv_nsec >= 1000000000L) {
        errno = EINVAL;
        return -1;
    }
    errno = EPERM;
    return -1;
}
