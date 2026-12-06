/* SPDX-License-Identifier: MIT */
#import "cocoa_check.h"
#import <AppKit/AppKit.h>
#import <CoreText/CoreText.h>
static void attributeRepair(void) {
    NSMutableAttributedString *plain=[[[NSMutableAttributedString alloc]initWithString:@"plain"]autorelease];
    [plain fixAttributesInRange:NSMakeRange(1,3)];
    CHECK(![plain attribute:NSFontAttributeName atIndex:0 effectiveRange:NULL]);
    NSFont *defaultFont=[plain attribute:NSFontAttributeName atIndex:1 effectiveRange:NULL];
    CHECK([defaultFont isKindOfClass:NSFont.class] && defaultFont.pointSize==12);
    CHECK(![plain attribute:NSFontAttributeName atIndex:4 effectiveRange:NULL]);
    [plain fixFontAttributeInRange:NSMakeRange(plain.length,0)];

    NSFont *latin=[NSFont fontWithName:@"Noto Sans" size:19];
    CHECK(latin);
    NSMutableAttributedString *mixed=[[[NSMutableAttributedString alloc]initWithString:@"A桌\u0301B" attributes:@{NSFontAttributeName:latin,NSForegroundColorAttributeName:NSColor.blueColor}]autorelease];
    [mixed fixFontAttributeInRange:NSMakeRange(0,mixed.length)];
    CHECK([mixed attribute:NSFontAttributeName atIndex:0 effectiveRange:NULL]==latin);
    CHECK([mixed attribute:NSFontAttributeName atIndex:3 effectiveRange:NULL]==latin);
    NSFont *fallback=[mixed attribute:NSFontAttributeName atIndex:1 effectiveRange:NULL];
    CHECK(fallback && fallback.pointSize==19 && ![fallback.fontName isEqual:latin.fontName]);
    CHECK([mixed attribute:NSFontAttributeName atIndex:2 effectiveRange:NULL]==fallback);
    CTFontRef actual=CTFontCreateWithName((CFStringRef)fallback.fontName,19,NULL);
    UniChar c=0x684c;CGGlyph g=0;
    CHECK(CTFontGetGlyphsForCharacters(actual,&c,&g,1) && g);CFRelease(actual);
    CHECK([[mixed attribute:NSForegroundColorAttributeName atIndex:1 effectiveRange:NULL]isEqual:NSColor.blueColor]);
    NSAttributedString *once=[[mixed copy]autorelease];
    [mixed fixFontAttributeInRange:NSMakeRange(0,mixed.length)];
    CHECK([mixed isEqualToAttributedString:once]);

    NSMutableParagraphStyle *right=[[[NSMutableParagraphStyle alloc]init]autorelease];right.alignment=NSTextAlignmentRight;
    NSMutableParagraphStyle *center=[[[NSMutableParagraphStyle alloc]init]autorelease];center.alignment=NSTextAlignmentCenter;
    NSMutableAttributedString *paragraphs=[[[NSMutableAttributedString alloc]initWithString:@"ab\r\ncd\u2028ef\u2029gh" attributes:@{NSParagraphStyleAttributeName:right}]autorelease];
    [paragraphs addAttribute:NSParagraphStyleAttributeName value:center range:NSMakeRange(2,3)];
    [paragraphs fixParagraphStyleAttributeInRange:NSMakeRange(3,2)];
    for(NSUInteger i=0;i<4;i++)CHECK([paragraphs attribute:NSParagraphStyleAttributeName atIndex:i effectiveRange:NULL]==right);
    for(NSUInteger i=4;i<10;i++)CHECK([paragraphs attribute:NSParagraphStyleAttributeName atIndex:i effectiveRange:NULL]==center);
    CHECK([paragraphs attribute:NSParagraphStyleAttributeName atIndex:10 effectiveRange:NULL]==right);
    NSMutableAttributedString *absent=[[[NSMutableAttributedString alloc]initWithString:@"ab"]autorelease];
    [absent addAttribute:NSParagraphStyleAttributeName value:right range:NSMakeRange(1,1)];
    [absent fixParagraphStyleAttributeInRange:NSMakeRange(1,1)];
    CHECK(![absent attribute:NSParagraphStyleAttributeName atIndex:1 effectiveRange:NULL]);

    NSTextAttachment *attachment=[[[NSTextAttachment alloc]initWithData:[NSData data] ofType:@"public.data"]autorelease];
    NSMutableAttributedString *attached=[[[NSMutableAttributedString alloc]initWithString:@"a\ufffcb" attributes:@{NSAttachmentAttributeName:attachment}]autorelease];
    [attached fixAttachmentAttributeInRange:NSMakeRange(1,1)];
    CHECK([attached attribute:NSAttachmentAttributeName atIndex:0 effectiveRange:NULL]==attachment);
    [attached fixAttachmentAttributeInRange:NSMakeRange(0,attached.length)];
    CHECK(![attached attribute:NSAttachmentAttributeName atIndex:0 effectiveRange:NULL]);
    CHECK([attached attribute:NSAttachmentAttributeName atIndex:1 effectiveRange:NULL]==attachment);
    CHECK(![attached attribute:NSAttachmentAttributeName atIndex:2 effectiveRange:NULL]);
    CHECK([attached.string isEqual:@"a\ufffcb"]);
    [attached fixAttributesInRange:NSMakeRange(0,attached.length)];
    NSAttributedString *fixed=[[attached copy]autorelease];
    [attached fixAttributesInRange:NSMakeRange(0,attached.length)];CHECK([attached isEqualToAttributedString:fixed]);
    for(unsigned method=0;method<4;method++) {
        BOOL raised=NO;
        @try {
            NSRange bad=NSMakeRange(attached.length,1);
            if(method==0)[attached fixAttributesInRange:bad];
            if(method==1)[attached fixFontAttributeInRange:bad];
            if(method==2)[attached fixParagraphStyleAttributeInRange:bad];
            if(method==3)[attached fixAttachmentAttributeInRange:bad];
        } @catch(NSException *e) { raised=[e.name isEqual:NSRangeException]; }
        CHECK(raised);
    }
}
int main(void) {
    @autoreleasepool {
        attributeRepair();
        NSString *s = @"ab\r\nc\302\205de\u2028";
        CHECK(NSEqualRanges([s lineRangeForRange:NSMakeRange(3, 0)], NSMakeRange(0, 4)));
        CHECK(NSEqualRanges([s lineRangeForRange:NSMakeRange(3, 2)], NSMakeRange(0, 6)));
        CHECK(NSEqualRanges([s lineRangeForRange:NSMakeRange(s.length, 0)],
                            NSMakeRange(s.length, 0)));
        NSFont *f = [NSFont labelFontOfSize:14];
        NSDictionary *attrs = @{NSFontAttributeName : f};
        NSTextStorage *storage =
            [[[NSTextStorage alloc] initWithString:@"office office\r\n\U0001f642"
                                        attributes:attrs] autorelease];
        NSLayoutManager *manager = [[[NSLayoutManager alloc] init] autorelease];
        CGFloat width = [@"office " sizeWithAttributes:attrs].width + 10.1;
        NSTextContainer *a =
            [[[NSTextContainer alloc] initWithContainerSize:NSMakeSize(width, 200)] autorelease];
        NSTextContainer *b =
            [[[NSTextContainer alloc] initWithContainerSize:NSMakeSize(width, 200)] autorelease];
        a.maximumNumberOfLines = 1;
        [manager addTextContainer:a];
        [manager addTextContainer:b];
        [storage addLayoutManager:manager];
        CHECK(manager.firstUnlaidCharacterIndex == 0 && manager.firstUnlaidGlyphIndex == 0);
        NSRange first = [manager glyphRangeForTextContainer:a],
                second = [manager glyphRangeForTextContainer:b];
        CHECK(first.length && second.location == NSMaxRange(first) &&
              NSMaxRange(second) == manager.numberOfGlyphs);
        CHECK(manager.firstUnlaidCharacterIndex == storage.length);
        CHECK([manager textContainerForGlyphAtIndex:second.location effectiveRange:NULL] == b);
        CHECK([manager characterIndexForGlyphAtIndex:second.location] == 7);
        CHECK([manager glyphIndexForCharacterAtIndex:7] == second.location);
        NSRange effective;
        NSRect r = [manager lineFragmentRectForGlyphAtIndex:0 effectiveRange:&effective];
        CHECK(r.size.width == width && r.size.height > 0 && NSEqualRanges(first, effective));
        CHECK(NSEqualRanges([manager characterRangeForGlyphRange:first actualGlyphRange:NULL],
                            NSMakeRange(0, 7)));
        NSRange last =
            [manager characterRangeForGlyphRange:NSMakeRange(manager.numberOfGlyphs - 1, 1)
                                actualGlyphRange:NULL];
        CHECK(last.length == 2 && NSMaxRange(last) == storage.length);
        a.containerSize = NSMakeSize(400, 200);
        NSRange wide = [manager glyphRangeForTextContainer:a];
        CHECK([manager characterRangeForGlyphRange:wide actualGlyphRange:NULL].length == 15);
        [storage.mutableString setString:@"abc"];
        CHECK(manager.numberOfGlyphs == 3 && [manager glyphRangeForTextContainer:b].length == 0);
        [storage addAttribute:NSFontAttributeName
                        value:[NSFont systemFontOfSize:30]
                        range:NSMakeRange(0, 3)];
        CHECK([manager lineFragmentRectForGlyphAtIndex:0 effectiveRange:NULL].size.height >
              r.size.height);
        [storage removeLayoutManager:manager];
        CHECK(!manager.textStorage && !manager.numberOfGlyphs);
        NSTextView *label = [[[NSTextView alloc] initWithFrame:NSZeroRect] autorelease];
        label.string = @"中文 label";
        CHECK(label.selectionAffinity == NSSelectionAffinityDownstream);
        [label setSelectedRange:NSMakeRange(1, 2) affinity:NSSelectionAffinityUpstream stillSelecting:YES];
        CHECK(label.selectionAffinity == NSSelectionAffinityUpstream);
        CHECK(NSEqualRanges([label.selectedRanges.firstObject rangeValue], NSMakeRange(1, 2)));
        label.selectedRange = NSMakeRange(2, 0);
        CHECK(label.selectionAffinity == NSSelectionAffinityDownstream);
        label.textContainerInset = NSMakeSize(6, 3);
        CHECK(NSEqualPoints(label.textContainerOrigin, NSMakePoint(6, 3)));
        CHECK([label characterIndexForInsertionAtPoint:label.textContainerOrigin] == 0);
        label.textContainer.heightTracksTextView = YES;
        [label setFrameSize:NSMakeSize(160, 0)];
        [label.layoutManager ensureLayoutForTextContainer:label.textContainer];
        CHECK(NSHeight([label.layoutManager usedRectForTextContainer:label.textContainer]) > 0);
        NSTextStorage *original = label.textStorage;
        NSLayoutManager *replacement = [[[NSLayoutManager alloc] init] autorelease];
        [label.textContainer replaceLayoutManager:replacement];
        CHECK(label.layoutManager == replacement && replacement.textStorage == original);
        CHECK(original.layoutManagers.count == 1 && replacement.textContainers.firstObject == label.textContainer);
        NSTextContainer *container = [[[NSTextContainer alloc] init] autorelease];
        [label replaceTextContainer:container];
        CHECK(container.textView == label && container.layoutManager == replacement);
        CHECK(replacement.textContainers.count == 1 && [label.string isEqual:@"中文 label"]);
        NSMutableParagraphStyle *style =
            [[NSParagraphStyle.defaultParagraphStyle mutableCopy] autorelease];
        style.alignment = NSTextAlignmentRight;
        NSParagraphStyle *copy = [[style copy] autorelease];
        style.alignment = NSTextAlignmentCenter;
        CHECK(copy.alignment == NSTextAlignmentRight);
    }
    puts("text:wrap glyph mapping containers edits and paragraph alignment");
    return 0;
}
