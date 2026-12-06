// SPDX-License-Identifier: MIT
#pragma once
#include <atomic>
#include <cstdint>
#include <memory>
#include <mutex>
struct wl_display;
struct wl_surface;
struct wl_subsurface;
struct wl_egl_window;
struct mine_gfx_peer_wake;
struct mine_display_presentation;
namespace mine {
struct WindowCaptureSource;
struct WaylandUISwapTrace;
// EGL owns no guest callbacks. A shared child stays alive until its EGL surface
// is destroyed, even when its parent closes on the AppKit thread.
struct WaylandGLWindow {
    std::mutex mutex;
    std::atomic<bool> alive{true};
    int64_t parent=0;
    wl_surface *surface=nullptr;
    wl_subsurface *role=nullptr;
    wl_egl_window *window=nullptr;
    // Independent GPU video is a sibling of the EGL child, parented to the
    // same toplevel. It must sit above that parent so chrome/EGL cannot cover it.
    wl_surface *videoSurface=nullptr;
    wl_subsurface *videoRole=nullptr;
    bool videoVisible=false;
    void hideVideo();
    int x=0,y=0,width=0,height=0,scale=1;
    // Writers hold the Wayland connection lock; the CGL swap path reads this
    // atomically without holding that lock across EGL. Zero permits independent
    // swaps after the first parent buffer has published the child's geometry.
    std::atomic<uint64_t> pendingParentSerial{0};
    ~WaylandGLWindow();
};
void wayland_note_application_launch();
void wayland_close_window(int64_t);
uint32_t wayland_window_output(int64_t);
wl_display *wayland_display_for_adapter();
wl_display *wayland_gl_display();
void wayland_request_presentation(wl_surface *, int64_t window, const char *route);
int wayland_copy_display_presentation(uint32_t, mine_display_presentation *);
std::shared_ptr<WaylandGLWindow> wayland_gl_create(int64_t,int,int,int,int,int,bool externalVideo=false);
bool wayland_gl_update(const std::shared_ptr<WaylandGLWindow>&,int,int,int,int,int);
// A UI drawable borrows the toplevel surface. Its EGL wrapper is destroyed
// before the borrowed wl_surface; unlike a video child it never owns a role.
struct WaylandUIWindow {
    std::mutex mutex;
    std::atomic<bool> alive{true};
    int64_t parent=0;
    wl_egl_window *window=nullptr;
    int width=0,height=0,scale=1;
    ~WaylandUIWindow();
};
std::shared_ptr<WaylandUIWindow> wayland_ui_create(int64_t,int,int,int);
void wayland_ui_remember_peer(const std::shared_ptr<WaylandUIWindow>&,const std::shared_ptr<mine_gfx_peer_wake>&);
bool wayland_ui_has_focus(const std::shared_ptr<WaylandUIWindow>&);
bool wayland_ui_update(const std::shared_ptr<WaylandUIWindow>&,int,int,int);
// Neither helper holds the connection lock across the intervening EGL swap.
bool wayland_ui_before_present(const std::shared_ptr<WaylandUIWindow>&, uint64_t *,
                               std::shared_ptr<WaylandUISwapTrace> *trace = nullptr);
uint64_t wayland_ui_trace_now();
void wayland_ui_record_swap(const std::shared_ptr<WaylandUISwapTrace>&, uint64_t begin,
                            uint64_t end, int fence, bool swapped);
bool wayland_ui_after_present(const std::shared_ptr<WaylandUIWindow>&, uint64_t,
                             std::shared_ptr<WindowCaptureSource> *capture = nullptr);
} // namespace mine
