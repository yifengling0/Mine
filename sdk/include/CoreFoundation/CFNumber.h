/* SPDX-License-Identifier: MIT */
#pragma once
#include <CoreFoundation/CFBase.h>
typedef const struct __CFNumber *CFNumberRef;
typedef CFIndex CFNumberType;
enum { kCFNumberSInt8Type=1,kCFNumberSInt16Type=2,kCFNumberSInt32Type=3,
 kCFNumberSInt64Type=4,kCFNumberFloat32Type=5,kCFNumberFloat64Type=6,
 kCFNumberCharType=7,kCFNumberShortType=8,kCFNumberIntType=9,kCFNumberLongType=10,
 kCFNumberLongLongType=11,kCFNumberFloatType=12,kCFNumberDoubleType=13,
 kCFNumberCFIndexType=14,kCFNumberNSIntegerType=15,kCFNumberCGFloatType=16 };
#ifdef __cplusplus
extern "C" {
#endif
CFTypeID CFNumberGetTypeID(void);
CFNumberRef CFNumberCreate(CFAllocatorRef,CFNumberType,const void *);
Boolean CFNumberGetValue(CFNumberRef,CFNumberType,void *);
CFNumberType CFNumberGetType(CFNumberRef);
CFIndex CFNumberGetByteSize(CFNumberRef);
Boolean CFNumberIsFloatType(CFNumberRef);
CFComparisonResult CFNumberCompare(CFNumberRef, CFNumberRef, void *);
#ifdef __cplusplus
}
#endif
