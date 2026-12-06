/* SPDX-License-Identifier: MIT -- CoreVideo host clock frequency & block DisplayLink handler compat. */
#import <CoreVideo/CoreVideo.h>
#include <mach/mach_time.h>

extern void *_Block_copy(const void *);
extern void _Block_release(const void *);

double CVGetHostClockFrequency(void) {
    mach_timebase_info_data_t info = {1, 1};
    mach_timebase_info(&info);
    if (!info.numer) return 1e9;
    return 1e9 * (double)info.denom / (double)info.numer;
}

typedef CVReturn (^MineCVDisplayLinkHandler)(CVDisplayLinkRef, const CVTimeStamp *, const CVTimeStamp *, CVOptionFlags, CVOptionFlags *);

static CVReturn mineDisplayLinkBlockTrampoline(CVDisplayLinkRef dl, const CVTimeStamp *inNow, const CVTimeStamp *inOutputTime,
                                               CVOptionFlags flagsIn, CVOptionFlags *flagsOut, void *ctx) {
    MineCVDisplayLinkHandler handler = (MineCVDisplayLinkHandler)ctx;
    return handler ? handler(dl, inNow, inOutputTime, flagsIn, flagsOut) : kCVReturnSuccess;
}

CVReturn CVDisplayLinkSetOutputHandler(CVDisplayLinkRef displayLink, MineCVDisplayLinkHandler handler) {
    if (!displayLink || !handler) return kCVReturnInvalidArgument;
    void *copied = _Block_copy(handler);
    return CVDisplayLinkSetOutputCallback(displayLink, mineDisplayLinkBlockTrampoline, copied);
}

CGSize CVImageBufferGetDisplaySize(CVImageBufferRef imageBuffer) {
    if (!imageBuffer) return (CGSize){0.0, 0.0};
    size_t w = CVPixelBufferGetWidth(imageBuffer);
    size_t h = CVPixelBufferGetHeight(imageBuffer);
    return (CGSize){(CGFloat)w, (CGFloat)h};
}
