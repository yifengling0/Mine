/* SPDX-License-Identifier: MIT -- independently authored LP64 Core Image API slice. */
#pragma once
#import <Foundation/Foundation.h>
#include <CoreGraphics/CoreGraphics.h>
#include <CoreVideo/CoreVideo.h>
#include <IOSurface/IOSurfaceRef.h>
typedef int32_t CIFormat;
FOUNDATION_EXPORT const CIFormat kCIFormatARGB8, kCIFormatBGRA8, kCIFormatRGBA8, kCIFormatRGBAh, kCIFormatRGBAf;
#define MINE_CI_KEY(n) FOUNDATION_EXPORT NSString *const n
MINE_CI_KEY(kCIAttributeClass);MINE_CI_KEY(kCIAttributeDefault);
MINE_CI_KEY(kCIAttributeSliderMax);MINE_CI_KEY(kCIAttributeSliderMin);MINE_CI_KEY(kCIAttributeType);
MINE_CI_KEY(kCICategoryGenerator);MINE_CI_KEY(kCIContextHighQualityDownsample);
MINE_CI_KEY(kCIContextOutputPremultiplied);MINE_CI_KEY(kCIImageApplyOrientationProperty);
MINE_CI_KEY(kCIImageColorSpace);MINE_CI_KEY(kCIInputImageKey);MINE_CI_KEY(kCIOutputImageKey);
MINE_CI_KEY(kCIContextWorkingColorSpace);MINE_CI_KEY(kCIContextOutputColorSpace);
MINE_CI_KEY(kCIContextWorkingFormat);MINE_CI_KEY(kCIContextUseSoftwareRenderer);
MINE_CI_KEY(kCIInputBackgroundImageKey);MINE_CI_KEY(kCIInputColorKey);MINE_CI_KEY(kCIInputEVKey);
MINE_CI_KEY(kCIInputTransformKey);MINE_CI_KEY(kCIInputWidthKey);
MINE_CI_KEY(kCIInputExtentKey);
MINE_CI_KEY(kCIInputRadiusKey);MINE_CI_KEY(kCIInputIntensityKey);
MINE_CI_KEY(kCIInputSaturationKey);MINE_CI_KEY(kCIInputBrightnessKey);MINE_CI_KEY(kCIInputContrastKey);
MINE_CI_KEY(kCIInputAngleKey);MINE_CI_KEY(kCIInputSharpnessKey);
MINE_CI_KEY(kCIInputMaskImageKey);MINE_CI_KEY(kCIInputCenterKey);MINE_CI_KEY(kCIInputScaleKey);
MINE_CI_KEY(kCIInputAspectRatioKey);
MINE_CI_KEY(kCIInputWeightsKey);MINE_CI_KEY(kCIInputBiasKey);
MINE_CI_KEY(kCICategoryColorAdjustment);MINE_CI_KEY(kCICategoryColorEffect);
MINE_CI_KEY(kCICategoryBlur);MINE_CI_KEY(kCICategoryCompositeOperation);
MINE_CI_KEY(kCICategoryGeometryAdjustment);MINE_CI_KEY(kCICategorySharpen);MINE_CI_KEY(kCICategoryBuiltIn);
MINE_CI_KEY(kCICategoryGradient);MINE_CI_KEY(kCICategoryStylize);
MINE_CI_KEY(CIDetectorTypeFace);
MINE_CI_KEY(CIDetectorTypeText);
MINE_CI_KEY(CIDetectorTypeQRCode);
MINE_CI_KEY(CIDetectorAccuracy);
MINE_CI_KEY(CIDetectorAccuracyHigh);
MINE_CI_KEY(CIDetectorAccuracyLow);
MINE_CI_KEY(CIDetectorTypeRectangle);
MINE_CI_KEY(CIFeatureTypeQRCode);
MINE_CI_KEY(CIFeatureTypeText);
#undef MINE_CI_KEY
@interface CIColor : NSObject <NSCopying>
+ (instancetype)colorWithRed:(CGFloat)r green:(CGFloat)g blue:(CGFloat)b;
+ (instancetype)colorWithRed:(CGFloat)r green:(CGFloat)g blue:(CGFloat)b alpha:(CGFloat)a;
+ (instancetype)colorWithCGColor:(CGColorRef)color;
- (instancetype)initWithRed:(CGFloat)r green:(CGFloat)g blue:(CGFloat)b alpha:(CGFloat)a;
- (instancetype)initWithCGColor:(CGColorRef)color;
@property(readonly) CGFloat red,green,blue,alpha;
@property(readonly) NSUInteger numberOfComponents;
@property(readonly) const CGFloat *components;
@end
@interface CIVector : NSObject <NSCopying>
+ (instancetype)vectorWithValues:(const CGFloat *)values count:(size_t)count;
+ (instancetype)vectorWithX:(CGFloat)x;
+ (instancetype)vectorWithX:(CGFloat)x Y:(CGFloat)y;
+ (instancetype)vectorWithX:(CGFloat)x Y:(CGFloat)y Z:(CGFloat)z;
+ (instancetype)vectorWithX:(CGFloat)x Y:(CGFloat)y Z:(CGFloat)z W:(CGFloat)w;
+ (instancetype)vectorWithCGPoint:(CGPoint)point;
+ (instancetype)vectorWithCGRect:(CGRect)rect;
- (instancetype)initWithValues:(const CGFloat *)values count:(size_t)count;
- (instancetype)initWithX:(CGFloat)x;
- (instancetype)initWithX:(CGFloat)x Y:(CGFloat)y;
- (instancetype)initWithX:(CGFloat)x Y:(CGFloat)y Z:(CGFloat)z;
- (instancetype)initWithX:(CGFloat)x Y:(CGFloat)y Z:(CGFloat)z W:(CGFloat)w;
- (instancetype)initWithCGPoint:(CGPoint)point;
- (instancetype)initWithCGRect:(CGRect)rect;
- (CGFloat)valueAtIndex:(size_t)index;
@property(readonly) size_t count;
@property(readonly) CGFloat X,Y,Z,W;
@property(readonly) CGPoint CGPointValue;
@property(readonly) CGRect CGRectValue;
@end
@interface CIImage : NSObject <NSCopying>
+ (instancetype)emptyImage;
+ (instancetype)imageWithColor:(CIColor *)color;
+ (instancetype)imageWithCGImage:(CGImageRef)image;
+ (instancetype)imageWithCGImage:(CGImageRef)image options:(NSDictionary *)options;
+ (instancetype)imageWithBitmapData:(NSData *)data bytesPerRow:(size_t)stride size:(CGSize)size format:(CIFormat)format colorSpace:(CGColorSpaceRef)space;
+ (instancetype)imageWithData:(NSData *)data;
+ (instancetype)imageWithData:(NSData *)data options:(NSDictionary *)options;
+ (instancetype)imageWithCVPixelBuffer:(CVPixelBufferRef)buffer;
+ (instancetype)imageWithCVPixelBuffer:(CVPixelBufferRef)buffer options:(NSDictionary *)options;
+ (instancetype)imageWithCVImageBuffer:(CVImageBufferRef)buffer;
+ (instancetype)imageWithCVImageBuffer:(CVImageBufferRef)buffer options:(NSDictionary *)options;
- (instancetype)initWithCGImage:(CGImageRef)image;
- (instancetype)initWithCGImage:(CGImageRef)image options:(NSDictionary *)options;
- (instancetype)initWithBitmapData:(NSData *)data bytesPerRow:(size_t)stride size:(CGSize)size format:(CIFormat)format colorSpace:(CGColorSpaceRef)space;
- (instancetype)initWithData:(NSData *)data;
- (instancetype)initWithData:(NSData *)data options:(NSDictionary *)options;
- (instancetype)initWithCVPixelBuffer:(CVPixelBufferRef)buffer;
- (instancetype)initWithCVPixelBuffer:(CVPixelBufferRef)buffer options:(NSDictionary *)options;
- (instancetype)initWithCVImageBuffer:(CVImageBufferRef)buffer;
- (instancetype)initWithCVImageBuffer:(CVImageBufferRef)buffer options:(NSDictionary *)options;
- (instancetype)imageByCroppingToRect:(CGRect)rect;
- (instancetype)imageByApplyingTransform:(CGAffineTransform)transform;
- (instancetype)imageByApplyingOrientation:(int)orientation;
- (instancetype)imageByApplyingFilter:(NSString *)filterName withInputParameters:(NSDictionary<NSString *, id> *)params;
- (instancetype)imageByCompositingOverImage:(CIImage *)dest;
@property(readonly) CGRect extent;
@property(readonly) CGColorSpaceRef colorSpace;
@property(readonly) NSDictionary *properties;
@end
@interface CIContext : NSObject
+ (instancetype)contextWithOptions:(NSDictionary *)options;
- (instancetype)initWithOptions:(NSDictionary *)options;
- (CGImageRef)createCGImage:(CIImage *)image fromRect:(CGRect)rect;
- (void)render:(CIImage *)image toBitmap:(void *)data rowBytes:(size_t)stride bounds:(CGRect)rect format:(CIFormat)format colorSpace:(CGColorSpaceRef)space;
- (void)render:(CIImage *)image toCVPixelBuffer:(CVPixelBufferRef)buffer;
- (void)render:(CIImage *)image toCVPixelBuffer:(CVPixelBufferRef)buffer bounds:(CGRect)rect colorSpace:(CGColorSpaceRef)space;
- (void)render:(CIImage *)image toIOSurface:(IOSurfaceRef)surface bounds:(CGRect)rect colorSpace:(CGColorSpaceRef)space;
@property(readonly) CGColorSpaceRef workingColorSpace;
@property(readonly) CIFormat workingFormat;
- (void)clearCaches;
- (void)reclaimResources;
@end
@class CIFilter;
@protocol CIFilterConstructor <NSObject>
- (CIFilter *)filterWithName:(NSString *)name;
@end
@interface CIFilter : NSObject
+ (instancetype)filterWithName:(NSString *)name;
+ (instancetype)filterWithName:(NSString *)name keysAndValues:(NSString *)key, ... __attribute__((sentinel));
+ (instancetype)filterWithName:(NSString *)name withInputParameters:(NSDictionary<NSString *, id> *)params;
+ (NSArray *)filterNamesInCategory:(NSString *)category;
+ (NSArray *)filterNamesInCategories:(NSArray *)categories;
+ (void)registerFilterName:(NSString *)name constructor:(id<CIFilterConstructor>)constructor classAttributes:(NSDictionary *)attributes;
- (NSDictionary *)attributes;
- (NSArray *)inputKeys;
- (NSArray *)outputKeys;
- (void)setDefaults;
@property(readonly) CIImage *outputImage;
@end

@protocol CIFilter <NSObject>
@property(readonly, nullable) CIImage *outputImage;
@end

@protocol CIColorCube <CIFilter>
@property(nonatomic, retain, nullable) CIImage *inputImage;
@property(nonatomic) float cubeDimension;
@property(nonatomic, retain, nullable) NSData *cubeData;
@property(nonatomic) BOOL extrapolate;
@end

@protocol CIColorCubeWithColorSpace <CIFilter>
@property(nonatomic, retain, nullable) CIImage *inputImage;
@property(nonatomic) float cubeDimension;
@property(nonatomic, retain, nullable) NSData *cubeData;
@property(nonatomic) BOOL extrapolate;
@property(nonatomic, nullable) CGColorSpaceRef colorSpace;
@end

@protocol CIConvolution <CIFilter>
@property(nonatomic, retain, nullable) CIImage *inputImage;
@property(nonatomic, retain) CIVector *weights;
@property(nonatomic) float bias;
@end

@protocol CIMorphologyGradient <CIFilter>
@property(nonatomic, retain, nullable) CIImage *inputImage;
@property(nonatomic) float radius;
@end

@protocol CIMorphologyMaximum <CIFilter>
@property(nonatomic, retain, nullable) CIImage *inputImage;
@property(nonatomic) float radius;
@end

@protocol CIMorphologyMinimum <CIFilter>
@property(nonatomic, retain, nullable) CIImage *inputImage;
@property(nonatomic) float radius;
@end

@protocol CIMorphologyRectangleMaximum <CIFilter>
@property(nonatomic, retain, nullable) CIImage *inputImage;
@property(nonatomic) float width, height;
@end

@protocol CIMorphologyRectangleMinimum <CIFilter>
@property(nonatomic, retain, nullable) CIImage *inputImage;
@property(nonatomic) float width, height;
@end

@interface CIFilter (CIBuiltins)
+ (CIFilter<CIColorCube> *)colorCubeFilter;
+ (CIFilter<CIColorCubeWithColorSpace> *)colorCubeWithColorSpaceFilter;
+ (CIFilter<CIConvolution> *)convolution3X3Filter;
+ (CIFilter<CIConvolution> *)convolution5X5Filter;
+ (CIFilter<CIConvolution> *)convolution7X7Filter;
+ (CIFilter<CIConvolution> *)convolution9HorizontalFilter;
+ (CIFilter<CIConvolution> *)convolution9VerticalFilter;
+ (CIFilter<CIConvolution> *)convolutionRGB3X3Filter;
+ (CIFilter<CIConvolution> *)convolutionRGB5X5Filter;
+ (CIFilter<CIConvolution> *)convolutionRGB7X7Filter;
+ (CIFilter<CIConvolution> *)convolutionRGB9HorizontalFilter;
+ (CIFilter<CIConvolution> *)convolutionRGB9VerticalFilter;
+ (CIFilter<CIMorphologyGradient> *)morphologyGradientFilter;
+ (CIFilter<CIMorphologyMaximum> *)morphologyMaximumFilter;
+ (CIFilter<CIMorphologyMinimum> *)morphologyMinimumFilter;
+ (CIFilter<CIMorphologyRectangleMaximum> *)morphologyRectangleMaximumFilter;
+ (CIFilter<CIMorphologyRectangleMinimum> *)morphologyRectangleMinimumFilter;
@end

@interface CIFeature : NSObject
@property(readonly) NSString *type;
@property(readonly) CGRect bounds;
@end

@interface CIQRCodeFeature : CIFeature
@property(readonly) NSString *messageString;
@property(readonly) CGPoint topLeft, topRight, bottomRight, bottomLeft;
@end

@interface CIDetector : NSObject
+ (CIDetector *)detectorOfType:(NSString *)type context:(CIContext *)context options:(NSDictionary *)options;
- (NSArray<CIFeature *> *)featuresInImage:(CIImage *)image;
- (NSArray<CIFeature *> *)featuresInImage:(CIImage *)image options:(NSDictionary *)options;
@end
