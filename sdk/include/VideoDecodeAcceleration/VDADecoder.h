/* SPDX-License-Identifier: MIT */
#pragma once
#include <CoreMedia/CoreMedia.h>
#include <CoreVideo/CoreVideo.h>

#ifdef __cplusplus
extern "C" {
#endif

typedef struct OpaqueVDADecoder *VDADecoder;
typedef void (*VDADecoderOutputCallback)(void *, CFDictionaryRef, OSStatus, uint32_t, CVImageBufferRef);

enum {
    kVDADecoderNoErr = 0,
    kVDADecoderHardwareNotSupportedErr = -12470,
    kVDADecoderFormatNotSupportedErr = -12471,
    kVDADecoderConfigurationError = -12472,
    kVDADecoderDecoderFailedErr = -12473,
    kVDADecoderParamErr = -12474,
    kVDADecoderAllocationFailedErr = -12475,
    kVDADecoderDecodeFlags_DontEmitFrame = 1,
    kVDADecoderFlush_EmitFrames = 1,
};

extern const CFStringRef kVDADecoderConfiguration_Height;
extern const CFStringRef kVDADecoderConfiguration_Width;
extern const CFStringRef kVDADecoderConfiguration_SourceFormat;
extern const CFStringRef kVDADecoderConfiguration_avcCData;

OSStatus VDADecoderCreate(CFDictionaryRef, CFDictionaryRef, VDADecoderOutputCallback, void *, VDADecoder *);
OSStatus VDADecoderDecode(VDADecoder, uint32_t, CFTypeRef, CFDictionaryRef);
OSStatus VDADecoderFlush(VDADecoder, uint32_t);
OSStatus VDADecoderDestroy(VDADecoder);

#ifdef __cplusplus
}
#endif
