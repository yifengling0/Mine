/* SPDX-License-Identifier: MIT */
#pragma once
#import "../Foundation/MineAffine.h"
#import <AppKit/NSGraphicsContext.h>
#import <Foundation/NSData.h>
#include <stdint.h>
#include <math.h>
#include <mine/ui_gpu_abi.h>
// Drawing contexts may reuse view-to-window geometry while the view tree is unchanged.
#ifdef __cplusplus
extern "C" {
#endif
uint64_t mineViewGeometryGeneration(void);
#ifdef __cplusplus
}
#endif
@class NSShadow;
typedef struct {
    uint32_t *pixels;
    NSUInteger width, height;
    NSRect clip, baseClip;
    const uint8_t *mask;
    uint32_t fill, stroke;
    NSAffineTransformStruct transform;
    uint64_t gpu, gpuMask;
} MineCanvas;
// Mine view transforms use bottom-up window coordinates. GPU attachments and
// command scissors use top-down device coordinates, independent of view flips.
static inline struct mine_ui_gpu_state mineGPUState(MineCanvas canvas,uint32_t color,uint32_t blend) {
    NSRect clip=NSIntersectionRect(canvas.clip,canvas.baseClip);
    NSAffineTransformStruct t=canvas.transform;
    return (struct mine_ui_gpu_state){t.m11,-t.m12,t.m21,-t.m22,t.tX,canvas.height-t.tY,
        (int32_t)floor(NSMinX(clip)),(int32_t)floor(canvas.height-NSMaxY(clip)),
        (int32_t)ceil(NSMaxX(clip)),(int32_t)ceil(canvas.height-NSMinY(clip)),color,blend,canvas.gpuMask};
}
typedef NSInteger MinePaint;
enum { MineFillPath, MineStrokePath, MineAddClip, MineReplaceClip, MineCopyPath };
@interface NSGraphicsContext (MineCanvas)
// The ordinary pixel factory takes ownership. This adapter borrows its buffer
// until context destruction, for callers such as Swift Array.withUnsafeMutableBufferPointer.
+ (instancetype)mineContextWithBorrowedPixels:(uint32_t *)pixels width:(NSUInteger)width height:(NSUInteger)height backingScale:(CGFloat)scale;
- (MineCanvas)mineCanvas;
- (CGContextRef)mineActiveQuartzTarget;
- (BOOL)mineHasPatternForStroke:(BOOL)stroke;
- (CGColorRef)minePatternForStroke:(BOOL)stroke;
- (BOOL)mineDrawWithFocusRing:(void (^)(void))draw outline:(void (^)(void))outline;
- (void)mineShadowForDrawing:(void (^)(void))capture;
- (void)mineSetShadow:(NSShadow *)shadow;

- (void)mineSetTransform:(NSAffineTransformStruct)t append:(BOOL)append;
- (void)mineSetFlipped:(BOOL)flipped;
- (void)mineSetWindowOffset:(NSPoint)offset;
- (void)mineInstallClip:(NSData *)mask bounds:(NSRect)bounds;
+ (instancetype)mineContextWithGPU:(uint64_t)gpu width:(NSUInteger)width height:(NSUInteger)height backingScale:(CGFloat)scale;
@property(readonly) NSString *mineGPUFailure;
- (void)mineRequireCPU:(NSString *)reason;
- (void)mineInstallGPUClip:(uint64_t)clip bounds:(NSRect)bounds;
- (void)mineInstallClipRect:(NSRect)bounds replacing:(BOOL)replace;
- (void)mineDrawColorFunction:(const struct mine_color_program *)program uniforms:(const float *)uniforms
                        count:(NSUInteger)count inRect:(NSRect)bounds content:(void (^)(void))content;
- (void)mineDrawProjective:(const double *)forward inRect:(NSRect)bounds content:(void (^)(void))content;
- (void)mineDrawEffect:(struct mine_ui_gpu_effect)effect inRect:(NSRect)bounds
               content:(void (^)(void))content mask:(void (^)(void))mask;
@end
FOUNDATION_EXPORT void mineRasterRect(NSGraphicsContext *context, NSRect rect, MinePaint op);

/* A group fade interpolates all premultiplied channels, including alpha. */
static inline uint32_t mineMixPixels(uint32_t before, uint32_t after, unsigned weight) {
    uint32_t result = 0;
    for (unsigned shift = 0; shift < 32; shift += 8) {
        unsigned a = (before >> shift) & 255, b = (after >> shift) & 255;
        result |= ((a * (256 - weight) + b * weight + 128) >> 8) << shift;
    }
    return result;
}

FOUNDATION_EXPORT void mineCompositeShadow(MineCanvas canvas, const uint32_t *source, NSShadow *shadow,
                                           CGFloat backingScale);
FOUNDATION_EXPORT void mineCompositeFocusRing(MineCanvas canvas,const uint32_t *source,uint32_t color,CGFloat backingScale);
@class NSBezierPath;
FOUNDATION_EXPORT void mineDrawCanvasGradient(NSBezierPath *path, const struct mine_ui_gpu_gradient *,
    const struct mine_ui_gpu_gradient_stop *, NSUInteger count);
