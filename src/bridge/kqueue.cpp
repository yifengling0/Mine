// SPDX-License-Identifier: MIT
#include "kqueue.hpp"
#include "ipc.hpp"
#ifndef __OHOS__
#include "../launcher/native_arena.h"
#endif
#include "../system/threads.hpp"
#include "../../sdk/include/sys/event.h"
#include <algorithm>
#include <array>
#include <atomic>
#include <cerrno>
#include <chrono>
#include <climits>
#include <cstddef>
#include <cstdio>
#include <fcntl.h>
#include <map>
#include <mutex>
#include <poll.h>
#include <sys/epoll.h>
#include <sys/eventfd.h>
#include <sys/ioctl.h>
#include <sys/inotify.h>
#include <sys/socket.h>
#include <sys/stat.h>
#include <sys/syscall.h>
#include <sys/timerfd.h>
#include <unordered_map>
#include <unistd.h>

namespace mine {
extern thread_local int guest_errno;
int darwin_errno(int);
namespace {
static_assert(sizeof(struct kevent) == 32 && alignof(struct kevent) == 4);
static_assert(sizeof(kevent64_s) == 48 && offsetof(kevent64_s, ext) == 32);
constexpr uint16_t controls = EV_ADD | EV_DELETE | EV_ENABLE | EV_DISABLE | EV_RECEIPT;
constexpr uint16_t behavior = EV_ONESHOT | EV_CLEAR | EV_DISPATCH;
constexpr unsigned callFlags = KEVENT_FLAG_IMMEDIATE | KEVENT_FLAG_ERROR_EVENTS;

int fail(int error) {
    guest_errno = darwin_errno(error);
    return -1;
}
struct Source {
    explicit Source(const kevent64_s &event) : event(event) {}
    ~Source() {
        if (fd >= 0) {
            if (event.filter == EVFILT_MACHPORT) ipc_close_receive_watch(fd);
            else ::close(fd);
        }
        if (vnodeEvents >= 0 && vnodeEvents != fd) ::close(vnodeEvents);
        if (vnodeFile >= 0) ::close(vnodeFile);
        if (vnodeLatch >= 0) ::close(vnodeLatch);
    }
    kevent64_s event;
    int fd = -1;
    uint64_t token = 0;
    uint32_t interest = EPOLLIN;
    bool enabled = false;
    int vnodeFile = -1, vnodeEvents = -1, vnodeLatch = -1;
    uint32_t vnodePending = 0;
    int vnodeError = 0;
    bool vnodeRevoked = false;
    struct stat vnodeLast{};
};
using Key = std::pair<uint64_t, int16_t>;
struct Queue {
    ~Queue() {
        if (wake >= 0) ::close(wake);
        if (fd >= 0) ::close(fd);
    }
    int fd = -1, wake = -1;
    size_t handles = 0;
    bool closed = false;
    bool fork_locked = false;
    uint64_t nextToken = 1;
    std::mutex mutex;
    std::map<Key, std::unique_ptr<Source>> sources;
    std::unordered_map<uint64_t, Source *> tokens;
};
std::mutex registryMutex;
std::unordered_map<int, std::shared_ptr<Queue>> queues;
std::atomic<bool> anyQueue = false;

std::shared_ptr<Queue> lookupQueue(int fd) {
    std::lock_guard lock(registryMutex);
    auto it = queues.find(fd);
    return it == queues.end() ? nullptr : it->second;
}
void setLastHandleClosed(Queue &queue) {
    std::lock_guard lock(queue.mutex);
    queue.closed = true;
    queue.tokens.clear();
    queue.sources.clear();
    uint64_t one = 1;
    while (::write(queue.wake, &one, sizeof(one)) < 0 && errno == EINTR) {}
}
void removeSource(Queue &queue, Source &source) {
    if (source.enabled) ::epoll_ctl(queue.fd, EPOLL_CTL_DEL, source.fd, nullptr);
    queue.tokens.erase(source.token);
    queue.sources.erase({source.event.ident, source.event.filter});
}
void removeDescriptorFilters(int fd) {
    for (const auto &[handle, queue] : queues) {
        std::lock_guard lock(queue->mutex);
        for (int16_t filter : {EVFILT_READ, EVFILT_WRITE, EVFILT_VNODE})
            if (auto source = queue->sources.find({uint64_t(fd), filter}); source != queue->sources.end())
                removeSource(*queue, *source->second);
    }
}
void closedDescriptor(int fd) {
    if (auto it = queues.find(fd); it != queues.end()) {
        auto queue = it->second;
        queues.erase(it);
        if (!--queue->handles) setLastHandleClosed(*queue);
    }
    anyQueue.store(!queues.empty(), std::memory_order_release);
}
int duplicateDescriptor(int fd, int target, int command) {
    std::lock_guard lock(registryMutex);
    auto it = queues.find(fd);
    auto queue = it == queues.end() ? nullptr : it->second;
#ifdef __OHOS__
    int result = command >= 0 ? ::fcntl(fd, command, target)
        : target == -1 ? ::dup(fd) : ::dup2(fd, target);
#else
    int result = command >= 0
        ? int(mine_native_bridge_syscall(SYS_fcntl, fd, command, target, 0, 0, 0))
        : target == -1
        ? int(mine_native_bridge_syscall(SYS_dup, fd, 0, 0, 0, 0, 0))
        : int(mine_native_bridge_syscall(SYS_dup2, fd, target, 0, 0, 0, 0));
#endif
    if (result < 0 || result == fd) return result;
    if (queue) ++queue->handles;
    removeDescriptorFilters(result);
    closedDescriptor(result);
    if (!queue) return result;
    try {
        queues.emplace(result, queue);
        anyQueue.store(true, std::memory_order_release);
    } catch (const std::bad_alloc &) {
        if (!--queue->handles) setLastHandleClosed(*queue);
        ::close(result);
        errno = ENOMEM;
        return -1;
    }
    return result;
}

int createQueue() {
    try {
        auto queue = std::make_shared<Queue>();
        queue->fd = ::epoll_create1(EPOLL_CLOEXEC);
        if (queue->fd < 0) return fail(errno);
        queue->wake = ::eventfd(0, EFD_CLOEXEC | EFD_NONBLOCK);
        if (queue->wake < 0) return fail(errno);
        epoll_event event{};
        event.events = EPOLLIN;
        if (::epoll_ctl(queue->fd, EPOLL_CTL_ADD, queue->wake, &event)) return fail(errno);
        std::lock_guard lock(registryMutex);
        int fd = ::fcntl(queue->fd, F_DUPFD_CLOEXEC, 0);
        if (fd < 0) return fail(errno);
        try {
            queues.emplace(fd, queue);
        } catch (const std::bad_alloc &) {
            ::close(fd);
            throw;
        }
        queue->handles = 1;
        anyQueue.store(true, std::memory_order_release);
        return fd;
    } catch (const std::bad_alloc &) { return fail(ENOMEM); }
}
int armTimer(Source &source) {
    uint32_t flags = source.event.fflags;
    constexpr uint32_t units = NOTE_SECONDS | NOTE_USECONDS | NOTE_NSECONDS;
    uint32_t unit = flags & units;
    if ((unit && (unit & (unit - 1))) || (flags & ~(units | NOTE_ABSOLUTE | NOTE_LEEWAY)))
        return EINVAL;
    bool absolute = flags & NOTE_ABSOLUTE;
    source.event.flags |= absolute ? EV_CLEAR | EV_ONESHOT : EV_CLEAR;
    source.fd = ::timerfd_create(absolute ? CLOCK_REALTIME : CLOCK_MONOTONIC,
                                 TFD_CLOEXEC | TFD_NONBLOCK);
    if (source.fd < 0) return errno;
    int64_t rate = unit == NOTE_SECONDS ? 1 : unit == NOTE_USECONDS ? 1000000
                 : unit == NOTE_NSECONDS ? 1000000000 : 1000;
    int64_t value = std::max<int64_t>(source.event.data, 0);
    itimerspec time{};
    time.it_value = {value / rate, (value % rate) * (1000000000 / rate)};
    if (!value) time.it_value.tv_nsec = 1;
    if (!(source.event.flags & EV_ONESHOT)) time.it_interval = time.it_value;
    return ::timerfd_settime(source.fd, absolute ? TFD_TIMER_ABSTIME : 0, &time, nullptr) ? errno : 0;
}
int openVnode(Source &source) {
    constexpr uint32_t supported = NOTE_DELETE | NOTE_WRITE | NOTE_EXTEND | NOTE_ATTRIB |
                                   NOTE_LINK | NOTE_RENAME | NOTE_REVOKE;
    if (source.event.ident > INT_MAX || (source.event.fflags & ~supported)) return EINVAL;
    source.vnodeFile = ::fcntl(int(source.event.ident), F_DUPFD_CLOEXEC, 0);
    if (source.vnodeFile < 0 || ::fstat(source.vnodeFile, &source.vnodeLast)) return errno;
    if (!S_ISREG(source.vnodeLast.st_mode) && !S_ISDIR(source.vnodeLast.st_mode)) return ENOTSUP;
    source.vnodeEvents = ::inotify_init1(IN_CLOEXEC | IN_NONBLOCK);
    if (source.vnodeEvents < 0) return errno;
    char path[64];
    std::snprintf(path, sizeof(path), "/proc/self/fd/%d", source.vnodeFile);
    uint32_t mask = IN_ATTRIB | IN_MOVE_SELF | IN_DELETE_SELF | IN_UNMOUNT;
    mask |= S_ISDIR(source.vnodeLast.st_mode)
        ? IN_CREATE | IN_DELETE | IN_MOVED_FROM | IN_MOVED_TO : IN_MODIFY;
    if (::inotify_add_watch(source.vnodeEvents, path, mask) < 0) return errno;
    if (source.event.flags & EV_CLEAR) {
        source.fd = source.vnodeEvents;
        return 0;
    }
    // Without EV_CLEAR, an observed vnode condition remains active after it
    // is read. Keep that state pollable, including through a guest poll(kq).
    // The usual EV_CLEAR watcher needs neither this latch nor the inner epoll.
    source.fd = ::epoll_create1(EPOLL_CLOEXEC);
    if (source.fd < 0) return errno;
    source.vnodeLatch = ::eventfd(0, EFD_CLOEXEC | EFD_NONBLOCK);
    if (source.vnodeLatch < 0) return errno;
    epoll_event event{};
    event.events = EPOLLIN;
    for (int descriptor : {source.vnodeEvents, source.vnodeLatch})
        if (::epoll_ctl(source.fd, EPOLL_CTL_ADD, descriptor, &event)) return errno;
    return 0;
}
uint32_t readVnode(Source &source) {
    uint32_t flags = 0;
    bool changed = false;
    alignas(inotify_event) std::array<unsigned char, 8192> bytes{};
    for (unsigned batch = 0; batch < 64; ++batch) {
        ssize_t count = ::read(source.vnodeEvents, bytes.data(), bytes.size());
        if (count < 0 && errno == EINTR) continue;
        if (count <= 0) break;
        changed = true;
        for (size_t offset = 0; offset < size_t(count);) {
            const auto *event = reinterpret_cast<const inotify_event *>(bytes.data() + offset);
            offset += sizeof(*event) + event->len;
            if (event->mask & IN_Q_OVERFLOW) source.vnodeError = ENOBUFS;
            if (event->len) {
                // Child content changes do not modify the directory vnode;
                // creating, removing or renaming its entries does.
                if (event->mask & (IN_CREATE | IN_DELETE | IN_MOVED_FROM | IN_MOVED_TO)) flags |= NOTE_WRITE;
                continue;
            }
            if (event->mask & IN_MODIFY) flags |= NOTE_WRITE;
            if (event->mask & IN_ATTRIB) flags |= NOTE_ATTRIB;
            if (event->mask & IN_MOVE_SELF) flags |= NOTE_RENAME;
            if (event->mask & IN_DELETE_SELF) flags |= NOTE_DELETE;
            if (event->mask & IN_UNMOUNT) {flags |= NOTE_REVOKE; source.vnodeRevoked = true;}
        }
    }
    if (!changed) return source.vnodePending;
    struct stat now{};
    if (!::fstat(source.vnodeFile, &now)) {
        if (S_ISREG(now.st_mode)) {
            if (now.st_size > source.vnodeLast.st_size) flags |= NOTE_EXTEND;
            if (now.st_size != source.vnodeLast.st_size) flags |= NOTE_WRITE;
        }
        if (now.st_nlink != source.vnodeLast.st_nlink) flags |= NOTE_LINK;
        // An open descriptor pins a removed inode, delaying IN_DELETE_SELF.
        // Its link transition still identifies deletion at unlink time.
        if (!now.st_nlink && source.vnodeLast.st_nlink) flags |= NOTE_DELETE;
        source.vnodeLast = now;
    }
    uint32_t previous = source.vnodePending;
    source.vnodePending |= flags & source.event.fflags;
    if (!previous && source.vnodePending && source.vnodeLatch >= 0) {
        uint64_t one = 1;
        while (::write(source.vnodeLatch, &one, sizeof(one)) < 0 && errno == EINTR) {}
    }
    return source.vnodePending;
}
int openSource(Source &source, bool checkedMachBuffer) {
    const auto &event = source.event;
    switch (event.filter) {
    case EVFILT_READ:
    case EVFILT_WRITE: {
        if (event.ident > INT_MAX || event.fflags) return EINVAL;
        struct stat st{};
        if (::fstat(int(event.ident), &st)) return errno;
        if (S_ISREG(st.st_mode) || S_ISDIR(st.st_mode)) return ENOTSUP;
        if (queues.contains(int(event.ident))) return ENOTSUP;
        source.fd = ::fcntl(int(event.ident), F_DUPFD_CLOEXEC, 0);
        source.interest = event.filter == EVFILT_READ ? EPOLLIN | EPOLLRDHUP : EPOLLOUT;
        break;
    }
    case EVFILT_TIMER:
        return armTimer(source);
    case EVFILT_VNODE:
        return openVnode(source);
    case EVFILT_MACHPORT:
        if (event.ident > UINT32_MAX || (event.fflags & ~(MACH_RCV_MSG | MACH_RCV_LARGE)) ||
            ((event.fflags & MACH_RCV_MSG) && (!event.ext[0] || !event.ext[1] || event.ext[1] > UINT32_MAX)))
            return EINVAL;
        if ((event.fflags & MACH_RCV_MSG) && !checkedMachBuffer) return EFAULT;
        source.fd = ipc_open_receive_watch(mach_port_t(event.ident));
        break;
    case EVFILT_PROC:
        if (event.ident > INT_MAX || !event.ident || event.fflags != NOTE_EXIT) return EINVAL;
        source.event.flags |= EV_ONESHOT | EV_CLEAR;
#ifdef __OHOS__
        source.fd = int(syscall(SYS_pidfd_open, int(event.ident), 0));
#else
        source.fd = int(mine_native_bridge_syscall(SYS_pidfd_open, int(event.ident), 0, 0, 0, 0, 0));
#endif
        break;
    default:
        return ENOTSUP;
    }
    return source.fd < 0 ? errno : 0;
}
int setEnabled(Queue &queue, Source &source, bool enabled) {
    if (enabled == source.enabled) return 0;
    epoll_event event{};
    event.events = source.interest;
    if ((source.event.flags & EV_CLEAR) &&
        (source.event.filter == EVFILT_READ || source.event.filter == EVFILT_WRITE ||
         (source.event.filter == EVFILT_MACHPORT && !(source.event.fflags & MACH_RCV_MSG))))
        event.events |= EPOLLET;
    event.data.u64 = source.token;
    if (::epoll_ctl(queue.fd, enabled ? EPOLL_CTL_ADD : EPOLL_CTL_DEL, source.fd, &event))
        return errno;
    source.enabled = enabled;
    return 0;
}
int changeSource(Queue &queue, const kevent64_s &event, std::unique_ptr<Source> incoming) {
    Key key{event.ident, event.filter};
    auto current = queue.sources.find(key);
    if (event.flags & EV_DELETE) {
        if (current == queue.sources.end()) return ENOENT;
        removeSource(queue, *current->second);
        return 0;
    }
    if (!(event.flags & EV_ADD)) {
        if (current == queue.sources.end()) return ENOENT;
        if (!(event.flags & (EV_ENABLE | EV_DISABLE))) return ENOTSUP;
        return setEnabled(queue, *current->second, !(event.flags & EV_DISABLE));
    }
    incoming->token = queue.nextToken++;
    auto *source = incoming.get();
    bool fresh = current == queue.sources.end();
    if (fresh) current = queue.sources.try_emplace(key).first;
    try {
        queue.tokens.emplace(source->token, source);
    } catch (const std::bad_alloc &) {
        if (fresh) queue.sources.erase(current);
        throw;
    }
    if (int error = setEnabled(queue, *source, !(event.flags & EV_DISABLE))) {
        queue.tokens.erase(source->token);
        if (fresh) queue.sources.erase(current);
        return error;
    }
    if (!fresh) {
        auto &old = *current->second;
        if (old.enabled) ::epoll_ctl(queue.fd, EPOLL_CTL_DEL, old.fd, nullptr);
        queue.tokens.erase(old.token);
    }
    current->second = std::move(incoming);
    return 0;
}
bool deliver(Queue &queue, Source &source, uint32_t ready, kevent64_s &event, bool translated) {
    event = source.event;
    bool eof = ready & (EPOLLHUP | EPOLLRDHUP | EPOLLERR);
    switch (event.filter) {
    case EVFILT_VNODE:
        event.fflags = readVnode(source);
        if (source.vnodeError) {
            event.flags |= EV_ERROR | EV_ONESHOT;
            event.data = darwin_errno(source.vnodeError);
            break;
        }
        // XNU reports a revoked vnode as EOF/one-shot even when NOTE_REVOKE
        // was not requested; only the returned fflags are subscription-masked.
        if (source.vnodeRevoked) event.flags |= EV_EOF | EV_ONESHOT;
        if (!event.fflags && !source.vnodeRevoked) return false;
        event.data = 0;
        if (source.event.flags & EV_CLEAR) source.vnodePending = 0;
        break;
    case EVFILT_MACHPORT:
        if (event.fflags & MACH_RCV_MSG) {
            mach_port_t name = MACH_PORT_NULL;
            size_t received = 0;
            auto result = ipc_try_receive(mach_port_t(event.ident), int(event.fflags),
                reinterpret_cast<mach_msg_header_t *>(event.ext[0]), mach_msg_size_t(event.ext[1]),
                &name, &received, translated);
            if (result == MACH_RCV_TIMED_OUT) return false;
            event.data = name;
            event.fflags = uint32_t(result);
            event.ext[1] = received;
            eof = result == MACH_RCV_PORT_DIED;
        } else {
            event.data = ipc_ready_port(mach_port_t(event.ident));
            if (!event.data && !eof) return false;
        }
        if (eof) event.flags |= EV_ONESHOT;
        break;
    case EVFILT_TIMER: {
        uint64_t count;
        ssize_t got;
        do { got = ::read(source.fd, &count, sizeof(count)); } while (got < 0 && errno == EINTR);
        if (got != sizeof(count)) return false;
        event.data = std::min<uint64_t>(count, INT64_MAX);
        event.fflags = 0;
        break;
    }
    case EVFILT_PROC:
        event.data = 0;
        eof = true;
        break;
    case EVFILT_READ: {
        int count = 0;
        if (::ioctl(source.fd, FIONREAD, &count)) count = 0;
        event.data = count;
        break;
    }
    case EVFILT_WRITE: {
        int capacity = ::fcntl(source.fd, F_GETPIPE_SZ);
        int used = 0;
        if (capacity >= 0 && !::ioctl(source.fd, FIONREAD, &used)) event.data = capacity - used;
        else if (!eof && ready & EPOLLOUT) {
            socklen_t length = sizeof(capacity);
            if (!::getsockopt(source.fd, SOL_SOCKET, SO_SNDBUF, &capacity, &length) &&
                !::ioctl(source.fd, TIOCOUTQ, &used)) event.data = std::max(0, capacity / 2 - used);
            else event.data = 0;
        }
        break;
    }
    }
    if (eof) event.flags |= EV_EOF;
    if (event.flags & EV_ONESHOT) removeSource(queue, source);
    else if (event.flags & EV_DISPATCH) setEnabled(queue, source, false);
    return true;
}

kevent64_s unpack(const kevent64_s &event) { return event; }
kevent64_s unpack(const struct kevent &event) {
    return {event.ident, event.filter, event.flags, event.fflags, event.data,
            reinterpret_cast<uintptr_t>(event.udata), {0, 0}};
}
void pack(kevent64_s &out, const kevent64_s &event) { out = event; }
void pack(struct kevent &out, const kevent64_s &event) {
    out = {event.ident, event.filter, event.flags, event.fflags, event.data,
           reinterpret_cast<void *>(event.udata)};
}
template <class Event>
int keventImpl(int fd, const Event *changes, int nchanges, Event *events, int nevents,
                unsigned flags, const timespec *timeout, int cancelFd = -1, bool translated = false,
                const uint8_t *checkedMachBuffers = nullptr) {
    if (nchanges < 0 || nevents < 0 || (flags & ~callFlags)) return fail(EINVAL);
    if ((nchanges && !changes) || (nevents && !events)) return fail(EFAULT);
    if (timeout && (timeout->tv_sec < 0 || timeout->tv_nsec < 0 || timeout->tv_nsec >= 1000000000))
        return fail(EINVAL);
    auto queue = lookupQueue(fd);
    if (!queue) return fail(EBADF);
    int written = 0;
    try {
        for (int i = 0; i < nchanges; ++i) {
            auto event = unpack(changes[i]);
            int error = 0;
            std::unique_ptr<Source> source;
            {
                std::lock_guard descriptors(registryMutex);
                auto handle = queues.find(fd);
                if (handle == queues.end() || handle->second != queue) return fail(EBADF);
                std::lock_guard lock(queue->mutex);
                if (queue->closed) return fail(EBADF);
                if (event.flags & ~(controls | behavior)) error = ENOTSUP;
                else if ((event.flags & EV_ADD) && !(event.flags & EV_DELETE)) {
                    source = std::make_unique<Source>(event);
                    source->event.flags &= behavior;
                    error = openSource(*source, !translated || (checkedMachBuffers && checkedMachBuffers[i]));
                }
                if (!error) error = changeSource(*queue, event, std::move(source));
            }
            if (error || (event.flags & EV_RECEIPT)) {
                if (written == nevents) return error ? fail(error) : written;
                event.flags = EV_ERROR;
                event.data = darwin_errno(error);
                pack(events[written++], event);
            }
        }
    } catch (const std::bad_alloc &) { return fail(ENOMEM); }
    if (!nevents || written || (flags & KEVENT_FLAG_ERROR_EVENTS)) return written;

    using Clock = std::chrono::steady_clock;
    bool immediate = (flags & KEVENT_FLAG_IMMEDIATE) || (timeout && !timeout->tv_sec && !timeout->tv_nsec);
    Clock::time_point deadline = Clock::time_point::max();
    if (timeout && !immediate) {
        auto now = Clock::now();
        auto maximum = std::chrono::duration_cast<std::chrono::seconds>(deadline - now).count();
        if (timeout->tv_sec < maximum)
            deadline = now + std::chrono::seconds(timeout->tv_sec) + std::chrono::nanoseconds(timeout->tv_nsec);
    }
    const sigset_t *waitMask = nullptr;
#ifndef __OHOS__
    sigset_t saved{}, wait{};
    int guarded = immediate ? 0 : thread_poll_wait_begin(&saved, &wait);
    if (guarded < 0) return fail(-guarded);
    struct WaitScope {
        bool active;
        const sigset_t *saved;
        ~WaitScope() { if (active) thread_poll_wait_end(saved); }
    } scope{guarded != 0, &saved};
    if (guarded) waitMask = &wait;
#endif
    std::array<epoll_event, 64> ready;
    int limit = std::min(nevents, int(ready.size()));
    for (;;) {
        auto epoch = thread_sampling_epoch();
        if (thread_cancel_pending()) return fail(EINTR);
        timespec remaining{};
        if (timeout && !immediate) {
            auto ns = std::chrono::duration_cast<std::chrono::nanoseconds>(deadline - Clock::now()).count();
            if (ns <= 0) immediate = true;
            else remaining = {ns / 1000000000, ns % 1000000000};
        }
        if (!immediate) {
            /* Poll the epoll descriptor using Mine's projected, cancellable signal wait.
             * Ready events remain in epoll until the subsequent nonblocking drain. */
            pollfd descriptors[] = {{queue->fd, POLLIN, 0}, {cancelFd, POLLIN, 0}};
            const timespec *pollTimeout = timeout ? &remaining : nullptr;
#ifdef __OHOS__
            // Deferred cancellation is a flag in the Harmony child. Bound
            // the wait so requests are picked up without signals to the guest.
            const timespec cancellationInterval{0, 100000000};
            if (!pollTimeout || remaining.tv_sec || remaining.tv_nsec > cancellationInterval.tv_nsec)
                pollTimeout = &cancellationInterval;
#endif
            int count = ::ppoll(descriptors, cancelFd < 0 ? 1 : 2, pollTimeout, waitMask);
            if (count < 0) {
                if (errno == EINTR && !thread_cancel_pending() && epoch != thread_sampling_epoch()) continue;
                return fail(errno);
            }
            if (!count) {
#ifdef __OHOS__
                if (!timeout || Clock::now() < deadline) continue;
#endif
                return 0;
            }
            if (descriptors[1].revents) return fail(EINTR);
        }
#ifdef __OHOS__
        int count = epoll_wait(queue->fd, ready.data(), limit, 0);
#else
        int count = int(mine_native_bridge_syscall(SYS_epoll_wait, queue->fd,
            reinterpret_cast<long>(ready.data()), limit, 0, 0, 0));
#endif
        if (count < 0) {
            if (errno == EINTR && !thread_cancel_pending() && epoch != thread_sampling_epoch()) continue;
            return fail(errno);
        }
        if (!count) {
            if (!immediate && timeout && Clock::now() < deadline) continue;
            return 0;
        }
        std::lock_guard lock(queue->mutex);
        if (queue->closed) return fail(EBADF);
        for (int i = 0; i < count; ++i) {
            auto it = queue->tokens.find(ready[i].data.u64);
            if (it == queue->tokens.end() || !it->second->enabled) continue;
            kevent64_s event{};
            if (deliver(*queue, *it->second, ready[i].events, event, translated)) pack(events[written++], event);
        }
        if (written || immediate) return written;
    }
}
int hostKevent(int fd, const struct kevent *changes, int nchanges, struct kevent *events,
               int nevents, const timespec *timeout) {
    return keventImpl(fd, changes, nchanges, events, nevents, 0, timeout);
}
int hostKevent64(int fd, const kevent64_s *changes, int nchanges, kevent64_s *events,
                 int nevents, unsigned flags, const timespec *timeout) {
    return keventImpl(fd, changes, nchanges, events, nevents, flags, timeout);
}
} // namespace

int kqueue_events(int fd, const struct kevent *changes, int nchanges, struct kevent *events,
                  int nevents, unsigned flags, const timespec *timeout, int cancelFd,
                  const uint8_t *checkedMachBuffers) {
    return keventImpl(fd, changes, nchanges, events, nevents, flags, timeout, cancelFd, true, checkedMachBuffers);
}
int kqueue_events64(int fd, const kevent64_s *changes, int nchanges, kevent64_s *events,
                    int nevents, unsigned flags, const timespec *timeout, int cancelFd,
                    const uint8_t *checkedMachBuffers) {
    return keventImpl(fd, changes, nchanges, events, nevents, flags, timeout, cancelFd, true, checkedMachBuffers);
}

int kqueue_close_fd(int fd) {
    const auto closeFD = [](int value) {
#ifdef __OHOS__
        return ::close(value);
#else
        return int(mine_native_bridge_syscall(SYS_close, value, 0, 0, 0, 0, 0));
#endif
    };
    if (!anyQueue.load(std::memory_order_acquire))
        return closeFD(fd);
    std::lock_guard lock(registryMutex);
    removeDescriptorFilters(fd);
    int result = closeFD(fd);
    int error = errno;
    if (!result || error == EINTR) closedDescriptor(fd);
    errno = error;
    return result;
}
int kqueue_dup_fd(int fd, int target) {
    return duplicateDescriptor(fd, target, -1);
}
int kqueue_fcntl_dup_fd(int fd, int command, int minimum) {
    return duplicateDescriptor(fd, minimum, command);
}
void kqueue_fork_prepare() {
    registryMutex.lock();
    for (auto &[handle, queue] : queues)
        if (!queue->fork_locked) {
            queue->mutex.lock();
            queue->fork_locked = true;
        }
}
void kqueue_fork_finish(bool child) {
    if (!child) {
        for (auto &[handle, queue] : queues)
            if (queue->fork_locked) {
                queue->fork_locked = false;
                queue->mutex.unlock();
            }
        registryMutex.unlock();
        return;
    }
    // Darwin drops kqueue handles on fork. Close the child's descriptor
    // copies without altering the parent's epoll filters or Mach watchers.
    for (auto &[handle, queue] : queues) {
        ::close(handle);
        if (queue->fd < 0)
            continue;
        ::close(queue->fd);
        ::close(queue->wake);
        queue->fd = queue->wake = -1;
        for (auto &[key, source] : queue->sources) {
            ::close(source->fd);
            if (source->vnodeEvents >= 0 && source->vnodeEvents != source->fd) ::close(source->vnodeEvents);
            if (source->vnodeFile >= 0) ::close(source->vnodeFile);
            if (source->vnodeLatch >= 0) ::close(source->vnodeLatch);
            source->fd = -1;
            source->vnodeEvents = source->vnodeFile = source->vnodeLatch = -1;
        }
        new (&queue->mutex) std::mutex;
    }
    queues.clear();
    anyQueue.store(false, std::memory_order_release);
    new (&registryMutex) std::mutex;
}
uintptr_t kqueue_symbol(const std::string &name) {
    if (name == "_mine_host_kqueue") return reinterpret_cast<uintptr_t>(&createQueue);
    if (name == "_mine_host_kevent") return reinterpret_cast<uintptr_t>(&hostKevent);
    if (name == "_mine_host_kevent64") return reinterpret_cast<uintptr_t>(&hostKevent64);
    return 0;
}
} // namespace mine
