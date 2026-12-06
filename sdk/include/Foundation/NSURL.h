/* SPDX-License-Identifier: MIT */
#pragma once
#import <Foundation/NSDictionary.h>
#import <Foundation/NSNumber.h>
#import <Foundation/NSString.h>
@class NSData, NSError;
typedef NSString *NSURLResourceKey __attribute__((swift_wrapper(struct)));
FOUNDATION_EXPORT NSURLResourceKey const NSURLNameKey, NSURLLocalizedNameKey, NSURLIsDirectoryKey,
    NSURLIsRegularFileKey, NSURLIsSymbolicLinkKey, NSURLFileSecurityKey, NSURLIsAliasFileKey, NSURLIsHiddenKey, NSURLFileSizeKey,
    NSURLContentModificationDateKey, NSURLCreationDateKey, NSURLIsReadableKey, NSURLIsWritableKey,
    NSURLIsExecutableKey, NSURLParentDirectoryURLKey, NSURLVolumeAvailableCapacityKey,
    NSURLVolumeAvailableCapacityForImportantUsageKey, NSURLVolumeTotalCapacityKey,
    NSURLVolumeIdentifierKey, NSURLVolumeNameKey, NSURLVolumeIsRemovableKey,
    NSURLVolumeIsEjectableKey, NSURLHasHiddenExtensionKey, NSURLTagNamesKey,
    NSURLCustomIconKey, NSURLEffectiveIconKey, NSURLLabelColorKey, NSURLThumbnailKey, NSURLThumbnailDictionaryKey;
FOUNDATION_EXPORT NSString *const NSThumbnail1024x1024SizeKey;
FOUNDATION_EXPORT NSURLResourceKey const NSURLAttributeModificationDateKey, NSURLContentAccessDateKey, NSURLFileAllocatedSizeKey;
FOUNDATION_EXPORT NSURLResourceKey const NSURLDocumentIdentifierKey;
FOUNDATION_EXPORT NSURLResourceKey const NSURLFileResourceIdentifierKey, NSURLFileResourceTypeKey, NSURLIsExcludedFromBackupKey;
FOUNDATION_EXPORT NSURLResourceKey const NSURLFileIdentifierKey, NSURLIsApplicationKey;
FOUNDATION_EXPORT NSURLResourceKey const NSURLIsMountTriggerKey, NSURLIsPackageKey, NSURLIsSystemImmutableKey;
FOUNDATION_EXPORT NSURLResourceKey const NSURLIsUbiquitousItemKey, NSURLIsUserImmutableKey, NSURLIsVolumeKey;
FOUNDATION_EXPORT NSURLResourceKey const NSURLLabelNumberKey, NSURLLinkCountKey, NSURLLocalizedLabelKey;
FOUNDATION_EXPORT NSURLResourceKey const NSURLLocalizedTypeDescriptionKey, NSURLPathKey, NSURLPreferredIOBlockSizeKey;
FOUNDATION_EXPORT NSURLResourceKey const NSURLTotalFileAllocatedSizeKey, NSURLTotalFileSizeKey, NSURLTypeIdentifierKey;
FOUNDATION_EXPORT NSURLResourceKey const NSURLContentTypeKey;
FOUNDATION_EXPORT NSURLResourceKey const NSURLQuarantinePropertiesKey;
FOUNDATION_EXPORT NSURLResourceKey const NSURLUbiquitousItemDownloadingErrorKey, NSURLUbiquitousItemDownloadingStatusKey, NSURLUbiquitousItemHasUnresolvedConflictsKey;
FOUNDATION_EXPORT NSURLResourceKey const NSURLUbiquitousItemIsDownloadedKey;
typedef NSString *NSURLUbiquitousItemDownloadingStatus __attribute__((swift_wrapper(struct)));
FOUNDATION_EXPORT NSURLUbiquitousItemDownloadingStatus const NSURLUbiquitousItemDownloadingStatusCurrent,
    NSURLUbiquitousItemDownloadingStatusDownloaded, NSURLUbiquitousItemDownloadingStatusNotDownloaded;
FOUNDATION_EXPORT NSURLResourceKey const NSURLUbiquitousItemIsDownloadingKey, NSURLUbiquitousItemIsUploadedKey, NSURLUbiquitousItemIsUploadingKey;
FOUNDATION_EXPORT NSURLResourceKey const NSURLUbiquitousItemUploadingErrorKey, NSURLVolumeCreationDateKey, NSURLVolumeIsAutomountedKey;
FOUNDATION_EXPORT NSURLResourceKey const NSURLVolumeIsBrowsableKey, NSURLVolumeIsInternalKey, NSURLVolumeIsJournalingKey;
FOUNDATION_EXPORT NSURLResourceKey const NSURLVolumeIsLocalKey, NSURLVolumeIsReadOnlyKey, NSURLVolumeLocalizedFormatDescriptionKey;
FOUNDATION_EXPORT NSURLResourceKey const NSURLVolumeLocalizedNameKey, NSURLVolumeMaximumFileSizeKey, NSURLVolumeResourceCountKey;
FOUNDATION_EXPORT NSURLResourceKey const NSURLVolumeSupportsAdvisoryFileLockingKey, NSURLVolumeSupportsCasePreservedNamesKey, NSURLVolumeSupportsCaseSensitiveNamesKey;
FOUNDATION_EXPORT NSURLResourceKey const NSURLVolumeSupportsExtendedSecurityKey, NSURLVolumeSupportsHardLinksKey, NSURLVolumeSupportsJournalingKey;
FOUNDATION_EXPORT NSURLResourceKey const NSURLVolumeSupportsPersistentIDsKey, NSURLVolumeSupportsRenamingKey, NSURLVolumeSupportsRootDirectoryDatesKey;
FOUNDATION_EXPORT NSURLResourceKey const NSURLVolumeSupportsSparseFilesKey, NSURLVolumeSupportsSymbolicLinksKey, NSURLVolumeSupportsVolumeSizesKey;
FOUNDATION_EXPORT NSURLResourceKey const NSURLVolumeSupportsZeroRunsKey, NSURLVolumeURLForRemountingKey, NSURLVolumeURLKey;
FOUNDATION_EXPORT NSURLResourceKey const NSURLVolumeUUIDStringKey;
FOUNDATION_EXPORT NSURLResourceKey const NSURLVolumeSupportsFileCloningKey, NSURLVolumeAvailableCapacityForOpportunisticUsageKey;
typedef NSString *NSURLFileResourceType;
typedef enum __attribute__((flag_enum,enum_extensibility(open))) NSURLBookmarkCreationOptions : NSUInteger {
    NSURLBookmarkCreationMinimalBookmark = 1UL << 9,
    NSURLBookmarkCreationSuitableForBookmarkFile = 1UL << 10,
    NSURLBookmarkCreationWithSecurityScope = 1UL << 11,
    NSURLBookmarkCreationSecurityScopeAllowOnlyReadAccess = 1UL << 12,
} NSURLBookmarkCreationOptions;
typedef enum __attribute__((flag_enum,enum_extensibility(open))) NSURLBookmarkResolutionOptions : NSUInteger {
    NSURLBookmarkResolutionWithoutUI = 1UL << 8,
    NSURLBookmarkResolutionWithoutMounting = 1UL << 9,
    NSURLBookmarkResolutionWithSecurityScope = 1UL << 10,
} NSURLBookmarkResolutionOptions;
FOUNDATION_EXPORT NSURLFileResourceType const NSURLFileResourceTypeNamedPipe, NSURLFileResourceTypeCharacterSpecial, NSURLFileResourceTypeDirectory;
FOUNDATION_EXPORT NSURLFileResourceType const NSURLFileResourceTypeBlockSpecial, NSURLFileResourceTypeRegular, NSURLFileResourceTypeSymbolicLink;
FOUNDATION_EXPORT NSURLFileResourceType const NSURLFileResourceTypeSocket, NSURLFileResourceTypeUnknown;
@interface NSURL : NSObject <NSCopying>
+ (instancetype)URLWithString:(NSString *)string;
+ (instancetype)URLWithString:(NSString *)string relativeToURL:(NSURL *)base;
+ (instancetype)URLWithDataRepresentation:(NSData *)data relativeToURL:(NSURL *)base;
- (instancetype)initWithString:(NSString *)string;
- (instancetype)initWithString:(NSString *)string relativeToURL:(NSURL *)base;
- (instancetype)initWithDataRepresentation:(NSData *)data relativeToURL:(NSURL *)base;
@property(readonly, copy) NSData *dataRepresentation;
+ (instancetype)fileURLWithPath:(NSString *)path;
+ (instancetype)fileURLWithPath:(NSString *)path isDirectory:(BOOL)directory;
+ (instancetype)fileURLWithPath:(NSString *)path relativeToURL:(NSURL *)base;
+ (instancetype)fileURLWithPath:(NSString *)path
                    isDirectory:(BOOL)directory
                  relativeToURL:(NSURL *)base;
- (instancetype)initFileURLWithPath:(NSString *)path;
- (instancetype)initFileURLWithPath:(NSString *)path isDirectory:(BOOL)directory;
- (instancetype)initFileURLWithPath:(NSString *)path relativeToURL:(NSURL *)base;
- (instancetype)initFileURLWithPath:(NSString *)path
                        isDirectory:(BOOL)directory
                      relativeToURL:(NSURL *)base;
@property(readonly, copy) NSString *absoluteString, *relativeString, *path, *relativePath, *scheme,
    *host, *user, *password, *query, *fragment, *resourceSpecifier, *lastPathComponent,
    *pathExtension;
@property(readonly, copy) NSNumber *port;
@property(readonly, copy) NSURL *baseURL, *absoluteURL, *standardizedURL,
    *URLByResolvingSymlinksInPath, *URLByStandardizingPath, *URLByDeletingLastPathComponent,
    *URLByDeletingPathExtension, *filePathURL;
@property(readonly, getter=isFileURL) BOOL fileURL;
@property(readonly) BOOL hasDirectoryPath;
@property(readonly, copy) NSArray<NSString *> *pathComponents;
@property(readonly) const char *fileSystemRepresentation;
- (BOOL)isFileReferenceURL;
- (NSURL * _Nullable)fileReferenceURL;
- (BOOL)getFileSystemRepresentation:(char *)buffer maxLength:(NSUInteger)length;
- (BOOL)checkResourceIsReachableAndReturnError:(NSError **)error;
- (NSData * _Nullable)bookmarkDataWithOptions:(NSURLBookmarkCreationOptions)options
      includingResourceValuesForKeys:(NSArray<NSURLResourceKey> * _Nullable)keys
                       relativeToURL:(NSURL * _Nullable)relativeURL error:(NSError **)error;
- (instancetype)initByResolvingBookmarkData:(NSData *)bookmark
                                    options:(NSURLBookmarkResolutionOptions)options
                              relativeToURL:(NSURL *)relativeURL
                        bookmarkDataIsStale:(BOOL *)stale error:(NSError **)error;
+ (instancetype)URLByResolvingBookmarkData:(NSData *)bookmark
                                   options:(NSURLBookmarkResolutionOptions)options
                             relativeToURL:(NSURL *)relativeURL
                       bookmarkDataIsStale:(BOOL *)stale error:(NSError **)error;
+ (NSData * _Nullable)bookmarkDataWithContentsOfURL:(NSURL *)url error:(NSError **)error;
+ (instancetype)URLByResolvingAliasFileAtURL:(NSURL *)url
                                     options:(NSURLBookmarkResolutionOptions)options
                                       error:(NSError **)error;
+ (NSDictionary *)resourceValuesForKeys:(NSArray<NSURLResourceKey> *)keys fromBookmarkData:(NSData *)bookmark;
- (BOOL)startAccessingSecurityScopedResource;
- (void)stopAccessingSecurityScopedResource;
- (NSURL *)URLByAppendingPathComponent:(NSString *)component;
- (NSURL *)URLByAppendingPathComponent:(NSString *)component isDirectory:(BOOL)directory;
- (NSURL *)URLByAppendingPathExtension:(NSString *)extension;
- (BOOL)getResourceValue:(id *)value forKey:(NSURLResourceKey)key error:(NSError **)error;
- (NSDictionary *)resourceValuesForKeys:(NSArray<NSURLResourceKey> *)keys error:(NSError **)error;
- (BOOL)setResourceValue:(id)value forKey:(NSURLResourceKey)key error:(NSError **)error;
- (BOOL)setResourceValues:(NSDictionary<NSURLResourceKey, id> *)values error:(NSError **)error;
- (void)removeCachedResourceValueForKey:(NSURLResourceKey)key;
- (void)removeAllCachedResourceValues;
@end
@interface NSURLQueryItem : NSObject <NSCopying>
+ (instancetype)queryItemWithName:(NSString *)name value:(NSString *)value;
- (instancetype)initWithName:(NSString *)name value:(NSString *)value;
@property(readonly, copy) NSString *name, *value;
@end
@interface NSURLComponents : NSObject <NSCopying>
+ (instancetype)componentsWithString:(NSString *)string;
+ (instancetype)componentsWithURL:(NSURL *)URL resolvingAgainstBaseURL:(BOOL)resolve;
- (instancetype)initWithString:(NSString *)string;
- (instancetype)initWithURL:(NSURL *)URL resolvingAgainstBaseURL:(BOOL)resolve;
@property(copy) NSString *scheme, *user, *password, *host, *path, *query, *fragment;
@property(copy) NSString *percentEncodedUser, *percentEncodedPassword, *percentEncodedHost,
    *percentEncodedPath, *percentEncodedQuery, *percentEncodedFragment;
@property(copy) NSNumber *port;
@property(copy) NSArray<NSURLQueryItem *> *queryItems;
@property(copy) NSArray<NSURLQueryItem *> *percentEncodedQueryItems;
@property(readonly, copy) NSString *string;
@property(readonly, copy) NSURL *URL;
- (NSURL *)URLRelativeToURL:(NSURL *)base;
@end
