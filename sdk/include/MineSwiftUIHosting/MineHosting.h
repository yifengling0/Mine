/* SPDX-License-Identifier: MIT -- real AppKit platform adapter, not Apple API. */
#pragma once
#include <os/log.h>
#include <stddef.h>
#include <stdint.h>
#include <CoreGraphics/CoreGraphics.h>
#ifdef __OBJC__
#if __has_feature(modules)
@import AppKit;
#else
#import <AppKit/AppKit.h>
#endif
#endif
#ifdef __cplusplus
extern "C" {
#endif
typedef struct {
    void (*draw)(void *, double, double);
    void (*mouse)(void *, double, double, unsigned, unsigned long, unsigned);
    void (*release)(void *);
    int (*key)(void *, unsigned short, unsigned long, const char *, int);
    void (*focus)(void *, int);
} MineHostingCallbacks;
void *mine_hosting_surface_create(void *, MineHostingCallbacks);
typedef unsigned long (*MineHostingDropHandler)(void *, unsigned, double, double, void *);
typedef void *(*MineHostingMenuHandler)(void *, double, double);
typedef void *(*MineHostingDragHandler)(void *, double, double);
typedef int (*MineHostingCommandHandler)(void *, const char *, int);
void mine_hosting_surface_drag_handler(void *, MineHostingDragHandler);
void mine_hosting_surface_menu_handler(void *, MineHostingMenuHandler);
void mine_hosting_surface_drop_handler(void *, MineHostingDropHandler);
void mine_hosting_surface_command_handler(void *, MineHostingCommandHandler);
void mine_hosting_surface_release(void *);
void mine_hosting_surface_invalidate(void *);
void mine_hosting_surface_snapshot(void *, uint32_t *, unsigned, unsigned);
void mine_hosting_surface_mouse(void *, double, double, unsigned);
void mine_hosting_surface_set_hover_tracking(void *, int);
void mine_hosting_enqueue(void *, void (*)(void *), void (*)(void *));
int mine_hosting_is_main_thread(void);
int mine_swiftui_platform_layout_direction(void);
int mine_hosting_dark_appearance(void *);
os_log_t mine_hosting_runtime_issues_log(void);
void mine_hosting_set_appearance(void *, int);
typedef struct {
    size_t lineLimit;
    double spacing;
    int truncation, alignment;
} MineHostingTextLayout;
void *mine_hosting_font(const char *, double, double, int, int, int);
typedef struct {
    double red, green, blue, alpha;
    int isSet;
} MineHostingTextColor;
typedef struct {
    MineHostingTextColor foreground, background, underlineColor, strikethroughColor;
    uint32_t underline, strikethrough;
    double spacing, baselineOffset;
} MineHostingTextRunStyle;
void mine_hosting_append_text(void *, const char *, size_t, void *, const MineHostingTextRunStyle *);
void *mine_hosting_text_layout(void *, void *, double, MineHostingTextLayout);
void mine_hosting_text_layout_size(void *, double *, double *);
void mine_hosting_text_layout_baselines(void *, double *, double *);
void mine_hosting_text_layout_draw(void *, double, double, double, double,
                                   double, double, double, double, double);
void mine_hosting_measure_text(const char *, size_t, double, double, double *, double *);
void mine_hosting_draw_text(const char *, size_t, double, double, double, double, double);
void mine_hosting_draw_text_rgba(const char *, size_t, double, double, double, double, double, double, double, double, double);
void mine_hosting_draw_button(double, double, double, double, int, double, double, double, double, double);
void mine_hosting_draw_switch(double, double, double, int, double, double, double, double);
void mine_hosting_draw_focus(double, double, double, double);
void mine_hosting_request_focus(void *, int);
void mine_hosting_fill_rect(double, double, double, double, double, double, double, double);
void mine_hosting_fill_path(CGPathRef, double, double, int, int,
                           double, double, double, double);
enum { MineHostingBlur=0, MineHostingDropShadow=1, MineHostingInnerShadow=2, MineHostingAlphaMask=3,
       MineHostingOpaqueBlur=4, MineHostingBlend=6, MineHostingGroup=7 };
typedef struct {
    double radius, offsetX, offsetY;
    double red, green, blue, alpha;
    unsigned kind, options;
} MineHostingEffect;
void mine_hosting_draw_effect(MineHostingEffect, CGRect, void *, void (*)(void *), void (*)(void *));
void mine_hosting_draw_clipped(CGPathRef, double, double, int, void *, void (*)(void *));
void mine_hosting_draw_color_function(void *function, const float *uniforms, const uint8_t *lanes, size_t count, CGRect bounds, void *context, void (*content)(void *));
void mine_hosting_draw_projective(const double *forward, CGRect bounds, void *, void (*)(void *));
void mine_hosting_draw_transformed(double, double, double, double, double, double, void *, void (*)(void *));
typedef struct {
    double location, red, green, blue, alpha;
} MineHostingGradientStop;
enum { MineHostingLinearGradient=0, MineHostingRadialGradient=2, MineHostingAngularGradient=3 };
void mine_hosting_draw_gradient(CGPathRef, double, double, int, unsigned, unsigned, double, double, double,
                                double, double, const MineHostingGradientStop *, size_t);
double mine_hosting_drawing_scale(void);
void mine_hosting_draw_cg_image(const void *, CGRect, double);
void *mine_hosting_accessibility_element(void *, CGRect, const char *, const char *, const char *,
    const char *, const char *, unsigned, void *, int (*)(void *, const char *), void (*)(void *));
void mine_hosting_accessibility_children(void *, const void *const *, size_t);
void mine_hosting_accessibility_names(void *, const char *const *, size_t);
void mine_hosting_draw_image(void *, double, double, double, double, double);
void *mine_hosting_bundle_image(const char *name, void *bundle);
/* Returned Metal objects carry one retain for their Swift owner. */
void *mine_hosting_shader_library(void *bundle, void *data);
void *mine_hosting_shader_function(void *library, const char *name);
/* kind: 1 rectangle, 2 ellipse, 3 capsule. Drawn with the current AppKit context. */
void mine_hosting_draw_shape(int, double, double, double, double, double, double, double, double);
void mine_hosting_watch_object(void *, void *, void (*)(void *), void (*)(void *));
void mine_hosting_unwatch_object(void *, void *);
void mine_hosting_note_object_will_change(void *);
void mine_hosting_watch_defaults(void *, void *, void (*)(void *), void (*)(void *));
void mine_hosting_unwatch_defaults(void *, void *);
#ifdef __cplusplus
}
#endif
#ifdef __OBJC__
#import <AppKit/NSView.h>
@interface MineHostingSurface : NSView
- (instancetype)initWithRootContext:(void *)context callbacks:(MineHostingCallbacks)callbacks;
@end
#endif
