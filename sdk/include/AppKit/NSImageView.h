/* SPDX-License-Identifier: MIT */
#pragma once
#import <AppKit/NSControl.h>
#import <AppKit/NSImage.h>
typedef NSUInteger NSImageAlignment;
enum { NSImageAlignCenter, NSImageAlignTop, NSImageAlignTopLeft, NSImageAlignTopRight,
       NSImageAlignLeft, NSImageAlignBottom, NSImageAlignBottomLeft, NSImageAlignBottomRight,
       NSImageAlignRight };
typedef NSUInteger NSImageFrameStyle;
enum { NSImageFrameNone, NSImageFramePhoto, NSImageFrameGrayBezel, NSImageFrameGroove,
       NSImageFrameButton };
@interface NSImageCell : NSCell
@property NSImageScaling imageScaling;
@property NSImageAlignment imageAlignment;
@property NSImageFrameStyle imageFrameStyle;
@end
@interface NSImageView : NSControl
+ (instancetype)imageViewWithImage:(NSImage *)image;
@property(retain) NSImage *image;
@property(copy) NSColor *contentTintColor;
@property(getter=isEditable) BOOL editable;
@property BOOL allowsCutCopyPaste;
@property BOOL animates;
@property NSImageScaling imageScaling;
@property NSImageAlignment imageAlignment;
@property NSImageFrameStyle imageFrameStyle;
@end
