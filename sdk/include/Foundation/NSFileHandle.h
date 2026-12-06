/* SPDX-License-Identifier: MIT */
#pragma once
#import <Foundation/NSData.h>
#import <Foundation/NSError.h>
#import <Foundation/NSException.h>
#import <Foundation/NSNotification.h>
#import <Foundation/NSRunLoop.h>
#import <Foundation/NSURL.h>
FOUNDATION_EXPORT NSExceptionName const NSFileHandleOperationException;
FOUNDATION_EXPORT NSNotificationName const NSFileHandleReadCompletionNotification;
FOUNDATION_EXPORT NSNotificationName const NSFileHandleReadToEndOfFileCompletionNotification;
FOUNDATION_EXPORT NSNotificationName const NSFileHandleDataAvailableNotification;
FOUNDATION_EXPORT NSString *const NSFileHandleNotificationDataItem;
@interface NSFileHandle : NSObject
+ (instancetype)fileHandleForReadingAtPath:(NSString *)path;
+ (instancetype)fileHandleForWritingAtPath:(NSString *)path;
+ (instancetype)fileHandleForUpdatingAtPath:(NSString *)path;
+ (instancetype)fileHandleForReadingFromURL:(NSURL *)url error:(NSError **)error;
+ (instancetype)fileHandleForWritingToURL:(NSURL *)url error:(NSError **)error;
+ (instancetype)fileHandleForUpdatingURL:(NSURL *)url error:(NSError **)error;
+ (NSFileHandle *)fileHandleWithStandardInput;
+ (NSFileHandle *)fileHandleWithStandardOutput;
+ (NSFileHandle *)fileHandleWithStandardError;
+ (NSFileHandle *)fileHandleWithNullDevice;
- (instancetype)initWithFileDescriptor:(int)fd;
- (instancetype)initWithFileDescriptor:(int)fd closeOnDealloc:(BOOL)owns;
@property(readonly) int fileDescriptor;
@property(readonly, copy) NSData *availableData;
@property(readonly) unsigned long long offsetInFile;
@property(copy, nullable) void (^readabilityHandler)(NSFileHandle * _Nonnull handle);
@property(copy, nullable) void (^writeabilityHandler)(NSFileHandle * _Nonnull handle);
- (NSData *)readDataOfLength:(NSUInteger)n;
- (NSData *)readDataUpToLength:(NSUInteger)length error:(NSError **)error
    __attribute__((swift_error(none),swift_name("mineRead(upToCount:error:)")));
- (BOOL)seekToOffset:(unsigned long long)offset error:(NSError **)error;
- (NSData *)readDataToEndOfFile;
- (void)readInBackgroundAndNotify;
- (void)readInBackgroundAndNotifyForModes:(NSArray<NSRunLoopMode> *)modes;
- (void)readToEndOfFileInBackgroundAndNotify;
- (void)readToEndOfFileInBackgroundAndNotifyForModes:(NSArray<NSRunLoopMode> *)modes;
- (void)waitForDataInBackgroundAndNotify;
- (void)waitForDataInBackgroundAndNotifyForModes:(NSArray<NSRunLoopMode> *)modes;
- (void)writeData:(NSData *)data;
- (BOOL)mineWriteBytes:(const void * _Nullable)bytes length:(NSUInteger)length error:(NSError **)error
    __attribute__((swift_error(none),swift_name("mineWriteBytes(_:length:error:)")));
- (NSData *)readToEndReturningError:(NSError **)error __attribute__((swift_error(none),swift_name("mineReadToEnd(_:)")));
- (BOOL)writeData:(NSData *)data error:(NSError **)error __attribute__((swift_error(none),swift_name("mineWrite(_:error:)")));
- (BOOL)seekToEndReturningOffset:(unsigned long long *)offset error:(NSError **)error
    __attribute__((swift_error(none),swift_name("mineSeekToEnd(_:error:)")));
- (unsigned long long)seekToEndOfFile;
- (void)seekToFileOffset:(unsigned long long)offset;
- (void)truncateFileAtOffset:(unsigned long long)offset;
- (void)synchronizeFile;
- (void)closeFile;
- (BOOL)closeAndReturnError:(NSError **)error;
@end
@interface NSPipe : NSObject
+ (instancetype)pipe;
@property(readonly, retain) NSFileHandle *fileHandleForReading, *fileHandleForWriting;
@end
