/* SPDX-License-Identifier: MIT */
#pragma once
#import <WebKit/WKWebView.h>
#import <WebKit/WebPreferences.h>
#import <WebKit/WKWebsiteDataStore.h>
#import <AppKit/NSView.h>
#import <WebKit/WKWebViewConfiguration.h>
@class NSURL, WebView, WebFrame, WebScriptObject, DOMDocument;
FOUNDATION_EXPORT NSString *const WebElementDOMNodeKey, *const WebElementImageURLKey, *const WebElementLinkLabelKey;
FOUNDATION_EXPORT NSString *const WebKitErrorDomain;
FOUNDATION_EXPORT NSString *const WebViewProgressStartedNotification, *const WebViewProgressFinishedNotification;
FOUNDATION_EXPORT NSString *const WebViewProgressEstimateChangedNotification;

@interface WebResource : NSObject <NSCoding, NSCopying>
- (instancetype)initWithData:(NSData *)data URL:(NSURL *)URL MIMEType:(NSString *)MIMEType
            textEncodingName:(NSString *)name frameName:(NSString *)frameName;
@property(nonatomic, readonly, copy) NSData *data;
@property(nonatomic, readonly, copy) NSURL *URL;
@property(nonatomic, readonly, copy) NSString *MIMEType;
@property(nonatomic, readonly, copy) NSString *textEncodingName;
@property(nonatomic, readonly, copy) NSString *frameName;
@end

FOUNDATION_EXPORT NSString *const WebArchivePboardType;
@interface WebArchive : NSObject <NSCoding, NSCopying>
- (instancetype)initWithMainResource:(WebResource *)mainResource subresources:(NSArray *)subresources
                     subframeArchives:(NSArray *)subframeArchives;
- (instancetype)initWithData:(NSData *)data;
@property(nonatomic, readonly, retain) WebResource *mainResource;
@property(nonatomic, readonly, copy) NSArray *subresources;
@property(nonatomic, readonly, copy) NSArray *subframeArchives;
@property(nonatomic, readonly, copy) NSData *data;
@end

@protocol WebFrameLoadDelegate <NSObject>
@optional
- (void)webView:(WebView *)view didStartProvisionalLoadForFrame:(WebFrame *)frame;
- (void)webView:(WebView *)view didReceiveServerRedirectForProvisionalLoadForFrame:(WebFrame *)frame;
- (void)webView:(WebView *)view didCommitLoadForFrame:(WebFrame *)frame;
- (void)webView:(WebView *)view didFinishLoadForFrame:(WebFrame *)frame;
- (void)webView:(WebView *)view didFailLoadWithError:(NSError *)error forFrame:(WebFrame *)frame;
- (void)webView:(WebView *)view didFailProvisionalLoadWithError:(NSError *)error forFrame:(WebFrame *)frame;
- (void)webView:(WebView *)view windowScriptObjectAvailable:(WebScriptObject *)windowScriptObject;
@end
@protocol WebPolicyDecisionListener <NSObject>
- (void)use;
- (void)ignore;
- (void)download;
@end
@protocol WebPolicyDelegate <NSObject>
@optional
- (void)webView:(WebView *)view decidePolicyForNavigationAction:(NSDictionary *)action
        request:(NSURLRequest *)request frame:(WebFrame *)frame
        decisionListener:(id<WebPolicyDecisionListener>)listener;
@end
@interface WebDataSource : NSObject
@property(nonatomic,readonly) NSURLRequest *initialRequest;
@property(nonatomic,readonly) NSURLRequest *request;
@property(nonatomic,readonly) NSData *data;
@property(nonatomic,readonly) WebFrame *webFrame;
@end
@interface WebFrame : NSObject
@property(nonatomic,readonly) WebDataSource *dataSource;
@property(nonatomic,readonly) DOMDocument *DOMDocument;
- (void)loadHTMLString:(NSString *)string baseURL:(NSURL *)baseURL;
- (void)loadRequest:(NSURLRequest *)request;
@end
@interface WebView : NSView
@property(nonatomic, copy) NSString *customUserAgent;
@property(nonatomic, copy) NSString *applicationNameForUserAgent;
- (NSString *)userAgentForURL:(NSURL *)url;
@property(readonly) WebFrame *mainFrame;
@property(readonly) WebScriptObject *windowScriptObject;
@property(readonly) double estimatedProgress;
@property(retain) WebPreferences *preferences;
@property(nonatomic, assign) id<WebFrameLoadDelegate> frameLoadDelegate;
@property(nonatomic, assign) id UIDelegate;
@property(nonatomic, assign) id<WebPolicyDelegate> policyDelegate;
- (void)stopLoading:(id)sender;
- (instancetype)initWithFrame:(NSRect)frame
                    frameName:(NSString *)frameName
                    groupName:(NSString *)groupName;
@end

@interface WebScriptObject : NSObject
- (id)evaluateWebScript:(NSString *)script;
- (id)callWebScriptMethod:(NSString *)method withArguments:(NSArray *)arguments;
@end

@class DOMElement, DOMHTMLCollection;
@interface DOMObject : WebScriptObject @end
@interface DOMNode : DOMObject
@property(readonly) NSString *nodeName;
@property(readonly) NSString *nodeValue;
@property(readonly) NSString *textContent;
@property(readonly) unsigned short nodeType;
@property(readonly) DOMNode *firstChild, *nextSibling, *parentNode;
@end
@interface DOMElement : DOMNode
@property(readonly) NSString *tagName;
- (NSString *)getAttribute:(NSString *)name;
- (DOMHTMLCollection *)getElementsByTagName:(NSString *)name;
@end
@interface DOMCharacterData : DOMNode
@property(readonly) NSString *data;
@property(readonly) unsigned length;
@end
@interface DOMText : DOMCharacterData @end
@interface DOMDocument : DOMNode
@property(readonly) DOMElement *documentElement;
- (DOMElement *)getElementById:(NSString *)name;
- (DOMHTMLCollection *)getElementsByTagName:(NSString *)name;
@end
@interface DOMHTMLCollection : DOMObject
@property(readonly) unsigned length;
- (DOMNode *)item:(unsigned)index;
- (DOMNode *)namedItem:(NSString *)name;
@end
