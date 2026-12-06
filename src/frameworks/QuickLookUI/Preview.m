/* SPDX-License-Identifier: MIT -- Quick Look UI over the existing thumbnail service. */
#import <QuickLookUI/QuickLookUI.h>
#import <AppKit/NSColor.h>
#import <AppKit/NSGraphics.h>
#import <AppKit/NSImage.h>
#import <Foundation/Foundation.h>
#include <math.h>

@implementation QLPreviewView {
    NSImage *_thumbnail;
    NSSize _requestedSize;
    CGFloat _inset;
}
- (instancetype)initWithFrame:(NSRect)frame { return [self initWithFrame:frame style:QLPreviewViewStyleNormal]; }
- (instancetype)initWithFrame:(NSRect)frame style:(QLPreviewViewStyle)style {
    if ((self = [super initWithFrame:frame])) {
        _autostarts = YES;
        _inset = style == QLPreviewViewStyleCompact ? 4 : 12;
    }
    return self;
}
- (void)setPreviewItem:(id<QLPreviewItem>)item {
    if (_previewItem == item) return;
    [item retain]; [_previewItem release]; _previewItem = item;
    [self refreshPreviewItem];
}
- (void)refreshPreviewItem {
    [_thumbnail release]; _thumbnail = nil; _requestedSize = NSZeroSize;
    [self setNeedsDisplay:YES];
}
- (void)close { self.previewItem = nil; }
- (void)drawRect:(NSRect)dirty {
    [NSColor.windowBackgroundColor setFill]; NSRectFill(dirty);
    NSRect bounds = NSInsetRect(self.bounds, _inset, _inset);
    NSURL *url = [_previewItem respondsToSelector:@selector(previewItemURL)] ? _previewItem.previewItemURL : nil;
    if (![url isKindOfClass:NSURL.class] || !url.isFileURL || NSIsEmptyRect(bounds)) return;
    NSSize size = NSMakeSize(ceil(fmin(bounds.size.width, 2048)), ceil(fmin(bounds.size.height, 2048)));
    if (!NSEqualSizes(size, _requestedSize)) {
        CGImageRef thumbnail = QLThumbnailImageCreate(NULL, (CFURLRef)url, CGSizeMake(size.width, size.height), NULL);
        [_thumbnail release];
        _thumbnail = thumbnail ? [[NSImage alloc] initWithCGImage:thumbnail size:NSZeroSize] : nil;
        CGImageRelease(thumbnail);
        _requestedSize = size;
    }
    if (!_thumbnail) return;
    NSSize drawn = _thumbnail.size;
    [_thumbnail drawInRect:NSMakeRect(NSMidX(bounds) - drawn.width / 2, NSMidY(bounds) - drawn.height / 2,
                                      drawn.width, drawn.height)];
}
- (void)dealloc { [_thumbnail release]; [_previewItem release]; [super dealloc]; }
@end

static QLPreviewPanel *sharedPanel;

@implementation QLPreviewPanel {
    __weak id<QLPreviewPanelDataSource> _dataSource;
}
+ (QLPreviewPanel *)sharedPreviewPanel {
    if (!NSThread.isMainThread) return nil;
    if (!sharedPanel) {
        NSRect frame = NSMakeRect(0, 0, 640, 480);
        sharedPanel = [[self alloc] initWithContentRect:frame
            styleMask:NSWindowStyleMaskTitled | NSWindowStyleMaskClosable | NSWindowStyleMaskResizable
            backing:NSBackingStoreBuffered defer:NO];
        sharedPanel.releasedWhenClosed = NO;
        sharedPanel.contentView = [[[QLPreviewView alloc] initWithFrame:frame] autorelease];
        [sharedPanel center];
    }
    return sharedPanel;
}
+ (BOOL)sharedPreviewPanelExists { return sharedPanel != nil; }
- (id<QLPreviewPanelDataSource>)dataSource { return _dataSource; }
- (void)setDataSource:(id<QLPreviewPanelDataSource>)source { _dataSource = source; [self reloadData]; }
- (id<QLPreviewItem>)currentPreviewItem {
    return [(QLPreviewView *)self.contentView previewItem];
}
- (void)setCurrentPreviewItemIndex:(NSInteger)index { _currentPreviewItemIndex = index; [self reloadData]; }
- (void)reloadData {
    id<QLPreviewPanelDataSource> source = _dataSource;
    NSInteger count = [source numberOfPreviewItemsInPreviewPanel:self];
    if (count <= 0 || _currentPreviewItemIndex < 0) _currentPreviewItemIndex = 0;
    else if (_currentPreviewItemIndex >= count) _currentPreviewItemIndex = count - 1;
    id<QLPreviewItem> item = count > 0 ? [source previewPanel:self previewItemAtIndex:_currentPreviewItemIndex] : nil;
    [(QLPreviewView *)self.contentView setPreviewItem:item];
    NSString *title = [item respondsToSelector:@selector(previewItemTitle)] ? item.previewItemTitle : nil;
    self.title = title ?: item.previewItemURL.lastPathComponent ?: @"Quick Look";
}
- (void)refreshCurrentPreviewItem { [(QLPreviewView *)self.contentView refreshPreviewItem]; }
@end
