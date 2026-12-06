// SPDX-License-Identifier: MIT
#pragma once
#include "../../sdk/include/mine/ui_gpu_abi.h"
#include <cstdint>
#include <EGL/egl.h>
#include <memory>
#include <string>
#include <thread>
#include <vector>
struct mine_gfx_interop_info;
struct mine_gfx_peer_wake;
namespace mine {
// Defined by GL_OES_EGL_image_external, absent from desktop GL core headers.
inline constexpr uint32_t uiExternalTexture = 0x8d65;
// Only for a closed native replay/font interval: the caller has bound the UI
// context and must not switch EGL contexts or invoke guest callbacks inside it.
// Every new scope verifies the real context; only matching get() calls inside
// that interval may reuse the result. This is never a guest/public renderer ABI.
class UIReplayScope {
public:
    enum class ErrorChecks { PerDraw, AtReplayEnd };
    explicit UIReplayScope(uint64_t renderer, ErrorChecks checks = ErrorChecks::PerDraw);
    ~UIReplayScope() noexcept;
    UIReplayScope(const UIReplayScope &) = delete;
    UIReplayScope &operator=(const UIReplayScope &) = delete;
    bool active() const noexcept { return renderer_ != nullptr; }
    bool matches(uint64_t handle, const void *renderer) const noexcept {
        return active() && handle == handle_ && renderer == renderer_ &&
               owner_ == std::this_thread::get_id();
    }
    bool deferDrawErrorCheck(const void *renderer) noexcept;
    bool checkDrawErrors() noexcept;
private:
    void *renderer_ = nullptr;
    uint64_t handle_ = 0;
    std::thread::id owner_;
    UIReplayScope *previous_ = nullptr;
    ErrorChecks errorChecks_;
    bool deferredDrawErrors_ = false;
};
// Exposes _mine_host_ui_gpu_* for guest libSystem wrappers when integrated.
// When surface is provided, EGL releases it when Current unbinds it. A
// failed destroy leaves the renderer registered for the ordinary close path.
int ui_gpu_destroy_renderer(uint64_t handle,EGLDisplay display,EGLSurface surface);
struct UIWindowDamage {
    int left = 0, top = 0, right = 0, bottom = 0;
    bool empty() const { return left >= right || top >= bottom; }
    bool operator==(const UIWindowDamage &) const = default;
};
int ui_gpu_present_window(uint64_t handle, uint32_t width, uint32_t height, bool &directResolve,
                          const UIWindowDamage &repair);
#ifdef __OHOS__
int ui_gpu_readback_region(uint64_t handle, uint32_t *pixels, size_t capacity,
                           const UIWindowDamage &damage);
#endif
uintptr_t ui_gpu_symbol(const std::string &name);
uintptr_t ui_gpu_bridge_symbol(const std::string &name);
struct UIDisplayModifiers {
    uint32_t renderMajor=0,renderMinor=0;
    std::vector<uint64_t> modifiers;
};
const UIDisplayModifiers *ui_gpu_display_modifiers(uint32_t metalFormat);
void ui_gpu_remember_peer(uint64_t,const std::shared_ptr<mine_gfx_peer_wake>&);
bool ui_gpu_is_other_device(uint64_t,const struct mine_gfx_interop_info &,bool &focused);
bool ui_gpu_has_window(uint64_t renderer);
using GlyphSubmission = int (*)(void *, uint64_t, const mine_ui_gpu_state &,
                                 std::vector<mine_ui_gpu_glyph_quad> &&);
int font_draw_gpu(uint64_t renderer, uint64_t base_font, const struct mine_glyph *, uint32_t count,
                  const struct mine_text_target *, uint64_t mask,
                  GlyphSubmission submit = nullptr, void *context = nullptr);
} // namespace mine

// Native-only imported image entry points; Linux descriptors never cross guest ABI.
struct mine_gfx_dmabuf;
struct mine_gfx_interop_info;
extern "C" uint64_t mine_ui_gpu_image_texture(uint64_t,uint32_t,uint32_t,uint32_t,uint32_t,bool);
namespace mine {
bool ui_gpu_dmabuf_draw_is_clipped(uint64_t renderer, const mine_ui_gpu_state *,
                                 const struct mine_ui_gpu_rect *source,
                                 const struct mine_ui_gpu_rect *destination, float alpha);
bool ui_gpu_image_is_clipped(uint64_t renderer, const mine_ui_gpu_state *,
                            const struct mine_ui_gpu_rect *source,
                            const struct mine_ui_gpu_rect *destination, float alpha);
int ui_gpu_draw_dmabuf(uint64_t,const mine_ui_gpu_state *,mine_gfx_dmabuf *,const mine_gfx_interop_info *,
    const struct mine_ui_gpu_rect *,const struct mine_ui_gpu_rect *,float,int,int,uint32_t,int *,char *,size_t);
}
