/* SPDX-License-Identifier: MIT */
#pragma once
#import <AppKit/NSView.h>
#import <AppKit/NSEvent.h>
@class NSColor, NSColorSpace, NSEvent, NSWindow, NSScreen, NSToolbar, NSButton;
@class NSViewController, NSWindowController, NSButtonCell;
@class NSText, NSMenuItem;
typedef NSInteger NSModalResponse;
enum { NSModalResponseOK=1, NSModalResponseCancel=0, NSModalResponseStop=-1000, NSModalResponseAbort=-1001, NSModalResponseContinue=-1002 };
typedef NSUInteger NSWindowStyleMask;
enum {
    NSWindowStyleMaskBorderless = 0,
    NSWindowStyleMaskTitled = 1,
    NSWindowStyleMaskClosable = 2,
    NSWindowStyleMaskMiniaturizable = 4,
    NSWindowStyleMaskResizable = 8,
    NSWindowStyleMaskUtilityWindow = 16,
    NSWindowStyleMaskDocModalWindow = 1 << 6,
    NSWindowStyleMaskNonactivatingPanel = 1 << 7,
    NSWindowStyleMaskHUDWindow = 1 << 13,
    NSWindowStyleMaskFullScreen = 1 << 14,
    NSWindowStyleMaskFullSizeContentView = 1 << 15
};
typedef NSUInteger NSBackingStoreType;
typedef int32_t NSWindowDepth;
enum { NSWindowDepthTwentyfourBitRGB = 520 };
typedef NSInteger NSWindowLevel;
enum { NSNormalWindowLevel=0,NSFloatingWindowLevel=3,NSModalPanelWindowLevel=8,NSPopUpMenuWindowLevel=101 };
typedef NSUInteger NSWindowCollectionBehavior;
typedef NSUInteger NSWindowOcclusionState;
typedef NS_OPTIONS(NSUInteger, NSWindowNumberListOptions) {
    NSWindowNumberListAllApplications = 1 << 0,
    NSWindowNumberListAllSpaces = 1 << 4,
};
enum { NSWindowOcclusionStateVisible = 1UL << 1 };
typedef NS_ENUM(NSUInteger, NSSelectionDirection) {
    NSDirectSelection = 0,
    NSSelectingNext = 1,
    NSSelectingPrevious = 2,
};
typedef NSInteger NSWindowTabbingMode;
enum { NSWindowTabbingModeAutomatic=0, NSWindowTabbingModePreferred=1, NSWindowTabbingModeDisallowed=2 };
typedef NSInteger NSWindowTitleVisibility;
enum { NSWindowTitleVisible=0, NSWindowTitleHidden=1 };
typedef NS_ENUM(NSInteger, NSWindowToolbarStyle) {
    NSWindowToolbarStyleAutomatic,
    NSWindowToolbarStyleExpanded,
    NSWindowToolbarStylePreference,
    NSWindowToolbarStyleUnified,
    NSWindowToolbarStyleUnifiedCompact,
};
typedef NSInteger NSWindowAnimationBehavior;
enum { NSWindowAnimationBehaviorDefault=0, NSWindowAnimationBehaviorNone=2,
    NSWindowAnimationBehaviorDocumentWindow=3, NSWindowAnimationBehaviorUtilityWindow=4,
    NSWindowAnimationBehaviorAlertPanel=5 };
enum { NSWindowCollectionBehaviorDefault=0,NSWindowCollectionBehaviorCanJoinAllSpaces=1,
    NSWindowCollectionBehaviorMoveToActiveSpace=2,NSWindowCollectionBehaviorFullScreenPrimary=1UL<<7,
    NSWindowCollectionBehaviorFullScreenAuxiliary=1UL<<8,NSWindowCollectionBehaviorFullScreenNone=1UL<<9 };
enum { NSBackingStoreRetained = 0, NSBackingStoreNonretained = 1, NSBackingStoreBuffered = 2 };
typedef NSUInteger NSWindowButton;
enum { NSWindowCloseButton=0,NSWindowMiniaturizeButton=1,NSWindowZoomButton=2,
    NSWindowToolbarButton=3,NSWindowDocumentIconButton=4,NSWindowDocumentVersionsButton=6,
    NSWindowFullScreenButton=7 };
FOUNDATION_EXPORT NSNotificationName const NSWindowWillCloseNotification;
FOUNDATION_EXPORT NSNotificationName const NSWindowDidUpdateNotification;
FOUNDATION_EXPORT NSNotificationName const NSWindowDidResizeNotification;
FOUNDATION_EXPORT NSNotificationName const NSWindowDidMoveNotification;
FOUNDATION_EXPORT NSNotificationName const NSWindowDidChangeBackingPropertiesNotification;
FOUNDATION_EXPORT NSNotificationName const NSWindowDidChangeOcclusionStateNotification;
FOUNDATION_EXPORT NSString *const NSBackingPropertyOldScaleFactorKey, *const NSBackingPropertyOldColorSpaceKey;
FOUNDATION_EXPORT NSNotificationName const NSWindowDidBecomeKeyNotification;
FOUNDATION_EXPORT NSNotificationName const NSWindowDidResignKeyNotification;
FOUNDATION_EXPORT NSNotificationName const NSWindowDidBecomeMainNotification, NSWindowDidResignMainNotification,
    NSWindowWillMoveNotification, NSWindowWillBeginSheetNotification, NSWindowDidEndSheetNotification;
FOUNDATION_EXPORT NSNotificationName const NSWindowWillMiniaturizeNotification,
    NSWindowDidMiniaturizeNotification,NSWindowDidDeminiaturizeNotification;
FOUNDATION_EXPORT NSNotificationName const NSWindowWillEnterFullScreenNotification,NSWindowDidEnterFullScreenNotification,
    NSWindowWillExitFullScreenNotification,NSWindowDidExitFullScreenNotification;
@protocol NSWindowDelegate <NSObject>
@optional
- (BOOL)windowShouldClose:(NSWindow *)sender;
- (void)windowWillClose:(NSNotification *)note;
- (void)windowDidResize:(NSNotification *)note;
- (NSSize)windowWillResize:(NSWindow *)sender toSize:(NSSize)frameSize;
- (void)windowDidMove:(NSNotification *)note;
- (void)windowDidChangeBackingProperties:(NSNotification *)note;
- (void)windowDidChangeOcclusionState:(NSNotification *)note;
- (void)windowDidBecomeKey:(NSNotification *)note;
- (void)windowDidResignKey:(NSNotification *)note;
- (void)windowDidBecomeMain:(NSNotification *)note;
- (void)windowDidResignMain:(NSNotification *)note;
- (void)windowWillMove:(NSNotification *)note;
- (void)windowWillBeginSheet:(NSNotification *)note;
- (void)windowDidEndSheet:(NSNotification *)note;
- (void)windowWillMiniaturize:(NSNotification *)note;
- (void)windowDidMiniaturize:(NSNotification *)note;
- (void)windowDidDeminiaturize:(NSNotification *)note;
- (void)windowWillEnterFullScreen:(NSNotification *)note;
- (void)windowDidEnterFullScreen:(NSNotification *)note;
- (void)windowWillExitFullScreen:(NSNotification *)note;
- (void)windowDidExitFullScreen:(NSNotification *)note;
@end
@class NSTitlebarAccessoryViewController;
typedef NSUInteger NSWindowSharingType;
enum { NSWindowSharingNone=0, NSWindowSharingReadOnly=1, NSWindowSharingReadWrite=2 };
@interface NSWindow : NSResponder <NSAppearanceCustomization, NSAnimatablePropertyContainer>
+ (NSArray<NSNumber *> *)windowNumbersWithOptions:(NSWindowNumberListOptions)options;
- (void)becomeMainWindow;
- (void)resignMainWindow;
- (instancetype)animator;
@property(nonatomic) CGFloat alphaValue;
@property(nonatomic,getter=isOpaque) BOOL opaque;
@property BOOL hasShadow;
@property BOOL ignoresMouseEvents;
- (void)invalidateCursorRectsForView:(NSView *)view;
@property(nonatomic, getter=isRestorable) BOOL restorable;
@property(assign) Class restorationClass;
@property(copy) NSString *identifier;
- (void)invalidateRestorableState;
- (void)encodeRestorableStateWithCoder:(NSCoder *)coder;
- (void)restoreStateWithCoder:(NSCoder *)coder;
+ (NSArray<NSString *> *)restorableStateKeyPaths;
- (void)disableSnapshotRestoration;
- (void)enableSnapshotRestoration;
@property BOOL canHide;
@property BOOL allowsConcurrentViewDrawing;
@property BOOL allowsToolTipsWhenApplicationIsInactive;
@property(getter=isAutodisplay) BOOL autodisplay;
@property BOOL preservesContentDuringLiveResize;
@property NSUInteger preferredBackingLocation;
@property(getter=isOneShot) BOOL oneShot;
@property(nonatomic, getter=isExcludedFromWindowsMenu) BOOL excludedFromWindowsMenu;
@property BOOL acceptsMouseMovedEvents;
@property(getter=isMovable) BOOL movable;
@property(getter=isMovableByWindowBackground) BOOL movableByWindowBackground;
- (void)performWindowDragWithEvent:(NSEvent *)event;
- (void)useOptimizedDrawing:(BOOL)flag;
@property(readonly, copy) NSString *frameAutosaveName;
- (BOOL)setFrameAutosaveName:(NSString *)name;
- (void)saveFrameUsingName:(NSString *)name;
- (BOOL)setFrameUsingName:(NSString *)name;
- (BOOL)setFrameUsingName:(NSString *)name force:(BOOL)force;
+ (void)removeFrameUsingName:(NSString *)name;
@property(readonly, copy) NSString *stringWithSavedFrame;
- (void)setFrameFromString:(NSString *)descriptor;
- (instancetype)initWithContentRect:(NSRect)contentRect
                          styleMask:(NSWindowStyleMask)style
                            backing:(NSBackingStoreType)backing
                              defer:(BOOL)defer;
@property(readonly) NSInteger windowNumber;
@property NSWindowStyleMask styleMask;
@property(nonatomic) NSWindowLevel level;
@property NSWindowSharingType sharingType;
@property NSWindowCollectionBehavior collectionBehavior;
@property(retain) NSColorSpace *colorSpace;
@property BOOL displaysWhenScreenProfileChanges;
@property NSWindowTabbingMode tabbingMode;
@property(class) BOOL allowsAutomaticWindowTabbing;
- (void)toggleFullScreen:(id)sender;
- (NSButton *)standardWindowButton:(NSWindowButton)button;
@property(nonatomic) BOOL titlebarAppearsTransparent;
@property NSWindowTitleVisibility titleVisibility;
@property NSWindowToolbarStyle toolbarStyle;
@property NSWindowAnimationBehavior animationBehavior;
@property(nonatomic,readonly,copy) NSArray<NSTitlebarAccessoryViewController *> *titlebarAccessoryViewControllers;
- (void)addTitlebarAccessoryViewController:(NSTitlebarAccessoryViewController *)controller;
- (void)insertTitlebarAccessoryViewController:(NSTitlebarAccessoryViewController *)controller atIndex:(NSInteger)index;
- (void)removeTitlebarAccessoryViewControllerAtIndex:(NSInteger)index;
- (void)performMiniaturize:(id)sender;
- (void)miniaturize:(id)sender;
- (void)deminiaturize:(id)sender;
@property(readonly,getter=isMiniaturized) BOOL miniaturized;
- (void)performZoom:(id)sender;
- (void)zoom:(id)sender;
@property(readonly,getter=isZoomed) BOOL zoomed;
- (BOOL)isZoomable;
@property(readonly) NSRect frame, contentLayoutRect;
@property(readonly) NSPoint mouseLocationOutsideOfEventStream;
@property NSSize contentMinSize, minSize, contentMaxSize, maxSize;
@property NSSize minFullScreenContentSize, maxFullScreenContentSize;
@property NSSize resizeIncrements;
@property(readonly) BOOL inLiveResize;
- (NSRect)frameRectForContentRect:(NSRect)contentRect;
- (void)recalculateKeyViewLoop;
- (void)selectNextKeyView:(id)sender;
- (void)selectPreviousKeyView:(id)sender;
- (void)selectKeyViewFollowingView:(NSView *)view;
- (void)selectKeyViewPrecedingView:(NSView *)view;
@property BOOL autorecalculatesKeyViewLoop;
@property(readonly) NSSelectionDirection keyViewSelectionDirection;
- (NSRect)contentRectForFrameRect:(NSRect)frameRect;
+ (NSRect)frameRectForContentRect:(NSRect)contentRect styleMask:(NSWindowStyleMask)style;
+ (NSRect)contentRectForFrameRect:(NSRect)frameRect styleMask:(NSWindowStyleMask)style;
@property(copy) NSString *title;
@property(getter=isDocumentEdited) BOOL documentEdited;
@property(copy) NSURL *representedURL;
@property(copy) NSString *representedFilename;
- (void)setTitleWithRepresentedFilename:(NSString *)filename;
@property(retain) NSView *contentView;
- (void)updateConstraintsIfNeeded;
- (void)layoutIfNeeded;
@property(retain) NSToolbar *toolbar;
- (void)toggleToolbarShown:(id)sender;
@property(retain) NSViewController *contentViewController;
@property(assign) NSWindowController *windowController;
@property(retain) NSColor *backgroundColor;
@property(assign) id<NSWindowDelegate> delegate;
@property(getter=isReleasedWhenClosed) BOOL releasedWhenClosed;
@property(readonly, getter=isVisible) BOOL visible;
- (void)setIsVisible:(BOOL)visible;
@property(readonly, getter=isOnActiveSpace) BOOL onActiveSpace;
@property(readonly) NSWindowOcclusionState occlusionState;
@property BOOL hidesOnDeactivate;
@property(readonly, getter=isKeyWindow) BOOL keyWindow;
@property(readonly, getter=isMainWindow) BOOL mainWindow;
@property(readonly) BOOL canBecomeKeyWindow, canBecomeMainWindow;
@property(readonly) BOOL worksWhenModal;
@property BOOL preventsApplicationTerminationWhenModal;
@property(retain) NSButtonCell *defaultButtonCell;
- (void)enableKeyEquivalentForDefaultButtonCell;
- (void)disableKeyEquivalentForDefaultButtonCell;
@property(readonly, assign) NSResponder *firstResponder;
@property(assign) NSView *initialFirstResponder;
- (BOOL)makeFirstResponder:(NSResponder *)responder;
- (void)setFrame:(NSRect)frame display:(BOOL)display;
- (void)setFrame:(NSRect)frame display:(BOOL)display animate:(BOOL)animate;
- (void)setFrameOrigin:(NSPoint)origin;
- (void)center;
- (void)setContentSize:(NSSize)size;
@property(nonatomic,weak) NSWindow *parentWindow;
@property(readonly,copy) NSArray<NSWindow *> *childWindows;
- (void)addChildWindow:(NSWindow *)child ordered:(NSWindowOrderingMode)place;
- (void)removeChildWindow:(NSWindow *)child;
- (void)orderWindow:(NSWindowOrderingMode)place relativeTo:(NSInteger)other;
- (void)orderFront:(id)sender;
- (void)orderBack:(id)sender;
- (void)invalidateShadow;
- (NSPoint)convertBaseToScreen:(NSPoint)point;
- (NSPoint)convertScreenToBase:(NSPoint)point;
- (NSPoint)convertPointToBacking:(NSPoint)point;
- (NSPoint)convertPointFromBacking:(NSPoint)point;
- (NSRect)convertRectToBacking:(NSRect)rect;
- (NSRect)convertRectFromBacking:(NSRect)rect;
- (void)orderOut:(id)sender;
- (void)orderFrontRegardless;
- (void)update;
- (void)makeKeyAndOrderFront:(id)sender;
- (void)makeKeyWindow;
- (void)makeMainWindow;
- (void)becomeKeyWindow;
- (void)resignKeyWindow;
- (BOOL)validateMenuItem:(NSMenuItem *)item;
- (void)performClose:(id)sender;
- (void)close;
- (void)sendEvent:(NSEvent *)event;
@property(readonly) NSEvent *currentEvent;
- (NSEvent *)nextEventMatchingMask:(NSEventMask)mask;
- (NSEvent *)nextEventMatchingMask:(NSEventMask)mask
                         untilDate:(NSDate *)expiration
                            inMode:(NSRunLoopMode)mode
                           dequeue:(BOOL)dequeue;
- (void)postEvent:(NSEvent *)event atStart:(BOOL)front;
- (void)discardEventsMatchingMask:(NSEventMask)mask beforeEvent:(NSEvent *)event;
- (NSText *)fieldEditor:(BOOL)create forObject:(id)object;
- (void)endEditingFor:(id)object;
- (void)display;
- (void)displayIfNeeded;
- (void)disableScreenUpdatesUntilFlush;
@property BOOL viewsNeedDisplay;
@end
@interface NSWindow (NSSheets)
@property(readonly,getter=isSheet) BOOL sheet;
@property(readonly,assign) NSWindow *sheetParent,*attachedSheet;
@property(readonly,copy) NSArray<NSWindow *> *sheets;
- (void)beginSheet:(NSWindow *)sheet completionHandler:(void(^)(NSModalResponse))handler;
- (void)beginCriticalSheet:(NSWindow *)sheet completionHandler:(void(^)(NSModalResponse))handler;
- (void)endSheet:(NSWindow *)sheet;
- (void)endSheet:(NSWindow *)sheet returnCode:(NSModalResponse)code;
@end

@interface NSWindow (NSScreenAccess)
- (instancetype)initWithContentRect:(NSRect)rect styleMask:(NSWindowStyleMask)style
                            backing:(NSBackingStoreType)backing defer:(BOOL)defer screen:(NSScreen *)screen;
@property(readonly, retain) NSScreen *screen;
- (NSRect)convertRectToScreen:(NSRect)rect;
- (NSRect)convertRectFromScreen:(NSRect)rect;
- (NSPoint)convertPointToScreen:(NSPoint)point;
- (NSPoint)convertPointFromScreen:(NSPoint)point;
@property(readonly) CGFloat backingScaleFactor;
@end
