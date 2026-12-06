/* SPDX-License-Identifier: MIT */
#pragma once
#import <Foundation/NSArray.h>
#import <Foundation/NSGeometry.h>
#import <QuartzCore/CAAnimation.h>
#import <QuartzCore/CATransform3D.h>
#include <CoreGraphics/CoreGraphics.h>
FOUNDATION_EXPORT NSString *const kCAGravityCenter,*const kCAGravityTop,*const kCAGravityBottom,*const kCAGravityLeft,*const kCAGravityRight,*const kCAGravityTopLeft,*const kCAGravityTopRight,*const kCAGravityBottomLeft,*const kCAGravityBottomRight,*const kCAGravityResize,*const kCAGravityResizeAspect,*const kCAGravityResizeAspectFill;
FOUNDATION_EXPORT NSString *const kCAFilterNearest,*const kCAFilterLinear,*const kCAFilterTrilinear;
FOUNDATION_EXPORT NSString *const kCACornerCurveCircular,*const kCACornerCurveContinuous;
typedef NSUInteger CACornerMask;
enum {
    kCALayerMinXMinYCorner = 1U << 0,
    kCALayerMaxXMinYCorner = 1U << 1,
    kCALayerMinXMaxYCorner = 1U << 2,
    kCALayerMaxXMaxYCorner = 1U << 3,
};
typedef unsigned int CAAutoresizingMask;
enum {
    kCALayerNotSizable = 0,
    kCALayerMinXMargin = 1 << 0, kCALayerWidthSizable = 1 << 1, kCALayerMaxXMargin = 1 << 2,
    kCALayerMinYMargin = 1 << 3, kCALayerHeightSizable = 1 << 4, kCALayerMaxYMargin = 1 << 5,
};
@interface CALayer : NSObject <CAMediaTiming,NSSecureCoding>
+ (instancetype)layer;
+ (id)defaultValueForKey:(NSString *)key;
+ (id<CAAction>)defaultActionForKey:(NSString *)key;
+ (BOOL)needsDisplayForKey:(NSString *)key;
- (instancetype)initWithLayer:(id)layer;
@property(nonatomic) CGRect bounds,frame,contentsRect,contentsCenter;
@property(nonatomic,readonly) CGRect visibleRect;
@property(nonatomic) CAAutoresizingMask autoresizingMask;
@property(nonatomic,retain) id contents;
@property(nonatomic) double contentsScale,zPosition,anchorPointZ;
@property(nonatomic) CGFloat rasterizationScale;
@property(nonatomic) BOOL shouldRasterize;
@property(nonatomic) float opacity;
@property(nonatomic) BOOL masksToBounds,geometryFlipped,doubleSided,allowsGroupOpacity,needsDisplayOnBoundsChange;
@property(nonatomic) BOOL drawsAsynchronously;
@property(nonatomic) CGPoint position,anchorPoint;
@property(nonatomic,getter=isHidden) BOOL hidden;
@property(nonatomic,getter=isOpaque) BOOL opaque;
@property(nonatomic,assign) id delegate;
@property(nonatomic,copy) NSString *name,*contentsGravity,*minificationFilter,*magnificationFilter;
@property(nonatomic) CGFloat cornerRadius,borderWidth;
@property(nonatomic,copy) NSString *cornerCurve;
@property(nonatomic) CACornerMask maskedCorners;
@property(nonatomic) CGColorRef backgroundColor,borderColor,shadowColor;
@property(nonatomic) float shadowOpacity;
@property(nonatomic) CGSize shadowOffset;
@property(nonatomic) CGFloat shadowRadius;
@property(nonatomic) CGPathRef shadowPath;
@property(nonatomic) unsigned int edgeAntialiasingMask;
@property(nonatomic) BOOL allowsEdgeAntialiasing, allowsDisplayCompositing;
@property(nonatomic) float minificationFilterBias;
@property(nonatomic,retain) id compositingFilter;
@property(nonatomic,copy) NSString *contentsFormat;
- (BOOL)contentsAreFlipped;
- (void)scrollPoint:(CGPoint)p;
- (void)scrollRectToVisible:(CGRect)r;
@property(nonatomic) CATransform3D transform,sublayerTransform;
@property(nonatomic,retain) CALayer *mask;
@property(nonatomic,copy) NSDictionary *actions,*style;
@property(nonatomic,copy) NSArray *filters,*backgroundFilters,*constraints;
@property(nonatomic,retain) id layoutManager;
@property(nonatomic) CFTimeInterval beginTime,duration,timeOffset,repeatDuration;
@property(nonatomic) float speed,repeatCount;
@property(nonatomic) BOOL autoreverses;
@property(nonatomic,copy) CAMediaTimingFillMode fillMode;
@property(nonatomic,readonly) CALayer *superlayer;
@property(nonatomic,readonly,copy) NSArray<CALayer *> *sublayers;
- (void)setSublayers:(NSArray *)layers;
- (void)addSublayer:(CALayer *)layer;
- (void)insertSublayer:(CALayer *)layer atIndex:(unsigned)index;
- (void)insertSublayer:(CALayer *)layer below:(CALayer *)sibling;
- (void)insertSublayer:(CALayer *)layer above:(CALayer *)sibling;
- (void)replaceSublayer:(CALayer *)old with:(CALayer *)layer;
- (void)removeFromSuperlayer;
- (void)setNeedsDisplay;
- (void)setNeedsDisplayInRect:(CGRect)rect;
- (BOOL)needsDisplay;
- (void)displayIfNeeded;
- (void)display;
- (void)drawInContext:(CGContextRef)context;
- (void)renderInContext:(CGContextRef)context;
- (void)setNeedsLayout;
- (BOOL)needsLayout;
- (void)layoutIfNeeded;
- (void)layoutSublayers;
- (CGSize)preferredFrameSize;
- (void)resizeSublayersWithOldSize:(CGSize)oldSize;
- (void)resizeWithOldSuperlayerSize:(CGSize)oldSize;
- (void)addAnimation:(CAAnimation *)animation forKey:(NSString *)key;
- (void)removeAnimationForKey:(NSString *)key;
- (void)removeAllAnimations;
- (NSArray<NSString *> *)animationKeys;
- (CAAnimation *)animationForKey:(NSString *)key;
- (instancetype)presentationLayer;
- (instancetype)modelLayer;
- (CFTimeInterval)convertTime:(CFTimeInterval)t fromLayer:(CALayer *)layer;
- (CFTimeInterval)convertTime:(CFTimeInterval)t toLayer:(CALayer *)layer;
- (CGPoint)convertPoint:(CGPoint)p fromLayer:(CALayer *)layer;
- (CGPoint)convertPoint:(CGPoint)p toLayer:(CALayer *)layer;
- (CGRect)convertRect:(CGRect)r fromLayer:(CALayer *)layer;
- (CGRect)convertRect:(CGRect)r toLayer:(CALayer *)layer;
- (BOOL)containsPoint:(CGPoint)p;
- (CALayer *)hitTest:(CGPoint)p;
- (id<CAAction>)actionForKey:(NSString *)key;
- (CGAffineTransform)affineTransform;
- (void)setAffineTransform:(CGAffineTransform)t;
@end
FOUNDATION_EXPORT NSString *const kCATransactionAnimationDuration,*const kCATransactionDisableActions,*const kCATransactionAnimationTimingFunction,*const kCATransactionCompletionBlock;
@interface CATransaction : NSObject
+ (void)begin;
+ (void)commit;
+ (void)flush;
+ (void)lock;
+ (void)unlock;
+ (CFTimeInterval)animationDuration;
+ (void)setAnimationDuration:(CFTimeInterval)value;
+ (BOOL)disableActions;
+ (void)setDisableActions:(BOOL)value;
+ (CAMediaTimingFunction *)animationTimingFunction;
+ (void)setAnimationTimingFunction:(CAMediaTimingFunction *)value;
+ (void (^)(void))completionBlock;
+ (void)setCompletionBlock:(void (^)(void))block;
+ (id)valueForKey:(NSString *)key;
+ (void)setValue:(id)value forKey:(NSString *)key;
@end
