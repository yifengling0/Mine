/* SPDX-License-Identifier: MIT */
#import <AppKit/NSTextRange.h>
#import <AppKit/NSTextSelection.h>
#import <AppKit/NSTextSelectionNavigation.h>
#import <AppKit/NSColor.h>
#import <AppKit/NSFont.h>
#import <AppKit/NSParagraphStyle.h>
#include <math.h>

@implementation NSTextRange {
    id<NSTextLocation> _location, _endLocation;
}
@synthesize location = _location, endLocation = _endLocation;

- (instancetype)initWithLocation:(id<NSTextLocation>)location endLocation:(id<NSTextLocation>)endLocation {
    if (!(self = [super init])) return nil;
    if (!location || (endLocation && [location compare:endLocation] == NSOrderedDescending)) {
        [self release];
        return nil;
    }
    _location = [location retain];
    _endLocation = [(endLocation ?: location) retain];
    return self;
}

- (instancetype)initWithLocation:(id<NSTextLocation>)location {
    return [self initWithLocation:location endLocation:nil];
}

- (void)dealloc {
    [_location release];
    [_endLocation release];
    [super dealloc];
}

- (BOOL)isEmpty {
    return [_location compare:_endLocation] == NSOrderedSame;
}

- (BOOL)isEqualToTextRange:(NSTextRange *)range {
    return range && [_location compare:range.location] == NSOrderedSame &&
           [_endLocation compare:range.endLocation] == NSOrderedSame;
}

- (BOOL)containsLocation:(id<NSTextLocation>)location {
    return location && [_location compare:location] != NSOrderedDescending &&
           [location compare:_endLocation] == NSOrderedAscending;
}

- (BOOL)containsRange:(NSTextRange *)range {
    return range && [_location compare:range.location] != NSOrderedDescending &&
           [_endLocation compare:range.endLocation] != NSOrderedAscending;
}

- (BOOL)intersectsWithTextRange:(NSTextRange *)range {
    return range && !self.empty && !range.empty &&
           [_location compare:range.endLocation] == NSOrderedAscending &&
           [range.location compare:_endLocation] == NSOrderedAscending;
}

- (instancetype)textRangeByIntersectingWithTextRange:(NSTextRange *)range {
    if (![self intersectsWithTextRange:range]) return nil;
    id<NSTextLocation> start = [_location compare:range.location] == NSOrderedAscending ? range.location : _location;
    id<NSTextLocation> end = [_endLocation compare:range.endLocation] == NSOrderedAscending ? _endLocation : range.endLocation;
    return [[[[self class] alloc] initWithLocation:start endLocation:end] autorelease];
}

- (instancetype)textRangeByFormingUnionWithTextRange:(NSTextRange *)range {
    if (!range) return self;
    id<NSTextLocation> start = [_location compare:range.location] == NSOrderedDescending ? range.location : _location;
    id<NSTextLocation> end = [_endLocation compare:range.endLocation] == NSOrderedAscending ? range.endLocation : _endLocation;
    return [[[[self class] alloc] initWithLocation:start endLocation:end] autorelease];
}
@end

@implementation NSTextSelection
+ (BOOL)supportsSecureCoding { return YES; }
- (instancetype)initWithRanges:(NSArray *)ranges affinity:(NSTextSelectionAffinity)affinity
    granularity:(NSTextSelectionGranularity)granularity {
    if (!(self = [super init])) return nil;
    @try {
        if (!ranges.count) {
            [self release];
            return nil;
        }
        for (id range in ranges)
            if (![range isKindOfClass:NSTextRange.class])
                [NSException raise:NSInvalidArgumentException format:@"A text selection requires text ranges"];
        NSArray *ordered = [ranges sortedArrayUsingComparator:^NSComparisonResult(NSTextRange *a, NSTextRange *b) {
            return [a.location compare:b.location];
        }];
        NSMutableArray *normalized = [NSMutableArray arrayWithCapacity:ranges.count];
        for (NSTextRange *range in ordered) {
            NSTextRange *previous = normalized.lastObject;
            BOOL overlaps = previous && ([previous.endLocation compare:range.location] == NSOrderedDescending ||
                                         [previous.location compare:range.location] == NSOrderedSame);
            if (overlaps) normalized[normalized.count - 1] = [previous textRangeByFormingUnionWithTextRange:range];
            else [normalized addObject:range];
        }
        _textRanges = [normalized copy];
        _affinity = affinity;
        _granularity = granularity;
        _logical = YES;
        _typingAttributes = [@{} copy];
    } @catch (id error) {
        [self release];
        @throw;
    }
    return self;
}
- (instancetype)initWithRange:(NSTextRange *)range affinity:(NSTextSelectionAffinity)affinity
    granularity:(NSTextSelectionGranularity)granularity {
    return [self initWithRanges:range ? @[range] : @[] affinity:affinity granularity:granularity];
}
- (instancetype)initWithLocation:(id<NSTextLocation>)location affinity:(NSTextSelectionAffinity)affinity {
    NSTextRange *range = [[[NSTextRange alloc] initWithLocation:location] autorelease];
    return [self initWithRange:range affinity:affinity granularity:NSTextSelectionGranularityCharacter];
}
- (void)setSecondarySelectionLocation:(id<NSTextLocation>)location {
    [location retain];
    [_secondarySelectionLocation release];
    _secondarySelectionLocation = location;
    if (location) _logical = NO;
}
- (void)mineSetTransient:(BOOL)value { _transient = value; }
- (NSTextSelection *)textSelectionWithTextRanges:(NSArray *)ranges {
    NSTextSelection *copy = [[[[self class] alloc] initWithRanges:ranges affinity:self.affinity
        granularity:self.granularity] autorelease];
    copy.anchorPositionOffset = self.anchorPositionOffset;
    copy.secondarySelectionLocation = self.secondarySelectionLocation;
    copy.logical = self.logical;
    copy.typingAttributes = self.typingAttributes;
    copy->_transient = _transient;
    return copy;
}
- (instancetype)initWithCoder:(NSCoder *)coder {
    Class locationClass = NSClassFromString(@"MineTextLocation");
    NSSet *classes = [NSSet setWithObjects:NSArray.class, locationClass, nil];
    NSArray *locations = [coder decodeObjectOfClasses:classes forKey:@"NSTextSelectionLocations"];
    NSMutableArray *ranges = [NSMutableArray array];
    if (locations.count % 2) { [self release]; return nil; }
    for (NSUInteger index = 0; index < locations.count; index += 2) {
        if (![locations[index] isKindOfClass:locationClass] || ![locations[index+1] isKindOfClass:locationClass]) {
            [self release];
            return nil;
        }
        NSTextRange *range = [[[NSTextRange alloc] initWithLocation:locations[index]
            endLocation:locations[index+1]] autorelease];
        if (!range) { [self release]; return nil; }
        [ranges addObject:range];
    }
    if ((self = [self initWithRanges:ranges affinity:[coder decodeIntegerForKey:@"NSTextSelectionAffinity"]
        granularity:[coder decodeIntegerForKey:@"NSTextSelectionGranularity"]])) {
        self.anchorPositionOffset = [coder decodeDoubleForKey:@"NSTextSelectionAnchor"];
        self.secondarySelectionLocation = [coder decodeObjectOfClass:locationClass forKey:@"NSTextSelectionSecondary"];
        if ([coder containsValueForKey:@"NSTextSelectionLogical"])
            self.logical = [coder decodeBoolForKey:@"NSTextSelectionLogical"];
        NSSet *attributeClasses = [NSSet setWithObjects:NSDictionary.class, NSArray.class, NSString.class,
            NSNumber.class, NSNull.class, NSData.class, NSFont.class, NSColor.class, NSParagraphStyle.class, nil];
        NSDictionary *attributes = [coder decodeObjectOfClasses:attributeClasses forKey:@"NSTextSelectionTyping"];
        if ([attributes isKindOfClass:NSDictionary.class]) self.typingAttributes = attributes;
    }
    return self;
}
- (void)encodeWithCoder:(NSCoder *)coder {
    NSMutableArray *locations = [NSMutableArray arrayWithCapacity:self.textRanges.count * 2];
    for (NSTextRange *range in self.textRanges) {
        [locations addObject:range.location];
        [locations addObject:range.endLocation];
    }
    [coder encodeObject:locations forKey:@"NSTextSelectionLocations"];
    [coder encodeObject:self.secondarySelectionLocation forKey:@"NSTextSelectionSecondary"];
    [coder encodeInteger:self.affinity forKey:@"NSTextSelectionAffinity"];
    [coder encodeInteger:self.granularity forKey:@"NSTextSelectionGranularity"];
    [coder encodeDouble:self.anchorPositionOffset forKey:@"NSTextSelectionAnchor"];
    [coder encodeBool:self.logical forKey:@"NSTextSelectionLogical"];
    [coder encodeObject:self.typingAttributes forKey:@"NSTextSelectionTyping"];
}
- (void)dealloc {
    [_textRanges release];
    [_secondarySelectionLocation release];
    [_typingAttributes release];
    [super dealloc];
}
@end

@interface NSTextSelection (MineTransientSelection)
- (void)mineSetTransient:(BOOL)value;
@end

static NSTextRange *orderedTextRange(id<NSTextLocation> a, id<NSTextLocation> b) {
    if (!a || !b) return nil;
    if ([a compare:b] == NSOrderedDescending) return [[[NSTextRange alloc] initWithLocation:b endLocation:a] autorelease];
    return [[[NSTextRange alloc] initWithLocation:a endLocation:b] autorelease];
}

static id<NSTextLocation> nearestCaret(id<NSTextSelectionDataSource> source, id<NSTextLocation> location, CGFloat x) {
    if (!location) return nil;
    __block id<NSTextLocation> nearest = nil;
    __block CGFloat distance = INFINITY;
    [source enumerateCaretOffsetsInLineFragmentAtLocation:location
        usingBlock:^(CGFloat offset, id<NSTextLocation> candidate, BOOL leading, BOOL *stop) {
            CGFloat delta = fabs(offset - x);
            if (delta < distance) { distance = delta; nearest = candidate; }
            if (!delta) *stop = YES;
        }];
    return nearest ?: location;
}

@implementation NSTextSelectionNavigation
- (instancetype)initWithDataSource:(id<NSTextSelectionDataSource>)source {
    if ((self = [super init])) _textSelectionDataSource = source;
    return self;
}
- (void)flushLayoutCache { /* Navigation obtains current geometry from the data source. */ }
- (NSTextSelection *)mineSelection:(NSTextSelection *)selection movingTo:(id<NSTextLocation>)location
    anchor:(id<NSTextLocation>)anchor granularity:(NSTextSelectionGranularity)granularity {
    NSTextRange *range = orderedTextRange(anchor ?: location, location);
    NSTextSelectionAffinity affinity = anchor && [location compare:anchor] == NSOrderedAscending ?
        NSTextSelectionAffinityUpstream : NSTextSelectionAffinityDownstream;
    NSTextSelection *result = [[[NSTextSelection alloc] initWithRange:range affinity:affinity granularity:granularity] autorelease];
    result.typingAttributes = selection.typingAttributes;
    result.anchorPositionOffset = selection.anchorPositionOffset;
    return result;
}
- (id<NSTextLocation>)mineBoundaryFrom:(id<NSTextLocation>)location forward:(BOOL)forward
    destination:(NSTextSelectionNavigationDestination)destination decomposing:(BOOL)decomposing {
    id<NSTextSelectionDataSource> source = self.textSelectionDataSource;
    NSTextRange *document = source.documentRange;
    if ([source offsetFromLocation:document.location toLocation:location] == NSNotFound) return nil;
    if (destination == NSTextSelectionNavigationDestinationDocument)
        return forward ? document.endLocation : document.location;
    __block id<NSTextLocation> result = nil;
    if (destination == NSTextSelectionNavigationDestinationContainer) {
        if ([source respondsToSelector:@selector(enumerateContainerBoundariesFromLocation:reverse:usingBlock:)])
            [source enumerateContainerBoundariesFromLocation:location reverse:!forward
                usingBlock:^(id<NSTextLocation> edge, BOOL *stop) { result = edge; *stop = YES; }];
        return result ?: (forward ? document.endLocation : document.location);
    }
    NSStringEnumerationOptions options;
    switch (destination) {
        case NSTextSelectionNavigationDestinationCharacter:
            options = decomposing ? NSStringEnumerationByDeletionClusters : NSStringEnumerationByComposedCharacterSequences;
            break;
        case NSTextSelectionNavigationDestinationWord: options = NSStringEnumerationByWords; break;
        case NSTextSelectionNavigationDestinationLine: options = NSStringEnumerationByLines; break;
        case NSTextSelectionNavigationDestinationSentence: options = NSStringEnumerationBySentences; break;
        case NSTextSelectionNavigationDestinationParagraph: options = NSStringEnumerationByParagraphs; break;
        default: return nil;
    }
    if (!forward) options |= NSStringEnumerationReverse;
    [source enumerateSubstringsFromLocation:location options:options | NSStringEnumerationSubstringNotRequired
        usingBlock:^(NSString *substring, NSTextRange *range, NSTextRange *enclosing, BOOL *stop) {
            id<NSTextLocation> edge = forward ? range.endLocation : range.location;
            if ([edge compare:location] == (forward ? NSOrderedDescending : NSOrderedAscending)) {
                result = edge;
                *stop = YES;
            }
        }];
    return result ?: (forward ? document.endLocation : document.location);
}
- (NSTextSelection *)destinationSelectionForTextSelection:(NSTextSelection *)selection
    direction:(NSTextSelectionNavigationDirection)direction destination:(NSTextSelectionNavigationDestination)destination
    extending:(BOOL)extending confined:(BOOL)confined {
    id<NSTextSelectionDataSource> source = self.textSelectionDataSource;
    NSTextRange *first = selection.textRanges.firstObject, *last = selection.textRanges.lastObject;
    if (!source || !first) return nil;
    BOOL downstream = selection.affinity == NSTextSelectionAffinityDownstream;
    id<NSTextLocation> active = downstream ? last.endLocation : first.location;
    BOOL forward = direction == NSTextSelectionNavigationDirectionForward ||
        direction == NSTextSelectionNavigationDirectionRight || direction == NSTextSelectionNavigationDirectionDown;
    if ((direction == NSTextSelectionNavigationDirectionRight || direction == NSTextSelectionNavigationDirectionLeft) &&
        [source baseWritingDirectionAtLocation:active] == NSTextSelectionNavigationWritingDirectionRightToLeft) forward = !forward;
    if (!extending && destination == NSTextSelectionNavigationDestinationCharacter &&
        [first.location compare:last.endLocation] != NSOrderedSame)
        return [self mineSelection:selection movingTo:forward ? last.endLocation : first.location
                            anchor:nil granularity:NSTextSelectionGranularityCharacter];
    id<NSTextLocation> result = nil;
    CGFloat x = selection.anchorPositionOffset;
    if (extending && destination == NSTextSelectionNavigationDestinationCharacter &&
        direction != NSTextSelectionNavigationDirectionUp && direction != NSTextSelectionNavigationDirectionDown) {
        static const NSTextSelectionNavigationDestination byGranularity[] = {
            NSTextSelectionNavigationDestinationCharacter, NSTextSelectionNavigationDestinationWord,
            NSTextSelectionNavigationDestinationParagraph, NSTextSelectionNavigationDestinationLine,
            NSTextSelectionNavigationDestinationSentence,
        };
        if (selection.granularity >= 0 && selection.granularity <= NSTextSelectionGranularitySentence)
            destination = byGranularity[selection.granularity];
    }
    if (destination == NSTextSelectionNavigationDestinationCharacter &&
        (direction == NSTextSelectionNavigationDirectionUp || direction == NSTextSelectionNavigationDirectionDown)) {
        NSTextRange *line = [source textRangeForSelectionGranularity:NSTextSelectionGranularityLine enclosingLocation:active];
        id<NSTextLocation> adjacent = forward ? line.endLocation : [source locationFromLocation:line.location withOffset:-1];
        if (adjacent && !x) {
            __block CGFloat offset = 0;
            [source enumerateCaretOffsetsInLineFragmentAtLocation:active
                usingBlock:^(CGFloat caret, id<NSTextLocation> location, BOOL leading, BOOL *stop) {
                    if ([location compare:active] == NSOrderedSame) { offset = caret; *stop = YES; }
                }];
            x = offset;
        }
        if (adjacent) result = nearestCaret(source, adjacent, x);
    } else {
        result = [self mineBoundaryFrom:active forward:forward destination:destination decomposing:NO];
    }
    if (confined && result) {
        NSTextRange *paragraph = [source textRangeForSelectionGranularity:NSTextSelectionGranularityParagraph enclosingLocation:active];
        if (paragraph && [result compare:paragraph.location] == NSOrderedAscending) result = paragraph.location;
        if (paragraph && [result compare:paragraph.endLocation] == NSOrderedDescending) result = paragraph.endLocation;
    }
    if (!result || [result compare:active] == NSOrderedSame) return nil;
    id<NSTextLocation> anchor = extending ? (downstream ? first.location : last.endLocation) : nil;
    NSTextSelection *output = [self mineSelection:selection movingTo:result anchor:anchor
        granularity:extending ? selection.granularity : NSTextSelectionGranularityCharacter];
    output.anchorPositionOffset = x;
    return output;
}
- (NSTextSelection *)textSelectionForSelectionGranularity:(NSTextSelectionGranularity)granularity
    enclosingTextSelection:(NSTextSelection *)selection {
    id<NSTextSelectionDataSource> source = self.textSelectionDataSource;
    NSMutableArray *ranges = [NSMutableArray array];
    for (NSTextRange *range in selection.textRanges) {
        NSTextRange *start = [source textRangeForSelectionGranularity:granularity enclosingLocation:range.location];
        id<NSTextLocation> last = range.empty ? range.location : [source locationFromLocation:range.endLocation withOffset:-1];
        NSTextRange *end = [source textRangeForSelectionGranularity:granularity enclosingLocation:last];
        [ranges addObject:start ? [start textRangeByFormingUnionWithTextRange:end] : range];
    }
    NSTextSelection *result = [[[NSTextSelection alloc] initWithRanges:ranges affinity:selection.affinity granularity:granularity] autorelease];
    result.anchorPositionOffset = selection.anchorPositionOffset;
    result.typingAttributes = selection.typingAttributes;
    return result;
}
- (NSTextSelection *)textSelectionForSelectionGranularity:(NSTextSelectionGranularity)granularity
    enclosingPoint:(CGPoint)point inContainerAtLocation:(id<NSTextLocation>)location {
    id<NSTextSelectionDataSource> source = self.textSelectionDataSource;
    NSTextRange *line = [source lineFragmentRangeForPoint:point inContainerAtLocation:location];
    id<NSTextLocation> caret = nearestCaret(source, line.location, [self mineCaretCoordinate:point inContainerAtLocation:location]);
    NSTextSelection *selection = [[[NSTextSelection alloc] initWithLocation:caret affinity:NSTextSelectionAffinityDownstream] autorelease];
    return selection ? [self textSelectionForSelectionGranularity:granularity enclosingTextSelection:selection] : nil;
}
- (CGFloat)mineCaretCoordinate:(CGPoint)point inContainerAtLocation:(id<NSTextLocation>)location {
    id<NSTextSelectionDataSource> source = self.textSelectionDataSource;
    if (self.rotatesCoordinateSystemForLayoutOrientation &&
        [source respondsToSelector:@selector(textLayoutOrientationAtLocation:)] &&
        [source textLayoutOrientationAtLocation:location] == NSTextSelectionNavigationLayoutOrientationVertical)
        return point.y;
    return point.x;
}
- (NSArray *)mineRectangularSelectionsFrom:(id<NSTextLocation>)anchor to:(id<NSTextLocation>)target
    anchorOffset:(CGFloat)startOffset targetOffset:(CGFloat)endOffset multiple:(BOOL)multiple transient:(BOOL)transient {
    id<NSTextSelectionDataSource> source = self.textSelectionDataSource;
    NSTextRange *span = orderedTextRange(anchor, target);
    NSTextRange *line = [source textRangeForSelectionGranularity:NSTextSelectionGranularityLine enclosingLocation:span.location];
    NSTextRange *last = [source textRangeForSelectionGranularity:NSTextSelectionGranularityLine enclosingLocation:span.endLocation];
    NSMutableArray *ranges = [NSMutableArray array];
    while (line && last) {
        id<NSTextLocation> a = nearestCaret(source, line.location, startOffset);
        id<NSTextLocation> b = nearestCaret(source, line.location, endOffset);
        NSTextRange *selected = orderedTextRange(a, b);
        if (selected) [ranges addObject:selected];
        if ([line.location compare:last.location] != NSOrderedAscending) break;
        NSTextRange *next = [source textRangeForSelectionGranularity:NSTextSelectionGranularityLine enclosingLocation:line.endLocation];
        if (!next || [next.location compare:line.location] != NSOrderedDescending) break;
        line = next;
    }
    if (!ranges.count) return @[];
    if (!multiple) {
        NSTextSelection *selection = [[[NSTextSelection alloc] initWithRanges:ranges affinity:NSTextSelectionAffinityDownstream
            granularity:NSTextSelectionGranularityCharacter] autorelease];
        selection.logical = NO;
        selection.anchorPositionOffset = startOffset;
        [selection mineSetTransient:transient];
        return @[selection];
    }
    NSMutableArray *selections = [NSMutableArray arrayWithCapacity:ranges.count];
    for (NSTextRange *range in ranges) {
        NSTextSelection *selection = [[[NSTextSelection alloc] initWithRange:range affinity:NSTextSelectionAffinityDownstream
            granularity:NSTextSelectionGranularityCharacter] autorelease];
        selection.logical = NO;
        selection.anchorPositionOffset = startOffset;
        [selection mineSetTransient:transient];
        [selections addObject:selection];
    }
    return selections;
}
- (NSArray *)textSelectionsInteractingAtPoint:(CGPoint)point inContainerAtLocation:(id<NSTextLocation>)location
    anchors:(NSArray *)anchors modifiers:(NSTextSelectionNavigationModifier)modifiers selecting:(BOOL)selecting bounds:(CGRect)bounds {
    if (!CGRectContainsPoint(bounds, point)) return @[];
    id<NSTextSelectionDataSource> source = self.textSelectionDataSource;
    NSTextRange *line = [source lineFragmentRangeForPoint:point inContainerAtLocation:location];
    CGFloat coordinate = [self mineCaretCoordinate:point inContainerAtLocation:location];
    id<NSTextLocation> target = nearestCaret(source, line.location, coordinate);
    if (!target) return @[];
    NSTextSelection *origin = anchors.firstObject;
    id<NSTextLocation> anchor = nil;
    if (selecting || (modifiers & (NSTextSelectionNavigationModifierExtend | NSTextSelectionNavigationModifierMultiple)))
        anchor = origin.affinity == NSTextSelectionAffinityUpstream ?
            [(NSTextRange *)origin.textRanges.lastObject endLocation] : [(NSTextRange *)origin.textRanges.firstObject location];
    BOOL multiple = (modifiers & NSTextSelectionNavigationModifierMultiple) != 0;
    if (anchor && (multiple || (self.allowsNonContiguousRanges && (modifiers & NSTextSelectionNavigationModifierVisual))))
        return [self mineRectangularSelectionsFrom:anchor to:target anchorOffset:origin.anchorPositionOffset
                                       targetOffset:coordinate multiple:multiple transient:selecting];
    NSTextSelection *selection = [self mineSelection:origin movingTo:target anchor:anchor granularity:origin.granularity];
    selection.anchorPositionOffset = anchor ? origin.anchorPositionOffset : coordinate;
    selection.logical = !(modifiers & NSTextSelectionNavigationModifierVisual);
    [selection mineSetTransient:selecting];
    return selection ? @[selection] : @[];
}
- (id<NSTextLocation>)resolvedInsertionLocationForTextSelection:(NSTextSelection *)selection
    writingDirection:(NSTextSelectionNavigationWritingDirection)direction {
    if (selection.logical || !selection.secondarySelectionLocation) return nil;
    NSTextRange *range = selection.textRanges.firstObject;
    return [self.textSelectionDataSource baseWritingDirectionAtLocation:range.location] == direction ?
        range.location : selection.secondarySelectionLocation;
}
- (NSArray *)deletionRangesForTextSelection:(NSTextSelection *)selection direction:(NSTextSelectionNavigationDirection)direction
    destination:(NSTextSelectionNavigationDestination)destination allowsDecomposition:(BOOL)decomposes {
    NSMutableArray *ranges = [NSMutableArray array];
    for (NSTextRange *range in selection.textRanges) {
        if (!range.empty) { [ranges addObject:range]; continue; }
        BOOL forward = direction == NSTextSelectionNavigationDirectionForward || direction == NSTextSelectionNavigationDirectionRight ||
            direction == NSTextSelectionNavigationDirectionDown;
        id<NSTextLocation> edge = [self mineBoundaryFrom:range.location forward:forward destination:destination
            decomposing:decomposes && direction == NSTextSelectionNavigationDirectionBackward];
        NSTextRange *deletion = orderedTextRange(range.location, edge);
        if (deletion && !deletion.empty) [ranges addObject:deletion];
    }
    return ranges;
}
@end
