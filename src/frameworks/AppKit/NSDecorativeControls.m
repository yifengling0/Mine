/* SPDX-License-Identifier: MIT */
#import <AppKit/AppKit.h>
#include <math.h>
static CGFloat smaller(CGFloat a, CGFloat b) {
    return a < b ? a : b;
}
static CGFloat positive(CGFloat v) {
    return v > 0 ? v : 0;
}
@implementation NSProgressIndicator {
    NSTimer *_timer;
    NSUInteger _step;
    BOOL _running;
}
- (instancetype)initWithFrame:(NSRect)r {
    if ((self = [super initWithFrame:r])) {
        _maxValue = 100;
        _indeterminate = YES;
        _displayedWhenStopped = YES;
    }
    return self;
}
- (void)sizeToFit {
    if (_style != NSProgressIndicatorStyleSpinning)
        return;
    CGFloat side = 32;
    if (_controlSize == NSControlSizeSmall)
        side = 16;
    else if (_controlSize == NSControlSizeMini)
        side = 10;
    [self setFrameSize:NSMakeSize(side, side)];
}
- (void)mineTimer {
    [_timer invalidate];
    [_timer release];
    _timer = nil;
    if (_running && _indeterminate) {
        __weak NSProgressIndicator *weakSelf = self;
        _timer = [[NSTimer timerWithTimeInterval:1.0 / 12
                                         repeats:YES
                                           block:^(NSTimer *t) {
                                             NSProgressIndicator *s = weakSelf;
                                             if (s) {
                                                 s->_step = (s->_step + 1) % 24;
                                                 [s setNeedsDisplay:YES];
                                             } else
                                                 [t invalidate];
                                           }] retain];
        [NSRunLoop.mainRunLoop addTimer:_timer forMode:NSRunLoopCommonModes];
    }
}
- (void)startAnimation:(id)sender {
    if (!_running) {
        _running = YES;
        [self mineTimer];
        [self setNeedsDisplay:YES];
    }
}
- (void)stopAnimation:(id)sender {
    if (_running) {
        _running = NO;
        [self mineTimer];
        [self setNeedsDisplay:YES];
    }
}
- (void)setIndeterminate:(BOOL)b {
    if (_indeterminate != b) {
        _indeterminate = b;
        [self mineTimer];
        [self setNeedsDisplay:YES];
    }
}
- (void)setDoubleValue:(double)v {
    _doubleValue = isnan(v) || v < _minValue ? _minValue : v > _maxValue ? _maxValue : v;
    [self setNeedsDisplay:YES];
}
- (void)setMinValue:(double)v {
    if (!isnan(v)) {
        _minValue = v;
        if (_maxValue < v)
            _maxValue = v;
        self.doubleValue = _doubleValue;
    }
}
- (void)setMaxValue:(double)v {
    if (!isnan(v)) {
        _maxValue = v;
        if (_minValue > v)
            _minValue = v;
        self.doubleValue = _doubleValue;
    }
}
- (void)incrementBy:(double)v {
    self.doubleValue += v;
}
- (void)setDisplayedWhenStopped:(BOOL)b {
    _displayedWhenStopped = b;
    [self setNeedsDisplay:YES];
}
- (void)setStyle:(NSProgressIndicatorStyle)s {
    _style = s;
    [self invalidateIntrinsicContentSize];
    [self setNeedsDisplay:YES];
}
- (void)setControlSize:(NSControlSize)s {
    _controlSize = s;
    [self invalidateIntrinsicContentSize];
    [self setNeedsDisplay:YES];
}
- (NSSize)intrinsicContentSize {
    CGFloat h = _controlSize == NSControlSizeMini    ? 10
                : _controlSize == NSControlSizeSmall ? 14
                                                     : 18;
    return _style == NSProgressIndicatorStyleSpinning ? NSMakeSize(h, h)
                                                      : NSMakeSize(NSViewNoIntrinsicMetric, h);
}
- (void)drawRect:(NSRect)dirty {
    if (!_running && !_displayedWhenStopped)
        return;
    NSRect r = self.bounds;
    CGFloat f = _maxValue > _minValue ? (_doubleValue - _minValue) / (_maxValue - _minValue) : 0;
    if (_style == NSProgressIndicatorStyleSpinning) {
        CGFloat radius = smaller(r.size.width, r.size.height) * .36, dot = positive(radius * .3);
        for (unsigned i = 0; i < 12; i++) {
            if (!_indeterminate && i >= ceil(f * 12))
                continue;
            double angle = i * 6.283185307179586 / 12;
            [[NSColor
                colorWithCalibratedWhite:_indeterminate ? .16 + .055 * ((i + 12 - _step % 12) % 12)
                                                        : .25
                                   alpha:1] setFill];
            NSRectFill(NSMakeRect(NSMidX(r) + radius * cos(angle) - dot / 2,
                                  NSMidY(r) + radius * sin(angle) - dot / 2, dot, dot));
        }
        return;
    }
    [NSColor.lightGrayColor setFill];
    NSRectFill(r);
    [[NSColor colorWithCalibratedRed:.12 green:.45 blue:.86 alpha:1] setFill];
    if (_indeterminate) {
        CGFloat w = r.size.width / 4, t = _step <= 12 ? _step / 12. : (24 - _step) / 12.;
        NSRectFill(NSMakeRect(r.origin.x + (r.size.width - w) * t, r.origin.y, w, r.size.height));
    } else
        NSRectFill(NSMakeRect(r.origin.x, r.origin.y, f * r.size.width, r.size.height));
}
- (void)dealloc {
    [_timer invalidate];
    [_timer release];
    [super dealloc];
}
@end
@implementation NSBox { @public uint32_t _bFlags; }
- (instancetype)initWithCoder:(NSCoder *)coder {
    if ((self = [super initWithCoder:coder])) {
        if ([coder containsValueForKey:@"NSBoxType"])
            self.boxType = [coder decodeIntegerForKey:@"NSBoxType"];
        if ([coder containsValueForKey:@"NSBorderType"])
            self.borderType = [coder decodeIntegerForKey:@"NSBorderType"];
        if ([coder containsValueForKey:@"NSTitlePosition"])
            self.titlePosition = [coder decodeIntegerForKey:@"NSTitlePosition"];
        if ([coder containsValueForKey:@"NSOffsets"])
            self.contentViewMargins = [coder decodeSizeForKey:@"NSOffsets"];
        if ([coder containsValueForKey:@"NSFullyTransparent"])
            self.transparent = [coder decodeBoolForKey:@"NSFullyTransparent"];
        else if ([coder containsValueForKey:@"NSTransparent"])
            self.transparent = [coder decodeBoolForKey:@"NSTransparent"];
        NSCell *title = [coder decodeObjectForKey:@"NSTitleCell"];
        if ([title isKindOfClass:NSCell.class]) {
            self.title = title.stringValue;
            self.titleFont = title.font;
        }
        NSView *content = [coder decodeObjectForKey:@"NSContentView"];
        NSRect archivedContentFrame=NSZeroRect;
        if (content) {
            if (![content isKindOfClass:NSView.class])
                [[NSException exceptionWithName:NSInvalidUnarchiveOperationException
                                        reason:@"Invalid box content view" userInfo:nil] raise];
            archivedContentFrame=content.frame;
            // initWithFrame: made a default content view. Adopt the archived
            // child itself, preserving its outlets, subviews and constraints.
            self.contentView = content;
            content.autoresizingMask = NSViewWidthSizable | NSViewHeightSizable;
        }
        if ([coder containsValueForKey:@"NSBorderWidth2"])
            self.borderWidth = [coder decodeDoubleForKey:@"NSBorderWidth2"];
        if ([coder containsValueForKey:@"NSCornerRadius2"])
            self.cornerRadius = [coder decodeDoubleForKey:@"NSCornerRadius2"];
        NSColor *border = [coder decodeObjectForKey:@"NSBorderColor2"];
        NSColor *fill = [coder decodeObjectForKey:@"NSFillColor2"];
        if ([border isKindOfClass:NSColor.class]) self.borderColor = border;
        if ([fill isKindOfClass:NSColor.class]) self.fillColor = fill;
        // Archive geometry is the input to autoresizing-mask translation.
        // Adopting the content must not replace it with a default theme rect.
        if(content)content.frame=archivedContentFrame;
    }
    return self;
}
- (instancetype)initWithFrame:(NSRect)f {
    if ((self = [super initWithFrame:f])) {
        _title = [@"Box" copy];
        _bFlags |= (uint32_t)NSAtTop << 2;
        _borderType = NSGrooveBorder;
        _borderWidth = 1;
        _contentViewMargins = NSMakeSize(5, 5);
        _borderColor = [NSColor.grayColor retain];
        _fillColor = [NSColor.clearColor retain];
        _titleFont = [[NSFont systemFontOfSize:0] retain];
        self.contentView = [[[NSView alloc] initWithFrame:self.bounds] autorelease];
    }
    return self;
}
- (NSEdgeInsets)alignmentRectInsets {
    if(self.boxType!=NSBoxPrimary && self.boxType!=NSBoxSecondary)return NSEdgeInsetsZero;
    BOOL topTitle=self.titleRect.size.height && (self.titlePosition==NSAboveTop || self.titlePosition==NSAtTop);
    return NSEdgeInsetsMake(topTitle ? 0 : 2,3,4,3);
}
- (NSSize)intrinsicContentSize {
    NSRect title=self.titleRect;
    return title.size.height ? NSMakeSize(ceil(title.size.width+(self.boxType==NSBoxOldStyle ? 9 : 10)),title.size.height)
        : NSMakeSize(NSViewNoIntrinsicMetric,NSViewNoIntrinsicMetric);
}
- (void)mineUpdateGeometry {
    [self mineLayoutContent];
    [self invalidateIntrinsicContentSize];
    [self mineUpdate];
}
- (void)mineUpdate {
    self.needsLayout = YES;
    [self setNeedsDisplay:YES];
}
- (void)setContentView:(NSView *)v {
    if (_contentView == v)
        return;
    [v retain];
    [_contentView removeFromSuperview];
    [_contentView release];
    _contentView = v;
    if (v)
        [self addSubview:v];
    [self mineUpdateGeometry];
}
#define BOX_VALUE(T, Name, prop, geometry) \
    -(void)set##Name : (T)value { \
        _##prop = value; \
        if(geometry)[self mineUpdateGeometry];else [self mineUpdate]; \
    }
- (NSBoxType)boxType { return (_bFlags >> 10) & 7; }
- (void)setBoxType:(NSBoxType)value {
    _bFlags = (_bFlags & ~(7u << 10)) | (((uint32_t)value & 7u) << 10);
    [self mineUpdateGeometry];
}
BOX_VALUE(NSBorderType, BorderType, borderType, YES)
- (NSTitlePosition)titlePosition { return (_bFlags >> 2) & 7; }
- (void)setTitlePosition:(NSTitlePosition)value {
    _bFlags = (_bFlags & ~(7u << 2)) | (((uint32_t)value & 7u) << 2);
    [self mineUpdateGeometry];
}
BOX_VALUE(CGFloat, BorderWidth, borderWidth, YES)
BOX_VALUE(CGFloat, CornerRadius, cornerRadius, NO)
BOX_VALUE(BOOL, Transparent, transparent, NO)
BOX_VALUE(NSSize, ContentViewMargins, contentViewMargins, YES)
#undef BOX_VALUE
#define BOX_OBJECT(T, Name, prop, retainMethod, geometry) \
    -(void)set##Name : (T)value { \
        T old = _##prop; \
        _##prop = [value retainMethod]; \
        [old release]; \
        if(geometry)[self mineUpdateGeometry];else [self mineUpdate]; \
    }
// Text width affects the title's intrinsic size, but not the content insets.
// Preserve an archived/solved content frame when vertical reserve is unchanged.
- (void)setTitle:(NSString *)value {
    CGFloat oldHeight=self.titleRect.size.height;
    NSString *old=_title;_title=[value copy];[old release];
    if(oldHeight!=self.titleRect.size.height)[self mineUpdateGeometry];
    else {[self invalidateIntrinsicContentSize];[self mineUpdate];}
}
- (void)setTitleFont:(NSFont *)value {
    CGFloat oldHeight=self.titleRect.size.height;
    NSFont *old=_titleFont;_titleFont=[value retain];[old release];
    if(oldHeight!=self.titleRect.size.height)[self mineUpdateGeometry];
    else {[self invalidateIntrinsicContentSize];[self mineUpdate];}
}
BOX_OBJECT(NSColor *, FillColor, fillColor, retain, NO)
BOX_OBJECT(NSColor *, BorderColor, borderColor, retain, NO)
#undef BOX_OBJECT
- (CGFloat)mineContentBorder {
    if(_borderType==NSNoBorder)return 0;
    if(self.boxType==NSBoxPrimary || self.boxType==NSBoxSecondary)return 3;
    return self.boxType==NSBoxOldStyle ? 2 : positive(_borderWidth);
}
- (NSRect)titleRect {
    if (!_title.length || self.titlePosition == NSNoTitle || self.boxType == NSBoxSeparator || self.boxType==NSBoxCustom)
        return NSZeroRect;
    NSRect b=self.bounds;
    NSSize size=[_title sizeWithAttributes:_titleFont ? @{NSFontAttributeName:_titleFont} : nil];
    size.width+=4;
    BOOL top=self.titlePosition<=NSBelowTop;
    CGFloat y=top ? b.size.height-size.height : 0;
    if(self.titlePosition==NSBelowTop)y-=[self mineContentBorder]+1;
    if(self.titlePosition==NSAboveBottom)y+=[self mineContentBorder]+1;
    if(self.isFlipped)y=b.size.height-y-size.height;
    return NSMakeRect(NSMinX(b)+(self.boxType==NSBoxOldStyle ? 9 : 10),NSMinY(b)+y,size.width,size.height);
}
- (NSRect)borderRect {
    NSRect b=self.bounds,t=self.titleRect;
    if(!t.size.height)return b;
    BOOL top=self.titlePosition<=NSBelowTop;
    CGFloat inset=0;
    if(self.titlePosition==NSAboveTop || self.titlePosition==NSBelowBottom)inset=t.size.height+1;
    else if(self.titlePosition==NSAtTop || self.titlePosition==NSAtBottom)
        inset=self.boxType==NSBoxOldStyle ? t.size.height/2 : t.size.height+1;
    b.size.height=positive(b.size.height-inset);
    if(top==self.isFlipped)b.origin.y+=inset;
    return b;
}
- (void)mineLayoutContent {
    if(!_contentView)return;
    if(self.boxType==NSBoxSeparator){_contentView.frame=NSZeroRect;return;}
    NSRect b=self.bounds;
    CGFloat titleHeight=self.titleRect.size.height,border=[self mineContentBorder];
    CGFloat x=positive(_contentViewMargins.width)+border,y=positive(_contentViewMargins.height)+border;
    CGFloat reserve=0;
    if(titleHeight) {
        if(self.titlePosition==NSBelowTop || self.titlePosition==NSAboveBottom)reserve=titleHeight+2;
        else if((self.titlePosition==NSAtTop || self.titlePosition==NSAtBottom) && self.boxType==NSBoxOldStyle)reserve=positive(titleHeight-1);
        else reserve=titleHeight+1;
    }
    BOOL top=self.titlePosition<=NSBelowTop;
    b.origin.x+=x;b.origin.y+=y+(top==self.isFlipped ? reserve : 0);
    b.size.width=positive(b.size.width-2*x);b.size.height=positive(b.size.height-2*y-reserve);
    _contentView.frame=b;
}
- (void)resizeSubviewsWithOldSize:(NSSize)oldSize {
    [super resizeSubviewsWithOldSize:oldSize];
    [self mineLayoutContent];
}
- (void)layout {
    // The content is positioned by geometry setters and resizing. A layout
    // pass must preserve frames established by the content's constraints.
    [super layout];
}
- (void)drawRect:(NSRect)dirty {
    if (_transparent)
        return;
    NSRect b = self.borderRect;
    if (NSIsEmptyRect(b))return;
    if (self.boxType == NSBoxSeparator) {
        if (!_borderColor || _borderColor.alphaComponent<=0)return;
        [_borderColor setFill];
        NSRect line=b.size.width>=b.size.height
            ? NSMakeRect(NSMinX(b),NSMidY(b),b.size.width,1)
            : NSMakeRect(NSMidX(b),b.origin.y,1,b.size.height);
        [[NSBezierPath bezierPathWithRect:line] fill];
        return;
    }
    // Box backgrounds composite over their parent. NSRectFill uses copy
    // semantics and would punch a transparent hole for the default clear fill.
    if (_fillColor && _fillColor.alphaComponent>0) {
        [_fillColor setFill];
        [[NSBezierPath bezierPathWithRoundedRect:b xRadius:positive(_cornerRadius)
                                          yRadius:positive(_cornerRadius)] fill];
    }
    if (_borderType != NSNoBorder && _borderWidth > 0 && _borderColor.alphaComponent>0) {
        CGFloat width=smaller(_borderWidth,smaller(b.size.width,b.size.height));
        NSBezierPath *border=[NSBezierPath bezierPathWithRoundedRect:NSInsetRect(b,width/2,width/2)
            xRadius:positive(_cornerRadius-width/2) yRadius:positive(_cornerRadius-width/2)];
        // Leave the title's border opening transparent to the content behind
        // this view, including patterned and translucent parent backgrounds.
        NSRect title=self.titleRect;
        [NSGraphicsContext saveGraphicsState];
        if (!NSIsEmptyRect(title)) {
            NSBezierPath *clip=[NSBezierPath bezierPathWithRect:self.bounds];
            [clip appendBezierPathWithRect:NSIntersectionRect(self.bounds,NSInsetRect(title,-2,0))];
            clip.windingRule=NSEvenOddWindingRule;
            [clip addClip];
        }
        border.lineWidth=width;[_borderColor setStroke];[border stroke];
        [NSGraphicsContext restoreGraphicsState];
    }
    if (self.titleRect.size.height)
        [_title drawInRect:self.titleRect
            withAttributes:_titleFont ? @{NSFontAttributeName : _titleFont} : nil];
}
- (void)dealloc {
    [_title release];
    [_titleFont release];
    [_fillColor release];
    [_borderColor release];
    [_contentView release];
    [super dealloc];
}
@end
