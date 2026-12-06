/* SPDX-License-Identifier: MIT -- independently authored ImageIO subset. */
#pragma once
#include <CoreFoundation/CoreFoundation.h>
#include <CoreGraphics/CGImage.h>
typedef struct CGImageDestination *CGImageDestinationRef;
#include <ImageIO/CGImageSource.h>
#ifdef __cplusplus
extern "C" {
#endif
CGImageDestinationRef CGImageDestinationCreateWithData(CFMutableDataRef,CFStringRef,size_t,CFDictionaryRef);
CGImageDestinationRef CGImageDestinationCreateWithURL(CFURLRef,CFStringRef,size_t,CFDictionaryRef);
CFArrayRef CGImageDestinationCopyTypeIdentifiers(void);
extern const CFStringRef kCGImageDestinationLossyCompressionQuality;
extern const CFStringRef kCGImageDestinationBackgroundColor;
extern const CFStringRef kCGImageDestinationEmbedThumbnail, kCGImageDestinationImageMaxPixelSize;
void CGImageDestinationSetProperties(CGImageDestinationRef,CFDictionaryRef);
void CGImageDestinationAddImage(CGImageDestinationRef,CGImageRef,CFDictionaryRef);
void CGImageDestinationAddImageAndMetadata(CGImageDestinationRef,CGImageRef,CGImageMetadataRef,CFDictionaryRef);
void CGImageDestinationAddImageFromSource(CGImageDestinationRef,CGImageSourceRef,size_t,CFDictionaryRef);
Boolean CGImageDestinationFinalize(CGImageDestinationRef);
#ifdef __cplusplus
}
#endif
