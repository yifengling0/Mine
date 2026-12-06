// SPDX-License-Identifier: MIT
#include "wayland_clipboard.h"
#include "mine-data-control-server.h"

#include <algorithm>
#include <cstring>
#include <new>
#include <string>
#include <unistd.h>

namespace mine::ohos {
namespace {
void destroy(wl_client *, wl_resource *resource) { wl_resource_destroy(resource); }
}

struct WaylandClipboard::Source {
    WaylandClipboard &owner;
    wl_resource *resource;
    std::vector<std::string> formats;
    bool published = false;

    static void addFormat(wl_client *, wl_resource *resource, const char *format) {
        auto &source = *static_cast<Source *>(wl_resource_get_user_data(resource));
        if (source.published) {
            wl_resource_post_error(resource, EXT_DATA_CONTROL_SOURCE_V1_ERROR_INVALID_OFFER,
                                   "selection already published");
            return;
        }
        if (!format || !*format || std::strlen(format) > 255 || source.formats.size() >= 128 ||
            std::find(source.formats.begin(), source.formats.end(), format) != source.formats.end()) return;
        try { source.formats.emplace_back(format); }
        catch (const std::bad_alloc &) { wl_resource_post_no_memory(resource); }
    }
    static void close(wl_resource *resource) {
        auto *source = static_cast<Source *>(wl_resource_get_user_data(resource));
        if (source->owner.selection == source) {
            source->owner.selection = nullptr;
            ++source->owner.revision;
            for (auto *device : source->owner.devices) source->owner.notify(device);
        }
        delete source;
    }
};

struct WaylandClipboard::Offer {
    WaylandClipboard &owner;
    uint64_t revision;

    static void receive(wl_client *, wl_resource *resource, const char *format, int fd) {
        const auto &offer = *static_cast<Offer *>(wl_resource_get_user_data(resource));
        auto *selection = offer.owner.selection;
        if (selection && offer.owner.revision == offer.revision && format &&
            std::find(selection->formats.begin(), selection->formats.end(), format) != selection->formats.end())
            ext_data_control_source_v1_send_send(selection->resource, format, fd);
        close(fd);
    }
};

bool WaylandClipboard::bind(wl_display *display) {
    return wl_global_create(display, &ext_data_control_manager_v1_interface, 1, this, bindManager) != nullptr;
}

void WaylandClipboard::bindManager(wl_client *client, void *data, unsigned, unsigned id) {
    static const struct ext_data_control_manager_v1_interface manager {createSource, createDevice, destroy};
    auto *resource = wl_resource_create(client, &ext_data_control_manager_v1_interface, 1, id);
    if (!resource) { wl_client_post_no_memory(client); return; }
    wl_resource_set_implementation(resource, &manager, data, nullptr);
}

void WaylandClipboard::createSource(wl_client *client, wl_resource *manager, unsigned id) {
    static const struct ext_data_control_source_v1_interface implementation {Source::addFormat, destroy};
    auto *resource = wl_resource_create(client, &ext_data_control_source_v1_interface, 1, id);
    if (!resource) { wl_client_post_no_memory(client); return; }
    auto &owner = *static_cast<WaylandClipboard *>(wl_resource_get_user_data(manager));
    auto *source = new (std::nothrow) Source{owner, resource, {}, false};
    if (!source) { wl_resource_destroy(resource); wl_client_post_no_memory(client); return; }
    wl_resource_set_implementation(resource, &implementation, source, Source::close);
}

void WaylandClipboard::createDevice(wl_client *client, wl_resource *manager, unsigned id, wl_resource *) {
    static const struct ext_data_control_device_v1_interface implementation {setSelection, destroy, nullptr};
    auto *resource = wl_resource_create(client, &ext_data_control_device_v1_interface, 1, id);
    if (!resource) { wl_client_post_no_memory(client); return; }
    auto &owner = *static_cast<WaylandClipboard *>(wl_resource_get_user_data(manager));
    try { owner.devices.push_back(resource); }
    catch (const std::bad_alloc &) { wl_resource_destroy(resource); wl_client_post_no_memory(client); return; }
    wl_resource_set_implementation(resource, &implementation, &owner, removeDevice);
    owner.notify(resource);
}

void WaylandClipboard::removeDevice(wl_resource *resource) {
    auto &owner = *static_cast<WaylandClipboard *>(wl_resource_get_user_data(resource));
    std::erase(owner.devices, resource);
}

void WaylandClipboard::setSelection(wl_client *, wl_resource *device, wl_resource *resource) {
    auto &owner = *static_cast<WaylandClipboard *>(wl_resource_get_user_data(device));
    auto *source = resource ? static_cast<Source *>(wl_resource_get_user_data(resource)) : nullptr;
    if (source && source->published) {
        wl_resource_post_error(device, EXT_DATA_CONTROL_DEVICE_V1_ERROR_USED_SOURCE,
                               "data source already used");
        return;
    }
    if (source) source->published = true;
    owner.update(source);
}

void WaylandClipboard::update(Source *source) {
    if (selection) ext_data_control_source_v1_send_cancelled(selection->resource);
    selection = source;
    ++revision;
    for (auto *device : devices) notify(device);
}

void WaylandClipboard::notify(wl_resource *device) {
    if (!selection) { ext_data_control_device_v1_send_selection(device, nullptr); return; }
    static const struct ext_data_control_offer_v1_interface implementation {Offer::receive, destroy};
    auto *client = wl_resource_get_client(device);
    auto *resource = wl_resource_create(client, &ext_data_control_offer_v1_interface, 1, 0);
    if (!resource) { wl_client_post_no_memory(client); return; }
    auto *offer = new (std::nothrow) Offer{*this, revision};
    if (!offer) { wl_resource_destroy(resource); wl_client_post_no_memory(client); return; }
    wl_resource_set_implementation(resource, &implementation, offer, [](wl_resource *resource) {
        delete static_cast<Offer *>(wl_resource_get_user_data(resource));
    });
    ext_data_control_device_v1_send_data_offer(device, resource);
    for (const auto &format : selection->formats) ext_data_control_offer_v1_send_offer(resource, format.c_str());
    ext_data_control_device_v1_send_selection(device, resource);
}
}
