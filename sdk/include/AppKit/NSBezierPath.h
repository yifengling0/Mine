/* SPDX-License-Identifier: MIT */
#pragma once
#import <Foundation/NSAffineTransform.h>
typedef NSInteger NSBezierPathElement, NSWindingRule, NSLineCapStyle, NSLineJoinStyle;
enum {
    NSMoveToBezierPathElement,
    NSLineToBezierPathElement,
    NSCurveToBezierPathElement,
    NSClosePathBezierPathElement
};
enum { NSNonZeroWindingRule, NSEvenOddWindingRule };
enum { NSButtLineCapStyle, NSRoundLineCapStyle, NSSquareLineCapStyle };
enum { NSMiterLineJoinStyle, NSRoundLineJoinStyle, NSBevelLineJoinStyle };
@interface NSBezierPath : NSObject <NSCopying>
+ (instancetype)bezierPath;
+ (instancetype)bezierPathWithRect:(NSRect)rect;
+ (instancetype)bezierPathWithOvalInRect:(NSRect)rect;
+ (instancetype)bezierPathWithRoundedRect:(NSRect)rect xRadius:(CGFloat)x yRadius:(CGFloat)y;
+ (void)fillRect:(NSRect)rect;
+ (void)strokeRect:(NSRect)rect;
+ (void)clipRect:(NSRect)rect;
+ (void)strokeLineFromPoint:(NSPoint)start toPoint:(NSPoint)end;
@property(class) CGFloat defaultLineWidth, defaultFlatness, defaultMiterLimit;
@property(class) NSWindingRule defaultWindingRule;
@property(class) NSLineCapStyle defaultLineCapStyle;
@property(class) NSLineJoinStyle defaultLineJoinStyle;
- (void)moveToPoint:(NSPoint)p;
- (void)lineToPoint:(NSPoint)p;
- (void)curveToPoint:(NSPoint)end controlPoint1:(NSPoint)a controlPoint2:(NSPoint)b;
- (void)relativeMoveToPoint:(NSPoint)delta;
- (void)relativeLineToPoint:(NSPoint)delta;
- (void)relativeCurveToPoint:(NSPoint)delta controlPoint1:(NSPoint)a controlPoint2:(NSPoint)b;
- (void)closePath;
- (void)appendBezierPathWithRect:(NSRect)rect;
- (void)appendBezierPathWithOvalInRect:(NSRect)rect;
- (void)appendBezierPathWithArcWithCenter:(NSPoint)center radius:(CGFloat)radius startAngle:(CGFloat)start endAngle:(CGFloat)end;
- (void)appendBezierPathWithArcWithCenter:(NSPoint)center radius:(CGFloat)radius startAngle:(CGFloat)start endAngle:(CGFloat)end clockwise:(BOOL)clockwise;
- (void)appendBezierPathWithRoundedRect:(NSRect)rect xRadius:(CGFloat)x yRadius:(CGFloat)y;
- (void)appendBezierPath:(NSBezierPath *)path;
- (void)removeAllPoints;
@property(readonly, getter=isEmpty) BOOL empty;
@property(readonly) NSInteger elementCount;
@property(readonly) NSPoint currentPoint;
@property(readonly) NSRect bounds, controlPointBounds;
@property(nonatomic) CGFloat lineWidth, flatness, miterLimit;
@property(nonatomic) NSLineCapStyle lineCapStyle;
@property(nonatomic) NSLineJoinStyle lineJoinStyle;
@property(nonatomic) NSWindingRule windingRule;
- (NSBezierPathElement)elementAtIndex:(NSInteger)index;
- (NSBezierPathElement)elementAtIndex:(NSInteger)index associatedPoints:(NSPoint *)points;
- (void)setAssociatedPoints:(const NSPoint *)points atIndex:(NSInteger)index;
- (BOOL)containsPoint:(NSPoint)p;
- (void)transformUsingAffineTransform:(NSAffineTransform *)transform;
- (NSBezierPath *)bezierPathByFlatteningPath;
- (void)setLineDash:(const CGFloat *)pattern count:(NSInteger)count phase:(CGFloat)phase;
- (void)getLineDash:(CGFloat *)pattern count:(NSInteger *)count phase:(CGFloat *)phase;
- (void)fill;
- (void)stroke;
- (void)addClip;
- (void)setClip;
@end
@interface NSAffineTransform (NSAffineTransformDrawing)
- (void)concat;
- (void)set;
- (NSBezierPath *)transformBezierPath:(NSBezierPath *)path;
@end
