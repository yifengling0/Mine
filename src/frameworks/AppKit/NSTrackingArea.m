/* SPDX-License-Identifier: MIT -- own area lifecycle and pointer-region dispatch.
 * Reuses NSWindow event routing and NSView coordinate conversion. */
#import <AppKit/AppKit.h>
#import <AppKit/NSTrackingArea.h>
#import <objc/runtime.h>
#import <objc/message.h>
#include <stdint.h>
NSNotificationName const NSViewDidUpdateTrackingAreasNotification=@"NSViewDidUpdateTrackingAreasNotification";
static char areasKey,eventAreaKey,geometryKey,registrationKey,windowIndexKey;
@interface MineTrackingViewRegistration:NSObject {@public __weak NSView *view;__weak NSWindow *window;}
@end
@implementation MineTrackingViewRegistration
@end
@interface NSTrackingArea () {
    NSRect _rect;NSTrackingAreaOptions _options;__weak id _owner;NSDictionary *_userInfo;
    __weak NSView *_view;BOOL _inside;
}
- (void)mineAttachToView:(NSView*)view;
- (BOOL)mineDispatch:(NSEvent*)event ordinaryRecipient:(id)recipient;
- (void)mineResetTrackingState;
@end
@interface MineTrackingRect : NSTrackingArea {
@public
    void *userData;
}
@end
@implementation MineTrackingRect
@end
@interface NSView (MineTrackingDispatch)
- (BOOL)mineDispatchRegisteredTrackingEvent:(NSEvent*)event ordinaryRecipient:(id)recipient;
- (void)mineTrackingAreasDidMoveToWindow;
- (void)mineTrackingAreasWillDeallocate;
- (void)mineTrackingGeometryDidChange;
@end
// Only actual tracking views enter an index. Neither the index nor a registration
// keeps its view/window alive; ordinary NSView ownership remains authoritative.
static void removeWindowEntry(NSWindow *window,MineTrackingViewRegistration *entry) {
    if(!window)return;
    @synchronized(window){
        NSMutableArray *index=objc_getAssociatedObject(window,&windowIndexKey);
        [index removeObjectIdenticalTo:entry];
        if(!index.count)objc_setAssociatedObject(window,&windowIndexKey,nil,OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
}
static void removeRegistration(NSView *view) {
    if(!view)return;
    MineTrackingViewRegistration *entry=[objc_getAssociatedObject(view,&registrationKey)retain];
    if(!entry)return;
    removeWindowEntry(entry->window,entry);entry->window=nil;
    objc_setAssociatedObject(view,&registrationKey,nil,OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    [entry release];
}
static void updateRegistration(NSView *view) {
    NSArray *areas=objc_getAssociatedObject(view,&areasKey);
    MineTrackingViewRegistration *entry=objc_getAssociatedObject(view,&registrationKey);
    if(!areas.count){if(entry)removeRegistration(view);return;}
    NSWindow *window=view.window;
    if(entry&&entry->window==window)return;
    if(entry)removeRegistration(view);
    for(NSTrackingArea *area in areas)[area mineResetTrackingState];
    objc_setAssociatedObject(view,&geometryKey,nil,OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    if(!window)return;
    entry=[MineTrackingViewRegistration new];entry->view=view;entry->window=window;
    objc_setAssociatedObject(view,&registrationKey,entry,OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    @synchronized(window){
        NSMutableArray *index=objc_getAssociatedObject(window,&windowIndexKey);
        if(!index){index=[NSMutableArray array];objc_setAssociatedObject(window,&windowIndexKey,index,OBJC_ASSOCIATION_RETAIN_NONATOMIC);}
        [index addObject:entry];
    }
    [entry release];
}
@implementation NSTrackingArea
- (instancetype)initWithRect:(NSRect)rect options:(NSTrackingAreaOptions)options owner:(id)owner userInfo:(NSDictionary*)userInfo {
    NSUInteger active=options&0xf0;
    if(!(options&7)||!active||(options&~(NSUInteger)0x7f7)||
       (userInfo&&![userInfo isKindOfClass:NSDictionary.class])){
        [self release];@throw[NSException exceptionWithName:NSInvalidArgumentException reason:@"Tracking requires event types and an active mode" userInfo:nil];
    }
    if((self=[super init])){_rect=rect;_options=options;_owner=owner;_userInfo=[userInfo copy];_inside=!!(options&NSTrackingAssumeInside);}
    return self;
}
- (void)dealloc{[_userInfo release];[super dealloc];}
- (NSRect)rect{return _rect;}
- (NSTrackingAreaOptions)options{return _options;}
- (id)owner{return _owner;}
- (NSDictionary*)userInfo{return _userInfo;}
- (id)copyWithZone:(NSZone*)zone{return [[[self class]allocWithZone:zone]initWithRect:_rect options:_options owner:_owner userInfo:_userInfo];}
- (instancetype)initWithCoder:(NSCoder*)coder {
    (void)coder;[self release];
    @throw[NSException exceptionWithName:NSInvalidArgumentException reason:@"NSTrackingArea archive decoding is not implemented" userInfo:nil];
}
- (void)encodeWithCoder:(NSCoder*)coder {
    (void)coder;
    @throw[NSException exceptionWithName:NSInvalidArgumentException reason:@"NSTrackingArea archive encoding is not implemented" userInfo:nil];
}
- (void)mineResetTrackingState{_inside=!!(_options&NSTrackingAssumeInside);}
- (void)mineAttachToView:(NSView*)view {
    if(_view==view)return;
    NSView *previous=_view;_view=nil;
    if(previous)[previous removeTrackingArea:self];
    _view=view;_inside=!!(_options&NSTrackingAssumeInside);
}
- (BOOL)mineDispatch:(NSEvent*)event ordinaryRecipient:(id)recipient {
    NSView *view=_view;id owner=_owner;if(!view||!owner)return NO;
    NSWindow *window=view.window;
    NSEventType type=event.type;
    BOOL drag=type==NSEventTypeLeftMouseDragged||type==NSEventTypeRightMouseDragged||type==NSEventTypeOtherMouseDragged;
    if(drag&&!(_options&NSTrackingEnabledDuringMouseDrag))return NO;
    BOOL active=(_options&NSTrackingActiveAlways)||
        ((_options&NSTrackingActiveWhenFirstResponder)&&view.window.firstResponder==view)||
        ((_options&NSTrackingActiveInKeyWindow)&&view.window.isKeyWindow)||
        ((_options&NSTrackingActiveInActiveApp)&&NSApp.isActive);
    BOOL wasInside=_inside;NSPoint point=[view convertPoint:event.locationInWindow fromView:nil];
    NSRect rect=(_options&NSTrackingInVisibleRect)?view.visibleRect:_rect;
    BOOL inside=active&&!view.isHiddenOrHasHiddenAncestor&&type!=NSEventTypeMouseExited&&[view mouse:point inRect:rect];
    _inside=inside;BOOL handled=NO;
    if(wasInside!=inside&&(_options&NSTrackingMouseEnteredAndExited)){
        NSEventType emitted=inside?NSEventTypeMouseEntered:NSEventTypeMouseExited;
        SEL selector=inside?@selector(mouseEntered:):@selector(mouseExited:);
        if([owner respondsToSelector:selector]){
            void *data = [self isKindOfClass:MineTrackingRect.class] ? ((MineTrackingRect *)self)->userData : (void *)_userInfo;
            NSEvent *tracking=[NSEvent enterExitEventWithType:emitted location:event.locationInWindow modifierFlags:event.modifierFlags timestamp:event.timestamp windowNumber:event.windowNumber context:nil eventNumber:event.eventNumber trackingNumber:(NSInteger)(uintptr_t)self userData:data];
            objc_setAssociatedObject(tracking,&eventAreaKey,self,OBJC_ASSOCIATION_RETAIN_NONATOMIC);
            ((void(*)(id,SEL,id))objc_msgSend)(owner,selector,tracking);
            if(owner==recipient&&type==emitted)handled=YES;
        }
    }
    if(_view!=view||view.window!=window)return handled;
    if(inside&&(_options&NSTrackingMouseMoved)&&type==NSEventTypeMouseMoved&&[owner respondsToSelector:@selector(mouseMoved:)]){
        [owner mouseMoved:event];if(owner==recipient&&type==NSEventTypeMouseMoved)handled=YES;
    }
    if(_view!=view||view.window!=window)return handled;
    if(inside&&(_options&NSTrackingCursorUpdate)&&!(_options&NSTrackingActiveAlways)&&(!wasInside||type==NSEventTypeCursorUpdate)&&[owner respondsToSelector:@selector(cursorUpdate:)]){
        NSEvent *tracking=[NSEvent enterExitEventWithType:NSEventTypeCursorUpdate location:event.locationInWindow modifierFlags:event.modifierFlags timestamp:event.timestamp windowNumber:event.windowNumber context:nil eventNumber:event.eventNumber trackingNumber:(NSInteger)(uintptr_t)self userData:(void*)_userInfo];
        objc_setAssociatedObject(tracking,&eventAreaKey,self,OBJC_ASSOCIATION_RETAIN_NONATOMIC);[owner cursorUpdate:tracking];
        if(owner==recipient&&type==NSEventTypeCursorUpdate)handled=YES;
    }
    return handled;
}
@end
@implementation NSView (MineTrackingAreas)
- (NSTrackingRectTag)addTrackingRect:(NSRect)rect owner:(id)owner userData:(void *)data assumeInside:(BOOL)inside {
    NSTrackingAreaOptions options = NSTrackingMouseEnteredAndExited | NSTrackingActiveInKeyWindow;
    if (inside) options |= NSTrackingAssumeInside;
    MineTrackingRect *area = [[MineTrackingRect alloc] initWithRect:rect options:options owner:owner userInfo:nil];
    area->userData = data;
    [self addTrackingArea:area];
    NSTrackingRectTag tag = (NSTrackingRectTag)(uintptr_t)area;
    [area release];
    return tag;
}
- (void)removeTrackingRect:(NSTrackingRectTag)tag {
    for (NSTrackingArea *area in self.trackingAreas) {
        if ((NSTrackingRectTag)(uintptr_t)area == tag && [area isKindOfClass:MineTrackingRect.class]) {
            [self removeTrackingArea:area];
            return;
        }
    }
}
- (NSArray*)trackingAreas {
    @synchronized(self){NSArray *areas=objc_getAssociatedObject(self,&areasKey);return [[(areas?:@[])copy]autorelease];}
}
- (void)addTrackingArea:(NSTrackingArea*)area {
    if(![area isKindOfClass:NSTrackingArea.class])@throw[NSException exceptionWithName:NSInvalidArgumentException reason:@"A tracking area is required" userInfo:nil];
    @synchronized(self){
        NSMutableArray *areas=objc_getAssociatedObject(self,&areasKey);
        if([areas indexOfObjectIdenticalTo:area]!=NSNotFound&&areas)return;
        [area retain];
        @try {
            [area mineAttachToView:self];
            if(!areas){areas=[NSMutableArray array];objc_setAssociatedObject(self,&areasKey,areas,OBJC_ASSOCIATION_RETAIN_NONATOMIC);}
            [areas addObject:area];
            updateRegistration(self);
        } @finally {[area release];}
    }
}
- (void)removeTrackingArea:(NSTrackingArea*)area {
    if(!area)return;
    @synchronized(self){
        NSMutableArray *areas=objc_getAssociatedObject(self,&areasKey);
        if([areas indexOfObjectIdenticalTo:area]==NSNotFound||!areas)return;
        [area retain];
        @try {[areas removeObjectIdenticalTo:area];[area mineAttachToView:nil];updateRegistration(self);}
        @finally {[area release];}
    }
}
- (void)updateTrackingAreas {
    objc_setAssociatedObject(self,&geometryKey,[NSValue valueWithRect:self.visibleRect],OBJC_ASSOCIATION_RETAIN_NONATOMIC);
}
- (void)mineUpdateTrackingAreas {
    static char updatingKey;
    if (objc_getAssociatedObject(self,&updatingKey)) return;
    objc_setAssociatedObject(self,&updatingKey,@YES,OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    @try {
        [self updateTrackingAreas];
        [NSNotificationCenter.defaultCenter postNotificationName:NSViewDidUpdateTrackingAreasNotification object:self];
    } @finally {
        objc_setAssociatedObject(self,&updatingKey,nil,OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
}
- (BOOL)mineHasTrackingUpdates {
    return [(NSArray *)objc_getAssociatedObject(self,&areasKey) count] ||
        [self methodForSelector:@selector(updateTrackingAreas)]!=[NSView instanceMethodForSelector:@selector(updateTrackingAreas)];
}
- (void)mineTrackingAreasDidMoveToWindow {
    updateRegistration(self);
    if (self.window && [self mineHasTrackingUpdates]) [self mineUpdateTrackingAreas];
}
- (void)mineTrackingGeometryDidChange {
    if ([self mineHasTrackingUpdates]) [self mineUpdateTrackingAreas];
    NSWindow *window=self.window;
    if (!window) return;
    NSArray *index=objc_getAssociatedObject(window,&windowIndexKey);
    if(!index.count)return;
    for(MineTrackingViewRegistration *entry in [[index copy]autorelease]){
        NSView *view=entry->view;
        if(view!=self && [view isDescendantOf:self]) [view mineUpdateTrackingAreas];
    }
}
- (void)mineTrackingAreasWillDeallocate {
    // An ancestor may die while an externally retained descendant survives.
    // Remove only its registered descendants before NSView clears parent links.
    NSWindow *window=self.window;
    if(!window){removeRegistration(self);return;}
    NSArray *index=[[objc_getAssociatedObject(window,&windowIndexKey)copy]autorelease];
    for(MineTrackingViewRegistration *entry in index){
        NSView *view=entry->view;
        if(view==self||[view isDescendantOf:self])removeRegistration(view);
    }
    removeRegistration(self);
}
- (BOOL)mineDispatchRegisteredTrackingEvent:(NSEvent*)event ordinaryRecipient:(id)recipient {
    NSArray *areas=self.trackingAreas;
    if(areas.count){
        NSValue *geometry=objc_getAssociatedObject(self,&geometryKey);
        if(!geometry||!NSEqualRects(geometry.rectValue,self.visibleRect)){
            objc_setAssociatedObject(self,&geometryKey,[NSValue valueWithRect:self.visibleRect],OBJC_ASSOCIATION_RETAIN_NONATOMIC);
            [self mineUpdateTrackingAreas];areas=self.trackingAreas;
        }
    }
    BOOL handled=NO;for(NSTrackingArea *area in areas)handled=[area mineDispatch:event ordinaryRecipient:recipient]||handled;
    return handled;
}
@end
@implementation NSWindow (MineTrackingDispatch)
- (BOOL)mineDispatchTrackingEvent:(NSEvent*)event ordinaryRecipient:(id)recipient {
    NSEventType type=event.type;
    if(type!=NSEventTypeMouseMoved&&type!=NSEventTypeMouseEntered&&type!=NSEventTypeMouseExited&&type!=NSEventTypeCursorUpdate&&
       type!=NSEventTypeLeftMouseDragged&&type!=NSEventTypeRightMouseDragged&&type!=NSEventTypeOtherMouseDragged&&
       type!=NSEventTypeLeftMouseUp&&type!=NSEventTypeRightMouseUp&&type!=NSEventTypeOtherMouseUp)return NO;
    NSArray *index=objc_getAssociatedObject(self,&windowIndexKey);
    if(!index.count)return NO;
    index=[[index copy]autorelease];BOOL handled=NO;
    for(MineTrackingViewRegistration *entry in index){
        NSView *view=entry->view;
        if(!view||entry->window!=self||view.window!=self){removeWindowEntry(self,entry);continue;}
        handled=[view mineDispatchRegisteredTrackingEvent:event ordinaryRecipient:recipient]||handled;
    }
    return handled;
}
@end
@implementation NSEvent (MineTrackingArea)
- (NSTrackingArea*)trackingArea{return objc_getAssociatedObject(self,&eventAreaKey);}
@end
