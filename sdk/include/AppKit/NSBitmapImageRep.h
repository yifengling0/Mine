/* SPDX-License-Identifier: MIT */
#pragma once
#import <AppKit/NSImageRep.h>
FOUNDATION_EXPORT NSString * const NSImageEXIFData;
#include <CoreGraphics/CGImage.h>
FOUNDATION_EXPORT NSString *const NSImageCompressionFactor;
FOUNDATION_EXPORT NSString *const NSImageCurrentFrame, *const NSImageCurrentFrameDuration;
FOUNDATION_EXPORT NSString *const NSImageFrameCount, *const NSImageLoopCount;
FOUNDATION_EXPORT NSString *const NSImageColorSyncProfileData;
@class NSColorSpace;
typedef NSUInteger NSBitmapFormat;
enum { NSBitmapFormatAlphaFirst=1, NSBitmapFormatAlphaNonpremultiplied=2,
       NSBitmapFormatFloatingPointSamples=4, NSBitmapFormatSixteenBitLittleEndian=1<<8,
       NSBitmapFormatThirtyTwoBitLittleEndian=1<<9, NSBitmapFormatSixteenBitBigEndian=1<<10,
       NSBitmapFormatThirtyTwoBitBigEndian=1<<11,
       NSAlphaFirstBitmapFormat=NSBitmapFormatAlphaFirst,
       NSAlphaNonpremultipliedBitmapFormat=NSBitmapFormatAlphaNonpremultiplied,
       NSFloatingPointSamplesBitmapFormat=NSBitmapFormatFloatingPointSamples };
typedef NSUInteger NSBitmapImageFileType;
enum { NSBitmapImageFileTypeTIFF=0, NSBitmapImageFileTypeBMP=1, NSBitmapImageFileTypeGIF=2,
       NSBitmapImageFileTypeJPEG=3, NSBitmapImageFileTypePNG=4, NSBitmapImageFileTypeJPEG2000=5,
       NSTIFFFileType=0, NSBMPFileType=1, NSGIFFileType=2, NSJPEGFileType=3, NSPNGFileType=4, NSJPEG2000FileType=5 };
@interface NSBitmapImageRep : NSImageRep
+ (instancetype)imageRepWithData:(NSData *)data;
+ (NSArray<NSBitmapImageRep *> *)imageRepsWithData:(NSData *)data;
- (instancetype)initWithBitmapDataPlanes:(unsigned char **)planes pixelsWide:(NSInteger)width
 pixelsHigh:(NSInteger)height bitsPerSample:(NSInteger)bits samplesPerPixel:(NSInteger)samples
 hasAlpha:(BOOL)alpha isPlanar:(BOOL)planar colorSpaceName:(NSString *)name
 bytesPerRow:(NSInteger)stride bitsPerPixel:(NSInteger)pixelBits;
- (instancetype)initWithBitmapDataPlanes:(unsigned char **)planes pixelsWide:(NSInteger)width
 pixelsHigh:(NSInteger)height bitsPerSample:(NSInteger)bits samplesPerPixel:(NSInteger)samples
 hasAlpha:(BOOL)alpha isPlanar:(BOOL)planar colorSpaceName:(NSString *)name bitmapFormat:(NSBitmapFormat)format
 bytesPerRow:(NSInteger)stride bitsPerPixel:(NSInteger)pixelBits;
- (instancetype)initWithCGImage:(CGImageRef)image;
@property(readonly) unsigned char *bitmapData;
@property(readonly) NSInteger bitsPerSample, samplesPerPixel, bytesPerRow, bitsPerPixel, numberOfPlanes, bytesPerPlane;
@property(readonly, getter=isPlanar) BOOL planar;
@property(readonly) BOOL hasAlpha;
@property(readonly) NSBitmapFormat bitmapFormat;
@property(readonly) CGImageRef CGImage;
@property(readonly) NSColorSpace *colorSpace;
- (void)setProperty:(NSString *)property withValue:(id)value;
- (id)valueForProperty:(NSString *)property;
- (void)getBitmapDataPlanes:(unsigned char **)planes;
- (NSData *)representationUsingType:(NSBitmapImageFileType)type properties:(NSDictionary *)properties;
- (NSData *)TIFFRepresentation;
- (instancetype)initWithData:(NSData *)data;
- (instancetype)initWithCoder:(NSCoder *)coder;
@end
