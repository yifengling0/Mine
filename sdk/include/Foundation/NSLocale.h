/* SPDX-License-Identifier: MIT */
#pragma once
#import <Foundation/NSArray.h>
#import <Foundation/NSDictionary.h>
#import <Foundation/NSString.h>
typedef NSUInteger NSLocaleLanguageDirection;
enum { NSLocaleLanguageDirectionUnknown,NSLocaleLanguageDirectionLeftToRight,NSLocaleLanguageDirectionRightToLeft,
    NSLocaleLanguageDirectionTopToBottom,NSLocaleLanguageDirectionBottomToTop };
FOUNDATION_EXPORT NSString *const NSCurrentLocaleDidChangeNotification;
FOUNDATION_EXPORT NSString *const NSLocaleIdentifier,
    *const NSLocaleLanguageCode, *const NSLocaleCountryCode,
                                     *const NSLocaleScriptCode,
                                         *const NSLocaleVariantCode,
                                             *const NSLocaleDecimalSeparator,
                                                 *const NSLocaleGroupingSeparator,
                                                     *const NSLocaleCurrencySymbol,
                                                         *const NSLocaleCurrencyCode;
FOUNDATION_EXPORT NSString *const NSLocaleCalendarIdentifier, *const NSLocaleMeasurementSystem,
    *const NSLocaleQuotationBeginDelimiterKey, *const NSLocaleQuotationEndDelimiterKey,
    *const NSLocaleAlternateQuotationBeginDelimiterKey, *const NSLocaleAlternateQuotationEndDelimiterKey;
FOUNDATION_EXPORT NSString *const NSLocaleCalendar, *const NSLocaleCollationIdentifier,
    *const NSLocaleCollatorIdentifier, *const NSLocaleExemplarCharacterSet, *const NSLocaleUsesMetricSystem;
@class NSCoder;
@interface NSLocale : NSObject <NSCopying>
+ (BOOL)supportsSecureCoding;
- (instancetype)initWithCoder:(NSCoder *)coder;
+ (NSLocaleLanguageDirection)characterDirectionForLanguage:(NSString *)language;
+ (instancetype)localeWithLocaleIdentifier:(NSString *)identifier;
- (instancetype)initWithLocaleIdentifier:(NSString *)identifier;
+ (NSLocale *)currentLocale;
+ (NSLocale *)systemLocale;
+ (NSLocale *)autoupdatingCurrentLocale;
+ (NSArray<NSString *> *)availableLocaleIdentifiers;
+ (NSArray<NSString *> *)preferredLanguages;
+ (NSString *)canonicalLocaleIdentifierFromString:(NSString *)string;
+ (NSString *)canonicalLanguageIdentifierFromString:(NSString *)string;
+ (NSDictionary<NSString *, NSString *> *)componentsFromLocaleIdentifier:(NSString *)string;
+ (NSString *)localeIdentifierFromComponents:(NSDictionary<NSString *, NSString *> *)components;
@property(readonly, copy) NSString *localeIdentifier, *languageCode, *countryCode;
- (NSString * _Nullable)mineRegionOverride __attribute__((swift_name("mineRegionOverride()")));
+ (NSString * _Nonnull)mineLanguageIdentifier:(NSString * _Nonnull)identifier maximize:(BOOL)maximize
    __attribute__((swift_name("mineLanguageIdentifier(_:maximize:)")));
- (id)objectForKey:(NSString *)key;
- (NSString *)displayNameForKey:(NSString *)key value:(id)value;
@end
