// SPDX-License-Identifier: MIT
#include "darwin_errno.hpp"
#if !defined(__OHOS__)
#include "../launcher/native_arena.h"
#include "../system/threads.hpp"
#endif
#include "kqueue.hpp"
#include "sockets.hpp"
#include <poll.h>
#include "allocation.hpp"
#include <algorithm>
#include <atomic>
#include <cerrno>
#include <climits>
#include <cstring>
#include <cstddef>
#include <fcntl.h>
#include <sys/uio.h>
#include <netdb.h>
#include <arpa/inet.h>
#include <netinet/tcp.h>
#include <memory>
#include <mutex>
#include <sys/socket.h>
#include <sys/un.h>
#include <sys/syscall.h>
#include <unordered_map>
#include <unistd.h>
#if !defined(__OHOS__)
#include <resolv.h>
#endif
#include "../../sdk/include/mine/resolver_abi.h"
#include "../../sdk/include/sys/guarded.h"

namespace mine {
#if defined(__OHOS__)
namespace ohos { int waitGuestSocket(int fd, short events); }
#endif
extern thread_local int guest_errno;
namespace {
#if defined(__OHOS__)
int thread_wait_io_cancelable(int fd, short events) { return ohos::waitGuestSocket(fd, events); }
#endif
constexpr int guestNoSigPipe = 0x1022;
std::mutex optionsMutex;
std::unordered_map<int, std::shared_ptr<uint64_t>> socketOptions;
std::atomic<size_t> configuredOptions = 0;
std::mutex guardMutex;
struct FileGuard { uint64_t id; unsigned flags; };
std::unordered_map<int, FileGuard> fileGuards;
constexpr int closeOnFork = 2;

bool hasGuard(int fd, unsigned flags) {
    const auto guard = fileGuards.find(fd);
    return guard != fileGuards.end() && (guard->second.flags & flags);
}

bool socketCookie(int fd, uint64_t &cookie) {
    socklen_t length = sizeof(cookie);
#if defined(__OHOS__)
    return getsockopt(fd, SOL_SOCKET, SO_COOKIE, &cookie, &length) == 0;
#else
    return !mine_native_bridge_syscall(SYS_getsockopt, fd, SOL_SOCKET, SO_COOKIE,
        reinterpret_cast<long>(&cookie), reinterpret_cast<long>(&length), 0);
#endif
}
int sendFlags(int fd) {
    if (!configuredOptions.load(std::memory_order_acquire)) return 0;
    int savedError = errno;
    std::lock_guard lock(optionsMutex);
    uint64_t cookie;
    bool valid = socketCookie(fd, cookie);
    errno = savedError;
    if (valid) {
        for (const auto &[descriptor, entry] : socketOptions)
            if (*entry == cookie) return MSG_NOSIGNAL;
    }
    return 0;
}
using GuestAddress = SocketAddress;
using GuestInfo = SocketInfo;
static_assert(sizeof(GuestInfo) == 48);
int nativeFamily(int family) {
    switch (family) {
    case 0:
        return AF_UNSPEC;
    case 1:
        return AF_UNIX;
    case 2:
        return AF_INET;
    case 30:
        return AF_INET6;
    default:
        return -1;
    }
}
int guestFamily(int family) {
    switch (family) {
    case AF_UNSPEC:
        return 0;
    case AF_UNIX:
        return 1;
    case AF_INET:
        return 2;
    case AF_INET6:
        return 30;
    default:
        return -1;
    }
}
int encode(const sockaddr *source, socklen_t length, GuestAddress &result, uint32_t &actual) {
    int family = guestFamily(source->sa_family);
    if (family < 0)
        return EAFNOSUPPORT;
    if (length < 2 || length > sizeof(result) || (family == 1 && length > 106))
        return EINVAL;
    actual = length;
    std::memcpy(&result, source, length);
    result.length = static_cast<uint8_t>(length);
    result.family = static_cast<uint8_t>(family);
    return 0;
}
int decode(const GuestAddress *address, uint32_t length, sockaddr_storage &result,
           socklen_t &size) {
    if (!address)
        return EFAULT;
    if (length < 2 || length > sizeof(result))
        return EINVAL;
    int family = nativeFamily(address->family);
    if (family < 0)
        return EAFNOSUPPORT;
    if ((family == AF_INET && length < sizeof(sockaddr_in)) ||
        (family == AF_INET6 && length < sizeof(sockaddr_in6)) ||
        (family == AF_UNIX && length > 106))
        return EINVAL;
    std::memcpy(&result, address, length);
    result.ss_family = static_cast<sa_family_t>(family);
    size = length;
    return 0;
}
// Linux aliases ENOTSUP and EOPNOTSUPP; Darwin distinguishes the socket error (102).
int socketError(int error) {
    switch (error) {
    case EDESTADDRREQ:
        return 39;
    case EPROTOTYPE:
        return 41;
    case EAFNOSUPPORT:
        return 47;
    case ENETRESET:
        return 52;
    case ECONNABORTED:
        return 53;
    case EHOSTUNREACH:
        return 65;
    case EOPNOTSUPP:
        return 102;
    default:
        return darwin_errno(error);
    }
}
int fail(int error) {
    guest_errno = socketError(error);
    return -1;
}
int setSocketNoSigPipe(int fd, const void *value, unsigned size) {
    if (!value) return fail(EFAULT);
    if (size < sizeof(int)) return fail(EINVAL);
    int enabled;
    std::memcpy(&enabled, value, sizeof(enabled));
    std::lock_guard lock(optionsMutex);
    uint64_t cookie;
    if (!socketCookie(fd, cookie)) return fail(errno);
    if (!enabled) {
        bool removed = std::erase_if(socketOptions, [cookie](const auto &item) {
            return *item.second == cookie;
        }) != 0;
        if (removed) configuredOptions.fetch_sub(1, std::memory_order_release);
        return 0;
    }
    auto old = socketOptions.find(fd);
    if (old != socketOptions.end() && *old->second != cookie) {
        if (old->second.use_count() == 1) configuredOptions.fetch_sub(1, std::memory_order_release);
        socketOptions.erase(old);
    }
    std::shared_ptr<uint64_t> settings;
    for (const auto &[descriptor, entry] : socketOptions)
        if (*entry == cookie) { settings = entry; break; }
    bool fresh = !settings;
    try {
        if (fresh) settings = std::make_shared<uint64_t>(cookie);
        socketOptions.insert_or_assign(fd, settings);
        if (fresh) configuredOptions.fetch_add(1, std::memory_order_release);
    } catch (const std::bad_alloc &) { return fail(ENOMEM); }
    return 0;
}
template <class T> T checked(T result) {
    if (result < 0)
        guest_errno = socketError(errno);
    return result;
}
int createSocket(int family, int type, int protocol) {
    int native = nativeFamily(family);
    if (native < 0)
        return fail(EAFNOSUPPORT);
    if (type != 1 && type != 2 && type != 3 && type != 5)
        return fail(EPROTONOSUPPORT);
    return checked(::socket(native, type, protocol));
}
int createSocketPair(int family, int type, int protocol, int sockets[2]) {
    int native = nativeFamily(family);
    if (native < 0)
        return fail(EAFNOSUPPORT);
    if (type != 1 && type != 2 && type != 5)
        return fail(EPROTONOSUPPORT);
    if (!sockets)
        return fail(EFAULT);
    return checked(::socketpair(native, type, protocol, sockets));
}
template <auto function> int inputAddress(int fd, const GuestAddress *address, uint32_t length) {
    sockaddr_storage native{};
    socklen_t size;
    int error = decode(address, length, native, size);
    return error ? fail(error) : checked(function(fd, reinterpret_cast<sockaddr *>(&native), size));
}
int copyAddress(const sockaddr_storage &native, socklen_t size, GuestAddress *out,
                uint32_t *length) {
    GuestAddress converted{};
    uint32_t actual;
    int error = encode(reinterpret_cast<const sockaddr *>(&native), size, converted, actual);
    if (error)
        return fail(error);
    std::memcpy(out, &converted, std::min(*length, actual));
    *length = actual;
    return 0;
}
template <auto function, bool accepting = false>
int outputAddress(int fd, GuestAddress *out, uint32_t *length) {
    if constexpr (accepting) {
        if (int err = thread_wait_io_cancelable(fd, POLLIN))
            return fail(err);
    }
    if (!out && accepting)
        return checked(function(fd, nullptr, nullptr));
    if (!out || !length)
        return fail(EFAULT);
    sockaddr_storage native{};
    socklen_t size = sizeof(native);
    int rc = checked(function(fd, reinterpret_cast<sockaddr *>(&native), &size));
    if (rc >= 0 && copyAddress(native, size, out, length) < 0) {
        if constexpr (accepting)
            ::close(rc);
        return -1;
    }
    return rc;
}
int listenSocket(int fd, int backlog) {
    return checked(::listen(fd, backlog));
}
int stopSocket(int fd, int how) {
    return checked(::shutdown(fd, how));
}
int messageFlags(int flags) {
    constexpr int allowed = 1 | 2 | 4 | 8 | 0x40 | 0x80 | 0x80000;
    if (flags & ~allowed)
        return -1;
    return (flags & 1 ? MSG_OOB : 0) | (flags & 2 ? MSG_PEEK : 0) |
           (flags & 4 ? MSG_DONTROUTE : 0) | (flags & 8 ? MSG_EOR : 0) |
           (flags & 0x40 ? MSG_WAITALL : 0) | (flags & 0x80 ? MSG_DONTWAIT : 0) |
           (flags & 0x80000 ? MSG_NOSIGNAL : 0);
}
ssize_t sendBytes(int fd, const void *buffer, size_t size, int flags, const GuestAddress *to,
                  uint32_t length) {
    int translated = messageFlags(flags);
    if (translated < 0)
        return fail(EOPNOTSUPP);
    sockaddr_storage native{};
    socklen_t actual = 0;
    if (to) {
        int error = decode(to, length, native, actual);
        if (error)
            return fail(error);
    }
    if (!(translated & MSG_DONTWAIT)) {
        if (int err = thread_wait_io_cancelable(fd, POLLOUT))
            return fail(err);
    }
    return checked(::sendto(fd, buffer, size, translated | sendFlags(fd),
                            to ? reinterpret_cast<sockaddr *>(&native) : nullptr, actual));
}
static_assert(sizeof(iovec) == 16 && offsetof(iovec, iov_len) == 8);
ssize_t sendMessage(int fd, const SocketMessage *message, int flags) {
    if (!message)
        return fail(EFAULT);
    int translated = messageFlags(flags);
    if (translated < 0 || message->control || message->controlLength)
        return fail(EOPNOTSUPP);
    if (message->vectorCount < 0)
        return fail(EINVAL);
    sockaddr_storage address{};
    socklen_t length = 0;
    if (message->name) {
        int error = decode(message->name, message->nameLength, address, length);
        if (error)
            return fail(error);
    }
    msghdr native{};
    native.msg_name = message->name ? &address : nullptr;
    native.msg_namelen = length;
    native.msg_iov = message->vectors;
    native.msg_iovlen = message->vectorCount;
    return checked(::sendmsg(fd, &native, translated | sendFlags(fd)));
}
ssize_t receiveMessage(int fd, SocketMessage *message, int flags) {
    if (!message)
        return fail(EFAULT);
    int translated = messageFlags(flags);
    if (translated < 0 || message->control || message->controlLength)
        return fail(EOPNOTSUPP);
    if (message->vectorCount < 0)
        return fail(EINVAL);
    // Reject invalid sizes before waiting for readability on an empty socket.
    if (message->vectorCount > IOV_MAX)
        return fail(EMSGSIZE);
    sockaddr_storage address{};
    msghdr native{};
    native.msg_name = message->name ? &address : nullptr;
    native.msg_namelen = message->name ? sizeof(address) : 0;
    native.msg_iov = message->vectors;
    native.msg_iovlen = message->vectorCount;
    if (!(translated & MSG_DONTWAIT)) {
        if (int err = thread_wait_io_cancelable(fd, POLLIN))
            return fail(err);
    }
    ssize_t result = checked(::recvmsg(fd, &native, translated));
    if (result < 0)
        return result;
    if (message->name && native.msg_namelen &&
        copyAddress(address, native.msg_namelen, message->name, &message->nameLength) < 0)
        return -1;
    if (!message->name || !native.msg_namelen)
        message->nameLength = 0;
    message->controlLength = 0;
    message->flags = (native.msg_flags & MSG_OOB ? 1 : 0) |
                     (native.msg_flags & MSG_EOR ? 8 : 0) |
                     (native.msg_flags & MSG_TRUNC ? 0x10 : 0) |
                     (native.msg_flags & MSG_CTRUNC ? 0x20 : 0);
    return result;
}
ssize_t receiveBytes(int fd, void *buffer, size_t size, int flags, GuestAddress *from,
                     uint32_t *length) {
    int translated = messageFlags(flags);
    if (translated < 0)
        return fail(EOPNOTSUPP);
    if (from && !length)
        return fail(EFAULT);
    if (!(translated & MSG_DONTWAIT)) {
        if (int err = thread_wait_io_cancelable(fd, POLLIN))
            return fail(err);
    }
    sockaddr_storage native{};
    socklen_t actual = sizeof(native);
    ssize_t rc = checked(::recvfrom(fd, buffer, size, translated,
                                    from ? reinterpret_cast<sockaddr *>(&native) : nullptr,
                                    from ? &actual : nullptr));
    if (rc >= 0 && from && copyAddress(native, actual, from, length) < 0)
        return -1;
    return rc;
}
int socketOption(int level, int option) {
    if (level == 0xffff) {
        switch (option) {
        case 0x4:
            return SO_REUSEADDR;
        case 0x8:
            return SO_KEEPALIVE;
        case 0x10:
            return SO_DONTROUTE;
        case 0x20:
            return SO_BROADCAST;
        case 0x100:
            return SO_OOBINLINE;
        case 0x200:
            return SO_REUSEPORT;
        case 0x1001:
            return SO_SNDBUF;
        case 0x1002:
            return SO_RCVBUF;
        case 0x1005:
            return SO_SNDTIMEO;
        case 0x1006:
            return SO_RCVTIMEO;
        default:
            return -1;
        }
    }
    if (level == IPPROTO_TCP) {
        switch (option) {
        case 1:
            return TCP_NODELAY;
        case 0x10:
            return TCP_KEEPIDLE;
        case 0x101:
            return TCP_KEEPINTVL;
        case 0x102:
            return TCP_KEEPCNT;
        }
    }
    if (level == IPPROTO_IP) {
        switch (option) {
        case 3:
            return IP_TOS;
        case 4:
            return IP_TTL;
        case 9:
            return IP_MULTICAST_IF;
        case 10:
            return IP_MULTICAST_TTL;
        case 11:
            return IP_MULTICAST_LOOP;
        case 12:
            return IP_ADD_MEMBERSHIP;
        case 13:
            return IP_DROP_MEMBERSHIP;
        }
    }
    if (level == IPPROTO_IPV6) {
        switch (option) {
        case 4:
            return IPV6_UNICAST_HOPS;
        case 9:
            return IPV6_MULTICAST_IF;
        case 10:
            return IPV6_MULTICAST_HOPS;
        case 11:
            return IPV6_MULTICAST_LOOP;
        case 12:
            return IPV6_JOIN_GROUP;
        case 13:
            return IPV6_LEAVE_GROUP;
        case 27:
            return IPV6_V6ONLY;
        }
    }
    return -1;
}
int setOption(int fd, int level, int option, const void *value, uint32_t length) {
    if (level == 0xffff && option == guestNoSigPipe) return setSocketNoSigPipe(fd, value, length);
    int native = socketOption(level, option);
    if (native < 0)
        return fail(ENOPROTOOPT);
    if (level == 0xffff && (native == SO_SNDTIMEO || native == SO_RCVTIMEO)) {
        struct GuestTime {
            int64_t seconds;
            int32_t micros;
            int32_t padding;
        };
        if (!value || length != sizeof(GuestTime))
            return fail(EINVAL);
        auto t = static_cast<const GuestTime *>(value);
        timeval timeout{t->seconds, t->micros};
        return checked(::setsockopt(fd, SOL_SOCKET, native, &timeout, sizeof(timeout)));
    }
    return checked(::setsockopt(fd, level == 0xffff ? SOL_SOCKET : level, native, value, length));
}
struct ErrorMap {
    int guest, native;
};
constexpr ErrorMap resolverErrors[] = {{2, EAI_AGAIN},   {3, EAI_BADFLAGS}, {4, EAI_FAIL},
                                       {5, EAI_FAMILY},  {6, EAI_MEMORY},   {7, EAI_NODATA},
                                       {8, EAI_NONAME},  {9, EAI_SERVICE},  {10, EAI_SOCKTYPE},
                                       {11, EAI_SYSTEM}, {14, EAI_OVERFLOW}};
int resolverError(int native) {
    if (native == EAI_SYSTEM)
        guest_errno = socketError(errno);
    for (auto entry : resolverErrors)
        if (entry.native == native)
            return entry.guest;
    return native ? 4 : 0;
}
const char *resolverMessage(int code) {
    if (!code)
        return "Success";
    for (auto entry : resolverErrors)
        if (entry.guest == code)
            return ::gai_strerror(entry.native);
    return "Unknown address resolution error";
}
void freeInfo(GuestInfo *info) {
    while (info) {
        auto next = info->next;
        guest_free(info->addr);
        guest_free(info->name);
        guest_free(info);
        info = next;
    }
}
int resolve(const char *host, const char *service, const GuestInfo *hints, GuestInfo **out) {
    if (!out)
        return 4;
    *out = nullptr;
    addrinfo native{};
    if (hints) {
        native.ai_family = nativeFamily(hints->family);
        if (native.ai_family < 0)
            return 5;
        native.ai_socktype = hints->type;
        native.ai_protocol = hints->protocol;
        int f = hints->flags;
        if (f & ~(1 | 2 | 4 | 0x100 | 0x200 | 0x400 | 0x800 | 0x1000))
            return 3;
        native.ai_flags = (f & 1 ? AI_PASSIVE : 0) | (f & 2 ? AI_CANONNAME : 0) |
                          (f & 4 ? AI_NUMERICHOST : 0) | (f & 0x100 ? AI_ALL : 0) |
                          (f & (0x800 | 0x200) ? AI_V4MAPPED : 0) |
                          (f & 0x400 ? AI_ADDRCONFIG : 0) | (f & 0x1000 ? AI_NUMERICSERV : 0);
    }
    addrinfo *addresses = nullptr;
    int error = ::getaddrinfo(host, service, &native, &addresses);
    if (error)
        return resolverError(error);
    GuestInfo **tail = out;
    for (auto p = addresses; p; p = p->ai_next) {
        GuestAddress address{};
        uint32_t actual;
        if (encode(p->ai_addr, p->ai_addrlen, address, actual))
            continue;
        auto n = static_cast<GuestInfo *>(guest_calloc(1, sizeof(GuestInfo)));
        if (!n) {
            error = EAI_MEMORY;
            break;
        }
        *tail = n;
        tail = &n->next;
        n->type = p->ai_socktype;
        n->protocol = p->ai_protocol;
        n->family = address.family;
        n->flags = hints ? hints->flags : 0;
        n->length = actual;
        n->addr = static_cast<GuestAddress *>(guest_malloc(actual));
        if (!n->addr) {
            error = EAI_MEMORY;
            break;
        }
        std::memcpy(n->addr, &address, actual);
        if (p->ai_canonname) {
            size_t len = std::strlen(p->ai_canonname) + 1;
            n->name = static_cast<char *>(guest_malloc(len));
            if (!n->name) {
                error = EAI_MEMORY;
                break;
            }
            std::memcpy(n->name, p->ai_canonname, len);
        }
    }
    ::freeaddrinfo(addresses);
    if (error) {
        freeInfo(*out);
        *out = nullptr;
        return resolverError(error);
    }
    return *out ? 0 : 8;
}
int nameOf(const GuestAddress *address, uint32_t length, char *host, uint32_t hostLen,
           char *service, uint32_t serviceLen, int flags) {
    if (flags & ~31)
        return 3;
    sockaddr_storage native{};
    socklen_t actual = 0;
    int error = decode(address, length, native, actual);
    if (error) {
        guest_errno = socketError(error);
        return error == EAFNOSUPPORT ? 5 : 11;
    }
    int f = (flags & 1 ? NI_NOFQDN : 0) | (flags & 2 ? NI_NUMERICHOST : 0) |
            (flags & 4 ? NI_NAMEREQD : 0) | (flags & 8 ? NI_NUMERICSERV : 0) |
            (flags & 16 ? NI_DGRAM : 0);
    return resolverError(::getnameinfo(reinterpret_cast<sockaddr *>(&native), actual, host, hostLen,
                                       service, serviceLen, f));
}
} // namespace
int get_socket_no_sigpipe(int fd, void *value, unsigned *size) {
    if (!size || (!value && *size)) return fail(EFAULT);
    uint64_t cookie;
    if (!socketCookie(fd, cookie)) return fail(errno);
    int enabled = sendFlags(fd) ? 1 : 0;
    unsigned copied = std::min(*size, unsigned(sizeof(enabled)));
    if (copied) std::memcpy(value, &enabled, copied);
    *size = copied;
    return 0;
}
ssize_t socket_aware_write(int fd, const void *value, size_t size) {
    if (int flags = sendFlags(fd)) return ::send(fd, value, size, flags);
    return ::write(fd, value, size);
}
ssize_t socket_aware_writev(int fd, const iovec *vectors, int count) {
    if (int flags = sendFlags(fd)) {
        if (count < 0) { errno = EINVAL; return -1; }
        msghdr message{};
        message.msg_iov = const_cast<iovec *>(vectors);
        message.msg_iovlen = count;
        return ::sendmsg(fd, &message, flags);
    }
    return ::writev(fd, vectors, count);
}
static void removeSocketOptions(int fd) {
    auto it = socketOptions.find(fd);
    if (it == socketOptions.end()) return;
    if (it->second.use_count() == 1)
        configuredOptions.fetch_sub(1, std::memory_order_release);
    socketOptions.erase(it);
}
static int closeSocketDescriptor(int fd) {
    if (!configuredOptions.load(std::memory_order_acquire)) return kqueue_close_fd(fd);
    std::lock_guard lock(optionsMutex);
    int result = kqueue_close_fd(fd);
    int error = errno;
    if (!result || error == EINTR || error == EBADF) removeSocketOptions(fd);
    errno = error;
    return result;
}
int socket_aware_close(int fd) {
    std::lock_guard lock(guardMutex);
    if (hasGuard(fd, GUARD_CLOSE)) { errno = EPERM; return -1; }
    const int result = closeSocketDescriptor(fd);
    if (!result || errno == EINTR || errno == EBADF) fileGuards.erase(fd);
    return result;
}

int guarded_close(int fd, const uint64_t *guard) {
    if (!guard) { errno = EFAULT; return -1; }
    std::lock_guard lock(guardMutex);
    if (::fcntl(fd, F_GETFD) < 0) return -1;
    const auto entry = fileGuards.find(fd);
    if (entry == fileGuards.end() || entry->second.id != *guard) { errno = EPERM; return -1; }
    const int result = closeSocketDescriptor(fd);
    if (!result || errno == EINTR || errno == EBADF) fileGuards.erase(entry);
    return result;
}

int change_fdguard(int fd, const uint64_t *oldGuard, unsigned oldFlags,
                   const uint64_t *newGuard, unsigned newFlags, int *fdFlags) {
    constexpr unsigned known = GUARD_CLOSE | GUARD_DUP | GUARD_SOCKET_IPC | GUARD_FILEPORT | GUARD_WRITE;
    if (newGuard && (!*newGuard || !(newFlags & GUARD_DUP) || (newFlags & ~known))) {
        errno = EINVAL;
        return -1;
    }
    if (newFlags & GUARD_WRITE) { errno = ENOTSUP; return -1; }
    std::lock_guard lock(guardMutex);
    const int prior = ::fcntl(fd, F_GETFD);
    if (prior < 0) return -1;
    const auto entry = fileGuards.find(fd);
    const bool guarded = entry != fileGuards.end();
    if (bool(oldGuard) != guarded || bool(oldFlags) != guarded || (!oldGuard && !newGuard)) {
        errno = EINVAL;
        return -1;
    }
    if (oldGuard && (entry->second.id != *oldGuard || entry->second.flags != oldFlags)) {
        errno = EPERM;
        return -1;
    }
    const int requested = fdFlags ? *fdFlags : prior;
    const int next = newGuard ? FD_CLOEXEC : requested & FD_CLOEXEC;
    if (::fcntl(fd, F_SETFD, next) < 0) return -1;
    try {
        if (newGuard) fileGuards.insert_or_assign(fd, FileGuard{*newGuard, newFlags});
        else fileGuards.erase(entry);
    } catch (const std::bad_alloc &) {
        ::fcntl(fd, F_SETFD, prior);
        errno = ENOMEM;
        return -1;
    }
    if (fdFlags) *fdFlags = prior | (oldFlags & GUARD_CLOSE ? closeOnFork : 0);
    return 0;
}

int socket_aware_getfd(int fd) {
    std::lock_guard lock(guardMutex);
    const int result = ::fcntl(fd, F_GETFD);
    return result >= 0 && hasGuard(fd, GUARD_CLOSE) ? result | closeOnFork : result;
}

int socket_aware_setfd(int fd, int flags) {
    std::lock_guard lock(guardMutex);
    if (fileGuards.contains(fd) && !(flags & FD_CLOEXEC)) { errno = EPERM; return -1; }
    return ::fcntl(fd, F_SETFD, flags);
}

int duplicate_for_fileport(int fd) {
    std::lock_guard lock(guardMutex);
    if (fileGuards.contains(fd)) { errno = EPERM; return -1; }
    return ::fcntl(fd, F_DUPFD_CLOEXEC, 0);
}
template <typename Duplicate> int duplicateSocketOptions(int fd, Duplicate duplicate) {
    if (!configuredOptions.load(std::memory_order_acquire)) return duplicate();
    std::lock_guard lock(optionsMutex);
    std::shared_ptr<uint64_t> settings;
    uint64_t cookie;
    int savedError = errno;
    if (socketCookie(fd, cookie))
        for (const auto &[descriptor, entry] : socketOptions)
            if (*entry == cookie) { settings = entry; break; }
    errno = savedError;
    int result = duplicate();
    if (result < 0 || result == fd) return result;
    removeSocketOptions(result);
    if (settings) {
        try { socketOptions.emplace(result, settings); }
        catch (const std::bad_alloc &) { kqueue_close_fd(result); errno = ENOMEM; return -1; }
    }
    return result;
}
int socket_aware_dup(int fd, int target) {
    std::lock_guard lock(guardMutex);
    if (hasGuard(fd, GUARD_DUP) || hasGuard(target, GUARD_CLOSE)) { errno = EPERM; return -1; }
    if (fd != target && target >= 0) {
        const int duplicate = duplicateSocketOptions(fd, [&] { return kqueue_dup_fd(fd, target); });
        if (duplicate >= 0) fileGuards.erase(target);
        return duplicate;
    }
    return duplicateSocketOptions(fd, [&] { return kqueue_dup_fd(fd, target); });
}
int socket_aware_fcntl_dup(int fd, int command, int minimum) {
    std::lock_guard lock(guardMutex);
    if (hasGuard(fd, GUARD_DUP)) { errno = EPERM; return -1; }
    return duplicateSocketOptions(fd, [&] { return kqueue_fcntl_dup_fd(fd, command, minimum); });
}
void sockets_fork_prepare() { guardMutex.lock(); optionsMutex.lock(); }
void sockets_fork_finish(bool child) {
    if (child) {
        new (&optionsMutex) std::mutex;
        new (&guardMutex) std::mutex;
        for (auto guard = fileGuards.begin(); guard != fileGuards.end();) {
            if (guard->second.flags & GUARD_CLOSE) {
                closeSocketDescriptor(guard->first);
                guard = fileGuards.erase(guard);
            } else {
                ++guard;
            }
        }
    } else {
        optionsMutex.unlock();
        guardMutex.unlock();
    }
}
int darwin_socket_errno(int error) {
    return socketError(error);
}
static const char *addressText(int family,const void *address,char *buffer,uint32_t length) {
    if(family!=2 && family!=30) {fail(EAFNOSUPPORT);return nullptr;}
    if(!address || !buffer) {fail(EFAULT);return nullptr;}
    const char *result=::inet_ntop(nativeFamily(family),address,buffer,length);
    if(!result)fail(errno);
    return result;
}
// Host resolver objects stay native; only explicitly encoded values cross.
#if !defined(__OHOS__)
static int resolverSnapshot(mine_resolver_config *out) {
    if(!out)return fail(EFAULT);
    struct __res_state state{};
    if(::res_ninit(&state)<0) { int error=errno;::res_nclose(&state);return fail(error?error:EIO); }
    struct Close { struct __res_state *state;~Close(){::res_nclose(state);} } close{&state};
    if(state.nscount<1||state.nscount>3)return fail(ENODATA);
    mine_resolver_config value{};
    value.retrans=state.retrans;value.retry=state.retry;value.count=state.nscount;value.ndots=state.ndots;value.id=state.id;
    // Common BIND bits share values; EDNS0 uses a different Darwin bit.
    constexpr unsigned long common=RES_INIT|RES_DEBUG|RES_USEVC|RES_IGNTC|RES_RECURSE|RES_DEFNAMES|RES_STAYOPEN|RES_DNSRCH|RES_NOALIASES|RES_ROTATE;
    value.options=state.options&common;
    if(state.options&RES_USE_EDNS0)value.options|=0x40000000ULL;
    for(int i=0;i<state.nscount;i++) {
        const sockaddr *address=nullptr;socklen_t size=0;
        if(state.nsaddr_list[i].sin_family==AF_INET){address=reinterpret_cast<const sockaddr *>(&state.nsaddr_list[i]);size=sizeof(sockaddr_in);}
        else if(state._u._ext.nsaddrs[i]&&state._u._ext.nsaddrs[i]->sin6_family==AF_INET6){address=reinterpret_cast<const sockaddr *>(state._u._ext.nsaddrs[i]);size=sizeof(sockaddr_in6);}
        else return fail(EAFNOSUPPORT);
        GuestAddress encoded{};uint32_t actual=0;int error=encode(address,size,encoded,actual);if(error)return fail(error);
        memcpy(value.servers[i],&encoded,actual);
    }
    std::memcpy(value.domain,state.defdname,strnlen(state.defdname,sizeof(value.domain)-1));
    for(unsigned i=0;i<6&&state.dnsrch[i];i++) {
        size_t n=strnlen(state.dnsrch[i],sizeof(value.search[i]));if(n>=sizeof(value.search[i]))return fail(EOVERFLOW);
        memcpy(value.search[i],state.dnsrch[i],n);
    }
    value.sort_count=std::min<unsigned>(state.nsort,10);
    for(int i=0;i<value.sort_count;i++){value.sort[i].address=state.sort_list[i].addr.s_addr;value.sort[i].mask=state.sort_list[i].mask;}
    *out=value;return 0;
}
#endif
int guest_socket(int family,int type,int protocol) { return createSocket(family,type,protocol); }
int guest_socketpair(int family,int type,int protocol,int descriptors[2]) { return createSocketPair(family,type,protocol,descriptors); }
int guest_bind(int fd,const SocketAddress *address,uint32_t length) { return inputAddress<::bind>(fd,address,length); }
int guest_connect(int fd,const SocketAddress *address,uint32_t length) { return inputAddress<::connect>(fd,address,length); }
int guest_accept(int fd,SocketAddress *address,uint32_t *length) { return outputAddress<::accept,true>(fd,address,length); }
int guest_getsockname(int fd,SocketAddress *address,uint32_t *length) { return outputAddress<::getsockname>(fd,address,length); }
int guest_getpeername(int fd,SocketAddress *address,uint32_t *length) { return outputAddress<::getpeername>(fd,address,length); }
int guest_listen(int fd,int backlog) { return listenSocket(fd,backlog); }
int guest_shutdown(int fd,int how) { return stopSocket(fd,how); }
ssize_t guest_sendmsg(int fd,const SocketMessage *message,int flags) { return sendMessage(fd,message,flags); }
ssize_t guest_recvmsg(int fd,SocketMessage *message,int flags) { return receiveMessage(fd,message,flags); }
ssize_t guest_sendto(int fd,const void *bytes,size_t size,int flags,const SocketAddress *to,uint32_t length) { return sendBytes(fd,bytes,size,flags,to,length); }
ssize_t guest_recvfrom(int fd,void *bytes,size_t size,int flags,SocketAddress *from,uint32_t *length) { return receiveBytes(fd,bytes,size,flags,from,length); }
int guest_setsockopt(int fd,int level,int option,const void *value,uint32_t size) { return setOption(fd,level,option,value,size); }
int guest_getaddrinfo(const char *host,const char *service,const SocketInfo *hints,SocketInfo **out) { return resolve(host,service,hints,out); }
void guest_freeaddrinfo(SocketInfo *info) { freeInfo(info); }
const char *guest_gai_strerror(int code) { return resolverMessage(code); }
int guest_getnameinfo(const SocketAddress *address,uint32_t length,char *host,uint32_t hostLength,char *service,uint32_t serviceLength,int flags) { return nameOf(address,length,host,hostLength,service,serviceLength,flags); }
const char *guest_inet_ntop(int family,const void *address,char *buffer,uint32_t length) { return addressText(family,address,buffer,length); }
int guest_inet_pton(int family, const char *text, void *address) {
    if (family != 2 && family != 30) return fail(EAFNOSUPPORT);
    return checked(inet_pton(nativeFamily(family), text, address));
}
uintptr_t socket_symbol(const std::string &name) {
#define ENTRY(symbol, address)                                                                     \
    if (name == "_mine_host_" #symbol)                                                             \
    return reinterpret_cast<uintptr_t>(address)
#if !defined(__OHOS__)
    ENTRY(resolver_snapshot, &resolverSnapshot);
#endif
    ENTRY(socket, &createSocket);
    ENTRY(socketpair, &createSocketPair);
    ENTRY(bind, &inputAddress<::bind>);
    ENTRY(connect, &inputAddress<::connect>);
    if (name == "_mine_host_accept")
        return reinterpret_cast<uintptr_t>(&outputAddress<::accept, true>);
    ENTRY(getsockname, &outputAddress<::getsockname>);
    ENTRY(getpeername, &outputAddress<::getpeername>);
    ENTRY(listen, &listenSocket);
    ENTRY(shutdown, &stopSocket);
    ENTRY(sendto, &sendBytes);
    ENTRY(sendmsg, &sendMessage);
    ENTRY(recvmsg, &receiveMessage);
    ENTRY(recvfrom, &receiveBytes);
    ENTRY(setsockopt, &setOption);
    ENTRY(inet_ntop, &addressText);
    ENTRY(getaddrinfo, &resolve);
    ENTRY(freeaddrinfo, &freeInfo);
    ENTRY(gai_strerror, &resolverMessage);
    ENTRY(getnameinfo, &nameOf);
#undef ENTRY
    return 0;
}
} // namespace mine
