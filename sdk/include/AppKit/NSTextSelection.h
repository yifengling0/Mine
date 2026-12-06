/* SPDX-License-Identifier: MIT */
#pragma once
#import <AppKit/NSTextRange.h>

typedef NS_ENUM(NSInteger, NSTextSelectionGranularity) {
    NSTextSelectionGranularityCharacter,
    NSTextSelectionGranularityWord,
    NSTextSelectionGranularityParagraph,
    NSTextSelectionGranularityLine,
    NSTextSelectionGranularitySentence,
};
typedef NS_ENUM(NSInteger, NSTextSelectionAffinity) {
    NSTextSelectionAffinityUpstream,
    NSTextSelectionAffinityDownstream,
};

@interface NSTextSelection : NSObject <NSSecureCoding>
- (instancetype)initWithRanges:(NSArray<NSTextRange *> *)ranges affinity:(NSTextSelectionAffinity)affinity
    granularity:(NSTextSelectionGranularity)granularity;
- (instancetype)initWithRange:(NSTextRange *)range affinity:(NSTextSelectionAffinity)affinity
    granularity:(NSTextSelectionGranularity)granularity;
- (instancetype)initWithLocation:(id<NSTextLocation>)location affinity:(NSTextSelectionAffinity)affinity;
@property(readonly, copy) NSArray<NSTextRange *> *textRanges;
@property(readonly) NSTextSelectionGranularity granularity;
@property(readonly) NSTextSelectionAffinity affinity;
@property(readonly, getter=isTransient) BOOL transient;
@property CGFloat anchorPositionOffset;
@property(getter=isLogical) BOOL logical;
@property(retain) id<NSTextLocation> secondarySelectionLocation;
@property(copy) NSDictionary<NSString *, id> *typingAttributes;
- (NSTextSelection *)textSelectionWithTextRanges:(NSArray<NSTextRange *> *)ranges;
@end
