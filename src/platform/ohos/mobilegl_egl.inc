// SPDX-License-Identifier: MIT
// This provider stays private to CGL. AppKit and the compositor continue to
// use the system EGL dispatcher and keep their own current contexts.
struct MobileEgl {
    void *library = nullptr;
    bool ready = false;
#define MINE_MOBILE_EGL_FUNCTIONS(F) \
    F(eglGetDisplay) F(eglInitialize) F(eglGetError) F(eglBindAPI) F(eglChooseConfig) \
    F(eglGetConfigAttrib) F(eglCreateContext) F(eglDestroyContext) F(eglCreatePbufferSurface) \
    F(eglDestroySurface) F(eglGetCurrentContext) F(eglGetCurrentDisplay) F(eglGetCurrentSurface) \
    F(eglMakeCurrent) F(eglGetProcAddress)
#define DECLARE(name) decltype(&::name) name = nullptr;
    MINE_MOBILE_EGL_FUNCTIONS(DECLARE)
#undef DECLARE

    MobileEgl() {
        if (!std::getenv("MOBILEGL_BACKEND_TYPE")) ::setenv("MOBILEGL_BACKEND_TYPE", "DirectGLES", 0);
        library = dlopen("libMobileGL.so", RTLD_NOW | RTLD_LOCAL);
        if (!library) return;
        ready = true;
#define LOAD(name) name = reinterpret_cast<decltype(name)>(dlsym(library, #name)); ready &= name != nullptr;
        MINE_MOBILE_EGL_FUNCTIONS(LOAD)
#undef LOAD
        if (!ready) { dlclose(library); library = nullptr; }
    }
#undef MINE_MOBILE_EGL_FUNCTIONS
};

const MobileEgl &mobileEgl() {
    static const MobileEgl provider;
    return provider;
}

#define eglGetError mobileEgl().eglGetError
#define eglBindAPI mobileEgl().eglBindAPI
#define eglChooseConfig mobileEgl().eglChooseConfig
#define eglGetConfigAttrib mobileEgl().eglGetConfigAttrib
#define eglCreateContext mobileEgl().eglCreateContext
#define eglDestroyContext mobileEgl().eglDestroyContext
#define eglCreatePbufferSurface mobileEgl().eglCreatePbufferSurface
#define eglDestroySurface mobileEgl().eglDestroySurface
#define eglGetCurrentContext mobileEgl().eglGetCurrentContext
#define eglGetCurrentDisplay mobileEgl().eglGetCurrentDisplay
#define eglGetCurrentSurface mobileEgl().eglGetCurrentSurface
#define eglMakeCurrent mobileEgl().eglMakeCurrent
#define eglGetProcAddress mobileEgl().eglGetProcAddress
