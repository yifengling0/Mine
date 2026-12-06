/* SPDX-License-Identifier: MIT */
#import "AppKitPrivate.h"
#include <math.h>
#include <limits.h>
static NSCursor *current;
static NSMutableArray *cursorStack;
static BOOL hiddenUntilMotion;
@implementation NSCursor {
    const char *_waylandName;
    NSImage *_image;
    NSPoint _hotSpot;
    NSData *_cursorPixels;
    int32_t _pixelWidth, _pixelHeight, _pixelScale;
}
- (instancetype)initWithImage:(NSImage *)image hotSpot:(NSPoint)hotSpot {
    if (!(self = [super init])) return nil;
    _image = [image retain];
    _hotSpot = hotSpot;
    return self;
}
- (void)dealloc {
    [_image release];
    [_cursorPixels release];
    [super dealloc];
}
- (NSImage *)image { return _image; }
- (NSPoint)hotSpot { return _hotSpot; }
- (int32_t)mineRasterScale {
    NSWindow *window = NSApp.currentEvent.window ?: NSApp.keyWindow;
    CGFloat scale = window.backingScaleFactor ?: NSScreen.mainScreen.backingScaleFactor;
    return (int32_t)fmax(1, fmin(8, ceil(scale)));
}
- (BOOL)mineApplyImage {
    if (!_image) return NO;
    int32_t rasterScale = [self mineRasterScale];
    NSSize size = _image.size;
    double width = ceil(size.width) * rasterScale, height = ceil(size.height) * rasterScale;
    if (!(width > 0 && height > 0 && width <= INT_MAX / 4 && height <= INT_MAX / (width * 4)))
        return NO;
    if (!_cursorPixels || _pixelScale != rasterScale || _pixelWidth != width || _pixelHeight != height) {
        NSRect rect = NSMakeRect(0, 0, width, height);
        CGImageRef image = [_image CGImageForProposedRect:&rect context:nil hints:nil];
        CGColorSpaceRef space = CGColorSpaceCreateDeviceRGB();
        CGContextRef bitmap = CGBitmapContextCreate(NULL, (size_t)width, (size_t)height, 8,
            (size_t)width * 4, space, kCGImageAlphaPremultipliedFirst | kCGBitmapByteOrder32Little);
        CGColorSpaceRelease(space);
        if (!image || !bitmap) { if (bitmap) CGContextRelease(bitmap); return NO; }
        CGContextDrawImage(bitmap, rect, image);
        NSData *pixels = [[NSData alloc] initWithBytes:CGBitmapContextGetData(bitmap)
            length:(NSUInteger)width * (NSUInteger)height * 4];
        CGContextRelease(bitmap);
        [_cursorPixels release]; _cursorPixels = pixels;
        _pixelWidth = (int32_t)width; _pixelHeight = (int32_t)height; _pixelScale = rasterScale;
    }
    int32_t hotX = (int32_t)fmax(0, fmin(ceil(size.width) - 1, isfinite(_hotSpot.x) ? _hotSpot.x : 0));
    int32_t hotY = (int32_t)fmax(0, fmin(ceil(size.height) - 1, isfinite(_hotSpot.y) ? _hotSpot.y : 0));
    return mine_window_cursor_image(_pixelWidth, _pixelHeight, _pixelScale, hotX, hotY,
        _cursorPixels.bytes, hiddenUntilMotion) == 0;
}
+ (NSCursor *)mineCursorNamed:(NSString *)name {
    static NSMutableDictionary *cursors;
    @synchronized(NSCursor.class) {
        if(!cursors)cursors=[NSMutableDictionary new];
        NSCursor *cursor=cursors[name];
        if(!cursor) {
            cursor=[[NSCursor new] autorelease];
            cursor->_waylandName=[name UTF8String];
            cursors[name]=cursor;
        }
        return cursor;
    }
}
+ (NSCursor *)arrowCursor {return [self mineCursorNamed:@"default"];}
+ (NSCursor *)pointingHandCursor {return [self mineCursorNamed:@"pointer"];}
+ (NSCursor *)IBeamCursor {return [self mineCursorNamed:@"text"];}
+ (NSCursor *)IBeamCursorForVerticalLayout {return [self mineCursorNamed:@"vertical-text"];}
+ (NSCursor *)crosshairCursor {return [self mineCursorNamed:@"crosshair"];}
+ (NSCursor *)openHandCursor {return [self mineCursorNamed:@"grab"];}
+ (NSCursor *)closedHandCursor {return [self mineCursorNamed:@"grabbing"];}
+ (NSCursor *)dragCopyCursor {return [self mineCursorNamed:@"copy"];}
+ (NSCursor *)dragLinkCursor {return [self mineCursorNamed:@"alias"];}
+ (NSCursor *)operationNotAllowedCursor {return [self mineCursorNamed:@"not-allowed"];}
+ (NSCursor *)resizeLeftRightCursor {return [self mineCursorNamed:@"ew-resize"];}
+ (NSCursor *)resizeUpDownCursor {return [self mineCursorNamed:@"ns-resize"];}
+ (NSCursor *)resizeLeftCursor {return [self mineCursorNamed:@"w-resize"];}
+ (NSCursor *)resizeRightCursor {return [self mineCursorNamed:@"e-resize"];}
+ (NSCursor *)resizeUpCursor {return [self mineCursorNamed:@"n-resize"];}
+ (NSCursor *)resizeDownCursor {return [self mineCursorNamed:@"s-resize"];}
+ (NSCursor *)contextualMenuCursor {return [self mineCursorNamed:@"context-menu"];}
+ (NSCursor *)currentCursor {
    return current ?: self.arrowCursor;
}
+ (void)mineApply {
    NSCursor *cursor = self.currentCursor;
    if (![cursor mineApplyImage])
        mine_window_cursor(cursor->_waylandName ?: "default",hiddenUntilMotion);
}
+ (void)setHiddenUntilMouseMoves:(BOOL)hidden {
    if (hiddenUntilMotion == hidden)
        return;
    hiddenUntilMotion = hidden;
    [self mineApply];
}
- (void)set {
    if (current == self) {
        if (_image && _pixelScale != [self mineRasterScale]) [NSCursor mineApply];
        return;
    }
    [self retain];
    [current release];
    current = self;
    [NSCursor mineApply];
}
- (void)push {
    if (!cursorStack) cursorStack = [NSMutableArray new];
    [cursorStack addObject:NSCursor.currentCursor];
    [self set];
}
+ (void)pop {
    NSCursor *previous = cursorStack.lastObject;
    if (previous) {
        [previous set];
        [cursorStack removeLastObject];
    }
}
- (void)pop {
    [NSCursor pop];
}
@end
