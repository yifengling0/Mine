/* SPDX-License-Identifier: MIT */
#pragma once
#import <AppKit/NSEvent.h>
#import <AppKit/NSView.h>
@class NSMenu, NSMenuItem, NSView, NSFont;
FOUNDATION_EXPORT NSNotificationName const NSMenuDidAddItemNotification,NSMenuDidChangeItemNotification,
    NSMenuDidRemoveItemNotification,NSMenuWillSendActionNotification,NSMenuDidSendActionNotification;
@protocol NSMenuDelegate <NSObject>
@optional
- (void)menuNeedsUpdate:(NSMenu *)menu;
- (NSInteger)numberOfItemsInMenu:(NSMenu *)menu;
- (BOOL)menu:(NSMenu *)menu updateItem:(NSMenuItem *)item atIndex:(NSInteger)index
    shouldCancel:(BOOL)cancel;
- (void)menuWillOpen:(NSMenu *)menu;
- (void)menuDidClose:(NSMenu *)menu;
- (void)menu:(NSMenu *)menu willHighlightItem:(NSMenuItem *)item;
@end
@protocol NSMenuItemValidation <NSObject>
- (BOOL)validateMenuItem:(NSMenuItem *)item;
@end
@interface NSMenuItem : NSObject <NSCopying, NSCoding, NSUserInterfaceItemIdentification>
- (instancetype)initWithCoder:(NSCoder *)coder;
- (void)encodeWithCoder:(NSCoder *)coder;
- (instancetype)initWithTitle:(NSString *)title action:(SEL)action keyEquivalent:(NSString *)key;
+ (NSMenuItem *)separatorItem;
+ (nonnull instancetype)sectionHeaderWithTitle:(nonnull NSString *)title
    __attribute__((swift_name("mineSectionHeader(title:)")));
@property(class) BOOL usesUserKeyEquivalents;
@property(readonly, copy) NSString *userKeyEquivalent;
@property(copy) NSString *title, *keyEquivalent, *toolTip;
@property(copy) NSAttributedString *attributedTitle;
@property(nonatomic,copy) NSUserInterfaceItemIdentifier identifier;
@property NSEventModifierFlags keyEquivalentModifierMask;
@property(assign) id target;
@property SEL action;
@property NSInteger tag, state, indentationLevel;
@property(getter=isEnabled) BOOL enabled;
@property(getter=isHidden) BOOL hidden;
@property(readonly, getter=isHiddenOrHasHiddenAncestor) BOOL hiddenOrHasHiddenAncestor;
@property(readonly, getter=isHighlighted) BOOL highlighted;
@property(getter=isAlternate) BOOL alternate;
@property BOOL allowsKeyEquivalentWhenHidden;
@property(readonly, getter=isSeparatorItem) BOOL separatorItem;
@property(readonly, getter=isSectionHeader) BOOL sectionHeader;
@property(readonly, assign) NSMenu *menu;
@property(retain) NSMenu *submenu;
@property(readonly) BOOL hasSubmenu;
@property(readonly, assign) NSMenuItem *parentItem;
@property(retain) id representedObject, image, view;
@end
@interface NSMenu : NSObject <NSCopying, NSCoding, NSUserInterfaceItemIdentification>
@property(readonly) CGFloat menuBarHeight;
- (instancetype)initWithCoder:(NSCoder *)coder;
- (void)encodeWithCoder:(NSCoder *)coder;
@property(nonatomic, retain) NSFont *font;
- (instancetype)initWithTitle:(NSString *)title;
@property(assign) id<NSMenuDelegate> delegate;
@property(copy) NSString *title;
@property(nonatomic,copy) NSUserInterfaceItemIdentifier identifier;
@property BOOL autoenablesItems;
@property BOOL showsStateColumn;
@property BOOL allowsContextMenuPlugIns;
@property(readonly) NSUInteger propertiesToUpdate;
@property(readonly, assign) NSMenuItem *highlightedItem;
@property NSUserInterfaceLayoutDirection userInterfaceLayoutDirection;
@property(readonly) NSSize size;
@property CGFloat minimumWidth;
@property(readonly, assign) NSMenu *supermenu;
@property(readonly) NSInteger numberOfItems;
@property(copy) NSArray<NSMenuItem *> *itemArray;
- (void)addItem:(NSMenuItem *)item;
- (NSMenuItem *)addItemWithTitle:(NSString *)title action:(SEL)action keyEquivalent:(NSString *)key;
- (void)insertItem:(NSMenuItem *)item atIndex:(NSInteger)index;
- (NSMenuItem *)insertItemWithTitle:(NSString *)title
                             action:(SEL)action
                      keyEquivalent:(NSString *)key
                            atIndex:(NSInteger)index;
- (void)removeItem:(NSMenuItem *)item;
- (void)removeItemAtIndex:(NSInteger)index;
- (void)removeAllItems;
- (void)itemChanged:(NSMenuItem *)item;
- (NSMenuItem *)itemAtIndex:(NSInteger)index;
- (NSMenuItem *)itemWithTitle:(NSString *)title;
- (NSMenuItem *)itemWithTag:(NSInteger)tag;
- (NSInteger)indexOfItem:(NSMenuItem *)item;
- (NSInteger)indexOfItemWithTitle:(NSString *)title;
- (NSInteger)indexOfItemWithTag:(NSInteger)tag;
- (NSInteger)indexOfItemWithSubmenu:(NSMenu *)menu;
- (NSInteger)indexOfItemWithTarget:(id)target andAction:(SEL)action;
- (void)setSubmenu:(NSMenu *)menu forItem:(NSMenuItem *)item;
- (void)update;
- (BOOL)performKeyEquivalent:(NSEvent *)event;
- (void)performActionForItemAtIndex:(NSInteger)index;
+ (void)popUpContextMenu:(NSMenu *)menu withEvent:(NSEvent *)event forView:(NSView *)view;
- (BOOL)popUpMenuPositioningItem:(NSMenuItem *)item atLocation:(NSPoint)location inView:(NSView *)view;
- (void)cancelTracking;
- (void)cancelTrackingWithoutAnimation;
@end

FOUNDATION_EXPORT NSNotificationName const NSMenuDidBeginTrackingNotification, NSMenuDidEndTrackingNotification;
