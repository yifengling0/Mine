/* SPDX-License-Identifier: MIT */
#pragma once
#import <WebKit/WKHTTPCookieStore.h>
#import <Foundation/NSSet.h>
@class NSUUID;

extern NSString *const WKWebsiteDataTypeMemoryCache;
extern NSString *const WKWebsiteDataTypeDiskCache;
extern NSString *const WKWebsiteDataTypeOfflineWebApplicationCache;
extern NSString *const WKWebsiteDataTypeSessionStorage;
extern NSString *const WKWebsiteDataTypeLocalStorage;
extern NSString *const WKWebsiteDataTypeWebSQLDatabases;
extern NSString *const WKWebsiteDataTypeIndexedDBDatabases;
extern NSString *const WKWebsiteDataTypeCookies;
extern NSString *const WKWebsiteDataTypeServiceWorkerRegistrations;
extern NSString *const WKWebsiteDataTypeFetchCache;

@interface WKWebsiteDataStore : NSObject
- (instancetype)init __attribute__((unavailable));
+ (instancetype)new __attribute__((unavailable));
+ (WKWebsiteDataStore *)defaultDataStore;
+ (WKWebsiteDataStore *)nonPersistentDataStore;
+ (WKWebsiteDataStore *)dataStoreForIdentifier:(NSUUID *)identifier;
@property(nonatomic, readonly, copy) NSUUID *identifier;
+ (NSSet<NSString *> *)allWebsiteDataTypes;
- (void)removeDataOfTypes:(NSSet<NSString *> *)types modifiedSince:(NSDate *)date completionHandler:(void (^)(void))completionHandler;
@property(nonatomic, readonly, getter=isPersistent) BOOL persistent;
@property(nonatomic, readonly, retain) WKHTTPCookieStore *httpCookieStore;
@end
