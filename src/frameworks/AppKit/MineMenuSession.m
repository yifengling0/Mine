/* SPDX-License-Identifier: MIT -- independently authored menu tracker/presenter. */
#import "../Foundation/FoundationPrivate.h"
#import "AppKitPrivate.h"
#include <sys/param.h>
#import "MineMenuSession.h"
#include <math.h>
#include <stdio.h>
static MineMenuSession *currentMenuSession;
static const CGFloat menuRowHeight=22,menuBorder=3,menuScrollBand=13;
static NSArray *visibleItems(NSMenu *menu){NSMutableArray *a=[NSMutableArray array];for(NSMenuItem *item in menu.itemArray)if(!item.hidden)[a addObject:item];return [[a copy] autorelease];}
static BOOL usable(NSMenuItem *item){return item&&!item.hidden&&!item.separatorItem&&item.enabled;}
static NSEvent *mouseEventForPanel(NSEvent *event,NSWindow *panel){
 if(event.windowNumber==panel.windowNumber||!event.window)return event;
 NSPoint point=[panel convertRectFromScreen:[event.window convertRectToScreen:(NSRect){event.locationInWindow,NSZeroSize}]].origin;
 NSEvent *copy=[NSEvent mouseEventWithType:event.type location:point modifierFlags:event.modifierFlags timestamp:event.timestamp windowNumber:panel.windowNumber context:nil eventNumber:event.eventNumber clickCount:event.clickCount pressure:event.pressure];copy.mineWaylandSerial=event.mineWaylandSerial;return copy;
}
static NSString *keyTitle(NSString *key) {
 if(key.length==1) {
  unichar c=[key characterAtIndex:0];
  // AppKit encodes navigation/function keys in the private-use range. Those
  // event characters are identifiers, not glyphs in a host text font.
  switch(c) {
  case 0xf700:return @"↑";case 0xf701:return @"↓";
  case 0xf702:return @"←";case 0xf703:return @"→";
  case 0xf729:return @"↖";case 0xf72b:return @"↘";
  case 0xf72c:return @"⇞";case 0xf72d:return @"⇟";
  }
  if(c>=0xf704&&c<=0xf726)return [NSString stringWithFormat:@"F%u",(unsigned)(c-0xf704+1)];
 }
 return key.uppercaseString;
}
NSString *mineMenuShortcutTitle(NSMenuItem *item){if(!item.keyEquivalent.length)return @"";NSMutableString *s=[NSMutableString string];NSUInteger m=item.keyEquivalentModifierMask;if(![item.keyEquivalent isEqual:item.keyEquivalent.lowercaseString])m|=NSEventModifierFlagShift;if(m&NSEventModifierFlagControl)[s appendString:@"⌃"];if(m&NSEventModifierFlagOption)[s appendString:@"⌥"];if(m&NSEventModifierFlagShift)[s appendString:@"⇧"];if(m&NSEventModifierFlagCommand)[s appendString:@"⌘"];[s appendString:keyTitle(item.keyEquivalent)];return s;}
@interface MineMenuAttachment : NSObject { @public NSView *view; __weak NSView *parent;NSRect frame,bounds;NSUInteger index; }
@end
@implementation MineMenuAttachment
- (void)dealloc{[view release];[super dealloc];}
@end
@interface MineMenuClip : NSView @end
@implementation MineMenuClip
- (BOOL)isFlipped{return YES;}
- (BOOL)mouseDownCanMoveWindow{return NO;}
@end
@interface MineMenuPanel (CustomViews)
- (CGFloat)contentHeight;
- (NSRect)rowViewport;
- (void)ensureItemVisible:(NSInteger)index;
- (NSInteger)indexAtPoint:(NSPoint)point;
- (void)attachCustomViews;
- (void)restoreCustomViews;
- (void)layoutCustomViews;
- (NSResponder *)customFirstResponder;
- (BOOL)focusCustomItem:(NSInteger)index;
@end
@interface MineMenuView : NSView
@property(assign) MineMenuPanel *panel;
@end
@interface MineMenuSession (){
 NSMenu *_root;NSWindow *_owner;NSMutableArray *_panels;NSMenuItem *_positioningItem;MineMenuPanel *_mousePanel;BOOL _active,_selected,_mainMenu,_positioning;
}
- (void)highlight:(NSInteger)index inPanel:(MineMenuPanel *)panel openSubmenu:(BOOL)open keyboard:(BOOL)keyboard;
- (void)chooseInPanel:(MineMenuPanel *)panel;
- (void)closeAfter:(NSInteger)index;
- (void)moveInPanel:(MineMenuPanel *)panel delta:(NSInteger)delta;
@end
@implementation MineMenuPanel { NSMutableArray *_attachments;MineMenuClip *_customClip; }
- (NSScreen *)screen{return self.visible?[super screen]:self.popupParent.screen;}
- (BOOL)canBecomeKeyWindow{return NO;}
- (BOOL)canBecomeMainWindow{return NO;}
- (BOOL)acceptsFirstResponder{return NO;}
- (void)mineUpdateWindowSizeLimits{} // xdg_popup has positioner constraints, no toplevel limits.
- (int)mineOpenHostWindow{return mine_window_popup_open(self.windowNumber,_popupParent.windowNumber,&_popupOptions);}
- (void)mineReceiveHostEvent:(const struct mine_window_event *)input{
 if(input->kind==MINE_WIN_CLOSE){[self.menuSession cancel];return;}
 if(input->kind==MINE_WIN_FOCUS)return; // Keyboard focus is represented by the original owner.
 if(input->kind==MINE_WIN_RESIZE&&(input->flags&MINE_WINDOW_FLAG_POPUP)){
  if([self.popupParent isKindOfClass:MineMenuPanel.class])self.cascadeLeft=input->x<0;
  NSRect p=self.popupParent.frame;NSRect f=NSMakeRect(p.origin.x+input->x,NSMaxY(p)-input->y-input->height,input->width,input->height);
  if(getenv("MINE_TRACE_MENU"))fprintf(stderr,"mine: menu configure popup=%ld parent=%ld xy=%.0f,%.0f size=%dx%d left=%d\n",(long)self.windowNumber,(long)self.popupParent.windowNumber,input->x,input->y,input->width,input->height,self.cascadeLeft);
  [self setFrame:f display:NO];[self displayIfNeeded];return;
 }
 [super mineReceiveHostEvent:input];
}
- (CGFloat)contentHeight{return [self.rowOffsets.lastObject doubleValue];}
- (NSRect)rowViewport{
 CGFloat band=[self contentHeight]>NSHeight(self.contentView.bounds)-2*menuBorder?menuScrollBand:0;
 return NSMakeRect(menuBorder,menuBorder+band,MAX(0,NSWidth(self.contentView.bounds)-2*menuBorder),MAX(0,NSHeight(self.contentView.bounds)-2*menuBorder-2*band));
}
- (NSInteger)visibleRowCount{
 NSRect viewport=[self rowViewport];NSInteger n=0;for(NSUInteger i=0;i<self.trackedItems.count;i++)if(NSIntersectsRect([self rectForItemAtIndex:i],viewport))n++;return n;
}
- (CGFloat)rowTop{return [self rowViewport].origin.y;}
- (NSRect)rectForItemAtIndex:(NSInteger)index{
 if(index<0||index>=(NSInteger)self.trackedItems.count)return NSZeroRect;
 NSRect r=[self rowViewport];r.origin.y+=[self.rowOffsets[index] doubleValue]-self.scrollOffset;r.size.height=[self.rowOffsets[index+1] doubleValue]-[self.rowOffsets[index] doubleValue];return r;
}
- (NSInteger)indexAtPoint:(NSPoint)point{
 if(!NSPointInRect(point,[self rowViewport]))return -1;
 for(NSUInteger i=0;i<self.trackedItems.count;i++)if(NSPointInRect(point,[self rectForItemAtIndex:i]))return i;return -1;
}
- (void)setScrollOffset:(CGFloat)value{
 CGFloat max=MAX(0,[self contentHeight]-NSHeight([self rowViewport]));_scrollOffset=MAX(0,MIN(value,max));[self layoutCustomViews];[self.contentView setNeedsDisplay:YES];
}
- (void)ensureItemVisible:(NSInteger)index{
 if(index<0||index>=(NSInteger)self.trackedItems.count)return;CGFloat top=[self.rowOffsets[index] doubleValue],bottom=[self.rowOffsets[index+1] doubleValue],height=NSHeight([self rowViewport]);
 if(top<self.scrollOffset||bottom-top>height)self.scrollOffset=top;else if(bottom>self.scrollOffset+height)self.scrollOffset=bottom-height;
}
- (void)attachCustomViews{
 _attachments=[NSMutableArray new];_customClip=[[MineMenuClip alloc] initWithFrame:[self rowViewport]];[self.contentView addSubview:_customClip];
 for(NSMenuItem *item in self.trackedItems){if(![item.view isKindOfClass:NSView.class])continue;NSView *v=item.view;
  for(MineMenuAttachment *old in _attachments)if(old->view==v)mineRaise(NSInvalidArgumentException,@"A view cannot occupy two visible menu rows");
  MineMenuAttachment *a=[MineMenuAttachment new];a->view=[v retain];a->parent=v.superview;a->index=[v.superview.subviews indexOfObjectIdenticalTo:v];a->frame=v.frame;a->bounds=v.bounds;[_attachments addObject:a];[a release];[_customClip addSubview:v];
 }[self layoutCustomViews];
}
- (void)layoutCustomViews{
 if(!_customClip)return;NSRect viewport=[self rowViewport];_scrollOffset=MAX(0,MIN(_scrollOffset,MAX(0,[self contentHeight]-NSHeight(viewport))));_customClip.frame=viewport;
 for(NSUInteger i=0;i<self.trackedItems.count;i++){NSMenuItem *item=self.trackedItems[i];if(![item.view isKindOfClass:NSView.class])continue;NSView *v=item.view;NSRect row=[self rectForItemAtIndex:i];row.origin.x=0;row.origin.y-=viewport.origin.y;if(!NSEqualRects(v.frame,row))v.frame=row;}
}
- (void)restoreCustomViews{
 [self makeFirstResponder:nil];
 for(MineMenuAttachment *a in _attachments){[a->view removeFromSuperview];NSView *parent=a->parent;if(parent){NSArray *children=parent.subviews;NSView *next=a->index<children.count?children[a->index]:nil;if(next)[parent addSubview:a->view positioned:NSWindowBelow relativeTo:next];else[parent addSubview:a->view];}a->view.frame=a->frame;a->view.bounds=a->bounds;}
 [_attachments release];_attachments=nil;[_customClip removeFromSuperview];[_customClip release];_customClip=nil;
}
- (NSResponder *)customFirstResponder{
 NSResponder *r=self.firstResponder;return [r isKindOfClass:NSView.class]&&[(NSView *)r isDescendantOf:_customClip]?r:nil;
}
- (BOOL)focusCustomView:(NSView *)view{
 if(view.acceptsFirstResponder&&[self makeFirstResponder:view])return YES;for(NSView *child in view.subviews)if([self focusCustomView:child])return YES;return NO;
}
- (BOOL)focusCustomItem:(NSInteger)index{
 if(index<0||index>=(NSInteger)self.trackedItems.count)return NO;id view=[self.trackedItems[index] view];return [view isKindOfClass:NSView.class]&&[self focusCustomView:view];
}
- (void)dealloc{[self restoreCustomViews];[_trackedMenu release];[_trackedItems release];[_rowOffsets release];[_popupParent release];[super dealloc];}
@end
@implementation MineMenuView
- (BOOL)isFlipped{return YES;}
- (BOOL)mouseDownCanMoveWindow{return NO;}
- (void)layout{[super layout];[self.panel layoutCustomViews];}
- (void)drawRect:(NSRect)dirty{
 MineMenuPanel *p=self.panel;NSFont *font=p.trackedMenu.font ?: [NSFont menuFontOfSize:13];
 [[NSColor colorWithCalibratedWhite:.97 alpha:1] setFill];NSRectFill(self.bounds);
 [NSColor.separatorColor setStroke];NSFrameRect(self.bounds);
 [NSGraphicsContext saveGraphicsState];
 @try{
  NSRect viewport=[p rowViewport];NSRectClip(viewport);
  for(NSUInteger i=0;i<p.trackedItems.count;i++){
   NSMenuItem *item=p.trackedItems[i];NSRect row=[p rectForItemAtIndex:i];if(!NSIntersectsRect(row,viewport)||[item.view isKindOfClass:NSView.class])continue;BOOL selected=i==p.highlightedIndex&&usable(item);
   if(selected){[NSColor.selectedControlColor setFill];NSRectFill(row);}
   NSColor *color=!item.enabled?NSColor.disabledControlTextColor:selected?NSColor.selectedControlTextColor:NSColor.controlTextColor;
   if(item.separatorItem){[NSColor.separatorColor setFill];[[NSBezierPath bezierPathWithRect:NSMakeRect(NSMinX(row)+7,NSMidY(row),NSWidth(row)-14,1)] fill];continue;}
   [color setStroke];[color setFill];
   if(p.trackedMenu.showsStateColumn && item.state){NSBezierPath *mark=[NSBezierPath bezierPath];mark.lineWidth=1.5;
    if(item.state<0){[mark moveToPoint:NSMakePoint(9,NSMidY(row))];[mark lineToPoint:NSMakePoint(17,NSMidY(row))];}
    else{[mark moveToPoint:NSMakePoint(8,NSMidY(row))];[mark lineToPoint:NSMakePoint(11,NSMidY(row)+3)];[mark lineToPoint:NSMakePoint(17,NSMidY(row)-4)];}[mark stroke];}
   CGFloat textX=NSMinX(row)+3+(p.trackedMenu.showsStateColumn?20:0)+MAX(0,item.indentationLevel)*10;
   if([item.image isKindOfClass:NSImage.class]){[(NSImage *)item.image drawInRect:NSMakeRect(textX,NSMidY(row)-8,16,16) fromRect:NSZeroRect operation:NSCompositeSourceOver fraction:item.enabled?1:.4];textX+=20;}
   NSFont *itemFont = item.sectionHeader ? [NSFont boldSystemFontOfSize:font.pointSize] : font;
   if (item.sectionHeader) color = NSColor.secondaryLabelColor;
   NSDictionary *attributes=@{NSFontAttributeName:itemFont,NSForegroundColorAttributeName:color};NSString *key=mineMenuShortcutTitle(item);NSSize size=[key sizeWithAttributes:attributes];CGFloat right=NSMaxX(row)-22;
   if(key.length){[key drawAtPoint:NSMakePoint(right-ceil(size.width),NSMidY(row)-size.height/2) withAttributes:attributes];right-=ceil(size.width)+18;}
   CGFloat width=MAX(0,right-textX);
   NSSize titleSize=[item.title sizeWithAttributes:attributes];
   if(ceil(titleSize.width)<=width) {
    [item.title drawAtPoint:NSMakePoint(textX,NSMidY(row)-titleSize.height/2) withAttributes:attributes];
   } else if(width>0) {
    NSTextFieldCell *label=[[[NSTextFieldCell alloc] initTextCell:item.title] autorelease];
    label.font=itemFont;label.textColor=color;label.bezeled=NO;label.bordered=NO;label.drawsBackground=NO;
    label.usesSingleLineMode=YES;label.lineBreakMode=NSLineBreakByTruncatingTail;
    [label drawWithFrame:NSMakeRect(textX-2,NSMinY(row),width+4,NSHeight(row)) inView:self];
   }
   if(item.submenu && !item.sectionHeader){NSBezierPath *arrow=[NSBezierPath bezierPath];CGFloat x=NSMaxX(row)-10,y=NSMidY(row);[arrow moveToPoint:NSMakePoint(x-3,y-4)];[arrow lineToPoint:NSMakePoint(x+2,y)];[arrow lineToPoint:NSMakePoint(x-3,y+4)];arrow.lineWidth=1.3;[arrow stroke];}
  }
 }@finally{[NSGraphicsContext restoreGraphicsState];}
 if([p contentHeight]>NSHeight([p rowViewport])){[NSColor.secondaryLabelColor setFill];for(int n=0;n<2;n++){if(!n&&p.scrollOffset==0)continue;if(n&&p.scrollOffset+NSHeight([p rowViewport])>=[p contentHeight])continue;CGFloat x=NSMidX(self.bounds),y=n?NSHeight(self.bounds)-8:8;NSBezierPath *a=[NSBezierPath bezierPath];[a moveToPoint:NSMakePoint(x-4,y+(n?-2:2))];[a lineToPoint:NSMakePoint(x+4,y+(n?-2:2))];[a lineToPoint:NSMakePoint(x,y+(n?2:-2))];[a closePath];[a fill];}}
}
@end
static BOOL containsUsable(NSMenu *menu,NSMenuItem *wanted){for(NSMenuItem *item in menu.itemArray){if(!usable(item))continue;if(item==wanted)return YES;if(item.submenu&&containsUsable(item.submenu,wanted))return YES;}return NO;}
@implementation MineMenuSession
- (instancetype)initWithMenu:(NSMenu *)menu owner:(NSWindow *)owner{if((self=[super init])){_root=[menu retain];_owner=[owner retain];_panels=[NSMutableArray new];_mainMenu=menu==NSApp.mainMenu;}return self;}
- (void)positionItem:(NSMenuItem *)item {
 if(_active)mineRaise(NSInternalInconsistencyException,@"Set positioning before tracking");
 if(item&&item.menu!=_root)mineRaise(NSInvalidArgumentException,@"Positioning item must belong to this menu");
 [item retain];[_positioningItem release];_positioningItem=item;_positioning=YES;
}
- (NSWindow *)owner{return _owner;}
- (BOOL)active{return _active;}
- (BOOL)selected{return _selected;}
- (NSArray *)panels{return [[_panels copy] autorelease];}
- (BOOL)presentPanel:(MineMenuPanel *)panel{[panel orderFront:nil];return panel.visible;}
- (void)closeAfter:(NSInteger)index{
 id failure=nil;
 while((NSInteger)_panels.count>index+1){MineMenuPanel *p=[[_panels.lastObject retain] autorelease];[_panels removeLastObject];p.menuSession=nil;if(_mousePanel==p)_mousePanel=nil;
  @try{[p orderOut:nil];[p restoreCustomViews];[p.trackedMenu mineWillHighlightItem:nil];[p.trackedMenu mineDidClose];}@catch(id error){if(!failure)failure=[error retain];}}
 if(failure)@throw [failure autorelease];
}
- (BOOL)openMenu:(NSMenu *)menu parent:(NSWindow *)parent anchor:(NSRect)anchor root:(BOOL)root event:(NSEvent *)event{
 if(!menu||!_active)return NO;
 @try{[menu minePrepareForTracking];
  if(menu.autoenablesItems)for(NSMenuItem *item in menu.itemArray)if(item.action&&!item.submenu&&!item.separatorItem)[menu mineUpdateEnabledForItem:item];
 }@catch(id error){[self cancel];@throw;}
 if(!_active||(_mainMenu&&NSApp.mainMenu!=_root)||![NSApp mineAllowsInput:_owner])return NO;
 NSArray *items=visibleItems(menu);if(getenv("MINE_TRACE_MENU"))fprintf(stderr,"mine: menu prepared title=%s items=%lu delegate=%s\n",menu.title.UTF8String,(unsigned long)items.count,NSStringFromClass(menu.delegate.class).UTF8String?:"nil");if(!items.count)return NO;
 NSInteger positioned=_positioningItem?[items indexOfObjectIdenticalTo:_positioningItem]:-1;
 if(root&&_positioningItem&&positioned==NSNotFound)return NO;
 NSFont *font=menu.font ?: [NSFont menuFontOfSize:13];NSDictionary *attrs=@{NSFontAttributeName:font};CGFloat width=MAX(menu.minimumWidth,160);
 NSMutableArray *offsets=[NSMutableArray arrayWithObject:@0];CGFloat totalHeight=0;
 for(NSMenuItem *item in items){if([item.view isKindOfClass:NSView.class]){NSSize size=[item.view frame].size;if(size.width<=0||size.height<=0)size=[item.view fittingSize];width=MAX(width,MAX(1,size.width)+2*menuBorder);totalHeight+=MAX(1,ceil(size.height));}else{NSSize title=[item.title sizeWithAttributes:attrs],key=[mineMenuShortcutTitle(item) sizeWithAttributes:attrs];CGFloat w=ceil(title.width)+ceil(key.width)+54+(menu.showsStateColumn?20:0)+MAX(0,item.indentationLevel)*10;if(item.image)w+=20;width=MAX(width,w);totalHeight+=MAX(menuRowHeight,MAX(title.height,key.height)+4);}[offsets addObject:@(totalHeight)];}
 NSScreen *screen=parent.screen?:NSScreen.mainScreen;NSRect available=screen.visibleFrame;CGFloat maxWidth=MAX(100,NSWidth(available)-12),maxHeight=MAX(menuRowHeight+2*menuBorder,NSHeight(available)-12);
 width=ceil(MIN(width,maxWidth));CGFloat height=ceil(MIN(totalHeight+2*menuBorder,maxHeight));
 MineMenuPanel *panel=[[MineMenuPanel alloc] initWithContentRect:NSMakeRect(0,0,width,height) styleMask:0 backing:NSBackingStoreBuffered defer:YES];
 panel.releasedWhenClosed=NO;panel.excludedFromWindowsMenu=YES;panel.acceptsMouseMovedEvents=YES;panel.menuSession=self;panel.trackedMenu=menu;panel.trackedItems=items;panel.rowOffsets=offsets;panel.popupParent=parent;panel.highlightedIndex=-1;
 MineMenuView *view=[[[MineMenuView alloc] initWithFrame:NSMakeRect(0,0,width,height)] autorelease];view.panel=panel;view.autoresizingMask=NSViewWidthSizable|NSViewHeightSizable;panel.contentView=view;
 // Anchor is in AppKit parent-window coordinates; Wayland expects top-left.
 struct mine_window_popup_options o={0};o.anchor_x=(int32_t)floor(NSMinX(anchor));o.anchor_y=(int32_t)floor(NSHeight(parent.frame)-NSMaxY(anchor));o.anchor_width=MAX(1,(int32_t)ceil(NSWidth(anchor)));o.anchor_height=MAX(1,(int32_t)ceil(NSHeight(anchor)));o.width=width;o.height=height;
 BOOL left=!root&&[parent isKindOfClass:MineMenuPanel.class]&&[(MineMenuPanel *)parent cascadeLeft];
 o.anchor=root?MINE_POPUP_BOTTOM_LEFT:left?MINE_POPUP_TOP_LEFT:MINE_POPUP_TOP_RIGHT;o.gravity=left?MINE_POPUP_BOTTOM_LEFT:MINE_POPUP_BOTTOM_RIGHT;o.constraint_adjustment=MINE_POPUP_SLIDE_X|MINE_POPUP_SLIDE_Y|MINE_POPUP_FLIP_X|MINE_POPUP_FLIP_Y|MINE_POPUP_RESIZE_Y;o.flags=MINE_POPUP_GRAB;o.serial=root?event.mineWaylandSerial:0;
 if(root&&_positioning){
  if(positioned>=0)[panel ensureItemVisible:positioned];
  // Public API positions an item's top-left, or the menu content top-left.
  o.offset_x=-menuBorder;o.offset_y=-o.anchor_height-[panel rowTop]-(positioned>=0?[offsets[positioned] doubleValue]-panel.scrollOffset:0);
 }
 panel.popupOptions=o;
 [_panels addObject:panel];[panel release];BOOL opened=NO;
 @try{[panel attachCustomViews];[menu mineWillOpen];if(_active&&[_panels containsObject:panel]){opened=[self presentPanel:panel];if(opened&&root&&positioned>=0)[self highlight:positioned inPanel:panel openSubmenu:NO keyboard:YES];}if(!opened&&[_panels containsObject:panel])[self closeAfter:(NSInteger)_panels.count-2];}
 @catch(id error){[self cancel];@throw;}
 return opened;
}
- (BOOL)beginAtRect:(NSRect)rect event:(NSEvent *)event{
 if(!NSThread.isMainThread)mineRaise(NSInternalInconsistencyException,@"Menus track on the main thread");
 if(_active||!_root||!_owner||!_owner.visible||![NSApp mineAllowsInput:_owner])return NO;
 if(currentMenuSession&&currentMenuSession!=self)[currentMenuSession cancel];
 _active=YES;_selected=NO;currentMenuSession=[self retain];
 [NSNotificationCenter.defaultCenter postNotificationName:NSMenuDidBeginTrackingNotification object:_root];
 if(!_active)return NO;
 [NSNotificationCenter.defaultCenter addObserver:self selector:@selector(ownerClosed:) name:NSWindowWillCloseNotification object:_owner];
 if(![self openMenu:_root parent:_owner anchor:rect root:YES event:event]){[self cancel];return NO;}return YES;
}
- (void)ownerClosed:(NSNotification *)note{[self cancel];}
- (void)cancel{
 if(!_active)return;[self retain];_active=NO;
 [NSNotificationCenter.defaultCenter removeObserver:self name:NSWindowWillCloseNotification object:_owner];
 if(currentMenuSession==self){currentMenuSession=nil;[self release];}
 @try{[self closeAfter:-1];}
 @finally{@try{[NSNotificationCenter.defaultCenter postNotificationName:NSMenuDidEndTrackingNotification object:_root];}@finally{[self release];}}
}
- (void)highlight:(NSInteger)i inPanel:(MineMenuPanel *)panel openSubmenu:(BOOL)open keyboard:(BOOL)keyboard{
 NSInteger depth=[_panels indexOfObjectIdenticalTo:panel];if(depth==NSNotFound)return;
 if(i<0||i>=(NSInteger)panel.trackedItems.count||!usable(panel.trackedItems[i]))i=-1;
 NSMenuItem *item=i<0?nil:panel.trackedItems[i];
 if(![item.view isKindOfClass:NSView.class]&&[panel customFirstResponder])[panel makeFirstResponder:nil];
 if(panel.highlightedIndex!=i){[self closeAfter:depth];panel.highlightedIndex=i;[panel.trackedMenu mineWillHighlightItem:item];}
 if(i>=0&&keyboard)[panel ensureItemVisible:i];[panel.contentView setNeedsDisplay:YES];
 if(open&&item.submenu&&_active){
  MineMenuPanel *child=depth+1<(NSInteger)_panels.count?_panels[depth+1]:nil;
  if(!child||child.trackedMenu!=item.submenu){[self closeAfter:depth];NSRect r=[panel rectForItemAtIndex:i];r.origin.y=NSHeight(panel.frame)-NSMaxY(r);[self openMenu:item.submenu parent:panel anchor:r root:NO event:nil];}
  if(keyboard&&_panels.lastObject!=panel)[self moveInPanel:_panels.lastObject delta:1];
 }
}
- (void)moveInPanel:(MineMenuPanel *)panel delta:(NSInteger)delta{
 NSInteger n=panel.trackedItems.count;if(!n)return;NSInteger i=panel.highlightedIndex;if(i<0&&delta<0)i=0;
 for(NSInteger j=0;j<n;j++){i=(i+delta+n)%n;if(usable(panel.trackedItems[i])){[self highlight:i inPanel:panel openSubmenu:NO keyboard:YES];return;}}
}
- (void)chooseInPanel:(MineMenuPanel *)panel{
 NSInteger i=panel.highlightedIndex;if(i<0||i>=(NSInteger)panel.trackedItems.count)return;NSMenuItem *item=panel.trackedItems[i];
 if(!usable(item))return;if([item.view isKindOfClass:NSView.class]){[panel focusCustomItem:i];return;}if(item.submenu){[self highlight:i inPanel:panel openSubmenu:YES keyboard:YES];return;}
 [self retain];[item retain];NSMenu *menu=[panel.trackedMenu retain];
 @try{
  if(menu.autoenablesItems&&item.action)[menu mineUpdateEnabledForItem:item];
  BOOL valid=[NSApp mineAllowsInput:_owner]&&(!_mainMenu||NSApp.mainMenu==_root)&&containsUsable(_root,item);
  [self cancel];
  // didClose may replace/remove/disable a published item; never dispatch stale identity.
  valid=valid&&[NSApp mineAllowsInput:_owner]&&(!_mainMenu||NSApp.mainMenu==_root)&&containsUsable(_root,item);
  if(valid){_selected=YES;if(getenv("MINE_TRACE_MENU"))fprintf(stderr,"mine: menu action title=%s selector=%s owner=%ld target=%s\n",item.title.UTF8String,NSStringFromSelector(item.action).UTF8String?:"nil",(long)_owner.windowNumber,NSStringFromClass([[NSApp targetForAction:item.action to:item.target from:item] class]).UTF8String?:"nil");if(item.action)[NSApp sendAction:item.action to:item.target from:item];}
 }@finally{[menu release];[item release];[self release];}
}
- (BOOL)handleEvent:(NSEvent *)event{
 if(!_active)return NO;
 if(![NSApp mineAllowsInput:_owner]||!_owner.visible||(_mainMenu&&NSApp.mainMenu!=_root)){[self cancel];return NO;}
 MineMenuPanel *panel=nil;for(MineMenuPanel *p in _panels)if(p.windowNumber==event.windowNumber){panel=p;break;}
 if(_mousePanel&&(event.type==NSEventTypeLeftMouseDragged||event.type==NSEventTypeLeftMouseUp)){
  MineMenuPanel *capture=_mousePanel;if(event.type==NSEventTypeLeftMouseUp)_mousePanel=nil;[capture sendEvent:mouseEventForPanel(event,capture)];return YES;
 }
 if(event.type==NSEventTypeKeyDown){
  panel=_panels.lastObject;NSResponder *custom=[panel customFirstResponder];
  if(event.keyCode!=53&&custom&&!(event.modifierFlags&(NSEventModifierFlagCommand|NSEventModifierFlagControl))){[custom keyDown:event];return YES;}
  switch(event.keyCode){
  case 53:[self cancel];return YES;
  case 125:[self moveInPanel:panel delta:1];return YES;
  case 126:[self moveInPanel:panel delta:-1];return YES;
  case 124:[self highlight:panel.highlightedIndex inPanel:panel openSubmenu:YES keyboard:YES];return YES;
  case 123:if(_panels.count>1)[self closeAfter:(NSInteger)_panels.count-2];else[self cancel];return YES;
  case 36:case 76:case 49:[self chooseInPanel:panel];return YES;
  case 115:panel.highlightedIndex=-1;[self moveInPanel:panel delta:1];return YES;
  case 119:panel.highlightedIndex=0;[self moveInPanel:panel delta:-1];return YES;
  }
  if(event.modifierFlags&(NSEventModifierFlagCommand|NSEventModifierFlagControl)){
   [self retain];@try{[self cancel];if([NSApp mineAllowsInput:_owner]&&(!_mainMenu||NSApp.mainMenu==_root)){[_root update];_selected=[_root performKeyEquivalent:event];}}@finally{[self release];}return YES;
  }
  NSString *key=event.charactersIgnoringModifiers.lowercaseString;
  if(!(event.modifierFlags&(NSEventModifierFlagCommand|NSEventModifierFlagControl))&&key.length){NSInteger n=panel.trackedItems.count;for(NSInteger j=1;j<=n;j++){NSInteger i=(panel.highlightedIndex+j+n)%n;NSMenuItem *m=panel.trackedItems[i];if(usable(m)&&[m.title.lowercaseString hasPrefix:key]){[self highlight:i inPanel:panel openSubmenu:NO keyboard:YES];break;}}}
  return YES;
 }
 if(event.type==NSEventTypeKeyUp||event.type==NSEventTypeFlagsChanged){NSResponder *custom=[_panels.lastObject customFirstResponder];if(event.type==NSEventTypeKeyUp)[custom keyUp:event];else[custom flagsChanged:event];return YES;}
 if(!panel){if(event.type==NSEventTypeLeftMouseDown||event.type==NSEventTypeRightMouseDown||event.type==NSEventTypeOtherMouseDown){[self cancel];return YES;}return event.type==NSEventTypeLeftMouseUp;}
 NSPoint point=[panel.contentView convertPoint:event.locationInWindow fromView:nil];
 NSInteger index=[panel indexAtPoint:point];NSMenuItem *item=index>=0?panel.trackedItems[index]:nil;
 if(usable(item)&&[item.view isKindOfClass:NSView.class]){
  [self highlight:index inPanel:panel openSubmenu:NO keyboard:NO];
  if(event.type==NSEventTypeLeftMouseDown)_mousePanel=panel;
  [panel sendEvent:event];return YES;
 }
 if(event.type==NSEventTypeScrollWheel){CGFloat step=-event.scrollingDeltaY*(event.hasPreciseScrollingDeltas?1:menuRowHeight);panel.scrollOffset+=step;[self highlight:-1 inPanel:panel openSubmenu:NO keyboard:NO];return YES;}
 if(event.type==NSEventTypeMouseEntered||event.type==NSEventTypeMouseMoved||event.type==NSEventTypeLeftMouseDragged||event.type==NSEventTypeLeftMouseDown||event.type==NSEventTypeLeftMouseUp){
  NSRect viewport=[panel rowViewport];
  if(event.type==NSEventTypeLeftMouseDown&&[panel contentHeight]>NSHeight(viewport)&&(point.y<NSMinY(viewport)||point.y>=NSMaxY(viewport))){
   panel.scrollOffset+=(point.y<NSMinY(viewport)?-menuRowHeight:menuRowHeight);[self highlight:-1 inPanel:panel openSubmenu:NO keyboard:NO];return YES;
  }
  [self highlight:index inPanel:panel openSubmenu:event.type!=NSEventTypeLeftMouseUp keyboard:NO];
  if(event.type==NSEventTypeLeftMouseUp&&index>=0)[self chooseInPanel:panel];return YES;
 }
 return YES;
}
- (void)dealloc{[NSNotificationCenter.defaultCenter removeObserver:self];[_root release];[_owner release];[_panels release];[_positioningItem release];[super dealloc];}
@end
BOOL mineMenuHandleEvent(NSEvent *event){MineMenuSession *s=[[currentMenuSession retain] autorelease];return s?[s handleEvent:event]:NO;}
void mineMenuOwnerHidden(NSWindow *owner){if(currentMenuSession.owner==owner)[currentMenuSession cancel];}
void mineMenuMainMenuChanged(void){if(currentMenuSession)[currentMenuSession cancel];for(NSWindow *w in NSApp.windows)w.viewsNeedDisplay=YES;}
void mineMenuAppearanceChanged(NSMenu *menu){for(MineMenuPanel *p in currentMenuSession.panels)if(p.trackedMenu==menu)p.contentView.needsDisplay=YES;}
void mineMenuCancelTracking(NSMenu *menu){
 if(!currentMenuSession||!menu)return;
 for(MineMenuPanel *p in currentMenuSession.panels)
  if(p.trackedMenu==menu){[currentMenuSession cancel];return;}
 for(NSMenu *m=menu;m;m=m.supermenu)
  for(MineMenuPanel *p in currentMenuSession.panels)
   if(p.trackedMenu==m){[currentMenuSession cancel];return;}
}
NSMenuItem *mineMenuHighlightedItem(NSMenu *menu){
 if(!currentMenuSession||!menu)return nil;
 for(MineMenuPanel *p in currentMenuSession.panels)
  if(p.trackedMenu==menu&&p.highlightedIndex>=0&&(NSUInteger)p.highlightedIndex<p.trackedItems.count)
   return p.trackedItems[p.highlightedIndex];
 return nil;
}
void mineMenuBeginMainMenu(NSWindow *owner,NSRect anchor,NSEvent *event){if(!NSApp.mainMenu)return;MineMenuSession *s=[[[MineMenuSession alloc] initWithMenu:NSApp.mainMenu owner:owner] autorelease];[s beginAtRect:anchor event:event];}
NSWindow *mineMenuFocusOwner(NSWindow *window){for(MineMenuPanel *p in currentMenuSession.panels)if(p==window)return currentMenuSession.owner;return window;}
BOOL mineMenuTracksFocus(NSWindow *window){return currentMenuSession&&(window==currentMenuSession.owner||mineMenuFocusOwner(window)!=window);}
static BOOL trackMenu(NSMenu *menu,NSMenuItem *item,NSWindow *owner,NSPoint point,
                      NSEvent *event,BOOL positioning) {
    MineMenuSession *session = [[[MineMenuSession alloc] initWithMenu:menu owner:owner] autorelease];
    if (positioning) [session positionItem:item];
    if (![session beginAtRect:(NSRect){point,NSMakeSize(1,1)} event:event]) return NO;
    while (session.active) {
        @autoreleasepool {
            NSEvent *next = [NSApp nextEventMatchingMask:NSEventMaskAny untilDate:NSDate.distantFuture
                                                inMode:NSEventTrackingRunLoopMode dequeue:YES];
            if (next) [NSApp sendEvent:next];
            else [session cancel];
        }
    }
    return session.selected;
}

void mineMenuPopUpContext(NSMenu *menu,NSEvent *event,NSView *view) {
    NSWindow *window = event.window;
    NSWindow *owner = view.window ?: window ?: NSApp.keyWindow ?: NSApp.mainWindow;
    if (!menu || !event || !owner) return;
    NSRect location = {event.locationInWindow,NSZeroSize};
    if (window && window != owner) location = [owner convertRectFromScreen:[window convertRectToScreen:location]];
    else if (!window) location = [owner convertRectFromScreen:location];
    trackMenu(menu,nil,owner,location.origin,event,NO);
}

BOOL mineMenuPopUp(NSMenu *menu,NSMenuItem *item,NSPoint location,NSView *view) {
    NSWindow *owner = view.window ?: NSApp.keyWindow ?: NSApp.mainWindow;
    if (!owner) return NO;
    NSPoint point = view ? [view convertPoint:location toView:nil]
                         : [owner convertRectFromScreen:(NSRect){location,NSZeroSize}].origin;
    return trackMenu(menu,item,owner,point,NSApp.currentEvent,YES);
}
