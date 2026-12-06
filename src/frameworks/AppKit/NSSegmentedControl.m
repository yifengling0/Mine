/* SPDX-License-Identifier: MIT */
#import "AppKitPrivate.h"
#import "../Foundation/FoundationPrivate.h"
#import <AppKit/AppKit.h>
#include <math.h>
@interface MineSegment : NSObject <NSCopying>
@property(copy) NSString *label;
@property(copy) NSString *toolTip;
@property(retain) NSImage *image;
@property(retain) NSMenu *menu;
@property NSImageScaling imageScaling;
@property CGFloat width;
@property NSInteger tag;
@property BOOL enabled, selected, showsMenuIndicator;
@property(retain) NSAccessibilityElement *accessibilityElement;
@end
@implementation MineSegment
- (instancetype)init {
    if ((self = [super init])) {
        _label = [@"" copy];
        _enabled = YES;
        _showsMenuIndicator=YES;
    }
    return self;
}
- (id)copyWithZone:(NSZone *)zone {
    MineSegment *s = [MineSegment new];
    s.label = _label;
    s.toolTip = _toolTip;
    s.image = _image;
    s.menu = _menu;
    s.showsMenuIndicator=_showsMenuIndicator;
    s.imageScaling = _imageScaling;
    s.width = _width;
    s.tag = _tag;
    s.enabled = _enabled;
    s.selected = _selected;
    return s;
}
- (void)dealloc {
    [_label release];
    [_toolTip release]; [_image release]; [_menu release]; [_accessibilityElement release];
    [super dealloc];
}
@end
// An archive record, backed by the same real model used by authored controls.
// Field names/inverted Disabled bit: pinned MIT Cocotron NSSegmentItem.m.
@interface NSSegmentItem : MineSegment
@end
@implementation NSSegmentItem
- (instancetype)initWithCoder:(NSCoder *)coder {
    if ((self = [super init])) {
        id label = [coder decodeObjectForKey:@"NSSegmentItemLabel"];
        if (label && ![label isKindOfClass:NSString.class])
            mineRaise(NSInvalidUnarchiveOperationException, @"Invalid segment label");
        self.label = label ?: @"";
        self.image=[coder decodeObjectForKey:@"NSSegmentItemImage"];
        self.menu=[coder decodeObjectForKey:@"NSSegmentItemMenu"];
        if ([coder containsValueForKey:@"NSSegmentItemShowsMenuIndicator"])
            self.showsMenuIndicator=[coder decodeBoolForKey:@"NSSegmentItemShowsMenuIndicator"];
        self.toolTip=[coder decodeObjectForKey:@"NSSegmentItemToolTip"];
        if ([coder containsValueForKey:@"NSSegmentItemImageScaling"]) self.imageScaling=[coder decodeIntegerForKey:@"NSSegmentItemImageScaling"];
        self.enabled = ![coder decodeBoolForKey:@"NSSegmentItemDisabled"];
        self.selected = [coder decodeBoolForKey:@"NSSegmentItemSelected"];
        self.tag = [coder decodeIntegerForKey:@"NSSegmentItemTag"];
        self.width = [coder decodeDoubleForKey:@"NSSegmentItemWidth"];
    }
    return self;
}
@end
@implementation NSSegmentedCell {
    NSMutableArray *_items;
    NSInteger _last;
}
@dynamic font;
+ (void)initialize {
    if (self == NSSegmentedCell.class) [self exposeBinding:NSSelectedTagBinding];
}
+ (BOOL)automaticallyNotifiesObserversForKey:(NSString *)key {
    return [key isEqual:@"mineBindingSelectedTag"] ? NO : [super automaticallyNotifiesObserversForKey:key];
}
+ (NSSet *)keyPathsForValuesAffectingMineBindingSelectedTag { return [NSSet setWithObject:@"selectedTag"]; }
- (NSInteger)selectedTag {
    NSInteger selected = self.selectedSegment;
    return selected < 0 ? -1 : [self tagForSegment:selected];
}
- (NSNumber *)mineBindingSelectedTag { return @(self.selectedTag); }
- (void)setMineBindingSelectedTag:(NSNumber *)value {
    if (value) [self selectSegmentWithTag:value.integerValue];
    else self.selectedSegment = -1;
}
- (void)mineChangeSelectedTag:(void (^)(void))change {
    NSView *control = self.controlView;
    [self willChangeValueForKey:@"selectedTag"];
    [control willChangeValueForKey:@"selectedTag"];
    @try {
        change();
    } @finally {
        [control didChangeValueForKey:@"selectedTag"];
        [self didChangeValueForKey:@"selectedTag"];
    }
}
- (instancetype)init {
    if ((self = [super init])) {
        _items = [NSMutableArray new];
        _last = -1;
        self.bordered = YES;
        self.font = [NSFont systemFontOfSize:0];
    }
    return self;
}
- (instancetype)initWithCoder:(NSCoder *)coder {
    if ((self = [super initWithCoder:coder])) {
        id items = [coder decodeObjectForKey:@"NSSegmentImages"];
        if (items && ![items isKindOfClass:NSArray.class])
            mineRaise(NSInvalidUnarchiveOperationException, @"Invalid segment array");
        for (id item in items)
            if (![item isKindOfClass:MineSegment.class])
                mineRaise(NSInvalidUnarchiveOperationException, @"Invalid segment item");
        if (items) {
            NSMutableArray *snapshot = [items mutableCopy];
            [_items release];
            _items = snapshot;
        }
        if ([coder containsValueForKey:@"NSSegmentStyle"])
            self.segmentStyle = [coder decodeIntegerForKey:@"NSSegmentStyle"];
        if ([coder containsValueForKey:@"NSTrackingMode"])
            self.trackingMode = [coder decodeIntegerForKey:@"NSTrackingMode"];
        if ([coder containsValueForKey:@"NSSelectedSegment"])
            self.selectedSegment = [coder decodeIntegerForKey:@"NSSelectedSegment"];
    }
    return self;
}
- (MineSegment *)mineItem:(NSInteger)i {
    if (i < 0 || (NSUInteger)i >= _items.count)
        mineRaise(NSRangeException, @"Segment index out of range");
    return _items[i];
}
- (NSInteger)segmentCount {
    return _items.count;
}
- (void)setSegmentCount:(NSInteger)n {
    if (n < 0)
        mineRaise(NSInvalidArgumentException, @"Negative segment count");
    if (n == self.segmentCount) return;
    [self mineChangeSelectedTag:^{
        while ((NSInteger)_items.count > n)
            [_items removeLastObject];
        while ((NSInteger)_items.count < n)
            [_items addObject:[[[MineSegment alloc] init] autorelease]];
        if (_last >= n) _last = -1;
    }];
    [self.controlView setNeedsDisplay:YES];
    [self.controlView invalidateIntrinsicContentSize];
}
#define SEGMENT_FIELD(T, Name, get, prop, Geometry)                                                          \
    -(void)set##Name : (T)v forSegment : (NSInteger)i {                                            \
        [self mineItem:i].prop = v;                                                                \
        [self.controlView setNeedsDisplay:YES];                                                    \
        if (Geometry) [self.controlView invalidateIntrinsicContentSize];                            \
    }                                                                                              \
    -(T)get##ForSegment : (NSInteger)i {                                                           \
        return [self mineItem:i].prop;                                                             \
    }
SEGMENT_FIELD(NSString *, Label, label, label, YES)
SEGMENT_FIELD(NSImage *, Image, image, image, YES)
SEGMENT_FIELD(NSMenu *, Menu, menu, menu, NO)
SEGMENT_FIELD(BOOL, ShowsMenuIndicator, showsMenuIndicator, showsMenuIndicator, YES)
SEGMENT_FIELD(NSString *, ToolTip, toolTip, toolTip, NO)
SEGMENT_FIELD(NSImageScaling, ImageScaling, imageScaling, imageScaling, NO)
    SEGMENT_FIELD(CGFloat, Width, width, width, YES)
        SEGMENT_FIELD(BOOL, Enabled, isEnabled, enabled, NO)
#undef SEGMENT_FIELD
- (NSInteger)tagForSegment:(NSInteger)i { return [self mineItem:i].tag; }
- (void)setTag:(NSInteger)tag forSegment:(NSInteger)i {
    MineSegment *item = [self mineItem:i];
    if (item.tag == tag) return;
    if (i == self.selectedSegment) [self mineChangeSelectedTag:^{ item.tag = tag; }];
    else item.tag = tag;
    [self.controlView setNeedsDisplay:YES];
}
    - (NSInteger)selectedSegment {
    if (_last >= 0 && _last < self.segmentCount && [self mineItem:_last].selected)
        return _last;
    for (NSInteger i = 0; i < self.segmentCount; i++)
        if ([self mineItem:i].selected)
            return i;
    return -1;
}
- (void)setSelected:(BOOL)b forSegment:(NSInteger)i {
    MineSegment *s = [self mineItem:i];
    [self mineChangeSelectedTag:^{
        if (b && self.trackingMode != NSSegmentSwitchTrackingSelectAny)
            for (MineSegment *part in _items) part.selected = NO;
        s.selected = b;
        if (b) _last = i;
        else if (_last == i) _last = -1;
    }];
    [self.controlView setNeedsDisplay:YES];
}
- (BOOL)isSelectedForSegment:(NSInteger)i {
    return [self mineItem:i].selected;
}
- (void)setSelectedSegment:(NSInteger)i {
    if (i == -1) {
        if (self.selectedSegment < 0) return;
        [self mineChangeSelectedTag:^{
            for (MineSegment *s in _items) s.selected = NO;
            _last = -1;
        }];
        [self.controlView setNeedsDisplay:YES];
    } else
        [self setSelected:YES forSegment:i];
}
- (BOOL)selectSegmentWithTag:(NSInteger)tag {
    for (NSInteger i = 0; i < self.segmentCount; i++)
        if ([self tagForSegment:i] == tag) {
            self.selectedSegment = i;
            return YES;
        }
    return NO;
}
- (void)setTrackingMode:(NSSegmentSwitchTracking)t {
    _trackingMode = t;
    NSInteger i = self.selectedSegment;
    if (i >= 0 && t != NSSegmentSwitchTrackingSelectAny)
        [self setSelected:YES forSegment:i];
}
// Width zero requests this segment's content width, not an equal-width share.
// Use the same measured minimum for intrinsic size, painting and tracking.
- (CGFloat)minePreferredWidth:(MineSegment *)segment {
    return segment.width > 0 ? segment.width
        : [segment.label sizeWithAttributes:@{NSFontAttributeName:self.font}].width +
              segment.image.size.width+(segment.image && segment.label.length ? 4 : 0)+
              (segment.menu && segment.showsMenuIndicator ? 11 : 0)+14;
}
- (NSArray *)mineSegmentWidthsInFrame:(NSRect)frame {
    NSMutableArray *widths=[NSMutableArray arrayWithCapacity:_items.count];
    CGFloat total=0;
    NSUInteger automatic=0;
    for (MineSegment *segment in _items) {
        CGFloat width=[self minePreferredWidth:segment];
        [widths addObject:@(width)];
        total+=width;
        automatic+=segment.width<=0;
    }
    // Preserve explicit widths; distribute only surplus to automatic segments.
    CGFloat extra=automatic && frame.size.width>total ? (frame.size.width-total)/automatic : 0;
    if (extra>0)
        for (NSUInteger i=0;i<_items.count;i++)
            if ([(MineSegment *)_items[i] width]<=0)
                widths[i]=@([widths[i] doubleValue]+extra);
    return widths;
}
- (NSRect)mineSegmentRect:(NSInteger)index in:(NSRect)frame {
    NSArray *widths=[self mineSegmentWidthsInFrame:frame];
    NSRect rect=frame;
    for (NSInteger i=0;i<self.segmentCount;i++) {
        rect.size.width=[widths[i] doubleValue];
        if (i==index)return rect;
        rect.origin.x+=rect.size.width;
    }
    return NSZeroRect;
}
- (NSInteger)mineHit:(NSPoint)p in:(NSView *)view {
    // Preferred contents may exceed an undersized view, but tracking may not.
    if (!NSMouseInRect(p,view.bounds,view.flipped))return -1;
    NSArray *widths=[self mineSegmentWidthsInFrame:view.bounds];
    NSRect rect=view.bounds;
    for (NSInteger i=0;i<self.segmentCount;i++) {
        rect.size.width=[widths[i] doubleValue];
        if (NSMouseInRect(p,rect,view.flipped))return i;
        rect.origin.x+=rect.size.width;
    }
    return -1;
}
- (void)drawWithFrame:(NSRect)frame inView:(NSView *)v {
    NSArray *widths=[self mineSegmentWidthsInFrame:frame];
    NSRect r=frame;
    for (NSInteger i = 0; i < self.segmentCount; i++) {
        MineSegment *s = [self mineItem:i];
        r.size.width=[widths[i] doubleValue];
        if (self.bordered || s.selected) {
            [(s.selected ? NSColor.darkGrayColor : NSColor.lightGrayColor) setFill];
            NSRectFill(r);
        }
        if (self.bordered) { [NSColor.grayColor setFill]; NSFrameRect(r); }
        NSDictionary *attrs = @{
            NSFontAttributeName : self.font,
            NSForegroundColorAttributeName : (!self.enabled || !s.enabled) ? NSColor.grayColor
            : s.selected                                                   ? NSColor.whiteColor
                                                                           : NSColor.blackColor
        };
        NSSize text = [s.label sizeWithAttributes:attrs];
        [NSGraphicsContext saveGraphicsState];
        @try {
            NSRectClip(r);
            NSSize icon=s.image.size;
            CGFloat gap=icon.width && text.width ? 4 : 0;
            CGFloat indicator=s.menu && s.showsMenuIndicator ? 11 : 0;
            CGFloat space=fmax(0,NSWidth(r)-indicator-text.width-gap-4),height=fmax(0,NSHeight(r)-4);
            if (icon.width>0 && icon.height>0 && s.imageScaling!=NSImageScaleNone) {
                if (s.imageScaling==NSImageScaleAxesIndependently) icon=NSMakeSize(space,height);
                else {
                    CGFloat scale=fmin(space/icon.width,height/icon.height);
                    if (s.imageScaling==NSImageScaleProportionallyDown) scale=fmin(1,scale);
                    icon=NSMakeSize(icon.width*scale,icon.height*scale);
                }
            }
            CGFloat x=NSMidX(r)-(indicator+icon.width+gap+text.width)/2;
            if (s.image) [s.image drawInRect:NSMakeRect(x,NSMidY(r)-icon.height/2,icon.width,icon.height)
                fromRect:NSZeroRect operation:NSCompositeSourceOver fraction:s.enabled?1:.5 respectFlipped:YES hints:nil];
            [s.label drawAtPoint:NSMakePoint(x+icon.width+gap,NSMidY(r)-text.height/2) withAttributes:attrs];
            if (indicator) {
                CGFloat cx=NSMaxX(r)-7,cy=NSMidY(r),dy=v.flipped ? 1.5 : -1.5;
                NSBezierPath *arrow=[NSBezierPath bezierPath];
                [arrow moveToPoint:NSMakePoint(cx-3,cy-dy)]; [arrow lineToPoint:NSMakePoint(cx,cy+dy)];
                [arrow lineToPoint:NSMakePoint(cx+3,cy-dy)]; [NSColor.labelColor setStroke]; [arrow stroke];
            }
        } @finally {
            [NSGraphicsContext restoreGraphicsState];
        }
        r.origin.x+=r.size.width;
    }
}
- (NSSize)cellSize {
    CGFloat w = 0;
    for (MineSegment *s in _items)
        w += [self minePreferredWidth:s];
    return NSMakeSize(w, 24);
}
- (id)copyWithZone:(NSZone *)zone {
    NSSegmentedCell *copy = [super copyWithZone:zone];
    for (MineSegment *part in _items)
        [copy->_items addObject:[[part copy] autorelease]];
    copy->_last = _last;
    copy.trackingMode = _trackingMode;
    copy.font = self.font;
    copy.segmentStyle = _segmentStyle;
    return copy;
}
- (NSArray *)accessibilityChildren {
    NSMutableArray *children = [NSMutableArray arrayWithCapacity:_items.count];
    for (NSUInteger i = 0; i < _items.count; ++i) {
        MineSegment *seg = _items[i];
        if (!seg.accessibilityElement) {
            seg.accessibilityElement = [NSAccessibilityElement accessibilityElementWithRole:@"AXRadioButton"
                                                                                    frame:NSZeroRect
                                                                                    label:seg.label
                                                                                   parent:self.controlView ?: (id)self];
        }
        [children addObject:seg.accessibilityElement];
    }
    return children;
}
- (void)dealloc {
    [_items release];
    [super dealloc];
}
@end
@implementation NSSegmentedControl {
    NSInteger _pressedSegment;
    BOOL _tracking;
}
+ (void)initialize {
    if (self == NSSegmentedControl.class) {
        [self setCellClass:NSSegmentedCell.class];
        [self exposeBinding:NSSelectedTagBinding];
    }
}
+ (BOOL)automaticallyNotifiesObserversForKey:(NSString *)key {
    return [key isEqual:@"mineBindingSelectedTag"] ? NO : [super automaticallyNotifiesObserversForKey:key];
}
+ (NSSet *)keyPathsForValuesAffectingMineBindingSelectedTag { return [NSSet setWithObject:@"selectedTag"]; }
- (NSInteger)selectedTag { return self.mineSegments.selectedTag; }
- (NSNumber *)mineBindingSelectedTag { return @(self.selectedTag); }
- (void)setMineBindingSelectedTag:(NSNumber *)value { [self.mineSegments setMineBindingSelectedTag:value]; }
// The standard tab action queries this index protocol, not segment tags.
- (NSInteger)indexOfSelectedItem { return self.selectedSegment; }
- (NSSegmentedCell *)mineSegments {
    return (NSSegmentedCell *)self.cell;
}
#define SEGMENT_PROP(T, prop, Name)                                                                \
    -(T)prop {                                                                                     \
        return self.mineSegments.prop;                                                             \
    }                                                                                              \
    -(void)set##Name : (T)v {                                                                      \
        self.mineSegments.prop = v;                                                                \
        [self setNeedsDisplay:YES];                                                                \
    }
SEGMENT_PROP(NSInteger, segmentCount, SegmentCount)
    SEGMENT_PROP(NSInteger, selectedSegment, SelectedSegment)
        SEGMENT_PROP(NSSegmentSwitchTracking, trackingMode, TrackingMode)
            SEGMENT_PROP(NSSegmentStyle, segmentStyle, SegmentStyle)
                SEGMENT_PROP(NSFont *, font, Font)
#undef SEGMENT_PROP
#define SEGMENT_FIELD(T, Name, get)                                                                \
    -(void)set##Name : (T)v forSegment : (NSInteger)i {                                            \
        [self.mineSegments set##Name:v forSegment:i];                                              \
    }                                                                                              \
    -(T)get##ForSegment : (NSInteger)i {                                                           \
        return [self.mineSegments get##ForSegment:i];                                              \
    }
                    SEGMENT_FIELD(NSString *, Label, label) SEGMENT_FIELD(NSInteger, Tag, tag)
                    SEGMENT_FIELD(NSImage *, Image, image) SEGMENT_FIELD(NSMenu *, Menu, menu)
                    SEGMENT_FIELD(BOOL, ShowsMenuIndicator, showsMenuIndicator)
                    SEGMENT_FIELD(NSString *, ToolTip, toolTip) SEGMENT_FIELD(NSImageScaling, ImageScaling, imageScaling)
                        SEGMENT_FIELD(CGFloat, Width, width) SEGMENT_FIELD(BOOL, Enabled, isEnabled)
                            SEGMENT_FIELD(BOOL, Selected, isSelected)
#undef SEGMENT_FIELD
    - (BOOL)selectSegmentWithTag : (NSInteger)tag {
    return [self.mineSegments selectSegmentWithTag:tag];
}
- (NSSize)intrinsicContentSize {
    return self.cell.cellSize;
}
- (NSArray *)accessibilityChildren {
    return [self.mineSegments accessibilityChildren];
}
- (void)mouseDown:(NSEvent *)e {
    if([self mineHandleIgnoredMultiClick:e])return;
    _pressedSegment = [self.mineSegments mineHit:[self convertPoint:e.locationInWindow fromView:nil]
                                              in:self];
    _tracking = self.enabled && _pressedSegment >= 0 && [self isEnabledForSegment:_pressedSegment];
    if (_tracking) {
        NSMenu *menu=[self menuForSegment:_pressedSegment];
        if (menu) {
            NSRect r=[self.mineSegments mineSegmentRect:_pressedSegment in:self.bounds];
            _tracking=NO;
            [menu popUpMenuPositioningItem:nil atLocation:NSMakePoint(NSMinX(r),self.flipped?NSMaxY(r):NSMinY(r)) inView:self];
        }
    }
}
- (void)mouseUp:(NSEvent *)e {
    if([self mineHandleIgnoredMultiClick:e])return;
    if (!_tracking)
        return;
    _tracking = NO;
    NSInteger i = [self.mineSegments mineHit:[self convertPoint:e.locationInWindow fromView:nil]
                                          in:self];
    if (!self.enabled || i != _pressedSegment || i < 0 || ![self isEnabledForSegment:i])
        return;
    [self setSelected:self.trackingMode == NSSegmentSwitchTrackingSelectAny
                          ? ![self isSelectedForSegment:i]
                          : YES
           forSegment:i];
    @try {
        [self sendAction:self.action to:self.target];
    } @finally {
        if (self.trackingMode >= NSSegmentSwitchTrackingMomentary && i < self.segmentCount)
            [self setSelected:NO forSegment:i];
    }
}
@end
