/* SPDX-License-Identifier: MIT */
#pragma once
#import <Foundation/NSData.h>
#import <Foundation/NSDictionary.h>
#import <Foundation/NSURL.h>
typedef enum __attribute__((enum_extensibility(open),swift_name("NSURLRequest.CachePolicy"))) NSURLRequestCachePolicy : NSUInteger {
    NSURLRequestUseProtocolCachePolicy = 0,
    NSURLRequestReloadIgnoringLocalCacheData = 1,
    NSURLRequestReturnCacheDataElseLoad = 2,
    NSURLRequestReturnCacheDataDontLoad = 3,
    NSURLRequestReloadIgnoringLocalAndRemoteCacheData = 4,
    NSURLRequestReloadRevalidatingCacheData = 5
} NSURLRequestCachePolicy;
typedef enum __attribute__((enum_extensibility(open),swift_name("NSURLRequest.NetworkServiceType"))) NSURLRequestNetworkServiceType : NSUInteger {
    NSURLNetworkServiceTypeDefault = 0, NSURLNetworkServiceTypeVoIP = 1,
    NSURLNetworkServiceTypeVideo = 2, NSURLNetworkServiceTypeBackground = 3,
    NSURLNetworkServiceTypeVoice = 4, NSURLNetworkServiceTypeResponsiveData = 6,
    NSURLNetworkServiceTypeAVStreaming = 8, NSURLNetworkServiceTypeResponsiveAV = 9,
    NSURLNetworkServiceTypeCallSignaling = 11
} NSURLRequestNetworkServiceType;
@interface NSURLRequest : NSObject <NSCopying, NSMutableCopying>
+ (instancetype)requestWithURL:(NSURL *)url;
+ (instancetype)requestWithURL:(NSURL *)url
                   cachePolicy:(NSURLRequestCachePolicy)policy
               timeoutInterval:(NSTimeInterval)seconds;
- (instancetype)initWithURL:(NSURL *)url;
- (instancetype)initWithURL:(NSURL *)url
                cachePolicy:(NSURLRequestCachePolicy)policy
            timeoutInterval:(NSTimeInterval)seconds;
@property(readonly, copy) NSURL *URL, *mainDocumentURL;
@property(readonly, copy) NSString *HTTPMethod;
@property(readonly, copy) NSData *HTTPBody;
@property(readonly, copy) NSDictionary<NSString *, NSString *> *allHTTPHeaderFields;
@property(readonly) NSTimeInterval timeoutInterval;
@property(readonly) NSURLRequestCachePolicy cachePolicy;
@property(readonly) NSURLRequestNetworkServiceType networkServiceType;
@property(readonly) BOOL HTTPShouldHandleCookies;
@property(readonly) BOOL HTTPShouldUsePipelining;
@property(readonly) BOOL allowsCellularAccess;
- (NSString *)valueForHTTPHeaderField:(NSString *)field;
@end
@interface NSMutableURLRequest : NSURLRequest
@property(copy) NSURL *URL, *mainDocumentURL;
@property(copy) NSString *HTTPMethod;
@property(copy) NSData *HTTPBody;
@property(copy) NSDictionary *allHTTPHeaderFields;
@property NSTimeInterval timeoutInterval;
@property NSURLRequestCachePolicy cachePolicy;
@property NSURLRequestNetworkServiceType networkServiceType;
@property BOOL HTTPShouldHandleCookies;
@property BOOL HTTPShouldUsePipelining;
@property BOOL allowsCellularAccess;
- (void)setValue:(NSString *)value forHTTPHeaderField:(NSString *)field;
- (void)addValue:(NSString *)value forHTTPHeaderField:(NSString *)field;
@end
