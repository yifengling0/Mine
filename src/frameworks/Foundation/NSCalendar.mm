/* SPDX-License-Identifier: MIT */
#import "MineICU.hpp"
#import <Foundation/NSCalendar.h>
#import <Foundation/NSDateComponents.h>
#import <Foundation/NSDateFormatter.h>
#include <memory>
#include <cmath>
#include <cstring>
#include <unicode/uloc.h>
#include <unicode/ucal.h>
using namespace mine::intl;
NSCalendarIdentifier const NSCalendarIdentifierGregorian=@"gregorian";
NSCalendarIdentifier const NSCalendarIdentifierISO8601=@"iso8601";
NSCalendarIdentifier const NSCalendarIdentifierBuddhist=@"buddhist";
NSCalendarIdentifier const NSCalendarIdentifierChinese=@"chinese";
NSCalendarIdentifier const NSCalendarIdentifierCoptic=@"coptic";
NSCalendarIdentifier const NSCalendarIdentifierEthiopicAmeteAlem=@"ethiopic-amete-alem";
NSCalendarIdentifier const NSCalendarIdentifierEthiopicAmeteMihret=@"ethiopic";
NSCalendarIdentifier const NSCalendarIdentifierHebrew=@"hebrew";
NSCalendarIdentifier const NSCalendarIdentifierIndian=@"indian";
NSCalendarIdentifier const NSCalendarIdentifierIslamic=@"islamic";
NSCalendarIdentifier const NSCalendarIdentifierIslamicCivil=@"islamic-civil";
NSCalendarIdentifier const NSCalendarIdentifierJapanese=@"japanese";
NSCalendarIdentifier const NSCalendarIdentifierPersian=@"persian";
NSCalendarIdentifier const NSCalendarIdentifierRepublicOfChina=@"roc";
NSString *const NSGregorianCalendar=@"gregorian";
NSString *const NSChineseCalendar=@"chinese";
NSString *const NSCalendarDayChangedNotification = @"NSCalendarDayChangedNotification";
NSString *const NSSystemClockDidChangeNotification = @"NSSystemClockDidChangeNotification";
namespace {
NSInteger nanoseconds(NSDate *date) {
    double seconds = date.timeIntervalSinceReferenceDate;
    auto value = std::llround((seconds - std::floor(seconds)) * 1000000000.0);
    return value == 1000000000 ? 999999999 : value;
}
using Calendar=std::unique_ptr<UCalendar,decltype(&ucal_close)>;
Calendar calendar(NSCalendar *source, NSDate *date, bool useWeekRules = true) {
    Calendar result(nullptr, ucal_close);
    const char *identifier = source.calendarIdentifier.UTF8String;
    const char *locale = source.locale.localeIdentifier.UTF8String;
    if (!identifier || !*identifier || !locale) return result;
    size_t localeSize = std::strlen(locale), typeSize = std::strlen(identifier);
    if (localeSize > INT32_MAX - sizeof("@calendar=") ||
        typeSize > INT32_MAX - sizeof("@calendar=") - localeSize) return result;

    std::vector<char> name(localeSize + typeSize + sizeof("@calendar="));
    std::memcpy(name.data(), locale, localeSize + 1);
    UErrorCode error = U_ZERO_ERROR;
    uloc_setKeywordValue("calendar", identifier, name.data(), (int32_t)name.size(), &error);
    Units zone = units(source.timeZone.name);
    result.reset(ucal_open(zone.data(), (int32_t)zone.size(), name.data(), UCAL_DEFAULT, &error));
    if (!result || U_FAILURE(error)) return Calendar(nullptr, ucal_close);

    // ICU falls back to Gregorian for unrecognized types. ISO 8601 is its Gregorian variant.
    const char *expected = std::strcmp(identifier, "iso8601") == 0 ? "gregorian" : identifier;
    const char *actual = ucal_getType(result.get(), &error);
    if (!actual || std::strcmp(actual, expected) != 0) return Calendar(nullptr, ucal_close);
    if (useWeekRules) {
        ucal_setAttribute(result.get(), UCAL_FIRST_DAY_OF_WEEK, (int32_t)source.firstWeekday);
        ucal_setAttribute(result.get(), UCAL_MINIMAL_DAYS_IN_FIRST_WEEK, (int32_t)source.minimumDaysInFirstWeek);
    }
    if (date) ucal_setMillis(result.get(), date.timeIntervalSince1970 * 1000, &error);
    if (U_FAILURE(error)) result.reset();
    return result;
}
UCalendarDateFields field(NSCalendarUnit unit) {
    switch(unit){
    case NSCalendarUnitEra:return UCAL_ERA;
    case NSCalendarUnitYear:return UCAL_YEAR;
    case NSCalendarUnitMonth:return UCAL_MONTH;
    case NSCalendarUnitDay:return UCAL_DATE;
    case (1u<<16):return UCAL_DAY_OF_YEAR;
    case NSCalendarUnitHour:return UCAL_HOUR_OF_DAY;
    case NSCalendarUnitMinute:return UCAL_MINUTE;
    case NSCalendarUnitSecond:return UCAL_SECOND;
    case NSCalendarUnitWeekday:return UCAL_DAY_OF_WEEK;
    case NSCalendarUnitWeekdayOrdinal:return UCAL_DAY_OF_WEEK_IN_MONTH;
    case NSCalendarUnitWeekOfMonth:return UCAL_WEEK_OF_MONTH;
    case NSWeekCalendarUnit:case NSCalendarUnitWeekOfYear:return UCAL_WEEK_OF_YEAR;
    case NSCalendarUnitYearForWeekOfYear:return UCAL_YEAR_WOY;
    default:return UCAL_FIELD_COUNT;
    }
}
}
@implementation NSCalendar {
    NSString *_identifier;
    NSLocale *_locale;
    NSTimeZone *_timeZone;
    NSUInteger _firstWeekday,_minimumDays;
    BOOL _hasFirstWeekdayOverride, _hasMinimumDaysOverride;
}
+ (NSCalendar *)currentCalendar {
    NSString *identifier=[NSLocale.currentLocale objectForKey:NSLocaleCalendarIdentifier];
    return [self calendarWithIdentifier:identifier ?: NSCalendarIdentifierGregorian];
}
+ (NSCalendar *)autoupdatingCurrentCalendar {
    return [self currentCalendar];
}
+ (NSCalendar *)calendarWithIdentifier:(NSCalendarIdentifier)identifier {
    return [[[self alloc] initWithCalendarIdentifier:identifier] autorelease];
}
- (instancetype)init { return [self initWithCalendarIdentifier:NSCalendarIdentifierGregorian]; }
- (instancetype)initWithCalendarIdentifier:(NSCalendarIdentifier)identifier {
    if(!(self=[super init]))return nil;
    if (![identifier isKindOfClass:NSString.class] || !identifier.length) {
        [self release];return nil;
    }
    _identifier=[identifier copy];_locale=[NSLocale.currentLocale copy];_timeZone=[NSTimeZone.defaultTimeZone copy];
    auto cal=calendar(self,nil,false);
    if(!cal){[self release];return nil;}
    _firstWeekday=[identifier isEqual:NSCalendarIdentifierISO8601] ? 2 : ucal_getAttribute(cal.get(),UCAL_FIRST_DAY_OF_WEEK);
    _minimumDays=[identifier isEqual:NSCalendarIdentifierISO8601] ? 4 : ucal_getAttribute(cal.get(),UCAL_MINIMAL_DAYS_IN_FIRST_WEEK);
    return self;
}
- (NSString *)calendarIdentifier { return _identifier; }
- (NSLocale *)locale { return _locale; }
- (void)setLocale:(NSLocale *)locale {
    NSLocale *old = _locale;
    _locale = [(locale ?: NSLocale.currentLocale) copy];
    [old release];
    if ([_identifier isEqual:NSCalendarIdentifierISO8601] ||
        (_hasFirstWeekdayOverride && _hasMinimumDaysOverride)) return;
    auto cal = calendar(self, nil, false);
    if (!cal) return;
    if (!_hasFirstWeekdayOverride) _firstWeekday = ucal_getAttribute(cal.get(), UCAL_FIRST_DAY_OF_WEEK);
    if (!_hasMinimumDaysOverride) _minimumDays = ucal_getAttribute(cal.get(), UCAL_MINIMAL_DAYS_IN_FIRST_WEEK);
}
- (NSTimeZone *)timeZone { return _timeZone; }
- (void)setTimeZone:(NSTimeZone *)zone { NSTimeZone *old=_timeZone;_timeZone=[(zone ?: NSTimeZone.defaultTimeZone) copy];[old release]; }
- (NSUInteger)firstWeekday { return _firstWeekday; }
- (void)setFirstWeekday:(NSUInteger)value {
    if(value<1 || value>7)mineRaise(NSInvalidArgumentException,@"Invalid first weekday");_firstWeekday=value;_hasFirstWeekdayOverride=YES;
}
- (NSUInteger)minimumDaysInFirstWeek { return _minimumDays; }
- (void)setMinimumDaysInFirstWeek:(NSUInteger)value {
    if(value<1 || value>7)mineRaise(NSInvalidArgumentException,@"Invalid minimum week days");_minimumDays=value;_hasMinimumDaysOverride=YES;
}
- (NSDate *)startOfDayForDate:(NSDate *)date {
    if (!date) return nil;
    auto cal=calendar(self,date);
    if (!cal) return nil;
    ucal_setAttribute(cal.get(),UCAL_REPEATED_WALL_TIME,UCAL_WALLTIME_FIRST);
    ucal_setAttribute(cal.get(),UCAL_SKIPPED_WALL_TIME,UCAL_WALLTIME_NEXT_VALID);
    ucal_set(cal.get(),UCAL_HOUR_OF_DAY,0);ucal_set(cal.get(),UCAL_MINUTE,0);
    ucal_set(cal.get(),UCAL_SECOND,0);ucal_set(cal.get(),UCAL_MILLISECOND,0);
    UErrorCode error=U_ZERO_ERROR;
    double ms=ucal_getMillis(cal.get(),&error);
    return U_SUCCESS(error)?[NSDate dateWithTimeIntervalSince1970:ms/1000.0]:nil;
}
- (NSDate *)dateByAddingUnit:(NSCalendarUnit)unit value:(NSInteger)value toDate:(NSDate *)date options:(NSUInteger)options {
    if(!date) return nil;
    if (unit==NSCalendarUnitNanosecond) return [date dateByAddingTimeInterval:value/1e9];
    if (unit==NSCalendarUnitQuarter) {
        if(value>INT32_MAX/3 || value<INT32_MIN/3)return nil;
        unit=NSCalendarUnitMonth;value*=3;
    }
    auto fieldCode=field(unit);
    auto cal=calendar(self,date);
    if(!cal || fieldCode==UCAL_FIELD_COUNT || value>INT32_MAX || value<INT32_MIN)return nil;
    UErrorCode error=U_ZERO_ERROR;
    if(options&1) ucal_roll(cal.get(),fieldCode,(int32_t)value,&error);
    else ucal_add(cal.get(),fieldCode,(int32_t)value,&error);
    double ms=ucal_getMillis(cal.get(),&error);
    return U_SUCCESS(error)?[NSDate dateWithTimeIntervalSince1970:ms/1000.0]:nil;
}
- (NSDate *)dateBySettingUnit:(NSCalendarUnit)unit value:(NSInteger)value ofDate:(NSDate *)date {
    if (!date || value < INT32_MIN || value > INT32_MAX) return nil;
    const NSInteger current = [self component:unit fromDate:date];
    if (current == NSNotFound) return nil;
    if (current == value) return date;
    if (unit == NSCalendarUnitNanosecond) {
        if (value < 0 || value >= 1000000000) return nil;
        const double second = std::floor(date.timeIntervalSince1970) + (value < current);
        return [NSDate dateWithTimeIntervalSince1970:second + value / 1e9];
    }

    auto base = calendar(self, date);
    if (!base) return nil;
    UCalendarDateFields target = field(unit), period;
    switch (unit) {
    case NSCalendarUnitQuarter:
        if (value < 1 || value > 4) return nil;
        target = UCAL_MONTH;
        value = (value - 1) * 3;
        period = UCAL_YEAR;
        break;
    case NSCalendarUnitMonth:
        if (value < 1) return nil;
        --value;
        period = UCAL_YEAR;
        break;
    case NSCalendarUnitEra: period = UCAL_FIELD_COUNT; break;
    case NSCalendarUnitYear: period = UCAL_FIELD_COUNT; break;
    case NSCalendarUnitYearForWeekOfYear: period = UCAL_FIELD_COUNT; break;
    case NSCalendarUnitWeekOfYear:
    case NSWeekCalendarUnit: period = UCAL_YEAR_WOY; break;
    case NSCalendarUnitWeekOfMonth:
    case NSCalendarUnitWeekdayOrdinal:
    case NSCalendarUnitDay: period = UCAL_MONTH; break;
    case NSCalendarUnitWeekday: period = UCAL_WEEK_OF_YEAR; break;
    case NSCalendarUnitHour: period = UCAL_DATE; break;
    case NSCalendarUnitMinute: period = UCAL_HOUR_OF_DAY; break;
    case NSCalendarUnitSecond: period = UCAL_MINUTE; break;
    case (1u << 16): period = UCAL_YEAR; break;
    default: return nil;
    }
    if (target == UCAL_FIELD_COUNT) return nil;
    UErrorCode error = U_ZERO_ERROR;
    if (value < ucal_getLimit(base.get(), target, UCAL_MINIMUM, &error) ||
        value > ucal_getLimit(base.get(), target, UCAL_MAXIMUM, &error) || U_FAILURE(error)) return nil;
    const double initial = date.timeIntervalSince1970 * 1000.0;
    ucal_setAttribute(base.get(), UCAL_SKIPPED_WALL_TIME, UCAL_WALLTIME_NEXT_VALID);
    ucal_setAttribute(base.get(), UCAL_REPEATED_WALL_TIME, UCAL_WALLTIME_FIRST);
    // Use a fresh copy in each enclosing period so ICU's normalization of an
    // invalid day, leap month or skipped local time cannot alter the search.
    for (unsigned attempt = 0; attempt < 24; ++attempt) {
        Calendar candidate(ucal_clone(base.get(), &error), ucal_close);
        if (!candidate || U_FAILURE(error)) return nil;
        auto c = candidate.get();
        ucal_set(c, UCAL_MILLISECOND, 0);
        if (target != UCAL_SECOND) ucal_set(c, UCAL_SECOND, 0);
        if (target != UCAL_SECOND && target != UCAL_MINUTE) ucal_set(c, UCAL_MINUTE, 0);
        if (target != UCAL_SECOND && target != UCAL_MINUTE && target != UCAL_HOUR_OF_DAY)
            ucal_set(c, UCAL_HOUR_OF_DAY, 0);
        switch (target) {
        case UCAL_ERA:
            ucal_set(c, UCAL_YEAR, 1);
            [[fallthrough]];
        case UCAL_YEAR: ucal_set(c, UCAL_MONTH, 0); [[fallthrough]];
        case UCAL_MONTH: ucal_set(c, UCAL_DATE, 1); break;
        case UCAL_YEAR_WOY: ucal_set(c, UCAL_WEEK_OF_YEAR, 1); [[fallthrough]];
        case UCAL_WEEK_OF_YEAR:
        case UCAL_WEEK_OF_MONTH:
        case UCAL_DAY_OF_WEEK_IN_MONTH:
            ucal_set(c, UCAL_DAY_OF_WEEK, (int32_t)self.firstWeekday); break;
        default: break;
        }
        ucal_set(c, target, (int32_t)value);
        const double result = ucal_getMillis(c, &error);
        if (U_FAILURE(error)) return nil;
        int32_t normalized = ucal_get(c, target, &error);
        if ((normalized == value || target == UCAL_HOUR_OF_DAY) &&
            U_SUCCESS(error) && result > initial)
            return [NSDate dateWithTimeIntervalSince1970:result / 1000.0];
        if (period == UCAL_FIELD_COUNT) return nil;
        ucal_add(base.get(), period, 1, &error);
        if (U_FAILURE(error)) return nil;
    }
    return nil;
}

- (NSInteger)component:(NSCalendarUnit)unit fromDate:(NSDate *)date {
    if(!date)return NSNotFound;
    if(unit==NSCalendarUnitNanosecond)return nanoseconds(date);
    auto cal=calendar(self,date);if(!cal)return NSNotFound;
    UErrorCode error=U_ZERO_ERROR;
    if(unit==NSCalendarUnitQuarter)return ucal_get(cal.get(),UCAL_MONTH,&error)/3+1;
    UCalendarDateFields f=field(unit);if(f==UCAL_FIELD_COUNT)return NSNotFound;
    NSInteger n=ucal_get(cal.get(),f,&error);if(unit==NSCalendarUnitMonth)++n;
    return U_SUCCESS(error) ? n : NSNotFound;
}
- (NSDateComponents *)components:(NSCalendarUnit)units fromDate:(NSDate *)date {
    if(!date)return nil;
    auto cal=calendar(self,date);if(!cal)return nil;
    NSDateComponents *result=[[[NSDateComponents alloc]init]autorelease];UErrorCode error=U_ZERO_ERROR;
    const NSCalendarUnit fields[]={NSCalendarUnitEra,NSCalendarUnitYear,NSCalendarUnitMonth,NSCalendarUnitDay,
        NSCalendarUnitHour,NSCalendarUnitMinute,NSCalendarUnitSecond,NSCalendarUnitWeekday,
        NSCalendarUnitWeekdayOrdinal,NSCalendarUnitWeekOfMonth,NSCalendarUnitWeekOfYear,NSCalendarUnitYearForWeekOfYear};
    if(units&NSWeekCalendarUnit)units|=NSCalendarUnitWeekOfYear;
    for(NSCalendarUnit unit:fields)if(units&unit) {
        NSInteger n=ucal_get(cal.get(),field(unit),&error);if(unit==NSCalendarUnitMonth)++n;
        [result setValue:n forComponent:unit];
    }
    if(units&NSCalendarUnitQuarter)result.quarter=ucal_get(cal.get(),UCAL_MONTH,&error)/3+1;
    if(units&NSCalendarUnitNanosecond)result.nanosecond=nanoseconds(date);
    if(units&NSCalendarUnitMonth)result.leapMonth=!!ucal_get(cal.get(),UCAL_IS_LEAP_MONTH,&error);
    if(units&NSCalendarUnitCalendar)result.calendar=self;
    if(units&NSCalendarUnitTimeZone)result.timeZone=self.timeZone;
    return U_SUCCESS(error)?result:nil;
}
- (NSDateComponents *)components:(NSCalendarUnit)units fromDate:(NSDate *)start toDate:(NSDate *)end options:(NSUInteger)options {
    // Fixed-endpoint differences, like Foundation's Swift entry point, do not
    // apply the wrap/search flags used by addition and matching operations.
    (void)options;
    if (!start || !end) return nil;
    double from=start.timeIntervalSinceReferenceDate,to=end.timeIntervalSinceReferenceDate;
    if (!std::isfinite(from) || !std::isfinite(to)) return nil;
    auto cal=calendar(self,start);if (!cal) return nil;
    UErrorCode error=U_ZERO_ERROR;
    UDate original=ucal_getMillis(cal.get(),&error),target=end.timeIntervalSince1970*1000.0;
    NSDateComponents *result=[[[NSDateComponents alloc]init]autorelease];
    if (units&NSWeekCalendarUnit) units|=NSCalendarUnitWeekOfYear;
    const NSCalendarUnit fields[]={NSCalendarUnitEra,NSCalendarUnitYear,NSCalendarUnitYearForWeekOfYear,
        NSCalendarUnitQuarter,NSCalendarUnitMonth,NSCalendarUnitWeekOfYear,NSCalendarUnitWeekOfMonth,
        NSCalendarUnitDay,NSCalendarUnitWeekday,NSCalendarUnitWeekdayOrdinal};
    // ICU advances the same cursor after each difference. Smaller requested
    // fields therefore describe the remainder, including month ends and DST.
    for (NSCalendarUnit unit:fields) if (units&unit) {
        NSInteger value;
        if (unit==NSCalendarUnitQuarter) {
            UDate before=ucal_getMillis(cal.get(),&error);
            value=ucal_getFieldDifference(cal.get(),target,UCAL_MONTH,&error)/3;
            ucal_setMillis(cal.get(),before,&error);
            ucal_add(cal.get(),UCAL_MONTH,(int32_t)value*3,&error);
        } else value=ucal_getFieldDifference(cal.get(),target,field(unit),&error);
        if (U_FAILURE(error)) return nil;
        [result setValue:value forComponent:unit];
    }
    UDate cursor=ucal_getMillis(cal.get(),&error);if (U_FAILURE(error)) return nil;
    // Elapsed sub-day fields are exact-duration units. Do not restrict their
    // counts to ICU's int32 field-difference result, or lose NSDate precision
    // by first subtracting the large Unix-epoch millisecond values.
    long double remaining=(long double)to-(long double)from-((long double)cursor-original)/1000.0L;
    const NSCalendarUnit timeUnits[]={NSCalendarUnitHour,NSCalendarUnitMinute,NSCalendarUnitSecond};
    const long double durations[]={3600.0L,60.0L,1.0L};
    for (unsigned i=0;i<3;++i) if (units&timeUnits[i]) {
        long double value=remaining/durations[i];
        if (value<NSIntegerMin || value>=-(long double)NSIntegerMin) return nil;
        NSInteger whole=(NSInteger)value;
        [result setValue:whole forComponent:timeUnits[i]];
        remaining-=(long double)whole*durations[i];
    }
    if (units&NSCalendarUnitNanosecond) {
        long double value=remaining*1000000000.0L;
        value+=value<0 ? -.5L : .5L;
        if (value<NSIntegerMin || value>=-(long double)NSIntegerMin) return nil;
        result.nanosecond=(NSInteger)value;
    }
    if (units&NSCalendarUnitCalendar) result.calendar=self;
    if (units&NSCalendarUnitTimeZone) result.timeZone=self.timeZone;
    return result;
}
- (NSDate *)dateFromComponents:(NSDateComponents *)components {
    if(![components isKindOfClass:NSDateComponents.class])return nil;
    NSCalendar *effective=self;
    if(components.timeZone){effective=[[self copy]autorelease];effective.timeZone=components.timeZone;}
    auto cal=calendar(effective,nil);if(!cal)return nil;
    const NSCalendarUnit fields[]={NSCalendarUnitEra,NSCalendarUnitYear,NSCalendarUnitMonth,NSCalendarUnitDay,
        NSCalendarUnitHour,NSCalendarUnitMinute,NSCalendarUnitSecond,NSCalendarUnitYearForWeekOfYear,
        NSCalendarUnitWeekOfYear,NSCalendarUnitWeekOfMonth,NSCalendarUnitWeekdayOrdinal,NSCalendarUnitWeekday};
    for(NSCalendarUnit unit:fields) {
        NSInteger value=[components valueForComponent:unit];
        if(value!=NSDateComponentUndefined&&(value<INT32_MIN||value>INT32_MAX))return nil;
    }
    NSInteger year=components.year,month=components.month,day=components.day;
    if(month==NSDateComponentUndefined&&components.quarter!=NSDateComponentUndefined) {
        __int128 m=((__int128)components.quarter-1)*3+1;
        if(m<INT32_MIN||m>INT32_MAX)return nil;month=(NSInteger)m;
    }
    // A month is converted to ICU's zero-based representation without signed overflow.
    if(month!=NSDateComponentUndefined&&(month<=INT32_MIN||month>INT32_MAX))return nil;
    UErrorCode error=U_ZERO_ERROR;ucal_clear(cal.get());
    ucal_setDateTime(cal.get(),year==NSDateComponentUndefined?1:(int32_t)year,
        month==NSDateComponentUndefined?0:(int32_t)month-1,day==NSDateComponentUndefined?1:(int32_t)day,
        components.hour==NSDateComponentUndefined?0:(int32_t)components.hour,
        components.minute==NSDateComponentUndefined?0:(int32_t)components.minute,
        components.second==NSDateComponentUndefined?0:(int32_t)components.second,&error);
    // Later ICU stamps select week/weekday forms when those were explicitly supplied.
    const NSCalendarUnit additional[]={NSCalendarUnitEra,NSCalendarUnitYearForWeekOfYear,NSCalendarUnitWeekOfYear,
        NSCalendarUnitWeekOfMonth,NSCalendarUnitWeekdayOrdinal,NSCalendarUnitWeekday};
    for(NSCalendarUnit unit:additional) {
        NSInteger value=[components valueForComponent:unit];if(value!=NSDateComponentUndefined)ucal_set(cal.get(),field(unit),(int32_t)value);
    }
    if (components.isLeapMonth) ucal_set(cal.get(), UCAL_IS_LEAP_MONTH, 1);
    double seconds=ucal_getMillis(cal.get(),&error)/1000.0;
    if (components.isLeapMonth) {
        // Recompute the calendar fields. ICU may have retained the input leap flag during normalization.
        ucal_setMillis(cal.get(), seconds * 1000.0, &error);
        if (!ucal_get(cal.get(), UCAL_IS_LEAP_MONTH, &error)) return nil;
    }
    if(components.nanosecond!=NSDateComponentUndefined)seconds+=(double)components.nanosecond/1000000000.0;
    return U_SUCCESS(error)&&std::isfinite(seconds)?[NSDate dateWithTimeIntervalSince1970:seconds]:nil;
}
- (NSUInteger)ordinalityOfUnit:(NSCalendarUnit)smaller inUnit:(NSCalendarUnit)larger forDate:(NSDate *)date {
    if(!date)return NSNotFound;
    auto cal=calendar(self,date);if(!cal)return NSNotFound;
    UErrorCode error=U_ZERO_ERROR;NSInteger value=NSNotFound;
    if(smaller==NSCalendarUnitDay && larger==NSCalendarUnitYear)value=ucal_get(cal.get(),UCAL_DAY_OF_YEAR,&error);
    else if(smaller==NSCalendarUnitDay && larger==NSCalendarUnitMonth)value=ucal_get(cal.get(),UCAL_DATE,&error);
    else if(smaller==NSCalendarUnitMonth && larger==NSCalendarUnitYear)value=ucal_get(cal.get(),UCAL_MONTH,&error)+1;
    else if(smaller==NSCalendarUnitYear && larger==NSCalendarUnitEra)value=ucal_get(cal.get(),UCAL_YEAR,&error);
    else if(smaller==NSCalendarUnitHour && larger==NSCalendarUnitDay)value=ucal_get(cal.get(),UCAL_HOUR_OF_DAY,&error)+1;
    else if(smaller==NSCalendarUnitMinute && larger==NSCalendarUnitHour)value=ucal_get(cal.get(),UCAL_MINUTE,&error)+1;
    else if(smaller==NSCalendarUnitSecond && larger==NSCalendarUnitMinute)value=ucal_get(cal.get(),UCAL_SECOND,&error)+1;
    else if(smaller==NSCalendarUnitWeekday && (larger==NSCalendarUnitWeekOfYear || larger==NSWeekCalendarUnit))
        value=(ucal_get(cal.get(),UCAL_DAY_OF_WEEK,&error)+7-(NSInteger)_firstWeekday)%7+1;
    return U_SUCCESS(error) ? value : NSNotFound;
}
- (NSDateFormatter *)mineSymbolFormatter {
    NSDateFormatter *f = [[[NSDateFormatter alloc] init] autorelease];
    f.calendar = self;
    f.locale = _locale ?: NSLocale.currentLocale;
    return f;
}
- (NSString *)AMSymbol { return [self mineSymbolFormatter].AMSymbol; }
- (NSString *)PMSymbol { return [self mineSymbolFormatter].PMSymbol; }
- (NSArray *)eraSymbols { return [[self mineSymbolFormatter] performSelector:@selector(eraSymbols)]; }
- (NSArray *)longEraSymbols { return [[self mineSymbolFormatter] performSelector:@selector(longEraSymbols)]; }
- (NSArray *)monthSymbols { return [self mineSymbolFormatter].monthSymbols; }
- (NSArray *)shortMonthSymbols { return [self mineSymbolFormatter].shortMonthSymbols; }
- (NSArray *)veryShortMonthSymbols { return [self mineSymbolFormatter].veryShortMonthSymbols; }
- (NSArray *)standaloneMonthSymbols { return [self mineSymbolFormatter].standaloneMonthSymbols; }
- (NSArray *)shortStandaloneMonthSymbols { return [self mineSymbolFormatter].shortStandaloneMonthSymbols; }
- (NSArray *)veryShortStandaloneMonthSymbols { return [self mineSymbolFormatter].veryShortStandaloneMonthSymbols; }
- (NSArray *)weekdaySymbols { return [self mineSymbolFormatter].weekdaySymbols; }
- (NSArray *)shortWeekdaySymbols { return [self mineSymbolFormatter].shortWeekdaySymbols; }
- (NSArray *)veryShortWeekdaySymbols { return [self mineSymbolFormatter].veryShortWeekdaySymbols; }
- (NSArray *)standaloneWeekdaySymbols { return [self mineSymbolFormatter].standaloneWeekdaySymbols; }
- (NSArray *)shortStandaloneWeekdaySymbols { return [self mineSymbolFormatter].shortStandaloneWeekdaySymbols; }
- (NSArray *)veryShortStandaloneWeekdaySymbols { return [self mineSymbolFormatter].veryShortStandaloneWeekdaySymbols; }
- (NSArray *)quarterSymbols { return [[self mineSymbolFormatter] performSelector:@selector(quarterSymbols)]; }
- (NSArray *)shortQuarterSymbols { return [[self mineSymbolFormatter] performSelector:@selector(shortQuarterSymbols)]; }
- (NSArray *)standaloneQuarterSymbols { return [[self mineSymbolFormatter] performSelector:@selector(standaloneQuarterSymbols)]; }
- (NSArray *)shortStandaloneQuarterSymbols { return [[self mineSymbolFormatter] performSelector:@selector(shortStandaloneQuarterSymbols)]; }
- (NSDate *)dateByAddingComponents:(NSDateComponents *)comps toDate:(NSDate *)date options:(NSUInteger)options {
    if (!date || !comps) return nil;
    NSDate *result = date;
    const NSCalendarUnit units[] = {
        NSCalendarUnitEra, NSCalendarUnitYear, NSCalendarUnitQuarter, NSCalendarUnitMonth,
        NSCalendarUnitWeekOfYear, NSCalendarUnitWeekOfMonth, NSCalendarUnitDay,
        NSCalendarUnitHour, NSCalendarUnitMinute, NSCalendarUnitSecond, NSCalendarUnitNanosecond
    };
    for (NSCalendarUnit u : units) {
        NSInteger v = [comps valueForComponent:u];
        if (v != NSDateComponentUndefined && v != 0) {
            result = [self dateByAddingUnit:u value:v toDate:result options:options];
            if (!result) return nil;
        }
    }
    return result;
}
- (NSRange)maximumRangeOfUnit:(NSCalendarUnit)unit {
    auto cal = calendar(self, nil);
    if (!cal) return NSMakeRange(NSNotFound, 0);
    if (unit == NSCalendarUnitQuarter) return NSMakeRange(1, 4);
    if (unit == NSCalendarUnitNanosecond) return NSMakeRange(0, 1000000000);
    UCalendarDateFields f = field(unit);
    if (f == UCAL_FIELD_COUNT) return NSMakeRange(NSNotFound, 0);
    UErrorCode err = U_ZERO_ERROR;
    int32_t lo = ucal_getLimit(cal.get(), f, UCAL_MINIMUM, &err);
    int32_t hi = ucal_getLimit(cal.get(), f, UCAL_MAXIMUM, &err);
    if (U_FAILURE(err)) return NSMakeRange(NSNotFound, 0);
    if (unit == NSCalendarUnitMonth) { ++lo; ++hi; }
    return NSMakeRange((NSUInteger)lo, (NSUInteger)(hi - lo + 1));
}
- (NSRange)minimumRangeOfUnit:(NSCalendarUnit)unit {
    auto cal = calendar(self, nil);
    if (!cal) return NSMakeRange(NSNotFound, 0);
    if (unit == NSCalendarUnitQuarter) return NSMakeRange(1, 4);
    if (unit == NSCalendarUnitNanosecond) return NSMakeRange(0, 1000000000);
    UCalendarDateFields f = field(unit);
    if (f == UCAL_FIELD_COUNT) return NSMakeRange(NSNotFound, 0);
    UErrorCode err = U_ZERO_ERROR;
    int32_t lo = ucal_getLimit(cal.get(), f, UCAL_GREATEST_MINIMUM, &err);
    int32_t hi = ucal_getLimit(cal.get(), f, UCAL_LEAST_MAXIMUM, &err);
    if (U_FAILURE(err)) return NSMakeRange(NSNotFound, 0);
    if (unit == NSCalendarUnitMonth) { ++lo; ++hi; }
    return NSMakeRange((NSUInteger)lo, (NSUInteger)(hi - lo + 1));
}
- (NSRange)rangeOfUnit:(NSCalendarUnit)smaller inUnit:(NSCalendarUnit)larger forDate:(NSDate *)date {
    (void)larger;
    if (!date) return NSMakeRange(NSNotFound, 0);
    auto cal = calendar(self, date);
    if (!cal) return NSMakeRange(NSNotFound, 0);
    if (smaller == NSCalendarUnitQuarter) return NSMakeRange(1, 4);
    if (smaller == NSCalendarUnitNanosecond) return NSMakeRange(0, 1000000000);
    UCalendarDateFields f = field(smaller);
    if (f == UCAL_FIELD_COUNT) return NSMakeRange(NSNotFound, 0);
    UErrorCode err = U_ZERO_ERROR;
    int32_t lo = ucal_getLimit(cal.get(), f, UCAL_ACTUAL_MINIMUM, &err);
    int32_t hi = ucal_getLimit(cal.get(), f, UCAL_ACTUAL_MAXIMUM, &err);
    if (U_FAILURE(err)) return NSMakeRange(NSNotFound, 0);
    if (smaller == NSCalendarUnitMonth) { ++lo; ++hi; }
    return NSMakeRange((NSUInteger)lo, (NSUInteger)(hi - lo + 1));
}
- (BOOL)isDate:(NSDate *)d1 inSameDayAsDate:(NSDate *)d2 {
    if (!d1 || !d2) return NO;
    return [[self startOfDayForDate:d1] isEqualToDate:[self startOfDayForDate:d2]];
}
- (BOOL)isDateInToday:(NSDate *)date { return [self isDate:date inSameDayAsDate:[NSDate date]]; }
- (BOOL)isDateInYesterday:(NSDate *)date {
    NSDate *y = [self dateByAddingUnit:NSCalendarUnitDay value:-1 toDate:[NSDate date] options:0];
    return [self isDate:date inSameDayAsDate:y];
}
- (BOOL)isDateInTomorrow:(NSDate *)date {
    NSDate *t = [self dateByAddingUnit:NSCalendarUnitDay value:1 toDate:[NSDate date] options:0];
    return [self isDate:date inSameDayAsDate:t];
}
- (BOOL)isDateInWeekend:(NSDate *)date {
    NSInteger wd = [self component:NSCalendarUnitWeekday fromDate:date];
    return wd == 1 || wd == 7;
}
- (id)copyWithZone:(NSZone *)zone {
    NSCalendar *copy=[[[self class] alloc] initWithCalendarIdentifier:_identifier];
    copy.locale=_locale;copy.timeZone=_timeZone;
    if (_hasFirstWeekdayOverride) copy.firstWeekday=_firstWeekday;
    if (_hasMinimumDaysOverride) copy.minimumDaysInFirstWeek=_minimumDays;
    return copy;
}
- (void)dealloc { [_identifier release];[_locale release];[_timeZone release];[super dealloc]; }
@end
