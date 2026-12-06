/* SPDX-License-Identifier: MIT */
#pragma once
#import <AppKit/NSResponder.h>
#import <AppKit/NSAppearance.h>
#import <AppKit/NSAnimatablePropertyContainer.h>
@class NSWindow, CALayer, NSCursor, NSImage, NSBitmapImageRep, NSPasteboard, NSDraggingSession, NSDraggingItem, NSGestureRecognizer, NSShadow;
@class NSPressureConfiguration;
@protocol NSDraggingSource;
typedef NSInteger NSFocusRingType;
typedef NSInteger NSToolTipTag;
typedef NSInteger NSTrackingRectTag;
enum { NSFocusRingTypeDefault=0, NSFocusRingTypeNone=1, NSFocusRingTypeExterior=2 };
typedef NSUInteger NSTouchTypeMask;
enum { NSTouchTypeMaskDirect = 1UL << 0, NSTouchTypeMaskIndirect = 1UL << 1 };
typedef NSInteger NSUserInterfaceLayoutDirection;
enum { NSUserInterfaceLayoutDirectionLeftToRight=0, NSUserInterfaceLayoutDirectionRightToLeft=1 };
typedef NSUInteger NSAutoresizingMaskOptions;
enum {
    NSViewNotSizable = 0,
    NSViewMinXMargin = 1,
    NSViewWidthSizable = 2,
    NSViewMaxXMargin = 4,
    NSViewMinYMargin = 8,
    NSViewHeightSizable = 16,
    NSViewMaxYMargin = 32
};
typedef NSInteger NSWindowOrderingMode;
enum { NSWindowBelow = -1, NSWindowOut = 0, NSWindowAbove = 1 };
typedef NSInteger NSViewLayerContentsRedrawPolicy;
enum { NSViewLayerContentsRedrawNever, NSViewLayerContentsRedrawOnSetNeedsDisplay,
       NSViewLayerContentsRedrawDuringViewResize, NSViewLayerContentsRedrawBeforeViewResize,
       NSViewLayerContentsRedrawCrossfade };
typedef NSInteger NSViewLayerContentsPlacement;
enum { NSViewLayerContentsPlacementScaleAxesIndependently, NSViewLayerContentsPlacementScaleProportionallyToFit,
       NSViewLayerContentsPlacementScaleProportionallyToFill, NSViewLayerContentsPlacementCenter,
       NSViewLayerContentsPlacementTop, NSViewLayerContentsPlacementTopRight, NSViewLayerContentsPlacementRight,
       NSViewLayerContentsPlacementBottomRight, NSViewLayerContentsPlacementBottom,
       NSViewLayerContentsPlacementBottomLeft, NSViewLayerContentsPlacementLeft, NSViewLayerContentsPlacementTopLeft };
FOUNDATION_EXPORT NSNotificationName const NSViewFocusDidChangeNotification, NSViewGlobalFrameDidChangeNotification;
FOUNDATION_EXPORT NSNotificationName const NSViewDidUpdateTrackingAreasNotification;
@interface NSView : NSResponder <NSAppearanceCustomization, NSAnimatablePropertyContainer>
@property(nonatomic,copy) NSPressureConfiguration *pressureConfiguration;
@property NSTouchTypeMask allowedTouchTypes;
@property BOOL acceptsTouchEvents;
@property(nonatomic, copy) NSArray<NSGestureRecognizer *> *gestureRecognizers;
- (void)addGestureRecognizer:(NSGestureRecognizer *)recognizer;
- (void)removeGestureRecognizer:(NSGestureRecognizer *)recognizer;
@property(readonly) BOOL inLiveResize;
- (void)addCursorRect:(NSRect)rect cursor:(NSCursor *)cursor;
- (void)resetCursorRects;
- (void)discardCursorRects;
- (void)registerForDraggedTypes:(NSArray<NSString *> *)types;
- (void)unregisterDraggedTypes;
@property(readonly, copy) NSArray<NSString *> *registeredDraggedTypes;
- (instancetype)animator;
@property(nonatomic) CGFloat alphaValue;
@property(copy) NSShadow *shadow;
@property BOOL canDrawConcurrently;
@property BOOL canDrawSubviewsIntoLayer;
@property(readonly) BOOL allowsVibrancy;
@property(readonly) BOOL wantsDefaultClipping;
@property BOOL clipsToBounds;
@property(readonly) BOOL preservesContentDuringLiveResize;
- (void)prepareForReuse;
@property(copy) NSArray *contentFilters, *backgroundFilters;
@property(retain) id compositingFilter;
@property(nonatomic) NSFocusRingType focusRingType;
+ (NSFocusRingType)defaultFocusRingType;
@property(nonatomic, copy) NSString *toolTip;
- (NSToolTipTag)addToolTipRect:(NSRect)rect owner:(id)owner userData:(void *)data;
- (void)removeToolTip:(NSToolTipTag)tag;
- (void)removeAllToolTips;
- (instancetype)initWithFrame:(NSRect)rect;
- (NSSize)sizeThatFits:(NSSize)size;
@property NSRect frame, bounds;
@property(nonatomic) BOOL postsFrameChangedNotifications, postsBoundsChangedNotifications;
@property(readonly) NSEdgeInsets alignmentRectInsets;
- (NSRect)alignmentRectForFrame:(NSRect)frame;
- (NSRect)frameForAlignmentRect:(NSRect)alignmentRect;
@property(readonly) CGFloat firstBaselineOffsetFromTop, lastBaselineOffsetFromBottom;
@property(nonatomic) NSUserInterfaceLayoutDirection userInterfaceLayoutDirection;
@property(nonatomic) BOOL wantsLayer;
@property(nonatomic, retain) CALayer *layer;
@property(nonatomic) NSViewLayerContentsRedrawPolicy layerContentsRedrawPolicy;
@property(nonatomic) NSViewLayerContentsPlacement layerContentsPlacement;
@property(readonly) BOOL wantsUpdateLayer;
- (void)updateLayer;
- (CALayer *)makeBackingLayer;
@property(readonly) NSRect visibleRect;
- (void)setFrameOrigin:(NSPoint)origin;
- (void)setFrameSize:(NSSize)size;
- (void)setBoundsOrigin:(NSPoint)origin;
- (void)setBoundsSize:(NSSize)size;
- (void)translateOriginToPoint:(NSPoint)point;
@property(readonly, getter=isFlipped) BOOL flipped;
@property(readonly, getter=isOpaque) BOOL opaque;
@property(readonly) BOOL mouseDownCanMoveWindow;
@property(getter=isHidden) BOOL hidden;
@property(readonly, getter=isHiddenOrHasHiddenAncestor) BOOL hiddenOrHasHiddenAncestor;
@property BOOL autoresizesSubviews;
@property NSAutoresizingMaskOptions autoresizingMask;
- (void)resizeWithOldSuperviewSize:(NSSize)size;
- (void)resizeSubviewsWithOldSize:(NSSize)size;
@property(readonly, assign) NSWindow *window;
@property(readonly, assign) NSView *superview;
@property(nonatomic, assign) NSView *nextKeyView;
@property(readonly, assign) NSView *previousKeyView, *nextValidKeyView, *previousValidKeyView;
@property(readonly) BOOL canBecomeKeyView;
@property(copy) NSArray<NSView *> *subviews;
- (void)sortSubviewsUsingFunction:(NSComparisonResult (*)(NSView *, NSView *, void *))compare
                         context:(void *)context;
- (void)addSubview:(NSView *)view;
- (void)addSubview:(NSView *)view positioned:(NSWindowOrderingMode)place relativeTo:(NSView *)other;
- (void)replaceSubview:(NSView *)oldView with:(NSView *)newView;
- (void)removeFromSuperview;
- (void)removeFromSuperviewWithoutNeedingDisplay;
- (BOOL)isDescendantOf:(NSView *)view;
- (NSView *)ancestorSharedWithView:(NSView *)view;
- (void)viewWillMoveToSuperview:(NSView *)view;
- (void)viewDidMoveToSuperview;
- (void)viewWillStartLiveResize;
- (void)viewDidEndLiveResize;
- (void)viewWillMoveToWindow:(NSWindow *)window;
- (void)viewDidMoveToWindow;
- (void)viewDidChangeBackingProperties;
- (void)didAddSubview:(NSView *)view;
- (void)willRemoveSubview:(NSView *)view;
@property(readonly) NSInteger tag;
- (NSView *)viewWithTag:(NSInteger)tag;
- (NSPoint)convertPoint:(NSPoint)point toView:(NSView *)view;
- (NSPoint)convertPoint:(NSPoint)point fromView:(NSView *)view;
- (NSRect)convertRect:(NSRect)rect toView:(NSView *)view;
- (NSRect)convertRect:(NSRect)rect fromView:(NSView *)view;
- (NSRect)backingAlignedRect:(NSRect)rect options:(NSAlignmentOptions)options;
- (NSRect)centerScanRect:(NSRect)rect;
- (NSPoint)convertPointToBacking:(NSPoint)point;
- (NSPoint)convertPointFromBacking:(NSPoint)point;
- (NSRect)convertRectToBacking:(NSRect)rect;
- (NSRect)convertRectFromBacking:(NSRect)rect;
- (NSSize)convertSizeToBacking:(NSSize)size;
- (NSSize)convertSizeFromBacking:(NSSize)size;
- (NSPoint)convertPointToLayer:(NSPoint)point;
- (NSPoint)convertPointFromLayer:(NSPoint)point;
- (NSRect)convertRectToLayer:(NSRect)rect;
- (NSRect)convertRectFromLayer:(NSRect)rect;
- (NSSize)convertSizeToLayer:(NSSize)size;
- (NSSize)convertSizeFromLayer:(NSSize)size;
- (void)renewGState;
- (NSSize)convertSize:(NSSize)size toView:(NSView *)view;
- (NSSize)convertSize:(NSSize)size fromView:(NSView *)view;
- (BOOL)mouse:(NSPoint)point inRect:(NSRect)rect;
- (NSView *)hitTest:(NSPoint)point;
@property(readonly) BOOL needsPanelToBecomeKey;
@property BOOL needsDisplay;
- (void)setNeedsDisplayInRect:(NSRect)rect;
- (void)display;
- (void)displayIfNeeded;
- (NSBitmapImageRep *)bitmapImageRepForCachingDisplayInRect:(NSRect)rect;
- (void)cacheDisplayInRect:(NSRect)rect toBitmapImageRep:(NSBitmapImageRep *)bitmap;
- (void)drawRect:(NSRect)dirtyRect;
- (void)getRectsBeingDrawn:(const NSRect **)rects count:(NSInteger *)count;
@end
typedef NSString *NSUserInterfaceItemIdentifier;
@protocol NSUserInterfaceItemIdentification <NSObject>
@property(nonatomic,copy) NSUserInterfaceItemIdentifier identifier;
@end
@interface NSView (NSUserInterfaceItemIdentification) <NSUserInterfaceItemIdentification>
@end
@interface NSView (MineNibView)
- (instancetype)initWithCoder:(NSCoder *)coder;
@end
