/* SPDX-License-Identifier: MIT */
#import "../Foundation/FoundationPrivate.h"
#import "../Foundation/MineRunLoop.h"
#import "AppKitPrivate.h"
#import "MineMenuSession.h"
#import <AppKit/NSSound.h>
#import <objc/message.h>
#import <CoreGraphics/CGWindow.h>
#include <mine/appkit_keyboard.h>
#include <dlfcn.h>
#include <stdlib.h>
#include <stdio.h>
#include <string.h>
#include <time.h>
#include "DesktopMenu.inc"

static NSMutableDictionary<NSServiceProviderName, id> *localServicesProviders;

void NSRegisterServicesProvider(id provider, NSServiceProviderName name) {
    if (!name.length) return;
    id previousProvider;
    @synchronized(NSApplication.class) {
        previousProvider = [localServicesProviders[name] retain];
        if (provider) {
            if (!localServicesProviders) localServicesProviders = [NSMutableDictionary new];
            localServicesProviders[name] = provider;
        } else {
            [localServicesProviders removeObjectForKey:name];
        }
    }
    [previousProvider release];
}

void NSUnregisterServicesProvider(NSServiceProviderName name) {
    NSRegisterServicesProvider(nil, name);
}

BOOL NSPerformService(NSString *itemName, NSPasteboard *pasteboard) {
    if (!itemName.length) return NO;
    id declarations = [NSBundle.mainBundle objectForInfoDictionaryKey:@"NSServices"];
    if (![declarations isKindOfClass:NSArray.class]) return NO;
    for (id declaration in declarations) {
        if (![declaration isKindOfClass:NSDictionary.class]) continue;
        id titles = declaration[@"NSMenuItem"];
        if (![titles isKindOfClass:NSDictionary.class] || ![titles[@"default"] isEqual:itemName]) continue;
        NSString *message = declaration[@"NSMessage"];
        if (![message isKindOfClass:NSString.class] || !message.length ||
            [message rangeOfString:@":"].location != NSNotFound) return NO;

        id provider = nil;
        NSString *name = declaration[@"NSPortName"];
        if ([name isKindOfClass:NSString.class] && name.length) {
            @synchronized(NSApplication.class) {
                provider = [localServicesProviders[name] retain];
            }
        }
        if (!provider) provider = [NSApp.servicesProvider retain];
        SEL action = NSSelectorFromString([message stringByAppendingString:@":userData:error:"]);
        @try {
            NSMethodSignature *signature = [provider methodSignatureForSelector:action];
            if (signature.numberOfArguments != 5 || strcmp(signature.methodReturnType, @encode(void))) return NO;
            NSString *error = nil;
            ((void (*)(id, SEL, NSPasteboard *, NSString *, NSString **))objc_msgSend)(
                provider, action, pasteboard, declaration[@"NSUserData"], &error);
            return error == nil;
        } @finally {
            [provider release];
        }
    }
    return NO;
}

static void mineScheduleOpenDocument(NSApplication *app, NSString *docPath) {
    if (!docPath.length) return;
    [NSRunLoop.mainRunLoop performInModes:@[ NSDefaultRunLoopMode ] block:^{
        NSURL *url = [NSURL fileURLWithPath:docPath];
        NSAppleEventDescriptor *target = [NSAppleEventDescriptor currentProcessDescriptor];
        NSAppleEventDescriptor *ev = [NSAppleEventDescriptor appleEventWithEventClass:'aevt'
                                                                              eventID:'odoc'
                                                                     targetDescriptor:target
                                                                             returnID:0
                                                                        transactionID:0];
        NSAppleEventDescriptor *list = [NSAppleEventDescriptor listDescriptor];
        NSData *urlBytes = [url.absoluteString dataUsingEncoding:NSUTF8StringEncoding];
        NSAppleEventDescriptor *item = [NSAppleEventDescriptor descriptorWithDescriptorType:'furl' data:urlBytes];
        [list insertDescriptor:item atIndex:1];
        [ev setParamDescriptor:list forKeyword:'----'];
        NSError *aeErr = nil;
        NSAppleEventDescriptor *reply = [ev sendEventWithOptions:0 timeout:30 error:&aeErr];
        int32_t replyErr = 0;
        if (reply) {
            NSAppleEventDescriptor *errDesc = [reply paramDescriptorForKeyword:'errn'];
            if (errDesc) replyErr = errDesc.int32Value;
        }
        if (getenv("MINE_TRACE_INPUT")) {
            fprintf(stderr, "mine: open-document path=%s sendErr=%s replyErr=%d\n",
                    docPath.UTF8String, aeErr ? aeErr.description.UTF8String : "none", (int)replyErr);
            for (NSWindow *w in app.windows) {
                NSRect f = w.frame;
                fprintf(stderr, "mine: open-document window=%s title=%s visible=%d key=%d frame=%.0fx%.0f\n",
                        object_getClassName(w), w.title.UTF8String ?: "", w.visible, w.keyWindow,
                        NSWidth(f), NSHeight(f));
            }
        }
        if (aeErr) {
            id<NSApplicationDelegate> del = app.delegate;
            if ([del respondsToSelector:@selector(application:openURLs:)])
                [del application:app openURLs:@[url]];
            else if ([del respondsToSelector:@selector(application:openFiles:)])
                [del application:app openFiles:@[docPath]];
            else if ([del respondsToSelector:@selector(application:openFile:)])
                [del application:app openFile:docPath];
            else {
                NSDocumentController *documents = NSDocumentController.sharedDocumentController;
                if (documents.documentClassNames.count)
                    [documents openDocumentWithContentsOfURL:url display:YES completionHandler:nil];
            }
        }
    }];
}

@interface NSWindow (MineQuartzDescription)
- (NSDictionary *)mineQuartzDescriptionWithDisplayHeight:(CGFloat)height;
- (CGError)mineSetQuartzWarp:(const CGSWarpPoint *)points;
@end
@interface NSApplication (MineEventBatch)
- (void)mineDispatchEventBatch:(NSEvent *)first mode:(NSString *)mode;
- (BOOL)mineModalPreventsApplicationTermination;
@end
extern BOOL mineDraggingHandleEvent(NSEvent *event);

NSApplication *NSApp;
static mine_appkit_keyboard_observer keyboardObserver;
void mine_appkit_set_keyboard_observer(mine_appkit_keyboard_observer observer) {
    __atomic_store_n(&keyboardObserver, observer, __ATOMIC_RELEASE);
}
NSRunLoopMode const NSEventTrackingRunLoopMode = @"NSEventTrackingRunLoopMode";
NSRunLoopMode const NSModalPanelRunLoopMode = @"NSModalPanelRunLoopMode";
NSNotificationName const NSApplicationWillFinishLaunchingNotification =
    @"NSApplicationWillFinishLaunchingNotification";
NSNotificationName const NSApplicationDidFinishLaunchingNotification =
    @"NSApplicationDidFinishLaunchingNotification";
NSNotificationName const NSApplicationWillBecomeActiveNotification =
    @"NSApplicationWillBecomeActiveNotification";
NSNotificationName const NSApplicationWillResignActiveNotification =
    @"NSApplicationWillResignActiveNotification";
NSNotificationName const NSApplicationDidResignActiveNotification =
    @"NSApplicationDidResignActiveNotification";
NSString *const NSApplicationLaunchUserNotificationKey = @"NSApplicationLaunchUserNotificationKey";
NSNotificationName const NSApplicationWillHideNotification=@"NSApplicationWillHideNotification";
NSNotificationName const NSApplicationDidHideNotification=@"NSApplicationDidHideNotification";
NSNotificationName const NSApplicationWillUnhideNotification=@"NSApplicationWillUnhideNotification";
NSNotificationName const NSApplicationDidUnhideNotification=@"NSApplicationDidUnhideNotification";
NSNotificationName const NSApplicationDidChangeOcclusionStateNotification =
    @"NSApplicationDidChangeOcclusionStateNotification";
NSNotificationName const NSApplicationWillTerminateNotification =
    @"NSApplicationWillTerminateNotification";
@interface MineWindowSlot : NSObject {
  @public
    __weak NSWindow *window;
    NSInteger number;
}
@end
@implementation MineWindowSlot
@end

@implementation NSDockTile {
    __weak id _owner;
    NSView *_contentView;
    NSString *_badgeLabel;
}

- (instancetype)init {
    if ((self = [super init])) _showsApplicationBadge = YES;
    return self;
}
- (instancetype)initWithOwner:(id)owner {
    if ((self = [self init])) _owner = owner;
    return self;
}
- (id)owner { return _owner; }
- (NSSize)size { return NSMakeSize(128, 128); }
- (void)display { [_contentView setNeedsDisplay:YES]; }
- (void)dealloc {
    [_contentView release];
    [_badgeLabel release];
    [super dealloc];
}
@end

@implementation NSApplication {
    NSMutableArray *_pending, *_windows;
    NSMutableDictionary *_windowItems, *_windowsByNumber;
    NSMenu *_mainMenu;
    NSMenu *_windowsMenu;
    NSMenu *_servicesMenu;
    id _servicesProvider;
    NSMenu *_helpMenu;
    NSImage *_applicationIconImage;
    NSDockTile *_dockTile;
    NSHashTable *_userInterfaceItemSearchHandlers;
    __weak NSWindow *_keyWindow, *_mainWindow, *_restoreHiddenKey;
    __weak id<NSApplicationDelegate> _delegate;
    NSEvent *_current;
    BOOL _running, _launched, _launching, _stop, _displayScheduled, _displayAttached, _active, _hidden, _launchHiddenPending, _workspaceActivatePending;
    NSApplicationActivationPolicy _activationPolicy;
    NSApplicationOcclusionState _reportedOcclusionState;
    NSApplicationPresentationOptions _presentationOptions;
    BOOL _changingActive, _requestedActive;
    BOOL _terminationInProgress, _terminationReplyPending, _terminationReplyReceived, _terminationReplyAllows;
    uint64_t _displayReadSeq;
}
@dynamic appearance,effectiveAppearance;
@synthesize servicesMenu = _servicesMenu;
@synthesize servicesProvider = _servicesProvider;
- (NSApplicationOcclusionState)occlusionState {
    if (self.hidden) return 0;
    for (NSWindow *window in self.windows)
        if (window.occlusionState & NSWindowOcclusionStateVisible)
            return NSApplicationOcclusionStateVisible;
    return 0;
}
- (void)minePublishOcclusionChange {
    NSApplicationOcclusionState state = self.occlusionState;
    if (state == _reportedOcclusionState) return;
    _reportedOcclusionState = state;
    [NSNotificationCenter.defaultCenter postNotificationName:NSApplicationDidChangeOcclusionStateNotification object:self];
}
+ (NSApplication *)sharedApplication {
    @synchronized([NSApplication class]) {
        if (!NSApp) {
            NSApp = [[self alloc] init];
            if (NSApp) mineSetDistributedNotificationApplicationSuspended(!NSApp.active);
        }
        return NSApp;
    }
}
- (instancetype)init {
    if ((self = [super init])) {
        const char *hiddenRequest=getenv("MINE_LOGIN_ITEM_HIDDEN");
        _hidden=_launchHiddenPending=hiddenRequest&&!strcmp(hiddenRequest,"1");
        if(hiddenRequest)unsetenv("MINE_LOGIN_ITEM_HIDDEN");
        const char *activation = getenv("MINE_WORKSPACE_ACTIVATE");
        _workspaceActivatePending = activation && !strcmp(activation, "1");
        if (activation) unsetenv("MINE_WORKSPACE_ACTIVATE");
        _pending = [NSMutableArray new];
        _windows = [NSMutableArray new];
        _windowsByNumber = [NSMutableDictionary new];
        _windowItems = [NSMutableDictionary new];
        NSDictionary *info=NSBundle.mainBundle.infoDictionary;
        _activationPolicy=info.count ? NSApplicationActivationPolicyRegular : NSApplicationActivationPolicyProhibited;
        if([info[@"LSUIElement"] boolValue])_activationPolicy=NSApplicationActivationPolicyAccessory;
        if([info[@"LSBackgroundOnly"] boolValue])_activationPolicy=NSApplicationActivationPolicyProhibited;
        [NSRunLoop.mainRunLoop mineAddCommonMode:NSEventTrackingRunLoopMode];
        [NSRunLoop.mainRunLoop mineAddCommonMode:NSModalPanelRunLoopMode];
    }
    return self;
}
- (id<NSApplicationDelegate>)delegate {
    return _delegate;
}
- (NSMenu *)mainMenu{return _mainMenu;}
- (void)setMainMenu:(NSMenu *)menu {
 if(menu==_mainMenu)return;[menu retain];[_mainMenu release];_mainMenu=menu;mineMenuMainMenuChanged();
 mineStartDesktopMenu();
}
- (NSImage *)applicationIconImage {
    if (_applicationIconImage) return [[_applicationIconImage retain] autorelease];
    return [NSImage imageNamed:NSImageNameApplicationIcon];
}
- (void)setApplicationIconImage:(NSImage *)image {
    if (image == _applicationIconImage) return;
    [image retain];
    [_applicationIconImage release];
    _applicationIconImage = image;
}
- (NSDockTile *)dockTile {
    if (!_dockTile) _dockTile = [[NSDockTile alloc] initWithOwner:self];
    return _dockTile;
}
- (void)registerUserInterfaceItemSearchHandler:(id<NSUserInterfaceItemSearching>)handler {
    if (!handler) return;
    if (!_userInterfaceItemSearchHandlers)
        _userInterfaceItemSearchHandlers = [[NSHashTable alloc] initWithOptions:
            NSHashTableWeakMemory | NSHashTableObjectPointerPersonality capacity:0];
    [_userInterfaceItemSearchHandlers addObject:handler];
}
- (void)unregisterUserInterfaceItemSearchHandler:(id<NSUserInterfaceItemSearching>)handler {
    [_userInterfaceItemSearchHandlers removeObject:handler];
}
- (NSMenu *)helpMenu { return _helpMenu; }
- (void)setHelpMenu:(NSMenu *)menu {
    if (menu == _helpMenu) return;
    [menu retain];
    [_helpMenu release];
    _helpMenu = menu;
}
- (NSMenu *)windowsMenu { return _windowsMenu; }
- (void)setWindowsMenu:(NSMenu *)menu {
    if(menu==_windowsMenu)return;
    for(NSMenuItem *item in _windowItems.allValues)[item.menu removeItem:item];
    [menu retain];[_windowsMenu release];_windowsMenu=menu;
    for(NSMenuItem *item in _windowItems.allValues)if(!item.menu)[menu addItem:item];
}
- (void)addWindowsItem:(NSWindow *)window title:(NSString *)title filename:(BOOL)filename {
    // The filename form is supplied as an already converted display title.
    (void)filename;
    if(!window || window.excludedFromWindowsMenu || _windowItems[@(window.windowNumber)])return;
    NSMenuItem *item=[[[NSMenuItem alloc] initWithTitle:title ?: @"" action:@selector(makeKeyAndOrderFront:) keyEquivalent:@""] autorelease];
    item.target=window;item.state=window.keyWindow ? NSControlStateValueOn : NSControlStateValueOff;
    _windowItems[@(window.windowNumber)]=item;[_windowsMenu addItem:item];
}
- (void)changeWindowsItem:(NSWindow *)window title:(NSString *)title filename:(BOOL)filename {
    if(!window)return;
    if(window.excludedFromWindowsMenu){[self removeWindowsItem:window];return;}
    NSMenuItem *item=_windowItems[@(window.windowNumber)];
    if(item)item.title=title ?: @"";
    else [self addWindowsItem:window title:title filename:filename];
}
- (void)removeWindowsItem:(NSWindow *)window {
    if(!window)return;
    NSNumber *key=@(window.windowNumber);NSMenuItem *item=_windowItems[key];
    [item.menu removeItem:item];[_windowItems removeObjectForKey:key];
}
- (void)updateWindowsItem:(NSWindow *)window {
    if(!window)return;
    NSMenuItem *item=_windowItems[@(window.windowNumber)];
    item.state=window.keyWindow ? NSControlStateValueOn : NSControlStateValueOff;
}
- (void)setDelegate:(id<NSApplicationDelegate>)delegate {
    NSNotificationCenter *center = NSNotificationCenter.defaultCenter;
    id previous = _delegate;
    _delegate = delegate;
    NSString *names[] = {NSApplicationWillFinishLaunchingNotification,
                         NSApplicationDidFinishLaunchingNotification,
                         NSApplicationWillBecomeActiveNotification,
                         NSApplicationDidBecomeActiveNotification,
                         NSApplicationWillResignActiveNotification,
                         NSApplicationDidResignActiveNotification,
                         NSApplicationWillTerminateNotification};
    SEL selectors[] = {@selector(applicationWillFinishLaunching:),
                       @selector(applicationDidFinishLaunching:),
                       @selector(applicationWillBecomeActive:),
                       @selector(applicationDidBecomeActive:),
                       @selector(applicationWillResignActive:),
                       @selector(applicationDidResignActive:),
                       @selector(applicationWillTerminate:)};
    for (NSUInteger i = 0; i < sizeof(names) / sizeof(names[0]); ++i) {
        if (previous)
            [center removeObserver:previous name:names[i] object:self];
        if ([delegate respondsToSelector:selectors[i]])
            [center addObserver:delegate selector:selectors[i] name:names[i] object:self];
    }
}
- (BOOL)isRunning {
    @synchronized(self) {
        return _running;
    }
}
- (NSUserInterfaceLayoutDirection)userInterfaceLayoutDirection {
    return [NSLocale characterDirectionForLanguage:NSLocale.preferredLanguages.firstObject]==NSLocaleLanguageDirectionRightToLeft
        ? NSUserInterfaceLayoutDirectionRightToLeft : NSUserInterfaceLayoutDirectionLeftToRight;
}
- (BOOL)isHidden { return _hidden; }
- (void)mineRememberHiddenKey:(NSWindow *)window { _restoreHiddenKey=window; }
- (void)hide:(id)sender {
    if(!NSThread.isMainThread)mineRaise(NSInternalInconsistencyException,@"Application hiding requires the main thread");
    if(_hidden)return;
    [NSNotificationCenter.defaultCenter postNotificationName:NSApplicationWillHideNotification object:self];
    _restoreHiddenKey=_keyWindow;_hidden=YES;
    for(NSWindow *window in self.windows)[window mineApplicationHiddenChanged:YES];
    [self mineSetActive:NO];
    [NSNotificationCenter.defaultCenter postNotificationName:NSApplicationDidHideNotification object:self];
}
- (void)unhideWithoutActivation {
    if(!NSThread.isMainThread)mineRaise(NSInternalInconsistencyException,@"Application unhiding requires the main thread");
    if(!_hidden)return;
    [NSNotificationCenter.defaultCenter postNotificationName:NSApplicationWillUnhideNotification object:self];
    _hidden=NO;
    NSArray *windows=self.windows;
    for(NSUInteger i=windows.count;i;--i)[windows[i-1] mineApplicationHiddenChanged:NO];
    [NSNotificationCenter.defaultCenter postNotificationName:NSApplicationDidUnhideNotification object:self];
}
- (void)unhide:(id)sender {
    [self unhideWithoutActivation];
    [self activateIgnoringOtherApps:YES];
}
- (BOOL)isActive {
    return _active;
}
- (void)mineSetActiveFromWorker:(NSNumber *)active {
    [self mineSetActive:active.boolValue];
}
- (void)mineSetActive:(BOOL)active {
    if (!NSThread.isMainThread) {
        [self performSelectorOnMainThread:@selector(mineSetActiveFromWorker:)
                               withObject:@(active) waitUntilDone:NO];
        return;
    }
    _requestedActive = active;
    if (_changingActive || _active == active)
        return;

    NSNotificationCenter *center = NSNotificationCenter.defaultCenter;
    _changingActive = YES;
    @try {
        while (_active != _requestedActive) {
            BOOL next = _requestedActive;
            [center postNotificationName:next ? NSApplicationWillBecomeActiveNotification
                                              : NSApplicationWillResignActiveNotification
                                   object:self];
            _active = next;
            NSArray *windows = self.windows;
            if (next) {
                // Restore back to front, retaining the application's relative order.
                for (NSUInteger i = windows.count; i; --i)
                    [windows[i - 1] mineApplicationActiveChanged:YES];
                for (NSWindow *window in windows)
                    [window mineRestoreDeactivatedSheets];
            } else {
                for (NSWindow *window in windows)
                    [window mineApplicationActiveChanged:NO];
            }
            mineSetDistributedNotificationApplicationSuspended(!next);
            [center postNotificationName:next ? NSApplicationDidBecomeActiveNotification
                                              : NSApplicationDidResignActiveNotification
                                   object:self];
        }
    } @finally {
        _changingActive = NO;
    }
}
- (NSApplicationActivationPolicy)activationPolicy {
    @synchronized(self) { return _activationPolicy; }
}
- (BOOL)setActivationPolicy:(NSApplicationActivationPolicy)policy {
    if(policy!=NSApplicationActivationPolicyRegular && policy!=NSApplicationActivationPolicyAccessory &&
       policy!=NSApplicationActivationPolicyProhibited)return NO;
    @synchronized(self) { _activationPolicy=policy; }
    return YES;
}
- (void)mineActivateFromWorker:(NSNumber *)ignoreOtherApps {
    [self activateIgnoringOtherApps:ignoreOtherApps.boolValue];
}
- (void)deactivate {
    [self mineSetActive:NO];
}
- (NSInteger)requestUserAttention:(NSRequestUserAttentionType)requestType {
    if (requestType == NSCriticalRequest) {
        void (^alert)(void) = ^{
            if (!self.isActive && self.activationPolicy != NSApplicationActivationPolicyProhibited)
                NSBeep();
        };
        if (NSThread.isMainThread) alert();
        else [NSRunLoop.mainRunLoop performInModes:@[NSRunLoopCommonModes] block:alert];
    }
    // There is no persistent Dock request to cancel. A critical alert uses
    // the existing alert sound and completes without activating the app.
    return 0;
}
- (void)cancelUserAttentionRequest:(NSInteger)request {
    (void)request;
}
- (void)activateIgnoringOtherApps:(BOOL)ignoreOtherApps {
    if(_launchHiddenPending || self.activationPolicy==NSApplicationActivationPolicyProhibited)return;
    if (!NSThread.isMainThread) {
        [self performSelectorOnMainThread:@selector(mineActivateFromWorker:)
                               withObject:@(ignoreOtherApps) waitUntilDone:NO];
        return;
    }
    if(_hidden)[self unhideWithoutActivation];
    [self mineSetActive:YES];
    NSWindow *window=self.modalWindow ?: (_restoreHiddenKey.visible ? _restoreHiddenKey : nil) ?: self.keyWindow ?: self.mainWindow;
    _restoreHiddenKey=nil;
    if (!window)
        for (NSWindow *candidate in self.orderedWindows)
            if (candidate.canBecomeKeyWindow) { window=candidate;break; }
    if (window) {
        [window makeKeyAndOrderFront:self];
        // Wayland grants focus using an activation token or a recent user
        // input serial; this legacy flag does not override compositor policy.
        mine_window_activate(window.windowNumber);
    }
}
// NSApp.presentationOptions is a separate, application-level request from
// currentSystemPresentationOptions (which reports what the compositor shows).
// Original VLC's fullscreen path calls [NSApp setPresentationOptions:] with
// HideDock|AutoHideMenuBar|FullScreen and aborts if the selector is absent.
// Mine cannot hide a Wayland compositor's dock/menu bar: report that honestly
// for the unsupported bits instead of storing a value that has no effect.
- (NSApplicationPresentationOptions)presentationOptions {
    return _presentationOptions;
}
- (void)setPresentationOptions:(NSApplicationPresentationOptions)options {
    // Fullscreen plus the chrome-visibility options are real here: the window
    // covers the output and Mine draws no application menu bar. The security
    // options (DisableProcessSwitching/ForceQuit/SessionTermination/AppleMenu)
    // describe restrictions this process cannot impose, so they are rejected
    // rather than stored as if they took effect.
    const NSApplicationPresentationOptions supported =
        NSApplicationPresentationFullScreen | NSApplicationPresentationDefault |
        NSApplicationPresentationHideDock | NSApplicationPresentationAutoHideDock |
        NSApplicationPresentationHideMenuBar | NSApplicationPresentationAutoHideMenuBar |
        NSApplicationPresentationAutoHideToolbar |
        NSApplicationPresentationDisableMenuBarTransparency;
    if (options & ~supported)
        mineRaise(NSInvalidArgumentException,
                   @"requested NSApplicationPresentationOptions cannot be honoured by this compositor");
    _presentationOptions = options;
    // FullScreen is a request for the key window; the window itself owns the
    // actual xdg-shell transition and posts the enter/exit notifications.
    NSWindow *window = self.keyWindow ?: self.mainWindow;
    if (options & NSApplicationPresentationFullScreen) {
        if (window && !mine_window_fullscreen_state(window.windowNumber))
            [window toggleFullScreen:nil];
    } else if (window && mine_window_fullscreen_state(window.windowNumber))
        [window toggleFullScreen:nil];
}
- (NSApplicationPresentationOptions)currentSystemPresentationOptions {
    NSWindow *window=self.keyWindow;
    return window && mine_window_fullscreen_state(window.windowNumber) ? NSApplicationPresentationFullScreen : NSApplicationPresentationDefault;
}
- (void)finishLaunching {
    if (_launched || _launching)
        return;
    _launching = YES;
    @try {
        mineStartDesktopMenu();
        [NSNotificationCenter.defaultCenter
            postNotificationName:NSApplicationWillFinishLaunchingNotification
                          object:self];
        _launched = YES;
        [NSNotificationCenter.defaultCenter
            postNotificationName:NSApplicationDidFinishLaunchingNotification
                          object:self];
        const char *openDoc = getenv("MINE_OPEN_DOCUMENT");
        if (openDoc && openDoc[0])
            mineScheduleOpenDocument(self, [NSString stringWithUTF8String:openDoc]);
        if (_workspaceActivatePending && !_hidden) [self activateIgnoringOtherApps:NO];
        _workspaceActivatePending = NO;
    } @finally {
        _launching = NO;_launchHiddenPending=NO;
    }
}
- (void)run {
    if (!NSThread.isMainThread)
        mineRaise(NSInternalInconsistencyException, @"Application runs on the main thread");
    @synchronized(self) {
        if (_running)
            return;
        _running = YES;
        _stop = NO;
    }
    @try {
        [self finishLaunching];
        for (;;)
            @autoreleasepool {
                @synchronized(self) {
                    if (_stop)
                        break;
                }
                NSEvent *e = [self nextEventMatchingMask:NSEventMaskAny
                                               untilDate:NSDate.distantFuture
                                                  inMode:NSDefaultRunLoopMode
                                                 dequeue:YES];
                if (e)
                    [self mineDispatchEventBatch:e mode:NSDefaultRunLoopMode];
                [self updateWindows];
            }
    } @finally {
        @synchronized(self) {
            _running = NO;
            _stop = NO;
        }
    }
}
// Dispatch a bounded FIFO batch before the caller's normal display pass.
// The clock budget also bounds a producer which keeps the queue nonempty.
- (BOOL)mineBatchStoppedInMode:(NSString *)mode {
    @synchronized(self) {
        if (_running && _stop)
            return YES;
    }
    return [mode isEqual:NSModalPanelRunLoopMode] && [self mineModalFinished];
}
static BOOL inputWantsFrame(NSEventType type) {
    switch (type) {
    case NSEventTypeLeftMouseDown: case NSEventTypeLeftMouseUp:
    case NSEventTypeRightMouseDown: case NSEventTypeRightMouseUp:
    case NSEventTypeOtherMouseDown: case NSEventTypeOtherMouseUp:
    case NSEventTypeLeftMouseDragged: case NSEventTypeRightMouseDragged:
    case NSEventTypeOtherMouseDragged: case NSEventTypeScrollWheel:
    case NSEventTypeKeyDown: case NSEventTypeKeyUp:
        return YES;
    default:
        return NO;
    }
}
- (void)mineDispatchEventBatch:(NSEvent *)first mode:(NSString *)mode {
    uint64_t start = clock_gettime_nsec_np(CLOCK_UPTIME_RAW);
    NSEvent *event = [first retain];
    @try {
        while (event) {
            @autoreleasepool {
                [self sendEvent:event];
            }
            NSEventType dispatchedType = event.type;
            [event release];
            event = nil;
            if ([self mineBatchStoppedInMode:mode] ||
                clock_gettime_nsec_np(CLOCK_UPTIME_RAW) - start >= UINT64_C(2000000))
                break;
            // Drain input already queued for this frame. Once the batch has
            // run out of work, publish interaction feedback before polling.
            @synchronized(_pending) {
                if (_pending.count) {
                    event = [_pending[0] retain];
                    [_pending removeObjectAtIndex:0];
                }
            }
            if (!event && !inputWantsFrame(dispatchedType)) {
                @autoreleasepool {
                    event = [[self nextEventMatchingMask:NSEventMaskAny
                                               untilDate:nil
                                                  inMode:mode
                                                 dequeue:YES] retain];
                }
            }
        }
    } @finally {
        [event release];
    }
    if (![self mineBatchStoppedInMode:mode]) {
        // Keep callbacks/timers/dispatch-main live even during continuous input.
        // The existing window dirty bit coalesces a deferred display callback
        // with the caller's following updateWindows pass.
        @autoreleasepool {
            [NSRunLoop.mainRunLoop runMode:mode beforeDate:NSDate.distantPast];
        }
    }
}
- (void)stop:(id)sender {
    if (self.modalWindow) {
        [self stopModal];
        return;
    }
    @synchronized(self) {
        if (_running)
            _stop = YES;
    }
    [NSRunLoop.mainRunLoop mineWake];
}
- (void)terminate:(id)sender {
    @synchronized(self) {
        if(_terminationInProgress)return;
        _terminationInProgress=YES;
    }
    @try {
        // Modal windows and presented sheets block before asking the delegate.
        // Ordinary windows, and sheets still in the queue, are not blockers.
        if([self mineModalPreventsApplicationTermination])return;
        id<NSApplicationDelegate> delegate=[[self.delegate retain] autorelease];
        NSApplicationTerminateReply reply=NSTerminateNow;
        @synchronized(self) {
            _terminationReplyPending=YES;
            _terminationReplyReceived=NO;
            _terminationReplyAllows=NO;
        }
        if([delegate respondsToSelector:@selector(applicationShouldTerminate:)])
            reply=[delegate applicationShouldTerminate:self];
        if(reply==NSTerminateCancel)return;
        if(reply==NSTerminateLater) {
            NSRunLoop *loop=NSRunLoop.mainRunLoop;
            for(;;) {
                NSUInteger generation=[loop mineWakeGeneration];
                @synchronized(self) { if(_terminationReplyReceived)break; }
                @autoreleasepool {
                    NSEvent *event=[self nextEventMatchingMask:NSEventMaskAny untilDate:nil
                        inMode:NSModalPanelRunLoopMode dequeue:YES];
                    if(event)[self mineDispatchEventBatch:event mode:NSModalPanelRunLoopMode];
                    [self updateWindows];
                    BOOL waiting;
                    @synchronized(self) { waiting=!_terminationReplyReceived; }
                    // Capture the generation before checking input/reply so a
                    // concurrent reply cannot be lost between check and wait.
                    if(waiting && !event)[loop mineWaitInMode:NSModalPanelRunLoopMode
                        beforeDate:NSDate.distantFuture afterGeneration:generation];
                }
            }
            @synchronized(self) { if(!_terminationReplyAllows)return; }
        } else if(reply!=NSTerminateNow) {
            mineRaise(NSInvalidArgumentException,@"Invalid application termination reply");
        }
        @synchronized(self) { _terminationReplyPending=NO; }
        [NSNotificationCenter.defaultCenter postNotificationName:NSApplicationWillTerminateNotification
                                                          object:self];
        exit(0);
    } @finally {
        @synchronized(self) {
            _terminationInProgress=NO;
            _terminationReplyPending=NO;
        }
    }
}
- (void)replyToApplicationShouldTerminate:(BOOL)shouldTerminate {
    @synchronized(self) {
        if(!_terminationInProgress || !_terminationReplyPending || _terminationReplyReceived)return;
        _terminationReplyAllows=shouldTerminate;
        _terminationReplyReceived=YES;
        _terminationReplyPending=NO;
    }
    [NSRunLoop.mainRunLoop mineWake];
}
- (void)postEvent:(NSEvent *)event atStart:(BOOL)front {
    if (!event)
        mineRaise(NSInvalidArgumentException, @"Cannot post an empty event");
    @synchronized(_pending) {
        if (front)
            [_pending insertObject:event atIndex:0];
        else
            [_pending addObject:event];
    }
    [NSRunLoop.mainRunLoop mineWake];
}
static BOOL matches(NSEvent *event, NSEventMask mask) {
    return event.type < 64 && (mask & NSEventMaskFromType(event.type));
}
- (NSEvent *)nextEventMatchingMask:(NSEventMask)mask
                         untilDate:(NSDate *)expiration
                            inMode:(NSString *)mode
                           dequeue:(BOOL)dequeue {
    NSRunLoop *loop = NSRunLoop.mainRunLoop;
    if (!NSThread.isMainThread)
        mineRaise(NSInternalInconsistencyException, @"Events are read on the main thread");
    BOOL pollDisplay = _displayAttached;
    for (;;) {
        NSUInteger generation = [loop mineWakeGeneration];
        @synchronized(_pending) {
            for (NSUInteger i = 0; i < _pending.count; i++) {
                NSEvent *e = _pending[i];
                if (matches(e, mask)) {
                    [[e retain] autorelease];
                    if (dequeue)
                        [_pending removeObjectAtIndex:i];
                    return e;
                }
            }
        }
        @synchronized(self) {
            if (_running && _stop)
                return nil;
        }
        if ([mode isEqual:NSModalPanelRunLoopMode] && [self mineModalFinished])
            return nil;
        if (pollDisplay) {
            pollDisplay = NO;
            [self mineReadDisplay];
            continue;
        }
        if (!expiration || expiration.timeIntervalSinceNow <= 0)
            return nil;
        @autoreleasepool {
            uint64_t readBefore = _displayReadSeq;
            [loop mineWaitInMode:mode beforeDate:expiration afterGeneration:generation];
            // Rendering and timer callbacks can keep producing work without a
            // new NSEvent. Drain their temporary images each turn, and service
            // Wayland buffer releases even when run-loop work precedes fd polling,
            // but skip a redundant second poll if the wait already drained it.
            BOOL stopping;
            @synchronized(self) {
                stopping = _running && _stop;
            }
            if (_displayAttached && !stopping && _displayReadSeq == readBefore)
                [self mineReadDisplay];
        }
    }
}
- (void)discardEventsMatchingMask:(NSEventMask)mask beforeEvent:(NSEvent *)event {
    @synchronized(_pending) {
        for (NSUInteger i = _pending.count; i; i--) {
            NSEvent *queued = _pending[i - 1];
            if (queued != event && matches(queued, mask) &&
                (!event || queued.timestamp < event.timestamp))
                [_pending removeObjectAtIndex:i - 1];
        }
    }
}
- (NSEvent *)currentEvent {
    return _current;
}
static BOOL tracesInputPresentation(void) {
    static int enabled = -1;
    int value = __atomic_load_n(&enabled, __ATOMIC_RELAXED);
    if (value < 0) {
        value = getenv("MINE_TRACE_INPUT_PRESENT") != NULL;
        __atomic_store_n(&enabled, value, __ATOMIC_RELAXED);
    }
    return value;
}
- (void)sendEvent:(NSEvent *)event {
    event=mineMonitorLocalEvent(event);
    if (!event) return;
    NSEvent *prior = _current;
    _current = [event retain];
    @try {
        if(mineMenuHandleEvent(event))return;
        NSWindow *window = [self windowWithWindowNumber:event.windowNumber];
        if (![self mineAllowsInput:window])
            return;
        if (window && tracesInputPresentation() && inputWantsFrame(event.type) && event.mineHostInput &&
            event.timestamp > 0 && event.timestamp < (double)UINT64_MAX / 1000000000.0)
            mine_window_trace_input(event.windowNumber, (uint32_t)event.type,
                                    (uint64_t)(event.timestamp * 1000000000.0));
        if(mineDraggingHandleEvent(event))return;
        if (event.type == NSEventTypeKeyDown) {
            BOOL command = (event.modifierFlags & NSEventModifierFlagCommand) != 0;
            BOOL control = (event.modifierFlags & NSEventModifierFlagControl) != 0;
            if(getenv("MINE_TRACE_KEY")) {
                struct timespec now;
                clock_gettime(CLOCK_UPTIME_RAW,&now);
                fprintf(stderr,"mine: dispatch key code=%u modifiers=%lu window=%ld responder=%s uptime=%.6f\n",
                    event.keyCode,(unsigned long)event.modifierFlags,(long)window.windowNumber,
                    NSStringFromClass([window.firstResponder class]).UTF8String ?: "nil",
                    now.tv_sec+now.tv_nsec*1e-9);
            }
            BOOL ordinaryReturn=[window mineIsDefaultButtonKey:event] &&
                !(event.modifierFlags&NSEventModifierFlagControl);
            if ((command || control) && [_mainMenu performKeyEquivalent:event])
                return;
            if (!ordinaryReturn && (command || control || window.isSheet || (window && window == self.modalWindow)) &&
                [window performKeyEquivalent:event])
                return;
        }
        [window sendEvent:event];
    } @finally {
        [_current release];
        _current = prior;
    }
}
- (void)mineRegisterWindow:(NSWindow *)window number:(NSInteger)number {
    MineWindowSlot *slot = [[MineWindowSlot new] autorelease];
    slot->window = window;
    slot->number = number;
    @synchronized(_windows) {
        [_windows addObject:slot];
        _windowsByNumber[@(number)] = slot;
    }
}
- (void)mineUnregisterWindowNumber:(NSInteger)number {
    if (!number) return;
    @synchronized(_windows) {
        NSNumber *key = @(number);
        MineWindowSlot *slot = _windowsByNumber[key];
        if (slot) {
            [_windows removeObjectIdenticalTo:slot];
            [_windowsByNumber removeObjectForKey:key];
        }
    }
}
- (NSArray *)windows {
    NSMutableArray *list = [NSMutableArray array];
    @synchronized(_windows) {
        for (NSUInteger i = 0; i < _windows.count;) {
            MineWindowSlot *slot = _windows[i];
            NSWindow *window = slot->window;
            if (window) {
                [list addObject:window];
                i++;
            } else {
                [_windowsByNumber removeObjectForKey:@(slot->number)];
                [_windows removeObjectAtIndex:i];
            }
        }
    }
    return [[list copy] autorelease];
}
// CoreGraphics may be used without AppKit. Its window list queries this existing
// session without launching an NSApplication or creating a window.
+ (NSArray *)mineQuartzWindowDescriptionsWithDisplayHeight:(CGFloat)height {
    NSArray *windows=NSApp.windows;
    NSMutableArray *result=[NSMutableArray arrayWithCapacity:windows.count];
    for (NSWindow *window in windows) {
        NSDictionary *info=[window mineQuartzDescriptionWithDisplayHeight:height];
        if (info) [result addObject:info];
    }
    return result;
}
+ (CGImageRef)mineQuartzCopyImageForWindowNumber:(NSInteger)number {
    for (NSWindow *window in NSApp.windows)
        if (window.windowNumber==number) return [window mineQuartzCopyImage];
    return NULL;
}
+ (void)mineSetQuartzUpdatesDisabled:(BOOL)disabled {
    if (disabled) NSDisableScreenUpdates();
    else NSEnableScreenUpdates();
}
+ (CGError)mineSetQuartzWindow:(CGWindowID)number warp:(const CGSWarpPoint *)points {
    NSWindow *window=[NSApp windowWithWindowNumber:number];
    return window ? [window mineSetQuartzWarp:points] : kCGErrorIllegalArgument;
}
- (NSArray *)orderedWindows {
    NSMutableArray *list = [NSMutableArray array];
    for (NSWindow *w in self.windows)
        if (w.visible)
            [list addObject:w];
    return [[list copy] autorelease];
}
- (NSWindow *)windowWithWindowNumber:(NSInteger)number {
    @synchronized(_windows) {
        MineWindowSlot *slot = _windowsByNumber[@(number)];
        return slot ? [[slot->window retain] autorelease] : nil;
    }
}
- (void)enumerateWindowsWithOptions:(NSWindowListOptions)options
                         usingBlock:(void (^)(NSWindow *, BOOL *))block {
    if (!block) return;
    NSArray *windows = (options & NSWindowListOrderedFrontToBack) ? self.orderedWindows : self.windows;
    BOOL stop = NO;
    for (NSWindow *window in windows) {
        block(window, &stop);
        if (stop) break;
    }
}
- (void)mineOrder:(NSWindow *)window front:(BOOL)front {
    [self mineOrderWindowGroup:@[window] root:window front:front relativeTo:nil];
}
- (void)mineOrderWindowGroup:(NSArray *)windows root:(NSWindow *)root front:(BOOL)front relativeTo:(NSWindow *)relative {
    @synchronized(_windows) {
        NSMutableArray *slots=[NSMutableArray array];NSUInteger originalRoot=0;
        for(NSWindow *window in windows)for(MineWindowSlot *slot in _windows)
            if(slot->window==window){[slots addObject:slot];break;}
        for(MineWindowSlot *slot in _windows){if(slot->window==root)break;if([windows indexOfObjectIdenticalTo:slot->window]==NSNotFound)++originalRoot;}
        for(MineWindowSlot *slot in slots)[_windows removeObjectIdenticalTo:slot];
        NSUInteger at=NSNotFound;
        if(relative&&[windows indexOfObjectIdenticalTo:relative]!=NSNotFound)at=originalRoot<_windows.count?originalRoot:_windows.count;
        else if(relative&&relative.level==root.level) {
            for(NSUInteger i=0;i<_windows.count;++i)if(((MineWindowSlot *)_windows[i])->window==relative){at=i+(front?0:1);break;}
        }
        if(at==NSNotFound) {
            at=0;
            for(;at<_windows.count;++at){NSWindow *other=((MineWindowSlot *)_windows[at])->window;if(!other||(front?other.level<=root.level:other.level<root.level))break;}
        }
        for(MineWindowSlot *slot in slots.reverseObjectEnumerator)[_windows insertObject:slot atIndex:at];
    }
}
- (NSWindow *)keyWindow {
    return _keyWindow;
}
- (NSWindow *)mainWindow {
    return _mainWindow;
}
- (void)mineSetKey:(NSWindow *)window {
    if (window && ![self mineAllowsInput:window])
        return;
    if (window)
        [self mineSetActive:YES];
    NSWindow *old = _keyWindow;
    if (old == window)
        return;
    _keyWindow = window;
    [old resignKeyWindow];
    [window becomeKeyWindow];
    [self updateWindowsItem:old];[self updateWindowsItem:window];
}
- (void)mineSetMain:(NSWindow *)window {
    if (window && ![self mineAllowsInput:window])
        return;
    NSWindow *old = _mainWindow;
    if (old == window) return;
    _mainWindow = window;
    [old resignMainWindow];
    if (_mainWindow == window) [window becomeMainWindow];
}
- (id)targetForAction:(SEL)action to:(id)target from:(id)sender {
    if (!action)
        return nil;
    if (target)
        return [target respondsToSelector:action] ? target : nil;
    NSWindow *windows[] = {self.keyWindow, self.mainWindow};
    for (unsigned i = 0; i < 2; i++) {
        NSWindow *w = windows[i];
        if (!w || (i && w == windows[0]))
            continue;
        for (NSResponder *r = w.firstResponder; r; r = r.nextResponder)
            if ([r respondsToSelector:action])
                return r;
        if ([w.delegate respondsToSelector:action])
            return w.delegate;
    }
    if ([self respondsToSelector:action])
        return self;
    return [_delegate respondsToSelector:action] ? _delegate : nil;
}
- (id)targetForAction:(SEL)action {
    return [self targetForAction:action to:nil from:nil];
}
- (BOOL)validateMenuItem:(NSMenuItem *)item {
    return item.action && [self respondsToSelector:item.action];
}
- (BOOL)sendAction:(SEL)action to:(id)target from:(id)sender {
    id receiver = [self targetForAction:action to:target from:sender];
    if (!receiver)
        return NO;
    NSMenu *menu=[sender isKindOfClass:NSMenuItem.class] ? [[(NSMenuItem *)sender menu] retain] : nil;
    if (menu) {
        NSDictionary *details=@{@"MenuItem":sender};
        NSNotificationCenter *center=NSNotificationCenter.defaultCenter;
        [receiver retain];
        @try {
            [center postNotificationName:NSMenuWillSendActionNotification object:menu userInfo:details];
            ((void (*)(id, SEL, id))objc_msgSend)(receiver, action, sender);
            [center postNotificationName:NSMenuDidSendActionNotification object:menu userInfo:details];
        } @finally { [receiver release];[menu release]; }
        return YES;
    }
    ((void (*)(id, SEL, id))objc_msgSend)(receiver, action, sender);
    return YES;
}
- (BOOL)isFullKeyboardAccessEnabled {
    // Read the shared Cocoa preference each time, including volatile domains.
    // Bit 1 selects all controls; changing it needs neither app restart nor KVO.
    return ([NSUserDefaults.standardUserDefaults integerForKey:@"AppleKeyboardUIMode"] & 2) != 0;
}
- (void)updateWindows {
    for (NSWindow *w in self.orderedWindows)
        [w update];
}
- (void)mineScheduleDisplay {
    @synchronized(self) {
        if (_displayScheduled)
            return;
        _displayScheduled = YES;
    }
    [NSRunLoop.mainRunLoop performInModes:@[ NSRunLoopCommonModes ]
                                    block:^{
                                      @synchronized(self) {
                                          _displayScheduled = NO;
                                      }
                                      [self updateWindows];
                                    }];
}
- (void)mineAttachDisplay {
    if (_displayAttached)
        return;
    int fd = mine_window_display_fd();
    if (fd < 0)
        return;
    [NSRunLoop.mainRunLoop mineWatchDisplayFD:fd
                                      perform:^{
                                        [self mineReadDisplay];
                                      }];
    _displayAttached = YES;
}
static BOOL scrollDeltaMatches(double previous, double next) {
    return (previous > 0 && next > 0) || (previous < 0 && next < 0) ||
           (previous == 0 && next == 0);
}
static BOOL canCoalesceScroll(const struct mine_window_event *previous,
                             const struct mine_window_event *next) {
    const uint32_t phases = MINE_SCROLL_PHASE_MASK | MINE_SCROLL_MOMENTUM_MASK;
    const uint32_t moving = mine_scroll_flags_phase(MINE_NSEVENT_PHASE_MOVED) |
                            mine_scroll_flags_momentum(MINE_NSEVENT_PHASE_MOVED);
    return previous->flags == next->flags && !(next->flags & phases & ~moving) &&
           previous->x == next->x && previous->y == next->y &&
           next->time - previous->time <= .125 &&
           scrollDeltaMatches(previous->dx, next->dx) && scrollDeltaMatches(previous->dy, next->dy);
}
- (void)mineReadDisplay {
    ++_displayReadSeq;
    if (mine_window_read() < 0) {
        [NSRunLoop.mainRunLoop mineWatchDisplayFD:-1 perform:nil];
        _displayAttached = NO;
        mineRaise(NSInternalInconsistencyException, @"Lost connection to the Wayland compositor");
    }
    struct mine_window_event input, pointerEvent = {0};
    BOOL changedFocus = NO,menuFocus=NO;
    NSWindow *focused = self.keyWindow;
    mine_appkit_keyboard_observer observer = __atomic_load_n(&keyboardObserver, __ATOMIC_ACQUIRE);
    BOOL coalescePointer = NSEvent.isMouseCoalescingEnabled;
    while (mine_window_next(&input) > 0) {
        if (input.kind==MINE_WIN_FOCUS)
            mineAppKitSetModifierFlags(input.pressed ? input.modifiers : 0);
        else if (input.kind==MINE_WIN_KEY || input.kind==MINE_WIN_MODIFIERS ||
                 input.kind==MINE_WIN_BUTTON || input.kind==MINE_WIN_SCROLL || input.kind==MINE_WIN_MOTION)
            mineAppKitSetModifierFlags(input.modifiers);
        // Combine compatible pointer events already read from Wayland before
        // dispatch. Position changes and phase boundaries separate wheel events.
        BOOL canDefer = coalescePointer && (input.kind == MINE_WIN_MOTION || input.kind == MINE_WIN_SCROLL);
        if (pointerEvent.kind) {
            if (canDefer && pointerEvent.kind == input.kind && pointerEvent.window == input.window &&
                pointerEvent.serial == input.serial && pointerEvent.modifiers == input.modifiers &&
                (input.kind == MINE_WIN_MOTION || canCoalesceScroll(&pointerEvent, &input))) {
                input.dx += pointerEvent.dx;
                input.dy += pointerEvent.dy;
            } else {
                [[self windowWithWindowNumber:pointerEvent.window] mineReceiveHostEvent:&pointerEvent];
                pointerEvent.kind = 0;
            }
        }
        if (canDefer) {
            pointerEvent = input;
            continue;
        }
        NSWindow *window = [self windowWithWindowNumber:input.window];
        BOOL menuOwned=input.kind==MINE_WIN_FOCUS&&mineMenuTracksFocus(window);
        if (window && input.kind == MINE_WIN_FOCUS) {
            changedFocus = YES;menuFocus|=menuOwned;
            NSWindow *logical=mineMenuFocusOwner(window);
            if (input.pressed)focused=logical;
            else if(focused==logical)focused=nil;
        }
        if (observer && window && input.kind == MINE_WIN_KEY)
            observer(&input);
        if (!window && input.window == 0 &&
            (input.kind == MINE_WIN_KEY || input.kind == MINE_WIN_MODIFIERS)) {
            // A key queued for a locally closed surface still belongs to this
            // application. Main-menu equivalents can run with no window;
            // ordinary keys have no responder target until focus returns.
            NSEvent *event = [NSEvent keyEventWithType:
                input.kind == MINE_WIN_MODIFIERS ? NSEventTypeFlagsChanged :
                input.pressed ? NSEventTypeKeyDown : NSEventTypeKeyUp
                location:NSZeroPoint modifierFlags:input.modifiers timestamp:input.time
                windowNumber:0 context:nil
                characters:[NSString stringWithUTF8String:input.characters]
                charactersIgnoringModifiers:[NSString stringWithUTF8String:input.plain]
                isARepeat:NO keyCode:input.code];
            [self postEvent:event atStart:NO];
        } else if(!menuOwned)[window mineReceiveHostEvent:&input];
    }
    if (pointerEvent.kind)
        [[self windowWithWindowNumber:pointerEvent.window] mineReceiveHostEvent:&pointerEvent];
    // Keyboard leave/enter between this application's windows is one focus
    // transfer. Apply deactivation after the complete host event batch.
    if (changedFocus) {
        if(menuFocus){if(focused)[focused makeKeyWindow];else[self mineSetKey:nil];}
        [self mineSetActive:focused != nil];
        if (observer && !focused)
            observer(NULL);
    }
}
- (void)dealloc {
    [_mainMenu release];
    [_servicesMenu release];
    [_servicesProvider release];
    [_helpMenu release];
    [_applicationIconImage release];
    [_dockTile release];
    [_userInterfaceItemSearchHandlers release];
    [_windowsMenu release];[_windowItems release];
    [_current release];
    [_pending release];
    [_windows release];
    [_windowsByNumber release];
    [super dealloc];
}
@end
/* Carbon applications call this to load Cocoa before creating windows. Mine
 * has no separate Carbon bootstrap, so materialize the shared application and
 * report success; repeated calls stay idempotent like the native interface. */
BOOL NSApplicationLoad(void) {
    @autoreleasepool {
        (void)[NSApplication sharedApplication];
    }
    return YES;
}
int NSApplicationMain(int argc, const char *argv[]) {
    @autoreleasepool {
        @try {
            NSBundle *bundle = NSBundle.mainBundle;
            NSDictionary *info = bundle.infoDictionary;
            NSString *principalName = info[@"NSPrincipalClass"];
            Class principal = principalName.length ? NSClassFromString(principalName) : NSApplication.class;
            Class ancestor = principal;
            while (ancestor && ancestor != NSApplication.class) ancestor = class_getSuperclass(ancestor);
            if (!ancestor) mineRaise(NSInternalInconsistencyException, @"Application principal class must inherit from NSApplication");
            NSApplication *app = [principal sharedApplication];
            NSString *nib = info[@"NSMainNibFile"];
            NSArray *objects = nil;
            NSStoryboard *storyboard = NSStoryboard.mainStoryboard;
            if (storyboard) {
                if (![storyboard mineLoadMainMenuForApplication:app topLevelObjects:&objects])
                    mineRaise(NSInternalInconsistencyException, @"Could not load the storyboard main menu");
                id controller = [storyboard instantiateInitialController];
                if (controller) {
                    objects = [(objects ?: @[]) arrayByAddingObject:controller];
                    if ([controller isKindOfClass:NSWindowController.class])
                        [(NSWindowController *)controller showWindow:nil];
                }
            } else if (nib.length && ![bundle loadNibNamed:nib owner:app topLevelObjects:&objects]) {
                mineRaise(NSInternalInconsistencyException, [NSString stringWithFormat:@"Could not load the application nib %@", nib]);
            }
            // The main nib commonly owns the application's weak delegate.
            [objects retain];
            @try { [app run]; }
            @finally { [objects release]; }
        } @catch (NSException *exception) {
            fprintf(stderr, "mine: exception leaving application run: %s: %s\n",
                    exception.name.UTF8String, exception.reason.UTF8String);
            fflush(stderr);
            @throw;
        }
    }
    return 0;
}
