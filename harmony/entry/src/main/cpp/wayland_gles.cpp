#include "wayland_gles.h"
#include "desktop_wallpaper.h"

#include <GLES2/gl2ext.h>
#include <native_window/external_window.h>
#include <algorithm>
#include <cstring>
#include <new>

namespace {
constexpr const char *VertexShader = R"(#version 300 es
uniform vec4 rectangle;
out vec2 uv;
void main() {
    uv = vec2(float(gl_VertexID & 1), float(gl_VertexID >> 1));
    gl_Position = vec4(rectangle.xy + uv * rectangle.zw, 0.0, 1.0);
}
)";

constexpr const char *FragmentShader = R"(#version 300 es
precision highp float;
in vec2 uv;
uniform sampler2D pixels;
uniform bool opaque;
uniform bool renderTarget;
out vec4 color;
void main() {
    color = renderTarget ? texture(pixels, vec2(uv.x, 1.0 - uv.y)) : texture(pixels, uv).bgra;
    if (opaque) color.a = 1.0;
}
)";

constexpr const char *ExternalFragmentShader = R"(#version 300 es
#extension GL_OES_EGL_image_external_essl3 : require
precision highp float;
in vec2 uv;
uniform samplerExternalOES pixels;
uniform mat4 transform;
uniform bool opaque;
out vec4 color;
void main() {
    color = texture(pixels, (transform * vec4(uv.x, 1.0 - uv.y, 0.0, 1.0)).xy);
    if (opaque) color.a = 1.0;
}
)";

GLuint Compile(GLenum type, const char *source)
{
    const auto shader = glCreateShader(type);
    glShaderSource(shader, 1, &source, nullptr);
    glCompileShader(shader);
    GLint compiled = GL_FALSE;
    glGetShaderiv(shader, GL_COMPILE_STATUS, &compiled);
    if (compiled) return shader;
    glDeleteShader(shader);
    return 0;
}

GLuint LinkProgram(GLuint vertex, const char *source)
{
    const auto fragment = Compile(GL_FRAGMENT_SHADER, source);
    if (!fragment) return 0;
    const auto program = glCreateProgram();
    glAttachShader(program, vertex);
    glAttachShader(program, fragment);
    glLinkProgram(program);
    glDeleteShader(fragment);
    GLint linked = GL_FALSE;
    glGetProgramiv(program, GL_LINK_STATUS, &linked);
    if (linked) return program;
    glDeleteProgram(program);
    return 0;
}

bool HasExtension(const char *extensions, const char *name)
{
    if (!extensions) return false;
    const size_t length = std::strlen(name);
    for (auto *match = std::strstr(extensions, name); match; match = std::strstr(match + length, name)) {
        if ((match == extensions || match[-1] == ' ') && (match[length] == '\0' || match[length] == ' '))
            return true;
    }
    return false;
}
}

bool WaylandGles::Open(NativeWindow *window, int offscreenWidth, int offscreenHeight)
{
    if (!window && (offscreenWidth <= 0 || offscreenHeight <= 0)) return false;
    display_ = eglGetDisplay(EGL_DEFAULT_DISPLAY);
    if (display_ == EGL_NO_DISPLAY || !eglInitialize(display_, nullptr, nullptr) ||
        !eglBindAPI(EGL_OPENGL_ES_API)) return false;
    const EGLint configAttributes[] = {EGL_SURFACE_TYPE, window ? EGL_WINDOW_BIT : EGL_PBUFFER_BIT,
        EGL_RENDERABLE_TYPE, EGL_OPENGL_ES3_BIT, EGL_RED_SIZE, 8, EGL_GREEN_SIZE, 8,
        EGL_BLUE_SIZE, 8, EGL_ALPHA_SIZE, 8, EGL_NONE};
    const EGLint contextAttributes[] = {EGL_CONTEXT_CLIENT_VERSION, 3, EGL_NONE};
    EGLConfig config = nullptr;
    EGLint count = 0;
    if (!eglChooseConfig(display_, configAttributes, &config, 1, &count) || !count) return false;
    context_ = eglCreateContext(display_, config, EGL_NO_CONTEXT, contextAttributes);
    if (context_ == EGL_NO_CONTEXT) return false;
    const EGLint size[] = {EGL_WIDTH, offscreenWidth, EGL_HEIGHT, offscreenHeight, EGL_NONE};
    output_ = window ? eglCreateWindowSurface(display_, config, reinterpret_cast<EGLNativeWindowType>(window), nullptr)
                     : eglCreatePbufferSurface(display_, config, size);
    if (output_ == EGL_NO_SURFACE || !eglMakeCurrent(display_, output_, output_, context_)) return false;

    const auto *extensions = eglQueryString(display_, EGL_EXTENSIONS);
    queryBufferAge_ = HasExtension(extensions, "EGL_EXT_buffer_age") ||
                      HasExtension(extensions, "EGL_KHR_partial_update");
    if (HasExtension(extensions, "EGL_KHR_swap_buffers_with_damage")) {
        swapWithDamage_ = reinterpret_cast<PFNEGLSWAPBUFFERSWITHDAMAGEKHRPROC>(
            eglGetProcAddress("eglSwapBuffersWithDamageKHR"));
    } else if (HasExtension(extensions, "EGL_EXT_swap_buffers_with_damage")) {
        swapWithDamage_ = reinterpret_cast<PFNEGLSWAPBUFFERSWITHDAMAGEKHRPROC>(
            eglGetProcAddress("eglSwapBuffersWithDamageEXT"));
    }

    const auto vertex = Compile(GL_VERTEX_SHADER, VertexShader);
    if (!vertex) return false;
    program_ = LinkProgram(vertex, FragmentShader);
    if (HasExtension(reinterpret_cast<const char *>(glGetString(GL_EXTENSIONS)),
                     "GL_OES_EGL_image_external_essl3")) {
        externalProgram_ = LinkProgram(vertex, ExternalFragmentShader);
        if (externalProgram_) {
            externalRectangle_ = glGetUniformLocation(externalProgram_, "rectangle");
            externalOpaque_ = glGetUniformLocation(externalProgram_, "opaque");
            externalTransform_ = glGetUniformLocation(externalProgram_, "transform");
        }
    }
    glDeleteShader(vertex);
    if (!program_) return false;
    rectangle_ = glGetUniformLocation(program_, "rectangle");
    opaque_ = glGetUniformLocation(program_, "opaque");
    renderTarget_ = glGetUniformLocation(program_, "renderTarget");
    glUseProgram(program_);
    glBlendFunc(GL_ONE, GL_ONE_MINUS_SRC_ALPHA);
    eglSwapInterval(display_, 0);
    return glGetError() == GL_NO_ERROR;
}

WaylandGles::~WaylandGles()
{
    if (display_ == EGL_NO_DISPLAY) return;
    eglMakeCurrent(display_, EGL_NO_SURFACE, EGL_NO_SURFACE, EGL_NO_CONTEXT);
    if (output_ != EGL_NO_SURFACE) eglDestroySurface(display_, output_);
    if (context_ != EGL_NO_CONTEXT) eglDestroyContext(display_, context_);
    // The process shares the default EGL display with ArkUI.
    eglReleaseThread();
}

const char *WaylandGles::Renderer() const
{
    return reinterpret_cast<const char *>(glGetString(GL_RENDERER));
}

bool WaylandGles::MakeCurrent() const
{
    return context_ != EGL_NO_CONTEXT &&
           (eglGetCurrentContext() == context_ || eglMakeCurrent(display_, output_, output_, context_));
}

bool WaylandGles::Begin(int width, int height, bool wallpaper)
{
    if (!MakeCurrent()) return false;
    EGLint outputWidth = 0, outputHeight = 0;
    if (!eglQuerySurface(display_, output_, EGL_WIDTH, &outputWidth) ||
        !eglQuerySurface(display_, output_, EGL_HEIGHT, &outputHeight) ||
        outputWidth <= 0 || outputHeight <= 0) return false;
    const bool resized = width != width_ || height != height_;
    if (resized || outputWidth != outputWidth_ || outputHeight != outputHeight_) {
        presentedLayers_.clear();
        damageCount_ = 0;
        hasPresented_ = false;
    }
    width_ = width;
    height_ = height;
    outputWidth_ = outputWidth;
    outputHeight_ = outputHeight;
    layers_.clear();
    ++frame_;
    uploadedBytes_ = 0;
    repaintedPixels_ = 0;
    if (!wallpaper) return true;
    if (resized || wallpaper_.empty()) {
        DrawDesktopWallpaper(wallpaper_, width, height);
        ++wallpaperRevision_;
    }
    Layer(&wallpaper_, wallpaperRevision_,
          reinterpret_cast<const unsigned char *>(wallpaper_.data()), width, height, 0, 0, false);
    return true;
}

void WaylandGles::Layer(const void *surface, uint64_t revision, const unsigned char *bgra,
                        int width, int height, int64_t x, int64_t y, bool alpha, const ContentDamage *damage)
{
    const auto bounds = LayerBounds(width, height, x, y);
    if (bounds.Empty()) return;
    layers_.push_back({surface, revision, bgra, width, height, x, y, alpha, bounds,
                       damage ? *damage : ContentDamage {}});
}

bool WaylandGles::ExternalLayer(const void *surface, uint64_t revision, GLuint texture, const float (&transform)[16],
                               int width, int height, int64_t x, int64_t y, bool alpha)
{
    if (!externalProgram_ || !texture) return false;
    const auto bounds = LayerBounds(width, height, x, y);
    if (bounds.Empty()) return true;
    SceneLayer layer {surface, revision, nullptr, width, height, x, y, alpha, bounds, {}, texture};
    std::copy_n(transform, layer.transform.size(), layer.transform.begin());
    layers_.push_back(layer);
    return true;
}

bool WaylandGles::SnapshotExternal(GLuint texture, const float (&transform)[16],
                                   int width, int height, bool alpha,
                                   std::vector<unsigned char> &pixels)
{
    if (!externalProgram_ || !texture || width <= 0 || height <= 0 || !MakeCurrent()) return false;
    std::vector<unsigned char> snapshot;
    try {
        snapshot.resize(static_cast<size_t>(width) * height * 4);
    } catch (const std::bad_alloc &) {
        return false;
    }
    GLuint framebuffer = 0, target = 0;
    glGenFramebuffers(1, &framebuffer);
    glGenTextures(1, &target);
    glBindFramebuffer(GL_FRAMEBUFFER, framebuffer);
    glActiveTexture(GL_TEXTURE0);
    glBindTexture(GL_TEXTURE_2D, target);
    glTexImage2D(GL_TEXTURE_2D, 0, GL_RGBA8, width, height, 0, GL_RGBA, GL_UNSIGNED_BYTE, nullptr);
    glFramebufferTexture2D(GL_FRAMEBUFFER, GL_COLOR_ATTACHMENT0, GL_TEXTURE_2D, target, 0);
    bool valid = framebuffer && target && glCheckFramebufferStatus(GL_FRAMEBUFFER) == GL_FRAMEBUFFER_COMPLETE;
    if (valid) {
        const int sceneWidth = width_, sceneHeight = height_;
        width_ = width;
        height_ = height;
        SceneLayer layer {nullptr, 0, nullptr, width, height, 0, 0, alpha, {}, {}, texture};
        std::copy_n(transform, layer.transform.size(), layer.transform.begin());
        glViewport(0, 0, width, height);
        glDisable(GL_SCISSOR_TEST);
        glClearColor(0, 0, 0, 0);
        glClear(GL_COLOR_BUFFER_BIT);
        DrawLayer(layer);
        glReadPixels(0, 0, width, height, GL_RGBA, GL_UNSIGNED_BYTE, snapshot.data());
        valid = glGetError() == GL_NO_ERROR;
        width_ = sceneWidth;
        height_ = sceneHeight;
    }
    glBindFramebuffer(GL_FRAMEBUFFER, 0);
    glDeleteFramebuffers(1, &framebuffer);
    glDeleteTextures(1, &target);
    if (!valid) return false;
    const size_t stride = static_cast<size_t>(width) * 4;
    for (int y = 0; y < height / 2; ++y) {
        auto *row = snapshot.data() + y * stride;
        std::swap_ranges(row, row + stride, snapshot.data() + (height - 1 - y) * stride);
    }
    for (size_t index = 0; index < snapshot.size(); index += 4)
        std::swap(snapshot[index], snapshot[index + 2]);
    pixels.swap(snapshot);
    return true;
}

WaylandGles::Rect WaylandGles::LayerBounds(int width, int height, int64_t x, int64_t y) const
{
    if (x >= width_ || y >= height_ || x + width <= 0 || y + height <= 0) return {};
    return {static_cast<int>(std::max<int64_t>(0, x)), static_cast<int>(std::max<int64_t>(0, y)),
            static_cast<int>(std::min<int64_t>(width_, x + width)), static_cast<int>(std::min<int64_t>(height_, y + height))};
}

bool WaylandGles::Rect::Intersects(const Rect &other) const
{
    return left < other.right && right > other.left && top < other.bottom && bottom > other.top;
}

void WaylandGles::Rect::Include(const Rect &other)
{
    if (Empty()) {
        *this = other;
        return;
    }
    left = std::min(left, other.left);
    top = std::min(top, other.top);
    right = std::max(right, other.right);
    bottom = std::max(bottom, other.bottom);
}

WaylandGles::Rect WaylandGles::SceneDamage() const
{
    const Rect full {0, 0, width_, height_};
    if (!hasPresented_ || layers_.size() != presentedLayers_.size()) return full;
    Rect damage;
    for (size_t i = 0; i < layers_.size(); ++i) {
        const auto &current = layers_[i];
        const auto &previous = presentedLayers_[i];
        // Changes in stacking can expose lower layers anywhere on the desktop.
        if (current.surface != previous.surface) return full;
        const bool stationary = current.x == previous.x && current.y == previous.y &&
            current.width == previous.width && current.height == previous.height && current.alpha == previous.alpha &&
            current.externalTexture == previous.externalTexture && current.transform == previous.transform &&
            current.externalTexture == previous.externalTexture;
        if (stationary && current.revision == previous.revision)
            continue;
        if (stationary && current.damage.baseRevision == previous.revision && !current.damage.bounds.Empty()) {
            const auto &source = current.damage.bounds;
            const auto &bounds = current.bounds;
            const Rect changed {static_cast<int>(std::max<int64_t>(bounds.left, current.x + source.left)),
                                static_cast<int>(std::max<int64_t>(bounds.top, current.y + source.top)),
                                static_cast<int>(std::min<int64_t>(bounds.right, current.x + source.right)),
                                static_cast<int>(std::min<int64_t>(bounds.bottom, current.y + source.bottom))};
            if (!changed.Empty()) damage.Include(changed);
            continue;
        }
        damage.Include(previous.bounds);
        damage.Include(current.bounds);
    }
    return damage;
}

WaylandGles::Rect WaylandGles::RepairDamage(Rect damage, const Rect &full) const
{
    EGLint age = 0;
    if (!queryBufferAge_ || !eglQuerySurface(display_, output_, EGL_BUFFER_AGE_EXT, &age) ||
        age < 1 || static_cast<size_t>(age - 1) > damageCount_) return full;
    // The back buffer may contain an older scene. Restore all changes since its last swap.
    for (int i = 0; i < age - 1; ++i) damage.Include(damageHistory_[i]);
    return damage;
}

void WaylandGles::DrawLayer(const SceneLayer &layer)
{
    const bool external = layer.externalTexture != 0;
    if (external) {
        glUseProgram(externalProgram_);
        glBindTexture(GL_TEXTURE_EXTERNAL_OES, layer.externalTexture);
        glUniformMatrix4fv(externalTransform_, 1, GL_FALSE, layer.transform.data());
    } else {
        glUseProgram(program_);
        UploadLayer(layer);
    }
    glUniform4f(external ? externalRectangle_ : rectangle_, 2.0f * layer.x / width_ - 1.0f,
                1.0f - 2.0f * layer.y / height_, 2.0f * layer.width / width_, -2.0f * layer.height / height_);
    glUniform1i(external ? externalOpaque_ : opaque_, !layer.alpha);
    if (layer.alpha) glEnable(GL_BLEND);
    else glDisable(GL_BLEND);
    glDrawArrays(GL_TRIANGLE_STRIP, 0, 4);
}

void WaylandGles::UploadLayer(const SceneLayer &layer)
{
    const auto width = layer.width, height = layer.height;
    const auto &damage = layer.damage;
    auto &texture = textures_[layer.surface];
    if (!texture.name) {
        glGenTextures(1, &texture.name);
        glBindTexture(GL_TEXTURE_2D, texture.name);
        glTexParameteri(GL_TEXTURE_2D, GL_TEXTURE_MIN_FILTER, GL_NEAREST);
        glTexParameteri(GL_TEXTURE_2D, GL_TEXTURE_MAG_FILTER, GL_NEAREST);
        glTexParameteri(GL_TEXTURE_2D, GL_TEXTURE_WRAP_S, GL_CLAMP_TO_EDGE);
        glTexParameteri(GL_TEXTURE_2D, GL_TEXTURE_WRAP_T, GL_CLAMP_TO_EDGE);
    } else {
        glBindTexture(GL_TEXTURE_2D, texture.name);
    }
    if (texture.revision != layer.revision) {
        Rect upload {0, 0, width, height};
        if (texture.width != width || texture.height != height) {
            glTexImage2D(GL_TEXTURE_2D, 0, GL_RGBA8, width, height, 0, GL_RGBA, GL_UNSIGNED_BYTE, layer.bgra);
            texture.width = width;
            texture.height = height;
        } else {
            if (texture.revision == damage.baseRevision && !damage.bounds.Empty()) upload = damage.bounds;
            const auto offset = (static_cast<size_t>(upload.top) * width + upload.left) * 4;
            glPixelStorei(GL_UNPACK_ROW_LENGTH, width);
            glTexSubImage2D(GL_TEXTURE_2D, 0, upload.left, upload.top, upload.right - upload.left,
                            upload.bottom - upload.top, GL_RGBA, GL_UNSIGNED_BYTE, layer.bgra + offset);
            glPixelStorei(GL_UNPACK_ROW_LENGTH, 0);
        }
        uploadedBytes_ += static_cast<uint64_t>(upload.right - upload.left) * (upload.bottom - upload.top) * 4;
        texture.revision = layer.revision;
    }
    texture.frame = frame_;
}

void WaylandGles::InvalidateOutput()
{
    hasPresented_ = false;
    damageCount_ = 0;
}

bool WaylandGles::Present(bool allowPartialOutput)
{
    const Rect damage = SceneDamage();
    if (damage.Empty()) return true;

    const Rect full {0, 0, outputWidth_, outputHeight_};
    const bool sameSize = width_ == outputWidth_ && height_ == outputHeight_;
    const bool partialDamage = allowPartialOutput && sameSize &&
        (damage.right - damage.left != width_ || damage.bottom - damage.top != height_);
    const Rect repair = partialDamage ? RepairDamage(damage, full) : full;
    const bool partialRepair = repair.right - repair.left != outputWidth_ || repair.bottom - repair.top != outputHeight_;
    glActiveTexture(GL_TEXTURE0);
    glViewport(0, 0, outputWidth_, outputHeight_);
    if (partialRepair) {
        glEnable(GL_SCISSOR_TEST);
        glScissor(repair.left, outputHeight_ - repair.bottom, repair.right - repair.left, repair.bottom - repair.top);
    }
    if (layers_.empty() || layers_.front().surface != &wallpaper_) {
        glClearColor(0, 0, 0, 1);
        glClear(GL_COLOR_BUFFER_BIT);
    }
    for (const auto &layer : layers_) {
        if (!partialRepair || repair.Intersects(layer.bounds)) {
            DrawLayer(layer);
        } else {
            auto texture = textures_.find(layer.surface);
            if (texture != textures_.end()) texture->second.frame = frame_;
        }
    }
    if (partialRepair) glDisable(GL_SCISSOR_TEST);
    for (auto texture = textures_.begin(); texture != textures_.end();) {
        if (texture->second.frame == frame_) {
            ++texture;
        } else {
            glDeleteTextures(1, &texture->second.name);
            texture = textures_.erase(texture);
        }
    }
    if (glGetError() != GL_NO_ERROR) return false;
    // The swap hint is relative to the previous visible frame, not the older back buffer.
    const EGLint rect[] {damage.left, outputHeight_ - damage.bottom,
                         damage.right - damage.left, damage.bottom - damage.top};
    const bool swapped = partialDamage && swapWithDamage_
        ? swapWithDamage_(display_, output_, rect, 1) : eglSwapBuffers(display_, output_);
    if (!swapped) return false;

    hasPresented_ = true;
    repaintedPixels_ = static_cast<uint64_t>(repair.right - repair.left) * (repair.bottom - repair.top);
    std::move_backward(damageHistory_.begin(), damageHistory_.end() - 1, damageHistory_.end());
    damageHistory_.front() = sameSize ? damage : Rect{0, 0, width_, height_};
    damageCount_ = std::min(damageCount_ + 1, damageHistory_.size());
    // Only the current frame borrows the pixel snapshots from the compositor.
    for (auto &layer : layers_) layer.bgra = nullptr;
    presentedLayers_.swap(layers_);
    return true;
}
