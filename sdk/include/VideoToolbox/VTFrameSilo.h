/* SPDX-License-Identifier: MIT */
#pragma once
#include <CoreMedia/CoreMedia.h>

typedef struct OpaqueVTFrameSilo *VTFrameSiloRef;
enum {
    kVTFrameSiloInvalidTimeStampErr = -12215,
    kVTFrameSiloInvalidTimeRangeErr = -12216,
};

#ifdef __cplusplus
extern "C" {
#endif
CFTypeID VTFrameSiloGetTypeID(void);
OSStatus VTFrameSiloCreate(CFAllocatorRef allocator, CFURLRef fileURL, CMTimeRange timeRange,
                           CFDictionaryRef options, VTFrameSiloRef *out);
OSStatus VTFrameSiloAddSampleBuffer(VTFrameSiloRef silo, CMSampleBufferRef sample);
OSStatus VTFrameSiloSetTimeRangesForNextPass(VTFrameSiloRef silo, CMItemCount count,
                                            const CMTimeRange *ranges);
OSStatus VTFrameSiloGetProgressOfCurrentPass(VTFrameSiloRef silo, float *progress);
OSStatus VTFrameSiloCallFunctionForEachSampleBuffer(VTFrameSiloRef silo, CMTimeRange range,
    void *refcon, OSStatus (*callback)(void *, CMSampleBufferRef));
#if __BLOCKS__
OSStatus VTFrameSiloCallBlockForEachSampleBuffer(VTFrameSiloRef silo, CMTimeRange range,
    OSStatus (^handler)(CMSampleBufferRef));
#endif
#ifdef __cplusplus
}
#endif
