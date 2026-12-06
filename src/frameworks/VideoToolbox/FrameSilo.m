/* SPDX-License-Identifier: MIT */
#import <VideoToolbox/VideoToolbox.h>
#import <Foundation/Foundation.h>
#include <errno.h>
#include <fcntl.h>
#include <limits.h>
#include <stdlib.h>
#include <string.h>
#include <unistd.h>

@interface NSObject (MineFrameSiloSample)
- (OSStatus)mineCopyReadySampleReplacingDataBuffer:(CMBlockBufferRef)data
                                             into:(CMSampleBufferRef *)out;
@end

@interface MineVTStoredFrame : NSObject {
@public
    CMSampleBufferRef metadata;
    CMTime timestamp;
    off_t offset;
    size_t length;
}
@end

@implementation MineVTStoredFrame
- (void)dealloc {
    CFRelease(metadata);
    [super dealloc];
}
@end

@interface MineVTFrameSilo : NSObject {
@public
    int file;
    off_t fileEnd;
    NSMutableArray<MineVTStoredFrame *> *frames;
    NSData *replacementRanges;
    CMTimeRange initialRange;
    CMTime lastTime;
    CMTime lastEnd;
}
@end

@implementation MineVTFrameSilo
- (instancetype)init {
    if ((self = [super init])) {
        file = -1;
        frames = [NSMutableArray new];
    }
    return self;
}
- (void)dealloc {
    if (file >= 0) close(file);
    [frames release];
    [replacementRanges release];
    [super dealloc];
}
@end

CFTypeID VTFrameSiloGetTypeID(void) {
    return (CFTypeID)MineVTFrameSilo.class;
}

static BOOL numericTime(CMTime time) {
    return CMTIME_IS_NUMERIC(time) && time.timescale > 0;
}

static BOOL numericRange(CMTimeRange range) {
    return numericTime(range.start) && numericTime(range.duration) &&
           range.duration.epoch == 0 && range.duration.value >= 0 &&
           numericTime(CMTimeRangeGetEnd(range));
}

static BOOL allFrames(CMTimeRange range) {
    return !CMTIME_IS_VALID(range.start) && !CMTIME_IS_VALID(range.duration);
}

static int temporaryBackingFile(void) {
    NSString *path = [NSTemporaryDirectory() stringByAppendingPathComponent:@"mine-frame-silo-XXXXXX"];
    const char *name = [NSURL fileURLWithPath:path].fileSystemRepresentation;
    if (!name) {
        errno = EINVAL;
        return -1;
    }
    char *pattern = strdup(name);
    if (!pattern) return -1;
    int file = mkstemp(pattern);
    if (file >= 0 && unlink(pattern)) {
        int error = errno;
        close(file);
        file = -1;
        errno = error;
    }
    free(pattern);
    return file;
}

OSStatus VTFrameSiloCreate(CFAllocatorRef allocator, CFURLRef fileURL, CMTimeRange timeRange,
                           CFDictionaryRef options, VTFrameSiloRef *out) {
    if (!out) return kVTParameterErr;
    *out = NULL;
    if ((allocator && allocator != kCFAllocatorDefault &&
         allocator != kCFAllocatorSystemDefault) ||
        (options && (CFGetTypeID(options) != CFDictionaryGetTypeID() ||
                     CFDictionaryGetCount(options)))) return kVTParameterErr;
    if (!allFrames(timeRange) && !numericRange(timeRange)) return kVTFrameSiloInvalidTimeRangeErr;

    MineVTFrameSilo *silo = [MineVTFrameSilo new];
    if (!silo) return kVTAllocationFailedErr;
    if (fileURL) {
        if (CFGetTypeID(fileURL) != CFURLGetTypeID() || ![(NSURL *)fileURL isFileURL]) {
            [silo release];
            return kVTParameterErr;
        }
        silo->file = open([(NSURL *)fileURL fileSystemRepresentation],
                          O_RDWR | O_CREAT | O_EXCL | O_CLOEXEC, 0600);
    } else {
        silo->file = temporaryBackingFile();
    }
    if (silo->file < 0) {
        OSStatus status = errno ? errno : kVTAllocationFailedErr;
        [silo release];
        return status;
    }
    silo->initialRange = timeRange;
    *out = (VTFrameSiloRef)silo;
    return 0;
}

static NSUInteger firstFrameAtOrAfter(NSArray<MineVTStoredFrame *> *frames, CMTime time) {
    NSUInteger first = 0, end = frames.count;
    while (first < end) {
        NSUInteger middle = first + (end - first) / 2;
        if (CMTimeCompare(frames[middle]->timestamp, time) < 0) first = middle + 1;
        else end = middle;
    }
    return first;
}

static BOOL rangeContains(NSData *ranges, CMTime time) {
    const CMTimeRange *list = ranges.bytes;
    NSUInteger first = 0, end = ranges.length / sizeof(*list);
    while (first < end) {
        NSUInteger middle = first + (end - first) / 2;
        if (CMTimeCompare(list[middle].start, time) <= 0) first = middle + 1;
        else end = middle;
    }
    return first && CMTimeRangeContainsTime(list[first - 1], time);
}

static OSStatus writePayload(int file, off_t offset, CMBlockBufferRef data, size_t length) {
    size_t written = 0;
    while (written < length) {
        char *bytes = NULL;
        size_t available = 0;
        OSStatus status = CMBlockBufferGetDataPointer(data, written, &available, NULL, &bytes);
        if (status) return status;
        if (!available || available > length - written || !bytes) return EIO;
        if (available > INT_MAX) available = INT_MAX;
        ssize_t count = pwrite(file, bytes, available, offset + (off_t)written);
        if (count < 0 && errno == EINTR) continue;
        if (count <= 0) return count == 0 ? EIO : errno;
        written += (size_t)count;
    }
    return 0;
}

OSStatus VTFrameSiloAddSampleBuffer(VTFrameSiloRef reference, CMSampleBufferRef sample) {
    MineVTFrameSilo *silo = (MineVTFrameSilo *)reference;
    if (CFGetTypeID(reference) != VTFrameSiloGetTypeID() ||
        CFGetTypeID(sample) != CMSampleBufferGetTypeID()) return kVTParameterErr;
    if (!CMSampleBufferDataIsReady(sample)) return kCMSampleBufferError_BufferNotReady;
    CMTime timestamp = CMSampleBufferGetDecodeTimeStamp(sample);
    if (!CMTIME_IS_VALID(timestamp)) timestamp = CMSampleBufferGetPresentationTimeStamp(sample);
    if (!numericTime(timestamp)) return kVTFrameSiloInvalidTimeStampErr;
    CMTime end = CMTimeAdd(timestamp, CMSampleBufferGetDuration(sample));

    CMBlockBufferRef payload = CMSampleBufferGetDataBuffer(sample);
    size_t length = payload ? CMBlockBufferGetDataLength(payload) : 0;
    @synchronized (silo) {
        if ((numericTime(silo->lastTime) && CMTimeCompare(timestamp, silo->lastTime) <= 0) ||
            (silo->replacementRanges && !rangeContains(silo->replacementRanges, timestamp)))
            return kVTFrameSiloInvalidTimeStampErr;
        if (length > (uint64_t)(INT64_MAX - silo->fileEnd)) return EFBIG;
        MineVTStoredFrame *frame = [MineVTStoredFrame new];
        if (!frame) return kVTAllocationFailedErr;
        frame->timestamp = timestamp;
        frame->offset = silo->fileEnd;
        frame->length = length;
        OSStatus status = [(id)sample mineCopyReadySampleReplacingDataBuffer:length ? NULL : payload
                                                                        into:&frame->metadata];
        if (!status && length) status = writePayload(silo->file, frame->offset, payload, length);
        if (!status) {
            NSUInteger index = firstFrameAtOrAfter(silo->frames, timestamp);
            [silo->frames insertObject:frame atIndex:index];
            silo->fileEnd += (off_t)length;
            silo->lastTime = timestamp;
            silo->lastEnd = numericTime(end) ? end : timestamp;
        }
        [frame release];
        return status;
    }
}

OSStatus VTFrameSiloSetTimeRangesForNextPass(VTFrameSiloRef reference, CMItemCount count,
                                            const CMTimeRange *ranges) {
    if (CFGetTypeID(reference) != VTFrameSiloGetTypeID() || count < 0 ||
        (count && !ranges) || (uint64_t)count > SIZE_MAX / sizeof(*ranges)) return kVTParameterErr;
    CMTime previousEnd = kCMTimeInvalid;
    for (CMItemCount index = 0; index < count; ++index) {
        if (!numericRange(ranges[index]) ||
            (index && CMTimeCompare(previousEnd, ranges[index].start) > 0))
            return kVTFrameSiloInvalidTimeRangeErr;
        previousEnd = CMTimeRangeGetEnd(ranges[index]);
    }

    MineVTFrameSilo *silo = (MineVTFrameSilo *)reference;
    NSData *next = [[NSData alloc] initWithBytes:ranges length:(size_t)count * sizeof(*ranges)];
    if (!next) return kVTAllocationFailedErr;
    @synchronized (silo) {
        for (CMItemCount index = count; index > 0; --index) {
            CMTimeRange range = ranges[index - 1];
            NSUInteger first = firstFrameAtOrAfter(silo->frames, range.start);
            NSUInteger end = firstFrameAtOrAfter(silo->frames, CMTimeRangeGetEnd(range));
            [silo->frames removeObjectsInRange:NSMakeRange(first, end - first)];
        }
        [silo->replacementRanges release];
        silo->replacementRanges = next;
        silo->lastTime = kCMTimeInvalid;
        silo->lastEnd = kCMTimeInvalid;
    }
    return 0;
}

OSStatus VTFrameSiloGetProgressOfCurrentPass(VTFrameSiloRef reference, float *progress) {
    if (CFGetTypeID(reference) != VTFrameSiloGetTypeID() || !progress) return kVTParameterErr;
    MineVTFrameSilo *silo = (MineVTFrameSilo *)reference;
    @synchronized (silo) {
        const CMTimeRange *ranges = silo->replacementRanges ? silo->replacementRanges.bytes : &silo->initialRange;
        NSUInteger count = silo->replacementRanges ? silo->replacementRanges.length / sizeof(*ranges) : 1;
        if (count && !numericRange(ranges[0])) return kVTFrameSiloInvalidTimeRangeErr;
        double duration = 0, elapsed = 0;
        for (NSUInteger index = 0; index < count; ++index) {
            CMTimeRange range = ranges[index];
            double seconds = CMTimeGetSeconds(range.duration);
            duration += seconds;
            if (!numericTime(silo->lastEnd) || CMTimeCompare(silo->lastEnd, range.start) <= 0) continue;
            if (CMTimeCompare(silo->lastEnd, CMTimeRangeGetEnd(range)) >= 0) elapsed += seconds;
            else {
                CMTime end = silo->lastEnd;
                end.epoch = 0;
                CMTime start = range.start;
                start.epoch = 0;
                elapsed += CMTimeGetSeconds(CMTimeSubtract(end, start));
            }
        }
        *progress = duration > 0 ? (float)(elapsed / duration) : 0;
        return 0;
    }
}

static OSStatus readPayload(int file, MineVTStoredFrame *frame, CMBlockBufferRef *out) {
    OSStatus status = CMBlockBufferCreateWithMemoryBlock(NULL, NULL, frame->length, NULL, NULL,
        0, frame->length, kCMBlockBufferAssureMemoryNowFlag, out);
    if (status) return status;
    char *bytes = NULL;
    status = CMBlockBufferGetDataPointer(*out, 0, NULL, NULL, &bytes);
    if (status) return status;
    if (!bytes) return EIO;
    size_t readBytes = 0;
    while (readBytes < frame->length) {
        size_t amount = frame->length - readBytes;
        if (amount > INT_MAX) amount = INT_MAX;
        ssize_t count = pread(file, bytes + readBytes, amount, frame->offset + (off_t)readBytes);
        if (count < 0 && errno == EINTR) continue;
        if (count <= 0) return count == 0 ? EIO : errno;
        readBytes += (size_t)count;
    }
    return 0;
}

OSStatus VTFrameSiloCallBlockForEachSampleBuffer(VTFrameSiloRef reference, CMTimeRange range,
                                                 OSStatus (^handler)(CMSampleBufferRef)) {
    if (CFGetTypeID(reference) != VTFrameSiloGetTypeID() || !handler) return kVTParameterErr;
    BOOL all = allFrames(range);
    if (!all && !numericRange(range)) return kVTFrameSiloInvalidTimeRangeErr;
    MineVTFrameSilo *silo = [(MineVTFrameSilo *)reference retain];
    NSArray<MineVTStoredFrame *> *snapshot;
    @synchronized (silo) {
        if (all) snapshot = [silo->frames copy];
        else {
            NSUInteger first = firstFrameAtOrAfter(silo->frames, range.start);
            NSUInteger end = firstFrameAtOrAfter(silo->frames, CMTimeRangeGetEnd(range));
            snapshot = [[silo->frames subarrayWithRange:NSMakeRange(first, end - first)] retain];
        }
    }
    @try {
        for (MineVTStoredFrame *frame in snapshot) {
            CMBlockBufferRef data = NULL;
            CMSampleBufferRef sample = NULL;
            @try {
                OSStatus status = frame->length ? readPayload(silo->file, frame, &data) : 0;
                if (!status && !frame->length)
                    data = (CMBlockBufferRef)CFRetain(CMSampleBufferGetDataBuffer(frame->metadata));
                if (!status)
                    status = [(id)frame->metadata mineCopyReadySampleReplacingDataBuffer:data into:&sample];
                if (!status) status = handler(sample);
                if (status) return status;
            } @finally {
                CFRelease(sample);
                CFRelease(data);
            }
        }
        return 0;
    } @finally {
        [snapshot release];
        [silo release];
    }
}

OSStatus VTFrameSiloCallFunctionForEachSampleBuffer(VTFrameSiloRef silo, CMTimeRange range,
    void *refcon, OSStatus (*callback)(void *, CMSampleBufferRef)) {
    if (!callback) return kVTParameterErr;
    return VTFrameSiloCallBlockForEachSampleBuffer(silo, range, ^OSStatus(CMSampleBufferRef sample) {
        return callback(refcon, sample);
    });
}
