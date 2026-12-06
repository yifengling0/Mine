/* SPDX-License-Identifier: MIT */
#pragma once
#import <AppKit/NSWindow.h>
@class NSPrintPanel;
typedef NSUInteger NSPaperOrientation, NSPrintingPaginationMode;
enum { NSPaperOrientationPortrait, NSPaperOrientationLandscape };
enum { NSAutoPagination, NSFitPagination, NSClipPagination };
typedef NSString *NSPrintJobDispositionValue;
FOUNDATION_EXPORT NSPrintJobDispositionValue const NSPrintSpoolJob, NSPrintPreviewJob, NSPrintSaveJob, NSPrintCancelJob;
FOUNDATION_EXPORT NSString *const NSPrintCopies, *const NSPrintFirstPage, *const NSPrintLastPage, *const NSPrintAllPages,
    *const NSPrintPaperName, *const NSPrintPaperSize, *const NSPrintOrientation, *const NSPrintJobDisposition,
    *const NSPrintTopMargin, *const NSPrintBottomMargin, *const NSPrintLeftMargin, *const NSPrintRightMargin,
    *const NSPrintHorizontalPagination, *const NSPrintVerticalPagination, *const NSPrintHorizontallyCentered,
    *const NSPrintVerticallyCentered, *const NSPrintScalingFactor, *const NSPrintSavePath;
FOUNDATION_EXPORT NSString *const NSPrintJobSavingURL, *const NSPrintOperationExistsException;

@interface NSPrintInfo : NSObject <NSCopying, NSCoding>
+ (NSPrintInfo *)sharedPrintInfo;
+ (void)setSharedPrintInfo:(NSPrintInfo *)info;
- (instancetype)initWithDictionary:(NSDictionary *)attributes;
- (NSMutableDictionary *)dictionary;
@property(readonly) NSMutableDictionary *printSettings;
- (void *)PMPrintSession;
- (void *)PMPageFormat;
- (void *)PMPrintSettings;
- (void)updateFromPMPageFormat;
- (void)updateFromPMPrintSettings;
@property(copy) NSString *paperName;
@property NSSize paperSize;
@property NSPaperOrientation orientation;
@property CGFloat topMargin, bottomMargin, leftMargin, rightMargin;
@property NSPrintingPaginationMode horizontalPagination, verticalPagination;
@property(getter=isHorizontallyCentered) BOOL horizontallyCentered;
@property(getter=isVerticallyCentered) BOOL verticallyCentered;
@property CGFloat scalingFactor;
@property(copy) NSPrintJobDispositionValue jobDisposition;
@property(readonly) NSRect imageablePageBounds;
- (void)setUpPrintOperationDefaultValues;
@end

@interface NSPrintOperation : NSObject
+ (NSPrintOperation *)printOperationWithView:(NSView *)view;
+ (NSPrintOperation *)printOperationWithView:(NSView *)view printInfo:(NSPrintInfo *)info;
+ (NSPrintOperation *)PDFOperationWithView:(NSView *)view insideRect:(NSRect)rect toData:(NSMutableData *)data;
+ (NSPrintOperation *)PDFOperationWithView:(NSView *)view insideRect:(NSRect)rect toData:(NSMutableData *)data
                                 printInfo:(NSPrintInfo *)info;
+ (NSPrintOperation *)PDFOperationWithView:(NSView *)view insideRect:(NSRect)rect toPath:(NSString *)path
                                 printInfo:(NSPrintInfo *)info;
+ (NSPrintOperation *)currentOperation;
+ (void)setCurrentOperation:(NSPrintOperation *)operation;
@property(readonly, retain) NSView *view;
@property(retain) NSPrintInfo *printInfo;
@property(copy) NSString *jobTitle;
@property BOOL showsPrintPanel, showsProgressPanel, canSpawnSeparateThread;
@property(readonly) NSInteger currentPage;
- (BOOL)runOperation;
- (void)runOperationModalForWindow:(NSWindow *)window delegate:(id)delegate
                      didRunSelector:(SEL)selector contextInfo:(void *)context;
@end

@interface NSView (NSPrinting)
- (NSData *)dataWithPDFInsideRect:(NSRect)rect;
- (void)print:(id)sender;
@end
