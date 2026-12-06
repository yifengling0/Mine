/* SPDX-License-Identifier: MIT */
#import "AppKitPrivate.h"
#import <AppKit/NSColorSpace.h>
#import <AppKit/NSGraphics.h>
#import <CoreGraphics/CoreGraphics.h>
#include <mine/display_abi.h>
#include <stdlib.h>

NSDeviceDescriptionKey const NSDeviceSize = @"NSDeviceSize";
NSDeviceDescriptionKey const NSDeviceIsScreen = @"NSDeviceIsScreen";

@interface NSScreen () {
  @package
    struct mine_display_info _output;
    NSRect _frame;
}
@end
static void collect(const struct mine_display_info *out, void *context) {
    NSScreen *s = [[[NSScreen alloc] init] autorelease];
    s->_output = *out;
    [(NSMutableArray *)context addObject:s];
}
@implementation NSScreen
+ (NSArray *)screens {
    uint32_t count=0;CGGetOnlineDisplayList(0,NULL,&count);
    NSMutableArray *list = [NSMutableArray array];
    mine_visit_displays(collect, list);
    if (!list.count)
        return @[];
    NSScreen *first = list.firstObject;
    for (NSScreen *s in list) {
        struct mine_display_info out = s->_output;
        s->_frame = NSMakeRect(out.x - first->_output.x,
                               first->_output.y + first->_output.height - out.y - out.height,
                               out.width, out.height);
    }
    return [[list copy] autorelease];
}
+ (NSScreen *)mainScreen {
    return NSApp.keyWindow.screen ?: self.screens.firstObject;
}
+ (NSScreen *)deepestScreen {
    return self.mainScreen;
}
- (NSRect)frame {
    return _frame;
}
- (NSRect)visibleFrame {
    return _frame;
}
- (CGFloat)backingScaleFactor {
    return _output.scale > 0 ? _output.scale : 1;
}
- (NSRect)convertRectToBacking:(NSRect)rect {
    CGFloat scale = self.backingScaleFactor;
    return NSMakeRect(rect.origin.x * scale, rect.origin.y * scale,
                      rect.size.width * scale, rect.size.height * scale);
}
- (NSRect)convertRectFromBacking:(NSRect)rect {
    CGFloat scale = self.backingScaleFactor;
    return NSMakeRect(rect.origin.x / scale, rect.origin.y / scale,
                      rect.size.width / scale, rect.size.height / scale);
}
- (NSInteger)maximumFramesPerSecond {
    // Wayland advertises the selected output mode in millihertz. Preserve an
    // unknown rate as zero; fractional nominal rates such as 59.94 Hz round
    // to the integer frame rate expected by the AppKit API.
    return _output.refresh_millihz > 0 ? ((int64_t)_output.refresh_millihz + 500) / 1000 : 0;
}
- (NSWindowDepth)depth {
    return NSWindowDepthTwentyfourBitRGB;
}
- (const NSWindowDepth *)supportedWindowDepths {
    static const NSWindowDepth depths[] = { NSWindowDepthTwentyfourBitRGB, 0 };
    return depths;
}
- (NSColorSpace *)colorSpace {
    return NSColorSpace.sRGBColorSpace;
}
// Wayland window presentation composites into SDR EGL or shared-memory buffers.
// Extended-range textures can be rendered offscreen before that SDR conversion.
- (CGFloat)maximumExtendedDynamicRangeColorComponentValue {
    return 1.0;
}
- (CGFloat)maximumPotentialExtendedDynamicRangeColorComponentValue {
    return 1.0;
}
- (CGFloat)maximumReferenceExtendedDynamicRangeColorComponentValue {
    return 0.0;
}
- (NSString *)localizedName {
    return [NSString stringWithUTF8String:_output.name] ?: @"";
}
- (NSDictionary *)deviceDescription {
    return @{
        @"NSScreenNumber" : @(_output.id),
        NSDeviceIsScreen : @YES,
        NSDeviceSize : [NSValue valueWithSize:_frame.size]
    };
}
- (BOOL)isEqual:(id)other {
    return [other isKindOfClass:NSScreen.class] && ((NSScreen *)other)->_output.id == _output.id;
}
- (NSUInteger)hash {
    return _output.id;
}
@end
@implementation NSWindow (MineScreens)
- (instancetype)initWithContentRect:(NSRect)rect
                          styleMask:(NSWindowStyleMask)style
                            backing:(NSBackingStoreType)backing
                              defer:(BOOL)defer
                             screen:(NSScreen *)screen {
    if (screen) {
        rect.origin.x += screen.frame.origin.x;
        rect.origin.y += screen.frame.origin.y;
    }
    return [self initWithContentRect:rect styleMask:style backing:backing defer:defer];
}
- (NSScreen *)screen {
    NSArray *screens = NSScreen.screens;
    uint32_t output =
        self.visible && NSThread.isMainThread ? mine_window_output(self.windowNumber) : 0;
    NSScreen *best = nil;
    CGFloat area = 0;
    for (NSScreen *s in screens) {
        if (s->_output.id == output)
            return s;
        NSRect overlap = NSIntersectionRect(self.frame, s.frame);
        CGFloat a = overlap.size.width * overlap.size.height;
        if (a > area) {
            best = s;
            area = a;
        }
    }
    return best ?: screens.firstObject;
}
@end

/* Legacy QuickDraw-era depth query; window servers report 32-bit RGBA. */
NSUInteger NSBitsPerPixelFromDepth(unsigned int depth) { return depth ? 32 : 0; }

NSString *const NSScreenColorSpaceDidChangeNotification=@"NSScreenColorSpaceDidChangeNotification";
