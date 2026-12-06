// SPDX-License-Identifier: MIT
#import <AVFoundation/AVFoundation.h>
#import <VideoToolbox/VideoToolbox.h>
#include "prores_4444_fixture.h"
#include <stdio.h>
#include <string.h>

enum { frames = 4, fps = 24, height = 79 };

#define CHECK(test) do { if (!(test)) { \
    fprintf(stderr, "VT ProRes line %d: %s\n", __LINE__, #test); return 1; \
} } while (0)

typedef struct {
    AVAssetWriter *writer;
    AVAssetWriterInput *input;
    CMVideoCodecType codec;
    int width, depth;
    unsigned count;
    BOOL failed;
    CMSampleBufferRef first;
} Callback;

static void output(void *context, void *frame, OSStatus result, VTEncodeInfoFlags flags, CMSampleBufferRef sample) {
    Callback *state = context;
    CMFormatDescriptionRef format = sample ? CMSampleBufferGetFormatDescription(sample) : NULL;
    CMVideoDimensions size = CMVideoFormatDescriptionGetDimensions(format);
    NSNumber *depth = (NSNumber *)CMFormatDescriptionGetExtension(format, kCMFormatDescriptionExtension_Depth);
    CMTime pts = CMTimeMake(state->count, fps);
    BOOL valid = !result && !flags && sample && CMSampleBufferDataIsReady(sample) &&
        (uintptr_t)frame == state->count + 1 && size.width == state->width && size.height == height &&
        CMFormatDescriptionGetMediaSubType(format) == state->codec && [depth intValue] == state->depth &&
        CMTimeCompare(CMSampleBufferGetPresentationTimeStamp(sample), pts) == 0 &&
        CMTimeCompare(CMSampleBufferGetDecodeTimeStamp(sample), pts) == 0 &&
        CMTimeCompare(CMSampleBufferGetDuration(sample), CMTimeMake(1, fps)) == 0;
    NSArray *attachments = (NSArray *)CMSampleBufferGetSampleAttachmentsArray(sample, NO);
    valid = valid && attachments.count == 1 &&
        ![attachments.firstObject[(id)kCMSampleAttachmentKey_NotSync] boolValue];
    CMBlockBufferRef bytes = CMSampleBufferGetDataBuffer(sample);
    char atom[4] = {0};
    valid = valid && bytes && CMBlockBufferGetDataLength(bytes) > 28 &&
        !CMBlockBufferCopyDataBytes(bytes, 4, sizeof(atom), atom) && !memcmp(atom, "icpf", sizeof(atom));
    if (valid && !state->count) {
        state->first = (CMSampleBufferRef)CFRetain(sample);
        state->input = [AVAssetWriterInput assetWriterInputWithMediaType:AVMediaTypeVideo
                                           outputSettings:nil sourceFormatHint:format];
        valid = state->input && [state->writer canAddInput:state->input];
        if (valid) {
            state->input.mediaTimeScale = 24000;
            [state->writer addInput:state->input];
            valid = [state->writer startWriting];
            if (valid) [state->writer startSessionAtSourceTime:kCMTimeZero];
        }
    }
    if (valid) valid = state->input.readyForMoreMediaData && [state->input appendSampleBuffer:sample];
    if (!valid) {
        fprintf(stderr, "VT ProRes callback %u, encoder status %d, writer %s\n", state->count, result,
                state->writer.error.description.UTF8String ?: "none");
        state->failed = YES;
    } else {
        ++state->count;
    }
}

static void fill422(CVPixelBufferRef buffer, BOOL packed, unsigned frame, unsigned width) {
    for (unsigned y = 0; y < height; ++y) {
        uint16_t *luma = packed ?
            (uint16_t *)((uint8_t *)CVPixelBufferGetBaseAddress(buffer) + y * CVPixelBufferGetBytesPerRow(buffer)) :
            (uint16_t *)((uint8_t *)CVPixelBufferGetBaseAddressOfPlane(buffer, 0) +
                         y * CVPixelBufferGetBytesPerRowOfPlane(buffer, 0));
        uint16_t *chroma = packed ? NULL :
            (uint16_t *)((uint8_t *)CVPixelBufferGetBaseAddressOfPlane(buffer, 1) +
                         y * CVPixelBufferGetBytesPerRowOfPlane(buffer, 1));
        for (unsigned pair = 0; pair < width / 2; ++pair) {
            unsigned first = (120 + 2 * pair + y + 3 * frame) << 6;
            unsigned cb = (320 + 2 * pair + y + 2 * frame) << 6;
            unsigned cr = (640 - pair - 2 * y - 3 * frame) << 6;
            if (packed) {
                luma[4 * pair] = cb; luma[4 * pair + 1] = first;
                luma[4 * pair + 2] = cr; luma[4 * pair + 3] = first + 64;
            } else {
                luma[2 * pair] = first; luma[2 * pair + 1] = first + 64;
                chroma[2 * pair] = cb; chroma[2 * pair + 1] = cr;
            }
        }
    }
}

int main(int argc, char **argv) {
    if (argc != 4 || strlen(argv[1]) != 4) return 2;
    CMVideoCodecType codec = ((uint32_t)(uint8_t)argv[1][0] << 24) |
        ((uint32_t)(uint8_t)argv[1][1] << 16) | ((uint32_t)(uint8_t)argv[1][2] << 8) | (uint8_t)argv[1][3];
    BOOL alpha = codec == kCMVideoCodecType_AppleProRes4444 || codec == kCMVideoCodecType_AppleProRes4444XQ;
    BOOL bgra = !strcmp(argv[2], "bgra");
    BOOL v216 = !strcmp(argv[2], "v216");
    BOOL x422 = !strcmp(argv[2], "x422");
    BOOL y416 = !strcmp(argv[2], "y416");
    if (!bgra && !v216 && !x422 && !y416) return 2;
    unsigned width = alpha ? 127 : 128;
    OSType pixel = bgra ? kCVPixelFormatType_32BGRA : v216 ? kCVPixelFormatType_422YpCbCr16 :
        x422 ? kCVPixelFormatType_422YpCbCr10BiPlanarVideoRange : kCVPixelFormatType_4444AYpCbCr16;
    @autoreleasepool {
        NSString *encoderID = [NSString stringWithFormat:@"org.mine.prores.%s", argv[1]];
        CFArrayRef list = NULL;
        CHECK(!VTCopyVideoEncoderList(NULL, &list));
        BOOL listed = NO;
        for (NSDictionary *entry in (NSArray *)list)
            if ([entry[(id)kVTVideoEncoderList_EncoderID] isEqual:encoderID]) {
                CHECK(!listed && [entry[(id)kVTVideoEncoderList_CodecType] unsignedIntValue] == codec &&
                      entry[(id)kVTVideoEncoderList_IsHardwareAccelerated] &&
                      ![entry[(id)kVTVideoEncoderList_IsHardwareAccelerated] boolValue]);
                listed = YES;
            }
        CFRelease(list);
        CHECK(listed);
        NSDictionary *attributes = @{
            (id)kCVPixelBufferPixelFormatTypeKey:@(pixel),
            (id)kCVPixelBufferWidthKey:@(width), (id)kCVPixelBufferHeightKey:@(height),
        };
        NSDictionary *hardware = @{(id)kVTVideoEncoderSpecification_RequireHardwareAcceleratedVideoEncoder:@YES,
                                   (id)kVTVideoEncoderSpecification_EncoderID:encoderID};
        VTCompressionSessionRef session = NULL;
        CHECK(VTCompressionSessionCreate(NULL, width, height, codec, (CFDictionaryRef)hardware,
              (CFDictionaryRef)attributes, NULL, output, NULL, &session) == kVTCouldNotFindVideoEncoderErr && !session);
        NSDictionary *software = @{(id)kVTVideoEncoderSpecification_EnableHardwareAcceleratedVideoEncoder:@NO,
                                   (id)kVTVideoEncoderSpecification_EncoderID:encoderID};
        if (codec == kCMVideoCodecType_AppleProRes422 || codec == kCMVideoCodecType_AppleProRes4444XQ)
            software = nil;
        Callback state = {.codec=codec, .width=(int)width, .depth=alpha?32:24};
        state.writer = [AVAssetWriter assetWriterWithURL:[NSURL fileURLWithPath:[NSString stringWithUTF8String:argv[3]]]
                                               fileType:AVFileTypeQuickTimeMovie error:NULL];
        CHECK(state.writer && !VTCompressionSessionCreate(NULL, width, height, codec, (CFDictionaryRef)software,
              (CFDictionaryRef)attributes, NULL, output, &state, &session));
        CFTypeRef property = NULL;
        CHECK(!VTSessionCopyProperty(session, kVTCompressionPropertyKey_NumberOfPendingFrames, NULL, &property) &&
              [(NSNumber *)property intValue] == 0);
        CFRelease(property);
        CHECK(VTSessionSetProperty(session, kVTCompressionPropertyKey_NumberOfPendingFrames,
                                   (CFTypeRef)@1) == kVTPropertyReadOnlyErr);
        CHECK(!VTSessionCopyProperty(session, kVTCompressionPropertyKey_EncoderID, NULL, &property) &&
              [(id)property isEqual:encoderID]);
        CFRelease(property);
        CHECK(!VTSessionSetProperty(session, kVTCompressionPropertyKey_ExpectedFrameRate, (CFTypeRef)@(fps)));
        CHECK(!VTSessionSetProperty(session, kVTCompressionPropertyKey_AllowFrameReordering, kCFBooleanFalse));
        CHECK(VTSessionSetProperty(session, kVTCompressionPropertyKey_AllowFrameReordering, kCFBooleanTrue) ==
              kVTPropertyNotSupportedErr);
        CHECK(!VTSessionSetProperty(session, kVTCompressionPropertyKey_ColorPrimaries, kCVImageBufferColorPrimaries_ITU_R_709_2));
        CHECK(!VTSessionSetProperty(session, kVTCompressionPropertyKey_TransferFunction, kCVImageBufferTransferFunction_ITU_R_709_2));
        CHECK(!VTSessionSetProperty(session, kVTCompressionPropertyKey_YCbCrMatrix, kCVImageBufferYCbCrMatrix_ITU_R_709_2));
        CHECK(!VTCompressionSessionPrepareToEncodeFrames(session));
        CHECK(!VTSessionCopyProperty(session, kVTCompressionPropertyKey_UsingHardwareAcceleratedVideoEncoder, NULL, &property) &&
              CFEqual(property, kCFBooleanFalse));
        CFRelease(property);
        CVPixelBufferRef buffer = NULL;
        CVPixelBufferPoolRef pool = VTCompressionSessionGetPixelBufferPool(session);
        CHECK(pool && !CVPixelBufferPoolCreatePixelBuffer(NULL, pool, &buffer));
        CHECK(CVPixelBufferGetPixelFormatType(buffer) == pixel);
        for (unsigned i = 0; i < frames; ++i) {
            CHECK(!CVPixelBufferLockBaseAddress(buffer, 0));
            if (bgra || y416) fillProRes4444Source(buffer, i, y416, width, height);
            else fill422(buffer, v216, i, width);
            CHECK(!CVPixelBufferUnlockBaseAddress(buffer, 0));
            VTEncodeInfoFlags flags = 0;
            CHECK(!VTCompressionSessionEncodeFrame(session, buffer, CMTimeMake(i, fps), CMTimeMake(1, fps),
                  NULL, (void *)(uintptr_t)(i + 1), &flags) && !flags && !state.failed && state.count == i + 1);
            if (i == 1) CHECK(!VTCompressionSessionCompleteFrames(session, CMTimeMake(i, fps)));
        }
        CHECK(!VTCompressionSessionCompleteFrames(session, kCMTimeInvalid));
        CHECK(!VTSessionCopyProperty(session, kVTCompressionPropertyKey_NumberOfPendingFrames, NULL, &property) &&
              [(NSNumber *)property intValue] == 0);
        CFRelease(property);
        VTCompressionSessionInvalidate(session);
        CHECK(VTSessionCopyProperty(session, kVTCompressionPropertyKey_NumberOfPendingFrames, NULL, &property) ==
              kVTInvalidSessionErr && !property);
        CHECK(!VTCompressionSessionGetPixelBufferPool(session));
        CFRelease(session);
        CMBlockBufferRef retained = CMSampleBufferGetDataBuffer(state.first);
        char atom[4];
        CHECK(retained && !CMBlockBufferCopyDataBytes(retained, 4, 4, atom) && !memcmp(atom, "icpf", 4));
        CFRelease(state.first);
        CVPixelBufferRelease(buffer);
        [state.input markAsFinished];
        CHECK([state.writer finishWriting] && state.writer.status == AVAssetWriterStatusCompleted);
    }
    return 0;
}
