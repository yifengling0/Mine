/* SPDX-License-Identifier: MIT */
#import "../Foundation/FoundationPrivate.h"
#import "AppKitPrivate.h"
#import "MineTextEditing.h"
#import "MineTextLineBreaks.h"
#import <objc/runtime.h>
#include <sys/param.h>
#include <math.h>
NSNotificationName const NSControlTextDidBeginEditingNotification =
                             @"NSControlTextDidBeginEditingNotification",
                         NSControlTextDidChangeNotification = @"NSControlTextDidChangeNotification",
                         NSControlTextDidEndEditingNotification =
                             @"NSControlTextDidEndEditingNotification";
@implementation NSControl (NSControlEditing)
- (NSFormatter *)formatter {
    return self.cell.formatter;
}
- (void)setFormatter:(NSFormatter *)fmt {
    self.cell.formatter=fmt;
    [self setNeedsDisplay:YES];
}
- (NSText *)currentEditor {
    return nil;
}
- (BOOL)abortEditing {
    return NO;
}
- (void)validateEditing {
}
@end
@implementation NSTextFieldCell
@synthesize allowsEditingTextAttributes=_allowsEditingTextAttributes,
            usesSingleLineMode=_usesSingleLineMode, lineBreakMode=_lineBreakMode,
            selectable=_selectable, wraps=_wraps;
@dynamic editable, bezeled, bordered, font, alignment;
- (instancetype)init {
    if ((self = [super init])) {
        _textColor = [NSColor.blackColor retain];
        _backgroundColor = [NSColor.whiteColor retain];
        self.editable = YES;
        self.selectable = YES;
        self.bezeled = YES;
        _drawsBackground = YES;
        _usesSingleLineMode = YES;
        _lineBreakMode = NSLineBreakByClipping;
    }
    return self;
}
- (instancetype)initWithCoder:(NSCoder *)c {
    if ((self = [super initWithCoder:c])) {
        if ([c containsValueForKey:@"NSCellFlags"]) {
            NSUInteger flags = [c decodeIntegerForKey:@"NSCellFlags"];
            BOOL bordered = (flags & 0x00800000U) != 0;
            BOOL bezeled = (flags & 0x00400000U) != 0;
            if (bordered) self.bordered = YES;
            else if (bezeled) self.bezeled = YES;
            else self.bordered = NO;
            self.selectable = (flags & 0x00200000U) != 0;
            self.usesSingleLineMode = (flags & 0x00000400U) != 0;
        }
        if ([c containsValueForKey:@"NSCellFlags2"]) {
            NSUInteger flags = [c decodeIntegerForKey:@"NSCellFlags2"];
            self.alignment = (flags >> 26) & 7;
            self.lineBreakMode = (flags >> 9) & 7;
        }
        // In keyed nibs an omitted NSDrawsBackground denotes a transparent label.
        self.drawsBackground = [c decodeBoolForKey:@"NSDrawsBackground"];
        NSColor *background = [c decodeObjectForKey:@"NSBackgroundColor"];
        NSColor *text = [c decodeObjectForKey:@"NSTextColor"];
        if (background)
            self.backgroundColor = background;
        if (text)
            self.textColor = text;
        if ([c containsValueForKey:@"NSTextBezelStyle"])
            self.bezelStyle = [c decodeIntegerForKey:@"NSTextBezelStyle"];
        if ([c containsValueForKey:@"NSPlaceholderString"])
            self.placeholderString = [c decodeObjectForKey:@"NSPlaceholderString"];
        if ([c containsValueForKey:@"NSEditable"])
            self.editable = [c decodeBoolForKey:@"NSEditable"];
    }
    return self;
}
- (void)setEditable:(BOOL)b {
    [super setEditable:b];
    if (b)
        _selectable = YES;
}
- (void)setSelectable:(BOOL)b {
    _selectable = b;
    if (!b)
        [super setEditable:NO];
}
- (void)setScrollable:(BOOL)scrollable {
    [super setScrollable:scrollable];
    if (scrollable)
        _wraps = NO;
}
- (void)setWraps:(BOOL)wraps {
    if (wraps)
        [super setScrollable:NO];
    _wraps = wraps;
}
- (NSString *)stringValue {
    id obj = self.objectValue;
    return [obj isKindOfClass:NSAttributedString.class] ? [obj string] : [super stringValue];
}
- (NSAttributedString *)attributedStringValue {
    id o = self.objectValue;
    return [o isKindOfClass:NSAttributedString.class]
               ? o
               : [[[NSAttributedString alloc] initWithString:self.stringValue ?: @""] autorelease];
}
- (void)setAttributedStringValue:(NSAttributedString *)s {
    self.objectValue = [[s copy] autorelease];
}
- (NSAttributedString *)mineDisplay {
    id value = self.objectValue;
    NSControl *control =
        [self.controlView isKindOfClass:NSControl.class] ? (NSControl *)self.controlView : nil;
    BOOL empty = !self.stringValue.length;
    NSAttributedString *raw = nil;
    NSString *s = nil;
    if (empty) {
        raw = _placeholderAttributedString;
        s = _placeholderString;
    } else if (control.formatter)
        s = [control.formatter stringForObjectValue:value];
    else if ([value isKindOfClass:NSAttributedString.class])
        raw = value;
    if (!s)
        s = empty ? @"" : self.stringValue;
    NSDictionary *defaultAttributes = @{
        NSFontAttributeName : self.font,
        NSForegroundColorAttributeName : empty || !self.enabled ? NSColor.grayColor
                                                                : (_textColor ?: NSColor.blackColor)
    };
    NSMutableAttributedString *out =
        [[[NSMutableAttributedString alloc] initWithString:raw ? raw.string : s
                                                attributes:defaultAttributes] autorelease];
    if (raw)
        [raw enumerateAttributesInRange:NSMakeRange(0, raw.length)
                                options:0
                             usingBlock:^(NSDictionary *attrs, NSRange r, BOOL *stop) {
                               [out addAttributes:attrs range:r];
                             }];
    return out;
}
- (NSRect)drawingRectForBounds:(NSRect)b {
    CGFloat xPadding = self.bezeled || self.bordered ? 4 : 2;
    CGFloat yPadding = self.bezeled ? 2.5 : self.bordered ? 1 : 0;
    b.origin.x += xPadding;
    b.origin.y += yPadding;
    b.size.width = MAX(0, b.size.width - 2 * xPadding);
    b.size.height = MAX(0, b.size.height - 2 * yPadding);
    return b;
}
- (NSArray *)mineLines:(NSAttributedString *)text width:(CGFloat)width {
    NSMutableArray *lines = [NSMutableArray array];
    NSString *s = text.string;
    NSUInteger position = 0;
    NSInteger max = _usesSingleLineMode ? 1 : _maximumNumberOfLines;
    BOOL truncating = _lineBreakMode >= NSLineBreakByTruncatingHead;
    BOOL wrap = !self.scrollable && !_usesSingleLineMode && !truncating && (_wraps || _lineBreakMode == NSLineBreakByWordWrapping ||
                _lineBreakMode == NSLineBreakByCharWrapping);
    while (position < s.length) {
        NSUInteger end = position, lastBreak = position;
        if (!wrap || width <= 0) {
            NSRange lineBreak=mineTextHardBreakInRange(s,NSMakeRange(position,s.length-position));
            end=lineBreak.location==NSNotFound ? s.length : lineBreak.location;
            // CR+LF is one grapheme. The preceding implementation stepped over
            // that pair even though a standalone LF ends the line.
            while (end < s.length && end > position && [s characterAtIndex:end]=='\n' &&
                   [s characterAtIndex:end-1]=='\r') {
                NSRange next=mineTextHardBreakInRange(s,NSMakeRange(end+1,s.length-end-1));
                end=next.location==NSNotFound ? s.length : next.location;
            }
        } else while (end < s.length && !mineTextHardBreak([s characterAtIndex:end])) {
            NSRange glyph = [s rangeOfComposedCharacterSequenceAtIndex:end];
            NSUInteger next = NSMaxRange(glyph);
            if (end > position &&
                [[text attributedSubstringFromRange:NSMakeRange(position, next - position)] size]
                        .width > width) {
                if (_lineBreakMode != NSLineBreakByCharWrapping && lastBreak > position)
                    end = lastBreak;
                break;
            }
            end = next;
            if ([s characterAtIndex:end - 1] == ' ')
                lastBreak = end;
        }
        NSRange line = NSMakeRange(position, end - position);
        NSAttributedString *part = line.location==0 && line.length==text.length ? text :
            [text attributedSubstringFromRange:line];
        // Apply the ellipsis to the displayed line only. The control retains its full value.
        if (width > 0 && truncating && part.size.width > width) {
            NSDictionary *attrs =
                part.length ? [part attributesAtIndex:0 effectiveRange:NULL] : nil;
            NSAttributedString *dots =
                [[[NSAttributedString alloc] initWithString:@"…" attributes:attrs] autorelease];
            if (dots.size.width > width) {
                part = [part attributedSubstringFromRange:NSMakeRange(0,0)];
            } else {
                NSMutableAttributedString *shortened = [[part mutableCopy] autorelease];
                NSUInteger insertion = _lineBreakMode == NSLineBreakByTruncatingHead ? 0 :
                    _lineBreakMode == NSLineBreakByTruncatingMiddle ? shortened.length / 2 : shortened.length;
                BOOL removeBefore = _lineBreakMode != NSLineBreakByTruncatingHead;
                // Expand a single cut around the midpoint. Keep both original
                // ends and leave composed characters intact.
                while (shortened.length && shortened.size.width + dots.size.width > width) {
                    NSUInteger i = insertion;
                    if (i && (removeBefore || i == shortened.length)) --i;
                    NSRange cut = [shortened.string rangeOfComposedCharacterSequenceAtIndex:i];
                    [shortened deleteCharactersInRange:cut];
                    insertion = cut.location;
                    if (_lineBreakMode == NSLineBreakByTruncatingMiddle) removeBefore = !removeBefore;
                }
                [shortened insertAttributedString:dots atIndex:insertion];
                part = shortened;
            }
        }
        [lines addObject:part];
        if (max > 0 && (NSInteger)lines.count >= max)
            break;
        position = end;
        if (position < s.length && mineTextHardBreak([s characterAtIndex:position]))
            position++;
    }
    return lines;
}
- (NSSize)mineCellSizeWithTextSize:(NSSize)size {
    CGFloat xPadding = self.bezeled || self.bordered ? 4 : 2;
    CGFloat height=MAX(1,ceil(self.font.ascender-self.font.descender+self.font.leading));
    if(self.font.mineIsSystemFont && self.font.pointSize==13) height=MAX(17,height);
    if(self.font.mineIsSystemFont && self.font.pointSize==11) height=MAX(14,height);
    if(!_usesSingleLineMode || [self.objectValue isKindOfClass:NSAttributedString.class]) height=MAX(height,size.height);
    height+=self.bezeled ? 5 : self.bordered ? 4 : 0;
    CGFloat width=size.width+2*xPadding;
    return NSMakeSize(self.bezeled ? ceil(width) : width,height);
}
- (NSSize)cellSize {
    return [self mineCellSizeWithTextSize:[self mineDisplay].size];
}
- (NSSize)cellSizeForBounds:(NSRect)bounds {
    if (self.usesSingleLineMode || !self.wraps) return [self cellSize];
    CGFloat width = [self drawingRectForBounds:bounds].size.width;
    NSAttributedString *text = [self mineDisplay];
    NSArray *lines = [self mineLines:text width:width];
    CGFloat lineHeight = [self mineCellSizeWithTextSize:NSZeroSize].height -
        (self.bezeled ? 5 : self.bordered ? 4 : 0);
    NSSize size = NSZeroSize;
    for (NSAttributedString *line in lines) {
        NSSize measured = line.size;
        size.width = MAX(size.width, measured.width);
        size.height += MAX(lineHeight, measured.height);
    }
    if (text.length && mineTextHardBreak([text.string characterAtIndex:text.length - 1]) &&
        (self.maximumNumberOfLines <= 0 || (NSInteger)lines.count < self.maximumNumberOfLines))
        size.height += lineHeight;
    return [self mineCellSizeWithTextSize:size];
}
- (BOOL)mineObjectValueAffectsIntrinsicContentSizeFrom:(id)previous {
    NSTextField *field = (id)self.controlView;
    id current = self.objectValue;
    if (![field isKindOfClass:NSTextField.class] || field.formatter ||
        ![previous isKindOfClass:NSString.class] || ![current isKindOfClass:NSString.class] ||
        ![previous length] || ![current length])
        return YES;

    // Subclasses with their own metrics can size against the actual value.
    Class cellClass = object_getClass(self), fieldClass = object_getClass(field);
    if (class_getMethodImplementation(cellClass, @selector(cellSize)) !=
            class_getMethodImplementation(NSTextFieldCell.class, @selector(cellSize)) ||
        class_getMethodImplementation(cellClass, @selector(stringValue)) !=
            class_getMethodImplementation(NSTextFieldCell.class, @selector(stringValue)))
        return YES;
    const SEL metrics[] = {@selector(intrinsicContentSize), @selector(firstBaselineOffsetFromTop),
                           @selector(lastBaselineOffsetFromBottom), @selector(alignmentRectInsets)};
    for (unsigned i = 0; i < sizeof(metrics) / sizeof(metrics[0]); ++i)
        if (class_getMethodImplementation(fieldClass, metrics[i]) !=
            class_getMethodImplementation(NSTextField.class, metrics[i]))
            return YES;

    if (field.editable && self.usesSingleLineMode)
        return NO;
    NSDictionary *attributes = @{NSFontAttributeName: self.font};
    NSSize oldSize = [self mineCellSizeWithTextSize:[previous sizeWithAttributes:attributes]];
    NSSize newSize = [self mineCellSizeWithTextSize:[current sizeWithAttributes:attributes]];
    NSEdgeInsets insets = field.alignmentRectInsets;
    CGFloat horizontalInsets = insets.left + insets.right;
    return oldSize.height != newSize.height ||
           (!field.editable && ceil(oldSize.width - horizontalInsets) != ceil(newSize.width - horizontalInsets));
}
- (void)drawWithFrame:(NSRect)b inView:(NSView *)v {
    if (self.bezeled && _bezelStyle == NSTextFieldRoundedBezel) {
        // The bezel has its own interior even when the text cell's optional
        // rectangular background is disabled (as in archived search fields).
        CGFloat radius = MIN(4, MIN(b.size.width, b.size.height) / 2);
        [NSColor.grayColor setFill];
        [[NSBezierPath bezierPathWithRoundedRect:b xRadius:radius yRadius:radius] fill];
        NSRect inner = NSInsetRect(b, 1, 1);
        [(_drawsBackground ? _backgroundColor : NSColor.textBackgroundColor) setFill];
        [[NSBezierPath bezierPathWithRoundedRect:inner
                                       xRadius:MAX(0, radius - 1)
                                       yRadius:MAX(0, radius - 1)] fill];
    } else {
        if (_drawsBackground && _backgroundColor && _backgroundColor.alphaComponent > 0) {
            [_backgroundColor setFill];
            if (_backgroundColor.alphaComponent >= 1) NSRectFill(b);
            else NSRectFillUsingOperation(b, NSCompositeSourceOver);
        }
        if (self.bordered || self.bezeled) {
            [NSColor.grayColor setFill];
            NSFrameRect(b);
        }
    }
    if ([v isKindOfClass:NSControl.class] && [(NSControl *)v currentEditor])
        return;
    [self mineDrawTextInBounds:[self drawingRectForBounds:b] inView:v];
}
- (void)mineDrawTextInBounds:(NSRect)bounds inView:(NSView *)v {
    if (NSIsEmptyRect(bounds)) return;
    NSAttributedString *display = [self mineDisplay];
    NSArray *lines = [self mineLines:display width:bounds.size.width];
    [NSGraphicsContext saveGraphicsState];
    @try {
        NSRectClip(bounds);
        BOOL flipped = v ? v.flipped : NSGraphicsContext.currentContext.isFlipped;
        CGFloat y = flipped ? NSMinY(bounds) : NSMaxY(bounds);
        if (_usesSingleLineMode && lines.count) {
            NSAttributedString *line = lines.firstObject;
            CGFloat lineHeight=line.size.height;
            NSFont *font=line.length ? [line attribute:NSFontAttributeName atIndex:0 effectiveRange:NULL] : self.font;
            CGFloat offset=(NSHeight(bounds)-lineHeight)/2;
            if (font.mineIsSystemFont && lineHeight<=NSHeight(bounds) &&
                (font.pointSize==13 || font.pointSize==11)) {
                CGFloat baseline=font.pointSize==13 ? 14 : 11;
                CGFloat baselineInLine=flipped ? font.ascender : lineHeight+font.descender;
                CGFloat preferred=baseline-baselineInLine;
                offset=MAX(0,MIN(NSHeight(bounds)-lineHeight,preferred));
            }
            y += flipped ? offset : -offset;
        }
        for (NSAttributedString *line in lines) {
            NSSize size = line.size;
            CGFloat x = bounds.origin.x;
            if (self.alignment == NSTextAlignmentCenter)
                x += (bounds.size.width - size.width) / 2;
            else if (self.alignment == NSTextAlignmentRight)
                x += bounds.size.width - size.width;
            if (!flipped)
                y -= size.height;
            [line drawAtPoint:NSMakePoint(x, y)];
            if (flipped)
                y += size.height;
        }
    } @finally {
        [NSGraphicsContext restoreGraphicsState];
    }
}
- (id)copyWithZone:(NSZone *)z {
    NSTextFieldCell *c = [super copyWithZone:z];
    c.font = self.font;
    c.textColor = _textColor;
    c.backgroundColor = _backgroundColor;
    c.bordered = self.bordered;
    c.drawsBackground = _drawsBackground;
    c.selectable = _selectable;
    c.allowsEditingTextAttributes = self.allowsEditingTextAttributes;
    c.alignment = self.alignment;
    c.lineBreakMode = _lineBreakMode;
    c.maximumNumberOfLines = _maximumNumberOfLines;
    c.wraps = _wraps;
    c.usesSingleLineMode = _usesSingleLineMode;
    c.bezelStyle = _bezelStyle;
    c.placeholderString = _placeholderString;
    c.placeholderAttributedString = _placeholderAttributedString;
    return c;
}
- (void)dealloc {
    [_textColor release];
    [_backgroundColor release];
    [_placeholderString release];
    [_placeholderAttributedString release];
    [super dealloc];
}
@end
@interface NSCell (MineTextFieldCellCompat)
@property BOOL truncatesLastVisibleLine;
@property BOOL importsGraphics;
@end
@interface NSControl (MineTextFieldControlCompat)
- (BOOL)refusesFirstResponder;
@end
@implementation NSTextField {
    __weak id<NSTextFieldDelegate> _fieldDelegate;
    __weak NSTextView *_editor;
    BOOL _discard, _pendingEndEditingAction;
    BOOL _forwardsMouseSequence;
    BOOL _allowsDefaultTighteningForTruncation;
    BOOL _allowsCharacterPickerTouchBarItem;
    CGFloat _preferredMaxLayoutWidth;
    NSTextMovement _endingMovement;
}
+ (void)initialize {
    if (self == NSTextField.class)
        [self setCellClass:NSTextFieldCell.class];
}
- (NSString *)mineToolTipAtWindowPoint:(NSPoint)point {
    NSString *toolTip = [super mineToolTipAtWindowPoint:point];
    if (toolTip.length || !self.allowsExpansionToolTips || _editor)
        return toolTip;
    if (![self mouse:[self convertPoint:point fromView:nil] inRect:self.bounds])
        return nil;
    return self.cell.cellSize.width > NSWidth(self.bounds) ? self.stringValue : nil;
}
+ (instancetype)textFieldWithString:(NSString *)s {
    NSTextField *f = [[[self alloc] initWithFrame:NSZeroRect] autorelease];
    f.stringValue = s;
    [f sizeToFit];
    return f;
}
+ (instancetype)labelWithString:(NSString *)s {
    NSTextField *f = [self textFieldWithString:s];
    f.editable = NO;
    f.selectable = NO;
    f.bordered = NO;
    f.bezeled = NO;
    f.drawsBackground = NO;
    [f sizeToFit];
    return f;
}
+ (instancetype)wrappingLabelWithString:(NSString *)s {
    NSTextField *f = [self labelWithString:s];
    f.wraps = YES;
    f.usesSingleLineMode = NO;
    f.lineBreakMode = NSLineBreakByWordWrapping;
    return f;
}
+ (instancetype)labelWithAttributedString:(NSAttributedString *)attributedStringValue {
    NSTextField *f = [self labelWithString:@""];
    if (attributedStringValue)
        f.attributedStringValue = attributedStringValue;
    f.allowsEditingTextAttributes = YES;
    f.selectable = YES;
    [f sizeToFit];
    return f;
}
- (id<NSTextFieldDelegate>)delegate {
    return _fieldDelegate;
}
- (void)setDelegate:(id<NSTextFieldDelegate>)d {
    _fieldDelegate = d;
}
- (void)setAutomaticTextCompletionEnabled:(BOOL)enabled {
    _automaticTextCompletionEnabled=enabled;
    _editor.automaticTextCompletionEnabled=enabled;
}
- (NSTextFieldCell *)mineCell {
    return (NSTextFieldCell *)self.cell;
}
#define TEXT_PROP(T, get, Name, prop)                                                              \
    -(T)get {                                                                                      \
        return self.mineCell.prop;                                                                 \
    }                                                                                              \
    -(void)set##Name : (T)v {                                                                      \
        if (self.mineCell.prop == v) return;                                                       \
        self.mineCell.prop = v;                                                                    \
        [self setNeedsDisplay:YES];                                                                \
        [self invalidateIntrinsicContentSize];                                                     \
    }
// Selection painters temporarily change and restore text colors. Those edits
// affect pixels, not text metrics, and must not schedule another layout solve.
#define TEXT_PAINT_PROP(T, get, Name, prop, equal)                                                 \
    -(T)get { return self.mineCell.prop; }                                                        \
    -(void)set##Name : (T)v {                                                                     \
        T previous = self.mineCell.prop;                                                         \
        if (equal) return;                                                                       \
        self.mineCell.prop = v;                                                                  \
        [self setNeedsDisplay:YES];                                                              \
    }
TEXT_PAINT_PROP(NSColor *, textColor, TextColor, textColor, previous == v || [previous isEqual:v])
TEXT_PAINT_PROP(NSColor *, backgroundColor, BackgroundColor, backgroundColor, previous == v || [previous isEqual:v])
TEXT_PAINT_PROP(BOOL, drawsBackground, DrawsBackground, drawsBackground, previous == v)
#undef TEXT_PAINT_PROP
- (NSTextAlignment)alignment {
    return self.mineCell.alignment;
}
- (void)setAlignment:(NSTextAlignment)alignment {
    NSTextFieldCell *cell = self.mineCell;
    if (cell.alignment == alignment) return;
    cell.alignment = alignment;
    [self setNeedsDisplay:YES];
}
TEXT_PROP(NSFont *, font, Font, font)
                TEXT_PROP(BOOL, isBordered, Bordered, bordered) TEXT_PROP(BOOL, isBezeled, Bezeled,
                                                                          bezeled)
                    TEXT_PROP(NSTextFieldBezelStyle, bezelStyle, BezelStyle, bezelStyle)
                        TEXT_PROP(NSLineBreakMode, lineBreakMode, LineBreakMode, lineBreakMode)
                                TEXT_PROP(NSInteger, maximumNumberOfLines, MaximumNumberOfLines,
                                          maximumNumberOfLines) TEXT_PROP(BOOL, wraps, Wraps, wraps)
                                    TEXT_PROP(BOOL, usesSingleLineMode, UsesSingleLineMode,
                                              usesSingleLineMode)
                                        TEXT_PROP(BOOL, isSelectable, Selectable, selectable)
                                            TEXT_PROP(BOOL, isEditable, Editable, editable)
                                                TEXT_PROP(NSString *, placeholderString,
                                                          PlaceholderString, placeholderString)
                                                    TEXT_PROP(NSAttributedString *,
                                                              placeholderAttributedString,
                                                              PlaceholderAttributedString,
                                                              placeholderAttributedString)
#undef TEXT_PROP
    - (BOOL)allowsEditingTextAttributes { return self.mineCell.allowsEditingTextAttributes; }
- (void)setAllowsEditingTextAttributes:(BOOL)allow {
    self.mineCell.allowsEditingTextAttributes=allow;
    if(_editor)_editor.richText=allow&&!self.formatter;
}
- (BOOL)importsGraphics { return self.mineCell.importsGraphics; }
- (void)setImportsGraphics:(BOOL)flag { self.mineCell.importsGraphics = flag; }
- (BOOL)allowsDefaultTighteningForTruncation { return _allowsDefaultTighteningForTruncation; }
- (void)setAllowsDefaultTighteningForTruncation:(BOOL)flag { _allowsDefaultTighteningForTruncation = !!flag; [self setNeedsDisplay:YES]; }
- (BOOL)allowsCharacterPickerTouchBarItem { return _allowsCharacterPickerTouchBarItem; }
- (void)setAllowsCharacterPickerTouchBarItem:(BOOL)flag { _allowsCharacterPickerTouchBarItem = !!flag; }
- (CGFloat)preferredMaxLayoutWidth { return _preferredMaxLayoutWidth; }
- (void)setPreferredMaxLayoutWidth:(CGFloat)width {
    if (_preferredMaxLayoutWidth == width) return;
    _preferredMaxLayoutWidth = width;
    [self invalidateIntrinsicContentSize];
}
- (id)mineEditedValue:(NSTextView *)editor {
    return self.allowsEditingTextAttributes&&!self.formatter ?
        [[editor.textStorage copy] autorelease] : editor.string;
}
- (NSAttributedString *)attributedStringValue {
    return self.mineCell.attributedStringValue;
}
- (void)setAttributedStringValue:(NSAttributedString *)s {
    self.objectValue = [[s copy] autorelease];
}
- (NSSize)intrinsicContentSize {
    NSSize size=self.cell.cellSize;NSEdgeInsets insets=self.alignmentRectInsets;
    return NSMakeSize(self.editable ? NSViewNoIntrinsicMetric : ceil(size.width-insets.left-insets.right),
                      size.height-insets.top-insets.bottom);
}
- (NSEdgeInsets)alignmentRectInsets {
    return self.bezeled || self.bordered ? NSEdgeInsetsZero : NSEdgeInsetsMake(0,2,0,2);
}
- (CGFloat)firstBaselineOffsetFromTop {
    NSFont *font=self.font;
    if (font.mineIsSystemFont && (font.pointSize==13 || font.pointSize==11))
        return (font.pointSize==13 ? 14 : 11)+(self.bezeled ? 3 : self.bordered ? 1 : 0);
    return font.ascender+(self.bezeled ? 2.5 : self.bordered ? 1 : 0);
}
- (CGFloat)lastBaselineOffsetFromBottom {
    if (self.font.mineIsSystemFont && (self.font.pointSize==13 || self.font.pointSize==11))
        return self.bezeled ? 5 : self.bordered ? 6 : 3;
    CGFloat line=ceil(self.font.ascender-self.font.descender+self.font.leading);
    CGFloat padding=self.bezeled ? 2.5 : self.bordered ? 1 : 0;
    return line-self.font.ascender+padding;
}
- (BOOL)acceptsFirstResponder {
    return self.enabled && ![self refusesFirstResponder] && (self.editable || self.selectable);
}
- (NSText *)currentEditor {
    return _editor;
}
- (void)mineNotice:(NSString *)name selector:(SEL)sel editor:(NSText *)editor {
    NSDictionary *info = [name isEqual:NSControlTextDidEndEditingNotification] ?
        @{@"NSFieldEditor":editor,@"NSTextMovement":@(_endingMovement)} :
        @{@"NSFieldEditor":editor};
    NSNotification *n = [NSNotification notificationWithName:name object:self userInfo:info];
    [NSNotificationCenter.defaultCenter postNotification:n];
    id d = _fieldDelegate;
    if ([d respondsToSelector:sel])
        [d performSelector:sel withObject:n];
}
- (BOOL)mineActivateEditor:(NSWindow *)w {
    if (!self.acceptsFirstResponder || self.window != w)
        return NO;
    if (_editor && w.firstResponder == _editor)
        return YES;
    NSTextView *editor = (NSTextView *)[w fieldEditor:YES forObject:self];
    if ([_fieldDelegate respondsToSelector:@selector(control:textShouldBeginEditing:)] &&
        ![_fieldDelegate control:self textShouldBeginEditing:editor])
        return NO;
    if (![w makeFirstResponder:nil])
        return NO;
    // A completed end-editing action may have deliberately selected a
    // different control. Do not steal its shared editor during reentry.
    if(w.firstResponder!=w)return NO;
    editor.fieldEditor = YES;
    editor.editable = self.editable;
    editor.selectable = self.selectable;
    editor.richText = self.allowsEditingTextAttributes&&!self.formatter;
    editor.typingAttributes = nil;
    editor.automaticTextCompletionEnabled = self.automaticTextCompletionEnabled;
    editor.automaticSpellingCorrectionEnabled = [NSUserDefaults.standardUserDefaults boolForKey:@"NSAutomaticSpellingCorrectionEnabled"];
    editor.drawsBackground = NO;
    editor.font = self.font;
    editor.textColor = self.textColor;
    editor.alignment = self.alignment;
    editor.textContainerInset = NSZeroSize;
    NSString *s =
        self.formatter ? [self.formatter editingStringForObjectValue:self.objectValue] : nil;
    editor.string = s ?: self.stringValue;
    if(editor.richText && self.stringValue.length)
        [editor.textStorage setAttributedString:[self.mineCell mineDisplay]];
    editor.frame = [self.cell drawingRectForBounds:self.bounds];
    editor.autoresizingMask = NSViewWidthSizable | NSViewHeightSizable;
    [self addSubview:editor];
    _editor = editor;
    [editor mineSetFieldOwner:self];
    if (![w makeFirstResponder:editor]) {
        _editor = nil;
        [editor mineSetFieldOwner:nil];
        [editor removeFromSuperview];
        return NO;
    }
    [self mineNotice:NSControlTextDidBeginEditingNotification
            selector:@selector(controlTextDidBeginEditing:)
              editor:editor];
    [self setNeedsDisplay:YES];
    return YES;
}
- (BOOL)mineUpdatesValueWhileEditing { return self.continuous; }
- (BOOL)mineHandleEditingEvent:(NSEvent *)event { return NO; }
- (void)mineModified:(NSTextView *)editor {
    if ([self mineUpdatesValueWhileEditing] && !self.formatter) {
        if(self.allowsEditingTextAttributes)self.attributedStringValue=editor.textStorage;
        else self.stringValue=editor.string;
    }
    [self mineNotice:NSControlTextDidChangeNotification
            selector:@selector(controlTextDidChange:)
              editor:editor];
}
- (BOOL)mineEndEditing:(NSTextView *)e {
    if (!_discard) {
        if ([_fieldDelegate respondsToSelector:@selector(control:textShouldEndEditing:)] &&
            ![_fieldDelegate control:self textShouldEndEditing:e])
            return NO;
        id value = [self mineEditedValue:e];
        if (self.formatter && ![self.formatter getObjectValue:&value
                                                    forString:e.string
                                             errorDescription:NULL])
            return NO;
        if (self.editable)
            self.objectValue = value;
    }
    _pendingEndEditingAction=!_discard && self.cell.sendsActionOnEndEditing;
    _editor = nil;
    [e mineSetFieldOwner:nil];
    [e removeFromSuperview];
    [self setNeedsDisplay:YES];
    [self mineNotice:NSControlTextDidEndEditingNotification
            selector:@selector(controlTextDidEndEditing:)
              editor:e];
    return YES;
}
- (void)mineDidEndEditing {
    BOOL send=_pendingEndEditingAction;
    _pendingEndEditingAction=NO;
    if(send)[self sendAction:self.action to:self.target];
}
/* AppKit ends field editing on Return: the action fires and the window
 * becomes first responder again. Subclasses that need to keep the caret in
 * the field can override this. */
- (BOOL)mineKeepsEditingAfterSubmit { return NO; }
- (void)mineSubmit:(NSTextView *)editor {
    NSWindow *window=[self.window retain];
    [self retain];
    BOOL wasVisible=window.visible, sendsOnEnd=self.cell.sendsActionOnEndEditing;
    NSTextMovement previous=_endingMovement;
    _endingMovement=NSReturnTextMovement;
    @try {
        if(!window || ![window makeFirstResponder:nil])return;
        if(!sendsOnEnd)[self sendAction:self.action to:self.target];
        // Return keeps an ordinary field ready for editing. An action may have
        // closed its panel or deliberately moved focus to another control.
        if(self.window==window && [self mineKeepsEditingAfterSubmit] &&
           [window mineCanContinueFieldEditing] && (!wasVisible || window.visible) &&
           window.firstResponder==window)[window makeFirstResponder:self];
    } @finally {
        _endingMovement=previous;
        [window release];[self release];
    }
}
- (void)mineTraverse:(NSTextView *)editor forward:(BOOL)forward {
    NSWindow *window=[self.window retain];
    [self retain];
    BOOL wasVisible=window.visible;
    NSTextMovement previous=_endingMovement;
    _endingMovement=forward ? NSTabTextMovement : NSBacktabTextMovement;
    @try {
        if(!window || ![window makeFirstResponder:nil])return;
        if(self.window==window && [window mineCanContinueFieldEditing] && (!wasVisible || window.visible) && window.firstResponder==window) {
            if(forward)[window selectKeyViewFollowingView:self];
            else [window selectKeyViewPrecedingView:self];
        }
    } @finally {
        _endingMovement=previous;
        [window release];[self release];
    }
}
- (void)selectText:(id)sender {
    if ([self.window makeFirstResponder:self])
        [_editor selectAll:sender];
}
- (BOOL)abortEditing {
    if (!_editor)
        return NO;
    _discard = YES;
    @try {
        return [self.window makeFirstResponder:nil];
    } @finally {
        _discard = NO;
    }
}
- (void)validateEditing {
    if (!_editor || !self.editable)
        return;
    id v = [self mineEditedValue:_editor];
    if (!self.formatter || [self.formatter getObjectValue:&v
                                                forString:_editor.string
                                         errorDescription:NULL])
        self.objectValue = v;
}
- (void)mouseDown:(NSEvent *)e {
    if([self mineHandleIgnoredMultiClick:e])return;
    _forwardsMouseSequence = (!self.editable && !self.selectable) ||
        ![self validateProposedFirstResponder:self forEvent:e];
    if (_forwardsMouseSequence) {
        [super mouseDown:e];
        return;
    }
    if ([self.window makeFirstResponder:self])
        [_editor mouseDown:e];
}
- (void)mouseDragged:(NSEvent *)e {
    if([self mineHandleIgnoredMultiClick:e])return;
    if (_forwardsMouseSequence) [super mouseDragged:e];
    else [_editor mouseDragged:e];
}
- (void)mouseUp:(NSEvent *)e {
    if([self mineHandleIgnoredMultiClick:e])return;
    if (_forwardsMouseSequence) {
        _forwardsMouseSequence = NO;
        [super mouseUp:e];
    } else [_editor mouseUp:e];
}
@end
