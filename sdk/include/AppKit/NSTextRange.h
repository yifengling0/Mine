/* SPDX-License-Identifier: MIT */
#pragma once
#import <Foundation/Foundation.h>

@protocol NSTextLocation <NSObject>
- (NSComparisonResult)compare:(id<NSTextLocation>)location;
@end

@interface NSTextRange : NSObject
- (instancetype)initWithLocation:(id<NSTextLocation>)location endLocation:(id<NSTextLocation>)endLocation;
- (instancetype)initWithLocation:(id<NSTextLocation>)location;
- (instancetype)init __attribute__((unavailable));
+ (instancetype)new __attribute__((unavailable));
@property(readonly, getter=isEmpty) BOOL empty;
@property(readonly, retain) id<NSTextLocation> location, endLocation;
- (BOOL)isEqualToTextRange:(NSTextRange *)range;
- (BOOL)containsLocation:(id<NSTextLocation>)location;
- (BOOL)containsRange:(NSTextRange *)range;
- (BOOL)intersectsWithTextRange:(NSTextRange *)range;
- (instancetype)textRangeByIntersectingWithTextRange:(NSTextRange *)range;
- (instancetype)textRangeByFormingUnionWithTextRange:(NSTextRange *)range;
@end
