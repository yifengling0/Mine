/* SPDX-License-Identifier: MIT */
#import "../Foundation/FoundationPrivate.h"
#import <AppKit/AppKit.h>
#import "AppKitPrivate.h"
#include <math.h>
#import <objc/runtime.h>
@interface NSControl (MineNibDecode)
- (instancetype)initWithCoder:(NSCoder *)coder;
@end
NSNotificationName const NSTableViewColumnDidMoveNotification=@"NSTableViewColumnDidMoveNotification";
NSNotificationName const NSTableViewColumnDidResizeNotification=@"NSTableViewColumnDidResizeNotification";
NSNotificationName const NSTableViewSelectionIsChangingNotification = @"NSTableViewSelectionIsChangingNotification";
NSNotificationName const NSTableViewSelectionDidChangeNotification =
    @"NSTableViewSelectionDidChangeNotification";
@interface NSTableView (MineTable)
- (void)mineColumnsChanged;
- (void)mineColumn:(NSTableColumn *)column widthChangedFrom:(CGFloat)oldWidth;
- (void)mineHeaderClickedColumn:(NSTableColumn *)column;
- (void)mineHeaderSelectColumn:(NSTableColumn *)column event:(NSEvent *)event;
- (void)mineSetRows:(NSIndexSet *)rows columns:(NSIndexSet *)columns order:(NSArray *)order;
- (void)minePaintRow:(NSInteger)row view:(NSTableRowView *)view dirty:(NSRect)rect;
- (void)mineApplyCellBackgroundStyle:(NSInteger)row;
- (CGFloat)mineHeightOfRow:(NSInteger)row;
- (BOOL)mineIsGroupRow:(NSInteger)row;
- (NSTableRowView *)mineRowViewForRow:(NSInteger)row;
- (BOOL)mineDropFeedbackAtRow:(NSInteger)row operation:(NSTableViewDropOperation *)operation;
- (BOOL)mineShouldTypeSelectForEvent:(NSEvent *)event search:(NSString *)search;
- (NSString *)mineTypeSelectStringForColumn:(NSTableColumn *)column row:(NSInteger)row;
- (NSInteger)mineTypeSelectMatchFromRow:(NSInteger)start toRow:(NSInteger)end search:(NSString *)search;
- (NSInteger)mineDefaultTypeSelectMatchFromRow:(NSInteger)start toRow:(NSInteger)end search:(NSString *)search;
- (void)mineFitColumnsToWidth:(CGFloat)width;
@end
@interface NSTableColumn (MineTable)
- (void)mineSetTable:(NSTableView *)table;
- (NSImage *)mineIndicatorImage;
- (void)mineSetIndicatorImage:(NSImage *)image;
- (NSArray *)mineBoundValues;
- (BOOL)mineHasValueBinding;
- (id)mineBoundObjectAtRow:(NSInteger)row;
@end
@interface NSTableHeaderView (MineTable)
- (void)mineSetTable:(NSTableView *)table;
@end
@interface NSTableRowView (MineTable)
- (void)mineSetTable:(NSTableView *)table row:(NSInteger)row;
@end
@implementation NSView (NSUserInterfaceItemIdentification)
static char identifierKey;
- (NSString *)identifier {
    return objc_getAssociatedObject(self, &identifierKey);
}
- (void)setIdentifier:(NSString *)s {
    objc_setAssociatedObject(self, &identifierKey, s, OBJC_ASSOCIATION_COPY_NONATOMIC);
}
@end
@implementation NSTableHeaderCell
- (instancetype)init {
    if ((self=[super init])) {
        self.editable=NO; self.selectable=NO; self.bezeled=NO; self.drawsBackground=NO;
    }
    return self;
}
- (void)drawWithFrame:(NSRect)frame inView:(NSView *)view {
    [NSColor.lightGrayColor setFill]; NSRectFill(frame);
    if(self.highlighted){[[NSColor.selectedControlColor colorWithAlphaComponent:.18]setFill];[[NSBezierPath bezierPathWithRect:frame]fill];}
    [NSColor.grayColor setFill]; NSFrameRect(frame);
    [super drawWithFrame:NSInsetRect(frame,2,1) inView:view];
}
@end
@interface MineTableCornerView : NSView {
    NSTableHeaderCell *_headerCell;
}
@end
@implementation MineTableCornerView
- (instancetype)initWithFrame:(NSRect)frame {
    if ((self = [super initWithFrame:frame]))
        _headerCell = [[NSTableHeaderCell alloc] initTextCell:@""];
    return self;
}
- (BOOL)isFlipped { return YES; }
- (void)drawRect:(NSRect)rect {
    [_headerCell drawWithFrame:self.bounds inView:self];
}
- (void)dealloc {
    [_headerCell release];
    [super dealloc];
}
@end
@implementation NSTableColumn {
    __weak NSTableView *_owner;
    NSImage *_mineIndicator;
    NSSortDescriptor *_sortPrototype;
}
- (instancetype)init {
    return [self initWithIdentifier:@""];
}
- (instancetype)initWithIdentifier:(id)i {
    if ((self = [super init])) {
        _identifier = [i copy];
        _width = 100;
        _minWidth = 10;
        _maxWidth = 1e6;
        _editable = YES;
        _resizingMask = NSTableColumnAutoresizingMask | NSTableColumnUserResizingMask;
        _headerCell =
            [[NSTableHeaderCell alloc] initTextCell:[i isKindOfClass:NSString.class] ? i : @""];
        _dataCell = [[NSTextFieldCell alloc] initTextCell:@""];
        ((NSTextFieldCell *)_dataCell).bezeled = NO;
        ((NSTextFieldCell *)_dataCell).drawsBackground = NO;
    }
    return self;
}
- (instancetype)initWithCoder:(NSCoder *)coder {
    if((self=[self initWithIdentifier:[coder decodeObjectForKey:@"NSIdentifier"]])) {
        if([coder containsValueForKey:@"NSMaxWidth"])self.maxWidth=[coder decodeDoubleForKey:@"NSMaxWidth"];
        if([coder containsValueForKey:@"NSMinWidth"])self.minWidth=[coder decodeDoubleForKey:@"NSMinWidth"];
        if([coder containsValueForKey:@"NSWidth"])self.width=[coder decodeDoubleForKey:@"NSWidth"];
        if([coder containsValueForKey:@"NSIsEditable"])self.editable=[coder decodeBoolForKey:@"NSIsEditable"];
        if([coder containsValueForKey:@"NSIsHidden"])self.hidden=[coder decodeBoolForKey:@"NSIsHidden"];
        if([coder containsValueForKey:@"NSResizingMask"])self.resizingMask=[coder decodeIntegerForKey:@"NSResizingMask"];
        self.sortDescriptorPrototype=[coder decodeObjectForKey:@"NSSortDescriptorPrototype"];
        NSCell *cell=[coder decodeObjectForKey:@"NSDataCell"];
        if(cell)self.dataCell=cell;
        NSTextFieldCell *header=[coder decodeObjectForKey:@"NSHeaderCell"];
        if(header)self.headerCell=header;
    }
    return self;
}
- (NSTableView *)tableView {
    return _owner;
}
- (NSSortDescriptor *)sortDescriptorPrototype {return _sortPrototype;}
- (void)setSortDescriptorPrototype:(NSSortDescriptor *)descriptor {
    if(descriptor&&![descriptor isKindOfClass:NSSortDescriptor.class])mineRaise(NSInvalidArgumentException,@"Column sort prototype requires an NSSortDescriptor");
    id held=[descriptor copy];[_sortPrototype release];_sortPrototype=held;
    [_owner.headerView setNeedsDisplay:YES];
}

- (void)mineSetTable:(NSTableView *)t {
    _owner = t;
}
- (NSImage *)mineIndicatorImage { return _mineIndicator; }
- (void)mineSetIndicatorImage:(NSImage *)image {
    [image retain];[_mineIndicator release];_mineIndicator=image;
    [_owner.headerView setNeedsDisplay:YES];
}
- (NSString *)title {
    return _headerCell.stringValue;
}
- (void)setTitle:(NSString *)s {
    _headerCell.stringValue = s;
    [_owner.headerView setNeedsDisplay:YES];
}
- (void)setWidth:(CGFloat)v {
    CGFloat w = v < _minWidth ? _minWidth : v > _maxWidth ? _maxWidth : v;
    if (_width != w) {
        CGFloat oldWidth=_width;_width = w;
        [_owner mineColumn:self widthChangedFrom:oldWidth];
    }
}
- (void)setMinWidth:(CGFloat)v {
    _minWidth = v > 0 ? v : 0;
    if (_maxWidth < _minWidth)
        _maxWidth = _minWidth;
    self.width = _width;
}
- (void)setMaxWidth:(CGFloat)v {
    _maxWidth = v > _minWidth ? v : _minWidth;
    self.width = _width;
}
- (void)setHidden:(BOOL)b {
    if (_hidden != b) {
        _hidden = b;
        [_owner mineColumnsChanged];
    }
}
- (void)dealloc {
    [_identifier release];
    [_headerCell release];
    [_dataCell release];
    [_mineIndicator release];[_sortPrototype release];
    [super dealloc];
}
@end
@implementation NSTableHeaderView {
    __weak NSTableView *_table;
    NSTableColumn *_pressedColumn,*_resizeColumn;
    NSPoint _pressPoint;
    CGFloat _pressedWidth,_draggedDistance;
    BOOL _columnDragged;
}
- (void)mineSetTable:(NSTableView *)t {
    _table = t;
}
- (NSTableView *)tableView {
    return _table;
}
- (BOOL)isFlipped {
    return YES;
}
- (NSRect)headerRectOfColumn:(NSInteger)i {
    NSRect r = [_table rectOfColumn:i];
    r.origin.y = NSMinY(self.bounds);
    r.size.height = NSHeight(self.bounds);
    return r;
}
- (NSInteger)columnAtPoint:(NSPoint)p {
    return [_table columnAtPoint:p];
}
- (BOOL)mouseDownCanMoveWindow { return NO; }
- (NSInteger)draggedColumn {return _columnDragged&&_pressedColumn.tableView==_table ? [_table.tableColumns indexOfObjectIdenticalTo:_pressedColumn] : -1;}
- (CGFloat)draggedDistance {return _columnDragged?_draggedDistance:0;}
- (NSInteger)resizedColumn {return _resizeColumn.tableView==_table&&_resizeColumn ? [_table.tableColumns indexOfObjectIdenticalTo:_resizeColumn] : -1;}
- (void)mouseDown:(NSEvent *)event {
    [_pressedColumn release];_pressedColumn=nil;[_resizeColumn release];_resizeColumn=nil;
    _columnDragged=NO;_draggedDistance=0;
    NSPoint point=[self convertPoint:event.locationInWindow fromView:nil];_pressPoint=point;
    if(!NSMouseInRect(point,self.bounds,self.flipped))return;
    if(_table.allowsColumnResizing){
        NSInteger index=0;
        for(NSTableColumn *column in _table.tableColumns){
            NSRect rect=[self headerRectOfColumn:index++];
            if(!column.hidden&&(column.resizingMask&NSTableColumnUserResizingMask)&&fabs(point.x-NSMaxX(rect))<=3){_resizeColumn=[column retain];_pressedWidth=column.width;return;}
        }
    }
    NSInteger index=[self columnAtPoint:point];
    if(index>=0&&index<_table.numberOfColumns)_pressedColumn=[_table.tableColumns[index]retain];
}
- (void)mouseDragged:(NSEvent *)event {
    NSPoint point=[self convertPoint:event.locationInWindow fromView:nil];
    if(_resizeColumn&&_resizeColumn.tableView==_table){
        if(_table.allowsColumnResizing&&(_resizeColumn.resizingMask&NSTableColumnUserResizingMask))_resizeColumn.width=_pressedWidth+point.x-_pressPoint.x;
    }else if(_pressedColumn&&_pressedColumn.tableView==_table&&_table.allowsColumnReordering){
        _draggedDistance=point.x-_pressPoint.x;
        if(fabs(_draggedDistance)>4)_columnDragged=YES;
    }
}
- (void)mouseUp:(NSEvent *)event {
    @try {
        NSPoint point=[self convertPoint:event.locationInWindow fromView:nil];
        if(_resizeColumn){
            if(_resizeColumn.tableView==_table&&_table.allowsColumnResizing&&(_resizeColumn.resizingMask&NSTableColumnUserResizingMask))_resizeColumn.width=_pressedWidth+point.x-_pressPoint.x;
            return;
        }
        if(!_pressedColumn||_pressedColumn.tableView!=_table)return;
        NSInteger index=[self columnAtPoint:point];
        if(_columnDragged){
            if(!_table.allowsColumnReordering)return;
            NSInteger source=[_table.tableColumns indexOfObjectIdenticalTo:_pressedColumn];
            if(index<0)index=point.x<NSMinX(self.bounds)?0:_table.numberOfColumns-1;
            if(index>=0&&source!=index)[_table moveColumn:source toColumn:index];
        }else if(NSMouseInRect(point,self.bounds,self.flipped)&&index>=0&&index<_table.numberOfColumns&&_table.tableColumns[index]==_pressedColumn){
            [_table mineHeaderSelectColumn:_pressedColumn event:event];
            [_table mineHeaderClickedColumn:_pressedColumn];
        }
    } @finally {[_pressedColumn release];_pressedColumn=nil;[_resizeColumn release];_resizeColumn=nil;_columnDragged=NO;_draggedDistance=0;}
}
- (void)dealloc {[_pressedColumn release];[_resizeColumn release];[super dealloc];}
- (void)drawRect:(NSRect)r {
    [NSColor.lightGrayColor setFill];
    NSRectFill(r);
    NSInteger i = 0;
    for (NSTableColumn *col in _table.tableColumns) {
        NSRect rect = [self headerRectOfColumn:i++];
        if (col.hidden || NSIsEmptyRect(NSIntersectionRect(rect, r)))
            continue;
        BOOL highlighted=col.headerCell.highlighted;
        col.headerCell.highlighted=col==_table.highlightedTableColumn || [_table isColumnSelected:i-1];
        @try { [col.headerCell drawWithFrame:rect inView:self]; }
        @finally { col.headerCell.highlighted=highlighted; }
        NSImage *indicator=[_table indicatorImageInTableColumn:col];
        NSSize size=indicator.size;
        NSSortDescriptor *primary=_table.sortDescriptors.firstObject,*prototype=col.sortDescriptorPrototype;
        if(!indicator&&prototype&&primary&&(primary.key==prototype.key||[primary.key isEqual:prototype.key])){
            CGFloat x=NSMaxX(rect)-8,y=NSMidY(rect);BOOL ascending=primary.ascending;
            NSBezierPath *arrow=[NSBezierPath bezierPath];[arrow moveToPoint:NSMakePoint(x-3,y+(ascending?2:-2))];
            [arrow lineToPoint:NSMakePoint(x+3,y+(ascending?2:-2))];[arrow lineToPoint:NSMakePoint(x,y+(ascending?-2:2))];[arrow closePath];
            [NSColor.darkGrayColor setFill];[arrow fill];
        }
        if(size.width>0 && size.height>0 && NSWidth(rect)>6 && NSHeight(rect)>4) {
            CGFloat scale=1;
            if(size.width>12)scale=12/size.width;
            if(size.height*scale>NSHeight(rect)-4)scale=(NSHeight(rect)-4)/size.height;
            size.width*=scale;size.height*=scale;
            [indicator drawInRect:NSMakeRect(NSMaxX(rect)-size.width-3,NSMidY(rect)-size.height/2,size.width,size.height)
                         fromRect:NSZeroRect operation:NSCompositeSourceOver fraction:1
                   respectFlipped:YES hints:nil];
        }
    }
}
@end
@implementation NSTableRowView {
    __weak NSTableView *_table;
    NSInteger _row;
}
- (void)mineSetTable:(NSTableView *)t row:(NSInteger)r {
    _table = t;
    _row = r;
}
- (BOOL)isFlipped {
    return YES;
}
- (void)setSelectionHighlightStyle:(NSTableViewSelectionHighlightStyle)style {
    _selectionHighlightStyle=style;[self setSelected:_selected];
}
- (void)setSelected:(BOOL)b {
    _selected = b;
    self.interiorBackgroundStyle=b && _selectionHighlightStyle!=NSTableViewSelectionHighlightStyleNone ? NSBackgroundStyleEmphasized : NSBackgroundStyleNormal;
    [_table mineApplyCellBackgroundStyle:_row];
    [self setNeedsDisplay:YES];
}
- (void)drawBackgroundInRect:(NSRect)r {
    if (_backgroundColor && _backgroundColor.alphaComponent > 0) {
        [_backgroundColor setFill];
        if (_backgroundColor.alphaComponent >= 1) NSRectFill(r);
        else NSRectFillUsingOperation(r, NSCompositeSourceOver);
    }
}
- (void)drawSelectionInRect:(NSRect)r {
    if(_selectionHighlightStyle==NSTableViewSelectionHighlightStyleNone)return;
    if(_selectionHighlightStyle==NSTableViewSelectionHighlightStyleSourceList || _table.effectiveStyle==NSTableViewStyleInset) {
        [NSColor.alternateSelectedControlColor setFill];
        NSRect selection=NSInsetRect(self.bounds,8,0);
        [[NSBezierPath bezierPathWithRoundedRect:selection xRadius:4 yRadius:4] fill];
    } else {
        [[NSColor colorWithSRGBRed:.22 green:.44 blue:.76 alpha:1] setFill];
        NSRectFill(r);
    }
}
- (void)drawSeparatorInRect:(NSRect)r {
}
- (NSInteger)numberOfColumns {
    return _table.numberOfColumns;
}
- (NSView *)viewAtColumn:(NSInteger)column {
    return [_table viewAtColumn:column row:_row makeIfNecessary:NO];
}
- (void)drawDraggingDestinationFeedbackInRect:(NSRect)r {
    NSTableViewDropOperation operation;
    if (![_table mineDropFeedbackAtRow:_row operation:&operation]) return;
    [NSColor.alternateSelectedControlColor set];
    if (operation==NSTableViewDropAbove) NSRectFill(NSMakeRect(0,0,NSWidth(self.bounds),2));
    else if (_table.draggingDestinationFeedbackStyle==NSTableViewDraggingDestinationFeedbackStyleSourceList)
        [[NSBezierPath bezierPathWithRoundedRect:NSInsetRect(self.bounds,4,1) xRadius:4 yRadius:4] stroke];
    else NSFrameRect(self.bounds);
}
- (void)drawRect:(NSRect)r {
    [self drawBackgroundInRect:r];
    if (_selected)
        [self drawSelectionInRect:r];
    [_table minePaintRow:_row view:self dirty:r];
    [self drawSeparatorInRect:r];
    [self drawDraggingDestinationFeedbackInRect:r];
}
- (void)dealloc {
    [_backgroundColor release];
    [super dealloc];
}
@end
@implementation NSTableCellView {
    NSColor *_unselectedTextColor;
}
- (void)setBackgroundStyle:(NSBackgroundStyle)style {
    _backgroundStyle=style;
    if(style==NSBackgroundStyleEmphasized) {
        if(!_unselectedTextColor)_unselectedTextColor=[_textField.textColor retain];
        _textField.textColor=NSColor.whiteColor;
    } else if(_unselectedTextColor) {
        _textField.textColor=_unselectedTextColor;
        [_unselectedTextColor release];_unselectedTextColor=nil;
    }
    self.needsDisplay=YES;
}
- (void)dealloc {
    [_unselectedTextColor release];
    [_objectValue release];
    [_textField release];
    [_imageView release];
    [super dealloc];
}
@end
@interface MineTableRow : NSObject
@property(retain) NSTableRowView *view;
@property(retain) NSMutableDictionary *cells;
@end
@implementation MineTableRow
- (instancetype)init {
    if ((self = [super init]))
        _cells = [NSMutableDictionary new];
    return self;
}
- (void)dealloc {
    [_view release];
    [_cells release];
    [super dealloc];
}
@end
typedef struct { CGFloat origin,height; } MineTableGeometry;
@implementation NSTableView {
    __weak id<NSTableViewDataSource> _source;
    __weak id<NSTableViewDelegate> _tableDelegate;
@public
    NSMutableArray *_tableColumns;
@private
    NSMutableIndexSet *_selection,*_columnSelection;
    NSMutableIndexSet *_updatedSelection;
    NSUInteger _rowUpdateDepth;
    NSInteger _updatedCount;
    BOOL _rowsChangedDuringUpdate;
    NSMutableArray *_columnOrder;
    NSInteger _columnAnchor;
    BOOL _selectingColumns;
    NSMutableDictionary *_rows, *_reuse;
    NSColor *_gridColor;
    NSMutableDictionary *_registeredNibs;
    NSDictionary *_archivedNibs;
    NSArray *_sortDescriptors;
    NSInteger _count, _anchor, _clickedRow, _clickedColumn;
    __weak NSTableColumn *_highlightedColumn;
    CGFloat _minimumWidth;
    NSMutableData *_rowGeometry;
    NSMutableDictionary *_measuredHeights;
    NSDragOperation _localDragOperations, _externalDragOperations;
    NSInteger _dropRow;
    NSTableViewDropOperation _dropOperation;
    NSString *_typeSelectString;
    NSTimeInterval _typeSelectTimestamp;
    BOOL _sizingColumns, _updatingGeometry;
}
- (instancetype)initWithFrame:(NSRect)f {
    if ((self = [super initWithFrame:f])) {
        _tableColumns = [NSMutableArray new];
        _selection = [NSMutableIndexSet new];
        _columnSelection=[NSMutableIndexSet new];
        _columnOrder=[NSMutableArray new];
        _columnAnchor=-1;
        _rows = [NSMutableDictionary new];
        _reuse = [NSMutableDictionary new];
        _registeredNibs = [NSMutableDictionary new];
        _sortDescriptors=[@[] retain];
        _rowGeometry = [NSMutableData new];
        _rowHeight = 17;
        _localDragOperations=NSDragOperationEvery;
        _dropRow=-1;
        _intercellSpacing = NSMakeSize(3, 2);
        _minimumWidth = f.size.width;
        _columnAutoresizingStyle = NSTableViewLastColumnOnlyAutoresizingStyle;
        _allowsEmptySelection = YES;
        _allowsTypeSelect = YES;
        _allowsColumnReordering=YES;_allowsColumnResizing=YES;
        _anchor = _clickedRow = _clickedColumn = -1;
        _backgroundColor = [NSColor.whiteColor retain];
        self.headerView = [[[NSTableHeaderView alloc]
            initWithFrame:NSMakeRect(0, 0, f.size.width, 20)] autorelease];
        self.cornerView = [[[MineTableCornerView alloc]
            initWithFrame:NSMakeRect(0, 0, NSScroller.scrollerWidth, 20)] autorelease];
    }
    return self;
}
- (instancetype)initWithCoder:(NSCoder *)coder {
    if((self=[super initWithCoder:coder])) {
        if ([coder containsValueForKey:@"NSTableViewStyle"])
            self.style=[coder decodeIntegerForKey:@"NSTableViewStyle"];
        if ([coder containsValueForKey:@"NSColumnAutoresizingStyle"])
            self.columnAutoresizingStyle=[coder decodeIntegerForKey:@"NSColumnAutoresizingStyle"];
        if ([coder containsValueForKey:@"NSTvFlags"]) {
            // Packed archive positions corroborated by MIT Cocotron 9cda7d719428.
            NSUInteger flags=[coder decodeIntegerForKey:@"NSTvFlags"];
            self.allowsColumnReordering=((flags>>31)&1)!=0;
            self.allowsColumnResizing=((flags>>30)&1)!=0;
            self.allowsColumnSelection=((flags>>26)&1)!=0;
            self.allowsMultipleSelection=((flags>>27)&1)!=0;
            self.allowsEmptySelection=((flags>>28)&1)!=0;
            self.usesAlternatingRowBackgroundColors=((flags>>23)&1)!=0;
        }
        NSDictionary *templates=[coder decodeObjectForKey:@"NSTableViewArchivedReusableViewsKey"];
        if(templates) {
            if(![templates isKindOfClass:NSDictionary.class])mineRaise(NSInvalidUnarchiveOperationException,@"Invalid archived reusable views");
            for(id key in templates)
                if(![key isKindOfClass:NSString.class] || ![templates[key] isKindOfClass:NSNib.class])
                    mineRaise(NSInvalidUnarchiveOperationException,@"Invalid reusable view nib");
            _archivedNibs=[templates copy];
        }
        for(NSTableColumn *column in [coder decodeObjectForKey:@"NSTableColumns"])
            [self addTableColumn:column];
        if([coder containsValueForKey:@"NSRowHeight"])self.rowHeight=[coder decodeDoubleForKey:@"NSRowHeight"];
        NSSize spacing=self.intercellSpacing;
        if([coder containsValueForKey:@"NSIntercellSpacingWidth"])spacing.width=[coder decodeDoubleForKey:@"NSIntercellSpacingWidth"];
        if([coder containsValueForKey:@"NSIntercellSpacingHeight"])spacing.height=[coder decodeDoubleForKey:@"NSIntercellSpacingHeight"];
        self.intercellSpacing=spacing;
        if([coder containsValueForKey:@"NSSortDescriptors"])self.sortDescriptors=[coder decodeObjectForKey:@"NSSortDescriptors"];
        self.headerView=[coder decodeObjectForKey:@"NSHeaderView"];
        if ([coder containsValueForKey:@"NSCornerView"])
            self.cornerView=[coder decodeObjectForKey:@"NSCornerView"];
        if([coder containsValueForKey:@"NSTableViewSelectionHighlightStyle"])
            self.selectionHighlightStyle=[coder decodeIntegerForKey:@"NSTableViewSelectionHighlightStyle"];
        NSColor *background=[coder decodeObjectForKey:@"NSBackgroundColor"];
        if(background)self.backgroundColor=background;
    }
    return self;
}
- (BOOL)isFlipped {
    return YES;
}
- (void)setFrameSize:(NSSize)size {
    CGFloat previousWidth=NSWidth(self.frame);
    [super setFrameSize:size];
    if (!_tableColumns || _updatingGeometry || _sizingColumns || previousWidth==size.width) return;
    _minimumWidth=size.width;
    [self mineFitColumnsToWidth:_minimumWidth];
    // Column fitting can recompute the row geometry. Keep the document
    // height explicitly requested by this frame change.
    [self mineColumnsChangedWithMinimumHeight:size.height];
}
- (void)setColumnAutoresizingStyle:(NSTableViewColumnAutoresizingStyle)style {
    if (style>NSTableViewFirstColumnOnlyAutoresizingStyle)
        mineRaise(NSInvalidArgumentException,@"Invalid table column autoresizing style");
    _columnAutoresizingStyle=style;
}
- (void)mineFitColumnsToWidth:(CGFloat)width {
    if (_columnAutoresizingStyle==NSTableViewNoColumnAutoresizing || _sizingColumns) return;
    NSMutableArray *columns=[NSMutableArray array];
    CGFloat occupied=0;
    NSTableColumn *first=nil,*last=nil;
    for (NSTableColumn *column in _tableColumns) {
        if (column.hidden) continue;
        if (!first) first=column;
        last=column;
        occupied+=column.width+_intercellSpacing.width;
        if (column.resizingMask&NSTableColumnAutoresizingMask) [columns addObject:column];
    }
    if (_columnAutoresizingStyle==NSTableViewFirstColumnOnlyAutoresizingStyle ||
        _columnAutoresizingStyle==NSTableViewLastColumnOnlyAutoresizingStyle) {
        NSTableColumn *column=_columnAutoresizingStyle==NSTableViewFirstColumnOnlyAutoresizingStyle ? first : last;
        [columns removeAllObjects];
        if (column.resizingMask&NSTableColumnAutoresizingMask) [columns addObject:column];
    }
    CGFloat remaining=width-occupied;
    _sizingColumns=YES;
    @try {
        if (_columnAutoresizingStyle==NSTableViewUniformColumnAutoresizingStyle) {
            // Share the delta equally; columns which reach their bounds stop
            // participating, leaving the remainder for the other columns.
            while (columns.count && fabs(remaining)>1e-7) {
                CGFloat share=remaining/columns.count,changed=0;
                for (NSTableColumn *column in [[columns copy] autorelease]) {
                    CGFloat before=column.width;
                    column.width=before+share;
                    changed+=column.width-before;
                    if ((share>0 && column.width>=column.maxWidth) ||
                        (share<0 && column.width<=column.minWidth))
                        [columns removeObjectIdenticalTo:column];
                }
                remaining-=changed;
                if (fabs(changed)<1e-7) break;
            }
        } else {
            BOOL reverse=_columnAutoresizingStyle!=NSTableViewReverseSequentialColumnAutoresizingStyle;
            for (NSUInteger i=0;i<columns.count && fabs(remaining)>1e-7;i++) {
                NSTableColumn *column=columns[reverse ? columns.count-1-i : i];
                CGFloat before=column.width;
                column.width=before+remaining;
                remaining-=column.width-before;
            }
        }
    } @finally { _sizingColumns=NO; }
}
- (BOOL)acceptsFirstResponder {
    return YES;
}
- (void)setAllowsTypeSelect:(BOOL)allowed {
    _allowsTypeSelect=allowed;
    if (!allowed) { [_typeSelectString release];_typeSelectString=nil; }
}
- (id<NSTableViewDataSource>)dataSource {
    return _source;
}
- (void)setDataSource:(id<NSTableViewDataSource>)s {
    _source = s;
    [self reloadData];
}
- (id<NSTableViewDelegate>)delegate {
    return _tableDelegate;
}
- (void)setDelegate:(id<NSTableViewDelegate>)d {
    _tableDelegate = d;
    [self reloadData];
}
- (NSArray *)sortDescriptors {return _sortDescriptors;}
- (void)setSortDescriptors:(NSArray *)descriptors {
    if(descriptors&&![descriptors isKindOfClass:NSArray.class])mineRaise(NSInvalidArgumentException,@"Table sort descriptors require an array");
    for(id descriptor in descriptors)if(![descriptor isKindOfClass:NSSortDescriptor.class])mineRaise(NSInvalidArgumentException,@"Invalid table sort descriptor");
    NSArray *next=descriptors?:@[];
    if([_sortDescriptors isEqualToArray:next])return;
    NSArray *previous=[_sortDescriptors autorelease];_sortDescriptors=[next copy];
    [_headerView setNeedsDisplay:YES];
    if([_source respondsToSelector:@selector(tableView:sortDescriptorsDidChange:)])[_source tableView:self sortDescriptorsDidChange:previous];
}
- (void)setHeaderView:(NSTableHeaderView *)header {
    if (header == _headerView)
        return;
    [header retain];
    [_headerView mineSetTable:nil];
    [_headerView removeFromSuperview];
    [_headerView release];
    _headerView = header;
    [header mineSetTable:self];
    [self.enclosingScrollView tile];
}
- (void)setCornerView:(NSView *)corner {
    if (corner == _cornerView)
        return;
    if (corner && ![corner isKindOfClass:NSView.class])
        mineRaise(NSInvalidArgumentException, @"A table corner must be a view");
    [corner retain];
    [_cornerView removeFromSuperview];
    [_cornerView release];
    _cornerView = corner;
    [self.enclosingScrollView tile];
}
- (void)mineRecycle:(NSView *)v {
    if([v respondsToSelector:@selector(setBackgroundStyle:)])
        [(NSTableCellView *)v setBackgroundStyle:NSBackgroundStyleNormal];
    NSString *key = v.identifier;
    [v removeFromSuperview];
    if (!key.length)
        return;
    NSMutableArray *pool = _reuse[key];
    if (!pool)
        _reuse[key] = pool = [NSMutableArray array];
    [pool addObject:v];
}
- (void)mineDrop:(NSNumber *)key {
    MineTableRow *row = _rows[key];
    for (id view in row.cells.allValues)
        if (view != NSNull.null)
            [self mineRecycle:view];
    [row.view mineSetTable:nil row:-1];
    [self mineRecycle:row.view];
    [_rows removeObjectForKey:key];
}
- (NSView *)makeViewWithIdentifier:(NSString *)identifier owner:(id)owner {
    if(!identifier)mineRaise(NSInvalidArgumentException,@"A reusable view needs an identifier");
    NSMutableArray *pool = _reuse[identifier];
    NSView *v = [[pool.lastObject retain] autorelease];
    if (v) {
        [pool removeLastObject];
        [v awakeFromNib];[owner awakeFromNib];
        return v;
    }
    NSNib *nib=_archivedNibs[identifier] ?: _registeredNibs[identifier];
    NSArray *objects=nil;
    if(nib && [nib instantiateWithOwner:owner topLevelObjects:&objects])
        for(id object in objects)
            if([object isKindOfClass:NSView.class] && [[object identifier] isEqual:identifier])
                return [[object retain] autorelease];
    return v;
}
- (void)registerNib:(NSNib *)nib forIdentifier:(NSUserInterfaceItemIdentifier)identifier {
    if(!identifier || (nib && ![nib isKindOfClass:NSNib.class]))
        mineRaise(NSInvalidArgumentException,@"Invalid reusable view registration");
    if(nib)_registeredNibs[identifier]=nib;else [_registeredNibs removeObjectForKey:identifier];
}
- (NSDictionary *)registeredNibsByIdentifier {
    return _registeredNibs.count ? [[_registeredNibs copy] autorelease] : nil;
}
- (NSArray *)tableColumns {
    return [[_tableColumns copy] autorelease];
}
- (NSInteger)numberOfColumns {
    return _tableColumns.count;
}
- (void)sizeLastColumnToFit {
    NSClipView *clip=[self.superview isKindOfClass:NSClipView.class] ? (NSClipView *)self.superview : nil;
    if (!clip) return;
    NSTableColumn *last=nil;
    for (NSTableColumn *column in _tableColumns)
        if (!column.hidden) last=column;
    if (!last) return;
    // Resizing can hide a scroller and change the clip's available width.
    // Re-evaluate after tiling, without using the horizontal scroll origin.
    for (unsigned pass=0;pass<3;pass++) {
        CGFloat available=NSWidth(clip.bounds), occupied=0;
        for (NSTableColumn *column in _tableColumns)
            if (!column.hidden) occupied+=_intercellSpacing.width+(column==last ? 0 : column.width);
        _minimumWidth=available;
        CGFloat before=last.width;
        last.width=fmax(0,available-occupied); // NSTableColumn enforces min/max.
        if (last.width==before) [self mineGeometry];
        if (NSWidth(clip.bounds)==available) break;
    }
}
- (NSInteger)numberOfRows {
    return _count;
}
- (CGFloat)mineHeightOfRow:(NSInteger)row {
    NSNumber *height=_measuredHeights[@(row)];
    if (height) return height.doubleValue;
    return [_tableDelegate respondsToSelector:@selector(tableView:heightOfRow:)]
        ? [_tableDelegate tableView:self heightOfRow:row] : _rowHeight;
}
- (BOOL)mineIsGroupRow:(NSInteger)row {
    return [_tableDelegate respondsToSelector:@selector(tableView:isGroupRow:)] &&
        [_tableDelegate tableView:self isGroupRow:row];
}
- (NSTableRowView *)mineRowViewForRow:(NSInteger)row {
    return [_tableDelegate respondsToSelector:@selector(tableView:rowViewForRow:)]
        ? [_tableDelegate tableView:self rowViewForRow:row] : nil;
}
- (NSTableViewStyle)effectiveStyle {
    if (_style!=NSTableViewStyleAutomatic) return _style;
    return _selectionHighlightStyle==NSTableViewSelectionHighlightStyleSourceList ? NSTableViewStyleSourceList : NSTableViewStyleFullWidth;
}
- (void)setStyle:(NSTableViewStyle)style {
    if (style<NSTableViewStyleAutomatic || style>NSTableViewStylePlain)
        mineRaise(NSInvalidArgumentException,@"Invalid table view style");
    if (_style==style) return;
    BOOL wasSourceList=_style==NSTableViewStyleSourceList;
    _style=style;
    if (style==NSTableViewStyleSourceList) {
        self.backgroundColor=NSColor.windowBackgroundColor;
        self.selectionHighlightStyle=NSTableViewSelectionHighlightStyleSourceList;
    } else if (wasSourceList) {
        self.backgroundColor=NSColor.controlBackgroundColor;
        self.selectionHighlightStyle=NSTableViewSelectionHighlightStyleRegular;
    }
    for (MineTableRow *row in _rows.allValues) row.view.needsDisplay=YES;
    self.needsLayout=YES;
    self.needsDisplay=YES;
}
- (void)setSelectionHighlightStyle:(NSTableViewSelectionHighlightStyle)style {
    _selectionHighlightStyle=style;
    for(NSNumber *key in _rows) {
        MineTableRow *row=_rows[key];row.view.selectionHighlightStyle=style;
        row.view.selected=[self isRowSelected:key.integerValue];
    }
    self.needsDisplay=YES;
}
- (void)mineApplyCellBackgroundStyle:(NSInteger)index {
    MineTableRow *row=_rows[@(index)];
    for(NSNumber *key in row.cells){
        id cell=row.cells[key];
        if(cell!=NSNull.null && [cell respondsToSelector:@selector(setBackgroundStyle:)]){
            BOOL columnSelected=_selectionHighlightStyle!=NSTableViewSelectionHighlightStyleNone && [self isColumnSelected:key.integerValue];
            [cell setBackgroundStyle:columnSelected ? NSBackgroundStyleEmphasized : row.view.interiorBackgroundStyle];
        }
    }
}
- (void)mineGeometryWithMinimumHeight:(CGFloat)minimumHeight {
    NSView *clip = self.superview;
    if ([clip isKindOfClass:NSClipView.class] && [(NSClipView *)clip documentView] == self &&
        !self.enclosingScrollView.hasHorizontalScroller && _columnAutoresizingStyle != NSTableViewNoColumnAutoresizing) {
        CGFloat viewportWidth = NSWidth(clip.bounds);
        if (viewportWidth > 0) {
            _minimumWidth = viewportWidth;
            [self mineFitColumnsToWidth:viewportWidth];
        }
    }
    [_rowGeometry setLength:(NSUInteger)_count*sizeof(MineTableGeometry)];
    MineTableGeometry *rows=_rowGeometry.mutableBytes;
    CGFloat height=0;
    for(NSInteger i=0;i<_count;++i) {
        CGFloat rowHeight=[self mineHeightOfRow:i];
        if(!isfinite(rowHeight) || rowHeight<=0)mineRaise(NSInvalidArgumentException,@"Invalid delegate table row height");
        rows[i]=(MineTableGeometry){height,rowHeight};
        height+=rowHeight+_intercellSpacing.height;
    }
    if(_count)height-=_intercellSpacing.height;
    CGFloat width = 0;
    for (NSTableColumn *c in _tableColumns)
        if (!c.hidden)
            width += c.width + _intercellSpacing.width;
    NSSize size =
        NSMakeSize(fmax(width, _minimumWidth), fmax(height, minimumHeight));
    if (!NSEqualSizes(self.frame.size, size)) {
        _updatingGeometry=YES;
        @try { [self setFrameSize:size]; }
        @finally { _updatingGeometry=NO; }
    }
    self.needsLayout = YES;
    [self setNeedsDisplay:YES];
    [_headerView setNeedsDisplay:YES];
    [self.enclosingScrollView tile];
}
- (void)mineGeometry {
    [self mineGeometryWithMinimumHeight:0];
}
- (void)mineColumnsChanged {
    [self mineColumnsChangedWithMinimumHeight:0];
}
- (void)mineColumnsChangedWithMinimumHeight:(CGFloat)minimumHeight {
    if (_sizingColumns) return;
    [_measuredHeights removeAllObjects];
    for (id key in _rows.allKeys)
        [self mineDrop:key];
    [self mineGeometryWithMinimumHeight:minimumHeight];
}
- (void)mineColumn:(NSTableColumn *)column widthChangedFrom:(CGFloat)oldWidth {
    [self mineColumnsChanged];
    NSNotification *note=[NSNotification notificationWithName:NSTableViewColumnDidResizeNotification object:self
        userInfo:@{@"NSTableColumn":column,@"NSOldWidth":@(oldWidth)}];
    [NSNotificationCenter.defaultCenter postNotification:note];
    if([_tableDelegate respondsToSelector:@selector(tableViewColumnDidResize:)])[_tableDelegate tableViewColumnDidResize:note];
}
- (void)setUsesAutomaticRowHeights:(BOOL)automatic {
    if (_usesAutomaticRowHeights==automatic) return;
    _usesAutomaticRowHeights=automatic;
    [_measuredHeights release];
    _measuredHeights=automatic ? [NSMutableDictionary new] : nil;
    [self mineGeometry];
}
- (NSString *)mineToolTipAtWindowPoint:(NSPoint)point {
    NSString *tip=[super mineToolTipAtWindowPoint:point];
    if (tip.length || !self.allowsExpansionToolTips) return tip;
    NSPoint local=[self convertPoint:point fromView:nil];
    NSInteger row=[self rowAtPoint:local], column=[self columnAtPoint:local];
    if (row<0 || column<0) return nil;
    NSView *view=[self viewAtColumn:column row:row makeIfNecessary:NO];
    if ([view isKindOfClass:NSTableCellView.class]) view=[(NSTableCellView *)view textField];
    if ([view isKindOfClass:NSTextField.class] && view.intrinsicContentSize.width>view.bounds.size.width)
        return [(NSTextField *)view stringValue];
    if (!view && [_source respondsToSelector:@selector(tableView:objectValueForTableColumn:row:)]) {
        NSTableColumn *col=_tableColumns[column];
        NSCell *cell=[[col.dataCell copy] autorelease];
        cell.objectValue=[_source tableView:self objectValueForTableColumn:col row:row];
        if (cell.cellSize.width>NSWidth([self frameOfCellAtColumn:column row:row])) return cell.stringValue;
    }
    return nil;
}
- (void)setDraggingSourceOperationMask:(NSDragOperation)mask forLocal:(BOOL)local {
    if (local) _localDragOperations=mask;
    else _externalDragOperations=mask;
}
- (NSDragOperation)draggingSourceOperationMaskForLocal:(BOOL)local {
    return local ? _localDragOperations : _externalDragOperations;
}
- (NSDragOperation)draggingSession:(NSDraggingSession *)session sourceOperationMaskForDraggingContext:(NSDraggingContext)context {
    return [self draggingSourceOperationMaskForLocal:context==NSDraggingContextWithinApplication];
}
- (void)setDropRow:(NSInteger)row dropOperation:(NSTableViewDropOperation)operation {
    if (row==_dropRow && operation==_dropOperation) return;
    [self rowViewAtRow:_dropRow makeIfNecessary:NO].needsDisplay=YES;
    _dropRow=row; _dropOperation=operation;
    [self rowViewAtRow:row makeIfNecessary:NO].needsDisplay=YES;
}
- (BOOL)mineDropFeedbackAtRow:(NSInteger)row operation:(NSTableViewDropOperation *)operation {
    *operation=_dropOperation;
    return _dropRow==row && self.draggingDestinationFeedbackStyle!=NSTableViewDraggingDestinationFeedbackStyleNone;
}
- (NSDragOperation)mineValidateDrop:(id<NSDraggingInfo>)info row:(NSInteger)row operation:(NSTableViewDropOperation)operation {
    return [_source respondsToSelector:@selector(tableView:validateDrop:proposedRow:proposedDropOperation:)]
        ? [_source tableView:self validateDrop:info proposedRow:row proposedDropOperation:operation] : NSDragOperationNone;
}
- (NSDragOperation)draggingUpdated:(id<NSDraggingInfo>)info {
    NSPoint point=[self convertPoint:info.draggingLocation fromView:nil];
    NSInteger row=[self rowAtPoint:point];
    NSTableViewDropOperation operation=NSTableViewDropOn;
    if (row<0) { row=point.y<0 ? 0 : _count; operation=NSTableViewDropAbove; }
    else {
        NSRect frame=[self rectOfRow:row];
        CGFloat fraction=(point.y-frame.origin.y)/frame.size.height;
        if (fraction<.25 || fraction>.75) { operation=NSTableViewDropAbove; if (fraction>.75) ++row; }
    }
    [self setDropRow:row dropOperation:operation];
    NSDragOperation result=[self mineValidateDrop:info row:row operation:operation];
    if (!result) [self setDropRow:-1 dropOperation:NSTableViewDropOn];
    return result;
}
- (NSDragOperation)draggingEntered:(id<NSDraggingInfo>)info { return [self draggingUpdated:info]; }
- (void)draggingExited:(id<NSDraggingInfo>)info { [self setDropRow:-1 dropOperation:NSTableViewDropOn]; }
- (BOOL)mineAcceptDrop:(id<NSDraggingInfo>)info {
    return [_source respondsToSelector:@selector(tableView:acceptDrop:row:dropOperation:)] &&
           [_source tableView:self acceptDrop:info row:_dropRow dropOperation:_dropOperation];
}
- (BOOL)performDragOperation:(id<NSDraggingInfo>)info {
    @try { return [self mineAcceptDrop:info]; }
    @finally { [self draggingExited:info]; }
}
- (void)noteHeightOfRowsWithIndexesChanged:(NSIndexSet *)rows {
    [rows enumerateIndexesUsingBlock:^(NSUInteger i,BOOL *stop){ [_measuredHeights removeObjectForKey:@(i)]; }];
    [self mineGeometry];
}
- (void)setRowHeight:(CGFloat)h {
    if (!isfinite(h) || h <= 0)
        mineRaise(NSInvalidArgumentException, @"Table row height must be positive");
    _rowHeight = h;
    [self mineColumnsChanged];
}
- (void)setIntercellSpacing:(NSSize)s {
    if (!isfinite(s.width) || !isfinite(s.height) || s.width < 0 || s.height < 0)
        mineRaise(NSInvalidArgumentException, @"Invalid table spacing");
    _intercellSpacing = s;
    [self mineColumnsChanged];
}
- (void)addTableColumn:(NSTableColumn *)col {
    if (!col || col.tableView)
        mineRaise(NSInvalidArgumentException, @"Table column already owned");
    [col mineSetTable:self];
    [_tableColumns addObject:col];
    [self mineColumnsChanged];
}
- (void)removeTableColumn:(NSTableColumn *)c {
    if (c.tableView != self)
        return;
    NSUInteger removed=[_tableColumns indexOfObjectIdenticalTo:c];
    NSMutableIndexSet *columns=[NSMutableIndexSet indexSet];
    NSMutableArray *order=[NSMutableArray array];
    for(NSNumber *entry in _columnOrder){
        NSUInteger index=entry.unsignedIntegerValue;
        if(index==removed)continue;
        NSUInteger next=index>removed ? index-1 : index;
        [columns addIndex:next];[order addObject:@(next)];
    }
    [c mineSetTable:nil];
    [_tableColumns removeObjectIdenticalTo:c];
    if(_columnSelection.count)[self mineSetRows:_selection columns:columns order:order];
    if(_columnAnchor==(NSInteger)removed)_columnAnchor=-1;else if(_columnAnchor>(NSInteger)removed)--_columnAnchor;
    [self mineColumnsChanged];
}
- (void)moveColumn:(NSInteger)source toColumn:(NSInteger)destination {
    NSInteger count=_tableColumns.count;
    if(source<0||destination<0||source>=count||destination>=count)mineRaise(NSRangeException,@"Moved column indexes exceed table columns");
    if(source==destination)return;
    NSArray *before=[[_tableColumns copy]autorelease];
    NSTableColumn *anchor=_columnAnchor>=0&&_columnAnchor<count?before[_columnAnchor]:nil;
    NSTableColumn *moved=before[source];
    [_tableColumns removeObjectAtIndex:source];[_tableColumns insertObject:moved atIndex:destination];
    NSMutableIndexSet *selection=[NSMutableIndexSet indexSet];NSMutableArray *order=[NSMutableArray array];
    for(NSNumber *entry in _columnOrder){NSUInteger index=[_tableColumns indexOfObjectIdenticalTo:before[entry.unsignedIntegerValue]];[selection addIndex:index];[order addObject:@(index)];}
    if(_columnSelection.count)[self mineSetRows:_selection columns:selection order:order];
    _columnAnchor=anchor?[_tableColumns indexOfObjectIdenticalTo:anchor]:-1;
    [self mineColumnsChanged];
    NSNotification *note=[NSNotification notificationWithName:NSTableViewColumnDidMoveNotification object:self userInfo:@{@"NSOldColumn":@(source),@"NSNewColumn":@(destination)}];
    [NSNotificationCenter.defaultCenter postNotification:note];
    if([_tableDelegate respondsToSelector:@selector(tableViewColumnDidMove:)])[_tableDelegate tableViewColumnDidMove:note];
}
- (NSInteger)columnWithIdentifier:(id)key {
    NSInteger n = 0;
    for (NSTableColumn *c in _tableColumns) {
        if ([c.identifier isEqual:key])
            return n;
        n++;
    }
    return -1;
}
- (NSTableColumn *)tableColumnWithIdentifier:(id)key {
    NSInteger n = [self columnWithIdentifier:key];
    return n < 0 ? nil : _tableColumns[n];
}
- (NSInteger)mineRowCount {
    if (_source)
        return [_source respondsToSelector:@selector(numberOfRowsInTableView:)]
                   ? [_source numberOfRowsInTableView:self] : 0;
    NSUInteger count = 0;
    for (NSTableColumn *column in _tableColumns)
        if ([column mineHasValueBinding]) {
            NSUInteger rows = [column mineBoundValues].count;
            if (rows > count) count = rows;
        }
    return (NSInteger)count;
}
- (void)noteNumberOfRowsChanged {
    NSInteger n = [self mineRowCount];
    _count = n > 0 ? n : 0;
    for (NSNumber *key in _rows.allKeys)
        if (key.integerValue >= _count)
            [self mineDrop:key];
    if (_selection.count && _selection.lastIndex >= (NSUInteger)_count) {
        NSMutableIndexSet *s = [[_selection mutableCopy] autorelease];
        [s removeIndexesInRange:NSMakeRange(_count, NSNotFound - _count)];
        [self mineSelect:s];
    }
    [self mineGeometry];
}
- (void)reloadData {
    [_measuredHeights removeAllObjects];
    for (id key in _rows.allKeys)
        [self mineDrop:key];
    [self noteNumberOfRowsChanged];
}
- (void)beginUpdates {
    if (_rowUpdateDepth++ != 0) return;
    _updatedSelection=[_selection mutableCopy];
    _updatedCount=_count;
    _rowsChangedDuringUpdate=NO;
}
- (void)endUpdates {
    if (!_rowUpdateDepth || --_rowUpdateDepth!=0) return;
    NSMutableIndexSet *selection=[_updatedSelection autorelease];
    _updatedSelection=nil;
    if (!_rowsChangedDuringUpdate) return;
    [self reloadData];
    [selection removeIndexesInRange:NSMakeRange(_count, NSNotFound-_count)];
    [self mineSelect:selection];
}
- (void)insertRowsAtIndexes:(NSIndexSet *)indexes withAnimation:(NSTableViewAnimationOptions)options {
    if (!indexes.count) return;
    NSInteger count=_rowUpdateDepth ? _updatedCount : _count;
    if (indexes.count>(NSUInteger)(NSIntegerMax-count) ||
        indexes.lastIndex>=(NSUInteger)count+indexes.count)
        mineRaise(NSRangeException,@"Table insertion indexes exceed updated rows");
    BOOL standalone=!_rowUpdateDepth;
    if (standalone) [self beginUpdates];
    [indexes enumerateIndexesUsingBlock:^(NSUInteger row, BOOL *stop) {
        [_updatedSelection shiftIndexesStartingAtIndex:row by:1];
    }];
    _updatedCount+=indexes.count;
    _rowsChangedDuringUpdate=YES;
    if (standalone) [self endUpdates];
}
- (void)removeRowsAtIndexes:(NSIndexSet *)indexes withAnimation:(NSTableViewAnimationOptions)options {
    if (!indexes.count) return;
    NSInteger count=_rowUpdateDepth ? _updatedCount : _count;
    if (indexes.lastIndex>=(NSUInteger)count)
        mineRaise(NSRangeException,@"Table removal indexes exceed existing rows");
    BOOL standalone=!_rowUpdateDepth;
    if (standalone) [self beginUpdates];
    for (NSUInteger row=indexes.lastIndex; row!=NSNotFound; row=[indexes indexLessThanIndex:row]) {
        [_updatedSelection removeIndex:row];
        [_updatedSelection shiftIndexesStartingAtIndex:row+1 by:-1];
    }
    _updatedCount-=indexes.count;
    _rowsChangedDuringUpdate=YES;
    if (standalone) [self endUpdates];
}
- (void)moveRowAtIndex:(NSInteger)oldIndex toIndex:(NSInteger)newIndex {
    NSInteger count=_rowUpdateDepth ? _updatedCount : _count;
    if (oldIndex<0 || oldIndex>=count || newIndex<0 || newIndex>=count)
        mineRaise(NSRangeException,@"Table move indexes exceed existing rows");
    if (oldIndex==newIndex) return;
    BOOL standalone=!_rowUpdateDepth;
    if (standalone) [self beginUpdates];
    BOOL selected=[_updatedSelection containsIndex:oldIndex];
    [_updatedSelection removeIndex:oldIndex];
    [_updatedSelection shiftIndexesStartingAtIndex:oldIndex+1 by:-1];
    [_updatedSelection shiftIndexesStartingAtIndex:newIndex by:1];
    if (selected) [_updatedSelection addIndex:newIndex];
    _rowsChangedDuringUpdate=YES;
    if (standalone) [self endUpdates];
}
- (void)reloadDataForRowIndexes:(NSIndexSet *)rows columnIndexes:(NSIndexSet *)columns {
    if(!rows.count || !columns.count)return;
    if(rows.lastIndex>=(NSUInteger)_count || columns.lastIndex>=_tableColumns.count)
        mineRaise(NSRangeException,@"Table reload indexes exceed existing rows or columns");
    __block BOOL hasLoadedRows = NO;
    [rows enumerateIndexesUsingBlock:^(NSUInteger index,BOOL *stop) {
        [_measuredHeights removeObjectForKey:@(index)];
        MineTableRow *row=_rows[@(index)];
        if(!row)return;
        hasLoadedRows = YES;
        [columns enumerateIndexesUsingBlock:^(NSUInteger column,BOOL *stopColumn) {
            NSNumber *key=@(column);id cell=row.cells[key];
            if(cell && cell!=NSNull.null)[self mineRecycle:cell];
            [row.cells removeObjectForKey:key];
        }];
        row.view.needsDisplay=YES;
    }];
    if (hasLoadedRows) {
        self.needsLayout = YES;
        self.needsDisplay = YES;
    }
}
- (NSRect)rectOfRow:(NSInteger)i {
    if(i<0 || i>=_count)return NSZeroRect;
    const MineTableGeometry *rows=_rowGeometry.bytes;
    return NSMakeRect(0,rows[i].origin,self.bounds.size.width,rows[i].height);
}
- (NSRect)rectOfColumn:(NSInteger)i {
    if (i < 0 || i >= self.numberOfColumns)
        return NSZeroRect;
    CGFloat x = 0;
    for (NSInteger k = 0; k < i; k++) {
        NSTableColumn *c = _tableColumns[k];
        if (!c.hidden)
            x += c.width + _intercellSpacing.width;
    }
    NSTableColumn *col = _tableColumns[i];
    return NSMakeRect(x, 0, col.hidden ? 0 : col.width, self.bounds.size.height);
}
- (NSRect)frameOfCellAtColumn:(NSInteger)c row:(NSInteger)r {
    NSRect col = [self rectOfColumn:c], row = [self rectOfRow:r];
    return NSMakeRect(col.origin.x, row.origin.y, col.size.width, row.size.height);
}
- (NSInteger)columnAtPoint:(NSPoint)p {
    for (NSInteger i = 0; i < self.numberOfColumns; i++) {
        NSRect r = [self rectOfColumn:i];
        if (p.x >= r.origin.x && p.x < NSMaxX(r))
            return i;
    }
    return -1;
}
- (NSInteger)rowAtPoint:(NSPoint)p {
    if(p.y<0 || !_count)return -1;
    const MineTableGeometry *rows=_rowGeometry.bytes;
    NSInteger lo=0,hi=_count;
    while(lo<hi) {
        NSInteger middle=lo+(hi-lo)/2;
        if(rows[middle].origin+rows[middle].height+_intercellSpacing.height<=p.y)lo=middle+1;
        else hi=middle;
    }
    return lo<_count ? lo : -1;
}
- (NSRange)rowsInRect:(NSRect)r {
    if(NSIsEmptyRect(r) || !_count || NSMaxY(r)<=0)return NSMakeRange(0,0);
    const MineTableGeometry *rows=_rowGeometry.bytes;
    NSInteger first=[self rowAtPoint:NSMakePoint(0,fmax(0,NSMinY(r)))];
    if(first<0)return NSMakeRange(_count,0);
    NSInteger lo=first,hi=_count;
    while(lo<hi) {
        NSInteger middle=lo+(hi-lo)/2;
        if(rows[middle].origin<NSMaxY(r))lo=middle+1;else hi=middle;
    }
    return NSMakeRange(first,lo-first);
}
- (void)scrollRowToVisible:(NSInteger)i {
    if (i >= 0 && i < _count) {
        NSRect r = [self rectOfRow:i];
        r.origin.x = self.visibleRect.origin.x;
        r.size.width = 1;
        [self scrollRectToVisible:r];
    }
}
- (void)scrollColumnToVisible:(NSInteger)i {
    if (i >= 0 && i < self.numberOfColumns) {
        NSRect r = [self rectOfColumn:i];
        r.origin.y = self.visibleRect.origin.y;
        r.size.height = 1;
        [self scrollRectToVisible:r];
    }
}
- (NSTableRowView *)rowViewAtRow:(NSInteger)i makeIfNecessary:(BOOL)make {
    if (i < 0 || i >= _count)
        return nil;
    MineTableRow *row = _rows[@(i)];
    if (!row && make) {
        row = [[[MineTableRow alloc] init] autorelease];
        _rows[@(i)] = row;
        NSTableRowView *v = [self mineRowViewForRow:i];
        if (!v)
            v = [[[NSTableRowView alloc] initWithFrame:[self rectOfRow:i]] autorelease];
        row.view = v;
        v.selectionHighlightStyle=_selectionHighlightStyle;
        v.groupRowStyle=[self mineIsGroupRow:i];
        [v mineSetTable:self row:i];
        v.selected = [self isRowSelected:i];
        [self addSubview:v];
    }
    if (row) {
        NSRect frame = [self rectOfRow:i];
        if (!NSEqualRects(row.view.frame, frame))
            row.view.frame = frame;
    }
    return row.view;
}
- (NSView *)mineViewForColumn:(NSTableColumn *)column row:(NSInteger)row {
    return [_tableDelegate respondsToSelector:@selector(tableView:viewForTableColumn:row:)]
        ? [_tableDelegate tableView:self viewForTableColumn:column row:row] : [self makeViewWithIdentifier:column.identifier owner:_tableDelegate];
}
- (NSView *)viewAtColumn:(NSInteger)c row:(NSInteger)i makeIfNecessary:(BOOL)make {
    if (c < 0 || c >= self.numberOfColumns || [(NSTableColumn *)_tableColumns[c] isHidden])
        return nil;
    NSTableRowView *view = [self rowViewAtRow:i makeIfNecessary:make];
    if (!view)
        return nil;
    MineTableRow *r = _rows[@(i)];
    id cell = r.cells[@(c)];
    if (!cell && make) {
        cell = [self mineViewForColumn:_tableColumns[c] row:i];
        r.cells[@(c)] = cell ?: NSNull.null;
        if (cell) {
            [view addSubview:cell];
            [self mineApplyCellBackgroundStyle:i];
        }
    }
    if (cell == NSNull.null)
        return nil;
    if (cell) {
        NSRect f = [self frameOfCellAtColumn:c row:i];
        f.origin.y = 0;
        [cell setFrame:f];
    }
    return cell;
}
- (void)mineUpdateRows {
    NSClipView *clip = [self.superview isKindOfClass:NSClipView.class] ? (NSClipView *)self.superview : nil;
    if (!_updatingGeometry && !_sizingColumns && clip.documentView == self &&
        !self.enclosingScrollView.hasHorizontalScroller && _columnAutoresizingStyle != NSTableViewNoColumnAutoresizing &&
        NSWidth(self.frame) < NSWidth(clip.bounds)) {
        [self setFrameSize:NSMakeSize(NSWidth(clip.bounds), NSHeight(self.frame))];
    }
    NSRect viewport = self.visibleRect;
    if (!self.superview)
        return;
    NSRange visible = [self rowsInRect:viewport];
    for (NSNumber *key in _rows.allKeys)
        if (!NSLocationInRange(key.unsignedIntegerValue, visible))
            [self mineDrop:key];
    BOOL heightChanged=NO;
    for (NSUInteger i = visible.location; i < NSMaxRange(visible); i++) {
        NSTableRowView *row=[self rowViewAtRow:i makeIfNecessary:YES];
        NSNumber *key=@(i);
        BOOL measure=_usesAutomaticRowHeights && !_measuredHeights[key];
        CGFloat height=0;
        for (NSInteger c = 0; c < self.numberOfColumns; c++)
            if (!NSIsEmptyRect(NSIntersectionRect(viewport, [self frameOfCellAtColumn:c row:i]))) {
                NSView *cell=[self viewAtColumn:c row:i makeIfNecessary:YES];
                if (measure && cell) height=fmax(height,cell.fittingSize.height);
            }
        if (measure) {
            if (row.constraints.count) height=fmax(height,row.fittingSize.height);
            if (!isfinite(height) || height<=0) height=[self mineHeightOfRow:i];
            _measuredHeights[key]=@(height);
            heightChanged|=fabs(row.frame.size.height-height)>.01;
        }
    }
    if (heightChanged) [self mineGeometry];
}
- (void)layout {
    [super layout];
    [self mineUpdateRows];
}
- (void)enumerateAvailableRowViewsUsingBlock:(void (^)(NSTableRowView *rowView, NSInteger row))handler {
    if (!handler) return;
    NSArray<NSNumber *> *indexes=[_rows.allKeys sortedArrayUsingSelector:@selector(compare:)];
    for (NSNumber *index in indexes) {
        NSTableRowView *view=[(MineTableRow *)_rows[index] view];
        if (view) handler(view,index.integerValue);
    }
}
- (NSColor *)gridColor {
    return _gridColor ?: NSColor.gridColor;
}
- (void)setGridColor:(NSColor *)color {
    if (_gridColor==color) return;
    NSColor *previous=_gridColor;
    _gridColor=[color retain];
    [previous release];
    for (MineTableRow *row in _rows.allValues) row.view.needsDisplay=YES;
}
- (void)setGridStyleMask:(NSTableViewGridLineStyle)mask {
    if (_gridStyleMask==mask) return;
    _gridStyleMask=mask;
    for (MineTableRow *row in _rows.allValues) row.view.needsDisplay=YES;
}
- (void)mineDrawGridForRow:(NSTableRowView *)view dirty:(NSRect)dirty {
    if (!_gridStyleMask || self.gridColor.alphaComponent<=0) return;
    [NSGraphicsContext saveGraphicsState];
    @try {
        NSRectClip(dirty);
        [self.gridColor setStroke];
        NSRect bounds=view.bounds;
        if (_gridStyleMask & NSTableViewSolidVerticalGridLineMask) {
            NSBezierPath *lines=[NSBezierPath bezierPath];
            lines.lineWidth=1;
            for (NSInteger column=0; column<self.numberOfColumns; ++column) {
                NSRect frame=[self rectOfColumn:column];
                if (NSIsEmptyRect(frame)) continue;
                CGFloat x=NSMaxX(frame)-0.5;
                [lines moveToPoint:NSMakePoint(x,NSMinY(dirty))];
                [lines lineToPoint:NSMakePoint(x,NSMaxY(dirty))];
            }
            [lines stroke];
        }
        if (_gridStyleMask & (NSTableViewSolidHorizontalGridLineMask | NSTableViewDashedHorizontalGridLineMask)) {
            NSBezierPath *line=[NSBezierPath bezierPath];
            line.lineWidth=1;
            if ((_gridStyleMask & NSTableViewSolidHorizontalGridLineMask)==0) {
                const CGFloat dash[]={2,2};
                [line setLineDash:dash count:2 phase:0];
            }
            CGFloat y=NSMaxY(bounds)-0.5;
            [line moveToPoint:NSMakePoint(NSMinX(bounds),y)];
            [line lineToPoint:NSMakePoint(NSMaxX(bounds),y)];
            [line stroke];
        }
    } @finally {
        [NSGraphicsContext restoreGraphicsState];
    }
}
- (void)drawRect:(NSRect)r {
    // A table background composites over its ancestors; alpha zero is not a
    // request to erase the window's backing buffer underneath the table.
    if (_backgroundColor.alphaComponent > 0) {
        [_backgroundColor setFill];
        [[NSBezierPath bezierPathWithRect:r] fill];
    }
    [self mineUpdateRows];
}
- (void)minePaintRow:(NSInteger)i view:(NSTableRowView *)v dirty:(NSRect)dirty {
    MineTableRow *row = _rows[@(i)];
    if (!v.selected && _usesAlternatingRowBackgroundColors && (i & 1)) {
        [NSColor.alternatingContentBackgroundColors[1] setFill];
        NSRectFill(dirty);
    }
    if(_selectionHighlightStyle!=NSTableViewSelectionHighlightStyleNone){
        for(NSUInteger c=_columnSelection.firstIndex;c!=NSNotFound;c=[_columnSelection indexGreaterThanIndex:c]){
            NSRect highlight=[self frameOfCellAtColumn:(NSInteger)c row:i];highlight.origin.y=0;
            if(!NSIsEmptyRect(NSIntersectionRect(highlight,dirty))){
                [NSColor.alternateSelectedControlColor setFill];NSRectFill(highlight);
            }
        }
    }
    for (NSInteger c = 0; c < self.numberOfColumns; c++) {
        NSTableColumn *col = _tableColumns[c];
        if (col.hidden || row.cells[@(c)] != NSNull.null)
            continue;
        NSRect r = [self frameOfCellAtColumn:c row:i];
        r.origin.y = 0;
        if (NSIsEmptyRect(NSIntersectionRect(r, dirty)))
            continue;
        [self mineDrawCellForColumn:col row:i rect:r view:v];
    }
    [self mineDrawGridForRow:v dirty:dirty];
}
- (void)mineDrawCellForColumn:(NSTableColumn *)col row:(NSInteger)i rect:(NSRect)r view:(NSView *)v {
    if ([_source respondsToSelector:@selector(tableView:objectValueForTableColumn:row:)]) {
        NSCell *cell = [[col.dataCell copy] autorelease];
        cell.objectValue = [_source tableView:self objectValueForTableColumn:col row:i];
        [cell drawWithFrame:r inView:v];
    } else if (!_source && [col mineHasValueBinding]) {
        NSCell *cell = [[col.dataCell copy] autorelease];
        cell.objectValue = [col mineBoundObjectAtRow:i];
        [cell drawWithFrame:r inView:v];
    }
}
- (NSIndexSet *)selectedRowIndexes {
    return [[_selection copy] autorelease];
}
- (NSInteger)selectedRow {
    return _selection.count ? (NSInteger)_selection.firstIndex : -1;
}
- (NSInteger)numberOfSelectedRows {
    return _selection.count;
}
- (BOOL)isRowSelected:(NSInteger)i {
    return i >= 0 && [_selection containsIndex:i];
}
- (void)mineSetRows:(NSIndexSet *)rows columns:(NSIndexSet *)columns order:(NSArray *)order {
    BOOL rowChange=![rows isEqualToIndexSet:_selection],columnChange=![columns isEqualToIndexSet:_columnSelection];
    NSInteger last=order.count ? [order.lastObject integerValue] : -1;
    BOOL lastChange=self.selectedColumn!=last;
    if(!rowChange&&!columnChange){
        if(lastChange)[self willChangeValueForKey:@"selectedColumn"];
        [_columnOrder setArray:order];
        if(lastChange)[self didChangeValueForKey:@"selectedColumn"];
        return;
    }
    /* Hold the requested state before calling observers/delegates. A callback
     * may itself change selection and release the current ivar collections. */
    NSMutableIndexSet *heldRows=[rows mutableCopy],*heldColumns=[columns mutableCopy];
    NSArray *heldOrder=[order copy];
    @try {
        NSNotification *changing=[NSNotification notificationWithName:NSTableViewSelectionIsChangingNotification object:self];
        [NSNotificationCenter.defaultCenter postNotification:changing];
        if([_tableDelegate respondsToSelector:@selector(tableViewSelectionIsChanging:)])[_tableDelegate tableViewSelectionIsChanging:changing];
        if(rowChange)[self willChangeValueForKey:@"selectedRowIndexes"];
        if(columnChange){[self willChangeValueForKey:@"selectedColumnIndexes"];[self willChangeValueForKey:@"numberOfSelectedColumns"];}
        if(lastChange)[self willChangeValueForKey:@"selectedColumn"];
        [_selection release];_selection=[heldRows retain];[_columnSelection release];_columnSelection=[heldColumns retain];
        [_columnOrder setArray:heldOrder];
        for(NSNumber *key in _rows){MineTableRow *row=_rows[key];row.view.selected=[_selection containsIndex:key.unsignedIntegerValue];}
        if(rowChange)[self didChangeValueForKey:@"selectedRowIndexes"];
        if(columnChange){[self didChangeValueForKey:@"numberOfSelectedColumns"];[self didChangeValueForKey:@"selectedColumnIndexes"];}
        if(lastChange)[self didChangeValueForKey:@"selectedColumn"];
        [_headerView setNeedsDisplay:YES];self.needsDisplay=YES;
        NSNotification *note=[NSNotification notificationWithName:NSTableViewSelectionDidChangeNotification object:self];
        [NSNotificationCenter.defaultCenter postNotification:note];
        if([_tableDelegate respondsToSelector:@selector(tableViewSelectionDidChange:)])[_tableDelegate tableViewSelectionDidChange:note];
    } @finally {[heldRows release];[heldColumns release];[heldOrder release];}
}
- (void)mineSelect:(NSIndexSet *)next {
    _selectingColumns=NO;
    [self mineSetRows:next columns:[NSIndexSet indexSet] order:@[]];
}
- (NSIndexSet *)selectedColumnIndexes {return [[_columnSelection copy]autorelease];}
- (NSInteger)numberOfSelectedColumns {return _columnSelection.count;}
- (NSInteger)selectedColumn {return _columnOrder.count ? [_columnOrder.lastObject integerValue] : -1;}
- (BOOL)isColumnSelected:(NSInteger)column {return column>=0&&[_columnSelection containsIndex:(NSUInteger)column];}
- (void)selectColumnIndexes:(NSIndexSet *)indexes byExtendingSelection:(BOOL)extend {
    if(indexes.count&&indexes.lastIndex>=_tableColumns.count)mineRaise(NSRangeException,@"Selected column indexes exceed table columns");
    NSMutableIndexSet *next=extend?[[_columnSelection mutableCopy]autorelease]:[NSMutableIndexSet indexSet];
    NSMutableArray *order=extend?[[_columnOrder mutableCopy]autorelease]:[NSMutableArray array];
    __block BOOL accepted=NO;
    [indexes enumerateIndexesUsingBlock:^(NSUInteger index,BOOL *stop){
        NSTableColumn *column=_tableColumns[index];
        if([_tableDelegate respondsToSelector:@selector(tableView:shouldSelectTableColumn:)]&&![_tableDelegate tableView:self shouldSelectTableColumn:column])return;
        accepted=YES;[next addIndex:index];NSNumber *entry=@(index);[order removeObject:entry];[order addObject:entry];
    }];
    if(indexes.count&&!accepted)return;
    _selectingColumns=YES;
    [self mineSetRows:[NSIndexSet indexSet] columns:next order:order];
    if(!extend&&order.count)_columnAnchor=self.selectedColumn;
}
- (void)deselectColumn:(NSInteger)column {
    if(![self isColumnSelected:column]||(!_allowsEmptySelection&&_columnSelection.count==1))return;
    NSMutableIndexSet *next=[[_columnSelection mutableCopy]autorelease];[next removeIndex:(NSUInteger)column];
    NSMutableArray *order=[[_columnOrder mutableCopy]autorelease];[order removeObject:@(column)];
    [self mineSetRows:_selection columns:next order:order];
}
- (BOOL)mineShouldSelectRow:(NSInteger)row {
    return ![_tableDelegate respondsToSelector:@selector(tableView:shouldSelectRow:)] ||
           [_tableDelegate tableView:self shouldSelectRow:row];
}
- (void)selectRowIndexes:(NSIndexSet *)rows byExtendingSelection:(BOOL)extend {
    NSMutableIndexSet *next = extend && _allowsMultipleSelection
                                  ? [[_selection mutableCopy] autorelease]
                                  : [NSMutableIndexSet indexSet];
    [rows enumerateIndexesUsingBlock:^(NSUInteger i, BOOL *stop) {
      if (i >= (NSUInteger)_count) {
          *stop = YES;
          return;
      }
      if ([self mineShouldSelectRow:i]) {
          [next addIndex:i];
          if (!_allowsMultipleSelection)
              *stop = YES;
      }
    }];
    if (!next.count && !_allowsEmptySelection && _selection.count)
        return;
    [self mineSelect:next];
}
- (void)deselectRow:(NSInteger)i {
    if (![self isRowSelected:i] || (!_allowsEmptySelection && _selection.count == 1))
        return;
    NSMutableIndexSet *s = [[_selection mutableCopy] autorelease];
    [s removeIndex:i];
    [self mineSelect:s];
}
- (void)selectAll:(id)sender {
    if (!_allowsMultipleSelection) return;
    if ([_tableDelegate respondsToSelector:@selector(selectionShouldChangeInTableView:)] &&
        ![_tableDelegate selectionShouldChangeInTableView:self]) return;
    if(_selectingColumns)[self selectColumnIndexes:[NSIndexSet indexSetWithIndexesInRange:NSMakeRange(0,_tableColumns.count)]byExtendingSelection:NO];
    else [self selectRowIndexes:[NSIndexSet indexSetWithIndexesInRange:NSMakeRange(0,_count)]byExtendingSelection:NO];
    [self setNeedsDisplay:YES];
}
- (void)deselectAll:(id)sender {
    if(_allowsEmptySelection){
        if(_selectingColumns)[self mineSetRows:[NSIndexSet indexSet] columns:[NSIndexSet indexSet] order:@[]];
        else [self mineSelect:[NSIndexSet indexSet]];
    }
}
- (NSImage *)indicatorImageInTableColumn:(NSTableColumn *)column {
    return [column mineIndicatorImage];
}
- (void)setIndicatorImage:(NSImage *)image inTableColumn:(NSTableColumn *)column {
    [column mineSetIndicatorImage:image];
}
- (NSTableColumn *)highlightedTableColumn {
    return _highlightedColumn.tableView==self ? _highlightedColumn : nil;
}
- (void)setHighlightedTableColumn:(NSTableColumn *)column {
    _highlightedColumn=column;
    [self.headerView setNeedsDisplay:YES];
}
- (void)mineHeaderSelectColumn:(NSTableColumn *)column event:(NSEvent *)event {
    if(!_allowsColumnSelection)return;
    if([_tableDelegate respondsToSelector:@selector(selectionShouldChangeInTableView:)]&&![_tableDelegate selectionShouldChangeInTableView:self])return;
    NSInteger index=[_tableColumns indexOfObjectIdenticalTo:column];if(index==NSNotFound)return;
    _clickedColumn=index;_clickedRow=-1;
    BOOL command=(event.modifierFlags&NSEventModifierFlagCommand)!=0,shift=(event.modifierFlags&NSEventModifierFlagShift)!=0;
    if(_allowsMultipleSelection&&command&&[self isColumnSelected:index])[self deselectColumn:index];
    else if(_allowsMultipleSelection&&shift&&_columnAnchor>=0){
        NSInteger first=index<_columnAnchor?index:_columnAnchor,last=index>_columnAnchor?index:_columnAnchor;
        NSInteger anchor=_columnAnchor;
        [self selectColumnIndexes:[NSIndexSet indexSetWithIndexesInRange:NSMakeRange(first,last-first+1)]byExtendingSelection:command];
        _columnAnchor=anchor;
    }else{[self selectColumnIndexes:[NSIndexSet indexSetWithIndex:index]byExtendingSelection:_allowsMultipleSelection&&command];_columnAnchor=index;}
}
- (void)mineHeaderClickedColumn:(NSTableColumn *)column {
    NSSortDescriptor *prototype=column.sortDescriptorPrototype;
    if(prototype){
        NSSortDescriptor *primary=_sortDescriptors.firstObject;
        BOOL sameKey=primary&&(primary.key==prototype.key||[primary.key isEqual:prototype.key]);
        NSSortDescriptor *first=sameKey?primary.reversedSortDescriptor:prototype;
        NSMutableArray *descriptors=[NSMutableArray arrayWithObject:first];
        for(NSSortDescriptor *descriptor in _sortDescriptors)
            if(!(descriptor.key==prototype.key||[descriptor.key isEqual:prototype.key]))[descriptors addObject:descriptor];
        self.sortDescriptors=descriptors;self.highlightedTableColumn=column;
    }
    id<NSTableViewDelegate> delegate=self.delegate;
    if([delegate respondsToSelector:@selector(tableView:didClickTableColumn:)])
        [delegate tableView:self didClickTableColumn:column];
}
- (NSInteger)clickedRow {
    return _clickedRow;
}
- (NSInteger)clickedColumn {
    return _clickedColumn;
}
- (BOOL)validateProposedFirstResponder:(NSResponder *)responder forEvent:(NSEvent *)event {
    if (event.type == NSEventTypeLeftMouseDown && event.window == self.window &&
        [responder isKindOfClass:NSTextField.class]) {
        NSInteger row = [self rowAtPoint:[self convertPoint:event.locationInWindow fromView:nil]];
        if (row >= 0 && (![self isRowSelected:row] ||
            (event.modifierFlags & (NSEventModifierFlagCommand | NSEventModifierFlagShift))))
            return NO;
    }
    return [super validateProposedFirstResponder:responder forEvent:event];
}
- (void)mouseDown:(NSEvent *)e {
    if([self mineHandleIgnoredMultiClick:e])return;
    NSPoint p = [self convertPoint:e.locationInWindow fromView:nil];
    _clickedRow = [self rowAtPoint:p];
    _clickedColumn = [self columnAtPoint:p];
    [self.window makeFirstResponder:self];
    if (_clickedRow < 0) {
        [self deselectAll:self];
        return;
    }
    BOOL cmd = (e.modifierFlags & NSEventModifierFlagCommand) != 0,
         shift = (e.modifierFlags & NSEventModifierFlagShift) != 0;
    if (_allowsMultipleSelection && cmd && [self isRowSelected:_clickedRow])
        [self deselectRow:_clickedRow];
    else if (_allowsMultipleSelection && shift && _anchor >= 0) {
        NSInteger lo = _anchor < _clickedRow ? _anchor : _clickedRow,
                  hi = _anchor > _clickedRow ? _anchor : _clickedRow;
        [self selectRowIndexes:[NSIndexSet indexSetWithIndexesInRange:NSMakeRange(lo, hi - lo + 1)]
            byExtendingSelection:cmd];
    } else {
        [self selectRowIndexes:[NSIndexSet indexSetWithIndex:_clickedRow] byExtendingSelection:cmd];
        _anchor = _clickedRow;
    }
    SEL action = e.clickCount > 1 ? _doubleAction : self.action;
    if (action)
        [self sendAction:action to:self.target];
}
- (void)keyDown:(NSEvent *)e {
    if ((e.keyCode == 125 || e.keyCode == 126) && _count) {
        [_typeSelectString release];_typeSelectString=nil;
        NSInteger i = self.selectedRow;
        if (i < 0)
            i = 0;
        else
            i += e.keyCode == 125 ? 1 : -1;
        i = i < 0 ? 0 : i >= _count ? _count - 1 : i;
        [self selectRowIndexes:[NSIndexSet indexSetWithIndex:i] byExtendingSelection:NO];
        [self scrollRowToVisible:i];
        return;
    }
    NSString *text=e.characters;
    BOOL printable=text.length!=0;
    for (NSUInteger i=0;i<text.length && printable;++i) {
        unichar c=[text characterAtIndex:i];
        printable=![NSCharacterSet.controlCharacterSet characterIsMember:c] && !(c>=0xf700 && c<=0xf8ff);
    }
    if (_allowsTypeSelect && _count && printable &&
        !(e.modifierFlags & (NSEventModifierFlagCommand|NSEventModifierFlagControl))) {
        BOOL continuing=_typeSelectString.length && e.timestamp>=_typeSelectTimestamp && e.timestamp-_typeSelectTimestamp<1;
        NSString *current=continuing ? _typeSelectString : @"";
        if ([self mineShouldTypeSelectForEvent:e search:current]) {
            BOOL repeated=current.length && [current caseInsensitiveCompare:text]==NSOrderedSame;
            NSString *search=continuing && !repeated ? [current stringByAppendingString:text] : text;
            search=[search copy];[_typeSelectString release];_typeSelectString=search;_typeSelectTimestamp=e.timestamp;
            NSInteger selected=self.selectedRow;
            NSInteger start=selected<0 ? 0 : continuing && !repeated ? selected : (selected+1)%_count;
            NSInteger match=[self mineTypeSelectMatchFromRow:start toRow:_count-1 search:search];
            if (match<0 && start) match=[self mineTypeSelectMatchFromRow:0 toRow:start-1 search:search];
            if (match>=0 && match<_count) {
                [self selectRowIndexes:[NSIndexSet indexSetWithIndex:match] byExtendingSelection:NO];
                if (self.selectedRow==match) [self scrollRowToVisible:match];
            }
            return;
        }
    }
    [super keyDown:e];
}
- (BOOL)mineShouldTypeSelectForEvent:(NSEvent *)event search:(NSString *)search {
    return ![_tableDelegate respondsToSelector:@selector(tableView:shouldTypeSelectForEvent:withCurrentSearchString:)] ||
        [_tableDelegate tableView:self shouldTypeSelectForEvent:event withCurrentSearchString:search];
}
- (NSString *)mineTypeSelectStringForColumn:(NSTableColumn *)column row:(NSInteger)row {
    return [_tableDelegate respondsToSelector:@selector(tableView:typeSelectStringForTableColumn:row:)]
        ? [_tableDelegate tableView:self typeSelectStringForTableColumn:column row:row]
        : [[self preparedCellAtColumn:[_tableColumns indexOfObjectIdenticalTo:column] row:row] stringValue];
}
- (NSCell *)preparedCellAtColumn:(NSInteger)index row:(NSInteger)row {
    if (index<0 || index>=(NSInteger)_tableColumns.count || row<0 || row>=_count) return nil;
    NSTableColumn *column=_tableColumns[index];
    NSCell *prototype=[_tableDelegate respondsToSelector:@selector(tableView:dataCellForTableColumn:row:)]
        ? [_tableDelegate tableView:self dataCellForTableColumn:column row:row] : column.dataCell;
    NSCell *cell=[[prototype copy] autorelease];
    cell.controlView=self;
    if ([_source respondsToSelector:@selector(tableView:objectValueForTableColumn:row:)])
        cell.objectValue=[_source tableView:self objectValueForTableColumn:column row:row];
    else if (!_source && [column mineHasValueBinding]) cell.objectValue=[column mineBoundObjectAtRow:row];
    if ([_tableDelegate respondsToSelector:@selector(tableView:willDisplayCell:forTableColumn:row:)])
        [_tableDelegate tableView:self willDisplayCell:cell forTableColumn:column row:row];
    return cell;
}
- (NSInteger)mineTypeSelectMatchFromRow:(NSInteger)start toRow:(NSInteger)end search:(NSString *)search {
    if ([_tableDelegate respondsToSelector:@selector(tableView:nextTypeSelectMatchFromRow:toRow:forString:)]) {
        NSInteger row=[_tableDelegate tableView:self nextTypeSelectMatchFromRow:start toRow:end forString:search];
        return row>=start && row<=end ? row : -1;
    }
    return [self mineDefaultTypeSelectMatchFromRow:start toRow:end search:search];
}
- (NSInteger)mineDefaultTypeSelectMatchFromRow:(NSInteger)start toRow:(NSInteger)end search:(NSString *)search {
    for (NSInteger row=start;row<=end;++row)
        for (NSTableColumn *column in _tableColumns) {
            if (column.hidden) continue;
            NSString *value=[self mineTypeSelectStringForColumn:column row:row];
            if (value && [value rangeOfString:search options:NSAnchoredSearch|NSCaseInsensitiveSearch].location!=NSNotFound)
                return row;
        }
    return -1;
}
- (void)dealloc {
    [_typeSelectString release];
    [_headerView mineSetTable:nil];
    [_headerView release];
    [_cornerView release];
    for (NSTableColumn *c in _tableColumns)
        [c mineSetTable:nil];
    [_tableColumns release];
    [_rowGeometry release];
    [_measuredHeights release];
    [_selection release];
    [_columnSelection release];[_columnOrder release];
    [_rows release];
    [_updatedSelection release];
    [_gridColor release];
    [_autosaveName release];
    [_registeredNibs release];[_archivedNibs release];[_sortDescriptors release];
    [_reuse release];
    [_backgroundColor release];
    [super dealloc];
}
@end
