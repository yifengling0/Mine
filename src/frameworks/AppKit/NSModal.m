/* SPDX-License-Identifier: MIT */
#import "../Foundation/FoundationPrivate.h"
#import "../Foundation/MineRunLoop.h"
#import "AppKitPrivate.h"
#import "MineMenuSession.h"
#include <stdio.h>
#import <Block.h>
#import <objc/runtime.h>
#include <limits.h>
#include <math.h>

@interface NSApplication (MineEventBatch)
- (void)mineDispatchEventBatch:(NSEvent *)first mode:(NSString *)mode;
@end

@interface MineModalSession : NSObject {
  @public
    NSWindow *window;
    __weak NSWindow *previous;
    __weak NSWindow *presentationParent;
    NSModalResponse result;
}
@end
@implementation MineModalSession
- (void)dealloc {
    [window release];
    [super dealloc];
}
@end
static char modalKey, sheetsKey, ownerKey;
static NSMutableArray *sessions(NSApplication *app, BOOL create) {
    NSMutableArray *s = objc_getAssociatedObject(app, &modalKey);
    if (!s && create) {
        s = [NSMutableArray array];
        objc_setAssociatedObject(app, &modalKey, s, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
    return s;
}
static void mainThread(void) {
    if (!NSThread.isMainThread)
        mineRaise(NSInternalInconsistencyException,
                  @"Modal windows are managed on the main thread");
}
@implementation NSApplication (NSModalWindows)
- (NSWindow *)modalWindow {
    @synchronized(self) {
        MineModalSession *s = sessions(self, NO).lastObject;
        return s ? s->window : nil;
    }
}
- (BOOL)mineModalFinished {
    @synchronized(self) {
        MineModalSession *s = sessions(self, NO).lastObject;
        return s && s->result != NSModalResponseContinue;
    }
}
- (BOOL)mineAllowsInput:(NSWindow *)w {
    if (!w)
        return YES;
    NSWindow *parent = [w mineTransientParent];
    if (parent) return [self mineAllowsInput:parent];
    NSWindow *modal = self.modalWindow;
    NSWindow *root = w;
    while (root.sheetParent)
        root = root.sheetParent;
    if (modal && w != modal && !w.worksWhenModal) {
        NSWindow *owner = w.sheetParent;
        while (owner && owner != modal)
            owner = owner.sheetParent;
        if (!owner)
            return NO;
    }
    NSWindow *front = root;
    while (front.attachedSheet)
        front = front.attachedSheet;
    return front == w;
}
- (NSModalSession)beginModalSessionForWindow:(NSWindow *)w {
    mainThread();
    if (!w)
        mineRaise(NSInvalidArgumentException, @"A modal session needs a window");
    MineModalSession *s = [[[MineModalSession alloc] init] autorelease];
    s->previous = self.keyWindow;
    NSWindow *parent = s->previous;
    if (parent == w || !parent.visible) parent = self.mainWindow;
    if (parent == w || !parent.visible) {
        // A dialog may already have become key before its modal loop starts.
        for (NSWindow *candidate in self.orderedWindows) {
            if (candidate == w || !candidate.canBecomeMainWindow || candidate.sheetParent) continue;
            parent = candidate;
            break;
        }
    }
    while (parent.sheetParent || [parent mineTransientParent])
        parent = parent.sheetParent ?: [parent mineTransientParent];
    s->presentationParent = parent != w && parent.visible ? parent : nil;
    s->window = [w retain];
    s->result = NSModalResponseContinue;
    @synchronized(self) {
        [sessions(self, YES) addObject:s];
    }
    @try {
        [w makeKeyAndOrderFront:self];
        // A session can begin for an already visible window as well. Keep its
        // native transient relation consistent with the logical modal owner.
        NSWindow *owner = [w mineModalPresentationParent];
        if (!w.sheetParent && owner.visible)
            mine_window_parent(w.windowNumber, owner.windowNumber);
        mine_window_activate(w.windowNumber);
    } @catch (id ex) {
        @synchronized(self) {
            [sessions(self, NO) removeObjectIdenticalTo:s];
        }
        @throw;
    }
    return (NSModalSession)s;
}
- (NSModalResponse)runModalSession:(NSModalSession)token {
    mainThread();
    MineModalSession *s = (id)token;
    @synchronized(self) {
        if (!s || s != sessions(self, NO).lastObject)
            mineRaise(NSInvalidArgumentException, @"Only the active modal session can run");
    }
    while (![self mineModalFinished]) {
        NSEvent *e = [self nextEventMatchingMask:NSEventMaskAny
                                       untilDate:nil
                                          inMode:NSModalPanelRunLoopMode
                                         dequeue:YES];
        if (!e)
            break;
        [self sendEvent:e];
    }
    [self updateWindows];
    @synchronized(self) {
        return s->result;
    }
}
- (NSModalResponse)runModalForWindow:(NSWindow *)w {
    NSModalSession token = [self beginModalSessionForWindow:w];
    MineModalSession *s = (id)token;
    @try {
        for (;;) {
            @autoreleasepool {
                @synchronized(self) {
                    if (s->result != NSModalResponseContinue)
                        return s->result;
                }
                NSEvent *e = [self nextEventMatchingMask:NSEventMaskAny
                                               untilDate:NSDate.distantFuture
                                                  inMode:NSModalPanelRunLoopMode
                                                 dequeue:YES];
                if (e)
                    [self mineDispatchEventBatch:e mode:NSModalPanelRunLoopMode];
                [self updateWindows];
            }
        }
    } @finally {
        [self endModalSession:token];
    }
}
- (void)endModalSession:(NSModalSession)token {
    mainThread();
    __weak NSWindow *previous = nil;
    NSWindow *window = nil;
    @synchronized(self) {
        NSMutableArray *list = sessions(self, NO);
        MineModalSession *s = list.lastObject;
        if (!s || s != (id)token)
            mineRaise(NSInvalidArgumentException, @"Modal sessions must end in reverse order");
        previous = s->previous;
        window = [[s->window retain] autorelease];
        [list removeLastObject];
    }
    if (window.visible && !window.sheetParent) {
        NSWindow *owner = [window mineModalPresentationParent];
        mine_window_parent(window.windowNumber, owner.visible ? owner.windowNumber : 0);
    }
    if (previous.visible)
        [previous makeKeyWindow];
    [NSRunLoop.mainRunLoop mineWake];
}
- (void)stopModalWithCode:(NSModalResponse)code {
    @synchronized(self) {
        MineModalSession *s = sessions(self, NO).lastObject;
        if (s && s->result == NSModalResponseContinue)
            s->result = code;
    }
    [NSRunLoop.mainRunLoop mineWake];
}
- (void)stopModal {
    [self stopModalWithCode:NSModalResponseStop];
}
- (void)abortModal {
    [self stopModalWithCode:NSModalResponseAbort];
}
- (void)beginSheet:(NSWindow *)sheet modalForWindow:(NSWindow *)document
     modalDelegate:(id)delegate didEndSelector:(SEL)selector contextInfo:(void *)context {
    mainThread();
    if (!document)
        mineRaise(NSInvalidArgumentException, @"A sheet needs a document window");
    if (!delegate || !selector) {
        [document beginSheet:sheet completionHandler:nil];
        return;
    }
    // The sheet queue copies this block. Its captured Objective-C objects keep
    // an MRC caller's delegate and sheet alive through the completion callback;
    // the caller-owned context remains an uninterpreted pointer.
    [document beginSheet:sheet completionHandler:^(NSModalResponse code) {
        void (*callback)(id, SEL, NSWindow *, NSInteger, void *) =
            (void (*)(id, SEL, NSWindow *, NSInteger, void *))[delegate methodForSelector:selector];
        callback(delegate, selector, sheet, code, context);
    }];
}
- (void)endSheet:(NSWindow *)sheet {
    [self endSheet:sheet returnCode:NSModalResponseStop];
}
- (void)endSheet:(NSWindow *)sheet returnCode:(NSModalResponse)code {
    mainThread();
    [sheet.sheetParent endSheet:sheet returnCode:code];
}
- (void)mineClosingModalWindow:(NSWindow *)w {
    @synchronized(self) {
        for (MineModalSession *s in sessions(self, NO))
            if (s->window == w && s->result == NSModalResponseContinue)
                s->result = NSModalResponseAbort;
    }
    [NSRunLoop.mainRunLoop mineWake];
}
@end

@interface MineSheetRequest : NSObject {
  @public
    NSWindow *sheet;
    void (^handler)(NSModalResponse);
    BOOL visible, critical;
}
@end
@implementation MineSheetRequest
- (void)dealloc {
    [sheet release];
    if (handler)
        Block_release(handler);
    [super dealloc];
}
@end
@interface MineSheetQueue : NSObject {
  @public
    NSMutableArray *requests;
    BOOL closing;
    NSUInteger ending;
}
@end
@implementation MineSheetQueue
- (instancetype)init {
    if ((self = [super init]))
        requests = [NSMutableArray new];
    return self;
}
- (void)dealloc {
    [requests release];
    [super dealloc];
}
@end
// The document owns its requests. The sheet holds a weak link to its document.
@interface MineSheetOwner : NSObject {
  @public
    __weak NSWindow *window,*presentationParent;
    NSPoint topLeft;
    BOOL placementPending;
    int32_t pendingX,pendingY;
    NSSize pendingSize;
}
@end
@implementation MineSheetOwner
@end
static MineSheetQueue *sheetQueue(NSWindow *w, BOOL create) {
    MineSheetQueue *q = objc_getAssociatedObject(w, &sheetsKey);
    if (!q && create) {
        q = [[[MineSheetQueue alloc] init] autorelease];
        objc_setAssociatedObject(w, &sheetsKey, q, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
    return q;
}
static NSWindow *sheetDocumentWindow(NSWindow *window) {
    while(window.sheetParent)window=window.sheetParent;
    return window;
}
@interface NSObject (MineSheetPositionDelegate)
- (NSRect)window:(NSWindow *)window willPositionSheet:(NSWindow *)sheet usingRect:(NSRect)rect;
@end
@implementation NSWindow (NSSheets)
- (NSWindow *)mineModalPresentationParent {
    @synchronized(NSApp) {
        for (MineModalSession *session in sessions(NSApp, NO).reverseObjectEnumerator)
            if (session->window == self) return session->presentationParent;
    }
    return nil;
}
- (NSWindow *)mineSheetPresentationParent {
    MineSheetOwner *link=objc_getAssociatedObject(self,&ownerKey);
    return link?(link->presentationParent ?: link->window):nil;
}
- (NSPoint)mineSheetTopLeft {
    MineSheetOwner *link=objc_getAssociatedObject(self,&ownerKey);
    return link?link->topLeft:NSZeroPoint;
}
- (void)minePlaceSheetAbove:(NSWindow *)parent {
    MineSheetOwner *link=objc_getAssociatedObject(self,&ownerKey);if(!link||!parent)return;
    NSRect frame=self.frame,p=parent.frame;
    NSSize previousSize=frame.size;
    // Public attachment rectangle is in the parent's window coordinates.
    // Default is under its titlebar; the delegate may place below a toolbar.
    NSRect rect=NSMakeRect(0,NSHeight(p)-[parent mineTitlebarHeight],NSWidth(p),0);
    id delegate=parent.delegate;
    if([delegate respondsToSelector:@selector(window:willPositionSheet:usingRect:)])
        rect=[delegate window:parent willPositionSheet:self usingRect:rect];
    if(!isfinite(rect.origin.x)||!isfinite(rect.origin.y)||!isfinite(rect.size.width)||rect.size.width<0)
        mineRaise(NSInvalidArgumentException,@"Invalid sheet attachment rectangle");
    NSPoint top=NSMakePoint(rect.origin.x+(NSWidth(rect)-NSWidth(frame))/2,NSHeight(p)-rect.origin.y);
    if(top.x<INT_MIN||top.x>INT_MAX||top.y<INT_MIN||top.y>INT_MAX)
        mineRaise(NSInvalidArgumentException,@"Sheet position exceeds host coordinate range");
    BOOL reparent=link->presentationParent && link->presentationParent!=parent;
    BOOL reposition=reparent || !NSEqualPoints(link->topLeft,top);
    if(reposition && self.visible)mineMenuOwnerHidden(self);
    link->presentationParent=parent;link->topLeft=top;
    frame.origin=NSMakePoint(NSMinX(p)+top.x,NSMaxY(p)-top.y-NSHeight(frame));
    [self setFrame:frame display:NO];
    if(self.visible&&parent.visible){
        NSWindow *owner=parent;
        if(!mine_window_sheet_size_matches(self.windowNumber,(int32_t)NSWidth(frame),(int32_t)NSHeight(frame))){
            // The sheet is still showing its previous buffer. Publishing the
            // new centring offset now would move an old-sized subsurface for
            // one transaction; bind the offset to the first matching frame.
            link->placementPending=YES;
            link->pendingX=(int32_t)floor(top.x);link->pendingY=(int32_t)floor(top.y);
            link->pendingSize=frame.size;
            self.viewsNeedDisplay=YES;
        }else{
            link->placementPending=NO;
            if(mine_window_sheet_place(self.windowNumber,owner.windowNumber,(int32_t)floor(top.x),(int32_t)floor(top.y)))
                mineRaise(NSInternalInconsistencyException,@"Could not position document sheet");
        }
        // Publish a frame matching the new size before the parent commits;
        // a synchronised subsurface otherwise applies stale state.
        if(reposition || !NSEqualSizes(previousSize,frame.size)){self.viewsNeedDisplay=YES;[self displayIfNeeded];}
        parent.viewsNeedDisplay=YES;
    }
}
- (BOOL)mineSheetFramePublishable {
    if(!self.isSheet)return YES;
    NSSize s=self.frame.size;
    return mine_window_sheet_size_matches(self.windowNumber,(int32_t)llround(s.width),
                                          (int32_t)llround(s.height))!=0;
}
- (void)mineApplyPendingSheetPlacement {    MineSheetOwner *link=objc_getAssociatedObject(self,&ownerKey);
    if(!link||!link->placementPending)return;
    NSWindow *parent=link->presentationParent;
    if(!parent||!self.visible||!parent.visible)return;
    if(!NSEqualSizes(self.frame.size,link->pendingSize))return;
    if(mine_window_sheet_place(self.windowNumber,parent.windowNumber,link->pendingX,link->pendingY))
        mineRaise(NSInternalInconsistencyException,@"Could not position document sheet");
    link->placementPending=NO;
}
- (void)minePositionAttachedSheets {
    MineSheetQueue *q=sheetQueue(self,NO);if(!q||q->closing)return;
    NSWindow *below=self;
    for(MineSheetRequest *request in q->requests)if(request->visible){[request->sheet minePlaceSheetAbove:below];below=request->sheet;}
}

- (NSArray *)sheets {
    MineSheetQueue *q = sheetQueue(self, NO);
    NSMutableArray *list = [NSMutableArray array];
    if (q)
        for (MineSheetRequest *r in q->requests)
            [list addObject:r->sheet];
    return [[list copy] autorelease];
}
- (NSWindow *)attachedSheet {
    MineSheetQueue *q = sheetQueue(self, NO);
    if (q)
        for (MineSheetRequest *r in q->requests.reverseObjectEnumerator)
            if (r->visible)
                return r->sheet;
    return nil;
}
- (NSWindow *)sheetParent {
    MineSheetOwner *link = objc_getAssociatedObject(self, &ownerKey);
    return link ? link->window : nil;
}
- (BOOL)isSheet {
    return (self.styleMask & NSWindowStyleMaskDocModalWindow)!=0;
}
- (void)minePresentRequest:(MineSheetRequest *)r above:(NSWindow *)parent {
    if (!self.visible)
        [self orderFront:nil];
    [NSNotificationCenter.defaultCenter postNotificationName:NSWindowWillBeginSheetNotification object:self];
    r->visible = YES;
    @try {
        r->sheet.styleMask|=NSWindowStyleMaskDocModalWindow;
        [r->sheet minePlaceSheetAbove:parent];
        if (getenv("MINE_TRACE_GPU_UI")) {
            NSRect frame = r->sheet.frame;
            fprintf(stderr, "mine: layout sheet window=%ld parent=%ld content=%s frame=%.0f,%.0f %.0fx%.0f\n",
                    (long)r->sheet.windowNumber, (long)parent.windowNumber,
                    object_getClassName(r->sheet.contentView), frame.origin.x, frame.origin.y,
                    frame.size.width, frame.size.height);
        }
        if(NSApp.keyWindow && sheetDocumentWindow(NSApp.keyWindow)==sheetDocumentWindow(self))
            [r->sheet makeKeyAndOrderFront:nil];
        else [r->sheet orderFront:nil];
        if (mine_window_parent(r->sheet.windowNumber, parent.windowNumber) < 0)
            mineRaise(NSInternalInconsistencyException,
                      @"Could not attach the sheet to its document");
        // Placement is parent double-buffered state: publish with a proper UI
        // frame, preserving the existing GPU/CGL parent transaction boundary.
        parent.viewsNeedDisplay=YES;[parent displayIfNeeded];
    } @catch (id error) {
        [r->sheet orderOut:nil];
        r->visible = NO;
        @throw;
    }
}
- (void)mineBeginSheet:(NSWindow *)sheet
              critical:(BOOL)critical
               handler:(void (^)(NSModalResponse))handler {
    mainThread();
    if (!sheet || sheet.sheetParent)
        mineRaise(NSInvalidArgumentException, @"A sheet must be available");
    for (NSWindow *w = self; w; w = w.sheetParent)
        if (w == sheet)
            mineRaise(NSInvalidArgumentException, @"A sheet cannot contain its document");
    MineSheetQueue *q = sheetQueue(self, YES);
    if (q->closing)
        mineRaise(NSInternalInconsistencyException, @"Cannot attach sheets to a closing document");
    NSWindow *current = self.attachedSheet;
    MineSheetRequest *r = [[[MineSheetRequest alloc] init] autorelease];
    r->sheet = [sheet retain];
    r->critical = critical;
    r->handler = handler ? Block_copy(handler) : NULL;
    MineSheetOwner *link = [[[MineSheetOwner alloc] init] autorelease];
    link->window = self;
    objc_setAssociatedObject(sheet, &ownerKey, link, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    NSUInteger index = q->requests.count;
    if (critical) {
        index = 0;
        while (index < q->requests.count && ((MineSheetRequest *)q->requests[index])->visible)
            index++;
    }
    [q->requests insertObject:r atIndex:index];
    if ((!current || critical) && !q->ending)
        @try {
            [self minePresentRequest:r above:current ?: self];
        } @catch (id e) {
            [q->requests removeObjectIdenticalTo:r];
            objc_setAssociatedObject(sheet, &ownerKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
            @throw;
        }
}
- (void)beginSheet:(NSWindow *)sheet completionHandler:(void (^)(NSModalResponse))handler {
    [self mineBeginSheet:sheet critical:NO handler:handler];
}
- (void)beginCriticalSheet:(NSWindow *)sheet completionHandler:(void (^)(NSModalResponse))handler {
    [self mineBeginSheet:sheet critical:YES handler:handler];
}
- (void)endSheet:(NSWindow *)sheet {
    [self endSheet:sheet returnCode:NSModalResponseStop];
}
- (void)endSheet:(NSWindow *)sheet returnCode:(NSModalResponse)code {
    mainThread();
    MineSheetQueue *q = sheetQueue(self, NO);
    if (!q)
        return;
    MineSheetRequest *request = nil;
    for (MineSheetRequest *r in q->requests)
        if (r->sheet == sheet) {
            request = [[r retain] autorelease];
            break;
        }
    if (!request)
        return;
    BOOL front = sheet == self.attachedSheet;
    BOOL hadDocumentFocus=NSApp.keyWindow && sheetDocumentWindow(NSApp.keyWindow)==sheetDocumentWindow(self);
    [q->requests removeObjectIdenticalTo:request];
    BOOL wasVisible=request->visible;
    if (request->visible) {
        request->visible = NO;
        if (!front && !q->closing) {
            NSWindow *below = self;
            for (MineSheetRequest *r in q->requests) {
                if (!r->visible)
                    continue;
                [r->sheet minePlaceSheetAbove:below];
                below.viewsNeedDisplay=YES;[below displayIfNeeded];
                below = r->sheet;
            }
        }
    }
    q->ending++;
    @try {
        if (request->handler)
            request->handler(code);
    } @finally {
        if(wasVisible)[sheet orderOut:nil];
        objc_setAssociatedObject(sheet, &ownerKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        if (wasVisible) [NSNotificationCenter.defaultCenter postNotificationName:NSWindowDidEndSheetNotification object:self];
        q->ending--;
        if (!q->ending && !q->closing && (front || !self.attachedSheet)) {
            BOOL restoreFocus=hadDocumentFocus && (!NSApp.keyWindow || sheetDocumentWindow(NSApp.keyWindow)==sheetDocumentWindow(self));
            NSWindow *active = self.attachedSheet;
            MineSheetRequest *next = nil;
            for (MineSheetRequest *r in q->requests)
                if (!r->visible) {
                    next = r;
                    break;
                }
            if (next && (!active || next->critical)) {
                [self minePresentRequest:next above:active ?: self];
                // orderOut of the ended sheet temporarily clears keyWindow.
                // Preserve this document's prior focus across the queued sheet,
                // unless a completion/delegate has selected another document.
                if (restoreFocus && (!NSApp.keyWindow ||
                    sheetDocumentWindow(NSApp.keyWindow)==sheetDocumentWindow(self)))
                    [next->sheet makeKeyWindow];
            } else if (active && restoreFocus)
                [active makeKeyWindow];
            else if (self.visible && restoreFocus)
                [self makeKeyWindow];
        }
    }
}
- (void)mineCloseSheets {
    [self.sheetParent endSheet:self returnCode:NSModalResponseAbort];
    MineSheetQueue *q = sheetQueue(self, NO);
    if (!q)
        return;
    q->closing = YES;
    @try {
        for (MineSheetRequest *r in [[q->requests copy] autorelease])
            [self endSheet:r->sheet returnCode:NSModalResponseAbort];
    } @finally {
        q->closing = NO;
    }
}
@end

@implementation NSApplication (MineTerminationBlockers)
- (BOOL)mineModalPreventsApplicationTermination {
    @synchronized(self) {
        for(MineModalSession *session in sessions(self,NO))
            if(session->window.preventsApplicationTerminationWhenModal)return YES;
    }
    // Sheet queues distinguish the presented requests (including critical
    // sheets underneath another critical sheet) from future queued windows.
    for(NSWindow *window in self.windows) {
        MineSheetQueue *queue=sheetQueue(window,NO);
        if(queue)for(MineSheetRequest *request in queue->requests)
            if(request->visible && request->sheet.preventsApplicationTerminationWhenModal)return YES;
    }
    return NO;
}
@end
