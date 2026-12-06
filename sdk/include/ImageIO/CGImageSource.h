// SPDX-License-Identifier: MIT -- independently authored ImageIO subset.
#pragma once
#include <CoreFoundation/CoreFoundation.h>
#include <CoreFoundation/CFURL.h>
#include <CoreGraphics/CGImage.h>
#include <ImageIO/CGImageMetadata.h>
typedef struct CGImageSource *CGImageSourceRef;
typedef int32_t CGImageSourceStatus;
enum {
    kCGImageStatusUnexpectedEOF = -5,
    kCGImageStatusInvalidData = -4,
    kCGImageStatusUnknownType = -3,
    kCGImageStatusReadingHeader = -2,
    kCGImageStatusIncomplete = -1,
    kCGImageStatusComplete = 0
};
#ifdef __cplusplus
extern "C" {
#endif
extern const CFStringRef kCGImageSourceShouldAllowFloat;
extern const CFStringRef kCGImageSourceShouldCache;
extern const CFStringRef kCGImageSourceShouldCacheImmediately;
extern const CFStringRef kCGImageSourceTypeIdentifierHint;
extern const CFStringRef kCGImageSourceCreateThumbnailFromImageAlways;
extern const CFStringRef kCGImageSourceCreateThumbnailWithTransform;
extern const CFStringRef kCGImageSourceThumbnailMaxPixelSize;
extern const CFStringRef kCGImageSourceSubsampleFactor;
CFArrayRef CGImageSourceCopyTypeIdentifiers(void);
CGImageSourceRef CGImageSourceCreateWithData(CFDataRef,CFDictionaryRef);
CGImageSourceRef CGImageSourceCreateWithDataProvider(CGDataProviderRef,CFDictionaryRef);
CGImageSourceRef CGImageSourceCreateWithURL(CFURLRef,CFDictionaryRef);
CGImageSourceRef CGImageSourceCreateIncremental(CFDictionaryRef);
void CGImageSourceUpdateData(CGImageSourceRef, CFDataRef, bool final);
CFStringRef CGImageSourceGetType(CGImageSourceRef);
size_t CGImageSourceGetCount(CGImageSourceRef);
CGImageSourceStatus CGImageSourceGetStatus(CGImageSourceRef);
CFDictionaryRef CGImageSourceCopyProperties(CGImageSourceRef,CFDictionaryRef);
CFDictionaryRef CGImageSourceCopyPropertiesAtIndex(CGImageSourceRef,size_t,CFDictionaryRef);
CGImageMetadataRef CGImageSourceCopyMetadataAtIndex(CGImageSourceRef,size_t,CFDictionaryRef);
CGImageRef CGImageSourceCreateImageAtIndex(CGImageSourceRef,size_t,CFDictionaryRef);
CGImageRef CGImageSourceCreateThumbnailAtIndex(CGImageSourceRef,size_t,CFDictionaryRef);
#ifdef __cplusplus
}
#endif
