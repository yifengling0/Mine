/* SPDX-License-Identifier: MIT -- independently authored read-only PDFKit slice. */
#pragma once
#import <AppKit/NSImage.h>
#import <AppKit/NSView.h>
#import <Foundation/Foundation.h>
typedef NSInteger PDFDisplayBox;
enum {
    kPDFDisplayBoxMediaBox = 0,
    kPDFDisplayBoxCropBox = 1,
    kPDFDisplayBoxBleedBox = 2,
    kPDFDisplayBoxTrimBox = 3,
    kPDFDisplayBoxArtBox = 4
};
@class PDFPage, PDFAnnotation, NSColor;
@interface PDFDocument : NSObject {
  @private
    id _backing;
    NSMutableDictionary *_pages;
    NSURL *_documentURL;
}
- (instancetype)initWithData:(NSData *)data;
- (instancetype)initWithURL:(NSURL *)url;
@property(nonatomic, readonly) NSURL *documentURL;
@property(readonly) NSUInteger pageCount;
@property(readonly) Class pageClass;
@property(nonatomic, readonly, copy) NSString *string;
- (PDFPage *)pageAtIndex:(NSUInteger)index;
- (NSUInteger)indexForPage:(PDFPage *)page;
- (NSData *)dataRepresentation;
@end
@interface PDFPage : NSObject {
  @package
    id _backing;
    PDFDocument *_document;
    NSUInteger _index;
    double _boxes[5][4];
    NSInteger _rotation;
    NSMutableArray<PDFAnnotation *> *_annotations;
}
@property(readonly) PDFDocument *document;
@property(readonly) NSInteger rotation;
@property(nonatomic, readonly, copy) NSString *string;
@property(nonatomic, readonly) NSUInteger numberOfCharacters;
- (NSRect)boundsForBox:(PDFDisplayBox)box;
- (NSImage *)thumbnailOfSize:(NSSize)size forBox:(PDFDisplayBox)box;
@property(readonly, copy) NSArray<PDFAnnotation *> *annotations;
- (void)addAnnotation:(PDFAnnotation *)annotation;
- (void)removeAnnotation:(PDFAnnotation *)annotation;
@end

@interface PDFAnnotation : NSObject
- (instancetype)initWithBounds:(NSRect)bounds forType:(NSString *)type withProperties:(NSDictionary *)properties;
@property(nonatomic) NSRect bounds;
@property(nonatomic, copy) NSString *type, *contents, *userName;
@property(nonatomic, retain) NSColor *color, *interiorColor;
@property(nonatomic) BOOL shouldDisplay, shouldPrint;
@property(nonatomic, readonly, assign) PDFPage *page;
- (id)valueForAnnotationKey:(NSString *)key;
- (BOOL)setValue:(id)value forAnnotationKey:(NSString *)key;
- (void)removeValueForAnnotationKey:(NSString *)key;
@end

@interface PDFView : NSView
@property(nonatomic, retain) PDFDocument *document;
@property(nonatomic, readonly) PDFPage *currentPage;
@property(nonatomic) CGFloat scaleFactor, minScaleFactor, maxScaleFactor;
@property(nonatomic) BOOL autoScales;
@property(nonatomic) PDFDisplayBox displayBox;
@property(nonatomic, retain) NSColor *backgroundColor;
- (void)goToPage:(PDFPage *)page;
- (BOOL)canGoToNextPage;
- (BOOL)canGoToPreviousPage;
- (void)goToNextPage:(id)sender;
- (void)goToPreviousPage:(id)sender;
- (void)goToFirstPage:(id)sender;
- (void)goToLastPage:(id)sender;
- (void)zoomIn:(id)sender;
- (void)zoomOut:(id)sender;
@end
