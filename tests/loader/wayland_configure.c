/* SPDX-License-Identifier: MIT -- controlled xdg configure advice/state peer. */
#define _GNU_SOURCE
#include "mine-xdg-shell-server.h"
#include "wayland_surface_extra.h"
#include <wayland-server.h>
#include <stdio.h>
#include <stdlib.h>
#include <stdint.h>
#include <string.h>
#define CHECK(x)do{if(!(x)){fprintf(stderr,"configure peer:%d:%s\n",__LINE__,#x);exit(1);}}while(0)
struct Window {
    struct wl_resource *surface, *shell, *top, *popup, *buffer;
    uint32_t serial;
    int ack, geometryWidth, geometryHeight, scale;
    int pendingMaxWidth, pendingMaxHeight, maxWidth, maxHeight;
    int damageStep, damageX, damageY, damageWidth, damageHeight;
};
static struct wl_display*display;static unsigned phases,draws;
static void destroy(struct wl_client*c,struct wl_resource*r){wl_resource_destroy(r);}
#ifdef MINE_TEST_PRESENTATION_TIME
#include "wayland_timing_peer.h"
static int presentationMode;
#endif
static void configure(struct Window*w,int width,int height,int active,unsigned modes){struct wl_array states;wl_array_init(&states);if(active){uint32_t*p=wl_array_add(&states,4);CHECK(p);*p=XDG_TOPLEVEL_STATE_ACTIVATED;}for(unsigned i=1;i<32;i++)if(modes&(1u<<i)){uint32_t*p=wl_array_add(&states,4);CHECK(p);*p=i;}xdg_toplevel_send_configure(w->top,width,height,&states);wl_array_release(&states);w->serial=wl_display_next_serial(display);w->pendingMaxWidth=modes&(1u<<XDG_TOPLEVEL_STATE_MAXIMIZED)?width:0;w->pendingMaxHeight=modes&(1u<<XDG_TOPLEVEL_STATE_MAXIMIZED)?height:0;xdg_surface_send_configure(w->shell,w->serial);}
static void closeSurface(struct wl_client *client, struct wl_resource *resource) {
    struct Window *window = wl_resource_get_user_data(resource);
    CHECK(window->ack);
    CHECK(!window->damageStep || window->damageStep == 6);
    const int popup = window->popup != NULL;
    wl_resource_destroy(resource);
    free(window);
    if (!popup) wl_display_terminate(display);
}
static void attach(struct wl_client*c,struct wl_resource*r,struct wl_resource*b,int32_t x,int32_t y){CHECK(x==0&&y==0);((struct Window*)wl_resource_get_user_data(r))->buffer=b;}
static void damage(struct wl_client*c,struct wl_resource*r,int32_t x,int32_t y,int32_t w,int32_t h){
    struct Window *window=wl_resource_get_user_data(r);
    window->damageX=x; window->damageY=y; window->damageWidth=w; window->damageHeight=h;
}
static void checkDamage(struct Window *w,struct wl_shm_buffer *buffer) {
    int step=w->damageStep++;
    CHECK(wl_shm_buffer_get_width(buffer)==134 && wl_shm_buffer_get_height(buffer)==22);
    if(step==1 || step==5) {
        CHECK(w->damageX==0 && w->damageY==0 && w->damageWidth==134 && w->damageHeight==22);
    } else if(step==2 || step==3) {
        int x=step==2 ? 17 : 128;
        CHECK(w->damageX<=x && x<w->damageX+w->damageWidth && w->damageWidth<32);
        CHECK(w->damageY==(step==2 ? 2 : 19) && w->damageHeight==1);
    } else {
        CHECK(0);
    }
    wl_shm_buffer_begin_access(buffer);
    const uint32_t *pixels=wl_shm_buffer_get_data(buffer);
    for(int i=0;i<134*22;++i) {
        uint32_t expected=0xff102030;
        if(step>=2 && i==2*134+17) expected=0xffabcdef;
        if(step>=3 && i==19*134+128) expected=0xff456789;
        CHECK(pixels[i]==expected);
    }
    wl_shm_buffer_end_access(buffer);
    w->damageWidth=0;
    w->damageHeight=0;
}
static void region(struct wl_client*c,struct wl_resource*r,struct wl_resource*q){}
static void commit(struct wl_client *client, struct wl_resource *resource) {
    struct Window *w = wl_resource_get_user_data(resource);
    if (!w->serial && w->top) {
#ifdef MINE_TEST_PRESENTATION_TIME
        if (presentationMode) {
            configure(w, 32, 32, 0, 1u << XDG_TOPLEVEL_STATE_RESIZING);
            return;
        }
#endif
        configure(w, 0, 0, 0, 0);
        return;
    }
    if (!w->serial && w->popup) {
        xdg_popup_send_configure(w->popup, 0, 0, 16, 16);
        w->serial = wl_display_next_serial(display);
        xdg_surface_send_configure(w->shell, w->serial);
        return;
    }
    if (!w->buffer) {
        if (w->damageStep == 4) {
            CHECK(!w->damageWidth && !w->damageHeight);
            ++w->damageStep;
        }
        return;
    }
    struct wl_shm_buffer *buffer = wl_shm_buffer_get(w->buffer);
    CHECK(w->ack && buffer);
    CHECK(w->geometryWidth * w->scale == wl_shm_buffer_get_width(buffer) &&
          w->geometryHeight * w->scale == wl_shm_buffer_get_height(buffer));
    CHECK(!w->maxWidth || w->geometryWidth == w->maxWidth);
    CHECK(!w->maxHeight || w->geometryHeight == w->maxHeight);
    if (w->damageStep) checkDamage(w, buffer);
    wl_buffer_send_release(w->buffer);
    w->buffer = NULL;
    ++draws;
#ifdef MINE_TEST_PRESENTATION_TIME
    if (presentationMode)
        presentationCommit();
#endif
}
static void bufferScale(struct wl_client *client, struct wl_resource *surface, int32_t scale) {
    mineFixtureBufferScale(client, surface, scale);
    ((struct Window *)wl_resource_get_user_data(surface))->scale = scale;
}
static const struct wl_surface_interface surfaceMethods={.destroy=closeSurface,.attach=attach,.damage=damage,.frame=mineFixtureFrame,.commit=commit,.damage_buffer=damage,.set_opaque_region=region,.set_input_region=region,.set_buffer_transform=mineFixtureBufferTransform,.set_buffer_scale=bufferScale,.offset=mineFixtureOffset};
static void createSurface(struct wl_client*c,struct wl_resource*r,uint32_t id){struct Window*w=calloc(1,sizeof(*w));CHECK(w);w->scale=1;w->surface=wl_resource_create(c,&wl_surface_interface,4,id);CHECK(w->surface);wl_resource_set_implementation(w->surface,&surfaceMethods,w,NULL);}
static void regionRect(struct wl_client*c,struct wl_resource*r,int32_t x,int32_t y,int32_t w,int32_t h){}
static const struct wl_region_interface regionMethods={.destroy=destroy,.add=regionRect,.subtract=regionRect};
static void createRegion(struct wl_client*c,struct wl_resource*r,uint32_t id){struct wl_resource*q=wl_resource_create(c,&wl_region_interface,1,id);wl_resource_set_implementation(q,&regionMethods,NULL,NULL);}
static const struct wl_compositor_interface compositorMethods={.create_surface=createSurface,.create_region=createRegion};
static void bindCompositor(struct wl_client*c,void*d,uint32_t v,uint32_t id){struct wl_resource*r=wl_resource_create(c,&wl_compositor_interface,4,id);wl_resource_set_implementation(r,&compositorMethods,NULL,NULL);}
static void title(struct wl_client*c,struct wl_resource*r,const char*t){
    struct Window *w=wl_resource_get_user_data(r);
    if(!strcmp(t,"damage-probe")) {
        w->damageStep=1;
    } else if(!strncmp(t,"cf:",3)) {
        int phase,width,height,active;
        unsigned modes;
        CHECK(sscanf(t,"cf:%d:%d:%d:%d:%u",&phase,&width,&height,&active,&modes)==5);
        configure(w,width,height,active,modes);
        phases++;
        printf("configure:%d:%d:%d:%d:%u\n",phase,width,height,active,modes);
        fflush(stdout);
    }
}
static void appId(struct wl_client*c,struct wl_resource*r,const char*t){}
static void topParent(struct wl_client*c,struct wl_resource*r,struct wl_resource*q){}
static void limits(struct wl_client*c,struct wl_resource*r,int32_t w,int32_t h){}
static const struct xdg_toplevel_interface topMethods={.destroy=destroy,.set_title=title,.set_app_id=appId,.set_parent=topParent,.set_min_size=limits,.set_max_size=limits};
static void getTop(struct wl_client*c,struct wl_resource*r,uint32_t id){struct Window*w=wl_resource_get_user_data(r);w->top=wl_resource_create(c,&xdg_toplevel_interface,wl_resource_get_version(r),id);wl_resource_set_implementation(w->top,&topMethods,w,NULL);}
static void getPopup(struct wl_client *client, struct wl_resource *shell, uint32_t id,
                     struct wl_resource *parent, struct wl_resource *positioner) {
    static const struct xdg_popup_interface methods = {.destroy = destroy};
    struct Window *window = wl_resource_get_user_data(shell);
    window->popup = wl_resource_create(client, &xdg_popup_interface, wl_resource_get_version(shell), id);
    CHECK(window->popup);
    wl_resource_set_implementation(window->popup, &methods, window, NULL);
}
static void geometry(struct wl_client*c,struct wl_resource*r,int32_t x,int32_t y,int32_t w,int32_t h){CHECK(x==0&&y==0&&w>0&&h>0);struct Window*p=wl_resource_get_user_data(r);p->geometryWidth=w;p->geometryHeight=h;}
static void ack(struct wl_client*c,struct wl_resource*r,uint32_t serial){struct Window*w=wl_resource_get_user_data(r);CHECK(serial==w->serial);w->ack=1;w->maxWidth=w->pendingMaxWidth;w->maxHeight=w->pendingMaxHeight;}
static const struct xdg_surface_interface shellMethods={.destroy=destroy,.get_toplevel=getTop,.get_popup=getPopup,.set_window_geometry=geometry,.ack_configure=ack};
static void getShell(struct wl_client*c,struct wl_resource*r,uint32_t id,struct wl_resource*surface){struct Window*w=wl_resource_get_user_data(surface);w->shell=wl_resource_create(c,&xdg_surface_interface,wl_resource_get_version(r),id);wl_resource_set_implementation(w->shell,&shellMethods,w,NULL);}
static void positionerValue(struct wl_client *client, struct wl_resource *resource, uint32_t value) {}
static void createPositioner(struct wl_client *client, struct wl_resource *wm, uint32_t id) {
    static const struct xdg_positioner_interface methods = {
        .destroy = destroy, .set_size = limits, .set_anchor_rect = regionRect,
        .set_anchor = positionerValue, .set_gravity = positionerValue,
        .set_constraint_adjustment = positionerValue, .set_offset = limits,
    };
    struct wl_resource *positioner = wl_resource_create(client, &xdg_positioner_interface, wl_resource_get_version(wm), id);
    CHECK(positioner);
    wl_resource_set_implementation(positioner, &methods, NULL, NULL);
}
static void pong(struct wl_client*c,struct wl_resource*r,uint32_t serial){}
static const struct xdg_wm_base_interface wmMethods={.destroy=destroy,.create_positioner=createPositioner,.get_xdg_surface=getShell,.pong=pong};
static void bindWM(struct wl_client*c,void*d,uint32_t v,uint32_t id){struct wl_resource*r=wl_resource_create(c,&xdg_wm_base_interface,v<6?v:6,id);wl_resource_set_implementation(r,&wmMethods,NULL,NULL);}
static void noChild(struct wl_client*c,struct wl_resource*r,uint32_t id,struct wl_resource*a,struct wl_resource*b){CHECK(0);}
static const struct wl_subcompositor_interface subMethods={.destroy=destroy,.get_subsurface=noChild};
static void bindSub(struct wl_client*c,void*d,uint32_t v,uint32_t id){struct wl_resource*r=wl_resource_create(c,&wl_subcompositor_interface,1,id);wl_resource_set_implementation(r,&subMethods,NULL,NULL);}
int main(int argc, char **argv) {
    display = wl_display_create();
    CHECK(display && wl_display_init_shm(display) == 0);
    CHECK(wl_global_create(display, &wl_compositor_interface, 4, NULL, bindCompositor));
    CHECK(wl_global_create(display, &xdg_wm_base_interface, 6, NULL, bindWM));
    CHECK(wl_global_create(display, &wl_subcompositor_interface, 1, NULL, bindSub));
#ifdef MINE_TEST_PRESENTATION_TIME
    presentationMode = argc == 2 && !strcmp(argv[1], "presentation");
    if (presentationMode) {
        CHECK(wl_global_create(display, &wl_output_interface, 2, NULL, bindTimingOutput));
        CHECK(wl_global_create(display, &wp_presentation_interface, 3, NULL, bindTiming));
    }
#endif
    CHECK(wl_display_add_socket(display, "mine-configure") == 0);
    puts("ready");
    fflush(stdout);
    wl_display_run(display);
    printf("done:phases=%u draws=%u\n", phases, draws);
#ifdef MINE_TEST_PRESENTATION_TIME
    if (presentationMode)
        CHECK(draws == 4 && timingRequestCount == 4);
    else
#endif
        CHECK(phases >= 20 && draws >= 10);
    wl_display_destroy_clients(display);
    wl_display_destroy(display);
    return 0;
}
