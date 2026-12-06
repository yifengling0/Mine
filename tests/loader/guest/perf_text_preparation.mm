/* SPDX-License-Identifier: MIT -- isolated text-preparation contracts and short probes. */
#import "cocoa_check.h"
#import <AppKit/AppKit.h>
#import <CoreText/CoreText.h>
#import <objc/runtime.h>
#include <mine/font_abi.h>
#include <algorithm>
#include <cmath>
#include <cstdio>
#include <cstdlib>
#include <cstring>
#include <vector>

@interface NSFont (TextPreparationProbe)
+ (NSFont *)mineFont:(NSString *)family size:(CGFloat)size bold:(BOOL)bold fallback:(BOOL)fallback;
- (uint64_t)mineFace;
@end
@interface NSPopUpButtonCell (TextPreparationProbe)
- (NSSize)mineAlignmentSize;
@end
@interface TextPreparationFont : NSFont @end
@implementation TextPreparationFont @end
@interface TextPreparationAttachmentCell : NSTextAttachmentCell @end
@implementation TextPreparationAttachmentCell
- (NSSize)cellSize { return NSMakeSize(21, 42); }
- (NSPoint)cellBaselineOffset { return NSMakePoint(0, -6); }
@end

static uint64_t fingerprint = UINT64_C(1469598103934665603);
static void record(NSUInteger value) { fingerprint = (fingerprint ^ value) * UINT64_C(1099511628211); }
static NSArray *languages;
static NSArray *preferredLanguages(id self, SEL command) { return languages; }
static bool near(double a, double b) { return std::abs(a - b) < 1e-8; }
static NSMutableString *repeated(NSString *part, NSUInteger times) {
    NSMutableString *text = [NSMutableString string];
    for (NSUInteger i = 0; i < times; ++i) [text appendString:part];
    return text;
}
static NSFont *latinFont(void) {
    NSFont *font = [NSFont fontWithName:@"Noto Sans" size:13];
    CHECK(font);
    return font;
}
static void fontContracts(void) {
    NSFont *font = latinFont();
    CHECK(font == [NSFont fontWithName:@"Noto Sans" size:13]);
    NSFont *differentSize = [NSFont fontWithName:@"Noto Sans" size:13.25];
    CHECK(differentSize != font && differentSize.pointSize == 13.25);
    NSFont *fallback = [NSFont mineFont:@"Noto Sans" size:13 bold:NO fallback:YES];
    NSFont *bold = [NSFont mineFont:@"Noto Sans" size:13 bold:YES fallback:NO];
    CHECK(fallback && bold && fallback != font && bold != font && fallback != bold);
    CHECK(fallback == [NSFont mineFont:@"Noto Sans" size:13 bold:NO fallback:YES]);
    CHECK(bold == [NSFont mineFont:@"Noto Sans" size:13 bold:YES fallback:NO]);
    NSFont *subclass = [TextPreparationFont fontWithName:@"Noto Sans" size:13];
    CHECK([subclass isKindOfClass:TextPreparationFont.class] && subclass != font);
    CHECK(subclass == [TextPreparationFont fontWithName:@"Noto Sans" size:13]);
    CHECK(![NSFont fontWithName:nil size:13]);
    CHECK(![NSFont systemFontOfSize:NAN] && ![NSFont systemFontOfSize:13 weight:INFINITY]);
    CHECK([NSFont systemFontOfSize:0] == [NSFont systemFontOfSize:NSFont.systemFontSize]);
    CHECK([NSFont systemFontOfSize:13 weight:0.] == [NSFont systemFontOfSize:13 weight:-0.]);
    CHECK([NSFont systemFontOfSize:13 weight:0.] != [NSFont systemFontOfSize:13 weight:NSFontWeightBold]);
    CHECK([NSFont systemFontOfSize:13 weight:0.] != [NSFont systemFontOfSize:13.25 weight:0.]);
    CHECK([TextPreparationFont systemFontOfSize:13] != [NSFont systemFontOfSize:13]);

    Method method = class_getClassMethod(NSLocale.class, @selector(preferredLanguages));
    IMP original = method_setImplementation(method, (IMP)preferredLanguages);
    @try {
        languages = @[@"en-US"];
        NSFont *english = [NSFont systemFontOfSize:17.125 weight:.23];
        languages = @[@"ja-JP"];
        NSFont *japanese = [NSFont systemFontOfSize:17.125 weight:.23];
        CHECK(english && japanese && english != japanese);
        CHECK(japanese == [NSFont systemFontOfSize:17.125 weight:.23]);
        languages = @[@"en-US"];
        CHECK(english == [NSFont systemFontOfSize:17.125 weight:.23]);
    } @finally {
        method_setImplementation(method, original);
        languages = nil;
    }

    // Descriptor routes remain distinct from the two request caches, including
    // their features, symbolic traits and nonidentity text transforms.
    NSFontDescriptor *descriptor = font.fontDescriptor;
    NSDictionary *feature = @{NSFontFeatureTypeIdentifierKey:@6, NSFontFeatureSelectorIdentifierKey:@0};
    NSFont *tabular = [NSFont fontWithDescriptor:[descriptor fontDescriptorByAddingAttributes:
        @{NSFontFeatureSettingsAttribute:@[feature]}] size:13];
    CHECK(tabular && tabular != font);
    CHECK([[tabular.fontDescriptor.fontAttributes objectForKey:NSFontFeatureSettingsAttribute] isEqual:@[feature]]);
    NSAffineTransform *transform = [NSAffineTransform transform];
    transform.transformStruct = (NSAffineTransformStruct){1.5, 0, 0, 1, 0, 0};
    NSFont *scaled = [NSFont fontWithDescriptor:descriptor textTransform:transform];
    CHECK(scaled && scaled != font);
    CHECK(near([@"office" sizeWithAttributes:@{NSFontAttributeName:scaled}].width,
               1.5 * [@"office" sizeWithAttributes:@{NSFontAttributeName:font}].width));
    NSFont *italic = [NSFont fontWithDescriptor:[descriptor fontDescriptorWithSymbolicTraits:NSItalicFontMask] size:13];
    CHECK(italic && (italic.fontDescriptor.symbolicTraits & NSItalicFontMask));

    // Multiple warm keys must retain their own owners on either architecture.
    std::vector<NSFont *> fonts;
    for (NSUInteger i = 0; i < 64; ++i) fonts.push_back([NSFont systemFontOfSize:8 + i * .125 weight:0]);
    for (NSUInteger i = 0; i < fonts.size(); ++i) {
        CHECK(fonts[i] && fonts[i] == [NSFont systemFontOfSize:8 + i * .125 weight:0]);
        record((NSUInteger)(fonts[i].pointSize * 8));
    }
}
static CGFloat popupWidth(NSPopUpButtonCell *cell) {
    NSDictionary *attributes = @{NSFontAttributeName:cell.font};
    CGFloat width = cell.usesItemFromMenu ? 0 : [cell.title sizeWithAttributes:attributes].width;
    for (NSMenuItem *item in cell.itemArray)
        width = std::max(width, [item.title sizeWithAttributes:attributes].width);
    static const CGFloat padding[] = {34, 26, 22, 42};
    return ceil(width + padding[cell.controlSize] - (cell.arrowPosition == NSPopUpNoArrow ? 13 : 0));
}
static void popupContracts(void) {
    NSPopUpButtonCell *cell = [[[NSPopUpButtonCell alloc] initTextCell:@"A" pullsDown:NO] autorelease];
    cell.font = latinFont();
    [cell addItemsWithTitles:@[@"office", @"Camera: 桌面 e\u0301", @"short", @""]];
    NSMenuItem *caption = [[[NSMenuItem alloc] initWithTitle:@"Independent caption longer than any choice"
                                                    action:NULL keyEquivalent:@""] autorelease];
    cell.usesItemFromMenu = NO;
    cell.menuItem = caption;
    for (NSUInteger size = 0; size < 4; ++size) {
        cell.controlSize = (NSControlSize)size;
        for (NSUInteger arrow = 0; arrow < 3; ++arrow) {
            cell.arrowPosition = (NSPopUpArrowPosition)arrow;
            CHECK(cell.mineAlignmentSize.width == popupWidth(cell));
            [cell selectItemAtIndex:2];
            CHECK([cell.title isEqual:caption.title]);
            CHECK(cell.mineAlignmentSize.width == popupWidth(cell));
            record((NSUInteger)cell.mineAlignmentSize.width);
        }
    }
    caption.title = @"Live caption mutation is still included in the next sizing operation";
    CHECK(cell.mineAlignmentSize.width == popupWidth(cell));
    [cell itemAtIndex:1].title = @"A menu title may also mutate between calls without any cache invalidation";
    CHECK(cell.mineAlignmentSize.width == popupWidth(cell));
    cell.usesItemFromMenu = YES;
    CHECK(cell.mineAlignmentSize.width == popupWidth(cell));
    [cell removeAllItems];
    CHECK(cell.mineAlignmentSize.width == popupWidth(cell));
}
static std::vector<mine_glyph> twoPassShape(NSFont *font, NSString *text) {
    std::vector<unichar> units(text.length);
    [text getCharacters:units.data()];
    int count = mine_font_shape(font.mineFace, units.data(), (uint32_t)units.size(), nullptr, 0, nullptr);
    CHECK(count > 0);
    std::vector<mine_glyph> glyphs(count);
    CHECK(mine_font_shape(font.mineFace, units.data(), (uint32_t)units.size(), glyphs.data(), count, nullptr) == count);
    std::stable_sort(glyphs.begin(), glyphs.end(), [](const auto &a, const auto &b) { return a.cluster < b.cluster; });
    return glyphs;
}
static NSLayoutManager *managerFor(NSTextStorage *storage, NSTextContainer **out) {
    NSLayoutManager *manager = [[[NSLayoutManager alloc] init] autorelease];
    NSTextContainer *container = [[[NSTextContainer alloc] initWithContainerSize:NSMakeSize(138, 100000)] autorelease];
    [manager addTextContainer:container];
    [storage addLayoutManager:manager];
    if (out) *out = container;
    return manager;
}
static void runContract(NSFont *font, NSString *text, bool overflow) {
    auto glyphs = twoPassShape(font, text);
    if (overflow) CHECK(glyphs.size() > 64);
    NSTextStorage *storage = [[[NSTextStorage alloc] initWithString:text attributes:@{NSFontAttributeName:font}] autorelease];
    NSTextContainer *container = nil;
    NSLayoutManager *manager = managerFor(storage, &container);
    CHECK(manager.numberOfGlyphs == glyphs.size());
    for (NSUInteger g = 0; g < glyphs.size();) {
        NSUInteger next = g + 1;
        while (next < glyphs.size() && glyphs[next].cluster == glyphs[g].cluster) ++next;
        NSUInteger end = next < glyphs.size() ? glyphs[next].cluster : text.length;
        for (NSUInteger j = g; j < next; ++j) {
            NSRange actual;
            NSRange chars = [manager characterRangeForGlyphRange:NSMakeRange(j, 1) actualGlyphRange:&actual];
            CHECK(NSEqualRanges(chars, NSMakeRange(glyphs[g].cluster, end - glyphs[g].cluster)));
            CHECK(NSEqualRanges(actual, NSMakeRange(g, next - g)));
            record(chars.location); record(chars.length);
        }
        g = next;
    }
    for (NSUInteger pass = 0; pass < 2; ++pass) {
        container.containerSize = NSMakeSize(pass ? 400 : 96, 100000);
        CHECK([manager glyphRangeForTextContainer:container].length == glyphs.size());
        for (NSUInteger g = 0; g < glyphs.size();) {
            NSRange effective;
            NSRect rect = [manager lineFragmentRectForGlyphAtIndex:g effectiveRange:&effective];
            CHECK(effective.length && effective.location <= g && NSMaxRange(effective) > g && rect.size.height > 0);
            record(effective.location); record(effective.length); record((NSUInteger)rect.size.height);
            g = NSMaxRange(effective);
        }
    }
}
static void layoutContracts(void) {
    NSFont *font = latinFont();
    for (NSString *text in @[@"office efficient ffi", @"e\u0301 A\U0001f642 桌面", @"אבג שלום", @"سلام العربية", repeated(@"x", 64)])
        runContract(font, text, false);
    runContract(font, repeated(@"x", 65), true);
    runContract(font, repeated(@"office 0123456789 ", 12), true);
    // A small UTF-16 input may expand into more glyphs; capacity is based on
    // the returned glyph count, never on a guessed character/glyph ratio.
    runContract(font, repeated(@"\u0344", 40), false);

    NSGlyphInfo *replacement = [NSGlyphInfo glyphInfoWithGlyphName:@"A" forFont:font baseString:@"office"];
    CHECK(replacement);
    NSTextStorage *storage = [[[NSTextStorage alloc] initWithString:@"officeZ" attributes:
        @{NSFontAttributeName:font, NSGlyphInfoAttributeName:replacement, NSLigatureAttributeName:@0, NSKernAttributeName:@2}] autorelease];
    NSTextContainer *container;
    NSLayoutManager *manager = managerFor(storage, &container);
    CHECK(NSIsEmptyRect([manager usedRectForTextContainer:container]));
    [manager ensureLayoutForTextContainer:container];
    NSRect used = [manager usedRectForTextContainer:container];
    CHECK(!NSIsEmptyRect(used) && NSWidth(used) < container.size.width);
    CHECK(manager.numberOfGlyphs == 2);
    CHECK(NSEqualRanges([manager characterRangeForGlyphRange:NSMakeRange(0, 1) actualGlyphRange:NULL], NSMakeRange(0, 6)));
    CHECK(NSEqualRanges([manager characterRangeForGlyphRange:NSMakeRange(1, 1) actualGlyphRange:NULL], NSMakeRange(6, 1)));
    NSRange actual;
    NSRange glyphs = [manager glyphRangeForCharacterRange:NSMakeRange(2, 1)
                                   actualCharacterRange:&actual];
    CHECK(NSEqualRanges(glyphs, NSMakeRange(0, 1)));
    CHECK(NSEqualRanges(actual, NSMakeRange(0, 6)));
    CHECK(NSEqualRanges([manager glyphRangeForCharacterRange:NSMakeRange(3, 0)
                                       actualCharacterRange:&actual], NSMakeRange(1, 0)));
    CHECK(NSEqualRanges(actual, NSMakeRange(3, 0)));
    CHECK(NSEqualRanges([manager glyphRangeForCharacterRange:NSMakeRange(7, 0)
                                       actualCharacterRange:NULL], NSMakeRange(2, 0)));
    NSRect firstBounds = [manager boundingRectForGlyphRange:glyphs inTextContainer:container];
    NSRect lastBounds = [manager boundingRectForGlyphRange:NSMakeRange(1, 1)
                                          inTextContainer:container];
    CHECK(NSWidth(firstBounds) > 0 && NSWidth(lastBounds) > 0 &&
          NSMaxX(firstBounds) == NSMinX(lastBounds));
    CHECK(NSIsEmptyRect([manager boundingRectForGlyphRange:NSMakeRange(2, 0)
                                           inTextContainer:container]));
    container.size = NSMakeSize(12, 520);
    CHECK(NSEqualSizes(container.containerSize, NSMakeSize(12, 520)));
    [manager ensureLayoutForTextContainer:container];
    CHECK(NSHeight([manager usedRectForTextContainer:container]) > NSHeight(used));
    CHECK(NSMinY([manager boundingRectForGlyphRange:NSMakeRange(1, 1)
                                    inTextContainer:container]) > NSMinY(firstBounds));
    [storage removeAttribute:NSGlyphInfoAttributeName range:NSMakeRange(0, storage.length)];
    CHECK(manager.numberOfGlyphs == twoPassShape(font, storage.string).size());

    NSTextAttachment *attachment = [[[NSTextAttachment alloc] initWithData:[NSData data] ofType:@"public.data"] autorelease];
    attachment.attachmentCell = [[[TextPreparationAttachmentCell alloc] init] autorelease];
    attachment.lineLayoutPadding = 3;
    [storage setAttributedString:[[[NSAttributedString alloc] initWithString:@"A\ufffcB" attributes:@{NSFontAttributeName:font}] autorelease]];
    [storage addAttribute:NSAttachmentAttributeName value:attachment range:NSMakeRange(1, 1)];
    CHECK(manager.numberOfGlyphs == 3);
    CHECK(NSEqualRanges([manager characterRangeForGlyphRange:NSMakeRange(1, 1) actualGlyphRange:NULL], NSMakeRange(1, 1)));
    CHECK([manager lineFragmentRectForGlyphAtIndex:1 effectiveRange:NULL].size.height == 42);
    [storage.mutableString setString:@"edited"];
    CHECK(manager.numberOfGlyphs == twoPassShape(font, storage.string).size());

    NSTextStorage *breaks = [[[NSTextStorage alloc] initWithString:@"ab\r\ncd\u2028ef\u2029g" attributes:@{NSFontAttributeName:font}] autorelease];
    NSLayoutManager *breakManager = managerFor(breaks, nullptr);
    CHECK(NSEqualRanges([breakManager characterRangeForGlyphRange:NSMakeRange(2, 1) actualGlyphRange:NULL], NSMakeRange(2, 2)));
    record(breakManager.numberOfGlyphs);
    CHECK(!managerFor([[[NSTextStorage alloc] initWithString:@""] autorelease], nullptr).numberOfGlyphs);
}
static void measurementContracts(void) {
    NSFont *font = latinFont();
    NSAttributedString *text = [[[NSAttributedString alloc] initWithString:@"office e\u0301 桌面" attributes:
        @{NSFontAttributeName:font, NSLigatureAttributeName:@0, NSKernAttributeName:@1.25}] autorelease];
    NSSize size = text.size;
    for (NSUInteger i = 0; i < 4; ++i) CHECK(NSEqualSizes(size, text.size));
    NSDictionary *plain = @{NSFontAttributeName:font, NSLigatureAttributeName:@0};
    CHECK(([@"office" sizeWithAttributes:@{NSFontAttributeName:font, NSLigatureAttributeName:@0, NSKernAttributeName:@1.25}].width >
           [@"office" sizeWithAttributes:plain].width));
    BOOL raised = NO;
    @try { [@"text" sizeWithAttributes:@{NSFontAttributeName:font, NSLigatureAttributeName:@3}]; }
    @catch (NSException *exception) { raised = [exception.name isEqual:NSInvalidArgumentException]; }
    CHECK(raised);
    record((NSUInteger)(size.width * 1024)); record((NSUInteger)size.height);
}

static double now(void) { return [NSDate timeIntervalSinceReferenceDate]; }
static void emit(const char *mode, NSUInteger rounds, NSUInteger items, double elapsed, double checksum) {
    std::printf("{\"probe\":\"%s\",\"rounds\":%lu,\"items\":%lu,\"seconds\":%.9f,\"checksum\":%.9f}\n",
                mode, (unsigned long)rounds, (unsigned long)items, elapsed, checksum);
}
static void fontProbe(NSUInteger rounds, NSUInteger keys, bool named) {
    CHECK(keys && keys <= 96);
    auto request = [=](NSUInteger i) {
        return named ? [NSFont fontWithName:@"Noto Sans" size:8 + i * .125] :
            [NSFont systemFontOfSize:9 + (i % 24) * .25 weight:(i / 24) * .2];
    };
    for (NSUInteger i = 0; i < keys; ++i) CHECK(request(i));
    double checksum = 0, start = now();
    for (NSUInteger round = 0; round < rounds; ++round) @autoreleasepool {
        for (NSUInteger i = 0; i < keys; ++i) checksum += request((i * 37 + round) % keys).pointSize;
    }
    emit(named ? "named-font" : "system-font", rounds, keys, now() - start, checksum);
}
static void popupProbe(NSUInteger rounds) {
    NSPopUpButtonCell *cell = [[[NSPopUpButtonCell alloc] initTextCell:@"" pullsDown:NO] autorelease];
    cell.font = latinFont();
    for (NSUInteger i = 0; i < 24; ++i) [cell addItemWithTitle:[NSString stringWithFormat:@"Camera %02lu: office 桌面", (unsigned long)i]];
    cell.usesItemFromMenu = NO;
    cell.title = @"Independent device caption";
    CHECK(cell.mineAlignmentSize.width == popupWidth(cell));
    double checksum = 0, start = now();
    for (NSUInteger i = 0; i < rounds; ++i) @autoreleasepool { checksum += cell.mineAlignmentSize.width; }
    emit("popup-size", rounds, cell.numberOfItems, now() - start, checksum);
}
static void layoutProbe(NSUInteger rounds, bool attributedOnly) {
    NSFont *font = latinFont();
    NSMutableAttributedString *text = [[[NSMutableAttributedString alloc] initWithString:
        @"Camera: office e\u0301 桌面 input\nA short attributed label\nOutput device 0123456789"
        attributes:@{NSFontAttributeName:font}] autorelease];
    [text addAttribute:NSForegroundColorAttributeName value:NSColor.blueColor range:NSMakeRange(8, 6)];
    // Same immutable font pointer in every run, with independent attributes.
    [text addAttribute:NSKernAttributeName value:@.25 range:NSMakeRange(36, 10)];
    NSTextStorage *storage = [[[NSTextStorage alloc] initWithAttributedString:text] autorelease];
    NSTextContainer *container = nil;
    NSLayoutManager *manager = managerFor(storage, &container);
    CHECK(manager.numberOfGlyphs);
    NSSize warm = text.size;
    CHECK(warm.width > 0);
    double checksum = 0, start = now();
    for (NSUInteger i = 0; i < rounds; ++i) @autoreleasepool {
        if (attributedOnly) checksum += text.size.width;
        else {
            container.containerSize = NSMakeSize(180 + i % 2, 10000);
            checksum += manager.numberOfGlyphs;
            checksum += [manager lineFragmentRectForGlyphAtIndex:0 effectiveRange:NULL].size.height;
        }
    }
    emit(attributedOnly ? "attributed-size" : "textkit-layout", rounds, text.length, now() - start, checksum);
}
extern "C" int main(int argc, char **argv) {
    @try { @autoreleasepool {
        const char *mode = argc > 1 ? argv[1] : "check";
        NSUInteger rounds = argc > 2 ? strtoul(argv[2], nullptr, 10) : 64;
        if (!std::strcmp(mode, "check")) {
            fontContracts(); popupContracts(); layoutContracts(); measurementContracts();
            std::printf("text-preparation: font key distinctions, live popup captions, inline/overflow clusters, replacements, attachments, edits, options; fingerprint=%016llx\n", (unsigned long long)fingerprint);
        } else if (!std::strcmp(mode, "font")) fontProbe(rounds, argc > 3 ? strtoul(argv[3], nullptr, 10) : 96, false);
        else if (!std::strcmp(mode, "named")) fontProbe(rounds, argc > 3 ? strtoul(argv[3], nullptr, 10) : 96, true);
        else if (!std::strcmp(mode, "popup")) popupProbe(rounds);
        else if (!std::strcmp(mode, "layout")) layoutProbe(rounds, false);
        else if (!std::strcmp(mode, "attributed")) layoutProbe(rounds, true);
        else { std::fprintf(stderr, "usage: %s [check|font|named|popup|layout|attributed] [rounds] [font-keys<=96]\n", argv[0]); return 2; }
    }} @catch (NSException *exception) {
        std::fprintf(stderr, "%s: %s\n", exception.name.UTF8String, exception.reason.UTF8String);
        return 1;
    }
    return 0;
}
