/* SPDX-License-Identifier: MIT */
#pragma once
#import <Foundation/NSData.h>
#import <Foundation/NSEnumerator.h>
#import <Foundation/NSError.h>
#import <Foundation/NSPathUtilities.h>
#import <Foundation/NSURL.h>
@class NSDate, NSDirectoryEnumerator, NSFileManager;
@protocol NSCoding;
@protocol NSFileManagerDelegate <NSObject>
@optional
- (BOOL)fileManager:(NSFileManager *)manager shouldCopyItemAtPath:(NSString *)source toPath:(NSString *)destination;
- (BOOL)fileManager:(NSFileManager *)manager shouldCopyItemAtURL:(NSURL *)source toURL:(NSURL *)destination;
- (BOOL)fileManager:(NSFileManager *)manager shouldMoveItemAtPath:(NSString *)source toPath:(NSString *)destination;
- (BOOL)fileManager:(NSFileManager *)manager shouldMoveItemAtURL:(NSURL *)source toURL:(NSURL *)destination;
- (BOOL)fileManager:(NSFileManager *)manager shouldLinkItemAtPath:(NSString *)source toPath:(NSString *)destination;
- (BOOL)fileManager:(NSFileManager *)manager shouldLinkItemAtURL:(NSURL *)source toURL:(NSURL *)destination;
- (BOOL)fileManager:(NSFileManager *)manager shouldRemoveItemAtPath:(NSString *)path;
- (BOOL)fileManager:(NSFileManager *)manager shouldRemoveItemAtURL:(NSURL *)url;
- (BOOL)fileManager:(NSFileManager *)manager shouldProceedAfterError:(NSError *)error
    copyingItemAtPath:(NSString *)source toPath:(NSString *)destination;
- (BOOL)fileManager:(NSFileManager *)manager shouldProceedAfterError:(NSError *)error
    copyingItemAtURL:(NSURL *)source toURL:(NSURL *)destination;
- (BOOL)fileManager:(NSFileManager *)manager shouldProceedAfterError:(NSError *)error
    movingItemAtPath:(NSString *)source toPath:(NSString *)destination;
- (BOOL)fileManager:(NSFileManager *)manager shouldProceedAfterError:(NSError *)error
    movingItemAtURL:(NSURL *)source toURL:(NSURL *)destination;
- (BOOL)fileManager:(NSFileManager *)manager shouldProceedAfterError:(NSError *)error
    linkingItemAtPath:(NSString *)source toPath:(NSString *)destination;
- (BOOL)fileManager:(NSFileManager *)manager shouldProceedAfterError:(NSError *)error
    linkingItemAtURL:(NSURL *)source toURL:(NSURL *)destination;
- (BOOL)fileManager:(NSFileManager *)manager shouldProceedAfterError:(NSError *)error removingItemAtPath:(NSString *)path;
- (BOOL)fileManager:(NSFileManager *)manager shouldProceedAfterError:(NSError *)error removingItemAtURL:(NSURL *)url;
@end
FOUNDATION_EXPORT NSString *const NSUbiquityIdentityDidChangeNotification;
FOUNDATION_EXPORT NSString *NSFileTypeForHFSTypeCode(uint32_t code);
typedef NSString *NSFileAttributeKey, *NSFileAttributeType;
FOUNDATION_EXPORT NSFileAttributeKey const NSFileType, NSFileSize, NSFileModificationDate,
    NSFileCreationDate, NSFilePosixPermissions, NSFileOwnerAccountID, NSFileGroupOwnerAccountID,
    NSFileReferenceCount, NSFileSystemFileNumber, NSFileSystemNumber, NSFileSystemSize,
    NSFileSystemFreeSize, NSFileSystemNodes, NSFileSystemFreeNodes, NSFileOwnerAccountName,
    NSFileGroupOwnerAccountName, NSFileHFSCreatorCode, NSFileHFSTypeCode, NSFileExtensionHidden, NSFileImmutable;
FOUNDATION_EXPORT NSString *const NSFileBusy;
FOUNDATION_EXPORT NSFileAttributeType const NSFileTypeDirectory, NSFileTypeRegular,
    NSFileTypeSymbolicLink, NSFileTypeCharacterSpecial, NSFileTypeBlockSpecial, NSFileTypeSocket,
    NSFileTypeUnknown;
typedef NSUInteger NSVolumeEnumerationOptions;
enum {
    NSVolumeEnumerationSkipHiddenVolumes = 1UL << 1,
    NSVolumeEnumerationProduceFileReferenceURLs = 1UL << 2,
};
typedef enum __attribute__((flag_enum, enum_extensibility(open))) NSDirectoryEnumerationOptions : NSUInteger {
    NSDirectoryEnumerationSkipsSubdirectoryDescendants = 1UL << 0,
    NSDirectoryEnumerationSkipsPackageDescendants = 1UL << 1,
    NSDirectoryEnumerationSkipsHiddenFiles = 1UL << 2,
    NSDirectoryEnumerationIncludesDirectoriesPostOrder = 1UL << 3,
    NSDirectoryEnumerationProducesRelativePathURLs = 1UL << 4
} NSDirectoryEnumerationOptions;
typedef NSInteger NSURLRelationship;
enum { NSURLRelationshipContains = 0, NSURLRelationshipSame = 1, NSURLRelationshipOther = 2 };
@interface NSFileManager : NSObject
+ (NSFileManager *)defaultManager;
@property(nonatomic, weak) id<NSFileManagerDelegate> delegate;
@property(readonly, copy, nullable) id<NSObject, NSCopying, NSCoding> ubiquityIdentityToken;
- (NSURL *)URLForUbiquityContainerIdentifier:(NSString *)identifier;
- (nullable NSURL *)containerURLForSecurityApplicationGroupIdentifier:(NSString *)identifier;
- (BOOL)isUbiquitousItemAtURL:(NSURL *)url;
- (NSArray<NSURL *> *)mountedVolumeURLsIncludingResourceValuesForKeys:(NSArray<NSURLResourceKey> *)keys
                                                              options:(NSVolumeEnumerationOptions)options;
@property(readonly, copy) NSString *currentDirectoryPath;
- (BOOL)changeCurrentDirectoryPath:(NSString *)path;
- (BOOL)fileExistsAtPath:(NSString *)path;
- (BOOL)fileExistsAtPath:(NSString *)path isDirectory:(BOOL *)directory;
- (BOOL)isReadableFileAtPath:(NSString *)path;
- (BOOL)isWritableFileAtPath:(NSString *)path;
- (BOOL)isExecutableFileAtPath:(NSString *)path;
- (BOOL)isDeletableFileAtPath:(NSString *)path;
- (BOOL)createFileAtPath:(NSString *)path
                contents:(NSData *)contents
              attributes:(NSDictionary *)attributes;
- (BOOL)createDirectoryAtPath:(NSString *)path
    withIntermediateDirectories:(BOOL)parents
                     attributes:(NSDictionary *)attributes
                          error:(NSError **)error;
- (BOOL)createDirectoryAtURL:(NSURL *)url
    withIntermediateDirectories:(BOOL)parents
                     attributes:(NSDictionary *)attributes
                          error:(NSError **)error;
- (BOOL)removeItemAtPath:(NSString *)path error:(NSError **)error;
- (BOOL)removeItemAtURL:(NSURL *)url error:(NSError **)error;
- (BOOL)trashItemAtURL:(NSURL *)url resultingItemURL:(NSURL **)resultingURL error:(NSError **)error;
- (BOOL)copyItemAtPath:(NSString *)from toPath:(NSString *)to error:(NSError **)error;
- (BOOL)copyItemAtURL:(NSURL *)from toURL:(NSURL *)to error:(NSError **)error;
- (BOOL)moveItemAtPath:(NSString *)from toPath:(NSString *)to error:(NSError **)error;
- (BOOL)moveItemAtURL:(NSURL *)from toURL:(NSURL *)to error:(NSError **)error;
- (BOOL)linkItemAtPath:(NSString *)from toPath:(NSString *)to error:(NSError **)error;
- (BOOL)linkItemAtURL:(NSURL *)from toURL:(NSURL *)to error:(NSError **)error;
- (NSString *)destinationOfSymbolicLinkAtPath:(NSString *)path error:(NSError **)error;
- (BOOL)createSymbolicLinkAtPath:(NSString *)path
             withDestinationPath:(NSString *)dest
                           error:(NSError **)error;
- (BOOL)createSymbolicLinkAtURL:(NSURL *)url
           withDestinationURL:(NSURL *)destination
                        error:(NSError **)error;
- (NSData *)contentsAtPath:(NSString *)path;
- (BOOL)contentsEqualAtPath:(NSString *)first andPath:(NSString *)second;
- (NSArray<NSString *> *)contentsOfDirectoryAtPath:(NSString *)path error:(NSError **)error;
- (NSArray<NSURL *> *)contentsOfDirectoryAtURL:(NSURL *)url
                    includingPropertiesForKeys:(NSArray<NSURLResourceKey> *)keys
                                       options:(NSDirectoryEnumerationOptions)options
                                         error:(NSError **)error;
- (NSArray<NSString *> *)subpathsOfDirectoryAtPath:(NSString *)path error:(NSError **)error;
- (NSArray<NSString *> *)subpathsAtPath:(NSString *)path;
- (NSDictionary *)attributesOfItemAtPath:(NSString *)path error:(NSError **)error;
- (BOOL)setAttributes:(NSDictionary *)attributes
         ofItemAtPath:(NSString *)path
                error:(NSError **)error;
- (NSDictionary *)attributesOfFileSystemForPath:(NSString *)path error:(NSError **)error;
- (NSString *)displayNameAtPath:(NSString *)path;
- (NSArray<NSString *> *)componentsToDisplayForPath:(NSString *)path;
- (NSString *)stringWithFileSystemRepresentation:(const char *)str length:(NSUInteger)n;
- (NSArray<NSURL *> *)URLsForDirectory:(NSSearchPathDirectory)directory
                             inDomains:(NSSearchPathDomainMask)domains;
- (NSURL *)URLForDirectory:(NSSearchPathDirectory)directory
                  inDomain:(NSSearchPathDomainMask)domain
         appropriateForURL:(NSURL *)url
                    create:(BOOL)create
                     error:(NSError **)error;
- (BOOL)getRelationship:(NSURLRelationship *)relationship
       ofDirectoryAtURL:(NSURL *)directory
            toItemAtURL:(NSURL *)item
                  error:(NSError **)error;
- (NSDirectoryEnumerator *)enumeratorAtPath:(NSString *)path;
- (NSDirectoryEnumerator *)enumeratorAtURL:(NSURL *)url
               includingPropertiesForKeys:(NSArray<NSURLResourceKey> *)keys
                                  options:(NSDirectoryEnumerationOptions)options
                             errorHandler:(BOOL (^)(NSURL *url, NSError *error))handler
    __attribute__((swift_private, swift_name("__enumeratorAtURL(_:includingPropertiesForKeys:options:errorHandler:)")));
@end
@interface NSDirectoryEnumerator<__covariant ObjectType> : NSEnumerator<ObjectType>
@property(readonly, copy) NSDictionary<NSFileAttributeKey, id> *fileAttributes;
@property(readonly, copy) NSDictionary<NSFileAttributeKey, id> *directoryAttributes;
@property(readonly) NSUInteger level;
- (void)skipDescendents;
- (void)skipDescendants;
@end
@interface NSDictionary (NSFileAttributes)
@property(readonly) unsigned long long fileSize;
@property(readonly, copy) NSString *fileType;
@property(readonly, copy) NSDate *fileModificationDate, *fileCreationDate;
@property(readonly) NSUInteger filePosixPermissions;
@end
