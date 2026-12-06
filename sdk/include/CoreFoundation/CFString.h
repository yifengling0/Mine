/* SPDX-License-Identifier: MIT */
#pragma once
#include <CoreFoundation/CFBase.h>
#include <CoreFoundation/CFData.h>
#include <stdarg.h>

typedef const struct __CFString *CFStringRef;
typedef struct __CFString *CFMutableStringRef;
typedef const struct __CFArray *CFArrayRef;
typedef const struct __CFDictionary *CFDictionaryRef;
typedef const struct __CFLocale *CFLocaleRef;
typedef const struct __CFCharacterSet *CFCharacterSetRef;
typedef CFOptionFlags CFStringCompareFlags;
typedef uint32_t CFStringEncoding;
#define kCFStringEncodingInvalidId UINT32_MAX
enum { kCFStringEncodingMacRoman=0,kCFStringEncodingASCII=0x0600,kCFStringEncodingISOLatin1=0x0201,
 kCFStringEncodingWindowsLatin1=0x0500,
 kCFStringEncodingUTF8=0x08000100,kCFStringEncodingUnicode=0x0100,
 kCFStringEncodingUTF16=0x0100,kCFStringEncodingUTF16BE=0x10000100,
 kCFStringEncodingUTF16LE=0x14000100,kCFStringEncodingUTF32=0x0c000100,
 kCFStringEncodingUTF32BE=0x18000100,kCFStringEncodingUTF32LE=0x1c000100 };
enum { kCFCompareCaseInsensitive=1,kCFCompareBackwards=4,kCFCompareAnchored=8,
 kCFCompareNonliteral=16,kCFCompareLocalized=32,kCFCompareNumerically=64,
 kCFCompareDiacriticInsensitive=128,kCFCompareWidthInsensitive=256,kCFCompareForcedOrdering=512 };

#define CFSTR(literal) ((CFStringRef)__builtin___CFStringMakeConstantString(literal))

#ifdef __cplusplus
extern "C" {
#endif
CFStringRef __CFStringMakeConstantString(const char *);
CFTypeID CFStringGetTypeID(void);
CFStringRef CFStringCreateWithFileSystemRepresentation(CFAllocatorRef, const char *);
Boolean CFStringGetFileSystemRepresentation(CFStringRef, char *, CFIndex);
CFIndex CFStringGetMaximumSizeOfFileSystemRepresentation(CFStringRef);
void CFShowStr(CFStringRef);
CFStringRef CFStringCreateWithCString(CFAllocatorRef allocator, const char *bytes,
                                      CFStringEncoding encoding);
unsigned long CFStringConvertEncodingToNSStringEncoding(CFStringEncoding encoding);
CFStringEncoding CFStringConvertNSStringEncodingToEncoding(unsigned long encoding);
CFStringRef CFStringConvertEncodingToIANACharSetName(CFStringEncoding encoding);
const char *CFStringGetCStringPtr(CFStringRef string, CFStringEncoding encoding);
CFStringEncoding CFStringGetFastestEncoding(CFStringRef string);
const CFStringEncoding *CFStringGetListOfAvailableEncodings(void);
CFIndex CFStringGetMaximumSizeForEncoding(CFIndex length, CFStringEncoding encoding);
CFIndex CFStringGetBytes(CFStringRef string, CFRange range, CFStringEncoding encoding,
                         UInt8 lossByte, Boolean external, UInt8 *buffer, CFIndex capacity,
                         CFIndex *used);
CFStringRef CFStringCreateFromExternalRepresentation(CFAllocatorRef,CFDataRef,CFStringEncoding);
CFDataRef CFStringCreateExternalRepresentation(CFAllocatorRef,CFStringRef,CFStringEncoding,UInt8);
CFStringRef CFStringCreateWithBytes(CFAllocatorRef,const UInt8 *,CFIndex,CFStringEncoding,Boolean);
CFStringRef CFStringCreateWithBytesNoCopy(CFAllocatorRef,const UInt8 *,CFIndex,CFStringEncoding,Boolean,CFAllocatorRef);
CFStringRef CFStringCreateWithCharacters(CFAllocatorRef,const UniChar *,CFIndex);
CFStringRef CFStringCreateWithCStringNoCopy(CFAllocatorRef,const char *,CFStringEncoding,CFAllocatorRef);
CFStringRef CFStringCreateWithPascalStringNoCopy(CFAllocatorRef,const UInt8 *,CFStringEncoding,CFAllocatorRef);
CFStringRef CFStringCreateWithCharactersNoCopy(CFAllocatorRef,const UniChar *,CFIndex,CFAllocatorRef);
UniChar CFStringGetCharacterAtIndex(CFStringRef,CFIndex);
void CFStringGetCharacters(CFStringRef,CFRange,UniChar *);
const UniChar *CFStringGetCharactersPtr(CFStringRef);
CFComparisonResult CFStringCompare(CFStringRef,CFStringRef,CFOptionFlags);
Boolean CFStringHasPrefix(CFStringRef,CFStringRef);
Boolean CFStringHasSuffix(CFStringRef,CFStringRef);
CFIndex CFStringGetLength(CFStringRef string);
void CFStringGetLineBounds(CFStringRef, CFRange, CFIndex *, CFIndex *, CFIndex *);
Boolean CFStringGetCString(CFStringRef string, char *buffer, CFIndex capacity,
                           CFStringEncoding encoding);
CFMutableStringRef CFStringCreateMutable(CFAllocatorRef allocator,CFIndex capacity);
void CFStringAppendCString(CFMutableStringRef string,const char *bytes,CFStringEncoding encoding);
CFStringRef CFStringCreateCopy(CFAllocatorRef, CFStringRef);
CFMutableStringRef CFStringCreateMutableCopy(CFAllocatorRef, CFIndex maximumLength, CFStringRef);
CFStringRef CFStringCreateWithSubstring(CFAllocatorRef, CFStringRef, CFRange);
CFStringRef CFStringCreateWithFormat(CFAllocatorRef, CFDictionaryRef, CFStringRef, ...);
CFStringRef CFStringCreateWithFormatAndArguments(CFAllocatorRef, CFDictionaryRef, CFStringRef, va_list);
void CFStringAppend(CFMutableStringRef, CFStringRef);
void CFStringAppendFormat(CFMutableStringRef, CFDictionaryRef, CFStringRef, ...);
void CFStringAppendFormatAndArguments(CFMutableStringRef, CFDictionaryRef, CFStringRef, va_list);
void CFStringCapitalize(CFMutableStringRef, CFLocaleRef);
void CFStringLowercase(CFMutableStringRef, CFLocaleRef);
void CFStringUppercase(CFMutableStringRef, CFLocaleRef);
void CFStringFold(CFMutableStringRef, CFStringCompareFlags, CFLocaleRef);
CFComparisonResult CFStringCompareWithOptions(CFStringRef, CFStringRef, CFRange, CFStringCompareFlags);
CFComparisonResult CFStringCompareWithOptionsAndLocale(CFStringRef, CFStringRef, CFRange, CFStringCompareFlags, CFLocaleRef);
CFRange CFStringFind(CFStringRef, CFStringRef, CFStringCompareFlags);
Boolean CFStringFindWithOptions(CFStringRef, CFStringRef, CFRange, CFStringCompareFlags, CFRange *);
Boolean CFStringFindWithOptionsAndLocale(CFStringRef, CFStringRef, CFRange, CFStringCompareFlags, CFLocaleRef, CFRange *);
Boolean CFStringFindCharacterFromSet(CFStringRef, CFCharacterSetRef, CFRange, CFStringCompareFlags, CFRange *);
CFIndex CFStringFindAndReplace(CFMutableStringRef, CFStringRef, CFStringRef, CFRange, CFStringCompareFlags);
void CFStringReplace(CFMutableStringRef, CFRange, CFStringRef);
void CFStringReplaceAll(CFMutableStringRef, CFStringRef);
void CFStringTrimWhitespace(CFMutableStringRef);
Boolean CFStringTransform(CFMutableStringRef, CFRange *, CFStringRef, Boolean reverse);
extern CFStringRef const kCFStringTransformToLatin, kCFStringTransformStripCombiningMarks, kCFStringTransformStripDiacritics;
extern CFStringRef const kCFStringTransformFullwidthHalfwidth, kCFStringTransformMandarinLatin;
extern CFStringRef const kCFStringTransformLatinKatakana, kCFStringTransformLatinHiragana, kCFStringTransformHiraganaKatakana;
extern CFStringRef const kCFStringTransformLatinHangul, kCFStringTransformLatinArabic, kCFStringTransformLatinHebrew;
extern CFStringRef const kCFStringTransformLatinThai, kCFStringTransformLatinCyrillic, kCFStringTransformLatinGreek;
extern CFStringRef const kCFStringTransformToXMLHex, kCFStringTransformToUnicodeName;
void CFStringDelete(CFMutableStringRef, CFRange);
void CFStringInsert(CFMutableStringRef, CFIndex, CFStringRef);
CFArrayRef CFStringCreateArrayBySeparatingStrings(CFAllocatorRef, CFStringRef, CFStringRef);
CFStringRef CFStringCreateByCombiningStrings(CFAllocatorRef, CFArrayRef, CFStringRef);
SInt32 CFStringGetIntValue(CFStringRef);
double CFStringGetDoubleValue(CFStringRef);
CFStringRef CFCopyDescription(CFTypeRef value);
#ifdef __cplusplus
}
#endif
