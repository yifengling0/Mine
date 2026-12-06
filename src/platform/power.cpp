// SPDX-License-Identifier: MIT
#include "../bridge/ipc.hpp"
#include "power_adapter.hpp"
#include "../../sdk/include/mine/power_abi.h"
#include "../../sdk/include/IOKit/IOReturn.h"
#include <algorithm>
#include <array>
#include <cerrno>
#include <climits>
#include <cstdio>
#include <deque>
#include <fcntl.h>
#include <filesystem>
#include <fstream>
#include <gio/gio.h>
#include <gio/gunixfdlist.h>
#include <memory>
#include <mutex>
#include <linux/netlink.h>
#include <string>
#include <string_view>
#include <sys/eventfd.h>
#include <sys/socket.h>
#include <unistd.h>
#include <vector>
namespace mine {
extern thread_local int guest_errno;
int darwin_errno(int);
namespace {
char powerDomain;
char sleepConnectionDomain, sleepNotifierDomain;
constexpr const char *screenService="org.freedesktop.ScreenSaver", *screenPath="/org/freedesktop/ScreenSaver";
constexpr const char *loginService="org.freedesktop.login1", *loginPath="/org/freedesktop/login1";
constexpr const char *loginManager = "org.freedesktop.login1.Manager";
int failure(GError *error) {
    int result=kIOReturnNoResources;
    if(error && (g_error_matches(error,G_DBUS_ERROR,G_DBUS_ERROR_SERVICE_UNKNOWN) ||
                 g_error_matches(error,G_DBUS_ERROR,G_DBUS_ERROR_NAME_HAS_NO_OWNER) ||
                 g_error_matches(error,G_DBUS_ERROR,G_DBUS_ERROR_UNKNOWN_METHOD)))result=kIOReturnUnsupported;
    g_clear_error(&error);
    return result;
}
struct Assertion {
    std::mutex mutex;
    GDBusConnection *bus=nullptr;
    std::string owner;
    uint32_t cookie=0;
    int fd=-1;
    bool screensaver=false, activity=false;
    int release() {
        if(screensaver) {
            GError *error=nullptr;
            GVariant *reply=g_dbus_connection_call_sync(bus,owner.c_str(),screenPath,screenService,
                "UnInhibit",g_variant_new("(u)",cookie),G_VARIANT_TYPE("()"),
                G_DBUS_CALL_FLAGS_NO_AUTO_START,1000,nullptr,&error);
            // A vanished unique owner has already lost its inhibitors.
            if(!reply && !g_error_matches(error,G_DBUS_ERROR,G_DBUS_ERROR_NAME_HAS_NO_OWNER))return failure(error);
            if(reply)g_variant_unref(reply);
            g_clear_error(&error);screensaver=false;
        }
        if(fd>=0){close(fd);fd=-1;}
        return kIOReturnSuccess;
    }
    ~Assertion(){release();if(bus)g_object_unref(bus);}
};
std::shared_ptr<Assertion> assertion(uint32_t id) {
    return std::static_pointer_cast<Assertion>(ipc_owner(id,&powerDomain));
}
int connect(Assertion &a,bool display) {
    GError *error=nullptr;
    a.bus=g_bus_get_sync(display ? G_BUS_TYPE_SESSION : G_BUS_TYPE_SYSTEM,nullptr,&error);
    if(!a.bus){g_clear_error(&error);return kIOReturnNoDevice;}
    GVariant *reply=g_dbus_connection_call_sync(a.bus,"org.freedesktop.DBus","/org/freedesktop/DBus",
        "org.freedesktop.DBus","GetNameOwner",g_variant_new("(s)",display ? screenService : loginService),
        G_VARIANT_TYPE("(s)"),G_DBUS_CALL_FLAGS_NO_AUTO_START,1000,nullptr,&error);
    if(!reply)return failure(error);
    const char *owner=nullptr;g_variant_get(reply,"(&s)",&owner);a.owner=owner;g_variant_unref(reply);
    return kIOReturnSuccess;
}
int create(uint32_t kind,uint32_t level,const char *reason,uint32_t *out) {
    if(!out)return kIOReturnBadArgument;
    *out=0;
    if(!reason || kind<MINE_POWER_DISPLAY || kind>MINE_POWER_SLEEP || (level && level!=255))return kIOReturnBadArgument;
    try {
        auto a=std::make_shared<Assertion>();
        if(level) {
            int result=connect(*a,kind==MINE_POWER_DISPLAY);if(result)return result;
            GError *error=nullptr;
            if(kind==MINE_POWER_DISPLAY) {
                GVariant *reply=g_dbus_connection_call_sync(a->bus,a->owner.c_str(),screenPath,screenService,
                    "Inhibit",g_variant_new("(ss)","Mine macOS application",reason),G_VARIANT_TYPE("(u)"),
                    G_DBUS_CALL_FLAGS_NO_AUTO_START,1000,nullptr,&error);
                if(!reply)return failure(error);
                g_variant_get(reply,"(u)",&a->cookie);g_variant_unref(reply);a->screensaver=true;
            } else {
                GUnixFDList *fds=nullptr;
                GVariant *reply=g_dbus_connection_call_with_unix_fd_list_sync(a->bus,a->owner.c_str(),loginPath,
                    "org.freedesktop.login1.Manager","Inhibit",
                    g_variant_new("(ssss)",kind==MINE_POWER_IDLE ? "idle" : "sleep","Mine macOS application",reason,"block"),
                    G_VARIANT_TYPE("(h)"),G_DBUS_CALL_FLAGS_NO_AUTO_START,1000,nullptr,&fds,nullptr,&error);
                if(!reply){if(fds)g_object_unref(fds);return failure(error);}
                int index=-1;g_variant_get(reply,"(h)",&index);g_variant_unref(reply);
                if(fds){a->fd=g_unix_fd_list_get(fds,index,&error);g_object_unref(fds);}
                if(a->fd<0)return failure(error);
            }
        }
        *out=ipc_reference(&powerDomain,a);
        return *out ? kIOReturnSuccess : kIOReturnNoResources;
    }catch(const std::bad_alloc &){return kIOReturnNoMemory;}
}
int release(uint32_t id) {
    auto a=assertion(id);if(!a)return kIOReturnBadArgument;
    std::lock_guard lock(a->mutex);
    int result=a->release();
    return result ? result : ipc_drop_send(id);
}
int activity(const char *reason,int32_t user,uint32_t *inout) {
    if(!reason || !inout || (user!=0 && user!=1))return kIOReturnBadArgument;
    if(user==1)return kIOReturnUnsupported;
    try {
        auto a=*inout ? assertion(*inout) : std::make_shared<Assertion>();
        if(!a || (*inout && !a->activity))return kIOReturnBadArgument;
        std::lock_guard lock(a->mutex);
        if(!a->bus){int result=connect(*a,true);if(result)return result;}
        GError *error=nullptr;
        GVariant *reply=g_dbus_connection_call_sync(a->bus,a->owner.c_str(),screenPath,screenService,
            "SimulateUserActivity",g_variant_new("()"),G_VARIANT_TYPE("()"),
            G_DBUS_CALL_FLAGS_NO_AUTO_START,1000,nullptr,&error);
        if(!reply)return failure(error);
        g_variant_unref(reply);a->activity=true;
        if(!*inout)*inout=ipc_reference(&powerDomain,a);
        return *inout ? kIOReturnSuccess : kIOReturnNoResources;
    }catch(const std::bad_alloc &){return kIOReturnNoMemory;}
}
struct Reading {
    mine_power_source source{};
    double remaining = -1;
};
std::string readLine(const std::filesystem::path &path) {
    std::ifstream stream(path);
    std::string value;
    std::getline(stream, value);
    return value;
}
long long readNumber(const std::filesystem::path &path) {
    std::ifstream stream(path);
    long long value;
    return stream >> value ? value : -1;
}
int32_t minutes(double seconds) {
    return seconds < 0 ? -1 : int32_t(std::min(seconds / 60, double(INT_MAX)));
}
std::vector<Reading> powerReadings() {
    namespace fs = std::filesystem;
    std::error_code error;
    fs::directory_iterator iter("/sys/class/power_supply", error);
    if (error && error != std::errc::no_such_file_or_directory) throw fs::filesystem_error("power_supply", error);
    std::vector<Reading> readings;
    bool externalPower = false;
    for (const auto &entry : iter) {
        const auto &path = entry.path();
        const std::string type = readLine(path / "type");
        if (readLine(path / "scope") == "Device") continue;
        if (type != "Battery" && type != "UPS") {
            if (readNumber(path / "online") > 0) externalPower = true;
            continue;
        }
        Reading value;
        auto &source = value.source;
        source.type = type == "Battery" ? MINE_POWER_SOURCE_BATTERY : MINE_POWER_SOURCE_UPS;
        std::string name = readLine(path / "model_name");
        if (name.empty()) name = path.filename().string();
        std::snprintf(source.name, sizeof(source.name), "%s", name.c_str());
        if (readNumber(path / "present") != 0) source.flags |= MINE_POWER_SOURCE_PRESENT;
        std::string status = readLine(path / "status");
        if (status == "Charging") source.flags |= MINE_POWER_SOURCE_CHARGING;
        if (status == "Charging" || status == "Full" || status == "Not charging")
            source.flags |= MINE_POWER_SOURCE_AC;
        auto capacity = readNumber(path / "capacity");
        source.capacity = capacity >= 0 && capacity <= 100 ? int32_t(capacity) : -1;
        auto voltage = readNumber(path / "voltage_now");
        source.voltage_mv = voltage >= 0 && voltage / 1000 <= INT_MAX ? int32_t(voltage / 1000) : -1;
        auto level = readNumber(path / "energy_now"), full = readNumber(path / "energy_full");
        auto rate = readNumber(path / "power_now");
        if (level < 0 || rate <= 0) {
            level = readNumber(path / "charge_now");
            full = readNumber(path / "charge_full");
            rate = readNumber(path / "current_now");
        }
        double toEmpty = double(readNumber(path / "time_to_empty_now"));
        if (toEmpty < 0 && level >= 0 && rate > 0) toEmpty = 3600.0 * double(level) / double(rate);
        double toFull = double(readNumber(path / "time_to_full_now"));
        if (toFull < 0 && level >= 0 && full >= level && rate > 0)
            toFull = 3600.0 * double(full - level) / double(rate);
        source.empty_minutes = status == "Discharging" ? minutes(toEmpty) : -1;
        source.full_minutes = status == "Charging" ? minutes(toFull) : -1;
        if (status == "Discharging") value.remaining = toEmpty;
        readings.push_back(value);
    }
    if (externalPower)
        for (auto &item : readings)
            if (item.source.type == MINE_POWER_SOURCE_BATTERY) item.source.flags |= MINE_POWER_SOURCE_AC;
    return readings;
}
double timeRemaining() {
    try {
        double remaining = -2;
        for (const auto &reading : powerReadings()) {
            int flags = reading.source.flags;
            if (!(flags & MINE_POWER_SOURCE_PRESENT) || (flags & MINE_POWER_SOURCE_AC)) continue;
            if (reading.remaining < 0) return -1;
            remaining = std::max(remaining, reading.remaining);
        }
        return remaining;
    } catch (const std::exception &) { return -1; }
}
int sources(mine_power_source *out, uint32_t capacity) {
    try {
        auto readings = powerReadings();
        if (readings.size() > INT_MAX) return -1;
        if (out && capacity >= readings.size())
            for (size_t i = 0; i < readings.size(); ++i) out[i] = readings[i].source;
        return int(readings.size());
    } catch (const std::exception &) { return -1; }
}
int watchOpen() {
    int fd = ::socket(AF_NETLINK, SOCK_DGRAM | SOCK_CLOEXEC | SOCK_NONBLOCK, NETLINK_KOBJECT_UEVENT);
    if (fd >= 0) {
        sockaddr_nl address{};
        address.nl_family = AF_NETLINK;
        address.nl_groups = 1;
        if (!::bind(fd, reinterpret_cast<sockaddr *>(&address), sizeof(address))) return fd;
        int error = errno;
        ::close(fd);
        errno = error;
    }
    guest_errno = darwin_errno(errno);
    return -1;
}
int watchDrain(int fd) {
    std::array<char, 8192> bytes;
    bool changed = false;
    for (;;) {
        sockaddr_nl sender{};
        socklen_t size = sizeof(sender);
        ssize_t length = ::recvfrom(fd, bytes.data(), bytes.size(), 0,
                                    reinterpret_cast<sockaddr *>(&sender), &size);
        if (length < 0) {
            if (errno == EINTR) continue;
            if (errno == EAGAIN) return changed;
            if (errno == ENOBUFS) return 1;
            return -1;
        }
        if (size != sizeof(sender) || sender.nl_pid) continue;
        std::string_view values(bytes.data(), length);
        while (!values.empty()) {
            auto end = values.find('\0');
            if (end == std::string_view::npos) break;
            if (values.substr(0, end) == "SUBSYSTEM=power_supply") { changed = true; break; }
            values.remove_prefix(end + 1);
        }
    }
}

struct SleepEvents {
    const std::string owner;
    const int event = eventfd(0, EFD_SEMAPHORE | EFD_NONBLOCK | EFD_CLOEXEC);
    std::mutex mutex;
    std::deque<mine_sleep_change> pending;
    int inhibitor = -1;
    uintptr_t acknowledgement = 0, nextToken = 0;
    bool running = true, sleeping = false;

    explicit SleepEvents(std::string service) : owner(std::move(service)) {}
    ~SleepEvents() {
        if (event >= 0) ::close(event);
        releaseDelay();
    }
    void releaseDelay() {
        if (inhibitor >= 0) ::close(inhibitor);
        inhibitor = -1;
        acknowledgement = 0;
    }
};
struct SleepRegistration {
    std::shared_ptr<SleepEvents> events;
    GDBusConnection *bus = nullptr;
    std::string match;
    guint filter = 0;
    bool matched = false;
    ~SleepRegistration() { stop(); if (bus) g_object_unref(bus); }
    void stop() {
        if (!events) return;
        {
            std::lock_guard lock(events->mutex);
            if (!events->running) return;
            events->running = false;
            events->releaseDelay();
            events->pending.clear();
        }
        if (filter) g_dbus_connection_remove_filter(bus, filter);
        if (matched) g_dbus_connection_call(bus, "org.freedesktop.DBus", "/org/freedesktop/DBus",
            "org.freedesktop.DBus", "RemoveMatch", g_variant_new("(s)", match.c_str()), nullptr,
            G_DBUS_CALL_FLAGS_NO_AUTO_START, 1000, nullptr, nullptr, nullptr);
    }
};

void acquireDelay(GDBusConnection *bus, SleepEvents &events) {
    {
        std::lock_guard lock(events.mutex);
        if (!events.running || events.sleeping || events.inhibitor >= 0) return;
    }
    GUnixFDList *fds = nullptr;
    GVariant *reply = g_dbus_connection_call_with_unix_fd_list_sync(bus, events.owner.c_str(),
        loginPath, loginManager, "Inhibit", g_variant_new("(ssss)", "sleep", "Mine macOS application",
        "Deliver power notifications", "delay"), G_VARIANT_TYPE("(h)"),
        G_DBUS_CALL_FLAGS_NO_AUTO_START, 1000, nullptr, &fds, nullptr, nullptr);
    int fd = -1;
    if (reply) {
        int index;
        g_variant_get(reply, "(h)", &index);
        if (fds) fd = g_unix_fd_list_get(fds, index, nullptr);
        g_variant_unref(reply);
    }
    if (fds) g_object_unref(fds);
    if (fd < 0) return;
    std::lock_guard lock(events.mutex);
    if (events.running && events.inhibitor < 0 && !events.sleeping) events.inhibitor = fd;
    else ::close(fd);
}

GDBusMessage *sleepSignal(GDBusConnection *, GDBusMessage *message, gboolean incoming, gpointer data) {
    auto &events = **static_cast<std::shared_ptr<SleepEvents> *>(data);
    if (!incoming || g_dbus_message_get_message_type(message) != G_DBUS_MESSAGE_TYPE_SIGNAL ||
        g_strcmp0(g_dbus_message_get_sender(message), events.owner.c_str()) ||
        g_strcmp0(g_dbus_message_get_path(message), loginPath) ||
        g_strcmp0(g_dbus_message_get_interface(message), loginManager) ||
        g_strcmp0(g_dbus_message_get_member(message), "PrepareForSleep")) return message;
    auto *body = g_dbus_message_get_body(message);
    if (!body || !g_variant_is_of_type(body, G_VARIANT_TYPE("(b)"))) return message;
    gboolean sleeping;
    g_variant_get(body, "(b)", &sleeping);
    std::lock_guard lock(events.mutex);
    if (!events.running) return message;
    events.sleeping = sleeping;
    if (!sleeping) events.releaseDelay();
    uintptr_t token = sleeping ? ++events.nextToken : 0;
    try {
        events.pending.push_back({sleeping ? MINE_SLEEP_PREPARING : MINE_SLEEP_RESUMED, token});
    } catch (const std::bad_alloc &) {
        if (sleeping) events.releaseDelay();
        return message;
    }
    if (sleeping) events.acknowledgement = token;
    uint64_t one = 1;
    while (::write(events.event, &one, sizeof(one)) < 0 && errno == EINTR) {}
    return message;
}
int32_t sleepOpen(uint32_t *connection, uint32_t *notifier, int *fd) {
    if (!connection || !notifier || !fd) return kIOReturnBadArgument;
    *connection = *notifier = 0;
    *fd = -1;
    try {
        Assertion service;
        int error = connect(service, false);
        if (error) return error;
        if (!g_dbus_is_unique_name(service.owner.c_str())) return kIOReturnNoDevice;
        auto registration = std::make_shared<SleepRegistration>();
        registration->events = std::make_shared<SleepEvents>(service.owner);
        if (registration->events->event < 0) return kIOReturnNoResources;
        registration->bus = G_DBUS_CONNECTION(g_object_ref(service.bus));
        auto *context = new std::shared_ptr<SleepEvents>(registration->events);
        registration->filter = g_dbus_connection_add_filter(service.bus, sleepSignal, context,
            [](gpointer pointer) { delete static_cast<std::shared_ptr<SleepEvents> *>(pointer); });
        // Add the bus match synchronously before returning the notification port.
        registration->match = "type='signal',sender='" + service.owner + "',path='" + loginPath +
            "',interface='" + loginManager + "',member='PrepareForSleep'";
        GVariant *reply = g_dbus_connection_call_sync(service.bus, "org.freedesktop.DBus",
            "/org/freedesktop/DBus", "org.freedesktop.DBus", "AddMatch", g_variant_new("(s)", registration->match.c_str()),
            G_VARIANT_TYPE_UNIT, G_DBUS_CALL_FLAGS_NO_AUTO_START, 1000, nullptr, nullptr);
        if (!reply) return kIOReturnNoResources;
        g_variant_unref(reply);
        registration->matched = true;
        acquireDelay(service.bus, *registration->events);
        int descriptor = fcntl(registration->events->event, F_DUPFD_CLOEXEC, 0);
        if (descriptor < 0) return kIOReturnNoResources;
        *connection = ipc_reference(&sleepConnectionDomain, registration);
        if (!*connection) {
            ::close(descriptor);
            return kIOReturnNoResources;
        }
        *notifier = ipc_reference(&sleepNotifierDomain, registration);
        if (!*notifier) {
            ::close(descriptor);
            ipc_drop_send(*connection);
            *connection = 0;
            return kIOReturnNoResources;
        }
        *fd = descriptor;
        return kIOReturnSuccess;
    } catch (const std::bad_alloc &) { return kIOReturnNoMemory; }
}
static std::shared_ptr<SleepRegistration> sleepNotifier(uint32_t notifier) {
    return std::static_pointer_cast<SleepRegistration>(ipc_owner(notifier, &sleepNotifierDomain));
}
int sleepRead(uint32_t notifier, mine_sleep_change *out) {
    auto registration = sleepNotifier(notifier);
    if (!registration || !out) return 0;
    auto &events = *registration->events;
    {
        std::lock_guard lock(events.mutex);
        if (!events.running || events.pending.empty()) return 0;
        uint64_t count;
        ssize_t bytes;
        do { bytes = ::read(events.event, &count, sizeof(count)); } while (bytes < 0 && errno == EINTR);
        if (bytes != sizeof(count)) return 0;
        *out = events.pending.front();
        events.pending.pop_front();
    }
    if (out->state == MINE_SLEEP_RESUMED) acquireDelay(registration->bus, events);
    return 1;
}
int32_t sleepDeregister(uint32_t notifier) {
    auto registration = sleepNotifier(notifier);
    if (!registration) return kIOReturnBadArgument;
    registration->stop();
    return ipc_drop_send(notifier);
}
int32_t sleepAcknowledge(uint32_t connection, uintptr_t token) {
    auto registration = std::static_pointer_cast<SleepRegistration>(ipc_owner(connection, &sleepConnectionDomain));
    if (!registration) return kIOReturnBadArgument;
    auto &events = *registration->events;
    std::lock_guard lock(events.mutex);
    if (!token || !events.running || events.acknowledgement != token) return kIOReturnBadArgument;
    events.releaseDelay();
    return kIOReturnSuccess;
}
} // namespace
uintptr_t power_symbol(const std::string &name) {
    if(name=="_mine_host_power_create")return reinterpret_cast<uintptr_t>(&create);
    if(name=="_mine_host_power_release")return reinterpret_cast<uintptr_t>(&release);
    if(name=="_mine_host_power_activity")return reinterpret_cast<uintptr_t>(&activity);
    if(name=="_mine_host_power_time_remaining")return reinterpret_cast<uintptr_t>(&timeRemaining);
    if(name=="_mine_host_power_sources")return reinterpret_cast<uintptr_t>(&sources);
    if(name=="_mine_host_power_external_adapter")return reinterpret_cast<uintptr_t>(&powerAdapterFromSysfs);
    if(name=="_mine_host_power_watch_open")return reinterpret_cast<uintptr_t>(&watchOpen);
    if(name=="_mine_host_power_watch_drain")return reinterpret_cast<uintptr_t>(&watchDrain);
    if(name=="_mine_host_power_sleep_open")return reinterpret_cast<uintptr_t>(&sleepOpen);
    if(name=="_mine_host_power_sleep_read")return reinterpret_cast<uintptr_t>(&sleepRead);
    if(name=="_mine_host_power_sleep_deregister")return reinterpret_cast<uintptr_t>(&sleepDeregister);
    if(name=="_mine_host_power_sleep_acknowledge")return reinterpret_cast<uintptr_t>(&sleepAcknowledge);
    return 0;
}
} // namespace mine
