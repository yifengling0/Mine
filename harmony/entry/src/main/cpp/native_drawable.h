// SPDX-License-Identifier: MIT
#pragma once
#include <cstdint>
#include <string>
#include <string_view>

struct NativeWindow;

namespace mine::ohos {
inline constexpr std::string_view drawableAppIdPrefix = "mine.appkit.gpu.";
inline constexpr std::string_view desktopAppIdPrefix = "mine.appkit.desktop.";
void SetWindowApplicationId(std::string appId);

bool OfferDrawable(std::string_view appId, uint32_t surface, uint64_t generation,
                   uint32_t width, uint32_t height, NativeWindow *window);
bool RevokeDrawable(std::string_view appId, uint32_t surface, uint64_t generation);
bool AttachDrawable(uint32_t surface, uint64_t generation, uint32_t width, uint32_t height,
                    NativeWindow *window);
void DetachDrawable(uint32_t surface, uint64_t generation);
bool HasDrawable(uint32_t surface, uint32_t width, uint32_t height);
bool PresentDrawable(uint32_t surface, uint32_t texture, uint32_t width, uint32_t height);
}
