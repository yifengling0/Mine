/* SPDX-License-Identifier: MIT */
#pragma once
#import <AppKit/NSControl.h>
typedef NSUInteger NSMatrixMode;
enum { NSRadioModeMatrix, NSHighlightModeMatrix, NSListModeMatrix, NSTrackModeMatrix };
@interface NSMatrix : NSControl
- (instancetype)initWithCoder:(NSCoder *)coder;
- (instancetype)initWithFrame:(NSRect)frame
                         mode:(NSMatrixMode)mode
                    prototype:(NSCell *)prototype
                 numberOfRows:(NSInteger)rows
              numberOfColumns:(NSInteger)columns;
- (instancetype)initWithFrame:(NSRect)frame
                         mode:(NSMatrixMode)mode
                    cellClass:(Class)cls
                 numberOfRows:(NSInteger)rows
              numberOfColumns:(NSInteger)columns;
@property(nonatomic) NSMatrixMode mode;
@property(nonatomic) BOOL allowsEmptySelection;
@property(nonatomic) NSSize cellSize, intercellSpacing;
@property(nonatomic, retain) NSCell *prototype;
@property(nonatomic) Class cellClass;
@property(readonly) NSInteger numberOfRows, numberOfColumns, selectedRow, selectedColumn;
@property(readonly, copy) NSArray<NSCell *> *cells, *selectedCells;
@property(readonly) NSCell *selectedCell;
@property(nonatomic, assign) NSCell *keyCell;
- (void)getNumberOfRows:(NSInteger *)rows columns:(NSInteger *)cols;
- (BOOL)getRow:(NSInteger *)row column:(NSInteger *)col ofCell:(NSCell *)cell;
- (BOOL)getRow:(NSInteger *)row column:(NSInteger *)col forPoint:(NSPoint)p;
- (NSRect)cellFrameAtRow:(NSInteger)row column:(NSInteger)col;
- (NSCell *)cellAtRow:(NSInteger)row column:(NSInteger)col;
- (void)putCell:(NSCell *)cell atRow:(NSInteger)row column:(NSInteger)col;
- (NSCell *)cellWithTag:(NSInteger)tag;
- (void)setToolTip:(NSString *)toolTip forCell:(NSCell *)cell;
- (NSString *)toolTipForCell:(NSCell *)cell;
- (void)selectCell:(NSCell *)cell;
- (void)selectCellAtRow:(NSInteger)row column:(NSInteger)col;
- (BOOL)selectCellWithTag:(NSInteger)tag;
- (void)deselectSelectedCell;
- (void)deselectAllCells;
- (void)setState:(NSInteger)value atRow:(NSInteger)row column:(NSInteger)col;
- (void)insertRow:(NSInteger)i;
- (void)addRow;
- (void)addRowWithCells:(NSArray<NSCell *> *)cells;
- (void)removeRow:(NSInteger)i;
- (void)insertColumn:(NSInteger)i;
- (void)addColumn;
- (void)removeColumn:(NSInteger)i;
- (void)renewRows:(NSInteger)rows columns:(NSInteger)cols;
- (void)sizeToCells;
@end
