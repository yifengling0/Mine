/* SPDX-License-Identifier: MIT */
#pragma once
#include <CoreGraphics/CGDataProvider.h>
#include <CoreFoundation/CFString.h>
#include <CoreFoundation/CFData.h>
typedef const struct CGFont *CGFontRef;
typedef uint16_t CGGlyph;
typedef uint32_t CGFontTableTag;
#ifdef __cplusplus
extern "C" {
#endif
CGFontRef CGFontCreateWithDataProvider(CGDataProviderRef);
CGFontRef CGFontCreateWithFontName(CFStringRef);
CFTypeID CGFontGetTypeID(void);
int CGFontGetAscent(CGFontRef);
int CGFontGetUnitsPerEm(CGFontRef);
int CGFontGetDescent(CGFontRef);
CGFontRef CGFontRetain(CGFontRef);
void CGFontRelease(CGFontRef);
CFStringRef CGFontCopyPostScriptName(CGFontRef);
CFStringRef CGFontCopyGlyphNameForGlyph(CGFontRef,CGGlyph);
CGGlyph CGFontGetGlyphWithGlyphName(CGFontRef,CFStringRef);
CFDataRef CGFontCopyTableForTag(CGFontRef,CGFontTableTag);
#ifdef __cplusplus
}
#endif
