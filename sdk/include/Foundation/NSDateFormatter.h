/* SPDX-License-Identifier: MIT */
#pragma once
#import <Foundation/NSFormatter.h>
#import <Foundation/NSLocale.h>
#import <Foundation/NSTimeZone.h>
@class NSCalendar;
typedef NSUInteger NSDateFormatterStyle;
enum {
    NSDateFormatterNoStyle = 0,
    NSDateFormatterShortStyle = 1,
    NSDateFormatterMediumStyle = 2,
    NSDateFormatterLongStyle = 3,
    NSDateFormatterFullStyle = 4
};
@interface NSDateFormatter : NSFormatter
@property(nonatomic, copy) NSLocale *locale;
@property(nonatomic, copy) NSTimeZone *timeZone;
@property(nonatomic, copy) NSCalendar *calendar;
@property(nonatomic, copy) NSString *dateFormat;
@property(nonatomic) NSDateFormatterStyle dateStyle, timeStyle;
@property(nonatomic, getter=isLenient) BOOL lenient;
@property(nonatomic, copy) NSString *AMSymbol, *PMSymbol;
@property(nonatomic, copy) NSArray *monthSymbols, *shortMonthSymbols, *veryShortMonthSymbols;
@property(nonatomic, copy) NSArray *standaloneMonthSymbols, *shortStandaloneMonthSymbols, *veryShortStandaloneMonthSymbols;
@property(nonatomic, copy) NSArray *weekdaySymbols, *shortWeekdaySymbols, *veryShortWeekdaySymbols;
@property(nonatomic, copy) NSArray *standaloneWeekdaySymbols, *shortStandaloneWeekdaySymbols, *veryShortStandaloneWeekdaySymbols;
+ (NSString *)dateFormatFromTemplate:(NSString *)format
                             options:(NSUInteger)options
                              locale:(NSLocale *)locale;
- (void)setLocalizedDateFormatFromTemplate:(NSString *)templateString;
- (NSString *)stringFromDate:(NSDate *)date;
- (NSDate *)dateFromString:(NSString *)string;
+ (NSString *)localizedStringFromDate:(NSDate *)date
                            dateStyle:(NSDateFormatterStyle)dateStyle
                            timeStyle:(NSDateFormatterStyle)timeStyle;
@end
