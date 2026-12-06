/* SPDX-License-Identifier: MIT */
#pragma once
#import <Foundation/NSRange.h>
#include <stdarg.h>
@class NSArray, NSLocale, NSCharacterSet;
typedef enum __attribute__((flag_enum, enum_extensibility(open))) NSStringCompareOptions : NSUInteger {
    NSCaseInsensitiveSearch = 1,
    NSLiteralSearch = 2,
    NSBackwardsSearch = 4,
    NSAnchoredSearch = 8,
    NSNumericSearch = 64,
    NSDiacriticInsensitiveSearch = 128,
    NSWidthInsensitiveSearch = 256,
    NSForcedOrderingSearch = 512,
    NSRegularExpressionSearch = 1024
} NSStringCompareOptions;
typedef NSUInteger NSStringEncodingConversionOptions;
enum { NSStringEncodingConversionAllowLossy=1, NSStringEncodingConversionExternalRepresentation=2 };
typedef NSUInteger NSStringEncoding;
typedef NSString *NSStringTransform __attribute__((swift_wrapper(struct)));
FOUNDATION_EXPORT NSStringTransform const NSStringTransformLatinToKatakana, NSStringTransformLatinToHiragana;
FOUNDATION_EXPORT NSStringTransform const NSStringTransformLatinToHangul, NSStringTransformLatinToArabic;
FOUNDATION_EXPORT NSStringTransform const NSStringTransformLatinToHebrew, NSStringTransformLatinToThai;
FOUNDATION_EXPORT NSStringTransform const NSStringTransformLatinToCyrillic, NSStringTransformLatinToGreek;
FOUNDATION_EXPORT NSStringTransform const NSStringTransformToLatin, NSStringTransformMandarinToLatin;
FOUNDATION_EXPORT NSStringTransform const NSStringTransformHiraganaToKatakana, NSStringTransformFullwidthToHalfwidth;
FOUNDATION_EXPORT NSStringTransform const NSStringTransformToXMLHex, NSStringTransformToUnicodeName;
FOUNDATION_EXPORT NSStringTransform const NSStringTransformStripCombiningMarks, NSStringTransformStripDiacritics;
enum {
    NSASCIIStringEncoding = 1,
    NSUTF8StringEncoding = 4,
    NSISOLatin1StringEncoding = 5,
    NSUnicodeStringEncoding = 10,
    NSUTF16StringEncoding = NSUnicodeStringEncoding,
    NSUTF16BigEndianStringEncoding = 0x90000100,
    NSUTF16LittleEndianStringEncoding = 0x94000100
};
__attribute__((swift_bridge("Swift.String")))
@interface NSString : NSObject <NSCopying, NSMutableCopying>
@property(readonly) NSUInteger length;
@property(readonly) const char *UTF8String;
@property(class, readonly) NSStringEncoding defaultCStringEncoding;
+ (const NSStringEncoding *)availableStringEncodings;
+ (NSString *)localizedNameOfStringEncoding:(NSStringEncoding)encoding;
+ (instancetype)string;
+ (instancetype)stringWithString:(NSString *)string;
+ (instancetype)stringWithUTF8String:(const char *)bytes;
+ (instancetype)stringWithCString:(const char *)bytes;
+ (instancetype)stringWithCString:(const char *)bytes encoding:(NSStringEncoding)encoding;
+ (instancetype)stringWithCharacters:(const unichar *)characters length:(NSUInteger)length;
- (instancetype)initWithUTF8String:(const char *)bytes;
- (instancetype)initWithCString:(const char *)bytes;
- (instancetype)initWithCString:(const char *)bytes encoding:(NSStringEncoding)encoding;
- (instancetype)initWithBytesNoCopy:(void *)bytes
                             length:(NSUInteger)length
                           encoding:(NSStringEncoding)encoding
                       freeWhenDone:(BOOL)freeBuffer;
- (instancetype)initWithCharacters:(const unichar *)characters length:(NSUInteger)length;
- (instancetype)initWithBytes:(const void *)bytes
                       length:(NSUInteger)length
                     encoding:(NSStringEncoding)encoding;
- (instancetype)initWithString:(NSString *)string;
- (unichar)characterAtIndex:(NSUInteger)index;
- (void)getCharacters:(unichar *)buffer;
- (void)getCharacters:(unichar *)buffer range:(NSRange)range;
- (BOOL)isEqualToString:(NSString *)string;
- (NSString *)substringWithRange:(NSRange)range;
- (NSString *)substringFromIndex:(NSUInteger)index;
- (NSString *)substringToIndex:(NSUInteger)index;
- (NSString *)stringByAppendingString:(NSString *)string;
- (NSString *)stringByApplyingTransform:(NSStringTransform)transform reverse:(BOOL)reverse;
- (NSString *)stringByFoldingWithOptions:(NSStringCompareOptions)options locale:(NSLocale *)locale;
- (NSString *)stringByPaddingToLength:(NSUInteger)length withString:(NSString *)padding startingAtIndex:(NSUInteger)index;
- (id)propertyList;
- (BOOL)getCString:(char *)buffer maxLength:(NSUInteger)length encoding:(NSStringEncoding)encoding;
- (BOOL)getBytes:(void *)buffer maxLength:(NSUInteger)capacity usedLength:(NSUInteger *)used
         encoding:(NSStringEncoding)encoding options:(NSStringEncodingConversionOptions)options
            range:(NSRange)range remainingRange:(NSRange *)remaining;
- (NSUInteger)lengthOfBytesUsingEncoding:(NSStringEncoding)encoding;
- (BOOL)canBeConvertedToEncoding:(NSStringEncoding)encoding;
- (NSUInteger)maximumLengthOfBytesUsingEncoding:(NSStringEncoding)encoding;
- (const char *)cStringUsingEncoding:(NSStringEncoding)encoding;
@end
@interface NSMutableString : NSString
+ (instancetype)stringWithCapacity:(NSUInteger)capacity;
- (instancetype)initWithCapacity:(NSUInteger)capacity;
- (void)replaceCharactersInRange:(NSRange)range withString:(NSString *)replacement;
- (BOOL)applyTransform:(NSStringTransform)transform reverse:(BOOL)reverse range:(NSRange)range
          updatedRange:(NSRangePointer)updatedRange;
- (void)setString:(NSString *)string;
- (void)appendString:(NSString *)string;
- (void)deleteCharactersInRange:(NSRange)range;
- (void)insertString:(NSString *)string atIndex:(NSUInteger)index;
@end
typedef NS_OPTIONS(NSUInteger, NSStringEnumerationOptions) {
    NSStringEnumerationByLines = 0, NSStringEnumerationByParagraphs = 1,
    NSStringEnumerationByComposedCharacterSequences = 2, NSStringEnumerationByWords = 3,
    NSStringEnumerationBySentences = 4, NSStringEnumerationByCaretPositions = 5,
    NSStringEnumerationByDeletionClusters = 6, NSStringEnumerationReverse = 1UL << 8,
    NSStringEnumerationSubstringNotRequired = 1UL << 9, NSStringEnumerationLocalized = 1UL << 10
};
@interface NSString (NSStringText)
#if __BLOCKS__
- (void)enumerateSubstringsInRange:(NSRange)range options:(NSStringEnumerationOptions)options
                        usingBlock:(void (^)(NSString *, NSRange, NSRange, BOOL *))block;
- (void)enumerateLinesUsingBlock:(void (^)(NSString *, BOOL *))block;
#endif
- (NSRange)lineRangeForRange:(NSRange)range;
- (void)getLineStart:(NSUInteger *)start end:(NSUInteger *)end contentsEnd:(NSUInteger *)contentsEnd forRange:(NSRange)range;
- (NSRange)rangeOfComposedCharacterSequenceAtIndex:(NSUInteger)index;
- (NSRange)rangeOfComposedCharacterSequencesForRange:(NSRange)range;
+ (instancetype)stringWithFormat:(NSString *)format,
                                 ... __attribute__((format(__NSString__, 1, 2)));
+ (instancetype)localizedStringWithFormat:(NSString *)format,
                                          ... __attribute__((format(__NSString__, 1, 2)));
- (instancetype)initWithFormat:(NSString *)format, ... __attribute__((format(__NSString__, 1, 2)));
- (instancetype)initWithFormat:(NSString *)format arguments:(va_list)args;
- (instancetype)initWithFormat:(NSString *)format locale:(id)locale arguments:(va_list)args;
- (NSString *)stringByAppendingFormat:(NSString *)format,
                                      ... __attribute__((format(__NSString__, 1, 2)));
- (NSComparisonResult)compare:(NSString *)string;
- (NSComparisonResult)compare:(NSString *)string options:(NSStringCompareOptions)options;
- (NSComparisonResult)compare:(NSString *)string
                      options:(NSStringCompareOptions)options
                        range:(NSRange)range;
- (NSComparisonResult)compare:(NSString *)string
                      options:(NSStringCompareOptions)options
                        range:(NSRange)range
                       locale:(id)locale;
- (NSComparisonResult)caseInsensitiveCompare:(NSString *)string;
- (NSComparisonResult)localizedCompare:(NSString *)string;
- (NSComparisonResult)localizedCaseInsensitiveCompare:(NSString *)string;
- (NSComparisonResult)localizedStandardCompare:(NSString *)string;
- (NSRange)rangeOfString:(NSString *)string;
- (NSRange)rangeOfString:(NSString *)string options:(NSStringCompareOptions)options;
- (NSRange)rangeOfString:(NSString *)string
                 options:(NSStringCompareOptions)options
                   range:(NSRange)range;
- (NSRange)rangeOfString:(NSString *)string
                 options:(NSStringCompareOptions)options
                   range:(NSRange)range
                  locale:(NSLocale *)locale;
- (BOOL)containsString:(NSString *)string;
- (BOOL)hasPrefix:(NSString *)string;
- (BOOL)hasSuffix:(NSString *)string;
- (NSArray *)componentsSeparatedByString:(NSString *)separator;
- (NSString *)stringByReplacingOccurrencesOfString:(NSString *)search
                                        withString:(NSString *)replacement;
- (NSString *)stringByReplacingOccurrencesOfString:(NSString *)search
                                        withString:(NSString *)replacement
                                           options:(NSStringCompareOptions)options
                                             range:(NSRange)range;
- (NSString *)stringByReplacingCharactersInRange:(NSRange)range withString:(NSString *)replacement;
@property(readonly, copy) NSString *uppercaseString, *lowercaseString, *capitalizedString;
@property(readonly, copy) NSString *localizedUppercaseString, *localizedLowercaseString, *localizedCapitalizedString;
- (NSString *)uppercaseStringWithLocale:(NSLocale *)locale;
- (NSString *)lowercaseStringWithLocale:(NSLocale *)locale;
- (NSString *)capitalizedStringWithLocale:(NSLocale *)locale;
@property(readonly, copy) NSString *precomposedStringWithCanonicalMapping,
    *decomposedStringWithCanonicalMapping;
@property(readonly, copy) NSString *precomposedStringWithCompatibilityMapping,
    *decomposedStringWithCompatibilityMapping;
@property(readonly) NSInteger integerValue;
@property(readonly) long long longLongValue;
@property(readonly) int intValue;
@property(readonly) unsigned int unsignedIntValue;
@property(readonly) float floatValue;
@property(readonly) double doubleValue;
@property(readonly) BOOL boolValue;
@end
@interface NSMutableString (NSMutableStringText)
- (void)appendFormat:(NSString *)format, ... __attribute__((format(__NSString__, 1, 2)));
- (NSUInteger)replaceOccurrencesOfString:(NSString *)search
                              withString:(NSString *)replacement
                                 options:(NSStringCompareOptions)options
                                   range:(NSRange)range;
@end
FOUNDATION_EXPORT void NSLog(NSString *format, ...) __attribute__((format(__NSString__, 1, 2)));
FOUNDATION_EXPORT void NSLogv(NSString *format, va_list args);
@class NSURL, NSError;
@interface NSString (NSStringFileContents)
+ (instancetype)stringWithContentsOfFile:(NSString *)source
                                encoding:(NSStringEncoding)encoding
                                   error:(NSError **)error;
- (instancetype)initWithContentsOfFile:(NSString *)source
                              encoding:(NSStringEncoding)encoding
                                 error:(NSError **)error;
+ (instancetype)stringWithContentsOfFile:(NSString *)source
                            usedEncoding:(NSStringEncoding *)encoding
                                   error:(NSError **)error;
- (instancetype)initWithContentsOfFile:(NSString *)source
                          usedEncoding:(NSStringEncoding *)encoding
                                 error:(NSError **)error;
- (BOOL)writeToFile:(NSString *)destination
         atomically:(BOOL)atomic
           encoding:(NSStringEncoding)encoding
              error:(NSError **)error;
+ (instancetype)stringWithContentsOfURL:(NSURL *)source
                               encoding:(NSStringEncoding)encoding
                                  error:(NSError **)error;
- (instancetype)initWithContentsOfURL:(NSURL *)source
                             encoding:(NSStringEncoding)encoding
                                error:(NSError **)error;
+ (instancetype)stringWithContentsOfURL:(NSURL *)source
                           usedEncoding:(NSStringEncoding *)encoding
                                  error:(NSError **)error;
- (instancetype)initWithContentsOfURL:(NSURL *)source
                         usedEncoding:(NSStringEncoding *)encoding
                                error:(NSError **)error;
- (BOOL)writeToURL:(NSURL *)destination
        atomically:(BOOL)atomic
          encoding:(NSStringEncoding)encoding
             error:(NSError **)error;
@end
