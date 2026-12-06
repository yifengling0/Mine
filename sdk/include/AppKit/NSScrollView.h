/* SPDX-License-Identifier: MIT */
#pragma once
#import <AppKit/NSBox.h>
#import <AppKit/NSControl.h>
#import <AppKit/NSProgressIndicator.h>
@class NSScrollView, NSCursor, NSRulerView;
typedef NSInteger NSScrollerStyle, NSScrollerPart;
enum { NSScrollerStyleLegacy = 0, NSScrollerStyleOverlay = 1 };
typedef NS_ENUM(NSInteger, NSScrollElasticity) {
    NSScrollElasticityAutomatic = 0,
    NSScrollElasticityNone = 1,
    NSScrollElasticityAllowed = 2
};
FOUNDATION_EXPORT NSNotificationName const NSPreferredScrollerStyleDidChangeNotification;
FOUNDATION_EXPORT NSNotificationName const NSScrollViewDidLiveScrollNotification;
FOUNDATION_EXPORT NSNotificationName const NSScrollViewWillStartLiveScrollNotification,
    NSScrollViewDidEndLiveScrollNotification;
enum {
    NSScrollerNoPart = 0,
    NSScrollerDecrementPage,
    NSScrollerKnob,
    NSScrollerIncrementPage,
    NSScrollerDecrementLine,
    NSScrollerIncrementLine,
    NSScrollerKnobSlot
};
@interface NSScroller : NSControl
+ (BOOL)isCompatibleWithOverlayScrollers;
@property(nonatomic) CGFloat knobProportion;
@property(nonatomic) NSScrollerStyle scrollerStyle;
@property(nonatomic) NSInteger knobStyle;
@property(readonly) NSScrollerPart hitPart;
+ (CGFloat)scrollerWidth;
+ (NSScrollerStyle)preferredScrollerStyle;
+ (CGFloat)scrollerWidthForControlSize:(NSControlSize)size scrollerStyle:(NSScrollerStyle)style;
- (NSRect)rectForPart:(NSScrollerPart)part;
@end
@interface NSClipView : NSView
@property(nonatomic) BOOL copiesOnScroll;
@property(nonatomic, retain) NSView *documentView;
@property(nonatomic, retain) NSColor *backgroundColor;
@property(nonatomic) BOOL drawsBackground;
@property(nonatomic, retain) NSCursor *documentCursor;
@property(nonatomic) NSEdgeInsets contentInsets;
@property(nonatomic) BOOL automaticallyAdjustsContentInsets;
@property(readonly) NSRect documentRect, documentVisibleRect;
- (void)scrollToPoint:(NSPoint)point;
- (NSRect)constrainBoundsRect:(NSRect)rect;
@end
@interface NSScrollView : NSView
+ (Class)rulerViewClass;
+ (void)setRulerViewClass:(Class)rulerClass;
@property(nonatomic, retain) NSClipView *contentView;
@property(nonatomic, retain) NSView *documentView;
@property(nonatomic, retain) NSScroller *verticalScroller, *horizontalScroller;
@property(nonatomic) BOOL hasVerticalScroller, hasHorizontalScroller, autohidesScrollers,
    drawsBackground;
@property(nonatomic) BOOL hasHorizontalRuler, hasVerticalRuler, rulersVisible;
@property(nonatomic,retain) NSRulerView *horizontalRulerView, *verticalRulerView;
@property(nonatomic, retain) NSColor *backgroundColor;
@property(nonatomic) NSBorderType borderType;
@property(nonatomic) NSScrollerStyle scrollerStyle;
@property(nonatomic) NSInteger scrollerKnobStyle, findBarPosition;
@property(nonatomic) BOOL usesPredominantAxisScrolling, scrollsDynamically, allowsMagnification, automaticallyAdjustsContentInsets;
@property(nonatomic, getter=isFindBarVisible) BOOL findBarVisible;
@property(nonatomic) CGFloat magnification, minMagnification, maxMagnification, lineScroll, pageScroll;
@property(nonatomic) NSEdgeInsets contentInsets, scrollerInsets;
- (void)setMagnification:(CGFloat)magnification centeredAtPoint:(NSPoint)point;
- (void)magnifyToFitRect:(NSRect)rect;
@property(nonatomic) NSScrollElasticity horizontalScrollElasticity, verticalScrollElasticity;
@property(nonatomic) CGFloat verticalLineScroll, horizontalLineScroll, verticalPageScroll,
    horizontalPageScroll;
@property(nonatomic, retain) NSCursor *documentCursor;
@property(readonly) NSRect documentVisibleRect;
@property(readonly) NSSize contentSize;
- (void)tile;
- (void)reflectScrolledClipView:(NSClipView *)clip;
- (void)flashScrollers;
@end
@interface NSView (NSScrolling)
@property(readonly) NSScrollView *enclosingScrollView;
- (BOOL)scrollRectToVisible:(NSRect)rect;
- (void)scrollPoint:(NSPoint)point;
- (BOOL)autoscroll:(NSEvent *)event;
@end
