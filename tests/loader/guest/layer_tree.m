/* SPDX-License-Identifier: MIT */
#include "cocoa_check.h"
#import <AppKit/AppKit.h>
#import <QuartzCore/QuartzCore.h>
@interface LayerProbe : NSObject
@end
static int displays, actionRequests;
@implementation LayerProbe
- (void)displayLayer:(CALayer *)layer {
    ++displays;
}
- (id<CAAction>)actionForLayer:(CALayer *)layer forKey:(NSString *)key {
    ++actionRequests;
    return nil;
}
@end
@interface DrawLayerProbe : NSObject
@end
@implementation DrawLayerProbe
- (void)drawLayer:(CALayer *)layer inContext:(CGContextRef)context {
    CGContextSetRGBFillColor(context, 1, 0, 0, 1);
    CGContextFillRect(context, layer.bounds);
}
@end
@interface FlippedLayerView : NSView @end
@implementation FlippedLayerView
- (BOOL)isFlipped { return YES; }
@end
@interface NSView (ToolTipProbe)
- (NSString *)mineToolTipAtWindowPoint:(NSPoint)point;
@end
static int toolTipOwnerDeaths;
@interface ToolTipOwnerProbe : NSObject {
@public
    NSToolTipTag lastTag;
    NSPoint lastPoint;
    void *lastData;
}
@end
@implementation ToolTipOwnerProbe
- (NSString *)view:(NSView *)view stringForToolTip:(NSToolTipTag)tag point:(NSPoint)point userData:(void *)data {
    lastTag = tag; lastPoint = point; lastData = data;
    [view removeToolTip:tag];
    return @"dynamic tip";
}
- (void)dealloc { ++toolTipOwnerDeaths; [super dealloc]; }
@end
int main(void) {
    @autoreleasepool {
        NSView *view = [[[NSView alloc] initWithFrame:NSMakeRect(0, 0, 64, 32)] autorelease];
        view.wantsLayer = YES;
        CALayer *root = view.layer, *child = [CALayer layer];
        CHECK(root && NSEqualRects(root.frame, view.bounds));
        CHECK(NSEqualPoints([view convertPointToLayer:NSMakePoint(3, 7)], NSMakePoint(3, 7)));
        root.contentsScale = 2;
        CHECK(NSEqualSizes([view convertSizeToLayer:NSMakeSize(8, 4)], NSMakeSize(8, 4)));
        NSView *flipped = [[[FlippedLayerView alloc] initWithFrame:NSMakeRect(0, 0, 80, 40)] autorelease];
        flipped.bounds = NSMakeRect(10, 20, 80, 40);
        flipped.wantsLayer = YES;
        CHECK(NSEqualPoints([flipped convertPointToLayer:NSMakePoint(10, 20)], NSMakePoint(0, 40)));
        NSRect sample = NSMakeRect(14, 26, 8, 6);
        NSRect converted = [flipped convertRectToLayer:sample];
        CHECK(NSEqualRects(converted, NSMakeRect(4, 28, 8, 6)));
        CHECK(NSEqualRects([flipped convertRectFromLayer:converted], sample));
        flipped.layer.bounds = NSMakeRect(5, 9, 160, 120);
        CHECK(NSEqualPoints([flipped convertPointToLayer:NSMakePoint(30, 30)], NSMakePoint(45, 99)));
        CHECK(NSEqualPoints([flipped convertPointFromLayer:NSMakePoint(45, 99)], NSMakePoint(30, 30)));
        CHECK(NSEqualSizes([flipped convertSizeToLayer:NSMakeSize(8, 6)], NSMakeSize(16, 18)));
        CHECK(NSEqualSizes([flipped convertSizeFromLayer:NSMakeSize(16, 18)], NSMakeSize(8, 6)));
        view.toolTip = @"fallback";
        NSToolTipTag stringTag = [view addToolTipRect:NSMakeRect(2, 3, 10, 10) owner:@"region" userData:NULL];
        CHECK(stringTag && [[view mineToolTipAtWindowPoint:NSMakePoint(4, 5)] isEqual:@"region"]);
        CHECK([[view mineToolTipAtWindowPoint:NSMakePoint(30, 20)] isEqual:@"fallback"]);
        [view removeToolTip:stringTag];
        ToolTipOwnerProbe *tipOwner = [ToolTipOwnerProbe new];
        int payload = 42;
        NSToolTipTag dynamicTag = [view addToolTipRect:NSMakeRect(2, 3, 10, 10) owner:tipOwner userData:&payload];
        @autoreleasepool {
            CHECK(dynamicTag != stringTag && [[view mineToolTipAtWindowPoint:NSMakePoint(4, 5)] isEqual:@"dynamic tip"]);
            CHECK(tipOwner->lastTag == dynamicTag && NSEqualPoints(tipOwner->lastPoint, NSMakePoint(4, 5)) && tipOwner->lastData == &payload);
            CHECK([[view mineToolTipAtWindowPoint:NSMakePoint(4, 5)] isEqual:@"fallback"]);
        }
        [view addToolTipRect:NSMakeRect(2, 3, 10, 10) owner:tipOwner userData:NULL];
        [tipOwner release];
        CHECK(toolTipOwnerDeaths == 1 && [[view mineToolTipAtWindowPoint:NSMakePoint(4, 5)] isEqual:@"fallback"]);
        [view removeAllToolTips];
        CHECK(!view.toolTip && ![view mineToolTipAtWindowPoint:NSMakePoint(4, 5)]);
        [root addSublayer:child];
        child.frame = NSMakeRect(2, 3, 14, 6);
        CHECK(child.superlayer == root && root.sublayers.firstObject == child &&
              child.position.x == 9);
        LayerProbe *probe = [[[LayerProbe alloc] init] autorelease];
        child.delegate = probe;
        [root layoutIfNeeded];
        view.needsDisplay = NO;
        child.position = child.position;
        child.transform = child.transform;
        child.opacity = child.opacity;
        child.hidden = child.hidden;
        child.cornerRadius = child.cornerRadius;
        root.sublayers = @[child];
        CHECK(!view.needsDisplay && !root.needsLayout && !actionRequests);
        child.position = CGPointMake(10, 6);
        CHECK(view.needsDisplay && actionRequests == 1);
        [CATransaction begin];
        [CATransaction begin];
        [child setNeedsDisplay];
        [child setNeedsDisplay];
        [CATransaction commit];
        CHECK(child.needsDisplay && !displays);
        [CATransaction commit];
        CHECK(!child.needsDisplay && displays == 1);
        [child removeFromSuperlayer];
        CHECK(!child.superlayer && !root.sublayers.count);
        DrawLayerProbe *drawer = [[[DrawLayerProbe alloc] init] autorelease];
        child.delegate = drawer;
        child.bounds = CGRectMake(3, 5, 4, 3);
        child.contentsScale = 2;
        root.geometryFlipped = YES;
        [root addSublayer:child];
        CHECK(child.contentsAreFlipped);
        [child setNeedsDisplay];
        [child displayIfNeeded];
        CGImageRef image = (CGImageRef)child.contents;
        CHECK(image && CGImageGetWidth(image) == 8 && CGImageGetHeight(image) == 6);
        NSData *rgba = (NSData *)CGDataProviderCopyData(CGImageGetDataProvider(image));
        CHECK(rgba.length >= 4 && ((const uint32_t *)rgba.bytes)[0] == 0xffff0000);
        [rgba release];
        [child removeFromSuperlayer];
        view.wantsLayer = NO;
        CHECK(!view.layer);
    }
    puts("quartz:hosted layer hierarchy nested display transaction");
    return 0;
}
