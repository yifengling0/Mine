/* SPDX-License-Identifier: MIT */
#import "AppKitPrivate.h"
#import "../Foundation/FoundationPrivate.h"
#import <AppKit/AppKit.h>
#include <math.h>
#include <sys/param.h>
@implementation NSMatrix {
    NSMutableArray *_rows;
    NSInteger _columns;
    NSMutableSet *_selection;
    NSCell *_lead, *_pressed, *_keyCell;
    Class _maker;
    NSMutableDictionary *_cellToolTips;
    NSUInteger _bindingSelectionDepth;
}
+ (void)initialize {
    if (self == NSMatrix.class) {
        [self exposeBinding:NSSelectedIndexBinding];
        [self exposeBinding:NSSelectedTagBinding];
    }
}
+ (BOOL)automaticallyNotifiesObserversForKey:(NSString *)key {
    if ([key isEqual:@"mineBindingSelectedIndex"] || [key isEqual:@"selectedTag"] ||
        [key isEqual:@"mineBindingSelectedTag"]) return NO;
    return [super automaticallyNotifiesObserversForKey:key];
}
- (NSNumber *)mineBindingSelectedIndex {
    NSInteger row=self.selectedRow,column=self.selectedColumn;
    return @(row<0 || column<0 ? -1 : row*_columns+column);
}
- (void)setMineBindingSelectedIndex:(NSNumber *)value {
    NSInteger index=value ? value.integerValue : -1;
    if (index<0) [self deselectAllCells];
    else if (_columns) [self selectCellAtRow:index/_columns column:index%_columns];
}
- (NSNumber *)mineBindingSelectedTag { return @(self.selectedTag); }
- (void)setMineBindingSelectedTag:(NSNumber *)value {
    if (value) [self selectCellWithTag:value.integerValue];
    else [self deselectAllCells];
}
+ (NSSet *)keyPathsForValuesAffectingMineBindingSelectedTag {
    return [NSSet setWithObject:@"selectedTag"];
}
- (void)mineBeginBindingSelectionChange {
    if (_bindingSelectionDepth++ == 0) {
        [self willChangeValueForKey:@"mineBindingSelectedIndex"];
        [self willChangeValueForKey:@"selectedTag"];
    }
}
- (void)mineEndBindingSelectionChange {
    if (--_bindingSelectionDepth == 0) {
        [self didChangeValueForKey:@"selectedTag"];
        [self didChangeValueForKey:@"mineBindingSelectedIndex"];
    }
}
- (instancetype)initWithFrame:(NSRect)f {
    return [self initWithFrame:f
                          mode:NSRadioModeMatrix
                     cellClass:[[self class] cellClass]
                  numberOfRows:0
               numberOfColumns:0];
}
- (instancetype)initWithFrame:(NSRect)f
                         mode:(NSMatrixMode)m
                    cellClass:(Class)c
                 numberOfRows:(NSInteger)r
              numberOfColumns:(NSInteger)n {
    if (![c isSubclassOfClass:NSCell.class]) {
        [self release];
        mineRaise(NSInvalidArgumentException, @"Matrix requires a cell class");
    }
    if ((self = [self initWithFrame:f mode:m prototype:nil numberOfRows:0 numberOfColumns:0])) {
        self.cellClass = c;
        [self renewRows:r columns:n];
    }
    return self;
}
- (instancetype)initWithFrame:(NSRect)f
                         mode:(NSMatrixMode)m
                    prototype:(NSCell *)prototype
                 numberOfRows:(NSInteger)r
              numberOfColumns:(NSInteger)c {
    if ((self = [super initWithFrame:f])) {
        _rows = [NSMutableArray new];
        _selection = [NSMutableSet new];
        _mode = m;
        _intercellSpacing = NSMakeSize(1, 1);
        _cellSize = NSMakeSize(100, 20);
        _maker = [[self class] cellClass];
        self.prototype = prototype;
        [self renewRows:r columns:c];
    }
    return self;
}
- (instancetype)initWithCoder:(NSCoder *)coder {
    if(!(self=[super initWithCoder:coder]))return nil;
    NSInteger rows=[coder decodeIntegerForKey:@"NSNumRows"],columns=[coder decodeIntegerForKey:@"NSNumCols"];
    NSArray *cells=[coder decodeObjectForKey:@"NSCells"];
    if(rows<0 || columns<0 || (rows && columns>NSIntegerMax/rows) ||
       (cells && ![cells isKindOfClass:NSArray.class]) || cells.count!=(NSUInteger)(rows*columns))
        mineRaise(NSInvalidArgumentException,@"Invalid archived matrix dimensions or cells");
    NSString *name=[coder decodeObjectForKey:@"NSCellClass"];
    if(name){Class cls=[name isKindOfClass:NSString.class] ? NSClassFromString(name) : Nil;
        if(![cls isSubclassOfClass:NSCell.class])mineRaise(NSInvalidArgumentException,@"Invalid archived matrix cell class");
        self.cellClass=cls;}
    NSCell *prototype=[coder decodeObjectForKey:@"NSProtoCell"];
    if(prototype)self.prototype=prototype;
    if([coder containsValueForKey:@"NSCellSize"])self.cellSize=[coder decodeSizeForKey:@"NSCellSize"];
    if([coder containsValueForKey:@"NSIntercellSpacing"])self.intercellSpacing=[coder decodeSizeForKey:@"NSIntercellSpacing"];
    // Archive field reference: MIT Cocotron 9cda7d719428, NSMatrix.m.
    // The decoding and storage below use Mine's existing matrix behavior.
    if([coder containsValueForKey:@"NSMatrixFlags"]){
        NSUInteger flags=[coder decodeIntegerForKey:@"NSMatrixFlags"];
        _mode=(flags&0x80000000U)?NSHighlightModeMatrix:(flags&0x40000000U)?NSRadioModeMatrix:
              (flags&0x20000000U)?NSListModeMatrix:NSTrackModeMatrix;
        _allowsEmptySelection=(flags&0x10000000U)!=0;
    }
    for(NSCell *old in self.cells)old.controlView=nil;
    [_rows removeAllObjects];[_selection removeAllObjects];_lead=nil;_columns=columns;
    for(NSInteger i=0;i<rows;i++){
        NSMutableArray *row=[NSMutableArray arrayWithCapacity:columns];
        for(NSInteger j=0;j<columns;j++){
            NSCell *cell=cells[i*columns+j];
            if(![cell isKindOfClass:NSCell.class])mineRaise(NSInvalidArgumentException,@"Invalid archived matrix cell");
            cell.controlView=self;[row addObject:cell];
        }
        [_rows addObject:row];
    }
    for(NSCell *cell in self.cells)if(cell.state){[_selection addObject:cell];_lead=cell;}
    NSCell *selected=[coder decodeObjectForKey:@"NSSelectedCell"];
    NSInteger row=[coder containsValueForKey:@"NSSelectedRow"]?[coder decodeIntegerForKey:@"NSSelectedRow"]:-1;
    NSInteger column=[coder containsValueForKey:@"NSSelectedCol"]?[coder decodeIntegerForKey:@"NSSelectedCol"]:-1;
    if(selected)[self selectCell:selected];
    else if(row>=0 && column>=0)[self selectCellAtRow:row column:column];
    else if(_mode!=NSListModeMatrix && _lead)[self selectCell:_lead];
    [self invalidateIntrinsicContentSize];
    return self;
}
- (BOOL)isFlipped {
    return YES;
}
- (BOOL)acceptsFirstResponder {
    return self.enabled;
}
- (Class)cellClass {
    return _maker;
}
- (void)setCellClass:(Class)c {
    if (![c isSubclassOfClass:NSCell.class])
        mineRaise(NSInvalidArgumentException, @"Matrix requires a cell class");
    _maker = c;
    [_prototype release];
    _prototype = nil;
}
- (void)setPrototype:(NSCell *)p {
    if (p && ![p isKindOfClass:NSCell.class])
        mineRaise(NSInvalidArgumentException, @"Matrix requires a cell prototype");
    [p retain];
    [_prototype release];
    _prototype = p;
    if (p)
        _maker = p.class;
}
- (NSCell *)mineNewCell {
    NSCell *cell = _prototype ? [_prototype copy] : [[_maker alloc] init];
    cell.controlView = self;
    return [cell autorelease];
}
- (NSInteger)numberOfRows {
    return _rows.count;
}
- (NSInteger)numberOfColumns {
    return _columns;
}
- (void)getNumberOfRows:(NSInteger *)r columns:(NSInteger *)c {
    if (r)
        *r = self.numberOfRows;
    if (c)
        *c = _columns;
}
- (NSArray *)cells {
    NSMutableArray *cells = [NSMutableArray array];
    for (NSArray *row in _rows)
        [cells addObjectsFromArray:row];
    return [[cells copy] autorelease];
}
- (NSCell *)cellAtRow:(NSInteger)r column:(NSInteger)c {
    return r >= 0 && r < self.numberOfRows && c >= 0 && c < _columns ? _rows[r][c] : nil;
}
- (void)putCell:(NSCell *)cell atRow:(NSInteger)r column:(NSInteger)c {
    NSCell *old=[self cellAtRow:r column:c];
    if(!old)mineRaise(NSRangeException,@"Matrix cell out of bounds");
    if(![cell isKindOfClass:NSCell.class])mineRaise(NSInvalidArgumentException,@"Matrix requires a cell");
    if(old==cell){[self setNeedsDisplayInRect:[self cellFrameAtRow:r column:c]];return;}
    [self mineBeginBindingSelectionChange];
    @try {
        // Selection belongs to the matrix position, not to the removed cell object.
        BOOL selected=[_selection containsObject:old],lead=(_lead==old),key=(_keyCell==old);
        [cell retain];
        [self mineDiscard:old];
        [_rows[r] replaceObjectAtIndex:c withObject:cell];
        cell.controlView=self;
        if(selected)[_selection addObject:cell];
        if(lead)_lead=cell;
        if(key)_keyCell=cell;
        [cell release];
        [self setNeedsDisplayInRect:[self cellFrameAtRow:r column:c]];
    } @finally { [self mineEndBindingSelectionChange]; }
}
- (BOOL)getRow:(NSInteger *)r column:(NSInteger *)c ofCell:(NSCell *)cell {
    if (r)
        *r = -1;
    if (c)
        *c = -1;
    if (!cell)
        return NO;
    NSInteger i = 0;
    for (NSArray *row in _rows) {
        NSUInteger j = [row indexOfObject:cell];
        if (j != NSNotFound) {
            if (r)
                *r = i;
            if (c)
                *c = j;
            return YES;
        }
        i++;
    }
    return NO;
}
- (NSRect)mineFrameForCell:(NSCell *)cell {
    NSInteger row,column;
    return cell && [self getRow:&row column:&column ofCell:cell] ? [self cellFrameAtRow:row column:column] : NSZeroRect;
}
- (NSRect)cellFrameAtRow:(NSInteger)r column:(NSInteger)c {
    if (![self cellAtRow:r column:c])
        return NSZeroRect;
    return (NSRect){
        NSMakePoint(NSMinX(self.bounds) + c * (_cellSize.width + _intercellSpacing.width),
                    NSMinY(self.bounds) + r * (_cellSize.height + _intercellSpacing.height)),
        _cellSize};
}
- (BOOL)getRow:(NSInteger *)r column:(NSInteger *)c forPoint:(NSPoint)p {
    if (r)
        *r = -1;
    if (c)
        *c = -1;
    CGFloat x = p.x - NSMinX(self.bounds), y = p.y - NSMinY(self.bounds);
    CGFloat dx = _cellSize.width + _intercellSpacing.width,
            dy = _cellSize.height + _intercellSpacing.height;
    if (x < 0 || y < 0 || dx <= 0 || dy <= 0 || x >= dx * _columns || y >= dy * self.numberOfRows)
        return NO;
    NSInteger ri = (NSInteger)(y / dy), ci = (NSInteger)(x / dx);
    if (!NSPointInRect(p, [self cellFrameAtRow:ri column:ci]))
        return NO;
    if (r)
        *r = ri;
    if (c)
        *c = ci;
    return YES;
}
- (NSCell *)cellWithTag:(NSInteger)t {
    for (NSArray *row in _rows)
        for (NSCell *cell in row)
            if (cell.tag == t)
                return cell;
    return nil;
}
- (void)setToolTip:(NSString *)text forCell:(NSCell *)cell {
    if (![self getRow:NULL column:NULL ofCell:cell]) return;
    NSValue *key=[NSValue valueWithPointer:cell];
    if (text) {
        if (!_cellToolTips) _cellToolTips=[NSMutableDictionary new];
        _cellToolTips[key]=[[text copy] autorelease];
    } else [_cellToolTips removeObjectForKey:key];
}
- (NSString *)toolTipForCell:(NSCell *)cell {
    return cell ? _cellToolTips[[NSValue valueWithPointer:cell]] : nil;
}
- (NSString *)mineToolTipAtWindowPoint:(NSPoint)point {
    NSInteger row,column;
    if ([self getRow:&row column:&column forPoint:[self convertPoint:point fromView:nil]]) {
        NSString *text=[self toolTipForCell:[self cellAtRow:row column:column]];
        if (text.length) return text;
    }
    return [super mineToolTipAtWindowPoint:point];
}
- (void)removeAllToolTips {
    [_cellToolTips removeAllObjects];
    [super removeAllToolTips];
}
- (NSCell *)selectedCell {
    return _lead;
}
- (NSCell *)keyCell {
    return _keyCell ?: _lead ?: [self cellAtRow:0 column:0];
}
- (void)setKeyCell:(NSCell *)cell {
    if (cell && ![self getRow:NULL column:NULL ofCell:cell]) return;
    _keyCell = cell;
}
- (NSInteger)selectedRow {
    NSInteger r;
    [self getRow:&r column:NULL ofCell:_lead];
    return r;
}
- (NSInteger)selectedColumn {
    NSInteger c;
    [self getRow:NULL column:&c ofCell:_lead];
    return c;
}
- (NSArray *)selectedCells {
    NSMutableArray *result = [NSMutableArray array];
    for (NSArray *row in _rows)
        for (NSCell *c in row)
            if ([_selection containsObject:c])
                [result addObject:c];
    return [[result copy] autorelease];
}
- (void)mineRemoveSelection:(NSCell *)c {
    if (!c)
        return;
    [self mineBeginBindingSelectionChange];
    @try {
        c.state = 0;
        [_selection removeObject:c];
        if (_lead == c)
            _lead = [_selection anyObject];
    } @finally { [self mineEndBindingSelectionChange]; }
}
- (void)mineClear {
    [self mineBeginBindingSelectionChange];
    @try {
        for (NSCell *old in _selection)
            old.state = 0;
        [_selection removeAllObjects];
        _lead = nil;
    } @finally { [self mineEndBindingSelectionChange]; }
}
- (void)selectCell:(NSCell *)c {
    if (![self getRow:NULL column:NULL ofCell:c])
        return;
    [self mineBeginBindingSelectionChange];
    @try {
        if (_mode != NSListModeMatrix)
            [self mineClear];
        [_selection addObject:c];
        _lead = c;
        c.state = 1;
        [self setNeedsDisplay:YES];
    } @finally { [self mineEndBindingSelectionChange]; }
}
- (void)selectCellAtRow:(NSInteger)r column:(NSInteger)c {
    [self selectCell:[self cellAtRow:r column:c]];
}
- (BOOL)selectCellWithTag:(NSInteger)t {
    NSCell *c = [self cellWithTag:t];
    if (c)
        [self selectCell:c];
    return c != nil;
}
- (void)deselectSelectedCell {
    if (_mode == NSRadioModeMatrix && !_allowsEmptySelection)
        return;
    [self mineRemoveSelection:_lead];
    [self setNeedsDisplay:YES];
}
- (void)deselectAllCells {
    if (_mode == NSRadioModeMatrix && !_allowsEmptySelection)
        return;
    [self mineClear];
    [self setNeedsDisplay:YES];
}
- (void)mineEnsureSelection {
    if (_mode == NSRadioModeMatrix) {
        if (_selection.count > 1)
            [self selectCell:_lead];
        if (!_allowsEmptySelection && !_lead)
            [self selectCell:[self cellAtRow:0 column:0]];
    }
    [self setNeedsDisplay:YES];
}
- (void)setAllowsEmptySelection:(BOOL)b {
    _allowsEmptySelection = b;
    [self mineEnsureSelection];
}
- (void)setMode:(NSMatrixMode)m {
    _mode = m;
    [self mineEnsureSelection];
}
- (void)setState:(NSInteger)value atRow:(NSInteger)r column:(NSInteger)c {
    NSCell *cell = [self cellAtRow:r column:c];
    if (!cell)
        return;
    if (value) {
        [self selectCell:cell];
        cell.state = value;
    } else if (_mode != NSRadioModeMatrix || _allowsEmptySelection || cell != _lead) {
        [self mineRemoveSelection:cell];
    }
    [self setNeedsDisplay:YES];
}
- (void)mineDiscard:(NSCell *)v {
    if (_keyCell == v) _keyCell = nil;
    [_cellToolTips removeObjectForKey:[NSValue valueWithPointer:v]];
    if ([_selection containsObject:v])
        [self mineRemoveSelection:v];
    if (_pressed == v)
        _pressed = nil;
    v.controlView = nil;
}
- (void)renewRows:(NSInteger)r columns:(NSInteger)c {
    if (r < 0 || c < 0 || (r && c > NSIntegerMax / r))
        mineRaise(NSInvalidArgumentException, @"Invalid matrix dimensions");
    [self mineBeginBindingSelectionChange];
    @try {
        NSMutableArray *next = [NSMutableArray arrayWithCapacity:r];
        for (NSInteger i = 0; i < r; i++) {
            NSMutableArray *row = [NSMutableArray arrayWithCapacity:c];
            for (NSInteger j = 0; j < c; j++)
                [row addObject:[self cellAtRow:i column:j] ?: [self mineNewCell]];
            [next addObject:row];
        }
        for (NSInteger i = 0; i < self.numberOfRows; i++)
            for (NSInteger j = (i < r ? c : 0); j < _columns; j++)
                [self mineDiscard:_rows[i][j]];
        [_rows setArray:next];
        _columns = c;
        [self invalidateIntrinsicContentSize];
        [self mineEnsureSelection];
    } @finally { [self mineEndBindingSelectionChange]; }
}
- (void)insertRow:(NSInteger)i {
    if (i < 0 || i > self.numberOfRows)
        mineRaise(NSRangeException, @"Matrix row out of bounds");
    [self mineBeginBindingSelectionChange];
    @try {
        NSMutableArray *row = [NSMutableArray arrayWithCapacity:_columns];
        for (NSInteger j = 0; j < _columns; j++)
            [row addObject:[self mineNewCell]];
        [_rows insertObject:row atIndex:i];
        [self invalidateIntrinsicContentSize];
        [self mineEnsureSelection];
    } @finally { [self mineEndBindingSelectionChange]; }
}
- (void)addRow {
    [self insertRow:self.numberOfRows];
}
- (void)addRowWithCells:(NSArray<NSCell *> *)cells {
    NSUInteger supplied = cells.count;
    if (!supplied) {
        [self addRow];
        return;
    }

    BOOL empty = !self.numberOfRows || !_columns;
    NSUInteger columns = empty ? supplied : (NSUInteger)_columns;
    NSUInteger used = MIN(columns, supplied);
    for (NSUInteger column = 0; column < used; column++)
        if (![cells[column] isKindOfClass:NSCell.class])
            mineRaise(NSInvalidArgumentException, @"Matrix requires a cell");

    [self mineBeginBindingSelectionChange];
    @try {
        NSMutableArray *row = [NSMutableArray arrayWithCapacity:columns];
        for (NSUInteger column = 0; column < used; column++)
            [row addObject:cells[column]];
        while (row.count < columns)
            [row addObject:[self mineNewCell]];
        if (empty) {
            [_rows removeAllObjects];
            _columns = columns;
        }
        [_rows addObject:row];
        [self invalidateIntrinsicContentSize];
        for (NSCell *cell in row)
            cell.controlView = self;
        [self mineEnsureSelection];
    } @finally { [self mineEndBindingSelectionChange]; }
}
- (void)removeRow:(NSInteger)i {
    if (i < 0 || i >= self.numberOfRows)
        mineRaise(NSRangeException, @"Matrix row out of bounds");
    [self mineBeginBindingSelectionChange];
    @try {
        for (NSCell *c in _rows[i])
            [self mineDiscard:c];
        [_rows removeObjectAtIndex:i];
        [self invalidateIntrinsicContentSize];
        [self mineEnsureSelection];
    } @finally { [self mineEndBindingSelectionChange]; }
}
- (void)insertColumn:(NSInteger)i {
    if (i < 0 || i > _columns)
        mineRaise(NSRangeException, @"Matrix column out of bounds");
    [self mineBeginBindingSelectionChange];
    @try {
        NSMutableArray *newCells = [NSMutableArray array];
        for (NSInteger j = 0; j < self.numberOfRows; j++)
            [newCells addObject:[self mineNewCell]];
        for (NSInteger j = 0; j < self.numberOfRows; j++)
            [_rows[j] insertObject:newCells[j] atIndex:i];
        _columns++;
        [self invalidateIntrinsicContentSize];
        [self mineEnsureSelection];
    } @finally { [self mineEndBindingSelectionChange]; }
}
- (void)addColumn {
    [self insertColumn:_columns];
}
- (void)removeColumn:(NSInteger)i {
    if (i < 0 || i >= _columns)
        mineRaise(NSRangeException, @"Matrix column out of bounds");
    [self mineBeginBindingSelectionChange];
    @try {
        for (NSMutableArray *row in _rows) {
            [self mineDiscard:row[i]];
            [row removeObjectAtIndex:i];
        }
        _columns--;
        [self invalidateIntrinsicContentSize];
        [self mineEnsureSelection];
    } @finally { [self mineEndBindingSelectionChange]; }
}
- (void)setCellSize:(NSSize)s {
    if (!isfinite(s.width) || !isfinite(s.height) || s.width < 0 || s.height < 0)
        mineRaise(NSInvalidArgumentException, @"Invalid matrix cell size");
    _cellSize = s;
    [self invalidateIntrinsicContentSize];
    [self setNeedsDisplay:YES];
}
- (void)setIntercellSpacing:(NSSize)s {
    if (!isfinite(s.width) || !isfinite(s.height) || s.width < 0 || s.height < 0)
        mineRaise(NSInvalidArgumentException, @"Invalid matrix spacing");
    _intercellSpacing = s;
    [self invalidateIntrinsicContentSize];
    [self setNeedsDisplay:YES];
}
- (NSSize)intrinsicContentSize {
    NSInteger rows = self.numberOfRows;
    return NSMakeSize(_columns * _cellSize.width + MAX(0, _columns - 1) * _intercellSpacing.width,
                      rows * _cellSize.height + MAX(0, rows - 1) * _intercellSpacing.height);
}
- (void)sizeToCells {
    [self setFrameSize:self.intrinsicContentSize];
}
- (void)drawRect:(NSRect)dirty {
    for (NSInteger r = 0; r < self.numberOfRows; r++)
        for (NSInteger c = 0; c < _columns; c++) {
            NSRect f = [self cellFrameAtRow:r column:c];
            if (!NSIsEmptyRect(NSIntersectionRect(dirty, f)))
                [[self cellAtRow:r column:c] drawWithFrame:f inView:self];
        }
}
- (NSCell *)mineCellAtEvent:(NSEvent *)e {
    NSInteger r, c;
    return [self getRow:&r column:&c forPoint:[self convertPoint:e.locationInWindow fromView:nil]]
               ? [self cellAtRow:r column:c]
               : nil;
}
- (void)mouseDown:(NSEvent *)e {
    if([self mineHandleIgnoredMultiClick:e])return;
    NSCell *v = [self mineCellAtEvent:e];
    if (!self.enabled || !v.enabled)
        return;
    _pressed = v;
    v.highlighted = YES;
    [self.window makeFirstResponder:self];
    [self setNeedsDisplay:YES];
}
- (void)mouseDragged:(NSEvent *)e {
    if([self mineHandleIgnoredMultiClick:e])return;
    if (!_pressed)
        return;
    _pressed.highlighted = ([self mineCellAtEvent:e] == _pressed);
    [self setNeedsDisplay:YES];
}
- (void)mouseUp:(NSEvent *)e {
    if([self mineHandleIgnoredMultiClick:e])return;
    NSCell *v = _pressed;
    _pressed = nil;
    if (!v)
        return;
    v.highlighted = NO;
    [self setNeedsDisplay:YES];
    if (!self.enabled || !v.enabled || v != [self mineCellAtEvent:e])
        return;
    self.keyCell = v;
    [self mineBeginBindingSelectionChange];
    @try {
        if (_mode == NSListModeMatrix && (e.modifierFlags & NSEventModifierFlagCommand) &&
            [_selection containsObject:v])
            [self mineRemoveSelection:v];
        else if (_mode == NSListModeMatrix && (e.modifierFlags & NSEventModifierFlagShift) && _lead) {
            NSInteger r, c, r0 = self.selectedRow, c0 = self.selectedColumn;
            [self getRow:&r column:&c ofCell:v];
            for (NSInteger y = MIN(r, r0); y <= MAX(r, r0); y++)
                for (NSInteger x = MIN(c, c0); x <= MAX(c, c0); x++)
                    [self selectCellAtRow:y column:x];
            _lead = v;
        } else {
            if (_mode == NSListModeMatrix && !(e.modifierFlags & NSEventModifierFlagCommand))
                [self mineClear];
            [self selectCell:v];
        }
    } @finally { [self mineEndBindingSelectionChange]; }
    SEL action = [v isKindOfClass:NSActionCell.class] ? [(NSActionCell *)v action] : NULL;
    id target = action ? [(NSActionCell *)v target] : self.target;
    [self sendAction:action ?: self.action to:target];
}
- (void)dealloc {
    for (NSArray *r in _rows)
        for (NSCell *v in r)
            v.controlView = nil;
    [_rows release];
    [_selection release];
    [_prototype release];
    [_cellToolTips release];
    [super dealloc];
}
@end
