/* SPDX-License-Identifier: MIT -- main-thread, in-process menu presentation. */
#pragma once
#import <AppKit/AppKit.h>
#include <mine/window_abi.h>
@class MineMenuPanel;
@interface MineMenuSession : NSObject
- (instancetype)initWithMenu:(NSMenu *)menu owner:(NSWindow *)owner;
- (BOOL)beginAtRect:(NSRect)rect event:(NSEvent *)event;
- (void)positionItem:(NSMenuItem *)item;
- (void)cancel;
@property(readonly) BOOL active, selected;
@property(readonly) NSWindow *owner;
@property(readonly) NSArray *panels;
// Private virtual seam for a headless authored tracker test. Production uses
// NSWindow xdg_popup open/display; no test-only runtime method replacement.
- (BOOL)presentPanel:(MineMenuPanel *)panel;
- (BOOL)handleEvent:(NSEvent *)event;
@end
@interface MineMenuPanel : NSWindow
@property(assign) MineMenuSession *menuSession;
@property(retain) NSMenu *trackedMenu;
@property(retain) NSArray *trackedItems, *rowOffsets;
@property(retain) NSWindow *popupParent;
@property NSInteger highlightedIndex;
@property(nonatomic) CGFloat scrollOffset;
@property BOOL cascadeLeft;
@property struct mine_window_popup_options popupOptions;
- (NSRect)rectForItemAtIndex:(NSInteger)index;
@end
FOUNDATION_EXPORT BOOL mineMenuHandleEvent(NSEvent *event);
// Display title only; keyEquivalent retains its original event characters.
FOUNDATION_EXPORT NSString *mineMenuShortcutTitle(NSMenuItem *item);
FOUNDATION_EXPORT void mineMenuPopUpContext(NSMenu *menu,NSEvent *event,NSView *view);
FOUNDATION_EXPORT BOOL mineMenuPopUp(NSMenu *menu,NSMenuItem *item,NSPoint location,NSView *view);
FOUNDATION_EXPORT void mineMenuCancelTracking(NSMenu *menu);
FOUNDATION_EXPORT NSMenuItem *mineMenuHighlightedItem(NSMenu *menu);
FOUNDATION_EXPORT void mineMenuMainMenuChanged(void);
FOUNDATION_EXPORT void mineMenuAppearanceChanged(NSMenu *menu);
FOUNDATION_EXPORT void mineMenuOwnerHidden(NSWindow *owner);
FOUNDATION_EXPORT void mineMenuBeginMainMenu(NSWindow *owner,NSRect anchor,NSEvent *event);
FOUNDATION_EXPORT NSWindow *mineMenuFocusOwner(NSWindow *window);
FOUNDATION_EXPORT BOOL mineMenuTracksFocus(NSWindow *window);
@interface NSWindow (MineMenuHostWindow)
- (int)mineOpenHostWindow;
- (void)mineUpdateWindowSizeLimits;
@end
