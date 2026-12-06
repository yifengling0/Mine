/* SPDX-License-Identifier: MIT */
#pragma once
#import <WebKit/WKPreferences.h>
#import <WebKit/WKProcessPool.h>
#import <WebKit/WKUserContentController.h>
#import <WebKit/WKURLSchemeTask.h>

@class WKWebsiteDataStore;

@protocol WKURLSchemeHandler <NSObject>
- (void)webView:(WKWebView *)webView startURLSchemeTask:(id<WKURLSchemeTask>)task;
- (void)webView:(WKWebView *)webView stopURLSchemeTask:(id<WKURLSchemeTask>)task;
@end

@interface WKWebViewConfiguration : NSObject <NSCopying>
@property(nonatomic, retain) WKProcessPool *processPool;
@property(nonatomic, retain) WKPreferences *preferences;
@property(nonatomic, retain) WKUserContentController *userContentController;
@property(nonatomic, retain) WKWebsiteDataStore *websiteDataStore;
@property(nonatomic, copy) NSString *applicationNameForUserAgent;
@property(nonatomic) BOOL suppressesIncrementalRendering;
@property(nonatomic) BOOL allowsAirPlayForMediaPlayback;
- (void)setURLSchemeHandler:(id<WKURLSchemeHandler>)handler forURLScheme:(NSString *)scheme;
- (id<WKURLSchemeHandler>)urlSchemeHandlerForURLScheme:(NSString *)scheme;
@end
