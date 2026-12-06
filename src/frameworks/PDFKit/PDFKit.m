/* SPDX-License-Identifier: MIT -- read-only PDFKit over Mine's isolated PDF helper. */
#import <PDFKit/PDFKit.h>
#import <AppKit/NSColor.h>
#import <AppKit/NSGraphics.h>
#include <math.h>
#import <mine/document_text.h>
#import <objc/runtime.h>
#include <stdlib.h>
#include <string.h>

// Existing Mine AppKit helper copies the premultiplied pixels into an NSImage.
@interface NSImage (MinePDFPixels)
+ (instancetype)mineImageWithPremultipliedPixels:(const uint32_t *)pixels
                                           width:(NSUInteger)width
                                          height:(NSUInteger)height;
@end
@interface MinePDFBacking : NSObject {
  @public
    int handle;
    NSData *bytes;
    struct mine_pdf_info first;
    NSMutableDictionary<NSNumber *, NSString *> *text;
}
- (instancetype)initWithData:(NSData *)data;
- (NSString *)textAtIndex:(int)index;
@end
@implementation MinePDFBacking
- (instancetype)initWithData:(NSData *)data {
    if (!(self = [super init]))
        return nil;
    handle = -1;
    if (![data isKindOfClass:NSData.class] || !data.length || data.length > MINE_PDF_MAX_BYTES) {
        [self release];
        return nil;
    }
    bytes = [data copy];
    handle = mine_pdf_open(bytes.bytes, bytes.length, &first);
    if (handle < 0 || first.pages <= 0) {
        [self release];
        return nil;
    }
    return self;
}
- (void)dealloc {
    if (handle >= 0)
        mine_pdf_close(handle);
    [bytes release];
    [text release];
    [super dealloc];
}
- (NSString *)textAtIndex:(int)index {
    @synchronized(self) {
        NSNumber *key = @(index);
        NSString *cached = text[key];
        if (!cached) {
            NSData *output = mine_pdf_read_text(handle, index, MINE_PDF_MAX_TEXT_BYTES);
            if (!output) return nil;
            cached = output.length ? [[[NSString alloc] initWithData:output encoding:NSUTF8StringEncoding] autorelease] : @"";
            if (cached) {
                if (!text) text = [NSMutableDictionary new];
                text[key] = cached;
            }
        }
        return cached.length ? cached : nil;
    }
}
@end

@interface PDFPage (MinePDFPage)
- (instancetype)mineInitWithBacking:(MinePDFBacking *)backing
                           document:(PDFDocument *)document
                              index:(NSUInteger)index;
@end
@interface PDFAnnotation (MinePDFAnnotation)
- (void)mineSetPage:(PDFPage *)page;
@end
@implementation PDFDocument
- (instancetype)init {
    if ((self = [super init]))
        _pages = [NSMutableDictionary new];
    return self;
}
- (instancetype)initWithData:(NSData *)data {
    if (!(self = [self init]))
        return nil;
    _backing = [[MinePDFBacking alloc] initWithData:data];
    if (!_backing) {
        [self release];
        return nil;
    }
    return self;
}
- (instancetype)initWithURL:(NSURL *)url {
    if (![url isKindOfClass:NSURL.class] || !url.isFileURL) {
        [self release];
        return nil;
    }
    NSData *data = [NSData dataWithContentsOfURL:url];
    if ((self = [self initWithData:data]))
        _documentURL = [url copy];
    return self;
}
- (void)dealloc {
    // Pages retain the backing, not this document. Clear every cached page's
    // non-owning document reference before releasing the document's cache.
    for (PDFPage *page in _pages.allValues)
        objc_storeWeak((id *)&page->_document, nil);
    [_pages release];
    [_backing release];
    [_documentURL release];
    [super dealloc];
}
- (NSURL *)documentURL {
    return _documentURL;
}

- (Class)pageClass {
    return PDFPage.class;
}
- (NSUInteger)pageCount {
    MinePDFBacking *b = _backing;
    return b ? (NSUInteger)b->first.pages : 0;
}
- (PDFPage *)pageAtIndex:(NSUInteger)index {
    if (index >= self.pageCount)
        return nil;
    @synchronized(self) {
        NSNumber *key = @(index);
        PDFPage *page = _pages[key];
        if (!page) {
            page = [[[self.pageClass alloc] mineInitWithBacking:_backing document:self
                                                          index:index] autorelease];
            if (page)
                _pages[key] = page;
        }
        return page;
    }
}
- (NSUInteger)indexForPage:(PDFPage *)page {
    if (![page isKindOfClass:PDFPage.class] || page->_document != self ||
        page->_index >= self.pageCount) {
        return NSNotFound;
    }
    return page->_index;
}
- (NSData *)dataRepresentation {
    MinePDFBacking *b = _backing;
    return b ? [[b->bytes copy] autorelease] : nil;
}
- (NSString *)string {
    return [(MinePDFBacking *)_backing textAtIndex:-1];
}
@end

@implementation PDFPage
- (instancetype)mineInitWithBacking:(MinePDFBacking *)backing
                           document:(PDFDocument *)document
                              index:(NSUInteger)index {
    if (!(self = [super init]))
        return nil;
    struct mine_pdf_info info;
    if (!backing || index >= (NSUInteger)backing->first.pages) {
        [self release];
        return nil;
    }
    if (!index)
        info = backing->first;
    else if (mine_pdf_info_for_page(backing->handle, (int)index, &info)) {
        [self release];
        return nil;
    }
    for (unsigned b = 0; b < 5; b++)
        for (unsigned n = 0; n < 4; n++)
            if (!isfinite(info.boxes[b][n])) {
                [self release];
                return nil;
            }
    _backing = [backing retain];
    objc_storeWeak((id *)&_document, document);
    _index = index;
    _rotation = info.rotation;
    memcpy(_boxes, info.boxes, sizeof(_boxes));
    return self;
}
- (void)dealloc {
    objc_storeWeak((id *)&_document, nil);
    for (PDFAnnotation *annotation in _annotations) [annotation mineSetPage:nil];
    [_annotations release];
    [_backing release];
    [super dealloc];
}
- (PDFDocument *)document {
    return objc_loadWeak((id *)&_document);
}
- (NSInteger)rotation {
    return _rotation;
}
- (NSString *)string {
    return [(MinePDFBacking *)_backing textAtIndex:(int)_index];
}
- (NSUInteger)numberOfCharacters {
    return self.string.length;
}
- (NSArray<PDFAnnotation *> *)annotations { return _annotations ? [[_annotations copy] autorelease] : @[]; }
- (void)addAnnotation:(PDFAnnotation *)annotation {
    if (![annotation isKindOfClass:PDFAnnotation.class] || annotation.page == self) return;
    [annotation retain];
    [annotation.page removeAnnotation:annotation];
    if (!_annotations) _annotations = [NSMutableArray new];
    [_annotations addObject:annotation];
    [annotation mineSetPage:self];
    [annotation release];
}
- (void)removeAnnotation:(PDFAnnotation *)annotation {
    if (annotation.page != self) return;
    [annotation mineSetPage:nil];
    [_annotations removeObjectIdenticalTo:annotation];
}
- (NSRect)boundsForBox:(PDFDisplayBox)box {
    if (!_backing || box < kPDFDisplayBoxMediaBox || box > kPDFDisplayBoxArtBox)
        return NSZeroRect;
    const double *v = _boxes[box];
    return NSMakeRect(v[0], v[1], v[2], v[3]);
}
- (NSImage *)thumbnailOfSize:(NSSize)size forBox:(PDFDisplayBox)box {
    if (!_backing || (box < kPDFDisplayBoxMediaBox || box > kPDFDisplayBoxArtBox) ||
        !isfinite(size.width) || !isfinite(size.height) || size.width <= 0 || size.height <= 0 ||
        size.width > MINE_PDF_MAX_SIDE || size.height > MINE_PDF_MAX_SIDE)
        return nil;
    double w = _boxes[box][2], h = _boxes[box][3];
    if (_rotation % 180) {
        double t = w;
        w = h;
        h = t;
    }
    if (!(w > 0 && h > 0))
        return nil;
    double scale = fmin(size.width / w, size.height / h);
    int width = (int)fmax(1, floor(w * scale)), height = (int)fmax(1, floor(h * scale));
    if ((int64_t)width * height > MINE_PDF_MAX_PIXELS)
        return nil;
    uint32_t *pixels = calloc((size_t)width * height, sizeof(*pixels));
    if (!pixels)
        return nil;
    MinePDFBacking *b = _backing;
    NSImage *image = nil;
    if (!mine_pdf_raster_box(b->handle, (int)_index, (int)box, width, height, pixels))
        image = [NSImage mineImageWithPremultipliedPixels:pixels
                                                    width:(NSUInteger)width
                                                   height:(NSUInteger)height];
    free(pixels);
    return image;
}
@end

@implementation PDFAnnotation {
    __weak PDFPage *_page;
    NSMutableDictionary *_values;
}
- (instancetype)init { return [self initWithBounds:NSZeroRect forType:@"" withProperties:nil]; }
- (instancetype)initWithBounds:(NSRect)bounds forType:(NSString *)type withProperties:(NSDictionary *)properties {
    if ((self = [super init])) {
        _bounds = bounds;
        _type = [type copy];
        _values = properties ? [properties mutableCopy] : [NSMutableDictionary new];
        _contents = [_values[@"Contents"] copy];
        _userName = [_values[@"T"] copy];
        _shouldDisplay = _shouldPrint = YES;
    }
    return self;
}
- (PDFPage *)page { return _page; }
- (void)mineSetPage:(PDFPage *)page { _page = page; }
- (id)valueForAnnotationKey:(NSString *)key {
    if ([key isEqualToString:@"Contents"]) return self.contents;
    if ([key isEqualToString:@"T"]) return self.userName;
    if ([key isEqualToString:@"Subtype"]) return self.type;
    if ([key isEqualToString:@"Rect"]) return [NSValue valueWithRect:self.bounds];
    return key ? _values[key] : nil;
}
- (BOOL)setValue:(id)value forAnnotationKey:(NSString *)key {
    if (!key.length || !value) return NO;
    if ([key isEqualToString:@"Contents"] && [value isKindOfClass:NSString.class]) self.contents = value;
    else if ([key isEqualToString:@"T"] && [value isKindOfClass:NSString.class]) self.userName = value;
    else if ([key isEqualToString:@"Subtype"] && [value isKindOfClass:NSString.class]) self.type = value;
    else if ([key isEqualToString:@"Rect"] && [value isKindOfClass:NSValue.class]) self.bounds = [value rectValue];
    else _values[key] = value;
    return YES;
}
- (void)removeValueForAnnotationKey:(NSString *)key {
    if ([key isEqualToString:@"Contents"]) self.contents = nil;
    else if ([key isEqualToString:@"T"]) self.userName = nil;
    else if ([key isEqualToString:@"Subtype"]) self.type = nil;
    else if ([key isEqualToString:@"Rect"]) self.bounds = NSZeroRect;
    else if (key) [_values removeObjectForKey:key];
}
- (void)dealloc {
    [_values release]; [_type release]; [_contents release]; [_userName release];
    [_color release]; [_interiorColor release]; [super dealloc];
}
@end

@implementation PDFView {
    NSUInteger _pageIndex;
    NSImage *_raster;
    NSSize _rasterSize;
}
- (instancetype)initWithFrame:(NSRect)frame {
    if ((self = [super initWithFrame:frame])) {
        _displayBox = kPDFDisplayBoxCropBox;
        _scaleFactor = 1;
        _minScaleFactor = .1;
        _maxScaleFactor = 8;
        _backgroundColor = [NSColor.lightGrayColor retain];
    }
    return self;
}
- (void)mineInvalidatePage {
    [_raster release]; _raster = nil; _rasterSize = NSZeroSize;
    [self setNeedsDisplay:YES];
}
- (void)setDocument:(PDFDocument *)document {
    if (_document == document) return;
    [document retain]; [_document release]; _document = document;
    _pageIndex = 0;
    [self mineInvalidatePage];
}
- (void)setDisplayBox:(PDFDisplayBox)box {
    if (_displayBox == box || box < kPDFDisplayBoxMediaBox || box > kPDFDisplayBoxArtBox) return;
    _displayBox = box;
    [self mineInvalidatePage];
}
- (void)setBackgroundColor:(NSColor *)color {
    if (_backgroundColor == color) return;
    [color retain]; [_backgroundColor release]; _backgroundColor = color;
    [self setNeedsDisplay:YES];
}
- (void)setAutoScales:(BOOL)value { _autoScales = value; [self setNeedsDisplay:YES]; }
- (void)setScaleFactor:(CGFloat)value {
    if (!(value > 0) || !isfinite(value)) return;
    _scaleFactor = fmax(_minScaleFactor, fmin(_maxScaleFactor, value));
    _autoScales = NO;
    [self setNeedsDisplay:YES];
}
- (PDFPage *)currentPage { return [_document pageAtIndex:_pageIndex]; }
- (void)goToPage:(PDFPage *)page {
    NSUInteger index = [_document indexForPage:page];
    if (index == NSNotFound || index == _pageIndex) return;
    _pageIndex = index;
    [self mineInvalidatePage];
}
- (BOOL)canGoToNextPage { return _pageIndex + 1 < _document.pageCount; }
- (BOOL)canGoToPreviousPage { return _pageIndex != 0; }
- (void)goToNextPage:(id)sender { (void)sender; if (self.canGoToNextPage) [self goToPage:[_document pageAtIndex:_pageIndex + 1]]; }
- (void)goToPreviousPage:(id)sender { (void)sender; if (self.canGoToPreviousPage) [self goToPage:[_document pageAtIndex:_pageIndex - 1]]; }
- (void)goToFirstPage:(id)sender { (void)sender; [self goToPage:[_document pageAtIndex:0]]; }
- (void)goToLastPage:(id)sender { (void)sender; if (_document.pageCount) [self goToPage:[_document pageAtIndex:_document.pageCount - 1]]; }
- (void)zoomIn:(id)sender { (void)sender; self.scaleFactor *= 1.2; }
- (void)zoomOut:(id)sender { (void)sender; self.scaleFactor /= 1.2; }
- (void)drawRect:(NSRect)dirty {
    [(_backgroundColor ?: NSColor.lightGrayColor) setFill]; NSRectFill(dirty);
    PDFPage *page = self.currentPage;
    if (!page) return;
    NSRect pageBounds = [page boundsForBox:_displayBox];
    NSSize size = pageBounds.size;
    if (page.rotation % 180) size = NSMakeSize(size.height, size.width);
    NSRect view = NSInsetRect(self.bounds, 8, 8);
    if (!(size.width > 0 && size.height > 0) || NSIsEmptyRect(view)) return;
    CGFloat scale = _autoScales ? fmin(view.size.width / size.width, view.size.height / size.height) : _scaleFactor;
    NSSize displayed = NSMakeSize(size.width * scale, size.height * scale);
    CGFloat rasterScale = fmin(1., 4096. / fmax(displayed.width, displayed.height));
    NSSize rasterSize = NSMakeSize(fmax(1., ceil(displayed.width * rasterScale)), fmax(1., ceil(displayed.height * rasterScale)));
    if (!_raster || !NSEqualSizes(_rasterSize, rasterSize)) {
        NSImage *next = [page thumbnailOfSize:rasterSize forBox:_displayBox];
        [next retain]; [_raster release]; _raster = next; _rasterSize = rasterSize;
    }
    if (!_raster) return;
    NSRect frame = NSMakeRect(NSMidX(view) - displayed.width / 2, NSMidY(view) - displayed.height / 2,
        displayed.width, displayed.height);
    [_raster drawInRect:frame];
    if (page.rotation % 360 == 0) {
        for (PDFAnnotation *annotation in page.annotations) {
            if (!annotation.shouldDisplay) continue;
            NSRect rect = annotation.bounds;
            rect.origin.x = frame.origin.x + (rect.origin.x - pageBounds.origin.x) * scale;
            rect.origin.y = frame.origin.y + (rect.origin.y - pageBounds.origin.y) * scale;
            rect.size.width *= scale; rect.size.height *= scale;
            [annotation.interiorColor setFill];
            if (annotation.interiorColor) NSRectFill(rect);
            [(annotation.color ?: NSColor.blackColor) setFill];
            NSFrameRect(rect);
        }
    }
}
- (void)dealloc { [_raster release]; [_document release]; [_backgroundColor release]; [super dealloc]; }
@end
