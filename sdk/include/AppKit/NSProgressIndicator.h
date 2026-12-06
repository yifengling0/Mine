/* SPDX-License-Identifier: MIT */
#pragma once
#import <AppKit/NSControl.h>
typedef NSUInteger NSProgressIndicatorStyle;
enum {
    NSProgressIndicatorStyleBar = 0,
    NSProgressIndicatorStyleSpinning = 1,
    NSProgressIndicatorBarStyle = 0,
    NSProgressIndicatorSpinningStyle = 1
};
@interface NSProgressIndicator : NSView
@property(nonatomic) NSProgressIndicatorStyle style;
@property(nonatomic) NSControlSize controlSize;
@property(nonatomic, getter=isIndeterminate) BOOL indeterminate;
@property(nonatomic, getter=isDisplayedWhenStopped) BOOL displayedWhenStopped;
@property(nonatomic) BOOL usesThreadedAnimation;
@property(nonatomic) double doubleValue, minValue, maxValue;
- (void)sizeToFit;
- (void)incrementBy:(double)delta;
- (void)startAnimation:(id)sender;
- (void)stopAnimation:(id)sender;
@end
