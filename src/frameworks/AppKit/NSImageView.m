/* SPDX-License-Identifier: MIT */
#import "AppKitPrivate.h"
@implementation NSImageCell
- (instancetype)initWithCoder:(NSCoder *)c {
    if ((self = [super initWithCoder:c])) {
        self.image = [self.objectValue isKindOfClass:NSImage.class] ? self.objectValue : nil;
        self.imageScaling = [c decodeIntegerForKey:@"NSScale"];
        self.imageAlignment = [c decodeIntegerForKey:@"NSAlign"];
        self.imageFrameStyle = [c decodeIntegerForKey:@"NSFrameStyle"];
    }
    return self;
}
- (NSRect)drawingRectForBounds:(NSRect)bounds {
    NSRect rect = [super drawingRectForBounds:bounds];
    if (_imageFrameStyle != NSImageFrameNone) rect = NSInsetRect(rect, 2, 2);
    return rect;
}
- (void)drawWithFrame:(NSRect)frame inView:(NSView *)view {
    if (_imageFrameStyle != NSImageFrameNone && !NSIsEmptyRect(frame)) {
        [NSGraphicsContext saveGraphicsState];
        @try {
            [NSColor.controlShadowColor set];
            NSFrameRect(frame);
            if (_imageFrameStyle == NSImageFrameGroove || _imageFrameStyle == NSImageFrameButton) {
                [NSColor.controlHighlightColor set];
                NSFrameRect(NSInsetRect(frame, 1, 1));
            }
        } @finally {
            [NSGraphicsContext restoreGraphicsState];
        }
    }
    [super drawWithFrame:frame inView:view];
}
- (void)drawInteriorWithFrame:(NSRect)rect inView:(NSView *)view {
    NSImage *image = self.image;
    NSSize size = image.size;
    if (!(size.width > 0 && size.height > 0) || NSIsEmptyRect(rect))
        return;
    if (_imageScaling == NSImageScaleAxesIndependently)
        size = rect.size;
    else if (_imageScaling != NSImageScaleNone) {
        CGFloat sx = rect.size.width / size.width, sy = rect.size.height / size.height;
        CGFloat factor = sx < sy ? sx : sy;
        if (factor < 1 || _imageScaling == NSImageScaleProportionallyUpOrDown) {
            size.width *= factor;
            size.height *= factor;
        }
    }
    NSPoint p = NSMakePoint(NSMidX(rect) - size.width / 2, NSMidY(rect) - size.height / 2);
    switch (_imageAlignment) {
    case NSImageAlignLeft:
    case NSImageAlignTopLeft:
    case NSImageAlignBottomLeft:
        p.x = NSMinX(rect);
        break;
    case NSImageAlignRight:
    case NSImageAlignTopRight:
    case NSImageAlignBottomRight:
        p.x = NSMaxX(rect) - size.width;
        break;
    }
    BOOL top = (_imageAlignment == NSImageAlignTop || _imageAlignment == NSImageAlignTopLeft ||
                _imageAlignment == NSImageAlignTopRight);
    BOOL bottom =
        (_imageAlignment == NSImageAlignBottom || _imageAlignment == NSImageAlignBottomLeft ||
         _imageAlignment == NSImageAlignBottomRight);
    if (top || bottom)
        p.y = (top != view.isFlipped) ? NSMaxY(rect) - size.height : NSMinY(rect);
    [NSGraphicsContext saveGraphicsState];
    @try {
        NSRectClip(rect);
        NSRect destination = (NSRect){p, size};
        NSColor *tint = image.isTemplate && [view isKindOfClass:NSImageView.class]
            ? ((NSImageView *)view).contentTintColor : nil;
        CGContextRef context = NSGraphicsContext.currentContext.CGContext;
        if (tint && context) {
            CGContextBeginTransparencyLayerWithRect(context, destination, NULL);
            @try {
                [image drawInRect:destination];
                [tint setFill];
                NSRectFillUsingOperation(destination, NSCompositeSourceIn);
            } @finally {
                CGContextEndTransparencyLayer(context);
            }
        } else {
            [image drawInRect:destination];
        }
    } @finally {
        [NSGraphicsContext restoreGraphicsState];
    }
}
- (id)copyWithZone:(NSZone *)zone {
    NSImageCell *copy = [super copyWithZone:zone];
    copy.imageAlignment = self.imageAlignment;
    copy.imageScaling = self.imageScaling;
    copy.imageFrameStyle = self.imageFrameStyle;
    return copy;
}
@end
@implementation NSImageView {
    NSColor *_contentTintColor;
}
+ (instancetype)imageViewWithImage:(NSImage *)image {
    NSImageView *view = [[[self alloc] initWithFrame:(NSRect){NSZeroPoint, image.size}] autorelease];
    view.image = image;
    return view;
}
+ (void)initialize {
    if (self == NSImageView.class)
        [self setCellClass:NSImageCell.class];
}
- (NSImage *)image {
    return self.cell.image;
}
- (void)setImage:(NSImage *)image {
    self.cell.image = image;
    self.needsDisplay = YES;
}
- (NSColor *)contentTintColor {
    return _contentTintColor;
}
- (void)setContentTintColor:(NSColor *)color {
    if (_contentTintColor == color) return;
    NSColor *copy = [color copy];
    [_contentTintColor release];
    _contentTintColor = copy;
    self.needsDisplay = YES;
}
- (BOOL)isEditable {
    return self.cell.isEditable;
}
- (void)setEditable:(BOOL)editable {
    self.cell.editable = editable;
}
- (BOOL)acceptsFirstResponder {
    return self.allowsCutCopyPaste && self.enabled;
}
- (BOOL)mineCopyImageToPasteboard {
    if (!self.allowsCutCopyPaste || !self.enabled) return NO;
    NSData *data = self.image.TIFFRepresentation;
    if (!data) return NO;
    NSPasteboard *pasteboard = NSPasteboard.generalPasteboard;
    [pasteboard clearContents];
    return [pasteboard setData:data forType:@"public.tiff"];
}
- (void)copy:(id)sender {
    [self mineCopyImageToPasteboard];
}
- (void)cut:(id)sender {
    if (self.editable && [self mineCopyImageToPasteboard]) {
        self.image = nil;
        [self sendAction:self.action to:self.target];
    }
}
- (void)paste:(id)sender {
    if (!self.allowsCutCopyPaste || !self.enabled || !self.editable) return;
    NSPasteboard *pasteboard = NSPasteboard.generalPasteboard;
    NSData *data = [pasteboard dataForType:NSPasteboardTypePNG] ?: [pasteboard dataForType:@"public.tiff"];
    if (!data) return;
    NSImage *image = [[[NSImage alloc] initWithData:data] autorelease];
    if (image) {
        self.image = image;
        [self sendAction:self.action to:self.target];
    }
}
- (NSImageAlignment)imageAlignment {
    return [(NSImageCell *)self.cell imageAlignment];
}
- (void)setImageAlignment:(NSImageAlignment)v {
    [(NSImageCell *)self.cell setImageAlignment:v];
    self.needsDisplay = YES;
}
- (NSImageScaling)imageScaling {
    return [(NSImageCell *)self.cell imageScaling];
}
- (void)setImageScaling:(NSImageScaling)v {
    [(NSImageCell *)self.cell setImageScaling:v];
    self.needsDisplay = YES;
}
- (NSImageFrameStyle)imageFrameStyle {
    return [(NSImageCell *)self.cell imageFrameStyle];
}
- (void)setImageFrameStyle:(NSImageFrameStyle)style {
    if (self.imageFrameStyle == style) return;
    [(NSImageCell *)self.cell setImageFrameStyle:style];
    [self invalidateIntrinsicContentSize];
    self.needsDisplay = YES;
}
- (void)dealloc {
    [_contentTintColor release];
    [super dealloc];
}
@end
