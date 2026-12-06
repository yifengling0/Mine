// SPDX-License-Identifier: MIT
#pragma once
#include <cstdint>
#include <string>

namespace mine {
uintptr_t dispatch_backend_symbol(const std::string &);
}

namespace mine::dispatch_bridge {
struct GuestTime { int64_t seconds, nanoseconds; };
struct GuestTimer { GuestTime interval, value; };
struct GuestEvent {
    uint32_t events;
    uint64_t data;
} __attribute__((packed));

int host_dispatch_futex(uint32_t *, int, uint32_t, const GuestTime *, uint32_t *, uint32_t);
int host_dispatch_gettid();
int host_dispatch_epoll_create1(int);
int host_dispatch_epoll_ctl(int, int, int, const GuestEvent *);
int host_dispatch_epoll_wait(int, GuestEvent *, int, int);
int host_dispatch_eventfd(unsigned, int);
int host_dispatch_eventfd_write(int, uint64_t);
int host_dispatch_eventfd_read(int, uint64_t *);
int host_dispatch_timerfd_create(int, int);
int host_dispatch_timerfd_settime(int, int, const GuestTimer *, GuestTimer *);
int host_dispatch_signalfd(int, const uint32_t *, int);
int host_dispatch_ioctl(int, unsigned long, void *);
int host_dispatch_clock(int, GuestTime *);
int host_dispatch_fadvise(int, int64_t, int64_t, int);
int host_getsockopt(int, int, int, void *, unsigned *);
}
