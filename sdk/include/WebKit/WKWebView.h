/* SPDX-License-Identifier: MIT */
#pragma once
#import <AppKit/NSView.h>
#import <WebKit/WKWebViewConfiguration.h>

@class NSError, NSURL, NSURLRequest;
@protocol WKUIDelegate;

@interface WKNavigation : NSObject
@end

@protocol WKNavigationDelegate <NSObject>
@optional
- (void)webView:(WKWebView *)webView didStartProvisionalNavigation:(WKNavigation *)navigation;
- (void)webView:(WKWebView *)webView didReceiveServerRedirectForProvisionalNavigation:(WKNavigation *)navigation;
- (void)webView:(WKWebView *)webView didCommitNavigation:(WKNavigation *)navigation;
- (void)webView:(WKWebView *)webView didFinishNavigation:(WKNavigation *)navigation;
- (void)webView:(WKWebView *)webView didFailNavigation:(WKNavigation *)navigation withError:(NSError *)error;
- (void)webView:(WKWebView *)webView didFailProvisionalNavigation:(WKNavigation *)navigation withError:(NSError *)error;
- (void)webViewWebContentProcessDidTerminate:(WKWebView *)webView;
@end

@interface WKWebView : NSView
@property(nonatomic) BOOL drawsBackground;
+ (BOOL)handlesURLScheme:(NSString *)scheme;
- (instancetype)initWithFrame:(NSRect)frame configuration:(WKWebViewConfiguration *)configuration;
@property(nonatomic, readonly, copy) WKWebViewConfiguration *configuration;
@property(nonatomic, weak) id<WKNavigationDelegate> navigationDelegate;
@property(nonatomic, weak) id<WKUIDelegate> UIDelegate;
@property(nonatomic, readonly, copy) NSURL *URL;
@property(nonatomic, readonly, copy) NSString *title;
@property(nonatomic, readonly) double estimatedProgress;
@property(nonatomic, readonly, getter=isLoading) BOOL loading;
@property(nonatomic, copy) NSString *customUserAgent;
- (WKNavigation *)loadHTMLString:(NSString *)string baseURL:(NSURL *)baseURL;
- (WKNavigation *)loadRequest:(NSURLRequest *)request;
- (WKNavigation *)reload;
- (WKNavigation *)goBack;
- (WKNavigation *)goForward;
- (void)stopLoading;
- (void)stopLoading:(id)sender;
- (void)reload:(id)sender;
- (void)goBack:(id)sender;
- (void)goForward:(id)sender;
- (void)evaluateJavaScript:(NSString *)script completionHandler:(void (^)(id result, NSError *error))completionHandler;
@end
