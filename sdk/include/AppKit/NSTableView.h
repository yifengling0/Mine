/* SPDX-License-Identifier: MIT */
#pragma once
#import <AppKit/NSControl.h>
#import <AppKit/NSTextField.h>
#import <AppKit/NSDragging.h>
@class NSTableView, NSTableColumn, NSTableHeaderView, NSTableRowView, NSImageView, NSNib, NSSortDescriptor;
typedef NSInteger NSBackgroundStyle;
typedef NSInteger NSTableViewSelectionHighlightStyle;
typedef NSInteger NSTableViewStyle;
typedef NS_OPTIONS(NSUInteger, NSTableViewGridLineStyle) {
    NSTableViewGridNone = 0,
    NSTableViewSolidVerticalGridLineMask = 1 << 0,
    NSTableViewSolidHorizontalGridLineMask = 1 << 1,
    NSTableViewDashedHorizontalGridLineMask = 1 << 3
};
typedef NS_OPTIONS(NSUInteger, NSTableViewAnimationOptions) {
    NSTableViewAnimationEffectNone = 0,
    NSTableViewAnimationEffectFade = 1 << 0,
    NSTableViewAnimationEffectGap = 1 << 1,
    NSTableViewAnimationSlideUp = 1 << 4,
    NSTableViewAnimationSlideDown = 1 << 5,
    NSTableViewAnimationSlideLeft = 1 << 6,
    NSTableViewAnimationSlideRight = 1 << 7
};
typedef NSUInteger NSTableColumnResizingOptions;
enum { NSTableColumnNoResizing = 0, NSTableColumnAutoresizingMask = 1 << 0,
       NSTableColumnUserResizingMask = 1 << 1 };
typedef NSUInteger NSTableViewColumnAutoresizingStyle;
enum { NSTableViewNoColumnAutoresizing, NSTableViewUniformColumnAutoresizingStyle,
       NSTableViewSequentialColumnAutoresizingStyle, NSTableViewReverseSequentialColumnAutoresizingStyle,
       NSTableViewLastColumnOnlyAutoresizingStyle, NSTableViewFirstColumnOnlyAutoresizingStyle };
enum { NSTableViewStyleAutomatic, NSTableViewStyleFullWidth, NSTableViewStyleInset,
       NSTableViewStyleSourceList, NSTableViewStylePlain };
typedef NSInteger NSTableViewDraggingDestinationFeedbackStyle, NSTableViewDropOperation;
enum { NSTableViewDraggingDestinationFeedbackStyleNone=-1, NSTableViewDraggingDestinationFeedbackStyleRegular=0,
       NSTableViewDraggingDestinationFeedbackStyleSourceList=1, NSTableViewDraggingDestinationFeedbackStyleGap=2 };
enum { NSTableViewDropOn, NSTableViewDropAbove };
enum { NSTableViewSelectionHighlightStyleNone=-1, NSTableViewSelectionHighlightStyleRegular=0,
       NSTableViewSelectionHighlightStyleSourceList=1 };
enum {
    NSBackgroundStyleNormal = 0,
    NSBackgroundStyleEmphasized = 1,
    NSBackgroundStyleRaised = 2,
    NSBackgroundStyleLowered = 3
};
FOUNDATION_EXPORT NSNotificationName const NSTableViewSelectionDidChangeNotification;
FOUNDATION_EXPORT NSNotificationName const NSTableViewSelectionIsChangingNotification;
FOUNDATION_EXPORT NSNotificationName const NSTableViewColumnDidMoveNotification, NSTableViewColumnDidResizeNotification;
@protocol NSTableViewDataSource <NSObject>
@optional
- (NSDragOperation)tableView:(NSTableView *)table validateDrop:(id<NSDraggingInfo>)info
                 proposedRow:(NSInteger)row proposedDropOperation:(NSTableViewDropOperation)operation;
- (BOOL)tableView:(NSTableView *)table acceptDrop:(id<NSDraggingInfo>)info
              row:(NSInteger)row dropOperation:(NSTableViewDropOperation)operation;
- (NSInteger)numberOfRowsInTableView:(NSTableView *)table;
- (void)tableView:(NSTableView *)table sortDescriptorsDidChange:(NSArray<NSSortDescriptor *> *)oldDescriptors;
- (id)tableView:(NSTableView *)table
    objectValueForTableColumn:(NSTableColumn *)column
                          row:(NSInteger)row;
@end
@protocol NSTableViewDelegate <NSObject>
@optional
- (NSView *)tableView:(NSTableView *)table
    viewForTableColumn:(NSTableColumn *)column
                   row:(NSInteger)row;
- (NSTableRowView *)tableView:(NSTableView *)table rowViewForRow:(NSInteger)row;
- (CGFloat)tableView:(NSTableView *)table heightOfRow:(NSInteger)row;
- (BOOL)tableView:(NSTableView *)table isGroupRow:(NSInteger)row;
- (BOOL)tableView:(NSTableView *)table shouldSelectRow:(NSInteger)row;
- (BOOL)tableView:(NSTableView *)table shouldSelectTableColumn:(NSTableColumn *)column;
- (BOOL)selectionShouldChangeInTableView:(NSTableView *)table;
- (BOOL)tableView:(NSTableView *)table shouldTypeSelectForEvent:(NSEvent *)event
 withCurrentSearchString:(NSString *)search;
- (NSString *)tableView:(NSTableView *)table typeSelectStringForTableColumn:(NSTableColumn *)column row:(NSInteger)row;
- (NSInteger)tableView:(NSTableView *)table nextTypeSelectMatchFromRow:(NSInteger)start
                 toRow:(NSInteger)end forString:(NSString *)search;
- (NSCell *)tableView:(NSTableView *)table dataCellForTableColumn:(NSTableColumn *)column row:(NSInteger)row;
- (void)tableView:(NSTableView *)table willDisplayCell:(NSCell *)cell forTableColumn:(NSTableColumn *)column row:(NSInteger)row;
- (void)tableViewSelectionIsChanging:(NSNotification *)notification;
- (void)tableViewSelectionDidChange:(NSNotification *)notification;
- (void)tableView:(NSTableView *)table didClickTableColumn:(NSTableColumn *)column;
- (void)tableViewColumnDidMove:(NSNotification *)notification;
- (void)tableViewColumnDidResize:(NSNotification *)notification;
@end
@interface NSTableColumn : NSObject
- (instancetype)initWithCoder:(NSCoder *)coder;
- (instancetype)initWithIdentifier:(id)identifier;
@property(nonatomic, copy) id identifier;
@property(nonatomic, copy) NSString *title;
@property(nonatomic) CGFloat width, minWidth, maxWidth;
@property(nonatomic) NSTableColumnResizingOptions resizingMask;
@property(nonatomic, getter=isHidden) BOOL hidden;
@property(nonatomic, getter=isEditable) BOOL editable;
@property(nonatomic, retain) NSCell *headerCell, *dataCell;
@property(nonatomic, copy) NSSortDescriptor *sortDescriptorPrototype;
@property(readonly, assign) NSTableView *tableView;
@end
@interface NSTableHeaderView : NSView
@property(readonly, assign) NSTableView *tableView;
@property(readonly) NSInteger draggedColumn, resizedColumn;
@property(readonly) CGFloat draggedDistance;
- (NSRect)headerRectOfColumn:(NSInteger)column;
- (NSInteger)columnAtPoint:(NSPoint)point;
@end
@interface NSTableRowView : NSView
@property(readonly) NSInteger numberOfColumns;
- (NSView *)viewAtColumn:(NSInteger)column;
@property(nonatomic, getter=isSelected) BOOL selected;
@property(nonatomic, retain) NSColor *backgroundColor;
@property(nonatomic) NSBackgroundStyle interiorBackgroundStyle;
@property(nonatomic) NSTableViewSelectionHighlightStyle selectionHighlightStyle;
@property(nonatomic, getter=isGroupRowStyle) BOOL groupRowStyle;
- (void)drawBackgroundInRect:(NSRect)dirty;
- (void)drawSelectionInRect:(NSRect)dirty;
- (void)drawSeparatorInRect:(NSRect)dirty;
- (void)drawDraggingDestinationFeedbackInRect:(NSRect)dirty;
@end
@interface NSTableCellView : NSView
@property(retain) id objectValue;
@property(retain) NSTextField *textField;
@property(retain) NSImageView *imageView;
@property(nonatomic) NSBackgroundStyle backgroundStyle;
@end
@interface NSTableView : NSControl
@property(nonatomic) NSTableViewDraggingDestinationFeedbackStyle draggingDestinationFeedbackStyle;
- (void)setDropRow:(NSInteger)row dropOperation:(NSTableViewDropOperation)operation;
- (instancetype)initWithCoder:(NSCoder *)coder;
@property(nonatomic) NSTableViewStyle style;
@property(nonatomic, readonly) NSTableViewStyle effectiveStyle;
@property(nonatomic, copy) NSString *autosaveName;
@property(nonatomic, assign) id<NSTableViewDataSource> dataSource;
@property(nonatomic, assign) id<NSTableViewDelegate> delegate;
@property(nonatomic, copy) NSArray<NSSortDescriptor *> *sortDescriptors;
@property(nonatomic) CGFloat rowHeight;
@property(nonatomic) BOOL usesAutomaticRowHeights;
@property(nonatomic) BOOL allowsExpansionToolTips;
@property(nonatomic) BOOL allowsTypeSelect;
@property(nonatomic) NSSize intercellSpacing;
@property(nonatomic) NSTableViewColumnAutoresizingStyle columnAutoresizingStyle;
@property(nonatomic, retain) NSColor *backgroundColor;
@property(nonatomic, retain) NSColor *gridColor;
@property(nonatomic) NSTableViewGridLineStyle gridStyleMask;
@property(nonatomic) NSTableViewSelectionHighlightStyle selectionHighlightStyle;
@property(nonatomic, retain) NSTableHeaderView *headerView;
@property(nonatomic, retain) NSView *cornerView;
@property(nonatomic) BOOL allowsMultipleSelection, allowsEmptySelection, allowsColumnSelection,
    allowsColumnReordering, allowsColumnResizing,
    usesAlternatingRowBackgroundColors;
@property(nonatomic) SEL doubleAction;
@property(nonatomic, assign) NSTableColumn *highlightedTableColumn;
- (NSImage *)indicatorImageInTableColumn:(NSTableColumn *)column;
- (void)setIndicatorImage:(NSImage *)image inTableColumn:(NSTableColumn *)column;
@property(readonly, copy) NSArray<NSTableColumn *> *tableColumns;
@property(readonly) NSInteger numberOfColumns, numberOfRows, selectedRow, numberOfSelectedRows,
    clickedRow, clickedColumn;
@property(readonly, copy) NSIndexSet *selectedRowIndexes;
@property(readonly) NSInteger selectedColumn, numberOfSelectedColumns;
@property(readonly, copy) NSIndexSet *selectedColumnIndexes;
- (void)addTableColumn:(NSTableColumn *)column;
- (void)removeTableColumn:(NSTableColumn *)column;
- (void)moveColumn:(NSInteger)source toColumn:(NSInteger)destination;
- (NSTableColumn *)tableColumnWithIdentifier:(id)identifier;
- (NSInteger)columnWithIdentifier:(id)identifier;
- (void)sizeLastColumnToFit;
- (void)reloadData;
- (void)reloadDataForRowIndexes:(NSIndexSet *)rows columnIndexes:(NSIndexSet *)columns;
- (void)noteNumberOfRowsChanged;
- (void)noteHeightOfRowsWithIndexesChanged:(NSIndexSet *)rows;
- (void)beginUpdates;
- (void)endUpdates;
- (void)insertRowsAtIndexes:(NSIndexSet *)indexes withAnimation:(NSTableViewAnimationOptions)options;
- (void)removeRowsAtIndexes:(NSIndexSet *)indexes withAnimation:(NSTableViewAnimationOptions)options;
- (void)moveRowAtIndex:(NSInteger)oldIndex toIndex:(NSInteger)newIndex;
- (void)setDraggingSourceOperationMask:(NSDragOperation)mask forLocal:(BOOL)local;
- (NSRect)rectOfRow:(NSInteger)row;
- (NSRect)rectOfColumn:(NSInteger)column;
- (NSRect)frameOfCellAtColumn:(NSInteger)column row:(NSInteger)row;
- (NSInteger)rowAtPoint:(NSPoint)p;
- (NSInteger)columnAtPoint:(NSPoint)p;
- (NSRange)rowsInRect:(NSRect)rect;
- (void)scrollRowToVisible:(NSInteger)row;
- (void)scrollColumnToVisible:(NSInteger)column;
- (NSCell *)preparedCellAtColumn:(NSInteger)column row:(NSInteger)row;
- (BOOL)isRowSelected:(NSInteger)row;
- (void)selectRowIndexes:(NSIndexSet *)indexes byExtendingSelection:(BOOL)extend;
- (void)deselectRow:(NSInteger)row;
- (BOOL)isColumnSelected:(NSInteger)column;
- (void)selectColumnIndexes:(NSIndexSet *)indexes byExtendingSelection:(BOOL)extend;
- (void)deselectColumn:(NSInteger)column;
- (void)selectAll:(id)sender;
- (void)deselectAll:(id)sender;
- (NSView *)viewAtColumn:(NSInteger)column row:(NSInteger)row makeIfNecessary:(BOOL)make;
- (NSTableRowView *)rowViewAtRow:(NSInteger)row makeIfNecessary:(BOOL)make;
- (void)enumerateAvailableRowViewsUsingBlock:(void (^)(NSTableRowView *rowView, NSInteger row))handler;
- (NSView *)makeViewWithIdentifier:(NSString *)identifier owner:(id)owner;
- (void)registerNib:(NSNib *)nib forIdentifier:(NSUserInterfaceItemIdentifier)identifier;
@property(readonly,copy) NSDictionary<NSUserInterfaceItemIdentifier,NSNib *> *registeredNibsByIdentifier;
@end
