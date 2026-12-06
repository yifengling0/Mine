/* SPDX-License-Identifier: MIT */
#pragma once
#import <Foundation/NSString.h>
#import <Foundation/NSArray.h>
#import <Foundation/NSError.h>
#import <Foundation/NSTextCheckingResult.h>
typedef NSUInteger NSRegularExpressionOptions;
enum {
    NSRegularExpressionCaseInsensitive = 1 << 0,
    NSRegularExpressionAllowCommentsAndWhitespace = 1 << 1,
    NSRegularExpressionIgnoreMetacharacters = 1 << 2,
    NSRegularExpressionDotMatchesLineSeparators = 1 << 3,
    NSRegularExpressionAnchorsMatchLines = 1 << 4,
    NSRegularExpressionUseUnixLineSeparators = 1 << 5,
    NSRegularExpressionUseUnicodeWordBoundaries = 1 << 6
};
typedef NSUInteger NSMatchingOptions;
enum {
    NSMatchingReportProgress = 1 << 0,
    NSMatchingReportCompletion = 1 << 1,
    NSMatchingAnchored = 1 << 2,
    NSMatchingWithTransparentBounds = 1 << 3,
    NSMatchingWithoutAnchoringBounds = 1 << 4
};
typedef NSUInteger NSMatchingFlags;
enum {
    NSMatchingProgress = 1 << 0, NSMatchingCompleted = 1 << 1,
    NSMatchingHitEnd = 1 << 2, NSMatchingRequiredEnd = 1 << 3,
    NSMatchingInternalError = 1 << 4
};
@interface NSRegularExpression : NSObject <NSCopying>
+ (NSRegularExpression *)regularExpressionWithPattern:(NSString *)pattern
    options:(NSRegularExpressionOptions)options error:(NSError **)error;
- (instancetype)initWithPattern:(NSString *)pattern options:(NSRegularExpressionOptions)options
    error:(NSError **)error;
@property(readonly, copy) NSString *pattern;
@property(readonly) NSRegularExpressionOptions options;
@property(readonly) NSUInteger numberOfCaptureGroups;
+ (NSString *)escapedPatternForString:(NSString *)string;
+ (NSString *)escapedTemplateForString:(NSString *)string;
- (void)enumerateMatchesInString:(NSString *)string options:(NSMatchingOptions)options
    range:(NSRange)range usingBlock:(void (^)(NSTextCheckingResult *, NSMatchingFlags, BOOL *))block;
- (NSArray *)matchesInString:(NSString *)string options:(NSMatchingOptions)options range:(NSRange)range;
- (NSUInteger)numberOfMatchesInString:(NSString *)string options:(NSMatchingOptions)options range:(NSRange)range;
- (NSTextCheckingResult *)firstMatchInString:(NSString *)string options:(NSMatchingOptions)options range:(NSRange)range;
- (NSRange)rangeOfFirstMatchInString:(NSString *)string options:(NSMatchingOptions)options range:(NSRange)range;
- (NSString *)stringByReplacingMatchesInString:(NSString *)string options:(NSMatchingOptions)options
    range:(NSRange)range withTemplate:(NSString *)templ;
- (NSUInteger)replaceMatchesInString:(NSMutableString *)string options:(NSMatchingOptions)options
    range:(NSRange)range withTemplate:(NSString *)templ;
- (NSString *)replacementStringForResult:(NSTextCheckingResult *)result inString:(NSString *)string
    offset:(NSInteger)offset template:(NSString *)templ;
@end

@interface NSDataDetector : NSRegularExpression
+ (NSDataDetector *)dataDetectorWithTypes:(NSTextCheckingType)types error:(NSError **)error;
- (instancetype)initWithTypes:(NSTextCheckingType)types error:(NSError **)error;
@property(readonly) NSTextCheckingType checkingTypes;
@end
