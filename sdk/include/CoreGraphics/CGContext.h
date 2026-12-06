/* SPDX-License-Identifier: MIT -- independently authored bitmap context subset. */
#pragma once
#if defined(__OBJC__) && defined(__clang__)
typedef struct __attribute__((objc_bridge(id))) CGContext *CGContextRef;
#else
typedef struct CGContext *CGContextRef;
#endif
#include <CoreGraphics/CoreGraphics.h>
#include <CoreGraphics/CGImage.h>
#include <CoreGraphics/CGPath.h>
#include <CoreGraphics/CGFont.h>
#include <stddef.h>
typedef int32_t CGBlendMode;
enum {
 kCGBlendModeNormal=0,kCGBlendModeMultiply,kCGBlendModeScreen,kCGBlendModeOverlay,kCGBlendModeDarken,kCGBlendModeLighten,
 kCGBlendModeColorDodge,kCGBlendModeColorBurn,kCGBlendModeSoftLight,kCGBlendModeHardLight,kCGBlendModeDifference,
 kCGBlendModeExclusion,kCGBlendModeHue,kCGBlendModeSaturation,kCGBlendModeColor,kCGBlendModeLuminosity,kCGBlendModeClear,
 kCGBlendModeCopy,kCGBlendModeSourceIn,kCGBlendModeSourceOut,kCGBlendModeSourceAtop,kCGBlendModeDestinationOver,
 kCGBlendModeDestinationIn,kCGBlendModeDestinationOut,kCGBlendModeDestinationAtop,kCGBlendModeXOR,kCGBlendModePlusDarker,kCGBlendModePlusLighter
};
typedef int32_t CGTextDrawingMode,CGInterpolationQuality,CGPathDrawingMode;
typedef int32_t CGTextEncoding;
enum { kCGEncodingFontSpecific = 0, kCGEncodingMacRoman = 1 };
enum {kCGPathFill=0,kCGPathEOFill=1,kCGPathStroke=2,kCGPathFillStroke=3,kCGPathEOFillStroke=4};
enum {kCGTextFill=0,kCGTextStroke=1,kCGTextFillStroke=2,kCGTextInvisible=3,kCGTextFillClip=4,kCGTextStrokeClip=5,kCGTextFillStrokeClip=6,kCGTextClip=7};
enum {kCGInterpolationDefault=0,kCGInterpolationNone=1,kCGInterpolationLow=2,kCGInterpolationHigh=3,kCGInterpolationMedium=4};
#ifdef __cplusplus
extern "C" {
#endif
CGContextRef CGContextRetain(CGContextRef);
void CGContextRelease(CGContextRef);
void CGContextSaveGState(CGContextRef);
void CGContextRestoreGState(CGContextRef);
void CGContextBeginTransparencyLayer(CGContextRef, CFDictionaryRef auxiliaryInfo);
void CGContextBeginTransparencyLayerWithRect(CGContextRef, CGRect, CFDictionaryRef auxiliaryInfo);
void CGContextEndTransparencyLayer(CGContextRef);
void CGContextFlush(CGContextRef);
void CGContextSynchronize(CGContextRef);
void CGContextSetRGBFillColor(CGContextRef,CGFloat,CGFloat,CGFloat,CGFloat);
void CGContextSetRGBStrokeColor(CGContextRef,CGFloat,CGFloat,CGFloat,CGFloat);
void CGContextSetBlendMode(CGContextRef,CGBlendMode);
void CGContextSetFillColorSpace(CGContextRef,CGColorSpaceRef);
void CGContextSetStrokeColorSpace(CGContextRef,CGColorSpaceRef);
void CGContextSetFillColor(CGContextRef,const CGFloat *);
void CGContextSetStrokeColor(CGContextRef,const CGFloat *);
void CGContextSetFillColorWithColor(CGContextRef,CGColorRef);
void CGContextSetStrokeColorWithColor(CGContextRef,CGColorRef);
void CGContextSetGrayFillColor(CGContextRef,CGFloat,CGFloat);
void CGContextSetAlpha(CGContextRef,CGFloat);
void CGContextFillRect(CGContextRef,CGRect);
void CGContextClearRect(CGContextRef,CGRect);
void CGContextFillEllipseInRect(CGContextRef,CGRect);
void CGContextStrokeEllipseInRect(CGContextRef,CGRect);
void CGContextClipToRect(CGContextRef,CGRect);
void CGContextResetClip(CGContextRef);
CGRect CGContextGetClipBoundingBox(CGContextRef);
void CGContextBeginPath(CGContextRef);
bool CGContextIsPathEmpty(CGContextRef);
void CGContextAddPath(CGContextRef,CGPathRef);
void CGContextMoveToPoint(CGContextRef,CGFloat,CGFloat);
void CGContextAddLineToPoint(CGContextRef,CGFloat,CGFloat);
void CGContextAddQuadCurveToPoint(CGContextRef,CGFloat,CGFloat,CGFloat,CGFloat);
void CGContextAddCurveToPoint(CGContextRef,CGFloat,CGFloat,CGFloat,CGFloat,CGFloat,CGFloat);
void CGContextClosePath(CGContextRef);
void CGContextAddEllipseInRect(CGContextRef,CGRect);
void CGContextDrawPath(CGContextRef,CGPathDrawingMode);
void CGContextFillPath(CGContextRef);
void CGContextEOFillPath(CGContextRef);
void CGContextStrokePath(CGContextRef);
void CGContextStrokeRect(CGContextRef, CGRect);
void CGContextAddRect(CGContextRef,CGRect);
void CGContextAddRects(CGContextRef,const CGRect *,size_t);
void CGContextAddLines(CGContextRef,const CGPoint *,size_t);
void CGContextClipToRects(CGContextRef,const CGRect *,size_t);
void CGContextEOClip(CGContextRef);
void CGContextFillRects(CGContextRef,const CGRect *,size_t);
void CGContextStrokeLineSegments(CGContextRef,const CGPoint *,size_t);
void CGContextAddArc(CGContextRef,CGFloat,CGFloat,CGFloat,CGFloat,CGFloat,int);
void CGContextAddArcToPoint(CGContextRef,CGFloat,CGFloat,CGFloat,CGFloat,CGFloat);
void CGContextSetLineDash(CGContextRef,CGFloat,const CGFloat *,size_t);
void CGContextDrawTiledImage(CGContextRef,CGRect,CGImageRef);
void CGContextSetFont(CGContextRef,CGFontRef);
void CGContextSetFontSize(CGContextRef,CGFloat);
void CGContextSelectFont(CGContextRef,const char *,CGFloat,CGTextEncoding);
void CGContextShowTextAtPoint(CGContextRef,CGFloat,CGFloat,const char *,size_t);
void CGContextShowGlyphsAtPositions(CGContextRef,const CGGlyph *,const CGPoint *,size_t);
void CGContextShowGlyphsWithAdvances(CGContextRef,const CGGlyph *,const CGSize *,size_t);
void CGContextClip(CGContextRef);
void CGContextDrawImage(CGContextRef,CGRect,CGImageRef);
void CGContextSetLineWidth(CGContextRef,CGFloat);
void CGContextSetLineJoin(CGContextRef,CGLineJoin);
void CGContextSetLineCap(CGContextRef,CGLineCap);
void CGContextSetMiterLimit(CGContextRef,CGFloat);
void CGContextSetShadowWithColor(CGContextRef,CGSize,CGFloat,CGColorRef);
void CGContextSetShadow(CGContextRef,CGSize,CGFloat);
void CGContextSetTextPosition(CGContextRef,CGFloat,CGFloat);
CGPoint CGContextGetTextPosition(CGContextRef);
void CGContextSetTextMatrix(CGContextRef,CGAffineTransform);
CGAffineTransform CGContextGetTextMatrix(CGContextRef);
void CGContextSetTextDrawingMode(CGContextRef,CGTextDrawingMode);
void CGContextConcatCTM(CGContextRef,CGAffineTransform);
void CGContextTranslateCTM(CGContextRef,CGFloat,CGFloat);
void CGContextScaleCTM(CGContextRef,CGFloat,CGFloat);
void CGContextRotateCTM(CGContextRef,CGFloat);
CGAffineTransform CGContextGetCTM(CGContextRef);
CGAffineTransform CGContextGetUserSpaceToDeviceSpaceTransform(CGContextRef);
CGPoint CGContextConvertPointToDeviceSpace(CGContextRef,CGPoint);
CGPoint CGContextConvertPointToUserSpace(CGContextRef,CGPoint);
CGRect CGContextConvertRectToDeviceSpace(CGContextRef,CGRect);
CGRect CGContextConvertRectToUserSpace(CGContextRef,CGRect);
void CGContextSetAllowsAntialiasing(CGContextRef,bool);
void CGContextSetShouldAntialias(CGContextRef,bool);
void CGContextSetAllowsFontSmoothing(CGContextRef,bool);
void CGContextSetShouldSmoothFonts(CGContextRef,bool);
void CGContextSetAllowsFontSubpixelPositioning(CGContextRef,bool);
void CGContextSetShouldSubpixelPositionFonts(CGContextRef,bool);
void CGContextSetAllowsFontSubpixelQuantization(CGContextRef,bool);
void CGContextSetShouldSubpixelQuantizeFonts(CGContextRef,bool);
void CGContextSetInterpolationQuality(CGContextRef,CGInterpolationQuality);
#ifdef __cplusplus
}
#endif
