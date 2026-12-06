/* SPDX-License-Identifier: MIT */
#pragma once
#import <AppKit/NSToolbarItem.h>
@class NSToolbar;
typedef NSString *NSToolbarIdentifier;
typedef NSUInteger NSToolbarDisplayMode;
enum { NSToolbarDisplayModeDefault=0, NSToolbarDisplayModeIconAndLabel=1,
       NSToolbarDisplayModeIconOnly=2, NSToolbarDisplayModeLabelOnly=3 };
typedef NSUInteger NSToolbarSizeMode;
enum { NSToolbarSizeModeDefault=0, NSToolbarSizeModeRegular=1, NSToolbarSizeModeSmall=2 };
@protocol NSToolbarDelegate <NSObject>
@optional
- (NSArray<NSToolbarItemIdentifier> *)toolbarDefaultItemIdentifiers:(NSToolbar *)toolbar;
- (NSArray<NSToolbarItemIdentifier> *)toolbarAllowedItemIdentifiers:(NSToolbar *)toolbar;
- (NSArray<NSToolbarItemIdentifier> *)toolbarSelectableItemIdentifiers:(NSToolbar *)toolbar;
- (NSToolbarItem *)toolbar:(NSToolbar *)toolbar itemForItemIdentifier:(NSToolbarItemIdentifier)identifier
  willBeInsertedIntoToolbar:(BOOL)inserted;
@end
@interface NSToolbar : NSObject
- (instancetype)initWithIdentifier:(NSToolbarIdentifier)identifier;
@property(readonly,copy) NSToolbarIdentifier identifier;
@property(assign) id<NSToolbarDelegate> delegate;
@property(readonly,copy) NSArray<NSToolbarItem *> *items, *visibleItems;
@property(copy) NSArray<NSToolbarItemIdentifier> *itemIdentifiers;
@property(readonly,copy) NSDictionary *configurationDictionary;
- (void)setConfigurationFromDictionary:(NSDictionary *)configuration;
@property(copy) NSToolbarItemIdentifier selectedItemIdentifier;
@property(nonatomic, copy, nullable) NSToolbarItemIdentifier centeredItemIdentifier;
@property BOOL allowsUserCustomization, autosavesConfiguration;
@property BOOL showsBaselineSeparator;
@property(nonatomic) NSToolbarDisplayMode displayMode;
@property(nonatomic) NSToolbarSizeMode sizeMode;
@property(getter=isVisible) BOOL visible;
- (void)insertItemWithItemIdentifier:(NSToolbarItemIdentifier)identifier atIndex:(NSInteger)index;
- (void)removeItemAtIndex:(NSInteger)index;
- (void)validateVisibleItems;
@end
