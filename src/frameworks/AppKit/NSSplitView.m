/* SPDX-License-Identifier: MIT */
#import "AppKitPrivate.h"
#include <math.h>
#include <sys/param.h>
NSNotificationName const NSSplitViewWillResizeSubviewsNotification =
    @"NSSplitViewWillResizeSubviewsNotification";
NSNotificationName const NSSplitViewDidResizeSubviewsNotification =
    @"NSSplitViewDidResizeSubviewsNotification";
// Keep the latest configuration visible to other split views while the short
// debounce avoids a preferences-file lock and write for every mouse motion.
static NSMutableDictionary *pendingSplitFrames;
static NSString *splitFramesKey(NSString *name) {
    return [@"NSSplitView Subview Frames " stringByAppendingString:name];
}
@implementation NSSplitView {
    __weak id<NSSplitViewDelegate> _splitDelegate;
    NSInteger _drag;
    CGFloat _offset;
    BOOL _adjusting;
    NSMapTable *_holdingPriorities;
    NSMutableArray<NSView *> *_explicitPanes;
    NSSplitViewAutosaveName _autosaveName;
    NSArray *_restoreFrames;
    NSTimer *_autosaveTimer;
    BOOL _autosaveDirty;
}
- (BOOL)mouseDownCanMoveWindow { return NO; }
- (instancetype)initWithFrame:(NSRect)f {
    if ((self = [super initWithFrame:f])) {
        _dividerStyle = NSSplitViewDividerStyleThick;
        _drag = -1;
    }
    return self;
}
- (instancetype)initWithCoder:(NSCoder *)coder {
    if ((self = [super initWithCoder:coder])) {
        if ([coder containsValueForKey:@"NSIsVertical"])
            self.vertical = [coder decodeBoolForKey:@"NSIsVertical"];
        if ([coder containsValueForKey:@"NSDividerStyle"])
            self.dividerStyle = [coder decodeIntegerForKey:@"NSDividerStyle"];
        if ([coder containsValueForKey:@"NSArrangesAllSubviews"] && ![coder decodeBoolForKey:@"NSArrangesAllSubviews"]) {
            _explicitPanes = [NSMutableArray new];
            for (NSView *view in [coder decodeObjectForKey:@"NSArrangedSubviews"])
                if ([self.subviews containsObject:view]) [_explicitPanes addObject:view];
        }
        self.autosaveName = [coder decodeObjectOfClass:NSString.class forKey:@"NSAutosaveName"];
    }
    return self;
}
- (void)encodeWithCoder:(NSCoder *)coder {
    [super encodeWithCoder:coder];
    [coder encodeBool:self.vertical forKey:@"NSIsVertical"];
    [coder encodeInteger:self.dividerStyle forKey:@"NSDividerStyle"];
    if (_autosaveName) [coder encodeObject:_autosaveName forKey:@"NSAutosaveName"];
    [coder encodeBool:self.arrangesAllSubviews forKey:@"NSArrangesAllSubviews"];
    if (_explicitPanes) [coder encodeObject:_explicitPanes forKey:@"NSArrangedSubviews"];
}
- (NSSplitViewAutosaveName)autosaveName { return _autosaveName; }
- (void)setAutosaveName:(NSSplitViewAutosaveName)name {
    if (name && ![name isKindOfClass:NSString.class])
        [NSException raise:NSInvalidArgumentException format:@"Invalid split view autosave name"];
    if (_autosaveName == name || [_autosaveName isEqualToString:name]) return;
    NSString *copy = [name copy];
    [self mineFlushAutosave];
    [_autosaveName release];_autosaveName = copy;
    [_restoreFrames release];_restoreFrames = nil;
    if (name.length) {
        NSString *key = splitFramesKey(name);
        @synchronized(NSSplitView.class) { _restoreFrames = [pendingSplitFrames[key] retain]; }
        if (!_restoreFrames) _restoreFrames = [[NSUserDefaults.standardUserDefaults arrayForKey:key] retain];
        self.needsLayout = YES;
        if (self.arrangedSubviews.count >= 2) [self adjustSubviews];
    }
}
- (void)mineCancelAutosaveTimer {
    [_autosaveTimer invalidate];[_autosaveTimer release];_autosaveTimer = nil;
}
- (void)mineFlushAutosave {
    [self mineCancelAutosaveTimer];
    if (!_autosaveDirty || !_autosaveName.length) return;
    _autosaveDirty = NO;
    NSString *key = splitFramesKey(_autosaveName);
    NSArray *frames;
    @synchronized(NSSplitView.class) { frames = [pendingSplitFrames[key] retain]; }
    if (!frames) return;
    @try {
        [NSUserDefaults.standardUserDefaults setObject:frames forKey:key];
        @synchronized(NSSplitView.class) {
            if (pendingSplitFrames[key] == frames) [pendingSplitFrames removeObjectForKey:key];
        }
    } @finally { [frames release]; }
}
- (void)mineSaveAutosave {
    if (!_autosaveName.length || _restoreFrames || self.arrangedSubviews.count < 2) return;
    NSMutableArray *frames = [NSMutableArray arrayWithCapacity:self.arrangedSubviews.count];
    for (NSView *view in self.arrangedSubviews) [frames addObject:NSStringFromRect(view.frame)];
    @synchronized(NSSplitView.class) {
        if (!pendingSplitFrames) pendingSplitFrames = [NSMutableDictionary new];
        pendingSplitFrames[splitFramesKey(_autosaveName)] = frames;
    }
    _autosaveDirty = YES;
    [self mineCancelAutosaveTimer];
    __weak NSSplitView *view = self;
    _autosaveTimer = [[NSTimer timerWithTimeInterval:.2 repeats:NO block:^(NSTimer *timer) {
        [view mineFlushAutosave];
    }] retain];
    [NSRunLoop.mainRunLoop addTimer:_autosaveTimer forMode:NSRunLoopCommonModes];
}
- (NSArray *)mineRestoreLengths {
    if (!_restoreFrames || self.arrangedSubviews.count < 2 || [self mineLength:self.bounds] <= 0) return nil;
    NSArray *saved = [_restoreFrames autorelease];_restoreFrames = nil;
    if (saved.count != self.arrangedSubviews.count) return nil;
    NSMutableArray *lengths = [NSMutableArray arrayWithCapacity:saved.count];
    CGFloat sum = 0;
    for (id value in saved) {
        if (![value isKindOfClass:NSString.class]) return nil;
        NSRect frame = NSRectFromString(value);
        if (!isfinite(frame.origin.x) || !isfinite(frame.origin.y) ||
            !isfinite(frame.size.width) || !isfinite(frame.size.height) ||
            frame.size.width < 0 || frame.size.height < 0) return nil;
        CGFloat length = [self mineLength:frame];sum += length;
        [lengths addObject:@(length)];
    }
    return sum > 0 && isfinite(sum) ? lengths : nil;
}
- (BOOL)isFlipped {
    return YES;
}
- (id<NSSplitViewDelegate>)delegate {
    return _splitDelegate;
}
- (void)setDelegate:(id<NSSplitViewDelegate>)v {
    _splitDelegate = v;
}
- (void)setVertical:(BOOL)b {
    if (_vertical == b)
        return;
    _vertical = b;
    self.needsLayout = YES;
    [self setNeedsDisplay:YES];
}
- (void)setDividerStyle:(NSSplitViewDividerStyle)v {
    _dividerStyle = v;
    self.needsLayout = YES;
    [self setNeedsDisplay:YES];
}
- (CGFloat)dividerThickness {
    return _dividerStyle == NSSplitViewDividerStyleThin           ? 1
           : _dividerStyle == NSSplitViewDividerStylePaneSplitter ? 10
                                                                  : 8;
}
- (NSColor *)dividerColor {
    return NSColor.grayColor;
}
- (void)drawDividerInRect:(NSRect)r {
    [self.dividerColor setFill];
    NSRectFill(r);
}
- (BOOL)arrangesAllSubviews { return _explicitPanes == nil; }
- (void)setArrangesAllSubviews:(BOOL)all {
    if (all == self.arrangesAllSubviews) return;
    [_explicitPanes release];
    _explicitPanes = all ? nil : [self.subviews mutableCopy];
    self.needsLayout = YES;
}
- (NSArray<NSView *> *)arrangedSubviews {
    return _explicitPanes ? [[_explicitPanes copy] autorelease] : self.subviews;
}
- (void)addArrangedSubview:(NSView *)view {
    [self insertArrangedSubview:view atIndex:self.arrangedSubviews.count];
}
- (void)insertArrangedSubview:(NSView *)view atIndex:(NSInteger)index {
    NSArray<NSView *> *panes = self.arrangedSubviews;
    if (index < 0 || (NSUInteger)index > panes.count)
        [NSException raise:NSRangeException format:@"Invalid split view pane index %ld", (long)index];
    NSView *next = (NSUInteger)index < panes.count ? panes[index] : nil;
    if (next)
        [self addSubview:view positioned:NSWindowBelow relativeTo:next];
    else
        [self addSubview:view];
    if (_explicitPanes) {
        [_explicitPanes removeObjectIdenticalTo:view];
        NSUInteger position = next && next != view ? [_explicitPanes indexOfObjectIdenticalTo:next] : (NSUInteger)index;
        [_explicitPanes insertObject:view atIndex:MIN(position, _explicitPanes.count)];
    }
    self.needsLayout = YES;
    [self adjustSubviews];
}
- (void)removeArrangedSubview:(NSView *)view {
    if (view.superview != self) return;
    if (_explicitPanes) [_explicitPanes removeObjectIdenticalTo:view];
    else [view removeFromSuperview];
    [self adjustSubviews];
}
- (NSArray *)minePanes {
    NSMutableArray *panes = [NSMutableArray array];
    for (NSView *v in self.arrangedSubviews)
        if (!v.hidden)
            [panes addObject:v];
    return panes;
}
- (CGFloat)mineStart:(NSRect)r {
    return _vertical ? NSMinX(r) : NSMinY(r);
}
- (CGFloat)mineLength:(NSRect)r {
    return _vertical ? NSWidth(r) : NSHeight(r);
}
- (NSRect)mineFrame:(CGFloat)start length:(CGFloat)n {
    NSRect b = self.bounds;
    if (_vertical) {
        b.origin.x = start;
        b.size.width = n;
    } else {
        b.origin.y = start;
        b.size.height = n;
    }
    return b;
}
- (BOOL)isSubviewCollapsed:(NSView *)v {
    return v.superview == self && (v.hidden || [self mineLength:v.frame] <= 0);
}
- (NSLayoutPriority)holdingPriorityForSubviewAtIndex:(NSInteger)index {
    NSView *view=[self.arrangedSubviews objectAtIndex:index];
    NSNumber *priority=[_holdingPriorities objectForKey:view];
    return priority ? priority.floatValue : NSLayoutPriorityDefaultLow;
}
- (void)setHoldingPriority:(NSLayoutPriority)priority forSubviewAtIndex:(NSInteger)index {
    NSView *view=[self.arrangedSubviews objectAtIndex:index];
    if (!isfinite(priority) || priority<0 || priority>NSLayoutPriorityRequired)
        [NSException raise:NSInvalidArgumentException format:@"Invalid split view holding priority"];
    if (!_holdingPriorities)
        _holdingPriorities=[[NSMapTable weakToStrongObjectsMapTable] retain];
    [_holdingPriorities setObject:@(priority) forKey:view];
    self.needsLayout=YES;
}
- (void)resizeSubviewsWithOldSize:(NSSize)oldSize {
    if ([_splitDelegate respondsToSelector:@selector(splitView:resizeSubviewsWithOldSize:)]) {
        [_splitDelegate splitView:self resizeSubviewsWithOldSize:oldSize];
        return;
    }
    // Pane sizes must reach the priority allocator unchanged. NSView's spring
    // and strut pass would resize them before the split view can choose which
    // pane absorbs the change.
    [self adjustSubviews];
}
- (void)mineNotify:(BOOL)before {
    NSNotification *n =
        [NSNotification notificationWithName:before ? NSSplitViewWillResizeSubviewsNotification
                                                    : NSSplitViewDidResizeSubviewsNotification
                                      object:self];
    [NSNotificationCenter.defaultCenter postNotification:n];
    if (before && [_splitDelegate respondsToSelector:@selector(splitViewWillResizeSubviews:)])
        [_splitDelegate splitViewWillResizeSubviews:n];
    else if (!before && [_splitDelegate respondsToSelector:@selector(splitViewDidResizeSubviews:)])
        [_splitDelegate splitViewDidResizeSubviews:n];
    if (!before) [self mineSaveAutosave];
}
- (void)adjustSubviews {
    if (_adjusting)
        return;
    NSArray *panes = [self minePanes];
    NSUInteger count = panes.count;
    if (!count)
        return;
    _adjusting = YES;
    @try {
        CGFloat axis = MAX(0, [self mineLength:self.bounds]),
                spacing = count > 1 ? MIN(self.dividerThickness, axis / (count - 1)) : 0;
        CGFloat available = MAX(0, axis - spacing * (count - 1)), sum = 0,
                start = [self mineStart:self.bounds], extent = start + axis;
        NSMutableArray *lengths=[NSMutableArray arrayWithCapacity:count];
        NSMutableArray *priorities=[NSMutableArray arrayWithCapacity:count];
        NSArray *restored = [self mineRestoreLengths];
        NSArray *all = restored ? self.arrangedSubviews : nil;
        for (NSView *v in panes) {
            CGFloat length=restored ? [restored[[all indexOfObjectIdenticalTo:v]] doubleValue] :
                                     MAX(0,[self mineLength:v.frame]);sum+=length;
            [lengths addObject:@(length)];
            NSNumber *priority=[_holdingPriorities objectForKey:v];
            [priorities addObject:priority ?: @(NSLayoutPriorityDefaultLow)];
        }
        CGFloat delta=available-sum;
        // Only equal-priority panes share a resize. During a shrink, exhaust
        // the lower-priority group's width/height before touching the next.
        while (fabs(delta)>1e-7) {
            float lowest=INFINITY;
            for (NSNumber *p in priorities) lowest=MIN(lowest,p.floatValue);
            if (!isfinite(lowest)) break;
            CGFloat weight=0;NSUInteger members=0;
            for (NSUInteger i=0;i<count;i++) if ([priorities[i] floatValue]==lowest) {
                weight+=[lengths[i] doubleValue];++members;
            }
            CGFloat change=delta>0 ? delta : MAX(delta,-weight);
            for (NSUInteger i=0;i<count;i++) if ([priorities[i] floatValue]==lowest) {
                CGFloat length=[lengths[i] doubleValue];
                lengths[i]=@(MAX(0,length+change*(weight>0 ? length/weight : 1.0/members)));
                priorities[i]=@(INFINITY);
            }
            delta-=change;
        }
        BOOL changed = NO;
        for (NSUInteger i = 0; i < count; i++) {
            NSView *v = panes[i];
            CGFloat n = i + 1 == count ? MAX(0, extent - start)
                                       : [lengths[i] doubleValue];
            NSRect f = [self mineFrame:start length:n];
            NSRect old=v.frame;
            BOOL changedFrame=fabs(f.origin.x-old.origin.x)>1e-7 || fabs(f.origin.y-old.origin.y)>1e-7 ||
                fabs(f.size.width-old.size.width)>1e-7 || fabs(f.size.height-old.size.height)>1e-7;
            if (changedFrame && v.superview == self) {
                if (!changed) {
                    changed = YES;
                    [self mineNotify:YES];
                }
                v.frame = f;
            }
            start += n + spacing;
        }
        if (changed) {
            [self setNeedsDisplay:YES];
            [self mineNotify:NO];
        }
    } @finally {
        _adjusting = NO;
    }
}
- (void)didAddSubview:(NSView *)view {
    [super didAddSubview:view];
    self.needsLayout = YES;
}
- (void)willRemoveSubview:(NSView *)view {
    [_explicitPanes removeObjectIdenticalTo:view];
    [_holdingPriorities removeObjectForKey:view];
    [super willRemoveSubview:view];
    self.needsLayout = YES;
}
- (void)layout {
    [super layout];
    if (![self mineUsesConstraintLayout] &&
        ![_splitDelegate respondsToSelector:@selector(splitView:resizeSubviewsWithOldSize:)])
        [self adjustSubviews];
}
- (BOOL)mineUsesConstraintLayout {
    if (!self.translatesAutoresizingMaskIntoConstraints) return YES;
    for (NSView *pane in self.arrangedSubviews)
        if (!pane.hidden && !pane.translatesAutoresizingMaskIntoConstraints)
            return YES;
    return NO;
}
- (NSRect)mineDivider:(NSInteger)i panes:(NSArray *)panes {
    if (i < 0 || (NSUInteger)i + 1 >= panes.count)
        return NSZeroRect;
    NSRect a = [panes[i] frame], b = [panes[i + 1] frame];
    CGFloat start = [self mineStart:a] + [self mineLength:a];
    return [self mineFrame:start length:MAX(0, [self mineStart:b] - start)];
}
- (CGFloat)minPossiblePositionOfDividerAtIndex:(NSInteger)i {
    NSArray *panes = [self minePanes];
    if (i < 0 || (NSUInteger)i + 1 >= panes.count)
        return 0;
    return [self mineStart:[panes[i] frame]];
}
- (CGFloat)maxPossiblePositionOfDividerAtIndex:(NSInteger)i {
    NSArray *panes = [self minePanes];
    if (i < 0 || (NSUInteger)i + 1 >= panes.count)
        return 0;
    NSRect trailing = [panes[i + 1] frame];
    return [self mineStart:trailing] + [self mineLength:trailing] -
           [self mineLength:[self mineDivider:i panes:panes]];
}
- (void)setPosition:(CGFloat)p ofDividerAtIndex:(NSInteger)i {
    if (!isfinite(p) || _adjusting)
        return;
    [self layoutSubtreeIfNeeded];
    NSArray *panes = [self minePanes];
    if (i < 0 || (NSUInteger)i + 1 >= panes.count)
        return;
    NSView *a = panes[i], *b = panes[i + 1];
    CGFloat low = [self mineStart:a.frame],
            high = [self mineStart:b.frame] + [self mineLength:b.frame];
    CGFloat thickness = [self mineLength:[self mineDivider:i panes:panes]], min = low,
            max = high - thickness;
    if ([_splitDelegate
            respondsToSelector:@selector(splitView:constrainMinCoordinate:ofSubviewAt:)])
        min = [_splitDelegate splitView:self constrainMinCoordinate:min ofSubviewAt:i];
    if ([_splitDelegate
            respondsToSelector:@selector(splitView:constrainMaxCoordinate:ofSubviewAt:)])
        max = [_splitDelegate splitView:self constrainMaxCoordinate:max ofSubviewAt:i];
    if ([_splitDelegate
            respondsToSelector:@selector(splitView:constrainSplitPosition:ofSubviewAt:)])
        p = [_splitDelegate splitView:self constrainSplitPosition:p ofSubviewAt:i];
    min = MIN(high - thickness, MAX(low, min));
    max = MAX(min, MIN(high - thickness, max));
    p = MAX(min, MIN(max, p));
    if (p == [self mineStart:a.frame] + [self mineLength:a.frame])
        return;
    _adjusting = YES;
    @try {
        [self mineNotify:YES];
        a.frame = [self mineFrame:low length:p - low];
        b.frame = [self mineFrame:p + thickness length:high - p - thickness];
        [self setNeedsDisplay:YES];
        [self mineNotify:NO];
    } @finally {
        _adjusting = NO;
    }
}
- (void)drawRect:(NSRect)dirty {
    NSArray *panes = [self minePanes];
    for (NSUInteger i = 1; i < panes.count; i++) {
        NSRect d = [self mineDivider:i - 1 panes:panes];
        if (!NSIsEmptyRect(NSIntersectionRect(d, dirty)))
            [self drawDividerInRect:d];
    }
}
- (void)mouseDown:(NSEvent *)e {
    NSPoint p = [self convertPoint:e.locationInWindow fromView:nil];
    NSArray *panes = [self minePanes];
    for (NSUInteger i = 1; i < panes.count; i++) {
        NSRect r = [self mineDivider:i - 1 panes:panes];
        if (NSPointInRect(p, r)) {
            _drag = i - 1;
            _offset = (_vertical ? p.x : p.y) - [self mineStart:r];
            return;
        }
    }
    [super mouseDown:e];
}
- (void)mouseDragged:(NSEvent *)e {
    if (_drag < 0) {
        [super mouseDragged:e];
        return;
    }
    NSPoint p = [self convertPoint:e.locationInWindow fromView:nil];
    [self setPosition:(_vertical ? p.x : p.y) - _offset ofDividerAtIndex:_drag];
}
- (void)mouseUp:(NSEvent *)e {
    if (_drag >= 0) {
        [self mouseDragged:e];
        _drag = -1;
        [self mineFlushAutosave];
    } else
        [super mouseUp:e];
}
- (void)dealloc {
    [self mineFlushAutosave];
    [_restoreFrames release];
    [_autosaveName release];
    [_holdingPriorities release];
    [_explicitPanes release];
    [super dealloc];
}
@end

@interface NSSplitViewItem ()
@property(nonatomic, readwrite, retain) NSViewController *viewController;
@property(nonatomic, assign) NSSplitViewController *splitViewController;
@end

@implementation NSSplitViewItem {
    __weak NSSplitViewController *_splitOwner;
}
+ (instancetype)splitViewItemWithViewController:(NSViewController *)controller {
    if (!controller) return nil;
    NSSplitViewItem *item = [[[self alloc] init] autorelease];
    item.viewController = controller;
    item.holdingPriority = NSLayoutPriorityDefaultLow;
    return item;
}
+ (instancetype)sidebarWithViewController:(NSViewController *)controller {
    NSSplitViewItem *item = [self splitViewItemWithViewController:controller];
    item.canCollapse = YES;
    item.holdingPriority = NSLayoutPriorityDefaultHigh;
    return item;
}
+ (instancetype)contentListWithViewController:(NSViewController *)controller {
    return [self splitViewItemWithViewController:controller];
}
- (NSSplitViewController *)splitViewController { return _splitOwner; }
- (void)setSplitViewController:(NSSplitViewController *)owner { _splitOwner = owner; }
- (void)setCollapsed:(BOOL)collapsed {
    _collapsed = collapsed;
    if (_splitOwner.isViewLoaded) {
        self.viewController.view.hidden = collapsed;
        [_splitOwner.splitView adjustSubviews];
    }
}
- (void)setHoldingPriority:(NSLayoutPriority)priority {
    _holdingPriority = priority;
    if (!_splitOwner.isViewLoaded) return;
    NSSplitView *split = _splitOwner.splitView;
    NSUInteger index = [split.arrangedSubviews indexOfObjectIdenticalTo:self.viewController.view];
    if (index != NSNotFound) [split setHoldingPriority:priority forSubviewAtIndex:index];
}
- (void)dealloc {
    [_viewController release];
    [super dealloc];
}
@end

@implementation NSSplitViewController {
    NSMutableArray<NSSplitViewItem *> *_items;
}
- (void)loadView {
    if (self.nibName.length) {
        [super loadView];
        return;
    }
    NSSplitView *split = [[[NSSplitView alloc] initWithFrame:NSMakeRect(0, 0, 640, 480)] autorelease];
    split.vertical = YES;
    split.dividerStyle = NSSplitViewDividerStyleThin;
    self.view = split;
}
- (void)viewDidLoad {
    [super viewDidLoad];
    NSSplitView *split = self.splitView;
    if (!split.delegate) split.delegate = self;
    for (NSSplitViewItem *item in _items) {
        [split addArrangedSubview:item.viewController.view];
        item.viewController.view.hidden = item.isCollapsed;
        item.holdingPriority = item.holdingPriority;
    }
    [split adjustSubviews];
}
- (NSSplitView *)splitView {
    NSView *view = self.view;
    return [view isKindOfClass:NSSplitView.class] ? (NSSplitView *)view : nil;
}
- (void)setSplitView:(NSSplitView *)splitView {
    const BOOL loaded = self.isViewLoaded;
    if (loaded && self.splitView == splitView) return;
    self.view = splitView;
    if (loaded && splitView) [self viewDidLoad];
}
- (NSArray<NSSplitViewItem *> *)splitViewItems { return [[_items copy] autorelease] ?: @[]; }
- (void)setSplitViewItems:(NSArray<NSSplitViewItem *> *)items {
    NSArray *incoming = [[items copy] autorelease];
    for (NSSplitViewItem *item in self.splitViewItems) [self removeSplitViewItem:item];
    for (NSSplitViewItem *item in incoming) [self addSplitViewItem:item];
}
- (void)addSplitViewItem:(NSSplitViewItem *)item {
    [self insertSplitViewItem:item atIndex:_items.count];
}
- (void)insertSplitViewItem:(NSSplitViewItem *)item atIndex:(NSInteger)index {
    if (!item.viewController || item.splitViewController || index < 0 || (NSUInteger)index > _items.count) return;
    if (!_items) _items = [NSMutableArray new];
    [super insertChildViewController:item.viewController atIndex:index];
    [_items insertObject:item atIndex:index];
    item.splitViewController = self;
    if (self.isViewLoaded) {
        [self.splitView insertArrangedSubview:item.viewController.view atIndex:index];
        item.viewController.view.hidden = item.isCollapsed;
        item.holdingPriority = item.holdingPriority;
        [self.splitView adjustSubviews];
    }
}
- (void)removeSplitViewItem:(NSSplitViewItem *)item {
    NSUInteger index = _items ? [_items indexOfObjectIdenticalTo:item] : NSNotFound;
    if (index == NSNotFound) return;
    if (self.isViewLoaded) [self.splitView removeArrangedSubview:item.viewController.view];
    [super removeChildViewControllerAtIndex:index];
    item.splitViewController = nil;
    [_items removeObjectAtIndex:index];
}
- (NSSplitViewItem *)splitViewItemForViewController:(NSViewController *)controller {
    for (NSSplitViewItem *item in _items) if (item.viewController == controller) return item;
    return nil;
}
- (void)toggleSidebar:(id)sender {
    for (NSSplitViewItem *item in _items) {
        if (!item.canCollapse) continue;
        item.collapsed = !item.isCollapsed;
        break;
    }
}
- (void)dealloc {
    for (NSSplitViewItem *item in _items) item.splitViewController = nil;
    [_items release];
    [super dealloc];
}
@end
