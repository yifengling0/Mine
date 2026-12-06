/* SPDX-License-Identifier: MIT */
#import "cocoa_check.h"
#import <AppKit/AppKit.h>
#include <math.h>
@interface ToolbarBackdrop : NSView
@property NSUInteger presses;
@end
@implementation ToolbarBackdrop
- (void)mouseDown:(NSEvent *)event { ++_presses; }
@end
@interface SharingItems : NSObject <NSSharingServicePickerToolbarItemDelegate, NSSharingServicePickerTouchBarItemDelegate>
@property int requests;
@end
@implementation SharingItems
- (NSArray *)itemsForSharingServicePickerToolbarItem:(NSSharingServicePickerToolbarItem *)item {
    CHECK(item.enabled); ++_requests; return @[];
}
- (NSArray *)itemsForSharingServicePickerTouchBarItem:(NSSharingServicePickerTouchBarItem *)item {
    CHECK(item.enabled); ++_requests; return @[];
}
@end
@interface ToolbarDelegate : NSObject <NSToolbarDelegate, NSToolbarItemValidation>
@property int calls, creations;
@property BOOL valid;
@property(retain) NSView *custom;
@property(retain) NSTrackingSeparatorToolbarItem *trackingItem;
@property(retain) NSToolbarItemGroup *groupItem;
@end
@interface NSToolbar (ToolbarProbe)
- (NSView *)mineView;
@end
@implementation ToolbarDelegate
- (NSArray *)toolbarDefaultItemIdentifiers:(NSToolbar *)toolbar {
    return @[@"One",NSToolbarFlexibleSpaceItemIdentifier,@"Custom",@"Two"];
}
- (NSArray *)toolbarSelectableItemIdentifiers:(NSToolbar *)toolbar { return @[@"One",@"Two"]; }
- (NSToolbarItem *)toolbar:(NSToolbar *)toolbar itemForItemIdentifier:(NSString *)identifier
  willBeInsertedIntoToolbar:(BOOL)inserted {
    CHECK(inserted); ++_creations;
    if ([identifier isEqual:_trackingItem.itemIdentifier]) return _trackingItem;
    if ([identifier isEqual:_groupItem.itemIdentifier]) return _groupItem;
    NSToolbarItem *item=[[[NSToolbarItem alloc] initWithItemIdentifier:identifier] autorelease];
    item.label=identifier; item.target=self; item.action=@selector(invoke:); item.tag=7;
    if ([identifier isEqual:@"Custom"]) {
        item.view=self.custom; item.minSize=NSMakeSize(60,20); item.maxSize=NSMakeSize(100,32);
    }
    return item;
}
- (BOOL)validateToolbarItem:(NSToolbarItem *)item { return _valid; }
- (void)invoke:(NSToolbarItem *)item { CHECK(item.tag==7); ++_calls; }
- (void)dealloc { [_groupItem release]; [_trackingItem release]; [_custom release]; [super dealloc]; }
@end
static void click(NSWindow *window,NSPoint point) {
    for (NSUInteger i=0;i<2;++i)
        [window sendEvent:[NSEvent mouseEventWithType:i ? NSEventTypeLeftMouseUp : NSEventTypeLeftMouseDown
            location:point modifierFlags:0 timestamp:i+1 windowNumber:window.windowNumber
            context:nil eventNumber:i+1 clickCount:1 pressure:i ? 0 : 1]];
}
static void windowToolbarStyles(void) {
    NSWindow *window = [[[NSWindow alloc] initWithContentRect:NSMakeRect(0, 0, 500, 180)
        styleMask:NSWindowStyleMaskTitled | NSWindowStyleMaskResizable
        backing:NSBackingStoreBuffered defer:YES] autorelease];
    window.releasedWhenClosed = NO;
    window.contentMinSize = NSMakeSize(120, 90);
    window.contentMaxSize = NSMakeSize(700, 500);
    CHECK(NSEqualSizes(window.minFullScreenContentSize, window.contentMinSize));
    CHECK(NSEqualSizes(window.maxFullScreenContentSize, window.contentMaxSize));
    window.minFullScreenContentSize = NSMakeSize(160, 110);
    window.maxFullScreenContentSize = NSMakeSize(640, 480);
    CHECK(NSEqualSizes(window.minFullScreenContentSize, NSMakeSize(160, 110)));
    CHECK(NSEqualSizes(window.maxFullScreenContentSize, NSMakeSize(640, 480)));
    CHECK(NSEqualSizes(window.contentMinSize, NSMakeSize(120, 90)));
    CHECK(NSEqualSizes(window.contentMaxSize, NSMakeSize(700, 500)));
    ToolbarDelegate *delegate = [[[ToolbarDelegate alloc] init] autorelease];
    delegate.custom = [[[NSView alloc] initWithFrame:NSMakeRect(0, 0, 80, 24)] autorelease];
    NSToolbar *toolbar = [[[NSToolbar alloc] initWithIdentifier:@"Window toolbar styles"] autorelease];
    toolbar.delegate = delegate;
    toolbar.sizeMode = NSToolbarSizeModeRegular;
    window.title = @"Document";
    window.toolbarStyle = NSWindowToolbarStyleExpanded;
    window.toolbar = toolbar;
    NSRect expanded = window.frame;
    NSRect content = window.contentLayoutRect;
    window.toolbarStyle = NSWindowToolbarStyleUnified;
    NSRect unified = window.frame;
    CHECK(NSHeight(unified) < NSHeight(expanded) && NSMaxY(unified) == NSMaxY(expanded));
    CHECK(NSEqualRects(content, window.contentLayoutRect));
    window.toolbarStyle = NSWindowToolbarStyleUnifiedCompact;
    CHECK(NSHeight(window.frame) < NSHeight(unified) && NSMaxY(window.frame) == NSMaxY(unified));
    CHECK(NSEqualRects(content, window.contentLayoutRect));
    window.toolbarStyle = NSWindowToolbarStyleExpanded;
    CHECK(NSEqualRects(expanded, window.frame));
    [window close];
}
int main(void) {
    @autoreleasepool {
        windowToolbarStyles();
        ToolbarDelegate *delegate=[ToolbarDelegate new]; delegate.valid=YES;
        delegate.custom=[[[ToolbarBackdrop alloc] initWithFrame:NSMakeRect(0,0,80,24)] autorelease];
        NSToolbar *toolbar=[[NSToolbar alloc] initWithIdentifier:@"Test preferences"];
        CHECK(toolbar.showsBaselineSeparator);
        toolbar.showsBaselineSeparator = NO;
        CHECK(!toolbar.showsBaselineSeparator);
        toolbar.delegate=delegate;
        NSWindow *window=[[NSWindow alloc] initWithContentRect:NSMakeRect(0,0,400,180)
            styleMask:NSWindowStyleMaskTitled backing:NSBackingStoreBuffered defer:YES];
        window.releasedWhenClosed=NO; window.toolbar=toolbar;
        CHECK(delegate.creations==3 && toolbar.items.count==4 && toolbar.visibleItems.count==4);
        CHECK(toolbar.items[0].toolbar==toolbar && delegate.custom.window==window);
        NSButton *closeButton = [window standardWindowButton:NSWindowCloseButton];
        NSView *marker = [[[NSView alloc] initWithFrame:NSZeroRect] autorelease];
        marker.translatesAutoresizingMaskIntoConstraints = NO;
        [delegate.custom addSubview:marker];
        NSLayoutConstraint *align = [marker.centerYAnchor constraintEqualToAnchor:closeButton.centerYAnchor];
        [NSLayoutConstraint activateConstraints:@[align,
            [marker.widthAnchor constraintEqualToConstant:3],
            [marker.heightAnchor constraintEqualToConstant:3]]];
        [window layoutIfNeeded];
        NSRect markerAlignment = [marker alignmentRectForFrame:marker.frame];
        NSRect buttonAlignment = [closeButton alignmentRectForFrame:closeButton.frame];
        NSRect markerInWindow = [marker.superview convertRect:markerAlignment toView:nil];
        NSRect buttonInWindow = [closeButton.superview convertRect:buttonAlignment toView:nil];
        if (fabs(NSMidY(markerInWindow) - NSMidY(buttonInWindow)) >= .01)
            fprintf(stderr, "toolbar alignment y: marker=%.2f button=%.2f\n", NSMidY(markerInWindow), NSMidY(buttonInWindow));
        CHECK(align.active && fabs(NSMidY(markerInWindow) - NSMidY(buttonInWindow)) < .01);
        align.active = NO;
        NSView *content = window.contentView;
        [content addSubview:marker];
        align = [marker.centerYAnchor constraintEqualToAnchor:closeButton.centerYAnchor];
        align.active = YES;
        [window layoutIfNeeded];
        markerAlignment = [marker alignmentRectForFrame:marker.frame];
        markerInWindow = [content convertRect:markerAlignment toView:nil];
        CHECK(align.active && fabs(NSMidY(markerInWindow) - NSMidY(buttonInWindow)) < .01);
        [marker removeFromSuperview];
        CHECK(!align.active);
        CHECK(NSEqualSizes(window.contentLayoutRect.size,NSMakeSize(400,180)));
        CGFloat height=NSHeight(window.frame)-NSHeight(window.contentLayoutRect)-28;
        CHECK(height>32 && delegate.custom.frame.size.width==100);
        [window display];
        click(window,NSMakePoint(24,180+height/2));
        CHECK(delegate.calls==1 && [toolbar.selectedItemIdentifier isEqual:@"One"]);
        delegate.valid=NO; [toolbar validateVisibleItems]; CHECK(!toolbar.items[0].enabled);
        click(window,NSMakePoint(24,180+height/2)); CHECK(delegate.calls==1);
        delegate.valid=YES; toolbar.selectedItemIdentifier=@"Two";
        CHECK([toolbar.selectedItemIdentifier isEqual:@"Two"]);
        toolbar.displayMode=NSToolbarDisplayModeLabelOnly;
        CHECK(NSEqualSizes(window.contentLayoutRect.size,NSMakeSize(400,180)) && NSHeight(window.frame)<180+height+28);
        [window toggleToolbarShown:nil]; CHECK(!toolbar.visible && !toolbar.visibleItems.count);
        CHECK(NSEqualSizes(window.frame.size,NSMakeSize(400,208)));
        [window toggleToolbarShown:nil]; CHECK(toolbar.visible);
        toolbar.displayMode = NSToolbarDisplayModeIconOnly;
        [toolbar insertItemWithItemIdentifier:NSToolbarSpaceItemIdentifier atIndex:1];
        [toolbar insertItemWithItemIdentifier:NSToolbarFlexibleSpaceItemIdentifier atIndex:4];
        NSView *centeredView = delegate.custom.superview;
        CGFloat originalCenter = NSMidX(centeredView.frame);
        NSMutableString *identifier = [NSMutableString stringWithString:@"Custom"];
        toolbar.centeredItemIdentifier = identifier;
        [identifier appendString:@" changed"];
        CHECK([toolbar.centeredItemIdentifier isEqualToString:@"Custom"]);
        CHECK(fabs(NSMidX(centeredView.frame) - NSMidX(centeredView.superview.bounds)) < .01);
        [window setContentSize:NSMakeSize(220,180)];
        NSView *leadingSpace = centeredView.superview.subviews[2];
        CHECK(toolbar.visibleItems.count == 6 && fabs(NSWidth(leadingSpace.frame) - 8) < .01);
        CHECK(NSWidth(delegate.custom.frame) >= 60 && NSWidth(delegate.custom.frame) < 100);
        CHECK(NSMidX(centeredView.frame) > NSMidX(centeredView.superview.bounds));
        [window setContentSize:NSMakeSize(400,180)];
        CHECK(NSWidth(delegate.custom.frame) == 100);
        toolbar.centeredItemIdentifier = nil;
        CHECK(!toolbar.centeredItemIdentifier && fabs(NSMidX(centeredView.frame) - originalCenter) < .01);
        [toolbar removeItemAtIndex:4];
        [toolbar removeItemAtIndex:1];
        toolbar.displayMode = NSToolbarDisplayModeLabelOnly;
        [window setContentSize:NSMakeSize(500,200)];
        CHECK(NSEqualSizes(window.contentView.frame.size,NSMakeSize(500,200)));
        NSToolbarItem *removed=[toolbar.items[0] retain]; [toolbar removeItemAtIndex:0];
        CHECK(!removed.toolbar && toolbar.items.count==3); [removed release];
        [toolbar insertItemWithItemIdentifier:@"One" atIndex:0]; CHECK(toolbar.items.count==4);
        NSWindow *other=[[NSWindow alloc] init]; other.releasedWhenClosed=NO;
        other.toolbar=toolbar; CHECK(!window.toolbar && delegate.custom.window==other);
        CHECK(NSEqualSizes(window.frame.size,NSMakeSize(500,228)));
        other.toolbar=nil; CHECK(!delegate.custom.window);
        CHECK(NSEqualSizes(other.frame.size,NSMakeSize(500,428)));

        // A transparent titlebar's custom item overlaps the content below it.
        other.styleMask |= NSWindowStyleMaskFullSizeContentView;
        other.titleVisibility = NSWindowTitleHidden;
        NSToolbarItem *customItem = nil;
        for (NSToolbarItem *item in toolbar.items) {
            if (item.view == delegate.custom) { customItem = item; break; }
        }
        CHECK(customItem);
        customItem.minSize = NSMakeSize(60, 38);
        customItem.maxSize = NSMakeSize(100, 38);
        other.toolbar = toolbar;
        NSView *custom = delegate.custom;
        ToolbarBackdrop *backdrop = [[[ToolbarBackdrop alloc] initWithFrame:custom.bounds] autorelease];
        [custom addSubview:backdrop];
        NSView *decoration = [[[NSView alloc] initWithFrame:NSMakeRect(0, 0, 1, 1)] autorelease];
        [backdrop addSubview:decoration];
        NSPoint lowerEdge = NSMakePoint(NSMidX(custom.bounds), NSMinY(custom.bounds) + 4);
        NSPoint overlap = [custom convertPoint:lowerEdge toView:nil];
        CHECK(NSPointInRect(overlap, other.contentView.frame));
        CHECK(NSHeight(other.frame) - overlap.y > 28);
        NSButton *tab = [NSButton buttonWithTitle:@"Tab" target:delegate action:@selector(invoke:)];
        tab.tag = 7;
        tab.frame = NSMakeRect(overlap.x - 8, overlap.y - 8, 16, 16);
        [other.contentView addSubview:tab];
        click(other, overlap);
        CHECK(delegate.calls == 2 && backdrop.presses == 0);

        NSPoint upperEdge = NSMakePoint(lowerEdge.x, NSMaxY(custom.bounds) - 2);
        NSPoint titlebar = [custom convertPoint:upperEdge toView:nil];
        CHECK(NSHeight(other.frame) - titlebar.y < 28);
        click(other, titlebar);
        CHECK(backdrop.presses == 1);

        NSButton *toolbarButton = [NSButton buttonWithTitle:@"Toolbar" target:delegate action:@selector(invoke:)];
        toolbarButton.tag = 7;
        toolbarButton.frame = NSMakeRect(lowerEdge.x - 8, lowerEdge.y - 3, 16, 8);
        tab.enabled = NO;
        [backdrop addSubview:toolbarButton];
        click(other, overlap);
        CHECK(delegate.calls == 3);
        other.toolbar = nil;
        [window release]; [other release]; [toolbar release]; [delegate release];

        NSMenuToolbarItem *menuItem = [[[NSMenuToolbarItem alloc] initWithItemIdentifier:@"Actions"] autorelease];
        NSMenu *menu = [[[NSMenu alloc] initWithTitle:@"Actions"] autorelease];
        [menu addItemWithTitle:@"Open" action:NULL keyEquivalent:@""];
        menuItem.label = @"Actions";
        menuItem.menu = menu;
        CHECK(menuItem.showsIndicator && menuItem.menuFormRepresentation.submenu == menu);
        CHECK([(NSSegmentedControl *)menuItem.view segmentCount] == 1);
        menuItem.showsIndicator = NO;
        menuItem.action = @selector(openDocument:);
        CHECK([(NSSegmentedControl *)menuItem.view segmentCount] == 2);
        NSMenuToolbarItem *menuCopy = [[menuItem copy] autorelease];
        CHECK(menuCopy.menu != menu && menuCopy.menu.numberOfItems == 1 &&
              !menuCopy.showsIndicator && menuCopy.view != menuItem.view);
        NSMenuItem *override = [[[NSMenuItem alloc] initWithTitle:@"Override" action:NULL keyEquivalent:@""] autorelease];
        menuItem.menuFormRepresentation = override;
        CHECK(menuItem.menuFormRepresentation == override);

        NSToolbarItemGroup *group = [NSToolbarItemGroup groupWithItemIdentifier:@"Modes" titles:@[@"A", @"B"]
            selectionMode:NSToolbarItemGroupSelectionModeSelectAny labels:@[@"First", @"Second"]
            target:nil action:NULL];
        CHECK(group.subitems.count == 2 && group.selectedIndex == -1 && [group.subitems[1].label isEqual:@"Second"]);
        CHECK([(NSSegmentedControl *)group.view segmentCount] == 2);
        [group setSelected:YES atIndex:0];
        [group setSelected:YES atIndex:1];
        CHECK(group.selectedIndex == 1 && [group isSelectedAtIndex:0] && [group isSelectedAtIndex:1]);
        group.controlRepresentation = NSToolbarItemGroupControlRepresentationCollapsed;
        CHECK([group.view isKindOfClass:NSButton.class] && [group isSelectedAtIndex:0]);
        NSToolbarItemGroup *groupCopy = [[group copy] autorelease];
        CHECK(groupCopy.view != group.view && groupCopy.subitems[0] != group.subitems[0] &&
              groupCopy.selectedIndex == 1 && [groupCopy isSelectedAtIndex:0]);
        group.selectionMode = NSToolbarItemGroupSelectionModeSelectOne;
        group.selectedIndex = 0;
        CHECK([group isSelectedAtIndex:0] && ![group isSelectedAtIndex:1] && [groupCopy isSelectedAtIndex:1]);

        SharingItems *sharing = [[[SharingItems alloc] init] autorelease];
        NSSharingServicePickerToolbarItem *shareToolbar = [[[NSSharingServicePickerToolbarItem alloc]
            initWithItemIdentifier:@"Share"] autorelease];
        NSSharingServicePickerTouchBarItem *shareTouchBar = [[[NSSharingServicePickerTouchBarItem alloc]
            initWithIdentifier:@"Share"] autorelease];
        shareToolbar.delegate = sharing;
        shareTouchBar.delegate = sharing;
        [(NSButton *)shareToolbar.view performClick:nil];
        [(NSButton *)shareTouchBar.view performClick:nil];
        CHECK(sharing.requests == 2);
        shareTouchBar.enabled = NO;
        shareTouchBar.buttonTitle = @"Send";
        [(NSButton *)shareTouchBar.view performClick:nil];
        CHECK(sharing.requests == 2 && [shareTouchBar.buttonTitle isEqual:@"Send"]);

        NSWindow *splitWindow = [[[NSWindow alloc] initWithContentRect:NSMakeRect(0,0,420,200)
            styleMask:NSWindowStyleMaskTitled backing:NSBackingStoreBuffered defer:YES] autorelease];
        splitWindow.releasedWhenClosed = NO;
        NSSplitView *split = [[[NSSplitView alloc] initWithFrame:splitWindow.contentView.bounds] autorelease];
        split.vertical = YES;
        splitWindow.contentView = split;
        NSView *left = [[[NSView alloc] initWithFrame:NSMakeRect(0,0,120,200)] autorelease];
        NSView *right = [[[NSView alloc] initWithFrame:NSMakeRect(121,0,299,200)] autorelease];
        [split addArrangedSubview:left];
        [split addArrangedSubview:right];
        ToolbarDelegate *splitDelegate = [[[ToolbarDelegate alloc] init] autorelease];
        splitDelegate.trackingItem = [NSTrackingSeparatorToolbarItem trackingSeparatorToolbarItemWithIdentifier:@"Divider"
            splitView:split dividerIndex:0];
        NSToolbar *splitToolbar = [[[NSToolbar alloc] initWithIdentifier:@"Split"] autorelease];
        splitToolbar.delegate = splitDelegate;
        splitToolbar.itemIdentifiers = @[@"Divider", @"Two"];
        splitWindow.toolbar = splitToolbar;
        NSView *strip = [splitToolbar mineView];
        for (int position = 120; position <= 170; position += 50) {
            [split setPosition:position ofDividerAtIndex:0];
            CHECK([splitToolbar.visibleItems containsObject:splitDelegate.trackingItem]);
            CGFloat divider = [split convertPoint:NSMakePoint((NSMaxX(left.frame)+NSMinX(right.frame))/2,0)
                                          toView:strip].x;
            CHECK(fabs(NSMaxX(strip.subviews[0].frame)-divider) < .1);
        }
        splitDelegate.trackingItem.dividerIndex = 12;
        CHECK(![splitToolbar.visibleItems containsObject:splitDelegate.trackingItem]);
        splitDelegate.groupItem = [NSToolbarItemGroup groupWithItemIdentifier:@"Automatic"
            titles:@[@"A sufficiently wide option", @"A second wide option"]
            selectionMode:NSToolbarItemGroupSelectionModeSelectOne labels:nil target:nil action:NULL];
        splitToolbar.itemIdentifiers = @[@"Automatic", @"Two"];
        CHECK([splitToolbar.visibleItems containsObject:splitDelegate.groupItem] &&
              [splitDelegate.groupItem.view isKindOfClass:NSSegmentedControl.class]);
        [splitWindow setContentSize:NSMakeSize(175,200)];
        CHECK([splitToolbar.visibleItems containsObject:splitDelegate.groupItem] &&
              [splitDelegate.groupItem.view isKindOfClass:NSButton.class]);
        [splitWindow setContentSize:NSMakeSize(420,200)];
        CHECK([splitToolbar.visibleItems containsObject:splitDelegate.groupItem] &&
              [splitDelegate.groupItem.view isKindOfClass:NSSegmentedControl.class]);
        splitWindow.toolbar = nil;

        NSStepper *stepper=[[NSStepper alloc] initWithFrame:NSMakeRect(0,0,19,27)];
        stepper.minValue=2; stepper.maxValue=4; stepper.increment=.5; stepper.doubleValue=4;
        [stepper performClick:nil]; CHECK(stepper.doubleValue==2);
        stepper.valueWraps=NO; stepper.doubleValue=4; [stepper performClick:nil]; CHECK(stepper.doubleValue==4);
        NSStepperCell *copy=[stepper.cell copy];
        CHECK(copy.minValue==2 && copy.maxValue==4 && copy.increment==.5 && !copy.valueWraps && copy.doubleValue==4);
        stepper.doubleValue=3; stepper.enabled=NO; [stepper performClick:nil]; CHECK(stepper.doubleValue==3);
        [copy release]; [stepper release];
    }
    puts("toolbar:delegate items window layout selection validation actions and stepper bounds");
    return 0;
}
