/* SPDX-License-Identifier: MIT */
#import "MineTextContent.h"
#include <limits.h>

@interface MineTextLocation : NSObject <NSTextLocation, NSSecureCoding> {
@public
    NSUUID *document;
    NSUInteger index;
}
- (instancetype)initWithDocument:(NSUUID *)owner index:(NSUInteger)value;
@end

@implementation MineTextLocation
+ (BOOL)supportsSecureCoding { return YES; }
- (instancetype)initWithDocument:(NSUUID *)owner index:(NSUInteger)value {
    if ((self = [super init])) {
        document = [owner retain];
        index = value;
    }
    return self;
}
- (instancetype)initWithCoder:(NSCoder *)coder {
    NSString *identifier = [coder decodeObjectOfClass:NSString.class forKey:@"NSDocumentIdentity"];
    NSUUID *owner = [[[NSUUID alloc] initWithUUIDString:identifier] autorelease];
    int64_t value = [coder decodeInt64ForKey:@"NSTextLocationIndex"];
    if (!owner || value < 0) { [self release]; return nil; }
    return [self initWithDocument:owner index:(NSUInteger)value];
}
- (void)encodeWithCoder:(NSCoder *)coder {
    [coder encodeObject:document.UUIDString forKey:@"NSDocumentIdentity"];
    [coder encodeInt64:(int64_t)index forKey:@"NSTextLocationIndex"];
}
- (NSComparisonResult)compare:(id<NSTextLocation>)other {
    if (![other isKindOfClass:MineTextLocation.class] || ![((MineTextLocation *)other)->document isEqual:document])
        [NSException raise:NSInvalidArgumentException format:@"Text locations belong to different documents"];
    NSUInteger value = ((MineTextLocation *)other)->index;
    return index < value ? NSOrderedAscending : index > value ? NSOrderedDescending : NSOrderedSame;
}
- (void)dealloc {
    [document release];
    [super dealloc];
}
@end

@implementation NSTextElement
- (instancetype)init { return [self initWithTextContentManager:nil]; }
- (instancetype)initWithTextContentManager:(NSTextContentManager *)manager {
    if ((self = [super init])) _textContentManager = manager;
    return self;
}
- (NSArray *)childElements { return @[]; }
- (NSTextElement *)parentElement { return nil; }
- (BOOL)isRepresentedElement { return self.elementRange != nil; }
- (void)dealloc {
    [_elementRange release];
    [super dealloc];
}
@end

@implementation NSTextParagraph
- (instancetype)initWithAttributedString:(NSAttributedString *)string {
    if ((self = [super initWithTextContentManager:nil])) {
        _attributedString = [string copy] ?: [[NSAttributedString alloc] initWithString:@""];
    }
    return self;
}
- (NSTextRange *)paragraphContentRange {
    NSTextContentStorage *storage = (id)self.textContentManager;
    if (![storage isKindOfClass:NSTextContentStorage.class]) return self.elementRange;
    NSRange range = [storage mineCharacterRangeForTextRange:self.elementRange];
    if (range.location == NSNotFound) return nil;
    NSString *string = self.attributedString.string;
    if (string.length) {
        unichar last = [string characterAtIndex:string.length - 1];
        if (last == '\n' || last == '\r' || last == 0x2029) {
            --range.length;
            if (last == '\n' && string.length > 1 && [string characterAtIndex:string.length - 2] == '\r')
                --range.length;
        }
    }
    return [storage mineTextRangeForCharacterRange:range];
}
- (NSTextRange *)paragraphSeparatorRange {
    NSTextContentStorage *storage = (id)self.textContentManager;
    if (![storage isKindOfClass:NSTextContentStorage.class]) return nil;
    NSRange content = [storage mineCharacterRangeForTextRange:self.paragraphContentRange];
    NSRange full = [storage mineCharacterRangeForTextRange:self.elementRange];
    if (content.location == NSNotFound || content.length == full.length) return nil;
    return [storage mineTextRangeForCharacterRange:NSMakeRange(NSMaxRange(content), full.length - content.length)];
}
- (void)dealloc {
    [_attributedString release];
    [super dealloc];
}
@end

@implementation NSTextContentManager {
    NSMutableArray<NSTextLayoutManager *> *_managers;
    NSTextLayoutManager *_primary;
    NSUInteger _editingDepth;
}
+ (BOOL)supportsSecureCoding { return YES; }
- (instancetype)init {
    if ((self = [super init])) {
        _managers = [NSMutableArray new];
        _automaticallySynchronizesTextLayoutManagers = YES;
        _automaticallySynchronizesToBackingStore = YES;
    }
    return self;
}
- (instancetype)initWithCoder:(NSCoder *)coder {
    if ((self = [self init])) {
        if ([coder containsValueForKey:@"NSAutoLayoutSync"])
            _automaticallySynchronizesTextLayoutManagers = [coder decodeBoolForKey:@"NSAutoLayoutSync"];
        if ([coder containsValueForKey:@"NSAutoStorageSync"])
            _automaticallySynchronizesToBackingStore = [coder decodeBoolForKey:@"NSAutoStorageSync"];
    }
    return self;
}
- (void)encodeWithCoder:(NSCoder *)coder {
    [coder encodeBool:_automaticallySynchronizesTextLayoutManagers forKey:@"NSAutoLayoutSync"];
    [coder encodeBool:_automaticallySynchronizesToBackingStore forKey:@"NSAutoStorageSync"];
}
- (NSArray *)textLayoutManagers { return [[_managers copy] autorelease]; }
- (NSTextLayoutManager *)primaryTextLayoutManager { return _primary; }
- (void)setPrimaryTextLayoutManager:(NSTextLayoutManager *)manager {
    _primary = [_managers indexOfObjectIdenticalTo:manager] != NSNotFound ? manager : nil;
}
- (void)addTextLayoutManager:(NSTextLayoutManager *)manager {
    if (!manager || manager.textContentManager == self) return;
    [manager retain];
    [manager.textContentManager removeTextLayoutManager:manager];
    [_managers addObject:manager];
    [manager mineAttachTextContentManager:self];
    [manager release];
}
- (void)removeTextLayoutManager:(NSTextLayoutManager *)manager {
    if (manager.textContentManager != self) return;
    if (_primary == manager) self.primaryTextLayoutManager = nil;
    [manager mineAttachTextContentManager:nil];
    [_managers removeObjectIdenticalTo:manager];
}
- (BOOL)hasEditingTransaction { return _editingDepth != 0; }
- (void)performEditingTransactionUsingBlock:(void (^)(void))transaction {
    if (!transaction) return;
    if (!_editingDepth) [self willChangeValueForKey:@"hasEditingTransaction"];
    ++_editingDepth;
    if (_editingDepth == 1) [self didChangeValueForKey:@"hasEditingTransaction"];
    @try {
        transaction();
    } @finally {
        if (_editingDepth == 1) [self willChangeValueForKey:@"hasEditingTransaction"];
        if (!--_editingDepth) {
            [self didChangeValueForKey:@"hasEditingTransaction"];
            if (self.automaticallySynchronizesTextLayoutManagers) [self synchronizeTextLayoutManagers:nil];
            if (self.automaticallySynchronizesToBackingStore) [self synchronizeToBackingStore:nil];
        }
    }
}
- (void)synchronizeTextLayoutManagers:(void (^)(NSError *))completion {
    if (self.hasEditingTransaction) {
        if (completion) completion([NSError errorWithDomain:NSCocoaErrorDomain code:512 userInfo:nil]);
        return;
    }
    for (NSTextLayoutManager *manager in self.textLayoutManagers) [manager mineTextBackingChanged];
    if (completion) completion(nil);
}
- (void)synchronizeToBackingStore:(void (^)(NSError *))completion {
    if (completion) completion(self.hasEditingTransaction
        ? [NSError errorWithDomain:NSCocoaErrorDomain code:512 userInfo:nil] : nil);
}
- (NSTextRange *)documentRange { [self doesNotRecognizeSelector:_cmd]; return nil; }
- (id<NSTextLocation>)enumerateTextElementsFromLocation:(id<NSTextLocation>)location
    options:(NSTextContentManagerEnumerationOptions)options usingBlock:(BOOL (^)(NSTextElement *))block {
    [self doesNotRecognizeSelector:_cmd];
    return nil;
}
- (void)replaceContentsInRange:(NSTextRange *)range withTextElements:(NSArray<NSTextElement *> *)elements {
    [self doesNotRecognizeSelector:_cmd];
}
- (NSArray<NSTextElement *> *)textElementsForRange:(NSTextRange *)range {
    if (!range || range.empty) return @[];
    NSMutableArray *elements = [NSMutableArray array];
    [self enumerateTextElementsFromLocation:range.location options:0 usingBlock:^BOOL(NSTextElement *element) {
        if (![element.elementRange intersectsWithTextRange:range]) return NO;
        [elements addObject:element];
        return YES;
    }];
    return [[elements copy] autorelease];
}
- (void)recordEditActionInRange:(NSTextRange *)originalRange newTextRange:(NSTextRange *)newRange {
    if (!self.hasEditingTransaction && self.automaticallySynchronizesTextLayoutManagers)
        [self synchronizeTextLayoutManagers:nil];
}
- (NSTextStorage *)mineTextStorageForLayout { return nil; }
- (void)dealloc {
    for (NSTextLayoutManager *manager in _managers) [manager mineAttachTextContentManager:nil];
    [_managers release];
    [super dealloc];
}
@end

static BOOL paragraphSeparator(unichar value) {
    return value == '\r' || value == '\n' || value == 0x2029;
}

static NSRange paragraphAtIndex(NSString *text, NSUInteger index) {
    NSUInteger start = index, length = text.length;
    if (start && [text characterAtIndex:start] == '\n' &&
        [text characterAtIndex:start - 1] == '\r') --start;
    while (start && !paragraphSeparator([text characterAtIndex:start - 1])) --start;
    NSUInteger end = index;
    while (end < length && !paragraphSeparator([text characterAtIndex:end])) ++end;
    if (end < length && [text characterAtIndex:end++] == '\r' &&
        end < length && [text characterAtIndex:end] == '\n') ++end;
    return NSMakeRange(start, end - start);
}

@implementation NSTextContentStorage {
    NSUUID *_documentIdentity;
    NSTextStorage *_textStorage;
    NSTextStorage *_detachedBacking;
    NSAttributedString *_snapshot;
}
@dynamic delegate;
- (instancetype)init {
    if ((self = [super init])) {
        _documentIdentity = [NSUUID new];
        _textStorage = [[NSTextStorage alloc] initWithString:@""];
        _textStorage.textStorageObserver = self;
    }
    return self;
}
- (NSTextStorage *)textStorage { return _textStorage; }
- (void)setTextStorage:(NSTextStorage *)storage {
    if (_textStorage == storage) return;
    [storage retain];
    if (storage.textStorageObserver && storage.textStorageObserver != self)
        storage.textStorageObserver.textStorage = nil;
    _textStorage.textStorageObserver = nil;
    [_textStorage release];
    _textStorage = storage;
    storage.textStorageObserver = self;
    [_snapshot release];
    _snapshot = nil;
    [self synchronizeTextLayoutManagers:nil];
}
- (NSTextStorage *)mineTextStorageForLayout {
    if (_textStorage) return _textStorage;
    if (!_detachedBacking) _detachedBacking = [[NSTextStorage alloc] initWithString:@""];
    return _detachedBacking;
}
- (NSAttributedString *)attributedString {
    if (!_snapshot) _snapshot = [[self mineTextStorageForLayout] copy];
    return [[_snapshot retain] autorelease];
}
- (void)setAttributedString:(NSAttributedString *)string {
    NSAttributedString *value = string ?: [[[NSAttributedString alloc] initWithString:@""] autorelease];
    [[self mineTextStorageForLayout] setAttributedString:value];
    [_snapshot release];
    _snapshot = nil;
    if (!self.hasEditingTransaction && self.automaticallySynchronizesTextLayoutManagers)
        [self synchronizeTextLayoutManagers:nil];
}
- (id<NSTextLocation>)mineLocationAtIndex:(NSUInteger)index {
    return [[[MineTextLocation alloc] initWithDocument:_documentIdentity index:index] autorelease];
}
- (NSUInteger)mineIndexForLocation:(id<NSTextLocation>)location {
    if (![location isKindOfClass:MineTextLocation.class]) return NSNotFound;
    MineTextLocation *value = (id)location;
    return [value->document isEqual:_documentIdentity] ? value->index : NSNotFound;
}
- (NSTextRange *)mineTextRangeForCharacterRange:(NSRange)range {
    return [[[NSTextRange alloc] initWithLocation:[self mineLocationAtIndex:range.location]
        endLocation:[self mineLocationAtIndex:NSMaxRange(range)]] autorelease];
}
- (NSRange)mineCharacterRangeForTextRange:(NSTextRange *)range {
    NSUInteger start = [self mineIndexForLocation:range.location];
    NSUInteger end = [self mineIndexForLocation:range.endLocation];
    if (start == NSNotFound || end == NSNotFound || start > end ||
        end > [self mineTextStorageForLayout].length) return NSMakeRange(NSNotFound, 0);
    return NSMakeRange(start, end - start);
}
- (NSTextRange *)documentRange {
    return [self mineTextRangeForCharacterRange:NSMakeRange(0, [self mineTextStorageForLayout].length)];
}
- (id<NSTextLocation>)locationFromLocation:(id<NSTextLocation>)location withOffset:(NSInteger)offset {
    NSUInteger current = [self mineIndexForLocation:location];
    NSUInteger end = [self mineTextStorageForLayout].length;
    if (current == NSNotFound || current > end) return nil;
    if (offset < 0) {
        NSUInteger distance = (NSUInteger)(-(offset + 1)) + 1;
        return distance <= current ? [self mineLocationAtIndex:current - distance] : nil;
    }
    return (NSUInteger)offset <= end - current ? [self mineLocationAtIndex:current + offset] : nil;
}
- (NSInteger)offsetFromLocation:(id<NSTextLocation>)from toLocation:(id<NSTextLocation>)to {
    NSUInteger start = [self mineIndexForLocation:from], end = [self mineIndexForLocation:to];
    if (start == NSNotFound || end == NSNotFound || start > LONG_MAX || end > LONG_MAX) return NSNotFound;
    return (NSInteger)end - (NSInteger)start;
}
- (NSAttributedString *)attributedStringForTextElement:(NSTextElement *)element {
    return [element isKindOfClass:NSTextParagraph.class] ? [(NSTextParagraph *)element attributedString] : nil;
}
- (NSTextElement *)textElementForAttributedString:(NSAttributedString *)string {
    return [[[NSTextParagraph alloc] initWithAttributedString:string] autorelease];
}
- (id<NSTextLocation>)enumerateTextElementsFromLocation:(id<NSTextLocation>)location
    options:(NSTextContentManagerEnumerationOptions)options usingBlock:(BOOL (^)(NSTextElement *))block {
    BOOL reverse = (options & NSTextContentManagerEnumerationOptionsReverse) != 0;
    NSAttributedString *snapshot = self.attributedString;
    NSUInteger edge = location ? [self mineIndexForLocation:location] : reverse ? snapshot.length : 0;
    if (!block || edge == NSNotFound || edge > snapshot.length) return nil;
    NSString *text = snapshot.string;
    if (reverse && edge) {
        NSRange paragraph = paragraphAtIndex(text, edge - 1);
        if (NSMaxRange(paragraph) > edge) edge = paragraph.location;
    }
    id<NSTextLocation> result = nil;
    while (reverse ? edge > 0 : edge < snapshot.length) {
        NSRange enclosing = paragraphAtIndex(text, reverse ? edge - 1 : edge);
        edge = reverse ? enclosing.location : NSMaxRange(enclosing);
        id<NSTextContentStorageDelegate> delegate = self.delegate;
        NSTextParagraph *paragraph = nil;
        if ([delegate respondsToSelector:@selector(textContentStorage:textParagraphWithRange:)])
            paragraph = [delegate textContentStorage:self textParagraphWithRange:enclosing];
        if (paragraph.attributedString.length != enclosing.length)
            paragraph = (id)[self textElementForAttributedString:[snapshot attributedSubstringFromRange:enclosing]];
        paragraph.textContentManager = self;
        paragraph.elementRange = [self mineTextRangeForCharacterRange:enclosing];
        if ([delegate respondsToSelector:@selector(textContentManager:shouldEnumerateTextElement:options:)] &&
            ![delegate textContentManager:self shouldEnumerateTextElement:paragraph options:options]) continue;
        result = reverse ? paragraph.elementRange.location : paragraph.elementRange.endLocation;
        if (!block(paragraph)) break;
    }
    return result;
}
- (void)mineReplaceTextRange:(NSTextRange *)range withAttributedString:(NSAttributedString *)string {
    NSRange characters = [self mineCharacterRangeForTextRange:range];
    if (characters.location == NSNotFound || !string)
        [NSException raise:NSInvalidArgumentException format:@"Invalid text replacement range or content"];
    [[self mineTextStorageForLayout] replaceCharactersInRange:characters withAttributedString:string];
    [_snapshot release];
    _snapshot = nil;
    [self recordEditActionInRange:range newTextRange:
        [self mineTextRangeForCharacterRange:NSMakeRange(characters.location, string.length)]];
}
- (void)replaceContentsInRange:(NSTextRange *)range withTextElements:(NSArray<NSTextElement *> *)elements {
    NSMutableAttributedString *replacement = [[[NSMutableAttributedString alloc] initWithString:@""] autorelease];
    for (NSTextElement *element in elements) {
        NSAttributedString *string = [self attributedStringForTextElement:element];
        if (!string) [NSException raise:NSInvalidArgumentException format:@"Unsupported text element"];
        [replacement appendAttributedString:string];
    }
    [self mineReplaceTextRange:range withAttributedString:replacement];
}
- (void)processEditingForTextStorage:(NSTextStorage *)storage edited:(NSUInteger)mask
    range:(NSRange)range changeInLength:(NSInteger)delta invalidatedRange:(NSRange)invalidatedRange {
    [_snapshot release];
    _snapshot = nil;
    if (!self.hasEditingTransaction && self.automaticallySynchronizesTextLayoutManagers)
        [self synchronizeTextLayoutManagers:nil];
}
- (void)performEditingTransactionForTextStorage:(NSTextStorage *)storage usingBlock:(void (^)(void))block {
    [self performEditingTransactionUsingBlock:block];
}
- (instancetype)initWithCoder:(NSCoder *)coder {
    if ((self = [super initWithCoder:coder])) {
        NSString *identifier = [coder decodeObjectOfClass:NSString.class forKey:@"NSDocumentIdentity"];
        NSUUID *identity = identifier ? [[[NSUUID alloc] initWithUUIDString:identifier] autorelease] : nil;
        if (identity) { [_documentIdentity release]; _documentIdentity = [identity retain]; }
        NSAttributedString *value = [coder decodeObjectOfClass:NSAttributedString.class forKey:@"NSAttributedString"];
        if (value) self.attributedString = value;
    }
    return self;
}
- (void)encodeWithCoder:(NSCoder *)coder {
    [super encodeWithCoder:coder];
    [coder encodeObject:_documentIdentity.UUIDString forKey:@"NSDocumentIdentity"];
    [coder encodeObject:self.attributedString forKey:@"NSAttributedString"];
}
- (void)dealloc {
    _textStorage.textStorageObserver = nil;
    [_textStorage release];
    [_detachedBacking release];
    [_snapshot release];
    [_documentIdentity release];
    [super dealloc];
}
@end
