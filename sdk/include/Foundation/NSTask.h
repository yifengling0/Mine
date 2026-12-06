/* SPDX-License-Identifier: MIT */
#pragma once
#import <Foundation/NSFileHandle.h>
#import <Foundation/NSNotification.h>
typedef NSInteger NSTaskTerminationReason;
enum { NSTaskTerminationReasonExit = 1, NSTaskTerminationReasonUncaughtSignal = 2 };
FOUNDATION_EXPORT NSNotificationName const NSTaskDidTerminateNotification;
@interface NSTask : NSObject
+ (NSTask *)launchedTaskWithLaunchPath:(NSString *)path arguments:(NSArray<NSString *> *)arguments;
+ (NSTask *)launchedTaskWithExecutableURL:(NSURL *)url
                                arguments:(NSArray<NSString *> *)args
                                    error:(NSError **)error
                       terminationHandler:(void (^)(NSTask *))block;
@property(copy) NSString *launchPath, *currentDirectoryPath;
@property(copy) NSURL *executableURL, *currentDirectoryURL;
@property(copy) NSArray<NSString *> *arguments;
@property(copy) NSDictionary<NSString *, NSString *> *environment;
@property(retain) id standardInput, standardOutput, standardError;
@property(copy) void (^terminationHandler)(NSTask *);
@property NSQualityOfService qualityOfService;
@property(readonly, getter=isRunning) BOOL running;
@property(readonly) int processIdentifier, terminationStatus;
@property(readonly) NSTaskTerminationReason terminationReason;
- (void)launch;
- (BOOL)launchAndReturnError:(NSError **)error;
- (void)waitUntilExit;
- (void)terminate;
- (void)interrupt;
- (BOOL)suspend;
- (BOOL)resume;
@end
