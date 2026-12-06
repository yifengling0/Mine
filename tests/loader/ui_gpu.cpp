// SPDX-License-Identifier: MIT -- explicit offscreen GPU/CPU pixel oracle.
#include "../../src/platform/ui_gpu.hpp"
#include <EGL/egl.h>
#include <EGL/eglext.h>
#include <GL/glcorearb.h>
#include <algorithm>
#include <array>
#include <cmath>
#include <cstdio>
#include <limits>
#include <stdexcept>
#include <thread>
#include <vector>
namespace {
constexpr uint32_t width = 64, height = 64;
void check(bool ok, const char *message) {
    if (!ok)
        throw std::runtime_error(message);
}
struct EGL {
    EGLDisplay display = EGL_NO_DISPLAY;
    EGLContext context = EGL_NO_CONTEXT;
    EGLSurface surface = EGL_NO_SURFACE;
    bool open() {
#ifdef MINE_UI_GLES
        constexpr auto api = EGL_OPENGL_ES_API;
        constexpr EGLint renderable = EGL_OPENGL_ES3_BIT;
        const EGLint profile[] = {EGL_CONTEXT_MAJOR_VERSION, 3, EGL_CONTEXT_MINOR_VERSION, 2, EGL_NONE};
#else
        constexpr auto api = EGL_OPENGL_API;
        constexpr EGLint renderable = EGL_OPENGL_BIT;
        const EGLint profile[] = {EGL_CONTEXT_MAJOR_VERSION, 3, EGL_CONTEXT_MINOR_VERSION, 3,
                                  EGL_CONTEXT_OPENGL_PROFILE_MASK, EGL_CONTEXT_OPENGL_CORE_PROFILE_BIT,
                                  EGL_NONE};
#endif
        display = eglGetPlatformDisplay(EGL_PLATFORM_SURFACELESS_MESA, nullptr, nullptr);
        if (display == EGL_NO_DISPLAY || !eglInitialize(display, nullptr, nullptr) ||
            !eglBindAPI(api))
            return false;
        EGLint attributes[] = {EGL_SURFACE_TYPE,
                               EGL_PBUFFER_BIT,
                               EGL_RENDERABLE_TYPE,
                               renderable,
                               EGL_RED_SIZE,
                               8,
                               EGL_GREEN_SIZE,
                               8,
                               EGL_BLUE_SIZE,
                               8,
                               EGL_ALPHA_SIZE,
                               8,
                               EGL_NONE};
        EGLConfig config;
        EGLint count = 0;
        if (!eglChooseConfig(display, attributes, &config, 1, &count) || !count)
            return false;
        EGLint size[] = {EGL_WIDTH, width, EGL_HEIGHT, height, EGL_NONE};
        surface = eglCreatePbufferSurface(display, config, size);
        context = eglCreateContext(display, config, EGL_NO_CONTEXT, profile);
        return surface != EGL_NO_SURFACE && context != EGL_NO_CONTEXT &&
               eglMakeCurrent(display, surface, surface, context);
    }
    ~EGL() {
        if (display != EGL_NO_DISPLAY) {
            eglMakeCurrent(display, EGL_NO_SURFACE, EGL_NO_SURFACE, EGL_NO_CONTEXT);
            if (context != EGL_NO_CONTEXT)
                eglDestroyContext(display, context);
            if (surface != EGL_NO_SURFACE)
                eglDestroySurface(display, surface);
            eglTerminate(display);
        }
    }
};
mine_ui_gpu_state state(uint32_t color, uint32_t op = MINE_UI_COPY) {
    return {1, 0, 0, 1, 0, 0, 0, 0, width, height, color, op, 0};
}
void rect(uint64_t gpu, mine_ui_gpu_state s, double x, double y, double w, double h) {
    struct mine_ui_gpu_rect r{x, y, w, h};
    check(!mine_ui_gpu_rect(gpu, &s, &r), "rect GPU command failed");
}
std::vector<uint32_t> read(uint64_t gpu) {
    std::vector<uint32_t> p(width * height);
    check(!mine_ui_gpu_readback(gpu, p.data(), p.size()), "explicit readback failed");
    return p;
}
bool near(uint32_t actual, uint32_t expected, unsigned tolerance = 1) {
    for (unsigned shift = 0; shift < 32; shift += 8)
        if (std::abs(int((actual >> shift) & 255) - int((expected >> shift) & 255)) >
            int(tolerance))
            return false;
    return true;
}
uint32_t composite(uint32_t d, uint32_t s, double coverage, unsigned op) {
    uint32_t result = 0;
    double inv = 1 - coverage * (op == MINE_UI_SOURCE_OVER ? (s >> 24) / 255. : 1.);
    for (unsigned shift = 0; shift < 32; shift += 8) {
        double source = op == MINE_UI_CLEAR ? 0 : (s >> shift) & 255;
        result |= uint32_t(std::clamp(std::lround(source * coverage + ((d >> shift) & 255) * inv),
                                      0L, 255L))
                  << shift;
    }
    return result;
}
void basic(uint64_t gpu) {
    check(!mine_ui_gpu_begin(gpu, 0xffffffff), "begin failed");
    rect(gpu, state(0x80800000), 8, 8, 12, 12);
    rect(gpu, state(0x80000080, MINE_UI_SOURCE_OVER), 12, 12, 12, 12);
    rect(gpu, state(0, MINE_UI_CLEAR), 14, 14, 2, 2);
    auto clip = state(0xff000000);
    clip.left = 30;
    clip.top = 10;
    clip.right = 32;
    clip.bottom = 12;
    rect(gpu, clip, 0, 0, 64, 64);
    auto transformed = state(0xff00ff00);
    transformed.xx = transformed.yy = 2;
    transformed.tx = 40;
    transformed.ty = 2;
    rect(gpu, transformed, 1, 1, 2, 2);
    auto p = read(gpu);
    check(p[9 * width + 9] == 0x80800000, "Copy lost premult alpha");
    check(near(p[13 * width + 13], 0xc0400080), "SourceOver incorrect");
    check(!p[14 * width + 14], "Clear did not create transparent hole");
    check(p[10 * width + 30] == 0xff000000 && p[10 * width + 29] == 0xffffffff &&
              p[12 * width + 30] == 0xffffffff,
          "scissor extent/origin incorrect");
    check(p[4 * width + 42] == 0xff00ff00 && p[3 * width + 42] == 0xffffffff,
          "2x transform incorrect");
}
void images(uint64_t gpu) {
    uint32_t pixels[] = {0xffff0000, 0xff00ff00, 0x80000080, 0};
    uint64_t image = mine_ui_gpu_image_upload(gpu, 0, 1, 2, 2, 8, pixels);
    check(image, "image upload failed");
    mine_ui_gpu_stats before{}, after{};
    check(!mine_ui_gpu_get_stats(gpu, &before), "stats failed");
    pixels[0] = 0xffffffff;
    check(mine_ui_gpu_image_upload(gpu, image, 1, 2, 2, 8, pixels) == image,
          "same version image failed");
    check(!mine_ui_gpu_get_stats(gpu, &after) && before.upload_bytes == after.upload_bytes,
          "unchanged image reuploaded");
    check(!mine_ui_gpu_begin(gpu, 0xffffffff), "image begin failed");
    auto s = state(0xffffffff);
    struct mine_ui_gpu_rect src{0, 0, 2, 2}, dst{2, 2, 4, 4};
    check(!mine_ui_gpu_image(gpu, &s, image, &src, &dst, 1, 0, 0), "image draw failed");
    dst = {10, 2, 4, 4};
    check(!mine_ui_gpu_image(gpu, &s, image, &src, &dst, 1, 1, 0), "flipped image draw failed");
    dst = {18, 2, 4, 4};
    check(!mine_ui_gpu_image(gpu, &s, image, &src, &dst, .5, 0, 0), "image fraction draw failed");
    auto p = read(gpu);
    check(p[2 * width + 2] == 0xffff0000 && p[2 * width + 5] == 0xff00ff00,
          "top-down image channels/origin incorrect");
    check(p[5 * width + 2] == 0x80000080 && !p[5 * width + 5], "premult image Copy incorrect");
    check(p[2 * width + 10] == 0x80000080, "respectFlipped mapping incorrect");
    check(near(p[2 * width + 18], 0xffff8080),
          "Copy fraction must use geometry coverage, not image alpha");
    check(mine_ui_gpu_image_upload(gpu, image, 2, 2, 2, 8, pixels) == image,
          "mutated image upload failed");
    check(!mine_ui_gpu_get_stats(gpu, &after) && after.upload_bytes == before.upload_bytes + 16,
          "changed image version not uploaded");
    check(!mine_ui_gpu_image_release(gpu, image), "image release failed");
    check(mine_ui_gpu_image(gpu, &s, image, &src, &dst, 1, 0, 0) == -1, "released image accepted");
    const uint32_t patches[] = {0xffff0000, 0xff0000ff, 0xff00ff00};
    image = mine_ui_gpu_image_upload(gpu, 0, 1, 3, 1, 12, patches);
    check(image, "patch image upload failed");
    src = {1, 0, 1, 1};
    dst = {2, 20, 12, 12};
    check(!mine_ui_gpu_image_clamped(gpu, &s, image, &src, &dst, 1, 0, 1, &src),
          "clamped image draw failed");
    src = {1, 0, 0, 1};
    dst = {18, 20, 12, 12};
    check(!mine_ui_gpu_image_clamped(gpu, &s, image, &src, &dst, 1, 0, 1, &src),
          "zero-extent patch draw failed");
    p = read(gpu);
    for (unsigned y = 20; y < 32; y++)
        for (unsigned x = 2; x < 14; x++)
            check(p[y * width + x] == 0xff0000ff, "linear image filter bled across patch boundary");
    for (unsigned y = 20; y < 32; y++)
        for (unsigned x = 18; x < 30; x++)
            check(near(p[y * width + x], 0xff800080),
                  "zero-extent patch did not keep constant boundary UV");
    check(!mine_ui_gpu_image_release(gpu, image), "patch image release failed");
}
void paths(uint64_t gpu) {
    const mine_ui_gpu_point triangle[] = {{4.2, 4.7}, {52.3, 9.1}, {13.6, 53.8}};
    uint32_t end = 3;
    auto opaque = state(0xffffffff);
    check(!mine_ui_gpu_begin(gpu, 0), "coverage begin failed");
    check(!mine_ui_gpu_path(gpu, &opaque, triangle, 3, &end, 1, MINE_UI_NONZERO),
          "coverage path failed");
    auto coverage = read(gpu);
    unsigned partial = 0;
    for (unsigned op : {MINE_UI_COPY, MINE_UI_SOURCE_OVER, MINE_UI_CLEAR}) {
        auto paint = state(0x80800000, op);
        check(!mine_ui_gpu_begin(gpu, 0xff204060), "AA begin failed");
        check(!mine_ui_gpu_path(gpu, &paint, triangle, 3, &end, 1, MINE_UI_NONZERO),
              "AA path failed");
        auto p = read(gpu);
        for (size_t i = 0; i < p.size(); i++) {
            double c = (coverage[i] >> 24) / 255.;
            if (op == MINE_UI_COPY && c > 0 && c < 1)
                partial++;
            if (!near(p[i], composite(0xff204060, 0x80800000, c, op), 2))
                throw std::runtime_error("MSAA path coverage blend oracle mismatch");
        }
    }
    check(partial > 30, "path had no GPU multisample edge coverage");
    const mine_ui_gpu_point hole[] = {{4, 4},   {54, 4},  {54, 54}, {4, 54},
                                      {18, 18}, {40, 18}, {40, 40}, {18, 40}};
    uint32_t ends[] = {4, 8};
    auto s = state(0xff000000);
    check(!mine_ui_gpu_begin(gpu, 0xffffffff), "winding begin failed");
    check(!mine_ui_gpu_path(gpu, &s, hole, 8, ends, 2, MINE_UI_EVEN_ODD), "evenodd path failed");
    auto p = read(gpu);
    check(p[24 * width + 24] == 0xffffffff && p[10 * width + 10] == 0xff000000,
          "evenodd hole wrong");
    check(!mine_ui_gpu_path(gpu, &s, hole, 8, ends, 2, MINE_UI_NONZERO), "nonzero path failed");
    p = read(gpu);
    check(p[24 * width + 24] == 0xff000000, "nonzero same-winding fill wrong");
    uint64_t mask = mine_ui_gpu_clip_path(gpu, &opaque, triangle, 3, &end, 1, MINE_UI_NONZERO);
    check(mask, "GPU path clip failed");
    check(!mine_ui_gpu_begin(gpu, 0xffffffff), "clip begin failed");
    s.mask = mask;
    s.color = 0xffff0000;
    rect(gpu, s, 0, 0, 64, 64);
    p = read(gpu);
    check(p[15 * width + 15] == 0xffff0000 && p[60 * width + 60] == 0xffffffff,
          "GPU path clip draw incorrect");
    s.left = 10;
    s.top = 10;
    s.right = 30;
    s.bottom = 30;
    uint64_t child = mine_ui_gpu_clip_path(gpu, &s, hole, 8, ends, 2, MINE_UI_EVEN_ODD);
    check(child, "nested clip failed");
    check(!mine_ui_gpu_clip_release(gpu, mask), "parent clip release failed");
    s.mask = child;
    check(!mine_ui_gpu_begin(gpu, 0xffffffff), "nested clip begin failed");
    rect(gpu, s, 0, 0, 64, 64);
    p = read(gpu);
    check(p[15 * width + 15] == 0xffff0000 && p[24 * width + 24] == 0xffffffff &&
              p[5 * width + 5] == 0xffffffff,
          "immutable nested clip not independent");
    check(!mine_ui_gpu_clip_release(gpu, child), "child clip release failed");
}
void glyphs(uint64_t gpu) {
    mine_ui_gpu_glyph_key key{42, 123, 20, 20, 65536, 0, 0, 65536, 0, 0};
    uint8_t mask[] = {255, 128, 0, 64};
    uint64_t glyph = mine_ui_gpu_glyph_mask(gpu, &key, 2, 2, 2, mask);
    check(glyph, "glyph coverage upload failed");
    mine_ui_gpu_stats before{}, after{};
    mine_ui_gpu_get_stats(gpu, &before);
    check(mine_ui_gpu_glyph_mask(gpu, &key, 2, 2, 2, mask) == glyph, "glyph cache handle changed");
    mine_ui_gpu_get_stats(gpu, &after);
    check(after.upload_bytes == before.upload_bytes, "glyph coverage uploaded twice");
    key.font_owner++;
    uint64_t other = mine_ui_gpu_glyph_mask(gpu, &key, 2, 2, 2, mask);
    check(other && other != glyph, "different font owner shared wrong glyph mask");
    check(!mine_ui_gpu_begin(gpu, 0xffffffff), "glyph begin failed");
    auto s = state(0x80800000, MINE_UI_COPY);
    mine_ui_gpu_glyph_quad q{glyph, {4, 4, 2, 2}};
    check(!mine_ui_gpu_glyphs(gpu, &s, &q, 1), "glyph quad failed");
    auto p = read(gpu);
    check(near(p[4 * width + 4], 0x80800000) &&
              near(p[4 * width + 5], composite(0xffffffff, 0x80800000, 128 / 255., MINE_UI_COPY)),
          "glyph Copy coverage used source alpha");
    check(p[5 * width + 4] == 0xffffffff, "zero glyph coverage overwrote backdrop");
}
void groups(uint64_t gpu) {
    check(!mine_ui_gpu_begin(gpu, 0xffffffff), "group begin scene failed");
    check(!mine_ui_gpu_group_begin(gpu), "backdrop group begin failed");
    rect(gpu, state(0xffff0000, MINE_UI_SOURCE_OVER), 2, 2, 30, 30);
    rect(gpu, state(0, MINE_UI_CLEAR), 4, 4, 4, 4);
    check(!mine_ui_gpu_group_begin(gpu), "nested backdrop group begin failed");
    rect(gpu, state(0xff0000ff, MINE_UI_SOURCE_OVER), 10, 10, 4, 4);
    check(!mine_ui_gpu_group_end(gpu, .5), "nested group end failed");
    check(!mine_ui_gpu_group_end(gpu, .5), "backdrop group end failed");
    auto p = read(gpu);
    check(near(p[3 * width + 3], 0xffff8080), "group alpha wrong");
    check(near(p[5 * width + 5], 0x80808080), "group Clear must interpolate original backdrop");
    check(near(p[11 * width + 11], 0xffbf80bf, 2), "nested group alpha wrong");
    check(p[40 * width + 40] == 0xffffffff, "group touched outside region");
}
#ifdef MINE_UI_GLES
void mobileGradientAndControls(uint64_t gpu) {
    check(!mine_ui_gpu_begin(gpu, 0), "transparent window begin failed");
    auto ink = state(0xff234567, MINE_UI_SOURCE_OVER);
    rect(gpu, ink, 1, 1, 3, 3);
    check(read(gpu)[width + 1] == ink.color, "control invisible before first gradient");
    const mine_ui_gpu_gradient_stop stops[] = {{0, 1, 0, 0, .5}, {1, 1, 0, 0, .5}};
    const struct mine_ui_gpu_gradient gradient{12, 4, 1, 0, 8, 0, 0};
    const struct mine_ui_gpu_rect box{8, 0, 8, 8};
    check(!mine_ui_gpu_gradient(gpu, &ink, &box, &gradient, stops, 2), "mobile gradient failed");
    rect(gpu, ink, 20, 1, 3, 3);
    auto p = read(gpu);
    check(near(p[width + 12], 0x80800000) && p[width + 20] == ink.color,
          "gradient and control program bindings interfere");
}
#endif
double cap(double x, double destination, double source, double first, double last, double texel,
           bool tile) {
    first = std::clamp(first, 0., source);
    last = std::clamp(last, 0., source - first);
    double a = first, b = last;
    if (a + b > destination) {
        double scale = destination / (a + b);
        a *= scale;
        b *= scale;
    }
    double start, length, mapped;
    if (a > 0 && x < a) {
        start = 0;
        length = first;
        mapped = x * first / a;
    } else if (b > 0 && x >= destination - b) {
        start = source - last;
        length = last;
        mapped = start + (x - destination + b) * last / b;
    } else {
        start = first;
        length = source - first - last;
        mapped =
            start + (tile && length > 0
                         ? std::fmod(x - a, length)
                         : (destination > a + b ? (x - a) * length / (destination - a - b) : 0));
    }
    double margin = std::min(texel * .5, length * .5);
    return std::clamp(mapped, start + margin, start + length - margin);
}
uint32_t bilinear(const std::array<uint32_t, 16> &image, double x, double y) {
    x = std::clamp(x - .5, 0., 3.);
    y = std::clamp(4 - y - .5, 0., 3.);
    size_t left = x, top = y, right = std::min(left + 1, size_t(3)),
           bottom = std::min(top + 1, size_t(3));
    unsigned wx = (x - left) * 256 + .5, wy = (y - top) * 256 + .5;
    uint32_t result = 0;
    for (unsigned shift = 0; shift < 32; shift += 8) {
        unsigned up = ((image[top * 4 + left] >> shift) & 255) * (256 - wx) +
                      ((image[top * 4 + right] >> shift) & 255) * wx;
        unsigned down = ((image[bottom * 4 + left] >> shift) & 255) * (256 - wx) +
                        ((image[bottom * 4 + right] >> shift) & 255) * wx;
        result |= ((up * (256 - wy) + down * wy + 32768) >> 16) << shift;
    }
    return result;
}
void slicedImages(uint64_t gpu) {
    std::array<uint32_t, 16> image;
    for (unsigned i = 0; i < image.size(); i++) {
        unsigned a = 64 + i * 11;
        image[i] = (a << 24) | ((i * 17 % a) << 16) | ((i * 31 % a) << 8) | (i * 47 % a);
    }
    uint64_t handle = mine_ui_gpu_image_upload(gpu, 0, 1, 4, 4, 16, image.data());
    check(handle, "sliced fixture upload failed");
    unsigned cases = 0, maxError = 0;
    for (int scale : {1, 2})
        for (int negative : {0, 1})
            for (int invert : {0, 1})
                for (unsigned operation : {MINE_UI_COPY, MINE_UI_SOURCE_OVER, MINE_UI_CLEAR})
                    for (unsigned geometry = 0; geometry < 3; geometry++)
                        for (unsigned style = 0; style < 8; style++) {
                            auto s = state(0xffffffff, operation);
                            s.xx = scale;
                            s.yy = negative ? -scale : scale;
                            s.ty = negative ? height : 0;
                            struct mine_ui_gpu_rect destination{2, 3, 24, 20};
                            if (geometry == 1)
                                destination = {2.25, 3.25, 24.5, 20.5};
                            if (geometry == 2)
                                destination = {2, 3, 23, 19};
                            mine_ui_gpu_slices slices{4, 4, 0, 0, 0, 0, {0, 0, 4, 4}, 0, 0};
                            if (style == 1)
                                slices.source = {-.25, .25, 3.5, 2.5};
                            if (style >= 2) {
                                slices.sliced = 1;
                                slices.left = slices.bottom = slices.right = slices.top =
                                    style == 4 ? .5 : 1;
                            }
                            if (style == 3 || style == 4 || style == 7)
                                slices.tile = 1;
                            if (style == 5)
                                slices.left = slices.right = slices.bottom = slices.top = 2;
                            if (style == 6) {
                                destination.width = 2;
                                destination.height = 2;
                            }
                            if (style == 7)
                                slices.left = slices.right = slices.bottom = slices.top = 0;
                            check(!mine_ui_gpu_begin(gpu, 0xff204060), "sliced begin failed");
                            check(!mine_ui_gpu_image_sliced(gpu, &s, handle, &destination, 1,
                                                            invert, 1, &slices),
                                  "sliced command failed");
                            auto pixels = read(gpu);
                            double x0 = s.xx * destination.x + s.tx,
                                   x1 = s.xx * (destination.x + destination.width) + s.tx;
                            double y0 = s.yy * destination.y + s.ty,
                                   y1 = s.yy * (destination.y + destination.height) + s.ty;
                            for (unsigned y = 0; y < height; y++)
                                for (unsigned x = 0; x < width; x++) {
                                    uint32_t expected = 0xff204060;
                                    bool covered = x >= std::floor(std::min(x0, x1)) &&
                                                   x < std::ceil(std::max(x0, x1)) &&
                                                   y >= std::floor(std::min(y0, y1)) &&
                                                   y < std::ceil(std::max(y0, y1));
                                    if (covered) {
                                        double u = (x + .5 - s.tx) / s.xx - destination.x;
                                        double v = (y + .5 - s.ty) / s.yy - destination.y;
                                        if (invert)
                                            v = destination.height - v;
                                        double sx = slices.sliced
                                                        ? cap(u, destination.width, 4, slices.left,
                                                              slices.right, 1, slices.tile)
                                                        : slices.source.x + u / destination.width *
                                                                                slices.source.width;
                                        double sy =
                                            slices.sliced
                                                ? cap(v, destination.height, 4, slices.bottom,
                                                      slices.top, 1, slices.tile)
                                                : slices.source.y +
                                                      v / destination.height * slices.source.height;
                                        if (sx >= 0 && sx < 4 && sy >= 0 && sy < 4)
                                            expected = composite(expected, bilinear(image, sx, sy),
                                                                 1, operation);
                                    }
                                    for (unsigned shift = 0; shift < 32; shift += 8)
                                        maxError = std::max(
                                            maxError,
                                            unsigned(std::abs(
                                                int((expected >> shift) & 255) -
                                                int((pixels[y * width + x] >> shift) & 255))));
                                    if (!near(pixels[y * width + x], expected, 1)) {
                                        std::fprintf(stderr,
                                                     "sliced mismatch scale=%d negative=%d "
                                                     "invert=%d op=%u geometry=%u style=%u "
                                                     "pixel=%u,%u expected=%08x actual=%08x\n",
                                                     scale, negative, invert, operation, geometry,
                                                     style, x, y, expected, pixels[y * width + x]);
                                        throw std::runtime_error(
                                            "single-quad sliced CPU pixel oracle differs");
                                    }
                                }
                            cases++;
                        }
    mine_ui_gpu_stats before{}, after{};
    mine_ui_gpu_get_stats(gpu, &before);
    auto s = state(0xffffffff);
    struct mine_ui_gpu_rect huge{0, 0, 942, 1145};
    mine_ui_gpu_slices tiled{4, 4, 1, 1, 1, 1, {0, 0, 4, 4}, 1, 1};
    check(!mine_ui_gpu_image_sliced(gpu, &s, handle, &huge, 1, 0, 1, &tiled),
          "large tiled image failed");
    mine_ui_gpu_get_stats(gpu, &after);
    check(after.draw_calls == before.draw_calls + 1, "large tiled image emitted multiple draws");
    check(!mine_ui_gpu_image_release(gpu, handle), "sliced image release failed");
    std::printf("ui-gpu-sliced: cases=%u max-channel-error=%u fractional/caps/tile/flip/crop=ok "
                "large-tile-draws=1\n",
                cases, maxError);
}
uint32_t gradientPixel(const std::vector<mine_ui_gpu_gradient_stop> &stops, double position) {
    auto end = std::upper_bound(stops.begin(), stops.end(), position,
                                [](double p, const auto &s) { return p < s.location; });
    mine_ui_gpu_gradient_stop color;
    if (end == stops.begin())
        color = *end;
    else if (end == stops.end())
        color = stops.back();
    else {
        const auto &a = *(end - 1), &b = *end;
        double f = (position - a.location) / (b.location - a.location);
        color = {0, a.red + (b.red - a.red) * f, a.green + (b.green - a.green) * f,
                 a.blue + (b.blue - a.blue) * f, a.alpha + (b.alpha - a.alpha) * f};
    }
    auto byte = [](double v) { return unsigned(std::clamp(v, 0., 1.) * 255 + .5); };
    unsigned alpha = byte(color.alpha);
    return (alpha << 24) | (((byte(color.red) * alpha + 127) / 255) << 16) |
           (((byte(color.green) * alpha + 127) / 255) << 8) |
           ((byte(color.blue) * alpha + 127) / 255);
}
uint32_t cpuOver(uint32_t dest, uint32_t source, unsigned coverage) {
    unsigned inv = 255 - ((source >> 24) * coverage + 127) / 255;
    uint32_t out = 0;
    for (unsigned shift = 0; shift < 32; shift += 8)
        out |= std::min(255u, (((source >> shift) & 255) * coverage +
                               ((dest >> shift) & 255) * inv + 127) /
                                  255)
               << shift;
    return out;
}
void gradients(uint64_t gpu) {
    std::vector<std::vector<mine_ui_gpu_gradient_stop>> fixtures{
        {{0, 0, 0, 0, 1}, {1, 1, 1, 1, 1}},
        {{0, 1, 0, .2, .2}, {.2, .2, .9, .1, .7}, {.6, .1, .2, .9, .4}, {1, .9, .7, .3, .8}},
        {{0, 1, 0, 0, .3}, {.5, 1, 0, 0, .3}, {.5, 0, 0, 1, .8}, {1, 0, 1, 0, .6}},
        {{0, 1, 0, 0, .3},
         {.5, 1, 0, 0, .3},
         {std::nextafter(.5, 1.), 0, 0, 1, .8},
         {1, 0, 1, 0, .6}}};
    std::vector<mine_ui_gpu_gradient_stop> many;
    for (unsigned i = 0; i <= 130; i++)
        many.push_back(
            {i / 130., (i % 11) / 10., (i % 7) / 6., (i % 5) / 4., .2 + .8 * (i % 9) / 8.});
    fixtures.push_back(many);
    unsigned cases = 0, maxError = 0;
    struct mine_ui_gpu_rect bounds{4, 4, 21, 15};
    const mine_ui_gpu_point triangle[] = {{4, 4}, {25, 4}, {4, 19}};
    uint32_t end = 3;
    for (unsigned scale : {1u, 2u})
        for (unsigned transform = 0; transform < 4; transform++) {
            auto s = state(0xffffffff, MINE_UI_SOURCE_OVER);
            s.xx = s.yy = scale;
            if (transform == 1) {
                s.yy = -double(scale);
                s.ty = height;
            }
            if (transform == 2) {
                s.xx = scale * .866;
                s.xy = -double(scale) * .5;
                s.yx = scale * .5;
                s.yy = scale * .866;
                s.tx = 18;
                s.ty = 2;
            }
            if (transform == 3) {
                s.xx = scale;
                s.xy = scale * .25;
                s.yx = scale * .125;
                s.yy = scale;
                s.tx = 1;
                s.ty = -1;
            }
            s.left = 5;
            s.top = 3;
            s.right = 61;
            s.bottom = 60;
            uint64_t mask = mine_ui_gpu_clip_path(gpu, &s, triangle, 3, &end, 1, MINE_UI_NONZERO);
            if (!mask)
                std::fprintf(stderr, "gradient clip failed scale=%u transform=%u cases=%u\n", scale,
                             transform, cases);
            check(mask, "gradient clip mask failed");
            auto maskState = state(0xffffffff);
            maskState.mask = mask;
            check(!mine_ui_gpu_begin(gpu, 0), "gradient coverage begin failed");
            rect(gpu, maskState, 0, 0, width, height);
            auto coverage = read(gpu);
            s.mask = mask;
            for (unsigned radial : {0u, 1u})
                for (unsigned direction = 0; direction < 5; direction++)
                    for (const auto &stops : fixtures) {
                        const double angles[] = {0, 45, 90, 135, -30};
                        double radians = angles[direction] * 3.14159265358979323846 / 180;
                        double axisX = std::cos(radians), axisY = std::sin(radians),
                               w = bounds.width / 2, h = bounds.height / 2;
                        if (radial) {
                            axisX = (double(direction) - 2) * .35 * w;
                            axisY = (double(direction % 3) - 1) * .4 * h;
                        }
                        double denominator = radial
                                                 ? std::pow(w + std::abs(axisX), 2) +
                                                       std::pow(h + std::abs(axisY), 2) -
                                                       axisX * axisX - axisY * axisY
                                                 : 2 * (w * std::abs(axisX) + h * std::abs(axisY));
                        struct mine_ui_gpu_gradient parameters{
                            bounds.x + w, bounds.y + h, axisX, axisY, denominator, radial, 0};
                        check(!mine_ui_gpu_begin(gpu, 0xff204060), "gradient begin failed");
                        check(!mine_ui_gpu_gradient(gpu, &s, &bounds, &parameters, stops.data(),
                                                    stops.size()),
                              "gradient GPU command failed");
                        auto actual = read(gpu);
                        double determinant = s.xx * s.yy - s.xy * s.yx;
                        double invXX = s.yy / determinant, invXY = -s.xy / determinant;
                        double invYX = -s.yx / determinant, invYY = s.xx / determinant;
                        double invTX = (s.xy * s.ty - s.yy * s.tx) / determinant;
                        double invTY = (s.yx * s.tx - s.xx * s.ty) / determinant;
                        for (unsigned y = 0; y < height; y++)
                            for (unsigned x = 0; x < width; x++) {
                                // NSAffineTransform invert + mineTransformPoint's operation order.
                                double px = (invXX * (x + .5) + invXY * (y + .5) + invTX) -
                                            parameters.center_x;
                                double py = (invYX * (x + .5) + invYY * (y + .5) + invTY) -
                                            parameters.center_y;
                                double projection = px * axisX + py * axisY;
                                double position =
                                    radial ? (std::sqrt(projection * projection +
                                                        denominator * (px * px + py * py)) -
                                              projection) /
                                                 denominator
                                           : .5 + projection / denominator;
                                unsigned alpha = coverage[y * width + x] >> 24;
                                uint32_t expected =
                                    cpuOver(0xff204060, gradientPixel(stops, position), alpha);
                                for (unsigned shift = 0; shift < 32; shift += 8)
                                    maxError =
                                        std::max(maxError,
                                                 unsigned(std::abs(
                                                     int((expected >> shift) & 255) -
                                                     int((actual[y * width + x] >> shift) & 255))));
                                if (!near(actual[y * width + x], expected, 1)) {
                                    std::fprintf(
                                        stderr,
                                        "gradient mismatch scale=%u transform=%u radial=%u "
                                        "direction=%u stops=%zu pixel=%u,%u expected=%08x "
                                        "actual=%08x coverage=%u position=%.17g\n",
                                        scale, transform, radial, direction, stops.size(), x, y,
                                        expected, actual[y * width + x], alpha, position);
                                    throw std::runtime_error("gradient CPU pixel oracle differs");
                                }
                            }
                        cases++;
                    }
            check(!mine_ui_gpu_clip_release(gpu, mask), "gradient mask release failed");
        }
    std::printf("ui-gpu-gradient: cases=%u fast=%u strict=%u max-channel-error=%u "
                "linear/radial/multistop/duplicate/alpha/clip/1x2x/affine=ok\n",
                cases, cases * 3 / 5, cases * 2 / 5, maxError);
    // AppKit odd-bounds radial regression: the exact half-stop root is a
    // dyadic 115.59375. Iris Xe's sqrt used its preceding double and selected
    // the first duplicate stop. Translate the 2x bottom-up map into this 64px
    // offscreen target, retaining exactly the same logical sample point.
    auto s = state(0xffffffff, MINE_UI_SOURCE_OVER);
    s.xx = 2;
    s.yy = -2;
    s.ty = 92;
    const struct mine_ui_gpu_rect radialBounds{4, 5, 21, 15};
    const struct mine_ui_gpu_gradient radialParameters{14.5, 12.5, 2.625, -3.75, 277.875, 1, 0};
    check(!mine_ui_gpu_begin(gpu, 0xff204060), "radial exact half-stop begin failed");
    const auto &hardStops = fixtures[2];
    check(!mine_ui_gpu_gradient(gpu, &s, &radialBounds, &radialParameters, hardStops.data(),
                                hardStops.size()),
          "radial exact half-stop command failed");
    auto actual = read(gpu);
    const auto expected = cpuOver(0xff204060, gradientPixel(hardStops, .5), 255);
    if (!near(actual[53 * width + 30], expected, 1))
        std::fprintf(
            stderr, "radial exact half-stop expected=%08x actual=%08x root=115.59375 position=.5\n",
            expected, actual[53 * width + 30]);
    check(near(actual[53 * width + 30], expected, 1), "radial exact half-stop differs");
    std::puts("ui-gpu-gradient: AppKit odd-bounds 2x radial exact half-stop=ok");
}
void mixedPrograms(uint64_t gpu) {
    check(!mine_ui_gpu_begin(gpu, 0xff123456), "mixed-program begin failed");
    auto s = state(0xffffffff);
    rect(gpu, s, 40, 0, 2, 2);
    check(!mine_ui_gpu_group_begin(gpu), "mixed-program group begin failed");
    const mine_ui_gpu_gradient_stop strict[] = {
        {0, 1, 0, 0, 1}, {.5, 1, 0, 0, 1}, {.5, 0, 0, 1, 1}, {1, 0, 0, 1, 1}};
    const struct mine_ui_gpu_gradient g{4, 4, 1, 0, 8, 0, 0};
    const struct mine_ui_gpu_rect box{0, 0, 8, 8};
    check(!mine_ui_gpu_gradient(gpu, &s, &box, &g, strict, 4), "mixed strict gradient failed");
    const uint32_t green = 0xff00ff00;
    uint64_t image = mine_ui_gpu_image_upload(gpu, 0, 1, 1, 1, 4, &green);
    const struct mine_ui_gpu_rect src{0, 0, 1, 1}, dst{10, 0, 2, 2};
    check(image && !mine_ui_gpu_image(gpu, &s, image, &src, &dst, 1, 0, 0),
          "base image after strict gradient failed");
    const mine_ui_gpu_gradient_stop fast[] = {{0, 0, 0, 0, 1}, {1, 1, 1, 1, 1}};
    const struct mine_ui_gpu_gradient fastG{20, 4, 1, 0, 8, 0, 0};
    const struct mine_ui_gpu_rect fastBox{16, 0, 8, 8};
    check(!mine_ui_gpu_gradient(gpu, &s, &fastBox, &fastG, fast, 2), "mixed fast gradient failed");
    check(!mine_ui_gpu_group_end(gpu, 1), "base group composite after gradients failed");
    auto p = read(gpu);
    check(p[3 * width + 3] == 0xffff0000 && p[3 * width + 4] == 0xff0000ff && p[10] == green &&
              near(p[4 * width + 20], 0xff8f8f8f) && p[40] == 0xffffffff,
          "program uniform or sampler bindings crossed pipelines");
    check(!mine_ui_gpu_image_release(gpu, image), "mixed image release failed");
    std::puts("ui-gpu-programs: base rect/strict gradient/base image/fast gradient/group=ok");
}
// Exercise actual atlas paging without sharing renderer internals with the test.
void glyphFusion() {
    uint64_t gpu = mine_ui_gpu_create(width, height, 4);
    check(gpu, "fusion renderer create failed");
    try {
        constexpr uint32_t side = 1022;
        std::vector<uint8_t> coverage(side * side);
        uint64_t masks[2];
        for (unsigned page = 0; page < 2; ++page) {
            for (unsigned y = 0; y < side; ++y)
                for (unsigned x = 0; x < side; ++x)
                    coverage[y * side + x] = 32 + (x * 17 + y * 29 + page * 83) % 224;
            mine_ui_gpu_glyph_key key{100 + page, 10 + page, 20, 20, 65536, 0, 0, 65536, 0, 0};
            masks[page] = mine_ui_gpu_glyph_mask(gpu, &key, side, side, side, coverage.data());
            check(masks[page], "fusion atlas page upload failed");
        }
        auto paint = state(0x8d427aca, MINE_UI_SOURCE_OVER);
        auto compare = [&](const std::vector<mine_ui_gpu_glyph_quad> &quads, uint64_t draws) {
            check(!mine_ui_gpu_begin(gpu, 0xff426d31), "fusion reference begin failed");
            for (const auto &quad : quads)
                check(!mine_ui_gpu_glyphs(gpu, &paint, &quad, 1), "single glyph reference failed");
            auto expected = read(gpu);
            check(!mine_ui_gpu_begin(gpu, 0xff426d31), "fusion begin failed");
            mine_ui_gpu_stats before{}, after{};
            check(!mine_ui_gpu_get_stats(gpu, &before) &&
                      !mine_ui_gpu_glyphs(gpu, &paint, quads.data(), quads.size()) &&
                      !mine_ui_gpu_get_stats(gpu, &after), "fused glyph run failed");
            check(read(gpu) == expected, "fused glyph pixels differ from ordered reference");
            check(after.glyphs - before.glyphs == quads.size(), "fused glyph counter changed");
            check(after.draw_calls - before.draw_calls == draws, "glyph texture/chunk draws wrong");
        };
        // A-A-B-B-A must remain three groups; grouping all A glyphs first is wrong.
        std::vector<mine_ui_gpu_glyph_quad> ordered;
        for (unsigned i = 0; i < 5; ++i)
            ordered.push_back({masks[i == 2 || i == 3], {7. + i * 3.5, 9. + i * 2.25, 31.5, 28.25}});
        compare(ordered, 3);
        for (unsigned count : {0, 1024, 1025}) {
            std::vector<mine_ui_gpu_glyph_quad> quads(count);
            for (unsigned i = 0; i < count; ++i)
                quads[i] = {masks[0], {double(i % 24) * 2, double((i / 24) % 24) * 2, 2.5, 2.5}};
            compare(quads, (count + 1023) / 1024);
        }
        mine_ui_gpu_glyph_quad bad[] = {{masks[0], {1, 2, 3, 4}}, {~uint64_t(0), {1, 2, 3, 4}}};
        auto pixels = read(gpu);
        mine_ui_gpu_stats before{}, after{};
        check(!mine_ui_gpu_get_stats(gpu, &before) && mine_ui_gpu_glyphs(gpu, &paint, bad, 2) == -1 &&
                  !mine_ui_gpu_get_stats(gpu, &after), "invalid glyph run accepted");
        check(before.draw_calls == after.draw_calls && before.glyphs == after.glyphs &&
                  read(gpu) == pixels, "invalid final glyph caused partial submission");
        check(!mine_ui_gpu_destroy(gpu), "fusion renderer destroy failed");
        gpu = 0;
        std::puts("ui-gpu-glyph-fusion: atlas A-B-A alpha/order exact;0/1024/1025 chunks;invalid zero submission");
    } catch (...) {
        if (gpu) mine_ui_gpu_destroy(gpu);
        throw;
    }
}
// The 257 non-overlapping rectangles cross one 256-range submission boundary.
// Integer edges have full coverage at every pixel; no stencil-wrap arithmetic
// or renderer-generated reference image is needed for the expected bitmap.
void pathUploadChunks(uint64_t gpu) {
    constexpr uint32_t background = 0xff27415a, ink = 0xff5a3070;
    std::vector<mine_ui_gpu_point> points{{61, 61}, {61, 62}, {62, 62}};
    std::vector<uint32_t> ends{0, 1, 3}; // zero-, one- and two-point contours
    std::vector<uint32_t> expected(width * height, background);
    for (uint32_t i = 0; i < 257; ++i) {
        uint32_t x = (i % 32) * 2, y = (i / 32) * 2;
        mine_ui_gpu_point rectangle[] = {{double(x), double(y)},
                                         {double(x + 2), double(y)},
                                         {double(x + 2), double(y + 2)},
                                         {double(x), double(y + 2)}};
        if (i % 2) std::reverse(std::begin(rectangle), std::end(rectangle));
        points.insert(points.end(), std::begin(rectangle), std::end(rectangle));
        ends.push_back(uint32_t(points.size()));
        for (uint32_t row = y; row < y + 2; ++row)
            for (uint32_t column = x; column < x + 2; ++column)
                expected[row * width + column] = ink;
    }
    auto paint = state(ink);
    auto counters = [](const mine_ui_gpu_stats &s) {
        return std::array<uint64_t, 9>{s.rects, s.images, s.paths, s.glyphs, s.groups,
                                       s.draw_calls, s.upload_bytes, s.readbacks, s.resolves};
    };
    for (uint32_t rule : {MINE_UI_NONZERO, MINE_UI_EVEN_ODD}) {
        check(!mine_ui_gpu_begin(gpu, background), "path chunk begin failed");
        mine_ui_gpu_stats before{}, after{};
        check(!mine_ui_gpu_get_stats(gpu, &before) &&
                  !mine_ui_gpu_path(gpu, &paint, points.data(), uint32_t(points.size()),
                                    ends.data(), uint32_t(ends.size()), rule) &&
                  !mine_ui_gpu_get_stats(gpu, &after), "257-contour path failed");
        check(after.draw_calls - before.draw_calls == 258 && after.paths - before.paths == 1,
              "path chunk logical fan/cover statistics changed");
        check(read(gpu) == expected, "path chunk pixels differ from independent rectangle oracle");
        auto invalid = points;
        invalid.back().x = std::numeric_limits<double>::quiet_NaN();
        check(!mine_ui_gpu_get_stats(gpu, &before) &&
                  mine_ui_gpu_path(gpu, &paint, invalid.data(), uint32_t(invalid.size()),
                                   ends.data(), uint32_t(ends.size()), rule) == -1 &&
                  !mine_ui_gpu_get_stats(gpu, &after), "invalid final path point accepted");
        check(counters(before) == counters(after), "invalid final path point changed statistics");
        check(read(gpu) == expected, "invalid final path point partially submitted");
    }
    std::puts("ui-gpu-path-chunks:257 independent fans;degenerate0/1/2;both rules exact;invalid zero submission");
}
} // namespace
int main() {
    EGL egl;
    if (!egl.open()) {
        std::puts("ui-gpu: no offscreen EGL context for the selected renderer");
        return 77;
    }
    auto string = reinterpret_cast<PFNGLGETSTRINGPROC>(eglGetProcAddress("glGetString"));
    std::printf("ui-gpu renderer: %s\n", string(GL_RENDERER));
    uint64_t gpu = mine_ui_gpu_create(width, height, 4);
    try {
#ifdef MINE_UI_GLES
        check(gpu, "GLES renderer creation failed");
        mobileGradientAndControls(gpu);
        groups(gpu);
        check(!mine_ui_gpu_destroy(gpu), "GLES renderer destruction failed");
        std::puts("ui-gpu GLES: controls, translucent gradient and nested group pixels passed");
        return 0;
#endif
        check(gpu, "GPU renderer create failed");
        mine_ui_gpu_stats stats{};
        {
            mine::UIReplayScope outer(gpu);
            check(outer.active(), "trusted scope rejected current renderer");
            {
                mine::UIReplayScope inner(gpu);
                check(inner.active() && !mine_ui_gpu_get_stats(gpu,&stats),
                      "nested trusted scope rejected current renderer");
            }
            mine::UIReplayScope absent(UINT64_MAX);
            check(!absent.active() && !mine_ui_gpu_get_stats(gpu,&stats),
                  "invalid nested scope damaged active renderer");
            bool foreignActive=true;int foreignResult=0;
            std::thread foreign([&] {
                mine::UIReplayScope wrong(gpu);foreignActive=wrong.active();
                foreignResult=mine_ui_gpu_get_stats(gpu,&stats);
            });foreign.join();
            check(!foreignActive && foreignResult==-1,"trusted scope crossed owner thread");
        }
        try {mine::UIReplayScope scope(gpu);check(scope.active(),"exception scope failed");throw 73;}
        catch(int) {}
        check(eglMakeCurrent(egl.display,EGL_NO_SURFACE,EGL_NO_SURFACE,EGL_NO_CONTEXT),
              "scope test could not release context");
        {
            mine::UIReplayScope wrong(gpu);
            check(!wrong.active() && mine_ui_gpu_get_stats(gpu,&stats)==-1 &&
                  mine_ui_gpu_destroy(gpu)==-1,"trusted scope leaked or bypassed strict destroy");
        }
        check(eglMakeCurrent(egl.display,egl.surface,egl.surface,egl.context),
              "scope test could not restore context");
        mine_ui_gpu_get_stats(gpu, &stats);
        check(!stats.readbacks, "renderer creation read back pixels");
        glyphFusion();
        basic(gpu);
        images(gpu);
        paths(gpu);
        pathUploadChunks(gpu);
        glyphs(gpu);
        groups(gpu);
        slicedImages(gpu);
        gradients(gpu);
        mixedPrograms(gpu);
        check(!mine_ui_gpu_group_begin(gpu) && !mine_ui_gpu_begin(gpu, 0xffffffff),
              "abandoned group did not recover on next frame");
        uint32_t texture = 0, w = 0, h = 0;
        check(!mine_ui_gpu_texture(gpu, &texture, &w, &h) && texture && w == width && h == height,
              "resolved texture unavailable");
        check(!mine_ui_gpu_present(gpu, 0, width, height), "GPU framebuffer present failed");
        int wrongThread = 0;
        std::thread other([&] { wrongThread = mine_ui_gpu_begin(gpu, 0); });
        other.join();
        check(wrongThread == -1, "renderer crossed context/thread ownership");
        check(!mine_ui_gpu_resize(gpu, 32, 20) && !mine_ui_gpu_begin(gpu, 0xff008000),
              "GPU target resize failed");
        std::vector<uint32_t> small(32 * 20);
        check(!mine_ui_gpu_readback(gpu, small.data(), small.size()), "resized readback failed");
        check(std::all_of(small.begin(), small.end(), [](uint32_t p) { return p == 0xff008000; }),
              "resized framebuffer pixels wrong");
        check(!mine_ui_gpu_get_stats(gpu, &stats), "final stats failed");
        check(stats.rects >= 10 && stats.paths >= 7 && stats.images >= 5 && stats.glyphs == 1 &&
                  stats.groups == 3,
              "GPU primitive counters missing");
        check(!mine_ui_gpu_destroy(gpu) && mine_ui_gpu_begin(gpu, 0) == -1,
              "GPU resource destroy failed");
        gpu = 0;
        std::printf(
            "ui-gpu: rect=%llu image=%llu path=%llu glyph=%llu group=%llu draws=%llu uploads=%llu "
            "explicit-test-readbacks=%llu coverage/copy/clear/clip/resize=ok\n",
            (unsigned long long)stats.rects, (unsigned long long)stats.images,
            (unsigned long long)stats.paths, (unsigned long long)stats.glyphs,
            (unsigned long long)stats.groups, (unsigned long long)stats.draw_calls,
            (unsigned long long)stats.upload_bytes, (unsigned long long)stats.readbacks);
    } catch (const std::exception &error) {
        if (gpu)
            mine_ui_gpu_destroy(gpu);
        std::fprintf(stderr, "ui-gpu failed: %s\n", error.what());
        return 1;
    }
    return 0;
}
