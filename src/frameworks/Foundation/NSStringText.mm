/* SPDX-License-Identifier: MIT */
#import "FoundationPrivate.h"
#include "MineGraphemes.hpp"
#import <Foundation/NSArray.h>
#import <Foundation/NSLocale.h>
#include <algorithm>
#include <cstring>
#include <memory>
#include <unicode/uchar.h>
#include <unicode/ubrk.h>
#include <unicode/ucol.h>
#include <unicode/uloc.h>
#include <unicode/unorm2.h>
#include <unicode/uregex.h>
#include <unicode/utf16.h>
#include <unicode/usearch.h>
#include <unicode/ustring.h>
#include <vector>

namespace {
using Units = std::vector<UChar>;
Units characters(NSString *text, NSRange range) {
    mineCheckRange(range, text.length);
    if (range.length > INT32_MAX)
        mineRaise(NSRangeException, @"Text exceeds the Unicode engine's length limit");
    Units units(range.length);
    if (range.length)
        [text getCharacters:(unichar *)units.data() range:range];
    return units;
}
Units characters(NSString *text) {
    return characters(text, NSMakeRange(0, text.length));
}
const UChar *ptr(const Units &u) {
    static const UChar empty = 0;
    return u.empty() ? &empty : u.data();
}
NSString *string(const Units &u) {
    return [NSString stringWithCharacters:(const unichar *)u.data() length:u.size()];
}
void checkUnicode(UErrorCode status) {
    if (U_FAILURE(status))
        mineRaise(NSInvalidArgumentException,
                  @"Cannot process the Unicode text with these options");
}
template <class Convert> Units converted(Convert convert) {
    UErrorCode error = U_ZERO_ERROR;
    int32_t size = convert(nullptr, 0, &error);
    if (error != U_BUFFER_OVERFLOW_ERROR)
        checkUnicode(error);
    Units result(size);
    if (size) {
        error = U_ZERO_ERROR;
        convert(result.data(), size, &error);
        checkUnicode(error);
    }
    return result;
}
Units normal(const Units &s, UNormalization2Mode mode, bool compat) {
    UErrorCode status = U_ZERO_ERROR;
    auto *form = unorm2_getInstance(nullptr, compat ? "nfkc" : "nfc", mode, &status);
    checkUnicode(status);
    return converted([&](UChar *out, int n, UErrorCode *err) {
        return unorm2_normalize(form, ptr(s), s.size(), out, n, err);
    });
}
const char *localeName(id locale) {
    if ([locale isKindOfClass:[NSString class]])
        return [(NSString *)locale UTF8String];
    if ([locale respondsToSelector:@selector(localeIdentifier)])
        return [[locale localeIdentifier] UTF8String];
    return "root";
}
Units foldWidth(const Units &source) {
    UErrorCode error = U_ZERO_ERROR;
    auto *compatibility = unorm2_getNFKCInstance(&error);
    checkUnicode(error);
    Units result;
    result.reserve(source.size());
    bool changed = false;
    int32_t length = source.size();
    for (int32_t offset = 0; offset < length;) {
        int32_t start = offset;
        UChar32 scalar;
        U16_NEXT(source.data(), offset, length, scalar);
        int32_t kind = u_getIntPropertyValue(scalar, UCHAR_DECOMPOSITION_TYPE);
        if (kind == U_DT_WIDE || kind == U_DT_NARROW) {
            Units replacement = converted([&](UChar *output, int32_t capacity, UErrorCode *status) {
                return unorm2_normalize(compatibility, source.data() + start, offset - start,
                                       output, capacity, status);
            });
            result.insert(result.end(), replacement.begin(), replacement.end());
            changed = true;
        } else {
            result.insert(result.end(), source.begin() + start, source.begin() + offset);
        }
    }
    return changed ? normal(result, UNORM2_COMPOSE, false) : source;
}
Units foldDiacritics(const Units &source) {
    Units decomposed = normal(source, UNORM2_DECOMPOSE, false);
    Units result;
    result.reserve(decomposed.size());
    bool foldCluster = false, changed = false;
    int32_t length = decomposed.size();
    for (int32_t offset = 0; offset < length;) {
        int32_t start = offset;
        UChar32 scalar;
        U16_NEXT(decomposed.data(), offset, length, scalar);
        if (!u_hasBinaryProperty(scalar, UCHAR_GRAPHEME_EXTEND)) {
            // CF's folding range covers Roman, Greek and Cyrillic bases.
            foldCluster = scalar < 0x0510;
        } else if (foldCluster && u_hasBinaryProperty(scalar, UCHAR_DIACRITIC)) {
            changed = true;
            continue;
        }
        result.insert(result.end(), decomposed.begin() + start, decomposed.begin() + offset);
    }
    return changed ? normal(result, UNORM2_COMPOSE, false) : source;
}
using Collator = std::unique_ptr<UCollator, decltype(&ucol_close)>;
Collator collator(NSUInteger opts, id locale, bool numeric) {
    UErrorCode err = U_ZERO_ERROR;
    Collator col(ucol_open(localeName(locale), &err), ucol_close);
    checkUnicode(err);
    bool foldCase = opts & NSCaseInsensitiveSearch,
         foldAccent = opts & NSDiacriticInsensitiveSearch;
    ucol_setStrength(col.get(), foldAccent ? UCOL_PRIMARY
                                : foldCase ? UCOL_SECONDARY
                                           : UCOL_TERTIARY);
    ucol_setAttribute(col.get(), UCOL_CASE_LEVEL, foldAccent && !foldCase ? UCOL_ON : UCOL_OFF,
                      &err);
    ucol_setAttribute(col.get(), UCOL_NORMALIZATION_MODE, UCOL_ON, &err);
    if (numeric && (opts & NSNumericSearch))
        ucol_setAttribute(col.get(), UCOL_NUMERIC_COLLATION, UCOL_ON, &err);
    checkUnicode(err);
    return col;
}
NSRange missing() {
    return NSMakeRange(NSNotFound, 0);
}
NSRange locate(NSString *haystack, NSString *needle, NSUInteger opts, NSRange r, id locale) {
    if (!needle)
        mineRaise(NSInvalidArgumentException, @"Missing search string");
    Units hay = characters(haystack, r), pattern = characters(needle);
    if (pattern.empty() || hay.empty())
        return missing();
    bool backwards = opts & NSBackwardsSearch, anchored = opts & NSAnchoredSearch;
    int start = -1, length = 0;
    // Printable ASCII has no combining sequences or grapheme joins. Exact
    // search on an unlocalized pair therefore also satisfies canonical search.
    const auto printable = [](UChar c) { return c >= 0x20 && c <= 0x7e; };
    const bool exactASCII = !locale && !(opts & ~(NSAnchoredSearch | NSBackwardsSearch)) &&
        std::all_of(pattern.begin(), pattern.end(), printable) &&
        std::all_of(hay.begin(), hay.end(), printable);
    if (opts & NSRegularExpressionSearch) {
        UErrorCode err = U_ZERO_ERROR;
        std::unique_ptr<URegularExpression, decltype(&uregex_close)> re(
            uregex_open(ptr(pattern), pattern.size(),
                        opts & NSCaseInsensitiveSearch ? UREGEX_CASE_INSENSITIVE : 0, nullptr,
                        &err),
            uregex_close);
        if (U_FAILURE(err))
            return missing();
        uregex_setText(re.get(), ptr(hay), hay.size(), &err);
        while (uregex_findNext(re.get(), &err)) {
            int begin = uregex_start(re.get(), 0, &err), end = uregex_end(re.get(), 0, &err);
            if (!anchored || (backwards ? end == (int)hay.size() : begin == 0)) {
                start = begin;
                length = end - begin;
                if (!backwards)
                    break;
            }
        }
        checkUnicode(err);
    } else if (exactASCII || ((opts & NSLiteralSearch) &&
               !(opts & (NSCaseInsensitiveSearch | NSWidthInsensitiveSearch |
                         NSDiacriticInsensitiveSearch)))) {
        auto pos = backwards ? std::find_end(hay.begin(), hay.end(), pattern.begin(), pattern.end())
                             : std::search(hay.begin(), hay.end(), pattern.begin(), pattern.end());
        if (pos != hay.end()) {
            start = pos - hay.begin();
            length = pattern.size();
        }
    } else {
        auto col = collator(opts, locale, false);
        if (!locale && !(opts & (NSCaseInsensitiveSearch | NSWidthInsensitiveSearch |
                                 NSDiacriticInsensitiveSearch)))
            ucol_setStrength(col.get(), UCOL_IDENTICAL);
        UErrorCode err = U_ZERO_ERROR;
        std::unique_ptr<UStringSearch, decltype(&usearch_close)> search(
            usearch_openFromCollator(ptr(pattern), pattern.size(), ptr(hay), hay.size(), col.get(),
                                     nullptr, &err),
            usearch_close);
        checkUnicode(err);
        start = backwards ? usearch_last(search.get(), &err) : usearch_first(search.get(), &err);
        length = usearch_getMatchedLength(search.get());
        checkUnicode(err);
    }
    if (start < 0 || (anchored && (backwards ? size_t(start + length) != hay.size() : start != 0)))
        return missing();
    return NSMakeRange(r.location + (NSUInteger)start, length);
}
NSString *caseMap(NSString *s, id locale, int kind) {
    Units from = characters(s);
    const char *name = localeName(locale);
    return string(converted([&](UChar *out, int n, UErrorCode *err) {
        if (kind == 0)
            return u_strToLower(out, n, ptr(from), from.size(), name, err);
        if (kind == 1)
            return u_strToUpper(out, n, ptr(from), from.size(), name, err);
        return u_strToTitle(out, n, ptr(from), from.size(), nullptr, name, err);
    }));
}
NSUInteger replaceText(NSMutableString *out, NSString *needle, NSString *replacement,
                       NSUInteger opts, NSRange range) {
    mineCheckRange(range, out.length);
    if (!needle || !replacement)
        mineRaise(NSInvalidArgumentException, @"Missing replacement or search string");
    NSString *snapshot = [[out copy] autorelease];
    std::vector<NSRange> matches;
    NSRange remaining = range;
    bool backwards = opts & NSBackwardsSearch;
    while (remaining.length) {
        NSRange found = locate(snapshot, needle, opts, remaining, nil);
        if (found.location == NSNotFound)
            break;
        matches.push_back(found);
        if (opts & NSAnchoredSearch)
            break;
        if (backwards) {
            if (found.location == remaining.location)
                break;
            remaining.length = found.location - remaining.location - (found.length ? 0 : 1);
        } else {
            NSUInteger next = NSMaxRange(found) + (found.length ? 0 : 1);
            if (next >= NSMaxRange(remaining))
                break;
            remaining = NSMakeRange(next, NSMaxRange(remaining) - next);
        }
    }
    if (!backwards)
        std::reverse(matches.begin(), matches.end());
    NSString *stable = [[replacement copy] autorelease];
    for (auto found : matches)
        [out replaceCharactersInRange:found withString:stable];
    return matches.size();
}
} // namespace
// Caller supplies a zeroed array of length + 1. ICU reports boundaries in UTF-16.
void mineTextBreaks(const unichar *text, int32_t length, uint8_t *breaks) {
    UErrorCode status = U_ZERO_ERROR;
    std::unique_ptr<UBreakIterator, decltype(&ubrk_close)> it(
        ubrk_open(UBRK_LINE, nullptr, (const UChar *)text, length, &status), ubrk_close);
    checkUnicode(status);
    for (int32_t i = ubrk_first(it.get()); i != UBRK_DONE; i = ubrk_next(it.get()))
        breaks[i] = ubrk_getRuleStatus(it.get()) >= UBRK_LINE_HARD ? 2 : 1;
}
static bool lineTerminator(unichar c) {
    return c == '\n' || c == '\r' || c == 0x85 || c == 0x2028 || c == 0x2029;
}
@implementation NSString (NSStringTextOperations)
- (void)enumerateSubstringsInRange:(NSRange)range options:(NSStringEnumerationOptions)options
                        usingBlock:(void (^)(NSString *, NSRange, NSRange, BOOL *))block {
    mineCheckRange(range, self.length);
    if (!block || !range.length) return;
    const NSUInteger mode = options & 0xff;
    const bool reverse = (options & NSStringEnumerationReverse) != 0;
    Units units = characters(self, range);
    BOOL stop = NO;
    auto emit = [&](NSUInteger start, NSUInteger end, NSUInteger enclosingStart, NSUInteger enclosingEnd) {
        NSString *value = nil;
        if (!(options & NSStringEnumerationSubstringNotRequired))
            value = [NSString stringWithCharacters:(const unichar *)units.data() + start length:end - start];
        block(value, NSMakeRange(range.location + start, end - start),
              NSMakeRange(range.location + enclosingStart, enclosingEnd - enclosingStart), &stop);
    };
    if (mode == NSStringEnumerationByLines || mode == NSStringEnumerationByParagraphs) {
        auto separator = [&](UChar c) {
            return mode == NSStringEnumerationByLines ? lineTerminator(c) :
                c == '\r' || c == '\n' || c == 0x2029;
        };
        if (reverse) {
            NSUInteger end = units.size();
            while (end && !stop) {
                NSUInteger contents = end;
                if (separator(units[end - 1])) {
                    --contents;
                    if (contents && units[contents] == '\n' && units[contents - 1] == '\r') --contents;
                }
                NSUInteger start = contents;
                while (start && !separator(units[start - 1])) --start;
                emit(start, contents, start, end);
                end = start;
            }
        } else {
            NSUInteger start = 0;
            while (start < units.size() && !stop) {
                NSUInteger end = start;
                while (end < units.size() && !separator(units[end])) ++end;
                NSUInteger contents = end;
                if (end < units.size() && units[end++] == '\r' && end < units.size() && units[end] == '\n') ++end;
                emit(start, contents, start, end);
                start = end;
            }
        }
        return;
    }
    UBreakIteratorType type;
    switch (mode) {
    case NSStringEnumerationByWords: type = UBRK_WORD; break;
    case NSStringEnumerationBySentences: type = UBRK_SENTENCE; break;
    case NSStringEnumerationByComposedCharacterSequences:
    case NSStringEnumerationByCaretPositions:
    case NSStringEnumerationByDeletionClusters: type = UBRK_CHARACTER; break;
    default: mineRaise(NSInvalidArgumentException, @"Unknown substring enumeration mode"); return;
    }
    UErrorCode status = U_ZERO_ERROR;
    const char *locale = options & NSStringEnumerationLocalized ? NSLocale.currentLocale.localeIdentifier.UTF8String : "root";
    std::unique_ptr<UBreakIterator, decltype(&ubrk_close)> it(
        ubrk_open(type, locale, units.data(), (int32_t)units.size(), &status), ubrk_close);
    checkUnicode(status);
    int32_t edge = reverse ? ubrk_last(it.get()) : ubrk_first(it.get());
    while (!stop) {
        int32_t rule = reverse ? ubrk_getRuleStatus(it.get()) : 0;
        int32_t next = reverse ? ubrk_previous(it.get()) : ubrk_next(it.get());
        if (next == UBRK_DONE) break;
        if (!reverse) rule = ubrk_getRuleStatus(it.get());
        int32_t start = std::min(edge, next), end = std::max(edge, next);
        if (type != UBRK_WORD || rule >= UBRK_WORD_NONE_LIMIT)
            emit(start, end, start, end);
        edge = next;
    }
}
- (void)enumerateLinesUsingBlock:(void (^)(NSString *, BOOL *))block {
    if (block)
        [self enumerateSubstringsInRange:NSMakeRange(0, self.length) options:NSStringEnumerationByLines
            usingBlock:^(NSString *line, NSRange substring, NSRange enclosing, BOOL *stop) { block(line, stop); }];
}
- (void)getLineStart:(NSUInteger *)start end:(NSUInteger *)end contentsEnd:(NSUInteger *)contents forRange:(NSRange)r {
    NSUInteger length = self.length;
    mineCheckRange(r, length);
    if (start) {
        NSUInteger first = r.location;
        if (first && first < length && [self characterAtIndex:first] == '\n' &&
            [self characterAtIndex:first-1] == '\r') --first;
        while (first && !lineTerminator([self characterAtIndex:first-1])) --first;
        *start = first;
    }
    if (contents || end) {
        NSUInteger last = r.length ? NSMaxRange(r)-1 : r.location;
        while (last < length && !lineTerminator([self characterAtIndex:last])) ++last;
        if (last && last < length && [self characterAtIndex:last] == '\n' &&
            [self characterAtIndex:last-1] == '\r') --last;
        if (contents) *contents = last;
        if (end) {
            if (last < length && [self characterAtIndex:last++] == '\r' && last < length &&
                [self characterAtIndex:last] == '\n') ++last;
            *end = last;
        }
    }
}
- (NSRange)lineRangeForRange:(NSRange)r {
    NSUInteger first, end;
    [self getLineStart:&first end:&end contentsEnd:nullptr forRange:r];
    return NSMakeRange(first, end-first);
}
- (NSRange)rangeOfComposedCharacterSequenceAtIndex:(NSUInteger)i {
    mineCheckRange(NSMakeRange(i, 1), self.length);
    return [self rangeOfComposedCharacterSequencesForRange:NSMakeRange(i, 1)];
}
- (NSRange)rangeOfComposedCharacterSequencesForRange:(NSRange)r {
    return mine::text::composed(self, r);
}
- (NSComparisonResult)compare:(NSString *)s {
    return [self compare:s options:(NSStringCompareOptions)0];
}
- (NSComparisonResult)compare:(NSString *)s options:(NSStringCompareOptions)o {
    return [self compare:s options:o range:NSMakeRange(0, self.length) locale:nil];
}
- (NSComparisonResult)compare:(NSString *)s options:(NSStringCompareOptions)o range:(NSRange)r {
    return [self compare:s options:o range:r locale:nil];
}
- (NSComparisonResult)compare:(NSString *)s
                      options:(NSStringCompareOptions)o
                        range:(NSRange)r
                       locale:(id)locale {
    if (!s)
        mineRaise(NSInvalidArgumentException, @"Missing comparison string");
    Units left = characters(self, r), right = characters(s);
    int order;
    if (!locale && !(o & (NSCaseInsensitiveSearch | NSNumericSearch | NSDiacriticInsensitiveSearch |
                          NSWidthInsensitiveSearch))) {
        if (!(o & NSLiteralSearch)) {
            left = normal(left, UNORM2_DECOMPOSE, false);
            right = normal(right, UNORM2_DECOMPOSE, false);
        }
        order = u_strCompare(ptr(left), left.size(), ptr(right), right.size(), true);
    } else {
        auto c = collator(o, locale, true);
        order = ucol_strcoll(c.get(), ptr(left), left.size(), ptr(right), right.size());
        if (!order && (o & NSForcedOrderingSearch))
            order = u_strCompare(ptr(left), left.size(), ptr(right), right.size(), true);
    }
    return order < 0 ? NSOrderedAscending : order > 0 ? NSOrderedDescending : NSOrderedSame;
}
- (NSComparisonResult)caseInsensitiveCompare:(NSString *)s {
    return [self compare:s options:NSCaseInsensitiveSearch];
}
- (NSComparisonResult)localizedCompare:(NSString *)s {
    return [self compare:s
                 options:(NSStringCompareOptions)0
                   range:NSMakeRange(0, self.length)
                  locale:NSLocale.currentLocale];
}
- (NSComparisonResult)localizedCaseInsensitiveCompare:(NSString *)s {
    return [self compare:s
                 options:NSCaseInsensitiveSearch
                   range:NSMakeRange(0, self.length)
                  locale:NSLocale.currentLocale];
}
- (NSComparisonResult)localizedStandardCompare:(NSString *)s {
    return [self compare:s options:(NSStringCompareOptions)(NSCaseInsensitiveSearch|NSNumericSearch|
             NSWidthInsensitiveSearch|NSForcedOrderingSearch) range:NSMakeRange(0,self.length) locale:NSLocale.currentLocale];
}
- (NSString *)stringByFoldingWithOptions:(NSStringCompareOptions)options locale:(NSLocale *)locale {
    constexpr NSUInteger foldingOptions = NSCaseInsensitiveSearch | NSDiacriticInsensitiveSearch |
                                          NSWidthInsensitiveSearch;
    if (!(options & foldingOptions) || !self.length) return [[self copy] autorelease];
    Units units = characters(self);
    if (options & NSWidthInsensitiveSearch) units = foldWidth(units);
    if (options & NSCaseInsensitiveSearch) {
        char language[ULOC_LANG_CAPACITY];
        UErrorCode error = U_ZERO_ERROR;
        uloc_getLanguage(localeName(locale), language, sizeof(language), &error);
        bool turkic = U_SUCCESS(error) && (!strcmp(language, "tr") || !strcmp(language, "az"));
        if (turkic) units = normal(units, UNORM2_COMPOSE, false);
        units = converted([&](UChar *output, int32_t capacity, UErrorCode *status) {
            return u_strFoldCase(output, capacity, ptr(units), units.size(),
                                 turkic ? U_FOLD_CASE_EXCLUDE_SPECIAL_I : U_FOLD_CASE_DEFAULT, status);
        });
    }
    if (options & NSDiacriticInsensitiveSearch) units = foldDiacritics(units);
    return string(units);
}
- (NSRange)rangeOfString:(NSString *)s {
    return [self rangeOfString:s options:(NSStringCompareOptions)0];
}
- (NSRange)rangeOfString:(NSString *)s options:(NSStringCompareOptions)o {
    return locate(self, s, o, NSMakeRange(0, self.length), nil);
}
- (NSRange)rangeOfString:(NSString *)s options:(NSStringCompareOptions)o range:(NSRange)r {
    return locate(self, s, o, r, nil);
}
- (NSRange)rangeOfString:(NSString *)s
                 options:(NSStringCompareOptions)o
                   range:(NSRange)r
                  locale:(NSLocale *)locale {
    return locate(self, s, o, r, locale);
}
- (BOOL)containsString:(NSString *)s {
    return [self rangeOfString:s].location != NSNotFound;
}
- (BOOL)hasPrefix:(NSString *)s {
    return [self rangeOfString:s options:NSAnchoredSearch].location != NSNotFound;
}
- (BOOL)hasSuffix:(NSString *)s {
    return
        [self rangeOfString:s options:(NSStringCompareOptions)(NSAnchoredSearch | NSBackwardsSearch)].location != NSNotFound;
}
- (NSArray *)componentsSeparatedByString:(NSString *)separator {
    if (!separator)
        mineRaise(NSInvalidArgumentException, @"Missing separator");
    if (!separator.length)
        return @[ [[self copy] autorelease] ];
    NSMutableArray *items = [NSMutableArray array];
    NSUInteger pos = 0;
    while (pos <= self.length) {
        NSRange part = [self rangeOfString:separator
                                   options:NSLiteralSearch
                                     range:NSMakeRange(pos, self.length - pos)];
        if (part.location == NSNotFound) {
            [items addObject:[self substringFromIndex:pos]];
            break;
        }
        [items addObject:[self substringWithRange:NSMakeRange(pos, part.location - pos)]];
        pos = NSMaxRange(part);
    }
    return [[items copy] autorelease];
}
- (NSString *)stringByReplacingOccurrencesOfString:(NSString *)s withString:(NSString *)r {
    return [self stringByReplacingOccurrencesOfString:s
                                           withString:r
                                              options:(NSStringCompareOptions)0
                                                range:NSMakeRange(0, self.length)];
}
- (NSString *)stringByReplacingOccurrencesOfString:(NSString *)s
                                        withString:(NSString *)r
                                           options:(NSStringCompareOptions)o
                                             range:(NSRange)range {
    NSMutableString *out = [[self mutableCopy] autorelease];
    replaceText(out, s, r, o, range);
    return [[out copy] autorelease];
}
- (NSString *)stringByReplacingCharactersInRange:(NSRange)range withString:(NSString *)r {
    NSMutableString *out = [[self mutableCopy] autorelease];
    [out replaceCharactersInRange:range withString:r];
    return [[out copy] autorelease];
}
- (NSString *)uppercaseString {
    return caseMap(self, nil, 1);
}
- (NSString *)lowercaseString {
    return caseMap(self, nil, 0);
}
- (NSString *)capitalizedString {
    return caseMap(self, nil, 2);
}
- (NSString *)localizedUppercaseString {
    return [self uppercaseStringWithLocale:NSLocale.currentLocale];
}
- (NSString *)localizedLowercaseString {
    return [self lowercaseStringWithLocale:NSLocale.currentLocale];
}
- (NSString *)localizedCapitalizedString {
    return [self capitalizedStringWithLocale:NSLocale.currentLocale];
}
- (NSString *)uppercaseStringWithLocale:(NSLocale *)l {
    return caseMap(self, l, 1);
}
- (NSString *)lowercaseStringWithLocale:(NSLocale *)l {
    return caseMap(self, l, 0);
}
- (NSString *)capitalizedStringWithLocale:(NSLocale *)l {
    return caseMap(self, l, 2);
}
- (NSString *)precomposedStringWithCanonicalMapping {
    return string(normal(characters(self), UNORM2_COMPOSE, false));
}
- (NSString *)decomposedStringWithCanonicalMapping {
    return string(normal(characters(self), UNORM2_DECOMPOSE, false));
}
- (NSString *)precomposedStringWithCompatibilityMapping {
    return string(normal(characters(self), UNORM2_COMPOSE, true));
}
- (NSString *)decomposedStringWithCompatibilityMapping {
    return string(normal(characters(self), UNORM2_DECOMPOSE, true));
}
- (long long)longLongValue {
    const char *s = self.UTF8String;
    return s ? strtoll(s, NULL, 10) : 0;
}
- (NSInteger)integerValue {
    return (NSInteger)self.longLongValue;
}
- (int)intValue {
    long long n = self.longLongValue;
    return n > INT_MAX ? INT_MAX : n < INT_MIN ? INT_MIN : (int)n;
}
- (unsigned int)unsignedIntValue {
    long long value = self.longLongValue;
    return value <= 0 ? 0 : value > UINT_MAX ? UINT_MAX : (unsigned int)value;
}
- (double)doubleValue {
    const char *s = self.UTF8String;
    return s ? strtod(s, NULL) : 0;
}
- (float)floatValue {
    return (float)self.doubleValue;
}
- (BOOL)boolValue {
    NSUInteger i = 0, n = self.length;
    while (i < n && u_isUWhiteSpace([self characterAtIndex:i]))
        i++;
    if (i == n)
        return NO;
    unichar c = [self characterAtIndex:i++];
    if (c == 'Y' || c == 'y' || c == 'T' || c == 't')
        return YES;
    if (c == '+' || c == '-') {
        if (i == n)
            return NO;
        c = [self characterAtIndex:i++];
    }
    while (c == '0' && i < n)
        c = [self characterAtIndex:i++];
    return c >= '1' && c <= '9';
}
@end
@implementation NSMutableString (MineTextReplacement)
- (NSUInteger)replaceOccurrencesOfString:(NSString *)s
                              withString:(NSString *)r
                                 options:(NSStringCompareOptions)o
                                   range:(NSRange)range {
    return replaceText(self, s, r, o, range);
}
@end
