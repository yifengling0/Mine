/* SPDX-License-Identifier: MIT */
#pragma once
#import <AppKit/NSLayoutConstraint.h>
#import <AppKit/NSView.h>
typedef NSInteger NSUserInterfaceLayoutOrientation, NSStackViewDistribution, NSStackViewGravity;
typedef float NSStackViewVisibilityPriority __attribute__((swift_wrapper(struct)));
#define NSStackViewVisibilityPriorityNotVisible ((NSStackViewVisibilityPriority)0)
#define NSStackViewVisibilityPriorityMustHold ((NSStackViewVisibilityPriority)1000)
enum {
    NSUserInterfaceLayoutOrientationHorizontal = 0,
    NSUserInterfaceLayoutOrientationVertical = 1
};
enum {
    NSStackViewDistributionGravityAreas = -1,
    NSStackViewDistributionFill = 0,
    NSStackViewDistributionFillEqually = 1,
    NSStackViewDistributionFillProportionally = 2,
    NSStackViewDistributionEqualSpacing = 3,
    NSStackViewDistributionEqualCentering = 4
};
enum {
    NSStackViewGravityLeading = 1,
    NSStackViewGravityCenter = 2,
    NSStackViewGravityTrailing = 3,
    NSStackViewGravityTop = 1,
    NSStackViewGravityBottom = 3
};
@interface NSStackView : NSView
+ (instancetype)stackViewWithViews:(NSArray<NSView *> *)views;
@property(nonatomic) NSUserInterfaceLayoutOrientation orientation;
@property(nonatomic) NSStackViewDistribution distribution;
@property(nonatomic) NSLayoutAttribute alignment;
@property(nonatomic) CGFloat spacing;
@property(nonatomic) NSEdgeInsets edgeInsets;
@property(nonatomic) BOOL detachesHiddenViews;
@property(readonly, copy) NSArray<NSView *> *arrangedSubviews, *detachedViews;
- (void)addArrangedSubview:(NSView *)view;
- (void)insertArrangedSubview:(NSView *)view atIndex:(NSUInteger)index;
- (void)removeArrangedSubview:(NSView *)view;
- (void)addView:(NSView *)view inGravity:(NSStackViewGravity)gravity;
- (void)setVisibilityPriority:(NSStackViewVisibilityPriority)priority forView:(NSView *)view;
- (NSStackViewVisibilityPriority)visibilityPriorityForView:(NSView *)view;
- (NSArray<NSView *> *)viewsInGravity:(NSStackViewGravity)gravity;
- (void)setViews:(NSArray<NSView *> *)views inGravity:(NSStackViewGravity)gravity;
@end
