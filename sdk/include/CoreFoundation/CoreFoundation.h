/* SPDX-License-Identifier: MIT */
#pragma once
#include <CoreFoundation/CFRunLoop.h>
#include <CoreFoundation/CFArray.h>
#include <CoreFoundation/CFBag.h>
#include <CoreFoundation/CFData.h>
#include <CoreFoundation/CFDictionary.h>
#include <CoreFoundation/CFNumber.h>
#include <CoreFoundation/CFAttributedString.h>

#ifdef __cplusplus
extern "C" {
#endif
typedef const struct __CFBoolean *CFBooleanRef;
extern CFBooleanRef const kCFBooleanTrue, kCFBooleanFalse;
Boolean CFBooleanGetValue(CFBooleanRef);
CFTypeID CFBooleanGetTypeID(void);
CFTypeID CFSetGetTypeID(void);
CFTypeID CFErrorGetTypeID(void);
CFTypeID CFNullGetTypeID(void);
#ifdef __cplusplus
}
#endif

#include <CoreFoundation/CFPropertyList.h>
#include <CoreFoundation/CFPreferences.h>
#include <CoreFoundation/CFUUID.h>
#include <CoreFoundation/CFStream.h>
#include <CoreFoundation/CFBundle.h>
#include <CoreFoundation/CFURLAccess.h>
#include <CoreFoundation/CFCharacterSet.h>

#include <CoreFoundation/CFDate.h>

#include <CoreFoundation/CFDateFormatter.h>
#include <CoreFoundation/CFTimeZone.h>
#include <CoreFoundation/CFCalendar.h>

#include <CoreFoundation/CFNumberFormatter.h>

#include <CoreFoundation/CFNotificationCenter.h>

#include <CoreFoundation/CFSet.h>
#include <CoreFoundation/CFNull.h>

#include <CoreFoundation/CFError.h>

#include <CoreFoundation/CFFileSecurity.h>
#include <CoreFoundation/CFFileDescriptor.h>
#include <CoreFoundation/CFSocket.h>
#include <CoreFoundation/CFMachPort.h>
#include <CoreFoundation/CFMessagePort.h>

#include <CoreFoundation/CFUserNotification.h>
