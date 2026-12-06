/* SPDX-License-Identifier: MIT */
#import "../Foundation/FoundationPrivate.h"
#import "MineTextEditing.h"
#import "MineTextLineBreaks.h"
#import "MineTextContent.h"
#import <AppKit/AppKit.h>
#include <math.h>
@interface NSObject (MineTextViewCompletionDelegate)
- (NSArray *)textView:(NSTextView *)view completions:(NSArray *)words
  forPartialWordRange:(NSRange)range indexOfSelectedItem:(NSInteger *)index;
@end
NSNotificationName const NSTextDidBeginEditingNotification = @"NSTextDidBeginEditingNotification",
                         NSTextDidChangeNotification = @"NSTextDidChangeNotification",
                         NSTextDidEndEditingNotification = @"NSTextDidEndEditingNotification";
NSNotificationName const NSTextViewDidChangeSelectionNotification = @"NSTextViewDidChangeSelectionNotification";
NSNotificationName const NSTextViewWillSwitchToNSLayoutManagerNotification = @"NSTextViewWillSwitchToNSLayoutManagerNotification";
NSNotificationName const NSTextViewDidSwitchToNSLayoutManagerNotification = @"NSTextViewDidSwitchToNSLayoutManagerNotification";
@interface NSText () {
  @protected
    NSTextStorage *_storage;
    NSRange _selection;
    __weak id _textDelegate;
}
- (NSDictionary *)mineTextAttributes;
- (void)mineSelectionDidChange;
@end
@implementation NSText
- (instancetype)initWithFrame:(NSRect)f {
    if ((self = [super initWithFrame:f])) {
        _storage = [[NSTextStorage alloc] initWithString:@""];
        _font = [[NSFont systemFontOfSize:0] retain];
        _textColor = [NSColor.blackColor retain];
        _backgroundColor = [NSColor.whiteColor retain];
        _editable = _selectable = _richText = _drawsBackground = YES;
        _verticallyResizable = YES;
        _maxSize = NSMakeSize(1e7, 1e7);
    }
    return self;
}
- (BOOL)isFlipped {
    return YES;
}
- (BOOL)acceptsFirstResponder {
    return _editable || _selectable;
}
- (NSDictionary *)mineTextAttributes {
    return @{
        NSFontAttributeName : _font ?: [NSFont systemFontOfSize:0],
        NSForegroundColorAttributeName : _textColor ?: NSColor.blackColor
    };
}
- (NSString *)string {
    return _storage.string;
}
- (void)setString:(NSString *)s {
    [_storage setAttributedString:[[[NSAttributedString alloc]
                                      initWithString:s ?: @""
                                          attributes:[self mineTextAttributes]] autorelease]];
    _selection = NSMakeRange(0, 0);
    [self setNeedsDisplay:YES];
}
- (NSRange)selectedRange {
    return _selection;
}
- (void)setSelectedRange:(NSRange)r {
    mineCheckRange(r, _storage.length);
    if (NSEqualRanges(_selection, r)) return;
    _selection = r;
    [self setNeedsDisplay:YES];
    [self mineSelectionDidChange];
}
- (void)mineSelectionDidChange {}
- (void)selectAll:(id)sender {
    if (_selectable)
        self.selectedRange = NSMakeRange(0, _storage.length);
}
- (void)replaceCharactersInRange:(NSRange)r withString:(NSString *)s {
    [_storage replaceCharactersInRange:r withString:s];
    self.selectedRange = NSMakeRange(r.location + s.length, 0);
}
- (id)delegate {
    return _textDelegate;
}
- (void)setDelegate:(id)v {
    _textDelegate = v;
}
- (void)setFont:(NSFont *)v {
    NSFont *old = _font;
    _font = [v retain];
    [old release];
    if (v)
        [_storage addAttribute:NSFontAttributeName value:v range:NSMakeRange(0, _storage.length)];
    [self setNeedsDisplay:YES];
}
- (void)setTextColor:(NSColor *)v {
    NSColor *old = _textColor;
    _textColor = [v retain];
    [old release];
    if (v)
        [_storage addAttribute:NSForegroundColorAttributeName
                         value:v
                         range:NSMakeRange(0, _storage.length)];
    [self setNeedsDisplay:YES];
}
- (void)dealloc {
    [_storage release];
    [_font release];
    [_textColor release];
    [_backgroundColor release];
    [super dealloc];
}
@end
static NSRange noMark(void) {
    return NSMakeRange(NSNotFound, 0);
}
// A nib's shared text settings are data; drawing still uses the normal text model.
@interface NSTextViewSharedData : NSObject
@property(readonly) NSUInteger flags;
@property(readonly, retain) NSColor *background;
@end
@implementation NSTextViewSharedData
- (instancetype)initWithCoder:(NSCoder *)coder {
    if ((self=[super init])) {
        _flags=[coder decodeIntegerForKey:@"NSFlags"];
        _background=[[coder decodeObjectForKey:@"NSBackgroundColor"] retain];
    }
    return self;
}
- (void)dealloc { [_background release];[super dealloc]; }
@end
@interface MineTextViewLine : NSObject
@property NSRange characters;
@property NSRect rect;
@end
@implementation MineTextViewLine
@end
static BOOL layoutBreak(unichar c) { return mineTextHardBreak(c)||c=='\r'||c==0x85; }
@implementation NSTextView {
    NSUndoManager *_textUndoManager;
    NSTextCheckingTypes _otherCheckingTypes;
    NSLayoutManager *_layoutManager;
    NSTextContainer *_textContainer;
    NSTextContentManager *_textContentManager;
    BOOL _switchingLayoutManager;
    NSDictionary *_linkTextAttributes;
    BOOL _fittingLayout;
    __weak NSTextField *_owner;
    NSRange _marked;
    NSUInteger _anchor;
    BOOL _upstreamAffinity, _selectionInProgress;
    BOOL _applyingLayoutSelection;
    NSRange _selectionBeforeTracking;
    BOOL _dragging;
}
- (instancetype)initWithFrame:(NSRect)f {
    NSTextStorage *storage = [[[NSTextStorage alloc] initWithString:@""] autorelease];
    NSLayoutManager *manager = [[[NSLayoutManager alloc] init] autorelease];
    NSTextContainer *container = [[[NSTextContainer alloc] initWithContainerSize:NSMakeSize(f.size.width,1e7)] autorelease];
    container.widthTracksTextView = YES;
    [storage addLayoutManager:manager];
    [manager addTextContainer:container];
    return [self initWithFrame:f textContainer:container];
}
+ (instancetype)textViewUsingTextLayoutManager:(BOOL)usingTextLayoutManager {
    return [[[self alloc] initUsingTextLayoutManager:usingTextLayoutManager] autorelease];
}
- (instancetype)initUsingTextLayoutManager:(BOOL)usingTextLayoutManager {
    self = [self initWithFrame:NSZeroRect];
    if (!self || !usingTextLayoutManager) return self;
    NSTextContentStorage *content = [[NSTextContentStorage new] autorelease];
    content.textStorage = _storage;
    NSTextLayoutManager *manager = [[NSTextLayoutManager alloc] mineInitWithLayoutManager:_layoutManager];
    [content addTextLayoutManager:manager];
    manager.textContainer = _textContainer;
    content.primaryTextLayoutManager = manager;
    _textContentManager = [content retain];
    [self minePublishTextSelection];
    [manager release];
    return self;
}
- (instancetype)initWithFrame:(NSRect)f textContainer:(NSTextContainer *)container {
    if ((self = [super initWithFrame:f])) {
        _marked = noMark();
        _smartInsertDeleteEnabled = YES;
        _displaysLinkToolTips = YES;
        _textContainerInset = NSZeroSize;
        _linkTextAttributes = [@{ NSForegroundColorAttributeName: NSColor.linkColor,
                                  NSUnderlineStyleAttributeName: @1 } copy];
        [self mineAttachTextContainer:container];
    }
    return self;
}
- (instancetype)initWithCoder:(NSCoder *)coder {
    if ((self=[super initWithCoder:coder])) {
        if ([coder containsValueForKey:@"NSTextContainer"]) {
            NSTextContainer *container=[coder decodeObjectForKey:@"NSTextContainer"];
            NSLayoutManager *manager=container.layoutManager;
            NSTextStorage *storage=manager.textStorage;
            if (container && manager && storage) {
                [container retain];[manager retain];[storage retain];
                _textContainer.textView=nil;
                [_textContainer release];[_layoutManager release];[_storage release];
                _textContainer=container;_layoutManager=manager;_storage=storage;
                _textContainer.textView=self;
            }
        }
        if ([coder containsValueForKey:@"NSTVFlags"]) {
            NSUInteger flags=[coder decodeIntegerForKey:@"NSTVFlags"];
            self.horizontallyResizable=(flags&1)!=0;
            self.verticallyResizable=(flags&2)!=0;
        }
        if ([coder containsValueForKey:@"NSMaxSize"])self.maxSize=[coder decodeSizeForKey:@"NSMaxSize"];
        if ([coder containsValueForKey:@"NSMinize"])self.minSize=[coder decodeSizeForKey:@"NSMinize"];
        else if ([coder containsValueForKey:@"NSMinSize"])self.minSize=[coder decodeSizeForKey:@"NSMinSize"];
        NSTextViewSharedData *shared=[coder decodeObjectForKey:@"NSSharedData"];
        if (shared) {
            self.editable=(shared.flags&2)!=0;self.selectable=(shared.flags&1)!=0;
            self.richText=(shared.flags&4)!=0;self.drawsBackground=(shared.flags&256)!=0;
            if (shared.background)self.backgroundColor=shared.background;
        }
        NSColor *color=[coder decodeObjectForKey:@"NSTextViewTextColor"];
        if (color)self.textColor=color;
        [self mineSyncTextContainer];
    }
    return self;
}
- (NSTextCheckingTypes)enabledTextCheckingTypes {
    return _otherCheckingTypes |
        (self.continuousSpellCheckingEnabled ? NSTextCheckingTypeSpelling : 0) |
        (self.grammarCheckingEnabled ? NSTextCheckingTypeGrammar : 0) |
        (self.automaticLinkDetectionEnabled ? NSTextCheckingTypeLink : 0) |
        (self.automaticQuoteSubstitutionEnabled ? NSTextCheckingTypeQuote : 0) |
        (self.automaticDashSubstitutionEnabled ? NSTextCheckingTypeDash : 0) |
        (self.automaticTextReplacementEnabled ? NSTextCheckingTypeReplacement : 0) |
        (self.automaticSpellingCorrectionEnabled ? NSTextCheckingTypeCorrection : 0);
}
- (void)setEnabledTextCheckingTypes:(NSTextCheckingTypes)types {
    _otherCheckingTypes = types & ~(NSTextCheckingTypes)(NSTextCheckingTypeSpelling | NSTextCheckingTypeGrammar |
        NSTextCheckingTypeLink | NSTextCheckingTypeQuote | NSTextCheckingTypeDash |
        NSTextCheckingTypeReplacement | NSTextCheckingTypeCorrection);
    self.continuousSpellCheckingEnabled = (types & NSTextCheckingTypeSpelling) != 0;
    self.grammarCheckingEnabled = (types & NSTextCheckingTypeGrammar) != 0;
    self.automaticLinkDetectionEnabled = (types & NSTextCheckingTypeLink) != 0;
    self.automaticQuoteSubstitutionEnabled = (types & NSTextCheckingTypeQuote) != 0;
    self.automaticDashSubstitutionEnabled = (types & NSTextCheckingTypeDash) != 0;
    self.automaticTextReplacementEnabled = (types & NSTextCheckingTypeReplacement) != 0;
    self.automaticSpellingCorrectionEnabled = (types & NSTextCheckingTypeCorrection) != 0;
}
- (NSTextLayoutManager *)textLayoutManager { return _textContainer.textLayoutManager; }
- (NSTextContentStorage *)textContentStorage {
    NSTextContentManager *content = self.textLayoutManager.textContentManager;
    return [content isKindOfClass:NSTextContentStorage.class] ? (NSTextContentStorage *)content : nil;
}
- (NSLayoutManager *)layoutManager {
    NSTextLayoutManager *manager = self.textLayoutManager;
    if (manager && !_switchingLayoutManager) {
        [manager retain];
        _switchingLayoutManager = YES;
        @try {
            [NSNotificationCenter.defaultCenter postNotificationName:NSTextViewWillSwitchToNSLayoutManagerNotification object:self];
            [manager mineRelinquishBackingLayoutManager];
            [_textContentManager release];
            _textContentManager = nil;
            [NSNotificationCenter.defaultCenter postNotificationName:NSTextViewDidSwitchToNSLayoutManagerNotification object:self];
        } @finally {
            _switchingLayoutManager = NO;
            [manager release];
        }
    }
    return _layoutManager;
}
- (NSUndoManager *)undoManager {
    if (!_allowsUndo) return nil;
    if (!_textUndoManager) _textUndoManager = [NSUndoManager new];
    return _textUndoManager;
}
- (void)setAllowsUndo:(BOOL)enabled {
    if (!enabled) [_textUndoManager removeAllActions];
    _allowsUndo = enabled;
}
- (void)mineReplaceRange:(NSRange)range withText:(NSAttributedString *)text selection:(NSRange)selection {
    NSUndoManager *manager = self.undoManager;
    if (manager.isUndoRegistrationEnabled) {
        NSAttributedString *before = [_storage attributedSubstringFromRange:range];
        NSRange previousSelection = self.selectedRange;
        NSRange inserted = NSMakeRange(range.location, text.length);
        [manager registerUndoWithTarget:self handler:^(id view) {
            [view mineReplaceRange:inserted withText:before selection:previousSelection];
            [view mineChanged];
        }];
    }
    [_storage replaceCharactersInRange:range withAttributedString:text];
    self.selectedRange = selection;
}
- (NSTextContainer *)textContainer { return _textContainer; }
- (void)mineAttachTextContainer:(NSTextContainer *)container {
    NSTextLayoutManager *modern = container.textLayoutManager;
    NSTextContentManager *content = [modern.textContentManager retain];
    NSLayoutManager *manager = [(modern ? [modern mineBackingLayoutManager] : container.layoutManager) retain];
    NSTextStorage *storage = [manager.textStorage retain];
    [container retain];
    if (_textContainer != container && _textContainer.textView == self) _textContainer.textView = nil;
    [_textContainer release];
    [_layoutManager release];
    [_storage release];
    [_textContentManager release];
    _textContainer = container;
    _layoutManager = manager;
    _storage = storage;
    _textContentManager = content;
    if (container.textView != self) container.textView = self;
    if (NSMaxRange(_selection) > storage.length) _selection = NSMakeRange(storage.length, 0);
    [self mineTextLayoutChanged];
}
- (void)setTextContainer:(NSTextContainer *)container {
    [self mineAttachTextContainer:container];
}
- (void)replaceTextContainer:(NSTextContainer *)container {
    if (!container || container == _textContainer) return;
    NSTextLayoutManager *modern = self.textLayoutManager;
    if (modern) {
        modern.textContainer = container;
        [self mineAttachTextContainer:container];
        return;
    }
    NSUInteger index = [_layoutManager.textContainers indexOfObjectIdenticalTo:_textContainer];
    if (_layoutManager && index != NSNotFound) {
        [_layoutManager removeTextContainerAtIndex:index];
        [_layoutManager insertTextContainer:container atIndex:index];
    }
    [self mineAttachTextContainer:container];
}
- (NSDictionary *)linkTextAttributes { return _linkTextAttributes; }
- (void)setLinkTextAttributes:(NSDictionary *)attributes {
    NSDictionary *copy = [attributes copy];
    [_linkTextAttributes release];
    _linkTextAttributes = copy;
    [self setNeedsDisplay:YES];
}
- (void)mineTextLayoutChanged { self.needsLayout=YES;self.needsDisplay=YES; }
- (BOOL)mineUsesSingleLineFieldEditor {
    return _owner ? _owner.usesSingleLineMode || !_owner.wraps : self.fieldEditor;
}
- (void)mineSyncTextContainer {
    if (!_textContainer || [self mineUsesSingleLineFieldEditor]) return;
    NSSize size=_textContainer.containerSize;
    if (_textContainer.widthTracksTextView)
        size.width=fmax(0,self.bounds.size.width-2*_textContainerInset.width);
    if (_textContainer.heightTracksTextView)
        size.height=fmax(0,self.bounds.size.height-2*_textContainerInset.height);
    if (!NSEqualSizes(size,_textContainer.containerSize))_textContainer.containerSize=size;
}
- (void)setFrameSize:(NSSize)size {
    [super setFrameSize:size];
    if (!_fittingLayout)[self mineSyncTextContainer];
}
- (void)setBounds:(NSRect)rect {
    NSSize previous=self.bounds.size;
    [super setBounds:rect];
    if (!NSEqualSizes(previous,rect.size)) {
        [self mineSyncTextContainer];[self mineTextLayoutChanged];
    }
}
- (NSPoint)textContainerOrigin {
    return NSMakePoint(NSMinX(self.bounds) + _textContainerInset.width,
                       NSMinY(self.bounds) + _textContainerInset.height);
}
- (void)setTextContainerInset:(NSSize)value {
    if (NSEqualSizes(_textContainerInset, value)) return;
    _textContainerInset=value;[self mineSyncTextContainer];[self mineTextLayoutChanged];
}
- (void)setMinSize:(NSSize)value {
    if (!NSEqualSizes(self.minSize,value)) { [super setMinSize:value]; [self mineTextLayoutChanged]; }
}
- (void)setMaxSize:(NSSize)value {
    if (!NSEqualSizes(self.maxSize,value)) { [super setMaxSize:value]; [self mineTextLayoutChanged]; }
}
- (void)setHorizontallyResizable:(BOOL)value {
    if (self.horizontallyResizable != value) { [super setHorizontallyResizable:value]; [self mineTextLayoutChanged]; }
}
- (void)setVerticallyResizable:(BOOL)value {
    if (self.verticallyResizable != value) { [super setVerticallyResizable:value]; [self mineTextLayoutChanged]; }
}
- (NSArray *)mineVisualLines {
    [self mineSyncTextContainer];
    NSMutableArray *lines=[NSMutableArray array];
    NSRange glyphs=[_layoutManager glyphRangeForTextContainer:_textContainer];
    if (glyphs.location==NSNotFound)return lines;
    for (NSUInteger glyph=glyphs.location;glyph<NSMaxRange(glyphs);) {
        NSRange fragment;
        NSRect rect=[_layoutManager lineFragmentRectForGlyphAtIndex:glyph effectiveRange:&fragment];
        NSRange characters=[_layoutManager characterRangeForGlyphRange:fragment actualGlyphRange:NULL];
        while (characters.length && layoutBreak([self.string characterAtIndex:NSMaxRange(characters)-1]))characters.length--;
        MineTextViewLine *line=[[[MineTextViewLine alloc]init]autorelease];line.rect=rect;line.characters=characters;[lines addObject:line];
        glyph=NSMaxRange(fragment);
    }
    if (!self.string.length || layoutBreak([self.string characterAtIndex:self.string.length-1])) {
        MineTextViewLine *line=[[[MineTextViewLine alloc]init]autorelease];
        line.characters=NSMakeRange(self.string.length,0);
        line.rect=NSMakeRect(0,lines.count?NSMaxY(((MineTextViewLine *)lines.lastObject).rect):0,_textContainer.containerSize.width,[self mineLineHeight]);
        [lines addObject:line];
    }
    return lines;
}
- (void)sizeToFit {
    if (_fittingLayout || self.fieldEditor || _owner ||
        (!self.verticallyResizable && !self.horizontallyResizable)) return;
    _fittingLayout=YES;
    @try {
        NSArray *lines=[self mineVisualLines];
        NSSize size=self.frame.size;
        if (self.verticallyResizable) {
            CGFloat height=lines.count?NSMaxY(((MineTextViewLine *)lines.lastObject).rect):0;
            height=ceil(height+2*_textContainerInset.height);
            if(height>self.maxSize.height)height=self.maxSize.height;
            if(height<self.minSize.height)height=self.minSize.height;
            size.height=height;
        }
        if (self.horizontallyResizable) {
            CGFloat width=0;
            for (MineTextViewLine *line in lines) {
                CGFloat measured=[[self mineDisplayedRange:line.characters]size].width;
                if(measured>width)width=measured;
            }
            width=ceil(width+2*(_textContainerInset.width+_textContainer.lineFragmentPadding));
            if(width>self.maxSize.width)width=self.maxSize.width;
            if(width<self.minSize.width)width=self.minSize.width;
            size.width=width;
        }
        if (!NSEqualSizes(size,self.frame.size))[super setFrame:(NSRect){self.frame.origin,size}];
    } @finally { _fittingLayout=NO; }
}
- (void)layout { [super layout];[self sizeToFit]; }
- (CGFloat)mineStartXForVisualLine:(MineTextViewLine *)line {
    CGFloat padding=_textContainer.lineFragmentPadding;
    CGFloat x=self.textContainerOrigin.x+line.rect.origin.x+padding;
    if (self.alignment==NSTextAlignmentCenter || self.alignment==NSTextAlignmentRight) {
        CGFloat extra=_textContainer.containerSize.width-2*padding-[[self mineDisplayedRange:line.characters]size].width;
        if (extra>0)x+=self.alignment==NSTextAlignmentCenter?extra/2:extra;
    }
    return x;
}
- (NSTextField *)mineFieldOwner { return _owner; }
- (void)mineSetFieldOwner:(NSTextField *)field {
    _owner = field;
    _marked = noMark();
    if (field && ![self mineUsesSingleLineFieldEditor]) {
        _textContainer.lineFragmentPadding = 0;
        [self mineSyncTextContainer];
    }
}
- (NSTextStorage *)textStorage {
    return _storage;
}
- (NSAttributedString *)attributedString {
    return self.textStorage;
}
- (NSSize)sizeThatFits:(NSSize)limit {
    NSSize inset = _textContainerInset;
    inset.width += _textContainer.lineFragmentPadding;
    NSSize space = NSMakeSize(limit.width > 0 ? fmax(1, limit.width - 2 * inset.width) : 1e7,
                             limit.height > 0 ? fmax(1, limit.height - 2 * inset.height) : 1e7);
    NSStringDrawingOptions options = NSStringDrawingUsesFontLeading;
    NSLineBreakMode mode = _textContainer.lineBreakMode;
    if (mode == NSLineBreakByWordWrapping || mode == NSLineBreakByCharWrapping) options |= NSStringDrawingUsesLineFragmentOrigin;
    NSRect bounds = [self.attributedString boundingRectWithSize:space options:options];
    NSSize size = NSMakeSize(ceil(bounds.size.width + 2 * inset.width), ceil(bounds.size.height + 2 * inset.height));
    if (limit.width > 0) size.width = fmin(limit.width, size.width);
    if (limit.height > 0) size.height = fmin(limit.height, size.height);
    return size;
}
- (void)setString:(NSString *)s {
    NSRange oldSelection = _selection;
    [_textUndoManager removeAllActions];
    [super setString:s];
    _marked = noMark();
    _anchor = 0;
    _selectionInProgress = _upstreamAffinity = NO;
    if (oldSelection.location || oldSelection.length) [self mineSelectionDidChange];
}
- (void)setSelectedRange:(NSRange)r {
    [self setSelectedRange:r affinity:NSSelectionAffinityDownstream stillSelecting:NO];
}
- (NSArray<NSValue *> *)selectedRanges {
    NSTextContentStorage *storage = self.textContentStorage;
    if (!storage) return @[[NSValue valueWithRange:self.selectedRange]];
    NSMutableArray *ranges = [NSMutableArray array];
    for (NSTextSelection *selection in self.textLayoutManager.textSelections)
        for (NSTextRange *range in selection.textRanges) {
            NSRange characters = [storage mineCharacterRangeForTextRange:range];
            if (characters.location != NSNotFound) [ranges addObject:[NSValue valueWithRange:characters]];
        }
    if (ranges.count) return [[ranges copy] autorelease];
    return @[[NSValue valueWithRange:self.selectedRange]];
}
- (NSSelectionAffinity)selectionAffinity {
    return _upstreamAffinity ? NSSelectionAffinityUpstream : NSSelectionAffinityDownstream;
}
- (void)setSelectedRange:(NSRange)r affinity:(NSSelectionAffinity)affinity stillSelecting:(BOOL)tracking {
    mineCheckRange(r, _storage.length);
    if (!_selectionInProgress) _selectionBeforeTracking = _selection;
    _selectionInProgress = tracking;
    BOOL changed = !NSEqualRanges(_selectionBeforeTracking, r);
    BOOL sameRange = NSEqualRanges(_selection, r);
    BOOL upstream = affinity == NSSelectionAffinityUpstream;
    if (_upstreamAffinity != upstream) [self setNeedsDisplay:YES];
    _upstreamAffinity = upstream;
    _anchor = r.location;
    if (!sameRange) {
        _selection = r;
        [self setNeedsDisplay:YES];
    }
    if (!tracking && changed) [self mineSelectionDidChange];
    else [self minePublishTextSelection];
}
- (void)mineSelectionDidChange {
    [self minePublishTextSelection];
    [NSNotificationCenter.defaultCenter postNotificationName:NSTextViewDidChangeSelectionNotification object:self];
}
- (void)minePublishTextSelection {
    if (_applyingLayoutSelection) return;
    NSTextContentStorage *storage = self.textContentStorage;
    NSTextLayoutManager *manager = self.textLayoutManager;
    if (!storage || !manager) return;
    NSTextRange *range = [storage mineTextRangeForCharacterRange:_selection];
    NSTextSelectionAffinity affinity = _upstreamAffinity ? NSTextSelectionAffinityUpstream : NSTextSelectionAffinityDownstream;
    NSTextSelection *current = manager.textSelections.firstObject;
    if (current.affinity == affinity && [current.textRanges.firstObject isEqualToTextRange:range]) return;
    manager.textSelections = @[[[[NSTextSelection alloc] initWithRange:range affinity:affinity
        granularity:NSTextSelectionGranularityCharacter] autorelease]];
}
- (void)mineApplyPrimaryTextSelection:(NSTextSelection *)selection {
    NSTextContentStorage *storage = self.textContentStorage;
    if (!storage || !selection) return;
    NSRange range = [storage mineCharacterRangeForTextRange:selection.textRanges.firstObject];
    if (range.location == NSNotFound || NSMaxRange(range) > _storage.length) return;
    NSSelectionAffinity affinity = (NSSelectionAffinity)selection.affinity;
    if (NSEqualRanges(range, _selection) && affinity == self.selectionAffinity) return;
    _applyingLayoutSelection = YES;
    @try {
        [self setSelectedRange:range affinity:affinity stillSelecting:selection.transient];
    } @finally {
        _applyingLayoutSelection = NO;
    }
}
- (BOOL)becomeFirstResponder {
    if (!self.acceptsFirstResponder)
        return NO;
    [NSNotificationCenter.defaultCenter postNotificationName:NSTextDidBeginEditingNotification
                                                      object:self];
    return YES;
}
- (BOOL)resignFirstResponder {
    if (_owner && ![_owner mineEndEditing:self])
        return NO;
    [self unmarkText];
    [NSNotificationCenter.defaultCenter postNotificationName:NSTextDidEndEditingNotification
                                                      object:self];
    return YES;
}
- (NSRange)markedRange {
    return _marked;
}
- (BOOL)hasMarkedText {
    return _marked.location != NSNotFound && _marked.length != 0;
}
- (void)unmarkText {
    _marked = noMark();
    [self setNeedsDisplay:YES];
}
- (NSArray *)validAttributesForMarkedText {
    return @[NSFontAttributeName, NSForegroundColorAttributeName, NSBackgroundColorAttributeName,
             NSUnderlineStyleAttributeName];
}
- (NSAttributedString *)attributedSubstringForProposedRange:(NSRange)r actualRange:(NSRange *)out {
    if (r.location > _storage.length) {
        if (out)
            *out = noMark();
        return nil;
    }
    if (r.length > _storage.length - r.location)
        r.length = _storage.length - r.location;
    if (out)
        *out = r;
    return [_storage attributedSubstringFromRange:r];
}
- (NSRange)mineReplacement:(NSRange)r {
    if (r.location == NSNotFound)
        r = self.hasMarkedText ? _marked : _selection;
    mineCheckRange(r, _storage.length);
    return r;
}
- (NSAttributedString *)mineInsertion:(id)input {
    if ([input isKindOfClass:NSAttributedString.class] && self.richText)
        return input;
    NSString *s = [input isKindOfClass:NSAttributedString.class] ? [input string] : input;
    if (![s isKindOfClass:NSString.class])
        mineRaise(NSInvalidArgumentException, @"Text insertion requires a string");
    NSDictionary *attributes = _typingAttributes ?: [self mineTextAttributes];
    if (_defaultParagraphStyle && !attributes[NSParagraphStyleAttributeName]) {
        NSMutableDictionary *defaults = [[attributes mutableCopy] autorelease];
        defaults[NSParagraphStyleAttributeName] = _defaultParagraphStyle;
        attributes = defaults;
    }
    return [[[NSAttributedString alloc] initWithString:s attributes:attributes] autorelease];
}
- (void)mineCorrectWordBeforeDelimiter:(NSString *)insert replacement:(NSRange *)range {
    if (!self.automaticSpellingCorrectionEnabled || self.hasMarkedText || range->length ||
        insert.length != 1 || range->location < 2 ||
        ![NSCharacterSet.whitespaceAndNewlineCharacterSet characterIsMember:[insert characterAtIndex:0]]) return;
    NSString *text = _storage.string;
    NSUInteger end = range->location, start = end;
    while (start && [NSCharacterSet.letterCharacterSet characterIsMember:[text characterAtIndex:start-1]]) --start;
    if (end-start < 2 || end-start > 64) return;
    NSDictionary *replacements = [NSUserDefaults.standardUserDefaults dictionaryForKey:@"NSAutomaticSpellingCorrections"];
    NSString *word = [text substringWithRange:NSMakeRange(start,end-start)];
    NSString *replacement = replacements[word];
    if (![replacement isKindOfClass:NSString.class] || [replacement isEqual:word]) return;
    [_storage replaceCharactersInRange:NSMakeRange(start,end-start) withString:replacement];
    range->location = start + replacement.length;
}
- (void)mineChanged {
    [self didChangeText];
}
- (void)didChangeText {
    [self setNeedsDisplay:YES];
    [_owner mineModified:self];
    [NSNotificationCenter.defaultCenter postNotificationName:NSTextDidChangeNotification
                                                      object:self];
}
- (BOOL)shouldChangeTextInRange:(NSRange)range replacementString:(NSString *)string {
    if (!self.isEditable) return NO;
    id<NSTextViewDelegate> delegate = self.delegate;
    if (![delegate respondsToSelector:@selector(textView:shouldChangeTextInRange:replacementString:)])
        return YES;
    return [delegate textView:self shouldChangeTextInRange:range replacementString:string];
}
- (NSRange)rangeForUserCompletion {
    if (_selection.length || self.hasMarkedText || !self.editable || [self isKindOfClass:MineSecureFieldEditor.class])
        return noMark();
    NSString *text=self.string;
    NSUInteger cursor=_selection.location, start=cursor;
    NSCharacterSet *word=NSCharacterSet.alphanumericCharacterSet;
    while (start) {
        NSRange composed=[text rangeOfComposedCharacterSequenceAtIndex:start-1];
        unichar ch=[text characterAtIndex:composed.location];
        if (ch!='_' && ![word characterIsMember:ch]) break;
        start=composed.location;
    }
    return cursor==start ? noMark() : NSMakeRange(start,cursor-start);
}
- (NSArray *)completionsForPartialWordRange:(NSRange)range indexOfSelectedItem:(NSInteger *)index {
    NSString *text=self.string;
    if (range.location==NSNotFound || range.location>text.length || range.length>text.length-range.location) return nil;
    if (index) *index=0;
    NSMutableArray *words=[NSMutableArray array];
    NSString *prefix=[text substringWithRange:range];
    NSCharacterSet *word=NSCharacterSet.alphanumericCharacterSet;
    for (NSUInteger i=0; i<text.length;) {
        NSUInteger start=i;
        while (i<text.length && ([word characterIsMember:[text characterAtIndex:i]] || [text characterAtIndex:i]=='_')) ++i;
        if (i-start>prefix.length) {
            NSString *candidate=[text substringWithRange:NSMakeRange(start,i-start)];
            if ([candidate hasPrefix:prefix] && ![words containsObject:candidate]) [words addObject:candidate];
        }
        if (start==i) ++i;
    }
    id fieldDelegate=_owner.delegate;
    if ([fieldDelegate respondsToSelector:@selector(control:textView:completions:forPartialWordRange:indexOfSelectedItem:)])
        return [fieldDelegate control:_owner textView:self completions:words forPartialWordRange:range indexOfSelectedItem:index];
    if ([self.delegate respondsToSelector:@selector(textView:completions:forPartialWordRange:indexOfSelectedItem:)])
        return [self.delegate textView:self completions:words forPartialWordRange:range indexOfSelectedItem:index];
    return words;
}
- (void)complete:(id)sender {
    NSRange range=self.rangeForUserCompletion;
    if (range.location==NSNotFound) return;
    NSInteger index=0;
    NSArray *words=[self completionsForPartialWordRange:range indexOfSelectedItem:&index];
    if (index<0 || (NSUInteger)index>=words.count) return;
    NSString *candidate=words[index], *text=self.string;
    if (NSMaxRange(range)>text.length || ![candidate isKindOfClass:NSString.class]) return;
    NSString *prefix=[text substringWithRange:range];
    if (candidate.length<=prefix.length || ![candidate hasPrefix:prefix]) return;
    NSString *suffix=[candidate substringFromIndex:prefix.length];
    NSRange insertion=NSMakeRange(NSMaxRange(range),0);
    if (![self shouldChangeTextInRange:insertion replacementString:suffix]) return;
    [_storage replaceCharactersInRange:insertion withAttributedString:[self mineInsertion:suffix]];
    self.selectedRange=NSMakeRange(insertion.location,suffix.length);
    [self mineChanged];
}
- (void)insertText:(id)input {
    return [self insertText:input replacementRange:noMark()];
}
- (void)insertText:(id)input replacementRange:(NSRange)r {
    if (!self.editable)
        return;
    r = [self mineReplacement:r];
    NSAttributedString *insert = [self mineInsertion:input];
    if (![self shouldChangeTextInRange:r replacementString:insert.string]) return;
    [self mineCorrectWordBeforeDelimiter:insert.string replacement:&r];
    [self mineReplaceRange:r withText:insert selection:NSMakeRange(r.location + insert.length, 0)];
    _marked = noMark();
    [self mineChanged];
    if (_automaticTextCompletionEnabled && insert.length) [self complete:self];
}
- (void)setMarkedText:(id)input selectedRange:(NSRange)sel replacementRange:(NSRange)r {
    if (!self.editable)
        return;
    r = [self mineReplacement:r];
    NSAttributedString *insert = [self mineInsertion:input];
    mineCheckRange(sel, insert.length);
    if (![self shouldChangeTextInRange:r replacementString:insert.string]) return;
    [_storage replaceCharactersInRange:r withAttributedString:insert];
    _marked = NSMakeRange(r.location, insert.length);
    self.selectedRange = NSMakeRange(r.location + sel.location, sel.length);
    [self mineChanged];
}
- (void)deleteBackward:(id)s {
    if (!self.editable)
        return;
    NSRange r = _selection;
    if (!r.length) {
        if (!r.location)
            return;
        r = [self.string rangeOfComposedCharacterSequenceAtIndex:r.location - 1];
    }
    [self insertText:@"" replacementRange:r];
}
- (void)deleteForward:(id)s {
    if (!self.editable)
        return;
    NSRange r = _selection;
    if (!r.length) {
        if (r.location >= _storage.length)
            return;
        r = [self.string rangeOfComposedCharacterSequenceAtIndex:r.location];
    }
    [self insertText:@"" replacementRange:r];
}
- (void)mineMove:(BOOL)right extend:(BOOL)extend {
    if (!self.selectable)
        return;
    NSUInteger cursor = NSMaxRange(_selection);
    if (_selection.length && _anchor == cursor)
        cursor = _selection.location;
    if (!extend && _selection.length)
        cursor = right ? NSMaxRange(_selection) : _selection.location;
    else if (right && cursor < _storage.length)
        cursor = NSMaxRange([self.string rangeOfComposedCharacterSequenceAtIndex:cursor]);
    else if (!right && cursor > 0)
        cursor = [self.string rangeOfComposedCharacterSequenceAtIndex:cursor - 1].location;
    if (extend) {
        NSUInteger start = cursor < _anchor ? cursor : _anchor;
        [super setSelectedRange:NSMakeRange(start, (cursor > _anchor ? cursor : _anchor) - start)];
    } else
        self.selectedRange = NSMakeRange(cursor, 0);
}
- (void)moveLeft:(id)s {
    [self mineMove:NO extend:NO];
}
- (void)moveRight:(id)s {
    [self mineMove:YES extend:NO];
}
- (void)moveToBeginningOfDocument:(id)s {
    self.selectedRange = NSMakeRange(0, 0);
}
- (void)moveToEndOfDocument:(id)s {
    self.selectedRange = NSMakeRange(_storage.length, 0);
}
- (void)mineMoveToLineEdge:(BOOL)end {
    if (!self.selectable) return;
    const NSUInteger cursor = self.selectedRange.location;
    NSUInteger first = cursor, last = cursor;
    if ([self mineUsesSingleLineFieldEditor]) {
        [self.string getLineStart:&first end:NULL contentsEnd:&last forRange:NSMakeRange(cursor, 0)];
    } else {
        for (MineTextViewLine *line in [self mineVisualLines]) {
            if (line.characters.location > cursor) break;
            first = line.characters.location;
            last = NSMaxRange(line.characters);
        }
    }
    const NSRange destination = NSMakeRange(end ? last : first, 0);
    if (!NSEqualRanges(self.selectedRange, destination)) self.selectedRange = destination;
}
- (void)moveToBeginningOfLine:(id)sender {
    [self mineMoveToLineEdge:NO];
}
- (void)moveToEndOfLine:(id)sender {
    [self mineMoveToLineEdge:YES];
}
- (void)insertNewline:(id)s {
    if (_owner && [self mineUsesSingleLineFieldEditor])
        [_owner mineSubmit:self];
    else
        [self insertText:@"\n"];
}
- (void)insertTab:(id)s {
    if (_owner)
        [_owner mineTraverse:self forward:YES];
    else
        [self insertText:@"\t"];
}
- (void)insertBacktab:(id)s {
    if (_owner)
        [_owner mineTraverse:self forward:NO];
    else
        [self insertText:@"\t"];
}
- (void)copy:(id)sender {
    if (!self.selectable || !_selection.length || [self isKindOfClass:MineSecureFieldEditor.class])
        return;
    NSString *text = [self.string substringWithRange:_selection];
    NSPasteboard *board = NSPasteboard.generalPasteboard;
    [board clearContents];
    [board setString:text forType:NSPasteboardTypeString];
}
- (void)cut:(id)sender {
    if (!self.editable || !self.selectable || !_selection.length ||
        [self isKindOfClass:MineSecureFieldEditor.class])
        return;
    NSRange selected = _selection;
    [self copy:sender];
    [self insertText:@"" replacementRange:selected];
}
- (void)paste:(id)sender {
    if (!self.editable)
        return;
    NSString *text = [NSPasteboard.generalPasteboard stringForType:NSPasteboardTypeString];
    if (text)
        [self insertText:text];
}
- (BOOL)mineHandleTextKeyEquivalent:(NSEvent *)event {
    if (event.type != NSEventTypeKeyDown ||
        (event.modifierFlags & (NSEventModifierFlagCommand | NSEventModifierFlagControl |
                               NSEventModifierFlagOption)) != NSEventModifierFlagCommand)
        return NO;
    NSString *key = event.charactersIgnoringModifiers.lowercaseString;
    if ([key isEqual:@"a"]) [self selectAll:self];
    else if ([key isEqual:@"c"]) [self copy:self];
    else if ([key isEqual:@"x"]) [self cut:self];
    else if ([key isEqual:@"v"]) [self paste:self];
    else return NO;
    return YES;
}
- (BOOL)performKeyEquivalent:(NSEvent *)event {
    // Only the active editor owns editing shortcuts. Other visible text views
    // must let the responder's command or the application's menu handle them.
    if (self.window.firstResponder == self && !self.isHiddenOrHasHiddenAncestor &&
        [self mineHandleTextKeyEquivalent:event])
        return YES;
    return [super performKeyEquivalent:event];
}
- (void)keyDown:(NSEvent *)e {
    if (_owner && [_owner mineHandleEditingEvent:e])
        return;
    if ([self mineHandleTextKeyEquivalent:e])
        return;
    NSString *s = e.characters;
    switch (e.keyCode) {
    case 51:
        [self deleteBackward:self];
        return;
    case 117:
        [self deleteForward:self];
        return;
    case 123:
    case 124:
        [self mineMove:e.keyCode == 124 extend:(e.modifierFlags & NSEventModifierFlagShift) != 0];
        return;
    case 115:
        [self moveToBeginningOfDocument:self];
        return;
    case 119:
        [self moveToEndOfDocument:self];
        return;
    case 36:
    case 76:
        [self insertNewline:self];
        return;
    case 48:
        if(e.modifierFlags & NSEventModifierFlagShift)[self insertBacktab:self];
        else [self insertTab:self];
        return;
    }
    if (s.length && !(e.modifierFlags & (NSEventModifierFlagCommand | NSEventModifierFlagControl)))
        [self insertText:s];
    else
        [super keyDown:e];
}
- (NSAttributedString *)mineDisplayedRange:(NSRange)range {
    NSAttributedString *source = [self.textLayoutManager mineTextForLayout:_storage] ?: _storage;
    return [source attributedSubstringFromRange:range];
}
- (void)mineDrawTextRange:(NSRange)range atPoint:(NSPoint)point {
    NSAttributedString *text = [self mineDisplayedRange:range];
    if (self.textLayoutManager || !_linkTextAttributes.count || !text.length) {
        [text drawAtPoint:point];
        return;
    }
    NSMutableAttributedString *drawing = nil;
    for (NSUInteger index = 0; index < text.length;) {
        NSRange linkRange;
        id link = [text attribute:NSLinkAttributeName atIndex:index effectiveRange:&linkRange];
        if (link) {
            if (!drawing) drawing = [text mutableCopy];
            // Draw link decoration without changing the text storage or the
            // metrics already computed by the layout manager.
            for (NSString *key in @[NSForegroundColorAttributeName, NSUnderlineStyleAttributeName,
                                    @"NSUnderlineColor", NSStrikethroughStyleAttributeName,
                                    NSStrikethroughColorAttributeName, NSShadowAttributeName]) {
                id value = _linkTextAttributes[key];
                if (value) [drawing addAttribute:key value:value range:linkRange];
            }
        }
        index = NSMaxRange(linkRange);
    }
    [(drawing ?: text) drawAtPoint:point];
    [drawing release];
}
- (NSRange)mineNewlineInRange:(NSRange)range {
    return mineTextHardBreakInRange(self.string,range);
}
- (CGFloat)mineLineHeight {
    return [@"M" sizeWithAttributes:[self mineTextAttributes]].height;
}
- (CGFloat)mineStartX:(NSRange)r {
    CGFloat x = self.textContainerOrigin.x;
    if (self.alignment == NSTextAlignmentCenter || self.alignment == NSTextAlignmentRight) {
        CGFloat width = [[self mineDisplayedRange:r] size].width;
        CGFloat extra = self.bounds.size.width - 2 * _textContainerInset.width - width;
        if (extra > 0)
            x += self.alignment == NSTextAlignmentCenter ? extra / 2 : extra;
    }
    return x;
}
- (NSUInteger)mineLegacyIndexAtPoint:(NSPoint)p {
    NSString *s = self.string;
    CGFloat lineHeight = [self mineLineHeight];
    if (lineHeight <= 0)
        return 0;
    CGFloat row = (p.y - self.textContainerOrigin.y) / lineHeight;
    NSInteger line = row > 0 ? (NSInteger)row : 0;
    NSUInteger start = 0, stop = s.length;
    for (NSInteger i = 0; i <= line; i++) {
        NSRange nl = [self mineNewlineInRange:NSMakeRange(start, s.length-start)];
        stop = nl.location == NSNotFound ? s.length : nl.location;
        if (i == line)
            break;
        if (stop == s.length)
            return s.length;
        start = stop + 1;
    }
    NSRange r = NSMakeRange(start, stop - start);
    CGFloat x = [self mineStartX:r];
    for (NSUInteger i = start; i < stop;) {
        NSRange glyph = [s rangeOfComposedCharacterSequenceAtIndex:i];
        CGFloat next =
            [[self mineDisplayedRange:NSMakeRange(start, NSMaxRange(glyph) - start)]
                size]
                .width +
            [self mineStartX:r];
        if (p.x < (x + next) / 2)
            return i;
        x = next;
        i = NSMaxRange(glyph);
    }
    return stop;
}
- (NSString *)mineToolTipAtWindowPoint:(NSPoint)point {
    NSString *tip = [super mineToolTipAtWindowPoint:point];
    if (tip.length || !_storage.length) return tip;
    NSUInteger i = [self mineIndexAtPoint:[self convertPoint:point fromView:nil]];
    if (i >= _storage.length) return nil;
    id explicitTip = [_storage attribute:NSToolTipAttributeName atIndex:i effectiveRange:NULL];
    if ([explicitTip isKindOfClass:NSString.class]) return explicitTip;
    id link = _displaysLinkToolTips ? [_storage attribute:NSLinkAttributeName atIndex:i effectiveRange:NULL] : nil;
    return [link isKindOfClass:NSURL.class] ? [link absoluteString] :
        ([link isKindOfClass:NSString.class] ? link : nil);
}
- (NSUInteger)characterIndexForInsertionAtPoint:(NSPoint)p {
    return [self mineIndexAtPoint:p];
}
- (NSUInteger)characterIndexForPoint:(NSPoint)point {
    NSWindow *window = self.window;
    if (!window) return NSNotFound;
    NSPoint local = [self convertPoint:[window convertPointFromScreen:point] fromView:nil];
    return [self characterIndexForInsertionAtPoint:local];
}
- (NSRect)firstRectForCharacterRange:(NSRange)range actualRange:(NSRangePointer)actualRange {
    if (actualRange) *actualRange = noMark();
    NSWindow *window = self.window;
    if (!window || range.location > _storage.length) return NSZeroRect;

    NSRange line = NSMakeRange(range.location, 0);
    NSPoint origin = self.textContainerOrigin;
    CGFloat lineHeight = [self mineLineHeight];
    if ([self mineUsesSingleLineFieldEditor]) {
        NSString *text = self.string;
        NSUInteger start = 0, end = 0;
        [text getLineStart:&start end:NULL contentsEnd:&end forRange:NSMakeRange(range.location, 0)];
        line = NSMakeRange(start, end - start);
        // Mirror the field editor's explicit line positions.
        for (NSUInteger cursor = 0; cursor < start;) {
            NSUInteger next = NSMaxRange([text lineRangeForRange:NSMakeRange(cursor, 0)]);
            if (next <= cursor) break;
            cursor = next;
            origin.y += lineHeight;
        }
        origin.x = [self mineStartX:line];
    } else {
        NSArray<MineTextViewLine *> *lines = [self mineVisualLines];
        MineTextViewLine *visual = nil;
        for (MineTextViewLine *candidate in lines) {
            if (candidate.characters.location > range.location) break;
            visual = candidate;
            if (range.location < NSMaxRange(candidate.characters) ||
                (_upstreamAffinity && !range.length && range.location == NSMaxRange(candidate.characters)))
                break;
        }
        if (visual) {
            line = visual.characters;
            origin.x = [self mineStartXForVisualLine:visual];
            origin.y += visual.rect.origin.y;
            lineHeight = visual.rect.size.height;
        }
    }
    NSUInteger end = NSMaxRange(line);
    NSUInteger location = range.location < end ? range.location : end;
    NSUInteger available = end - location;
    NSUInteger length = range.length < available ? range.length : available;
    NSUInteger prefix = location - line.location;
    CGFloat left = [[self mineDisplayedRange:NSMakeRange(line.location, prefix)] size].width;
    CGFloat right = [[self mineDisplayedRange:NSMakeRange(line.location, prefix + length)] size].width;
    NSRect rect = NSMakeRect(origin.x + left, origin.y, fmax(0, right - left), lineHeight);
    if (actualRange) *actualRange = NSMakeRange(range.location, length);
    return [window convertRectToScreen:[self convertRect:rect toView:nil]];
}
- (NSUInteger)mineIndexAtPoint:(NSPoint)p {
    if ([self mineUsesSingleLineFieldEditor]) return [self mineLegacyIndexAtPoint:p];
    NSArray *lines=[self mineVisualLines];
    MineTextViewLine *line=nil;
    CGFloat y=p.y-self.textContainerOrigin.y;
    for (MineTextViewLine *candidate in lines) {
        line=candidate;
        if (y<NSMaxY(candidate.rect))break;
    }
    if (!line || y>=NSMaxY(line.rect))return self.string.length;
    NSRange range=line.characters;CGFloat start=[self mineStartXForVisualLine:line],x=start;
    for (NSUInteger i=range.location;i<NSMaxRange(range);) {
        NSRange composed=[self.string rangeOfComposedCharacterSequenceAtIndex:i];
        NSUInteger end=NSMaxRange(composed);if(end>NSMaxRange(range))end=NSMaxRange(range);
        CGFloat next=start+[[self mineDisplayedRange:NSMakeRange(range.location,end-range.location)]size].width;
        if(p.x<(x+next)/2)return i;
        x=next;i=end;
    }
    return NSMaxRange(range);
}
- (void)mouseDown:(NSEvent *)e {
    if (!self.selectable)
        return;
    [self.window makeFirstResponder:self];
    NSUInteger i = [self mineIndexAtPoint:[self convertPoint:e.locationInWindow fromView:nil]];
    self.selectedRange = NSMakeRange(i, 0);
    _dragging = YES;
}
- (void)mouseDragged:(NSEvent *)e {
    if (!_dragging)
        return;
    NSUInteger i = [self mineIndexAtPoint:[self convertPoint:e.locationInWindow fromView:nil]],
               lo = i < _anchor ? i : _anchor;
    [super setSelectedRange:NSMakeRange(lo, (i > _anchor ? i : _anchor) - lo)];
}
- (void)mouseUp:(NSEvent *)e {
    _dragging = NO;
}
- (void)mineDrawLegacyInRect:(NSRect)r {
    if (self.drawsBackground && self.backgroundColor && self.backgroundColor.alphaComponent > 0) {
        [self.backgroundColor setFill];
        if (self.backgroundColor.alphaComponent >= 1) NSRectFill(self.bounds);
        else NSRectFillUsingOperation(self.bounds, NSCompositeSourceOver);
    }
    NSString *s = self.string;
    NSUInteger start = 0;
    CGFloat y = self.textContainerOrigin.y,
            lineHeight = [self mineLineHeight];
    for (;;) {
        NSRange newline = [self mineNewlineInRange:NSMakeRange(start, s.length-start)];
        NSUInteger end = newline.location == NSNotFound ? s.length : newline.location;
        NSRange line = NSMakeRange(start, end - start);
        CGFloat x = [self mineStartX:line];
        NSRange selected = NSIntersectionRange(line, _selection);
        if (selected.length) {
            CGFloat left =
                [[self mineDisplayedRange:NSMakeRange(start, selected.location -
                                                                               start)] size]
                    .width;
            CGFloat width = [[self mineDisplayedRange:selected] size].width;
            [[NSColor colorWithSRGBRed:.62 green:.79 blue:1 alpha:1] setFill];
            NSRectFill(NSMakeRect(x + left, y, width, lineHeight));
        }
        [self mineDrawTextRange:line atPoint:NSMakePoint(x, y)];
        if (self.window.firstResponder == self && !_selection.length &&
            _selection.location >= start && _selection.location <= end) {
            CGFloat off =
                [[self mineDisplayedRange:NSMakeRange(start, _selection.location -
                                                                               start)] size]
                    .width;
            [self.textColor setFill];
            NSRectFill(NSMakeRect(x + off, y, 1, lineHeight));
        }
        if (newline.location == NSNotFound)
            break;
        start = end + 1;
        y += lineHeight;
    }
}
- (void)drawRect:(NSRect)r {
    if ([self mineUsesSingleLineFieldEditor]) { [self mineDrawLegacyInRect:r]; return; }
    if (self.drawsBackground && self.backgroundColor && self.backgroundColor.alphaComponent > 0) {
        [self.backgroundColor setFill];
        if (self.backgroundColor.alphaComponent >= 1) NSRectFill(self.bounds);
        else NSRectFillUsingOperation(self.bounds, NSCompositeSourceOver);
    }
    NSArray *lines=[self mineVisualLines];
    for (NSUInteger i=0;i<lines.count;i++) {
        MineTextViewLine *line=lines[i];NSRange range=line.characters;
        CGFloat y=self.textContainerOrigin.y+line.rect.origin.y;
        CGFloat x=[self mineStartXForVisualLine:line];
        NSRect rect=NSMakeRect(self.bounds.origin.x,y,self.bounds.size.width,line.rect.size.height);
        if (NSIsEmptyRect(NSIntersectionRect(rect,r)))continue;
        NSRange selected=NSIntersectionRange(range,_selection);
        if (selected.length) {
            CGFloat left=[[self mineDisplayedRange:NSMakeRange(range.location,selected.location-range.location)]size].width;
            CGFloat width=[[self mineDisplayedRange:selected]size].width;
            [[NSColor colorWithSRGBRed:.62 green:.79 blue:1 alpha:1]setFill];
            NSRectFill(NSMakeRect(x+left,y,width,line.rect.size.height));
        }
        [self mineDrawTextRange:range atPoint:NSMakePoint(x,y)];
        BOOL nextStartsHere=i+1<lines.count && ((MineTextViewLine *)lines[i+1]).characters.location==NSMaxRange(range);
        BOOL previousEndsHere=i>0 && NSMaxRange(((MineTextViewLine *)lines[i-1]).characters)==range.location;
        BOOL caretAtStart=_selection.location==range.location && (!previousEndsHere || !_upstreamAffinity);
        BOOL caretAtEnd=_selection.location==NSMaxRange(range) && (!nextStartsHere || _upstreamAffinity);
        if (self.window.firstResponder==self && !_selection.length &&
            (caretAtStart || caretAtEnd || (_selection.location>range.location && _selection.location<NSMaxRange(range)))) {
            CGFloat off=[[self mineDisplayedRange:NSMakeRange(range.location,_selection.location-range.location)]size].width;
            [self.textColor setFill];NSRectFill(NSMakeRect(x+off,y,1,line.rect.size.height));
        }
    }
}
- (void)dealloc {
    _textContainer.textView=nil;
    [_textContentManager release];
    [_textContainer release];[_layoutManager release];
    [_typingAttributes release];
    [_textUndoManager release];
    [_defaultParagraphStyle release];
    [_linkTextAttributes release];
    [super dealloc];
}
@end
