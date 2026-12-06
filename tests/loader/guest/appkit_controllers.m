/* SPDX-License-Identifier: MIT */
#import "cocoa_check.h"
#import <AppKit/AppKit.h>
@interface ViewLife : NSViewController
@property int loads, callbacks, layouts;
@end
@implementation ViewLife
- (void)loadView {
    self.loads++;
    self.view = [[NSView alloc] initWithFrame:NSMakeRect(1, 2, 40, 30)];
}
- (void)viewDidLoad {
    self.callbacks++;
}
- (void)viewWillLayout {
    self.layouts++;
}
- (void)viewDidLayout {
    self.layouts++;
}
@end
@interface WindowLife : NSWindowController
@property int will, did;
@end
@implementation WindowLife
- (void)windowWillLoad {
    self.will++;
}
- (void)windowDidLoad {
    self.did++;
}
@end
@interface OwnerWindowLife : WindowLife
@property(copy) NSString *sourcePath;
@end
@implementation OwnerWindowLife
- (NSString *)windowNibName { return @"Controller"; }
- (NSString *)windowNibPath { return self.sourcePath; }
@end
static NSDictionary *ref(NSUInteger n) {
    return @{@"CF$UID" : @(n)};
}
int main(void) {
    @autoreleasepool {
        char tmp[] = "/tmp/mine-controllers-XXXXXX";
        CHECK(mkdtemp(tmp));
        NSString *root = [NSString stringWithUTF8String:tmp];
        NSString *nib = [root stringByAppendingPathComponent:@"Controller.nib"];
        NSArray *records = @[
            @"$null", @{@"$class" : ref(4), @"NSTopLevelObjects" : ref(2)},
            @{@"$class" : ref(5),
              @"NS.objects" : @[ ref(3) ]},
            @{
                @"$class" : ref(6),
                @"NSWindowTitle" : @"Example",
                @"NSWindowRect" : @"{{4,5},{80,60}}"
            },
            @{@"$classname" : @"NSIBObjectData"}, @{@"$classname" : @"NSArray"},
            @{@"$classname" : @"NSWindowTemplate"}
        ];
        NSDictionary *archive = @{
            @"$objects" : records,
            @"$archiver" : @"NSKeyedArchiver",
            @"$top" : @{@"IB.objectdata" : ref(1)}
        };
        CHECK([archive writeToFile:nib atomically:YES]);
        WindowLife *w = [[WindowLife alloc] initWithWindowNibPath:nib owner:nil];
        CHECK(!w.isWindowLoaded);
        NSWindow *window = w.window;
        CHECK(w.isWindowLoaded && window.windowController == w &&
              [window.title isEqual:@"Example"] && w.will == 1 && w.did == 1);
        ViewLife *vc = [ViewLife new];
        CHECK(!vc.isViewLoaded);
        window.contentViewController = vc;
        CHECK(vc.loads == 1 && vc.callbacks == 1 && window.contentView == vc.view);
        CHECK(NSEqualSizes(vc.view.frame.size, NSMakeSize(40, 30)));
        CHECK(NSEqualSizes([window contentRectForFrameRect:window.frame].size, NSMakeSize(40, 30)));
        vc.view.needsLayout = YES;
        [vc.view layoutSubtreeIfNeeded];
        CHECK(vc.layouts == 2 && vc.view.nextResponder == vc && vc.nextResponder == window);
        window.contentView = [[NSView alloc] initWithFrame:NSZeroRect];
        CHECK(window.contentViewController == nil && vc.nextResponder == nil);
        NSWindowController *second = [[NSWindowController alloc] initWithWindow:window];
        CHECK(!w.isWindowLoaded && window.windowController == second && second.window == window);
        CHECK(second.owner==second && second.shouldCascadeWindows);
        [second close];

        // A subclass supplying its nib name still uses itself as File's Owner
        // when initialized through the designated window initializer.
        NSMutableArray *ownedRecords=[records mutableCopy];
        ownedRecords[1]=@{@"$class":ref(4),@"NSRoot":ref(7),@"NSTopLevelObjects":ref(2),@"NSConnections":ref(8)};
        [ownedRecords addObject:@{@"$class":ref(9),@"NSClassName":@"UnavailableFileOwnerPlaceholder"}];
        [ownedRecords addObject:@{@"$class":ref(5),@"NS.objects":@[ref(10)]}];
        [ownedRecords addObject:@{@"$classname":@"NSCustomObject"}];
        [ownedRecords addObject:@{@"$class":ref(11),@"NSSource":ref(7),@"NSDestination":ref(3),@"NSLabel":@"window"}];
        [ownedRecords addObject:@{@"$classname":@"NSNibOutletConnector"}];
        NSMutableDictionary *ownedArchive=[archive mutableCopy];ownedArchive[@"$objects"]=ownedRecords;
        CHECK([ownedArchive writeToFile:nib atomically:YES]);
        OwnerWindowLife *owned=[[OwnerWindowLife alloc] initWithWindow:nil];owned.sourcePath=nib;
        CHECK(owned.owner==owned && !owned.isWindowLoaded && owned.will==0 && owned.did==0);
        NSWindow *ownedWindow=owned.window;
        CHECK(ownedWindow && ownedWindow.windowController==owned && owned.will==1 && owned.did==1);
        CHECK([ownedWindow.title isEqual:@"Example"] && [owned.windowFrameAutosaveName isEqual:@""]);
        [owned close];

        // The inherited responder coding preserves menus and conditional chain
        // identity without creating a window or retaining an unrelated graph.
        NSWindowController *coded=[[NSWindowController alloc] initWithWindow:nil];
        NSResponder *next=[NSResponder new];coded.nextResponder=next;
        coded.menu=[[NSMenu alloc] initWithTitle:@"Controller Actions"];
        NSData *data=[NSKeyedArchiver archivedDataWithRootObject:@[coded,next] requiringSecureCoding:NO error:NULL];
        NSArray *decoded=[NSKeyedUnarchiver unarchiveObjectWithData:data];
        NSWindowController *restored=decoded[0];
        CHECK([restored conformsToProtocol:@protocol(NSCoding)] && restored.owner==restored);
        CHECK(restored.nextResponder==decoded[1] && [restored.menu.title isEqual:@"Controller Actions"]);
        CHECK(restored.shouldCascadeWindows && !restored.isWindowLoaded && !restored.window);
        CHECK([restored.windowFrameAutosaveName isEqual:@""] && !restored.document);
        data=[NSKeyedArchiver archivedDataWithRootObject:coded requiringSecureCoding:NO error:NULL];
        restored=[NSKeyedUnarchiver unarchiveObjectWithData:data];
        CHECK(restored && !restored.nextResponder && [restored.menu.title isEqual:@"Controller Actions"]);
        BOOL rejected=NO;
        NSKeyedArchiver *invalidWindowArchive=[[NSKeyedArchiver alloc] initRequiringSecureCoding:NO];
        @try { [invalidWindowArchive encodeObject:window forKey:@"root"]; }
        @catch(NSException *exception) { rejected=[exception.name isEqual:NSInvalidArchiveOperationException]; }
        CHECK(rejected);
        CHECK([NSFileManager.defaultManager removeItemAtPath:root error:NULL]);
    }
    puts("appkit-controllers:lazy nib window ownership view loading responder layout");
    return 0;
}
