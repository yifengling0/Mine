/* SPDX-License-Identifier: MIT */
#pragma once
#import <Foundation/Foundation.h>
#import <CoreGraphics/CoreGraphics.h>

@interface NSTextLineFragment : NSObject <NSSecureCoding>
- (instancetype)initWithAttributedString:(NSAttributedString *)string range:(NSRange)range;
- (instancetype)initWithString:(NSString *)string attributes:(NSDictionary *)attributes range:(NSRange)range;
@property(readonly, retain) NSAttributedString *attributedString;
@property(readonly) NSRange characterRange;
@property(readonly) CGRect typographicBounds;
@property(readonly) CGPoint glyphOrigin;
- (void)drawAtPoint:(CGPoint)point inContext:(CGContextRef)context;
- (CGPoint)locationForCharacterAtIndex:(NSInteger)index;
- (NSInteger)characterIndexForPoint:(CGPoint)point;
- (CGFloat)fractionOfDistanceThroughGlyphForPoint:(CGPoint)point;
@end
