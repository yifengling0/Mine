/* SPDX-License-Identifier: MIT */
#pragma once
#import <Foundation/NSDictionary.h>
@class NSString, NSOperationQueue;
typedef NSString *NSNotificationName
    __attribute__((swift_wrapper(struct), swift_name("NSNotification.Name")));
@interface NSNotification : NSObject <NSCopying>
+ (instancetype)notificationWithName:(NSString *)name object:(id)sender;
+ (instancetype)notificationWithName:(NSString *)name
                              object:(id)sender
                            userInfo:(NSDictionary *)userInfo;
- (instancetype)initWithName:(NSString *)name
                      object:(id)sender
                    userInfo:(NSDictionary *)userInfo;
@property(readonly, copy) NSString *name;
@property(readonly, retain) id object;
@property(readonly, copy) NSDictionary *userInfo;
@end
@interface NSNotificationCenter : NSObject
+ (NSNotificationCenter *)defaultCenter;
- (void)addObserver:(id)observer
           selector:(SEL)selector
               name:(NSString *)name
             object:(id)sender;
#if __has_feature(blocks)
- (id<NSObject>)addObserverForName:(NSString *)name
                            object:(id)sender
                             queue:(NSOperationQueue *)queue
                        usingBlock:(void (^)(NSNotification *))block;
#endif
- (void)removeObserver:(id)observer;
- (void)removeObserver:(id)observer name:(NSString *)name object:(id)sender;
- (void)postNotification:(NSNotification *)notification;
- (void)postNotificationName:(NSString *)name object:(id)sender;
- (void)postNotificationName:(NSString *)name
                      object:(id)sender
                    userInfo:(NSDictionary *)info;
@end
