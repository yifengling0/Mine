/* SPDX-License-Identifier: MIT */
#import "FoundationPrivate.h"
#import "MineCollectionStorage.h"
#include <stdarg.h>
#import <objc/message.h>
#import <Foundation/NSDictionary.h>
#include <string.h>

typedef struct {
    id *objects;
    NSUInteger count, capacity;
    unsigned long generation;
} MineArrayStorage;

@interface NSArray (MineArrayStorage)
- (MineArrayStorage *)mineArrayStorage;
- (unsigned long *)mineArrayMutationCounter;
@end
@interface MineStoredArray : NSArray { MineArrayStorage _storage; }
@end
@interface MineStoredMutableArray : NSMutableArray { MineArrayStorage _storage; }
@end
@interface MineArrayStorageOwner : NSObject { @public MineArrayStorage storage; }
@end

typedef struct { id key, value; NSUInteger hash; } Pair;
typedef struct {
    Pair *entries;
    NSUInteger *buckets;
    NSUInteger bucketCapacity, count, capacity;
    unsigned long generation;
} MineDictionaryStorage;

typedef struct {
    Class isa;
    NSUInteger options, count;
    id const *keys, *values;
} MineLiteralDictionary;
_Static_assert(sizeof(MineLiteralDictionary) == 40 && offsetof(MineLiteralDictionary, keys) == 24,
               "constant NSDictionary ABI");

@interface NSConstantDictionary : NSDictionary
@end

@interface NSDictionary (MineDictionaryStorage)
- (MineDictionaryStorage *)mineDictionaryStorage;
@end
@interface MineStoredDictionary : NSDictionary { MineDictionaryStorage _storage; }
@end
@interface MineStoredMutableDictionary : NSMutableDictionary { MineDictionaryStorage _storage; }
@end
@interface MineDictionaryStorageOwner : NSObject { @public MineDictionaryStorage storage; }
@end

/* Clang loads empty literal pointers directly, including from a guest +load
 * method. Both point at immutable objects already present in the Mach-O image. */
@interface MineEmptyArray : MineStoredArray
@end
@interface MineEmptyDictionary : MineStoredDictionary
@end
extern char emptyArrayClass __asm__("_OBJC_CLASS_$_MineEmptyArray");
extern char emptyDictionaryClass __asm__("_OBJC_CLASS_$_MineEmptyDictionary");
struct { void *isa; MineArrayStorage storage; } emptyArray
    __asm__("___NSArray0__struct") = { &emptyArrayClass, {0} };
struct { void *isa; MineDictionaryStorage storage; } emptyDictionary
    __asm__("___NSDictionary0__struct") = { &emptyDictionaryClass, {0} };
NSArray *const __NSArray0__ = (NSArray *)&emptyArray;
NSDictionary *const __NSDictionary0__ = (NSDictionary *)&emptyDictionary;
#define IMMORTAL_EMPTY                                                                             \
    -(instancetype)retain {                                                                        \
        return self;                                                                               \
    }                                                                                              \
    -(oneway void)release{} - (instancetype)autorelease {                                          \
        return self;                                                                               \
    }                                                                                              \
    -(NSUInteger)retainCount {                                                                     \
        return NSUIntegerMax;                                                                      \
    }                                                                                              \
    -(BOOL)allowsWeakReference {                                                                   \
        return YES;                                                                                \
    }                                                                                              \
    -(BOOL)retainWeakReference {                                                                   \
        return YES;                                                                                \
    }
@implementation MineEmptyArray
IMMORTAL_EMPTY
@end
@implementation MineEmptyDictionary
IMMORTAL_EMPTY
@end

/* Clang emits constant collection descriptors in the application's data
 * sections. Only the isa word matches the storage of an allocated NSArray. */
typedef struct {
    Class isa;
    NSUInteger count;
    id const *objects;
} MineLiteralArray;
_Static_assert(sizeof(MineLiteralArray)==24 &&
               offsetof(MineLiteralArray,count)==8 &&
               offsetof(MineLiteralArray,objects)==16, "constant NSArray ABI");

@interface NSConstantArray : NSArray
@end

@implementation NSConstantArray
- (NSUInteger)count { return ((const MineLiteralArray *)(const void *)self)->count; }
- (id)objectAtIndex:(NSUInteger)index {
    const MineLiteralArray *literal=(const MineLiteralArray *)(const void *)self;
    if(index>=literal->count)
        @throw [NSException exceptionWithName:NSRangeException reason:@"Array index outside bounds" userInfo:nil];
    return literal->objects[index];
}
- (NSUInteger)countByEnumeratingWithState:(NSFastEnumerationState *)state
                                  objects:(id[])buffer
                                    count:(NSUInteger)capacity {
    (void)buffer;
    static unsigned long immutable;
    const MineLiteralArray *literal=(const MineLiteralArray *)(const void *)self;
    NSUInteger index=state->state;
    if(!capacity||index>=literal->count)return 0;
    NSUInteger count=literal->count-index;
    if(count>capacity)count=capacity;
    state->itemsPtr=(id *)(literal->objects+index);
    state->mutationsPtr=&immutable;
    state->state=index+count;
    return count;
}
- (instancetype)retain { return self; }
- (oneway void)release {}
- (instancetype)autorelease { return self; }
- (NSUInteger)retainCount { return NSUIntegerMax; }
- (BOOL)allowsWeakReference { return YES; }
- (BOOL)retainWeakReference { return YES; }
@end

static NSComparisonResult compareLiteralKey(NSString *a, NSString *b) {
    NSUInteger aLength = a.length, bLength = b.length;
    NSUInteger common = aLength < bLength ? aLength : bLength;
    for (NSUInteger i = 0; i < common; ++i) {
        unichar first = [a characterAtIndex:i], second = [b characterAtIndex:i];
        if (first != second) return first < second ? NSOrderedAscending : NSOrderedDescending;
    }
    return aLength < bLength ? NSOrderedAscending : aLength > bLength ? NSOrderedDescending : NSOrderedSame;
}

@implementation NSConstantDictionary
IMMORTAL_EMPTY
- (NSUInteger)count { return ((const MineLiteralDictionary *)(const void *)self)->count; }
- (id)objectForKey:(id)key {
    if (!key) return nil;
    const MineLiteralDictionary *literal = (const MineLiteralDictionary *)(const void *)self;
    if (literal->options == 1 && literal->count > 8 && [key isKindOfClass:NSString.class]) {
        NSUInteger lo = 0, hi = literal->count;
        while (lo < hi) {
            NSUInteger middle = lo + (hi - lo) / 2;
            NSString *entry = literal->keys[middle];
            if (![entry isKindOfClass:NSString.class]) break;
            NSComparisonResult order = compareLiteralKey(entry, key);
            if (order == NSOrderedSame) return literal->values[middle];
            if (order == NSOrderedAscending) lo = middle + 1;
            else hi = middle;
        }
        // Older toolchains can order non-CF constant strings by UTF-8 instead.
    }
    for (NSUInteger i = 0; i < literal->count; ++i)
        if (literal->keys[i] == key || [literal->keys[i] isEqual:key]) return literal->values[i];
    return nil;
}
- (void)getObjects:(id [])objects andKeys:(id [])keys count:(NSUInteger)count {
    const MineLiteralDictionary *literal = (const MineLiteralDictionary *)(const void *)self;
    NSUInteger length = count < literal->count ? count : literal->count;
    if (objects) memcpy(objects, literal->values, length * sizeof(id));
    if (keys) memcpy(keys, literal->keys, length * sizeof(id));
}
- (NSArray *)allKeys {
    const MineLiteralDictionary *literal = (const MineLiteralDictionary *)(const void *)self;
    return [NSArray arrayWithObjects:literal->keys count:literal->count];
}
- (NSArray *)allValues {
    const MineLiteralDictionary *literal = (const MineLiteralDictionary *)(const void *)self;
    return [NSArray arrayWithObjects:literal->values count:literal->count];
}
- (NSUInteger)countByEnumeratingWithState:(NSFastEnumerationState *)state objects:(id [])buffer count:(NSUInteger)capacity {
    static unsigned long immutable;
    const MineLiteralDictionary *literal = (const MineLiteralDictionary *)(const void *)self;
    NSUInteger index = state->state;
    if (!capacity || index >= literal->count) return 0;
    NSUInteger remaining = literal->count - index;
    NSUInteger count = capacity < remaining ? capacity : remaining;
    state->itemsPtr = (id *)(literal->keys + index);
    state->mutationsPtr = &immutable;
    state->state = index + count;
    return count;
}
@end

static void expectObject(id o) {
    if (!o)
        mineRaise(NSInvalidArgumentException, @"A collection cannot store nil");
}
/* All collection storage stays in guest memory. The owning objects keep the
 * mutation word at a stable address even when the element array moves. */
static void *reserve(void *data, NSUInteger *capacity, NSUInteger need, NSUInteger stride) {
    if (need <= *capacity)
        return data;
    NSUInteger limit = SIZE_MAX / stride;
    if (need > limit)
        mineRaise(NSMallocException, @"Collection exceeds address space");
    NSUInteger n = *capacity > limit / 2 ? limit : *capacity * 2;
    if (n < 4)
        n = 4;
    if (n < need)
        n = need;
    void *result = realloc(data, n * stride);
    if (!result)
        mineRaise(NSMallocException, @"Cannot grow collection");
    *capacity = n;
    return result;
}
static void clearArrayStorage(MineArrayStorage *storage) {
    for (NSUInteger i=0;i<storage->count;++i) [storage->objects[i] release];
    free(storage->objects);
}
@implementation MineArrayStorageOwner
- (void)dealloc { clearArrayStorage(&storage); [super dealloc]; }
@end
@implementation MineStoredArray
- (MineArrayStorage *)mineArrayStorage { return &_storage; }
- (unsigned long *)mineArrayMutationCounter { return &_storage.generation; }
- (void)dealloc { clearArrayStorage(&_storage); [super dealloc]; }
@end
@implementation MineStoredMutableArray
- (MineArrayStorage *)mineArrayStorage { return &_storage; }
- (unsigned long *)mineArrayMutationCounter { return &_storage.generation; }
- (void)dealloc { clearArrayStorage(&_storage); [super dealloc]; }
@end
@implementation NSArray
+ (instancetype)allocWithZone:(NSZone *)zone {
    if (self==NSArray.class) return (id)[MineStoredArray allocWithZone:zone];
    if (self==NSMutableArray.class) return (id)[MineStoredMutableArray allocWithZone:zone];
    return [super allocWithZone:zone];
}
- (MineArrayStorage *)mineArrayStorage {
    MineArrayStorageOwner *owner=mineCollectionSubclassStorage(self,MineArrayStorageOwner.class);
    return &owner->storage;
}
- (unsigned long *)mineArrayMutationCounter {
    static unsigned long immutable;
    MineArrayStorageOwner *owner=objc_getAssociatedObject(self,MineArrayStorageOwner.class);
    return owner ? &owner->storage.generation : &immutable;
}

- (void)makeObjectsPerformSelector:(SEL)selector {
    if(!selector)mineRaise(NSInvalidArgumentException,@"Missing array selector");
    for(id object in self)((void(*)(id,SEL))objc_msgSend)(object,selector);
}
- (void)makeObjectsPerformSelector:(SEL)selector withObject:(id)argument {
    if(!selector)mineRaise(NSInvalidArgumentException,@"Missing array selector");
    for(id object in self)((void(*)(id,SEL,id))objc_msgSend)(object,selector,argument);
}
+ (instancetype)array {
    if (self == [NSArray class])
        return (id)__NSArray0__;
    return [[[self alloc] init] autorelease];
}
+ (instancetype)arrayWithObject:(id)o {
    return [self arrayWithObjects:&o count:1];
}
+ (instancetype)arrayWithObjects:(const id[])objects count:(NSUInteger)n {
    return [[[self alloc] initWithObjects:objects count:n] autorelease];
}
+ (instancetype)arrayWithArray:(NSArray *)a {
    return [[[self alloc] initWithArray:a] autorelease];
}
- (instancetype)initWithObjects:(const id[])objects count:(NSUInteger)n {
    if ((self = [super init])) {
        MineArrayStorage *storage=[self mineArrayStorage];
        @try {
            if (n && !objects)
                mineRaise(NSInvalidArgumentException, @"Missing array elements");
            storage->objects = reserve(storage->objects, &storage->capacity, n, sizeof(*storage->objects));
            for (NSUInteger i = 0; i < n; i++) {
                id o = objects[i];
                expectObject(o);
                id held = [o retain];
                storage->objects[storage->count++] = held;
            }
        } @catch (id e) {
            [self release];
            @throw;
        }
    }
    return self;
}
- (instancetype)initWithArray:(NSArray *)a {
    NSUInteger n = a.count;
    id *tmp = mineAlloc(n, sizeof(*tmp));
    @try {
        for (NSUInteger i = 0; i < n; i++)
            tmp[i] = [a objectAtIndex:i];
        return [self initWithObjects:tmp count:n];
    } @finally {
        free(tmp);
    }
}
- (instancetype)initWithArray:(NSArray *)array copyItems:(BOOL)copyItems {
    if(!copyItems)return [self initWithArray:array];
    NSUInteger count=array.count,made=0;BOOL delegated=NO;
    id *items=mineAlloc(count,sizeof(*items));
    @try {
        for(;made<count;++made){items[made]=[[array objectAtIndex:made] copyWithZone:NULL];expectObject(items[made]);}
        delegated=YES;
        return [self initWithObjects:items count:count];
    } @catch(id error) {
        if(!delegated)[self release];
        @throw;
    } @finally {
        for(NSUInteger i=0;i<made;++i)[items[i] release];
        free(items);
    }
}
- (NSUInteger)count {
    MineArrayStorage *storage=[self mineArrayStorage];
    return storage->count;
}
- (id)objectAtIndex:(NSUInteger)i {
    MineArrayStorage *storage=[self mineArrayStorage];
    mineCheckRange(NSMakeRange(i, 1), storage->count);
    return storage->objects[i];
}
- (id)objectAtIndexedSubscript:(NSUInteger)i {
    return [self objectAtIndex:i];
}
- (void)getObjects:(id [])objects range:(NSRange)range {
    mineCheckRange(range,self.count);
    if (!range.length) return;
    if (!objects) mineRaise(NSInvalidArgumentException, @"Missing array destination");
    Class type=object_getClass(self);
    if (type==MineStoredArray.class || type==MineStoredMutableArray.class) {
        memcpy(objects,[self mineArrayStorage]->objects+range.location,range.length*sizeof(id));
    } else for (NSUInteger n=0;n<range.length;++n) objects[n]=[self objectAtIndex:range.location+n];
}
- (void)getObjects:(id [])objects {
    [self getObjects:objects range:NSMakeRange(0,self.count)];
}
- (id)firstObject {
    return self.count ? [self objectAtIndex:0] : nil;
}
- (id)lastObject {
    NSUInteger n = self.count;
    return n ? [self objectAtIndex:n - 1] : nil;
}
- (NSUInteger)indexOfObject:(id)o {
    NSUInteger n = self.count;
    for (NSUInteger i = 0; i < n; i++) {
        id x = [self objectAtIndex:i];
        if (o == x || [x isEqual:o])
            return i;
    }
    return NSNotFound;
}
- (NSUInteger)indexOfObject:(id)object inSortedRange:(NSRange)range
                   options:(NSBinarySearchingOptions)options
           usingComparator:(NSComparator)comparator {
    mineCheckRange(range, self.count);
    if (!object || !comparator)
        mineRaise(NSInvalidArgumentException, @"Binary search requires an object and comparator");
    BOOL last = (options & NSBinarySearchingLastEqual) != 0;
    if (last && (options & NSBinarySearchingFirstEqual))
        mineRaise(NSInvalidArgumentException, @"Binary search cannot select both first and last equal");
    NSUInteger low = range.location, high = low + range.length;
    NSUInteger found = NSNotFound;
    /* The comparator receives the search object first. Searching the lower or
     * upper bound also makes duplicates logarithmic, without a linear scan. */
    while (low < high) {
        NSUInteger middle = low + (high - low) / 2;
        NSComparisonResult order = comparator(object, [self objectAtIndex:middle]);
        if (order == NSOrderedSame) found = middle;
        if (order > NSOrderedSame || (last && order == NSOrderedSame))
            low = middle + 1;
        else high = middle;
    }
    if (options & NSBinarySearchingInsertionIndex) return low;
    return found;
}
- (BOOL)containsObject:(id)o {
    return [self indexOfObject:o] != NSNotFound;
}
- (NSArray *)subarrayWithRange:(NSRange)r {
    mineCheckRange(r, self.count);
    id *tmp = mineAlloc(r.length, sizeof(*tmp));
    @try {
        for (NSUInteger i = 0; i < r.length; i++)
            tmp[i] = [self objectAtIndex:r.location + i];
        return [NSArray arrayWithObjects:tmp count:r.length];
    } @finally {
        free(tmp);
    }
}
- (BOOL)isEqualToArray:(NSArray *)other {
    if (other == self)
        return YES;
    NSUInteger n = self.count;
    if (!other || other.count != n)
        return NO;
    for (NSUInteger i = 0; i < n; i++)
        if (![[self objectAtIndex:i] isEqual:[other objectAtIndex:i]])
            return NO;
    return YES;
}
- (BOOL)isEqual:(id)o {
    return [o isKindOfClass:[NSArray class]] && [self isEqualToArray:o];
}
- (NSUInteger)hash {
    return self.count;
}
- (id)copyWithZone:(NSZone *)zone {
    return [self retain];
}
- (id)mutableCopyWithZone:(NSZone *)zone {
    return [[NSMutableArray alloc] initWithArray:self];
}
- (NSUInteger)countByEnumeratingWithState:(NSFastEnumerationState *)s
                                  objects:(id[])buf
                                    count:(NSUInteger)len {
    NSUInteger n = self.count, i = s->state, limit = n > i ? n - i : 0;
    if (limit > len)
        limit = len;
    s->itemsPtr = buf;
    s->mutationsPtr = [self mineArrayMutationCounter];
    for (NSUInteger j = 0; j < limit; j++)
        buf[j] = [self objectAtIndex:i + j];
    s->state = i + limit;
    return limit;
}
@end

@implementation NSMutableArray
+ (instancetype)arrayWithCapacity:(NSUInteger)n {
    return [[[self alloc] initWithCapacity:n] autorelease];
}
- (instancetype)initWithCapacity:(NSUInteger)n {
    if ((self = [super init])) {
        MineArrayStorage *storage=[self mineArrayStorage];
        storage->objects = reserve(storage->objects, &storage->capacity, n, sizeof(*storage->objects));
    }
    return self;
}
- (void)addObject:(id)o {
    [self insertObject:o atIndex:self.count];
}
- (void)replaceObjectsInRange:(NSRange)range withObjectsFromArray:(NSArray *)objects {
    [self replaceObjectsInRange:range withObjectsFromArray:objects range:NSMakeRange(0,objects.count)];
}
- (void)removeObjectsInRange:(NSRange)range {
    [self replaceObjectsInRange:range withObjectsFromArray:@[] range:NSMakeRange(0,0)];
}
- (void)replaceObjectsInRange:(NSRange)range withObjectsFromArray:(NSArray *)objects range:(NSRange)source {
    NSUInteger count=self.count;
    if (!objects) mineRaise(NSInvalidArgumentException,@"Missing replacement array");
    mineCheckRange(range,count);
    mineCheckRange(source,objects.count);
    if (!range.length && !source.length) return;
    if (source.length>NSUIntegerMax-(count-range.length)) mineRaise(NSRangeException,@"Replacement array is too large");
    id *incoming=source.length ? mineAlloc(source.length,sizeof(id)) : NULL;
    id *removed=NULL;
    NSUInteger retained=0;
    @try {
        for (;retained<source.length;++retained) {
            id object=[objects objectAtIndex:source.location+retained];
            expectObject(object);
            incoming[retained]=[object retain];
        }
        if (object_getClass(self)==MineStoredMutableArray.class) {
            MineArrayStorage *storage=[self mineArrayStorage];
            NSUInteger newCount=count-range.length+source.length;
            if (range.length) {
                removed=mineAlloc(range.length,sizeof(id));
                memcpy(removed,storage->objects+range.location,range.length*sizeof(id));
            }
            storage->objects=reserve(storage->objects,&storage->capacity,newCount,sizeof(id));
            NSUInteger tail=count-NSMaxRange(range);
            if (tail && source.length!=range.length)
                memmove(storage->objects+range.location+source.length,storage->objects+NSMaxRange(range),tail*sizeof(id));
            if (source.length) memcpy(storage->objects+range.location,incoming,source.length*sizeof(id));
            storage->count=newCount;
            ++storage->generation;
            retained=0;
            for (NSUInteger i=0;i<range.length;++i) [removed[i] release];
        } else {
            NSUInteger common=source.length<range.length ? source.length : range.length;
            for (NSUInteger i=0;i<common;++i) [self replaceObjectAtIndex:range.location+i withObject:incoming[i]];
            for (NSUInteger i=range.length;i>common;--i) [self removeObjectAtIndex:range.location+i-1];
            for (NSUInteger i=common;i<source.length;++i) [self insertObject:incoming[i] atIndex:range.location+i];
        }
    } @finally {
        while (retained) [incoming[--retained] release];
        free(incoming);
        free(removed);
    }
}
- (void)insertObjects:(NSArray *)objects atIndexes:(NSIndexSet *)indexes {
    NSUInteger added = indexes.count, oldCount = self.count;
    if (!objects || !indexes || added != objects.count)
        mineRaise(NSInvalidArgumentException, @"Array insertion counts differ");
    if (!added) return;
    if (added > NSUIntegerMax - oldCount || indexes.lastIndex >= oldCount + added)
        mineRaise(NSRangeException, @"Array insertion index is out of bounds");
    NSUInteger *positions = mineAlloc(added, sizeof(*positions));
    id *incoming = NULL;
    NSUInteger retained = 0;
    @try {
        [indexes getIndexes:positions maxCount:added inIndexRange:NULL];
        incoming = mineAlloc(added, sizeof(*incoming));
        for (; retained < added; ++retained) {
            id value = [objects objectAtIndex:retained];
            expectObject(value);
            incoming[retained] = [value retain];
        }
        if (object_getClass(self) == MineStoredMutableArray.class) {
            // Merge backwards so each existing element moves at most once.
            MineArrayStorage *storage = [self mineArrayStorage];
            storage->objects = reserve(storage->objects, &storage->capacity, oldCount + added, sizeof(id));
            NSUInteger end = oldCount;
            for (NSUInteger n = added; n; --n) {
                NSUInteger target = positions[n-1], source = target - (n-1);
                memmove(storage->objects + target + 1, storage->objects + source, (end-source)*sizeof(id));
                storage->objects[target] = incoming[n-1];
                end = source;
            }
            storage->count += added;
            ++storage->generation;
            retained = 0;
        } else {
            for (NSUInteger n = 0; n < added; ++n)
                [self insertObject:incoming[n] atIndex:positions[n]];
        }
    } @finally {
        while (retained) [incoming[--retained] release];
        free(incoming);
        free(positions);
    }
}
- (void)removeObjectsAtIndexes:(NSIndexSet *)indexes {
    if (!indexes) mineRaise(NSInvalidArgumentException, @"Missing removal indexes");
    if (!indexes.count) return;
    if (indexes.lastIndex >= self.count) mineRaise(NSRangeException, @"Array removal index is out of bounds");
    [indexes enumerateIndexesWithOptions:NSEnumerationReverse usingBlock:^(NSUInteger i, BOOL *stop) {
        [self removeObjectAtIndex:i];
    }];
}
- (void)replaceObjectsAtIndexes:(NSIndexSet *)indexes withObjects:(NSArray *)objects {
    if (!objects || !indexes || objects.count != indexes.count)
        mineRaise(NSInvalidArgumentException, @"Array replacement counts differ");
    if (!indexes.count) return;
    if (indexes.lastIndex >= self.count) mineRaise(NSRangeException, @"Array replacement index is out of bounds");
    NSArray *source = [objects copy];
    __block NSUInteger item = 0;
    @try {
        [indexes enumerateIndexesUsingBlock:^(NSUInteger i, BOOL *stop) {
            [self replaceObjectAtIndex:i withObject:[source objectAtIndex:item++]];
        }];
    } @finally { [source release]; }
}
- (void)insertObject:(id)o atIndex:(NSUInteger)i {
    MineArrayStorage *storage=[self mineArrayStorage];
    expectObject(o);
    mineCheckRange(NSMakeRange(i, 0), storage->count);
    storage->objects = reserve(storage->objects, &storage->capacity, storage->count + 1, sizeof(*storage->objects));
    id held = [o retain];
    memmove(storage->objects + i + 1, storage->objects + i, (storage->count - i) * sizeof(*storage->objects));
    storage->objects[i] = held;
    ++storage->count;
    ++storage->generation;
}
- (void)replaceObjectAtIndex:(NSUInteger)i withObject:(id)o {
    MineArrayStorage *storage=[self mineArrayStorage];
    expectObject(o);
    mineCheckRange(NSMakeRange(i, 1), storage->count);
    id old = storage->objects[i];
    storage->objects[i] = [o retain];
    ++storage->generation;
    [old release];
}
- (void)setObject:(id)o atIndexedSubscript:(NSUInteger)i {
    if (i == self.count)
        [self addObject:o];
    else
        [self replaceObjectAtIndex:i withObject:o];
}
- (void)removeObjectAtIndex:(NSUInteger)i {
    MineArrayStorage *storage=[self mineArrayStorage];
    mineCheckRange(NSMakeRange(i, 1), storage->count);
    id old = storage->objects[i];
    --storage->count;
    ++storage->generation;
    memmove(storage->objects + i, storage->objects + i + 1, (storage->count - i) * sizeof(*storage->objects));
    [old release];
}
- (void)removeLastObject {
    if (self.count)
        [self removeObjectAtIndex:self.count - 1];
}
- (void)removeAllObjects {
    if (object_getClass(self) != MineStoredMutableArray.class) {
        for (NSUInteger i=self.count;i;--i) [self removeObjectAtIndex:i-1];
        return;
    }
    MineArrayStorage *storage=[self mineArrayStorage];
    id *old = storage->objects;
    NSUInteger n = storage->count;
    storage->objects = NULL;
    storage->count = storage->capacity = 0;
    ++storage->generation;
    for (NSUInteger i = 0; i < n; i++)
        [old[i] release];
    free(old);
}
- (id)copyWithZone:(NSZone *)zone {
    return [[NSArray alloc] initWithArray:self];
}
@end

// Entries stay in insertion order for enumeration. Hash buckets contain
// entry indices plus one, with zero denoting an empty probing slot.
static NSUInteger dictionaryBucket(NSUInteger hash, NSUInteger mask) {
    // NSNumber and NSDate can carry all their entropy in the upper bits.
    // Fold those bits into the index before masking to a power of two.
    uint64_t mixed = hash;
    mixed = (mixed ^ (mixed >> 30)) * UINT64_C(0xbf58476d1ce4e5b9);
    mixed = (mixed ^ (mixed >> 27)) * UINT64_C(0x94d049bb133111eb);
    return (mixed ^ (mixed >> 31)) & mask;
}
static NSUInteger dictionarySlot(const MineDictionaryStorage *storage, id key, NSUInteger hash) {
    NSUInteger mask = storage->bucketCapacity - 1, slot = dictionaryBucket(hash, mask);
    while (storage->buckets[slot]) {
        Pair *entry = &storage->entries[storage->buckets[slot] - 1];
        if (entry->hash == hash && (entry->key == key || [entry->key isEqual:key])) break;
        slot = (slot + 1) & mask;
    }
    return slot;
}
static void indexDictionaryEntry(MineDictionaryStorage *storage, NSUInteger index) {
    NSUInteger mask = storage->bucketCapacity - 1;
    NSUInteger slot = dictionaryBucket(storage->entries[index].hash, mask);
    while (storage->buckets[slot]) slot = (slot + 1) & mask;
    storage->buckets[slot] = index + 1;
}
static void rebuildDictionaryIndex(MineDictionaryStorage *storage) {
    memset(storage->buckets, 0, storage->bucketCapacity * sizeof(*storage->buckets));
    for (NSUInteger i = 0; i < storage->count; ++i) indexDictionaryEntry(storage, i);
}
static void prepareDictionaryIndex(MineDictionaryStorage *storage) {
    NSUInteger capacity = storage->bucketCapacity;
    if (!capacity && storage->count < 8) return;
    if (capacity && storage->count < capacity - capacity/4) return;
    if (capacity > NSUIntegerMax/2) mineRaise(NSMallocException, @"Dictionary index is too large");
    capacity = capacity ? capacity*2 : 16;
    NSUInteger *buckets = mineAlloc(capacity, sizeof(*buckets));
    free(storage->buckets);
    storage->buckets = buckets;
    storage->bucketCapacity = capacity;
    rebuildDictionaryIndex(storage);
}
static void clearDictionaryStorage(MineDictionaryStorage *storage) {
    for (NSUInteger i=0;i<storage->count;++i) {
        [storage->entries[i].key release];
        [storage->entries[i].value release];
    }
    free(storage->buckets);
    free(storage->entries);
}
@implementation MineDictionaryStorageOwner
- (void)dealloc { clearDictionaryStorage(&storage); [super dealloc]; }
@end
@implementation MineStoredDictionary
- (MineDictionaryStorage *)mineDictionaryStorage { return &_storage; }
- (void)dealloc { clearDictionaryStorage(&_storage); [super dealloc]; }
@end
@implementation MineStoredMutableDictionary
- (MineDictionaryStorage *)mineDictionaryStorage { return &_storage; }
- (void)dealloc { clearDictionaryStorage(&_storage); [super dealloc]; }
@end
@implementation NSDictionary
+ (instancetype)allocWithZone:(NSZone *)zone {
    if (self==NSDictionary.class) return (id)[MineStoredDictionary allocWithZone:zone];
    if (self==NSMutableDictionary.class) return (id)[MineStoredMutableDictionary allocWithZone:zone];
    return [super allocWithZone:zone];
}
- (MineDictionaryStorage *)mineDictionaryStorage {
    MineDictionaryStorageOwner *owner=mineCollectionSubclassStorage(self,MineDictionaryStorageOwner.class);
    return &owner->storage;
}
+ (instancetype)dictionary {
    if (self == [NSDictionary class])
        return (id)__NSDictionary0__;
    return [[[self alloc] init] autorelease];
}
+ (instancetype)dictionaryWithObject:(id)o forKey:(id<NSCopying>)key {
    return [self dictionaryWithObjects:&o forKeys:&key count:1];
}
+ (instancetype)dictionaryWithObjects:(const id[])objects
                              forKeys:(const id<NSCopying>[])keys
                                count:(NSUInteger)n {
    return [[[self alloc] initWithObjects:objects forKeys:keys count:n] autorelease];
}
+ (instancetype)dictionaryWithDictionary:(NSDictionary *)d {
    return [[[self alloc] initWithDictionary:d] autorelease];
}
+ (instancetype)dictionaryWithObjectsAndKeys:(id)first, ... {
    va_list args;va_start(args,first);id value=nil;
    @try { value=[[[self alloc] mineInitWithFirst:first arguments:args] autorelease]; }
    @finally { va_end(args); }return value;
}
- (instancetype)initWithObjectsAndKeys:(id)first, ... {
    va_list args;va_start(args,first);
    @try { return [self mineInitWithFirst:first arguments:args]; }
    @finally { va_end(args); }
}
- (instancetype)mineInitWithFirst:(id)first arguments:(va_list)args {
    if((self=[super init])){
        @try { for(id value=first;value;value=va_arg(args,id))[self mineStoreValue:value key:va_arg(args,id)]; }
        @catch(id error){[self release];@throw;}
    }return self;
}
- (NSUInteger)mineIndexOfKey:(id)key {
    MineDictionaryStorage *storage=[self mineDictionaryStorage];
    if (storage->buckets) {
        NSUInteger index = storage->buckets[dictionarySlot(storage, key, [key hash])];
        return index ? index-1 : NSNotFound;
    }
    for (NSUInteger i = 0; i < storage->count; i++)
        if (storage->entries[i].key == key)
            return i;
    if (!storage->count) return NSNotFound;
    NSUInteger hash = [key hash];
    for (NSUInteger i = 0; i < storage->count; i++)
        if (storage->entries[i].hash == hash && [storage->entries[i].key isEqual:key])
            return i;
    return NSNotFound;
}
- (void)mineStoreValue:(id)value key:(id<NSCopying>)key {
    MineDictionaryStorage *storage=[self mineDictionaryStorage];
    expectObject(value);
    expectObject(key);
    NSUInteger i = [self mineIndexOfKey:key];
    if (i != NSNotFound) {
        id old = storage->entries[i].value;
        storage->entries[i].value = [value retain];
        ++storage->generation;
        [old release];
        return;
    }
    prepareDictionaryIndex(storage);
    storage->entries = reserve(storage->entries, &storage->capacity, storage->count + 1, sizeof(*storage->entries));
    id saved = [key copyWithZone:NULL];
    expectObject(saved);
    id held = nil;
    NSUInteger hash;
    @try {
        hash = [saved hash];
        held = [value retain];
    } @catch (id e) {
        [saved release];
        @throw;
    }
    NSUInteger index = storage->count++;
    storage->entries[index] = (Pair){saved, held, hash};
    if (storage->buckets) indexDictionaryEntry(storage, index);
    ++storage->generation;
}
- (instancetype)initWithObjects:(const id[])objects
                        forKeys:(const id<NSCopying>[])keys
                          count:(NSUInteger)n {
    if ((self = [super init])) {
        @try {
            if (n && (!objects || !keys))
                mineRaise(NSInvalidArgumentException, @"Missing dictionary contents");
            for (NSUInteger i = 0; i < n; i++)
                [self mineStoreValue:objects[i] key:keys[i]];
        } @catch (id e) {
            [self release];
            @throw;
        }
    }
    return self;
}
- (instancetype)initWithObjects:(NSArray *)objects forKeys:(NSArray *)keys {
    if ((self = [super init])) {
        @try {
            NSUInteger count = objects.count;
            if (count != keys.count)
                mineRaise(NSInvalidArgumentException, @"Different numbers of keys and values");
            for (NSUInteger i = 0; i < count; i++)
                [self mineStoreValue:objects[i] key:keys[i]];
        } @catch (id exception) {
            [self release];
            @throw;
        }
    }
    return self;
}
- (instancetype)initWithDictionary:(NSDictionary *)d {
    if ((self = [super init])) {
        @try {
            for (id key in d)
                [self mineStoreValue:[d objectForKey:key] key:key];
        } @catch (id e) {
            [self release];
            @throw;
        }
    }
    return self;
}
- (NSUInteger)count {
    MineDictionaryStorage *storage=[self mineDictionaryStorage];
    return storage->count;
}
- (id)objectForKey:(id)key {
    MineDictionaryStorage *storage=[self mineDictionaryStorage];
    NSUInteger i = [self mineIndexOfKey:key];
    return i == NSNotFound ? nil : storage->entries[i].value;
}
- (id)objectForKeyedSubscript:(id)key {
    return [self objectForKey:key];
}
- (NSArray *)mineList:(BOOL)keys {
    NSMutableArray *list = [NSMutableArray arrayWithCapacity:self.count];
    for (id key in self)
        [list addObject:keys ? key : [self objectForKey:key]];
    return [[list copy] autorelease];
}
- (NSArray *)allKeys {
    return [self mineList:YES];
}
- (NSArray *)allValues {
    return [self mineList:NO];
}
- (NSArray *)allKeysForObject:(id)anObject {
    NSMutableArray *keys = [NSMutableArray array];
    for (id key in self) {
        if ([[self objectForKey:key] isEqual:anObject]) [keys addObject:key];
    }
    return [[keys copy] autorelease];
}
- (NSArray *)objectsForKeys:(NSArray *)keys notFoundMarker:(id)marker {
    expectObject(marker);
    NSMutableArray *result = [NSMutableArray arrayWithCapacity:keys.count];
    for (id key in keys) {
        id value = [self objectForKey:key];
        [result addObject:value ?: marker];
    }
    return [[result copy] autorelease];
}
- (NSArray *)keysSortedByValueUsingComparator:(NSComparator)cmptr {
    if (!cmptr) mineRaise(NSInvalidArgumentException, @"Missing comparator");
    return [[self allKeys] sortedArrayUsingComparator:^NSComparisonResult(id k1, id k2) {
        return cmptr([self objectForKey:k1], [self objectForKey:k2]);
    }];
}
- (NSArray *)keysSortedByValueWithOptions:(NSSortOptions)opts usingComparator:(NSComparator)cmptr {
    (void)opts;
    return [self keysSortedByValueUsingComparator:cmptr];
}
- (NSArray *)keysSortedByValueUsingSelector:(SEL)comparator {
    if (!comparator) mineRaise(NSInvalidArgumentException, @"Missing selector");
    return [[self allKeys] sortedArrayUsingComparator:^NSComparisonResult(id k1, id k2) {
        id v1 = [self objectForKey:k1];
        id v2 = [self objectForKey:k2];
        return ((NSComparisonResult(*)(id, SEL, id))objc_msgSend)(v1, comparator, v2);
    }];
}
- (void)getObjects:(id[])objects andKeys:(id[])keys count:(NSUInteger)count {
    NSUInteger filled = 0;
    for (id key in self) {
        if (filled >= count)
            break;
        if (keys)
            keys[filled] = key;
        if (objects)
            objects[filled] = [self objectForKey:key];
        filled++;
    }
}
- (BOOL)isEqualToDictionary:(NSDictionary *)d {
    if (d == self)
        return YES;
    if (!d || d.count != self.count)
        return NO;
    for (id key in self)
        if (![[self objectForKey:key] isEqual:[d objectForKey:key]])
            return NO;
    return YES;
}
- (BOOL)isEqual:(id)o {
    return [o isKindOfClass:[NSDictionary class]] && [self isEqualToDictionary:o];
}
- (NSUInteger)hash {
    return self.count;
}
- (id)copyWithZone:(NSZone *)zone {
    return [self retain];
}
- (id)mutableCopyWithZone:(NSZone *)zone {
    return [[NSMutableDictionary alloc] initWithDictionary:self];
}
- (NSUInteger)countByEnumeratingWithState:(NSFastEnumerationState *)s
                                  objects:(id[])buf
                                    count:(NSUInteger)length {
    MineDictionaryStorage *storage=[self mineDictionaryStorage];
    NSUInteger i = s->state, limit = storage->count > i ? storage->count - i : 0;
    if (limit > length)
        limit = length;
    s->mutationsPtr = &storage->generation;
    s->itemsPtr = buf;
    for (NSUInteger j = 0; j < limit; j++)
        buf[j] = storage->entries[i + j].key;
    s->state = i + limit;
    return limit;
}
@end

@implementation NSMutableDictionary
+ (instancetype)dictionaryWithCapacity:(NSUInteger)n {
    return [[[self alloc] initWithCapacity:n] autorelease];
}
- (instancetype)initWithCapacity:(NSUInteger)n {
    if ((self = [super init])) {
        MineDictionaryStorage *storage=[self mineDictionaryStorage];
        storage->entries = reserve(storage->entries, &storage->capacity, n, sizeof(*storage->entries));
    }
    return self;
}
- (void)setObject:(id)o forKey:(id<NSCopying>)key {
    [self mineStoreValue:o key:key];
}
- (void)setObject:(id)o forKeyedSubscript:(id<NSCopying>)key {
    if (o)
        [self setObject:o forKey:key];
    else
        [self removeObjectForKey:key];
}
- (void)removeObjectForKey:(id)key {
    MineDictionaryStorage *storage=[self mineDictionaryStorage];
    expectObject(key);
    NSUInteger i = [self mineIndexOfKey:key];
    if (i == NSNotFound)
        return;
    Pair old = storage->entries[i];
    --storage->count;
    ++storage->generation;
    memmove(storage->entries + i, storage->entries + i + 1, (storage->count - i) * sizeof(*storage->entries));
    if (storage->buckets) rebuildDictionaryIndex(storage);
    [old.key release];
    [old.value release];
}
- (void)removeAllObjects {
    MineDictionaryStorage *storage=[self mineDictionaryStorage];
    Pair *old = storage->entries;
    NSUInteger n = storage->count;
    storage->entries = NULL;
    free(storage->buckets);
    storage->buckets = NULL;
    storage->count = storage->capacity = storage->bucketCapacity = 0;
    ++storage->generation;
    for (NSUInteger i = 0; i < n; i++) {
        [old[i].key release];
        [old[i].value release];
    }
    free(old);
}
- (id)copyWithZone:(NSZone *)zone {
    return [[NSDictionary alloc] initWithDictionary:self];
}
@end
