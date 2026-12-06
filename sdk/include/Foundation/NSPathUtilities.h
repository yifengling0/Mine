/* SPDX-License-Identifier: MIT */
#pragma once
#import <Foundation/NSArray.h>
#import <Foundation/NSString.h>
typedef NS_ENUM(NSUInteger, NSSearchPathDirectory) {
    NSApplicationDirectory = 1,
    NSLibraryDirectory = 5,
    NSUserDirectory = 7,
    NSDocumentDirectory = 9,
    NSDesktopDirectory = 12,
    NSCachesDirectory = 13,
    NSApplicationSupportDirectory = 14,
    NSDownloadsDirectory = 15,
    NSMoviesDirectory = 17,
    NSMusicDirectory = 18,
    NSPicturesDirectory = 19,
    NSSharedPublicDirectory = 21,
    NSItemReplacementDirectory = 99
};
typedef NS_OPTIONS(NSUInteger, NSSearchPathDomainMask) {
    NSUserDomainMask = 1,
    NSLocalDomainMask = 2,
    NSNetworkDomainMask = 4,
    NSSystemDomainMask = 8,
    NSAllDomainsMask = 0xffff
};
FOUNDATION_EXPORT NSString *NSHomeDirectory(void);
FOUNDATION_EXPORT NSString *NSHomeDirectoryForUser(NSString *user);
FOUNDATION_EXPORT NSString *NSUserName(void);
FOUNDATION_EXPORT NSString *NSFullUserName(void);
FOUNDATION_EXPORT NSString *NSTemporaryDirectory(void);
FOUNDATION_EXPORT NSArray<NSString *> *
NSSearchPathForDirectoriesInDomains(NSSearchPathDirectory directory, NSSearchPathDomainMask domains,
                                    BOOL expandTilde);
@interface NSString (NSStringPathExtensions)
+ (NSString *)pathWithComponents:(NSArray<NSString *> *)components;
@property(readonly, getter=isAbsolutePath) BOOL absolutePath;
@property(readonly, copy) NSArray<NSString *> *pathComponents;
@property(readonly, copy) NSString *lastPathComponent, *pathExtension,
    *stringByDeletingLastPathComponent, *stringByDeletingPathExtension;
@property(readonly, copy) NSString *stringByStandardizingPath, *stringByExpandingTildeInPath,
    *stringByAbbreviatingWithTildeInPath, *stringByResolvingSymlinksInPath;
- (NSString *)stringByAppendingPathComponent:(NSString *)component;
- (NSString *)stringByAppendingPathExtension:(NSString *)extension;
@property(readonly) const char *fileSystemRepresentation;
- (NSArray<NSString *> *)stringsByAppendingPaths:(NSArray<NSString *> *)paths;
- (BOOL)getFileSystemRepresentation:(char *)buffer maxLength:(NSUInteger)max;
@end
