/* SPDX-License-Identifier: MIT */
#import "FoundationPrivate.h"
#import <Foundation/Foundation.h>
#import <CoreServices/AEDataModel.h>
#include <errno.h>
#include <math.h>
#include <stdlib.h>
#include <string.h>
#include <unistd.h>

static NSAppleEventDescriptor *snapshot(NSAppleEventDescriptor *d) {
    return [[d copy] autorelease];
}
static BOOL containerType(DescType t) {
    return t == typeAEList || t == typeAERecord || t == typeAppleEvent;
}
static BOOL codeType(DescType t) {
    return t == typeType || t == typeEnumerated;
}
static NSNumber *numberFromBytes(DescType t, NSData *bytes) {
#define MINE_AE_NUMBER(tag, primitive)                                                             \
    case tag: {                                                                                    \
        primitive n;                                                                               \
        if (bytes.length != sizeof(n))                                                             \
            return nil;                                                                            \
        memcpy(&n, bytes.bytes, sizeof(n));                                                        \
        return @(n);                                                                               \
    }
    switch (t) {
        MINE_AE_NUMBER(typeSInt16, int16_t)
        MINE_AE_NUMBER(typeSInt32, int32_t)
        MINE_AE_NUMBER(typeUInt32, uint32_t)
        MINE_AE_NUMBER(typeSInt64, int64_t)
        MINE_AE_NUMBER(typeIEEE32BitFloatingPoint, float)
        MINE_AE_NUMBER(typeIEEE64BitFloatingPoint, double)
        MINE_AE_NUMBER(typeBoolean, uint8_t)
    case typeTrue:
        return @YES;
    case typeFalse:
        return @NO;
    default:
        return nil;
    }
#undef MINE_AE_NUMBER
}
static NSString *textFromBytes(DescType type, NSData *bytes) {
    if (type != typeUnicodeText && type != typeUTF8Text && type != typeApplicationBundleID &&
        type != 'furl' && type != 'aprl')
        return nil;
    return [[[NSString alloc]
        initWithData:bytes
            encoding:type == typeUnicodeText ? NSUTF16LittleEndianStringEncoding
                                             : NSUTF8StringEncoding] autorelease];
}
@interface NSAppleEventManager (MineEventDispatch)
- (NSAppleEventDescriptor *)mineSend:(NSAppleEventDescriptor *)event
                             options:(NSAppleEventSendOptions)opts
                             timeout:(NSTimeInterval)seconds
                               error:(NSError **)error;
@end
@implementation NSAppleEventDescriptor {
    DescType _type;
    AEDesc _aeDesc;
    NSData *_bytes;
    NSMutableArray *_items, *_keys;
    NSMutableDictionary *_attributes;
}
- (instancetype)init {
    return [self initWithDescriptorType:typeNull data:nil];
}
- (instancetype)initWithDescriptorType:(DescType)t data:(NSData *)data {
    if ((self = [super init])) {
        _type = t;
        _aeDesc = (AEDesc){t, (AEDataStorage)self};
        if (containerType(t)) {
            if (data.length) {
                [self release];
                return nil;
            }
            _items = [NSMutableArray new];
            if (t != typeAEList)
                _keys = [NSMutableArray new];
            if (t == typeAppleEvent)
                _attributes = [NSMutableDictionary new];
        } else
            _bytes = [(data ?: NSData.data) copy];
    }
    return self;
}
- (instancetype)initWithDescriptorType:(DescType)t bytes:(const void *)b length:(NSUInteger)n {
    if (!b && n) {
        [self release];
        return nil;
    }
    return [self initWithDescriptorType:t data:[NSData dataWithBytes:b length:n]];
}
+ (NSAppleEventDescriptor *)descriptorWithDescriptorType:(DescType)t data:(NSData *)b {
    return [[[self alloc] initWithDescriptorType:t data:b] autorelease];
}
+ (NSAppleEventDescriptor *)descriptorWithDescriptorType:(DescType)t
                                                   bytes:(const void *)b
                                                  length:(NSUInteger)n {
    return [[[self alloc] initWithDescriptorType:t bytes:b length:n] autorelease];
}
+ (NSAppleEventDescriptor *)nullDescriptor {
    return [[[self alloc] init] autorelease];
}
- (instancetype)initListDescriptor {
    return [self initWithDescriptorType:typeAEList data:nil];
}
- (instancetype)initRecordDescriptor {
    return [self initWithDescriptorType:typeAERecord data:nil];
}
+ (NSAppleEventDescriptor *)listDescriptor {
    return [[[self alloc] initListDescriptor] autorelease];
}
+ (NSAppleEventDescriptor *)recordDescriptor {
    return [[[self alloc] initRecordDescriptor] autorelease];
}
+ (NSAppleEventDescriptor *)descriptorWithString:(NSString *)s {
    return s ? [self descriptorWithDescriptorType:typeUnicodeText
                                             data:[s dataUsingEncoding:
                                                          NSUTF16LittleEndianStringEncoding]]
             : nil;
}
+ (NSAppleEventDescriptor *)descriptorWithBoolean:(Boolean)b {
    Boolean normalized = b != 0;
    return [self descriptorWithDescriptorType:typeBoolean
                                        bytes:&normalized
                                       length:sizeof(normalized)];
}
+ (NSAppleEventDescriptor *)descriptorWithInt32:(int32_t)v {
    return [self descriptorWithDescriptorType:typeSInt32 bytes:&v length:sizeof(v)];
}
+ (NSAppleEventDescriptor *)descriptorWithDouble:(double)v {
    return [self descriptorWithDescriptorType:typeIEEE64BitFloatingPoint bytes:&v length:sizeof(v)];
}
+ (NSAppleEventDescriptor *)descriptorWithTypeCode:(OSType)v {
    return [self descriptorWithDescriptorType:typeType bytes:&v length:sizeof(v)];
}
+ (NSAppleEventDescriptor *)descriptorWithEnumCode:(OSType)v {
    return [self descriptorWithDescriptorType:typeEnumerated bytes:&v length:sizeof(v)];
}
+ (NSAppleEventDescriptor *)descriptorWithProcessIdentifier:(pid_t)p {
    return [self descriptorWithDescriptorType:typeKernelProcessID bytes:&p length:sizeof(p)];
}
+ (NSAppleEventDescriptor *)descriptorWithBundleIdentifier:(NSString *)s {
    return [self descriptorWithDescriptorType:typeApplicationBundleID
                                         data:[s dataUsingEncoding:NSUTF8StringEncoding]];
}
+ (NSAppleEventDescriptor *)descriptorWithFileURL:(NSURL *)fileURL {
    if (!fileURL) return nil;
    NSString *str = fileURL.absoluteString;
    if (!str.length) return nil;
    return [self descriptorWithDescriptorType:'furl'
                                         data:[str dataUsingEncoding:NSUTF8StringEncoding]];
}
+ (NSAppleEventDescriptor *)descriptorWithApplicationURL:(NSURL *)applicationURL {
    if (!applicationURL) return nil;
    NSString *str = applicationURL.absoluteString;
    if (!str.length) return nil;
    return [self descriptorWithDescriptorType:'aprl'
                                         data:[str dataUsingEncoding:NSUTF8StringEncoding]];
}
+ (NSAppleEventDescriptor *)descriptorWithDate:(NSDate *)date {
    if (!date) return nil;
    int64_t secs = (int64_t)llround(date.timeIntervalSinceReferenceDate + 3061152000.0);
    return [self descriptorWithDescriptorType:'ldt ' bytes:&secs length:sizeof(secs)];
}
+ (NSAppleEventDescriptor *)currentProcessDescriptor {
    return [self descriptorWithProcessIdentifier:getpid()];
}
- (instancetype)initWithEventClass:(AEEventClass)c
                           eventID:(AEEventID)i
                  targetDescriptor:(NSAppleEventDescriptor *)target
                          returnID:(AEReturnID)r
                     transactionID:(AETransactionID)t {
    if ((self = [self initWithDescriptorType:typeAppleEvent data:nil])) {
        if (r == kAutoGenerateReturnID) {
            static uint32_t next;
            r = (AEReturnID)(__atomic_fetch_add(&next, 1, __ATOMIC_RELAXED) % INT16_MAX + 1);
        }
        _attributes[@(keyEventClassAttr)] = [NSAppleEventDescriptor descriptorWithTypeCode:c];
        _attributes[@(keyEventIDAttr)] = [NSAppleEventDescriptor descriptorWithTypeCode:i];
        _attributes[@(keyReturnIDAttr)] =
            [NSAppleEventDescriptor descriptorWithDescriptorType:typeSInt16
                                                           bytes:&r
                                                          length:sizeof(r)];
        _attributes[@(keyTransactionIDAttr)] = [NSAppleEventDescriptor descriptorWithInt32:t];
        if (target)
            _attributes[@(keyAddressAttr)] = snapshot(target);
    }
    return self;
}
+ (NSAppleEventDescriptor *)appleEventWithEventClass:(AEEventClass)c
                                             eventID:(AEEventID)i
                                    targetDescriptor:(NSAppleEventDescriptor *)target
                                            returnID:(AEReturnID)r
                                       transactionID:(AETransactionID)t {
    return [[[self alloc] initWithEventClass:c
                                     eventID:i
                            targetDescriptor:target
                                    returnID:r
                               transactionID:t] autorelease];
}
- (DescType)descriptorType {
    return _type;
}
- (const AEDesc *)aeDesc { return &_aeDesc; }
- (NSData *)data {
    return _bytes;
}
- (id)copyWithZone:(NSZone *)zone {
    NSAppleEventDescriptor *d = [[[self class] alloc] initWithDescriptorType:_type data:_bytes];
    if (!d) return nil;
    if (_keys && !d->_keys) {
        [d->_bytes release];
        d->_bytes = nil;
        d->_items = [NSMutableArray new];
        d->_keys = [NSMutableArray new];
    }
    // Stored children are private snapshots. Readers and setters copy at the boundary.
    [d->_items addObjectsFromArray:_items];
    [d->_keys addObjectsFromArray:_keys];
    if (_attributes)
        [d->_attributes addEntriesFromDictionary:_attributes];
    return d;
}
- (NSAppleEventDescriptor *)mineRecordWithDescriptorType:(DescType)type {
    if (!_keys || _attributes) return nil;
    NSAppleEventDescriptor *record = snapshot(self);
    if (!record) return nil;
    record->_type = type;
    record->_aeDesc.descriptorType = type;
    return record;
}
- (OSType)mineCode {
    uint32_t v = 0;
    if (codeType(_type) && _bytes.length == sizeof(v))
        memcpy(&v, _bytes.bytes, sizeof(v));
    return v;
}
- (OSType)typeCodeValue {
    return [self mineCode];
}
- (OSType)enumCodeValue {
    return [self mineCode];
}
- (NSString *)stringValue {
    NSString *text = textFromBytes(_type, _bytes);
    if (text)
        return text;
    if (codeType(_type) && _bytes.length == 4) {
        uint32_t c = [self mineCode];
        unichar a[] = {c >> 24, (c >> 16) & 255, (c >> 8) & 255, c & 255};
        return [NSString stringWithCharacters:a length:4];
    }
    return [numberFromBytes(_type, _bytes) stringValue];
}
- (NSNumber *)mineNumber {
    NSNumber *n = numberFromBytes(_type, _bytes);
    if (n)
        return n;
    NSString *text = textFromBytes(_type, _bytes);
    const char *p = text.UTF8String;
    if (!p || !*p)
        return nil;
    if ([text caseInsensitiveCompare:@"true"] == NSOrderedSame)
        return @YES;
    if ([text caseInsensitiveCompare:@"false"] == NSOrderedSame)
        return @NO;
    char *end = NULL;
    errno = 0;
    double v = strtod(p, &end);
    return end != p && !*end && errno != ERANGE ? @(v) : nil;
}
- (double)doubleValue {
    return [self mineNumber].doubleValue;
}
- (int32_t)int32Value {
    double n = [self mineNumber].doubleValue;
    return isfinite(n) && n >= INT32_MIN && n <= INT32_MAX ? (int32_t)n : 0;
}
- (Boolean)booleanValue {
    return [self mineNumber].doubleValue != 0;
}
- (NSURL *)fileURLValue {
    if (_type == 'alis') {
        return [NSURL URLByResolvingBookmarkData:_bytes options:0 relativeToURL:nil
                             bookmarkDataIsStale:NULL error:NULL];
    }
    if (_type == 'furl' || _type == 'aprl') {
        NSString *s = textFromBytes(_type, _bytes);
        if (!s.length) return nil;
        if ([s hasPrefix:@"/"]) return [NSURL fileURLWithPath:s];
        return [NSURL URLWithString:s];
    }
    NSString *s = textFromBytes(_type, _bytes);
    if (s.length) {
        if ([s hasPrefix:@"file:"]) return [NSURL URLWithString:s];
        if ([s hasPrefix:@"/"]) return [NSURL fileURLWithPath:s];
    }
    return nil;
}
- (NSDate *)dateValue {
    if (_type == 'ldt ' && _bytes.length == sizeof(int64_t)) {
        int64_t secs = 0;
        memcpy(&secs, _bytes.bytes, sizeof(secs));
        return [NSDate dateWithTimeIntervalSinceReferenceDate:(double)secs - 3061152000.0];
    }
    return nil;
}
- (NSAppleEventDescriptor *)coerceToDescriptorType:(DescType)t {
    if (t == _type || t == typeWildCard)
        return snapshot(self);
    if (t == 'furl') {
        NSURL *url = self.fileURLValue;
        return url ? [NSAppleEventDescriptor descriptorWithFileURL:url] : nil;
    }
    if (t == typeUnicodeText || t == typeUTF8Text) {
        NSString *s = self.stringValue;
        if (!s)
            return nil;
        return t == typeUnicodeText
                   ? [NSAppleEventDescriptor descriptorWithString:s]
                   : [NSAppleEventDescriptor
                         descriptorWithDescriptorType:t
                                                 data:[s dataUsingEncoding:NSUTF8StringEncoding]];
    }
    if (codeType(t)) {
        uint32_t code = 0;
        if (codeType(_type) && _bytes.length == 4)
            code = self.typeCodeValue;
        else {
            NSString *s = textFromBytes(_type, _bytes);
            if (s.length != 4)
                return nil;
            for (NSUInteger i = 0; i < 4; i++) {
                unichar u = [s characterAtIndex:i];
                if (u > 255)
                    return nil;
                code = (code << 8) | u;
            }
        }
        return [NSAppleEventDescriptor descriptorWithDescriptorType:t
                                                              bytes:&code
                                                             length:sizeof(code)];
    }
    NSNumber *n = [self mineNumber];
    if (!n)
        return nil;
    double v = n.doubleValue;
    if (t == typeIEEE64BitFloatingPoint)
        return [NSAppleEventDescriptor descriptorWithDouble:v];
    if (t == typeBoolean)
        return [NSAppleEventDescriptor descriptorWithBoolean:v != 0];
    if (t == typeSInt32 && isfinite(v) && v >= INT32_MIN && v <= INT32_MAX)
        return [NSAppleEventDescriptor descriptorWithInt32:(int32_t)v];
    return nil;
}
- (BOOL)isRecordDescriptor {
    return _keys != nil;
}
- (NSInteger)numberOfItems {
    return _items.count;
}
- (NSAppleEventDescriptor *)descriptorAtIndex:(NSInteger)i {
    return i >= 1 && (NSUInteger)i <= _items.count ? snapshot(_items[i - 1]) : nil;
}
- (AEKeyword)keywordForDescriptorAtIndex:(NSInteger)i {
    return i >= 1 && (NSUInteger)i <= _keys.count ? [_keys[i - 1] unsignedIntValue] : 0;
}
- (void)insertDescriptor:(NSAppleEventDescriptor *)d atIndex:(NSInteger)i {
    if (_type != typeAEList || !d || i < 0 || (NSUInteger)i > _items.count + 1)
        return;
    if (!i || (NSUInteger)i == _items.count + 1)
        [_items addObject:snapshot(d)];
    else
        _items[i - 1] = snapshot(d);
}
- (void)removeDescriptorAtIndex:(NSInteger)i {
    if (i > 0 && (NSUInteger)i <= _items.count) {
        [_items removeObjectAtIndex:i - 1];
        [_keys removeObjectAtIndex:i - 1];
    }
}
- (NSUInteger)mineIndexForKeyword:(AEKeyword)k {
    return _keys ? [_keys indexOfObject:@(k)] : NSNotFound;
}
- (NSAppleEventDescriptor *)descriptorForKeyword:(AEKeyword)k {
    NSUInteger i = [self mineIndexForKeyword:k];
    return i == NSNotFound ? nil : snapshot(_items[i]);
}
- (void)setDescriptor:(NSAppleEventDescriptor *)d forKeyword:(AEKeyword)k {
    if (!_keys || !d)
        return;
    NSUInteger i = [self mineIndexForKeyword:k];
    NSAppleEventDescriptor *copy = snapshot(d);
    if (i != NSNotFound)
        _items[i] = copy;
    else {
        [_keys addObject:@(k)];
        [_items addObject:copy];
    }
}
- (void)removeDescriptorWithKeyword:(AEKeyword)k {
    NSUInteger i = [self mineIndexForKeyword:k];
    if (i != NSNotFound)
        [self removeDescriptorAtIndex:i + 1];
}
- (NSAppleEventDescriptor *)paramDescriptorForKeyword:(AEKeyword)k {
    return _type == typeAppleEvent ? [self descriptorForKeyword:k] : nil;
}
- (void)setParamDescriptor:(NSAppleEventDescriptor *)d forKeyword:(AEKeyword)k {
    if (_type == typeAppleEvent)
        [self setDescriptor:d forKeyword:k];
}
- (void)removeParamDescriptorWithKeyword:(AEKeyword)k {
    if (_type == typeAppleEvent)
        [self removeDescriptorWithKeyword:k];
}
- (NSAppleEventDescriptor *)attributeDescriptorForKeyword:(AEKeyword)k {
    return snapshot(_attributes[@(k)]);
}
- (void)setAttributeDescriptor:(NSAppleEventDescriptor *)d forKeyword:(AEKeyword)k {
    if (_attributes && d)
        _attributes[@(k)] = snapshot(d);
}
- (AEEventClass)eventClass {
    return [_attributes[@(keyEventClassAttr)] typeCodeValue];
}
- (AEEventID)eventID {
    return [_attributes[@(keyEventIDAttr)] typeCodeValue];
}
- (AEReturnID)returnID {
    return [_attributes[@(keyReturnIDAttr)] int32Value];
}
- (AETransactionID)transactionID {
    return [_attributes[@(keyTransactionIDAttr)] int32Value];
}
- (NSAppleEventDescriptor *)sendEventWithOptions:(NSAppleEventSendOptions)o
                                         timeout:(NSTimeInterval)t
                                           error:(NSError **)e {
    return [NSAppleEventManager.sharedAppleEventManager mineSend:self options:o timeout:t error:e];
}
- (NSString *)description {
    uint32_t t = _type;
    return [NSString stringWithFormat:@"<NSAppleEventDescriptor %c%c%c%c %@>", (t >> 24) & 255,
                                      (t >> 16) & 255, (t >> 8) & 255, t & 255,
                                      self.stringValue ?: (_items ?: _bytes)];
}
- (void)dealloc {
    [_bytes release];
    [_items release];
    [_keys release];
    [_attributes release];
    [super dealloc];
}
@end
