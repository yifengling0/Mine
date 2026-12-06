/* SPDX-License-Identifier: MIT */
#import "FoundationPrivate.h"
#import <Foundation/NSLocale.h>
#import <Foundation/NSCoder.h>
#import <Foundation/NSCalendar.h>
#import <Foundation/NSCharacterSet.h>
#import <Foundation/NSNumber.h>
#include <stdbool.h>
#include <string.h>
#include <unicode/uloc.h>
#include <unicode/unum.h>
#include <unicode/ucal.h>
#include <unicode/ulocdata.h>
#include <unicode/uset.h>
#include <unicode/uenum.h>
NSString *const NSCurrentLocaleDidChangeNotification = @"kCFLocaleCurrentLocaleDidChangeNotification";
NSString *const NSLocaleIdentifier = @"kCFLocaleIdentifierKey",
                *const NSLocaleLanguageCode = @"kCFLocaleLanguageCodeKey",
                *const NSLocaleCountryCode = @"kCFLocaleCountryCodeKey",
                *const NSLocaleScriptCode = @"kCFLocaleScriptCodeKey",
                *const NSLocaleVariantCode = @"kCFLocaleVariantCodeKey",
                *const NSLocaleDecimalSeparator = @"kCFLocaleDecimalSeparatorKey",
                *const NSLocaleGroupingSeparator = @"kCFLocaleGroupingSeparatorKey",
                *const NSLocaleCurrencySymbol = @"kCFLocaleCurrencySymbolKey",
                *const NSLocaleCurrencyCode = @"currency";
NSString *const NSLocaleCalendarIdentifier=@"calendar", *const NSLocaleMeasurementSystem=@"kCFLocaleMeasurementSystemKey",
    *const NSLocaleQuotationBeginDelimiterKey=@"kCFLocaleQuotationBeginDelimiterKey",
    *const NSLocaleQuotationEndDelimiterKey=@"kCFLocaleQuotationEndDelimiterKey",
    *const NSLocaleAlternateQuotationBeginDelimiterKey=@"kCFLocaleAlternateQuotationBeginDelimiterKey",
    *const NSLocaleAlternateQuotationEndDelimiterKey=@"kCFLocaleAlternateQuotationEndDelimiterKey";
NSString *const NSLocaleCalendar=@"kCFLocaleCalendarKey";
NSString *const NSLocaleCollationIdentifier=@"collation";
NSString *const NSLocaleCollatorIdentifier=@"kCFLocaleCollatorIdentifierKey";
NSString *const NSLocaleExemplarCharacterSet=@"kCFLocaleExemplarCharacterSetKey";
NSString *const NSLocaleUsesMetricSystem=@"kCFLocaleUsesMetricSystemKey";
typedef int32_t (*LocaleField)(const char *, char *, int32_t, UErrorCode *);
static NSString *field(NSString *identifier, LocaleField get) {
    UErrorCode status = U_ZERO_ERROR;
    char local[ULOC_FULLNAME_CAPACITY];
    int32_t n = get(identifier.UTF8String, local, sizeof(local), &status);
    if (status == U_BUFFER_OVERFLOW_ERROR && n >= 0 && n < INT32_MAX) {
        char *bytes = mineAlloc((NSUInteger)n + 1, 1);
        status = U_ZERO_ERROR;
        n = get(identifier.UTF8String, bytes, n + 1, &status);
        NSString *answer = U_SUCCESS(status) && n > 0
            ? [[[NSString alloc] initWithBytes:bytes length:n encoding:NSUTF8StringEncoding] autorelease] : nil;
        free(bytes);
        return answer;
    }
    return U_SUCCESS(status) && n > 0
        ? [[[NSString alloc] initWithBytes:local length:n encoding:NSUTF8StringEncoding] autorelease] : nil;
}
static int32_t collationKeyword(const char *locale, char *value, int32_t size, UErrorCode *error) {
    return uloc_getKeywordValue(locale, "collation", value, size, error);
}
static int32_t regionKeyword(const char *locale, char *value, int32_t size, UErrorCode *error) {
    return uloc_getKeywordValue(locale, "rg", value, size, error);
}
static int32_t calendarKeyword(const char *locale, char *value, int32_t size, UErrorCode *error) {
    return uloc_getKeywordValue(locale, "calendar", value, size, error);
}
static int32_t languageTag(const char *locale, char *value, int32_t size, UErrorCode *error) {
    return uloc_toLanguageTag(locale, value, size, false, error);
}
static NSCharacterSet *exemplars(const char *locale) {
    UErrorCode error = U_ZERO_ERROR;
    ULocaleData *data = ulocdata_open(locale, &error);
    if (!data) return nil;
    USet *set = ulocdata_getExemplarSet(data, NULL, USET_ADD_CASE_MAPPINGS, ULOCDATA_ES_STANDARD, &error);
    ulocdata_close(data);
    if (!set) return nil;
    if (error == U_USING_DEFAULT_WARNING) uset_clear(set);
    NSMutableCharacterSet *characters = [[NSMutableCharacterSet alloc] init];
    for (int32_t i = 0, count = uset_getItemCount(set); i < count && U_SUCCESS(error); ++i) {
        UChar32 first, last;
        UChar local[32], *text = local;
        int32_t n = uset_getItem(set, i, &first, &last, local, 32, &error);
        if (error == U_BUFFER_OVERFLOW_ERROR && n >= 0 && n < INT32_MAX) {
            text = mineAlloc((NSUInteger)n + 1, sizeof(UChar));
            error = U_ZERO_ERROR;
            n = uset_getItem(set, i, &first, &last, text, n + 1, &error);
        }
        if (U_SUCCESS(error)) {
            if (n) [characters addCharactersInString:[NSString stringWithCharacters:text length:n]];
            else [characters addCharactersInRange:NSMakeRange((NSUInteger)first, (NSUInteger)(last - first + 1))];
        }
        if (text != local) free(text);
    }
    uset_close(set);
    NSCharacterSet *result = U_SUCCESS(error) ? [characters copy] : nil;
    [characters release];
    return [result autorelease];
}
@implementation NSLocale {
    NSMutableDictionary *_cachedValues;
    NSArray *_languageTags;
}
+ (BOOL)supportsSecureCoding {
    return YES;
}
- (instancetype)initWithCoder:(NSCoder *)coder {
    if (!coder.allowsKeyedCoding)
        mineRaise(NSInvalidUnarchiveOperationException, @"Locales require keyed coding");
    NSString *identifier = [coder decodeObjectOfClass:NSString.class forKey:@"NS.identifier"];
    if (![identifier isKindOfClass:NSString.class])
        mineRaise(NSInvalidUnarchiveOperationException, @"Invalid archived locale identifier");
    return [self initWithLocaleIdentifier:identifier];
}
+ (NSLocaleLanguageDirection)characterDirectionForLanguage:(NSString *)language {
    if(!language.length)return NSLocaleLanguageDirectionUnknown;
    UErrorCode status=U_ZERO_ERROR;
    ULayoutType direction=uloc_getCharacterOrientation(language.UTF8String,&status);
    if(U_FAILURE(status) || status==U_USING_DEFAULT_WARNING)return NSLocaleLanguageDirectionUnknown;
    switch(direction){
        case ULOC_LAYOUT_LTR:return NSLocaleLanguageDirectionLeftToRight;
        case ULOC_LAYOUT_RTL:return NSLocaleLanguageDirectionRightToLeft;
        case ULOC_LAYOUT_TTB:return NSLocaleLanguageDirectionTopToBottom;
        case ULOC_LAYOUT_BTT:return NSLocaleLanguageDirectionBottomToTop;
        default:return NSLocaleLanguageDirectionUnknown;
    }
}
@synthesize localeIdentifier = _localeIdentifier;
+ (instancetype)localeWithLocaleIdentifier:(NSString *)s {
    return [[[self alloc] initWithLocaleIdentifier:s] autorelease];
}
- (instancetype)initWithLocaleIdentifier:(NSString *)s {
    if (!s) {
        [self release];
        mineRaise(NSInvalidArgumentException, @"Missing locale identifier");
    }
    if ((self = [super init]))
        _localeIdentifier = [([NSLocale canonicalLocaleIdentifierFromString:s] ?: s) copy];
    return self;
}
+ (NSLocale *)currentLocale {
    static NSLocale *cached;
    static NSString *source;
    if (self != NSLocale.class)
        return [self localeWithLocaleIdentifier:[NSString stringWithUTF8String:uloc_getDefault()]];
    @synchronized(self) {
        const char *identifier = uloc_getDefault();
        if (!cached || strcmp(identifier, source.UTF8String)) {
            NSString *nextSource = [[NSString alloc] initWithUTF8String:identifier];
            NSLocale *next = [[self alloc] initWithLocaleIdentifier:nextSource];
            [source release];
            [cached release];
            source = nextSource;
            cached = next;
        }
        return [[cached retain] autorelease];
    }
}
+ (NSLocale *)systemLocale {
    return [self localeWithLocaleIdentifier:@""];
}
+ (NSLocale *)autoupdatingCurrentLocale {
    return self.currentLocale;
}
+ (NSArray *)availableLocaleIdentifiers {
    NSMutableArray *items = [NSMutableArray array];
    for (int32_t i = 0; i < uloc_countAvailable(); i++)
        [items addObject:[NSString stringWithUTF8String:uloc_getAvailable(i)]];
    return [[items copy] autorelease];
}
+ (NSArray *)preferredLanguages {
    NSLocale *locale = self.currentLocale;
    @synchronized(locale) {
        if (!locale->_languageTags) {
            NSString *identifier = locale.localeIdentifier;
            char tag[ULOC_FULLNAME_CAPACITY];
            UErrorCode error = U_ZERO_ERROR;
            uloc_toLanguageTag(identifier.UTF8String, tag, sizeof(tag), false, &error);
            NSString *language = U_SUCCESS(error) ? [NSString stringWithUTF8String:tag] : identifier;
            locale->_languageTags = [@[ language ] retain];
        }
        return [[locale->_languageTags retain] autorelease];
    }
}
+ (NSString *)canonicalLocaleIdentifierFromString:(NSString *)s {
    return s.length ? field(s, uloc_canonicalize) : s;
}
+ (NSString *)canonicalLanguageIdentifierFromString:(NSString *)s {
    return s.length ? field([self canonicalLocaleIdentifierFromString:s] ?: s, languageTag) : s;
}
+ (NSString *)mineLanguageIdentifier:(NSString *)identifier maximize:(BOOL)maximize {
    if (!identifier.length) return identifier;
    NSString *expanded = field(identifier, maximize ? uloc_addLikelySubtags : uloc_minimizeSubtags);
    return field(expanded ?: identifier, languageTag) ?: identifier;
}
+ (NSString *)localeIdentifierFromComponents:(NSDictionary<NSString *, NSString *> *)components {
    if (![components isKindOfClass:NSDictionary.class])
        mineRaise(NSInvalidArgumentException, @"Locale identifier requires a dictionary of components");
    NSArray *baseKeys = @[NSLocaleLanguageCode, NSLocaleScriptCode, NSLocaleCountryCode, NSLocaleVariantCode];
    NSMutableString *identifier = [NSMutableString string];
    NSString *language = components[NSLocaleLanguageCode], *script = components[NSLocaleScriptCode];
    NSString *country = components[NSLocaleCountryCode], *variant = components[NSLocaleVariantCode];
    for (NSString *key in baseKeys) {
        if (!components[key] || [components[key] isKindOfClass:NSString.class]) continue;
        mineRaise(NSInvalidArgumentException, @"Locale components must be strings");
    }
    if (language.length) [identifier appendString:language];
    if (script.length) [identifier appendFormat:@"_%@", script];
    if (country.length || variant.length) [identifier appendFormat:@"_%@", country ?: @""];
    if (variant.length) [identifier appendFormat:@"_%@", variant];

    NSMutableArray *keywords = [NSMutableArray array];
    NSCharacterSet *separators = [NSCharacterSet characterSetWithCharactersInString:@"@;="];
    for (id key in components) {
        if (![key isKindOfClass:NSString.class] || [baseKeys containsObject:key] ||
            [key hasPrefix:@"kCFLocale"]) continue;
        NSString *value = components[key];
        if (![value isKindOfClass:NSString.class] || !value.length ||
            [key rangeOfCharacterFromSet:separators].location != NSNotFound ||
            [value rangeOfCharacterFromSet:separators].location != NSNotFound)
            continue;
        [keywords addObject:[NSString stringWithFormat:@"%@=%@", key, value]];
    }
    if (keywords.count)
        [identifier appendFormat:@"@%@", [[keywords sortedArrayUsingSelector:@selector(compare:)] componentsJoinedByString:@";"]];
    return [self canonicalLocaleIdentifierFromString:identifier] ?: [[identifier copy] autorelease];
}
+ (NSDictionary *)componentsFromLocaleIdentifier:(NSString *)identifier {
    if (![identifier isKindOfClass:NSString.class])
        mineRaise(NSInvalidArgumentException, @"Locale components require a locale identifier");
    NSString *canonical = [self canonicalLocaleIdentifierFromString:identifier] ?: identifier;
    NSMutableDictionary *components = [NSMutableDictionary dictionary];
    NSString *keys[] = { NSLocaleLanguageCode, NSLocaleScriptCode,
                        NSLocaleCountryCode, NSLocaleVariantCode };
    LocaleField getters[] = { uloc_getLanguage, uloc_getScript, uloc_getCountry, uloc_getVariant };
    for (NSUInteger i = 0; i < sizeof(keys) / sizeof(*keys); ++i) {
        NSString *value = field(canonical, getters[i]);
        if (value) components[keys[i]] = value;
    }
    UErrorCode error = U_ZERO_ERROR;
    UEnumeration *keywords = uloc_openKeywords(canonical.UTF8String, &error);
    if (keywords) {
        @try {
            const char *keyword;
            while (U_SUCCESS(error) && (keyword = uenum_next(keywords, NULL, &error))) {
                char local[ULOC_FULLNAME_CAPACITY], *bytes = local;
                UErrorCode status = U_ZERO_ERROR;
                int32_t length = uloc_getKeywordValue(canonical.UTF8String, keyword,
                                                      local, sizeof(local), &status);
                if (status == U_BUFFER_OVERFLOW_ERROR && length >= 0 && length < INT32_MAX) {
                    bytes = mineAlloc((NSUInteger)length + 1, 1);
                    status = U_ZERO_ERROR;
                    length = uloc_getKeywordValue(canonical.UTF8String, keyword,
                                                  bytes, length + 1, &status);
                }
                @try {
                    if (U_SUCCESS(status) && length > 0) {
                        NSString *key = !strcmp(keyword, "calendar") ? NSLocaleCalendarIdentifier
                            : [NSString stringWithUTF8String:keyword];
                        NSString *value = [[[NSString alloc] initWithBytes:bytes length:length
                                                                 encoding:NSUTF8StringEncoding] autorelease];
                        if (value) components[key] = value;
                    }
                } @finally { if (bytes != local) free(bytes); }
            }
        } @finally { uenum_close(keywords); }
    }
    return [[components copy] autorelease];
}
- (NSString *)languageCode {
    return field(_localeIdentifier, uloc_getLanguage);
}
- (NSString *)mineRegionOverride { return field(_localeIdentifier, regionKeyword); }
- (NSString *)countryCode {
    return field(_localeIdentifier, uloc_getCountry);
}
- (id)objectForKey:(NSString *)key {
    if(!key)return nil;
    // Locale is immutable. Cache computed values so the toll-free CF Get API lends stable values.
    @synchronized(self) {
        id value=[_cachedValues objectForKey:key];
        if(!value) {
            value=[self mineValueForKey:key];
            if(value) {
                if(!_cachedValues)_cachedValues=[[NSMutableDictionary alloc] init];
                [_cachedValues setObject:value forKey:key];
            }
        }
        return value;
    }
}
- (id)mineValueForKey:(NSString *)key {
    if ([key isEqual:NSLocaleIdentifier])
        return _localeIdentifier;
    if ([key isEqual:NSLocaleLanguageCode])
        return self.languageCode;
    if ([key isEqual:NSLocaleCountryCode])
        return self.countryCode;
    if ([key isEqual:NSLocaleScriptCode])
        return field(_localeIdentifier, uloc_getScript);
    if ([key isEqual:NSLocaleVariantCode])
        return field(_localeIdentifier, uloc_getVariant);
    UErrorCode localeError=U_ZERO_ERROR;
    if ([key isEqual:NSLocaleCollationIdentifier]) return field(_localeIdentifier, collationKeyword);
    if ([key isEqual:NSLocaleCollatorIdentifier]) return _localeIdentifier;
    if ([key isEqual:NSLocaleExemplarCharacterSet]) return exemplars(_localeIdentifier.UTF8String);
    if ([key isEqual:NSLocaleCalendar]) {
        NSString *identifier = [self objectForKey:NSLocaleCalendarIdentifier];
        NSCalendar *calendar = [NSCalendar calendarWithIdentifier:identifier];
        // The cached calendar owns an equivalent locale so it cannot retain this cache.
        calendar.locale = [NSLocale localeWithLocaleIdentifier:_localeIdentifier];
        return calendar;
    }
    if([key isEqual:NSLocaleCalendarIdentifier]) {
        NSString *selected = field(_localeIdentifier, calendarKeyword);
        if (selected) return [NSCalendar calendarWithIdentifier:selected].calendarIdentifier;
        UCalendar *calendar=ucal_open(NULL,0,_localeIdentifier.UTF8String,UCAL_DEFAULT,&localeError);
        const char *type=calendar ? ucal_getType(calendar,&localeError) : NULL;
        NSString *result=type && U_SUCCESS(localeError) ? [NSString stringWithUTF8String:type] : nil;
        if(calendar)ucal_close(calendar);return result;
    }
    if([key isEqual:NSLocaleMeasurementSystem] || [key isEqual:NSLocaleUsesMetricSystem]) {
        UMeasurementSystem system=ulocdata_getMeasurementSystem(_localeIdentifier.UTF8String,&localeError);
        if(U_FAILURE(localeError))return nil;
        if ([key isEqual:NSLocaleUsesMetricSystem]) return [NSNumber numberWithBool:system != UMS_US];
        if([self.countryCode isEqual:@"GB"])return @"U.K.";
        return system==UMS_US ? @"U.S." : system==UMS_SI ? @"Metric" : nil;
    }
    ULocaleDataDelimiterType delimiter;
    BOOL quotation=YES;
    if([key isEqual:NSLocaleQuotationBeginDelimiterKey])delimiter=ULOCDATA_QUOTATION_START;
    else if([key isEqual:NSLocaleQuotationEndDelimiterKey])delimiter=ULOCDATA_QUOTATION_END;
    else if([key isEqual:NSLocaleAlternateQuotationBeginDelimiterKey])delimiter=ULOCDATA_ALT_QUOTATION_START;
    else if([key isEqual:NSLocaleAlternateQuotationEndDelimiterKey])delimiter=ULOCDATA_ALT_QUOTATION_END;
    else quotation=NO;
    if(quotation) {
        ULocaleData *data=ulocdata_open(_localeIdentifier.UTF8String,&localeError);
        if(!data || U_FAILURE(localeError)){if(data)ulocdata_close(data);return nil;}
        UChar small[32];int32_t count=ulocdata_getDelimiter(data,delimiter,small,32,&localeError);
        NSString *result=nil;
        if(localeError==U_BUFFER_OVERFLOW_ERROR && count>=0 && count<INT32_MAX) {
            UChar *large=mineAlloc((NSUInteger)count+1,sizeof(UChar));localeError=U_ZERO_ERROR;
            count=ulocdata_getDelimiter(data,delimiter,large,count+1,&localeError);
            if(U_SUCCESS(localeError))result=[NSString stringWithCharacters:large length:count];free(large);
        } else if(U_SUCCESS(localeError))result=[NSString stringWithCharacters:small length:count];
        ulocdata_close(data);return result;
    }
    UNumberFormatSymbol symbol;
    if ([key isEqual:NSLocaleDecimalSeparator])
        symbol = UNUM_DECIMAL_SEPARATOR_SYMBOL;
    else if ([key isEqual:NSLocaleGroupingSeparator])
        symbol = UNUM_GROUPING_SEPARATOR_SYMBOL;
    else if ([key isEqual:NSLocaleCurrencySymbol])
        symbol = UNUM_CURRENCY_SYMBOL;
    else if ([key isEqual:NSLocaleCurrencyCode])
        symbol = UNUM_INTL_CURRENCY_SYMBOL;
    else
        return nil;
    UErrorCode error = U_ZERO_ERROR;
    UNumberFormatStyle style = symbol == UNUM_CURRENCY_SYMBOL || symbol == UNUM_INTL_CURRENCY_SYMBOL
        ? UNUM_CURRENCY : UNUM_DECIMAL;
    UNumberFormat *f = unum_open(style, NULL, 0, _localeIdentifier.UTF8String, NULL, &error);
    if (!f)
        return nil;
    UChar buf[64];
    int n = unum_getSymbol(f, symbol, buf, 64, &error);
    unum_close(f);
    return U_SUCCESS(error) ? [NSString stringWithCharacters:buf length:n] : nil;
}
- (NSString *)displayNameForKey:(NSString *)key value:(id)value {
    if (![value isKindOfClass:[NSString class]]) return nil;
    NSString *identifier = value;
    int32_t (*display)(const char *, const char *, UChar *, int32_t, UErrorCode *);
    if ([key isEqual:NSLocaleCountryCode]) {
        identifier = [@"und_" stringByAppendingString:value];
        display = uloc_getDisplayCountry;
    } else if ([key isEqual:NSLocaleScriptCode]) {
        if ([value length] != 4) return nil;
        identifier = [@"und_" stringByAppendingString:value];
        display = uloc_getDisplayScript;
    } else if ([key isEqual:NSLocaleVariantCode]) {
        identifier = [@"und__" stringByAppendingString:value];
        display = uloc_getDisplayVariant;
    } else if ([key isEqual:NSLocaleLanguageCode]) {
        display = uloc_getDisplayLanguage;
    } else if ([key isEqual:NSLocaleIdentifier]) {
        display = uloc_getDisplayName;
    } else {
        return nil;
    }
    const char *locale = _localeIdentifier.UTF8String;
    const char *input = identifier.UTF8String;
    UErrorCode error = U_ZERO_ERROR;
    UChar buffer[128];
    int32_t length = display(input, locale, buffer, sizeof(buffer) / sizeof(*buffer), &error);
    if (error == U_BUFFER_OVERFLOW_ERROR && length > 0 && length < INT32_MAX) {
        UChar *storage = mineAlloc((NSUInteger)length + 1, sizeof(*storage));
        error = U_ZERO_ERROR;
        length = display(input, locale, storage, length + 1, &error);
        NSString *name = U_SUCCESS(error) ? [NSString stringWithCharacters:storage length:length] : nil;
        free(storage);
        return name;
    }
    return U_SUCCESS(error) ? [NSString stringWithCharacters:buffer length:length] : nil;
}
- (id)copyWithZone:(NSZone *)zone {
    return [self retain];
}
- (BOOL)isEqual:(id)o {
    return [o isKindOfClass:[NSLocale class]] && [_localeIdentifier isEqual:[o localeIdentifier]];
}
- (NSUInteger)hash {
    return _localeIdentifier.hash;
}
- (void)dealloc {
    [_localeIdentifier release];
    [_cachedValues release];
    [_languageTags release];
    [super dealloc];
}
@end
