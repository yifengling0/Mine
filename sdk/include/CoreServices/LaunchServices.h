/* SPDX-License-Identifier: MIT */
#pragma once
#include <CoreServices/AEDataModel.h>
#include <CoreServices/Files.h>
#include <CoreServices/UnicodeUtilities.h>
#include <limits.h>

typedef uint32_t LSRequestedInfo, LSItemInfoFlags, LSLaunchFlags, LSRolesMask;

enum {
    kLSRolesNone = 1u << 0,
    kLSRolesViewer = 1u << 1,
    kLSRolesEditor = 1u << 2,
    kLSRolesShell = 1u << 3,
    kLSRolesAll = UINT32_MAX
};

enum {
    kLSRequestExtension = 1u << 0,
    kLSRequestTypeCreator = 1u << 1,
    kLSRequestBasicFlagsOnly = 1u << 2,
    kLSRequestAppTypeFlags = 1u << 3,
    kLSRequestAllFlags = 1u << 4,
    kLSRequestIconAndKind = 1u << 5,
    kLSRequestExtensionFlagsOnly = 1u << 6,
    kLSRequestAllInfo = UINT32_MAX
};

enum {
    kLSItemInfoIsPlainFile = 1u << 0,
    kLSItemInfoIsPackage = 1u << 1,
    kLSItemInfoIsApplication = 1u << 2,
    kLSItemInfoIsContainer = 1u << 3,
    kLSItemInfoIsAliasFile = 1u << 4,
    kLSItemInfoIsSymlink = 1u << 5,
    kLSItemInfoIsInvisible = 1u << 6,
    kLSItemInfoIsNativeApp = 1u << 7,
    kLSItemInfoIsClassicApp = 1u << 8,
    kLSItemInfoAppPrefersNative = 1u << 9,
    kLSItemInfoAppPrefersClassic = 1u << 10,
    kLSItemInfoAppIsScriptable = 1u << 11,
    kLSItemInfoIsVolume = 1u << 12,
    kLSItemInfoExtensionIsHidden = 1u << 20
};

enum {
    kLSLaunchDefaults = 1u << 0,
    kLSLaunchAndPrint = 1u << 1,
    kLSLaunchAndDisplayErrors = 1u << 6,
    kLSLaunchInhibitBGOnly = 1u << 7,
    kLSLaunchDontAddToRecents = 1u << 8,
    kLSLaunchDontSwitch = 1u << 9,
    kLSLaunchNoParams = 1u << 11,
    kLSLaunchAsync = 1u << 16,
    kLSLaunchStartClassic = 1u << 17,
    kLSLaunchInClassic = 1u << 18,
    kLSLaunchNewInstance = 1u << 19,
    kLSLaunchAndHide = 1u << 20,
    kLSLaunchAndHideOthers = 1u << 21,
    kLSLaunchHasUntrustedContents = 1u << 22
};

enum {
    kLSUnknownErr = -10810,
    kLSNotAnApplicationErr = -10811,
    kLSDataUnavailableErr = -10813,
    kLSApplicationNotFoundErr = -10814,
    kLSNoLaunchPermissionErr = -10826,
    kLSNoExecutableErr = -10827
};

#define kLSInvalidExtensionIndex ULONG_MAX

#pragma pack(push, 2)
typedef struct LSItemInfoRecord {
    LSItemInfoFlags flags;
    OSType filetype, creator;
    CFStringRef extension;
#if !__LP64__
    CFStringRef iconFileName;
    uint32_t kindID;
#endif
} LSItemInfoRecord;

typedef struct LSLaunchURLSpec {
    CFURLRef appURL;
    CFArrayRef itemURLs;
    const AEDesc *passThruParams;
    LSLaunchFlags launchFlags;
    void *asyncRefCon;
} LSLaunchURLSpec;
#pragma pack(pop)

#ifdef __cplusplus
extern "C" {
#endif
OSStatus LSGetExtensionInfo(UniCharCount length, const UniChar *name, UniCharCount *index);
OSStatus LSCopyItemInfoForURL(CFURLRef url, LSRequestedInfo requested, LSItemInfoRecord *result);
OSStatus LSCopyItemInfoForRef(const FSRef *file, LSRequestedInfo requested, LSItemInfoRecord *result);
OSStatus LSCopyKindStringForURL(CFURLRef url, CFStringRef *kind);
OSStatus LSCopyKindStringForRef(const FSRef *file, CFStringRef *kind);
OSStatus LSCopyKindStringForMIMEType(CFStringRef type, CFStringRef *kind);
OSStatus LSCopyKindStringForTypeInfo(OSType type, OSType creator, CFStringRef extension, CFStringRef *kind);
OSStatus LSOpenFromURLSpec(const LSLaunchURLSpec *spec, CFURLRef *launched);
OSStatus LSOpenCFURLRef(CFURLRef url, CFURLRef *launched);
OSStatus LSRegisterURL(CFURLRef url, Boolean update);
CFArrayRef LSCopyAllRoleHandlersForContentType(CFStringRef contentType, LSRolesMask roles);
CFStringRef LSCopyDefaultRoleHandlerForContentType(CFStringRef contentType, LSRolesMask roles);
OSStatus LSSetDefaultRoleHandlerForContentType(CFStringRef contentType, LSRolesMask roles,
                                              CFStringRef handlerBundleID);
CFArrayRef LSCopyAllHandlersForURLScheme(CFStringRef scheme);
CFStringRef LSCopyDefaultHandlerForURLScheme(CFStringRef scheme);
OSStatus LSSetDefaultHandlerForURLScheme(CFStringRef scheme, CFStringRef handlerBundleID);
CFArrayRef LSCopyApplicationURLsForURL(CFURLRef url, LSRolesMask roles);
CFURLRef LSCopyDefaultApplicationURLForURL(CFURLRef url, LSRolesMask roles, CFErrorRef *error);
#ifdef __cplusplus
}
#endif
