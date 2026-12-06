/* SPDX-License-Identifier: MIT */
#pragma once
#import <Foundation/NSDate.h>
#import <Foundation/NSDictionary.h>
#import <Foundation/NSString.h>
FOUNDATION_EXPORT NSString *const NSSystemTimeZoneDidChangeNotification;
@class NSLocale;
typedef NS_ENUM(NSInteger, NSTimeZoneNameStyle) {
    NSTimeZoneNameStyleStandard = 0,
    NSTimeZoneNameStyleShortStandard = 1,
    NSTimeZoneNameStyleDaylightSaving = 2,
    NSTimeZoneNameStyleShortDaylightSaving = 3,
    NSTimeZoneNameStyleGeneric = 4,
    NSTimeZoneNameStyleShortGeneric = 5
};
@interface NSTimeZone : NSObject <NSCopying>
+ (NSTimeZone *)systemTimeZone;
+ (NSTimeZone *)localTimeZone;
+ (NSTimeZone *)defaultTimeZone;
+ (void)setDefaultTimeZone:(NSTimeZone *)zone;
+ (void)resetSystemTimeZone;
+ (NSTimeZone *)timeZoneWithName:(NSString *)name;
- (instancetype)initWithName:(NSString *)name;
+ (NSTimeZone *)timeZoneForSecondsFromGMT:(NSInteger)seconds;
+ (NSTimeZone *)timeZoneWithAbbreviation:(NSString *)abbreviation;
+ (NSArray<NSString *> *)knownTimeZoneNames;
+ (NSDictionary *)abbreviationDictionary;
+ (NSString *)timeZoneDataVersion;
@property(readonly, copy) NSString *name, *abbreviation;
@property(readonly) NSInteger secondsFromGMT;
@property(readonly, getter=isDaylightSavingTime) BOOL daylightSavingTime;
@property(readonly) NSTimeInterval daylightSavingTimeOffset;
@property(readonly, copy) NSDate *nextDaylightSavingTimeTransition;
- (NSInteger)secondsFromGMTForDate:(NSDate *)date;
- (NSString *)abbreviationForDate:(NSDate *)date;
- (BOOL)isDaylightSavingTimeForDate:(NSDate *)date;
- (NSTimeInterval)daylightSavingTimeOffsetForDate:(NSDate *)date;
- (NSDate *)nextDaylightSavingTimeTransitionAfterDate:(NSDate *)date;
- (NSString *)localizedName:(NSTimeZoneNameStyle)style locale:(NSLocale *)locale;
- (BOOL)isEqualToTimeZone:(NSTimeZone *)other;
@end
