/* SPDX-License-Identifier: MIT */
#pragma once
#import <Foundation/Foundation.h>
@class NSImage, NSMenu, NSMenuItem, NSView, NSToolbar, NSToolbarItem, NSSearchField, NSSplitView;
typedef NSString *NSToolbarItemIdentifier;
typedef NSInteger NSToolbarItemVisibilityPriority;
enum {
    NSToolbarItemVisibilityPriorityStandard = 0,
    NSToolbarItemVisibilityPriorityLow = -1000,
    NSToolbarItemVisibilityPriorityHigh = 1000,
    NSToolbarItemVisibilityPriorityUser = 2000
};
FOUNDATION_EXPORT NSToolbarItemIdentifier const NSToolbarSpaceItemIdentifier;
FOUNDATION_EXPORT NSToolbarItemIdentifier const NSToolbarFlexibleSpaceItemIdentifier;
@protocol NSToolbarItemValidation <NSObject>
- (BOOL)validateToolbarItem:(NSToolbarItem *)item;
@end

@interface NSToolbarItem : NSObject <NSCopying>
- (instancetype)initWithItemIdentifier:(NSToolbarItemIdentifier)identifier;
@property(readonly,copy) NSToolbarItemIdentifier itemIdentifier;
@property(readonly,assign) NSToolbar *toolbar;
@property(nonatomic,copy) NSString *label, *paletteLabel, *toolTip, *title;
@property(nonatomic,retain) NSImage *image;
@property(nonatomic,retain) NSView *view;
@property(nonatomic,retain) NSMenuItem *menuFormRepresentation;
@property(assign) id target;
@property(nonatomic) SEL action;
@property NSInteger tag;
@property(nonatomic,getter=isEnabled) BOOL enabled;
@property(nonatomic,getter=isBordered) BOOL bordered;
@property(nonatomic,getter=isNavigational) BOOL navigational;
@property(readonly) BOOL allowsDuplicatesInToolbar;
@property BOOL autovalidates;
@property NSInteger visibilityPriority;
@property(nonatomic) NSSize minSize, maxSize;
- (void)validate;
@end
@interface NSTrackingSeparatorToolbarItem : NSToolbarItem
+ (instancetype)trackingSeparatorToolbarItemWithIdentifier:(NSToolbarItemIdentifier)identifier
                                                 splitView:(NSSplitView *)splitView dividerIndex:(NSInteger)index;
@property(retain) NSSplitView *splitView;
@property NSInteger dividerIndex;
@end
@interface NSSearchToolbarItem : NSToolbarItem
@property(retain) NSSearchField *searchField;
@property BOOL resignsFirstResponderWithCancel;
@property CGFloat preferredWidthForSearchField;
- (void)beginSearchInteraction;
- (void)endSearchInteraction;
@end

@interface NSMenuToolbarItem : NSToolbarItem
@property(retain) NSMenu *menu;
@property BOOL showsIndicator;
@end

typedef NS_ENUM(NSInteger, NSToolbarItemGroupSelectionMode) {
    NSToolbarItemGroupSelectionModeSelectOne,
    NSToolbarItemGroupSelectionModeSelectAny,
    NSToolbarItemGroupSelectionModeMomentary
};
typedef NS_ENUM(NSInteger, NSToolbarItemGroupControlRepresentation) {
    NSToolbarItemGroupControlRepresentationAutomatic,
    NSToolbarItemGroupControlRepresentationExpanded,
    NSToolbarItemGroupControlRepresentationCollapsed
};
@interface NSToolbarItemGroup : NSToolbarItem
+ (instancetype)groupWithItemIdentifier:(NSToolbarItemIdentifier)identifier titles:(NSArray<NSString *> *)titles
                         selectionMode:(NSToolbarItemGroupSelectionMode)mode labels:(NSArray<NSString *> *)labels
                                target:(id)target action:(SEL)action;
+ (instancetype)groupWithItemIdentifier:(NSToolbarItemIdentifier)identifier images:(NSArray<NSImage *> *)images
                         selectionMode:(NSToolbarItemGroupSelectionMode)mode labels:(NSArray<NSString *> *)labels
                                target:(id)target action:(SEL)action;
@property(copy) NSArray<__kindof NSToolbarItem *> *subitems;
@property NSToolbarItemGroupSelectionMode selectionMode;
@property NSToolbarItemGroupControlRepresentation controlRepresentation;
@property NSInteger selectedIndex;
- (void)setSelected:(BOOL)selected atIndex:(NSInteger)index;
- (BOOL)isSelectedAtIndex:(NSInteger)index;
@end
