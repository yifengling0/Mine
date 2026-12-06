/* SPDX-License-Identifier: MIT */
#import "../Foundation/FoundationPrivate.h"
#import "AppKitPrivate.h"
#import <AppKit/AppKit.h>
#include <math.h>
NSNotificationName const NSPopUpButtonWillPopUpNotification = @"NSPopUpButtonWillPopUpNotification";
NSNotificationName const NSPopUpButtonCellWillPopUpNotification = @"NSPopUpButtonCellWillPopUpNotification";
@interface NSButtonCell (MinePopupSizing)
- (NSSize)mineAlignmentSize;
@end
static NSUInteger popupSize(NSPopUpButtonCell *cell) {
    return cell.controlSize<=NSControlSizeLarge ? cell.controlSize : NSControlSizeRegular;
}
static NSEdgeInsets popupInsets(NSPopUpButtonCell *cell) {
    // Independent public AppKit measurements; popup decoration differs from
    // the rounded push-button decoration even when their bezelStyle matches.
    static const NSEdgeInsets insets[]={{0,2,3,3},{1,3,3,3},{0,1,1,2},{5,4,5,4}};
    return cell.bordered ? insets[popupSize(cell)] : NSEdgeInsetsZero;
}
static CGFloat popupHeight(NSPopUpButtonCell *cell) {
    static const CGFloat heights[]={22,18,15,30};return heights[popupSize(cell)];
}
static CGFloat popupFirstBaseline(NSPopUpButtonCell *cell) {
    static const CGFloat offsets[]={15,13,11,19};return offsets[popupSize(cell)];
}
static CGFloat popupLastBaseline(NSPopUpButtonCell *cell) {
    static const CGFloat offsets[]={7,5,4,11};return offsets[popupSize(cell)];
}
@implementation NSPopUpButtonCell {
    NSMenu *_choices;
    NSMenuItem *_selected;
    NSMenuItem *_menuItem;
}
+ (void)initialize {
    if (self==NSPopUpButtonCell.class) [self exposeBinding:NSSelectedTagBinding];
}
+ (BOOL)automaticallyNotifiesObserversForKey:(NSString *)key {
    return [key isEqual:@"mineBindingSelectedTag"] ? NO : [super automaticallyNotifiesObserversForKey:key];
}
+ (NSSet *)keyPathsForValuesAffectingMineBindingSelectedTag { return [NSSet setWithObject:@"selectedTag"]; }
- (NSNumber *)mineBindingSelectedTag { return @(self.selectedTag); }
- (void)setMineBindingSelectedTag:(NSNumber *)value {
    if (value) [self selectItemWithTag:value.integerValue];else [self selectItem:nil];
}
- (instancetype)init {
    return [self initTextCell:@"" pullsDown:NO];
}
// Archive field reference: MIT Cocotron 9cda7d719428 NSPopUpButtonCell.m.
// Modern nibs additionally reference the selected NSMenuItem by identity.
- (instancetype)initWithCoder:(NSCoder *)coder {
    if ((self=[super initWithCoder:coder])) {
        if([coder containsValueForKey:@"NSPullDown"])
            self.pullsDown=[coder decodeBoolForKey:@"NSPullDown"];
        if([coder containsValueForKey:@"NSArrowPosition"])
            self.arrowPosition=[coder decodeIntegerForKey:@"NSArrowPosition"];
        if ([coder containsValueForKey:@"NSUsesItemFromMenu"])
            self.usesItemFromMenu=[coder decodeBoolForKey:@"NSUsesItemFromMenu"];
        if([coder containsValueForKey:@"NSMenu"]) {
            id menu=[coder decodeObjectForKey:@"NSMenu"];
            if(menu && ![menu isKindOfClass:NSMenu.class])
                mineRaise(NSInvalidUnarchiveOperationException,@"Invalid popup menu");
            self.menu=menu;
        }
        if([coder containsValueForKey:@"NSMenuItem"]) {
            id item=[coder decodeObjectForKey:@"NSMenuItem"];
            if(item && ![item isKindOfClass:NSMenuItem.class])
                mineRaise(NSInvalidUnarchiveOperationException,@"Invalid popup display item");
            if(_usesItemFromMenu && item && [self indexOfItem:item]<0)
                mineRaise(NSInvalidUnarchiveOperationException,@"Selected popup item is not in its menu");
            if(_usesItemFromMenu) [self selectItem:item];
            else self.menuItem=item;
        }
        if([coder containsValueForKey:@"NSSelectedIndex"] &&
           (!_usesItemFromMenu || ![coder containsValueForKey:@"NSMenuItem"])) {
            NSInteger index=[coder decodeIntegerForKey:@"NSSelectedIndex"];
            if(index < -1 || index>=self.numberOfItems)
                mineRaise(NSInvalidUnarchiveOperationException,@"Invalid popup selected index");
            [self selectItemAtIndex:index];
        }
        [self synchronizeTitleAndSelectedItem];
    }
    return self;
}
// Nib menu items target their owning cell through this archived selector.
// Preserve those items/targets and dispatch the existing control action once.
- (void)_popUpItemAction:(NSMenuItem *)item {
    if([self indexOfItem:item]<0)return;
    [self selectItem:item];
    [NSApplication.sharedApplication sendAction:self.action to:self.target from:self.controlView];
}
- (instancetype)initTextCell:(NSString *)s pullsDown:(BOOL)pulls {
    if ((self = [super init])) {
        _choices = [[NSMenu alloc] initWithTitle:s ?: @""];
        _choices.autoenablesItems = YES;
        _pullsDown = pulls;
        _arrowPosition=NSPopUpArrowAtCenter;
        _usesItemFromMenu=YES;
        _altersStateOfSelectedItem=YES;
        if (s.length)
            [self addItemWithTitle:s];
        else
            [self synchronizeTitleAndSelectedItem];
    }
    return self;
}
- (void)setArrowPosition:(NSPopUpArrowPosition)position {
    if (position>NSPopUpArrowAtBottom) mineRaise(NSInvalidArgumentException,@"Invalid popup arrow position");
    _arrowPosition=position;
    [self.controlView invalidateIntrinsicContentSize];
    self.controlView.needsDisplay=YES;
}
- (NSMenu *)menu {
    return _choices;
}
- (void)setMenu:(NSMenu *)m {
    if (_choices == m)
        return;
    NSMenu *old = _choices;
    _choices = [m retain];
    [old release];
    if (!self.selectedItem && m.numberOfItems)
        [self selectItemAtIndex:0];
    else
        [self synchronizeTitleAndSelectedItem];
}
- (NSArray *)itemArray {
    return _choices.itemArray;
}
- (NSArray *)itemTitles {
    NSMutableArray *a = [NSMutableArray array];
    for (NSMenuItem *item in self.itemArray)
        [a addObject:item.title ?: @""];
    return [[a copy] autorelease];
}
- (NSInteger)numberOfItems {
    return _choices.numberOfItems;
}
- (NSMenuItem *)lastItem {
    return self.itemArray.lastObject;
}
- (NSMenuItem *)selectedItem {
    if (_selected && [_choices indexOfItem:_selected] < 0) {
        [_selected release];
        _selected = nil;
    }
    return _selected;
}
- (NSInteger)indexOfSelectedItem {
    return self.selectedItem ? [_choices indexOfItem:_selected] : -1;
}
- (NSInteger)selectedTag {
    NSMenuItem *item=self.selectedItem;
    return item ? item.tag : -1;
}
- (NSString *)titleOfSelectedItem {
    return self.selectedItem.title;
}
- (NSMenuItem *)itemAtIndex:(NSInteger)i {
    return i >= 0 && i < self.numberOfItems ? [_choices itemAtIndex:i] : nil;
}
- (NSString *)itemTitleAtIndex:(NSInteger)i {
    return [self itemAtIndex:i].title;
}
- (NSMenuItem *)itemWithTitle:(NSString *)s {
    return [_choices itemWithTitle:s];
}
- (NSInteger)indexOfItemWithTitle:(NSString *)s {
    return _choices ? [_choices indexOfItemWithTitle:s] : -1;
}
- (NSInteger)indexOfItem:(NSMenuItem *)m {
    return _choices ? [_choices indexOfItem:m] : -1;
}
- (NSInteger)indexOfItemWithTag:(NSInteger)t {
    return _choices ? [_choices indexOfItemWithTag:t] : -1;
}
- (BOOL)autoenablesItems {
    return _choices.autoenablesItems;
}
- (void)setAutoenablesItems:(BOOL)b {
    _choices.autoenablesItems = b;
}
- (void)synchronizeTitleAndSelectedItem {
    // An independent display item must survive selection/menu changes.
    if (!_usesItemFromMenu) return;
    NSMenuItem *displayed=self.menuItem;
    [super setTitle:displayed.title ?: @""];
    [super setImage:displayed.image];
    [self.controlView setNeedsDisplay:YES];
    [self.controlView invalidateIntrinsicContentSize];
}
- (NSMenuItem *)menuItem { return _usesItemFromMenu ? (_pullsDown ? [self itemAtIndex:0] : self.selectedItem) : _menuItem; }
- (void)setMenuItem:(NSMenuItem *)item {
    [item retain]; [_menuItem release]; _menuItem=item;
    if (_usesItemFromMenu) [self synchronizeTitleAndSelectedItem];
    else {
        [super setTitle:item.title ?: @""];
        [super setImage:item.image];
        self.controlView.needsDisplay=YES;
        [self.controlView invalidateIntrinsicContentSize];
    }
}
- (void)setUsesItemFromMenu:(BOOL)uses {
    uses=!!uses;
    if (_usesItemFromMenu==uses) return;
    // Keep a separate caption when leaving the menu-driven mode, so setting
    // that caption later cannot rename the previously selected menu entry.
    NSMenuItem *independent=nil;
    if (!uses) {
        independent=[[NSMenuItem alloc] initWithTitle:self.title ?: @"" action:NULL keyEquivalent:@""];
        independent.image=self.image;
    }
    _usesItemFromMenu=uses;
    if (uses) [self synchronizeTitleAndSelectedItem];
    else { self.menuItem=independent; [independent release]; }
}
- (void)setPullsDown:(BOOL)b {
    _pullsDown = b;
    [self synchronizeTitleAndSelectedItem];
}
- (void)selectItem:(NSMenuItem *)m {
    if (m && [self indexOfItem:m] < 0)
        return;
    BOOL changed=_selected!=m;
    NSPopUpButton *control=[self.controlView isKindOfClass:NSPopUpButton.class] && [(NSPopUpButton *)self.controlView cell]==self
        ? (id)self.controlView : nil;
    if (changed) {
        [self willChangeValueForKey:@"selectedTag"];
        [control willChangeValueForKey:@"selectedTag"];
    }
    @try {
        if (_altersStateOfSelectedItem && !_pullsDown && changed) {
            _selected.state=NSControlStateValueOff;
            m.state=NSControlStateValueOn;
        }
        [m retain];
        [_selected release];
        _selected = m;
        [self synchronizeTitleAndSelectedItem];
    } @finally {
        if (changed) {
            [control didChangeValueForKey:@"selectedTag"];
            [self didChangeValueForKey:@"selectedTag"];
        }
    }
}
- (void)selectItemAtIndex:(NSInteger)i {
    if (i < -1 || i >= self.numberOfItems)
        mineRaise(NSRangeException, @"Popup selection out of range");
    [self selectItem:[self itemAtIndex:i]];
}
- (void)selectItemWithTitle:(NSString *)s {
    NSMenuItem *item = [self itemWithTitle:s];
    if (item)
        [self selectItem:item];
}
- (BOOL)selectItemWithTag:(NSInteger)t {
    NSInteger i = [self indexOfItemWithTag:t];
    if (i < 0)
        return NO;
    [self selectItemAtIndex:i];
    return YES;
}
- (void)insertItemWithTitle:(NSString *)s atIndex:(NSInteger)i {
    if (!s || i < 0 || i > self.numberOfItems)
        mineRaise(NSInvalidArgumentException, @"Invalid popup item");
    if (!_choices)
        _choices = [[NSMenu alloc] initWithTitle:@""];
    NSMenuItem *old = [self itemWithTitle:s];
    if (old) {
        NSInteger before = [self indexOfItem:old];
        [_choices removeItem:old];
        if (before < i)
            i--;
    }
    NSMenuItem *m = [[[NSMenuItem alloc] initWithTitle:s action:NULL
                                         keyEquivalent:@""] autorelease];
    [_choices insertItem:m atIndex:i];
    if (!self.selectedItem)
        [self selectItemAtIndex:0];
    else
        [self synchronizeTitleAndSelectedItem];
}
- (void)addItemWithTitle:(NSString *)s {
    [self insertItemWithTitle:s atIndex:self.numberOfItems];
}
- (void)addItemsWithTitles:(NSArray *)titles {
    for (NSString *s in titles)
        [self addItemWithTitle:s];
}
- (void)removeAllItems {
    [_choices removeAllItems];
    [self selectItem:nil];
}
- (void)removeItemAtIndex:(NSInteger)i {
    NSMenuItem *item = [self itemAtIndex:i];
    BOOL active = item && item == _selected;
    [_choices removeItemAtIndex:i];
    if (active)
        [self selectItemAtIndex:self.numberOfItems ? 0 : -1];
    else
        [self synchronizeTitleAndSelectedItem];
}
- (void)removeItemWithTitle:(NSString *)s {
    NSInteger i = [self indexOfItemWithTitle:s];
    if (i >= 0)
        [self removeItemAtIndex:i];
}
- (NSString *)title {
    return !_usesItemFromMenu && _menuItem ? _menuItem.title : [super title];
}
- (void)setTitle:(NSString *)s {
    if (!_usesItemFromMenu) {
        if (!_menuItem) {
            NSMenuItem *item=[[NSMenuItem alloc] initWithTitle:s ?: @"" action:NULL keyEquivalent:@""];
            self.menuItem=item;[item release];
        } else _menuItem.title=s;
        [super setTitle:s];
        return;
    }
    if (!_choices) {
        [super setTitle:s];
        return;
    }
    if (_pullsDown) {
        NSMenuItem *first = [self itemAtIndex:0];
        if (first) {
            first.title = s;
            [self synchronizeTitleAndSelectedItem];
        } else
            [self addItemWithTitle:s];
    } else {
        NSMenuItem *m = [self itemWithTitle:s];
        if (!m) {
            [self addItemWithTitle:s];
            m = self.lastItem;
        }
        [self selectItem:m];
    }
}
- (NSString *)stringValue {
    return self.title ?: @"";
}
- (void)setStringValue:(NSString *)s {
    self.title = s;
}
- (NSSize)cellSize {
    NSEdgeInsets insets=popupInsets(self);
    NSSize size=[self mineAlignmentSize];
    return NSMakeSize(size.width+insets.left+insets.right,size.height+insets.top+insets.bottom);
}
- (NSSize)mineAlignmentSize {
    static const CGFloat padding[]={34,26,22,42};
    CGFloat width=_usesItemFromMenu ? 0 : [self.title sizeWithAttributes:@{NSFontAttributeName:self.font}].width;
    for (NSMenuItem *m in self.itemArray) {
        CGFloat w=[m.title sizeWithAttributes:@{NSFontAttributeName:self.font}].width;
        if (w > width)
            width = w;
    }
    return NSMakeSize(ceil(width+padding[popupSize(self)]-(self.arrowPosition==NSPopUpNoArrow ? 13 : 0)),popupHeight(self));
}
- (void)drawWithFrame:(NSRect)frame inView:(NSView *)view {
    NSEdgeInsets insets=popupInsets(self);BOOL flipped=view.flipped;
    NSRect body=NSMakeRect(NSMinX(frame)+insets.left,NSMinY(frame)+(flipped?insets.top:insets.bottom),
        fmax(0,NSWidth(frame)-insets.left-insets.right),fmax(0,NSHeight(frame)-insets.top-insets.bottom));
    if(NSIsEmptyRect(body) || self.transparent)return;
    if(self.bordered) {
        NSBezierPath *shape=[NSBezierPath bezierPathWithRoundedRect:NSInsetRect(body,.5,.5) xRadius:4 yRadius:4];
        [self.highlighted ? NSColor.selectedControlColor : NSColor.controlBackgroundColor setFill];[shape fill];
        [[NSColor.controlTextColor colorWithAlphaComponent:self.enabled?.35:.18] setStroke];shape.lineWidth=1;[shape stroke];
    }
    NSColor *text=self.enabled ? NSColor.controlTextColor : NSColor.disabledControlTextColor;
    NSDictionary *attributes=@{NSFontAttributeName:self.font,NSForegroundColorAttributeName:text};
    NSRect label=NSMakeRect(NSMinX(body)+5,NSMinY(body),fmax(0,NSWidth(body)-(self.arrowPosition==NSPopUpNoArrow ? 10 : 23)),NSHeight(body));
    CGFloat extra=(NSHeight(body)-popupHeight(self))/2;
    CGFloat baseline=flipped ? NSMinY(body)+extra+popupFirstBaseline(self) : NSMinY(body)+extra+popupLastBaseline(self);
    CGFloat y=flipped ? baseline-self.font.ascender : baseline+self.font.descender;
    NSString *title=self.title ?: @"";
    if([title sizeWithAttributes:attributes].width>NSWidth(label)) {
        const CGFloat dots=[@"…" sizeWithAttributes:attributes].width;
        NSUInteger end=title.length;
        while(end && [[title substringToIndex:end] sizeWithAttributes:attributes].width+dots>NSWidth(label))
            end=[title rangeOfComposedCharacterSequenceAtIndex:end-1].location;
        title=dots<=NSWidth(label) ? [[title substringToIndex:end] stringByAppendingString:@"…"] : @"";
    }
    [NSGraphicsContext saveGraphicsState];
    @try {
        NSRectClip(label);
        CGFloat x=NSMinX(label), textWidth=[title sizeWithAttributes:attributes].width;
        if (self.alignment==NSTextAlignmentCenter) x=NSMidX(label)-textWidth/2;
        else if (self.alignment==NSTextAlignmentRight) x=NSMaxX(label)-textWidth;
        [title drawAtPoint:NSMakePoint(x,y) withAttributes:attributes];
    } @finally { [NSGraphicsContext restoreGraphicsState]; }
    if (self.arrowPosition==NSPopUpNoArrow) return;
    CGFloat x=NSMaxX(body)-9,cy=NSMidY(body),direction=flipped ? 1 : -1;
    if (self.arrowPosition==NSPopUpArrowAtBottom) cy=flipped ? NSMaxY(body)-6 : NSMinY(body)+6;
    [text setFill];NSBezierPath *arrow=[NSBezierPath bezierPath];
    if(!self.pullsDown) {
        [arrow moveToPoint:NSMakePoint(x-2.5,cy-direction*1)];[arrow lineToPoint:NSMakePoint(x+2.5,cy-direction*1)];
        [arrow lineToPoint:NSMakePoint(x,cy-direction*4)];[arrow closePath];
    }
    [arrow moveToPoint:NSMakePoint(x-2.5,cy+direction*1)];[arrow lineToPoint:NSMakePoint(x+2.5,cy+direction*1)];
    [arrow lineToPoint:NSMakePoint(x,cy+direction*4)];[arrow closePath];[arrow fill];
}
- (id)copyWithZone:(NSZone *)zone {
    NSPopUpButtonCell *copy = [super copyWithZone:zone];
    copy.menu = [[_choices copy] autorelease];
    copy.pullsDown = _pullsDown;
    copy.arrowPosition=_arrowPosition;
    copy.altersStateOfSelectedItem=_altersStateOfSelectedItem;
    copy.usesItemFromMenu=_usesItemFromMenu;
    if (!_usesItemFromMenu) copy.menuItem=[[_menuItem copy] autorelease];
    [copy selectItemAtIndex:self.indexOfSelectedItem];
    return copy;
}
- (void)dealloc {
    [_menuItem release];
    [_selected release];
    [_choices release];
    [super dealloc];
}
@end
@class MinePopupList;
@interface NSPopUpButton (MinePopup)
- (void)mineFinish:(MinePopupList *)list item:(NSMenuItem *)item;
- (CGFloat)minePopupRowHeight;
- (NSInteger)minePopupVisibleRows;
- (BOOL)minePopupScrollItem:(NSInteger)index toTop:(BOOL)top;
@end
@interface MinePopupList : NSView
@property(assign) NSPopUpButton *button;
@property(retain) NSMenu *trackedMenu;
@property NSRect listRect;
@property(nonatomic) NSInteger hover;
- (void)moveAt:(NSPoint)p;
- (void)choose;
- (void)scrollIndex:(NSInteger)index toTop:(BOOL)top;
- (BOOL)mineHandleTrackingKeyEquivalent:(NSEvent *)event;
@end
@implementation MinePopupList {
    NSInteger _offset;
}
- (instancetype)initWithFrame:(NSRect)frame {
    if ((self = [super initWithFrame:frame]))
        _hover = -1;
    return self;
}
- (BOOL)isFlipped {
    return YES;
}
- (BOOL)acceptsFirstResponder {
    return YES;
}
- (NSArray *)mineVisible {
    NSMutableArray *items = [NSMutableArray array];
    for (NSMenuItem *m in _trackedMenu.itemArray)
        if (!m.hidden)
            [items addObject:m];
    return items;
}
- (void)drawRect:(NSRect)dirty {
    NSArray *items = [self mineVisible];
    CGFloat rowHeight=[_button minePopupRowHeight];
    [NSColor.whiteColor setFill];
    NSRectFill(_listRect);
    [NSColor.grayColor setStroke];
    NSFrameRect(_listRect);
    [NSGraphicsContext saveGraphicsState];
    @try {
        NSRectClip(_listRect);
        CGFloat y = _listRect.origin.y;
        for (NSUInteger i = _offset; i < items.count && y < NSMaxY(_listRect); i++, y += rowHeight) {
            NSMenuItem *m = items[i];
            NSRect row = NSMakeRect(_listRect.origin.x + 1, y + 1, _listRect.size.width - 2, rowHeight-2);
            if ((NSInteger)i == _hover && m.enabled && !m.separatorItem) {
                [[NSColor colorWithSRGBRed:.18 green:.43 blue:.8 alpha:1] setFill];
                NSRectFill(row);
            }
            if (m.separatorItem) {
                [NSColor.grayColor setFill];
                NSRectFill(NSMakeRect(row.origin.x + 4, y + rowHeight/2, row.size.width - 8, 1));
            } else
                [m.title drawInRect:NSMakeRect(row.origin.x + 5, y + 2, row.size.width - 10, rowHeight-4)
                     withAttributes:@{
                         NSForegroundColorAttributeName : !m.enabled ? NSColor.disabledControlTextColor
                         : (NSInteger)i == _hover                    ? NSColor.whiteColor
                                                                     : NSColor.blackColor
                     }];
        }
    } @finally {
        [NSGraphicsContext restoreGraphicsState];
    }
}
- (void)setHover:(NSInteger)i {
    if (_hover != i) {
        NSArray *items = [self mineVisible];
        [_trackedMenu mineWillHighlightItem:i >= 0 && i < (NSInteger)items.count ? items[i] : nil];
    }
    _hover = i;
    NSInteger rows = (NSInteger)(_listRect.size.height / [_button minePopupRowHeight]);
    if (rows < 1)
        rows = 1;
    if (i >= 0 && i < _offset)
        _offset = i;
    else if (i >= _offset + rows)
        _offset = i - rows + 1;
    [self setNeedsDisplay:YES];
}
- (void)moveAt:(NSPoint)p {
    self.hover =
        NSPointInRect(p, _listRect) ? _offset + (NSInteger)((p.y - _listRect.origin.y) / [_button minePopupRowHeight]) : -1;
}
- (void)scrollWheel:(NSEvent *)e {
    NSInteger rows = (NSInteger)(_listRect.size.height / [_button minePopupRowHeight]),
              last = (NSInteger)[self mineVisible].count - (rows > 0 ? rows : 1);
    if (e.scrollingDeltaY < 0 && _offset < last)
        _offset++;
    else if (e.scrollingDeltaY > 0 && _offset > 0)
        _offset--;
    self.hover = -1;
    [self setNeedsDisplay:YES];
}
- (void)scrollIndex:(NSInteger)index toTop:(BOOL)top {
    NSInteger count=[self mineVisible].count;
    if(index<0 || index>=count)return;
    NSInteger rows=(NSInteger)(_listRect.size.height/[_button minePopupRowHeight]);
    if(rows<1)rows=1;
    if(top)_offset=index;
    else if(index<_offset)_offset=index;
    else if(index>=_offset+rows)_offset=index-rows+1;
    if(_offset>count-rows)_offset=count>rows ? count-rows : 0;
    [self setNeedsDisplay:YES];
}
- (void)choose {
    NSArray *a = [self mineVisible];
    NSMenuItem *m = _hover >= 0 && _hover < (NSInteger)a.count ? a[_hover] : nil;
    if (m && (!m.enabled || m.separatorItem))
        return;
    [_button mineFinish:self item:m];
}
- (void)mouseDown:(NSEvent *)e {
    [self moveAt:[self convertPoint:e.locationInWindow fromView:nil]];
    if (_hover < 0)
        [self choose];
}
- (void)mouseDragged:(NSEvent *)e {
    [self moveAt:[self convertPoint:e.locationInWindow fromView:nil]];
}
- (void)mouseUp:(NSEvent *)e {
    [self moveAt:[self convertPoint:e.locationInWindow fromView:nil]];
    [self choose];
}
- (BOOL)mineAcceptsUncapturedMouseUp { return _button != nil; }
- (void)keyDown:(NSEvent *)e {
    if (e.keyCode == 53) {
        [_button mineFinish:self item:nil];
        return;
    }
    if (e.keyCode == 36 || e.keyCode == 76) {
        [self choose];
        return;
    }
    if (e.keyCode != 125 && e.keyCode != 126) {
        [super keyDown:e];
        return;
    }
    NSArray *items = [self mineVisible];
    NSInteger n = items.count;
    if (!n)
        return;
    NSInteger i = _hover;
    for (NSInteger tries = 0; tries < n; tries++) {
        i = (i + (e.keyCode == 125 ? 1 : -1) + n) % n;
        NSMenuItem *m = items[i];
        if (m.enabled && !m.separatorItem) {
            self.hover = i;
            break;
        }
    }
}
- (BOOL)mineHandleTrackingKeyEquivalent:(NSEvent *)event {
    if (!_button || event.type!=NSEventTypeKeyDown)
        return NO;
    switch(event.keyCode) {
    case 53:case 36:case 76:case 125:case 126:
        [self keyDown:event];return YES;
    default:return NO;
    }
}
- (void)dealloc {
    [_trackedMenu release];
    [super dealloc];
}
@end
@implementation NSPopUpButton {
    MinePopupList *_list;
    __weak NSResponder *_previous;
}
- (CGFloat)minePopupRowHeight { return 22; }
- (NSInteger)minePopupVisibleRows { return NSIntegerMax; }
- (BOOL)minePopupScrollItem:(NSInteger)index toTop:(BOOL)top {
    if(!_list)return NO;
    [_list scrollIndex:index toTop:top];return YES;
}
+ (void)initialize {
    if (self == NSPopUpButton.class) {
        [self setCellClass:NSPopUpButtonCell.class];
        [self exposeBinding:NSSelectedTagBinding];
    }
}
+ (BOOL)automaticallyNotifiesObserversForKey:(NSString *)key {
    return [key isEqual:@"mineBindingSelectedTag"] ? NO : [super automaticallyNotifiesObserversForKey:key];
}
+ (NSSet *)keyPathsForValuesAffectingMineBindingSelectedTag { return [NSSet setWithObject:@"selectedTag"]; }
- (NSNumber *)mineBindingSelectedTag { return @(self.selectedTag); }
- (void)setMineBindingSelectedTag:(NSNumber *)value {
    if (value) [self selectItemWithTag:value.integerValue];else [self selectItem:nil];
}
- (instancetype)initWithFrame:(NSRect)r {
    return [self initWithFrame:r pullsDown:NO];
}
- (instancetype)initWithFrame:(NSRect)r pullsDown:(BOOL)b {
    if ((self = [super initWithFrame:r]))
        self.pullsDown = b;
    return self;
}
- (NSPopUpButtonCell *)mineChoice {
    return (NSPopUpButtonCell *)self.cell;
}
#define GET(T, name)                                                                               \
    -(T)name {                                                                                     \
        return self.mineChoice.name;                                                               \
    }
GET(NSArray *, itemArray)
    GET(NSArray *, itemTitles) GET(NSMenuItem *, lastItem) GET(NSMenuItem *, selectedItem)
        GET(NSString *, titleOfSelectedItem) GET(NSInteger, indexOfSelectedItem)
            GET(NSInteger, numberOfItems) GET(NSInteger, selectedTag) GET(BOOL, pullsDown)
                GET(BOOL, autoenablesItems) GET(NSMenu *, menu)
#undef GET
#define PASS(T, param, sel)                                                                        \
    -(void)sel : (T)param {                                                                        \
        [self.mineChoice sel:param];                                                               \
    }
                    PASS(BOOL, b, setPullsDown) PASS(BOOL, b, setAutoenablesItems)
                        PASS(NSMenu *, m, setMenu) PASS(NSString *, s, addItemWithTitle)
                            PASS(NSArray *, a, addItemsWithTitles)
                                PASS(NSInteger, i, removeItemAtIndex)
                                    PASS(NSString *, s, removeItemWithTitle)
                                        PASS(NSMenuItem *, m, selectItem)
                                            PASS(NSInteger, i, selectItemAtIndex)
                                                PASS(NSString *, s, selectItemWithTitle)
#undef PASS
    - (void)insertItemWithTitle : (NSString *)s atIndex : (NSInteger)i {
    [self.mineChoice insertItemWithTitle:s atIndex:i];
}
- (void)removeAllItems {
    [self.mineChoice removeAllItems];
}
- (void)synchronizeTitleAndSelectedItem {
    [self.mineChoice synchronizeTitleAndSelectedItem];
}
- (BOOL)selectItemWithTag:(NSInteger)t {
    return [self.mineChoice selectItemWithTag:t];
}
- (NSInteger)indexOfItem:(NSMenuItem *)m {
    return [self.mineChoice indexOfItem:m];
}
- (NSInteger)indexOfItemWithTitle:(NSString *)s {
    return [self.mineChoice indexOfItemWithTitle:s];
}
- (NSInteger)indexOfItemWithTag:(NSInteger)t {
    return [self.mineChoice indexOfItemWithTag:t];
}
- (NSMenuItem *)itemAtIndex:(NSInteger)i {
    return [self.mineChoice itemAtIndex:i];
}
- (NSString *)itemTitleAtIndex:(NSInteger)i {
    return [self.mineChoice itemTitleAtIndex:i];
}
- (NSMenuItem *)itemWithTitle:(NSString *)s {
    return [self.mineChoice itemWithTitle:s];
}
- (NSString *)stringValue {
    return self.mineChoice.stringValue;
}
- (void)setStringValue:(NSString *)s {
    [self.mineChoice setStringValue:s];
}
- (NSSize)intrinsicContentSize {
    return [self.mineChoice mineAlignmentSize];
}
- (NSEdgeInsets)alignmentRectInsets { return popupInsets(self.mineChoice); }
- (CGFloat)firstBaselineOffsetFromTop { return popupFirstBaseline(self.mineChoice); }
- (CGFloat)lastBaselineOffsetFromBottom { return popupLastBaseline(self.mineChoice); }
- (void)performClick:(id)sender {
    if (_list) {
        [self mineFinish:_list item:nil];
        return;
    }
    if (!self.enabled || !self.window)
        return;
    NSNotificationCenter *center = NSNotificationCenter.defaultCenter;
    [center postNotificationName:NSPopUpButtonWillPopUpNotification object:self];
    [center postNotificationName:NSPopUpButtonCellWillPopUpNotification object:self.cell];
    NSMenu *menu = [[self.menu retain] autorelease];
    [menu minePrepareForTracking];
    if (!menu.numberOfItems)
        return;
    if (self.autoenablesItems)
        for (NSMenuItem *item in menu.itemArray)
            if (item.action)
                [menu mineUpdateEnabledForItem:item];
    NSView *root = self.window.contentView;
    MinePopupList *list = [[MinePopupList alloc] initWithFrame:root.bounds];
    list.autoresizingMask = NSViewWidthSizable | NSViewHeightSizable;
    list.button = self;
    list.trackedMenu = menu;
    [root addSubview:list];
    _list = list;
    NSRect button = [list convertRect:self.bounds fromView:self];
    CGFloat width = self.cell.cellSize.width;
    if (width < button.size.width)
        width = button.size.width;
    if (width > list.bounds.size.width)
        width = list.bounds.size.width;
    NSInteger count = 0, selected = -1;
    for (NSMenuItem *m in menu.itemArray)
        if (!m.hidden) {
            if (m == self.selectedItem)
                selected = count;
            count++;
        }
    NSInteger visible=[self minePopupVisibleRows];
    CGFloat height = [self minePopupRowHeight] * (count<visible ? count : visible);
    if (height > list.bounds.size.height)
        height = list.bounds.size.height;
    CGFloat y = NSMaxY(button);
    if (y + height > NSMaxY(list.bounds))
        y = button.origin.y - height;
    if (y < list.bounds.origin.y)
        y = list.bounds.origin.y;
    CGFloat x = button.origin.x;
    if (x + width > NSMaxX(list.bounds))
        x = NSMaxX(list.bounds) - width;
    list.listRect = NSMakeRect(x, y, width, height);
    [menu mineWillOpen];
    list.hover = selected;
    _previous = self.window.firstResponder;
    [self.window makeFirstResponder:list];
    [NSNotificationCenter.defaultCenter addObserver:self
                                           selector:@selector(mineWindowClose:)
                                               name:NSWindowWillCloseNotification
                                             object:self.window];
    [NSNotificationCenter.defaultCenter addObserver:self
                                           selector:@selector(mineWindowClose:)
                                               name:NSWindowDidResignKeyNotification
                                             object:self.window];
}
- (void)mineWindowClose:(NSNotification *)note {
    if (_list)
        [self mineFinish:_list item:nil];
}
- (void)mineFinish:(MinePopupList *)list item:(NSMenuItem *)m {
    if (_list != list)
        return;
    [[m retain] autorelease];
    NSMenu *menu = [[list.trackedMenu retain] autorelease];
    NSWindow *w = self.window;
    [NSNotificationCenter.defaultCenter removeObserver:self
                                                  name:NSWindowWillCloseNotification
                                                object:w];
    [NSNotificationCenter.defaultCenter removeObserver:self
                                                  name:NSWindowDidResignKeyNotification
                                                object:w];
    if (w.firstResponder == list)
        [w makeFirstResponder:_previous == w ? nil : _previous];
    _previous = nil;
    list.button = nil;
    [list removeFromSuperview];
    [_list autorelease];
    _list = nil;
    [menu mineDidClose];
    if (m) {
        [self selectItem:m];
        if (m.action)
            [menu performActionForItemAtIndex:[menu indexOfItem:m]];
        else
            [self sendAction:self.action to:self.target];
    }
}
- (void)mouseDown:(NSEvent *)e {
    if([self mineHandleIgnoredMultiClick:e])return;
    [self performClick:self];
}
- (void)mouseDragged:(NSEvent *)e {
    if([self mineHandleIgnoredMultiClick:e])return;
    [_list moveAt:[_list convertPoint:e.locationInWindow fromView:nil]];
}
- (void)mouseUp:(NSEvent *)e {
    if([self mineHandleIgnoredMultiClick:e])return;
    if (!_list)
        return;
    NSPoint p = [_list convertPoint:e.locationInWindow fromView:nil];
    if (NSPointInRect(p, _list.listRect)) {
        [_list moveAt:p];
        [_list choose];
    }
}
- (void)viewWillMoveToWindow:(NSWindow *)w {
    if (_list && w != self.window)
        [self mineFinish:_list item:nil];
    [super viewWillMoveToWindow:w];
}
- (void)mineVisibility:(BOOL)visible will:(BOOL)will {
    // A reusable modal panel is commonly ordered out rather than closed.
    // End tracking before its view tree disappears so no list survives reuse.
    if (!visible && will && _list)
        [self mineFinish:_list item:nil];
    [super mineVisibility:visible will:will];
}
- (void)dealloc {
    _list.button = nil;
    [_list removeFromSuperview];
    [_list release];
    [super dealloc];
}
@end
