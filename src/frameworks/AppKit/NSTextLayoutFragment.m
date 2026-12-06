/* SPDX-License-Identifier: MIT */
#import "MineTextContent.h"
#import <AppKit/NSFont.h>
#import <CoreText/CoreText.h>
#include <math.h>

@implementation NSTextLineFragment {
    CTLineRef _line;
}
+ (BOOL)supportsSecureCoding { return YES; }
- (instancetype)initWithAttributedString:(NSAttributedString *)string range:(NSRange)range {
    if (!(self = [super init])) return nil;
    if (!string || range.location > string.length || range.length > string.length - range.location) {
        [self release];
        return nil;
    }
    _attributedString = [string copy];
    _characterRange = range;
    NSAttributedString *part = [string attributedSubstringFromRange:range];
    _line = CTLineCreateWithAttributedString((CFAttributedStringRef)part);
    CGFloat ascent = 0, descent = 0, leading = 0;
    CGFloat width = CTLineGetTypographicBounds(_line, &ascent, &descent, &leading);
    if (ascent + descent <= 0) {
        NSFont *font = [NSFont systemFontOfSize:0];
        ascent = font.ascender;
        descent = -font.descender;
        leading = font.leading;
    }
    _typographicBounds = CGRectMake(0, 0, width, ceil(ascent + descent + leading));
    _glyphOrigin = CGPointMake(0, ascent);
    return self;
}
- (instancetype)initWithString:(NSString *)string attributes:(NSDictionary *)attributes range:(NSRange)range {
    NSAttributedString *value = [[[NSAttributedString alloc] initWithString:string attributes:attributes] autorelease];
    return [self initWithAttributedString:value range:range];
}
- (instancetype)initWithCoder:(NSCoder *)coder {
    NSAttributedString *value = [coder decodeObjectOfClass:NSAttributedString.class forKey:@"NSAttributedString"];
    NSRange range = NSMakeRange((NSUInteger)[coder decodeInt64ForKey:@"NSRangeStart"],
                               (NSUInteger)[coder decodeInt64ForKey:@"NSRangeLength"]);
    return [self initWithAttributedString:value range:range];
}
- (void)encodeWithCoder:(NSCoder *)coder {
    [coder encodeObject:_attributedString forKey:@"NSAttributedString"];
    [coder encodeInt64:_characterRange.location forKey:@"NSRangeStart"];
    [coder encodeInt64:_characterRange.length forKey:@"NSRangeLength"];
}
- (void)mineSetLayoutBounds:(CGRect)bounds { _typographicBounds = bounds; }
- (void)drawAtPoint:(CGPoint)point inContext:(CGContextRef)context {
    if (!_line || !context) return;
    CGContextSaveGState(context);
    @try {
        CGContextSetTextMatrix(context, CGAffineTransformMakeScale(1, -1));
        CGContextSetTextPosition(context, point.x + _glyphOrigin.x, point.y + _glyphOrigin.y);
        CTLineDraw(_line, context);
    } @finally {
        CGContextRestoreGState(context);
    }
}
- (CGPoint)locationForCharacterAtIndex:(NSInteger)index {
    NSRange range = _characterRange;
    if (index < 0 || (NSUInteger)index < range.location || (NSUInteger)index > NSMaxRange(range))
        [NSException raise:NSRangeException format:@"Character index is outside the text line"];
    return CGPointMake(_glyphOrigin.x + CTLineGetOffsetForStringIndex(_line, index - range.location, NULL),
                       _glyphOrigin.y);
}
- (NSInteger)characterIndexForPoint:(CGPoint)point {
    point.x -= _glyphOrigin.x;
    CFIndex index = CTLineGetStringIndexForPosition(_line, point);
    if (index < 0) return (NSInteger)_characterRange.location;
    NSUInteger offset = (NSUInteger)index;
    if (offset > _characterRange.length) offset = _characterRange.length;
    return (NSInteger)(_characterRange.location + offset);
}
- (CGFloat)fractionOfDistanceThroughGlyphForPoint:(CGPoint)point {
    NSInteger index = [self characterIndexForPoint:point];
    if ((NSUInteger)index >= NSMaxRange(_characterRange)) return 1;
    CGFloat start = [self locationForCharacterAtIndex:index].x;
    if (point.x < start && (NSUInteger)index > _characterRange.location) {
        --index;
        start = [self locationForCharacterAtIndex:index].x;
    }
    CGFloat end = [self locationForCharacterAtIndex:index + 1].x;
    return end == start ? 0 : fmax(0, fmin(1, (point.x - start) / (end - start)));
}
- (void)dealloc {
    CFRelease(_line);
    [_attributedString release];
    [super dealloc];
}
@end

@implementation NSTextViewportLayoutController {
    __weak NSTextLayoutManager *_textLayoutManager;
    BOOL _layingOut;
}
- (instancetype)initWithTextLayoutManager:(NSTextLayoutManager *)manager {
    if ((self = [super init])) _textLayoutManager = manager;
    return self;
}
- (NSTextLayoutManager *)textLayoutManager { return _textLayoutManager; }
- (void)layoutViewport {
    NSTextLayoutManager *manager = _textLayoutManager;
    if (!manager || _layingOut) return;
    _layingOut = YES;
    @try {
        id<NSTextViewportLayoutControllerDelegate> delegate = self.delegate;
        CGRect bounds = delegate ? [delegate viewportBoundsForTextViewportLayoutController:self]
                                 : _viewportBounds;
        if ([delegate respondsToSelector:@selector(textViewportLayoutControllerWillLayout:)])
            [delegate textViewportLayoutControllerWillLayout:self];
        __block NSTextRange *range = nil;
        [manager mineEnumerateFragmentsInBounds:bounds usingBlock:^BOOL(NSTextLayoutFragment *fragment) {
            range = range ? [range textRangeByFormingUnionWithTextRange:fragment.rangeInElement] : fragment.rangeInElement;
            [delegate textViewportLayoutController:self configureRenderingSurfaceForTextLayoutFragment:fragment];
            return YES;
        }];
        [range retain];
        [_viewportRange release];
        _viewportRange = range;
        _viewportBounds = bounds;
        if ([delegate respondsToSelector:@selector(textViewportLayoutControllerDidLayout:)])
            [delegate textViewportLayoutControllerDidLayout:self];
    } @finally {
        _layingOut = NO;
    }
}
- (CGFloat)relocateViewportToTextLocation:(id<NSTextLocation>)location {
    NSTextLayoutFragment *fragment = [_textLayoutManager textLayoutFragmentForLocation:location];
    if (fragment) _viewportBounds.origin.y = CGRectGetMinY(fragment.layoutFragmentFrame);
    return _viewportBounds.origin.y;
}
- (void)adjustViewportByVerticalOffset:(CGFloat)offset {
    if (isfinite(offset)) _viewportBounds.origin.y += offset;
}
- (void)dealloc {
    [_viewportRange release];
    [super dealloc];
}
@end

@implementation NSTextLayoutFragment {
    NSTextElement *_element;
    __weak NSTextLayoutManager *_textLayoutManager;
}
+ (BOOL)supportsSecureCoding { return YES; }
- (instancetype)initWithTextElement:(NSTextElement *)element range:(NSTextRange *)range {
    if ((self = [super init])) {
        _element = [element retain];
        _rangeInElement = [(range ?: element.elementRange) retain];
        _textLineFragments = [@[] retain];
    }
    return self;
}
- (instancetype)initWithCoder:(NSCoder *)coder {
    NSAttributedString *text = [coder decodeObjectOfClass:NSAttributedString.class forKey:@"NSAttributedString"];
    NSTextParagraph *element = [[[NSTextParagraph alloc] initWithAttributedString:text] autorelease];
    return [self initWithTextElement:element range:nil];
}
- (void)encodeWithCoder:(NSCoder *)coder {
    if ([_element isKindOfClass:NSTextParagraph.class])
        [coder encodeObject:[(NSTextParagraph *)_element attributedString] forKey:@"NSAttributedString"];
}
- (NSTextElement *)textElement { return _element; }
- (NSTextLayoutManager *)textLayoutManager { return _textLayoutManager; }
- (CGFloat)leadingPadding { return 0; }
- (CGFloat)trailingPadding { return 0; }
- (CGFloat)topMargin { return 0; }
- (CGFloat)bottomMargin { return 0; }
- (void)mineSetLayoutManager:(NSTextLayoutManager *)manager frame:(CGRect)frame
    lines:(NSArray<NSTextLineFragment *> *)lines {
    _textLayoutManager = manager;
    _layoutFragmentFrame = frame;
    _renderingSurfaceBounds = CGRectMake(0, 0, frame.size.width, frame.size.height);
    NSArray *snapshot = [lines copy];
    [_textLineFragments release];
    _textLineFragments = snapshot;
    _state = NSTextLayoutFragmentStateLayoutAvailable;
}
- (void)invalidateLayout {
    _state = NSTextLayoutFragmentStateNone;
    [_textLineFragments release];
    _textLineFragments = [@[] retain];
    [_textLayoutManager invalidateLayoutForRange:_rangeInElement];
}
- (NSTextLineFragment *)textLineFragmentForVerticalOffset:(CGFloat)offset requiresExactMatch:(BOOL)exact {
    NSTextLineFragment *previous = nil;
    for (NSTextLineFragment *line in self.textLineFragments) {
        CGRect bounds = line.typographicBounds;
        if (offset >= CGRectGetMinY(bounds) && offset < CGRectGetMaxY(bounds)) return line;
        if (offset < CGRectGetMinY(bounds)) return exact ? nil : previous ?: line;
        previous = line;
    }
    return exact ? nil : previous;
}
- (NSTextLineFragment *)textLineFragmentForTextLocation:(id<NSTextLocation>)location isUpstreamAffinity:(BOOL)upstream {
    id<NSTextElementProvider> provider = _element.textContentManager;
    if (![provider respondsToSelector:@selector(offsetFromLocation:toLocation:)]) return nil;
    NSInteger index = [provider offsetFromLocation:_element.elementRange.location toLocation:location];
    if (index < 0 || index == NSNotFound) return nil;
    NSTextLineFragment *previous = nil;
    for (NSTextLineFragment *line in self.textLineFragments) {
        NSRange range = line.characterRange;
        if (NSLocationInRange((NSUInteger)index, range))
            return upstream && (NSUInteger)index == range.location && previous ? previous : line;
        previous = line;
    }
    return previous && (NSUInteger)index == NSMaxRange(previous.characterRange) ? previous : nil;
}
- (void)drawAtPoint:(CGPoint)point inContext:(CGContextRef)context {
    for (NSTextLineFragment *line in self.textLineFragments) {
        CGRect bounds = line.typographicBounds;
        [line drawAtPoint:CGPointMake(point.x + bounds.origin.x, point.y + bounds.origin.y) inContext:context];
    }
}
- (void)dealloc {
    [_element release];
    [_rangeInElement release];
    [_textLineFragments release];
    [_layoutQueue release];
    [super dealloc];
}
@end
