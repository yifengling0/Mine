/* SPDX-License-Identifier: MIT */
#pragma once
#include <stddef.h>
#include <CoreFoundation/CFData.h>
#include <CoreFoundation/CFURL.h>
#include <sys/types.h>
typedef struct CGDataProvider *CGDataProviderRef;
typedef void (*CGDataProviderReleaseDataCallback)(void *,const void *,size_t);
typedef size_t (*CGDataProviderGetBytesCallback)(void *,void *,size_t);
typedef off_t (*CGDataProviderSkipForwardCallback)(void *,off_t);
typedef void (*CGDataProviderRewindCallback)(void *);
typedef void (*CGDataProviderReleaseInfoCallback)(void *);
typedef const void *(*CGDataProviderGetBytePointerCallback)(void *);
typedef void (*CGDataProviderReleaseBytePointerCallback)(void *,const void *);
typedef size_t (*CGDataProviderGetBytesAtPositionCallback)(void *,void *,off_t,size_t);
typedef struct CGDataProviderDirectCallbacks {
    unsigned int version;
    CGDataProviderGetBytePointerCallback getBytePointer;
    CGDataProviderReleaseBytePointerCallback releaseBytePointer;
    CGDataProviderGetBytesAtPositionCallback getBytesAtPosition;
    CGDataProviderReleaseInfoCallback releaseInfo;
} CGDataProviderDirectCallbacks;
typedef struct CGDataProviderSequentialCallbacks {
    unsigned version;
    CGDataProviderGetBytesCallback getBytes;
    CGDataProviderSkipForwardCallback skipForward;
    CGDataProviderRewindCallback rewind;
    CGDataProviderReleaseInfoCallback releaseInfo;
} CGDataProviderSequentialCallbacks;
#ifdef __cplusplus
extern "C" {
#endif
CGDataProviderRef CGDataProviderCreateWithData(void *,const void *,size_t,CGDataProviderReleaseDataCallback);
CGDataProviderRef CGDataProviderCreateWithCFData(CFDataRef);
CGDataProviderRef CGDataProviderCreateWithURL(CFURLRef);
CGDataProviderRef CGDataProviderCreateDirect(void *,off_t,const CGDataProviderDirectCallbacks *);
CGDataProviderRef CGDataProviderCreateSequential(void *,const CGDataProviderSequentialCallbacks *);
CGDataProviderRef CGDataProviderRetain(CGDataProviderRef);
CFDataRef CGDataProviderCopyData(CGDataProviderRef);
void CGDataProviderRelease(CGDataProviderRef);
#ifdef __cplusplus
}
#endif
