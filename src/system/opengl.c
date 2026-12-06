/* SPDX-License-Identifier: MIT */
#include <mine/opengl_abi.h>
extern CGLError mine_host_cgl_choose(const CGLPixelFormatAttribute *,CGLPixelFormatObj *,GLint *);
extern CGLError mine_host_cgl_describe(CGLPixelFormatObj,GLint,CGLPixelFormatAttribute,GLint *);
extern CGLPixelFormatObj mine_host_cgl_format_retain(CGLPixelFormatObj);
extern void mine_host_cgl_format_release(CGLPixelFormatObj);
extern CGLError mine_host_cgl_create(CGLPixelFormatObj,CGLContextObj,CGLContextObj *);
extern CGLContextObj mine_host_cgl_retain(CGLContextObj);
extern GLuint mine_host_cgl_retain_count(CGLContextObj);
extern void mine_host_cgl_release(CGLContextObj);
extern CGLError mine_host_cgl_current_set(CGLContextObj);
extern CGLContextObj mine_host_cgl_current_get(void);
extern CGLPixelFormatObj mine_host_cgl_format_get(CGLContextObj);
extern CGLError mine_host_cgl_lock(CGLContextObj);
extern CGLError mine_host_cgl_unlock(CGLContextObj);
extern CGLError mine_host_cgl_flush(CGLContextObj);
extern CGLError mine_host_cgl_parameter(CGLContextObj,CGLContextParameter,GLint *,int);
extern CGLError mine_host_cgl_drawable(CGLContextObj,int32_t,int32_t,int);
extern void mine_host_cgl_use_layer_context(CGLContextObj);
extern int mine_host_cgl_window(CGLContextObj,int64_t,int32_t,int32_t,int32_t,int32_t,int32_t,int);
extern CGLError mine_host_cgl_display(CGLContextObj, CGLPixelFormatObj, uint32_t *);
extern int mine_host_cgl_direct(CGLContextObj);
extern int mine_host_cgl_present_stats(CGLContextObj,uint64_t *,uint64_t *);
extern int mine_host_cgl_copy_frame(CGLContextObj,uint32_t *,size_t,int32_t *,int32_t *,uint64_t *);
extern int mine_host_gl_accelerated(void);
extern void *mine_host_gl_proc(const char *);
extern void *mine_host_glu_proc(const char *);
extern CGLError mine_host_cgl_upload_2d(CGLContextObj,GLenum,GLenum,GLsizei,GLsizei,
                                      GLenum,GLenum,const void *,uint32_t,uint32_t);
CGLError mine_cgl_choose(const CGLPixelFormatAttribute *a,CGLPixelFormatObj *f,GLint *n) { return mine_host_cgl_choose(a,f,n); }
CGLError mine_cgl_describe(CGLPixelFormatObj f,GLint s,CGLPixelFormatAttribute a,GLint *v) { return mine_host_cgl_describe(f,s,a,v); }
CGLPixelFormatObj mine_cgl_format_retain(CGLPixelFormatObj f) { return mine_host_cgl_format_retain(f); }
void mine_cgl_format_release(CGLPixelFormatObj f) { mine_host_cgl_format_release(f); }
CGLError mine_cgl_create(CGLPixelFormatObj f,CGLContextObj s,CGLContextObj *c) { return mine_host_cgl_create(f,s,c); }
CGLContextObj mine_cgl_retain(CGLContextObj c) { return mine_host_cgl_retain(c); }
GLuint mine_cgl_retain_count(CGLContextObj c) { return mine_host_cgl_retain_count(c); }
void mine_cgl_release(CGLContextObj c) { mine_host_cgl_release(c); }
CGLError mine_cgl_current_set(CGLContextObj c) { return mine_host_cgl_current_set(c); }
CGLContextObj mine_cgl_current_get(void) { return mine_host_cgl_current_get(); }
CGLPixelFormatObj mine_cgl_format_get(CGLContextObj c) { return mine_host_cgl_format_get(c); }
CGLError mine_cgl_lock(CGLContextObj c) { return mine_host_cgl_lock(c); }
CGLError mine_cgl_unlock(CGLContextObj c) { return mine_host_cgl_unlock(c); }
CGLError mine_cgl_flush(CGLContextObj c) { return mine_host_cgl_flush(c); }
CGLError mine_cgl_parameter(CGLContextObj c,CGLContextParameter p,GLint *v,int set) { return mine_host_cgl_parameter(c,p,v,set); }
CGLError mine_cgl_drawable(CGLContextObj c,int32_t w,int32_t h,int a) { return mine_host_cgl_drawable(c,w,h,a); }
void mine_cgl_use_layer_context(CGLContextObj c) { mine_host_cgl_use_layer_context(c); }
int mine_cgl_window(CGLContextObj c,int64_t n,int32_t x,int32_t y,int32_t w,int32_t h,int32_t s,int a) { return mine_host_cgl_window(c,n,x,y,w,h,s,a); }
CGLError mine_cgl_display(CGLContextObj context, CGLPixelFormatObj format, uint32_t *display) {
    return mine_host_cgl_display(context, format, display);
}
int mine_cgl_direct(CGLContextObj c) { return mine_host_cgl_direct(c); }
int mine_cgl_present_stats(CGLContextObj c,uint64_t *s,uint64_t *r) { return mine_host_cgl_present_stats(c,s,r); }
int mine_cgl_copy_frame(CGLContextObj c,uint32_t *pixels,size_t capacity,int32_t *w,int32_t *h,uint64_t *serial) { return mine_host_cgl_copy_frame(c,pixels,capacity,w,h,serial); }
int mine_gl_accelerated(void) { return mine_host_gl_accelerated(); }
void *mine_gl_proc(const char *s) { return mine_host_gl_proc(s); }
void *mine_glu_proc(const char *s) { return mine_host_glu_proc(s); }
CGLError mine_cgl_upload_2d(CGLContextObj c,GLenum target,GLenum internalFormat,GLsizei w,
    GLsizei h,GLenum format,GLenum type,const void *data,uint32_t stride,uint32_t elementBytes) {
    return mine_host_cgl_upload_2d(c,target,internalFormat,w,h,format,type,data,stride,elementBytes);
}

extern int mine_host_cgl_import_decode(CGLContextObj,GLenum,GLenum,GLsizei,GLsizei,GLenum,GLenum,uintptr_t,uint32_t);
int mine_cgl_import_decode(CGLContextObj c,GLenum target,GLenum internal,GLsizei w,GLsizei h,GLenum format,GLenum type,uintptr_t frame,uint32_t plane){return mine_host_cgl_import_decode(c,target,internal,w,h,format,type,frame,plane);}

extern int mine_host_cgl_video_stats(CGLContextObj,mine_cgl_video_counters *);
int mine_cgl_video_stats(CGLContextObj c,mine_cgl_video_counters *out){return mine_host_cgl_video_stats(c,out);}
