/* SPDX-License-Identifier: MIT */
#import "cocoa_check.h"
#import <AppKit/AppKit.h>
#import <AppKit/NSTabViewItem.h>
#include <string.h>
#include <unistd.h>
@interface Focus : NSView
@end
@implementation Focus
- (BOOL)acceptsFirstResponder {
    return YES;
}
@end
@interface FrameObservingView : NSView
@property NSUInteger originCalls, sizeCalls;
@end
@implementation FrameObservingView
- (void)setFrameOrigin:(NSPoint)origin {
    ++_originCalls;
    [super setFrameOrigin:origin];
}
- (void)setFrameSize:(NSSize)size {
    ++_sizeCalls;
    [super setFrameSize:size];
    [self.subviews.firstObject setFrameSize:size];
}
@end
static void checkFrameSetters(void) {
    FrameObservingView *view = [[FrameObservingView alloc] initWithFrame:NSZeroRect];
    NSNotificationCenter *center = NSNotificationCenter.defaultCenter;
    __block NSUInteger notifications = 0;
    id token = [center addObserverForName:NSViewFrameDidChangeNotification object:view queue:nil
                              usingBlock:^(NSNotification *note) { ++notifications; }];
    NSRect frame = NSMakeRect(4, 7, 120, 80);
    view.frame = frame;
    CHECK(NSEqualRects(view.frame, frame) && view.originCalls == 1 && view.sizeCalls == 1);
    CHECK(notifications == 1);
    view.frame = frame;
    CHECK(view.originCalls == 2 && view.sizeCalls == 2 && notifications == 1);
    [view setFrameSize:NSMakeSize(100, 50)];
    CHECK(view.originCalls == 2 && view.sizeCalls == 3 && notifications == 2);
    [center removeObserver:token];
}
static void checkManuallySizedChild(void) {
    NSView *root = [[NSView alloc] initWithFrame:NSMakeRect(0, 0, 200, 100)];
    FrameObservingView *container = [[FrameObservingView alloc] initWithFrame:NSZeroRect];
    NSView *child = [[NSView alloc] initWithFrame:NSZeroRect];
    container.translatesAutoresizingMaskIntoConstraints = NO;
    [root addSubview:container];
    [container addSubview:child];
    [NSLayoutConstraint activateConstraints:@[
        [container.leadingAnchor constraintEqualToAnchor:root.leadingAnchor],
        [container.topAnchor constraintEqualToAnchor:root.topAnchor],
        [container.widthAnchor constraintEqualToConstant:120],
        [container.heightAnchor constraintEqualToConstant:60],
    ]];
    [root layoutSubtreeIfNeeded];
    CHECK(NSEqualSizes(container.frame.size, NSMakeSize(120, 60)));
    CHECK(NSEqualSizes(child.frame.size, container.frame.size));
}
@interface Listener : NSObject <NSTabViewDelegate, NSSplitViewDelegate>
@property BOOL veto;
@property int items, will, did, downs, ups, actions;
@end
@implementation Listener
- (BOOL)tabView:(NSTabView *)v shouldSelectTabViewItem:(NSTabViewItem *)item {
    return !_veto;
}
- (void)tabView:(NSTabView *)v willSelectTabViewItem:(NSTabViewItem *)item {
    _will++;
}
- (void)tabView:(NSTabView *)v didSelectTabViewItem:(NSTabViewItem *)item {
    CHECK(v.selectedTabViewItem == item);
    _did++;
}
- (void)tabViewDidChangeNumberOfTabViewItems:(NSTabView *)v {
    _items++;
}
- (void)splitViewWillResizeSubviews:(NSNotification *)n {
    _downs++;
}
- (void)splitViewDidResizeSubviews:(NSNotification *)n {
    _ups++;
}
- (CGFloat)splitView:(NSSplitView *)s constrainMinCoordinate:(CGFloat)v ofSubviewAt:(NSInteger)i {
    return v + 10;
}
- (void)clicked:(NSMatrix *)m {
    CHECK(m.selectedCell.tag == 81);
    _actions++;
}
@end
static NSEvent *mouse(NSWindow *w, NSView *view, NSPoint p, NSEventType t) {
    return [NSEvent mouseEventWithType:t
                              location:[view convertPoint:p toView:nil]
                         modifierFlags:0
                             timestamp:1
                          windowNumber:w.windowNumber
                               context:nil
                           eventNumber:1
                            clickCount:1
                              pressure:1];
}
static NSSplitView *savedSplit(NSString *name, CGFloat extent, BOOL vertical, BOOL nameFirst) {
    NSSplitView *view = [[NSSplitView alloc] initWithFrame:NSMakeRect(0,0,vertical ? extent : 35,
                                                                       vertical ? 35 : extent)];
    view.vertical = vertical;view.dividerStyle = NSSplitViewDividerStyleThin;
    if (nameFirst) view.autosaveName = name;
    [view addSubview:[[NSView alloc] initWithFrame:NSMakeRect(0,0,50,50)]];
    [view addSubview:[[NSView alloc] initWithFrame:NSMakeRect(0,0,50,50)]];
    [view adjustSubviews];
    if (!nameFirst) view.autosaveName = name;
    return view;
}
static void splitAutosave(void) {
    NSUserDefaults *defaults = NSUserDefaults.standardUserDefaults;
    for (int axis = 0; axis < 2; ++axis) {
        NSString *name = [NSString stringWithFormat:@"MineSplit-%d-%d",getpid(),axis];
        NSString *key = [@"NSSplitView Subview Frames " stringByAppendingString:name];
        NSSplitView *view = savedSplit(nil,201,axis,NO);
        CHECK(!view.autosaveName);
        NSMutableString *mutable = [name mutableCopy];view.autosaveName = mutable;
        [mutable appendString:@"-changed"];CHECK([view.autosaveName isEqual:name]);
        __block int writes = 0;
        id token = [NSNotificationCenter.defaultCenter addObserverForName:NSUserDefaultsDidChangeNotification
            object:defaults queue:nil usingBlock:^(NSNotification *note) { ++writes; }];
        [view setPosition:68 ofDividerAtIndex:0];
        NSSplitView *restored = savedSplit(name,201,axis,YES);
        CHECK((axis ? NSWidth([restored.subviews[0] frame]) : NSHeight([restored.subviews[0] frame])) == 68);
        for (int i = 50; i <= 70; ++i) [view setPosition:i ofDividerAtIndex:0];
        CHECK(writes == 0);
        [NSRunLoop.currentRunLoop runUntilDate:[NSDate dateWithTimeIntervalSinceNow:.3]];
        CHECK(writes == 1 && [defaults arrayForKey:key].count == 2);
        NSSplitView *larger = savedSplit(name,401,axis,NO);
        CHECK((axis ? NSWidth([larger.subviews[0] frame]) : NSHeight([larger.subviews[0] frame])) == 140);
        larger.autosaveName = nil;restored.autosaveName = nil;
        view.autosaveName = @"";[view setPosition:10 ofDividerAtIndex:0];
        NSSplitView *disabled = savedSplit(name,201,axis,NO);
        // Disabling the first view preserves the last saved named configuration.
        CHECK((axis ? NSWidth([disabled.subviews[0] frame]) : NSHeight([disabled.subviews[0] frame])) == 70);
        disabled.autosaveName = nil;
        [NSNotificationCenter.defaultCenter removeObserver:token];
        [defaults removeObjectForKey:key];
    }
}
int main(int argc, char **argv) {
    @try {
        @autoreleasepool {
            checkFrameSetters();
            checkManuallySizedChild();
            if (argc == 2) {
                NSString *name = @"MineSplitCrossProcess";
                NSSplitView *view = savedSplit(name,201,YES,YES);
                if (!strcmp(argv[1],"write")) {
                    [view setPosition:73 ofDividerAtIndex:0];
                    [NSRunLoop.currentRunLoop runUntilDate:[NSDate dateWithTimeIntervalSinceNow:.3]];
                } else {
                    CHECK(!strcmp(argv[1],"read") && NSWidth([view.subviews[0] frame]) == 73);
                    view.autosaveName = nil;
                    [NSUserDefaults.standardUserDefaults removeObjectForKey:
                        [@"NSSplitView Subview Frames " stringByAppendingString:name]];
                }
                puts("appkit-views:split cross-process positions");return 0;
            }
            splitAutosave();
            NSWindow *w = [[NSWindow alloc] initWithContentRect:NSMakeRect(0, 0, 330, 220)
                                                      styleMask:0
                                                        backing:NSBackingStoreBuffered
                                                          defer:YES];
            w.releasedWhenClosed = NO;
            NSTabView *tabs = [[NSTabView alloc] initWithFrame:NSMakeRect(3, 62, 200, 110)];
            [w.contentView addSubview:tabs];
            Listener *listener = [Listener new];
            tabs.delegate = listener;
            NSTabViewItem *a = [[NSTabViewItem alloc] initWithIdentifier:@1],
                          *b = [[NSTabViewItem alloc] initWithIdentifier:@2];
            a.label = @"One";
            b.label = @"Two";
            Focus *first = [Focus new], *second = [Focus new];
            [a.view addSubview:first];
            [b.view addSubview:second];
            b.initialFirstResponder = second;
            [tabs addTabViewItem:a];
            [tabs addTabViewItem:b];
            CHECK(listener.items == 2 && listener.did == 1 && tabs.selectedTabViewItem == a &&
                  a.view.superview == tabs && !b.view.superview);
            CHECK([w makeFirstResponder:first]);
            listener.veto = YES;
            [tabs selectNextTabViewItem:nil];
            CHECK(tabs.selectedTabViewItem == a && listener.will == 1);
            listener.veto = NO;
            [tabs selectTabViewItemWithIdentifier:@2];
            CHECK(tabs.selectedTabViewItem == b && !a.view.superview &&
                  w.firstResponder == second && NSEqualRects(b.view.frame, tabs.contentRect));
            [w sendEvent:mouse(w, tabs, NSMakePoint(NSMidX(tabs.bounds)-20, 17), NSEventTypeLeftMouseDown)];
            CHECK(tabs.selectedTabViewItem == a && listener.did == 3);
            [tabs removeTabViewItem:a];
            CHECK(!a.tabView && tabs.selectedTabViewItem == b && b.tabState == NSSelectedTab);
            tabs.tabViewType = NSNoTabsNoBorder;
            [tabs layout];
            CHECK(NSEqualRects(b.view.frame, tabs.bounds) &&
                  ![tabs tabViewItemAtPoint:NSMakePoint(5, 5)]);
            NSSplitView *split = [[NSSplitView alloc] initWithFrame:NSMakeRect(0, 0, 101, 35)];
            split.vertical = YES;
            split.dividerStyle = NSSplitViewDividerStyleThin;
            [w.contentView addSubview:split];
            NSView *left = [[NSView alloc] initWithFrame:NSMakeRect(0, 0, 25, 8)],
                   *right = [[NSView alloc] initWithFrame:NSMakeRect(0, 0, 75, 8)];
            [split addSubview:left];
            [split addSubview:right];
            split.delegate = listener;
            [split adjustSubviews];
            CHECK(NSWidth(left.frame) == 25 && NSMinX(right.frame) == 26 &&
                  NSHeight(right.frame) == 35);
            [split setPosition:2 ofDividerAtIndex:0];
            CHECK(NSWidth(left.frame) == 10 &&
                  [split maxPossiblePositionOfDividerAtIndex:0] == 100);
            [w sendEvent:mouse(w, split, NSMakePoint(10.5, 15), NSEventTypeLeftMouseDown)];
            [w sendEvent:mouse(w, split, NSMakePoint(40.5, 15), NSEventTypeLeftMouseDragged)];
            [w sendEvent:mouse(w, split, NSMakePoint(40.5, 15), NSEventTypeLeftMouseUp)];
            CHECK(NSWidth(left.frame) == 40 && NSWidth(right.frame) == 60 &&
                  listener.downs == listener.ups && listener.ups >= 3);
            [split setFrameSize:NSMakeSize(201, 35)];
            [split layout];
            CHECK(NSWidth(left.frame) == 80 && NSWidth(right.frame) == 120);
            CHECK([split holdingPriorityForSubviewAtIndex:0]==NSLayoutPriorityDefaultLow);
            [split setHoldingPriority:750 forSubviewAtIndex:0];
            [split setHoldingPriority:250 forSubviewAtIndex:1];
            [split setFrameSize:NSMakeSize(301,35)];[split layout];
            CHECK(NSWidth(left.frame)==80 && NSWidth(right.frame)==220);
            [split setFrameSize:NSMakeSize(61,35)];[split layout];
            CHECK(NSWidth(left.frame)==60 && NSWidth(right.frame)==0);
            [split setFrameSize:NSMakeSize(101,35)];[split layout];
            CHECK(NSWidth(left.frame)==60 && NSWidth(right.frame)==40);
            split.subviews=@[right,left];
            CHECK([split holdingPriorityForSubviewAtIndex:0]==250 && [split holdingPriorityForSubviewAtIndex:1]==750);
            split.subviews=@[left,right];
            [split setFrameSize:NSMakeSize(201,35)];[split layout];
            right.hidden = YES;
            [split adjustSubviews];
            CHECK([split isSubviewCollapsed:right] && NSWidth(left.frame) == 201);

            NSSplitView *constrained = [[NSSplitView alloc] initWithFrame:NSMakeRect(0, 0, 300, 40)];
            constrained.vertical = YES;
            constrained.dividerStyle = NSSplitViewDividerStyleThin;
            NSView *sidebar = [[NSView alloc] initWithFrame:NSMakeRect(0, 0, 100, 40)];
            NSView *editor = [[NSView alloc] initWithFrame:NSMakeRect(101, 0, 199, 40)];
            [constrained addSubview:sidebar];
            [constrained addSubview:editor];
            editor.translatesAutoresizingMaskIntoConstraints = NO;
            [NSLayoutConstraint activateConstraints:@[
                [sidebar.widthAnchor constraintEqualToConstant:100],
                [editor.widthAnchor constraintEqualToAnchor:constrained.widthAnchor],
            ]];
            [constrained layoutSubtreeIfNeeded];
            CHECK(NSEqualRects(sidebar.frame, NSMakeRect(0, 0, 100, 40)));
            CHECK(NSEqualRects(editor.frame, NSMakeRect(101, 0, 199, 40)));
            CHECK(!constrained.needsLayout);
            [constrained setFrameSize:NSMakeSize(500, 60)];
            [constrained layoutSubtreeIfNeeded];
            CHECK(NSEqualRects(sidebar.frame, NSMakeRect(0, 0, 100, 60)));
            CHECK(NSEqualRects(editor.frame, NSMakeRect(101, 0, 399, 60)));
            CHECK(!constrained.needsLayout);

            NSView *emptyContainer = [[NSView alloc] initWithFrame:NSMakeRect(12, 7, 0, 0)];
            NSView *nested = [[NSView alloc] initWithFrame:NSMakeRect(3, 2, 40, 20)];
            [emptyContainer addSubview:nested];
            [w.contentView addSubview:emptyContainer];
            NSPoint windowPoint = [nested convertPoint:NSMakePoint(5, 4) toView:nil];
            CHECK(NSEqualPoints(windowPoint, [w.contentView convertPoint:NSMakePoint(20, 13) toView:nil]));
            CHECK(NSEqualPoints([nested convertPoint:windowPoint fromView:nil], NSMakePoint(5, 4)));
            CHECK(NSIsEmptyRect(nested.visibleRect));

            NSButtonCell *prototype = [NSButtonCell new];
            prototype.title = @"Radio";
            NSMatrix *matrix = [[NSMatrix alloc] initWithFrame:NSMakeRect(205, 20, 100, 60)
                                                          mode:NSRadioModeMatrix
                                                     prototype:prototype
                                                  numberOfRows:2
                                               numberOfColumns:2];
            [w.contentView addSubview:matrix];
            matrix.cellSize = NSMakeSize(20, 12);
            matrix.intercellSpacing = NSMakeSize(2, 3);
            [matrix sizeToCells];
            NSButtonCell *chosen = (id)[matrix cellAtRow:1 column:1];
            chosen.tag = 81;
            CHECK([chosen.title isEqual:@"Radio"] && matrix.selectedRow == 0 &&
                  matrix.selectedColumn == 0 &&
                  NSEqualSizes(matrix.frame.size, NSMakeSize(42, 27)));
            NSInteger r, c;
            CHECK(![matrix getRow:&r column:&c forPoint:NSMakePoint(21, 4)] && r == -1);
            matrix.target = listener;
            matrix.action = @selector(clicked:);
            [w sendEvent:mouse(w, matrix, NSMakePoint(25, 18), NSEventTypeLeftMouseDown)];
            [w sendEvent:mouse(w, matrix, NSMakePoint(25, 18), NSEventTypeLeftMouseUp)];
            CHECK(listener.actions == 1 && matrix.selectedCell == chosen && chosen.state == 1);
            [matrix deselectAllCells];
            CHECK(matrix.selectedCell == chosen);
            [matrix insertRow:0];
            [matrix insertColumn:0];
            CHECK([matrix getRow:&r column:&c ofCell:chosen] && r == 2 && c == 2);
            matrix.mode = NSListModeMatrix;
            [matrix selectCellAtRow:0 column:0];
            CHECK(matrix.selectedCells.count == 2);
            [matrix removeColumn:2];
            CHECK(!chosen.controlView && matrix.selectedCells.count == 1);
            [matrix renewRows:1 columns:1];
            CHECK(matrix.cells.count == 1 && matrix.selectedCell == [matrix cellAtRow:0 column:0]);
            [w close];
        }
    } @catch (NSException *e) {
        fprintf(stderr, "%s: %s\n", e.name.UTF8String, e.reason.UTF8String);
        return 1;
    }
    puts("appkit-views:tab delegates content focus split dragging matrix identity selection "
         "actions");
    return 0;
}
