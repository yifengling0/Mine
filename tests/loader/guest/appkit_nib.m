/* SPDX-License-Identifier: MIT */
#import "cocoa_check.h"
#import <AppKit/AppKit.h>
#import <AppKit/NSNibOutletConnector.h>
#include <string.h>
@interface NibOwner : NSObject
@property(retain) NSButton *go;
@property NSInteger fires, awakeCount;
@end
@implementation NibOwner
- (void)clicked:(id)sender {
    CHECK(sender == self.go);
    self.fires++;
}
- (void)awakeFromNib {
    CHECK(self.go && self.go.target == self);
    self.awakeCount++;
}
@end
@interface ForwardingNibOwner : NSObject
@property(assign) id connectedControl;
@end
@implementation ForwardingNibOwner
- (BOOL)respondsToSelector:(SEL)selector {
    return selector == NSSelectorFromString(@"setDynamicControl:") || [super respondsToSelector:selector];
}
- (NSMethodSignature *)methodSignatureForSelector:(SEL)selector {
    if (selector == NSSelectorFromString(@"setDynamicControl:"))
        return [NSMethodSignature signatureWithObjCTypes:"v24#0:8#16"];
    return [super methodSignatureForSelector:selector];
}
- (void)forwardInvocation:(NSInvocation *)invocation {
    if (invocation.selector != NSSelectorFromString(@"setDynamicControl:")) {
        [super forwardInvocation:invocation];
        return;
    }
    CHECK(invocation.target == self);
    __unsafe_unretained id control = nil;
    [invocation getArgument:&control atIndex:2];
    self.connectedControl = control;
}
@end
@interface NibSceneController : NSViewController
@property NSInteger marker;
@property NSInteger viewLoadCount;
@end
@implementation NibSceneController
- (void)viewDidLoad {
    [super viewDidLoad];
    self.viewLoadCount++;
}
@end
@interface NibSceneApplication : NSApplication
@end
@implementation NibSceneApplication
- (void)run {
    CHECK([self.mainMenu.title isEqual:@"Storyboard menu"]);
    CHECK(NSStoryboard.mainStoryboard);
    puts("appkit-storyboard:startup resolves the main menu through the app bundle");
}
@end
static void checkStoryboard(const char *bundlePath) {
    NSBundle *bundle = [NSBundle bundleWithPath:[NSString stringWithUTF8String:bundlePath]];
    NSStoryboard *storyboard = [NSStoryboard storyboardWithName:@"Scene" bundle:bundle];
    NibSceneController *first = [storyboard instantiateInitialController];
    CHECK(first && first.storyboard == storyboard && !first.viewLoaded);
    CHECK([first.title isEqual:@"Archived scene"] && first.nibBundle == bundle);
    NibSceneController *custom = [storyboard instantiateControllerWithIdentifier:@"named" creator:^id(NSCoder *coder) {
        NibSceneController *controller = [[NibSceneController alloc] initWithCoder:coder];
        controller.marker = 42;
        return controller;
    }];
    CHECK(custom != first && custom.marker == 42 && custom.storyboard == storyboard);
    __block BOOL usedCreator = NO;
    NibSceneController *fallback = [storyboard instantiateInitialControllerWithCreator:^id(NSCoder *coder) {
        usedCreator = [coder containsValueForKey:@"NSTitle"];
        return nil;
    }];
    CHECK(usedCreator && fallback != first && [fallback.title isEqual:first.title]);
    CHECK(first.view && first.view == first.view && first.viewLoadCount == 1);
    CHECK(NSEqualSizes(first.view.frame.size, NSMakeSize(120, 45)));
    CHECK(custom.view && custom.view != first.view && custom.viewLoadCount == 1);
    BOOL invalid = NO;
    @try { [storyboard instantiateControllerWithIdentifier:@"absent"]; }
    @catch (NSException *exception) { invalid = [exception.name isEqual:NSInvalidArgumentException]; }
    CHECK(invalid);
}
static NSDictionary *ref(NSUInteger n) {
    return @{@"CF$UID" : @(n)};
}
static void checkMenuSectionHeader(void) {
    NSMenuItem *header = [NSMenuItem sectionHeaderWithTitle:@"Editing"];
    CHECK(header.sectionHeader && !header.separatorItem && !header.enabled && !header.action);
    header.enabled = YES;
    header.keyEquivalent = @"e";
    NSMenu *menu = [[NSMenu alloc] initWithTitle:@"Tools"];
    [menu addItem:header];
    [menu update];
    CHECK(!header.enabled && header.keyEquivalent.length == 0);
    NSMenuItem *copy = [header copy];
    CHECK(copy.sectionHeader && [copy.title isEqual:header.title] && !copy.enabled);
    NSData *archive = [NSKeyedArchiver archivedDataWithRootObject:header requiringSecureCoding:NO error:NULL];
    NSMenuItem *decoded = [NSKeyedUnarchiver unarchiveObjectWithData:archive];
    CHECK(decoded.sectionHeader && [decoded.title isEqual:header.title] && !decoded.enabled);
}
static NSData *model(void) {
    // Independently constructed keyed nib with a file owner, control and two connectors.
    NSMutableArray *objects = [NSMutableArray arrayWithArray:@[
        @"$null",
        @{
            @"$class" : ref(10),
            @"NSRoot" : ref(2),
            @"NSTopLevelObjects" : ref(4),
            @"NSConnections" : ref(5)
        },
        @{@"$class" : ref(11), @"NSClassName" : @"NibOwner"},
        @{
            @"$class" : ref(12),
            @"NSFrame" : @"{{3, 6}, {80, 24}}",
            @"NSTag" : @41,
            @"NSCell" : ref(9)
        },
        @{@"$class" : ref(13),
          @"NS.objects" : @[ ref(3) ]},
        @{@"$class" : ref(13),
          @"NS.objects" : @[ ref(6), ref(7) ]},
        @{@"$class" : ref(14), @"NSSource" : ref(2), @"NSDestination" : ref(3), @"NSLabel" : @"go"},
        @{
            @"$class" : ref(15),
            @"NSSource" : ref(3),
            @"NSDestination" : ref(2),
            @"NSLabel" : @"clicked:"
        },
        @"Go", @{@"$class" : ref(16), @"NSContents" : ref(8)}
    ]];
    for (NSString *cls in @[
             @"NSIBObjectData", @"NSCustomObject", @"NSButton", @"NSArray", @"NSNibOutletConnector",
             @"NSNibControlConnector", @"NSButtonCell"
         ])
        [objects addObject:@{@"$classname" : cls, @"$classes" : @[ cls, @"NSObject" ]}];
    return [NSPropertyListSerialization dataWithPropertyList:@{
        @"$archiver" : @"NSKeyedArchiver",
        @"$version" : @100000,
        @"$objects" : objects,
        @"$top" : @{@"IB.objectdata" : ref(1)}
    }
                                                      format:NSPropertyListXMLFormat_v1_0
                                                     options:0
                                                       error:NULL];
}
int main(int argc, char **argv) {
    @autoreleasepool {
        if (argc == 2 && strcmp(argv[1], "--storyboard-startup") == 0)
            return NSApplicationMain(argc, (const char **)argv);
        if (argc == 3 && strcmp(argv[1], "--storyboard") == 0) {
            checkStoryboard(argv[2]);
            puts("appkit-storyboard:initial and named scenes, custom creator, lazy view outlets");
            return 0;
        }
        NSData *data = argc == 2
                           ? [NSData dataWithContentsOfFile:[NSString stringWithUTF8String:argv[1]]]
                           : model();
        checkMenuSectionHeader();
        NSNib *nib = [[NSNib alloc] initWithNibData:data bundle:nil];
        NibOwner *owner = [NibOwner new];
        NSArray *top = nil;
        CHECK([nib instantiateWithOwner:owner topLevelObjects:&top]);
        CHECK(top.count == 1 && owner.go == top.firstObject && owner.awakeCount == 1);
        CHECK(owner.go.tag == 41 && [owner.go.title isEqual:@"Go"] &&
              NSEqualRects(owner.go.frame, NSMakeRect(3, 6, 80, 24)));
        if (argc == 2) {
            CHECK(!owner.go.translatesAutoresizingMaskIntoConstraints);
            CHECK(owner.go.state == NSControlStateValueOff);
        }
        [owner.go performClick:nil];
        CHECK(owner.fires == 1);
        ForwardingNibOwner *forwardingOwner = [ForwardingNibOwner new];
        NSNibOutletConnector *connector = [NSNibOutletConnector new];
        connector.source = forwardingOwner;
        connector.destination = owner.go;
        connector.label = @"dynamicControl";
        [connector establishConnection];
        CHECK(forwardingOwner.connectedControl == owner.go);
        NibOwner *other = [NibOwner new];
        NSArray *top2 = nil;
        CHECK([nib instantiateWithOwner:other topLevelObjects:&top2]);
        CHECK(other.go != owner.go && other.go.target == other);
        NSNib *broken = [[NSNib alloc] initWithNibData:[data subdataWithRange:NSMakeRange(0, 8)]
                                                bundle:nil];
        CHECK(![broken instantiateWithOwner:owner topLevelObjects:&top2] && !top2);
        if (argc == 2) {
            puts("appkit-nib:independent v1 tables owner outlet action and views");
            return 0;
        }
    }
    puts("appkit-nib:keyed nib real controls outlets actions awakening independent instances");
    return 0;
}
