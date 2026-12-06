/* SPDX-License-Identifier: MIT -- independently defined public property/domain key objects.
 * String values checked against pinned Apache-2.0/RLE swift-corelibs-foundation metadata.
 * The existence of a key does not implement its consuming URL/preference API.
 */
#import <CoreFoundation/CoreFoundation.h>
#import <Foundation/NSString.h>
CFStringRef const kCFPreferencesAnyApplication=(CFStringRef)@"kCFPreferencesAnyApplication";
CFStringRef const kCFPreferencesAnyUser=(CFStringRef)@"kCFPreferencesAnyUser";
CFStringRef const kCFPreferencesCurrentHost=(CFStringRef)@"kCFPreferencesCurrentHost";
CFStringRef const kCFURLIsAliasFileKey=(CFStringRef)@"NSURLIsAliasFileKey";
CFStringRef const kCFURLIsHiddenKey=(CFStringRef)@"NSURLIsHiddenKey";
CFStringRef const kCFURLIsPackageKey=(CFStringRef)@"NSURLIsPackageKey";
CFStringRef const kCFURLLocalizedNameKey=(CFStringRef)@"NSURLLocalizedNameKey";
CFStringRef const kCFURLNameKey=(CFStringRef)@"NSURLNameKey";
CFStringRef const kCFURLVolumeAvailableCapacityKey=(CFStringRef)@"NSURLVolumeAvailableCapacityKey";
CFStringRef const kCFURLVolumeTotalCapacityKey=(CFStringRef)@"NSURLVolumeTotalCapacityKey";
CFStringRef const kCFURLVolumeURLKey=(CFStringRef)@"NSURLVolumeURLKey";
CFStringRef const kCFURLFileExistsKey=(CFStringRef)@"NSURLFileExistsKey";
CFStringRef const kCFURLIsDirectoryKey=(CFStringRef)@"NSURLIsDirectoryKey";
CFStringRef const kCFURLFileSizeKey=(CFStringRef)@"NSURLFileSizeKey";
CFStringRef const kCFURLIsRegularFileKey=(CFStringRef)@"NSURLIsRegularFileKey";
CFStringRef const kCFURLIsSymbolicLinkKey=(CFStringRef)@"NSURLIsSymbolicLinkKey";
CFStringRef const kCFURLCreationDateKey=(CFStringRef)@"NSURLCreationDateKey";
CFStringRef const kCFURLIsUserImmutableKey=(CFStringRef)@"NSURLIsUserImmutableKey";
CFStringRef const kCFURLVolumeNameKey=(CFStringRef)@"NSURLVolumeNameKey";

/* Public nonlocalized description key; not NSLocalizedDescriptionKey. */
CFStringRef const kCFErrorDescriptionKey=CFSTR("NSDescription");
