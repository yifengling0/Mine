/* SPDX-License-Identifier: MIT */
#pragma once
#import <AppKit/NSView.h>
@class NSColor, NSLayoutManager, NSTextContainer, NSTextTable;

typedef NSUInteger NSTextBlockValueType, NSTextBlockDimension, NSTextBlockVerticalAlignment, NSTextTableLayoutAlgorithm;
typedef NSInteger NSTextBlockLayer;
enum { NSTextBlockAbsoluteValueType, NSTextBlockPercentageValueType };
enum { NSTextBlockWidth, NSTextBlockMinimumWidth, NSTextBlockMaximumWidth,
       NSTextBlockHeight = 4, NSTextBlockMinimumHeight, NSTextBlockMaximumHeight };
enum { NSTextBlockPadding = -1, NSTextBlockBorder, NSTextBlockMargin };
enum { NSTextBlockTopAlignment, NSTextBlockMiddleAlignment, NSTextBlockBottomAlignment, NSTextBlockBaselineAlignment };
enum { NSTextTableAutomaticLayoutAlgorithm, NSTextTableFixedLayoutAlgorithm };

@interface NSTextBlock : NSObject <NSCopying, NSSecureCoding>
- (void)setValue:(CGFloat)value type:(NSTextBlockValueType)type forDimension:(NSTextBlockDimension)dimension;
- (CGFloat)valueForDimension:(NSTextBlockDimension)dimension;
- (NSTextBlockValueType)valueTypeForDimension:(NSTextBlockDimension)dimension;
- (void)setContentWidth:(CGFloat)value type:(NSTextBlockValueType)type;
@property(readonly) CGFloat contentWidth;
@property(readonly) NSTextBlockValueType contentWidthValueType;
- (void)setWidth:(CGFloat)value type:(NSTextBlockValueType)type forLayer:(NSTextBlockLayer)layer edge:(NSRectEdge)edge;
- (void)setWidth:(CGFloat)value type:(NSTextBlockValueType)type forLayer:(NSTextBlockLayer)layer;
- (CGFloat)widthForLayer:(NSTextBlockLayer)layer edge:(NSRectEdge)edge;
- (NSTextBlockValueType)widthValueTypeForLayer:(NSTextBlockLayer)layer edge:(NSRectEdge)edge;
@property(nonatomic) NSTextBlockVerticalAlignment verticalAlignment;
@property(nonatomic, copy) NSColor *backgroundColor;
- (void)setBorderColor:(NSColor *)color forEdge:(NSRectEdge)edge;
- (void)setBorderColor:(NSColor *)color;
- (NSColor *)borderColorForEdge:(NSRectEdge)edge;
- (NSRect)rectForLayoutAtPoint:(NSPoint)point inRect:(NSRect)rect textContainer:(NSTextContainer *)container characterRange:(NSRange)range;
- (NSRect)boundsRectForContentRect:(NSRect)content inRect:(NSRect)rect textContainer:(NSTextContainer *)container characterRange:(NSRange)range;
- (void)drawBackgroundWithFrame:(NSRect)frame inView:(NSView *)view characterRange:(NSRange)range layoutManager:(NSLayoutManager *)manager;
@end

@interface NSTextTableBlock : NSTextBlock
- (instancetype)initWithTable:(NSTextTable *)table startingRow:(NSInteger)row rowSpan:(NSInteger)rowSpan
               startingColumn:(NSInteger)column columnSpan:(NSInteger)columnSpan;
@property(readonly) NSTextTable *table;
@property(readonly) NSInteger startingRow, rowSpan, startingColumn, columnSpan;
@end

@interface NSTextTable : NSTextBlock
@property(nonatomic) NSUInteger numberOfColumns;
@property(nonatomic) NSTextTableLayoutAlgorithm layoutAlgorithm;
@property(nonatomic) BOOL collapsesBorders, hidesEmptyCells;
- (NSRect)rectForBlock:(NSTextTableBlock *)block layoutAtPoint:(NSPoint)point inRect:(NSRect)rect
        textContainer:(NSTextContainer *)container characterRange:(NSRange)range;
- (NSRect)boundsRectForBlock:(NSTextTableBlock *)block contentRect:(NSRect)content inRect:(NSRect)rect
              textContainer:(NSTextContainer *)container characterRange:(NSRange)range;
- (void)drawBackgroundForBlock:(NSTextTableBlock *)block withFrame:(NSRect)frame inView:(NSView *)view
               characterRange:(NSRange)range layoutManager:(NSLayoutManager *)manager;
@end
