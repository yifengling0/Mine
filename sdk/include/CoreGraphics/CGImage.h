/* SPDX-License-Identifier: MIT */
#pragma once
#include <Foundation/NSGeometry.h>
#include <CoreGraphics/CGDataProvider.h>
#include <stdint.h>
#include <stdbool.h>

typedef struct CGImage *CGImageRef;
typedef struct CGColorSpace *CGColorSpaceRef;
typedef uint32_t CGImageAlphaInfo;
typedef uint32_t CGBitmapInfo;
typedef int32_t CGColorRenderingIntent;
enum {
    kCGImageAlphaNone = 0,
    kCGImageAlphaPremultipliedLast = 1,
    kCGImageAlphaPremultipliedFirst = 2,
    kCGImageAlphaLast = 3,
    kCGImageAlphaFirst = 4,
    kCGImageAlphaNoneSkipLast = 5,
    kCGImageAlphaNoneSkipFirst = 6,
    kCGImageAlphaOnly = 7,
    kCGBitmapAlphaInfoMask = 0x1f,
    kCGBitmapByteOrderMask = 0x7000,
    kCGBitmapByteOrderDefault = 0,
    kCGBitmapByteOrder16Little = 0x1000,
    kCGBitmapByteOrder32Little = 0x2000,
    kCGBitmapByteOrder16Big = 0x3000,
    kCGBitmapByteOrder32Big = 0x4000,
    kCGBitmapFloatComponents = 0x100,
};
enum {
    kCGRenderingIntentDefault,
    kCGRenderingIntentAbsoluteColorimetric,
    kCGRenderingIntentRelativeColorimetric,
    kCGRenderingIntentPerceptual,
    kCGRenderingIntentSaturation,
};

#ifdef __cplusplus
extern "C" {
#endif
CFTypeID CGImageGetTypeID(void);
CFStringRef CGImageGetUTType(CGImageRef);
CGImageRef CGImageCreate(size_t width, size_t height, size_t bitsPerComponent,
    size_t bitsPerPixel, size_t bytesPerRow, CGColorSpaceRef space, CGBitmapInfo bitmapInfo,
    CGDataProviderRef provider, const CGFloat *decode, bool shouldInterpolate,
    CGColorRenderingIntent intent);
CGImageRef CGImageCreateWithJPEGDataProvider(CGDataProviderRef, const CGFloat *decode,
    bool shouldInterpolate, CGColorRenderingIntent);
CGImageRef CGImageCreateWithPNGDataProvider(CGDataProviderRef, const CGFloat *decode,
    bool shouldInterpolate, CGColorRenderingIntent);
CGImageRef CGImageMaskCreate(size_t width, size_t height, size_t bitsPerComponent,
    size_t bitsPerPixel, size_t bytesPerRow, CGDataProviderRef provider,
    const CGFloat *decode, bool shouldInterpolate);
bool CGImageIsMask(CGImageRef);
CGImageRef CGImageCreateWithImageInRect(CGImageRef, CGRect);
CGImageRef CGImageCreateWithMaskingColors(CGImageRef, const CGFloat *components);
CGImageRef CGImageRetain(CGImageRef);
CGImageRef CGImageCreateCopy(CGImageRef image);
CGImageRef CGImageCreateCopyWithColorSpace(CGImageRef image, CGColorSpaceRef space);
void CGImageRelease(CGImageRef);
size_t CGImageGetWidth(CGImageRef);
size_t CGImageGetHeight(CGImageRef);
size_t CGImageGetBitsPerComponent(CGImageRef);
size_t CGImageGetBitsPerPixel(CGImageRef);
size_t CGImageGetBytesPerRow(CGImageRef);
CGColorSpaceRef CGImageGetColorSpace(CGImageRef);
CGDataProviderRef CGImageGetDataProvider(CGImageRef);
CGImageAlphaInfo CGImageGetAlphaInfo(CGImageRef);
CGBitmapInfo CGImageGetBitmapInfo(CGImageRef);
typedef uint32_t CGImageByteOrderInfo;
CGImageByteOrderInfo CGImageGetByteOrderInfo(CGImageRef);
const CGFloat *CGImageGetDecode(CGImageRef);
bool CGImageGetShouldInterpolate(CGImageRef);
CGColorRenderingIntent CGImageGetRenderingIntent(CGImageRef);
#ifdef __cplusplus
}
#endif
