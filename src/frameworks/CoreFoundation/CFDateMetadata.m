/* SPDX-License-Identifier: MIT -- own ObjC/CoreFoundation adapters on Mine Foundation/ICU. */
#import <CoreFoundation/CoreFoundation.h>
#import "CFPrivate.h"
#import <Foundation/Foundation.h>
#import <objc/runtime.h>
#include <math.h>
#include <stdarg.h>
#include <string.h>
#include <unicode/ucal.h>
#include <unicode/uloc.h>
CFStringRef const kCFDateFormatterAMSymbol=(CFStringRef)@"kCFDateFormatterAMSymbolKey";
CFStringRef const kCFDateFormatterPMSymbol=(CFStringRef)@"kCFDateFormatterPMSymbolKey";
CFStringRef const kCFDateFormatterMonthSymbols=(CFStringRef)@"kCFDateFormatterMonthSymbolsKey";
CFStringRef const kCFDateFormatterShortMonthSymbols=(CFStringRef)@"kCFDateFormatterShortMonthSymbolsKey";
CFStringRef const kCFDateFormatterVeryShortMonthSymbols=(CFStringRef)@"kCFDateFormatterVeryShortMonthSymbolsKey";
CFStringRef const kCFDateFormatterStandaloneMonthSymbols=(CFStringRef)@"kCFDateFormatterStandaloneMonthSymbolsKey";
CFStringRef const kCFDateFormatterShortStandaloneMonthSymbols=(CFStringRef)@"kCFDateFormatterShortStandaloneMonthSymbolsKey";
CFStringRef const kCFDateFormatterVeryShortStandaloneMonthSymbols=(CFStringRef)@"kCFDateFormatterVeryShortStandaloneMonthSymbolsKey";
CFStringRef const kCFDateFormatterWeekdaySymbols=(CFStringRef)@"kCFDateFormatterWeekdaySymbolsKey";
CFStringRef const kCFDateFormatterShortWeekdaySymbols=(CFStringRef)@"kCFDateFormatterShortWeekdaySymbolsKey";
CFStringRef const kCFDateFormatterVeryShortWeekdaySymbols=(CFStringRef)@"kCFDateFormatterVeryShortWeekdaySymbolsKey";
CFStringRef const kCFDateFormatterStandaloneWeekdaySymbols=(CFStringRef)@"kCFDateFormatterStandaloneWeekdaySymbolsKey";
CFStringRef const kCFDateFormatterShortStandaloneWeekdaySymbols=(CFStringRef)@"kCFDateFormatterShortStandaloneWeekdaySymbolsKey";
CFStringRef const kCFDateFormatterVeryShortStandaloneWeekdaySymbols=(CFStringRef)@"kCFDateFormatterVeryShortStandaloneWeekdaySymbolsKey";
CFStringRef const kCFDateFormatterTimeZone=(CFStringRef)@"kCFDateFormatterTimeZoneKey";
CFStringRef const kCFDateFormatterIsLenient=(CFStringRef)@"kCFDateFormatterIsLenientKey";
CFStringRef const kCFLocaleIdentifier=(CFStringRef)@"kCFLocaleIdentifierKey";
CFStringRef const kCFLocaleLanguageCode=(CFStringRef)@"kCFLocaleLanguageCodeKey";
CFStringRef const kCFLocaleCountryCode=(CFStringRef)@"kCFLocaleCountryCodeKey";
CFStringRef const kCFLocaleScriptCode=(CFStringRef)@"kCFLocaleScriptCodeKey";
CFStringRef const kCFLocaleVariantCode=(CFStringRef)@"kCFLocaleVariantCodeKey";
CFStringRef const kCFGregorianCalendar=(CFStringRef)@"gregorian";
CFStringRef const kCFCalendarIdentifierGregorian=kCFGregorianCalendar;
CFStringRef const kCFLocaleCalendarIdentifier=(CFStringRef)@"calendar";
CFStringRef const kCFLocaleCalendar=(CFStringRef)@"kCFLocaleCalendarKey";
CFStringRef const kCFLocaleCollationIdentifier=(CFStringRef)@"collation";
CFStringRef const kCFLocaleCollatorIdentifier=(CFStringRef)@"kCFLocaleCollatorIdentifierKey";
CFStringRef const kCFLocaleExemplarCharacterSet=(CFStringRef)@"kCFLocaleExemplarCharacterSetKey";
CFStringRef const kCFLocaleUsesMetricSystem=(CFStringRef)@"kCFLocaleUsesMetricSystemKey";
CFStringRef const kCFLocaleCurrencyCode=(CFStringRef)@"currency";
CFStringRef const kCFLocaleCurrencySymbol=(CFStringRef)@"kCFLocaleCurrencySymbolKey";
CFStringRef const kCFLocaleDecimalSeparator=(CFStringRef)@"kCFLocaleDecimalSeparatorKey";
CFStringRef const kCFLocaleGroupingSeparator=(CFStringRef)@"kCFLocaleGroupingSeparatorKey";
CFStringRef const kCFLocaleMeasurementSystem=(CFStringRef)@"kCFLocaleMeasurementSystemKey";
CFStringRef const kCFLocaleQuotationBeginDelimiterKey=(CFStringRef)@"kCFLocaleQuotationBeginDelimiterKey";
CFStringRef const kCFLocaleQuotationEndDelimiterKey=(CFStringRef)@"kCFLocaleQuotationEndDelimiterKey";
CFStringRef const kCFLocaleAlternateQuotationBeginDelimiterKey=(CFStringRef)@"kCFLocaleAlternateQuotationBeginDelimiterKey";
CFStringRef const kCFLocaleAlternateQuotationEndDelimiterKey=(CFStringRef)@"kCFLocaleAlternateQuotationEndDelimiterKey";

@interface MineCFDateFormatter : NSDateFormatter { NSString *_cfFormatCache; }
- (NSString *)mineBorrowedFormat;
- (void)mineInvalidateFormat;
@end
@implementation MineCFDateFormatter
- (NSString *)mineBorrowedFormat {
    if(!_cfFormatCache)_cfFormatCache=[[self dateFormat] copy];
    return _cfFormatCache;
}
- (void)mineInvalidateFormat { [_cfFormatCache release];_cfFormatCache=nil; }
- (void)dealloc { [_cfFormatCache release];[super dealloc]; }
@end
CFTypeID CFDateFormatterGetTypeID(void) { return (CFTypeID)MineCFDateFormatter.class; }
CFStringRef CFLocaleCreateCanonicalLanguageIdentifierFromString(CFAllocatorRef allocator,CFStringRef identifier) {
    if (!mineCFSystemAllocator(allocator) || ![(id)identifier isKindOfClass:NSString.class]) return NULL;
    NSString *canonical = [NSLocale canonicalLocaleIdentifierFromString:(NSString *)identifier];
    const char *text = canonical.UTF8String;
    if (!text || !canonical.length) return (CFStringRef)[canonical copy];
    char tag[ULOC_FULLNAME_CAPACITY];
    UErrorCode error = U_ZERO_ERROR;
    uloc_toLanguageTag(text,tag,sizeof(tag),false,&error);
    return U_SUCCESS(error) ? (CFStringRef)[[NSString alloc] initWithUTF8String:tag] : NULL;
}
CFTypeID CFDateGetTypeID(void) { return (CFTypeID)NSDate.class; }
CFTypeID CFLocaleGetTypeID(void) { return (CFTypeID)NSLocale.class; }
CFTypeID CFTimeZoneGetTypeID(void) { return (CFTypeID)NSTimeZone.class; }
CFTimeZoneRef CFTimeZoneCopyDefault(void) { return (CFTimeZoneRef)[[NSTimeZone defaultTimeZone] retain]; }
CFTimeInterval CFTimeZoneGetSecondsFromGMT(CFTimeZoneRef tz, CFAbsoluteTime at) {
    if (!tz) return 0;
    @autoreleasepool {
        return [(NSTimeZone *)tz secondsFromGMTForDate:[NSDate dateWithTimeIntervalSinceReferenceDate:at]];
    }
}
CFTypeID CFCalendarGetTypeID(void) { return (CFTypeID)NSCalendar.class; }
CFAbsoluteTime CFAbsoluteTimeGetCurrent(void) { return NSDate.timeIntervalSinceReferenceDate; }
CFDateRef CFDateCreate(CFAllocatorRef allocator,CFAbsoluteTime at) {
    return !mineCFSystemAllocator(allocator) || !isfinite(at) ? NULL : (CFDateRef)[[NSDate alloc] initWithTimeIntervalSinceReferenceDate:at];
}
CFAbsoluteTime CFDateGetAbsoluteTime(CFDateRef date) { return [(NSDate *)date timeIntervalSinceReferenceDate]; }
CFTimeInterval CFDateGetTimeIntervalSinceDate(CFDateRef date,CFDateRef earlier) {
    return [(NSDate *)date timeIntervalSinceDate:(NSDate *)earlier];
}
CFGregorianUnits CFAbsoluteTimeGetDifferenceAsGregorianUnits(CFAbsoluteTime end,CFAbsoluteTime start,
                                                            CFTimeZoneRef timeZone,CFOptionFlags units) {
    CFGregorianUnits result = {0};
    if (!isfinite(end) || !isfinite(start)) return result;
    UDate target = (end+kCFAbsoluteTimeIntervalSince1970)*1000;
    UDate origin = (start+kCFAbsoluteTimeIntervalSince1970)*1000;
    if (fabs(target) > 8.64e15 || fabs(origin) > 8.64e15) return result;
    NSString *zone = timeZone ? [(NSTimeZone *)timeZone name] : @"UTC";
    if (zone.length > INT32_MAX) return result;
    NSMutableData *characters = [NSMutableData dataWithLength:zone.length*sizeof(UChar)];
    [zone getCharacters:characters.mutableBytes range:NSMakeRange(0,zone.length)];
    UErrorCode status = U_ZERO_ERROR;
    UCalendar *calendar = ucal_open(characters.bytes,(int32_t)zone.length,"en_US_POSIX",UCAL_GREGORIAN,&status);
    if (U_FAILURE(status) || !calendar) { if (calendar) ucal_close(calendar); return result; }
    ucal_setGregorianChange(calendar,-8.64e15,&status);
    ucal_setMillis(calendar,origin,&status);
    if (units & kCFGregorianUnitsYears) result.years = ucal_getFieldDifference(calendar,target,UCAL_YEAR,&status);
    if (units & kCFGregorianUnitsMonths) result.months = ucal_getFieldDifference(calendar,target,UCAL_MONTH,&status);
    if (units & kCFGregorianUnitsDays) result.days = ucal_getFieldDifference(calendar,target,UCAL_DATE,&status);
    if (units & kCFGregorianUnitsHours) result.hours = ucal_getFieldDifference(calendar,target,UCAL_HOUR_OF_DAY,&status);
    if (units & kCFGregorianUnitsMinutes) result.minutes = ucal_getFieldDifference(calendar,target,UCAL_MINUTE,&status);
    if (units & kCFGregorianUnitsSeconds) {
        double remainder = (target-ucal_getMillis(calendar,&status))/1000;
        result.seconds = remainder ? remainder : 0;
    }
    ucal_close(calendar);
    return U_SUCCESS(status) ? result : (CFGregorianUnits){0};
}
CFDateFormatterRef CFDateFormatterCreate(CFAllocatorRef allocator,CFLocaleRef locale,CFDateFormatterStyle date,CFDateFormatterStyle time) {
    if(!mineCFSystemAllocator(allocator) || date<0 || date>4 || time<0 || time>4 ||
       (locale && ![(id)locale isKindOfClass:NSLocale.class]))return NULL;
    @autoreleasepool {
        MineCFDateFormatter *f=[[MineCFDateFormatter alloc] init];
        if(locale)f.locale=(NSLocale *)locale;
        f.dateStyle=date;f.timeStyle=time;return (CFDateFormatterRef)f;
    }
}
CFLocaleRef CFDateFormatterGetLocale(CFDateFormatterRef formatter) { return (CFLocaleRef)[(NSDateFormatter *)formatter locale]; }
CFDateFormatterStyle CFDateFormatterGetDateStyle(CFDateFormatterRef formatter) { return [(NSDateFormatter *)formatter dateStyle]; }
CFDateFormatterStyle CFDateFormatterGetTimeStyle(CFDateFormatterRef formatter) { return [(NSDateFormatter *)formatter timeStyle]; }
CFStringRef CFDateFormatterGetFormat(CFDateFormatterRef formatter) { return (CFStringRef)[(MineCFDateFormatter *)formatter mineBorrowedFormat]; }
void CFDateFormatterSetFormat(CFDateFormatterRef formatter,CFStringRef format) {
    if(format && ![(id)format isKindOfClass:NSString.class])
        [[NSException exceptionWithName:NSInvalidArgumentException reason:@"Date format must be a string" userInfo:nil] raise];
    [(NSDateFormatter *)formatter setDateFormat:(id)format];[(MineCFDateFormatter *)formatter mineInvalidateFormat];
}
CFStringRef CFDateFormatterCreateStringWithDate(CFAllocatorRef allocator,CFDateFormatterRef formatter,CFDateRef date) {
    if(!mineCFSystemAllocator(allocator) || !formatter || !date)return NULL;
    @autoreleasepool {return (CFStringRef)[[(NSDateFormatter *)formatter stringFromDate:(NSDate *)date] copy];}
}
CFStringRef CFDateFormatterCreateStringWithAbsoluteTime(CFAllocatorRef allocator,CFDateFormatterRef formatter,CFAbsoluteTime at) {
    if(!isfinite(at))return NULL;
    @autoreleasepool {return CFDateFormatterCreateStringWithDate(allocator,formatter,(CFDateRef)[NSDate dateWithTimeIntervalSinceReferenceDate:at]);}
}
CFTypeRef CFDateFormatterCopyProperty(CFDateFormatterRef formatter,CFDateFormatterKey key) {
    if(!formatter || !key)return NULL;
    @autoreleasepool {
        NSDateFormatter *f=(id)formatter;
        if([(id)key isEqual:(id)kCFDateFormatterAMSymbol])return (CFTypeRef)[f.AMSymbol copy];
        if([(id)key isEqual:(id)kCFDateFormatterPMSymbol])return (CFTypeRef)[f.PMSymbol copy];
        if([(id)key isEqual:(id)kCFDateFormatterMonthSymbols])return (CFTypeRef)[f.monthSymbols copy];
        if([(id)key isEqual:(id)kCFDateFormatterShortMonthSymbols])return (CFTypeRef)[f.shortMonthSymbols copy];
        if([(id)key isEqual:(id)kCFDateFormatterVeryShortMonthSymbols])return (CFTypeRef)[f.veryShortMonthSymbols copy];
        if([(id)key isEqual:(id)kCFDateFormatterStandaloneMonthSymbols])return (CFTypeRef)[f.standaloneMonthSymbols copy];
        if([(id)key isEqual:(id)kCFDateFormatterShortStandaloneMonthSymbols])return (CFTypeRef)[f.shortStandaloneMonthSymbols copy];
        if([(id)key isEqual:(id)kCFDateFormatterVeryShortStandaloneMonthSymbols])return (CFTypeRef)[f.veryShortStandaloneMonthSymbols copy];
        if([(id)key isEqual:(id)kCFDateFormatterWeekdaySymbols])return (CFTypeRef)[f.weekdaySymbols copy];
        if([(id)key isEqual:(id)kCFDateFormatterShortWeekdaySymbols])return (CFTypeRef)[f.shortWeekdaySymbols copy];
        if([(id)key isEqual:(id)kCFDateFormatterVeryShortWeekdaySymbols])return (CFTypeRef)[f.veryShortWeekdaySymbols copy];
        if([(id)key isEqual:(id)kCFDateFormatterStandaloneWeekdaySymbols])return (CFTypeRef)[f.standaloneWeekdaySymbols copy];
        if([(id)key isEqual:(id)kCFDateFormatterShortStandaloneWeekdaySymbols])return (CFTypeRef)[f.shortStandaloneWeekdaySymbols copy];
        if([(id)key isEqual:(id)kCFDateFormatterVeryShortStandaloneWeekdaySymbols])return (CFTypeRef)[f.veryShortStandaloneWeekdaySymbols copy];
        if([(id)key isEqual:(id)kCFDateFormatterTimeZone])return (CFTypeRef)[f.timeZone copy];
        if([(id)key isEqual:(id)kCFDateFormatterIsLenient])return CFRetain(f.lenient ? kCFBooleanTrue : kCFBooleanFalse);
        // Unsupported properties have no substitute value.
        return NULL;
    }
}
void CFDateFormatterSetProperty(CFDateFormatterRef formatter,CFDateFormatterKey key,CFTypeRef value) {
    if(!formatter || !key)return;
    NSDateFormatter *f=(id)formatter;
    if([(id)key isEqual:(id)kCFDateFormatterAMSymbol]){f.AMSymbol=(id)value;[(MineCFDateFormatter *)formatter mineInvalidateFormat];return;}
    if([(id)key isEqual:(id)kCFDateFormatterPMSymbol]){f.PMSymbol=(id)value;[(MineCFDateFormatter *)formatter mineInvalidateFormat];return;}
    if([(id)key isEqual:(id)kCFDateFormatterMonthSymbols]){f.monthSymbols=(id)value;[(MineCFDateFormatter *)formatter mineInvalidateFormat];return;}
    if([(id)key isEqual:(id)kCFDateFormatterShortMonthSymbols]){f.shortMonthSymbols=(id)value;[(MineCFDateFormatter *)formatter mineInvalidateFormat];return;}
    if([(id)key isEqual:(id)kCFDateFormatterVeryShortMonthSymbols]){f.veryShortMonthSymbols=(id)value;[(MineCFDateFormatter *)formatter mineInvalidateFormat];return;}
    if([(id)key isEqual:(id)kCFDateFormatterStandaloneMonthSymbols]){f.standaloneMonthSymbols=(id)value;[(MineCFDateFormatter *)formatter mineInvalidateFormat];return;}
    if([(id)key isEqual:(id)kCFDateFormatterShortStandaloneMonthSymbols]){f.shortStandaloneMonthSymbols=(id)value;[(MineCFDateFormatter *)formatter mineInvalidateFormat];return;}
    if([(id)key isEqual:(id)kCFDateFormatterVeryShortStandaloneMonthSymbols]){f.veryShortStandaloneMonthSymbols=(id)value;[(MineCFDateFormatter *)formatter mineInvalidateFormat];return;}
    if([(id)key isEqual:(id)kCFDateFormatterWeekdaySymbols]){f.weekdaySymbols=(id)value;[(MineCFDateFormatter *)formatter mineInvalidateFormat];return;}
    if([(id)key isEqual:(id)kCFDateFormatterShortWeekdaySymbols]){f.shortWeekdaySymbols=(id)value;[(MineCFDateFormatter *)formatter mineInvalidateFormat];return;}
    if([(id)key isEqual:(id)kCFDateFormatterVeryShortWeekdaySymbols]){f.veryShortWeekdaySymbols=(id)value;[(MineCFDateFormatter *)formatter mineInvalidateFormat];return;}
    if([(id)key isEqual:(id)kCFDateFormatterStandaloneWeekdaySymbols]){f.standaloneWeekdaySymbols=(id)value;[(MineCFDateFormatter *)formatter mineInvalidateFormat];return;}
    if([(id)key isEqual:(id)kCFDateFormatterShortStandaloneWeekdaySymbols]){f.shortStandaloneWeekdaySymbols=(id)value;[(MineCFDateFormatter *)formatter mineInvalidateFormat];return;}
    if([(id)key isEqual:(id)kCFDateFormatterVeryShortStandaloneWeekdaySymbols]){f.veryShortStandaloneWeekdaySymbols=(id)value;[(MineCFDateFormatter *)formatter mineInvalidateFormat];return;}
    if([(id)key isEqual:(id)kCFDateFormatterTimeZone]){if(value && ![(id)value isKindOfClass:NSTimeZone.class])goto invalid;f.timeZone=(id)value;[(MineCFDateFormatter *)formatter mineInvalidateFormat];return;}
    if([(id)key isEqual:(id)kCFDateFormatterIsLenient]){if(![(id)value isKindOfClass:NSNumber.class])goto invalid;f.lenient=[(NSNumber *)value boolValue];[(MineCFDateFormatter *)formatter mineInvalidateFormat];return;}
invalid:
    [[NSException exceptionWithName:NSInvalidArgumentException reason:@"Unsupported or invalid date formatter property" userInfo:nil] raise];
}
CFLocaleRef CFLocaleCreate(CFAllocatorRef allocator,CFStringRef identifier) {
    if(!mineCFSystemAllocator(allocator) || !identifier || ![(id)identifier isKindOfClass:NSString.class])return NULL;
    return (CFLocaleRef)[[NSLocale alloc] initWithLocaleIdentifier:(id)identifier];
}
CFLocaleRef CFLocaleCopyCurrent(void) { @autoreleasepool {return (CFLocaleRef)[NSLocale.currentLocale copy];} }
CFStringRef CFLocaleGetIdentifier(CFLocaleRef locale) { return (CFStringRef)[(NSLocale *)locale localeIdentifier]; }
CFArrayRef CFLocaleCopyAvailableLocaleIdentifiers(void) {
    return (CFArrayRef)[NSLocale.availableLocaleIdentifiers copy];
}
CFTypeRef CFLocaleGetValue(CFLocaleRef locale, CFStringRef key) {
    id value = [(NSLocale *)locale objectForKey:(id)key];
    if (value && [(id)key isEqual:NSLocaleUsesMetricSystem])
        return [(NSNumber *)value boolValue] ? kCFBooleanTrue : kCFBooleanFalse;
    return (CFTypeRef)value;
}
CFArrayRef CFLocaleCopyPreferredLanguages(void) { @autoreleasepool {return (CFArrayRef)[NSLocale.preferredLanguages copy];} }
CFStringRef CFLocaleCopyDisplayNameForPropertyValue(CFLocaleRef locale,CFStringRef key,CFStringRef value) {
    @autoreleasepool {return (CFStringRef)[[(NSLocale *)locale displayNameForKey:(id)key value:(id)value] copy];}
}
CFTimeZoneRef CFTimeZoneCopySystem(void) { @autoreleasepool {return (CFTimeZoneRef)[NSTimeZone.systemTimeZone copy];} }
void CFTimeZoneResetSystem(void) { [NSTimeZone resetSystemTimeZone]; }
CFStringRef CFTimeZoneGetName(CFTimeZoneRef zone) { return (CFStringRef)[(NSTimeZone *)zone name]; }
CFTimeZoneRef CFTimeZoneCreateWithName(CFAllocatorRef allocator, CFStringRef name, Boolean tryAbbrev) {
    if (!mineCFSystemAllocator(allocator) || ![(id)name isKindOfClass:NSString.class]) return NULL;
    @autoreleasepool {
        NSString *identifier = (id)name;
        NSTimeZone *zone = tryAbbrev ? [NSTimeZone timeZoneWithAbbreviation:identifier] : [NSTimeZone timeZoneWithName:identifier];
        return (CFTimeZoneRef)[zone retain];
    }
}
CFCalendarRef CFCalendarCopyCurrent(void) {
    @autoreleasepool {
        NSLocale *locale=NSLocale.currentLocale;
        NSString *identifier=[locale objectForKey:NSLocaleCalendarIdentifier];
        NSCalendar *calendar=[[NSCalendar alloc] initWithCalendarIdentifier:identifier];
        calendar.locale=locale;return (CFCalendarRef)calendar;
    }
}
CFIndex CFCalendarGetFirstWeekday(CFCalendarRef calendar) { return [(NSCalendar *)calendar firstWeekday]; }

CFCalendarRef CFCalendarCreateWithIdentifier(CFAllocatorRef allocator, CFStringRef identifier) {
    if (!mineCFSystemAllocator(allocator) || ![(id)identifier isKindOfClass:NSString.class]) return NULL;
    return (CFCalendarRef)[[NSCalendar alloc] initWithCalendarIdentifier:(id)identifier];
}

void CFCalendarSetTimeZone(CFCalendarRef calendar, CFTimeZoneRef timeZone) {
    if ([(id)calendar isKindOfClass:NSCalendar.class] && (!timeZone || [(id)timeZone isKindOfClass:NSTimeZone.class]))
        [(NSCalendar *)calendar setTimeZone:(id)timeZone];
}

static UCalendar *componentCalendar(NSCalendar *source, UErrorCode *status) {
    if (![source isKindOfClass:NSCalendar.class]) return NULL;
    NSString *zone = source.timeZone.name;
    if (!zone.length || zone.length > INT32_MAX) return NULL;
    NSMutableData *characters = [NSMutableData dataWithLength:zone.length * sizeof(UChar)];
    [zone getCharacters:characters.mutableBytes range:NSMakeRange(0, zone.length)];
    const char *identifier = source.calendarIdentifier.UTF8String;
    char locale[ULOC_FULLNAME_CAPACITY];
    const char *base = source.locale.localeIdentifier.UTF8String;
    if (!base || !identifier || strlen(base) >= sizeof(locale)) return NULL;
    strcpy(locale, base);
    uloc_setKeywordValue("calendar", identifier, locale, sizeof(locale), status);
    UCalendar *calendar = ucal_open(characters.bytes, (int32_t)zone.length, locale, UCAL_DEFAULT, status);
    if (U_FAILURE(*status) || !calendar) {
        if (calendar) ucal_close(calendar);
        return NULL;
    }
    ucal_setAttribute(calendar, UCAL_FIRST_DAY_OF_WEEK, (int32_t)source.firstWeekday);
    ucal_setAttribute(calendar, UCAL_MINIMAL_DAYS_IN_FIRST_WEEK, (int32_t)source.minimumDaysInFirstWeek);
    return calendar;
}

static UCalendarDateFields componentField(char symbol) {
    switch (symbol) {
        case 'G': return UCAL_ERA;
        case 'y': return UCAL_YEAR;
        case 'M': return UCAL_MONTH;
        case 'd': return UCAL_DATE;
        case 'h': return UCAL_HOUR;
        case 'H': return UCAL_HOUR_OF_DAY;
        case 'm': return UCAL_MINUTE;
        case 's': return UCAL_SECOND;
        case 'S': return UCAL_MILLISECOND;
        case 'w': return UCAL_WEEK_OF_YEAR;
        case 'W': return UCAL_WEEK_OF_MONTH;
        case 'Y': return UCAL_YEAR_WOY;
        case 'E': return UCAL_DAY_OF_WEEK;
        case 'D': return UCAL_DAY_OF_YEAR;
        case 'F': return UCAL_DAY_OF_WEEK_IN_MONTH;
        case 'a': return UCAL_AM_PM;
        case 'g': return UCAL_JULIAN_DAY;
        default: return UCAL_FIELD_COUNT;
    }
}

Boolean CFCalendarComposeAbsoluteTime(CFCalendarRef reference, CFAbsoluteTime *result, const char *components, ...) {
    if (!components) return false;
    @autoreleasepool {
        UErrorCode status = U_ZERO_ERROR;
        UCalendar *calendar = componentCalendar((NSCalendar *)reference, &status);
        if (!calendar) return false;
        ucal_clear(calendar);
        ucal_setDateTime(calendar, 1, 0, 1, 0, 0, 0, &status);
        BOOL weekYear = strchr(components, 'w') != NULL;
        va_list values;
        va_start(values, components);
        for (const char *c = components; *c && U_SUCCESS(status); ++c) {
            UCalendarDateFields field = componentField(*c);
            int value = va_arg(values, int);
            if (field == UCAL_FIELD_COUNT || (field == UCAL_MONTH && value == INT32_MIN)) {
                status = U_ILLEGAL_ARGUMENT_ERROR;
                break;
            }
            if (weekYear && field == UCAL_YEAR) field = UCAL_YEAR_WOY;
            ucal_set(calendar, field, value - (field == UCAL_MONTH));
        }
        va_end(values);
        UDate time = ucal_getMillis(calendar, &status);
        ucal_close(calendar);
        if (U_FAILURE(status)) return false;
        if (result) *result = time / 1000 - kCFAbsoluteTimeIntervalSince1970;
        return true;
    }
}

Boolean CFCalendarDecomposeAbsoluteTime(CFCalendarRef reference, CFAbsoluteTime time, const char *components, ...) {
    UDate millis = floor((time + kCFAbsoluteTimeIntervalSince1970) * 1000);
    if (!components || !isfinite(millis) || fabs(millis) > 8.64e15) return false;
    @autoreleasepool {
        UErrorCode status = U_ZERO_ERROR;
        UCalendar *calendar = componentCalendar((NSCalendar *)reference, &status);
        if (!calendar) return false;
        ucal_setMillis(calendar, millis, &status);
        va_list outputs;
        va_start(outputs, components);
        for (const char *c = components; *c && U_SUCCESS(status); ++c) {
            UCalendarDateFields field = componentField(*c);
            int *output = va_arg(outputs, int *);
            if (!output || field == UCAL_FIELD_COUNT) {
                status = U_ILLEGAL_ARGUMENT_ERROR;
                break;
            }
            int value = ucal_get(calendar, field, &status);
            if (U_SUCCESS(status)) *output = value + (field == UCAL_MONTH);
        }
        va_end(outputs);
        ucal_close(calendar);
        return U_SUCCESS(status);
    }
}
