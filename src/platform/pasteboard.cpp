// SPDX-License-Identifier: MIT
#include "../../sdk/include/mine/pasteboard_abi.h"
#include "../bridge/allocation.hpp"
#include "mine-data-control.h"
#include <algorithm>
#include <cerrno>
#include <cstring>
#include <cstdlib>
#include <fcntl.h>
#include <map>
#include <memory>
#include <mutex>
#include <poll.h>
#include <signal.h>
#include <string>
#include <thread>
#include <unistd.h>
#include <vector>
#include <wayland-client.h>
#ifdef __OHOS__
#include <sys/socket.h>
#include <sys/un.h>
#endif

namespace mine {
namespace {
using Bytes = std::vector<unsigned char>;
using Offer = ext_data_control_offer_v1;
using Device = ext_data_control_device_v1;
using Source = ext_data_control_source_v1;
using Manager = ext_data_control_manager_v1;
constexpr size_t maxBytes = 256u * 1024 * 1024;
wl_display *clipboardDisplay() {
#ifdef __OHOS__
    const char *path = std::getenv("MINE_WAYLAND_CLIPBOARD_SOCKET");
    sockaddr_un address{.sun_family = AF_UNIX};
    if (!path || path[0] != '/' || std::strlen(path) >= sizeof(address.sun_path)) return nullptr;
    std::strcpy(address.sun_path, path);
    const int descriptor = socket(AF_UNIX, SOCK_STREAM | SOCK_CLOEXEC, 0);
    if (descriptor < 0) return nullptr;
    if (connect(descriptor, reinterpret_cast<sockaddr *>(&address), sizeof(address))) {
        close(descriptor);
        return nullptr;
    }
    return wl_display_connect_to_fd(descriptor);
#else
    return wl_display_connect(nullptr);
#endif
}
struct Connection {
    wl_display *display = clipboardDisplay();
    wl_registry *registry = display ? wl_display_get_registry(display) : nullptr;
    wl_seat *seat = nullptr;
    Manager *manager = nullptr;
    Device *device = nullptr;
    std::map<Offer *, std::vector<std::string>> offers;
    Offer *selection = nullptr;
    int64_t generation = 0;
    bool finished = false;
    ~Connection() {
        for (auto &[offer, names] : offers)
            ext_data_control_offer_v1_destroy(offer);
        if (device)
            ext_data_control_device_v1_destroy(device);
        if (seat)
            wl_seat_destroy(seat);
        if (manager)
            ext_data_control_manager_v1_destroy(manager);
        if (registry)
            wl_registry_destroy(registry);
        if (display)
            wl_display_disconnect(display);
    }
    void forget(Offer *offer) {
        if (offer && offers.erase(offer))
            ext_data_control_offer_v1_destroy(offer);
    }
    bool open();
};
const wl_registry_listener globals = {
    [](void *p, wl_registry *r, uint32_t id, const char *name, uint32_t) {
        auto &c = *static_cast<Connection *>(p);
        if (!strcmp(name, wl_seat_interface.name) && !c.seat)
            c.seat = static_cast<wl_seat *>(wl_registry_bind(r, id, &wl_seat_interface, 1));
        if (!strcmp(name, ext_data_control_manager_v1_interface.name) && !c.manager)
            c.manager = static_cast<Manager *>(
                wl_registry_bind(r, id, &ext_data_control_manager_v1_interface, 1));
    },
    [](void *, wl_registry *, uint32_t) {}};
const ext_data_control_offer_v1_listener mimeOffer = {[](void *p, Offer *offer, const char *mime) {
    static_cast<Connection *>(p)->offers[offer].emplace_back(mime);
}};
const ext_data_control_device_v1_listener events = {
    .data_offer =
        [](void *p, Device *, Offer *offer) {
            static_cast<Connection *>(p)->offers.try_emplace(offer);
            ext_data_control_offer_v1_add_listener(offer, &mimeOffer, p);
        },
    .selection =
        [](void *p, Device *, Offer *offer) {
            auto &c = *static_cast<Connection *>(p);
            c.forget(c.selection);
            c.selection = offer;
            ++c.generation;
        },
    .finished = [](void *p, Device *) { static_cast<Connection *>(p)->finished = true; },
    .primary_selection = [](void *p, Device *,
                            Offer *offer) { static_cast<Connection *>(p)->forget(offer); }};
bool Connection::open() {
    if (!registry || wl_registry_add_listener(registry, &globals, this) ||
        wl_display_roundtrip(display) < 0 || !seat || !manager)
        return false;
    device = ext_data_control_manager_v1_get_data_device(manager, seat);
    return device && !ext_data_control_device_v1_add_listener(device, &events, this) &&
           wl_display_roundtrip(display) >= 0 && !finished;
}
// Never dispatch the AppKit window connection, or execute guest code, while
// another application is receiving our selection on its own schedule.
struct Publication {
    Connection connection;
    Source *source = nullptr;
    bool cancelled = false;
    std::map<std::string, std::shared_ptr<Bytes>> formats;
    ~Publication() {
        if (source)
            ext_data_control_source_v1_destroy(source);
    }
};
bool ready(int fd, short events) {
    pollfd p{fd, events, 0};
    int rc;
    do {
        rc = poll(&p, 1, 5000);
    } while (rc < 0 && errno == EINTR);
    return rc > 0 && !(p.revents & POLLNVAL);
}
void sendBytes(std::shared_ptr<Bytes> bytes, int fd) {
    sigset_t blocked;
    sigemptyset(&blocked);
    sigaddset(&blocked, SIGPIPE);
    pthread_sigmask(SIG_BLOCK, &blocked, nullptr);
    if (fcntl(fd, F_SETFL, fcntl(fd, F_GETFL) | O_NONBLOCK) >= 0) {
        size_t pos = 0;
        while (pos < bytes->size()) {
            ssize_t n = write(fd, bytes->data() + pos, bytes->size() - pos);
            if (n > 0) {
                pos += n;
                continue;
            }
            if (n < 0 && (errno == EINTR || (errno == EAGAIN && ready(fd, POLLOUT))))
                continue;
            break;
        }
    }
    close(fd);
}
const ext_data_control_source_v1_listener sourceEvents = {
    .send =
        [](void *p, Source *, const char *mime, int fd) {
            auto &formats = static_cast<Publication *>(p)->formats;
            auto it = formats.find(mime);
            if (it != formats.end()) {
                try {
                    std::thread(sendBytes, it->second, fd).detach();
                    return;
                } catch (...) {
                }
            }
            close(fd);
        },
    .cancelled = [](void *p, Source *) { static_cast<Publication *>(p)->cancelled = true; }};
std::mutex observerMutex;
std::unique_ptr<Connection> observer;
int64_t lastGeneration = 0;
Connection *observe() {
    if (observer && (wl_display_roundtrip(observer->display) < 0 || observer->finished)) {
        lastGeneration = observer->generation;
        observer.reset();
    }
    if (!observer) {
        auto next = std::make_unique<Connection>();
        next->generation = lastGeneration + 1;
        if (!next->open())
            return nullptr;
        observer = std::move(next);
    }
    return observer.get();
}
int64_t publish(const mine_clip_entry *entries, size_t count, int64_t expected) {
    try {
        std::lock_guard lock(observerMutex);
        auto *r = observe();
        if (!r || (expected >= 0 && expected != r->generation))
            return -1;
        if (!count) {
            ext_data_control_device_v1_set_selection(r->device, nullptr);
        } else {
            auto owner = std::make_shared<Publication>();
            if (!owner->connection.open())
                return -1;
            for (size_t i = 0; i < count; ++i) {
                const auto &e = entries[i];
                if (!e.mime || !*e.mime || e.length > maxBytes || (e.length && !e.data))
                    return -1;
                auto data = std::make_shared<Bytes>(e.length);
                if (e.length)
                    memcpy(data->data(), e.data, e.length);
                owner->formats[e.mime] = std::move(data);
            }
            auto &c = owner->connection;
            owner->source = ext_data_control_manager_v1_create_data_source(c.manager);
            ext_data_control_source_v1_add_listener(owner->source, &sourceEvents, owner.get());
            for (const auto &[mime, data] : owner->formats)
                ext_data_control_source_v1_offer(owner->source, mime.c_str());
            ext_data_control_device_v1_set_selection(c.device, owner->source);
            if (wl_display_roundtrip(c.display) < 0 || owner->cancelled)
                return -1;
            std::thread([owner] {
                while (!owner->cancelled && !owner->connection.finished &&
                       wl_display_dispatch(owner->connection.display) >= 0) {
                }
            }).detach();
        }
        return wl_display_roundtrip(r->display) >= 0 && !r->finished ? r->generation : -1;
    } catch (...) {
        return -1;
    }
}
int64_t receive(const char *mime, void **data, size_t *length) {
    if (!data || !length)
        return -1;
    *data = nullptr;
    *length = 0;
    int fd = -1;
    try {
        Bytes bytes;
        int64_t generation;
        {
            std::lock_guard lock(observerMutex);
            auto *c = observe();
            if (!c)
                return -1;
            generation = c->generation;
            if (c->selection) {
                auto &names = c->offers.at(c->selection);
                if (!mime) {
                    for (const auto &name : names)
                        bytes.insert(bytes.end(), name.c_str(), name.c_str() + name.size() + 1);
                } else if (std::find(names.begin(), names.end(), mime) != names.end()) {
                    int pipefd[2];
                    if (pipe2(pipefd, O_CLOEXEC) < 0)
                        return -1;
                    fd = pipefd[0];
                    ext_data_control_offer_v1_receive(c->selection, mime, pipefd[1]);
                    close(pipefd[1]);
                    if (wl_display_roundtrip(c->display) < 0) {
                        close(fd);
                        return -1;
                    }
                } else
                    return generation;
            } else if (mime)
                return generation;
        }
        if (fd >= 0) {
            unsigned char buffer[16384];
            for (;;) {
                if (!ready(fd, POLLIN)) {
                    close(fd);
                    return -1;
                }
                ssize_t n = read(fd, buffer, sizeof(buffer));
                if (n == 0)
                    break;
                if (n < 0 && errno == EINTR)
                    continue;
                if (n < 0 || size_t(n) > maxBytes - bytes.size()) {
                    close(fd);
                    return -1;
                }
                bytes.insert(bytes.end(), buffer, buffer + n);
            }
            close(fd);
            fd = -1;
        }
        *data = guest_malloc(std::max<size_t>(1, bytes.size()));
        if (!*data)
            return -1;
        if (!bytes.empty())
            memcpy(*data, bytes.data(), bytes.size());
        *length = bytes.size();
        return generation;
    } catch (...) {
        if (fd >= 0)
            close(fd);
        return -1;
    }
}
} // namespace
uintptr_t pasteboard_symbol(const std::string &s) {
    if (s == "_mine_host_clipboard_set")
        return reinterpret_cast<uintptr_t>(publish);
    if (s == "_mine_host_clipboard_read")
        return reinterpret_cast<uintptr_t>(receive);
    return 0;
}
} // namespace mine
