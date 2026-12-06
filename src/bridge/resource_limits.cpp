// SPDX-License-Identifier: MIT
#include "process.hpp"
#include "darwin_errno.hpp"
#include <cerrno>
#include <sys/uio.h>
#include <unistd.h>

namespace mine {
int host_resource_limit(int operation, int resource, void *address) {
    // Darwin and Linux use different resource numbers and infinity encodings.
    // Change the executing process's real limits, not a detached guest table.
    constexpr uint64_t darwin_infinity = 0x7fffffffffffffffULL;
    const int resources[] = {RLIMIT_CPU, RLIMIT_FSIZE, RLIMIT_DATA, RLIMIT_STACK,
        RLIMIT_CORE, RLIMIT_AS, RLIMIT_MEMLOCK, RLIMIT_NPROC, RLIMIT_NOFILE};
    const unsigned index = static_cast<unsigned>(resource) & ~0x1000u;
    uint64_t values[2]{};
    struct rlimit limit{};
    static_assert(sizeof(rlim_t) == 8 && sizeof(values) == 16);
    if (operation == 1) {
        // A kernel-mediated copy preserves EFAULT for unmapped/guard pointers.
        iovec local{values, sizeof(values)}, remote{address, sizeof(values)};
        if (::process_vm_readv(::getpid(), &local, 1, &remote, 1, 0) != sizeof(values))
            return darwin_errno(EFAULT);
    }
    if (index >= sizeof(resources) / sizeof(*resources)) return darwin_errno(EINVAL);
    if (operation == 1) {
        limit.rlim_cur = values[0] == darwin_infinity ? RLIM_INFINITY : values[0];
        limit.rlim_max = values[1] == darwin_infinity ? RLIM_INFINITY : values[1];
        return ::setrlimit(resources[index], &limit) ? darwin_errno(errno) : 0;
    }
    if (::getrlimit(resources[index], &limit)) return darwin_errno(errno);
    values[0] = limit.rlim_cur >= darwin_infinity ? darwin_infinity : limit.rlim_cur;
    values[1] = limit.rlim_max >= darwin_infinity ? darwin_infinity : limit.rlim_max;
    iovec local{values, sizeof(values)}, remote{address, sizeof(values)};
    return ::process_vm_writev(::getpid(), &local, 1, &remote, 1, 0) == sizeof(values)
        ? 0 : darwin_errno(EFAULT);
}
extern thread_local int guest_errno;

DarwinRusage darwin_rusage(const rusage &usage) {
    auto convert = [](const timeval &value) {
        DarwinTimeval out{value.tv_sec, static_cast<int32_t>(value.tv_usec), 0};
        return out;
    };
    DarwinRusage result{};
    result.utime = convert(usage.ru_utime);
    result.stime = convert(usage.ru_stime);
    result.maxrss = usage.ru_maxrss * 1024;
    result.ixrss = usage.ru_ixrss;
    result.idrss = usage.ru_idrss;
    result.isrss = usage.ru_isrss;
    result.minflt = usage.ru_minflt;
    result.majflt = usage.ru_majflt;
    result.nswap = usage.ru_nswap;
    result.inblock = usage.ru_inblock;
    result.oublock = usage.ru_oublock;
    result.msgsnd = usage.ru_msgsnd;
    result.msgrcv = usage.ru_msgrcv;
    result.nsignals = usage.ru_nsignals;
    result.nvcsw = usage.ru_nvcsw;
    result.nivcsw = usage.ru_nivcsw;
    return result;
}

int host_getrusage(int who, DarwinRusage *out) {
    if (!out) {
        guest_errno = darwin_errno(EFAULT);
        return -1;
    }
    if (who != 0 && who != -1) {
        guest_errno = darwin_errno(EINVAL);
        return -1;
    }
    rusage usage{};
    if (::getrusage(who == 0 ? RUSAGE_SELF : RUSAGE_CHILDREN, &usage)) {
        guest_errno = darwin_errno(errno);
        return -1;
    }
    *out = darwin_rusage(usage);
    return 0;
}

} // namespace mine
