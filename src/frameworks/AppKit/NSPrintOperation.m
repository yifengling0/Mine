/* SPDX-License-Identifier: MIT */
#import "../Foundation/FoundationPrivate.h"
#import "AppKitPrivate.h"
#import "MineCanvas.h"
#include <dispatch/dispatch.h>
#include <dlfcn.h>
#include <math.h>
#include <stdio.h>
#include <sys/param.h>
#include <unistd.h>

#define PRINT_KEY(name) NSString *const name = @#name
PRINT_KEY(NSPrintSpoolJob); PRINT_KEY(NSPrintPreviewJob); PRINT_KEY(NSPrintSaveJob); PRINT_KEY(NSPrintCancelJob);
PRINT_KEY(NSPrintCopies); PRINT_KEY(NSPrintFirstPage); PRINT_KEY(NSPrintLastPage); PRINT_KEY(NSPrintAllPages);
PRINT_KEY(NSPrintPaperName); PRINT_KEY(NSPrintPaperSize); PRINT_KEY(NSPrintOrientation); PRINT_KEY(NSPrintJobDisposition);
PRINT_KEY(NSPrintTopMargin); PRINT_KEY(NSPrintBottomMargin); PRINT_KEY(NSPrintLeftMargin); PRINT_KEY(NSPrintRightMargin);
PRINT_KEY(NSPrintHorizontalPagination); PRINT_KEY(NSPrintVerticalPagination); PRINT_KEY(NSPrintHorizontallyCentered);
PRINT_KEY(NSPrintVerticallyCentered); PRINT_KEY(NSPrintScalingFactor); PRINT_KEY(NSPrintSavePath); PRINT_KEY(NSPrintJobSavingURL);
PRINT_KEY(NSPrintOperationExistsException);
PRINT_KEY(NSPrintHeaderAndFooter);
#undef PRINT_KEY

@implementation NSPrintInfo {
    NSMutableDictionary *_attributes, *_settings;
    id _pmSession, _pmPageFormat, _pmPrintSettings;
}
static NSPrintInfo *sharedPrintInfo;

// ApplicationServices also uses AppKit. Resolve the Print Manager entry
// points on demand to keep that dependency out of AppKit's load commands.
static void *printManagerSymbol(const char *symbol) {
    static void *applicationServices;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        applicationServices = dlopen("/System/Library/Frameworks/ApplicationServices.framework/Versions/A/ApplicationServices",
                                     RTLD_LAZY | RTLD_LOCAL);
    });
    return applicationServices ? dlsym(applicationServices, symbol) : NULL;
}
static id createPrintManagerObject(const char *symbol) {
    int32_t (*create)(void **) = printManagerSymbol(symbol);
    void *object = NULL;
    return create && create(&object) == 0 ? (id)object : nil;
}
+ (NSPrintInfo *)sharedPrintInfo {
    @synchronized(NSPrintInfo.class) {
        if (!sharedPrintInfo) sharedPrintInfo = [NSPrintInfo new];
        return [[sharedPrintInfo retain] autorelease];
    }
}
+ (void)setSharedPrintInfo:(NSPrintInfo *)info {
    @synchronized(NSPrintInfo.class) { [info retain]; [sharedPrintInfo release]; sharedPrintInfo = info; }
}
- (instancetype)init { return [self initWithDictionary:nil]; }
- (instancetype)initWithDictionary:(NSDictionary *)attributes {
    if ((self = [super init])) {
        _attributes = [NSMutableDictionary new]; _settings = [NSMutableDictionary new];
        [_attributes addEntriesFromDictionary:attributes ?: @{}];
        [self setUpPrintOperationDefaultValues];
    }
    return self;
}
- (NSMutableDictionary *)dictionary { return _attributes; }
- (NSMutableDictionary *)printSettings { return _settings; }
- (void *)PMPrintSession {
    @synchronized(self) {
        if (!_pmSession) _pmSession = createPrintManagerObject("PMCreateSession");
        return _pmSession;
    }
}
- (void *)PMPageFormat {
    @synchronized(self) {
        if (!_pmPageFormat) _pmPageFormat = createPrintManagerObject("PMCreatePageFormat");
        return _pmPageFormat;
    }
}
- (void *)PMPrintSettings {
    @synchronized(self) {
        if (!_pmPrintSettings) _pmPrintSettings = createPrintManagerObject("PMCreatePrintSettings");
        return _pmPrintSettings;
    }
}
- (void)updateFromPMPageFormat {
    @synchronized(self) {
        if (!_pmPageFormat) return;
        int32_t (*getOrientation)(void *, uint16_t *) = printManagerSymbol("PMGetOrientation");
        int32_t (*getScale)(void *, double *) = printManagerSymbol("PMGetScale");
        int32_t (*getPaper)(void *, void **) = printManagerSymbol("PMGetPageFormatPaper");
        uint16_t orientation;
        double scale;
        if (getOrientation && !getOrientation(_pmPageFormat, &orientation))
            self.orientation = (orientation == 2 || orientation == 3) ?
                NSPaperOrientationLandscape : NSPaperOrientationPortrait;
        if (getScale && !getScale(_pmPageFormat, &scale) && isfinite(scale) && scale > 0)
            self.scalingFactor = scale / 100.0;
        void *paper = NULL;
        if (!getPaper || getPaper(_pmPageFormat, &paper) || !paper) return;
        int32_t (*getName)(void *, void *, CFStringRef *) = printManagerSymbol("PMPaperCreateLocalizedName");
        int32_t (*getWidth)(void *, double *) = printManagerSymbol("PMPaperGetWidth");
        int32_t (*getHeight)(void *, double *) = printManagerSymbol("PMPaperGetHeight");
        CFStringRef name = NULL;
        if (getName && !getName(paper, NULL, &name) && name) {
            self.paperName = (NSString *)name;
            CFRelease(name);
        }
        double width, height;
        if (getWidth && getHeight && !getWidth(paper, &width) && !getHeight(paper, &height))
            self.paperSize = NSMakeSize(width, height);
    }
}
- (void)updateFromPMPrintSettings {
    @synchronized(self) {
        if (!_pmPrintSettings) return;
        int32_t (*getCopies)(void *, uint32_t *) = printManagerSymbol("PMGetCopies");
        int32_t (*getFirstPage)(void *, uint32_t *) = printManagerSymbol("PMGetFirstPage");
        int32_t (*getLastPage)(void *, uint32_t *) = printManagerSymbol("PMGetLastPage");
        uint32_t copies, first, last;
        if (getCopies && !getCopies(_pmPrintSettings, &copies)) _attributes[NSPrintCopies] = @(copies);
        if (getFirstPage && getLastPage && !getFirstPage(_pmPrintSettings, &first) &&
            !getLastPage(_pmPrintSettings, &last)) {
            _attributes[NSPrintAllPages] = @(first <= 1 && last == UINT32_MAX);
            _attributes[NSPrintFirstPage] = @(first);
            _attributes[NSPrintLastPage] = @(last);
        }
    }
}
- (void)setUpPrintOperationDefaultValues {
    NSDictionary *defaults = @{NSPrintPaperName:@"Letter",NSPrintPaperSize:[NSValue valueWithSize:NSMakeSize(612,792)],
        NSPrintOrientation:@(NSPaperOrientationPortrait),NSPrintJobDisposition:NSPrintSpoolJob,
        NSPrintTopMargin:@36,NSPrintBottomMargin:@36,NSPrintLeftMargin:@36,NSPrintRightMargin:@36,
        NSPrintHorizontalPagination:@(NSAutoPagination),NSPrintVerticalPagination:@(NSAutoPagination),
        NSPrintHorizontallyCentered:@YES,NSPrintVerticallyCentered:@YES,NSPrintScalingFactor:@1,
        NSPrintCopies:@1,NSPrintAllPages:@YES};
    for (NSString *key in defaults) if (!_attributes[key]) _attributes[key] = defaults[key];
}
- (NSString *)paperName { return _attributes[NSPrintPaperName]; }
- (void)setPaperName:(NSString *)name {
    if (!name.length) return;
    _attributes[NSPrintPaperName] = [[name copy] autorelease];
    if ([name caseInsensitiveCompare:@"A4"] == NSOrderedSame) self.paperSize = NSMakeSize(595.28,841.89);
    else if ([name caseInsensitiveCompare:@"Letter"] == NSOrderedSame) self.paperSize = NSMakeSize(612,792);
    else if ([name caseInsensitiveCompare:@"Legal"] == NSOrderedSame) self.paperSize = NSMakeSize(612,1008);
}
- (NSSize)paperSize {
    NSSize size = [_attributes[NSPrintPaperSize] sizeValue];
    return self.orientation == NSPaperOrientationLandscape ? NSMakeSize(size.height,size.width) : size;
}
- (void)setPaperSize:(NSSize)size {
    if (!isfinite(size.width) || !isfinite(size.height) || size.width <= 0 || size.height <= 0) return;
    _attributes[NSPrintPaperSize] = [NSValue valueWithSize:size];
}
- (NSString *)jobDisposition { return _attributes[NSPrintJobDisposition]; }
- (void)setJobDisposition:(NSString *)disposition {
    if (disposition) _attributes[NSPrintJobDisposition] = [[disposition copy] autorelease];
}
#define NUMBER_PROPERTY(type,getter,setter,key,unbox) \
    - (type)getter { return [_attributes[key] unbox]; } \
    - (void)setter:(type)value { if (isfinite((double)value)) _attributes[key] = @(value); }
NUMBER_PROPERTY(NSPaperOrientation,orientation,setOrientation,NSPrintOrientation,unsignedIntegerValue)
NUMBER_PROPERTY(CGFloat,topMargin,setTopMargin,NSPrintTopMargin,doubleValue)
NUMBER_PROPERTY(CGFloat,bottomMargin,setBottomMargin,NSPrintBottomMargin,doubleValue)
NUMBER_PROPERTY(CGFloat,leftMargin,setLeftMargin,NSPrintLeftMargin,doubleValue)
NUMBER_PROPERTY(CGFloat,rightMargin,setRightMargin,NSPrintRightMargin,doubleValue)
NUMBER_PROPERTY(CGFloat,scalingFactor,setScalingFactor,NSPrintScalingFactor,doubleValue)
NUMBER_PROPERTY(NSPrintingPaginationMode,horizontalPagination,setHorizontalPagination,NSPrintHorizontalPagination,unsignedIntegerValue)
NUMBER_PROPERTY(NSPrintingPaginationMode,verticalPagination,setVerticalPagination,NSPrintVerticalPagination,unsignedIntegerValue)
NUMBER_PROPERTY(BOOL,isHorizontallyCentered,setHorizontallyCentered,NSPrintHorizontallyCentered,boolValue)
NUMBER_PROPERTY(BOOL,isVerticallyCentered,setVerticallyCentered,NSPrintVerticallyCentered,boolValue)
#undef NUMBER_PROPERTY
- (NSRect)imageablePageBounds {
    NSSize paper = self.paperSize;
    return NSMakeRect(self.leftMargin,self.bottomMargin,fmax(0,paper.width-self.leftMargin-self.rightMargin),
                      fmax(0,paper.height-self.bottomMargin-self.topMargin));
}
- (id)copyWithZone:(NSZone *)zone {
    NSPrintInfo *copy = [[[self class] alloc] initWithDictionary:_attributes];
    [copy->_settings addEntriesFromDictionary:_settings];
    return copy;
}
- (instancetype)initWithCoder:(NSCoder *)coder {
    if ((self = [self initWithDictionary:[coder decodeObjectForKey:@"NSAttributes"]]))
        [_settings addEntriesFromDictionary:[coder decodeObjectForKey:@"NSPrintSettings"] ?: @{}];
    return self;
}
- (void)encodeWithCoder:(NSCoder *)coder {
    [coder encodeObject:_attributes forKey:@"NSAttributes"]; [coder encodeObject:_settings forKey:@"NSPrintSettings"];
}
- (void)dealloc {
    [_pmSession release];
    [_pmPageFormat release];
    [_pmPrintSettings release];
    [_attributes release];
    [_settings release];
    [super dealloc];
}
@end

// AppKit's bitmap painter uses premultiplied BGRA. Flatten each opaque PDF
// page against paper white and apply PDF RunLengthDecode to runs in that stream.
static NSData *pdfPixels(NSView *view, NSRect area, NSUInteger *outWidth, NSUInteger *outHeight) {
    NSRect windowRect = [view convertRect:area toView:nil];
    CGFloat scale = fmin(2,fmin(8192/windowRect.size.width,8192/windowRect.size.height));
    double w = ceil(windowRect.size.width*scale), h = ceil(windowRect.size.height*scale);
    if (!(w > 0 && h > 0 && w*h <= 33554432)) return nil;
    NSUInteger width = (NSUInteger)w, height = (NSUInteger)h;
    uint32_t *pixels = malloc(width*height*sizeof(*pixels));
    if (!pixels) return nil;
    for (NSUInteger i=0;i<width*height;++i) pixels[i] = UINT32_MAX;
    NSGraphicsContext *context = [NSGraphicsContext mineContextWithPixels:pixels width:width height:height backingScale:scale];
    [context mineSetWindowOffset:NSMakePoint(-windowRect.origin.x,-windowRect.origin.y)];
    [NSGraphicsContext saveGraphicsState];
    @try {
        [NSGraphicsContext setCurrentContext:context];
        [view mineDrawTreeInContext:context];
    } @finally { [NSGraphicsContext restoreGraphicsState]; }
    NSMutableData *encoded = [NSMutableData data];
    uint8_t *row = malloc(width*3);
    if (!row) return nil;
    @try {
        for (NSUInteger y=0;y<height;++y) {
            for (NSUInteger x=0;x<width;++x) {
                uint32_t pixel = pixels[y*width+x], white = 255-(pixel>>24);
                row[3*x] = fmin(255,((pixel>>16)&255)+white);
                row[3*x+1] = fmin(255,((pixel>>8)&255)+white);
                row[3*x+2] = fmin(255,(pixel&255)+white);
            }
            NSUInteger length = width*3;
            for (NSUInteger i=0;i<length;) {
                NSUInteger run = 1;
                while (run<128 && i+run<length && row[i]==row[i+run]) ++run;
                if (run>=3) {
                    uint8_t pair[] = {(uint8_t)(257-run),row[i]};
                    [encoded appendBytes:pair length:2]; i += run;
                } else {
                    NSUInteger start = i++;
                    while (i<length && i-start<128) {
                        if (i+2<length && row[i]==row[i+1] && row[i]==row[i+2]) break;
                        ++i;
                    }
                    uint8_t literal = (uint8_t)(i-start-1);
                    [encoded appendBytes:&literal length:1]; [encoded appendBytes:row+start length:i-start];
                }
            }
        }
        uint8_t end = 128; [encoded appendBytes:&end length:1];
    } @finally { free(row); }
    *outWidth = width; *outHeight = height;
    return encoded;
}

static void appendPDF(NSMutableData *pdf,NSString *format,...) {
    va_list arguments; va_start(arguments,format);
    NSString *text = [[[NSString alloc] initWithFormat:format arguments:arguments] autorelease];
    va_end(arguments);
    [pdf appendData:[text dataUsingEncoding:NSASCIIStringEncoding]];
}
static void beginObject(NSMutableData *pdf,NSMutableArray *offsets,NSUInteger object) {
    [offsets addObject:@(pdf.length)]; appendPDF(pdf,@"%lu 0 obj\n",(unsigned long)object);
}
static void endObject(NSMutableData *pdf) { appendPDF(pdf,@"endobj\n"); }

@interface NSPrintOperation ()
- (NSData *)mineBuildPDF;
@end
@implementation NSPrintOperation {
    NSView *_view;
    NSRect _rectangle;
    NSMutableData *_destinationData;
    NSString *_destinationPath;
    BOOL _exact;
}
static NSString *const operationKey = @"org.mine.AppKit.print-operation";
+ (NSPrintOperation *)currentOperation { return NSThread.currentThread.threadDictionary[operationKey]; }
+ (void)setCurrentOperation:(NSPrintOperation *)operation {
    NSMutableDictionary *dictionary = NSThread.currentThread.threadDictionary;
    if (operation) dictionary[operationKey] = operation;
    else [dictionary removeObjectForKey:operationKey];
}
+ (instancetype)mineOperationForView:(NSView *)view rectangle:(NSRect)rect info:(NSPrintInfo *)info exact:(BOOL)exact {
    if (![view isKindOfClass:NSView.class] || NSIsEmptyRect(rect)) return nil;
    NSPrintOperation *operation = [[[self alloc] init] autorelease];
    operation->_view = [view retain]; operation->_rectangle = rect; operation->_exact = exact;
    operation->_printInfo = [(info ?: NSPrintInfo.sharedPrintInfo) copy];
    operation.showsPrintPanel = !exact;
    operation.jobTitle = view.window.title.length ? view.window.title : @"Document";
    return operation;
}
+ (NSPrintOperation *)printOperationWithView:(NSView *)view { return [self printOperationWithView:view printInfo:nil]; }
+ (NSPrintOperation *)printOperationWithView:(NSView *)view printInfo:(NSPrintInfo *)info {
    return [self mineOperationForView:view rectangle:view.bounds info:info exact:NO];
}
+ (NSPrintOperation *)PDFOperationWithView:(NSView *)view insideRect:(NSRect)rect toData:(NSMutableData *)data {
    return [self PDFOperationWithView:view insideRect:rect toData:data printInfo:nil];
}
+ (NSPrintOperation *)PDFOperationWithView:(NSView *)view insideRect:(NSRect)rect toData:(NSMutableData *)data printInfo:(NSPrintInfo *)info {
    if (![data isKindOfClass:NSMutableData.class]) return nil;
    NSPrintOperation *operation = [self mineOperationForView:view rectangle:rect info:info exact:YES];
    if (operation) operation->_destinationData = [data retain];
    return operation;
}
+ (NSPrintOperation *)PDFOperationWithView:(NSView *)view insideRect:(NSRect)rect toPath:(NSString *)path printInfo:(NSPrintInfo *)info {
    if (!path.length) return nil;
    NSPrintOperation *operation = [self mineOperationForView:view rectangle:rect info:info exact:YES];
    if (operation) operation->_destinationPath = [path copy];
    return operation;
}
- (NSData *)mineBuildPDF {
    if (!isfinite(_rectangle.size.width) || !isfinite(_rectangle.size.height)) return nil;
    [self.view layoutSubtreeIfNeeded];
    NSSize paper = _exact ? _rectangle.size : self.printInfo.paperSize;
    NSRect imageable = _exact ? NSMakeRect(0,0,paper.width,paper.height) : self.printInfo.imageablePageBounds;
    CGFloat scale = _exact ? 1 : self.printInfo.scalingFactor;
    if (!(scale>0) || !isfinite(scale) || NSIsEmptyRect(imageable) || paper.width>14400 || paper.height>14400) return nil;
    if (!_exact && self.printInfo.horizontalPagination == NSFitPagination) scale = fmin(scale,imageable.size.width/_rectangle.size.width);
    if (!_exact && self.printInfo.verticalPagination == NSFitPagination) scale = fmin(scale,imageable.size.height/_rectangle.size.height);
    NSSize tile = NSMakeSize(imageable.size.width/scale,imageable.size.height/scale);
    double across = !_exact && self.printInfo.horizontalPagination == NSAutoPagination ? ceil(_rectangle.size.width/tile.width) : 1;
    double down = !_exact && self.printInfo.verticalPagination == NSAutoPagination ? ceil(_rectangle.size.height/tile.height) : 1;
    if (!(across>=1 && down>=1 && across*down<=4096)) return nil;
    NSUInteger columns=(NSUInteger)across, count=(NSUInteger)(across*down);
    NSUInteger first=1, last=count;
    NSDictionary *settings = self.printInfo.dictionary;
    if (!_exact && ![settings[NSPrintAllPages] boolValue]) {
        first = MAX((NSUInteger)1,[settings[NSPrintFirstPage] unsignedIntegerValue]);
        NSUInteger end = [settings[NSPrintLastPage] unsignedIntegerValue];
        if (end) last = MIN(last,end);
    }
    if (first>last) return nil;
    NSMutableData *pdf = [NSMutableData data];
    NSMutableArray *offsets = [NSMutableArray array];
    appendPDF(pdf,@"%%PDF-1.4\n");
    beginObject(pdf,offsets,1); appendPDF(pdf,@"<< /Type /Catalog /Pages 2 0 R >>\n"); endObject(pdf);
    beginObject(pdf,offsets,2); appendPDF(pdf,@"<< /Type /Pages /Count %lu /Kids [",(unsigned long)(last-first+1));
    for (NSUInteger i=first;i<=last;++i) appendPDF(pdf,@" %lu 0 R",(unsigned long)(3+3*(i-first)));
    appendPDF(pdf,@" ] >>\n"); endObject(pdf);
    for (NSUInteger page=first;page<=last;++page) @autoreleasepool {
        _currentPage = page;
        NSUInteger index=page-1, row=index/columns, column=index%columns;
        CGFloat top = row*tile.height;
        NSSize part = NSMakeSize(fmin(tile.width,_rectangle.size.width-column*tile.width),fmin(tile.height,_rectangle.size.height-top));
        NSRect source = NSMakeRect(_rectangle.origin.x+column*tile.width,_view.flipped ? _rectangle.origin.y+top : NSMaxY(_rectangle)-top-part.height,
                                   part.width,part.height);
        NSUInteger width,height;
        NSData *image = pdfPixels(_view,source,&width,&height);
        if (!image) return nil;
        NSUInteger object=3+3*(page-first);
        CGFloat placedWidth=part.width*scale, placedHeight=part.height*scale;
        CGFloat x=imageable.origin.x+(self.printInfo.horizontallyCentered ? (imageable.size.width-placedWidth)/2 : 0);
        CGFloat y=NSMaxY(imageable)-placedHeight-(self.printInfo.verticallyCentered ? (imageable.size.height-placedHeight)/2 : 0);
        NSData *stream = [[NSString stringWithFormat:@"q %.5f 0 0 %.5f %.5f %.5f cm /Im0 Do Q\n",placedWidth,placedHeight,x,y]
                          dataUsingEncoding:NSASCIIStringEncoding];
        beginObject(pdf,offsets,object);
        appendPDF(pdf,@"<< /Type /Page /Parent 2 0 R /MediaBox [0 0 %.5f %.5f] /Resources << /XObject << /Im0 %lu 0 R >> >> /Contents %lu 0 R >>\n",
                  paper.width,paper.height,(unsigned long)object+1,(unsigned long)object+2); endObject(pdf);
        beginObject(pdf,offsets,object+1);
        appendPDF(pdf,@"<< /Type /XObject /Subtype /Image /Width %lu /Height %lu /ColorSpace /DeviceRGB /BitsPerComponent 8 /Filter /RunLengthDecode /Length %lu >>\nstream\n",
                  (unsigned long)width,(unsigned long)height,(unsigned long)image.length);
        [pdf appendData:image]; appendPDF(pdf,@"\nendstream\n"); endObject(pdf);
        beginObject(pdf,offsets,object+2); appendPDF(pdf,@"<< /Length %lu >>\nstream\n",(unsigned long)stream.length);
        [pdf appendData:stream]; appendPDF(pdf,@"endstream\n"); endObject(pdf);
    }
    NSUInteger crossReference=pdf.length;
    appendPDF(pdf,@"xref\n0 %lu\n0000000000 65535 f \n",(unsigned long)offsets.count+1);
    for (NSNumber *offset in offsets) appendPDF(pdf,@"%010lu 00000 n \n",offset.unsignedLongValue);
    appendPDF(pdf,@"trailer\n<< /Root 1 0 R /Size %lu >>\nstartxref\n%lu\n%%%%EOF\n",
              (unsigned long)offsets.count+1,(unsigned long)crossReference);
    return pdf;
}
- (BOOL)runOperation {
    NSPrintOperation *previous = [NSPrintOperation currentOperation];
    if (previous) mineRaise(NSPrintOperationExistsException,@"A print operation is already running on this thread");
    [NSPrintOperation setCurrentOperation:self];
    @try {
        NSString *disposition = self.printInfo.jobDisposition;
        if ([disposition isEqual:NSPrintCancelJob]) return NO;
        NSURL *url = _destinationPath ? [NSURL fileURLWithPath:_destinationPath] : self.printInfo.dictionary[NSPrintJobSavingURL];
        if (!url && [self.printInfo.dictionary[NSPrintSavePath] length]) url = [NSURL fileURLWithPath:self.printInfo.dictionary[NSPrintSavePath]];
        if (!_destinationData && !url && self.showsPrintPanel) {
            NSSavePanel *panel = [NSSavePanel savePanel];
            panel.allowedFileTypes = @[@"pdf"]; panel.nameFieldStringValue = [self.jobTitle stringByAppendingPathExtension:@"pdf"];
            panel.prompt = NSLocalizedString(@"Save PDF",nil);
            if ([panel runModal] != NSModalResponseOK) return NO;
            url = panel.URL;
        }
        if (!_destinationData && !url) return NO;
        NSData *pdf = [self mineBuildPDF];
        if (!pdf) return NO;
        if (_destinationData) { [_destinationData setLength:0]; [_destinationData appendData:pdf]; return YES; }
        return [pdf writeToURL:url options:NSDataWritingAtomic error:NULL];
    } @finally { _currentPage = 0; [NSPrintOperation setCurrentOperation:nil]; }
}
- (void)runOperationModalForWindow:(NSWindow *)window delegate:(id)delegate didRunSelector:(SEL)selector contextInfo:(void *)context {
    BOOL result = [self runOperation];
    if (selector && [delegate respondsToSelector:selector]) {
        void (*callback)(id,SEL,id,BOOL,void *) = (void (*)(id,SEL,id,BOOL,void *))[delegate methodForSelector:selector];
        callback(delegate,selector,self,result,context);
    }
}
- (void)dealloc { [_view release]; [_printInfo release]; [_jobTitle release]; [_destinationData release]; [_destinationPath release]; [super dealloc]; }
@end

@implementation NSView (NSPrinting)
- (NSData *)dataWithPDFInsideRect:(NSRect)rect {
    NSMutableData *data = [NSMutableData data];
    NSPrintOperation *operation = [NSPrintOperation PDFOperationWithView:self insideRect:rect toData:data];
    return [operation runOperation] ? [[data copy] autorelease] : nil;
}
- (void)print:(id)sender { [[NSPrintOperation printOperationWithView:self] runOperation]; }
@end
