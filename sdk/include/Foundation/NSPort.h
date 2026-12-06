/* SPDX-License-Identifier: MIT */
#pragma once
#import <Foundation/NSRunLoop.h>
#import <Foundation/NSNotification.h>
#include <mach/mach_types.h>

@class NSPort, NSPortMessage;
FOUNDATION_EXPORT NSNotificationName const NSPortDidBecomeInvalidNotification;

@protocol NSPortDelegate <NSObject>
@optional
- (void)handlePortMessage:(NSPortMessage *)message;
@end
@protocol NSMachPortDelegate <NSPortDelegate>
@optional
- (void)handleMachMessage:(void *)message;
@end

@interface NSPort : NSObject <NSCopying>
+ (NSPort *)port;
- (void)invalidate;
@property(readonly, getter=isValid) BOOL valid;
@property(assign) id<NSPortDelegate> delegate;
@property(readonly) NSUInteger reservedSpaceLength;
- (void)scheduleInRunLoop:(NSRunLoop *)runLoop forMode:(NSRunLoopMode)mode;
- (void)removeFromRunLoop:(NSRunLoop *)runLoop forMode:(NSRunLoopMode)mode;
- (BOOL)sendBeforeDate:(NSDate *)date components:(NSMutableArray *)components
                  from:(NSPort *)receivePort reserved:(NSUInteger)reserved;
- (BOOL)sendBeforeDate:(NSDate *)date msgid:(NSUInteger)msgid components:(NSMutableArray *)components
                  from:(NSPort *)receivePort reserved:(NSUInteger)reserved;
@end

typedef NSUInteger NSMachPortOptions;
enum { NSMachPortDeallocateNone = 0, NSMachPortDeallocateSendRight = 1, NSMachPortDeallocateReceiveRight = 2 };
@interface NSMachPort : NSPort
+ (NSPort *)portWithMachPort:(mach_port_t)port;
+ (NSPort *)portWithMachPort:(mach_port_t)port options:(NSMachPortOptions)options;
- (instancetype)initWithMachPort:(mach_port_t)port;
- (instancetype)initWithMachPort:(mach_port_t)port options:(NSMachPortOptions)options;
@property(readonly) mach_port_t machPort;
@end

@interface NSPortMessage : NSObject
- (instancetype)initWithSendPort:(NSPort *)sendPort receivePort:(NSPort *)receivePort components:(NSArray *)components;
@property(readonly) NSPort *sendPort;
@property(readonly) NSPort *receivePort;
@property(readonly, copy) NSArray *components;
@property uint32_t msgid;
- (BOOL)sendBeforeDate:(NSDate *)date;
@end

@interface NSPortNameServer : NSObject
+ (instancetype)systemDefaultPortNameServer;
- (NSPort *)portForName:(NSString *)name;
- (NSPort *)portForName:(NSString *)name host:(NSString *)host;
- (BOOL)registerPort:(NSPort *)port name:(NSString *)name;
- (BOOL)removePortForName:(NSString *)name;
@end

@interface NSMachBootstrapServer : NSPortNameServer
+ (instancetype)sharedInstance;
- (NSPort *)servicePortWithName:(NSString *)name;
@end
