/* SPDX-License-Identifier: MIT -- AppKit text-block model, box geometry, and cell drawing. */
#import <AppKit/NSTextTable.h>
#import <AppKit/NSColor.h>
#import <AppKit/NSGraphics.h>
#import <AppKit/NSLayoutManager.h>
#import <Foundation/Foundation.h>
#include <math.h>
#include <string.h>

typedef struct {
    CGFloat value;
    NSTextBlockValueType type;
    BOOL specified;
} BlockLength;

static BOOL validDimension(NSTextBlockDimension dimension) {
    return dimension <= NSTextBlockMaximumHeight && dimension != 3;
}
static BOOL validEdge(NSRectEdge edge) { return edge <= NSMaxYEdge; }
static BOOL validLayer(NSTextBlockLayer layer) { return layer >= NSTextBlockPadding && layer <= NSTextBlockMargin; }
static BOOL validLength(CGFloat value, NSTextBlockValueType type) {
    return value >= 0 && isfinite(value) && type <= NSTextBlockPercentageValueType;
}
static CGFloat resolve(BlockLength length, CGFloat available) {
    return length.type == NSTextBlockPercentageValueType ? (length.value / 100) * available : length.value;
}
static CGFloat constrain(CGFloat available, BlockLength desired, BlockLength minimum, BlockLength maximum) {
    CGFloat size = desired.specified ? resolve(desired, available) : available;
    if (maximum.specified) size = fmin(size, resolve(maximum, available));
    if (minimum.specified) size = fmax(size, resolve(minimum, available));
    return size;
}
static NSString *lengthKey(NSString *group, NSUInteger index) {
    return [NSString stringWithFormat:@"%@%lu", group, (unsigned long)index];
}
static void encodeLength(NSCoder *coder, NSString *key, BlockLength length) {
    if (!length.specified) return;
    [coder encodeDouble:length.value forKey:key];
    [coder encodeInteger:length.type forKey:[key stringByAppendingString:@"Type"]];
}
static BlockLength decodeLength(NSCoder *coder, NSString *key) {
    if (![coder containsValueForKey:key]) return (BlockLength){0};
    CGFloat value = [coder decodeDoubleForKey:key];
    NSInteger type = [coder decodeIntegerForKey:[key stringByAppendingString:@"Type"]];
    return validLength(value, type) ? (BlockLength){value, type, YES} : (BlockLength){0};
}

@interface NSTextBlock (MineTextGeometry)
- (NSRect)mineLayoutAtPoint:(NSPoint)point inRect:(NSRect)rect collapse:(BOOL)collapse;
- (NSRect)mineBoundsForContent:(NSRect)content inRect:(NSRect)rect collapse:(BOOL)collapse;
- (void)mineDrawBackground:(NSRect)frame collapse:(BOOL)collapse;
@end

@implementation NSTextBlock {
    BlockLength _dimensions[7], _edges[3][4];
    NSColor *_borderColors[4];
}
+ (BOOL)supportsSecureCoding { return YES; }
- (instancetype)initWithCoder:(NSCoder *)coder {
    if ((self = [super init])) {
        for (NSUInteger i = 0; i < 7; ++i) _dimensions[i] = decodeLength(coder, lengthKey(@"Dimension", i));
        for (NSUInteger layer = 0; layer < 3; ++layer)
            for (NSUInteger edge = 0; edge < 4; ++edge)
                _edges[layer][edge] = decodeLength(coder, lengthKey(@"Edge", layer * 4 + edge));
        for (NSUInteger edge = 0; edge < 4; ++edge)
            _borderColors[edge] = [[coder decodeObjectOfClass:NSColor.class forKey:lengthKey(@"Color", edge)] copy];
        _backgroundColor = [[coder decodeObjectOfClass:NSColor.class forKey:@"Background"] copy];
        _verticalAlignment = [coder decodeIntegerForKey:@"VerticalAlignment"];
    }
    return self;
}
- (void)encodeWithCoder:(NSCoder *)coder {
    for (NSUInteger i = 0; i < 7; ++i) encodeLength(coder, lengthKey(@"Dimension", i), _dimensions[i]);
    for (NSUInteger layer = 0; layer < 3; ++layer)
        for (NSUInteger edge = 0; edge < 4; ++edge)
            encodeLength(coder, lengthKey(@"Edge", layer * 4 + edge), _edges[layer][edge]);
    for (NSUInteger edge = 0; edge < 4; ++edge)
        if (_borderColors[edge]) [coder encodeObject:_borderColors[edge] forKey:lengthKey(@"Color", edge)];
    [coder encodeObject:_backgroundColor forKey:@"Background"];
    [coder encodeInteger:_verticalAlignment forKey:@"VerticalAlignment"];
}
- (id)copyWithZone:(NSZone *)zone {
    NSTextBlock *copy = [[[self class] allocWithZone:zone] init];
    memcpy(copy->_dimensions, _dimensions, sizeof(_dimensions));
    memcpy(copy->_edges, _edges, sizeof(_edges));
    for (NSUInteger edge = 0; edge < 4; ++edge) copy->_borderColors[edge] = [_borderColors[edge] copy];
    copy->_backgroundColor = [_backgroundColor copy];
    copy->_verticalAlignment = _verticalAlignment;
    return copy;
}
- (void)dealloc {
    for (NSUInteger edge = 0; edge < 4; ++edge) [_borderColors[edge] release];
    [_backgroundColor release];
    [super dealloc];
}
- (void)setValue:(CGFloat)value type:(NSTextBlockValueType)type forDimension:(NSTextBlockDimension)dimension {
    if (validDimension(dimension) && validLength(value, type)) _dimensions[dimension] = (BlockLength){value, type, YES};
}
- (CGFloat)valueForDimension:(NSTextBlockDimension)dimension { return validDimension(dimension) ? _dimensions[dimension].value : 0; }
- (NSTextBlockValueType)valueTypeForDimension:(NSTextBlockDimension)dimension {
    return validDimension(dimension) ? _dimensions[dimension].type : NSTextBlockAbsoluteValueType;
}
- (void)setContentWidth:(CGFloat)value type:(NSTextBlockValueType)type { [self setValue:value type:type forDimension:NSTextBlockWidth]; }
- (CGFloat)contentWidth { return _dimensions[NSTextBlockWidth].value; }
- (NSTextBlockValueType)contentWidthValueType { return _dimensions[NSTextBlockWidth].type; }
- (void)setWidth:(CGFloat)value type:(NSTextBlockValueType)type forLayer:(NSTextBlockLayer)layer edge:(NSRectEdge)edge {
    if (validEdge(edge) && validLayer(layer) && validLength(value, type)) _edges[layer + 1][edge] = (BlockLength){value, type, YES};
}
- (void)setWidth:(CGFloat)value type:(NSTextBlockValueType)type forLayer:(NSTextBlockLayer)layer {
    for (NSRectEdge edge = NSMinXEdge; edge <= NSMaxYEdge; ++edge) [self setWidth:value type:type forLayer:layer edge:edge];
}
- (CGFloat)widthForLayer:(NSTextBlockLayer)layer edge:(NSRectEdge)edge {
    return validEdge(edge) && validLayer(layer) ? _edges[layer + 1][edge].value : 0;
}
- (NSTextBlockValueType)widthValueTypeForLayer:(NSTextBlockLayer)layer edge:(NSRectEdge)edge {
    return validEdge(edge) && validLayer(layer) ? _edges[layer + 1][edge].type : NSTextBlockAbsoluteValueType;
}
- (void)setBorderColor:(NSColor *)color forEdge:(NSRectEdge)edge {
    if (!validEdge(edge)) return;
    NSColor *next = [color copy];
    [_borderColors[edge] release];
    _borderColors[edge] = next;
}
- (void)setBorderColor:(NSColor *)color {
    for (NSRectEdge edge = NSMinXEdge; edge <= NSMaxYEdge; ++edge) [self setBorderColor:color forEdge:edge];
}
- (NSColor *)borderColorForEdge:(NSRectEdge)edge { return validEdge(edge) ? _borderColors[edge] : nil; }
- (CGFloat)mineInset:(NSRectEdge)edge width:(CGFloat)width collapse:(BOOL)collapse {
    CGFloat border = resolve(_edges[NSTextBlockBorder + 1][edge], width);
    return resolve(_edges[NSTextBlockPadding + 1][edge], width) + resolve(_edges[NSTextBlockMargin + 1][edge], width) +
        (collapse ? border / 2 : border);
}
- (NSRect)mineLayoutAtPoint:(NSPoint)point inRect:(NSRect)rect collapse:(BOOL)collapse {
    CGFloat width = fmax(0, rect.size.width);
    CGFloat left = [self mineInset:NSMinXEdge width:width collapse:collapse];
    CGFloat right = [self mineInset:NSMaxXEdge width:width collapse:collapse];
    CGFloat top = [self mineInset:NSMinYEdge width:width collapse:collapse];
    CGFloat bottom = [self mineInset:NSMaxYEdge width:width collapse:collapse];
    CGFloat x = fmax(point.x, NSMinX(rect)) + left, y = fmax(point.y, NSMinY(rect)) + top;
    return NSMakeRect(x, y,
        constrain(fmax(0, NSMaxX(rect) - x - right), _dimensions[NSTextBlockWidth], _dimensions[NSTextBlockMinimumWidth], _dimensions[NSTextBlockMaximumWidth]),
        constrain(fmax(0, NSMaxY(rect) - y - bottom), _dimensions[NSTextBlockHeight], _dimensions[NSTextBlockMinimumHeight], _dimensions[NSTextBlockMaximumHeight]));
}
- (NSRect)mineBoundsForContent:(NSRect)content inRect:(NSRect)rect collapse:(BOOL)collapse {
    CGFloat width = fmax(0, rect.size.width);
    CGFloat left = [self mineInset:NSMinXEdge width:width collapse:collapse];
    CGFloat right = [self mineInset:NSMaxXEdge width:width collapse:collapse];
    CGFloat top = [self mineInset:NSMinYEdge width:width collapse:collapse];
    CGFloat bottom = [self mineInset:NSMaxYEdge width:width collapse:collapse];
    return NSMakeRect(content.origin.x - left, content.origin.y - top, content.size.width + left + right,
                      content.size.height + top + bottom);
}
- (void)mineDrawBackground:(NSRect)frame collapse:(BOOL)collapse {
    CGFloat width = fmax(0, frame.size.width);
    CGFloat left = resolve(_edges[NSTextBlockMargin + 1][NSMinXEdge], width);
    CGFloat right = resolve(_edges[NSTextBlockMargin + 1][NSMaxXEdge], width);
    CGFloat top = resolve(_edges[NSTextBlockMargin + 1][NSMinYEdge], width);
    CGFloat bottom = resolve(_edges[NSTextBlockMargin + 1][NSMaxYEdge], width);
    NSRect box = NSMakeRect(frame.origin.x + left, frame.origin.y + top, frame.size.width - left - right,
                           frame.size.height - top - bottom);
    if (NSIsEmptyRect(box)) return;
    if (_backgroundColor) { [_backgroundColor setFill]; NSRectFill(box); }
    for (NSRectEdge edge = NSMinXEdge; edge <= NSMaxYEdge; ++edge) {
        NSColor *color = _borderColors[edge];
        if (!color) continue;
        CGFloat thickness = resolve(_edges[NSTextBlockBorder + 1][edge], width) * (collapse ? .5 : 1);
        if (thickness <= 0) continue;
        NSRect line, remainder;
        NSDivideRect(box, &line, &remainder, thickness, edge);
        [color setFill];
        NSRectFill(line);
    }
}
- (NSRect)rectForLayoutAtPoint:(NSPoint)point inRect:(NSRect)rect textContainer:(NSTextContainer *)container characterRange:(NSRange)range {
    (void)container; (void)range;
    return [self mineLayoutAtPoint:point inRect:rect collapse:NO];
}
- (NSRect)boundsRectForContentRect:(NSRect)content inRect:(NSRect)rect textContainer:(NSTextContainer *)container characterRange:(NSRange)range {
    (void)container; (void)range;
    return [self mineBoundsForContent:content inRect:rect collapse:NO];
}
- (void)drawBackgroundWithFrame:(NSRect)frame inView:(NSView *)view characterRange:(NSRange)range layoutManager:(NSLayoutManager *)manager {
    (void)view; (void)range; (void)manager;
    [self mineDrawBackground:frame collapse:NO];
}
@end

@implementation NSTextTableBlock
- (instancetype)initWithTable:(NSTextTable *)table startingRow:(NSInteger)row rowSpan:(NSInteger)rowSpan
               startingColumn:(NSInteger)column columnSpan:(NSInteger)columnSpan {
    if (!table || row < 0 || rowSpan <= 0 || column < 0 || columnSpan <= 0) { [self release]; return nil; }
    if ((self = [super init])) {
        _table = [table retain];
        _startingRow = row; _rowSpan = rowSpan; _startingColumn = column; _columnSpan = columnSpan;
    }
    return self;
}
- (instancetype)initWithCoder:(NSCoder *)coder {
    if ((self = [super initWithCoder:coder])) {
        _table = [[coder decodeObjectOfClass:NSTextTable.class forKey:@"Table"] retain];
        _startingRow = [coder decodeIntegerForKey:@"Row"];
        _rowSpan = [coder decodeIntegerForKey:@"RowSpan"];
        _startingColumn = [coder decodeIntegerForKey:@"Column"];
        _columnSpan = [coder decodeIntegerForKey:@"ColumnSpan"];
    }
    return self;
}
- (void)encodeWithCoder:(NSCoder *)coder {
    [super encodeWithCoder:coder];
    [coder encodeObject:_table forKey:@"Table"];
    [coder encodeInteger:_startingRow forKey:@"Row"];
    [coder encodeInteger:_rowSpan forKey:@"RowSpan"];
    [coder encodeInteger:_startingColumn forKey:@"Column"];
    [coder encodeInteger:_columnSpan forKey:@"ColumnSpan"];
}
- (id)copyWithZone:(NSZone *)zone {
    NSTextTableBlock *copy = [super copyWithZone:zone];
    copy->_table = [_table retain];
    copy->_startingRow = _startingRow; copy->_rowSpan = _rowSpan;
    copy->_startingColumn = _startingColumn; copy->_columnSpan = _columnSpan;
    return copy;
}
- (NSRect)rectForLayoutAtPoint:(NSPoint)point inRect:(NSRect)rect textContainer:(NSTextContainer *)container characterRange:(NSRange)range {
    return [_table rectForBlock:self layoutAtPoint:point inRect:rect textContainer:container characterRange:range];
}
- (NSRect)boundsRectForContentRect:(NSRect)content inRect:(NSRect)rect textContainer:(NSTextContainer *)container characterRange:(NSRange)range {
    return [_table boundsRectForBlock:self contentRect:content inRect:rect textContainer:container characterRange:range];
}
- (void)drawBackgroundWithFrame:(NSRect)frame inView:(NSView *)view characterRange:(NSRange)range layoutManager:(NSLayoutManager *)manager {
    [_table drawBackgroundForBlock:self withFrame:frame inView:view characterRange:range layoutManager:manager];
}
- (void)dealloc { [_table release]; [super dealloc]; }
@end

@implementation NSTextTable
- (instancetype)init {
    if ((self = [super init])) _numberOfColumns = 1;
    return self;
}
- (instancetype)initWithCoder:(NSCoder *)coder {
    if ((self = [super initWithCoder:coder])) {
        NSInteger columns = [coder decodeIntegerForKey:@"Columns"];
        _numberOfColumns = columns > 0 ? (NSUInteger)columns : 1;
        _layoutAlgorithm = [coder decodeIntegerForKey:@"Algorithm"];
        _collapsesBorders = [coder decodeBoolForKey:@"CollapsedBorders"];
        _hidesEmptyCells = [coder decodeBoolForKey:@"HideEmptyCells"];
    }
    return self;
}
- (void)encodeWithCoder:(NSCoder *)coder {
    [super encodeWithCoder:coder];
    [coder encodeInteger:_numberOfColumns forKey:@"Columns"];
    [coder encodeInteger:_layoutAlgorithm forKey:@"Algorithm"];
    [coder encodeBool:_collapsesBorders forKey:@"CollapsedBorders"];
    [coder encodeBool:_hidesEmptyCells forKey:@"HideEmptyCells"];
}
- (id)copyWithZone:(NSZone *)zone {
    NSTextTable *copy = [super copyWithZone:zone];
    copy->_numberOfColumns = _numberOfColumns;
    copy->_layoutAlgorithm = _layoutAlgorithm;
    copy->_collapsesBorders = _collapsesBorders;
    copy->_hidesEmptyCells = _hidesEmptyCells;
    return copy;
}
- (NSRect)rectForBlock:(NSTextTableBlock *)block layoutAtPoint:(NSPoint)point inRect:(NSRect)rect
        textContainer:(NSTextContainer *)container characterRange:(NSRange)range {
    NSRect table = [super rectForLayoutAtPoint:point inRect:rect textContainer:container characterRange:range];
    NSUInteger count = _numberOfColumns ?: 1;
    NSUInteger column = (NSUInteger)block.startingColumn;
    if (column >= count || block.columnSpan <= 0) return NSZeroRect;
    CGFloat width = table.size.width / count;
    NSUInteger span = (NSUInteger)block.columnSpan;
    NSRect cell = NSMakeRect(table.origin.x + width * column, table.origin.y,
        width * (span > count - column ? count - column : span), table.size.height);
    return [block mineLayoutAtPoint:cell.origin inRect:cell collapse:_collapsesBorders];
}
- (NSRect)boundsRectForBlock:(NSTextTableBlock *)block contentRect:(NSRect)content inRect:(NSRect)rect
              textContainer:(NSTextContainer *)container characterRange:(NSRange)range {
    (void)container; (void)range;
    return [block mineBoundsForContent:content inRect:rect collapse:_collapsesBorders];
}
- (void)drawBackgroundForBlock:(NSTextTableBlock *)block withFrame:(NSRect)frame inView:(NSView *)view
               characterRange:(NSRange)range layoutManager:(NSLayoutManager *)manager {
    (void)view;
    NSString *text = manager.textStorage.string;
    if (_hidesEmptyCells && text && range.location <= text.length && range.length <= text.length - range.location &&
        ![[[text substringWithRange:range] stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet] length])
        return;
    [block mineDrawBackground:frame collapse:_collapsesBorders];
}
@end
