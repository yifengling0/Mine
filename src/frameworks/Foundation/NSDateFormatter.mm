/* SPDX-License-Identifier: MIT */
#import "MineICU.hpp"
#import <Foundation/NSDateFormatter.h>
#import <Foundation/NSArray.h>
#import <Foundation/NSCalendar.h>
#import <Foundation/NSDateIntervalFormatter.h>
#import <Foundation/NSISO8601DateFormatter.h>
#import <Foundation/NSByteCountFormatter.h>
#import <Foundation/NSNumberFormatter.h>
#import <Foundation/MineValueShims.h>
#include <algorithm>
#include <cmath>
#include <cstring>
#include <iterator>
#include <memory>
#include <unicode/listformatter.h>
#include <unicode/plurrule.h>
#include <unicode/udat.h>
#include <unicode/udatpg.h>
#include <unicode/udateintervalformat.h>
#include <unicode/uloc.h>
#include "plurrule_impl.h"
using namespace mine::intl;

@interface NSDateFormatter (MineFormattingContext)
- (NSString *)mineStringFromDate:(NSDate *)date capitalization:(UDisplayContext)capitalization;
@end

@interface NSByteCountFormatter (MineFormattingParts)
- (NSString *)mineStringFromByteCount:(long long)bytes locale:(NSLocale *)locale parts:(MineByteCountParts *)parts;
@end

namespace {
#include "MineCLDRListPatterns.inc"

const ListLocale *findListLocale(const char *locale) {
    auto entry = std::lower_bound(std::begin(listLocales), std::end(listLocales), locale,
        [](const ListLocale &candidate, const char *name) { return std::strcmp(candidate.name, name) < 0; });
    return entry != std::end(listLocales) && std::strcmp(entry->name, locale) == 0 ? entry : nullptr;
}

const ListLocale *listLocaleForIdentifier(const char *identifier) {
    char locale[ULOC_FULLNAME_CAPACITY];
    UErrorCode status = U_ZERO_ERROR;
    uloc_getBaseName(identifier, locale, sizeof(locale), &status);
    if (U_FAILURE(status) || status == U_STRING_NOT_TERMINATED_WARNING) return findListLocale("und");
    if (const auto *entry = findListLocale(locale)) return entry;

    // Prefer the inferred script before falling back to the bare language.
    // For example zh-TW selects zh-Hant, and sr-ME selects sr-Latn.
    char expanded[ULOC_FULLNAME_CAPACITY];
    status = U_ZERO_ERROR;
    uloc_addLikelySubtags(locale, expanded, sizeof(expanded), &status);
    if (U_SUCCESS(status) && status != U_STRING_NOT_TERMINATED_WARNING) {
        for (char *end = std::strrchr(expanded, '_'); end; end = std::strrchr(expanded, '_')) {
            if (const auto *entry = findListLocale(expanded)) return entry;
            *end = '\0';
        }
        if (const auto *entry = findListLocale(expanded)) return entry;
    }
    for (char *end = std::strrchr(locale, '_'); end; end = std::strrchr(locale, '_')) {
        *end = '\0';
        if (const auto *entry = findListLocale(locale)) return entry;
    }
    return findListLocale("und");
}
}

NSString *MineFormatList(NSArray<NSString *> *members, NSString *locale, NSString *style) {
    if (members.count == 0) return @"";
    if (members.count == 1) return members.firstObject;
    if (members.count > INT32_MAX) return nil;
    const auto *localeEntry = listLocaleForIdentifier(locale.UTF8String);
    const char *styleName = style.UTF8String;
    const auto position = std::find_if(std::begin(listStyles), std::end(listStyles),
        [styleName](const char *candidate) { return std::strcmp(candidate, styleName) == 0; });
    if (position == std::end(listStyles)) return nil;
    const auto &pattern = listPatterns[localeEntry->patterns[position - std::begin(listStyles)]];
    icu::ListFormatData data(icu::UnicodeString::fromUTF8(pattern.two),
        icu::UnicodeString::fromUTF8(pattern.start), icu::UnicodeString::fromUTF8(pattern.middle),
        icu::UnicodeString::fromUTF8(pattern.end));
    icu::ListFormatter formatter(data);
    std::vector<icu::UnicodeString> strings;
    strings.reserve(members.count);
    for (NSString *member in members) {
        auto text = units(member);
        strings.emplace_back(text.data(), (int32_t)text.size());
    }
    icu::UnicodeString result;
    UErrorCode status = U_ZERO_ERROR;
    formatter.format(strings.data(), (int32_t)strings.size(), result, status);
    return U_SUCCESS(status) ? string(result.getBuffer(), result.length()) : nil;
}

NSString *MineDurationTimePattern(NSString *locale, NSUInteger pattern) {
    if (pattern >= std::size(durationTimePatterns[0])) return nil;
    const auto *entry = listLocaleForIdentifier(locale.UTF8String);
    return [NSString stringWithUTF8String:durationTimePatterns[entry->time][pattern]];
}

NSString *MineDurationUnitPattern(NSString *locale, NSUInteger unit, NSUInteger width, double value,
                                 NSUInteger fractionDigits) {
    constexpr NSUInteger unitCount = 8;
    constexpr NSUInteger widthCount = 3;
    if (unit >= unitCount || width >= widthCount) return nil;
    const auto *entry = listLocaleForIdentifier(locale.UTF8String);
    const auto &patterns = durationUnitPatterns[durationUnitProfiles[entry->units][width * unitCount + unit]];

    // CLDR plural selection includes the visible trailing fractional zeroes.
    const double magnitude = std::fabs(value);
    const double operand = magnitude < 0x1p63 ? magnitude : 100.0 + std::fmod(magnitude, 100.0);
    icu::FixedDecimal decimal(operand);
    decimal.adjustForMinFractionDigits(static_cast<int32_t>(std::min<NSUInteger>(fractionDigits, 18)));
    UErrorCode status = U_ZERO_ERROR;
    std::unique_ptr<icu::PluralRules> rules(icu::PluralRules::forLocale(icu::Locale(locale.UTF8String), status));
    icu::UnicodeString category = U_SUCCESS(status) && rules ? rules->select(decimal) : icu::UnicodeString();
    constexpr const char *categories[] = {"zero", "one", "two", "few", "many", "other"};
    for (NSUInteger i = 0; i < std::size(categories); ++i) {
        if (patterns[i] && category == icu::UnicodeString::fromUTF8(categories[i]))
            return [NSString stringWithUTF8String:patterns[i]];
    }
    return [NSString stringWithUTF8String:patterns[std::size(categories) - 1]];
}

@implementation NSFormatter
// NSFormatter has no archived fields. Subclasses encode their own state.
- (instancetype)initWithCoder:(NSCoder *)coder { return [super init]; }
- (void)encodeWithCoder:(NSCoder *)coder { }
- (NSString *)stringForObjectValue:(id)o {
    [self doesNotRecognizeSelector:_cmd];
    return nil;
}
- (NSString *)editingStringForObjectValue:(id)o {
    return [self stringForObjectValue:o];
}
- (BOOL)getObjectValue:(id *)o forString:(NSString *)s errorDescription:(NSString **)e {
    [self doesNotRecognizeSelector:_cmd];
    return NO;
}
- (id)copyWithZone:(NSZone *)z {
    return [[[self class] alloc] init];
}
@end

@implementation NSByteCountFormatter
- (instancetype)init {
    if ((self = [super init])) _includesUnit = _includesCount = _adaptive = _allowsNonnumericFormatting = YES;
    return self;
}
+ (NSString *)stringFromByteCount:(long long)byteCount countStyle:(NSByteCountFormatterCountStyle)style {
    NSByteCountFormatter *formatter = [[[self alloc] init] autorelease];
    formatter.countStyle = style;
    return [formatter stringFromByteCount:byteCount];
}
- (NSString *)stringFromByteCount:(long long)byteCount {
    return [self mineStringFromByteCount:byteCount locale:NSLocale.currentLocale parts:nullptr];
}
- (NSString *)mineStringFromByteCount:(long long)byteCount locale:(NSLocale *)locale parts:(MineByteCountParts *)parts {
    if (parts) *parts = {};
    NSUInteger allowed = self.allowedUnits ?: NSByteCountFormatterUseAll;
    if (!(allowed & NSByteCountFormatterUseAll)) return @"";
    double base = (self.countStyle == NSByteCountFormatterCountStyleMemory ||
                   self.countStyle == NSByteCountFormatterCountStyleBinary) ? 1024 : 1000;
    NSUInteger first = 0, chosen = 0;
    while (!(allowed & (1UL<<first))) ++first;
    chosen = first;
    double magnitude = fabs((double)byteCount);
    for (NSUInteger unit = first+1; unit < 16; ++unit)
        if ((allowed & (1UL<<unit)) && magnitude >= pow(base,unit)) chosen = unit;
    NSNumberFormatter *numbers = [[[NSNumberFormatter alloc] init] autorelease];
    numbers.locale = locale;
    numbers.numberStyle = NSNumberFormatterDecimalStyle;
    numbers.usesGroupingSeparator = YES;
    numbers.maximumFractionDigits = !chosen ? 0 : self.adaptive ? (chosen < 3 ? chosen-1 : 2) : 2;
    numbers.minimumFractionDigits = self.zeroPadsFractionDigits ? numbers.maximumFractionDigits : 0;
    double scaled = byteCount / pow(base,chosen);
    NSString *count = [numbers stringFromNumber:chosen ? @(scaled) : @(byteCount)];
    NSString *unit;
    BOOL spelled = NO;
    if (!chosen) {
        unit = magnitude == 1 ? @"byte" : @"bytes";
        if (byteCount == 0 && self.allowsNonnumericFormatting && [locale.languageCode isEqual:@"en"]) {
            count = @"Zero";
            spelled = YES;
        }
    } else {
        NSArray *names = @[@"",@"KB",@"MB",@"GB",@"TB",@"PB",@"EB",@"ZB",@"YB",@"RB",@"QB"];
        unit = chosen < names.count ? names[chosen] : [NSString stringWithFormat:@"10^%lu bytes",(unsigned long)(chosen*3)];
    }
    NSString *formatted = self.includesCount ? (self.includesUnit ? [NSString stringWithFormat:@"%@ %@",count,unit] : count)
                                            : (self.includesUnit ? unit : @"");
    if (parts) {
        parts->unitIndex = chosen;
        parts->countSpelledOut = spelled;
        if (self.includesCount) parts->count = NSMakeRange(0, count.length);
        if (self.includesUnit) parts->unit = NSMakeRange(self.includesCount ? count.length + 1 : 0, unit.length);
    }
    if (self.includesActualByteCount && chosen) {
        numbers.maximumFractionDigits = numbers.minimumFractionDigits = 0;
        NSString *actual = [NSString stringWithFormat:@"%@ %@",[numbers stringFromNumber:@(byteCount)],
                            magnitude == 1 ? @"byte" : @"bytes"];
        if (parts) parts->actual = NSMakeRange(formatted.length + 2, actual.length);
        formatted = [NSString stringWithFormat:@"%@ (%@)",formatted,actual];
    }
    return formatted;
}
- (NSString *)stringForObjectValue:(id)object {
    return [object isKindOfClass:NSNumber.class] ? [self stringFromByteCount:[object longLongValue]] : nil;
}
- (id)copyWithZone:(NSZone *)zone {
    NSByteCountFormatter *copy = [[[self class] allocWithZone:zone] init];
    copy.countStyle = self.countStyle;
    copy.allowedUnits = self.allowedUnits;
    copy.allowsNonnumericFormatting = self.allowsNonnumericFormatting;
    copy.includesUnit = self.includesUnit;
    copy.includesCount = self.includesCount;
    copy.includesActualByteCount = self.includesActualByteCount;
    copy.adaptive = self.adaptive;
    copy.zeroPadsFractionDigits = self.zeroPadsFractionDigits;
    return copy;
}
@end

NSString *MineFormatByteCount(long long bytes, NSInteger style, NSUInteger units, BOOL spellZero,
                              BOOL includeActual, NSLocale *locale, MineByteCountParts *parts) {
    NSByteCountFormatter *formatter = [[[NSByteCountFormatter alloc] init] autorelease];
    formatter.countStyle = style;
    formatter.allowedUnits = units;
    formatter.allowsNonnumericFormatting = spellZero;
    formatter.includesActualByteCount = includeActual;
    return [formatter mineStringFromByteCount:bytes locale:locale parts:parts];
}

@implementation NSDateInterval
+ (BOOL)supportsSecureCoding { return YES; }
- (instancetype)init {
    return [self initWithStartDate:[NSDate date] duration:0];
}
- (instancetype)initWithStartDate:(NSDate *)start endDate:(NSDate *)end {
    if (![start isKindOfClass:NSDate.class] || ![end isKindOfClass:NSDate.class] ||
        [start compare:end] == NSOrderedDescending) {
        [self release];
        return nil;
    }
    if ((self = [super init])) {
        _startDate = [start copy];
        _endDate = [end copy];
    }
    return self;
}
- (instancetype)initWithStartDate:(NSDate *)start duration:(NSTimeInterval)duration {
    if (!std::isfinite(duration) || duration < 0) { [self release]; return nil; }
    return [self initWithStartDate:start endDate:[start dateByAddingTimeInterval:duration]];
}
- (NSTimeInterval)duration { return [_endDate timeIntervalSinceDate:_startDate]; }
- (BOOL)containsDate:(NSDate *)date {
    return date && [date compare:_startDate] != NSOrderedAscending && [date compare:_endDate] != NSOrderedDescending;
}
- (BOOL)intersectsDateInterval:(NSDateInterval *)interval {
    return interval && [_startDate compare:interval.endDate] != NSOrderedDescending &&
           [_endDate compare:interval.startDate] != NSOrderedAscending;
}
- (NSDateInterval *)intersectionWithDateInterval:(NSDateInterval *)interval {
    if (![self intersectsDateInterval:interval]) return nil;
    return [[[NSDateInterval alloc] initWithStartDate:[_startDate laterDate:interval.startDate]
                                            endDate:[_endDate earlierDate:interval.endDate]] autorelease];
}
- (id)copyWithZone:(NSZone *)zone { return [self retain]; }
- (void)encodeWithCoder:(NSCoder *)coder {
    [coder encodeObject:_startDate forKey:@"startDate"];
    [coder encodeObject:_endDate forKey:@"endDate"];
}
- (instancetype)initWithCoder:(NSCoder *)coder {
    return [self initWithStartDate:[coder decodeObjectOfClass:NSDate.class forKey:@"startDate"]
                           endDate:[coder decodeObjectOfClass:NSDate.class forKey:@"endDate"]];
}
- (void)dealloc {
    [_startDate release];
    [_endDate release];
    [super dealloc];
}
@end
@interface NSDateFormatter (MineICUSymbols)
- (BOOL)mineApplySymbols:(UDateFormat *)format;
@end
namespace {
struct SymbolField { NSString *name; UDateFormatSymbolType type; int skip; int single; };
const SymbolField symbols[] = {
    {@"AMSymbol",UDAT_AM_PMS,0,0}, {@"PMSymbol",UDAT_AM_PMS,0,1},
    {@"monthSymbols",UDAT_MONTHS,0,-1}, {@"shortMonthSymbols",UDAT_SHORT_MONTHS,0,-1},
    {@"veryShortMonthSymbols",UDAT_NARROW_MONTHS,0,-1},
    {@"standaloneMonthSymbols",UDAT_STANDALONE_MONTHS,0,-1},
    {@"shortStandaloneMonthSymbols",UDAT_STANDALONE_SHORT_MONTHS,0,-1},
    {@"veryShortStandaloneMonthSymbols",UDAT_STANDALONE_NARROW_MONTHS,0,-1},
    {@"weekdaySymbols",UDAT_WEEKDAYS,1,-1}, {@"shortWeekdaySymbols",UDAT_SHORT_WEEKDAYS,1,-1},
    {@"veryShortWeekdaySymbols",UDAT_NARROW_WEEKDAYS,1,-1},
    {@"standaloneWeekdaySymbols",UDAT_STANDALONE_WEEKDAYS,1,-1},
    {@"shortStandaloneWeekdaySymbols",UDAT_STANDALONE_SHORT_WEEKDAYS,1,-1},
    {@"veryShortStandaloneWeekdaySymbols",UDAT_STANDALONE_NARROW_WEEKDAYS,1,-1},
    {@"eraSymbols",UDAT_ERAS,0,-1},
    {@"longEraSymbols",UDAT_ERA_NAMES,0,-1},
    {@"quarterSymbols",UDAT_QUARTERS,0,-1},
    {@"shortQuarterSymbols",UDAT_SHORT_QUARTERS,0,-1},
    {@"standaloneQuarterSymbols",UDAT_STANDALONE_QUARTERS,0,-1},
    {@"shortStandaloneQuarterSymbols",UDAT_STANDALONE_SHORT_QUARTERS,0,-1}
};
using DateFormat = std::unique_ptr<UDateFormat, decltype(&udat_close)>;
UDateFormatStyle style(NSUInteger s) {
    switch (s) {
    case NSDateFormatterShortStyle:
        return UDAT_SHORT;
    case NSDateFormatterMediumStyle:
        return UDAT_MEDIUM;
    case NSDateFormatterLongStyle:
        return UDAT_LONG;
    case NSDateFormatterFullStyle:
        return UDAT_FULL;
    default:
        return UDAT_NONE;
    }
}
DateFormat dateFormat(NSDateFormatter *formatter, NSString *pattern) {
    Units zone = units(formatter.timeZone.name), pat = units(pattern);
    UDateFormatStyle date = style(formatter.dateStyle), time = style(formatter.timeStyle);
    if (pattern || (date == UDAT_NONE && time == UDAT_NONE))
        date = time = UDAT_PATTERN;
    const UChar empty = 0;
    UErrorCode e = U_ZERO_ERROR;
    NSString *locale = formatter.locale.localeIdentifier;
    NSCalendar *calendar = formatter.calendar;
    char calendarLocale[ULOC_FULLNAME_CAPACITY];
    if (calendar && strlcpy(calendarLocale, locale.UTF8String ?: "", sizeof(calendarLocale)) < sizeof(calendarLocale)) {
        uloc_setKeywordValue("calendar", calendar.calendarIdentifier.UTF8String,
                             calendarLocale, sizeof(calendarLocale), &e);
        if (U_SUCCESS(e)) locale = [NSString stringWithUTF8String:calendarLocale];
        e = U_ZERO_ERROR;
    }
    DateFormat f(udat_open(time, date, locale.UTF8String, zone.data(),
                           zone.size(), pat.empty() ? &empty : pat.data(), pat.size(), &e),
                 udat_close);
    if (U_FAILURE(e))
        f.reset();
    if (f && calendar) {
        UErrorCode status = U_ZERO_ERROR;
        UCalendar *settings = ucal_clone(udat_getCalendar(f.get()), &status);
        if (settings) {
            ucal_setAttribute(settings, UCAL_FIRST_DAY_OF_WEEK, calendar.firstWeekday);
            ucal_setAttribute(settings, UCAL_MINIMAL_DAYS_IN_FIRST_WEEK, calendar.minimumDaysInFirstWeek);
            udat_setCalendar(f.get(), settings);
            ucal_close(settings);
        }
    }
    if (f)
        udat_setLenient(f.get(), formatter.lenient);
    if (f && ![formatter mineApplySymbols:f.get()])
        f.reset();
    return f;
}
} // namespace

extern "C" NSString *MineFormatDateWithContext(NSDateFormatter *formatter, NSDate *date, NSUInteger capitalization) {
    static const UDisplayContext contexts[] = {
        UDISPCTX_CAPITALIZATION_NONE, UDISPCTX_CAPITALIZATION_FOR_STANDALONE, UDISPCTX_CAPITALIZATION_FOR_UI_LIST_OR_MENU,
        UDISPCTX_CAPITALIZATION_FOR_BEGINNING_OF_SENTENCE, UDISPCTX_CAPITALIZATION_FOR_MIDDLE_OF_SENTENCE,
    };
    auto context = capitalization < sizeof(contexts) / sizeof(contexts[0])
        ? contexts[capitalization] : UDISPCTX_CAPITALIZATION_NONE;
    return [formatter mineStringFromDate:date capitalization:context];
}

namespace {
NSString *isoPattern(NSUInteger options) {
    const auto internet = NSISO8601DateFormatWithInternetDateTime;
    if ((options & internet) == internet) options &= ~NSISO8601DateFormatWithWeekOfYear;
    NSMutableArray<NSString *> *fields = [NSMutableArray array];
    bool week = options & NSISO8601DateFormatWithWeekOfYear;
    bool month = options & NSISO8601DateFormatWithMonth;
    if (options & NSISO8601DateFormatWithYear) [fields addObject:week ? @"YYYY" : @"yyyy"];
    if (month) [fields addObject:@"MM"];
    if (week) [fields addObject:@"'W'ww"];
    if (options & NSISO8601DateFormatWithDay) [fields addObject:week ? @"ee" : month ? @"dd" : @"DDD"];
    NSMutableString *pattern = [NSMutableString stringWithString:
        [fields componentsJoinedByString:options & NSISO8601DateFormatWithDashSeparatorInDate ? @"-" : @""]];
    if (options & NSISO8601DateFormatWithTime) {
        if (fields.count) [pattern appendString:options & NSISO8601DateFormatWithSpaceBetweenDateAndTime ? @" " : @"'T'"];
        [pattern appendString:options & NSISO8601DateFormatWithColonSeparatorInTime ? @"HH:mm:ss" : @"HHmmss"];
        if (options & NSISO8601DateFormatWithFractionalSeconds) [pattern appendString:@".SSS"];
    }
    if (options & NSISO8601DateFormatWithTimeZone)
        [pattern appendString:options & NSISO8601DateFormatWithColonSeparatorInTimeZone ? @"XXXXX" : @"XXXX"];
    return pattern;
}
}

@implementation NSISO8601DateFormatter {
    UDateFormat *_formatter;
    NSTimeZone *_timeZone;
    NSISO8601DateFormatOptions _formatOptions;
}
+ (BOOL)supportsSecureCoding { return YES; }
- (instancetype)init {
    if ((self = [super init])) {
        _timeZone = [[NSTimeZone timeZoneForSecondsFromGMT:0] copy];
        _formatOptions = NSISO8601DateFormatWithInternetDateTime;
    }
    return self;
}
- (instancetype)initWithCoder:(NSCoder *)coder {
    if ((self = [self init])) {
        NSString *name = [coder decodeObjectOfClass:NSString.class forKey:@"NS.timeZoneName"];
        if (name) self.timeZone = [NSTimeZone timeZoneWithName:name];
        if ([coder containsValueForKey:@"NS.formatOptions"])
            self.formatOptions = (NSISO8601DateFormatOptions)[coder decodeIntegerForKey:@"NS.formatOptions"];
    }
    return self;
}
- (void)encodeWithCoder:(NSCoder *)coder {
    @synchronized(self) {
        [coder encodeObject:_timeZone.name forKey:@"NS.timeZoneName"];
        [coder encodeInteger:(NSInteger)_formatOptions forKey:@"NS.formatOptions"];
    }
}
- (void)dealloc {
    if (_formatter) udat_close(_formatter);
    [_timeZone release];
    [super dealloc];
}
- (NSTimeZone *)timeZone {
    @synchronized(self) { return [[_timeZone retain] autorelease]; }
}
- (void)setTimeZone:(NSTimeZone *)zone {
    zone = zone ?: [NSTimeZone timeZoneForSecondsFromGMT:0];
    @synchronized(self) {
        if ([_timeZone isEqualToTimeZone:zone]) return;
        NSTimeZone *old = _timeZone;
        _timeZone = [zone copy];
        [old release];
        if (_formatter) udat_close(_formatter);
        _formatter = NULL;
    }
}
- (NSISO8601DateFormatOptions)formatOptions {
    @synchronized(self) { return _formatOptions; }
}
- (void)setFormatOptions:(NSISO8601DateFormatOptions)options {
    @synchronized(self) {
        if (_formatOptions == options) return;
        _formatOptions = options;
        if (_formatter) udat_close(_formatter);
        _formatter = NULL;
    }
}
- (UDateFormat *)mineFormatter {
    if (_formatter) return _formatter;
    auto zone = units(_timeZone.name), pattern = units(isoPattern(_formatOptions));
    UErrorCode status = U_ZERO_ERROR;
    const UChar empty = 0;
    DateFormat format(udat_open(UDAT_PATTERN, UDAT_PATTERN, "en_US_POSIX@calendar=iso8601",
        zone.data(), (int32_t)zone.size(), pattern.empty() ? &empty : pattern.data(), (int32_t)pattern.size(), &status), udat_close);
    if (U_FAILURE(status) || !format) return NULL;
    UCalendar *calendar = ucal_clone(udat_getCalendar(format.get()), &status);
    if (U_FAILURE(status) || !calendar) { if (calendar) ucal_close(calendar); return NULL; }
    ucal_setGregorianChange(calendar, -8.64e15, &status);
    ucal_setAttribute(calendar, UCAL_FIRST_DAY_OF_WEEK, UCAL_MONDAY);
    ucal_setAttribute(calendar, UCAL_MINIMAL_DAYS_IN_FIRST_WEEK, 4);
    udat_setCalendar(format.get(), calendar);
    ucal_close(calendar);
    if (U_FAILURE(status)) return NULL;
    udat_setLenient(format.get(), false);
    _formatter = format.release();
    return _formatter;
}
- (NSString *)stringFromDate:(NSDate *)date {
    if (![date isKindOfClass:NSDate.class] || !std::isfinite(date.timeIntervalSince1970)) return nil;
    @synchronized(self) {
        UDateFormat *format = [self mineFormatter];
        if (!format) return nil;
        return output([&](UChar *dest, int32_t length, UErrorCode *error) {
            return udat_format(format, date.timeIntervalSince1970 * 1000, dest, length, NULL, error);
        });
    }
}
- (NSDate *)dateFromString:(NSString *)value {
    if (![value isKindOfClass:NSString.class] || !value.length) return nil;
    @synchronized(self) {
        UDateFormat *format = [self mineFormatter];
        if (!format) return nil;
        auto text = units(value);
        UErrorCode status = U_ZERO_ERROR;
        UCalendar *calendar = ucal_clone(udat_getCalendar(format), &status);
        if (U_FAILURE(status) || !calendar) { if (calendar) ucal_close(calendar); return nil; }
        ucal_clear(calendar);
        ucal_setDateTime(calendar, 2000, UCAL_JANUARY, 1, 0, 0, 0, &status);
        int32_t end = 0;
        udat_parseCalendar(format, calendar, text.data(), (int32_t)text.size(), &end, &status);
        UDate result = ucal_getMillis(calendar, &status);
        ucal_close(calendar);
        return U_SUCCESS(status) && end && std::isfinite(result) ? [NSDate dateWithTimeIntervalSince1970:result / 1000.0] : nil;
    }
}
+ (NSString *)stringFromDate:(NSDate *)date timeZone:(NSTimeZone *)zone formatOptions:(NSISO8601DateFormatOptions)options {
    NSISO8601DateFormatter *formatter = [[[self alloc] init] autorelease];
    formatter.timeZone = zone;
    formatter.formatOptions = options;
    return [formatter stringFromDate:date];
}
- (NSString *)stringForObjectValue:(id)value { return [self stringFromDate:value]; }
- (BOOL)getObjectValue:(id *)result forString:(NSString *)value errorDescription:(NSString **)error {
    NSDate *date = [self dateFromString:value];
    if (result) *result = date;
    if (error) *error = date ? nil : @"Invalid ISO 8601 date";
    return date != nil;
}
- (id)copyWithZone:(NSZone *)zone {
    NSISO8601DateFormatter *copy = [[[self class] allocWithZone:zone] init];
    @synchronized(self) {
        copy.timeZone = _timeZone;
        copy.formatOptions = _formatOptions;
    }
    return copy;
}
@end

@implementation NSDateFormatter {
    NSString *_pattern;
    NSMutableDictionary *_symbolOverrides;
}
- (instancetype)init {
    if ((self = [super init])) {
        _locale = [[NSLocale currentLocale] copy];
        _timeZone = [[NSTimeZone defaultTimeZone] copy];
    }
    return self;
}
- (BOOL)mineApplySymbols:(UDateFormat *)format {
    for (const auto &field : symbols) {
        id value = [_symbolOverrides objectForKey:field.name];
        if (!value) continue;
        NSUInteger count = field.single >= 0 ? 1 : [value count];
        for (NSUInteger i=0; i<count; ++i) {
            NSString *s = field.single >= 0 ? value : [value objectAtIndex:i];
            auto text = units(s);
            UErrorCode error = U_ZERO_ERROR;
            udat_setSymbols(format, field.type, field.single >= 0 ? field.single : (int32_t)i+field.skip,
                            text.data(), (int32_t)text.size(), &error);
            if (U_FAILURE(error)) return NO;
        }
    }
    return YES;
}
- (id)mineSymbolAtIndex:(NSUInteger)index {
    const auto &field=symbols[index];
    id custom=[_symbolOverrides objectForKey:field.name];
    if(custom)return custom;
    auto fmt=dateFormat(self,_pattern);
    if(!fmt)return nil;
    auto read=[&](int32_t i) { return output([&](UChar *p,int32_t n,UErrorCode *e) {
        return udat_getSymbols(fmt.get(),field.type,i,p,n,e);
    }); };
    if(field.single>=0)return read(field.single);
    NSMutableArray *result=[NSMutableArray array];
    int32_t count=udat_countSymbols(fmt.get(),field.type);
    for(int32_t i=field.skip;i<count;++i) {
        NSString *value=read(i);if(!value)return nil;
        [result addObject:value];
    }
    return [[result copy] autorelease];
}
- (void)mineSetSymbol:(id)value atIndex:(NSUInteger)index {
    const auto &field=symbols[index];
    if(value) {
        if(field.single>=0) {
            if(![value isKindOfClass:NSString.class])
                mineRaise(NSInvalidArgumentException,@"Date symbol must be a string");
        } else {
            auto fmt=dateFormat(self,_pattern);
            if(![value isKindOfClass:NSArray.class] || !fmt ||
               [value count]!=(NSUInteger)(udat_countSymbols(fmt.get(),field.type)-field.skip))
                mineRaise(NSInvalidArgumentException,@"Date symbol array has the wrong length");
            for(id item in value)if(![item isKindOfClass:NSString.class])
                mineRaise(NSInvalidArgumentException,@"Date symbols must be strings");
        }
        if(!_symbolOverrides)_symbolOverrides=[[NSMutableDictionary alloc] init];
        // Copy each string as well as the container: mutable caller values cannot mutate a formatter.
        id copy;
        if(field.single>=0)copy=[value copy];
        else { NSMutableArray *a=[NSMutableArray array];for(NSString *s in value)[a addObject:[[s copy] autorelease]];copy=[a copy]; }
        [_symbolOverrides setObject:copy forKey:field.name];[copy release];
    } else [_symbolOverrides removeObjectForKey:field.name];
}
- (NSString *)AMSymbol { return [self mineSymbolAtIndex:0]; }
- (void)setAMSymbol:(NSString *)value { [self mineSetSymbol:value atIndex:0]; }
- (NSString *)PMSymbol { return [self mineSymbolAtIndex:1]; }
- (void)setPMSymbol:(NSString *)value { [self mineSetSymbol:value atIndex:1]; }
- (NSArray *)monthSymbols { return [self mineSymbolAtIndex:2]; }
- (void)setMonthSymbols:(NSArray *)value { [self mineSetSymbol:value atIndex:2]; }
- (NSArray *)shortMonthSymbols { return [self mineSymbolAtIndex:3]; }
- (void)setShortMonthSymbols:(NSArray *)value { [self mineSetSymbol:value atIndex:3]; }
- (NSArray *)veryShortMonthSymbols { return [self mineSymbolAtIndex:4]; }
- (void)setVeryShortMonthSymbols:(NSArray *)value { [self mineSetSymbol:value atIndex:4]; }
- (NSArray *)standaloneMonthSymbols { return [self mineSymbolAtIndex:5]; }
- (void)setStandaloneMonthSymbols:(NSArray *)value { [self mineSetSymbol:value atIndex:5]; }
- (NSArray *)shortStandaloneMonthSymbols { return [self mineSymbolAtIndex:6]; }
- (void)setShortStandaloneMonthSymbols:(NSArray *)value { [self mineSetSymbol:value atIndex:6]; }
- (NSArray *)veryShortStandaloneMonthSymbols { return [self mineSymbolAtIndex:7]; }
- (void)setVeryShortStandaloneMonthSymbols:(NSArray *)value { [self mineSetSymbol:value atIndex:7]; }
- (NSArray *)weekdaySymbols { return [self mineSymbolAtIndex:8]; }
- (void)setWeekdaySymbols:(NSArray *)value { [self mineSetSymbol:value atIndex:8]; }
- (NSArray *)shortWeekdaySymbols { return [self mineSymbolAtIndex:9]; }
- (void)setShortWeekdaySymbols:(NSArray *)value { [self mineSetSymbol:value atIndex:9]; }
- (NSArray *)veryShortWeekdaySymbols { return [self mineSymbolAtIndex:10]; }
- (void)setVeryShortWeekdaySymbols:(NSArray *)value { [self mineSetSymbol:value atIndex:10]; }
- (NSArray *)standaloneWeekdaySymbols { return [self mineSymbolAtIndex:11]; }
- (void)setStandaloneWeekdaySymbols:(NSArray *)value { [self mineSetSymbol:value atIndex:11]; }
- (NSArray *)shortStandaloneWeekdaySymbols { return [self mineSymbolAtIndex:12]; }
- (void)setShortStandaloneWeekdaySymbols:(NSArray *)value { [self mineSetSymbol:value atIndex:12]; }
- (NSArray *)veryShortStandaloneWeekdaySymbols { return [self mineSymbolAtIndex:13]; }
- (void)setVeryShortStandaloneWeekdaySymbols:(NSArray *)value { [self mineSetSymbol:value atIndex:13]; }
- (NSArray *)eraSymbols { return [self mineSymbolAtIndex:14]; }
- (void)setEraSymbols:(NSArray *)value { [self mineSetSymbol:value atIndex:14]; }
- (NSArray *)longEraSymbols { return [self mineSymbolAtIndex:15]; }
- (void)setLongEraSymbols:(NSArray *)value { [self mineSetSymbol:value atIndex:15]; }
- (NSArray *)quarterSymbols { return [self mineSymbolAtIndex:16]; }
- (void)setQuarterSymbols:(NSArray *)value { [self mineSetSymbol:value atIndex:16]; }
- (NSArray *)shortQuarterSymbols { return [self mineSymbolAtIndex:17]; }
- (void)setShortQuarterSymbols:(NSArray *)value { [self mineSetSymbol:value atIndex:17]; }
- (NSArray *)standaloneQuarterSymbols { return [self mineSymbolAtIndex:18]; }
- (void)setStandaloneQuarterSymbols:(NSArray *)value { [self mineSetSymbol:value atIndex:18]; }
- (NSArray *)shortStandaloneQuarterSymbols { return [self mineSymbolAtIndex:19]; }
- (void)setShortStandaloneQuarterSymbols:(NSArray *)value { [self mineSetSymbol:value atIndex:19]; }
- (void)setDateFormat:(NSString *)s {
    NSString *old = _pattern;
    _pattern = [s copy];
    [old release];
}
- (NSString *)dateFormat {
    if (_pattern)
        return _pattern;
    auto fmt = dateFormat(self, nil);
    if (!fmt)
        return nil;
    return output([&](UChar *p, int32_t n, UErrorCode *e) {
        return udat_toPattern(fmt.get(), false, p, n, e);
    });
}
- (void)setDateStyle:(NSDateFormatterStyle)s {
    _dateStyle = s;
    self.dateFormat = nil;
}
- (void)setTimeStyle:(NSDateFormatterStyle)s {
    _timeStyle = s;
    self.dateFormat = nil;
}
- (NSString *)stringFromDate:(NSDate *)d {
    return [self mineStringFromDate:d capitalization:UDISPCTX_CAPITALIZATION_NONE];
}
- (NSString *)mineStringFromDate:(NSDate *)d capitalization:(UDisplayContext)capitalization {
    if (!d)
        return nil;
    auto fmt = dateFormat(self, _pattern);
    if (!fmt)
        return nil;
    if (capitalization != UDISPCTX_CAPITALIZATION_NONE) {
        UErrorCode status = U_ZERO_ERROR;
        udat_setContext(fmt.get(), capitalization, &status);
        if (U_FAILURE(status)) return nil;
    }
    return output([&](UChar *p, int32_t n, UErrorCode *e) {
        return udat_format(fmt.get(), d.timeIntervalSince1970 * 1000, p, n, NULL, e);
    });
}
- (NSDate *)dateFromString:(NSString *)s {
    if (!s)
        return nil;
    auto fmt = dateFormat(self, _pattern);
    if (!fmt)
        return nil;
    auto text = units(s);
    int32_t end = 0;
    UErrorCode e = U_ZERO_ERROR;
    UDate d = udat_parse(fmt.get(), text.data(), text.size(), &end, &e);
    return end && end == (int32_t)text.size() && U_SUCCESS(e)
               ? [NSDate dateWithTimeIntervalSince1970:d / 1000.0]
               : nil;
}
- (NSString *)stringForObjectValue:(id)o {
    return [o isKindOfClass:NSDate.class] ? [self stringFromDate:o] : nil;
}
- (BOOL)getObjectValue:(id *)out forString:(NSString *)s errorDescription:(NSString **)e {
    NSDate *d = [self dateFromString:s];
    if (out)
        *out = d;
    if (!d && e)
        *e = @"Invalid date";
    return d != nil;
}
+ (NSString *)dateFormatFromTemplate:(NSString *)s options:(NSUInteger)o locale:(NSLocale *)l {
    Units input = units(s);
    UErrorCode e = U_ZERO_ERROR;
    std::unique_ptr<UDateTimePatternGenerator, decltype(&udatpg_close)> gen(
        udatpg_open((l ?: NSLocale.currentLocale).localeIdentifier.UTF8String, &e), udatpg_close);
    if (U_FAILURE(e) || !gen)
        return nil;
    return output([&](UChar *p, int32_t n, UErrorCode *status) {
        return udatpg_getBestPattern(gen.get(), input.data(), input.size(), p, n, status);
    });
}
- (void)setLocalizedDateFormatFromTemplate:(NSString *)s {
    self.dateFormat = [[self class] dateFormatFromTemplate:s options:0 locale:self.locale];
}
+ (NSString *)localizedStringFromDate:(NSDate *)d
                            dateStyle:(NSDateFormatterStyle)ds
                            timeStyle:(NSDateFormatterStyle)ts {
    NSDateFormatter *f = [[[self alloc] init] autorelease];
    f.dateStyle = ds;
    f.timeStyle = ts;
    return [f stringFromDate:d];
}
- (id)copyWithZone:(NSZone *)z {
    NSDateFormatter *f = [[[self class] alloc] init];
    f.locale = self.locale;
    f.timeZone = self.timeZone;
    f.calendar = self.calendar;
    f.dateStyle = _dateStyle;
    f.timeStyle = _timeStyle;
    f.dateFormat = _pattern;
    f.lenient = _lenient;
    f->_symbolOverrides = [_symbolOverrides mutableCopy];
    return f;
}
- (void)dealloc {
    [_locale release];
    [_timeZone release];
    [_calendar release];
    [_pattern release];
    [_symbolOverrides release];
    [super dealloc];
}
@end

@implementation NSDateIntervalFormatter
- (instancetype)init {
    if ((self = [super init])) {
        _locale = [NSLocale.currentLocale copy];
        _timeZone = [NSTimeZone.defaultTimeZone copy];
        _dateStyle = NSDateIntervalFormatterMediumStyle;
        _timeStyle = NSDateIntervalFormatterShortStyle;
    }
    return self;
}
- (NSString *)stringFromDate:(NSDate *)start toDate:(NSDate *)end {
    if (![start isKindOfClass:NSDate.class] || ![end isKindOfClass:NSDate.class] ||
        [start compare:end] == NSOrderedDescending) return nil;
    NSLocale *locale = _locale ?: NSLocale.currentLocale;
    NSString *localeName = locale.localeIdentifier;
    if (_calendar.calendarIdentifier.length) {
        NSString *separator = [localeName rangeOfString:@"@"].location == NSNotFound ? @"@" : @";";
        localeName = [NSString stringWithFormat:@"%@%@calendar=%@",localeName,separator,_calendar.calendarIdentifier];
    }
    NSString *skeleton = _dateTemplate;
    UErrorCode status = U_ZERO_ERROR;
    auto zone = units((_timeZone ?: NSTimeZone.defaultTimeZone).name);
    if (!skeleton.length) {
        if (!_dateStyle && !_timeStyle) return @"";
        const UDateFormatStyle ds = style(_dateStyle), ts = style(_timeStyle);
        DateFormat date(udat_open(ts, ds, localeName.UTF8String, zone.data(), (int32_t)zone.size(),
                                 nullptr, 0, &status), udat_close);
        if (U_FAILURE(status) || !date) return nil;
        NSString *pattern = output([&](UChar *buffer,int32_t length,UErrorCode *error) {
            return udat_toPattern(date.get(), false, buffer, length, error);
        });
        auto characters = units(pattern);
        std::unique_ptr<UDateTimePatternGenerator, decltype(&udatpg_close)>
            generator(udatpg_openEmpty(&status), udatpg_close);
        if (U_FAILURE(status) || !generator || characters.empty()) return nil;
        skeleton = output([&](UChar *buffer,int32_t length,UErrorCode *error) {
            return udatpg_getSkeleton(generator.get(), characters.data(), (int32_t)characters.size(),
                                      buffer, length, error);
        });
    }
    auto symbols = units(skeleton);
    if (symbols.empty()) return nil;
    std::unique_ptr<UDateIntervalFormat, decltype(&udtitvfmt_close)> format(
        udtitvfmt_open(localeName.UTF8String, symbols.data(), (int32_t)symbols.size(),
                       zone.data(), (int32_t)zone.size(), &status), udtitvfmt_close);
    if (U_FAILURE(status) || !format) return nil;
    return output([&](UChar *buffer,int32_t length,UErrorCode *error) {
        return udtitvfmt_format(format.get(), start.timeIntervalSince1970*1000, end.timeIntervalSince1970*1000,
                                buffer, length, nullptr, error);
    });
}
- (NSString *)stringFromDateInterval:(NSDateInterval *)interval {
    return [self stringFromDate:interval.startDate toDate:interval.endDate];
}
- (NSString *)stringForObjectValue:(id)object {
    return [object isKindOfClass:NSDateInterval.class] ? [self stringFromDateInterval:object] : nil;
}
- (id)copyWithZone:(NSZone *)zone {
    NSDateIntervalFormatter *copy = [[[self class] allocWithZone:zone] init];
    copy.locale = _locale;
    copy.calendar = _calendar;
    copy.timeZone = _timeZone;
    copy.dateTemplate = _dateTemplate;
    copy.dateStyle = _dateStyle;
    copy.timeStyle = _timeStyle;
    return copy;
}
- (void)dealloc {
    [_locale release];
    [_calendar release];
    [_timeZone release];
    [_dateTemplate release];
    [super dealloc];
}
@end
