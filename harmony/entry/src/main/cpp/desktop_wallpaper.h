#pragma once

#include <algorithm>
#include <cmath>
#include <cstdint>
#include <vector>

// macOS Sonoma / Sequoia-inspired layered twilight silk horizon wallpaper.
inline void DrawDesktopWallpaper(std::vector<uint32_t> &pixels, int width, int height)
{
    pixels.resize(static_cast<size_t>(width) * height);
    const auto smooth = [](float edge0, float edge1, float x) {
        const float t = std::clamp((x - edge0) / (edge1 - edge0), 0.0f, 1.0f);
        return t * t * (3.0f - 2.0f * t);
    };
    const auto channel = [](float value) {
        return static_cast<uint32_t>(std::clamp(value, 0.0f, 255.0f) + 0.5f);
    };

    for (int y = 0; y < height; ++y) {
        const float v = static_cast<float>(y) / std::max(1, height);
        for (int x = 0; x < width; ++x) {
            const float u = static_cast<float>(x) / std::max(1, width);

            // Base atmospheric macOS twilight-to-ocean vertical gradient
            float r = 18.0f + 16.0f * (1.0f - v) + 22.0f * v * v;
            float g = 34.0f + 46.0f * (1.0f - v) * (0.4f + 0.6f * u) + 18.0f * v;
            float b = 68.0f + 68.0f * (1.0f - v) + 34.0f * (1.0f - u) * v;

            // Three flowing silk ribbon ridges (inspired by macOS Big Sur / Sonoma curves)
            const float s1 = std::sin(u * 3.14159f * 1.15f + 0.35f);
            const float s2 = std::sin(u * 3.14159f * 1.45f - 0.55f);
            const float ridge1 = 0.34f + 0.16f * s1 - 0.12f * u;
            const float ridge2 = 0.56f + 0.14f * s2 + 0.06f * u;
            const float ridge3 = 0.77f - 0.13f * s1 + 0.08f * (1.0f - u);

            const float band1 = smooth(ridge1 - 0.20f, ridge1 + 0.06f, v) * (1.0f - smooth(ridge2 - 0.08f, ridge2 + 0.16f, v));
            const float band2 = smooth(ridge2 - 0.16f, ridge2 + 0.05f, v) * (1.0f - smooth(ridge3 - 0.06f, ridge3 + 0.14f, v));
            const float band3 = smooth(ridge3 - 0.14f, ridge3 + 0.08f, v);

            // Luminous crest highlights along the silk curves
            const float crest1 = std::exp(-std::pow((v - ridge1) / 0.048f, 2.0f)) * (0.45f + 0.55f * u);
            const float crest2 = std::exp(-std::pow((v - ridge2) / 0.055f, 2.0f)) * (0.35f + 0.65f * (1.0f - u));
            const float crest3 = std::exp(-std::pow((v - ridge3) / 0.065f, 2.0f)) * (0.40f + 0.60f * u);

            // Soft aurora teal & cobalt glow
            r += band1 * 18.0f + band2 * 36.0f + band3 * 20.0f + crest1 * 48.0f + crest2 * 64.0f + crest3 * 36.0f;
            g += band1 * 62.0f + band2 * 44.0f + band3 * 12.0f + crest1 * 76.0f + crest2 * 52.0f + crest3 * 28.0f;
            b += band1 * 86.0f + band2 * 78.0f + band3 * 52.0f + crest1 * 88.0f + crest2 * 74.0f + crest3 * 62.0f;

            // Subtle warm golden-rose horizon bloom on upper-right / lower-left (Sonoma feel)
            const float warmDx = (u - 0.76f) * 1.45f;
            const float warmDy = (v - 0.28f) * 2.00f;
            const float warmGlow = std::exp(-(warmDx * warmDx + warmDy * warmDy) * 2.2f);
            r += warmGlow * 66.0f;
            g += warmGlow * 34.0f;
            b += warmGlow * 42.0f;

            // Subtle ordered dither to eliminate 8-bit gradient banding
            const float dither = static_cast<float>(((x * 17 + y * 31) & 15) - 7.5f) / 16.0f;
            const auto red = channel(r + dither);
            const auto green = channel(g + dither);
            const auto blue = channel(b + dither);
            pixels[static_cast<size_t>(y) * width + x] = 0xff000000u | (red << 16) | (green << 8) | blue;
        }
    }
}
