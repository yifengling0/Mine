/* SPDX-License-Identifier: MIT -- opaque host/guest graphics handles. */
#pragma once
#include "../OpenGL/OpenGL.h"
#ifdef __cplusplus
extern "C" {
#endif
CGLError mine_cgl_choose(const CGLPixelFormatAttribute *,CGLPixelFormatObj *,GLint *);
CGLError mine_cgl_describe(CGLPixelFormatObj,GLint,CGLPixelFormatAttribute,GLint *);
CGLPixelFormatObj mine_cgl_format_retain(CGLPixelFormatObj);
void mine_cgl_format_release(CGLPixelFormatObj);
CGLError mine_cgl_create(CGLPixelFormatObj,CGLContextObj,CGLContextObj *);
CGLContextObj mine_cgl_retain(CGLContextObj);
GLuint mine_cgl_retain_count(CGLContextObj);
void mine_cgl_release(CGLContextObj);
CGLError mine_cgl_current_set(CGLContextObj);
CGLContextObj mine_cgl_current_get(void);
CGLPixelFormatObj mine_cgl_format_get(CGLContextObj);
CGLError mine_cgl_lock(CGLContextObj);
CGLError mine_cgl_unlock(CGLContextObj);
CGLError mine_cgl_flush(CGLContextObj);
CGLError mine_cgl_parameter(CGLContextObj,CGLContextParameter,GLint *,int);
CGLError mine_cgl_drawable(CGLContextObj,int32_t,int32_t,int);
/* Layer drawing moves the context between the view and the renderer. */
void mine_cgl_use_layer_context(CGLContextObj);
/* 1: direct Wayland EGL, 0: bitmap fallback, negative: CGLError. Geometry is
 * in parent surface coordinates, scale gives the integer backing pixel ratio. */
int mine_cgl_window(CGLContextObj,int64_t,int32_t,int32_t,int32_t,int32_t,int32_t,int);
CGLError mine_cgl_display(CGLContextObj, CGLPixelFormatObj, uint32_t *display);
int mine_cgl_direct(CGLContextObj);
int mine_cgl_present_stats(CGLContextObj,uint64_t *,uint64_t *);
int mine_cgl_copy_frame(CGLContextObj,uint32_t *,size_t,int32_t *,int32_t *,uint64_t *);
int mine_gl_accelerated(void);
CGLError mine_cgl_upload_2d(CGLContextObj,GLenum,GLenum,GLsizei,GLsizei,GLenum,GLenum,
                           const void *,uint32_t,uint32_t);
/* 1 imported; 0 known unsupported (caller performs explicit CPU fallback);
 * negative CGLError denotes an actual synchronization/import failure. */
int mine_cgl_import_decode(CGLContextObj,GLenum,GLenum,GLsizei,GLsizei,GLenum,GLenum,uintptr_t,uint32_t);
typedef struct mine_cgl_video_counters {
 uint32_t size,reserved;
 uint64_t imports,direct_draws,fallback_draws,cpu_uploads,pending_reads,unsafe_reads,generation,live_bindings;
} mine_cgl_video_counters;
int mine_cgl_video_stats(CGLContextObj,mine_cgl_video_counters *);
void *mine_gl_proc(const char *);
void *mine_glu_proc(const char *);
/* A CoreVideo-owned rectangle texture in the supplied CGL share group.
 * Write accepts CPU BGRA bytes and requires a current context in that group.
 * Release transfers the resource to the owning GL group even off-thread. */
CGLError mine_host_cgl_cv_texture_write(CGLContextObj,GLsizei,GLsizei,const void *,uint32_t,
                                       uintptr_t *,GLuint *);
CGLError mine_host_cgl_cv_texture_import(CGLContextObj,uint64_t,uintptr_t *,GLuint *);
void mine_host_cgl_cv_texture_release(CGLContextObj,uintptr_t);
#ifdef __cplusplus
}
#endif
