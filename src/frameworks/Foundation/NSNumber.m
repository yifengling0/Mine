/* SPDX-License-Identifier: MIT */
#import "FoundationPrivate.h"
#import <CoreFoundation/CoreFoundation.h>
#import <Foundation/NSDecimalNumber.h>
#import <Foundation/NSNull.h>
#import <Foundation/NSNumber.h>
#include <math.h>
#include <stdio.h>
#include <string.h>

/* Keep the integer bits until the caller explicitly asks for a conversion. */
typedef union {
    signed char c;
    unsigned char C;
    short s;
    unsigned short S;
    int i;
    unsigned int I;
    long long q;
    unsigned long long Q;
    float f;
    double d;
    _Bool B;
} NumberBits;

@interface MineStoredNumber : NSNumber {
    NumberBits _bits;
    const char *_type;
    NSUInteger _length;
}
- (instancetype)initWithStorage:(const void *)pointer length:(NSUInteger)n type:(const char *)type;
@end
@implementation MineStoredNumber
- (instancetype)initWithStorage:(const void *)pointer length:(NSUInteger)n type:(const char *)type {
    if ((self = [super init])) {
        memcpy(&_bits, pointer, n);
        _length = n;
        _type = type;
    }
    return self;
}
- (const char *)objCType {
    return _type;
}
- (void)getValue:(void *)p size:(NSUInteger)n {
    if (!p || n < _length)
        mineRaise(NSInvalidArgumentException, @"Number buffer is too small");
    memcpy(p, &_bits, _length);
}
@end

// Render bindings and collection indices repeatedly box the same small integers.
// Keep their exact Objective-C type and publish an immutable instance per slot.
static NSNumber *smallInteger(uintptr_t *slot, const void *value, NSUInteger size,
                              const char *type) {
    uintptr_t existing = __atomic_load_n(slot, __ATOMIC_ACQUIRE);
    if (existing)
        return (NSNumber *)existing;
    NSNumber *number = [[MineStoredNumber alloc] initWithStorage:value length:size type:type];
    if (__atomic_compare_exchange_n(slot, &existing, (uintptr_t)number, NO,
                                    __ATOMIC_ACQ_REL, __ATOMIC_ACQUIRE))
        return number;
    [number release];
    return (NSNumber *)existing;
}

typedef struct {
    uint64_t magnitude;
    double real;
    BOOL floating, negative;
} NumericValue;

static NumericValue signedValue(int64_t value) {
    uint64_t bits = value;
    return (NumericValue){.magnitude = value < 0 ? 0 - bits : bits, .negative = value < 0};
}

static NumericValue numericValue(NSNumber *n) {
    NumberBits bits = {0};
    [n getValue:&bits size:sizeof(bits)];
    switch (n.objCType[0]) {
    case 'c': return signedValue(bits.c);
    case 's': return signedValue(bits.s);
    case 'i': case 'l': return signedValue(bits.i);
    case 'q': return signedValue(bits.q);
    case 'C': return (NumericValue){.magnitude = bits.C};
    case 'B': return (NumericValue){.magnitude = bits.B};
    case 'S': return (NumericValue){.magnitude = bits.S};
    case 'I': case 'L': return (NumericValue){.magnitude = bits.I};
    case 'Q': return (NumericValue){.magnitude = bits.Q};
    case 'f': return (NumericValue){.real = bits.f, .floating = YES};
    case 'd': return (NumericValue){.real = bits.d, .floating = YES};
    default:
        mineRaise(NSInvalidArgumentException, @"Unknown numeric storage");
    }
}

static double asDouble(NumericValue value) {
    if (value.floating) return value.real;
    return value.negative ? -(double)value.magnitude : (double)value.magnitude;
}

static NSComparisonResult compareMagnitude(uint64_t integer, double real) {
    if (real >= 0x1p64) return NSOrderedAscending;
    uint64_t whole = (uint64_t)real;
    if (integer != whole) return integer < whole ? NSOrderedAscending : NSOrderedDescending;
    return real > (double)whole ? NSOrderedAscending : NSOrderedSame;
}

static NSComparisonResult compareIntegerToReal(NumericValue integer, double real) {
    if (isnan(real)) return integer.negative ? NSOrderedAscending : NSOrderedDescending;
    BOOL realNegative = real < 0;
    if (integer.negative != realNegative)
        return integer.negative ? NSOrderedAscending : NSOrderedDescending;
    NSComparisonResult order = compareMagnitude(integer.magnitude, fabs(real));
    return integer.negative ? -order : order;
}
static unsigned long long integerBits(NSNumber *n) {
    NumericValue number = numericValue(n);
    if (!number.floating)
        return number.negative ? 0 - number.magnitude : number.magnitude;
    double v = number.real;
    if (isnan(v) || v >= 0x1p64 || v < -0x1p63)
        return 0;
    return v < 0 ? (unsigned long long)(long long)v : (unsigned long long)v;
}
@implementation NSNumber
#define NUMBER_INIT(Name, T)                                                                       \
    -(instancetype)initWith##Name : (T)value {                                                     \
        [self release];                                                                            \
        return (id)[[MineStoredNumber alloc] initWithStorage:&value                                \
                                                      length:sizeof(value)                         \
                                                        type:@encode(T)];                          \
    }
#define NUMBER_CONSTRUCTOR(Name, T)                                                                \
    +(NSNumber *)numberWith##Name : (T)value {                                                     \
        return [[[self alloc] initWith##Name:value] autorelease];                                  \
    }                                                                                              \
    NUMBER_INIT(Name, T)
#define INTEGER_METHODS(Name, Getter, T)                                                           \
    +(NSNumber *)numberWith##Name : (T)value {                                                     \
        static uintptr_t slots[32];                                                                \
        if ((uint64_t)value < 32 && self == [NSNumber class])                                      \
            return smallInteger(&slots[(NSUInteger)value], &value, sizeof(value), @encode(T));     \
        return [[[self alloc] initWith##Name:value] autorelease];                                  \
    }                                                                                              \
    NUMBER_INIT(Name, T)                                                                           \
    -(T)Getter {                                                                                   \
        return (T)integerBits(self);                                                               \
    }
INTEGER_METHODS(Char, charValue, signed char)
INTEGER_METHODS(UnsignedChar, unsignedCharValue, unsigned char)
INTEGER_METHODS(Short, shortValue, short)
INTEGER_METHODS(UnsignedShort, unsignedShortValue, unsigned short)
INTEGER_METHODS(Int, intValue, int)
INTEGER_METHODS(UnsignedInt, unsignedIntValue, unsigned int)
INTEGER_METHODS(Long, longValue, long)
INTEGER_METHODS(UnsignedLong, unsignedLongValue, unsigned long)
INTEGER_METHODS(LongLong, longLongValue, long long)
INTEGER_METHODS(UnsignedLongLong, unsignedLongLongValue, unsigned long long)
INTEGER_METHODS(Integer, integerValue, NSInteger)
INTEGER_METHODS(UnsignedInteger, unsignedIntegerValue, NSUInteger)
NUMBER_CONSTRUCTOR(Float, float)
NUMBER_CONSTRUCTOR(Double, double)
- (instancetype)initWithBool:(BOOL)value {
    [self release];
    return [(NSNumber *)(value ? kCFBooleanTrue : kCFBooleanFalse) retain];
}
- (BOOL)mineIsBoolean {
    return NO;
}
+ (NSNumber *)numberWithBool:(BOOL)v {
    return (NSNumber *)(v ? kCFBooleanTrue : kCFBooleanFalse);
}
- (float)floatValue {
    NumericValue value = numericValue(self);
    if (value.floating) return (float)value.real;
    return value.negative ? -(float)value.magnitude : (float)value.magnitude;
}
- (double)doubleValue {
    return asDouble(numericValue(self));
}
- (BOOL)boolValue {
    NumericValue value = numericValue(self);
    return value.floating ? value.real != 0 : value.magnitude != 0;
}
- (void)getValue:(void *)p {
    NSUInteger size;
    NSGetSizeAndAlignment(self.objCType, &size, NULL);
    [self getValue:p size:size];
}
- (NSComparisonResult)compare:(NSNumber *)other {
    if (!other)
        mineRaise(NSInvalidArgumentException, @"Missing number to compare");
    if ([other isKindOfClass:NSDecimalNumber.class])
        return -[other compare:self];
    NumericValue left = numericValue(self), right = numericValue(other);
    if (!left.floating && !right.floating) {
        if (left.negative != right.negative)
            return left.negative ? NSOrderedAscending : NSOrderedDescending;
        if (left.magnitude == right.magnitude) return NSOrderedSame;
        BOOL less = left.magnitude < right.magnitude;
        return less != left.negative ? NSOrderedAscending : NSOrderedDescending;
    }
    if (!left.floating) return compareIntegerToReal(left, right.real);
    if (!right.floating) return -compareIntegerToReal(right, left.real);
    double a = left.real, b = right.real;
    if (isnan(a))
        return isnan(b) ? NSOrderedSame : (signbit(b) ? NSOrderedDescending : NSOrderedAscending);
    if (isnan(b))
        return signbit(a) ? NSOrderedAscending : NSOrderedDescending;
    return a < b ? NSOrderedAscending : a > b ? NSOrderedDescending : NSOrderedSame;
}
- (BOOL)isEqualToNumber:(NSNumber *)v {
    return v && (self == v || [self compare:v] == NSOrderedSame);
}
- (BOOL)isEqual:(id)o {
    return [o isKindOfClass:[NSNumber class]] && [self isEqualToNumber:o];
}
- (BOOL)isEqualToValue:(NSValue *)v {
    return [self isEqual:v];
}
- (NSUInteger)hash {
    union {
        double d;
        NSUInteger bits;
    } u = {[self doubleValue]};
    return u.d == 0 ? 0 : isnan(u.d) ? NSUIntegerMax : u.bits;
}
- (NSString *)stringValue {
    char buffer[96];
    char type = self.objCType[0];
    if (type == 'f' || type == 'd')
        snprintf(buffer, sizeof(buffer), type == 'f' ? "%.9g" : "%.17g", self.doubleValue);
    else if (strchr("CSILQB", type))
        snprintf(buffer, sizeof(buffer), "%llu", self.unsignedLongLongValue);
    else
        snprintf(buffer, sizeof(buffer), "%lld", self.longLongValue);
    return [NSString stringWithUTF8String:buffer];
}
- (NSString *)description {
    return self.stringValue;
}
- (NSString *)descriptionWithLocale:(id)locale {
    return self.stringValue;
}
@end

@interface __NSCFBoolean : NSNumber
@end
extern char booleanClass __asm__("_OBJC_CLASS_$___NSCFBoolean");
// Constant-object imports take the address of the same immortal singleton that
// kCFBooleanTrue/False point at; no second Boolean representation is introduced.
struct { void *isa; } trueValue __asm__("___kCFBooleanTrue")={&booleanClass};
struct { void *isa; } falseValue __asm__("___kCFBooleanFalse")={&booleanClass};
CFBooleanRef const kCFBooleanTrue=(CFBooleanRef)&trueValue,kCFBooleanFalse=(CFBooleanRef)&falseValue;
@implementation __NSCFBoolean
- (BOOL)mineIsBoolean { return YES; }
- (const char *)objCType { return @encode(BOOL); }
- (void)getValue:(void *)buffer size:(NSUInteger)size {
    if(!buffer || size<sizeof(BOOL))[[NSException exceptionWithName:NSInvalidArgumentException reason:@"Boolean buffer is too small" userInfo:nil] raise];
    *(BOOL *)buffer=(void *)self==(void *)&trueValue;
}
- (instancetype)retain { return self; }
- (oneway void)release {}
- (instancetype)autorelease { return self; }
- (NSUInteger)retainCount { return NSUIntegerMax; }
- (BOOL)allowsWeakReference { return YES; }
- (BOOL)retainWeakReference { return YES; }
@end

/* Available before any dependent +load, using the existing static empty
 * collection representation: one raw isa and immortal object ownership. */
extern char nullClass __asm__("_OBJC_CLASS_$_NSNull");
static struct {void *isa;} nullStorage={&nullClass};
static NSNull *const singletonNull=(NSNull *)&nullStorage;
CFNullRef const kCFNull = (CFNullRef)&nullStorage;
@implementation NSNull
- (instancetype)retain{return self;}
- (oneway void)release{}
- (instancetype)autorelease{return self;}
- (NSUInteger)retainCount{return NSUIntegerMax;}
- (BOOL)allowsWeakReference{return YES;}
- (BOOL)retainWeakReference{return YES;}
+ (NSNull *)null {
    return singletonNull;
}
+ (instancetype)allocWithZone:(NSZone *)zone {
    return [singletonNull retain];
}
- (id)copyWithZone:(NSZone *)zone {
    return [self retain];
}
- (NSString *)description {
    return @"<null>";
}
@end
