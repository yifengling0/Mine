/* SPDX-License-Identifier: MIT */
#pragma once
#import <AppKit/NSView.h>
#import <AppKit/NSViewController.h>
#import <Foundation/NSLayoutConstraint.h>
@class NSColor, NSSplitView;
typedef NSString *NSSplitViewAutosaveName;
typedef NSInteger NSSplitViewDividerStyle;
enum {
    NSSplitViewDividerStyleThick = 1,
    NSSplitViewDividerStyleThin = 2,
    NSSplitViewDividerStylePaneSplitter = 3
};
FOUNDATION_EXPORT NSNotificationName const NSSplitViewWillResizeSubviewsNotification,
    NSSplitViewDidResizeSubviewsNotification;
@protocol NSSplitViewDelegate <NSObject>
@optional
- (void)splitView:(NSSplitView *)view resizeSubviewsWithOldSize:(NSSize)oldSize;
- (CGFloat)splitView:(NSSplitView *)view
    constrainMinCoordinate:(CGFloat)min
               ofSubviewAt:(NSInteger)index;
- (CGFloat)splitView:(NSSplitView *)view
    constrainMaxCoordinate:(CGFloat)max
               ofSubviewAt:(NSInteger)index;
- (CGFloat)splitView:(NSSplitView *)view
    constrainSplitPosition:(CGFloat)position
               ofSubviewAt:(NSInteger)index;
- (void)splitViewWillResizeSubviews:(NSNotification *)notification;
- (void)splitViewDidResizeSubviews:(NSNotification *)notification;
@end
@interface NSSplitView : NSView
@property(nonatomic, getter=isVertical) BOOL vertical;
@property(nonatomic) NSSplitViewDividerStyle dividerStyle;
@property(nonatomic, assign) id<NSSplitViewDelegate> delegate;
@property(nonatomic, copy) NSSplitViewAutosaveName autosaveName;
@property(readonly) CGFloat dividerThickness;
@property(readonly) NSColor *dividerColor;
@property(readonly, copy) NSArray<NSView *> *arrangedSubviews;
@property(nonatomic) BOOL arrangesAllSubviews;
- (void)addArrangedSubview:(NSView *)view;
- (void)insertArrangedSubview:(NSView *)view atIndex:(NSInteger)index;
- (void)removeArrangedSubview:(NSView *)view;
- (void)drawDividerInRect:(NSRect)rect;
- (void)adjustSubviews;
- (NSLayoutPriority)holdingPriorityForSubviewAtIndex:(NSInteger)index;
- (void)setHoldingPriority:(NSLayoutPriority)priority forSubviewAtIndex:(NSInteger)index;
- (BOOL)isSubviewCollapsed:(NSView *)view;
- (CGFloat)minPossiblePositionOfDividerAtIndex:(NSInteger)i;
- (CGFloat)maxPossiblePositionOfDividerAtIndex:(NSInteger)i;
- (void)setPosition:(CGFloat)position ofDividerAtIndex:(NSInteger)i;
@end

@interface NSSplitViewItem : NSObject
+ (instancetype)splitViewItemWithViewController:(NSViewController *)controller;
+ (instancetype)sidebarWithViewController:(NSViewController *)controller;
+ (instancetype)contentListWithViewController:(NSViewController *)controller;
@property(nonatomic, readonly, retain) NSViewController *viewController;
@property(nonatomic) BOOL canCollapse;
@property(nonatomic, getter=isCollapsed) BOOL collapsed;
@property(nonatomic) NSLayoutPriority holdingPriority;
@end

@interface NSSplitViewController : NSViewController <NSSplitViewDelegate>
@property(nonatomic, retain) NSSplitView *splitView;
@property(nonatomic, copy) NSArray<NSSplitViewItem *> *splitViewItems;
- (void)addSplitViewItem:(NSSplitViewItem *)item;
- (void)insertSplitViewItem:(NSSplitViewItem *)item atIndex:(NSInteger)index;
- (void)removeSplitViewItem:(NSSplitViewItem *)item;
- (NSSplitViewItem *)splitViewItemForViewController:(NSViewController *)controller;
- (void)toggleSidebar:(id)sender;
@end
