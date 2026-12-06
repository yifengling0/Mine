/* SPDX-License-Identifier: MIT */
#import "cocoa_check.h"
#import <AppKit/AppKit.h>
#import "../../../src/frameworks/AppKit/MineCanvas.h"
#include <math.h>
#include <string.h>
@interface NSGraphicsContext (HiDPIProbe)
+ (instancetype)mineContextWithPixels:(uint32_t *)pixels width:(NSUInteger)width
                               height:(NSUInteger)height backingScale:(CGFloat)scale;
@end
@interface NSImage (HiDPIProbe)
+ (instancetype)mineImageWithPremultipliedPixels:(const uint32_t *)pixels width:(NSUInteger)width height:(NSUInteger)height;
@end
@interface NSView (HiDPIProbe)
- (void)mineDrawTreeInContext:(NSGraphicsContext *)context;
@end
@interface DensityWindow : NSWindow
@property CGFloat testScale;
@end
@implementation DensityWindow
- (CGFloat)backingScaleFactor { return _testScale ?: 1; }
@end
@interface Scene : NSView
@property NSUInteger draws, physicalWidth, physicalHeight;
@property NSAffineTransformStruct observedTransform;
@end
@implementation Scene
- (void)drawRect:(NSRect)dirty {
    MineCanvas canvas=NSGraphicsContext.currentContext.mineCanvas;
    _draws++;_physicalWidth=canvas.width;_physicalHeight=canvas.height;_observedTransform=canvas.transform;
    [NSColor.whiteColor setFill];NSRectFill(self.bounds);
    [NSColor.blackColor setFill];NSRectFill(NSMakeRect(2.5,2,.5,8));
    [@"Hi DPI" drawAtPoint:NSMakePoint(2,28) withAttributes:@{NSFontAttributeName:[NSFont systemFontOfSize:13],NSForegroundColorAttributeName:NSColor.blackColor}];
    [NSGraphicsContext saveGraphicsState];
    NSShadow *shadow=[[[NSShadow alloc] init] autorelease];
    shadow.shadowOffset=NSMakeSize(2,0);shadow.shadowColor=NSColor.blackColor;[shadow set];
    [NSColor.redColor setFill];NSRectFill(NSMakeRect(52,4,3,3));
    [NSGraphicsContext restoreGraphicsState];
}
@end
@interface Solid : NSView
@property(retain) NSColor *color;
@end
@implementation Solid
- (void)drawRect:(NSRect)dirty { [_color setFill];NSRectFill(self.bounds); }
- (void)dealloc { [_color release];[super dealloc]; }
@end
@interface FlippedPattern : NSView
@property(retain) NSImage *image;
@property NSPoint clicked;
@property NSUInteger clicks;
@end
@implementation FlippedPattern
- (BOOL)isFlipped { return YES; }
- (void)drawRect:(NSRect)dirty {
    [NSColor.redColor setFill];NSRectFill(self.bounds);
    [NSGraphicsContext saveGraphicsState];
    NSRectClip(NSMakeRect(2,2,5,4));
    [NSColor.blueColor setFill];NSRectFill(self.bounds);
    [NSGraphicsContext restoreGraphicsState];
    [_image drawInRect:NSMakeRect(9,2,4,4)];
}
- (void)mouseDown:(NSEvent *)event { _clicked=[self convertPoint:event.locationInWindow fromView:nil];_clicks++; }
- (void)dealloc { [_image release];[super dealloc]; }
@end
@interface Capture : NSView {
  @public uint32_t *pixels;NSUInteger width,height;
}
@end
@implementation Capture
- (NSView *)hitTest:(NSPoint)point { return nil; }
- (void)drawRect:(NSRect)dirty {
    MineCanvas canvas=NSGraphicsContext.currentContext.mineCanvas;
    free(pixels);width=canvas.width;height=canvas.height;
    pixels=malloc(width*height*sizeof(*pixels));CHECK(pixels);
    memcpy(pixels,canvas.pixels,width*height*sizeof(*pixels));
}
- (void)dealloc { free(pixels);[super dealloc]; }
@end
static BOOL near(CGFloat a,CGFloat b) { return fabs(a-b)<1e-8; }
static void centerScanGeometry(void) {
    NSView *detached = [[[NSView alloc] initWithFrame:NSMakeRect(0,0,40,40)] autorelease];
    CHECK(NSEqualRects([detached centerScanRect:NSMakeRect(1.2,2.9,3.5,4.3)],
                       NSMakeRect(1.5,2.5,3,5)));
    CHECK(NSEqualRects([detached centerScanRect:NSMakeRect(-2.9,-1.7,1.2,.9)],
                       NSMakeRect(-2.5,-1.5,1,1)));
    DensityWindow *window = [[[DensityWindow alloc] initWithContentRect:NSMakeRect(0,0,80,60)
        styleMask:0 backing:NSBackingStoreBuffered defer:YES] autorelease];
    window.releasedWhenClosed=NO;
    FlippedPattern *parent = [[[FlippedPattern alloc] initWithFrame:NSMakeRect(3.2,4.1,60,40)] autorelease];
    parent.bounds=NSMakeRect(10,20,120,80);[window.contentView addSubview:parent];
    NSView *child = [[[NSView alloc] initWithFrame:NSMakeRect(15.3,25.7,48,32)] autorelease];
    child.bounds=NSMakeRect(-5,-7,96,64);[parent addSubview:child];
    for(NSUInteger scale=1;scale<=2;scale++) {
        window.testScale=scale;
        NSRect source=NSMakeRect(-4.6,-5.8,7.3,9.2);
        NSRect result=[child centerScanRect:source];
        NSRect pixels=[child convertRect:result toView:nil];
        CGFloat edges[]={NSMinX(pixels)*scale,NSMinY(pixels)*scale,
                         NSMaxX(pixels)*scale,NSMaxY(pixels)*scale};
        for(unsigned i=0;i<4;i++)CHECK(near(edges[i]-floor(edges[i]),.5));
        NSRect repeated=[child centerScanRect:result];
        CHECK(near(result.origin.x,repeated.origin.x) && near(result.origin.y,repeated.origin.y) &&
              near(result.size.width,repeated.size.width) && near(result.size.height,repeated.size.height));
    }
    [window close];
}
static uint32_t sample(Capture *capture,NSPoint window,NSUInteger scale) {
    NSUInteger x=(NSUInteger)floor(window.x*scale),y=(NSUInteger)floor(window.y*scale);
    CHECK(x<capture->width && y<capture->height);
    return capture->pixels[(capture->height-1-y)*capture->width+x];
}
static uint32_t at(Capture *capture,NSView *view,CGFloat x,CGFloat y,NSUInteger scale) {
    return sample(capture,[view convertPoint:NSMakePoint(x,y) toView:nil],scale);
}
static void deviceContext(void) {
    @autoreleasepool {
        uint32_t *pixels=calloc(32*20,sizeof(*pixels));CHECK(pixels);
        NSGraphicsContext *ctx=[NSGraphicsContext mineContextWithPixels:pixels width:32 height:20 backingScale:2];
        [NSGraphicsContext saveGraphicsState];[NSGraphicsContext setCurrentContext:ctx];
        MineCanvas canvas=ctx.mineCanvas;
        CHECK(canvas.width==32 && canvas.height==20 && near(canvas.transform.m11,2) && near(canvas.transform.m22,2));
        NSRectClip(NSMakeRect(2,2,2,2));[NSColor.redColor setFill];NSRectFill(NSMakeRect(0,0,16,10));
        for(NSUInteger y=0;y<20;y++)for(NSUInteger x=0;x<32;x++) {
            BOOL inside=x>=4 && x<8 && y>=12 && y<16;
            CHECK(pixels[y*32+x]==(inside ? 0xffff0000u : 0));
        }
        [NSGraphicsContext restoreGraphicsState];
    }
}
int main(void) { @autoreleasepool {
    centerScanGeometry();
    deviceContext();
    DensityWindow *window=[[[DensityWindow alloc] initWithContentRect:NSMakeRect(0,0,64,48)
        styleMask:0 backing:NSBackingStoreBuffered defer:YES] autorelease];window.releasedWhenClosed=NO;
    Scene *scene=[[[Scene alloc] initWithFrame:NSMakeRect(0,0,64,48)] autorelease];window.contentView=scene;
    FlippedPattern *flipped=[[[FlippedPattern alloc] initWithFrame:NSMakeRect(12,4,16,12)] autorelease];
    const uint32_t colors[]={0xffff0000,0xff00ff00,0xff0000ff,0xffffff00};
    flipped.image=[NSImage mineImageWithPremultipliedPixels:colors width:2 height:2];[scene addSubview:flipped];
    Solid *group=[[[Solid alloc] initWithFrame:NSMakeRect(34,4,12,12)] autorelease];group.color=NSColor.redColor;group.alphaValue=.5;[scene addSubview:group];
    Solid *blue=[[[Solid alloc] initWithFrame:NSMakeRect(2,2,8,8)] autorelease];blue.color=NSColor.blueColor;[group addSubview:blue];
    Solid *overflow=[[[Solid alloc] initWithFrame:NSMakeRect(8,8,8,8)] autorelease];overflow.color=NSColor.blueColor;[group addSubview:overflow];
    Capture *capture=[[[Capture alloc] initWithFrame:scene.bounds] autorelease];[scene addSubview:capture];
    uint32_t *one=NULL;NSUInteger textDifferent=0,textDetail=0;
    for(NSUInteger scale=1;scale<=2;scale++) {
        window.testScale=scale;[window display];
        CHECK(scene.physicalWidth==64*scale && scene.physicalHeight==48*scale);
        CHECK(capture->width==64*scale && capture->height==48*scale);
        CHECK(near(scene.observedTransform.m11,scale) && near(scene.observedTransform.m22,scale));
        CHECK(near(scene.observedTransform.tX,0) && near(scene.observedTransform.tY,0));
        CHECK(NSEqualSizes(scene.bounds.size,NSMakeSize(64,48)) && NSEqualSizes(flipped.bounds.size,NSMakeSize(16,12)));
        CHECK(at(capture,flipped,3,3,scale)==0xff0000ff && at(capture,flipped,1,3,scale)==0xffff0000);
        CHECK(at(capture,group,1,1,scale)==0xffff8080 && at(capture,group,4,4,scale)==0xff8080ff);
        CHECK(at(capture,group,10,10,scale)==0xff8080ff && at(capture,scene,47,14,scale)==0xffffffff);
        CHECK(at(capture,scene,53,5,scale)==0xffff0000 && at(capture,scene,56,5,scale)==0xff000000);
        CHECK(at(capture,scene,59,5,scale)==0xffffffff);
        NSRect cacheRect = NSMakeRect(1,1,5,5);
        NSBitmapImageRep *cache = [flipped bitmapImageRepForCachingDisplayInRect:cacheRect];
        CHECK(cache.pixelsWide==5*scale && cache.pixelsHigh==5*scale);
        CHECK(NSEqualSizes(cache.size,cacheRect.size));
        [flipped setNeedsDisplay:YES];
        NSGraphicsContext *previous = NSGraphicsContext.currentContext;
        [flipped cacheDisplayInRect:cacheRect toBitmapImageRep:cache];
        CHECK(flipped.needsDisplay && NSGraphicsContext.currentContext==previous);
        const unsigned char *redCache = cache.bitmapData;
        const unsigned char *blueCache = redCache + 2*scale*cache.bytesPerRow + 2*scale*4;
        CHECK(redCache[0]==255 && redCache[2]==0 && redCache[3]==255);
        CHECK(blueCache[0]==0 && blueCache[2]==255 && blueCache[3]==255);
        uint32_t red=at(capture,flipped,9.2,2.2,scale),green=at(capture,flipped,12.8,2.2,scale);
        uint32_t bluePixel=at(capture,flipped,9.2,5.8,scale),yellow=at(capture,flipped,12.8,5.8,scale);
        CHECK(((red>>16)&255)>200 && ((red>>8)&255)<50 && (red&255)<50);
        CHECK(((green>>8)&255)>200 && ((green>>16)&255)<50);
        CHECK((bluePixel&255)>200 && ((bluePixel>>16)&255)<50);
        CHECK(((yellow>>16)&255)>200 && ((yellow>>8)&255)>200 && (yellow&255)<50);
        NSPoint logical=NSMakePoint(3,3),point=[flipped convertPoint:logical toView:nil];
        CHECK([scene hitTest:point]==flipped);
        CHECK(NSEqualPoints([flipped convertPointToBacking:logical],NSMakePoint(3*scale,3*scale)));
        [window sendEvent:[NSEvent mouseEventWithType:NSEventTypeLeftMouseDown location:point modifierFlags:0
            timestamp:1 windowNumber:window.windowNumber context:nil eventNumber:1 clickCount:1 pressure:1]];
        CHECK(flipped.clicks==scale && NSEqualPoints(flipped.clicked,logical));
        if(scale==1){one=malloc(64*48*sizeof(*one));CHECK(one);memcpy(one,capture->pixels,64*48*sizeof(*one));}
        else {
            // A half-logical-pixel stem has distinct adjacent device pixels.
            CHECK(sample(capture,NSMakePoint(2.1,3),2)==0xffffffff);
            CHECK(sample(capture,NSMakePoint(2.6,3),2)==0xff000000);
            // Compare only the text area, excluding the authored thin geometry.
            // Genuine 2x glyph rasterization has detail inside nearest-neighbor
            // 2x2 blocks and differs from merely enlarging the 1x text bitmap.
            for(NSUInteger y=2;y<20;y++)for(NSUInteger x=2;x<61;x++) {
                uint32_t first=capture->pixels[(2*y)*128+2*x];BOOL detail=NO;
                for(NSUInteger dy=0;dy<2;dy++)for(NSUInteger dx=0;dx<2;dx++) {
                    uint32_t p=capture->pixels[(2*y+dy)*128+2*x+dx];
                    if(p!=one[y*64+x])textDifferent++;
                    if(p!=first)detail=YES;
                }
                if(detail)textDetail++;
            }
            CHECK(textDifferent>100 && textDetail>10);
        }
    }
    free(one);[window close];
    puts("appkit-hidpi:physical 1x/2x canvas clip flipped image group-alpha logical input");
    fprintf(stderr,"text differences=%lu detail-blocks=%lu\n",(unsigned long)textDifferent,(unsigned long)textDetail);
}return 0; }
