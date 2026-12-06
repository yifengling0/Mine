/* SPDX-License-Identifier: MIT */
#import "cocoa_check.h"
#import <AppKit/AppKit.h>
#include <stdint.h>
@interface NSGraphicsContext (BoxProbe)
+ (instancetype)mineContextWithPixels:(uint32_t *)pixels width:(NSUInteger)width height:(NSUInteger)height backingScale:(CGFloat)scale;
@end
static uint32_t sample(uint32_t *pixels,NSUInteger scale,NSUInteger x,NSUInteger y) {
    return pixels[(20*scale-1-y*scale)*40*scale+x*scale];
}
static void patternFill(void) {
    NSImage *tile = [NSImage imageWithSize:NSMakeSize(8, 4) flipped:NO drawingHandler:^BOOL(NSRect rect) {
        [NSColor.redColor setFill];
        NSRectFill(NSMakeRect(0, 0, 4, 4));
        [NSColor.blueColor setFill];
        NSRectFill(NSMakeRect(4, 0, 4, 4));
        return YES;
    }];
    NSColor *pattern = [NSColor colorWithPatternImage:tile];
    CHECK(pattern.type == NSColorTypePattern && pattern.patternImage == tile);
    CHECK(CGColorGetPattern(pattern.CGColor));
    for (NSUInteger scale = 1; scale <= 2; scale++) {
        uint32_t *pixels = calloc(40 * 20 * scale * scale, 4);
        CHECK(pixels);
        [NSGraphicsContext saveGraphicsState];
        [NSGraphicsContext setCurrentContext:[NSGraphicsContext mineContextWithPixels:pixels
            width:40*scale height:20*scale backingScale:scale]];
        [pattern setFill];
        [NSGraphicsContext saveGraphicsState];
        [NSColor.greenColor setFill];
        NSRectFill(NSMakeRect(0, 0, 4, 4));
        [NSGraphicsContext restoreGraphicsState];
        NSRectFill(NSMakeRect(8, 0, 24, 4));
        CHECK(sample(pixels, scale, 1, 1) == 0xff00ff00);
        CHECK(sample(pixels, scale, 10, 1) == 0xffff0000);
        CHECK(sample(pixels, scale, 14, 1) == 0xff0000ff);
        CHECK(sample(pixels, scale, 18, 1) == sample(pixels, scale, 10, 1));
        CHECK(sample(pixels, scale, 34, 1) == 0);
        [NSGraphicsContext restoreGraphicsState];
    }
}
@interface FlippedBox : NSBox @end
@implementation FlippedBox
- (BOOL)isFlipped { return YES; }
@end
static void titleOpening(void) {
    for(NSUInteger scale=1;scale<=2;scale++)for(NSUInteger flip=0;flip<2;flip++)
        for(NSUInteger bottom=0;bottom<2;bottom++) {
            @autoreleasepool {
                Class type=flip ? FlippedBox.class : NSBox.class;
                NSBox *box=[[[type alloc]
                    initWithFrame:NSMakeRect(0,0,120,60)] autorelease];
                box.boxType=NSBoxOldStyle;
                box.title=@"                ";box.titleFont=[NSFont systemFontOfSize:13];
                box.titlePosition=bottom ? NSAtBottom : NSAtTop;
                box.borderType=NSLineBorder;box.borderColor=NSColor.redColor;
                box.borderWidth=1;box.fillColor=NSColor.clearColor;
                NSUInteger w=120*scale,h=60*scale;
                uint32_t *pixels=malloc(w*h*4);CHECK(pixels);
                for(NSUInteger y=0;y<h;y++)for(NSUInteger x=0;x<w;x++)
                    pixels[y*w+x]=((x/scale+y/scale)%2) ? 0xff22aa44 : 0xff4488cc;
                [NSGraphicsContext saveGraphicsState];
                [NSGraphicsContext setCurrentContext:[NSGraphicsContext mineContextWithPixels:pixels width:w height:h backingScale:scale]];
                [box drawRect:box.bounds];
                NSRect t=box.titleRect,b=box.borderRect;
                CGFloat lineY=bottom!=flip ? NSMinY(b) : NSMaxY(b)-1;
                NSUInteger py=h-1-(NSUInteger)(lineY*scale);
                NSUInteger inside=(NSUInteger)((NSMidX(t))*scale),outside=110*scale;
                uint32_t unchanged=((inside/scale+py/scale)%2) ? 0xff22aa44 : 0xff4488cc;
                CHECK(pixels[py*w+inside]==unchanged);
                CHECK(pixels[py*w+outside]==0xffff0000);
                [NSGraphicsContext restoreGraphicsState];
            }
        }
}
static void geometry(void) {
    NSBox *box=[[[NSBox alloc] initWithFrame:NSMakeRect(0,0,200,100)] autorelease];
    box.title=@"Group";box.titleFont=[NSFont systemFontOfSize:11];box.contentViewMargins=NSZeroSize;
    NSEdgeInsets i=box.alignmentRectInsets;CHECK(i.top==0 && i.left==3 && i.bottom==4 && i.right==3);
    CHECK(box.titleRect.origin.x==10 && NSMaxY(box.borderRect)==NSMinY(box.titleRect)-1);
    CHECK(box.contentView.frame.origin.x==3 && box.contentView.frame.origin.y==3 && box.contentView.frame.size.width==194);
    NSRect manual=NSMakeRect(3,3,194,80);box.contentView.frame=manual;[box layoutSubtreeIfNeeded];
    CHECK(NSEqualRects(box.contentView.frame,manual));
    box.frameSize=NSMakeSize(200,110);
    CHECK(box.contentView.frame.size.height==110-6-box.titleRect.size.height-1);
    box.contentViewMargins=NSMakeSize(4,5);
    CHECK(box.contentView.frame.origin.x==7 && box.contentView.frame.origin.y==8 && box.contentView.frame.size.width==186);
    box.titlePosition=NSNoTitle;i=box.alignmentRectInsets;
    CHECK(i.top==2 && box.contentView.frame.size.height==94);
    box.boxType=NSBoxCustom;box.titlePosition=NSAtTop;CHECK(NSIsEmptyRect(box.titleRect));
}
int main(void) { @autoreleasepool {
    CGFloat white = 0, alpha = 0;
    [[NSColor colorWithWhite:.4 alpha:.8] getWhite:&white alpha:&alpha];
    CHECK(white == .4 && alpha == .8);
    NSColor *extended = [NSColor colorWithWhite:1.25 alpha:2];
    [extended getWhite:&white alpha:&alpha];
    CHECK(white == 1.25 && alpha == 1);
    NSBox *box=[[[NSBox alloc] initWithFrame:NSMakeRect(0,0,40,20)] autorelease];box.boxType=NSBoxCustom;
    box.titlePosition=NSNoTitle;box.borderType=NSNoBorder;
    for(NSUInteger scale=1;scale<=2;scale++) {
        uint32_t *pixels=malloc(40*20*scale*scale*4);CHECK(pixels);
        for(NSUInteger i=0;i<40*20*scale*scale;i++)pixels[i]=0xff00ff00;
        [NSGraphicsContext saveGraphicsState];[NSGraphicsContext setCurrentContext:[NSGraphicsContext mineContextWithPixels:pixels width:40*scale height:20*scale backingScale:scale]];
        box.fillColor=NSColor.clearColor;[box drawRect:box.bounds];
        for(NSUInteger i=0;i<40*20*scale*scale;i++)CHECK(pixels[i]==0xff00ff00);
        box.fillColor=[NSColor colorWithSRGBRed:1 green:0 blue:0 alpha:.5];box.cornerRadius=4;
        [box drawRect:box.bounds];uint32_t center=sample(pixels,scale,20,10);
        CHECK((center>>24)==255 && ((center>>16)&255)>=127 && ((center>>16)&255)<=128 && ((center>>8)&255)>=127 && ((center>>8)&255)<=128 && (center&255)==0);
        CHECK(sample(pixels,scale,0,0)==0xff00ff00);
        [NSGraphicsContext restoreGraphicsState]; // NSGraphicsContext owns the bitmap.
    }
    titleOpening();
    geometry();
    patternFill();
    puts("box-paint:clear preserves parent translucent source-over rounded corners 1x/2x");
} return 0; }
