/* SPDX-License-Identifier: MIT */
#pragma once
#include <CoreFoundation/CFString.h>
CF_EXTERN_C_BEGIN
extern const CFStringRef kLSQuarantineAgentNameKey;
extern const CFStringRef kLSQuarantineAgentBundleIdentifierKey;
extern const CFStringRef kLSQuarantineTimeStampKey;
extern const CFStringRef kLSQuarantineTypeKey;
extern const CFStringRef kLSQuarantineDataURLKey;
extern const CFStringRef kLSQuarantineOriginURLKey;
extern const CFStringRef kLSQuarantineTypeWebDownload;
extern const CFStringRef kLSQuarantineTypeOtherDownload;
extern const CFStringRef kLSQuarantineTypeEmailAttachment;
extern const CFStringRef kLSQuarantineTypeInstantMessageAttachment;
extern const CFStringRef kLSQuarantineTypeCalendarEventAttachment;
extern const CFStringRef kLSQuarantineTypeOtherAttachment;
CF_EXTERN_C_END
