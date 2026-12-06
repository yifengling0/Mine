/* SPDX-License-Identifier: MIT -- independently authored ImageIO subset. */
#pragma once
#include <CoreFoundation/CoreFoundation.h>

typedef enum __attribute__((enum_extensibility(open))) CGImagePropertyOrientation : uint32_t {
    kCGImagePropertyOrientationUp = 1,
    kCGImagePropertyOrientationUpMirrored = 2,
    kCGImagePropertyOrientationDown = 3,
    kCGImagePropertyOrientationDownMirrored = 4,
    kCGImagePropertyOrientationLeftMirrored = 5,
    kCGImagePropertyOrientationRight = 6,
    kCGImagePropertyOrientationRightMirrored = 7,
    kCGImagePropertyOrientationLeft = 8
} CGImagePropertyOrientation;

#ifdef __cplusplus
extern "C" {
#endif
extern const CFStringRef kCGImagePropertyPixelWidth;
extern const CFStringRef kCGImagePropertyPixelHeight;
extern const CFStringRef kCGImagePropertyOrientation;
extern const CFStringRef kCGImagePropertyHasAlpha;
extern const CFStringRef kCGImagePropertyFileSize;
extern const CFStringRef kCGImagePropertyDPIWidth;
extern const CFStringRef kCGImagePropertyDPIHeight;
extern const CFStringRef kCGImagePropertyExifDictionary;
extern const CFStringRef kCGImagePropertyExifDateTimeOriginal, kCGImagePropertyExifUserComment;
extern const CFStringRef kCGImageProperty8BIMDictionary, kCGImagePropertyCIFFDictionary;
extern const CFStringRef kCGImagePropertyDNGDictionary, kCGImagePropertyExifAuxDictionary;
extern const CFStringRef kCGImagePropertyGPSDictionary, kCGImagePropertyIPTCDictionary;
extern const CFStringRef kCGImagePropertyGPSLatitude, kCGImagePropertyGPSLatitudeRef;
extern const CFStringRef kCGImagePropertyGPSLongitude, kCGImagePropertyGPSLongitudeRef;
extern const CFStringRef kCGImagePropertyTIFFDateTime;
extern const CFStringRef kCGImagePropertyMakerCanonDictionary, kCGImagePropertyMakerNikonDictionary;
extern const CFStringRef kCGImagePropertyMakerAppleDictionary;
extern const CFStringRef kCGImagePropertyPNGDictionary, kCGImagePropertyRawDictionary, kCGImagePropertyTIFFDictionary;
extern const CFStringRef kCGImagePropertyTIFFImageDescription;
extern const CFStringRef kCGImagePropertyColorModel, kCGImagePropertyDepth, kCGImagePropertyProfileName;
extern const CFStringRef kCGImagePropertyAPNGDelayTime, kCGImagePropertyAPNGUnclampedDelayTime;
extern const CFStringRef kCGImagePropertyGIFDictionary;
extern const CFStringRef kCGImagePropertyGIFDelayTime;
extern const CFStringRef kCGImagePropertyGIFUnclampedDelayTime;
extern const CFStringRef kCGImagePropertyGIFLoopCount;
extern const CFStringRef kCGImagePropertyGIFHasGlobalColorMap;
#ifdef __cplusplus
}
#endif
