/* SPDX-License-Identifier: MIT */
#pragma once
#include <sys/types.h>
#include <stdint.h>
#include <CoreFoundation/CFString.h>

typedef struct ProcessSerialNumber {
    uint32_t highLongOfPSN, lowLongOfPSN;
} ProcessSerialNumber;

enum { kNoProcess=0, kSystemProcess=1, kCurrentProcess=2 };
typedef uint32_t ProcessApplicationTransformState;
enum {
    kProcessTransformToForegroundApplication = 1,
    kProcessTransformToBackgroundApplication = 2,
    kProcessTransformToUIElementApplication = 4,
};

#ifdef __cplusplus
extern "C" {
#endif
int32_t GetProcessForPID(pid_t pid,ProcessSerialNumber *process);
int32_t GetProcessPID(const ProcessSerialNumber *process,pid_t *pid);
int16_t GetCurrentProcess(ProcessSerialNumber *process);
int16_t SameProcess(const ProcessSerialNumber *left,const ProcessSerialNumber *right,uint8_t *same);
int32_t CopyProcessName(const ProcessSerialNumber *process, CFStringRef *name);
int32_t TransformProcessType(const ProcessSerialNumber *process, ProcessApplicationTransformState state);
#ifdef __cplusplus
}
#endif
