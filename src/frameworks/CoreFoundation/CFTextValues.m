/* SPDX-License-Identifier: MIT -- public string/URL bridges and UTF32 decoding. */
#import <CoreFoundation/CoreFoundation.h>
#import <Foundation/NSString.h>
#import <Foundation/NSURL.h>
#import <Foundation/NSData.h>
#import <Foundation/NSLocale.h>
#import <Foundation/NSCharacterSet.h>
#import <Foundation/NSArray.h>
#import <Foundation/NSDictionary.h>
#import <Foundation/NSFileManager.h>
#import <Foundation/NSValue.h>
#import "CFPrivate.h"
#include <CoreServices/Files.h>
#include <dispatch/dispatch.h>
#include <dlfcn.h>
#include <stdlib.h>
#include <string.h>
#include <limits.h>
#include <unicode/ucnv.h>
@interface NSString (MineCFStringStorage)
- (const unichar *)_fastCharacterContents;
@end
Boolean CFEqual(CFTypeRef a,CFTypeRef b) { return a==b || [(id)a isEqual:(id)b]; }
CFStringRef __CFStringMakeConstantString(const char *bytes) {
    if (!bytes) return NULL;
    if (!*bytes) return CFSTR("");
    @autoreleasepool {
        NSString *decoded = (NSString *)CFStringCreateWithCString(NULL, bytes, kCFStringEncodingMacRoman);
        if (!decoded) return NULL;
        static NSMutableDictionary *constants;
        static dispatch_once_t once;
        dispatch_once(&once, ^{ constants = [NSMutableDictionary new]; });
        NSString *constant;
        @synchronized(constants) {
            constant = constants[decoded];
            if (!constant) {
                constants[decoded] = decoded;
                constant = decoded;
            }
        }
        [decoded release];
        return (CFStringRef)constant;
    }
}
void CFStringGetLineBounds(CFStringRef string, CFRange range, CFIndex *start, CFIndex *end, CFIndex *contentsEnd) {
    NSUInteger first, last, contents;
    [(NSString *)string getLineStart:start ? &first : NULL end:end ? &last : NULL
                         contentsEnd:contentsEnd ? &contents : NULL forRange:NSMakeRange(range.location, range.length)];
    if (start) *start = (CFIndex)first;
    if (end) *end = (CFIndex)last;
    if (contentsEnd) *contentsEnd = (CFIndex)contents;
}
// ABI pairs shared by the historical NSString encoding values.
static const struct {
    CFStringEncoding cf;
    unsigned long ns;
} nativeEncodings[] = {
    {kCFStringEncodingASCII, 1}, {0x0b01, 2}, {0x0920, 3},
    {kCFStringEncodingUTF8, 4}, {kCFStringEncodingISOLatin1, 5},
    {0x0021, 6}, {0x0bff, 7}, {0x0420, 8}, {0x0202, 9},
    {kCFStringEncodingUTF16, 10}, {0x0502, 11}, {0x0500, 12},
    {0x0503, 13}, {0x0504, 14}, {0x0501, 15}, {0x0820, 21}, {0, 30},
};
static const uint32_t encodedCFValue = UINT32_C(0x80000000);

unsigned long CFStringConvertEncodingToNSStringEncoding(CFStringEncoding encoding) {
    encoding &= ~encodedCFValue;
    for (size_t i = 0; i < sizeof(nativeEncodings) / sizeof(nativeEncodings[0]); ++i)
        if (nativeEncodings[i].cf == encoding)
            return nativeEncodings[i].ns;
    return encoding | encodedCFValue;
}

CFStringEncoding CFStringConvertNSStringEncodingToEncoding(unsigned long encoding) {
    if (encoding & encodedCFValue)
        return (CFStringEncoding)(encoding & (encodedCFValue - 1u));
    for (size_t i = 0; i < sizeof(nativeEncodings) / sizeof(nativeEncodings[0]); ++i)
        if (nativeEncodings[i].ns == encoding)
            return nativeEncodings[i].cf;
    return kCFStringEncodingInvalidId;
}

CFStringRef CFStringCreateWithBytes(CFAllocatorRef allocator,const UInt8 *bytes,CFIndex length,CFStringEncoding encoding,Boolean external) {
    if(!mineCFSystemAllocator(allocator) || length<0 || (length && !bytes))return NULL;
    NSUInteger count=(NSUInteger)length;
    if (encoding == kCFStringEncodingMacRoman) {
        if (count > INT32_MAX) return NULL;
        UErrorCode status = U_ZERO_ERROR;
        UConverter *converter = ucnv_open("macintosh", &status);
        if (!converter) return NULL;
        UniChar *units = count ? malloc(count * sizeof(UniChar)) : NULL;
        if (count && !units) { ucnv_close(converter); return NULL; }
        int32_t used = ucnv_toUChars(converter, (UChar *)units, (int32_t)count,
                                   (const char *)bytes, (int32_t)count, &status);
        ucnv_close(converter);
        CFStringRef result = U_SUCCESS(status) ?
            (CFStringRef)[[NSString alloc] initWithCharacters:units length:(NSUInteger)used] : NULL;
        free(units);
        return result;
    }
    if(encoding==kCFStringEncodingUTF32 || encoding==kCFStringEncodingUTF32LE || encoding==kCFStringEncodingUTF32BE) {
        if(count%4 || count/4>NSUIntegerMax/(2*sizeof(UniChar)))return NULL;
        BOOL little=encoding==kCFStringEncodingUTF32LE || (encoding==kCFStringEncodingUTF32 && !external);
        if(external && count>=4) {
            if(bytes[0]==0xff && bytes[1]==0xfe && !bytes[2] && !bytes[3]){little=YES;bytes+=4;count-=4;}
            else if(!bytes[0] && !bytes[1] && bytes[2]==0xfe && bytes[3]==0xff){little=NO;bytes+=4;count-=4;}
        }
        UniChar *units=count?malloc(count):NULL;if(count && !units)return NULL;
        NSUInteger used=0;
        for(NSUInteger i=0;i<count;i+=4) {
            uint32_t scalar=little?(uint32_t)bytes[i]|((uint32_t)bytes[i+1]<<8)|((uint32_t)bytes[i+2]<<16)|((uint32_t)bytes[i+3]<<24):((uint32_t)bytes[i]<<24)|((uint32_t)bytes[i+1]<<16)|((uint32_t)bytes[i+2]<<8)|bytes[i+3];
            if(scalar>0x10ffff || (scalar>=0xd800 && scalar<=0xdfff)){free(units);return NULL;}
            if(scalar<0x10000)units[used++]=(UniChar)scalar;
            else {scalar-=0x10000;units[used++]=(UniChar)(0xd800+(scalar>>10));units[used++]=(UniChar)(0xdc00+(scalar&1023));}
        }
        CFStringRef result=(CFStringRef)[[NSString alloc] initWithCharacters:units length:used];free(units);return result;
    }
    NSStringEncoding native;
    switch(encoding) {
    case kCFStringEncodingUTF8:native=NSUTF8StringEncoding;
        if(external && count>=3 && bytes[0]==0xef && bytes[1]==0xbb && bytes[2]==0xbf){bytes+=3;count-=3;}break;
    case kCFStringEncodingASCII:native=NSASCIIStringEncoding;break;
    case kCFStringEncodingISOLatin1:native=NSISOLatin1StringEncoding;break;
    case kCFStringEncodingUnicode:native=external?NSUTF16StringEncoding:NSUTF16LittleEndianStringEncoding;break;
    case kCFStringEncodingUTF16BE:native=NSUTF16BigEndianStringEncoding;break;
    case kCFStringEncodingUTF16LE:native=NSUTF16LittleEndianStringEncoding;break;
    default:return NULL;
    }
    return (CFStringRef)[[NSString alloc] initWithBytes:bytes length:count encoding:native];
}
CFStringRef CFStringCreateFromExternalRepresentation(CFAllocatorRef allocator, CFDataRef data, CFStringEncoding encoding) {
    if (![(id)data isKindOfClass:NSData.class]) return NULL;
    return CFStringCreateWithBytes(allocator, CFDataGetBytePtr(data), CFDataGetLength(data), encoding, true);
}
CFDataRef CFStringCreateExternalRepresentation(CFAllocatorRef allocator, CFStringRef string,
                                               CFStringEncoding encoding, UInt8 lossByte) {
    if (!mineCFSystemAllocator(allocator) || ![(id)string isKindOfClass:NSString.class] ||
        CFStringGetMaximumSizeForEncoding(0,encoding)<0) return NULL;
    CFIndex length = CFStringGetLength(string), bytes = 0, used = 0;
    CFRange range = CFRangeMake(0, length);
    if (CFStringGetBytes(string, range, encoding, lossByte, false, NULL, 0, &bytes) != length) return NULL;
    /* Keep the compact ASCII UTF-8 representation free of a redundant BOM. */
    Boolean external = encoding != kCFStringEncodingUTF8 || bytes != length;
    if (external && CFStringGetBytes(string, range, encoding, lossByte, true, NULL, 0, &bytes) != length) return NULL;
    UInt8 *buffer = malloc(bytes ? (size_t)bytes : 1);
    if (!buffer) return NULL;
    if (CFStringGetBytes(string, range, encoding, lossByte, external, buffer, bytes, &used) != length) {
        free(buffer);
        return NULL;
    }
    return (CFDataRef)[[NSData alloc] initWithBytesNoCopy:buffer length:(NSUInteger)used freeWhenDone:YES];
}
static Boolean supportedDeallocator(CFAllocatorRef allocator) { return mineCFSystemAllocator(allocator) || allocator==kCFAllocatorNull; }
CFStringRef CFStringCreateWithFileSystemRepresentation(CFAllocatorRef allocator, const char *path) {
    if (!path) return NULL;
    return CFStringCreateWithCString(allocator, path, kCFStringEncodingUTF8);
}
CFStringRef CFStringCreateWithBytesNoCopy(CFAllocatorRef allocator,const UInt8 *bytes,CFIndex count,
                                         CFStringEncoding encoding,Boolean external,CFAllocatorRef deallocator) {
    CFStringRef result = CFStringCreateWithBytes(allocator,bytes,count,encoding,external);
    if (result && bytes && deallocator != kCFAllocatorNull) CFAllocatorDeallocate(deallocator,(void *)bytes);
    return result;
}
CFStringRef CFStringCreateWithCStringNoCopy(CFAllocatorRef allocator,const char *bytes,CFStringEncoding encoding,CFAllocatorRef deallocator) {
    if(!bytes || !supportedDeallocator(deallocator))return NULL;
    CFStringRef result=CFStringCreateWithBytes(allocator,(const UInt8 *)bytes,strlen(bytes),encoding,0);
    if(result && deallocator!=kCFAllocatorNull)CFAllocatorDeallocate(deallocator,(void *)bytes);
    return result;
}
CFStringRef CFStringCreateWithPascalStringNoCopy(CFAllocatorRef allocator,const UInt8 *bytes,CFStringEncoding encoding,CFAllocatorRef deallocator) {
    if (!bytes || !supportedDeallocator(deallocator)) return NULL;
    CFStringRef result = CFStringCreateWithBytes(allocator, bytes + 1, bytes[0], encoding, false);
    if (result && deallocator != kCFAllocatorNull) CFAllocatorDeallocate(deallocator, (void *)bytes);
    return result;
}
CFStringRef CFStringCreateWithCharacters(CFAllocatorRef allocator, const UniChar *units, CFIndex count) {
    if (!mineCFSystemAllocator(allocator) || count < 0 || (count && !units)) return NULL;
    return (CFStringRef)[[NSString alloc] initWithCharacters:units length:(NSUInteger)count];
}
CFStringRef CFStringCreateWithCharactersNoCopy(CFAllocatorRef allocator,const UniChar *units,CFIndex count,CFAllocatorRef deallocator) {
    if (!supportedDeallocator(deallocator)) return NULL;
    CFStringRef result = CFStringCreateWithCharacters(allocator, units, count);
    if(result && deallocator!=kCFAllocatorNull)CFAllocatorDeallocate(deallocator,(void *)units);
    return result;
}
UniChar CFStringGetCharacterAtIndex(CFStringRef string,CFIndex index) { return [(NSString *)string characterAtIndex:(NSUInteger)index]; }
void CFStringGetCharacters(CFStringRef string, CFRange range, UniChar *units) {
    [(NSString *)string getCharacters:units range:NSMakeRange(range.location, range.length)];
}
const UniChar *CFStringGetCharactersPtr(CFStringRef string) {
    return [(NSString *)string _fastCharacterContents];
}
CFStringEncoding CFStringGetFastestEncoding(CFStringRef string) {
    if (!string) return kCFStringEncodingMacRoman;
    return [(NSString *)string _fastCharacterContents] ? kCFStringEncodingUnicode : kCFStringEncodingUTF8;
}
static NSStringCompareOptions nativeStringOptions(CFStringCompareFlags options) {
    NSStringCompareOptions native = options & (kCFCompareCaseInsensitive | kCFCompareBackwards | kCFCompareAnchored |
        kCFCompareNumerically | kCFCompareDiacriticInsensitive | kCFCompareWidthInsensitive | kCFCompareForcedOrdering);
    return options & kCFCompareNonliteral ? native : native | NSLiteralSearch;
}
static NSLocale *stringLocale(CFStringCompareFlags options, CFLocaleRef explicitLocale) {
    return explicitLocale ? (NSLocale *)explicitLocale : ((options & kCFCompareLocalized) ? NSLocale.currentLocale : nil);
}
CFComparisonResult CFStringCompareWithOptionsAndLocale(CFStringRef a, CFStringRef b, CFRange range,
                                                       CFStringCompareFlags options, CFLocaleRef locale) {
    return [(NSString *)a compare:(NSString *)b options:nativeStringOptions(options)
                            range:NSMakeRange(range.location, range.length) locale:stringLocale(options, locale)];
}
CFComparisonResult CFStringCompareWithOptions(CFStringRef a, CFStringRef b, CFRange range, CFStringCompareFlags options) {
    return CFStringCompareWithOptionsAndLocale(a, b, range, options, NULL);
}
CFComparisonResult CFStringCompare(CFStringRef a, CFStringRef b, CFOptionFlags options) {
    return CFStringCompareWithOptions(a, b, CFRangeMake(0, CFStringGetLength(a)), options);
}
Boolean CFStringHasPrefix(CFStringRef string,CFStringRef prefix) { return [(NSString *)string hasPrefix:(NSString *)prefix]; }
Boolean CFStringHasSuffix(CFStringRef string,CFStringRef suffix) { return [(NSString *)string hasSuffix:(NSString *)suffix]; }
CFURLRef CFURLCreateFromFileSystemRepresentation(CFAllocatorRef allocator,const UInt8 *bytes,CFIndex count,Boolean directory) {
    if(!mineCFSystemAllocator(allocator) || count<0 || (count && !bytes))return NULL;
    @autoreleasepool {
        NSString *path=[[[NSString alloc] initWithBytes:bytes length:(NSUInteger)count encoding:NSUTF8StringEncoding] autorelease];
        return path?(CFURLRef)[[NSURL alloc] initFileURLWithPath:path isDirectory:directory]:NULL;
    }
}
CFStringRef CFURLCopyFileSystemPath(CFURLRef url,CFURLPathStyle style) {
    return style==kCFURLPOSIXPathStyle?(CFStringRef)[[(NSURL *)url path] copy]:NULL;
}
CFURLRef CFURLCreateFromFSRef(CFAllocatorRef allocator,const struct FSRef *reference) {
    if (!mineCFSystemAllocator(allocator) || !reference) return NULL;
    static OSStatus (*makePath)(const FSRef *,UInt8 *,uint32_t);
    static dispatch_once_t once;
    dispatch_once(&once,^{
        void *library = dlopen("/System/Library/Frameworks/CoreServices.framework/Versions/A/CoreServices",RTLD_LAZY | RTLD_LOCAL);
        if (library) makePath = (OSStatus (*)(const FSRef *,UInt8 *,uint32_t))dlsym(library,"FSRefMakePath");
    });
    UInt8 path[PATH_MAX];
    if (!makePath || makePath(reference,path,sizeof(path))) return NULL;
    NSString *string = [NSString stringWithUTF8String:(const char *)path];
    BOOL directory = NO;
    [NSFileManager.defaultManager fileExistsAtPath:string isDirectory:&directory];
    return (CFURLRef)[[NSURL alloc] initFileURLWithPath:string isDirectory:directory];
}
void CFURLClearResourcePropertyCache(CFURLRef url) { [(NSURL *)url removeAllCachedResourceValues]; }
void CFURLClearResourcePropertyCacheForKey(CFURLRef url,CFStringRef key) {
    if (key) [(NSURL *)url removeCachedResourceValueForKey:(NSString *)key];
}

static NSString *percentEscape(NSString *source,NSCharacterSet *leave,NSCharacterSet *force,
                               CFStringEncoding encoding,BOOL urlData,BOOL spaces) {
    NSMutableString *output = nil;
    NSStringEncoding native = CFStringConvertEncodingToNSStringEncoding(encoding);
    static const char hex[] = "0123456789ABCDEF";
    NSUInteger length = source.length, mark = 0;
    for (NSUInteger index=0; index<length;) {
        unichar first = [source characterAtIndex:index];
        uint32_t scalar = first;
        NSUInteger width = 1;
        if (first >= 0xd800 && first <= 0xdbff && index+1 < length) {
            unichar second = [source characterAtIndex:index+1];
            if (second >= 0xdc00 && second <= 0xdfff) { scalar = 0x10000+((first-0xd800)<<10)+(second-0xdc00); width=2; }
        }
        BOOL legal = scalar && scalar < 128 && ((scalar >= 'a' && scalar <= 'z') ||
            (scalar >= 'A' && scalar <= 'Z') || (scalar >= '0' && scalar <= '9') ||
            strchr("-_.!~*'();/?:@&=+$,%#[]",(int)scalar));
        BOOL escape = urlData ? scalar > 127 || (spaces && [NSCharacterSet.whitespaceAndNewlineCharacterSet longCharacterIsMember:scalar]) :
            (legal ? [force longCharacterIsMember:scalar] : ![leave longCharacterIsMember:scalar]);
        if (escape) {
            if (!output) output = [NSMutableString string];
            if (index>mark) [output appendString:[source substringWithRange:NSMakeRange(mark,index-mark)]];
            NSString *character = [source substringWithRange:NSMakeRange(index,width)];
            NSData *bytes = [character dataUsingEncoding:native];
            if (!bytes.length || bytes.length > 8) return nil;
            const uint8_t *raw = bytes.bytes;
            unichar encoded[24];
            for (NSUInteger byte=0; byte<bytes.length; ++byte) {
                encoded[3*byte]='%'; encoded[3*byte+1]=hex[raw[byte]>>4]; encoded[3*byte+2]=hex[raw[byte]&15];
            }
            [output appendString:[NSString stringWithCharacters:encoded length:3*bytes.length]];
            mark = index+width;
        }
        index += width;
    }
    if (!output) return source;
    if (mark<length) [output appendString:[source substringFromIndex:mark]];
    return output;
}
CFStringRef CFURLCreateStringByAddingPercentEscapes(CFAllocatorRef allocator,CFStringRef value,CFStringRef exceptions,
                                                   CFStringRef force,CFStringEncoding encoding) {
    if (!mineCFSystemAllocator(allocator) || ![(id)value isKindOfClass:NSString.class]) return NULL;
    NSCharacterSet *leave = exceptions ? [NSCharacterSet characterSetWithCharactersInString:(NSString *)exceptions] : nil;
    NSCharacterSet *extra = force ? [NSCharacterSet characterSetWithCharactersInString:(NSString *)force] : nil;
    return (CFStringRef)[percentEscape((NSString *)value,leave,extra,encoding,NO,NO) copy];
}
CFDataRef CFURLCreateData(CFAllocatorRef allocator,CFURLRef url,CFStringEncoding encoding,Boolean escapeWhitespace) {
    if (!mineCFSystemAllocator(allocator) || ![(id)url isKindOfClass:NSURL.class]) return NULL;
    NSString *text = percentEscape([(NSURL *)url relativeString],nil,nil,encoding,YES,escapeWhitespace);
    return text ? CFStringCreateExternalRepresentation(allocator,(CFStringRef)text,encoding,0) : NULL;
}

/* Public POSIX URL conversion shares NSURL parsing/resolution and NSString UTF8.
 * CF accepts any decomposable URL path, including non-file schemes. */
Boolean CFURLGetFileSystemRepresentation(CFURLRef ref,Boolean resolve,UInt8 *buffer,CFIndex capacity) {
    if (![(id)ref isKindOfClass:NSURL.class] || !buffer || capacity<=0)
        return 0;
    @autoreleasepool {
        NSURL *url=(NSURL *)ref;
        NSString *path=resolve?url.path:url.relativePath;
        NSData *bytes=[path dataUsingEncoding:NSUTF8StringEncoding];
        if (!bytes || bytes.length>=(NSUInteger)capacity)
            return 0;
        if (bytes.length)memcpy(buffer,bytes.bytes,bytes.length);
        buffer[bytes.length]=0;
        return 1;
    }
}

CFStringRef CFStringCreateCopy(CFAllocatorRef allocator, CFStringRef string) {
    return mineCFSystemAllocator(allocator) ? (CFStringRef)[(NSString *)string copy] : NULL;
}
CFMutableStringRef CFStringCreateMutableCopy(CFAllocatorRef allocator, CFIndex maximum, CFStringRef source) {
    if (!source || maximum < 0 || (maximum && maximum < CFStringGetLength(source))) return NULL;
    CFMutableStringRef result = CFStringCreateMutable(allocator, maximum);
    if (result) CFStringAppend(result, source);
    return result;
}
CFStringRef CFStringCreateWithSubstring(CFAllocatorRef allocator, CFStringRef string, CFRange range) {
    if (!mineCFSystemAllocator(allocator)) return NULL;
    return (CFStringRef)[[(NSString *)string substringWithRange:NSMakeRange(range.location,range.length)] copy];
}
CFStringRef CFStringCreateWithFormatAndArguments(CFAllocatorRef allocator, CFDictionaryRef options,
                                                  CFStringRef format, va_list args) {
    if (!mineCFSystemAllocator(allocator) || !format) return NULL;
    return (CFStringRef)[[NSString alloc] initWithFormat:(NSString *)format locale:(id)options arguments:args];
}
CFStringRef CFStringCreateWithFormat(CFAllocatorRef allocator, CFDictionaryRef options, CFStringRef format, ...) {
    va_list args;
    va_start(args, format);
    @try { return CFStringCreateWithFormatAndArguments(allocator, options, format, args); }
    @finally { va_end(args); }
}
void CFStringAppend(CFMutableStringRef string, CFStringRef suffix) {
    CFStringReplace(string, CFRangeMake(CFStringGetLength((CFStringRef)string), 0), suffix);
}
void CFStringAppendCharacters(CFMutableStringRef string, const UniChar *chars, CFIndex numChars) {
    if (!string || numChars <= 0 || !chars) return;
    CFStringRef tmp = CFStringCreateWithCharacters(NULL, chars, numChars);
    if (tmp) {
        CFStringAppend(string, tmp);
        CFRelease(tmp);
    }
}
CFMutableStringRef CFStringCreateMutableWithExternalCharactersNoCopy(CFAllocatorRef alloc, UniChar *chars,
    CFIndex numChars, CFIndex capacity, CFAllocatorRef externalCharactersAllocator) {
    (void)externalCharactersAllocator;
    if (!mineCFSystemAllocator(alloc) || numChars < 0 || capacity < numChars) return NULL;
    CFMutableStringRef str = CFStringCreateMutable(alloc, capacity);
    if (str && chars && numChars > 0) CFStringAppendCharacters(str, chars, numChars);
    return str;
}
Boolean CFStringGetPascalString(CFStringRef string, unsigned char *buffer, CFIndex bufferSize, CFStringEncoding encoding) {
    if (!string || !buffer || bufferSize < 1) return false;
    CFIndex maxLen = bufferSize - 1;
    if (maxLen > 255) maxLen = 255;
    CFIndex used = 0;
    CFIndex len = CFStringGetLength(string);
    if (CFStringGetBytes(string, CFRangeMake(0, len), encoding, 0, false, buffer + 1, maxLen, &used) != len)
        return false;
    buffer[0] = (unsigned char)used;
    return true;
}
void CFStringNormalize(CFMutableStringRef string, CFIndex theForm) {
    if (![(id)string isKindOfClass:NSMutableString.class]) return;
    NSString *src = (NSString *)string;
    NSString *norm = nil;
    switch (theForm) {
        case 0: norm = [src decomposedStringWithCanonicalMapping]; break;
        case 1: norm = [src decomposedStringWithCompatibilityMapping]; break;
        case 2: norm = [src precomposedStringWithCanonicalMapping]; break;
        case 3: norm = [src precomposedStringWithCompatibilityMapping]; break;
        default: return;
    }
    if (norm) CFStringReplaceAll(string, (CFStringRef)norm);
}
void CFStringAppendFormatAndArguments(CFMutableStringRef string, CFDictionaryRef options, CFStringRef format, va_list args) {
    CFStringRef text = CFStringCreateWithFormatAndArguments(NULL, options, format, args);
    if (text) {
        @try { CFStringAppend(string, text); } @finally { CFRelease(text); }
    }
}
void CFStringAppendFormat(CFMutableStringRef string, CFDictionaryRef options, CFStringRef format, ...) {
    va_list args;
    va_start(args, format);
    @try { CFStringAppendFormatAndArguments(string, options, format, args); }
    @finally { va_end(args); }
}
void CFStringDelete(CFMutableStringRef string, CFRange range) {
    CFStringReplace(string, range, (CFStringRef)@"");
}
void CFStringReplaceAll(CFMutableStringRef string, CFStringRef replacement) {
    CFStringReplace(string,CFRangeMake(0,CFStringGetLength((CFStringRef)string)),replacement);
}
void CFStringTrimWhitespace(CFMutableStringRef string) {
    NSString *trimmed = [(NSString *)string stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
    CFStringReplaceAll(string,(CFStringRef)trimmed);
}

#define TRANSFORM_LIST(X) \
    X(ToLatin,"Any-Latin") X(StripCombiningMarks,"NFD; [:Mn:] Remove; NFC") \
    X(StripDiacritics,"NFD; [[[:Mn:]&[:Diacritic:]]-[:Grapheme_Link:]-[:ccc=0:]-[:ccc=8:]-[\\u0338]] Remove; NFC") \
    X(FullwidthHalfwidth,"Fullwidth-Halfwidth") X(MandarinLatin,"Han-Latin") \
    X(LatinKatakana,"Latin-Katakana") X(LatinHiragana,"Latin-Hiragana") X(HiraganaKatakana,"Hiragana-Katakana") \
    X(LatinHangul,"Latin-Hangul") X(LatinArabic,"Latin-Arabic") X(LatinHebrew,"Latin-Hebrew") \
    X(LatinThai,"Latin-Thai") X(LatinCyrillic,"Latin-Cyrillic") X(LatinGreek,"Latin-Greek") \
    X(ToXMLHex,"[^[:ASCII:]-[:C:]]; Any-Hex/XML") X(ToUnicodeName,"[^[:ASCII:]-[:C:]]; Any-Name")
#define DEFINE_TRANSFORM(name,icu) CFStringRef const kCFStringTransform##name = CFSTR(")kCFStringTransform" #name);
TRANSFORM_LIST(DEFINE_TRANSFORM)
#undef DEFINE_TRANSFORM
static NSString *transformID(NSString *name) {
    if (![name hasPrefix:@")"]) return name;
#define MAP_TRANSFORM(key,icu) if ([name isEqual:(NSString *)kCFStringTransform##key]) return @icu;
    TRANSFORM_LIST(MAP_TRANSFORM)
#undef MAP_TRANSFORM
    return nil;
}
#undef TRANSFORM_LIST

Boolean CFStringTransform(CFMutableStringRef value, CFRange *selection, CFStringRef transform, Boolean reverse) {
    if (![(id)value isKindOfClass:NSMutableString.class] || ![(id)transform isKindOfClass:NSString.class]) return false;
    NSMutableString *string = (NSMutableString *)value;
    CFRange input = selection ? *selection : CFRangeMake(0, (CFIndex)string.length);
    if (input.location < 0 || input.length < 0) return false;
    NSRange output;
    if (![string applyTransform:transformID((NSString *)transform) reverse:reverse
                           range:NSMakeRange(input.location, input.length) updatedRange:&output])
        return false;
    if (selection) selection->length = (CFIndex)output.length;
    return true;
}
void CFStringInsert(CFMutableStringRef string, CFIndex index, CFStringRef inserted) {
    CFStringReplace(string, CFRangeMake(index, 0), inserted);
}
void CFStringCapitalize(CFMutableStringRef string, CFLocaleRef locale) {
    CFStringReplace(string, CFRangeMake(0, CFStringGetLength((CFStringRef)string)),
                    (CFStringRef)[(NSString *)string capitalizedStringWithLocale:(NSLocale *)locale]);
}
void CFStringLowercase(CFMutableStringRef string, CFLocaleRef locale) {
    CFStringReplace(string, CFRangeMake(0, CFStringGetLength((CFStringRef)string)),
                    (CFStringRef)[(NSString *)string lowercaseStringWithLocale:(NSLocale *)locale]);
}
void CFStringUppercase(CFMutableStringRef string, CFLocaleRef locale) {
    CFStringReplace(string, CFRangeMake(0, CFStringGetLength((CFStringRef)string)),
                    (CFStringRef)[(NSString *)string uppercaseStringWithLocale:(NSLocale *)locale]);
}
Boolean CFStringFindWithOptionsAndLocale(CFStringRef string, CFStringRef pattern, CFRange range,
                                         CFStringCompareFlags options, CFLocaleRef locale, CFRange *result) {
    NSRange found = [(NSString *)string rangeOfString:(NSString *)pattern options:nativeStringOptions(options)
                            range:NSMakeRange(range.location, range.length) locale:stringLocale(options, locale)];
    if (found.location == NSNotFound) return false;
    if (result) *result = CFRangeMake((CFIndex)found.location, (CFIndex)found.length);
    return true;
}
Boolean CFStringFindWithOptions(CFStringRef string, CFStringRef pattern, CFRange range,
                                CFStringCompareFlags options, CFRange *result) {
    return CFStringFindWithOptionsAndLocale(string, pattern, range, options, NULL, result);
}
Boolean CFStringFindCharacterFromSet(CFStringRef string, CFCharacterSetRef set, CFRange range,
                                     CFStringCompareFlags options, CFRange *result) {
    NSString *text = (id)string;
    if (![text isKindOfClass:NSString.class] || ![(id)set isKindOfClass:NSCharacterSet.class] ||
        range.location < 0 || range.length < 0 || (NSUInteger)range.location > text.length ||
        (NSUInteger)range.length > text.length - (NSUInteger)range.location) return false;
    NSRange found = [text rangeOfCharacterFromSet:(id)set options:nativeStringOptions(options)
                                          range:NSMakeRange(range.location, range.length)];
    if (found.location == NSNotFound) return false;
    if (result) *result = CFRangeMake(found.location, found.length);
    return true;
}
CFRange CFStringFind(CFStringRef string, CFStringRef pattern, CFStringCompareFlags options) {
    CFRange found = CFRangeMake(kCFNotFound, 0);
    CFStringFindWithOptions(string, pattern, CFRangeMake(0, CFStringGetLength(string)), options, &found);
    return found;
}
CFIndex CFStringFindAndReplace(CFMutableStringRef string, CFStringRef pattern, CFStringRef replacement,
                               CFRange range, CFStringCompareFlags options) {
    @autoreleasepool {
        NSString *original = [(NSString *)string substringWithRange:NSMakeRange(range.location,range.length)];
        NSMutableString *result = [[original mutableCopy] autorelease];
        NSUInteger count = 0;
        if (!(options & kCFCompareLocalized)) {
            count = [result replaceOccurrencesOfString:(NSString *)pattern withString:(NSString *)replacement
                         options:nativeStringOptions(options) range:NSMakeRange(0, original.length)];
        } else {
            /* Search the unmodified slice so replacements containing the pattern
             * and overlapping backward matches cannot change the match set. */
            NSMutableArray *matches = [NSMutableArray array];
            CFRange remaining = CFRangeMake(0, (CFIndex)original.length), match;
            while (remaining.length && CFStringFindWithOptions((CFStringRef)original, pattern, remaining, options, &match)) {
                [matches addObject:[NSValue valueWithRange:NSMakeRange(match.location,match.length)]];
                if ((options & kCFCompareAnchored) || !match.length) break;
                if (options & kCFCompareBackwards) remaining.length = match.location - remaining.location;
                else { remaining.location = match.location + match.length; remaining.length = original.length - remaining.location; }
            }
            count = matches.count;
            for (NSUInteger i = 0; i < count; ++i) {
                NSValue *entry = matches[options & kCFCompareBackwards ? i : count - 1 - i];
                [result replaceCharactersInRange:entry.rangeValue withString:(NSString *)replacement];
            }
        }
        if (count) CFStringReplace(string, range, (CFStringRef)result);
        return (CFIndex)count;
    }
}
CFArrayRef CFStringCreateArrayBySeparatingStrings(CFAllocatorRef allocator, CFStringRef string, CFStringRef separator) {
    if (!mineCFSystemAllocator(allocator) || !string || !separator) return NULL;
    if (!CFStringGetLength(separator)) {
        const void *value = string;
        return CFArrayCreate(allocator, &value, 1, &kCFTypeArrayCallBacks);
    }
    return (CFArrayRef)[[(NSString *)string componentsSeparatedByString:(NSString *)separator] copy];
}
CFStringRef CFStringCreateByCombiningStrings(CFAllocatorRef allocator, CFArrayRef array, CFStringRef separator) {
    if (!mineCFSystemAllocator(allocator) || !array || !separator) return NULL;
    return (CFStringRef)[[(NSArray *)array componentsJoinedByString:(NSString *)separator] copy];
}
static NSUInteger skipNumericWhitespace(NSString *string, NSUInteger index) {
    NSCharacterSet *space = NSCharacterSet.whitespaceAndNewlineCharacterSet;
    while (index < string.length && [space characterIsMember:[string characterAtIndex:index]]) ++index;
    return index;
}
SInt32 CFStringGetIntValue(CFStringRef value) {
    NSString *string = (NSString *)value;
    NSUInteger i = skipNumericWhitespace(string, 0), end = string.length;
    if (i == end) return 0;
    unichar sign = [string characterAtIndex:i];
    BOOL negative = sign == '-';
    if (negative || sign == '+') i = skipNumericWhitespace(string, i + 1);
    uint32_t magnitude = 0, limit = negative ? (uint32_t)INT32_MAX + 1 : INT32_MAX;
    for (; i < end; ++i) {
        unichar c = [string characterAtIndex:i];
        if (c < '0' || c > '9') break;
        uint32_t digit = c - '0';
        if (magnitude > (limit - digit) / 10) return negative ? INT32_MIN : INT32_MAX;
        magnitude = magnitude * 10 + digit;
    }
    return (SInt32)(negative ? -(int64_t)magnitude : magnitude);
}
double CFStringGetDoubleValue(CFStringRef value) {
    NSString *string = (NSString *)value;
    NSUInteger start = skipNumericWhitespace(string,0), end = start;
    while (end < string.length) {
        unichar c = [string characterAtIndex:end];
        if (!(c >= '0' && c <= '9') && c != '+' && c != '-' && c != '.' && c != 'e' && c != 'E') break;
        ++end;
    }
    return end == start ? 0.0 : [string substringWithRange:NSMakeRange(start,end - start)].doubleValue;
}

/* Modern Darwin reports UTF-8 as the system encoding regardless of locale. */
CFStringEncoding CFStringGetSystemEncoding(void) { return kCFStringEncodingUTF8; }
