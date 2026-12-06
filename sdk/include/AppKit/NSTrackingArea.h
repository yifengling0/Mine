/* SPDX-License-Identifier: MIT -- public tracking options and actual per-view event regions. */
#pragma once
#import <AppKit/NSView.h>
#import <AppKit/NSEvent.h>
typedef NSUInteger NSTrackingAreaOptions;
enum {
 NSTrackingMouseEnteredAndExited=0x01,NSTrackingMouseMoved=0x02,NSTrackingCursorUpdate=0x04,
 NSTrackingActiveWhenFirstResponder=0x10,NSTrackingActiveInKeyWindow=0x20,
 NSTrackingActiveInActiveApp=0x40,NSTrackingActiveAlways=0x80,
 NSTrackingAssumeInside=0x100,NSTrackingInVisibleRect=0x200,NSTrackingEnabledDuringMouseDrag=0x400
};
@interface NSTrackingArea : NSObject <NSCopying>
- (instancetype)initWithRect:(NSRect)rect options:(NSTrackingAreaOptions)options owner:(id)owner userInfo:(NSDictionary *)userInfo;
// These archive operations report an explicit unsupported exception; no fake archive is produced.
- (instancetype)initWithCoder:(NSCoder *)coder;
- (void)encodeWithCoder:(NSCoder *)coder;
@property(readonly) NSRect rect;
@property(readonly) NSTrackingAreaOptions options;
@property(readonly,weak) id owner;
@property(readonly,copy) NSDictionary *userInfo;
@end
@interface NSView (MineTrackingAreas)
- (NSTrackingRectTag)addTrackingRect:(NSRect)rect owner:(id)owner userData:(void *)data assumeInside:(BOOL)inside;
- (void)removeTrackingRect:(NSTrackingRectTag)tag;
- (void)addTrackingArea:(NSTrackingArea *)area;
- (void)removeTrackingArea:(NSTrackingArea *)area;
@property(readonly,copy) NSArray<NSTrackingArea *> *trackingAreas;
- (void)updateTrackingAreas;
@end
@interface NSEvent (MineTrackingArea)
@property(readonly,retain) NSTrackingArea *trackingArea;
@end
