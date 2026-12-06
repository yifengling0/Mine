/* SPDX-License-Identifier: MIT */
#import "../CoreGraphics/ImageDecode.h"
#import "../CoreGraphics/MineImageInternal.h"
#import "AppKitPrivate.h"
#import <ImageIO/CGImageSource.h>
#import "MinePaths.hpp"
#import <Block.h>
#include <mine/pdf_abi.h>
#include <map>

NSString * const NSImageEXIFData = @"NSImageEXIFData";
@interface NSImageRep () {
@protected
    NSImage *_representation;
    NSInteger _pixelWidth,_pixelHeight;
}
- (NSImage *)mineImage;
@end
@interface NSPDFImageRep : NSImageRep {
    NSData *_pdfData;
    NSInteger _currentPage;
    NSInteger _pageCount;
    NSRect _bounds;
}
+ (instancetype)imageRepWithData:(NSData *)pdfData;
- (instancetype)initWithData:(NSData *)pdfData;
@property(readonly, strong) NSData *PDFRepresentation;
@property(readonly) NSRect bounds;
@property NSInteger currentPage;
@property(readonly) NSInteger pageCount;
@end
@implementation NSPDFImageRep
@synthesize PDFRepresentation=_pdfData, bounds=_bounds, currentPage=_currentPage, pageCount=_pageCount;
+ (instancetype)imageRepWithData:(NSData *)pdfData {
    return [[[self alloc] initWithData:pdfData] autorelease];
}
- (instancetype)initWithData:(NSData *)pdfData {
    if (!pdfData.length || pdfData.length < 5 || memcmp(pdfData.bytes, "%PDF-", 5) != 0) {
        [self release];
        return nil;
    }
    if ((self = [super init])) {
        _pdfData = [pdfData copy];
        _pageCount = 1;
        _currentPage = 0;
        NSImage *img = [[NSImage alloc] initWithData:pdfData];
        if (img) {
            _representation = img;
            _bounds = NSMakeRect(0, 0, img.size.width, img.size.height);
            _pixelWidth = (NSInteger)ceil(img.size.width);
            _pixelHeight = (NSInteger)ceil(img.size.height);
        }
    }
    return self;
}
- (void)dealloc { [_pdfData release]; [super dealloc]; }
@end
static uint32_t epsOffset(const unsigned char *bytes) {
    return bytes[0] | ((uint32_t)bytes[1] << 8) | ((uint32_t)bytes[2] << 16) | ((uint32_t)bytes[3] << 24);
}
static NSData *epsTIFFPreview(NSData *data) {
    const unsigned char *bytes = (const unsigned char *)data.bytes;
    if (data.length < 30 || memcmp(bytes, "\xc5\xd0\xd3\xc6", 4)) return nil;
    uint32_t offset = epsOffset(bytes + 20), length = epsOffset(bytes + 24);
    if (offset < 30 || !length || offset > data.length || length > data.length - offset) return nil;
    return [data subdataWithRange:NSMakeRange(offset, length)];
}
@implementation NSEPSImageRep
+ (instancetype)imageRepWithData:(NSData *)data { return [[[self alloc] initWithData:data] autorelease]; }
- (instancetype)initWithData:(NSData *)data {
    if (!(self = [super init])) return nil;
    NSData *preview = epsTIFFPreview(data);
    _representation = preview ? [[NSImage alloc] initWithData:preview] : nil;
    if (!_representation) { [self release]; return nil; }
    _EPSRepresentation = [data copy];
    NSSize size = _representation.size;
    _pixelWidth = (NSInteger)ceil(size.width);
    _pixelHeight = (NSInteger)ceil(size.height);
    _boundingBox = (NSRect){NSZeroPoint, size};
    return self;
}
- (void)dealloc { [_EPSRepresentation release]; [super dealloc]; }
@end
@implementation NSImageRep
+ (NSArray *)mineRepsWithData:(NSData *)data all:(BOOL)all {
    if (!data.length) return nil;
    if (self == NSEPSImageRep.class || (self == NSImageRep.class && data.length >= 4 &&
        !memcmp(data.bytes, "\xc5\xd0\xd3\xc6", 4))) {
        NSEPSImageRep *rep = [NSEPSImageRep imageRepWithData:data];
        return rep ? @[rep] : nil;
    }
    if (data.length>=5 && !memcmp(data.bytes,"%PDF-",5)) {
        if (self!=NSImageRep.class) return nil;
        NSImage *image=[[[NSImage alloc] initWithData:data] autorelease];
        if (!image) return nil;
        NSImageRep *rep=[[[NSImageRep alloc] init] autorelease];
        rep->_representation=[image retain];
        rep->_pixelWidth=(NSInteger)ceil(image.size.width);
        rep->_pixelHeight=(NSInteger)ceil(image.size.height);
        return @[rep];
    }
    Class kind=self==NSImageRep.class ? NSBitmapImageRep.class : self;
    if (![kind isSubclassOfClass:NSBitmapImageRep.class]) return nil;
    if (all) {
        CGImageSourceRef source=CGImageSourceCreateWithData((CFDataRef)data,NULL);
        size_t count=source ? CGImageSourceGetCount(source) : 0;
        if (count) {
            NSMutableArray *reps=[NSMutableArray arrayWithCapacity:count];
            for (size_t i=0;i<count;++i) {
                CGImageRef cg=CGImageSourceCreateImageAtIndex(source,i,NULL);
                NSBitmapImageRep *rep=cg ? [[[kind alloc] initWithCGImage:cg] autorelease] : nil;
                CGImageRelease(cg);
                if (!rep) { CFRelease(source); return nil; }
                [reps addObject:rep];
            }
            CFRelease(source);
            return [[reps copy] autorelease];
        }
        if (source) CFRelease(source);
    }
    NSBitmapImageRep *rep=[[[kind alloc] initWithData:data] autorelease];
    return rep ? @[rep] : nil;
}
+ (instancetype)imageRepWithContentsOfFile:(NSString *)path {
    return [[self mineRepsWithData:[NSData dataWithContentsOfFile:path] all:NO] firstObject];
}
+ (NSArray *)imageRepsWithContentsOfFile:(NSString *)path {
    return [self mineRepsWithData:[NSData dataWithContentsOfFile:path] all:YES];
}
+ (instancetype)imageRepWithContentsOfURL:(NSURL *)url {
    return [[self mineRepsWithData:[NSData dataWithContentsOfURL:url] all:NO] firstObject];
}
+ (NSArray *)imageRepsWithContentsOfURL:(NSURL *)url {
    return [self mineRepsWithData:[NSData dataWithContentsOfURL:url] all:YES];
}
- (NSImage *)mineImage { return _representation; }
- (BOOL)draw {
    NSImage *image=[self mineImage];
    if (!image) return NO;
    [image drawInRect:(NSRect){NSZeroPoint,self.size}];
    return YES;
}
- (BOOL)drawInRect:(NSRect)rect {
    NSSize size=self.size;
    if (!(size.width>0 && size.height>0) || NSIsEmptyRect(rect)) return NO;
    NSGraphicsContext *context=NSGraphicsContext.currentContext;
    [context saveGraphicsState];
    @try {
        [context mineSetTransform:{NSWidth(rect)/size.width,0,0,NSHeight(rect)/size.height,
                                   NSMinX(rect),NSMinY(rect)} append:YES];
        return [self draw];
    } @finally { [context restoreGraphicsState]; }
}
- (BOOL)drawAtPoint:(NSPoint)point { return [self drawInRect:(NSRect){point,self.size}]; }
- (NSSize)size { return _representation.size; }
- (void)setSize:(NSSize)size { _representation.size=size; }
- (NSInteger)pixelsWide { return _pixelWidth; }
- (NSInteger)pixelsHigh { return _pixelHeight; }
- (void)dealloc { [_representation release];[super dealloc]; }
@end
#include "BitmapRepresentation.inc"

@implementation NSCustomImageRep {
    NSSize _customSize;
    SEL _drawSelector;
    __weak id _delegate;
    BOOL (^_drawingHandler)(NSRect);
    BOOL _flipped;
}
- (instancetype)initWithDrawSelector:(SEL)selector delegate:(id)delegate {
    if ((self = [super init])) {
        _drawSelector = selector;
        _delegate = delegate;
    }
    return self;
}
- (instancetype)initWithSize:(NSSize)size flipped:(BOOL)flipped drawingHandler:(BOOL (^)(NSRect))handler {
    if ((self = [super init])) {
        _customSize = size;
        _drawingHandler = [handler copy];
        _flipped = flipped;
    }
    return self;
}
- (NSSize)size { return _customSize; }
- (void)setSize:(NSSize)size { _customSize = size; }
- (SEL)drawSelector { return _drawSelector; }
- (id)delegate { return _delegate; }
- (BOOL)draw {
    if (_drawingHandler) {
        NSGraphicsContext *context = NSGraphicsContext.currentContext;
        if (!_flipped || !context) return _drawingHandler((NSRect){NSZeroPoint, _customSize});
        [context saveGraphicsState];
        @try {
            [context mineSetTransform:{1, 0, 0, -1, 0, _customSize.height} append:YES];
            return _drawingHandler((NSRect){NSZeroPoint, _customSize});
        } @finally {
            [context restoreGraphicsState];
        }
    }
    id delegate = _delegate;
    if (!_drawSelector || ![delegate respondsToSelector:_drawSelector]) return NO;
    using Draw = BOOL (*)(id, SEL, NSImageRep *);
    return reinterpret_cast<Draw>([delegate methodForSelector:_drawSelector])(delegate, _drawSelector, self);
}
- (void)dealloc {
    [_drawingHandler release];
    [super dealloc];
}
@end

static bool drawable(NSSize size) {
    return size.width > 0 && size.height > 0 && size.width <= (double)MINE_PDF_MAX_SIDE &&
           size.height <= (double)MINE_PDF_MAX_SIDE &&
           ceil(size.width) * ceil(size.height) <= (double)MINE_PDF_MAX_PIXELS;
}
@interface MineOffscreenImageView : NSView
@property(nonatomic, assign) NSImage *image;
@end
@implementation MineOffscreenImageView
- (void)drawRect:(NSRect)dirty { [_image drawInRect:self.bounds]; }
@end

@implementation NSCachedImageRep {
    NSWindow *_window;
    NSRect _rect;
    NSSize _logical;
    BOOL _hasAlpha, _offscreen;
}
- (instancetype)initWithSize:(NSSize)size depth:(NSWindowDepth)depth separate:(BOOL)separate alpha:(BOOL)alpha {
    if (!drawable(size) || (depth && depth != NSWindowDepthTwentyfourBitRGB)) { [self release]; return nil; }
    if ((self = [super init])) {
        _offscreen = YES; _hasAlpha = alpha;
        _rect = NSMakeRect(0,0,size.width,size.height); _logical = size;
        _pixelWidth = ceil(size.width); _pixelHeight = ceil(size.height);
        _representation = [[NSImage alloc] initWithSize:size];
    }
    return self;
}
- (instancetype)initWithWindow:(NSWindow *)window rect:(NSRect)rect {
    if (![window isKindOfClass:NSWindow.class] || !drawable(rect.size) || !isfinite(rect.origin.x) || !isfinite(rect.origin.y)) {
        [self release]; return nil;
    }
    if ((self = [super init])) {
        _window = [window retain]; _rect = rect; _logical = rect.size;
        _hasAlpha = !window.opaque;
        _pixelWidth = ceil(rect.size.width*window.backingScaleFactor);
        _pixelHeight = ceil(rect.size.height*window.backingScaleFactor);
    }
    return self;
}
- (NSWindow *)window {
    if (!_window && _offscreen) {
        _window = [[NSWindow alloc] initWithContentRect:_rect styleMask:NSWindowStyleMaskBorderless
                                              backing:NSBackingStoreBuffered defer:YES];
        _window.releasedWhenClosed = NO;
        _window.opaque = !_hasAlpha;
        _window.backgroundColor = _hasAlpha ? NSColor.clearColor : NSColor.blackColor;
        MineOffscreenImageView *view = [[[MineOffscreenImageView alloc] initWithFrame:_rect] autorelease];
        view.image = _representation;
        _window.contentView = view;
    }
    return _window;
}
- (NSRect)rect { return _rect; }
- (BOOL)hasAlpha { return _hasAlpha; }
- (NSInteger)bitsPerSample { return 8; }
- (NSSize)size { return _logical; }
- (void)setSize:(NSSize)size { if (drawable(size)) _logical = size; }
- (NSImage *)mineImage {
    if (_offscreen && !_window) return _representation;
    CGImageRef whole = [_window mineQuartzCopyImage];
    if (!whole) return _offscreen ? _representation : nil;
    CGFloat scaleX = CGImageGetWidth(whole)/_window.frame.size.width;
    CGFloat scaleY = CGImageGetHeight(whole)/_window.frame.size.height;
    CGRect pixels = CGRectMake(_rect.origin.x*scaleX,(_window.frame.size.height-NSMaxY(_rect))*scaleY,
                               _rect.size.width*scaleX,_rect.size.height*scaleY);
    CGImageRef cropped = CGImageCreateWithImageInRect(whole,pixels);
    CGImageRelease(whole);
    if (!cropped) return nil;
    NSImage *result = [[[NSImage alloc] initWithCGImage:cropped size:_logical] autorelease];
    CGImageRelease(cropped);
    return result;
}
- (BOOL)draw {
    NSImage *image = [self mineImage];
    if (!image) return NO;
    [image drawInRect:(NSRect){NSZeroPoint,_logical}];
    return YES;
}
- (void)dealloc { [_window release]; [super dealloc]; }
@end

// Mine-drawn standard symbols. These share the normal NSImage painter and
// NSBezierPath rasterizer; no Apple artwork or extracted bitmap is embedded.
static NSImage *standardSymbol(NSString *name) {
    if([name isEqual:NSImageNamePreferencesGeneral])name=@"NSActionTemplate";
    constexpr double pi=3.14159265358979323846;
    NSUInteger symbol=[@[@"NSMenuCheckmark",@"NSMenuMixedState",@"NSActionTemplate",@"NSQuickLookTemplate",@"NSRefreshTemplate",@"NSAscendingSortIndicator",@"NSDescendingSortIndicator"] indexOfObject:name];
    if(symbol==NSNotFound)return nil;
    NSImage *image=[NSImage imageWithSize:NSMakeSize(16,16) flipped:NO drawingHandler:^BOOL(NSRect r){
        [NSColor.blackColor setFill];[NSColor.blackColor setStroke];
        NSBezierPath *path=[NSBezierPath bezierPath];path.lineWidth=1.6;path.lineCapStyle=NSRoundLineCapStyle;path.lineJoinStyle=NSRoundLineJoinStyle;
        if(symbol==0){[path moveToPoint:NSMakePoint(3,8)];[path lineToPoint:NSMakePoint(6.3,4.5)];[path lineToPoint:NSMakePoint(13,12)];[path stroke];}
        else if(symbol==1)NSRectFill(NSMakeRect(3,7,10,2));
        else if(symbol==2){
            for(unsigned i=0;i<32;++i){double angle=(2*pi*i)/32,rad=(i%4==0 || i%4==3) ? 7 : 5.3;NSPoint p=NSMakePoint(8+cos(angle)*rad,8+sin(angle)*rad);if(i)[path lineToPoint:p];else [path moveToPoint:p];}
            [path closePath];[path appendBezierPathWithOvalInRect:NSMakeRect(5.5,5.5,5,5)];path.windingRule=NSEvenOddWindingRule;[path fill];
        }else if(symbol==3){
            [path moveToPoint:NSMakePoint(1,8)];[path curveToPoint:NSMakePoint(15,8) controlPoint1:NSMakePoint(5,14) controlPoint2:NSMakePoint(11,14)];
            [path curveToPoint:NSMakePoint(1,8) controlPoint1:NSMakePoint(11,2) controlPoint2:NSMakePoint(5,2)];[path stroke];
            [[NSBezierPath bezierPathWithOvalInRect:NSMakeRect(6,6,4,4)] fill];
        }else if(symbol==5 || symbol==6){
            CGFloat tip=symbol==5 ? 11 : 5,base=symbol==5 ? 5 : 11;
            [path moveToPoint:NSMakePoint(4,base)];[path lineToPoint:NSMakePoint(8,tip)];
            [path lineToPoint:NSMakePoint(12,base)];[path closePath];[path fill];
        }else{
            for(unsigned i=0;i<=20;++i){double angle=pi*.25+pi*1.55*i/20;NSPoint p=NSMakePoint(8+cos(angle)*5.5,8+sin(angle)*5.5);if(i)[path lineToPoint:p];else [path moveToPoint:p];}
            [path stroke];[path removeAllPoints];[path moveToPoint:NSMakePoint(13.5,3.2)];[path lineToPoint:NSMakePoint(8.8,4.1)];[path lineToPoint:NSMakePoint(12.1,7.4)];[path closePath];[path fill];
        }return YES;
    }];[image setTemplate:YES];return image;
}
#include "MineStandardImages.inc"

static bool validSymbolConfiguration(CGFloat size, NSFontWeight weight, NSImageSymbolScale scale) {
    return isfinite(size) && size >= 0 && isfinite(weight) &&
           (!scale || (scale >= NSImageSymbolScaleSmall && scale <= NSImageSymbolScaleLarge));
}

@interface NSImageSymbolConfiguration ()
@property(readonly) CGFloat minePointSize;
@property(readonly) NSFontWeight mineWeight;
@property(readonly) NSImageSymbolScale mineScale;
@end
@implementation NSImageSymbolConfiguration
+ (instancetype)configurationWithPointSize:(CGFloat)pointSize weight:(NSFontWeight)weight
    scale:(NSImageSymbolScale)scale {
    if (!validSymbolConfiguration(pointSize,weight,scale)) return nil;
    NSImageSymbolConfiguration *result = [[[self alloc] init] autorelease];
    result->_minePointSize = pointSize;
    result->_mineWeight = weight;
    result->_mineScale = scale;
    return result;
}
+ (instancetype)configurationWithPointSize:(CGFloat)pointSize weight:(NSFontWeight)weight {
    return [self configurationWithPointSize:pointSize weight:weight scale:(NSImageSymbolScale)0];
}
+ (instancetype)configurationWithScale:(NSImageSymbolScale)scale {
    return [self configurationWithPointSize:0 weight:0 scale:scale];
}
- (instancetype)configurationByApplyingConfiguration:(NSImageSymbolConfiguration *)configuration {
    if (!configuration) return [[self retain] autorelease];
    return [[self class] configurationWithPointSize:configuration.minePointSize ?: _minePointSize
        weight:configuration.minePointSize ? configuration.mineWeight : _mineWeight
        scale:(NSImageSymbolScale)(configuration.mineScale ?: _mineScale)];
}
+ (BOOL)supportsSecureCoding { return YES; }
- (instancetype)initWithCoder:(NSCoder *)coder {
    if ((self = [super init])) {
        _minePointSize = [coder decodeDoubleForKey:@"NSPointSize"];
        _mineWeight = [coder decodeDoubleForKey:@"NSWeight"];
        _mineScale = (NSImageSymbolScale)[coder decodeIntegerForKey:@"NSScale"];
        if (!validSymbolConfiguration(_minePointSize,_mineWeight,_mineScale)) {
            [self release];
            return nil;
        }
    }
    return self;
}
- (void)encodeWithCoder:(NSCoder *)coder {
    [coder encodeDouble:_minePointSize forKey:@"NSPointSize"];
    [coder encodeDouble:_mineWeight forKey:@"NSWeight"];
    [coder encodeInteger:_mineScale forKey:@"NSScale"];
}
- (id)copyWithZone:(NSZone *)zone { return [self retain]; }
@end

static NSArray<NSString *> *bundleImageExtensions(NSString *name) {
    return name.pathExtension.length ? @[@""] : @[@"png",@"pdf",@"jpg",@"jpeg",@"tiff",@"tif",@"gif",@"bmp",@"psd",@"icns"];
}
static NSArray<NSString *> *bundleImageNames(NSString *name,NSString *extension,BOOL preferDense) {
    NSString *type=extension.length ? extension : name.pathExtension.lowercaseString;
    NSString *stem=name.stringByDeletingPathExtension;
    if ([stem hasSuffix:@"@2x"] || ![@[@"png",@"jpg",@"jpeg",@"tiff",@"tif",@"gif",@"bmp",@"psd"] containsObject:type]) return @[name];
    NSString *dense=[stem stringByAppendingString:@"@2x"];
    if (name.pathExtension.length) dense=[dense stringByAppendingPathExtension:name.pathExtension];
    return preferDense ? @[dense,name] : @[name,dense];
}

@interface NSImage (MineSystemSymbol)
+ (instancetype)mineImageNamed:(NSString *)name inBundle:(NSBundle *)bundle allowSystemImages:(BOOL)system;
- (void)mineSetSymbolName:(NSString *)name configuration:(NSImageSymbolConfiguration *)configuration;
@end

static NSImage *systemSymbol(NSString *name, NSImageSymbolConfiguration *configuration) {
    enum { Plus, Minus, Close, Check, Left, Right, Up, Down, DoubleChevron, Circle, FilledCircle,
           CircleCheck, CircleDown, CirclePlus, CircleMinus, ArrowToLine, ForwardCircle, PlusMinus, Search, Ellipsis };
    static NSDictionary<NSString *, NSNumber *> *names;
    static NSMutableDictionary<NSString *, NSImage *> *images;
    @synchronized(NSImage.class) {
        if (!names) {
            names = [@{@"plus":@(Plus), @"minus":@(Minus), @"xmark":@(Close), @"checkmark":@(Check),
                @"chevron.left":@(Left), @"chevron.backward":@(Left), @"chevron.right":@(Right),
                @"chevron.forward":@(Right), @"chevron.up":@(Up), @"chevron.down":@(Down),
                @"chevron.up.chevron.down":@(DoubleChevron), @"circle":@(Circle), @"circle.fill":@(FilledCircle),
                @"checkmark.circle.fill":@(CircleCheck), @"chevron.down.circle.fill":@(CircleDown),
                @"plus.circle":@(CirclePlus), @"minus.circle":@(CircleMinus),
                @"arrow.forward.to.line":@(ArrowToLine), @"arrow.up.forward.circle":@(ForwardCircle),
                @"plus.forwardslash.minus":@(PlusMinus), @"magnifyingglass":@(Search), @"ellipsis":@(Ellipsis)} retain];
            images = [NSMutableDictionary new];
        }
        NSNumber *symbol = names[name];
        if (!symbol) return nil;
        if (!configuration) {
            if (NSImage *image = images[name]) return image;
        }
        const NSInteger kind = symbol.integerValue;
        CGFloat size = configuration.minePointSize ?: 16;
        if (configuration.mineScale == NSImageSymbolScaleSmall) size *= .82;
        if (configuration.mineScale == NSImageSymbolScaleLarge) size *= 1.20;
        if (!drawable(NSMakeSize(size,size))) return nil;
        CGFloat thickness = std::clamp(1.5 + configuration.mineWeight * 1.2, .65, 2.7);
        NSImage *image = [NSImage imageWithSize:NSMakeSize(size,size) flipped:NO drawingHandler:^BOOL(NSRect rect) {
            NSAffineTransform *transform = [NSAffineTransform transform];
            [transform scaleBy:size/16];
            [transform concat];
            NSBezierPath *stroke = [NSBezierPath bezierPath];
            stroke.lineWidth = thickness;
            stroke.lineJoinStyle = NSRoundLineJoinStyle;
            stroke.lineCapStyle = NSRoundLineCapStyle;
            [NSColor.blackColor setStroke]; [NSColor.blackColor setFill];
            auto line = [&](double x1, double y1, double x2, double y2) {
                [stroke moveToPoint:NSMakePoint(x1,y1)]; [stroke lineToPoint:NSMakePoint(x2,y2)];
            };
            auto chevron = [&](double x, double y, double radius, NSInteger direction) {
                double a = direction == Right ? 1 : direction == Left ? -1 : 0;
                double b = direction == Up ? 1 : direction == Down ? -1 : 0;
                [stroke moveToPoint:NSMakePoint(x-radius*(a+b)*.7,y+radius*(a-b)*.7)];
                [stroke lineToPoint:NSMakePoint(x+radius*a*.7,y+radius*b*.7)];
                [stroke lineToPoint:NSMakePoint(x-radius*(a-b)*.7,y-radius*(a+b)*.7)];
            };
            auto checkmark = [&](double size) {
                [stroke moveToPoint:NSMakePoint(8-size,7.8)];
                [stroke lineToPoint:NSMakePoint(7.4,8-size*.65)];
                [stroke lineToPoint:NSMakePoint(8+size,8+size*.72)];
            };
            if ((kind >= Circle && kind <= CircleMinus) || kind == ForwardCircle) {
                NSBezierPath *circle = [NSBezierPath bezierPathWithOvalInRect:NSMakeRect(1.5,1.5,13,13)];
                circle.lineWidth = thickness;
                if (kind == CircleCheck || kind == CircleDown) {
                    if (kind == CircleCheck) checkmark(3.5); else chevron(8,8,3.1,Down);
                    CGMutablePathRef center = CGPathCreateMutable();
                    for (NSInteger i=0; i<stroke.elementCount; ++i) {
                        NSPoint point;
                        if ([stroke elementAtIndex:i associatedPoints:&point] == NSMoveToBezierPathElement)
                            CGPathMoveToPoint(center,NULL,point.x,point.y);
                        else CGPathAddLineToPoint(center,NULL,point.x,point.y);
                    }
                    CGPathRef outline = CGPathCreateCopyByStrokingPath(center,NULL,stroke.lineWidth,kCGLineCapRound,kCGLineJoinRound,10);
                    CGPathApply(outline,circle,[](void *object, const CGPathElement *element) {
                        NSBezierPath *destination = (NSBezierPath *)object;
                        const CGPoint *p = element->points;
                        switch (element->type) {
                            case kCGPathElementMoveToPoint: [destination moveToPoint:p[0]]; break;
                            case kCGPathElementAddLineToPoint: [destination lineToPoint:p[0]]; break;
                            case kCGPathElementAddCurveToPoint: [destination curveToPoint:p[2] controlPoint1:p[0] controlPoint2:p[1]]; break;
                            case kCGPathElementCloseSubpath: [destination closePath]; break;
                            default: break;
                        }
                    });
                    CGPathRelease(outline); CGPathRelease(center);
                    [stroke removeAllPoints];
                    circle.windingRule = NSEvenOddWindingRule;
                    [circle fill];
                } else if (kind == FilledCircle) [circle fill];
                else [circle stroke];
                if (kind == CirclePlus || kind == CircleMinus) {
                    line(4.7,8,11.3,8);
                    if (kind == CirclePlus) line(8,4.7,8,11.3);
                } else if (kind == ForwardCircle) {
                    line(5,5,11,11); line(11,11,7.2,11); line(11,11,11,7.2);
                }
            } else if (kind == Plus || kind == Minus) {
                line(3,8,13,8);
                if (kind == Plus) line(8,3,8,13);
            } else if (kind == Close) {
                line(4,4,12,12); line(4,12,12,4);
            } else if (kind == Check) checkmark(5);
            else if (kind >= Left && kind <= Down) chevron(8,8,4.6,kind);
            else if (kind == DoubleChevron) { chevron(8,11,3,Up); chevron(8,5,3,Down); }
            else if (kind == ArrowToLine) {
                line(2,8,11,8); chevron(9.5,8,2.7,Right); line(14,3,14,13);
            } else if (kind == PlusMinus) {
                line(1.5,10.5,6,10.5); line(3.75,8.25,3.75,12.75);
                line(6,3,11,13); line(10.5,5.5,14.5,5.5);
            } else if (kind == Search) {
                NSBezierPath *lens = [NSBezierPath bezierPathWithOvalInRect:NSMakeRect(2,6,8.5,8.5)];
                lens.lineWidth = thickness; [lens stroke]; line(9,7,13.5,2.5);
            } else if (kind == Ellipsis) {
                for (unsigned i=0;i<3;i++) [[NSBezierPath bezierPathWithOvalInRect:NSMakeRect(3+4*i-1,7,2,2)] fill];
            }
            [stroke stroke];
            return YES;
        }];
        [image setTemplate:YES];
        [image mineSetSymbolName:name configuration:configuration];
        if (!configuration) images[name] = image;
        return image;
    }
}

// Bitmap rows are top-down. Interpolate premultiplied channels so translucent
// edges keep their color when a Retina asset is drawn at its logical size.
static uint32_t sampleBitmap(MineCanvas image, double x, double y) {
    x = std::clamp(x - .5, 0., double(image.width - 1));
    y = std::clamp(image.height - y - .5, 0., double(image.height - 1));
    size_t left = (size_t)x, top = (size_t)y;
    size_t right = std::min(left + 1, size_t(image.width - 1));
    size_t bottom = std::min(top + 1, size_t(image.height - 1));
    // Fixed subpixel coordinates also make exact half-pixel samples independent
    // of rounding in the source/destination transform.
    unsigned wx = (unsigned)((x - left) * 256 + .5);
    unsigned wy = (unsigned)((y - top) * 256 + .5);
    const uint32_t a = image.pixels[top * image.width + left],
                   b = image.pixels[top * image.width + right];
    const uint32_t c = image.pixels[bottom * image.width + left],
                   d = image.pixels[bottom * image.width + right];
    if (!wx && !wy)
        return a;
    uint32_t result = 0;
    for (unsigned shift = 0; shift < 32; shift += 8) {
        unsigned up = ((a >> shift) & 255) * (256 - wx) + ((b >> shift) & 255) * wx;
        unsigned down = ((c >> shift) & 255) * (256 - wx) + ((d >> shift) & 255) * wx;
        result |= ((up * (256 - wy) + down * wy + 32768) >> 16) << shift;
    }
    return result;
}
// Stretch the middle while retaining the logical lengths of the two caps.
// Clamp filtering within each patch so a one-pixel center does not bleed into
// the fixed corners. Small destinations shrink the caps proportionally.
// Accept the local distance directly: dividing by the destination first and
// multiplying again can move an exact cap boundary into the adjacent patch.
static double capCoordinate(double position,double destination,double source,double first,double last,double texel,bool tile) {
    first=std::clamp(first,0.,source);last=std::clamp(last,0.,source-first);
    double a=first,b=last;
    if(a+b>destination){double scale=destination/(a+b);a*=scale;b*=scale;}
    double x=position,start,length,mapped;
    if(a>0 && x<a){start=0;length=first;mapped=x*first/a;}
    else if(b>0 && x>=destination-b){start=source-last;length=last;mapped=start+(x-destination+b)*last/b;}
    else {start=first;length=source-first-last;mapped=start+(tile && length>0 ? fmod(x-a,length) : (destination>a+b ? (x-a)*length/(destination-a-b) : 0));}
    double margin=std::min(texel*.5,length*.5);
    return std::clamp(mapped,start+margin,start+length-margin);
}
struct MineImageGPUCache { uint64_t image=0,version=0; };
static NSMutableDictionary *bundleImages, *registeredImages;
@implementation NSImage {
    NSString *_imageName;
    NSSize _size;
    NSGraphicsContext *_bitmap;
    int _pdf;
    NSData *_vectorData;
    BOOL (^_painter)(NSRect);
    BOOL _flippedPainter, _templateImage;
    uint64_t _bitmapVersion;
    std::map<uint64_t,MineImageGPUCache> _gpuImages;
    NSMutableArray<NSImageRep *> *_representations;
    NSString *_symbolName;
    NSImageSymbolConfiguration *_symbolConfiguration;
    NSString *_referencedFile;
    BOOL _referenceLoadAttempted, _referenceSizeExplicit;
}
- (void)setCapInsets:(NSEdgeInsets)insets {
    if(!isfinite(insets.top) || !isfinite(insets.left) || !isfinite(insets.bottom) || !isfinite(insets.right) ||
       insets.top<0 || insets.left<0 || insets.bottom<0 || insets.right<0)
        mineRaise(NSInvalidArgumentException,@"Invalid image cap insets");
    _capInsets=insets;
}
- (void)setResizingMode:(NSImageResizingMode)mode {
    if(mode!=NSImageResizingModeStretch && mode!=NSImageResizingModeTile)
        mineRaise(NSInvalidArgumentException,@"Invalid image resizing mode");
    _resizingMode=mode;
}
- (void)mineLoadReferencedImage {
    if (!_referencedFile || _referenceLoadAttempted) return;
    @synchronized(self) {
        if (_referenceLoadAttempted) return;
        _referenceLoadAttempted=YES;
        NSArray *representations=[NSImageRep imageRepsWithContentsOfFile:_referencedFile];
        if (!representations.count) return;
        _representations=[representations mutableCopy];
        NSImageRep *best=nil;
        for (NSImageRep *rep in representations)
            if (!best || rep.pixelsWide*rep.pixelsHigh>best.pixelsWide*best.pixelsHigh) best=rep;
        NSImage *source=[best mineImage];
        if (!_referenceSizeExplicit) _size=source.size;
        // Immutable decoded bitmap storage can be shared without another pixel
        // copy. Vector reps continue to rasterize at the requested draw scale.
        if (source && source->_bitmap && source->_pdf<0 && !source->_painter)
            _bitmap=[source->_bitmap retain];
        ++_bitmapVersion;
    }
}
- (NSSize)size { [self mineLoadReferencedImage];return _size; }
- (void)setSize:(NSSize)size { _size=size;_referenceSizeExplicit=YES; }
- (BOOL)isTemplate {
    return _templateImage;
}
- (void)setTemplate:(BOOL)value {
    _templateImage = value;
}
- (instancetype)init {
    if ((self = [super init])) {
        _pdf = -1;_bitmapVersion=1;
    }
    return self;
}
- (instancetype)initWithMineImageLiteralResourceName:(NSString *)name {
    NSImage *image = [[[self class] imageNamed:name] copy];
    if (!image) return [self initWithSize:NSZeroSize];
    [self release];
    return image;
}
- (instancetype)initWithSize:(NSSize)size {
    if ((self = [self init]))
        _size = size;
    return self;
}
- (NSArray<NSImageRep *> *)representations {
    [self mineLoadReferencedImage];
    if (!_representations && _vectorData) {
        _representations=[[NSImageRep mineRepsWithData:_vectorData all:YES] mutableCopy];
    } else if (!_representations && _bitmap) {
        // Callers can move these representations to another image. Share the
        // backing through an independent image so the rep never retains its owner.
        NSImage *backing=[[[NSImage alloc] initWithSize:_size] autorelease];
        backing->_bitmap=[_bitmap retain];
        NSBitmapImageRep *rep=[[[NSBitmapImageRep alloc] initWithMineImage:backing raster:_size] autorelease];
        if (rep) _representations=[[NSMutableArray alloc] initWithObjects:rep, nil];
    }
    return _representations ? [[_representations copy] autorelease] : @[];
}
- (void)addRepresentation:(NSImageRep *)representation {
    [self mineLoadReferencedImage];
    if(![representation isKindOfClass:NSImageRep.class])
        mineRaise(NSInvalidArgumentException,@"Expected an image representation");
    if(!_representations)_representations=[NSMutableArray new];
    if([_representations indexOfObjectIdenticalTo:representation]!=NSNotFound)return;
    [_representations addObject:representation];
    if(!drawable(_size))_size=representation.size;
    ++_bitmapVersion;
}
- (void)addRepresentations:(NSArray<NSImageRep *> *)representations {
    for(NSImageRep *representation in representations)[self addRepresentation:representation];
}
- (void)removeRepresentation:(NSImageRep *)representation {
    [self mineLoadReferencedImage];
    if([_representations indexOfObjectIdenticalTo:representation]==NSNotFound||!_representations)return;
    [_representations removeObjectIdenticalTo:representation];
    ++_bitmapVersion;
}
- (NSImageRep *)mineBestRepAtWidth:(CGFloat)width height:(CGFloat)height {
    NSImageRep *best=nil;
    double distance=INFINITY;
    for(NSImageRep *representation in _representations) {
        if(representation.pixelsWide<=0||representation.pixelsHigh<=0)continue;
        double error=fabs(log((double)representation.pixelsWide/width))+
                     fabs(log((double)representation.pixelsHigh/height));
        if(error<distance){distance=error;best=representation;}
    }
    return best;
}
- (NSImageRep *)bestRepresentationForRect:(NSRect)rect context:(NSGraphicsContext *)context hints:(NSDictionary *)hints {
    NSArray *reps=self.representations;
    if (reps.count<=1) return reps.firstObject;
    if (NSIsEmptyRect(rect)) rect=(NSRect){NSZeroPoint,self.size};
    NSSize size=rect.size;
    if (context) {
        auto t=context.mineCanvas.transform;
        size.width*=hypot(t.m11,t.m12);
        size.height*=hypot(t.m21,t.m22);
    }
    return [self mineBestRepAtWidth:size.width height:size.height] ?: reps.firstObject;
}
- (BOOL)hitTestRect:(NSRect)testRect withImageDestinationRect:(NSRect)imageRect
            context:(NSGraphicsContext *)context hints:(NSDictionary<NSImageHintKey, id> *)hints flipped:(BOOL)flipped {
    if (!drawable(imageRect.size) || !isfinite(NSMaxX(imageRect)) || !isfinite(NSMaxY(imageRect)))
        return NO;
    NSRect overlap = NSIntersectionRect(testRect, imageRect);
    if (NSIsEmptyRect(overlap))
        return NO;

    NSImageRep *representation = [self bestRepresentationForRect:imageRect context:context hints:hints];
    if (![representation isKindOfClass:NSBitmapImageRep.class])
        return representation != nil || self.valid;
    NSBitmapImageRep *bitmap = (NSBitmapImageRep *)representation;
    NSInteger width = bitmap.pixelsWide, height = bitmap.pixelsHigh;
    if (width <= 0 || height <= 0) return NO;
    if (!bitmap.hasAlpha) return YES;

    CGFloat xScale = width / NSWidth(imageRect), yScale = height / NSHeight(imageRect);
    CGFloat left = (NSMinX(overlap) - NSMinX(imageRect)) * xScale;
    CGFloat right = (NSMaxX(overlap) - NSMinX(imageRect)) * xScale;
    CGFloat top = (flipped ? NSMinY(overlap) - NSMinY(imageRect) : NSMaxY(imageRect) - NSMaxY(overlap)) * yScale;
    CGFloat bottom = (flipped ? NSMaxY(overlap) - NSMinY(imageRect) : NSMaxY(imageRect) - NSMinY(overlap)) * yScale;
    NSInteger firstColumn = std::clamp<NSInteger>((NSInteger)floor(left), 0, width);
    NSInteger firstRow = std::clamp<NSInteger>((NSInteger)floor(top), 0, height);
    NSInteger lastColumn = std::clamp<NSInteger>((NSInteger)ceil(right), 0, width);
    NSInteger lastRow = std::clamp<NSInteger>((NSInteger)ceil(bottom), 0, height);
    return [bitmap mineHasVisiblePixelsFromColumn:firstColumn toColumn:lastColumn fromRow:firstRow toRow:lastRow];
}
- (NSGraphicsContext *)mineRepresentationAtWidth:(int)width height:(int)height {
    NSImage *image=[[self mineBestRepAtWidth:width height:height] mineImage];
    return image!=self ? [image mineBitmapAtWidth:width height:height] : nil;
}
- (instancetype)initWithCGImage:(CGImageRef)image size:(NSSize)size {
    if (!(self = [self init]))
        return nil;
    size_t width = CGImageGetWidth(image), height = CGImageGetHeight(image);
    if (size.width == 0 && size.height == 0)
        size = NSMakeSize(width, height);
    if (!image || !drawable(NSMakeSize(width, height)) || !drawable(size)) {
        [self release];
        return nil;
    }
    size_t length = 0;
    unsigned char *rgba = mine_cgimage_copy_rgba8(image, &length);
    if (!rgba) {
        [self release];
        return nil;
    }
    auto *pixels = reinterpret_cast<uint32_t *>(rgba);
    for (size_t i = 0; i < length / 4; ++i) {
        const unsigned char *sample = rgba + i * 4;
        unsigned alpha = sample[3];
        unsigned red = (sample[0] * alpha + 127) / 255;
        unsigned green = (sample[1] * alpha + 127) / 255;
        unsigned blue = (sample[2] * alpha + 127) / 255;
        pixels[i] = (alpha << 24) | (red << 16) | (green << 8) | blue;
    }
    _bitmap = [[NSGraphicsContext mineContextWithPixels:pixels width:width height:height] retain];
    _size = size;
    return self;
}
- (instancetype)initWithData:(NSData *)data {
    if (!(self = [self init]))
        return nil;
    if (data.length >= 5 && !memcmp(data.bytes, "%PDF-", 5)) {
        struct mine_pdf_info info;
        _pdf = mine_pdf_open(data.bytes, data.length, &info);
        if (_pdf >= 0) {
            _size = NSMakeSize(info.boxes[1][2], info.boxes[1][3]);
            if (info.rotation % 180)
                std::swap(_size.width, _size.height);
            _vectorData = [data copy];
            if (drawable(_size))
                return self;
        }
    } else {
        int w, h;
        uint32_t *pixels = mineDecodeBitmap(data.bytes, data.length, &w, &h);

        if (pixels) {
            _size = NSMakeSize(w, h);
            _bitmap = [[NSGraphicsContext mineContextWithPixels:pixels width:w height:h] retain];
            return self;
        }
    }
    [self release];
    return nil;
}
- (instancetype)initWithCoder:(NSCoder *)coder {
    if(!(self=[self init]))return nil;
    @try {
        NSArray *reps=[coder decodeObjectForKey:@"NSReps"];
        if(![reps isKindOfClass:NSArray.class])mineRaise(NSInvalidUnarchiveOperationException,@"Image archive has no supported representations");
        NSImageRep *best=nil;NSUInteger area=0;
        for(id entry in reps) {
            id rep=[entry isKindOfClass:NSArray.class] ? [entry lastObject] : entry;
            if([rep isKindOfClass:NSBitmapImageRep.class] && (NSUInteger)[rep pixelsWide]*[rep pixelsHigh]>area) {
                best=rep;area=(NSUInteger)[rep pixelsWide]*[rep pixelsHigh];
            }
        }
        if(!best)mineRaise(NSInvalidUnarchiveOperationException,@"No supported bitmap representation in image archive");
        NSImage *image=[best mineImage];_size=image.size;_bitmap=[image->_bitmap retain];
        if([coder containsValueForKey:@"NSSize"]) {
            NSSize size=[coder decodeSizeForKey:@"NSSize"];
            if(!drawable(size))mineRaise(NSInvalidUnarchiveOperationException,@"Invalid archived image size");
            _size=size;
        }
        if([coder containsValueForKey:@"NSResizingMode"])self.resizingMode=[coder decodeIntegerForKey:@"NSResizingMode"];
    } @catch(id error) { [self release];@throw; }
    return self;
}
- (instancetype)initWithContentsOfFile:(NSString *)path {
    return [self initWithData:[NSData dataWithContentsOfFile:path]];
}
- (instancetype)initByReferencingFile:(NSString *)path {
    if (!path.length) { [self release];return nil; }
    if (!(self=[self init])) return nil;
    NSString *absolute=path.isAbsolutePath ? path :
        [NSFileManager.defaultManager.currentDirectoryPath stringByAppendingPathComponent:path];
    _referencedFile=[absolute copy];
    return self;
}
- (instancetype)initWithContentsOfURL:(NSURL *)url {
    return [self initWithData:[NSData dataWithContentsOfURL:url]];
}
+ (instancetype)imageNamed:(NSString *)name {
    if (!name.length) return nil;
    @synchronized(NSImage.class) {
        return [[registeredImages[name] retain] autorelease] ?: [self mineImageNamed:name inBundle:NSBundle.mainBundle];
    }
}
- (NSString *)name {
    @synchronized(NSImage.class) { return [[_imageName retain] autorelease]; }
}
- (BOOL)setName:(NSString *)name {
    @synchronized(NSImage.class) {
        if ([name isEqual:_imageName] || (!name && !_imageName)) return YES;
        if (name && (registeredImages[name] || bundleImages[@[NSBundle.mainBundle.bundlePath ?: @"", name, @YES]]))
            return NO;
        if (!registeredImages) registeredImages = [NSMutableDictionary new];
        [[self retain] autorelease];
        if (_imageName && registeredImages[_imageName] == self)
            [registeredImages removeObjectForKey:_imageName];
        for (id key in [bundleImages allKeysForObject:self])
            [bundleImages removeObjectForKey:key];
        [_imageName release];
        _imageName = [name copy];
        if (name) registeredImages[name] = self;
        return YES;
    }
}
+ (instancetype)imageWithSystemSymbolName:(NSString *)name accessibilityDescription:(NSString *)description {
    (void)description;
    return name.length ? systemSymbol(name,nil) : nil;
}
- (void)mineSetSymbolName:(NSString *)name configuration:(NSImageSymbolConfiguration *)configuration {
    _symbolName = [name copy];
    _symbolConfiguration = [configuration copy];
}
- (instancetype)imageWithSymbolConfiguration:(NSImageSymbolConfiguration *)configuration {
    if (!_symbolName || ![configuration isKindOfClass:NSImageSymbolConfiguration.class]) return nil;
    NSImageSymbolConfiguration *merged = _symbolConfiguration
        ? [_symbolConfiguration configurationByApplyingConfiguration:configuration] : configuration;
    NSImage *result = systemSymbol(_symbolName,merged);
    [result setTemplate:self.isTemplate];
    return result;
}
+ (instancetype)mineImageNamed:(NSString *)name inBundle:(NSBundle *)bundle {
    return [self mineImageNamed:name inBundle:bundle allowSystemImages:YES];
}
+ (instancetype)mineImageNamed:(NSString *)name inBundle:(NSBundle *)bundle allowSystemImages:(BOOL)system {
    if (!name.length)
        return nil;
    @synchronized(NSImage.class) {
        if (!bundleImages)
            bundleImages = [NSMutableDictionary new];
        NSArray *key = @[ bundle.bundlePath ?: @"", name, @(system) ];
        NSImage *image = bundleImages[key];
        if (image)
            return image;
        NSString *stem=name.stringByDeletingPathExtension;
        for (NSString *ext in bundleImageExtensions(name)) {
            for (NSString *candidate in bundleImageNames(name,ext,YES)) {
                NSString *path = [bundle pathForResource:candidate ofType:ext];
                if (!path)continue;
                image = [[[self alloc] initWithContentsOfFile:path] autorelease];
                if (!image)continue;
                if ([candidate.stringByDeletingPathExtension hasSuffix:@"@2x"])
                    image.size = NSMakeSize(image.size.width / 2, image.size.height / 2);
                NSString *logicalStem=[stem hasSuffix:@"@2x"] ? [stem substringToIndex:stem.length-3] : stem;
                [image setTemplate:[logicalStem hasSuffix:@"Template"]];
                break;
            }
            if(image)break;
        }
        if(!image)image=mineCatalogImage(bundle,name);
        if(system && !image && [name isEqual:@"NSApplicationIcon"]){
            NSBundle *application=NSBundle.mainBundle;
            NSString *icon=[application objectForInfoDictionaryKey:@"CFBundleIconFile"];
            NSImage *original=icon && ![icon isEqual:name] ? [self mineImageNamed:icon inBundle:application] : nil;
            image=original ? [[original copy] autorelease] : [NSWorkspace.sharedWorkspace iconForFile:application.executablePath ?: application.bundlePath];
        }
        if(system && !image)image=standardSymbol(name);
        if(system && !image)image=additionalStandardSymbol(name);
        if (system && !image) {
            for (NSBundle *framework in NSBundle.allFrameworks) {
                if (framework==bundle) continue;
                image=mineCatalogImage(framework,name);
                if (image) break;
            }
        }
        if(image) {
            if (!image->_imageName) image->_imageName = [name copy];
            bundleImages[key]=image;
        }
        return image;
    }
}
+ (instancetype)imageWithSize:(NSSize)size
                      flipped:(BOOL)flipped
               drawingHandler:(BOOL (^)(NSRect))handler {
    if (!handler || !drawable(size))
        return nil;
    NSImage *image = [[[self alloc] initWithSize:size] autorelease];
    image->_flippedPainter = flipped;
    image->_painter = Block_copy(handler);
    return image;
}
- (CGImageRef)CGImageForProposedRect:(NSRect *)rect context:(NSGraphicsContext *)context hints:(NSDictionary *)hints {
    [self mineLoadReferencedImage];
    if (_referencedFile && !_bitmap && !_representations.count) return NULL;
    NSSize raster=rect && !NSIsEmptyRect(*rect) ? rect->size : _size;
    if (context) {
        auto transform=context.mineCanvas.transform;
        raster.width*=hypot(transform.m11,transform.m12);
        raster.height*=hypot(transform.m21,transform.m22);
    }
    NSBitmapImageRep *rep=[[[NSBitmapImageRep alloc] initWithMineImage:self raster:raster] autorelease];
    return rep.CGImage;
}
- (CGFloat)recommendedLayerContentsScale:(CGFloat)preferred {
    [self mineLoadReferencedImage];
    if (!(preferred>0) || !isfinite(preferred)) preferred=NSScreen.mainScreen.backingScaleFactor ?: 1;
    if (_pdf>=0 || _painter || !drawable(_size)) return preferred;
    CGFloat available=0;
    if (_bitmap) {
        MineCanvas canvas=_bitmap.mineCanvas;
        available=fmin(canvas.width/_size.width,canvas.height/_size.height);
    }
    for (NSImageRep *rep in _representations) {
        NSImage *source=[rep mineImage];
        if (source && (source->_pdf>=0 || source->_painter)) return preferred;
        available=fmax(available,fmin(rep.pixelsWide/_size.width,rep.pixelsHigh/_size.height));
    }
    return available>0 ? fmin(preferred,available) : preferred;
}
- (id)layerContentsForContentsScale:(CGFloat)scale {
    scale=[self recommendedLayerContentsScale:scale];
    NSRect raster=NSMakeRect(0,0,_size.width*scale,_size.height*scale);
    return (id)[self CGImageForProposedRect:&raster context:nil hints:nil];
}
- (NSData *)TIFFRepresentation {
    [self mineLoadReferencedImage];
    if (_referencedFile && !_bitmap && !_representations.count) return nil;
    NSBitmapImageRep *rep=[[[NSBitmapImageRep alloc] initWithMineImage:self raster:_size] autorelease];
    return [rep TIFFRepresentation];
}
- (BOOL)isValid {
    [self mineLoadReferencedImage];
    return drawable(_size) && (!_referencedFile || _bitmap || _representations.count);
}
- (NSGraphicsContext *)mineBitmapAtWidth:(int)w height:(int)h {
    [self mineLoadReferencedImage];
    if (_referencedFile && !_bitmap && !_representations.count) return nil;
    if (_bitmap && _pdf < 0 && !_painter)
        return _bitmap;
    if (!drawable(NSMakeSize(w, h)))
        return nil;
    if(_representations.count&&_pdf<0&&!_painter) {
        NSGraphicsContext *representation=[self mineRepresentationAtWidth:w height:h];
        if(representation) {
            // Image reps can expose mutable bytes. The compositor must update
            // its cached upload when drawing one of these representations.
            ++_bitmapVersion;
            return representation;
        }
    }
    if (_bitmap && _bitmap.mineCanvas.width == (unsigned)w &&
        _bitmap.mineCanvas.height == (unsigned)h)
        return _bitmap;
    uint32_t *pixels = (uint32_t *)calloc((size_t)w * h, 4);
    if (!pixels)
        return nil;
    NSGraphicsContext *ctx = [NSGraphicsContext mineContextWithPixels:pixels width:w height:h];
    if (_pdf >= 0 && mine_pdf_raster(_pdf, 0, w, h, pixels))
        return nil;
    if (_painter) {
        [NSGraphicsContext saveGraphicsState];
        @try {
            [NSGraphicsContext setCurrentContext:ctx];
            [ctx mineSetTransform:{w / _size.width, 0, 0, (_flippedPainter ? -h : h) / _size.height,
                                   0, _flippedPainter ? (double)h : 0}
                           append:NO];
            if (!_painter((NSRect){NSZeroPoint, _size}))
                return nil;
        } @finally {
            [NSGraphicsContext restoreGraphicsState];
        }
    }
    [_bitmap release];
    _bitmap = [ctx retain];
    ++_bitmapVersion;
    return ctx;
}
- (void)lockFocus {
    [self lockFocusFlipped:NO];
}
- (void)lockFocusFlipped:(BOOL)flipped {
    [self mineLoadReferencedImage];
    if (!drawable(_size))
        mineRaise(NSInvalidArgumentException, @"Invalid image size");
    NSGraphicsContext *ctx = [self mineBitmapAtWidth:(int)ceil(_size.width)
                                              height:(int)ceil(_size.height)];
    if (!ctx)
        mineRaise(NSInternalInconsistencyException, @"Could not create image bitmap");
    if(ctx!=_bitmap) {
        MineCanvas source=ctx.mineCanvas;
        size_t bytes=source.width*source.height*sizeof(uint32_t);
        uint32_t *pixels=(uint32_t *)malloc(bytes);
        if(!pixels)mineRaise(NSInternalInconsistencyException,@"Could not copy image representation");
        memcpy(pixels,source.pixels,bytes);
        _bitmap=[[NSGraphicsContext mineContextWithPixels:pixels width:source.width height:source.height] retain];
        ctx=_bitmap;
    }
    if (_pdf >= 0) {
        mine_pdf_close(_pdf);
        _pdf = -1;
        [_vectorData release];
        _vectorData = nil;
    }
    if (_painter) {
        Block_release(_painter);
        _painter = nil;
    }
    [_symbolName release];
    _symbolName = nil;
    [_symbolConfiguration release];
    _symbolConfiguration = nil;
    [NSGraphicsContext saveGraphicsState];
    [ctx saveGraphicsState];
    [NSGraphicsContext setCurrentContext:ctx];
    MineCanvas c = ctx.mineCanvas;
    const CGFloat scaleY = c.height / _size.height;
    [ctx mineSetFlipped:flipped];
    [ctx mineSetTransform:{c.width / _size.width, 0, 0, flipped ? -scaleY : scaleY,
                           0, flipped ? (CGFloat)c.height : 0} append:NO];
}
+ (instancetype)mineImageWithPremultipliedPixels:(const uint32_t *)pixels width:(NSUInteger)width height:(NSUInteger)height {
    if (!pixels || !drawable(NSMakeSize(width,height))) return nil;
    NSImage *image=[[[self alloc] initWithSize:NSMakeSize(width,height)] autorelease];
    NSGraphicsContext *bitmap=[image mineBitmapAtWidth:(int)width height:(int)height];
    if (!bitmap) return nil;
    memcpy(bitmap.mineCanvas.pixels,pixels,width*height*sizeof(*pixels));
    return image;
}
- (NSImage *)mineAtlasImageAtX:(NSUInteger)x bottom:(NSUInteger)y width:(NSUInteger)width height:(NSUInteger)height {
    if (!_bitmap || !width || !height) return nil;
    MineCanvas src=_bitmap.mineCanvas;
    if (x>NSUInteger(src.width) || y>NSUInteger(src.height) || width>src.width-x || height>src.height-y) return nil;
    // CoreUI atlas links count pixels from the bottom. The decoded scanlines
    // start at the top, including inside the extracted image.
    NSUInteger topRow = src.height - y - height;
    NSImage *part=[[[NSImage alloc] initWithSize:NSMakeSize(width,height)] autorelease];
    NSGraphicsContext *bitmap=[part mineBitmapAtWidth:(int)width height:(int)height];
    if (!bitmap) return nil;
    uint32_t *pixels=bitmap.mineCanvas.pixels;
    for (NSUInteger row=0;row<height;++row)
        memcpy(pixels+row*width,src.pixels+(topRow+row)*src.width+x,width*sizeof(*pixels));
    return part;
}
- (void)unlockFocus {
    if (!_bitmap || NSGraphicsContext.currentContext != _bitmap)
        mineRaise(NSInternalInconsistencyException, @"Image does not have drawing focus");
    [_bitmap restoreGraphicsState];
    [NSGraphicsContext restoreGraphicsState];
    ++_bitmapVersion;
}
- (NSUInteger)mineLayerContentsVersion { return _bitmapVersion; }
- (void)recache {
    if (_referencedFile) {
        _referenceLoadAttempted=NO;
        [_bitmap release];_bitmap=nil;
        [_representations release];_representations=nil;
        if (!_referenceSizeExplicit) _size=NSZeroSize;
    }
    // Bitmap contents may have been changed through focus; vector/painter
    // sources are regenerated lazily at the next requested resource size.
    if(_pdf>=0 || _painter){[_bitmap release];_bitmap=nil;}
    ++_bitmapVersion;
}
- (BOOL)mineDrawGPU:(NSGraphicsContext *)context canvas:(MineCanvas)canvas image:(MineCanvas)image
       destination:(NSRect)destination source:(NSRect)source operation:(NSCompositingOperation)operation
             alpha:(CGFloat)alpha invert:(BOOL)invert linear:(BOOL)linear tilePeriod:(NSSize)period {
    if(canvas.mask){[context mineRequireCPU:@"CPU image clip mask on GPU target"];return NO;}
    uint64_t handle=0;
    @synchronized(self) {
        auto &cache=_gpuImages[canvas.gpu];
        if(cache.version!=_bitmapVersion || !cache.image) {
            uint64_t uploaded=mine_ui_gpu_image_upload(canvas.gpu,cache.image,_bitmapVersion,
                image.width,image.height,image.width*sizeof(uint32_t),image.pixels);
            if(!uploaded){[context mineRequireCPU:@"GPU image upload failed"];return NO;}
            cache.image=uploaded;cache.version=_bitmapVersion;
        }
        handle=cache.image;
    }
    uint32_t blend=operation==NSCompositeCopy ? MINE_UI_COPY : operation==NSCompositeClear ? MINE_UI_CLEAR : MINE_UI_SOURCE_OVER;
    auto state=mineGPUState(canvas,0xffffffff,blend);
    const float opacity=(float)std::min(1.,alpha);
    bool cap=NSEqualRects(source,(NSRect){NSZeroPoint,_size}) &&
        (_capInsets.left || _capInsets.right || _capInsets.top || _capInsets.bottom || _resizingMode==NSImageResizingModeTile);
    struct mine_ui_gpu_slices slices={};
    slices.image_width=_size.width;slices.image_height=_size.height;
    slices.left=_capInsets.left;slices.bottom=_capInsets.bottom;
    slices.right=_capInsets.right;slices.top=_capInsets.top;
    slices.tile=_resizingMode==NSImageResizingModeTile;
    slices.source={source.origin.x,source.origin.y,source.size.width,source.size.height};
    slices.sliced=cap;
    if(period.width>0) {
        // Reuse the same resident texture for the entire tiled region. A period
        // equal to the destination on either axis stretches that axis once.
        slices.image_width=period.width;slices.image_height=period.height;
        slices.left=slices.bottom=slices.right=slices.top=0;
        slices.sliced=slices.tile=1;
    }
    struct mine_ui_gpu_rect to={destination.origin.x,destination.origin.y,destination.size.width,destination.size.height};
    if(mine_ui_gpu_image_sliced(canvas.gpu,&state,handle,&to,opacity,invert,linear,&slices)) {
        [context mineRequireCPU:@"GPU image sliced drawing failed"];return NO;
    }
    return YES;
}

- (void)drawInRect:(NSRect)rect {
    [self drawInRect:rect fromRect:NSZeroRect operation:NSCompositeSourceOver fraction:1];
}
- (void)drawAtPoint:(NSPoint)point fromRect:(NSRect)src operation:(NSCompositingOperation)op fraction:(CGFloat)fraction {
    NSSize size = NSEqualRects(src, NSZeroRect) ? self.size : src.size;
    [self drawInRect:(NSRect){point, size} fromRect:src operation:op fraction:fraction respectFlipped:NO hints:nil];
}
- (void)drawInRect:(NSRect)rect
          fromRect:(NSRect)src
         operation:(NSCompositingOperation)op
          fraction:(CGFloat)fraction {
    [self drawInRect:rect fromRect:src operation:op fraction:fraction respectFlipped:YES hints:nil];
}
- (void)drawInRect:(NSRect)dst
          fromRect:(NSRect)src
         operation:(NSCompositingOperation)op
          fraction:(CGFloat)alpha
    respectFlipped:(BOOL)respect
             hints:(NSDictionary *)hints {
    [self mineDrawInRect:dst source:src operation:op alpha:alpha flipped:respect hints:hints tilePeriod:NSZeroSize];
}
- (void)mineDrawMaskInRect:(NSRect)rect {
    [self mineLoadReferencedImage];
    NSGraphicsContext *context = NSGraphicsContext.currentContext;
    BOOL sliced = _capInsets.left || _capInsets.right || _capInsets.top || _capInsets.bottom ||
                  _resizingMode == NSImageResizingModeTile;
    if (!_painter || _bitmap || !context.mineCanvas.gpu || !drawable(_size) ||
        (sliced && !NSEqualSizes(rect.size, _size))) {
        [self drawInRect:rect fromRect:NSZeroRect operation:NSCompositeCopy fraction:1];
        return;
    }
    // The mask attachment is transparent and private to the effect. Replay a
    // procedural image into it directly, at its destination scale and origin.
    // Other image representations keep their normal sampling and cache policy.
    BOOL flipped = _flippedPainter != context.isFlipped;
    [context saveGraphicsState];
    @try {
        NSRectClip(rect);
        [context mineSetTransform:{rect.size.width / _size.width, 0, 0,
            (flipped ? -rect.size.height : rect.size.height) / _size.height,
            rect.origin.x, flipped ? NSMaxY(rect) : rect.origin.y} append:YES];
        if (!_painter((NSRect){NSZeroPoint, _size})) {
            [NSColor.clearColor setFill];
            NSRectFillUsingOperation((NSRect){NSZeroPoint, _size},NSCompositeCopy);
        }
    } @finally {
        [context restoreGraphicsState];
    }
}
- (void)mineDrawInRect:(NSRect)dst source:(NSRect)src operation:(NSCompositingOperation)op
                  alpha:(CGFloat)alpha flipped:(BOOL)respect hints:(NSDictionary *)hints tilePeriod:(NSSize)period {
    [self mineLoadReferencedImage];
    if (_referencedFile && !_bitmap && !_representations.count) return;
    NSGraphicsContext *ctx = NSGraphicsContext.currentContext;
    if (!ctx || NSIsEmptyRect(dst) || !drawable(_size) || !(alpha > 0))
        return;
    if (op > 27)
        mineRaise(NSInvalidArgumentException, @"Unsupported image compositing operation");
    if (op != NSCompositeCopy && op != NSCompositeSourceOver && op != NSCompositeClear)
        op = NSCompositeSourceOver;
    if (NSEqualRects(src, NSZeroRect))
        src = (NSRect){NSZeroPoint, _size};
    if (NSIsEmptyRect(src))
        return;
    if(op!=NSCompositeClear) {
        if ([ctx mineDrawWithFocusRing:^{ [self mineDrawInRect:dst source:src operation:op alpha:alpha flipped:respect hints:hints tilePeriod:period]; }
                                    outline:nil]) return;
        [ctx mineShadowForDrawing:^{ [self mineDrawInRect:dst source:src operation:op alpha:alpha flipped:respect hints:hints tilePeriod:period]; }];
    }
    MineCanvas c = ctx.mineCanvas;
    auto t = c.transform;
    if (t.m11 * t.m22 == t.m12 * t.m21)
        return;
    bool repeated=period.width>0 && period.height>0;
    NSSize rasterSize = _size;
    NSSize drawnSize = repeated ? period : dst.size;
    if (_pdf >= 0 || _painter) {
        rasterSize = NSMakeSize(ceil(_size.width * drawnSize.width / src.size.width *
                                     sqrt(t.m11 * t.m11 + t.m12 * t.m12)),
                                ceil(_size.height * drawnSize.height / src.size.height *
                                     sqrt(t.m21 * t.m21 + t.m22 * t.m22)));
        if (!drawable(rasterSize))
            rasterSize = _size;
    }
    NSGraphicsContext *bitmap = [self mineBitmapAtWidth:(int)ceil(rasterSize.width)
                                                 height:(int)ceil(rasterSize.height)];
    if (!bitmap)
        return;
    MineCanvas image = bitmap.mineCanvas;
    BOOL linear=[hints[NSImageHintInterpolation] unsignedIntegerValue]!=NSImageInterpolationNone;
    CGContextRef destination = [ctx mineActiveQuartzTarget];
    if (destination) {
        CGImageRef source = CGBitmapContextCreateImage(bitmap.CGContext);
        if (!source) return;
        CGContextSaveGState(destination);
        @try {
            CGContextClipToRect(destination, dst);
            CGContextSetBlendMode(destination, op == NSCompositeCopy ? kCGBlendModeCopy :
                                  op == NSCompositeClear ? kCGBlendModeClear : kCGBlendModeNormal);
            if (alpha < 1) CGContextSetAlpha(destination, alpha);
            if (!linear) CGContextSetInterpolationQuality(destination, kCGInterpolationNone);
            if (respect && ctx.isFlipped) {
                CGContextTranslateCTM(destination, 0, NSMinY(dst) + NSMaxY(dst));
                CGContextScaleCTM(destination, 1, -1);
            }
            if (repeated) {
                CGContextDrawTiledImage(destination, (CGRect){dst.origin, period}, source);
            } else {
                CGFloat scaleX = dst.size.width / src.size.width, scaleY = dst.size.height / src.size.height;
                CGRect fullImage = CGRectMake(dst.origin.x - src.origin.x * scaleX,
                                             dst.origin.y - src.origin.y * scaleY,
                                             _size.width * scaleX, _size.height * scaleY);
                CGContextDrawImage(destination, fullImage, source);
            }
        } @finally {
            CGContextRestoreGState(destination);
            CGImageRelease(source);
        }
        return;
    }
    if(c.gpu) {
        [ctx saveGraphicsState];
        @try {
            NSRectClip(dst);c=ctx.mineCanvas;
            if(!ctx.mineGPUFailure)[self mineDrawGPU:ctx canvas:c image:image destination:dst source:src
                operation:op alpha:alpha invert:respect && ctx.isFlipped linear:linear tilePeriod:period];
        } @finally { [ctx restoreGraphicsState]; }
        return;
    }
    NSAffineTransform *inverse = [NSAffineTransform transform];
    inverse.transformStruct = t;
    [inverse invert];
    auto map = inverse.transformStruct;
    [ctx saveGraphicsState];
    @try {
        NSRectClip(dst);
        c = ctx.mineCanvas;
        NSRect clip = NSIntersectionRect(c.baseClip, c.clip);
        bool invert = respect && ctx.isFlipped;
        // Copy aligned backing-resolution rows without transforming each
        // pixel. A 2x bitmap uses the same four-sample bilinear average as the
        // general path, with integer arithmetic instead of per-pixel mapping.
        NSPoint corner = mineTransformPoint(t, dst.origin);
        double deviceWidth = t.m11 * dst.size.width, deviceHeight = t.m22 * dst.size.height;
        double bottom = std::min(corner.y, corner.y + deviceHeight);
        auto integral = [](double n) { return std::abs(n - std::round(n)) < 1e-8; };
        bool plainBitmap = !repeated && !_capInsets.left && !_capInsets.right && !_capInsets.top &&
                           !_capInsets.bottom && _resizingMode != NSImageResizingModeTile;
        // Constant bitmaps stay constant under filtering, cap stretching and
        // tiling. Fill their device rows without a per-pixel inverse
        // transform and bilinear lookup (common for small background assets).
        if (!c.mask && c.pixels != image.pixels && !t.m12 && !t.m21 &&
            NSEqualRects(src, (NSRect){NSZeroPoint, _size}) &&
            std::all_of(image.pixels + 1, image.pixels + image.width * image.height,
                        [first=image.pixels[0]](uint32_t p) { return p==first; })) {
            int left=std::max(0,(int)floor(NSMinX(clip))),right=std::min((int)c.width,(int)ceil(NSMaxX(clip))),
                low=std::max(0,(int)floor(NSMinY(clip))),high=std::min((int)c.height,(int)ceil(NSMaxY(clip)));
            left=std::max(left,(int)floor(std::min(corner.x,corner.x+deviceWidth)));
            right=std::min(right,(int)ceil(std::max(corner.x,corner.x+deviceWidth)));
            low=std::max(low,(int)floor(bottom));
            high=std::min(high,(int)ceil(bottom+std::abs(deviceHeight)));
            if(plainBitmap) {
                // Match the general sampler at fractional and reversed edges.
                auto validX=[&](int x) {
                    double p=mineTransformPoint(map,NSMakePoint(x+.5,.5)).x;
                    double ix=(src.origin.x+(p-dst.origin.x)/dst.size.width*src.size.width)*image.width/_size.width;
                    return ix>=0 && ix<image.width;
                };
                auto validY=[&](int y) {
                    double p=mineTransformPoint(map,NSMakePoint(.5,y+.5)).y;
                    double v=(p-dst.origin.y)/dst.size.height;
                    double iy=(src.origin.y+(invert ? 1-v : v)*src.size.height)*image.height/_size.height;
                    return iy>=0 && iy<image.height;
                };
                while(left<right && !validX(left))++left;
                while(left<right && !validX(right-1))--right;
                while(low<high && !validY(low))++low;
                while(low<high && !validY(high-1))--high;
            }
            uint32_t source=op==NSCompositeClear ? 0 : image.pixels[0];
            unsigned weight=(unsigned)(255*std::min(1.,alpha)+.5);
            for(int y=low;y<high && right>left;++y) {
                uint32_t *row=c.pixels+(c.height-1-y)*c.width+left;
                if(weight==255 && (op!=NSCompositeSourceOver || (source>>24)==255))
                    std::fill(row,row+(right-left),source);
                else for(int x=0;x<right-left;++x)
                    row[x]=mine::path::composite(row[x],source,weight,op!=NSCompositeSourceOver);
            }
            return;
        }
        unsigned ratio = std::abs(deviceWidth - image.width) < 1e-8 &&
                                 std::abs(std::abs(deviceHeight) - image.height) < 1e-8 ? 1 :
                         std::abs(2 * deviceWidth - image.width) < 1e-8 &&
                                 std::abs(2 * std::abs(deviceHeight) - image.height) < 1e-8 ? 2 : 0;
        if (!c.mask && c.pixels != image.pixels && !t.m12 && !t.m21 && alpha >= 1 &&
            plainBitmap && NSEqualRects(src, (NSRect){NSZeroPoint, _size}) &&
            ratio && (linear || ratio==1) && integral(corner.x) && integral(bottom) &&
            integral(deviceWidth) && integral(deviceHeight)) {
            int left = std::max(0, (int)floor(NSMinX(clip))),
                right = std::min((int)c.width, (int)ceil(NSMaxX(clip))),
                low = std::max(0, (int)floor(NSMinY(clip))),
                high = std::min((int)c.height, (int)ceil(NSMaxY(clip)));
            int originX = (int)std::round(corner.x), originY = (int)std::round(bottom);
            left = std::max(left, originX);
            right = std::min(right, originX + (int)image.width / (int)ratio);
            low = std::max(low, originY);
            high = std::min(high, originY + (int)image.height / (int)ratio);
            bool bottomUp = (deviceHeight > 0) != invert;
            std::vector<uint32_t> filtered(ratio == 2 && right > left ? right - left : 0);
            for (int y = low; y < high && right > left; ++y) {
                uint32_t *target = c.pixels + (c.height - 1 - y) * c.width + left;
                size_t sourceRow = bottomUp ? image.height - ratio * (y - originY + 1) : ratio * (y - originY);
                const uint32_t *source = image.pixels + sourceRow * image.width + ratio * (left - originX);
                size_t count = right - left;
                if (ratio == 2) {
                    for (size_t x = 0; x < count; ++x) {
                        uint32_t a = source[2*x], b = source[2*x+1],
                                 d = source[image.width+2*x], e = source[image.width+2*x+1];
                        const uint32_t lanes = 0x00ff00ff;
                        uint32_t rb = ((a & lanes) + (b & lanes) + (d & lanes) + (e & lanes) + 0x00020002) >> 2;
                        uint32_t ag = (((a >> 8) & lanes) + ((b >> 8) & lanes) +
                                       ((d >> 8) & lanes) + ((e >> 8) & lanes) + 0x00020002) >> 2;
                        filtered[x] = (rb & lanes) | ((ag & lanes) << 8);
                    }
                    source = filtered.data();
                }
                if (op == NSCompositeClear)
                    memset(target, 0, count * sizeof(*target));
                else if (op == NSCompositeCopy ||
                         std::all_of(source, source + count, [](uint32_t p) { return (p >> 24) == 255; }))
                    memcpy(target, source, count * sizeof(*target));
                else
                    for (size_t x = 0; x < count; ++x)
                        target[x] = mine::path::composite(target[x], source[x], 255, false);
            }
            return;
        }
        for (int y = floor(NSMinY(clip)); y < ceil(NSMaxY(clip)); ++y) {
            for (int x = floor(NSMinX(clip)); x < ceil(NSMaxX(clip)); ++x) {
                size_t at = (c.height - 1 - y) * c.width + x;
                unsigned coverage = c.mask ? c.mask[at] : 255;
                if (!coverage)
                    continue;
                NSPoint p = mineTransformPoint(map, NSMakePoint(x + .5, y + .5));
                double u = (p.x - dst.origin.x) / dst.size.width,
                       v = (p.y - dst.origin.y) / dst.size.height;
                double sx=src.origin.x+u*src.size.width,sy=src.origin.y+(invert ? 1-v : v)*src.size.height;
                if(repeated) {
                    double x=capCoordinate(p.x-dst.origin.x,dst.size.width,period.width,0,0,period.width/image.width,true);
                    double y=capCoordinate(invert ? NSMaxY(dst)-p.y : p.y-dst.origin.y,dst.size.height,period.height,0,0,period.height/image.height,true);
                    sx=x*_size.width/period.width;sy=y*_size.height/period.height;
                } else if(NSEqualRects(src,(NSRect){NSZeroPoint,_size}) &&
                   (_capInsets.left || _capInsets.right || _capInsets.bottom || _capInsets.top || _resizingMode==NSImageResizingModeTile)) {
                    bool tile=_resizingMode==NSImageResizingModeTile;
                    sx=capCoordinate(p.x-dst.origin.x,dst.size.width,_size.width,_capInsets.left,_capInsets.right,_size.width/image.width,tile);
                    sy=capCoordinate(invert ? NSMaxY(dst)-p.y : p.y-dst.origin.y,dst.size.height,_size.height,_capInsets.bottom,_capInsets.top,_size.height/image.height,tile);
                }
                double ix=sx*image.width/_size.width,iy=sy*image.height/_size.height;
                if (!(ix >= 0 && ix < image.width && iy >= 0 && iy < image.height))
                    continue;
                uint32_t source = linear ? sampleBitmap(image,ix,iy) :
                    image.pixels[(image.height-1-(NSUInteger)iy)*image.width+(NSUInteger)ix];
                unsigned weight = (unsigned)(coverage * std::min(1., alpha) + .5);
                c.pixels[at] =
                    mine::path::composite(c.pixels[at], op == NSCompositeClear ? 0 : source, weight,
                                          op != NSCompositeSourceOver);
            }
        }
    } @finally {
        [ctx restoreGraphicsState];
    }
}
- (id)copyWithZone:(NSZone *)zone {
    NSImage *copy;
    if (_vectorData)
        copy = [[[self class] allocWithZone:zone] initWithData:_vectorData];
    else if (_painter)
        copy = [[[self class] imageWithSize:_size flipped:_flippedPainter
                        drawingHandler:_painter] retain];
    else {
        copy = [[[self class] allocWithZone:zone] initWithSize:_size];
        if (_bitmap) {
            MineCanvas c = _bitmap.mineCanvas;
            size_t n = c.width * c.height * sizeof(uint32_t);
            uint32_t *data = (uint32_t *)mineAlloc(n, 1);
            memcpy(data, c.pixels, n);
            copy->_bitmap = [[NSGraphicsContext mineContextWithPixels:data
                                                                width:c.width
                                                               height:c.height] retain];
        }
    }
    copy.size = _size;
    [copy->_representations release];
    copy->_representations=[_representations mutableCopy];
    copy->_referencedFile=[_referencedFile copy];
    copy->_referenceLoadAttempted=_referenceLoadAttempted;
    copy->_referenceSizeExplicit=_referenceSizeExplicit;
    copy.capInsets = _capInsets;
    copy.resizingMode = _resizingMode;
    [copy setTemplate:self.isTemplate];
    [copy mineSetSymbolName:_symbolName configuration:_symbolConfiguration];
    return copy;
}
- (void)dealloc {
    for(const auto &entry:_gpuImages)
        mine_ui_gpu_image_release(entry.first,entry.second.image);
    if (_pdf >= 0)
        mine_pdf_close(_pdf);
    if (_painter)
        Block_release(_painter);
    [_vectorData release];
    [_representations release];
    [_symbolName release];
    [_symbolConfiguration release];
    [_referencedFile release];
    [_imageName release];
    [_bitmap release];
    [super dealloc];
}
@end

namespace {
void fitCaps(double extent,double &first,double &last) {
    if(first+last>extent) {
        double factor=extent/(first+last);
        first*=factor;last*=factor;
    }
}
void drawPart(NSImage *image,NSRect rect,bool tileX,bool tileY,
              NSCompositingOperation op,CGFloat alpha,BOOL flipped) {
    if(!image || NSIsEmptyRect(rect))return;
    NSSize period=NSZeroSize;
    if(tileX || tileY) {
        NSSize size=image.size;
        if(size.width<=0 || size.height<=0)return;
        period=NSMakeSize(tileX ? size.width : rect.size.width,tileY ? size.height : rect.size.height);
    }
    [image mineDrawInRect:rect source:NSZeroRect operation:op alpha:alpha flipped:flipped hints:nil tilePeriod:period];
}
}
void NSDrawThreePartImage(NSRect frame,NSImage *start,NSImage *center,NSImage *end,
                         BOOL vertical,NSCompositingOperation op,CGFloat alpha,BOOL flipped) {
    if(NSIsEmptyRect(frame))return;
    // startCap is at the high-y edge for both orientations of the coordinate system.
    NSImage *low=vertical ? end : start,*high=vertical ? start : end;
    double extent=vertical ? NSHeight(frame) : NSWidth(frame);
    double first=vertical ? low.size.height : low.size.width;
    double last=vertical ? high.size.height : high.size.width;
    fitCaps(extent,first,last);
    NSRect a=frame,b=frame,c=frame;
    if(vertical) {
        a.size.height=first;b.origin.y+=first;b.size.height=extent-first-last;
        c.origin.y+=extent-last;c.size.height=last;
    } else {
        a.size.width=first;b.origin.x+=first;b.size.width=extent-first-last;
        c.origin.x+=extent-last;c.size.width=last;
    }
    drawPart(low,a,false,false,op,alpha,flipped);
    drawPart(center,b,!vertical,vertical,op,alpha,flipped);
    drawPart(high,c,false,false,op,alpha,flipped);
}
void NSDrawNinePartImage(NSRect frame,NSImage *tl,NSImage *top,NSImage *tr,
                        NSImage *left,NSImage *center,NSImage *right,
                        NSImage *bl,NSImage *bottom,NSImage *br,
                        NSCompositingOperation op,CGFloat alpha,BOOL flipped) {
    if(NSIsEmptyRect(frame))return;
    double l=tl.size.width,r=br.size.width,t=tl.size.height,b=br.size.height;
    fitCaps(NSWidth(frame),l,r);fitCaps(NSHeight(frame),t,b);
    double x[]={NSMinX(frame),NSMinX(frame)+l,NSMaxX(frame)-r,NSMaxX(frame)};
    double y[]={NSMinY(frame),NSMinY(frame)+(flipped?t:b),NSMaxY(frame)-(flipped?b:t),NSMaxY(frame)};
    NSImage *parts[][3]={{tl,top,tr},{left,center,right},{bl,bottom,br}};
    for(unsigned row=0;row<3;row++)for(unsigned col=0;col<3;col++) {
        unsigned j=flipped ? row : 2-row;
        NSRect rect=NSMakeRect(x[col],y[j],x[col+1]-x[col],y[j+1]-y[j]);
        drawPart(parts[row][col],rect,col==1,row==1,op,alpha,flipped);
    }
}

@implementation NSBundle (NSImageResourceLoading)
- (NSString *)pathForImageResource:(NSString *)name {
    if (!name.length) return nil;
    for (NSString *ext in bundleImageExtensions(name))
        for (NSString *candidate in bundleImageNames(name,ext,NO)) {
            NSString *path=[self pathForResource:candidate ofType:ext];
            if (path) return path;
        }
    return nil;
}
- (NSURL *)URLForImageResource:(NSString *)name {
    NSString *path=[self pathForImageResource:name];
    return path ? [NSURL fileURLWithPath:path isDirectory:NO] : nil;
}
- (NSImage *)imageForResource:(NSString *)name {
    return [NSImage mineImageNamed:name inBundle:self allowSystemImages:NO];
}
@end
