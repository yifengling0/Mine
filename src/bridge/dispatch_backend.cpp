// SPDX-License-Identifier: MIT
#include "darwin_errno.hpp"
#include "dispatch_backend.hpp"
#include "signals.hpp"
#include "sockets.hpp"
#include "../../sdk/include/mine/ioctl_abi.h"
#if !defined(__OHOS__)
#include "../launcher/native_arena.h"
#include "dispatch_proc.hpp"
#include "dispatch_resource.hpp"
#endif
#include <algorithm>
#include <cerrno>
#include <cstddef>
#include <cstdint>
#include <cstring>
#include <dlfcn.h>
#include <fcntl.h>
#include <linux/futex.h>
#include <sys/epoll.h>
#include <sys/eventfd.h>
#include <sys/ioctl.h>
#include <sys/signalfd.h>
#include <sys/socket.h>
#include <sys/syscall.h>
#include <sys/timerfd.h>
#include <unistd.h>
#include <vector>
namespace mine {
namespace dispatch_bridge {
namespace {
static_assert(sizeof(GuestEvent) == 12 && sizeof(GuestTimer) == 32);
#if !defined(__OHOS__)
static_assert(sizeof(GuestEvent) == sizeof(epoll_event) &&
              offsetof(GuestEvent, data) == offsetof(epoll_event, data));
#endif
long dispatch_syscall(long number, long a, long b, long c, long d, long e, long f) {
#if defined(__OHOS__)
    return ::syscall(number, a, b, c, d, e, f);
#else
    return mine_native_bridge_syscall(number, a, b, c, d, e, f);
#endif
}
int fail(int error = errno) {
    guest_errno = darwin_errno(error);
    return -1;
}
int checked(int result) {
    if (result < 0)
        fail();
    return result;
}
}
int host_dispatch_futex(uint32_t *address, int operation, uint32_t value, const GuestTime *timeout,
                        uint32_t *other, uint32_t third) {
    timespec native{};
    if (timeout)
        native = {timeout->seconds, timeout->nanoseconds};
    return checked(int(
        dispatch_syscall(SYS_futex, reinterpret_cast<long>(address), operation, value,
            timeout ? reinterpret_cast<long>(&native) : 0, reinterpret_cast<long>(other), third)));
}
int host_dispatch_gettid() {
    return int(dispatch_syscall(SYS_gettid, 0, 0, 0, 0, 0, 0));
}
int host_dispatch_epoll_create1(int flags) {
    return checked(int(dispatch_syscall(SYS_epoll_create1, flags, 0, 0, 0, 0, 0)));
}
int host_dispatch_epoll_ctl(int fd, int operation, int target, const GuestEvent *event) {
#if defined(__OHOS__)
    epoll_event native{};
    if (event) {
        native.events = event->events;
        native.data.u64 = event->data;
    }
    return checked(epoll_ctl(fd, operation, target, event ? &native : nullptr));
#else
    return checked(int(dispatch_syscall(SYS_epoll_ctl, fd, operation, target,
        reinterpret_cast<long>(event), 0, 0)));
#endif
}
int host_dispatch_epoll_wait(int fd, GuestEvent *events, int count, int timeout) try {
    if (count <= 0 || count > INT32_MAX / int(sizeof(epoll_event)))
        return fail(EINVAL);
    if (!events)
        return fail(EFAULT);
#if defined(__OHOS__)
    // The guest private wire record stays packed on AArch64.
    std::vector<epoll_event> native((size_t(count)));
    const int result = checked(epoll_wait(fd, native.data(), count, timeout));
    for (int index = 0; index < result; ++index)
        events[index] = {native[index].events, native[index].data.u64};
    return result;
#else
    // The private event record has the x86 Linux kernel layout on both guest ISAs.
    return checked(int(dispatch_syscall(SYS_epoll_wait, fd,
        reinterpret_cast<long>(events), count, timeout, 0, 0)));
#endif
} catch (const std::bad_alloc &) {
    return fail(ENOMEM);
}
int host_dispatch_eventfd(unsigned value, int flags) {
    return checked(int(dispatch_syscall(SYS_eventfd2, value, flags, 0, 0, 0, 0)));
}
int host_dispatch_eventfd_write(int fd, uint64_t value) {
    long wrote = dispatch_syscall(SYS_write, fd, reinterpret_cast<long>(&value), 8, 0, 0, 0);
    if (wrote == 8)
        return 0;
    return wrote < 0 ? fail() : fail(EINVAL);
}
int host_dispatch_eventfd_read(int fd, uint64_t *value) {
    if (!value)
        return fail(EFAULT);
    long got = dispatch_syscall(SYS_read, fd, reinterpret_cast<long>(value), 8, 0, 0, 0);
    if (got == 8)
        return 0;
    return got < 0 ? fail() : fail(EINVAL);
}
int host_dispatch_timerfd_create(int clock, int flags) {
    int native = clock == 0         ? CLOCK_REALTIME
                 : clock == 0x10001 ? CLOCK_MONOTONIC
                 : clock == 0x10000 ? CLOCK_BOOTTIME
                                    : -1;
    if (native < 0)
        return fail(EINVAL);
    return checked(int(dispatch_syscall(SYS_timerfd_create, native, flags, 0, 0, 0, 0)));
}
int host_dispatch_timerfd_settime(int fd, int flags, const GuestTimer *value, GuestTimer *old) {
    if (!value)
        return fail(EFAULT);
    itimerspec next{{value->interval.seconds, value->interval.nanoseconds},
                    {value->value.seconds, value->value.nanoseconds}},
        previous{};
    int result = checked(int(dispatch_syscall(SYS_timerfd_settime, fd, flags,
        reinterpret_cast<long>(&next), old ? reinterpret_cast<long>(&previous) : 0, 0, 0)));
    if (!result && old)
        *old = {{previous.it_interval.tv_sec, previous.it_interval.tv_nsec},
                {previous.it_value.tv_sec, previous.it_value.tv_nsec}};
    return result;
}
int host_dispatch_signalfd(int fd, const uint32_t *mask, int flags) {
    if (!mask)
        return fail(EFAULT);
    if (*mask & ((1u << 6) | (1u << 28)))
        return fail(ENOTSUP);
    sigset_t native = native_signal_set(*mask);
#if defined(__OHOS__)
    using OpenSignalFd = int (*)(int, const sigset_t *, int);
    static const auto openSignalFd = reinterpret_cast<OpenSignalFd>(dlsym(RTLD_DEFAULT, "signalfd"));
    if (!openSignalFd) return fail(ENOTSUP);
    return checked(openSignalFd(fd, &native, flags));
#else
    return checked(::signalfd(fd, &native, flags));
#endif
}
int host_dispatch_ioctl(int fd, unsigned long request, void *argument) {
    if (request == MINE_DARWIN_FIONBIO) request = FIONBIO;
    else if (request == MINE_DARWIN_FIONREAD) request = FIONREAD;
    else if (request == MINE_DARWIN_TIOCSWINSZ) request = TIOCSWINSZ;
    return checked(int(dispatch_syscall(SYS_ioctl, fd, static_cast<long>(request),
        reinterpret_cast<long>(argument), 0, 0, 0)));
}
int host_dispatch_clock(int clock, GuestTime *value) {
    if (!value)
        return fail(EFAULT);
    if (clock != 0x10000 && clock != 0x10001)
        return fail(EINVAL);
    timespec native;
    int result = checked(int(dispatch_syscall(
        SYS_clock_gettime, clock == 0x10000 ? CLOCK_BOOTTIME : CLOCK_MONOTONIC,
        reinterpret_cast<long>(&native), 0, 0, 0, 0)));
    if (!result)
        *value = {native.tv_sec, native.tv_nsec};
    return result;
}
int host_dispatch_fadvise(int fd, int64_t offset, int64_t count, int advice) {
    return darwin_errno(::posix_fadvise(fd, offset, count, advice));
}
int host_getsockopt(int fd, int level, int name, void *value, unsigned *size) {
    if (level == 0xffff && name == 0x1022)
        return get_socket_no_sigpipe(fd, value, size);
    // Public Darwin local peer credentials, translated from the actual Linux socket peer.
    if (level == 0 && (name == 1 || name == 2)) {
        if (!size || (!value && *size)) return fail(EFAULT);
        ucred peer{};
        socklen_t length=sizeof(peer);
        if (::getsockopt(fd,SOL_SOCKET,SO_PEERCRED,&peer,&length)) return checked(-1);
        if (peer.pid<=0) return fail(ENOTCONN);
        if (name==2) {
            int32_t pid=peer.pid;
            unsigned copied=std::min(*size,unsigned(sizeof(pid)));
            if(copied) std::memcpy(value,&pid,copied);
            *size=copied;
            return 0;
        }
        struct GuestXucred { uint32_t version,uid;int16_t count;uint16_t padding;uint32_t groups[16]; } out{};
        static_assert(sizeof(out)==76);
        out.uid=peer.uid;out.count=1;out.groups[0]=peer.gid;
        socklen_t bytes=0;
        if (::getsockopt(fd,SOL_SOCKET,SO_PEERGROUPS,nullptr,&bytes) && errno!=ERANGE) return checked(-1);
        if(bytes>1024*1024 || bytes%sizeof(gid_t))return fail(EOVERFLOW);
        std::vector<gid_t> groups(bytes/sizeof(gid_t));
        if(bytes && ::getsockopt(fd,SOL_SOCKET,SO_PEERGROUPS,groups.data(),&bytes))return checked(-1);
        for(gid_t group:groups) {
            if(group==peer.gid || out.count==16) continue;
            out.groups[out.count++]=group;
        }
        unsigned copied=std::min(*size,unsigned(sizeof(out)));
        if(copied)std::memcpy(value,&out,copied);
        *size=copied;
        return 0;
    }
    if (level != 0xffff)
        return fail(ENOPROTOOPT);
    if (name == 2)
        return checked(::getsockopt(fd, SOL_SOCKET, SO_ACCEPTCONN, value, size));
    if (name != 0x1007)
        return fail(ENOPROTOOPT);
    if (!size)
        return fail(EFAULT);
    int pending = 0;
    socklen_t count = sizeof(pending);
    if (::getsockopt(fd, SOL_SOCKET, SO_ERROR, &pending, &count)) {
        guest_errno = darwin_socket_errno(errno);
        return -1;
    }
    pending = darwin_socket_errno(pending);
    unsigned copied = value ? std::min(*size, unsigned(sizeof(pending))) : 0;
    if (copied)
        std::memcpy(value, &pending, copied);
    *size = copied;
    return 0;
}
} // namespace dispatch_bridge
uintptr_t dispatch_backend_symbol(const std::string &name) {
    using namespace dispatch_bridge;
#if !defined(__OHOS__)
    if (auto observer=dispatch_resource_symbol(name))return observer;
    if(auto symbol=dispatch_proc_symbol(name))return symbol;
#endif
#define BACKEND(symbol)                                                                            \
    if (name == "_mine_host_dispatch_" #symbol)                                                    \
    return reinterpret_cast<uintptr_t>(&host_dispatch_##symbol)
    BACKEND(futex);
    BACKEND(gettid);
    BACKEND(epoll_create1);
    BACKEND(epoll_ctl);
    BACKEND(epoll_wait);
    BACKEND(eventfd);
    BACKEND(eventfd_write);
    BACKEND(eventfd_read);
    BACKEND(timerfd_create);
    BACKEND(timerfd_settime);
    BACKEND(signalfd);
    BACKEND(ioctl);
    BACKEND(clock);
    BACKEND(fadvise);
#undef BACKEND
#if !defined(__OHOS__)
    if (name == "_mine_host_getsockopt")
        return reinterpret_cast<uintptr_t>(&host_getsockopt);
#endif
    return 0;
}
} // namespace mine
