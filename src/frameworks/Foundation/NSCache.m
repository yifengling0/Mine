/* SPDX-License-Identifier: MIT */
#import "FoundationPrivate.h"
#import <Foundation/NSArray.h>
#import <Foundation/NSCache.h>
#import <Foundation/NSMapTable.h>

@interface MineCacheEntry : NSObject {
@public
    id key, object;
    NSUInteger cost;
    MineCacheEntry *older, *newer;
}
@end
@implementation MineCacheEntry
- (void)dealloc {
    [key release];
    [object release];
    [super dealloc];
}
@end

@implementation NSCache {
    NSMapTable *_entries;
    MineCacheEntry *_oldest, *_newest;
    NSString *_name;
    __weak id<NSCacheDelegate> _delegate;
    NSUInteger _countLimit, _totalCostLimit;
    unsigned __int128 _totalCost;
    BOOL _evictsObjectsWithDiscardedContent;
}
- (instancetype)init {
    if ((self = [super init])) {
        @try {
            _entries = NSCreateMapTable(NSNonRetainedObjectMapKeyCallBacks, NSObjectMapValueCallBacks, 16);
            _name = @"";
            _evictsObjectsWithDiscardedContent = YES;
        } @catch (id exception) { [self release]; @throw; }
    }
    return self;
}
- (void)dealloc {
    NSFreeMapTable(_entries);
    [_name release];
    [super dealloc];
}
- (NSString *)name {
    @synchronized (self) { return [[_name retain] autorelease]; }
}
- (void)setName:(NSString *)name {
    NSString *copy = [name copy];
    NSString *old;
    @synchronized (self) { old = _name; _name = copy ?: @""; }
    [old release];
}
- (id<NSCacheDelegate>)delegate {
    @synchronized (self) { return [[_delegate retain] autorelease]; }
}
- (void)setDelegate:(id<NSCacheDelegate>)delegate {
    @synchronized (self) { _delegate = delegate; }
}
- (NSUInteger)countLimit { @synchronized (self) { return _countLimit; } }
- (NSUInteger)totalCostLimit { @synchronized (self) { return _totalCostLimit; } }
- (BOOL)evictsObjectsWithDiscardedContent { @synchronized (self) { return _evictsObjectsWithDiscardedContent; } }
- (void)setEvictsObjectsWithDiscardedContent:(BOOL)value { @synchronized (self) { _evictsObjectsWithDiscardedContent = value; } }

- (void)mineDetachEntry:(MineCacheEntry *)entry {
    if (entry->older) entry->older->newer = entry->newer;
    else _oldest = entry->newer;
    if (entry->newer) entry->newer->older = entry->older;
    else _newest = entry->older;
    entry->older = entry->newer = nil;
}
- (void)mineAppendEntry:(MineCacheEntry *)entry {
    entry->older = _newest;
    if (_newest) _newest->newer = entry;
    else _oldest = entry;
    _newest = entry;
}
- (MineCacheEntry *)mineRemoveEntry:(MineCacheEntry *)entry {
    [entry retain];
    @try {
        NSMapRemove(_entries, entry->key);
        [self mineDetachEntry:entry];
        _totalCost -= entry->cost;
    } @catch (id exception) { [entry release]; @throw; }
    return entry;
}
- (NSArray *)minePrune {
    NSMutableArray *evicted = nil;
    while (_oldest && ((_countLimit && NSCountMapTable(_entries) > _countLimit) ||
                       (_totalCostLimit && _totalCost > _totalCostLimit))) {
        if (!evicted) evicted = [NSMutableArray array];
        MineCacheEntry *entry = [self mineRemoveEntry:_oldest];
        @try { [evicted addObject:entry]; }
        @finally { [entry release]; }
    }
    return evicted;
}
- (void)mineFinishRemoval:(MineCacheEntry *)entry evicted:(BOOL)evicted {
    id object = entry->object;
    if (evicted) {
        id<NSCacheDelegate> delegate = self.delegate;
        if ([delegate respondsToSelector:@selector(cache:willEvictObject:)]) [delegate cache:self willEvictObject:object];
    }
    if ([object conformsToProtocol:@protocol(NSDiscardableContent)]) [object discardContentIfPossible];
}
- (void)mineFinishEvictions:(NSArray *)entries {
    for (MineCacheEntry *entry in entries) [self mineFinishRemoval:entry evicted:YES];
}
- (void)setCountLimit:(NSUInteger)limit {
    NSArray *removed;
    @synchronized (self) { _countLimit = limit; removed = [self minePrune]; }
    [self mineFinishEvictions:removed];
}
- (void)setTotalCostLimit:(NSUInteger)limit {
    NSArray *removed;
    @synchronized (self) { _totalCostLimit = limit; removed = [self minePrune]; }
    [self mineFinishEvictions:removed];
}
- (id)objectForKey:(id)key {
    if (!key) return nil;
    MineCacheEntry *entry;
    BOOL checkDiscarded;
    @synchronized (self) {
        entry = [(id)NSMapGet(_entries, key) retain];
        if (!entry) return nil;
        checkDiscarded = _evictsObjectsWithDiscardedContent;
        if (entry != _newest) { [self mineDetachEntry:entry]; [self mineAppendEntry:entry]; }
    }
    @try {
        id object = entry->object;
        if (!checkDiscarded || ![object conformsToProtocol:@protocol(NSDiscardableContent)] || ![object isContentDiscarded])
            return [[object retain] autorelease];
        MineCacheEntry *evicted = nil;
        @synchronized (self) {
            if ((id)NSMapGet(_entries, key) == entry) evicted = [self mineRemoveEntry:entry];
        }
        if (evicted) {
            @try { [self mineFinishRemoval:evicted evicted:YES]; }
            @finally { [evicted release]; }
        }
        return nil;
    } @finally { [entry release]; }
}
- (void)setObject:(id)object forKey:(id)key { [self setObject:object forKey:key cost:0]; }
- (void)setObject:(id)object forKey:(id)key cost:(NSUInteger)cost {
    if (!key) return;
    if (!object) {
        [self removeObjectForKey:key];
        return;
    }
    MineCacheEntry *entry = [MineCacheEntry new], *old = nil;
    @try {
        entry->key = [key retain];
        entry->object = [object retain];
        entry->cost = cost;
        NSArray *removed;
        @synchronized (self) {
            old = [(id)NSMapGet(_entries, key) retain];
            if (old) {
                // The callback map retains the original key across replacements.
                id incoming = entry->key;
                entry->key = [old->key retain];
                [incoming release];
            }
            NSMapInsert(_entries, entry->key, entry);
            if (old) { [self mineDetachEntry:old]; _totalCost -= old->cost; }
            [self mineAppendEntry:entry];
            _totalCost += cost;
            removed = [self minePrune];
        }
        if (old && old->object != object) [self mineFinishRemoval:old evicted:NO];
        [self mineFinishEvictions:removed];
    } @finally { [old release]; [entry release]; }
}
- (void)removeObjectForKey:(id)key {
    if (!key) return;
    MineCacheEntry *entry;
    @synchronized (self) {
        entry = NSMapGet(_entries, key);
        if (entry) entry = [self mineRemoveEntry:entry];
    }
    if (entry) {
        @try { [self mineFinishRemoval:entry evicted:NO]; }
        @finally { [entry release]; }
    }
}
- (void)removeAllObjects {
    NSMapTable *old;
    @synchronized (self) {
        NSMapTable *replacement = NSCreateMapTable(NSNonRetainedObjectMapKeyCallBacks, NSObjectMapValueCallBacks, 16);
        old = _entries;
        _entries = replacement;
        _oldest = _newest = nil;
        _totalCost = 0;
    }
    @try {
        NSMapEnumerator enumeration = NSEnumerateMapTable(old);
        @try {
            void *entry;
            while (NSNextMapEnumeratorPair(&enumeration, NULL, &entry)) [self mineFinishRemoval:entry evicted:NO];
        } @finally { NSEndMapTableEnumeration(&enumeration); }
    } @finally { NSFreeMapTable(old); }
}
@end
