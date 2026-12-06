#pragma once

#include <EGL/egl.h>
#include <EGL/eglext.h>
#include <GLES3/gl3.h>
#include <array>
#include <cstdint>
#include <unordered_map>
#include <vector>

struct NativeWindow;

class WaylandGles {
public:
    struct Rect {
        int left = 0, top = 0, right = 0, bottom = 0;
        bool Empty() const { return left >= right || top >= bottom; }
        bool Intersects(const Rect &other) const;
        void Include(const Rect &other);
    };
    struct ContentDamage {
        Rect bounds;
        uint64_t baseRevision;
    };

    ~WaylandGles();
    bool Open(NativeWindow *window, int offscreenWidth = 0, int offscreenHeight = 0);
    bool MakeCurrent() const;
    const char *Renderer() const;
    bool Begin(int width, int height, bool wallpaper = true);
    void Layer(const void *surface, uint64_t revision, const unsigned char *bgra,
               int width, int height, int64_t x, int64_t y, bool alpha, const ContentDamage *damage = nullptr);
    // The NativeImage texture remains in this EGL context until Present returns.
    bool ExternalLayer(const void *surface, uint64_t revision, GLuint texture, const float (&transform)[16],
                       int width, int height, int64_t x, int64_t y, bool alpha);
    bool SnapshotExternal(GLuint texture, const float (&transform)[16], int width, int height,
                          bool alpha, std::vector<unsigned char> &pixels);
    bool Present(bool allowPartialOutput);
    void InvalidateOutput();
    uint64_t UploadedBytes() const { return uploadedBytes_; }
    uint64_t RepaintedPixels() const { return repaintedPixels_; }
    bool SupportsBufferAge() const { return queryBufferAge_; }
    bool SupportsExternalLayers() const { return externalProgram_ != 0; }

private:
    struct SceneLayer {
        const void *surface;
        uint64_t revision;
        const unsigned char *bgra;
        int width, height;
        int64_t x, y;
        bool alpha;
        Rect bounds;
        ContentDamage damage;
        GLuint externalTexture = 0;
        std::array<float, 16> transform {};
    };
    struct Texture {
        GLuint name = 0;
        int width = 0;
        int height = 0;
        uint64_t revision = 0;
        uint64_t frame = 0;
    };
    Rect SceneDamage() const;
    Rect RepairDamage(Rect damage, const Rect &full) const;
    Rect LayerBounds(int width, int height, int64_t x, int64_t y) const;
    void DrawLayer(const SceneLayer &layer);
    void UploadLayer(const SceneLayer &layer);

    EGLDisplay display_ = EGL_NO_DISPLAY;
    EGLContext context_ = EGL_NO_CONTEXT;
    EGLSurface output_ = EGL_NO_SURFACE;
    PFNEGLSWAPBUFFERSWITHDAMAGEKHRPROC swapWithDamage_ = nullptr;
    bool queryBufferAge_ = false;
    bool hasPresented_ = false;
    GLuint program_ = 0;
    GLint rectangle_ = -1;
    GLint opaque_ = -1;
    GLint renderTarget_ = -1;
    GLuint externalProgram_ = 0;
    GLint externalRectangle_ = -1;
    GLint externalOpaque_ = -1;
    GLint externalTransform_ = -1;
    int width_ = 0;
    int height_ = 0;
    EGLint outputWidth_ = 0;
    EGLint outputHeight_ = 0;
    uint64_t frame_ = 0;
    uint64_t uploadedBytes_ = 0;
    uint64_t repaintedPixels_ = 0;
    uint64_t wallpaperRevision_ = 0;
    size_t damageCount_ = 0;
    std::array<Rect, 4> damageHistory_ {};
    std::vector<SceneLayer> layers_;
    std::vector<SceneLayer> presentedLayers_;
    std::unordered_map<const void *, Texture> textures_;
    std::vector<uint32_t> wallpaper_;
};
