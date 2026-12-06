/* SPDX-License-Identifier: MIT */
#import "FoundationPrivate.h"
#import <Foundation/NSData.h>
#import <Foundation/NSPropertyList.h>
#import <TargetConditionals.h>
#import <objc/objc-internal.h>
#import <objc/runtime.h>
#include <string.h>
#include <unicode/ucnv.h>
#include <unicode/ucnv_err.h>
#include <unicode/ustring.h>
#include <unicode/utf16.h>
#include <unicode/utf8.h>
#include <unicode/utrans.h>

NSStringTransform const NSStringTransformLatinToKatakana = @"Latin-Katakana";
NSStringTransform const NSStringTransformLatinToHiragana = @"Latin-Hiragana";
NSStringTransform const NSStringTransformLatinToHangul = @"Latin-Hangul";
NSStringTransform const NSStringTransformLatinToArabic = @"Latin-Arabic";
NSStringTransform const NSStringTransformLatinToHebrew = @"Latin-Hebrew";
NSStringTransform const NSStringTransformLatinToThai = @"Latin-Thai";
NSStringTransform const NSStringTransformLatinToCyrillic = @"Latin-Cyrillic";
NSStringTransform const NSStringTransformLatinToGreek = @"Latin-Greek";
NSStringTransform const NSStringTransformToLatin = @"Any-Latin";
NSStringTransform const NSStringTransformMandarinToLatin = @"Han-Latin";
NSStringTransform const NSStringTransformHiraganaToKatakana = @"Hiragana-Katakana";
NSStringTransform const NSStringTransformFullwidthToHalfwidth = @"Fullwidth-Halfwidth";
NSStringTransform const NSStringTransformToXMLHex = @"[^[:ASCII:]-[:C:]]; Any-Hex/XML";
NSStringTransform const NSStringTransformToUnicodeName = @"[^[:ASCII:]-[:C:]]; Any-Name";
NSStringTransform const NSStringTransformStripCombiningMarks = @"NFD; [:Mn:] Remove; NFC";
NSStringTransform const NSStringTransformStripDiacritics =
    @"NFD; [[[:Mn:]&[:Diacritic:]]-[:Grapheme_Link:]-[:ccc=0:]-[:ccc=8:]-[\\u0338]] Remove; NFC";

@interface NSString (MineInitialization)
- (id)mineInitializeObject;
@end
@interface MineOwnedString : NSString {
    void *_storage;
    NSUInteger _count;
    NSUInteger _cachedHash;
    BOOL _ascii;
}
- (instancetype)initWithASCIIBytes:(const unsigned char *)bytes length:(NSUInteger)length;
- (instancetype)initWithSubstringOf:(NSString *)source range:(NSRange)range;
@end
@interface NSTaggedPointerString : NSString
@end

/* This is the class of the descriptors emitted by clang in __DATA,__cfstring.
 * It cannot add any storage to that descriptor or mutate its retain count. */
@interface NSConstantString : NSString {
    uint32_t _flags;
    const void *_characters;
    NSUInteger _count;
}
@end

/* UTF8String may return storage valid until this thread's autorelease pool
 * drains. Each conversion has its own buffer; mutating the string cannot
 * invalidate a pointer already handed to native code. */
@interface MineStringBytes : NSObject {
  @public
    char *bytes;
}
@end
@implementation MineStringBytes
- (void)dealloc {
    free(bytes);
    [super dealloc];
}
@end

static unichar *snapshot(NSString *s, NSRange range) {
    mineCheckRange(range, s.length);
    unichar *buffer = mineAlloc(range.length, sizeof(*buffer));
    @try {
        [s getCharacters:buffer range:range];
    } @catch (id exception) {
        free(buffer);
        @throw;
    }
    return buffer;
}
static void requirePointer(const void *p, NSUInteger n) {
    if (n && !p)
        mineRaise(NSInvalidArgumentException, @"Missing string input");
}
static BOOL isASCII(const unsigned char *bytes, NSUInteger length) {
    for (NSUInteger i = 0; i < length; ++i)
        if (bytes[i] & 0x80)
            return NO;
    return YES;
}

#define MINE_STRING_ENCODINGS(ENTRY) \
    ENTRY(1, NULL, @"Western (ASCII)") \
    ENTRY(3, "EUC-JP", @"Japanese (EUC)") \
    ENTRY(4, NULL, @"Unicode (UTF-8)") \
    ENTRY(5, NULL, @"Western (ISO Latin 1)") \
    ENTRY(8, "Shift_JIS", @"Japanese (Shift JIS)") \
    ENTRY(9, "ISO-8859-2", @"Central European (ISO Latin 2)") \
    ENTRY(10, NULL, @"Unicode (UTF-16)") \
    ENTRY(11, "windows-1251", @"Cyrillic (Windows)") \
    ENTRY(12, "windows-1252", @"Western (Windows Latin 1)") \
    ENTRY(13, "windows-1253", @"Greek (Windows)") \
    ENTRY(14, "windows-1254", @"Turkish (Windows Latin 5)") \
    ENTRY(15, "windows-1250", @"Central European (Windows Latin 2)") \
    ENTRY(21, "ISO-2022-JP", @"Japanese (ISO 2022-JP)") \
    ENTRY(30, "macintosh", @"Western (Mac OS Roman)") \
    ENTRY(0x80000632u, "GB18030", @"Chinese Simplified (GB 18030)") \
    ENTRY(0x80000a03u, "Big5", @"Chinese Traditional (Big 5)") \
    ENTRY(0x8c000100u, "UTF-32", @"Unicode (UTF-32)") \
    ENTRY(0x90000100u, NULL, @"Unicode (UTF-16BE)") \
    ENTRY(0x94000100u, NULL, @"Unicode (UTF-16LE)") \
    ENTRY(0x98000100u, "UTF-32BE", @"Unicode (UTF-32BE)") \
    ENTRY(0x9c000100u, "UTF-32LE", @"Unicode (UTF-32LE)")

static const char *mineStringConverter(NSStringEncoding encoding) {
    switch (encoding) {
#define MINE_CONVERTER(value, converter, display) case value: return converter;
        MINE_STRING_ENCODINGS(MINE_CONVERTER)
#undef MINE_CONVERTER
    default: return NULL;
    }
}

static UConverter *mineOpenStringEncoder(const char *name, BOOL lossy) {
    if (!name) return NULL;
    UErrorCode status = U_ZERO_ERROR;
    UConverter *converter = ucnv_open(name, &status);
    if (!converter) return NULL;
    if (lossy) {
        const UChar replacement = '?';
        ucnv_setSubstString(converter, &replacement, 1, &status);
    } else {
        ucnv_setFromUCallBack(converter, UCNV_FROM_U_CALLBACK_STOP, NULL, NULL, NULL, &status);
    }
    if (U_SUCCESS(status)) return converter;
    ucnv_close(converter);
    return NULL;
}

static int32_t mineEncodedStringLength(UConverter *converter, const unichar *units, int32_t count) {
    UErrorCode status = U_ZERO_ERROR;
    int32_t length = ucnv_fromUChars(converter, NULL, 0, units, count, &status);
    return U_SUCCESS(status) || status == U_BUFFER_OVERFLOW_ERROR ? length : -1;
}

static char *mineEncodeString(const char *name, const unichar *units, NSUInteger count,
                              BOOL lossy, NSUInteger *length) {
    if (count > INT32_MAX) return NULL;
    UConverter *converter = mineOpenStringEncoder(name, lossy);
    if (!converter) return NULL;
    char *bytes = NULL;
    @try {
        int32_t needed = mineEncodedStringLength(converter, units, (int32_t)count);
        if (needed < 0) return NULL;
        bytes = mineAlloc((NSUInteger)needed + 4, 1);
        UErrorCode status = U_ZERO_ERROR;
        int32_t used = ucnv_fromUChars(converter, bytes, needed, units, (int32_t)count, &status);
        if (U_FAILURE(status)) {
            free(bytes);
            return NULL;
        }
        memset(bytes + used, 0, 4);
        *length = (NSUInteger)used;
        return bytes;
    } @finally {
        ucnv_close(converter);
    }
}

static unichar *mineDecodeString(const char *name, const char *bytes, NSUInteger length, NSUInteger *count) {
    if (!name || length > INT32_MAX) return NULL;
    UErrorCode status = U_ZERO_ERROR;
    UConverter *converter = ucnv_open(name, &status);
    if (!converter) return NULL;
    @try {
        ucnv_setToUCallBack(converter, UCNV_TO_U_CALLBACK_STOP, NULL, NULL, NULL, &status);
        int32_t needed = ucnv_toUChars(converter, NULL, 0, bytes ?: "", (int32_t)length, &status);
        if (U_FAILURE(status) && status != U_BUFFER_OVERFLOW_ERROR) return NULL;
        unichar *units = mineAlloc((NSUInteger)needed + 1, sizeof(*units));
        status = U_ZERO_ERROR;
        int32_t written = ucnv_toUChars(converter, units, needed, bytes ?: "", (int32_t)length, &status);
        if (U_FAILURE(status)) {
            free(units);
            return NULL;
        }
        *count = (NSUInteger)written;
        return units;
    } @finally {
        ucnv_close(converter);
    }
}

static NSUInteger mineGetEncodedPrefix(const char *name, const unichar *units, NSUInteger count,
                                       BOOL lossy, char *buffer, NSUInteger capacity, NSUInteger *used) {
    if (count > INT32_MAX) return 0;
    UConverter *converter = mineOpenStringEncoder(name, lossy);
    if (!converter) return 0;
    const NSUInteger limit = buffer ? MIN(capacity, (NSUInteger)INT32_MAX) : INT32_MAX;
    int32_t length = mineEncodedStringLength(converter, units, (int32_t)count);
    NSUInteger best = count;
    if (length < 0 || (NSUInteger)length > limit) {
        NSUInteger lower = 1, upper = count;
        best = 0;
        length = 0;
        while (lower <= upper) {
            const NSUInteger middle = lower + (upper - lower) / 2;
            NSUInteger prefix = middle;
            if (prefix < count && U16_IS_LEAD(units[prefix - 1]) && U16_IS_TRAIL(units[prefix]))
                --prefix;
            int32_t needed = mineEncodedStringLength(converter, units, (int32_t)prefix);
            if (needed >= 0 && (NSUInteger)needed <= limit) {
                best = prefix;
                length = needed;
                lower = middle + 1;
            } else {
                upper = middle - 1;
            }
        }
    }
    if (buffer && length) {
        UErrorCode status = U_ZERO_ERROR;
        ucnv_fromUChars(converter, buffer, length, units, (int32_t)best, &status);
        if (U_FAILURE(status)) {
            best = 0;
            length = 0;
        }
    }
    ucnv_close(converter);
    if (used) *used = (NSUInteger)length;
    return best;
}
static NSUInteger storedStringHash(const void *storage, NSUInteger count, BOOL oneByteUnits) {
    NSUInteger hash = count;
    if (oneByteUnits) {
        const unsigned char *bytes = storage;
        for (NSUInteger i = 0; i < count; ++i) hash = hash * 31 + bytes[i];
    } else {
        const unichar *units = storage;
        for (NSUInteger i = 0; i < count; ++i) hash = hash * 31 + units[i];
    }
    return hash;
}

/* A 60-bit objc4 payload holds eight 7-bit ASCII characters and their length.
 * The Objective-C runtime owns the tag encoding and pointer obfuscation. */
enum { TaggedStringLengthBits = 4, TaggedStringMaxLength = 8 };
static NSString *taggedASCIIString(const unsigned char *bytes, NSUInteger length) {
    if (length > TaggedStringMaxLength || !_objc_taggedPointersEnabled())
        return nil;
    uintptr_t payload = length;
    for (NSUInteger i = 0; i < length; ++i)
        payload |= (uintptr_t)bytes[i] << (TaggedStringLengthBits + i * 7);
    return (id)_objc_makeTaggedPointer(OBJC_TAG_NSString, payload);
}

@implementation NSString
- (NSString *)stringByApplyingTransform:(NSStringTransform)transform reverse:(BOOL)reverse {
    NSMutableString *result = [[self mutableCopy] autorelease];
    if (![result applyTransform:transform reverse:reverse range:NSMakeRange(0, self.length) updatedRange:NULL])
        return nil;
    return [[result copy] autorelease];
}
+ (void)initialize {
    if (self == [NSString class] && _objc_taggedPointersEnabled())
        _objc_registerTaggedPointerClass(OBJC_TAG_NSString, [NSTaggedPointerString class]);
}
- (const char *)mineDirectUTF8Bytes { return NULL; }
- (NSUInteger)mineEncodeUTF8:(NSRange)range lossByte:(uint8_t)lossByte
                      buffer:(uint8_t *)buffer capacity:(NSUInteger)capacity used:(NSUInteger *)used {
    NSUInteger units = 0, bytes = 0;
    while (units < range.length) {
        UChar32 scalar = [self characterAtIndex:range.location + units];
        NSUInteger step = 1;
        if (U16_IS_LEAD(scalar) && units + 1 < range.length) {
            unichar next = [self characterAtIndex:range.location + units + 1];
            if (U16_IS_TRAIL(next)) {
                scalar = U16_GET_SUPPLEMENTARY(scalar, next);
                step = 2;
            }
        }
        if (U16_IS_SURROGATE(scalar)) {
            if (!lossByte || bytes == capacity) break;
            if (buffer) buffer[bytes] = lossByte;
            ++bytes;
        } else {
            NSUInteger count = U8_LENGTH(scalar);
            if (count > capacity - bytes) break;
            if (buffer) {
                U8_APPEND_UNSAFE(buffer, bytes, scalar);
            } else {
                bytes += count;
            }
        }
        units += step;
    }
    *used = bytes;
    return units;
}

/* Swift's NSString ABI uses optional storage fast paths. A NULL result directs
 * the caller to public character/byte conversion without inventing storage. */
- (const char *)_fastCStringContents:(signed char)requiresTerminator {
    (void)requiresTerminator;
    const char *bytes=[self mineDirectUTF8Bytes];
    if(bytes)for(NSUInteger i=0;i<self.length;++i)if((uint8_t)bytes[i]>127)return NULL;
    return bytes;
}
- (const unichar *)_fastCharacterContents { return NULL; }
+ (id)newTaggedNSStringWithASCIIBytes_:(const uint8_t *)bytes length_:(NSUInteger)length {
    requirePointer(bytes,length);
    for(NSUInteger i=0;i<length;++i)
        if(bytes[i]&0x80)mineRaise(NSInvalidArgumentException,@"Non-ASCII Swift bridge input");
    return [[NSString alloc] initWithBytes:bytes length:length encoding:NSUTF8StringEncoding];
}

- (BOOL)getBytes:(void *)buffer maxLength:(NSUInteger)capacity usedLength:(NSUInteger *)used
         encoding:(NSStringEncoding)encoding options:(NSStringEncodingConversionOptions)options
            range:(NSRange)range remainingRange:(NSRange *)remaining {
    NSUInteger length=self.length;
    if(range.location>length || range.length>length-range.location)
        mineRaise(NSRangeException, @"String byte conversion range exceeds length");
    if(used)*used=0;
    if(remaining)*remaining=range;
    if(options&~(NSStringEncodingConversionAllowLossy|NSStringEncodingConversionExternalRepresentation))return NO;
    BOOL utf8=encoding==NSUTF8StringEncoding;
    BOOL ascii=encoding==NSASCIIStringEncoding, latin=encoding==NSISOLatin1StringEncoding;
    BOOL utf16=encoding==NSUTF16StringEncoding || encoding==NSUTF16LittleEndianStringEncoding || encoding==NSUTF16BigEndianStringEncoding;
    if (!utf8 && !ascii && !latin && !utf16) {
        const char *name = mineStringConverter(encoding);
        if (!name) return NO;
        if (encoding == 0x8c000100u && !(options & NSStringEncodingConversionExternalRepresentation))
            name = "UTF-32LE";
        unichar *characters = snapshot(self, range);
        NSUInteger converted = mineGetEncodedPrefix(name, characters, range.length,
            options & NSStringEncodingConversionAllowLossy, buffer, capacity, used);
        free(characters);
        if (remaining) *remaining = NSMakeRange(range.location + converted, range.length - converted);
        return range.length == 0 || converted != 0;
    }
    uint8_t *out=buffer;
    NSUInteger limit=out?capacity:(NSUInteger)-1, bytes=0, units=0;
    if(options&NSStringEncodingConversionExternalRepresentation) {
        const uint8_t utf8BOM[]={0xef,0xbb,0xbf};
        const uint8_t littleBOM[]={0xff,0xfe},bigBOM[]={0xfe,0xff};
        NSUInteger prefix=utf8?3:(utf16?2:0);
        if(prefix>limit)return NO;
        if(out && prefix)memcpy(out,utf8?utf8BOM:(encoding==NSUTF16BigEndianStringEncoding?bigBOM:littleBOM),prefix);
        bytes=prefix;
    }
    if(utf8) {
        NSUInteger payload=0;
        units=[self mineEncodeUTF8:range lossByte:(options&NSStringEncodingConversionAllowLossy)?'?':0
                           buffer:out?out+bytes:NULL capacity:limit-bytes used:&payload];
        bytes+=payload;
    } else while(units<range.length) {
        unichar first=[self characterAtIndex:range.location+units];
        NSUInteger step=1;
        BOOL pair=NO;
        unichar second=0;
        if(first>=0xd800 && first<=0xdbff && units+1<range.length) {
            second=[self characterAtIndex:range.location+units+1];
            if(second>=0xdc00 && second<=0xdfff){step=2;pair=YES;}
        }
        if(utf16) {
            if(step*2>limit-bytes)break;
            BOOL little=encoding!=NSUTF16BigEndianStringEncoding;
            if(out)for(NSUInteger i=0;i<step;++i) {
                unichar c=i?second:first;
                out[bytes+2*i]=(uint8_t)(little?c:c>>8);
                out[bytes+2*i+1]=(uint8_t)(little?c>>8:c);
            }
            bytes+=step*2;
        } else {
            unsigned maximum=ascii?127:255;
            BOOL representable=!pair && first<=maximum;
            if(!representable && !(options&NSStringEncodingConversionAllowLossy))break;
            if(bytes==limit)break;
            if(out)out[bytes]=representable?(uint8_t)first:'?';
            ++bytes;
        }
        units+=step;
    }
    if(used)*used=bytes;
    if(remaining)*remaining=NSMakeRange(range.location+units,range.length-units);
    return range.length==0 || units!=0;
}
- (id)mineInitializeObject {
    return [super init];
}
+ (instancetype)string {
    return [[[self alloc] init] autorelease];
}
+ (instancetype)stringWithString:(NSString *)s {
    return [[[self alloc] initWithString:s] autorelease];
}
+ (instancetype)stringWithUTF8String:(const char *)s {
    if (self == [NSString class] && s) {
        NSUInteger length = strnlen(s, TaggedStringMaxLength + 1);
        if (length <= TaggedStringMaxLength && isASCII((const unsigned char *)s, length)) {
            NSString *tagged = taggedASCIIString((const unsigned char *)s, length);
            if (tagged) return (id)tagged;
        }
    }
    return [[[self alloc] initWithUTF8String:s] autorelease];
}
+ (NSStringEncoding)defaultCStringEncoding {
    return NSUTF8StringEncoding;
}
+ (const NSStringEncoding *)availableStringEncodings {
#define MINE_AVAILABLE_ENCODING(value, converter, display) value,
    static const NSStringEncoding encodings[] = { MINE_STRING_ENCODINGS(MINE_AVAILABLE_ENCODING) 0 };
#undef MINE_AVAILABLE_ENCODING
    return encodings;
}
+ (NSString *)localizedNameOfStringEncoding:(NSStringEncoding)encoding {
    switch (encoding) {
#define MINE_DISPLAY_ENCODING(value, converter, display) case value: return display;
        MINE_STRING_ENCODINGS(MINE_DISPLAY_ENCODING)
#undef MINE_DISPLAY_ENCODING
    default: return [NSString stringWithFormat:@"Unknown encoding (%lu)", (unsigned long)encoding];
    }
}
+ (instancetype)stringWithCString:(const char *)s {
    return [self stringWithCString:s encoding:self.defaultCStringEncoding];
}
+ (instancetype)stringWithCString:(const char *)s encoding:(NSStringEncoding)e {
    return [[[self alloc] initWithCString:s encoding:e] autorelease];
}
- (instancetype)initWithCString:(const char *)s {
    return [self initWithCString:s encoding:[[self class] defaultCStringEncoding]];
}
- (instancetype)initWithCString:(const char *)s encoding:(NSStringEncoding)e {
    if (!s) {
        [self release];
        mineRaise(NSInvalidArgumentException, @"Missing C string");
    }
    NSUInteger n = 0;
    if (e == NSUTF16StringEncoding || e == NSUTF16LittleEndianStringEncoding ||
        e == NSUTF16BigEndianStringEncoding)
        while (s[n] || s[n + 1])
            n += 2;
    else
        n = strlen(s);
    return [self initWithBytes:s length:n encoding:e];
}
- (instancetype)initWithBytesNoCopy:(void *)p
                             length:(NSUInteger)n
                           encoding:(NSStringEncoding)e
                       freeWhenDone:(BOOL)owned {
    @try {
        return [self initWithBytes:p length:n encoding:e];
    } @finally {
        if (owned)
            free(p);
    }
}
- (instancetype)initWithBytesNoCopy:(void *)p
                             length:(NSUInteger)n
                           encoding:(NSStringEncoding)e
                        deallocator:(void (^)(void *, NSUInteger))deallocator {
    @try {
        return [self initWithBytes:p length:n encoding:e];
    } @finally {
        if (deallocator)
            deallocator(p, n);
    }
}
- (instancetype)initWithCharactersNoCopy:(unichar *)characters
                                  length:(NSUInteger)length
                            freeWhenDone:(BOOL)freeBuffer {
    @try {
        return [self initWithCharacters:characters length:length];
    } @finally {
        if (freeBuffer)
            free(characters);
    }
}
- (instancetype)initWithCharactersNoCopy:(unichar *)characters
                                  length:(NSUInteger)length
                             deallocator:(void (^)(unichar *, NSUInteger))deallocator {
    @try {
        return [self initWithCharacters:characters length:length];
    } @finally {
        if (deallocator)
            deallocator(characters, length);
    }
}
- (instancetype)initWithCStringNoCopy:(char *)bytes
                               length:(NSUInteger)length
                         freeWhenDone:(BOOL)freeBuffer {
    return [self initWithBytesNoCopy:bytes length:length encoding:[[self class] defaultCStringEncoding] freeWhenDone:freeBuffer];
}
+ (instancetype)stringWithCharacters:(const unichar *)s length:(NSUInteger)n {
    return [[[self alloc] initWithCharacters:s length:n] autorelease];
}
- (instancetype)init {
    if (object_getClass(self) == [NSString class])
        return [self initWithCharacters:NULL length:0];
    return [super init];
}
- (instancetype)initWithCharacters:(const unichar *)s length:(NSUInteger)n {
    [self release];
    return (id)[[MineOwnedString alloc] initWithCharacters:s length:n];
}
- (instancetype)initWithString:(NSString *)s {
    if (!s) {
        [self release];
        mineRaise(NSInvalidArgumentException, @"Missing string");
    }
    NSUInteger n = s.length;
    unichar *units = snapshot(s, NSMakeRange(0, n));
    @try {
        return [self initWithCharacters:units length:n];
    } @finally {
        free(units);
    }
}
- (instancetype)initWithUTF8String:(const char *)s {
    if (!s) {
        [self release];
        mineRaise(NSInvalidArgumentException, @"Missing UTF-8 string");
    }
    return [self initWithBytes:s length:strlen(s) encoding:NSUTF8StringEncoding];
}
- (instancetype)initWithBytes:(const void *)buf
                       length:(NSUInteger)n
                     encoding:(NSStringEncoding)encoding {
    if (!buf && n) {
        [self release];
        mineRaise(NSInvalidArgumentException, @"Missing encoded bytes");
    }
    const unsigned char *bytes = buf;
    if (n <= INT32_MAX && object_getClass(self) == [NSString class] &&
        (encoding == NSUTF8StringEncoding || encoding == NSASCIIStringEncoding ||
         encoding == NSISOLatin1StringEncoding) &&
        isASCII(bytes, n)) {
        NSString *tagged = taggedASCIIString(bytes, n);
        [self release];
        if (tagged) return (id)tagged;
        return (id)[[MineOwnedString alloc] initWithASCIIBytes:bytes length:n];
    }
    NSUInteger count;
    unichar *units = NULL;
    if (encoding == NSUTF8StringEncoding) {
        if (n > INT32_MAX) {
            [self release];
            return nil;
        }
        int32_t written = 0;
        UErrorCode error = U_ZERO_ERROR;
        units = mineAlloc(n, sizeof(*units));
        u_strFromUTF8(units, (int32_t)n, &written, n ? (const char *)buf : "", (int32_t)n, &error);
        if (U_FAILURE(error)) {
            free(units);
            [self release];
            return nil;
        }
        count = (NSUInteger)written;
    } else if (encoding == NSASCIIStringEncoding || encoding == NSISOLatin1StringEncoding) {
        units = mineAlloc(n, sizeof(*units));
        for (NSUInteger i = 0; i < n; i++) {
            if (encoding == NSASCIIStringEncoding && bytes[i] > 127) {
                free(units);
                [self release];
                return nil;
            }
            units[i] = bytes[i];
        }
        count = n;
    } else if (encoding == NSUTF16StringEncoding || encoding == NSUTF16BigEndianStringEncoding ||
               encoding == NSUTF16LittleEndianStringEncoding) {
        if (n % 2) {
            [self release];
            return nil;
        }
        /* An external UTF-16 byte stream without a BOM defaults to big endian. */
        BOOL little = encoding == NSUTF16LittleEndianStringEncoding;
        if (encoding == NSUTF16StringEncoding && n >= 2) {
            if ((bytes[0] == 0xfe && bytes[1] == 0xff) || (bytes[0] == 0xff && bytes[1] == 0xfe)) {
                little = bytes[0] == 0xff;
                bytes += 2;
                n -= 2;
            }
        }
        count = n / 2;
        units = mineAlloc(count, sizeof(*units));
        for (NSUInteger i = 0; i < count; i++, bytes += 2)
            units[i] = little ? bytes[0] | (bytes[1] << 8) : (bytes[0] << 8) | bytes[1];
    } else if (encoding == 0x8c000100u || encoding == 0x98000100u || encoding == 0x9c000100u) {
        /* NSUTF32StringEncoding, NSUTF32BigEndianStringEncoding, NSUTF32LittleEndianStringEncoding */
        if (n % 4) {
            [self release];
            return nil;
        }
        BOOL little = encoding != 0x98000100u;
        if (encoding == 0x8c000100u && n >= 4) {
            if (bytes[0] == 0x00 && bytes[1] == 0x00 && bytes[2] == 0xfe && bytes[3] == 0xff) {
                little = NO; bytes += 4; n -= 4;
            } else if (bytes[0] == 0xff && bytes[1] == 0xfe && bytes[2] == 0x00 && bytes[3] == 0x00) {
                little = YES; bytes += 4; n -= 4;
            }
        }
        NSUInteger scalars = n / 4;
        units = mineAlloc(scalars * 2, sizeof(*units));
        count = 0;
        for (NSUInteger i = 0; i < scalars; i++, bytes += 4) {
            uint32_t cp = little
                ? ((uint32_t)bytes[0] | ((uint32_t)bytes[1] << 8) | ((uint32_t)bytes[2] << 16) | ((uint32_t)bytes[3] << 24))
                : (((uint32_t)bytes[0] << 24) | ((uint32_t)bytes[1] << 16) | ((uint32_t)bytes[2] << 8) | (uint32_t)bytes[3]);
            if (cp <= 0xFFFFu && !(cp >= 0xD800u && cp <= 0xDFFFu)) {
                units[count++] = (unichar)cp;
            } else if (cp >= 0x10000u && cp <= 0x10FFFFu) {
                cp -= 0x10000u;
                units[count++] = (unichar)(0xD800u + (cp >> 10));
                units[count++] = (unichar)(0xDC00u + (cp & 0x3FFu));
            } else {
                free(units);
                [self release];
                return nil;
            }
        }
    } else {
        units = mineDecodeString(mineStringConverter(encoding), buf, n, &count);
        if (!units) {
            [self release];
            return nil;
        }
    }
    @try {
        return [self initWithCharacters:units length:count];
    } @finally {
        free(units);
    }
}
- (NSUInteger)length {
    mineRaise(NSInternalInconsistencyException, @"String subclass must implement length");
}
- (unichar)characterAtIndex:(NSUInteger)i {
    mineRaise(NSInternalInconsistencyException,
              @"String subclass must implement characterAtIndex:");
}
- (void)getCharacters:(unichar *)p {
    [self getCharacters:p range:NSMakeRange(0, self.length)];
}
- (void)getCharacters:(unichar *)p range:(NSRange)r {
    mineCheckRange(r, self.length);
    requirePointer(p, r.length);
    for (NSUInteger i = 0; i < r.length; i++)
        p[i] = [self characterAtIndex:r.location + i];
}
- (NSString *)description {
    return self;
}
- (id)copyWithZone:(NSZone *)zone {
    return [self retain];
}
- (id)mutableCopyWithZone:(NSZone *)zone {
    return [[NSMutableString alloc] initWithString:self];
}
- (BOOL)isEqualToString:(NSString *)other {
    if (self == other)
        return YES;
    NSUInteger n = self.length;
    if (!other || n != other.length)
        return NO;
    for (NSUInteger pos = 0; pos < n;) {
        unichar l[128], r[128];
        NSRange slice = NSMakeRange(pos, n - pos < 128 ? n - pos : 128);
        [self getCharacters:l range:slice];
        [other getCharacters:r range:slice];
        if (memcmp(l, r, slice.length * sizeof(*l)))
            return NO;
        pos += slice.length;
    }
    return YES;
}
- (BOOL)isEqual:(id)other {
    return self == other ||
           ([other isKindOfClass:[NSString class]] && [self isEqualToString:other]);
}
- (NSUInteger)hash {
    NSUInteger n = self.length, h = n;
    for (NSUInteger i = 0; i < n; i++)
        h = h * 31 + [self characterAtIndex:i];
    return h;
}
- (NSString *)substringWithRange:(NSRange)r {
    mineCheckRange(r, self.length);
    if (!r.length)
        return @"";
    if (r.length <= TaggedStringMaxLength) {
        unichar units[TaggedStringMaxLength];
        unsigned char bytes[TaggedStringMaxLength];
        [self getCharacters:units range:r];
        NSUInteger i = 0;
        for (; i < r.length && units[i] <= 0x7f; ++i)
            bytes[i] = (unsigned char)units[i];
        if (i == r.length) {
            NSString *tagged = taggedASCIIString(bytes, r.length);
            if (tagged) return tagged;
        }
        return [[[MineOwnedString alloc] initWithCharacters:units length:r.length] autorelease];
    }
    return [[[MineOwnedString alloc] initWithSubstringOf:self range:r] autorelease];
}
- (NSString *)substringFromIndex:(NSUInteger)i {
    NSUInteger n = self.length;
    mineCheckRange(NSMakeRange(i, 0), n);
    return [self substringWithRange:NSMakeRange(i, n - i)];
}
- (NSString *)substringToIndex:(NSUInteger)i {
    return [self substringWithRange:NSMakeRange(0, i)];
}
- (NSString *)stringByPaddingToLength:(NSUInteger)length withString:(NSString *)padding startingAtIndex:(NSUInteger)index {
    NSUInteger prefix = self.length;
    if (length <= prefix) return [self substringToIndex:length];
    NSUInteger period = padding.length;
    if (!period) mineRaise(NSInvalidArgumentException, @"Padding requires a nonempty string");
    if (index >= period) mineRaise(NSRangeException, @"Padding index outside string");
    unichar *units = mineAlloc(length, sizeof(*units));
    @try {
        [self getCharacters:units range:NSMakeRange(0, prefix)];
        NSUInteger remaining = length - prefix;
        NSUInteger tail = MIN(remaining, period - index);
        [padding getCharacters:units + prefix range:NSMakeRange(index, tail)];
        NSUInteger filled = tail;
        if (filled < remaining && index) {
            NSUInteger head = MIN(index, remaining - filled);
            [padding getCharacters:units + prefix + filled range:NSMakeRange(0, head)];
            filled += head;
        }
        while (filled < remaining) {
            NSUInteger chunk = MIN(filled, remaining - filled);
            memcpy(units + prefix + filled, units + prefix, chunk * sizeof(*units));
            filled += chunk;
        }
        return [NSString stringWithCharacters:units length:length];
    } @finally {
        free(units);
    }
}
- (NSString *)stringByAppendingString:(NSString *)other {
    if (!other)
        mineRaise(NSInvalidArgumentException, @"Missing string to append");
    NSUInteger n = self.length, m = other.length;
    if (m > SIZE_MAX - n)
        mineRaise(NSMallocException, @"String is too long");
    unichar *units = mineAlloc(n + m, sizeof(*units));
    @try {
        [self getCharacters:units range:NSMakeRange(0, n)];
        [other getCharacters:units + n range:NSMakeRange(0, m)];
        return [NSString stringWithCharacters:units length:n + m];
    } @finally {
        free(units);
    }
}
/* Produce exact bytes without a terminator; caller owns the returned allocation. */
- (char *)mineEncode:(NSStringEncoding)encoding count:(NSUInteger *)out {
    NSUInteger n = self.length;
    unichar *units = snapshot(self, NSMakeRange(0, n));
    char *bytes = NULL;
    @try {
        if (encoding == NSUTF8StringEncoding) {
            if (n > INT32_MAX)
                return NULL;
            int32_t count = 0;
            UErrorCode error = U_ZERO_ERROR;
            u_strToUTF8(NULL, 0, &count, units, (int32_t)n, &error);
            if (U_FAILURE(error) && error != U_BUFFER_OVERFLOW_ERROR)
                return NULL;
            bytes = mineAlloc((NSUInteger)count + 1, 1);
            error = U_ZERO_ERROR;
            u_strToUTF8(bytes, count, &count, units, (int32_t)n, &error);
            if (U_FAILURE(error)) {
                free(bytes);
                return NULL;
            }
            *out = count;
        } else if (encoding == NSASCIIStringEncoding || encoding == NSISOLatin1StringEncoding) {
            bytes = mineAlloc(n + 1, 1);
            unsigned max = encoding == NSASCIIStringEncoding ? 127 : 255;
            for (NSUInteger i = 0; i < n; i++) {
                if (units[i] > max) {
                    free(bytes);
                    return NULL;
                }
                bytes[i] = (char)units[i];
            }
            *out = n;
        } else if (encoding == NSUTF16StringEncoding ||
                   encoding == NSUTF16BigEndianStringEncoding ||
                   encoding == NSUTF16LittleEndianStringEncoding) {
            if (n > (SIZE_MAX - 4) / 2)
                return NULL;
            BOOL little = encoding != NSUTF16BigEndianStringEncoding;
            NSUInteger p = 0;
            bytes = mineAlloc(2 * n + 4, 1);
            if (encoding == NSUTF16StringEncoding) {
                bytes[p++] = (char)0xff;
                bytes[p++] = (char)0xfe;
            }
            for (NSUInteger i = 0; i < n; i++) {
                bytes[p++] = (char)(little ? units[i] : units[i] >> 8);
                bytes[p++] = (char)(little ? units[i] >> 8 : units[i]);
            }
            *out = p;
            bytes[p + 1] = 0;
        } else {
            return mineEncodeString(mineStringConverter(encoding), units, n, NO, out);
        }
        bytes[*out] = 0;
        return bytes;
    } @finally {
        free(units);
    }
}
- (const char *)UTF8String {
    return [self cStringUsingEncoding:NSUTF8StringEncoding];
}
- (const char *)cStringUsingEncoding:(NSStringEncoding)e {
    NSUInteger n = 0;
    char *bytes = [self mineEncode:e count:&n];
    if (!bytes)
        return NULL;
    MineStringBytes *owner = [[MineStringBytes new] autorelease];
    owner->bytes = bytes;
    return bytes;
}
- (NSUInteger)maximumLengthOfBytesUsingEncoding:(NSStringEncoding)e {
    NSUInteger n = self.length;
    if (e == NSASCIIStringEncoding || e == NSISOLatin1StringEncoding)
        return n;
    NSUInteger scale = e == NSUTF8StringEncoding ? 3 : 2;
    if (scale == 2 && e != NSUTF16StringEncoding && e != NSUTF16LittleEndianStringEncoding &&
        e != NSUTF16BigEndianStringEncoding) {
        const char *name = mineStringConverter(e);
        UConverter *converter = mineOpenStringEncoder(name, NO);
        if (!converter) return 0;
        scale = (NSUInteger)ucnv_getMaxCharSize(converter);
        ucnv_close(converter);
        // Stateful encodings can emit a final shift sequence.
        return n > (NSUIntegerMax - scale) / scale ? NSUIntegerMax : n * scale + scale;
    }
    NSUInteger bom = e == NSUTF16StringEncoding ? 2 : 0;
    return n > (NSUIntegerMax - bom) / scale ? NSUIntegerMax : n * scale + bom;
}
- (NSUInteger)lengthOfBytesUsingEncoding:(NSStringEncoding)encoding {
    if (encoding == NSUTF16StringEncoding)
        return self.length * sizeof(unichar);
    NSUInteger n = 0;
    free([self mineEncode:encoding count:&n]);
    if (encoding == 0x8c000100u && n >= 4) n -= 4;
    return n;
}
- (BOOL)getCString:(char *)buffer maxLength:(NSUInteger)max encoding:(NSStringEncoding)encoding {
    NSUInteger n = 0;
    char *bytes = [self mineEncode:encoding count:&n];
    NSUInteger end =
        (encoding == NSUTF16StringEncoding || encoding == NSUTF16LittleEndianStringEncoding ||
         encoding == NSUTF16BigEndianStringEncoding)
            ? 2
            : 1;
    if (encoding == 0x8c000100u || encoding == 0x98000100u || encoding == 0x9c000100u) end = 4;
    BOOL ok = buffer && bytes && max >= end && n <= max - end;
    if (ok)
        memcpy(buffer, bytes, n + end);
    free(bytes);
    return ok;
}
@end

@implementation NSString (NSStringData)
- (instancetype)initWithData:(NSData *)data encoding:(NSStringEncoding)encoding {
    return [self initWithBytes:data.bytes length:data.length encoding:encoding];
}
- (id)propertyList {
    NSData *data = [self dataUsingEncoding:NSUTF8StringEncoding];
    NSError *error = nil;
    id value = data ? [NSPropertyListSerialization propertyListWithData:data
                    options:NSPropertyListImmutable format:NULL error:&error] : nil;
    if (!value)
        mineRaise(NSParseErrorException, error.localizedDescription ?: @"Cannot parse property list");
    return value;
}
- (NSData *)dataUsingEncoding:(NSStringEncoding)encoding {
    return [self dataUsingEncoding:encoding allowLossyConversion:NO];
}
- (BOOL)canBeConvertedToEncoding:(NSStringEncoding)encoding {
    return [self dataUsingEncoding:encoding allowLossyConversion:NO] != nil;
}
- (NSData *)dataUsingEncoding:(NSStringEncoding)encoding allowLossyConversion:(BOOL)lossy {
    NSUInteger length = 0;
    char *bytes = [self mineEncode:encoding count:&length];
    if (bytes)
        return [NSData dataWithBytesNoCopy:bytes length:length freeWhenDone:YES];
    const char *converter = lossy ? mineStringConverter(encoding) : NULL;
    if (converter) {
        unichar *characters = snapshot(self, NSMakeRange(0, self.length));
        @try {
            bytes = mineEncodeString(converter, characters, self.length, YES, &length);
            return bytes ? [NSData dataWithBytesNoCopy:bytes length:length freeWhenDone:YES] : nil;
        } @finally {
            free(characters);
        }
    }
    if (lossy && (encoding == NSASCIIStringEncoding || encoding == NSISOLatin1StringEncoding)) {
        /* Reuse the public conversion walk so a surrogate pair consumes one
         * replacement byte, exactly as getBytes: reports for the same input. */
        NSRange range = NSMakeRange(0, self.length), remaining;
        NSUInteger used = 0;
        if (![self getBytes:NULL maxLength:0 usedLength:&length encoding:encoding
                    options:NSStringEncodingConversionAllowLossy range:range remainingRange:&remaining] || remaining.length)
            return nil;
        unsigned char *out = mineAlloc(length, 1);
        if (![self getBytes:out maxLength:length usedLength:&used encoding:encoding
                    options:NSStringEncodingConversionAllowLossy range:range remainingRange:&remaining] || remaining.length) {
            free(out);
            return nil;
        }
        return [NSData dataWithBytesNoCopy:out length:used freeWhenDone:YES];
    }
    return nil;
}
@end
@implementation MineOwnedString
- (NSUInteger)hash {
    NSUInteger value = __atomic_load_n(&_cachedHash, __ATOMIC_RELAXED);
    if (!value) {
        value = storedStringHash(_storage, _count, _ascii);
        __atomic_store_n(&_cachedHash, value, __ATOMIC_RELAXED);
    }
    return value;
}
- (const unichar *)_fastCharacterContents { return _ascii ? NULL : _storage; }
- (const char *)mineDirectUTF8Bytes { return _ascii ? _storage : NULL; }
- (const char *)_fastCStringContents:(signed char)requiresTerminator {
    (void)requiresTerminator;
    return [self mineDirectUTF8Bytes];
}
- (instancetype)initWithASCIIBytes:(const unsigned char *)bytes length:(NSUInteger)length {
    if ((self = [super mineInitializeObject])) {
        unsigned char *storage = mineAlloc(length + 1, 1);
        if (length)
            memcpy(storage, bytes, length);
        storage[length] = 0;
        _storage = storage;
        _count = length;
        _ascii = YES;
    }
    return self;
}
- (instancetype)initWithCharacters:(const unichar *)s length:(NSUInteger)n {
    if ((self = [super mineInitializeObject])) {
        if (!s && n) {
            [self release];
            mineRaise(NSInvalidArgumentException, @"Missing UTF-16 input");
        }
        _storage = mineAlloc(n, sizeof(*s));
        _count = n;
        if (n)
            memcpy(_storage, s, n * sizeof(*s));
    }
    return self;
}
- (instancetype)initWithSubstringOf:(NSString *)source range:(NSRange)range {
    if ((self = [super mineInitializeObject])) {
        @try {
            _storage = mineAlloc(range.length, sizeof(unichar));
            [source getCharacters:_storage range:range];
            _count = range.length;
        } @catch (id exception) {
            [self release];
            @throw;
        }
    }
    return self;
}
- (NSUInteger)length {
    return _count;
}
- (unichar)characterAtIndex:(NSUInteger)i {
    mineCheckRange(NSMakeRange(i, 1), _count);
    return _ascii ? ((const unsigned char *)_storage)[i] : ((const unichar *)_storage)[i];
}
- (void)getCharacters:(unichar *)p range:(NSRange)r {
    mineCheckRange(r, _count);
    requirePointer(p, r.length);
    if (_ascii) {
        const unsigned char *bytes = _storage;
        for (NSUInteger i = 0; i < r.length; ++i)
            p[i] = bytes[r.location + i];
    } else if (r.length)
        memcpy(p, (const unichar *)_storage + r.location, r.length * sizeof(*p));
}
- (const char *)cStringUsingEncoding:(NSStringEncoding)encoding {
    if (_ascii && (encoding == NSUTF8StringEncoding || encoding == NSASCIIStringEncoding ||
                   encoding == NSISOLatin1StringEncoding))
        return _storage;
    return [super cStringUsingEncoding:encoding];
}
- (void)dealloc {
    free(_storage);
    [super dealloc];
}
@end

@implementation NSTaggedPointerString
- (NSUInteger)hash {
    uintptr_t payload = _objc_getTaggedPointerValue(self);
    NSUInteger count = payload & ((1u << TaggedStringLengthBits) - 1);
    NSUInteger hash = count;
    payload >>= TaggedStringLengthBits;
    for (NSUInteger i = 0; i < count; ++i, payload >>= 7)
        hash = hash * 31 + (payload & 0x7f);
    return hash;
}
- (NSUInteger)length {
    return _objc_getTaggedPointerValue(self) & ((1u << TaggedStringLengthBits) - 1);
}
- (unichar)characterAtIndex:(NSUInteger)index {
    mineCheckRange(NSMakeRange(index, 1), self.length);
    return (_objc_getTaggedPointerValue(self) >> (TaggedStringLengthBits + index * 7)) & 0x7f;
}
- (void)getCharacters:(unichar *)characters range:(NSRange)range {
    mineCheckRange(range, self.length);
    requirePointer(characters, range.length);
    uintptr_t payload = _objc_getTaggedPointerValue(self) >> (TaggedStringLengthBits + range.location * 7);
    for (NSUInteger i = 0; i < range.length; ++i, payload >>= 7)
        characters[i] = payload & 0x7f;
}
- (const char *)cStringUsingEncoding:(NSStringEncoding)encoding {
    if (encoding != NSUTF8StringEncoding && encoding != NSASCIIStringEncoding &&
        encoding != NSISOLatin1StringEncoding)
        return [super cStringUsingEncoding:encoding];
    uintptr_t payload = _objc_getTaggedPointerValue(self);
    NSUInteger length = payload & ((1u << TaggedStringLengthBits) - 1);
    MineStringBytes *owner = [[MineStringBytes new] autorelease];
    owner->bytes = mineAlloc(length + 1, 1);
    payload >>= TaggedStringLengthBits;
    for (NSUInteger i = 0; i < length; ++i, payload >>= 7)
        owner->bytes[i] = payload & 0x7f;
    owner->bytes[length] = 0;
    return owner->bytes;
}
- (NSUInteger)lengthOfBytesUsingEncoding:(NSStringEncoding)encoding {
    if (encoding == NSUTF8StringEncoding || encoding == NSASCIIStringEncoding ||
        encoding == NSISOLatin1StringEncoding)
        return self.length;
    return [super lengthOfBytesUsingEncoding:encoding];
}
@end

@implementation NSConstantString
- (NSUInteger)hash {
    return storedStringHash(_characters, _count, !(_flags & 0x10));
}
- (void)getCharacters:(unichar *)output range:(NSRange)range {
    mineCheckRange(range, _count);
    requirePointer(output, range.length);
    if (!range.length) return;
    if (_flags & 0x10) {
        memcpy(output, (const unichar *)_characters + range.location,
               range.length * sizeof(*output));
    } else {
        const unsigned char *bytes = (const unsigned char *)_characters + range.location;
        for (NSUInteger i = 0; i < range.length; ++i) output[i] = bytes[i];
    }
}
- (const char *)mineDirectUTF8Bytes {
    return (_flags & 0x10) ? NULL : (const char *)_characters;
}
- (NSUInteger)length {
    return _count;
}
- (unichar)characterAtIndex:(NSUInteger)i {
    mineCheckRange(NSMakeRange(i, 1), _count);
    return (_flags & 0x10) ? ((const unichar *)_characters)[i]
                           : ((const unsigned char *)_characters)[i];
}
- (const char *)UTF8String {
    return (_flags & 0x10) ? [super UTF8String] : (const char *)_characters;
}
- (instancetype)retain {
    return self;
}
- (oneway void)release {
}
- (instancetype)autorelease {
    return self;
}
- (NSUInteger)retainCount {
    return NSUIntegerMax;
}
- (BOOL)allowsWeakReference {
    return YES;
}
- (BOOL)retainWeakReference {
    return YES;
}
@end

@implementation NSMutableString {
    unichar *_units;
    NSUInteger _count, _capacity;
}
+ (instancetype)stringWithCapacity:(NSUInteger)n {
    return [[[self alloc] initWithCapacity:n] autorelease];
}
- (instancetype)init {
    return [self initWithCapacity:0];
}
- (instancetype)initWithCapacity:(NSUInteger)n {
    if ((self = [super mineInitializeObject])) {
        _units = mineAlloc(n, sizeof(*_units));
        _capacity = n;
    }
    return self;
}
- (instancetype)initWithCharacters:(const unichar *)s length:(NSUInteger)n {
    if (!s && n) {
        [self release];
        mineRaise(NSInvalidArgumentException, @"Missing UTF-16 input");
    }
    if ((self = [self initWithCapacity:n])) {
        if (n)
            memcpy(_units, s, n * sizeof(*s));
        _count = n;
    }
    return self;
}
- (NSUInteger)length {
    return _count;
}
- (unichar)characterAtIndex:(NSUInteger)i {
    mineCheckRange(NSMakeRange(i, 1), _count);
    return _units[i];
}
- (void)getCharacters:(unichar *)p range:(NSRange)r {
    mineCheckRange(r, _count);
    requirePointer(p, r.length);
    if (r.length)
        memcpy(p, _units + r.location, r.length * sizeof(*p));
}
- (id)copyWithZone:(NSZone *)zone {
    return [[NSString alloc] initWithString:self];
}
- (void)replaceCharactersInRange:(NSRange)r withString:(NSString *)s {
    if (!s)
        mineRaise(NSInvalidArgumentException, @"Missing replacement string");
    mineCheckRange(r, _count);
    NSUInteger m = s.length, base = _count - r.length;
    if (m > SIZE_MAX / sizeof(*_units) - base)
        mineRaise(NSMallocException, @"String is too long");
    /* Capture the replacement before moving storage: s may be self. */
    unichar *replacement = snapshot(s, NSMakeRange(0, m));
    @try {
        NSUInteger total = base + m;
        if (total > _capacity) {
            NSUInteger capacity =
                _capacity <= SIZE_MAX / sizeof(*_units) / 2 ? _capacity * 2 : _capacity;
            if (capacity < total)
                capacity = total;
            unichar *space = mineAlloc(capacity, sizeof(*space));
            memcpy(space, _units, _count * sizeof(*space));
            free(_units);
            _units = space;
            _capacity = capacity;
        }
        memmove(_units + r.location + m, _units + NSMaxRange(r),
                (_count - NSMaxRange(r)) * sizeof(*_units));
        if (m)
            memcpy(_units + r.location, replacement, m * sizeof(*_units));
        _count = total;
    } @finally {
        free(replacement);
    }
}
- (void)appendString:(NSString *)s {
    [self replaceCharactersInRange:NSMakeRange(self.length, 0) withString:s];
}
- (void)setString:(NSString *)s {
    [self replaceCharactersInRange:NSMakeRange(0, self.length) withString:s];
}
- (BOOL)applyTransform:(NSStringTransform)transform reverse:(BOOL)reverse range:(NSRange)range
          updatedRange:(NSRangePointer)updatedRange {
    NSUInteger size = self.length;
    if (![transform isKindOfClass:NSString.class] || !transform.length ||
        transform.length > INT32_MAX || size >= INT32_MAX ||
        range.location > size || range.length > size - range.location) return NO;

    NSMutableData *identifier = [NSMutableData dataWithLength:transform.length * sizeof(UChar)];
    [transform getCharacters:identifier.mutableBytes];
    UErrorCode error = U_ZERO_ERROR;
    UTransliterator *translator = utrans_openU(identifier.bytes, (int32_t)transform.length,
        reverse ? UTRANS_REVERSE : UTRANS_FORWARD, NULL, 0, NULL, &error);
    if (U_FAILURE(error) || !translator) {
        if (translator) utrans_close(translator);
        return NO;
    }
    @try {
        int32_t capacity = size < 255 ? 256 : (int32_t)size + 1;
        NSMutableData *storage = [NSMutableData data];
        for (;;) {
            storage.length = (NSUInteger)capacity * sizeof(UChar);
            UChar *buffer = storage.mutableBytes;
            [self getCharacters:buffer range:NSMakeRange(0, size)];
            int32_t length = (int32_t)size;
            int32_t limit = (int32_t)NSMaxRange(range);
            error = U_ZERO_ERROR;
            utrans_transUChars(translator, buffer, &length, capacity, (int32_t)range.location, &limit, &error);
            if (length >= capacity && length < INT32_MAX) {
                capacity = length + 1;
                continue;
            }
            if (U_FAILURE(error) || limit < (int32_t)range.location || limit > length) return NO;
            NSUInteger count = (NSUInteger)limit - range.location;
            NSString *replacement = [NSString stringWithCharacters:buffer + range.location length:count];
            if (!replacement) return NO;
            [self replaceCharactersInRange:range withString:replacement];
            if (updatedRange) *updatedRange = NSMakeRange(range.location, count);
            return YES;
        }
    } @finally {
        utrans_close(translator);
    }
}
- (void)deleteCharactersInRange:(NSRange)r {
    [self replaceCharactersInRange:r withString:@""];
}
- (void)insertString:(NSString *)s atIndex:(NSUInteger)i {
    [self replaceCharactersInRange:NSMakeRange(i, 0) withString:s];
}
- (void)dealloc {
    free(_units);
    [super dealloc];
}
@end
