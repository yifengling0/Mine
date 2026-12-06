/* SPDX-License-Identifier: MIT -- protocol peer for the Mach-O AppKit window probe. */
#define _GNU_SOURCE
#include "mine-xdg-shell-server.h"
#include <linux/input-event-codes.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/mman.h>
#include <unistd.h>
#include <wayland-server.h>
#include <xkbcommon/xkbcommon.h>

#define VERIFY(expr)                                                                               \
    do {                                                                                           \
        if (!(expr)) {                                                                             \
            fprintf(stderr, "Wayland peer line %d: %s\n", __LINE__, #expr);                        \
            exit(1);                                                                               \
        }                                                                                          \
    } while (0)
struct Peer {
    struct wl_display *display;
    struct wl_resource *surface, *shell, *top, *buffer, *pointer, *keyboard;
    struct wl_resource *cursorSurface, *cursorBuffer;
    uint32_t configure, enterSerial, moveSerial;
    int moved,exitedFullscreen,minimumUpdates,opaqueWidth,opaqueHeight;
    int geometryWidth,geometryHeight;
    int cursorHidden, cursorRestored;
    int acked, titled, pixels, received, closed;
    int alphaPhase, alphaCycles, alphaCycleBuffers, alphaHiddenChecks;
    int alphaPositiveCycles, alphaZeroFrames, alphaAck[5];
    int mainScale, cursorScale, mainTransform, cursorTransform;
};
static struct Peer peer = {.mainScale = 1, .cursorScale = 1};
static int alphaMode;

static void destroy(struct wl_client *client, struct wl_resource *r) {
    wl_resource_destroy(r);
}
static void closeSurface(struct wl_client *client, struct wl_resource *r) {
    if (r != peer.surface) { wl_resource_destroy(r); return; }
    wl_resource_destroy(r);
    if (alphaMode) {
        peer.surface=NULL;peer.buffer=NULL;
        if(peer.alphaPhase==4 && peer.alphaAck[4]) {
            peer.closed=1;wl_display_terminate(peer.display);
        } else VERIFY(peer.alphaPhase==2);
        return;
    }
    peer.closed = 1;
    wl_display_terminate(peer.display);
}
static void attach(struct wl_client *client, struct wl_resource *surface,
                   struct wl_resource *buffer, int32_t x, int32_t y) {
    if (surface == peer.cursorSurface) peer.cursorBuffer = buffer;
    else peer.buffer = buffer;
}
static void damage(struct wl_client *client, struct wl_resource *surface, int32_t x, int32_t y,
                   int32_t w, int32_t h) {}
/* A real compositor accepts every wl_surface request below. The probe and
 * cursor surfaces legitimately use HiDPI buffer scale, so missing members here
 * are harness gaps, not client errors: libwayland-server reports
 * "listener function for opcode N of wl_surface is NULL" and drops the peer. */
static void setBufferScale(struct wl_client *client, struct wl_resource *surface, int32_t scale) {
    VERIFY(scale >= 1 && scale <= 8);
    if (surface == peer.cursorSurface) peer.cursorScale = scale;
    else peer.mainScale = scale;
}
static void setBufferTransform(struct wl_client *client, struct wl_resource *surface,
                               int32_t transform) {
    VERIFY((surface == peer.cursorSurface ? peer.cursorTransform : peer.mainTransform) == transform ||
           transform == WL_OUTPUT_TRANSFORM_NORMAL);
    if (surface == peer.cursorSurface) peer.cursorTransform = transform;
    else peer.mainTransform = transform;
}
static void damageBuffer(struct wl_client *client, struct wl_resource *surface, int32_t x,
                         int32_t y, int32_t w, int32_t h) {
    VERIFY(w > 0 && h > 0);
}
static void setInputRegion(struct wl_client *client, struct wl_resource *surface,
                           struct wl_resource *region) {}
static void frameDone(struct wl_client *client, struct wl_resource *surface, uint32_t callback) {
    struct wl_resource *resource = wl_resource_create(client, &wl_callback_interface, 1, callback);
    VERIFY(resource);
    wl_callback_send_done(resource, wl_display_next_serial(peer.display));
    wl_resource_destroy(resource);
}
static void surfaceOffset(struct wl_client *client, struct wl_resource *surface, int32_t x,
                          int32_t y) {}
static void input(void) {
    uint32_t serial = wl_display_next_serial(peer.display);
    struct wl_array keys;
    wl_array_init(&keys);
    wl_keyboard_send_enter(peer.keyboard, serial, peer.surface, &keys);
    wl_array_release(&keys);
    peer.enterSerial = serial;
    wl_pointer_send_enter(peer.pointer, serial, peer.surface, wl_fixed_from_int(15),
                          wl_fixed_from_int(72 - 15));
    wl_pointer_send_axis_relative_direction(peer.pointer, WL_POINTER_AXIS_VERTICAL_SCROLL,
                                            WL_POINTER_AXIS_RELATIVE_DIRECTION_INVERTED);
    wl_pointer_send_axis(peer.pointer, 98, WL_POINTER_AXIS_VERTICAL_SCROLL, wl_fixed_from_int(3));
    wl_pointer_send_axis_source(peer.pointer, WL_POINTER_AXIS_SOURCE_FINGER);
    wl_pointer_send_frame(peer.pointer);
    wl_pointer_send_axis(peer.pointer, 99, WL_POINTER_AXIS_HORIZONTAL_SCROLL, wl_fixed_from_int(2));
    wl_pointer_send_axis_source(peer.pointer, WL_POINTER_AXIS_SOURCE_WHEEL);
    wl_pointer_send_frame(peer.pointer);
    wl_pointer_send_button(peer.pointer, ++serial, 100, BTN_LEFT, WL_POINTER_BUTTON_STATE_PRESSED);
    wl_pointer_send_motion(peer.pointer, 101, wl_fixed_from_int(84), wl_fixed_from_int(40));
    wl_pointer_send_button(peer.pointer, ++serial, 102, BTN_LEFT, WL_POINTER_BUTTON_STATE_RELEASED);
    wl_pointer_send_motion(peer.pointer, 103, wl_fixed_from_int(50), wl_fixed_from_int(7));
    wl_pointer_send_button(peer.pointer, ++serial, 104, BTN_LEFT, WL_POINTER_BUTTON_STATE_PRESSED);
    wl_pointer_send_button(peer.pointer, ++serial, 105, BTN_LEFT, WL_POINTER_BUTTON_STATE_RELEASED);
    peer.moveSerial=++serial;
    wl_pointer_send_button(peer.pointer, serial, 106, BTN_LEFT, WL_POINTER_BUTTON_STATE_PRESSED);
    wl_pointer_send_motion(peer.pointer, 107, wl_fixed_from_int(54), wl_fixed_from_int(7));
    wl_pointer_send_button(peer.pointer, ++serial, 108, BTN_LEFT, WL_POINTER_BUTTON_STATE_RELEASED);
    wl_pointer_send_motion(peer.pointer, 109, wl_fixed_from_int(50), wl_fixed_from_int(7));
    wl_keyboard_send_key(peer.keyboard, ++serial, 110, KEY_A, WL_KEYBOARD_KEY_STATE_PRESSED);
}
static void alphaCommit(struct wl_resource *surface) {
    VERIFY(surface==peer.surface);
    if(!peer.configure && peer.top) {
        struct wl_array states;wl_array_init(&states);
        xdg_toplevel_send_configure(peer.top,64,48,&states);wl_array_release(&states);
        peer.configure=wl_display_next_serial(peer.display);
        xdg_surface_send_configure(peer.shell,peer.configure);
        return;
    }
    if(!peer.buffer)return;
    // Neither initial logical visibility nor explicit display at alpha zero
    // may map either newly created host role with a transparent first buffer.
    VERIFY(peer.acked && (peer.alphaPhase==1 || peer.alphaPhase==2 || peer.alphaPhase==4));
    struct wl_shm_buffer *shm=wl_shm_buffer_get(peer.buffer);VERIFY(shm);
    VERIFY(wl_shm_buffer_get_format(shm)==WL_SHM_FORMAT_ARGB8888 &&
           wl_shm_buffer_get_width(shm)==64 && wl_shm_buffer_get_height(shm)==48);
    VERIFY(peer.geometryWidth==64 && peer.geometryHeight==48);
    uint32_t expected=peer.alphaPhase==2 ? 0 : 0x80800000U;
    wl_shm_buffer_begin_access(shm);
    const uint32_t *pixels=wl_shm_buffer_get_data(shm);
    size_t stride=wl_shm_buffer_get_stride(shm)/4;
    for(unsigned y=0;y<48;++y)for(unsigned x=0;x<64;++x)VERIFY(pixels[y*stride+x]==expected);
    wl_shm_buffer_end_access(shm);
    ++peer.alphaCycleBuffers;
    if(peer.alphaPhase==2)++peer.alphaZeroFrames;
    else peer.alphaPositiveCycles|=1<<(peer.alphaCycles-1);
    wl_buffer_send_release(peer.buffer);peer.buffer=NULL;
    // A public windowShouldClose: callback returning NO is the phase ACK.
    // It avoids sleeps, input injection and implementation-private queries.
    if(!peer.alphaAck[peer.alphaPhase]) {
        peer.alphaAck[peer.alphaPhase]=1;
        xdg_toplevel_send_close(peer.top);
    }
}
static void commit(struct wl_client *client, struct wl_resource *surface) {
    if (surface == peer.cursorSurface) {
        VERIFY(peer.cursorBuffer && wl_shm_buffer_get(peer.cursorBuffer));
        if (peer.cursorHidden) peer.cursorRestored = 1;
        wl_buffer_send_release(peer.cursorBuffer);
        peer.cursorBuffer = NULL;
        return;
    }
    if(alphaMode){alphaCommit(surface);return;}
    if (!peer.configure && peer.top) {
        struct wl_array states;
        wl_array_init(&states);
        uint32_t *state=wl_array_add(&states,sizeof(uint32_t));VERIFY(state);*state=XDG_TOPLEVEL_STATE_FULLSCREEN;
        xdg_toplevel_send_configure(peer.top, 96, 72, &states);
        wl_array_release(&states);
        peer.configure = wl_display_next_serial(peer.display);
        xdg_surface_send_configure(peer.shell, peer.configure);
        return;
    }
    if (!peer.buffer)
        return;
    VERIFY(peer.acked);
    struct wl_shm_buffer *shm = wl_shm_buffer_get(peer.buffer);
    VERIFY(shm);
    if (wl_shm_buffer_get_width(shm) == 96 && wl_shm_buffer_get_height(shm) == 72 && !peer.pixels) {
        VERIFY(peer.geometryWidth==96 && peer.geometryHeight==72);
        VERIFY(peer.titled && peer.pointer && peer.keyboard &&
               wl_shm_buffer_get_format(shm) == WL_SHM_FORMAT_ARGB8888);
        wl_shm_buffer_begin_access(shm);
        uint32_t *pixels = wl_shm_buffer_get_data(shm);
        size_t stride = wl_shm_buffer_get_stride(shm) / 4;
        int ok = pixels[3 * stride + 2] == 0xffff0000 &&
                 pixels[(72 - 1 - 15) * stride + 15] == 0xff0000ff &&
                 pixels[(72 - 1 - 15) * stride + 33] == 0xffff0000;
        ok = ok && pixels[(71 - 2) * stride + 61] == 0xff00ff00 &&
             pixels[(71 - 8) * stride + 69] == 0xffff0000 &&
             pixels[(71 - 2) * stride + 59] == 0xffff0000 &&
             pixels[(71 - 50) * stride + 21] == 0xff0000ff &&
             pixels[(71 - 50) * stride + 25] == 0xffff0000 &&
             pixels[(71 - 60) * stride + 7] == 0xffffffff &&
             pixels[(71 - 60) * stride + 11] == 0xffff0000;
        ok = ok && pixels[(71 - 10) * stride + 50] == 0xffff00ff &&
             pixels[(71 - 14) * stride + 42] == 0xffff0000;
        ok = ok && pixels[(71 - 55) * stride + 85] == 0xff00ffff &&
             pixels[(71 - 67) * stride + 85] == 0xffffff00 &&
             pixels[(71 - 55) * stride + 77] == 0xffff0000;
        unsigned green = 0, dark = 0;
        for (unsigned y = 0; y < 40; y++)
            for (unsigned x = 40; x < 92; x++) {
                uint32_t p = pixels[y * stride + x];
                unsigned r = (p >> 16) & 255, g = (p >> 8) & 255;
                green += g > r;
                dark += !g && r < 160;
            }
        wl_shm_buffer_end_access(shm);
        VERIFY(ok && green > 2 && dark > 2);
        peer.pixels = 1;
        input();
    }
    wl_buffer_send_release(peer.buffer);
    peer.buffer = NULL;
}
static void opaqueRegion(struct wl_client *c,struct wl_resource *s,struct wl_resource *region) {
    if(region)VERIFY(peer.opaqueWidth>0 && peer.opaqueHeight>0);
}
static const struct wl_surface_interface surfaceMethods = {
    .destroy = closeSurface, .attach = attach, .damage = damage, .frame = frameDone,
    .set_opaque_region = opaqueRegion, .set_input_region = setInputRegion, .commit = commit,
    .set_buffer_transform = setBufferTransform, .set_buffer_scale = setBufferScale,
    .damage_buffer = damageBuffer, .offset = surfaceOffset};
static void createSurface(struct wl_client *client, struct wl_resource *r, uint32_t id) {
    struct wl_resource *surface =
        wl_resource_create(client, &wl_surface_interface, wl_resource_get_version(r), id);
    VERIFY(surface);
    wl_resource_set_implementation(surface, &surfaceMethods, NULL, NULL);
}
static void addRegion(struct wl_client *c,struct wl_resource *r,int32_t x,int32_t y,int32_t width,int32_t height) {
    VERIFY(x==0 && y==0 && width>0 && height>0);peer.opaqueWidth=width;peer.opaqueHeight=height;
}
static const struct wl_region_interface regionMethods={.destroy=destroy,.add=addRegion};
static void createRegion(struct wl_client *c,struct wl_resource *r,uint32_t id) {
    struct wl_resource *region=wl_resource_create(c,&wl_region_interface,1,id);
    wl_resource_set_implementation(region,&regionMethods,NULL,NULL);
}
static const struct wl_compositor_interface compositorMethods = {.create_surface = createSurface,.create_region=createRegion};
static void bindCompositor(struct wl_client *client, void *data, uint32_t version, uint32_t id) {
    struct wl_resource *r = wl_resource_create(client, &wl_compositor_interface, version, id);
    wl_resource_set_implementation(r, &compositorMethods, NULL, NULL);
}
static void title(struct wl_client *client, struct wl_resource *r, const char *s) {
    if(alphaMode) {
        if(!strcmp(s,"alpha:hidden") || !strcmp(s,"alpha:reopened-hidden")) {
            peer.alphaPhase=!strcmp(s,"alpha:hidden") ? 0 : 3;
            VERIFY(!peer.alphaCycleBuffers);
            ++peer.alphaHiddenChecks;xdg_toplevel_send_close(r);
        } else if(!strcmp(s,"alpha:positive"))peer.alphaPhase=1;
        else if(!strcmp(s,"alpha:zero"))peer.alphaPhase=2;
        else if(!strcmp(s,"alpha:reopened-positive"))peer.alphaPhase=4;
        return;
    }
    if (!strcmp(s, "Mine Wayland probe"))
        peer.titled = 1;
    if (!strcmp(s, "input received")) {
        VERIFY(peer.pixels);
        peer.received = 1;
        xdg_toplevel_send_close(r);
    }
}
static void appId(struct wl_client *client, struct wl_resource *r, const char *name) {}
static void minimumSize(struct wl_client *client,struct wl_resource *r,int32_t width,int32_t height) {
    if(alphaMode){VERIFY(r==peer.top && width>=0 && height>=0);return;}
    VERIFY(r==peer.top && peer.minimumUpdates<2);
    VERIFY(width==(peer.minimumUpdates ? 40 : 32) && height==(peer.minimumUpdates ? 30 : 24));
    ++peer.minimumUpdates;
}
static void maximumSize(struct wl_client *client,struct wl_resource *r,int32_t width,int32_t height) {
    if(alphaMode){VERIFY(r==peer.top && width>=0 && height>=0);return;}
    VERIFY(r==peer.top && width==0 && height==0);
}
static void moveWindow(struct wl_client *client,struct wl_resource *r,struct wl_resource *seat,uint32_t serial) {
    VERIFY(r==peer.top && seat && serial==peer.moveSerial);peer.moved++;
}
static void unsetFullscreen(struct wl_client *client,struct wl_resource *r) {
    VERIFY(r==peer.top);peer.exitedFullscreen++;
    struct wl_array states;wl_array_init(&states);
    xdg_toplevel_send_configure(peer.top,0,0,&states);wl_array_release(&states);
    peer.configure=wl_display_next_serial(peer.display);xdg_surface_send_configure(peer.shell,peer.configure);
}
static const struct xdg_toplevel_interface topMethods = {
    .destroy = destroy, .set_title = title, .set_app_id = appId, .move = moveWindow,.unset_fullscreen=unsetFullscreen,
    .set_min_size=minimumSize,.set_max_size=maximumSize};
static void toplevel(struct wl_client *client, struct wl_resource *r, uint32_t id) {
    if(alphaMode) {
        ++peer.alphaCycles;peer.alphaCycleBuffers=0;peer.configure=0;peer.acked=0;
    }
    peer.top = wl_resource_create(client, &xdg_toplevel_interface, 1, id);
    wl_resource_set_implementation(peer.top, &topMethods, NULL, NULL);
}
static void ack(struct wl_client *client, struct wl_resource *r, uint32_t serial) {
    VERIFY(serial == peer.configure);
    peer.acked = 1;
}
static void windowGeometry(struct wl_client *client,struct wl_resource *r,
                           int32_t x,int32_t y,int32_t width,int32_t height) {
    VERIFY(r==peer.shell && x==0 && y==0 && width>0 && height>0);
    peer.geometryWidth=width;peer.geometryHeight=height;
}
static const struct xdg_surface_interface shellMethods = {
    .destroy = destroy, .get_toplevel = toplevel, .set_window_geometry=windowGeometry, .ack_configure = ack};
static void shellSurface(struct wl_client *client, struct wl_resource *r, uint32_t id,
                         struct wl_resource *surface) {
    peer.surface = surface;
    peer.shell = wl_resource_create(client, &xdg_surface_interface, 1, id);
    wl_resource_set_implementation(peer.shell, &shellMethods, NULL, NULL);
}
static const struct xdg_wm_base_interface wmMethods = {.destroy = destroy,
                                                       .get_xdg_surface = shellSurface};
static void bindShell(struct wl_client *client, void *data, uint32_t version, uint32_t id) {
    struct wl_resource *r = wl_resource_create(client, &xdg_wm_base_interface, 1, id);
    wl_resource_set_implementation(r, &wmMethods, NULL, NULL);
}
static void cursor(struct wl_client *client, struct wl_resource *pointer, uint32_t serial,
                   struct wl_resource *surface, int32_t x, int32_t y) {
    VERIFY(serial == peer.enterSerial);
    if (!surface) peer.cursorHidden = 1;
    else peer.cursorSurface = surface;
}
static const struct wl_pointer_interface pointerMethods = {.set_cursor = cursor, .release = destroy};
static const struct wl_keyboard_interface keyboardMethods = {.release = destroy};
static void getPointer(struct wl_client *client, struct wl_resource *seat, uint32_t id) {
    peer.pointer = wl_resource_create(client, &wl_pointer_interface, wl_resource_get_version(seat), id);
    wl_resource_set_implementation(peer.pointer, &pointerMethods, NULL, NULL);
}
static void getKeyboard(struct wl_client *client, struct wl_resource *seat, uint32_t id) {
    peer.keyboard = wl_resource_create(client, &wl_keyboard_interface, wl_resource_get_version(seat), id);
    wl_resource_set_implementation(peer.keyboard, &keyboardMethods, NULL, NULL);
    struct xkb_context *ctx = xkb_context_new(XKB_CONTEXT_NO_FLAGS);
    VERIFY(ctx);
    struct xkb_rule_names names = {.layout = "us"};
    struct xkb_keymap *map = xkb_keymap_new_from_names(ctx, &names, XKB_KEYMAP_COMPILE_NO_FLAGS);
    VERIFY(map);
    char *s = xkb_keymap_get_as_string(map, XKB_KEYMAP_FORMAT_TEXT_V1);
    VERIFY(s);
    size_t n = strlen(s) + 1;
    int fd = memfd_create("mine-test-keymap", MFD_CLOEXEC);
    VERIFY(fd >= 0 && write(fd, s, n) == (ssize_t)n);
    wl_keyboard_send_keymap(peer.keyboard, WL_KEYBOARD_KEYMAP_FORMAT_XKB_V1, fd, n);
    close(fd);
    free(s);
    xkb_keymap_unref(map);
    xkb_context_unref(ctx);
}
static const struct wl_seat_interface seatMethods = {.get_pointer = getPointer,
                                                     .get_keyboard = getKeyboard};
static void bindSeat(struct wl_client *client, void *data, uint32_t version, uint32_t id) {
    struct wl_resource *r = wl_resource_create(client, &wl_seat_interface, version, id);
    wl_resource_set_implementation(r, &seatMethods, NULL, NULL);
    wl_seat_send_capabilities(r, WL_SEAT_CAPABILITY_POINTER | WL_SEAT_CAPABILITY_KEYBOARD);
    wl_seat_send_name(r, "mine-test");
}
int main(int argc,char **argv) {
    if(argc>1){VERIFY(argc==2 && !strcmp(argv[1],"--alpha"));alphaMode=1;}
    peer.display = wl_display_create();
    VERIFY(peer.display);
    VERIFY(wl_display_init_shm(peer.display) == 0);
    VERIFY(wl_global_create(peer.display, &wl_compositor_interface, 4, NULL, bindCompositor));
    VERIFY(wl_global_create(peer.display, &xdg_wm_base_interface, 1, NULL, bindShell));
    VERIFY(wl_global_create(peer.display, &wl_seat_interface, 9, NULL, bindSeat));
    VERIFY(wl_display_add_socket(peer.display, "mine-fixture") == 0);
    puts("ready");
    fflush(stdout);
    wl_display_run(peer.display);
    if(alphaMode) {
        VERIFY(peer.closed && peer.alphaCycles==2 && peer.alphaHiddenChecks==2 &&
               peer.alphaPositiveCycles==3 && peer.alphaZeroFrames>=1 && peer.alphaAck[4]);
        wl_display_destroy_clients(peer.display);wl_display_destroy(peer.display);return 0;
    }
    VERIFY(peer.acked && peer.titled && peer.pixels && peer.received && peer.closed);
    VERIFY(peer.cursorHidden && peer.cursorRestored);
    VERIFY(peer.moved==1);
    VERIFY(peer.exitedFullscreen==1);
    VERIFY(peer.minimumUpdates==2);
    VERIFY(peer.opaqueWidth==96 && peer.opaqueHeight==72);
    wl_display_destroy_clients(peer.display);
    wl_display_destroy(peer.display);
    return 0;
}
