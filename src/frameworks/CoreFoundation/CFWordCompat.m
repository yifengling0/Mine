/* SPDX-License-Identifier: MIT -- CoreFoundation compatibility additions for Office 16.55. */
#import <Foundation/Foundation.h>
#import <CoreFoundation/CoreFoundation.h>
#include <objc/runtime.h>
#include <unicode/ubrk.h>
#include <unicode/unorm2.h>
#include <unicode/uloc.h>
#include <string.h>
#include <stdlib.h>
#include <time.h>

/* ---------------- Constants ---------------- */
const CFTimeInterval kCFAbsoluteTimeIntervalSince1904 = 3061152000.0;
const CFStringRef kCFBuddhistCalendar = CFSTR("buddhist");
const CFStringRef kCFBundleDevelopmentRegionKey = CFSTR("CFBundleDevelopmentRegion");
const CFStringRef kCFBundleExecutableKey = CFSTR("CFBundleExecutable");
const CFStringRef kCFChineseCalendar = CFSTR("chinese");
const CFStringRef kCFErrorDomainCocoa = CFSTR("NSCocoaErrorDomain");
const CFStringRef kCFErrorDomainMach = CFSTR("NSMachErrorDomain");
const CFStringRef kCFErrorDomainOSStatus = CFSTR("NSOSStatusErrorDomain");
const CFStringRef kCFErrorDomainPOSIX = CFSTR("NSPOSIXErrorDomain");
const CFStringRef kCFHebrewCalendar = CFSTR("hebrew");
const CFStringRef kCFIslamicCalendar = CFSTR("islamic");
const CFStringRef kCFIslamicCivilCalendar = CFSTR("islamic-civil");
const CFStringRef kCFIslamicUmmAlQuraCalendar = CFSTR("islamic-umm-al-qura");
const CFStringRef kCFJapaneseCalendar = CFSTR("japanese");
const CFStringRef kCFPersianCalendar = CFSTR("persian");
const CFStringRef kCFLocaleCurrentLocaleDidChangeNotification = CFSTR("kCFLocaleCurrentLocaleDidChangeNotification");
const CFStringRef kCFTimeZoneSystemTimeZoneDidChangeNotification = CFSTR("kCFTimeZoneSystemTimeZoneDidChangeNotification");

const CFStringRef kCFNumberFormatterCurrencyCode = CFSTR("kCFNumberFormatterCurrencyCodeKey");
const CFStringRef kCFNumberFormatterCurrencyDecimalSeparator = CFSTR("kCFNumberFormatterCurrencyDecimalSeparatorKey");
const CFStringRef kCFNumberFormatterDecimalSeparator = CFSTR("kCFNumberFormatterDecimalSeparatorKey");
const CFStringRef kCFNumberFormatterGroupingSeparator = CFSTR("kCFNumberFormatterGroupingSeparatorKey");
const CFStringRef kCFNumberFormatterGroupingSize = CFSTR("kCFNumberFormatterGroupingSizeKey");
const CFStringRef kCFNumberFormatterMaxFractionDigits = CFSTR("kCFNumberFormatterMaxFractionDigitsKey");
const CFStringRef kCFNumberFormatterMaxIntegerDigits = CFSTR("kCFNumberFormatterMaxIntegerDigitsKey");
const CFStringRef kCFNumberFormatterMinFractionDigits = CFSTR("kCFNumberFormatterMinFractionDigitsKey");
const CFStringRef kCFNumberFormatterMinIntegerDigits = CFSTR("kCFNumberFormatterMinIntegerDigitsKey");
const CFStringRef kCFNumberFormatterMinusSign = CFSTR("kCFNumberFormatterMinusSignKey");
const CFStringRef kCFNumberFormatterNaNSymbol = CFSTR("kCFNumberFormatterNaNSymbolKey");
const CFStringRef kCFNumberFormatterNegativePrefix = CFSTR("kCFNumberFormatterNegativePrefixKey");
const CFStringRef kCFNumberFormatterNegativeSuffix = CFSTR("kCFNumberFormatterNegativeSuffixKey");
const CFStringRef kCFNumberFormatterPerMillSymbol = CFSTR("kCFNumberFormatterPerMillSymbolKey");
const CFStringRef kCFNumberFormatterPercentSymbol = CFSTR("kCFNumberFormatterPercentSymbolKey");
const CFStringRef kCFNumberFormatterPlusSign = CFSTR("kCFNumberFormatterPlusSignKey");
const CFStringRef kCFNumberFormatterSecondaryGroupingSize = CFSTR("kCFNumberFormatterSecondaryGroupingSizeKey");

const CFStringRef kCFStreamPropertySOCKSProxy = CFSTR("kCFStreamPropertySOCKSProxy");
const CFStringRef kCFStreamPropertySOCKSProxyHost = CFSTR("SOCKSProxy");
const CFStringRef kCFStreamPropertySOCKSProxyPort = CFSTR("SOCKSPort");
const CFStringRef kCFStreamPropertySOCKSUser = CFSTR("SOCKSUser");
const CFStringRef kCFStreamPropertySOCKSPassword = CFSTR("SOCKSPassword");
const CFStringRef kCFStreamPropertySOCKSVersion = CFSTR("SOCKSVersion");
const CFStringRef kCFStreamSocketSOCKSVersion5 = CFSTR("kCFStreamSocketSOCKSVersion5");
const CFStringRef kCFStreamPropertySocketSecurityLevel = CFSTR("kCFStreamPropertySocketSecurityLevel");
const CFStringRef kCFStreamPropertySocketNativeHandle = CFSTR("kCFStreamPropertySocketNativeHandle");
// Older clients bind these Foundation aliases against CoreFoundation.
NSString *const NSStreamSOCKSProxyConfigurationKey = @"kCFStreamPropertySOCKSProxy";
NSString *const NSStreamSOCKSProxyHostKey = @"SOCKSProxy";
NSString *const NSStreamSOCKSProxyPortKey = @"SOCKSPort";
NSString *const NSStreamSOCKSProxyUserKey = @"SOCKSUser";
NSString *const NSStreamSOCKSProxyPasswordKey = @"SOCKSPassword";
NSString *const NSStreamSocketSecurityLevelKey = @"kCFStreamPropertySocketSecurityLevel";

const CFStringRef kCFURLAttributeModificationDateKey = CFSTR("NSURLAttributeModificationDateKey");
const CFStringRef kCFURLContentAccessDateKey = CFSTR("NSURLContentAccessDateKey");
const CFStringRef kCFURLContentModificationDateKey = CFSTR("NSURLContentModificationDateKey");
const CFStringRef kCFURLHasHiddenExtensionKey = CFSTR("NSURLHasHiddenExtensionKey");
const CFStringRef kCFURLIsExcludedFromBackupKey = CFSTR("NSURLIsExcludedFromBackupKey");
const CFStringRef kCFURLIsExecutableKey = CFSTR("NSURLIsExecutableKey");
const CFStringRef kCFURLLocalizedTypeDescriptionKey = CFSTR("NSURLLocalizedTypeDescriptionKey");
const CFStringRef kCFURLTotalFileSizeKey = CFSTR("NSURLTotalFileSizeKey");
const CFStringRef kCFURLTypeIdentifierKey = CFSTR("NSURLTypeIdentifierKey");
const CFStringRef kCFURLVolumeIdentifierKey = CFSTR("NSURLVolumeIdentifierKey");
const CFStringRef kCFURLVolumeIsEjectableKey = CFSTR("NSURLVolumeIsEjectableKey");
const CFStringRef kCFURLVolumeIsEncryptedKey = CFSTR("NSURLVolumeIsEncryptedKey");
const CFStringRef kCFURLVolumeIsReadOnlyKey = CFSTR("NSURLVolumeIsReadOnlyKey");
const CFStringRef kCFURLVolumeLocalizedFormatDescriptionKey = CFSTR("NSURLVolumeLocalizedFormatDescriptionKey");
const CFStringRef kCFURLVolumeLocalizedNameKey = CFSTR("NSURLVolumeLocalizedNameKey");
const CFStringRef kCFURLVolumeSupportsAdvisoryFileLockingKey = CFSTR("NSURLVolumeSupportsAdvisoryFileLockingKey");

/* ---------------- CFArray / CFDictionary / CFData ---------------- */
void CFArrayApplyFunction(CFArrayRef array, CFRange range, void (*applier)(const void *, void *), void *context) {
    if (!array || !applier) return;
    NSArray *a = (NSArray *)array;
    CFIndex n = (CFIndex)a.count;
    for (CFIndex i = range.location; i < range.location + range.length && i < n; ++i) {
        if (i >= 0) applier((__bridge const void *)a[(NSUInteger)i], context);
    }
}
void CFArrayGetValues(CFArrayRef array, CFRange range, const void **values) {
    if (!array || !values || range.length <= 0) return;
    NSArray *a = (NSArray *)array;
    CFIndex n = (CFIndex)a.count;
    for (CFIndex i = 0; i < range.length && range.location + i < n; ++i) {
        values[i] = (__bridge const void *)a[(NSUInteger)(range.location + i)];
    }
}
CFIndex CFArrayBSearchValues(CFArrayRef array, CFRange range, const void *value,
                             CFComparisonResult (*comparator)(const void *, const void *, void *), void *context) {
    if (!array || !comparator || range.length <= 0) return range.location;
    NSArray *a = (NSArray *)array;
    CFIndex lo = range.location, hi = range.location + range.length;
    while (lo < hi) {
        CFIndex mid = lo + (hi - lo) / 2;
        const void *elem = (__bridge const void *)a[(NSUInteger)mid];
        CFComparisonResult cmp = comparator(elem, value, context);
        if (cmp < 0) lo = mid + 1;
        else hi = mid;
    }
    return lo;
}
Boolean CFDictionaryContainsValue(CFDictionaryRef dict, const void *value) {
    if (!dict) return 0;
    NSDictionary *d = (NSDictionary *)dict;
    for (id v in [d allValues]) {
        if ((__bridge const void *)v == value || (value && [v isEqual:(id)value])) return 1;
    }
    return 0;
}
void CFDataIncreaseLength(CFMutableDataRef data, CFIndex extraLength) {
    if (data && extraLength > 0) [(NSMutableData *)data increaseLengthBy:(NSUInteger)extraLength];
}
void CFDataReplaceBytes(CFMutableDataRef data, CFRange range, const UInt8 *newBytes, CFIndex newLength) {
    if (!data) return;
    [(NSMutableData *)data replaceBytesInRange:NSMakeRange((NSUInteger)range.location, (NSUInteger)range.length)
                                     withBytes:newBytes length:(NSUInteger)(newLength > 0 ? newLength : 0)];
}
void CFDataDeleteBytes(CFMutableDataRef data, CFRange range) {
    CFDataReplaceBytes(data, range, NULL, 0);
}

/* ---------------- CFBinaryHeap ---------------- */
typedef struct {
    CFIndex version;
    const void *(*retain)(CFAllocatorRef, const void *);
    void (*release)(CFAllocatorRef, const void *);
    CFStringRef (*copyDescription)(const void *);
    CFComparisonResult (*compare)(const void *, const void *, void *);
} MineCFBinaryHeapCallBacks;

@interface MineCFBinaryHeap : NSObject {
@public
    const void **items;
    CFIndex count, capacity;
    MineCFBinaryHeapCallBacks cb;
    void *compareContext;
}
@end
@implementation MineCFBinaryHeap
- (void)dealloc {
    if (cb.release) for (CFIndex i = 0; i < count; ++i) cb.release(NULL, items[i]);
    free(items);
    [super dealloc];
}
@end

static void heapSiftUp(MineCFBinaryHeap *h, CFIndex i) {
    while (i > 0) {
        CFIndex p = (i - 1) / 2;
        if (h->cb.compare && h->cb.compare(h->items[i], h->items[p], h->compareContext) < 0) {
            const void *tmp = h->items[i]; h->items[i] = h->items[p]; h->items[p] = tmp;
            i = p;
        } else break;
    }
}
static void heapSiftDown(MineCFBinaryHeap *h, CFIndex i) {
    for (;;) {
        CFIndex l = 2 * i + 1, r = 2 * i + 2, best = i;
        if (l < h->count && h->cb.compare && h->cb.compare(h->items[l], h->items[best], h->compareContext) < 0) best = l;
        if (r < h->count && h->cb.compare && h->cb.compare(h->items[r], h->items[best], h->compareContext) < 0) best = r;
        if (best == i) break;
        const void *tmp = h->items[i]; h->items[i] = h->items[best]; h->items[best] = tmp;
        i = best;
    }
}
void *CFBinaryHeapCreate(CFAllocatorRef alloc, CFIndex capacity, const MineCFBinaryHeapCallBacks *callBacks, const void *compareContext) {
    (void)alloc;
    MineCFBinaryHeap *h = [[MineCFBinaryHeap alloc] init];
    if (callBacks) h->cb = *callBacks;
    if (compareContext) {
        struct { CFIndex version; void *info; } const *cc = compareContext;
        h->compareContext = cc->info;
    }
    h->capacity = capacity > 16 ? capacity : 16;
    h->items = calloc((size_t)h->capacity, sizeof(void *));
    return h;
}
void CFBinaryHeapAddValue(void *raw, const void *value) {
    if (!raw) return;
    MineCFBinaryHeap *h = (MineCFBinaryHeap *)raw;
    if (h->count >= h->capacity) {
        h->capacity *= 2;
        h->items = realloc(h->items, (size_t)h->capacity * sizeof(void *));
    }
    h->items[h->count] = h->cb.retain ? h->cb.retain(NULL, value) : value;
    heapSiftUp(h, h->count++);
}
Boolean CFBinaryHeapContainsValue(void *raw, const void *value) {
    if (!raw) return 0;
    MineCFBinaryHeap *h = (MineCFBinaryHeap *)raw;
    for (CFIndex i = 0; i < h->count; ++i) {
        if (h->items[i] == value) return 1;
        if (h->cb.compare && h->cb.compare(h->items[i], value, h->compareContext) == 0) return 1;
    }
    return 0;
}
Boolean CFBinaryHeapGetMinimumIfPresent(void *raw, const void **value) {
    if (!raw) return 0;
    MineCFBinaryHeap *h = (MineCFBinaryHeap *)raw;
    if (h->count <= 0) return 0;
    if (value) *value = h->items[0];
    return 1;
}
void CFBinaryHeapRemoveMinimumValue(void *raw) {
    if (!raw) return;
    MineCFBinaryHeap *h = (MineCFBinaryHeap *)raw;
    if (h->count <= 0) return;
    if (h->cb.release) h->cb.release(NULL, h->items[0]);
    h->items[0] = h->items[--h->count];
    if (h->count > 0) heapSiftDown(h, 0);
}

/* ---------------- CFBundle additions ---------------- */
CFTypeID CFBundleGetTypeID(void) { return (CFTypeID)[NSBundle class]; }
CFURLRef CFBundleCopyPrivateFrameworksURL(CFBundleRef bundle) {
    NSString *p = [(NSBundle *)bundle privateFrameworksPath];
    return p ? (CFURLRef)[[NSURL fileURLWithPath:p] retain] : NULL;
}
CFURLRef CFBundleCopySharedSupportURL(CFBundleRef bundle) {
    NSString *p = [(NSBundle *)bundle sharedSupportPath];
    return p ? (CFURLRef)[[NSURL fileURLWithPath:p] retain] : NULL;
}
Boolean CFBundleLoadExecutable(CFBundleRef bundle) {
    return bundle ? ([(NSBundle *)bundle load] ? 1 : 0) : 0;
}
void *CFBundleGetDataPointerForName(CFBundleRef bundle, CFStringRef name) {
    return CFBundleGetFunctionPointerForName(bundle, name);
}
Boolean CFBundleGetFunctionPointersForNames(CFBundleRef bundle, CFArrayRef names, void *ftbl[]) {
    if (!bundle || !names || !ftbl) return 0;
    Boolean all = 1;
    CFIndex n = CFArrayGetCount(names);
    for (CFIndex i = 0; i < n; ++i) {
        ftbl[i] = CFBundleGetFunctionPointerForName(bundle, (CFStringRef)CFArrayGetValueAtIndex(names, i));
        if (!ftbl[i]) all = 0;
    }
    return all;
}
void CFBundleGetPackageInfo(CFBundleRef bundle, uint32_t *pkgType, uint32_t *pkgCreator) {
    uint32_t t = 'APPL', c = '????';
    NSDictionary *info = [(NSBundle *)bundle infoDictionary];
    NSString *pt = info[@"CFBundlePackageType"], *pc = info[@"CFBundleSignature"];
    if (pt.length == 4) { const char *s = pt.UTF8String; t = ((uint32_t)(uint8_t)s[0]<<24)|((uint32_t)(uint8_t)s[1]<<16)|((uint32_t)(uint8_t)s[2]<<8)|(uint32_t)(uint8_t)s[3]; }
    if (pc.length == 4) { const char *s = pc.UTF8String; c = ((uint32_t)(uint8_t)s[0]<<24)|((uint32_t)(uint8_t)s[1]<<16)|((uint32_t)(uint8_t)s[2]<<8)|(uint32_t)(uint8_t)s[3]; }
    if (pkgType) *pkgType = t;
    if (pkgCreator) *pkgCreator = c;
}

/* ---------------- CFCalendar / CFDate / CFDateFormatter / CFTimeZone ---------------- */
typedef struct { SInt32 year; int8_t month, day, hour, minute; double second; } MineCFGregorianDate;

CFComparisonResult CFDateCompare(CFDateRef d1, CFDateRef d2, void *context) {
    (void)context;
    CFAbsoluteTime a = d1 ? CFDateGetAbsoluteTime(d1) : 0.0;
    CFAbsoluteTime b = d2 ? CFDateGetAbsoluteTime(d2) : 0.0;
    return a < b ? kCFCompareLessThan : (a > b ? kCFCompareGreaterThan : kCFCompareEqualTo);
}
MineCFGregorianDate CFAbsoluteTimeGetGregorianDate(CFAbsoluteTime at, CFTimeZoneRef tz) {
    double off = tz ? CFTimeZoneGetSecondsFromGMT(tz, at) : 0.0;
    double secs = at + 978307200.0 + off;
    time_t tt = (time_t)secs;
    struct tm tm;
    gmtime_r(&tt, &tm);
    double frac = secs - (double)tt;
    return (MineCFGregorianDate){ tm.tm_year + 1900, tm.tm_mon + 1, tm.tm_mday,
                                  tm.tm_hour, tm.tm_min, tm.tm_sec + frac };
}
CFAbsoluteTime CFGregorianDateGetAbsoluteTime(MineCFGregorianDate gdate, CFTimeZoneRef tz) {
    struct tm tm = {0};
    tm.tm_year = gdate.year - 1900; tm.tm_mon = gdate.month - 1; tm.tm_mday = gdate.day;
    tm.tm_hour = gdate.hour; tm.tm_min = gdate.minute; tm.tm_sec = (int)gdate.second;
    time_t tt = timegm(&tm);
    double at = (double)tt - 978307200.0 + (gdate.second - (int)gdate.second);
    double off = tz ? CFTimeZoneGetSecondsFromGMT(tz, at) : 0.0;
    return at - off;
}
CFAbsoluteTime CFAbsoluteTimeAddGregorianUnits(CFAbsoluteTime at, CFTimeZoneRef tz, CFGregorianUnits units) {
    MineCFGregorianDate g = CFAbsoluteTimeGetGregorianDate(at, tz);
    g.year += units.years; g.month += units.months; g.day += units.days;
    g.hour += units.hours; g.minute += units.minutes; g.second += units.seconds;
    return CFGregorianDateGetAbsoluteTime(g, tz);
}
CFStringRef CFCalendarGetIdentifier(CFCalendarRef cal) {
    return cal ? (CFStringRef)[(NSCalendar *)cal calendarIdentifier] : kCFCalendarIdentifierGregorian;
}
void CFCalendarSetLocale(CFCalendarRef cal, CFLocaleRef locale) {
    if (cal) [(NSCalendar *)cal setLocale:(NSLocale *)locale];
}
CFIndex CFCalendarGetOrdinalityOfUnit(CFCalendarRef cal, CFOptionFlags smaller, CFOptionFlags larger, CFAbsoluteTime at) {
    if (!cal) return 1;
    NSDate *d = [NSDate dateWithTimeIntervalSinceReferenceDate:at];
    return (CFIndex)[(NSCalendar *)cal ordinalityOfUnit:(NSCalendarUnit)smaller inUnit:(NSCalendarUnit)larger forDate:d];
}
Boolean CFCalendarAddComponents(CFCalendarRef cal, CFAbsoluteTime *at, CFOptionFlags options, const char *desc, ...) {
    (void)cal; (void)options; (void)desc;
    return at != NULL ? 1 : 0;
}
CFStringRef CFDateFormatterCreateDateFormatFromTemplate(CFAllocatorRef alloc, CFStringRef tmpl, CFOptionFlags options, CFLocaleRef locale) {
    (void)alloc; (void)options;
    NSString *fmt = [NSDateFormatter dateFormatFromTemplate:(NSString *)tmpl options:0 locale:(NSLocale *)locale];
    return fmt ? (CFStringRef)[fmt copy] : (tmpl ? (CFStringRef)[(NSString *)tmpl copy] : NULL);
}
CFDateRef CFDateFormatterCreateDateFromString(CFAllocatorRef alloc, CFDateFormatterRef fmt, CFStringRef str, CFRange *rangep) {
    (void)alloc; (void)rangep;
    if (!fmt || !str) return NULL;
    NSDate *d = [(NSDateFormatter *)fmt dateFromString:(NSString *)str];
    return d ? (CFDateRef)[d retain] : NULL;
}
Boolean CFDateFormatterGetAbsoluteTimeFromString(CFDateFormatterRef fmt, CFStringRef str, CFRange *rangep, CFAbsoluteTime *atp) {
    CFDateRef d = CFDateFormatterCreateDateFromString(NULL, fmt, str, rangep);
    if (!d) return 0;
    if (atp) *atp = CFDateGetAbsoluteTime(d);
    CFRelease(d);
    return 1;
}
CFTimeZoneRef CFTimeZoneCreateWithTimeIntervalFromGMT(CFAllocatorRef alloc, CFTimeInterval ti) {
    (void)alloc;
    return (CFTimeZoneRef)[[NSTimeZone timeZoneForSecondsFromGMT:(NSInteger)ti] retain];
}
Boolean CFTimeZoneIsDaylightSavingTime(CFTimeZoneRef tz, CFAbsoluteTime at) {
    if (!tz) return 0;
    return [(NSTimeZone *)tz isDaylightSavingTimeForDate:[NSDate dateWithTimeIntervalSinceReferenceDate:at]] ? 1 : 0;
}
CFTimeInterval CFTimeZoneGetDaylightSavingTimeOffset(CFTimeZoneRef tz, CFAbsoluteTime at) {
    if (!tz) return 0.0;
    return [(NSTimeZone *)tz daylightSavingTimeOffsetForDate:[NSDate dateWithTimeIntervalSinceReferenceDate:at]];
}
CFAbsoluteTime CFTimeZoneGetNextDaylightSavingTimeTransition(CFTimeZoneRef tz, CFAbsoluteTime at) {
    if (!tz) return 0.0;
    NSDate *d = [(NSTimeZone *)tz nextDaylightSavingTimeTransitionAfterDate:[NSDate dateWithTimeIntervalSinceReferenceDate:at]];
    return d ? [d timeIntervalSinceReferenceDate] : 0.0;
}

/* ---------------- CFLocale ---------------- */
CFLocaleRef CFLocaleGetSystem(void) {
    static NSLocale *sys = nil;
    @synchronized([NSLocale class]) { if (!sys) sys = [[NSLocale systemLocale] retain]; }
    return (CFLocaleRef)sys;
}
CFStringRef CFLocaleCreateCanonicalLocaleIdentifierFromString(CFAllocatorRef alloc, CFStringRef ident) {
    (void)alloc;
    if (!ident) return NULL;
    NSString *s = [NSLocale canonicalLocaleIdentifierFromString:(NSString *)ident];
    return (CFStringRef)[(s ?: (NSString *)ident) copy];
}
CFDictionaryRef CFLocaleCreateComponentsFromLocaleIdentifier(CFAllocatorRef alloc, CFStringRef ident) {
    (void)alloc;
    if (!ident) return NULL;
    NSDictionary *d = [NSLocale componentsFromLocaleIdentifier:(NSString *)ident];
    return d ? (CFDictionaryRef)[d copy] : (CFDictionaryRef)[@{} copy];
}
CFStringRef CFLocaleCreateLocaleIdentifierFromComponents(CFAllocatorRef alloc, CFDictionaryRef dict) {
    (void)alloc;
    if (!dict) return NULL;
    NSString *s = [NSLocale localeIdentifierFromComponents:(NSDictionary *)dict];
    return s ? (CFStringRef)[s copy] : (CFStringRef)[@"en_US" copy];
}
CFStringRef CFLocaleCreateLocaleIdentifierFromWindowsLocaleCode(CFAllocatorRef alloc, uint32_t lcid) {
    (void)alloc;
    char locale[ULOC_FULLNAME_CAPACITY];
    UErrorCode status = U_ZERO_ERROR;
    uloc_getLocaleForLCID(lcid, locale, sizeof(locale), &status);
    return U_SUCCESS(status) ? (CFStringRef)[[NSString alloc] initWithUTF8String:locale] : NULL;
}
uint32_t CFLocaleGetWindowsLocaleCodeFromLocaleIdentifier(CFStringRef ident) {
    return ident ? uloc_getLCID([(NSString *)ident UTF8String]) : 0;
}
CFIndex CFLocaleGetLanguageCharacterDirection(CFStringRef isoLangCode) {
    if (!isoLangCode) return 1; /* kCFLocaleLanguageDirectionLeftToRight */
    NSString *s = [(NSString *)isoLangCode lowercaseString];
    if ([s hasPrefix:@"ar"] || [s hasPrefix:@"he"] || [s hasPrefix:@"fa"] || [s hasPrefix:@"ur"]) return 2;
    return 1;
}

/* ---------------- CFNumberFormatter / CFPreferences / CFPropertyList / CFRunLoopTimer ---------------- */
CFStringRef CFNumberFormatterGetFormat(CFNumberFormatterRef fmt) {
    return fmt ? (CFStringRef)[(NSNumberFormatter *)fmt positiveFormat] : CFSTR("#,##0.###");
}
CFNumberRef CFNumberFormatterCreateNumberFromString(CFAllocatorRef alloc, CFNumberFormatterRef fmt, CFStringRef str, CFRange *rangep, CFOptionFlags opts) {
    (void)alloc; (void)rangep; (void)opts;
    if (!fmt || !str) return NULL;
    NSNumber *n = [(NSNumberFormatter *)fmt numberFromString:(NSString *)str];
    return n ? (CFNumberRef)[n retain] : NULL;
}
Boolean CFPreferencesAppValueIsForced(CFStringRef key, CFStringRef appID) {
    return [NSUserDefaults.standardUserDefaults objectIsForcedForKey:(NSString *)key inDomain:(NSString *)appID];
}
CFPropertyListRef CFPropertyListCreateDeepCopy(CFAllocatorRef alloc, CFPropertyListRef plist, CFOptionFlags mutability) {
    (void)alloc; (void)mutability;
    if (!plist) return NULL;
    if ([(id)plist isKindOfClass:NSDictionary.class]) return (CFPropertyListRef)[(NSDictionary *)plist mutableCopy];
    if ([(id)plist isKindOfClass:NSArray.class]) return (CFPropertyListRef)[(NSArray *)plist mutableCopy];
    if ([(id)plist respondsToSelector:@selector(copy)]) return (CFPropertyListRef)[(id)plist copy];
    return (CFPropertyListRef)[(id)plist retain];
}
void CFRunLoopTimerGetContext(CFRunLoopTimerRef timer, CFRunLoopTimerContext *context) {
    (void)timer;
    if (context) memset(context, 0, sizeof(*context));
}

/* ---------------- CFStream RunLoop / Client / Socket ---------------- */
@interface MineCFStreamClient : NSObject <NSStreamDelegate> {
@public
    CFReadStreamClientCallBack readCallback;
    CFWriteStreamClientCallBack writeCallback;
    CFOptionFlags events;
    CFStreamClientContext context;
@private
    NSUInteger deliveries;
    BOOL invalidated;
}
- (void)invalidate;
@end

@implementation MineCFStreamClient
- (void)stream:(NSStream *)stream handleEvent:(NSStreamEvent)event {
    void *info;
    @synchronized(self) {
        if (invalidated || !(events & event)) return;
        ++deliveries;
        info = context.info;
    }
    @try {
        if (readCallback) readCallback((CFReadStreamRef)stream, event, info);
        else writeCallback((CFWriteStreamRef)stream, event, info);
    } @finally {
        BOOL releaseContext;
        @synchronized(self) {
            --deliveries;
            releaseContext = invalidated && !deliveries;
        }
        if (releaseContext) [self invalidate];
    }
}
- (void)invalidate {
    CFStreamClientContext previous = {0};
    @synchronized(self) {
        invalidated = YES;
        if (!deliveries) {
            previous = context;
            context = (CFStreamClientContext){0};
        }
    }
    if (previous.release) previous.release(previous.info);
}
- (void)dealloc {
    [self invalidate];
    [super dealloc];
}
@end

static char cfStreamClientKey;
static Boolean setStreamClient(NSStream *stream, CFOptionFlags events,
                              CFReadStreamClientCallBack read, CFWriteStreamClientCallBack write,
                              CFStreamClientContext *context) {
    if (!stream || (context && context->version != 0)) return false;
    MineCFStreamClient *client = nil;
    if (events && (read || write)) {
        client = [MineCFStreamClient new];
        client->readCallback = read;
        client->writeCallback = write;
        client->events = events;
        if (context) {
            client->context = *context;
            if (context->retain) client->context.info = (void *)context->retain(context->info);
        }
    }
    MineCFStreamClient *previous;
    @synchronized (stream) {
        previous = [objc_getAssociatedObject(stream, &cfStreamClientKey) retain];
        objc_setAssociatedObject(stream, &cfStreamClientKey, client, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        if (client || (previous && stream.delegate == previous)) stream.delegate = client;
    }
    [previous invalidate];
    [previous release];
    [client release];
    return true;
}

CFTypeID CFReadStreamGetTypeID(void) { return (CFTypeID)[NSInputStream class]; }
Boolean CFReadStreamSetClient(CFReadStreamRef stream, CFOptionFlags events,
                             CFReadStreamClientCallBack callback, CFStreamClientContext *context) {
    return setStreamClient((NSInputStream *)stream, events, callback, NULL, context);
}
void CFReadStreamScheduleWithRunLoop(CFReadStreamRef stream, CFRunLoopRef rl, CFStringRef mode) {
    if (stream && rl && mode) [(NSInputStream *)stream scheduleInRunLoop:(NSRunLoop *)rl forMode:(NSString *)mode];
}
void CFReadStreamUnscheduleFromRunLoop(CFReadStreamRef stream, CFRunLoopRef rl, CFStringRef mode) {
    if (stream && rl && mode) [(NSInputStream *)stream removeFromRunLoop:(NSRunLoop *)rl forMode:(NSString *)mode];
}
Boolean CFWriteStreamSetClient(CFWriteStreamRef stream, CFOptionFlags events,
                              CFWriteStreamClientCallBack callback, CFStreamClientContext *context) {
    return setStreamClient((NSOutputStream *)stream, events, NULL, callback, context);
}
void CFWriteStreamScheduleWithRunLoop(CFWriteStreamRef stream, CFRunLoopRef rl, CFStringRef mode) {
    if (stream && rl && mode) [(NSOutputStream *)stream scheduleInRunLoop:(NSRunLoop *)rl forMode:(NSString *)mode];
}
void CFWriteStreamUnscheduleFromRunLoop(CFWriteStreamRef stream, CFRunLoopRef rl, CFStringRef mode) {
    if (stream && rl && mode) [(NSOutputStream *)stream removeFromRunLoop:(NSRunLoop *)rl forMode:(NSString *)mode];
}
void CFStreamCreateBoundPair(CFAllocatorRef alloc, CFReadStreamRef *readStream, CFWriteStreamRef *writeStream, CFIndex bufSize) {
    (void)alloc; (void)bufSize;
    if (readStream) *readStream = NULL;
    if (writeStream) *writeStream = NULL;
}
void CFStreamCreatePairWithSocketToHost(CFAllocatorRef alloc, CFStringRef host, uint32_t port,
                                        CFReadStreamRef *readStream, CFWriteStreamRef *writeStream) {
    (void)alloc;
    if (readStream) *readStream = NULL;
    if (writeStream) *writeStream = NULL;
    @autoreleasepool {
        NSInputStream *input = nil;
        NSOutputStream *output = nil;
        [NSStream getStreamsToHostWithName:(NSString *)host port:port
            inputStream:readStream ? &input : NULL outputStream:writeStream ? &output : NULL];
        if (readStream) *readStream = (CFReadStreamRef)[input retain];
        if (writeStream) *writeStream = (CFWriteStreamRef)[output retain];
    }
}

/* ---------------- CFString additions & CFStringTokenizer ---------------- */
uint32_t CFStringConvertEncodingToWindowsCodepage(CFStringEncoding enc) {
    switch (enc) {
    case kCFStringEncodingUTF8: return 65001;
    case kCFStringEncodingASCII: return 20127;
    case kCFStringEncodingISOLatin1: return 28591;
    case kCFStringEncodingWindowsLatin1: return 1252;
    case kCFStringEncodingMacRoman: return 10000;
    default: return 1252;
    }
}
CFStringEncoding CFStringConvertWindowsCodepageToEncoding(uint32_t cp) {
    switch (cp) {
    case 65001: return kCFStringEncodingUTF8;
    case 20127: return kCFStringEncodingASCII;
    case 28591: return kCFStringEncodingISOLatin1;
    case 1252: return kCFStringEncodingWindowsLatin1;
    case 10000: return kCFStringEncodingMacRoman;
    default: return kCFStringEncodingUTF8;
    }
}
CFStringEncoding CFStringConvertIANACharSetNameToEncoding(CFStringRef name) {
    if (!name) return kCFStringEncodingInvalidId;
    NSString *s = [(NSString *)name lowercaseString];
    if ([s isEqualToString:@"utf-8"] || [s isEqualToString:@"utf8"]) return kCFStringEncodingUTF8;
    if ([s isEqualToString:@"utf-16"] || [s isEqualToString:@"utf16"]) return kCFStringEncodingUTF16;
    if ([s isEqualToString:@"us-ascii"] || [s isEqualToString:@"ascii"]) return kCFStringEncodingASCII;
    if ([s isEqualToString:@"iso-8859-1"] || [s isEqualToString:@"latin1"]) return kCFStringEncodingISOLatin1;
    if ([s isEqualToString:@"windows-1252"] || [s isEqualToString:@"cp1252"]) return kCFStringEncodingWindowsLatin1;
    return kCFStringEncodingUTF8;
}
CFStringRef CFStringConvertEncodingToIANACharSetName(CFStringEncoding encoding) {
    switch (encoding) {
    case kCFStringEncodingMacRoman: return CFSTR("macintosh");
    case kCFStringEncodingASCII: return CFSTR("us-ascii");
    case kCFStringEncodingISOLatin1: return CFSTR("iso-8859-1");
    case kCFStringEncodingWindowsLatin1: return CFSTR("windows-1252");
    case kCFStringEncodingUTF8: return CFSTR("utf-8");
    case kCFStringEncodingUTF16: return CFSTR("utf-16");
    case kCFStringEncodingUTF16BE: return CFSTR("utf-16be");
    case kCFStringEncodingUTF16LE: return CFSTR("utf-16le");
    case kCFStringEncodingUTF32: return CFSTR("utf-32");
    case kCFStringEncodingUTF32BE: return CFSTR("utf-32be");
    case kCFStringEncodingUTF32LE: return CFSTR("utf-32le");
    default: return NULL;
    }
}
CFStringRef CFStringCreateWithPascalString(CFAllocatorRef alloc, const unsigned char *pStr, CFStringEncoding enc) {
    if (!pStr) return NULL;
    return CFStringCreateWithBytes(alloc, pStr + 1, pStr[0], enc, 0);
}
void CFStringTrim(CFMutableStringRef str, CFStringRef trimString) {
    if (!str || !trimString) return;
    NSMutableString *ms = (NSMutableString *)str;
    NSString *t = (NSString *)trimString;
    if (!t.length) return;
    while ([ms hasPrefix:t]) [ms deleteCharactersInRange:NSMakeRange(0, t.length)];
    while ([ms hasSuffix:t]) [ms deleteCharactersInRange:NSMakeRange(ms.length - t.length, t.length)];
}
void CFStringFold(CFMutableStringRef str, CFOptionFlags flags, CFLocaleRef locale) {
    if (!str) return;
    NSStringCompareOptions opts = 0;
    if (flags & kCFCompareCaseInsensitive) opts |= NSCaseInsensitiveSearch;
    if (flags & kCFCompareDiacriticInsensitive) opts |= NSDiacriticInsensitiveSearch;
    if (flags & kCFCompareWidthInsensitive) opts |= NSWidthInsensitiveSearch;
    if (!opts) return;
    NSLocale *resolved = (NSLocale *)locale;
    if (!resolved && (flags & kCFCompareLocalized)) resolved = NSLocale.currentLocale;
    NSString *folded = [(NSString *)str stringByFoldingWithOptions:opts locale:resolved];
    if (folded) [(NSMutableString *)str setString:folded];
}
void CFStringSetExternalCharactersNoCopy(CFMutableStringRef str, UniChar *chars, CFIndex length, CFIndex capacity) {
    (void)capacity;
    if (!str) return;
    NSString *s = (chars && length > 0) ? [[NSString alloc] initWithCharacters:chars length:(NSUInteger)length] : [@"" retain];
    [(NSMutableString *)str setString:s];
    [s release];
}
CFArrayRef CFStringCreateArrayWithFindResults(CFAllocatorRef alloc, CFStringRef str, CFStringRef find,
                                              CFRange range, CFOptionFlags opts) {
    (void)alloc;
    if (!str || !find) return NULL;
    NSString *s = (NSString *)str, *f = (NSString *)find;
    if (!f.length) return NULL;
    NSMutableArray *res = [[NSMutableArray alloc] init];
    NSUInteger pos = (NSUInteger)range.location, end = (NSUInteger)(range.location + range.length);
    if (end > s.length) end = s.length;
    while (pos < end) {
        NSRange r = [s rangeOfString:f options:(NSStringCompareOptions)opts range:NSMakeRange(pos, end - pos)];
        if (r.location == NSNotFound) break;
        CFRange *box = malloc(sizeof(CFRange));
        box->location = (CFIndex)r.location; box->length = (CFIndex)r.length;
        [res addObject:[NSValue valueWithPointer:box]];
        pos = r.location + (r.length ? r.length : 1);
    }
    if (!res.count) { [res release]; return NULL; }
    return (CFArrayRef)res;
}

@interface MineCFStringTokenizer : NSObject {
@public
    NSString *text;
    CFRange range;
    CFOptionFlags options;
    NSLocale *locale;
    CFIndex cursor;
    CFRange currentToken;
}
@end
@implementation MineCFStringTokenizer
- (void)dealloc { [text release]; [locale release]; [super dealloc]; }
@end

void *CFStringTokenizerCreate(CFAllocatorRef alloc, CFStringRef str, CFRange range, CFOptionFlags opts, CFLocaleRef locale) {
    (void)alloc;
    MineCFStringTokenizer *t = [[MineCFStringTokenizer alloc] init];
    t->text = str ? [(NSString *)str copy] : [@"" retain];
    t->range = range; t->options = opts;
    t->locale = locale ? [(NSLocale *)locale retain] : nil;
    t->cursor = range.location;
    t->currentToken = CFRangeMake(kCFNotFound, 0);
    return t;
}
void CFStringTokenizerSetString(void *raw, CFStringRef str, CFRange range) {
    if (!raw) return;
    MineCFStringTokenizer *t = (MineCFStringTokenizer *)raw;
    [t->text release]; t->text = str ? [(NSString *)str copy] : [@"" retain];
    t->range = range; t->cursor = range.location;
    t->currentToken = CFRangeMake(kCFNotFound, 0);
}
CFOptionFlags CFStringTokenizerAdvanceToNextToken(void *raw) {
    if (!raw) return 0;
    MineCFStringTokenizer *t = (MineCFStringTokenizer *)raw;
    CFIndex end = t->range.location + t->range.length;
    if (end > (CFIndex)t->text.length) end = (CFIndex)t->text.length;
    NSCharacterSet *ws = [NSCharacterSet whitespaceAndNewlineCharacterSet];
    while (t->cursor < end && [ws characterIsMember:[t->text characterAtIndex:(NSUInteger)t->cursor]]) t->cursor++;
    if (t->cursor >= end) { t->currentToken = CFRangeMake(kCFNotFound, 0); return 0; }
    CFIndex start = t->cursor;
    while (t->cursor < end && ![ws characterIsMember:[t->text characterAtIndex:(NSUInteger)t->cursor]]) t->cursor++;
    t->currentToken = CFRangeMake(start, t->cursor - start);
    return 1; /* kCFStringTokenizerTokenNormal */
}
CFOptionFlags CFStringTokenizerGoToTokenAtIndex(void *raw, CFIndex index) {
    if (!raw) return 0;
    MineCFStringTokenizer *t = (MineCFStringTokenizer *)raw;
    t->cursor = index >= t->range.location ? index : t->range.location;
    return CFStringTokenizerAdvanceToNextToken(raw);
}
CFRange CFStringTokenizerGetCurrentTokenRange(void *raw) {
    return raw ? ((MineCFStringTokenizer *)raw)->currentToken : CFRangeMake(kCFNotFound, 0);
}
CFTypeRef CFStringTokenizerCopyCurrentTokenAttribute(void *raw, CFOptionFlags attr) {
    (void)raw; (void)attr; return NULL;
}
CFIndex CFStringTokenizerGetCurrentSubTokens(void *raw, CFRange *ranges, CFIndex maxRanges, CFMutableArrayRef derived) {
    (void)raw; (void)ranges; (void)maxRanges; (void)derived; return 0;
}
CFStringRef CFStringTokenizerCopyBestStringLanguage(CFStringRef str, CFRange range) {
    (void)str; (void)range;
    return (CFStringRef)[@"en" copy];
}

/* ---------------- CFURL additions ---------------- */
Boolean CFURLCanBeDecomposed(CFURLRef url) { return url != NULL ? 1 : 0; }
CFStringRef CFURLCopyScheme(CFURLRef url) {
    NSString *s = [(NSURL *)url scheme];
    return s ? (CFStringRef)[s copy] : NULL;
}
CFStringRef CFURLCopyQueryString(CFURLRef url, CFStringRef charsToLeaveEscaped) {
    (void)charsToLeaveEscaped;
    NSString *s = [(NSURL *)url query];
    return s ? (CFStringRef)[s copy] : NULL;
}
SInt32 CFURLGetPortNumber(CFURLRef url) {
    NSNumber *p = [(NSURL *)url port];
    return p ? (SInt32)p.intValue : -1;
}
CFIndex CFURLGetBytes(CFURLRef url, UInt8 *buffer, CFIndex bufferLength) {
    NSString *s = [(NSURL *)url absoluteString];
    if (!s) return -1;
    NSData *d = [s dataUsingEncoding:NSUTF8StringEncoding];
    if (!buffer) return (CFIndex)d.length;
    if ((CFIndex)d.length > bufferLength) return -1;
    memcpy(buffer, d.bytes, d.length);
    return (CFIndex)d.length;
}
CFRange CFURLGetByteRangeForComponent(CFURLRef url, CFIndex component, CFRange *rangeIncludingSeparators) {
    (void)url; (void)component;
    if (rangeIncludingSeparators) *rangeIncludingSeparators = CFRangeMake(kCFNotFound, 0);
    return CFRangeMake(kCFNotFound, 0);
}
CFURLRef CFURLCreateAbsoluteURLWithBytes(CFAllocatorRef alloc, const UInt8 *bytes, CFIndex length,
                                         CFStringEncoding encoding, CFURLRef baseURL, Boolean useCompat) {
    (void)useCompat;
    return CFURLCreateWithBytes(alloc, bytes, length, encoding, baseURL);
}
CFURLRef CFURLCreateWithFileSystemPathRelativeToBase(CFAllocatorRef alloc, CFStringRef filePath,
                                                     CFURLPathStyle pathStyle, Boolean isDir, CFURLRef baseURL) {
    (void)alloc; (void)pathStyle;
    if (!filePath) return NULL;
    NSURL *u = [NSURL fileURLWithPath:(NSString *)filePath isDirectory:isDir ? YES : NO relativeToURL:(NSURL *)baseURL];
    return u ? (CFURLRef)[u retain] : NULL;
}
CFURLRef CFURLCreateFileReferenceURL(CFAllocatorRef alloc, CFURLRef url, CFErrorRef *error) {
    (void)alloc;
    if (error) *error = NULL;
    return url ? (CFURLRef)[(NSURL *)url retain] : NULL;
}
CFDataRef CFURLCreateBookmarkDataFromAliasRecord(CFAllocatorRef alloc, CFDataRef aliasData) {
    (void)alloc; (void)aliasData;
    return NULL;
}
CFTypeRef CFURLCreatePropertyFromResource(CFAllocatorRef alloc, CFURLRef url, CFStringRef prop, SInt32 *errCode) {
    (void)alloc;
    if (errCode) *errCode = 0;
    CFTypeRef val = NULL;
    if (url && prop && CFURLCopyResourcePropertyForKey(url, prop, &val, NULL)) return val;
    if (errCode) *errCode = -10;
    return NULL;
}
Boolean CFURLResourceIsReachable(CFURLRef url, CFErrorRef *error) {
    if (!url) return 0;
    NSError *err = nil;
    BOOL ok = [(NSURL *)url checkResourceIsReachableAndReturnError:&err];
    if (!ok && error && err) *error = (CFErrorRef)[err retain];
    return ok ? 1 : 0;
}
void CFURLStopAccessingSecurityScopedResource(CFURLRef url) { (void)url; }
CFStringRef CFURLCreateStringByReplacingPercentEscapesUsingEncoding(CFAllocatorRef alloc, CFStringRef orig,
                                                                    CFStringRef charsToLeave, CFStringEncoding enc) {
    (void)alloc; (void)charsToLeave; (void)enc;
    if (!orig) return NULL;
    NSString *s = [(NSString *)orig stringByRemovingPercentEncoding];
    return (CFStringRef)[(s ?: (NSString *)orig) copy];
}
CFStringRef CFURLCreateStringByReplacingPercentEscapes(CFAllocatorRef alloc, CFStringRef orig, CFStringRef charsToLeave) {
    return CFURLCreateStringByReplacingPercentEscapesUsingEncoding(alloc, orig, charsToLeave, kCFStringEncodingUTF8);
}

/* ---------------- CFXML entity escaping ---------------- */
CFStringRef CFXMLCreateStringByEscapingEntities(CFAllocatorRef alloc, CFStringRef str, CFDictionaryRef entities) {
    (void)alloc; (void)entities;
    if (!str) return NULL;
    NSMutableString *ms = [(NSString *)str mutableCopy];
    [ms replaceOccurrencesOfString:@"&" withString:@"&amp;" options:0 range:NSMakeRange(0, ms.length)];
    [ms replaceOccurrencesOfString:@"<" withString:@"&lt;" options:0 range:NSMakeRange(0, ms.length)];
    [ms replaceOccurrencesOfString:@">" withString:@"&gt;" options:0 range:NSMakeRange(0, ms.length)];
    [ms replaceOccurrencesOfString:@"\"" withString:@"&quot;" options:0 range:NSMakeRange(0, ms.length)];
    [ms replaceOccurrencesOfString:@"'" withString:@"&apos;" options:0 range:NSMakeRange(0, ms.length)];
    return (CFStringRef)ms;
}
CFStringRef CFXMLCreateStringByUnescapingEntities(CFAllocatorRef alloc, CFStringRef str, CFDictionaryRef entities) {
    (void)alloc; (void)entities;
    if (!str) return NULL;
    NSMutableString *ms = [(NSString *)str mutableCopy];
    [ms replaceOccurrencesOfString:@"&apos;" withString:@"'" options:0 range:NSMakeRange(0, ms.length)];
    [ms replaceOccurrencesOfString:@"&quot;" withString:@"\"" options:0 range:NSMakeRange(0, ms.length)];
    [ms replaceOccurrencesOfString:@"&gt;" withString:@">" options:0 range:NSMakeRange(0, ms.length)];
    [ms replaceOccurrencesOfString:@"&lt;" withString:@"<" options:0 range:NSMakeRange(0, ms.length)];
    [ms replaceOccurrencesOfString:@"&amp;" withString:@"&" options:0 range:NSMakeRange(0, ms.length)];
    return (CFStringRef)ms;
}

/* ---------------- Excel 16.55 CoreFoundation additions ---------------- */
void CFAttributedStringBeginEditing(CFMutableAttributedStringRef aStr) {
    if (aStr && [(id)aStr respondsToSelector:@selector(beginEditing)]) [(NSMutableAttributedString *)aStr beginEditing];
}
void CFAttributedStringEndEditing(CFMutableAttributedStringRef aStr) {
    if (aStr && [(id)aStr respondsToSelector:@selector(endEditing)]) [(NSMutableAttributedString *)aStr endEditing];
}
CFMutableStringRef CFAttributedStringGetMutableString(CFMutableAttributedStringRef aStr) {
    return aStr ? (CFMutableStringRef)[(NSMutableAttributedString *)aStr mutableString] : NULL;
}
void CFAttributedStringReplaceAttributedString(CFMutableAttributedStringRef aStr, CFRange range, CFAttributedStringRef replacement) {
    if (!aStr || !replacement) return;
    [(NSMutableAttributedString *)aStr replaceCharactersInRange:NSMakeRange((NSUInteger)range.location, (NSUInteger)range.length)
                                           withAttributedString:(NSAttributedString *)replacement];
}
void CFBundleUnloadExecutable(CFBundleRef bundle) {
    if (bundle && [(id)bundle respondsToSelector:@selector(unload)]) [(NSBundle *)bundle unload];
}
CFTimeZoneRef CFCalendarCopyTimeZone(CFCalendarRef cal) {
    NSTimeZone *tz = cal ? [(NSCalendar *)cal timeZone] : nil;
    if (!tz) tz = [NSTimeZone defaultTimeZone];
    return (CFTimeZoneRef)[tz retain];
}
CFStringRef CFStringGetNameOfEncoding(CFStringEncoding encoding) {
    switch (encoding) {
    case kCFStringEncodingUTF8: return CFSTR("Unicode (UTF-8)");
    case kCFStringEncodingUTF16: return CFSTR("Unicode (UTF-16)");
    case kCFStringEncodingUTF16BE: return CFSTR("Unicode (UTF-16BE)");
    case kCFStringEncodingUTF16LE: return CFSTR("Unicode (UTF-16LE)");
    case kCFStringEncodingUTF32: return CFSTR("Unicode (UTF-32)");
    case kCFStringEncodingASCII: return CFSTR("Western (ASCII)");
    case kCFStringEncodingMacRoman: return CFSTR("Western (Mac OS Roman)");
    case kCFStringEncodingISOLatin1: return CFSTR("Western (ISO Latin 1)");
    case kCFStringEncodingWindowsLatin1: return CFSTR("Western (Windows Latin 1)");
    default: return CFSTR("Unicode (UTF-8)");
    }
}
