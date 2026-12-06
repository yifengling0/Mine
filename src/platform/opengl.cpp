// SPDX-License-Identifier: MIT
// CGL window contexts swap directly through Wayland EGL. Bitmap drawables keep
// their isolated pbuffer/readback path when native child composition is absent.
#include "../../sdk/include/mine/opengl_abi.h"
#include "window_gl.hpp"
#ifndef __OHOS__
#include "decode_surface.hpp"
#include "decode_devices.hpp"
#include "egl_device.hpp"
#include "rect_draw.hpp"
#include "metal_surface_interop.hpp"
#include <mine_gfx.h>
#endif
#ifdef MINE_HAVE_CGL_VIDEO
#include "cgl_video.hpp"
#include "decode_metal.hpp"
#endif
#include <unordered_map>
#include <algorithm>
#include <deque>
#include <EGL/egl.h>
#include <EGL/eglext.h>
#include <atomic>
#include <dlfcn.h>
#include <cstring>
#include <cstdio>
#include <cstdlib>
#include <mutex>
#include <new>
#include <string>
#include <string_view>
#include <thread>
#ifndef __OHOS__
#include <drm_fourcc.h>
#include <fcntl.h>
#include <linux/dma-buf.h>
#include <sys/ioctl.h>
#endif
#include <unistd.h>
#include <vector>

struct _CGLPixelFormatObject {
    std::atomic<unsigned> references{1};
    EGLConfig config = nullptr;
    EGLDisplay display = EGL_NO_DISPLAY;
    bool onscreen=false,accelerated=false;
    bool minimum_policy = false, packed_color = false;
    uint32_t renderMajor=0,renderMinor=0;
    int profile = kCGLOGLPVersion_Legacy;
    bool double_buffer = false, no_recovery = false, offline = false, automatic_switching = false;
};
#ifndef __OHOS__
struct VideoImage {GLuint client=0,texture=0;EGLImageKHR image=EGL_NO_IMAGE_KHR;GLenum internal=0,format=0,type=0;int width=0,height=0;unsigned plane=0;std::shared_ptr<mine::DecodeSurface> surface;
#ifdef MINE_HAVE_CGL_VIDEO
std::shared_ptr<mine::GLVideoPlane> vk;
#endif
};
struct VideoGroup;
struct CVGLTexture {
    VideoGroup *group;
    GLuint name = 0;
    GLuint framebufferView = 0;
    unsigned users=1;
    CVGLTexture *next = nullptr;
    std::shared_ptr<mine_gfx_command> producer;
    uint32_t width=0,height=0;
};
struct VideoGroup {
    std::recursive_mutex mutex;
    bool shared = false;
    uint64_t generation = 0;
    std::vector<CGLContextObj> contexts;
    std::unordered_map<GLuint,VideoImage> images;
    std::unordered_map<GLuint,CVGLTexture *> sharedTextures;
    std::atomic<unsigned> sharedTextureCount{0};
    std::atomic<CVGLTexture *> retiredCVTextures{nullptr};

    ~VideoGroup() {
        // Any remaining GL names die with the last native share-group
        // context. Only the retirement records still need to be freed here.
        auto *texture = retiredCVTextures.load();
        while (texture) {
            auto *next = texture->next;
            delete texture;
            texture = next;
        }
    }
};
#endif
struct _CGLContextObject {
    std::atomic<unsigned> references{1};
    EGLContext context = EGL_NO_CONTEXT;
    EGLSurface surface = EGL_NO_SURFACE;
    EGLSurface pbuffer = EGL_NO_SURFACE,window_surface=EGL_NO_SURFACE;
    std::shared_ptr<mine::WaylandGLWindow> child;
    int64_t drawable_window = 0;
    CGLPixelFormatObj format = nullptr;
    std::recursive_mutex mutex;
    std::mutex ownership;
    std::thread::id owner;
    unsigned lock_depth = 0;
    int width = 1, height = 1, swap_interval = 0, opacity = 1;
    int pbuffer_width=1,pbuffer_height=1,applied_swap=-1;
    int child_x=0,child_y=0,child_width=0,child_height=0,child_scale=0;
    uint64_t swaps=0,readbacks=0;
    std::atomic<bool> layer_context{false};
#ifndef __OHOS__
    std::shared_ptr<VideoGroup> video;
    std::unique_ptr<mine::RectDrawBridge> videoBridge;
#ifdef MINE_HAVE_CGL_VIDEO
    std::unique_ptr<mine::CGLVideoRenderer> vkRenderer;
    bool vkChecked=!mine::cgl_video_requested();
#endif
    std::deque<GLenum> videoErrors;bool videoFailed=false;
    uint64_t videoImports=0,videoCPUUploads=0,videoDraws=0,videoFallbackDraws=0;
#endif
    int traced_width=0,traced_height=0;
    bool drawable = false;
    std::mutex front_mutex;
    std::vector<uint32_t> front;
    int front_width = 0, front_height = 0;
    uint64_t front_serial = 0;
};
namespace mine {
namespace {
#ifdef __OHOS__
#include "ohos/mobilegl_egl.inc"
#else
bool hasDxgRenderer(EGLDisplay display) {
    if (::access("/dev/dxg", F_OK) != 0)
        return false;
    bool accelerated = false;
    // Mesa can expose a D3D12 Gallium renderer through its software EGL
    // device on WSL. Inspect the actual renderer in an independent context
    // so an existing CGL or AppKit context on the caller is undisturbed.
    try {
        std::thread probe([&] {
            const EGLint attributes[] = {
                EGL_SURFACE_TYPE,EGL_PBUFFER_BIT,EGL_RENDERABLE_TYPE,EGL_OPENGL_BIT,EGL_NONE
            };
            EGLConfig config = nullptr;
            EGLint count = 0;
            if (eglBindAPI(EGL_OPENGL_API) &&
                eglChooseConfig(display, attributes, &config, 1, &count) && count) {
                const EGLint dimensions[] = {EGL_WIDTH,1,EGL_HEIGHT,1,EGL_NONE};
                EGLSurface surface = eglCreatePbufferSurface(display, config, dimensions);
                EGLContext context = eglCreateContext(display, config, EGL_NO_CONTEXT, nullptr);
                if (surface != EGL_NO_SURFACE && context != EGL_NO_CONTEXT &&
                    eglMakeCurrent(display, surface, surface, context)) {
                    using GetString = const unsigned char *(*)(unsigned);
                    auto getString = reinterpret_cast<GetString>(eglGetProcAddress("glGetString"));
                    auto name = getString ? reinterpret_cast<const char *>(getString(GL_RENDERER)) : nullptr;
                    std::string_view renderer = name ? name : "";
                    accelerated = renderer.starts_with("D3D12 (") &&
                        renderer.find("Microsoft Basic Render Driver") == std::string_view::npos;
                    if (std::getenv("MINE_TRACE_CGL"))
                        std::fprintf(stderr, "mine: CGL DXG renderer=%s accelerated=%d\n",
                                     name ? name : "unknown", int(accelerated));
                    eglMakeCurrent(display, EGL_NO_SURFACE, EGL_NO_SURFACE, EGL_NO_CONTEXT);
                }
                if (context != EGL_NO_CONTEXT) eglDestroyContext(display, context);
                if (surface != EGL_NO_SURFACE) eglDestroySurface(display, surface);
            }
            eglReleaseThread();
        });
        probe.join();
    } catch (const std::system_error &) {
        return false;
    }
    return accelerated;
}
#endif
struct Backend {
    EGLDisplay display = EGL_NO_DISPLAY;
    bool ready = false;
    bool accelerated = false;
    uint32_t renderMajor=0,renderMinor=0;
    Backend(bool window=false) {
#ifdef __OHOS__
        if (window || !mobileEgl().ready) return;
        display = mobileEgl().eglGetDisplay(EGL_DEFAULT_DISPLAY);
        EGLint major = 0, minor = 0;
        ready = display != EGL_NO_DISPLAY && mobileEgl().eglInitialize(display, &major, &minor);
        accelerated = ready;
#else
        void *native=window?wayland_gl_display():nullptr;
        if(window && !native)return;
        auto selected=egl_devices::initialize(window?EGL_PLATFORM_WAYLAND_KHR:EGL_PLATFORM_SURFACELESS_MESA,native);
        display=selected.value;
        ready = display != EGL_NO_DISPLAY && (selected.major > 1 || (selected.major == 1 && selected.minor >= 5));
        if (ready) {
            auto query = reinterpret_cast<PFNEGLQUERYDISPLAYATTRIBEXTPROC>(eglGetProcAddress("eglQueryDisplayAttribEXT"));
            auto string = reinterpret_cast<PFNEGLQUERYDEVICESTRINGEXTPROC>(eglGetProcAddress("eglQueryDeviceStringEXT"));
            EGLAttrib device = 0;
            if (query && string && query(display,EGL_DEVICE_EXT,&device)) {
                auto dev = reinterpret_cast<EGLDeviceEXT>(device);
                const char *extensions = string(dev,EGL_EXTENSIONS);
                if (extensions && !std::strstr(extensions,"EGL_MESA_device_software")) {
                    const char *node = nullptr;
                    if (std::strstr(extensions,"EGL_EXT_device_drm_render_node"))
                        node = string(dev,EGL_DRM_RENDER_NODE_FILE_EXT);
                    if (!node && std::strstr(extensions,"EGL_EXT_device_drm"))
                        node = string(dev,EGL_DRM_DEVICE_FILE_EXT);
                    accelerated = node && *node;
                    if(accelerated){
                        decode_note_renderer_device(node,window);
                        if(auto physical=decode_devices::physical_node(node)) {
                            for(const auto &candidate:decode_devices::enumerate()) {
                                if(candidate.physical==*physical){
                                    renderMajor=candidate.device_major;
                                    renderMinor=candidate.device_minor;
                                    break;
                                }
                            }
                        }
                    }
                }
            }
            if (!accelerated)
                accelerated = hasDxgRenderer(display);
        }
#endif
    }
};
// The display is process-wide and remains initialized while guest threads run.
Backend &backend() { static Backend value; return value; }
Backend &window_backend() { static Backend value(true);return value; }
CGLError egl_error() {
    switch (eglGetError()) {
    case EGL_BAD_ALLOC: return kCGLBadAlloc;
    case EGL_BAD_ACCESS: return kCGLBadState;
    case EGL_BAD_MATCH: return kCGLBadMatch;
    case EGL_BAD_CONTEXT: return kCGLBadContext;
    case EGL_BAD_SURFACE: return kCGLBadDrawable;
    case EGL_BAD_CONFIG: return kCGLBadPixelFormat;
    case EGL_BAD_ATTRIBUTE: return kCGLBadAttribute;
    case EGL_BAD_PARAMETER: return kCGLBadValue;
    default: return kCGLBadConnection;
    }
}
CGLPixelFormatObj format_retain(CGLPixelFormatObj f) {
    if (f) ++f->references;
    return f;
}
void format_release(CGLPixelFormatObj f) {
    if (f && --f->references == 0) delete f;
}
#ifndef __OHOS__
void video_destroy(CGLContextObj);
void collect_cv_textures(CGLContextObj);
void video_erase(CGLContextObj,GLuint);
GLuint video_bound(GLenum);
void *video_proc(const char *);
void video_error(CGLContextObj);
#ifdef MINE_HAVE_CGL_VIDEO
CGLError cgl_vk_init(CGLContextObj);
#endif
void video_trace(CGLContextObj,const char *);
#endif
CGLContextObj context_retain(CGLContextObj c) {
    if (c) ++c->references;
    return c;
}
GLuint context_retain_count(CGLContextObj c) {
    return c ? c->references.load(std::memory_order_relaxed) : 0;
}
void context_release(CGLContextObj c) {
    if (c && --c->references == 0) {
        if(std::getenv("MINE_TRACE_CGL"))
            std::fprintf(stderr,"mine: CGL released swaps=%llu readbacks=%llu\n",
                (unsigned long long)c->swaps,(unsigned long long)c->readbacks);
#ifndef __OHOS__
        video_destroy(c);
#endif
        eglDestroyContext(c->format->display,c->context);
        if(c->window_surface!=EGL_NO_SURFACE)eglDestroySurface(c->format->display,c->window_surface);
        eglDestroySurface(c->format->display,c->pbuffer);
        c->child.reset();
        format_release(c->format);
        delete c;
    }
}
struct Current {
    CGLContextObj context = nullptr;
    ~Current() {
        if (context) {
            if (eglGetCurrentContext() == context->context)
                eglMakeCurrent(context->format->display,EGL_NO_SURFACE,EGL_NO_SURFACE,EGL_NO_CONTEXT);
            context_release(context);
        }
    }
};
thread_local Current current;
CGLError choose(const CGLPixelFormatAttribute *a,CGLPixelFormatObj *out,GLint *count) {
    if (!out || !count) return kCGLBadAddress;
    *out = nullptr; *count = 0;
    if (!a) return kCGLBadAddress;
    int color = 24, alpha = 8, depth = 0, stencil = 0, profile = kCGLOGLPVersion_Legacy;
    bool double_buffer = false, window = false, offscreen = false, no_recovery = false;
    bool offline = false, accelerated = false, automatic_switching = false, minimum_policy = false;
    bool terminated = false;
    for (unsigned i = 0; i < 64; ++i) {
        int attribute = a[i];
        if (!attribute) { terminated = true; break; }
        if (attribute == kCGLPFAOffScreen) { offscreen = true; continue; }
        if (attribute == kCGLPFADoubleBuffer) { double_buffer = true; continue; }
        if (attribute == kCGLPFAWindow) { window = true; continue; }
        if (attribute == kCGLPFANoRecovery) { no_recovery = true; continue; }
        if (attribute == kCGLPFAAllowOfflineRenderers) { offline = true; continue; }
        if (attribute == kCGLPFAAccelerated) { accelerated = true; continue; }
        if (attribute == kCGLPFAMinimumPolicy) { minimum_policy = true; continue; }
        if (attribute == kCGLPFASupportsAutomaticGraphicsSwitching) { automatic_switching = true; continue; }
        if (attribute != kCGLPFAColorSize && attribute != kCGLPFAAlphaSize &&
            attribute != kCGLPFADepthSize && attribute != kCGLPFAStencilSize &&
            attribute != kCGLPFAOpenGLProfile) return kCGLBadAttribute;
        if (++i == 64) return kCGLBadAttribute;
        int value = a[i];
        switch (attribute) {
        case kCGLPFAColorSize: color = value; break;
        case kCGLPFAAlphaSize: alpha = value; break;
        case kCGLPFADepthSize: depth = value; break;
        case kCGLPFAStencilSize: stencil = value; break;
        case kCGLPFAOpenGLProfile: profile = value; break;
        }
    }
    if (!terminated) return kCGLBadAttribute;
    if (color < 0 || color > 128 || alpha < 0 || alpha > 32 || depth < 0 || depth > 32 ||
        stencil < 0 || stencil > 8 || (profile != kCGLOGLPVersion_Legacy &&
        profile != kCGLOGLPVersion_3_2_Core && profile != kCGLOGLPVersion_4_1_Core))
        return kCGLBadValue;
    // A drawable can be assigned after the context has created GL resources.
    // EGL contexts can only draw to surfaces on their original EGLDisplay.
    bool onscreen=(window || !offscreen) && !std::getenv("MINE_GL_BITMAP_ONLY") && window_backend().ready;
    Backend *b=onscreen?&window_backend():&backend();
    if (!b->ready) return kCGLBadConnection;
    // macOS accepts either RGB precision (24, 30, 48) or a packed
    // four-channel pixel size (32, 64, 128). Keep alpha's own minimum
    // independent so RGB10_A2 remains eligible for 30-bit clients.
    bool packed = color >= 32 && (color & (color - 1)) == 0;
    int rgbChannels = packed ? 4 : 3;
    int channelBits = color / rgbChannels;
    EGLint attributes[] = {EGL_SURFACE_TYPE,EGL_PBUFFER_BIT|(onscreen?EGL_WINDOW_BIT:0),EGL_RENDERABLE_TYPE,EGL_OPENGL_BIT,
        EGL_BUFFER_SIZE,color,EGL_RED_SIZE,channelBits,EGL_GREEN_SIZE,channelBits,EGL_BLUE_SIZE,channelBits,
        EGL_ALPHA_SIZE,alpha,EGL_DEPTH_SIZE,depth,EGL_STENCIL_SIZE,stencil,EGL_NONE};
    EGLConfig config; EGLint n = 0;
    bool chosen=eglChooseConfig(b->display,attributes,&config,1,&n);
    if((!chosen || !n || (accelerated && !b->accelerated)) && onscreen) {
        eglGetError();b=&backend();onscreen=false;attributes[1]=EGL_PBUFFER_BIT;
        chosen=eglChooseConfig(b->display,attributes,&config,1,&n);
    }
    if(!chosen)return egl_error();
    if (!n) return kCGLBadPixelFormat;
    if (accelerated && !b->accelerated) return kCGLBadMatch;
    auto *f = new (std::nothrow) _CGLPixelFormatObject;
    if (!f) return kCGLBadAlloc;
    f->config = config; f->profile = profile;f->display=b->display;f->onscreen=onscreen;f->accelerated=b->accelerated;
    f->renderMajor=b->renderMajor;f->renderMinor=b->renderMinor;
    f->double_buffer = double_buffer; f->no_recovery = no_recovery; f->offline = offline;
    f->automatic_switching = automatic_switching;
    f->minimum_policy = minimum_policy; f->packed_color = packed;
    *out = f; *count = 1;
    return kCGLNoError;
}
CGLError describe(CGLPixelFormatObj f,GLint screen,CGLPixelFormatAttribute attribute,GLint *value) {
    if (!value) return kCGLBadAddress;
    if (!f) return kCGLBadPixelFormat;
    if (screen) return kCGLBadValue;
    if (attribute == kCGLPFAOpenGLProfile) { *value = f->profile; return kCGLNoError; }
    if (attribute == kCGLPFAOffScreen) { *value = 1; return kCGLNoError; }
    if (attribute == kCGLPFADoubleBuffer) { *value = f->double_buffer; return kCGLNoError; }
    if (attribute == kCGLPFAMinimumPolicy) { *value = f->minimum_policy; return kCGLNoError; }
    if (attribute == kCGLPFAWindow) { *value = 1; return kCGLNoError; }
    if (attribute == kCGLPFAAccelerated) { *value = f->accelerated; return kCGLNoError; }
    if (attribute == kCGLPFANoRecovery) { *value = f->no_recovery; return kCGLNoError; }
    if (attribute == kCGLPFAAllowOfflineRenderers) { *value = f->offline; return kCGLNoError; }
    if (attribute == kCGLPFASupportsAutomaticGraphicsSwitching) { *value = f->automatic_switching; return kCGLNoError; }
    auto query = [&](EGLint name,EGLint *out) { return eglGetConfigAttrib(f->display,f->config,name,out); };
    if (attribute == kCGLPFAColorSize) {
        if (f->packed_color) return query(EGL_BUFFER_SIZE,value) ? kCGLNoError : egl_error();
        EGLint r,g,b;
        if (!query(EGL_RED_SIZE,&r) || !query(EGL_GREEN_SIZE,&g) || !query(EGL_BLUE_SIZE,&b)) return egl_error();
        *value = r+g+b; return kCGLNoError;
    }
    EGLint name;
    switch (attribute) {
    case kCGLPFAAlphaSize: name = EGL_ALPHA_SIZE; break;
    case kCGLPFADepthSize: name = EGL_DEPTH_SIZE; break;
    case kCGLPFAStencilSize: name = EGL_STENCIL_SIZE; break;
    default: return kCGLBadAttribute;
    }
    return query(name,value) ? kCGLNoError : egl_error();
}
CGLError create(CGLPixelFormatObj f,CGLContextObj shared,CGLContextObj *out) {
    if (!out) return kCGLBadAddress;
    *out = nullptr;
    if (!f) return kCGLBadPixelFormat;
    if(shared && shared->format->display!=f->display)return kCGLBadMatch;
    if (!eglBindAPI(EGL_OPENGL_API)) return egl_error();
    const EGLint legacy[] = {EGL_CONTEXT_MAJOR_VERSION,2,EGL_CONTEXT_MINOR_VERSION,1,EGL_NONE};
    const EGLint core[] = {EGL_CONTEXT_MAJOR_VERSION,f->profile == kCGLOGLPVersion_3_2_Core ? 3 : 4,
        EGL_CONTEXT_MINOR_VERSION,f->profile == kCGLOGLPVersion_3_2_Core ? 2 : 1,
        EGL_CONTEXT_OPENGL_PROFILE_MASK,EGL_CONTEXT_OPENGL_CORE_PROFILE_BIT,EGL_NONE};
    EGLContext ctx = eglCreateContext(f->display,f->config,shared ? shared->context : EGL_NO_CONTEXT,
        f->profile == kCGLOGLPVersion_Legacy ? legacy : core);
    if (ctx == EGL_NO_CONTEXT) return egl_error();
    const EGLint size[] = {EGL_WIDTH,1,EGL_HEIGHT,1,EGL_NONE};
    EGLSurface surface = eglCreatePbufferSurface(f->display,f->config,size);
    if (surface == EGL_NO_SURFACE) {
        CGLError error = egl_error(); eglDestroyContext(f->display,ctx); return error;
    }
    auto *c = new (std::nothrow) _CGLContextObject;
    if (!c) { eglDestroySurface(f->display,surface); eglDestroyContext(f->display,ctx); return kCGLBadAlloc; }
    c->context = ctx; c->surface = c->pbuffer=surface; c->format = format_retain(f);
#ifndef __OHOS__
    c->video=shared?shared->video:std::make_shared<VideoGroup>();c->videoBridge=std::make_unique<RectDrawBridge>();
    {std::lock_guard videoGuard(c->video->mutex);c->video->contexts.push_back(c);if(shared)c->video->shared=true;for(auto context:c->video->contexts)context->videoBridge->sharedContext(c->video->shared);}
#endif
    *out = c; return kCGLNoError;
}
CGLError set_current(CGLContextObj c) {
    if (current.context == c && (!c || (eglGetCurrentContext() == c->context && eglGetCurrentSurface(EGL_DRAW)==c->surface && eglGetCurrentSurface(EGL_READ)==c->surface))) return kCGLNoError;
    EGLDisplay display=c?c->format->display:eglGetCurrentDisplay();
    if(display==EGL_NO_DISPLAY && !c){auto previous=current.context;current.context=nullptr;context_release(previous);return kCGLNoError;}
    if (!eglBindAPI(EGL_OPENGL_API) || !eglMakeCurrent(display,c ? c->surface : EGL_NO_SURFACE,
        c ? c->surface : EGL_NO_SURFACE,c ? c->context : EGL_NO_CONTEXT)) return egl_error();
    auto previous = current.context;
    current.context = context_retain(c); context_release(previous);
    return kCGLNoError;
}
CGLError select_current(CGLContextObj c) {
    if (!c || !c->layer_context.load(std::memory_order_relaxed)) return set_current(c);
    // Layer renderers can select the context before taking its CGL lock.
    // Only bind EGL after that lock, so another layer draw can retire it first.
    auto previous = current.context;
    if (previous && eglGetCurrentContext() == previous->context) {
        if (previous == c) return set_current(c);
        if (!eglMakeCurrent(previous->format->display, EGL_NO_SURFACE, EGL_NO_SURFACE, EGL_NO_CONTEXT))
            return egl_error();
    }
    current.context = context_retain(c);
    context_release(previous);
    return kCGLNoError;
}
CGLContextObj get_current() { return current.context; }
CGLPixelFormatObj get_format(CGLContextObj c) { return c ? c->format : nullptr; }
CGLError lock(CGLContextObj c) {
    if (!c) return kCGLBadContext;
    c->mutex.lock();
    if (current.context == c && c->layer_context.load(std::memory_order_relaxed)) {
        auto error = set_current(c);
        if (error) {
            c->mutex.unlock();
            return error;
        }
    }
    std::lock_guard guard(c->ownership);
    c->owner = std::this_thread::get_id(); ++c->lock_depth;
    return kCGLNoError;
}
void use_layer_context(CGLContextObj c) {
    if (c) c->layer_context.store(true, std::memory_order_relaxed);
}
CGLError unlock(CGLContextObj c) {
    if (!c) return kCGLBadContext;
    bool last;
    {
        std::lock_guard guard(c->ownership);
        if (!c->lock_depth || c->owner != std::this_thread::get_id()) return kCGLBadState;
        last = !--c->lock_depth;
        if (last) c->owner = {};
    }
    // CGL keeps a logical current context per thread. EGL forbids binding the
    // same context on another thread, so release its physical binding when the
    // caller's outermost CGL lock ends; a later command/makeCurrent rebinds it.
    CGLError result = kCGLNoError;
    if (last && eglGetCurrentContext() == c->context &&
        !eglMakeCurrent(c->format->display,EGL_NO_SURFACE,EGL_NO_SURFACE,EGL_NO_CONTEXT)) result = egl_error();
    c->mutex.unlock(); return result;
}
void *gl_proc(const char *name) {
    if (!name) return nullptr;
#ifdef __OHOS__
    if (!mobileEgl().ready) return nullptr;
#endif
    if (current.context && (eglGetCurrentContext() != current.context->context || eglGetCurrentSurface(EGL_DRAW)!=current.context->surface) &&
        set_current(current.context) != kCGLNoError) return nullptr;
#ifndef __OHOS__
    if (current.context) collect_cv_textures(current.context);
#endif
#ifdef MINE_HAVE_CGL_VIDEO
    if(current.context){
        if(!current.context->vkChecked && cgl_vk_init(current.context) != kCGLNoError)
            return nullptr;
        if(current.context->vkRenderer&&!current.context->vkRenderer->before(name))video_error(current.context);
    }
#endif
    // EGL dispatch addresses are independent of the current display and
    // context. Binding and retired textures above still belong to this call.
    struct Entry { const char *name; std::atomic<void *> pointer; };
    static Entry entries[] = {
#ifdef __OHOS__
#define MINE_GL(ret,fn,params,args) {#fn, nullptr},
#else
#define MINE_GL(ret,fn,params,args) {#fn, video_proc(#fn)},
#endif
#include "../../sdk/include/mine/gl_functions.def"
#undef MINE_GL
    };
    static const auto byName = [] {
        std::unordered_map<std::string_view, Entry *> index;
        index.reserve(std::size(entries));
        for (auto &entry : entries) index.emplace(entry.name, &entry);
        return index;
    }();
    const auto found = byName.find(name);
    if (found == byName.end()) return nullptr;
    Entry &entry = *found->second;
    void *pointer = entry.pointer.load(std::memory_order_relaxed);
    if (!pointer) {
        pointer = reinterpret_cast<void *>(eglGetProcAddress(entry.name));
        if (pointer) entry.pointer.store(pointer, std::memory_order_relaxed);
    }
    return pointer;
}
void *glu_proc(const char *name) {
    if (!name) return nullptr;
    static void *library = dlopen("libGLU.so.1", RTLD_NOW | RTLD_LOCAL);
    if (!library) return nullptr;
    struct Entry { const char *name; void *function; };
    static const Entry functions[] = {
#define GLU_ENTRY(function) {#function, dlsym(library, #function)}
        GLU_ENTRY(gluNewTess), GLU_ENTRY(gluDeleteTess), GLU_ENTRY(gluTessBeginPolygon),
        GLU_ENTRY(gluTessEndPolygon), GLU_ENTRY(gluTessBeginContour), GLU_ENTRY(gluTessEndContour),
        GLU_ENTRY(gluTessVertex), GLU_ENTRY(gluTessNormal), GLU_ENTRY(gluTessProperty),
        GLU_ENTRY(gluGetTessProperty), GLU_ENTRY(gluTessCallback),
#undef GLU_ENTRY
    };
    for (const auto &entry : functions)
        if (!std::strcmp(name, entry.name)) return entry.function;
    return nullptr;
}
static void trace_present(CGLContextObj c,bool direct) {
    uint64_t count=direct?c->swaps:c->readbacks;
    bool resized=c->traced_width!=c->width || c->traced_height!=c->height;
    c->traced_width=c->width;c->traced_height=c->height;
    if(std::getenv("MINE_TRACE_CGL") && (count==1 || count%120==0 || resized)) {
        std::fprintf(stderr,"mine: CGL present direct=%d swaps=%llu readbacks=%llu drawable=%dx%d\n",
            direct?1:0,(unsigned long long)c->swaps,(unsigned long long)c->readbacks,c->width,c->height);
#ifndef __OHOS__
        video_trace(c,"present");
#endif
    }
}
CGLError flush(CGLContextObj c) {
    if (!c) return kCGLBadContext;
    std::lock_guard guard(c->mutex);
    if (current.context != c) return kCGLBadState;
    if (auto error = set_current(c)) return error;
    #ifdef MINE_HAVE_CGL_VIDEO
    // Players typically request vsync (swap_interval=1). DMA-BUF present is
    // independent of that EGL interval: the video sibling commits itself.
    if(c->vkRenderer&&c->child&&c->vkRenderer->present(c->child)){
        auto flushGL=reinterpret_cast<void(*)()>(eglGetProcAddress("glFlush"));if(flushGL)flushGL();
        ++c->swaps;trace_present(c,true);return kCGLNoError;
    }
#endif
    auto fn = reinterpret_cast<void (*)()>(gl_proc("glFlush"));
    if (!fn) return kCGLBadCodeModule;
    fn();
    if (!c->drawable) return kCGLNoError;
#ifndef __OHOS__
    if(c->child) {
        std::lock_guard childGuard(c->child->mutex);
        if(!c->child->alive)return kCGLNoError; // Parent closed; never remap it.
        // A synchronized child's frame callbacks cannot run until its first
        // parent commit. Waiting for one while holding CGL would prevent that
        // parent's draw from acquiring the same context. Bootstrap only this
        // pending interval without vsync; preserve the public requested value.
        uint64_t pending=c->child->pendingParentSerial.load(std::memory_order_acquire);
        int interval=pending?0:c->swap_interval;
        if(c->applied_swap!=interval) {
            if(!eglSwapInterval(c->format->display,interval))return egl_error();
            c->applied_swap=interval;
            if(std::getenv("MINE_TRACE_GL_PARENT"))std::fprintf(stderr,"mine: CGL interval requested=%d applied=%d pending=%llu\n",c->swap_interval,interval,(unsigned long long)pending);
        }
        // A later GL overlay (OSD) or a failed DMA-BUF export must show the
        // EGL child. Leaving a stale sibling attached would freeze pixels.
        if(c->child->videoVisible)c->child->hideVideo();
        wayland_request_presentation(c->child->surface, c->child->parent, "egl-child");
        if(!eglSwapBuffers(c->format->display,c->window_surface))return egl_error();
        ++c->swaps;trace_present(c,true);return kCGLNoError;
    }
#endif
    // Reading the default drawable must not inherit a client's FBO, PBO or
    // pixel-pack offsets. Restore them before returning to the application.
    auto get = reinterpret_cast<void (*)(GLenum,GLint *)>(eglGetProcAddress("glGetIntegerv"));
    auto framebuffer = reinterpret_cast<void (*)(GLenum,GLuint)>(eglGetProcAddress("glBindFramebuffer"));
    auto buffer = reinterpret_cast<void (*)(GLenum,GLuint)>(eglGetProcAddress("glBindBuffer"));
    auto store = reinterpret_cast<void (*)(GLenum,GLint)>(eglGetProcAddress("glPixelStorei"));
    auto read_buffer = reinterpret_cast<void (*)(GLenum)>(eglGetProcAddress("glReadBuffer"));
    auto read = reinterpret_cast<void (*)(GLint,GLint,GLsizei,GLsizei,GLenum,GLenum,void *)>(eglGetProcAddress("glReadPixels"));
    if (!get || !framebuffer || !buffer || !store || !read_buffer || !read) return kCGLBadCodeModule;
    std::vector<uint32_t> pixels;
    try { pixels.resize(size_t(c->width)*c->height); }
    catch (const std::bad_alloc &) { return kCGLBadAlloc; }
    GLint fbo,pbo,alignment,row_length,skip_rows,skip_pixels,source;
    get(GL_READ_FRAMEBUFFER_BINDING,&fbo); get(GL_PIXEL_PACK_BUFFER_BINDING,&pbo);
    get(GL_PACK_ALIGNMENT,&alignment); get(GL_PACK_ROW_LENGTH,&row_length);
    get(GL_PACK_SKIP_ROWS,&skip_rows); get(GL_PACK_SKIP_PIXELS,&skip_pixels);
    framebuffer(GL_READ_FRAMEBUFFER,0); get(GL_READ_BUFFER,&source);
    read_buffer(GL_BACK); buffer(GL_PIXEL_PACK_BUFFER,0);
    store(GL_PACK_ALIGNMENT,4); store(GL_PACK_ROW_LENGTH,0); store(GL_PACK_SKIP_ROWS,0); store(GL_PACK_SKIP_PIXELS,0);
    read(0,0,c->width,c->height,GL_RGBA,GL_UNSIGNED_BYTE,pixels.data());
    store(GL_PACK_ALIGNMENT,alignment); store(GL_PACK_ROW_LENGTH,row_length);
    store(GL_PACK_SKIP_ROWS,skip_rows); store(GL_PACK_SKIP_PIXELS,skip_pixels);
    buffer(GL_PIXEL_PACK_BUFFER,pbo); read_buffer(source); framebuffer(GL_READ_FRAMEBUFFER,fbo);
    auto argb = [c](uint32_t rgba) {
        return (c->opacity ? 0xff000000u : rgba & 0xff000000u) |
            ((rgba & 0xff) << 16) | (rgba & 0xff00) | ((rgba >> 16) & 0xff);
    };
    for (int y=0;y<(c->height+1)/2;++y) for (int x=0;x<c->width;++x) {
        size_t a=size_t(y)*c->width+x, b=size_t(c->height-1-y)*c->width+x;
        uint32_t low=pixels[a],high=pixels[b];pixels[a]=argb(high);pixels[b]=argb(low);
    }
    {
        std::lock_guard front_guard(c->front_mutex);
        c->front=std::move(pixels);c->front_width=c->width;c->front_height=c->height;++c->front_serial;
        ++c->readbacks;
    }
    trace_present(c,false);
    return kCGLNoError;
}
CGLError change_surface(CGLContextObj c,EGLSurface surface) {
    if(eglGetCurrentContext()==c->context && !eglMakeCurrent(c->format->display,surface,surface,c->context))return egl_error();
    c->surface=surface;c->applied_swap=-1;return kCGLNoError;
}
void clear_front(CGLContextObj c) {
    std::lock_guard guard(c->front_mutex);c->front.clear();c->front_width=c->front_height=0;++c->front_serial;
}
CGLError bitmap_drawable(CGLContextObj c,int width,int height) {
    EGLSurface pbuffer=c->pbuffer;
    bool resized=width!=c->pbuffer_width || height!=c->pbuffer_height;
    if(resized) {
        EGLint attributes[]={EGL_WIDTH,width,EGL_HEIGHT,height,EGL_NONE};
        pbuffer=eglCreatePbufferSurface(c->format->display,c->format->config,attributes);
        if(pbuffer==EGL_NO_SURFACE)return egl_error();
    }
    if(c->surface!=pbuffer) {
        CGLError error=change_surface(c,pbuffer);
        if(error){if(resized)eglDestroySurface(c->format->display,pbuffer);return error;}
    }
    bool wasDirect=c->child!=nullptr;
    if(c->window_surface!=EGL_NO_SURFACE){eglDestroySurface(c->format->display,c->window_surface);c->window_surface=EGL_NO_SURFACE;}
    c->child.reset();
    if(resized){eglDestroySurface(c->format->display,c->pbuffer);c->pbuffer=pbuffer;c->pbuffer_width=width;c->pbuffer_height=height;}
    if(wasDirect && std::getenv("MINE_TRACE_CGL"))std::fprintf(stderr,"mine: CGL bitmap fallback %dx%d\n",width,height);
    if(resized || wasDirect)clear_front(c);
    c->width=width;c->height=height;c->drawable=true;return kCGLNoError;
}
CGLError drawable(CGLContextObj c,int32_t width,int32_t height,int attached) {
    if(!c)return kCGLBadContext;
    std::lock_guard guard(c->mutex);
    if(!attached) {
        CGLError error=bitmap_drawable(c,1,1);
        if (!error) c->drawable_window = 0;
        c->drawable=false;clear_front(c);return error;
    }
    if(width<=0 || height<=0)return kCGLBadValue;
    CGLError error = bitmap_drawable(c, width, height);
    if (!error) c->drawable_window = 0;
    return error;
}
int window_drawable(CGLContextObj c,int64_t window,int32_t x,int32_t y,int32_t width,int32_t height,int32_t scale,int enabled) {
    if(!c)return -kCGLBadContext;
    const int maxSize = enabled ? 16384 : INT32_MAX;
    if(width<=0 || height<=0 || scale<1 || scale>8 || width>maxSize/scale || height>maxSize/scale)return -kCGLBadValue;
    std::lock_guard guard(c->mutex);
    auto fallback = [&] {
        CGLError error = bitmap_drawable(c, width * scale, height * scale);
        if (error) return -int(error);
        c->drawable_window = window;
        return 0;
    };
#ifdef __OHOS__
    (void)x; (void)y;
    return fallback();
#else
    if(!enabled || !window || !c->format->onscreen || !c->opacity)return fallback();
    if(c->child && c->child->parent==window && c->child->alive) {
        if(!wayland_gl_update(c->child,x,y,width,height,scale))return fallback();
        bool changed=c->child_x!=x || c->child_y!=y || c->child_width!=width || c->child_height!=height || c->child_scale!=scale;
        c->child_x=x;c->child_y=y;c->child_width=width;c->child_height=height;c->child_scale=scale;
        if(changed && std::getenv("MINE_TRACE_CGL"))std::fprintf(stderr,"mine: CGL Wayland EGL direct window=%lld rect=%d,%d %dx%d scale=%d\n",(long long)window,x,y,width,height,scale);
        c->width=width*scale;c->height=height*scale;c->drawable=true;return 1;
    }
    bool externalVideo=false;
#ifdef MINE_HAVE_CGL_VIDEO
    externalVideo=cgl_video_requested() && c->video && !c->video->shared;
#endif
    auto child=wayland_gl_create(window,x,y,width,height,scale,externalVideo);if(!child)return fallback();
    EGLAttrib opaque[]={EGL_PRESENT_OPAQUE_EXT,EGL_TRUE,EGL_NONE};
    const char *extensions=eglQueryString(c->format->display,EGL_EXTENSIONS);
    EGLSurface surface=eglCreatePlatformWindowSurface(c->format->display,c->format->config,child->window,
        extensions && std::strstr(extensions,"EGL_EXT_present_opaque")?opaque:nullptr);
    if(surface==EGL_NO_SURFACE){eglGetError();return fallback();}
    CGLError error=change_surface(c,surface);
    if(error){eglDestroySurface(c->format->display,surface);return -int(error);}
    if(c->window_surface!=EGL_NO_SURFACE)eglDestroySurface(c->format->display,c->window_surface);
    c->child=std::move(child);c->window_surface=surface;c->width=width*scale;c->height=height*scale;c->drawable=true;clear_front(c);
    c->drawable_window = window;
    c->child_x=x;c->child_y=y;c->child_width=width;c->child_height=height;c->child_scale=scale;
    if(std::getenv("MINE_TRACE_CGL"))std::fprintf(stderr,"mine: CGL Wayland EGL direct window=%lld rect=%d,%d %dx%d scale=%d\n",(long long)window,x,y,width,height,scale);
    return 1;
#endif
}
CGLError context_display(CGLContextObj context, CGLPixelFormatObj format, uint32_t *display) {
    if (!context) return kCGLBadContext;
    if (!format || context->format != format) return kCGLBadPixelFormat;
    if (!display) return kCGLBadValue;
    int64_t window;
    {
        std::lock_guard guard(context->mutex);
        window = context->drawable_window;
    }
    *display = window ? wayland_window_output(window) : 0;
    return kCGLNoError;
}
int direct(CGLContextObj c) { if(!c)return 0;std::lock_guard guard(c->mutex);return c->child?1:0; }
int present_stats(CGLContextObj c,uint64_t *swaps,uint64_t *readbacks) {
    if(!c || !swaps || !readbacks)return -1;
    std::lock_guard guard(c->mutex);*swaps=c->swaps;*readbacks=c->readbacks;return 0;
}
int copy_frame(CGLContextObj c,uint32_t *pixels,size_t capacity,int32_t *width,int32_t *height,uint64_t *serial) {
    if (!c || !width || !height || !serial) return -1;
    std::lock_guard guard(c->front_mutex);
    *width=c->front_width;*height=c->front_height;*serial=c->front_serial;
    if (c->front.empty()) return 0;
    if (pixels) {
        if (capacity<c->front.size()) return -2;
        std::memcpy(pixels,c->front.data(),c->front.size()*sizeof(uint32_t));
    }
    return 1;
}
CGLError parameter(CGLContextObj c,CGLContextParameter parameter,GLint *values,int set) {
    if (!c) return kCGLBadContext;
    if (!values) return kCGLBadAddress;
    std::lock_guard guard(c->mutex);
    if (set>=2) {
        if ((int)parameter!=kCGLCERasterization) return kCGLBadEnumeration;
        CGLContextObj previous=get_current();
        CGLError result=set_current(c);
        if (result) return result;
        constexpr GLenum discard=0x8c89; // GL_RASTERIZER_DISCARD
        if (set==2) {
            auto query=reinterpret_cast<GLboolean (*)(GLenum)>(eglGetProcAddress("glIsEnabled"));
            if (query) *values=!query(discard); else result=kCGLBadCodeModule;
        } else {
            auto toggle=reinterpret_cast<void (*)(GLenum)>(eglGetProcAddress(*values?"glDisable":"glEnable"));
            if (toggle) toggle(discard); else result=kCGLBadCodeModule;
        }
        if (previous!=c) { CGLError restore=set_current(previous); if (!result) result=restore; }
        return result;
    }
    if (parameter==kCGLCPSwapInterval) {
        if(set && (*values<0 || *values>1))return kCGLBadValue;
        if(set)c->swap_interval=*values;
        if (!set) *values=c->swap_interval;
        return kCGLNoError;
    }
    if (parameter==kCGLCPSurfaceOpacity) {
        if (set && *values!=0 && *values!=1) return kCGLBadValue;
        if(set && !*values && c->child) {
            CGLError error=bitmap_drawable(c,c->width,c->height);if(error)return error;
        }
        if (set) c->opacity=*values;else *values=c->opacity;
        return kCGLNoError;
    }
    return kCGLBadEnumeration;
}
CGLError upload_2d(CGLContextObj c,GLenum target,GLenum internalFormat,GLsizei width,
    GLsizei height,GLenum format,GLenum type,const void *data,uint32_t stride,uint32_t elementBytes) {
    if (!c) return kCGLBadContext;
    if (!data) return kCGLBadAddress;
    if (width<=0 || height<=0 || width>16384 || height>16384 || !elementBytes ||
        stride%elementBytes || stride/elementBytes<(uint32_t)width) return kCGLBadValue;
    unsigned components=format==GL_RED || format==GL_LUMINANCE ? 1 :
                        format==GL_RG || format==GL_LUMINANCE_ALPHA ? 2 :
                        format==GL_RGB ? 3 : (format==GL_RGBA || format==GL_BGRA) ? 4 : 0;
    if ((target!=GL_TEXTURE_2D && target!=GL_TEXTURE_RECTANGLE) ||
        type!=GL_UNSIGNED_BYTE || components!=elementBytes) return kCGLBadEnumeration;
    std::lock_guard guard(c->mutex);
    if (current.context!=c) return kCGLBadState;
#ifndef __OHOS__
    if (c->videoFailed) return kCGLBadState;
#endif
    // CGL remains logically current after unlock releases its EGL binding.
    // Direct IOSurface uploads must restore that binding just like GL entries.
    CGLError binding = set_current(c);
    if (binding != kCGLNoError) return binding;
#ifndef __OHOS__
    std::lock_guard videoGuard(c->video->mutex);video_erase(c,video_bound(target));c->videoCPUUploads++;
#endif
    auto get=reinterpret_cast<void (*)(GLenum,GLint *)>(eglGetProcAddress("glGetIntegerv"));
    auto bind=reinterpret_cast<void (*)(GLenum,GLuint)>(eglGetProcAddress("glBindBuffer"));
    auto store=reinterpret_cast<void (*)(GLenum,GLint)>(eglGetProcAddress("glPixelStorei"));
    auto image=reinterpret_cast<void (*)(GLenum,GLint,GLint,GLsizei,GLsizei,GLint,GLenum,GLenum,const void *)>(eglGetProcAddress("glTexImage2D"));
    auto error=reinterpret_cast<GLenum (*)()>(eglGetProcAddress("glGetError"));
    if (!get || !bind || !store || !image || !error) return kCGLBadCodeModule;
    GLint pbo,alignment,rowLength,skipRows,skipPixels;
    get(GL_PIXEL_UNPACK_BUFFER_BINDING,&pbo);get(GL_UNPACK_ALIGNMENT,&alignment);
    get(GL_UNPACK_ROW_LENGTH,&rowLength);get(GL_UNPACK_SKIP_ROWS,&skipRows);get(GL_UNPACK_SKIP_PIXELS,&skipPixels);
    bind(GL_PIXEL_UNPACK_BUFFER,0);store(GL_UNPACK_ALIGNMENT,1);
    store(GL_UNPACK_ROW_LENGTH,(GLint)(stride/elementBytes));store(GL_UNPACK_SKIP_ROWS,0);store(GL_UNPACK_SKIP_PIXELS,0);
    image(target,0,(GLint)internalFormat,width,height,0,format,type,data);
    GLenum status=error();
    store(GL_UNPACK_ALIGNMENT,alignment);store(GL_UNPACK_ROW_LENGTH,rowLength);
    store(GL_UNPACK_SKIP_ROWS,skipRows);store(GL_UNPACK_SKIP_PIXELS,skipPixels);bind(GL_PIXEL_UNPACK_BUFFER,(GLuint)pbo);
    return status==GL_NO_ERROR ? kCGLNoError : status==GL_OUT_OF_MEMORY ? kCGLBadAlloc : kCGLBadValue;
}
#ifndef __OHOS__
#include "opengl_video.inc"
#endif
int accelerated() { return backend().ready && backend().accelerated; }
} // namespace
uintptr_t opengl_symbol(const std::string &name) {
#define ENTRY(n,f) if (name == "_mine_host_" #n) return reinterpret_cast<uintptr_t>(&f)
    ENTRY(cgl_choose,choose); ENTRY(cgl_describe,describe);
    ENTRY(cgl_format_retain,format_retain); ENTRY(cgl_format_release,format_release);
    ENTRY(cgl_create,create); ENTRY(cgl_retain,context_retain); ENTRY(cgl_retain_count,context_retain_count); ENTRY(cgl_release,context_release);
    ENTRY(cgl_current_set,select_current); ENTRY(cgl_current_get,get_current); ENTRY(cgl_format_get,get_format);
    ENTRY(cgl_lock,lock); ENTRY(cgl_unlock,unlock); ENTRY(cgl_flush,flush); ENTRY(gl_proc,gl_proc); ENTRY(glu_proc,glu_proc);
    ENTRY(cgl_drawable,drawable); ENTRY(cgl_copy_frame,copy_frame); ENTRY(cgl_parameter,parameter); ENTRY(gl_accelerated,accelerated);
    ENTRY(cgl_use_layer_context,use_layer_context);
#ifndef __OHOS__
    ENTRY(cgl_cv_texture_write,cv_texture_write); ENTRY(cgl_cv_texture_release,cv_texture_release);
    ENTRY(cgl_cv_texture_import,cv_texture_import);
    ENTRY(cgl_import_decode,video_import);ENTRY(cgl_video_stats,video_stats);
#else
    if (name == "_mine_host_cgl_import_decode")
        return reinterpret_cast<uintptr_t>(+[](CGLContextObj, GLenum, GLenum, GLsizei, GLsizei,
                                               GLenum, GLenum, uintptr_t, uint32_t) { return 0; });
    if (name == "_mine_host_cgl_video_stats")
        return reinterpret_cast<uintptr_t>(+[](CGLContextObj, mine_cgl_video_counters *) { return -1; });
#endif
    ENTRY(cgl_upload_2d,upload_2d);
    ENTRY(cgl_window,window_drawable);ENTRY(cgl_display,context_display);ENTRY(cgl_direct,direct);ENTRY(cgl_present_stats,present_stats);
#undef ENTRY
    return 0;
}
} // namespace mine
