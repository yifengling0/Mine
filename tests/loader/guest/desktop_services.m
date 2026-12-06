/* SPDX-License-Identifier: MIT */
#import "cocoa_check.h"
#import <AppKit/AppKit.h>
#import <CoreGraphics/CoreGraphics.h>
#include <string.h>
#include <unistd.h>
// Like the VLC plug-in, a client can install its own methods on the AppKit class.
@interface NSSound (Probe)
+ (BOOL)mineCategoryLoaded;
@end
@implementation NSSound (Probe)
+ (BOOL)mineCategoryLoaded {
    return self == NSSound.class;
}
@end
static NSUInteger providersReleased;
@interface ServiceProvider : NSObject
@end
@implementation ServiceProvider
- (void)dealloc {
    providersReleased++;
    [super dealloc];
}
- (void)copyText:(NSPasteboard *)board userData:(NSString *)prefix error:(NSString **)error {
    NSString *input = [board stringForType:NSPasteboardTypeString];
    if (!input) {
        *error = @"Missing text";
        return;
    }
    [board clearContents];
    [board setString:[prefix stringByAppendingString:input] forType:NSPasteboardTypeString];
}
@end

static void checkProviders(BOOL hasServiceDeclaration) {
    NSApplication *app = [NSApplication sharedApplication];
    ServiceProvider *provider = [ServiceProvider new];
    app.servicesProvider = provider;
    NSRegisterServicesProvider(provider, @"MineProbe");
    [provider release];
    @autoreleasepool {
        CHECK(app.servicesProvider == provider && providersReleased == 0);
    }
    NSPasteboard *board = [NSPasteboard pasteboardWithUniqueName];
    if (hasServiceDeclaration) {
        CHECK(!NSPerformService(@"Probe/Copy Text", board));
        [board setString:@"input" forType:NSPasteboardTypeString];
        CHECK(NSPerformService(@"Probe/Copy Text", board));
        CHECK([[board stringForType:NSPasteboardTypeString] isEqual:@"probe input"]);
    }
    app.servicesProvider = nil;
    CHECK(providersReleased == 0);
    if (hasServiceDeclaration) CHECK(NSPerformService(@"Probe/Copy Text", board));
    NSUnregisterServicesProvider(@"MineProbe");
    CHECK(providersReleased == 1 && !NSPerformService(@"Probe/Copy Text", board));
    CHECK(!NSPerformService(@"Unknown Service", nil));
    [board releaseGlobally];
}

int main(int argc, char **argv) {
    @autoreleasepool {
        BOOL hasServiceDeclaration = argc > 1 && !strcmp(argv[1], "--services");
        checkProviders(hasServiceDeclaration);
        CHECK([NSSound mineCategoryLoaded]);
        NSRunningApplication *app = NSRunningApplication.currentApplication;
        CHECK(app == NSRunningApplication.currentApplication && app.processIdentifier == getpid() &&
              !app.terminated);
        CHECK(
            [app isEqual:[NSRunningApplication runningApplicationWithProcessIdentifier:getpid()]]);
        if (argc > 1 && !hasServiceDeclaration) {
            NSArray *screens = NSScreen.screens;
            NSScreen *s = NSScreen.mainScreen;
            CHECK(s && [screens containsObject:s] && !NSIsEmptyRect(s.frame));
            CHECK(s.backingScaleFactor > 0 &&
                  [s.deviceDescription[@"NSScreenNumber"] unsignedIntValue] > 0);
            for (NSScreen *screen in screens) {
                CGDirectDisplayID display=[screen.deviceDescription[@"NSScreenNumber"] unsignedIntValue];
                CGDisplayModeRef mode=CGDisplayCopyDisplayMode(display);
                CHECK(mode);
                double refresh=CGDisplayModeGetRefreshRate(mode);
                NSInteger nominal=refresh>0 ? (NSInteger)(refresh+.5) : 0;
                CHECK(screen.maximumFramesPerSecond==nominal);
                CGDisplayModeRelease(mode);
            }
            printf("screens=%lu logical=%.0fx%.0f scale=%.1f\n", (unsigned long)screens.count,
                   s.frame.size.width, s.frame.size.height, s.backingScaleFactor);
        }
    }
    puts("desktop:process identity and sound category");
    return 0;
}
