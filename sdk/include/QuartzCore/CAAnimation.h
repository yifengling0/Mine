/* SPDX-License-Identifier: MIT */
#pragma once
#import <Foundation/NSArray.h>
#import <Foundation/NSValue.h>
#import <QuartzCore/CAMediaTiming.h>
#import <QuartzCore/CAMediaTimingFunction.h>
#include <CoreGraphics/CGPath.h>
@class CALayer,CAAnimation,CAValueFunction;
@protocol CAAction
- (void)runActionForKey:(NSString *)event object:(id)object arguments:(NSDictionary *)arguments;
@end
@protocol CAAnimationDelegate <NSObject>
@optional
- (void)animationDidStart:(CAAnimation *)animation;
- (void)animationDidStop:(CAAnimation *)animation finished:(BOOL)finished;
@end
@interface CAAnimation : NSObject <NSCopying,NSSecureCoding,CAMediaTiming,CAAction>
+ (instancetype)animation;
+ (id)defaultValueForKey:(NSString *)key;
+ (BOOL)needsDisplayForKey:(NSString *)key;
+ (BOOL)shouldArchiveValueForKey:(NSString *)key;
@property(nonatomic,retain) id<CAAnimationDelegate> delegate;
@property(nonatomic,retain) CAMediaTimingFunction *timingFunction;
@property(nonatomic,getter=isRemovedOnCompletion) BOOL removedOnCompletion;
@property(nonatomic) CFTimeInterval beginTime,duration,timeOffset,repeatDuration;
@property(nonatomic) float speed,repeatCount;
@property(nonatomic) BOOL autoreverses;
@property(nonatomic,copy) CAMediaTimingFillMode fillMode;
@property(nonatomic) CAFrameRateRange preferredFrameRateRange;
@end
@interface CAPropertyAnimation : CAAnimation
+ (instancetype)animationWithKeyPath:(NSString *)path;
@property(nonatomic,copy) NSString *keyPath;
@property(nonatomic,getter=isAdditive) BOOL additive;
@property(nonatomic,getter=isCumulative) BOOL cumulative;
@property(nonatomic,retain) CAValueFunction *valueFunction;
@end
FOUNDATION_EXPORT NSString *const kCAValueFunctionRotateZ;
@interface CAValueFunction : NSObject <NSCopying, NSSecureCoding>
+ (instancetype)functionWithName:(NSString *)name;
@property(readonly, copy) NSString *name;
@end
@interface CABasicAnimation : CAPropertyAnimation
@property(nonatomic,retain) id fromValue,toValue,byValue;
@end
@interface CASpringAnimation : CABasicAnimation
@property CGFloat mass,stiffness,damping,initialVelocity;
@property(readonly) CFTimeInterval settlingDuration;
@end
FOUNDATION_EXPORT NSString *const kCAAnimationLinear,*const kCAAnimationDiscrete,*const kCAAnimationPaced,*const kCAAnimationCubic,*const kCAAnimationCubicPaced;
FOUNDATION_EXPORT NSString *const kCAAnimationRotateAuto,*const kCAAnimationRotateAutoReverse;
@interface CAKeyframeAnimation : CAPropertyAnimation
@property(nonatomic,copy) NSArray *values,*keyTimes,*timingFunctions;
@property(nonatomic) CGPathRef path;
@property(nonatomic,copy) NSString *calculationMode,*rotationMode;
@property(nonatomic,copy) NSArray *tensionValues,*continuityValues,*biasValues;
@end
@interface CAAnimationGroup : CAAnimation
@property(nonatomic,copy) NSArray<CAAnimation *> *animations;
@end
FOUNDATION_EXPORT NSString *const kCATransitionFade,*const kCATransitionMoveIn,*const kCATransitionPush,*const kCATransitionReveal;
FOUNDATION_EXPORT NSString *const kCATransition;
FOUNDATION_EXPORT NSString *const kCATransitionFromRight,*const kCATransitionFromLeft,*const kCATransitionFromTop,*const kCATransitionFromBottom;
@interface CATransition : CAAnimation
@property(nonatomic,copy) NSString *type,*subtype;
@property(nonatomic) float startProgress,endProgress;
@property(nonatomic,retain) id filter;
@end
