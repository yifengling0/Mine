/* SPDX-License-Identifier: MIT */
#import <AppKit/AppKit.h>
#include <stdio.h>
#include <stdlib.h>

#define CHECK(condition) do { \
    if (!(condition)) { \
        fprintf(stderr, "TextKit line %d: %s\n", __LINE__, #condition); \
        exit(1); \
    } \
} while (0)

static NSAttributedString *text(NSString *value) {
    return [[[NSAttributedString alloc] initWithString:value
        attributes:@{NSFontAttributeName: [NSFont systemFontOfSize:14]}] autorelease];
}

@interface TextViewportProbe : NSObject <NSTextViewportLayoutControllerDelegate>
@property CGRect bounds;
@property NSUInteger fragments, willLayout, didLayout;
@end

static void renderingAttributes(NSTextContentStorage *storage, NSTextLayoutManager *manager) {
    NSMutableAttributedString *source = [[text(@"link rest") mutableCopy] autorelease];
    [source addAttribute:NSLinkAttributeName value:@"https://example.org" range:NSMakeRange(0, 4)];
    [source addAttribute:NSForegroundColorAttributeName value:NSColor.redColor range:NSMakeRange(0, source.length)];
    storage.attributedString = source;
    id<NSTextLocation> start = storage.documentRange.location;
    id<NSTextLocation> rest = [storage locationFromLocation:start withOffset:5];
    NSTextRange *tail = [[[NSTextRange alloc] initWithLocation:rest endLocation:storage.documentRange.endLocation] autorelease];
    NSTextRange *link = [[[NSTextRange alloc] initWithLocation:start
        endLocation:[storage locationFromLocation:start withOffset:4]] autorelease];
    [manager setRenderingAttributes:@{NSForegroundColorAttributeName: NSColor.greenColor} forTextRange:link];
    [manager addRenderingAttribute:NSForegroundColorAttributeName value:nil forTextRange:tail];
    __block NSUInteger overlapCount = 0;
    [manager enumerateRenderingAttributesFromLocation:storage.documentRange.endLocation reverse:YES
        usingBlock:^BOOL(NSTextLayoutManager *sender, NSDictionary *attributes, NSTextRange *range) {
            CHECK(sender == manager);
            CHECK(overlapCount ? [range isEqualToTextRange:link] : [range isEqualToTextRange:tail]);
            CHECK([attributes[NSForegroundColorAttributeName]
                isEqual:(overlapCount ? (id)NSColor.greenColor : NSNull.null)]);
            ++overlapCount;
            return YES;
        }];
    CHECK(overlapCount == 2);
    NSTextLayoutFragment *fragment = [manager textLayoutFragmentForLocation:start];
    NSAttributedString *display = [(NSTextLineFragment *)fragment.textLineFragments.firstObject attributedString];
    CHECK([[display attribute:NSForegroundColorAttributeName atIndex:0 effectiveRange:NULL] isEqual:NSColor.linkColor]);
    CHECK([display attribute:NSForegroundColorAttributeName atIndex:6 effectiveRange:NULL] == nil);
    CHECK([[storage.attributedString attribute:NSForegroundColorAttributeName atIndex:6 effectiveRange:NULL] isEqual:NSColor.redColor]);
    [manager removeRenderingAttribute:NSForegroundColorAttributeName forTextRange:tail];
    CHECK([manager textLayoutFragmentForLocation:start]);

    __block NSUInteger calls = 0;
    manager.renderingAttributesValidator = ^(NSTextLayoutManager *sender, NSTextLayoutFragment *candidate) {
        ++calls;
        [sender addRenderingAttribute:NSFontAttributeName value:[NSFont systemFontOfSize:23]
                         forTextRange:candidate.rangeInElement];
    };
    fragment = [manager textLayoutFragmentForLocation:start];
    NSFont *large = [[(NSTextLineFragment *)fragment.textLineFragments.firstObject attributedString]
        attribute:NSFontAttributeName atIndex:0 effectiveRange:NULL];
    CHECK(large.pointSize == 23);
    CHECK([manager textLayoutFragmentForLocation:start] && calls == 1);
    [manager invalidateRenderingAttributesForTextRange:link];
    CHECK([manager textLayoutFragmentForLocation:start] && calls == 2);
    manager.renderingAttributesValidator = nil;
}

static void selectionNavigation(NSTextContentStorage *storage, NSTextLayoutManager *manager) {
    storage.attributedString = text(@"a\u0301 beta\nline two");
    manager.textContainer.containerSize = NSMakeSize(300, 1000);
    id<NSTextLocation> start = storage.documentRange.location;
    NSTextSelectionNavigation *navigation = manager.textSelectionNavigation;
    CHECK(navigation.textSelectionDataSource == manager);
    NSTextSelection *insertion = [[[NSTextSelection alloc] initWithLocation:start
        affinity:NSTextSelectionAffinityDownstream] autorelease];
    NSTextSelection *next = [navigation destinationSelectionForTextSelection:insertion
        direction:NSTextSelectionNavigationDirectionForward destination:NSTextSelectionNavigationDestinationCharacter
        extending:NO confined:NO];
    CHECK(next.textRanges.firstObject.empty && [manager offsetFromLocation:start toLocation:next.textRanges.firstObject.location] == 2);
    NSTextSelection *extension = [navigation destinationSelectionForTextSelection:next
        direction:NSTextSelectionNavigationDirectionForward destination:NSTextSelectionNavigationDestinationWord
        extending:YES confined:NO];
    NSTextRange *range = extension.textRanges.firstObject;
    CHECK([manager offsetFromLocation:start toLocation:range.location] == 2);
    CHECK([manager offsetFromLocation:start toLocation:range.endLocation] == 7);
    CHECK([navigation deletionRangesForTextSelection:extension direction:NSTextSelectionNavigationDirectionBackward
        destination:NSTextSelectionNavigationDestinationCharacter allowsDecomposition:NO].firstObject == range);
    manager.textSelections = @[extension];
    CHECK(manager.textSelections.firstObject == extension);

    id<NSTextLocation> overlapStart = [manager locationFromLocation:start withOffset:5];
    id<NSTextLocation> overlapEnd = [manager locationFromLocation:start withOffset:8];
    NSTextRange *overlap = [[[NSTextRange alloc] initWithLocation:overlapStart endLocation:overlapEnd] autorelease];
    NSTextSelection *normalized = [extension textSelectionWithTextRanges:@[overlap, range]];
    CHECK(normalized.textRanges.count == 1);
    CHECK([normalized.textRanges.firstObject.location compare:range.location] == NSOrderedSame);
    CHECK([normalized.textRanges.firstObject.endLocation compare:overlapEnd] == NSOrderedSame);
    normalized.anchorPositionOffset = 17;
    normalized.secondarySelectionLocation = overlapStart;
    NSError *error = nil;
    NSData *archive = [NSKeyedArchiver archivedDataWithRootObject:normalized requiringSecureCoding:YES error:&error];
    CHECK(archive && !error);
    NSTextSelection *decoded = [NSKeyedUnarchiver unarchivedObjectOfClass:NSTextSelection.class fromData:archive error:&error];
    CHECK(decoded && !error && !decoded.logical && decoded.anchorPositionOffset == 17);
    CHECK([decoded.textRanges.firstObject isEqualToTextRange:normalized.textRanges.firstObject]);
    CHECK([manager offsetFromLocation:start toLocation:decoded.secondarySelectionLocation] == 5);

    NSTextLayoutFragment *first = [manager textLayoutFragmentForLocation:start];
    CGPoint point = CGPointMake(CGRectGetMinX(first.layoutFragmentFrame) + 24,
                                 CGRectGetMinY(first.layoutFragmentFrame) + 3);
    NSTextSelection *hit = [navigation textSelectionForSelectionGranularity:NSTextSelectionGranularityLine
        enclosingPoint:point inContainerAtLocation:start];
    CHECK(hit && [manager offsetFromLocation:start toLocation:hit.textRanges.firstObject.endLocation] == 8);
    CGRect bounds = CGRectMake(0, 0, 300, 120);
    NSArray *anchors = [navigation textSelectionsInteractingAtPoint:point inContainerAtLocation:start
        anchors:@[] modifiers:0 selecting:NO bounds:bounds];
    NSTextLayoutFragment *second = [manager textLayoutFragmentForLocation:overlapEnd];
    CGPoint drag = CGPointMake(point.x + 24, CGRectGetMinY(second.layoutFragmentFrame) + 3);
    NSArray *block = [navigation textSelectionsInteractingAtPoint:drag inContainerAtLocation:start
        anchors:anchors modifiers:NSTextSelectionNavigationModifierMultiple selecting:YES bounds:bounds];
    CHECK(block.count == 2 && [block.firstObject isTransient] && [block.lastObject isTransient]);
    navigation.allowsNonContiguousRanges = YES;
    block = [navigation textSelectionsInteractingAtPoint:drag inContainerAtLocation:start
        anchors:anchors modifiers:NSTextSelectionNavigationModifierVisual selecting:YES bounds:bounds];
    CHECK(block.count == 1 && [(NSTextSelection *)block.firstObject textRanges].count == 2);
}
@implementation TextViewportProbe
- (CGRect)viewportBoundsForTextViewportLayoutController:(NSTextViewportLayoutController *)controller {
    return self.bounds;
}
- (void)textViewportLayoutController:(NSTextViewportLayoutController *)controller
    configureRenderingSurfaceForTextLayoutFragment:(NSTextLayoutFragment *)fragment {
    CHECK(CGRectIntersectsRect(fragment.layoutFragmentFrame, self.bounds));
    ++_fragments;
}
- (void)textViewportLayoutControllerWillLayout:(NSTextViewportLayoutController *)controller { ++_willLayout; }
- (void)textViewportLayoutControllerDidLayout:(NSTextViewportLayoutController *)controller { ++_didLayout; }
@end

int main(void) {
    @autoreleasepool {
        [NSApplication sharedApplication];
        NSTextContentStorage *storage = [[NSTextContentStorage new] autorelease];
        NSTextLayoutManager *manager = [[NSTextLayoutManager new] autorelease];
        NSTextContainer *container = [[[NSTextContainer alloc] initWithSize:NSMakeSize(94, 1000)] autorelease];
        storage.attributedString = text(@"Alpha beta gamma delta\r\nsecond line\u2028same paragraph\nend");
        [storage addTextLayoutManager:manager];
        manager.textContainer = container;
        storage.primaryTextLayoutManager = manager;
        CHECK(manager.textContentManager == storage);
        CHECK(container.textLayoutManager == manager && !container.layoutManager);
        CHECK(storage.primaryTextLayoutManager == manager);
        CHECK(storage.textStorage.textStorageObserver == storage);

        NSArray *elements = [storage textElementsForRange:storage.documentRange];
        CHECK(elements.count == 3);
        NSTextParagraph *first = elements.firstObject;
        CHECK([first.attributedString.string isEqualToString:@"Alpha beta gamma delta\r\n"]);
        NSInteger separated = [storage offsetFromLocation:first.paragraphSeparatorRange.location
            toLocation:first.paragraphSeparatorRange.endLocation];
        CHECK(separated == 2);
        id<NSTextLocation> origin = storage.documentRange.location;
        CHECK([storage locationFromLocation:origin withOffset:-1] == nil);
        CHECK([storage offsetFromLocation:origin toLocation:storage.documentRange.endLocation] ==
              (NSInteger)storage.attributedString.length);
        __block NSUInteger count = 0;
        [storage enumerateTextElementsFromLocation:nil options:NSTextContentManagerEnumerationOptionsReverse
            usingBlock:^BOOL(NSTextElement *element) {
                ++count;
                CHECK([[[(NSTextParagraph *)element attributedString] string] isEqualToString:@"end"]);
                return NO;
            }];
        CHECK(count == 1);

        CGRect initial = manager.usageBoundsForTextContainer;
        CHECK(!CGRectIsEmpty(initial));
        NSTextLayoutFragment *firstLayout = [manager textLayoutFragmentForLocation:origin];
        CHECK(firstLayout.state == NSTextLayoutFragmentStateLayoutAvailable);
        CHECK(firstLayout.textLineFragments.count >= 2);
        NSTextLineFragment *line = firstLayout.textLineFragments.firstObject;
        CHECK(line.typographicBounds.size.height > 0 && line.typographicBounds.size.width > 0);
        CGPoint firstCharacter = [line locationForCharacterAtIndex:line.characterRange.location];
        CHECK([line characterIndexForPoint:firstCharacter] == (NSInteger)line.characterRange.location);
        CHECK([firstLayout textLineFragmentForVerticalOffset:CGRectGetMidY(line.typographicBounds)
                                         requiresExactMatch:YES] == line);
        CHECK([firstLayout textLineFragmentForTextLocation:origin isUpstreamAffinity:NO] == line);

        TextViewportProbe *delegate = [[TextViewportProbe new] autorelease];
        NSTextViewportLayoutController *viewport = manager.textViewportLayoutController;
        viewport.delegate = delegate;
        NSTextParagraph *last = elements.lastObject;
        NSTextLayoutFragment *lastLayout = [manager textLayoutFragmentForLocation:last.elementRange.location];
        CHECK(lastLayout.layoutFragmentFrame.origin.y > firstLayout.layoutFragmentFrame.origin.y);
        delegate.bounds = lastLayout.layoutFragmentFrame;
        [viewport layoutViewport];
        CHECK(viewport.textLayoutManager == manager && delegate.fragments == 1);
        CHECK(delegate.willLayout == 1 && delegate.didLayout == 1);
        CHECK([viewport.viewportRange isEqualToTextRange:last.elementRange]);
        CHECK([viewport relocateViewportToTextLocation:origin] == CGRectGetMinY(firstLayout.layoutFragmentFrame));
        [viewport adjustViewportByVerticalOffset:5];
        CHECK(CGRectGetMinY(viewport.viewportBounds) == CGRectGetMinY(firstLayout.layoutFragmentFrame) + 5);

        [storage performEditingTransactionUsingBlock:^{
            CHECK(storage.hasEditingTransaction);
            [storage performEditingTransactionUsingBlock:^{ CHECK(storage.hasEditingTransaction); }];
            CHECK(storage.hasEditingTransaction);
        }];
        CHECK(!storage.hasEditingTransaction);
        [manager replaceContentsInRange:storage.documentRange withAttributedString:text(@"short")];
        CHECK([storage.attributedString.string isEqualToString:@"short"]);
        CHECK(manager.usageBoundsForTextContainer.size.height < initial.size.height);
        [storage.textStorage replaceCharactersInRange:NSMakeRange(0, 5) withString:@"line one\nline two"];
        CHECK([storage textElementsForRange:storage.documentRange].count == 2);
        renderingAttributes(storage, manager);
        selectionNavigation(storage, manager);

        NSTextContentStorage *other = [[NSTextContentStorage new] autorelease];
        [other addTextLayoutManager:manager];
        CHECK(storage.textLayoutManagers.count == 0 && storage.primaryTextLayoutManager == nil);
        CHECK(manager.textContentManager == other);
        [other removeTextLayoutManager:manager];
        CHECK(manager.textContentManager == nil);

        NSTextView *view = [NSTextView textViewUsingTextLayoutManager:YES];
        view.frame = NSMakeRect(0, 0, 180, 90);
        view.string = @"shared text";
        CHECK([view.textContentStorage.attributedString.string isEqualToString:@"shared text"]);
        CHECK(view.textLayoutManager.usageBoundsForTextContainer.size.height > 0);
        [view setSelectedRange:NSMakeRange(1, 3) affinity:NSSelectionAffinityUpstream stillSelecting:NO];
        NSTextSelection *viewSelection = view.textLayoutManager.textSelections.firstObject;
        CHECK(viewSelection.affinity == NSTextSelectionAffinityUpstream);
        CHECK([view.textLayoutManager offsetFromLocation:viewSelection.textRanges.firstObject.location
                                             toLocation:viewSelection.textRanges.firstObject.endLocation] == 3);
        id<NSTextLocation> beginning = view.textLayoutManager.documentRange.location;
        view.textLayoutManager.textSelections = @[[[[NSTextSelection alloc] initWithLocation:beginning
            affinity:NSTextSelectionAffinityDownstream] autorelease]];
        CHECK(NSEqualRanges(view.selectedRange, NSMakeRange(0, 0)));
        [view.textLayoutManager replaceContentsInRange:view.textContentStorage.documentRange
                                   withAttributedString:text(@"replacement")];
        CHECK([view.string isEqualToString:@"replacement"]);
        CHECK(view.layoutManager == view.textContainer.layoutManager);
        CHECK(view.textLayoutManager == nil && [view.string isEqualToString:@"replacement"]);
        view.string = @"legacy edit";
        CHECK(view.layoutManager.numberOfGlyphs > 0);
        puts("TextKit content, layout and edits passed");
    }
    return 0;
}
