/* SPDX-License-Identifier: MIT */
#import "FoundationPrivate.h"
#import "MineArchive.h"
#import "MineNibArchive.hpp"
#include <algorithm>
#include <cmath>
#include <vector>
#import <objc/runtime.h>
#import <Foundation/NSDecimalNumber.h>
namespace {
[[noreturn]] void invalid(NSString *reason) {
    mineRaise(NSInvalidUnarchiveOperationException, reason);
}
NSError *archiveError(NSString *reason) {
    return [NSError errorWithDomain:NSCocoaErrorDomain
                                 code:4864
                             userInfo:@{NSLocalizedDescriptionKey : reason ?: @"Invalid archive"}];
}
void report(NSError **e, NSString *reason) {
    if (e) *e = archiveError(reason);
}
NSUInteger indexOf(id value) {
    id n = nil;
    if ([value isKindOfClass:MinePlistUID.class])
        return (NSUInteger)[(MinePlistUID *)value value];
    if ([value isKindOfClass:NSDictionary.class] && [value count] == 1)
        n = [value objectForKey:@"CF$UID"];
    if (![n isKindOfClass:NSNumber.class])
        return NSNotFound;
    const char *type = [n objCType];
    if (!type || !strchr("cCsSiIlLqQ", *type) || [n longLongValue] < 0)
        return NSNotFound;
    return [n unsignedIntegerValue];
}
bool natural(Class c) {
    return c == NSString.class || c == NSMutableString.class || c == NSArray.class ||
           c == NSMutableArray.class || c == NSDictionary.class || c == NSMutableDictionary.class ||
           c == NSSet.class || c == NSMutableSet.class || c == NSData.class ||
           c == NSMutableData.class || c == NSNumber.class || c == NSDate.class ||
           c == NSURL.class || c == NSNull.class || c == NSUUID.class || c == NSError.class;
}
bool subclass(Class cls, Class parent) {
    for (Class c = cls; c; c = class_getSuperclass(c))
        if (c == parent)
            return true;
    return false;
}
bool approved(Class cls, NSSet *allowed) {
    for (Class option in allowed)
        if (subclass(cls, option))
            return true;
    return false;
}
NSDictionary *archive(NSData *bytes, NSError **error) {
    if (!bytes) {
        report(error, @"Missing archive data");
        return nil;
    }
    id result = nil;
    if (bytes.length >= 10 && !memcmp(bytes.bytes, "NIBArchive", 10)) {
        try {
            result = mine::nib::Reader(bytes).read();
        } catch (const mine::serialization::Failure &failure) {
            report(error, [NSString stringWithUTF8String:failure.reason]);
            return nil;
        }
    } else
        result = [NSPropertyListSerialization propertyListWithData:bytes
                                                           options:0
                                                            format:NULL
                                                             error:error];
    if (!result)
        return nil;
    if (![result isKindOfClass:NSDictionary.class] ||
        ![[result objectForKey:@"$archiver"] isEqual:@"NSKeyedArchiver"] ||
        ![[result objectForKey:@"$objects"] isKindOfClass:NSArray.class] ||
        ![[result objectForKey:@"$top"] isKindOfClass:NSDictionary.class] ||
        ![[[result objectForKey:@"$objects"] firstObject] isEqual:@"$null"]) {
        report(error, @"Invalid keyed archive object table");
        return nil;
    }
    return result;
}
BOOL geometry(id value, double *out, size_t count) {
    if ([value isKindOfClass:NSData.class]) {
        NSData *d = value;
        const uint8_t *p = (const uint8_t *)d.bytes;
        size_t width = d.length == count * 4 ? 4 : d.length == count * 8 ? 8 : 0;
        if (!width && d.length && (p[0] == 6 || p[0] == 7)) {
            width = p[0] == 6 ? 4 : 8;
            if (d.length != 1 + count * width)
                return NO;
            p++;
        }
        if (!width)
            return NO;
        for (size_t i = 0; i < count; i++) {
            if (width == 4) {
                float f;
                memcpy(&f, p + i * 4, 4);
                out[i] = f;
            } else
                memcpy(out + i, p + i * 8, 8);
        }
        return YES;
    }
    if (![value isKindOfClass:NSString.class])
        return NO;
    const char *p = [value UTF8String];
    size_t filled = 0;
    while (*p) {
        if (strchr("{}(), \r\n\t", *p)) {
            p++;
            continue;
        }
        if (filled == count)
            return NO;
        char *end = NULL;
        double v = strtod(p, &end);
        if (end == p)
            return NO;
        out[filled++] = v;
        p = end;
    }
    return filled == count;
}
} // namespace
NSExceptionName const NSInvalidUnarchiveOperationException =
    @"NSInvalidUnarchiveOperationException";
NSString *const NSKeyedArchiveRootObjectKey = @"root";
@implementation NSString (NSStringSecureCoding)
+ (BOOL)supportsSecureCoding { return YES; }
- (void)encodeWithCoder:(NSCoder *)coder {
    if ([coder allowsKeyedCoding])
        [coder encodeObject:self forKey:@"NS.string"];
    else
        [coder failWithError:archiveError(@"String encoding requires a keyed coder")];
}
- (instancetype)initWithCoder:(NSCoder *)coder {
    id string = [coder allowsKeyedCoding]
        ? [coder decodeObjectOfClass:NSString.class forKey:@"NS.string"] : [coder decodeObject];
    if ([string isKindOfClass:NSString.class]) return [self initWithString:string];
    [self release];
    [coder failWithError:archiveError(@"Invalid archived string")];
    return nil;
}
@end
@implementation NSObject (NSObjectCoderMethods)
+ (NSInteger)version { return class_getVersion(self); }
+ (void)setVersion:(NSInteger)version { class_setVersion(self,(int)version); }
- (id)awakeAfterUsingCoder:(NSCoder *)coder {
    return self;
}
@end
@interface NSCoder (MineRawDecoding)
- (id)mineScalar:(NSString *)key;
@end
@implementation NSCoder {
    NSError *_decodingError;
}
- (NSDecodingFailurePolicy)decodingFailurePolicy { return NSDecodingFailurePolicyRaiseException; }
- (NSError *)error { return _decodingError; }
- (void)dealloc { [_decodingError release]; [super dealloc]; }
- (void)failWithError:(NSError *)error {
    if (!error) return;
    if (self.decodingFailurePolicy == NSDecodingFailurePolicyRaiseException)
        invalid(error.localizedDescription);
    if (!_decodingError) _decodingError = [error retain];
}
- (id)decodeObject { [self doesNotRecognizeSelector:_cmd]; return nil; }
- (NSData *)decodeDataObject { [self doesNotRecognizeSelector:_cmd]; return nil; }
- (void *)decodeBytesWithReturnedLength:(NSUInteger *)length { [self doesNotRecognizeSelector:_cmd]; return NULL; }
- (void)decodeValueOfObjCType:(const char *)type at:(void *)value {
    NSUInteger size = 0;
    if (type) NSGetSizeAndAlignment(type,&size,NULL);
    [self decodeValueOfObjCType:type at:value size:size];
}
- (void)decodeValueOfObjCType:(const char *)type at:(void *)value size:(NSUInteger)size { [self doesNotRecognizeSelector:_cmd]; }
- (void)decodeValuesOfObjCTypes:(const char *)types, ... { [self doesNotRecognizeSelector:_cmd]; }
- (void)decodeArrayOfObjCType:(const char *)type count:(NSUInteger)count at:(void *)array { [self doesNotRecognizeSelector:_cmd]; }
- (NSInteger)versionForClassName:(NSString *)className { return NSNotFound; }
- (BOOL)allowsKeyedCoding {
    return NO;
}
- (BOOL)requiresSecureCoding {
    return NO;
}
- (BOOL)containsValueForKey:(NSString *)key {
    return NO;
}
- (id)decodeObjectForKey:(NSString *)key {
    [self doesNotRecognizeSelector:_cmd];
    return nil;
}
- (id)decodeObjectOfClass:(Class)c forKey:(NSString *)key {
    return [self decodeObjectOfClasses:c ? [NSSet setWithObject:c] : nil forKey:key];
}
- (id)decodeObjectOfClasses:(NSSet *)c forKey:(NSString *)key {
    return [self decodeObjectForKey:key];
}
- (id)mineScalar:(NSString *)key {
    return [self decodeObjectForKey:key];
}
#define DECODE_NUMBER(Name, T, method)                                                             \
    -(T)decode##Name##ForKey : (NSString *)key {                                                   \
        id n = [self mineScalar:key];                                                              \
        if (n && ![n isKindOfClass:NSNumber.class]) {                                              \
            [self failWithError:archiveError(@"Expected numeric archive field")];                   \
            return 0;                                                                              \
        }                                                                                          \
        return [n method];                                                                         \
    }
DECODE_NUMBER(Bool, BOOL, boolValue)
    DECODE_NUMBER(Int, int, intValue) DECODE_NUMBER(Int32, int32_t, intValue)
        DECODE_NUMBER(Int64, int64_t, longLongValue) DECODE_NUMBER(Integer, NSInteger, integerValue)
            DECODE_NUMBER(Float, float, floatValue) DECODE_NUMBER(Double, double, doubleValue)
#undef DECODE_NUMBER
    - (const uint8_t *)decodeBytesForKey : (NSString *)key returnedLength : (NSUInteger *)length {
    id d = [self mineScalar:key];
    if (d && ![d isKindOfClass:NSData.class]) {
        [self failWithError:archiveError(@"Expected archived bytes")];
        d = nil;
    }
    if (length)
        *length = [d length];
    return (const uint8_t *)[d bytes];
}
- (NSPoint)decodePointForKey:(NSString *)key {
    double p[2] = {};
    id v = [self mineScalar:key];
    if (v && !geometry(v, p, 2)) {
        [self failWithError:archiveError(@"Invalid archived point")];
        return NSMakePoint(0,0);
    }
    return NSMakePoint(p[0], p[1]);
}
- (NSSize)decodeSizeForKey:(NSString *)key {
    NSPoint p = [self decodePointForKey:key];
    return NSMakeSize(p.x, p.y);
}
- (NSRect)decodeRectForKey:(NSString *)key {
    double p[4] = {};
    id v = [self mineScalar:key];
    if (v && !geometry(v, p, 4)) {
        [self failWithError:archiveError(@"Invalid archived rectangle")];
        return NSMakeRect(0,0,0,0);
    }
    return NSMakeRect(p[0], p[1], p[2], p[3]);
}
@end
@implementation NSKeyedUnarchiver {
    NSArray *_objects;
    NSDictionary *_top, *_frame;
    id *_cache;
    std::vector<NSUInteger> _decodedOrder;
    NSMutableDictionary *_classes;
    NSSet *_allowed;
    Class *_recordClasses;
    NSMutableIndexSet *_plainInit;
    NSMutableIndexSet *_nilReplacements;
    id (^_objectCreator)(NSCoder *);
    NSUInteger _creatorIndex;
    NSDecodingFailurePolicy _failurePolicy;
    BOOL _finished, _secure;
    NSUInteger _depth;
}
static NSMutableDictionary *classAliases;
- (instancetype)initForReadingFromData:(NSData *)data error:(NSError **)error {
    if (!(self = [super init]))
        return nil;
    NSDictionary *a = archive(data, error);
    if (!a) {
        [self release];
        return nil;
    }
    _objects = [a[@"$objects"] retain];
    _top = [a[@"$top"] retain];
    _frame = _top;
    _cache = (id *)mineAlloc(_objects.count, sizeof(id));
    memset(_cache, 0, _objects.count * sizeof(id));
    _classes = [NSMutableDictionary new];
    _failurePolicy = NSDecodingFailurePolicySetErrorAndReturn;
    _secure = YES;
    return self;
}
- (instancetype)initForReadingWithData:(NSData *)data {
    NSError *e = nil;
    self = [self initForReadingFromData:data error:&e];
    if (!self)
        invalid(e.localizedDescription);
    _failurePolicy = NSDecodingFailurePolicyRaiseException;
    _secure = NO;
    return self;
}
+ (id)unarchiveObjectWithFile:(NSString *)path {
    NSData *data = [NSData dataWithContentsOfFile:path];
    return data ? [self unarchiveObjectWithData:data] : nil;
}
+ (id)unarchiveObjectWithData:(NSData *)data {
    NSKeyedUnarchiver *u = [[[self alloc] initForReadingWithData:data] autorelease];
    id result = [u decodeObjectForKey:NSKeyedArchiveRootObjectKey];
    [u finishDecoding];
    return result;
}
+ (id)unarchiveTopLevelObjectWithData:(NSData *)data error:(NSError **)e {
    NSKeyedUnarchiver *u = [[[self alloc] initForReadingFromData:data error:e] autorelease];
    u.requiresSecureCoding = NO;
    id r = [u decodeTopLevelObjectForKey:NSKeyedArchiveRootObjectKey error:e];
    [u finishDecoding];
    return r;
}
+ (id)unarchivedObjectOfClass:(Class)c fromData:(NSData *)data error:(NSError **)e {
    return [self unarchivedObjectOfClasses:c ? [NSSet setWithObject:c] : nil fromData:data error:e];
}
+ (id)unarchivedObjectOfClasses:(NSSet *)classes fromData:(NSData *)data error:(NSError **)e {
    NSKeyedUnarchiver *u = [[[self alloc] initForReadingFromData:data error:e] autorelease];
    @try {
        id r = [u decodeObjectOfClasses:classes forKey:NSKeyedArchiveRootObjectKey];
        if (u.error && e) *e = u.error;
        [u finishDecoding];
        return r;
    } @catch (NSException *ex) {
        report(e, ex.reason);
        return nil;
    }
}
+ (void)setClass:(Class)cls forClassName:(NSString *)s {
    @synchronized(NSKeyedUnarchiver.class) {
        if (!classAliases)
            classAliases = [NSMutableDictionary new];
        if (cls)
            classAliases[s] = cls;
        else
            [classAliases removeObjectForKey:s];
    }
}
+ (Class)classForClassName:(NSString *)s {
    @synchronized(NSKeyedUnarchiver.class) {
        return classAliases[s] ?: ([s isEqual:@"NSDecimalNumberPlaceholder"] ? NSDecimalNumber.class : Nil);
    }
}
- (void)setClass:(Class)cls forClassName:(NSString *)s {
    if (cls)
        _classes[s] = cls;
    else
        [_classes removeObjectForKey:s];
}
- (Class)classForClassName:(NSString *)s {
    return _classes[s] ?: [NSKeyedUnarchiver classForClassName:s];
}
- (BOOL)allowsKeyedCoding {
    return YES;
}
@synthesize requiresSecureCoding = _secure, decodingFailurePolicy = _failurePolicy;
- (NSArray *)mineRecords {
    return _objects;
}
- (NSArray *)mineDecodedObjects {
    NSMutableArray *objects = [NSMutableArray arrayWithCapacity:_decodedOrder.size()];
    for (NSUInteger i : _decodedOrder)
        if (_cache[i]) [objects addObject:_cache[i]];
    return [[objects copy] autorelease];
}
- (NSDictionary *)mineTopRecord {
    return _top;
}
- (NSUInteger)mineReferenceIndex:(id)v {
    return indexOf(v);
}
- (NSString *)mineClassNameForRecord:(id)d {
    if (![d isKindOfClass:NSDictionary.class])
        return nil;
    NSUInteger i = indexOf([d objectForKey:@"$class"]);
    if (i >= _objects.count)
        return nil;
    id desc = _objects[i];
    if (![desc isKindOfClass:NSDictionary.class])
        return nil;
    id name = desc[@"$classname"];
    return [name isKindOfClass:NSString.class] ? name : nil;
}
- (void)mineCacheObject:(id)obj atIndex:(NSUInteger)i {
    id old = _cache[i];
    if (old == obj) return;
    if (!old && obj) _decodedOrder.push_back(i);
    if (old && !obj) {
        auto position = std::find(_decodedOrder.begin(), _decodedOrder.end(), i);
        if (position != _decodedOrder.end()) _decodedOrder.erase(position);
    }
    _cache[i] = [obj retain];
    [old release];
}
- (void)mineSubstitute:(id)obj atReference:(id)ref {
    NSUInteger i = indexOf(ref);
    if (!i || i >= _objects.count)
        invalid(@"Invalid archive replacement");
    if (!obj) {
        if (!_nilReplacements) _nilReplacements=[NSMutableIndexSet new];
        [_nilReplacements addIndex:i];
    } else [_nilReplacements removeIndex:i];
    [self mineCacheObject:obj atIndex:i];
}
- (void)mineUseClass:(Class)c atIndex:(NSUInteger)i plainInit:(BOOL)plain {
    if (!c || !i || i >= _objects.count)
        invalid(@"Invalid custom archive class");
    if (!_recordClasses) {
        _recordClasses = (Class *)mineAlloc(_objects.count, sizeof(Class));
        memset(_recordClasses, 0, _objects.count * sizeof(Class));
    }
    _recordClasses[i] = c;
    if (plain) {
        if (!_plainInit)
            _plainInit = [NSMutableIndexSet new];
        [_plainInit addIndex:i];
    }
}
- (void)mineUseCreator:(id (^)(NSCoder *))creator atIndex:(NSUInteger)i {
    if (!i || i >= _objects.count)
        invalid(@"Invalid archive creator index");
    id (^copy)(NSCoder *) = [creator copy];
    [_objectCreator release];
    _objectCreator = copy;
    _creatorIndex = i;
}
- (BOOL)containsValueForKey:(NSString *)key {
    return !_finished && !self.error && [_frame objectForKey:key] != nil;
}
- (void)mineCheckClass:(Class)c {
    if (_secure && (!c || !approved(c, _allowed)))
        invalid(@"Decoded class is outside the allowed set");
}
- (void)mineHandleDecodeException:(NSException *)exception {
    if (_failurePolicy == NSDecodingFailurePolicyRaiseException || ![exception.name isEqual:NSInvalidUnarchiveOperationException])
        @throw exception;
    [self failWithError:archiveError(exception.reason)];
}
- (id)mineScalar:(NSString *)key {
    if (self.error) return nil;
    @try {
        return [self mineReadScalar:key];
    } @catch (NSException *exception) {
        [self mineHandleDecodeException:exception];
        return nil;
    }
}
- (id)mineReadScalar:(NSString *)key {
    if (_finished)
        invalid(@"Keyed decoding has finished");
    id value = [_frame objectForKey:key];
    NSUInteger i = indexOf(value);
    if (i == NSNotFound)
        return value;
    if (!i || (_nilReplacements && [_nilReplacements containsIndex:i]))
        return nil;
    if (i >= _objects.count)
        invalid(@"Invalid scalar reference");
    id s = _objects[i];
    if ([s isKindOfClass:NSNumber.class] || [s isKindOfClass:NSString.class] ||
        [s isKindOfClass:NSData.class])
        return s;
    NSString *name = [self mineClassNameForRecord:s];
    Class c = name ? ([self classForClassName:name] ?: NSClassFromString(name)) : Nil;
    if (c == NSNumber.class || c == NSString.class || c == NSData.class) {
        NSSet *prior = _allowed;
        _allowed = [NSSet setWithObject:c];
        @try {
            return [self mineDecodeReference:value];
        } @finally {
            _allowed = prior;
        }
    }
    invalid(@"Expected an archived scalar");
}
- (NSArray *)mineSequence:(id)raw {
    if (!raw)
        return @[];
    if (![raw isKindOfClass:NSArray.class]) {
        id nested = [self mineDecodeReference:raw];
        if ([nested isKindOfClass:NSArray.class])
            return nested;
        invalid(@"Invalid archive sequence");
    }
    NSMutableArray *values = [NSMutableArray arrayWithCapacity:[raw count]];
    for (id ref in raw) {
        id value = [self mineDecodeReference:ref];
        if (!value)
            invalid(@"Invalid nil in an archived collection");
        [values addObject:value];
    }
    return values;
}
- (id)mineInit:(id)shell type:(Class)c fields:(NSDictionary *)f {
    if (c == NSArray.class || c == NSMutableArray.class || c == NSSet.class ||
        c == NSMutableSet.class)
        return [shell initWithArray:[self mineSequence:f[@"NS.objects"]]];
    if (c == NSDictionary.class || c == NSMutableDictionary.class) {
        NSArray *keys = [self mineSequence:f[@"NS.keys"]],
                *values = [self mineSequence:f[@"NS.objects"]];
        if (keys.count != values.count)
            invalid(@"Mismatched archive dictionary");
        NSMutableDictionary *d = [NSMutableDictionary dictionaryWithCapacity:keys.count];
        for (NSUInteger i = 0; i < keys.count; i++)
            d[keys[i]] = values[i];
        return [shell initWithDictionary:d];
    }
    if (c == NSString.class || c == NSMutableString.class) {
        id s = [self mineScalar:@"NS.string"] ?: [self mineScalar:@"NS.bytes"];
        if ([s isKindOfClass:NSData.class])
            return [shell initWithData:s encoding:NSUTF8StringEncoding];
        if (![s isKindOfClass:NSString.class])
            invalid(@"Invalid archived string");
        return [shell initWithString:s];
    }
    if (c == NSData.class || c == NSMutableData.class) {
        id d = [self mineScalar:@"NS.data"] ?: [self mineScalar:@"NS.bytes"];
        if (![d isKindOfClass:NSData.class])
            invalid(@"Invalid archived data");
        return [shell initWithData:d];
    }
    if (c == NSDate.class)
        return [shell initWithTimeIntervalSinceReferenceDate:[self decodeDoubleForKey:@"NS.time"]];
    if (c == NSNumber.class) {
        for (NSString *key in
             @[ @"NS.boolval", @"NS.intval", @"NS.longval", @"NS.dblval", @"NS.floatval" ]) {
            id n = [self mineScalar:key];
            if ([n isKindOfClass:NSNumber.class]) {
                [shell release];
                return [n retain];
            }
        }
        invalid(@"Invalid archived number");
    }
    if (c == NSUUID.class) {
        NSUInteger n;
        const uint8_t *bytes = [self decodeBytesForKey:@"NS.uuidbytes" returnedLength:&n];
        if (n != 16)
            invalid(@"Invalid archived UUID");
        return [shell initWithUUIDBytes:bytes];
    }
    if (c == NSNull.class) {
        [shell release];
        return [[NSNull null] retain];
    }
    if (c == NSURL.class) {
        id base = [self decodeObjectOfClass:NSURL.class forKey:@"NS.base"];
        id s = [self decodeObjectOfClass:NSString.class forKey:@"NS.relative"];
        return [shell initWithString:s relativeToURL:base];
    }
    if (c == NSError.class) {
        id domain = [self decodeObjectOfClass:NSString.class forKey:@"NSDomain"];
        id info = [self decodeObjectForKey:@"NSUserInfo"];
        return [shell initWithDomain:domain
                                code:[self decodeIntegerForKey:@"NSCode"]
                            userInfo:info];
    }
    if (![shell respondsToSelector:@selector(initWithCoder:)])
        invalid([NSString stringWithFormat:@"Archived class %@ does not implement initWithCoder:",NSStringFromClass(c)]);
    return [(id<NSCoding>)shell initWithCoder:self];
}
- (id)mineDecodeReference:(id)reference {
    if (_finished)
        invalid(@"Keyed decoding has finished");
    if (!reference)
        return nil;
    NSUInteger i = indexOf(reference);
    if (i == NSNotFound) {
        if (!([reference isKindOfClass:NSString.class] ||
              [reference isKindOfClass:NSNumber.class] || [reference isKindOfClass:NSData.class] ||
              [reference isKindOfClass:NSDate.class]))
            invalid(@"Invalid inline archive field");
        [self mineCheckClass:[reference class]];
        return reference;
    }
    if (i >= _objects.count)
        invalid(@"Archive reference out of bounds");
    if (!i || (_nilReplacements && [_nilReplacements containsIndex:i]))
        return nil;
    // Native archives can reserve an additional object-table slot for an
    // unresolved conditional reference. The nil marker is not limited to UID0.
    id record = _objects[i];
    if ([record isKindOfClass:NSString.class] && [record isEqual:@"$null"])
        return nil;
    id cached = _cache[i];
    if (cached) {
        [self mineCheckClass:object_getClass(cached)];
        return cached;
    }
    if (![record isKindOfClass:NSDictionary.class]) {
        if (!([record isKindOfClass:NSString.class] || [record isKindOfClass:NSNumber.class] ||
              [record isKindOfClass:NSData.class] || [record isKindOfClass:NSDate.class]))
            invalid(@"Invalid primitive in archive object table");
        [self mineCheckClass:object_getClass(record)];
        return record;
    }
    NSString *name = [self mineClassNameForRecord:record];
    Class c = (_recordClasses ? _recordClasses[i] : Nil)
                  ?: (name ? ([self classForClassName:name] ?: NSClassFromString(name)) : Nil);
    if (!c)
        invalid([NSString stringWithFormat:@"Unknown archived class %@",name ?: @"(missing class name)"]);
    [self mineCheckClass:c];
    if (_secure && !natural(c) &&
        (![c respondsToSelector:@selector(supportsSecureCoding)] ||
         ![(Class<NSSecureCoding>)c supportsSecureCoding]))
        invalid([NSString stringWithFormat:@"Archived class %@ at object %lu (archived name %@) does not support secure coding",
                 NSStringFromClass(c),(unsigned long)i,name ?: @"(missing class name)"]);
    if (_depth >= 512)
        invalid(@"Archive object graph is too deep");
    id shell = [c alloc];
    [self mineCacheObject:shell atIndex:i];
    [shell release];
    NSDictionary *prior = _frame;
    _frame = record;
    _depth++;
    // The cache owns the provisional object before decoding children, preserving back-references.
    @try {
        id value = (i == _creatorIndex && _objectCreator) ? _objectCreator(self) : nil;
        if (value) {
            [value retain];
        } else {
            [shell retain];
            value = [_plainInit containsIndex:i] ? [shell init] : [self mineInit:shell type:c fields:record];
        }
        if (!value)
            invalid([NSString stringWithFormat:@"Archived class %@ at object %lu failed to initialize", NSStringFromClass(c), (unsigned long)i]);
        [value autorelease];
        if ([value respondsToSelector:@selector(awakeAfterUsingCoder:)])
            value = [value awakeAfterUsingCoder:self];
        if (!value)
            invalid(@"Archived object returned no replacement");
        [self mineCheckClass:object_getClass(value)];
        [self mineCacheObject:value atIndex:i];
        return value;
    } @catch (id e) {
        [self mineCacheObject:nil atIndex:i];
        @throw;
    } @finally {
        _depth--;
        _frame = prior;
    }
}
- (id)decodeObjectForKey:(NSString *)key {
    if (self.error) return nil;
    @try {
        id result = [self mineDecodeReference:_frame[key]];
        return self.error ? nil : result;
    } @catch (NSException *exception) {
        [self mineHandleDecodeException:exception];
        return nil;
    }
}
- (id)decodeObjectOfClasses:(NSSet *)classes forKey:(NSString *)key {
    NSSet *prior = _allowed;
    _allowed = classes;
    @try {
        return [self decodeObjectForKey:key];
    } @finally {
        _allowed = prior;
    }
}
- (id)decodeTopLevelObjectForKey:(NSString *)key error:(NSError **)e {
    @try {
        id value = [self decodeObjectForKey:key];
        if (self.error && e) *e = self.error;
        return value;
    } @catch (NSException *ex) {
        report(e, ex.reason);
        return nil;
    }
}
- (id)decodeTopLevelObjectOfClass:(Class)c forKey:(NSString *)key error:(NSError **)e {
    return [self decodeTopLevelObjectOfClasses:c ? [NSSet setWithObject:c] : nil forKey:key error:e];
}
- (id)decodeTopLevelObjectOfClasses:(NSSet *)classes forKey:(NSString *)key error:(NSError **)e {
    @try {
        id value = [self decodeObjectOfClasses:classes forKey:key];
        if (self.error && e) *e = self.error;
        return value;
    } @catch (NSException *ex) {
        report(e, ex.reason);
        return nil;
    }
}
- (void)finishDecoding {
    _finished = YES;
}
- (void)dealloc {
    [_objects release];
    [_top release];
    for (NSUInteger i : _decodedOrder) [_cache[i] release];
    free(_cache);
    [_classes release];
    free(_recordClasses);
    [_plainInit release];
    [_nilReplacements release];
    [_objectCreator release];
    [super dealloc];
}
@end
