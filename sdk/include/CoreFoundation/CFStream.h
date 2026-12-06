/* SPDX-License-Identifier: MIT */
#pragma once
#include <CoreFoundation/CFURL.h>
#include <CoreFoundation/CFError.h>
#include <CoreFoundation/CFRunLoop.h>
#ifdef __cplusplus
extern "C" {
#endif
typedef struct __CFReadStream *CFReadStreamRef;
typedef struct __CFWriteStream *CFWriteStreamRef;
typedef CFIndex CFStreamStatus;
enum {
    kCFStreamStatusNotOpen, kCFStreamStatusOpening, kCFStreamStatusOpen,
    kCFStreamStatusReading, kCFStreamStatusWriting, kCFStreamStatusAtEnd, kCFStreamStatusClosed, kCFStreamStatusError
};
typedef struct { CFIndex domain; SInt32 error; } CFStreamError;
typedef struct {
    CFIndex version;
    void *info;
    const void *(*retain)(const void *);
    void (*release)(const void *);
    CFStringRef (*copyDescription)(const void *);
} CFStreamClientContext;
typedef CFOptionFlags CFStreamEventType;
enum {
    kCFStreamEventNone = 0,
    kCFStreamEventOpenCompleted = 1UL << 0,
    kCFStreamEventHasBytesAvailable = 1UL << 1,
    kCFStreamEventCanAcceptBytes = 1UL << 2,
    kCFStreamEventErrorOccurred = 1UL << 3,
    kCFStreamEventEndEncountered = 1UL << 4
};
typedef void (*CFReadStreamClientCallBack)(CFReadStreamRef, CFStreamEventType, void *);
typedef void (*CFWriteStreamClientCallBack)(CFWriteStreamRef, CFStreamEventType, void *);
Boolean CFReadStreamSetClient(CFReadStreamRef, CFOptionFlags, CFReadStreamClientCallBack, CFStreamClientContext *);
Boolean CFWriteStreamSetClient(CFWriteStreamRef, CFOptionFlags, CFWriteStreamClientCallBack, CFStreamClientContext *);
void CFReadStreamScheduleWithRunLoop(CFReadStreamRef, CFRunLoopRef, CFStringRef);
void CFReadStreamUnscheduleFromRunLoop(CFReadStreamRef, CFRunLoopRef, CFStringRef);
void CFWriteStreamScheduleWithRunLoop(CFWriteStreamRef, CFRunLoopRef, CFStringRef);
void CFWriteStreamUnscheduleFromRunLoop(CFWriteStreamRef, CFRunLoopRef, CFStringRef);
enum { kCFStreamErrorDomainCustom=-1, kCFStreamErrorDomainPOSIX=1, kCFStreamErrorDomainMacOSStatus=2 };
extern CFStringRef const kCFStreamPropertyFileCurrentOffset, kCFStreamPropertyAppendToFile;
extern CFStringRef const kCFStreamSocketSecurityLevelNegotiatedSSL, kCFStreamSocketSecurityLevelSSLv2, kCFStreamSocketSecurityLevelSSLv3, kCFStreamSocketSecurityLevelTLSv1;
extern CFStringRef const kCFStreamPropertyDataWritten;
extern CFStringRef const kCFStreamPropertySocketNativeHandle;
void CFStreamCreatePairWithSocketToHost(CFAllocatorRef, CFStringRef, uint32_t,
                                        CFReadStreamRef *, CFWriteStreamRef *);
Boolean CFReadStreamSetProperty(CFReadStreamRef, CFStringRef, CFTypeRef);
CFTypeRef CFReadStreamCopyProperty(CFReadStreamRef, CFStringRef);
CFStreamStatus CFReadStreamGetStatus(CFReadStreamRef);
CFStreamError CFReadStreamGetError(CFReadStreamRef);
CFErrorRef CFReadStreamCopyError(CFReadStreamRef);
CFWriteStreamRef CFWriteStreamCreateWithAllocatedBuffers(CFAllocatorRef, CFAllocatorRef);
CFWriteStreamRef CFWriteStreamCreateWithFile(CFAllocatorRef, CFURLRef);
Boolean CFWriteStreamOpen(CFWriteStreamRef);
void CFWriteStreamClose(CFWriteStreamRef);
CFIndex CFWriteStreamWrite(CFWriteStreamRef, const UInt8 *, CFIndex);
Boolean CFWriteStreamCanAcceptBytes(CFWriteStreamRef);
Boolean CFWriteStreamSetProperty(CFWriteStreamRef, CFStringRef, CFTypeRef);
CFTypeRef CFWriteStreamCopyProperty(CFWriteStreamRef, CFStringRef);
CFStreamStatus CFWriteStreamGetStatus(CFWriteStreamRef);
CFStreamError CFWriteStreamGetError(CFWriteStreamRef);
CFErrorRef CFWriteStreamCopyError(CFWriteStreamRef);
CFReadStreamRef CFReadStreamCreateWithBytesNoCopy(CFAllocatorRef, const UInt8 *, CFIndex, CFAllocatorRef);
CFReadStreamRef CFReadStreamCreateWithFile(CFAllocatorRef, CFURLRef);
Boolean CFReadStreamOpen(CFReadStreamRef);
CFIndex CFReadStreamRead(CFReadStreamRef, UInt8 *, CFIndex);
void CFReadStreamClose(CFReadStreamRef);
#ifdef __cplusplus
}
#endif
