/* SPDX-License-Identifier: MIT */
#import "FoundationPrivate.h"
#import <Foundation/NSArray.h>
#import <Foundation/NSCharacterSet.h>
#import <Foundation/NSData.h>
#include <cstring>
#include <array>
#include <algorithm>
#include <string>
#include <unicode/uset.h>
#include <vector>
namespace {
using Text = std::vector<UChar>;
Text units(NSString *s) {
    if (s.length > INT32_MAX)
        mineRaise(NSRangeException, @"Character-set string is too large");
    Text v(s.length);
    if (s.length)
        [s getCharacters:(unichar *)v.data()];
    return v;
}
NSUInteger advance(NSString *s, NSUInteger i, NSUInteger end, uint32_t *point) {
    uint32_t c = [s characterAtIndex:i++];
    if (c >= 0xd800 && c <= 0xdbff && i < end) {
        uint32_t d = [s characterAtIndex:i];
        if (d >= 0xdc00 && d <= 0xdfff) {
            c = 0x10000 + ((c - 0xd800) << 10) + (d - 0xdc00);
            i++;
        }
    }
    *point = c;
    return i;
}
void checked(NSRange r) {
    mineCheckRange(r, 0x110000);
}
int nibble(unichar c) {
    if (c >= '0' && c <= '9')
        return c - '0';
    if (c >= 'a' && c <= 'f')
        return c - 'a' + 10;
    if (c >= 'A' && c <= 'F')
        return c - 'A' + 10;
    return -1;
}
void appendEscapedByte(std::string &out, uint8_t c) {
    constexpr char digits[] = "0123456789ABCDEF";
    out.push_back('%');
    out.push_back(digits[c >> 4]);
    out.push_back(digits[c & 15]);
}
} // namespace
@interface NSCharacterSet () {
  @protected
    USet *_set;
}
- (instancetype)mineInitWithSet:(USet *)set;
@end
@implementation NSCharacterSet
- (instancetype)init {
    return [self mineInitWithSet:uset_openEmpty()];
}
- (instancetype)mineInitWithSet:(USet *)set {
    if (!set) {
        [self release];
        mineRaise(NSMallocException, @"Could not allocate Unicode set");
    }
    if ((self = [super init]))
        _set = set;
    return self;
}
+ (instancetype)minePattern:(NSString *)s {
    auto v = units(s);
    UErrorCode err = U_ZERO_ERROR;
    USet *result = uset_openPattern(v.data(), v.size(), &err);
    if (U_FAILURE(err)) {
        if (result)
            uset_close(result);
        mineRaise(NSInternalInconsistencyException, @"Invalid Unicode property pattern");
    }
    return [[[self alloc] mineInitWithSet:result] autorelease];
}
+ (NSCharacterSet *)characterSetWithCharactersInString:(NSString *)s {
    USet *set = uset_openEmpty();
    auto v = units(s);
    if (!v.empty())
        uset_addAllCodePoints(set, v.data(), v.size());
    return [[[self alloc] mineInitWithSet:set] autorelease];
}
+ (NSCharacterSet *)characterSetWithRange:(NSRange)r {
    checked(r);
    USet *set = uset_openEmpty();
    if (r.length)
        uset_addRange(set, r.location, NSMaxRange(r) - 1);
    return [[[self alloc] mineInitWithSet:set] autorelease];
}
static constexpr size_t bitmapPlaneBytes = 8192;
+ (instancetype)characterSetWithBitmapRepresentation:(NSData *)data {
    if (![data isKindOfClass:NSData.class]) return nil;
    size_t length=data.length;
    if (length>bitmapPlaneBytes && ((length-bitmapPlaneBytes)%(1+bitmapPlaneBytes) ||
        (length-bitmapPlaneBytes)/(1+bitmapPlaneBytes)>16)) return nil;
    USet *set=uset_openEmpty();
    if (!set) mineRaise(NSMallocException, @"Could not allocate Unicode set");
    const uint8_t *bytes=(const uint8_t *)data.bytes;
    unsigned planes=0; size_t offset=0;
    while (offset<length) {
        unsigned plane=offset ? bytes[offset++] : 0;
        if (plane>16 || (planes & (1u<<plane))) { uset_close(set); return nil; }
        planes|=1u<<plane;
        size_t count=std::min(bitmapPlaneBytes,length-offset)*8, point=0;
        const uint8_t *bits=bytes+offset;
        while (point<count) {
            if (!(point&7) && !bits[point>>3]) {point+=8; continue;}
            if (!(bits[point>>3] & (1u<<(point&7)))) {point++;continue;}
            size_t first=point++;
            while (point<count && (bits[point>>3] & (1u<<(point&7)))) point++;
            uset_addRange(set,(plane<<16)+first,(plane<<16)+point-1);
        }
        offset+=count/8;
    }
    return [[[self alloc] mineInitWithSet:set] autorelease];
}
- (NSData *)bitmapRepresentation {
    std::array<std::vector<uint8_t>,17> planes;
    planes[0].resize(bitmapPlaneBytes);
    for (int32_t i=0,n=uset_getItemCount(_set); i<n; i++) {
        UChar32 lo=0, hi=0; UErrorCode status=U_ZERO_ERROR;
        if (uset_getItem(_set,i,&lo,&hi,nullptr,0,&status) || U_FAILURE(status)) break;
        for (unsigned plane=(unsigned)lo>>16;plane<=((unsigned)hi>>16);plane++) {
            auto &bits=planes[plane];bits.resize(bitmapPlaneBytes);
            unsigned base=plane<<16, first=std::max((unsigned)lo,base)-base;
            unsigned end=std::min((unsigned)hi+1,base+65536)-base;
            while (first<end && (first&7)) {bits[first>>3]|=1u<<(first&7);first++;}
            unsigned full=(end-first)/8;
            if (full) {memset(bits.data()+(first>>3),0xff,full);first+=8*full;}
            while(first<end) {bits[first>>3]|=1u<<(first&7);first++;}
        }
    }
    NSMutableData *result=[NSMutableData dataWithBytes:planes[0].data() length:bitmapPlaneBytes];
    for (uint8_t plane=1;plane<planes.size();plane++) if (!planes[plane].empty()) {
        [result appendBytes:&plane length:1];
        [result appendBytes:planes[plane].data() length:bitmapPlaneBytes];
    }
    return [[result copy] autorelease];
}
+ (NSCharacterSet *)decomposableCharacterSet { return [self minePattern:@"[:NFD_Quick_Check=No:]"]; }
#define PROPERTY(method, pattern)                                                                  \
    +(NSCharacterSet *)method {                                                                    \
        return [self minePattern:@pattern];                                                        \
    }
PROPERTY(alphanumericCharacterSet, "[[:L:][:M:][:N:]]")
    PROPERTY(letterCharacterSet, "[[:L:][:M:]]") PROPERTY(decimalDigitCharacterSet, "[:Nd:]")
        PROPERTY(uppercaseLetterCharacterSet, "[[:Lu:][:Lt:]]")
            PROPERTY(lowercaseLetterCharacterSet, "[:Ll:]")
                PROPERTY(capitalizedLetterCharacterSet, "[:Lt:]") PROPERTY(whitespaceCharacterSet,
                                                                           "[[:Zs:]\\u0009]")
                    PROPERTY(whitespaceAndNewlineCharacterSet, "[:White_Space:]")
                        PROPERTY(newlineCharacterSet, "[\\u000a-\\u000d\\u0085\\u2028\\u2029]")
                            PROPERTY(controlCharacterSet, "[[:Cc:][:Cf:]]")
                                PROPERTY(punctuationCharacterSet, "[:P:]")
                                    PROPERTY(nonBaseCharacterSet, "[:M:]")
                                        PROPERTY(symbolCharacterSet, "[:S:]")
                                            PROPERTY(illegalCharacterSet,
                                                     "[[:Cn:][:Cs:][:Noncharacter_Code_Point:]]") +
    (NSCharacterSet *)mineURLCharacters : (NSString *)extra {
    return
        [self characterSetWithCharactersInString:
                  [@"ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-._~!$&'()*+,;="
                      stringByAppendingString:extra]];
}
+ (NSCharacterSet *)URLUserAllowedCharacterSet {
    return [self mineURLCharacters:@""];
}
+ (NSCharacterSet *)URLPasswordAllowedCharacterSet {
    return [self mineURLCharacters:@""];
}
+ (NSCharacterSet *)URLHostAllowedCharacterSet {
    return [self mineURLCharacters:@"[]:"];
}
+ (NSCharacterSet *)URLPathAllowedCharacterSet {
    return [self mineURLCharacters:@":@/"];
}
+ (NSCharacterSet *)URLQueryAllowedCharacterSet {
    return [self mineURLCharacters:@":@/?"];
}
+ (NSCharacterSet *)URLFragmentAllowedCharacterSet {
    return self.URLQueryAllowedCharacterSet;
}
- (BOOL)characterIsMember:(unichar)c {
    return uset_contains(_set, c);
}
- (BOOL)longCharacterIsMember:(uint32_t)c {
    return c <= 0x10ffff && uset_contains(_set, c);
}
- (BOOL)hasMemberInPlane:(uint8_t)plane {
    if (plane > 16)
        return NO;
    UChar32 first = uint32_t(plane) << 16;
    for (int32_t i = 0, n = uset_getItemCount(_set); i < n; ++i) {
        UErrorCode status = U_ZERO_ERROR;
        UChar32 lo = 0, hi = 0;
        int32_t textLength = uset_getItem(_set, i, &lo, &hi, NULL, 0, &status);
        if (textLength || U_FAILURE(status) || lo > first + 65535)
            break;
        if (hi >= first)
            return YES;
    }
    return NO;
}
- (BOOL)isSupersetOfSet:(NSCharacterSet *)other {
    return other && uset_containsAll(_set, other->_set);
}
- (NSCharacterSet *)invertedSet {
    USet *copy = uset_cloneAsThawed(_set);
    uset_complement(copy);
    return [[[NSCharacterSet alloc] mineInitWithSet:copy] autorelease];
}
- (id)copyWithZone:(NSZone *)zone {
    return [self retain];
}
- (id)mutableCopyWithZone:(NSZone *)zone {
    return [[NSMutableCharacterSet alloc] mineInitWithSet:uset_cloneAsThawed(_set)];
}
- (BOOL)isEqual:(id)o {
    return [o isKindOfClass:NSCharacterSet.class] && uset_equals(_set, ((NSCharacterSet *)o)->_set);
}
- (NSUInteger)hash {
    return uset_size(_set);
}
- (void)dealloc {
    if (_set)
        uset_close(_set);
    [super dealloc];
}
@end
@implementation NSMutableCharacterSet
- (void)addCharactersInRange:(NSRange)r {
    checked(r);
    if (r.length)
        uset_addRange(_set, r.location, NSMaxRange(r) - 1);
}
- (void)removeCharactersInRange:(NSRange)r {
    checked(r);
    if (r.length)
        uset_removeRange(_set, r.location, NSMaxRange(r) - 1);
}
- (void)addCharactersInString:(NSString *)s {
    auto v = units(s);
    if (!v.empty())
        uset_addAllCodePoints(_set, v.data(), v.size());
}
- (void)removeCharactersInString:(NSString *)s {
    NSCharacterSet *remove = [NSCharacterSet characterSetWithCharactersInString:s];
    uset_removeAll(_set, remove->_set);
}
- (void)formUnionWithCharacterSet:(NSCharacterSet *)o {
    if (o)
        uset_addAll(_set, o->_set);
}
- (void)formIntersectionWithCharacterSet:(NSCharacterSet *)o {
    if (o)
        uset_retainAll(_set, o->_set);
    else
        uset_clear(_set);
}
- (void)invert {
    uset_complement(_set);
}
- (id)copyWithZone:(NSZone *)zone {
    return [[NSCharacterSet alloc] mineInitWithSet:uset_clone(_set)];
}
@end
@implementation NSString (NSStringCharacterSets)
- (NSRange)rangeOfCharacterFromSet:(NSCharacterSet *)set {
    return [self rangeOfCharacterFromSet:set options:(NSStringCompareOptions)0 range:NSMakeRange(0, self.length)];
}
- (NSRange)rangeOfCharacterFromSet:(NSCharacterSet *)set options:(NSStringCompareOptions)options {
    return [self rangeOfCharacterFromSet:set options:options range:NSMakeRange(0, self.length)];
}
- (NSRange)rangeOfCharacterFromSet:(NSCharacterSet *)set
                           options:(NSUInteger)options
                             range:(NSRange)range {
    mineCheckRange(range, self.length);
    NSRange found = NSMakeRange(NSNotFound, 0);
    NSUInteger end = NSMaxRange(range);
    BOOL backwards = options & NSBackwardsSearch;
    for (NSUInteger i = range.location; i < end;) {
        uint32_t cp;
        NSUInteger next = advance(self, i, end, &cp);
        if ([set longCharacterIsMember:cp] &&
            (!(options & NSAnchoredSearch) || (backwards ? next == end : i == range.location))) {
            found = NSMakeRange(i, next - i);
            if (!backwards)
                break;
        }
        i = next;
    }
    return found;
}
- (NSString *)stringByTrimmingCharactersInSet:(NSCharacterSet *)set {
    NSUInteger first = NSNotFound, last = 0, n = self.length;
    for (NSUInteger i = 0; i < n;) {
        uint32_t cp;
        NSUInteger next = advance(self, i, n, &cp);
        if (![set longCharacterIsMember:cp]) {
            if (first == NSNotFound)
                first = i;
            last = next;
        }
        i = next;
    }
    return first == NSNotFound ? @"" : [self substringWithRange:NSMakeRange(first, last - first)];
}
- (NSArray *)componentsSeparatedByCharactersInSet:(NSCharacterSet *)set {
    NSMutableArray *parts = [NSMutableArray array];
    NSUInteger start = 0, n = self.length;
    for (NSUInteger i = 0; i < n;) {
        uint32_t cp;
        NSUInteger next = advance(self, i, n, &cp);
        if ([set longCharacterIsMember:cp]) {
            [parts addObject:[self substringWithRange:NSMakeRange(start, i - start)]];
            start = next;
        }
        i = next;
    }
    [parts addObject:[self substringFromIndex:start]];
    return [[parts copy] autorelease];
}
- (NSString *)stringByAddingPercentEncodingWithAllowedCharacters:(NSCharacterSet *)set {
    if (!set)
        mineRaise(NSInvalidArgumentException, @"Missing URL character set");
    NSData *data = [self dataUsingEncoding:NSUTF8StringEncoding];
    if (!data)
        return nil;
    const uint8_t *bytes = (const uint8_t *)data.bytes;
    std::string result;
    for (NSUInteger i = 0; i < data.length; i++) {
        unsigned c = bytes[i];
        if (c < 128 && [set characterIsMember:c])
            result.push_back(c);
        else
            appendEscapedByte(result, c);
    }
    return [[[NSString alloc] initWithBytes:result.data()
                                     length:result.size()
                                   encoding:NSASCIIStringEncoding] autorelease];
}
- (NSString *)stringByAddingPercentEscapesUsingEncoding:(NSStringEncoding)encoding {
    constexpr char allowed[] = "-_.!~*'();/?:@&=+$,%#[]";
    std::string result;
    NSUInteger index = 0, length = self.length;
    while (index < length) {
        uint32_t scalar;
        const NSUInteger next = advance(self, index, length, &scalar);
        if ((scalar >= 'a' && scalar <= 'z') || (scalar >= 'A' && scalar <= 'Z') ||
            (scalar >= '0' && scalar <= '9') || (scalar && scalar < 128 && std::strchr(allowed, scalar))) {
            result.push_back(static_cast<char>(scalar));
        } else {
            NSData *bytes = [[self substringWithRange:NSMakeRange(index, next - index)] dataUsingEncoding:encoding];
            if (!bytes) return nil;
            const auto *data = static_cast<const uint8_t *>(bytes.bytes);
            for (NSUInteger byte = 0; byte < bytes.length; ++byte) appendEscapedByte(result, data[byte]);
        }
        index = next;
    }
    return [[[NSString alloc] initWithBytes:result.data() length:result.size() encoding:NSASCIIStringEncoding] autorelease];
}
- (NSString *)stringByReplacingPercentEscapesUsingEncoding:(NSStringEncoding)encoding {
    const NSUInteger length = self.length;
    NSUInteger index = 0, literal = 0;
    NSMutableString *decoded = nil;
    std::string bytes;
    while (index < length) {
        if ([self characterAtIndex:index] != '%') { ++index; continue; }
        if (!decoded) decoded = [NSMutableString string];
        if (literal < index) [decoded appendString:[self substringWithRange:NSMakeRange(literal, index - literal)]];
        bytes.clear();
        do {
            if (length - index < 3) return nil;
            const int high = nibble([self characterAtIndex:index + 1]);
            const int low = nibble([self characterAtIndex:index + 2]);
            if (high < 0 || low < 0) return nil;
            bytes.push_back(static_cast<char>((high << 4) | low));
            index += 3;
        } while (index < length && [self characterAtIndex:index] == '%');
        NSString *run = [[[NSString alloc] initWithBytes:bytes.data() length:bytes.size() encoding:encoding] autorelease];
        if (!run) return nil;
        [decoded appendString:run];
        literal = index;
    }
    if (!decoded) return [[self copy] autorelease];
    if (literal < length) [decoded appendString:[self substringFromIndex:literal]];
    return [[decoded copy] autorelease];
}
- (NSString *)stringByRemovingPercentEncoding {
    return [self stringByReplacingPercentEscapesUsingEncoding:NSUTF8StringEncoding];
}
@end
