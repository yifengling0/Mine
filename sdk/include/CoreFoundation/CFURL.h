/* SPDX-License-Identifier: MIT */
#pragma once
#include <CoreFoundation/CFString.h>
#include <CoreFoundation/CFError.h>
#ifdef __cplusplus
extern "C" {
#endif
extern CFStringRef const kCFURLIsAliasFileKey;
extern CFStringRef const kCFURLIsHiddenKey;
extern CFStringRef const kCFURLIsPackageKey;
extern CFStringRef const kCFURLLocalizedNameKey;
extern CFStringRef const kCFURLNameKey;
extern CFStringRef const kCFURLFileSecurityKey;
extern CFStringRef const kCFURLVolumeAvailableCapacityKey;
extern CFStringRef const kCFURLVolumeTotalCapacityKey;
extern CFStringRef const kCFURLVolumeURLKey;
extern CFStringRef const kCFURLFileExistsKey;
extern CFStringRef const kCFURLIsDirectoryKey;
extern CFStringRef const kCFURLFileSizeKey;
extern CFStringRef const kCFURLIsRegularFileKey;
extern CFStringRef const kCFURLIsSymbolicLinkKey;
extern CFStringRef const kCFURLCreationDateKey;
extern CFStringRef const kCFURLIsUserImmutableKey;
extern CFStringRef const kCFURLVolumeNameKey;

CFTypeID CFURLGetTypeID(void);
typedef const struct __CFURL *CFURLRef;
struct FSRef;
CFURLRef CFURLCreateWithString(CFAllocatorRef, CFStringRef, CFURLRef);
CFURLRef CFURLCreateFilePathURL(CFAllocatorRef, CFURLRef, CFErrorRef *);
CFStringRef CFURLGetString(CFURLRef);
CFDataRef CFURLCreateData(CFAllocatorRef,CFURLRef,CFStringEncoding,Boolean escapeWhitespace);
CFStringRef CFURLCreateStringByAddingPercentEscapes(CFAllocatorRef,CFStringRef,CFStringRef,CFStringRef,CFStringEncoding);
CFURLRef CFURLGetBaseURL(CFURLRef);
CFURLRef CFURLCopyAbsoluteURL(CFURLRef);
CFStringRef CFURLCopyHostName(CFURLRef);
CFStringRef CFURLCopyPath(CFURLRef);
CFStringRef CFURLCopyStrictPath(CFURLRef, Boolean *isAbsolute);
Boolean CFURLIsFileReferenceURL(CFURLRef);
Boolean CFURLHasDirectoryPath(CFURLRef);
CFStringRef CFURLCopyLastPathComponent(CFURLRef);
CFStringRef CFURLCopyPathExtension(CFURLRef);
CFURLRef CFURLCreateCopyAppendingPathComponent(CFAllocatorRef, CFURLRef, CFStringRef, Boolean);
CFURLRef CFURLCreateCopyDeletingLastPathComponent(CFAllocatorRef, CFURLRef);
CFURLRef CFURLCreateCopyAppendingPathExtension(CFAllocatorRef, CFURLRef, CFStringRef);
CFURLRef CFURLCreateCopyDeletingPathExtension(CFAllocatorRef, CFURLRef);
Boolean CFURLGetFSRef(CFURLRef, struct FSRef *);
CFURLRef CFURLCreateFromFSRef(CFAllocatorRef,const struct FSRef *);
void CFURLClearResourcePropertyCache(CFURLRef);
void CFURLClearResourcePropertyCacheForKey(CFURLRef,CFStringRef);
Boolean CFURLCopyResourcePropertyForKey(CFURLRef, CFStringRef, void *, CFErrorRef *);
Boolean CFURLSetResourcePropertyForKey(CFURLRef, CFStringRef, CFTypeRef, CFErrorRef *);
CFDictionaryRef CFURLCopyResourcePropertiesForKeys(CFURLRef, CFArrayRef, CFErrorRef *);
typedef CFOptionFlags CFURLBookmarkResolutionOptions;
typedef CFOptionFlags CFURLBookmarkCreationOptions;
typedef CFOptionFlags CFURLBookmarkFileCreationOptions;
enum { kCFURLBookmarkCreationMinimalBookmark=1<<9, kCFURLBookmarkCreationSuitableForBookmarkFile=1<<10,
       kCFURLBookmarkCreationWithSecurityScope=1<<11, kCFURLBookmarkCreationSecurityScopeAllowOnlyReadAccess=1<<12 };
enum { kCFURLBookmarkResolutionWithoutUI=1<<8, kCFURLBookmarkResolutionWithoutMounting=1<<9 };
CFDataRef CFURLCreateBookmarkData(CFAllocatorRef, CFURLRef, CFURLBookmarkCreationOptions, CFArrayRef,
                                  CFURLRef, CFErrorRef *);
CFDataRef CFURLCreateBookmarkDataFromFile(CFAllocatorRef, CFURLRef, CFErrorRef *);
Boolean CFURLWriteBookmarkDataToFile(CFDataRef, CFURLRef, CFURLBookmarkFileCreationOptions, CFErrorRef *);
CFURLRef CFURLCreateByResolvingBookmarkData(CFAllocatorRef, CFDataRef, CFURLBookmarkResolutionOptions,
                                            CFURLRef, CFArrayRef, Boolean *, CFErrorRef *);
typedef const struct __CFURLEnumerator *CFURLEnumeratorRef;
typedef CFOptionFlags CFURLEnumeratorOptions;
typedef CFIndex CFURLEnumeratorResult;
enum { kCFURLEnumeratorDefaultBehavior=0, kCFURLEnumeratorSkipInvisibles=1<<3 };
enum { kCFURLEnumeratorSuccess=1, kCFURLEnumeratorEnd=2, kCFURLEnumeratorError=3 };
CFURLEnumeratorRef CFURLEnumeratorCreateForMountedVolumes(CFAllocatorRef, CFURLEnumeratorOptions, CFArrayRef);
CFURLEnumeratorResult CFURLEnumeratorGetNextURL(CFURLEnumeratorRef, CFURLRef *, CFErrorRef *);
typedef CFIndex CFURLPathStyle;
enum { kCFURLPOSIXPathStyle = 0 };
CFURLRef CFURLCreateWithFileSystemPath(CFAllocatorRef, CFStringRef, CFURLPathStyle, Boolean);
CFStringRef CFURLCopyFileSystemPath(CFURLRef,CFURLPathStyle);
Boolean CFURLGetFileSystemRepresentation(CFURLRef,Boolean,UInt8 *,CFIndex);
CFURLRef CFURLCreateFromFileSystemRepresentation(CFAllocatorRef,const UInt8 *,CFIndex,Boolean);
CFURLRef CFURLCreateWithBytes(CFAllocatorRef,const UInt8*,CFIndex,CFStringEncoding,CFURLRef);
#ifdef __cplusplus
}
#endif
