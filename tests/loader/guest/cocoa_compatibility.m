/* SPDX-License-Identifier: MIT */
#import <AppKit/AppKit.h>
#import "cocoa_check.h"
#include <math.h>
#include <string.h>

static BOOL snapshot;
#define EXPECT(condition) do { if (!snapshot) CHECK(condition); } while (0)

@interface CompatibilitySplitDelegate : NSObject <NSSplitViewDelegate>
@property NSUInteger resizeCalls;
@end
@implementation CompatibilitySplitDelegate
- (void)splitView:(NSSplitView *)split resizeSubviewsWithOldSize:(NSSize)oldSize {
    self.resizeCalls++;
    NSView *sidebar = split.subviews[0], *body = split.subviews[1];
    NSRect bounds = split.bounds;
    CGFloat divider = split.dividerThickness;
    if (split.isVertical) {
        sidebar.frame = NSMakeRect(0, 0, 96, NSHeight(bounds));
        body.frame = NSMakeRect(96 + divider, 0, NSWidth(bounds) - 96 - divider, NSHeight(bounds));
    } else {
        sidebar.frame = NSMakeRect(0, 0, NSWidth(bounds), 96);
        body.frame = NSMakeRect(0, 96 + divider, NSWidth(bounds), NSHeight(bounds) - 96 - divider);
    }
}
@end

@interface CompatibilityDocumentView : NSView
@property NSUInteger layoutCalls;
@property BOOL topDown;
@end
@implementation CompatibilityDocumentView
- (BOOL)isFlipped { return self.topDown; }
- (void)layout { [super layout]; self.layoutCalls++; }
@end

static void layoutState(const char *name, NSScrollView *scroll, CompatibilityDocumentView *document) {
    NSRect frame = scroll.frame, visible = scroll.documentVisibleRect;
    if (snapshot)
        printf("%s frame=%.2f,%.2f,%.2f,%.2f visible=%.2f,%.2f,%.2f,%.2f document-layout=%d\n",
               name, frame.origin.x, frame.origin.y, frame.size.width, frame.size.height,
               visible.origin.x, visible.origin.y, visible.size.width, visible.size.height,
               document.layoutCalls > 0);
}

static void checkLayout(BOOL vertical, BOOL flipped) {
    NSSplitView *split = [[NSSplitView alloc] initWithFrame:NSMakeRect(0, 0, 420, 320)];
    split.vertical = vertical;
    split.dividerStyle = NSSplitViewDividerStyleThin;
    split.autoresizesSubviews = YES;
    NSView *sidebar = [[NSView alloc] initWithFrame:NSMakeRect(0, 0, 120, 120)];
    NSScrollView *body = [[NSScrollView alloc] initWithFrame:NSMakeRect(120, 0, 300, 320)];
    body.borderType = NSNoBorder;
    body.hasHorizontalScroller = body.hasVerticalScroller = NO;
    CompatibilityDocumentView *document =
        [[CompatibilityDocumentView alloc] initWithFrame:NSMakeRect(0, 0, 1200, 1000)];
    document.topDown = flipped;
    body.documentView = document;
    [split addArrangedSubview:sidebar];
    [split addArrangedSubview:body];
    [split adjustSubviews];
    [split layoutSubtreeIfNeeded];
    if (snapshot) printf("split vertical=%d flipped=%d\n", vertical, flipped);
    layoutState("initial", body, document);

    CompatibilitySplitDelegate *delegate = [CompatibilitySplitDelegate new];
    split.delegate = delegate;
    split.frame = NSMakeRect(0, 0, 620, 450);
    [split layoutSubtreeIfNeeded];
    EXPECT(delegate.resizeCalls == 1);
    EXPECT(vertical ? NSWidth(sidebar.frame) == 96 : NSHeight(sidebar.frame) == 96);
    EXPECT(vertical ? NSWidth(body.frame) == 523 : NSHeight(body.frame) == 353);
    layoutState("expanded", body, document);
    split.frame = NSMakeRect(0, 0, 350, 300);
    [split layoutSubtreeIfNeeded];
    EXPECT(delegate.resizeCalls == 2);
    EXPECT(vertical ? NSWidth(sidebar.frame) == 96 : NSHeight(sidebar.frame) == 96);

    document.layoutCalls = 0;
    body.contentView.boundsOrigin = NSMakePoint(23, 31);
    [split layoutSubtreeIfNeeded];
    EXPECT(NSEqualPoints(body.documentVisibleRect.origin, NSMakePoint(23, 31)));
    EXPECT(document.layoutCalls == 1);
    layoutState("scrolled", body, document);
    NSRect stable = body.frame;
    document.layoutCalls = 0;
    [split layoutSubtreeIfNeeded];
    [split layoutSubtreeIfNeeded];
    EXPECT(NSEqualRects(stable, body.frame) && document.layoutCalls == 0);
    layoutState("settled", body, document);
    split.delegate = nil;
    [delegate release];
    [document release];
    [body release];
    [sidebar release];
    [split release];
}

@interface CompatibilityTextDelegate : NSObject <NSTextViewDelegate>
@property NSUInteger attempts;
@property NSRange lastRange;
@end
@implementation CompatibilityTextDelegate
- (BOOL)textView:(NSTextView *)view shouldChangeTextInRange:(NSRange)range replacementString:(NSString *)string {
    self.attempts++;
    self.lastRange = range;
    return ![string isEqualToString:@"blocked"];
}
@end

static void checkEditing(void) {
    NSWindow *window = [[NSWindow alloc] initWithContentRect:NSMakeRect(90, 140, 400, 320)
                                                  styleMask:NSWindowStyleMaskBorderless
                                                    backing:NSBackingStoreBuffered defer:YES];
    window.releasedWhenClosed = NO;
    NSTextView *view = [[NSTextView alloc] initWithFrame:NSMakeRect(17, 21, 75, 220)];
    view.font = [NSFont systemFontOfSize:14];
    view.textContainerInset = NSMakeSize(7, 4);
    view.textContainer.lineFragmentPadding = 0;
    view.textContainer.widthTracksTextView = YES;
    [window.contentView addSubview:view];
    view.string = @"abcdef ghijkl mnopqr\nsecond";
    id<NSTextInputClient> input = view;
    NSRange actual;
    NSRect first = [input firstRectForCharacterRange:NSMakeRange(0, 20) actualRange:&actual];
    EXPECT(first.size.width > 0 && first.size.height > 0 && actual.location == 0 &&
           actual.length > 0 && actual.length < 20);
    NSUInteger firstLength = actual.length;
    NSRect later = [input firstRectForCharacterRange:NSMakeRange(view.string.length - 2, 1) actualRange:&actual];
    EXPECT(later.size.height > 0 && NSMidY(later) < NSMidY(first));
    NSRect caret = [input firstRectForCharacterRange:NSMakeRange(2, 0) actualRange:&actual];
    NSUInteger hit = [input characterIndexForPoint:NSMakePoint(NSMinX(caret), NSMidY(caret))];
    EXPECT(NSEqualRanges(actual, NSMakeRange(2, 0)) && hit == 2);
    [input firstRectForCharacterRange:NSMakeRange(NSNotFound, 0) actualRange:&actual];
    EXPECT(actual.location == NSNotFound);
    EXPECT([[input validAttributesForMarkedText] containsObject:NSUnderlineStyleAttributeName]);
    if (snapshot)
        printf("text geometry first-line=%lu later-line=%d caret-hit=%lu\n",
               (unsigned long)firstLength, NSMidY(later) < NSMidY(first), (unsigned long)hit);

    CompatibilityTextDelegate *delegate = [CompatibilityTextDelegate new];
    view.delegate = delegate;
    view.string = @"ab";
    view.selectedRange = NSMakeRange(1, 1);
    [input insertText:@"blocked" replacementRange:NSMakeRange(NSNotFound, 0)];
    EXPECT([view.string isEqualToString:@"ab"] && NSEqualRanges(view.selectedRange, NSMakeRange(1, 1)));
    [input setMarkedText:@"海" selectedRange:NSMakeRange(1, 0) replacementRange:NSMakeRange(NSNotFound, 0)];
    EXPECT(view.hasMarkedText && NSEqualRanges(view.markedRange, NSMakeRange(1, 1)));
    [input insertText:@"blocked" replacementRange:NSMakeRange(NSNotFound, 0)];
    EXPECT(view.hasMarkedText && [view.string isEqualToString:@"a海"]);
    [input insertText:@"上海" replacementRange:NSMakeRange(NSNotFound, 0)];
    EXPECT(!view.hasMarkedText && [view.string isEqualToString:@"a上海"]);
    EXPECT(delegate.attempts == 4 && NSEqualRanges(delegate.lastRange, NSMakeRange(1, 1)));
    view.editable = NO;
    [input insertText:@"discard" replacementRange:NSMakeRange(NSNotFound, 0)];
    EXPECT([view.string isEqualToString:@"a上海"] && delegate.attempts == 4);
    if (snapshot)
        printf("text editing text=%s selected=%lu,%lu marked=%d attempts=%lu\n",
               view.string.UTF8String, (unsigned long)view.selectedRange.location,
               (unsigned long)view.selectedRange.length, view.hasMarkedText, (unsigned long)delegate.attempts);
    view.delegate = nil;
    [delegate release];
    [view release];
    [window release];
}

static void checkLayoutGuide(void) {
    NSView *root = [[NSView alloc] initWithFrame:NSMakeRect(0, 0, 300, 200)];
    NSView *child = [[NSView alloc] initWithFrame:NSZeroRect];
    child.translatesAutoresizingMaskIntoConstraints = NO;
    [root addSubview:child];
    NSLayoutGuide *guide = [NSLayoutGuide new];
    [root addLayoutGuide:guide];
    NSLayoutConstraint *left = [guide.leftAnchor constraintEqualToAnchor:root.leftAnchor constant:20];
    [NSLayoutConstraint activateConstraints:@[
        left, [guide.topAnchor constraintEqualToAnchor:root.topAnchor constant:15],
        [guide.widthAnchor constraintEqualToConstant:110], [guide.heightAnchor constraintEqualToConstant:35],
        [child.leftAnchor constraintEqualToAnchor:guide.leftAnchor], [child.topAnchor constraintEqualToAnchor:guide.topAnchor],
        [child.widthAnchor constraintEqualToAnchor:guide.widthAnchor], [child.heightAnchor constraintEqualToAnchor:guide.heightAnchor]
    ]];
    [root layoutSubtreeIfNeeded];
    CHECK(root.subviews.count == 1 && root.layoutGuides.firstObject == guide && guide.owningView == root);
    CHECK(NSEqualRects(guide.frame, NSMakeRect(20, 150, 110, 35)) && NSEqualRects(child.frame, guide.frame));
    left.constant = 30;
    [root layoutSubtreeIfNeeded];
    CHECK(guide.frame.origin.x == 30 && NSEqualRects(child.frame, guide.frame));
    [root removeLayoutGuide:guide];
    CHECK(!guide.owningView && !root.layoutGuides.count && !root.constraints.count && !left.active);
    [guide release];
    [child release];
    [root release];
}

@interface CompatibilityTextLocation : NSObject <NSTextLocation>
@property NSInteger offset;
@end
@implementation CompatibilityTextLocation
- (NSComparisonResult)compare:(id<NSTextLocation>)location {
    NSInteger other = [(CompatibilityTextLocation *)location offset];
    return self.offset < other ? NSOrderedAscending : self.offset > other ? NSOrderedDescending : NSOrderedSame;
}
@end

static CompatibilityTextLocation *textLocation(NSInteger offset) {
    CompatibilityTextLocation *location = [[[CompatibilityTextLocation alloc] init] autorelease];
    location.offset = offset;
    return location;
}

static void checkTextRanges(void) {
    NSTextRange *first = [[[NSTextRange alloc] initWithLocation:textLocation(2) endLocation:textLocation(8)] autorelease];
    NSTextRange *second = [[[NSTextRange alloc] initWithLocation:textLocation(6) endLocation:textLocation(10)] autorelease];
    NSTextRange *empty = [[[NSTextRange alloc] initWithLocation:textLocation(8)] autorelease];
    CHECK(first && second && empty.empty);
    CHECK([first containsLocation:textLocation(2)] && ![first containsLocation:textLocation(8)]);
    CHECK([first intersectsWithTextRange:second] && ![first intersectsWithTextRange:empty]);
    NSTextRange *overlap = [first textRangeByIntersectingWithTextRange:second];
    NSTextRange *joined = [first textRangeByFormingUnionWithTextRange:second];
    CHECK([overlap.location compare:textLocation(6)] == NSOrderedSame);
    CHECK([overlap.endLocation compare:textLocation(8)] == NSOrderedSame);
    CHECK([joined containsRange:first] && [joined containsRange:second]);
    CHECK(![[NSTextRange alloc] initWithLocation:textLocation(9) endLocation:textLocation(3)]);
}

int main(int argc, char **argv) {
    @autoreleasepool {
        snapshot = argc == 2 && strcmp(argv[1], "--snapshot") == 0;
        [NSApplication sharedApplication];
        checkLayout(YES, YES);
        checkLayout(YES, NO);
        checkLayout(NO, YES);
        checkLayout(NO, NO);
        checkEditing();
        if (!snapshot) {
            checkLayoutGuide();
            checkTextRanges();
        }
    }
    if (!snapshot) puts("cocoa-compatibility: split resize and scroll geometry, text input coordinates and edit validation");
    return 0;
}
