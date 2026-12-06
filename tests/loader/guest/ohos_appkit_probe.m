/* SPDX-License-Identifier: MIT */
#import <AppKit/AppKit.h>
#import <CoreGraphics/CoreGraphics.h>
#include <stdio.h>

@interface ProbeView : NSView
@property BOOL clicked;
@property BOOL typed;
@property BOOL secondFrame;
@end

@implementation ProbeView
- (void)drawRect:(NSRect)rect {
    CGContextRef context = NSGraphicsContext.currentContext.CGContext;
    BOOL green = self.typed || self.secondFrame;
    CGContextSetRGBFillColor(context, 0, green ? 1 : 0, green ? 0 : 1, 1);
    CGContextFillRect(context, rect);
    CGContextSetRGBFillColor(context, 1, 0, 0, 1);
    CGContextFillRect(context, CGRectMake(12, 24, 40, 20));
}
- (BOOL)acceptsFirstResponder { return YES; }
- (void)keyDown:(NSEvent *)event {
    if ([event.characters isEqual:@"a"]) {
        self.typed = YES;
        self.needsDisplay = YES;
    }
}
- (void)mouseDown:(NSEvent *)event {
    self.clicked = event.window == self.window;
    [NSApp stop:nil];
}
@end

int main(void) {
    @autoreleasepool {
        [NSApplication sharedApplication];
        NSRect bounds = NSMakeRect(0, 0, 320, 240);
        NSWindow *window = [[NSWindow alloc] initWithContentRect:bounds
            styleMask:NSWindowStyleMaskResizable backing:NSBackingStoreBuffered defer:YES];
        window.releasedWhenClosed = NO;
        window.title = @"Mine AppKit";
        ProbeView *view = [[ProbeView alloc] initWithFrame:bounds];
        window.contentView = view;
        [window makeKeyAndOrderFront:nil];
        [window makeFirstResponder:view];
        fprintf(stderr, "AppKit visible=%d window=%ld\n", window.visible, (long)window.windowNumber);
        [NSTimer scheduledTimerWithTimeInterval:1 repeats:NO block:^(NSTimer *timer) {
            view.secondFrame = YES;
            view.needsDisplay = YES;
        }];
        [NSTimer scheduledTimerWithTimeInterval:30 repeats:NO block:^(NSTimer *timer) {
            [NSApp stop:nil];
        }];
        [NSApp run];
        [window close];
        fprintf(stderr, "AppKit keyboard=%d click=%d\n", view.typed, view.clicked);
        return view.clicked ? 0 : 2;
    }
}
