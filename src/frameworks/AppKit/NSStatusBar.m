/* SPDX-License-Identifier: MIT */
#import "AppKitPrivate.h"
#import "../Foundation/MineRunLoop.h"
@interface NSApplication (MineStatusTracking)
- (BOOL)mineBatchStoppedInMode:(NSString *)mode;
- (void)mineDispatchEventBatch:(NSEvent *)event mode:(NSString *)mode;
@end
#import <mine/status_abi.h>
#import <mine/window_abi.h>
#import <objc/runtime.h>
#include <errno.h>
#include <math.h>
#include <sys/param.h>
#include <string.h>
#include <stdio.h>
#include <sys/socket.h>
#include <unistd.h>

@class MineStatusReader, MineStatusViewPopup;

@implementation NSStatusBarButton
@end
@interface NSStatusItem ()
- (instancetype)mineInitForBar:(NSStatusBar *)bar length:(CGFloat)length;
- (void)mineDetach;
- (void)mineReceive:(int64_t)command token:(NSString *)token fromReader:(MineStatusReader *)reader;
- (void)mineDisconnected:(MineStatusReader *)reader;
- (void)mineReceiveViewEvent:(NSData *)event token:(NSString *)token fromReader:(MineStatusReader *)reader;
- (void)mineCloseViewPopup:(MineStatusViewPopup *)popup;
- (BOOL)mineOpenViewItem:(NSMenuItem *)item orderFront:(BOOL)show;
- (NSWindow *)mineViewPopupWindow;
@end

/* A duplicate is independent of Peer ownership. Removing an item shuts down
 * the socket and wakes this thread; queued callbacks carry a reader identity
 * so an old connection cannot affect a newly visible item. */
@interface MineStatusReader : NSObject {
  @public
    __weak NSStatusItem *item;
    int fd;
}
- (void)readEvents:(id)unused;
@end
@implementation MineStatusReader
- (void)readEvents:(id)unused {
    NSRunLoop *main = NSRunLoop.mainRunLoop;
    for (;;) {
        struct mine_status_event_packet header;
        ssize_t n;
        do { n = recv(fd, &header, sizeof(header), MSG_PEEK); } while (n < 0 && errno == EINTR);
        if (n != sizeof(header) || header.length < sizeof(header) ||
            header.length > MINE_STATUS_EVENT_MAX_BYTES ||
            (header.action==MINE_STATUS_EVENT_VIEW_INPUT
              ? header.length<sizeof(header)+sizeof(struct mine_window_event) || header.token_length!=header.length-sizeof(header)-sizeof(struct mine_window_event)
              : header.token_length!=header.length-sizeof(header))) break;
        @autoreleasepool {
            NSMutableData *packet=[NSMutableData dataWithLength:header.length];
            do { n = read(fd, packet.mutableBytes, packet.length); } while (n < 0 && errno == EINTR);
            if (n != header.length) break;
            if(header.action==MINE_STATUS_EVENT_VIEW_INPUT) {
                NSString *token=[[[NSString alloc]initWithBytes:(const char *)packet.bytes+sizeof(header) length:header.token_length encoding:NSUTF8StringEncoding]autorelease];if(!token)break;
                NSData *event=[NSData dataWithBytes:(const char *)packet.bytes+sizeof(header)+header.token_length length:sizeof(struct mine_window_event)];
                [main performInModes:@[NSRunLoopCommonModes] block:^{ [item mineReceiveViewEvent:event token:token fromReader:self]; }];
                continue;
            }
            NSString *token=[[[NSString alloc] initWithBytes:(const char *)packet.bytes+sizeof(header)
                                                    length:header.token_length
                                                  encoding:NSUTF8StringEncoding] autorelease];
            if (!token) break;
            [main performInModes:@[NSRunLoopCommonModes] block:^{
                [item mineReceive:header.action token:token fromReader:self];
            }];
        }
    }
    close(fd);
    fd = -1;
    [main performInModes:@[NSRunLoopCommonModes] block:^{
        [item mineDisconnected:self];
    }];
}
@end
@implementation NSStatusBar {
    NSMutableArray *_items;
}
+ (NSStatusBar *)systemStatusBar {
    static NSStatusBar *bar;
    @synchronized(NSStatusBar.class) { if(!bar) bar=[self new]; }
    return bar;
}
- (instancetype)init {
    if((self=[super init])) _items=[NSMutableArray new];
    return self;
}
- (CGFloat)thickness { return 22; }
- (NSStatusItem *)statusItemWithLength:(CGFloat)length {
    NSStatusItem *item=[[[NSStatusItem alloc] mineInitForBar:self length:length] autorelease];
    [_items addObject:item];
    return item;
}
- (void)removeStatusItem:(NSStatusItem *)item {
    if(item.statusBar==self) {
        [item mineDetach];
        [_items removeObjectIdenticalTo:item];
    }
}
- (void)dealloc {
    for(NSStatusItem *item in _items) [item mineDetach];
    [_items release]; [super dealloc];
}
@end

static NSNumber *actionID(NSMenuItem *item){
    static char key;
    static int64_t next=0;
    NSNumber *value=objc_getAssociatedObject(item,&key);
    if(!value) {
        value=@(__atomic_add_fetch(&next,1,__ATOMIC_RELAXED));
        objc_setAssociatedObject(item,&key,value,OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
    return value;
}
static NSArray *menuRows(NSMenu *menu,NSMutableDictionary *actions,NSDictionary *views) {
    NSMutableArray *rows=[NSMutableArray array];
    for(NSMenuItem *item in menu.itemArray) {
        if(item.hidden) continue;
        if(item.separatorItem){[rows addObject:@{@"separator":@YES}];continue;}
        NSNumber *key=actionID(item);
        NSMutableDictionary *row=[NSMutableDictionary dictionaryWithDictionary:@{
            @"id":key,@"title":item.title ?: @"",@"enabled":@(item.enabled),@"state":@(item.state),
            @"showsStateColumn":@(menu.showsStateColumn),
            @"key":item.keyEquivalent ?: @"",@"keyModifiers":@(item.keyEquivalentModifierMask)}];
        if([item.view isKindOfClass:NSView.class]) {
            NSDictionary *view=views[key];
            if(!view) {NSSize size=[item.view frame].size;view=@{@"width":@(MAX(1,ceil(size.width))),@"height":@(MAX(1,ceil(size.height))),@"scale":@2,@"pixels":@""};}
            row[@"view"]=view;
        }
        if(item.submenu) row[@"children"]=menuRows(item.submenu,actions,views);
        else actions[key]=item;
        [rows addObject:row];
    }
    return rows;
}
static NSString *iconPixels(NSImage *image,int side) {
    if(!image) return @"";
    uint32_t *pixels=calloc(side*side,sizeof(*pixels));
    if(!pixels) return @"";
    NSGraphicsContext *ctx=[NSGraphicsContext mineContextWithPixels:pixels width:side height:side];
    NSSize size=image.size;
    if(size.width<=0 || size.height<=0) return @"";
    CGFloat x=side/size.width, y=side/size.height, scale=x<y?x:y;
    CGFloat w=size.width*scale,h=size.height*scale;
    [NSGraphicsContext saveGraphicsState];
    @try {
        [NSGraphicsContext setCurrentContext:ctx];
        [image drawInRect:NSMakeRect((side-w)/2,(side-h)/2,w,h)];
    } @finally { [NSGraphicsContext restoreGraphicsState]; }
    return [[NSData dataWithBytes:pixels length:side*side*4] base64EncodedStringWithOptions:0];
}

@interface MineStatusViewPanel : NSPanel
@property(assign) MineStatusViewPopup *popup;
@end
@interface MineStatusViewPopup : NSObject <NSWindowDelegate>
@property(readonly) NSMenuItem *item;
@property(readonly) NSView *view;
@property(readonly) NSWindow *window;
- (instancetype)initWithOwner:(NSStatusItem *)owner item:(NSMenuItem *)item title:(NSString *)title;
- (void)show;
- (void)close;
- (void)cancel;
- (BOOL)belongsToMenu:(NSMenu *)menu;
@end
@implementation MineStatusViewPanel
- (BOOL)canBecomeMainWindow { return NO; }
- (void)keyDown:(NSEvent *)event {
    if(event.type==NSEventTypeKeyDown && event.keyCode==53){[_popup cancel];return;}
    [super keyDown:event];
}
- (void)cancelOperation:(id)sender { [_popup cancel]; }
@end
@implementation MineStatusViewPopup {
    __weak NSStatusItem *_owner;
    NSMenuItem *_item;
    NSView *_view,*_oldParent,*_rootReplacement;
    NSWindow *_window,*_oldRoot;
    NSUInteger _oldIndex;
    NSRect _oldFrame,_oldBounds;
    BOOL _closed;
}
@synthesize item=_item,view=_view,window=_window;
- (instancetype)initWithOwner:(NSStatusItem *)owner item:(NSMenuItem *)item title:(NSString *)title {
    if((self=[super init])) {
        _owner=owner;_item=[item retain];_view=[item.view retain];
        _oldFrame=_view.frame;_oldBounds=_view.bounds;
        NSWindow *window = _view.window;
        if (window.contentView == _view) {
            _oldRoot = [window retain];
        } else {
            _oldParent = [_view.superview retain];
            _oldIndex = [_oldParent.subviews indexOfObjectIdenticalTo:_view];
        }
        @try {
            _window=[[MineStatusViewPanel alloc] initWithContentRect:NSMakeRect(0,0,NSWidth(_oldFrame),NSHeight(_oldFrame))
                styleMask:NSWindowStyleMaskTitled|NSWindowStyleMaskClosable backing:NSBackingStoreBuffered defer:YES];
            _window.releasedWhenClosed=NO;_window.excludedFromWindowsMenu=YES;_window.restorable=NO;
            _window.title=title ?: @"";_window.delegate=self;((MineStatusViewPanel *)_window).popup=self;
            NSView *root=[[[NSView alloc] initWithFrame:(NSRect){NSZeroPoint,_oldFrame.size}] autorelease];
            _window.contentView=root;
            [root addSubview:_view];_view.frame=(NSRect){NSZeroPoint,_oldFrame.size};
            if(_oldRoot)_rootReplacement=[_oldRoot.contentView retain];
            [NSNotificationCenter.defaultCenter addObserver:self selector:@selector(windowResigned:)
                name:NSWindowDidResignKeyNotification object:_window];
        } @catch(id error) { [self release];@throw; }
    }
    return self;
}
- (BOOL)belongsToMenu:(NSMenu *)menu {
    NSMenu *root=_item.menu;while(root.supermenu)root=root.supermenu;
    return !_closed && root && root==menu && _item.view==_view && !_item.hidden;
}
- (void)show {
    [[self retain] autorelease];
    [_window makeKeyAndOrderFront:self];
    mine_window_activate(_window.windowNumber);
}
- (void)cancel { [[self retain] autorelease];[_owner mineCloseViewPopup:self]; }
- (BOOL)windowShouldClose:(NSWindow *)window { [self cancel];return NO; }
- (void)windowWillClose:(NSNotification *)note { [self cancel]; }
- (void)windowResigned:(NSNotification *)note { [self cancel]; }
- (void)close {
    if(_closed)return;_closed=YES;
    [NSNotificationCenter.defaultCenter removeObserver:self name:NSWindowDidResignKeyNotification object:_window];
    _window.delegate=nil;
    NSView *root=_window.contentView;((MineStatusViewPanel *)_window).popup=nil;
    // Do not undo an application-initiated reparent while the popup was open.
    BOOL owned=_view.superview==root;
    if(owned)[_view removeFromSuperview];
    [_window close];
    if(owned) {
        _view.frame=_oldFrame;_view.bounds=_oldBounds;
        if(_oldParent) {
            NSArray *siblings=_oldParent.subviews;
            if(_oldIndex<siblings.count)[_oldParent addSubview:_view positioned:NSWindowBelow relativeTo:siblings[_oldIndex]];
            else [_oldParent addSubview:_view];
        } else if(_oldRoot && _oldRoot.contentView==_rootReplacement) {
            _oldRoot.contentView=_view;_view.frame=_oldFrame;_view.bounds=_oldBounds;
        }
    }
}
- (void)dealloc {
    [self close];[_window release];[_rootReplacement release];[_oldRoot release];
    [_oldParent release];[_view release];[_item release];[super dealloc];
}
@end


/* The helper owns the visual menu surface. These offscreen windows keep the
 * application's exact NSViews, responder chain and target/actions in guest
 * AppKit. No host widget replaces an application control. */
@interface MineStatusCustomRow : MineStatusViewPopup
- (NSDictionary *)snapshot;
- (void)receiveInput:(const struct mine_window_event *)input;
@end
@implementation MineStatusCustomRow { NSDictionary *_snapshot; }
- (NSDictionary *)snapshot {
    NSView *view=self.view;
    [view layoutSubtreeIfNeeded];
    if(_snapshot && !self.window.viewsNeedDisplay)return _snapshot;
    NSUInteger w=(NSUInteger)ceil(NSWidth(view.frame)),h=(NSUInteger)ceil(NSHeight(view.frame)),scale=2;
    if(!w||!h||w>4096||h>4096)return nil;
    // Mine bitmap contexts own their pixel allocation. NSData borrows it
    // only until synchronous base64 serialization completes below.
    uint32_t *pixels=calloc(w*h*scale*scale,sizeof(*pixels));if(!pixels)return nil;
    uint32_t background=self.window.backgroundColor.minePixel;
    for(NSUInteger i=0;i<w*h*scale*scale;i++)pixels[i]=background;
    NSGraphicsContext *ctx=[NSGraphicsContext mineContextWithPixels:pixels width:w*scale height:h*scale backingScale:scale];
    NSData *data=[NSData dataWithBytesNoCopy:pixels length:w*h*scale*scale*4 freeWhenDone:NO];
    self.window.viewsNeedDisplay=NO;
    [NSGraphicsContext saveGraphicsState];
    @try {
        [NSGraphicsContext setCurrentContext:ctx];
        [view mineDrawTreeInContext:ctx];
    } @catch(id error) { self.window.viewsNeedDisplay=YES;@throw; }
    @finally { [NSGraphicsContext restoreGraphicsState]; }
    NSDictionary *snapshot=@{@"width":@(w),@"height":@(h),@"scale":@(scale),@"pixels":[data base64EncodedStringWithOptions:0]};
    [snapshot retain];[_snapshot release];_snapshot=snapshot;
    return _snapshot;
}
- (void)dealloc { [_snapshot release];[super dealloc]; }
- (void)receiveInput:(const struct mine_window_event *)input {
    if(input->kind==MINE_WIN_RESIZE) {
        if(input->width>0&&input->width<=4096&&input->height>0&&input->height<=4096) {
            [self.window setContentSize:NSMakeSize(input->width,input->height)];
        }
        return;
    }
    NSView *view=self.view;NSRect b=view.bounds;
    NSPoint local=NSMakePoint(NSMinX(b)+input->x*NSWidth(b)/MAX(1,NSWidth(view.frame)),
        view.isFlipped?NSMinY(b)+input->y*NSHeight(b)/MAX(1,NSHeight(view.frame)):NSMaxY(b)-input->y*NSHeight(b)/MAX(1,NSHeight(view.frame)));
    NSPoint point=[view convertPoint:local toView:nil];NSEvent *event=nil;
    if(input->kind==MINE_WIN_BUTTON||input->kind==MINE_WIN_MOTION) {
        static const NSUInteger downs[]={NSEventTypeLeftMouseDown,NSEventTypeRightMouseDown,NSEventTypeOtherMouseDown};
        static const NSUInteger ups[]={NSEventTypeLeftMouseUp,NSEventTypeRightMouseUp,NSEventTypeOtherMouseUp};
        static const NSUInteger drags[]={NSEventTypeLeftMouseDragged,NSEventTypeRightMouseDragged,NSEventTypeOtherMouseDragged};
        unsigned button=MIN(input->code,2u);
        NSUInteger type=input->kind==MINE_WIN_BUTTON?(input->pressed?downs[button]:ups[button]):input->pressed?drags[button]:NSEventTypeMouseMoved;
        event=[NSEvent mouseEventWithType:type location:point modifierFlags:input->modifiers timestamp:input->time
            windowNumber:self.window.windowNumber context:nil eventNumber:0 clickCount:1 pressure:input->pressed?1:0];
        [event mineSetButton:button deltaX:0 deltaY:0];
    } else if(input->kind==MINE_WIN_SCROLL) {
        event=[NSEvent mineScrollAt:point flags:input->modifiers time:input->time window:self.window.windowNumber deltaX:input->dx deltaY:input->dy scrollFlags:input->flags];
    }
    // NSApplication enforces modal/sheet input rules and NSWindow provides
    // ordinary pointer capture, firstResponder and control tracking.
    if(event && [NSApp mineAllowsInput:self.window])[NSApp sendEvent:event];
}
@end
static void collectCustomRows(NSMenu *menu,NSStatusItem *owner,NSMutableDictionary *rows) {
    for(NSMenuItem *item in menu.itemArray) {
        if(item.hidden)continue;
        if([item.view isKindOfClass:NSView.class]&&NSWidth([item.view frame])>0&&NSHeight([item.view frame])>0) {
            NSNumber *key=actionID(item);
            MineStatusCustomRow *row=rows[key];
            if(!row || row.view!=item.view) {
                [row close];row=[[[MineStatusCustomRow alloc]initWithOwner:owner item:item title:@""]autorelease];rows[key]=row;
            }
        }
        if(item.submenu)collectCustomRows(item.submenu,owner,rows);
    }
}

@implementation NSStatusItem {
    __weak NSStatusBar *_bar;
    NSTimer *_timer;
    void *_peer;
    MineStatusReader *_reader;
    NSDictionary *_last, *_actions;
    NSImage *_drawnImage;
    NSString *_icon;
    MineStatusViewPopup *_viewPopup;
    NSMutableDictionary *_customRows;
    BOOL _customTracking,_customDisplayScheduled,_customTrackingCustom;
    NSUInteger _customTrackingGeneration;
    NSMenu *_customTrackingMenu;
}
@synthesize statusBar=_bar;
- (instancetype)mineInitForBar:(NSStatusBar *)bar length:(CGFloat)length {
    if((self=[super init])) {
        _bar=bar;_length=length;_visible=YES;
        _button=[[NSStatusBarButton alloc] initWithFrame:NSMakeRect(0,0,bar.thickness,bar.thickness)];
        _button.title=@"";
        [self mineStartTimer];
    }
    return self;
}

- (NSWindow *)mineViewPopupWindow { return _viewPopup.window; }
- (void)mineCloseViewPopup:(MineStatusViewPopup *)popup {
    if(popup!=_viewPopup)return;
    MineStatusViewPopup *closing=_viewPopup;_viewPopup=nil;
    [closing close];[closing release];
}
- (BOOL)mineOpenViewItem:(NSMenuItem *)item orderFront:(BOOL)show {
    NSMenu *root=item.menu;while(root.supermenu)root=root.supermenu;
    NSView *view=item.view;
    if(!_bar || !_visible || !self.enabled || !item.enabled || item.hidden || root!=_menu ||
       ![view isKindOfClass:NSView.class] || !isfinite(NSWidth(view.frame)) || !isfinite(NSHeight(view.frame)) ||
       NSWidth(view.frame)<=0 || NSHeight(view.frame)<=0)return NO;
    if(_viewPopup.item==item){[self mineCloseViewPopup:_viewPopup];return YES;}
    [self mineCloseViewPopup:_viewPopup];
    NSString *title=_menu.title.length ? _menu.title : self.title;
    if(!title.length)title=NSProcessInfo.processInfo.processName;
    _viewPopup=[[MineStatusViewPopup alloc] initWithOwner:self item:item title:title];
    if(show)[_viewPopup show];return _viewPopup!=nil;
}

- (void)mineStartTimer {
    if(_timer || !_bar || !_visible) return;
    _timer=[[NSTimer timerWithTimeInterval:.2 target:self selector:@selector(mineTick:) userInfo:nil repeats:YES] retain];
    [NSRunLoop.mainRunLoop addTimer:_timer forMode:NSRunLoopCommonModes];
}
- (void)mineStop {
    [self mineCloseCustomRows];
    [self mineCloseViewPopup:_viewPopup];
    [_timer invalidate];[_timer release];_timer=nil;
    if(_peer){mine_status_close(_peer);_peer=NULL;}
    [_reader release];_reader=nil;
    [_last release];_last=nil;[_actions release];_actions=nil;
}
- (void)mineDetach { [self mineStop]; _bar=nil; _visible=NO; }
- (NSString *)mineDefaultsKey { return [@"org.mine.AppKit.status.visible." stringByAppendingString:_autosaveName]; }
- (void)setAutosaveName:(NSString *)name {
    NSString *copy=[name copy];[_autosaveName release];_autosaveName=copy;
    if(_autosaveName.length){
        NSNumber *saved=[NSUserDefaults.standardUserDefaults objectForKey:[self mineDefaultsKey]];
        if(saved) self.visible=saved.boolValue;
    }
}
- (void)setVisible:(BOOL)visible {
    if(!_bar || _visible==visible) return;
    _visible=visible;
    if(visible) [self mineStartTimer]; else [self mineStop];
    if(_autosaveName.length) [NSUserDefaults.standardUserDefaults setBool:visible forKey:[self mineDefaultsKey]];
}
- (NSImage *)image {return _button.image;}
- (void)setImage:(NSImage *)image { _button.image=image; [_drawnImage release]; _drawnImage=nil; }
- (NSString *)title {return _button.title;}
- (void)setTitle:(NSString *)title {_button.title=title;}
- (BOOL)isEnabled {return _button.enabled;}
- (void)setEnabled:(BOOL)enabled {_button.enabled=enabled;}
- (id)target {return _button.target;}
- (void)setTarget:(id)target {_button.target=target;}
- (SEL)action {return _button.action;}
- (void)setAction:(SEL)action {_button.action=action;}
- (void)setMenu:(NSMenu *)menu {
    [self mineCloseCustomRows];
    [self mineCloseViewPopup:_viewPopup];
    [menu retain];[_menu release];_menu=menu;[_menu update];
}
- (void)mineCloseCustomRows {
    BOOL tracking=_customTracking;_customTracking=NO;_customTrackingCustom=NO;++_customTrackingGeneration;
    NSMenu *menu=_customTrackingMenu;_customTrackingMenu=nil;
    [NSRunLoop.mainRunLoop mineWake];
    NSDictionary *rows=[_customRows autorelease];_customRows=nil;
    @try {
        for(MineStatusCustomRow *row in rows.allValues)[row close];
        if(tracking)[menu mineDidClose];
    } @finally { [menu release]; }
}
- (void)mineReceiveViewEvent:(NSData *)data token:(NSString *)token fromReader:(MineStatusReader *)reader {
    if(reader!=_reader||!_peer||!_visible||!self.enabled||!_customTracking||data.length!=sizeof(struct mine_window_event))return;
    struct mine_window_event event;memcpy(&event,data.bytes,sizeof(event));
    if(!memchr(event.characters,0,sizeof(event.characters))||!memchr(event.plain,0,sizeof(event.plain)))return;
    MineStatusCustomRow *row=_customRows[@(event.window)];
    if(!row || ![row belongsToMenu:_menu] || !row.item.enabled)return;
    if(getenv("MINE_TRACE_STATUS_CUSTOM"))fprintf(stderr,"mine: guest status dispatch row=%lld kind=%u xy=%g,%g\n",(long long)event.window,event.kind,event.x,event.y);
    mine_window_set_activation_token(token.length?token.UTF8String:NULL);
    @try { [row receiveInput:&event]; }
    @finally { mine_window_set_activation_token(NULL); }
    // Flush after this input batch, rather than rasterizing/base64-encoding
    // between mouse motion, press and release from the same socket burst.
    if(!_customDisplayScheduled) {
        _customDisplayScheduled=YES;
        [NSRunLoop.mainRunLoop performInModes:@[NSRunLoopCommonModes] block:^{
            _customDisplayScheduled=NO;if(reader==_reader)[self mineTick:nil];
        }];
    }
}
- (void)mineTick:(NSTimer *)sender {
    if(_viewPopup && ![_viewPopup belongsToMenu:_menu])[self mineCloseViewPopup:_viewPopup];
    if(!_bar || !_visible) return;
    if(!_peer) {
        _peer=mine_status_open();
        if(!_peer) return;
        int fd=mine_status_event_fd(_peer);
        if(fd<0){[self mineStop];return;}
        _reader=[MineStatusReader new];_reader->item=self;_reader->fd=fd;
        [NSThread detachNewThreadSelector:@selector(readEvents:) toTarget:_reader withObject:nil];
    }
    const int side=44;
    NSImage *image=self.image;
    if(_drawnImage!=image || !_icon) {
        NSString *icon=[iconPixels(image,side) copy];
        [image retain];[_drawnImage release];_drawnImage=image;
        [_icon release];_icon=icon;
    }
    NSMutableDictionary *views=[NSMutableDictionary dictionary];
    if(_customTracking) {
        collectCustomRows(_menu,self,_customRows);
        for(NSNumber *key in [[_customRows.allKeys copy]autorelease]) {
            MineStatusCustomRow *row=_customRows[key];
            if(![row belongsToMenu:_menu]){[row close];[_customRows removeObjectForKey:key];continue;}
            NSDictionary *snapshot=[row snapshot];if(snapshot)views[key]=snapshot;
        }
    }
    NSMutableDictionary *actions=[NSMutableDictionary dictionary];
    NSString *name=self.title.length ? self.title : NSProcessInfo.processInfo.processName;
    NSDictionary *next=@{@"title":name ?: @"", @"tip":_toolTip ?: name ?: @"",
        @"enabled":@(self.enabled), @"hasMenu":@((BOOL)(_menu!=nil)), @"icon":_icon ?: @"",
        @"side":@(side), @"template":@(image.isTemplate), @"menu":menuRows(_menu,actions,views)};
    if([next isEqual:_last]) return;
    NSData *json=[NSJSONSerialization dataWithJSONObject:next options:0 error:NULL];
    int sent=json ? mine_status_update(_peer,json.bytes,json.length) : 0;
    if(sent>0) {
        [_last release];_last=[next copy];[_actions release];_actions=[actions copy];
    } else if(sent<0) [self mineStop];
}
- (void)mineTrackCustomRows:(MineStatusReader *)reader generation:(NSUInteger)generation {
    [self retain];[reader retain];NSRunLoop *loop=NSRunLoop.mainRunLoop;
    @try {
        while(_customTracking && _customTrackingGeneration==generation && reader==_reader &&
              _peer && _bar && _visible && _menu==_customTrackingMenu) {
            @autoreleasepool {
                if([NSApp mineBatchStoppedInMode:NSEventTrackingRunLoopMode])break;
                NSUInteger wake=[loop mineWakeGeneration];
                NSEvent *event=[NSApp nextEventMatchingMask:NSEventMaskAny untilDate:NSDate.distantPast
                    inMode:NSEventTrackingRunLoopMode dequeue:YES];
                if(event) {
                    // Dispatch inside an actual driver frame, so ordinary
                    // Wayland responders observe the active tracking mode.
                    // Common scheduling also preserves this already-dequeued
                    // event if a close callback wins the race and ends tracking.
                    [loop performInModes:@[NSRunLoopCommonModes] block:^{
                        [NSApp mineDispatchEventBatch:event mode:loop.currentMode];
                        [NSApp updateWindows];
                    }];
                    wake=[loop mineWakeGeneration];
                }
                if(!_customTracking || _customTrackingGeneration!=generation || reader!=_reader)break;
                // Same blocking, generation-aware driver as NSApplication's
                // event wait. Common reader callbacks and queued Wayland input
                // wake this frame; no timer polling or fabricated mode value.
                [loop mineWaitInMode:NSEventTrackingRunLoopMode beforeDate:NSDate.distantFuture afterGeneration:wake];
            }
        }
    } @finally {
        if(_customTracking && _customTrackingGeneration==generation)[self mineCloseCustomRows];
        [reader release];[self release];
    }
}
- (void)mineReceive:(int64_t)command token:(NSString *)token fromReader:(MineStatusReader *)reader {
    if(reader!=_reader || !_peer || !_visible) return;
    [[self retain] autorelease];BOOL trackCustom=NO;NSUInteger generation=0;
    mine_window_set_activation_token(token.length ? token.UTF8String : NULL);
    @try {
        if(command==-1) {
            if(!_customTracking || !_customTrackingCustom) {
                NSMenu *menu=[_menu retain];
                @try {
                    [menu minePrepareForTracking];[menu update];
                    if(reader==_reader && _peer && _bar && _visible && menu==_menu) {
                        // Plain AboutToShow can repeat during prefetch; keep
                        // its existing update/will-open callback behavior.
                        [_customTrackingMenu release];_customTrackingMenu=[menu retain];
                        _customTracking=YES;_customTrackingCustom=NO;generation=++_customTrackingGeneration;
                        [menu mineWillOpen];
                        if(_customTracking && _customTrackingGeneration==generation && reader==_reader && menu==_menu) {
                            if(!_customRows)_customRows=[NSMutableDictionary new];
                            collectCustomRows(menu,self,_customRows);trackCustom=_customRows.count>0;
                            _customTrackingCustom=trackCustom;
                        }
                    }
                } @finally { [menu release]; }
            }
        } else if(command==-2) [self mineCloseCustomRows];
        else if(self.enabled && command==0 && !_menu)
            [NSApp sendAction:self.action to:self.target from:_button];
        else if(self.enabled && command>0){
            NSMenuItem *item=_actions[@(command)];
            NSMenu *owner=item.menu;
            NSMenu *root=owner;
            while(root.supermenu)root=root.supermenu;
            if(owner && root==_menu && !item.hidden) {
                // Custom-view mouse events arrive through the view channel.
                // An activated menu item (including its key equivalent) uses
                // its original menu target/action, never a separate panel.
                [owner performActionForItemAtIndex:[owner indexOfItem:item]];
            }
        }
    } @finally {
        // Tokens authorize one user action, not an unrelated later callback.
        mine_window_set_activation_token(NULL);
    }
    // Menu delegates/actions can change the snapshot or remove this item.
    if(reader==_reader) [self mineTick:nil];
    // Plain DBusMenu AboutToShow can be a prefetch, not actual tracking.
    // Only the item-owned custom popup has the matching close lifecycle.
    if(trackCustom && reader==_reader && _customTrackingGeneration==generation)
        [self mineTrackCustomRows:reader generation:generation];
}
- (void)mineDisconnected:(MineStatusReader *)reader {
    if(reader==_reader) [self mineStop];
}
- (void)dealloc {
    [self mineStop];[_drawnImage release];[_icon release];
    [_menu release];[_button release];[_toolTip release];[_autosaveName release];[super dealloc];
}
@end
