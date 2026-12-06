/* SPDX-License-Identifier: MIT */
#pragma once
#import <AppKit/NSTextView.h>
@class NSLayoutManager, NSTextLayoutManager, NSTextView;
@interface NSTextContainer : NSObject
- (instancetype)initWithSize:(NSSize)size;
- (instancetype)initWithContainerSize:(NSSize)size;
@property(nonatomic) NSSize size;
@property(nonatomic) NSSize containerSize;
@property(nonatomic) CGFloat lineFragmentPadding;
@property(nonatomic) NSUInteger maximumNumberOfLines;
@property(nonatomic) NSLineBreakMode lineBreakMode;
@property(readonly, assign) NSLayoutManager *layoutManager;
@property(readonly, weak) NSTextLayoutManager *textLayoutManager;
- (void)replaceLayoutManager:(NSLayoutManager *)manager;
@property(nonatomic, assign) NSTextView *textView;
@property(nonatomic) BOOL widthTracksTextView, heightTracksTextView;
@end
