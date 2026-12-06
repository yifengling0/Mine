// SPDX-License-Identifier: MIT
#pragma once
#include "darwin_errno.hpp"
#include <array>
#include <cerrno>
#include <linux/netlink.h>
#include <linux/rtnetlink.h>
#include <sys/socket.h>
#include <unistd.h>

namespace mine {
inline int openNetworkEvents() {
    const int fd = ::socket(AF_NETLINK, SOCK_RAW | SOCK_NONBLOCK | SOCK_CLOEXEC, NETLINK_ROUTE);
    if (fd < 0) {
        guest_errno = darwin_errno(errno);
        return -1;
    }
    sockaddr_nl address{};
    address.nl_family = AF_NETLINK;
    address.nl_groups = RTMGRP_LINK | RTMGRP_IPV4_IFADDR | RTMGRP_IPV6_IFADDR |
                        RTMGRP_IPV4_ROUTE | RTMGRP_IPV6_ROUTE;
    if (::bind(fd, reinterpret_cast<sockaddr *>(&address), sizeof(address))) {
        const int error = errno;
        ::close(fd);
        guest_errno = darwin_errno(error);
        return -1;
    }
    return fd;
}
inline int drainNetworkEvents(int fd) {
    std::array<char, 65536> bytes{};
    int changed = 0;
    while (changed < 32) {
        const auto count = ::recv(fd, bytes.data(), bytes.size(), MSG_DONTWAIT);
        if (count < 0) {
            if (errno == EINTR) continue;
            if (errno == EAGAIN || errno == EWOULDBLOCK) return changed;
            guest_errno = darwin_errno(errno);
            return -1;
        }
        if (!count) {
            guest_errno = darwin_errno(EIO);
            return -1;
        }
        ++changed;
    }
    return changed;
}
} // namespace mine
