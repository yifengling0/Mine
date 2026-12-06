// SPDX-License-Identifier: MIT
// EGL texture handoff adapted from HSM's NativeWindow producer.
#include "native_drawable.h"

#include <EGL/egl.h>
#include <GLES3/gl3.h>
#include <native_buffer/native_buffer.h>
#include <native_window/external_window.h>
#include <cerrno>
#include <memory>
#include <mutex>
#include <unordered_map>

namespace mine::ohos {
namespace {
struct CurrentContext {
    EGLDisplay display = eglGetCurrentDisplay();
    EGLContext context = eglGetCurrentContext();
    EGLSurface read = eglGetCurrentSurface(EGL_READ);
    EGLSurface draw = eglGetCurrentSurface(EGL_DRAW);

    bool Restore() const {
        return eglMakeCurrent(display, draw, read, context) == EGL_TRUE;
    }
};

class DrawableProducer {
public:
    explicit DrawableProducer(NativeWindow *window) : window_(window) {}
    ~DrawableProducer() {
        Reset();
        OH_NativeWindow_DestroyNativeWindow(window_);
    }

    int Present(GLuint texture, uint32_t width, uint32_t height, bool flipY) {
        const CurrentContext source;
        if (source.context == EGL_NO_CONTEXT || !glIsTexture(texture)) return -EINVAL;
        auto ready = glFenceSync(GL_SYNC_GPU_COMMANDS_COMPLETE, 0);
        if (!ready) return -EIO;
        glFlush();
        if (!Open(source, width, height) || !eglMakeCurrent(display_, output_, output_, context_)) {
            if (source.Restore()) glDeleteSync(ready);
            return -EIO;
        }
        glWaitSync(ready, 0, GL_TIMEOUT_IGNORED);
        glDeleteSync(ready);
        glBindFramebuffer(GL_READ_FRAMEBUFFER, readFramebuffer_);
        glFramebufferTexture2D(GL_READ_FRAMEBUFFER, GL_COLOR_ATTACHMENT0, GL_TEXTURE_2D, texture, 0);
        const bool complete = glCheckFramebufferStatus(GL_READ_FRAMEBUFFER) == GL_FRAMEBUFFER_COMPLETE;
        if (complete) {
            glBlitFramebuffer(0, flipY ? height : 0, width, flipY ? 0 : height,
                              0, 0, width, height, GL_COLOR_BUFFER_BIT, GL_NEAREST);
        }
        glFramebufferTexture2D(GL_READ_FRAMEBUFFER, GL_COLOR_ATTACHMENT0, GL_TEXTURE_2D, 0, 0);
        const bool copied = complete && glGetError() == GL_NO_ERROR;
        auto consumed = glFenceSync(GL_SYNC_GPU_COMMANDS_COMPLETE, 0);
        if (consumed) glFlush();
        else glFinish();
        const bool swapped = copied && eglSwapBuffers(display_, output_) == EGL_TRUE;
        const bool restored = source.Restore();
        if (consumed) {
            if (restored) glWaitSync(consumed, 0, GL_TIMEOUT_IGNORED);
            else glFinish();
            glDeleteSync(consumed);
        }
        return swapped && restored ? 0 : -EIO;
    }

private:
    bool Open(const CurrentContext &source, uint32_t width, uint32_t height) {
        if (output_ != EGL_NO_SURFACE && source.display == display_ && source.context == sourceContext_ &&
            width == width_ && height == height_) return true;
        Reset();
        display_ = source.display;
        sourceContext_ = source.context;
        width_ = width;
        height_ = height;
        constexpr uint64_t usage = NATIVEBUFFER_USAGE_HW_RENDER | NATIVEBUFFER_USAGE_HW_TEXTURE;
        if (OH_NativeWindow_NativeWindowHandleOpt(window_, SET_BUFFER_GEOMETRY, int(width), int(height)) ||
            OH_NativeWindow_NativeWindowHandleOpt(window_, SET_FORMAT, NATIVEBUFFER_PIXEL_FMT_RGBA_8888) ||
            OH_NativeWindow_NativeWindowHandleOpt(window_, SET_USAGE, usage) ||
            OH_NativeWindow_NativeWindowHandleOpt(window_, SET_TIMEOUT, 0)) return false;
        const EGLint attributes[] {EGL_SURFACE_TYPE, EGL_WINDOW_BIT, EGL_RENDERABLE_TYPE, EGL_OPENGL_ES3_BIT,
            EGL_RED_SIZE, 8, EGL_GREEN_SIZE, 8, EGL_BLUE_SIZE, 8, EGL_ALPHA_SIZE, 8, EGL_NONE};
        EGLConfig config = nullptr;
        EGLint count = 0;
        if (!eglChooseConfig(display_, attributes, &config, 1, &count) || !count) return false;
        const EGLint client[] {EGL_CONTEXT_CLIENT_VERSION, 3, EGL_NONE};
        context_ = eglCreateContext(display_, config, sourceContext_, client);
        if (context_ == EGL_NO_CONTEXT) return false;
        output_ = eglCreateWindowSurface(display_, config, reinterpret_cast<EGLNativeWindowType>(window_), nullptr);
        if (output_ == EGL_NO_SURFACE || !eglMakeCurrent(display_, output_, output_, context_)) {
            Reset();
            return false;
        }
        eglSwapInterval(display_, 0);
        glGenFramebuffers(1, &readFramebuffer_);
        if (!readFramebuffer_) {
            source.Restore();
            Reset();
            return false;
        }
        return true;
    }

    void Reset() {
        if (output_ != EGL_NO_SURFACE) eglDestroySurface(display_, output_);
        if (context_ != EGL_NO_CONTEXT) eglDestroyContext(display_, context_);
        output_ = EGL_NO_SURFACE;
        context_ = EGL_NO_CONTEXT;
        readFramebuffer_ = 0;
    }

    NativeWindow *window_;
    EGLDisplay display_ = EGL_NO_DISPLAY;
    EGLContext sourceContext_ = EGL_NO_CONTEXT;
    EGLContext context_ = EGL_NO_CONTEXT;
    EGLSurface output_ = EGL_NO_SURFACE;
    GLuint readFramebuffer_ = 0;
    uint32_t width_ = 0, height_ = 0;
};


struct Drawable {
    uint64_t generation;
    uint32_t width;
    uint32_t height;
    std::shared_ptr<DrawableProducer> producer;
};
std::mutex drawablesMutex;
std::unordered_map<uint32_t, Drawable> drawables;
}

bool AttachDrawable(uint32_t surface, uint64_t generation, uint32_t width, uint32_t height,
                    NativeWindow *window) {
    std::lock_guard lock(drawablesMutex);
    if (!window || !width || !height || drawables.size() >= 64 || drawables.contains(surface))
        return false;
    try {
        auto [entry, inserted] = drawables.emplace(surface, Drawable {generation, width, height, nullptr});
        if (!inserted) return false;
        try {
            entry->second.producer = std::make_shared<DrawableProducer>(window);
        } catch (...) {
            drawables.erase(entry);
            return false;
        }
    } catch (...) {
        return false;
    }
    return true;
}

void DetachDrawable(uint32_t surface, uint64_t generation) {
    std::lock_guard lock(drawablesMutex);
    const auto entry = drawables.find(surface);
    if (entry != drawables.end() && entry->second.generation == generation) drawables.erase(entry);
}

bool PresentDrawable(uint32_t surface, uint32_t texture, uint32_t width, uint32_t height) {
    std::shared_ptr<DrawableProducer> producer;
    {
        std::lock_guard lock(drawablesMutex);
        const auto entry = drawables.find(surface);
        if (entry == drawables.end() || entry->second.width != width || entry->second.height != height)
            return false;
        producer = entry->second.producer;
    }
    return producer->Present(texture, width, height, false) == 0;
}

bool HasDrawable(uint32_t surface, uint32_t width, uint32_t height) {
    std::lock_guard lock(drawablesMutex);
    const auto entry = drawables.find(surface);
    return entry != drawables.end() && entry->second.width == width && entry->second.height == height;
}
}
