/* SPDX-License-Identifier: MIT */
#import "WKConfigurationInternal.h"
#import <WebKit/WKWebView.h>
#import <WebKit/WKWebsiteDataStore.h>
#import <Foundation/NSException.h>
#import <Foundation/NSNotification.h>
#import <Foundation/NSNull.h>

static void invalidArgument(NSString *reason) __attribute__((noreturn));
static void invalidArgument(NSString *reason) {
    @throw [NSException exceptionWithName:NSInvalidArgumentException reason:reason userInfo:nil];
}

@interface WKScriptMessage ()
- (instancetype)initWithName:(NSString *)name body:(id)body webView:(WKWebView *)view;
@end

@implementation WKScriptMessage {
    __weak WKWebView *_webView;
}
- (instancetype)initWithName:(NSString *)name body:(id)body webView:(WKWebView *)view {
    if ((self = [super init])) {
        _name = [name copy];
        _body = [body retain];
        _webView = view;
    }
    return self;
}
- (WKWebView *)webView {
    return _webView;
}
- (void)dealloc {
    [_name release];
    [_body release];
    [super dealloc];
}
@end

@implementation WKUserScript
- (instancetype)initWithSource:(NSString *)source injectionTime:(WKUserScriptInjectionTime)time forMainFrameOnly:(BOOL)mainFrameOnly {
    if (![source isKindOfClass:NSString.class] ||
        (time!=WKUserScriptInjectionTimeAtDocumentStart && time!=WKUserScriptInjectionTimeAtDocumentEnd))
        invalidArgument(@"A user script requires a source string and a valid injection time");
    if ((self=[super init])) {
        _source=[source copy];
        _injectionTime=time;
        _forMainFrameOnly=mainFrameOnly;
    }
    return self;
}
- (id)copyWithZone:(NSZone *)zone { (void)zone; return [self retain]; }
- (void)dealloc { [_source release]; [super dealloc]; }
@end

@implementation WKUserContentController {
    NSMutableArray<WKUserScript *> *_scripts;
    NSMutableDictionary<NSString *, id<WKScriptMessageHandler>> *_handlers;
}
- (instancetype)init {
    if ((self = [super init])) {
        _handlers = [[NSMutableDictionary alloc] init];
        _scripts = [[NSMutableArray alloc] init];
    }
    return self;
}
- (NSArray<WKUserScript *> *)userScripts { return [[_scripts copy] autorelease]; }
- (void)addUserScript:(WKUserScript *)script {
    if (![script isKindOfClass:WKUserScript.class]) invalidArgument(@"A WKUserScript is required");
    [_scripts addObject:script];
    [self mineNotifyHandlerChange];
}
- (void)removeAllUserScripts {
    if (!_scripts.count) return;
    [_scripts removeAllObjects];
    [self mineNotifyHandlerChange];
}
- (void)addScriptMessageHandler:(id<WKScriptMessageHandler>)handler name:(NSString *)name {
    if (!handler || !name)
        invalidArgument(@"A script message handler and name are required");
    if ([_handlers objectForKey:name])
        invalidArgument([NSString stringWithFormat:@"A script message handler is already registered for '%@'", name]);
    [_handlers setObject:handler forKey:name];
    [self mineNotifyHandlerChange];
}
- (void)removeScriptMessageHandlerForName:(NSString *)name {
    if (![_handlers objectForKey:name])
        return;
    [_handlers removeObjectForKey:name];
    [self mineNotifyHandlerChange];
}
- (void)removeAllScriptMessageHandlers {
    if (!_handlers.count)
        return;
    [_handlers removeAllObjects];
    [self mineNotifyHandlerChange];
}
- (void)mineNotifyHandlerChange {
    @autoreleasepool {
        [[NSNotificationCenter defaultCenter]
            postNotificationName:MineWKScriptMessageHandlersDidChangeNotification object:self];
    }
}
- (NSArray<NSString *> *)mineScriptMessageHandlerNames {
    return _handlers.allKeys;
}
- (BOOL)mineDispatchScriptMessageNamed:(NSString *)name body:(id)body webView:(WKWebView *)view {
    id<WKScriptMessageHandler> handler = [[_handlers objectForKey:name] retain];
    if (!handler)
        return NO;
    WKScriptMessage *message = [[WKScriptMessage alloc] initWithName:name body:body webView:view];
    @try {
        [handler userContentController:self didReceiveScriptMessage:message];
    } @finally {
        [message release];
        [handler release];
    }
    return YES;
}
- (void)dealloc {
    [_scripts release];
    [_handlers release];
    [super dealloc];
}
@end

@interface WKPreferences ()
@property(nonatomic, getter=_developerExtrasEnabled, setter=_setDeveloperExtrasEnabled:) BOOL developerExtrasEnabled;
@property(nonatomic, getter=_allowFileAccessFromFileURLs, setter=_setAllowFileAccessFromFileURLs:) BOOL allowFileAccessFromFileURLs;
@end

@implementation WKPreferences
- (instancetype)init {
    if ((self = [super init])) {
        _javaScriptCanOpenWindowsAutomatically = YES;
        _javaScriptEnabled = YES;
        _elementFullscreenEnabled = YES;
    }
    return self;
}
- (BOOL)_fullScreenEnabled { return self.elementFullscreenEnabled; }
- (void)_setFullScreenEnabled:(BOOL)enabled { self.elementFullscreenEnabled = enabled; }
@end

static BOOL asciiLetter(unichar character) {
    return (character >= 'A' && character <= 'Z') || (character >= 'a' && character <= 'z');
}

static NSString *canonicalScheme(NSString *scheme) {
    NSUInteger count = scheme.length;
    if (!count || !asciiLetter([scheme characterAtIndex:0]))
        return nil;
    for (NSUInteger index = 1; index < count; ++index) {
        unichar character = [scheme characterAtIndex:index];
        if (!(asciiLetter(character) || (character >= '0' && character <= '9') ||
              character == '+' || character == '-' || character == '.'))
            return nil;
    }
    return scheme.lowercaseString;
}

BOOL mineWKHandlesURLScheme(NSString *scheme) {
    scheme = scheme.lowercaseString;
    static NSString *const names[] = {
        @"about", @"applewebdata", @"blob", @"data", @"file", @"ftp", @"http", @"https",
        @"javascript", @"safari-extension", @"webkit-fake-url", @"ws", @"wss",
    };
    for (NSUInteger index = 0; index < sizeof(names) / sizeof(*names); ++index) {
        if ([scheme isEqualToString:names[index]])
            return YES;
    }
    return NO;
}


@interface WKWebViewConfiguration ()
// Cocoa clients configure this private preference with KVC. Keep the request
// with its configuration; origin checks are enforced by the web backend.
@property(nonatomic, getter=_allowUniversalAccessFromFileURLs, setter=_setAllowUniversalAccessFromFileURLs:)
    BOOL allowUniversalAccessFromFileURLs;
@end

@implementation WKWebViewConfiguration {
    NSMutableDictionary<NSString *, id> *_urlSchemeHandlers;
}
@synthesize preferences = _preferences;
@synthesize processPool = _processPool;
@synthesize userContentController = _userContentController;
@synthesize websiteDataStore = _websiteDataStore;

- (instancetype)init {
    if ((self = [super init]))
        _allowsAirPlayForMediaPlayback = YES;
    return self;
}
- (WKProcessPool *)processPool {
    if (!_processPool)
        _processPool = [[WKProcessPool alloc] init];
    return _processPool;
}
- (WKPreferences *)preferences {
    if (!_preferences)
        _preferences = [[WKPreferences alloc] init];
    return _preferences;
}
- (WKUserContentController *)userContentController {
    if (!_userContentController)
        _userContentController = [[WKUserContentController alloc] init];
    return _userContentController;
}
- (WKWebsiteDataStore *)websiteDataStore {
    return _websiteDataStore ?: [WKWebsiteDataStore defaultDataStore];
}
- (void)setURLSchemeHandler:(id<WKURLSchemeHandler>)handler forURLScheme:(NSString *)scheme {
    NSString *key = canonicalScheme(scheme);
    if (!key || [WKWebView handlesURLScheme:key])
        invalidArgument([NSString stringWithFormat:@"'%@' cannot be used as a custom URL scheme", scheme]);
    if ([_urlSchemeHandlers objectForKey:key])
        invalidArgument([NSString stringWithFormat:@"A URL scheme handler is already registered for '%@'", scheme]);
    if (!_urlSchemeHandlers)
        _urlSchemeHandlers = [[NSMutableDictionary alloc] init];
    [_urlSchemeHandlers setObject:(id)handler ?: [NSNull null] forKey:key];
}
- (id<WKURLSchemeHandler>)urlSchemeHandlerForURLScheme:(NSString *)scheme {
    id handler = [_urlSchemeHandlers objectForKey:canonicalScheme(scheme)];
    return handler == [NSNull null] ? nil : handler;
}
- (NSArray<NSString *> *)mineURLSchemeHandlerNames {
    return _urlSchemeHandlers ? _urlSchemeHandlers.allKeys : @[];
}
- (id)copyWithZone:(NSZone *)zone {
    WKWebViewConfiguration *copy = [[[self class] allocWithZone:zone] init];
    copy.processPool = self.processPool;
    copy->_allowUniversalAccessFromFileURLs = _allowUniversalAccessFromFileURLs;
    [copy->_preferences release];
    copy->_preferences = [_preferences retain];
    [copy->_userContentController release];
    copy->_userContentController = [_userContentController retain];
    [copy->_websiteDataStore release];
    copy->_websiteDataStore = [_websiteDataStore retain];
    [copy->_urlSchemeHandlers release];
    copy->_urlSchemeHandlers = [_urlSchemeHandlers mutableCopy];
    [copy->_applicationNameForUserAgent release];
    copy->_applicationNameForUserAgent = [_applicationNameForUserAgent copy];
    copy->_suppressesIncrementalRendering = _suppressesIncrementalRendering;
    copy->_allowsAirPlayForMediaPlayback = _allowsAirPlayForMediaPlayback;
    return copy;
}
- (void)dealloc {
    [_processPool release];
    [_preferences release];
    [_userContentController release];
    [_websiteDataStore release];
    [_applicationNameForUserAgent release];
    [_urlSchemeHandlers release];
    [super dealloc];
}
@end
