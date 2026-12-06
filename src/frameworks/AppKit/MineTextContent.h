/* SPDX-License-Identifier: MIT */
#pragma once
#import <AppKit/NSLayoutManager.h>
#import <AppKit/NSTextContentManager.h>
#import <AppKit/NSTextLayoutManager.h>

@interface NSTextContentManager (MineTextBacking)
- (NSTextStorage *)mineTextStorageForLayout;
@end

@interface NSTextContentStorage (MineTextIndex)
- (NSTextRange *)mineTextRangeForCharacterRange:(NSRange)range;
- (NSRange)mineCharacterRangeForTextRange:(NSTextRange *)range;
- (void)mineReplaceTextRange:(NSTextRange *)range withAttributedString:(NSAttributedString *)string;
@end

@interface NSTextLayoutManager (MineTextBacking)
- (instancetype)mineInitWithLayoutManager:(NSLayoutManager *)manager;
- (NSLayoutManager *)mineBackingLayoutManager;
- (void)mineRelinquishBackingLayoutManager;
- (void)mineAttachTextContentManager:(NSTextContentManager *)manager;
- (void)mineTextBackingChanged;
- (NSAttributedString *)mineTextForLayout:(NSAttributedString *)source;
- (void)mineEnumerateFragmentsInBounds:(CGRect)bounds usingBlock:(BOOL (^)(NSTextLayoutFragment *))block;
@end

@interface NSLayoutManager (MineTextGeometry)
- (void)mineAttachModernLayoutManager:(NSTextLayoutManager *)manager;
- (NSUInteger)mineFirstCharacterForVerticalOffset:(CGFloat)offset inTextContainer:(NSTextContainer *)container;
@end

@interface NSTextContainer (MineTextBacking)
- (void)mineSetTextLayoutManager:(NSTextLayoutManager *)manager;
@end

@interface NSTextView (MineTextSelection)
- (void)mineApplyPrimaryTextSelection:(NSTextSelection *)selection;
@end

@interface NSTextLineFragment (MineTextGeometry)
- (void)mineSetLayoutBounds:(CGRect)bounds;
@end

@interface NSTextLayoutFragment (MineTextGeometry)
- (void)mineSetLayoutManager:(NSTextLayoutManager *)manager frame:(CGRect)frame
    lines:(NSArray<NSTextLineFragment *> *)lines;
@end
