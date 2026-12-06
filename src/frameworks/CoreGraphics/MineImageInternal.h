// SPDX-License-Identifier: MIT -- private bitmap interop for Mine image frameworks.
#pragma once
#include <CoreGraphics/CGImage.h>
#ifdef __cplusplus
extern "C" {
#endif
// Takes ownership of premultiplied BGRA pixels, including failure paths.
CGImageRef mine_cgimage_from_bitmap(uint32_t *pixels, size_t width, size_t height);
// Set provenance before publishing a newly decoded image.
void mine_cgimage_set_type(CGImageRef image, CFStringRef type);
// Returns owned straight RGBA8 in sRGB for the existing AppKit display bridge.
unsigned char *mine_cgimage_copy_rgba8(CGImageRef image, size_t *length);
// Converts directly to the destination, preserving gamut until that conversion.
unsigned char *mine_cgimage_copy_rgba8_in_space(CGImageRef,CGColorSpaceRef,size_t *);
#ifdef __cplusplus
}
#endif
