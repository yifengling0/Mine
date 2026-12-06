/* SPDX-License-Identifier: MIT */
#import "../Foundation/FoundationPrivate.h"
#import "AppKitPrivate.h"
#import "MineTextEditing.h"
#import "MineGlyphInfo.h"
#import "MineTextContent.h"
#include <algorithm>
#include <cmath>
#include <vector>

@interface NSLayoutManager ()
- (void)mineAttachStorage:(NSTextStorage *)storage;
- (void)mineInvalidateLayout;
@end
@interface NSTextContainer ()
- (void)mineAttachManager:(NSLayoutManager *)manager;
- (NSLayoutManager *)mineBackingLayoutManager;
@end
FOUNDATION_EXPORT NSNotificationName const NSTextStorageWillProcessEditingNotification;
FOUNDATION_EXPORT NSNotificationName const NSTextStorageDidProcessEditingNotification;
NSNotificationName const NSTextStorageWillProcessEditingNotification = @"NSTextStorageWillProcessEditingNotification";
NSNotificationName const NSTextStorageDidProcessEditingNotification = @"NSTextStorageDidProcessEditingNotification";

@interface NSObject (MineTextStorageDelegate)
- (void)textStorage:(NSTextStorage *)textStorage willProcessEditing:(NSUInteger)editedMask range:(NSRange)editedRange changeInLength:(NSInteger)delta;
- (void)textStorage:(NSTextStorage *)textStorage didProcessEditing:(NSUInteger)editedMask range:(NSRange)editedRange changeInLength:(NSInteger)delta;
- (void)textStorageWillProcessEditing:(NSNotification *)note;
- (void)textStorageDidProcessEditing:(NSNotification *)note;
@end

@implementation NSTextStorage {
    NSMutableArray *_managers;
    __weak id _delegate;
    __weak id<NSTextStorageObserving> _textStorageObserver;
    NSUInteger _editedMask;
    NSRange _editedRange;
    NSInteger _changeInLength;
}
- (id)delegate { return _delegate; }
- (void)setDelegate:(id)delegate { _delegate = delegate; }
- (id<NSTextStorageObserving>)textStorageObserver { return _textStorageObserver; }
- (void)setTextStorageObserver:(id<NSTextStorageObserving>)observer { _textStorageObserver = observer; }
- (NSUInteger)editedMask { return _editedMask; }
- (NSRange)editedRange { return _editedRange; }
- (NSInteger)changeInLength { return _changeInLength; }
- (BOOL)fixesAttributesLazily { return NO; }
- (void)invalidateAttributesInRange:(NSRange)range { (void)range; }
- (void)ensureAttributesAreFixedInRange:(NSRange)range { (void)range; }
- (void)edited:(NSUInteger)editedMask range:(NSRange)editedRange changeInLength:(NSInteger)delta {
    _editedMask |= editedMask;
    _editedRange = editedRange;
    _changeInLength += delta;
    [self processEditing];
}
- (void)processEditing {
    NSUInteger mask = _editedMask;
    NSRange range = _editedRange;
    NSInteger delta = _changeInLength;
    if ([_delegate respondsToSelector:@selector(textStorage:willProcessEditing:range:changeInLength:)])
        [_delegate textStorage:self willProcessEditing:mask range:range changeInLength:delta];
    [NSNotificationCenter.defaultCenter postNotificationName:NSTextStorageWillProcessEditingNotification object:self];
    if ([_delegate respondsToSelector:@selector(textStorage:didProcessEditing:range:changeInLength:)])
        [_delegate textStorage:self didProcessEditing:mask range:range changeInLength:delta];
    [NSNotificationCenter.defaultCenter postNotificationName:NSTextStorageDidProcessEditingNotification object:self];
    for (NSLayoutManager *manager in _managers)
        [manager mineInvalidateLayout];
    [_textStorageObserver processEditingForTextStorage:self edited:mask range:range
        changeInLength:delta invalidatedRange:NSMakeRange(0, self.length)];
    _editedMask = 0;
    _editedRange = NSMakeRange(NSNotFound, 0);
    _changeInLength = 0;
}
- (NSArray *)layoutManagers {
    return _managers ? [[_managers copy] autorelease] : @[];
}
- (void)addLayoutManager:(NSLayoutManager *)manager {
    if (!manager || manager.textStorage == self)
        return;
    [manager retain];
    [manager.textStorage removeLayoutManager:manager];
    if (!_managers)
        _managers = [NSMutableArray new];
    [_managers addObject:manager];
    [manager mineAttachStorage:self];
    [manager release];
}
- (void)removeLayoutManager:(NSLayoutManager *)manager {
    if (manager.textStorage != self)
        return;
    [manager mineAttachStorage:nil];
    [_managers removeObjectIdenticalTo:manager];
}
- (void)mineDidEdit {
    for (NSLayoutManager *manager in _managers)
        [manager mineInvalidateLayout];
    NSRange document = NSMakeRange(0, self.length);
    [_textStorageObserver processEditingForTextStorage:self edited:3 range:document
        changeInLength:0 invalidatedRange:document];
}
- (void)dealloc {
    for (NSLayoutManager *manager in _managers)
        [manager mineAttachStorage:nil];
    [_managers release];
    [super dealloc];
}
@end
@implementation NSTextContainer {
    __weak NSLayoutManager *_manager;
    __weak NSTextLayoutManager *_textLayoutManager;
    __weak NSTextView *_textView;
}
- (instancetype)init {
    return [self initWithContainerSize:NSMakeSize(1e7, 1e7)];
}
- (instancetype)initWithContainerSize:(NSSize)size {
    return [self initWithSize:size];
}
- (instancetype)initWithSize:(NSSize)size {
    if ((self = [super init])) {
        _containerSize = size;
        _lineFragmentPadding = 5;
    }
    return self;
}
- (instancetype)initWithCoder:(NSCoder *)coder {
    CGFloat width=[coder containsValueForKey:@"NSWidth"] ? [coder decodeDoubleForKey:@"NSWidth"] : 1e7;
    if ((self=[self initWithContainerSize:NSMakeSize(width,1e7)])) {
        NSUInteger flags=[coder decodeIntegerForKey:@"NSTCFlags"];
        _widthTracksTextView=(flags&1)!=0;
        _heightTracksTextView=(flags&2)!=0;
        _textView=[coder decodeObjectForKey:@"NSTextView"];
        NSLayoutManager *manager=[coder decodeObjectForKey:@"NSLayoutManager"];
        if (manager) [manager addTextContainer:self];
    }
    return self;
}
- (NSTextView *)textView { return _textView; }
- (void)setTextView:(NSTextView *)view { _textView=view; [view mineTextLayoutChanged]; }
- (void)setWidthTracksTextView:(BOOL)value {
    if (_widthTracksTextView==value)return;
    _widthTracksTextView=value;[_manager mineInvalidateLayout];[_textView mineTextLayoutChanged];
}
- (void)setHeightTracksTextView:(BOOL)value {
    if (_heightTracksTextView==value)return;
    _heightTracksTextView=value;[_manager mineInvalidateLayout];[_textView mineTextLayoutChanged];
}
- (NSLayoutManager *)layoutManager {
    return _textLayoutManager ? nil : _manager;
}
- (NSLayoutManager *)mineBackingLayoutManager { return _manager; }
- (NSTextLayoutManager *)textLayoutManager { return _textLayoutManager; }
- (void)mineSetTextLayoutManager:(NSTextLayoutManager *)manager { _textLayoutManager = manager; }
- (void)mineAttachManager:(NSLayoutManager *)manager {
    _manager = manager;
}
- (void)replaceLayoutManager:(NSLayoutManager *)manager {
    if (_textLayoutManager || !manager || manager == _manager) return;
    NSLayoutManager *previous = [[_manager retain] autorelease];
    NSTextStorage *storage = previous.textStorage;
    if (!previous) {
        [manager addTextContainer:self];
        return;
    }
    [storage addLayoutManager:manager];
    for (NSTextContainer *container in previous.textContainers)
        [manager addTextContainer:container];
    [storage removeLayoutManager:previous];
}
- (void)setContainerSize:(NSSize)value {
    if (NSEqualSizes(_containerSize, value)) return;
    _containerSize = value;
    [_manager mineInvalidateLayout];
}
- (NSSize)size { return self.containerSize; }
- (void)setSize:(NSSize)value { self.containerSize = value; }
- (void)setLineFragmentPadding:(CGFloat)value {
    if (_lineFragmentPadding == value) return;
    _lineFragmentPadding = value;
    [_manager mineInvalidateLayout];
}
- (void)setMaximumNumberOfLines:(NSUInteger)value {
    if (_maximumNumberOfLines == value) return;
    _maximumNumberOfLines = value;
    [_manager mineInvalidateLayout];
}
- (void)setLineBreakMode:(NSLineBreakMode)value {
    if (_lineBreakMode == value) return;
    _lineBreakMode = value;
    [_manager mineInvalidateLayout];
}
@end

namespace {
struct Cluster {
    NSRange characters, glyphs;
    double width, height;
    uint8_t breakAfter;
    bool space;
};
struct Line {
    NSRange glyphs;
    NSRect rect;
    double advance;
};
auto clusterForGlyph(const std::vector<Cluster> &clusters, NSUInteger glyph) {
    return std::lower_bound(clusters.begin(), clusters.end(), glyph,
        [](const Cluster &cluster, NSUInteger index) { return NSMaxRange(cluster.glyphs) <= index; });
}
bool newline(unichar c) {
    return c == '\r' || c == '\n' || c == 0x85 || c == 0x2028 || c == 0x2029;
}
// HarfBuzz returns positions in visual order. TextKit range queries use logical
// indices. Keep all glyphs in each shaping cluster together when wrapping.
NSUInteger buildClusters(NSAttributedString *storage, std::vector<Cluster> &out) {
    NSUInteger length = storage.length;
    if (!length)
        return 0;
    if (length > INT32_MAX)
        mineRaise(NSRangeException, @"Text exceeds the shaping engine limit");
    std::vector<unichar> text(length);
    NSString *string = storage.string;
    [string getCharacters:text.data()];
    std::vector<uint8_t> breaks(length + 1);
    mineTextBreaks(text.data(), (int32_t)length, breaks.data());
    NSUInteger glyphIndex = 0;
    for (NSUInteger i = 0; i < length;) {
        NSRange run;
        NSDictionary *attributes = [storage attributesAtIndex:i effectiveRange:&run];
        NSFont *font = attributes[NSFontAttributeName] ?: [NSFont systemFontOfSize:0];
        double height = ceil(font.ascender - font.descender + font.leading);
        if (newline(text[i])) {
            NSUInteger n = text[i] == '\r' && i + 1 < length && text[i + 1] == '\n' ? 2 : 1;
            out.push_back({{i, n}, {glyphIndex++, 1}, 0, height, 2, false});
            i += n;
            continue;
        }
        NSTextAttachment *attachment = text[i] == NSAttachmentCharacter ? attributes[NSAttachmentAttributeName] : nil;
        if ([attachment isKindOfClass:NSTextAttachment.class]) {
            id<NSTextAttachmentCell> cell = attachment.attachmentCell;
            NSSize size = cell.cellSize;
            NSPoint offset = cell.cellBaselineOffset;
            CGFloat padding = attachment.lineLayoutPadding;
            if (!std::isfinite(padding) || padding < 0) padding = 0;
            double attachmentHeight = std::max(size.height+offset.y,0.) + std::max(-offset.y,0.);
            out.push_back({{i,1},{glyphIndex++,1},size.width+2*padding,ceil(attachmentHeight),breaks[i+1],false});
            ++i;
            continue;
        }
        NSUInteger stop = i + 1;
        while (stop < NSMaxRange(run) && !newline(text[stop]) &&
               (text[stop] != NSAttachmentCharacter || !attributes[NSAttachmentAttributeName]))
            ++stop;
        struct mine_glyph replacement;
        NSUInteger replaced;
        if (mineGlyphInfoAt(attributes,&font,string,NSMakeRange(i,stop-i),&replacement,&replaced)) {
            NSAffineTransformStruct transform = font.mineTextTransform;
            double advance = std::abs(replacement.xAdvance)*std::hypot(transform.m11,transform.m12);
            double glyphHeight = ceil(font.ascender - font.descender + font.leading);
            out.push_back({{i,replaced},{glyphIndex++,1},advance,glyphHeight,breaks[i+replaced],false});
            i += replaced;
            continue;
        }
        uint32_t count = (uint32_t)(stop - i);
        // Most control-sized runs fit on the stack. The shaping ABI returns
        // the full count even when the supplied output buffer is smaller.
        enum { inlineCapacity = 64 };
        mine_glyph inlineGlyphs[inlineCapacity];
        mine_glyph *glyphs = inlineGlyphs;
        uint64_t face = font.mineFace;
        int n = mine_font_shape(face, text.data() + i, count, glyphs, inlineCapacity, nullptr);
        if (n <= 0)
            mineRaise(NSInternalInconsistencyException, @"Could not shape text run");
        std::vector<mine_glyph> overflow;
        if (n > inlineCapacity) {
            overflow.resize(n);
            glyphs = overflow.data();
            if (mine_font_shape(face, text.data() + i, count, glyphs, n, nullptr) != n)
                mineRaise(NSInternalInconsistencyException, @"Inconsistent glyph count");
        }
        std::stable_sort(glyphs, glyphs + n,
                         [](auto &a, auto &b) { return a.cluster < b.cluster; });
        NSAffineTransformStruct transform = font.mineTextTransform;
        double scale = std::hypot(transform.m11,transform.m12);
        for (int g = 0; g < n;) {
            int next = g;
            double width = 0;
            while (next < n && glyphs[next].cluster == glyphs[g].cluster)
                width += glyphs[next++].xAdvance;
            NSUInteger first = i + glyphs[g].cluster,
                       end = next < n ? i + glyphs[next].cluster : stop;
            out.push_back({{first, end - first},
                           {glyphIndex, (NSUInteger)(next - g)},
                           std::abs(width)*scale,
                           height,
                           breaks[end],
                           text[first] == ' '});
            glyphIndex += next - g;
            g = next;
        }
        i = stop;
    }
    return glyphIndex;
}
size_t lineEnd(const std::vector<Cluster> &clusters, size_t first, double available, NSLineBreakMode mode) {
    double width = 0;
    size_t opportunity = first;
    bool wraps = mode == NSLineBreakByWordWrapping || mode == NSLineBreakByCharWrapping;
    for (size_t i = first; i < clusters.size(); ++i) {
        const auto &c = clusters[i];
        if (wraps && i > first && !c.space && c.width > 0 && width + c.width > available)
            return opportunity > first ? opportunity : i;
        width += c.width;
        if (c.breakAfter == 2)
            return i + 1;
        if (c.breakAfter && mode == NSLineBreakByWordWrapping)
            opportunity = i + 1;
    }
    return clusters.size();
}
} // namespace
@implementation NSLayoutManager {
    __weak NSTextStorage *_storage;
    __weak NSTextLayoutManager *_modernLayout;
    __weak id _delegate;
    NSMutableArray *_containers;
    std::vector<Cluster> _clusters;
    std::vector<Line> _lines;
    std::vector<NSRange> _containerRanges;
    std::vector<NSRect> _containerUsedRects;
    NSUInteger _glyphCount;
    BOOL _valid, _usesFontLeading, _allowsNonContiguousLayout, _showsInvisibleCharacters, _showsControlCharacters;
    CGFloat _hyphenationFactor;
}
- (instancetype)init {
    if ((self = [super init])) {
        _containers = [NSMutableArray new];
        _usesFontLeading = YES;
        _typesetterBehavior = NSTypesetterLatestBehavior;
    }
    return self;
}
- (id)delegate { return _delegate; }
- (void)setDelegate:(id)delegate { _delegate = delegate; }
- (BOOL)usesFontLeading { return _usesFontLeading; }
- (void)setUsesFontLeading:(BOOL)flag { _usesFontLeading = !!flag; _valid = NO; }
- (BOOL)allowsNonContiguousLayout { return _allowsNonContiguousLayout; }
- (void)setAllowsNonContiguousLayout:(BOOL)flag { _allowsNonContiguousLayout = !!flag; }
- (BOOL)showsInvisibleCharacters { return _showsInvisibleCharacters; }
- (void)setShowsInvisibleCharacters:(BOOL)flag { _showsInvisibleCharacters = !!flag; }
- (BOOL)showsControlCharacters { return _showsControlCharacters; }
- (void)setShowsControlCharacters:(BOOL)flag { _showsControlCharacters = !!flag; }
- (CGFloat)hyphenationFactor { return _hyphenationFactor; }
- (void)setHyphenationFactor:(CGFloat)factor { _hyphenationFactor = factor; }
- (void)setTypesetterBehavior:(NSTypesetterBehavior)behavior {
    if (_typesetterBehavior == behavior) return;
    _typesetterBehavior = behavior;
    [self mineInvalidateLayout];
}
- (CGFloat)defaultLineHeightForFont:(NSFont *)font {
    if (!font) font = [NSFont systemFontOfSize:0];
    return ceil(font.ascender - font.descender + (_usesFontLeading ? font.leading : 0));
}
- (CGFloat)defaultBaselineOffsetForFont:(NSFont *)font {
    if (!font) font = [NSFont systemFontOfSize:0];
    return ceil(font.ascender);
}
- (void)setTextStorage:(NSTextStorage *)storage {
    if (_storage == storage) return;
    if (storage) [storage addLayoutManager:self];
    else [_storage removeLayoutManager:self];
}
- (instancetype)initWithCoder:(NSCoder *)coder {
    if ((self=[self init])) {
        NSTextStorage *storage=[coder decodeObjectForKey:@"NSTextStorage"];
        if (storage) [storage addLayoutManager:self];
        for (NSTextContainer *container in [coder decodeObjectForKey:@"NSTextContainers"])
            [self addTextContainer:container];
    }
    return self;
}
- (NSTextStorage *)textStorage {
    return _storage;
}
- (void)mineAttachStorage:(NSTextStorage *)storage {
    _storage = storage;
    _valid = NO;
}
- (void)mineAttachModernLayoutManager:(NSTextLayoutManager *)manager {
    _modernLayout = manager;
    [self mineInvalidateLayout];
}
- (NSArray *)textContainers {
    return [[_containers copy] autorelease];
}
- (void)addTextContainer:(NSTextContainer *)container {
    if (!container || [container mineBackingLayoutManager] == self)
        return;
    [self insertTextContainer:container atIndex:_containers.count];
}
- (void)insertTextContainer:(NSTextContainer *)container atIndex:(NSUInteger)index {
    if (!container || index > _containers.count)
        mineRaise(NSInvalidArgumentException, @"Invalid text container insertion");
    if ([container mineBackingLayoutManager] == self) return;
    [container retain];
    NSLayoutManager *previous = [container mineBackingLayoutManager];
    if (previous)
        [previous removeTextContainerAtIndex:[previous.textContainers
                                                 indexOfObjectIdenticalTo:container]];
    [_containers insertObject:container atIndex:index];
    [container mineAttachManager:self];
    [container.textView mineAttachTextContainer:container];
    [container release];
    _valid = NO;
}
- (void)replaceTextStorage:(NSTextStorage *)storage {
    if (!storage || storage == _storage) return;
    [storage addLayoutManager:self];
    for (NSTextContainer *container in _containers)
        [container.textView mineAttachTextContainer:container];
}
- (void)removeTextContainerAtIndex:(NSUInteger)i {
    [_containers[i] mineAttachManager:nil];
    [_containers removeObjectAtIndex:i];
    _valid = NO;
}
- (void)mineInvalidateLayout {
    _valid = NO;
    for (NSTextContainer *container in _containers)
        [container.textView mineTextLayoutChanged];
}
- (void)mineLayout {
    if (_valid)
        return;
    _clusters.clear();
    _lines.clear();
    _containerRanges.clear();
    _containerUsedRects.clear();
    _glyphCount = buildClusters([_modernLayout mineTextForLayout:_storage] ?: _storage, _clusters);
    size_t first = 0;
    NSUInteger glyph = 0;
    for (NSTextContainer *container in _containers) {
        NSUInteger from = glyph, count = 0;
        NSSize size = container.containerSize;
        double y = 0, width = size.width > 0 ? size.width : 1e7, usedWidth = 0;
        const double padding = container.lineFragmentPadding;
        while (first < _clusters.size() &&
               (!container.maximumNumberOfLines || count < container.maximumNumberOfLines)) {
            size_t end = lineEnd(_clusters, first, width - 2 * padding, container.lineBreakMode);
            double h = 0, advance = 0;
            for (size_t i = first; i < end; ++i) {
                h = std::max(h, _clusters[i].height);
                advance += _clusters[i].width;
            }
            if (size.height > 0 && y + h > size.height)
                break;
            NSUInteger next = NSMaxRange(_clusters[end - 1].glyphs);
            _lines.push_back({{glyph, next - glyph}, NSMakeRect(0, y, width, h), advance});
            double lineWidth = advance + 2 * padding;
            if (container.lineBreakMode >= NSLineBreakByClipping) lineWidth = std::min(lineWidth, width);
            usedWidth = std::max(usedWidth, lineWidth);
            y += h;
            first = end;
            glyph = next;
            ++count;
        }
        _containerRanges.push_back({from, glyph - from});
        _containerUsedRects.push_back(NSMakeRect(0, 0, usedWidth, y));
    }
    _valid = YES;
}
- (NSUInteger)numberOfGlyphs {
    [self mineLayout];
    return _glyphCount;
}
- (void)ensureLayoutForTextContainer:(NSTextContainer *)container {
    if ([container mineBackingLayoutManager] == self) [self mineLayout];
}
- (void)ensureLayoutForBoundingRect:(NSRect)rect inTextContainer:(NSTextContainer *)container {
    [self ensureLayoutForTextContainer:container];
}
- (void)ensureLayoutForCharacterRange:(NSRange)range {
    mineCheckRange(range, _storage.length);
    [self mineLayout];
}
- (void)ensureGlyphsForCharacterRange:(NSRange)range {
    [self ensureLayoutForCharacterRange:range];
}
- (void)ensureLayoutForGlyphRange:(NSRange)range {
    mineCheckRange(range, self.numberOfGlyphs);
}
- (void)getFirstUnlaidCharacterIndex:(NSUInteger *)character glyphIndex:(NSUInteger *)glyph {
    // These two queries report existing layout without laying out more text.
    NSUInteger end = _valid && !_containerRanges.empty() ? NSMaxRange(_containerRanges.back()) : 0;
    if (glyph) *glyph = end;
    if (character) {
        if (end == 0) *character = 0;
        else if (end == _glyphCount) *character = _storage.length;
        else *character = clusterForGlyph(_clusters, end)->characters.location;
    }
}
- (NSUInteger)firstUnlaidCharacterIndex {
    NSUInteger result;
    [self getFirstUnlaidCharacterIndex:&result glyphIndex:NULL];
    return result;
}
- (NSUInteger)firstUnlaidGlyphIndex {
    NSUInteger result;
    [self getFirstUnlaidCharacterIndex:NULL glyphIndex:&result];
    return result;
}
- (NSUInteger)characterIndexForGlyphAtIndex:(NSUInteger)glyph {
    return [self characterRangeForGlyphRange:NSMakeRange(glyph, 1) actualGlyphRange:NULL].location;
}
- (NSUInteger)glyphIndexForCharacterAtIndex:(NSUInteger)character {
    return [self glyphRangeForCharacterRange:NSMakeRange(character, 1) actualCharacterRange:NULL].location;
}
- (NSTextContainer *)textContainerForGlyphAtIndex:(NSUInteger)glyph effectiveRange:(NSRangePointer)range {
    [self mineLayout];
    for (NSUInteger i = 0; i < _containerRanges.size(); ++i) {
        if (NSLocationInRange(glyph, _containerRanges[i])) {
            if (range) *range = _containerRanges[i];
            return _containers[i];
        }
    }
    if (range) *range = NSMakeRange(NSNotFound, 0);
    return nil;
}
- (NSRect)usedRectForTextContainer:(NSTextContainer *)container {
    if (!_valid) return NSZeroRect;
    NSUInteger index = [_containers indexOfObjectIdenticalTo:container];
    return index == NSNotFound ? NSZeroRect : _containerUsedRects[index];
}
- (NSUInteger)mineFirstCharacterForVerticalOffset:(CGFloat)offset inTextContainer:(NSTextContainer *)container {
    NSRange glyphs = [self glyphRangeForTextContainer:container];
    if (!glyphs.length || glyphs.location == NSNotFound) return NSNotFound;
    auto lineForGlyph = [](const Line &line, NSUInteger glyph) { return NSMaxRange(line.glyphs) <= glyph; };
    auto first = std::lower_bound(_lines.begin(), _lines.end(), glyphs.location, lineForGlyph);
    auto end = std::lower_bound(first, _lines.end(), NSMaxRange(glyphs), lineForGlyph);
    auto visible = std::lower_bound(first, end, offset,
        [](const Line &line, CGFloat y) { return NSMaxY(line.rect) <= y; });
    return visible == end ? NSNotFound : [self characterIndexForGlyphAtIndex:visible->glyphs.location];
}
- (NSRange)glyphRangeForTextContainer:(NSTextContainer *)container {
    [self mineLayout];
    NSUInteger i = [_containers indexOfObjectIdenticalTo:container];
    return i == NSNotFound ? NSMakeRange(NSNotFound, 0) : _containerRanges[i];
}
- (NSRect)lineFragmentRectForGlyphAtIndex:(NSUInteger)index effectiveRange:(NSRangePointer)range {
    [self mineLayout];
    auto it =
        std::lower_bound(_lines.begin(), _lines.end(), index,
                         [](const Line &l, NSUInteger i) { return NSMaxRange(l.glyphs) <= i; });
    if (it == _lines.end())
        mineRaise(NSRangeException, @"Glyph is outside the laid-out text");
    if (range)
        *range = it->glyphs;
    return it->rect;
}
- (NSRange)glyphRangeForCharacterRange:(NSRange)range actualCharacterRange:(NSRangePointer)actual {
    [self mineLayout];
    mineCheckRange(range, _storage.length);
    auto find = [&](NSUInteger character) {
        return std::lower_bound(_clusters.begin(), _clusters.end(), character,
            [](const Cluster &cluster, NSUInteger index) { return NSMaxRange(cluster.characters) <= index; });
    };
    if (!range.length) {
        if (actual) *actual = range;
        return NSMakeRange(range.location ? NSMaxRange(find(range.location - 1)->glyphs) : 0, 0);
    }
    auto first = find(range.location);
    auto last = find(NSMaxRange(range) - 1);
    if (actual) *actual = NSUnionRange(first->characters, last->characters);
    return NSUnionRange(first->glyphs, last->glyphs);
}
- (NSRange)characterRangeForGlyphRange:(NSRange)r actualGlyphRange:(NSRangePointer)actual {
    [self mineLayout];
    mineCheckRange(r, _glyphCount);
    auto first = clusterForGlyph(_clusters, r.location);
    if (!r.length) {
        if (actual)
            *actual = r;
        return NSMakeRange(first == _clusters.end() ? _storage.length : first->characters.location,
                           0);
    }
    auto last = clusterForGlyph(_clusters, NSMaxRange(r) - 1);
    if (actual)
        *actual = NSUnionRange(first->glyphs, last->glyphs);
    return NSUnionRange(first->characters, last->characters);
}
- (NSRect)boundingRectForGlyphRange:(NSRange)range inTextContainer:(NSTextContainer *)container {
    NSRange containerRange = [self glyphRangeForTextContainer:container];
    mineCheckRange(range, _glyphCount);
    if (containerRange.location == NSNotFound) return NSZeroRect;
    range = NSIntersectionRange(range, containerRange);
    if (!range.length) return NSZeroRect;

    NSRect result = NSZeroRect;
    auto line = std::lower_bound(_lines.begin(), _lines.end(), range.location,
        [](const Line &fragment, NSUInteger glyph) { return NSMaxRange(fragment.glyphs) <= glyph; });
    for (; line != _lines.end() && line->glyphs.location < NSMaxRange(range); ++line) {
        NSRange part = NSIntersectionRange(range, line->glyphs);
        auto start = clusterForGlyph(_clusters, line->glyphs.location);
        auto first = clusterForGlyph(_clusters, part.location);
        auto after = clusterForGlyph(_clusters, NSMaxRange(part) - 1) + 1;
        CGFloat x = container.lineFragmentPadding, width = 0;
        for (auto cluster = start; cluster != first; ++cluster) x += cluster->width;
        for (auto cluster = first; cluster != after; ++cluster) width += cluster->width;
        NSTextAlignment alignment = container.textView.alignment;
        if (alignment == NSTextAlignmentCenter || alignment == NSTextAlignmentRight) {
            CGFloat usedWidth = line->advance + 2 * container.lineFragmentPadding;
            CGFloat slack = std::max((CGFloat)0, NSWidth(line->rect) - usedWidth);
            x += alignment == NSTextAlignmentCenter ? slack / 2 : slack;
        }
        if (width > 0)
            result = NSUnionRect(result, NSMakeRect(NSMinX(line->rect) + x, NSMinY(line->rect),
                                                   width, NSHeight(line->rect)));
    }
    return result;
}
- (void)dealloc {
    for (NSTextContainer *container in _containers)
        [container mineAttachManager:nil];
    [_containers release];
    [super dealloc];
}
@end
