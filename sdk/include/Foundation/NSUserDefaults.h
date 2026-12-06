/* SPDX-License-Identifier: MIT */
#pragma once
#import <Foundation/NSData.h>
#import <Foundation/NSDictionary.h>
#import <Foundation/NSNotification.h>
@class NSURL;
FOUNDATION_EXPORT NSString *const NSGlobalDomain, *const NSArgumentDomain,
                                                      *const NSRegistrationDomain;
FOUNDATION_EXPORT NSNotificationName const NSUserDefaultsDidChangeNotification;
@interface NSUserDefaults : NSObject
+ (NSUserDefaults * _Nonnull)standardUserDefaults;
+ (void)resetStandardUserDefaults;
- (instancetype)initWithSuiteName:(NSString *)suiteName;
- (id)objectForKey:(NSString *)key;
- (BOOL)objectIsForcedForKey:(NSString *)key;
- (BOOL)objectIsForcedForKey:(NSString *)key inDomain:(NSString *)domain;
- (NSString *)stringForKey:(NSString *)key;
- (NSArray<NSString *> *)stringArrayForKey:(NSString *)key;
- (NSArray *)arrayForKey:(NSString *)key;
- (NSDictionary *)dictionaryForKey:(NSString *)key;
- (NSData *)dataForKey:(NSString *)key;
- (NSURL * _Nullable)URLForKey:(NSString *)key __attribute__((swift_name("url(forKey:)")));
- (void)setURL:(NSURL * _Nullable)value forKey:(NSString *)key __attribute__((swift_name("setURL(_:forKey:)")));
- (BOOL)boolForKey:(NSString *)key __attribute__((swift_name("bool(forKey:)")));
- (NSInteger)integerForKey:(NSString *)key;
- (float)floatForKey:(NSString *)key;
- (double)doubleForKey:(NSString *)key;
- (void)setObject:(id)value forKey:(NSString *)key;
- (void)setBool:(BOOL)value forKey:(NSString *)key __attribute__((swift_name("setBool(_:forKey:)")));
- (void)setInteger:(NSInteger)value forKey:(NSString *)key __attribute__((swift_name("setInteger(_:forKey:)")));
- (void)setFloat:(float)value forKey:(NSString *)key;
- (void)setDouble:(double)value forKey:(NSString *)key;
- (void)removeObjectForKey:(NSString *)key;
- (BOOL)synchronize;
- (void)registerDefaults:(NSDictionary *)defaults;
- (void)addSuiteNamed:(NSString *)name;
- (void)removeSuiteNamed:(NSString *)name;
- (NSDictionary *)volatileDomainForName:(NSString *)name;
- (void)setVolatileDomain:(NSDictionary *)domain forName:(NSString *)name;
- (void)removeVolatileDomainForName:(NSString *)name;
@property(readonly, copy) NSArray<NSString *> *volatileDomainNames;
- (NSDictionary *)persistentDomainForName:(NSString *)name;
- (void)setPersistentDomain:(NSDictionary *)domain forName:(NSString *)name;
- (void)removePersistentDomainForName:(NSString *)name;
@property(readonly, copy) NSArray<NSString *> *persistentDomainNames;
@property(readonly, copy) NSDictionary *dictionaryRepresentation;
@end
