/* SPDX-License-Identifier: MIT -- Quartz reference objects and callback ABI. */
#pragma once
#include <CoreGraphics/CoreGraphics.h>
#include <CoreFoundation/CFURL.h>
#ifdef __cplusplus
extern "C" {
#endif
typedef struct CGDisplayMode *CGDisplayModeRef;
CGDisplayModeRef CGDisplayCopyDisplayMode(CGDirectDisplayID display);
CFArrayRef CGDisplayCopyAllDisplayModes(CGDirectDisplayID display, CFDictionaryRef options);
CGSize CGDisplayScreenSize(CGDirectDisplayID display);
uint32_t CGDisplayModeGetIOFlags(CGDisplayModeRef);
size_t CGDisplayModeGetWidth(CGDisplayModeRef);
bool CGDisplayModeIsUsableForDesktopGUI(CGDisplayModeRef);
size_t CGDisplayModeGetHeight(CGDisplayModeRef);
size_t CGDisplayModeGetPixelWidth(CGDisplayModeRef);
size_t CGDisplayModeGetPixelHeight(CGDisplayModeRef);
double CGDisplayModeGetRefreshRate(CGDisplayModeRef);
CFTypeID CGDisplayModeGetTypeID(void);
typedef struct CGDataConsumer *CGDataConsumerRef;
typedef size_t (*CGDataConsumerPutBytesCallback)(void *,const void *,size_t);
typedef void (*CGDataConsumerReleaseInfoCallback)(void *);
typedef struct {
    CGDataConsumerPutBytesCallback putBytes;
    CGDataConsumerReleaseInfoCallback releaseConsumer;
} CGDataConsumerCallbacks;
CGDataConsumerRef CGDataConsumerCreate(void *,const CGDataConsumerCallbacks *);
CGDataConsumerRef CGDataConsumerCreateWithCFData(CFMutableDataRef);
CGDataConsumerRef CGDataConsumerCreateWithURL(CFURLRef);
CFTypeID CGDataConsumerGetTypeID(void);
typedef struct CGFunction *CGFunctionRef;
typedef void (*CGFunctionEvaluateCallback)(void *,const CGFloat *,CGFloat *);
typedef void (*CGFunctionReleaseInfoCallback)(void *);
typedef struct { unsigned version;CGFunctionEvaluateCallback evaluate;CGFunctionReleaseInfoCallback releaseInfo; } CGFunctionCallbacks;
CGFunctionRef CGFunctionCreate(void *,size_t,const CGFloat *,size_t,const CGFloat *,const CGFunctionCallbacks *);
typedef struct CGLayer *CGLayerRef;
CFTypeID CGLayerGetTypeID(void);
CGLayerRef CGLayerCreateWithContext(CGContextRef,CGSize,CFDictionaryRef);
CGContextRef CGLayerGetContext(CGLayerRef);
CGSize CGLayerGetSize(CGLayerRef);
void CGContextDrawLayerAtPoint(CGContextRef,CGPoint,CGLayerRef);
void CGContextDrawLayerInRect(CGContextRef,CGRect,CGLayerRef);
typedef struct CGGradient *CGGradientRef;
typedef uint32_t CGGradientDrawingOptions;
enum { kCGGradientDrawsBeforeStartLocation = 1, kCGGradientDrawsAfterEndLocation = 2 };
CGGradientRef CGGradientCreateWithColors(CGColorSpaceRef space, CFArrayRef colors, const CGFloat *locations);
CGGradientRef CGGradientCreateWithColorComponents(CGColorSpaceRef space, const CGFloat *components,
    const CGFloat *locations, size_t count);
void CGContextDrawLinearGradient(CGContextRef context, CGGradientRef gradient,
    CGPoint start, CGPoint end, CGGradientDrawingOptions options);
void CGContextDrawRadialGradient(CGContextRef context, CGGradientRef gradient, CGPoint startCenter,
    CGFloat startRadius, CGPoint endCenter, CGFloat endRadius, CGGradientDrawingOptions options);
typedef struct CGPDFContentStream *CGPDFContentStreamRef;
typedef struct CGPDFDocument *CGPDFDocumentRef;
typedef struct CGPDFOperatorTable *CGPDFOperatorTableRef;
typedef struct CGPDFPage *CGPDFPageRef;
typedef int32_t CGPDFBox;
enum { kCGPDFMediaBox, kCGPDFCropBox, kCGPDFBleedBox, kCGPDFTrimBox, kCGPDFArtBox };
CGPDFDocumentRef CGPDFDocumentCreateWithProvider(CGDataProviderRef);
CGPDFDocumentRef CGPDFDocumentCreateWithURL(CFURLRef);
CFTypeID CGPDFDocumentGetTypeID(void);
size_t CGPDFDocumentGetNumberOfPages(CGPDFDocumentRef);
CGPDFPageRef CGPDFDocumentGetPage(CGPDFDocumentRef, size_t pageNumber);
CFTypeID CGPDFPageGetTypeID(void);
CGRect CGPDFPageGetBoxRect(CGPDFPageRef, CGPDFBox);
int CGPDFPageGetRotationAngle(CGPDFPageRef);
CGAffineTransform CGPDFPageGetDrawingTransform(CGPDFPageRef, CGPDFBox, CGRect, int degrees, bool preserveAspectRatio);
void CGContextDrawPDFPage(CGContextRef, CGPDFPageRef);
typedef struct CGPDFScanner *CGPDFScannerRef;
typedef int32_t CGPatternTiling;
enum { kCGPatternTilingNoDistortion, kCGPatternTilingConstantSpacingMinimalDistortion,
       kCGPatternTilingConstantSpacing };
typedef void (*CGPatternDrawPatternCallback)(void *info, CGContextRef context);
typedef void (*CGPatternReleaseInfoCallback)(void *info);
typedef struct {
    unsigned int version;
    CGPatternDrawPatternCallback drawPattern;
    CGPatternReleaseInfoCallback releaseInfo;
} CGPatternCallbacks;
CGPatternRef CGPatternCreate(void *info, CGRect bounds, CGAffineTransform matrix,
    CGFloat xStep, CGFloat yStep, CGPatternTiling tiling, bool isColored, const CGPatternCallbacks *callbacks);
void CGContextSetFillPattern(CGContextRef context, CGPatternRef pattern, const CGFloat *components);
void CGContextSetStrokePattern(CGContextRef context, CGPatternRef pattern, const CGFloat *components);
void CGContextSetPatternPhase(CGContextRef context, CGSize phase);
typedef struct CGShading *CGShadingRef;
CGShadingRef CGShadingCreateAxial(CGColorSpaceRef, CGPoint start, CGPoint end, CGFunctionRef, bool extendStart, bool extendEnd);
CGShadingRef CGShadingCreateRadial(CGColorSpaceRef, CGPoint start, CGFloat startRadius, CGPoint end, CGFloat endRadius,
                                    CGFunctionRef, bool extendStart, bool extendEnd);
void CGContextDrawShading(CGContextRef,CGShadingRef);
#define MINE_CG_REFERENCE(T) T##Ref T##Retain(T##Ref);void T##Release(T##Ref)
MINE_CG_REFERENCE(CGDisplayMode);
MINE_CG_REFERENCE(CGDataConsumer);
MINE_CG_REFERENCE(CGFunction);
MINE_CG_REFERENCE(CGGradient);
MINE_CG_REFERENCE(CGLayer);
MINE_CG_REFERENCE(CGPDFContentStream);
MINE_CG_REFERENCE(CGPDFDocument);
MINE_CG_REFERENCE(CGPDFOperatorTable);
MINE_CG_REFERENCE(CGPDFPage);
MINE_CG_REFERENCE(CGPDFScanner);
MINE_CG_REFERENCE(CGPattern);
MINE_CG_REFERENCE(CGShading);
#undef MINE_CG_REFERENCE
#ifdef __cplusplus
}
#endif
