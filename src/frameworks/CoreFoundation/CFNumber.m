/* SPDX-License-Identifier: MIT -- reuse Mine's NSNumber storage and conversions. */
#import <CoreFoundation/CoreFoundation.h>
#import <Foundation/NSNumber.h>
#import "CFPrivate.h"
#include <math.h>
#include <string.h>
#define CREATE(T,Name) do { T v;memcpy(&v,value,sizeof(v));return (CFNumberRef)[[NSNumber alloc] initWith##Name:v]; } while(0)
// Shared small signed integers match CFNumber's documented implementation
// reuse. The table owns one permanent reference; every Create adds its own.
static CFNumberRef cachedInteger(CFNumberType type,const void *value) {
    int64_t number;
#define READ(T) do { T v;memcpy(&v,value,sizeof(v));number=v; } while(0)
    switch(type) {
    case kCFNumberSInt8Type:case kCFNumberCharType:READ(int8_t);break;
    case kCFNumberSInt16Type:case kCFNumberShortType:READ(int16_t);break;
    case kCFNumberSInt32Type:case kCFNumberIntType:READ(int32_t);break;
    case kCFNumberSInt64Type:case kCFNumberLongLongType:READ(int64_t);break;
    case kCFNumberLongType:case kCFNumberCFIndexType:case kCFNumberNSIntegerType:READ(long);break;
    default:return NULL;
    }
#undef READ
    if(number < -1 || number > 12)return NULL;
    static NSNumber *values[14];
    @synchronized(NSNumber.class) {
        NSUInteger slot=(NSUInteger)(number+1);
        if(!values[slot])values[slot]=[[NSNumber alloc] initWithInt:(int)number];
        return (CFNumberRef)[values[slot] retain];
    }
}
CFNumberRef CFNumberCreate(CFAllocatorRef allocator,CFNumberType type,const void *value) {
    if(!mineCFSystemAllocator(allocator) || !value)return NULL;
    CFNumberRef cached=cachedInteger(type,value);if(cached)return cached;
    switch(type) {
    case kCFNumberSInt8Type:case kCFNumberCharType:CREATE(int8_t,Char);
    case kCFNumberSInt16Type:case kCFNumberShortType:CREATE(int16_t,Short);
    case kCFNumberSInt32Type:case kCFNumberIntType:CREATE(int32_t,Int);
    case kCFNumberSInt64Type:case kCFNumberLongLongType:CREATE(int64_t,LongLong);
    case kCFNumberLongType:case kCFNumberCFIndexType:case kCFNumberNSIntegerType:CREATE(long,Long);
    case kCFNumberFloat32Type:case kCFNumberFloatType:CREATE(float,Float);
    case kCFNumberFloat64Type:case kCFNumberDoubleType:case kCFNumberCGFloatType:CREATE(double,Double);
    default:return NULL;
    }
}
#undef CREATE
#define CONVERT(T,Name,getter) do { T v=n.getter;memcpy(value,&v,sizeof(v));@autoreleasepool { return [n isEqualToNumber:[NSNumber numberWith##Name:v]]; } } while(0)
Boolean CFNumberGetValue(CFNumberRef number,CFNumberType type,void *value) {
    if(!number || !value)return 0;
    NSNumber *n=(NSNumber *)number;
    switch(type) {
    case kCFNumberSInt8Type:case kCFNumberCharType:CONVERT(int8_t,Char,charValue);
    case kCFNumberSInt16Type:case kCFNumberShortType:CONVERT(int16_t,Short,shortValue);
    case kCFNumberSInt32Type:case kCFNumberIntType:CONVERT(int32_t,Int,intValue);
    case kCFNumberSInt64Type:case kCFNumberLongLongType:CONVERT(int64_t,LongLong,longLongValue);
    case kCFNumberLongType:case kCFNumberCFIndexType:case kCFNumberNSIntegerType:CONVERT(long,Long,longValue);
    case kCFNumberFloat32Type:case kCFNumberFloatType:CONVERT(float,Float,floatValue);
    case kCFNumberFloat64Type:case kCFNumberDoubleType:case kCFNumberCGFloatType:CONVERT(double,Double,doubleValue);
    default:return 0;
    }
}
#undef CONVERT
Boolean CFNumberIsFloatType(CFNumberRef number) {
    if(!number)return 0;
    const char *type=[(NSNumber *)number objCType];
    return type&&(*type=='f'||*type=='d'||*type=='D');
}

CFNumberType CFNumberGetType(CFNumberRef number) {
    if (![(id)number isKindOfClass:NSNumber.class]) return 0;
    const char *t = [(NSNumber *)number objCType];
    switch (t ? *t : 0) {
    case 'c': case 'C': case 'B': return kCFNumberSInt8Type;
    case 's': case 'S': return kCFNumberSInt16Type;
    case 'i': case 'I': return kCFNumberSInt32Type;
    case 'l': case 'L': return sizeof(long)==4 ? kCFNumberSInt32Type : kCFNumberSInt64Type;
    case 'q': case 'Q': return kCFNumberSInt64Type;
    case 'f': return kCFNumberFloat32Type;
    case 'd': return kCFNumberFloat64Type;
    default: return 0;
    }
}

CFIndex CFNumberGetByteSize(CFNumberRef number) {
    switch (CFNumberGetType(number)) {
    case kCFNumberSInt8Type: return 1;
    case kCFNumberSInt16Type: return 2;
    case kCFNumberSInt32Type: case kCFNumberFloat32Type: return 4;
    case kCFNumberSInt64Type: case kCFNumberFloat64Type: return 8;
    default: return 0;
    }
}

CFComparisonResult CFNumberCompare(CFNumberRef left, CFNumberRef right, void *context) {
    (void)context;
    NSNumber *a = (NSNumber *)left, *b = (NSNumber *)right;
    NSComparisonResult order = [a compare:b];
    if (order != NSOrderedSame) return order;
    double first = a.doubleValue, second = b.doubleValue;
    if (first == 0 && second == 0 && !!signbit(first) != !!signbit(second))
        return signbit(first) ? kCFCompareLessThan : kCFCompareGreaterThan;
    return kCFCompareEqualTo;
}
