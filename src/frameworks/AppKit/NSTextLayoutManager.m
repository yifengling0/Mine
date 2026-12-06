/* SPDX-License-Identifier: MIT */
#import "MineTextContent.h"
#import <AppKit/NSAppKitConstants.h>
#import <AppKit/NSAttributedString.h>
#import <AppKit/NSColor.h>
#import <AppKit/NSLayoutManager.h>
#import <AppKit/NSParagraphStyle.h>
#include <Block.h>
#include <math.h>
#include <sys/param.h>

@interface NSLayoutManager (MineTextLayoutInvalidation)
- (void)mineInvalidateLayout;
@end
@interface NSParagraphStyle (MineSelectionDirection)
- (NSInteger)baseWritingDirection;
@end

@implementation NSTextLayoutManager {
    NSLayoutManager *_backingLayout;
    __weak NSTextContentManager *_textContentManager;
    __weak id<NSTextLayoutManagerDelegate> _delegate;
    NSTextViewportLayoutController *_textViewportLayoutController;
    NSMutableAttributedString *_renderingAttributes;
    NSMutableIndexSet *_validatedRenderingRanges;
    NSAttributedString *_renderedText;
    void (^_renderingAttributesValidator)(NSTextLayoutManager *, NSTextLayoutFragment *);
    NSArray<NSTextSelection *> *_textSelections;
    NSTextSelectionNavigation *_textSelectionNavigation;
}
+ (BOOL)supportsSecureCoding { return YES; }
- (instancetype)init {
    return [self mineInitWithLayoutManager:nil];
}
- (instancetype)mineInitWithLayoutManager:(NSLayoutManager *)manager {
    if ((self = [super init])) {
        _backingLayout = manager ? [manager retain] : [NSLayoutManager new];
        [_backingLayout mineAttachModernLayoutManager:self];
        _limitsLayoutForSuspiciousContents = YES;
    }
    return self;
}
- (NSLayoutManager *)mineBackingLayoutManager { return _backingLayout; }
- (void)mineRelinquishBackingLayoutManager {
    [_textContainer mineSetTextLayoutManager:nil];
    [_textContainer release];
    _textContainer = nil;
    [_backingLayout mineAttachModernLayoutManager:nil];
    [_backingLayout release];
    _backingLayout = [NSLayoutManager new];
    [_backingLayout mineAttachModernLayoutManager:self];
    [_textContentManager removeTextLayoutManager:self];
}
- (instancetype)initWithCoder:(NSCoder *)coder {
    if ((self = [self init])) {
        if ([coder containsValueForKey:@"NSUsesFontLeading"])
            self.usesFontLeading = [coder decodeBoolForKey:@"NSUsesFontLeading"];
        if ([coder containsValueForKey:@"NSUsesHyphenation"])
            self.usesHyphenation = [coder decodeBoolForKey:@"NSUsesHyphenation"];
        if ([coder containsValueForKey:@"NSLimitsLayout"])
            self.limitsLayoutForSuspiciousContents = [coder decodeBoolForKey:@"NSLimitsLayout"];
    }
    return self;
}
- (void)encodeWithCoder:(NSCoder *)coder {
    [coder encodeBool:self.usesFontLeading forKey:@"NSUsesFontLeading"];
    [coder encodeBool:self.usesHyphenation forKey:@"NSUsesHyphenation"];
    [coder encodeBool:self.limitsLayoutForSuspiciousContents forKey:@"NSLimitsLayout"];
}
- (NSTextContentManager *)textContentManager { return _textContentManager; }
- (NSArray<NSTextSelection *> *)textSelections { return _textSelections ?: @[]; }
- (void)setTextSelections:(NSArray<NSTextSelection *> *)selections {
    for (id selection in selections)
        if (![selection isKindOfClass:NSTextSelection.class])
            [NSException raise:NSInvalidArgumentException format:@"Expected NSTextSelection objects"];
    NSArray *snapshot = [selections copy];
    [_textSelections release];
    _textSelections = snapshot;
    [_textContainer.textView mineApplyPrimaryTextSelection:_textSelections.firstObject];
}
- (NSTextSelectionNavigation *)textSelectionNavigation {
    if (!_textSelectionNavigation) _textSelectionNavigation = [[NSTextSelectionNavigation alloc] initWithDataSource:self];
    return _textSelectionNavigation;
}
- (void)setTextSelectionNavigation:(NSTextSelectionNavigation *)navigation {
    [navigation retain];
    [_textSelectionNavigation release];
    _textSelectionNavigation = navigation;
}
- (NSTextRange *)documentRange { return _textContentManager.documentRange; }
- (id<NSTextLocation>)locationFromLocation:(id<NSTextLocation>)location withOffset:(NSInteger)offset {
    return [_textContentManager locationFromLocation:location withOffset:offset];
}
- (NSInteger)offsetFromLocation:(id<NSTextLocation>)from toLocation:(id<NSTextLocation>)to {
    return _textContentManager ? [_textContentManager offsetFromLocation:from toLocation:to] : NSNotFound;
}
- (id<NSTextLayoutManagerDelegate>)delegate { return _delegate; }
- (void)setDelegate:(id<NSTextLayoutManagerDelegate>)delegate {
    if (_delegate == delegate) return;
    _delegate = delegate;
    [self mineInvalidateRenderingOutput];
}
- (NSTextViewportLayoutController *)textViewportLayoutController {
    if (!_textViewportLayoutController)
        _textViewportLayoutController = [[NSTextViewportLayoutController alloc] initWithTextLayoutManager:self];
    return _textViewportLayoutController;
}
- (void)mineAttachTextContentManager:(NSTextContentManager *)manager {
    if (_textContentManager != manager) self.textSelections = nil;
    _textContentManager = manager;
    [self mineTextBackingChanged];
}
- (void)mineTextBackingChanged {
    [_textSelectionNavigation flushLayoutCache];
    [_renderingAttributes release];
    _renderingAttributes = nil;
    [_validatedRenderingRanges removeAllIndexes];
    [_renderedText release];
    _renderedText = nil;
    NSTextStorage *storage = [_textContentManager mineTextStorageForLayout];
    if (_backingLayout.textStorage != storage) _backingLayout.textStorage = storage;
    else [_backingLayout mineInvalidateLayout];
}
- (void)replaceTextContentManager:(NSTextContentManager *)manager {
    if (_textContentManager == manager) return;
    if (manager) [manager addTextLayoutManager:self];
    else [_textContentManager removeTextLayoutManager:self];
}
- (void)setTextContainer:(NSTextContainer *)container {
    if (_textContainer == container) return;
    [container retain];
    [container.textLayoutManager setTextContainer:nil];
    if (_textContainer) {
        [_textContainer mineSetTextLayoutManager:nil];
        [_backingLayout removeTextContainerAtIndex:0];
        [_textContainer release];
    }
    _textContainer = container;
    if (container) {
        [_backingLayout addTextContainer:container];
        [container mineSetTextLayoutManager:self];
    }
}
- (BOOL)usesFontLeading { return _backingLayout.usesFontLeading; }
- (void)setUsesFontLeading:(BOOL)value { _backingLayout.usesFontLeading = value; }
- (BOOL)usesHyphenation { return _backingLayout.hyphenationFactor > 0; }
- (void)setUsesHyphenation:(BOOL)value { _backingLayout.hyphenationFactor = value ? 1 : 0; }
- (CGRect)usageBoundsForTextContainer {
    if (!_textContainer) return NSZeroRect;
    [_backingLayout ensureLayoutForTextContainer:_textContainer];
    return [_backingLayout usedRectForTextContainer:_textContainer];
}
- (void)ensureLayoutForRange:(NSTextRange *)range {
    NSTextContentStorage *storage = (id)_textContentManager;
    if (![storage isKindOfClass:NSTextContentStorage.class]) return;
    NSRange characters = [storage mineCharacterRangeForTextRange:range];
    if (characters.location != NSNotFound) [_backingLayout ensureLayoutForCharacterRange:characters];
}
- (void)ensureLayoutForBounds:(CGRect)bounds {
    if (_textContainer) [_backingLayout ensureLayoutForBoundingRect:bounds inTextContainer:_textContainer];
}
- (void)invalidateLayoutForRange:(NSTextRange *)range {
    [self invalidateRenderingAttributesForTextRange:range];
    [_backingLayout mineInvalidateLayout];
}
- (void)mineInvalidateRenderingOutput {
    [_renderedText release];
    _renderedText = nil;
    [_backingLayout mineInvalidateLayout];
}
- (void (^)(NSTextLayoutManager *, NSTextLayoutFragment *))renderingAttributesValidator {
    return _renderingAttributesValidator;
}
- (void)setRenderingAttributesValidator:(void (^)(NSTextLayoutManager *, NSTextLayoutFragment *))validator {
    void (^previous)(NSTextLayoutManager *, NSTextLayoutFragment *) = _renderingAttributesValidator;
    _renderingAttributesValidator = Block_copy(validator);
    if (previous) Block_release(previous);
    [_validatedRenderingRanges removeAllIndexes];
    [self mineInvalidateRenderingOutput];
}
- (NSRange)mineRenderingRange:(NSTextRange *)range {
    if (![_textContentManager isKindOfClass:NSTextContentStorage.class]) return NSMakeRange(NSNotFound, 0);
    return [(NSTextContentStorage *)_textContentManager mineCharacterRangeForTextRange:range];
}
- (void)minePrepareRenderingAttributes {
    if (!_renderingAttributes) {
        NSString *text = [_textContentManager mineTextStorageForLayout].string;
        _renderingAttributes = [[NSMutableAttributedString alloc] initWithString:text];
    }
}
- (void)setRenderingAttributes:(NSDictionary *)attributes forTextRange:(NSTextRange *)range {
    NSRange characters = [self mineRenderingRange:range];
    if (!characters.length || (!_renderingAttributes && !attributes.count)) return;
    [self minePrepareRenderingAttributes];
    [_renderingAttributes setAttributes:attributes range:characters];
    [self mineInvalidateRenderingOutput];
}
- (void)addRenderingAttribute:(NSString *)attribute value:(id)value forTextRange:(NSTextRange *)range {
    NSRange characters = [self mineRenderingRange:range];
    if (!characters.length) return;
    [self minePrepareRenderingAttributes];
    [_renderingAttributes addAttribute:attribute value:value ?: NSNull.null range:characters];
    [self mineInvalidateRenderingOutput];
}
- (void)removeRenderingAttribute:(NSString *)attribute forTextRange:(NSTextRange *)range {
    NSRange characters = [self mineRenderingRange:range];
    if (!characters.length || !_renderingAttributes) return;
    [_renderingAttributes removeAttribute:attribute range:characters];
    [self mineInvalidateRenderingOutput];
}
- (void)invalidateRenderingAttributesForTextRange:(NSTextRange *)range {
    NSRange characters = [self mineRenderingRange:range];
    if (!characters.length) return;
    [_validatedRenderingRanges removeIndexesInRange:characters];
    [self setRenderingAttributes:@{} forTextRange:range];
}
- (void)enumerateRenderingAttributesFromLocation:(id<NSTextLocation>)location reverse:(BOOL)reverse
    usingBlock:(BOOL (^)(NSTextLayoutManager *, NSDictionary *, NSTextRange *))block {
    NSTextContentStorage *storage = (id)_textContentManager;
    NSAttributedString *snapshot = [[_renderingAttributes copy] autorelease];
    if (!snapshot.length || !block) return;
    NSInteger index = [storage offsetFromLocation:storage.documentRange.location toLocation:location];
    if (index < 0 || (NSUInteger)index > snapshot.length) return;
    NSRange span = reverse ? NSMakeRange(0, (NSUInteger)index) :
        NSMakeRange((NSUInteger)index, snapshot.length - (NSUInteger)index);
    [snapshot enumerateAttributesInRange:span options:reverse ? NSAttributedStringEnumerationReverse : 0
        usingBlock:^(NSDictionary *attributes, NSRange characters, BOOL *stop) {
            if (attributes.count) *stop = !block(self, attributes, [storage mineTextRangeForCharacterRange:characters]);
        }];
}
+ (NSDictionary *)linkRenderingAttributes {
    return @{NSForegroundColorAttributeName: NSColor.linkColor, NSUnderlineStyleAttributeName: @1};
}
- (NSDictionary *)renderingAttributesForLink:(id)link atLocation:(id<NSTextLocation>)location {
    NSDictionary *base = self.class.linkRenderingAttributes;
    id<NSTextLayoutManagerDelegate> delegate = self.delegate;
    if ([delegate respondsToSelector:@selector(textLayoutManager:renderingAttributesForLink:atLocation:defaultAttributes:)])
        return [delegate textLayoutManager:self renderingAttributesForLink:link atLocation:location defaultAttributes:base] ?: base;
    return base;
}
static void applyRenderingOverrides(NSMutableAttributedString *text, NSDictionary *attributes, NSRange range) {
    for (NSString *attribute in attributes) {
        id value = attributes[attribute];
        if (value == NSNull.null) [text removeAttribute:attribute range:range];
        else [text addAttribute:attribute value:value range:range];
    }
}
- (NSAttributedString *)mineRenderText:(NSAttributedString *)text atCharacterIndex:(NSUInteger)index {
    if (!text.length) return text;
    __block NSMutableAttributedString *drawing = nil;
    NSRange scope = NSMakeRange(index, text.length);
    if (NSMaxRange(scope) <= _renderingAttributes.length)
        [_renderingAttributes enumerateAttributesInRange:scope options:0
            usingBlock:^(NSDictionary *attributes, NSRange characters, BOOL *stop) {
                if (!attributes.count) return;
                if (!drawing) drawing = [[text mutableCopy] autorelease];
                applyRenderingOverrides(drawing, attributes, NSMakeRange(characters.location - index, characters.length));
            }];
    NSTextContentStorage *storage = (id)_textContentManager;
    NSAttributedString *withOverrides = drawing ? [[drawing copy] autorelease] : text;
    [withOverrides enumerateAttribute:NSLinkAttributeName
        inRange:NSMakeRange(0, text.length) options:0 usingBlock:^(id link, NSRange span, BOOL *stop) {
            if (!link) return;
            if (!drawing) drawing = [[text mutableCopy] autorelease];
            NSTextRange *location = [storage mineTextRangeForCharacterRange:NSMakeRange(index + span.location, 0)];
            applyRenderingOverrides(drawing, [self renderingAttributesForLink:link atLocation:location.location], span);
        }];
    return drawing ?: text;
}
- (NSAttributedString *)mineTextForLayout:(NSAttributedString *)source {
    if (!source.length || ![_textContentManager isKindOfClass:NSTextContentStorage.class]) return source;
    if (_renderedText && _renderedText.length != source.length) return source;
    if (!_renderedText) _renderedText = [[self mineRenderText:source atCharacterIndex:0] copy];
    return _renderedText;
}
- (void)mineValidateRenderingForFragment:(NSTextLayoutFragment *)fragment characters:(NSRange)characters {
    if (!_renderingAttributesValidator || !characters.length ||
        [_validatedRenderingRanges containsIndexesInRange:characters]) return;
    if (!_validatedRenderingRanges) _validatedRenderingRanges = [NSMutableIndexSet new];
    [_validatedRenderingRanges addIndexesInRange:characters];
    void (^validator)(NSTextLayoutManager *, NSTextLayoutFragment *) = Block_copy(_renderingAttributesValidator);
    @try {
        validator(self, fragment);
    } @catch (id error) {
        [_validatedRenderingRanges removeIndexesInRange:characters];
        @throw;
    } @finally {
        Block_release(validator);
    }
}
- (NSTextLayoutFragment *)mineLayoutFragmentForElement:(NSTextElement *)element
                                               storage:(NSTextContentStorage *)storage {
    NSAttributedString *text = [storage attributedStringForTextElement:element];
    NSRange characters = [storage mineCharacterRangeForTextRange:element.elementRange];
    if (!text || characters.location == NSNotFound || !_textContainer) return nil;
    NSTextLayoutFragment *fragment = nil;
    id<NSTextLayoutManagerDelegate> delegate = self.delegate;
    if ([delegate respondsToSelector:@selector(textLayoutManager:textLayoutFragmentForLocation:inTextElement:)])
        fragment = [delegate textLayoutManager:self textLayoutFragmentForLocation:element.elementRange.location
                                  inTextElement:element];
    if (!fragment) fragment = [[[NSTextLayoutFragment alloc] initWithTextElement:element range:nil] autorelease];
    [self mineValidateRenderingForFragment:fragment characters:characters];
    text = [self mineRenderText:text atCharacterIndex:characters.location];
    NSRange containerGlyphs = [_backingLayout glyphRangeForTextContainer:_textContainer];
    if (containerGlyphs.location == NSNotFound) return nil;
    NSRange glyphs = NSIntersectionRange(containerGlyphs,
        [_backingLayout glyphRangeForCharacterRange:characters actualCharacterRange:NULL]);
    CGRect frame = CGRectNull;
    NSMutableArray *lines = [NSMutableArray array];
    for (NSUInteger index = glyphs.location; index < NSMaxRange(glyphs);) {
        NSRange effective;
        NSRect lineRect = [_backingLayout lineFragmentRectForGlyphAtIndex:index effectiveRange:&effective];
        NSRange lineCharacters = NSIntersectionRange(characters,
            [_backingLayout characterRangeForGlyphRange:effective actualGlyphRange:NULL]);
        NSRect ink = [_backingLayout boundingRectForGlyphRange:NSIntersectionRange(glyphs, effective)
                                             inTextContainer:_textContainer];
        if (CGRectIsNull(frame)) frame = CGRectMake(lineRect.origin.x, lineRect.origin.y, 0, 0);
        if (lineCharacters.length) {
            NSRange local = NSMakeRange(lineCharacters.location - characters.location, lineCharacters.length);
            NSTextLineFragment *line = [[NSTextLineFragment alloc] initWithAttributedString:text range:local];
            if (line) {
                CGRect bounds = line.typographicBounds;
                bounds.origin.x = (ink.size.width ? ink.origin.x : lineRect.origin.x) - frame.origin.x;
                bounds.origin.y = lineRect.origin.y - frame.origin.y;
                bounds.size.height = lineRect.size.height;
                [line mineSetLayoutBounds:bounds];
                [lines addObject:line];
                [line release];
            }
        }
        frame.size.width = fmax(frame.size.width, CGRectGetMaxX(lineRect) - frame.origin.x);
        frame.size.height = fmax(frame.size.height, CGRectGetMaxY(lineRect) - frame.origin.y);
        index = NSMaxRange(effective);
    }
    if (CGRectIsNull(frame)) return nil;

    [fragment mineSetLayoutManager:self frame:frame lines:lines];
    return fragment;
}
- (id<NSTextLocation>)enumerateTextLayoutFragmentsFromLocation:(id<NSTextLocation>)location
    options:(NSTextLayoutFragmentEnumerationOptions)options usingBlock:(BOOL (^)(NSTextLayoutFragment *))block {
    NSTextContentStorage *storage = (id)_textContentManager;
    if (!block || ![storage isKindOfClass:NSTextContentStorage.class]) return nil;
    BOOL reverse = (options & NSTextLayoutFragmentEnumerationOptionsReverse) != 0;
    __block id<NSTextLocation> edge = nil;
    [storage enumerateTextElementsFromLocation:location options:reverse ? NSTextContentManagerEnumerationOptionsReverse : 0
        usingBlock:^BOOL(NSTextElement *element) {
            NSTextLayoutFragment *fragment = [self mineLayoutFragmentForElement:element storage:storage];
            if (!fragment) return YES;
            edge = reverse ? fragment.rangeInElement.location : fragment.rangeInElement.endLocation;
            return block(fragment);
        }];
    return edge;
}
- (NSTextLayoutFragment *)textLayoutFragmentForLocation:(id<NSTextLocation>)location {
    if (!location) return nil;
    __block NSTextLayoutFragment *result = nil;
    [self enumerateTextLayoutFragmentsFromLocation:location options:0
        usingBlock:^BOOL(NSTextLayoutFragment *fragment) {
            if ([fragment.rangeInElement containsLocation:location]) result = fragment;
            return NO;
        }];
    return result;
}
- (NSTextLayoutFragment *)textLayoutFragmentForPosition:(CGPoint)position {
    __block NSTextLayoutFragment *result = nil;
    [self mineEnumerateFragmentsInBounds:CGRectMake(position.x, position.y, 1, 1)
        usingBlock:^BOOL(NSTextLayoutFragment *fragment) {
        if (!CGRectContainsPoint(fragment.layoutFragmentFrame, position)) return YES;
        result = fragment;
        return NO;
    }];
    return result;
}
- (NSRange)mineCharacterRangeForLine:(NSTextLineFragment *)line inFragment:(NSTextLayoutFragment *)fragment {
    if (!line || !fragment.rangeInElement) return NSMakeRange(NSNotFound, 0);
    NSInteger offset = [self offsetFromLocation:self.documentRange.location toLocation:fragment.rangeInElement.location];
    if (offset < 0 || offset == NSNotFound) return NSMakeRange(NSNotFound, 0);
    return NSMakeRange((NSUInteger)offset + line.characterRange.location, line.characterRange.length);
}
- (void)enumerateSubstringsFromLocation:(id<NSTextLocation>)location options:(NSStringEnumerationOptions)options
    usingBlock:(void (^)(NSString *, NSTextRange *, NSTextRange *, BOOL *))block {
    NSTextContentStorage *storage = (id)_textContentManager;
    if (!block || ![storage isKindOfClass:NSTextContentStorage.class]) return;
    NSString *text = storage.attributedString.string;
    BOOL reverse = (options & NSStringEnumerationReverse) != 0;
    if (!location) location = reverse ? self.documentRange.endLocation : self.documentRange.location;
    NSInteger offset = [self offsetFromLocation:self.documentRange.location toLocation:location];
    if (offset < 0 || (NSUInteger)offset > text.length) return;
    NSRange span = reverse ? NSMakeRange(0, (NSUInteger)offset) : NSMakeRange((NSUInteger)offset, text.length - (NSUInteger)offset);
    if (!span.length) return;
    if ((options & 0xFF) == NSStringEnumerationByLines && _textContainer) {
        BOOL omitString = (options & NSStringEnumerationSubstringNotRequired) != 0;
        [self enumerateTextLayoutFragmentsFromLocation:location
            options:reverse ? NSTextLayoutFragmentEnumerationOptionsReverse : 0
            usingBlock:^BOOL(NSTextLayoutFragment *fragment) {
                NSArray *lines = fragment.textLineFragments;
                NSEnumerator *enumerator = reverse ? lines.reverseObjectEnumerator : lines.objectEnumerator;
                for (NSTextLineFragment *line in enumerator) {
                    NSRange enclosing = [self mineCharacterRangeForLine:line inFragment:fragment];
                    if (enclosing.location == NSNotFound || !NSIntersectionRange(enclosing, span).length) continue;
                    NSRange contents = enclosing;
                    NSUInteger end = NSMaxRange(enclosing);
                    NSUInteger lineEnd;
                    [text getLineStart:NULL end:NULL contentsEnd:&lineEnd forRange:NSMakeRange(enclosing.location, 0)];
                    if (lineEnd < end) contents.length = MAX(lineEnd, enclosing.location) - enclosing.location;
                    BOOL stop = NO;
                    block(omitString ? nil : [text substringWithRange:contents], [storage mineTextRangeForCharacterRange:contents],
                        [storage mineTextRangeForCharacterRange:enclosing], &stop);
                    if (stop) return NO;
                }
                return YES;
            }];
        return;
    }
    [text enumerateSubstringsInRange:span options:options usingBlock:^(NSString *substring, NSRange range, NSRange enclosing, BOOL *stop) {
        block(substring, [storage mineTextRangeForCharacterRange:range],
            [storage mineTextRangeForCharacterRange:enclosing], stop);
    }];
}
- (NSTextRange *)textRangeForSelectionGranularity:(NSTextSelectionGranularity)granularity
    enclosingLocation:(id<NSTextLocation>)location {
    NSTextContentStorage *storage = (id)_textContentManager;
    if (![storage isKindOfClass:NSTextContentStorage.class]) return nil;
    NSString *text = storage.attributedString.string;
    NSInteger offset = [self offsetFromLocation:self.documentRange.location toLocation:location];
    if (!text.length || offset < 0 || (NSUInteger)offset > text.length) return nil;
    NSUInteger index = MIN((NSUInteger)offset, text.length - 1);
    id<NSTextLocation> current = [self locationFromLocation:self.documentRange.location withOffset:(NSInteger)index];
    if (granularity == NSTextSelectionGranularityLine) {
        NSTextLayoutFragment *fragment = [self textLayoutFragmentForLocation:current];
        NSTextLineFragment *line = [fragment textLineFragmentForTextLocation:current isUpstreamAffinity:NO];
        NSRange characters = [self mineCharacterRangeForLine:line inFragment:fragment];
        if (characters.location != NSNotFound) return [storage mineTextRangeForCharacterRange:characters];
    }
    if (granularity == NSTextSelectionGranularityParagraph) {
        __block NSTextRange *result = nil;
        [storage enumerateTextElementsFromLocation:current options:0 usingBlock:^BOOL(NSTextElement *element) {
            result = element.elementRange;
            return NO;
        }];
        if (result) return result;
    }
    if (granularity == NSTextSelectionGranularityWord || granularity == NSTextSelectionGranularitySentence) {
        __block NSRange match = NSMakeRange(NSNotFound, 0);
        NSStringEnumerationOptions type = granularity == NSTextSelectionGranularityWord ?
            NSStringEnumerationByWords : NSStringEnumerationBySentences;
        [text enumerateSubstringsInRange:NSMakeRange(0, text.length) options:type | NSStringEnumerationSubstringNotRequired
            usingBlock:^(NSString *substring, NSRange range, NSRange enclosing, BOOL *stop) {
                if (NSLocationInRange(index, range)) match = range;
                *stop = match.location != NSNotFound || range.location > index;
            }];
        if (match.location != NSNotFound) return [storage mineTextRangeForCharacterRange:match];
    }
    return [storage mineTextRangeForCharacterRange:[text rangeOfComposedCharacterSequenceAtIndex:index]];
}
- (NSTextSelectionNavigationWritingDirection)baseWritingDirectionAtLocation:(id<NSTextLocation>)location {
    NSTextStorage *text = [_textContentManager mineTextStorageForLayout];
    NSInteger offset = [self offsetFromLocation:self.documentRange.location toLocation:location];
    if (text.length && offset >= 0 && (NSUInteger)offset <= text.length) {
        NSParagraphStyle *style = [text attribute:NSParagraphStyleAttributeName
            atIndex:MIN((NSUInteger)offset, text.length - 1) effectiveRange:NULL];
        if ([style baseWritingDirection] == 1) return NSTextSelectionNavigationWritingDirectionRightToLeft;
    }
    return NSTextSelectionNavigationWritingDirectionLeftToRight;
}
- (void)enumerateCaretOffsetsInLineFragmentAtLocation:(id<NSTextLocation>)location
    usingBlock:(void (^)(CGFloat, id<NSTextLocation>, BOOL, BOOL *))block {
    if (!block) return;
    id<NSTextLocation> lookup = location;
    if ([self offsetFromLocation:location toLocation:self.documentRange.endLocation] == 0)
        lookup = [self locationFromLocation:location withOffset:-1] ?: location;
    NSTextLayoutFragment *fragment = [self textLayoutFragmentForLocation:lookup];
    NSTextLineFragment *line = [fragment textLineFragmentForTextLocation:lookup isUpstreamAffinity:NO];
    NSRange range = [self mineCharacterRangeForLine:line inFragment:fragment];
    if (range.location == NSNotFound) return;
    NSMutableArray *carets = [NSMutableArray array];
    NSRange fragmentRange = line.characterRange;
    CGFloat origin = CGRectGetMinX(fragment.layoutFragmentFrame) + CGRectGetMinX(line.typographicBounds);
    NSString *text = line.attributedString.string;
    for (NSUInteger index = fragmentRange.location;;) {
        CGFloat x = origin + [line locationForCharacterAtIndex:(NSInteger)index].x;
        [carets addObject:@[@(x), @(index)]];
        if (index >= NSMaxRange(fragmentRange)) break;
        index = MIN(NSMaxRange(fragmentRange), NSMaxRange([text rangeOfComposedCharacterSequenceAtIndex:index]));
    }
    [carets sortUsingComparator:^NSComparisonResult(NSArray *a, NSArray *b) { return [a[0] compare:b[0]]; }];
    for (NSArray *caret in carets) {
        NSUInteger relative = [caret[1] unsignedIntegerValue] - fragmentRange.location;
        id<NSTextLocation> result = [self locationFromLocation:self.documentRange.location withOffset:(NSInteger)(range.location + relative)];
        BOOL stop = NO;
        block([caret[0] doubleValue], result, relative < range.length, &stop);
        if (stop) break;
    }
}
- (NSTextRange *)lineFragmentRangeForPoint:(CGPoint)point inContainerAtLocation:(id<NSTextLocation>)location {
    NSTextContentStorage *storage = (id)_textContentManager;
    if (![storage isKindOfClass:NSTextContentStorage.class]) return nil;
    NSTextLayoutFragment *fragment = [self textLayoutFragmentForPosition:point];
    NSTextLineFragment *line = [fragment textLineFragmentForVerticalOffset:point.y - CGRectGetMinY(fragment.layoutFragmentFrame)
                                                      requiresExactMatch:YES];
    NSRange characters = [self mineCharacterRangeForLine:line inFragment:fragment];
    return characters.location == NSNotFound ? nil : [storage mineTextRangeForCharacterRange:characters];
}
- (void)mineEnumerateFragmentsInBounds:(CGRect)bounds usingBlock:(BOOL (^)(NSTextLayoutFragment *))block {
    NSTextContentStorage *storage = (id)_textContentManager;
    if (![storage isKindOfClass:NSTextContentStorage.class] || !_textContainer ||
        CGRectIsEmpty(bounds) || CGRectIsInfinite(bounds)) return;
    NSUInteger index = [_backingLayout mineFirstCharacterForVerticalOffset:CGRectGetMinY(bounds)
                                                            inTextContainer:_textContainer];
    if (index == NSNotFound) return;
    id<NSTextLocation> start = [storage locationFromLocation:storage.documentRange.location withOffset:(NSInteger)index];
    [self enumerateTextLayoutFragmentsFromLocation:start options:NSTextLayoutFragmentEnumerationOptionsEnsuresLayout
        usingBlock:^BOOL(NSTextLayoutFragment *fragment) {
        CGRect frame = fragment.layoutFragmentFrame;
        if (CGRectGetMinY(frame) >= CGRectGetMaxY(bounds)) return NO;
        return !CGRectIntersectsRect(frame, bounds) || block(fragment);
    }];
}
- (void)replaceContentsInRange:(NSTextRange *)range withTextElements:(NSArray<NSTextElement *> *)elements {
    NSTextContentManager *manager = _textContentManager;
    [manager performEditingTransactionUsingBlock:^{
        [manager replaceContentsInRange:range withTextElements:elements];
    }];
}
- (void)replaceContentsInRange:(NSTextRange *)range withAttributedString:(NSAttributedString *)string {
    NSTextContentStorage *storage = (id)_textContentManager;
    if (![storage isKindOfClass:NSTextContentStorage.class])
        [NSException raise:NSInvalidArgumentException format:@"The text content manager does not use attributed text"];
    [storage performEditingTransactionUsingBlock:^{ [storage mineReplaceTextRange:range withAttributedString:string]; }];
}
- (void)dealloc {
    [_textContainer mineSetTextLayoutManager:nil];
    [_backingLayout mineAttachModernLayoutManager:nil];
    [_backingLayout.textStorage removeLayoutManager:_backingLayout];
    [_textViewportLayoutController release];
    [_textContainer release];
    [_textSelections release];
    [_textSelectionNavigation release];
    [_renderingAttributes release];
    [_validatedRenderingRanges release];
    [_renderedText release];
    if (_renderingAttributesValidator) Block_release(_renderingAttributesValidator);
    [_backingLayout release];
    [super dealloc];
}
@end
