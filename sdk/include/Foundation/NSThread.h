/* SPDX-License-Identifier: MIT */
#pragma once
#import <objc/NSObject.h>
@class NSMutableDictionary, NSString;

@interface NSThread : NSObject
+ (NSThread *)currentThread;
+ (NSThread *)mainThread;
@property(readonly, retain) NSMutableDictionary *threadDictionary;
@property double threadPriority;
@property(copy) NSString *name;
@property(readonly, getter=isExecuting) BOOL executing;
@property(readonly, getter=isFinished) BOOL finished;
@property(readonly, getter=isCancelled) BOOL cancelled;
- (instancetype)initWithTarget:(id)target selector:(SEL)selector object:(id)argument;
- (void)start;
- (void)main;
- (void)cancel;
+ (double)threadPriority;
+ (BOOL)setThreadPriority:(double)priority;
+ (BOOL)isMainThread;
- (BOOL)isMainThread;
+ (BOOL)isMultiThreaded;
+ (void)detachNewThreadSelector:(SEL)selector toTarget:(id)target withObject:(id)argument;
#if __has_feature(blocks)
- (instancetype)initWithBlock:(void (^)(void))block;
+ (void)detachNewThreadWithBlock:(void (^)(void))block;
#endif
+ (void)sleepForTimeInterval:(double)seconds;
@end
