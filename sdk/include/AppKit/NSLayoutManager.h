/* SPDX-License-Identifier: MIT */
#pragma once
#import <AppKit/NSTextContainer.h>
#import <AppKit/NSTextStorage.h>
@class NSFont;
typedef NSInteger NSTypesetterBehavior;
enum {
    NSTypesetterLatestBehavior = -1,
    NSTypesetterOriginalBehavior = 0,
    NSTypesetterBehavior_10_2_WithCompatibility = 1,
    NSTypesetterBehavior_10_2 = 2,
    NSTypesetterBehavior_10_3 = 3,
    NSTypesetterBehavior_10_4 = 4
};
@interface NSLayoutManager : NSObject
@property(assign) NSTextStorage *textStorage;
@property(assign) id delegate;
@property BOOL usesFontLeading, allowsNonContiguousLayout, showsInvisibleCharacters, showsControlCharacters;
@property CGFloat hyphenationFactor;
@property(nonatomic) NSTypesetterBehavior typesetterBehavior;
@property(readonly, copy) NSArray<NSTextContainer *> *textContainers;
- (CGFloat)defaultLineHeightForFont:(NSFont *)font;
- (CGFloat)defaultBaselineOffsetForFont:(NSFont *)font;
- (void)addTextContainer:(NSTextContainer *)container;
- (void)insertTextContainer:(NSTextContainer *)container atIndex:(NSUInteger)index;
- (void)replaceTextStorage:(NSTextStorage *)storage;
- (void)removeTextContainerAtIndex:(NSUInteger)index;
@property(readonly) NSUInteger numberOfGlyphs;
- (void)ensureLayoutForTextContainer:(NSTextContainer *)container;
- (void)ensureGlyphsForCharacterRange:(NSRange)range;
- (void)ensureLayoutForCharacterRange:(NSRange)range;
- (void)ensureLayoutForGlyphRange:(NSRange)range;
- (void)ensureLayoutForBoundingRect:(NSRect)rect inTextContainer:(NSTextContainer *)container;
@property(readonly) NSUInteger firstUnlaidCharacterIndex, firstUnlaidGlyphIndex;
- (void)getFirstUnlaidCharacterIndex:(NSUInteger *)character glyphIndex:(NSUInteger *)glyph;
- (NSUInteger)characterIndexForGlyphAtIndex:(NSUInteger)glyph;
- (NSUInteger)glyphIndexForCharacterAtIndex:(NSUInteger)character;
- (NSTextContainer *)textContainerForGlyphAtIndex:(NSUInteger)glyph effectiveRange:(NSRangePointer)range;
- (NSRect)usedRectForTextContainer:(NSTextContainer *)container;
- (NSRange)glyphRangeForTextContainer:(NSTextContainer *)container;
- (NSRect)lineFragmentRectForGlyphAtIndex:(NSUInteger)index effectiveRange:(NSRangePointer)range;
- (NSRange)glyphRangeForCharacterRange:(NSRange)range actualCharacterRange:(NSRangePointer)actual;
- (NSRange)characterRangeForGlyphRange:(NSRange)range actualGlyphRange:(NSRangePointer)actual;
- (NSRect)boundingRectForGlyphRange:(NSRange)range inTextContainer:(NSTextContainer *)container;
@end
