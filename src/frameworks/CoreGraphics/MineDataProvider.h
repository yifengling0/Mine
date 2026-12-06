/* SPDX-License-Identifier: MIT */
#pragma once

#import <objc/NSObject.h>
#import <CoreGraphics/CGDataProvider.h>

@interface MineCGDataProvider : NSObject {
@public void *info;const void *bytes;size_t length;CGDataProviderReleaseDataCallback releaseData;
    CFDataRef backingData;
    CGDataProviderSequentialCallbacks sequential;
    CGDataProviderReleaseBytePointerCallback releaseBytePointer;
    CGDataProviderReleaseInfoCallback releaseDirectInfo;
    void *copiedDirectBytes;
}
@end

#ifdef __cplusplus
extern "C" {
#endif
/* Valid for the lifetime of the retained provider. */
const void *mine_cg_data_provider_bytes(CGDataProviderRef provider, size_t *length);
#ifdef __cplusplus
}
#endif
