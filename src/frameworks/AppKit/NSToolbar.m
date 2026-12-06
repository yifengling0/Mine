/* SPDX-License-Identifier: MIT */
#import "../Foundation/FoundationPrivate.h"
#import "AppKitPrivate.h"
#include <math.h>

NSToolbarItemIdentifier const NSToolbarSpaceItemIdentifier = @"NSToolbarSpaceItem";

@interface NSToolbar (MineItems)
- (void)mineItemChanged;
- (void)mineActivate:(NSToolbarItem *)item;
- (void)mineLoadItems;
@end
@interface NSToolbarItem (MineItem)
- (void)mineSetToolbar:(NSToolbar *)toolbar;
- (void)mineSetView:(NSView *)view notify:(BOOL)notify;
- (void)mineSetMinimumSizeForLayout:(NSSize)size;
@end
@interface NSObject (MineToolbarValidation)
- (BOOL)validateUserInterfaceItem:(id)item;
@end

@implementation NSToolbarItem {
    NSString *_identifier;
    __weak NSToolbar *_toolbar;
    __weak id _target;
}
@synthesize label=_label, paletteLabel=_paletteLabel, toolTip=_toolTip, title=_title, image=_image, view=_view,
    menuFormRepresentation=_menuFormRepresentation, action=_action, enabled=_enabled, bordered=_bordered,
    navigational=_navigational, autovalidates=_autovalidates, visibilityPriority=_visibilityPriority,
    minSize=_minSize, maxSize=_maxSize;
- (instancetype)initWithItemIdentifier:(NSToolbarItemIdentifier)identifier {
    if (!identifier) mineRaise(NSInvalidArgumentException, @"A toolbar item needs an identifier");
    if ((self=[super init])) {
        _identifier=[identifier copy]; _enabled=YES; _autovalidates=YES;
        _label=[@"" copy]; _paletteLabel=[@"" copy]; _title=[@"" copy];
    }
    return self;
}
- (NSToolbarItemIdentifier)itemIdentifier { return _identifier; }
- (NSToolbar *)toolbar { return _toolbar; }
- (BOOL)allowsDuplicatesInToolbar { return NO; }
- (void)mineSetToolbar:(NSToolbar *)toolbar { _toolbar=toolbar; }
- (id)target { return _target; }
- (void)setTarget:(id)target { _target=target; [_toolbar mineItemChanged]; }
- (void)setAction:(SEL)action { _action=action; [_toolbar mineItemChanged]; }
- (void)setLabel:(NSString *)text {
    NSString *copy=[(text ?: @"") copy]; [_label release]; _label=copy;
    [_toolbar mineItemChanged];
}
- (void)setTitle:(NSString *)text {
    NSString *copy=[(text ?: @"") copy]; [_title release]; _title=copy;
    [_toolbar mineItemChanged];
}
- (void)setPaletteLabel:(NSString *)text {
    NSString *copy=[(text ?: @"") copy]; [_paletteLabel release]; _paletteLabel=copy;
}
- (void)setToolTip:(NSString *)text {
    NSString *copy=[text copy]; [_toolTip release]; _toolTip=copy;
}
- (void)setImage:(NSImage *)image {
    [image retain]; [_image release]; _image=image; [_toolbar mineItemChanged];
}
- (void)setView:(NSView *)view {
    [self mineSetView:view notify:YES];
}
- (void)mineSetView:(NSView *)view notify:(BOOL)notify {
    if (view==_view) return;
    [view retain]; [_view removeFromSuperview]; [_view release]; _view=view;
    if (notify) [_toolbar mineItemChanged];
}
- (void)setMenuFormRepresentation:(NSMenuItem *)item {
    if (item==_menuFormRepresentation) return;
    [item retain]; [_menuFormRepresentation release]; _menuFormRepresentation=item;
}
- (void)setBordered:(BOOL)value {
    if (_bordered==value) return;
    _bordered=value;
    [_toolbar mineItemChanged];
}
- (void)setNavigational:(BOOL)value {
    if (_navigational==value) return;
    _navigational=value;
    [_toolbar mineItemChanged];
}
- (void)setEnabled:(BOOL)value {
    if (_enabled==value) return;
    _enabled=value;
    if ([_view isKindOfClass:NSControl.class]) [(NSControl *)_view setEnabled:value];
    [_toolbar mineItemChanged];
}
- (void)setMinSize:(NSSize)size { _minSize=size; [_toolbar mineItemChanged]; }
- (void)mineSetMinimumSizeForLayout:(NSSize)size { _minSize = size; }
- (void)setMaxSize:(NSSize)size { _maxSize=size; [_toolbar mineItemChanged]; }
- (void)validate {
    if (!_autovalidates || !_action) return;
    id target=[NSApplication.sharedApplication targetForAction:_action to:_target from:self];
    BOOL enabled=target!=nil;
    if (enabled && [target respondsToSelector:@selector(validateToolbarItem:)])
        enabled=[target validateToolbarItem:self];
    else if (enabled && [target respondsToSelector:@selector(validateUserInterfaceItem:)])
        enabled=[target validateUserInterfaceItem:self];
    self.enabled=enabled;
}
- (id)copyWithZone:(NSZone *)zone {
    NSToolbarItem *copy=[[[self class] alloc] initWithItemIdentifier:_identifier];
    copy.label=_label; copy.paletteLabel=_paletteLabel; copy.toolTip=_toolTip; copy.title=_title;
    copy.image=_image; copy.menuFormRepresentation=[[_menuFormRepresentation copy] autorelease];
    copy.target=_target; copy.action=_action; copy.tag=self.tag; copy.enabled=_enabled;
    copy.bordered=_bordered; copy.navigational=_navigational; copy.visibilityPriority=_visibilityPriority;
    copy.autovalidates=_autovalidates; copy.minSize=_minSize; copy.maxSize=_maxSize;
    // Views have one parent. A copy has independent item state; callers can supply a new view.
    return copy;
}
- (void)dealloc {
    [_identifier release]; [_label release]; [_paletteLabel release]; [_toolTip release]; [_title release];
    [_image release]; [_view release]; [_menuFormRepresentation release]; [super dealloc];
}
@end

@implementation NSSearchToolbarItem {
    NSSearchField *_searchField;
    BOOL _resignsFirstResponderWithCancel;
    CGFloat _preferredWidthForSearchField;
}
- (instancetype)initWithItemIdentifier:(NSToolbarItemIdentifier)identifier {
    if ((self=[super initWithItemIdentifier:identifier])) {
        _resignsFirstResponderWithCancel = YES;
        _preferredWidthForSearchField = 180.0;
        NSSearchField *field = [[[NSSearchField alloc] initWithFrame:NSMakeRect(0, 0, 180, 24)] autorelease];
        self.searchField = field;
    }
    return self;
}
- (NSSearchField *)searchField { return _searchField; }
- (void)setSearchField:(NSSearchField *)field {
    if (_searchField == field) return;
    [field retain]; [_searchField release]; _searchField = field;
    self.view = field;
}
- (BOOL)resignsFirstResponderWithCancel { return _resignsFirstResponderWithCancel; }
- (void)setResignsFirstResponderWithCancel:(BOOL)flag { _resignsFirstResponderWithCancel = !!flag; }
- (CGFloat)preferredWidthForSearchField { return _preferredWidthForSearchField; }
- (void)setPreferredWidthForSearchField:(CGFloat)width { _preferredWidthForSearchField = width; }
- (void)beginSearchInteraction {
    if (_searchField.window) [_searchField.window makeFirstResponder:_searchField];
}
- (void)endSearchInteraction {
    if (_searchField.window && _searchField.window.firstResponder == _searchField)
        [_searchField.window makeFirstResponder:nil];
}
- (void)dealloc { [_searchField release]; [super dealloc]; }
@end

@implementation NSMenuToolbarItem {
    NSSegmentedControl *_control;
    NSMenu *_menu;
    BOOL _showsIndicator;
}
- (instancetype)initWithItemIdentifier:(NSToolbarItemIdentifier)identifier {
    if ((self = [super initWithItemIdentifier:identifier])) {
        _showsIndicator = YES;
        _control = [[NSSegmentedControl alloc] initWithFrame:NSMakeRect(0, 0, 40, 24)];
        _control.trackingMode = NSSegmentSwitchTrackingMomentary;
        _control.target = self;
        _control.action = @selector(minePerformSegment:);
        self.view = _control;
        [self mineUpdateControl];
    }
    return self;
}
- (void)mineUpdateControl {
    if (!_control) return;
    BOOL split = _menu && self.action;
    _control.segmentCount = split ? 2 : 1;
    [_control setImage:self.image forSegment:0];
    NSString *caption = self.title.length ? self.title : self.label;
    if (_menu && !split && _showsIndicator)
        caption = caption.length ? [caption stringByAppendingString:@" ▾"] : @"▾";
    [_control setLabel:caption forSegment:0];
    if (split) {
        [_control setLabel:_showsIndicator ? @"▾" : @"" forSegment:1];
        [_control setWidth:24 forSegment:1];
    }
    NSSize size = _control.intrinsicContentSize;
    self.minSize = NSMakeSize(fmax(24, size.width), fmax(22, size.height));
    _control.frame = (NSRect){_control.frame.origin, self.minSize};
}
- (void)minePerformSegment:(NSSegmentedControl *)sender {
    if (!self.enabled) return;
    if (_menu && (!self.action || sender.selectedSegment == 1)) {
        NSSegmentedControl *anchor = [[sender retain] autorelease];
        NSPoint origin = NSMakePoint(0, anchor.isFlipped ? NSHeight(anchor.bounds) : 0);
        [_menu popUpMenuPositioningItem:nil atLocation:origin inView:anchor];
    } else if (self.action) {
        if (self.toolbar) [self.toolbar mineActivate:self];
        else [NSApplication.sharedApplication sendAction:self.action to:self.target from:self];
    }
}
- (NSMenu *)menu { return _menu; }
- (void)setMenu:(NSMenu *)menu {
    if (menu == _menu) return;
    [menu retain]; [_menu release]; _menu = menu;
    [self mineUpdateControl];
}
- (BOOL)showsIndicator { return _showsIndicator; }
- (void)setShowsIndicator:(BOOL)showsIndicator { _showsIndicator = showsIndicator; [self mineUpdateControl]; }
- (void)setAction:(SEL)action { [super setAction:action]; [self mineUpdateControl]; }
- (void)setTitle:(NSString *)title { [super setTitle:title]; [self mineUpdateControl]; }
- (void)setLabel:(NSString *)label { [super setLabel:label]; [self mineUpdateControl]; }
- (void)setImage:(NSImage *)image { [super setImage:image]; [self mineUpdateControl]; }
- (NSMenuItem *)menuFormRepresentation {
    NSMenuItem *item = [super menuFormRepresentation];
    if (item || !_menu) return item;
    NSString *title = self.label.length ? self.label : self.title;
    item = [[[NSMenuItem alloc] initWithTitle:title action:NULL keyEquivalent:@""] autorelease];
    item.submenu = _menu;
    return item;
}
- (id)copyWithZone:(NSZone *)zone {
    NSMenuToolbarItem *copy = [super copyWithZone:zone];
    copy.menu = [[_menu copy] autorelease];
    copy.showsIndicator = _showsIndicator;
    return copy;
}
- (void)dealloc { [_control release]; [_menu release]; [super dealloc]; }
@end

@implementation NSToolbarItemGroup {
    NSArray<NSToolbarItem *> *_subitems;
    NSSegmentedControl *_segments;
    NSButton *_collapsed;
    NSToolbarItemGroupControlRepresentation _representation;
    NSToolbarItemGroupSelectionMode _selectionMode;
    NSInteger _selectedIndex;
    BOOL _automaticCollapsed;
}
- (instancetype)initWithItemIdentifier:(NSToolbarItemIdentifier)identifier {
    if ((self = [super initWithItemIdentifier:identifier])) _selectedIndex = -1;
    return self;
}
+ (instancetype)mineGroupWithIdentifier:(NSToolbarItemIdentifier)identifier values:(NSArray *)values
                                   mode:(NSToolbarItemGroupSelectionMode)mode labels:(NSArray *)labels
                                 target:(id)target action:(SEL)action {
    NSToolbarItemGroup *group = [[[self alloc] initWithItemIdentifier:identifier] autorelease];
    [group mineInstallControls];
    NSMutableArray *items = [NSMutableArray arrayWithCapacity:values.count];
    for (NSUInteger index = 0; index < values.count; ++index) {
        NSToolbarItem *item = [[[NSToolbarItem alloc] initWithItemIdentifier:
            [NSString stringWithFormat:@"%@.%lu", identifier, (unsigned long)index]] autorelease];
        id value = values[index];
        if ([value isKindOfClass:NSImage.class]) item.image = value;
        else item.title = value;
        item.label = index < labels.count ? labels[index] : item.title;
        [items addObject:item];
    }
    group.subitems = items;
    group.selectionMode = mode;
    group.target = target;
    group.action = action;
    return group;
}
+ (instancetype)groupWithItemIdentifier:(NSToolbarItemIdentifier)identifier titles:(NSArray *)titles
                         selectionMode:(NSToolbarItemGroupSelectionMode)mode labels:(NSArray *)labels
                                target:(id)target action:(SEL)action {
    return [self mineGroupWithIdentifier:identifier values:titles mode:mode labels:labels target:target action:action];
}
+ (instancetype)groupWithItemIdentifier:(NSToolbarItemIdentifier)identifier images:(NSArray *)images
                         selectionMode:(NSToolbarItemGroupSelectionMode)mode labels:(NSArray *)labels
                                target:(id)target action:(SEL)action {
    return [self mineGroupWithIdentifier:identifier values:images mode:mode labels:labels target:target action:action];
}
- (void)mineInstallControls {
    _segments = [[NSSegmentedControl alloc] initWithFrame:NSMakeRect(0, 0, 40, 24)];
    _segments.target = self;
    _segments.action = @selector(mineSelectSegment:);
    _collapsed = [[NSButton buttonWithTitle:@"▾" target:self action:@selector(mineShowChoices:)] retain];
    [self mineUpdateRepresentation];
}
- (void)mineUpdateRepresentation {
    if (!_segments) return;
    NSString *label = self.label.length ? self.label : self.title;
    _collapsed.title = label.length ? [label stringByAppendingString:@" ▾"] : @"▾";
    [self mineApplyRepresentation];
    [self.toolbar mineItemChanged];
}
- (BOOL)mineAutomaticallyResizes {
    return _segments && _representation == NSToolbarItemGroupControlRepresentationAutomatic;
}
- (NSSize)mineSizeWhenCollapsed:(BOOL)collapsed {
    NSSize size = (collapsed ? (NSControl *)_collapsed : _segments).intrinsicContentSize;
    return NSMakeSize(fmax(24, size.width), fmax(22, size.height));
}
- (void)mineApplyRepresentation {
    BOOL collapsed = _representation == NSToolbarItemGroupControlRepresentationCollapsed ||
                     ([self mineAutomaticallyResizes] && _automaticCollapsed);
    NSControl *control = collapsed ? (NSControl *)_collapsed : _segments;
    NSSize size = [self mineSizeWhenCollapsed:collapsed];
    control.frame = (NSRect){control.frame.origin, size};
    control.enabled = self.enabled;
    [self mineSetMinimumSizeForLayout:size];
    [self mineSetView:control notify:NO];
}
- (void)mineSetAutomaticCollapsed:(BOOL)collapsed {
    if (_automaticCollapsed == collapsed) return;
    _automaticCollapsed = collapsed;
    [self mineApplyRepresentation];
}
- (NSArray *)subitems { return _subitems ?: @[]; }
- (void)setSubitems:(NSArray *)items {
    for (id item in items)
        if (![item isKindOfClass:NSToolbarItem.class] || [item isKindOfClass:NSToolbarItemGroup.class])
            mineRaise(NSInvalidArgumentException, @"A toolbar group requires nongroup toolbar items");
    NSArray *copy = [items copy]; [_subitems release]; _subitems = copy;
    _selectedIndex = -1;
    _segments.segmentCount = _subitems.count;
    _segments.selectedSegment = -1;
    for (NSUInteger index = 0; index < _subitems.count; ++index) {
        NSToolbarItem *item = _subitems[index];
        [_segments setLabel:item.title.length ? item.title : item.image ? @"" : item.label forSegment:index];
        [_segments setImage:item.image forSegment:index];
        [_segments setEnabled:item.enabled forSegment:index];
    }
    [self mineUpdateRepresentation];
}
- (NSToolbarItemGroupSelectionMode)selectionMode { return _selectionMode; }
- (void)setSelectionMode:(NSToolbarItemGroupSelectionMode)mode {
    if (mode < NSToolbarItemGroupSelectionModeSelectOne || mode > NSToolbarItemGroupSelectionModeMomentary) return;
    _selectionMode = mode;
    _segments.trackingMode = (NSSegmentSwitchTracking)mode;
}
- (NSToolbarItemGroupControlRepresentation)controlRepresentation { return _representation; }
- (void)setControlRepresentation:(NSToolbarItemGroupControlRepresentation)type {
    _representation = type;
    _automaticCollapsed = NO;
    [self mineUpdateRepresentation];
}
- (void)setLabel:(NSString *)label { [super setLabel:label]; [self mineUpdateRepresentation]; }
- (void)setTitle:(NSString *)title { [super setTitle:title]; [self mineUpdateRepresentation]; }
- (NSInteger)selectedIndex { return _selectedIndex; }
- (void)setSelectedIndex:(NSInteger)index {
    if (index == -1) { _selectedIndex = -1; _segments.selectedSegment = -1; }
    else [self setSelected:YES atIndex:index];
}
- (void)setSelected:(BOOL)selected atIndex:(NSInteger)index {
    if (index < 0 || (NSUInteger)index >= _subitems.count) return;
    [_segments setSelected:selected forSegment:index];
    if (selected) _selectedIndex = index;
    else if (_selectedIndex == index) _selectedIndex = _segments ? _segments.selectedSegment : -1;
}
- (BOOL)isSelectedAtIndex:(NSInteger)index {
    if (index < 0 || (NSUInteger)index >= _subitems.count) return NO;
    return _segments ? [_segments isSelectedForSegment:index] : index == _selectedIndex;
}
- (void)mineSendSelection {
    if (self.action) [NSApplication.sharedApplication sendAction:self.action to:self.target from:self];
}
- (void)mineSelectSegment:(NSSegmentedControl *)control {
    _selectedIndex = control.selectedSegment;
    @try { [self mineSendSelection]; }
    @finally { if (_selectionMode == NSToolbarItemGroupSelectionModeMomentary) _selectedIndex = -1; }
}
- (void)minePickMenuChoice:(NSMenuItem *)item {
    BOOL selected = _selectionMode != NSToolbarItemGroupSelectionModeSelectAny || ![self isSelectedAtIndex:item.tag];
    [self setSelected:selected atIndex:item.tag];
    @try { [self mineSendSelection]; }
    @finally { if (_selectionMode == NSToolbarItemGroupSelectionModeMomentary) self.selectedIndex = -1; }
}
- (void)mineShowChoices:(NSButton *)button {
    NSMenu *menu = [[[NSMenu alloc] initWithTitle:self.label] autorelease];
    menu.autoenablesItems = NO;
    for (NSUInteger index = 0; index < _subitems.count; ++index) {
        NSToolbarItem *subitem = _subitems[index];
        NSString *title = subitem.label.length ? subitem.label : subitem.title;
        NSMenuItem *item = [[[NSMenuItem alloc] initWithTitle:title action:@selector(minePickMenuChoice:)
                                             keyEquivalent:@""] autorelease];
        item.target = self;
        item.tag = index;
        item.image = subitem.image;
        item.enabled = subitem.enabled;
        item.state = [self isSelectedAtIndex:index] ? NSControlStateValueOn : NSControlStateValueOff;
        [menu addItem:item];
    }
    [menu popUpMenuPositioningItem:nil atLocation:NSMakePoint(0, button.isFlipped ? NSHeight(button.bounds) : 0)
                          inView:button];
}
- (id)copyWithZone:(NSZone *)zone {
    NSToolbarItemGroup *copy = [super copyWithZone:zone];
    if (_segments) [copy mineInstallControls];
    NSMutableArray *items = [NSMutableArray arrayWithCapacity:_subitems.count];
    for (NSToolbarItem *subitem in _subitems) [items addObject:[[subitem copy] autorelease]];
    copy.subitems = items;
    copy.controlRepresentation = _representation;
    copy.selectionMode = _selectionMode;
    for (NSUInteger index = 0; index < _subitems.count; ++index)
        if ([self isSelectedAtIndex:index]) [copy setSelected:YES atIndex:index];
    if (_selectedIndex >= 0) copy.selectedIndex = _selectedIndex;
    return copy;
}
- (void)dealloc { [_subitems release]; [_segments release]; [_collapsed release]; [super dealloc]; }
@end

@implementation NSTrackingSeparatorToolbarItem {
    NSSplitView *_splitView;
    NSInteger _dividerIndex;
}
+ (instancetype)trackingSeparatorToolbarItemWithIdentifier:(NSToolbarItemIdentifier)identifier
                                                 splitView:(NSSplitView *)splitView dividerIndex:(NSInteger)index {
    NSTrackingSeparatorToolbarItem *item = [[[self alloc] initWithItemIdentifier:identifier] autorelease];
    item.splitView = splitView;
    item.dividerIndex = index;
    return item;
}
- (NSSplitView *)splitView { return _splitView; }
- (void)setSplitView:(NSSplitView *)splitView {
    if (_splitView == splitView) return;
    NSNotificationCenter *center = NSNotificationCenter.defaultCenter;
    if (_splitView) [center removeObserver:self name:NSSplitViewDidResizeSubviewsNotification object:_splitView];
    [splitView retain]; [_splitView release]; _splitView = splitView;
    if (_splitView) [center addObserver:self selector:@selector(mineSplitViewChanged:)
        name:NSSplitViewDidResizeSubviewsNotification object:_splitView];
    [self.toolbar mineItemChanged];
}
- (NSInteger)dividerIndex { return _dividerIndex; }
- (void)setDividerIndex:(NSInteger)index {
    if (_dividerIndex == index) return;
    _dividerIndex = index;
    [self.toolbar mineItemChanged];
}
- (void)mineSplitViewChanged:(NSNotification *)notification { [self.toolbar mineItemChanged]; }
- (CGFloat)mineDividerInView:(NSView *)toolbarView {
    if (!_splitView.isVertical || !_splitView.window || _splitView.window != toolbarView.window ||
        _dividerIndex < 0) return NAN;
    NSArray<NSView *> *panes = _splitView.arrangedSubviews;
    if ((NSUInteger)_dividerIndex + 1 >= panes.count) return NAN;
    NSView *leading = panes[_dividerIndex], *trailing = panes[_dividerIndex + 1];
    if ([_splitView isSubviewCollapsed:leading] || [_splitView isSubviewCollapsed:trailing]) return NAN;
    CGFloat center = (NSMaxX(leading.frame) + NSMinX(trailing.frame)) * 0.5;
    return [_splitView convertPoint:NSMakePoint(center, 0) toView:toolbarView].x;
}
- (id)copyWithZone:(NSZone *)zone {
    NSTrackingSeparatorToolbarItem *copy = [super copyWithZone:zone];
    copy.splitView = _splitView;
    copy.dividerIndex = _dividerIndex;
    return copy;
}
- (void)dealloc {
    [NSNotificationCenter.defaultCenter removeObserver:self];
    [_splitView release];
    [super dealloc];
}
@end

static BOOL trackingSeparator(NSToolbarItem *item) {
    return [item isKindOfClass:NSTrackingSeparatorToolbarItem.class];
}
static BOOL flexible(NSToolbarItem *item) {
    return [item.itemIdentifier isEqual:NSToolbarFlexibleSpaceItemIdentifier];
}
static BOOL spacer(NSToolbarItem *item) {
    return flexible(item) || [item.itemIdentifier isEqual:NSToolbarSpaceItemIdentifier];
}
static NSSize customSize(NSToolbarItem *item) {
    NSSize size=item.view.frame.size, min=item.minSize, max=item.maxSize;
    if (min.width>0 || max.width>0) size.width=fmax(0,min.width);
    if (min.height>0) size.height=min.height;
    if (max.width>0 && size.width>max.width) size.width=max.width;
    if (max.height>0 && size.height>max.height) size.height=max.height;
    return size;
}
static BOOL toolbarOverlaysContent(NSWindow *window) {
    return (window.styleMask & NSWindowStyleMaskFullSizeContentView) &&
           (window.titlebarAppearsTransparent || window.titleVisibility == NSWindowTitleHidden);
}
@interface MineToolbarItemView : NSView {
    NSToolbarItem *_item;
    __weak NSToolbar *_toolbar;
    BOOL _pressed;
}
- (instancetype)initWithItem:(NSToolbarItem *)item toolbar:(NSToolbar *)toolbar;
- (void)mineLayoutCustomView;
@end
@implementation MineToolbarItemView
- (instancetype)initWithItem:(NSToolbarItem *)item toolbar:(NSToolbar *)toolbar {
    if ((self=[super initWithFrame:NSZeroRect])) { _item=[item retain]; _toolbar=toolbar; }
    return self;
}
- (void)mineLayoutCustomView {
    NSView *view=_item.view;
    for (NSView *old in self.subviews) if (old!=view) [old removeFromSuperview];
    if (!view) return;
    if (view.superview!=self) [self addSubview:view];
    NSSize size=customSize(_item);
    size.width=fmax(0,NSWidth(self.bounds)-8);
    CGFloat labelHeight=_item.label.length && (_toolbar.displayMode==NSToolbarDisplayModeDefault ||
        _toolbar.displayMode==NSToolbarDisplayModeIconAndLabel) ? 14 : 0;
    view.frame=NSMakeRect((NSWidth(self.bounds)-size.width)/2,
        labelHeight+(NSHeight(self.bounds)-labelHeight-size.height)/2,size.width,size.height);
}
- (NSView *)hitTest:(NSPoint)point {
    if (trackingSeparator(_item)) return nil;
    NSView *hit = [super hitTest:point];
    NSWindow *window = self.window;
    if (!toolbarOverlaysContent(window)) return hit;
    NSView *custom = _item.view;
    if (hit == self && (custom || spacer(_item))) return nil;
    if (!hit || !custom || [hit isKindOfClass:NSControl.class]) return hit;
    NSPoint windowPoint = [self.superview convertPoint:point toView:nil];
    CGFloat titlebarBottom = NSHeight(window.frame) - [window mineTitlebarHeight];
    // A custom toolbar backdrop can handle drags within the titlebar. Below
    // it, the backdrop and any full-size wrapper leave the content reachable.
    if (windowPoint.y < titlebarBottom &&
        (hit == custom || (hit.subviews.count &&
         NSEqualRects([hit convertRect:hit.bounds toView:custom], custom.bounds))))
        return nil;
    return hit;
}
- (void)drawRect:(NSRect)dirty {
    if (spacer(_item)) return;
    NSRect bounds=self.bounds;
    if (trackingSeparator(_item)) {
        [[NSColor colorWithCalibratedWhite:0.55 alpha:0.45] setFill];
        NSRectFill(NSMakeRect(NSMaxX(bounds)-1, NSMinY(bounds)+4, 1, fmax(0, NSHeight(bounds)-8)));
        return;
    }
    BOOL selected=[_toolbar.selectedItemIdentifier isEqual:_item.itemIdentifier];
    if (_pressed || selected) {
        [[NSColor colorWithCalibratedWhite:_pressed ? .65 : .79 alpha:1] setFill];
        NSRectFill(NSInsetRect(bounds,2,2));
    }
    BOOL label=_item.view ? (_toolbar.displayMode==NSToolbarDisplayModeDefault ||
        _toolbar.displayMode==NSToolbarDisplayModeIconAndLabel) :
        _toolbar.displayMode!=NSToolbarDisplayModeIconOnly;
    BOOL icon=!_item.view && _toolbar.displayMode!=NSToolbarDisplayModeLabelOnly;
    CGFloat imageSize=_toolbar.sizeMode==NSToolbarSizeModeSmall ? 20 : 24;
    if (icon && _item.image) {
        NSRect rect=NSMakeRect((NSWidth(bounds)-imageSize)/2,
                               (NSHeight(bounds)-imageSize+(label ? 14 : 0))/2,imageSize,imageSize);
        [_item.image drawInRect:rect fromRect:NSZeroRect operation:NSCompositeSourceOver
                      fraction:_item.enabled ? 1 : .4];
    }
    if (label) {
        NSDictionary *attributes=@{NSFontAttributeName:[NSFont systemFontOfSize:11],
            NSForegroundColorAttributeName:_item.enabled ? NSColor.blackColor : NSColor.grayColor};
        NSSize size=[_item.label sizeWithAttributes:attributes];
        CGFloat width=NSWidth(bounds)-8;
        if (size.width<width) width=size.width;
        [_item.label drawInRect:NSMakeRect((NSWidth(bounds)-width)/2,
            (icon || _item.view) ? 3 : (NSHeight(bounds)-size.height)/2,width,size.height) withAttributes:attributes];
    }
}
- (void)mouseDown:(NSEvent *)event {
    [_item validate];
    if (_item.enabled && !spacer(_item) && !_item.view) {
        _pressed=YES; self.needsDisplay=YES;
    }
}
- (void)mouseUp:(NSEvent *)event {
    BOOL invoke=_pressed && NSPointInRect([self convertPoint:event.locationInWindow fromView:nil],self.bounds);
    _pressed=NO; self.needsDisplay=YES;
    if (invoke) [_toolbar mineActivate:_item];
}
- (void)dealloc { [_item release]; [super dealloc]; }
@end

@interface MineToolbarView : NSView
@property(assign) NSToolbar *toolbar;
@end
@implementation MineToolbarView
- (NSView *)hitTest:(NSPoint)point {
    NSView *hit=[super hitTest:point];
    NSWindow *window = self.window;
    if (hit == self && toolbarOverlaysContent(window) &&
        ([window mineUsesContentTitlebar] || point.y < NSHeight(window.frame) - [window mineTitlebarHeight]))
        return nil;
    return hit;
}
- (void)drawRect:(NSRect)dirty {
    if ([self.window mineUsesContentTitlebar]) return;
    [[NSColor colorWithCalibratedWhite:.92 alpha:1] setFill]; NSRectFill(self.bounds);
    if (self.toolbar.showsBaselineSeparator) {
        [NSColor.lightGrayColor setFill];
        NSRectFill(NSMakeRect(0, 0, NSWidth(self.bounds), 1));
    }
}
@end

@implementation NSToolbar {
    NSString *_identifier, *_selected;
    NSToolbarItemIdentifier _centeredItemIdentifier;
    __weak id<NSToolbarDelegate> _delegate;
    __weak NSWindow *_window;
    NSMutableArray *_items;
    MineToolbarView *_view;
    BOOL _loaded, _visible, _restoringConfiguration;
    NSArray *_pendingIdentifiers;
}
@synthesize displayMode=_displayMode, sizeMode=_sizeMode;
@synthesize showsBaselineSeparator = _showsBaselineSeparator;
- (instancetype)initWithIdentifier:(NSToolbarIdentifier)identifier {
    if (!identifier) mineRaise(NSInvalidArgumentException,@"A toolbar needs an identifier");
    if ((self=[super init])) {
        _identifier=[identifier copy]; _items=[NSMutableArray new]; _visible=YES;
        _showsBaselineSeparator = YES;
        _view=[[MineToolbarView alloc] initWithFrame:NSZeroRect]; _view.toolbar=self;
    }
    return self;
}
- (NSToolbarIdentifier)identifier { return _identifier; }
- (id<NSToolbarDelegate>)delegate { return _delegate; }
- (void)setDelegate:(id<NSToolbarDelegate>)delegate {
    _delegate=delegate;
    if (!_items.count) _loaded=NO;
    if (_window) { [self mineLoadItems]; [self mineItemChanged]; }
}
- (void)mineLoadItems {
    if (_loaded) return;
    _loaded=YES;
    if (_pendingIdentifiers && _delegate) {
        NSArray *identifiers=[_pendingIdentifiers autorelease];
        _pendingIdentifiers=nil;
        [self setItemIdentifiers:identifiers];
        return;
    }
    if ([_delegate respondsToSelector:@selector(toolbarDefaultItemIdentifiers:)]) {
        NSArray *identifiers=[[_delegate toolbarDefaultItemIdentifiers:self] copy];
        for (NSString *identifier in identifiers)
            [self insertItemWithItemIdentifier:identifier atIndex:_items.count];
        [identifiers release];
    }
}
- (NSArray *)items { [self mineLoadItems]; return [[_items copy] autorelease]; }
- (NSArray *)itemIdentifiers {
    if (_pendingIdentifiers) return [[_pendingIdentifiers copy] autorelease];
    NSMutableArray *names=[NSMutableArray array];
    for (NSToolbarItem *item in self.items) [names addObject:item.itemIdentifier];
    return [[names copy] autorelease];
}
- (void)setItemIdentifiers:(NSArray *)identifiers {
    if (![identifiers isKindOfClass:NSArray.class]) return;
    for (id name in identifiers)
        if (![name isKindOfClass:NSString.class]) mineRaise(NSInvalidArgumentException,@"Invalid toolbar item identifier");
    if (!_delegate) { NSArray *copy=[identifiers copy]; [_pendingIdentifiers release]; _pendingIdentifiers=copy; return; }
    BOOL prior=_restoringConfiguration;
    _restoringConfiguration=YES;
    _loaded=YES;
    @try {
        while (_items.count) [self removeItemAtIndex:_items.count-1];
        for (NSString *name in identifiers) [self insertItemWithItemIdentifier:name atIndex:_items.count];
    } @finally { _restoringConfiguration=prior; [self mineItemChanged]; }
}
- (NSDictionary *)configurationDictionary {
    return @{@"TB Item Identifiers":self.itemIdentifiers, @"TB Display Mode":@(self.displayMode),
             @"TB Size Mode":@(self.sizeMode), @"TB Is Shown":@(self.visible)};
}
- (void)setConfigurationFromDictionary:(NSDictionary *)config {
    if (![config isKindOfClass:NSDictionary.class]) return;
    _restoringConfiguration=YES;
    @try {
        if (config[@"TB Item Identifiers"]) self.itemIdentifiers=config[@"TB Item Identifiers"];
        if (config[@"TB Display Mode"]) self.displayMode=[config[@"TB Display Mode"] unsignedIntegerValue];
        if (config[@"TB Size Mode"]) self.sizeMode=[config[@"TB Size Mode"] unsignedIntegerValue];
        if (config[@"TB Is Shown"]) self.visible=[config[@"TB Is Shown"] boolValue];
    } @finally { _restoringConfiguration=NO; [self mineItemChanged]; }
}
- (NSArray *)visibleItems {
    [self mineLayout];
    NSMutableArray *result=[NSMutableArray array];
    if (_visible) for (NSUInteger i=0;i<_items.count;++i)
        if (![[_view.subviews objectAtIndex:i] isHidden]) [result addObject:_items[i]];
    return [[result copy] autorelease];
}
- (void)insertItemWithItemIdentifier:(NSToolbarItemIdentifier)identifier atIndex:(NSInteger)index {
    [self mineLoadItems];
    if (index<0 || (NSUInteger)index>_items.count)
        mineRaise(NSRangeException,@"Invalid toolbar item index");
    NSToolbarItem *item=nil;
    if ([identifier isEqual:NSToolbarSpaceItemIdentifier] ||
        [identifier isEqual:NSToolbarFlexibleSpaceItemIdentifier])
        item=[[[NSToolbarItem alloc] initWithItemIdentifier:identifier] autorelease];
    else if ([_delegate respondsToSelector:@selector(toolbar:itemForItemIdentifier:willBeInsertedIntoToolbar:)])
        item=[_delegate toolbar:self itemForItemIdentifier:identifier willBeInsertedIntoToolbar:YES];
    if (!item) return;
    if (item.toolbar || ![item.itemIdentifier isEqual:identifier])
        mineRaise(NSInvalidArgumentException,@"Toolbar delegate returned an invalid item");
    [item mineSetToolbar:self]; [_items insertObject:item atIndex:index];
    MineToolbarItemView *view=[[[MineToolbarItemView alloc] initWithItem:item toolbar:self] autorelease];
    NSView *before=(NSUInteger)index<_view.subviews.count ? _view.subviews[index] : nil;
    [_view addSubview:view positioned:before ? NSWindowBelow : NSWindowAbove relativeTo:before];
    [self mineItemChanged];
}
- (void)removeItemAtIndex:(NSInteger)index {
    [self mineLoadItems];
    if (index<0 || (NSUInteger)index>=_items.count) mineRaise(NSRangeException,@"Invalid toolbar item index");
    NSToolbarItem *item=_items[index];
    if ([_selected isEqual:item.itemIdentifier]) self.selectedItemIdentifier=nil;
    [item mineSetToolbar:nil]; [_view.subviews[index] removeFromSuperview];
    [_items removeObjectAtIndex:index]; [self mineItemChanged];
}
- (NSToolbarItemIdentifier)selectedItemIdentifier { return _selected; }
- (void)setSelectedItemIdentifier:(NSToolbarItemIdentifier)identifier {
    NSString *copy=[identifier copy]; [_selected release]; _selected=copy; _view.needsDisplay=YES;
    for (NSView *view in _view.subviews) view.needsDisplay=YES;
}
- (NSToolbarItemIdentifier)centeredItemIdentifier { return _centeredItemIdentifier; }
- (void)setCenteredItemIdentifier:(NSToolbarItemIdentifier)identifier {
    if (_centeredItemIdentifier == identifier || [_centeredItemIdentifier isEqualToString:identifier])
        return;
    NSToolbarItemIdentifier copy = [identifier copy];
    [_centeredItemIdentifier release];
    _centeredItemIdentifier = copy;
    [self mineItemChanged];
}
- (void)mineActivate:(NSToolbarItem *)item {
    [item validate];
    if (!item.enabled || item.toolbar!=self) return;
    NSArray *selectable=[_delegate respondsToSelector:@selector(toolbarSelectableItemIdentifiers:)]
        ? [_delegate toolbarSelectableItemIdentifiers:self] : nil;
    if ([selectable containsObject:item.itemIdentifier]) self.selectedItemIdentifier=item.itemIdentifier;
    [NSApplication.sharedApplication sendAction:item.action to:item.target from:item];
}
- (void)validateVisibleItems {
    for (NSToolbarItem *item in self.visibleItems) if (!spacer(item)) [item validate];
}
- (void)setDisplayMode:(NSToolbarDisplayMode)mode { _displayMode=mode; [self mineItemChanged]; }
- (void)setSizeMode:(NSToolbarSizeMode)mode { _sizeMode=mode; [self mineItemChanged]; }
- (void)setShowsBaselineSeparator:(BOOL)showsSeparator {
    if (_showsBaselineSeparator == showsSeparator) return;
    _showsBaselineSeparator = showsSeparator;
    _view.needsDisplay = YES;
}
- (BOOL)isVisible { return _visible; }
- (void)setVisible:(BOOL)visible {
    if (_visible==visible) return;
    _visible=visible; _view.hidden=!visible; [self mineItemChanged];
}
- (NSWindow *)mineWindow { return _window; }
- (void)mineSetWindow:(NSWindow *)window { _window=window; if (window) [self mineLoadItems]; }
- (NSView *)mineView { return _view; }
- (CGFloat)mineHeight {
    if (!_visible) return 0;
    [self mineLoadItems];
    CGFloat height=16;
    BOOL label=_displayMode==NSToolbarDisplayModeDefault ||
        _displayMode==NSToolbarDisplayModeIconAndLabel;
    BOOL compact = _window.toolbarStyle == NSWindowToolbarStyleUnifiedCompact;
    BOOL small = compact || _sizeMode == NSToolbarSizeModeSmall;
    for (NSToolbarItem *item in _items) {
        if(spacer(item) || trackingSeparator(item))continue;
        CGFloat h=item.view ? customSize(item).height+(compact ? 4 : 6) :
            item.image ? (small ? 24 : 28) : (small ? 30 : 38);
        if(label && item.label.length)h+=14;
        if(isfinite(h) && h>height)height=h;
    }
    return height;
}
- (void)mineItemChanged {
    if (_restoringConfiguration) return;
    _view.needsDisplay=YES;
    for (NSView *view in _view.subviews) view.needsDisplay=YES;
    [_window mineToolbarChanged];
}
- (void)mineLayout {
    [self mineLoadItems];
    NSEdgeInsets insets=_window ? [_window mineToolbarInsets] : NSEdgeInsetsZero;
    CGFloat width=NSWidth(_view.bounds)-insets.right, height=NSHeight(_view.bounds), occupied=16+insets.left;
    NSUInteger flexCount=0;
    NSMutableArray *widths=[NSMutableArray array];
    NSMutableArray *expansionLimits=[NSMutableArray array];
    NSMutableIndexSet *automaticGroups = [NSMutableIndexSet indexSet];
    BOOL compact = _window.toolbarStyle == NSWindowToolbarStyleUnifiedCompact;
    NSMutableIndexSet *preferenceItems = _window.toolbarStyle == NSWindowToolbarStylePreference ?
        [NSMutableIndexSet indexSet] : nil;
    CGFloat preferenceWidth = 0;
    for (NSToolbarItem *item in _items) {
        CGFloat w;
        if (flexible(item)) { w=8; ++flexCount; }
        else if (spacer(item)) w=16;
        else if (trackingSeparator(item)) w=1;
        else if (item.view) {
            CGFloat minimum = customSize(item).width;
            if ([item isKindOfClass:NSToolbarItemGroup.class] && [(NSToolbarItemGroup *)item mineAutomaticallyResizes]) {
                [automaticGroups addIndex:widths.count];
                minimum = [(NSToolbarItemGroup *)item mineSizeWhenCollapsed:NO].width;
            }
            w = minimum + 8;
            if (item.maxSize.width > minimum)
                [expansionLimits addObject:@(item.maxSize.width - minimum)];
        }
        else {
            w=compact || _sizeMode==NSToolbarSizeModeSmall ? 40 : 48;
            if (_displayMode!=NSToolbarDisplayModeIconOnly) {
                CGFloat label=[item.label sizeWithAttributes:@{NSFontAttributeName:[NSFont systemFontOfSize:11]}].width+16;
                if (label>w) w=label;
            }
            [preferenceItems addIndex:widths.count];
            preferenceWidth = fmax(preferenceWidth, w);
        }
        if (!isfinite(w) || w<0) w=0;
        [widths addObject:@(w)]; occupied+=w;
    }
    for (NSUInteger index = preferenceItems ? preferenceItems.firstIndex : NSNotFound;
         index != NSNotFound; index = [preferenceItems indexGreaterThanIndex:index]) {
        occupied += preferenceWidth - [widths[index] doubleValue];
        widths[index] = @(preferenceWidth);
    }
    for (NSUInteger index = automaticGroups.firstIndex; index != NSNotFound;
         index = [automaticGroups indexGreaterThanIndex:index]) {
        NSToolbarItemGroup *item = (NSToolbarItemGroup *)_items[index];
        CGFloat expanded = [widths[index] doubleValue];
        CGFloat compact = [item mineSizeWhenCollapsed:YES].width + 8;
        BOOL collapsed = occupied > width && compact < expanded;
        [item mineSetAutomaticCollapsed:collapsed];
        if (collapsed) {
            widths[index] = @(compact);
            occupied -= expanded - compact;
        }
    }
    // Grow custom items up to their declared maxima before distributing the
    // remaining space to spacers. Use the minimums again on every resize.
    if (width > occupied && expansionLimits.count) {
        [expansionLimits sortUsingSelector:@selector(compare:)];
        CGFloat available = width - occupied, share = 0;
        NSUInteger count = expansionLimits.count;
        for (NSNumber *limit in expansionLimits) {
            share = fmin(limit.doubleValue, available / count);
            available -= share;
            --count;
        }
        for (NSUInteger i = 0; i < _items.count; ++i) {
            NSToolbarItem *item = _items[i];
            if (!item.view) continue;
            CGFloat base = [widths[i] doubleValue];
            CGFloat growth = fmin(share, item.maxSize.width - (base - 8));
            if (growth > 0) {
                widths[i] = @(base + growth);
                occupied += growth;
            }
        }
    }
    CGFloat extra=flexCount && width>occupied ? (width-occupied)/flexCount : 0, x=8+insets.left;
    NSUInteger leadingSpace = NSNotFound, trailingSpace = NSNotFound;
    CGFloat shift = 0;
    if (_centeredItemIdentifier && flexCount >= 2 && extra > 0) {
        CGFloat itemX = x;
        BOOL foundCenteredItem = NO;
        for (NSUInteger i = 0; i < _items.count; ++i) {
            NSToolbarItem *item = _items[i];
            CGFloat itemWidth = [widths[i] doubleValue];
            if (flexible(item)) {
                if (foundCenteredItem) {
                    trailingSpace = i;
                    shift = fmax(-extra, fmin(extra, shift));
                    break;
                }
                leadingSpace = i;
                itemWidth += extra;
            } else if (!foundCenteredItem && [item.itemIdentifier isEqualToString:_centeredItemIdentifier]) {
                if (leadingSpace == NSNotFound) break;
                shift = NSMidX(_view.bounds) - (itemX + itemWidth / 2);
                foundCenteredItem = YES;
            }
            itemX += itemWidth;
        }
        if (trailingSpace == NSNotFound) shift = 0;
    }
    for (NSUInteger i=0;i<_items.count;++i) {
        NSToolbarItem *item=_items[i]; MineToolbarItemView *view=(MineToolbarItemView *)_view.subviews[i];
        CGFloat w=[widths[i] doubleValue]+(flexible(item) ? extra : 0);
        if (i == leadingSpace) w += shift;
        if (i == trailingSpace) w -= shift;
        BOOL canTrack = YES;
        if (trackingSeparator(item)) {
            CGFloat divider = [(NSTrackingSeparatorToolbarItem *)item mineDividerInView:_view];
            canTrack = isfinite(divider) && divider >= x+1 && divider <= width;
            w = canTrack ? divider-x : 0;
        }
        view.frame=NSMakeRect(x,0,w,height); view.hidden=!_visible || !canTrack || x+w>width;
        [view mineLayoutCustomView]; x+=w;
    }
}
- (void)dealloc {
    for (NSToolbarItem *item in _items) [item mineSetToolbar:nil];
    [_view mineSetRootWindow:nil]; [_view release]; [_items release];
    [_pendingIdentifiers release]; [_identifier release]; [_selected release];
    [_centeredItemIdentifier release]; [super dealloc];
}
@end
