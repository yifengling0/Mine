/* SPDX-License-Identifier: MIT */
#import <CoreImage/CoreImage.h>
#import <ImageIO/ImageIO.h>
#import <IOSurface/IOSurface.h>
#import <Metal/Metal.h>
#include <math.h>
#include <stdarg.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <limits.h>
#include <mine/half.h>

#import "../CoreGraphics/MineImageInternal.h"
#import "../CoreGraphics/MineColorInternal.h"
#import "../CoreGraphics/MineProjective.h"
static void releaseCIBitmap(void *info,const void *bytes,size_t length){(void)info;(void)length;free((void *)bytes);}
const CIFormat kCIFormatARGB8=265, kCIFormatBGRA8=266, kCIFormatRGBA8=264, kCIFormatRGBAh=2056, kCIFormatRGBAf=2312;
NSString *const kCIAttributeClass=@"CIAttributeClass",*const kCIAttributeDefault=@"CIAttributeDefault";
NSString *const kCIAttributeSliderMax=@"CIAttributeSliderMax",*const kCIAttributeSliderMin=@"CIAttributeSliderMin";
NSString *const kCIAttributeType=@"CIAttributeType",*const kCICategoryGenerator=@"CICategoryGenerator";
NSString *const kCIContextHighQualityDownsample=@"high_quality_downsample";
NSString *const kCIContextOutputPremultiplied=@"output_premultiplied";
NSString *const kCIContextWorkingColorSpace=@"working_color_space",*const kCIContextOutputColorSpace=@"output_color_space";
NSString *const kCIContextWorkingFormat=@"working_format",*const kCIContextUseSoftwareRenderer=@"software_renderer";
NSString *const kCIImageApplyOrientationProperty=@"kCIImageApplyOrientationProperty";
NSString *const kCIImageColorSpace=@"CIImageColorSpace";
NSString *const kCIInputImageKey=@"inputImage",*const kCIOutputImageKey=@"outputImage";
NSString *const kCIInputBackgroundImageKey=@"inputBackgroundImage",*const kCIInputColorKey=@"inputColor";
NSString *const kCIInputEVKey=@"inputEV",*const kCIInputTransformKey=@"inputTransform",*const kCIInputWidthKey=@"inputWidth";
NSString *const kCIInputExtentKey=@"inputExtent";
NSString *const kCIInputRadiusKey=@"inputRadius",*const kCIInputIntensityKey=@"inputIntensity";
NSString *const kCIInputSaturationKey=@"inputSaturation",*const kCIInputBrightnessKey=@"inputBrightness";
NSString *const kCIInputContrastKey=@"inputContrast",*const kCIInputAngleKey=@"inputAngle";
NSString *const kCIInputSharpnessKey=@"inputSharpness";
NSString *const kCIInputMaskImageKey=@"inputMaskImage",*const kCIInputCenterKey=@"inputCenter",*const kCIInputScaleKey=@"inputScale";
NSString *const kCIInputAspectRatioKey=@"inputAspectRatio";
NSString *const kCIInputWeightsKey=@"inputWeights",*const kCIInputBiasKey=@"inputBias";
NSString *const kCICategoryColorAdjustment=@"CICategoryColorAdjustment",*const kCICategoryColorEffect=@"CICategoryColorEffect";
NSString *const kCICategoryBlur=@"CICategoryBlur",*const kCICategoryCompositeOperation=@"CICategoryCompositeOperation";
NSString *const kCICategoryGeometryAdjustment=@"CICategoryGeometryAdjustment",*const kCICategorySharpen=@"CICategorySharpen";
NSString *const kCICategoryBuiltIn=@"CICategoryBuiltIn";
NSString *const kCICategoryGradient=@"CICategoryGradient",*const kCICategoryStylize=@"CICategoryStylize";
static void invalid(NSString *message) {
    [[NSException exceptionWithName:NSInvalidArgumentException reason:message userInfo:nil] raise];
}
static BOOL optionsValid(NSDictionary *options,NSArray *accepted) {
    if(options&&![options isKindOfClass:NSDictionary.class])return NO;
    for(id key in options)if(![accepted containsObject:key])return NO;
    return YES;
}
static BOOL imageOptionsValid(NSDictionary *options) {
    return optionsValid(options,@[kCIImageColorSpace,kCIImageApplyOrientationProperty])&&
           (!options[kCIImageApplyOrientationProperty]||![options[kCIImageApplyOrientationProperty]boolValue]);
}
static BOOL sizeValid(CGSize size,size_t *width,size_t *height) {
    if(!isfinite(size.width)||!isfinite(size.height)||size.width<=0||size.height<=0||
       size.width!=floor(size.width)||size.height!=floor(size.height)||
       size.width>32*1024*1024||size.height>32*1024*1024||size.width>32*1024*1024/size.height)return NO;
    *width=(size_t)size.width;*height=(size_t)size.height;return YES;
}
static BOOL finiteRect(CGRect rect) {
    return isfinite(rect.origin.x)&&isfinite(rect.origin.y)&&isfinite(rect.size.width)&&isfinite(rect.size.height)&&
           isfinite(rect.origin.x+rect.size.width)&&isfinite(rect.origin.y+rect.size.height)&&
           rect.origin.x==floor(rect.origin.x)&&rect.origin.y==floor(rect.origin.y);
}

static BOOL rectContainsPoint(CGRect rect, double x, double y) {
    return x >= NSMinX(rect) && x < NSMaxX(rect) && y >= NSMinY(rect) && y < NSMaxY(rect);
}

static size_t formatBytes(CIFormat format) {
    if (format == kCIFormatRGBAf) return 4*sizeof(float);
    if (format == kCIFormatRGBAh) return 8;
    if (format == kCIFormatRGBA8 || format == kCIFormatARGB8 || format == kCIFormatBGRA8) return 4;
    return 0;
}

static BOOL isCIColorSpace(id value) {
    return value && CFGetTypeID((CFTypeRef)value) == CGColorSpaceGetTypeID();
}

static BOOL equalColorSpace(CGColorSpaceRef a, CGColorSpaceRef b) {
    return mine_cgcolor_space_equal(a,b);
}

typedef struct { float scale[4], red[4], green[4], blue[4]; } CILumaConversion;

static CILumaConversion lumaConversion(CVPixelBufferRef pixel) {
    BOOL full = CVPixelBufferGetPixelFormatType(pixel) == kCVPixelFormatType_420YpCbCr8BiPlanarFullRange;
    id matrix = (id)CVBufferCopyAttachment(pixel,kCVImageBufferYCbCrMatrixKey,NULL);
    float kr = .299f, kb = .114f;
    if ([matrix isEqual:(id)kCVImageBufferYCbCrMatrix_ITU_R_2020]) { kr = .2627f; kb = .0593f; }
    else if ([matrix isEqual:(id)kCVImageBufferYCbCrMatrix_ITU_R_709_2] || (!matrix && CVPixelBufferGetHeight(pixel)>=720)) {
        kr = .2126f; kb = .0722f;
    }
    [matrix release];
    float kg = 1-kr-kb;
    return (CILumaConversion){
        {full ? 0 : 16.0f/255, full ? 1 : 255.0f/219, 128.0f/255, full ? 1 : 255.0f/224},
        {1,0,2*(1-kr),0}, {1,-2*kb*(1-kb)/kg,-2*kr*(1-kr)/kg,0}, {1,2*(1-kb),0,0}
    };
}

static uint8_t pixelByte(float value) {
    if (!(value>0)) return 0;
    return value>=1 ? 255 : (uint8_t)(value*255+0.5f);
}

typedef enum { CIAlphaPremultiplied, CIAlphaStraight, CIAlphaOpaque } CIAlphaMode;

static CIAlphaMode alphaMode(CVPixelBufferRef buffer) {
    id opaque=(id)CVBufferCopyAttachment(buffer,kCVImageBufferAlphaChannelIsOpaque,NULL);
    BOOL isOpaque=[opaque isKindOfClass:NSNumber.class] && [opaque boolValue];
    [opaque release];
    if (isOpaque) return CIAlphaOpaque;
    id mode=(id)CVBufferCopyAttachment(buffer,kCVImageBufferAlphaChannelModeKey,NULL);
    BOOL straight=[mode isEqual:(id)kCVImageBufferAlphaChannelMode_StraightAlpha];
    [mode release];
    return straight ? CIAlphaStraight : CIAlphaPremultiplied;
}

static void traceGPU(NSString *message) {
    if (message && getenv("MINE_TRACE_GPU_UI"))
        fprintf(stderr,"mine: Core Image Metal: %s\n",message.UTF8String);
}
@implementation CIColor { CGFloat _values[4];NSUInteger _count; }
+ (instancetype)colorWithRed:(CGFloat)r green:(CGFloat)g blue:(CGFloat)b { return [self colorWithRed:r green:g blue:b alpha:1]; }
+ (instancetype)colorWithRed:(CGFloat)r green:(CGFloat)g blue:(CGFloat)b alpha:(CGFloat)a { return [[[self alloc]initWithRed:r green:g blue:b alpha:a]autorelease]; }
+ (instancetype)colorWithCGColor:(CGColorRef)color { return [[[self alloc]initWithCGColor:color]autorelease]; }
- (instancetype)initWithRed:(CGFloat)r green:(CGFloat)g blue:(CGFloat)b alpha:(CGFloat)a {
    if((self=[super init])){_values[0]=r;_values[1]=g;_values[2]=b;_values[3]=a;_count=4;}return self;
}
- (instancetype)initWithCGColor:(CGColorRef)color {
    size_t count=CGColorGetNumberOfComponents(color);const CGFloat *p=CGColorGetComponents(color);
    if(!p||(count!=2&&count!=4)){[self release];return nil;}
    self=[self initWithRed:p[0] green:count==2?p[0]:p[1] blue:count==2?p[0]:p[2] alpha:p[count-1]];
    return self;
}
- (CGFloat)red{return _values[0];}- (CGFloat)green{return _values[1];}
- (CGFloat)blue{return _values[2];}- (CGFloat)alpha{return _values[3];}
- (NSUInteger)numberOfComponents{return _count;}- (const CGFloat *)components{return _values;}
- (id)copyWithZone:(NSZone *)zone{(void)zone;return [self retain];}
@end
@implementation CIVector { NSData *_values; }
+ (instancetype)vectorWithValues:(const CGFloat *)v count:(size_t)n{return [[[self alloc]initWithValues:v count:n]autorelease];}
+ (instancetype)vectorWithX:(CGFloat)x{return [[[self alloc]initWithX:x]autorelease];}
+ (instancetype)vectorWithX:(CGFloat)x Y:(CGFloat)y{return [[[self alloc]initWithX:x Y:y]autorelease];}
+ (instancetype)vectorWithX:(CGFloat)x Y:(CGFloat)y Z:(CGFloat)z{return [[[self alloc]initWithX:x Y:y Z:z]autorelease];}
+ (instancetype)vectorWithX:(CGFloat)x Y:(CGFloat)y Z:(CGFloat)z W:(CGFloat)w{return [[[self alloc]initWithX:x Y:y Z:z W:w]autorelease];}
+ (instancetype)vectorWithCGPoint:(CGPoint)p{return [[[self alloc]initWithCGPoint:p]autorelease];}
+ (instancetype)vectorWithCGRect:(CGRect)r{return [[[self alloc]initWithCGRect:r]autorelease];}
- (instancetype)initWithValues:(const CGFloat *)v count:(size_t)n {
    if(!v||!n||n>SIZE_MAX/sizeof(CGFloat)){[self release];return nil;}
    if((self=[super init]))_values=[[NSData alloc]initWithBytes:v length:n*sizeof(CGFloat)];return self;
}
- (instancetype)initWithX:(CGFloat)x{return [self initWithValues:&x count:1];}
- (instancetype)initWithX:(CGFloat)x Y:(CGFloat)y{CGFloat v[]={x,y};return [self initWithValues:v count:2];}
- (instancetype)initWithX:(CGFloat)x Y:(CGFloat)y Z:(CGFloat)z{CGFloat v[]={x,y,z};return [self initWithValues:v count:3];}
- (instancetype)initWithX:(CGFloat)x Y:(CGFloat)y Z:(CGFloat)z W:(CGFloat)w{CGFloat v[]={x,y,z,w};return [self initWithValues:v count:4];}
- (instancetype)initWithCGPoint:(CGPoint)p{return [self initWithX:p.x Y:p.y];}
- (instancetype)initWithCGRect:(CGRect)r{return [self initWithX:r.origin.x Y:r.origin.y Z:r.size.width W:r.size.height];}
- (size_t)count{return _values.length/sizeof(CGFloat);}
- (CGFloat)valueAtIndex:(size_t)i {
    // The public CIVector contract defines an absent position as zero.
    if(i>=self.count)return 0;
    return ((const CGFloat *)_values.bytes)[i];
}
- (CGFloat)X{return self.count?[self valueAtIndex:0]:0;}
- (CGFloat)Y{return self.count>1?[self valueAtIndex:1]:0;}
- (CGFloat)Z{return self.count>2?[self valueAtIndex:2]:0;}
- (CGFloat)W{return self.count>3?[self valueAtIndex:3]:0;}
- (CGPoint)CGPointValue{return NSMakePoint(self.X,self.Y);}
- (CGRect)CGRectValue{return NSMakeRect(self.X,self.Y,self.Z,self.W);}
- (id)copyWithZone:(NSZone *)zone{(void)zone;return [self retain];}
- (void)dealloc{[_values release];[super dealloc];}
@end

@interface MineCIColorTable : NSObject {
@public
    NSData *texels;
    CGColorSpaceRef space;
    unsigned side;
    BOOL extrapolate;
}
@end

@implementation MineCIColorTable
- (void)dealloc {
    [texels release];
    CGColorSpaceRelease(space);
    [super dealloc];
}
@end

static void applyColorTable(MineCIColorTable *table, CGColorConversionInfoRef conversion, float pixel[4]) {
    const float alpha=pixel[3];
    if (!(alpha>0)) { memset(pixel,0,4*sizeof(float));return; }
    double rgb[3]={pixel[0]/alpha,pixel[1]/alpha,pixel[2]/alpha};
    if (conversion) {
        double result[3];
        if (mine_cgcolor_transform_components(conversion,3,rgb,3,result,1)) memcpy(rgb,result,sizeof(rgb));
    }
    unsigned lo[3];
    float fraction[3];
    for (unsigned c=0;c<3;++c) {
        float value=isfinite(rgb[c]) ? (float)rgb[c] : 0;
        float unit=fminf(fmaxf(value,0),1);
        float base=unit*(table->side-1);
        lo[c]=fminf(floorf(base),table->side-2);
        fraction[c]=(table->extrapolate ? value*(table->side-1) : base)-lo[c];
    }
    const float *data=table->texels.bytes;
    const size_t row=table->side,plane=row*row;
    const float *a=data+4*(lo[2]*plane+lo[1]*row+lo[0]);
    const float *b=a+4*plane;
    for (unsigned c=0;c<4;++c) {
        float bottom0=a[c]+fraction[0]*(a[c+4]-a[c]);
        float bottom1=a[c+4*row]+fraction[0]*(a[c+4*(row+1)]-a[c+4*row]);
        float top0=b[c]+fraction[0]*(b[c+4]-b[c]);
        float top1=b[c+4*row]+fraction[0]*(b[c+4*(row+1)]-b[c+4*row]);
        float bottom=bottom0+fraction[1]*(bottom1-bottom0),top=top0+fraction[1]*(top1-top0);
        pixel[c]=bottom+fraction[2]*(top-bottom);
    }
    pixel[3]*=alpha;
    for (unsigned c=0;c<3;++c) pixel[c]*=pixel[3];
}

typedef struct { float x, y, weight, unused; } CIConvolutionTap;

@interface MineCIConvolution : NSObject {
@public
    CIConvolutionTap taps[49];
    unsigned count;
    float bias;
    BOOL rgbOnly;
    CGRect extent;
}
@end

@implementation MineCIConvolution
@end

typedef enum { CIMorphologyMin=0, CIMorphologyMax=1, CIMorphologyDifference=2 } CIMorphologyOperation;

@interface MineCIMorphology : NSObject {
@public
    CIMorphologyOperation operation;
    int vertical;
    NSData *rowSpans; // Span and a symmetric excluded column, in a float4 texel per row.
    CGRect extent;
}
@end

@implementation MineCIMorphology
- (void)dealloc { [rowSpans release];[super dealloc]; }
@end

static void convertFilterSample(CGColorConversionInfoRef transform, float sample[4]) {
    if (!transform || !(sample[3]>0)) return;
    double rgb[3]={sample[0]/sample[3],sample[1]/sample[3],sample[2]/sample[3]}, converted[3];
    if (mine_cgcolor_transform_components(transform,3,rgb,3,converted,1))
        for (unsigned c=0;c<3;++c) sample[c]=converted[c]*sample[3];
}

@interface CIImage () {
    NSData *_pixels;
    CVPixelBufferRef _pixelBuffer;
    CIFormat _format;
    size_t _width,_height;
    CGRect _extent;
    CGColorSpaceRef _space;
    NSDictionary *_properties;
    CIImage *_sourceImage;
    MineProjective _inverse;
    BOOL _clipped;
    BOOL _hasConstantColor;
    float _constantColor[4];
    MineCIColorTable *_colorTable;
    MineCIConvolution *_convolution;
    MineCIMorphology *_morphology;
    CGColorConversionInfoRef _filterConversion;
}
- (instancetype)mineInitRGBA:(NSData *)data width:(size_t)width height:(size_t)height space:(CGColorSpaceRef)space;
- (instancetype)mineInitRGBA:(NSData *)data extent:(CGRect)extent space:(CGColorSpaceRef)space;
- (CIImage *)mineImageByProjecting:(MineProjective)matrix extent:(CGRect)extent;
- (void)mineSampleX:(double)x y:(double)y output:(float *)pixel;
- (void)mineSampleMorphologyX:(double)x y:(double)y output:(float *)pixel;
- (CIImage *)mineRasterizedImage;
- (CIImage *)mineRasterizedInWorkingSpace:(CGColorSpaceRef)working;
- (CIImage *)mineImageWithColorTable:(MineCIColorTable *)table;
- (CIImage *)mineImageWithConvolution:(MineCIConvolution *)kernel;
- (CIImage *)mineImageWithMorphology:(MineCIMorphology *)kernel;
- (BOOL)mineGPUInput:(CVPixelBufferRef *)buffer inverse:(MineProjective *)inverse clip:(CGRect *)clip
               table:(MineCIColorTable **)table convolution:(MineCIConvolution **)kernel
          morphology:(MineCIMorphology **)morphology
             working:(CGColorSpaceRef)working output:(CGColorSpaceRef)output;
@end
@implementation CIImage
- (instancetype)init { if((self=[super init])){_extent=CGRectNull;_properties=[@{}retain];}return self; }
+ (instancetype)emptyImage{return [[[self alloc]init]autorelease];}
+ (instancetype)imageWithColor:(CIColor *)color {
    if (![color isKindOfClass:CIColor.class]) return [self emptyImage];
    CIImage *img = [[[self alloc] init] autorelease];
    img->_hasConstantColor = YES;
    float a = (float)color.alpha;
    img->_constantColor[0] = (float)color.red * a;
    img->_constantColor[1] = (float)color.green * a;
    img->_constantColor[2] = (float)color.blue * a;
    img->_constantColor[3] = a;
    img->_extent = CGRectInfinite;
    img->_space = CGColorSpaceCreateWithName(kCGColorSpaceSRGB);
    return img;
}
+ (instancetype)imageWithCGImage:(CGImageRef)image{return [[[self alloc]initWithCGImage:image]autorelease];}
+ (instancetype)imageWithCGImage:(CGImageRef)image options:(NSDictionary *)options{return [[[self alloc]initWithCGImage:image options:options]autorelease];}
+ (instancetype)imageWithBitmapData:(NSData *)data bytesPerRow:(size_t)stride size:(CGSize)size format:(CIFormat)format colorSpace:(CGColorSpaceRef)space {
    return [[[self alloc]initWithBitmapData:data bytesPerRow:stride size:size format:format colorSpace:space]autorelease];
}
+ (instancetype)imageWithData:(NSData *)data{return [[[self alloc]initWithData:data]autorelease];}
+ (instancetype)imageWithData:(NSData *)data options:(NSDictionary *)options{return [[[self alloc]initWithData:data options:options]autorelease];}
+ (instancetype)imageWithCVPixelBuffer:(CVPixelBufferRef)buffer{return [[[self alloc]initWithCVPixelBuffer:buffer]autorelease];}
+ (instancetype)imageWithCVPixelBuffer:(CVPixelBufferRef)buffer options:(NSDictionary *)options{return [[[self alloc]initWithCVPixelBuffer:buffer options:options]autorelease];}
+ (instancetype)imageWithCVImageBuffer:(CVImageBufferRef)buffer{return [self imageWithCVPixelBuffer:buffer];}
+ (instancetype)imageWithCVImageBuffer:(CVImageBufferRef)buffer options:(NSDictionary *)options{return [self imageWithCVPixelBuffer:buffer options:options];}
- (instancetype)mineInitRGBA:(NSData *)data width:(size_t)width height:(size_t)height space:(CGColorSpaceRef)space {
    return [self mineInitRGBA:data extent:NSMakeRect(0, 0, width, height) space:space];
}
- (instancetype)mineInitRGBA:(NSData *)data extent:(CGRect)extent space:(CGColorSpaceRef)space {
    if((self=[self init])){
        _pixels=[data copy];_format=kCIFormatRGBA8;
        _width=(size_t)extent.size.width;_height=(size_t)extent.size.height;
        _extent=extent;_space=CGColorSpaceRetain(space);
    }
    return self;
}
- (instancetype)initWithCGImage:(CGImageRef)image{return [self initWithCGImage:image options:nil];}
- (instancetype)initWithCGImage:(CGImageRef)image options:(NSDictionary *)options {
    if(!imageOptionsValid(options)){[self release];return nil;}
    size_t width=CGImageGetWidth(image),height=CGImageGetHeight(image),bytes=0;
    id option=options[kCIImageColorSpace];
    if (option && option != NSNull.null && (!isCIColorSpace(option) || CGColorSpaceGetModel((CGColorSpaceRef)option) != kCGColorSpaceModelRGB)) {
        [self release]; return nil;
    }
    CGColorSpaceRef native = CGImageGetColorSpace(image);
    CGColorSpaceRef rgb = CGColorSpaceGetModel(native) == kCGColorSpaceModelRGB ? CGColorSpaceRetain(native) : CGColorSpaceCreateWithName(kCGColorSpaceSRGB);
    unsigned char *rgba=mine_cgimage_copy_rgba8_in_space(image,rgb,&bytes);
    if(!rgba||bytes!=width*height*4){free(rgba);CGColorSpaceRelease(rgb);[self release];return nil;}
    for(size_t i=0;i<width*height;i++)for(unsigned c=0;c<3;c++)rgba[4*i+c]=(rgba[4*i+c]*rgba[4*i+3]+127)/255;
    NSData *data=[NSData dataWithBytes:rgba length:bytes];free(rgba);
    CGColorSpaceRef space = option == NSNull.null ? NULL : option ? (CGColorSpaceRef)option : rgb;
    self=[self mineInitRGBA:data width:width height:height space:space];CGColorSpaceRelease(rgb);return self;
}
- (instancetype)initWithBitmapData:(NSData *)data bytesPerRow:(size_t)stride size:(CGSize)size format:(CIFormat)format colorSpace:(CGColorSpaceRef)space {
    size_t width=0,height=0,bpp=formatBytes(format);
    if(![data isKindOfClass:NSData.class]||!bpp||!sizeValid(size,&width,&height)||stride<width*bpp||stride>SIZE_MAX/height||data.length<stride*height||
       (space&&CGColorSpaceGetModel(space)!=kCGColorSpaceModelRGB)){[self release];return nil;}
    NSMutableData *rgba=[NSMutableData dataWithLength:width*height*bpp];
    const unsigned char *in=data.bytes;
    unsigned char *out=rgba.mutableBytes;
    if(format==kCIFormatRGBA8 || format==kCIFormatRGBAh || format==kCIFormatRGBAf) {
        for (size_t y=0;y<height;++y) memcpy(out+y*width*bpp,in+y*stride,width*bpp);
        if ((self=[self mineInitRGBA:rgba width:width height:height space:space])) _format=format;
        return self;
    }
    for(size_t y=0;y<height;y++)for(size_t x=0;x<width;x++){
        const unsigned char *p=in+y*stride+x*4;unsigned char *q=out+(y*width+x)*4;
        if (format==kCIFormatARGB8) { q[0]=p[1];q[1]=p[2];q[2]=p[3];q[3]=p[0]; }
        else { q[0]=p[2];q[1]=p[1];q[2]=p[0];q[3]=p[3]; }
    }
    return [self mineInitRGBA:rgba width:width height:height space:space];
}
- (instancetype)initWithData:(NSData *)data{return [self initWithData:data options:nil];}
- (instancetype)initWithData:(NSData *)data options:(NSDictionary *)options {
    if(![data isKindOfClass:NSData.class]){[self release];return nil;}
    CGImageSourceRef source=CGImageSourceCreateWithData((CFDataRef)data,NULL);
    CGImageRef cg=source?CGImageSourceCreateImageAtIndex(source,0,NULL):NULL;
    if(source)CFRelease(source);if(!cg){[self release];return nil;}
    self=[self initWithCGImage:cg options:options];CGImageRelease(cg);return self;
}
- (instancetype)initWithCVPixelBuffer:(CVPixelBufferRef)buffer{return [self initWithCVPixelBuffer:buffer options:nil];}
- (instancetype)initWithCVImageBuffer:(CVImageBufferRef)buffer{return [self initWithCVPixelBuffer:buffer options:nil];}
- (instancetype)initWithCVImageBuffer:(CVImageBufferRef)buffer options:(NSDictionary *)options{return [self initWithCVPixelBuffer:buffer options:options];}
- (instancetype)initWithCVPixelBuffer:(CVPixelBufferRef)buffer options:(NSDictionary *)options {
    size_t width=CVPixelBufferGetWidth(buffer),height=CVPixelBufferGetHeight(buffer),w=0,h=0;
    OSType format=CVPixelBufferGetPixelFormatType(buffer);
    id option=options[kCIImageColorSpace];
    if (!imageOptionsValid(options) || !sizeValid(NSMakeSize(width,height),&w,&h) ||
        (format!=kCVPixelFormatType_32BGRA && format!=kCVPixelFormatType_32ARGB && format!='RGBA' && format!='RGhA' &&
         format!=kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange && format!=kCVPixelFormatType_420YpCbCr8BiPlanarFullRange) ||
        (option && option!=NSNull.null && !isCIColorSpace(option))) { [self release];return nil; }
    if ((self=[self init])) {
        _pixelBuffer=CVPixelBufferRetain(buffer);
        _width=width;_height=height;_extent=NSMakeRect(0,0,width,height);
        if (option!=NSNull.null) _space=CGColorSpaceRetain(option ? (CGColorSpaceRef)option : CVImageBufferGetColorSpace(buffer));
    }
    return self;
}
- (CGRect)extent{return _extent;}- (CGColorSpaceRef)colorSpace{return _space;}- (NSDictionary *)properties{return _properties;}
- (instancetype)imageByCroppingToRect:(CGRect)rect {
    if(!isfinite(rect.origin.x)||!isfinite(rect.origin.y)||!isfinite(rect.size.width)||!isfinite(rect.size.height))
        invalid(@"CIImage crop requires a finite rectangle");
    CGRect intersection=CGRectIntersection(_extent,rect);
    if(!isfinite(intersection.origin.x)||intersection.size.width<=0||intersection.size.height<=0)return [[self class]emptyImage];
    CIImage *result=[[self mineImageByProjecting:mineProjectiveFromAffine(CGAffineTransformIdentity) extent:intersection] retain];
    result->_clipped=YES;
    return [result autorelease];
}
- (CIImage *)mineImageByProjecting:(MineProjective)matrix extent:(CGRect)extent {
    if (CGRectIsNull(extent) || extent.size.width<=0 || extent.size.height<=0) return [[self class] emptyImage];
    MineProjective inverse;
    if (!mineProjectiveInvert(matrix,&inverse)) return [[self class] emptyImage];
    CIImage *result=[[[self class] alloc] init];
    result->_sourceImage=[self retain]; result->_inverse=inverse;
    result->_extent=extent; result->_space=CGColorSpaceRetain(_space);
    [result->_properties release];result->_properties=[_properties copy];
    return [result autorelease];
}
- (CIImage *)mineImageWithColorTable:(MineCIColorTable *)table {
    CIImage *result=[[[self class] alloc] init];
    result->_sourceImage=[self retain];
    result->_inverse=mineProjectiveFromAffine(CGAffineTransformIdentity);
    result->_extent=_extent;
    result->_space=CGColorSpaceRetain(table->space ?: _space);
    result->_colorTable=[table retain];
    [result->_properties release];result->_properties=[_properties copy];
    return [result autorelease];
}
- (CIImage *)mineImageWithConvolution:(MineCIConvolution *)kernel {
    if (CGRectIsNull(kernel->extent)) return [[self class] emptyImage];
    CIImage *result=[self mineImageByProjecting:mineProjectiveFromAffine(CGAffineTransformIdentity) extent:kernel->extent];
    result->_convolution=[kernel retain];
    return result;
}
- (CIImage *)mineImageWithMorphology:(MineCIMorphology *)kernel {
    if (CGRectIsNull(kernel->extent)) return [[self class] emptyImage];
    CIImage *result=[self mineImageByProjecting:mineProjectiveFromAffine(CGAffineTransformIdentity) extent:kernel->extent];
    result->_morphology=[kernel retain];
    return result;
}
- (instancetype)imageByApplyingTransform:(CGAffineTransform)transform {
    if (CGAffineTransformIsIdentity(transform)) return self;
    return [self mineImageByProjecting:mineProjectiveFromAffine(transform) extent:CGRectApplyAffineTransform(_extent,transform)];
}
- (instancetype)imageByApplyingOrientation:(int)orientation {
    CGFloat w=_extent.size.width,h=_extent.size.height;
    const CGAffineTransform transforms[]={
        {1,0,0,1,0,0},{-1,0,0,1,w,0},{-1,0,0,-1,w,h},{1,0,0,-1,0,h},
        {0,-1,-1,0,h,w},{0,-1,1,0,0,w},{0,1,1,0,0,0},{0,1,-1,0,h,0}
    };
    if (orientation<1 || orientation>8) invalid(@"Unknown EXIF image orientation");
    if (orientation==1 || CGRectIsNull(_extent)) return self;
    return [self imageByApplyingTransform:CGAffineTransformConcat(
        CGAffineTransformMakeTranslation(-_extent.origin.x,-_extent.origin.y),transforms[orientation-1])];
}
- (instancetype)imageByApplyingFilter:(NSString *)filterName withInputParameters:(NSDictionary<NSString *, id> *)params {
    CIFilter *filter = [CIFilter filterWithName:filterName];
    if (!filter) return nil;
    [filter setValue:self forKey:kCIInputImageKey];
    for (NSString *key in params) [filter setValue:params[key] forKey:key];
    return filter.outputImage;
}
- (instancetype)imageByCompositingOverImage:(CIImage *)dest {
    if (!dest) return self;
    CIFilter *filter = [CIFilter filterWithName:@"CISourceOverCompositing"];
    [filter setValue:self forKey:kCIInputImageKey];
    [filter setValue:dest forKey:kCIInputBackgroundImageKey];
    return filter.outputImage;
}
- (void)mineSampleMorphologyX:(double)x y:(double)y output:(float *)pixel {
    MineCIMorphology *shape=_morphology;
    const BOOL minimum=shape->operation!=CIMorphologyMax;
    const BOOL maximum=shape->operation!=CIMorphologyMin;
    const float *rows=shape->rowSpans.bytes;
    float lo[4]={INFINITY,INFINITY,INFINITY,INFINITY}, hi[4]={-INFINITY,-INFINITY,-INFINITY,-INFINITY};
    for (int dy=-shape->vertical;dy<=shape->vertical;++dy) {
        int span=(int)rows[4*abs(dy)], gap=(int)rows[4*abs(dy)+1];
        for (int dx=-span;dx<=span;++dx) {
            if (abs(dx)==gap) continue;
            float sample[4];
            [_sourceImage mineSampleX:x+dx y:y+dy output:sample];
            convertFilterSample(_filterConversion,sample);
            if (minimum) for (unsigned c=0;c<4;++c) lo[c]=fminf(lo[c],sample[c]);
            if (maximum) for (unsigned c=0;c<4;++c) hi[c]=fmaxf(hi[c],sample[c]);
        }
    }
    if (!maximum) memcpy(pixel,lo,sizeof(lo));
    else if (!minimum) memcpy(pixel,hi,sizeof(hi));
    else {
        for (unsigned c=0;c<3;++c) pixel[c]=(hi[c]-lo[c])*.5f;
        pixel[3]=hi[3];
    }
}
- (void)mineSampleX:(double)x y:(double)y output:(float *)pixel {
    memset(pixel,0,4*sizeof(float));
    if (!CGRectIsInfinite(_extent) && !rectContainsPoint(_extent,x,y)) return;
    if (_hasConstantColor) {
        memcpy(pixel, _constantColor, sizeof(_constantColor));
        return;
    }
    if (_sourceImage) {
        if (mineProjectivePoint(_inverse,&x,&y)) {
            if (_convolution) {
                for (unsigned c=0;c<4;++c) pixel[c]=_convolution->bias;
                for (unsigned i=0;i<_convolution->count;++i) {
                    CIConvolutionTap tap=_convolution->taps[i];
                    float sample[4];
                    [_sourceImage mineSampleX:x+tap.x y:y+tap.y output:sample];
                    convertFilterSample(_filterConversion,sample);
                    for (unsigned c=0;c<4;++c) pixel[c]+=tap.weight*sample[c];
                }
                if (_convolution->rgbOnly) {
                    float center[4];
                    [_sourceImage mineSampleX:x y:y output:center];
                    pixel[3]=center[3];
                }
            } else if (_morphology) {
                [self mineSampleMorphologyX:x y:y output:pixel];
            } else {
                [_sourceImage mineSampleX:x y:y output:pixel];
                if (_colorTable) applyColorTable(_colorTable,_filterConversion,pixel);
            }
        }
        return;
    }
    if (!_pixels) return;
    double sx=(x-_extent.origin.x)-.5,sy=(y-_extent.origin.y)-.5;
    int64_t left=(int64_t)floor(sx),bottom=(int64_t)floor(sy);
    double dx=sx-left,dy=sy-bottom;
    for (int row=0;row<2;++row) for (int col=0;col<2;++col) {
        int64_t atX=left+col,atY=bottom+row;
        if (atX<0 || atY<0 || (uint64_t)atX>=_width || (uint64_t)atY>=_height) continue;
        double weight=(col ? dx : 1-dx)*(row ? dy : 1-dy);
        if (!weight) continue;
        size_t offset=((size_t)atY*_width+(size_t)atX)*4;
        if (_format==kCIFormatRGBAf) {
            float rgba[4];
            memcpy(rgba,(const float *)_pixels.bytes+offset,sizeof(rgba));
            for (unsigned c=0;c<4;++c) pixel[c]+=rgba[c]*weight;
        } else if (_format==kCIFormatRGBAh) {
            const uint16_t *p=(const uint16_t *)_pixels.bytes+offset;
            for (unsigned c=0;c<4;++c) pixel[c]+=mine_half_to_float(p[c])*weight;
        } else {
            const uint8_t *p=(const uint8_t *)_pixels.bytes+offset;
            for (unsigned c=0;c<4;++c) pixel[c]+=p[c]*(weight/255);
        }
    }
}
- (CIImage *)mineRasterizedImage {
    return [self mineRasterizedInWorkingSpace:NULL];
}
- (CIImage *)mineRasterizedInWorkingSpace:(CGColorSpaceRef)working {
    if (_sourceImage) {
        CIImage *source=[_sourceImage mineRasterizedInWorkingSpace:working];
        if (!source) return nil;
        CGColorSpaceRef color=source.colorSpace;
        BOOL filtered=_colorTable || _convolution || _morphology;
        CGColorSpaceRef filterSpace=filtered ? ((_colorTable ? _colorTable->space : NULL) ?: working ?: color) : color;
        if (source==_sourceImage && (!filtered || (filterSpace==_space && filterSpace==color))) return self;
        CIImage *result=[[[self class] alloc] init];
        result->_sourceImage=[source retain]; result->_inverse=_inverse;
        result->_clipped=_clipped;result->_extent=_extent;
        result->_colorTable=[_colorTable retain];
        result->_convolution=[_convolution retain];
        result->_morphology=[_morphology retain];
        if (filtered && color && filterSpace && !equalColorSpace(color,filterSpace)) {
            result->_filterConversion=CGColorConversionInfoCreate(color,filterSpace);
            if (!result->_filterConversion) { [result release];return nil; }
        }
        result->_space=CGColorSpaceRetain(filterSpace);
        [result->_properties release];result->_properties=[_properties copy];
        return [result autorelease];
    }
    if (!_pixelBuffer) return self;
    if (CVPixelBufferLockBaseAddress(_pixelBuffer,kCVPixelBufferLock_ReadOnly)) return nil;
    @try {
        OSType format=CVPixelBufferGetPixelFormatType(_pixelBuffer);
        BOOL half=format=='RGhA';
        BOOL planar=CVPixelBufferIsPlanar(_pixelBuffer);
        size_t bpp=half ? 8 : 4;
        NSMutableData *data=[NSMutableData dataWithLength:_width*_height*bpp];
        uint8_t *output=data.mutableBytes;
        if (!output) return nil;
        if (planar) {
            const uint8_t *luma=CVPixelBufferGetBaseAddressOfPlane(_pixelBuffer,0);
            const uint8_t *chroma=CVPixelBufferGetBaseAddressOfPlane(_pixelBuffer,1);
            size_t lumaStride=CVPixelBufferGetBytesPerRowOfPlane(_pixelBuffer,0);
            size_t chromaStride=CVPixelBufferGetBytesPerRowOfPlane(_pixelBuffer,1);
            if (!luma || !chroma || lumaStride<_width || chromaStride<2*((_width+1)/2)) return nil;
            CILumaConversion c=lumaConversion(_pixelBuffer);
            for (size_t row=0;row<_height;++row) for (size_t col=0;col<_width;++col) {
                const uint8_t *uv=chroma+(row/2)*chromaStride+(col/2)*2;
                float y=(luma[row*lumaStride+col]/255.f-c.scale[0])*c.scale[1];
                float u=(uv[0]/255.f-c.scale[2])*c.scale[3],v=(uv[1]/255.f-c.scale[2])*c.scale[3];
                uint8_t *p=output+(row*_width+col)*4;
                p[0]=pixelByte(y+c.red[2]*v); p[1]=pixelByte(y+c.green[1]*u+c.green[2]*v);
                p[2]=pixelByte(y+c.blue[1]*u); p[3]=255;
            }
        } else {
            const uint8_t *input=CVPixelBufferGetBaseAddress(_pixelBuffer);
            size_t stride=CVPixelBufferGetBytesPerRow(_pixelBuffer);
            if (!input || stride<_width*bpp || stride>SIZE_MAX/_height || CVPixelBufferGetDataSize(_pixelBuffer)<stride*_height)
                return nil;
            CIAlphaMode alpha=alphaMode(_pixelBuffer);
            for (size_t row=0;row<_height;++row) {
                uint8_t *target=output+row*_width*bpp;
                const uint8_t *source=input+row*stride;
                if (half || format=='RGBA') { memcpy(target,source,_width*bpp); continue; }
                for (size_t col=0;col<_width;++col,source+=4,target+=4) {
                    if (format==kCVPixelFormatType_32BGRA) { target[0]=source[2];target[1]=source[1];target[2]=source[0];target[3]=source[3]; }
                    else { target[0]=source[1];target[1]=source[2];target[2]=source[3];target[3]=source[0]; }
                }
            }
            if (alpha==CIAlphaOpaque || alpha==CIAlphaStraight) {
                for (size_t n=0;n<_width*_height;++n) {
                    if (half) {
                        uint16_t *p=(uint16_t *)output+n*4;
                        if (alpha==CIAlphaOpaque) p[3]=0x3c00;
                        else {
                            float a=mine_half_to_float(p[3]);
                            for (unsigned c=0;c<3;++c) p[c]=mine_float_to_half(mine_half_to_float(p[c])*a);
                        }
                    } else {
                        uint8_t *p=output+n*4;
                        if (alpha==CIAlphaOpaque) p[3]=255;
                        else for (unsigned c=0;c<3;++c) p[c]=(p[c]*p[3]+127)/255;
                    }
                }
            }
        }
        CIImage *image=[[[self class] alloc] mineInitRGBA:data width:_width height:_height space:_space];
        image->_format=half ? kCIFormatRGBAh : kCIFormatRGBA8;
        return [image autorelease];
    } @finally {
        CVPixelBufferUnlockBaseAddress(_pixelBuffer,kCVPixelBufferLock_ReadOnly);
    }
}
- (BOOL)mineGPUInput:(CVPixelBufferRef *)buffer inverse:(MineProjective *)inverse clip:(CGRect *)clip
               table:(MineCIColorTable **)table convolution:(MineCIConvolution **)kernel
          morphology:(MineCIMorphology **)morphology
             working:(CGColorSpaceRef)working output:(CGColorSpaceRef)output {
    *inverse=mineProjectiveFromAffine(CGAffineTransformIdentity);
    *clip=_extent;
    *table=nil;
    *kernel=nil;
    *morphology=nil;
    for (CIImage *image=self;image;image=image->_sourceImage) {
        if (image->_pixelBuffer) {
            CGColorSpaceRef input=image->_space;
            if (*table || *kernel || *morphology) {
                CGColorSpaceRef filterSpace=(*table ? (*table)->space : NULL) ?: working ?: input;
                if ((input && filterSpace && !equalColorSpace(input,filterSpace)) ||
                    (filterSpace && output && !equalColorSpace(filterSpace,output))) return NO;
            } else if (input && output && !equalColorSpace(input,output)) return NO;
            *buffer=image->_pixelBuffer;
            return YES;
        }
        if ((image!=self && image->_clipped) || !image->_sourceImage) return NO;
        if (image->_colorTable) {
            if (*table || *kernel || *morphology) return NO;
            *table=image->_colorTable;
        }
        if (image->_convolution) {
            // Neighbor offsets are defined before transforms applied to
            // the convolution output. The input pixel buffer is then direct.
            if (*table || *kernel || *morphology || !image->_sourceImage->_pixelBuffer) return NO;
            *kernel=image->_convolution;
        }
        if (image->_morphology) {
            if (*table || *kernel || *morphology || !image->_sourceImage->_pixelBuffer) return NO;
            *morphology=image->_morphology;
        }
        *inverse=mineProjectiveMultiply(image->_inverse,*inverse);
    }
    return NO;
}
- (id)copyWithZone:(NSZone *)zone{(void)zone;return [self retain];}
- (void)dealloc{[_pixels release];[_sourceImage release];[_properties release];[_colorTable release];[_convolution release];[_morphology release];CFRelease(_filterConversion);CVPixelBufferRelease(_pixelBuffer);CGColorSpaceRelease(_space);[super dealloc];}
@end

static const char ciRenderPosition[] =
    "Pixel p = {};\n"
    "float2 logical = v.uv * a.outputOrigin.zw + a.outputOrigin.xy;\n"
    "float3 point = float3(logical, 1);\n"
    "float w = dot(a.row2.xyz, point);\n"
    "if (logical.x >= a.clip.x && logical.y >= a.clip.y && logical.x < a.clip.z && logical.y < a.clip.w && (w <= -0.000001 || w >= 0.000001)) {\n"
    "float2 sourcePoint = float2(dot(a.row0.xyz, point), dot(a.row1.xyz, point)) / w;\n";

static const char ciRenderCoordinates[] =
    "if (sourcePoint.x >= 0 && sourcePoint.y >= 0 && sourcePoint.x < a.sourceBounds.x && sourcePoint.y < a.sourceBounds.y) {\n"
    "float2 coordinate = sourcePoint / a.sourceBounds.xy;\n";

typedef enum { CIGPUCopy, CIGPUColorCube, CIGPUConvolution, CIGPUMorphology } CIGPUOperation;

static NSString *ciRenderShader(CIGPUOperation operation) {
    const BOOL cube=operation==CIGPUColorCube, convolution=operation==CIGPUConvolution;
    const BOOL morphology=operation==CIGPUMorphology;
    NSString *binding=operation!=CIGPUCopy ? @", texture2d<float> table [[texture(2)]], sampler nearest [[sampler(1)]]" : @"";
    NSString *lookup=cube ? @
        "if (p.value.a > 0) {\n"
        "float side = a.cube.x;\n"
        "float3 rgb = p.value.rgb / p.value.a;\n"
        "float3 base = clamp(rgb, float3(0), float3(1)) * (side - 1);\n"
        "float3 lo = min(floor(base), float3(side - 2));\n"
        "float3 t = (a.cube.y > 0 ? rgb * (side - 1) : base) - lo;\n"
        "float2 step = float2(1 / (side * side), 1 / side);\n"
        "float2 low = (float2(lo.x + lo.y * side, lo.z) + float2(0.5)) * step;\n"
        "float2 r = float2(step.x, 0);\n"
        "float2 g = float2(side * step.x, 0);\n"
        "float2 b = float2(0, step.y);\n"
        "float4 a0 = mix(table.sample(nearest, low), table.sample(nearest, low + r), t.x);\n"
        "float4 a1 = mix(table.sample(nearest, low + g), table.sample(nearest, low + g + r), t.x);\n"
        "float4 b0 = mix(table.sample(nearest, low + b), table.sample(nearest, low + b + r), t.x);\n"
        "float4 b1 = mix(table.sample(nearest, low + b + g), table.sample(nearest, low + b + g + r), t.x);\n"
        "float4 mapped = mix(mix(a0,a1,t.y),mix(b0,b1,t.y),t.z);\n"
        "p.value = p.value.a * float4(mapped.rgb * mapped.a, mapped.a);\n"
        "} else { p.value = float4(0); }\n" : @"";
    NSString *packed=@"p.value = source.sample(linear, coordinate);";
    NSString *planar=@
        "float l = (y.sample(linear, coordinate).r - a.scale.x) * a.scale.y;\n"
        "float2 chromaEdge = a.sourceBounds.zw;\n"
        "float2 chroma = (uv.sample(linear, clamp(coordinate, chromaEdge, float2(1) - chromaEdge)).rg - float2(a.scale.z)) * a.scale.w;\n"
        "float4 pixel = float4(l, chroma, 0);\n"
        "p.value = float4(dot(a.red, pixel), dot(a.green, pixel), dot(a.blue, pixel), 1);";
    if (convolution) {
        // Sparse taps are cached in a tiny sampled texture. The positions are
        // offsets in the input's pixel coordinates, independent of output crop.
        NSString *begin=@
            "float4 sum = float4(a.cube.y);\n"
            "for (int tap = 0; tap < int(a.cube.x); tap = tap + 1) {\n"
            "float4 weight = table.sample(nearest, float2((float(tap) + 0.5) / a.cube.z, 0.5));\n"
            "float2 at = sourcePoint + weight.xy;\n"
            "if (at.x >= 0 && at.y >= 0 && at.x < a.sourceBounds.x && at.y < a.sourceBounds.y) {\n"
            "float2 coordinate = at / a.sourceBounds.xy;\n";
        NSString *center=@
            "sourcePoint.x >= 0 && sourcePoint.y >= 0 && "
            "sourcePoint.x < a.sourceBounds.x && sourcePoint.y < a.sourceBounds.y";
        packed=[NSString stringWithFormat:
            @"%@ sum = sum + weight.z * source.sample(linear, coordinate); } }\n"
            "if (a.cube.w > 0) {\n"
            "    sum.a = 0;\n"
            "    if (%@) { sum.a = source.sample(linear, sourcePoint / a.sourceBounds.xy).a; }\n"
            "} p.value = sum;",begin,center];
        planar=[NSString stringWithFormat:
            @"%@ float l = (y.sample(linear, coordinate).r - a.scale.x) * a.scale.y;\n"
            "float2 uvPoint = (floor(at / 2.0) + float2(0.5)) * (2.0 * a.sourceBounds.zw);\n"
            "float2 chroma = (uv.sample(nearest, uvPoint).rg - float2(a.scale.z)) * a.scale.w;\n"
            "float4 pixel = float4(l, chroma, 0);\n"
            "float3 rgb = float3(dot(a.red, pixel), dot(a.green, pixel), dot(a.blue, pixel));\n"
            "rgb = floor(clamp(rgb, float3(0), float3(1)) * 255.0 + float3(0.5)) / 255.0;\n"
            "sum = sum + weight.z * float4(rgb, 1); } }\n"
            "if (a.cube.w > 0) { sum.a = (%@) ? 1.0 : 0.0; } p.value = sum;",begin,center];
    }
    if (morphology) {
        NSString *begin=@
            "float4 low = float4(1.0);\n"
            "float4 high = float4(0.0);\n"
            "for (int dy = -int(a.cube.x); dy <= int(a.cube.x); dy = dy + 1) {\n"
            "float2 row = table.sample(nearest, float2((abs(float(dy)) + 0.5) / (a.cube.x + 1.0), 0.5)).rg;\n"
            "int span = int(row.x);\n"
            "for (int dx = -span; dx <= span; dx = dx + 1) {\n"
            "if (abs(float(dx)) != row.y) {\n"
            "float2 at = sourcePoint + float2(float(dx), float(dy));\n"
            "float4 sample = float4(0.0);\n"
            "if (at.x >= 0 && at.y >= 0 && at.x < a.sourceBounds.x && at.y < a.sourceBounds.y) {\n"
            "float2 coordinate = at / a.sourceBounds.xy;\n";
        NSString *end=@
            "} low = min(low, sample); high = max(high, sample); } } }\n"
            "if (a.cube.y == 0.0) { p.value = low; }\n"
            "else if (a.cube.y == 1.0) { p.value = high; }\n"
            "else { p.value = float4((high.rgb - low.rgb) * 0.5, high.a); }";
        packed=[NSString stringWithFormat:@"%@ sample = source.sample(linear, coordinate); %@",begin,end];
        planar=[NSString stringWithFormat:
            @"%@ float l = (y.sample(linear, coordinate).r - a.scale.x) * a.scale.y;\n"
            "float2 uvPoint = (floor(at / 2.0) + float2(0.5)) * (2.0 * a.sourceBounds.zw);\n"
            "float2 chroma = (uv.sample(nearest, uvPoint).rg - float2(a.scale.z)) * a.scale.w;\n"
            "float4 pixel = float4(l, chroma, 0);\n"
            "float3 rgb = float3(dot(a.red, pixel), dot(a.green, pixel), dot(a.blue, pixel));\n"
            "rgb = floor(clamp(rgb, float3(0), float3(1)) * 255.0 + float3(0.5)) / 255.0;\n"
            "sample = float4(rgb, 1); %@",begin,end];
    }
    const char *coordinates=convolution || morphology ? "" : ciRenderCoordinates;
    const char *close=convolution || morphology ? "}" : "} }";
    return [NSString stringWithFormat:
        @"#include <metal_stdlib>\n"
        "using namespace metal;\n"
        "struct V { float4 pos [[attribute(0)]]; };\n"
        "struct Raster { float4 position [[position]]; float2 uv [[user(locn0)]]; };\n"
        "struct Fragment { float2 uv [[user(locn0)]]; };\n"
        "struct Pixel { float4 value [[color(0)]]; };\n"
        "struct Args { float4 row0; float4 row1; float4 row2; float4 clip; float4 sourceBounds; float4 outputOrigin; float4 scale; float4 red; float4 green; float4 blue; float4 cube; };\n"
        "vertex Raster ciVertex(V in [[stage_in]]) { Raster out = {}; out.position = float4(in.pos.xy, 0, 1); out.uv = float2(in.pos.z, 1 - in.pos.w); return out; }\n"
        "fragment Pixel ciPacked(Fragment v [[stage_in]], texture2d<float> source [[texture(0)]], sampler linear [[sampler(0)]], constant Args &a [[buffer(0)]]%@) {\n"
        "%s %s %@ %@ %s return p; }\n"
        "fragment Pixel ciPlanar(Fragment v [[stage_in]], texture2d<float> y [[texture(0)]], texture2d<float> uv [[texture(1)]], sampler linear [[sampler(0)]], constant Args &a [[buffer(0)]]%@) {\n"
        "%s %s %@ %@ %s return p; }\n",
        binding,ciRenderPosition,coordinates,packed,lookup,close,
        binding,ciRenderPosition,coordinates,planar,lookup,close];
}

typedef struct {
    float rows[3][4], clip[4], sourceBounds[4], outputOrigin[4];
    CILumaConversion color;
    float cube[4];
} CIGPURenderArgs;

static MTLPixelFormat surfaceMetalFormat(IOSurfaceRef surface) {
    switch (IOSurfaceGetPixelFormat(surface)) {
        case 'BGRA': return MTLPixelFormatBGRA8Unorm;
        case 'RGBA': return MTLPixelFormatRGBA8Unorm;
        case 'RGhA': return MTLPixelFormatRGBA16Float;
        default: return MTLPixelFormatInvalid;
    }
}

static CIFormat surfaceFormat(IOSurfaceRef surface) {
    switch (IOSurfaceGetPixelFormat(surface)) {
        case 'BGRA': return kCIFormatBGRA8;
        case 'RGBA': return kCIFormatRGBA8;
        case 'RGhA': return kCIFormatRGBAh;
        case kCVPixelFormatType_32ARGB: return kCIFormatARGB8;
        default: return 0;
    }
}

@interface MineCIGPURenderer : NSObject {
    id<MTLDevice> _device;
    id<MTLCommandQueue> _queue;
    id<MTLSamplerState> _sampler, _tableSampler;
    MTLBuffer *_vertices;
    id<MTLLibrary> _library, _cubeLibrary, _convolutionLibrary, _morphologyLibrary;
    NSMutableDictionary *_pipelines;
    CVMetalTextureCacheRef _cache;
    MineCIColorTable *_cachedTable;
    MTLTexture *_tableTexture;
    MineCIConvolution *_cachedKernel;
    MTLTexture *_kernelTexture;
    NSData *_cachedRowSpans;
    MTLTexture *_rowTexture;
    BOOL _checkedCube, _checkedConvolution, _checkedMorphology;
}
- (BOOL)render:(CIImage *)image toSurface:(IOSurfaceRef)surface bounds:(CGRect)bounds
       working:(CGColorSpaceRef)working output:(CGColorSpaceRef)output;
@end

@implementation MineCIGPURenderer
- (instancetype)init {
    if (!(self=[super init])) return nil;
    _device=MTLCreateSystemDefaultDevice();
    _queue=[_device newCommandQueue];
    if (!_queue || CVMetalTextureCacheCreate(NULL,NULL,_device,NULL,&_cache)) { [self release];return nil; }
    _pipelines=[NSMutableDictionary new];
    NSError *error=nil;
    _library=[_device newLibraryWithSource:ciRenderShader(CIGPUCopy) options:nil error:&error];
    if (!_library) traceGPU(error.localizedDescription);
    MTLSamplerDescriptor *sampler=[MTLSamplerDescriptor new];
    sampler.minFilter=MTLSamplerMinMagFilterLinear;
    sampler.magFilter=MTLSamplerMinMagFilterLinear;
    sampler.sAddressMode=MTLSamplerAddressModeClampToZero;
    sampler.tAddressMode=MTLSamplerAddressModeClampToZero;
    _sampler=[_device newSamplerStateWithDescriptor:sampler];
    sampler.minFilter=MTLSamplerMinMagFilterNearest;
    sampler.magFilter=MTLSamplerMinMagFilterNearest;
    _tableSampler=[_device newSamplerStateWithDescriptor:sampler];
    [sampler release];
    const float vertices[]={-1,-1,0,0, 3,-1,2,0, -1,3,0,2};
    _vertices=[_device newBufferWithLength:sizeof(vertices) options:MTLResourceStorageModeShared];
    if (!_library || !_sampler || !_vertices.contents) { [self release];return nil; }
    memcpy(_vertices.contents,vertices,sizeof(vertices));
    return self;
}
- (MTLRenderPipelineState *)pipelineForFormat:(MTLPixelFormat)format planar:(BOOL)planar operation:(CIGPUOperation)operation {
    NSNumber *key=@(format*8+2*operation+planar);
    @synchronized (_pipelines) {
        MTLRenderPipelineState *state=_pipelines[key];
        if (state) return state;
        if (operation==CIGPUColorCube && !_checkedCube) {
            _checkedCube=YES;
            NSError *error=nil;
            _cubeLibrary=[_device newLibraryWithSource:ciRenderShader(operation) options:nil error:&error];
            if (!_cubeLibrary) traceGPU(error.localizedDescription);
        }
        if (operation==CIGPUConvolution && !_checkedConvolution) {
            _checkedConvolution=YES;
            NSError *error=nil;
            _convolutionLibrary=[_device newLibraryWithSource:ciRenderShader(operation) options:nil error:&error];
            if (!_convolutionLibrary) traceGPU(error.localizedDescription);
        }
        if (operation==CIGPUMorphology && !_checkedMorphology) {
            _checkedMorphology=YES;
            NSError *error=nil;
            _morphologyLibrary=[_device newLibraryWithSource:ciRenderShader(operation) options:nil error:&error];
            if (!_morphologyLibrary) traceGPU(error.localizedDescription);
        }
        id<MTLLibrary> library=operation==CIGPUMorphology ? _morphologyLibrary :
            operation==CIGPUConvolution ? _convolutionLibrary :
            operation==CIGPUColorCube ? _cubeLibrary : _library;
        id<MTLFunction> vertex=[library newFunctionWithName:@"ciVertex"];
        id<MTLFunction> fragment=[library newFunctionWithName:planar ? @"ciPlanar" : @"ciPacked"];
        if (vertex && fragment) {
            MTLRenderPipelineDescriptor *descriptor=[MTLRenderPipelineDescriptor new];
            descriptor.vertexFunction=vertex;
            descriptor.fragmentFunction=fragment;
            descriptor.vertexStride=4*sizeof(float);
            [descriptor mineSetVertexAttributeLocation:0 components:4 offset:0];
            descriptor.colorAttachments[0].pixelFormat=format;
            NSError *error=nil;
            state=[_device newRenderPipelineStateWithDescriptor:descriptor error:&error];
            if (!state) traceGPU(error.localizedDescription);
            if (state) { _pipelines[key]=state;[state release]; }
            [descriptor release];
        }
        [vertex release];[fragment release];
        return state;
    }
}
- (MTLTexture *)textureForColorTable:(MineCIColorTable *)table {
    @synchronized (self) {
        if (_cachedTable && _cachedTable->texels==table->texels)
            return [[_tableTexture retain] autorelease];
        // Each texture row holds a full red-green slice at a fixed blue coordinate.
        NSUInteger width=table->side*table->side;
        MTLTextureDescriptor *descriptor=[MTLTextureDescriptor texture2DDescriptorWithPixelFormat:MTLPixelFormatRGBA32Float
            width:width height:table->side mipmapped:NO];
        descriptor.usage=MTLTextureUsageShaderRead;
        MTLTexture *texture=[_device newTextureWithDescriptor:descriptor];
        if (!texture) return nil;
        @try {
            [texture replaceRegion:MTLRegionMake2D(0,0,width,table->side) mipmapLevel:0
                withBytes:table->texels.bytes bytesPerRow:width*4*sizeof(float)];
        } @catch (NSException *error) {
            traceGPU(error.reason);
            [texture release];
            return nil;
        }
        [_tableTexture release]; _tableTexture=texture;
        [_cachedTable release]; _cachedTable=[table retain];
        traceGPU(@"color cube uploaded on GPU");
        return [[texture retain] autorelease];
    }
}
- (MTLTexture *)newNeighborhoodTexture:(const void *)bytes length:(NSUInteger)length {
    NSUInteger width=length/(4*sizeof(float));
    MTLTextureDescriptor *descriptor=[MTLTextureDescriptor texture2DDescriptorWithPixelFormat:MTLPixelFormatRGBA32Float
        width:width height:1 mipmapped:NO];
    descriptor.usage=MTLTextureUsageShaderRead;
    MTLTexture *texture=[_device newTextureWithDescriptor:descriptor];
    if (!texture) return nil;
    @try {
        [texture replaceRegion:MTLRegionMake2D(0,0,width,1) mipmapLevel:0
            withBytes:bytes bytesPerRow:length];
    } @catch (NSException *error) {
        traceGPU(error.reason);
        [texture release];
        return nil;
    }
    return texture;
}
- (MTLTexture *)textureForKernel:(MineCIConvolution *)kernel {
    @synchronized (self) {
        size_t bytes=MAX(kernel->count,1)*sizeof(CIConvolutionTap);
        if (_cachedKernel && kernel->count==_cachedKernel->count &&
            !memcmp(kernel->taps,_cachedKernel->taps,bytes))
            return [[_kernelTexture retain] autorelease];
        MTLTexture *texture=[self newNeighborhoodTexture:kernel->taps length:bytes];
        if (!texture) return nil;
        [_kernelTexture release];_kernelTexture=texture;
        [_cachedKernel release];_cachedKernel=[kernel retain];
        return [[texture retain] autorelease];
    }
}
- (MTLTexture *)textureForRowSpans:(NSData *)rowSpans {
    @synchronized (self) {
        if ([_cachedRowSpans isEqualToData:rowSpans]) return [[_rowTexture retain] autorelease];
        MTLTexture *texture=[self newNeighborhoodTexture:rowSpans.bytes length:rowSpans.length];
        if (!texture) return nil;
        [_rowTexture release];_rowTexture=texture;
        [_cachedRowSpans release];_cachedRowSpans=[rowSpans retain];
        return [[texture retain] autorelease];
    }
}
- (BOOL)render:(CIImage *)image toSurface:(IOSurfaceRef)surface bounds:(CGRect)bounds
       working:(CGColorSpaceRef)working output:(CGColorSpaceRef)output {
    CVPixelBufferRef source=NULL;
    MineProjective inverse;
    CGRect clip;
    MineCIColorTable *table=nil;
    MineCIConvolution *kernel=nil;
    MineCIMorphology *morphology=nil;
    MTLPixelFormat targetFormat=surfaceMetalFormat(surface);
    if (!targetFormat || ![image mineGPUInput:&source inverse:&inverse clip:&clip table:&table
        convolution:&kernel morphology:&morphology working:working output:output] ||
        !source || CVPixelBufferGetIOSurface(source)==surface) return NO;
    if (CGRectIsInfinite(clip)) clip=bounds;
    size_t sourceWidth=CVPixelBufferGetWidth(source),sourceHeight=CVPixelBufferGetHeight(source);
    OSType format=CVPixelBufferGetPixelFormatType(source);
    BOOL planar=CVPixelBufferIsPlanar(source);
    if (!planar && (format!=kCVPixelFormatType_32BGRA || alphaMode(source)!=CIAlphaPremultiplied)) return NO;
    // Planar convolution samples at pixel centers so the conversion agrees
    // with the CPU reconstruction before any fractional resampling.
    if ((kernel || morphology) && planar && (inverse.v[0][0]!=1 || inverse.v[0][1]!=0 || inverse.v[1][0]!=0 ||
        inverse.v[1][1]!=1 || inverse.v[2][0]!=0 || inverse.v[2][1]!=0 || inverse.v[2][2]!=1 ||
        floor(inverse.v[0][2])!=inverse.v[0][2] || floor(inverse.v[1][2])!=inverse.v[1][2])) return NO;
    CIGPUOperation operation=morphology ? CIGPUMorphology : kernel ? CIGPUConvolution : table ? CIGPUColorCube : CIGPUCopy;
    MTLRenderPipelineState *pipeline=[self pipelineForFormat:targetFormat planar:planar operation:operation];
    if (!pipeline) return NO;
    MTLTexture *tableTexture=morphology ? [self textureForRowSpans:morphology->rowSpans] :
        kernel ? [self textureForKernel:kernel] : table ? [self textureForColorTable:table] : nil;
    if (operation!=CIGPUCopy && (!tableTexture || !_tableSampler)) return NO;
    CVMetalTextureRef primary=NULL,secondary=NULL;
    NSDictionary *attributes=@{(id)kCVMetalTextureUsage:@(MTLTextureUsageShaderRead)};
    CVReturn status=CVMetalTextureCacheCreateTextureFromImage(NULL,_cache,source,(CFDictionaryRef)attributes,
        planar ? MTLPixelFormatR8Unorm : MTLPixelFormatBGRA8Unorm,sourceWidth,sourceHeight,0,&primary);
    if (!status && planar) status=CVMetalTextureCacheCreateTextureFromImage(NULL,_cache,source,(CFDictionaryRef)attributes,
        MTLPixelFormatRG8Unorm,CVPixelBufferGetWidthOfPlane(source,1),CVPixelBufferGetHeightOfPlane(source,1),1,&secondary);
    if (status) {
        traceGPU([NSString stringWithFormat:@"pixel-buffer import failed (%d)",status]);
        CFRelease(primary);CFRelease(secondary);return NO;
    }

    MTLTextureDescriptor *descriptor=[MTLTextureDescriptor texture2DDescriptorWithPixelFormat:targetFormat
        width:IOSurfaceGetWidth(surface) height:IOSurfaceGetHeight(surface) mipmapped:NO];
    descriptor.usage=MTLTextureUsageRenderTarget;
    MTLTexture *destination=[_device newTextureWithDescriptor:descriptor iosurface:surface plane:0];
    MTLCommandBuffer *command=destination ? [_queue commandBuffer] : nil;
    MTLRenderPassDescriptor *pass=[MTLRenderPassDescriptor renderPassDescriptor];
    pass.colorAttachments[0].texture=destination;
    pass.colorAttachments[0].loadAction=MTLLoadActionLoad;
    pass.colorAttachments[0].storeAction=MTLStoreActionStore;
    MTLRenderCommandEncoder *encoder=[command renderCommandEncoderWithDescriptor:pass];
    if (encoder) {
        CIGPURenderArgs args={0};
        for (unsigned r=0;r<3;++r) for (unsigned c=0;c<3;++c) args.rows[r][c]=(float)inverse.v[r][c];
        args.clip[0]=NSMinX(clip);args.clip[1]=NSMinY(clip);args.clip[2]=NSMaxX(clip);args.clip[3]=NSMaxY(clip);
        args.sourceBounds[0]=sourceWidth;args.sourceBounds[1]=sourceHeight;
        args.outputOrigin[0]=bounds.origin.x;args.outputOrigin[1]=bounds.origin.y;
        args.outputOrigin[2]=destination.width;args.outputOrigin[3]=destination.height;
        if (planar) {
            // Chroma centers sit inside the luma edges for a subsampled image.
            args.sourceBounds[2]=0.5f/CVPixelBufferGetWidthOfPlane(source,1);
            args.sourceBounds[3]=0.5f/CVPixelBufferGetHeightOfPlane(source,1);
            args.color=lumaConversion(source);
        }
        if (table) { args.cube[0]=table->side;args.cube[1]=table->extrapolate; }
        if (kernel) {
            args.cube[0]=kernel->count;args.cube[1]=kernel->bias;args.cube[2]=MAX(kernel->count,1);
            args.cube[3]=kernel->rgbOnly;
        }
        if (morphology) { args.cube[0]=morphology->vertical;args.cube[1]=morphology->operation; }
        [encoder setRenderPipelineState:pipeline];
        [encoder setVertexBuffer:_vertices offset:0 atIndex:0];
        [encoder setFragmentTexture:(MTLTexture *)CVMetalTextureGetTexture(primary) atIndex:0];
        if (secondary) [encoder setFragmentTexture:(MTLTexture *)CVMetalTextureGetTexture(secondary) atIndex:1];
        if (tableTexture) {
            [encoder setFragmentTexture:tableTexture atIndex:2];
            [encoder setFragmentSamplerState:_tableSampler atIndex:1];
        }
        [encoder setFragmentSamplerState:_sampler atIndex:0];
        [encoder setFragmentBytes:&args length:sizeof(args) atIndex:0];
        [encoder setScissorRect:(MTLScissorRect){0,0,(NSUInteger)bounds.size.width,(NSUInteger)bounds.size.height}];
        [encoder drawPrimitives:MTLPrimitiveTypeTriangle vertexStart:0 vertexCount:3];
        [encoder endEncoding];
        [command commit];
        [command waitUntilCompleted];
    }
    [destination release];
    CFRelease(primary);CFRelease(secondary);
    if (command.error) traceGPU(command.error.localizedDescription);
    if (table && encoder && !command.error) traceGPU(@"color cube rendered on GPU");
    if (kernel && encoder && !command.error) traceGPU(@"convolution rendered on GPU");
    if (morphology && encoder && !command.error) traceGPU(@"morphology rendered on GPU");
    return encoder && !command.error;
}
- (void)dealloc {
    CFRelease(_cache);
    [_vertices release];[_sampler release];[_pipelines release];[_library release];[_cubeLibrary release];
    [_tableSampler release];
    [_tableTexture release];[_cachedTable release];[_kernelTexture release];[_cachedKernel release];
    [_convolutionLibrary release];[_queue release];[_device release];
    [_morphologyLibrary release];[_rowTexture release];[_cachedRowSpans release];
    [super dealloc];
}
@end

@implementation CIContext {
    CGColorSpaceRef _workingColorSpace, _outputColorSpace;
    BOOL _premultiplied, _software, _workingUnmanaged, _outputUnmanaged;
    CIFormat _workingFormat;
    MineCIGPURenderer *_gpu;
    BOOL _checkedGPU;
}
+ (instancetype)contextWithOptions:(NSDictionary *)options{return [[[self alloc]initWithOptions:options]autorelease];}
- (instancetype)init{return [self initWithOptions:nil];}
- (instancetype)initWithOptions:(NSDictionary *)options {
    if(!optionsValid(options,@[kCIContextOutputPremultiplied,kCIContextHighQualityDownsample,kCIContextUseSoftwareRenderer,
                               kCIContextWorkingColorSpace,kCIContextOutputColorSpace,kCIContextWorkingFormat,@"use_software_renderer"])){
        [self release];return nil;
    }
    id working=options[kCIContextWorkingColorSpace],output=options[kCIContextOutputColorSpace];
    if ((working && working!=NSNull.null && (!isCIColorSpace(working) || CGColorSpaceGetModel((CGColorSpaceRef)working)!=kCGColorSpaceModelRGB)) ||
        (output && output!=NSNull.null && (!isCIColorSpace(output) || CGColorSpaceGetModel((CGColorSpaceRef)output)!=kCGColorSpaceModelRGB))) {
        [self release];return nil;
    }
    NSNumber *format=options[kCIContextWorkingFormat];
    if (format && (![format isKindOfClass:NSNumber.class] || !formatBytes(format.intValue))) { [self release];return nil; }
    if ((self=[super init])) {
        _premultiplied=!options[kCIContextOutputPremultiplied] || [options[kCIContextOutputPremultiplied] boolValue];
        _software=[(options[kCIContextUseSoftwareRenderer] ?: options[@"use_software_renderer"]) boolValue];
        _workingFormat=format ? format.intValue : kCIFormatRGBAh;
        _workingUnmanaged=working==NSNull.null;_outputUnmanaged=output==NSNull.null;
        if (!_workingUnmanaged) _workingColorSpace=working ? CGColorSpaceRetain((CGColorSpaceRef)working) :
            CGColorSpaceCreateWithName(kCGColorSpaceExtendedLinearSRGB);
        if (!_outputUnmanaged) _outputColorSpace=output ? CGColorSpaceRetain((CGColorSpaceRef)output) :
            CGColorSpaceCreateWithName(kCGColorSpaceSRGB);
    }
    return self;
}
- (CGColorSpaceRef)workingColorSpace { return _workingColorSpace; }
- (CIFormat)workingFormat { return _workingFormat; }
- (BOOL)mineRender:(CIImage *)image toBytes:(void *)data rowBytes:(size_t)stride bounds:(CGRect)rect
            format:(CIFormat)format colorSpace:(CGColorSpaceRef)space {
    CIImage *raster=[image mineRasterizedInWorkingSpace:_workingColorSpace];
    if (!raster) return NO;
    CGColorSpaceRef input=raster.colorSpace;
    CGColorConversionInfoRef transform=NULL;
    if (!_workingUnmanaged && input && space && input!=space &&
        !equalColorSpace(input,space)) {
        transform=CGColorConversionInfoCreate(input,space);
        if (!transform) return NO;
    }
    size_t bpp=formatBytes(format),width=rect.size.width,height=rect.size.height;
    for (size_t y=0;y<height;++y) for (size_t x=0;x<width;++x) {
        float pixel[4];
        [raster mineSampleX:rect.origin.x+x+.5 y:rect.origin.y+y+.5 output:pixel];
        float alpha=pixel[3];
        if (transform || !_premultiplied) {
            double rgb[3]={0},converted[3];
            if (alpha>0) for (unsigned c=0;c<3;++c) rgb[c]=pixel[c]/alpha;
            if (transform && mine_cgcolor_transform_components(transform,3,rgb,3,converted,1))
                memcpy(rgb,converted,sizeof(rgb));
            for (unsigned c=0;c<3;++c) pixel[c]=rgb[c]*(_premultiplied ? alpha : 1);
        }
        uint8_t *destination=(uint8_t *)data+y*stride+x*bpp;
        if (format==kCIFormatRGBAf) {
            memcpy(destination,pixel,sizeof(pixel));
        } else if (format==kCIFormatRGBAh) {
            uint16_t half[4];
            for (unsigned c=0;c<4;++c) half[c]=mine_float_to_half(pixel[c]);
            memcpy(destination,half,sizeof(half));
        } else if (format==kCIFormatARGB8) {
            destination[0]=pixelByte(alpha);
            for (unsigned c=0;c<3;++c) destination[c+1]=pixelByte(pixel[c]);
        } else {
            BOOL bgra=format==kCIFormatBGRA8;
            destination[0]=pixelByte(pixel[bgra ? 2 : 0]);destination[1]=pixelByte(pixel[1]);
            destination[2]=pixelByte(pixel[bgra ? 0 : 2]);destination[3]=pixelByte(alpha);
        }
    }
    CFRelease(transform);
    return YES;
}
- (void)render:(CIImage *)image toBitmap:(void *)data rowBytes:(size_t)stride bounds:(CGRect)rect format:(CIFormat)format colorSpace:(CGColorSpaceRef)space {
    size_t width=0,height=0,bpp=formatBytes(format);
    if(![image isKindOfClass:CIImage.class]||!data||!bpp||!finiteRect(rect)||!sizeValid(rect.size,&width,&height)||
       stride<width*bpp||stride>SIZE_MAX/height||(space&&CGColorSpaceGetModel(space)!=kCGColorSpaceModelRGB))
        invalid(@"CIContext bitmap render requires a supported pixel format, integral bounds and valid storage");
    if (![self mineRender:image toBytes:data rowBytes:stride bounds:rect format:format colorSpace:space ?: _outputColorSpace])
        invalid(@"Core Image could not render the requested bitmap");
}
- (CGImageRef)createCGImage:(CIImage *)image fromRect:(CGRect)rect {
    size_t width=0,height=0;
    if(![image isKindOfClass:CIImage.class]||!finiteRect(rect)||!sizeValid(rect.size,&width,&height))return NULL;
    uint8_t *bitmap=malloc(width*height*4);if(!bitmap)return NULL;
    CGColorSpaceRef fallback=NULL;
    CGColorSpaceRef space=_workingUnmanaged || _outputUnmanaged ? image.colorSpace : _outputColorSpace;
    if (!space) space=fallback=CGColorSpaceCreateDeviceRGB();
    if (![self mineRender:image toBytes:bitmap rowBytes:width*4 bounds:rect format:kCIFormatBGRA8 colorSpace:space]) {
        free(bitmap);CGColorSpaceRelease(fallback);return NULL;
    }
    CGDataProviderRef provider=CGDataProviderCreateWithData(NULL,bitmap,width*height*4,releaseCIBitmap);
    if(!provider){free(bitmap);CGColorSpaceRelease(fallback);return NULL;}
    unsigned alpha=_premultiplied ? kCGImageAlphaPremultipliedFirst : kCGImageAlphaFirst;
    CGImageRef result=CGImageCreate(width,height,8,32,width*4,space,alpha|kCGBitmapByteOrder32Little,provider,NULL,false,kCGRenderingIntentDefault);
    CGColorSpaceRelease(fallback);CGDataProviderRelease(provider);return result;
}
- (MineCIGPURenderer *)mineGPURenderer {
    @synchronized (self) {
        if (!_checkedGPU) { _gpu=[MineCIGPURenderer new];_checkedGPU=YES; }
        return [[_gpu retain] autorelease];
    }
}
- (void)render:(CIImage *)image toIOSurface:(IOSurfaceRef)surface bounds:(CGRect)rect colorSpace:(CGColorSpaceRef)space {
    size_t width=0,height=0,stride=IOSurfaceGetBytesPerRow(surface);
    CIFormat format=surfaceFormat(surface);
    size_t bpp=formatBytes(format);
    if (![image isKindOfClass:CIImage.class] || !surface || !bpp || !finiteRect(rect) ||
        !sizeValid(rect.size,&width,&height) || width>IOSurfaceGetWidth(surface) || height>IOSurfaceGetHeight(surface) ||
        stride<width*bpp || stride>SIZE_MAX/height || IOSurfaceGetAllocSize(surface)<stride*height ||
        (space && CGColorSpaceGetModel(space)!=kCGColorSpaceModelRGB)) invalid(@"Unsupported Core Image IOSurface target");
    if (!_software && _premultiplied && [[self mineGPURenderer] render:image toSurface:surface bounds:rect
        working:_workingColorSpace output:_workingUnmanaged ? NULL : space]) return;
    if (IOSurfaceLock(surface,0,NULL)) invalid(@"Core Image could not acquire the IOSurface");
    @try {
        void *base=IOSurfaceGetBaseAddress(surface);
        if (!base || ![self mineRender:image toBytes:base rowBytes:stride bounds:rect format:format colorSpace:space])
            invalid(@"Core Image could not render into the IOSurface");
    } @finally { IOSurfaceUnlock(surface,0,NULL); }
}
- (void)render:(CIImage *)image toCVPixelBuffer:(CVPixelBufferRef)buffer {
    [self render:image toCVPixelBuffer:buffer bounds:NSMakeRect(0,0,CVPixelBufferGetWidth(buffer),CVPixelBufferGetHeight(buffer)) colorSpace:NULL];
}
- (void)render:(CIImage *)image toCVPixelBuffer:(CVPixelBufferRef)buffer bounds:(CGRect)rect colorSpace:(CGColorSpaceRef)space {
    IOSurfaceRef surface=CVPixelBufferGetIOSurface(buffer);
    if (surface && surfaceFormat(surface)) { [self render:image toIOSurface:surface bounds:rect colorSpace:space];return; }
    size_t width=0,height=0,stride=CVPixelBufferGetBytesPerRow(buffer);
    OSType pixelFormat=CVPixelBufferGetPixelFormatType(buffer);
    CIFormat format=pixelFormat=='BGRA' ? kCIFormatBGRA8 : pixelFormat==kCVPixelFormatType_32ARGB ? kCIFormatARGB8 :
        pixelFormat=='RGBA' ? kCIFormatRGBA8 : pixelFormat=='RGhA' ? kCIFormatRGBAh : 0;
    size_t bpp=formatBytes(format);
    if(![image isKindOfClass:CIImage.class]||!bpp||!finiteRect(rect)||!sizeValid(rect.size,&width,&height)||CVPixelBufferIsPlanar(buffer)||
       width>CVPixelBufferGetWidth(buffer)||height>CVPixelBufferGetHeight(buffer)||stride<width*bpp||
       stride>SIZE_MAX/height||CVPixelBufferGetDataSize(buffer)<stride*height||
       (space && CGColorSpaceGetModel(space)!=kCGColorSpaceModelRGB)||CVPixelBufferLockBaseAddress(buffer,0)!=0)
        invalid(@"CIContext pixel-buffer render requires writable packed RGB pixels");
    @try {
        unsigned char *base=CVPixelBufferGetBaseAddress(buffer);
        if (!base || ![self mineRender:image toBytes:base rowBytes:stride bounds:rect format:format colorSpace:space])
            invalid(@"Core Image could not render into the pixel buffer");
    } @finally { CVPixelBufferUnlockBaseAddress(buffer,0); }
}
- (void)clearCaches {
    @synchronized (self) { [_gpu autorelease];_gpu=nil;_checkedGPU=NO; }
}
- (void)reclaimResources { [self clearCaches]; }
- (void)dealloc {
    [_gpu release];CGColorSpaceRelease(_workingColorSpace);CGColorSpaceRelease(_outputColorSpace);[super dealloc];
}
@end

@interface MineCIPerspectiveFilter : CIFilter
@property(retain) CIImage *inputImage;
@property(retain) CIVector *inputTopLeft, *inputTopRight, *inputBottomLeft, *inputBottomRight;
@end

@implementation MineCIPerspectiveFilter
- (instancetype)init { if ((self=[super init])) [self setDefaults]; return self; }
- (NSArray *)inputKeys { return @[kCIInputImageKey,@"inputTopLeft",@"inputTopRight",@"inputBottomLeft",@"inputBottomRight"]; }
- (void)setDefaults {
    self.inputTopLeft=[CIVector vectorWithX:118 Y:484];
    self.inputTopRight=[CIVector vectorWithX:646 Y:507];
    self.inputBottomLeft=[CIVector vectorWithX:155 Y:153];
    self.inputBottomRight=[CIVector vectorWithX:548 Y:140];
}
- (CIImage *)outputImage {
    CGRect source=_inputImage.extent;
    if (!_inputImage || CGRectIsNull(source) || source.size.width<=0 || source.size.height<=0 ||
        !_inputTopLeft || !_inputTopRight || !_inputBottomLeft || !_inputBottomRight) return nil;
    CGPoint bl=_inputBottomLeft.CGPointValue, br=_inputBottomRight.CGPointValue;
    CGPoint tl=_inputTopLeft.CGPointValue, tr=_inputTopRight.CGPointValue;
    MineProjective forward;
    if (!mineProjectiveUnitToQuad(bl,br,tr,tl,&forward)) return nil;
    MineProjective normalized=mineProjectiveFromAffine(CGAffineTransformMake(1/source.size.width,0,0,1/source.size.height,
        -source.origin.x/source.size.width,-source.origin.y/source.size.height));
    double left=fmin(fmin(bl.x,br.x),fmin(tl.x,tr.x)), right=fmax(fmax(bl.x,br.x),fmax(tl.x,tr.x));
    double bottom=fmin(fmin(bl.y,br.y),fmin(tl.y,tr.y)), top=fmax(fmax(bl.y,br.y),fmax(tl.y,tr.y));
    return [_inputImage mineImageByProjecting:mineProjectiveMultiply(forward,normalized) extent:CGRectMake(left,bottom,right-left,top-bottom)];
}
- (void)dealloc {
    [_inputImage release];[_inputTopLeft release];[_inputTopRight release];[_inputBottomLeft release];[_inputBottomRight release];
    [super dealloc];
}
@end

@interface MineCICropFilter : CIFilter
@property(retain) CIImage *inputImage;
@property(retain) CIVector *inputRectangle;
@end

@implementation MineCICropFilter
- (NSArray *)inputKeys { return @[kCIInputImageKey,@"inputRectangle"]; }
- (CIImage *)outputImage { return _inputRectangle ? [_inputImage imageByCroppingToRect:_inputRectangle.CGRectValue] : _inputImage; }
- (void)dealloc { [_inputImage release];[_inputRectangle release];[super dealloc]; }
@end

static CIImage *mineApplyPointFilter(CIImage *source, void (^op)(float *r, float *g, float *b, float *a)) {
    if (!source || CGRectIsNull(source.extent) || CGRectIsEmpty(source.extent) || CGRectIsInfinite(source.extent))
        return nil;
    CGRect ext = CGRectIntegral(source.extent);
    size_t w = 0, h = 0;
    if (!sizeValid(ext.size, &w, &h)) return nil;
    CIImage *raster = [source mineRasterizedImage];
    if (!raster) return nil;
    NSMutableData *outData = [NSMutableData dataWithLength:w * h * 4];
    uint8_t *dst = outData.mutableBytes;
    if (!dst) return nil;
    for (size_t y = 0; y < h; ++y) {
        for (size_t x = 0; x < w; ++x) {
            float p[4];
            [raster mineSampleX:ext.origin.x + x + 0.5 y:ext.origin.y + y + 0.5 output:p];
            float a = p[3];
            float r = a > 1e-6f ? p[0] / a : 0.f;
            float g = a > 1e-6f ? p[1] / a : 0.f;
            float b = a > 1e-6f ? p[2] / a : 0.f;
            op(&r, &g, &b, &a);
            if (a < 0.f) a = 0.f; else if (a > 1.f) a = 1.f;
            uint8_t *q = dst + (y * w + x) * 4;
            q[0] = pixelByte(r * a);
            q[1] = pixelByte(g * a);
            q[2] = pixelByte(b * a);
            q[3] = pixelByte(a);
        }
    }
    return [[[CIImage alloc] mineInitRGBA:outData extent:ext space:source.colorSpace] autorelease];
}

@interface MineCIGenericBuiltInFilter : CIFilter {
    NSString *_name;
    NSMutableDictionary *_values;
}
- (instancetype)initWithBuiltInName:(NSString *)name;
@end

@interface MineCIColorCubeFilter : CIFilter <CIColorCube, CIColorCubeWithColorSpace>
- (instancetype)initWithExplicitColorSpace:(BOOL)explicit;
@end

@implementation MineCIColorCubeFilter {
    BOOL _explicitColorSpace;
    BOOL _extrapolateWasSet;
    CGColorSpaceRef _colorSpace;
}
@synthesize inputImage=_inputImage, cubeDimension=_cubeDimension, cubeData=_cubeData, extrapolate=_extrapolate;
- (instancetype)initWithExplicitColorSpace:(BOOL)explicit {
    if ((self=[super init])) { _explicitColorSpace=explicit;[self setDefaults]; }
    return self;
}
- (CGColorSpaceRef)colorSpace { return _colorSpace; }
- (void)setExtrapolate:(BOOL)extrapolate {
    _extrapolate=extrapolate;
    _extrapolateWasSet=YES;
}
- (void)setColorSpace:(CGColorSpaceRef)space {
    if (space==_colorSpace) return;
    if (space && (!isCIColorSpace((id)space) || CGColorSpaceGetModel(space)!=kCGColorSpaceModelRGB))
        invalid(@"Color cube requires an RGB color space");
    CGColorSpaceRetain(space);
    CGColorSpaceRelease(_colorSpace);
    _colorSpace=space;
}
- (NSArray *)inputKeys {
    NSArray *keys=@[kCIInputImageKey,@"inputCubeDimension",@"inputCubeData",@"inputExtrapolate"];
    return _explicitColorSpace ? [keys arrayByAddingObject:@"inputColorSpace"] : keys;
}
- (NSDictionary *)attributes {
    NSMutableDictionary *result=[@{@"CIAttributeFilterName": _explicitColorSpace ? @"CIColorCubeWithColorSpace" : @"CIColorCube",
        @"CIAttributeFilterCategories": @[kCICategoryColorEffect,kCICategoryBuiltIn],
        kCIInputImageKey: @{kCIAttributeClass:@"CIImage"},
        @"inputCubeDimension": @{kCIAttributeClass:@"NSNumber",kCIAttributeType:@"CIAttributeTypeCount",
                                  kCIAttributeDefault:@2,kCIAttributeSliderMin:@2,kCIAttributeSliderMax:@128},
        @"inputCubeData": @{kCIAttributeClass:@"NSData"},
        @"inputExtrapolate": @{kCIAttributeClass:@"NSNumber",kCIAttributeType:@"CIAttributeTypeBoolean",
                                kCIAttributeDefault:@NO}} mutableCopy];
    if (_explicitColorSpace) result[@"inputColorSpace"]=@{kCIAttributeClass:@"CGColorSpace"};
    return [result autorelease];
}
- (id)valueForKey:(NSString *)key {
    if ([key isEqualToString:@"inputCubeDimension"]) return @(_cubeDimension);
    if ([key isEqualToString:@"inputCubeData"]) return _cubeData;
    if ([key isEqualToString:@"inputExtrapolate"])
        return _explicitColorSpace && !_extrapolateWasSet ? nil : @(_extrapolate);
    if (_explicitColorSpace && [key isEqualToString:@"inputColorSpace"]) return (id)_colorSpace;
    return [super valueForKey:key];
}
- (void)setValue:(id)value forKey:(NSString *)key {
    if ([key isEqualToString:@"inputCubeDimension"]) self.cubeDimension=[value floatValue];
    else if ([key isEqualToString:@"inputCubeData"]) self.cubeData=value;
    else if ([key isEqualToString:@"inputExtrapolate"]) self.extrapolate=[value boolValue];
    else if (_explicitColorSpace && [key isEqualToString:@"inputColorSpace"])
        self.colorSpace=value==NSNull.null ? NULL : (CGColorSpaceRef)value;
    else [super setValue:value forKey:key];
}
- (void)setDefaults {
    static const float identity[][4]={
        {0,0,0,1}, {1,0,0,1}, {0,1,0,1}, {1,1,0,1},
        {0,0,1,1}, {1,0,1,1}, {0,1,1,1}, {1,1,1,1}
    };
    self.cubeDimension=2;
    self.cubeData=[NSData dataWithBytes:identity length:sizeof(identity)];
    self.colorSpace=NULL;
    _extrapolate=NO;
    _extrapolateWasSet=NO;
}
- (CIImage *)outputImage {
    if (![_inputImage isKindOfClass:CIImage.class] || ![_cubeData isKindOfClass:NSData.class] ||
        !isfinite(_cubeDimension) || _cubeDimension<2 || _cubeDimension>128 || floorf(_cubeDimension)!=_cubeDimension)
        return nil;
    unsigned side=(unsigned)_cubeDimension;
    size_t byteCount=(size_t)side*side*side*4*sizeof(float);
    if (_cubeData.length!=byteCount) return nil;
    MineCIColorTable *table=[MineCIColorTable new];
    table->texels=((uintptr_t)_cubeData.bytes & (_Alignof(float)-1)) ?
        [[NSData alloc] initWithBytes:_cubeData.bytes length:byteCount] : [_cubeData copy];
    table->space=CGColorSpaceRetain(_explicitColorSpace ? _colorSpace : NULL);
    table->side=side;table->extrapolate=_extrapolate;
    CIImage *image=[_inputImage mineImageWithColorTable:table];
    [table release];
    return image;
}
- (void)dealloc {
    [_inputImage release];[_cubeData release];CGColorSpaceRelease(_colorSpace);
    [super dealloc];
}
@end

typedef struct {
    NSString *name;
    unsigned width, height;
    BOOL rgbOnly;
} CIConvolutionFilterSpec;

static const CIConvolutionFilterSpec convolutionFilters[] = {
    {@"CIConvolution3X3",3,3,NO}, {@"CIConvolution5X5",5,5,NO}, {@"CIConvolution7X7",7,7,NO},
    {@"CIConvolution9Horizontal",9,1,NO}, {@"CIConvolution9Vertical",1,9,NO},
    {@"CIConvolutionRGB3X3",3,3,YES}, {@"CIConvolutionRGB5X5",5,5,YES}, {@"CIConvolutionRGB7X7",7,7,YES},
    {@"CIConvolutionRGB9Horizontal",9,1,YES}, {@"CIConvolutionRGB9Vertical",1,9,YES},
};

static const CIConvolutionFilterSpec *convolutionSpec(NSString *name) {
    for (size_t i=0;i<sizeof(convolutionFilters)/sizeof(*convolutionFilters);++i)
        if ([name isEqualToString:convolutionFilters[i].name]) return convolutionFilters+i;
    return NULL;
}

@interface MineCIConvolutionFilter : CIFilter <CIConvolution>
- (instancetype)initWithSpec:(const CIConvolutionFilterSpec *)spec;
@end

@implementation MineCIConvolutionFilter {
    const CIConvolutionFilterSpec *_spec;
}
@synthesize inputImage=_inputImage, weights=_weights, bias=_bias;
- (instancetype)initWithSpec:(const CIConvolutionFilterSpec *)spec {
    if ((self=[super init])) { _spec=spec;[self setDefaults]; }
    return self;
}
- (CIVector *)identityWeights {
    CGFloat values[49]={0};
    unsigned count=_spec->width*_spec->height;
    values[count/2]=1;
    return [CIVector vectorWithValues:values count:count];
}
- (void)setDefaults {
    self.weights=[self identityWeights];
    self.bias=0;
}
- (NSArray *)inputKeys {
    return @[kCIInputImageKey,kCIInputWeightsKey,kCIInputBiasKey];
}
- (NSDictionary *)attributes {
    CIVector *identity=[self identityWeights];
    return @{@"CIAttributeFilterName":_spec->name,
        @"CIAttributeFilterCategories":@[kCICategoryStylize,kCICategoryBuiltIn,@"CICategoryStillImage",@"CICategoryVideo"],
        kCIInputImageKey:@{kCIAttributeClass:@"CIImage"},
        kCIInputWeightsKey:@{kCIAttributeClass:@"CIVector",kCIAttributeDefault:identity,@"CIAttributeIdentity":identity},
        kCIInputBiasKey:@{kCIAttributeClass:@"NSNumber",kCIAttributeType:@"CIAttributeTypeDistance",
                         kCIAttributeDefault:@0,@"CIAttributeIdentity":@0}};
}
- (id)valueForKey:(NSString *)key {
    if ([key isEqualToString:kCIInputWeightsKey]) return _weights;
    if ([key isEqualToString:kCIInputBiasKey]) return @(_bias);
    return [super valueForKey:key];
}
- (void)setValue:(id)value forKey:(NSString *)key {
    if ([key isEqualToString:kCIInputWeightsKey]) self.weights=value;
    else if ([key isEqualToString:kCIInputBiasKey]) self.bias=[value floatValue];
    else [super setValue:value forKey:key];
}
- (CIImage *)outputImage {
    if (![_inputImage isKindOfClass:CIImage.class] || ![_weights isKindOfClass:CIVector.class] ||
        _weights.count!=_spec->width*_spec->height || !isfinite(_bias)) return nil;
    MineCIConvolution *kernel=[[MineCIConvolution new] autorelease];
    kernel->bias=_bias;
    kernel->rgbOnly=_spec->rgbOnly;
    int radiusX=(int)(_spec->width/2), radiusY=(int)(_spec->height/2);
    for (unsigned row=0;row<_spec->height;++row) for (unsigned col=0;col<_spec->width;++col) {
        float value=[_weights valueAtIndex:row*_spec->width+col];
        if (!isfinite(value)) return nil;
        if (!value) continue;
        int x=(int)col-radiusX, y=(int)row-radiusY;
        kernel->taps[kernel->count++]=(CIConvolutionTap){x,y,value,0};
    }
    CIConvolutionTap first=kernel->taps[0];
    if (!_bias && kernel->count==1 && !first.x && !first.y && first.weight==1)
        return [[_inputImage retain] autorelease];
    CGRect input=_inputImage.extent;
    if (_bias) kernel->extent=CGRectInfinite;
    else if (CGRectIsNull(input) || CGRectIsInfinite(input)) kernel->extent=input;
    else kernel->extent=CGRectInset(input,-radiusX,-radiusY);
    return [_inputImage mineImageWithConvolution:kernel];
}
- (void)dealloc {
    [_inputImage release];[_weights release];[super dealloc];
}
@end

static CIFilter<CIConvolution> *newConvolutionFilter(const CIConvolutionFilterSpec *spec) {
    return [[[MineCIConvolutionFilter alloc] initWithSpec:spec] autorelease];
}

typedef struct {
    NSString *name;
    CIMorphologyOperation operation;
    BOOL rectangle;
} CIMorphologyFilterSpec;

static const CIMorphologyFilterSpec morphologyFilters[] = {
    {@"CIMorphologyMinimum",CIMorphologyMin,NO},
    {@"CIMorphologyMaximum",CIMorphologyMax,NO},
    {@"CIMorphologyGradient",CIMorphologyDifference,NO},
    {@"CIMorphologyRectangleMinimum",CIMorphologyMin,YES},
    {@"CIMorphologyRectangleMaximum",CIMorphologyMax,YES},
};

static const CIMorphologyFilterSpec *morphologySpec(NSString *name) {
    for (size_t i=0;i<sizeof(morphologyFilters)/sizeof(*morphologyFilters);++i)
        if ([name isEqualToString:morphologyFilters[i].name]) return morphologyFilters+i;
    return NULL;
}

static NSArray *morphologyCategories(void) {
    return @[kCICategoryBlur,kCICategoryBuiltIn,@"CICategoryStillImage",@"CICategoryVideo"];
}

static int rectangleMorphologyRadius(float size) {
    return size<=2 ? 0 : MAX(1,(int)floorf(size/2));
}

// The built-in circular footprints use a discrete disk at small radii and a
// different rasterization starting at radius five. For these common radii
// store just the nonnegative half-spans measured with a single opaque pixel.
// Larger radii use the discrete Euclidean disk.
static void morphologyRows(float *rows, int horizontal, int vertical, BOOL rectangle) {
    static const uint8_t span[][15]={
        {5,5,5,4,4,2},
        {6,6,5,5,4,3,1},
        {7,7,6,6,5,5,3,1},
        {8,8,7,7,7,6,6,4,1},
        {9,9,8,8,8,8,7,7,5,1},
        {10,10,9,9,8,8,7,7,5,3,1},
        {11,11,10,10,9,9,9,8,8,6,3,1},
        {12,12,11,11,9,10,10,10,9,9,7,3,1},
        {13,13,12,12,10,10,10,10,9,9,7,3,3,1},
        {14,14,14,13,13,11,11,11,11,10,10,8,4,4,2},
    };
    for (int dy=0;dy<=vertical;++dy) {
        rows[4*dy]=rectangle ? horizontal : horizontal>=5 && horizontal<=14 ?
            span[horizontal-5][dy] : floor(sqrt(horizontal*horizontal-dy*dy));
        rows[4*dy+1]=-1;
    }
    if (!rectangle && (horizontal==12 || horizontal==13)) {
        rows[4*2+1]=4;
        rows[4*4+1]=2;
        if (horizontal==12) rows[4*10+1]=4;
    }
}

@interface MineCIMorphologyFilter : CIFilter
@property(nonatomic,retain) CIImage *inputImage;
@property(nonatomic) float radius, width, height;
- (instancetype)initWithSpec:(const CIMorphologyFilterSpec *)spec;
@end
@interface MineCIMorphologyMinimumFilter : MineCIMorphologyFilter <CIMorphologyMinimum> @end
@interface MineCIMorphologyMaximumFilter : MineCIMorphologyFilter <CIMorphologyMaximum> @end
@interface MineCIMorphologyGradientFilter : MineCIMorphologyFilter <CIMorphologyGradient> @end
@interface MineCIMorphologyRectangleMinimumFilter : MineCIMorphologyFilter <CIMorphologyRectangleMinimum> @end
@interface MineCIMorphologyRectangleMaximumFilter : MineCIMorphologyFilter <CIMorphologyRectangleMaximum> @end

@implementation MineCIMorphologyFilter {
    const CIMorphologyFilterSpec *_spec;
}
@synthesize inputImage=_inputImage,radius=_radius,width=_width,height=_height;
- (instancetype)initWithSpec:(const CIMorphologyFilterSpec *)spec {
    if ((self=[super init])) { _spec=spec;[self setDefaults]; }
    return self;
}
- (void)setDefaults {
    _radius=(_spec->operation==CIMorphologyDifference) ? 5 : 0;
    _width=5;_height=5;
}
- (NSArray *)inputKeys {
    return _spec->rectangle ? @[kCIInputImageKey,kCIInputWidthKey,@"inputHeight"] : @[kCIInputImageKey,kCIInputRadiusKey];
}
- (NSDictionary *)attributes {
    NSMutableDictionary *attrs=[@{@"CIAttributeFilterName":_spec->name,
        @"CIAttributeFilterCategories":morphologyCategories(),
        kCIInputImageKey:@{kCIAttributeClass:@"CIImage"}} mutableCopy];
    if (_spec->rectangle) {
        NSDictionary *size=@{kCIAttributeClass:@"NSNumber",kCIAttributeType:@"CIAttributeTypeInteger",
            kCIAttributeDefault:@5,@"CIAttributeIdentity":@1,@"CIAttributeMin":@1,
            @"CIAttributeSliderMin":@1,@"CIAttributeSliderMax":@49};
        attrs[kCIInputWidthKey]=size;attrs[@"inputHeight"]=size;
    } else {
        BOOL gradient=_spec->operation==CIMorphologyDifference;
        NSMutableDictionary *radius=[@{kCIAttributeClass:@"NSNumber",kCIAttributeType:@"CIAttributeTypeDistance",
            kCIAttributeDefault:gradient ? @5 : @0,@"CIAttributeIdentity":@0,
            @"CIAttributeSliderMin":@0,@"CIAttributeSliderMax":@50} mutableCopy];
        if (gradient) radius[@"CIAttributeMin"]=@0;
        attrs[kCIInputRadiusKey]=radius;
        [radius release];
    }
    return [attrs autorelease];
}
- (id)valueForKey:(NSString *)key {
    if ([key isEqualToString:kCIInputRadiusKey]) return @(_radius);
    if ([key isEqualToString:kCIInputWidthKey]) return @(_width);
    if ([key isEqualToString:@"inputHeight"]) return @(_height);
    return [super valueForKey:key];
}
- (void)setValue:(id)value forKey:(NSString *)key {
    if ([key isEqualToString:kCIInputRadiusKey]) self.radius=[value floatValue];
    else if ([key isEqualToString:kCIInputWidthKey]) self.width=[value floatValue];
    else if ([key isEqualToString:@"inputHeight"]) self.height=[value floatValue];
    else [super setValue:value forKey:key];
}
- (CIImage *)outputImage {
    if (![_inputImage isKindOfClass:CIImage.class]) return nil;
    // Bound representable tap counts before an integer conversion.
    const int maxRadius=1024;
    int horizontal, vertical;
    if (_spec->rectangle) {
        if (!isfinite(_width) || !isfinite(_height) || _width>2*maxRadius || _height>2*maxRadius) return nil;
        if (_width<3 && _height<3) horizontal=vertical=0;
        else { horizontal=rectangleMorphologyRadius(_width);vertical=rectangleMorphologyRadius(_height); }
    } else {
        if (!isfinite(_radius) || _radius>maxRadius) return nil;
        horizontal=vertical=(int)floorf(fmaxf(0,_radius));
    }
    if (!horizontal && !vertical && _spec->operation!=CIMorphologyDifference)
        return [[_inputImage retain] autorelease];
    MineCIMorphology *kernel=[[MineCIMorphology new] autorelease];
    kernel->operation=_spec->operation;
    kernel->vertical=vertical;
    NSMutableData *rows=[[NSMutableData alloc] initWithLength:(vertical+1)*4*sizeof(float)];
    morphologyRows(rows.mutableBytes,horizontal,vertical,_spec->rectangle);
    kernel->rowSpans=rows;
    CGRect input=_inputImage.extent;
    kernel->extent=input;
    if (!CGRectIsNull(input) && !CGRectIsInfinite(input) && _spec->operation!=CIMorphologyDifference) {
        int direction=(_spec->rectangle && _spec->operation==CIMorphologyMin) ? 1 : -1;
        kernel->extent=CGRectInset(input,direction*horizontal,direction*vertical);
    }
    return [_inputImage mineImageWithMorphology:kernel];
}
- (void)dealloc { [_inputImage release];[super dealloc]; }
@end

@implementation MineCIMorphologyMinimumFilter @end
@implementation MineCIMorphologyMaximumFilter @end
@implementation MineCIMorphologyGradientFilter @end
@implementation MineCIMorphologyRectangleMinimumFilter @end
@implementation MineCIMorphologyRectangleMaximumFilter @end

static CIFilter *newMorphologyFilter(const CIMorphologyFilterSpec *spec) {
    Class classes[]={MineCIMorphologyMinimumFilter.class,MineCIMorphologyMaximumFilter.class,
        MineCIMorphologyGradientFilter.class,MineCIMorphologyRectangleMinimumFilter.class,
        MineCIMorphologyRectangleMaximumFilter.class};
    return [[[classes[spec-morphologyFilters] alloc] initWithSpec:spec] autorelease];
}

static NSArray<NSString *> *builtInFilterNames(void) {
    return @[
        @"CIPerspectiveTransform", @"CICrop", @"CIAffineTransform",
        @"CIConstantColorGenerator", @"CILinearGradient", @"CIRadialGradient", @"CICheckerboardGenerator",
        @"CIColorControls", @"CIExposureAdjust", @"CIGammaAdjust", @"CIHueAdjust",
        @"CIColorInvert", @"CISepiaTone", @"CIColorMatrix", @"CIColorMonochrome",
        @"CIColorClamp", @"CIColorCube", @"CIColorCubeWithColorSpace", @"CIColorPosterize", @"CIVibrance", @"CITemperatureAndTint",
        @"CIHighlightShadowAdjust", @"CIVignette",
        @"CIGaussianBlur", @"CIBoxBlur", @"CIDiscBlur",
        @"CIConvolution3X3", @"CIConvolution5X5", @"CIConvolution7X7",
        @"CIConvolution9Horizontal", @"CIConvolution9Vertical",
        @"CIConvolutionRGB3X3", @"CIConvolutionRGB5X5", @"CIConvolutionRGB7X7",
        @"CIConvolutionRGB9Horizontal", @"CIConvolutionRGB9Vertical",
        @"CIMorphologyMinimum", @"CIMorphologyMaximum", @"CIMorphologyGradient",
        @"CIMorphologyRectangleMinimum", @"CIMorphologyRectangleMaximum",
        @"CISharpenLuminance", @"CIUnsharpMask",
        @"CISourceOverCompositing", @"CIMultiplyCompositing", @"CIAdditionCompositing",
        @"CIMinimumCompositing", @"CIMaximumCompositing",
        @"CIScreenBlendMode", @"CIOverlayBlendMode", @"CISoftLightBlendMode", @"CIHardLightBlendMode",
        @"CIBlendWithMask",
    ];
}

static NSArray<NSString *> *builtInCategoriesForFilter(NSString *name) {
    if (morphologySpec(name)) return morphologyCategories();
    if (convolutionSpec(name))
        return @[kCICategoryStylize,kCICategoryBuiltIn,@"CICategoryStillImage",@"CICategoryVideo"];
    if ([name isEqualToString:@"CIConstantColorGenerator"] || [name isEqualToString:@"CICheckerboardGenerator"])
        return @[kCICategoryGenerator, kCICategoryBuiltIn];
    if ([name isEqualToString:@"CILinearGradient"] || [name isEqualToString:@"CIRadialGradient"])
        return @[kCICategoryGradient, kCICategoryBuiltIn];
    if ([name isEqualToString:@"CIGaussianBlur"] || [name isEqualToString:@"CIBoxBlur"] || [name isEqualToString:@"CIDiscBlur"])
        return @[kCICategoryBlur, kCICategoryBuiltIn];
    if ([name isEqualToString:@"CISharpenLuminance"] || [name isEqualToString:@"CIUnsharpMask"])
        return @[kCICategorySharpen, kCICategoryBuiltIn];
    if ([name isEqualToString:@"CISourceOverCompositing"] || [name isEqualToString:@"CIMultiplyCompositing"] ||
        [name isEqualToString:@"CIAdditionCompositing"] || [name isEqualToString:@"CIMinimumCompositing"] ||
        [name isEqualToString:@"CIMaximumCompositing"] || [name isEqualToString:@"CIScreenBlendMode"] ||
        [name isEqualToString:@"CIOverlayBlendMode"] || [name isEqualToString:@"CISoftLightBlendMode"] ||
        [name isEqualToString:@"CIHardLightBlendMode"] || [name isEqualToString:@"CIBlendWithMask"])
        return @[kCICategoryCompositeOperation, kCICategoryBuiltIn];
    if ([name isEqualToString:@"CIPerspectiveTransform"] || [name isEqualToString:@"CICrop"] || [name isEqualToString:@"CIAffineTransform"])
        return @[kCICategoryGeometryAdjustment, kCICategoryBuiltIn];
    if ([name isEqualToString:@"CIColorInvert"] || [name isEqualToString:@"CISepiaTone"] ||
        [name isEqualToString:@"CIColorMonochrome"] || [name isEqualToString:@"CIColorPosterize"] ||
        [name isEqualToString:@"CIVignette"] || [name isEqualToString:@"CIColorCube"] ||
        [name isEqualToString:@"CIColorCubeWithColorSpace"])
        return @[kCICategoryColorEffect, kCICategoryBuiltIn];
    return @[kCICategoryColorAdjustment, kCICategoryBuiltIn];
}

static inline float clampUnit(float v) { return v < 0.f ? 0.f : (v > 1.f ? 1.f : v); }

typedef enum {
    MineCICompSourceOver = 0,
    MineCICompMultiply,
    MineCICompAddition,
    MineCICompMinimum,
    MineCICompMaximum,
    MineCICompScreen,
    MineCICompOverlay,
    MineCICompSoftLight,
    MineCICompHardLight,
} MineCICompositeMode;

static float mineBlendChannel(MineCICompositeMode mode, float sc, float dc) {
    switch (mode) {
    case MineCICompMultiply: return sc * dc;
    case MineCICompScreen: return sc + dc - sc * dc;
    case MineCICompOverlay: return dc < 0.5f ? (2.f * sc * dc) : (1.f - 2.f * (1.f - sc) * (1.f - dc));
    case MineCICompHardLight: return sc < 0.5f ? (2.f * sc * dc) : (1.f - 2.f * (1.f - sc) * (1.f - dc));
    case MineCICompSoftLight: {
        float g = dc <= 0.25f ? (((16.f * dc - 12.f) * dc + 4.f) * dc) : sqrtf(fmaxf(dc, 0.f));
        return sc <= 0.5f ? (dc - (1.f - 2.f * sc) * dc * (1.f - dc)) : (dc + (2.f * sc - 1.f) * (g - dc));
    }
    default: return sc;
    }
}

@implementation MineCIGenericBuiltInFilter
- (instancetype)initWithBuiltInName:(NSString *)name {
    if ((self = [super init])) {
        _name = [name copy];
        _values = [NSMutableDictionary new];
        [self setDefaults];
    }
    return self;
}
- (void)setDefaults {
    [_values removeAllObjects];
    if ([_name isEqualToString:@"CIColorControls"]) {
        _values[kCIInputSaturationKey] = @1.0;
        _values[kCIInputBrightnessKey] = @0.0;
        _values[kCIInputContrastKey] = @1.0;
    } else if ([_name isEqualToString:@"CIExposureAdjust"]) {
        _values[kCIInputEVKey] = @0.5;
    } else if ([_name isEqualToString:@"CIGammaAdjust"]) {
        _values[@"inputPower"] = @0.75;
    } else if ([_name isEqualToString:@"CIHueAdjust"]) {
        _values[kCIInputAngleKey] = @0.0;
    } else if ([_name isEqualToString:@"CISepiaTone"]) {
        _values[kCIInputIntensityKey] = @1.0;
    } else if ([_name isEqualToString:@"CIColorMonochrome"]) {
        _values[kCIInputColorKey] = [CIColor colorWithRed:0.6 green:0.45 blue:0.3 alpha:1.0];
        _values[kCIInputIntensityKey] = @1.0;
    } else if ([_name isEqualToString:@"CIColorMatrix"]) {
        _values[@"inputRVector"] = [CIVector vectorWithX:1 Y:0 Z:0 W:0];
        _values[@"inputGVector"] = [CIVector vectorWithX:0 Y:1 Z:0 W:0];
        _values[@"inputBVector"] = [CIVector vectorWithX:0 Y:0 Z:1 W:0];
        _values[@"inputAVector"] = [CIVector vectorWithX:0 Y:0 Z:0 W:1];
        _values[@"inputBiasVector"] = [CIVector vectorWithX:0 Y:0 Z:0 W:0];
    } else if ([_name isEqualToString:@"CIColorClamp"]) {
        _values[@"inputMinComponents"] = [CIVector vectorWithX:0 Y:0 Z:0 W:0];
        _values[@"inputMaxComponents"] = [CIVector vectorWithX:1 Y:1 Z:1 W:1];
    } else if ([_name isEqualToString:@"CIColorPosterize"]) {
        _values[@"inputLevels"] = @6.0;
    } else if ([_name isEqualToString:@"CIVibrance"]) {
        _values[@"inputAmount"] = @0.0;
    } else if ([_name isEqualToString:@"CITemperatureAndTint"]) {
        _values[@"inputNeutral"] = [CIVector vectorWithX:6500 Y:0];
        _values[@"inputTargetNeutral"] = [CIVector vectorWithX:6500 Y:0];
    } else if ([_name isEqualToString:@"CIHighlightShadowAdjust"]) {
        _values[@"inputHighlightAmount"] = @1.0;
        _values[@"inputShadowAmount"] = @0.0;
    } else if ([_name isEqualToString:@"CIVignette"]) {
        _values[kCIInputIntensityKey] = @0.0;
        _values[kCIInputRadiusKey] = @1.0;
    } else if ([_name isEqualToString:@"CIGaussianBlur"] || [_name isEqualToString:@"CIBoxBlur"] || [_name isEqualToString:@"CIDiscBlur"]) {
        _values[kCIInputRadiusKey] = [_name isEqualToString:@"CIDiscBlur"] ? @8.0 : @10.0;
    } else if ([_name isEqualToString:@"CISharpenLuminance"]) {
        _values[kCIInputSharpnessKey] = @0.4;
    } else if ([_name isEqualToString:@"CIUnsharpMask"]) {
        _values[kCIInputRadiusKey] = @2.5;
        _values[kCIInputIntensityKey] = @0.5;
    } else if ([_name isEqualToString:@"CIConstantColorGenerator"]) {
        _values[kCIInputColorKey] = [CIColor colorWithRed:1 green:0 blue:0 alpha:1];
    } else if ([_name isEqualToString:@"CILinearGradient"]) {
        _values[@"inputPoint0"] = [CIVector vectorWithX:0 Y:0];
        _values[@"inputPoint1"] = [CIVector vectorWithX:200 Y:200];
        _values[@"inputColor0"] = [CIColor colorWithRed:1 green:1 blue:1 alpha:1];
        _values[@"inputColor1"] = [CIColor colorWithRed:0 green:0 blue:0 alpha:1];
    } else if ([_name isEqualToString:@"CIRadialGradient"]) {
        _values[kCIInputCenterKey] = [CIVector vectorWithX:150 Y:150];
        _values[@"inputRadius0"] = @5.0;
        _values[@"inputRadius1"] = @100.0;
        _values[@"inputColor0"] = [CIColor colorWithRed:1 green:1 blue:1 alpha:1];
        _values[@"inputColor1"] = [CIColor colorWithRed:0 green:0 blue:0 alpha:1];
    } else if ([_name isEqualToString:@"CICheckerboardGenerator"]) {
        _values[kCIInputCenterKey] = [CIVector vectorWithX:150 Y:150];
        _values[@"inputColor0"] = [CIColor colorWithRed:1 green:1 blue:1 alpha:1];
        _values[@"inputColor1"] = [CIColor colorWithRed:0 green:0 blue:0 alpha:1];
        _values[kCIInputWidthKey] = @80.0;
        _values[kCIInputSharpnessKey] = @1.0;
    }
}
- (void)setValue:(id)value forKey:(NSString *)key {
    if (!key) return;
    if (value) _values[key] = value;
    else [_values removeObjectForKey:key];
}
- (id)valueForKey:(NSString *)key {
    if ([key isEqualToString:kCIOutputImageKey]) return [self outputImage];
    return key ? _values[key] : nil;
}
- (NSArray *)inputKeys {
    if ([_name isEqualToString:@"CIConstantColorGenerator"]) return @[kCIInputColorKey];
    if ([_name isEqualToString:@"CILinearGradient"])
        return @[@"inputPoint0", @"inputPoint1", @"inputColor0", @"inputColor1"];
    if ([_name isEqualToString:@"CIRadialGradient"])
        return @[kCIInputCenterKey, @"inputRadius0", @"inputRadius1", @"inputColor0", @"inputColor1"];
    if ([_name isEqualToString:@"CICheckerboardGenerator"])
        return @[kCIInputCenterKey, @"inputColor0", @"inputColor1", kCIInputWidthKey, kCIInputSharpnessKey];
    if ([_name isEqualToString:@"CIBlendWithMask"])
        return @[kCIInputImageKey, kCIInputBackgroundImageKey, kCIInputMaskImageKey];
    if ([_name isEqualToString:@"CISourceOverCompositing"] || [_name isEqualToString:@"CIMultiplyCompositing"] ||
        [_name isEqualToString:@"CIAdditionCompositing"] || [_name isEqualToString:@"CIMinimumCompositing"] ||
        [_name isEqualToString:@"CIMaximumCompositing"] || [_name isEqualToString:@"CIScreenBlendMode"] ||
        [_name isEqualToString:@"CIOverlayBlendMode"] || [_name isEqualToString:@"CISoftLightBlendMode"] ||
        [_name isEqualToString:@"CIHardLightBlendMode"])
        return @[kCIInputImageKey, kCIInputBackgroundImageKey];
    if ([_name isEqualToString:@"CIColorControls"])
        return @[kCIInputImageKey, kCIInputSaturationKey, kCIInputBrightnessKey, kCIInputContrastKey];
    if ([_name isEqualToString:@"CIExposureAdjust"]) return @[kCIInputImageKey, kCIInputEVKey];
    if ([_name isEqualToString:@"CIGammaAdjust"]) return @[kCIInputImageKey, @"inputPower"];
    if ([_name isEqualToString:@"CIHueAdjust"]) return @[kCIInputImageKey, kCIInputAngleKey];
    if ([_name isEqualToString:@"CIColorInvert"]) return @[kCIInputImageKey];
    if ([_name isEqualToString:@"CISepiaTone"]) return @[kCIInputImageKey, kCIInputIntensityKey];
    if ([_name isEqualToString:@"CIColorMonochrome"]) return @[kCIInputImageKey, kCIInputColorKey, kCIInputIntensityKey];
    if ([_name isEqualToString:@"CIColorMatrix"])
        return @[kCIInputImageKey, @"inputRVector", @"inputGVector", @"inputBVector", @"inputAVector", @"inputBiasVector"];
    if ([_name isEqualToString:@"CIColorClamp"]) return @[kCIInputImageKey, @"inputMinComponents", @"inputMaxComponents"];
    if ([_name isEqualToString:@"CIColorPosterize"]) return @[kCIInputImageKey, @"inputLevels"];
    if ([_name isEqualToString:@"CIVibrance"]) return @[kCIInputImageKey, @"inputAmount"];
    if ([_name isEqualToString:@"CITemperatureAndTint"]) return @[kCIInputImageKey, @"inputNeutral", @"inputTargetNeutral"];
    if ([_name isEqualToString:@"CIHighlightShadowAdjust"]) return @[kCIInputImageKey, @"inputHighlightAmount", @"inputShadowAmount"];
    if ([_name isEqualToString:@"CIVignette"]) return @[kCIInputImageKey, kCIInputIntensityKey, kCIInputRadiusKey];
    if ([_name isEqualToString:@"CIGaussianBlur"] || [_name isEqualToString:@"CIBoxBlur"] || [_name isEqualToString:@"CIDiscBlur"])
        return @[kCIInputImageKey, kCIInputRadiusKey];
    if ([_name isEqualToString:@"CISharpenLuminance"]) return @[kCIInputImageKey, kCIInputSharpnessKey];
    if ([_name isEqualToString:@"CIUnsharpMask"]) return @[kCIInputImageKey, kCIInputRadiusKey, kCIInputIntensityKey];
    if ([_name isEqualToString:@"CIAffineTransform"]) return @[kCIInputImageKey, kCIInputTransformKey];
    return @[kCIInputImageKey];
}
- (CIImage *)mineCompositeMode:(MineCICompositeMode)mode {
    CIImage *fg = _values[kCIInputImageKey];
    CIImage *bg = _values[kCIInputBackgroundImageKey];
    if (!fg && !bg) return nil;
    if (!fg) return bg;
    if (!bg) return fg;
    CGRect ext = CGRectIsInfinite(bg.extent) ? fg.extent
               : CGRectIsInfinite(fg.extent) ? bg.extent
               : CGRectUnion(fg.extent, bg.extent);
    if (CGRectIsNull(ext) || CGRectIsEmpty(ext) || CGRectIsInfinite(ext)) return nil;
    ext = CGRectIntegral(ext);
    size_t w = 0, h = 0;
    if (!sizeValid(ext.size, &w, &h)) return nil;
    CIImage *rfg = [fg mineRasterizedImage], *rbg = [bg mineRasterizedImage];
    if (!rfg || !rbg) return nil;
    NSMutableData *outData = [NSMutableData dataWithLength:w * h * 4];
    uint8_t *dst = outData.mutableBytes;
    if (!dst) return nil;
    for (size_t y = 0; y < h; ++y) {
        for (size_t x = 0; x < w; ++x) {
            float s[4], d[4], out[4];
            [rfg mineSampleX:ext.origin.x + x + 0.5 y:ext.origin.y + y + 0.5 output:s];
            [rbg mineSampleX:ext.origin.x + x + 0.5 y:ext.origin.y + y + 0.5 output:d];
            if (mode == MineCICompSourceOver) {
                for (int c = 0; c < 4; ++c) out[c] = s[c] + d[c] * (1.f - s[3]);
            } else if (mode == MineCICompAddition) {
                for (int c = 0; c < 3; ++c) out[c] = fminf(1.f, s[c] + d[c]);
                out[3] = fminf(1.f, s[3] + d[3]);
            } else if (mode == MineCICompMinimum) {
                for (int c = 0; c < 3; ++c) out[c] = fminf(s[c], d[c]);
                out[3] = s[3] + d[3] - s[3] * d[3];
            } else if (mode == MineCICompMaximum) {
                for (int c = 0; c < 3; ++c) out[c] = fmaxf(s[c], d[c]);
                out[3] = s[3] + d[3] - s[3] * d[3];
            } else {
                float sa = s[3], da = d[3];
                float oa = sa + da - sa * da;
                for (int c = 0; c < 3; ++c) {
                    float sc = sa > 1e-6f ? clampUnit(s[c] / sa) : 0.f;
                    float dc = da > 1e-6f ? clampUnit(d[c] / da) : 0.f;
                    float bc = mineBlendChannel(mode, sc, dc);
                    out[c] = sa * da * bc + s[c] * (1.f - da) + d[c] * (1.f - sa);
                }
                out[3] = oa;
            }
            uint8_t *q = dst + (y * w + x) * 4;
            for (int c = 0; c < 4; ++c) q[c] = pixelByte(out[c]);
        }
    }
    return [[[CIImage alloc] mineInitRGBA:outData extent:ext space:bg.colorSpace ?: fg.colorSpace] autorelease];
}
- (CIImage *)mineBlendWithMask {
    CIImage *fg = _values[kCIInputImageKey];
    CIImage *bg = _values[kCIInputBackgroundImageKey];
    CIImage *mask = _values[kCIInputMaskImageKey];
    if (!fg || !bg) return fg ?: bg;
    if (!mask) return fg;
    CGRect ext = CGRectIsInfinite(bg.extent) ? fg.extent
               : CGRectIsInfinite(fg.extent) ? bg.extent
               : CGRectUnion(fg.extent, bg.extent);
    if (CGRectIsNull(ext) || CGRectIsEmpty(ext) || CGRectIsInfinite(ext)) return nil;
    ext = CGRectIntegral(ext);
    size_t w = 0, h = 0;
    if (!sizeValid(ext.size, &w, &h)) return nil;
    CIImage *rfg = [fg mineRasterizedImage], *rbg = [bg mineRasterizedImage], *rmask = [mask mineRasterizedImage];
    if (!rfg || !rbg || !rmask) return nil;
    NSMutableData *outData = [NSMutableData dataWithLength:w * h * 4];
    uint8_t *dst = outData.mutableBytes;
    if (!dst) return nil;
    for (size_t y = 0; y < h; ++y) {
        for (size_t x = 0; x < w; ++x) {
            float s[4], d[4], m[4];
            double sx = ext.origin.x + x + 0.5, sy = ext.origin.y + y + 0.5;
            [rfg mineSampleX:sx y:sy output:s];
            [rbg mineSampleX:sx y:sy output:d];
            [rmask mineSampleX:sx y:sy output:m];
            float lum = clampUnit(0.2126f * m[0] + 0.7152f * m[1] + 0.0722f * m[2]);
            uint8_t *q = dst + (y * w + x) * 4;
            for (int c = 0; c < 4; ++c) q[c] = pixelByte(s[c] * lum + d[c] * (1.f - lum));
        }
    }
    return [[[CIImage alloc] mineInitRGBA:outData extent:ext space:bg.colorSpace ?: fg.colorSpace] autorelease];
}
- (CIImage *)mineBoxBlur:(CIImage *)source radius:(float)radius {
    if (!source || CGRectIsNull(source.extent) || CGRectIsEmpty(source.extent) || CGRectIsInfinite(source.extent)) return nil;
    if (!(radius > 0.f)) return source;
    int half = (int)floorf(fminf(radius, 64.f) * 0.5f);
    if (half < 1) return source;
    CGRect ext = CGRectIntegral(source.extent);
    size_t w = 0, h = 0;
    if (!sizeValid(ext.size, &w, &h)) return nil;
    CIImage *raster = [source mineRasterizedImage];
    if (!raster) return nil;
    float *srcBuf = (float *)malloc(w * h * 4 * sizeof(float));
    float *tmpBuf = (float *)malloc(w * h * 4 * sizeof(float));
    if (!srcBuf || !tmpBuf) { free(srcBuf); free(tmpBuf); return nil; }
    for (size_t y = 0; y < h; ++y)
        for (size_t x = 0; x < w; ++x)
            [raster mineSampleX:ext.origin.x + x + 0.5 y:ext.origin.y + y + 0.5 output:&srcBuf[(y * w + x) * 4]];
    float inv = 1.f / (float)(2 * half + 1);
    for (size_t y = 0; y < h; ++y) {
        for (size_t x = 0; x < w; ++x) {
            float acc[4] = {0, 0, 0, 0};
            for (int k = -half; k <= half; ++k) {
                int sx = (int)x + k;
                if (sx < 0) sx = 0; else if ((size_t)sx >= w) sx = (int)w - 1;
                const float *p = &srcBuf[(y * w + (size_t)sx) * 4];
                for (int c = 0; c < 4; ++c) acc[c] += p[c];
            }
            float *o = &tmpBuf[(y * w + x) * 4];
            for (int c = 0; c < 4; ++c) o[c] = acc[c] * inv;
        }
    }
    NSMutableData *outData = [NSMutableData dataWithLength:w * h * 4];
    uint8_t *dst = outData.mutableBytes;
    for (size_t y = 0; y < h; ++y) {
        for (size_t x = 0; x < w; ++x) {
            float acc[4] = {0, 0, 0, 0};
            for (int k = -half; k <= half; ++k) {
                int sy = (int)y + k;
                if (sy < 0) sy = 0; else if ((size_t)sy >= h) sy = (int)h - 1;
                const float *p = &tmpBuf[((size_t)sy * w + x) * 4];
                for (int c = 0; c < 4; ++c) acc[c] += p[c];
            }
            uint8_t *q = dst + (y * w + x) * 4;
            for (int c = 0; c < 4; ++c) q[c] = pixelByte(acc[c] * inv);
        }
    }
    free(srcBuf); free(tmpBuf);
    return [[[CIImage alloc] mineInitRGBA:outData extent:ext space:source.colorSpace] autorelease];
}
- (CIImage *)mineDiscBlur:(CIImage *)source radius:(float)radius {
    if (!source || CGRectIsNull(source.extent) || CGRectIsEmpty(source.extent) || CGRectIsInfinite(source.extent)) return nil;
    if (!(radius > 0.f)) return source;
    float r = fminf(radius, 32.f);
    int ir = (int)ceilf(r);
    float r2 = r * r;
    CGRect ext = CGRectIntegral(source.extent);
    size_t w = 0, h = 0;
    if (!sizeValid(ext.size, &w, &h)) return nil;
    CIImage *raster = [source mineRasterizedImage];
    if (!raster) return nil;
    float *srcBuf = (float *)malloc(w * h * 4 * sizeof(float));
    if (!srcBuf) return nil;
    for (size_t y = 0; y < h; ++y)
        for (size_t x = 0; x < w; ++x)
            [raster mineSampleX:ext.origin.x + x + 0.5 y:ext.origin.y + y + 0.5 output:&srcBuf[(y * w + x) * 4]];
    NSMutableData *outData = [NSMutableData dataWithLength:w * h * 4];
    uint8_t *dst = outData.mutableBytes;
    for (size_t y = 0; y < h; ++y) {
        for (size_t x = 0; x < w; ++x) {
            float acc[4] = {0, 0, 0, 0};
            int count = 0;
            for (int dy = -ir; dy <= ir; ++dy) {
                for (int dx = -ir; dx <= ir; ++dx) {
                    if ((float)(dx * dx + dy * dy) > r2) continue;
                    int sx = (int)x + dx, sy = (int)y + dy;
                    if (sx < 0) sx = 0; else if ((size_t)sx >= w) sx = (int)w - 1;
                    if (sy < 0) sy = 0; else if ((size_t)sy >= h) sy = (int)h - 1;
                    const float *p = &srcBuf[((size_t)sy * w + (size_t)sx) * 4];
                    for (int c = 0; c < 4; ++c) acc[c] += p[c];
                    ++count;
                }
            }
            float inv = count > 0 ? 1.f / (float)count : 1.f;
            uint8_t *q = dst + (y * w + x) * 4;
            for (int c = 0; c < 4; ++c) q[c] = pixelByte(acc[c] * inv);
        }
    }
    free(srcBuf);
    return [[[CIImage alloc] mineInitRGBA:outData extent:ext space:source.colorSpace] autorelease];
}
- (CIImage *)mineUnsharpMask:(CIImage *)source radius:(float)radius intensity:(float)intensity {
    if (!source) return nil;
    if (fabsf(intensity) < 1e-6f || !(radius > 0.f)) return source;
    CIImage *blurred = [self mineGaussianBlur:source radius:radius];
    if (!blurred) return source;
    CGRect ext = CGRectIntegral(source.extent);
    size_t w = 0, h = 0;
    if (!sizeValid(ext.size, &w, &h)) return nil;
    CIImage *rsrc = [source mineRasterizedImage], *rblur = [blurred mineRasterizedImage];
    if (!rsrc || !rblur) return nil;
    NSMutableData *outData = [NSMutableData dataWithLength:w * h * 4];
    uint8_t *dst = outData.mutableBytes;
    if (!dst) return nil;
    for (size_t y = 0; y < h; ++y) {
        for (size_t x = 0; x < w; ++x) {
            float s[4], b[4];
            double sx = ext.origin.x + x + 0.5, sy = ext.origin.y + y + 0.5;
            [rsrc mineSampleX:sx y:sy output:s];
            [rblur mineSampleX:sx y:sy output:b];
            uint8_t *q = dst + (y * w + x) * 4;
            for (int c = 0; c < 3; ++c) q[c] = pixelByte(s[c] + intensity * (s[c] - b[c]));
            q[3] = pixelByte(s[3]);
        }
    }
    return [[[CIImage alloc] mineInitRGBA:outData extent:ext space:source.colorSpace] autorelease];
}
- (CIImage *)mineGenerateGradientOrPattern {
    // Generators produce a bounded default canvas (matching input points/radii)
    // that downstream CICrop/CIContext can slice cleanly.
    CGRect ext = CGRectMake(0, 0, 256, 256);
    if ([_name isEqualToString:@"CILinearGradient"]) {
        CIVector *p0 = _values[@"inputPoint0"], *p1 = _values[@"inputPoint1"];
        CIColor *c0 = _values[@"inputColor0"], *c1 = _values[@"inputColor1"];
        double x0 = p0 ? p0.X : 0, y0 = p0 ? p0.Y : 0;
        double x1 = p1 ? p1.X : 200, y1 = p1 ? p1.Y : 200;
        double maxX = fmax(256.0, ceil(fmax(x0, x1) + 1.0));
        double maxY = fmax(256.0, ceil(fmax(y0, y1) + 1.0));
        if (maxX > 2048.0) maxX = 2048.0;
        if (maxY > 2048.0) maxY = 2048.0;
        ext = CGRectMake(0, 0, maxX, maxY);
        size_t w = (size_t)ext.size.width, h = (size_t)ext.size.height;
        NSMutableData *outData = [NSMutableData dataWithLength:w * h * 4];
        uint8_t *dst = outData.mutableBytes;
        double dx = x1 - x0, dy = y1 - y0, len2 = dx * dx + dy * dy;
        float col0[4] = {c0?(float)c0.red:1, c0?(float)c0.green:1, c0?(float)c0.blue:1, c0?(float)c0.alpha:1};
        float col1[4] = {c1?(float)c1.red:0, c1?(float)c1.green:0, c1?(float)c1.blue:0, c1?(float)c1.alpha:1};
        for (size_t y = 0; y < h; ++y) {
            for (size_t x = 0; x < w; ++x) {
                double t = len2 > 1e-12 ? (((x + 0.5) - x0) * dx + ((y + 0.5) - y0) * dy) / len2 : 0.0;
                float f = clampUnit((float)t);
                float a = col0[3] + (col1[3] - col0[3]) * f;
                uint8_t *q = dst + (y * w + x) * 4;
                for (int c = 0; c < 3; ++c) q[c] = pixelByte((col0[c] + (col1[c] - col0[c]) * f) * a);
                q[3] = pixelByte(a);
            }
        }
        return [[[CIImage alloc] mineInitRGBA:outData extent:ext space:NULL] autorelease];
    }
    if ([_name isEqualToString:@"CIRadialGradient"]) {
        CIVector *ctr = _values[kCIInputCenterKey];
        double cx = ctr ? ctr.X : 150, cy = ctr ? ctr.Y : 150;
        double r0 = [_values[@"inputRadius0"] doubleValue], r1 = [_values[@"inputRadius1"] doubleValue];
        CIColor *c0 = _values[@"inputColor0"], *c1 = _values[@"inputColor1"];
        double maxR = fmax(r0, r1);
        double maxX = fmax(256.0, ceil(cx + maxR + 1.0)), maxY = fmax(256.0, ceil(cy + maxR + 1.0));
        if (maxX > 2048.0) maxX = 2048.0;
        if (maxY > 2048.0) maxY = 2048.0;
        ext = CGRectMake(0, 0, maxX, maxY);
        size_t w = (size_t)ext.size.width, h = (size_t)ext.size.height;
        NSMutableData *outData = [NSMutableData dataWithLength:w * h * 4];
        uint8_t *dst = outData.mutableBytes;
        float col0[4] = {c0?(float)c0.red:1, c0?(float)c0.green:1, c0?(float)c0.blue:1, c0?(float)c0.alpha:1};
        float col1[4] = {c1?(float)c1.red:0, c1?(float)c1.green:0, c1?(float)c1.blue:0, c1?(float)c1.alpha:1};
        double span = r1 - r0;
        for (size_t y = 0; y < h; ++y) {
            for (size_t x = 0; x < w; ++x) {
                double dist = hypot((x + 0.5) - cx, (y + 0.5) - cy);
                float f = fabs(span) > 1e-9 ? clampUnit((float)((dist - r0) / span)) : (dist < r0 ? 0.f : 1.f);
                float a = col0[3] + (col1[3] - col0[3]) * f;
                uint8_t *q = dst + (y * w + x) * 4;
                for (int c = 0; c < 3; ++c) q[c] = pixelByte((col0[c] + (col1[c] - col0[c]) * f) * a);
                q[3] = pixelByte(a);
            }
        }
        return [[[CIImage alloc] mineInitRGBA:outData extent:ext space:NULL] autorelease];
    }
    if ([_name isEqualToString:@"CICheckerboardGenerator"]) {
        CIVector *ctr = _values[kCIInputCenterKey];
        double cx = ctr ? ctr.X : 0, cy = ctr ? ctr.Y : 0;
        double tile = [_values[kCIInputWidthKey] doubleValue];
        if (!(tile > 0.0)) tile = 80.0;
        CIColor *c0 = _values[@"inputColor0"], *c1 = _values[@"inputColor1"];
        size_t w = 256, h = 256;
        NSMutableData *outData = [NSMutableData dataWithLength:w * h * 4];
        uint8_t *dst = outData.mutableBytes;
        float col0[4] = {c0?(float)c0.red:1, c0?(float)c0.green:1, c0?(float)c0.blue:1, c0?(float)c0.alpha:1};
        float col1[4] = {c1?(float)c1.red:0, c1?(float)c1.green:0, c1?(float)c1.blue:0, c1?(float)c1.alpha:1};
        for (size_t y = 0; y < h; ++y) {
            for (size_t x = 0; x < w; ++x) {
                long tx = (long)floor(((x + 0.5) - cx) / tile);
                long ty = (long)floor(((y + 0.5) - cy) / tile);
                const float *col = ((tx + ty) & 1) ? col1 : col0;
                uint8_t *q = dst + (y * w + x) * 4;
                for (int c = 0; c < 3; ++c) q[c] = pixelByte(col[c] * col[3]);
                q[3] = pixelByte(col[3]);
            }
        }
        return [[[CIImage alloc] mineInitRGBA:outData extent:CGRectMake(0, 0, w, h) space:NULL] autorelease];
    }
    return nil;
}
- (CIImage *)mineGaussianBlur:(CIImage *)source radius:(float)radius {
    if (!source || CGRectIsNull(source.extent) || CGRectIsEmpty(source.extent) || CGRectIsInfinite(source.extent)) return nil;
    if (!(radius > 0.f)) return source;
    if (radius > 64.f) radius = 64.f;
    int half = (int)ceilf(radius * 2.5f);
    if (half < 1) half = 1;
    CGRect ext = CGRectIntegral(source.extent);
    size_t w = 0, h = 0;
    if (!sizeValid(ext.size, &w, &h)) return nil;
    CIImage *raster = [source mineRasterizedImage];
    if (!raster) return nil;
    float *weights = (float *)malloc((size_t)(2 * half + 1) * sizeof(float));
    float *srcBuf = (float *)malloc(w * h * 4 * sizeof(float));
    float *tmpBuf = (float *)malloc(w * h * 4 * sizeof(float));
    if (!weights || !srcBuf || !tmpBuf) { free(weights); free(srcBuf); free(tmpBuf); return nil; }
    float sum = 0.f, denom = 2.f * radius * radius;
    for (int i = -half; i <= half; ++i) {
        float wt = expf(-(float)(i * i) / denom);
        weights[i + half] = wt;
        sum += wt;
    }
    for (int i = 0; i <= 2 * half; ++i) weights[i] /= sum;
    for (size_t y = 0; y < h; ++y)
        for (size_t x = 0; x < w; ++x)
            [raster mineSampleX:ext.origin.x + x + 0.5 y:ext.origin.y + y + 0.5 output:&srcBuf[(y * w + x) * 4]];
    // Horizontal pass
    for (size_t y = 0; y < h; ++y) {
        for (size_t x = 0; x < w; ++x) {
            float acc[4] = {0, 0, 0, 0};
            for (int k = -half; k <= half; ++k) {
                int sx = (int)x + k;
                if (sx < 0) sx = 0; else if ((size_t)sx >= w) sx = (int)w - 1;
                float wt = weights[k + half];
                const float *p = &srcBuf[(y * w + (size_t)sx) * 4];
                for (int c = 0; c < 4; ++c) acc[c] += p[c] * wt;
            }
            memcpy(&tmpBuf[(y * w + x) * 4], acc, sizeof(acc));
        }
    }
    // Vertical pass
    NSMutableData *outData = [NSMutableData dataWithLength:w * h * 4];
    uint8_t *dst = outData.mutableBytes;
    for (size_t y = 0; y < h; ++y) {
        for (size_t x = 0; x < w; ++x) {
            float acc[4] = {0, 0, 0, 0};
            for (int k = -half; k <= half; ++k) {
                int sy = (int)y + k;
                if (sy < 0) sy = 0; else if ((size_t)sy >= h) sy = (int)h - 1;
                float wt = weights[k + half];
                const float *p = &tmpBuf[((size_t)sy * w + x) * 4];
                for (int c = 0; c < 4; ++c) acc[c] += p[c] * wt;
            }
            uint8_t *q = dst + (y * w + x) * 4;
            for (int c = 0; c < 4; ++c) q[c] = pixelByte(acc[c]);
        }
    }
    free(weights); free(srcBuf); free(tmpBuf);
    return [[[CIImage alloc] mineInitRGBA:outData extent:ext space:source.colorSpace] autorelease];
}
- (CIImage *)mineSharpen:(CIImage *)source sharpness:(float)sharpness {
    if (!source || CGRectIsNull(source.extent) || CGRectIsEmpty(source.extent) || CGRectIsInfinite(source.extent)) return nil;
    if (fabsf(sharpness) < 1e-6f) return source;
    CGRect ext = CGRectIntegral(source.extent);
    size_t w = 0, h = 0;
    if (!sizeValid(ext.size, &w, &h)) return nil;
    CIImage *raster = [source mineRasterizedImage];
    if (!raster) return nil;
    float *buf = (float *)malloc(w * h * 4 * sizeof(float));
    if (!buf) return nil;
    for (size_t y = 0; y < h; ++y)
        for (size_t x = 0; x < w; ++x)
            [raster mineSampleX:ext.origin.x + x + 0.5 y:ext.origin.y + y + 0.5 output:&buf[(y * w + x) * 4]];
    NSMutableData *outData = [NSMutableData dataWithLength:w * h * 4];
    uint8_t *dst = outData.mutableBytes;
    for (size_t y = 0; y < h; ++y) {
        for (size_t x = 0; x < w; ++x) {
            const float *c = &buf[(y * w + x) * 4];
            size_t xl = x > 0 ? x - 1 : 0, xr = x + 1 < w ? x + 1 : w - 1;
            size_t yd = y > 0 ? y - 1 : 0, yu = y + 1 < h ? y + 1 : h - 1;
            const float *l = &buf[(y * w + xl) * 4], *r = &buf[(y * w + xr) * 4];
            const float *d = &buf[(yd * w + x) * 4], *u = &buf[(yu * w + x) * 4];
            uint8_t *q = dst + (y * w + x) * 4;
            for (int k = 0; k < 3; ++k) {
                float avg = 0.25f * (l[k] + r[k] + d[k] + u[k]);
                q[k] = pixelByte(c[k] + sharpness * (c[k] - avg));
            }
            q[3] = pixelByte(c[3]);
        }
    }
    free(buf);
    return [[[CIImage alloc] mineInitRGBA:outData extent:ext space:source.colorSpace] autorelease];
}
- (CIImage *)outputImage {
    if ([_name isEqualToString:@"CIConstantColorGenerator"]) {
        CIColor *col = _values[kCIInputColorKey];
        return col ? [CIImage imageWithColor:col] : nil;
    }
    if ([_name isEqualToString:@"CILinearGradient"] || [_name isEqualToString:@"CIRadialGradient"] ||
        [_name isEqualToString:@"CICheckerboardGenerator"])
        return [self mineGenerateGradientOrPattern];
    if ([_name isEqualToString:@"CISourceOverCompositing"]) return [self mineCompositeMode:MineCICompSourceOver];
    if ([_name isEqualToString:@"CIMultiplyCompositing"]) return [self mineCompositeMode:MineCICompMultiply];
    if ([_name isEqualToString:@"CIAdditionCompositing"]) return [self mineCompositeMode:MineCICompAddition];
    if ([_name isEqualToString:@"CIMinimumCompositing"]) return [self mineCompositeMode:MineCICompMinimum];
    if ([_name isEqualToString:@"CIMaximumCompositing"]) return [self mineCompositeMode:MineCICompMaximum];
    if ([_name isEqualToString:@"CIScreenBlendMode"]) return [self mineCompositeMode:MineCICompScreen];
    if ([_name isEqualToString:@"CIOverlayBlendMode"]) return [self mineCompositeMode:MineCICompOverlay];
    if ([_name isEqualToString:@"CISoftLightBlendMode"]) return [self mineCompositeMode:MineCICompSoftLight];
    if ([_name isEqualToString:@"CIHardLightBlendMode"]) return [self mineCompositeMode:MineCICompHardLight];
    if ([_name isEqualToString:@"CIBlendWithMask"]) return [self mineBlendWithMask];
    CIImage *src = _values[kCIInputImageKey];
    if (!src) return nil;
    if ([_name isEqualToString:@"CIAffineTransform"]) {
        id tval = _values[kCIInputTransformKey];
        if ([tval isKindOfClass:NSAffineTransform.class]) {
            NSAffineTransformStruct ts = [(NSAffineTransform *)tval transformStruct];
            return [src imageByApplyingTransform:CGAffineTransformMake(ts.m11, ts.m12, ts.m21, ts.m22, ts.tX, ts.tY)];
        }
        return src;
    }
    if ([_name isEqualToString:@"CIGaussianBlur"])
        return [self mineGaussianBlur:src radius:[_values[kCIInputRadiusKey] floatValue]];
    if ([_name isEqualToString:@"CIBoxBlur"])
        return [self mineBoxBlur:src radius:[_values[kCIInputRadiusKey] floatValue]];
    if ([_name isEqualToString:@"CIDiscBlur"])
        return [self mineDiscBlur:src radius:[_values[kCIInputRadiusKey] floatValue]];
    if ([_name isEqualToString:@"CISharpenLuminance"])
        return [self mineSharpen:src sharpness:[_values[kCIInputSharpnessKey] floatValue]];
    if ([_name isEqualToString:@"CIUnsharpMask"])
        return [self mineUnsharpMask:src radius:[_values[kCIInputRadiusKey] floatValue]
                           intensity:[_values[kCIInputIntensityKey] floatValue]];
    if ([_name isEqualToString:@"CIColorClamp"]) {
        CIVector *minv = _values[@"inputMinComponents"], *maxv = _values[@"inputMaxComponents"];
        struct { float lo[4], hi[4]; } lim = {
            {minv?(float)minv.X:0, minv?(float)minv.Y:0, minv?(float)minv.Z:0, minv?(float)minv.W:0},
            {maxv?(float)maxv.X:1, maxv?(float)maxv.Y:1, maxv?(float)maxv.Z:1, maxv?(float)maxv.W:1},
        };
        return mineApplyPointFilter(src, ^(float *r, float *g, float *b, float *a) {
            *r = fminf(fmaxf(*r, lim.lo[0]), lim.hi[0]);
            *g = fminf(fmaxf(*g, lim.lo[1]), lim.hi[1]);
            *b = fminf(fmaxf(*b, lim.lo[2]), lim.hi[2]);
            *a = fminf(fmaxf(*a, lim.lo[3]), lim.hi[3]);
        });
    }
    if ([_name isEqualToString:@"CIColorPosterize"]) {
        float levels = fmaxf(2.f, [_values[@"inputLevels"] floatValue]);
        float steps = levels - 1.f;
        return mineApplyPointFilter(src, ^(float *r, float *g, float *b, float *a) {
            (void)a;
            *r = floorf((*r) * steps + 0.5f) / steps;
            *g = floorf((*g) * steps + 0.5f) / steps;
            *b = floorf((*b) * steps + 0.5f) / steps;
        });
    }
    if ([_name isEqualToString:@"CIVibrance"]) {
        float amt = [_values[@"inputAmount"] floatValue];
        return mineApplyPointFilter(src, ^(float *r, float *g, float *b, float *a) {
            (void)a;
            float avg = (*r + *g + *b) / 3.f;
            float mx = fmaxf(*r, fmaxf(*g, *b));
            float satBoost = (mx - avg) * (-amt * 3.f);
            *r += (mx - *r) * satBoost;
            *g += (mx - *g) * satBoost;
            *b += (mx - *b) * satBoost;
        });
    }
    if ([_name isEqualToString:@"CITemperatureAndTint"]) {
        CIVector *neutral = _values[@"inputNeutral"], *target = _values[@"inputTargetNeutral"];
        float srcT = neutral ? (float)neutral.X : 6500.f, srcTint = neutral ? (float)neutral.Y : 0.f;
        float dstT = target ? (float)target.X : 6500.f, dstTint = target ? (float)target.Y : 0.f;
        float dt = (srcT - dstT) / 6500.f;
        float dn = (srcTint - dstTint) / 150.f;
        float rScale = fmaxf(0.1f, 1.f + dt * 0.45f + dn * 0.15f);
        float gScale = fmaxf(0.1f, 1.f - dn * 0.30f);
        float bScale = fmaxf(0.1f, 1.f - dt * 0.45f + dn * 0.15f);
        return mineApplyPointFilter(src, ^(float *r, float *g, float *b, float *a) {
            (void)a; *r *= rScale; *g *= gScale; *b *= bScale;
        });
    }
    if ([_name isEqualToString:@"CIHighlightShadowAdjust"]) {
        float hl = [_values[@"inputHighlightAmount"] floatValue];
        float sh = [_values[@"inputShadowAmount"] floatValue];
        return mineApplyPointFilter(src, ^(float *r, float *g, float *b, float *a) {
            (void)a;
            float lum = 0.2126f * (*r) + 0.7152f * (*g) + 0.0722f * (*b);
            float shadowWeight = (1.f - lum) * (1.f - lum);
            float highlightWeight = lum * lum;
            float gain = 1.f + sh * 0.75f * shadowWeight - (1.f - hl) * 0.65f * highlightWeight;
            *r *= gain; *g *= gain; *b *= gain;
        });
    }
    if ([_name isEqualToString:@"CIVignette"]) {
        float intensity = [_values[kCIInputIntensityKey] floatValue];
        float radius = fmaxf(0.05f, [_values[kCIInputRadiusKey] floatValue]);
        CGRect ext = CGRectIntegral(src.extent);
        size_t w = 0, h = 0;
        if (!sizeValid(ext.size, &w, &h)) return nil;
        CIImage *raster = [src mineRasterizedImage];
        if (!raster) return nil;
        NSMutableData *outData = [NSMutableData dataWithLength:w * h * 4];
        uint8_t *dst = outData.mutableBytes;
        float cx = (float)w * 0.5f, cy = (float)h * 0.5f;
        float maxD = hypotf(cx, cy) * radius;
        if (maxD < 1.f) maxD = 1.f;
        for (size_t y = 0; y < h; ++y) {
            for (size_t x = 0; x < w; ++x) {
                float p[4];
                [raster mineSampleX:ext.origin.x + x + 0.5 y:ext.origin.y + y + 0.5 output:p];
                float dist = hypotf((float)x + 0.5f - cx, (float)y + 0.5f - cy) / maxD;
                float falloff = fmaxf(0.f, 1.f - intensity * dist * dist);
                uint8_t *q = dst + (y * w + x) * 4;
                q[0] = pixelByte(p[0] * falloff);
                q[1] = pixelByte(p[1] * falloff);
                q[2] = pixelByte(p[2] * falloff);
                q[3] = pixelByte(p[3]);
            }
        }
        return [[[CIImage alloc] mineInitRGBA:outData extent:ext space:src.colorSpace] autorelease];
    }
    if ([_name isEqualToString:@"CIColorInvert"]) {
        return mineApplyPointFilter(src, ^(float *r, float *g, float *b, float *a) {
            (void)a; *r = 1.f - *r; *g = 1.f - *g; *b = 1.f - *b;
        });
    }
    if ([_name isEqualToString:@"CIExposureAdjust"]) {
        float scale = powf(2.f, [_values[kCIInputEVKey] floatValue]);
        return mineApplyPointFilter(src, ^(float *r, float *g, float *b, float *a) {
            (void)a; *r *= scale; *g *= scale; *b *= scale;
        });
    }
    if ([_name isEqualToString:@"CIGammaAdjust"]) {
        float power = [_values[@"inputPower"] floatValue];
        if (power <= 0.f) power = 1.f;
        return mineApplyPointFilter(src, ^(float *r, float *g, float *b, float *a) {
            (void)a;
            *r = *r > 0.f ? powf(*r, power) : 0.f;
            *g = *g > 0.f ? powf(*g, power) : 0.f;
            *b = *b > 0.f ? powf(*b, power) : 0.f;
        });
    }
    if ([_name isEqualToString:@"CIColorControls"]) {
        float sat = [_values[kCIInputSaturationKey] floatValue];
        float bri = [_values[kCIInputBrightnessKey] floatValue];
        float con = [_values[kCIInputContrastKey] floatValue];
        return mineApplyPointFilter(src, ^(float *r, float *g, float *b, float *a) {
            (void)a;
            float lum = 0.2126f * (*r) + 0.7152f * (*g) + 0.0722f * (*b);
            float nr = lum + sat * (*r - lum);
            float ng = lum + sat * (*g - lum);
            float nb = lum + sat * (*b - lum);
            *r = (nr - 0.5f) * con + 0.5f + bri;
            *g = (ng - 0.5f) * con + 0.5f + bri;
            *b = (nb - 0.5f) * con + 0.5f + bri;
        });
    }
    if ([_name isEqualToString:@"CISepiaTone"]) {
        float k = [_values[kCIInputIntensityKey] floatValue];
        return mineApplyPointFilter(src, ^(float *r, float *g, float *b, float *a) {
            (void)a;
            float sr = 0.393f * (*r) + 0.769f * (*g) + 0.189f * (*b);
            float sg = 0.349f * (*r) + 0.686f * (*g) + 0.168f * (*b);
            float sb = 0.272f * (*r) + 0.534f * (*g) + 0.131f * (*b);
            *r = (*r) * (1.f - k) + sr * k;
            *g = (*g) * (1.f - k) + sg * k;
            *b = (*b) * (1.f - k) + sb * k;
        });
    }
    if ([_name isEqualToString:@"CIColorMonochrome"]) {
        CIColor *col = _values[kCIInputColorKey];
        float cr = col ? (float)col.red : 0.6f, cg = col ? (float)col.green : 0.45f, cb = col ? (float)col.blue : 0.3f;
        float k = [_values[kCIInputIntensityKey] floatValue];
        return mineApplyPointFilter(src, ^(float *r, float *g, float *b, float *a) {
            (void)a;
            float lum = 0.2126f * (*r) + 0.7152f * (*g) + 0.0722f * (*b);
            *r = (*r) * (1.f - k) + (lum * cr) * k;
            *g = (*g) * (1.f - k) + (lum * cg) * k;
            *b = (*b) * (1.f - k) + (lum * cb) * k;
        });
    }
    if ([_name isEqualToString:@"CIHueAdjust"]) {
        float angle = [_values[kCIInputAngleKey] floatValue];
        float c = cosf(angle), s = sinf(angle);
        const float k = 1.f / 3.f, sq = sqrtf(k);
        float m00 = c + (1.f - c) * k, m01 = k * (1.f - c) - sq * s, m02 = k * (1.f - c) + sq * s;
        float m10 = k * (1.f - c) + sq * s, m11 = c + k * (1.f - c), m12 = k * (1.f - c) - sq * s;
        float m20 = k * (1.f - c) - sq * s, m21 = k * (1.f - c) + sq * s, m22 = c + k * (1.f - c);
        return mineApplyPointFilter(src, ^(float *r, float *g, float *b, float *a) {
            (void)a;
            float rr = *r, gg = *g, bb = *b;
            *r = m00 * rr + m01 * gg + m02 * bb;
            *g = m10 * rr + m11 * gg + m12 * bb;
            *b = m20 * rr + m21 * gg + m22 * bb;
        });
    }
    if ([_name isEqualToString:@"CIColorMatrix"]) {
        CIVector *rv = _values[@"inputRVector"], *gv = _values[@"inputGVector"];
        CIVector *bv = _values[@"inputBVector"], *av = _values[@"inputAVector"], *bias = _values[@"inputBiasVector"];
        struct { float rm[4], gm[4], bm[4], am[4], bi[4]; } m = {
            {rv?(float)rv.X:1, rv?(float)rv.Y:0, rv?(float)rv.Z:0, rv?(float)rv.W:0},
            {gv?(float)gv.X:0, gv?(float)gv.Y:1, gv?(float)gv.Z:0, gv?(float)gv.W:0},
            {bv?(float)bv.X:0, bv?(float)bv.Y:0, bv?(float)bv.Z:1, bv?(float)bv.W:0},
            {av?(float)av.X:0, av?(float)av.Y:0, av?(float)av.Z:0, av?(float)av.W:1},
            {bias?(float)bias.X:0, bias?(float)bias.Y:0, bias?(float)bias.Z:0, bias?(float)bias.W:0},
        };
        return mineApplyPointFilter(src, ^(float *r, float *g, float *b, float *a) {
            float rr = *r, gg = *g, bb = *b, aa = *a;
            *r = m.rm[0]*rr + m.rm[1]*gg + m.rm[2]*bb + m.rm[3]*aa + m.bi[0];
            *g = m.gm[0]*rr + m.gm[1]*gg + m.gm[2]*bb + m.gm[3]*aa + m.bi[1];
            *b = m.bm[0]*rr + m.bm[1]*gg + m.bm[2]*bb + m.bm[3]*aa + m.bi[2];
            *a = m.am[0]*rr + m.am[1]*gg + m.am[2]*bb + m.am[3]*aa + m.bi[3];
        });
    }
    return src;
}
- (void)dealloc { [_name release]; [_values release]; [super dealloc]; }
@end

static NSMutableDictionary *filterRegistry;
@implementation CIFilter { NSDictionary *_registrationAttributes; }
+ (void)initialize{if(self==CIFilter.class)filterRegistry=[NSMutableDictionary new];}
+ (void)registerFilterName:(NSString *)name constructor:(id<CIFilterConstructor>)constructor classAttributes:(NSDictionary *)attributes {
    if(![name isKindOfClass:NSString.class]||!name.length||![constructor respondsToSelector:@selector(filterWithName:)]||
       (attributes&&![attributes isKindOfClass:NSDictionary.class]))invalid(@"Filter registration requires a name, constructor and attributes");
    NSDictionary *snapshot=attributes?[[attributes copy]autorelease]:@{};
    NSDictionary *record=@{@"constructor":constructor,@"attributes":snapshot};
    @synchronized(CIFilter.class){filterRegistry[name]=record;}
}
+ (instancetype)filterWithName:(NSString *)name {
    if(![name isKindOfClass:NSString.class])return nil;
    if ([name isEqualToString:@"CIPerspectiveTransform"]) return [[[MineCIPerspectiveFilter alloc] init] autorelease];
    if ([name isEqualToString:@"CICrop"]) return [[[MineCICropFilter alloc] init] autorelease];
    if ([name isEqualToString:@"CIColorCube"]) return (id)[self colorCubeFilter];
    if ([name isEqualToString:@"CIColorCubeWithColorSpace"]) return (id)[self colorCubeWithColorSpaceFilter];
    const CIConvolutionFilterSpec *spec=convolutionSpec(name);
    if (spec) return (id)newConvolutionFilter(spec);
    const CIMorphologyFilterSpec *morphology=morphologySpec(name);
    if (morphology) return (id)newMorphologyFilter(morphology);
    if ([builtInFilterNames() containsObject:name]) return [[[MineCIGenericBuiltInFilter alloc] initWithBuiltInName:name] autorelease];
    NSDictionary *record=nil;@synchronized(CIFilter.class){record=[filterRegistry[name]retain];}
    if(!record)return nil;CIFilter *filter=[record[@"constructor"]filterWithName:name];
    if([filter isKindOfClass:CIFilter.class]){[filter->_registrationAttributes release];filter->_registrationAttributes=[record[@"attributes"]copy];}
    else filter=nil;
    [record release];return filter;
}
+ (instancetype)filterWithName:(NSString *)name withInputParameters:(NSDictionary<NSString *, id> *)params {
    CIFilter *filter = [self filterWithName:name];
    if (!filter) return nil;
    for (NSString *key in params) [filter setValue:params[key] forKey:key];
    return filter;
}
+ (instancetype)filterWithName:(NSString *)name keysAndValues:(NSString *)key, ... {
    CIFilter *filter = [self filterWithName:name];
    if (!filter || !key) return filter;
    va_list arguments;
    va_start(arguments, key);
    @try {
        do {
            [filter setValue:va_arg(arguments, id) forKey:key];
            key = va_arg(arguments, NSString *);
        } while (key);
    } @finally {
        va_end(arguments);
    }
    return filter;
}
+ (NSArray *)filterNamesInCategory:(NSString *)category{return [self filterNamesInCategories:category?@[category]:nil];}
+ (NSArray *)filterNamesInCategories:(NSArray *)categories {
    NSMutableArray *result=[NSMutableArray array];
    for (NSString *name in builtInFilterNames()) {
        NSArray *declared = builtInCategoriesForFilter(name);
        BOOL include = (categories == nil);
        for (id cat in categories) if ([declared containsObject:cat]) { include = YES; break; }
        if (include) [result addObject:name];
    }
    @synchronized(CIFilter.class){
        for(NSString *name in filterRegistry){
            NSDictionary *attributes=filterRegistry[name][@"attributes"];NSArray *declared=attributes[@"CIAttributeFilterCategories"];BOOL include=categories==nil;
            for(id category in categories)if([declared containsObject:category]){include=YES;break;}
            if(include && ![result containsObject:name])[result addObject:name];
        }
    }return [[result copy]autorelease];
}
- (NSDictionary *)attributes{return _registrationAttributes?:@{};}
- (NSArray *)inputKeys {
    NSMutableArray *keys=[NSMutableArray array];for(NSString *key in self.attributes)if([key hasPrefix:@"input"])[keys addObject:key];return [[keys copy]autorelease];
}
- (NSArray *)outputKeys{return @[kCIOutputImageKey];}
- (void)setDefaults {for(NSString *key in self.inputKeys){id value=self.attributes[key][kCIAttributeDefault];if(value)[self setValue:value forKey:key];}}
- (CIImage *)outputImage{return nil;}
- (void)dealloc{[_registrationAttributes release];[super dealloc];}
@end

@implementation CIFilter (CIBuiltins)
+ (CIFilter<CIMorphologyMinimum> *)morphologyMinimumFilter { return (id)newMorphologyFilter(morphologyFilters); }
+ (CIFilter<CIMorphologyMaximum> *)morphologyMaximumFilter { return (id)newMorphologyFilter(morphologyFilters+1); }
+ (CIFilter<CIMorphologyGradient> *)morphologyGradientFilter { return (id)newMorphologyFilter(morphologyFilters+2); }
+ (CIFilter<CIMorphologyRectangleMinimum> *)morphologyRectangleMinimumFilter { return (id)newMorphologyFilter(morphologyFilters+3); }
+ (CIFilter<CIMorphologyRectangleMaximum> *)morphologyRectangleMaximumFilter { return (id)newMorphologyFilter(morphologyFilters+4); }
+ (CIFilter<CIColorCube> *)colorCubeFilter {
    return [[[MineCIColorCubeFilter alloc] initWithExplicitColorSpace:NO] autorelease];
}
+ (CIFilter<CIColorCubeWithColorSpace> *)colorCubeWithColorSpaceFilter {
    return [[[MineCIColorCubeFilter alloc] initWithExplicitColorSpace:YES] autorelease];
}
+ (CIFilter<CIConvolution> *)convolution3X3Filter {
    return newConvolutionFilter(&convolutionFilters[0]);
}
+ (CIFilter<CIConvolution> *)convolution5X5Filter {
    return newConvolutionFilter(&convolutionFilters[1]);
}
+ (CIFilter<CIConvolution> *)convolution7X7Filter {
    return newConvolutionFilter(&convolutionFilters[2]);
}
+ (CIFilter<CIConvolution> *)convolution9HorizontalFilter {
    return newConvolutionFilter(&convolutionFilters[3]);
}
+ (CIFilter<CIConvolution> *)convolution9VerticalFilter {
    return newConvolutionFilter(&convolutionFilters[4]);
}
+ (CIFilter<CIConvolution> *)convolutionRGB3X3Filter {
    return newConvolutionFilter(&convolutionFilters[5]);
}
+ (CIFilter<CIConvolution> *)convolutionRGB5X5Filter {
    return newConvolutionFilter(&convolutionFilters[6]);
}
+ (CIFilter<CIConvolution> *)convolutionRGB7X7Filter {
    return newConvolutionFilter(&convolutionFilters[7]);
}
+ (CIFilter<CIConvolution> *)convolutionRGB9HorizontalFilter {
    return newConvolutionFilter(&convolutionFilters[8]);
}
+ (CIFilter<CIConvolution> *)convolutionRGB9VerticalFilter {
    return newConvolutionFilter(&convolutionFilters[9]);
}
@end

NSString *const CIDetectorTypeFace = @"CIDetectorTypeFace";
NSString *const CIDetectorTypeText = @"CIDetectorTypeText";
NSString *const CIDetectorTypeQRCode = @"CIDetectorTypeQRCode";
NSString *const CIDetectorAccuracy = @"CIDetectorAccuracy";
NSString *const CIDetectorAccuracyHigh = @"CIDetectorAccuracyHigh";
NSString *const CIDetectorAccuracyLow = @"CIDetectorAccuracyLow";
NSString *const CIDetectorTypeRectangle = @"CIDetectorTypeRectangle";
NSString *const CIFeatureTypeQRCode = @"CIFeatureTypeQRCode";
NSString *const CIFeatureTypeText = @"CIFeatureTypeText";
