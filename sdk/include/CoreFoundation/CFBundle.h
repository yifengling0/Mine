/* SPDX-License-Identifier: MIT */
#pragma once
#include <stdint.h>
#include <CoreFoundation/CFString.h>
#include <CoreFoundation/CFArray.h>
#include <CoreFoundation/CFDictionary.h>
#include <CoreFoundation/CFURL.h>
#ifdef __cplusplus
extern "C" {
#endif
typedef struct __CFBundle *CFBundleRef;
extern CFStringRef const kCFBundleIdentifierKey,kCFBundleNameKey,kCFBundleVersionKey;
CFBundleRef CFBundleGetBundleWithIdentifier(CFStringRef);
CFDictionaryRef CFBundleGetInfoDictionary(CFBundleRef);
CFBundleRef CFBundleCreate(CFAllocatorRef, CFURLRef);
CFArrayRef CFBundleGetAllBundles(void);
CFURLRef CFBundleCopyBundleURL(CFBundleRef);
CFURLRef CFBundleCopyResourceURL(CFBundleRef, CFStringRef, CFStringRef, CFStringRef);
CFArrayRef CFBundleCopyResourceURLsOfType(CFBundleRef, CFStringRef, CFStringRef);
CFURLRef CFBundleCopyResourcesDirectoryURL(CFBundleRef);
CFURLRef CFBundleCopyExecutableURL(CFBundleRef);
CFURLRef CFBundleCopyBuiltInPlugInsURL(CFBundleRef);
CFArrayRef CFBundleCopyBundleLocalizations(CFBundleRef);
CFArrayRef CFBundleCopyLocalizationsForPreferences(CFArrayRef, CFArrayRef);
CFArrayRef CFBundleCopyPreferredLocalizationsFromArray(CFArrayRef);
CFDictionaryRef CFBundleCopyInfoDictionaryForURL(CFURLRef);
CFDictionaryRef CFBundleCopyInfoDictionaryInDirectory(CFURLRef);
Boolean CFBundleGetPackageInfoInDirectory(CFURLRef, uint32_t *, uint32_t *);
CFStringRef CFBundleCopyLocalizedString(CFBundleRef, CFStringRef, CFStringRef, CFStringRef);
CFStringRef CFBundleCopyLocalizedStringForLocalizations(CFBundleRef, CFStringRef, CFStringRef, CFStringRef, CFArrayRef);
CFArrayRef CFBundleCreateBundlesFromDirectory(CFAllocatorRef, CFURLRef, CFStringRef);
void *CFBundleGetFunctionPointerForName(CFBundleRef, CFStringRef);
CFBundleRef CFBundleGetMainBundle(void);
typedef int32_t CFBundleRefNum;
CFBundleRefNum CFBundleOpenBundleResourceMap(CFBundleRef);
SInt32 CFBundleOpenBundleResourceFiles(CFBundleRef,CFBundleRefNum *,CFBundleRefNum *);
void CFBundleCloseBundleResourceMap(CFBundleRef,CFBundleRefNum);
CFStringRef CFBundleGetIdentifier(CFBundleRef);
CFTypeRef CFBundleGetValueForInfoDictionaryKey(CFBundleRef,CFStringRef);
uint32_t CFBundleGetVersionNumber(CFBundleRef);
#ifdef __cplusplus
}
#endif
