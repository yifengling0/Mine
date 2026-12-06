/* SPDX-License-Identifier: MIT */
#import "FoundationPrivate.h"
#import <Foundation/NSDictionary.h>
#import <Foundation/NSSet.h>
#include <algorithm>
#import <objc/message.h>
#include <stdarg.h>
#include <vector>

@implementation NSEnumerator
- (id)nextObject {
    mineRaise(NSInternalInconsistencyException, @"Enumerator subclass requires nextObject");
}
- (NSArray *)allObjects {
    NSMutableArray *result = [NSMutableArray array];
    id next;
    while ((next = [self nextObject]))
        [result addObject:next];
    return [[result copy] autorelease];
}
- (NSUInteger)countByEnumeratingWithState:(NSFastEnumerationState *)state
                                  objects:(id[])buffer
                                    count:(NSUInteger)n {
    state->itemsPtr = buffer;
    state->mutationsPtr = &state->extra[0];
    NSUInteger used = 0;
    while (used < n) {
        id next = [self nextObject];
        if (!next)
            break;
        buffer[used++] = next;
    }
    state->state += used;
    return used;
}
@end
@interface MineCollectionEnumerator : NSEnumerator {
    id _collection;
    NSFastEnumerationState _cursor;
    id _buffer[16];
    NSUInteger _at, _count, _reverseIndex;
    unsigned long _mutation;
    BOOL _started, _reverse, _values;
}
- (instancetype)initWithCollection:(id)collection reverse:(BOOL)reverse values:(BOOL)values;
@end
@implementation MineCollectionEnumerator
- (instancetype)initWithCollection:(id)collection reverse:(BOOL)reverse values:(BOOL)values {
    if ((self = [super init])) {
        _collection = [collection retain];
        _reverse = reverse;
        _values = values;
        _reverseIndex = reverse ? [collection count] : 0;
    }
    return self;
}
- (id)nextObject {
    if (_started && _cursor.mutationsPtr && _mutation != *_cursor.mutationsPtr)
        mineRaise(NSGenericException, @"Collection changed during enumeration");
    if (!_started || (!_reverse && _at == _count)) {
        _count = [_collection countByEnumeratingWithState:&_cursor objects:_buffer count:16];
        _at = 0;
        if (!_started) {
            _started = YES;
            if (_cursor.mutationsPtr)
                _mutation = *_cursor.mutationsPtr;
        }
    }
    if (_reverse)
        return _reverseIndex ? [_collection objectAtIndex:--_reverseIndex] : nil;
    if (!_count)
        return nil;
    id item = _cursor.itemsPtr[_at++];
    return _values ? [_collection objectForKey:item] : item;
}
- (void)dealloc {
    [_collection release];
    [super dealloc];
}
@end
static NSEnumerator *enumerator(id source, BOOL reverse, BOOL values) {
    return [[[MineCollectionEnumerator alloc] initWithCollection:source
                                                         reverse:reverse
                                                          values:values] autorelease];
}
NSEnumerator *mineCollectionObjectEnumerator(id collection) {
    return enumerator(collection, NO, NO);
}
static NSArray *sorted(NSArray *array, NSComparator comparator) {
    if (!comparator)
        mineRaise(NSInvalidArgumentException, @"Missing array comparator");
    NSArray *snapshot = [[array copy] autorelease];
    std::vector<id> objects;
    objects.reserve(snapshot.count);
    for (id object in snapshot)
        objects.push_back(object);
    std::stable_sort(objects.begin(), objects.end(),
                     [&](id lhs, id rhs) { return comparator(lhs, rhs) < 0; });
    return [NSArray arrayWithObjects:objects.data() count:objects.size()];
}
@implementation NSArray (NSArrayTraversal)
+ (instancetype)arrayWithObjects:(id)first, ... {
    NSMutableArray *items = [NSMutableArray array];
    va_list args;
    va_start(args, first);
    @try {
        for (id o = first; o; o = va_arg(args, id))
            [items addObject:o];
    } @finally {
        va_end(args);
    }
    return [self arrayWithArray:items];
}
- (instancetype)initWithObjects:(id)first, ... {
    NSMutableArray *values=[NSMutableArray array];va_list args;va_start(args,first);
    @try { for(id value=first;value;value=va_arg(args,id))[values addObject:value]; }
    @finally { va_end(args); }
    return [self initWithArray:values];
}
- (NSUInteger)indexOfObjectIdenticalTo:(id)o {
    for (NSUInteger i = 0; i < self.count; i++)
        if (self[i] == o)
            return i;
    return NSNotFound;
}
- (NSEnumerator *)objectEnumerator {
    return enumerator(self, NO, NO);
}
- (NSEnumerator *)reverseObjectEnumerator {
    return enumerator(self, YES, NO);
}
- (NSArray *)arrayByAddingObject:(id)o {
    NSMutableArray *result = [[self mutableCopy] autorelease];
    [result addObject:o];
    return [[result copy] autorelease];
}
- (NSArray *)arrayByAddingObjectsFromArray:(NSArray *)a {
    NSMutableArray *result = [[self mutableCopy] autorelease];
    [result addObjectsFromArray:a];
    return [[result copy] autorelease];
}
- (NSArray *)objectsAtIndexes:(NSIndexSet *)set {
    NSMutableArray *out = [NSMutableArray arrayWithCapacity:set.count];
    [set enumerateIndexesUsingBlock:^(NSUInteger i, BOOL *stop) {
      [out addObject:self[i]];
    }];
    return [[out copy] autorelease];
}
- (NSString *)componentsJoinedByString:(NSString *)separator {
    NSMutableString *out = [NSMutableString string];
    BOOL first = YES;
    for (id item in self) {
        if (!first)
            [out appendString:separator];
        [out appendString:[item description]];
        first = NO;
    }
    return [[out copy] autorelease];
}
- (NSArray *)sortedArrayUsingSelector:(SEL)selector {
    return sorted(self, ^(id a, id b) {
      return ((NSComparisonResult (*)(id, SEL, id))objc_msgSend)(a, selector, b);
    });
}
- (NSArray *)sortedArrayUsingComparator:(NSComparator)cmp {
    return sorted(self, cmp);
}
- (NSArray *)sortedArrayUsingFunction:(NSInteger (*)(id, id, void *))fn context:(void *)context {
    if (!fn)
        mineRaise(NSInvalidArgumentException, @"Missing comparison function");
    return sorted(self, ^(id a, id b) {
      return (NSComparisonResult)fn(a, b, context);
    });
}
- (NSArray *)sortedArrayWithOptions:(NSSortOptions)options usingComparator:(NSComparator)comparator {
    /* Concurrent sorting is an execution hint. The existing snapshot sorter
     * preserves stable ties and is also valid when that hint is present. */
    (void)options;
    return sorted(self,comparator);
}
- (void)enumerateObjectsUsingBlock:(void (^)(id, NSUInteger, BOOL *))block {
    [self enumerateObjectsWithOptions:0 usingBlock:block];
}
- (void)enumerateObjectsWithOptions:(NSUInteger)opts
                         usingBlock:(void (^)(id, NSUInteger, BOOL *))block {
    if (!block)
        mineRaise(NSInvalidArgumentException, @"Missing object handler");
    NSUInteger i = (opts & NSEnumerationReverse) ? self.count : 0;
    BOOL stop = NO;
    NSEnumerator *iter =
        (opts & NSEnumerationReverse) ? self.reverseObjectEnumerator : self.objectEnumerator;
    id item;
    while (!stop && (item = [iter nextObject]))
        block(item, (opts & NSEnumerationReverse) ? --i : i++, &stop);
}
- (void)enumerateObjectsAtIndexes:(NSIndexSet *)indexes
                          options:(NSUInteger)opts
                       usingBlock:(void (^)(id, NSUInteger, BOOL *))block {
    [indexes enumerateIndexesWithOptions:opts
                              usingBlock:^(NSUInteger i, BOOL *stop) {
                                block(self[i], i, stop);
                              }];
}
- (NSUInteger)indexOfObjectPassingTest:(BOOL (^)(id, NSUInteger, BOOL *))block {
    return [self indexOfObjectWithOptions:0 passingTest:block];
}
- (NSUInteger)indexOfObjectWithOptions:(NSUInteger)opts
                           passingTest:(BOOL (^)(id, NSUInteger, BOOL *))block {
    __block NSUInteger found = NSNotFound;
    [self enumerateObjectsWithOptions:opts
                           usingBlock:^(id o, NSUInteger i, BOOL *stop) {
                             if (block(o, i, stop)) {
                                 found = i;
                                 *stop = YES;
                             }
                           }];
    return found;
}
- (NSIndexSet *)indexesOfObjectsPassingTest:(BOOL (^)(id, NSUInteger, BOOL *))block {
    return [self indexesOfObjectsWithOptions:0 passingTest:block];
}
- (NSIndexSet *)indexesOfObjectsWithOptions:(NSUInteger)opts
                                passingTest:(BOOL (^)(id, NSUInteger, BOOL *))block {
    NSMutableIndexSet *out = [NSMutableIndexSet indexSet];
    [self enumerateObjectsWithOptions:opts
                           usingBlock:^(id o, NSUInteger i, BOOL *stop) {
                             if (block(o, i, stop))
                                 [out addIndex:i];
                           }];
    return [[out copy] autorelease];
}
@end
@implementation NSMutableArray (NSMutableArrayTraversal)
- (void)addObjectsFromArray:(NSArray *)a {
    NSArray *snapshot = [[a copy] autorelease];
    for (id o in snapshot)
        [self addObject:o];
}
- (void)setArray:(NSArray *)a {
    if (a != self) {
        NSArray *snapshot = [[a copy] autorelease];
        [self removeAllObjects];
        [self addObjectsFromArray:snapshot];
    }
}
- (void)removeObject:(id)o {
    for (NSUInteger i = self.count; i; i--)
        if ([self[i - 1] isEqual:o])
            [self removeObjectAtIndex:i - 1];
}
- (void)removeObjectIdenticalTo:(id)o {
    for (NSUInteger i = self.count; i; i--)
        if (self[i - 1] == o)
            [self removeObjectAtIndex:i - 1];
}
- (void)removeObjectsInArray:(NSArray *)objects {
    if (!objects.count || !self.count) return;
    // Retain a stable membership snapshot even when objects aliases self.
    NSSet *candidates = [[NSSet alloc] initWithArray:objects];
    @try {
        for (NSUInteger i = self.count; i; --i)
            if ([candidates containsObject:self[i - 1]])
                [self removeObjectAtIndex:i - 1];
    } @finally { [candidates release]; }
}
- (void)sortUsingSelector:(SEL)selector {
    [self setArray:[self sortedArrayUsingSelector:selector]];
}
- (void)sortUsingComparator:(NSComparator)cmp {
    [self setArray:[self sortedArrayUsingComparator:cmp]];
}
- (void)sortWithOptions:(NSSortOptions)options usingComparator:(NSComparator)comparator {
    [self setArray:[self sortedArrayWithOptions:options usingComparator:comparator]];
}
- (void)sortUsingFunction:(NSInteger (*)(id, id, void *))fn context:(void *)ctx {
    [self setArray:[self sortedArrayUsingFunction:fn context:ctx]];
}
@end
@implementation NSDictionary (NSDictionaryTraversal)
+ (instancetype)dictionaryWithObjects:(NSArray *)objects forKeys:(NSArray *)keys {
    return [[[self alloc] initWithObjects:objects forKeys:keys] autorelease];
}
- (NSArray *)allKeysForObject:(id)o {
    NSMutableArray *out = [NSMutableArray array];
    for (id key in self)
        if ([self[key] isEqual:o])
            [out addObject:key];
    return [[out copy] autorelease];
}
- (NSArray *)objectsForKeys:(NSArray *)keys notFoundMarker:(id)missing {
    NSMutableArray *out = [NSMutableArray array];
    for (id key in keys)
        [out addObject:self[key] ?: missing];
    return [[out copy] autorelease];
}
- (NSEnumerator *)keyEnumerator {
    return enumerator(self, NO, NO);
}
- (NSEnumerator *)objectEnumerator {
    return enumerator(self, NO, YES);
}
- (void)enumerateKeysAndObjectsUsingBlock:(void (^)(id, id, BOOL *))block {
    [self enumerateKeysAndObjectsWithOptions:0 usingBlock:block];
}
- (void)enumerateKeysAndObjectsWithOptions:(NSUInteger)opts
                                usingBlock:(void (^)(id, id, BOOL *))block {
    BOOL stop = NO;
    for (id key in self) {
        block(key, self[key], &stop);
        if (stop)
            break;
    }
}
- (NSSet *)keysOfEntriesPassingTest:(BOOL (^)(id, id, BOOL *))test {
    return [self keysOfEntriesWithOptions:0 passingTest:test];
}
- (NSSet *)keysOfEntriesWithOptions:(NSUInteger)opts passingTest:(BOOL (^)(id, id, BOOL *))test {
    NSMutableSet *out = [NSMutableSet set];
    [self enumerateKeysAndObjectsWithOptions:opts
                                  usingBlock:^(id key, id value, BOOL *stop) {
                                    if (test(key, value, stop))
                                        [out addObject:key];
                                  }];
    return [[out copy] autorelease];
}
@end
@implementation NSMutableDictionary (NSMutableDictionaryTraversal)
- (void)addEntriesFromDictionary:(NSDictionary *)d {
    if (self != d)
        for (id key in d)
            self[key] = d[key];
}
- (void)setDictionary:(NSDictionary *)d {
    if (self != d) {
        NSDictionary *snapshot = [[d copy] autorelease];
        [self removeAllObjects];
        [self addEntriesFromDictionary:snapshot];
    }
}
- (void)removeObjectsForKeys:(NSArray *)keys {
    for (id key in keys)
        [self removeObjectForKey:key];
}
@end
