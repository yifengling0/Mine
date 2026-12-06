/* SPDX-License-Identifier: MIT -- internal contract shared with the AppKit event source. */
#pragma once
#import <Foundation/NSRunLoop.h>
@interface NSRunLoop (MineEventSource)
- (void)mineAddCommonMode:(NSRunLoopMode)mode;
- (NSUInteger)mineWakeGeneration;
- (void)mineWake;
- (void)mineWatchDisplayFD:(int)fd perform:(void (^)(void))handler;
- (void)mineWaitInMode:(NSRunLoopMode)mode
            beforeDate:(NSDate *)date
       afterGeneration:(NSUInteger)generation;
@end

/* The Foundation scheduler owns registrations and calls out without its lock.
 * CoreFoundation supplies the context ownership and client callbacks. */
@interface MineRunLoopParticipant : NSObject {
  @public
    NSInteger order;
    NSUInteger activities;
    BOOL observer, repeats;
  @package
    BOOL valid, pending, firing;
    NSMutableArray *registrations;
}
- (void)signalSource;
- (void)signalSourceAndWakeLoops;
- (void)invalidate;
- (BOOL)isValid;
- (void)performActivity:(NSUInteger)activity;
- (void)scheduled:(BOOL)added onLoop:(NSRunLoop *)loop mode:(NSString *)mode;
@end

@interface NSRunLoop (MineCFRunLoop)
- (void)mineRemoveTimer:(NSTimer *)timer mode:(NSString *)mode;
- (BOOL)mineContainsTimer:(NSTimer *)timer mode:(NSString *)mode;
- (void)mineRegister:(MineRunLoopParticipant *)item mode:(NSString *)mode;
- (void)mineRemove:(MineRunLoopParticipant *)item mode:(NSString *)mode;
- (BOOL)mineContains:(MineRunLoopParticipant *)item mode:(NSString *)mode;
- (BOOL)mineIsWaiting;
- (void)mineStop;
- (int)mineRunMode:(NSString *)mode seconds:(double)seconds returnAfterSource:(BOOL)one;
@end
