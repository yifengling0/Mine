/* SPDX-License-Identifier: MIT */
#pragma once
#include <CoreFoundation/CoreFoundation.h>
#include <CFNetwork/CFNetwork.h>
#include <CoreServices/UTType.h>
#include <CoreServices/CSIdentity.h>

#include <CoreServices/Files.h>
#include <CoreServices/FixMath.h>
#include <CoreServices/DateTimeUtils.h>
#include <CoreServices/Folders.h>
#include <CoreServices/AEDataModel.h>
#include <CoreServices/AEHelpers.h>
#include <CoreServices/Backup.h>
#include <CoreServices/Resources.h>
#include <CoreServices/IconsCore.h>
#include <CoreServices/Components.h>
#include <CoreServices/FSEvents.h>
#include <CoreServices/LaunchServices.h>
#include <CoreServices/LSQuarantine.h>
#include <CoreServices/Metadata.h>
#include <CoreServices/Float80.h>

#include <CoreServices/UnicodeUtilities.h>

#include <CoreServices/LSSharedFileList.h>

CF_EXTERN_C_BEGIN
uint32_t TickCount(void);
enum { OverallAct=0,UsrActivity=1,NetActivity=2,HDActivity=3,IdleActivity=4 };
OSErr UpdateSystemActivity(uint8_t activity);
CF_EXTERN_C_END

