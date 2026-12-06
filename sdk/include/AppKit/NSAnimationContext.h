/* SPDX-License-Identifier: MIT */
#pragma once
#import <Foundation/NSObjCRuntime.h>
@interface NSAnimationContext : NSObject
+ (NSAnimationContext *)currentContext;
+ (void)beginGrouping;
+ (void)endGrouping;
+ (void)runAnimationGroup:(void (^)(NSAnimationContext *context))changes
        completionHandler:(void (^)(void))completion;
@property NSTimeInterval duration;
@property BOOL allowsImplicitAnimation;
@property(copy) void (^completionHandler)(void);
@end
