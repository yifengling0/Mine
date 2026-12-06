/* SPDX-License-Identifier: MIT */
#pragma once
#import <Foundation/NSDate.h>
#import <Foundation/NSLocale.h>
#import <Foundation/NSTimeZone.h>
typedef NSString *NSCalendarIdentifier;
@class NSDateComponents;
FOUNDATION_EXPORT NSCalendarIdentifier const NSCalendarIdentifierGregorian, NSCalendarIdentifierISO8601;
FOUNDATION_EXPORT NSCalendarIdentifier const NSCalendarIdentifierBuddhist;
FOUNDATION_EXPORT NSCalendarIdentifier const NSCalendarIdentifierChinese;
FOUNDATION_EXPORT NSCalendarIdentifier const NSCalendarIdentifierCoptic;
FOUNDATION_EXPORT NSCalendarIdentifier const NSCalendarIdentifierEthiopicAmeteAlem;
FOUNDATION_EXPORT NSCalendarIdentifier const NSCalendarIdentifierEthiopicAmeteMihret;
FOUNDATION_EXPORT NSCalendarIdentifier const NSCalendarIdentifierHebrew;
FOUNDATION_EXPORT NSCalendarIdentifier const NSCalendarIdentifierIndian;
FOUNDATION_EXPORT NSCalendarIdentifier const NSCalendarIdentifierIslamic;
FOUNDATION_EXPORT NSCalendarIdentifier const NSCalendarIdentifierIslamicCivil;
FOUNDATION_EXPORT NSCalendarIdentifier const NSCalendarIdentifierJapanese;
FOUNDATION_EXPORT NSCalendarIdentifier const NSCalendarIdentifierPersian;
FOUNDATION_EXPORT NSCalendarIdentifier const NSCalendarIdentifierRepublicOfChina;
FOUNDATION_EXPORT NSString *const NSGregorianCalendar;
FOUNDATION_EXPORT NSString *const NSChineseCalendar;
FOUNDATION_EXPORT NSString *const NSCalendarDayChangedNotification, *const NSSystemClockDidChangeNotification;
typedef NSUInteger NSCalendarUnit;
enum { NSCalendarUnitEra=1<<1, NSCalendarUnitYear=1<<2, NSCalendarUnitMonth=1<<3,
       NSCalendarUnitDay=1<<4, NSCalendarUnitHour=1<<5, NSCalendarUnitMinute=1<<6,
       NSCalendarUnitSecond=1<<7, NSCalendarUnitWeekday=1<<9, NSCalendarUnitWeekdayOrdinal=1<<10,
       NSCalendarUnitQuarter=1<<11, NSCalendarUnitWeekOfMonth=1<<12, NSCalendarUnitWeekOfYear=1<<13,
       NSCalendarUnitYearForWeekOfYear=1<<14, NSCalendarUnitNanosecond=1<<15,
       NSCalendarUnitCalendar=1<<20, NSCalendarUnitTimeZone=1<<21 };
enum { NSEraCalendarUnit=NSCalendarUnitEra, NSYearCalendarUnit=NSCalendarUnitYear,
       NSMonthCalendarUnit=NSCalendarUnitMonth, NSDayCalendarUnit=NSCalendarUnitDay,
       NSHourCalendarUnit=NSCalendarUnitHour, NSMinuteCalendarUnit=NSCalendarUnitMinute,
       NSSecondCalendarUnit=NSCalendarUnitSecond, NSWeekCalendarUnit=1<<8,
       NSWeekdayCalendarUnit=NSCalendarUnitWeekday, NSWeekdayOrdinalCalendarUnit=NSCalendarUnitWeekdayOrdinal };
@interface NSCalendar : NSObject <NSCopying>
+ (NSCalendar *)calendarWithIdentifier:(NSCalendarIdentifier)identifier;
+ (NSCalendar *)currentCalendar __attribute__((swift_name("mineCurrent()")));
- (instancetype)initWithCalendarIdentifier:(NSCalendarIdentifier)identifier __attribute__((swift_name("init(identifier:)")));
@property(readonly,copy) NSCalendarIdentifier calendarIdentifier;
@property(nonatomic,copy) NSLocale *locale;
@property(nonatomic,copy) NSTimeZone *timeZone;
@property(nonatomic) NSUInteger firstWeekday, minimumDaysInFirstWeek;
- (NSDate *)startOfDayForDate:(NSDate *)date __attribute__((swift_name("startOfDay(for:)")));
- (NSDate *)dateByAddingUnit:(NSCalendarUnit)unit value:(NSInteger)value toDate:(NSDate *)date options:(NSUInteger)options
    __attribute__((swift_name("date(byAdding:value:to:options:)")));
- (NSDate *)dateBySettingUnit:(NSCalendarUnit)unit value:(NSInteger)value ofDate:(NSDate *)date
    __attribute__((swift_name("date(bySetting:value:of:)")));
- (NSInteger)component:(NSCalendarUnit)unit fromDate:(NSDate *)date __attribute__((swift_name("component(_:from:)")));
- (NSDateComponents *)components:(NSCalendarUnit)units fromDate:(NSDate *)date __attribute__((swift_name("components(_:from:)")));
- (NSDateComponents *)components:(NSCalendarUnit)units fromDate:(NSDate *)start toDate:(NSDate *)end options:(NSUInteger)options
    __attribute__((swift_name("components(_:from:to:options:)")));
- (NSDate *)dateFromComponents:(NSDateComponents *)components __attribute__((swift_name("date(from:)")));
- (NSDate *)dateByAddingComponents:(NSDateComponents *)components toDate:(NSDate *)date options:(NSUInteger)options
    __attribute__((swift_name("date(byAdding:to:options:)")));
- (NSUInteger)ordinalityOfUnit:(NSCalendarUnit)smaller inUnit:(NSCalendarUnit)larger forDate:(NSDate *)date;
@end
#import <Foundation/NSDateComponents.h>
