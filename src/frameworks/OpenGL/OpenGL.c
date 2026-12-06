/* SPDX-License-Identifier: MIT */
#include <OpenGL/OpenGL.h>
#include <OpenGL/glu.h>
#include <mine/opengl_abi.h>
#include <mine/pixel_abi.h>
#include <CoreFoundation/CoreFoundation.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <pthread.h>
CGLError CGLChoosePixelFormat(const CGLPixelFormatAttribute *a,CGLPixelFormatObj *f,GLint *n) { return mine_cgl_choose(a,f,n); }
CGLError CGLDescribePixelFormat(CGLPixelFormatObj f,GLint s,CGLPixelFormatAttribute a,GLint *v) { return mine_cgl_describe(f,s,a,v); }
CGLPixelFormatObj CGLRetainPixelFormat(CGLPixelFormatObj f) { return mine_cgl_format_retain(f); }
void CGLReleasePixelFormat(CGLPixelFormatObj f) { mine_cgl_format_release(f); }
CGLError CGLDestroyPixelFormat(CGLPixelFormatObj f) { if(!f)return kCGLBadPixelFormat;CGLReleasePixelFormat(f);return kCGLNoError; }
CGLError CGLCreateContext(CGLPixelFormatObj f,CGLContextObj s,CGLContextObj *c) { return mine_cgl_create(f,s,c); }
CGLContextObj CGLRetainContext(CGLContextObj c) { return mine_cgl_retain(c); }
GLuint CGLGetContextRetainCount(CGLContextObj c) { return mine_cgl_retain_count(c); }
void CGLReleaseContext(CGLContextObj c) { mine_cgl_release(c); }
CGLError CGLDestroyContext(CGLContextObj c) { if(!c)return kCGLBadContext;CGLReleaseContext(c);return kCGLNoError; }
CGLError CGLSetCurrentContext(CGLContextObj c) { return mine_cgl_current_set(c); }
CGLContextObj CGLGetCurrentContext(void) { return mine_cgl_current_get(); }
CGLPixelFormatObj CGLGetPixelFormat(CGLContextObj c) { return mine_cgl_format_get(c); }
CGLError CGLLockContext(CGLContextObj c) { return mine_cgl_lock(c); }
CGLError CGLUnlockContext(CGLContextObj c) { return mine_cgl_unlock(c); }
CGLError CGLFlushDrawable(CGLContextObj c) { return mine_cgl_flush(c); }
CGLError CGLSetParameter(CGLContextObj c,CGLContextParameter p,const GLint *v) { return mine_cgl_parameter(c,p,(GLint *)v,1); }
CGLError CGLEnable(CGLContextObj c,CGLContextEnable cap) {
    GLint value=1; return mine_cgl_parameter(c,(CGLContextParameter)cap,&value,3);
}
CGLError CGLDisable(CGLContextObj c,CGLContextEnable cap) {
    GLint value=0; return mine_cgl_parameter(c,(CGLContextParameter)cap,&value,3);
}
CGLError CGLIsEnabled(CGLContextObj c,CGLContextEnable cap,GLint *value) {
    return mine_cgl_parameter(c,(CGLContextParameter)cap,value,2);
}
CGLError CGLGetParameter(CGLContextObj c,CGLContextParameter p,GLint *v) { return mine_cgl_parameter(c,p,v,0); }
CGLError CGLTexImageIOSurface2D(CGLContextObj c,GLenum target,GLenum internalFormat,
    GLsizei width,GLsizei height,GLenum format,GLenum type,IOSurfaceRef surface,GLuint plane) {
    if (!c) return kCGLBadContext;
    if (!surface) return kCGLBadAddress;
    CFRetain((CFTypeRef)surface);
    uintptr_t hardware=mine_cv_surface_decode_frame(surface);
    if(hardware){int direct=mine_cgl_import_decode(c,target,internalFormat,width,height,format,type,hardware,plane);if(direct){CFRelease((CFTypeRef)surface);return direct>0?kCGLNoError:(CGLError)-direct;}}
    mine_cv_plane data;
    CGLError result = kCGLBadValue;
    if (!mine_cv_surface_get_plane(surface,plane,&data) && width>0 && height>0 &&
        (uint32_t)width<=data.width && (uint32_t)height<=data.height)
        result=mine_cgl_upload_2d(c,target,internalFormat,width,height,format,type,
                                  data.data,data.bytes_per_row,data.bytes_per_element);
    CFRelease((CFTypeRef)surface);
    return result;
}
const char *CGLErrorString(CGLError e) {
    static const char *names[]={"invalid attribute","invalid property","invalid pixel format","invalid renderer info",
        "invalid context","invalid drawable","invalid display","invalid state","invalid value","incompatible objects",
        "invalid enumeration","invalid offscreen drawable","invalid fullscreen drawable","invalid window","invalid address",
        "invalid code module","allocation failed","display connection failed"};
    return e==kCGLNoError ? "no error" : e>=kCGLBadAttribute && e<=kCGLBadConnection ? names[e-kCGLBadAttribute] : "unknown error";
}
typedef struct { int refs; GLint displayMask, count; } MineRendererInfo;
CGLError CGLQueryRendererInfo(GLuint displayMask,CGLRendererInfoObj *rend,GLint *nRend) {
    if(!rend || !nRend) return kCGLBadValue;
    *rend=NULL;*nRend=0;
    MineRendererInfo *info=calloc(1,sizeof(*info));
    if(!info) return kCGLBadAlloc;
    info->refs=1;info->displayMask=(GLint)displayMask;info->count=1;
    *rend=(CGLRendererInfoObj)info;*nRend=1;
    return kCGLNoError;
}
CGLError CGLDestroyRendererInfo(CGLRendererInfoObj rend) {
    MineRendererInfo *info=(MineRendererInfo *)rend;
    if(!info) return kCGLBadRendererInfo;
    if(--info->refs<=0) free(info);
    return kCGLNoError;
}
CGLError CGLDescribeRenderer(CGLRendererInfoObj rend,GLint rendNum,CGLRendererProperty prop,GLint *value) {
    MineRendererInfo *info=(MineRendererInfo *)rend;
    if(!info || !value) return kCGLBadValue;
    if(rendNum<0 || rendNum>=info->count) return kCGLBadValue;
    switch(prop) {
        case kCGLRPOffScreen:*value=1;break;
        case kCGLRPRendererID:*value=0x00022600;break;
        case kCGLRPAccelerated:*value=mine_gl_accelerated()!=0;break;
        case kCGLRPVideoMemory:*value=512*1024*1024;break;
        case kCGLRPTextureMemory:*value=512*1024*1024;break;
        case kCGLRPDisplayMask:*value=info->displayMask;break;
        case kCGLRPRendererCount:*value=info->count;break;
        case kCGLRPOnline:*value=1;break;
        case kCGLRPVideoMemoryMegabytes:*value=512;break;
        case kCGLRPTextureMemoryMegabytes:*value=512;break;
        default:return kCGLBadProperty;
    }
    return kCGLNoError;
}
CGLShareGroupObj CGLGetShareGroup(CGLContextObj context) {
    return context ? (CGLShareGroupObj)context : NULL;
}
static pthread_mutex_t screenLock=PTHREAD_MUTEX_INITIALIZER;
static struct { CGLContextObj ctx; GLint screen; } screens[32];
CGLError CGLGetVirtualScreen(CGLContextObj context,GLint *screen) {
    if(!context || !screen) return kCGLBadValue;
    *screen=0;
    pthread_mutex_lock(&screenLock);
    for(int i=0;i<32;++i) if(screens[i].ctx==context) { *screen=screens[i].screen; break; }
    pthread_mutex_unlock(&screenLock);
    return kCGLNoError;
}
CGLError CGLSetVirtualScreen(CGLContextObj context,GLint screen) {
    if(!context || screen<0) return kCGLBadValue;
    pthread_mutex_lock(&screenLock);
    int slot=-1;
    for(int i=0;i<32;++i) {
        if(screens[i].ctx==context) { slot=i; break; }
        if(slot<0 && !screens[i].ctx) slot=i;
    }
    if(slot>=0) { screens[slot].ctx=context; screens[slot].screen=screen; }
    pthread_mutex_unlock(&screenLock);
    return slot>=0 ? kCGLNoError : kCGLBadAlloc;
}
void *CGLGetProcAddress(const char *name) {
    if(!name || !name[0]) return NULL;
    static const struct { const char *name;void *pointer; } extensions[]={
        {"glBindFramebufferEXT",glBindFramebufferEXT},{"glBindRenderbufferEXT",glBindRenderbufferEXT},
        {"glCheckFramebufferStatusEXT",glCheckFramebufferStatusEXT},{"glDeleteFramebuffersEXT",glDeleteFramebuffersEXT},
        {"glDeleteRenderbuffersEXT",glDeleteRenderbuffersEXT},{"glFramebufferRenderbufferEXT",glFramebufferRenderbufferEXT},
        {"glFramebufferTexture2DEXT",glFramebufferTexture2DEXT},{"glGenFramebuffersEXT",glGenFramebuffersEXT},
        {"glGenRenderbuffersEXT",glGenRenderbuffersEXT},{"glGetFramebufferAttachmentParameterivEXT",glGetFramebufferAttachmentParameterivEXT},
        {"glIsRenderbufferEXT",glIsRenderbufferEXT},{"glRenderbufferStorageEXT",glRenderbufferStorageEXT},
        {"glBlendFuncSeparateEXT",glBlendFuncSeparateEXT},
        {"glLoadTransposeMatrixd",glLoadTransposeMatrixd},{"glTexCoord2i",glTexCoord2i},{"gluErrorString",gluErrorString},
        {"gluNewTess",gluNewTess},{"gluDeleteTess",gluDeleteTess},{"gluTessBeginPolygon",gluTessBeginPolygon},
        {"gluTessEndPolygon",gluTessEndPolygon},{"gluTessBeginContour",gluTessBeginContour},{"gluTessEndContour",gluTessEndContour},
        {"gluTessVertex",gluTessVertex},{"gluTessNormal",gluTessNormal},{"gluTessProperty",gluTessProperty},
        {"gluGetTessProperty",gluGetTessProperty},{"gluTessCallback",gluTessCallback},{"gluPickMatrix",gluPickMatrix},
        {"glInsertEventMarkerEXT",glInsertEventMarkerEXT},{"glPushGroupMarkerEXT",glPushGroupMarkerEXT},
        {"glPopGroupMarkerEXT",glPopGroupMarkerEXT}
    };
    for (size_t index=0;index<sizeof(extensions)/sizeof(*extensions);++index)
        if (!strcmp(name,extensions[index].name))return extensions[index].pointer;
    void *p=mine_gl_proc(name);
    if(!p) {
        size_t n=strlen(name);
        if(n>3 && n<128 && !strcmp(name+n-3,"ARB")) {
            char core[128];memcpy(core,name,n-3);core[n-3]=0;
            p=mine_gl_proc(core);
        }
    }
    if(!p) {
        static const struct { const char *from,*to; } aliases[]={
            {"glAttachObjectARB","glAttachShader"},
            {"glCreateProgramObjectARB","glCreateProgram"},
            {"glCreateShaderObjectARB","glCreateShader"},
            {"glUseProgramObjectARB","glUseProgram"},
            {"glDeleteObjectARB","glDeleteProgram"},
            {"glGetAttachedObjectsARB","glGetAttachedShaders"},
            {"glGetInfoLogARB","glGetProgramInfoLog"},
            {"glGetObjectParameterivARB","glGetProgramiv"},
            {NULL,NULL}
        };
        for(int i=0;aliases[i].from;++i) if(!strcmp(name,aliases[i].from)) { p=mine_gl_proc(aliases[i].to); break; }
    }
    return p;
}
static void *gl_entry(const char *name) {
    void *p=mine_gl_proc(name);
    if(!p) p=CGLGetProcAddress(name);
    if(!p) { fprintf(stderr,"mine: OpenGL entry unavailable: %s\n",name);abort(); }
    return p;
}
#define MINE_GL(ret,name,params,args) ret name params { return ((ret (*) params)gl_entry(#name)) args; }
#include <mine/gl_functions.def>
#undef MINE_GL
void glInsertEventMarkerEXT(GLsizei length,const GLchar *marker) {
    void (*insert)(GLenum,GLenum,GLuint,GLenum,GLsizei,const GLchar *)=mine_gl_proc("glDebugMessageInsert");
    if(insert)insert(GL_DEBUG_SOURCE_APPLICATION,GL_DEBUG_TYPE_MARKER,0,GL_DEBUG_SEVERITY_NOTIFICATION,
                     length==0 ? -1 : length,marker);
}
void glPushGroupMarkerEXT(GLsizei length,const GLchar *marker) {
    void (*push)(GLenum,GLuint,GLsizei,const GLchar *)=mine_gl_proc("glPushDebugGroup");
    if(push)push(GL_DEBUG_SOURCE_APPLICATION,0,length==0 ? -1 : length,marker);
}
void glPopGroupMarkerEXT(void) {
    void (*pop)(void)=mine_gl_proc("glPopDebugGroup");
    if(pop)pop();
}
void glBindFramebufferEXT(GLenum target,GLuint buffer) { glBindFramebuffer(target,buffer); }
void glBindRenderbufferEXT(GLenum target,GLuint buffer) { glBindRenderbuffer(target,buffer); }
GLenum glCheckFramebufferStatusEXT(GLenum target) { return glCheckFramebufferStatus(target); }
void glDeleteFramebuffersEXT(GLsizei count,const GLuint *buffers) { glDeleteFramebuffers(count,buffers); }
void glDeleteRenderbuffersEXT(GLsizei count,const GLuint *buffers) { glDeleteRenderbuffers(count,buffers); }
void glFramebufferRenderbufferEXT(GLenum target,GLenum attachment,GLenum renderbufferTarget,GLuint buffer) {
    glFramebufferRenderbuffer(target,attachment,renderbufferTarget,buffer);
}
void glFramebufferTexture2DEXT(GLenum target,GLenum attachment,GLenum textureTarget,GLuint texture,GLint level) {
    glFramebufferTexture2D(target,attachment,textureTarget,texture,level);
}
void glGenFramebuffersEXT(GLsizei count,GLuint *buffers) { glGenFramebuffers(count,buffers); }
void glGenRenderbuffersEXT(GLsizei count,GLuint *buffers) { glGenRenderbuffers(count,buffers); }
void glGetFramebufferAttachmentParameterivEXT(GLenum target,GLenum attachment,GLenum property,GLint *value) {
    glGetFramebufferAttachmentParameteriv(target,attachment,property,value);
}
GLboolean glIsRenderbufferEXT(GLuint buffer) { return glIsRenderbuffer(buffer); }
void glRenderbufferStorageEXT(GLenum target,GLenum format,GLsizei width,GLsizei height) {
    glRenderbufferStorageMultisample(target,0,format,width,height);
}
void glBlendFuncSeparateEXT(GLenum sourceRGB, GLenum destinationRGB, GLenum sourceAlpha, GLenum destinationAlpha) {
    glBlendFuncSeparate(sourceRGB, destinationRGB, sourceAlpha, destinationAlpha);
}
void glLoadTransposeMatrixd(const GLdouble *matrix) {
    GLdouble transposed[16];
    for (unsigned row=0;row<4;++row)for (unsigned column=0;column<4;++column)
        transposed[row*4+column]=matrix[column*4+row];
    glLoadMatrixd(transposed);
}
void glTexCoord2i(GLint s,GLint t) { glMultiTexCoord2i(GL_TEXTURE0,s,t); }
const GLubyte *gluErrorString(GLenum error) {
    const char *message;
    switch (error) {
    case GL_NO_ERROR: message="no error";break;
    case GL_INVALID_ENUM: case GLU_INVALID_ENUM: message="invalid enumerant";break;
    case GL_INVALID_VALUE: case GLU_INVALID_VALUE: message="invalid value";break;
    case GL_INVALID_OPERATION: case GLU_INVALID_OPERATION: message="invalid operation";break;
    case GL_STACK_OVERFLOW: message="stack overflow";break;
    case GL_STACK_UNDERFLOW: message="stack underflow";break;
    case GL_OUT_OF_MEMORY: case GLU_OUT_OF_MEMORY: message="out of memory";break;
    case GL_INVALID_FRAMEBUFFER_OPERATION: message="invalid framebuffer operation";break;
    case GLU_INCOMPATIBLE_GL_VERSION: message="incompatible gl version";break;
    case GLU_TESS_MISSING_BEGIN_POLYGON: message="missing gluTessBeginPolygon";break;
    case GLU_TESS_MISSING_BEGIN_CONTOUR: message="missing gluTessBeginContour";break;
    case GLU_TESS_MISSING_END_POLYGON: message="missing gluTessEndPolygon";break;
    case GLU_TESS_MISSING_END_CONTOUR: message="missing gluTessEndContour";break;
    case GLU_TESS_COORD_TOO_LARGE: message="tessellation coordinate is too large";break;
    case GLU_TESS_NEED_COMBINE_CALLBACK: message="tessellation requires a combine callback";break;
    default: return NULL;
    }
    return (const GLubyte *)message;
}
GLUtesselator *gluNewTess(void) {
    GLUtesselator *(*create)(void) = mine_glu_proc("gluNewTess");
    return create ? create() : NULL;
}
#define MINE_GLU(name, parameters, arguments) \
    void name parameters { \
        if (!tess) return; \
        void (*function) parameters = mine_glu_proc(#name); \
        if (function) function arguments; \
    }
MINE_GLU(gluDeleteTess, (GLUtesselator *tess), (tess))
MINE_GLU(gluTessBeginPolygon, (GLUtesselator *tess, void *data), (tess, data))
MINE_GLU(gluTessEndPolygon, (GLUtesselator *tess), (tess))
MINE_GLU(gluTessBeginContour, (GLUtesselator *tess), (tess))
MINE_GLU(gluTessEndContour, (GLUtesselator *tess), (tess))
MINE_GLU(gluTessVertex, (GLUtesselator *tess, GLdouble coordinates[3], void *data), (tess, coordinates, data))
MINE_GLU(gluTessNormal, (GLUtesselator *tess, GLdouble x, GLdouble y, GLdouble z), (tess, x, y, z))
MINE_GLU(gluTessProperty, (GLUtesselator *tess, GLenum property, GLdouble value), (tess, property, value))
MINE_GLU(gluGetTessProperty, (GLUtesselator *tess, GLenum property, GLdouble *value), (tess, property, value))
MINE_GLU(gluTessCallback, (GLUtesselator *tess, GLenum which, _GLUfuncptr callback), (tess, which, callback))
#undef MINE_GLU
void gluPickMatrix(GLdouble x, GLdouble y, GLdouble width, GLdouble height, const GLint viewport[4]) {
    if (width <= 0 || height <= 0 || !viewport) return;
    glTranslated((viewport[2] - 2 * (x - viewport[0])) / width,
                 (viewport[3] - 2 * (y - viewport[1])) / height, 0);
    glScaled(viewport[2] / width, viewport[3] / height, 1);
}
void glGenFencesAPPLE(GLsizei count,GLuint *fences) { if(fences) for(GLsizei i=0;i<count;++i) fences[i]=(GLuint)(i+1); }
void glDeleteFencesAPPLE(GLsizei count,const GLuint *fences) { (void)count;(void)fences; }
void glSetFenceAPPLE(GLuint fence) { (void)fence; }
GLboolean glFinishFenceAPPLE(GLuint fence) { (void)fence; return GL_TRUE; }
void glFinishObjectAPPLE(GLenum object,GLint name) { (void)object;(void)name; }
GLboolean glTestObjectAPPLE(GLenum object,GLuint name) { (void)object;(void)name; return GL_TRUE; }
void glFlushRenderAPPLE(void) {}
GLenum glObjectPurgeableAPPLE(GLenum objectType,GLuint name,GLenum option) { (void)objectType;(void)name;(void)option; return 0x8A19; }
GLenum glObjectUnpurgeableAPPLE(GLenum objectType,GLuint name,GLenum option) { (void)objectType;(void)name;(void)option; return 0x8A1A; }
void glTextureRangeAPPLE(GLenum target,GLsizei length,const void *pointer) { (void)target;(void)length;(void)pointer; }
void glDrawBuffer(GLenum mode) {
    void (*fn)(GLenum) = mine_gl_proc("glDrawBuffer");
    if (fn) fn(mode);
}
void glLogicOp(GLenum opcode) {
    void (*fn)(GLenum) = mine_gl_proc("glLogicOp");
    if (fn) fn(opcode);
}
void glTexImage1D(GLenum target, GLint level, GLint internalformat, GLsizei width, GLint border,
                  GLenum format, GLenum type, const void *pixels) {
    void (*fn)(GLenum, GLint, GLint, GLsizei, GLint, GLenum, GLenum, const void *) = mine_gl_proc("glTexImage1D");
    if (fn) fn(target, level, internalformat, width, border, format, type, pixels);
}
void glTexSubImage1D(GLenum target, GLint level, GLint xoffset, GLsizei width,
                     GLenum format, GLenum type, const void *pixels) {
    void (*fn)(GLenum, GLint, GLint, GLsizei, GLenum, GLenum, const void *) = mine_gl_proc("glTexSubImage1D");
    if (fn) fn(target, level, xoffset, width, format, type, pixels);
}
