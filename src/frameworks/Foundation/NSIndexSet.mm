/* SPDX-License-Identifier: MIT */
#import "FoundationPrivate.h"
#import <Foundation/NSIndexSet.h>
#include <algorithm>
#include <vector>

namespace {
using Ranges = std::vector<NSRange>;
NSUInteger end(NSRange r) {
    return r.location + r.length;
}
void check(NSRange r) {
    mineCheckRange(r, NSNotFound);
}
void insert(Ranges &spans, NSRange addition) {
    if (!addition.length)
        return;
    auto first = std::lower_bound(spans.begin(), spans.end(), addition.location,
                                  [](NSRange r, NSUInteger i) { return end(r) < i; });
    auto last = first;
    NSUInteger start = addition.location, limit = end(addition);
    while (last != spans.end() && last->location <= limit) {
        start = std::min(start, last->location);
        limit = std::max(limit, end(*last));
        ++last;
    }
    if (first == last)
        spans.insert(first, NSMakeRange(start, limit - start));
    else {
        first->location = start;
        first->length = limit - start;
        spans.erase(first + 1, last);
    }
}
void subtract(Ranges &spans, NSRange cut) {
    if (!cut.length)
        return;
    Ranges result;
    result.reserve(spans.size() + 1);
    for (NSRange r : spans) {
        if (end(r) <= cut.location || end(cut) <= r.location) {
            result.push_back(r);
            continue;
        }
        if (r.location < cut.location)
            result.push_back(NSMakeRange(r.location, cut.location - r.location));
        if (end(r) > end(cut))
            result.push_back(NSMakeRange(end(cut), end(r) - end(cut)));
    }
    spans.swap(result);
}

Ranges mergeRanges(const Ranges &left, const Ranges &right) {
    Ranges result;
    auto a = left.begin(), b = right.begin();
    while (a != left.end() || b != right.end()) {
        NSRange next = b == right.end() || (a != left.end() && a->location < b->location) ? *a++ : *b++;
        if (result.empty() || end(result.back()) < next.location) {
            result.push_back(next);
        } else {
            NSRange &last = result.back();
            last.length = std::max(end(last), end(next)) - last.location;
        }
    }
    return result;
}

Ranges subtractRanges(const Ranges &source, const Ranges &removed) {
    Ranges result;
    auto cut = removed.begin();
    for (NSRange span : source) {
        NSUInteger start = span.location, limit = end(span);
        while (cut != removed.end() && end(*cut) <= start) ++cut;
        while (cut != removed.end() && cut->location < limit) {
            if (cut->location > start)
                result.push_back(NSMakeRange(start, cut->location - start));
            start = std::min(limit, end(*cut));
            if (start == limit) break;
            ++cut;
        }
        if (start < limit)
            result.push_back(NSMakeRange(start, limit - start));
    }
    return result;
}

bool ordinaryIndexSet(NSIndexSet *set) {
    Class cls = [set class];
    return cls == NSIndexSet.class || cls == NSMutableIndexSet.class;
}
} // namespace
@interface NSIndexSet () {
  @protected
    Ranges _spans;
}
@end
@implementation NSIndexSet
+ (instancetype)indexSet {
    return [[[self alloc] init] autorelease];
}
+ (instancetype)indexSetWithIndex:(NSUInteger)i {
    return [[[self alloc] initWithIndex:i] autorelease];
}
+ (instancetype)indexSetWithIndexesInRange:(NSRange)r {
    return [[[self alloc] initWithIndexesInRange:r] autorelease];
}
- (instancetype)initWithIndex:(NSUInteger)i {
    return [self initWithIndexesInRange:NSMakeRange(i, 1)];
}
- (instancetype)initWithIndexesInRange:(NSRange)r {
    if ((self = [super init])) {
        @try {
            check(r);
            insert(_spans, r);
        } @catch (id e) {
            [self release];
            @throw;
        }
    }
    return self;
}
- (instancetype)initWithIndexSet:(NSIndexSet *)other {
    if ((self = [super init]) && other)
        _spans = other->_spans;
    return self;
}
- (NSUInteger)count {
    NSUInteger n = 0;
    for (auto r : _spans)
        n += r.length;
    return n;
}
- (NSUInteger)firstIndex {
    return _spans.empty() ? NSNotFound : _spans.front().location;
}
- (NSUInteger)lastIndex {
    return _spans.empty() ? NSNotFound : end(_spans.back()) - 1;
}
- (NSUInteger)indexGreaterThanOrEqualToIndex:(NSUInteger)i {
    auto it = std::lower_bound(_spans.begin(), _spans.end(), i,
                               [](NSRange r, NSUInteger x) { return end(r) <= x; });
    return it == _spans.end() ? NSNotFound : std::max(i, it->location);
}
- (NSUInteger)indexGreaterThanIndex:(NSUInteger)i {
    return i >= (NSUInteger)NSNotFound - 1 ? NSNotFound
                                           : [self indexGreaterThanOrEqualToIndex:i + 1];
}
- (NSUInteger)indexLessThanOrEqualToIndex:(NSUInteger)i {
    auto it = std::upper_bound(_spans.begin(), _spans.end(), i,
                               [](NSUInteger x, NSRange r) { return x < r.location; });
    return it == _spans.begin() ? NSNotFound : std::min(i, end(*std::prev(it)) - 1);
}
- (NSUInteger)indexLessThanIndex:(NSUInteger)i {
    return i ? [self indexLessThanOrEqualToIndex:i - 1] : NSNotFound;
}
- (BOOL)containsIndex:(NSUInteger)i {
    return i < (NSUInteger)NSNotFound && [self indexGreaterThanOrEqualToIndex:i] == i;
}
- (NSUInteger)countOfIndexesInRange:(NSRange)r {
    check(r);
    NSUInteger count = 0;
    for (auto span : _spans) {
        if (span.location >= end(r))
            break;
        count += NSIntersectionRange(span, r).length;
    }
    return count;
}
- (BOOL)containsIndexesInRange:(NSRange)r {
    return [self countOfIndexesInRange:r] == r.length;
}
- (BOOL)intersectsIndexesInRange:(NSRange)r {
    check(r);
    return r.length && [self indexGreaterThanOrEqualToIndex:r.location] < end(r);
}
- (BOOL)containsIndexes:(NSIndexSet *)other {
    if (!other)
        return NO;
    for (auto span : other->_spans)
        if (![self containsIndexesInRange:span])
            return NO;
    return YES;
}
- (BOOL)isEqualToIndexSet:(NSIndexSet *)o {
    return o && self.count == o.count && [self containsIndexes:o];
}
- (BOOL)isEqual:(id)o {
    return [o isKindOfClass:[NSIndexSet class]] && [self isEqualToIndexSet:o];
}
- (NSUInteger)hash {
    return self.count;
}
- (id)copyWithZone:(NSZone *)zone {
    return [self retain];
}
- (id)mutableCopyWithZone:(NSZone *)zone {
    return [[NSMutableIndexSet alloc] initWithIndexSet:self];
}
- (NSUInteger)getIndexes:(NSUInteger *)buffer
                maxCount:(NSUInteger)n
            inIndexRange:(NSRangePointer)range {
    NSRange search = range ? *range : NSMakeRange(0, NSNotFound);
    check(search);
    if (n && !buffer)
        mineRaise(NSInvalidArgumentException, @"Missing index destination");
    NSUInteger used = 0, next = search.location;
    for (NSUInteger i = [self indexGreaterThanOrEqualToIndex:next]; used < n && i < end(search);
         i = [self indexGreaterThanIndex:i]) {
        buffer[used++] = i;
        next = i + 1;
    }
    if (range && used)
        *range = NSMakeRange(next, end(search) - next);
    return used;
}
- (void)enumerateRangesWithOptions:(NSEnumerationOptions)options
                        usingBlock:(void (^)(NSRange, BOOL *))block {
    if (!block)
        mineRaise(NSInvalidArgumentException, @"Missing range handler");
    auto spans = _spans;
    BOOL stop = NO;
    for (size_t i = 0; i < spans.size() && !stop; i++)
        block(spans[(options & NSEnumerationReverse) ? spans.size() - 1 - i : i], &stop);
}
- (void)enumerateRangesUsingBlock:(void (^)(NSRange, BOOL *))block {
    [self enumerateRangesWithOptions:0 usingBlock:block];
}
- (void)enumerateIndexesWithOptions:(NSEnumerationOptions)options
                         usingBlock:(void (^)(NSUInteger, BOOL *))block {
    if (!block)
        mineRaise(NSInvalidArgumentException, @"Missing index handler");
    [self enumerateRangesWithOptions:options
                          usingBlock:^(NSRange span, BOOL *stop) {
                            for (NSUInteger i = 0; i < span.length && !*stop; i++)
                                block((options & NSEnumerationReverse) ? end(span) - 1 - i
                                                                       : span.location + i,
                                      stop);
                          }];
}
- (void)enumerateIndexesUsingBlock:(void (^)(NSUInteger, BOOL *))block {
    [self enumerateIndexesWithOptions:0 usingBlock:block];
}
- (void)mineEnumerateIndexesInRange:(NSRange)search options:(NSEnumerationOptions)options
                         usingBlock:(void (^)(NSUInteger,BOOL *))block {
    check(search);
    if(!block)mineRaise(NSInvalidArgumentException,@"Missing index handler");
    if(!search.length)return;
    auto spans=_spans;
    auto first=std::lower_bound(spans.begin(),spans.end(),search.location,
        [](NSRange span,NSUInteger start){return end(span)<=start;});
    auto last=std::lower_bound(first,spans.end(),end(search),
        [](NSRange span,NSUInteger limit){return span.location<limit;});
    size_t count=last-first;BOOL stop=NO;
    for(size_t n=0;n<count&&!stop;++n){
        NSRange span=NSIntersectionRange(first[(options&NSEnumerationReverse)?count-1-n:n],search);
        for(NSUInteger offset=0;offset<span.length&&!stop;++offset)
            block((options&NSEnumerationReverse)?end(span)-1-offset:span.location+offset,&stop);
    }
}
- (NSIndexSet *)indexesInRange:(NSRange)range options:(NSEnumerationOptions)options
                   passingTest:(BOOL (^)(NSUInteger,BOOL *))predicate {
    if(!predicate)mineRaise(NSInvalidArgumentException,@"Missing index predicate");
    Ranges collected;
    Ranges *output=&collected;
    [self mineEnumerateIndexesInRange:range options:options usingBlock:^(NSUInteger index,BOOL *stop){
        if(!predicate(index,stop))return;
        if(!output->empty()){
            NSRange &tail=output->back();
            if(end(tail)==index){++tail.length;return;}
            if(index+1==tail.location){tail.location=index;++tail.length;return;}
        }
        output->push_back(NSMakeRange(index,1));
    }];
    if(options&NSEnumerationReverse)std::reverse(collected.begin(),collected.end());
    NSIndexSet *matches=[[[NSIndexSet alloc]init]autorelease];
    matches->_spans.swap(collected);
    return matches;
}
- (NSIndexSet *)indexesWithOptions:(NSEnumerationOptions)options passingTest:(BOOL (^)(NSUInteger,BOOL *))predicate {
    return [self indexesInRange:NSMakeRange(0,NSNotFound) options:options passingTest:predicate];
}
- (NSIndexSet *)indexesPassingTest:(BOOL (^)(NSUInteger,BOOL *))predicate {
    return [self indexesWithOptions:0 passingTest:predicate];
}
- (NSUInteger)indexInRange:(NSRange)range options:(NSEnumerationOptions)options
               passingTest:(BOOL (^)(NSUInteger,BOOL *))predicate {
    if(!predicate)mineRaise(NSInvalidArgumentException,@"Missing index predicate");
    __block NSUInteger match=NSNotFound;
    [self mineEnumerateIndexesInRange:range options:options usingBlock:^(NSUInteger index,BOOL *stop){
        if(predicate(index,stop)){match=index;*stop=YES;}
    }];
    return match;
}
- (NSUInteger)indexWithOptions:(NSEnumerationOptions)options passingTest:(BOOL (^)(NSUInteger,BOOL *))predicate {
    return [self indexInRange:NSMakeRange(0,NSNotFound) options:options passingTest:predicate];
}
- (NSUInteger)indexPassingTest:(BOOL (^)(NSUInteger,BOOL *))predicate {
    return [self indexWithOptions:0 passingTest:predicate];
}
@end
@implementation NSMutableIndexSet
- (void)addIndex:(NSUInteger)i {
    [self addIndexesInRange:NSMakeRange(i, 1)];
}
- (void)removeIndex:(NSUInteger)i {
    [self removeIndexesInRange:NSMakeRange(i, 1)];
}
- (void)addIndexesInRange:(NSRange)r {
    check(r);
    insert(_spans, r);
}
- (void)removeIndexesInRange:(NSRange)r {
    check(r);
    subtract(_spans, r);
}
- (void)addIndexes:(NSIndexSet *)o {
    if (self == o) return;
    if (ordinaryIndexSet(self) && ordinaryIndexSet(o)) {
        _spans = mergeRanges(_spans, o->_spans);
        return;
    }
    [o enumerateRangesUsingBlock:^(NSRange r, BOOL *stop) {
      [self addIndexesInRange:r];
    }];
}
- (void)removeIndexes:(NSIndexSet *)o {
    if (o == self) {
        [self removeAllIndexes];
        return;
    }
    if (ordinaryIndexSet(self) && ordinaryIndexSet(o)) {
        _spans = subtractRanges(_spans, o->_spans);
        return;
    }
    [o enumerateRangesUsingBlock:^(NSRange r, BOOL *stop) {
      [self removeIndexesInRange:r];
    }];
}
- (void)removeAllIndexes {
    _spans.clear();
}
- (void)shiftIndexesStartingAtIndex:(NSUInteger)start by:(NSInteger)delta {
    if (!delta)
        return;
    Ranges result;
    for (auto r : _spans) {
        if (end(r) <= start) {
            result.push_back(r);
            continue;
        }
        if (r.location < start)
            insert(result, NSMakeRange(r.location, start - r.location));
        NSUInteger lo = std::max(start, r.location), hi = end(r);
        if (delta > 0) {
            if ((NSUInteger)delta > (NSUInteger)NSNotFound - hi)
                mineRaise(NSRangeException, @"Shift exceeds the index domain");
            lo += (NSUInteger)delta;
            hi += (NSUInteger)delta;
        } else {
            NSUInteger shift = 0 - (NSUInteger)delta;
            lo = lo > shift ? lo - shift : 0;
            hi = hi > shift ? hi - shift : 0;
        }
        insert(result, NSMakeRange(lo, hi - lo));
    }
    _spans.swap(result);
}
- (id)copyWithZone:(NSZone *)zone {
    return [[NSIndexSet alloc] initWithIndexSet:self];
}
@end
