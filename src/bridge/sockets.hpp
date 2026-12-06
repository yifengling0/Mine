// SPDX-License-Identifier: MIT
#pragma once
#include <cstddef>
#include <cstdint>
#include <string>
#include <sys/types.h>
struct iovec;
namespace mine {
uintptr_t socket_symbol(const std::string &name);
// Darwin LP64 values. These never contain a Linux sockaddr or addrinfo layout.
struct SocketAddress { uint8_t length, family, data[126]; };
struct SocketMessage {
    SocketAddress *name;
    uint32_t nameLength;
    iovec *vectors;
    int vectorCount;
    void *control;
    uint32_t controlLength;
    int flags;
};
static_assert(sizeof(SocketMessage) == 48 && offsetof(SocketMessage, nameLength) == 8 &&
              offsetof(SocketMessage, vectors) == 16 && offsetof(SocketMessage, vectorCount) == 24 &&
              offsetof(SocketMessage, control) == 32 && offsetof(SocketMessage, controlLength) == 40 &&
              offsetof(SocketMessage, flags) == 44);
struct SocketInfo {
    int32_t flags, family, type, protocol;
    uint32_t length;
    char *name;
    SocketAddress *addr;
    SocketInfo *next;
};
static_assert(sizeof(SocketAddress) == 128 && sizeof(SocketInfo) == 48);
static_assert(offsetof(SocketInfo, name) == 24 && offsetof(SocketInfo, addr) == 32);
int guest_socket(int, int, int);
int guest_socketpair(int, int, int, int[2]);
int guest_bind(int, const SocketAddress *, uint32_t);
int guest_connect(int, const SocketAddress *, uint32_t);
int guest_accept(int, SocketAddress *, uint32_t *);
int guest_getsockname(int, SocketAddress *, uint32_t *);
int guest_getpeername(int, SocketAddress *, uint32_t *);
int guest_listen(int, int);
int guest_shutdown(int, int);
ssize_t guest_sendmsg(int, const SocketMessage *, int);
ssize_t guest_recvmsg(int, SocketMessage *, int);
ssize_t guest_sendto(int, const void *, size_t, int, const SocketAddress *, uint32_t);
ssize_t guest_recvfrom(int, void *, size_t, int, SocketAddress *, uint32_t *);
int guest_setsockopt(int, int, int, const void *, uint32_t);
int guest_getaddrinfo(const char *, const char *, const SocketInfo *, SocketInfo **);
void guest_freeaddrinfo(SocketInfo *);
const char *guest_gai_strerror(int);
int guest_getnameinfo(const SocketAddress *, uint32_t, char *, uint32_t, char *, uint32_t, int);
int guest_inet_pton(int, const char *, void *);
const char *guest_inet_ntop(int, const void *, char *, uint32_t);
int darwin_socket_errno(int);
int get_socket_no_sigpipe(int fd, void *value, unsigned *size);
ssize_t socket_aware_write(int fd, const void *, size_t);
ssize_t socket_aware_writev(int fd, const iovec *, int);
int socket_aware_close(int fd);
int socket_aware_dup(int fd, int target);
int socket_aware_fcntl_dup(int fd, int command, int minimum);
int socket_aware_getfd(int fd);
int socket_aware_setfd(int fd, int flags);
int guarded_close(int fd, const uint64_t *guard);
int change_fdguard(int fd, const uint64_t *oldGuard, unsigned oldFlags,
                   const uint64_t *newGuard, unsigned newFlags, int *fdFlags);
int duplicate_for_fileport(int fd);
void sockets_fork_prepare();
void sockets_fork_finish(bool child);
}
