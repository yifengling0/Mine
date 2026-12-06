/* SPDX-License-Identifier: MIT */
#import <Foundation/NSTextCheckingResult.h>
#import <Foundation/NSRegularExpression.h>
#import <Foundation/NSURL.h>
#import "FoundationPrivate.h"
#include <stdint.h>
@implementation NSTextCheckingResult {
    NSRange *_ranges;
    NSUInteger _count;
    NSRegularExpression *_expression;
    NSTextCheckingType _type;
    NSURL *_URL;
    NSString *_phoneNumber;
}
+ (NSTextCheckingResult *)regularExpressionCheckingResultWithRanges:(NSRangePointer)ranges
    count:(NSUInteger)count regularExpression:(NSRegularExpression *)expression {
    if (!ranges || !count || !expression)
        mineRaise(NSInvalidArgumentException, @"Regular expression result requires ranges and an expression");
    NSTextCheckingResult *r = [[self alloc] init];
    r->_ranges = (NSRange *)mineAlloc(count, sizeof(NSRange));
    r->_count = count;
    for (NSUInteger i = 0; i < count; ++i) r->_ranges[i] = ranges[i];
    r->_expression = [expression retain];
    r->_type = NSTextCheckingTypeRegularExpression;
    return [r autorelease];
}
+ (NSTextCheckingResult *)mineResultWithRange:(NSRange)range type:(NSTextCheckingType)type {
    NSTextCheckingResult *result = [[[self alloc] init] autorelease];
    result->_ranges = (NSRange *)mineAlloc(1, sizeof(NSRange));
    result->_ranges[0] = range;
    result->_count = 1;
    result->_type = type;
    return result;
}
+ (NSTextCheckingResult *)linkCheckingResultWithRange:(NSRange)range URL:(NSURL *)url {
    if (!url) mineRaise(NSInvalidArgumentException, @"A link checking result needs a URL");
    NSTextCheckingResult *result = [self mineResultWithRange:range type:NSTextCheckingTypeLink];
    result->_URL = [url retain];
    return result;
}
+ (NSTextCheckingResult *)phoneNumberCheckingResultWithRange:(NSRange)range phoneNumber:(NSString *)phoneNumber {
    if (!phoneNumber) mineRaise(NSInvalidArgumentException, @"A phone checking result needs a number");
    NSTextCheckingResult *result = [self mineResultWithRange:range type:NSTextCheckingTypePhoneNumber];
    result->_phoneNumber = [phoneNumber copy];
    return result;
}
- (void)dealloc { free(_ranges); [_expression release]; [_URL release]; [_phoneNumber release]; [super dealloc]; }
- (id)copyWithZone:(NSZone *)zone { return [self retain]; }
- (NSTextCheckingType)resultType { return _type; }
- (NSRange)range { return [self rangeAtIndex:0]; }
- (NSUInteger)numberOfRanges { return _count; }
- (NSRegularExpression *)regularExpression { return _expression; }
- (NSRange)rangeAtIndex:(NSUInteger)i {
    if (i >= _count) mineRaise(NSRangeException, @"Capture group index is outside the result");
    return _ranges[i];
}
- (NSTextCheckingResult *)resultByAdjustingRangesWithOffset:(NSInteger)offset {
    NSRange *ranges = (NSRange *)mineAlloc(_count, sizeof(NSRange));
    @try {
        for (NSUInteger i = 0; i < _count; ++i) {
            ranges[i] = _ranges[i];
            if (ranges[i].location == NSNotFound) continue;
            __int128 location = (__int128)ranges[i].location + offset;
            if (location < 0 || location >= NSNotFound || location + ranges[i].length > NSUIntegerMax)
                mineRaise(NSRangeException, @"Adjusted match range exceeds address space");
            ranges[i].location = (NSUInteger)location;
        }
        if (_type == NSTextCheckingTypeLink)
            return [NSTextCheckingResult linkCheckingResultWithRange:ranges[0] URL:_URL];
        if (_type == NSTextCheckingTypePhoneNumber)
            return [NSTextCheckingResult phoneNumberCheckingResultWithRange:ranges[0] phoneNumber:_phoneNumber];
        return [NSTextCheckingResult regularExpressionCheckingResultWithRanges:ranges count:_count regularExpression:_expression];
    } @finally { free(ranges); }
}
@end
