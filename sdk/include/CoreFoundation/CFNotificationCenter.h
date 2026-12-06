/* SPDX-License-Identifier: MIT -- local and distributed notification centers. */
#pragma once
#include <CoreFoundation/CFBase.h>
#include <CoreFoundation/CFDictionary.h>
typedef CFStringRef CFNotificationName;
typedef struct __CFNotificationCenter *CFNotificationCenterRef;
typedef void (*CFNotificationCallback)(CFNotificationCenterRef,void *,CFNotificationName,const void *,CFDictionaryRef);
typedef CFIndex CFNotificationSuspensionBehavior;
enum {CFNotificationSuspensionBehaviorDrop=1,CFNotificationSuspensionBehaviorCoalesce=2,CFNotificationSuspensionBehaviorHold=3,CFNotificationSuspensionBehaviorDeliverImmediately=4};
enum {kCFNotificationDeliverImmediately=1UL<<0,kCFNotificationPostToAllSessions=1UL<<1};
#ifdef __cplusplus
extern "C" {
#endif
CFTypeID CFNotificationCenterGetTypeID(void);
CFNotificationCenterRef CFNotificationCenterGetLocalCenter(void);
CFNotificationCenterRef CFNotificationCenterGetDarwinNotifyCenter(void);
CFNotificationCenterRef CFNotificationCenterGetDistributedCenter(void);
void CFNotificationCenterAddObserver(CFNotificationCenterRef,const void *,CFNotificationCallback,CFStringRef,const void *,CFNotificationSuspensionBehavior);
void CFNotificationCenterRemoveObserver(CFNotificationCenterRef,const void *,CFNotificationName,const void *);
void CFNotificationCenterRemoveEveryObserver(CFNotificationCenterRef,const void *);
void CFNotificationCenterPostNotification(CFNotificationCenterRef,CFNotificationName,const void *,CFDictionaryRef,Boolean);
void CFNotificationCenterPostNotificationWithOptions(CFNotificationCenterRef,CFNotificationName,const void *,CFDictionaryRef,CFOptionFlags);
#ifdef __cplusplus
}
#endif
