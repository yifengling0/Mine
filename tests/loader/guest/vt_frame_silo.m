/* SPDX-License-Identifier: MIT */
#import <Foundation/Foundation.h>
#import <VideoToolbox/VideoToolbox.h>
#include <stdio.h>
#include <stdlib.h>
#include <unistd.h>

#define CHECK(condition) do { \
    if (!(condition)) { \
        fprintf(stderr, "VTFrameSilo line %d: %s\n", __LINE__, #condition); \
        exit(1); \
    } \
} while (0)

static CMTimeRange range(int start, int length) {
    return CMTimeRangeMake(CMTimeMake(start, 1), CMTimeMake(length, 1));
}

static CMSampleBufferRef makeFrame(int decode, uint8_t value) {
    CMBlockBufferRef data = NULL;
    CHECK(!CMBlockBufferCreateEmpty(NULL, 2, 0, &data));
    for (int index = 0; index < 2; ++index) {
        uint8_t *bytes = malloc(2);
        CHECK(bytes);
        bytes[0] = value;
        bytes[1] = (uint8_t)(index + 1);
        CHECK(!CMBlockBufferAppendMemoryBlock(data, bytes, 2, NULL, NULL, 0, 2, 0));
    }
    CMVideoFormatDescriptionRef format = NULL;
    CHECK(!CMVideoFormatDescriptionCreate(NULL, kCMVideoCodecType_H264, 32, 24, NULL, &format));
    CMSampleTimingInfo timing = {CMTimeMake(1, 1), CMTimeMake(decode + 3, 1), CMTimeMake(decode, 1)};
    CMSampleBufferRef frame = NULL;
    size_t size = 4;
    CHECK(!CMSampleBufferCreateReady(NULL, data, format, 1, 1, &timing, 1, &size, &frame));
    CFRelease(format);
    CFRelease(data);
    CMSetAttachment(frame, CFSTR("propagate"), CFSTR("yes"), kCMAttachmentMode_ShouldPropagate);
    CMSetAttachment(frame, CFSTR("local"), CFSTR("yes"), kCMAttachmentMode_ShouldNotPropagate);
    NSMutableDictionary *attachments = (id)CFArrayGetValueAtIndex(
        CMSampleBufferGetSampleAttachmentsArray(frame, true), 0);
    attachments[(id)kCMSampleAttachmentKey_NotSync] = (id)kCFBooleanTrue;
    CHECK(!CMSampleBufferSetOutputPresentationTimeStamp(frame, CMTimeMake(decode + 6, 1)));
    return frame;
}

static void add(VTFrameSiloRef silo, int time, uint8_t value, OSStatus expected) {
    CMSampleBufferRef frame = makeFrame(time, value);
    CHECK(VTFrameSiloAddSampleBuffer(silo, frame) == expected);
    CHECK(!CMBlockBufferFillDataBytes(0, CMSampleBufferGetDataBuffer(frame), 0, 4));
    CFRelease(frame);
}

static void verify(CMSampleBufferRef frame, int time, uint8_t value) {
    CHECK(CMSampleBufferGetDecodeTimeStamp(frame).value == time);
    CHECK(CMSampleBufferGetPresentationTimeStamp(frame).value == time + 3);
    CHECK(CMSampleBufferGetOutputPresentationTimeStamp(frame).value == time + 6);
    CHECK(CMFormatDescriptionGetMediaSubType(CMSampleBufferGetFormatDescription(frame)) == kCMVideoCodecType_H264);
    CHECK(CMSampleBufferGetTotalSampleSize(frame) == 4);
    uint8_t bytes[4] = {0};
    CHECK(!CMBlockBufferCopyDataBytes(CMSampleBufferGetDataBuffer(frame), 0, sizeof(bytes), bytes));
    CHECK(bytes[0] == value && bytes[1] == 1 && bytes[2] == value && bytes[3] == 2);
    CMAttachmentMode mode;
    CHECK(CFEqual(CMGetAttachment(frame, CFSTR("propagate"), &mode), CFSTR("yes")));
    CHECK(mode == kCMAttachmentMode_ShouldPropagate);
    CHECK(CFEqual(CMGetAttachment(frame, CFSTR("local"), &mode), CFSTR("yes")));
    CHECK(mode == kCMAttachmentMode_ShouldNotPropagate);
    CFDictionaryRef attachments = CFArrayGetValueAtIndex(CMSampleBufferGetSampleAttachmentsArray(frame, false), 0);
    CHECK(CFDictionaryGetValue(attachments, kCMSampleAttachmentKey_NotSync) == kCFBooleanTrue);
}

static OSStatus stopAfterOne(void *context, CMSampleBufferRef frame) {
    int *calls = context;
    ++*calls;
    verify(frame, 1, 19);
    return 700;
}

int main(int argc, char **argv) {
    @autoreleasepool {
        CHECK(argc == 2);
        NSURL *file = [NSURL fileURLWithPath:[NSString stringWithUTF8String:argv[1]]];
        VTFrameSiloRef silo = NULL;
        CHECK(!VTFrameSiloCreate(NULL, (CFURLRef)file, range(0, 4), NULL, &silo));
        CHECK(CFGetTypeID(silo) == VTFrameSiloGetTypeID());
        VTFrameSiloRef conflict = NULL;
        CHECK(VTFrameSiloCreate(NULL, (CFURLRef)file, range(0, 4), NULL, &conflict) && !conflict);
        float progress = -1;
        CHECK(!VTFrameSiloGetProgressOfCurrentPass(silo, &progress) && progress == 0);
        add(silo, 0, 11, 0);
        add(silo, 1, 12, 0);
        CHECK(!VTFrameSiloGetProgressOfCurrentPass(silo, &progress) && progress == 0.5f);
        add(silo, 1, 99, kVTFrameSiloInvalidTimeStampErr);
        add(silo, 3, 13, 0);
        add(silo, 2, 99, kVTFrameSiloInvalidTimeStampErr);
        CMTimeRange overlaps[] = {range(0, 2), range(1, 2)};
        CHECK(VTFrameSiloSetTimeRangesForNextPass(silo, 2, overlaps) == kVTFrameSiloInvalidTimeRangeErr);

        int timeSeries[] = {0, 1, 3};
        const int *times = timeSeries;
        __block int calls = 0;
        CHECK(!VTFrameSiloCallBlockForEachSampleBuffer(silo, kCMTimeRangeInvalid, ^OSStatus(CMSampleBufferRef frame) {
            CHECK(calls < 3);
            verify(frame, times[calls], (uint8_t)(11 + calls));
            ++calls;
            return 0;
        }) && calls == 3);

        CMTimeRange next[] = {range(1, 1), range(3, 1)};
        CHECK(!VTFrameSiloSetTimeRangesForNextPass(silo, 2, next));
        add(silo, 0, 99, kVTFrameSiloInvalidTimeStampErr);
        add(silo, 1, 19, 0);
        CHECK(!VTFrameSiloGetProgressOfCurrentPass(silo, &progress) && progress == 0.5f);
        add(silo, 2, 99, kVTFrameSiloInvalidTimeStampErr);
        add(silo, 3, 23, 0);
        CHECK(!VTFrameSiloGetProgressOfCurrentPass(silo, &progress) && progress == 1.0f);
        int functionCalls = 0;
        CHECK(VTFrameSiloCallFunctionForEachSampleBuffer(silo, range(1, 3), &functionCalls,
              stopAfterOne) == 700 && functionCalls == 1);
        __block CMSampleBufferRef retained = NULL;
        CHECK(!VTFrameSiloCallBlockForEachSampleBuffer(silo, range(3, 1), ^OSStatus(CMSampleBufferRef frame) {
            CHECK(!retained);
            retained = (CMSampleBufferRef)CFRetain(frame);
            return 0;
        }));
        CFRelease(silo);
        CHECK(!unlink(argv[1]));
        verify(retained, 3, 23);
        CFRelease(retained);

        CHECK(!VTFrameSiloCreate(NULL, NULL, kCMTimeRangeInvalid, NULL, &silo));
        CHECK(VTFrameSiloGetProgressOfCurrentPass(silo, &progress) == kVTFrameSiloInvalidTimeRangeErr);
        add(silo, 0, 7, 0);
        calls = 0;
        CHECK(!VTFrameSiloCallBlockForEachSampleBuffer(silo, kCMTimeRangeInvalid, ^OSStatus(CMSampleBufferRef frame) {
            verify(frame, 0, 7);
            ++calls;
            return 0;
        }) && calls == 1);
        CFRelease(silo);
        puts("VideoToolbox file-backed frame silo passed");
    }
    return 0;
}
