/* SPDX-License-Identifier: MIT */
#pragma once
#include <QuickLook/QuickLook.h>
#ifdef __OBJC__
#import <AppKit/NSPanel.h>
#import <AppKit/NSView.h>

@class QLPreviewPanel;
@protocol QLPreviewItem <NSObject>
@property(readonly) NSURL *previewItemURL;
@optional
@property(readonly) NSString *previewItemTitle;
@end

typedef NSUInteger QLPreviewViewStyle;
enum { QLPreviewViewStyleNormal, QLPreviewViewStyleCompact };
@interface QLPreviewView : NSView
- (instancetype)initWithFrame:(NSRect)frame style:(QLPreviewViewStyle)style;
@property(nonatomic, retain) id<QLPreviewItem> previewItem;
@property(nonatomic) BOOL autostarts;
- (void)refreshPreviewItem;
- (void)close;
@end

@protocol QLPreviewPanelDataSource <NSObject>
- (NSInteger)numberOfPreviewItemsInPreviewPanel:(QLPreviewPanel *)panel;
- (id<QLPreviewItem>)previewPanel:(QLPreviewPanel *)panel previewItemAtIndex:(NSInteger)index;
@end
@interface QLPreviewPanel : NSPanel
+ (QLPreviewPanel *)sharedPreviewPanel;
+ (BOOL)sharedPreviewPanelExists;
@property(nonatomic, assign) id<QLPreviewPanelDataSource> dataSource;
@property(nonatomic) NSInteger currentPreviewItemIndex;
@property(nonatomic, readonly) id<QLPreviewItem> currentPreviewItem;
- (void)reloadData;
- (void)refreshCurrentPreviewItem;
@end
#endif
