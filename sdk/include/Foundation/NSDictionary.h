/* SPDX-License-Identifier: MIT */
#pragma once
#import <Foundation/NSArray.h>
@class NSSet<ObjectType>;
@interface NSDictionary<__covariant KeyType, __covariant ObjectType>
    : NSObject <NSCopying, NSMutableCopying, NSFastEnumeration>
+ (instancetype)dictionary;
+ (instancetype)dictionaryWithObject:(ObjectType)object forKey:(id<NSCopying>)key;
+ (instancetype)dictionaryWithObjects:(const ObjectType[])objects
                              forKeys:(const id<NSCopying>[])keys
                                count:(NSUInteger)count;
+ (instancetype)dictionaryWithDictionary:(NSDictionary<KeyType, ObjectType> *)dictionary;
+ (instancetype)dictionaryWithObjectsAndKeys:(ObjectType)firstObject, ...;
- (instancetype)initWithObjects:(const ObjectType[])objects
                        forKeys:(const id<NSCopying>[])keys
                          count:(NSUInteger)count;
- (instancetype)initWithObjects:(NSArray *)objects forKeys:(NSArray *)keys;
- (instancetype)initWithDictionary:(NSDictionary<KeyType, ObjectType> *)dictionary;
- (instancetype)initWithObjectsAndKeys:(ObjectType)firstObject, ...;
@property(readonly) NSUInteger count;
@property(readonly) NSArray<KeyType> *allKeys;
@property(readonly) NSArray<ObjectType> *allValues;
- (ObjectType)objectForKey:(KeyType)key;
- (ObjectType)objectForKeyedSubscript:(KeyType)key;
- (BOOL)isEqualToDictionary:(NSDictionary<KeyType, ObjectType> *)dictionary;
@end
@interface NSMutableDictionary<KeyType, ObjectType> : NSDictionary <KeyType, ObjectType>
+ (instancetype)dictionaryWithCapacity:(NSUInteger)capacity;
- (instancetype)initWithCapacity:(NSUInteger)capacity;
- (void)setObject:(ObjectType)object forKey:(id<NSCopying>)key;
- (void)setObject:(ObjectType)object forKeyedSubscript:(id<NSCopying>)key;
- (void)removeObjectForKey:(KeyType)key;
- (void)removeAllObjects;
@end
@interface NSDictionary <KeyType, ObjectType>(NSDictionaryTraversal)
+ (instancetype)dictionaryWithObjects:(NSArray *)objects forKeys:(NSArray *)keys;
- (NSArray *)allKeysForObject:(ObjectType)object;
- (NSArray *)objectsForKeys:(NSArray *)keys notFoundMarker:(ObjectType)marker;
- (NSEnumerator *)keyEnumerator;
- (NSEnumerator *)objectEnumerator;
- (void)getObjects:(ObjectType __unsafe_unretained[])objects
           andKeys:(KeyType __unsafe_unretained[])keys
             count:(NSUInteger)count;
#if __has_feature(blocks)
- (void)enumerateKeysAndObjectsUsingBlock:(void (^)(KeyType, ObjectType, BOOL *))block;
- (void)enumerateKeysAndObjectsWithOptions:(NSEnumerationOptions)options
                                usingBlock:(void (^)(KeyType, ObjectType, BOOL *))block;
- (NSSet *)keysOfEntriesPassingTest:(BOOL (^)(KeyType, ObjectType, BOOL *))block;
- (NSSet *)keysOfEntriesWithOptions:(NSEnumerationOptions)options passingTest:(BOOL (^)(KeyType,ObjectType,BOOL *))block;
#endif
@end
@interface NSMutableDictionary <KeyType, ObjectType>(NSMutableDictionaryTraversal)
- (void)addEntriesFromDictionary:(NSDictionary *)dictionary;
- (void)setDictionary:(NSDictionary *)dictionary;
- (void)removeObjectsForKeys:(NSArray *)keys;
@end
@class NSURL, NSError;
@interface NSDictionary (NSDictionaryFileContents)
+ (instancetype)dictionaryWithContentsOfFile:(NSString *)source;
- (instancetype)initWithContentsOfFile:(NSString *)source;
- (BOOL)writeToFile:(NSString *)destination atomically:(BOOL)atomic;
+ (instancetype)dictionaryWithContentsOfURL:(NSURL *)source;
+ (instancetype)dictionaryWithContentsOfURL:(NSURL *)source error:(NSError **)error;
- (instancetype)initWithContentsOfURL:(NSURL *)source;
- (instancetype)initWithContentsOfURL:(NSURL *)source error:(NSError **)error;
- (BOOL)writeToURL:(NSURL *)destination atomically:(BOOL)atomic;
@end
