/* SPDX-License-Identifier: MIT -- authored in-process tracker regression.
 * FakeSession skips ONLY host presentation. Menu/model/events/drawing/dispatch
 * are production candidate code. This is not a compositor-visibility test. */
#import <AppKit/AppKit.h>
#import "../../../src/frameworks/AppKit/AppKitPrivate.h"
#import "../../../src/frameworks/AppKit/MineMenuSession.h"
#include <stdio.h>
#include <math.h>
#include <stdlib.h>
#include <string.h>
static int checks;
#define CHECK(x) do{++checks;if(!(x)){fprintf(stderr,"menu check%d line%d: %s\n",checks,__LINE__,#x);exit(1);}}while(0)
@interface TestScreen:NSScreen @end
@implementation TestScreen
- (NSRect)frame{return NSMakeRect(0,0,400,220);}
- (NSRect)visibleFrame{return self.frame;}
- (CGFloat)backingScaleFactor{return 1;}
@end
@interface TestWindow:NSWindow @end
@implementation TestWindow
- (BOOL)isVisible{return YES;}
- (NSScreen *)screen{return [[[TestScreen alloc] init] autorelease];}
- (void)orderFront:(id)sender{}
- (void)orderOut:(id)sender{mineMenuOwnerHidden(self);}
- (void)display{}
@end
@interface TargetView:NSView { @public int actions;id sender;int validation; }
@end
@implementation TargetView
- (BOOL)acceptsFirstResponder{return YES;}
- (void)menuAction:(id)item{actions++;sender=item;}
- (BOOL)validateMenuItem:(NSMenuItem *)item{validation++;return item.tag!=99;}
@end
@interface MenuApplication : NSApplication {
@public
    NSUInteger executions;
}
- (void)executeCommand:(id)sender;
@end
@implementation MenuApplication
- (void)executeCommand:(id)sender { (void)sender; ++executions; }
- (BOOL)validateMenuItem:(NSMenuItem *)item {
    return [super validateMenuItem:item] && item.tag != 99;
}
@end
@interface CustomControl:NSControl { @public int downs,drags,ups,keys;unsigned lastKey; }
@end
@implementation CustomControl
- (void)drawRect:(NSRect)rect{[[NSColor colorWithSRGBRed:1 green:0 blue:0 alpha:1] setFill];NSRectFill(self.bounds);}
- (void)mouseDown:(NSEvent *)event{downs++;}
- (void)mouseDragged:(NSEvent *)event{drags++;}
- (void)mouseUp:(NSEvent *)event{ups++;}
- (void)keyDown:(NSEvent *)event{keys++;lastKey=event.keyCode;}
@end
@interface Recorder:NSObject<NSMenuDelegate>{@public NSMutableArray *events;int prepares,opens,closes,highlights;BOOL dynamic,throwOnPrepare;NSMenu *replaceOnPrepare;}
@end
@implementation Recorder
- (instancetype)init{if((self=[super init]))events=[NSMutableArray new];return self;}
- (void)menuNeedsUpdate:(NSMenu *)menu{prepares++;if(throwOnPrepare)@throw [NSException exceptionWithName:NSInvalidArgumentException reason:@"authored prepare failure" userInfo:nil];if(replaceOnPrepare)NSApp.mainMenu=replaceOnPrepare;[events addObject:[menu.title stringByAppendingString:@":prepare"]];if(dynamic&&![menu itemWithTitle:@"Dynamic"])[menu addItemWithTitle:@"Dynamic" action:@selector(menuAction:) keyEquivalent:@""];}
- (void)menuWillOpen:(NSMenu *)menu{opens++;[events addObject:[menu.title stringByAppendingString:@":open"]];}
- (void)menuDidClose:(NSMenu *)menu{closes++;[events addObject:[menu.title stringByAppendingString:@":close"]];}
- (void)menu:(NSMenu *)menu willHighlightItem:(NSMenuItem *)item{highlights++;}
- (void)dealloc{[events release];[super dealloc];}
@end
@interface TestSession:MineMenuSession @end
@implementation TestSession
- (BOOL)presentPanel:(MineMenuPanel *)panel{return YES;}
@end
@interface ModalTarget : NSObject { @public MineMenuSession *session;NSArray *oldPanels;NSWindow *owner;int entries,timers; }
- (void)openModal:(id)sender;
@end
@implementation ModalTarget
- (void)finishModal:(NSTimer *)timer {
 CHECK(!session.active&&session.panels.count==0);for(MineMenuPanel *p in oldPanels)CHECK(p.menuSession==nil);timers++;[NSApp stopModalWithCode:73];
}
- (void)openModal:(id)sender {
 entries++;CHECK(!session.active&&session.panels.count==0);for(MineMenuPanel *p in oldPanels)CHECK(p.menuSession==nil);CHECK(NSApp.keyWindow==owner&&NSApp.mainWindow==owner);
 TestWindow *modal=[[TestWindow alloc]initWithContentRect:NSMakeRect(0,0,100,60) styleMask:NSWindowStyleMaskTitled backing:NSBackingStoreBuffered defer:YES];modal.releasedWhenClosed=NO;
 NSTimer *timer=[NSTimer timerWithTimeInterval:.002 target:self selector:@selector(finishModal:) userInfo:nil repeats:NO];[NSRunLoop.currentRunLoop addTimer:timer forMode:NSModalPanelRunLoopMode];
 CHECK([NSApp runModalForWindow:modal]==73);CHECK(timers==1&&NSApp.modalWindow==nil);[modal release];
}
@end
static NSMenuItem *leaf(NSMenu *m,NSString *title,NSInteger tag){NSMenuItem *i=[m addItemWithTitle:title action:@selector(menuAction:) keyEquivalent:@""];i.tag=tag;return i;}
static NSEvent *key(NSWindow *w,unsigned code,NSString *chars,NSUInteger flags){return [NSEvent keyEventWithType:NSEventTypeKeyDown location:NSZeroPoint modifierFlags:flags timestamp:0 windowNumber:w.windowNumber context:nil characters:chars charactersIgnoringModifiers:chars isARepeat:NO keyCode:code];}
static void press(NSWindow *owner,unsigned code){[NSApp sendEvent:key(owner,code,@"",0)];}
static NSEvent *mouse(MineMenuPanel *p,NSPoint flipped,NSEventType type){return [NSEvent mouseEventWithType:type location:NSMakePoint(flipped.x,NSHeight(p.frame)-flipped.y) modifierFlags:0 timestamp:0 windowNumber:p.windowNumber context:nil eventNumber:1 clickCount:1 pressure:1];}
static uint32_t *paint(MineMenuPanel *p,int scale){NSUInteger width=ceil(NSWidth(p.frame)*scale),height=ceil(NSHeight(p.frame)*scale);uint32_t *pixels=calloc(width*height,4);CHECK(pixels);NSGraphicsContext *old=[NSGraphicsContext.currentContext retain];NSGraphicsContext *c=[NSGraphicsContext mineContextWithPixels:pixels width:width height:height backingScale:scale];[NSGraphicsContext setCurrentContext:c];[p.contentView mineDrawTreeInContext:c];[NSGraphicsContext setCurrentContext:old];[old release];/* Context owns its original buffer through pool drain. */uint32_t *copy=malloc(width*height*4);CHECK(copy);memcpy(copy,pixels,width*height*4);return copy;}
static void stateColumn(TestWindow *owner) {
 NSMenu *menu=[[[NSMenu alloc]initWithTitle:@"state"]autorelease];menu.autoenablesItems=NO;
 NSMenuItem *item=[menu addItemWithTitle:@"A menu state column label" action:NULL keyEquivalent:@""];item.state=1;
 CHECK(menu.showsStateColumn);TestSession *session=[[TestSession alloc]initWithMenu:menu owner:owner];CHECK([session beginAtRect:NSZeroRect event:nil]);MineMenuPanel *panel=session.panels[0];CGFloat expanded=panel.frame.size.width;
 for(int scale=1;scale<=2;++scale) {
  size_t bytes=(size_t)ceil(NSWidth(panel.frame)*scale)*(size_t)ceil(NSHeight(panel.frame)*scale)*4;
  uint32_t *checked=paint(panel,scale);item.state=0;uint32_t *plain=paint(panel,scale);CHECK(memcmp(checked,plain,bytes));free(checked);free(plain);
  menu.showsStateColumn=NO;item.state=1;checked=paint(panel,scale);item.state=0;plain=paint(panel,scale);CHECK(!memcmp(checked,plain,bytes));free(checked);free(plain);
  menu.showsStateColumn=YES;item.state=1;
 }
 [session cancel];[session release];menu.showsStateColumn=NO;
 session=[[TestSession alloc]initWithMenu:menu owner:owner];CHECK([session beginAtRect:NSZeroRect event:nil]);CHECK(expanded-[session.panels[0] frame].size.width==20);CHECK(item.state==1);[session cancel];[session release];
}
static void menuLookup(void) {
 NSMenu *menu=[[[NSMenu alloc]initWithTitle:@"Lookup"]autorelease];
 CHECK(!menu.identifier);
 NSMutableString *identifier=[NSMutableString stringWithString:@"authored.menu"];
 menu.identifier=identifier;[identifier appendString:@".changed"];
 CHECK([menu.identifier isEqual:@"authored.menu"]);
 NSMenu *menuCopy=[[menu copy]autorelease];CHECK([menuCopy.identifier isEqual:menu.identifier]);
 NSData *archive=[NSKeyedArchiver archivedDataWithRootObject:menu requiringSecureCoding:NO error:NULL];
 NSKeyedUnarchiver *reader=[[[NSKeyedUnarchiver alloc]initForReadingFromData:archive error:NULL]autorelease];reader.requiresSecureCoding=NO;
 NSMenu *decoded=[reader decodeObjectForKey:@"root"];CHECK([decoded.identifier isEqual:@"authored.menu"]);[reader finishDecoding];
 menu.identifier=nil;CHECK(!menu.identifier);
 NSObject *first=[[[NSObject alloc]init]autorelease],*second=[[[NSObject alloc]init]autorelease];
 CHECK([menu indexOfItemWithTarget:first andAction:NULL]==-1);
 NSMenuItem *a=[menu addItemWithTitle:@"A" action:@selector(menuAction:) keyEquivalent:@""];a.target=first;a.enabled=NO;a.hidden=YES;
 NSMenuItem *b=[menu addItemWithTitle:@"B" action:@selector(openModal:) keyEquivalent:@""];b.target=first;
 NSMenuItem *c=[menu addItemWithTitle:@"C" action:@selector(menuAction:) keyEquivalent:@""];
 CHECK([menu indexOfItemWithTarget:first andAction:@selector(menuAction:)]==0);
 CHECK([menu indexOfItemWithTarget:first andAction:@selector(openModal:)]==1);
 CHECK([menu indexOfItemWithTarget:first andAction:NULL]==0);
 CHECK([menu indexOfItemWithTarget:nil andAction:@selector(menuAction:)]==2);
 CHECK([menu indexOfItemWithTarget:nil andAction:NULL]==2);
 CHECK([menu indexOfItemWithTarget:second andAction:NULL]==-1);
 NSMenu *nested=[[[NSMenu alloc]initWithTitle:@"Nested"]autorelease];
 NSMenuItem *deep=[nested addItemWithTitle:@"Deep" action:@selector(menuAction:) keyEquivalent:@""];deep.target=second;
 c.submenu=nested;
 CHECK([menu indexOfItemWithTarget:second andAction:@selector(menuAction:)]==-1);
 CHECK([nested indexOfItemWithTarget:second andAction:@selector(menuAction:)]==0);
}
static void applicationMenuValidation(void) {
    NSMenu *menu = [[[NSMenu alloc] initWithTitle:@"Commands"] autorelease];
    MenuApplication *target = (MenuApplication *)NSApp;
    NSMenuItem *item = [menu addItemWithTitle:@"Execute" action:@selector(executeCommand:) keyEquivalent:@""];
    item.target = target;
    [menu update];
    CHECK(item.enabled && target->executions == 0);
    item.tag = 99;
    [menu update];
    CHECK(!item.enabled && target->executions == 0);
    item.tag = 0;
    [menu update];
    CHECK(item.enabled && target->executions == 0);
    [menu performActionForItemAtIndex:0];
    CHECK(target->executions == 1);
}
int main(void){@autoreleasepool{
 menuLookup();
 [MenuApplication sharedApplication];[NSApp setActivationPolicy:NSApplicationActivationPolicyRegular];TestWindow *owner=[[TestWindow alloc] initWithContentRect:NSMakeRect(10,20,320,180) styleMask:NSWindowStyleMaskTitled backing:NSBackingStoreBuffered defer:YES];owner.releasedWhenClosed=NO;
 TargetView *target=[[[TargetView alloc] initWithFrame:NSMakeRect(0,0,320,180)] autorelease];owner.contentView=target;CHECK([owner makeFirstResponder:target]);[owner makeKeyWindow];[owner makeMainWindow];CHECK(NSApp.keyWindow==owner&&NSApp.mainWindow==owner);
 applicationMenuValidation();
 stateColumn(owner);
 // Function-key event identifiers need readable labels independent of a PUA
 // font, while the original key still matches and dispatches exactly once.
 NSMenu *shortcuts=[[[NSMenu alloc]initWithTitle:@"Shortcuts"]autorelease];
 NSMenuItem *navigation=[shortcuts addItemWithTitle:@"Navigate" action:@selector(menuAction:) keyEquivalent:@""];navigation.target=target;
 const unichar codes[]={0xf700,0xf701,0xf702,0xf703,0xf729,0xf72b,0xf72c,0xf72d,0xf704,0xf726};
 NSArray *labels=@[@"↑",@"↓",@"←",@"→",@"↖",@"↘",@"⇞",@"⇟",@"F1",@"F35"];
 for(NSUInteger i=0;i<sizeof(codes)/sizeof(*codes);i++) {
  NSString *raw=[NSString stringWithCharacters:&codes[i] length:1];navigation.keyEquivalent=raw;navigation.keyEquivalentModifierMask=NSEventModifierFlagCommand;
  CHECK([mineMenuShortcutTitle(navigation) isEqual:[@"⌘" stringByAppendingString:labels[i]]]);
  CHECK([navigation.keyEquivalent isEqual:raw]&&navigation.keyEquivalentModifierMask==NSEventModifierFlagCommand);
 }
 unichar arrow=0xf703;NSString *raw=[NSString stringWithCharacters:&arrow length:1];navigation.keyEquivalent=raw;
 CHECK([shortcuts performKeyEquivalent:key(owner,124,raw,NSEventModifierFlagCommand)]&&target->actions==1&&target->sender==navigation);target->actions=0;target->sender=nil;
 navigation.keyEquivalent=@"L";navigation.keyEquivalentModifierMask=NSEventModifierFlagCommand;CHECK([mineMenuShortcutTitle(navigation) isEqual:@"⇧⌘L"]);
 navigation.keyEquivalent=@"";CHECK([mineMenuShortcutTitle(navigation) isEqual:@""]);
 // A user shortcut must change both the displayed chord and real dispatch,
 // without losing the authored shortcut when the preference is removed.
 NSUserDefaults *defaults=NSUserDefaults.standardUserDefaults;
 NSDictionary *savedArgumentDomain=[defaults volatileDomainForName:NSArgumentDomain];
 BOOL savedUserKeys=NSMenuItem.usesUserKeyEquivalents;
 NSMutableDictionary *arguments=[[savedArgumentDomain mutableCopy]autorelease];
 arguments[@"NSUserKeyEquivalents"]=@{@"Navigate":@"^~$n"};
 [defaults setVolatileDomain:arguments forName:NSArgumentDomain];
 [NSNotificationCenter.defaultCenter postNotificationName:NSUserDefaultsDidChangeNotification object:defaults];NSMenuItem.usesUserKeyEquivalents=YES;
 navigation.keyEquivalent=@"k";navigation.keyEquivalentModifierMask=NSEventModifierFlagCommand;
 CHECK([navigation.userKeyEquivalent isEqual:@"n"] && [navigation.keyEquivalent isEqual:@"n"] &&
       navigation.keyEquivalentModifierMask==(NSEventModifierFlagControl|NSEventModifierFlagOption|NSEventModifierFlagShift));
 CHECK([mineMenuShortcutTitle(navigation) isEqual:@"⌃⌥⇧N"]);
 CHECK(![shortcuts performKeyEquivalent:key(owner,40,@"k",NSEventModifierFlagCommand)]);
 CHECK([shortcuts performKeyEquivalent:key(owner,45,@"n",NSEventModifierFlagControl|NSEventModifierFlagOption|NSEventModifierFlagShift)]&&target->actions==1);target->actions=0;target->sender=nil;
 NSMenuItem.usesUserKeyEquivalents=NO;
 CHECK([navigation.keyEquivalent isEqual:@"k"] && navigation.keyEquivalentModifierMask==NSEventModifierFlagCommand && [navigation.userKeyEquivalent isEqual:@"n"]);
 CHECK([shortcuts performKeyEquivalent:key(owner,40,@"k",NSEventModifierFlagCommand)]&&target->actions==1);target->actions=0;target->sender=nil;
 NSMenuItem.usesUserKeyEquivalents=YES;
 arguments[@"NSUserKeyEquivalents"]=@{@"Navigate":@""};[defaults setVolatileDomain:arguments forName:NSArgumentDomain];
 [NSNotificationCenter.defaultCenter postNotificationName:NSUserDefaultsDidChangeNotification object:defaults];
 CHECK(!navigation.keyEquivalent.length && ![mineMenuShortcutTitle(navigation) length] && ![shortcuts performKeyEquivalent:key(owner,40,@"k",NSEventModifierFlagCommand)]);
 [defaults setVolatileDomain:savedArgumentDomain forName:NSArgumentDomain];
 [NSNotificationCenter.defaultCenter postNotificationName:NSUserDefaultsDidChangeNotification object:defaults];NSMenuItem.usesUserKeyEquivalents=savedUserKeys;
 CHECK([navigation.keyEquivalent isEqual:@"k"] && navigation.keyEquivalentModifierMask==NSEventModifierFlagCommand);
 NSMenu *root=[[[NSMenu alloc] initWithTitle:@"Root"] autorelease],*a=[[[NSMenu alloc] initWithTitle:@"A"] autorelease],*b=[[[NSMenu alloc] initWithTitle:@"B"] autorelease];
 Recorder *rd=[[[Recorder alloc] init] autorelease],*ad=[[[Recorder alloc] init] autorelease],*bd=[[[Recorder alloc] init] autorelease];ad->dynamic=YES;root.delegate=rd;a.delegate=ad;b.delegate=bd;
 NSMenuItem *disabled=leaf(root,@"Disabled",99),*hidden=leaf(root,@"Hidden",1);hidden.hidden=YES;[root addItem:NSMenuItem.separatorItem];NSMenuItem *sub=[root addItemWithTitle:@"Submenu" action:NULL keyEquivalent:@""];sub.submenu=a;NSMenuItem *sub2=[a addItemWithTitle:@"Nested" action:NULL keyEquivalent:@""];sub2.submenu=b;NSMenuItem *chosen=leaf(b,@"Real leaf",2);CHECK(!sub.parentItem&&sub2.parentItem==sub&&chosen.parentItem==sub2);sub.submenu=nil;CHECK(!sub2.parentItem);sub.submenu=a;CHECK(sub2.parentItem==sub);
 NSMenuItem *icon=leaf(root,@"Icon and shortcut",3);icon.state=NSControlStateValueMixed;icon.keyEquivalent=@"k";uint32_t magenta[4]={0xffff00ff,0xffff00ff,0xffff00ff,0xffff00ff};icon.image=[NSImage mineImageWithPremultipliedPixels:magenta width:2 height:2];CHECK(icon.image);NSApp.mainMenu=root;
 NSAutoreleasePool *firstPool=[NSAutoreleasePool new];TestSession *s=[[TestSession alloc] initWithMenu:root owner:owner];CHECK([s beginAtRect:NSMakeRect(250,180,60,20) event:nil]);CHECK(s.active&&s.panels.count==1&&rd->prepares==1&&rd->opens==1&&!disabled.enabled);CHECK(NSApp.keyWindow==owner&&NSApp.mainWindow==owner);MineMenuPanel *p=s.panels[0];CHECK(!p.canBecomeKeyWindow&&!p.canBecomeMainWindow);CHECK(p.trackedItems.count==4&&[p.trackedItems indexOfObjectIdenticalTo:hidden]==NSNotFound);CHECK(p.popupOptions.anchor_x==250&&p.popupOptions.anchor_y==(int)(NSHeight(owner.frame)-200));CHECK(p.popupOptions.flags==MINE_POPUP_GRAB);CHECK(mineMenuFocusOwner(p)==owner&&mineMenuTracksFocus(p)&&mineMenuTracksFocus(owner));
 for(int scale=1;scale<=2;scale++){uint32_t *pixels=paint(p,scale);NSUInteger n=(NSUInteger)ceil(NSWidth(p.frame)*scale)*(NSUInteger)ceil(NSHeight(p.frame)*scale),count=0;for(NSUInteger i=0;i<n;i++)count+=pixels[i]==0xffff00ff;CHECK(count>=200*(NSUInteger)scale*scale);free(pixels);}
 press(owner,125);CHECK(p.highlightedIndex==2);press(owner,124);CHECK(s.panels.count==2&&ad->prepares==1&&ad->opens==1&&[a itemWithTitle:@"Dynamic"]);MineMenuPanel *pa=s.panels.lastObject;CHECK(pa.popupParent==p&&pa.highlightedIndex==0);struct mine_window_event configured={0};configured.kind=MINE_WIN_RESIZE;configured.flags=MINE_WINDOW_FLAG_POPUP;configured.x=-157;configured.y=25;configured.width=160;configured.height=50;[pa mineReceiveHostEvent:&configured];CHECK(pa.cascadeLeft&&pa.frame.origin.x==p.frame.origin.x-157&&pa.frame.origin.y==NSMaxY(p.frame)-75);press(owner,124);CHECK(s.panels.count==3&&bd->prepares==1&&bd->opens==1);MineMenuPanel *pb=s.panels.lastObject;CHECK(pb.popupParent==pa&&pb.highlightedIndex==0);CHECK(pb.popupOptions.anchor==MINE_POPUP_TOP_LEFT&&pb.popupOptions.gravity==MINE_POPUP_BOTTOM_LEFT);CHECK(NSApp.keyWindow==owner&&NSApp.mainWindow==owner);press(owner,36);CHECK(!s.active&&s.selected&&target->actions==1&&target->sender==chosen);CHECK(rd->closes==1&&ad->closes==1&&bd->closes==1);CHECK(owner.firstResponder==target);CHECK(NSApp.keyWindow==owner&&NSApp.mainWindow==owner);[s release];
 [firstPool drain];
 // Opened snapshots retain item identity, but removed items cannot dispatch.
 s=[[TestSession alloc] initWithMenu:b owner:owner];CHECK([s beginAtRect:NSZeroRect event:nil]);press(owner,125);[b removeItem:chosen];CHECK(!chosen.parentItem);press(owner,36);CHECK(!s.active&&!s.selected&&target->actions==1);[s release];[b addItem:chosen];
 // Replacing the actual main menu closes exactly once and rejects old events.
 s=[[TestSession alloc] initWithMenu:root owner:owner];CHECK([s beginAtRect:NSZeroRect event:nil]);int close=rd->closes;NSApp.mainMenu=b;CHECK(!s.active&&rd->closes==close+1);press(owner,36);CHECK(target->actions==1);[s release];NSApp.mainMenu=root;
 // Delegate replacement/exception before willOpen cannot retain an invisible grab.
 s=[[TestSession alloc] initWithMenu:root owner:owner];rd->replaceOnPrepare=b;int opened=rd->opens;CHECK(![s beginAtRect:NSZeroRect event:nil]);CHECK(!s.active&&s.panels.count==0&&rd->opens==opened);rd->replaceOnPrepare=nil;[s release];NSApp.mainMenu=root;
 s=[[TestSession alloc] initWithMenu:root owner:owner];rd->throwOnPrepare=YES;BOOL caught=NO;@try{[s beginAtRect:NSZeroRect event:nil];}@catch(NSException *e){caught=YES;}CHECK(caught&&!s.active&&s.panels.count==0);rd->throwOnPrepare=NO;[s release];
 // Pointer hover opens a real submenu; left/back closes descendants only.
 s=[[TestSession alloc] initWithMenu:root owner:owner];CHECK([s beginAtRect:NSZeroRect event:nil]);p=s.panels[0];NSRect row=[p rectForItemAtIndex:2];[NSApp sendEvent:[NSEvent enterExitEventWithType:NSEventTypeMouseEntered location:NSMakePoint(50,NSHeight(p.frame)-NSMidY(row)) modifierFlags:0 timestamp:0 windowNumber:p.windowNumber context:nil eventNumber:1 trackingNumber:0 userData:NULL]];CHECK(s.panels.count==2);press(owner,123);CHECK(s.active&&s.panels.count==1);press(owner,53);CHECK(!s.active&&target->actions==1);[s release];
 // Long menus scroll without losing keyboard identity or dispatching twice.
 NSMenu *longMenu=[[[NSMenu alloc] initWithTitle:@"Long"] autorelease];for(int i=0;i<100;i++)leaf(longMenu,[NSString stringWithFormat:@"Row %03d",i],i+1);
 s=[[TestSession alloc] initWithMenu:longMenu owner:owner];CHECK([s beginAtRect:NSZeroRect event:nil]);p=s.panels[0];CHECK(NSHeight(p.frame)<=208);press(owner,119);CHECK(p.highlightedIndex==99&&p.scrollOffset>0);press(owner,115);CHECK(p.highlightedIndex==0&&p.scrollOffset==0);for(int i=0;i<12;i++)press(owner,125);CHECK(p.highlightedIndex==12&&p.scrollOffset>0);[NSApp sendEvent:key(owner,53,@"",0)];CHECK(!s.active);[s release];
 // Public positioning geometry uses the specified item's top-left, not a center.
 s=[[TestSession alloc] initWithMenu:root owner:owner];[s positionItem:icon];CHECK([s beginAtRect:NSMakeRect(50,80,1,1) event:nil]);p=s.panels[0];row=[p rectForItemAtIndex:p.highlightedIndex];CHECK(p.trackedItems[p.highlightedIndex]==icon);CHECK(p.popupOptions.offset_x+row.origin.x==0);CHECK(p.popupOptions.offset_y+p.popupOptions.anchor_height+row.origin.y==0);[s cancel];[s release];
 // A custom row preserves the actual view/control, variable height and responder.
 NSView *former=[[[NSView alloc] initWithFrame:NSMakeRect(0,0,300,200)] autorelease],*custom=[[[NSView alloc] initWithFrame:NSMakeRect(20,30,180,70)] autorelease];NSView *before=[[[NSView alloc] initWithFrame:NSZeroRect] autorelease],*after=[[[NSView alloc] initWithFrame:NSZeroRect] autorelease];[former addSubview:before];[former addSubview:custom];[former addSubview:after];NSRect originalFrame=custom.frame,originalBounds=custom.bounds;
 CustomControl *control=[[[CustomControl alloc] initWithFrame:NSMakeRect(25,10,60,20)] autorelease];[custom addSubview:control];NSMenu *customMenu=[[[NSMenu alloc] initWithTitle:@"Custom"] autorelease];leaf(customMenu,@"Before",1);NSMenuItem *customItem=leaf(customMenu,@"SHOULD NOT BE DRAWN",2);customItem.view=custom;customItem.state=1;customItem.image=icon.image;leaf(customMenu,@"After",3);
 s=[[TestSession alloc] initWithMenu:customMenu owner:owner];CHECK([s beginAtRect:NSZeroRect event:nil]);p=s.panels[0];CHECK(customItem.view==custom&&custom.superview!=former&&control.window==p);CHECK([p rectForItemAtIndex:1].size.height==70&&[p rectForItemAtIndex:2].origin.y-[p rectForItemAtIndex:1].origin.y==70);CHECK([former.subviews indexOfObjectIdenticalTo:custom]==NSNotFound);CHECK(NSApp.keyWindow==owner&&NSApp.mainWindow==owner);
 for(int scale=1;scale<=2;scale++){uint32_t *pixels=paint(p,scale);NSUInteger count=0,magentaCount=0,n=(NSUInteger)ceil(NSWidth(p.frame)*scale)*(NSUInteger)ceil(NSHeight(p.frame)*scale);for(NSUInteger i=0;i<n;i++){count+=pixels[i]==0xffff0000;magentaCount+=pixels[i]==0xffff00ff;}CHECK(count>=1000*(NSUInteger)scale*scale&&magentaCount==0);free(pixels);}
 NSRect controlRect=[control convertRect:control.bounds toView:p.contentView];NSPoint controlPoint=NSMakePoint(NSMidX(controlRect),NSMidY(controlRect));[NSApp sendEvent:mouse(p,controlPoint,NSEventTypeLeftMouseDown)];CHECK(control->downs==1&&p.firstResponder==control);[NSApp sendEvent:mouse(p,NSMakePoint(NSWidth(p.frame)-10,controlPoint.y),NSEventTypeLeftMouseDragged)];[NSApp sendEvent:mouse(p,NSMakePoint(NSWidth(p.frame)-10,controlPoint.y),NSEventTypeLeftMouseUp)];CHECK(control->drags==1&&control->ups==1&&s.active&&target->actions==1);press(owner,124);CHECK(control->keys==1&&control->lastKey==124&&s.active);[NSApp sendEvent:key(owner,6,@"z",0)];CHECK(control->keys==2&&control->lastKey==6);press(owner,53);CHECK(!s.active&&custom.superview==former&&NSEqualRects(custom.frame,originalFrame)&&NSEqualRects(custom.bounds,originalBounds));CHECK(former.subviews[1]==custom&&owner.firstResponder==target);[s release];
 // Oversized custom views retain their full height and scroll within a clipped viewport.
 custom.frame=NSMakeRect(20,30,180,400);s=[[TestSession alloc] initWithMenu:customMenu owner:owner];CHECK([s beginAtRect:NSZeroRect event:nil]);p=s.panels[0];CHECK([p rectForItemAtIndex:1].size.height==400&&NSHeight(p.frame)<=208);press(owner,119);CHECK(p.highlightedIndex==2&&p.scrollOffset>200);CGFloat scrolled=p.scrollOffset;[NSApp sendEvent:mouse(p,NSMakePoint(20,50),NSEventTypeMouseMoved)];CHECK(p.scrollOffset==scrolled&&s.active);[s cancel];CHECK(custom.superview==former&&custom.frame.size.height==400);[s release];custom.frame=originalFrame;
 // Explicit owner gate: another app-modal window blocks both begin/actions.
 TestWindow *modal=[[TestWindow alloc] initWithContentRect:NSMakeRect(0,0,100,100) styleMask:NSWindowStyleMaskTitled backing:NSBackingStoreBuffered defer:YES];modal.releasedWhenClosed=NO;NSModalSession token=[NSApp beginModalSessionForWindow:modal];s=[[TestSession alloc] initWithMenu:root owner:owner];CHECK(![s beginAtRect:NSZeroRect event:nil]&&!s.active);[s release];[NSApp endModalSession:token];[owner makeKeyWindow];[owner makeMainWindow];
 s=[[TestSession alloc] initWithMenu:root owner:owner];CHECK([s beginAtRect:NSZeroRect event:nil]);token=[NSApp beginModalSessionForWindow:modal];[NSApp sendEvent:key(modal,36,@"",0)];CHECK(!s.active&&target->actions==1);[NSApp endModalSession:token];[s release];[modal release];[owner makeKeyWindow];[owner makeMainWindow];
 // Modal actions run only after tracking/old popup ownership is fully closed.
 NSMenu *modalMenu=[[[NSMenu alloc]initWithTitle:@"Modal action"]autorelease];NSMenu *modalSub=[[[NSMenu alloc]initWithTitle:@"Modal child"]autorelease];NSMenuItem *modalLink=[modalMenu addItemWithTitle:@"Child" action:NULL keyEquivalent:@""];modalLink.submenu=modalSub;ModalTarget *modalTarget=[[[ModalTarget alloc]init]autorelease];modalTarget->owner=owner;NSMenuItem *modalAction=[modalSub addItemWithTitle:@"Open modal" action:@selector(openModal:) keyEquivalent:@""];modalAction.target=modalTarget;
 s=[[TestSession alloc]initWithMenu:modalMenu owner:owner];modalTarget->session=s;CHECK([s beginAtRect:NSZeroRect event:nil]);press(owner,125);press(owner,124);modalTarget->oldPanels=[s.panels retain];CHECK(s.panels.count==2);press(owner,36);CHECK(modalTarget->entries==1&&modalTarget->timers==1&&!s.active&&s.selected);[modalTarget->oldPanels release];modalTarget->oldPanels=nil;[s release];[owner makeKeyWindow];[owner makeMainWindow];
 // Outside dismiss and owner-hide cleanup perform no actions.
 s=[[TestSession alloc] initWithMenu:root owner:owner];CHECK([s beginAtRect:NSZeroRect event:nil]);NSEvent *outside=[NSEvent mouseEventWithType:NSEventTypeLeftMouseDown location:NSZeroPoint modifierFlags:0 timestamp:0 windowNumber:owner.windowNumber context:nil eventNumber:1 clickCount:1 pressure:1];[NSApp sendEvent:outside];CHECK(!s.active&&target->actions==1);[s release];s=[[TestSession alloc] initWithMenu:root owner:owner];CHECK([s beginAtRect:NSZeroRect event:nil]);[owner orderOut:nil];CHECK(!s.active);[s release];CHECK(NSApp.keyWindow==owner&&NSApp.mainWindow==owner);NSApp.mainMenu=nil;[owner release];printf("main-menu: %d checks; authored headless nested/model/events/actions/drawing/modal/lifetime passed; host popup not exercised\n",checks);
 fflush(stdout);}return 0;}
