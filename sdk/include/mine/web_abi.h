/* SPDX-License-Identifier: MIT */
#pragma once
#include <stddef.h>
#include <stdint.h>
#define MINE_WEB_MAX_SIDE 8192
#define MINE_WEB_MAX_PIXELS (16 * 1024 * 1024)
#define MINE_WEB_MAX_BYTES (32 * 1024 * 1024)
enum { MINE_WEB_DISABLE_JAVASCRIPT=1u<<3, MINE_WEB_DISABLE_IMAGES=1u<<4,
       MINE_WEB_DISABLE_SCRIPT_WINDOWS=1u<<5, MINE_WEB_DISABLE_FULLSCREEN=1u<<6,
       MINE_WEB_TRANSPARENT_BACKGROUND=1u<<7 };
#ifdef __cplusplus
extern "C" {
#endif
int mine_web_render(const void *html, size_t length, const char *base_url, int width, int height,
                    uint32_t *pixels);
int mine_web_render_configured(const void *,size_t,const char *,int,int,uint32_t *,uint32_t);
#ifdef __cplusplus
}
#endif
