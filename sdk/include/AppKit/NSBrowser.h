/* SPDX-License-Identifier: MIT */
#pragma once
#import <AppKit/NSMatrix.h>
@class NSBrowser;
@class NSColor;
typedef NS_ENUM(NSUInteger, NSBrowserColumnResizingType) {
    NSBrowserNoColumnResizing = 0,
    NSBrowserAutoColumnResizing = 1,
    NSBrowserUserColumnResizing = 2
};
@protocol NSBrowserDelegate <NSObject>
@optional
- (NSInteger)browser:(NSBrowser *)browser numberOfRowsInColumn:(NSInteger)column;
- (void)browser:(NSBrowser *)browser willDisplayCell:(id)cell atRow:(NSInteger)row column:(NSInteger)column;
- (void)browser:(NSBrowser *)browser createRowsForColumn:(NSInteger)column inMatrix:(NSMatrix *)matrix;
- (NSString *)browser:(NSBrowser *)browser titleOfColumn:(NSInteger)column;
- (BOOL)browser:(NSBrowser *)browser selectRow:(NSInteger)row inColumn:(NSInteger)column;
- (BOOL)browser:(NSBrowser *)browser isColumnValid:(NSInteger)column;
- (void)browser:(NSBrowser *)browser didChangeLastColumn:(NSInteger)oldColumn toColumn:(NSInteger)newColumn;
- (id)rootItemForBrowser:(NSBrowser *)browser;
- (NSInteger)browser:(NSBrowser *)browser numberOfChildrenOfItem:(id)item;
- (id)browser:(NSBrowser *)browser child:(NSInteger)index ofItem:(id)item;
- (BOOL)browser:(NSBrowser *)browser isLeafItem:(id)item;
- (id)browser:(NSBrowser *)browser objectValueForItem:(id)item;
- (void)browserWillScroll:(NSBrowser *)browser;
- (void)browserDidScroll:(NSBrowser *)browser;
@end
@interface NSBrowserCell : NSCell
@property(nonatomic,getter=isLeaf) BOOL leaf;
@property(nonatomic,getter=isLoaded) BOOL loaded;
@property(nonatomic,retain) NSImage *alternateImage;
@property(nonatomic,retain) id representedObject;
@end
@interface NSBrowser : NSControl
@property(nonatomic,assign) id<NSBrowserDelegate> delegate;
@property(nonatomic,retain) NSCell *cellPrototype;
@property(nonatomic) Class matrixClass;
@property(nonatomic) SEL doubleAction;
@property(nonatomic,copy) NSString *pathSeparator;
@property(nonatomic,copy) NSString *columnsAutosaveName;
@property(nonatomic,retain) NSColor *backgroundColor;
@property(nonatomic) BOOL allowsMultipleSelection,allowsBranchSelection,allowsEmptySelection;
@property(nonatomic) BOOL hasHorizontalScroller,titled,separatesColumns,takesTitleFromPreviousColumn,allowsTypeSelect;
@property(nonatomic) BOOL sendsActionOnArrowKeys;
@property(nonatomic) BOOL allowsExpansionToolTips;
@property(nonatomic) BOOL prefersAllColumnUserResizing,autohidesScroller;
@property(nonatomic) NSBrowserColumnResizingType columnResizingType;
@property(nonatomic) CGFloat minColumnWidth,defaultColumnWidth,titleHeight,rowHeight;
@property(nonatomic) NSInteger maxVisibleColumns;
@property(readonly,getter=isLoaded) BOOL loaded;
@property(readonly) NSInteger lastColumn,selectedColumn,selectedRow,firstVisibleColumn,lastVisibleColumn,numberOfVisibleColumns;
@property(readonly) NSInteger clickedColumn,clickedRow;
@property(readonly) NSCell *selectedCell;
@property(readonly,copy) NSArray<NSCell *> *selectedCells;
@property(nonatomic,copy) NSIndexPath *selectionIndexPath;
@property(nonatomic,copy) NSArray<NSIndexPath *> *selectionIndexPaths;
- (void)setCellClass:(Class)cellClass;
- (void)loadColumnZero;
- (void)addColumn;
- (void)reloadColumn:(NSInteger)column;
- (void)setLastColumn:(NSInteger)column;
- (void)validateVisibleColumns;
- (NSMatrix *)matrixInColumn:(NSInteger)column;
- (id)loadedCellAtRow:(NSInteger)row column:(NSInteger)column;
- (id)itemAtRow:(NSInteger)row inColumn:(NSInteger)column;
- (id)itemAtIndexPath:(NSIndexPath *)path;
- (id)parentForItemsInColumn:(NSInteger)column;
- (BOOL)isLeafItem:(id)item;
- (NSIndexPath *)indexPathForColumn:(NSInteger)column;
- (NSInteger)selectedRowInColumn:(NSInteger)column;
- (NSCell *)selectedCellInColumn:(NSInteger)column;
- (void)selectRow:(NSInteger)row inColumn:(NSInteger)column;
- (void)selectRowIndexes:(NSIndexSet *)rows inColumn:(NSInteger)column;
- (NSIndexSet *)selectedRowIndexesInColumn:(NSInteger)column;
- (NSString *)path;
- (NSString *)pathToColumn:(NSInteger)column;
- (BOOL)setPath:(NSString *)path;
- (void)setTitle:(NSString *)title ofColumn:(NSInteger)column;
- (NSString *)titleOfColumn:(NSInteger)column;
- (NSRect)titleFrameOfColumn:(NSInteger)column;
- (NSRect)frameOfColumn:(NSInteger)column;
- (CGFloat)widthOfColumn:(NSInteger)column;
- (void)setWidth:(CGFloat)width ofColumn:(NSInteger)column;
- (void)scrollColumnToVisible:(NSInteger)column;
- (void)tile;
@end
