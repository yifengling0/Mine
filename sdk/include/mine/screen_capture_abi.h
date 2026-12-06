/* SPDX-License-Identifier: MIT -- authorized screen frames and explicit frame ownership. */
#pragma once
#include <stddef.h>
#include <stdint.h>
#include "capture_abi.h"
#include "decode_abi.h"
enum { MINE_SCREEN_TIMEOUT=100, MINE_SCREEN_CANCELLED=101,
       MINE_SCREEN_MEMORY_CPU=1, MINE_SCREEN_MEMORY_MEMFD=2, MINE_SCREEN_MEMORY_DMABUF=3 };
enum { MINE_SCREEN_SOURCE_DISPLAY=0, MINE_SCREEN_SOURCE_OWN_WINDOW=1 };
enum { MINE_SCREEN_MATRIX_ITU_709=0, MINE_SCREEN_MATRIX_ITU_601=1, MINE_SCREEN_MATRIX_SMPTE_240M=2 };
typedef struct {
    uint32_t struct_size;
    union { uint32_t display_id, window_id; };
    uint32_t display_count;
    int32_t logical_x,logical_y;
    uint32_t logical_width,logical_height,preferred_pixel_width,preferred_pixel_height;
    uint32_t crop_x,crop_y_from_bottom,crop_width,crop_height;
    uint32_t output_width,output_height,pixel_format;
    uint32_t max_rate_numerator,max_rate_denominator,captures_cursor,discards_late;
    double input_scale; /* zero means 1.0; applies when output dimensions are absent. */
    uint32_t scaling_mode; /* 0: resize, 1: centered aspect fill. */
    uint32_t source_kind; /* Previously reserved, zero preserves existing callers. */
    uint32_t color_matrix;
} mine_screen_request;
#define MINE_SCREEN_REQUEST_BASE_SIZE offsetof(mine_screen_request, color_matrix)
typedef struct {
    const void *data; /* Borrowed until frame_release(token), or NULL for token-only copy. */
    uint64_t size,offset,modifier;
    int32_t fd; /* Borrowed descriptor, -1 when absent. Do not close or mutate. */
    uint32_t stride;
} mine_screen_plane;
typedef struct {
    uint64_t token; /* Exactly one frame_release() per successful next(). */
    int64_t pts_nanoseconds,duration_nanoseconds;
    uint32_t width,height,source_width,source_height,pixel_format,memory_type,plane_count,flags;
    uint32_t source_pixel_format,reserved; /* Plane layout identity before crop/conversion. */
    mine_screen_plane planes[4];
    int32_t acquire_fence_fd,drm_render_fd; /* -1 when absent; descriptors owned by token. */
} mine_screen_frame;
typedef struct { void *data;uint64_t stride,capacity; } mine_screen_destination;
typedef struct { uint64_t received,delivered,dropped,cpu_snapshot_bytes,cpu_output_bytes; } mine_screen_stats;
#ifdef __cplusplus
extern "C" {
#endif
int32_t mine_host_capture_screen_available(uint32_t *cursor_modes);
int32_t mine_host_capture_screen_create(void **owner);
int32_t mine_host_capture_screen_start(void *owner,const mine_screen_request *request);
int32_t mine_host_capture_screen_next(void *owner,uint32_t timeout_milliseconds,mine_screen_frame *frame);
int32_t mine_host_capture_screen_frame_copy(uint64_t token,const mine_screen_destination planes[3]);
/* Independent retained CV backing, with hardware planes left unmapped. */
int32_t mine_host_capture_screen_frame_image(uint64_t token,mine_decode_image *image);
/* received, live leases, releases, requeues, fences, CV handoffs, CPU maps */
void mine_host_capture_screen_gpu_stats(uint64_t *values,uint32_t count);
void mine_host_capture_screen_frame_release(uint64_t token);
void mine_host_capture_screen_stop(void *owner);
void mine_host_capture_screen_close(void *owner);
int32_t mine_host_capture_screen_stats(void *owner,mine_screen_stats *stats);
uint64_t mine_host_capture_screen_error(void *owner,char *bytes,uint64_t capacity);
#ifdef __cplusplus
}
#endif
