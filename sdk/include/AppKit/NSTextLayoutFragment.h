/* SPDX-License-Identifier: MIT */
#pragma once
#import <AppKit/NSTextElement.h>
#import <AppKit/NSTextLineFragment.h>

@class NSTextLayoutManager, NSOperationQueue;
typedef NS_OPTIONS(NSUInteger, NSTextLayoutFragmentEnumerationOptions) {
    NSTextLayoutFragmentEnumerationOptionsNone = 0,
    NSTextLayoutFragmentEnumerationOptionsReverse = 1 << 0,
    NSTextLayoutFragmentEnumerationOptionsEstimatesSize = 1 << 1,
    NSTextLayoutFragmentEnumerationOptionsEnsuresLayout = 1 << 2,
    NSTextLayoutFragmentEnumerationOptionsEnsuresExtraLineFragment = 1 << 3
};
typedef NS_ENUM(NSUInteger, NSTextLayoutFragmentState) {
    NSTextLayoutFragmentStateNone,
    NSTextLayoutFragmentStateEstimatedUsageBounds,
    NSTextLayoutFragmentStateCalculatedUsageBounds,
    NSTextLayoutFragmentStateLayoutAvailable
};

@interface NSTextLayoutFragment : NSObject <NSSecureCoding>
- (instancetype)initWithTextElement:(NSTextElement *)element range:(NSTextRange *)range;
@property(readonly, weak) NSTextLayoutManager *textLayoutManager;
@property(readonly, weak) NSTextElement *textElement;
@property(readonly, retain) NSTextRange *rangeInElement;
@property(readonly, copy) NSArray<NSTextLineFragment *> *textLineFragments;
@property(retain) NSOperationQueue *layoutQueue;
@property(readonly) NSTextLayoutFragmentState state;
@property(readonly) CGRect layoutFragmentFrame, renderingSurfaceBounds;
@property(readonly) CGFloat leadingPadding, trailingPadding, topMargin, bottomMargin;
- (NSTextLineFragment *)textLineFragmentForVerticalOffset:(CGFloat)offset requiresExactMatch:(BOOL)exact;
- (NSTextLineFragment *)textLineFragmentForTextLocation:(id<NSTextLocation>)location isUpstreamAffinity:(BOOL)upstream;
- (void)invalidateLayout;
- (void)drawAtPoint:(CGPoint)point inContext:(CGContextRef)context;
@end
