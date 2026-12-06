/* SPDX-License-Identifier: MIT -- public power assertion ABI. */
#pragma once
#include <CoreFoundation/CoreFoundation.h>
#include <IOKit/IOKitLib.h>
typedef uint32_t IOPMAssertionID, IOPMAssertionLevel;
typedef int32_t IOPMUserActiveType;
enum { kIOPMNullAssertionID=0, kIOPMAssertionLevelOff=0, kIOPMAssertionLevelOn=255 };
enum { kIOPMUserActiveLocal=0, kIOPMUserActiveRemote=1 };
#define kIOPMCPUPowerLimitProcessorSpeedKey "CPU_Speed_Limit"
#define kIOPMCPUPowerLimitProcessorCountKey "CPU_Available_CPUs"
#define kIOPMCPUPowerLimitSchedulerTimeKey "CPU_Scheduler_Limit"
#define kIOPMCPUPowerNotificationKey "com.apple.system.power.CPU"
#define kIOPMAssertionNameKey CFSTR("AssertName")
#define kIOPMAssertionTypeKey CFSTR("AssertType")
#define kIOPMAssertionLevelKey CFSTR("AssertLevel")
#ifdef __cplusplus
extern "C" {
#endif
extern const CFStringRef kIOPMAssertionTypeNoDisplaySleep, kIOPMAssertionTypeNoIdleSleep;
extern const CFStringRef kIOPMAssertionTypePreventSystemSleep;
extern const CFStringRef kIOPMAssertionTypePreventUserIdleDisplaySleep, kIOPMAssertionTypePreventUserIdleSystemSleep;
IOReturn IOPMAssertionCreateWithName(CFStringRef, IOPMAssertionLevel, CFStringRef, IOPMAssertionID *);
IOReturn IOPMAssertionRelease(IOPMAssertionID);
CFDictionaryRef IOPMAssertionCopyProperties(IOPMAssertionID);
IOReturn IOPMCopyAssertionsByProcess(CFDictionaryRef *);
IOReturn IOPMCopyCPUPowerStatus(CFDictionaryRef *);
IOReturn IOPMAssertionDeclareUserActivity(CFStringRef, IOPMUserActiveType, IOPMAssertionID *);
io_connect_t IORegisterForSystemPower(void *, IONotificationPortRef *, IOServiceInterestCallback, io_object_t *);
IOReturn IODeregisterForSystemPower(io_object_t *);
IOReturn IOAllowPowerChange(io_connect_t, intptr_t);
IOReturn IOCancelPowerChange(io_connect_t, intptr_t);
#ifdef __cplusplus
}
#endif
