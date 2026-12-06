/* SPDX-License-Identifier: MIT */
#include "cocoa_check.h"
#import <FinderSync/FinderSync.h>
#import <Foundation/NSExtensionItem.h>

@interface FinderRequest : NSExtensionContext
@property(copy) NSArray *results;
@property BOOL cancelled;
@end
@implementation FinderRequest
- (void)completeRequestReturningItems:(NSArray *)items { self.results = items; }
- (void)cancelRequestWithError:(NSError *)error { self.cancelled = error != nil; }
- (void)dealloc { [_results release]; [super dealloc]; }
@end

@interface FinderProvider : FIFinderSync
@property BOOL received;
@end
@implementation FinderProvider
- (NSMenu *)menuForMenuKind:(FIMenuKind)kind {
    CHECK(kind == FIMenuKindContextualMenuForItems);
    CHECK(FIFinderSyncController.isExtensionEnabled);
    CHECK(FIFinderSyncController.defaultController.selectedItemURLs.count == 1);
    NSMenu *menu = [[[NSMenu alloc] initWithTitle:@"Archive"] autorelease];
    NSMenuItem *item = [menu addItemWithTitle:@"Extract" action:@selector(extract:) keyEquivalent:@""];
    item.target = self;
    return menu;
}
- (void)extract:(NSMenuItem *)item {
    CHECK([item.title isEqual:@"Extract"]);
    CHECK([FIFinderSyncController.defaultController.targetedURL.lastPathComponent isEqual:@"mine-finder"]);
    self.received = YES;
}
@end

static FinderRequest *request(FinderProvider *provider, NSURL *target, NSURL *selected, NSString *operation) {
    NSExtensionItem *input = [[[NSExtensionItem alloc] init] autorelease];
    input.userInfo = @{@"target":target, @"selection":@[selected], @"operation":operation,
                       @"kind":@(FIMenuKindContextualMenuForItems), @"indices":@[@0]};
    FinderRequest *context = [[[FinderRequest alloc] initWithInputItems:@[input]] autorelease];
    [provider beginRequestWithExtensionContext:context];
    return context;
}

int main(void) {
    @autoreleasepool {
        NSURL *folder = [NSURL fileURLWithPath:@"/tmp/mine-finder" isDirectory:YES];
        NSURL *selected = [folder URLByAppendingPathComponent:@"test.zip"];
        FIFinderSyncController *controller = FIFinderSyncController.defaultController;
        controller.directoryURLs = [NSSet setWithObject:folder];
        FinderProvider *provider = [[[FinderProvider alloc] init] autorelease];
        FinderRequest *menu = request(provider, folder, selected, @"menu");
        NSDictionary *reply = [menu.results.firstObject userInfo];
        CHECK(!menu.cancelled && [[reply[@"items"] firstObject][@"title"] isEqual:@"Extract"]);
        FinderRequest *outside = request(provider, folder, [NSURL fileURLWithPath:@"/other.zip"], @"invoke");
        CHECK(outside.cancelled && !provider.received);
        FinderRequest *action = request(provider, folder, selected, @"invoke");
        CHECK(!action.cancelled && provider.received);
        CHECK(!controller.selectedItemURLs && !controller.targetedURL && !FIFinderSyncController.isExtensionEnabled);
        puts("finder sync: scoped menu, action delivery, and selection cleanup");
    }
    return 0;
}
