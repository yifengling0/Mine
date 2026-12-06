#include "wayland_probe.h"

#include <cstdio>
#include <unistd.h>
#ifdef HSM_WAYLAND_PROBE
#include "desktop_wallpaper.h"
#include "native_drawable.h"
#include "wayland_gles.h"
#ifdef MINE_HAVE_OHOS_CLIPBOARD
#include "wayland_clipboard.h"
#endif
#include <GLES2/gl2ext.h>
#include <cerrno>
#include <algorithm>
#include <cmath>
#include <cstdint>
#include <cstring>
#include <fcntl.h>
#include <native_buffer/native_buffer.h>
#include <native_image/native_image.h>
#include <native_window/external_window.h>
#include <poll.h>
#include <sys/file.h>
#include <sys/mman.h>
#include <sys/socket.h>
#include <sys/stat.h>
#include <time.h>
#include <string>
#include <wayland-server.h>
#include <window_manager/oh_display_manager.h>
#include <xdg-shell-server-protocol.h>
#include <vector>
#if defined(__aarch64__)
#include <arm_neon.h>
#endif

namespace {
bool ContainsColorBars(const unsigned char *bgra, int width, int height)
{
    constexpr int minimumRun = 12;
    for (int y = 0; y < height; y += 4) {
        const auto *row = bgra + static_cast<size_t>(y) * width * 4;
        int runs = 0, length = 0;
        for (int x = 0; x < width && runs < 3; ++x) {
            const auto *pixel = row + x * 4;
            const int channel = 2 - runs;
            if (pixel[channel] >= 110 && pixel[(channel + 1) % 3] <= 60 && pixel[(channel + 2) % 3] <= 60) {
                ++length;
            } else if (length >= minimumRun) {
                ++runs;
                length = 0;
                --x;
            } else {
                if (runs) x -= length;
                runs = length = 0;
            }
        }
        if (runs == 3 || (runs == 2 && length >= minimumRun)) return true;
    }
    return false;
}

struct FrameHeader {
    uint64_t sequence;
    int32_t width;
    int32_t height;
    uint64_t readyNs;
    uint64_t publishUs;
};

constexpr int MAX_FRAME_SIZE = WaylandFrameLimit;
constexpr int OUTPUT_WIDTH = 1440;
constexpr int OUTPUT_HEIGHT = 900;

void BlendPremultipliedRow(unsigned char *out, const unsigned char *in, size_t pixels)
{
#if defined(__aarch64__)
    const auto opaque = vdup_n_u8(255);
    const auto round = vdupq_n_u16(128);
    for (; pixels >= 8; pixels -= 8, in += 32, out += 32) {
        const auto source = vld4_u8(in);
        auto target = vld4_u8(out);
        const auto inverse = vmvn_u8(source.val[3]);
        for (int channel = 0; channel < 3; ++channel) {
            const auto product = vaddq_u16(vmull_u8(target.val[channel], inverse), round);
            // Exact rounded division by 255 for the product of two bytes.
            const auto scaled = vshrn_n_u16(vaddq_u16(product, vshrq_n_u16(product, 8)), 8);
            target.val[channel] = vqadd_u8(source.val[channel], scaled);
        }
        target.val[3] = opaque;
        vst4_u8(out, target);
    }
#endif
    for (; pixels; --pixels, in += 4, out += 4) {
        const unsigned int inverse = 255 - in[3];
        for (int channel = 0; channel < 3; ++channel) {
            const auto value = in[channel] + (out[channel] * inverse + 127) / 255;
            out[channel] = static_cast<unsigned char>(std::min(255u, value));
        }
        out[3] = 255;
    }
}

uint64_t MonotonicNs() {
    timespec now {};
    clock_gettime(CLOCK_MONOTONIC, &now);
    return now.tv_sec * 1000000000ULL + now.tv_nsec;
}

const char *PresentFrame(OHNativeWindow *window, const unsigned char *pixels, int width, int height, int stride,
                         WaylandFrameTiming *timing) {
    OH_NativeWindow_NativeWindowSetScalingModeV2(window, OH_SCALING_MODE_SCALE_FIT_V2);
    if (OH_NativeWindow_NativeWindowHandleOpt(window, SET_BUFFER_GEOMETRY, width, height) ||
        OH_NativeWindow_NativeWindowHandleOpt(window, SET_FORMAT, NATIVEBUFFER_PIXEL_FMT_RGBA_8888) ||
        OH_NativeWindow_NativeWindowHandleOpt(window, SET_USAGE,
            static_cast<uint64_t>(NATIVEBUFFER_USAGE_CPU_WRITE | NATIVEBUFFER_USAGE_MEM_DMA))) return "buffer format or usage";
    OHNativeWindowBuffer *output = nullptr;
    int fence = -1;
    if (OH_NativeWindow_NativeWindowRequestBuffer(window, &output, &fence)) return "request buffer";
    const auto abort = [&](const char *step) {
        OH_NativeWindow_NativeWindowAbortBuffer(window, output);
        return step;
    };
    if (fence >= 0) {
        const auto fenceStart = timing ? MonotonicNs() : 0;
        pollfd wait {fence, POLLIN, 0};
        const int available = poll(&wait, 1, 500);
        close(fence);
        if (available != 1 || !(wait.revents & POLLIN)) return abort("acquire fence");
        if (timing) timing->fenceUs = (MonotonicNs() - fenceStart) / 1000;
    }
    OH_NativeBuffer *buffer = nullptr;
    void *destination = nullptr;
    if (OH_NativeBuffer_FromNativeWindowBuffer(output, &buffer) ||
        OH_NativeBuffer_Map(buffer, &destination)) return abort("map buffer");
    OH_NativeBuffer_Config config {};
    OH_NativeBuffer_GetConfig(buffer, &config);
    const bool valid = destination && config.width >= width && config.height >= height && config.stride >= width * 4;
    if (valid) {
        for (int y = 0; y < height; ++y) {
            const auto *source = pixels + static_cast<size_t>(y) * stride;
            auto *target = static_cast<unsigned char *>(destination) + static_cast<size_t>(y) * config.stride;
            int x = 0;
#if defined(__aarch64__)
            for (; x + 16 <= width; x += 16) {
                auto rgba = vld4q_u8(source + 4 * x);
                std::swap(rgba.val[0], rgba.val[2]);
                rgba.val[3] = vdupq_n_u8(255);
                vst4q_u8(target + 4 * x, rgba);
            }
#endif
            for (; x < width; ++x) {
                target[4 * x] = source[4 * x + 2];
                target[4 * x + 1] = source[4 * x + 1];
                target[4 * x + 2] = source[4 * x];
                target[4 * x + 3] = 255;
            }
        }
    }
    if (OH_NativeBuffer_Unmap(buffer) || !valid) return abort("buffer geometry");
    Region region {};
    if (OH_NativeWindow_NativeWindowFlushBuffer(window, output, -1, region)) return abort("flush buffer");
    return nullptr;
}
}

struct WaylandProbe::State {
    struct DrawableImage {
        std::string appId;
        uint32_t surface = 0;
        uint64_t generation = 0;
        int width = 0, height = 0;
        uint64_t revision = 0;
        int64_t timestamp = 0;
        EGLContext context = eglGetCurrentContext();
        OH_NativeImage *image = nullptr;
        GLuint texture = 0;
        float transform[16] {};
        bool pending = false;
        bool active = false;

        ~DrawableImage() {
            if (generation) mine::ohos::RevokeDrawable(appId, surface, generation);
            if (image) OH_NativeImage_Destroy(&image);
            if (texture && eglGetCurrentContext() == context) glDeleteTextures(1, &texture);
        }

        bool Open(uint64_t id) {
            glGenTextures(1, &texture);
            if (!texture) return false;
            image = OH_NativeImage_Create(texture, GL_TEXTURE_EXTERNAL_OES);
            auto *window = image ? OH_NativeImage_AcquireNativeWindow(image) : nullptr;
            constexpr uint64_t usage = NATIVEBUFFER_USAGE_HW_RENDER | NATIVEBUFFER_USAGE_HW_TEXTURE;
            if (!window || OH_ConsumerSurface_SetDefaultUsage(image, usage) ||
                !mine::ohos::OfferDrawable(appId, surface, id, width, height, window))
                return false;
            generation = id;
            return true;
        }

        bool Update() {
            if (!pending || eglGetCurrentContext() != context) return false;
            pending = false;
            if (OH_NativeImage_UpdateSurfaceImage(image) ||
                OH_NativeImage_GetTransformMatrix(image, transform)) return false;
            const auto current = OH_NativeImage_GetTimestamp(image);
            if (current == timestamp && active) return false;
            timestamp = current;
            active = true;
            return true;
        }
    };

    struct Pixels {
        int width = 0;
        int height = 0;
        bool alpha = false;
        std::vector<unsigned char> bytes;
        uint64_t revision = 0;
        WaylandGles::ContentDamage damage {};
    };

    struct FrameMapping {
        void *data = MAP_FAILED;
        size_t size = 0;

        ~FrameMapping() {
            if (data != MAP_FAILED) munmap(data, size);
        }

        // Caller holds the writer lock. Readers open and map the current
        // size under the same lock, including after a window resize.
        bool Resize(int fd, size_t length) {
            if (data != MAP_FAILED && length == size) return true;
            if (data != MAP_FAILED) {
                *static_cast<FrameHeader *>(data) = {};
                munmap(data, size);
                data = MAP_FAILED;
            }
            if (ftruncate(fd, static_cast<off_t>(length))) return false;
            data = mmap(nullptr, length, PROT_READ | PROT_WRITE, MAP_SHARED, fd, 0);
            if (data == MAP_FAILED) return false;
            size = length;
            return true;
        }
    };

    FrameMapping frameMapping;

    struct InputRectangle {
        int32_t x, y, width, height;
        bool include;
    };
    struct InputRegion {
        std::vector<InputRectangle> rectangles;
        bool unrestricted = true;

        bool Contains(double x, double y) const {
            for (auto it = rectangles.rbegin(); it != rectangles.rend(); ++it) {
                if (x >= it->x && y >= it->y && x - it->x < it->width && y - it->y < it->height)
                    return it->include;
            }
            return unrestricted;
        }
    };

    struct Surface {
        State *owner;
        wl_resource *resource;
        wl_resource *shell = nullptr;
        wl_resource *toplevel = nullptr;
        wl_resource *popup = nullptr;
        int popupX = 0, popupY = 0, popupWidth = 0, popupHeight = 0;
        bool popupGrabbed = false;
        wl_resource *buffer = nullptr;
        wl_listener bufferDestroyed {};
        wl_list callbacks;
        uint32_t configure = 0;
        bool acknowledged = false;
        bool attachmentPending = false;
        bool surfaceDamaged = false;
        WaylandGles::Rect bufferDamage;
        Pixels pixels;
        Pixels cachedPixels;
        bool cachedAttachment = false;
        bool synchronized = true;
        bool hasCachedCommit = false;
        Surface *parent = nullptr;
        wl_resource *subsurface = nullptr;
        bool hasSubsurfaceRole = false;
        bool hasShellRole = false;
        bool maximized = false;
        bool minimized = false;
        bool fullscreen = false;
        uint64_t token;
        std::string appId;
        std::unique_ptr<DrawableImage> drawable;
        EGLContext drawableAttemptContext = EGL_NO_CONTEXT;
        int drawableAttemptWidth = 0, drawableAttemptHeight = 0;
        Surface *toplevelParent = nullptr;
        wl_listener toplevelParentDestroyed {};
        InputRegion input;
        InputRegion pendingInput;
        bool inputChanged = false;
        int restoreWidth = 0, restoreHeight = 0;
        int fullscreenRestoreWidth = 0, fullscreenRestoreHeight = 0;
        int minWidth = 0, minHeight = 0, maxWidth = 0, maxHeight = 0;
        int32_t x = 0, y = 0;
        int32_t pendingX = 0, pendingY = 0;
        int desktopX = 0, desktopY = 0;
        bool placedOnDesktop = false;
        std::vector<Surface *> stacking;
        std::vector<Surface *> pendingStacking;

        Surface(State *state, wl_resource *surface)
            : owner(state), resource(surface), token(++state->nextWindowToken), stacking{this}, pendingStacking{this} {
            wl_list_init(&callbacks);
            wl_list_init(&bufferDestroyed.link);
            wl_list_init(&toplevelParentDestroyed.link);
            toplevelParentDestroyed.notify = [](wl_listener *listener, void *) {
                Surface *surface = wl_container_of(listener, surface, toplevelParentDestroyed);
                if (surface->popup) {
                    xdg_popup_send_popup_done(surface->popup);
                    surface->owner->Unmap(surface);
                }
                surface->SetToplevelParent(nullptr);
            };
            bufferDestroyed.notify = [](wl_listener *listener, void *) {
                Surface *surface = wl_container_of(listener, surface, bufferDestroyed);
                surface->SetBuffer(nullptr);
            };
        }

        ~Surface() {
            Detach();
            for (auto *child : pendingStacking) {
                if (child != this) child->parent = nullptr;
            }
            owner->Unmap(this);
            SetToplevelParent(nullptr);
            if (owner->pointerFocus == this) owner->pointerFocus = nullptr;
            if (owner->keyboardFocus == this) owner->keyboardFocus = nullptr;
            SetBuffer(nullptr);
            if (toplevel) wl_resource_set_user_data(toplevel, nullptr);
            if (popup) wl_resource_set_user_data(popup, nullptr);
            if (shell) wl_resource_set_user_data(shell, nullptr);
            if (subsurface) wl_resource_set_user_data(subsurface, nullptr);
            wl_resource *callback, *next;
            wl_resource_for_each_safe(callback, next, &callbacks) wl_resource_destroy(callback);
        }

        void SetToplevelParent(Surface *newParent) {
            wl_list_remove(&toplevelParentDestroyed.link);
            wl_list_init(&toplevelParentDestroyed.link);
            toplevelParent = newParent;
            if (newParent) {
                wl_resource_add_destroy_listener(newParent->toplevel ? newParent->toplevel : newParent->popup,
                                                 &toplevelParentDestroyed);
            }
        }

        void Detach() {
            if (!parent) return;
            owner->Damage(this);
            auto &applied = parent->stacking;
            auto &pending = parent->pendingStacking;
            applied.erase(std::remove(applied.begin(), applied.end(), this), applied.end());
            pending.erase(std::remove(pending.begin(), pending.end(), this), pending.end());
            parent = nullptr;
            pixels = {};
            cachedPixels = {};
            cachedAttachment = false;
            hasCachedCommit = false;
        }

        bool IsSynchronized() const {
            for (auto *surface = this; surface->parent; surface = surface->parent) {
                if (surface->synchronized) return true;
            }
            return false;
        }

        void ApplyCommit(bool inheritedSync) {
            if (inputChanged) {
                input = std::move(pendingInput);
                inputChanged = false;
            }
            if (cachedAttachment) {
                pixels = std::move(cachedPixels);
                owner->Damage(this);
                cachedPixels = {};
                cachedAttachment = false;
            }
            if (stacking != pendingStacking) {
                stacking = pendingStacking;
                owner->Damage(this);
            }
            for (auto *child : stacking) {
                if (child == this) continue;
                if (child->x != child->pendingX || child->y != child->pendingY) {
                    child->x = child->pendingX;
                    child->y = child->pendingY;
                    owner->Damage(this);
                }
                if (inheritedSync || child->synchronized) {
                    child->hasCachedCommit = false;
                    child->ApplyCommit(true);
                }
            }
            timespec now {};
            clock_gettime(CLOCK_MONOTONIC, &now);
            const auto stamped = static_cast<uint32_t>(now.tv_sec * 1000ULL + now.tv_nsec / 1000000);
            wl_resource *callback, *next;
            wl_resource_for_each_safe(callback, next, &callbacks) {
                wl_callback_send_done(callback, stamped);
                wl_resource_destroy(callback);
            }
        }

        void SetBuffer(wl_resource *resource) {
            wl_list_remove(&bufferDestroyed.link);
            wl_list_init(&bufferDestroyed.link);
            buffer = resource;
            if (buffer) wl_resource_add_destroy_listener(buffer, &bufferDestroyed);
        }

        void Configure(int width, int height) {
            if (!toplevel || !shell) return;
            wl_array states;
            wl_array_init(&states);
            const auto appendState = [&](uint32_t value) {
                auto *state = static_cast<uint32_t *>(wl_array_add(&states, sizeof(uint32_t)));
                if (state) *state = value;
            };
            if (fullscreen) appendState(XDG_TOPLEVEL_STATE_FULLSCREEN);
            else if (maximized) appendState(XDG_TOPLEVEL_STATE_MAXIMIZED);
            if (owner->visible == this) appendState(XDG_TOPLEVEL_STATE_ACTIVATED);
            xdg_toplevel_send_configure(toplevel, width, height, &states);
            wl_array_release(&states);
            configure = wl_display_next_serial(owner->display);
            xdg_surface_send_configure(shell, configure);
        }

        void ConfigureForViewport(int width, int height) {
            if (fullscreen) {
                Configure(width > 0 ? width : OUTPUT_WIDTH, height > 0 ? height : OUTPUT_HEIGHT);
                return;
            }
            if (maximized && owner->desktop && height > 0 && owner->Presents(this))
                height = std::max(1, height - owner->desktopDockInset);
            const auto clampSize = [](int size, int lower, int upper) {
                const int maximum = upper ? upper : MAX_FRAME_SIZE;
                return size ? std::clamp(size, std::min(lower, maximum), maximum) : 0;
            };
            Configure(clampSize(width, minWidth, maxWidth), clampSize(height, minHeight, maxHeight));
        }

        void SetMaximized(bool desired) {
            if (!toplevel || !shell || desired == maximized) return;
            if (desired) {
                restoreWidth = pixels.width;
                restoreHeight = pixels.height;
            }
            maximized = desired;
            if (configure) {
                const int width = desired ? (owner->viewportWidth ? owner->viewportWidth : OUTPUT_WIDTH) : restoreWidth;
                const int height = desired ? (owner->viewportHeight ? owner->viewportHeight : OUTPUT_HEIGHT) : restoreHeight;
                dprintf(owner->report, "HSM render: window configure %dx%d maximized=%d\n", width, height, maximized);
                ConfigureForViewport(width, height);
            }
        }

        void SetFullscreen(bool desired) {
            if (!toplevel || !shell || desired == fullscreen) return;
            if (desired) {
                fullscreenRestoreWidth = pixels.width;
                fullscreenRestoreHeight = pixels.height;
            }
            fullscreen = desired;
            if (configure) {
                if (fullscreen || maximized) owner->ConfigureWindow(this);
                else Configure(fullscreenRestoreWidth, std::min(fullscreenRestoreHeight, owner->DesktopWorkHeight()));
            }
            owner->Damage(this);
        }

        void DamageBuffer(int32_t x, int32_t y, int32_t width, int32_t height) {
            if (width <= 0 || height <= 0) return;
            const auto clamp = [](int64_t value) {
                return static_cast<int>(std::clamp<int64_t>(value, 0, MAX_FRAME_SIZE));
            };
            const WaylandGles::Rect rect {clamp(x), clamp(y), clamp(int64_t(x) + width),
                                        clamp(int64_t(y) + height)};
            if (!rect.Empty()) bufferDamage.Include(rect);
        }

        void Commit() {
            if (shell && toplevel && !configure) {
                dprintf(owner->report, "Wayland: first configure surface=%u\n", wl_resource_get_id(resource));
                owner->ConfigureWindow(this);
            }
            if (shell && popup && !configure && toplevelParent) {
                xdg_popup_send_configure(popup, popupX, popupY, popupWidth, popupHeight);
                configure = wl_display_next_serial(owner->display);
                xdg_surface_send_configure(shell, configure);
            }
            if (buffer) {
                const auto damage = surfaceDamaged ? WaylandGles::Rect {} : bufferDamage;
                if ((toplevel || (popup && toplevelParent)) && acknowledged) owner->Frame(this, buffer, damage);
                // WaylandSubWindow can swap its first EGL buffer before it
                // attaches the subsurface role to the existing wl_surface.
                if (!shell && owner->ReadPixels(buffer, cachedPixels, damage)) {
                    cachedAttachment = true;
                    if (owner->traceChildPixels) {
                        const auto center = (size_t(cachedPixels.height / 2) * cachedPixels.width +
                            cachedPixels.width / 2) * 4;
                        uint32_t pixel = 0;
                        std::memcpy(&pixel, cachedPixels.bytes.data() + center, sizeof(pixel));
                        dprintf(owner->report, "Wayland child pixel: %dx%d rgb=%06x\n",
                                cachedPixels.width, cachedPixels.height, pixel & 0xffffff);
                    }
                }
                if (cachedAttachment && !haveLoggedPixels) {
                    haveLoggedPixels = true;
                    dprintf(owner->report, "HSM render: Wayland child buffer %dx%d alpha=%d\n",
                            cachedPixels.width, cachedPixels.height, cachedPixels.alpha);
                }
                wl_buffer_send_release(buffer);
                SetBuffer(nullptr);
            } else if (attachmentPending && (toplevel || popup)) {
                owner->Unmap(this);
                configure = 0;
                acknowledged = false;
            } else if (attachmentPending && !shell) {
                cachedPixels = {};
                cachedAttachment = true;
            } else if (surfaceDamaged && drawable) {
                drawable->pending = true;
                owner->framePending = true;
            }
            attachmentPending = false;
            surfaceDamaged = false;
            bufferDamage = {};
            hasCachedCommit = IsSynchronized();
            if (!hasCachedCommit) ApplyCommit(false);
        }
        bool haveLoggedPixels = false;
    };

    wl_display *display = nullptr;
    int report;
    int frameFd;
    int frameReady;
    int inputFd;
    const bool desktop;
    const bool privateSession;
    const uint64_t surfaceId;
    bool forceCpu;
    const bool traceChildPixels;
    const bool observeColorBars;
    bool colorBars = false;
    OHNativeWindow *nativeWindow = nullptr;
    std::unique_ptr<WaylandGles> gles;
    std::vector<unsigned char> softwareFrame;
    std::vector<uint32_t> wallpaper;
    int wallpaperWidth = 0;
    int wallpaperHeight = 0;
    bool ready = false;
    bool frame = false;
    bool stopRequested = false;
    bool outputSuspended = false;
    uint64_t frameSequence = 0;
    uint64_t pixelRevision = 0;
    uint64_t drawableGeneration = 0;
    uint64_t nextWindowToken = 0;
    Surface *visible = nullptr;
    struct DetachedOutput {
        Surface *root;
        OHNativeWindow *window;
        std::unique_ptr<WaylandGles> renderer = std::make_unique<WaylandGles>();
        int width = 0, height = 0;
        int viewportWidth = 0, viewportHeight = 0;
        uint64_t frames = 0;
        bool failed = false;
        bool suspended = false;
        DetachedOutput(Surface *surface, OHNativeWindow *target) : root(surface), window(target) {}
        ~DetachedOutput() { renderer.reset(); OH_NativeWindow_DestroyNativeWindow(window); }
    };
    std::unordered_map<uint64_t, std::unique_ptr<DetachedOutput>> detachedOutputs;
    const Surface *outputRoot = nullptr;
    Surface *pointerFocus = nullptr;
    wl_fixed_t pointerX = 0;
    wl_fixed_t pointerY = 0;
    Surface *pointerGrab = nullptr;
    unsigned pointerButtons = 0;
    uint32_t pointerPressSerial = 0;
    Surface *movingWindow = nullptr;
    double moveOffsetX = 0, moveOffsetY = 0;
    double desktopPointerX = 0, desktopPointerY = 0;
    Surface *keyboardFocus = nullptr;
    std::vector<Surface *> mapped;
    bool framePending = false;
    int publishedWidth = 0;
    int publishedHeight = 0;
    int viewportWidth = 0;
    int viewportHeight = 0;
    int desktopDockInset = 0;
    std::vector<wl_resource *> outputs;
    std::vector<wl_resource *> pointers;
    std::vector<wl_resource *> keyboards;
#ifdef MINE_HAVE_OHOS_CLIPBOARD
    mine::ohos::WaylandClipboard clipboard;
#endif
    int keymapFd = -1;
    uint32_t keymapSize = 0;
    bool pressed[256] {};
    bool capsLock = false;

    State(const char *socket, int diagnostics, int fd, int input, const char *keymap, int notify, bool useDesktop,
          uint64_t output, bool useCpu, bool tracePixels, bool colorFixture)
        : display(wl_display_create()), report(diagnostics), frameFd(fd), frameReady(notify), inputFd(input),
          desktop(useDesktop), privateSession(socket == nullptr), surfaceId(output), forceCpu(useCpu),
          traceChildPixels(tracePixels),
          observeColorBars(colorFixture) {
        if (display && wl_display_init_shm(display) == 0 &&
            wl_global_create(display, &wl_compositor_interface, 4, this, BindCompositor) &&
            wl_global_create(display, &wl_subcompositor_interface, 1, this, BindSubcompositor) &&
            wl_global_create(display, &xdg_wm_base_interface, 1, this, BindShell) &&
            wl_global_create(display, &wl_output_interface, 2, this, BindOutput) &&
            (!socket || wl_display_add_socket(display, socket) == 0)) {
            ready = true;
            framePending = surfaceId != 0 && desktop;
            dprintf(report, "Wayland: private client socket ready\n");
        } else {
            dprintf(report, "Wayland: display setup failed errno=%d\n", errno);
        }
        if (ready && inputFd >= 0) {
            keymapFd = open(keymap, O_RDONLY | O_CLOEXEC | O_NOFOLLOW);
            if (keymapFd >= 0) {
                struct stat st {};
                if (fstat(keymapFd, &st) || !S_ISREG(st.st_mode) || st.st_size <= 0 || st.st_size > 1024 * 1024) {
                    close(keymapFd);
                    keymapFd = -1;
                } else {
                    keymapSize = static_cast<uint32_t>(st.st_size);
                }
            }
            if (!wl_global_create(display, &wl_seat_interface, 5, this, BindSeat))
                dprintf(report, "Wayland: input seat unavailable\n");
#ifdef MINE_HAVE_OHOS_CLIPBOARD
            if (desktop && !clipboard.bind(display))
                dprintf(report, "Wayland: clipboard unavailable\n");
#endif
        }
    }

    ~State() {
        if (display) wl_display_destroy_clients(display);
        gles.reset();
        if (nativeWindow) OH_NativeWindow_DestroyNativeWindow(nativeWindow);
        if (display) wl_display_destroy(display);
        if (keymapFd >= 0) close(keymapFd);
    }

    void SendWindowEvent(GuestWindowAction action, int32_t width = 0, int32_t height = 0, uint64_t output = 0) {
        if (inputFd < 0) return;
        const GuestWindowEvent event {action, width, height, output};
        send(inputFd, &event, sizeof(event), MSG_DONTWAIT | MSG_NOSIGNAL);
    }

    void DesktopSize(int &width, int &height) const {
        width = viewportWidth ? viewportWidth : OUTPUT_WIDTH;
        height = viewportHeight ? viewportHeight : OUTPUT_HEIGHT;
    }

    int DesktopWorkHeight() const {
        return std::max(1, (viewportHeight ? viewportHeight : OUTPUT_HEIGHT) - desktopDockInset);
    }

    void ConfigureWindow(Surface *surface) {
        if (surface->maximized || surface->fullscreen) {
            int width, height;
            DesktopSize(width, height);
            for (const auto &[id, output] : detachedOutputs) {
                if (output->root == surface && surface->fullscreen && output->viewportWidth) {
                    width = output->viewportWidth;
                    height = output->viewportHeight;
                    break;
                }
            }
            surface->ConfigureForViewport(width, height);
        } else {
            surface->Configure(0, 0);
        }
    }

    static void WindowOrigin(const Surface *surface, int desktopWidth, int desktopHeight, int &x, int &y) {
        if (surface->parent) {
            WindowOrigin(surface->parent, desktopWidth, desktopHeight, x, y);
            x += surface->x;
            y += surface->y;
            return;
        }
        if (surface->popup && surface->toplevelParent) {
            WindowOrigin(surface->toplevelParent, desktopWidth, desktopHeight, x, y);
            x += surface->popupX;
            y += surface->popupY;
            return;
        }
        if (surface->owner->desktop && surface->maximized && !surface->fullscreen &&
            !surface->toplevelParent && surface->owner->Presents(surface)) {
            x = 0;
            y = 0;
            return;
        }
        if (surface->owner->desktop && !surface->owner->outputRoot && !surface->fullscreen)
            desktopHeight = surface->owner->DesktopWorkHeight();
        if (surface->placedOnDesktop && !surface->maximized && !surface->fullscreen) {
            x = std::clamp(surface->desktopX, 0, std::max(0, desktopWidth - surface->pixels.width));
            y = std::clamp(surface->desktopY, 0, std::max(0, desktopHeight - surface->pixels.height));
            return;
        }
        int left = 0, top = 0, width = desktopWidth, height = desktopHeight;
        // Center transient windows on their nearest mapped owner.
        for (auto *parent = surface->toplevelParent; parent; parent = parent->toplevelParent) {
            if (parent->pixels.width <= 0 || parent->pixels.height <= 0) continue;
            WindowOrigin(parent, desktopWidth, desktopHeight, left, top);
            width = parent->pixels.width;
            height = parent->pixels.height;
            break;
        }
        x = std::clamp(left + (width - surface->pixels.width) / 2, 0,
                       std::max(0, desktopWidth - surface->pixels.width));
        y = std::clamp(top + (height - surface->pixels.height) / 2, 0,
                       std::max(0, desktopHeight - surface->pixels.height));
    }

    static bool InWindowGroup(const Surface *surface, const Surface *root) {
        for (; surface; surface = surface->toplevelParent) {
            if (surface == root) return true;
        }
        return false;
    }

    static const Surface *MappedRoot(const Surface *surface) {
        while (surface && surface->toplevelParent && !surface->toplevelParent->pixels.bytes.empty())
            surface = surface->toplevelParent;
        return surface;
    }

    bool Presents(const Surface *surface) const {
        for (auto *parent = surface; parent; parent = parent->toplevelParent)
            if (parent->minimized) return false;
        return OnOutput(surface);
    }

    bool OnOutput(const Surface *surface) const {
        if (outputRoot) return InWindowGroup(surface, outputRoot);
        if (desktop) {
            for (const auto &[id, output] : detachedOutputs) {
                if (InWindowGroup(surface, output->root)) return false;
            }
            return true;
        }
        if (privateSession && visible) {
            // This XComponent owns one app connection, including its auxiliary
            // toplevels. Keyboard focus can change without replacing the scene.
            return wl_resource_get_client(surface->resource) == wl_resource_get_client(visible->resource);
        }
        return MappedRoot(surface) == MappedRoot(visible);
    }

    void FrameSize(int &width, int &height) const {
        if (outputRoot) {
            width = std::max(1, outputRoot->pixels.width);
            height = std::max(1, outputRoot->pixels.height);
            return;
        }
        if (desktop) {
            DesktopSize(width, height);
            return;
        }
        width = height = 1;
        if (!visible) return;
        for (const auto *window : mapped) {
            if (window->popup || !Presents(window)) continue;
            width = std::max(width, window->pixels.width);
            height = std::max(height, window->pixels.height);
        }
    }

    void Activate(Surface *surface) {
        if (visible == surface) return;
        auto *previous = visible;
        visible = surface;
        framePending = true;
        if ((desktop || privateSession) && surface) {
            const auto *root = MappedRoot(surface);
            std::stable_partition(mapped.begin(), mapped.end(),
                                  [&](Surface *window) { return !InWindowGroup(window, root); });
            framePending = true;
        }
        if (previous && previous->toplevel && previous->shell && !previous->pixels.bytes.empty()) {
            if (previous->fullscreen) ConfigureWindow(previous);
            else previous->Configure(0, 0);
        }
        if (surface) ConfigureWindow(surface);
    }

    Surface *NextDesktopWindow() const {
        for (auto it = mapped.rbegin(); it != mapped.rend(); ++it) {
            auto *window = *it;
            if (window->toplevel && window->shell && Presents(window) &&
                (window->input.unrestricted || !window->input.rectangles.empty())) return window;
        }
        return nullptr;
    }

    void Minimize(Surface *surface) {
        if (!desktop) {
            if (surface == visible) SendWindowEvent(GuestWindowAction::Minimize);
            return;
        }
        while (surface->toplevelParent && !surface->toplevelParent->pixels.bytes.empty())
            surface = surface->toplevelParent;
        if (surface->minimized) return;
        if (InWindowGroup(visible, surface)) ReleaseInput();
        surface->minimized = true;
        std::erase_if(detachedOutputs, [&](const auto &entry) {
            if (entry.second->root != surface) return false;
            SendWindowEvent(GuestWindowAction::Rehosted, -1, 0, entry.first);
            return true;
        });
        if (InWindowGroup(visible, surface)) {
            Activate(NextDesktopWindow());
            FocusKeyboard();
        }
        framePending = true;
    }

    static Surface *InputSurfaceAt(Surface *surface, double x, double y) {
        if (surface->pixels.bytes.empty()) return nullptr;
        // Hit-test the same stacking order as the renderer, from front to back.
        for (auto it = surface->stacking.rbegin(); it != surface->stacking.rend(); ++it) {
            auto *layer = *it;
            if (layer != surface) {
                if (auto *target = InputSurfaceAt(layer, x - layer->x, y - layer->y)) return target;
            } else if (x >= 0 && y >= 0 && x < surface->pixels.width && y < surface->pixels.height &&
                       surface->input.Contains(x, y)) {
                return surface;
            }
        }
        return nullptr;
    }

    Surface *WindowAt(double x, double y, int width, int height) const {
        for (bool fullscreen : {true, false}) {
            for (auto it = mapped.rbegin(); it != mapped.rend(); ++it) {
                auto *surface = *it;
                if (surface->popup || MappedRoot(surface)->fullscreen != fullscreen || !Presents(surface)) continue;
                int left, top;
                WindowOrigin(surface, width, height, left, top);
                if (auto *target = InputSurfaceAt(surface, x - left, y - top)) return target;
            }
        }
        return nullptr;
    }

    Surface *PopupAt(double x, double y, int width, int height) const {
        for (auto it = mapped.rbegin(); it != mapped.rend(); ++it) {
            auto *popup = *it;
            if (!popup->popup || !Presents(popup)) continue;
            int left, top;
            WindowOrigin(popup, width, height, left, top);
            if (auto *target = InputSurfaceAt(popup, x - left, y - top)) return target;
        }
        return nullptr;
    }

    bool DismissPopupGrab() {
        bool dismissed = false;
        for (auto it = mapped.rbegin(); it != mapped.rend(); ++it) {
            auto *popup = *it;
            if (!popup->popup || !popup->popupGrabbed || !Presents(popup)) continue;
            popup->popupGrabbed = false;
            xdg_popup_send_popup_done(popup->popup);
            dismissed = true;
        }
        return dismissed;
    }

    void Unmap(Surface *surface) {
        surface->drawable.reset();
        surface->drawableAttemptContext = EGL_NO_CONTEXT;
        std::erase_if(detachedOutputs, [&](const auto &entry) {
            if (entry.second->root != surface) return false;
            SendWindowEvent(GuestWindowAction::Rehosted, -1, 0, entry.first);
            return true;
        });
        const auto found = std::find(mapped.begin(), mapped.end(), surface);
        if (found == mapped.end()) return;
        mapped.erase(found);
        surface->minimized = false;
        if (pointerGrab == surface) {
            pointerGrab = nullptr;
            pointerButtons = 0;
            pointerPressSerial = 0;
        }
        if (movingWindow == surface) movingWindow = nullptr;
        auto *parent = surface->toplevelParent;
        while (parent && (parent->pixels.bytes.empty() || !parent->toplevel || !parent->shell))
            parent = parent->toplevelParent;
        surface->pixels = {};
        if (visible == surface) {
            auto *next = desktop && parent && !Presents(parent) ? nullptr : parent;
            if (desktop && !next) next = NextDesktopWindow();
            for (auto it = mapped.rbegin(); !desktop && !next && it != mapped.rend(); ++it) {
                if ((*it)->toplevel && (*it)->shell && ((*it)->input.unrestricted || !(*it)->input.rectangles.empty())) {
                    next = *it;
                    break;
                }
            }
            Activate(next);
            if (!next && mapped.empty()) {
                publishedWidth = publishedHeight = 0;
                SendWindowEvent(GuestWindowAction::LastWindowClosed);
            }
        }
        framePending = true;
    }

    void Damage(Surface *surface) {
        while (surface->parent) surface = surface->parent;
        if ((surface->toplevel || surface->popup) && (desktop || Presents(surface))) framePending = true;
    }

    template <typename Draw>
    void VisitLayers(const Surface *surface, int64_t x, int64_t y, const Draw &draw) {
        if (surface->pixels.bytes.empty()) return;
        for (auto *layer : surface->stacking) {
            if (layer == surface) draw(surface, x, y);
            else VisitLayers(layer, x + layer->x, y + layer->y, draw);
        }
    }

    template <typename Draw>
    void VisitWindowLayers(int width, int height, const Draw &draw) {
        for (bool fullscreen : {false, true}) {
            for (const auto *window : mapped) {
                if (window->popup || MappedRoot(window)->fullscreen != fullscreen || !Presents(window)) continue;
                int x, y;
                WindowOrigin(window, width, height, x, y);
                VisitLayers(window, x, y, draw);
            }
        }
        for (const auto *popup : mapped) {
            if (!popup->popup || !Presents(popup)) continue;
            int x, y;
            WindowOrigin(popup, width, height, x, y);
            VisitLayers(popup, x, y, draw);
        }
    }

    void DrawSoftware(unsigned char *framePixels, int width, int height) {
        bool firstLayer = true;
        const auto draw = [&](const Surface *surface, int64_t x, int64_t y) {
            const auto &source = surface->pixels;
            if (source.bytes.empty()) return;
            const int64_t left = std::max<int64_t>(0, x), top = std::max<int64_t>(0, y);
            const int64_t right = std::min<int64_t>(width, x + source.width);
            const int64_t bottom = std::min<int64_t>(height, y + source.height);
            if (left >= right || top >= bottom) return;
            // The output is opaque. A premultiplied bottom layer over black
            // already contains the final RGB, even in its translucent pixels.
            const bool copy = !source.alpha || (firstLayer && !desktop);
            firstLayer = false;
            if (copy && x == 0 && y == 0 && source.width == width && source.height == height) {
                std::memcpy(framePixels, source.bytes.data(), source.bytes.size());
                return;
            }
            for (auto row = top; row < bottom; ++row) {
                auto *out = framePixels + (row * width + left) * 4;
                const auto *in = source.bytes.data() + ((row - y) * source.width + left - x) * 4;
                if (copy) {
                    std::memcpy(out, in, static_cast<size_t>(right - left) * 4);
                    continue;
                }
                BlendPremultipliedRow(out, in, static_cast<size_t>(right - left));
            }
        };
        const size_t pixels = static_cast<size_t>(width) * height;
        if (desktop) {
            const auto *bottom = mapped.empty() ? nullptr : mapped.front();
            if (!bottom || !Presents(bottom) || bottom->fullscreen || bottom->pixels.width != width || bottom->pixels.height != height ||
                bottom->pixels.alpha || bottom->stacking.front() != bottom) {
                if (width != wallpaperWidth || height != wallpaperHeight) {
                    DrawDesktopWallpaper(wallpaper, width, height);
                    wallpaperWidth = width;
                    wallpaperHeight = height;
                }
                std::memcpy(framePixels, wallpaper.data(), pixels * 4);
            }
            VisitWindowLayers(width, height, draw);
        } else if (visible) {
            const auto *root = MappedRoot(visible);
            if (root->pixels.width != width || root->pixels.height != height ||
                root->stacking.front() != root) {
                std::memset(framePixels, 0, pixels * 4);
            }
            VisitWindowLayers(width, height, draw);
        } else {
            const unsigned char emptyPixel[] {0, 0, 0, 255};
            std::memcpy(framePixels, emptyPixel, sizeof(emptyPixel));
        }
    }

    void FramePublished(int width, int height) {
        if ((visible || desktop) && (width != publishedWidth || height != publishedHeight)) {
            publishedWidth = width;
            publishedHeight = height;
            SendWindowEvent(GuestWindowAction::Frame, width, height);
        }
        framePending = false;
    }

    bool OpenOutput(int width, int height) {
        if (!nativeWindow && (OH_NativeWindow_CreateNativeWindowFromSurfaceId(surfaceId, &nativeWindow) ||
            !nativeWindow)) {
            dprintf(report, "Wayland: open desktop XComponent failed\n");
            ready = false;
            stopRequested = true;
            return false;
        }
        if (!forceCpu && (width != publishedWidth || height != publishedHeight)) {
            OH_NativeWindow_NativeWindowSetScalingModeV2(nativeWindow, OH_SCALING_MODE_SCALE_FIT_V2);
            OH_NativeWindow_NativeWindowHandleOpt(nativeWindow, SET_BUFFER_GEOMETRY, width, height);
        }
        if (!forceCpu && !gles) {
            gles = std::make_unique<WaylandGles>();
            if (gles->Open(nativeWindow)) {
                const auto *renderer = gles->Renderer();
                dprintf(report, "Wayland: %s GLES renderer=%s buffer_age=%d\n",
                        desktop ? "desktop" : "window", renderer ? renderer : "unknown", gles->SupportsBufferAge());
            } else {
                dprintf(report, "Wayland: desktop EGL setup failed, using CPU\n");
                gles.reset();
                forceCpu = true;
            }
        }
        return true;
    }

    void ReleaseDrawable(Surface *surface) {
        auto &drawable = surface->drawable;
        if (drawable && gles && gles->MakeCurrent()) {
            if (drawable->Update()) drawable->revision = ++pixelRevision;
            if (drawable->active &&
                gles->SnapshotExternal(drawable->texture, drawable->transform, drawable->width,
                                       drawable->height, surface->pixels.alpha, surface->pixels.bytes)) {
                surface->pixels.revision = ++pixelRevision;
                surface->pixels.damage = {};
            }
        }
        drawable.reset();
        surface->drawableAttemptContext = EGL_NO_CONTEXT;
    }

    bool LayerDrawable(Surface *surface, int64_t x, int64_t y) {
        const auto &pixels = surface->pixels;
        if (!surface->toplevel || !gles->SupportsExternalLayers() ||
            !surface->appId.starts_with(mine::ohos::drawableAppIdPrefix) ||
            pixels.width <= 0 || pixels.height <= 0) return false;
        auto &drawable = surface->drawable;
        if (drawable && (drawable->width != pixels.width || drawable->height != pixels.height ||
                         drawable->context != eglGetCurrentContext()))
            drawable.reset();
        if (!drawable) {
            const auto context = eglGetCurrentContext();
            if (surface->drawableAttemptContext == context && surface->drawableAttemptWidth == pixels.width &&
                surface->drawableAttemptHeight == pixels.height) return false;
            surface->drawableAttemptContext = context;
            surface->drawableAttemptWidth = pixels.width;
            surface->drawableAttemptHeight = pixels.height;
            auto candidate = std::make_unique<DrawableImage>();
            candidate->appId = surface->appId;
            candidate->surface = wl_resource_get_id(surface->resource);
            candidate->width = pixels.width;
            candidate->height = pixels.height;
            if (!candidate->Open(++drawableGeneration)) {
                dprintf(report, "Wayland: NativeImage offer failed surface=%u size=%dx%d\n",
                        candidate->surface, pixels.width, pixels.height);
                return false;
            }
            dprintf(report, "Wayland: NativeImage offered surface=%u size=%dx%d\n",
                    candidate->surface, pixels.width, pixels.height);
            drawable = std::move(candidate);
        }
        if (drawable->Update()) {
            if (!drawable->revision)
                dprintf(report, "Wayland: NativeImage first frame surface=%u size=%dx%d\n",
                        drawable->surface, pixels.width, pixels.height);
            drawable->revision = ++pixelRevision;
        }
        return drawable->active && gles->ExternalLayer(surface, drawable->revision, drawable->texture,
                                                        drawable->transform, pixels.width, pixels.height,
                                                        x, y, pixels.alpha);
    }

    void PresentOutput() {
        int width, height;
        FrameSize(width, height);
        const auto start = MonotonicNs();
        if (!OpenOutput(width, height)) return;
        uint64_t uploaded = 0;
        if (gles) {
            bool submitted = false;
            if (gles->Begin(width, height, desktop)) {
                VisitWindowLayers(width, height, [&](const Surface *surface, int64_t x, int64_t y) {
                    if (LayerDrawable(const_cast<Surface *>(surface), x, y)) return;
                    const auto &pixels = surface->pixels;
                    gles->Layer(surface, pixels.revision, pixels.bytes.data(), pixels.width, pixels.height, x, y,
                                pixels.alpha, &pixels.damage);
                });
                // The desktop XComponent can lose untouched pixels during window transitions on Maleoon.
                submitted = gles->Present(!desktop);
                uploaded = gles->UploadedBytes();
            }
            if (!submitted) {
                dprintf(report, "Wayland: desktop EGL submission failed, using CPU\n");
                for (auto *surface : mapped) ReleaseDrawable(surface);
                gles.reset();
                forceCpu = true;
            }
        }
        if (!gles) {
            softwareFrame.resize(static_cast<size_t>(width) * height * 4);
            DrawSoftware(softwareFrame.data(), width, height);
            const char *failure = PresentFrame(nativeWindow, softwareFrame.data(), width, height, width * 4, nullptr);
            if (failure) {
                dprintf(report, "Wayland: desktop present failed at %s\n", failure);
                ready = false;
                stopRequested = true;
                return;
            }
        }
        ++frameSequence;
        if (frameSequence <= 16 || frameSequence % 8 == 0) {
            dprintf(report, "HSM perf %s: backend=%s seq=%llu pixels=%dx%d render_submit_us=%llu "
                            "uploaded_bytes=%llu repainted_pixels=%llu\n",
                    desktop ? "desktop" : "output", gles ? "gles" : "cpu",
                    static_cast<unsigned long long>(frameSequence), width, height,
                    static_cast<unsigned long long>((MonotonicNs() - start) / 1000),
                    static_cast<unsigned long long>(uploaded), static_cast<unsigned long long>(
                        gles ? gles->RepaintedPixels() : static_cast<uint64_t>(width) * height));
        }
        FramePublished(width, height);
    }

    bool RehostWindow(const WaylandInputEvent &event) {
        if (!desktop || !event.detachedSurface) return false;
        if (event.control == WaylandControl::ReturnWindow) {
            if (detachedOutputs.erase(event.detachedSurface)) {
                ReleaseInput();
                framePending = true;
            }
            return true;
        }
        if (detachedOutputs.contains(event.detachedSurface)) return false;
        auto *root = visible;
        if (event.windowToken) {
            const auto found = std::find_if(mapped.begin(), mapped.end(), [&](const Surface *surface) {
                return surface->token == event.windowToken && surface->fullscreen && surface->toplevel;
            });
            if (found == mapped.end()) return false;
            root = *found;
        } else if (!root || !Presents(root)) {
            return false;
        }
        while (root->toplevelParent && !root->toplevelParent->pixels.bytes.empty()) root = root->toplevelParent;
        OHNativeWindow *window = nullptr;
        if (OH_NativeWindow_CreateNativeWindowFromSurfaceId(event.detachedSurface, &window) || !window) return false;
        auto output = std::make_unique<DetachedOutput>(root, window);
        if (!output->renderer->Open(window)) return false;
        if (event.windowToken) {
            std::erase_if(detachedOutputs, [&](const auto &entry) {
                if (entry.second->root != root) return false;
                SendWindowEvent(GuestWindowAction::Rehosted, -1, 0, entry.first);
                return true;
            });
        }
        for (auto *window : mapped) {
            if (InWindowGroup(window, root)) ReleaseDrawable(window);
        }
        ReleaseInput();
        detachedOutputs.emplace(event.detachedSurface, std::move(output));
        framePending = true;
        return true;
    }

    void PresentDetached() {
        for (auto &entry : detachedOutputs) {
            auto &output = entry.second;
            if (output->suspended) continue;
            outputRoot = output->root;
            int width, height;
            FrameSize(width, height);
            if (width != output->width || height != output->height) {
                OH_NativeWindow_NativeWindowSetScalingModeV2(output->window, OH_SCALING_MODE_SCALE_FIT_V2);
                OH_NativeWindow_NativeWindowHandleOpt(output->window, SET_BUFFER_GEOMETRY, width, height);
                output->width = width;
                output->height = height;
            }
            bool submitted = false;
            if (output->renderer->Begin(width, height, false)) {
                VisitWindowLayers(width, height, [&](const Surface *surface, int64_t x, int64_t y) {
                    const auto &pixels = surface->pixels;
                    output->renderer->Layer(surface, pixels.revision, pixels.bytes.data(), pixels.width, pixels.height,
                                           x, y, pixels.alpha, &pixels.damage);
                });
                // Maleoon may discard the unchanged regions when showing an application space.
                submitted = output->renderer->Present(!output->root->fullscreen);
            }
            if (!submitted && !output->failed) {
                dprintf(report, "Wayland: detached EGL submission failed: window=%llu error=%#x\n",
                        static_cast<unsigned long long>(output->root->token), eglGetError());
            }
            output->failed = !submitted;
            if (submitted && output->renderer->RepaintedPixels() && (++output->frames <= 8 || output->frames % 16 == 0)) {
                dprintf(report, "HSM perf detached: window=%llu seq=%llu pixels=%dx%d uploaded_bytes=%llu\n",
                        static_cast<unsigned long long>(output->root->token),
                        static_cast<unsigned long long>(output->frames), width, height,
                        static_cast<unsigned long long>(output->renderer->UploadedBytes()));
            }
            outputRoot = nullptr;
        }
    }

    void PublishFrame() {
        if (!framePending || stopRequested) return;
        if (!detachedOutputs.empty()) PresentDetached();
        if (outputSuspended) {
            if (!detachedOutputs.empty()) framePending = false;
            return;
        }
        if (surfaceId) {
            PresentOutput();
            return;
        }
        if (frameFd < 0 || flock(frameFd, LOCK_EX | LOCK_NB)) return;
        uint64_t publishStart = 0;
#ifndef NDEBUG
        publishStart = MonotonicNs();
#endif
        int width, height;
        FrameSize(width, height);
        const size_t pixelBytes = static_cast<size_t>(width) * height * 4;
        if (frameMapping.Resize(frameFd, sizeof(FrameHeader) + pixelBytes)) {
            auto *header = static_cast<FrameHeader *>(frameMapping.data);
            auto *framePixels = reinterpret_cast<unsigned char *>(header + 1);
            DrawSoftware(framePixels, width, height);
            const auto ready = publishStart ? MonotonicNs() : 0;
            *header = {++frameSequence, width, height, ready, (ready - publishStart) / 1000};
            FramePublished(width, height);
        } else {
            dprintf(report, "Wayland: SHM frame handoff failed errno=%d\n", errno);
        }
        flock(frameFd, LOCK_UN);
        if (!framePending && frameReady >= 0) {
            const uint64_t notification = 1;
            ssize_t written;
            do { written = write(frameReady, &notification, sizeof(notification)); } while (written < 0 && errno == EINTR);
        }
    }

    bool ReadPixels(wl_resource *resource, Pixels &pixels, const WaylandGles::Rect &damaged) {
        auto *shm = wl_shm_buffer_get(resource);
        if (!shm) return false;
        const int width = wl_shm_buffer_get_width(shm);
        const int height = wl_shm_buffer_get_height(shm);
        const int stride = wl_shm_buffer_get_stride(shm);
        const uint32_t format = wl_shm_buffer_get_format(shm);
        if (width <= 0 || height <= 0 || width > MAX_FRAME_SIZE || height > MAX_FRAME_SIZE || stride < width * 4 ||
            (format != WL_SHM_FORMAT_XRGB8888 && format != WL_SHM_FORMAT_ARGB8888)) return false;
        const auto rowSize = static_cast<size_t>(width) * 4;
        const bool alpha = format == WL_SHM_FORMAT_ARGB8888;
        auto copy = WaylandGles::Rect {0, 0, width, height};
        if (!damaged.Empty() && pixels.width == width && pixels.height == height && pixels.alpha == alpha &&
            pixels.bytes.size() == rowSize * height) {
            copy = {std::min(damaged.left, width), std::min(damaged.top, height),
                    std::min(damaged.right, width), std::min(damaged.bottom, height)};
            if (copy.Empty()) return true;
            pixels.damage = {copy, pixels.revision};
        } else {
            pixels.damage = {};
            pixels.bytes.resize(rowSize * height);
        }
        wl_shm_buffer_begin_access(shm);
        const auto *data = static_cast<const unsigned char *>(wl_shm_buffer_get_data(shm));
        const auto column = static_cast<size_t>(copy.left) * 4;
        const auto bytes = static_cast<size_t>(copy.right - copy.left) * 4;
        for (int row = copy.top; row < copy.bottom; ++row) {
            std::memcpy(pixels.bytes.data() + static_cast<size_t>(row) * rowSize + column,
                        data + static_cast<size_t>(row) * stride + column, bytes);
        }
        wl_shm_buffer_end_access(shm);
        pixels.width = width;
        pixels.revision = ++pixelRevision;
        pixels.height = height;
        pixels.alpha = alpha;
        if (observeColorBars && !colorBars) {
            colorBars = ContainsColorBars(pixels.bytes.data(), width, height);
            if (colorBars) dprintf(report, "Wayland: document RGB bands verified in %dx%d buffer\n", width, height);
        }
        return true;
    }

    void Frame(Surface *surface, wl_resource *resource, const WaylandGles::Rect &damage) {
        const int previousWidth = surface->pixels.width;
        const int previousHeight = surface->pixels.height;
        const bool needsScene = frameFd >= 0 || surfaceId != 0 || observeColorBars;
        if ((frame && !needsScene) || !ReadPixels(resource, surface->pixels, damage)) return;
        if (surface->drawable) {
            surface->drawable->active = false;
            surface->drawable->pending = false;
        }
        const auto &pixels = surface->pixels;
        if (previousWidth > 0 && (previousWidth != pixels.width || previousHeight != pixels.height)) {
            dprintf(report, "HSM render: toplevel surface=%u resized %dx%d to %dx%d maximized=%d\n",
                    wl_resource_get_id(surface->resource), previousWidth, previousHeight,
                    pixels.width, pixels.height, surface->maximized);
        }
        if (!frame) {
            uint32_t hash = 2166136261u;
            for (size_t offset = 0; offset < pixels.bytes.size(); offset += 4) {
                uint32_t pixel;
                std::memcpy(&pixel, pixels.bytes.data() + offset, sizeof(pixel));
                hash = (hash ^ pixel) * 16777619u;
            }
            // A valid solid-color frame also maps a window.
            frame = true;
            dprintf(report, "Wayland: xdg_toplevel SHM frame %dx%d stride=%d format=%u checksum=%08x\n",
                               pixels.width, pixels.height, pixels.width * 4, pixels.alpha ? 0u : 1u, hash);
        }
        if (frame && needsScene) {
            if (std::find(mapped.begin(), mapped.end(), surface) == mapped.end()) {
                const auto child = std::find_if(mapped.begin(), mapped.end(),
                                               [&](Surface *window) { return InWindowGroup(window, surface); });
                mapped.insert(child, surface);
                const auto &input = surface->inputChanged ? surface->pendingInput : surface->input;
                if (surface->popup) {
                    dprintf(report, "Wayland: popup surface=%u parent=%u\n",
                            wl_resource_get_id(surface->resource),
                            wl_resource_get_id(surface->toplevelParent->resource));
                } else if ((!desktop || Presents(surface)) && (input.unrestricted || !input.rectangles.empty() || !visible)) {
                    Activate(surface);
                } else {
                    ConfigureWindow(surface);
                }
                dprintf(report, "Wayland: mapped toplevel surface=%u %dx%d windows=%zu shared_gpu=%d\n",
                        wl_resource_get_id(surface->resource), pixels.width, pixels.height, mapped.size(),
                        surface->appId.starts_with(mine::ohos::drawableAppIdPrefix));
            }
            if (desktop || Presents(surface)) framePending = true;
        }
    }

    static wl_resource *Create(wl_client *client, const wl_interface *interface, int version, uint32_t id) {
        auto *resource = wl_resource_create(client, interface, version, id);
        if (!resource) wl_client_post_no_memory(client);
        return resource;
    }

    static void Destroy(wl_client *, wl_resource *resource) { wl_resource_destroy(resource); }

    static void BindSeat(wl_client *client, void *data, uint32_t version, uint32_t id) {
        static const struct wl_seat_interface impl {
            GetPointer,
            GetKeyboard,
            [](wl_client *, wl_resource *seat, uint32_t) {
                wl_resource_post_error(seat, WL_SEAT_ERROR_MISSING_CAPABILITY, "touch uses pointer events");
            },
            Destroy,
        };
        if (auto *seat = Create(client, &wl_seat_interface, version, id)) {
            wl_resource_set_implementation(seat, &impl, data, nullptr);
            auto *state = static_cast<State *>(data);
            wl_seat_send_capabilities(seat, WL_SEAT_CAPABILITY_POINTER |
                (state->keymapFd >= 0 ? WL_SEAT_CAPABILITY_KEYBOARD : 0));
            if (version >= 2) wl_seat_send_name(seat, "hsm-seat");
        }
    }

    static void GetPointer(wl_client *client, wl_resource *seat, uint32_t id) {
        static const struct wl_pointer_interface impl {
            [](wl_client *, wl_resource *, uint32_t, wl_resource *, int32_t, int32_t) {},
            Destroy,
        };
        auto *pointer = Create(client, &wl_pointer_interface, wl_resource_get_version(seat), id);
        if (!pointer) return;
        auto *state = static_cast<State *>(wl_resource_get_user_data(seat));
        state->pointers.push_back(pointer);
        wl_resource_set_implementation(pointer, &impl, state, [](wl_resource *resource) {
            auto &list = static_cast<State *>(wl_resource_get_user_data(resource))->pointers;
            list.erase(std::remove(list.begin(), list.end(), resource), list.end());
        });
    }

    static void GetKeyboard(wl_client *client, wl_resource *seat, uint32_t id) {
        auto *state = static_cast<State *>(wl_resource_get_user_data(seat));
        if (state->keymapFd < 0) {
            wl_resource_post_error(seat, WL_SEAT_ERROR_MISSING_CAPABILITY, "keyboard unavailable");
            return;
        }
        static const struct wl_keyboard_interface impl {Destroy};
        if (auto *keyboard = Create(client, &wl_keyboard_interface, wl_resource_get_version(seat), id)) {
            state->keyboards.push_back(keyboard);
            wl_resource_set_implementation(keyboard, &impl, state, [](wl_resource *resource) {
                auto &list = static_cast<State *>(wl_resource_get_user_data(resource))->keyboards;
                list.erase(std::remove(list.begin(), list.end(), resource), list.end());
            });
            wl_keyboard_send_keymap(keyboard, WL_KEYBOARD_KEYMAP_FORMAT_XKB_V1, state->keymapFd, state->keymapSize);
            if (wl_resource_get_version(keyboard) >= WL_KEYBOARD_REPEAT_INFO_SINCE_VERSION)
                wl_keyboard_send_repeat_info(keyboard, 25, 500);
        }
    }

    void FocusKeyboard() {
        if (keyboardFocus == visible || keyboards.empty()) return;
        wl_array keys;
        wl_array_init(&keys);
        for (uint32_t key = 0; key < sizeof(pressed) / sizeof(pressed[0]); ++key) {
            if (pressed[key]) {
                if (auto *entry = static_cast<uint32_t *>(wl_array_add(&keys, sizeof(key)))) *entry = key;
            }
        }
        const auto serial = wl_display_next_serial(display);
        for (auto *keyboard : keyboards) {
            const auto client = wl_resource_get_client(keyboard);
            if (keyboardFocus && wl_resource_get_client(keyboardFocus->resource) == client)
                wl_keyboard_send_leave(keyboard, serial, keyboardFocus->resource);
            if (visible && wl_resource_get_client(visible->resource) == client)
                wl_keyboard_send_enter(keyboard, serial, visible->resource, &keys);
        }
        wl_array_release(&keys);
        keyboardFocus = visible;
    }

    void SendKey(int32_t code, uint32_t stamp) {
        if (!visible || keyboards.empty() || !code || code <= -256 || code >= 256) return;
        FocusKeyboard();
        const bool down = code > 0;
        const uint32_t key = down ? code : -code;
        if (pressed[key] == down) return;
        pressed[key] = down;
        if (key == 58 && down) capsLock = !capsLock;
        const uint32_t modifiers = (pressed[42] || pressed[54] ? 1 : 0) |
            (pressed[29] || pressed[97] ? 4 : 0) | (pressed[56] || pressed[100] ? 8 : 0) |
            (pressed[125] || pressed[126] ? 64 : 0);
        const auto client = wl_resource_get_client(visible->resource);
        const auto serial = wl_display_next_serial(display);
        for (auto *keyboard : keyboards) {
            if (wl_resource_get_client(keyboard) != client) continue;
            wl_keyboard_send_modifiers(keyboard, serial, modifiers, 0, capsLock ? 2 : 0, 0);
            wl_keyboard_send_key(keyboard, serial, stamp, key,
                down ? WL_KEYBOARD_KEY_STATE_PRESSED : WL_KEYBOARD_KEY_STATE_RELEASED);
        }
    }

    void ReleaseInput() {
        const auto stamp = uint32_t(MonotonicNs() / 1000000);
        for (size_t key = 1; key < std::size(pressed); ++key)
            if (pressed[key]) SendKey(-int32_t(key), stamp);
        if (pointerGrab) {
            const auto client = wl_resource_get_client(pointerGrab->resource);
            for (auto *pointer : pointers) {
                if (wl_resource_get_client(pointer) != client) continue;
                for (unsigned button = 0; button != 3; ++button) {
                    if (pointerButtons & (1u << button))
                        wl_pointer_send_button(pointer, wl_display_next_serial(display), stamp,
                                               0x110 + button, WL_POINTER_BUTTON_STATE_RELEASED);
                }
                if (wl_resource_get_version(pointer) >= WL_POINTER_FRAME_SINCE_VERSION)
                    wl_pointer_send_frame(pointer);
            }
        }
        pointerGrab = movingWindow = nullptr;
        pointerButtons = pointerPressSerial = 0;
    }

    void DispatchInput() {
        if (inputFd < 0) return;
        std::array<WaylandInputEvent, 64> pending{};
        size_t count = 0;
        for (size_t index = 0; index < pending.size(); ++index) {
            WaylandInputEvent event {};
            const auto size = recv(inputFd, &event, sizeof(event), MSG_DONTWAIT);
            if (size != sizeof(event)) {
                if (size == 0 || (size < 0 && errno != EAGAIN && errno != EWOULDBLOCK && errno != EINTR)) {
                    inputFd = -1;
                    stopRequested = true;
                }
                break;
            }
            const auto mergeable = [](const WaylandInputEvent &input) {
                return !input.keyboard && ((input.control == WaylandControl::Input && !input.code) ||
                    input.control == WaylandControl::ResizeViewport ||
                    (input.control == WaylandControl::Scroll && !input.scrollEnd));
            };
            if (count && mergeable(event) && mergeable(pending[count - 1]) &&
                event.control == pending[count - 1].control &&
                event.detachedSurface == pending[count - 1].detachedSurface) {
                auto &previous = pending[count - 1];
                if (event.control != WaylandControl::Scroll) {
                    previous = event;
                    continue;
                }
                const auto sameDirection = [](double a, double b) {
                    return a == 0 || b == 0 || std::signbit(a) == std::signbit(b);
                };
                if (previous.wheel == event.wheel && previous.x == event.x && previous.y == event.y &&
                    previous.width == event.width && previous.height == event.height &&
                    sameDirection(previous.scrollX, event.scrollX) && sameDirection(previous.scrollY, event.scrollY)) {
                    previous.scrollX = std::clamp(previous.scrollX + event.scrollX, -4096.0, 4096.0);
                    previous.scrollY = std::clamp(previous.scrollY + event.scrollY, -4096.0, 4096.0);
                    continue;
                }
            }
            pending[count++] = event;
        }
        for (size_t index = 0; index < count; ++index) {
            const auto &event = pending[index];
            if (event.control == WaylandControl::ActivateApplication) {
                const auto appId = std::string(mine::ohos::desktopAppIdPrefix) + std::to_string(event.detachedSurface);
                Surface *candidate = nullptr;
                for (auto it = mapped.rbegin(); it != mapped.rend(); ++it) {
                    auto *window = *it;
                    if (!window->toplevel || window->appId != appId || !OnOutput(window)) continue;
                    if (Presents(window)) {
                        candidate = window;
                        break;
                    }
                    if (!candidate && window->minimized) candidate = window;
                }
                if (candidate) {
                    candidate->minimized = false;
                    Activate(candidate);
                    FocusKeyboard();
                }
                continue;
            }
            if (event.control == WaylandControl::DetachWindow || event.control == WaylandControl::ReturnWindow) {
                const auto attached = RehostWindow(event);
                if (event.control == WaylandControl::DetachWindow) {
                    SendWindowEvent(GuestWindowAction::Rehosted, attached ? 1 : -1, 0, event.detachedSurface);
                }
                continue;
            }
            const auto detached = detachedOutputs.find(event.detachedSurface);
            if (event.detachedSurface && detached == detachedOutputs.end()) continue;
            struct ClearOutputRoot {
                const Surface *&root;
                ~ClearOutputRoot() { root = nullptr; }
            } reset{outputRoot};
            if (detached != detachedOutputs.end()) outputRoot = detached->second->root;
            if (event.control == WaylandControl::Stop) {
                stopRequested = true;
                break;
            }
            if (event.control == WaylandControl::RefreshOutput) {
                if (detached != detachedOutputs.end()) detached->second->renderer->InvalidateOutput();
                else if (gles) gles->InvalidateOutput();
                framePending = true;
                continue;
            }
            if (event.control == WaylandControl::ReleaseInput) {
                ReleaseInput();
                continue;
            }
            if (event.control == WaylandControl::ToggleFullscreen) {
                auto *surface = detached == detachedOutputs.end() ? visible : detached->second->root;
                if (desktop && surface && !surface->toplevelParent) surface->SetFullscreen(!surface->fullscreen);
                continue;
            }
            if (event.control == WaylandControl::SuspendOutput || event.control == WaylandControl::ResumeOutput) {
                const bool suspend = event.control == WaylandControl::SuspendOutput;
                if (detached != detachedOutputs.end()) {
                    detached->second->suspended = suspend;
                    if (!suspend) detached->second->renderer->InvalidateOutput();
                    framePending = true;
                    continue;
                }
                if (outputSuspended == suspend) continue;
                outputSuspended = suspend;
                for (auto *surface : mapped) ReleaseDrawable(surface);
                gles.reset();
                if (nativeWindow) OH_NativeWindow_DestroyNativeWindow(nativeWindow);
                nativeWindow = nullptr;
                publishedWidth = publishedHeight = 0;
                framePending = true;
                if (suspend) ReleaseInput();
                dprintf(report, "Wayland: desktop output %s\n", outputSuspended ? "suspended" : "resumed");
                continue;
            }
            if (event.control == WaylandControl::ResizeViewport) {
                if (event.width < 1 || event.width > MAX_FRAME_SIZE ||
                    event.height < 1 || event.height > MAX_FRAME_SIZE) continue;
                const int width = static_cast<int>(event.width);
                const int height = static_cast<int>(event.height);
                if (detached != detachedOutputs.end()) {
                    auto &output = *detached->second;
                    if (output.viewportWidth != width || output.viewportHeight != height) {
                        output.viewportWidth = width;
                        output.viewportHeight = height;
                        if (output.root->fullscreen) ConfigureWindow(output.root);
                    }
                    continue;
                }
                // A desktop resize carries the bottom work-area inset in y.
                const int inset = desktop ? static_cast<int>(std::clamp(event.y, 0.0, height / 3.0)) : 0;
                if (width == viewportWidth && height == viewportHeight && inset == desktopDockInset) continue;
                int previousWidth, previousHeight;
                DesktopSize(previousWidth, previousHeight);
                const int previousWorkHeight = DesktopWorkHeight();
                viewportWidth = width;
                viewportHeight = height;
                desktopDockInset = inset;
                dprintf(report, "HSM render: host viewport %dx%d\n", width, height);
                if (desktop) {
                    if (width != previousWidth || DesktopWorkHeight() != previousWorkHeight) {
                        for (auto *output : outputs) SendOutputMode(output, previousWidth, previousWorkHeight);
                    }
                    for (auto *window : mapped) {
                        if (window->toplevel && window->shell) ConfigureWindow(window);
                    }
                    framePending = surfaceId || !mapped.empty();
                } else if (visible) {
                    for (auto *window : mapped) {
                        if (Presents(window) && window->shell && window->toplevel) ConfigureWindow(window);
                    }
                }
                continue;
            }
            if ((!outputRoot && outputSuspended) || !visible) continue;
            if (event.control != WaylandControl::Input && event.control != WaylandControl::Scroll) {
                const bool maximized = event.control == WaylandControl::ToggleMaximized
                    ? !visible->maximized : event.control == WaylandControl::SetMaximized;
                visible->SetMaximized(maximized);
                continue;
            }
            const auto stamp = static_cast<uint32_t>(MonotonicNs() / 1000000);
            if (event.keyboard) {
                if (outputRoot && !InWindowGroup(visible, outputRoot)) {
                    ReleaseInput();
                    Activate(detached->second->root);
                    FocusKeyboard();
                }
                if (event.code == 1 && DismissPopupGrab()) continue;
                SendKey(event.code, stamp);
                continue;
            }
            int frameWidth, frameHeight;
            FrameSize(frameWidth, frameHeight);
            if (frameWidth <= 0 || frameHeight <= 0) continue;
            const double scale = std::min(event.width / frameWidth, event.height / frameHeight);
            double x = (event.x - (event.width - frameWidth * scale) / 2) / scale;
            double y = (event.y - (event.height - frameHeight * scale) / 2) / scale;
            desktopPointerX = x;
            desktopPointerY = y;
            if (!outputRoot && movingWindow && event.control == WaylandControl::Input) {
                movingWindow->desktopX = int(std::clamp(x - moveOffsetX, 0.0, double(frameWidth)));
                movingWindow->desktopY = int(std::clamp(y - moveOffsetY, 0.0, double(frameHeight)));
                movingWindow->placedOnDesktop = true;
                framePending = true;
            }
            if (!pointerGrab && (x < 0 || x >= frameWidth || y < 0 || y >= frameHeight)) {
                if (event.code) dprintf(report, "Wayland input: button=%d outside frame at %.1f,%.1f\n",
                                        event.code, x, y);
                continue;
            }
            // Keep button-up and drag on the window that received button-down.
            auto *target = pointerGrab ? pointerGrab : PopupAt(x, y, frameWidth, frameHeight);
            if (!target && event.code > 0 && DismissPopupGrab()) continue;
            if (!target) target = WindowAt(x, y, frameWidth, frameHeight);
            if (!target) {
                if (pointerFocus) {
                    const auto serial = wl_display_next_serial(display);
                    for (auto *pointer : pointers) {
                        if (wl_resource_get_client(pointer) != wl_resource_get_client(pointerFocus->resource)) continue;
                        wl_pointer_send_leave(pointer, serial, pointerFocus->resource);
                        if (wl_resource_get_version(pointer) >= WL_POINTER_FRAME_SINCE_VERSION)
                            wl_pointer_send_frame(pointer);
                    }
                    pointerFocus = nullptr;
                }
                continue;
            }
            int left, top;
            WindowOrigin(target, frameWidth, frameHeight, left, top);
            x -= left;
            y -= top;
            if (event.code > 0 && !pointerGrab) {
                auto *root = target;
                while (root->parent) root = root->parent;
                if (!root->popup) Activate(root);
                FocusKeyboard();
            }
            auto *surface = target->resource;
            unsigned buttonBit = 0;
            if (event.code) {
                const auto code = event.code > 0 ? event.code : -event.code;
                buttonBit = 1u << (code - 0x110);
                if (static_cast<bool>(pointerButtons & buttonBit) == (event.code > 0)) continue;
            }
            const auto client = wl_resource_get_client(surface);
            const auto serial = wl_display_next_serial(display);
            const auto px = wl_fixed_from_double(std::clamp(x, 0.0, target->pixels.width - 1.0));
            const auto py = wl_fixed_from_double(std::clamp(y, 0.0, target->pixels.height - 1.0));
            const bool focusChanged = pointerFocus != target;
            const bool moved = px != pointerX || py != pointerY;
            size_t recipients = 0;
            for (auto *pointer : pointers) {
                const auto recipient = wl_resource_get_client(pointer);
                if (focusChanged && pointerFocus && wl_resource_get_client(pointerFocus->resource) == recipient) {
                    wl_pointer_send_leave(pointer, serial, pointerFocus->resource);
                    if (recipient != client && wl_resource_get_version(pointer) >= WL_POINTER_FRAME_SINCE_VERSION)
                        wl_pointer_send_frame(pointer);
                }
                if (recipient != client) continue;
                ++recipients;
                if (focusChanged) {
                    wl_pointer_send_enter(pointer, serial, surface, px, py);
                } else if (moved) {
                    // A stationary release must not become an AppKit drag.
                    wl_pointer_send_motion(pointer, stamp, px, py);
                }
                if (event.code) {
                    const auto button = static_cast<uint32_t>(event.code > 0 ? event.code : -event.code);
                    wl_pointer_send_button(pointer, serial, stamp, button,
                        event.code > 0 ? WL_POINTER_BUTTON_STATE_PRESSED : WL_POINTER_BUTTON_STATE_RELEASED);
                }
                const auto version = wl_resource_get_version(pointer);
                if (event.control == WaylandControl::Scroll) {
                    if (version >= WL_POINTER_AXIS_SOURCE_SINCE_VERSION)
                        wl_pointer_send_axis_source(pointer, event.wheel ? WL_POINTER_AXIS_SOURCE_WHEEL :
                                                                         WL_POINTER_AXIS_SOURCE_FINGER);
                    if (event.scrollX)
                        wl_pointer_send_axis(pointer, stamp, WL_POINTER_AXIS_HORIZONTAL_SCROLL,
                                             wl_fixed_from_double(event.scrollX));
                    if (event.scrollY)
                        wl_pointer_send_axis(pointer, stamp, WL_POINTER_AXIS_VERTICAL_SCROLL,
                                             wl_fixed_from_double(event.scrollY));
                    if (event.scrollEnd && !event.wheel && version >= WL_POINTER_AXIS_STOP_SINCE_VERSION) {
                        wl_pointer_send_axis_stop(pointer, stamp, WL_POINTER_AXIS_HORIZONTAL_SCROLL);
                        wl_pointer_send_axis_stop(pointer, stamp, WL_POINTER_AXIS_VERTICAL_SCROLL);
                    }
                }
                if (version >= WL_POINTER_FRAME_SINCE_VERSION) wl_pointer_send_frame(pointer);
            }
            if (event.code) dprintf(report,
                "Wayland input: button=%d surface=%u point=%.1f,%.1f pointers=%zu sent_ms=%u host_queue_ms=%u\n",
                event.code, wl_resource_get_id(surface), x, y, recipients, stamp,
                event.queuedMs ? stamp - event.queuedMs : 0);
            pointerFocus = target;
            pointerX = px;
            pointerY = py;
            if (event.code > 0 && recipients) {
                pointerButtons |= buttonBit;
                pointerGrab = target;
                if (event.code == 0x110) pointerPressSerial = serial;
            } else if (event.code < 0) {
                pointerButtons &= ~buttonBit;
                if (event.code == -0x110) {
                    movingWindow = nullptr;
                    pointerPressSerial = 0;
                }
                if (!pointerButtons) pointerGrab = nullptr;
            }
        }
    }

    void SendOutputMode(wl_resource *resource, int previousWidth = 0, int previousHeight = 0) const {
        int32_t width = OUTPUT_WIDTH, height = OUTPUT_HEIGHT;
        uint32_t refresh = 60;
        if (desktop) {
            DesktopSize(width, height);
            height = DesktopWorkHeight();
        } else {
            OH_NativeDisplayManager_GetDefaultDisplayWidth(&width);
            OH_NativeDisplayManager_GetDefaultDisplayHeight(&height);
        }
        OH_NativeDisplayManager_GetDefaultDisplayRefreshRate(&refresh);
        const uint32_t refreshMillihertz = std::clamp(refresh, 1u, 1000u) * 1000;
        if (previousWidth && previousHeight)
            wl_output_send_mode(resource, 0, previousWidth, previousHeight, refreshMillihertz);
        wl_output_send_mode(resource, WL_OUTPUT_MODE_CURRENT | WL_OUTPUT_MODE_PREFERRED,
                            std::clamp(width, 1, MAX_FRAME_SIZE), std::clamp(height, 1, MAX_FRAME_SIZE),
                            refreshMillihertz);
        if (wl_resource_get_version(resource) >= 2) {
            wl_output_send_scale(resource, 1);
            wl_output_send_done(resource);
        }
    }

    static void BindOutput(wl_client *client, void *data, uint32_t version, uint32_t id) {
        auto *resource = Create(client, &wl_output_interface, version, id);
        if (!resource) return;
        auto *state = static_cast<State *>(data);
        state->outputs.push_back(resource);
        wl_resource_set_implementation(resource, nullptr, state, [](wl_resource *output) {
            auto *owner = static_cast<State *>(wl_resource_get_user_data(output));
            std::erase(owner->outputs, output);
        });
        wl_output_send_geometry(resource, 0, 0, 260, 160, WL_OUTPUT_SUBPIXEL_UNKNOWN,
                                "HSM", state->desktop ? "Desktop" : "Probe display", WL_OUTPUT_TRANSFORM_NORMAL);
        state->SendOutputMode(resource);
    }

    static void BindCompositor(wl_client *client, void *data, uint32_t version, uint32_t id) {
        static const struct wl_compositor_interface impl {CreateSurface, CreateRegion};
        auto *resource = Create(client, &wl_compositor_interface, version, id);
        if (resource) wl_resource_set_implementation(resource, &impl, data, nullptr);
    }

    static void PlaceSubsurface(wl_resource *resource, wl_resource *reference, bool above) {
        auto *surface = static_cast<Surface *>(wl_resource_get_user_data(resource));
        if (!surface || !surface->parent) return;
        auto *sibling = static_cast<Surface *>(wl_resource_get_user_data(reference));
        if (!sibling || sibling == surface ||
            (sibling != surface->parent && sibling->parent != surface->parent)) {
            wl_resource_post_error(resource, WL_SUBSURFACE_ERROR_BAD_SURFACE, "invalid stacking reference");
            return;
        }
        auto &stacking = surface->parent->pendingStacking;
        stacking.erase(std::find(stacking.begin(), stacking.end(), surface));
        auto position = std::find(stacking.begin(), stacking.end(), sibling);
        stacking.insert(above ? position + 1 : position, surface);
    }

    static void BindSubcompositor(wl_client *client, void *data, uint32_t version, uint32_t id) {
        static const struct wl_subsurface_interface subsurfaceImpl {
            Destroy,
            [](wl_client *, wl_resource *resource, int32_t x, int32_t y) {
                if (auto *surface = static_cast<Surface *>(wl_resource_get_user_data(resource))) {
                    surface->pendingX = x;
                    surface->pendingY = y;
                }
            },
            [](wl_client *, wl_resource *resource, wl_resource *sibling) {
                PlaceSubsurface(resource, sibling, true);
            },
            [](wl_client *, wl_resource *resource, wl_resource *sibling) {
                PlaceSubsurface(resource, sibling, false);
            },
            [](wl_client *, wl_resource *resource) {
                if (auto *surface = static_cast<Surface *>(wl_resource_get_user_data(resource)))
                    surface->synchronized = true;
            },
            [](wl_client *, wl_resource *resource) {
                auto *surface = static_cast<Surface *>(wl_resource_get_user_data(resource));
                if (!surface) return;
                surface->synchronized = false;
                if (surface->hasCachedCommit && !surface->IsSynchronized()) {
                    surface->hasCachedCommit = false;
                    surface->ApplyCommit(false);
                }
            },
        };
        static const struct wl_subcompositor_interface impl {
            Destroy,
            [](wl_client *client, wl_resource *resource, uint32_t id, wl_resource *child, wl_resource *parent) {
                auto *surface = static_cast<Surface *>(wl_resource_get_user_data(child));
                auto *container = static_cast<Surface *>(wl_resource_get_user_data(parent));
                if (surface->hasShellRole || surface->subsurface) {
                    wl_resource_post_error(resource, WL_SUBCOMPOSITOR_ERROR_BAD_SURFACE, "surface already has a live role");
                    return;
                }
                for (auto *ancestor = container; ancestor; ancestor = ancestor->parent) {
                    if (ancestor == surface) {
                        wl_resource_post_error(resource, WL_SUBCOMPOSITOR_ERROR_BAD_SURFACE, "subsurface cycle");
                        return;
                    }
                }
                auto *role = Create(client, &wl_subsurface_interface, 1, id);
                if (!role) return;
                surface->subsurface = role;
                surface->hasSubsurfaceRole = true;
                surface->parent = container;
                surface->synchronized = true;
                surface->x = surface->pendingX = 0;
                surface->y = surface->pendingY = 0;
                container->pendingStacking.push_back(surface);
                dprintf(surface->owner->report, "HSM render: Wayland subsurface created\n");
                wl_resource_set_implementation(role, &subsurfaceImpl, surface, [](wl_resource *resource) {
                    if (auto *surface = static_cast<Surface *>(wl_resource_get_user_data(resource))) {
                        surface->subsurface = nullptr;
                        surface->Detach();
                    }
                });
            },
        };
        auto *resource = Create(client, &wl_subcompositor_interface, version, id);
        if (resource) wl_resource_set_implementation(resource, &impl, data, nullptr);
    }

    static void CreateSurface(wl_client *client, wl_resource *parent, uint32_t id) {
        static const struct wl_surface_interface impl {
            Destroy,
            [](wl_client *, wl_resource *resource, wl_resource *buffer, int32_t, int32_t) {
                auto *surface = static_cast<Surface *>(wl_resource_get_user_data(resource));
                surface->attachmentPending = true;
                surface->SetBuffer(buffer);
            },
            [](wl_client *, wl_resource *resource, int32_t, int32_t, int32_t, int32_t) {
                static_cast<Surface *>(wl_resource_get_user_data(resource))->surfaceDamaged = true;
            },
            [](wl_client *client, wl_resource *resource, uint32_t id) {
                auto *surface = static_cast<Surface *>(wl_resource_get_user_data(resource));
                auto *callback = Create(client, &wl_callback_interface, 1, id);
                if (callback) {
                    wl_resource_set_implementation(callback, nullptr, nullptr, [](wl_resource *resource) {
                        wl_list_remove(wl_resource_get_link(resource));
                    });
                    wl_list_insert(surface->callbacks.prev, wl_resource_get_link(callback));
                }
            },
            [](wl_client *, wl_resource *, wl_resource *) {},
            [](wl_client *, wl_resource *resource, wl_resource *region) {
                auto *surface = static_cast<Surface *>(wl_resource_get_user_data(resource));
                surface->pendingInput = region ? *static_cast<InputRegion *>(wl_resource_get_user_data(region)) :
                                                 InputRegion {};
                surface->inputChanged = true;
            },
            [](wl_client *, wl_resource *resource) {
                static_cast<Surface *>(wl_resource_get_user_data(resource))->Commit();
            },
            [](wl_client *, wl_resource *, int32_t) {},
            [](wl_client *, wl_resource *, int32_t) {},
            [](wl_client *, wl_resource *resource, int32_t x, int32_t y, int32_t width, int32_t height) {
                static_cast<Surface *>(wl_resource_get_user_data(resource))->DamageBuffer(x, y, width, height);
            },
            nullptr,
        };
        auto *resource = Create(client, &wl_surface_interface, wl_resource_get_version(parent), id);
        if (!resource) return;
        auto *surface = new (std::nothrow) Surface(static_cast<State *>(wl_resource_get_user_data(parent)), resource);
        if (!surface) {
            wl_resource_destroy(resource);
            wl_client_post_no_memory(client);
            return;
        }
        wl_resource_set_implementation(resource, &impl, surface, [](wl_resource *resource) {
            delete static_cast<Surface *>(wl_resource_get_user_data(resource));
        });
    }

    static void CreateRegion(wl_client *client, wl_resource *, uint32_t id) {
        static const struct wl_region_interface impl {
            Destroy,
            [](wl_client *, wl_resource *resource, int32_t x, int32_t y, int32_t width, int32_t height) {
                auto *region = static_cast<InputRegion *>(wl_resource_get_user_data(resource));
                region->rectangles.push_back({x, y, width, height, true});
            },
            [](wl_client *, wl_resource *resource, int32_t x, int32_t y, int32_t width, int32_t height) {
                auto *region = static_cast<InputRegion *>(wl_resource_get_user_data(resource));
                region->rectangles.push_back({x, y, width, height, false});
            },
        };
        auto *resource = Create(client, &wl_region_interface, 1, id);
        if (!resource) return;
        auto *region = new (std::nothrow) InputRegion {{}, false};
        if (!region) {
            wl_resource_destroy(resource);
            wl_client_post_no_memory(client);
            return;
        }
        wl_resource_set_implementation(resource, &impl, region, [](wl_resource *object) {
            delete static_cast<InputRegion *>(wl_resource_get_user_data(object));
        });
    }

    struct PopupPositioner {
        int32_t width = 0, height = 0;
        int32_t x = 0, y = 0, anchorWidth = 0, anchorHeight = 0;
        int32_t offsetX = 0, offsetY = 0;
        uint32_t anchor = 0, gravity = 0, adjustment = 0;
    };

    static void CreatePositioner(wl_client *client, wl_resource *, uint32_t id) {
        static const struct xdg_positioner_interface impl {
            Destroy,
            [](wl_client *, wl_resource *resource, int32_t width, int32_t height) {
                if (width <= 0 || height <= 0 || width > MAX_FRAME_SIZE || height > MAX_FRAME_SIZE) {
                    wl_resource_post_error(resource, XDG_POSITIONER_ERROR_INVALID_INPUT, "invalid popup size");
                    return;
                }
                auto *positioner = static_cast<PopupPositioner *>(wl_resource_get_user_data(resource));
                positioner->width = width;
                positioner->height = height;
            },
            [](wl_client *, wl_resource *resource, int32_t x, int32_t y, int32_t width, int32_t height) {
                if (width <= 0 || height <= 0) {
                    wl_resource_post_error(resource, XDG_POSITIONER_ERROR_INVALID_INPUT, "invalid popup anchor rectangle");
                    return;
                }
                auto *positioner = static_cast<PopupPositioner *>(wl_resource_get_user_data(resource));
                positioner->x = x;
                positioner->y = y;
                positioner->anchorWidth = width;
                positioner->anchorHeight = height;
            },
            [](wl_client *, wl_resource *resource, uint32_t value) {
                static_cast<PopupPositioner *>(wl_resource_get_user_data(resource))->anchor = value;
            },
            [](wl_client *, wl_resource *resource, uint32_t value) {
                static_cast<PopupPositioner *>(wl_resource_get_user_data(resource))->gravity = value;
            },
            [](wl_client *, wl_resource *resource, uint32_t value) {
                static_cast<PopupPositioner *>(wl_resource_get_user_data(resource))->adjustment = value;
            },
            [](wl_client *, wl_resource *resource, int32_t x, int32_t y) {
                auto *positioner = static_cast<PopupPositioner *>(wl_resource_get_user_data(resource));
                positioner->offsetX = x;
                positioner->offsetY = y;
            },
            nullptr, nullptr, nullptr
        };
        auto *resource = Create(client, &xdg_positioner_interface, 1, id);
        if (!resource) return;
        auto *positioner = new (std::nothrow) PopupPositioner;
        if (!positioner) {
            wl_resource_destroy(resource);
            wl_client_post_no_memory(client);
            return;
        }
        wl_resource_set_implementation(resource, &impl, positioner, [](wl_resource *object) {
            delete static_cast<PopupPositioner *>(wl_resource_get_user_data(object));
        });
    }

    static void CreatePopup(wl_client *client, wl_resource *shell, uint32_t id, wl_resource *parentShell,
                            wl_resource *positionerResource) {
        static const struct xdg_popup_interface impl {
            Destroy,
            [](wl_client *, wl_resource *resource, wl_resource *, uint32_t) {
                auto *surface = static_cast<Surface *>(wl_resource_get_user_data(resource));
                if (surface) surface->popupGrabbed = true;
            },
            nullptr
        };
        auto *surface = static_cast<Surface *>(wl_resource_get_user_data(shell));
        auto *parent = parentShell ? static_cast<Surface *>(wl_resource_get_user_data(parentShell)) : nullptr;
        const auto *positioner = static_cast<PopupPositioner *>(wl_resource_get_user_data(positionerResource));
        if (!surface || surface->toplevel || surface->popup || !parent ||
            (!parent->toplevel && !parent->popup) || InWindowGroup(parent, surface) ||
            !positioner || !positioner->width || !positioner->anchorWidth ||
            positioner->anchor > XDG_POSITIONER_ANCHOR_BOTTOM_RIGHT ||
            positioner->gravity > XDG_POSITIONER_GRAVITY_BOTTOM_RIGHT) {
            wl_resource_post_error(shell, XDG_SURFACE_ERROR_NOT_CONSTRUCTED, "invalid popup parent or positioner");
            return;
        }
        auto *resource = Create(client, &xdg_popup_interface, 1, id);
        if (!resource) return;
        // The anchor and gravity enums share the same nine positions.
        constexpr int horizontal[] {0, 0, 0, -1, 1, -1, -1, 1, 1};
        constexpr int vertical[] {0, -1, 1, 0, 0, -1, 1, -1, 1};
        int frameWidth, frameHeight, parentX, parentY;
        surface->owner->FrameSize(frameWidth, frameHeight);
        WindowOrigin(parent, frameWidth, frameHeight, parentX, parentY);
        const auto coordinate = [](int rect, int rectSize, int offset, int size, int anchor, int gravity,
                                   int parentOrigin, int frameSize, bool flip, bool slide) {
            const auto position = [&](int a, int g) {
                return int64_t{rect} + int64_t{rectSize} * (a + 1) / 2 + offset - size * (1 - g) / 2;
            };
            auto value = position(anchor, gravity);
            const int lower = -parentOrigin, upper = std::max(0, frameSize - size) - parentOrigin;
            if (value < lower || value > upper) {
                const auto flipped = position(-anchor, -gravity);
                if (flip && flipped >= lower && flipped <= upper) value = flipped;
                else if (slide) value = std::clamp<int64_t>(value, lower, upper);
            }
            return static_cast<int>(std::clamp<int64_t>(value, -MAX_FRAME_SIZE, MAX_FRAME_SIZE));
        };
        const auto flags = positioner->adjustment;
        surface->popupX = coordinate(positioner->x, positioner->anchorWidth, positioner->offsetX, positioner->width,
            horizontal[positioner->anchor], horizontal[positioner->gravity], parentX, frameWidth,
            flags & XDG_POSITIONER_CONSTRAINT_ADJUSTMENT_FLIP_X, flags & XDG_POSITIONER_CONSTRAINT_ADJUSTMENT_SLIDE_X);
        surface->popupY = coordinate(positioner->y, positioner->anchorHeight, positioner->offsetY, positioner->height,
            vertical[positioner->anchor], vertical[positioner->gravity], parentY, frameHeight,
            flags & XDG_POSITIONER_CONSTRAINT_ADJUSTMENT_FLIP_Y, flags & XDG_POSITIONER_CONSTRAINT_ADJUSTMENT_SLIDE_Y);
        surface->popupWidth = positioner->width;
        surface->popupHeight = positioner->height;
        surface->popup = resource;
        surface->SetToplevelParent(parent);
        wl_resource_set_implementation(resource, &impl, surface, [](wl_resource *resource) {
            auto *surface = static_cast<Surface *>(wl_resource_get_user_data(resource));
            if (!surface) return;
            surface->owner->Unmap(surface);
            surface->SetToplevelParent(nullptr);
            surface->popup = nullptr;
            surface->popupGrabbed = false;
        });
    }

    static void BindShell(wl_client *client, void *, uint32_t version, uint32_t id) {
        static const struct xdg_wm_base_interface impl {
            Destroy,
            CreatePositioner,
            CreateShellSurface,
            [](wl_client *, wl_resource *, uint32_t) {},
        };
        auto *resource = Create(client, &xdg_wm_base_interface, version, id);
        if (resource) wl_resource_set_implementation(resource, &impl, nullptr, nullptr);
    }

    static void CreateShellSurface(wl_client *client, wl_resource *base, uint32_t id, wl_resource *window) {
        static const struct xdg_surface_interface impl {
            Destroy, CreateToplevel, CreatePopup,
            [](wl_client *, wl_resource *, int32_t, int32_t, int32_t, int32_t) {},
            [](wl_client *, wl_resource *resource, uint32_t serial) {
                auto *surface = static_cast<Surface *>(wl_resource_get_user_data(resource));
                if (surface && serial && serial == surface->configure) surface->acknowledged = true;
            },
        };
        auto *surface = static_cast<Surface *>(wl_resource_get_user_data(window));
        if (surface->shell || surface->hasSubsurfaceRole) {
            wl_resource_post_error(base, XDG_WM_BASE_ERROR_ROLE, "surface already has a role");
            return;
        }
        auto *resource = Create(client, &xdg_surface_interface, 1, id);
        if (!resource) return;
        surface->shell = resource;
        surface->hasShellRole = true;
        surface->configure = 0;
        surface->acknowledged = false;
        wl_resource_set_implementation(resource, &impl, surface, [](wl_resource *resource) {
            auto *surface = static_cast<Surface *>(wl_resource_get_user_data(resource));
            if (surface) surface->shell = nullptr;
        });
    }

    static void CreateToplevel(wl_client *client, wl_resource *shell, uint32_t id) {
        static const struct xdg_toplevel_interface impl {
            Destroy,
            [](wl_client *, wl_resource *resource, wl_resource *parent) {
                auto *surface = static_cast<Surface *>(wl_resource_get_user_data(resource));
                auto *owner = parent ? static_cast<Surface *>(wl_resource_get_user_data(parent)) : nullptr;
                if (!surface) return;
                if ((parent && !owner) || (owner && InWindowGroup(owner, surface))) {
                    wl_resource_post_error(resource, XDG_TOPLEVEL_ERROR_INVALID_PARENT, "invalid toplevel parent");
                    return;
                }
                surface->SetToplevelParent(owner);
                auto &windows = surface->owner->mapped;
                const auto window = std::find(windows.begin(), windows.end(), surface);
                const auto parentWindow = std::find(windows.begin(), windows.end(), owner);
                if (window != windows.end() && parentWindow != windows.end() && window < parentWindow) {
                    std::rotate(window, window + 1, parentWindow + 1);
                }
                surface->owner->framePending = true;
                if (owner) {
                    dprintf(surface->owner->report, "Wayland: transient surface=%u parent=%u\n",
                            wl_resource_get_id(surface->resource), wl_resource_get_id(owner->resource));
                }
                surface->owner->Damage(surface);
            },
            [](wl_client *, wl_resource *, const char *) {},
            [](wl_client *, wl_resource *resource, const char *appId) {
                if (auto *surface = static_cast<Surface *>(wl_resource_get_user_data(resource))) {
                    surface->appId.assign(appId, strnlen(appId, 256));
                }
            },
            [](wl_client *, wl_resource *, wl_resource *, uint32_t, int32_t, int32_t) {},
            [](wl_client *client, wl_resource *resource, wl_resource *seat, uint32_t serial) {
                auto *surface = static_cast<Surface *>(wl_resource_get_user_data(resource));
                if (!surface || surface->maximized || surface->fullscreen) return;
                auto &state = *surface->owner;
                if (!state.desktop || surface != state.pointerGrab || !(state.pointerButtons & 1) ||
                    serial != state.pointerPressSerial || wl_resource_get_client(seat) != client ||
                    wl_resource_get_user_data(seat) != &state) return;
                int width, height, left, top;
                state.FrameSize(width, height);
                WindowOrigin(surface, width, height, left, top);
                state.movingWindow = surface;
                state.moveOffsetX = state.desktopPointerX - left;
                state.moveOffsetY = state.desktopPointerY - top;
            },
            [](wl_client *, wl_resource *, wl_resource *, uint32_t, uint32_t) {},
            [](wl_client *, wl_resource *resource, int32_t width, int32_t height) {
                if (auto *surface = static_cast<Surface *>(wl_resource_get_user_data(resource))) {
                    surface->maxWidth = std::clamp(width, 0, MAX_FRAME_SIZE);
                    surface->maxHeight = std::clamp(height, 0, MAX_FRAME_SIZE);
                }
            },
            [](wl_client *, wl_resource *resource, int32_t width, int32_t height) {
                if (auto *surface = static_cast<Surface *>(wl_resource_get_user_data(resource))) {
                    surface->minWidth = std::clamp(width, 0, MAX_FRAME_SIZE);
                    surface->minHeight = std::clamp(height, 0, MAX_FRAME_SIZE);
                }
            },
            [](wl_client *, wl_resource *resource) {
                if (auto *surface = static_cast<Surface *>(wl_resource_get_user_data(resource))) {
                    surface->SetMaximized(true);
                    if (surface == surface->owner->visible)
                        surface->owner->SendWindowEvent(GuestWindowAction::ToggleSize);
                }
            },
            [](wl_client *, wl_resource *resource) {
                if (auto *surface = static_cast<Surface *>(wl_resource_get_user_data(resource))) {
                    surface->SetMaximized(false);
                    if (surface == surface->owner->visible)
                        surface->owner->SendWindowEvent(GuestWindowAction::ToggleSize);
                }
            },
            [](wl_client *, wl_resource *resource, wl_resource *) {
                if (auto *surface = static_cast<Surface *>(wl_resource_get_user_data(resource))) {
                    if (surface->owner->desktop) {
                        if (!surface->toplevelParent) surface->SetFullscreen(true);
                    } else {
                        surface->SetMaximized(true);
                        if (surface == surface->owner->visible)
                            surface->owner->SendWindowEvent(GuestWindowAction::ToggleSize);
                    }
                }
            },
            [](wl_client *, wl_resource *resource) {
                if (auto *surface = static_cast<Surface *>(wl_resource_get_user_data(resource))) {
                    if (surface->owner->desktop) {
                        surface->SetFullscreen(false);
                    } else {
                        surface->SetMaximized(false);
                        if (surface == surface->owner->visible)
                            surface->owner->SendWindowEvent(GuestWindowAction::ToggleSize);
                    }
                }
            },
            [](wl_client *, wl_resource *resource) {
                if (auto *surface = static_cast<Surface *>(wl_resource_get_user_data(resource)))
                    surface->owner->Minimize(surface);
            },
        };
        auto *surface = static_cast<Surface *>(wl_resource_get_user_data(shell));
        if (!surface || surface->toplevel || surface->popup) {
            wl_resource_post_error(shell, XDG_SURFACE_ERROR_ALREADY_CONSTRUCTED, "cannot create toplevel");
            return;
        }
        auto *resource = Create(client, &xdg_toplevel_interface, 1, id);
        if (!resource) return;
        surface->toplevel = resource;
        wl_resource_set_implementation(resource, &impl, surface, [](wl_resource *resource) {
            auto *surface = static_cast<Surface *>(wl_resource_get_user_data(resource));
            if (surface) {
                surface->owner->Unmap(surface);
                surface->toplevel = nullptr;
            }
        });
    }
};

struct WaylandFramePresenter::State {
    OHNativeWindow *window = nullptr;
    uint64_t surface = 0;
    void *mapping = MAP_FAILED;
    size_t size = 0;
    ~State() {
        if (window) OH_NativeWindow_DestroyNativeWindow(window);
        if (mapping != MAP_FAILED) munmap(mapping, size);
    }
};

const char *WaylandFramePresenter::Present(int frameFd, uint64_t surfaceId, uint64_t &sequence,
                                    WaylandFrameTiming *timing) {
    if (flock(frameFd, LOCK_SH | LOCK_NB)) return nullptr;
    const auto unlock = [&](const char *result) {
        flock(frameFd, LOCK_UN);
        return result;
    };
    FrameHeader header {};
    const ssize_t count = pread(frameFd, &header, sizeof(header), 0);
    if (!count || (count == sizeof(header) && header.sequence <= sequence)) return unlock(nullptr);
    struct stat info {};
    if (count != sizeof(header) || fstat(frameFd, &info) ||
        header.width <= 0 || header.height <= 0 ||
        header.width > MAX_FRAME_SIZE || header.height > MAX_FRAME_SIZE) return unlock("read shared frame header");
    const size_t size = sizeof(header) + static_cast<size_t>(header.width) * 4 * header.height;
    if (info.st_size != static_cast<off_t>(size)) return unlock("shared frame size");
    const auto submitStart = timing ? MonotonicNs() : 0;
    if (timing) {
        *timing = {};
        timing->readyNs = header.readyNs;
        timing->publishUs = header.publishUs;
        timing->queueUs = header.readyNs ? (submitStart - header.readyNs) / 1000 : 0;
    }
    if (!state_) state_ = std::make_unique<State>();
    auto &state = *state_;
    if (state.mapping == MAP_FAILED || size != state.size) {
        if (state.mapping != MAP_FAILED) munmap(state.mapping, state.size);
        state.mapping = mmap(nullptr, size, PROT_READ, MAP_SHARED, frameFd, 0);
        state.size = size;
        if (state.mapping == MAP_FAILED) return unlock("map shared frame");
    }
    if (state.window && state.surface != surfaceId) {
        OH_NativeWindow_DestroyNativeWindow(state.window);
        state.window = nullptr;
    }
    state.surface = surfaceId;
    const char *failure = "open XComponent surface";
    if (state.window || (!OH_NativeWindow_CreateNativeWindowFromSurfaceId(surfaceId, &state.window) && state.window)) {
        failure = PresentFrame(state.window, static_cast<unsigned char *>(state.mapping) + sizeof(header),
                               header.width, header.height, header.width * 4, timing);
        if (!failure && timing) {
            timing->submitNs = MonotonicNs();
            timing->submitUs = (timing->submitNs - submitStart) / 1000;
        }
        if (failure) {
            OH_NativeWindow_DestroyNativeWindow(state.window);
            state.window = nullptr;
        }
    }
    if (!failure) sequence = header.sequence;
    return unlock(failure);
}
#else
struct WaylandProbe::State {
    bool ready = false;
    bool frame = false;
    bool colorBars = false;
    bool stopRequested = false;
    State(const char *, int report, int, int, const char *, int, bool, uint64_t, bool, bool, bool) {
        dprintf(report, "Wayland: probe libraries not built into this HAP\n");
    }
};
struct WaylandFramePresenter::State {};
const char *WaylandFramePresenter::Present(int, uint64_t, uint64_t &, WaylandFrameTiming *) {
    return "Wayland probe not in build";
}
#endif

WaylandFramePresenter::WaylandFramePresenter() = default;
WaylandFramePresenter::~WaylandFramePresenter() = default;

WaylandProbe::WaylandProbe(const char *socket, int report, int frameFd, int inputFd, const char *keymap,
                           int frameReady, bool desktop, uint64_t surfaceId, bool forceCpu, bool traceChildPixels,
                           bool observeColorBars)
    : state_(std::make_unique<State>(socket, report, frameFd, inputFd, keymap, frameReady, desktop,
                                     surfaceId, forceCpu, traceChildPixels, observeColorBars)) {}
WaylandProbe::~WaylandProbe() = default;
bool WaylandProbe::ConnectClient(int fd) {
    return state_->ready && wl_client_create(state_->display, fd) != nullptr;
}
WaylandProbe::operator bool() const { return state_->ready; }
bool WaylandProbe::HasFrame() const { return state_->frame; }
bool WaylandProbe::HasColorBars() const { return state_->colorBars; }
bool WaylandProbe::StopRequested() const { return state_->stopRequested; }
std::string WaylandProbe::ActiveApplication() const {
    const auto *root = State::MappedRoot(state_->visible);
    if (!root || !state_->Presents(root)) return {};
    return root->appId;
}

std::vector<FullscreenWindow> WaylandProbe::FullscreenWindows() const {
    std::vector<FullscreenWindow> windows;
    for (const auto *surface : state_->mapped) {
        if (!surface->toplevel || surface->minimized || !surface->fullscreen || State::MappedRoot(surface) != surface) continue;
        windows.push_back({surface->token, surface->appId});
    }
    return windows;
}

void WaylandProbe::Dispatch() {
#ifdef HSM_WAYLAND_PROBE
    if (state_->ready) {
        wl_event_loop_dispatch(wl_display_get_event_loop(state_->display), 0);
        state_->DispatchInput();
        wl_display_flush_clients(state_->display);
        state_->PublishFrame();
    }
#endif
}

void WaylandProbe::WaitForEvents(int timeoutMs) const {
#ifdef HSM_WAYLAND_PROBE
    if (state_->ready) {
        pollfd descriptors[] {
            {wl_event_loop_get_fd(wl_display_get_event_loop(state_->display)), POLLIN, 0},
            {state_->inputFd, POLLIN, 0},
        };
        poll(descriptors, 2, timeoutMs);
        return;
    }
#endif
    usleep(timeoutMs * 1000);
}

int WaylandProbe::EventFd() const {
#ifdef HSM_WAYLAND_PROBE
    if (state_->ready) return wl_event_loop_get_fd(wl_display_get_event_loop(state_->display));
#endif
    return -1;
}

uint64_t WaylandProbe::SubmittedFrames() const {
#ifdef HSM_WAYLAND_PROBE
    return state_->frameSequence;
#else
    return 0;
#endif
}
