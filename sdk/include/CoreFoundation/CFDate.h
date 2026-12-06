/* SPDX-License-Identifier: MIT -- independently declared public epoch value. */
#pragma once
#include <CoreFoundation/CFBase.h>
typedef CFTimeInterval CFAbsoluteTime;
typedef const struct __CFDate *CFDateRef;
typedef const struct __CFTimeZone *CFTimeZoneRef;
typedef struct { SInt32 years, months, days, hours, minutes; double seconds; } CFGregorianUnits;
enum {
    kCFGregorianUnitsYears=1, kCFGregorianUnitsMonths=2, kCFGregorianUnitsDays=4,
    kCFGregorianUnitsHours=8, kCFGregorianUnitsMinutes=16, kCFGregorianUnitsSeconds=32,
    kCFGregorianAllUnits=0x00ffffff
};
#ifdef __cplusplus
extern "C" {
#endif
extern const CFTimeInterval kCFAbsoluteTimeIntervalSince1970;
CFTypeID CFDateGetTypeID(void);
CFAbsoluteTime CFAbsoluteTimeGetCurrent(void);
CFDateRef CFDateCreate(CFAllocatorRef allocator,CFAbsoluteTime at);
CFAbsoluteTime CFDateGetAbsoluteTime(CFDateRef date);
CFTimeInterval CFDateGetTimeIntervalSinceDate(CFDateRef date, CFDateRef earlier);
CFTimeInterval CFTimeZoneGetSecondsFromGMT(CFTimeZoneRef, CFAbsoluteTime);
CFGregorianUnits CFAbsoluteTimeGetDifferenceAsGregorianUnits(CFAbsoluteTime,CFAbsoluteTime,CFTimeZoneRef,CFOptionFlags);
#ifdef __cplusplus
}
#endif
