// SPDX-License-Identifier: MIT
#include "../../sdk/include/mine/display_abi.h"
#include "display_uuid.hpp"
#include "iokit.hpp"
#include "window_gl.hpp"
#include "mine-xdg-output-client.h"
#include <algorithm>
#include <array>
#include <cstring>
#include <cstdio>
#include <map>
#include <memory>
#include <mutex>
#include <poll.h>
#include <optional>
#include <string>
#include <filesystem>
#include <fstream>
#include <cmath>
#include <vector>
#ifdef MINE_DRM_DISPLAY
#include <fcntl.h>
#include <unistd.h>
#include <xf86drmMode.h>
#endif
#include <wayland-client.h>

namespace mine {
namespace {
struct Timing {
    int width, height, hz;
    uint32_t flags;
    bool interlaced = false, native = false;
};
struct Output {
    mine_display_info info{};
    wl_output *native = nullptr;
    zxdg_output_v1 *logical = nullptr;
    int mode_width = 0, mode_height = 0, scale = 1, transform = 0, subpixel = WL_OUTPUT_SUBPIXEL_UNKNOWN;
    int width_mm = 0, height_mm = 0;
    std::vector<Timing> timings;
    std::string connector;
    ~Output() {
        if (logical)
            zxdg_output_v1_destroy(logical);
        if (native)
            wl_output_destroy(native);
    }
};
void rememberMode(Output &output, Timing timing) {
    if (timing.width <= 0 || timing.height <= 0) return;
    for (auto &known : output.timings) {
        if (known.width == timing.width && known.height == timing.height &&
            known.hz == timing.hz && known.interlaced == timing.interlaced) {
            known.flags |= timing.flags;
            known.native |= timing.native;
            return;
        }
    }
    output.timings.push_back(timing);
}
struct Snapshot {
    wl_display *display = wl_display_connect(nullptr);
    wl_registry *registry = display ? wl_display_get_registry(display) : nullptr;
    zxdg_output_manager_v1 *logical = nullptr;
    std::map<uint32_t, Output> outputs;
    ~Snapshot() {
        outputs.clear();
        if (logical)
            zxdg_output_manager_v1_destroy(logical);
        if (registry)
            wl_registry_destroy(registry);
        if (display)
            wl_display_disconnect(display);
    }
};
const wl_output_listener modes = {
    .geometry =
        [](void *p, wl_output *, int32_t x, int32_t y, int32_t mmw, int32_t mmh, int32_t subpixel, const char *make,
           const char *model, int32_t transform) {
            auto &o = *static_cast<Output *>(p);
            o.info.x = x;
            o.info.y = y;
            o.transform = transform;
            o.subpixel = subpixel;
            o.width_mm = std::max(0, mmw);
            o.height_mm = std::max(0, mmh);
            std::snprintf(o.info.name,sizeof(o.info.name),"%s %s",make,model);
        },
    .mode =
        [](void *p, wl_output *, uint32_t flags, int32_t w, int32_t h, int32_t hz) {
            auto &o = *static_cast<Output *>(p);
            rememberMode(o, {w, h, hz, flags});
            if (flags & WL_OUTPUT_MODE_CURRENT) {
                for (auto &mode : o.timings)
                    if (mode.width != w || mode.height != h || mode.hz != hz)
                        mode.flags &= ~WL_OUTPUT_MODE_CURRENT;
                o.mode_width = w;
                o.mode_height = h;
                o.info.refresh_millihz = hz;
            }
        },
    .done = [](void *, wl_output *) {},
    .scale = [](void *p, wl_output *,
                int32_t scale) { static_cast<Output *>(p)->scale = std::max(1, scale); },
    .name = [](void *p,wl_output *,const char *name){ auto &o=*static_cast<Output *>(p);o.connector=name;std::snprintf(o.info.name,sizeof(o.info.name),"%s",name); },
    .description = [](void *p,wl_output *,const char *desc){ auto &i=static_cast<Output *>(p)->info; std::snprintf(i.name,sizeof(i.name),"%s",desc); }};
const zxdg_output_v1_listener geometry = {.logical_position =
                                              [](void *p, zxdg_output_v1 *, int32_t x, int32_t y) {
                                                  auto &i = static_cast<Output *>(p)->info;
                                                  i.x = x;
                                                  i.y = y;
                                              },
                                          .logical_size =
                                              [](void *p, zxdg_output_v1 *, int32_t w, int32_t h) {
                                                  auto &i = static_cast<Output *>(p)->info;
                                                  i.width = w;
                                                  i.height = h;
                                              },
                                          .done = [](void *, zxdg_output_v1 *) {},
                                          .name = [](void *p, zxdg_output_v1 *, const char *name) {
                                              auto &output = *static_cast<Output *>(p);
                                              if (output.connector.empty()) output.connector = name;
                                          },
                                          .description = [](void *, zxdg_output_v1 *, const char *) {}};
const wl_registry_listener globals = {
    .global =
        [](void *p, wl_registry *reg, uint32_t id, const char *type, uint32_t version) {
            auto &s = *static_cast<Snapshot *>(p);
            if (!strcmp(type, wl_output_interface.name)) {
                auto &o = s.outputs[id];
                o.info.id = id;
                o.native = static_cast<wl_output *>(
                    wl_registry_bind(reg, id, &wl_output_interface, std::min(version, 4u)));
                if (o.native)
                    wl_output_add_listener(o.native, &modes, &o);
            } else if (!strcmp(type, zxdg_output_manager_v1_interface.name)) {
                s.logical = static_cast<zxdg_output_manager_v1 *>(
                    wl_registry_bind(reg, id, &zxdg_output_manager_v1_interface, std::min(version, 2u)));
            }
        },
    .global_remove = [](void *p, wl_registry *,
                        uint32_t id) { static_cast<Snapshot *>(p)->outputs.erase(id); }};
std::filesystem::path connectorPath(const Output &o) {
    if (o.connector.empty()) return {};
    std::filesystem::path match;
    const std::string suffix = "-" + o.connector;
    std::error_code error;
    for (const auto &entry : std::filesystem::directory_iterator("/sys/class/drm", error)) {
        const std::string name = entry.path().filename().string();
        if (!name.starts_with("card") || !name.ends_with(suffix)) continue;
        std::string status;
        std::ifstream(entry.path() / "status") >> status;
        if (status != "connected") continue;
        if (!match.empty()) return {};
        match = entry.path();
    }
    return match;
}
using Edid = std::array<uint8_t, 128>;
bool readEdid(const std::filesystem::path &connector, Edid &edid) {
    if (connector.empty()) return false;
    std::ifstream input(connector / "edid", std::ios::binary);
    if (!input.read(reinterpret_cast<char *>(edid.data()), edid.size())) return false;
    static constexpr std::array<uint8_t, 8> header{0, 255, 255, 255, 255, 255, 255, 0};
    uint8_t checksum = 0;
    for (uint8_t byte : edid) checksum += byte;
    return !checksum && std::equal(header.begin(), header.end(), edid.begin());
}
bool builtin(const Output &o) {
    return o.connector.starts_with("eDP-") || o.connector.starts_with("LVDS-") ||
           o.connector.starts_with("DSI-");
}
#ifdef MINE_DRM_DISPLAY
void addDrmModes(Output &o, const std::filesystem::path &path) {
    unsigned id = 0;
    if (path.empty() || !(std::ifstream(path / "connector_id") >> id)) return;
    std::string card = path.filename().string();
    card.resize(card.find('-'));
    int fd = open(("/dev/dri/" + card).c_str(), O_RDONLY | O_CLOEXEC);
    if (fd < 0) return;
    // Read the existing mode list without probing or configuring the connector.
    drmModeConnector *connector = drmModeGetConnectorCurrent(fd, id);
    close(fd);
    if (!connector) return;
    if (connector->connection == DRM_MODE_CONNECTED) {
        if (!o.width_mm || !o.height_mm) {
            o.width_mm = connector->mmWidth;
            o.height_mm = connector->mmHeight;
        }
        for (int i = 0; i < connector->count_modes; ++i) {
            const auto &m = connector->modes[i];
            if (!m.htotal || !m.vtotal) continue;
            double rate = 1000000. * m.clock / m.htotal / m.vtotal;
            const bool interlaced = (m.flags & DRM_MODE_FLAG_INTERLACE) != 0;
            if (interlaced) rate *= 2;
            if (m.flags & DRM_MODE_FLAG_DBLSCAN) rate /= 2;
            if (m.vscan > 1) rate /= m.vscan;
            const bool preferred = (m.type & DRM_MODE_TYPE_PREFERRED) != 0;
            rememberMode(o, {m.hdisplay, m.vdisplay, static_cast<int>(std::lround(rate)),
                         preferred ? uint32_t(WL_OUTPUT_MODE_PREFERRED) : 0u,
                         interlaced, preferred && builtin(o)});
        }
    }
    drmModeFreeConnector(connector);
}
#endif
// Guest worker threads query independent connections without dispatching
// events on AppKit's main connection.
bool readOutputs(Snapshot &s) {
    if (!s.registry || wl_registry_add_listener(s.registry, &globals, &s) ||
        wl_display_roundtrip(s.display) < 0)
        return false;
    for (auto &[id, o] : s.outputs) {
        if (!o.native)
            return false;
        if (s.logical) {
            o.logical = zxdg_output_manager_v1_get_xdg_output(s.logical, o.native);
            if (!o.logical || zxdg_output_v1_add_listener(o.logical, &geometry, &o))
                return false;
        }
    }
    if (wl_display_roundtrip(s.display) < 0) return false;
    for (auto &[id, o] : s.outputs) {
        if (o.info.width <= 0 || o.info.height <= 0) {
            o.info.width = ((o.transform & 1) ? o.mode_height : o.mode_width) / o.scale;
            o.info.height = ((o.transform & 1) ? o.mode_width : o.mode_height) / o.scale;
        }
        o.info.scale=o.scale;
    }
    return true;
}
const Output *primaryOutput(const Snapshot &snapshot) {
    const Output *primary = nullptr;
    for (const auto &[id, o] : snapshot.outputs) {
        if (o.info.width > 0 && o.info.height > 0 &&
            (!primary || ((!o.info.x && !o.info.y) && (primary->info.x || primary->info.y))))
            primary = &o;
    }
    // Wayland has no primary designation. Use the first output at the desktop
    // origin, falling back to the first active output in registry order.
    return primary;
}
int visit(mine_display_visitor visitor, void *context) {
    // Keep the output subscriptions alive between queries. New registry, mode
    // or scale events make the private Wayland socket readable. Re-enumerate
    // then, so repeated geometry queries during layout need no round trips.
    static std::mutex lock;
    static std::shared_ptr<Snapshot> cached;
    std::shared_ptr<Snapshot> current;
    {
        std::lock_guard guard(lock);
        if (cached) {
            pollfd fd{wl_display_get_fd(cached->display), POLLIN, 0};
            if (poll(&fd, 1, 0) != 0) cached.reset();
        }
        if (!cached) {
            auto fresh = std::make_shared<Snapshot>();
            if (!readOutputs(*fresh)) return -1;
            cached = std::move(fresh);
        }
        current = cached;
    }
    // A visitor may issue another display query or install a callback.
    const Snapshot &s = *current;
    const auto *primary = primaryOutput(s);
    if (primary && visitor)
        visitor(&primary->info, context);
    for (auto &[id, o] : s.outputs)
        if (visitor && &o != primary && o.info.width > 0 && o.info.height > 0)
            visitor(&o.info, context);
    return 0;
}
std::optional<DisplayUuid> displayUuid(const Output &output) {
    // UUID v5 over the Wayland connector and the DRM EDID when available.
    std::string name = "mine:wayland-output:";
    if (output.connector.empty()) {
        name += "registry:" + std::to_string(output.info.id);
    } else {
        name += "connector:" + output.connector;
        Edid edid;
        if (readEdid(connectorPath(output), edid)) {
            name += '\0';
            name.append(reinterpret_cast<const char *>(edid.data()), edid.size());
        }
    }
    return displayUuidForName(name);
}
int copyDisplayUuid(uint32_t id, uint8_t *bytes) {
    if (!bytes) return -1;
    Snapshot snapshot;
    if (!readOutputs(snapshot)) return -1;
    const Output *output = nullptr;
    if (id) {
        auto found = snapshot.outputs.find(id);
        if (found != snapshot.outputs.end()) output = &found->second;
    } else {
        output = primaryOutput(snapshot);
    }
    if (!output || output->info.width <= 0 || output->info.height <= 0) return -1;
    const auto uuid = displayUuid(*output);
    if (!uuid) return -1;
    std::memcpy(bytes, uuid->data(), uuid->size());
    return 0;
}
uint32_t findDisplayUuid(const uint8_t *bytes) {
    if (!bytes) return 0;
    Snapshot snapshot;
    if (!readOutputs(snapshot)) return 0;
    for (const auto &[id, output] : snapshot.outputs) {
        if (output.info.width <= 0 || output.info.height <= 0) continue;
        const auto uuid = displayUuid(output);
        if (uuid && std::equal(uuid->begin(), uuid->end(), bytes)) return id;
    }
    return 0;
}
int currentMode(uint32_t id,mine_display_mode_info *out) {
    if (!out || !id) return -1;
    const auto size = out->struct_size;
    if (size != sizeof(*out) && size != MINE_DISPLAY_MODE_INFO_V1_SIZE) return -1;
    Snapshot s;
    if (!readOutputs(s)) return -1;
    auto it=s.outputs.find(id);
    if (it==s.outputs.end()) return -1;
    const Output &o=it->second;
    mine_display_mode_info result{};result.struct_size=size;result.id=id;
    result.pixel_width=(o.transform & 1)?o.mode_height:o.mode_width;
    result.pixel_height=(o.transform & 1)?o.mode_width:o.mode_height;
    if(!result.pixel_width||!result.pixel_height)return -1;
    result.refresh_millihz=o.info.refresh_millihz;
    result.builtin_known=!connectorPath(o).empty();
    result.builtin=result.builtin_known && builtin(o);
    // Wayland describes rotations counterclockwise. CoreGraphics uses
    // clockwise degrees, with the same rotation component for flipped modes.
    if (o.transform >= WL_OUTPUT_TRANSFORM_NORMAL && o.transform <= WL_OUTPUT_TRANSFORM_FLIPPED_270)
        result.clockwise_rotation_degrees = (4 - (o.transform % 4)) % 4 * 90;
    std::memcpy(out, &result, size);
    return 0;
}
int visitTimings(uint32_t id, mine_display_timing_visitor visitor, void *context) {
    if (!id || !visitor) return -1;
    Snapshot s;
    if (!readOutputs(s)) return -1;
    auto it = s.outputs.find(id);
    if (it == s.outputs.end()) return -1;
    auto &o = it->second;
    if (o.mode_width <= 0 || o.mode_height <= 0) return -1;
    const bool rotated = (o.transform & 1) != 0;
    const auto path = connectorPath(o);
#ifdef MINE_DRM_DISPLAY
    addDrmModes(o, path);
#endif
    const int activeWidth = rotated ? o.mode_height : o.mode_width;
    const int activeHeight = rotated ? o.mode_width : o.mode_height;
    for (const auto &m : o.timings) {
        mine_display_timing result{};
        result.pixel_width = rotated ? m.height : m.width;
        result.pixel_height = rotated ? m.width : m.height;
        result.logical_width = std::lround(double(result.pixel_width) * o.info.width / activeWidth);
        result.logical_height = std::lround(double(result.pixel_height) * o.info.height / activeHeight);
        result.refresh_millihz = m.hz;
        result.physical_width_mm = rotated ? o.height_mm : o.width_mm;
        result.physical_height_mm = rotated ? o.width_mm : o.height_mm;
        result.current = (m.flags & WL_OUTPUT_MODE_CURRENT) != 0;
        // IOGraphics valid, safe, default, interlaced, built-in and native mode flags.
        result.io_flags = 3 | ((m.flags & WL_OUTPUT_MODE_PREFERRED) ? 4 : 0) |
            (m.interlaced ? 0x40 : 0) | (!path.empty() && builtin(o) ? 0x400 : 0) |
            (m.native ? 0x02000000 : 0);
        visitor(&result, context);
    }
    return 0;
}
int brightness(float *out) {
    if (!out) return -1;
    namespace fs = std::filesystem;
    std::error_code error;
    for (const auto &entry : fs::directory_iterator("/sys/class/backlight", error)) {
        if (!entry.is_directory(error)) continue;
        std::ifstream current(entry.path() / "brightness");
        std::ifstream maximum(entry.path() / "max_brightness");
        double now = 0, cap = 0;
        if (!(current >> now) || !(maximum >> cap) || cap <= 0) continue;
        *out = float(std::clamp(now / cap, 0.0, 1.0));
        return 0;
    }
    return -1;
}
} // namespace
bool display_registry_lookup(uint32_t id, mine_iokit_display_info &out, std::filesystem::path &connector) {
    Snapshot snapshot;
    if (!id || !readOutputs(snapshot)) return false;
    const auto found = snapshot.outputs.find(id);
    if (found == snapshot.outputs.end()) return false;
    const Output &output = found->second;
    if (output.mode_width <= 0 || output.mode_height <= 0) return false;
    const bool rotated = (output.transform & 1) != 0;
    out = {};
    out.id = id;
    out.pixel_width = rotated ? output.mode_height : output.mode_width;
    out.pixel_height = rotated ? output.mode_width : output.mode_height;
    out.width_mm = rotated ? output.height_mm : output.width_mm;
    out.height_mm = rotated ? output.width_mm : output.height_mm;
    out.refresh_millihz = output.info.refresh_millihz;
    std::memcpy(out.name, output.info.name, sizeof(out.name));
    if (output.subpixel == WL_OUTPUT_SUBPIXEL_HORIZONTAL_RGB) out.subpixel_layout = 1;
    if (output.subpixel == WL_OUTPUT_SUBPIXEL_HORIZONTAL_BGR) out.subpixel_layout = 2;
    connector = connectorPath(output);
    Edid edid;
    if (!readEdid(connector, edid)) return true;
    out.vendor = (uint32_t(edid[8]) << 8) | edid[9];
    out.product = edid[10] | (uint32_t(edid[11]) << 8);
    out.serial = edid[12] | (uint32_t(edid[13]) << 8) | (uint32_t(edid[14]) << 16) | (uint32_t(edid[15]) << 24);
    out.has_edid = 1;
    return true;
}
int pick_screen_color(double rgb[3]);

uintptr_t displays_symbol(const std::string &name) {
    if(name=="_mine_host_visit_display_timings")return reinterpret_cast<uintptr_t>(&visitTimings);
    if(name=="_mine_host_get_display_mode")return reinterpret_cast<uintptr_t>(&currentMode);
    if (name == "_mine_host_copy_display_uuid") return reinterpret_cast<uintptr_t>(&copyDisplayUuid);
    if (name == "_mine_host_find_display_uuid") return reinterpret_cast<uintptr_t>(&findDisplayUuid);
    if (name == "_mine_host_copy_display_presentation")
        return reinterpret_cast<uintptr_t>(&wayland_copy_display_presentation);
    if(name=="_mine_host_display_brightness")return reinterpret_cast<uintptr_t>(&brightness);
    if(name=="_mine_host_screen_pick_color")return reinterpret_cast<uintptr_t>(&pick_screen_color);
    return name == "_mine_host_visit_displays" ? reinterpret_cast<uintptr_t>(&visit) : 0;
}
} // namespace mine
