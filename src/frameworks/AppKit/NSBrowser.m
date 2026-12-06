/* SPDX-License-Identifier: MIT */
#import "AppKitPrivate.h"
#import "../Foundation/FoundationPrivate.h"

// Browser column subclasses also serve as the class-cluster entry points for
// nibs and delegates that supply their own column content.
@interface _NSBrowserColumnView : NSView
@end
@implementation _NSBrowserColumnView
- (BOOL)isFlipped { return YES; }
@end
@interface _NSBrowserScrollView : NSScrollView
@end
@implementation _NSBrowserScrollView
@end
@interface NSBrowserTableView : NSTableView
@end
@implementation NSBrowserTableView
- (BOOL)isOpaque { return self.backgroundColor.alphaComponent>=1; }
@end

static NSImage *MineBrowserCellImage(NSBrowserCell *cell) {
    return (cell.state ? cell.alternateImage : nil) ?: cell.image;
}

static CGFloat MineBrowserCellTitleWidth(NSBrowserCell *cell, NSRect frame, NSImage *image) {
    const CGFloat leading = image ? 9 + fmin(16, NSHeight(frame)) : 5;
    return fmax(0, NSWidth(frame) - leading - (cell.isLeaf ? 2 : 15));
}

@implementation NSBrowserCell
@synthesize representedObject = _representedObject;
- (void)drawWithFrame:(NSRect)frame inView:(NSView *)view {
    if (self.state || self.highlighted) {
        [NSColor.selectedControlColor setFill];NSRectFillUsingOperation(frame,NSCompositeSourceOver);
    }
    NSImage *image=MineBrowserCellImage(self);
    CGFloat x=NSMinX(frame)+5;
    if (image) {
        CGFloat side=fmin(16,frame.size.height);
        [image drawInRect:NSMakeRect(x,NSMidY(frame)-side/2,side,side)];x+=side+4;
    }
    NSDictionary *attributes=@{NSFontAttributeName:self.font ?: [NSFont systemFontOfSize:13],
        NSForegroundColorAttributeName:self.enabled ? NSColor.controlTextColor : NSColor.disabledControlTextColor};
    NSSize size=[self.stringValue sizeWithAttributes:attributes];
    NSRect title=NSMakeRect(x,NSMidY(frame)-size.height/2,MineBrowserCellTitleWidth(self,frame,image),size.height);
    [self.stringValue drawInRect:title withAttributes:attributes];
    if (!self.isLeaf) {
        NSBezierPath *arrow=[NSBezierPath bezierPath];CGFloat center=NSMidY(frame),right=NSMaxX(frame)-5;
        [arrow moveToPoint:NSMakePoint(right-4,center-4)];[arrow lineToPoint:NSMakePoint(right,center)];
        [arrow lineToPoint:NSMakePoint(right-4,center+4)];
        [NSColor.secondaryLabelColor setStroke];[arrow stroke];
    }
}
- (id)copyWithZone:(NSZone *)zone {
    NSBrowserCell *copy=[super copyWithZone:zone];
    copy.leaf=self.leaf;copy.loaded=self.loaded;copy.alternateImage=self.alternateImage;copy.representedObject=self.representedObject;
    return copy;
}
- (void)dealloc { [_alternateImage release];[_representedObject release];[super dealloc]; }
@end

@interface MineBrowserColumn : NSObject {
@public
    NSScrollView *scroll;
    NSMatrix *matrix;
    NSString *title;
    id parent;
}
@end
@implementation MineBrowserColumn
- (void)dealloc { [scroll release];[matrix release];[title release];[parent release];[super dealloc]; }
@end

@implementation NSBrowser {
    NSMutableArray<MineBrowserColumn *> *_columns;
    __weak id<NSBrowserDelegate> _delegate;
    NSInteger _firstVisible,_clickedColumn,_clickedRow;
    NSScroller *_horizontal;
    NSColor *_backgroundColor;
    NSMutableDictionary<NSString *, NSNumber *> *_columnWidths;
    NSInteger _resizingColumn;
    CGFloat _resizeStartX, _resizeStartWidth, _rowHeight;
    BOOL _tiling;
}
- (void)mineInitializeBrowser {
    if (_columns) return;
    _columns=[NSMutableArray new];_cellPrototype=[NSBrowserCell new];_matrixClass=NSMatrix.class;
    _pathSeparator=[@"/" copy];_minColumnWidth=140;_titleHeight=22;
    _allowsBranchSelection=_allowsEmptySelection=_allowsTypeSelect=YES;
    _hasHorizontalScroller=_titled=_separatesColumns=YES;
    _columnResizingType=NSBrowserAutoColumnResizing;
    _clickedColumn=_clickedRow=_resizingColumn=-1;
}
- (instancetype)initWithFrame:(NSRect)frame {
    if ((self=[super initWithFrame:frame])) [self mineInitializeBrowser];
    return self;
}
- (instancetype)initWithCoder:(NSCoder *)coder {
    if ((self=[super initWithCoder:coder])) {
        [self mineInitializeBrowser];
        NSCell *prototype=[coder decodeObjectForKey:@"NSPrototype"];
        if ([prototype isKindOfClass:NSCell.class]) self.cellPrototype=prototype;
        if ([coder containsValueForKey:@"NSMinColumnWidth"]) self.minColumnWidth=[coder decodeDoubleForKey:@"NSMinColumnWidth"];
        if ([coder containsValueForKey:@"NSDefaultColumnWidth"])
            self.defaultColumnWidth=[coder decodeDoubleForKey:@"NSDefaultColumnWidth"];
        if ([coder containsValueForKey:@"NSRowHeight"])
            self.rowHeight=[coder decodeDoubleForKey:@"NSRowHeight"];
        self.backgroundColor=[coder decodeObjectOfClass:NSColor.class forKey:@"NSBackgroundColor"];
        if ([coder containsValueForKey:@"NSColumnResizingType"])
            self.columnResizingType=[coder decodeIntegerForKey:@"NSColumnResizingType"];
        self.columnsAutosaveName=[coder decodeObjectOfClass:NSString.class forKey:@"NSColumnsAutosaveName"];
        self.delegate=[coder decodeObjectForKey:@"NSDelegate"];
    }
    return self;
}
- (BOOL)isFlipped { return YES; }
- (BOOL)acceptsFirstResponder { return self.enabled; }
- (NSString *)mineToolTipAtWindowPoint:(NSPoint)point {
    if (self.allowsExpansionToolTips) {
        for (NSInteger column=self.firstVisibleColumn; column>=0 && column<=self.lastVisibleColumn; ++column) {
            NSMatrix *matrix=[self matrixInColumn:column];
            NSPoint local=[matrix convertPoint:point fromView:nil];
            NSInteger row;
            if (!NSPointInRect(local,matrix.visibleRect) || ![matrix getRow:&row column:NULL forPoint:local]) continue;
            NSBrowserCell *cell=(NSBrowserCell *)[matrix cellAtRow:row column:0];
            if (![cell isKindOfClass:NSBrowserCell.class]) break;
            NSRect frame=[matrix cellFrameAtRow:row column:0];
            NSDictionary *attributes=@{NSFontAttributeName: cell.font ?: [NSFont systemFontOfSize:13]};
            if ([cell.stringValue sizeWithAttributes:attributes].width >
                MineBrowserCellTitleWidth(cell,frame,MineBrowserCellImage(cell)))
                return cell.stringValue;
            break;
        }
    }
    return [super mineToolTipAtWindowPoint:point];
}
- (NSColor *)backgroundColor { return _backgroundColor ?: NSColor.controlBackgroundColor; }
- (void)setBackgroundColor:(NSColor *)color {
    if (_backgroundColor==color) return;
    NSColor *previous=_backgroundColor;
    _backgroundColor=[color retain];
    [previous release];
    for (MineBrowserColumn *entry in _columns) entry->scroll.backgroundColor=self.backgroundColor;
    self.needsDisplay=YES;
}
- (id)delegate { return _delegate; }
- (void)setDelegate:(id<NSBrowserDelegate>)value { _delegate=value; }
- (void)setPathSeparator:(NSString *)value {
    if (!value.length) mineRaise(NSInvalidArgumentException,@"Browser path separator must not be empty");
    NSString *copy=[value copy];[_pathSeparator release];_pathSeparator=copy;
}
- (NSString *)mineColumnsDefaultsKey {
    return _columnsAutosaveName.length ?
        [@"NSBrowser Column Widths " stringByAppendingString:_columnsAutosaveName] : nil;
}
- (void)setColumnsAutosaveName:(NSString *)name {
    if (_columnsAutosaveName == name || [_columnsAutosaveName isEqualToString:name]) return;
    NSString *copy = [name copy];
    [_columnsAutosaveName release];
    _columnsAutosaveName = copy;
    [_columnWidths release];
    NSString *key = [self mineColumnsDefaultsKey];
    _columnWidths = key ? [[NSUserDefaults.standardUserDefaults dictionaryForKey:key] mutableCopy] : nil;
    [self tile];
}
- (void)setCellClass:(Class)cellClass {
    if (![cellClass isSubclassOfClass:NSCell.class]) mineRaise(NSInvalidArgumentException,@"Invalid browser cell class");
    self.cellPrototype=[[[cellClass alloc]init]autorelease];
}
- (BOOL)isLoaded { return _columns.count!=0; }
- (NSInteger)lastColumn { return (NSInteger)_columns.count-1; }
- (MineBrowserColumn *)mineColumn:(NSInteger)column {
    return column>=0 && column<=self.lastColumn ? _columns[(NSUInteger)column] : nil;
}
- (NSMatrix *)matrixInColumn:(NSInteger)column {
    MineBrowserColumn *entry=[self mineColumn:column];return entry ? entry->matrix : nil;
}
- (NSInteger)selectedColumn {
    for (NSInteger column=self.lastColumn;column>=0;--column)
        if ([self matrixInColumn:column].selectedCell) return column;
    return -1;
}
- (NSInteger)selectedRow { return [self selectedRowInColumn:self.selectedColumn]; }
- (NSInteger)selectedRowInColumn:(NSInteger)column {
    NSMatrix *matrix=[self matrixInColumn:column];return matrix ? matrix.selectedRow : -1;
}
- (NSCell *)selectedCell { return [self selectedCellInColumn:self.selectedColumn]; }
- (NSCell *)selectedCellInColumn:(NSInteger)column { return [self matrixInColumn:column].selectedCell; }
- (NSArray *)selectedCells { return [self matrixInColumn:self.selectedColumn].selectedCells ?: @[]; }
- (NSInteger)clickedRow { return _clickedRow; }
- (NSInteger)clickedColumn { return _clickedColumn; }
- (id)loadedCellAtRow:(NSInteger)row column:(NSInteger)column { return [[self matrixInColumn:column] cellAtRow:row column:0]; }
- (id)itemAtRow:(NSInteger)row inColumn:(NSInteger)column {
    NSCell *cell=[self loadedCellAtRow:row column:column];
    return [cell respondsToSelector:@selector(representedObject)] ? [(NSBrowserCell *)cell representedObject] ?: cell.objectValue : cell.objectValue;
}
- (id)parentForItemsInColumn:(NSInteger)column {
    MineBrowserColumn *entry=[self mineColumn:column];return entry ? entry->parent : nil;
}
- (BOOL)isLeafItem:(id)item {
    id<NSBrowserDelegate> delegate=self.delegate;
    return [delegate respondsToSelector:@selector(browser:isLeafItem:)] ? [delegate browser:self isLeafItem:item] :
        ![delegate respondsToSelector:@selector(browser:numberOfChildrenOfItem:)] || ![delegate browser:self numberOfChildrenOfItem:item];
}
- (void)mineRemoveColumnsAfter:(NSInteger)column {
    while (self.lastColumn>column) {
        MineBrowserColumn *entry=_columns.lastObject;[entry->scroll removeFromSuperview];[_columns removeLastObject];
    }
    _firstVisible=fmin(_firstVisible,fmax(0,self.lastColumn));
}
- (void)mineNotifyLastColumn:(NSInteger)previous {
    if (previous!=self.lastColumn && [self.delegate respondsToSelector:@selector(browser:didChangeLastColumn:toColumn:)])
        [self.delegate browser:self didChangeLastColumn:previous toColumn:self.lastColumn];
}
- (void)minePopulateColumn:(NSInteger)column parent:(id)parent {
    id<NSBrowserDelegate> delegate=self.delegate;
    BOOL items=[delegate respondsToSelector:@selector(browser:numberOfChildrenOfItem:)] &&
               [delegate respondsToSelector:@selector(browser:child:ofItem:)];
    BOOL custom=[delegate respondsToSelector:@selector(browser:createRowsForColumn:inMatrix:)];
    NSInteger count=0;
    if (items) count=[delegate browser:self numberOfChildrenOfItem:parent];
    else if (!custom && [delegate respondsToSelector:@selector(browser:numberOfRowsInColumn:)])
        count=[delegate browser:self numberOfRowsInColumn:column];
    if (count<0 || count>100000) mineRaise(NSRangeException,@"Invalid browser column row count");
    MineBrowserColumn *entry=[MineBrowserColumn new];
    entry->parent=[parent retain];
    Class matrixClass=[self.matrixClass isSubclassOfClass:NSMatrix.class] ? self.matrixClass : NSMatrix.class;
    entry->matrix=[[matrixClass alloc] initWithFrame:NSZeroRect mode:self.allowsMultipleSelection ? NSListModeMatrix : NSRadioModeMatrix
                                      prototype:self.cellPrototype numberOfRows:count numberOfColumns:1];
    entry->matrix.allowsEmptySelection=YES;
    [entry->matrix deselectAllCells];
    entry->matrix.allowsEmptySelection=self.allowsEmptySelection;
    entry->matrix.intercellSpacing=NSZeroSize;entry->matrix.target=self;entry->matrix.action=@selector(mineColumnSelection:);
    entry->scroll=[[_NSBrowserScrollView alloc] initWithFrame:NSZeroRect];
    entry->scroll.hasVerticalScroller=YES;entry->scroll.autohidesScrollers=YES;entry->scroll.drawsBackground=YES;
    if (_backgroundColor) entry->scroll.backgroundColor=_backgroundColor;
    entry->scroll.documentView=entry->matrix;
    [_columns addObject:entry];[self addSubview:entry->scroll];[entry release];
    if (custom && !items) [delegate browser:self createRowsForColumn:column inMatrix:entry->matrix];
    for (NSInteger row=0;row<count;++row) {
        NSCell *cell=[entry->matrix cellAtRow:row column:0];
        if (items) {
            id item=[delegate browser:self child:row ofItem:parent];
            id title=[delegate respondsToSelector:@selector(browser:objectValueForItem:)] ? [delegate browser:self objectValueForItem:item] : [item description];
            cell.objectValue=title;
            if ([cell isKindOfClass:NSBrowserCell.class]) {
                ((NSBrowserCell *)cell).representedObject=item;
                ((NSBrowserCell *)cell).leaf=[self isLeafItem:item];
            }
        }
        if ([delegate respondsToSelector:@selector(browser:willDisplayCell:atRow:column:)])
            [delegate browser:self willDisplayCell:cell atRow:row column:column];
        if ([cell isKindOfClass:NSBrowserCell.class]) ((NSBrowserCell *)cell).loaded=YES;
    }
    NSString *title=[delegate respondsToSelector:@selector(browser:titleOfColumn:)] ? [delegate browser:self titleOfColumn:column] : nil;
    if (!title && column && self.takesTitleFromPreviousColumn) title=[self selectedCellInColumn:column-1].stringValue;
    entry->title=[title copy];
}
- (void)loadColumnZero {
    NSInteger previous=self.lastColumn;
    [self mineRemoveColumnsAfter:-1];
    id root=[self.delegate respondsToSelector:@selector(rootItemForBrowser:)] ? [self.delegate rootItemForBrowser:self] : nil;
    [self minePopulateColumn:0 parent:root];[self mineNotifyLastColumn:previous];[self tile];
}
- (void)addColumn {
    NSInteger previous=self.lastColumn;
    if (previous<0) { [self loadColumnZero];return; }
    [self minePopulateColumn:previous+1 parent:[self itemAtRow:[self selectedRowInColumn:previous] inColumn:previous]];
    [self mineNotifyLastColumn:previous];[self scrollColumnToVisible:self.lastColumn];
}
- (void)setLastColumn:(NSInteger)column {
    NSInteger previous=self.lastColumn;
    if (column<previous) { [self mineRemoveColumnsAfter:column];[self mineNotifyLastColumn:previous];[self tile]; }
}
- (void)reloadColumn:(NSInteger)column {
    if (column==0) { [self loadColumnZero];return; }
    if (![self mineColumn:column]) return;
    id parent=[[self parentForItemsInColumn:column] retain];
    NSInteger previous=self.lastColumn;
    [self mineRemoveColumnsAfter:column-1];
    [self minePopulateColumn:column parent:parent];[parent release];
    [self mineNotifyLastColumn:previous];[self tile];
}
- (void)validateVisibleColumns {
    if (![self.delegate respondsToSelector:@selector(browser:isColumnValid:)]) return;
    for (NSInteger column=self.firstVisibleColumn;column<=self.lastVisibleColumn;++column)
        if (![self.delegate browser:self isColumnValid:column]) { [self reloadColumn:column];break; }
}
- (NSIndexSet *)selectedRowIndexesInColumn:(NSInteger)column {
    NSMutableIndexSet *set=[NSMutableIndexSet indexSet];NSMatrix *matrix=[self matrixInColumn:column];
    for (NSCell *cell in matrix.selectedCells) {
        NSInteger row;
        if ([matrix getRow:&row column:NULL ofCell:cell] && row>=0) [set addIndex:(NSUInteger)row];
    }
    return [[set copy]autorelease];
}
- (void)mineExpandRow:(NSInteger)row inColumn:(NSInteger)column {
    NSInteger previous=self.lastColumn;
    [self mineRemoveColumnsAfter:column];
    NSCell *cell=[self loadedCellAtRow:row column:column];
    if ([cell isKindOfClass:NSBrowserCell.class] && !((NSBrowserCell *)cell).isLeaf)
        [self minePopulateColumn:column+1 parent:[self itemAtRow:row inColumn:column]];
    [self mineNotifyLastColumn:previous];[self scrollColumnToVisible:self.lastColumn];
}
- (void)selectRow:(NSInteger)row inColumn:(NSInteger)column {
    NSMatrix *matrix=[self matrixInColumn:column];
    if (!matrix || row<0 || row>=matrix.numberOfRows) return;
    if ([self.delegate respondsToSelector:@selector(browser:selectRow:inColumn:)] &&
        ![self.delegate browser:self selectRow:row inColumn:column]) return;
    [matrix deselectAllCells];[matrix selectCellAtRow:row column:0];
    [self mineExpandRow:row inColumn:column];
}
- (void)keyDown:(NSEvent *)event {
    const unsigned short key = event.keyCode;
    if (!self.enabled || key < 123 || key > 126 ||
        (event.modifierFlags & (NSEventModifierFlagCommand | NSEventModifierFlagControl))) {
        [super keyDown:event];
        return;
    }
    if (!self.loaded) [self loadColumnZero];
    const NSInteger selectedColumn = self.selectedColumn;
    NSInteger column = selectedColumn < 0 ? 0 : selectedColumn;
    NSInteger row = self.selectedRow;
    NSInteger step = 1;
    if (key == 123) {
        if (column == 0) return;
        row = [self selectedRowInColumn:--column];
    } else if (key == 124) {
        if (selectedColumn >= self.lastColumn) return;
        column = selectedColumn + 1;
        row = 0;
    } else if (key == 125) {
        ++row;
    } else {
        step = -1;
        row = row < 0 ? [self matrixInColumn:column].numberOfRows - 1 : row - 1;
    }
    NSMatrix *matrix = [self matrixInColumn:column];
    while (row >= 0 && row < matrix.numberOfRows && ![matrix cellAtRow:row column:0].enabled)
        row += step;
    if (row < 0 || row >= matrix.numberOfRows) return;
    [self selectRow:row inColumn:column];
    if (self.selectedColumn == column && self.selectedRow == row) {
        [matrix scrollRectToVisible:[matrix cellFrameAtRow:row column:0]];
        if (self.sendsActionOnArrowKeys && self.action) [self sendAction:self.action to:self.target];
    }
}
- (void)selectRowIndexes:(NSIndexSet *)rows inColumn:(NSInteger)column {
    NSMatrix *matrix=[self matrixInColumn:column];
    if (!matrix) return;
    [matrix deselectAllCells];
    for (NSUInteger row=rows.firstIndex;row!=NSNotFound && row<(NSUInteger)matrix.numberOfRows;row=[rows indexGreaterThanIndex:row]) {
        [matrix selectCellAtRow:(NSInteger)row column:0];
        if (!self.allowsMultipleSelection) break;
    }
    if (matrix.selectedCell) [self mineExpandRow:matrix.selectedRow inColumn:column];
    else [self setLastColumn:column];
}
- (void)mineColumnSelection:(NSMatrix *)matrix {
    NSInteger column=0;while (column<=self.lastColumn && [self matrixInColumn:column]!=matrix) ++column;
    if (column>self.lastColumn || matrix.selectedRow<0) return;
    NSInteger row=matrix.selectedRow;
    if ([self.delegate respondsToSelector:@selector(browser:selectRow:inColumn:)] &&
        ![self.delegate browser:self selectRow:row inColumn:column]) return;
    [self mineExpandRow:row inColumn:column];
    _clickedRow=row;_clickedColumn=column;
    NSEvent *event=NSApp.currentEvent;
    BOOL doubleClick=event.type==NSEventTypeLeftMouseUp && event.clickCount>1;
    SEL action=doubleClick && self.doubleAction ? self.doubleAction : self.action;
    @try { [self sendAction:action to:self.target]; }
    @finally { _clickedRow=_clickedColumn=-1; }
}
- (NSIndexPath *)indexPathForColumn:(NSInteger)column {
    NSIndexPath *path=[NSIndexPath indexPathWithIndexes:NULL length:0];
    for (NSInteger index=0;index<column;++index) {
        NSInteger row=[self selectedRowInColumn:index];
        if (row<0) return nil;
        path=[path indexPathByAddingIndex:(NSUInteger)row];
    }
    return path;
}
- (NSIndexPath *)selectionIndexPath {
    NSInteger column=self.selectedColumn,row=self.selectedRow;
    return row<0 ? nil : [[self indexPathForColumn:column] indexPathByAddingIndex:(NSUInteger)row];
}
- (void)setSelectionIndexPath:(NSIndexPath *)path {
    if (!self.loaded) [self loadColumnZero];
    if (!path.length) { [[self matrixInColumn:0] deselectAllCells];[self setLastColumn:0];return; }
    for (NSUInteger i=0;i<path.length && i<=NSIntegerMax;++i) {
        NSUInteger row=[path indexAtPosition:i];
        if (row>NSIntegerMax || ![self loadedCellAtRow:(NSInteger)row column:(NSInteger)i]) return;
        [self selectRow:(NSInteger)row inColumn:(NSInteger)i];
    }
}
- (NSArray *)selectionIndexPaths {
    NSInteger column=self.selectedColumn;
    if (column<0) return @[];
    NSIndexPath *parent=[self indexPathForColumn:column];
    if (!parent) return @[];
    NSIndexSet *selected=[self selectedRowIndexesInColumn:column];NSMutableArray *paths=[NSMutableArray array];
    for (NSUInteger row=selected.firstIndex;row!=NSNotFound;row=[selected indexGreaterThanIndex:row])
        [paths addObject:[parent indexPathByAddingIndex:row]];
    return [[paths copy] autorelease];
}
- (void)setSelectionIndexPaths:(NSArray *)paths {
    NSIndexPath *first=paths.firstObject;self.selectionIndexPath=first;
    if (!first.length || !self.allowsMultipleSelection) return;
    NSIndexPath *parent=[first indexPathByRemovingLastIndex];NSMutableIndexSet *rows=[NSMutableIndexSet indexSet];
    for (NSIndexPath *path in paths) if (path.length==first.length && [[path indexPathByRemovingLastIndex] isEqual:parent])
        [rows addIndex:[path indexAtPosition:path.length-1]];
    [self selectRowIndexes:rows inColumn:(NSInteger)parent.length];
}
- (id)itemAtIndexPath:(NSIndexPath *)path {
    id<NSBrowserDelegate> delegate=self.delegate;
    if (![delegate respondsToSelector:@selector(browser:child:ofItem:)]) return nil;
    id item=[delegate respondsToSelector:@selector(rootItemForBrowser:)] ? [delegate rootItemForBrowser:self] : nil;
    for (NSUInteger i=0;i<path.length;++i) {
        NSUInteger row=[path indexAtPosition:i];
        NSInteger count=[delegate browser:self numberOfChildrenOfItem:item];
        if (count<=0 || row>=(NSUInteger)count) return nil;
        item=[delegate browser:self child:(NSInteger)row ofItem:item];
    }
    return item;
}
- (NSString *)path { return [self pathToColumn:self.selectedColumn+1]; }
- (NSString *)pathToColumn:(NSInteger)column {
    NSMutableArray *items=[NSMutableArray arrayWithObject:@""];
    for (NSInteger i=0;i<column && i<=self.lastColumn;++i) {
        NSCell *cell=[self selectedCellInColumn:i];if (!cell) break;
        [items addObject:cell.stringValue];
    }
    return items.count==1 ? self.pathSeparator : [items componentsJoinedByString:self.pathSeparator];
}
- (BOOL)setPath:(NSString *)path {
    if (!path) return NO;
    if (!self.loaded) [self loadColumnZero];
    BOOL absolute=[path hasPrefix:self.pathSeparator];
    if (absolute) { [[self matrixInColumn:0] deselectAllCells];[self setLastColumn:0]; }
    NSInteger column=absolute ? 0 : self.selectedColumn+1;
    for (NSString *name in [path componentsSeparatedByString:self.pathSeparator]) {
        if (!name.length) continue;
        NSMatrix *matrix=[self matrixInColumn:column];BOOL selected=NO;
        for (NSInteger row=0;row<matrix.numberOfRows;++row)
            if ([[matrix cellAtRow:row column:0].stringValue isEqual:name]) {
                [self selectRow:row inColumn:column];selected=[self selectedRowInColumn:column]==row;break;
            }
        if (!selected) return NO;
        ++column;
    }
    return YES;
}
- (void)setTitle:(NSString *)value ofColumn:(NSInteger)column {
    MineBrowserColumn *entry=[self mineColumn:column];if (!entry) return;
    NSString *copy=[value copy];[entry->title release];entry->title=copy;self.needsDisplay=YES;
}
- (NSString *)titleOfColumn:(NSInteger)column {
    MineBrowserColumn *entry=[self mineColumn:column];return entry ? entry->title : nil;
}
- (NSInteger)mineColumnCapacity {
    double width=fmax(1,fmax(self.minColumnWidth,self.defaultColumnWidth));
    NSInteger count=(NSInteger)fmax(1,fmin(4096,floor(self.bounds.size.width/width)));
    return self.maxVisibleColumns>0 && self.maxVisibleColumns<count ? self.maxVisibleColumns : count;
}
- (CGFloat)mineDefaultColumnWidth {
    CGFloat width=NSWidth(self.bounds);
    if (_defaultColumnWidth>0) return fmin(width,fmax(self.minColumnWidth,_defaultColumnWidth));
    if (_columnResizingType==NSBrowserNoColumnResizing) return fmin(width,self.minColumnWidth);
    return width/self.mineColumnCapacity;
}
- (CGFloat)mineColumnDividerWidth {
    if (!self.separatesColumns) return 0;
    return _columnResizingType==NSBrowserUserColumnResizing ? 5 : 1;
}
- (NSInteger)firstVisibleColumn { return self.loaded ? _firstVisible : -1; }
- (NSInteger)lastVisibleColumn { return self.loaded ? (NSInteger)fmin(self.lastColumn,_firstVisible+self.mineColumnCapacity-1) : -1; }
- (NSInteger)numberOfVisibleColumns { return self.loaded ? self.lastVisibleColumn-self.firstVisibleColumn+1 : 0; }
- (NSRect)frameOfColumn:(NSInteger)column {
    if (column<self.firstVisibleColumn || column>self.lastVisibleColumn || !self.loaded) return NSZeroRect;
    NSRect bounds=self.bounds;
    CGFloat unit=[self mineDefaultColumnWidth];
    CGFloat x = NSMinX(bounds);
    for (NSInteger slot = _firstVisible; slot < column; ++slot)
        x += [self mineWidthOfColumn:slot fallback:unit];
    CGFloat width = fmin(NSMaxX(bounds) - x, [self mineWidthOfColumn:column fallback:unit]);
    CGFloat top=self.titled ? self.titleHeight : 0;
    BOOL showsScroller=self.hasHorizontalScroller &&
        (!self.autohidesScroller || self.lastColumn>=self.mineColumnCapacity);
    CGFloat footer=showsScroller ? NSScroller.scrollerWidth : 0;
    return NSMakeRect(x,bounds.origin.y+top,
        fmax(0,width-self.mineColumnDividerWidth),fmax(0,bounds.size.height-top-footer));
}
- (CGFloat)mineWidthOfColumn:(NSInteger)column fallback:(CGFloat)fallback {
    id stored = _columnWidths[[@(column) stringValue]];
    if (![stored isKindOfClass:NSNumber.class]) return fallback;
    const CGFloat width = [stored doubleValue];
    return isfinite(width) && width > 0 ? fmax(self.minColumnWidth, width) : fallback;
}
- (CGFloat)widthOfColumn:(NSInteger)column {
    return column < 0 ? 0 : [self mineWidthOfColumn:column fallback:[self mineDefaultColumnWidth]];
}
- (void)setWidth:(CGFloat)width ofColumn:(NSInteger)column {
    if (column < 0 || !isfinite(width) || width <= 0) return;
    if (!_columnWidths) _columnWidths = [NSMutableDictionary new];
    _columnWidths[[@(column) stringValue]] = @(width);
    [self mineSaveColumnWidths];
    [self tile];
}
- (void)mineSaveColumnWidths {
    NSString *key = [self mineColumnsDefaultsKey];
    if (key) [NSUserDefaults.standardUserDefaults setObject:_columnWidths forKey:key];
}
- (void)mouseDown:(NSEvent *)event {
    if (_columnResizingType==NSBrowserUserColumnResizing && self.mineColumnDividerWidth>0) {
        NSPoint point=[self convertPoint:event.locationInWindow fromView:nil];
        for (NSInteger column=self.firstVisibleColumn; column>=0 && column<=self.lastVisibleColumn; ++column) {
            NSRect frame=[self frameOfColumn:column];
            NSRect divider=NSMakeRect(NSMaxX(frame),NSMinY(frame),self.mineColumnDividerWidth,NSHeight(frame));
            if (!NSPointInRect(point,divider)) continue;
            _resizingColumn=column;
            _resizeStartX=point.x;
            _resizeStartWidth=[self widthOfColumn:column];
            return;
        }
    }
    [super mouseDown:event];
}
- (void)mouseDragged:(NSEvent *)event {
    if (_resizingColumn<0) {
        [super mouseDragged:event];
        return;
    }
    NSPoint point=[self convertPoint:event.locationInWindow fromView:nil];
    CGFloat width=fmax(self.minColumnWidth,_resizeStartWidth+point.x-_resizeStartX);
    BOOL option=(event.modifierFlags & NSEventModifierFlagOption)!=0;
    BOOL resizeAll=self.prefersAllColumnUserResizing!=option;
    NSInteger first=resizeAll ? 0 : _resizingColumn;
    NSInteger last=resizeAll ? self.lastColumn : _resizingColumn;
    if (!_columnWidths) _columnWidths=[NSMutableDictionary new];
    NSNumber *value=@(width);
    for (NSInteger column=first; column<=last; ++column) _columnWidths[[@(column) stringValue]]=value;
    [self tile];
}
- (void)mouseUp:(NSEvent *)event {
    if (_resizingColumn<0) {
        [super mouseUp:event];
        return;
    }
    [self mouseDragged:event];
    _resizingColumn=-1;
    [self mineSaveColumnWidths];
}
- (NSRect)titleFrameOfColumn:(NSInteger)column {
    NSRect rect=[self frameOfColumn:column];
    return !self.titled || NSIsEmptyRect(rect) ? NSZeroRect : NSMakeRect(rect.origin.x,NSMinY(self.bounds),rect.size.width,self.titleHeight);
}
- (void)scrollColumnToVisible:(NSInteger)column {
    if (![self mineColumn:column]) return;
    NSInteger first=_firstVisible;
    if (column<_firstVisible) first=column;
    else if (column>self.lastVisibleColumn) first=column-self.mineColumnCapacity+1;
    BOOL changed=first!=_firstVisible;
    if (changed && [self.delegate respondsToSelector:@selector(browserWillScroll:)]) [self.delegate browserWillScroll:self];
    _firstVisible=first;[self tile];
    if (changed && [self.delegate respondsToSelector:@selector(browserDidScroll:)]) [self.delegate browserDidScroll:self];
}
- (void)mineHorizontalScroll:(NSScroller *)sender {
    NSInteger range=(NSInteger)_columns.count-self.mineColumnCapacity;
    if (range<=0) return;
    NSInteger next=(NSInteger)lround(sender.doubleValue*range);
    if (sender.hitPart==NSScrollerIncrementPage) ++next;
    if (sender.hitPart==NSScrollerDecrementPage) --next;
    next=(NSInteger)fmax(0,fmin(range,next));
    [self scrollColumnToVisible:next<_firstVisible ? next : next+self.mineColumnCapacity-1];
}
- (void)tile {
    if (_tiling || !_columns) return;
    _tiling=YES;
    @try {
        NSInteger capacity=self.mineColumnCapacity;
        NSInteger range=(NSInteger)fmax(0,(NSInteger)_columns.count-capacity);
        _firstVisible=(NSInteger)fmin(_firstVisible,range);
        for (NSInteger column=0;column<=self.lastColumn;++column) {
            MineBrowserColumn *entry=[self mineColumn:column];NSRect frame=[self frameOfColumn:column];
            entry->scroll.hidden=NSIsEmptyRect(frame);
            if (!entry->scroll.hidden) {
                entry->scroll.frame=frame;
                CGFloat width=entry->scroll.contentSize.width;
                entry->matrix.cellSize=NSMakeSize(width,self.rowHeight);[entry->matrix sizeToCells];
            }
        }
        if (self.hasHorizontalScroller && !_horizontal) {
            _horizontal=[[NSScroller alloc]initWithFrame:NSZeroRect];
            _horizontal.target=self;_horizontal.action=@selector(mineHorizontalScroll:);[self addSubview:_horizontal];
        }
        if (_horizontal) {
            NSRect bounds=self.bounds;
            _horizontal.hidden=!self.hasHorizontalScroller || (self.autohidesScroller && range<=0);
            _horizontal.frame=NSMakeRect(NSMinX(bounds),fmax(NSMinY(bounds),NSMaxY(bounds)-NSScroller.scrollerWidth),
                bounds.size.width,NSScroller.scrollerWidth);
            _horizontal.enabled=range>0;
            _horizontal.knobProportion=range>0 ? (double)capacity/_columns.count : 1;
            _horizontal.doubleValue=range>0 ? (double)_firstVisible/range : 0;
        }
        self.needsDisplay=YES;
    } @finally { _tiling=NO; }
}
- (void)setFrameSize:(NSSize)size {
    [super setFrameSize:size];
    [self tile];
}
- (void)setMinColumnWidth:(CGFloat)width { if (isfinite(width) && width>0) { _minColumnWidth=width;[self tile]; } }
- (CGFloat)rowHeight {
    return _rowHeight>0 ? _rowHeight : ceil((self.font ?: [NSFont systemFontOfSize:13]).pointSize)+7;
}
- (void)setRowHeight:(CGFloat)height {
    if (isfinite(height) && height>=0 && height!=_rowHeight) {
        _rowHeight=height;
        [self tile];
    }
}
- (void)setDefaultColumnWidth:(CGFloat)width {
    if (isfinite(width) && width>=0 && width!=_defaultColumnWidth) {
        _defaultColumnWidth=width;
        [self tile];
    }
}
- (void)setMaxVisibleColumns:(NSInteger)value { _maxVisibleColumns=value;[self tile]; }
- (void)setTitled:(BOOL)value { _titled=value;[self tile]; }
- (void)setSeparatesColumns:(BOOL)value { _separatesColumns=value;[self tile]; }
- (void)setHasHorizontalScroller:(BOOL)value { _hasHorizontalScroller=value;[self tile]; }
- (void)setAutohidesScroller:(BOOL)value { _autohidesScroller=value;[self tile]; }
- (void)setColumnResizingType:(NSBrowserColumnResizingType)value {
    if (value>NSBrowserUserColumnResizing || value==_columnResizingType) return;
    _columnResizingType=value;
    _resizingColumn=-1;
    [self tile];
}
- (void)drawRect:(NSRect)dirty {
    NSColor *bg = _backgroundColor ?: NSColor.gridColor;
    if (bg && bg.alphaComponent > 0) {
        [bg setFill];
        if (bg.alphaComponent >= 1) NSRectFill(self.bounds);
        else NSRectFillUsingOperation(self.bounds, NSCompositeSourceOver);
    }
    if (!self.titled) return;
    NSDictionary *attrs=@{NSFontAttributeName:[NSFont boldSystemFontOfSize:12],NSForegroundColorAttributeName:NSColor.controlTextColor};
    for (NSInteger column=self.firstVisibleColumn;column>=0 && column<=self.lastVisibleColumn;++column) {
        NSRect frame=[self titleFrameOfColumn:column];
        [NSColor.controlBackgroundColor setFill];NSRectFill(frame);
        [[self titleOfColumn:column] drawInRect:NSInsetRect(frame,5,3) withAttributes:attrs];
    }
}
- (void)dealloc {
    [_horizontal release];[_columns release];[_cellPrototype release];[_pathSeparator release];
    [_backgroundColor release];
    [_columnsAutosaveName release];[_columnWidths release];[super dealloc];
}
@end
