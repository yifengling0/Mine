/* SPDX-License-Identifier: MIT */
#pragma once
#import <AppKit/NSView.h>
#import <AppKit/NSEvent.h>
@class NSFont, NSFormatter;
typedef NSInteger NSTextAlignment, NSLineBreakMode;
typedef NSUInteger NSImageScaling;
enum { NSImageScaleProportionallyDown, NSImageScaleAxesIndependently, NSImageScaleNone,
       NSImageScaleProportionallyUpOrDown };
typedef NSUInteger NSControlSize;
enum {
    NSControlSizeRegular=0, NSControlSizeSmall=1, NSControlSizeMini=2, NSControlSizeLarge=3,
    NSRegularControlSize=NSControlSizeRegular, NSSmallControlSize=NSControlSizeSmall,
    NSMiniControlSize=NSControlSizeMini, NSLargeControlSize=NSControlSizeLarge
};
typedef NSUInteger NSCellStyleMask;
enum { NSNoCellMask=0,NSContentsCellMask=1,NSPushInCellMask=2,NSChangeGrayCellMask=4,NSChangeBackgroundCellMask=8 };
typedef NSInteger NSControlStateValue;
enum { NSControlStateValueMixed = -1, NSControlStateValueOff = 0, NSControlStateValueOn = 1 };
@interface NSCell : NSObject <NSCopying>
@property(nonatomic) NSTextAlignment alignment;
@property(nonatomic, retain) NSFont *font;
@property(nonatomic, retain) NSFormatter *formatter;
@property(nonatomic) NSControlSize controlSize;
@property(nonatomic) NSUserInterfaceLayoutDirection userInterfaceLayoutDirection;
- (instancetype)initTextCell:(NSString *)string;
- (instancetype)initImageCell:(id)image;
@property(copy) id objectValue;
@property(retain) id image;
@property(copy) NSString *stringValue;
@property(copy) NSString *title;
@property NSInteger integerValue, state, tag;
@property int intValue;
@property double doubleValue;
@property float floatValue;
- (void)takeDoubleValueFrom:(id)sender;
- (void)takeFloatValueFrom:(id)sender;
- (void)takeIntValueFrom:(id)sender;
- (void)takeIntegerValueFrom:(id)sender;
- (void)takeObjectValueFrom:(id)sender;
- (void)takeStringValueFrom:(id)sender;
@property(getter=isEnabled) BOOL enabled;
@property(getter=isEditable) BOOL editable;
@property(nonatomic, getter=isScrollable) BOOL scrollable;
@property(getter=isHighlighted) BOOL highlighted;
@property(getter=isBezeled) BOOL bezeled;
@property(nonatomic,getter=isBordered) BOOL bordered;
@property(getter=isContinuous) BOOL continuous;
@property(nonatomic) BOOL sendsActionOnEndEditing;
@property BOOL refusesFirstResponder;
@property BOOL truncatesLastVisibleLine;
@property BOOL importsGraphics;
@property BOOL allowsUndo;
@property BOOL allowsMixedState;
@property BOOL showsFirstResponder;
@property NSLineBreakMode lineBreakMode;
@property BOOL wraps;
@property BOOL usesSingleLineMode;
@property BOOL allowsEditingTextAttributes;
@property(getter=isSelectable) BOOL selectable;
@property(copy) NSAttributedString *attributedStringValue;
@property NSInteger baseWritingDirection;
@property NSInteger focusRingType;
@property NSInteger backgroundStyle;
@property(readonly) NSInteger interiorBackgroundStyle;
@property NSUInteger controlTint;
@property(readonly) NSInteger nextState;
@property(retain) id representedObject;
- (NSInteger)sendActionOn:(NSEventMask)mask;
@property(assign) NSView *controlView;
@property(readonly) NSSize cellSize;
- (NSSize)cellSizeForBounds:(NSRect)bounds;
- (NSRect)drawingRectForBounds:(NSRect)bounds;
- (NSRect)titleRectForBounds:(NSRect)bounds;
- (NSRect)imageRectForBounds:(NSRect)bounds;
- (void)drawWithFrame:(NSRect)frame inView:(NSView *)view;
- (void)drawInteriorWithFrame:(NSRect)frame inView:(NSView *)view;
- (BOOL)startTrackingAt:(NSPoint)point inView:(NSView *)view;
- (BOOL)continueTracking:(NSPoint)last at:(NSPoint)current inView:(NSView *)view;
- (void)stopTracking:(NSPoint)last at:(NSPoint)current inView:(NSView *)view mouseIsUp:(BOOL)up;
- (BOOL)trackMouse:(NSEvent *)event inRect:(NSRect)rect ofView:(NSView *)view untilMouseUp:(BOOL)untilMouseUp;
@end
@interface NSCell (MineNibCell)
- (instancetype)initWithCoder:(NSCoder *)coder;
@end
@interface NSActionCell : NSCell
@property(assign) id target;
@property SEL action;
@end
@interface NSControl : NSView
@property BOOL ignoresMultiClick;
@property BOOL refusesFirstResponder;
@property BOOL truncatesLastVisibleLine;
@property NSLineBreakMode lineBreakMode;
@property BOOL usesSingleLineMode;
@property(copy) NSAttributedString *attributedStringValue;
@property NSInteger baseWritingDirection;
@property(nonatomic) NSTextAlignment alignment;
+ (Class)cellClass;
+ (void)setCellClass:(Class)cellClass;
@property(retain) NSCell *cell;
@property(readonly) NSCell *selectedCell;
@property(readonly) NSInteger selectedTag;
- (void)selectCell:(NSCell *)cell;
@property(nonatomic, retain) NSFont *font;
@property(nonatomic) NSControlSize controlSize;
@property(assign) id target;
@property SEL action;
@property(getter=isEnabled) BOOL enabled;
@property(getter=isContinuous) BOOL continuous;
- (BOOL)continuous;
@property NSInteger tag, integerValue;
@property int intValue;
@property double doubleValue;
@property float floatValue;
@property(copy) id objectValue;
@property(copy) NSString *stringValue;
- (void)takeDoubleValueFrom:(id)sender;
- (void)takeFloatValueFrom:(id)sender;
- (void)takeIntValueFrom:(id)sender;
- (void)takeIntegerValueFrom:(id)sender;
- (void)takeObjectValueFrom:(id)sender;
- (void)takeStringValueFrom:(id)sender;
- (BOOL)sendAction:(SEL)action to:(id)target;
- (NSInteger)sendActionOn:(NSEventMask)mask;
- (void)performClick:(id)sender;
- (void)sizeToFit;
- (void)setNeedsDisplay;
- (void)drawCell:(NSCell *)cell;
- (void)drawCellInside:(NSCell *)cell;
- (void)updateCell:(NSCell *)cell;
- (void)updateCellInside:(NSCell *)cell;
@end
