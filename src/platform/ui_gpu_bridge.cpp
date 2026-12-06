// SPDX-License-Identifier: MIT
// Each UI renderer owns a separate EGL context. A host call restores the
// application's previous EGL/CGL context before returning to guest code.
#include "ui_gpu.hpp"
#ifndef __OHOS__
#include "web_frame.hpp"
#include "window_gl.hpp"
#include "screen_window.hpp"
#include "decode_devices.hpp"
#include "egl_device.hpp"
#include <EGL/egl.h>
#include <EGL/eglext.h>
#include <GL/glcorearb.h>
#include <mine_gfx.h>
#include <drm_fourcc.h>
#include <fcntl.h>
#include <sys/stat.h>
#else
#include "native_drawable.h"
#include <hilog/log.h>
#include <EGL/eglext.h>
#include <GLES3/gl32.h>
#endif
#include <algorithm>
#include <array>
#include <list>
#include <cstring>
#include <unistd.h>
#include <climits>
#include <cstdio>
#include <cstdlib>
#include <memory>
#include <optional>
#include <functional>
#include <vector>
#include <mutex>
#include <thread>
#include <unordered_map>
#include <map>
namespace mine {
#ifdef __OHOS__
uintptr_t window_symbol(const std::string &);
uint32_t wayland_native_drawable_surface(int64_t window);
bool wayland_native_drawable_commit(int64_t window);
#endif
namespace {
#ifdef __OHOS__
constexpr EGLenum uiClientApi = EGL_OPENGL_ES_API;
constexpr EGLint uiRenderableType = EGL_OPENGL_ES3_BIT;
constexpr EGLint uiContextAttributes[] = {
    EGL_CONTEXT_MAJOR_VERSION, 3, EGL_CONTEXT_MINOR_VERSION, 2, EGL_NONE
};
#else
constexpr EGLenum uiClientApi = EGL_OPENGL_API;
constexpr EGLint uiRenderableType = EGL_OPENGL_BIT;
constexpr EGLint uiContextAttributes[] = {
    EGL_CONTEXT_MAJOR_VERSION, 3, EGL_CONTEXT_MINOR_VERSION, 3,
    EGL_CONTEXT_OPENGL_PROFILE_MASK, EGL_CONTEXT_OPENGL_CORE_PROFILE_BIT, EGL_NONE
};
#endif
struct Backend {
    EGLDisplay display=EGL_NO_DISPLAY;
    explicit Backend(bool window) {
#ifdef __OHOS__
        (void)window;
        const auto candidate = eglGetDisplay(EGL_DEFAULT_DISPLAY);
        if (candidate != EGL_NO_DISPLAY && eglInitialize(candidate, nullptr, nullptr))
            display = candidate;
#else
        void *native=window?wayland_gl_display():nullptr;
        if(window && !native)return;
        display=egl_devices::initialize(window?EGL_PLATFORM_WAYLAND_KHR:EGL_PLATFORM_SURFACELESS_MESA,native).value;
#endif
    }
};
Backend &backend(bool window) {
    if(window){static Backend value(true);return value;}
    static Backend value(false);return value;
}
#ifndef __OHOS__
struct ExternalImageApi {
    using BindImage=void(*)(GLenum,void*);
    PFNEGLCREATEIMAGEKHRPROC createImage=nullptr;
    PFNEGLDESTROYIMAGEKHRPROC destroyImage=nullptr;
    PFNEGLCREATESYNCKHRPROC createSync=nullptr;
    PFNEGLDESTROYSYNCKHRPROC destroySync=nullptr;
    PFNEGLWAITSYNCKHRPROC waitSync=nullptr;
    PFNEGLDUPNATIVEFENCEFDANDROIDPROC duplicateFence=nullptr;
    BindImage bindImage=nullptr;
    PFNGLGENTEXTURESPROC genTextures=nullptr;
    PFNGLDELETETEXTURESPROC deleteTextures=nullptr;
    PFNGLBINDTEXTUREPROC bindTexture=nullptr;
    PFNGLACTIVETEXTUREPROC activeTexture=nullptr;
    PFNGLGETERRORPROC getError=nullptr;
    PFNGLFLUSHPROC flush=nullptr;
    bool importExtensions=false;
    bool entrypoints=false;

    explicit ExternalImageApi(EGLDisplay display) {
        const char *extensions=eglQueryString(display,EGL_EXTENSIONS);
        const bool nativeFence=egl_devices::extension(extensions,"EGL_ANDROID_native_fence_sync");
        if (nativeFence) {
            createSync=reinterpret_cast<PFNEGLCREATESYNCKHRPROC>(eglGetProcAddress("eglCreateSyncKHR"));
            destroySync=reinterpret_cast<PFNEGLDESTROYSYNCKHRPROC>(eglGetProcAddress("eglDestroySyncKHR"));
            duplicateFence=reinterpret_cast<PFNEGLDUPNATIVEFENCEFDANDROIDPROC>(eglGetProcAddress("eglDupNativeFenceFDANDROID"));
        }
        importExtensions=extensions&&std::strstr(extensions,"EGL_EXT_image_dma_buf_import_modifiers")&&
            nativeFence&&std::strstr(extensions,"EGL_KHR_wait_sync");
        if(!importExtensions)return;
        createImage=reinterpret_cast<PFNEGLCREATEIMAGEKHRPROC>(eglGetProcAddress("eglCreateImageKHR"));
        destroyImage=reinterpret_cast<PFNEGLDESTROYIMAGEKHRPROC>(eglGetProcAddress("eglDestroyImageKHR"));
        waitSync=reinterpret_cast<PFNEGLWAITSYNCKHRPROC>(eglGetProcAddress("eglWaitSyncKHR"));
        bindImage=reinterpret_cast<BindImage>(eglGetProcAddress("glEGLImageTargetTexture2DOES"));
        genTextures=reinterpret_cast<PFNGLGENTEXTURESPROC>(eglGetProcAddress("glGenTextures"));
        deleteTextures=reinterpret_cast<PFNGLDELETETEXTURESPROC>(eglGetProcAddress("glDeleteTextures"));
        bindTexture=reinterpret_cast<PFNGLBINDTEXTUREPROC>(eglGetProcAddress("glBindTexture"));
        activeTexture=reinterpret_cast<PFNGLACTIVETEXTUREPROC>(eglGetProcAddress("glActiveTexture"));
        getError=reinterpret_cast<PFNGLGETERRORPROC>(eglGetProcAddress("glGetError"));
        flush=reinterpret_cast<PFNGLFLUSHPROC>(eglGetProcAddress("glFlush"));
        entrypoints=createImage&&destroyImage&&createSync&&destroySync&&waitSync&&duplicateFence&&
            bindImage&&genTextures&&deleteTextures&&bindTexture&&activeTexture&&getError&&flush;
    }
};
std::map<uint64_t,GLenum> sampleableModifiers(EGLDisplay display,uint32_t fourcc) {
    auto query=reinterpret_cast<PFNEGLQUERYDMABUFMODIFIERSEXTPROC>(eglGetProcAddress("eglQueryDmaBufModifiersEXT"));
    EGLint count=0;
    if(!query||!query(display,EGLint(fourcc),0,nullptr,nullptr,&count)||count<=0||count>4096)return {};
    std::vector<EGLuint64KHR> modifiers(count);
    std::vector<EGLBoolean> externalOnly(count);
    if(!query(display,EGLint(fourcc),count,modifiers.data(),externalOnly.data(),&count))return {};
    std::map<uint64_t,GLenum> result;
    for(EGLint i=0;i<count;i++) {
        if(!externalOnly[i])result[modifiers[i]]=GL_TEXTURE_2D;
        else result.try_emplace(modifiers[i],uiExternalTexture);
    }
    return result;
}
struct ImportedImageKey {
    std::array<dev_t,4> devices{};
    std::array<ino_t,4> inodes{};
    std::array<uint32_t,4> offsets{},strides{};
    uint32_t width,height,fourcc,planes,transfer;
    uint64_t modifier;
    /* Producer-stable allocation identity; 0 falls back to stat identity. */
    uint64_t allocationKey;
    uint32_t renderMajor,renderMinor;
    bool operator==(const ImportedImageKey &) const = default;
};
struct ImportedImage {
    ImportedImageKey key;
    EGLDisplay display;
    EGLImageKHR image=EGL_NO_IMAGE_KHR;
    PFNEGLDESTROYIMAGEKHRPROC destroy=nullptr;
    uint64_t handle=0,bytes=0;
    std::array<int,4> fds{{-1,-1,-1,-1}};
    ~ImportedImage() {
        // Keeping a descriptor, rather than its numeric value alone, also
        // prevents a destroyed producer's DMA-BUF inode from being recycled
        // into a false cache hit. EGL/GL retain the imported allocation too.
        if(image!=EGL_NO_IMAGE_KHR)destroy(display,image);
        for(int fd:fds)if(fd>=0)close(fd);
    }
};
constexpr size_t maxImportedImages=16;
constexpr uint64_t maxImportedBytes=64u*1024u*1024u;
#endif
UIWindowDamage unite(UIWindowDamage a, UIWindowDamage b) {
    if (a.empty()) return b;
    if (b.empty()) return a;
    return {std::min(a.left,b.left),std::min(a.top,b.top),std::max(a.right,b.right),std::max(a.bottom,b.bottom)};
}
#ifndef __OHOS__
std::array<EGLint, 4> eglRectangle(UIWindowDamage damage, uint32_t height) {
    return {damage.left,int(height)-damage.bottom,damage.right-damage.left,damage.bottom-damage.top};
}
uint64_t pixels(UIWindowDamage damage) {
    return uint64_t(damage.right-damage.left)*uint64_t(damage.bottom-damage.top);
}
#endif
struct UIContext {
    EGLDisplay display=EGL_NO_DISPLAY;
    EGLContext context=EGL_NO_CONTEXT;
    EGLSurface surface=EGL_NO_SURFACE;
    uint64_t renderer=0;
#ifdef __OHOS__
    int64_t window = 0;
    uint32_t scale = 1;
    std::vector<uint32_t> bitmap;
    bool lastPresentShared = false;
#else
    std::shared_ptr<WaylandUIWindow> window;
#endif
    std::thread::id owner=std::this_thread::get_id();
    uint32_t width=0,height=0;
    UIWindowDamage pendingDamage;
#ifndef __OHOS__
    bool directResolve=false;
    bool queryBufferAge=false;
    PFNEGLSETDAMAGEREGIONKHRPROC setDamageRegion=nullptr;
    PFNEGLSWAPBUFFERSWITHDAMAGEKHRPROC swapWithDamage=nullptr;
    std::array<UIWindowDamage,4> damageHistory{};
    unsigned damageFrames=0;
#endif
    bool batching=false,batchFailed=false;
    uint64_t recorded=0,replayed=0,flushes=0;
    std::vector<std::function<int()>> pending;
#ifndef __OHOS__
    bool identityQueried=false;
    std::string physicalDevice;
    std::map<uint64_t,int> producerDevices;
    std::map<uint32_t,std::map<uint64_t,GLenum>> importModifiers;
    std::optional<ExternalImageApi> externalImageApi;
    std::list<std::unique_ptr<ImportedImage>> importedImages;
    uint64_t importedBytes=0,importCreates=0,importHits=0,importEvictions=0;
#endif
    std::mutex retirementMutex;
    std::vector<uint64_t> retiredRasters;
    void drainRetiredRasters() {
        std::vector<uint64_t> retired;
        { std::lock_guard guard(retirementMutex);retired.swap(retiredRasters); }
        for(uint64_t raster:retired)mine_ui_gpu_raster_release(renderer,raster);
    }
    UIWindowDamage fullDamage() const { return {0,0,int(width),int(height)}; }
#ifdef __OHOS__
    void invalidateDamage() { pendingDamage = fullDamage(); }
#else
    bool cacheImports=[] {
        const char *value=std::getenv("MINE_GPU_UI_IMPORT_CACHE");
        return !value||std::strcmp(value,"0");
    }();
    void invalidateDamage() {
        damageFrames=0;
        pendingDamage=fullDamage();
    }
    void didPresent(UIWindowDamage damage) {
        std::move_backward(damageHistory.begin(),damageHistory.end()-1,damageHistory.end());
        damageHistory.front()=damage;
        if(damageFrames<damageHistory.size())++damageFrames;
        pendingDamage={};
    }
    UIWindowDamage repairDamage(UIWindowDamage damage, EGLint &age) {
        const auto full=fullDamage();
        if(damage==full || !queryBufferAge || !damageFrames ||
           !eglQuerySurface(display,surface,EGL_BUFFER_AGE_EXT,&age) || age<=0 ||
           unsigned(age-1)>damageFrames) return full;
        auto repair=damage;
        for(int i=0;i<age-1;++i) repair=unite(repair,damageHistory[i]);
        if(repair!=full && setDamageRegion) {
            auto rect=eglRectangle(repair,height);
            if(!setDamageRegion(display,surface,rect.data(),1)) return full;
        }
        return repair;
    }
    void discardImport(std::list<std::unique_ptr<ImportedImage>>::iterator entry) {
        mine_ui_gpu_image_release(renderer,(*entry)->handle);
        importedBytes-=(*entry)->bytes;
        importedImages.erase(entry);
    }
    void clearImports() {
        while(!importedImages.empty())discardImport(importedImages.begin());
    }
    int deviceRelation(const mine_gfx_interop_info &info){
        uint64_t key=(uint64_t(info.render_major)<<32)|info.render_minor;
        if(auto previous=producerDevices.find(key);previous!=producerDevices.end())return previous->second;
        if(!identityQueried){
            identityQueried=true;
            auto query=reinterpret_cast<PFNEGLQUERYDISPLAYATTRIBEXTPROC>(eglGetProcAddress("eglQueryDisplayAttribEXT"));
            auto string=reinterpret_cast<PFNEGLQUERYDEVICESTRINGEXTPROC>(eglGetProcAddress("eglQueryDeviceStringEXT"));
            EGLAttrib value=0;
            if(query&&string&&query(display,EGL_DEVICE_EXT,&value)){
                auto device=reinterpret_cast<EGLDeviceEXT>(value);
                const char *node=string(device,EGL_DRM_RENDER_NODE_FILE_EXT);
                if(!node)node=string(device,EGL_DRM_DEVICE_FILE_EXT);
                if(node)if(auto physical=decode_devices::physical_node(node))physicalDevice=*physical;
            }
        }
        std::error_code error;
        auto physical=std::filesystem::canonical(std::filesystem::path("/sys/dev/char")/
            (std::to_string(info.render_major)+":"+std::to_string(info.render_minor))/"device",error);
        int relation=physicalDevice.empty()||error ? 0 : physical.string()==physicalDevice ? 1 : 2;
        producerDevices.emplace(key,relation);return relation;
    }
    GLenum importTarget(uint32_t fourcc,uint64_t modifier){
        auto [entries,first]=importModifiers.try_emplace(fourcc);
        if(first)entries->second=sampleableModifiers(display,fourcc);
        auto found=entries->second.find(modifier);
        return found!=entries->second.end()?found->second:0;
    }
#endif
    ~UIContext() {
        // EGLImages need no current GL context. Normal destroy() first removes
        // their registered textures while this renderer's context is current.
#ifndef __OHOS__
        importedImages.clear();
#endif
        if(surface!=EGL_NO_SURFACE)eglDestroySurface(display,surface);
        if(context!=EGL_NO_CONTEXT)eglDestroyContext(display,context);
    }
};
struct Current {
    EGLDisplay priorDisplay=eglGetCurrentDisplay();
    EGLContext priorContext=eglGetCurrentContext();
    EGLSurface priorDraw=eglGetCurrentSurface(EGL_DRAW),priorRead=eglGetCurrentSurface(EGL_READ);
    EGLenum priorAPI=eglQueryAPI();
    UIContext &ui;
    bool active=false;
    bool alreadyCurrent=false;
    bool forceUnbind=false;
    explicit Current(UIContext &value,bool unbindOnExit=false):ui(value),forceUnbind(unbindOnExit) {
        if(ui.owner!=std::this_thread::get_id())return;
        if(priorContext==ui.context && priorDisplay==ui.display &&
           priorDraw==ui.surface && priorRead==ui.surface && priorAPI==uiClientApi) {
            active=true;
            alreadyCurrent=true;
        } else {
            active=eglBindAPI(uiClientApi) &&
                eglMakeCurrent(ui.display,ui.surface,ui.surface,ui.context);
        }
        if(active && ui.pending.empty())ui.drainRetiredRasters();
    }
    ~Current() {
        if(!active) {
            if(eglQueryAPI()!=priorAPI)eglBindAPI(priorAPI);
            return;
        }
        if(alreadyCurrent && !forceUnbind)return;
        // Recorded draws use one EGL binding during replay. Control then
        // returns to the guest, which can issue its own EGL/GL calls.
        if(priorContext!=EGL_NO_CONTEXT && priorContext!=ui.context) {
            if(priorAPI!=uiClientApi) {
                eglMakeCurrent(ui.display,EGL_NO_SURFACE,EGL_NO_SURFACE,EGL_NO_CONTEXT);
                eglBindAPI(priorAPI);
            }
            eglMakeCurrent(priorDisplay,priorDraw,priorRead,priorContext);
        } else {
            eglMakeCurrent(ui.display,EGL_NO_SURFACE,EGL_NO_SURFACE,EGL_NO_CONTEXT);
            if(priorAPI!=uiClientApi)eglBindAPI(priorAPI);
        }
    }
};
std::mutex contextsMutex;
std::unordered_map<uint64_t,std::shared_ptr<UIContext>> contexts;
std::shared_ptr<UIContext> lookup(uint64_t handle) {
    std::lock_guard guard(contextsMutex);auto it=contexts.find(handle);
    if(it==contexts.end() || it->second->owner!=std::this_thread::get_id())return {};
    return it->second;
}
// Buffer only copied draw arguments; callbacks never inherit the UI context.
int flushPending(UIContext &ui) {
    if(ui.batchFailed)return -1;
    if(ui.pending.empty())return 0;
    ++ui.flushes;
    try {
        // A replay contains only copied draw arguments. Resource changes
        // flush it first, so report driver errors before the next barrier.
        UIReplayScope scope(ui.renderer, UIReplayScope::ErrorChecks::AtReplayEnd);
        if(!scope.active()) {ui.pending.clear();ui.batchFailed=true;return -1;}
        for(const auto &draw:ui.pending) {
            if(draw()) {
#ifdef __OHOS__
                if(std::getenv("MINE_TRACE_GPU_UI"))
                    OH_LOG_Print(LOG_APP, LOG_WARN, 0x1200, "MineGPU", "Batch failed after %{public}llu draws (%{public}s)",
                                 (unsigned long long)ui.replayed, draw.target_type().name());
#endif
                ui.pending.clear();ui.batchFailed=true;return -1;
            }
            ++ui.replayed;
        }
        if(scope.checkDrawErrors()) {ui.pending.clear();ui.batchFailed=true;return -1;}
    } catch(...) {
        ui.pending.clear();ui.batchFailed=true;return -1;
    }
    ui.pending.clear();ui.drainRetiredRasters();return 0;
}
int batchBegin(uint64_t h) {
    auto ui=lookup(h);if(!ui || ui->batching)return -1;
    ui->pending.clear();ui->batchFailed=false;ui->batching=true;
    ui->recorded=ui->replayed=ui->flushes=0;
    return 0;
}
int batchEnd(uint64_t h) {
    auto ui=lookup(h);if(!ui || !ui->batching)return -1;
    int result=-1;
    if(!ui->batchFailed) {
        if(ui->pending.empty())result=0;
        else {
            Current current(*ui,true);
            if(current.active)result=flushPending(*ui);
            else if (std::getenv("MINE_TRACE_GPU_UI"))
                std::fprintf(stderr, "mine: GPU UI batch context activation failed (EGL 0x%04x)\n", eglGetError());
        }
    }
    if(eglGetCurrentContext()==ui->context)
        eglMakeCurrent(ui->display,EGL_NO_SURFACE,EGL_NO_SURFACE,EGL_NO_CONTEXT);
    ui->pending.clear();ui->batching=false;ui->batchFailed=false;
    if(std::getenv("MINE_TRACE_GPU_BATCH"))
        std::fprintf(stderr,"mine: GPU draw batch handle=%llu recorded=%llu replayed=%llu flushes=%llu result=%d\n",
            (unsigned long long)h,(unsigned long long)ui->recorded,
            (unsigned long long)ui->replayed,(unsigned long long)ui->flushes,result);
    return result;
}
int batchCancel(uint64_t h) {
    auto ui=lookup(h);if(!ui || !ui->batching)return -1;
    if(eglGetCurrentContext()==ui->context)
        eglMakeCurrent(ui->display,EGL_NO_SURFACE,EGL_NO_SURFACE,EGL_NO_CONTEXT);
    ui->pending.clear();ui->batching=false;ui->batchFailed=false;return 0;
}
struct BadDrawPayload {};
void requirePayload(bool valid) {if(!valid)throw BadDrawPayload{};}
template<class Immediate,class Capture>
int drawOrRecord(const std::shared_ptr<UIContext> &ui,Immediate immediate,Capture capture) {
    if(!ui->batching) {
        Current current(*ui);if(!current.active)return -1;
        return immediate();
    }
    if(ui->batchFailed)return -1;
    try {ui->pending.emplace_back(capture());++ui->recorded;return 0;}
    catch(...) {ui->pending.clear();ui->batchFailed=true;return -1;}
}
int host_rect(uint64_t h,const mine_ui_gpu_state *s,const struct mine_ui_gpu_rect *r) {
    auto ui=lookup(h);if(!ui)return -1;
    return drawOrRecord(ui,[=]{return mine_ui_gpu_rect(h,s,r);},[=] {
        requirePayload(s&&r);return [h,state=*s,rect=*r]{return mine_ui_gpu_rect(h,&state,&rect);};
    });
}
int host_image(uint64_t h,const mine_ui_gpu_state *s,uint64_t image,
               const struct mine_ui_gpu_rect *source,const struct mine_ui_gpu_rect *destination,
               float alpha,int flip,int linear) {
    auto ui=lookup(h);if(!ui)return -1;
    return drawOrRecord(ui,[=]{return mine_ui_gpu_image(h,s,image,source,destination,alpha,flip,linear);},[=] {
        requirePayload(s&&source&&destination);
        return [h,state=*s,image,src=*source,dst=*destination,alpha,flip,linear] {
            return mine_ui_gpu_image(h,&state,image,&src,&dst,alpha,flip,linear);
        };
    });
}
int host_image_clamped(uint64_t h,const mine_ui_gpu_state *s,uint64_t image,
               const struct mine_ui_gpu_rect *source,const struct mine_ui_gpu_rect *destination,
               float alpha,int flip,int linear,const struct mine_ui_gpu_rect *clamp) {
    auto ui=lookup(h);if(!ui)return -1;
    return drawOrRecord(ui,[=]{return mine_ui_gpu_image_clamped(h,s,image,source,destination,alpha,flip,linear,clamp);},[=] {
        requirePayload(s&&source&&destination);
        struct mine_ui_gpu_rect cap{};if(clamp)cap=*clamp;
        return [h,state=*s,image,src=*source,dst=*destination,alpha,flip,linear,
                cap,hasClamp=clamp!=nullptr] {
            return mine_ui_gpu_image_clamped(h,&state,image,&src,&dst,alpha,flip,linear,
                                              hasClamp?&cap:nullptr);
        };
    });
}
int host_image_sliced(uint64_t h,const mine_ui_gpu_state *s,uint64_t image,
               const struct mine_ui_gpu_rect *destination,float alpha,int invert,int linear,
               const mine_ui_gpu_slices *slices) {
    auto ui=lookup(h);if(!ui)return -1;
    return drawOrRecord(ui,[=]{return mine_ui_gpu_image_sliced(h,s,image,destination,alpha,invert,linear,slices);},[=] {
        requirePayload(s&&destination&&slices);
        return [h,state=*s,image,dst=*destination,alpha,invert,linear,caps=*slices] {
            return mine_ui_gpu_image_sliced(h,&state,image,&dst,alpha,invert,linear,&caps);
        };
    });
}
int host_path(uint64_t h,const mine_ui_gpu_state *s,const mine_ui_gpu_point *points,
              uint32_t n,const uint32_t *ends,uint32_t contours,uint32_t rule) {
    auto ui=lookup(h);if(!ui)return -1;
    return drawOrRecord(ui,[=]{return mine_ui_gpu_path(h,s,points,n,ends,contours,rule);},[=] {
        requirePayload(s&&(!n||points)&&(!contours||ends)&&n<=INT32_MAX);
        std::vector<mine_ui_gpu_point> savedPoints;if(n)savedPoints.assign(points,points+n);
        std::vector<uint32_t> savedEnds;if(contours)savedEnds.assign(ends,ends+contours);
        return [h,state=*s,p=std::move(savedPoints),e=std::move(savedEnds),rule] {
            return mine_ui_gpu_path(h,&state,p.data(),p.size(),e.data(),e.size(),rule);
        };
    });
}
int host_gradient(uint64_t h,const mine_ui_gpu_state *s,const struct mine_ui_gpu_rect *bounds,
                  const struct mine_ui_gpu_gradient *gradient,const mine_ui_gpu_gradient_stop *stops,uint32_t count) {
    auto ui=lookup(h);if(!ui)return -1;
    return drawOrRecord(ui,[=]{return mine_ui_gpu_gradient(h,s,bounds,gradient,stops,count);},[=] {
        requirePayload(s&&bounds&&gradient&&(!count||stops));
        std::vector<mine_ui_gpu_gradient_stop> saved;if(count)saved.assign(stops,stops+count);
        return [h,state=*s,area=*bounds,parameters=*gradient,colors=std::move(saved)] {
            int result=mine_ui_gpu_gradient(h,&state,&area,&parameters,colors.data(),colors.size());
#ifdef __OHOS__
            if (result && std::getenv("MINE_TRACE_GPU_UI") && !colors.empty())
                OH_LOG_Print(LOG_APP,LOG_WARN,0x1200,"MineGPU",
                    "Gradient rejected kind=%{public}u options=%{public}u blend=%{public}u stops=%{public}zu alpha=%{public}g..%{public}g extent=%{public}gx%{public}g",
                    parameters.radial,parameters.reserved,state.blend,colors.size(),colors.front().alpha,colors.back().alpha,area.width,area.height);
#endif
            return result;
        };
    });
}
int host_glyphs(uint64_t h,const mine_ui_gpu_state *s,const mine_ui_gpu_glyph_quad *quads,uint32_t count) {
    auto ui=lookup(h);if(!ui)return -1;
    return drawOrRecord(ui,[=]{return mine_ui_gpu_glyphs(h,s,quads,count);},[=] {
        requirePayload(s&&(!count||quads));
        std::vector<mine_ui_gpu_glyph_quad> saved;if(count)saved.assign(quads,quads+count);
        return [h,state=*s,glyphs=std::move(saved)] {
            return mine_ui_gpu_glyphs(h,&state,glyphs.data(),glyphs.size());
        };
    });
}

uint64_t create(uint32_t width,uint32_t height,uint32_t samples,int64_t window=0,int scale=1) {
    if(!width || !height || width>16384 || height>16384 || scale<1 || scale>8 ||
       width>16384u/unsigned(scale) || height>16384u/unsigned(scale))return 0;
    auto ui=std::make_shared<UIContext>();ui->display=backend(window!=0).display;
    if(ui->display==EGL_NO_DISPLAY)return 0;
    EGLenum priorAPI=eglQueryAPI();
    if(!eglBindAPI(uiClientApi))return 0;
#ifdef __OHOS__
    const bool windowSurface = false;
#else
    const bool windowSurface = window != 0;
#endif
    const EGLint attributes[]={EGL_SURFACE_TYPE,windowSurface?EGL_WINDOW_BIT:EGL_PBUFFER_BIT,
        EGL_RENDERABLE_TYPE,uiRenderableType,EGL_RED_SIZE,8,EGL_GREEN_SIZE,8,EGL_BLUE_SIZE,8,EGL_ALPHA_SIZE,8,EGL_NONE};
    EGLConfig config=nullptr;EGLint count=0;
    if(!eglChooseConfig(ui->display,attributes,&config,1,&count) || !count){eglBindAPI(priorAPI);return 0;}
#ifndef __OHOS__
    if(windowSurface) {
        auto hasValue=[&](EGLint attribute,EGLint expected) {
            EGLint actual=0;
            return eglGetConfigAttrib(ui->display,config,attribute,&actual)&&actual==expected;
        };
        ui->directResolve=hasValue(EGL_COLOR_BUFFER_TYPE,EGL_RGB_BUFFER)&&hasValue(EGL_RED_SIZE,8)&&
            hasValue(EGL_GREEN_SIZE,8)&&hasValue(EGL_BLUE_SIZE,8)&&hasValue(EGL_ALPHA_SIZE,8)&&
            hasValue(EGL_SAMPLE_BUFFERS,0);
    }
#endif
    ui->context=eglCreateContext(ui->display,config,EGL_NO_CONTEXT,uiContextAttributes);
    eglBindAPI(priorAPI);
    if(ui->context==EGL_NO_CONTEXT)return 0;
#ifndef __OHOS__
    if(windowSurface) {
        ui->window=wayland_ui_create(window,width,height,scale);if(!ui->window)return 0;
        ui->surface=eglCreatePlatformWindowSurface(ui->display,config,ui->window->window,nullptr);
    } else
#endif
    {
        const EGLint pbuffer[]={EGL_WIDTH,1,EGL_HEIGHT,1,EGL_NONE};
        ui->surface=eglCreatePbufferSurface(ui->display,config,pbuffer);
    }
    if(ui->surface==EGL_NO_SURFACE)return 0;
    ui->width=width*scale;ui->height=height*scale;
#ifdef __OHOS__
    ui->window = window;
    ui->scale = scale;
    ui->invalidateDamage();
#else
    if(ui->window) {
        ui->invalidateDamage();
        const char *extensions=eglQueryString(ui->display,EGL_EXTENSIONS);
        if(egl_devices::extension(extensions,"EGL_KHR_partial_update"))
            ui->setDamageRegion=reinterpret_cast<PFNEGLSETDAMAGEREGIONKHRPROC>(eglGetProcAddress("eglSetDamageRegionKHR"));
        ui->queryBufferAge=ui->setDamageRegion || egl_devices::extension(extensions,"EGL_EXT_buffer_age");
        if(egl_devices::extension(extensions,"EGL_KHR_swap_buffers_with_damage"))
            ui->swapWithDamage=reinterpret_cast<PFNEGLSWAPBUFFERSWITHDAMAGEKHRPROC>(eglGetProcAddress("eglSwapBuffersWithDamageKHR"));
        else if(egl_devices::extension(extensions,"EGL_EXT_swap_buffers_with_damage"))
            ui->swapWithDamage=reinterpret_cast<PFNEGLSWAPBUFFERSWITHDAMAGEKHRPROC>(eglGetProcAddress("eglSwapBuffersWithDamageEXT"));
    }
#endif
    {
        Current current(*ui);if(!current.active)return 0;
#ifndef __OHOS__
        if (ui->window) {
            // Let the Wayland EGL driver pace queued buffers against the
            // compositor. Keep this opt-in because swap can block the guest
            // UI thread when the compositor cannot accept another buffer.
            const char *pace=std::getenv("MINE_EGL_UI_PACE");
            const bool paced=pace && !std::strcmp(pace,"1");
            EGLint interval=0, maximum=0;
            if (paced && eglGetConfigAttrib(ui->display,config,EGL_MAX_SWAP_INTERVAL,&maximum) && maximum>=1)
                interval=1;
            if (!eglSwapInterval(ui->display,interval)) {
                if (!interval || !eglSwapInterval(ui->display,0)) return 0;
                interval=0;
            }
            if (paced && std::getenv("MINE_TRACE_GPU_UI"))
                std::fprintf(stderr,"mine: GPU UI swap interval=%d\n",interval);
        }
#endif
        ui->renderer=mine_ui_gpu_create(ui->width,ui->height,samples);
        if(ui->renderer && std::getenv("MINE_TRACE_GPU_UI")) {
            auto string=reinterpret_cast<PFNGLGETSTRINGPROC>(eglGetProcAddress("glGetString"));
            const auto *name=string?string(GL_RENDERER):nullptr;
            std::fprintf(stderr,"mine: GPU UI renderer=%s\n",name?reinterpret_cast<const char *>(name):"unknown");
        }
    }
    if(!ui->renderer)return 0;
#ifndef __OHOS__
    decode_note_egl_display(ui->display,windowSurface);
#endif
    std::lock_guard guard(contextsMutex);contexts[ui->renderer]=ui;return ui->renderer;
}
uint64_t createOffscreen(uint32_t w,uint32_t h,uint32_t samples) { return create(w,h,samples); }
uint64_t createWindow(int64_t window,uint32_t w,uint32_t h,uint32_t scale,uint32_t samples) { return create(w,h,samples,window,scale); }
static int releaseRenderer(uint64_t handle,int64_t closingWindow) {
    auto ui=lookup(handle);
#ifdef __OHOS__
    if (!ui || (closingWindow && ui->window != closingWindow)) return -1;
#else
    if(!ui || (closingWindow && (!ui->window || ui->window->parent!=closingWindow)))return -1;
#endif
    {
        Current current(*ui,true);if(!current.active)return -1;
        flushPending(*ui); // failed frames still release their original resources
        ui->pending.clear();ui->batching=false;ui->batchFailed=false;
#ifdef __OHOS__
        if (ui_gpu_destroy_renderer(handle, ui->display, EGL_NO_SURFACE)) return -1;
#else
        ui->clearImports();
        if(closingWindow && current.priorContext==ui->context)return -1;
        if(ui_gpu_destroy_renderer(handle,ui->display,closingWindow ? ui->surface : EGL_NO_SURFACE))return -1;
        if(closingWindow)ui->surface=EGL_NO_SURFACE;
#endif
    }
#ifndef __OHOS__
    web_frame_renderer_destroyed(handle);
#endif
    { std::lock_guard guard(contextsMutex);contexts.erase(handle); }
    if(closingWindow) {
#ifdef __OHOS__
        using CloseWindow = void (*)(int64_t);
        const auto close = reinterpret_cast<CloseWindow>(window_symbol("_mine_host_window_close"));
        close(closingWindow);
#else
        // Current has unbound the surface. Destroy the native Wayland objects
        // and flush their requests before the unbound EGLContext is destroyed.
        wayland_close_window(closingWindow);
        ui->window.reset();
#endif
    }
    return 0;
}
int destroy(uint64_t handle) { return releaseRenderer(handle,0); }
int closeWindow(uint64_t handle,int64_t number) { return number ? releaseRenderer(handle,number) : -1; }
int resizeWindow(uint64_t h,uint32_t width,uint32_t height,uint32_t scale) {
    auto ui=lookup(h);if(!ui || !ui->window)return -1;
    Current current(*ui);if(!current.active || flushPending(*ui))return -1;
#ifdef __OHOS__
    if (!width || !height || scale < 1 || scale > 8 || width > 16384 / scale || height > 16384 / scale)
        return -1;
    ui->scale = scale;
#else
    if(!wayland_ui_update(ui->window,width,height,scale))return -1;
#endif
    if(mine_ui_gpu_resize(h,width*scale,height*scale))return -1;
    if(ui->width!=width*scale || ui->height!=height*scale) {
        ui->width=width*scale;ui->height=height*scale;
        ui->invalidateDamage();
    }
    return 0;
}
int presentWindow(uint64_t h) {
    auto ui=lookup(h);if(!ui || !ui->window)return -1;
#ifdef __OHOS__
    Current current(*ui);
    if (!current.active || flushPending(*ui)) return -1;
    const uint32_t surface = wayland_native_drawable_surface(ui->window);
    if (surface && ohos::HasDrawable(surface, ui->width, ui->height)) {
        uint32_t texture = 0, width = 0, height = 0;
        if (!mine_ui_gpu_texture(h, &texture, &width, &height) &&
            ohos::PresentDrawable(surface, texture, width, height) &&
            wayland_native_drawable_commit(ui->window)) {
            if (!ui->lastPresentShared && std::getenv("MINE_TRACE_GPU_UI"))
                std::fprintf(stderr, "mine: GLES NativeImage window=%lld size=%ux%u readbacks=0\n",
                             static_cast<long long>(ui->window), width, height);
            ui->lastPresentShared = true;
            ui->pendingDamage = {};
            return 0;
        }
    }
    if (ui->lastPresentShared) {
        ui->lastPresentShared = false;
        ui->invalidateDamage();
    }
    const size_t count = size_t(ui->width) * ui->height;
    try {
        if (ui->bitmap.size() != count) {
            ui->bitmap.resize(count);
            ui->invalidateDamage();
        }
    } catch (const std::bad_alloc &) {
        return -1;
    }
    if (!ui->pendingDamage.empty() &&
        ui_gpu_readback_region(h, ui->bitmap.data(), ui->bitmap.size(), ui->pendingDamage))
        return -1;
    using Present = int (*)(int64_t, int32_t, int32_t, int32_t, const uint32_t *);
    const auto present = reinterpret_cast<Present>(window_symbol("_mine_host_window_present_scaled"));
    const int result = present(ui->window, ui->width / ui->scale, ui->height / ui->scale,
                               ui->scale, ui->bitmap.data());
    if (!result) {
        ui->pendingDamage = {};
        if (std::getenv("MINE_TRACE_GPU_UI")) {
            mine_ui_gpu_stats stats {};
            if (!mine_ui_gpu_get_stats(h, &stats) && stats.readbacks == 1) {
                std::fprintf(stderr, "mine: GLES UI first frame window=%lld size=%ux%u draw_calls=%llu\n",
                             static_cast<long long>(ui->window), ui->width, ui->height,
                             static_cast<unsigned long long>(stats.draw_calls));
            }
        }
    }
    return result;
#else
    std::lock_guard guard(ui->window->mutex);if(!ui->window->alive)return -1;
    Current current(*ui,true);if(!current.active || flushPending(*ui))return -1;
    const auto full=ui->fullDamage();
    const auto damage=ui->pendingDamage.empty()?full:ui->pendingDamage;
    EGLint age=0;
    const auto repair=ui->repairDamage(damage,age);
    if(ui_gpu_present_window(h,ui->width,ui->height,ui->directResolve,repair)) {
        ui->invalidateDamage();
        return -1;
    }
    uint64_t serial=0;
    std::shared_ptr<WaylandUISwapTrace> trace;
    if(!wayland_ui_before_present(ui->window,&serial,&trace))return -1;
    EGLSyncKHR fence=EGL_NO_SYNC_KHR;
    if (trace) {
        if (!ui->externalImageApi) ui->externalImageApi.emplace(ui->display);
        const auto &api=*ui->externalImageApi;
        if (api.createSync && api.destroySync && api.duplicateFence)
            fence=api.createSync(ui->display,EGL_SYNC_NATIVE_FENCE_ANDROID,nullptr);
    }
    auto rect=eglRectangle(damage,ui->height);
    bool usedDamage=ui->swapWithDamage && damage!=full;
    const auto swapBegin=trace ? wayland_ui_trace_now() : 0;
    bool swapped=usedDamage?ui->swapWithDamage(ui->display,ui->surface,rect.data(),1)
                           :eglSwapBuffers(ui->display,ui->surface);
    if (trace) {
        const auto swapEnd=wayland_ui_trace_now();
        int fd=-1;
        if (fence!=EGL_NO_SYNC_KHR) {
            const auto &api=*ui->externalImageApi;
            // The swap flushes this GL context, including the preceding fence.
            if (swapped) fd=api.duplicateFence(ui->display,fence);
            api.destroySync(ui->display,fence);
        }
        wayland_ui_record_swap(trace,swapBegin,swapEnd,fd,swapped);
    }
    if(!swapped) {
        ui->invalidateDamage();
        return -1;
    }
    ui->didPresent(damage);
    std::shared_ptr<WindowCaptureSource> capture;
    if(!wayland_ui_after_present(ui->window,serial,&capture))return -1;
    if (capture) {
        try {
            auto frame = std::make_shared<WindowCaptureFrame>();
            frame->width = ui->width;
            frame->height = ui->height;
            frame->pixels.resize(size_t(frame->width) * frame->height);
            if (!mine_ui_gpu_readback(h, frame->pixels.data(), uint32_t(frame->pixels.size())))
                wayland_publish_window_frame(capture, std::move(frame));
        } catch (const std::bad_alloc &) {
            // The capture has no new frame, but the window was presented.
        }
    }
    web_frame_presented(h);
    static const bool traceDamage=std::getenv("MINE_TRACE_GPU_DAMAGE")!=nullptr;
    if(traceDamage)
        std::fprintf(stderr,"mine: GPU UI damage window=%lld age=%d damaged=%llu repaired=%llu total=%llu hinted=%d\n",
                     (long long)ui->window->parent,age,(unsigned long long)pixels(damage),
                     (unsigned long long)pixels(repair),(unsigned long long)pixels(full),int(usedDamage));
    if(std::getenv("MINE_TRACE_GPU_UI")) {
        mine_ui_gpu_stats stats{};mine_ui_gpu_get_stats(h,&stats);
        std::fprintf(stderr,"mine: GPU UI window=%lld size=%ux%u draws=%llu rects=%llu paths=%llu images=%llu glyphs=%llu readbacks=%llu uploads=%llu\n",
            (long long)ui->window->parent,ui->width,ui->height,(unsigned long long)stats.draw_calls,
            (unsigned long long)stats.rects,(unsigned long long)stats.paths,(unsigned long long)stats.images,
            (unsigned long long)stats.glyphs,(unsigned long long)stats.readbacks,(unsigned long long)stats.upload_bytes);
    }
    return 0;
#endif
}
#define WRAP(ret,name,params,args,failure) static ret host_##name params { auto ui=lookup(h);if(!ui)return failure;Current current(*ui);if(!current.active || flushPending(*ui))return failure;return mine_ui_gpu_##name args; }
WRAP(int,resize,(uint64_t h,uint32_t w,uint32_t height),(h,w,height),-1)
static int host_begin_region(uint64_t h,uint32_t color,int left,int top,int right,int bottom) {
    auto ui=lookup(h);if(!ui)return -1;
    Current current(*ui);if(!current.active || flushPending(*ui))return -1;
    int result=mine_ui_gpu_begin_region(h,color,left,top,right,bottom);
    if(!result && ui->window) {
        UIWindowDamage damage{std::max(left,0),std::max(top,0),
                              std::min(right,int(ui->width)),std::min(bottom,int(ui->height))};
        ui->pendingDamage=unite(ui->pendingDamage,damage);
    }
    return result;
}
static int host_begin(uint64_t h,uint32_t color) {
    return host_begin_region(h,color,0,0,INT_MAX,INT_MAX);
}
WRAP(uint64_t,image_upload,(uint64_t h,uint64_t image,uint64_t version,uint32_t w,uint32_t height,uint32_t stride,const uint32_t *pixels),(h,image,version,w,height,stride,pixels),0)
WRAP(int,image_release,(uint64_t h,uint64_t image),(h,image),-1)
WRAP(uint64_t,clip_path,(uint64_t h,const mine_ui_gpu_state *state,const mine_ui_gpu_point *points,uint32_t n,const uint32_t *ends,uint32_t contours,uint32_t rule),(h,state,points,n,ends,contours,rule),0)
WRAP(int,clip_release,(uint64_t h,uint64_t mask),(h,mask),-1)
WRAP(uint64_t,glyph_mask,(uint64_t h,const mine_ui_gpu_glyph_key *key,uint32_t w,uint32_t height,uint32_t stride,const uint8_t *coverage),(h,key,w,height,stride,coverage),0)
WRAP(int,group_begin,(uint64_t h),(h),-1)
WRAP(int,group_end,(uint64_t h,float alpha),(h,alpha),-1)
WRAP(uint64_t,raster_begin,(uint64_t h,uint64_t raster,uint32_t w,uint32_t height),(h,raster,w,height),0)
WRAP(int,raster_end,(uint64_t h,uint64_t raster,int commit),(h,raster,commit),-1)
WRAP(int,raster_get_stats,(uint64_t h,mine_ui_gpu_raster_stats *stats),(h,stats),-1)
static int host_raster_release(uint64_t h,uint64_t raster) {
    std::shared_ptr<UIContext> ui;
    {
        std::lock_guard registry(contextsMutex);
        auto it=contexts.find(h);if(it==contexts.end())return -1;
        if(it->second->owner!=std::this_thread::get_id()) {
            // Worker releases only enqueue IDs. Keep the lookup protected
            // through the enqueue, leaving destruction to the context owner.
            std::lock_guard queue(it->second->retirementMutex);
            it->second->retiredRasters.push_back(raster);return 0;
        }
        ui=it->second;
    }
    Current current(*ui);if(!current.active || flushPending(*ui))return -1;
    return mine_ui_gpu_raster_release(h,raster);
}
static int host_raster_draw(uint64_t h,const mine_ui_gpu_state *s,uint64_t raster,
                             const struct mine_ui_gpu_rect *destination,float alpha,int flip,int linear) {
    auto ui=lookup(h);if(!ui)return -1;
    return drawOrRecord(ui,[=]{return mine_ui_gpu_raster_draw(h,s,raster,destination,alpha,flip,linear);},[=]{
        requirePayload(s&&destination);
        return [h,state=*s,raster,dst=*destination,alpha,flip,linear]{return mine_ui_gpu_raster_draw(h,&state,raster,&dst,alpha,flip,linear);};
    });
}
WRAP(int,effect_begin,(uint64_t h),(h),-1)
WRAP(int,effect_end,(uint64_t h,const mine_ui_gpu_state *state,const mine_ui_gpu_effect *effect),(h,state,effect),-1)
WRAP(int,effect_cancel,(uint64_t h),(h),-1)
WRAP(int,get_stats,(uint64_t h,mine_ui_gpu_stats *stats),(h,stats),-1)
WRAP(int,readback,(uint64_t h,uint32_t *pixels,uint32_t count),(h,pixels,count),-1)
#undef WRAP
static int host_font_draw(uint64_t h,uint64_t font,const mine_glyph *glyphs,uint32_t count,
                          const mine_text_target *target,uint64_t mask) {
#if defined(__OHOS__) && !defined(MINE_OHOS_GPU_FONTS)
    (void)h;
    (void)font;
    (void)glyphs;
    (void)count;
    (void)target;
    (void)mask;
    return -1;
#else
    auto ui=lookup(h);
    if(!ui || !target || target->mask || (count && !glyphs))return -1;
    if(ui->batching && ui->batchFailed)return -1;
    Current current(*ui);if(!current.active)return -1;
    UIReplayScope scope(h);if(!scope.active())return -1;
    // Preparing glyphs only updates the renderer's atlas. Queue its quads
    // with the surrounding draws so a warm font cannot break their batch.
    if (ui->batching)
        return font_draw_gpu(h,font,glyphs,count,target,mask,
            [](void *context,uint64_t handle,const mine_ui_gpu_state &state,
               std::vector<mine_ui_gpu_glyph_quad> &&quads) {
                auto &ui=*static_cast<UIContext *>(context);
                try {
                    ui.pending.emplace_back([handle,state,quads=std::move(quads)] {
                        return mine_ui_gpu_glyphs(handle,&state,quads.data(),quads.size());
                    });
                    ++ui.recorded;
                    return 0;
                } catch (...) {
                    ui.pending.clear();ui.batchFailed=true;return -1;
                }
            },ui.get());
    return font_draw_gpu(h,font,glyphs,count,target,mask);
#endif
}
}
uintptr_t ui_gpu_bridge_symbol(const std::string &name) {
#define ENTRY(n,fn) if(name=="_mine_host_ui_gpu_" #n)return reinterpret_cast<uintptr_t>(&fn)
    ENTRY(create,createOffscreen);ENTRY(destroy,destroy);ENTRY(window_create,createWindow);ENTRY(window_close,closeWindow);
    ENTRY(batch_begin,batchBegin);ENTRY(batch_end,batchEnd);ENTRY(batch_cancel,batchCancel);
    ENTRY(window_resize,resizeWindow);ENTRY(window_present,presentWindow);
#define CALL(n) ENTRY(n,host_##n)
    CALL(resize);CALL(begin);CALL(begin_region);CALL(rect);CALL(image_upload);CALL(image_release);CALL(image);CALL(image_clamped);CALL(image_sliced);
    CALL(gradient);
    CALL(path);CALL(clip_path);CALL(clip_release);CALL(glyph_mask);CALL(glyphs);CALL(group_begin);CALL(group_end);CALL(get_stats);CALL(readback);
    CALL(effect_begin);CALL(effect_end);CALL(effect_cancel);
    CALL(raster_begin);CALL(raster_end);CALL(raster_draw);CALL(raster_release);CALL(raster_get_stats);
    CALL(font_draw);
#undef CALL
#undef ENTRY
    return 0;
}
#ifndef __OHOS__
void ui_gpu_remember_peer(uint64_t handle,const std::shared_ptr<mine_gfx_peer_wake>& wake) {
    if (auto ui=lookup(handle); ui && ui->window) wayland_ui_remember_peer(ui->window,wake);
}
bool ui_gpu_is_other_device(uint64_t handle,const mine_gfx_interop_info &identity,bool &focused) {
    auto ui=lookup(handle);
    if (!ui || ui->owner!=std::this_thread::get_id() || ui->deviceRelation(identity)!=2) return false;
    focused=wayland_ui_has_focus(ui->window);
    return true;
}
const UIDisplayModifiers *ui_gpu_display_modifiers(uint32_t metalFormat) {
    const unsigned index=metalFormat==70?0:metalFormat==80?1:metalFormat==115?2:3;
    if(index==3||!wayland_display_for_adapter())return nullptr;
    static const auto formats=[] {
        std::array<UIDisplayModifiers,3> values{};
        EGLDisplay display=backend(true).display;
        EGLAttrib device=0;
        auto query=reinterpret_cast<PFNEGLQUERYDISPLAYATTRIBEXTPROC>(eglGetProcAddress("eglQueryDisplayAttribEXT"));
        auto string=reinterpret_cast<PFNEGLQUERYDEVICESTRINGEXTPROC>(eglGetProcAddress("eglQueryDeviceStringEXT"));
        if(display==EGL_NO_DISPLAY||!query||!string||!query(display,EGL_DEVICE_EXT,&device))return values;
        const char *node=string(reinterpret_cast<EGLDeviceEXT>(device),EGL_DRM_RENDER_NODE_FILE_EXT);
        uint32_t major=0,minor=0;
        if(!node||!decode_devices::character_device(node,major,minor))return values;
        constexpr uint32_t drmFormats[]={DRM_FORMAT_ABGR8888,DRM_FORMAT_ARGB8888,DRM_FORMAT_ABGR16161616F};
        for(unsigned i=0;i<values.size();i++) {
            values[i].renderMajor=major;values[i].renderMinor=minor;
            for(const auto &[modifier,target]:sampleableModifiers(display,drmFormats[i]))values[i].modifiers.push_back(modifier);
        }
        return values;
    }();
    return &formats[index];
}
bool ui_gpu_dmabuf_draw_is_clipped(uint64_t handle, const mine_ui_gpu_state *state,
                                 const struct mine_ui_gpu_rect *source,
                                 const struct mine_ui_gpu_rect *destination, float alpha) {
    auto ui = lookup(handle);
    // Target and clip changes flush the batch before changing renderer state.
    return ui && !ui->batchFailed && ui_gpu_image_is_clipped(handle, state, source, destination, alpha);
}

int ui_gpu_draw_dmabuf(uint64_t handle,const mine_ui_gpu_state*state,mine_gfx_dmabuf*image,const mine_gfx_interop_info*identity,
                       const struct mine_ui_gpu_rect*source,const struct mine_ui_gpu_rect*destination,
                       float alpha,int flip,int linear,uint32_t transfer,int*completionFd,char*diagnostic,size_t capacity){
    if(completionFd)*completionFd=-1;
    if(diagnostic&&capacity)diagnostic[0]=0;
    if(!image||!completionFd)return -1;
    struct Descriptors {
        mine_gfx_dmabuf*image;
        ~Descriptors(){for(int&fd:image->fds)if(fd>=0){close(fd);fd=-1;}if(image->sync_fd>=0){close(image->sync_fd);image->sync_fd=-1;}}
    }descriptors{image};
    auto fail=[&](const char*text){if(diagnostic&&capacity)std::snprintf(diagnostic,capacity,"%s (EGL 0x%x)",text,eglGetError());return -1;};
    if(image->struct_size!=sizeof(*image)||(image->flags&~MINE_GFX_DMABUF_SHARED_SYSTEM_MEMORY)||!image->plane_count||image->plane_count>4||
       (image->fourcc!=DRM_FORMAT_ARGB8888&&image->fourcc!=DRM_FORMAT_ABGR8888&&image->fourcc!=DRM_FORMAT_XRGB8888&&image->fourcc!=DRM_FORMAT_XBGR8888&&image->fourcc!=DRM_FORMAT_ABGR16161616F)||
       !image->width||!image->height||image->width>16384||image->height>16384)
        return fail("unsupported external UI image descriptor");
    std::array<struct stat,4> allocations{};
    for(uint32_t i=0;i<image->plane_count;++i)
        if(image->fds[i]<0||!image->strides[i]||fstat(image->fds[i],&allocations[i]))
            return fail("external UI image plane allocation unavailable");
    auto ui=lookup(handle);if(!ui)return fail("UI context owner unavailable");
    Current current(*ui);if(!current.active||flushPending(*ui))return fail("UI context replay unavailable");
    int relation=identity&&identity->struct_size==sizeof(*identity)&&identity->external?ui->deviceRelation(*identity):0;
    if(!relation)return fail("DMA-BUF producer or EGL renderer has no verified physical GPU");
    if(relation==2&&!(image->flags&MINE_GFX_DMABUF_SHARED_SYSTEM_MEMORY))
        return fail("cross-device renderer needs a DMA-BUF in shared system memory");
    // Resolve dispatch while this renderer's own display and GL context are
    // current. Subsequent imports into that same context use these pointers.
    if(!ui->externalImageApi)ui->externalImageApi.emplace(ui->display);
    const auto &api=*ui->externalImageApi;
    if(!api.importExtensions)
        return fail("EGL DMA-BUF or native fence support unavailable");
    const GLenum target=ui->importTarget(image->fourcc,image->modifier);
    if(!target)return fail("EGL cannot sample the producer DRM modifier");
    if(!api.entrypoints)return fail("EGL external image entrypoints unavailable");
    if(image->sync_fd>=0){
        EGLint attributes[]={EGL_SYNC_NATIVE_FENCE_FD_ANDROID,image->sync_fd,EGL_NONE};
        EGLSyncKHR fence=api.createSync(ui->display,EGL_SYNC_NATIVE_FENCE_ANDROID,attributes);
        if(fence==EGL_NO_SYNC_KHR)return fail("producer sync_fd import failed");
        image->sync_fd=-1; // EGL owns the successful native-fence import.
        bool waited=api.waitSync(ui->display,fence,0);api.destroySync(ui->display,fence);
        if(!waited)return fail("producer GPU wait failed");
    }
    ImportedImageKey key{};key.width=image->width;key.height=image->height;key.fourcc=image->fourcc;
    key.planes=image->plane_count;key.transfer=transfer;key.modifier=image->modifier;
    key.allocationKey=image->allocation_key;
    key.renderMajor=identity->render_major;key.renderMinor=identity->render_minor;
    // A producer's allocation number alone does not identify an import from
    // another process. The cache holds each dma-buf open until eviction.
    for(uint32_t i=0;i<image->plane_count;++i) {
        key.devices[i]=allocations[i].st_dev;
        key.inodes[i]=allocations[i].st_ino;
        key.offsets[i]=image->offsets[i];
        key.strides[i]=image->strides[i];
    }
    auto hit=std::find_if(ui->importedImages.begin(),ui->importedImages.end(),
                          [&](const auto &entry){return entry->key==key;});
    if(std::getenv("MINE_TRACE_UI_IMPORT_KEYS"))std::fprintf(stderr,"mine: ui import key %ux%u fourcc=%08x dev=%llu ino=%llu offset=%u stride=%u transfer=%u hit=%d\n",
        key.width,key.height,key.fourcc,(unsigned long long)key.devices[0],(unsigned long long)key.inodes[0],
        key.offsets[0],key.strides[0],key.transfer,hit!=ui->importedImages.end());
    uint64_t adopted=0;
    bool reused=hit!=ui->importedImages.end();
    std::unique_ptr<ImportedImage> temporary;
    if(reused) {
        adopted=(*hit)->handle;
        ui->importedImages.splice(ui->importedImages.begin(),ui->importedImages,hit);
        ++ui->importHits;
    } else {
        temporary=std::make_unique<ImportedImage>();
        temporary->key=key;temporary->display=ui->display;temporary->destroy=api.destroyImage;
        temporary->bytes=uint64_t(image->width)*image->height*
            (image->fourcc==DRM_FORMAT_ABGR16161616F?8u:4u);
        uint64_t allocationBytes=0;
        for(uint32_t i=0;i<image->plane_count;++i){bool duplicate=false;
            for(uint32_t j=0;j<i;++j)if(allocations[i].st_dev==allocations[j].st_dev&&allocations[i].st_ino==allocations[j].st_ino)duplicate=true;
            if(!duplicate&&allocations[i].st_size>0)allocationBytes+=uint64_t(allocations[i].st_size);
        }
        temporary->bytes=std::max(temporary->bytes,allocationBytes);
        std::vector<EGLint> attributes{EGL_WIDTH,static_cast<EGLint>(image->width),EGL_HEIGHT,static_cast<EGLint>(image->height),
            EGL_LINUX_DRM_FOURCC_EXT,static_cast<EGLint>(image->fourcc)};
        constexpr EGLint fdAttributes[]={EGL_DMA_BUF_PLANE0_FD_EXT,EGL_DMA_BUF_PLANE1_FD_EXT,EGL_DMA_BUF_PLANE2_FD_EXT,EGL_DMA_BUF_PLANE3_FD_EXT};
        constexpr EGLint offsetAttributes[]={EGL_DMA_BUF_PLANE0_OFFSET_EXT,EGL_DMA_BUF_PLANE1_OFFSET_EXT,EGL_DMA_BUF_PLANE2_OFFSET_EXT,EGL_DMA_BUF_PLANE3_OFFSET_EXT};
        constexpr EGLint pitchAttributes[]={EGL_DMA_BUF_PLANE0_PITCH_EXT,EGL_DMA_BUF_PLANE1_PITCH_EXT,EGL_DMA_BUF_PLANE2_PITCH_EXT,EGL_DMA_BUF_PLANE3_PITCH_EXT};
        constexpr EGLint loAttributes[]={EGL_DMA_BUF_PLANE0_MODIFIER_LO_EXT,EGL_DMA_BUF_PLANE1_MODIFIER_LO_EXT,EGL_DMA_BUF_PLANE2_MODIFIER_LO_EXT,EGL_DMA_BUF_PLANE3_MODIFIER_LO_EXT};
        constexpr EGLint hiAttributes[]={EGL_DMA_BUF_PLANE0_MODIFIER_HI_EXT,EGL_DMA_BUF_PLANE1_MODIFIER_HI_EXT,EGL_DMA_BUF_PLANE2_MODIFIER_HI_EXT,EGL_DMA_BUF_PLANE3_MODIFIER_HI_EXT};
        for(uint32_t i=0;i<image->plane_count;++i)attributes.insert(attributes.end(),{
            fdAttributes[i],image->fds[i],offsetAttributes[i],static_cast<EGLint>(image->offsets[i]),pitchAttributes[i],static_cast<EGLint>(image->strides[i]),
            loAttributes[i],static_cast<EGLint>(image->modifier),hiAttributes[i],static_cast<EGLint>(image->modifier>>32)});
        attributes.push_back(EGL_NONE);
        temporary->image=api.createImage(ui->display,EGL_NO_CONTEXT,EGL_LINUX_DMA_BUF_EXT,nullptr,attributes.data());
        if(temporary->image==EGL_NO_IMAGE_KHR)return fail("DMA-BUF EGLImage import failed");
        GLuint texture=0;api.genTextures(1,&texture);api.activeTexture(GL_TEXTURE0);api.bindTexture(target,texture);api.bindImage(target,temporary->image);
        if(api.getError()!=GL_NO_ERROR){api.deleteTextures(1,&texture);return fail("DMA-BUF GL texture binding failed");}
        adopted=mine_ui_gpu_image_texture(handle,texture,image->width,image->height,transfer,target==uiExternalTexture);
        if(!adopted){api.deleteTextures(1,&texture);return fail("UI imported texture registration failed");}
        temporary->handle=adopted;++ui->importCreates;
        if(ui->cacheImports&&temporary->bytes<=maxImportedBytes) {
            bool retained=true;
            for(uint32_t i=0;i<image->plane_count;++i){temporary->fds[i]=fcntl(image->fds[i],F_DUPFD_CLOEXEC,0);if(temporary->fds[i]<0)retained=false;}
            if(retained) {
                while(ui->importedImages.size()>=maxImportedImages ||
                      ui->importedBytes+temporary->bytes>maxImportedBytes) {
                    ui->discardImport(std::prev(ui->importedImages.end()));
                    ++ui->importEvictions;
                }
                const auto bytes=temporary->bytes;
                try {
                    ui->importedImages.push_front(std::move(temporary));
                    ui->importedBytes+=bytes;
                } catch(const std::bad_alloc &) {
                    // The import remains a valid one-frame texture when the
                    // optional cache cannot allocate its bookkeeping node.
                }
            }
        }
    }
    // After draw submission only a real consumer fence permits producer reuse.
    // If fence creation/export fails, -2 keeps the producer lease held; there
    // is no hidden glFinish/readback/CPU-copy fallback on the error path.
    *completionFd=-2;
    int result=mine_ui_gpu_image(handle,state,adopted,source,destination,alpha,flip,linear);
    EGLint fenceAttributes[]={EGL_SYNC_NATIVE_FENCE_FD_ANDROID,EGL_NO_NATIVE_FENCE_FD_ANDROID,EGL_NONE};
    EGLSyncKHR fence=api.createSync(ui->display,EGL_SYNC_NATIVE_FENCE_ANDROID,fenceAttributes);
    if(fence!=EGL_NO_SYNC_KHR){api.flush();int fd=api.duplicateFence(ui->display,fence);api.destroySync(ui->display,fence);if(fd>=0)*completionFd=fd;}
    if(temporary)mine_ui_gpu_image_release(handle,adopted);
    if(*completionFd<0)return fail("consumer native fence export failed; image reuse remains blocked");
    if(result)return fail("UI external image draw failed");
    if(std::getenv("MINE_TRACE_GPU_UI"))std::fprintf(stderr,"mine: zero-copy UI image=%ux%u fourcc=%08x modifier=%llu DRM=%u:%u physical-GPU=%s CPU-pixel-copy=0 import=%s cached=%zu creates=%llu hits=%llu evictions=%llu\n",image->width,image->height,image->fourcc,static_cast<unsigned long long>(image->modifier),identity->render_major,identity->render_minor,relation==1?"verified":"cross-device",reused?"reused":"new",ui->importedImages.size(),(unsigned long long)ui->importCreates,(unsigned long long)ui->importHits,(unsigned long long)ui->importEvictions);
    return 0;
}
bool ui_gpu_has_window(uint64_t handle){auto ui=lookup(handle);return ui&&bool(ui->window);}
#endif

}
