/* SPDX-License-Identifier: MIT -- real owned panel, content lifecycle and dismissal. */
#import <AppKit/AppKit.h>
#import <AppKit/NSPopover.h>
#import <AppKit/NSPanel.h>
#import "AppKitPrivate.h"
#include <mine/window_abi.h>
#include <objc/message.h>
#include <math.h>
#include <sys/param.h>
NSNotificationName const NSPopoverWillShowNotification=@"NSPopoverWillShowNotification";
NSNotificationName const NSPopoverDidShowNotification=@"NSPopoverDidShowNotification";
NSNotificationName const NSPopoverWillCloseNotification=@"NSPopoverWillCloseNotification";
NSNotificationName const NSPopoverDidCloseNotification=@"NSPopoverDidCloseNotification";
@interface MinePopoverPanel : NSPanel
@property(nonatomic,assign) NSPopover *popover;
@property(nonatomic,assign) NSWindow *popupParent;
@property(nonatomic) struct mine_window_popup_options popupOptions;
@end
@implementation MinePopoverPanel
- (BOOL)canBecomeKeyWindow{return YES;}
- (BOOL)canBecomeMainWindow{return NO;}
- (void)mineUpdateWindowSizeLimits{}
- (int)mineOpenHostWindow{return mine_window_popup_open(self.windowNumber,self.popupParent.windowNumber,&_popupOptions);}
- (void)mineReceiveHostEvent:(const struct mine_window_event *)event {
    if(event->kind==MINE_WIN_CLOSE){[self.popover close];return;}
    if(event->kind==MINE_WIN_RESIZE && (event->flags&MINE_WINDOW_FLAG_POPUP)) {
        NSRect parent=self.popupParent.frame;
        [self setFrame:NSMakeRect(parent.origin.x+event->x,NSMaxY(parent)-event->y-event->height,event->width,event->height)display:NO];
        [self displayIfNeeded];return;
    }
    [super mineReceiveHostEvent:event];
}
- (void)cancelOperation:(id)sender{[self.popover performClose:sender];}
- (void)keyDown:(NSEvent *)event {
    if([event.charactersIgnoringModifiers isEqual:@"\033"])[self.popover performClose:self];
    else [super keyDown:event];
}
@end
@implementation NSPopover {
    __weak id<NSPopoverDelegate> _delegate;
    NSViewController *_contentViewController;
    NSAppearance *_appearance;
    MinePopoverPanel *_panel;
    __weak NSView *_positioningView;
    __weak NSWindow *_ownerWindow;
    NSSize _contentSize;
    NSRect _positioningRect;
    NSRectEdge _edge;
    NSPopoverBehavior _behavior;
    BOOL _animates,_closing;
}
@synthesize delegate=_delegate,contentViewController=_contentViewController,appearance=_appearance;
@synthesize behavior=_behavior,animates=_animates;
- (instancetype)init {if((self=[super init]))_animates=YES;return self;}
- (NSAppearance *)effectiveAppearance{return _appearance ?: _positioningView.effectiveAppearance ?: [NSAppearance appearanceNamed:NSAppearanceNameAqua];}
- (void)notify:(NSString *)name selector:(SEL)selector {
    NSNotification *note=[NSNotification notificationWithName:name object:self];
    [NSNotificationCenter.defaultCenter postNotification:note];
    id delegate=self.delegate;
    if([delegate respondsToSelector:selector])((void(*)(id,SEL,id))objc_msgSend)(delegate,selector,note);
}
- (NSSize)contentSize {
    if(!NSEqualSizes(_contentSize,NSZeroSize))return _contentSize;
    NSSize preferred = _contentViewController.preferredContentSize;
    return preferred.width > 0 && preferred.height > 0 ? preferred : _contentViewController.view.frame.size;
}
- (void)setContentSize:(NSSize)size {
    if(!isfinite(size.width)||!isfinite(size.height)||size.width<0||size.height<0)
        @throw[NSException exceptionWithName:NSInvalidArgumentException reason:@"Invalid popover content size" userInfo:nil];
    _contentSize=size;if(_panel)[self placePanel];
}
- (void)setContentViewController:(NSViewController *)controller {
    if(controller==_contentViewController)return;
    [controller retain];[_contentViewController release];_contentViewController=controller;
    if(_panel){_panel.contentViewController=controller;[self placePanel];}
}
- (void)setAppearance:(NSAppearance *)appearance {
    [appearance retain];[_appearance release];_appearance=appearance;_panel.appearance=appearance;
}
- (void)setBehavior:(NSPopoverBehavior)behavior {
    if(behavior<0||behavior>NSPopoverBehaviorSemitransient)
        @throw[NSException exceptionWithName:NSInvalidArgumentException reason:@"Invalid popover behavior" userInfo:nil];
    _behavior=behavior;
}
- (BOOL)isShown{return _panel.visible;}
- (BOOL)isDetached{return NO;}
- (NSRect)positioningRect{return _positioningRect;}
- (void)setPositioningRect:(NSRect)rect{_positioningRect=rect;if(_panel)[self placePanel];}
- (void)placePanel {
    if(!_panel||!_positioningView||!_ownerWindow)return;
    NSRect anchor=[_ownerWindow convertRectToScreen:[_positioningView convertRect:_positioningRect toView:nil]];
    NSSize size=self.contentSize;
    NSRect relative=[_positioningView convertRect:_positioningRect toView:nil];
    struct mine_window_popup_options options={0};
    options.anchor_x=floor(NSMinX(relative));options.anchor_y=floor(NSHeight(_ownerWindow.frame)-NSMaxY(relative));
    options.anchor_width=MAX(1,ceil(NSWidth(relative)));options.anchor_height=MAX(1,ceil(NSHeight(relative)));
    options.width=ceil(size.width);options.height=ceil(size.height);
    options.anchor=_edge==NSMaxYEdge?MINE_POPUP_TOP:_edge==NSMinYEdge?MINE_POPUP_BOTTOM:_edge==NSMinXEdge?MINE_POPUP_LEFT:MINE_POPUP_RIGHT;
    options.gravity=options.anchor;
    options.offset_x=_edge==NSMinXEdge?-6:_edge==NSMaxXEdge?6:0;
    options.offset_y=_edge==NSMinYEdge?6:_edge==NSMaxYEdge?-6:0;
    options.constraint_adjustment=MINE_POPUP_SLIDE_X|MINE_POPUP_SLIDE_Y|MINE_POPUP_FLIP_X|MINE_POPUP_FLIP_Y;
    uint32_t serial=NSApp.currentEvent.mineWaylandSerial;
    if(_behavior==NSPopoverBehaviorTransient && serial){options.flags=MINE_POPUP_GRAB;options.serial=serial;}
    // xdg_popup v1 repositions by remapping the same owned panel; there is no
    // synthetic global toplevel position or guessed compositor screen origin.
    BOOL remap=_panel.visible;
    if(remap)[_panel orderOut:self];
    _panel.popupParent=_ownerWindow;_panel.popupOptions=options;
    NSRect frame=NSMakeRect(NSMidX(anchor)-size.width/2,NSMaxY(anchor)+6,size.width,size.height);
    if(_edge==NSMinYEdge)frame.origin.y=NSMinY(anchor)-size.height-6;
    if(_edge==NSMinXEdge||_edge==NSMaxXEdge){frame.origin.y=NSMidY(anchor)-size.height/2;frame.origin.x=_edge==NSMinXEdge?NSMinX(anchor)-size.width-6:NSMaxX(anchor)+6;}
    NSScreen *screen=_ownerWindow.screen;
    if(screen){NSRect visible=screen.visibleFrame;
        if(NSMaxY(frame)>NSMaxY(visible)&&_edge==NSMaxYEdge)frame.origin.y=NSMinY(anchor)-size.height-6;
        if(NSMinY(frame)<NSMinY(visible)&&_edge==NSMinYEdge)frame.origin.y=NSMaxY(anchor)+6;
        frame.origin.x=MAX(NSMinX(visible),MIN(frame.origin.x,NSMaxX(visible)-size.width));
        frame.origin.y=MAX(NSMinY(visible),MIN(frame.origin.y,NSMaxY(visible)-size.height));
    }
    [_panel setFrame:frame display:_panel.visible];
    if(remap)[_panel makeKeyAndOrderFront:self];
}
- (void)showRelativeToRect:(NSRect)rect ofView:(NSView *)view preferredEdge:(NSRectEdge)edge {
    if(!NSThread.isMainThread||!view.window||!_contentViewController||edge>NSMaxYEdge||_closing)
        @throw[NSException exceptionWithName:NSInvalidArgumentException reason:@"A popover needs a live anchor, content controller and main thread" userInfo:nil];
    _positioningRect=rect;_positioningView=view;_ownerWindow=view.window;_edge=edge;
    if(_panel){[self placePanel];return;}
    NSSize size=self.contentSize;
    if(size.width<=0||size.height<=0)@throw[NSException exceptionWithName:NSInvalidArgumentException reason:@"A popover needs nonempty content" userInfo:nil];
    _panel=[[MinePopoverPanel alloc]initWithContentRect:(NSRect){NSZeroPoint,size} styleMask:NSWindowStyleMaskBorderless backing:NSBackingStoreBuffered defer:YES];
    _panel.popover=self;_panel.releasedWhenClosed=NO;_panel.contentViewController=_contentViewController;
    _panel.appearance=self.effectiveAppearance;_panel.level=NSFloatingWindowLevel;
    [self placePanel];
    NSNotificationCenter *center=NSNotificationCenter.defaultCenter;
    [center addObserver:self selector:@selector(ownerClosed:) name:NSWindowWillCloseNotification object:_ownerWindow];
    [center addObserver:self selector:@selector(keyChanged:) name:NSWindowDidResignKeyNotification object:_panel];
    [self notify:NSPopoverWillShowNotification selector:@selector(popoverWillShow:)];
    _panel.alphaValue=_animates?0:1;[_panel makeKeyAndOrderFront:self];
    if(_animates)[NSAnimationContext runAnimationGroup:^(NSAnimationContext *context){context.duration=.12;_panel.animator.alphaValue=1;}
        completionHandler:^{if(_panel.visible&&!_closing)[self notify:NSPopoverDidShowNotification selector:@selector(popoverDidShow:)];}];
    else [self notify:NSPopoverDidShowNotification selector:@selector(popoverDidShow:)];
}
- (void)ownerClosed:(NSNotification *)note{(void)note;[self close];}
- (void)keyChanged:(NSNotification *)note {
    (void)note;
    if(_behavior!=NSPopoverBehaviorApplicationDefined)[self performSelector:@selector(checkDismissal) withObject:nil afterDelay:0];
}
- (void)checkDismissal {
    NSWindow *key=NSApp.keyWindow;
    if(!_closing && key!=_panel && (_behavior==NSPopoverBehaviorTransient||
        (_behavior==NSPopoverBehaviorSemitransient && key!=_ownerWindow)))[self performClose:self];
}
- (void)performClose:(id)sender {
    (void)sender;id delegate=self.delegate;
    if([delegate respondsToSelector:@selector(popoverShouldClose:)]&&![delegate popoverShouldClose:self])return;
    [self close];
}
- (void)finishClosing {
    if(!_panel)return;
    MinePopoverPanel *panel=_panel;_panel=nil;
    [NSNotificationCenter.defaultCenter removeObserver:self];
    panel.popover=nil;[panel orderOut:self];panel.contentViewController=nil;[panel release];
    _closing=NO;[self notify:NSPopoverDidCloseNotification selector:@selector(popoverDidClose:)];
}
- (void)close {
    if(!_panel||_closing)return;
    _closing=YES;[self notify:NSPopoverWillCloseNotification selector:@selector(popoverWillClose:)];
    if(_animates&&_panel.visible)[NSAnimationContext runAnimationGroup:^(NSAnimationContext *context){context.duration=.10;_panel.animator.alphaValue=0;}
        completionHandler:^{[self finishClosing];}];
    else [self finishClosing];
}
- (instancetype)initWithCoder:(NSCoder *)coder {
    if((self=[self init])){self.contentViewController=[coder decodeObjectForKey:@"NSContentViewController"];
        if([coder containsValueForKey:@"NSBehavior"])self.behavior=[coder decodeIntegerForKey:@"NSBehavior"];
        if([coder containsValueForKey:@"NSAnimates"])self.animates=[coder decodeBoolForKey:@"NSAnimates"];}
    return self;
}
- (void)encodeWithCoder:(NSCoder *)coder {
    [coder encodeObject:_contentViewController forKey:@"NSContentViewController"];
    [coder encodeInteger:_behavior forKey:@"NSBehavior"];[coder encodeBool:_animates forKey:@"NSAnimates"];
}
- (void)dealloc {
    [NSObject cancelPreviousPerformRequestsWithTarget:self];[NSNotificationCenter.defaultCenter removeObserver:self];
    _panel.popover=nil;[_panel orderOut:nil];[_panel release];[_contentViewController release];[_appearance release];[super dealloc];
}
@end
