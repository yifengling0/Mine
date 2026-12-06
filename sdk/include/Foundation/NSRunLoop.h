/* SPDX-License-Identifier: MIT */
#pragma once
#import <Foundation/NSArray.h>
#import <Foundation/NSDate.h>
typedef struct __CFRunLoop *CFRunLoopRef;
@class NSString, NSTimer, NSThread, NSPort;
typedef NSString *NSRunLoopMode __attribute__((swift_wrapper(struct), swift_name("NSRunLoop.Mode")));
FOUNDATION_EXPORT NSRunLoopMode const NSDefaultRunLoopMode;
FOUNDATION_EXPORT NSRunLoopMode const NSRunLoopCommonModes;
@interface NSRunLoop : NSObject
- (CFRunLoopRef)getCFRunLoop;
+ (NSRunLoop *)currentRunLoop;
+ (NSRunLoop *)mainRunLoop;
@property(readonly, copy) NSRunLoopMode currentMode;
- (void)addTimer:(NSTimer *)timer forMode:(NSRunLoopMode)mode;
- (void)addPort:(NSPort *)port forMode:(NSRunLoopMode)mode;
- (void)removePort:(NSPort *)port forMode:(NSRunLoopMode)mode;
- (NSDate *)limitDateForMode:(NSRunLoopMode)mode;
- (BOOL)runMode:(NSRunLoopMode)mode beforeDate:(NSDate *)date;
- (void)acceptInputForMode:(NSRunLoopMode)mode beforeDate:(NSDate *)date;
- (void)runUntilDate:(NSDate *)date;
- (void)run;
- (void)performSelector:(SEL)selector
                 target:(id)target
               argument:(id)argument
                  order:(NSUInteger)order
                  modes:(NSArray<NSRunLoopMode> *)modes;
- (void)cancelPerformSelector:(SEL)selector target:(id)target argument:(id)argument;
- (void)cancelPerformSelectorsWithTarget:(id)target;
#if __has_feature(blocks)
- (void)performBlock:(void (^)(void))block;
- (void)performInModes:(NSArray<NSRunLoopMode> *)modes block:(void (^)(void))block;
#endif
@end
@interface NSObject (NSDelayedPerforming)
- (void)performSelector:(SEL)selector withObject:(id)argument afterDelay:(NSTimeInterval)delay;
- (void)performSelector:(SEL)selector
             withObject:(id)argument
             afterDelay:(NSTimeInterval)delay
                inModes:(NSArray *)modes;
+ (void)cancelPreviousPerformRequestsWithTarget:(id)target;
+ (void)cancelPreviousPerformRequestsWithTarget:(id)target
                                       selector:(SEL)selector
                                         object:(id)argument;
- (void)performSelectorOnMainThread:(SEL)selector withObject:(id)argument waitUntilDone:(BOOL)wait;
- (void)performSelectorOnMainThread:(SEL)selector
                         withObject:(id)argument
                      waitUntilDone:(BOOL)wait
                              modes:(NSArray *)modes;
- (void)performSelector:(SEL)selector
               onThread:(NSThread *)thread
             withObject:(id)argument
          waitUntilDone:(BOOL)wait
                  modes:(NSArray *)modes;
- (void)performSelector:(SEL)selector
               onThread:(NSThread *)thread
             withObject:(id)argument
          waitUntilDone:(BOOL)wait;
- (void)performSelectorInBackground:(SEL)selector withObject:(id)argument;
@end
