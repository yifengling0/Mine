// SPDX-License-Identifier: MIT
#pragma once

#include <cstdint>
#include <vector>

struct wl_display;
struct wl_client;
struct wl_resource;

namespace mine::ohos {
class WaylandClipboard {
public:
    bool bind(wl_display *display);

private:
    struct Source;
    struct Offer;
    static void bindManager(wl_client *, void *, unsigned, unsigned);
    static void createSource(wl_client *, wl_resource *, unsigned);
    static void createDevice(wl_client *, wl_resource *, unsigned, wl_resource *);
    static void setSelection(wl_client *, wl_resource *, wl_resource *);
    static void removeDevice(wl_resource *);
    void notify(wl_resource *device);
    void update(Source *source);

    std::vector<wl_resource *> devices;
    Source *selection = nullptr;
    uint64_t revision = 0;
};
}
