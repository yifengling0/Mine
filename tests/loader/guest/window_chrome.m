/* SPDX-License-Identifier: MIT */
#import "cocoa_check.h"
#import <AppKit/AppKit.h>
#include <mine/window_abi.h>
#include <stdint.h>
#include <string.h>
#include <math.h>
@interface NSView (ChromeProbe)
- (void)mineDrawTreeInContext:(NSGraphicsContext *)context;
@end
@interface NSGraphicsContext (ChromeProbe)
+ (instancetype)mineContextWithPixels:(uint32_t *)pixels width:(NSUInteger)width height:(NSUInteger)height backingScale:(CGFloat)scale;
@end
@interface NSWindow (ChromeProbe)
- (void)mineReceiveHostEvent:(const struct mine_window_event *)event;
@end
@interface ChromeWindow : NSWindow
@property NSUInteger closes,minimizes,zooms,fullscreens,drags;
@end
@implementation ChromeWindow
- (BOOL)isKeyWindow { return YES; }
- (void)performClose:(id)sender { ++_closes; }
- (void)miniaturize:(id)sender { ++_minimizes; }
- (void)zoom:(id)sender { ++_zooms; }
- (void)toggleFullScreen:(id)sender { ++_fullscreens; }
- (void)performWindowDragWithEvent:(NSEvent *)event {
    CHECK(event.windowNumber==self.windowNumber && event.type==NSEventTypeLeftMouseDown);
    ++_drags;
}
@end
@interface ClickView : NSView
@property NSUInteger clicks;
@end
@implementation ClickView
- (void)mouseDown:(NSEvent *)event { ++_clicks; }
@end
static void mouse(NSWindow *window,NSEventType type,NSPoint point,NSInteger clicks) {
    [window sendEvent:[NSEvent mouseEventWithType:type location:point modifierFlags:0 timestamp:1
        windowNumber:window.windowNumber context:nil eventNumber:1 clickCount:clicks
        pressure:type==NSEventTypeLeftMouseUp ? 0 : 1]];
}
static void click(NSWindow *window,NSPoint point,NSInteger clicks) {
    mouse(window,NSEventTypeLeftMouseDown,point,clicks);
    mouse(window,NSEventTypeLeftMouseUp,point,clicks);
}
static uint32_t *paint(NSView *view,NSUInteger scale) {
    NSUInteger width=NSWidth(view.window.frame)*scale,height=NSHeight(view.window.frame)*scale;
    uint32_t *pixels=calloc(width*height,4);CHECK(pixels);
    [NSGraphicsContext saveGraphicsState];
    [NSGraphicsContext setCurrentContext:[NSGraphicsContext mineContextWithPixels:pixels width:width height:height backingScale:scale]];
    [view mineDrawTreeInContext:NSGraphicsContext.currentContext];
    [NSGraphicsContext restoreGraphicsState];return pixels;
}
static uint32_t pixel(uint32_t *pixels,NSWindow *window,NSUInteger scale,CGFloat x,CGFloat y) {
    NSUInteger width=NSWidth(window.frame)*scale,height=NSHeight(window.frame)*scale;
    return pixels[(height-1-(NSUInteger)(y*scale))*width+(NSUInteger)(x*scale)];
}
int main(void) { @autoreleasepool {
    ChromeWindow *window=[[[ChromeWindow alloc] initWithContentRect:NSMakeRect(7,9,320,100)
        styleMask:NSWindowStyleMaskTitled|NSWindowStyleMaskClosable|NSWindowStyleMaskMiniaturizable|NSWindowStyleMaskResizable
        backing:NSBackingStoreBuffered defer:YES] autorelease];window.releasedWhenClosed=NO;
    // Native macOS 26.6.2: the VLC main nib's 716x333 content has a 716x361 frame.
    CHECK(NSEqualRects(window.frame,NSMakeRect(7,9,320,128)));
    CHECK(NSEqualRects(window.contentLayoutRect,NSMakeRect(0,0,320,100)));
    CHECK(NSEqualRects(window.contentView.frame,window.contentLayoutRect));
    window.title=@"VLC media player";
    NSButton *close=[window standardWindowButton:NSWindowCloseButton],*mini=[window standardWindowButton:NSWindowMiniaturizeButton],*zoom=[window standardWindowButton:NSWindowZoomButton];
    CHECK(close && mini && zoom && close.superview==mini.superview && mini.superview==zoom.superview);
    CHECK(NSEqualSizes(close.cell.cellSize,NSMakeSize(14,16)) &&
          NSEqualSizes(close.intrinsicContentSize,close.cell.cellSize) &&
          NSEqualRects([close alignmentRectForFrame:close.frame],close.frame));
    CHECK([window standardWindowButton:NSWindowFullScreenButton]==zoom && ![window standardWindowButton:NSWindowToolbarButton]);
    NSView *bar=close.superview;CHECK(NSEqualRects(bar.frame,NSMakeRect(0,100,320,28)));
    for(NSUInteger scale=1;scale<=2;scale++) {
        uint32_t *pixels=paint(bar,scale);
        uint32_t red=pixel(pixels,window,scale,19,114),yellow=pixel(pixels,window,scale,41,114),green=pixel(pixels,window,scale,63,114);
        CHECK((red>>24)==255 && ((red>>16)&255)>240 && ((red>>8)&255)<120);
        CHECK((yellow>>24)==255 && ((yellow>>16)&255)>240 && ((yellow>>8)&255)>150);
        CHECK((green>>24)==255 && ((green>>8)&255)>150 && ((green>>16)&255)<100);
        CHECK(pixel(pixels,window,scale,10,10)==0); // The chrome never paints the content.
        NSUInteger ink=0,left=320*scale,right=0;
        for(NSUInteger y=107*scale;y<122*scale;y++)for(NSUInteger x=80*scale;x<240*scale;x++)
            if((pixel(pixels,window,scale,(CGFloat)x/scale,(CGFloat)y/scale)&0xffffff)<0x999999) {
                ink++;if(x<left)left=x;if(x>right)right=x;
            }
        CHECK(ink>30*scale && fabs((CGFloat)(left+right)/(2*scale)-160)<3);
        // NSGraphicsContext owns the bitmap.
    }
    ClickView *content=[[[ClickView alloc] initWithFrame:window.contentLayoutRect] autorelease];window.contentView=content;
    click(window,NSMakePoint(19,114),1);click(window,NSMakePoint(41,114),1);click(window,NSMakePoint(63,114),1);
    CHECK(window.closes==1 && window.minimizes==1 && window.fullscreens==1);
    click(window,NSMakePoint(200,114),1);click(window,NSMakePoint(200,114),2);
    CHECK(window.drags==0 && window.zooms==1);
    mouse(window,NSEventTypeLeftMouseDown,NSMakePoint(200,114),1);
    mouse(window,NSEventTypeLeftMouseDragged,NSMakePoint(202,114),1);
    CHECK(window.drags==0);
    mouse(window,NSEventTypeLeftMouseDragged,NSMakePoint(203,114),1);
    mouse(window,NSEventTypeLeftMouseDragged,NSMakePoint(206,114),1);
    mouse(window,NSEventTypeLeftMouseUp,NSMakePoint(206,114),1);
    CHECK(window.drags==1);
    click(window,NSMakePoint(19,14),1);CHECK(content.clicks==1);
    window.collectionBehavior=NSWindowCollectionBehaviorFullScreenNone;[zoom performClick:nil];CHECK(window.zooms==2);
    [window setContentSize:NSMakeSize(400,120)];CHECK(NSEqualSizes(window.frame.size,NSMakeSize(400,148)));
    CHECK(NSEqualRects(bar.frame,NSMakeRect(0,120,400,28)));
    window.styleMask=NSWindowStyleMaskTitled;CHECK(!close.enabled && !mini.enabled && !zoom.enabled);
    click(window,NSMakePoint(19,134),1);CHECK(window.closes==1);
    window.styleMask=NSWindowStyleMaskTitled|NSWindowStyleMaskFullSizeContentView;
    // Native public-state oracle: style changes preserve content size; full-size
    // frame/content are equal while layout still excludes the caption.
    CHECK(NSEqualSizes(window.frame.size,NSMakeSize(400,120)) && NSEqualSizes(window.contentView.frame.size,window.frame.size));
    CHECK(NSEqualSizes(window.contentLayoutRect.size,NSMakeSize(400,92)));
    CHECK(NSEqualSizes([window contentRectForFrameRect:window.frame].size,window.frame.size));
    CHECK(NSEqualSizes([window frameRectForContentRect:NSMakeRect(0,0,400,120)].size,window.frame.size));
    NSToolbar *toolbar=[[[NSToolbar alloc] initWithIdentifier:@"Full size chrome"] autorelease];window.toolbar=toolbar;
    CHECK(NSEqualSizes(window.frame.size,NSMakeSize(400,120)));
    NSSize decoratedLayout=window.contentLayoutRect.size;CHECK(decoratedLayout.height<=92);
    for(NSUInteger i=0;i<3;i++) {
        toolbar.visible=NO;CHECK(NSEqualSizes(window.frame.size,NSMakeSize(400,120)));
        CHECK(NSEqualSizes(window.contentLayoutRect.size,NSMakeSize(400,92)));
        toolbar.visible=YES;CHECK(NSEqualSizes(window.frame.size,NSMakeSize(400,120)));
        CHECK(NSEqualSizes(window.contentLayoutRect.size,decoratedLayout));
    }
    window.toolbar=nil;CHECK(NSEqualSizes(window.frame.size,NSMakeSize(400,120)) && NSHeight(window.contentLayoutRect)==92);
    struct mine_window_event event={.window=window.windowNumber,.kind=MINE_WIN_RESIZE,.width=400,.height=148,.flags=MINE_WINDOW_FLAG_FULLSCREEN};
    [window mineReceiveHostEvent:&event];
    CHECK(bar.hidden && [window standardWindowButton:NSWindowCloseButton] == close);
    CHECK([window standardWindowButton:NSWindowMiniaturizeButton] == mini);
    CHECK([window standardWindowButton:NSWindowZoomButton] == zoom);
    CHECK(NSHeight(window.contentLayoutRect)==148);
    event.flags=0;[window mineReceiveHostEvent:&event];CHECK(!bar.hidden && NSHeight(window.contentLayoutRect)==120);
    window.styleMask=NSWindowStyleMaskBorderless;CHECK(bar.hidden && ![window standardWindowButton:NSWindowCloseButton]);
    CHECK(NSEqualSizes(window.frame.size,NSMakeSize(400,148)) && NSEqualSizes(window.contentView.frame.size,NSMakeSize(400,148)));
    window.styleMask=NSWindowStyleMaskFullSizeContentView;window.toolbar=toolbar;
    CHECK(NSEqualSizes(window.contentView.frame.size,window.contentLayoutRect.size) && NSHeight(window.contentLayoutRect)==148);
    window.toolbar=nil;
    [window close];
    puts("window-chrome:titlebar native height 1x/2x title traffic lights content coordinates actions style fullscreen");
} return 0; }
