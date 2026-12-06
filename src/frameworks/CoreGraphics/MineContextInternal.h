/* SPDX-License-Identifier: MIT -- private CoreGraphics/CoreText path interop. */
#pragma once
#include <CoreGraphics/CGContext.h>
#ifdef __cplusplus
extern "C" {
#endif
/* Uses the existing context text matrix/CTM/state; path is glyph ink at line origin.
 * Does not mutate any caller current path. Borrowed color, NULL uses context ink. */
void mine_cgcontext_draw_text_path(CGContextRef,CGPathRef,CGColorRef);
void mine_cgcontext_draw_styled_text_path(CGContextRef,CGPathRef,CGColorRef,CGColorRef,CGFloat);
CGRect mine_cgcontext_text_path_bounds(CGContextRef,CGPathRef);
CGRect mine_cgcontext_stroked_text_path_bounds(CGContextRef,CGPathRef,CGFloat);
/* Associated-alpha 0xAARRGGBB, with coverage supplied independently. */
void mine_cgcontext_draw_projective_image(CGContextRef, CGRect, CGImageRef, const double *forward);
uint32_t mine_cg_blend_pixels(uint32_t source, uint32_t backdrop, CGBlendMode, uint8_t coverage);
CGFloat mine_cgcontext_alpha(CGContextRef);
bool mine_cgcontext_has_layer(CGContextRef);
// Used by AppKit's temporary Quartz port during a GPU drawing pass.
typedef void (*MineCGBitmapAccess)(void *owner, const char *operation);
typedef bool (*MineCGSolidRectangle)(void *owner, CGRect deviceRect, uint32_t argb);
void mine_cgcontext_set_drawing_callbacks(CGContextRef, MineCGBitmapAccess, MineCGSolidRectangle, void *owner);
#ifdef __cplusplus
}
#endif
