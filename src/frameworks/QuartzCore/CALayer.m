/* SPDX-License-Identifier: MIT -- independent model/presentation layers and timeline. */
#import "../Foundation/FoundationPrivate.h"
#include <stdio.h>
#include <stdlib.h>
#import "CAAnimationPrivate.h"
#import "../Foundation/MineAutoresizing.h"
#import "../CoreGraphics/MineContextInternal.h"
#import <Block.h>
#import <objc/runtime.h>
#include <math.h>
#include <string.h>
#include <stdlib.h>

NSString *const kCAGravityCenter=@"center",*const kCAGravityTop=@"top",*const kCAGravityBottom=@"bottom",*const kCAGravityLeft=@"left",*const kCAGravityRight=@"right",*const kCAGravityTopLeft=@"topLeft",*const kCAGravityTopRight=@"topRight",*const kCAGravityBottomLeft=@"bottomLeft",*const kCAGravityBottomRight=@"bottomRight",*const kCAGravityResize=@"resize",*const kCAGravityResizeAspect=@"resizeAspect",*const kCAGravityResizeAspectFill=@"resizeAspectFill";
NSString *const kCAFilterNearest=@"nearest",*const kCAFilterLinear=@"linear",*const kCAFilterTrilinear=@"trilinear";
FOUNDATION_EXPORT NSString *const kCACornerCurveCircular, *const kCACornerCurveContinuous;
NSString *const kCACornerCurveCircular=@"circular",*const kCACornerCurveContinuous=@"continuous";
NSString *const kCATransactionAnimationDuration=@"animationDuration",*const kCATransactionDisableActions=@"disableActions",*const kCATransactionAnimationTimingFunction=@"animationTimingFunction",*const kCATransactionCompletionBlock=@"completionBlock";
static NSString *const transactionKey=@"org.mine.QuartzCore.transactions";
static NSString *const implicitTransactionKey=@"org.mine.QuartzCore.implicitCommit";
static CGRect mineRasterBounds(CALayer *layer);
static BOOL mineRasterCanCache(CALayer *layer);
static CGImageRef mineCopyRasterInRect(CALayer *layer,CGFloat scale,CGRect bounds,BOOL shadow);

@interface NSObject (MineLayerDisplay)
- (CGRect)visibleRect;
- (void)displayLayer:(CALayer *)layer;
- (void)drawLayer:(CALayer *)layer inContext:(CGContextRef)context;
- (void)layoutSublayersOfLayer:(CALayer *)layer;
- (void)layoutSublayersOfLayer:(CALayer *)layer;
- (id<CAAction>)actionForLayer:(CALayer *)layer forKey:(NSString *)key;
- (void)mineLayerNeedsDisplay;
- (CGSize)preferredSizeOfLayer:(CALayer *)layer;
- (void)mineAddContentsObserver:(id)value;
- (void)mineRemoveContentsObserver:(id)value;
- (NSData *)mineCopyLayerPixels;
- (NSUInteger)minePixelWidth;
- (NSUInteger)minePixelHeight;
- (id)layerContentsForContentsScale:(CGFloat)scale;
@end
@interface MineCACompletion : NSObject {
@public NSUInteger pending;void (^callback)(void);
}
- (void)finish;
@end
@implementation MineCACompletion
- (void)finish{if(pending&&!--pending&&callback)callback();}
- (void)dealloc{if(callback)Block_release(callback);[super dealloc];}
@end
@interface MineCACommitAction : NSObject {
    void (^_callback)(void);
}
- (instancetype)initWithBlock:(void (^)(void))block;
- (void)run;
@end
@implementation MineCACommitAction
- (instancetype)initWithBlock:(void (^)(void))block {
    if((self=[super init]))_callback=Block_copy(block);
    return self;
}
- (void)run {
    void (^block)(void)=_callback;
    _callback=NULL;
    @try { if(block)block(); }
    @finally { if(block)Block_release(block); }
}
- (void)dealloc { if(_callback)Block_release(_callback);[super dealloc]; }
@end
@interface MineCATransaction : NSObject {
@public NSMutableArray *layers,*commitActions,*deferredCompletions;
    NSMutableDictionary *values;MineCACompletion *completion;
    BOOL closedImplicit;
}
@end
@implementation MineCATransaction
- (instancetype)init{if((self=[super init])){layers=[NSMutableArray new];values=[NSMutableDictionary new];commitActions=[NSMutableArray new];deferredCompletions=[NSMutableArray new];}return self;}
- (void)dealloc{[layers release];[values release];[commitActions release];[deferredCompletions release];[completion release];[super dealloc];}
@end
static NSMutableArray *transactionStack(BOOL create){NSMutableDictionary *dict=NSThread.currentThread.threadDictionary;NSMutableArray *stack=dict[transactionKey];if(!stack&&create)dict[transactionKey]=stack=[NSMutableArray array];return stack;}
static MineCATransaction *currentTransaction(void){return transactionStack(NO).lastObject;}
static NSRecursiveLock *transactionLock(void){static NSRecursiveLock *lock;@synchronized(CATransaction.class){if(!lock)lock=[NSRecursiveLock new];}return lock;}
static void flushTransactionWork(MineCATransaction *ctx,BOOL implicit) {
    NSArray *actions;
    @synchronized(ctx) {
        if(implicit&&ctx->closedImplicit)return;
        if(implicit)ctx->closedImplicit=YES;
        actions=[ctx->commitActions copy];
        [ctx->commitActions removeAllObjects];
    }
    @try { for(MineCACommitAction *action in actions)[action run]; }
    @finally { [actions release]; }
    NSArray *layers=[ctx->layers copy];[ctx->layers removeAllObjects];
    @try { for(CALayer *layer in layers){[layer layoutIfNeeded];[layer displayIfNeeded];} }
    @finally { [layers release]; }
}
void mineCAAddTransactionCommitAction(void (^block)(void)) {
    if(!block)return;
    MineCACommitAction *action=[[MineCACommitAction alloc]initWithBlock:block];
    @try {
        MineCATransaction *ctx=currentTransaction();
        if(ctx){[ctx->commitActions addObject:action];return;}
        // This lookup must happen on the presenting thread, before any main
        // queue hop. The captured context can outlive a worker thread and is
        // never replaced by a transaction belonging to the main thread.
        NSMutableDictionary *dict=NSThread.currentThread.threadDictionary;
        BOOL schedule=NO;
        @synchronized(dict) {
            ctx=dict[implicitTransactionKey];
            @synchronized(ctx) {
                if(!ctx||ctx->closedImplicit) {
                    ctx=[[[MineCATransaction alloc]init]autorelease];
                    dict[implicitTransactionKey]=ctx;schedule=YES;
                }
                [ctx->commitActions addObject:action];
            }
        }
        if(schedule)[NSRunLoop.mainRunLoop performInModes:@[NSRunLoopCommonModes] block:^{
            flushTransactionWork(ctx,YES);
        }];
    } @finally { [action release]; }
}
@implementation CATransaction
+ (void)begin{NSMutableArray *stack=transactionStack(YES);MineCATransaction *ctx=[[[MineCATransaction alloc] init] autorelease];MineCATransaction *parent=stack.lastObject;if(parent)[ctx->values addEntriesFromDictionary:parent->values];[stack addObject:ctx];}
+ (void)commit {
    NSMutableArray *stack=transactionStack(NO);
    if(!stack.count)mineRaise(NSInternalInconsistencyException,@"Unbalanced CATransaction commit");
    MineCATransaction *ctx=[stack.lastObject retain];[stack removeLastObject];
    @try {
        MineCATransaction *parent=stack.lastObject;
        if(parent) {
            for(CALayer *layer in ctx->layers)
                if([parent->layers indexOfObjectIdenticalTo:layer]==NSNotFound)[parent->layers addObject:layer];
            [parent->commitActions addObjectsFromArray:ctx->commitActions];
            [parent->deferredCompletions addObjectsFromArray:ctx->deferredCompletions];
            if(ctx->completion)[parent->deferredCompletions addObject:ctx->completion];
            [ctx->commitActions removeAllObjects];[ctx->layers removeAllObjects];
        } else {
            flushTransactionWork(ctx,NO);
            for(MineCACompletion *completion in ctx->deferredCompletions)[completion finish];
            [ctx->completion finish];
        }
    } @finally { [ctx release]; }
}
+ (void)flush {
    NSArray *stack=[transactionStack(NO) copy];
    @try { for(MineCATransaction *ctx in stack)flushTransactionWork(ctx,NO); }
    @finally { [stack release]; }
    NSMutableDictionary *dict=NSThread.currentThread.threadDictionary;
    MineCATransaction *implicit;
    @synchronized(dict){implicit=[dict[implicitTransactionKey] retain];}
    @try { if(implicit)flushTransactionWork(implicit,YES); }
    @finally { [implicit release]; }
}
+ (void)lock{[transactionLock() lock];}
+ (void)unlock{[transactionLock() unlock];}
+ (id)valueForKey:(NSString *)key{MineCATransaction *ctx=currentTransaction();if([key isEqualToString:kCATransactionCompletionBlock])return ctx&&ctx->completion?(id)ctx->completion->callback:nil;id result=ctx?ctx->values[key]:nil;if(result)return result;if([key isEqualToString:kCATransactionAnimationDuration])return @.25;if([key isEqualToString:kCATransactionDisableActions])return @NO;return nil;}
+ (void)setValue:(id)value forKey:(NSString *)key{if([key isEqualToString:kCATransactionCompletionBlock]){[self setCompletionBlock:value];return;}MineCATransaction *ctx=currentTransaction();if(!ctx){[self begin];ctx=currentTransaction();}if(value)ctx->values[key]=value;else [ctx->values removeObjectForKey:key];}
+ (CFTimeInterval)animationDuration{return [[self valueForKey:kCATransactionAnimationDuration] doubleValue];}
+ (void)setAnimationDuration:(CFTimeInterval)value{if(!isfinite(value)||value<0)mineRaise(NSInvalidArgumentException,@"Invalid animation duration");[self setValue:@(value) forKey:kCATransactionAnimationDuration];}
+ (BOOL)disableActions{return [[self valueForKey:kCATransactionDisableActions] boolValue];}
+ (void)setDisableActions:(BOOL)value{[self setValue:@(value) forKey:kCATransactionDisableActions];}
+ (CAMediaTimingFunction *)animationTimingFunction{return [self valueForKey:kCATransactionAnimationTimingFunction];}
+ (void)setAnimationTimingFunction:(CAMediaTimingFunction *)value{[self setValue:value forKey:kCATransactionAnimationTimingFunction];}
+ (void (^)(void))completionBlock{MineCATransaction *ctx=currentTransaction();return ctx&&ctx->completion?ctx->completion->callback:nil;}
+ (void)setCompletionBlock:(void (^)(void))block{MineCATransaction *ctx=currentTransaction();if(!ctx){[self begin];ctx=currentTransaction();}MineCACompletion *old=ctx->completion;ctx->completion=nil;if(block){ctx->completion=[MineCACompletion new];ctx->completion->pending=1;ctx->completion->callback=Block_copy(block);}[old finish];[old release];}
@end

static double unit(double x){return x<0?0:x>1?1:x;}
static double timing(CAMediaTimingFunction *function,double x){if(!function)return x;float p[2],q[2];[function getControlPointAtIndex:1 values:p];[function getControlPointAtIndex:2 values:q];double lo=0,hi=1,t=x;for(int i=0;i<28;++i){double s=1-t,v=3*s*s*t*p[0]+3*s*t*t*q[0]+t*t*t;if(v<x)lo=t;else hi=t;t=(lo+hi)*.5;}double s=1-t;return 3*s*s*t*p[1]+3*s*t*t*q[1]+t*t*t;}
static double springUnit(CASpringAnimation *a,double t){
    double m=a.mass>0?a.mass:1,k=a.stiffness>0?a.stiffness:100,c=a.damping>=0?a.damping:10,v0=a.initialVelocity;
    double w0=sqrt(k/m),zeta=c/(2*sqrt(k*m));
    if(!(w0>0)||!isfinite(w0)||!isfinite(zeta)||t<=0)return t<=0?0:1;
    double x;
    if(zeta<1){double wd=w0*sqrt(1-zeta*zeta),A=1,B=(zeta*w0-v0)/wd;x=exp(-zeta*w0*t)*(A*cos(wd*t)+B*sin(wd*t));}
    else if(zeta==1){double A=1,B=w0-v0;x=(A+B*t)*exp(-w0*t);}
    else{double s=sqrt(zeta*zeta-1),r1=(-zeta+s)*w0,r2=(-zeta-s)*w0,A=(-v0-r2)/(r1-r2),B=1-A;x=A*exp(r1*t)+B*exp(r2*t);}
    return 1-x;
}
double mineCATimingFraction(CAAnimation *a,double time,BOOL *visible,BOOL *done){double d=a.duration;if(d<=0&&[a isKindOfClass:CASpringAnimation.class])d=[(CASpringAnimation *)a settlingDuration];double cycle=d*(a.autoreverses?2:1),total=cycle;if(a.repeatCount>0)total=cycle*a.repeatCount;if(a.repeatDuration>0)total=a.repeatDuration;double t=time*a.speed+a.timeOffset;BOOL before=t<0,after=cycle<=0||t>=total;*done=a.speed>=0?after:before;BOOL back=[a.fillMode isEqualToString:kCAFillModeBackwards]||[a.fillMode isEqualToString:kCAFillModeBoth],forward=[a.fillMode isEqualToString:kCAFillModeForwards]||[a.fillMode isEqualToString:kCAFillModeBoth];*visible=(!before&&!after)||(before&&back)||(after&&forward);if(before)t=0;if(after)t=total;if([a isKindOfClass:CASpringAnimation.class]){double c=d>0&&isfinite(cycle)?fmod(t,cycle):t;if(after&&t>0&&c==0)c=cycle;if(a.autoreverses&&d>0&&c>d)c=2*d-c;return springUnit((CASpringAnimation *)a,c);}double p;if(d<=0)p=1;else{double c=isfinite(cycle)?fmod(t,cycle):t;if(after&&t>0&&c==0)c=cycle;p=c/d;if(a.autoreverses&&p>1)p=2-p;}BOOL paced=[a isKindOfClass:CAKeyframeAnimation.class]&&([[(CAKeyframeAnimation *)a calculationMode] isEqualToString:kCAAnimationPaced]||[[(CAKeyframeAnimation *)a calculationMode] isEqualToString:kCAAnimationCubicPaced]);return paced?unit(p):timing(a.timingFunction,unit(p));}
id mineCAInterpolate(id a,id b,double t){if(!a)return b;if(!b)return a;if([a isKindOfClass:NSArray.class]&&[b isKindOfClass:NSArray.class]&&[a count]==[b count]){NSMutableArray *values=[NSMutableArray array];for(NSUInteger i=0;i<[a count];++i)[values addObject:mineCAInterpolate(a[i],b[i],t)];return values;}if([a isKindOfClass:NSNumber.class]&&[b isKindOfClass:NSNumber.class])return @([a doubleValue]+([b doubleValue]-[a doubleValue])*t);if([a isKindOfClass:NSValue.class]&&[b isKindOfClass:NSValue.class]&&!strcmp([a objCType],[b objCType])){const char *type=[a objCType];NSUInteger n=0;NSGetSizeAndAlignment(type,&n,NULL);if((!strcmp(type,@encode(CGPoint))||!strcmp(type,@encode(CGSize))||!strcmp(type,@encode(CGRect))||!strcmp(type,@encode(CATransform3D))||!strcmp(type,@encode(CGAffineTransform)))&&n<=sizeof(CATransform3D)){double x[16],y[16];[a getValue:x size:n];[b getValue:y size:n];for(NSUInteger i=0;i<n/sizeof(double);++i)x[i]+=(y[i]-x[i])*t;return [NSValue valueWithBytes:x objCType:type];}}if([(id)a isKindOfClass:(Class)CGColorGetTypeID()]&&[(id)b isKindOfClass:(Class)CGColorGetTypeID()]){CGColorSpaceRef space=CGColorSpaceCreateWithName(kCGColorSpaceSRGB);CGColorRef ca=CGColorCreateCopyByMatchingToColorSpace(space,kCGRenderingIntentDefault,(CGColorRef)a,NULL),cb=CGColorCreateCopyByMatchingToColorSpace(space,kCGRenderingIntentDefault,(CGColorRef)b,NULL);id result=b;if(ca&&cb){CGFloat c[4];const CGFloat *x=CGColorGetComponents(ca),*y=CGColorGetComponents(cb);for(int i=0;i<4;++i)c[i]=x[i]+(y[i]-x[i])*t;result=[(id)CGColorCreate(space,c) autorelease];}CGColorRelease(ca);CGColorRelease(cb);CGColorSpaceRelease(space);return result;}return t<1?a:b;}
static id addValues(id a,id b,double scale){if([a isKindOfClass:NSNumber.class]&&[b isKindOfClass:NSNumber.class])return @([a doubleValue]+[b doubleValue]*scale);if([a isKindOfClass:NSValue.class]&&[b isKindOfClass:NSValue.class]&&!strcmp([a objCType],[b objCType])){NSUInteger n=0;NSGetSizeAndAlignment([a objCType],&n,NULL);if(n<=128&&n%sizeof(double)==0){double x[16],y[16];[a getValue:x size:n];[b getValue:y size:n];for(NSUInteger i=0;i<n/sizeof(double);++i)x[i]+=scale*y[i];return [NSValue valueWithBytes:x objCType:[a objCType]];}}return a;}
@interface MineCAAnimationState : NSObject {
@public CAAnimation *animation;double start;BOOL started,stopped;NSMutableDictionary *underlying;NSArray *completions;
}
@end
@implementation MineCAAnimationState
- (void)dealloc{[animation release];[underlying release];[completions release];[super dealloc];}
@end
@interface MineCALayerClock : NSObject {
@public __weak CALayer *layer;
}
- (void)tick:(NSTimer *)timer;
@end
@implementation MineCALayerClock
- (void)tick:(NSTimer *)timer{[layer mineAnimationTick:timer];}
@end

@implementation CALayer {
 CALayer *_parent;__weak id _host;NSMutableArray *_children;BOOL _dirty,_layoutDirty,_presentation,_suppressActions,_mineDeferredCPUDisplay;
 __weak CALayer *_model;
 id _mineContentsCache;NSUInteger _mineContentsVersion;
 CGImageRef _mineRasterImage;id _mineRasterRepresentation,_mineGPURasterRepresentation;
 CGRect _mineRasterBounds;CGFloat _mineRasterScale;
 uint64_t _mineRasterGeneration,_mineSnapshotRasterGeneration;
 NSMutableDictionary *_animations;NSMutableArray *_animationOrder;NSTimer *_clock;MineCALayerClock *_clockTarget;
 NSString *_cornerCurve;NSUInteger _maskedCorners;
 CGPathRef _shadowPath;
 unsigned int _edgeAntialiasingMask;
 BOOL _allowsEdgeAntialiasing;
 BOOL _allowsDisplayCompositing;
 float _minificationFilterBias;
 id _compositingFilter;
 NSString *_contentsFormat;
 NSMutableDictionary *_extraValues;
}
+ (instancetype)layer{return [[[self alloc] init] autorelease];}
+ (id)defaultValueForKey:(NSString *)key{if([key isEqualToString:@"opacity"]||[key isEqualToString:@"contentsScale"]||[key isEqualToString:@"rasterizationScale"]||[key isEqualToString:@"speed"])return @1;if([key isEqualToString:@"shouldRasterize"])return @NO;if([key isEqualToString:@"anchorPoint"])return [NSValue valueWithPoint:(CGPoint){.5,.5}];if([key isEqualToString:@"cornerCurve"])return kCACornerCurveCircular;if([key isEqualToString:@"maskedCorners"])return @15;return nil;}
+ (id<CAAction>)defaultActionForKey:(NSString *)key{if([@[@"bounds",@"position",@"anchorPoint",@"opacity",@"transform",@"sublayerTransform",@"zPosition",@"rasterizationScale",@"shouldRasterize",@"backgroundColor",@"borderColor",@"borderWidth",@"cornerRadius",@"contents"] containsObject:key])return [CABasicAnimation animationWithKeyPath:key];return nil;}
+ (BOOL)needsDisplayForKey:(NSString *)key{return NO;}
- (instancetype)init{if((self=[super init])){_anchorPoint=(CGPoint){.5,.5};_contentsScale=1;_rasterizationScale=1;_opacity=1;_speed=1;_doubleSided=YES;_allowsGroupOpacity=YES;_transform=_sublayerTransform=CATransform3DIdentity;_contentsRect=_contentsCenter=(CGRect){{0,0},{1,1}};_shadowOffset=(CGSize){0,-3};_shadowRadius=3;_contentsGravity=[kCAGravityResize copy];_minificationFilter=[kCAFilterLinear copy];_magnificationFilter=[kCAFilterLinear copy];_fillMode=[kCAFillModeRemoved copy];_cornerCurve=[kCACornerCurveCircular copy];_maskedCorners=15;_edgeAntialiasingMask=15;_allowsEdgeAntialiasing=YES;_children=[NSMutableArray new];_animations=[NSMutableDictionary new];_animationOrder=[NSMutableArray new];}return self;}
- (id)valueForKey:(NSString *)key{if([key isEqualToString:@"transform"])return [NSValue valueWithCATransform3D:_transform];if([key isEqualToString:@"sublayerTransform"])return [NSValue valueWithCATransform3D:_sublayerTransform];if([key isEqualToString:@"backgroundColor"])return (id)_backgroundColor;if([key isEqualToString:@"borderColor"])return (id)_borderColor;if([key isEqualToString:@"shadowColor"])return (id)_shadowColor;return [super valueForKey:key];}
- (void)setValue:(id)value forKey:(NSString *)key{if([key isEqualToString:@"transform"]){self.transform=[value CATransform3DValue];return;}if([key isEqualToString:@"sublayerTransform"]){self.sublayerTransform=[value CATransform3DValue];return;}if([key isEqualToString:@"backgroundColor"]){self.backgroundColor=(CGColorRef)value;return;}if([key isEqualToString:@"borderColor"]){self.borderColor=(CGColorRef)value;return;}if([key isEqualToString:@"shadowColor"]){self.shadowColor=(CGColorRef)value;return;}[super setValue:value forKey:key];}
- (id)valueForUndefinedKey:(NSString *)key {
    if (!key) return nil;
    id stored = _extraValues[key];
    return stored ?: [[self class] defaultValueForKey:key];
}
- (void)setValue:(id)value forUndefinedKey:(NSString *)key {
    if (!key) return;
    if (value) {
        if (!_extraValues) _extraValues = [NSMutableDictionary new];
        _extraValues[key] = value;
    } else {
        [_extraValues removeObjectForKey:key];
    }
}
static id mineTransformComponent(CATransform3D t, NSString *sub) {
    if ([sub isEqualToString:@"rotation"] || [sub isEqualToString:@"rotation.z"]) return @(atan2(t.m12, t.m11));
    if ([sub isEqualToString:@"rotation.x"]) return @(atan2(t.m23, t.m22));
    if ([sub isEqualToString:@"rotation.y"]) return @(atan2(-t.m13, sqrt(t.m11*t.m11 + t.m12*t.m12)));
    if ([sub isEqualToString:@"scale"] || [sub isEqualToString:@"scale.x"]) return @(sqrt(t.m11*t.m11 + t.m12*t.m12 + t.m13*t.m13));
    if ([sub isEqualToString:@"scale.y"]) return @(sqrt(t.m21*t.m21 + t.m22*t.m22 + t.m23*t.m23));
    if ([sub isEqualToString:@"scale.z"]) return @(sqrt(t.m31*t.m31 + t.m32*t.m32 + t.m33*t.m33));
    if ([sub isEqualToString:@"translation"]) return [NSValue valueWithSize:(CGSize){t.m41, t.m42}];
    if ([sub isEqualToString:@"translation.x"]) return @(t.m41);
    if ([sub isEqualToString:@"translation.y"]) return @(t.m42);
    if ([sub isEqualToString:@"translation.z"]) return @(t.m43);
    return nil;
}
static BOOL mineSetTransformComponent(CATransform3D *t, NSString *sub, id value) {
    if ([sub isEqualToString:@"translation"]) {
        CGSize s = [value sizeValue];
        t->m41 = s.width; t->m42 = s.height;
        return YES;
    }
    double v = [value doubleValue];
    if ([sub isEqualToString:@"translation.x"]) { t->m41 = v; return YES; }
    if ([sub isEqualToString:@"translation.y"]) { t->m42 = v; return YES; }
    if ([sub isEqualToString:@"translation.z"]) { t->m43 = v; return YES; }
    if ([sub isEqualToString:@"rotation"] || [sub isEqualToString:@"rotation.z"]) {
        double old = atan2(t->m12, t->m11);
        *t = CATransform3DRotate(*t, v - old, 0, 0, 1);
        return YES;
    }
    if ([sub isEqualToString:@"rotation.x"]) {
        double old = atan2(t->m23, t->m22);
        *t = CATransform3DRotate(*t, v - old, 1, 0, 0);
        return YES;
    }
    if ([sub isEqualToString:@"rotation.y"]) {
        double old = atan2(-t->m13, sqrt(t->m11*t->m11 + t->m12*t->m12));
        *t = CATransform3DRotate(*t, v - old, 0, 1, 0);
        return YES;
    }
    if ([sub isEqualToString:@"scale"] || [sub hasPrefix:@"scale."]) {
        NSString *axis = [sub substringFromIndex:5];
        double x = 1, y = 1, z = 1;
        if (!axis.length || [axis isEqualToString:@".x"]) {
            double old = sqrt(t->m11*t->m11 + t->m12*t->m12 + t->m13*t->m13);
            x = old ? v / old : v;
        }
        if (!axis.length || [axis isEqualToString:@".y"]) {
            double old = sqrt(t->m21*t->m21 + t->m22*t->m22 + t->m23*t->m23);
            y = old ? v / old : v;
        }
        if (!axis.length || [axis isEqualToString:@".z"]) {
            double old = sqrt(t->m31*t->m31 + t->m32*t->m32 + t->m33*t->m33);
            z = old ? v / old : v;
        }
        *t = CATransform3DScale(*t, x, y, z);
        return YES;
    }
    return NO;
}
static id mineRectComponent(CGRect r, NSString *sub) {
    if ([sub isEqualToString:@"origin"]) return [NSValue valueWithPoint:r.origin];
    if ([sub isEqualToString:@"size"]) return [NSValue valueWithSize:r.size];
    if ([sub isEqualToString:@"origin.x"] || [sub isEqualToString:@"x"]) return @(r.origin.x);
    if ([sub isEqualToString:@"origin.y"] || [sub isEqualToString:@"y"]) return @(r.origin.y);
    if ([sub isEqualToString:@"size.width"] || [sub isEqualToString:@"width"]) return @(r.size.width);
    if ([sub isEqualToString:@"size.height"] || [sub isEqualToString:@"height"]) return @(r.size.height);
    return nil;
}
static BOOL mineSetRectComponent(CGRect *r, NSString *sub, id value) {
    if ([sub isEqualToString:@"origin"]) { r->origin = [value pointValue]; return YES; }
    if ([sub isEqualToString:@"size"]) { r->size = [value sizeValue]; return YES; }
    if ([sub isEqualToString:@"origin.x"] || [sub isEqualToString:@"x"]) { r->origin.x = [value doubleValue]; return YES; }
    if ([sub isEqualToString:@"origin.y"] || [sub isEqualToString:@"y"]) { r->origin.y = [value doubleValue]; return YES; }
    if ([sub isEqualToString:@"size.width"] || [sub isEqualToString:@"width"]) { r->size.width = [value doubleValue]; return YES; }
    if ([sub isEqualToString:@"size.height"] || [sub isEqualToString:@"height"]) { r->size.height = [value doubleValue]; return YES; }
    return NO;
}
- (id)valueForKeyPath:(NSString *)keyPath {
    if ([keyPath hasPrefix:@"position."]) {
        NSString *sub = [keyPath substringFromIndex:9];
        if ([sub isEqualToString:@"x"]) return @(_position.x);
        if ([sub isEqualToString:@"y"]) return @(_position.y);
    } else if ([keyPath hasPrefix:@"anchorPoint."]) {
        NSString *sub = [keyPath substringFromIndex:12];
        if ([sub isEqualToString:@"x"]) return @(_anchorPoint.x);
        if ([sub isEqualToString:@"y"]) return @(_anchorPoint.y);
    } else if ([keyPath hasPrefix:@"shadowOffset."]) {
        NSString *sub = [keyPath substringFromIndex:13];
        if ([sub isEqualToString:@"width"]) return @(_shadowOffset.width);
        if ([sub isEqualToString:@"height"]) return @(_shadowOffset.height);
    } else if ([keyPath hasPrefix:@"bounds."]) {
        id v = mineRectComponent(_bounds, [keyPath substringFromIndex:7]);
        if (v) return v;
    } else if ([keyPath hasPrefix:@"frame."]) {
        id v = mineRectComponent(self.frame, [keyPath substringFromIndex:6]);
        if (v) return v;
    } else if ([keyPath hasPrefix:@"contentsRect."]) {
        id v = mineRectComponent(_contentsRect, [keyPath substringFromIndex:13]);
        if (v) return v;
    } else if ([keyPath hasPrefix:@"contentsCenter."]) {
        id v = mineRectComponent(_contentsCenter, [keyPath substringFromIndex:15]);
        if (v) return v;
    } else if ([keyPath hasPrefix:@"transform."]) {
        id v = mineTransformComponent(_transform, [keyPath substringFromIndex:10]);
        if (v) return v;
    } else if ([keyPath hasPrefix:@"sublayerTransform."]) {
        id v = mineTransformComponent(_sublayerTransform, [keyPath substringFromIndex:18]);
        if (v) return v;
    }
    return [super valueForKeyPath:keyPath];
}
- (void)setValue:(id)value forKeyPath:(NSString *)keyPath {
    if ([keyPath hasPrefix:@"position."]) {
        NSString *sub = [keyPath substringFromIndex:9];
        CGPoint p = _position;
        if ([sub isEqualToString:@"x"]) { p.x = [value doubleValue]; self.position = p; return; }
        if ([sub isEqualToString:@"y"]) { p.y = [value doubleValue]; self.position = p; return; }
    } else if ([keyPath hasPrefix:@"anchorPoint."]) {
        NSString *sub = [keyPath substringFromIndex:12];
        CGPoint p = _anchorPoint;
        if ([sub isEqualToString:@"x"]) { p.x = [value doubleValue]; self.anchorPoint = p; return; }
        if ([sub isEqualToString:@"y"]) { p.y = [value doubleValue]; self.anchorPoint = p; return; }
    } else if ([keyPath hasPrefix:@"shadowOffset."]) {
        NSString *sub = [keyPath substringFromIndex:13];
        CGSize s = _shadowOffset;
        if ([sub isEqualToString:@"width"]) { s.width = [value doubleValue]; self.shadowOffset = s; return; }
        if ([sub isEqualToString:@"height"]) { s.height = [value doubleValue]; self.shadowOffset = s; return; }
    } else if ([keyPath hasPrefix:@"bounds."]) {
        CGRect r = _bounds;
        if (mineSetRectComponent(&r, [keyPath substringFromIndex:7], value)) { self.bounds = r; return; }
    } else if ([keyPath hasPrefix:@"frame."]) {
        CGRect r = self.frame;
        if (mineSetRectComponent(&r, [keyPath substringFromIndex:6], value)) { self.frame = r; return; }
    } else if ([keyPath hasPrefix:@"contentsRect."]) {
        CGRect r = _contentsRect;
        if (mineSetRectComponent(&r, [keyPath substringFromIndex:13], value)) { self.contentsRect = r; return; }
    } else if ([keyPath hasPrefix:@"contentsCenter."]) {
        CGRect r = _contentsCenter;
        if (mineSetRectComponent(&r, [keyPath substringFromIndex:15], value)) { self.contentsCenter = r; return; }
    } else if ([keyPath hasPrefix:@"transform."]) {
        CATransform3D t = _transform;
        if (mineSetTransformComponent(&t, [keyPath substringFromIndex:10], value)) { self.transform = t; return; }
    } else if ([keyPath hasPrefix:@"sublayerTransform."]) {
        CATransform3D t = _sublayerTransform;
        if (mineSetTransformComponent(&t, [keyPath substringFromIndex:18], value)) { self.sublayerTransform = t; return; }
    }
    [super setValue:value forKeyPath:keyPath];
}
#define MINE_CA_LAYER_KEYS(X) X(bounds) X(position) X(anchorPoint) X(contentsScale) X(rasterizationScale) \
    X(shouldRasterize) X(contentsRect) X(contentsCenter) X(contentsGravity) X(zPosition) \
    X(anchorPointZ) X(opacity) X(hidden) X(opaque) X(masksToBounds) \
    X(geometryFlipped) X(doubleSided) X(allowsGroupOpacity) X(needsDisplayOnBoundsChange) X(drawsAsynchronously) X(name) \
    X(cornerRadius) X(borderWidth) X(shadowOpacity) X(shadowOffset) X(shadowRadius) \
    X(transform) X(sublayerTransform) X(minificationFilter) X(magnificationFilter) X(speed) \
    X(beginTime) X(duration) X(timeOffset) X(repeatCount) X(repeatDuration) \
    X(autoreverses) X(fillMode) X(actions) X(style) X(filters) \
    X(backgroundFilters) X(constraints)
- (NSArray *)mineLayerKeys {
#define MINE_CA_KEY(name) @#name,
    return @[MINE_CA_LAYER_KEYS(MINE_CA_KEY)];
#undef MINE_CA_KEY
}
- (instancetype)initWithLayer:(id)layer {
    if (!(self=[self init])) return nil;
    _suppressActions=YES;
    Class base=CALayer.class, src=object_getClass(layer), dst=object_getClass(self);
    // Preserve custom KVC and subclass-specific snapshot fields. The common
    // path invokes the same accessors without boxing each value through KVC.
    BOOL typed=(src==base && dst==base) ||
        (src && class_getMethodImplementation(dst,@selector(mineLayerKeys))==
                    class_getMethodImplementation(base,@selector(mineLayerKeys)) &&
                class_getMethodImplementation(src,@selector(valueForKey:))==
                    class_getMethodImplementation(base,@selector(valueForKey:)) &&
                class_getMethodImplementation(dst,@selector(setValue:forKey:))==
                    class_getMethodImplementation(base,@selector(setValue:forKey:)));
    if (typed) {
        CALayer *source=layer;
#define MINE_CA_COPY(name) self.name=source.name;
        MINE_CA_LAYER_KEYS(MINE_CA_COPY)
#undef MINE_CA_COPY
    } else {
        for (NSString *key in [self mineLayerKeys]) [self setValue:[layer valueForKey:key] forKey:key];
    }
    self.backgroundColor=[layer backgroundColor];
    self.borderColor=[layer borderColor];
    self.shadowColor=[layer shadowColor];
    self.contents=[layer contents];
    self.mask=[layer mask];
    self.layoutManager=[layer layoutManager];
    if ([layer isKindOfClass:CALayer.class]) {
        CALayer *srcLayer = (CALayer *)layer;
        [_cornerCurve release]; _cornerCurve = [srcLayer->_cornerCurve copy];
        _maskedCorners = srcLayer->_maskedCorners;
        CGPathRelease(_shadowPath); _shadowPath = srcLayer->_shadowPath ? CGPathRetain(srcLayer->_shadowPath) : NULL;
        _edgeAntialiasingMask = srcLayer->_edgeAntialiasingMask;
        _allowsEdgeAntialiasing = srcLayer->_allowsEdgeAntialiasing;
        _allowsDisplayCompositing = srcLayer->_allowsDisplayCompositing;
        _minificationFilterBias = srcLayer->_minificationFilterBias;
        [_compositingFilter release]; _compositingFilter = [srcLayer->_compositingFilter retain];
        [_contentsFormat release]; _contentsFormat = [srcLayer->_contentsFormat copy];
        if (srcLayer->_extraValues.count) {
            [_extraValues release];
            _extraValues = [srcLayer->_extraValues mutableCopy];
        }
    }
    _delegate=[layer delegate];
    _suppressActions=NO;
    return self;
}
#undef MINE_CA_LAYER_KEYS
+ (BOOL)supportsSecureCoding{return YES;}
- (Class)mineCodingClassForKey:(NSString *)key {
 static NSDictionary *schema;
 @synchronized(CALayer.class) {
  if(!schema) {
   NSMutableDictionary *fields=[NSMutableDictionary dictionary];
   for(NSString *name in @[@"bounds",@"position",@"anchorPoint",@"contentsRect",@"contentsCenter",@"shadowOffset",@"transform",@"sublayerTransform",@"startPoint",@"endPoint",@"tileSize"])fields[name]=NSValue.class;
   for(NSString *name in @[@"name",@"contentsGravity",@"minificationFilter",@"magnificationFilter",@"fillMode",@"cornerCurve",@"type",@"fillRule",@"lineCap",@"lineJoin",@"alignmentMode",@"truncationMode",@"scrollMode"])fields[name]=NSString.class;
   for(NSString *name in @[@"contentsScale",@"rasterizationScale",@"shouldRasterize",@"zPosition",@"anchorPointZ",@"opacity",@"hidden",@"opaque",@"masksToBounds",@"geometryFlipped",@"doubleSided",@"allowsGroupOpacity",@"needsDisplayOnBoundsChange",@"cornerRadius",@"maskedCorners",@"borderWidth",@"shadowOpacity",@"shadowRadius",@"speed",@"beginTime",@"duration",@"timeOffset",@"repeatCount",@"repeatDuration",@"autoreverses",@"lineWidth",@"miterLimit",@"strokeStart",@"strokeEnd",@"lineDashPhase",@"fontSize",@"wrapped",@"allowsFontSubpixelQuantization",@"levelsOfDetail",@"levelsOfDetailBias"])fields[name]=NSNumber.class;
   for(NSString *name in @[@"filters",@"backgroundFilters",@"constraints",@"colors",@"locations",@"lineDashPattern",@"sublayers"])fields[name]=NSArray.class;
   fields[@"actions"]=NSDictionary.class;fields[@"style"]=NSDictionary.class;
   fields[@"autoresizingMask"]=NSNumber.class;
   for(NSString *name in @[@"backgroundColor",@"borderColor",@"shadowColor"])fields[name]=(Class)CGColorGetTypeID();
   fields[@"delegate"]=NSNull.class;
   // CATextLayer accepts either plain or attributed text; it is the only
   // polymorphic scalar field in the built-in layer schemas.
   fields[@"string"]=NSAttributedString.class;
   schema=[fields copy];
  }
 }
 return schema[key];
}
- (NSSet *)mineCodingClassesForKey:(NSString *)key {
 Class expected=[self mineCodingClassForKey:key];
 if(!expected)mineRaise(NSInvalidUnarchiveOperationException,[NSString stringWithFormat:@"Unknown layer coding field %@",key]);
 if([key isEqualToString:@"delegate"])return [NSSet setWithArray:@[]];
 if(expected==NSValue.class)return [NSSet setWithArray:@[NSValue.class,NSClassFromString(@"LKNSValueCodingProxy")]];
 if(expected==(Class)CGColorGetTypeID())return [NSSet setWithArray:@[(Class)CGColorGetTypeID(),NSClassFromString(@"LKCGColorCodingProxy")]];
 Class arrayProxy=NSClassFromString(@"LKNSArrayCodingProxy");
 if([key isEqualToString:@"sublayers"])return [NSSet setWithArray:@[NSArray.class,CALayer.class,arrayProxy]];
 if([key isEqualToString:@"filters"]||[key isEqualToString:@"backgroundFilters"])return [NSSet setWithArray:@[NSArray.class,CAFilter.class,arrayProxy]];
 if([key isEqualToString:@"constraints"])return [NSSet setWithArray:@[NSArray.class,CAConstraint.class,arrayProxy]];
 if([key isEqualToString:@"colors"])return [NSSet setWithArray:@[NSArray.class,(Class)CGColorGetTypeID(),NSClassFromString(@"LKCGColorCodingProxy"),arrayProxy]];
 if(expected==NSArray.class)return [NSSet setWithArray:@[NSArray.class,NSNumber.class,arrayProxy]];
 if([key isEqualToString:@"actions"])return [NSSet setWithArray:@[NSDictionary.class,NSString.class,CAAnimation.class,NSNull.class]];
 if([key isEqualToString:@"style"])return [NSSet setWithArray:@[NSDictionary.class,NSArray.class,NSString.class,NSNumber.class,NSValue.class,NSData.class,NSDate.class,NSURL.class,NSNull.class,CAAnimation.class]];
 if([key isEqualToString:@"string"])return [NSSet setWithArray:@[NSString.class,NSAttributedString.class,NSArray.class,NSDictionary.class,NSNumber.class,NSValue.class,NSNull.class]];
 return [NSSet setWithObject:expected];
}
- (void)mineValidateCodingValue:(id)value forKey:(NSString *)key {
 Class expected=[self mineCodingClassForKey:key];
 BOOL text=[key isEqualToString:@"string"];
 if(!expected || (value && ![value isKindOfClass:expected] && !(text&&[value isKindOfClass:NSString.class])) ||
    (!value&&(expected==NSNumber.class||expected==NSValue.class)))
  mineRaise(NSInvalidUnarchiveOperationException,[NSString stringWithFormat:@"Invalid value type for layer field %@",key]);
 if(!value)return;
 if([key isEqualToString:@"delegate"])mineRaise(NSInvalidUnarchiveOperationException,@"Layer archive contains an unsupported delegate object");
 // Value ranges remain the public setters' contract. In particular the base
 // layer can store zero/nonfinite scale or timing values even when rendering
 // cannot rasterize them. Secure coding must preserve those program states.
 if(expected==NSValue.class) {
  const char *type=@encode(CGPoint);
  if([@[@"bounds",@"contentsRect",@"contentsCenter"] containsObject:key])type=@encode(CGRect);
  else if([key isEqualToString:@"shadowOffset"]||[key isEqualToString:@"tileSize"])type=@encode(CGSize);
  else if([key isEqualToString:@"transform"]||[key isEqualToString:@"sublayerTransform"])type=@encode(CATransform3D);
  if(strcmp([value objCType],type))mineRaise(NSInvalidUnarchiveOperationException,[NSString stringWithFormat:@"Invalid geometry type for layer field %@",key]);
 }
 if(expected==NSArray.class) {
  Class element=NSNumber.class;
  if([key isEqualToString:@"sublayers"])element=CALayer.class;
  else if([key isEqualToString:@"filters"]||[key isEqualToString:@"backgroundFilters"])element=CAFilter.class;
  else if([key isEqualToString:@"constraints"])element=CAConstraint.class;
  else if([key isEqualToString:@"colors"])element=(Class)CGColorGetTypeID();
  for(id entry in value) {
   if(![entry isKindOfClass:element])mineRaise(NSInvalidUnarchiveOperationException,[NSString stringWithFormat:@"Invalid element in layer field %@",key]);
  }
 }
 if(expected==NSDictionary.class)for(id name in value) {
  if(![name isKindOfClass:NSString.class])mineRaise(NSInvalidUnarchiveOperationException,@"Layer dictionary key must be a string");
  if([key isEqualToString:@"actions"]) {
   id action=value[name];
   if(action!=NSNull.null&&![action conformsToProtocol:@protocol(CAAction)])mineRaise(NSInvalidUnarchiveOperationException,@"Invalid layer action");
  }
 }
}
- (id)mineCodingValueForKey:(NSString *)key {
 if([key isEqualToString:@"backgroundColor"])return (id)self.backgroundColor;
 if([key isEqualToString:@"borderColor"])return (id)self.borderColor;
 if([key isEqualToString:@"shadowColor"])return (id)self.shadowColor;
 return [self valueForKey:key];
}
- (void)mineSetCodingValue:(id)value forKey:(NSString *)key {
 if([value isKindOfClass:NSClassFromString(@"CACodingProxy")])value=[value performSelector:@selector(decodedObject)];
 [self mineValidateCodingValue:value forKey:key];
 if([key isEqualToString:@"backgroundColor"])self.backgroundColor=(CGColorRef)value;
 else if([key isEqualToString:@"borderColor"])self.borderColor=(CGColorRef)value;
 else if([key isEqualToString:@"shadowColor"])self.shadowColor=(CGColorRef)value;
 else [self setValue:value forKey:key];
}
- (void)encodeWithCoder:(NSCoder *)coder {
 NSMutableArray *contents=[NSMutableArray arrayWithArray:[self mineLayerKeys]];
 for(NSString *key in [self mineLayerKeys]) {
  id value=[self valueForKey:key];[self mineValidateCodingValue:value forKey:key];
  [coder encodeObject:value forKey:key];
 }
 [coder encodeObject:@(self.autoresizingMask)forKey:@"autoresizingMask"];[contents addObject:@"autoresizingMask"];
 for(NSString *key in @[@"backgroundColor",@"borderColor",@"shadowColor"]) {
  id color=[self mineCodingValueForKey:key];
  if(color) {
   id proxy=[NSClassFromString(@"CACodingProxy")performSelector:@selector(codingProxyWithObject:)withObject:color];
   [coder encodeObject:proxy forKey:key];[contents addObject:key];
  }
 }
 [coder encodeObject:self.sublayers forKey:@"sublayers"];
 [contents addObject:@"sublayers"];[coder encodeObject:contents forKey:@"__CACodingContents"];
}
- (instancetype)initWithCoder:(NSCoder *)coder {
 if((self=[self init])) {
  _suppressActions=YES;BOOL failed=NO;
  @try {
   NSMutableArray *keys=[NSMutableArray arrayWithArray:[self mineLayerKeys]];
   [keys addObjectsFromArray:@[@"autoresizingMask",@"backgroundColor",@"borderColor",@"shadowColor",@"delegate",@"sublayers"]];
   if([coder containsValueForKey:@"__CACodingContents"]) {
    NSArray *contents=[coder decodeObjectOfClasses:[NSSet setWithArray:@[NSArray.class,NSString.class]]forKey:@"__CACodingContents"];
    if(coder.error){failed=YES;}
    else {
     if(![contents isKindOfClass:NSArray.class])mineRaise(NSInvalidUnarchiveOperationException,@"Invalid layer coding contents list");
     for(id key in contents) {
      if(![key isKindOfClass:NSString.class]||![self mineCodingClassForKey:key])mineRaise(NSInvalidUnarchiveOperationException,@"Unknown layer coding contents field");
      if(![keys containsObject:key])[keys addObject:key];
     }
    }
   }
   for(NSString *key in keys)if(!failed&&[coder containsValueForKey:key]) {
    id value=[coder decodeObjectOfClasses:[self mineCodingClassesForKey:key] forKey:key];
    if(coder.error){failed=YES;break;}
    [self mineSetCodingValue:value forKey:key];
   }
  } @finally { _suppressActions=NO; }
  if(failed){[self release];return nil;}
 }
 return self;
}
- (BOOL)mineShouldRunImplicitActions {
    if (_presentation || _suppressActions || [CATransaction disableActions]) return NO;
    return currentTransaction() || _actions || [_delegate respondsToSelector:@selector(actionForLayer:forKey:)];
}
- (void)mineWillChange:(NSString *)key old:(id)old value:(id)value {
    if (old == value || [old isEqual:value]) return;
    id action = [self actionForKey:key];
    if ([action isKindOfClass:CABasicAnimation.class]) {
        CABasicAnimation *animation = [[action copy] autorelease];
        if (!animation.fromValue)
            animation.fromValue = [[self presentationLayer] mineAnimationValueForKeyPath:key] ?: old;
        if (!animation.toValue) animation.toValue = value;
        [self addAnimation:animation forKey:key];
    } else if (action && action != NSNull.null) {
        [action runActionForKey:key object:self arguments:nil];
    }
}
- (void)setContents:(id)value{if(value&&![value respondsToSelector:@selector(mineCopyLayerPixels)]&&![value respondsToSelector:@selector(layerContentsForContentsScale:)]&&![value isKindOfClass:(Class)CGImageGetTypeID()])mineRaise(NSInvalidArgumentException,[NSString stringWithFormat:@"Unsupported CALayer contents class %@",NSStringFromClass([value class])]);if ([self mineShouldRunImplicitActions]) [self mineWillChange:@"contents" old:_contents value:value];if(value!=_contents){if([_contents respondsToSelector:@selector(mineRemoveContentsObserver:)])[_contents mineRemoveContentsObserver:self];[_contents release];_contents=[value retain];if([_contents respondsToSelector:@selector(mineAddContentsObserver:)])[_contents mineAddContentsObserver:self];[_mineContentsCache release];_mineContentsCache=nil;}[self mineInvalidateHost];}
- (void)mineSurfaceContentsChanged{[self mineInvalidateHost];}
- (id)mineCachedContentsAtVersion:(NSUInteger)version{return version==_mineContentsVersion?_mineContentsCache:nil;}
- (void)mineCacheContents:(id)value version:(NSUInteger)version{[_mineContentsCache release];_mineContentsCache=[value retain];_mineContentsVersion=version;}
- (void)setOpacity:(float)value {
    float clamped = isnan(value) ? 0 : fmaxf(0, fminf(1, value));
    if (_opacity == clamped) return;
    if ([self mineShouldRunImplicitActions]) [self mineWillChange:@"opacity" old:@(_opacity) value:@(clamped)];
    _opacity = clamped;
    [self mineInvalidateComposite];
}
#define CA_SCALAR_SET(type,Name,key) \
- (void)set##Name:(type)value { \
    if (_##key == value) return; \
    if ([self mineShouldRunImplicitActions]) [self mineWillChange:@#key old:@(_##key) value:@(value)]; \
    _##key = value; \
    [self mineInvalidateHost]; \
}
CA_SCALAR_SET(double,ContentsScale,contentsScale)
CA_SCALAR_SET(float,ShadowOpacity,shadowOpacity)
CA_SCALAR_SET(CGFloat,ShadowRadius,shadowRadius)
CA_SCALAR_SET(BOOL,GeometryFlipped,geometryFlipped)
CA_SCALAR_SET(CGFloat,CornerRadius,cornerRadius)
CA_SCALAR_SET(CGFloat,BorderWidth,borderWidth)
CA_SCALAR_SET(BOOL,MasksToBounds,masksToBounds)
CA_SCALAR_SET(BOOL,Opaque,opaque)
#undef CA_SCALAR_SET
- (NSString *)cornerCurve { return _cornerCurve ?: kCACornerCurveCircular; }
- (void)setCornerCurve:(NSString *)value {
    NSString *copy=[(value ?: kCACornerCurveCircular) copy];
    [_cornerCurve release]; _cornerCurve=copy;
    [self mineInvalidateHost];
}
- (NSUInteger)maskedCorners { return _maskedCorners; }
- (void)setMaskedCorners:(NSUInteger)value { _maskedCorners=value; [self mineInvalidateHost]; }
- (CGPathRef)shadowPath { return _shadowPath; }
- (void)setShadowPath:(CGPathRef)path {
    if (path != _shadowPath) {
        if (path) CGPathRetain(path);
        CGPathRelease(_shadowPath);
        _shadowPath = path;
        [self mineInvalidateHost];
    }
}
- (unsigned int)edgeAntialiasingMask { return _edgeAntialiasingMask; }
- (void)setEdgeAntialiasingMask:(unsigned int)mask { _edgeAntialiasingMask = mask; }
- (BOOL)allowsEdgeAntialiasing { return _allowsEdgeAntialiasing; }
- (void)setAllowsEdgeAntialiasing:(BOOL)flag { _allowsEdgeAntialiasing = flag; }
- (BOOL)allowsDisplayCompositing { return _allowsDisplayCompositing; }
- (void)setAllowsDisplayCompositing:(BOOL)flag { _allowsDisplayCompositing = flag; }
- (float)minificationFilterBias { return _minificationFilterBias; }
- (void)setMinificationFilterBias:(float)bias { _minificationFilterBias = bias; }
- (id)compositingFilter { return _compositingFilter; }
- (void)setCompositingFilter:(id)filter {
    if (filter != _compositingFilter) {
        [_compositingFilter release];
        _compositingFilter = [filter retain];
        [self mineInvalidateHost];
    }
}
- (NSString *)contentsFormat { return _contentsFormat; }
- (void)setContentsFormat:(NSString *)format {
    if (format != _contentsFormat) {
        [_contentsFormat release];
        _contentsFormat = [format copy];
    }
}
- (BOOL)contentsAreFlipped {
    BOOL flipped = NO;
    for (CALayer *layer = self; layer; layer = layer->_parent)
        flipped ^= layer->_geometryFlipped;
    return flipped;
}
- (void)scrollPoint:(CGPoint)p {
    CGRect b = self.bounds;
    b.origin = p;
    self.bounds = b;
}
- (void)scrollRectToVisible:(CGRect)r { (void)r; }
- (void)setShouldRasterize:(BOOL)value {
    if(_shouldRasterize==value)return;
    if ([self mineShouldRunImplicitActions]) [self mineWillChange:@"shouldRasterize" old:@(_shouldRasterize) value:@(value)];
    _shouldRasterize=value;
    [self mineInvalidateHost];
    if(!value){[_mineGPURasterRepresentation release];_mineGPURasterRepresentation=nil;}
}
- (void)setRasterizationScale:(CGFloat)value {
    if (_rasterizationScale==value) return;
    if ([self mineShouldRunImplicitActions]) [self mineWillChange:@"rasterizationScale" old:@(_rasterizationScale) value:@(value)];
    _rasterizationScale=value;[self mineInvalidateHost];
}
- (void)setZPosition:(double)value {
    if (_zPosition == value) return;
    if ([self mineShouldRunImplicitActions]) [self mineWillChange:@"zPosition" old:@(_zPosition) value:@(value)];
    _zPosition = value;
    [self mineInvalidateComposite];
}
- (void)setHidden:(BOOL)value {
    if (_hidden == value) return;
    if ([self mineShouldRunImplicitActions]) [self mineWillChange:@"hidden" old:@(_hidden) value:@(value)];
    _hidden = value;
    [self mineInvalidateComposite];
}
- (void)setShadowOffset:(CGSize)value {
    if (CGSizeEqualToSize(_shadowOffset, value)) return;
    _shadowOffset = value;
    [self mineInvalidateHost];
}
- (void)setMinificationFilter:(NSString *)value {
    if ([_minificationFilter isEqual:value]) return;
    NSString *copy=[value copy];[_minificationFilter release];_minificationFilter=copy;
    [self mineInvalidateComposite];
}
- (void)setMagnificationFilter:(NSString *)value {
    if ([_magnificationFilter isEqual:value]) return;
    NSString *copy=[value copy];[_magnificationFilter release];_magnificationFilter=copy;
    [self mineInvalidateComposite];
}
- (void)setPosition:(CGPoint)position {
    if (CGPointEqualToPoint(_position, position)) return;
    if ([self mineShouldRunImplicitActions])
        [self mineWillChange:@"position" old:[NSValue valueWithPoint:_position] value:[NSValue valueWithPoint:position]];
    _position = position;
    [self mineInvalidateComposite];
}
- (void)setAnchorPoint:(CGPoint)point {
    if (CGPointEqualToPoint(_anchorPoint, point)) return;
    if ([self mineShouldRunImplicitActions])
        [self mineWillChange:@"anchorPoint" old:[NSValue valueWithPoint:_anchorPoint] value:[NSValue valueWithPoint:point]];
    _anchorPoint = point;
    [self mineInvalidateComposite];
}
- (void)setBounds:(CGRect)bounds {
    CGRect old = _bounds;
    if (CGRectEqualToRect(old,bounds)) return;
    if ([self mineShouldRunImplicitActions]) [self mineWillChange:@"bounds" old:[NSValue valueWithRect:old] value:[NSValue valueWithRect:bounds]];
    _bounds = bounds;
    if (!NSEqualRects(old, bounds)) {
        if (!_presentation && !_layoutManager && !_constraints.count && !NSEqualSizes(old.size, bounds.size))
            [self resizeSublayersWithOldSize:old.size];
        [self setNeedsLayout];
        if (_needsDisplayOnBoundsChange)
            [self setNeedsDisplay];
    }
    [self mineInvalidateHost];
}
- (CGRect)frame{return (CGRect){((CGPoint){_position.x-_bounds.size.width*_anchorPoint.x,_position.y-_bounds.size.height*_anchorPoint.y}),_bounds.size};}
- (void)setFrame:(CGRect)f{CGRect b=_bounds;b.size=f.size;self.bounds=b;self.position=(CGPoint){f.origin.x+f.size.width*_anchorPoint.x,f.origin.y+f.size.height*_anchorPoint.y};}
- (void)setTransform:(CATransform3D)transform {
    if (CATransform3DEqualToTransform(_transform, transform)) return;
    if ([self mineShouldRunImplicitActions])
        [self mineWillChange:@"transform" old:[NSValue valueWithCATransform3D:_transform] value:[NSValue valueWithCATransform3D:transform]];
    _transform = transform;
    [self mineInvalidateComposite];
}
- (void)setSublayerTransform:(CATransform3D)transform {
    if (CATransform3DEqualToTransform(_sublayerTransform, transform)) return;
    if ([self mineShouldRunImplicitActions])
        [self mineWillChange:@"sublayerTransform" old:[NSValue valueWithCATransform3D:_sublayerTransform] value:[NSValue valueWithCATransform3D:transform]];
    _sublayerTransform = transform;
    [self mineInvalidateHost];
}
- (void)setBackgroundColor:(CGColorRef)c{if ([self mineShouldRunImplicitActions]) [self mineWillChange:@"backgroundColor" old:(id)_backgroundColor value:(id)c];if(c!=_backgroundColor){CGColorRetain(c);CGColorRelease(_backgroundColor);_backgroundColor=c;[self setNeedsDisplay];}}
- (void)setBorderColor:(CGColorRef)c{if ([self mineShouldRunImplicitActions]) [self mineWillChange:@"borderColor" old:(id)_borderColor value:(id)c];if(c!=_borderColor){CGColorRetain(c);CGColorRelease(_borderColor);_borderColor=c;[self setNeedsDisplay];}}
- (void)setShadowColor:(CGColorRef)c{if(c!=_shadowColor){CGColorRetain(c);CGColorRelease(_shadowColor);_shadowColor=c;[self mineInvalidateHost];}}
- (CGAffineTransform)affineTransform{return CATransform3DGetAffineTransform(_transform);}
- (void)setAffineTransform:(CGAffineTransform)t{self.transform=CATransform3DMakeAffineTransform(t);}
- (CALayer *)superlayer{return _parent;}
- (NSArray *)sublayers{return _children.count?[[_children copy] autorelease]:nil;}
- (void)setSublayers:(NSArray *)layers {
    if (layers && ![layers isKindOfClass:NSArray.class])
        mineRaise(NSInvalidArgumentException, @"Sublayers must be an array");
    if ((!layers.count && !_children.count) || [layers isEqualToArray:_children]) return;
    NSArray *copy = [layers copy];
    @try {
        for (id layer in copy)
            if (![layer isKindOfClass:CALayer.class])
                mineRaise(NSInvalidArgumentException, @"Sublayers must contain layers");
        for (CALayer *layer in self.sublayers) [layer removeFromSuperlayer];
        for (CALayer *layer in copy) [self addSublayer:layer];
        [self setNeedsLayout];
        [self mineInvalidateHost];
    } @finally {
        [copy release];
    }
}
- (void)mineSetHost:(id)view{_host=view;}
- (id)mineHost{return _host;}
- (BOOL)mineIsComposited{for(CALayer *layer=self;layer;layer=layer->_parent)if(layer->_host)return YES;return NO;}
- (void)mineDiscardRaster {
    ++_mineRasterGeneration;
    CGImageRelease(_mineRasterImage);_mineRasterImage=NULL;
    [_mineRasterRepresentation release];_mineRasterRepresentation=nil;
    // The retained GPU attachment is redrawn at the next generation. Keep its
    // allocation when only child pixels changed; bounds/scale/context changes
    // are checked by the compositor before reuse.
}
- (void)mineInvalidateHost {
    if (_presentation) return;
    id host=nil;
    for (CALayer *p=self;p;p=p->_parent) {
        [p mineDiscardRaster];
        if (!host && p->_host) host=p->_host;
    }
    [host mineLayerNeedsDisplay];
}
- (void)mineInvalidateComposite {
    if (_presentation) return;
    // Position, transform and opacity apply when compositing this layer's
    // bitmap. They still invalidate any ancestor bitmap containing this layer.
    if (_parent) [_parent mineInvalidateHost];
    [_host mineLayerNeedsDisplay];
}
- (id)mineRasterRepresentationForImage:(CGImageRef)image {
    CALayer *owner=self.modelLayer ?: self;
    return owner->_mineRasterImage==image ? owner->_mineRasterRepresentation : nil;
}
- (CGRect)mineRasterLocalBounds { return mineRasterBounds(self); }
- (uint64_t)mineRasterGeneration { return (self.modelLayer ?: self)->_mineRasterGeneration; }
- (BOOL)mineRasterMayCache {
    CALayer *owner=self.modelLayer ?: self;
    return mineRasterCanCache(self) && (!_presentation || _mineSnapshotRasterGeneration==owner->_mineRasterGeneration);
}
- (id)mineGPURasterRepresentation { return [self mineRasterMayCache] ? (self.modelLayer ?: self)->_mineGPURasterRepresentation : nil; }
- (void)mineCacheGPURasterRepresentation:(id)value generation:(uint64_t)generation {
    CALayer *owner=self.modelLayer ?: self;
    if(generation!=owner->_mineRasterGeneration || ![self mineRasterMayCache])return;
    [value retain];[owner->_mineGPURasterRepresentation release];owner->_mineGPURasterRepresentation=value;
}
- (void)mineCacheRasterRepresentation:(id)value image:(CGImageRef)image {
    CALayer *owner=self.modelLayer ?: self;
    if (owner->_mineRasterImage!=image) return;
    [value retain];[owner->_mineRasterRepresentation release];owner->_mineRasterRepresentation=value;
}
- (CGImageRef)mineCopyRasterizedImage:(CGRect *)rect {
    CALayer *owner=self.modelLayer ?: self;
    CGRect bounds=mineRasterBounds(self);
    CGFloat scale=self.rasterizationScale;
    uint64_t generation=owner->_mineRasterGeneration;
    BOOL cache=mineRasterCanCache(self) && (!_presentation ||
        _mineSnapshotRasterGeneration==owner->_mineRasterGeneration);
    if (rect) *rect=bounds;
    if (cache && owner->_mineRasterImage && scale==owner->_mineRasterScale &&
        CGRectEqualToRect(bounds,owner->_mineRasterBounds)) return CGImageRetain(owner->_mineRasterImage);
    CGImageRef image=mineCopyRasterInRect(self,scale,bounds,YES);
    if (cache && image && owner->_mineRasterGeneration==generation) {
        CGImageRelease(owner->_mineRasterImage);owner->_mineRasterImage=CGImageRetain(image);
        [owner->_mineRasterRepresentation release];owner->_mineRasterRepresentation=nil;
        owner->_mineRasterBounds=bounds;owner->_mineRasterScale=scale;
    }
    return image;
}
- (void)addSublayer:(CALayer *)layer{[self insertSublayer:layer atIndex:(unsigned)_children.count];}
- (void)insertSublayer:(CALayer *)layer atIndex:(unsigned)index{if(!layer)return;if(index>_children.count)mineRaise(NSRangeException,@"Sublayer index out of bounds");for(CALayer *p=self;p;p=p->_parent)if(layer==p)mineRaise(NSInvalidArgumentException,@"Cycle in layer hierarchy");[layer retain];NSUInteger old=[_children indexOfObjectIdenticalTo:layer];if(old!=NSNotFound&&old<index)--index;[layer removeFromSuperlayer];[_children insertObject:layer atIndex:index];layer->_parent=self;[layer release];[self setNeedsLayout];[self mineInvalidateHost];}
- (void)insertSublayer:(CALayer *)layer below:(CALayer *)sibling{NSUInteger i=[_children indexOfObjectIdenticalTo:sibling];if(i==NSNotFound)mineRaise(NSInvalidArgumentException,@"Sibling is not in layer");[self insertSublayer:layer atIndex:(unsigned)i];}
- (void)insertSublayer:(CALayer *)layer above:(CALayer *)sibling{NSUInteger i=[_children indexOfObjectIdenticalTo:sibling];if(i==NSNotFound)mineRaise(NSInvalidArgumentException,@"Sibling is not in layer");[self insertSublayer:layer atIndex:(unsigned)i+1];}
- (void)replaceSublayer:(CALayer *)old with:(CALayer *)layer{NSUInteger i=[_children indexOfObjectIdenticalTo:old];if(i==NSNotFound)mineRaise(NSInvalidArgumentException,@"Replaced layer is not a sublayer");[old retain];[self insertSublayer:layer atIndex:(unsigned)i];[old removeFromSuperlayer];[old release];}
- (void)removeFromSuperlayer{if(!_parent)return;[self retain];CALayer *old=_parent;_parent=nil;[old->_children removeObjectIdenticalTo:self];[old setNeedsLayout];[old mineInvalidateHost];[self autorelease];}
- (void)setNeedsDisplay{_dirty=YES;MineCATransaction *ctx=currentTransaction();if(ctx&&[ctx->layers indexOfObjectIdenticalTo:self]==NSNotFound)[ctx->layers addObject:self];[self mineInvalidateHost];}
- (void)setNeedsDisplayInRect:(CGRect)rect{[self setNeedsDisplay];}
- (BOOL)needsDisplay{return _dirty;}
- (void)displayIfNeeded{if(_dirty||_mineDeferredCPUDisplay){_dirty=NO;_mineDeferredCPUDisplay=NO;[self display];}}
- (void)display {
    id delegate = self.delegate;
    if ([delegate respondsToSelector:@selector(displayLayer:)]) {
        [delegate displayLayer:self];
        return;
    }
    SEL draw = @selector(drawInContext:);
    if (![delegate respondsToSelector:@selector(drawLayer:inContext:)] &&
        class_getMethodImplementation(object_getClass(self), draw) ==
            class_getMethodImplementation(CALayer.class, draw))
        return;
    CGRect bounds = self.bounds;
    CGFloat scale = self.contentsScale;
    double width = ceil(bounds.size.width * scale), height = ceil(bounds.size.height * scale);
    if (!(scale > 0) || !(width > 0 && height > 0) ||
        width > INT32_MAX || height > INT32_MAX || width * height > (double)(SIZE_MAX / 4))
        return;
    CGColorSpaceRef color = CGColorSpaceCreateWithName(kCGColorSpaceSRGB);
    CGContextRef bitmap = CGBitmapContextCreate(NULL, (size_t)width, (size_t)height, 8, 0, color,
        kCGImageAlphaPremultipliedFirst | kCGBitmapByteOrder32Little);
    CGColorSpaceRelease(color);
    if (!bitmap) return;
    CGImageRef image = NULL;
    @try {
        if (self.contentsAreFlipped) {
            CGContextTranslateCTM(bitmap, 0, height);
            CGContextScaleCTM(bitmap, 1, -1);
        }
        CGContextScaleCTM(bitmap, width / bounds.size.width, height / bounds.size.height);
        CGContextTranslateCTM(bitmap, -bounds.origin.x, -bounds.origin.y);
        [self drawInContext:bitmap];
        image = CGBitmapContextCreateImage(bitmap);
        if (image) self.contents = (id)image;
    } @finally {
        CGImageRelease(image);
        CGContextRelease(bitmap);
    }
}
- (void)drawInContext:(CGContextRef)c{if([_delegate respondsToSelector:@selector(drawLayer:inContext:)])[_delegate drawLayer:self inContext:c];}
- (void)setNeedsLayout{_layoutDirty=YES;[self mineInvalidateHost];}
- (BOOL)needsLayout{return _layoutDirty;}
- (void)layoutIfNeeded{if(_layoutDirty){_layoutDirty=NO;[self layoutSublayers];}}
- (void)layoutSublayers{if([_delegate respondsToSelector:@selector(layoutSublayersOfLayer:)])[_delegate layoutSublayersOfLayer:self];else if([_layoutManager respondsToSelector:@selector(layoutSublayersOfLayer:)])[_layoutManager layoutSublayersOfLayer:self];}
- (CGSize)minePreferredFrameSizeForLocalSize:(CGSize)size {
    CGRect bounds=_bounds;bounds.size=size;
    CGPoint corners[4]={bounds.origin,{CGRectGetMaxX(bounds),CGRectGetMinY(bounds)},
        {CGRectGetMinX(bounds),CGRectGetMaxY(bounds)},{CGRectGetMaxX(bounds),CGRectGetMaxY(bounds)}};
    CGFloat minX=INFINITY,minY=INFINITY,maxX=-INFINITY,maxY=-INFINITY;
    for (unsigned i=0;i<4;++i) {
        CGPoint point=[self convertPoint:corners[i] toLayer:_parent];
        minX=fmin(minX,point.x);minY=fmin(minY,point.y);
        maxX=fmax(maxX,point.x);maxY=fmax(maxY,point.y);
    }
    return CGSizeMake(maxX-minX,maxY-minY);
}
- (CGSize)preferredFrameSize {
    if ([_layoutManager respondsToSelector:@selector(preferredSizeOfLayer:)])
        return [_layoutManager preferredSizeOfLayer:self];
    return [self minePreferredFrameSizeForLocalSize:_bounds.size];
}
- (void)resizeSublayersWithOldSize:(CGSize)oldSize {
    for (CALayer *layer in self.sublayers)
        [layer resizeWithOldSuperlayerSize:oldSize];
}
- (void)resizeWithOldSuperlayerSize:(CGSize)oldSize {
    if (_autoresizingMask && _parent)
        self.frame = mineAutoresizingFrame(self.frame, _parent.bounds, oldSize, _autoresizingMask);
}
- (void)mineDisplayTree{if(_hidden)return;[self layoutIfNeeded];[self displayIfNeeded];for(CALayer *child in self.sublayers)[child mineDisplayTree];}
- (void)mineDisplayTreeForGPU:(BOOL (^)(CALayer *))nativeDrawing {
    if(_hidden)return;
    [self layoutIfNeeded];
    if(nativeDrawing(self)) {
        // GPU primitives replace the built-in bitmap display. Preserve a
        // deferred CPU display without leaving needsDisplay set each frame.
        if(_dirty && _contents) {
            if([_contents respondsToSelector:@selector(mineRemoveContentsObserver:)])[_contents mineRemoveContentsObserver:self];
            [_contents release];_contents=nil;[_mineContentsCache release];_mineContentsCache=nil;
            [self mineInvalidateHost];
        }
        _dirty=NO;_mineDeferredCPUDisplay=YES;
    } else [self displayIfNeeded];
    for(CALayer *child in self.sublayers)[child mineDisplayTreeForGPU:nativeDrawing];
}
- (id<CAAction>)actionForKey:(NSString *)key{id action=nil;if([_delegate respondsToSelector:@selector(actionForLayer:forKey:)])action=[_delegate actionForLayer:self forKey:key];if(!action)action=_actions[key];if(!action)action=[_style[@"actions"] objectForKey:key];if(!action)action=[[self class] defaultActionForKey:key];return action==NSNull.null?nil:action;}
- (CFTimeInterval)mineLocalTime:(CFTimeInterval)t{if(_parent)t=[_parent mineLocalTime:t];return (t-_beginTime)*_speed+_timeOffset;}
- (CFTimeInterval)mineGlobalTime:(CFTimeInterval)t{if(_speed==0)return NAN;t=(t-_timeOffset)/_speed+_beginTime;return _parent?[_parent mineGlobalTime:t]:t;}
- (CFTimeInterval)convertTime:(CFTimeInterval)t fromLayer:(CALayer *)layer{return [self mineLocalTime:layer?[layer mineGlobalTime:t]:t];}
- (CFTimeInterval)convertTime:(CFTimeInterval)t toLayer:(CALayer *)layer{t=[self mineGlobalTime:t];return layer?[layer mineLocalTime:t]:t;}
- (CGPoint)mineGlobalPoint:(CGPoint)p{p.x-=_bounds.origin.x+_bounds.size.width*_anchorPoint.x;p.y-=_bounds.origin.y+_bounds.size.height*_anchorPoint.y;CGFloat w=p.x*_transform.m14+p.y*_transform.m24+_transform.m44;CGPoint v={p.x*_transform.m11+p.y*_transform.m21+_transform.m41,p.x*_transform.m12+p.y*_transform.m22+_transform.m42};if(w){v.x/=w;v.y/=w;}v.x+=_position.x;v.y+=_position.y;return _parent?[_parent mineGlobalPoint:v]:v;}
- (CGPoint)mineLocalPoint:(CGPoint)p{if(_parent)p=[_parent mineLocalPoint:p];p.x-=_position.x;p.y-=_position.y;CATransform3D t=CATransform3DInvert(_transform);CGFloat w=p.x*t.m14+p.y*t.m24+t.m44;CGPoint v={p.x*t.m11+p.y*t.m21+t.m41,p.x*t.m12+p.y*t.m22+t.m42};if(w){v.x/=w;v.y/=w;}v.x+=_bounds.origin.x+_bounds.size.width*_anchorPoint.x;v.y+=_bounds.origin.y+_bounds.size.height*_anchorPoint.y;return v;}
- (CGPoint)convertPoint:(CGPoint)p fromLayer:(CALayer *)layer{return [self mineLocalPoint:layer?[layer mineGlobalPoint:p]:p];}
- (CGPoint)convertPoint:(CGPoint)p toLayer:(CALayer *)layer{p=[self mineGlobalPoint:p];return layer?[layer mineLocalPoint:p]:p;}
- (CGRect)convertRect:(CGRect)r fromLayer:(CALayer *)layer{CGPoint p[4]={r.origin,{r.origin.x+r.size.width,r.origin.y},{r.origin.x,r.origin.y+r.size.height},{r.origin.x+r.size.width,r.origin.y+r.size.height}};CGFloat minx=INFINITY,miny=INFINITY,maxx=-INFINITY,maxy=-INFINITY;for(int i=0;i<4;++i){p[i]=[self convertPoint:p[i] fromLayer:layer];minx=fmin(minx,p[i].x);miny=fmin(miny,p[i].y);maxx=fmax(maxx,p[i].x);maxy=fmax(maxy,p[i].y);}return (CGRect){{minx,miny},{maxx-minx,maxy-miny}};}
- (CGRect)convertRect:(CGRect)r toLayer:(CALayer *)layer{return layer?[layer convertRect:r fromLayer:self]:[self mineGlobalRect:r];}
- (CGRect)visibleRect {
    CGRect visible = _bounds;
    for (CALayer *layer = self; layer; layer = layer->_parent) {
        if (layer.hidden || layer.opacity <= 0)
            return NSZeroRect;
        if (layer != self && layer.masksToBounds)
            visible = NSIntersectionRect(visible, [self convertRect:layer.bounds fromLayer:layer]);
        id host = layer->_host;
        if (host) {
            visible = NSIntersectionRect(visible, [self convertRect:[host visibleRect] fromLayer:layer]);
            break;
        }
    }
    return visible;
}
- (CGRect)mineGlobalRect:(CGRect)r{CGPoint p=[self mineGlobalPoint:r.origin],q=[self mineGlobalPoint:(CGPoint){r.origin.x+r.size.width,r.origin.y+r.size.height}];return (CGRect){{fmin(p.x,q.x),fmin(p.y,q.y)},{fabs(q.x-p.x),fabs(q.y-p.y)}};}
- (BOOL)containsPoint:(CGPoint)p{return CGRectContainsPoint(_bounds,p);}
- (CALayer *)hitTest:(CGPoint)p{if(_hidden||_opacity<=0)return nil;CGPoint q=[self convertPoint:p fromLayer:_parent];if(_masksToBounds&&![self containsPoint:q])return nil;for(CALayer *child in [_children reverseObjectEnumerator]){CALayer *hit=[child hitTest:q];if(hit)return hit;}return [self containsPoint:q]?self:nil;}
- (id)mineAnimationValueForKeyPath:(NSString *)key{
 if([key hasPrefix:@"position."]){return [key hasSuffix:@"x"]?@(_position.x):@(_position.y);}
 if([key hasPrefix:@"anchorPoint."]){return [key hasSuffix:@"x"]?@(_anchorPoint.x):@(_anchorPoint.y);}
 if([key isEqualToString:@"bounds.size.width"])return @(_bounds.size.width);
 if([key isEqualToString:@"bounds.size.height"])return @(_bounds.size.height);
 if([key isEqualToString:@"bounds.origin.x"])return @(_bounds.origin.x);
 if([key isEqualToString:@"bounds.origin.y"])return @(_bounds.origin.y);
 if([key isEqualToString:@"transform.rotation"]||[key isEqualToString:@"transform.rotation.z"])return @(atan2(_transform.m12,_transform.m11));
 if([key isEqualToString:@"transform.scale"]||[key isEqualToString:@"transform.scale.x"])return @(sqrt(_transform.m11*_transform.m11+_transform.m12*_transform.m12+_transform.m13*_transform.m13));
 if([key isEqualToString:@"transform.scale.y"])return @(sqrt(_transform.m21*_transform.m21+_transform.m22*_transform.m22+_transform.m23*_transform.m23));
 if([key isEqualToString:@"transform.scale.z"])return @(sqrt(_transform.m31*_transform.m31+_transform.m32*_transform.m32+_transform.m33*_transform.m33));
 if([key isEqualToString:@"transform.translation.x"])return @(_transform.m41);
 if([key isEqualToString:@"transform.translation.y"])return @(_transform.m42);
 if([key isEqualToString:@"transform.translation.z"])return @(_transform.m43);
 if([key isEqualToString:@"backgroundColor"])return (id)_backgroundColor;
 if([key isEqualToString:@"borderColor"])return (id)_borderColor;
 if([key isEqualToString:@"shadowColor"])return (id)_shadowColor;
 return [self valueForKeyPath:key];
}
- (void)mineSetAnimationValue:(id)value forKeyPath:(NSString *)key{
 if([key hasPrefix:@"position."]){CGPoint p=_position;if([key hasSuffix:@"x"])p.x=[value doubleValue];else p.y=[value doubleValue];self.position=p;return;}
 if([key hasPrefix:@"anchorPoint."]){CGPoint p=_anchorPoint;if([key hasSuffix:@"x"])p.x=[value doubleValue];else p.y=[value doubleValue];self.anchorPoint=p;return;}
 if([key hasPrefix:@"bounds."]){CGRect r=_bounds;if([key isEqualToString:@"bounds.size.width"])r.size.width=[value doubleValue];else if([key isEqualToString:@"bounds.size.height"])r.size.height=[value doubleValue];else if([key isEqualToString:@"bounds.origin.x"])r.origin.x=[value doubleValue];else if([key isEqualToString:@"bounds.origin.y"])r.origin.y=[value doubleValue];else{[self setValue:value forKeyPath:key];return;}self.bounds=r;return;}
 if([key hasPrefix:@"transform."]){double v=[value doubleValue];CATransform3D t=_transform;
 if([key isEqualToString:@"transform.rotation"]||[key isEqualToString:@"transform.rotation.z"]){double old=atan2(t.m12,t.m11);t=CATransform3DRotate(t,v-old,0,0,1);}
 else if([key hasPrefix:@"transform.scale"]){NSString *axis=[key substringFromIndex:15];double x=1,y=1,z=1;if(!axis.length||[axis isEqualToString:@".x"]){double old=[[self mineAnimationValueForKeyPath:@"transform.scale.x"] doubleValue];x=old?v/old:v;}if(!axis.length||[axis isEqualToString:@".y"]){double old=[[self mineAnimationValueForKeyPath:@"transform.scale.y"] doubleValue];y=old?v/old:v;}if(!axis.length||[axis isEqualToString:@".z"]){double old=[[self mineAnimationValueForKeyPath:@"transform.scale.z"] doubleValue];z=old?v/old:v;}t=CATransform3DScale(t,x,y,z);}
 else if([key isEqualToString:@"transform.translation.x"])t.m41=v;
 else if([key isEqualToString:@"transform.translation.y"])t.m42=v;
 else if([key isEqualToString:@"transform.translation.z"])t.m43=v;
 else{[self setValue:value forKeyPath:key];return;}self.transform=t;return;}
 if([key isEqualToString:@"backgroundColor"]){self.backgroundColor=(CGColorRef)value;return;}
 if([key isEqualToString:@"borderColor"]){self.borderColor=(CGColorRef)value;return;}
 if([key isEqualToString:@"shadowColor"]){self.shadowColor=(CGColorRef)value;return;}
 [self setValue:value forKeyPath:key];
}
static NSString *animationKeyPath(CAPropertyAnimation *animation) {
    NSString *key = animation.keyPath;
    CAValueFunction *function = animation.valueFunction;
    if ([key isEqualToString:@"transform"] && [function isKindOfClass:CAValueFunction.class] &&
        [function.name isEqualToString:kCAValueFunctionRotateZ])
        return @"transform.rotation.z";
    return key;
}
- (void)minePrepareAnimation:(CAAnimation *)animation base:(CALayer *)base{
 if([animation isKindOfClass:CAAnimationGroup.class]){for(CAAnimation *child in [(CAAnimationGroup *)animation animations]){if(child.duration==0)child.duration=animation.duration;[self minePrepareAnimation:child base:base];}return;}
 if ([animation isKindOfClass:CABasicAnimation.class]) {
     CABasicAnimation *basic = (CABasicAnimation *)animation;
     if (!basic.keyPath.length) mineRaise(NSInvalidArgumentException, @"Property animation needs a key path");
     id current = [base mineAnimationValueForKeyPath:animationKeyPath(basic)];
     if (!basic.fromValue && !basic.toValue) {
         basic.fromValue = current;
         basic.toValue = basic.byValue ? addValues(current, basic.byValue, 1) : current;
     } else if (!basic.fromValue) {
         basic.fromValue = basic.byValue ? addValues(basic.toValue, basic.byValue, -1) : current;
     } else if (!basic.toValue) {
         basic.toValue = basic.byValue ? addValues(basic.fromValue, basic.byValue, 1) : current;
     }
 }
 if([animation isKindOfClass:CAKeyframeAnimation.class]){CAKeyframeAnimation *a=(CAKeyframeAnimation *)animation;if(!a.keyPath.length)mineRaise(NSInvalidArgumentException,@"Keyframe animation needs a key path");if(a.path){NSData *path=mineCAKeyframePathData(a.path);[a setValue:path forKey:@"org.mine.CA.keyframePath"];if(a.keyTimes&&a.keyTimes.count!=mineCAKeyframePathSegmentCount(path)+1)mineRaise(NSInvalidArgumentException,@"Path keyframe times count differs from segment endpoints");}if(!a.path&&a.keyTimes&&a.keyTimes.count!=a.values.count)mineRaise(NSInvalidArgumentException,@"Keyframe times and values count differ");double last=-INFINITY;for(NSNumber *time in a.keyTimes){double t=time.doubleValue;if(t<0||t>1||t<last||!isfinite(t))mineRaise(NSInvalidArgumentException,@"Invalid keyframe times");last=t;}}
}
- (BOOL)mineNeedsDisplayClock { return NO; }
- (void)mineEnsureClock{
 if(_clock||_presentation||(!_animations.count&&![self mineNeedsDisplayClock]))return;
 if(!_clockTarget){_clockTarget=[MineCALayerClock new];_clockTarget->layer=self;}
 _clock=[[NSTimer timerWithTimeInterval:1.0/60 target:_clockTarget selector:@selector(tick:) userInfo:nil repeats:YES] retain];
 [NSRunLoop.currentRunLoop addTimer:_clock forMode:NSRunLoopCommonModes];
}
- (void)mineFinishState:(MineCAAnimationState *)state finished:(BOOL)finished{
 if(state->stopped)return;state->stopped=YES;
 NSArray *completions=[state->completions retain];
 @try{if([state->animation.delegate respondsToSelector:@selector(animationDidStop:finished:)])[state->animation.delegate animationDidStop:state->animation finished:finished];}
 @finally{for(MineCACompletion *completion in completions)[completion finish];[completions release];}
}
- (void)addAnimation:(CAAnimation *)animation forKey:(NSString *)key{
 if(![animation isKindOfClass:CAAnimation.class])mineRaise(NSInvalidArgumentException,@"Animation must be a CAAnimation");
 CAAnimation *copy=[animation copy];if(copy.duration==0)copy.duration=CATransaction.animationDuration;if(!copy.timingFunction)copy.timingFunction=CATransaction.animationTimingFunction;
 CALayer *base=[self presentationLayer]?:self;
 @try{[self minePrepareAnimation:copy base:base];}@catch(id exception){[copy release];@throw;}
 MineCAAnimationState *state=[MineCAAnimationState new];state->animation=copy;state->start=copy.beginTime==0?[self mineLocalTime:CACurrentMediaTime()]:copy.beginTime;
 NSMutableArray *completions=[NSMutableArray array];for(MineCATransaction *ctx in transactionStack(NO))if(ctx->completion){++ctx->completion->pending;[completions addObject:ctx->completion];}state->completions=[completions copy];
 NSString *actualKey=key?:[NSString stringWithFormat:@"org.mine.QuartzCore.animation.%p",state];
 [self removeAnimationForKey:actualKey];_animations[actualKey]=state;[_animationOrder addObject:actualKey];[state release];[self mineEnsureClock];[self mineInvalidateHost];
}
- (CAAnimation *)animationForKey:(NSString *)key{MineCAAnimationState *state=_animations[key];return state?state->animation:nil;}
- (NSArray *)animationKeys{return _animationOrder.count?[[_animationOrder copy] autorelease]:nil;}
- (void)removeAnimationForKey:(NSString *)key{if(!key)return;MineCAAnimationState *state=[_animations[key] retain];if(!state)return;[_animations removeObjectForKey:key];[_animationOrder removeObject:key];@try{[self mineFinishState:state finished:NO];}@finally{[state release];}[self mineInvalidateHost];if(!_animations.count&&![self mineNeedsDisplayClock]){[_clock invalidate];[_clock release];_clock=nil;}}
- (void)removeAllAnimations{for(NSString *key in self.animationKeys)[self removeAnimationForKey:key];}
- (void)mineAnimationTick:(NSTimer *)timer{
 [self retain];@try{double now=[self mineLocalTime:CACurrentMediaTime()];BOOL active=NO;for(NSString *key in self.animationKeys){MineCAAnimationState *state=[_animations[key] retain];if(!state)continue;@try{BOOL visible,done;mineCATimingFraction(state->animation,now-state->start,&visible,&done);if(now>=state->start&&!state->started){state->started=YES;if([state->animation.delegate respondsToSelector:@selector(animationDidStart:)])[state->animation.delegate animationDidStart:state->animation];}if(done){if(state->animation.removedOnCompletion&&_animations[key]==state){[_animations removeObjectForKey:key];[_animationOrder removeObject:key];}[self mineFinishState:state finished:YES];}else if(!state->stopped)active=YES;}@finally{[state release];}}[self mineInvalidateHost];if(!active&&![self mineNeedsDisplayClock]){[_clock invalidate];[_clock release];_clock=nil;}}@finally{[self release];}
}
- (void)mineApplyAnimation:(CAAnimation *)animation atTime:(double)time base:(CALayer *)base{
 BOOL visible,done;double t=mineCATimingFraction(animation,time,&visible,&done);if(!visible)return;
 if([animation isKindOfClass:CAAnimationGroup.class]){double local=t*animation.duration;for(CAAnimation *child in [(CAAnimationGroup *)animation animations])[self mineApplyAnimation:child atTime:local-child.beginTime base:base];return;}
 if ([animation isKindOfClass:CABasicAnimation.class]) {
     CABasicAnimation *basic = (CABasicAnimation *)animation;
     NSString *key = animationKeyPath(basic);
     id value = mineCAInterpolate(basic.fromValue, basic.toValue, t);
     if (basic.cumulative && basic.duration > 0) {
         double period = basic.duration * (basic.autoreverses ? 2 : 1);
         double cycles = floor(fmax(0, time * basic.speed + basic.timeOffset) / period);
         value = addValues(value, addValues(basic.toValue, basic.fromValue, -1), cycles);
     }
     if (basic.additive) value = addValues([base mineAnimationValueForKeyPath:key], value, 1);
     [self mineSetAnimationValue:value forKeyPath:key];
     return;
 }
 if([animation isKindOfClass:CAKeyframeAnimation.class]){CAKeyframeAnimation *a=(CAKeyframeAnimation *)animation;
 if(a.path){BOOL paced=[a.calculationMode isEqualToString:kCAAnimationPaced]||[a.calculationMode isEqualToString:kCAAnimationCubicPaced];double angle=0;CGPoint point=mineCAKeyframePathSample([a valueForKey:@"org.mine.CA.keyframePath"],t,a.keyTimes,paced,[a.calculationMode isEqualToString:kCAAnimationDiscrete],&angle);id value=[NSValue valueWithPoint:point];if(a.additive)value=addValues([base mineAnimationValueForKeyPath:a.keyPath],value,1);[self mineSetAnimationValue:value forKeyPath:a.keyPath];if(a.rotationMode){if([a.rotationMode isEqualToString:kCAAnimationRotateAutoReverse])angle+=3.141592653589793;self.transform=CATransform3DRotate(base.transform,angle,0,0,1);}return;}
 NSArray *values=a.values;NSUInteger n=values.count;if(!n)return;NSUInteger index=0;double local=0;if(n>1){if(a.keyTimes.count==n){while(index+1<n-1&&[a.keyTimes[index+1] doubleValue]<=t)++index;double lo=[a.keyTimes[index] doubleValue],hi=[a.keyTimes[index+1] doubleValue];local=hi>lo?unit((t-lo)/(hi-lo)):0;}else{double at=t*(n-1);index=(NSUInteger)floor(at);if(index>=n-1)index=n-2;local=at-index;}}id value=values[index];if(n>1&&![a.calculationMode isEqualToString:kCAAnimationDiscrete]){if(index<a.timingFunctions.count)local=timing(a.timingFunctions[index],local);if([a.calculationMode isEqualToString:kCAAnimationCubic]||[a.calculationMode isEqualToString:kCAAnimationCubicPaced]){id p0=values[index?index-1:0],p1=values[index],p2=values[index+1],p3=values[index+2<n?index+2:n-1];double v=local,u=v*v,w=u*v;id delta=addValues(addValues(addValues(p1,p0,-1),p2,0),p3,0);value=addValues(p1,addValues(p2,p0,-1),.5*v);delta=addValues(addValues(addValues(p0,p1,-2.5),p2,2),p3,-.5);value=addValues(value,delta,u);delta=addValues(addValues(addValues(p0,p1,-3),p2,3),p3,-1);value=addValues(value,delta,-.5*w);}else value=mineCAInterpolate(values[index],values[index+1],local);}if(a.additive)value=addValues([base mineAnimationValueForKeyPath:a.keyPath],value,1);[self mineSetAnimationValue:value forKeyPath:a.keyPath];return;}
 if([animation isKindOfClass:CATransition.class]){CATransition *transition=(CATransition *)animation;double p=transition.startProgress+(transition.endProgress-transition.startProgress)*t;if([transition.type isEqualToString:kCATransitionFade])self.opacity=base.opacity*p;else if([transition.type isEqualToString:kCATransitionMoveIn]||[transition.type isEqualToString:kCATransitionPush]||[transition.type isEqualToString:kCATransitionReveal]){CGPoint position=self.position;double f=[transition.type isEqualToString:kCATransitionReveal]?-p:1-p;if([transition.subtype isEqualToString:kCATransitionFromLeft])position.x-=self.bounds.size.width*f;else if([transition.subtype isEqualToString:kCATransitionFromTop])position.y+=self.bounds.size.height*f;else if([transition.subtype isEqualToString:kCATransitionFromBottom])position.y-=self.bounds.size.height*f;else position.x+=self.bounds.size.width*f;self.position=position;}return;}
}
- (CALayer *)minePresentationAtTime:(double)global{
 CALayer *p=[[[self class] alloc] initWithLayer:self];p->_presentation=YES;p->_model=self;p->_dirty=_dirty;p->_mineDeferredCPUDisplay=_mineDeferredCPUDisplay;p->_mineSnapshotRasterGeneration=_mineRasterGeneration;
 if (_animationOrder.count) {
     double now=[self mineLocalTime:global];
     for (NSString *key in _animationOrder) {
         MineCAAnimationState *state=_animations[key];
         if (state) [p mineApplyAnimation:state->animation atTime:now-state->start base:self];
     }
 }
 for(CALayer *child in _children){CALayer *copy=[child minePresentationAtTime:global];[p->_children addObject:copy];copy->_parent=p;[copy release];}
 return p;
}
- (CFTimeInterval)mineNextFrameTime:(CFTimeInterval)global {
    if (_hidden) return INFINITY;
    double next=INFINITY,local=[self mineLocalTime:global];
    double rate=[self mineLocalTime:global+1]-local;
    for (MineCAAnimationState *state in _animations.allValues) {
        CAAnimation *animation=state->animation;
        double position=(local-state->start)*animation.speed+animation.timeOffset;
        double velocity=rate*animation.speed;
        double end=animation.duration*(animation.autoreverses?2:1);
        if (animation.repeatCount>0) end*=animation.repeatCount;
        if (animation.repeatDuration>0) end=animation.repeatDuration;
        if (!velocity || end<=0) continue;
        if (position>=0 && position<end) return global;
        if (velocity>0 && position<0) next=fmin(next,global-position/velocity);
        if (velocity<0 && position>=end) next=fmin(next,global+(end-position)/velocity);
    }
    for (CALayer *child in _children) next=fmin(next,[child mineNextFrameTime:global]);
    return next;
}
- (instancetype)presentationLayer{return _presentation?self:[[self minePresentationAtTime:CACurrentMediaTime()] autorelease];}
- (instancetype)modelLayer{return _presentation?_model:self;}
- (void)setFilters:(NSArray *)filters {
    if (_filters != filters) {
        NSArray *old = _filters;
        _filters = [filters copy];
        [old release];
        [self mineInvalidateHost];
    }
}
- (void)mineRenderLayerContent:(CGContextRef)c {
 CALayer *p=self;CGRect bounds=p.bounds;
 if(p.backgroundColor){CGContextSetFillColorWithColor(c,p.backgroundColor);CGContextFillRect(c,bounds);}
 id contents=p->_mineDeferredCPUDisplay?nil:p.contents;if([contents respondsToSelector:@selector(layerContentsForContentsScale:)])contents=[contents layerContentsForContentsScale:p.contentsScale];
 if([contents isKindOfClass:(Class)CGImageGetTypeID()])CGContextDrawImage(c,bounds,(CGImageRef)contents);
 else if([contents respondsToSelector:@selector(mineCopyLayerPixels)]){NSData *pixels=[contents mineCopyLayerPixels];size_t w=[contents minePixelWidth],h=[contents minePixelHeight];if(pixels.length==w*h*4&&w&&h){CGColorSpaceRef space=CGColorSpaceCreateDeviceRGB();CGContextRef bitmap=CGBitmapContextCreate((void *)pixels.bytes,w,h,8,w*4,space,kCGImageAlphaPremultipliedLast);CGImageRef image=bitmap?CGBitmapContextCreateImage(bitmap):NULL;if(image)CGContextDrawImage(c,bounds,image);CGImageRelease(image);CGContextRelease(bitmap);CGColorSpaceRelease(space);}[pixels release];}
 if(!contents)[p drawInContext:c];
 if(p.borderWidth>0&&p.borderColor){CGFloat b=p.borderWidth;CGContextSetFillColorWithColor(c,p.borderColor);CGContextFillRect(c,(CGRect){bounds.origin,{bounds.size.width,b}});CGContextFillRect(c,(CGRect){{bounds.origin.x,bounds.origin.y+bounds.size.height-b},{bounds.size.width,b}});CGContextFillRect(c,(CGRect){bounds.origin,{b,bounds.size.height}});CGContextFillRect(c,(CGRect){{bounds.origin.x+bounds.size.width-b,bounds.origin.y},{b,bounds.size.height}});}
 if(p.masksToBounds)CGContextClipToRect(c,bounds);
 [p mineRenderSublayersInContext:c];
}
- (void)mineRenderSublayersInContext:(CGContextRef)context {
    NSArray *children=[self.sublayers sortedArrayUsingComparator:^NSComparisonResult(CALayer *a,CALayer *b) {
        return a.zPosition<b.zPosition ? NSOrderedAscending : a.zPosition>b.zPosition ? NSOrderedDescending : NSOrderedSame;
    }];
    for (CALayer *child in children) {
        CGContextSaveGState(context);
        @try {
            CGRect bounds=child.bounds;
            CGContextTranslateCTM(context,child.position.x,child.position.y);
            CGContextConcatCTM(context, child.affineTransform);
            CGContextTranslateCTM(context,-bounds.origin.x-bounds.size.width*child.anchorPoint.x,
                -bounds.origin.y-bounds.size.height*child.anchorPoint.y);
            [child renderInContext:context];
        } @finally { CGContextRestoreGState(context); }
    }
}
- (void)renderInContext:(CGContextRef)context {
    CALayer *layer = self.presentationLayer;
    if (layer.hidden || layer.opacity <= 0) return;
    CGContextSaveGState(context);
    @try {
        CGFloat alpha=mine_cgcontext_alpha(context)*layer.opacity;
        CGContextSetAlpha(context,alpha);
        if (layer.shouldRasterize) {
            CGRect bounds;
            CGImageRef image=mineCACopyRasterizedLayer(layer,&bounds);
            if (image) {
                @try {
                CGAffineTransform transform=CGContextGetCTM(context);
                CGFloat scale=fmax(hypot(transform.a,transform.b),hypot(transform.c,transform.d));
                NSString *filter=scale<layer.rasterizationScale ? layer.minificationFilter : layer.magnificationFilter;
                CGContextSetInterpolationQuality(context,[filter isEqual:kCAFilterNearest] ? kCGInterpolationNone : kCGInterpolationDefault);
                CGContextDrawImage(context,bounds,image);
                } @finally { CGImageRelease(image); }
            }
        } else if (mineCALayerHasMonochromeFilter(layer)) {
            CGAffineTransform transform = CGContextGetCTM(context);
            CGFloat scale = fmax(hypot(transform.a, transform.b), hypot(transform.c, transform.d));
            CGImageRef image = mineCACopyLayerRaster(layer, scale);
            if (image) {
                CGContextDrawImage(context, layer.bounds, image);
                CGImageRelease(image);
            }
        } else {
            BOOL group=layer.allowsGroupOpacity && alpha<1 && layer.sublayers.count;
            if (group) CGContextBeginTransparencyLayer(context,NULL);
            @try { [layer mineRenderLayerContent:context]; }
            @finally { if (group) CGContextEndTransparencyLayer(context); }
        }
    } @finally { CGContextRestoreGState(context); }
}
- (void)dealloc{[_clock invalidate];[_clock release];if(_clockTarget)_clockTarget->layer=nil;[_clockTarget release];for(MineCAAnimationState *state in _animations.allValues)for(MineCACompletion *completion in state->completions)[completion finish];for(CALayer *child in _children)child->_parent=nil;[_animations release];[_animationOrder release];[_mineContentsCache release];CGImageRelease(_mineRasterImage);[_mineRasterRepresentation release];[_mineGPURasterRepresentation release];if([_contents respondsToSelector:@selector(mineRemoveContentsObserver:)])[_contents mineRemoveContentsObserver:self];[_contents release];[_children release];[_name release];[_contentsGravity release];[_minificationFilter release];[_magnificationFilter release];CGColorRelease(_backgroundColor);CGColorRelease(_borderColor);CGColorRelease(_shadowColor);[_mask release];[_actions release];[_style release];[_filters release];[_backgroundFilters release];[_constraints release];[_layoutManager release];[_fillMode release];[_cornerCurve release];CGPathRelease(_shadowPath);[_compositingFilter release];[_contentsFormat release];[_extraValues release];[super dealloc];}
@end

static CGRect mineRasterBounds(CALayer *layer) {
    CGRect bounds=layer.bounds;
    if (!layer.masksToBounds) {
        for (CALayer *child in layer.sublayers) {
            if (child.hidden || child.opacity<=0) continue;
            CGRect childBounds=[child convertRect:mineRasterBounds(child) toLayer:layer];
            bounds=CGRectUnion(bounds,childBounds);
        }
        if (layer.shadowOpacity>0 && CGColorGetAlpha(layer.shadowColor)>0) {
            CGFloat radius=fmax(0,layer.shadowRadius)*1.5;
            CGRect shadow=CGRectOffset(CGRectInset(bounds,-radius,-radius),layer.shadowOffset.width,layer.shadowOffset.height);
            bounds=CGRectUnion(bounds,shadow);
        }
    }
    return bounds;
}
static BOOL mineRasterCanCache(CALayer *layer) {
    CALayer *model=layer.modelLayer ?: layer;
    // Animated snapshots and mutable filter inputs are sampled afresh. Static
    // layers keep the bitmap on the model across presentation snapshot copies.
    if (model.animationKeys.count || [model mineNeedsDisplayClock] || layer.filters.count || layer.mask) return NO;
    for (CALayer *child in layer.sublayers) if (!mineRasterCanCache(child)) return NO;
    return YES;
}
static CGImageRef mineCopyRasterInRect(CALayer *layer,CGFloat scale,CGRect bounds,BOOL shadow) {
    if (!(scale > 0) || !isfinite(scale) || !isfinite(bounds.origin.x) || !isfinite(bounds.origin.y) ||
        !(bounds.size.width > 0) || !(bounds.size.height > 0)) return NULL;
    double width = ceil(bounds.size.width * scale), height = ceil(bounds.size.height * scale);
    if (width > INT32_MAX || height > INT32_MAX || width * height > (double)(SIZE_MAX / 4)) return NULL;
    CGColorSpaceRef color = CGColorSpaceCreateWithName(kCGColorSpaceSRGB);
    CGContextRef bitmap = CGBitmapContextCreate(NULL, (size_t)width, (size_t)height, 8, 0, color,
        kCGImageAlphaPremultipliedFirst | kCGBitmapByteOrder32Little);
    CGColorSpaceRelease(color);
    if (!bitmap) return NULL;
    @try {
        CGContextScaleCTM(bitmap, width / bounds.size.width, height / bounds.size.height);
        CGContextTranslateCTM(bitmap, -bounds.origin.x, -bounds.origin.y);
        [layer mineRenderLayerContent:bitmap];
        mineCAApplyLayerFilters(layer, bitmap);
        if (shadow && layer.shadowOpacity>0 && CGColorGetAlpha(layer.shadowColor)>0) {
            CGImageRef content=CGBitmapContextCreateImage(bitmap);
            if (!content) return NULL;
            CGColorRef color=CGColorCreateCopyWithAlpha(layer.shadowColor,
                CGColorGetAlpha(layer.shadowColor)*fmin(1,layer.shadowOpacity));
            @try {
                CGContextClearRect(bitmap,bounds);
                if (layer.masksToBounds) CGContextClipToRect(bitmap,layer.bounds);
                CGContextSetShadowWithColor(bitmap,layer.shadowOffset,fmax(0,layer.shadowRadius),color);
                CGContextDrawImage(bitmap,bounds,content);
            } @finally { CGColorRelease(color);CGImageRelease(content); }
        }
        return CGBitmapContextCreateImage(bitmap);
    } @finally { CGContextRelease(bitmap); }
}
CGImageRef mineCACopyLayerRaster(CALayer *layer, CGFloat scale) {
    return mineCopyRasterInRect(layer,scale,layer.bounds,NO);
}
CGImageRef mineCACopyRasterizedLayer(CALayer *layer, CGRect *bounds) {
    return [layer mineCopyRasterizedImage:bounds];
}
