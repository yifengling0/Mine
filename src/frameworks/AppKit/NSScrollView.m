/* SPDX-License-Identifier: MIT */
#import "AppKitPrivate.h"
#import "../Foundation/FoundationPrivate.h"
#import <AppKit/AppKit.h>
#import "../Foundation/MineAutoresizing.h"
#include <math.h>
NSNotificationName const NSPreferredScrollerStyleDidChangeNotification =
    @"NSPreferredScrollerStyleDidChangeNotification";
NSNotificationName const NSScrollViewDidLiveScrollNotification = @"NSScrollViewDidLiveScrollNotification";
NSNotificationName const NSScrollViewWillStartLiveScrollNotification = @"NSScrollViewWillStartLiveScrollNotification";
NSNotificationName const NSScrollViewDidEndLiveScrollNotification = @"NSScrollViewDidEndLiveScrollNotification";
@interface NSScrollView (MineLiveScroll)
- (void)mineBeginScrollerTracking:(NSScroller *)scroller;
- (void)mineEndScrollerTracking:(NSScroller *)scroller;
@end
@interface NSClipView (MineElasticScroll)
- (void)mineScrollToElasticPoint:(NSPoint)point;
@end
static CGFloat cap(CGFloat v, CGFloat lo, CGFloat hi) {
    return v < lo ? lo : v > hi ? hi : v;
}
static CGFloat max2(CGFloat a, CGFloat b) {
    return a > b ? a : b;
}
static CGFloat min2(CGFloat a, CGFloat b) {
    return a < b ? a : b;
}
@implementation NSScroller {
    NSScrollerPart _hitPart;
    CGFloat _offset;
    NSInteger _knobStyle;
}
+ (BOOL)isCompatibleWithOverlayScrollers { return YES; }
- (NSInteger)knobStyle { return _knobStyle; }
- (void)setKnobStyle:(NSInteger)style { _knobStyle = style; [self setNeedsDisplay:YES]; }
+ (CGFloat)scrollerWidth {
    return 15;
}
+ (NSScrollerStyle)preferredScrollerStyle {
    return NSScrollerStyleLegacy;
}
+ (CGFloat)scrollerWidthForControlSize:(NSControlSize)s scrollerStyle:(NSScrollerStyle)style {
    return s == NSControlSizeMini ? 10 : s == NSControlSizeSmall ? 12 : 15;
}
- (BOOL)isFlipped {
    return YES;
}
- (NSScrollerPart)hitPart {
    return _hitPart;
}
- (void)setKnobProportion:(CGFloat)v {
    CGFloat proportion = cap(v, 0, 1);
    if (_knobProportion == proportion) return;
    _knobProportion = proportion;
    [self setNeedsDisplay:YES];
}
- (void)setObjectValue:(id)v {
    NSNumber *value = @(cap([v doubleValue], 0, 1));
    if (![self.objectValue isEqual:value])
        [super setObjectValue:value];
}
- (void)setDoubleValue:(double)value {
    [super setDoubleValue:cap(value, 0, 1)];
}
- (void)setFloatValue:(float)value {
    self.doubleValue = value;
}
- (NSRect)rectForPart:(NSInteger)part {
    NSRect b = self.bounds;
    if (part == NSScrollerKnobSlot)
        return b;
    BOOL vertical = b.size.height > b.size.width;
    CGFloat length = vertical ? b.size.height : b.size.width,
            knob = min2(length, max2(8, length * _knobProportion)),
            offset = (length - knob) * self.doubleValue;
    if (part == NSScrollerKnob)
        return vertical ? NSMakeRect(b.origin.x + 2, b.origin.y + offset, max2(0, b.size.width - 4),
                                     knob)
                        : NSMakeRect(b.origin.x + offset, b.origin.y + 2, knob,
                                     max2(0, b.size.height - 4));
    if (part == NSScrollerDecrementPage)
        return vertical ? NSMakeRect(b.origin.x, b.origin.y, b.size.width, offset)
                        : NSMakeRect(b.origin.x, b.origin.y, offset, b.size.height);
    if (part == NSScrollerIncrementPage)
        return vertical ? NSMakeRect(b.origin.x, b.origin.y + offset + knob, b.size.width,
                                     length - offset - knob)
                        : NSMakeRect(b.origin.x + offset + knob, b.origin.y, length - offset - knob,
                                     b.size.height);
    return NSZeroRect;
}
- (void)drawRect:(NSRect)r {
    if (_scrollerStyle == NSScrollerStyleLegacy) {
        [NSColor.lightGrayColor setFill];
        NSRectFill(self.bounds);
    }
    [NSColor.grayColor setFill];
    NSRectFill([self rectForPart:NSScrollerKnob]);
}
- (void)mouseDown:(NSEvent *)e {
    if([self mineHandleIgnoredMultiClick:e])return;
    if (!self.enabled)
        return;
    NSPoint p = [self convertPoint:e.locationInWindow fromView:nil];
    NSRect knob = [self rectForPart:NSScrollerKnob];
    BOOL v = self.bounds.size.height > self.bounds.size.width;
    NSScrollView *scroll=self.enclosingScrollView;
    if (NSPointInRect(p, knob)) {
        _hitPart = NSScrollerKnob;
        _offset = v ? p.y - knob.origin.y : p.x - knob.origin.x;
        [scroll mineBeginScrollerTracking:self];
    } else {
        _hitPart = NSPointInRect(p, [self rectForPart:NSScrollerDecrementPage])
                       ? NSScrollerDecrementPage
                       : NSScrollerIncrementPage;
        [scroll mineBeginScrollerTracking:self];
        @try { [self sendAction:self.action to:self.target]; }
        @finally { [scroll mineEndScrollerTracking:self]; }
    }
}
- (void)mouseDragged:(NSEvent *)e {
    if([self mineHandleIgnoredMultiClick:e])return;
    if (!self.enabled || _hitPart != NSScrollerKnob)
        return;
    NSPoint p = [self convertPoint:e.locationInWindow fromView:nil];
    NSRect b = self.bounds, k = [self rectForPart:NSScrollerKnob];
    BOOL v = b.size.height > b.size.width;
    CGFloat distance = v ? b.size.height - k.size.height : b.size.width - k.size.width;
    if (distance > 0) {
        self.doubleValue = ((v ? p.y - b.origin.y : p.x - b.origin.x) - _offset) / distance;
        [self sendAction:self.action to:self.target];
    }
}
- (void)mouseUp:(NSEvent *)e {
    if([self mineHandleIgnoredMultiClick:e])return;
    @try { if (_hitPart==NSScrollerKnob) [self mouseDragged:e]; }
    @finally {
        _hitPart=NSScrollerNoPart;
        [self.enclosingScrollView mineEndScrollerTracking:self];
    }
}
@end
static char docFrame;
static Class rulerViewClass;
@implementation NSClipView {
    NSEdgeInsets _contentInsets;
    BOOL _automaticallyAdjustsContentInsets;
}
- (NSEdgeInsets)contentInsets { return _contentInsets; }
- (void)setContentInsets:(NSEdgeInsets)insets { _contentInsets = insets; [self setNeedsDisplay:YES]; }
- (BOOL)automaticallyAdjustsContentInsets { return _automaticallyAdjustsContentInsets; }
- (void)setAutomaticallyAdjustsContentInsets:(BOOL)flag { _automaticallyAdjustsContentInsets = !!flag; }
- (instancetype)initWithCoder:(NSCoder *)coder {
    if ((self = [super initWithCoder:coder])) {
        if ([coder containsValueForKey:@"NScvFlags"])
            self.drawsBackground = ([coder decodeIntegerForKey:@"NScvFlags"] & 4) != 0;
        NSColor *background = [coder decodeObjectForKey:@"NSBGColor"];
        if (background)
            self.backgroundColor = background;
        self.documentView = [coder decodeObjectForKey:@"NSDocView"];
    }
    return self;
}
- (instancetype)initWithFrame:(NSRect)f {
    if ((self = [super initWithFrame:f])) {
        _backgroundColor = [NSColor.whiteColor retain];
        _copiesOnScroll = YES;
        _drawsBackground = YES;
    }
    return self;
}
- (BOOL)isFlipped {
    return self.documentView.isFlipped;
}
- (void)setDocumentView:(NSView *)v {
    if (v == _documentView)
        return;
    if (v && [self isDescendantOf:v])
        mineRaise(NSInvalidArgumentException, @"Invalid scroll document");
    [v retain];
    [_documentView removeFromSuperview];
    if (v) {
        [self addSubview:v];
        _documentView = v;
        [v addObserver:self forKeyPath:@"frame" options:0 context:&docFrame];
    }
    [self.enclosingScrollView tile];
    // Installing a document starts at its frame origin in either coordinate
    // orientation; choosing an initial top edge belongs to the document owner.
    [self scrollToPoint:v ? v.frame.origin : self.bounds.origin];
}
- (void)willRemoveSubview:(NSView *)v {
    [super willRemoveSubview:v];
    if (v == _documentView) {
        [v removeObserver:self forKeyPath:@"frame" context:&docFrame];
        _documentView = nil;
        [v release];
        [self.enclosingScrollView tile];
    }
}
- (void)observeValueForKeyPath:(NSString *)key
                      ofObject:(id)o
                        change:(NSDictionary *)change
                       context:(void *)context {
    if (context == &docFrame) {
        [self.enclosingScrollView tile];
        [self scrollToPoint:self.bounds.origin];
    } else
        [super observeValueForKeyPath:key ofObject:o change:change context:context];
}
- (NSRect)documentRect {
    NSRect r = _documentView.frame;
    r.size.width = max2(r.size.width, self.bounds.size.width);
    r.size.height = max2(r.size.height, self.bounds.size.height);
    return r;
}
- (NSRect)documentVisibleRect {
    return _documentView ? [_documentView convertRect:self.bounds fromView:self] : NSZeroRect;
}
- (void)setBounds:(NSRect)bounds {
    NSRect previous = self.bounds;
    [super setBounds:[self constrainBoundsRect:bounds]];
    NSRect current = self.bounds;
    if (NSEqualRects(previous, current)) return;
    _documentView.needsLayout = YES;
    if (!_copiesOnScroll) [_documentView setNeedsDisplayInRect:self.documentVisibleRect];
    NSScrollView *scroll = self.enclosingScrollView;
    // Only a change to the visible size can change the tiler's decision.
    if (!NSEqualSizes(previous.size, current.size)) [scroll tile];
    [scroll reflectScrolledClipView:self];
}
- (NSRect)constrainBoundsRect:(NSRect)r {
    if (!_documentView)
        return r;
    NSRect d = _documentView.frame;
    r.origin.x = cap(r.origin.x, NSMinX(d), max2(NSMinX(d), NSMaxX(d) - r.size.width));
    r.origin.y = cap(r.origin.y, NSMinY(d), max2(NSMinY(d), NSMaxY(d) - r.size.height));
    return r;
}
- (void)scrollToPoint:(NSPoint)p {
    NSRect r = self.bounds;
    r.origin = p;
    r = [self constrainBoundsRect:r];
    if (!NSEqualPoints(self.bounds.origin, r.origin))
        self.bounds = r;
    else
        [self.enclosingScrollView reflectScrolledClipView:self];
}
- (void)mineScrollToElasticPoint:(NSPoint)point {
    NSRect bounds = self.bounds;
    if (NSEqualPoints(bounds.origin, point)) return;
    bounds.origin = point;
    // Only interactive elasticity bypasses the clip's public bounds clamp.
    // Origin changes do not need to retile or resize the document.
    [super setBounds:bounds];
    _documentView.needsLayout = YES;
    if (!_copiesOnScroll) [_documentView setNeedsDisplayInRect:self.documentVisibleRect];
    [self.enclosingScrollView reflectScrolledClipView:self];
}
- (void)drawRect:(NSRect)r {
    if (_drawsBackground && _backgroundColor && _backgroundColor.alphaComponent > 0) {
        [_backgroundColor setFill];
        if (_backgroundColor.alphaComponent >= 1) NSRectFill(r);
        else NSRectFillUsingOperation(r, NSCompositeSourceOver);
    }
}
- (void)dealloc {
    [_documentView release];
    [_backgroundColor release];
    [(id)_documentCursor release];
    [super dealloc];
}
@end
@implementation NSScrollView {
    BOOL _tiling,_liveScrolling;
    BOOL _usesPredominantAxisScrolling, _scrollsDynamically, _allowsMagnification, _automaticallyAdjustsContentInsets, _findBarVisible;
    NSInteger _scrollerKnobStyle, _findBarPosition;
    CGFloat _magnification, _minMagnification, _maxMagnification;
    NSEdgeInsets _contentInsets, _scrollerInsets;
    NSScroller *_trackingScroller;
    NSTimer *_wheelEndTimer;
    NSTimer *_elasticReturnTimer;
    NSTimeInterval _elasticReturnTime;
    NSTableHeaderView *_shownHeader;
    NSView *_shownCorner;
}
@synthesize horizontalRulerView = _horizontalRulerView, verticalRulerView = _verticalRulerView;
+ (Class)rulerViewClass { return rulerViewClass ?: NSRulerView.class; }
+ (void)setRulerViewClass:(Class)value {
    if (value && ![value isSubclassOfClass:NSRulerView.class])
        mineRaise(NSInvalidArgumentException,@"Ruler class must inherit from NSRulerView");
    rulerViewClass = value;
}
- (BOOL)isFlipped {
    return YES;
}
- (instancetype)initWithCoder:(NSCoder *)coder {
    if ((self = [super initWithCoder:coder])) {
        _hasHorizontalRuler = YES;
        NSClipView *content = [coder decodeObjectForKey:@"NSContentView"];
        if (content)
            self.contentView = content;
        NSScroller *vertical = [coder decodeObjectForKey:@"NSVScroller"];
        NSScroller *horizontal = [coder decodeObjectForKey:@"NSHScroller"];
        if (vertical)
            self.verticalScroller = vertical;
        if (horizontal)
            self.horizontalScroller = horizontal;
        if ([coder containsValueForKey:@"NSsFlags"]) {
            NSUInteger flags = [coder decodeIntegerForKey:@"NSsFlags"];
            self.borderType = flags & 3;
            self.autohidesScrollers = (flags & 0x200) != 0;
            self.hasVerticalScroller = (flags & 0x10) != 0;
            self.hasHorizontalScroller = (flags & 0x20) != 0;
        }
        NSView *corner = [coder decodeObjectForKey:@"NSCornerView"];
        if (corner && ![corner isKindOfClass:NSView.class])
            mineRaise(NSInvalidUnarchiveOperationException, @"Invalid scroll corner view");
        // The table owns the corner; both archived references resolve to the same view.
        // The existing tiler owns and positions the document's table header.
        NSClipView *headerClip = [coder decodeObjectForKey:@"NSHeaderClipView"];
        if (headerClip && headerClip != content)
            [headerClip removeFromSuperview];
        [self tile];
    }
    return self;
}
- (instancetype)initWithFrame:(NSRect)f {
    if ((self = [super initWithFrame:f])) {
        _hasHorizontalRuler = YES;
        _scrollsDynamically = YES;
        _automaticallyAdjustsContentInsets = YES;
        _magnification = 1.0;
        _minMagnification = 0.25;
        _maxMagnification = 4.0;
        _verticalLineScroll = _horizontalLineScroll = 10;
        _verticalPageScroll = _horizontalPageScroll = 10;
        self.contentView = [[[NSClipView alloc] initWithFrame:self.bounds] autorelease];
    }
    return self;
}
- (BOOL)usesPredominantAxisScrolling { return _usesPredominantAxisScrolling; }
- (void)setUsesPredominantAxisScrolling:(BOOL)flag { _usesPredominantAxisScrolling = !!flag; }
- (BOOL)scrollsDynamically { return _scrollsDynamically; }
- (void)setScrollsDynamically:(BOOL)flag { _scrollsDynamically = !!flag; }
- (NSInteger)scrollerKnobStyle { return _scrollerKnobStyle; }
- (void)setScrollerKnobStyle:(NSInteger)style {
    _scrollerKnobStyle = style;
    [_verticalScroller setKnobStyle:style];
    [_horizontalScroller setKnobStyle:style];
}
- (BOOL)allowsMagnification { return _allowsMagnification; }
- (void)setAllowsMagnification:(BOOL)flag { _allowsMagnification = !!flag; }
- (CGFloat)magnification { return _magnification > 0 ? _magnification : 1.0; }
- (void)setMagnification:(CGFloat)value {
    if (!isfinite(value) || value <= 0) return;
    _magnification = cap(value, _minMagnification > 0 ? _minMagnification : 0.01, _maxMagnification > 0 ? _maxMagnification : 100.0);
    [self setNeedsDisplay:YES];
}
- (void)setMagnification:(CGFloat)magnification centeredAtPoint:(NSPoint)point {
    (void)point;
    self.magnification = magnification;
}
- (void)magnifyToFitRect:(NSRect)rect {
    if (rect.size.width > 0 && rect.size.height > 0 && _contentView.bounds.size.width > 0 && _contentView.bounds.size.height > 0) {
        CGFloat sx = _contentView.bounds.size.width / rect.size.width;
        CGFloat sy = _contentView.bounds.size.height / rect.size.height;
        self.magnification = min2(sx, sy);
    }
}
- (CGFloat)minMagnification { return _minMagnification; }
- (void)setMinMagnification:(CGFloat)v { _minMagnification = v; }
- (CGFloat)maxMagnification { return _maxMagnification; }
- (void)setMaxMagnification:(CGFloat)v { _maxMagnification = v; }
- (CGFloat)lineScroll { return _verticalLineScroll; }
- (void)setLineScroll:(CGFloat)v { _verticalLineScroll = _horizontalLineScroll = v; }
- (CGFloat)pageScroll { return _verticalPageScroll; }
- (void)setPageScroll:(CGFloat)v { _verticalPageScroll = _horizontalPageScroll = v; }
- (NSEdgeInsets)contentInsets { return _contentInsets; }
- (void)setContentInsets:(NSEdgeInsets)insets { _contentInsets = insets; [_contentView setContentInsets:insets]; [self tile]; }
- (BOOL)automaticallyAdjustsContentInsets { return _automaticallyAdjustsContentInsets; }
- (void)setAutomaticallyAdjustsContentInsets:(BOOL)flag { _automaticallyAdjustsContentInsets = !!flag; [_contentView setAutomaticallyAdjustsContentInsets:flag]; }
- (NSEdgeInsets)scrollerInsets { return _scrollerInsets; }
- (void)setScrollerInsets:(NSEdgeInsets)insets { _scrollerInsets = insets; [self tile]; }
- (NSInteger)findBarPosition { return _findBarPosition; }
- (void)setFindBarPosition:(NSInteger)pos { _findBarPosition = pos; }
- (BOOL)isFindBarVisible { return _findBarVisible; }
- (void)setFindBarVisible:(BOOL)flag { _findBarVisible = !!flag; }
- (void)setContentView:(NSClipView *)v {
    if (_contentView == v)
        return;
    [v retain];
    [_contentView removeFromSuperview];
    [_contentView release];
    _contentView = v;
    if (v)
        [self addSubview:v];
    [self tile];
}
- (NSView *)documentView {
    return _contentView.documentView;
}
- (void)setDocumentView:(NSView *)v {
    _contentView.documentView = v;
    [_horizontalRulerView invalidateHashMarks];
    [_verticalRulerView invalidateHashMarks];
}
- (NSRulerView *)horizontalRulerView {
    if (_hasHorizontalRuler && !_horizontalRulerView) {
        NSRulerView *view = [[[[self class] rulerViewClass] alloc] initWithScrollView:self orientation:NSHorizontalRuler];
        self.horizontalRulerView = view;
        [view release];
    }
    return _horizontalRulerView;
}
- (NSRulerView *)verticalRulerView {
    if (_hasVerticalRuler && !_verticalRulerView) {
        NSRulerView *view = [[[[self class] rulerViewClass] alloc] initWithScrollView:self orientation:NSVerticalRuler];
        self.verticalRulerView = view;
        [view release];
    }
    return _verticalRulerView;
}
- (void)mineSetRuler:(NSRulerView *)view slot:(NSRulerView **)slot orientation:(NSRulerOrientation)orientation {
    if (*slot == view) return;
    [view retain];
    (*slot).scrollView = nil;
    [*slot removeFromSuperview];
    [*slot release];
    *slot = view;
    view.scrollView = self;
    view.orientation = orientation;
    if (view) [self addSubview:view];
    [self tile];
}
- (void)setHorizontalRulerView:(NSRulerView *)view {
    [self mineSetRuler:view slot:&_horizontalRulerView orientation:NSHorizontalRuler];
}
- (void)setVerticalRulerView:(NSRulerView *)view {
    [self mineSetRuler:view slot:&_verticalRulerView orientation:NSVerticalRuler];
}
- (void)setHasHorizontalRuler:(BOOL)value { _hasHorizontalRuler = value; [self tile]; }
- (void)setHasVerticalRuler:(BOOL)value { _hasVerticalRuler = value; [self tile]; }
- (void)setRulersVisible:(BOOL)value { _rulersVisible = value; [self tile]; }
- (NSCursor *)documentCursor {
    return _contentView.documentCursor;
}
- (void)setDocumentCursor:(NSCursor *)v {
    _contentView.documentCursor = v;
}
- (NSRect)documentVisibleRect {
    return _contentView.documentVisibleRect;
}
- (NSSize)contentSize {
    return _contentView.bounds.size;
}
- (NSColor *)backgroundColor {
    return _contentView.backgroundColor;
}
- (void)setBackgroundColor:(NSColor *)c {
    _contentView.backgroundColor = c;
    [_contentView setNeedsDisplay:YES];
}
- (BOOL)drawsBackground {
    return _contentView.drawsBackground;
}
- (void)setDrawsBackground:(BOOL)b {
    _contentView.drawsBackground = b;
    [_contentView setNeedsDisplay:YES];
}
- (void)mineSetScroller:(NSScroller *)s slot:(NSScroller **)slot {
    if (*slot == s)
        return;
    if (*slot) [self mineEndScrollerTracking:*slot];
    [s retain];
    [*slot removeFromSuperview];
    [*slot release];
    *slot = s;
    if (s) {
        s.target = self;
        s.action = @selector(mineScrollBar:);
        s.scrollerStyle = _scrollerStyle;
        [self addSubview:s];
    }
    [self tile];
}
- (void)setVerticalScroller:(NSScroller *)s {
    [self mineSetScroller:s slot:&_verticalScroller];
}
- (void)setHorizontalScroller:(NSScroller *)s {
    [self mineSetScroller:s slot:&_horizontalScroller];
}
- (void)setHasVerticalScroller:(BOOL)b {
    _hasVerticalScroller = b;
    if (b && !_verticalScroller)
        self.verticalScroller = [[[NSScroller alloc] initWithFrame:NSZeroRect] autorelease];
    [self tile];
}
- (void)setHasHorizontalScroller:(BOOL)b {
    _hasHorizontalScroller = b;
    if (b && !_horizontalScroller)
        self.horizontalScroller = [[[NSScroller alloc] initWithFrame:NSZeroRect] autorelease];
    [self tile];
}
- (void)setScrollerStyle:(NSScrollerStyle)v {
    _scrollerStyle = v;
    _horizontalScroller.scrollerStyle = v;
    _verticalScroller.scrollerStyle = v;
    [self tile];
}
- (void)setHorizontalScrollElasticity:(NSScrollElasticity)value {
    _horizontalScrollElasticity = value;
    [self mineUpdateElasticityForAxis:NO];
}
- (void)setVerticalScrollElasticity:(NSScrollElasticity)value {
    _verticalScrollElasticity = value;
    [self mineUpdateElasticityForAxis:YES];
}
- (void)setAutohidesScrollers:(BOOL)b {
    _autohidesScrollers = b;
    self.needsLayout = YES;
}
- (void)setBorderType:(NSBorderType)t {
    if (_borderType == t) return;
    _borderType = t;
    [self setNeedsDisplay:YES];
    [self tile];
}
- (void)setFrameSize:(NSSize)size {
    BOOL resized = !NSEqualSizes(self.frame.size, size);
    [super setFrameSize:size];
    if (resized) [self tile];
}
- (void)layout {
    [super layout];
    [self tile];
}
- (void)tile {
    if (_tiling || !_contentView)
        return;
    _tiling = YES;
    @try {
        NSRect b = self.bounds;
        CGFloat border = _borderType != NSNoBorder ? 1 : 0, thick = NSScroller.scrollerWidth;
        b.origin.x += border;
        b.origin.y += border;
        b.size.width = max2(0, b.size.width - 2 * border);
        b.size.height = max2(0, b.size.height - 2 * border);
        NSRect rulerArea = b;
        NSRulerView *horizontal = _rulersVisible && _hasHorizontalRuler ? self.horizontalRulerView : nil;
        NSRulerView *vertical = _rulersVisible && _hasVerticalRuler ? self.verticalRulerView : nil;
        _horizontalRulerView.hidden = !horizontal;
        _verticalRulerView.hidden = !vertical;
        CGFloat horizontalThickness = min2(b.size.height,horizontal.requiredThickness);
        CGFloat verticalThickness = min2(b.size.width,vertical.requiredThickness);
        b.origin.x += verticalThickness;
        b.size.width -= verticalThickness;
        b.origin.y += horizontalThickness;
        b.size.height -= horizontalThickness;
        NSView *documentView = self.documentView;
        NSTableHeaderView *header = [documentView isKindOfClass:NSTableView.class]
                                        ? [(NSTableView *)documentView headerView]
                                        : nil;
        if (header != _shownHeader) {
            [_shownHeader removeFromSuperview];
            [_shownHeader release];
            _shownHeader = [header retain];
            if (header)
                [self addSubview:header];
        }
        NSView *corner = [documentView isKindOfClass:NSTableView.class]
                             ? [(NSTableView *)documentView cornerView] : nil;
        if (corner != _shownCorner) {
            [_shownCorner removeFromSuperview];
            [_shownCorner release];
            _shownCorner = [corner retain];
            if (corner)
                [self addSubview:corner];
        }
        CGFloat headerHeight = max2(0, NSHeight(header.frame));
        CGFloat visibleHeader = min2(NSHeight(b), headerHeight);
        CGFloat headerY = self.flipped ? NSMinY(b) : NSMaxY(b) - headerHeight;
        b.size.height -= visibleHeader;
        if (self.flipped)
            b.origin.y += visibleHeader;
        NSRect document = documentView.frame;
        NSRect oldClipFrame = _contentView.frame, oldClipBounds = _contentView.bounds;
        BOOL h = NO, v = NO, overlay = _scrollerStyle == NSScrollerStyleOverlay;
        // A flexible document resizes with the clip viewport. Compare its
        // predicted size at each candidate viewport, rather than comparing the
        // previous viewport's document size against an unreserved viewport.
        // Starting with no bars finds the least fixed point of the two axes;
        // each newly required non-overlay bar can only reduce the viewport.
        for (unsigned pass = 0; pass < 3; pass++) {
            NSSize viewport = NSMakeSize(max2(0,b.size.width-(v && !overlay ? thick : 0)),
                                         max2(0,b.size.height-(h && !overlay ? thick : 0)));
            NSRect clipBounds = oldClipBounds;
            clipBounds.size.width = oldClipFrame.size.width
                ? oldClipBounds.size.width*viewport.width/oldClipFrame.size.width : viewport.width;
            clipBounds.size.height = oldClipFrame.size.height
                ? oldClipBounds.size.height*viewport.height/oldClipFrame.size.height : viewport.height;
            NSRect predicted = _contentView.autoresizesSubviews &&
                NSEqualSizes(oldClipFrame.size, oldClipBounds.size)
                ? mineAutoresizingFrame(document,clipBounds,oldClipBounds.size,documentView.autoresizingMask)
                : document;
            BOOL nextV = _hasVerticalScroller &&
                (!_autohidesScrollers || predicted.size.height > clipBounds.size.height);
            BOOL nextH = _hasHorizontalScroller &&
                (!_autohidesScrollers || predicted.size.width > clipBounds.size.width);
            if (nextV == v && nextH == h)
                break;
            v = nextV;
            h = nextH;
        }
        _verticalScroller.hidden = !v;
        _horizontalScroller.hidden = !h;
        NSRect frame = b;
        frame.size.width = max2(0, b.size.width - (v && !overlay ? thick : 0));
        frame.size.height = max2(0, b.size.height - (h && !overlay ? thick : 0));
        if (!self.isFlipped && h && !overlay)
            frame.origin.y += thick;
        if (header)
            header.frame = NSMakeRect(frame.origin.x, headerY, NSWidth(frame), headerHeight);
        corner.hidden = !header || header.hidden || !visibleHeader || !v || overlay;
        if (!corner.hidden)
            corner.frame = NSMakeRect(NSMaxX(frame), headerY, thick, headerHeight);
        if (!NSEqualSizes(_contentView.frame.size, frame.size))
            documentView.needsLayout = YES;
        _contentView.frame = frame;
        if ([documentView isKindOfClass:NSTableView.class] &&
            [(NSTableView *)documentView columnAutoresizingStyle] != NSTableViewNoColumnAutoresizing &&
            NSWidth(_contentView.bounds) > NSWidth(documentView.frame)) {
            // A table initially built at its default column width still fills
            // a larger viewport when installed as the scroll document.
            [documentView setFrameSize:NSMakeSize(NSWidth(_contentView.bounds), NSHeight(documentView.frame))];
        }
        if (horizontal)
            horizontal.frame = NSMakeRect(frame.origin.x,rulerArea.origin.y,frame.size.width,horizontalThickness);
        if (vertical)
            vertical.frame = NSMakeRect(rulerArea.origin.x,frame.origin.y,verticalThickness,frame.size.height);
        if (v)
            _verticalScroller.frame =
                NSMakeRect(NSMaxX(b) - thick, frame.origin.y, thick, frame.size.height);
        if (h)
            _horizontalScroller.frame =
                NSMakeRect(frame.origin.x, self.isFlipped ? NSMaxY(b) - thick : NSMinY(b),
                           frame.size.width, thick);
        [_contentView scrollToPoint:_contentView.bounds.origin];
    } @finally {
        _tiling = NO;
    }
}
- (void)reflectScrolledClipView:(NSClipView *)clip {
    if (clip != _contentView)
        return;
    [_horizontalRulerView invalidateHashMarks];
    [_verticalRulerView invalidateHashMarks];
    NSRect d = clip.documentView.frame, b = clip.bounds;
    if (_shownHeader && NSMinX(_shownHeader.bounds) != NSMinX(b))
        [_shownHeader setBoundsOrigin:NSMakePoint(NSMinX(b), 0)];
    CGFloat dx = d.size.width - b.size.width, dy = d.size.height - b.size.height;
    _horizontalScroller.knobProportion =
        d.size.width > 0 ? min2(1, b.size.width / d.size.width) : 1;
    _verticalScroller.knobProportion =
        d.size.height > 0 ? min2(1, b.size.height / d.size.height) : 1;
    _horizontalScroller.doubleValue = dx > 0 ? (b.origin.x - d.origin.x) / dx : 0;
    double y = dy > 0 ? (b.origin.y - d.origin.y) / dy : 0;
    _verticalScroller.doubleValue = clip.flipped ? y : 1 - y;
}
- (void)mineScrollBar:(NSScroller *)sender {
    BOOL v = sender == _verticalScroller;
    NSRect b = _contentView.bounds, d = _contentView.documentView.frame;
    CGFloat range =
        v ? max2(0, d.size.height - b.size.height) : max2(0, d.size.width - b.size.width);
    CGFloat value = sender.doubleValue;
    if (sender.hitPart == NSScrollerDecrementPage || sender.hitPart == NSScrollerIncrementPage) {
        CGFloat distance =
            max2(1, v ? b.size.height - _verticalPageScroll : b.size.width - _horizontalPageScroll);
        if (range)
            value += distance / range * (sender.hitPart == NSScrollerDecrementPage ? -1 : 1);
    }
    NSPoint p = b.origin;
    if (v)
        p.y = d.origin.y + range * (_contentView.flipped ? value : 1 - value);
    else
        p.x = d.origin.x + range * value;
    [_contentView scrollToPoint:p];
    if (!NSEqualPoints(_contentView.bounds.origin,b.origin))
        [NSNotificationCenter.defaultCenter postNotificationName:NSScrollViewDidLiveScrollNotification object:self];
}
- (void)mineCancelWheelEndTimer {
    [_wheelEndTimer invalidate];
    [_wheelEndTimer release];
    _wheelEndTimer=nil;
}
- (void)mineCancelElasticReturn {
    [_elasticReturnTimer invalidate];
    [_elasticReturnTimer release];
    _elasticReturnTimer = nil;
}
- (BOOL)mineHasElasticOffset {
    NSRect bounds = _contentView.bounds;
    return !NSEqualPoints(bounds.origin, [_contentView constrainBoundsRect:bounds].origin);
}
- (void)mineMoveElasticTo:(NSPoint)point {
    NSPoint before = _contentView.bounds.origin;
    NSRect target = _contentView.bounds;
    target.origin = point;
    if (NSEqualPoints(point, [_contentView constrainBoundsRect:target].origin))
        [_contentView scrollToPoint:point];
    else [_contentView mineScrollToElasticPoint:point];
    if (!NSEqualPoints(before, _contentView.bounds.origin))
        [NSNotificationCenter.defaultCenter postNotificationName:NSScrollViewDidLiveScrollNotification object:self];
}
- (void)mineSettleElasticScroll {
    if ([self mineHasElasticOffset])
        [self mineMoveElasticTo:[_contentView constrainBoundsRect:_contentView.bounds].origin];
}
- (void)mineBeginElasticReturn {
    [self mineCancelWheelEndTimer];
    [self mineCancelElasticReturn];
    if (![self mineHasElasticOffset]) { [self mineEndLiveScroll]; return; }
    _elasticReturnTime = NSProcessInfo.processInfo.systemUptime;
    __weak NSScrollView *view = self;
    _elasticReturnTimer = [[NSTimer timerWithTimeInterval:1.0/60 repeats:YES block:^(NSTimer *timer) {
        NSScrollView *scroll = view;
        if (!scroll) return;
        NSRect bounds = scroll->_contentView.bounds;
        NSPoint target = [scroll->_contentView constrainBoundsRect:bounds].origin;
        NSTimeInterval now = NSProcessInfo.processInfo.systemUptime;
        double decay = exp(-22 * max2(0, now - scroll->_elasticReturnTime));
        scroll->_elasticReturnTime = now;
        NSPoint point = NSMakePoint(target.x + (bounds.origin.x-target.x)*decay,
                                    target.y + (bounds.origin.y-target.y)*decay);
        if (fabs(point.x-target.x) < .1 && fabs(point.y-target.y) < .1) {
            [scroll mineEndLiveScroll];
        } else [scroll mineMoveElasticTo:point];
    }] retain];
    [NSRunLoop.mainRunLoop addTimer:_elasticReturnTimer forMode:NSRunLoopCommonModes];
}
- (void)mineBeginLiveScroll {
    if (_liveScrolling) return;
    _liveScrolling=YES;
    [NSNotificationCenter.defaultCenter postNotificationName:NSScrollViewWillStartLiveScrollNotification object:self];
}
- (void)mineEndLiveScroll {
    [self mineCancelWheelEndTimer];
    [self mineCancelElasticReturn];
    [self mineSettleElasticScroll];
    _trackingScroller=nil;
    if (!_liveScrolling) return;
    _liveScrolling=NO;
    [NSNotificationCenter.defaultCenter postNotificationName:NSScrollViewDidEndLiveScrollNotification object:self];
}
- (void)mineBeginScrollerTracking:(NSScroller *)scroller {
    if (scroller!=_verticalScroller && scroller!=_horizontalScroller) return;
    [self mineCancelWheelEndTimer];
    [self mineCancelElasticReturn];
    [self mineSettleElasticScroll];
    _trackingScroller=scroller;
    [self mineBeginLiveScroll];
}
- (void)mineEndScrollerTracking:(NSScroller *)scroller {
    if (_trackingScroller==scroller) [self mineEndLiveScroll];
}
- (void)mineScheduleWheelEnd {
    if (_trackingScroller || !_liveScrolling) return;
    [self mineCancelWheelEndTimer];
    __weak NSScrollView *view=self;
    _wheelEndTimer=[[NSTimer timerWithTimeInterval:0.15 repeats:NO block:^(NSTimer *timer) {
        [view mineBeginElasticReturn];
    }] retain];
    [NSRunLoop.mainRunLoop addTimer:_wheelEndTimer forMode:NSRunLoopCommonModes];
}
static CGFloat rubberDistance(CGFloat distance, CGFloat extent, BOOL inverse) {
    if (!distance || extent <= 0) return 0;
    CGFloat length = fabs(distance);
    CGFloat value = inverse ? extent*length/(.55*max2(.001,extent-length)) :
                             extent*.55*length/(extent+.55*length);
    return distance < 0 ? -value : value;
}
- (BOOL)mineAllowsElasticity:(BOOL)vertical {
    NSScrollElasticity mode = vertical ? _verticalScrollElasticity : _horizontalScrollElasticity;
    if (mode != NSScrollElasticityAutomatic) return mode == NSScrollElasticityAllowed;
    NSRect document = _contentView.documentView.frame, bounds = _contentView.bounds;
    BOOL h = _hasHorizontalScroller && !_horizontalScroller.hidden;
    BOOL v = _hasVerticalScroller && !_verticalScroller.hidden;
    return vertical ? v || document.size.height > bounds.size.height || !h :
        document.size.width > bounds.size.width || (!v && h);
}
- (void)mineUpdateElasticityForAxis:(BOOL)vertical {
    if ([self mineAllowsElasticity:vertical]) return;
    NSPoint point = _contentView.bounds.origin;
    NSPoint constrained = [_contentView constrainBoundsRect:_contentView.bounds].origin;
    if (vertical) point.y = constrained.y;
    else point.x = constrained.x;
    [self mineMoveElasticTo:point];
    if (![self mineHasElasticOffset] && _liveScrolling) [self mineEndLiveScroll];
}
- (void)scrollWheel:(NSEvent *)e {
    [self mineCancelElasticReturn];
    BOOL precise = e.hasPreciseScrollingDeltas && _contentView.documentView != nil;
    if (!precise) [self mineSettleElasticScroll];
    NSRect target=_contentView.bounds;
    NSPoint old=target.origin;
    CGFloat dx = e.scrollingDeltaX, dy = e.scrollingDeltaY;
    if (precise) {
        NSPoint bounded = [_contentView constrainBoundsRect:target].origin;
        target.origin.x = bounded.x + rubberDistance(old.x-bounded.x,target.size.width,YES);
        target.origin.y = bounded.y + rubberDistance(old.y-bounded.y,target.size.height,YES);
    }
    target.origin.x -= dx;
    target.origin.y += _contentView.flipped ? -dy : dy;
    NSPoint raw = target.origin;
    target = [_contentView constrainBoundsRect:target];
    if (precise && [self mineAllowsElasticity:NO])
        target.origin.x += rubberDistance(raw.x-target.origin.x,target.size.width,NO);
    if (precise && [self mineAllowsElasticity:YES])
        target.origin.y += rubberDistance(raw.y-target.origin.y,target.size.height,NO);
    if (!_contentView || NSEqualPoints(target.origin,old)) {
        if ([self mineHasElasticOffset]) { [self mineScheduleWheelEnd]; return; }
        [super scrollWheel:e];
        return;
    }
    [self mineBeginLiveScroll];
    [self mineMoveElasticTo:target.origin];
    [self mineScheduleWheelEnd];
}
- (void)viewWillMoveToWindow:(NSWindow *)window {
    if (self.window!=window) [self mineEndLiveScroll];
    [super viewWillMoveToWindow:window];
}
- (void)flashScrollers {
    [_verticalScroller setNeedsDisplay:YES];
    [_horizontalScroller setNeedsDisplay:YES];
}
- (void)drawRect:(NSRect)r {
    if (_borderType != NSNoBorder) {
        [NSColor.grayColor set];
        NSFrameRect(self.bounds);
    }
}
- (void)dealloc {
    [self mineCancelWheelEndTimer];
    [self mineCancelElasticReturn];
    _horizontalRulerView.scrollView = nil;
    _verticalRulerView.scrollView = nil;
    [_horizontalRulerView release];
    [_verticalRulerView release];
    [_shownHeader release];
    [_shownCorner release];
    [_contentView release];
    [_verticalScroller release];
    [_horizontalScroller release];
    [super dealloc];
}
@end
@implementation NSView (NSScrolling)
- (NSScrollView *)enclosingScrollView {
    for (NSView *p = self.superview; p; p = p.superview)
        if ([p isKindOfClass:NSScrollView.class])
            return (NSScrollView *)p;
    return nil;
}
- (NSClipView *)mineClip {
    for (NSView *p = self.superview; p; p = p.superview)
        if ([p isKindOfClass:NSClipView.class])
            return (NSClipView *)p;
    return nil;
}
- (BOOL)scrollRectToVisible:(NSRect)rect {
    NSClipView *clip = [self mineClip];
    if (!clip)
        return NO;
    NSRect r = [clip convertRect:rect fromView:self], b = clip.bounds;
    NSPoint p = b.origin;
    if (NSMinX(r) < NSMinX(b))
        p.x = NSMinX(r);
    else if (NSMaxX(r) > NSMaxX(b))
        p.x = min2(NSMinX(r), NSMaxX(r) - b.size.width);
    if (NSMinY(r) < NSMinY(b))
        p.y = NSMinY(r);
    else if (NSMaxY(r) > NSMaxY(b))
        p.y = min2(NSMinY(r), NSMaxY(r) - b.size.height);
    [clip scrollToPoint:p];
    return !NSEqualPoints(b.origin, clip.bounds.origin);
}
- (void)scrollPoint:(NSPoint)p {
    NSClipView *c = [self mineClip];
    if (c)
        [c scrollToPoint:[c convertPoint:p fromView:self]];
}
- (BOOL)autoscroll:(NSEvent *)e {
    NSClipView *c = [self mineClip];
    if (!c)
        return NO;
    NSPoint point = [c convertPoint:e.locationInWindow fromView:nil], before = c.bounds.origin;
    NSPoint target = before;
    if (point.x < NSMinX(c.bounds))
        target.x -= 10;
    else if (point.x > NSMaxX(c.bounds))
        target.x += 10;
    if (point.y < NSMinY(c.bounds))
        target.y -= 10;
    else if (point.y > NSMaxY(c.bounds))
        target.y += 10;
    [c scrollToPoint:target];
    return !NSEqualPoints(before, c.bounds.origin);
}
@end
