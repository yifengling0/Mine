/* SPDX-License-Identifier: MIT */
#pragma once
#import <AppKit/NSTextLayoutFragment.h>

@class NSTextViewportLayoutController, NSTextLayoutManager;
@protocol NSTextViewportLayoutControllerDelegate <NSObject>
- (CGRect)viewportBoundsForTextViewportLayoutController:(NSTextViewportLayoutController *)controller;
- (void)textViewportLayoutController:(NSTextViewportLayoutController *)controller
    configureRenderingSurfaceForTextLayoutFragment:(NSTextLayoutFragment *)fragment;
@optional
- (void)textViewportLayoutControllerWillLayout:(NSTextViewportLayoutController *)controller;
- (void)textViewportLayoutControllerDidLayout:(NSTextViewportLayoutController *)controller;
@end

@interface NSTextViewportLayoutController : NSObject
- (instancetype)initWithTextLayoutManager:(NSTextLayoutManager *)manager;
@property(weak) id<NSTextViewportLayoutControllerDelegate> delegate;
@property(readonly, weak) NSTextLayoutManager *textLayoutManager;
@property(readonly) CGRect viewportBounds;
@property(readonly, retain) NSTextRange *viewportRange;
- (void)layoutViewport;
- (CGFloat)relocateViewportToTextLocation:(id<NSTextLocation>)location;
- (void)adjustViewportByVerticalOffset:(CGFloat)offset;
@end
