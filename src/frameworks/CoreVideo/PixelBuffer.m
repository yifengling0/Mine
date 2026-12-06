/* SPDX-License-Identifier: MIT -- owned CPU buffers and lazily mapped decode surfaces. */
#import <CoreVideo/CoreVideo.h>
#import <IOSurface/IOSurface.h>
#import <CoreGraphics/CoreGraphics.h>
#import <mine/media_private.h>
#import <mine/pixel_abi.h>
#import <Foundation/NSObjCRuntime.h>
#import <Foundation/NSNumber.h>
#import <Foundation/NSDictionary.h>
#import <Foundation/NSString.h>
#include <IOKit/IOReturn.h>
#include <mach/mach_time.h>
#include <limits.h>
#include <math.h>
#include <pthread.h>
#include <stdatomic.h>
#include <dlfcn.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#define KEY(name,value) CFStringRef const name=(CFStringRef)@value
KEY(kCVBufferPropagatedAttachmentsKey,"PropagatedAttachments");
KEY(kCVBufferNonPropagatedAttachmentsKey,"NonPropagatedAttachments");
KEY(kCVPixelBufferPoolAllocationThresholdKey,"PoolAllocationThreshold");
KEY(kCVPixelBufferMetalCompatibilityKey,"MetalCompatibility");KEY(kCVPixelBufferOpenGLCompatibilityKey,"OpenGLCompatibility");
KEY(kCVPixelBufferOpenGLTextureCacheCompatibilityKey,"OpenGLTextureCacheCompatibility");
KEY(kCVPixelBufferCGBitmapContextCompatibilityKey,"CGBitmapContextCompatibility");KEY(kCVPixelBufferCGImageCompatibilityKey,"CGImageCompatibility");
KEY(kCVPixelBufferWidthKey,"Width");KEY(kCVPixelBufferHeightKey,"Height");
KEY(kCVPixelBufferPixelFormatTypeKey,"PixelFormatType");KEY(kCVPixelBufferBytesPerRowAlignmentKey,"BytesPerRowAlignment");
KEY(kCVPixelBufferIOSurfacePropertiesKey,"IOSurfaceProperties");KEY(kCVPixelBufferIOSurfaceOpenGLTextureCompatibilityKey,"IOSurfaceOpenGLTextureCompatibility");
KEY(kCVPixelBufferIOSurfaceCoreAnimationCompatibilityKey,"IOSurfaceCoreAnimationCompatibility");
KEY(kCVPixelBufferPoolMinimumBufferCountKey,"MinimumBufferCount");KEY(kCVPixelBufferPoolMaximumBufferAgeKey,"MaximumBufferAge");
KEY(kCVPixelBufferMemoryAllocatorKey,"MemoryAllocator");
KEY(kCVPixelBufferExtendedPixelsLeftKey,"ExtendedPixelsLeft");KEY(kCVPixelBufferExtendedPixelsRightKey,"ExtendedPixelsRight");
KEY(kCVPixelBufferExtendedPixelsTopKey,"ExtendedPixelsTop");KEY(kCVPixelBufferExtendedPixelsBottomKey,"ExtendedPixelsBottom");
KEY(kCVImageBufferChromaLocationTopFieldKey,"CVImageBufferChromaLocationTopField");KEY(kCVImageBufferChromaLocationBottomFieldKey,"CVImageBufferChromaLocationBottomField");
KEY(kCVImageBufferChromaLocation_Left,"Left");KEY(kCVImageBufferChromaLocation_Center,"Center");KEY(kCVImageBufferChromaLocation_TopLeft,"TopLeft");
KEY(kCVImageBufferChromaLocation_Top,"Top");KEY(kCVImageBufferChromaLocation_BottomLeft,"BottomLeft");KEY(kCVImageBufferChromaLocation_Bottom,"Bottom");KEY(kCVImageBufferChromaLocation_DV420,"DV420");
KEY(kCVImageBufferColorPrimaries_ITU_R_709_2,"ITU_R_709_2");KEY(kCVImageBufferColorPrimaries_ITU_R_2020,"ITU_R_2020");
KEY(kCVImageBufferPixelAspectRatioKey,"CVPixelAspectRatio");KEY(kCVImageBufferPixelAspectRatioHorizontalSpacingKey,"HorizontalSpacing");KEY(kCVImageBufferPixelAspectRatioVerticalSpacingKey,"VerticalSpacing");
KEY(kCVImageBufferYCbCrMatrixKey,"CVImageBufferYCbCrMatrix");
KEY(kCVImageBufferYCbCrMatrix_ITU_R_601_4,"ITU_R_601_4");
KEY(kCVImageBufferYCbCrMatrix_ITU_R_709_2,"ITU_R_709_2");
KEY(kCVImageBufferYCbCrMatrix_ITU_R_2020,"ITU_R_2020");
KEY(kCVImageBufferCleanApertureHeightKey,"Height");
KEY(kCVImageBufferCleanApertureHorizontalOffsetKey,"HorizontalOffset");
KEY(kCVImageBufferCleanApertureKey,"CVCleanAperture");
KEY(kCVImageBufferCleanApertureVerticalOffsetKey,"VerticalOffset");
KEY(kCVImageBufferCleanApertureWidthKey,"Width");
KEY(kCVImageBufferColorPrimariesKey,"CVImageBufferColorPrimaries");
KEY(kCVImageBufferColorPrimaries_DCI_P3,"DCI_P3");
KEY(kCVImageBufferColorPrimaries_EBU_3213,"EBU_3213");
KEY(kCVImageBufferColorPrimaries_P22,"P22");
KEY(kCVImageBufferColorPrimaries_P3_D65,"P3_D65");
KEY(kCVImageBufferColorPrimaries_SMPTE_C,"SMPTE_C");
KEY(kCVImageBufferContentLightLevelInfoKey,"ContentLightLevelInfo");
KEY(kCVImageBufferAlphaChannelIsOpaque,"AlphaChannelIsOpaque");
KEY(kCVImageBufferAlphaChannelModeKey,"AlphaChannelMode");
KEY(kCVImageBufferAlphaChannelMode_PremultipliedAlpha,"PremultipliedAlpha");
KEY(kCVImageBufferAlphaChannelMode_StraightAlpha,"StraightAlpha");
KEY(kCVPixelBufferPlaneAlignmentKey,"PlaneAlignment");
KEY(kCVImageBufferFieldCountKey,"FieldCount");
KEY(kCVImageBufferFieldDetailSpatialFirstLineEarly,"SpatialFirstLineEarly");
KEY(kCVImageBufferFieldDetailSpatialFirstLineLate,"SpatialFirstLineLate");
KEY(kCVImageBufferFieldDetailTemporalBottomFirst,"TemporalBottomFirst");
KEY(kCVImageBufferFieldDetailTemporalTopFirst,"TemporalTopFirst");
KEY(kCVImageBufferFieldDetailKey,"FieldDetail");
KEY(kCVImageBufferGammaLevelKey,"CVImageBufferGammaLevel");
KEY(kCVImageBufferMasteringDisplayColorVolumeKey,"MasteringDisplayColorVolume");
KEY(kCVImageBufferTransferFunctionKey,"CVImageBufferTransferFunction");
KEY(kCVImageBufferTransferFunction_ITU_R_2020,"ITU_R_2020");
KEY(kCVImageBufferTransferFunction_ITU_R_2100_HLG,"ITU_R_2100_HLG");
KEY(kCVImageBufferTransferFunction_ITU_R_709_2,"ITU_R_709_2");
KEY(kCVImageBufferTransferFunction_Linear,"Linear");
KEY(kCVImageBufferTransferFunction_SMPTE_240M_1995,"SMPTE_240M_1995");
KEY(kCVImageBufferTransferFunction_SMPTE_ST_2084_PQ,"SMPTE_ST_2084_PQ");
KEY(kCVImageBufferTransferFunction_SMPTE_ST_428_1,"SMPTE_ST_428_1");
KEY(kCVImageBufferTransferFunction_UseGamma,"UseGamma");
KEY(kCVImageBufferTransferFunction_sRGB,"IEC_sRGB");
KEY(kCVImageBufferYCbCrMatrix_SMPTE_240M_1995,"SMPTE_240M_1995");
@class MineCVPoolStorage;
@interface MineCVStorage : NSObject {
@public
    mine_decode_image image;
    void *storage;
    size_t storageSize;
    CFAllocatorRef memoryAllocator;
    CFDictionaryRef creationAttributes;
    pthread_mutex_t mutex;
    BOOL external;
    const void *externalBase;
    void *releaseContext;
    size_t externalPlanes;
    size_t planeWidths[3], planeHeights[3];
    size_t extended[4];
    CVPixelBufferReleaseBytesCallback releaseBytes;
    CVPixelBufferReleasePlanarBytesCallback releasePlanes;
}
@end
@implementation MineCVStorage
- (instancetype)init {if((self=[super init])){if(pthread_mutex_init(&mutex,NULL)){[super dealloc];return nil;}}return self;}
- (void)dealloc {
    mine_decode_image_release(image.frame);
    if (releasePlanes) {
        const void *planes[] = {image.planes[0], image.planes[1], image.planes[2]};
        releasePlanes(releaseContext, externalBase, storageSize, externalPlanes, planes);
    } else if (releaseBytes) releaseBytes(releaseContext, externalBase);
    if (memoryAllocator) CFAllocatorDeallocate(memoryAllocator, storage);
    else free(storage);
    CFRelease(memoryAllocator);
    CFRelease(creationAttributes);
    pthread_mutex_destroy(&mutex);
    [super dealloc];
}
@end
static BOOL map_storage(MineCVStorage *storage,BOOL readOnly) {
 if(!storage)return NO;pthread_mutex_lock(&storage->mutex);BOOL ok=YES;
 if(storage->image.frame){mine_decode_image mapped;ok=mine_decode_image_map(storage->image.frame,&mapped,readOnly?1:0)==0;if(ok)storage->image=mapped;}
 pthread_mutex_unlock(&storage->mutex);return ok;
}
@interface MineCVSurface : IOSurface {
@public MineCVStorage *backing;uint32_t surfaceID;
@private uint32_t readLocks,writeLocks,seed;
}
- (uint32_t)mineSurfaceID;
- (BOOL)mineAllowsPixelSizeCasting;
@end
@implementation MineCVSurface
- (instancetype)init {
    if((self=[super init])){
        static _Atomic uint32_t ids=0x80000001u;
        uint32_t next=atomic_fetch_add_explicit(&ids,1,memory_order_relaxed);
        surfaceID=next?next:atomic_fetch_add_explicit(&ids,1,memory_order_relaxed);
    }
    return self;
}
- (uint32_t)mineSurfaceID { return surfaceID; }
- (BOOL)mineAllowsPixelSizeCasting { return YES; }
- (void)dealloc { [backing release];[super dealloc]; }
@end
@interface NSObject (MineSurfaceCPUAccess)
- (void)mineMarkCPUPixelChanges;
- (uint64_t)mineSurfaceOpenGLCommand;
- (id)mineCopyMetalProducer;
- (void *)mineBeginCVWrite;
- (void)mineEndCVWrite;
- (void)mineWithSharedPixelBytes:(void (^)(const void *, size_t))read;
@end
@interface MineCVPixel : NSObject {
@public MineCVStorage *backing;MineCVSurface *surface;id wrappedSurface;
    CFDictionaryRef lastColorAttachments,lastPrivateColorAttachments;
    CGColorSpaceRef cachedColor;
    CFDictionaryRef attachments,privateAttachments;pthread_mutex_t mutex;unsigned locks,readOnlyLocks;
    MineCVPoolStorage *poolStorage;
    BOOL wroteWrappedSurface;
}
@end
static void recycle_storage(MineCVPoolStorage *,MineCVStorage *,IOSurfaceRef);
@implementation MineCVPixel
- (id)mineCopyMetalProducer {
    pthread_mutex_lock(&mutex);
    id result=nil;
    if(locks==readOnlyLocks && !wroteWrappedSurface &&
       [wrappedSurface respondsToSelector:_cmd])
        result=[wrappedSurface mineCopyMetalProducer];
    pthread_mutex_unlock(&mutex);
    return result;
}
- (void)mineWithSharedPixelBytes:(void (^)(const void *, size_t))read {
    pthread_mutex_lock(&mutex);
    @try {
        if(locks==readOnlyLocks && !wroteWrappedSurface &&
           [wrappedSurface respondsToSelector:_cmd])
            [wrappedSurface mineWithSharedPixelBytes:read];
    } @finally { pthread_mutex_unlock(&mutex); }
}
- (instancetype)init {
    if((self=[super init])) {
        if(pthread_mutex_init(&mutex,NULL)){[super dealloc];return nil;}
        backing=[MineCVStorage new];if(!backing){[self release];return nil;}
    }
    return self;
}
- (void)dealloc {
    CFRelease(lastColorAttachments);CFRelease(lastPrivateColorAttachments);CGColorSpaceRelease(cachedColor);
    if(wroteWrappedSurface)[wrappedSurface mineEndCVWrite];
    if(poolStorage) recycle_storage(poolStorage,backing,(IOSurfaceRef)(surface ?: wrappedSurface));
    [poolStorage release];[wrappedSurface release];[surface release];[backing release];
    CFRelease(attachments);CFRelease(privateAttachments);pthread_mutex_destroy(&mutex);[super dealloc];
}
@end
/* Published attachment dictionaries are snapshots. Mutators copy on write,
 * preserving retained Copy results while sharing the existing pixel mutex. */
static CFMutableDictionaryRef attachment_dictionary(CFDictionaryRef original) {
    CFMutableDictionaryRef copy=CFDictionaryCreateMutable(NULL,0,&kCFTypeDictionaryKeyCallBacks,
                                                         &kCFTypeDictionaryValueCallBacks);
    @try {
        if(copy)for(id key in (NSDictionary *)original)
            CFDictionarySetValue(copy,key,CFDictionaryGetValue(original,key));
    } @catch(id error) { CFRelease(copy);@throw; }
    return copy;
}
static CFMutableDictionaryRef creationAttachments(MineCVPixel *pixel, CFDictionaryRef attributes) {
    if (!attributes) return NULL;
    CFMutableDictionaryRef result=attachment_dictionary(attributes);
    if (!result) return NULL;
    CFDictionaryRef shared=CFDictionaryGetValue(attributes,kCVBufferPropagatedAttachmentsKey);
    CFDictionaryRef private=CFDictionaryGetValue(attributes,kCVBufferNonPropagatedAttachmentsKey);
    if ((shared && ![(id)shared isKindOfClass:NSDictionary.class]) ||
        (private && ![(id)private isKindOfClass:NSDictionary.class])){CFRelease(result);return NULL;}
    CFDictionaryRemoveValue(result,kCVBufferPropagatedAttachmentsKey);
    CFDictionaryRemoveValue(result,kCVBufferNonPropagatedAttachmentsKey);
    for (id key in (id)shared)CFDictionarySetValue(result,key,CFDictionaryGetValue(shared,key));
    if(private) {
        pixel->privateAttachments=attachment_dictionary(private);
        if(!pixel->privateAttachments){CFRelease(result);return NULL;}
        for(id key in (id)private)CFDictionaryRemoveValue(result,key);
    }
    return result;
}
static CFDictionaryRef *attachment_slot(MineCVPixel *pixel,CVAttachmentMode mode) {
    return mode==kCVAttachmentMode_ShouldPropagate?&pixel->attachments:&pixel->privateAttachments;
}
static BOOL attachment_mode(CVAttachmentMode mode) {
    return mode==kCVAttachmentMode_ShouldPropagate||mode==kCVAttachmentMode_ShouldNotPropagate;
}
static void cv_access(const char *api,CVPixelBufferRef value,uint64_t flags,const void *caller){
 if(!getenv("MINE_TRACE_CV_ACCESS"))return;Dl_info d={0};dladdr(caller,&d);const char *image=d.dli_fname?strrchr(d.dli_fname,'/'):NULL;image=image?image+1:(d.dli_fname?d.dli_fname:"unknown");uintptr_t frame=value?((MineCVPixel *)value)->backing->image.frame:0;
 fprintf(stderr,"mine: CV access api=%s flags=%llu frame=%llu caller=%s+0x%llx\n",api,(unsigned long long)flags,(unsigned long long)frame,image,(unsigned long long)((uintptr_t)caller-(uintptr_t)d.dli_fbase));
}
CVPixelBufferRef mine_cv_pixel_from_decode_image(mine_decode_image *image,CFDictionaryRef attachments) {
    if(!image)return NULL;
    const OSType format=image->pixel_format;
    BOOL planar=format==kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange || format==kCVPixelFormatType_420YpCbCr8BiPlanarFullRange ||
        format==kCVPixelFormatType_420YpCbCr10BiPlanarVideoRange || format==kCVPixelFormatType_420YpCbCr10BiPlanarFullRange;
    if((!planar && format!=kCVPixelFormatType_32BGRA) ||
       ((!image->planes[0] || (planar && !image->planes[1])) && !mine_decode_image_hardware(image->frame)))return NULL;
    MineCVPixel *pixel=[MineCVPixel new];if(!pixel)return NULL;
    // The format or source pixel publishes a snapshot. CVBuffer mutators
    // replace the dictionary, so decoded frames can share it until edited.
    pixel->attachments=(CFDictionaryRef)CFRetain(attachments);
    pixel->backing->image=*image;image->frame=0;
    return (CVPixelBufferRef)pixel;
}
CFTypeID CVPixelBufferGetTypeID(void) { return (CFTypeID)MineCVPixel.class; }
CVPixelBufferRef CVPixelBufferRetain(CVPixelBufferRef value) { return (CVPixelBufferRef)CFRetain(value); }
void CVPixelBufferRelease(CVPixelBufferRef value) { CFRelease(value); }
static BOOL metadata_storage(MineCVStorage *storage);
CVReturn CVPixelBufferLockBaseAddress(CVPixelBufferRef value,CVPixelBufferLockFlags flags) { cv_access("CVPixelBufferLockBaseAddress",value,flags,__builtin_return_address(0));
    if(!value || (flags&~kCVPixelBufferLock_ReadOnly))return kCVReturnInvalidArgument;
    MineCVPixel *pixel=(MineCVPixel *)value;
    pthread_mutex_lock(&pixel->mutex);
    if(pixel->locks==UINT_MAX) {
        pthread_mutex_unlock(&pixel->mutex);
        return kCVReturnError;
    }
    // Delay mapping GPU-backed storage until an accessor exposes a CPU address.
    if(!metadata_storage(pixel->backing)) {
        pthread_mutex_unlock(&pixel->mutex);
        return kCVReturnError;
    }
    pixel->locks++;
    if(flags&kCVPixelBufferLock_ReadOnly)pixel->readOnlyLocks++;
    pthread_mutex_unlock(&pixel->mutex);
    return kCVReturnSuccess;
}
CVReturn CVPixelBufferUnlockBaseAddress(CVPixelBufferRef value,CVPixelBufferLockFlags flags) {
    if(!value || (flags&~kCVPixelBufferLock_ReadOnly))return kCVReturnInvalidArgument;
    MineCVPixel *pixel=(MineCVPixel *)value;
    pthread_mutex_lock(&pixel->mutex);
    BOOL readOnly=(flags&kCVPixelBufferLock_ReadOnly)!=0;
    if(readOnly ? !pixel->readOnlyLocks : pixel->locks==pixel->readOnlyLocks) {
        pthread_mutex_unlock(&pixel->mutex);
        return kCVReturnInvalidArgument;
    }
    pixel->locks--;
    if(readOnly)pixel->readOnlyLocks--;
    if(pixel->locks==pixel->readOnlyLocks && pixel->wroteWrappedSurface) {
        [pixel->wrappedSurface mineEndCVWrite];
        pixel->wroteWrappedSurface=NO;
    }
    pthread_mutex_unlock(&pixel->mutex);
    return kCVReturnSuccess;
}
static BOOL metadata_storage(MineCVStorage *storage){
 if(!storage)return NO;pthread_mutex_lock(&storage->mutex);BOOL ok=YES;
 if(storage->image.frame){mine_decode_image metadata;ok=mine_decode_image_info(storage->image.frame,&metadata)==0;if(ok)storage->image=metadata;}
 pthread_mutex_unlock(&storage->mutex);return ok;
}
static BOOL pixel_map(MineCVPixel *pixel,BOOL onlyMetadata){
 if(!pixel)return NO;
 pthread_mutex_lock(&pixel->mutex);
 BOOL readOnly=onlyMetadata||(pixel->locks&&pixel->readOnlyLocks==pixel->locks);
 BOOL ok;
 if(pixel->wrappedSurface&&!onlyMetadata) {
    BOOL beginWrite=!readOnly&&pixel->locks&&!pixel->wroteWrappedSurface;
    void *base=beginWrite?[pixel->wrappedSurface mineBeginCVWrite]:
        IOSurfaceGetBaseAddress((IOSurfaceRef)pixel->wrappedSurface);
    ok=base!=NULL;
    if(ok) {
        if (IOSurfaceGetPlaneCount((IOSurfaceRef)pixel->wrappedSurface)) {
            for (size_t i=0;i<IOSurfaceGetPlaneCount((IOSurfaceRef)pixel->wrappedSurface);i++) {
                pixel->backing->image.planes[i]=IOSurfaceGetBaseAddressOfPlane((IOSurfaceRef)pixel->wrappedSurface,i);
                if(!pixel->backing->image.planes[i])ok=NO;
            }
        } else pixel->backing->image.planes[0]=base;
        if(!readOnly) {
            if(pixel->locks)pixel->wroteWrappedSurface=YES;
            else [(id)pixel->wrappedSurface mineMarkCPUPixelChanges];
        }
    }
 } else ok=onlyMetadata ? metadata_storage(pixel->backing) : map_storage(pixel->backing,readOnly);
 pthread_mutex_unlock(&pixel->mutex);
 return ok;
}
// The existing fixed decode POD already carries three planes. Derive layout
// from its format instead of adding a second backing or changing that ABI.
static size_t storage_planes(OSType format){
 switch(format){
 case kCVPixelFormatType_422YpCbCr8:
 case kCVPixelFormatType_422YpCbCr16:
 case kCVPixelFormatType_4444YpCbCrA8:
 case kCVPixelFormatType_4444YpCbCrA8R:
 case kCVPixelFormatType_4444AYpCbCr16:
 case kCVPixelFormatType_32BGRA:
 case kCVPixelFormatType_32ARGB:
 case kCVPixelFormatType_DisparityFloat16:
 case kCVPixelFormatType_DisparityFloat32:
 case kCVPixelFormatType_DepthFloat16:
 case kCVPixelFormatType_DepthFloat32:return 1;
 case kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange:
 case kCVPixelFormatType_420YpCbCr8BiPlanarFullRange:
 case kCVPixelFormatType_420YpCbCr10BiPlanarVideoRange:
 case kCVPixelFormatType_422YpCbCr10BiPlanarVideoRange:
 case kCVPixelFormatType_420YpCbCr10BiPlanarFullRange:return 2;
 case kCVPixelFormatType_420YpCbCr8Planar:return 3;
 default:return 0;
 }
}
static size_t public_planes(OSType format){size_t count=storage_planes(format);return count>1?count:0;}
static size_t plane_width(const mine_decode_image*image,size_t p){return p?((size_t)image->width+1)/2:image->width;}
static size_t plane_rows(OSType format,size_t plane,size_t rows) {
    return plane && format!=kCVPixelFormatType_422YpCbCr10BiPlanarVideoRange?(rows+1)/2:rows;
}
static size_t plane_height(const mine_decode_image*image,size_t p){return plane_rows(image->pixel_format,p,image->height);}
static size_t plane_element(const mine_decode_image *image,size_t plane){
 switch(image->pixel_format){
 case kCVPixelFormatType_4444AYpCbCr16:return 8;
 case kCVPixelFormatType_4444YpCbCrA8:
 case kCVPixelFormatType_4444YpCbCrA8R:
 case kCVPixelFormatType_32BGRA:
 case kCVPixelFormatType_32ARGB:
 case kCVPixelFormatType_422YpCbCr16:
 case kCVPixelFormatType_DisparityFloat32:
 case kCVPixelFormatType_DepthFloat32:return 4;
 case kCVPixelFormatType_422YpCbCr8:
 case kCVPixelFormatType_DisparityFloat16:
 case kCVPixelFormatType_DepthFloat16:return 2;
 case kCVPixelFormatType_420YpCbCr10BiPlanarVideoRange:
 case kCVPixelFormatType_422YpCbCr10BiPlanarVideoRange:
 case kCVPixelFormatType_420YpCbCr10BiPlanarFullRange:return plane?4:2;
 default:return storage_planes(image->pixel_format)==2 && plane ? 2 : 1;
 }
}
void *CVPixelBufferGetBaseAddress(CVPixelBufferRef value) { cv_access("CVPixelBufferGetBaseAddress",value,0,__builtin_return_address(0));
 if(!value)return NULL;MineCVPixel *pixel=(MineCVPixel *)value;
 if(CVPixelBufferIsPlanar(value))return (void *)pixel->backing->externalBase;
 return pixel_map(pixel,NO)?pixel->backing->image.planes[0]:NULL;
}
void *CVPixelBufferGetBaseAddressOfPlane(CVPixelBufferRef value,size_t p) { cv_access("CVPixelBufferGetBaseAddressOfPlane",value,p,__builtin_return_address(0)); return value&&p<CVPixelBufferGetPlaneCount(value)&&pixel_map((MineCVPixel *)value,NO)?((MineCVPixel *)value)->backing->image.planes[p]:NULL; }
size_t CVPixelBufferGetBytesPerRow(CVPixelBufferRef value) { cv_access("CVPixelBufferGetBytesPerRow",value,0,__builtin_return_address(0));
    if(!value||!pixel_map((MineCVPixel *)value,YES))return 0;
    MineCVStorage *backing=((MineCVPixel *)value)->backing;
    if(backing->externalPlanes && backing->storageSize) {
        size_t height=backing->image.height, total=backing->storageSize;
        return total/height+(total%height!=0);
    }
    return backing->image.strides[0];
}
size_t CVPixelBufferGetBytesPerRowOfPlane(CVPixelBufferRef value,size_t p) { cv_access("CVPixelBufferGetBytesPerRowOfPlane",value,p,__builtin_return_address(0)); return value&&p<CVPixelBufferGetPlaneCount(value)&&pixel_map((MineCVPixel *)value,YES)?((MineCVPixel *)value)->backing->image.strides[p]:0; }
size_t CVPixelBufferGetWidth(CVPixelBufferRef value) { return value?((MineCVPixel *)value)->backing->image.width:0; }
size_t CVPixelBufferGetHeight(CVPixelBufferRef value) { return value?((MineCVPixel *)value)->backing->image.height:0; }
static IOSurfaceRef shared_render_plane(MineCVPixel *pixel,size_t plane) {
    // A shared packed render image has one physical IOSurface plane. Legacy
    // GL/Metal clients use its geometry even though the CV buffer is nonplanar.
    if(!pixel||plane||pixel->backing->image.pixel_format!=kCVPixelFormatType_32BGRA)return NULL;
    id surface=pixel->wrappedSurface;
    return [surface respondsToSelector:@selector(mineSurfaceOpenGLCommand)]&&
        [surface mineSurfaceOpenGLCommand] ? (IOSurfaceRef)surface : NULL;
}
size_t CVPixelBufferGetWidthOfPlane(CVPixelBufferRef value,size_t p) {
    IOSurfaceRef renderPlane=shared_render_plane((MineCVPixel *)value,p);
    if(renderPlane)return IOSurfaceGetWidthOfPlane(renderPlane,0);
    if(!value || p>=CVPixelBufferGetPlaneCount(value))return 0;
    MineCVStorage *backing=((MineCVPixel *)value)->backing;
    return backing->externalPlanes?backing->planeWidths[p]:plane_width(&backing->image,p);
}
size_t CVPixelBufferGetHeightOfPlane(CVPixelBufferRef value,size_t p) {
    IOSurfaceRef renderPlane=shared_render_plane((MineCVPixel *)value,p);
    if(renderPlane)return IOSurfaceGetHeightOfPlane(renderPlane,0);
    if(!value || p>=CVPixelBufferGetPlaneCount(value))return 0;
    MineCVStorage *backing=((MineCVPixel *)value)->backing;
    return backing->externalPlanes?backing->planeHeights[p]:plane_height(&backing->image,p);
}
size_t CVPixelBufferGetDataSize(CVPixelBufferRef value) { cv_access("CVPixelBufferGetDataSize",value,0,__builtin_return_address(0));
 if(!value||!pixel_map((MineCVPixel *)value,YES))return 0;
 MineCVPixel *pixel=(MineCVPixel *)value;
 if(pixel->wrappedSurface)return IOSurfaceGetAllocSize((IOSurfaceRef)pixel->wrappedSurface);
 MineCVStorage *backing=pixel->backing;
 if(backing->storage || backing->external)return backing->storageSize;
 mine_decode_image*image=&backing->image;size_t size=0;
 for(size_t p=0;p<storage_planes(image->pixel_format);p++)size+=(size_t)image->strides[p]*plane_height(image,p);return size;
}
size_t CVPixelBufferGetPlaneCount(CVPixelBufferRef value) {
    if(!value)return 0;
    MineCVStorage *backing=((MineCVPixel *)value)->backing;
    return backing->externalPlanes?:public_planes(backing->image.pixel_format);
}
Boolean CVPixelBufferIsPlanar(CVPixelBufferRef value) { return CVPixelBufferGetPlaneCount(value)!=0; }
OSType CVPixelBufferGetPixelFormatType(CVPixelBufferRef value) { return value?((MineCVPixel *)value)->backing->image.pixel_format:0; }
IOSurfaceRef CVPixelBufferGetIOSurface(CVPixelBufferRef value) {
    if(!value)return NULL;MineCVPixel *pixel=(MineCVPixel *)value;pthread_mutex_lock(&pixel->mutex);
    if(pixel->wrappedSurface){IOSurfaceRef surface=(IOSurfaceRef)pixel->wrappedSurface;pthread_mutex_unlock(&pixel->mutex);return surface;}
    if(!pixel->surface) {
        pixel->surface=[MineCVSurface new];
        if(pixel->surface)pixel->surface->backing=[pixel->backing retain];
    }
    IOSurfaceRef surface=(IOSurfaceRef)pixel->surface;pthread_mutex_unlock(&pixel->mutex);return surface;
}
@interface MineCVSurface (MinePixelPlanes)
- (int)mineGetPixelPlane:(uint32_t)plane bytes:(mine_cv_plane *)out writable:(BOOL)writable;
@end
@implementation MineCVSurface (MinePixelPlanes)
- (int)mineLockExternalSurface:(BOOL)readOnly seed:(uint32_t *)outSeed {
    @synchronized(self) {
        uint32_t *locks = readOnly ? &readLocks : &writeLocks;
        if(*locks==UINT32_MAX) return kIOReturnNoResources;
        if(!map_storage(backing,readOnly)) return kIOReturnCannotLock;
        ++*locks;
        if(outSeed) *outSeed=seed;
    }
    return kIOReturnSuccess;
}
- (int)mineUnlockExternalSurface:(BOOL)readOnly seed:(uint32_t *)outSeed {
    @synchronized(self) {
        uint32_t *locks = readOnly ? &readLocks : &writeLocks;
        if(!*locks) return kIOReturnBadArgument;
        --*locks;
        if(!readOnly) seed++;
        if(outSeed) *outSeed=seed;
    }
    return kIOReturnSuccess;
}
- (uint32_t)mineExternalSurfaceSeed {
    @synchronized(self) { return seed; }
}
- (void *)mineExternalSurfaceBaseAddressOfPlane:(uint32_t)plane {
    @synchronized(self) {
        mine_cv_plane info;
        return [self mineGetPixelPlane:plane bytes:&info writable:writeLocks||!readLocks] ? NULL : (void *)info.data;
    }
}
- (int)mineGetPixelPlane:(uint32_t)plane info:(mine_cv_plane *)out {
    if(!out||!metadata_storage(backing))return -1;
    MineCVStorage *storage=backing;
    pthread_mutex_lock(&storage->mutex);mine_decode_image *image=&storage->image;
    if(plane>=(storage->externalPlanes?:storage_planes(image->pixel_format))){pthread_mutex_unlock(&storage->mutex);return -1;}
    *out=(mine_cv_plane){.data=NULL,.width=storage->externalPlanes?storage->planeWidths[plane]:plane_width(image,plane),
        .height=storage->externalPlanes?storage->planeHeights[plane]:plane_height(image,plane),.bytes_per_row=image->strides[plane],
        .bytes_per_element=plane_element(image,plane),.pixel_format=image->pixel_format};pthread_mutex_unlock(&storage->mutex);return 0;
}
- (int)mineGetPixelPlane:(uint32_t)plane bytes:(mine_cv_plane *)out writable:(BOOL)writable {
    if([self mineGetPixelPlane:plane info:out]||!map_storage(backing,!writable))return -1;
    pthread_mutex_lock(&backing->mutex);
    out->data=backing->image.planes[plane];
    out->bytes_per_row=backing->image.strides[plane];
    pthread_mutex_unlock(&backing->mutex);
    return out->data ? 0 : -1;
}
@end
@interface NSObject (MineSurfacePlaneQueries)
- (int)mineGetPixelPlane:(uint32_t)plane info:(mine_cv_plane *)out;
- (int)mineGetPixelPlane:(uint32_t)plane bytes:(mine_cv_plane *)out writable:(BOOL)writable;
@end
int mine_cv_surface_get_plane_info(IOSurfaceRef value,uint32_t plane,mine_cv_plane *out) {
    id surface=(id)value;
    return [surface respondsToSelector:@selector(mineGetPixelPlane:info:)] ?
        [surface mineGetPixelPlane:plane info:out] : -1;
}
int mine_cv_surface_get_plane(IOSurfaceRef value,uint32_t plane,mine_cv_plane *out) {
    id surface=(id)value;
    return [surface respondsToSelector:@selector(mineGetPixelPlane:bytes:writable:)] ?
        [surface mineGetPixelPlane:plane bytes:out writable:NO] : -1;
}
int mine_cv_surface_get_writable_plane(IOSurfaceRef value,uint32_t plane,mine_cv_plane *out){
    id surface=(id)value;
    return [surface respondsToSelector:@selector(mineGetPixelPlane:bytes:writable:)] ?
        [surface mineGetPixelPlane:plane bytes:out writable:YES] : -1;
}
uintptr_t mine_cv_surface_decode_frame(IOSurfaceRef value){
 if(!value||![(id)value isKindOfClass:MineCVSurface.class])return 0;MineCVStorage *storage=((MineCVSurface *)value)->backing;
 pthread_mutex_lock(&storage->mutex);uintptr_t frame=storage->image.frame;if(frame&&!mine_decode_image_hardware(frame))frame=0;pthread_mutex_unlock(&storage->mutex);return frame;
}
CVBufferRef CVBufferRetain(CVBufferRef value) { return (CVBufferRef)CFRetain(value); }
void CVBufferRelease(CVBufferRef value) { CFRelease(value); }
CGSize CVImageBufferGetEncodedSize(CVImageBufferRef value) {
    if ([(id)value isKindOfClass:MineCVPixel.class])
        return CGSizeMake(CVPixelBufferGetWidth(value),CVPixelBufferGetHeight(value));
    return CGSizeZero;
}
CGRect CVImageBufferGetCleanRect(CVImageBufferRef value) {
    CGSize encoded=CVImageBufferGetEncodedSize(value);
    CGRect full=CGRectMake(0,0,encoded.width,encoded.height);
    if (!encoded.width || !encoded.height) return full;
    id metadata=(id)CVBufferCopyAttachment(value,kCVImageBufferCleanApertureKey,NULL);
    CGRect clean=full;
    if ([metadata isKindOfClass:NSDictionary.class]) {
        NSDictionary *aperture=metadata;
        id w=aperture[(id)kCVImageBufferCleanApertureWidthKey],h=aperture[(id)kCVImageBufferCleanApertureHeightKey];
        id x=aperture[(id)kCVImageBufferCleanApertureHorizontalOffsetKey],y=aperture[(id)kCVImageBufferCleanApertureVerticalOffsetKey];
        if ([w isKindOfClass:NSNumber.class] && [h isKindOfClass:NSNumber.class] &&
            (!x || [x isKindOfClass:NSNumber.class]) && (!y || [y isKindOfClass:NSNumber.class])) {
            double width=[w doubleValue],height=[h doubleValue],dx=[x doubleValue],dy=[y doubleValue];
            if (isfinite(width) && isfinite(height) && isfinite(dx) && isfinite(dy) && width>0 && height>0) {
                clean=CGRectMake((encoded.width-width)/2+dx,(encoded.height-height)/2-dy,width,height);
            }
        }
    }
    [metadata release];
    return clean;
}
Boolean CVImageBufferIsFlipped(CVImageBufferRef value) {
    // CPU and decoded planes use their first row for the top of the image.
    return [(id)value isKindOfClass:MineCVPixel.class];
}

CGColorSpaceRef CVImageBufferGetColorSpace(CVImageBufferRef value) {
    if(![(id)value isKindOfClass:MineCVPixel.class])return NULL;
    MineCVPixel *pixel=(MineCVPixel *)value;
    pthread_mutex_lock(&pixel->mutex);
    @try {
        if(pixel->lastColorAttachments!=pixel->attachments || pixel->lastPrivateColorAttachments!=pixel->privateAttachments) {
            NSMutableDictionary *merged=[NSMutableDictionary dictionary];
            if(pixel->privateAttachments)[merged addEntriesFromDictionary:(NSDictionary *)pixel->privateAttachments];
            if(pixel->attachments)[merged addEntriesFromDictionary:(NSDictionary *)pixel->attachments];
            CGColorSpaceRef explicit=(CGColorSpaceRef)merged[(id)kCVImageBufferCGColorSpaceKey];
            CGColorSpaceRef next=explicit && CFGetTypeID((CFTypeRef)explicit)==CGColorSpaceGetTypeID() ?
                CGColorSpaceRetain(explicit) : CVImageBufferCreateColorSpaceFromAttachments((CFDictionaryRef)merged);
            CGColorSpaceRelease(pixel->cachedColor);pixel->cachedColor=next;
            CFRelease(pixel->lastColorAttachments);pixel->lastColorAttachments=(CFDictionaryRef)CFRetain(pixel->attachments);
            CFRelease(pixel->lastPrivateColorAttachments);pixel->lastPrivateColorAttachments=(CFDictionaryRef)CFRetain(pixel->privateAttachments);
        }
        return pixel->cachedColor;
    } @finally { pthread_mutex_unlock(&pixel->mutex); }
}
CFDictionaryRef CVBufferGetAttachments(CVBufferRef value,CVAttachmentMode mode) {
    if(!attachment_mode(mode)||![(id)value isKindOfClass:MineCVPixel.class])return NULL;
    MineCVPixel *pixel=(MineCVPixel *)value;pthread_mutex_lock(&pixel->mutex);
    CFDictionaryRef result=*attachment_slot(pixel,mode);
    pthread_mutex_unlock(&pixel->mutex);return result;
}
CFDictionaryRef CVBufferCopyAttachments(CVBufferRef value,CVAttachmentMode mode) {
    if(!attachment_mode(mode)||![(id)value isKindOfClass:MineCVPixel.class])return NULL;
    MineCVPixel *pixel=(MineCVPixel *)value;pthread_mutex_lock(&pixel->mutex);
    CFDictionaryRef result=(CFDictionaryRef)CFRetain(*attachment_slot(pixel,mode));
    pthread_mutex_unlock(&pixel->mutex);return result;
}
static CFTypeRef attachment(CVBufferRef value,CFStringRef key,CVAttachmentMode *mode,BOOL copy) {
    if(!key||![(id)value isKindOfClass:MineCVPixel.class])return NULL;
    MineCVPixel *pixel=(MineCVPixel *)value;pthread_mutex_lock(&pixel->mutex);
    CFTypeRef result=NULL;
    @try {
        CVAttachmentMode found=kCVAttachmentMode_ShouldPropagate;
        result=CFDictionaryGetValue(pixel->attachments,key);
        if(!result){found=kCVAttachmentMode_ShouldNotPropagate;result=CFDictionaryGetValue(pixel->privateAttachments,key);}
        if(result){if(copy)CFRetain(result);if(mode)*mode=found;}
    } @finally { pthread_mutex_unlock(&pixel->mutex); }
    return result;
}
CFTypeRef CVBufferGetAttachment(CVBufferRef value,CFStringRef key,CVAttachmentMode *mode) {
    return attachment(value,key,mode,NO);
}
CFTypeRef CVBufferCopyAttachment(CVBufferRef value,CFStringRef key,CVAttachmentMode *mode) {
    return attachment(value,key,mode,YES);
}
void CVBufferSetAttachments(CVBufferRef value,CFDictionaryRef items,CVAttachmentMode mode) {
    if(!attachment_mode(mode)||![(id)value isKindOfClass:MineCVPixel.class]||
       ![(id)items isKindOfClass:NSDictionary.class]||!CFDictionaryGetCount(items))return;
    MineCVPixel *pixel=(MineCVPixel *)value;CFDictionaryRef retired=NULL,retiredOther=NULL;
    CFMutableDictionaryRef next=NULL,nextOther=NULL;
    pthread_mutex_lock(&pixel->mutex);
    @try {
        CFDictionaryRef *slot=attachment_slot(pixel,mode),*other=attachment_slot(pixel,!mode);
        next=attachment_dictionary(*slot);
        nextOther=*other?attachment_dictionary(*other):NULL;
        if(next&&(!*other||nextOther)) {
            for(id key in (NSDictionary *)items) {
                CFDictionarySetValue(next,key,CFDictionaryGetValue(items,key));
                if(nextOther)CFDictionaryRemoveValue(nextOther,key);
            }
            retired=*slot;retiredOther=*other;*slot=next;*other=nextOther;
            next=NULL;nextOther=NULL;
        }
    } @finally {
        pthread_mutex_unlock(&pixel->mutex);
        CFRelease(next);CFRelease(nextOther);CFRelease(retired);CFRelease(retiredOther);
    }
}
void CVBufferSetAttachment(CVBufferRef value,CFStringRef key,CFTypeRef item,CVAttachmentMode mode) {
    if(!key||!item)return;
    const void *keys[]={key},*values[]={item};
    CFDictionaryRef one=CFDictionaryCreate(NULL,keys,values,1,&kCFTypeDictionaryKeyCallBacks,
                                          &kCFTypeDictionaryValueCallBacks);
    if(one){CVBufferSetAttachments(value,one,mode);CFRelease(one);}
}
void CVBufferRemoveAttachment(CVBufferRef value,CFStringRef key) {
    if(!key||![(id)value isKindOfClass:MineCVPixel.class])return;
    MineCVPixel *pixel=(MineCVPixel *)value;CFDictionaryRef retired[2]={NULL,NULL};
    pthread_mutex_lock(&pixel->mutex);
    @try {
        for(CVAttachmentMode mode=0;mode<2;mode++) {
            CFDictionaryRef *slot=attachment_slot(pixel,mode);
            if(!CFDictionaryGetValue(*slot,key))continue;
            CFMutableDictionaryRef next=attachment_dictionary(*slot);
            if(next){CFDictionaryRemoveValue(next,key);retired[mode]=*slot;*slot=next;}
        }
    } @finally {
        pthread_mutex_unlock(&pixel->mutex);CFRelease(retired[0]);CFRelease(retired[1]);
    }
}
void CVBufferRemoveAllAttachments(CVBufferRef value) {
    if(![(id)value isKindOfClass:MineCVPixel.class])return;
    MineCVPixel *pixel=(MineCVPixel *)value;pthread_mutex_lock(&pixel->mutex);
    CFDictionaryRef retired=pixel->attachments,retiredOther=pixel->privateAttachments;
    pixel->attachments=NULL;pixel->privateAttachments=NULL;
    pthread_mutex_unlock(&pixel->mutex);CFRelease(retired);CFRelease(retiredOther);
}
void CVBufferPropagateAttachments(CVBufferRef source,CVBufferRef destination) {
    if(source==destination)return;
    CFDictionaryRef items=CVBufferCopyAttachments(source,kCVAttachmentMode_ShouldPropagate);
    if(items){CVBufferSetAttachments(destination,items,kCVAttachmentMode_ShouldPropagate);CFRelease(items);}
}

void CVPixelBufferGetExtendedPixels(CVPixelBufferRef value, size_t *left, size_t *right,
                                    size_t *top, size_t *bottom) {
    if (!value)
        return;
    const size_t *extended = ((MineCVPixel *)value)->backing->extended;
    if (left) *left = extended[0];
    if (right) *right = extended[1];
    if (top) *top = extended[2];
    if (bottom) *bottom = extended[3];
}
static BOOL pixel_attributes(CFAllocatorRef allocator,CFDictionaryRef attributes) {
    return (!allocator || allocator==kCFAllocatorSystemDefault || allocator==kCFAllocatorMalloc ||
            allocator==kCFAllocatorMallocZone) && (!attributes || [(id)attributes isKindOfClass:NSDictionary.class]);
}
static BOOL pixel_extended(CFDictionaryRef attributes,size_t extended[4]) {
    const CFStringRef keys[]={kCVPixelBufferExtendedPixelsLeftKey,kCVPixelBufferExtendedPixelsRightKey,
        kCVPixelBufferExtendedPixelsTopKey,kCVPixelBufferExtendedPixelsBottomKey};
    for (size_t i=0; i<4; ++i) {
        id number=(id)CFDictionaryGetValue(attributes,keys[i]);
        if (number && ![number isKindOfClass:NSNumber.class]) return NO;
        double value=[number doubleValue];
        if (!isfinite(value) || value<0 || value>16384 || value!=(size_t)value) return NO;
        extended[i]=(size_t)value;
    }
    return YES;
}
static BOOL record_creation(MineCVStorage *backing,CFDictionaryRef attributes) {
    backing->creationAttributes=(CFDictionaryRef)[(NSDictionary *)attributes copy];
    return !attributes || backing->creationAttributes;
}
CFDictionaryRef CVPixelBufferCopyCreationAttributes(CVPixelBufferRef value) {
    if (![(id)value isKindOfClass:MineCVPixel.class]) return NULL;
    MineCVPixel *pixel=(MineCVPixel *)value;
    MineCVStorage *backing=pixel->backing;
    NSMutableDictionary *options=backing->creationAttributes?[(NSDictionary *)backing->creationAttributes mutableCopy]:
        [NSMutableDictionary new];
    options[(id)kCVPixelBufferWidthKey]=@(backing->image.width);
    options[(id)kCVPixelBufferHeightKey]=@(backing->image.height);
    options[(id)kCVPixelBufferPixelFormatTypeKey]=@(backing->image.pixel_format);
    const CFStringRef keys[]={kCVPixelBufferExtendedPixelsLeftKey,kCVPixelBufferExtendedPixelsRightKey,
        kCVPixelBufferExtendedPixelsTopKey,kCVPixelBufferExtendedPixelsBottomKey};
    for (size_t i=0; i<4; ++i)
        if (backing->extended[i] || options[(id)keys[i]]) options[(id)keys[i]]=@(backing->extended[i]);
    if (pixel->wrappedSurface && !options[(id)kCVPixelBufferIOSurfacePropertiesKey])
        options[(id)kCVPixelBufferIOSurfacePropertiesKey]=@{};
    CFDictionaryRef result=(CFDictionaryRef)[options copy];
    [options release];
    return result;
}

static MineCVPixel *new_external(mine_decode_image image,CFDictionaryRef attributes) {
    MineCVPixel *pixel=[MineCVPixel new];
    if (!pixel) return nil;
    @try {
        pixel->backing->image=image;
        pixel->backing->external=YES;
        if (!record_creation(pixel->backing,attributes)) { [pixel release]; return nil; }
        pixel->attachments=creationAttachments(pixel,attributes);
        if (attributes && !pixel->attachments) { [pixel release]; return nil; }
    } @catch (id error) { [pixel release]; @throw; }
    return pixel;
}
CVReturn CVPixelBufferCreateWithBytes(CFAllocatorRef allocator,size_t width,size_t height,OSType type,void *base,
    size_t rowBytes,CVPixelBufferReleaseBytesCallback callback,void *context,CFDictionaryRef attributes,CVPixelBufferRef *out) {
    if (!out) return kCVReturnInvalidArgument;
    *out=NULL;
    if (!base || !pixel_attributes(allocator,attributes)) return kCVReturnInvalidArgument;
    if (!width || !height || width>UINT32_MAX || height>UINT32_MAX) return kCVReturnInvalidSize;
    if (storage_planes(type)!=1) return kCVReturnInvalidPixelFormat;
    mine_decode_image image={.width=width,.height=height,.pixel_format=type,.planes={base}};
    size_t rowMinimum, size;
    size_t storageWidth=(type==kCVPixelFormatType_422YpCbCr8 || type==kCVPixelFormatType_422YpCbCr16) ?
        (width+1)&~(size_t)1 : width;
    if (__builtin_mul_overflow(storageWidth,plane_element(&image,0),&rowMinimum) || rowBytes<rowMinimum ||
        rowBytes>UINT32_MAX || __builtin_mul_overflow(rowBytes,height,&size)) return kCVReturnInvalidSize;
    image.strides[0]=(uint32_t)rowBytes;
    MineCVPixel *pixel=new_external(image,attributes);
    if (!pixel) return kCVReturnAllocationFailed;
    pixel->backing->storageSize=size;
    pixel->backing->externalBase=base;
    pixel->backing->releaseContext=context;
    pixel->backing->releaseBytes=callback;
    *out=(CVPixelBufferRef)pixel;
    return kCVReturnSuccess;
}
CVReturn CVPixelBufferCreateWithPlanarBytes(CFAllocatorRef allocator,size_t width,size_t height,OSType type,void *data,
    size_t dataSize,size_t planes,void *bases[],size_t widths[],size_t heights[],size_t rows[],
    CVPixelBufferReleasePlanarBytesCallback callback,void *context,CFDictionaryRef attributes,CVPixelBufferRef *out) {
    if (!out) return kCVReturnInvalidArgument;
    *out=NULL;
    if (!bases || !widths || !heights || !rows || (!data && dataSize) || !pixel_attributes(allocator,attributes))
        return kCVReturnInvalidArgument;
    if (!width || !height || width>UINT32_MAX || height>UINT32_MAX) return kCVReturnInvalidSize;
    if (!planes || planes!=public_planes(type)) return kCVReturnInvalidPixelFormat;
    mine_decode_image image={.width=width,.height=height,.pixel_format=type};
    uintptr_t end=0;
    if (dataSize && __builtin_add_overflow((uintptr_t)data,dataSize,&end)) return kCVReturnInvalidSize;
    for (size_t p=0; p<planes; ++p) {
        size_t rowMinimum, rowSpan, span;
        if (!bases[p] || widths[p]!=plane_width(&image,p) || heights[p]!=plane_height(&image,p) ||
            __builtin_mul_overflow(widths[p],plane_element(&image,p),&rowMinimum) || rows[p]<rowMinimum ||
            rows[p]>UINT32_MAX || __builtin_mul_overflow(heights[p]-1,rows[p],&rowSpan) ||
            __builtin_add_overflow(rowSpan,rowMinimum,&span)) return kCVReturnInvalidSize;
        uintptr_t plane=(uintptr_t)bases[p];
        if (end && (plane<(uintptr_t)data || plane>=end || span>end-plane)) return kCVReturnInvalidSize;
        image.planes[p]=bases[p];
        image.strides[p]=(uint32_t)rows[p];
    }
    MineCVPixel *pixel=new_external(image,attributes);
    if (!pixel) return kCVReturnAllocationFailed;
    MineCVStorage *backing=pixel->backing;
    backing->storageSize=dataSize;
    backing->externalBase=data;
    backing->externalPlanes=planes;
    memcpy(backing->planeWidths,widths,planes*sizeof(*widths));
    memcpy(backing->planeHeights,heights,planes*sizeof(*heights));
    backing->releaseContext=context;
    backing->releasePlanes=callback;
    *out=(CVPixelBufferRef)pixel;
    return kCVReturnSuccess;
}

static BOOL pixel_alignment(CFDictionaryRef attributes, CFStringRef key, size_t fallback, size_t *result) {
    id number = (id)CFDictionaryGetValue(attributes, key);
    if (number && ![number isKindOfClass:NSNumber.class]) return NO;
    size_t value = number ? [number unsignedIntegerValue] : fallback;
    if (!value || value > 65536 || (value & (value - 1))) return NO;
    *result = value;
    return YES;
}
CVReturn CVPixelBufferCreate(CFAllocatorRef allocator,size_t width,size_t height,OSType type,CFDictionaryRef attributes,CVPixelBufferRef *out) {
    if(!out)return kCVReturnInvalidArgument;*out=NULL;
    if(!pixel_attributes(allocator,attributes) || !width || !height || width>16384 || height>16384 || !storage_planes(type))
        return kCVReturnInvalidArgument;
    id surfaceProperties=(id)CFDictionaryGetValue(attributes,kCVPixelBufferIOSurfacePropertiesKey);
    if(surfaceProperties&&![surfaceProperties isKindOfClass:NSDictionary.class])return kCVReturnInvalidArgument;
    BOOL packedSurface=surfaceProperties&&(type==kCVPixelFormatType_32BGRA||type==kCVPixelFormatType_32ARGB);
    size_t alignment, planeAlignment, extended[4];
    if (!pixel_alignment(attributes,kCVPixelBufferBytesPerRowAlignmentKey,16,&alignment) ||
        !pixel_alignment(attributes,kCVPixelBufferPlaneAlignmentKey,1,&planeAlignment) || !pixel_extended(attributes,extended))
        return kCVReturnInvalidArgument;
    BOOL padding=extended[0]||extended[1]||extended[2]||extended[3];
    CFAllocatorRef memory=(CFAllocatorRef)CFDictionaryGetValue(attributes,kCVPixelBufferMemoryAllocatorKey);
    if (memory && CFGetTypeID(memory)!=CFAllocatorGetTypeID()) return kCVReturnInvalidPixelBufferAttributes;
    if ((packedSurface && (padding || memory)) || (memory && planeAlignment>sizeof(void *)))
        return kCVReturnInvalidPixelBufferAttributes;
    if(packedSurface&&alignment<64)alignment=64;
    mine_decode_image image={.width=width,.height=height,.pixel_format=type};size_t offsets[3]={0},bytes=0;
    for(size_t p=0;p<storage_planes(type);p++){
        size_t left=(extended[0]+!!p)/(p?2:1),right=(extended[1]+!!p)/(p?2:1);
        size_t top=plane_rows(type,p,extended[2]),bottom=plane_rows(type,p,extended[3]);
        size_t element=plane_element(&image,p),storageWidth=left+plane_width(&image,p)+right;
        // Cb and Cr share one packed block for each pair of pixels.
        if(type==kCVPixelFormatType_422YpCbCr8 || type==kCVPixelFormatType_422YpCbCr16)
            storageWidth=(storageWidth+1)&~(size_t)1;
        size_t row=storageWidth*element;
        // The luma and chroma planes share a stride rounded to a chroma pair.
        if(!padding && storage_planes(type)==2)row=((width+1)&~(size_t)1)*plane_element(&image,0);
        row=(row+alignment-1)&~(alignment-1);size_t heightOfPlane=top+plane_height(&image,p)+bottom;
        if (bytes > SIZE_MAX - (planeAlignment - 1)) return kCVReturnInvalidArgument;
        bytes = (bytes + planeAlignment - 1) & ~(planeAlignment - 1);
        if(row>UINT32_MAX || row>SIZE_MAX/heightOfPlane || row*heightOfPlane>SIZE_MAX-bytes)return kCVReturnInvalidArgument;
        offsets[p]=bytes+top*row+left*element;image.strides[p]=(uint32_t)row;bytes+=row*heightOfPlane;
    }
    MineCVPixel *pixel=[MineCVPixel new];if(!pixel)return kCVReturnAllocationFailed;
    if(packedSurface) {
        NSMutableDictionary *properties=[surfaceProperties mutableCopy];
        properties[(id)kIOSurfaceWidth]=@(width);
        properties[(id)kIOSurfaceHeight]=@(height);
        properties[(id)kIOSurfacePixelFormat]=@(type);
        properties[(id)kIOSurfaceBytesPerElement]=@4;
        properties[(id)kIOSurfaceBytesPerRow]=@(image.strides[0]);
        IOSurfaceRef surface=IOSurfaceCreate((CFDictionaryRef)properties);
        [properties release];
        if(!surface){[pixel release];return kCVReturnAllocationFailed;}
        pixel->wrappedSurface=(id)surface;
    } else if (memory) {
        if (bytes>LONG_MAX || !(pixel->backing->storage=CFAllocatorAllocate(memory,(CFIndex)bytes,0))) {
            [pixel release]; return kCVReturnAllocationFailed;
        }
        pixel->backing->memoryAllocator=(CFAllocatorRef)CFRetain(memory);
        memset(pixel->backing->storage,0,bytes);
    } else if (planeAlignment > sizeof(void *)) {
        if (posix_memalign(&pixel->backing->storage,planeAlignment,bytes)) { [pixel release]; return kCVReturnAllocationFailed; }
        memset(pixel->backing->storage,0,bytes);
    } else {
        pixel->backing->storage=calloc(1,bytes);
        if(!pixel->backing->storage){[pixel release];return kCVReturnAllocationFailed;}
    }
    pixel->backing->storageSize=bytes;
    memcpy(pixel->backing->extended,extended,sizeof(extended));
    if(pixel->backing->storage)
        for(size_t p=0;p<storage_planes(type);p++)image.planes[p]=(uint8_t*)pixel->backing->storage+offsets[p];
    pixel->backing->image=image;
    @try {
        if (!record_creation(pixel->backing,attributes)) { [pixel release]; return kCVReturnAllocationFailed; }
        pixel->attachments=creationAttachments(pixel,attributes);
    }
    @catch(id error) { [pixel release];@throw; }
    if(attributes&&!pixel->attachments){[pixel release];return kCVReturnAllocationFailed;}
    *out=(CVPixelBufferRef)pixel;return 0;
}
@interface NSObject (MineSurfacePixels)
- (NSUInteger)minePixelWidth;
- (NSUInteger)minePixelHeight;
- (uint32_t)minePixelFormat;
- (NSUInteger)minePixelBytesPerRow;
- (void *)minePixelBaseAddress;
@end
CVReturn CVPixelBufferCreateWithIOSurface(CFAllocatorRef allocator,IOSurfaceRef surface,CFDictionaryRef attributes,CVPixelBufferRef *out) {
    if(!out)return kCVReturnInvalidArgument;*out=NULL;
    if((allocator && allocator!=kCFAllocatorSystemDefault) || !surface ||
       (attributes&&![(id)attributes isKindOfClass:NSDictionary.class]))return kCVReturnInvalidArgument;
    MineCVPixel *pixel=[MineCVPixel new];if(!pixel)return kCVReturnAllocationFailed;
    if([(id)surface isKindOfClass:MineCVSurface.class]){
        [pixel->backing release];
        pixel->backing=[((MineCVSurface *)surface)->backing retain];
        pixel->surface=(MineCVSurface *)[(id)surface retain];
    }else{
        id object=(id)surface;
        if(![object respondsToSelector:@selector(minePixelWidth)]||![object respondsToSelector:@selector(minePixelHeight)]){
            [pixel release];return kCVReturnInvalidArgument;
        }
        size_t width=[object minePixelWidth],height=[object minePixelHeight];
        OSType type=[object respondsToSelector:@selector(minePixelFormat)]?[object minePixelFormat]:kCVPixelFormatType_32BGRA;
        if(type==0x52474241)type=kCVPixelFormatType_32BGRA;
        if(!width||!height||width>16384||height>16384||!storage_planes(type)){[pixel release];return kCVReturnInvalidArgument;}
        mine_decode_image image={.width=width,.height=height,.pixel_format=type};
        size_t row=[object respondsToSelector:@selector(minePixelBytesPerRow)]?[object minePixelBytesPerRow]:width*4;
        size_t count=IOSurfaceGetPlaneCount(surface);
        if(count!=public_planes(type)){[pixel release];return kCVReturnInvalidArgument;}
        image.strides[0]=(uint32_t)row;
        for(size_t i=0;i<count;i++){
            size_t stride=IOSurfaceGetBytesPerRowOfPlane(surface,i);
            if(IOSurfaceGetWidthOfPlane(surface,i)!=plane_width(&image,i)||IOSurfaceGetHeightOfPlane(surface,i)!=plane_height(&image,i)||
               IOSurfaceGetBytesPerElementOfPlane(surface,i)!=plane_element(&image,i)||stride>UINT32_MAX){[pixel release];return kCVReturnInvalidArgument;}
            image.strides[i]=(uint32_t)stride;
        }
        pixel->backing->storageSize=IOSurfaceGetAllocSize(surface);
        pixel->backing->image=image;
        pixel->wrappedSurface=[object retain];
        @try { if (!record_creation(pixel->backing,attributes)) { [pixel release]; return kCVReturnAllocationFailed; } }
        @catch(id error) { [pixel release]; @throw; }
    }
    @try { pixel->attachments=creationAttachments(pixel,attributes); }
    @catch(id error) { [pixel release];@throw; }
    if(attributes&&!pixel->attachments){[pixel release];return kCVReturnAllocationFailed;}
    *out=(CVPixelBufferRef)pixel;return 0;
}
typedef struct IdlePixel {
    struct IdlePixel *next;
    MineCVStorage *backing;
    uint64_t retiredAt;
} IdlePixel;
@interface MineCVPoolStorage : NSObject {
@public
    IdlePixel *idle;
    size_t idleCount, idleBytes, minimum, checkedOut;
    uint64_t ageLimit;
    BOOL closed;
}
@end

static void release_idle(IdlePixel *items) {
    while (items) {
        IdlePixel *next=items->next;
        [items->backing release];
        free(items);
        items=next;
    }
}
static void flush_idle(MineCVPoolStorage *storage,BOOL all,BOOL close) {
    IdlePixel *retired=NULL;
    uint64_t now=mach_absolute_time();
    @synchronized (storage) {
        if (close) storage->closed=YES;
        IdlePixel **slot=&storage->idle;
        while (*slot) {
            IdlePixel *item=*slot;
            if (all || (storage->ageLimit && storage->idleCount>storage->minimum && now-item->retiredAt>=storage->ageLimit)) {
                *slot=item->next;
                item->next=retired;
                retired=item;
                --storage->idleCount;
                storage->idleBytes-=item->backing->storageSize;
            } else slot=&item->next;
        }
    }
    release_idle(retired);
}
@implementation MineCVPoolStorage
- (void)dealloc { release_idle(idle); [super dealloc]; }
@end

static void recycle_storage(MineCVPoolStorage *pool,MineCVStorage *backing,IOSurfaceRef surface) {
    // IOSurface and Metal users can retain exported storage independently.
    IdlePixel *item=NULL;
    @synchronized (pool) {
        if (pool->checkedOut) --pool->checkedOut;
        if (surface || !backing->storage || backing->storageSize>64u*1024u*1024u) return;
        item=malloc(sizeof(*item));if(!item)return;
        size_t bytes=backing->storageSize;
        if (!pool->closed && pool->idleCount<64 && bytes<=64u*1024u*1024u-pool->idleBytes) {
            *item=(IdlePixel){pool->idle,[backing retain],mach_absolute_time()};
            pool->idle=item;
            ++pool->idleCount;
            pool->idleBytes+=bytes;
            return;
        }
    }
    free(item);
}
static MineCVStorage *take_idle(MineCVPoolStorage *pool, NSNumber *threshold, BOOL *exceeded) {
    flush_idle(pool,NO,NO);
    IdlePixel *item;
    @synchronized (pool) {
        item=pool->idle;
        if (!item && threshold && pool->checkedOut>=threshold.unsignedLongLongValue) {*exceeded=YES;return nil;}
        ++pool->checkedOut;
        if (!item) return nil;
        pool->idle=item->next;
        --pool->idleCount;
        pool->idleBytes-=item->backing->storageSize;
    }
    MineCVStorage *backing=item->backing;
    free(item);
    return backing;
}

@interface MineCVPool : NSObject {
@public
    CFDictionaryRef attributes;
    MineCVPoolStorage *storage;
}
@end
@implementation MineCVPool
- (void)dealloc {
    if (storage) flush_idle(storage,YES,YES);
    [storage release];
    CFRelease(attributes);
    [super dealloc];
}
@end

CVReturn CVPixelBufferPoolCreate(CFAllocatorRef allocator,CFDictionaryRef poolAttributes,CFDictionaryRef attributes,CVPixelBufferPoolRef *out) {
    if (!out) return kCVReturnInvalidArgument;
    *out=NULL;
    if (!attributes || !pixel_attributes(allocator,attributes) || !pixel_attributes(allocator,poolAttributes))
        return kCVReturnInvalidArgument;
    id width=(id)CFDictionaryGetValue(attributes,kCVPixelBufferWidthKey), height=(id)CFDictionaryGetValue(attributes,kCVPixelBufferHeightKey);
    id format=(id)CFDictionaryGetValue(attributes,kCVPixelBufferPixelFormatTypeKey);
    if (![width isKindOfClass:NSNumber.class] || ![height isKindOfClass:NSNumber.class] || ![format isKindOfClass:NSNumber.class] ||
        ![width unsignedIntegerValue] || [width unsignedIntegerValue]>16384 || ![height unsignedIntegerValue] ||
        [height unsignedIntegerValue]>16384 || !storage_planes([format unsignedIntValue])) return kCVReturnInvalidPixelBufferAttributes;
    id minimum=(id)CFDictionaryGetValue(poolAttributes,kCVPixelBufferPoolMinimumBufferCountKey);
    id age=(id)CFDictionaryGetValue(poolAttributes,kCVPixelBufferPoolMaximumBufferAgeKey);
    if ((minimum && ![minimum isKindOfClass:NSNumber.class]) || (age && ![age isKindOfClass:NSNumber.class]))
        return kCVReturnInvalidArgument;
    double seconds=age?[age doubleValue]:1.0;
    if (!isfinite(seconds) || seconds<0 || [minimum doubleValue]<0) return kCVReturnInvalidArgument;
    mach_timebase_info_data_t timebase={1,1};
    mach_timebase_info(&timebase);
    double ticks=seconds*1e9*timebase.denom/timebase.numer;
    MineCVPool *pool=[MineCVPool new];
    if (!pool) return kCVReturnAllocationFailed;
    @try {
        pool->attributes=(CFDictionaryRef)[(NSDictionary *)attributes copy];
        pool->storage=[MineCVPoolStorage new];
        if (!pool->storage || !pool->attributes) { [pool release]; return kCVReturnAllocationFailed; }
        pool->storage->minimum=[minimum unsignedIntegerValue];
        pool->storage->ageLimit=ticks>=UINT64_MAX?UINT64_MAX:seconds && ticks<1?1:(uint64_t)ticks;
    } @catch (id error) { [pool release]; @throw; }
    *out=(CVPixelBufferPoolRef)pool;
    return kCVReturnSuccess;
}
CVReturn CVPixelBufferPoolCreatePixelBuffer(CFAllocatorRef allocator,CVPixelBufferPoolRef pool,CVPixelBufferRef *out) {
    return CVPixelBufferPoolCreatePixelBufferWithAuxAttributes(allocator,pool,NULL,out);
}
CVReturn CVPixelBufferPoolCreatePixelBufferWithAuxAttributes(CFAllocatorRef allocator,CVPixelBufferPoolRef value,CFDictionaryRef auxiliary,CVPixelBufferRef *out) {
    if (!out) return kCVReturnInvalidArgument;
    *out=NULL;
    if (![(id)value isKindOfClass:MineCVPool.class] || !pixel_attributes(allocator,NULL)) return kCVReturnInvalidArgument;
    if(auxiliary && ![(id)auxiliary isKindOfClass:NSDictionary.class])return kCVReturnInvalidArgument;
    NSNumber *threshold=[(NSDictionary *)auxiliary objectForKey:(id)kCVPixelBufferPoolAllocationThresholdKey];
    if(threshold && (![threshold isKindOfClass:NSNumber.class] || threshold.doubleValue<0 ||
       !isfinite(threshold.doubleValue) || floor(threshold.doubleValue)!=threshold.doubleValue))return kCVReturnInvalidArgument;
    MineCVPool *pool=(MineCVPool *)value;
    CFDictionaryRef attrs=pool->attributes;
    BOOL exceeded=NO;
    MineCVStorage *backing=take_idle(pool->storage,threshold,&exceeded);
    if(exceeded)return kCVReturnWouldExceedAllocationThreshold;
    @try {
    if (!backing) {
        CVReturn status=CVPixelBufferCreate(allocator,[(id)CFDictionaryGetValue(attrs,kCVPixelBufferWidthKey) unsignedIntegerValue],
            [(id)CFDictionaryGetValue(attrs,kCVPixelBufferHeightKey) unsignedIntegerValue],
            [(id)CFDictionaryGetValue(attrs,kCVPixelBufferPixelFormatTypeKey) unsignedIntValue],attrs,out);
        if (status) return status;
    } else {
        MineCVPixel *pixel=[MineCVPixel new];
        if (!pixel) { [backing release]; return kCVReturnAllocationFailed; }
        [pixel->backing release];
        pixel->backing=backing;
        memset(backing->storage,0,backing->storageSize);
        @try { pixel->attachments=creationAttachments(pixel,attrs); }
        @catch (id error) { [pixel release]; @throw; }
        if (!pixel->attachments) { [pixel release]; return kCVReturnAllocationFailed; }
        *out=(CVPixelBufferRef)pixel;
    }
    ((MineCVPixel *)*out)->poolStorage=[pool->storage retain];
    return kCVReturnSuccess;
    } @finally {
        if (!*out) @synchronized(pool->storage) {--pool->storage->checkedOut;}
    }
}
CFDictionaryRef CVPixelBufferPoolGetPixelBufferAttributes(CVPixelBufferPoolRef value) {
    return [(id)value isKindOfClass:MineCVPool.class] ? ((MineCVPool *)value)->attributes : NULL;
}
void CVPixelBufferPoolFlush(CVPixelBufferPoolRef value,CVPixelBufferPoolFlushFlags flags) {
    if ([(id)value isKindOfClass:MineCVPool.class])
        flush_idle(((MineCVPool *)value)->storage,(flags&kCVPixelBufferPoolFlushExcessBuffers)!=0,NO);
}
CVPixelBufferPoolRef CVPixelBufferPoolRetain(CVPixelBufferPoolRef value) { return (CVPixelBufferPoolRef)CFRetain(value); }
void CVPixelBufferPoolRelease(CVPixelBufferPoolRef value) { CFRelease(value); }

CVReturn mine_cv_pixel_transfer_nv12(CVPixelBufferRef source,CVPixelBufferRef destination) {
    if(![(id)source isKindOfClass:MineCVPixel.class] || ![(id)destination isKindOfClass:MineCVPixel.class])return kCVReturnInvalidArgument;
    MineCVPixel *src=(MineCVPixel *)source,*dst=(MineCVPixel *)destination;
    MineCVPixel *first=(uintptr_t)src<(uintptr_t)dst?src:dst,*second=first==src?dst:src;
    pthread_mutex_lock(&first->mutex);if(second!=first)pthread_mutex_lock(&second->mutex);
    CFDictionaryRef retired=NULL;CVReturn result=0;mine_decode_image *a=&src->backing->image,*b=&dst->backing->image;
    size_t width=a->width,height=a->height,chromaWidth=((width+1)/2)*2,chromaHeight=(height+1)/2;
    @try {
    // This initial path makes no resizing, range or color-matrix changes.
    if(a->pixel_format!=kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange || b->pixel_format!=a->pixel_format ||
       width!=b->width || height!=b->height)result=kCVReturnError;
    else if(!map_storage(src->backing,YES)||!map_storage(dst->backing,NO))result=kCVReturnError;
    else if(!width || !height || !a->planes[0] || !a->planes[1] || !b->planes[0] || !b->planes[1] ||
            a->strides[0]<width || a->strides[1]<chromaWidth || b->strides[0]<width || b->strides[1]<chromaWidth)result=kCVReturnInvalidArgument;
    else if(src!=dst) {
        CFDictionaryRef copied=src->attachments?attachment_dictionary(src->attachments):NULL;
        if(src->attachments && !copied)result=kCVReturnAllocationFailed;
        else {
            for(size_t y=0;y<height;y++)memcpy(b->planes[0]+y*b->strides[0],a->planes[0]+y*a->strides[0],width);
            for(size_t y=0;y<chromaHeight;y++)memcpy(b->planes[1]+y*b->strides[1],a->planes[1]+y*a->strides[1],chromaWidth);
            // Apple's default replaces destination metadata. Since size/format
            // are unchanged, source metadata describes the copied image as-is.
            retired=dst->attachments;dst->attachments=copied;
        }
    }
    } @finally {
        if(second!=first)pthread_mutex_unlock(&second->mutex);
        pthread_mutex_unlock(&first->mutex);CFRelease(retired);
    }
    return result;
}
