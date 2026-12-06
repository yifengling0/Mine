/* SPDX-License-Identifier: MIT */
#import "cocoa_check.h"
#import <AppKit/AppKit.h>
#include <string.h>
#include <float.h>
#include <math.h>
#include <mine/window_abi.h>
@interface NSGraphicsContext (WindowStateProbe)
+ (instancetype)mineContextWithPixels:(uint32_t *)pixels width:(NSUInteger)width height:(NSUInteger)height;
@end
static uint32_t borderPixel(NSButton *button) {
    uint32_t *pixels=calloc(400,4);CHECK(pixels);
    [NSGraphicsContext saveGraphicsState];
    [NSGraphicsContext setCurrentContext:[NSGraphicsContext mineContextWithPixels:pixels width:20 height:20]];
    [button.cell drawWithFrame:button.bounds inView:button];
    [NSGraphicsContext restoreGraphicsState];return pixels[10*20+10];
}
@interface MenuWindow : NSWindow
@property NSInteger menuActions;
@end
@interface DisplayCounter : NSView
@property NSUInteger draws;
@end
@implementation DisplayCounter
- (void)drawRect:(NSRect)rect { ++_draws; }
@end
@implementation MenuWindow
- (void)makeKeyAndOrderFront:(id)sender { ++_menuActions; }
- (CGFloat)backingScaleFactor { return 2; }
@end
@interface CenterScreen : NSScreen
@property NSRect testVisibleFrame;
@property CGFloat testScale;
@end
@implementation CenterScreen
- (NSRect)visibleFrame { return _testVisibleFrame; }
- (CGFloat)backingScaleFactor { return _testScale; }
@end
@interface CenterWindow : NSWindow
@property(retain) NSScreen *testScreen;
@end
@implementation CenterWindow
- (NSScreen *)screen { return _testScreen; }
- (void)dealloc { [_testScreen release];[super dealloc]; }
@end
static void centeredWindows(void) {
    CenterScreen *screen=[[[CenterScreen alloc] init] autorelease];
    screen.testVisibleFrame=NSMakeRect(-1280,32,1280,768);
    CenterWindow *window=[[[CenterWindow alloc] initWithContentRect:NSMakeRect(20,30,360,180)
        styleMask:NSWindowStyleMaskTitled backing:NSBackingStoreBuffered defer:YES] autorelease];
    window.releasedWhenClosed=NO;window.testScreen=screen;
    NSSize size=window.frame.size;
    for (NSUInteger scale=1;scale<=2;scale++) {
        screen.testScale=scale;[window center];
        CHECK(NSMidX(window.frame)==NSMidX(screen.visibleFrame));
        CHECK(NSMidY(window.frame)>NSMidY(screen.visibleFrame) && NSContainsRect(screen.visibleFrame,window.frame));
        CHECK(NSEqualSizes(window.frame.size,size) && !window.visible && !window.keyWindow);
    }
    [window setFrame:NSMakeRect(20,30,1600,900) display:NO];[window center];
    CHECK(NSMaxY(window.frame)==NSMaxY(screen.visibleFrame) && NSMidX(window.frame)==NSMidX(screen.visibleFrame));
    CHECK(NSEqualSizes(window.frame.size,NSMakeSize(1600,900)) && !window.visible);
    [window close];
}
@interface MotionView : NSView
@property NSInteger moves;
@end
@implementation MotionView
- (void)mouseMoved:(NSEvent *)event { ++_moves; }
@end
@interface PersistentTree : NSObject <NSOutlineViewDataSource>
@property(retain) id root,leaf;
@end
@implementation PersistentTree
- (instancetype)init { if((self=[super init])){_root=[NSObject new];_leaf=[NSObject new];}return self; }
- (NSInteger)outlineView:(NSOutlineView *)view numberOfChildrenOfItem:(id)item { return !item || item==_root ? 1 : 0; }
- (id)outlineView:(NSOutlineView *)view child:(NSInteger)index ofItem:(id)item { CHECK(index==0);return item ? _leaf : _root; }
- (BOOL)outlineView:(NSOutlineView *)view isItemExpandable:(id)item { return item==_root; }
- (id)outlineView:(NSOutlineView *)view persistentObjectForItem:(id)item { return item==_root ? @"root" : @"leaf"; }
- (id)outlineView:(NSOutlineView *)view itemForPersistentObject:(id)object { return [object isEqual:@"root"] ? _root : _leaf; }
- (void)dealloc { [_root release];[_leaf release];[super dealloc]; }
@end
static NSWindow *window(NSWindowStyleMask style) {
    NSWindow *w=[[[MenuWindow alloc] initWithContentRect:NSMakeRect(3,4,80,60) styleMask:style backing:NSBackingStoreBuffered defer:YES] autorelease];
    w.releasedWhenClosed=NO;return w;
}
@interface WindowBoundsToolbarDelegate : NSObject<NSToolbarDelegate> @end
@implementation WindowBoundsToolbarDelegate
- (NSArray *)toolbarDefaultItemIdentifiers:(NSToolbar *)toolbar{return @[@"Metric"];}
- (NSArray *)toolbarAllowedItemIdentifiers:(NSToolbar *)toolbar{return @[@"Metric"];}
- (NSToolbarItem *)toolbar:(NSToolbar *)toolbar itemForItemIdentifier:(NSString *)name willBeInsertedIntoToolbar:(BOOL)inserted{
 NSToolbarItem *item=[[[NSToolbarItem alloc]initWithItemIdentifier:name]autorelease];item.label=@"Metric";item.image=[[[NSImage alloc]initWithSize:NSMakeSize(24,24)]autorelease];return item;
}
@end
static void contentMaximumBounds(void) {
    NSWindow *w=window(NSWindowStyleMaskTitled|NSWindowStyleMaskResizable);
    CHECK(w.maxSize.width>=NSWidth(w.frame) && w.maxSize.height>=NSHeight(w.frame));
    w.maxSize=NSMakeSize(120,90);
    CHECK(NSEqualSizes(w.contentMaxSize,NSMakeSize(120,62)));
    [w setContentSize:NSMakeSize(200,200)];CHECK(NSEqualSizes(w.contentLayoutRect.size,NSMakeSize(120,62)));
    w.contentMinSize=NSMakeSize(20,10);w.contentMaxSize=NSMakeSize(90,70);
    [w setContentSize:NSMakeSize(91,71)];CHECK(NSEqualSizes(w.frame.size,NSMakeSize(90,98)));
    [w setContentSize:NSMakeSize(1,1)];CHECK(NSEqualSizes(w.frame.size,NSMakeSize(20,38)));
    [w setFrame:NSMakeRect(7,8,130,100) display:NO];
    CHECK(NSEqualSizes(w.frame.size,NSMakeSize(130,100)) && NSEqualSizes(w.contentMaxSize,NSMakeSize(90,70)));
    [w setContentSize:NSMakeSize(130,100)];CHECK(NSEqualSizes(w.contentLayoutRect.size,NSMakeSize(90,70)));
    w.maxSize=NSMakeSize(50,30); // Explicit content bounds take precedence over frame bounds.
    CHECK(NSEqualSizes(w.maxSize,NSMakeSize(90,98)));
    NSToolbar *toolbar=[[[NSToolbar alloc] initWithIdentifier:@"Maximum content probe"] autorelease];
    // Native empty toolbars stay16 in every mode; a real item exercises the mode-dependent content/frame limit conversion.
    toolbar.delegate=[[[WindowBoundsToolbarDelegate alloc]init]autorelease];
    w.toolbar=toolbar;
    CGFloat toolbarHeight=NSHeight(w.frame)-NSHeight(w.contentLayoutRect);CHECK(toolbarHeight>0);
    NSRect content=NSMakeRect(13,-8,90,70),frame=[w frameRectForContentRect:content];
    CHECK(NSEqualRects(frame,NSMakeRect(13,-8,90,70+toolbarHeight)) &&
          NSEqualRects([w contentRectForFrameRect:frame],content));
    CHECK(NSEqualSizes(w.maxSize,NSMakeSize(90,70+toolbarHeight)) &&
          NSEqualSizes(w.contentMaxSize,NSMakeSize(90,70)));
    [w setContentSize:NSMakeSize(200,200)];
    CHECK(NSEqualSizes(w.contentLayoutRect.size,NSMakeSize(90,70)) && NSEqualSizes(w.frame.size,w.maxSize));
    toolbar.displayMode=NSToolbarDisplayModeLabelOnly;
    CGFloat smallerHeight=NSHeight(w.frame)-NSHeight(w.contentLayoutRect);
    CHECK(smallerHeight>0 && smallerHeight<toolbarHeight &&
          NSEqualSizes(w.maxSize,NSMakeSize(90,70+smallerHeight)));
    NSRect shortFrame=NSMakeRect(1,2,10,smallerHeight/2);
    CHECK(NSEqualRects([w contentRectForFrameRect:shortFrame],NSMakeRect(1,2,10,0)));
    toolbar.visible=NO;
    CHECK(NSEqualSizes(w.maxSize,NSMakeSize(90,98)) && NSEqualRects([w frameRectForContentRect:content],NSMakeRect(13,-8,90,98)));
    BOOL caught=NO;
    @try { w.contentMaxSize=NSMakeSize(-1,70); }
    @catch(NSException *exception) { caught=[exception.name isEqual:NSInvalidArgumentException]; }
    CHECK(caught && NSEqualSizes(w.contentMaxSize,NSMakeSize(90,70)));
    caught=NO;
    @try { w.contentMaxSize=NSMakeSize(NAN,70); }
    @catch(NSException *exception) { caught=[exception.name isEqual:NSInvalidArgumentException]; }
    CHECK(caught && NSEqualSizes(w.contentMaxSize,NSMakeSize(90,70)));
    caught=NO;
    @try { w.maxSize=NSMakeSize(100,INFINITY); }
    @catch(NSException *exception) { caught=[exception.name isEqual:NSInvalidArgumentException]; }
    CHECK(caught);
    w.contentMaxSize=NSMakeSize(FLT_MAX,FLT_MAX); // VLC uses this to restore unrestricted resizing.
    CHECK(NSEqualSizes(w.contentMaxSize,NSMakeSize(FLT_MAX,FLT_MAX)));
    [w setContentSize:NSMakeSize(200,100)];CHECK(NSEqualSizes(w.contentLayoutRect.size,NSMakeSize(200,100)));
    [w close];
    NSWindow *frameBound=window(NSWindowStyleMaskTitled|NSWindowStyleMaskResizable);
    frameBound.maxSize=NSMakeSize(140,120);frameBound.toolbar=toolbar;toolbar.visible=YES;
    toolbarHeight=NSHeight(frameBound.frame)-NSHeight(frameBound.contentLayoutRect);
    CHECK(NSEqualSizes(frameBound.maxSize,NSMakeSize(140,120)) &&
          NSEqualSizes(frameBound.contentMaxSize,NSMakeSize(140,120-toolbarHeight)));
    [frameBound setContentSize:NSMakeSize(300,300)];
    CHECK(NSEqualSizes(frameBound.frame.size,NSMakeSize(140,120)));
    [frameBound close];
}
static BOOL waitActiveSpace(NSWindow *window,BOOL expected) {
    NSDate *limit=[NSDate dateWithTimeIntervalSinceNow:6];
    while(window.onActiveSpace!=expected && limit.timeIntervalSinceNow>0)
        [NSRunLoop.currentRunLoop runMode:NSDefaultRunLoopMode
                             beforeDate:[NSDate dateWithTimeIntervalSinceNow:.02]];
    return window.onActiveSpace==expected;
}
static BOOL waitMappedOutput(NSWindow *window) {
    NSDate *limit=[NSDate dateWithTimeIntervalSinceNow:6];
    while(!mine_window_output(window.windowNumber) && limit.timeIntervalSinceNow>0)
        [NSRunLoop.currentRunLoop runMode:NSDefaultRunLoopMode
                             beforeDate:[NSDate dateWithTimeIntervalSinceNow:.02]];
    return mine_window_output(window.windowNumber)!=0;
}
static void activeSpaces(void) {
    NSWindow *first=window(NSWindowStyleMaskTitled),*second=window(NSWindowStyleMaskTitled);
    CHECK(first.onActiveSpace && second.onActiveSpace && !first.visible && !second.visible);
    [first orderFront:nil];CHECK(waitMappedOutput(first) && first.visible && first.onActiveSpace);
    puts("window-space:created-A");fflush(stdout);
    CHECK(waitActiveSpace(first,NO) && first.visible && second.onActiveSpace);
    [second orderFront:nil];CHECK(waitMappedOutput(second) && second.visible && second.onActiveSpace && !first.onActiveSpace);
    puts("window-space:created-B");fflush(stdout);
    CHECK(waitActiveSpace(first,YES) && waitActiveSpace(second,NO) && first.visible && second.visible);
    [second orderOut:nil];CHECK(!second.visible && second.onActiveSpace);
    [second orderFront:nil];CHECK(second.visible && second.onActiveSpace && first.onActiveSpace);
    [second close];[first close];
    puts("window-space:current-desktop roundtrip ordered-hidden remap");
}
@interface DefaultButtonTarget : NSObject
@property NSUInteger calls;
@property(assign) id sender;
@end
@implementation DefaultButtonTarget
- (void)activate:(id)sender { self.calls++;self.sender=sender; }
@end
@interface DefaultButtonClaim : NSView
@property BOOL claims;
@property NSUInteger keys;
@end
@implementation DefaultButtonClaim
- (BOOL)acceptsFirstResponder { return YES; }
- (void)keyDown:(NSEvent *)event { self.keys++;if(!self.claims)[super keyDown:event]; }
@end
static void defaultKey(NSWindow *window,unsigned short key,NSEventModifierFlags flags) {
    NSString *text=key==76 ? @"\3" : @"\r";
    [NSApplication.sharedApplication sendEvent:[NSEvent keyEventWithType:NSEventTypeKeyDown location:NSZeroPoint
        modifierFlags:flags timestamp:1 windowNumber:window.windowNumber context:nil characters:text
        charactersIgnoringModifiers:text isARepeat:NO keyCode:key]];
}
static void defaultButtons(void) {
    NSWindow *window=[[[NSWindow alloc] initWithContentRect:NSMakeRect(0,0,180,120)
        styleMask:NSWindowStyleMaskTitled backing:NSBackingStoreBuffered defer:YES] autorelease];
    window.releasedWhenClosed=NO;
    DefaultButtonTarget *target=[[[DefaultButtonTarget alloc] init] autorelease];
    NSButton *button=[NSButton buttonWithTitle:@"" target:target action:@selector(activate:)];
    button.frame=NSMakeRect(10,10,20,20);[window.contentView addSubview:button];
    [window makeKeyAndOrderFront:nil];[window makeFirstResponder:nil];CHECK(window.visible && window.keyWindow);
    CHECK(!window.defaultButtonCell);uint32_t plain=borderPixel(button);
    window.defaultButtonCell=(NSButtonCell *)button.cell;CHECK(window.defaultButtonCell==button.cell);
    CHECK(borderPixel(button)!=plain);defaultKey(window,36,0);defaultKey(window,76,0);
    CHECK(target.calls==2 && target.sender==button);
    [window disableKeyEquivalentForDefaultButtonCell];defaultKey(window,36,0);CHECK(target.calls==2);
    [window enableKeyEquivalentForDefaultButtonCell];defaultKey(window,36,0);CHECK(target.calls==3);
    button.enabled=NO;defaultKey(window,36,0);CHECK(target.calls==3);button.enabled=YES;
    button.hidden=YES;defaultKey(window,36,0);CHECK(target.calls==3);button.hidden=NO;
    window.contentView.hidden=YES;defaultKey(window,36,0);CHECK(target.calls==3);window.contentView.hidden=NO;
    NSButton *other=[NSButton buttonWithTitle:@"" target:target action:@selector(activate:)];
    other.frame=NSMakeRect(50,10,20,20);[window.contentView addSubview:other];
    CHECK([window makeFirstResponder:other]);CHECK(borderPixel(button)==plain);
    defaultKey(window,36,0);CHECK(target.calls==3);CHECK([window makeFirstResponder:nil]);
    CHECK(borderPixel(button)!=plain);
    DefaultButtonClaim *claim=[[[DefaultButtonClaim alloc] initWithFrame:NSMakeRect(10,45,20,20)] autorelease];
    [window.contentView addSubview:claim];claim.claims=YES;CHECK([window makeFirstResponder:claim]);
    defaultKey(window,36,0);CHECK(claim.keys==1 && target.calls==3);
    claim.claims=NO;defaultKey(window,36,0);CHECK(claim.keys==2 && target.calls==4);
    claim.claims=YES;defaultKey(window,36,NSEventModifierFlagControl);CHECK(claim.keys==2 && target.calls==5);
    NSModalSession modal=[NSApp beginModalSessionForWindow:window];CHECK([window makeFirstResponder:claim]);
    defaultKey(window,36,0);CHECK(claim.keys==3 && target.calls==5);
    defaultKey(window,36,NSEventModifierFlagControl);CHECK(claim.keys==3 && target.calls==6);
    [NSApp endModalSession:modal];[window makeFirstResponder:nil];
    window.defaultButtonCell=nil;CHECK(borderPixel(button)==plain);defaultKey(window,36,0);CHECK(target.calls==6);
    // Key equivalents set before a view joins the window are registered by
    // the control lifecycle hook; later changes update that same registration.
    NSButton *automatic=[NSButton buttonWithTitle:@"" target:target action:@selector(activate:)];
    automatic.frame=NSMakeRect(90,10,20,20);automatic.keyEquivalent=@"\r";
    [window.contentView addSubview:automatic];CHECK(window.defaultButtonCell==automatic.cell);
    defaultKey(window,36,0);CHECK(target.calls==7 && target.sender==automatic);
    automatic.keyEquivalent=@"x";CHECK(!window.defaultButtonCell);
    window.defaultButtonCell=(NSButtonCell *)button.cell;
    NSWindow *foreign=[[[NSWindow alloc] initWithContentRect:NSMakeRect(0,0,80,50)
        styleMask:NSWindowStyleMaskTitled backing:NSBackingStoreBuffered defer:YES] autorelease];foreign.releasedWhenClosed=NO;
    [foreign.contentView addSubview:button];defaultKey(window,36,0);CHECK(target.calls==7);
    [window.contentView addSubview:button];defaultKey(window,36,0);CHECK(target.calls==8);
    [window orderOut:nil];defaultKey(window,36,0);CHECK(target.calls==8);
    [window makeKeyAndOrderFront:nil];[window makeFirstResponder:nil];defaultKey(window,76,0);CHECK(target.calls==9);
    NSMatrix *matrix=[[[NSMatrix alloc] initWithFrame:NSMakeRect(10,75,120,20) mode:NSRadioModeMatrix
        cellClass:NSButtonCell.class numberOfRows:1 numberOfColumns:2] autorelease];[window.contentView addSubview:matrix];
    NSButtonCell *matrixCell=(NSButtonCell *)[matrix cellAtRow:0 column:1];matrixCell.target=target;matrixCell.action=@selector(activate:);
    window.defaultButtonCell=matrixCell;defaultKey(window,36,0);
    CHECK(target.calls==10 && target.sender==matrix && matrix.selectedCell==matrixCell);
    __weak NSButtonCell *weakCell;
    @autoreleasepool {
        NSButtonCell *retained=[[NSButtonCell alloc] init];weakCell=retained;
        window.defaultButtonCell=retained;[retained release];
    }
    @autoreleasepool { CHECK(weakCell!=nil); }
    defaultKey(window,36,0);CHECK(target.calls==10);window.defaultButtonCell=nil;CHECK(weakCell==nil);
    window.defaultButtonCell=(NSButtonCell *)button.cell;[window close];defaultKey(window,36,0);CHECK(target.calls==10);
    [foreign close];puts("window-default-buttons:retain Return Enter responders Ctrl modal focus appearance hidden disabled automatic foreign matrix close");
}

@interface RestoredSizeDelegate : NSObject <NSWindowDelegate>
@property NSUInteger calls;
@property NSSize proposed, answer;
@property BOOL useAnswer;
@end
@implementation RestoredSizeDelegate
- (NSSize)windowWillResize:(NSWindow *)sender toSize:(NSSize)size {
    ++_calls; _proposed=size;
    return _useAnswer ? _answer : size;
}
@end
static void restoredWindowBounds(void) {
    NSWindow *source=window(NSWindowStyleMaskResizable),*bounded=window(NSWindowStyleMaskResizable);
    bounded.minSize=NSMakeSize(100,60);bounded.maxSize=NSMakeSize(300,150);
    RestoredSizeDelegate *delegate=[[[RestoredSizeDelegate alloc]init]autorelease];
    delegate.useAnswer=YES;delegate.answer=NSMakeSize(280,140);bounded.delegate=delegate;
    // An old descriptor can exceed today's limits. The delegate receives the
    // constrained proposal, and its actual structure return selects the size.
    NSString *descriptor=@"11 12 942 1145 0 0 1920 1200";
    [bounded setFrameFromString:descriptor];
    CHECK(delegate.calls==1 && NSEqualSizes(delegate.proposed,NSMakeSize(300,150)));
    CHECK(NSEqualRects(bounded.frame,NSMakeRect(11,12,280,140)));
    delegate.useAnswer=NO;
    [bounded setFrameFromString:@"13 14 1 1 0 0 1920 1200"];
    CHECK(delegate.calls==2 && NSEqualRects(bounded.frame,NSMakeRect(13,14,100,60)));
    NSString *name=[@"mine-bounded-restore-" stringByAppendingString:NSUUID.UUID.UUIDString];
    @try {
        [source setFrame:NSMakeRect(11,12,942,1145) display:NO];[source saveFrameUsingName:name];
        CHECK([bounded setFrameUsingName:name]);
        CHECK(delegate.calls==3 && NSEqualRects(bounded.frame,NSMakeRect(11,12,300,150)));
        NSWindow *fixed=window(NSWindowStyleMaskBorderless);
        NSSize original=fixed.frame.size;
        [fixed setFrameFromString:descriptor];
        CHECK(NSEqualSizes(fixed.frame.size,original) && NSEqualPoints(fixed.frame.origin,NSMakePoint(11,12)));
        fixed.maxSize=NSMakeSize(120,90);
        CHECK(![fixed setFrameUsingName:name] && [fixed setFrameUsingName:name force:YES]);
        CHECK(NSEqualSizes(fixed.frame.size,NSMakeSize(120,90)));
        [fixed close];
    } @finally { [NSWindow removeFrameUsingName:name]; }
    [source close];[bounded close];
}

int main(int argc,char **argv) {
    @autoreleasepool {
        if(argc==2 && !strcmp(argv[1],"spaces")) { activeSpaces();return 0; }
        if(argc==2 && !strcmp(argv[1],"defaults")) { defaultButtons();return 0; }
        if(argc==2 && !strcmp(argv[1],"restore")) { restoredWindowBounds();return 0; }
        if(argc==2) {
            NSWindow *w=window(NSWindowStyleMaskResizable);
            NSString *name=@"mine-window-cross-process";
            PersistentTree *model=[[[PersistentTree alloc] init] autorelease];
            NSOutlineView *tree=[[[NSOutlineView alloc] initWithFrame:NSMakeRect(0,0,80,60)] autorelease];
            tree.dataSource=model;tree.autosaveName=@"mine-tree-cross-process";tree.autosaveExpandedItems=YES;
            if(!strcmp(argv[1],"write")) {
                [w setFrame:NSMakeRect(11,12,130,70) display:NO];[w saveFrameUsingName:name];
                [tree expandItem:model.root];CHECK(tree.numberOfRows==2);
                puts("window-state:persisted frame writer");return 0;
            }
            CHECK(!strcmp(argv[1],"read") && [w setFrameUsingName:name]);
            CHECK(NSEqualRects(w.frame,NSMakeRect(11,12,130,70)));[NSWindow removeFrameUsingName:name];
            CHECK([tree isItemExpanded:model.root] && tree.numberOfRows==2);
            puts("window-state:persisted frame reader");return 0;
        }
        centeredWindows();contentMaximumBounds();restoredWindowBounds();
        NSWindow *a=window(NSWindowStyleMaskTitled|NSWindowStyleMaskResizable),*b=window(0);
        DisplayCounter *counter=[[[DisplayCounter alloc] initWithFrame:NSMakeRect(0,0,10,10)] autorelease];
        [a.contentView addSubview:counter];[a display];CHECK(counter.draws==1);
        NSDisableScreenUpdates();NSDisableScreenUpdates();[a display];CHECK(counter.draws==1 && a.viewsNeedDisplay);
        NSEnableScreenUpdates();[a display];CHECK(counter.draws==1);
        NSEnableScreenUpdates();[a display];CHECK(counter.draws==2);
        NSDisableScreenUpdates();[a display];CHECK(counter.draws==2);
        [NSRunLoop.currentRunLoop runUntilDate:[NSDate dateWithTimeIntervalSinceNow:1.05]];
        [a display];CHECK(counter.draws==3);NSEnableScreenUpdates();[counter removeFromSuperview];
        CHECK(!a.representedURL && [a.representedFilename isEqual:@""]);
        [a setTitleWithRepresentedFilename:@"/tmp/Mine film.mov"];
        CHECK([a.title isEqual:@"Mine film.mov"] && [a.representedFilename isEqual:@"/tmp/Mine film.mov"] && a.representedURL.isFileURL);
        a.representedURL=[NSURL URLWithString:@"https://example.invalid/stream"];
        CHECK([a.representedURL.absoluteString isEqual:@"https://example.invalid/stream"] && [a.representedFilename isEqual:@""]);
        a.representedFilename=@"";CHECK(!a.representedURL);
        [a setFrameOrigin:NSMakePoint(13,-7)];
        NSRect screenRect=[a convertRectToScreen:NSMakeRect(-2,4,9,11)];
        CHECK(NSEqualRects(screenRect,NSMakeRect(11,-3,9,11)));
        CHECK(NSEqualRects([a convertRectFromScreen:screenRect],NSMakeRect(-2,4,9,11)));
        NSPoint screenPoint = [a convertPointToScreen:NSMakePoint(-2,4)];
        CHECK(NSEqualPoints(screenPoint, screenRect.origin));
        CHECK(NSEqualPoints([a convertPointFromScreen:screenPoint], NSMakePoint(-2,4)));
        CHECK(a.restorable && !b.restorable);
        a.restorable=NO;a.styleMask=NSWindowStyleMaskTitled;CHECK(!a.restorable);
        a.styleMask=NSWindowStyleMaskTitled|NSWindowStyleMaskResizable;
        [a useOptimizedDrawing:YES];
        a.minSize=NSMakeSize(40,30);a.contentMinSize=NSMakeSize(65,45);
        CHECK(NSEqualSizes(a.minSize,NSMakeSize(65,73)));
        [a setContentSize:NSMakeSize(20,10)];CHECK(NSEqualSizes(a.contentLayoutRect.size,NSMakeSize(65,45)));
        [a setFrame:NSMakeRect(3,4,20,38) display:NO];CHECK(NSWidth(a.frame)==20);
        a.contentMinSize=NSZeroSize;
        NSRect aligned=[a.contentView backingAlignedRect:NSMakeRect(-.3,.3,2.1,1.8) options:NSAlignAllEdgesNearest];
        CHECK(NSEqualRects(aligned,NSMakeRect(-.5,.5,2.5,1.5)));
        aligned=[a.contentView backingAlignedRect:NSMakeRect(.1,.1,1.1,1.1) options:NSAlignMinXOutward|NSAlignWidthOutward|NSAlignMinYOutward|NSAlignMaxYOutward];
        CHECK(NSEqualRects(aligned,NSMakeRect(0,0,1.5,1.5)));
        NSApplication *app=NSApplication.sharedApplication;
        NSMenu *menu=[[[NSMenu alloc] initWithTitle:@"Windows"] autorelease];app.windowsMenu=menu;
        a.title=@"One";b.title=@"Two";CHECK(menu.numberOfItems==2);
        NSMenuItem *item=[menu itemWithTitle:@"One"];CHECK(item.target==a);
        [app addWindowsItem:a title:@"duplicate" filename:NO];CHECK(menu.numberOfItems==2);
        a.title=@"Renamed";CHECK([menu itemWithTitle:@"Renamed"]==item);
        [menu performActionForItemAtIndex:[menu indexOfItem:item]];CHECK(((MenuWindow *)a).menuActions==1);
        a.excludedFromWindowsMenu=YES;CHECK(menu.numberOfItems==1 && ![menu itemWithTitle:@"Renamed"]);
        a.excludedFromWindowsMenu=NO;CHECK(menu.numberOfItems==2);
        NSMenu *replacement=[[[NSMenu alloc] initWithTitle:@"Other"] autorelease];app.windowsMenu=replacement;
        CHECK(!menu.numberOfItems && replacement.numberOfItems==2);
        NSString *name=[@"mine-window-" stringByAppendingString:NSUUID.UUID.UUIDString];
        @try {
            CHECK([a setFrameAutosaveName:name] && [a.frameAutosaveName isEqual:name]);
            CHECK(![b setFrameAutosaveName:name] && !b.frameAutosaveName.length);
            NSRect saved=NSMakeRect(10,20,160,90);[a setFrame:saved display:NO];
            CHECK(![b setFrameUsingName:name] && [b setFrameUsingName:name force:YES] && NSEqualRects(b.frame,saved));
            NSString *descriptor=a.stringWithSavedFrame;
            [a setFrame:NSMakeRect(0,0,20,20) display:NO];[a setFrameFromString:descriptor];CHECK(NSEqualRects(a.frame,saved));
            [a setFrameFromString:@"broken frame"];CHECK(NSEqualRects(a.frame,saved));
            CHECK([a setFrameAutosaveName:@""] && [b setFrameAutosaveName:name]);
            MotionView *view=[[[MotionView alloc] initWithFrame:NSMakeRect(0,0,160,90)] autorelease];a.contentView=view;
            NSEvent *motion=[NSEvent mouseEventWithType:NSEventTypeMouseMoved location:NSMakePoint(10,10) modifierFlags:0 timestamp:1
                windowNumber:a.windowNumber context:nil eventNumber:1 clickCount:0 pressure:0];
            CHECK(!a.acceptsMouseMovedEvents);[a sendEvent:motion];CHECK(view.moves==0);
            a.acceptsMouseMovedEvents=YES;[a sendEvent:motion];CHECK(view.moves==1);
            a.acceptsMouseMovedEvents=NO;[a sendEvent:motion];CHECK(view.moves==1);
            NSButton *hover=[[[NSButton alloc] initWithFrame:NSMakeRect(0,0,20,20)] autorelease];hover.title=@"";
            ((NSButtonCell *)hover.cell).showsBorderOnlyWhileMouseInside=YES;[view addSubview:hover];
            CHECK(borderPixel(hover)==0);[a sendEvent:motion];CHECK((borderPixel(hover)>>24)==255);
            NSEvent *outside=[NSEvent mouseEventWithType:NSEventTypeMouseMoved location:NSMakePoint(100,30) modifierFlags:0 timestamp:2
                windowNumber:a.windowNumber context:nil eventNumber:2 clickCount:0 pressure:0];
            [a sendEvent:outside];CHECK(borderPixel(hover)==0);
            [a close];[b close];CHECK(!replacement.numberOfItems);
        } @finally {
            [NSWindow removeFrameUsingName:name];[a setFrameAutosaveName:@""];[b setFrameAutosaveName:@""];app.windowsMenu=nil;
        }
    }
    puts("window-state:restoration opt-out real autosave collision menu lifecycle and mouse motion policy");return 0;
}
