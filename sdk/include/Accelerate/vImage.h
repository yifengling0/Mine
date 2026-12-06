/* SPDX-License-Identifier: MIT */
#pragma once
#include <CoreGraphics/CoreGraphics.h>
#include <CoreVideo/CoreVideo.h>

typedef unsigned long vImagePixelCount;
typedef long vImage_Error;
typedef uint32_t vImage_Flags;
typedef uint8_t Pixel_8;
typedef float Pixel_F;
typedef uint16_t Pixel_16F, Pixel_16U;
typedef CGAffineTransform vImage_CGAffineTransform;
typedef struct vImage_AffineTransform { float a, b, c, d, tx, ty; } vImage_AffineTransform;
typedef struct vImage_Buffer { void *data; vImagePixelCount height, width; size_t rowBytes; } vImage_Buffer;
typedef struct vImage_CGImageFormat {
    uint32_t bitsPerComponent, bitsPerPixel;
    CGColorSpaceRef colorSpace;
    CGBitmapInfo bitmapInfo;
    uint32_t version;
    const CGFloat *decode;
    CGColorRenderingIntent renderingIntent;
} vImage_CGImageFormat;
typedef struct vImageConverter *vImageConverterRef;
typedef struct vImageCVImageFormat *vImageCVImageFormatRef;
typedef enum {
    kvImageARGB8888 = 0, kvImageARGB16U = 1, kvImageARGB16Q12 = 2
} vImageARGBType;
typedef enum {
    kvImage422CbYpCrYp8 = 0, kvImage422YpCbYpCr8 = 1, kvImage422CbYpCrYp8_AA8 = 2,
    kvImage420Yp8_Cb8_Cr8 = 3, kvImage420Yp8_CbCr8 = 4, kvImage444AYpCbCr8 = 5,
    kvImage444CrYpCb8 = 6, kvImage444CbYpCrA8 = 7, kvImage444CrYpCb10 = 8,
    kvImage422CrYpCbYpCbYpCbYpCrYpCrYp10 = 9, kvImage422CbYpCrYp16 = 13, kvImage444AYpCbCr16 = 14
} vImageYpCbCrType;
typedef struct vImage_YpCbCrToARGBMatrix { float Yp, Cr_R, Cr_G, Cb_G, Cb_B; } vImage_YpCbCrToARGBMatrix;
typedef struct vImage_ARGBToYpCbCrMatrix {
    float R_Yp, G_Yp, B_Yp, R_Cb, G_Cb, B_Cb_R_Cr, G_Cr, B_Cr;
} vImage_ARGBToYpCbCrMatrix;
typedef struct vImage_YpCbCrPixelRange {
    int32_t Yp_bias, CbCr_bias, YpRangeMax, CbCrRangeMax, YpMax, YpMin, CbCrMax, CbCrMin;
} vImage_YpCbCrPixelRange;
typedef struct vImage_YpCbCrToARGB {
    uint8_t opaque[128] __attribute__((aligned(16)));
} vImage_YpCbCrToARGB;
typedef struct vImage_ARGBToYpCbCr {
    uint8_t opaque[128] __attribute__((aligned(16)));
} vImage_ARGBToYpCbCr;
enum {
    kvImageNoError = 0, kvImageRoiLargerThanInputBuffer = -21766, kvImageInvalidKernelSize = -21767,
    kvImageInvalidEdgeStyle = -21768, kvImageInvalidOffset_X = -21769, kvImageInvalidOffset_Y = -21770,
    kvImageMemoryAllocationError = -21771,
    kvImageNullPointerArgument = -21772, kvImageInvalidParameter = -21773, kvImageBufferSizeMismatch = -21774,
    kvImageUnknownFlagsBit = -21775, kvImageInvalidRowBytes = -21777, kvImageInvalidImageFormat = -21778,
    kvImageOutOfPlaceOperationRequired = -21780, kvImageInvalidImageObject = -21781, kvImageUnsupportedConversion = -21783
};
enum {
    kvImageNoFlags = 0, kvImageLeaveAlphaUnchanged = 1, kvImageCopyInPlace = 2,
    kvImageBackgroundColorFill = 4, kvImageEdgeExtend = 8, kvImageDoNotTile = 16,
    kvImageHighQualityResampling = 32, kvImageTruncateKernel = 64, kvImageGetTempBufferSize = 128,
    kvImagePrintDiagnosticsToConsole = 256, kvImageNoAllocate = 512, kvImageHDRContent = 1024, kvImageDoNotClamp = 2048
};
enum { kRotate0DegreesClockwise = 0, kRotate90DegreesClockwise = 3,
       kRotate180DegreesClockwise = 2, kRotate270DegreesClockwise = 1, kRotate90DegreesCounterClockwise=1,
       kRotate180DegreesCounterClockwise=2, kRotate270DegreesCounterClockwise=3 };
#ifdef __cplusplus
extern "C" {
#endif
extern const vImage_YpCbCrToARGBMatrix *kvImage_YpCbCrToARGBMatrix_ITU_R_601_4;
extern const vImage_YpCbCrToARGBMatrix *kvImage_YpCbCrToARGBMatrix_ITU_R_709_2;
extern const vImage_ARGBToYpCbCrMatrix *kvImage_ARGBToYpCbCrMatrix_ITU_R_601_4;
extern const vImage_ARGBToYpCbCrMatrix *kvImage_ARGBToYpCbCrMatrix_ITU_R_709_2;
vImage_Error vImageBuffer_Init(vImage_Buffer *,vImagePixelCount,vImagePixelCount,uint32_t,vImage_Flags);
vImage_Error vImageCopyBuffer(const vImage_Buffer *,const vImage_Buffer *,size_t,vImage_Flags);
vImage_Error vImageScale_ARGB8888(const vImage_Buffer *,const vImage_Buffer *,void *,vImage_Flags);
vImage_Error vImageScale_Planar8(const vImage_Buffer *,const vImage_Buffer *,void *,vImage_Flags);
vImage_Error vImageScale_PlanarF(const vImage_Buffer *,const vImage_Buffer *,void *,vImage_Flags);
vImage_Error vImageAffineWarp_ARGB8888(const vImage_Buffer *,const vImage_Buffer *,void *,
    const vImage_AffineTransform *,const Pixel_8[4],vImage_Flags);
vImage_Error vImageRotate90_ARGB8888(const vImage_Buffer *,const vImage_Buffer *,uint8_t,const Pixel_8[4],vImage_Flags);
vImage_Error vImageRotate90_Planar8(const vImage_Buffer *,const vImage_Buffer *,uint8_t,Pixel_8,vImage_Flags);
vImage_Error vImageRotate90_PlanarF(const vImage_Buffer *,const vImage_Buffer *,uint8_t,Pixel_F,vImage_Flags);
vImage_Error vImageVerticalReflect_ARGB8888(const vImage_Buffer *,const vImage_Buffer *,vImage_Flags);
vImage_Error vImageBufferFill_ARGBFFFF(const vImage_Buffer *,const Pixel_F[4],vImage_Flags);
vImage_Error vImageConvert_Planar16FtoPlanarF(const vImage_Buffer *,const vImage_Buffer *,vImage_Flags);
vImage_Error vImageConvert_PlanarFtoPlanar16F(const vImage_Buffer *,const vImage_Buffer *,vImage_Flags);
vImage_Error vImageConvert_ChunkyToPlanar8(const void *[],const vImage_Buffer *[],unsigned,size_t,
                                          vImagePixelCount,vImagePixelCount,size_t,vImage_Flags);
vImage_Error vImageConvert_PlanarToChunky8(const vImage_Buffer *[],void *[],unsigned,size_t,
                                          vImagePixelCount,vImagePixelCount,size_t,vImage_Flags);
vImage_Error vImageConvert_ChunkyToPlanarF(const void *[],const vImage_Buffer *[],unsigned,size_t,
                                          vImagePixelCount,vImagePixelCount,size_t,vImage_Flags);
vImage_Error vImageConvert_PlanarToChunkyF(const vImage_Buffer *[],void *[],unsigned,size_t,
                                          vImagePixelCount,vImagePixelCount,size_t,vImage_Flags);
vImage_Error vImageConvolve_Planar8(const vImage_Buffer *,const vImage_Buffer *,void *,vImagePixelCount,
                                  vImagePixelCount,const int16_t *,uint32_t,uint32_t,int32_t,Pixel_8,vImage_Flags);
vImage_Error vImageBoxConvolve_Planar8(const vImage_Buffer *,const vImage_Buffer *,void *,vImagePixelCount,
                                     vImagePixelCount,uint32_t,uint32_t,Pixel_8,vImage_Flags);
vImage_Error vImageConvolve_ARGB8888(const vImage_Buffer *,const vImage_Buffer *,void *,vImagePixelCount,
    vImagePixelCount,const int16_t *,uint32_t,uint32_t,int32_t,const Pixel_8[4],vImage_Flags);
vImage_Error vImageConvolve_ARGBFFFF(const vImage_Buffer *,const vImage_Buffer *,void *,vImagePixelCount,
    vImagePixelCount,const Pixel_F *,uint32_t,uint32_t,const Pixel_F[4],vImage_Flags);
vImage_Error vImageConvolve_PlanarF(const vImage_Buffer *,const vImage_Buffer *,void *,vImagePixelCount,
    vImagePixelCount,const Pixel_F *,uint32_t,uint32_t,Pixel_F,vImage_Flags);
vImage_Error vImageDilate_Planar8(const vImage_Buffer *,const vImage_Buffer *,vImagePixelCount,vImagePixelCount,
    const Pixel_8 *,vImagePixelCount,vImagePixelCount,vImage_Flags);
vImage_Error vImageErode_Planar8(const vImage_Buffer *,const vImage_Buffer *,vImagePixelCount,vImagePixelCount,
    const Pixel_8 *,vImagePixelCount,vImagePixelCount,vImage_Flags);
vImage_Error vImageDilate_PlanarF(const vImage_Buffer *,const vImage_Buffer *,vImagePixelCount,vImagePixelCount,
    const Pixel_F *,vImagePixelCount,vImagePixelCount,vImage_Flags);
vImage_Error vImageConvert_YpCbCrToARGB_GenerateConversion(const vImage_YpCbCrToARGBMatrix *,
    const vImage_YpCbCrPixelRange *, vImage_YpCbCrToARGB *, vImageYpCbCrType, vImageARGBType, vImage_Flags);
vImage_Error vImageConvert_ARGBToYpCbCr_GenerateConversion(const vImage_ARGBToYpCbCrMatrix *,
    const vImage_YpCbCrPixelRange *, vImage_ARGBToYpCbCr *, vImageARGBType, vImageYpCbCrType, vImage_Flags);
vImage_Error vImageConvert_420Yp8_Cb8_Cr8ToARGB8888(const vImage_Buffer *, const vImage_Buffer *,
    const vImage_Buffer *, const vImage_Buffer *, const vImage_YpCbCrToARGB *, const uint8_t[4], uint8_t, vImage_Flags);
vImage_Error vImageConvert_420Yp8_CbCr8ToARGB8888(const vImage_Buffer *, const vImage_Buffer *,
    const vImage_Buffer *, const vImage_YpCbCrToARGB *, const uint8_t[4], uint8_t, vImage_Flags);
vImage_Error vImageConvert_422CbYpCrYp8ToARGB8888(const vImage_Buffer *, const vImage_Buffer *,
    const vImage_YpCbCrToARGB *, const uint8_t[4], uint8_t, vImage_Flags);
vImage_Error vImageConvert_ARGB8888To420Yp8_Cb8_Cr8(const vImage_Buffer *, const vImage_Buffer *,
    const vImage_Buffer *, const vImage_Buffer *, const vImage_ARGBToYpCbCr *, const uint8_t[4], vImage_Flags);
vImage_Error vImageConvert_ARGB8888To420Yp8_CbCr8(const vImage_Buffer *, const vImage_Buffer *,
    const vImage_Buffer *, const vImage_ARGBToYpCbCr *, const uint8_t[4], vImage_Flags);
vImage_Error vImageConvert_ARGB8888To422CbYpCrYp8(const vImage_Buffer *, const vImage_Buffer *,
    const vImage_ARGBToYpCbCr *, const uint8_t[4], vImage_Flags);
vImage_Error vImagePermuteChannels_ARGB8888(const vImage_Buffer *, const vImage_Buffer *, const uint8_t[4], vImage_Flags);
vImage_Error vImagePermuteChannels_ARGBFFFF(const vImage_Buffer *, const vImage_Buffer *, const uint8_t[4], vImage_Flags);
vImage_Error vImageHistogramCalculation_ARGBFFFF(const vImage_Buffer *, vImagePixelCount *[4], unsigned,
                                                Pixel_F minimum, Pixel_F maximum, vImage_Flags);
vImage_Error vImageHistogramCalculation_ARGB8888(const vImage_Buffer *,vImagePixelCount *[4],vImage_Flags);
vImage_Error vImageContrastStretch_ARGB8888(const vImage_Buffer *,const vImage_Buffer *,vImage_Flags);
vImageConverterRef vImageConverter_CreateWithCGImageFormat(const vImage_CGImageFormat *, const vImage_CGImageFormat *,
                                                          const CGFloat *background, vImage_Flags, vImage_Error *);
vImageConverterRef vImageConverter_CreateWithCGColorConversionInfo(CGColorConversionInfoRef, const vImage_CGImageFormat *,
    const vImage_CGImageFormat *, const CGFloat *background, vImage_Flags, vImage_Error *);
vImageCVImageFormatRef vImageCVImageFormat_Create(uint32_t pixelFormat, const vImage_ARGBToYpCbCrMatrix *,
    CFStringRef chromaSiting, CGColorSpaceRef, int32_t alphaIsOne);
vImageConverterRef vImageConverter_CreateForCGToCVImageFormat(const vImage_CGImageFormat *, vImageCVImageFormatRef,
    const CGFloat *background, vImage_Flags, vImage_Error *);
void vImageConverter_Retain(vImageConverterRef);
void vImageConverter_Release(vImageConverterRef);
vImage_Error vImageConvert_AnyToAny(vImageConverterRef, const vImage_Buffer *, const vImage_Buffer *, void *, vImage_Flags);
vImage_Error vImageBuffer_InitWithCGImage(vImage_Buffer *, vImage_CGImageFormat *, const CGFloat *, CGImageRef, vImage_Flags);

vImage_Error vImageAffineWarpCG_ARGB8888(const vImage_Buffer *s,const vImage_Buffer *d,void *temp,
    const CGAffineTransform *t,const Pixel_8 bg[4],vImage_Flags flags);
vImage_Error vImageAffineWarpCG_Planar8(const vImage_Buffer *s,const vImage_Buffer *d,void *temp,
    const CGAffineTransform *t,Pixel_8 bg,vImage_Flags flags);
vImage_Error vImageBuffer_CopyToCVPixelBuffer(const vImage_Buffer *buffer,const vImage_CGImageFormat *format,CVPixelBufferRef pixel,
    vImageCVImageFormatRef cv,const CGFloat *background,vImage_Flags flags);
vImage_Error vImageBuffer_InitWithCVPixelBuffer(vImage_Buffer *buffer,vImage_CGImageFormat *format,CVPixelBufferRef pixel,
    vImageCVImageFormatRef cv,const CGFloat *background,vImage_Flags flags);
vImageCVImageFormatRef vImageCVImageFormat_CreateWithCVPixelBuffer(CVPixelBufferRef pixel);
void vImageCVImageFormat_Release(vImageCVImageFormatRef value);
vImage_Error vImageCVImageFormat_SetColorSpace(vImageCVImageFormatRef value,CGColorSpaceRef space);
vImage_Error vImageConvert_ARGB16UToARGB8888(const vImage_Buffer *s,const vImage_Buffer *d,const uint8_t map[4],
                                             uint8_t mask,const uint8_t bg[4],vImage_Flags flags);
vImage_Error vImageConvert_ARGB8888toRGB888(const vImage_Buffer *s,const vImage_Buffer *d,vImage_Flags f);
vImage_Error vImageConvert_BGRA8888toRGB888(const vImage_Buffer *s,const vImage_Buffer *d,vImage_Flags f);
vImage_Error vImageConvert_Planar16FtoPlanar8(const vImage_Buffer *s,const vImage_Buffer *d,vImage_Flags flags);
vImage_Error vImageConvert_RGB888toARGB8888(const vImage_Buffer *s,const vImage_Buffer *a,uint8_t fill,const vImage_Buffer *d,bool premultiply,vImage_Flags f);
vImage_Error vImageConvert_RGB888toBGRA8888(const vImage_Buffer *s,const vImage_Buffer *a,uint8_t fill,const vImage_Buffer *d,bool premultiply,vImage_Flags f);
vImage_Error vImageConvert_RGB888toRGBA8888(const vImage_Buffer *s,const vImage_Buffer *a,uint8_t fill,const vImage_Buffer *d,bool premultiply,vImage_Flags f);
vImage_Error vImageConvert_RGBA8888toRGB888(const vImage_Buffer *s,const vImage_Buffer *d,vImage_Flags f);
vImageConverterRef vImageConverter_CreateForCVToCGImageFormat(vImageCVImageFormatRef src,const vImage_CGImageFormat *dest,
    const CGFloat *background,vImage_Flags flags,vImage_Error *result);
CGImageRef vImageCreateCGImageFromBuffer(const vImage_Buffer *buffer,const vImage_CGImageFormat *format,
    void (*callback)(void *,void *),void *user,vImage_Flags flags,vImage_Error *outError);
vImage_Error vImageDilate_ARGB8888(const vImage_Buffer *s,const vImage_Buffer *d,vImagePixelCount x,vImagePixelCount y,
    const uint8_t *kernel,vImagePixelCount kh,vImagePixelCount kw,vImage_Flags f);
vImage_Error vImageErode_ARGB8888(const vImage_Buffer *s,const vImage_Buffer *d,vImagePixelCount x,vImagePixelCount y,
    const uint8_t *kernel,vImagePixelCount kh,vImagePixelCount kw,vImage_Flags f);
vImage_Error vImageHorizontalReflect_ARGB8888(const vImage_Buffer *s,const vImage_Buffer *d,vImage_Flags f);
vImage_Error vImageHorizontalReflect_Planar16U(const vImage_Buffer *s,const vImage_Buffer *d,vImage_Flags f);
vImage_Error vImageHorizontalReflect_Planar8(const vImage_Buffer *s,const vImage_Buffer *d,vImage_Flags f);
vImage_Error vImageMatrixMultiply_ARGB8888(const vImage_Buffer *s,const vImage_Buffer *d,const int16_t matrix[16],int32_t divisor,
                                          const int16_t *pre,const int32_t *post,vImage_Flags f);
vImage_Error vImageMatrixMultiply_ARGB8888ToPlanar8(const vImage_Buffer *s,const vImage_Buffer *d,const int16_t matrix[4],int32_t divisor,
                                                   const int16_t *pre,int32_t post,vImage_Flags f);
vImage_Error vImageMax_ARGB8888(const vImage_Buffer *s,const vImage_Buffer *d,void *temp,vImagePixelCount x,vImagePixelCount y,
    vImagePixelCount kh,vImagePixelCount kw,vImage_Flags f);
vImage_Error vImageMin_ARGB8888(const vImage_Buffer *s,const vImage_Buffer *d,void *temp,vImagePixelCount x,vImagePixelCount y,
    vImagePixelCount kh,vImagePixelCount kw,vImage_Flags f);
vImage_Error vImagePremultipliedAlphaBlendDarken_RGBA8888(const vImage_Buffer *a,const vImage_Buffer *b,const vImage_Buffer *d,vImage_Flags f);
vImage_Error vImagePremultipliedAlphaBlendLighten_RGBA8888(const vImage_Buffer *a,const vImage_Buffer *b,const vImage_Buffer *d,vImage_Flags f);
vImage_Error vImagePremultipliedAlphaBlendMultiply_RGBA8888(const vImage_Buffer *a,const vImage_Buffer *b,const vImage_Buffer *d,vImage_Flags f);
vImage_Error vImagePremultipliedAlphaBlendScreen_RGBA8888(const vImage_Buffer *a,const vImage_Buffer *b,const vImage_Buffer *d,vImage_Flags f);
vImage_Error vImagePremultipliedAlphaBlend_BGRA8888(const vImage_Buffer *a,const vImage_Buffer *b,const vImage_Buffer *d,vImage_Flags f);
vImage_Error vImagePremultiplyData_RGBA8888(const vImage_Buffer *s,const vImage_Buffer *d,vImage_Flags flags);
vImage_Error vImageRotate90_Planar16U(const vImage_Buffer *s,const vImage_Buffer *d,uint8_t rotation,uint16_t bg,vImage_Flags flags);
vImage_Error vImageRotate_ARGB8888(const vImage_Buffer *s,const vImage_Buffer *d,void *temp,float angle,const Pixel_8 bg[4],vImage_Flags flags);
vImage_Error vImageRotate_Planar8(const vImage_Buffer *s,const vImage_Buffer *d,void *temp,float angle,Pixel_8 bg,vImage_Flags flags);
vImage_Error vImageScale_Planar16U(const vImage_Buffer *s,const vImage_Buffer *d,void *temp,vImage_Flags flags);
vImage_Error vImageVerticalReflect_Planar16U(const vImage_Buffer *s,const vImage_Buffer *d,vImage_Flags f);
vImage_Error vImageVerticalReflect_Planar8(const vImage_Buffer *s,const vImage_Buffer *d,vImage_Flags f);
#ifdef __cplusplus
}
#endif
