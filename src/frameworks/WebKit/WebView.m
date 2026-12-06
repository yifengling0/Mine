/* SPDX-License-Identifier: MIT */
#import "WebKitDrawing.h"
#import <Foundation/Foundation.h>
#import <WebKit/WebKit.h>
#import <AppKit/NSGraphics.h>
#import <AppKit/NSImage.h>
#import <AppKit/NSScrollView.h>
#import <AppKit/NSColor.h>
#include <CoreText/CoreText.h>
#include <libxml/HTMLparser.h>
#include <float.h>
#include <math.h>
#include <mine/web_abi.h>
#include <Block.h>
#include <stdio.h>
#include <stdlib.h>

NSString *const WebElementDOMNodeKey = @"WebElementDOMNode";
NSString *const WebElementImageURLKey = @"WebElementImageURL";
NSString *const WebElementLinkLabelKey = @"WebElementLinkLabel";
NSString *const WebKitErrorDomain = @"WebKitErrorDomain";
NSString *const WebViewProgressStartedNotification = @"WebViewProgressStartedNotification";
NSString *const WebViewProgressFinishedNotification = @"WebViewProgressFinishedNotification";
NSString *const WebViewProgressEstimateChangedNotification = @"WebViewProgressEstimateChangedNotification";

// Text extraction and the native scroll view follow HSM's legacy WebView.
static void appendBundledHTMLText(xmlNodePtr node, NSMutableString *text) {
    for (; node; node = node->next) {
        if (node->type == XML_TEXT_NODE) {
            NSString *value = [NSString stringWithUTF8String:(const char *)node->content];
            NSArray *words = [value componentsSeparatedByCharactersInSet:
                NSCharacterSet.whitespaceAndNewlineCharacterSet];
            if (words) [text appendString:[words componentsJoinedByString:@" "]];
            continue;
        }
        if (node->type != XML_ELEMENT_NODE || xmlStrEqual(node->name, BAD_CAST "style") ||
            xmlStrEqual(node->name, BAD_CAST "script") || xmlStrEqual(node->name, BAD_CAST "head")) continue;
        BOOL item = xmlStrEqual(node->name, BAD_CAST "li");
        BOOL paragraph = xmlStrEqual(node->name, BAD_CAST "p") ||
                         xmlStrEqual(node->name, BAD_CAST "h1") ||
                         xmlStrEqual(node->name, BAD_CAST "h2") ||
                         xmlStrEqual(node->name, BAD_CAST "div");
        if (paragraph || item || xmlStrEqual(node->name, BAD_CAST "br")) [text appendString:@"\n"];
        if (item) [text appendString:@"• "];
        appendBundledHTMLText(node->children, text);
        if (paragraph || item) [text appendString:@"\n"];
    }
}

@interface MineBundledWebText : NSView
- (instancetype)initWithText:(NSString *)text;
- (void)fitViewport:(NSSize)size;
@end
@implementation MineBundledWebText {
    CTFramesetterRef _typesetter;
    CTFrameRef _textFrame;
    CGFloat _layoutWidth;
    CGFloat _textHeight;
}
- (instancetype)initWithText:(NSString *)text {
    if ((self = [super initWithFrame:NSZeroRect])) {
        CTFontRef font = CTFontCreateUIFontForLanguage(kCTFontUIFontSystem, 13, NULL);
        NSAttributedString *content = [[[NSAttributedString alloc] initWithString:text
            attributes:font ? @{(id)kCTFontAttributeName: (id)font} : nil] autorelease];
        if (font) CFRelease(font);
        _typesetter = CTFramesetterCreateWithAttributedString((CFAttributedStringRef)content);
    }
    return self;
}
- (BOOL)isFlipped { return YES; }
- (void)fitViewport:(NSSize)size {
    if (size.width <= 20 || size.height <= 0) return;
    if (_typesetter && _layoutWidth != size.width) {
        _layoutWidth = size.width;
        const CGFloat width = size.width - 20;
        const CGSize measured = CTFramesetterSuggestFrameSizeWithConstraints(
            _typesetter, CFRangeMake(0, 0), NULL, CGSizeMake(width, FLT_MAX), NULL);
        _textHeight = ceil(measured.height) + 2;
        CGPathRef path = CGPathCreateWithRect(CGRectMake(0, 0, width, _textHeight), NULL);
        if (_textFrame) CFRelease(_textFrame);
        _textFrame = CTFramesetterCreateFrame(_typesetter, CFRangeMake(0, 0), path, NULL);
        CGPathRelease(path);
    }
    [self setFrameSize:NSMakeSize(size.width, fmax(size.height, _textHeight + 16))];
    self.needsDisplay = YES;
}
- (void)drawRect:(NSRect)dirty {
    [NSColor.whiteColor setFill];
    NSRectFill(dirty);
    CGContextRef context = NSGraphicsContext.currentContext.CGContext;
    if (!_textFrame || !context) return;
    CGContextSaveGState(context);
    CGContextTranslateCTM(context, 10, _textHeight + 8);
    CGContextScaleCTM(context, 1, -1);
    CTFrameDraw(_textFrame, context);
    CGContextRestoreGState(context);
}
- (void)dealloc {
    if (_textFrame) CFRelease(_textFrame);
    if (_typesetter) CFRelease(_typesetter);
    [super dealloc];
}
@end

@interface NSImage (MineWebSnapshot)
+ (instancetype)mineImageWithPremultipliedPixels:(const uint32_t *)pixels width:(NSUInteger)width height:(NSUInteger)height;
@end

@interface WebPreferences (MineRendering)
- (uint32_t)mineOptions;
@end
@implementation WebPreferences {
    int _defaultFontSize;
    int _defaultFixedFontSize;
    int _minimumFontSize;
    int _minimumLogicalFontSize;
    NSString *_standardFontFamily;
    NSString *_fixedFontFamily;
    NSString *_serifFontFamily;
    NSString *_sansSerifFontFamily;
    NSString *_cursiveFontFamily;
    NSString *_fantasyFontFamily;
    NSString *_defaultTextEncodingName;
    BOOL _privateBrowsingEnabled;
    BOOL _usesPageCache;
    BOOL _autosaves;
    BOOL _tabsToLinks;
    BOOL _shouldPrintBackgrounds;
    BOOL _userStyleSheetEnabled;
    NSURL *_userStyleSheetLocation;
    NSUInteger _cacheModel;
}
+ (WebPreferences *)standardPreferences {
    static WebPreferences *preferences;
    @synchronized(self) { if (!preferences) preferences=[[self alloc]init]; }
    return preferences;
}
- (instancetype)init { return [self initWithIdentifier:nil]; }
- (instancetype)initWithIdentifier:(NSString *)identifier {
    if ((self=[super init])) {
        _identifier=[identifier copy];
        _javaScriptEnabled=_loadsImagesAutomatically=_allowsAnimatedImages=_allowsAnimatedImageLooping=YES;
        _defaultFontSize=16; _defaultFixedFontSize=13;
        _standardFontFamily=[@"Times" copy]; _fixedFontFamily=[@"Courier" copy];
        _serifFontFamily=[@"Times" copy]; _sansSerifFontFamily=[@"Helvetica" copy];
        _defaultTextEncodingName=[@"utf-8" copy];
    }
    return self;
}
- (int)defaultFontSize { return _defaultFontSize; }
- (void)setDefaultFontSize:(int)size { _defaultFontSize = size; }
- (int)defaultFixedFontSize { return _defaultFixedFontSize; }
- (void)setDefaultFixedFontSize:(int)size { _defaultFixedFontSize = size; }
- (int)minimumFontSize { return _minimumFontSize; }
- (void)setMinimumFontSize:(int)size { _minimumFontSize = size; }
- (int)minimumLogicalFontSize { return _minimumLogicalFontSize; }
- (void)setMinimumLogicalFontSize:(int)size { _minimumLogicalFontSize = size; }
- (NSString *)standardFontFamily { return _standardFontFamily; }
- (void)setStandardFontFamily:(NSString *)f { if (_standardFontFamily != f) { [_standardFontFamily release]; _standardFontFamily = [f copy]; } }
- (NSString *)fixedFontFamily { return _fixedFontFamily; }
- (void)setFixedFontFamily:(NSString *)f { if (_fixedFontFamily != f) { [_fixedFontFamily release]; _fixedFontFamily = [f copy]; } }
- (NSString *)serifFontFamily { return _serifFontFamily; }
- (void)setSerifFontFamily:(NSString *)f { if (_serifFontFamily != f) { [_serifFontFamily release]; _serifFontFamily = [f copy]; } }
- (NSString *)sansSerifFontFamily { return _sansSerifFontFamily; }
- (void)setSansSerifFontFamily:(NSString *)f { if (_sansSerifFontFamily != f) { [_sansSerifFontFamily release]; _sansSerifFontFamily = [f copy]; } }
- (NSString *)cursiveFontFamily { return _cursiveFontFamily; }
- (void)setCursiveFontFamily:(NSString *)f { if (_cursiveFontFamily != f) { [_cursiveFontFamily release]; _cursiveFontFamily = [f copy]; } }
- (NSString *)fantasyFontFamily { return _fantasyFontFamily; }
- (void)setFantasyFontFamily:(NSString *)f { if (_fantasyFontFamily != f) { [_fantasyFontFamily release]; _fantasyFontFamily = [f copy]; } }
- (NSString *)defaultTextEncodingName { return _defaultTextEncodingName; }
- (void)setDefaultTextEncodingName:(NSString *)n { if (_defaultTextEncodingName != n) { [_defaultTextEncodingName release]; _defaultTextEncodingName = [n copy]; } }
- (BOOL)privateBrowsingEnabled { return _privateBrowsingEnabled; }
- (void)setPrivateBrowsingEnabled:(BOOL)v { _privateBrowsingEnabled = v; }
- (BOOL)usesPageCache { return _usesPageCache; }
- (void)setUsesPageCache:(BOOL)v { _usesPageCache = v; }
- (BOOL)autosaves { return _autosaves; }
- (void)setAutosaves:(BOOL)v { _autosaves = v; }
- (BOOL)tabsToLinks { return _tabsToLinks; }
- (void)setTabsToLinks:(BOOL)v { _tabsToLinks = v; }
- (BOOL)shouldPrintBackgrounds { return _shouldPrintBackgrounds; }
- (void)setShouldPrintBackgrounds:(BOOL)v { _shouldPrintBackgrounds = v; }
- (BOOL)userStyleSheetEnabled { return _userStyleSheetEnabled; }
- (void)setUserStyleSheetEnabled:(BOOL)v { _userStyleSheetEnabled = v; }
- (NSURL *)userStyleSheetLocation { return _userStyleSheetLocation; }
- (void)setUserStyleSheetLocation:(NSURL *)u { if (_userStyleSheetLocation != u) { [_userStyleSheetLocation release]; _userStyleSheetLocation = [u copy]; } }
- (NSUInteger)cacheModel { return _cacheModel; }
- (void)setCacheModel:(NSUInteger)m { _cacheModel = m; }
- (uint32_t)mineOptions {
    return (self.javaScriptEnabled?0:MINE_WEB_DISABLE_JAVASCRIPT) |
           (self.loadsImagesAutomatically?0:MINE_WEB_DISABLE_IMAGES) |
           (self.javaScriptCanOpenWindowsAutomatically?0:MINE_WEB_DISABLE_SCRIPT_WINDOWS);
}
- (void)dealloc {
    [_identifier release]; [_standardFontFamily release]; [_fixedFontFamily release];
    [_serifFontFamily release]; [_sansSerifFontFamily release]; [_cursiveFontFamily release];
    [_fantasyFontFamily release]; [_defaultTextEncodingName release]; [_userStyleSheetLocation release];
    [super dealloc];
}
@end

@interface MineWebScriptResult : NSObject
@property(nonatomic, retain) id value;
@property(nonatomic) BOOL finished;
@end
@implementation MineWebScriptResult
- (void)dealloc { [_value release]; [super dealloc]; }
@end

@interface WebScriptObject (MineScript)
- (instancetype)initWithWebView:(WKWebView *)view;
@end
@implementation WebScriptObject {
    __weak WKWebView *_scriptView;
}
- (instancetype)initWithWebView:(WKWebView *)view {
    if ((self = [super init])) _scriptView = view;
    return self;
}
- (id)evaluateWebScript:(NSString *)script {
    WKWebView *view = _scriptView;
    if (!view || !NSThread.isMainThread || ![script isKindOfClass:NSString.class] || !script.length) return nil;
    MineWebScriptResult *result = [[[MineWebScriptResult alloc] init] autorelease];
    [view evaluateJavaScript:script completionHandler:^(id value, NSError *error) {
        if (!error) result.value = value;
        result.finished = YES;
    }];
    NSDate *deadline = [NSDate dateWithTimeIntervalSinceNow:2];
    while (!result.finished && deadline.timeIntervalSinceNow > 0) {
        if (![NSRunLoop.currentRunLoop runMode:NSDefaultRunLoopMode beforeDate:deadline]) break;
    }
    return result.value;
}
static NSString *scriptArguments(NSArray *values) {
    if (![NSJSONSerialization isValidJSONObject:values]) return nil;
    NSData *bytes = [NSJSONSerialization dataWithJSONObject:values options:0 error:NULL];
    return bytes ? [[[NSString alloc] initWithData:bytes encoding:NSUTF8StringEncoding] autorelease] : nil;
}
- (id)callWebScriptMethod:(NSString *)method withArguments:(NSArray *)arguments {
    if (!method.length) return nil;
    NSString *input = scriptArguments(@[method, arguments ?: @[]]);
    if (!input) return nil;
    return [self evaluateWebScript:[NSString stringWithFormat:
        @"(function(p){return Reflect.apply(globalThis[p[0]],globalThis,p[1]);})(%@)", input]];
}
- (id)valueForUndefinedKey:(NSString *)key {
    NSString *input = scriptArguments(@[key]);
    return input ? [self evaluateWebScript:[NSString stringWithFormat:@"globalThis[(%@)[0]]", input]] : nil;
}
- (void)setValue:(id)value forUndefinedKey:(NSString *)key {
    NSString *input = scriptArguments(@[key, value ?: NSNull.null]);
    if (input) [self evaluateWebScript:[NSString stringWithFormat:@"(function(p){globalThis[p[0]]=p[1];})(%@)", input]];
}
@end

@interface MineWebDOM : NSObject {
@public
    htmlDocPtr document;
}
@end
@implementation MineWebDOM
- (void)dealloc { if (document) xmlFreeDoc(document); [super dealloc]; }
@end

@interface DOMNode (MineDOMNode)
- (instancetype)initWithTree:(MineWebDOM *)tree node:(xmlNodePtr)node;
- (DOMNode *)mineWrapNode:(xmlNodePtr)node;
- (xmlNodePtr)mineNode;
@end
@implementation DOMObject @end
@implementation DOMNode {
    MineWebDOM *_tree;
    xmlNodePtr _node;
}
- (instancetype)initWithTree:(MineWebDOM *)tree node:(xmlNodePtr)node {
    if ((self = [super init])) {
        _tree = [tree retain];
        _node = node;
    }
    return self;
}
- (xmlNodePtr)mineNode { return _node; }
- (DOMNode *)mineWrapNode:(xmlNodePtr)node {
    if (!node) return nil;
    Class type = DOMNode.class;
    switch (node->type) {
        case XML_ELEMENT_NODE: type = DOMElement.class; break;
        case XML_TEXT_NODE: type = DOMText.class; break;
        case XML_DOCUMENT_NODE:
        case XML_HTML_DOCUMENT_NODE: type = DOMDocument.class; break;
        default: break;
    }
    return [[[type alloc] initWithTree:_tree node:node] autorelease];
}
- (unsigned short)nodeType {
    return !_node ? 0 : _node->type == XML_HTML_DOCUMENT_NODE ? XML_DOCUMENT_NODE : _node->type;
}
- (NSString *)nodeName {
    switch (self.nodeType) {
        case XML_DOCUMENT_NODE: return @"#document";
        case XML_TEXT_NODE: return @"#text";
        case XML_COMMENT_NODE: return @"#comment";
        default: break;
    }
    if (!_node || !_node->name) return nil;
    NSString *name = [NSString stringWithUTF8String:(const char *)_node->name];
    return self.nodeType == XML_ELEMENT_NODE ? name.uppercaseString : name;
}
- (NSString *)nodeValue {
    if (!_node || (self.nodeType != XML_TEXT_NODE && self.nodeType != XML_COMMENT_NODE)) return nil;
    return _node->content ? [NSString stringWithUTF8String:(const char *)_node->content] : @"";
}
- (NSString *)textContent {
    if (!_node || self.nodeType == XML_DOCUMENT_NODE) return nil;
    xmlChar *text = xmlNodeGetContent(_node);
    NSString *value = text ? [NSString stringWithUTF8String:(const char *)text] : @"";
    xmlFree(text);
    return value;
}
- (DOMNode *)firstChild { return [self mineWrapNode:_node ? _node->children : NULL]; }
- (DOMNode *)nextSibling { return [self mineWrapNode:_node ? _node->next : NULL]; }
- (DOMNode *)parentNode { return [self mineWrapNode:_node ? _node->parent : NULL]; }
- (void)dealloc { [_tree release]; [super dealloc]; }
@end

@interface DOMHTMLCollection (MineDOMCollection)
- (instancetype)initWithNodes:(NSArray<DOMElement *> *)nodes;
@end
@implementation DOMHTMLCollection {
    NSArray<DOMElement *> *_nodes;
}
- (instancetype)initWithNodes:(NSArray<DOMElement *> *)nodes {
    if ((self = [super init])) _nodes = [nodes copy];
    return self;
}
- (unsigned)length { return (unsigned)_nodes.count; }
- (DOMNode *)item:(unsigned)index { return index < _nodes.count ? _nodes[index] : nil; }
- (DOMNode *)namedItem:(NSString *)name {
    if (!name.length) return nil;
    for (DOMElement *element in _nodes) {
        if ([[element getAttribute:@"id"] isEqualToString:name] ||
            [[element getAttribute:@"name"] isEqualToString:name]) return element;
    }
    return nil;
}
- (void)dealloc { [_nodes release]; [super dealloc]; }
@end

// Iterative preorder visits the owned document without recursing on nested markup.
static xmlNodePtr nextDOMNode(xmlNodePtr node, xmlNodePtr root) {
    if (node->type == XML_ELEMENT_NODE && node->children) return node->children;
    while (node && node != root && !node->next) node = node->parent;
    return !node || node == root ? NULL : node->next;
}
static DOMHTMLCollection *descendants(DOMNode *parent, NSString *name) {
    NSMutableArray *nodes = [NSMutableArray array];
    xmlNodePtr root = [parent mineNode];
    const char *tag = name.UTF8String;
    BOOL any = [name isEqualToString:@"*"];
    for (xmlNodePtr node = root && tag ? root->children : NULL; node; node = nextDOMNode(node, root)) {
        if (node->type == XML_ELEMENT_NODE && (any || !xmlStrcasecmp(node->name, (const xmlChar *)tag)))
            [nodes addObject:[parent mineWrapNode:node]];
    }
    return [[[DOMHTMLCollection alloc] initWithNodes:nodes] autorelease];
}
@implementation DOMElement
- (NSString *)tagName { return self.nodeName; }
- (NSString *)getAttribute:(NSString *)name {
    xmlNodePtr node = [self mineNode];
    xmlChar *content = node && name.length ? xmlGetProp(node, (const xmlChar *)name.lowercaseString.UTF8String) : NULL;
    NSString *value = content ? [NSString stringWithUTF8String:(const char *)content] : @"";
    xmlFree(content);
    return value;
}
- (DOMHTMLCollection *)getElementsByTagName:(NSString *)name { return descendants(self, name); }
@end
@implementation DOMCharacterData
- (NSString *)data { return self.nodeValue; }
- (unsigned)length { return (unsigned)self.data.length; }
@end
@implementation DOMText @end
@implementation DOMDocument
- (DOMElement *)documentElement { return (DOMElement *)[self mineWrapNode:xmlDocGetRootElement((xmlDocPtr)[self mineNode])]; }
- (DOMElement *)getElementById:(NSString *)identifier {
    if (!identifier.length) return nil;
    xmlNodePtr root = [self mineNode];
    const xmlChar *target = (const xmlChar *)identifier.UTF8String;
    for (xmlNodePtr node = root ? root->children : NULL; node; node = nextDOMNode(node, root)) {
        if (node->type != XML_ELEMENT_NODE) continue;
        xmlChar *attribute = xmlGetProp(node, BAD_CAST "id");
        BOOL matches = xmlStrEqual(attribute, target);
        xmlFree(attribute);
        if (matches) return (DOMElement *)[self mineWrapNode:node];
    }
    return nil;
}
- (DOMHTMLCollection *)getElementsByTagName:(NSString *)name { return descendants(self, name); }
@end

@interface WebFrame (MineContent)
- (instancetype)initWithView:(WebView *)view;
- (void)detach;
- (void)mineLoadInteractiveContent;
- (void)mineSetDataSourceForRequest:(NSURLRequest *)request data:(NSData *)data;
- (NSData *)pixelsWide:(int)width high:(int)height;
- (void)drawInContext:(NSGraphicsContext *)context bounds:(NSRect)bounds dirty:(NSRect)dirty
               pixels:(const uint32_t *)pixels width:(NSUInteger)width height:(NSUInteger)height;
@end

@interface WebView (MineInteractiveContent) <WKNavigationDelegate>
- (void)mineLoadHTMLString:(NSString *)string baseURL:(NSURL *)url;
- (void)mineLoadRequest:(NSURLRequest *)request;
- (WKWebView *)mineInteractiveView;
@end

@interface MineWebPolicyDecision : NSObject <WebPolicyDecisionListener>
- (instancetype)initWithNavigation:(void (^)(void))navigation;
@end
@implementation MineWebPolicyDecision {
    void (^_navigation)(void);
}
- (instancetype)initWithNavigation:(void (^)(void))navigation {
    if ((self = [super init])) _navigation = Block_copy(navigation);
    return self;
}
- (void)use {
    void (^navigation)(void) = _navigation;
    _navigation = nil;
    if (navigation) {
        @try { navigation(); }
        @finally { Block_release(navigation); }
    }
}
- (void)ignore {
    if (_navigation) Block_release(_navigation);
    _navigation = nil;
}
- (void)download { [self ignore]; }
- (void)dealloc { [self ignore]; [super dealloc]; }
@end

@interface WebDataSource (MineContent)
- (instancetype)initWithRequest:(NSURLRequest *)request data:(NSData *)data frame:(WebFrame *)frame;
@end
@implementation WebDataSource {
    NSURLRequest *_request;
    NSData *_data;
    __weak WebFrame *_webFrame;
}
- (instancetype)initWithRequest:(NSURLRequest *)request data:(NSData *)data frame:(WebFrame *)frame {
    if ((self = [super init])) {
        _request = [request copy];
        _data = [data copy];
        _webFrame = frame;
    }
    return self;
}
- (NSURLRequest *)initialRequest { return _request; }
- (NSURLRequest *)request { return _request; }
- (NSData *)data { return _data; }
- (WebFrame *)webFrame { return _webFrame; }
- (void)dealloc {
    [_request release];
    [_data release];
    [super dealloc];
}
@end

@implementation WebFrame {
    WebView *_view;
    WebDataSource *_dataSource;
    DOMDocument *_dom;
    NSData *_document, *_pixels;
    NSImage *_gpuImage;
    NSString *_base;
    int _width, _height;
    uint32_t _options;
}
- (instancetype)initWithView:(WebView *)view {
    if ((self = [super init]))
        _view = view;
    return self;
}
- (void)detach {
    _view = nil;
}
- (WebDataSource *)dataSource { return _dataSource; }
- (DOMDocument *)DOMDocument {
    if (_dom) return _dom;
    NSData *html = _document ?: _dataSource.data;
    if (!html.length || html.length > 8 * 1024 * 1024) return nil;
    MineWebDOM *tree = [[MineWebDOM alloc] init];
    tree->document = htmlReadMemory(html.bytes, (int)html.length, NULL, "UTF-8",
        HTML_PARSE_NONET | HTML_PARSE_NOERROR | HTML_PARSE_NOWARNING);
    if (tree->document)
        _dom = [[DOMDocument alloc] initWithTree:tree node:(xmlNodePtr)tree->document];
    [tree release];
    return _dom;
}
- (void)mineSetDataSourceForRequest:(NSURLRequest *)request data:(NSData *)data {
    WebDataSource *next = [[WebDataSource alloc] initWithRequest:request data:data frame:self];
    [_dataSource release];
    _dataSource = next;
    [_dom release];
    _dom = nil;
}
- (void)mineLoadInteractiveContent {
    if (_document)
        [_view mineLoadHTMLString:[[[NSString alloc] initWithData:_document encoding:NSUTF8StringEncoding] autorelease]
                         baseURL:_base ? [NSURL URLWithString:_base] : nil];
}
- (void)loadHTMLString:(NSString *)string baseURL:(NSURL *)url {
    NSData *document = [[string dataUsingEncoding:NSUTF8StringEncoding] retain];
    NSString *base = [url.absoluteString copy];
    [_document release];
    _document = document;
    [self mineSetDataSourceForRequest:url ? [NSURLRequest requestWithURL:url] : nil data:document];
    [_base release];
    _base = base;
    [_pixels release];
    _pixels = nil;
    [_gpuImage release];
    _gpuImage = nil;
    [_view mineLoadHTMLString:string baseURL:url];
    _view.needsDisplay = YES;
}
- (void)loadRequest:(NSURLRequest *)request {
    [_document release];
    _document = nil;
    [_pixels release];
    _pixels = nil;
    [_gpuImage release];
    _gpuImage = nil;
    [self mineSetDataSourceForRequest:request data:nil];
    [_view mineLoadRequest:request];
}
- (NSData *)pixelsWide:(int)width high:(int)height {
    if (!_document)
        return nil;
    uint32_t options=[_view.preferences mineOptions];
    if (!_pixels || width != _width || height != _height || options!=_options) {
        NSMutableData *next = [NSMutableData dataWithLength:(NSUInteger)width * height * 4];
        if (mine_web_render_configured(_document.bytes, _document.length, _base.UTF8String, width, height,
                                       next.mutableBytes, options))
            return nil;
        [_pixels release];
        _pixels = [next retain];
        [_gpuImage release];
        _gpuImage = nil;
        _options=options;
        _width = width;
        _height = height;
    }
    return _pixels;
}
- (void)drawInContext:(NSGraphicsContext *)context bounds:(NSRect)bounds dirty:(NSRect)dirty
               pixels:(const uint32_t *)pixels width:(NSUInteger)width height:(NSUInteger)height {
    mineWebDrawPixels(context,bounds,dirty,pixels,width,height,&_gpuImage);
}
- (void)dealloc {
    [_dataSource release];
    [_dom release];
    [_document release];
    [_base release];
    [_pixels release];
    [_gpuImage release];
    [super dealloc];
}
@end

@implementation WebView {
    WebFrame *_mainFrame;
    WKWebView *_interactiveView;
    WebScriptObject *_windowScriptObject;
    NSScrollView *_bundledDocument;
    WebPreferences *_preferences;
    __weak id<WebFrameLoadDelegate> _frameLoadDelegate;
    __weak id _UIDelegate;
    __weak id<WebPolicyDelegate> _policyDelegate;
    __weak id _resourceLoadDelegate;
    __weak id _downloadDelegate;
    __weak id _editingDelegate;
    BOOL _shouldCloseWithWindow;
    BOOL _drawsBackground;
    NSString *_customUserAgent;
    NSString *_applicationNameForUserAgent;
    NSString *_groupName;
    NSString *_preferencesIdentifier;
}
- (instancetype)initWithFrame:(NSRect)frame {
    if ((self = [super initWithFrame:frame])) {
        _mainFrame = [[WebFrame alloc] initWithView:self];
        _preferences = [[WebPreferences standardPreferences] retain];
        _drawsBackground = YES;
    }
    return self;
}
- (instancetype)initWithFrame:(NSRect)frame frameName:(NSString *)name groupName:(NSString *)group {
    if ((self = [self initWithFrame:frame])) {
        _groupName = [group copy];
    }
    return self;
}
- (WebFrame *)mainFrame {
    return _mainFrame;
}
- (WebScriptObject *)windowScriptObject {
    if (!_windowScriptObject && _interactiveView)
        _windowScriptObject = [[WebScriptObject alloc] initWithWebView:_interactiveView];
    return _windowScriptObject;
}
- (double)estimatedProgress { return _interactiveView.estimatedProgress; }
- (id<WebFrameLoadDelegate>)frameLoadDelegate { return _frameLoadDelegate; }
- (void)setFrameLoadDelegate:(id<WebFrameLoadDelegate>)delegate { _frameLoadDelegate = delegate; }
- (id)UIDelegate { return _UIDelegate; }
- (void)setUIDelegate:(id)delegate { _UIDelegate = delegate; }
- (id<WebPolicyDelegate>)policyDelegate { return _policyDelegate; }
- (void)setPolicyDelegate:(id<WebPolicyDelegate>)delegate { _policyDelegate = delegate; }
- (id)resourceLoadDelegate { return _resourceLoadDelegate; }
- (void)setResourceLoadDelegate:(id)delegate { _resourceLoadDelegate = delegate; }
- (id)downloadDelegate { return _downloadDelegate; }
- (void)setDownloadDelegate:(id)delegate { _downloadDelegate = delegate; }
- (id)editingDelegate { return _editingDelegate; }
- (void)setEditingDelegate:(id)delegate { _editingDelegate = delegate; }
- (BOOL)shouldCloseWithWindow { return _shouldCloseWithWindow; }
- (void)setShouldCloseWithWindow:(BOOL)flag { _shouldCloseWithWindow = flag; }
- (BOOL)drawsBackground { return _drawsBackground; }
- (void)setDrawsBackground:(BOOL)flag {
    _drawsBackground = flag;
    _interactiveView.drawsBackground = flag;
}
- (NSString *)customUserAgent { return _customUserAgent; }
- (NSString *)userAgentForURL:(NSURL *)url {
    if (_customUserAgent) return _customUserAgent;
    NSString *agent = @"Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/605.1.15 (KHTML, like Gecko)";
    return _applicationNameForUserAgent.length ? [agent stringByAppendingFormat:@" %@", _applicationNameForUserAgent] : agent;
}
- (void)setCustomUserAgent:(NSString *)ua {
    if (_customUserAgent != ua) { [_customUserAgent release]; _customUserAgent = [ua copy]; }
    _interactiveView.customUserAgent = [self userAgentForURL:nil];
}
- (NSString *)applicationNameForUserAgent { return _applicationNameForUserAgent; }
- (void)setApplicationNameForUserAgent:(NSString *)name {
    if (_applicationNameForUserAgent != name) { [_applicationNameForUserAgent release]; _applicationNameForUserAgent = [name copy]; }
    _interactiveView.customUserAgent = [self userAgentForURL:nil];
}
- (NSString *)groupName { return _groupName; }
- (void)setGroupName:(NSString *)name {
    if (_groupName != name) { [_groupName release]; _groupName = [name copy]; }
}
- (NSString *)preferencesIdentifier { return _preferencesIdentifier; }
- (void)setPreferencesIdentifier:(NSString *)ident {
    if (_preferencesIdentifier != ident) { [_preferencesIdentifier release]; _preferencesIdentifier = [ident copy]; }
}
- (void)close { [self stopLoading:self]; }
- (WebPreferences *)preferences { return _preferences; }
- (void)setPreferences:(WebPreferences *)preferences {
    if (_preferences == preferences) return;
    WebPreferences *next = [(preferences ?: [WebPreferences standardPreferences]) retain];
    [_preferences release]; _preferences = next;
    [_interactiveView mineSetLegacyOptions:[_preferences mineOptions]];
}
- (WKWebView *)mineInteractiveView {
    if (getenv("MINE_BUNDLED_HTML_ONLY")) return nil;
    if (!_interactiveView) {
        _interactiveView = [[WKWebView alloc] initWithFrame:self.bounds];
        _interactiveView.autoresizingMask = NSViewWidthSizable | NSViewHeightSizable;
        _interactiveView.navigationDelegate = self;
        _interactiveView.customUserAgent = [self userAgentForURL:nil];
        _interactiveView.drawsBackground = _drawsBackground;
        [_interactiveView mineSetLegacyOptions:[_preferences mineOptions]];
        [self addSubview:_interactiveView];
        [_mainFrame mineLoadInteractiveContent];
    }
    return _interactiveView;
}
- (void)webView:(WKWebView *)view didStartProvisionalNavigation:(WKNavigation *)navigation {
    [NSNotificationCenter.defaultCenter postNotificationName:WebViewProgressStartedNotification object:self];
    id<WebFrameLoadDelegate> delegate = self.frameLoadDelegate;
    if ([delegate respondsToSelector:@selector(webView:didStartProvisionalLoadForFrame:)])
        [delegate webView:self didStartProvisionalLoadForFrame:_mainFrame];
}
- (void)webView:(WKWebView *)view didReceiveServerRedirectForProvisionalNavigation:(WKNavigation *)navigation {
    id<WebFrameLoadDelegate> delegate = self.frameLoadDelegate;
    if ([delegate respondsToSelector:@selector(webView:didReceiveServerRedirectForProvisionalLoadForFrame:)])
        [delegate webView:self didReceiveServerRedirectForProvisionalLoadForFrame:_mainFrame];
}
- (void)webView:(WKWebView *)view didCommitNavigation:(WKNavigation *)navigation {
    [NSNotificationCenter.defaultCenter postNotificationName:WebViewProgressEstimateChangedNotification object:self];
    id<WebFrameLoadDelegate> delegate = self.frameLoadDelegate;
    if ([delegate respondsToSelector:@selector(webView:windowScriptObjectAvailable:)])
        [delegate webView:self windowScriptObjectAvailable:self.windowScriptObject];
    if ([delegate respondsToSelector:@selector(webView:didCommitLoadForFrame:)])
        [delegate webView:self didCommitLoadForFrame:_mainFrame];
}
- (void)webView:(WKWebView *)view didFinishNavigation:(WKNavigation *)navigation {
    [NSNotificationCenter.defaultCenter postNotificationName:WebViewProgressEstimateChangedNotification object:self];
    [NSNotificationCenter.defaultCenter postNotificationName:WebViewProgressFinishedNotification object:self];
    id<WebFrameLoadDelegate> delegate = self.frameLoadDelegate;
    if ([delegate respondsToSelector:@selector(webView:didFinishLoadForFrame:)])
        [delegate webView:self didFinishLoadForFrame:_mainFrame];
}
- (void)webView:(WKWebView *)view didFailNavigation:(WKNavigation *)navigation withError:(NSError *)error {
    [NSNotificationCenter.defaultCenter postNotificationName:WebViewProgressFinishedNotification object:self];
    id<WebFrameLoadDelegate> delegate = self.frameLoadDelegate;
    if ([delegate respondsToSelector:@selector(webView:didFailLoadWithError:forFrame:)])
        [delegate webView:self didFailLoadWithError:error forFrame:_mainFrame];
}
- (void)webView:(WKWebView *)view didFailProvisionalNavigation:(WKNavigation *)navigation withError:(NSError *)error {
    [NSNotificationCenter.defaultCenter postNotificationName:WebViewProgressFinishedNotification object:self];
    id<WebFrameLoadDelegate> delegate = self.frameLoadDelegate;
    if ([delegate respondsToSelector:@selector(webView:didFailProvisionalLoadWithError:forFrame:)])
        [delegate webView:self didFailProvisionalLoadWithError:error forFrame:_mainFrame];
}
- (void)mineLoadHTMLString:(NSString *)string baseURL:(NSURL *)url {
    if (getenv("MINE_BUNDLED_HTML_ONLY")) return;
    // Offscreen WebFrames retain their immediate snapshot path without
    // starting a second browser process. A window or actual input creates
    // the persistent child and loads the current document once.
    if (!_interactiveView) {
        if (self.window) [self mineInteractiveView];
        return;
    }
    WKWebView *view = _interactiveView;
    [view mineSetLegacyOptions:[_preferences mineOptions]];
    [view mineResetLegacySnapshot];
    [view loadHTMLString:string baseURL:url];
}
- (BOOL)mineShowBundledDocument:(NSURLRequest *)request {
    NSURL *url = request.URL;
    if (!url.isFileURL || [url.pathExtension caseInsensitiveCompare:@"html"] != NSOrderedSame) return NO;
    NSString *path = url.path.stringByResolvingSymlinksInPath;
    NSString *contents = [[NSBundle.mainBundle.bundlePath stringByAppendingPathComponent:@"Contents"]
                           stringByResolvingSymlinksInPath];
    if (!contents.length || ![path hasPrefix:[contents stringByAppendingString:@"/"]]) return NO;
    NSData *data = [NSData dataWithContentsOfFile:path];
    if (!data.length || data.length > 1024 * 1024) return NO;
    htmlDocPtr document = htmlReadMemory(data.bytes, (int)data.length, NULL, NULL,
        HTML_PARSE_NONET | HTML_PARSE_NOERROR | HTML_PARSE_NOWARNING);
    if (!document) return NO;
    NSMutableString *text = [NSMutableString string];
    appendBundledHTMLText(xmlDocGetRootElement(document), text);
    xmlFreeDoc(document);
    NSString *bodyText = [text stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
    if (!bodyText.length) return NO;

    _bundledDocument = [[NSScrollView alloc] initWithFrame:self.bounds];
    _bundledDocument.autoresizingMask = NSViewWidthSizable | NSViewHeightSizable;
    _bundledDocument.hasVerticalScroller = YES;
    MineBundledWebText *body = [[[MineBundledWebText alloc] initWithText:bodyText] autorelease];
    _bundledDocument.documentView = body;
    [self addSubview:_bundledDocument];
    [self mineLayoutBundledDocument];
    [_mainFrame mineSetDataSourceForRequest:request data:data];
    fprintf(stderr, "Mine WebKit: bundled document shown (%lu characters)\n", (unsigned long)bodyText.length);
    id<WebFrameLoadDelegate> delegate = self.frameLoadDelegate;
    if ([delegate respondsToSelector:@selector(webView:didStartProvisionalLoadForFrame:)])
        [delegate webView:self didStartProvisionalLoadForFrame:_mainFrame];
    if ([delegate respondsToSelector:@selector(webView:didCommitLoadForFrame:)])
        [delegate webView:self didCommitLoadForFrame:_mainFrame];
    if ([delegate respondsToSelector:@selector(webView:didFinishLoadForFrame:)])
        [delegate webView:self didFinishLoadForFrame:_mainFrame];
    return YES;
}
- (void)mineLoadRequest:(NSURLRequest *)request {
    void (^navigate)(void) = ^{
        if (getenv("MINE_BUNDLED_HTML_ONLY")) {
            [_bundledDocument removeFromSuperview];
            [_bundledDocument release];
            _bundledDocument = nil;
            if (![self mineShowBundledDocument:request]) {
                id<WebFrameLoadDelegate> delegate = self.frameLoadDelegate;
                if ([delegate respondsToSelector:@selector(webView:didFailProvisionalLoadWithError:forFrame:)])
                    [delegate webView:self
                        didFailProvisionalLoadWithError:[NSError errorWithDomain:NSURLErrorDomain
                            code:NSURLErrorUnsupportedURL userInfo:nil] forFrame:_mainFrame];
            }
            return;
        }
        WKWebView *view = [self mineInteractiveView];
        [view mineResetLegacySnapshot];
        if (request.URL.isFileURL) {
            NSData *data = [NSData dataWithContentsOfURL:request.URL];
            NSString *html = [[[NSString alloc] initWithData:data encoding:NSUTF8StringEncoding] autorelease];
            if (html) {
                [_mainFrame mineSetDataSourceForRequest:request data:data];
                [view loadHTMLString:html baseURL:request.URL];
                return;
            }
        }
        [_mainFrame mineSetDataSourceForRequest:request data:nil];
        [view loadRequest:request];
    };
    id<WebPolicyDelegate> delegate = self.policyDelegate;
    if ([delegate respondsToSelector:@selector(webView:decidePolicyForNavigationAction:request:frame:decisionListener:)]) {
        NSDictionary *action = @{
            @"WebActionNavigationTypeKey": @5, // WebNavigationTypeOther
            @"WebActionOriginalURLKey": request.URL ?: [NSNull null]
        };
        id listener = [[[MineWebPolicyDecision alloc] initWithNavigation:navigate] autorelease];
        [delegate webView:self decidePolicyForNavigationAction:action request:request
                    frame:_mainFrame decisionListener:listener];
    } else {
        navigate();
    }
}
- (void)stopLoading:(id)sender { [_interactiveView stopLoading]; }
- (void)mineLayoutBundledDocument {
    if (!_bundledDocument) return;
    _bundledDocument.frame = self.bounds;
    [_bundledDocument tile];
    MineBundledWebText *body = (MineBundledWebText *)_bundledDocument.documentView;
    [body fitViewport:_bundledDocument.contentView.bounds.size];
}
- (void)layout {
    [super layout];
    [self mineLayoutBundledDocument];
}
- (void)viewDidMoveToWindow {
    [super viewDidMoveToWindow];
    if (self.window && !_interactiveView && !getenv("MINE_BUNDLED_HTML_ONLY")) [self mineInteractiveView];
}
- (void)setFrame:(NSRect)frame {
    [super setFrame:frame];
    _interactiveView.frame = self.bounds;
    [self mineLayoutBundledDocument];
}
- (void)setBounds:(NSRect)bounds {
    [super setBounds:bounds];
    _interactiveView.frame = self.bounds;
    [self mineLayoutBundledDocument];
}
#define FORWARD_WEB_EVENT(method) \
- (void)method:(NSEvent *)event { [[self mineInteractiveView] method:event]; }
FORWARD_WEB_EVENT(mouseDown)
FORWARD_WEB_EVENT(mouseUp)
FORWARD_WEB_EVENT(mouseDragged)
FORWARD_WEB_EVENT(rightMouseDown)
FORWARD_WEB_EVENT(rightMouseUp)
FORWARD_WEB_EVENT(rightMouseDragged)
FORWARD_WEB_EVENT(otherMouseDown)
FORWARD_WEB_EVENT(otherMouseUp)
FORWARD_WEB_EVENT(otherMouseDragged)
FORWARD_WEB_EVENT(mouseMoved)
FORWARD_WEB_EVENT(mouseEntered)
FORWARD_WEB_EVENT(mouseExited)
FORWARD_WEB_EVENT(keyDown)
FORWARD_WEB_EVENT(keyUp)
FORWARD_WEB_EVENT(flagsChanged)
FORWARD_WEB_EVENT(scrollWheel)
#undef FORWARD_WEB_EVENT
- (void)insertText:(id)text { [[self mineInteractiveView] insertText:text]; }
- (void)copy:(id)sender { [[self mineInteractiveView] copy:sender]; }
- (void)cut:(id)sender { [[self mineInteractiveView] cut:sender]; }
- (void)paste:(id)sender { [[self mineInteractiveView] paste:sender]; }
- (void)selectAll:(id)sender { [[self mineInteractiveView] selectAll:sender]; }
- (void)undo:(id)sender { [[self mineInteractiveView] undo:sender]; }
- (void)redo:(id)sender { [[self mineInteractiveView] redo:sender]; }
- (BOOL)isFlipped {
    return YES;
}
- (void)drawRect:(NSRect)dirty {
    if (getenv("MINE_BUNDLED_HTML_ONLY")) return;
    NSRect bounds = self.bounds;
    double w = ceil(bounds.size.width), h = ceil(bounds.size.height);
    if (!(w > 0 && h > 0 && w <= MINE_WEB_MAX_SIDE && h <= MINE_WEB_MAX_SIDE &&
          w * h <= MINE_WEB_MAX_PIXELS))
        return;
    NSGraphicsContext *context = NSGraphicsContext.currentContext;
    if (!context)
        return;
    // Window-backed legacy WebViews use the same persistent, asynchronous
    // browser child as WKWebView. Its native hit-testing receives real input.
    // Keep the legacy immediate offscreen drawing contract for callers which
    // draw a newly loaded WebFrame directly without running a window loop.
    if (self.window && _interactiveView) return;
    if ([_interactiveView mineDrawSnapshotInContext:context bounds:bounds dirty:dirty]) return;
    const uint32_t *pixels = [_mainFrame pixelsWide:(int)w high:(int)h].bytes;
    [_mainFrame drawInContext:context bounds:bounds dirty:dirty pixels:pixels width:(NSUInteger)w height:(NSUInteger)h];
}
- (void)dealloc {
    [_mainFrame detach];
    [_mainFrame release];
    [_windowScriptObject release];
    [_interactiveView release];
    [_bundledDocument release];
    [_preferences release];
    [_customUserAgent release];
    [_applicationNameForUserAgent release];
    [_groupName release];
    [_preferencesIdentifier release];
    [super dealloc];
}
@end

void mineWebDrawPixels(NSGraphicsContext *context, NSRect bounds, NSRect dirty,
                       const uint32_t *pixels, NSUInteger w, NSUInteger h,
                       NSImage **cachedImage) {
    MineCanvas canvas=context.mineCanvas;
    NSAffineTransformStruct t = canvas.transform;
    double det = t.m11 * t.m22 - t.m12 * t.m21;
    if ((!canvas.pixels && !canvas.gpu) || !pixels || !w || !h ||
        bounds.size.width <= 0 || bounds.size.height <= 0 || det == 0 || !isfinite(det))
        return;
    NSRect local = NSIntersectionRect(bounds, dirty);
    if (NSIsEmptyRect(local)) return;
    if (canvas.gpu) {
        // Keep one immutable image per browser snapshot. NSImage owns its
        // resident textures per renderer, so expose/clip paints do not upload
        // the same snapshot again. Snapshot replacement releases this cache.
        if (!*cachedImage)
            *cachedImage=[[NSImage mineImageWithPremultipliedPixels:pixels width:w height:h] retain];
        [context saveGraphicsState];
        @try {
            NSRectClip(local);
            // Browser rows start at the view's minimum y, unlike NSImage's
            // bottom-up source coordinates. This mapping does not depend on
            // whether the caller installed a flipped view in the context.
            [context mineSetTransform:(NSAffineTransformStruct){1,0,0,-1,0,NSMinY(bounds)+NSMaxY(bounds)} append:YES];
            [*cachedImage drawInRect:bounds fromRect:NSZeroRect operation:NSCompositeCopy fraction:1
                respectFlipped:NO hints:@{NSImageHintInterpolation:@(NSImageInterpolationNone)}];
        } @finally { [context restoreGraphicsState]; }
        return;
    }
    NSRect clip = NSIntersectionRect(canvas.clip, canvas.baseClip);
    for (NSInteger y = (NSInteger)floor(NSMinY(clip)); y < ceil(NSMaxY(clip)); ++y) {
        for (NSInteger x = (NSInteger)floor(NSMinX(clip)); x < ceil(NSMaxX(clip)); ++x) {
            double dx = x + 0.5 - t.tX, dy = y + 0.5 - t.tY;
            NSPoint point =
                NSMakePoint((dx * t.m22 - dy * t.m21) / det, (dy * t.m11 - dx * t.m12) / det);
            if (!NSPointInRect(point, local))
                continue;
            NSUInteger sx = (NSUInteger)((point.x - bounds.origin.x) * w / bounds.size.width);
            NSUInteger sy = (NSUInteger)((point.y - bounds.origin.y) * h / bounds.size.height);
            if (sx >= (NSUInteger)w || sy >= (NSUInteger)h)
                continue;
            uint32_t src = pixels[sy * (NSUInteger)w + sx];
            NSUInteger i = (canvas.height - 1 - y) * canvas.width + x;
            unsigned a = canvas.mask ? canvas.mask[i] : 255;
            if (a == 255)
                canvas.pixels[i] = src;
            else if (a) {
                uint32_t dst = canvas.pixels[i], mixed = 0;
                for (unsigned bit = 0; bit < 32; bit += 8)
                    mixed |=
                        ((((src >> bit & 255) * a + (dst >> bit & 255) * (255 - a) + 127) / 255)
                         << bit);
                canvas.pixels[i] = mixed;
            }
        }
    }
}
