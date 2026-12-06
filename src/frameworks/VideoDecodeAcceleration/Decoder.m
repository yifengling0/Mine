/* SPDX-License-Identifier: MIT */
#import <Foundation/Foundation.h>
#import <VideoDecodeAcceleration/VDADecoder.h>
#import <VideoToolbox/VideoToolbox.h>

const CFStringRef kVDADecoderConfiguration_Height = CFSTR("height");
const CFStringRef kVDADecoderConfiguration_Width = CFSTR("width");
const CFStringRef kVDADecoderConfiguration_SourceFormat = CFSTR("format");
const CFStringRef kVDADecoderConfiguration_avcCData = CFSTR("avcC");

@interface MineVDADecoder : NSObject {
@public
    VTDecompressionSessionRef session;
    CMVideoFormatDescriptionRef format;
    VDADecoderOutputCallback callback;
    void *context;
    NSMutableDictionary *frames;
    uintptr_t nextFrame;
    BOOL discard;
    BOOL closed;
}
@end

@implementation MineVDADecoder
- (void)dealloc {
    if (session) {
        VTDecompressionSessionInvalidate(session);
        CFRelease(session);
    }
    CFRelease(format);
    [frames release];
    [super dealloc];
}
@end

static OSStatus decodeStatus(OSStatus status) {
    switch (status) {
    case 0: return kVDADecoderNoErr;
    case kVTParameterErr: return kVDADecoderParamErr;
    case kVTAllocationFailedErr: return kVDADecoderAllocationFailedErr;
    case kVTCouldNotFindVideoDecoderErr: return kVDADecoderHardwareNotSupportedErr;
    case kVTVideoDecoderUnsupportedDataFormatErr: return kVDADecoderFormatNotSupportedErr;
    default: return kVDADecoderDecoderFailedErr;
    }
}

static void decoded(void *context, void *frame, OSStatus status, VTDecodeInfoFlags flags,
                    CVImageBufferRef image, CMTime presentationTime, CMTime duration) {
    (void)presentationTime;
    (void)duration;
    MineVDADecoder *decoder = (MineVDADecoder *)context;
    NSNumber *key = @((uintptr_t)frame);
    id info = [[decoder->frames objectForKey:key] retain];
    if (!info) return;
    [decoder->frames removeObjectForKey:key];
    if (!decoder->closed) {
        if (decoder->discard) {
            flags |= kVTDecodeInfo_FrameDropped;
            image = NULL;
        }
        decoder->callback(decoder->context, info == NSNull.null ? NULL : (CFDictionaryRef)info,
                          decodeStatus(status), flags, image);
    }
    [info release];
}

OSStatus VDADecoderCreate(CFDictionaryRef configuration, CFDictionaryRef attributes,
                         VDADecoderOutputCallback callback, void *context, VDADecoder *out) {
    if (!out) return kVDADecoderParamErr;
    *out = NULL;
    if (!callback || ![(id)configuration isKindOfClass:NSDictionary.class]) return kVDADecoderParamErr;
    NSDictionary *values = (NSDictionary *)configuration;
    NSNumber *width = values[(id)kVDADecoderConfiguration_Width];
    NSNumber *height = values[(id)kVDADecoderConfiguration_Height];
    NSNumber *source = values[(id)kVDADecoderConfiguration_SourceFormat];
    NSData *avcC = values[(id)kVDADecoderConfiguration_avcCData];
    if (![width isKindOfClass:NSNumber.class] || ![height isKindOfClass:NSNumber.class] ||
        ![source isKindOfClass:NSNumber.class] || ![avcC isKindOfClass:NSData.class] ||
        width.longLongValue <= 0 || width.longLongValue > INT32_MAX ||
        height.longLongValue <= 0 || height.longLongValue > INT32_MAX || avcC.length < 7)
        return kVDADecoderConfigurationError;
    if (source.unsignedIntValue != kCMVideoCodecType_H264) return kVDADecoderFormatNotSupportedErr;

    MineVDADecoder *decoder = [MineVDADecoder new];
    if (!decoder) return kVDADecoderAllocationFailedErr;
    decoder->frames = [NSMutableDictionary new];
    decoder->callback = callback;
    decoder->context = context;
    NSDictionary *extensions = @{(id)kCMFormatDescriptionExtension_SampleDescriptionExtensionAtoms: @{@"avcC": avcC}};
    OSStatus status = CMVideoFormatDescriptionCreate(NULL, kCMVideoCodecType_H264, width.intValue, height.intValue,
                                                     (CFDictionaryRef)extensions, &decoder->format);
    if (status) { [decoder release]; return kVDADecoderConfigurationError; }

    VTDecompressionOutputCallbackRecord record = {decoded, decoder};
    NSDictionary *spec = @{(id)kVTVideoDecoderSpecification_RequireHardwareAcceleratedVideoDecoder: @YES};
    status = VTDecompressionSessionCreate(NULL, decoder->format, (CFDictionaryRef)spec, attributes,
                                         &record, &decoder->session);
    if (status) { [decoder release]; return decodeStatus(status); }
    *out = (VDADecoder)decoder;
    return kVDADecoderNoErr;
}

OSStatus VDADecoderDecode(VDADecoder value, uint32_t flags, CFTypeRef buffer, CFDictionaryRef frameInfo) {
    MineVDADecoder *decoder = (MineVDADecoder *)value;
    if (!decoder || ![(id)buffer isKindOfClass:NSData.class] || (flags & ~kVDADecoderDecodeFlags_DontEmitFrame))
        return kVDADecoderParamErr;
    NSData *data = (NSData *)buffer;
    size_t length = data.length;
    if (!length) return kVDADecoderParamErr;

    [decoder retain];
    OSStatus status = kVTInvalidSessionErr;
    @synchronized (decoder) {
        if (!decoder->closed) {
            CMBlockBufferRef block = NULL;
            CMSampleBufferRef sample = NULL;
            status = CMBlockBufferCreateWithMemoryBlock(NULL, (void *)data.bytes, length, kCFAllocatorNull,
                                                       NULL, 0, length, 0, &block);
            if (!status) status = CMSampleBufferCreateReady(NULL, block, decoder->format, 1, 0, NULL, 1, &length, &sample);
            if (!status) {
                uintptr_t frame = ++decoder->nextFrame;
                NSNumber *key = @(frame);
                [decoder->frames setObject:(id)frameInfo ?: NSNull.null forKey:key];
                VTDecodeFrameFlags decodeFlags = flags ? kVTDecodeFrame_DoNotOutputFrame : 0;
                status = VTDecompressionSessionDecodeFrame(decoder->session, sample, decodeFlags, (void *)frame, NULL);
                if (status) [decoder->frames removeObjectForKey:key];
            }
            CFRelease(sample);
            CFRelease(block);
        }
    }
    [decoder release];
    return decodeStatus(status);
}

OSStatus VDADecoderFlush(VDADecoder value, uint32_t flags) {
    MineVDADecoder *decoder = (MineVDADecoder *)value;
    if (!decoder || (flags & ~kVDADecoderFlush_EmitFrames)) return kVDADecoderParamErr;
    [decoder retain];
    OSStatus status = kVTInvalidSessionErr;
    @synchronized (decoder) {
        if (!decoder->closed) {
            BOOL previous = decoder->discard;
            decoder->discard = !(flags & kVDADecoderFlush_EmitFrames);
            status = VTDecompressionSessionWaitForAsynchronousFrames(decoder->session);
            decoder->discard = previous;
        }
    }
    [decoder release];
    return decodeStatus(status);
}

OSStatus VDADecoderDestroy(VDADecoder value) {
    MineVDADecoder *decoder = (MineVDADecoder *)value;
    if (!decoder) return kVDADecoderParamErr;
    @synchronized (decoder) {
        if (decoder->closed) return kVDADecoderParamErr;
        decoder->closed = YES;
        VTDecompressionSessionInvalidate(decoder->session);
    }
    [decoder release];
    return kVDADecoderNoErr;
}
