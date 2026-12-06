/* SPDX-License-Identifier: MIT */
#import "FoundationPrivate.h"
#import <Foundation/NSValue.h>
#import <Foundation/NSKeyedArchiver.h>
#import <Foundation/NSNumber.h>
#include <string.h>

struct Layout {
    NSUInteger size, align;
};
static __attribute__((noreturn)) void badType(void) {
    mineRaise(NSInvalidArgumentException, @"Unsupported or invalid Objective-C type encoding");
}
static NSUInteger alignUp(NSUInteger n, NSUInteger a) {
    if (n > SIZE_MAX - (a - 1))
        badType();
    return (n + a - 1) & ~(a - 1);
}
static void skipName(const char **cursor) {
    const char *p = *cursor + 1;
    while (*p && *p != '"')
        p++;
    if (!*p)
        badType();
    *cursor = p + 1;
}
/* Parse one Darwin encoding. Pointees may be opaque; by-value
 * aggregates need field layouts and final tail padding. */
static struct Layout parse(const char **cursor, BOOL indirect) {
    const char *p = *cursor;
    while (*p && strchr("rnNoORV", *p))
        p++;
    char kind = *p++;
    struct Layout t = {0, 1};
    switch (kind) {
    case 'c':
    case 'C':
    case 'B':
        t = (struct Layout){1, 1};
        break;
    case 's':
    case 'S':
        t = (struct Layout){2, 2};
        break;
    case 'i':
    case 'I':
    /* The legacy long encoding stays 32 bits; Clang emits q/Q for LP64 long. */
    case 'l':
    case 'L':
    case 'f':
        t = (struct Layout){4, 4};
        break;
    case 'q':
    case 'Q':
    case 'd':
    case '#':
    case ':':
    case '*':
        t = (struct Layout){8, 8};
        break;
    case 'D':
        t = (struct Layout){sizeof(long double), _Alignof(long double)};
        break;
    case 'v':
        break;
    case '?':
        if (!indirect)
            badType();
        break;
    case '@':
        if (*p == '?')
            p++;
        else if (*p == '"')
            skipName(&p);
        t = (struct Layout){8, 8};
        break;
    case '^':
        parse(&p, YES);
        t = (struct Layout){8, 8};
        break;
    case 'j':
        if (*p != 'f' && *p != 'd' && *p != 'D')
            badType();
        t = parse(&p, NO);
        t.size *= 2;
        break;
    case '[': {
        NSUInteger count = 0;
        if (*p < '0' || *p > '9')
            badType();
        do {
            unsigned digit = (unsigned)(*p++ - '0');
            if (count > (SIZE_MAX - digit) / 10)
                badType();
            count = 10 * count + digit;
        } while (*p >= '0' && *p <= '9');
        t = parse(&p, indirect);
        if (*p++ != ']' || (t.size && count > SIZE_MAX / t.size))
            badType();
        t.size *= count;
        break;
    }
    case '{':
    case '(': {
        char end = kind == '{' ? '}' : ')';
        while (*p && *p != '=' && *p != end)
            p++;
        if (*p == end && indirect) {
            p++;
            break;
        }
        if (*p++ != '=')
            badType();
        while (*p && *p != end) {
            if (*p == '"')
                skipName(&p);
            struct Layout field = parse(&p, indirect);
            if (t.align < field.align)
                t.align = field.align;
            if (kind == '(') {
                if (t.size < field.size)
                    t.size = field.size;
            } else {
                t.size = alignUp(t.size, field.align);
                if (field.size > SIZE_MAX - t.size)
                    badType();
                t.size += field.size;
            }
        }
        if (*p++ != end)
            badType();
        t.size = alignUp(t.size, t.align);
        break;
    }
    default:
        badType();
    }
    *cursor = p;
    return t;
}
const char *NSGetSizeAndAlignment(const char *type, NSUInteger *size, NSUInteger *alignment) {
    if (!type || !*type)
        badType();
    struct Layout layout = parse(&type, NO);
    if (size)
        *size = layout.size;
    if (alignment)
        *alignment = layout.align;
    return type;
}
@interface MineBoxedValue : NSValue {
    char *_encoding;
    void *_bytes;
    NSUInteger _size;
}
- (instancetype)mineInitWithBytes:(const void *)bytes objCType:(const char *)type;
@end
@implementation MineBoxedValue
- (Class)classForCoder { return NSValue.class; }
- (instancetype)mineInitWithBytes:(const void *)p objCType:(const char *)type {
    if ((self = [super init])) {
        @try {
            const char *end = NSGetSizeAndAlignment(type, &_size, NULL);
            if (*end || !_size || !p)
                mineRaise(NSInvalidArgumentException, @"Expected one nonempty typed value");
            NSUInteger n = (NSUInteger)(end - type);
            _encoding = mineAlloc(n + 1, 1);
            memcpy(_encoding, type, n + 1);
            _bytes = mineAlloc(_size, 1);
            memcpy(_bytes, p, _size);
        } @catch (id e) {
            [self release];
            @throw;
        }
    }
    return self;
}
- (const char *)objCType {
    return _encoding;
}
- (void)getValue:(void *)p size:(NSUInteger)size {
    if (!p || size < _size)
        mineRaise(NSInvalidArgumentException, @"Buffer too small for NSValue");
    memcpy(p, _bytes, _size);
}
- (void)dealloc {
    free(_encoding);
    free(_bytes);
    [super dealloc];
}
@end
@implementation NSValue
+ (BOOL)supportsSecureCoding { return YES; }
- (void)encodeWithCoder:(NSCoder *)coder {
    if (!coder.allowsKeyedCoding)
        mineRaise(NSInvalidArchiveOperationException, @"NSValue requires a keyed encoder");
    const char *type = self.objCType;
    NSUInteger size = 0;
    const char *end = NSGetSizeAndAlignment(type, &size, NULL);
    if (*end || !size)
        mineRaise(NSInvalidArchiveOperationException, @"Invalid NSValue type");
    void *bytes = mineAlloc(size, 1);
    @try {
        [self getValue:bytes size:size];
        // Keep an exact typed payload, including aggregate padding and floating
        // point bit patterns. These names are Mine's format, not native keys.
        [coder encodeObject:[NSString stringWithUTF8String:type] forKey:@"Mine.objCType"];
        [coder encodeBytes:bytes length:size forKey:@"Mine.bytes"];
        // The public Foundation implementation uses these special flags and
        // geometry fields. Other readers may ignore our additional raw payload.
        if (!strcmp(type, @encode(NSPoint))) {
            [coder encodeInteger:1 forKey:@"NS.special"];
            [coder encodePoint:*(NSPoint *)bytes forKey:@"NS.pointval"];
        } else if (!strcmp(type, @encode(NSSize))) {
            [coder encodeInteger:2 forKey:@"NS.special"];
            [coder encodeSize:*(NSSize *)bytes forKey:@"NS.sizeval"];
        } else if (!strcmp(type, @encode(NSRect))) {
            [coder encodeInteger:3 forKey:@"NS.special"];
            [coder encodeRect:*(NSRect *)bytes forKey:@"NS.rectval"];
        } else if (!strcmp(type, @encode(NSRange))) {
            NSRange range = *(NSRange *)bytes;
            [coder encodeInteger:4 forKey:@"NS.special"];
            [coder encodeObject:@(range.location) forKey:@"NS.rangeval.location"];
            [coder encodeObject:@(range.length) forKey:@"NS.rangeval.length"];
        }
    } @finally { free(bytes); }
}
- (instancetype)initWithCoder:(NSCoder *)coder {
    NSValue *result = nil;
    @try {
        if (!coder.allowsKeyedCoding)
            mineRaise(NSInvalidUnarchiveOperationException, @"NSValue requires a keyed decoder");
        BOOL hasType = [coder containsValueForKey:@"Mine.objCType"];
        BOOL hasBytes = [coder containsValueForKey:@"Mine.bytes"];
        if (hasType || hasBytes) {
            if (!hasType || !hasBytes)
                mineRaise(NSInvalidUnarchiveOperationException, @"Incomplete NSValue typed payload");
            NSString *name = [coder decodeObjectOfClass:NSString.class forKey:@"Mine.objCType"];
            NSUInteger length = 0, size = 0;
            const uint8_t *bytes = [coder decodeBytesForKey:@"Mine.bytes" returnedLength:&length];
            if (![name isKindOfClass:NSString.class] || !name.length || !bytes)
                mineRaise(NSInvalidUnarchiveOperationException, @"Invalid NSValue typed payload");
            const char *type = name.UTF8String;
            if (!type || strlen(type) != [name lengthOfBytesUsingEncoding:NSUTF8StringEncoding])
                mineRaise(NSInvalidUnarchiveOperationException, @"Invalid archived NSValue type string");
            @try {
                const char *end = NSGetSizeAndAlignment(type, &size, NULL);
                if (*end || !size || size != length)
                    mineRaise(NSInvalidUnarchiveOperationException, @"NSValue type and byte count differ");
            } @catch (NSException *exception) {
                if ([exception.name isEqual:NSInvalidArgumentException])
                    mineRaise(NSInvalidUnarchiveOperationException, @"Invalid archived NSValue type encoding");
                @throw;
            }
            result = [[MineBoxedValue alloc] mineInitWithBytes:bytes objCType:type];
        } else if ([coder containsValueForKey:@"NS.special"]) {
            NSInteger special = [coder decodeIntegerForKey:@"NS.special"];
            switch (special) {
            case 1: {
                if (![coder containsValueForKey:@"NS.pointval"])
                    mineRaise(NSInvalidUnarchiveOperationException, @"Missing archived NSValue point");
                NSPoint point = [coder decodePointForKey:@"NS.pointval"];
                result = [[MineBoxedValue alloc] mineInitWithBytes:&point objCType:@encode(NSPoint)];
                break;
            }
            case 2: {
                if (![coder containsValueForKey:@"NS.sizeval"])
                    mineRaise(NSInvalidUnarchiveOperationException, @"Missing archived NSValue size");
                NSSize size = [coder decodeSizeForKey:@"NS.sizeval"];
                result = [[MineBoxedValue alloc] mineInitWithBytes:&size objCType:@encode(NSSize)];
                break;
            }
            case 3: {
                if (![coder containsValueForKey:@"NS.rectval"])
                    mineRaise(NSInvalidUnarchiveOperationException, @"Missing archived NSValue rectangle");
                NSRect rect = [coder decodeRectForKey:@"NS.rectval"];
                result = [[MineBoxedValue alloc] mineInitWithBytes:&rect objCType:@encode(NSRect)];
                break;
            }
            case 4: {
                if (![coder containsValueForKey:@"NS.rangeval.location"] || ![coder containsValueForKey:@"NS.rangeval.length"])
                    mineRaise(NSInvalidUnarchiveOperationException, @"Missing archived NSValue range");
                NSNumber *location = [coder decodeObjectOfClass:NSNumber.class forKey:@"NS.rangeval.location"];
                NSNumber *length = [coder decodeObjectOfClass:NSNumber.class forKey:@"NS.rangeval.length"];
                if (!location || !length)
                    mineRaise(NSInvalidUnarchiveOperationException, @"Invalid archived NSValue range fields");
                NSRange range = NSMakeRange(location.unsignedIntegerValue, length.unsignedIntegerValue);
                result = [[MineBoxedValue alloc] mineInitWithBytes:&range objCType:@encode(NSRange)];
                break;
            }
            default:
                mineRaise(NSInvalidUnarchiveOperationException, @"Unsupported archived NSValue special type");
            }
        } else mineRaise(NSInvalidUnarchiveOperationException, @"Unsupported archived NSValue payload");
        if (coder.error) {
            [result release]; result = nil;
            mineRaise(NSInvalidUnarchiveOperationException, @"Invalid NSValue archive fields");
        }
    } @catch (id exception) {
        [self release];
        @throw;
    }
    [self release];
    return (id)result;
}
+ (NSValue *)valueWithBytes:(const void *)p objCType:(const char *)type {
    return [[[self alloc] initWithBytes:p objCType:type] autorelease];
}
+ (NSValue *)value:(const void *)p withObjCType:(const char *)type {
    return [self valueWithBytes:p objCType:type];
}
- (instancetype)initWithBytes:(const void *)p objCType:(const char *)type {
    [self release];
    return (id)[[MineBoxedValue alloc] mineInitWithBytes:p objCType:type];
}
- (const char *)objCType {
    mineRaise(NSInternalInconsistencyException, @"Value subclass requires objCType");
}
- (void)getValue:(void *)p size:(NSUInteger)n {
    mineRaise(NSInternalInconsistencyException, @"Value subclass requires getValue:size:");
}
- (void)getValue:(void *)p {
    NSUInteger size;
    NSGetSizeAndAlignment(self.objCType, &size, NULL);
    [self getValue:p size:size];
}
- (BOOL)isEqualToValue:(NSValue *)other {
    if (self == other)
        return YES;
    if (!other || strcmp(self.objCType, other.objCType))
        return NO;
    NSUInteger size;
    NSGetSizeAndAlignment(self.objCType, &size, NULL);
    unsigned char *pair = mineAlloc(size, 2);
    @try {
        [self getValue:pair size:size];
        [other getValue:pair + size size:size];
        return memcmp(pair, pair + size, size) == 0;
    } @finally {
        free(pair);
    }
}
- (BOOL)isEqual:(id)o {
    return [o isKindOfClass:[NSValue class]] && [self isEqualToValue:o];
}
- (NSUInteger)hash {
    NSUInteger size;
    NSGetSizeAndAlignment(self.objCType, &size, NULL);
    unsigned char *bytes = mineAlloc(size, 1);
    @try {
        [self getValue:bytes size:size];
        NSUInteger hash = size;
        for (NSUInteger i = 0; i < size; i++)
            hash = hash * 31 + bytes[i];
        return hash;
    } @finally {
        free(bytes);
    }
}
- (id)copyWithZone:(NSZone *)zone {
    return [self retain];
}
#define TYPED_VALUE(Setter, Getter, Type)                                                          \
    +(NSValue *)Setter : (Type)v {                                                                 \
        return [self valueWithBytes:&v objCType:@encode(Type)];                                    \
    }                                                                                              \
    -(Type)Getter {                                                                                \
        if (strcmp([self objCType], @encode(Type)))                                                \
            mineRaise(NSInvalidArgumentException, @"NSValue type mismatch");                       \
        Type v;                                                                                    \
        [self getValue:&v size:sizeof(v)];                                                         \
        return v;                                                                                  \
    }
TYPED_VALUE(valueWithPoint, pointValue, NSPoint)
TYPED_VALUE(valueWithSize, sizeValue, NSSize)
TYPED_VALUE(valueWithRect, rectValue, NSRect)
TYPED_VALUE(valueWithEdgeInsets, edgeInsetsValue, NSEdgeInsets)
TYPED_VALUE(valueWithRange, rangeValue, NSRange)
TYPED_VALUE(valueWithNonretainedObject, nonretainedObjectValue, id)
+ (NSValue *)valueWithPointer:(const void *)p {
    return [self valueWithBytes:&p objCType:@encode(void *)];
}
- (void *)pointerValue {
    void *pointer;
    if (![self objCType] || [self objCType][0] != '^')
        mineRaise(NSInvalidArgumentException, @"Expected pointer value");
    [self getValue:&pointer size:sizeof(pointer)];
    return pointer;
}
@end
