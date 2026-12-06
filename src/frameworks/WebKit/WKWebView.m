/* SPDX-License-Identifier: MIT */
#import <Foundation/Foundation.h>
#import <WebKit/WKWebView.h>
#import <AppKit/NSEvent.h>
#import <AppKit/NSWindow.h>
#import "WebKitDrawing.h"
#import "WKConfigurationInternal.h"
#import "WKSessionTransport.h"
#import "WKURLSchemeTaskInternal.h"
#include <dispatch/dispatch.h>
#include <math.h>
#include <mine/web_frame_abi.h>
#include <mine/web_session_abi.h>

/* Shared with the website-data-store implementation. */
@interface NSObject (MineWKWebsiteSession)
- (NSString *)mineDataDirectory;
- (void)mineCookiesChanged;
- (void)mineAttachCookieSession:(MineWKSession *)session;
- (void)mineDetachCookieSession:(MineWKSession *)session;
@end

@interface WKNavigation ()
@property(nonatomic) BOOL mineCommitted;
@end

@implementation WKNavigation
@end

static NSError *webError(NSString *message) {
    return [NSError errorWithDomain:@"WKErrorDomain" code:1 userInfo:
            @{NSLocalizedDescriptionKey:message ?: @"WebKit operation failed"}];
}

static NSString *textFromBytes(NSData *body) {
    return [[[NSString alloc] initWithData:body encoding:NSUTF8StringEncoding] autorelease];
}

static BOOL viewport(NSRect bounds, uint32_t *width, uint32_t *height) {
    double w = ceil(bounds.size.width), h = ceil(bounds.size.height);
    if (!isfinite(w) || !isfinite(h) || w < 0 || h < 0 || w > MINE_WEB_MAX_SIDE ||
        h > MINE_WEB_MAX_SIDE || w * h > MINE_WEB_MAX_PIXELS)
        return NO;
    *width = w > 0 ? (uint32_t)w : 1;
    *height = h > 0 ? (uint32_t)h : 1;
    return YES;
}

static uint32_t webModifiers(NSEventModifierFlags flags) {
    return (flags & NSEventModifierFlagShift ? MINE_WEB_SHIFT : 0) |
        (flags & NSEventModifierFlagControl ? MINE_WEB_CONTROL : 0) |
        (flags & NSEventModifierFlagOption ? MINE_WEB_OPTION : 0) |
        (flags & NSEventModifierFlagCommand ? MINE_WEB_COMMAND : 0) |
        (flags & NSEventModifierFlagCapsLock ? MINE_WEB_CAPS_LOCK : 0);
}
static uint32_t webEventTime(NSEvent *event) {
    double milliseconds = event.timestamp * 1000;
    return isfinite(milliseconds) && milliseconds > 0 ? (uint32_t)fmod(milliseconds, 4294967296.0) : 0;
}

@implementation WKWebView {
    BOOL _drawsBackground;
    WKWebViewConfiguration *_configuration;
    MineWKSession *_session;
    NSArray *_messageNames;
    NSMutableDictionary *_navigations;
    NSArray<WKUserScript *> *_installedScripts;
    NSMutableDictionary<NSNumber *, MineWKURLSchemeTask *> *_schemeTasks;
    __weak id<WKNavigationDelegate> _navigationDelegate;
    __weak id<WKUIDelegate> _UIDelegate;
    NSURL *_URL;
    NSString *_title;
    NSString *_customUserAgent;
    NSData *_pixels;
    NSImage *_gpuImage;
    uint32_t _width, _height, _pixelWidth, _pixelHeight, _activeNavigation;
    BOOL _loading, _snapshotPending, _snapshotAgain, _closingSession;
    double _estimatedProgress;
    uint32_t _legacyOptions,_backingScale;
    BOOL _sharedFrames,_sessionReady,_snapshotOnReady;
    struct mine_web_frame _sharedFrame;
    uint64_t _fallbackFrameToken;
}
@synthesize navigationDelegate = _navigationDelegate, UIDelegate = _UIDelegate;
@synthesize URL = _URL, customUserAgent = _customUserAgent;
@synthesize title = _title;
+ (BOOL)handlesURLScheme:(NSString *)scheme {
    return mineWKHandlesURLScheme(scheme);
}
@synthesize estimatedProgress = _estimatedProgress, loading = _loading;

- (instancetype)initWithFrame:(NSRect)frame {
    WKWebViewConfiguration *configuration = [[[WKWebViewConfiguration alloc] init] autorelease];
    return [self initWithFrame:frame configuration:configuration];
}
- (instancetype)initWithFrame:(NSRect)frame configuration:(WKWebViewConfiguration *)configuration {
    if ((self = [super initWithFrame:frame])) {
        _drawsBackground = YES;
        _configuration = [configuration copy];
        if (!_configuration)
            _configuration = [[WKWebViewConfiguration alloc] init];
        _navigations = [[NSMutableDictionary alloc] init];
        [[NSNotificationCenter defaultCenter] addObserver:self
            selector:@selector(mineScriptHandlersChanged:)
            name:MineWKScriptMessageHandlersDidChangeNotification
            object:_configuration.userContentController];
    }
    return self;
}
- (WKWebViewConfiguration *)configuration {
    return [[_configuration copy] autorelease];
}
- (BOOL)isFlipped { return YES; }
- (BOOL)acceptsFirstResponder { return YES; }
- (BOOL)becomeFirstResponder {
    if ([self mineEnsureSession])
        [_session sendOperation:MINE_WEB_FOCUS detail:1 body:nil completion:nil];
    return YES;
}
- (BOOL)resignFirstResponder {
    [_session sendOperation:MINE_WEB_FOCUS detail:0 body:nil completion:nil];
    return YES;
}
- (uint32_t)mineRenderingOptions {
    WKPreferences *preferences = _configuration.preferences;
    return _legacyOptions | (_drawsBackground ? 0 : MINE_WEB_TRANSPARENT_BACKGROUND) |
        (preferences.javaScriptEnabled ? 0 : MINE_WEB_DISABLE_JAVASCRIPT) |
        (preferences.javaScriptCanOpenWindowsAutomatically ? 0 : MINE_WEB_DISABLE_SCRIPT_WINDOWS) |
        (preferences.elementFullscreenEnabled ? 0 : MINE_WEB_DISABLE_FULLSCREEN);
}
- (void)setDrawsBackground:(BOOL)value {
    if (_drawsBackground == value) return;
    _drawsBackground = value;
    [_session sendOperation:MINE_WEB_OPTIONS detail:[self mineRenderingOptions] body:nil completion:nil];
    self.needsDisplay = YES;
}
- (void)mineSetLegacyOptions:(uint32_t)options {
    if (_legacyOptions == options) return;
    _legacyOptions = options;
    [_session sendOperation:MINE_WEB_OPTIONS detail:[self mineRenderingOptions] body:nil completion:nil];
}
- (void)mineResetLegacySnapshot {
    if(_sharedFrame.token)mine_web_frame_release(_sharedFrame.token);
    _sharedFrame=(struct mine_web_frame){0};
    _fallbackFrameToken=0;
    [_pixels release]; _pixels = nil;
    [_gpuImage release]; _gpuImage = nil;
    _pixelWidth = _pixelHeight = 0;
}
- (BOOL)mineDrawSnapshotInContext:(NSGraphicsContext *)context bounds:(NSRect)bounds dirty:(NSRect)dirty {
    if(!context)return NO;
    if(_sharedFrame.token) {
        MineCanvas canvas=[context mineCanvas];
        if(canvas.gpu) {
            struct mine_web_frame_draw record={0};
            record.token=_sharedFrame.token;record.renderer=canvas.gpu;
            record.state=mineGPUState(canvas,0xffffffff,MINE_UI_SOURCE_OVER);
            record.source=(struct mine_ui_gpu_rect){0,0,_sharedFrame.width,_sharedFrame.height};
            record.destination=(struct mine_ui_gpu_rect){bounds.origin.x,bounds.origin.y,bounds.size.width,bounds.size.height};
            if(!mine_web_frame_draw(&record))return YES;
        }
        if(_fallbackFrameToken!=_sharedFrame.token) {
            _fallbackFrameToken=_sharedFrame.token;
            [self mineRequestCPUSnapshot];
        }
        // A CPU consumer does not sample this DMA-BUF. Retire its unused lease
        // so WPE can publish the next real document frame without waiting for
        // a GPU presentation which this drawing context cannot submit.
        mine_web_frame_release(_sharedFrame.token);
        _sharedFrame=(struct mine_web_frame){0};
    }
    if(!_pixels)return _sharedFrames;
    mineWebDrawPixels(context, bounds, dirty, _pixels.bytes, _pixelWidth, _pixelHeight, &_gpuImage);
    return YES;
}
- (BOOL)mineEventPoint:(NSEvent *)event output:(NSPoint *)point {
    if (![self mineEnsureSession]) return NO;
    NSRect bounds = self.bounds;
    if (!(bounds.size.width > 0 && bounds.size.height > 0)) return NO;
    NSPoint local = [self convertPoint:event.locationInWindow fromView:nil];
    *point = NSMakePoint((local.x - bounds.origin.x) * _width / bounds.size.width,
        (local.y - bounds.origin.y) * _height / bounds.size.height);
    return isfinite(point->x) && isfinite(point->y);
}
- (void)mineSendPointer:(NSEvent *)event action:(uint32_t)action {
    NSPoint point;
    if (![self mineEventPoint:event output:&point]) return;
    BOOL crossing = action == MINE_WEB_POINTER_ENTER || action == MINE_WEB_POINTER_LEAVE;
    struct mine_web_pointer_event value = {point.x, point.y, action, crossing ? 0 : (uint32_t)event.buttonNumber,
        webModifiers(event.modifierFlags), webEventTime(event), crossing ? 0 : (uint32_t)MAX(0,event.clickCount), 0};
    [_session sendOperation:MINE_WEB_POINTER detail:0 body:[NSData dataWithBytes:&value length:sizeof(value)] completion:nil];
}
- (void)mouseDown:(NSEvent *)event { [self.window makeFirstResponder:self]; [self mineSendPointer:event action:MINE_WEB_POINTER_DOWN]; }
- (void)mouseUp:(NSEvent *)event { [self mineSendPointer:event action:MINE_WEB_POINTER_UP]; }
- (void)mouseDragged:(NSEvent *)event { [self mineSendPointer:event action:MINE_WEB_POINTER_MOVE]; }
- (void)rightMouseDown:(NSEvent *)event { [self mineSendPointer:event action:MINE_WEB_POINTER_DOWN]; }
- (void)rightMouseUp:(NSEvent *)event { [self mineSendPointer:event action:MINE_WEB_POINTER_UP]; }
- (void)rightMouseDragged:(NSEvent *)event { [self mineSendPointer:event action:MINE_WEB_POINTER_MOVE]; }
- (void)otherMouseDown:(NSEvent *)event { [self mineSendPointer:event action:MINE_WEB_POINTER_DOWN]; }
- (void)otherMouseUp:(NSEvent *)event { [self mineSendPointer:event action:MINE_WEB_POINTER_UP]; }
- (void)otherMouseDragged:(NSEvent *)event { [self mineSendPointer:event action:MINE_WEB_POINTER_MOVE]; }
- (void)mouseMoved:(NSEvent *)event { [self mineSendPointer:event action:MINE_WEB_POINTER_MOVE]; }
- (void)mouseEntered:(NSEvent *)event { [self mineSendPointer:event action:MINE_WEB_POINTER_ENTER]; }
- (void)mouseExited:(NSEvent *)event { [self mineSendPointer:event action:MINE_WEB_POINTER_LEAVE]; }
- (void)scrollWheel:(NSEvent *)event {
    NSPoint point;
    if (![self mineEventPoint:event output:&point]) return;
    struct mine_web_scroll_event value = {point.x, point.y, event.scrollingDeltaX, event.scrollingDeltaY,
        webModifiers(event.modifierFlags), webEventTime(event), event.hasPreciseScrollingDeltas, 0};
    [_session sendOperation:MINE_WEB_SCROLL detail:0 body:[NSData dataWithBytes:&value length:sizeof(value)] completion:nil];
}
- (void)mineSendKey:(NSEvent *)event pressed:(BOOL)pressed {
    if (![self mineEnsureSession]) return;
    BOOL key = event.type == NSEventTypeKeyDown || event.type == NSEventTypeKeyUp;
    NSData *text = key ? [event.characters dataUsingEncoding:NSUTF8StringEncoding] : nil;
    struct mine_web_key_event value = {pressed, event.keyCode, webModifiers(event.modifierFlags),
        webEventTime(event), (uint32_t)text.length, key ? event.isARepeat : NO};
    NSMutableData *body = [NSMutableData dataWithBytes:&value length:sizeof(value)];
    if (text) [body appendData:text];
    [_session sendOperation:MINE_WEB_KEY detail:0 body:body completion:nil];
}
- (void)keyDown:(NSEvent *)event { [self mineSendKey:event pressed:YES]; }
- (void)keyUp:(NSEvent *)event { [self mineSendKey:event pressed:NO]; }
- (void)flagsChanged:(NSEvent *)event {
    NSEventModifierFlags mask = event.keyCode == 54 || event.keyCode == 55 ? NSEventModifierFlagCommand :
        event.keyCode == 56 || event.keyCode == 60 ? NSEventModifierFlagShift :
        event.keyCode == 58 || event.keyCode == 61 ? NSEventModifierFlagOption :
        event.keyCode == 59 || event.keyCode == 62 ? NSEventModifierFlagControl : NSEventModifierFlagCapsLock;
    [self mineSendKey:event pressed:(event.modifierFlags & mask) != 0];
}
- (void)insertText:(id)input {
    NSString *text = [input isKindOfClass:NSString.class] ? input :
        [input respondsToSelector:@selector(string)] ? [input string] : nil;
    if (text.length && [self mineEnsureSession])
        [_session sendOperation:MINE_WEB_INSERT_TEXT detail:0 body:[text dataUsingEncoding:NSUTF8StringEncoding] completion:nil];
}
- (void)mineEditingCommand:(uint32_t)command {
    if ([self mineEnsureSession])
        [_session sendOperation:MINE_WEB_EDITING detail:command body:nil completion:nil];
}
- (void)copy:(id)sender { (void)sender; [self mineEditingCommand:MINE_WEB_EDIT_COPY]; }
- (void)cut:(id)sender { (void)sender; [self mineEditingCommand:MINE_WEB_EDIT_CUT]; }
- (void)paste:(id)sender { (void)sender; [self mineEditingCommand:MINE_WEB_EDIT_PASTE]; }
- (void)selectAll:(id)sender { (void)sender; [self mineEditingCommand:MINE_WEB_EDIT_SELECT_ALL]; }
- (void)undo:(id)sender { (void)sender; [self mineEditingCommand:MINE_WEB_EDIT_UNDO]; }
- (void)redo:(id)sender { (void)sender; [self mineEditingCommand:MINE_WEB_EDIT_REDO]; }
- (BOOL)performKeyEquivalent:(NSEvent *)event {
    if (self.window.firstResponder != self || !(event.modifierFlags & NSEventModifierFlagCommand) ||
        (event.modifierFlags & (NSEventModifierFlagControl | NSEventModifierFlagOption)))
        return [super performKeyEquivalent:event];
    NSString *key = event.charactersIgnoringModifiers.lowercaseString;
    if ([key isEqualToString:@"a"]) [self selectAll:self];
    else if ([key isEqualToString:@"c"]) [self copy:self];
    else if ([key isEqualToString:@"x"]) [self cut:self];
    else if ([key isEqualToString:@"v"]) [self paste:self];
    else if ([key isEqualToString:@"z"]) {
        if (event.modifierFlags & NSEventModifierFlagShift) [self redo:self]; else [self undo:self];
    } else return [super performKeyEquivalent:event];
    return YES;
}

- (void)mineScriptHandlersChanged:(NSNotification *)notification {
    (void)notification;
    if (!_session)
        return;
    NSArray *next = [_configuration.userContentController mineScriptMessageHandlerNames];
    for (NSString *name in _messageNames)
        if (![next containsObject:name])
            [_session sendOperation:MINE_WEB_REMOVE_HANDLER detail:0
                               body:[name dataUsingEncoding:NSUTF8StringEncoding] completion:nil];
    for (NSString *name in next)
        if (![_messageNames containsObject:name])
            [_session sendOperation:MINE_WEB_ADD_HANDLER detail:0
                               body:[name dataUsingEncoding:NSUTF8StringEncoding] completion:nil];
    [_messageNames release];
    _messageNames = [next copy];
    NSArray<WKUserScript *> *scripts = _configuration.userContentController.userScripts;
    if ([_installedScripts isEqualToArray:scripts]) return;
    NSUInteger start=0;
    while (start<_installedScripts.count && start<scripts.count && scripts[start]==_installedScripts[start]) ++start;
    if (start<_installedScripts.count) {
        [_session sendOperation:MINE_WEB_CLEAR_USER_SCRIPTS detail:0 body:nil completion:nil];
        start=0;
    }
    for (NSUInteger i=start;i<scripts.count;++i) {
        WKUserScript *script=scripts[i];
        uint32_t flags=(uint32_t)script.injectionTime | (script.isForMainFrameOnly ? 2u : 0u);
        [_session sendOperation:MINE_WEB_ADD_USER_SCRIPT detail:flags
                           body:[script.source dataUsingEncoding:NSUTF8StringEncoding] completion:nil];
    }
    [_installedScripts release];
    _installedScripts=[scripts copy];
}
- (BOOL)mineEnsureSession {
    if (_closingSession)
        return NO;
    if (_session)
        return YES;
    uint32_t width, height;
    if (!viewport(self.bounds, &width, &height))
        return NO;
    WKPreferences *preferences = _configuration.preferences;
    uint32_t options = ([preferences _developerExtrasEnabled] ? MINE_WEB_DEVELOPER_EXTRAS : 0) |
        ([preferences _allowFileAccessFromFileURLs] ? MINE_WEB_FILE_ACCESS_FROM_FILES : 0) |
        [self mineRenderingOptions];
    id store = _configuration.websiteDataStore;
    NSString *directory = [store respondsToSelector:@selector(mineDataDirectory)] ? [store mineDataDirectory] : nil;
    __weak WKWebView *weakView = self;
    _session = [[MineWKSession alloc] initWithWidth:(int)width height:(int)height
          dataDirectory:directory options:options
          eventHandler:^(struct mine_web_session_packet packet, NSData *body) {
              WKWebView *view = [weakView retain];
              [view mineSessionEvent:packet body:body];
              [view release];
          }];
    if (!_session)
        return NO;
    _width=width;_height=height;
    [self mineViewportChanged];
    if ([store respondsToSelector:@selector(mineAttachCookieSession:)])
        [store mineAttachCookieSession:_session];
    [self mineScriptHandlersChanged:nil];
    for (NSString *scheme in [_configuration mineURLSchemeHandlerNames]) {
        // The embedding app may override +handlesURLScheme:. Built-in
        // schemes still use the browser's native network and origin policy.
        if (!mineWKHandlesURLScheme(scheme) && [_configuration urlSchemeHandlerForURLScheme:scheme])
            [_session sendOperation:MINE_WEB_REGISTER_SCHEME detail:0
                               body:[scheme dataUsingEncoding:NSUTF8StringEncoding] completion:nil];
    }
    if (_customUserAgent)
        [_session sendOperation:MINE_WEB_USER_AGENT detail:0
                           body:[_customUserAgent dataUsingEncoding:NSUTF8StringEncoding] completion:nil];
    return YES;
}
- (void)mineReleaseSession {
    if (!_session || _closingSession)
        return;
    _closingSession = YES;
    @try {
        [self mineStopAllSchemeTasks];
    } @finally {
        id store = _configuration.websiteDataStore;
        if ([store respondsToSelector:@selector(mineDetachCookieSession:)])
            [store mineDetachCookieSession:_session];
        [_session invalidate];
        [_session release];
        _session = nil;
        [_messageNames release];
        _messageNames = nil;
        [_installedScripts release];
        _installedScripts = nil;
        _snapshotPending=_snapshotAgain=NO;
        _sharedFrames=_sessionReady=_snapshotOnReady=NO;
        if(_sharedFrame.token)mine_web_frame_release(_sharedFrame.token);
        _sharedFrame=(struct mine_web_frame){0};
        _backingScale=0;_fallbackFrameToken=0;
        _closingSession = NO;
    }
}
- (void)setCustomUserAgent:(NSString *)agent {
    NSString *next = [agent copy];
    [_customUserAgent release];
    _customUserAgent = next;
    [_session sendOperation:MINE_WEB_USER_AGENT detail:0
                       body:[agent dataUsingEncoding:NSUTF8StringEncoding] completion:nil];
}
- (void)mineSetProgress:(double)progress {
    if (_estimatedProgress == progress)
        return;
    [self willChangeValueForKey:@"estimatedProgress"];
    _estimatedProgress = progress;
    [self didChangeValueForKey:@"estimatedProgress"];
}
- (void)mineSetLoading:(BOOL)loading {
    if (_loading == loading)
        return;
    [self willChangeValueForKey:@"loading"];
    _loading = loading;
    [self didChangeValueForKey:@"loading"];
}
- (void)mineSetURL:(NSURL *)url {
    if (_URL == url || [_URL isEqual:url])
        return;
    [self willChangeValueForKey:@"URL"];
    NSURL *next = [url copy];
    [_URL release];
    _URL = next;
    [self didChangeValueForKey:@"URL"];
}
- (void)mineSetTitle:(NSString *)title {
    if (_title == title || [_title isEqualToString:title]) return;
    [self willChangeValueForKey:@"title"];
    NSString *next = [title copy];
    [_title release];
    _title = next;
    [self didChangeValueForKey:@"title"];
}
- (void)mineNavigationFailure:(WKNavigation *)navigation message:(NSString *)message {
    id<WKNavigationDelegate> delegate = [_navigationDelegate retain];
    NSError *error = webError(message);
    if (navigation.mineCommitted) {
        if ([delegate respondsToSelector:@selector(webView:didFailNavigation:withError:)])
            [delegate webView:self didFailNavigation:navigation withError:error];
    } else if ([delegate respondsToSelector:@selector(webView:didFailProvisionalNavigation:withError:)]) {
        [delegate webView:self didFailProvisionalNavigation:navigation withError:error];
    }
    [delegate release];
}
- (WKNavigation *)mineRejectNavigation:(NSString *)message {
    WKNavigation *navigation = [[[WKNavigation alloc] init] autorelease];
    dispatch_async(dispatch_get_main_queue(), ^{ [self mineNavigationFailure:navigation message:message]; });
    return navigation;
}
- (WKNavigation *)mineBeginNavigation:(uint32_t)operation detail:(uint32_t)detail body:(NSData *)body {
    if (![self mineEnsureSession])
        return [self mineRejectNavigation:@"WebKit process could not be started"];
    uint32_t identifier = [_session sendOperation:operation detail:detail body:body completion:nil];
    if (!identifier)
        return [self mineRejectNavigation:@"WebKit navigation exceeds the session limit"];
    WKNavigation *navigation = [[[WKNavigation alloc] init] autorelease];
    [_navigations setObject:navigation forKey:@(identifier)];
    return navigation;
}
- (WKNavigation *)loadHTMLString:(NSString *)string baseURL:(NSURL *)baseURL {
    NSData *base = [baseURL.absoluteString dataUsingEncoding:NSUTF8StringEncoding];
    NSData *html = [string dataUsingEncoding:NSUTF8StringEncoding];
    if (!html || html.length > MINE_WEB_MAX_BYTES ||
        base.length > MINE_WEB_SESSION_MAX_BODY - html.length)
        return [self mineRejectNavigation:@"Invalid or oversized HTML document"];
    NSMutableData *payload = [NSMutableData dataWithCapacity:base.length + html.length];
    if (base)
        [payload appendData:base];
    [payload appendData:html];
    return [self mineBeginNavigation:MINE_WEB_LOAD_HTML detail:(uint32_t)base.length body:payload];
}
- (WKNavigation *)loadRequest:(NSURLRequest *)request {
    NSString *method = request.HTTPMethod ?: @"GET";
    NSData *uri = [request.URL.absoluteString dataUsingEncoding:NSUTF8StringEncoding];
    if (!uri.length || ![method isEqualToString:@"GET"] || request.HTTPBody.length ||
        request.allHTTPHeaderFields.count)
        return [self mineRejectNavigation:@"Unsupported WebKit URL request"];
    return [self mineBeginNavigation:MINE_WEB_LOAD_URI detail:0 body:uri];
}
- (WKNavigation *)reload {
    return _URL ? [self mineBeginNavigation:MINE_WEB_RELOAD detail:0 body:nil] : nil;
}
- (WKNavigation *)goBack {
    return _URL ? [self mineBeginNavigation:MINE_WEB_GO_BACK detail:0 body:nil] : nil;
}
- (WKNavigation *)goForward {
    return _URL ? [self mineBeginNavigation:MINE_WEB_GO_FORWARD detail:0 body:nil] : nil;
}
- (void)stopLoading {
    [_session sendOperation:MINE_WEB_STOP_LOADING detail:0 body:nil completion:nil];
}
- (void)stopLoading:(id)sender { [self stopLoading]; }
- (void)reload:(id)sender { [self reload]; }
- (void)goBack:(id)sender { [self goBack]; }
- (void)goForward:(id)sender { [self goForward]; }
- (void)evaluateJavaScript:(NSString *)script completionHandler:(void (^)(id, NSError *))completion {
    NSData *code = [script dataUsingEncoding:NSUTF8StringEncoding];
    if (code && code.length <= MINE_WEB_MAX_BYTES && [self mineEnsureSession]) {
        __weak WKWebView *weakView = self;
        uint32_t identifier = [_session sendOperation:MINE_WEB_EVALUATE detail:0 body:code
            completion:^(uint32_t operation, uint32_t detail, NSData *body) {
                NSError *error = nil;
                id result = nil;
                if (operation != MINE_WEB_RESULT || detail == MINE_WEB_RESULT_ERROR)
                    error = webError(textFromBytes(body));
                else if (detail == MINE_WEB_RESULT_JSON)
                    result = [NSJSONSerialization JSONObjectWithData:body
                                  options:NSJSONReadingFragmentsAllowed error:&error];
                if (completion)
                    completion(result, error);
                WKWebView *view = [weakView retain];
                [view mineRequestSnapshot];
                [view release];
            }];
        if (identifier)
            return;
    }
    if (completion)
        dispatch_async(dispatch_get_main_queue(), ^{ completion(nil, webError(@"JavaScript request was rejected")); });
}
- (void)mineRequestSnapshot {
    // A newly opened helper has not advertised its presentation capability
    // yet. Initial resize/evaluation can arrive before READY; keep their
    // automatic capture intent until GTK or shared GPU frames are known.
    if(!_sessionReady){_snapshotOnReady=YES;return;}
    if(!_sharedFrames)[self mineRequestCPUSnapshot];
}
- (void)mineRequestCPUSnapshot {
    if (!_session)
        return;
    if (_snapshotPending) {
        _snapshotAgain = YES;
        return;
    }
    __weak WKWebView *weakView = self;
    uint32_t identifier = [_session sendOperation:MINE_WEB_SNAPSHOT detail:0 body:nil
        completion:^(uint32_t operation, uint32_t width, NSData *body) {
            WKWebView *view = [weakView retain];
            [view mineSnapshotReply:operation width:width body:body];
            [view release];
        }];
    _snapshotPending = identifier != 0;
}
- (void)mineSnapshotReply:(uint32_t)operation width:(uint32_t)width body:(NSData *)body {
    _snapshotPending = NO;
    [self mineAcceptSnapshot:operation width:width body:body];
    if (_snapshotAgain) {
        _snapshotAgain = NO;
        [self mineRequestCPUSnapshot];
    }
}
- (void)mineAcceptSnapshot:(uint32_t)operation width:(uint32_t)width body:(NSData *)body {
    if (operation == MINE_WEB_PIXELS && width && width <= MINE_WEB_MAX_SIDE &&
        body.length && body.length % (4u * width) == 0 &&
        body.length / (4u * width) <= MINE_WEB_MAX_SIDE) {
        uint32_t height = (uint32_t)(body.length / (4u * width));
        if (width == _width && height == _height &&
            (_pixelWidth != width || _pixelHeight != height || ![_pixels isEqualToData:body])) {
            [_pixels release];
            _pixels = [body retain];
            [_gpuImage release];
            _gpuImage = nil;
            _pixelWidth = width;
            _pixelHeight = height;
            self.needsDisplay = YES;
        }
    }
}
- (void)mineHandleNavigation:(struct mine_web_session_packet)packet body:(NSData *)body {
    NSNumber *key = @(packet.id);
    WKNavigation *navigation = [[_navigations objectForKey:key] retain];
    if (!navigation && packet.detail == MINE_WEB_STARTED) {
        navigation = [[WKNavigation alloc] init];
        [_navigations setObject:navigation forKey:key];
    }
    if (!navigation)
        return;
    NSString *text = textFromBytes(body);
    id<WKNavigationDelegate> delegate = [_navigationDelegate retain];
    if (packet.detail == MINE_WEB_STARTED) {
        _activeNavigation = packet.id;
        [self mineSetLoading:YES];
        [self mineSetProgress:0];
        if ([delegate respondsToSelector:@selector(webView:didStartProvisionalNavigation:)])
            [delegate webView:self didStartProvisionalNavigation:navigation];
    } else if (packet.detail == MINE_WEB_REDIRECTED) {
        if ([delegate respondsToSelector:@selector(webView:didReceiveServerRedirectForProvisionalNavigation:)])
            [delegate webView:self didReceiveServerRedirectForProvisionalNavigation:navigation];
    } else if (packet.detail == MINE_WEB_COMMITTED) {
        navigation.mineCommitted = YES;
        if (text.length)
            [self mineSetURL:[NSURL URLWithString:text]];
        if ([delegate respondsToSelector:@selector(webView:didCommitNavigation:)])
            [delegate webView:self didCommitNavigation:navigation];
    } else if (packet.detail == MINE_WEB_FINISHED || packet.detail == MINE_WEB_FAILED) {
        [_navigations removeObjectForKey:key];
        if (_activeNavigation == packet.id) {
            [self mineSetLoading:NO];
            _activeNavigation = 0;
        }
        if (packet.detail == MINE_WEB_FAILED) {
            [self mineNavigationFailure:navigation message:text];
        } else {
            [self mineSetProgress:1];
            [self mineRequestSnapshot];
            if ([delegate respondsToSelector:@selector(webView:didFinishNavigation:)])
                [delegate webView:self didFinishNavigation:navigation];
        }
    }
    [delegate release];
    [navigation release];
}
- (void)mineFinishScheme:(NSNumber *)identifier operation:(uint32_t)operation body:(NSData *)body {
    [_schemeTasks removeObjectForKey:identifier];
    [_session sendOperation:operation detail:identifier.unsignedIntValue body:body completion:nil];
}
- (void)mineStartScheme:(uint32_t)identifier URI:(NSString *)uri {
    NSURL *url = uri.length ? [NSURL URLWithString:uri] : nil;
    id<WKURLSchemeHandler> handler = [_configuration urlSchemeHandlerForURLScheme:url.scheme];
    NSNumber *key = @(identifier);
    if (!handler || !url) {
        NSData *message = [@"No handler for the custom URL scheme" dataUsingEncoding:NSUTF8StringEncoding];
        [self mineFinishScheme:key operation:MINE_WEB_SCHEME_FAIL body:message];
        return;
    }
    if (!_schemeTasks)
        _schemeTasks = [[NSMutableDictionary alloc] init];
    __weak WKWebView *weakView = self;
    MineWKURLSchemeTask *task = [[MineWKURLSchemeTask alloc]
        initWithRequest:[NSURLRequest requestWithURL:url] handler:handler
        completion:^(uint32_t operation, NSData *body) {
            WKWebView *view = [weakView retain];
            [view mineFinishScheme:key operation:operation body:body];
            [view release];
        }];
    [_schemeTasks setObject:task forKey:key];
    @try {
        [handler webView:self startURLSchemeTask:task];
    } @finally {
        [task release];
    }
}
- (void)mineStopScheme:(uint32_t)identifier {
    NSNumber *key = @(identifier);
    MineWKURLSchemeTask *task = [[_schemeTasks objectForKey:key] retain];
    [_schemeTasks removeObjectForKey:key];
    [task mineStop];
    @try {
        [task.handler webView:self stopURLSchemeTask:task];
    } @finally {
        [task release];
    }
}
- (void)mineStopAllSchemeTasks {
    NSArray *pending = [[_schemeTasks allValues] copy];
    [_schemeTasks removeAllObjects];
    for (MineWKURLSchemeTask *task in pending)
        [task mineStop];
    @try {
        for (MineWKURLSchemeTask *task in pending)
            [task.handler webView:self stopURLSchemeTask:task];
    } @finally {
        [pending release];
    }
}
- (void)mineSessionEvent:(struct mine_web_session_packet)packet body:(NSData *)body {
    if(packet.operation==MINE_WEB_READY) {
        _sharedFrames=packet.detail==1;
        _sessionReady=YES;
        if(_snapshotOnReady){_snapshotOnReady=NO;[self mineRequestSnapshot];}
    }else if(packet.operation==MINE_WEB_DMABUF&&body.length==sizeof(struct mine_web_frame)) {
        struct mine_web_frame frame;[body getBytes:&frame length:sizeof(frame)];
        if(frame.token&&frame.css_width==_width&&frame.css_height==_height&&!mine_web_frame_retain(frame.token)) {
            if(_sharedFrame.token)mine_web_frame_release(_sharedFrame.token);
            _sharedFrame=frame;_fallbackFrameToken=0;self.needsDisplay=YES;
        }
    }else if (packet.operation == MINE_WEB_PIXELS && packet.id == 0) {
        if(_sharedFrame.token)mine_web_frame_release(_sharedFrame.token);
        _sharedFrame=(struct mine_web_frame){0};
        [self mineAcceptSnapshot:packet.operation width:packet.detail body:body];
    } else if (packet.operation == MINE_WEB_COOKIES_CHANGED) {
        [_configuration.websiteDataStore mineCookiesChanged];
    } else if (packet.operation == MINE_WEB_NAVIGATION) {
        [self mineHandleNavigation:packet body:body];
    } else if (packet.operation == MINE_WEB_PROGRESS && packet.id == _activeNavigation) {
        [self mineSetProgress:packet.detail / 1000000.0];
    } else if (packet.operation == MINE_WEB_TITLE) {
        [self mineSetTitle:packet.detail ? textFromBytes(body) : nil];
    } else if (packet.operation == MINE_WEB_SCRIPT_MESSAGE && packet.detail <= body.length) {
        NSString *name = textFromBytes([body subdataWithRange:NSMakeRange(0, packet.detail)]);
        NSData *json = [body subdataWithRange:NSMakeRange(packet.detail, body.length - packet.detail)];
        id value = [NSJSONSerialization JSONObjectWithData:json
                                      options:NSJSONReadingFragmentsAllowed error:NULL];
        if (name && value)
            [_configuration.userContentController mineDispatchScriptMessageNamed:name body:value webView:self];
    } else if (packet.operation == MINE_WEB_SCHEME_TASK) {
        [self mineStartScheme:packet.id URI:textFromBytes(body)];
    } else if (packet.operation == MINE_WEB_SCHEME_STOP) {
        [self mineStopScheme:packet.id];
    } else if (packet.operation == MINE_WEB_RESULT && packet.detail == MINE_WEB_RESULT_ERROR) {
        WKNavigation *navigation = [[_navigations objectForKey:@(packet.id)] retain];
        [_navigations removeObjectForKey:@(packet.id)];
        if (navigation) {
            [self mineNavigationFailure:navigation message:textFromBytes(body)];
            [navigation release];
        }
    } else if (packet.operation == MineWKSessionDisconnected) {
        NSArray *failed = [[_navigations allValues] copy];
        [_navigations removeAllObjects];
        [self mineReleaseSession];
        [self mineSetLoading:NO];
        for (WKNavigation *navigation in failed)
            [self mineNavigationFailure:navigation message:@"WebKit process connection closed"];
        [failed release];
        id<WKNavigationDelegate> delegate = [_navigationDelegate retain];
        if ([delegate respondsToSelector:@selector(webViewWebContentProcessDidTerminate:)])
            [delegate webViewWebContentProcessDidTerminate:self];
        [delegate release];
    }
}
- (void)mineViewportChanged {
    uint32_t size[2];
    if(!_session||!viewport(self.bounds,size,size+1))return;
    CGFloat factor=self.window?self.window.backingScaleFactor:1;
    uint32_t scale=isfinite(factor)&&factor>=1&&factor<=8?(uint32_t)ceil(factor):1;
    if(scale!=_backingScale&&[_session sendOperation:MINE_WEB_BACKING_SCALE detail:scale body:nil completion:nil])_backingScale=scale;
    if(size[0]==_width&&size[1]==_height)return;
    NSData *bytes = [NSData dataWithBytes:size length:sizeof(size)];
    if ([_session sendOperation:MINE_WEB_RESIZE detail:0 body:bytes completion:nil]) {
        _width = size[0];
        _height = size[1];
        [self mineRequestSnapshot];
    }
}
- (void)setFrame:(NSRect)frame {
    [super setFrame:frame];
    [self mineViewportChanged];
}
- (void)setBounds:(NSRect)bounds {
    [super setBounds:bounds];
    [self mineViewportChanged];
}
- (void)viewDidMoveToWindow{[super viewDidMoveToWindow];[self mineViewportChanged];}
- (void)viewDidChangeBackingProperties{[super viewDidChangeBackingProperties];[self mineViewportChanged];}
- (void)drawRect:(NSRect)dirty {
    NSGraphicsContext *context = NSGraphicsContext.currentContext;
    [self mineDrawSnapshotInContext:context bounds:self.bounds dirty:dirty];
}
- (void)dealloc {
    [[NSNotificationCenter defaultCenter] removeObserver:self];
    [self mineReleaseSession];
    [_configuration release];
    [_navigations release];
    [_schemeTasks release];
    [_URL release];
    [_title release];
    [_customUserAgent release];
    [_pixels release];
    [_gpuImage release];
    [super dealloc];
}
@end
