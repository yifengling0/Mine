/* SPDX-License-Identifier: MIT -- CVDisplayLink's x86_64 ABI. */
#pragma once
#include <stdint.h>
#include <stddef.h>
#include <CoreFoundation/CoreFoundation.h>
#include <Foundation/NSGeometry.h>
#include <IOSurface/IOSurfaceRef.h>
#include <OpenGL/OpenGL.h>
#ifdef __OBJC__
@protocol MTLDevice;
@class MTLTexture;
#endif
#ifdef __cplusplus
extern "C" {
#endif
typedef int32_t CVReturn;
typedef uint64_t CVOptionFlags;
typedef struct {
    int64_t timeValue;
    int32_t timeScale;
    int32_t flags;
} CVTime;
enum { kCVTimeIsIndefinite = 1 };
extern const CVTime kCVIndefiniteTime;
typedef struct {
    int16_t subframes, subframeDivisor;
    uint32_t counter, type, flags;
    int16_t hours, minutes, seconds, frames;
} CVSMPTETime;
typedef struct {
    uint32_t version;
    int32_t videoTimeScale;
    int64_t videoTime;
    uint64_t hostTime;
    double rateScalar;
    int64_t videoRefreshPeriod;
    CVSMPTETime smpteTime;
    uint64_t flags, reserved;
} CVTimeStamp;
enum {
    kCVReturnSuccess = 0,
    kCVReturnError = -6660,
    kCVReturnInvalidArgument = -6661,
    kCVReturnAllocationFailed = -6662,
    kCVReturnInvalidDisplay = -6670,
    kCVReturnDisplayLinkAlreadyRunning = -6671,
    kCVReturnDisplayLinkNotRunning = -6672,
    kCVReturnDisplayLinkCallbacksNotSet = -6673,
    kCVReturnInvalidPixelFormat = -6680,
    kCVReturnInvalidSize = -6681,
    kCVReturnInvalidPixelBufferAttributes = -6682,
    kCVReturnPixelBufferNotOpenGLCompatible = -6683,
    kCVReturnPixelBufferNotMetalCompatible = -6684,
    kCVReturnWouldExceedAllocationThreshold = -6689,
    kCVTimeStampVideoTimeValid = 1,
    kCVTimeStampHostTimeValid = 2,
    kCVTimeStampVideoRefreshPeriodValid = 8,
    kCVTimeStampRateScalarValid = 16
};
typedef struct MineDisplayLink *CVDisplayLinkRef;
typedef CVReturn (*CVDisplayLinkOutputCallback)(CVDisplayLinkRef, const CVTimeStamp *,
                                                const CVTimeStamp *, CVOptionFlags, CVOptionFlags *,
                                                void *);
CVReturn CVDisplayLinkCreateWithActiveCGDisplays(CVDisplayLinkRef *);
CVReturn CVDisplayLinkCreateWithCGDisplay(uint32_t displayID, CVDisplayLinkRef *);
CVReturn CVDisplayLinkSetOutputCallback(CVDisplayLinkRef, CVDisplayLinkOutputCallback, void *);
CVReturn CVDisplayLinkSetCurrentCGDisplay(CVDisplayLinkRef, uint32_t displayID);
CVReturn CVDisplayLinkSetCurrentCGDisplayFromOpenGLContext(CVDisplayLinkRef, CGLContextObj,
                                                         CGLPixelFormatObj);
uint32_t CVDisplayLinkGetCurrentCGDisplay(CVDisplayLinkRef);
CVTime CVDisplayLinkGetNominalOutputVideoRefreshPeriod(CVDisplayLinkRef);
double CVDisplayLinkGetActualOutputVideoRefreshPeriod(CVDisplayLinkRef);
CVReturn CVDisplayLinkGetCurrentTime(CVDisplayLinkRef, CVTimeStamp *);
CVReturn CVDisplayLinkStart(CVDisplayLinkRef);
CVReturn CVDisplayLinkStop(CVDisplayLinkRef);
Boolean CVDisplayLinkIsRunning(CVDisplayLinkRef);
CVDisplayLinkRef CVDisplayLinkRetain(CVDisplayLinkRef);
void CVDisplayLinkRelease(CVDisplayLinkRef);
typedef struct __CVBuffer *CVPixelBufferRef, *CVImageBufferRef, *CVBufferRef;
typedef struct __CVPixelBufferPool *CVPixelBufferPoolRef;
typedef uint32_t OSType, CVAttachmentMode;
typedef uint64_t CVPixelBufferLockFlags;
typedef CVOptionFlags CVPixelBufferPoolFlushFlags;
typedef void (*CVPixelBufferReleaseBytesCallback)(void *,const void *);
typedef void (*CVPixelBufferReleasePlanarBytesCallback)(void *,const void *,size_t,size_t,const void *[]);
enum { kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange='420v',kCVPixelFormatType_420YpCbCr8BiPlanarFullRange='420f',
       kCVPixelFormatType_420YpCbCr10BiPlanarVideoRange='x420',kCVPixelFormatType_420YpCbCr10BiPlanarFullRange='xf20',
       kCVPixelFormatType_422YpCbCr10BiPlanarVideoRange='x422',
       kCVPixelFormatType_420YpCbCr8Planar='y420',kCVPixelFormatType_32ARGB=32,kCVPixelFormatType_32BGRA='BGRA',
       kCVPixelFormatType_422YpCbCr8='2vuy',kCVPixelFormatType_422YpCbCr16='v216',kCVPixelFormatType_4444YpCbCrA8='v408',
       kCVPixelFormatType_4444YpCbCrA8R='r408',
       kCVPixelFormatType_4444AYpCbCr16='y416',
       kCVPixelFormatType_DisparityFloat16='hdis',kCVPixelFormatType_DisparityFloat32='fdis',
       kCVPixelFormatType_DepthFloat16='hdep',kCVPixelFormatType_DepthFloat32='fdep',
       kCVPixelBufferPoolFlushExcessBuffers=1,
       kCVPixelBufferLock_ReadOnly=1,kCVAttachmentMode_ShouldNotPropagate=0,kCVAttachmentMode_ShouldPropagate=1 };
#define MINE_CV_KEY(name) extern CFStringRef const name
MINE_CV_KEY(kCVPixelBufferMetalCompatibilityKey);MINE_CV_KEY(kCVPixelBufferOpenGLCompatibilityKey);
MINE_CV_KEY(kCVPixelBufferOpenGLTextureCacheCompatibilityKey);
MINE_CV_KEY(kCVPixelBufferCGBitmapContextCompatibilityKey);MINE_CV_KEY(kCVPixelBufferCGImageCompatibilityKey);
MINE_CV_KEY(kCVPixelBufferWidthKey);MINE_CV_KEY(kCVPixelBufferHeightKey);
MINE_CV_KEY(kCVPixelBufferPixelFormatTypeKey);MINE_CV_KEY(kCVPixelBufferBytesPerRowAlignmentKey);
MINE_CV_KEY(kCVPixelBufferIOSurfacePropertiesKey);MINE_CV_KEY(kCVPixelBufferIOSurfaceOpenGLTextureCompatibilityKey);
MINE_CV_KEY(kCVPixelBufferIOSurfaceCoreAnimationCompatibilityKey);
MINE_CV_KEY(kCVBufferPropagatedAttachmentsKey);MINE_CV_KEY(kCVBufferNonPropagatedAttachmentsKey);
MINE_CV_KEY(kCVPixelBufferPoolAllocationThresholdKey);
MINE_CV_KEY(kCVPixelBufferPoolMinimumBufferCountKey);MINE_CV_KEY(kCVPixelBufferPoolMaximumBufferAgeKey);
MINE_CV_KEY(kCVPixelBufferMemoryAllocatorKey);
MINE_CV_KEY(kCVPixelBufferExtendedPixelsLeftKey);MINE_CV_KEY(kCVPixelBufferExtendedPixelsRightKey);
MINE_CV_KEY(kCVPixelBufferExtendedPixelsTopKey);MINE_CV_KEY(kCVPixelBufferExtendedPixelsBottomKey);
MINE_CV_KEY(kCVImageBufferChromaLocationTopFieldKey);MINE_CV_KEY(kCVImageBufferChromaLocationBottomFieldKey);
MINE_CV_KEY(kCVImageBufferChromaLocation_Left);MINE_CV_KEY(kCVImageBufferChromaLocation_Center);
MINE_CV_KEY(kCVImageBufferChromaLocation_TopLeft);MINE_CV_KEY(kCVImageBufferChromaLocation_Top);
MINE_CV_KEY(kCVImageBufferChromaLocation_BottomLeft);MINE_CV_KEY(kCVImageBufferChromaLocation_Bottom);MINE_CV_KEY(kCVImageBufferChromaLocation_DV420);
MINE_CV_KEY(kCVImageBufferColorPrimaries_ITU_R_709_2);MINE_CV_KEY(kCVImageBufferColorPrimaries_ITU_R_2020);
MINE_CV_KEY(kCVImageBufferPreferredCleanApertureKey);
MINE_CV_KEY(kCVImageBufferPixelAspectRatioKey);MINE_CV_KEY(kCVImageBufferPixelAspectRatioHorizontalSpacingKey);MINE_CV_KEY(kCVImageBufferPixelAspectRatioVerticalSpacingKey);
MINE_CV_KEY(kCVImageBufferYCbCrMatrixKey);
MINE_CV_KEY(kCVImageBufferYCbCrMatrix_ITU_R_601_4);
MINE_CV_KEY(kCVImageBufferYCbCrMatrix_ITU_R_709_2);
MINE_CV_KEY(kCVImageBufferYCbCrMatrix_ITU_R_2020);
MINE_CV_KEY(kCVImageBufferCleanApertureHeightKey);
MINE_CV_KEY(kCVImageBufferCleanApertureHorizontalOffsetKey);
MINE_CV_KEY(kCVImageBufferCleanApertureKey);
MINE_CV_KEY(kCVImageBufferCleanApertureVerticalOffsetKey);
MINE_CV_KEY(kCVImageBufferCleanApertureWidthKey);
MINE_CV_KEY(kCVImageBufferCGColorSpaceKey);
MINE_CV_KEY(kCVImageBufferICCProfileKey);
MINE_CV_KEY(kCVImageBufferColorPrimariesKey);
MINE_CV_KEY(kCVImageBufferColorPrimaries_DCI_P3);
MINE_CV_KEY(kCVImageBufferColorPrimaries_EBU_3213);
MINE_CV_KEY(kCVImageBufferColorPrimaries_P22);
MINE_CV_KEY(kCVImageBufferColorPrimaries_P3_D65);
MINE_CV_KEY(kCVImageBufferColorPrimaries_SMPTE_C);
MINE_CV_KEY(kCVImageBufferContentLightLevelInfoKey);
MINE_CV_KEY(kCVImageBufferAlphaChannelIsOpaque);
MINE_CV_KEY(kCVImageBufferAlphaChannelModeKey);
MINE_CV_KEY(kCVImageBufferAlphaChannelMode_PremultipliedAlpha);
MINE_CV_KEY(kCVImageBufferAlphaChannelMode_StraightAlpha);
MINE_CV_KEY(kCVPixelBufferPlaneAlignmentKey);
MINE_CV_KEY(kCVImageBufferFieldCountKey);
MINE_CV_KEY(kCVImageBufferFieldDetailSpatialFirstLineEarly);
MINE_CV_KEY(kCVImageBufferFieldDetailSpatialFirstLineLate);
MINE_CV_KEY(kCVImageBufferFieldDetailTemporalBottomFirst);
MINE_CV_KEY(kCVImageBufferFieldDetailTemporalTopFirst);
MINE_CV_KEY(kCVImageBufferFieldDetailKey);
MINE_CV_KEY(kCVImageBufferGammaLevelKey);
MINE_CV_KEY(kCVImageBufferMasteringDisplayColorVolumeKey);
MINE_CV_KEY(kCVImageBufferTransferFunctionKey);
MINE_CV_KEY(kCVImageBufferLogTransferFunctionKey);
MINE_CV_KEY(kCVImageBufferLogTransferFunction_AppleLog);
MINE_CV_KEY(kCVImageBufferLogTransferFunction_AppleLog2);
MINE_CV_KEY(kCVImageBufferTransferFunction_ITU_R_2020);
MINE_CV_KEY(kCVImageBufferTransferFunction_ITU_R_2100_HLG);
MINE_CV_KEY(kCVImageBufferTransferFunction_ITU_R_709_2);
MINE_CV_KEY(kCVImageBufferTransferFunction_Linear);
MINE_CV_KEY(kCVImageBufferTransferFunction_SMPTE_240M_1995);
MINE_CV_KEY(kCVImageBufferTransferFunction_SMPTE_ST_2084_PQ);
MINE_CV_KEY(kCVImageBufferTransferFunction_SMPTE_ST_428_1);
MINE_CV_KEY(kCVImageBufferTransferFunction_UseGamma);
MINE_CV_KEY(kCVImageBufferTransferFunction_sRGB);
MINE_CV_KEY(kCVImageBufferYCbCrMatrix_SMPTE_240M_1995);
MINE_CV_KEY(kCVPixelFormatConstant);MINE_CV_KEY(kCVPixelFormatPlanes);
MINE_CV_KEY(kCVPixelFormatName);MINE_CV_KEY(kCVPixelFormatContainsAlpha);MINE_CV_KEY(kCVPixelFormatContainsRGB);
MINE_CV_KEY(kCVPixelFormatOpenGLCompatibility);
MINE_CV_KEY(kCVPixelFormatContainsYCbCr);MINE_CV_KEY(kCVPixelFormatComponentRange);
MINE_CV_KEY(kCVPixelFormatComponentRange_VideoRange);MINE_CV_KEY(kCVPixelFormatComponentRange_FullRange);
MINE_CV_KEY(kCVPixelFormatBitsPerBlock);MINE_CV_KEY(kCVPixelFormatBlockWidth);MINE_CV_KEY(kCVPixelFormatBlockHeight);
MINE_CV_KEY(kCVPixelFormatBlackBlock);MINE_CV_KEY(kCVPixelFormatHorizontalSubsampling);MINE_CV_KEY(kCVPixelFormatVerticalSubsampling);
#undef MINE_CV_KEY
typedef struct CGColorSpace *CGColorSpaceRef;
CGColorSpaceRef CVImageBufferCreateColorSpaceFromAttachments(CFDictionaryRef attachments);
CGColorSpaceRef CVImageBufferGetColorSpace(CVImageBufferRef image);
CGSize CVImageBufferGetEncodedSize(CVImageBufferRef);
CGRect CVImageBufferGetCleanRect(CVImageBufferRef);
Boolean CVImageBufferIsFlipped(CVImageBufferRef);
int CVYCbCrMatrixGetIntegerCodePointForString(CFStringRef);
int CVColorPrimariesGetIntegerCodePointForString(CFStringRef);
CFStringRef CVColorPrimariesGetStringForIntegerCodePoint(int);
int CVTransferFunctionGetIntegerCodePointForString(CFStringRef);
CFStringRef CVTransferFunctionGetStringForIntegerCodePoint(int);
CFStringRef CVYCbCrMatrixGetStringForIntegerCodePoint(int);
CFTypeID CVPixelBufferGetTypeID(void);
CVPixelBufferRef CVPixelBufferRetain(CVPixelBufferRef);
void CVPixelBufferRelease(CVPixelBufferRef);
CVReturn CVPixelBufferLockBaseAddress(CVPixelBufferRef,CVPixelBufferLockFlags);
CVReturn CVPixelBufferUnlockBaseAddress(CVPixelBufferRef,CVPixelBufferLockFlags);
void *CVPixelBufferGetBaseAddress(CVPixelBufferRef);
void *CVPixelBufferGetBaseAddressOfPlane(CVPixelBufferRef,size_t);
size_t CVPixelBufferGetBytesPerRow(CVPixelBufferRef);
size_t CVPixelBufferGetBytesPerRowOfPlane(CVPixelBufferRef,size_t);
size_t CVPixelBufferGetWidth(CVPixelBufferRef);
size_t CVPixelBufferGetHeight(CVPixelBufferRef);
size_t CVPixelBufferGetWidthOfPlane(CVPixelBufferRef,size_t);
size_t CVPixelBufferGetHeightOfPlane(CVPixelBufferRef,size_t);
size_t CVPixelBufferGetDataSize(CVPixelBufferRef);
size_t CVPixelBufferGetPlaneCount(CVPixelBufferRef);
Boolean CVPixelBufferIsPlanar(CVPixelBufferRef);
OSType CVPixelBufferGetPixelFormatType(CVPixelBufferRef);
IOSurfaceRef CVPixelBufferGetIOSurface(CVPixelBufferRef);
CVBufferRef CVBufferRetain(CVBufferRef);
void CVBufferRelease(CVBufferRef);
CFTypeRef CVBufferCopyAttachment(CVBufferRef,CFStringRef,CVAttachmentMode *);
CFDictionaryRef CVBufferCopyAttachments(CVBufferRef,CVAttachmentMode);
void CVBufferSetAttachment(CVBufferRef,CFStringRef,CFTypeRef,CVAttachmentMode);
void CVBufferSetAttachments(CVBufferRef,CFDictionaryRef,CVAttachmentMode);
void CVBufferRemoveAttachment(CVBufferRef,CFStringRef);
void CVBufferRemoveAllAttachments(CVBufferRef);
void CVBufferPropagateAttachments(CVBufferRef,CVBufferRef);
CFTypeRef CVBufferGetAttachment(CVBufferRef, CFStringRef, CVAttachmentMode *);
CFDictionaryRef CVBufferGetAttachments(CVBufferRef,CVAttachmentMode);
void CVPixelBufferGetExtendedPixels(CVPixelBufferRef, size_t *, size_t *, size_t *, size_t *);
CVReturn CVPixelBufferCreate(CFAllocatorRef,size_t,size_t,OSType,CFDictionaryRef,CVPixelBufferRef *);
CVReturn CVPixelBufferCreateWithBytes(CFAllocatorRef,size_t,size_t,OSType,void *,size_t,
    CVPixelBufferReleaseBytesCallback,void *,CFDictionaryRef,CVPixelBufferRef *);
CVReturn CVPixelBufferCreateWithPlanarBytes(CFAllocatorRef,size_t,size_t,OSType,void *,size_t,size_t,
    void *[],size_t[],size_t[],size_t[],CVPixelBufferReleasePlanarBytesCallback,void *,CFDictionaryRef,CVPixelBufferRef *);
CVReturn CVPixelBufferCreateWithIOSurface(CFAllocatorRef,IOSurfaceRef,CFDictionaryRef,CVPixelBufferRef *);
CFDictionaryRef CVPixelBufferCopyCreationAttributes(CVPixelBufferRef);
CVReturn CVPixelBufferPoolCreate(CFAllocatorRef,CFDictionaryRef,CFDictionaryRef,CVPixelBufferPoolRef *);
CVReturn CVPixelBufferPoolCreatePixelBuffer(CFAllocatorRef,CVPixelBufferPoolRef,CVPixelBufferRef *);
CVReturn CVPixelBufferPoolCreatePixelBufferWithAuxAttributes(CFAllocatorRef,CVPixelBufferPoolRef,CFDictionaryRef,CVPixelBufferRef *);
CFDictionaryRef CVPixelBufferPoolGetPixelBufferAttributes(CVPixelBufferPoolRef);
void CVPixelBufferPoolFlush(CVPixelBufferPoolRef,CVPixelBufferPoolFlushFlags);
CVPixelBufferPoolRef CVPixelBufferPoolRetain(CVPixelBufferPoolRef);
void CVPixelBufferPoolRelease(CVPixelBufferPoolRef);
CFDictionaryRef CVPixelFormatDescriptionCreateWithPixelFormatType(CFAllocatorRef,OSType);
void CVPixelFormatDescriptionRegisterDescriptionWithPixelFormatType(CFDictionaryRef,OSType);
CFArrayRef CVPixelFormatDescriptionArrayCreateWithAllPixelFormatTypes(CFAllocatorRef);
typedef struct __CVOpenGLTextureCache *CVOpenGLTextureCacheRef;
typedef CVImageBufferRef CVOpenGLTextureRef;
CFTypeID CVOpenGLTextureCacheGetTypeID(void);
CVOpenGLTextureCacheRef CVOpenGLTextureCacheRetain(CVOpenGLTextureCacheRef);
void CVOpenGLTextureCacheRelease(CVOpenGLTextureCacheRef);
CFTypeID CVOpenGLTextureGetTypeID(void);
CVReturn CVOpenGLTextureCacheCreate(CFAllocatorRef,CFDictionaryRef,CGLContextObj,CGLPixelFormatObj,
    CFDictionaryRef,CVOpenGLTextureCacheRef *);
CVReturn CVOpenGLTextureCacheCreateTextureFromImage(CFAllocatorRef,CVOpenGLTextureCacheRef,
    CVImageBufferRef,CFDictionaryRef,CVOpenGLTextureRef *);
void CVOpenGLTextureCacheFlush(CVOpenGLTextureCacheRef,CVOptionFlags);
GLenum CVOpenGLTextureGetTarget(CVOpenGLTextureRef);
GLuint CVOpenGLTextureGetName(CVOpenGLTextureRef);
CVOpenGLTextureRef CVOpenGLTextureRetain(CVOpenGLTextureRef);
void CVOpenGLTextureRelease(CVOpenGLTextureRef);
typedef struct __CVMetalTextureCache *CVMetalTextureCacheRef;
typedef CVImageBufferRef CVMetalTextureRef;
extern CFStringRef const kCVMetalTextureCacheMaximumTextureAgeKey,kCVMetalTextureUsage,kCVMetalTextureStorageMode;
CFTypeID CVMetalTextureCacheGetTypeID(void);
CFTypeID CVMetalTextureGetTypeID(void);
#ifdef __OBJC__
CVReturn CVMetalTextureCacheCreate(CFAllocatorRef,CFDictionaryRef,id<MTLDevice>,CFDictionaryRef,CVMetalTextureCacheRef *);
MTLTexture *CVMetalTextureGetTexture(CVMetalTextureRef);
#else
CVReturn CVMetalTextureCacheCreate(CFAllocatorRef,CFDictionaryRef,void *,CFDictionaryRef,CVMetalTextureCacheRef *);
void *CVMetalTextureGetTexture(CVMetalTextureRef);
#endif
CVReturn CVMetalTextureCacheCreateTextureFromImage(CFAllocatorRef,CVMetalTextureCacheRef,CVImageBufferRef,
    CFDictionaryRef,size_t pixelFormat,size_t width,size_t height,size_t planeIndex,CVMetalTextureRef *);
void CVMetalTextureCacheFlush(CVMetalTextureCacheRef,CVOptionFlags);
Boolean CVMetalTextureIsFlipped(CVMetalTextureRef);
void CVMetalTextureGetCleanTexCoords(CVMetalTextureRef,float[2],float[2],float[2],float[2]);
#ifdef __cplusplus
}
#endif
