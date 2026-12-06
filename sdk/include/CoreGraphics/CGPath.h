/* SPDX-License-Identifier: MIT */
#pragma once
#include <CoreGraphics/CGAffineTransform.h>
#include <CoreFoundation/CFBase.h>
#include <stdbool.h>
#include <stdint.h>
#include <stddef.h>
typedef const struct CGPath *CGPathRef;
typedef struct CGPath *CGMutablePathRef;
#if defined(__clang__)
typedef enum __attribute__((enum_extensibility(closed))) CGLineCap : int32_t {
    kCGLineCapButt=0,kCGLineCapRound=1,kCGLineCapSquare=2
} CGLineCap;
typedef enum __attribute__((enum_extensibility(closed))) CGLineJoin : int32_t {
    kCGLineJoinMiter=0,kCGLineJoinRound=1,kCGLineJoinBevel=2
} CGLineJoin;
#elif defined(__cplusplus)
typedef enum CGLineCap : int32_t { kCGLineCapButt=0,kCGLineCapRound=1,kCGLineCapSquare=2 } CGLineCap;
typedef enum CGLineJoin : int32_t { kCGLineJoinMiter=0,kCGLineJoinRound=1,kCGLineJoinBevel=2 } CGLineJoin;
#else
typedef int32_t CGLineCap, CGLineJoin;
enum { kCGLineCapButt=0,kCGLineCapRound=1,kCGLineCapSquare=2 };
enum { kCGLineJoinMiter=0,kCGLineJoinRound=1,kCGLineJoinBevel=2 };
#endif
typedef enum CGPathElementType { kCGPathElementMoveToPoint=0,kCGPathElementAddLineToPoint=1,
 kCGPathElementAddQuadCurveToPoint=2,kCGPathElementAddCurveToPoint=3,kCGPathElementCloseSubpath=4 } CGPathElementType;
typedef struct CGPathElement { CGPathElementType type;CGPoint *points; } CGPathElement;
typedef void (*CGPathApplierFunction)(void *,const CGPathElement *);
#ifdef __cplusplus
extern "C" {
#endif
#if defined(__clang__)
#pragma clang arc_cf_code_audited begin
#endif
void CGPathApply(CGPathRef,void *,CGPathApplierFunction);
#if defined(__BLOCKS__)
typedef void (^CGPathApplyBlock)(const CGPathElement *element);
void CGPathApplyWithBlock(CGPathRef path, CGPathApplyBlock __attribute__((noescape)) block);
#endif
CGMutablePathRef CGPathCreateMutable(void);
CFTypeID CGPathGetTypeID(void);
CGPathRef CGPathCreateCopy(CGPathRef);
CGMutablePathRef CGPathCreateMutableCopy(CGPathRef);
CGPathRef CGPathCreateCopyByTransformingPath(CGPathRef,const CGAffineTransform *);
CGMutablePathRef CGPathCreateMutableCopyByTransformingPath(CGPathRef,const CGAffineTransform *);
CGPathRef CGPathRetain(CGPathRef);
void CGPathRelease(CGPathRef);
void CGPathMoveToPoint(CGMutablePathRef,const CGAffineTransform *,CGFloat,CGFloat);
void CGPathAddLineToPoint(CGMutablePathRef,const CGAffineTransform *,CGFloat,CGFloat);
void CGPathAddQuadCurveToPoint(CGMutablePathRef,const CGAffineTransform *,CGFloat,CGFloat,CGFloat,CGFloat);
void CGPathAddCurveToPoint(CGMutablePathRef,const CGAffineTransform *,CGFloat,CGFloat,CGFloat,CGFloat,CGFloat,CGFloat);
void CGPathCloseSubpath(CGMutablePathRef);
void CGPathAddPath(CGMutablePathRef,const CGAffineTransform *,CGPathRef);
void CGPathAddRect(CGMutablePathRef,const CGAffineTransform *,CGRect);
void CGPathAddRects(CGMutablePathRef,const CGAffineTransform *,const CGRect *,size_t);
void CGPathAddLines(CGMutablePathRef,const CGAffineTransform *,const CGPoint *,size_t);
void CGPathAddEllipseInRect(CGMutablePathRef,const CGAffineTransform *,CGRect);
void CGPathAddRoundedRect(CGMutablePathRef,const CGAffineTransform *,CGRect,CGFloat,CGFloat);
void CGPathAddArc(CGMutablePathRef,const CGAffineTransform *,CGFloat,CGFloat,CGFloat,CGFloat,CGFloat,bool);
void CGPathAddArcToPoint(CGMutablePathRef,const CGAffineTransform *,CGFloat,CGFloat,CGFloat,CGFloat,CGFloat);
void CGPathAddRelativeArc(CGMutablePathRef,const CGAffineTransform *,CGFloat,CGFloat,CGFloat,CGFloat,CGFloat);
bool CGPathContainsPoint(CGPathRef,const CGAffineTransform *,CGPoint,bool);
CGPathRef CGPathCreateCopyByDashingPath(CGPathRef,const CGAffineTransform *,CGFloat,const CGFloat *,size_t);
CGPathRef CGPathCreateCopyByStrokingPath(CGPathRef,const CGAffineTransform *,CGFloat,CGLineCap,CGLineJoin,CGFloat);
CGPathRef CGPathCreateCopyBySubtractingPath(CGPathRef,CGPathRef,bool);
CGPathRef CGPathCreateWithRect(CGRect,const CGAffineTransform *);
CGPathRef CGPathCreateWithEllipseInRect(CGRect,const CGAffineTransform *);
CGPathRef CGPathCreateWithRoundedRect(CGRect,CGFloat,CGFloat,const CGAffineTransform *);
bool CGPathEqualToPath(CGPathRef,CGPathRef);
bool CGPathIsEmpty(CGPathRef);
CGPoint CGPathGetCurrentPoint(CGPathRef);
CGRect CGPathGetBoundingBox(CGPathRef);
CGRect CGPathGetPathBoundingBox(CGPathRef);
#if defined(__clang__)
#pragma clang arc_cf_code_audited end
#endif
#ifdef __cplusplus
}
#endif
