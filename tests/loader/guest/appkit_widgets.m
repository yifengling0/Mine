/* SPDX-License-Identifier: MIT */
#import "cocoa_check.h"
#import <AppKit/AppKit.h>
@interface Sized : NSView
@property NSSize preferred;
@end
@interface MenuBuilder : NSObject <NSMenuDelegate>
@property NSInteger updates, opens, closes, actions, highlights;
@end
@implementation MenuBuilder
- (void)menuNeedsUpdate:(NSMenu *)menu {
    ++_updates;
    if (!menu.numberOfItems) {
        NSMenuItem *item=[menu addItemWithTitle:@"Run" action:@selector(run:) keyEquivalent:@""];
        item.target=self;
    }
}
- (void)menuWillOpen:(NSMenu *)menu { ++_opens; }
- (void)menuDidClose:(NSMenu *)menu { ++_closes; }
- (void)menu:(NSMenu *)menu willHighlightItem:(NSMenuItem *)item { if(item)++_highlights; }
- (void)run:(id)sender { CHECK(_closes==_opens);++_actions; }
@end
@interface LazyMenuBuilder : NSObject <NSMenuDelegate>
@property NSInteger count, updates;
@end
@implementation LazyMenuBuilder
- (NSInteger)numberOfItemsInMenu:(NSMenu *)menu { return _count; }
- (BOOL)menu:(NSMenu *)menu updateItem:(NSMenuItem *)item atIndex:(NSInteger)index shouldCancel:(BOOL)cancel {
    CHECK(!cancel);++_updates;item.title=[NSString stringWithFormat:@"Item %ld",(long)index];return YES;
}
@end
@implementation Sized
- (NSSize)intrinsicContentSize {
    return self.preferred;
}
@end
@interface Listener : NSObject
@property int count;
@property NSInteger segment;
@end
@implementation Listener
- (void)changed:(NSControl *)control {
    self.count++;
    if ([control isKindOfClass:NSSegmentedControl.class])
        self.segment = [(NSSegmentedControl *)control selectedSegment];
}
@end
static NSEvent *mouse(NSWindow *w, NSEventType type, NSPoint p) {
    return [NSEvent mouseEventWithType:type
                              location:p
                         modifierFlags:0
                             timestamp:1
                          windowNumber:w.windowNumber
                               context:nil
                           eventNumber:1
                            clickCount:1
                              pressure:1];
}
int main(void) {
    @try {
        @autoreleasepool {
            NSWindow *window = [[NSWindow alloc] initWithContentRect:NSMakeRect(0, 0, 200, 90)
                                                           styleMask:0
                                                             backing:NSBackingStoreBuffered
                                                               defer:YES];
            window.releasedWhenClosed = NO;
            NSView *root = window.contentView;
            Listener *listener = [Listener new];
            NSSlider *slider = [[NSSlider alloc] initWithFrame:NSMakeRect(0, 0, 112, 24)];
            [root addSubview:slider];
            CHECK(NSEqualRects(((NSSliderCell *)slider.cell).trackRect,slider.bounds));
            slider.minValue = -2;
            slider.maxValue = 10;
            slider.numberOfTickMarks = 4;
            slider.allowsTickMarkValuesOnly = YES;
            slider.doubleValue = 5.2;
            CHECK(slider.doubleValue == 6 && [slider tickMarkValueAtIndex:1] == 2);
            slider.target = listener;
            slider.action = @selector(changed:);
            slider.continuous = NO;
            [slider mouseDown:mouse(window, NSEventTypeLeftMouseDown, NSMakePoint(6, 12))];
            [slider mouseDragged:mouse(window, NSEventTypeLeftMouseDragged, NSMakePoint(106, 12))];
            CHECK(listener.count == 0);
            [slider mouseUp:mouse(window, NSEventTypeLeftMouseUp, NSMakePoint(106, 12))];
            CHECK(listener.count == 1 && slider.doubleValue == 10);
            NSSegmentedControl *seg =
                [[NSSegmentedControl alloc] initWithFrame:NSMakeRect(0, 32, 120, 24)];
            [root addSubview:seg];
            seg.segmentCount = 3;
            [seg setWidth:20 forSegment:0];
            [seg setLabel:@"Switch" forSegment:1];
            [seg setTag:9 forSegment:1];
            CHECK([seg selectSegmentWithTag:9] && seg.selectedSegment == 1);
            seg.trackingMode = NSSegmentSwitchTrackingSelectAny;
            [seg setSelected:YES forSegment:2];
            CHECK([seg isSelectedForSegment:1] && [seg isSelectedForSegment:2]);
            seg.selectedSegment = -1;
            seg.trackingMode = NSSegmentSwitchTrackingMomentary;
            seg.target = listener;
            seg.action = @selector(changed:);
            // Automatic labels need not have equal widths. Track the visible last segment.
            NSPoint lastSegmentPoint=[seg convertPoint:NSMakePoint(NSMaxX(seg.bounds)-1,NSMidY(seg.bounds)) toView:nil];
            [seg mouseDown:mouse(window, NSEventTypeLeftMouseDown, lastSegmentPoint)];
            [seg mouseUp:mouse(window, NSEventTypeLeftMouseUp, lastSegmentPoint)];
            CHECK(listener.count == 2 && listener.segment == 2 && seg.selectedSegment == -1);
            Sized *a = [Sized new], *b = [Sized new], *c = [Sized new];
            a.preferred = NSMakeSize(20, 10);
            b.preferred = NSMakeSize(40, 10);
            c.preferred = NSMakeSize(30, 10);
            NSStackView *stack = [NSStackView stackViewWithViews:@[ a, b, c ]];
            stack.frame = NSMakeRect(0, 0, 160, 26);
            stack.edgeInsets = NSEdgeInsetsMake(3, 5, 3, 5);
            stack.spacing = 3;
            stack.distribution = NSStackViewDistributionFillEqually;
            [stack layoutSubtreeIfNeeded];
            CHECK(a.frame.size.width == 48 && b.frame.origin.x == 56 && c.frame.origin.x == 107);
            b.hidden = YES;
            [stack layoutSubtreeIfNeeded];
            CHECK(stack.detachedViews.count == 1 && !b.superview && a.frame.size.width == 73.5);
            b.hidden = NO;
            stack.distribution = NSStackViewDistributionEqualSpacing;
            [stack layoutSubtreeIfNeeded];
            CHECK(b.superview == stack && stack.detachedViews.count == 0 &&
                  a.frame.size.width == 20 && b.frame.origin.x == 55 && c.frame.origin.x == 125);
            [stack setVisibilityPriority:NSStackViewVisibilityPriorityNotVisible forView:b];
            CHECK(!b.hidden && !b.superview && [stack.detachedViews containsObject:b]);
            CHECK(stack.arrangedSubviews[1] == b);
            stack.detachesHiddenViews = NO;
            CHECK(!b.superview);
            [stack setVisibilityPriority:885 forView:b];
            [stack layoutSubtreeIfNeeded];
            CHECK(b.superview == stack && b.frame.origin.x == 55 && stack.detachedViews.count == 0);
            [stack removeArrangedSubview:a];
            CHECK(a.superview == stack && stack.arrangedSubviews.count == 2);
            // A newly created stack can be pinned without setting an initial
            // frame or supplying an explicit height.
            NSView *host = [[NSView alloc] initWithFrame:NSMakeRect(0, 0, 140, 90)];
            Sized *row = [Sized new];
            row.preferred = NSMakeSize(40, 24);
            NSStackView *pinned = [NSStackView stackViewWithViews:@[ row ]];
            pinned.orientation = NSUserInterfaceLayoutOrientationVertical;
            [host addSubview:pinned];
            [NSLayoutConstraint activateConstraints:@[
                [pinned.topAnchor constraintEqualToAnchor:host.topAnchor],
                [pinned.leadingAnchor constraintEqualToAnchor:host.leadingAnchor],
                [pinned.trailingAnchor constraintEqualToAnchor:host.trailingAnchor]
            ]];
            [host layoutSubtreeIfNeeded];
            CHECK(NSEqualRects(pinned.frame, NSMakeRect(0, 66, 140, 24)));
            NSStackView *regions = [[NSStackView alloc] initWithFrame:NSMakeRect(0, 0, 500, 420)];
            regions.orientation = NSUserInterfaceLayoutOrientationVertical;
            regions.spacing = 4;
            Sized *header = [Sized new];
            header.preferred = NSMakeSize(170, 32);
            NSView *body = [[NSView alloc] initWithFrame:NSMakeRect(0, 0, 320, 240)];
            Sized *footer = [Sized new];
            footer.preferred = NSMakeSize(170, 20);
            [regions addView:header inGravity:NSStackViewGravityTop];
            [regions addView:body inGravity:NSStackViewGravityCenter];
            [regions addView:footer inGravity:NSStackViewGravityBottom];
            [regions layoutSubtreeIfNeeded];
            CHECK(NSEqualRects(body.frame, NSMakeRect(0, 24, 500, 360)));
            NSStackView *strip = [[NSStackView alloc] initWithFrame:NSMakeRect(0,0,220,24)];
            NSView *tabs = [[NSView alloc] initWithFrame:NSZeroRect];
            Sized *action = [Sized new];
            action.preferred = NSMakeSize(38,20);
            strip.spacing = 5;
            [strip addView:tabs inGravity:NSStackViewGravityLeading];
            [strip addView:action inGravity:NSStackViewGravityTrailing];
            [strip layoutSubtreeIfNeeded];
            CHECK(NSWidth(tabs.frame)==177 && NSMinX(action.frame)==182 && NSWidth(action.frame)==38);
            NSBox *box = [[NSBox alloc] initWithFrame:NSMakeRect(0, 0, 100, 56)];
            box.titlePosition = NSNoTitle;
            box.contentViewMargins = NSMakeSize(6, 4);
            box.borderWidth = 1;
            [box layoutSubtreeIfNeeded];
            CHECK(NSEqualRects(box.contentView.frame, NSMakeRect(9, 7, 82, 42)));
            NSProgressIndicator *bar = [NSProgressIndicator new];
            bar.frame = NSMakeRect(4, 5, 100, 20);
            [bar sizeToFit];
            CHECK(NSEqualRects(bar.frame, NSMakeRect(4, 5, 100, 20)));
            bar.indeterminate = NO;
            bar.minValue = 3;
            bar.maxValue = 9;
            bar.doubleValue = 7;
            [bar incrementBy:5];
            CHECK(bar.doubleValue == 9);
            bar.indeterminate = YES;
            [bar startAnimation:nil];
            [bar stopAnimation:nil];
            bar.style = NSProgressIndicatorStyleSpinning;
            [bar sizeToFit];
            CHECK(NSEqualRects(bar.frame, NSMakeRect(4, 5, 32, 32)));
            bar.controlSize = NSControlSizeSmall;
            [bar sizeToFit];
            CHECK(NSEqualSizes(bar.frame.size, NSMakeSize(16, 16)));
            bar.controlSize = NSControlSizeMini;
            [bar sizeToFit];
            CHECK(NSEqualSizes(bar.frame.size, NSMakeSize(10, 10)));
            NSPopUpButton *popup=[[NSPopUpButton alloc] initWithFrame:NSMakeRect(120,60,75,24)];
            [root addSubview:popup];
            NSMenu *menuCopy;
            @autoreleasepool {
            MenuBuilder *builder=[MenuBuilder new];popup.menu.delegate=builder;
            [popup performClick:nil];
            CHECK(builder.updates==1 && builder.opens==1 && builder.closes==0 && popup.numberOfItems==1);
            [popup selectItemAtIndex:0];
            [popup performClick:nil];CHECK(builder.closes==1);
            [popup performClick:nil];CHECK(builder.opens==2 && builder.highlights==1);
            NSEvent *enter=[NSEvent keyEventWithType:NSEventTypeKeyDown location:NSZeroPoint modifierFlags:0 timestamp:1
                windowNumber:window.windowNumber context:nil characters:@"\r" charactersIgnoringModifiers:@"\r" isARepeat:NO keyCode:36];
            [window.firstResponder keyDown:enter];CHECK(builder.actions==1 && builder.closes==2);
            menuCopy=[popup.menu copy];CHECK(menuCopy.delegate==builder);
            }
            CHECK(!popup.menu.delegate && !menuCopy.delegate);menuCopy=nil;
            LazyMenuBuilder *lazy=[LazyMenuBuilder new];popup.menu.delegate=lazy;lazy.count=3;
            [popup performClick:nil];CHECK(popup.numberOfItems==3 && lazy.updates==3 && [[popup itemAtIndex:2].title isEqual:@"Item 2"]);
            [popup performClick:nil];lazy.count=-1;
            [popup performClick:nil];CHECK(popup.numberOfItems==3 && lazy.updates==3);[popup performClick:nil];
            lazy.count=0;[popup performClick:nil];CHECK(popup.numberOfItems==0 && lazy.updates==3);
            lazy=nil;
            [window close];
        }
    } @catch (NSException *e) {
        fprintf(stderr, "%s: %s\n", e.name.UTF8String, e.reason.UTF8String);
        return 1;
    }
    puts("appkit-widgets:slider tracking segments stack constraints visibility box progress");
    return 0;
}
