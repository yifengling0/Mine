/* SPDX-License-Identifier: MIT -- Mine guest/host window boundary, x86_64. */
#pragma once
#include <stdint.h>
#ifdef __cplusplus
extern "C" {
#endif
enum mine_window_event_kind {
    MINE_WIN_RESIZE = 1,
    MINE_WIN_CLOSE,
    MINE_WIN_FOCUS,
    MINE_WIN_ENTER,
    MINE_WIN_LEAVE,
    MINE_WIN_MOTION,
    MINE_WIN_BUTTON,
    MINE_WIN_SCROLL,
    MINE_WIN_KEY,
    MINE_WIN_MODIFIERS,
    MINE_WIN_CURSOR_POSITION,
    MINE_WIN_BACKING_CHANGED
};
struct mine_window_event {
    int64_t window;
    uint32_t kind, code;
    int32_t width, height, pressed;
    uint32_t modifiers, serial, flags;
    double x, y, dx, dy, time;
    char characters[64], plain[64];
};
int mine_window_open(int64_t number, int32_t width, int32_t height, const char *title);
int mine_window_display_fd(void);
int mine_window_read(void);
int mine_window_next(struct mine_window_event *event);
void mine_window_trace_input(int64_t number, uint32_t event_type, uint64_t input_ns);
uint32_t mine_window_output(int64_t number);
int mine_window_backing_scale(int64_t number);
int mine_window_fullscreen_state(int64_t number);
/* 1 active, 0 inactive, -1 when the compositor has no workspace provider.
 * Tracks the workspace at creation and real active desktop changes; native
 * per-window desktop reassignment is not exposed by xdg-shell. */
int mine_window_on_active_space(int64_t number);
int mine_window_begin_move(int64_t number, uint32_t serial);
enum { MINE_WINDOW_FLAG_FULLSCREEN=1, MINE_WINDOW_FLAG_POPUP=2, MINE_WINDOW_FLAG_RESIZING=4,
       MINE_WINDOW_FLAG_MAXIMIZED=8 };
/* Popup position/configure coordinates are parent window-geometry top-left
 * logical units. A POPUP resize event carries final parent-relative x/y. */
enum mine_popup_edge {
    MINE_POPUP_NONE=0, MINE_POPUP_TOP=1, MINE_POPUP_BOTTOM=2,
    MINE_POPUP_LEFT=3, MINE_POPUP_RIGHT=4, MINE_POPUP_TOP_LEFT=5,
    MINE_POPUP_BOTTOM_LEFT=6, MINE_POPUP_TOP_RIGHT=7, MINE_POPUP_BOTTOM_RIGHT=8
};
enum { MINE_POPUP_SLIDE_X=1, MINE_POPUP_SLIDE_Y=2,
       MINE_POPUP_FLIP_X=4, MINE_POPUP_FLIP_Y=8,
       MINE_POPUP_RESIZE_X=16, MINE_POPUP_RESIZE_Y=32, MINE_POPUP_GRAB=1 };
struct mine_window_popup_options {
    int32_t anchor_x, anchor_y, anchor_width, anchor_height;
    int32_t width, height, offset_x, offset_y;
    uint32_t anchor, gravity, constraint_adjustment, flags, serial;
};
/* The parent must already be mapped. GRAB requires a native press/key serial:
 * zero selects that parent's latest actual press, or inherits a still-active
 * parent popup's grab. Without GRAB the serial is unused. Only one popup chain
 * may be active; nested popups must use its topmost parent. v1 placement/size
 * changes require closing and recreating the popup. Returns -1 before sending
 * any protocol for invalid IDs/geometry/serial/stack; does not change a role. */
int mine_window_popup_open(int64_t number, int64_t parent,
                           const struct mine_window_popup_options *options);
enum { MINE_SCROLL_INVERTED=1, MINE_SCROLL_PRECISE=2 };
/* Scroll flags also carry the gesture phase and momentum phase. Values mirror
 * NSEventPhase exactly: None=0, Began=1<<0, Moved=1<<1, Ended=1<<2,
 * Cancelled=1<<3, MayBegin=1<<4; each stored as a 5-bit set. Finger gestures
 * emit Began/Moved/Ended; discrete wheel ticks stay 0 (None). */
enum {
    MINE_NSEVENT_PHASE_NONE=0, MINE_NSEVENT_PHASE_BEGAN=1, MINE_NSEVENT_PHASE_MOVED=2,
    MINE_NSEVENT_PHASE_ENDED=4, MINE_NSEVENT_PHASE_CANCELLED=8, MINE_NSEVENT_PHASE_MAY_BEGIN=16
};
enum { MINE_SCROLL_PHASE_SHIFT=3, MINE_SCROLL_PHASE_MASK=0x1F<<3,
       MINE_SCROLL_MOMENTUM_SHIFT=8, MINE_SCROLL_MOMENTUM_MASK=0x1F<<8 };
static inline uint32_t mine_scroll_flags_phase(uint32_t phase) {
    return (phase & 0x1F) << MINE_SCROLL_PHASE_SHIFT; }
static inline uint32_t mine_scroll_flags_momentum(uint32_t phase) {
    return (phase & 0x1F) << MINE_SCROLL_MOMENTUM_SHIFT; }
int mine_window_set_fullscreen(int64_t number,int enabled);
int mine_window_minimize(int64_t number);
int mine_window_set_maximized(int64_t number,int enabled);
int mine_window_maximized_state(int64_t number);
int mine_window_set_size_limits(int64_t number,int32_t minWidth,int32_t minHeight,int32_t maxWidth,int32_t maxHeight);
int mine_window_set_opaque(int64_t number,int opaque);
int mine_window_set_ignores_mouse(int64_t number,int ignores);
void mine_window_set_activation_token(const char *utf8);
/* Submits an xdg-activation request; focus is decided by the compositor. */
int mine_window_activate(int64_t number);
void mine_window_cursor(const char *name, int hidden);
/* Premultiplied ARGB8888 pixels, top row first. Hotspot is in logical units. */
int mine_window_cursor_image(int32_t width,int32_t height,int32_t scale,
                             int32_t hotX,int32_t hotY,const uint32_t *pixels,int hidden);
enum {
    MINE_WINDOW_POINTER_OK = 0,
    MINE_WINDOW_POINTER_UNAVAILABLE = 1,
    MINE_WINDOW_POINTER_UNSUPPORTED = 2
};
int mine_window_pointer_associate(int connected);
int64_t mine_window_pointer_focused_window(void);
int mine_window_pointer_warp(int64_t number, double x, double y);
void mine_window_pointer_delta(double *dx, double *dy);
int mine_window_key_is_pressed(uint32_t keyCode);
int mine_window_haptic_feedback(uint32_t pattern);
int mine_window_title(int64_t number, const char *title);
int mine_window_parent(int64_t number, int64_t parent);
/* Document-modal surfaces use a subsurface role, not an xdg popup grab.
 * Position is relative to the parent surface's top-left in logical units.
 * The caller paints/commits the parent to publish double-buffered placement. */
/* Ordinary attached windows have independent input focus and may be above or
 * below their parent. UI drawables must be released before a visible window
 * changes between a toplevel and attached role. GL/video child drawables stay
 * alive while their subsurface role is rebound to the replacement surface.
 * child_place with parent=0 detaches a visible child into a toplevel. */
int mine_window_child_open(int64_t number,int64_t parent,int32_t x,int32_t y,int32_t width,int32_t height,int above);
int mine_window_child_place(int64_t number,int64_t parent,int32_t x,int32_t y,int64_t sibling,int above);
int mine_window_sheet_open(int64_t number,int64_t parent,int32_t x,int32_t y,int32_t width,int32_t height);
int mine_window_sheet_place(int64_t number,int64_t parent,int32_t x,int32_t y);
/* True when the sheet surface currently displays a buffer of exactly this
 * logical size, so a new placement can be published in the same transaction. */
int mine_window_sheet_size_matches(int64_t number,int32_t width,int32_t height);
int mine_window_present(int64_t number, int32_t width, int32_t height, const uint32_t *pixels);
/* A 0x0 extent with null pixels suspends content without destroying the role.
 * Every nonempty extent retains the normal bitmap-size/pointer validation. */
int mine_window_present_scaled(int64_t number,int32_t logicalWidth,int32_t logicalHeight,
                               int32_t scale,const uint32_t *pixels);
void mine_window_close(int64_t number);
#ifdef __cplusplus
}
#endif
