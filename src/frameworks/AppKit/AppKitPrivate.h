/* SPDX-License-Identifier: MIT */
#pragma once

#import <AppKit/AppKit.h>
#include <mine/font_abi.h>
#include <mine/window_abi.h>
#include <stdint.h>
@interface NSNib (MineStoryboard)
- (instancetype)mineInitWithURL:(NSURL *)url bundle:(NSBundle *)bundle;
- (BOOL)mineInstantiateWithOwner:(id)owner externalObjects:(NSDictionary *)externalObjects
                  topLevelObjects:(NSArray **)objects;
@end
@interface NSStoryboard (MineStartup)
- (BOOL)mineLoadMainMenuForApplication:(NSApplication *)app topLevelObjects:(NSArray **)objects;
@end
@interface NSViewController (MineStoryboard)
- (void)mineSetStoryboard:(NSStoryboard *)storyboard viewNib:(NSURL *)url
            externalObjects:(NSDictionary *)objects bundle:(NSBundle *)bundle;
@end
@interface NSWindowController (MineStoryboard)
- (void)mineSetStoryboard:(NSStoryboard *)storyboard;
@end
FOUNDATION_EXPORT id mineAppearanceCatalog(NSBundle *bundle, NSString *name);
FOUNDATION_EXPORT BOOL mineThemeColor(id catalog, NSString *name, CGFloat rgba[4]);
@interface NSAppearance (MineTheme)
- (BOOL)mineThemeColor:(NSString *)name components:(CGFloat *)values;
- (BOOL)mineIsDark;
- (BOOL)mineIsHighContrast;
@end
@interface NSGraphicsContext (MineAppearance)
- (NSAppearance *)mineColorAppearance;
@end
FOUNDATION_EXPORT NSImage *mineCatalogImage(NSBundle *bundle, NSString *name);
FOUNDATION_EXPORT BOOL mineCatalogColor(NSBundle *bundle, NSString *name, NSString *appearance, CGFloat rgba[4]);
FOUNDATION_EXPORT NSPoint mineAppKitMouseLocation(void);
FOUNDATION_EXPORT NSEvent *mineMonitorLocalEvent(NSEvent *event);
@interface NSControl (MineCellDrawing)
- (NSRect)mineFrameForCell:(NSCell *)cell;
@end
@interface NSCell (MineValueLayout)
- (BOOL)mineObjectValueAffectsIntrinsicContentSizeFrom:(id)previousValue;
@end
@interface NSCell (MineActionEvents)
- (NSEventMask)mineContinuousActionMask;
- (NSEventMask)mineActionMask;
- (BOOL)mineHasExplicitActionMask;
- (BOOL)mineSendsActionOnType:(NSEventType)type;
@end
@interface NSControl (MineTrackingActions)
- (BOOL)mineHandleIgnoredMultiClick:(NSEvent *)event;
- (void)mineRefreshTrackingTimer;
- (void)mineBeginTrackingActions;
- (void)mineEndTrackingActions;
- (void)mineTrackingPeriodicAction;
@end
@interface NSApplication (MineWindows)
+ (CGImageRef)mineQuartzCopyImageForWindowNumber:(NSInteger)number;
- (void)mineRegisterWindow:(NSWindow *)window number:(NSInteger)number;
- (void)mineUnregisterWindowNumber:(NSInteger)number;
- (void)mineSetActive:(BOOL)active;
- (void)mineRememberHiddenKey:(NSWindow *)window;
- (void)mineOrder:(NSWindow *)window front:(BOOL)front;
- (void)mineOrderWindowGroup:(NSArray *)windows root:(NSWindow *)root front:(BOOL)front relativeTo:(NSWindow *)relative;
- (void)mineSetKey:(NSWindow *)window;
- (void)mineSetMain:(NSWindow *)window;
- (void)mineScheduleDisplay;
- (void)minePublishOcclusionChange;
- (void)mineAttachDisplay;
- (BOOL)mineModalFinished;
- (BOOL)mineAllowsInput:(NSWindow *)window;
- (void)mineClosingModalWindow:(NSWindow *)window;
@end
@interface NSMenuItem (MineSectionHeader)
- (void)mineMarkAsSectionHeader;
@end
@interface NSMenu (MineValidation)
- (void)mineUpdateEnabledForItem:(NSMenuItem *)item;
- (void)minePrepareForTracking;
- (void)mineWillOpen;
- (void)mineDidClose;
- (void)mineWillHighlightItem:(NSMenuItem *)item;
@end
@interface NSWindow (MineSheetPlacement)
- (CGFloat)mineTitlebarHeight;
- (NSWindow *)mineSheetPresentationParent;
- (NSPoint)mineSheetTopLeft;
- (void)minePlaceSheetAbove:(NSWindow *)parent;
- (void)mineApplyPendingSheetPlacement;
- (BOOL)mineSheetFramePublishable;
- (void)minePositionAttachedSheets;
@end
@interface NSWindow (MineQuartzCapture)
- (CGImageRef)mineQuartzCopyImage;
@end
@interface NSWindow (MineWindowEvents)
- (void)mineLayoutChromeConstraints;
- (void)mineInvalidateKeyViewLoop;
- (void)mineInvalidateView:(NSView *)view rect:(NSRect)rect;
- (void)mineReceiveHostEvent:(const struct mine_window_event *)event;
- (NSWindow *)mineTransientParent;
- (NSWindow *)mineModalPresentationParent;
- (void)mineApplicationActiveChanged:(BOOL)active;
- (void)mineApplicationHiddenChanged:(BOOL)hidden;
- (void)mineRestoreDeactivatedSheets;
- (void)mineCloseSheets;
- (void)mineToolbarChanged;
- (NSEdgeInsets)mineToolbarInsets;
- (BOOL)mineUsesContentTitlebar;
@end
@interface NSToolbar (MineToolbar)
- (NSWindow *)mineWindow;
- (void)mineSetWindow:(NSWindow *)window;
- (NSView *)mineView;
- (CGFloat)mineHeight;
- (void)mineLayout;
@end
@interface NSView (MineViewTree)
- (NSString *)mineToolTipAtWindowPoint:(NSPoint)point;
- (void)_setDefaultKeyViewLoop;
- (void)mineSetOwnerController:(NSViewController *)controller;
- (NSViewController *)mineOwnerController;
- (void)mineVisibility:(BOOL)visible will:(BOOL)will;
- (NSCursor *)mineCursorAtWindowPoint:(NSPoint)point;
- (void)mineSetRootWindow:(NSWindow *)window;
- (BOOL)mineLayoutSubtreeBeforeDeadline:(uint64_t)deadline;
- (void)mineDrawTreeInContext:(NSGraphicsContext *)context;
- (void)mineDidCopyTranslucentPixels;
- (void)mineDrawTreeInContext:(NSGraphicsContext *)context windowDamage:(const NSRect *)damage;
- (void)mineLiveResizeChanged:(BOOL)resizing;
- (void)mineBackingPropertiesChanged:(BOOL)colorChanged;
@end
@interface NSSplitView (MineSplitLayout)
- (BOOL)mineUsesConstraintLayout;
@end
@interface NSGraphicsContext (MineBitmap)
+ (instancetype)mineContextWithPixels:(uint32_t *)pixels
                                width:(NSUInteger)width
                               height:(NSUInteger)height;
+ (instancetype)mineContextWithPixels:(uint32_t *)pixels
                                width:(NSUInteger)width
                               height:(NSUInteger)height
                         backingScale:(CGFloat)scale;
- (NSRect)mineWindowRectToDevice:(NSRect)rect;
- (void)mineSetView:(NSView *)view;
- (NSView *)mineDrawingView;
- (void)mineDrawGlyphs:(const struct mine_glyph *)glyphs
                 count:(uint32_t)count
                  font:(NSFont *)font
                    at:(NSPoint)point
                 color:(NSColor *)color;
@end
@interface NSFont (MineFontHandle)
- (uint64_t)mineFace;
- (BOOL)mineIsSystemFont;
- (NSAffineTransformStruct)mineTextTransform;
@end
@interface NSView (MineFrameChanges)
- (void)mineFrameDidChange;
- (void)minePostGlobalFrameChange;
@end
@interface NSColor (MineBitmap)
- (uint32_t)minePixel;
@end
@interface NSEvent (MineInput)
@property(nonatomic) uint32_t mineWaylandSerial;
@property(nonatomic, readonly) BOOL mineHostInput;
- (void)mineMarkHostInputWithSerial:(uint32_t)serial;
+ (NSEvent *)mineScrollAt:(NSPoint)point
                    flags:(NSEventModifierFlags)flags
                     time:(NSTimeInterval)time
                   window:(NSInteger)window
                   deltaX:(CGFloat)x
                   deltaY:(CGFloat)y
              scrollFlags:(uint32_t)scrollFlags;
- (void)mineSetButton:(NSInteger)button deltaX:(CGFloat)x deltaY:(CGFloat)y;
- (void)mineSetClickStage:(NSUInteger)stage transition:(NSUInteger)transition;
@end

FOUNDATION_EXPORT id mineAnimator(id target);
void mineAppKitSetPressedMouseButton(NSUInteger button,BOOL pressed);
void mineAppKitSetModifierFlags(NSEventModifierFlags flags);
FOUNDATION_EXPORT BOOL mineDrawOpenGLView(NSView *view,NSRect dirty);
FOUNDATION_EXPORT BOOL mineScreenUpdatesDisabled(void);
FOUNDATION_EXPORT void mineCompositeOpenGLView(NSView *view);
@interface NSResponder (MineTrackingKeyEquivalent)
- (BOOL)mineHandleTrackingKeyEquivalent:(NSEvent *)event;
- (BOOL)mineAcceptsUncapturedMouseUp;
@end
FOUNDATION_EXPORT id mineAccessibilityResolvedValue(id element,NSString *attribute);
FOUNDATION_EXPORT NSTimer *mineAnimationTimer(id target, SEL selector, NSTimeInterval interval,
                                              NSRunLoop *loop, NSArray *modes);

@interface NSImage (MineBundleResource)
- (void)mineDrawMaskInRect:(NSRect)rect;
+ (instancetype)mineImageNamed:(NSString *)name inBundle:(NSBundle *)bundle;
+ (instancetype)mineImageWithPremultipliedPixels:(const uint32_t *)pixels width:(NSUInteger)width height:(NSUInteger)height;
- (NSImage *)mineAtlasImageAtX:(NSUInteger)x bottom:(NSUInteger)y width:(NSUInteger)width height:(NSUInteger)height;
@end
@interface NSRunningApplication (MineWorkspaceApplications)
+ (NSArray *)mineRunningApplications;
@end
// Internal theme-cell metrics consumed by the existing NSButton renderer.
// Ordinary cells return NO; specialized framework-owned cells supply metrics.
typedef struct {
    NSEdgeInsets insets;
    CGFloat height, first, last, horizontalPadding, marker;
} MineButtonMetrics;
@interface NSButtonCell (MineThemeMetrics)
- (BOOL)mineGetThemeMetrics:(MineButtonMetrics *)metrics;
@end
@interface NSButtonCell (MinePointerTracking)
- (void)mineSetPointerInside:(BOOL)inside;
@end

@interface NSTableView (MineTableRows)
- (NSInteger)mineRowCount;
- (NSView *)mineViewForColumn:(NSTableColumn *)column row:(NSInteger)row;
- (void)mineDrawCellForColumn:(NSTableColumn *)column row:(NSInteger)row rect:(NSRect)rect view:(NSView *)view;
- (BOOL)mineShouldSelectRow:(NSInteger)row;
- (void)minePaintRow:(NSInteger)row view:(NSTableRowView *)view dirty:(NSRect)rect;
- (void)mineSelect:(NSIndexSet *)rows;
@end

@interface NSWindow (MineDefaultButton)
- (BOOL)mineIsDefaultButtonKey:(NSEvent *)event;
- (BOOL)minePerformDefaultButtonForEvent:(NSEvent *)event;
- (BOOL)mineDefaultButtonHasKeyAppearance:(NSButtonCell *)cell;
- (void)mineButtonCellKeyEquivalentChanged:(NSButtonCell *)cell wasReturn:(BOOL)wasReturn;
@end
