/* SPDX-License-Identifier: MIT */
#include "cocoa_check.h"
#import <AppKit/AppKit.h>
#include <ApplicationServices/ApplicationServices.h>
#include <unistd.h>

@interface EditableAXView : NSView
@end
@implementation EditableAXView
- (NSArray *)accessibilityAttributeNames {
    return [[super accessibilityAttributeNames] arrayByAddingObject:@"AXValue"];
}
- (id)accessibilityAttributeValue:(NSString *)attribute {
    return [attribute isEqual:@"AXValue"] ? self.accessibilityValue : [super accessibilityAttributeValue:attribute];
}
- (BOOL)accessibilityIsAttributeSettable:(NSString *)attribute { return [attribute isEqual:@"AXValue"]; }
- (void)accessibilitySetValue:(id)value forAttribute:(NSString *)attribute { self.accessibilityValue = value; }
@end

@interface AXProbeWindow : NSWindow
@end
@implementation AXProbeWindow
- (BOOL)isVisible { return self.contentView != nil; }
@end

int main(void) {
    @autoreleasepool { @try {
        [NSApplication sharedApplication];
        NSWindow *window = [[AXProbeWindow alloc] initWithContentRect:NSMakeRect(60, 70, 260, 200)
            styleMask:NSWindowStyleMaskBorderless backing:NSBackingStoreBuffered defer:YES];
        window.releasedWhenClosed = NO;
        EditableAXView *view = [[EditableAXView alloc] initWithFrame:NSMakeRect(20, 30, 80, 50)];
        view.accessibilityValue = @"Initial";
        [window.contentView addSubview:view];

        AXUIElementRef app = AXUIElementCreateApplication(getpid());
        pid_t pid = 0;
        CHECK(app && CFGetTypeID(app) == AXUIElementGetTypeID());
        CHECK(AXUIElementGetPid(app, &pid) == kAXErrorSuccess && pid == getpid());
        CFIndex count = 0;
        CHECK(AXUIElementGetAttributeValueCount(app, CFSTR("AXWindows"), &count) == kAXErrorSuccess && count == 1);
        CFArrayRef windows = NULL;
        CHECK(AXUIElementCopyAttributeValues(app, CFSTR("AXWindows"), 0, 1, &windows) == kAXErrorSuccess);
        AXUIElementRef windowElement = (AXUIElementRef)CFArrayGetValueAtIndex(windows, 0);
        CFTypeRef value = NULL;
        CHECK(AXUIElementCopyAttributeValue(windowElement, CFSTR("AXRole"), &value) == kAXErrorSuccess);
        CHECK(CFEqual(value, CFSTR("AXWindow")));
        CFRelease(value);
        CFRelease(windows);

        NSScreen *screen = NSScreen.screens.firstObject;
        NSPoint point = [window convertPointToScreen:NSMakePoint(25, 36)];
        AXUIElementRef target = NULL;
        CHECK(AXUIElementCopyElementAtPosition(app, point.x, NSMaxY(screen.frame) - point.y, &target) == kAXErrorSuccess);
        CHECK(AXUIElementCopyAttributeValue(target, CFSTR("AXSize"), &value) == kAXErrorSuccess);
        CGSize size = CGSizeZero;
        CHECK(CFGetTypeID(value) == AXValueGetTypeID());
        CHECK(!AXValueGetValue((AXValueRef)value, kAXValueCGPointType, &size));
        CHECK(AXValueGetValue((AXValueRef)value, kAXValueCGSizeType, &size) && size.width == 80 && size.height == 50);
        CFRelease(value);

        Boolean settable = false;
        CHECK(AXUIElementIsAttributeSettable(target, CFSTR("AXValue"), &settable) == kAXErrorSuccess && settable);
        CHECK(AXUIElementSetAttributeValue(target, CFSTR("AXValue"), CFSTR("Changed")) == kAXErrorSuccess);
        CHECK([view.accessibilityValue isEqual:@"Changed"]);
        CHECK(AXUIElementCopyAttributeValue(target, CFSTR("AXUnsupported"), &value) == kAXErrorAttributeUnsupported && !value);
        AXUIElementRef foreign = AXUIElementCreateApplication(getppid());
        CHECK(AXUIElementCopyAttributeValue(foreign, CFSTR("AXRole"), &value) == kAXErrorCannotComplete && !value);
        CFRelease(foreign);
        CFRelease(target);
        CFRelease(app);
        [window close];
        [view release];
        [window release];
        puts("accessibility client: AppKit tree, coordinates, attribute reads and writes");
    } @catch (NSException *exception) {
        fprintf(stderr, "%s: %s\n", exception.name.UTF8String, exception.reason.UTF8String);
        return 1;
    } }
    return 0;
}
