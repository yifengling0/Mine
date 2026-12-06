/* SPDX-License-Identifier: MIT */
#import <AppKit/NSParagraphStyle.h>
#import <Foundation/NSCoder.h>
#include <math.h>

NSTextTabOptionKey const NSTabColumnTerminatorsAttributeName = @"NSTabColumnTerminators";

@implementation NSTextTab
- (instancetype)initWithTextAlignment:(NSTextAlignment)alignment location:(CGFloat)location options:(NSDictionary *)options {
    if (alignment < NSTextAlignmentLeft || alignment > NSTextAlignmentNatural || !isfinite(location) || location < 0 ||
        (options && ![options isKindOfClass:NSDictionary.class])) { [self release]; return nil; }
    if ((self = [super init])) {
        _alignment = alignment;
        _location = location;
        NSMutableDictionary *values = [NSMutableDictionary dictionaryWithDictionary:options ?: @{}];
        id terminators = values[NSTabColumnTerminatorsAttributeName];
        if (terminators) {
            if (![terminators isKindOfClass:NSCharacterSet.class]) { [self release]; return nil; }
            values[NSTabColumnTerminatorsAttributeName] = [[terminators copy] autorelease];
        }
        _options = [values copy];
    }
    return self;
}
+ (NSCharacterSet *)columnTerminatorsForLocale:(NSLocale *)locale {
    NSString *separator = [(locale ?: NSLocale.currentLocale) objectForKey:NSLocaleDecimalSeparator];
    return [NSCharacterSet characterSetWithCharactersInString:separator.length ? separator : @"."];
}
- (instancetype)initWithType:(NSTextTabType)type location:(CGFloat)location {
    switch (type) {
        case NSLeftTabStopType: return [self initWithTextAlignment:NSTextAlignmentLeft location:location options:nil];
        case NSRightTabStopType: return [self initWithTextAlignment:NSTextAlignmentRight location:location options:nil];
        case NSCenterTabStopType: return [self initWithTextAlignment:NSTextAlignmentCenter location:location options:nil];
        case NSDecimalTabStopType: return [self initWithTextAlignment:NSTextAlignmentRight location:location
            options:@{NSTabColumnTerminatorsAttributeName:[[self class] columnTerminatorsForLocale:nil]}];
        default: [self release]; return nil;
    }
}
- (NSTextTabType)tabStopType {
    if (_alignment == NSTextAlignmentCenter) return NSCenterTabStopType;
    if (_alignment == NSTextAlignmentRight) return _options[NSTabColumnTerminatorsAttributeName] ? NSDecimalTabStopType : NSRightTabStopType;
    return NSLeftTabStopType;
}
- (BOOL)isEqual:(id)other {
    NSTextTab *tab = other;
    return self == tab || ([tab isKindOfClass:NSTextTab.class] && _alignment == tab.alignment &&
                           _location == tab.location && [_options isEqual:tab.options]);
}
- (NSUInteger)hash { return [@(_location) hash] ^ _alignment; }
- (id)copyWithZone:(NSZone *)zone { return [self retain]; }
+ (BOOL)supportsSecureCoding { return YES; }
- (instancetype)initWithCoder:(NSCoder *)coder {
    if (!coder.allowsKeyedCoding) { [self release]; return nil; }
    CGFloat location = [coder decodeDoubleForKey:@"NSLocation"];
    if (![coder containsValueForKey:@"NSAlignment"])
        return [self initWithType:[coder decodeIntegerForKey:@"NSTabStopType"] location:location];
    NSSet *classes = [NSSet setWithArray:@[NSDictionary.class,NSArray.class,NSString.class,NSNumber.class,NSData.class]];
    NSDictionary *stored = [coder decodeObjectOfClasses:classes forKey:@"NSOptions"];
    NSMutableDictionary *options = [NSMutableDictionary dictionaryWithDictionary:stored ?: @{}];
    NSData *terminators = [coder decodeObjectOfClass:NSData.class forKey:@"NSTerminators"];
    if (terminators) options[NSTabColumnTerminatorsAttributeName] = [NSCharacterSet characterSetWithBitmapRepresentation:terminators];
    return [self initWithTextAlignment:[coder decodeIntegerForKey:@"NSAlignment"] location:location options:options];
}
- (void)encodeWithCoder:(NSCoder *)coder {
    if (!coder.allowsKeyedCoding) @throw [NSException exceptionWithName:NSInvalidArchiveOperationException
        reason:@"Text tabs require a keyed coder" userInfo:nil];
    [coder encodeDouble:_location forKey:@"NSLocation"];
    [coder encodeInteger:_alignment forKey:@"NSAlignment"];
    NSMutableDictionary *options = [[_options mutableCopy] autorelease];
    NSCharacterSet *set = options[NSTabColumnTerminatorsAttributeName];
    [options removeObjectForKey:NSTabColumnTerminatorsAttributeName];
    [coder encodeObject:options forKey:@"NSOptions"];
    [coder encodeObject:set.bitmapRepresentation forKey:@"NSTerminators"];
}
- (void)dealloc { [_options release]; [super dealloc]; }
@end

@interface NSParagraphStyle () {
  @protected
    NSTextAlignment _alignment;
    NSLineBreakMode _lineBreakMode;
    BOOL _allowsDefaultTighteningForTruncation;
    NSArray *_tabStops;
    CGFloat _defaultTabInterval;
    CGFloat _lineSpacing;
    CGFloat _paragraphSpacing;
    CGFloat _paragraphSpacingBefore;
    CGFloat _firstLineHeadIndent;
    CGFloat _headIndent;
    CGFloat _tailIndent;
    CGFloat _minimumLineHeight;
    CGFloat _maximumLineHeight;
    CGFloat _lineHeightMultiple;
    NSInteger _baseWritingDirection;
    float _hyphenationFactor;
    float _tighteningFactorForTruncation;
    NSInteger _headerLevel;
    NSUInteger _lineBreakStrategy;
    BOOL _usesDefaultHyphenation;
    NSArray *_textBlocks;
    NSArray *_textLists;
}
@end
@implementation NSParagraphStyle
+ (BOOL)supportsSecureCoding { return YES; }
- (instancetype)initWithCoder:(NSCoder *)coder {
    if (!coder.allowsKeyedCoding) {
        [self release];
        @throw [NSException exceptionWithName:NSInvalidUnarchiveOperationException
                                      reason:@"Unkeyed paragraph style coding is unsupported"
                                    userInfo:nil];
    }
    if ((self = [self init])) {
        if ([coder containsValueForKey:@"NSAlignment"])
            _alignment = [coder decodeIntegerForKey:@"NSAlignment"];
        if ([coder containsValueForKey:@"NSLineBreakMode"])
            _lineBreakMode = [coder decodeIntegerForKey:@"NSLineBreakMode"];
        if ([coder containsValueForKey:@"NSAllowsTighteningForTruncation"])
            _allowsDefaultTighteningForTruncation =
                [coder decodeBoolForKey:@"NSAllowsTighteningForTruncation"];
        if ([coder containsValueForKey:@"NSDefaultTabInterval"]) _defaultTabInterval = [coder decodeDoubleForKey:@"NSDefaultTabInterval"];
        if ([coder containsValueForKey:@"NSLineSpacing"]) _lineSpacing = [coder decodeDoubleForKey:@"NSLineSpacing"];
        if ([coder containsValueForKey:@"NSParagraphSpacing"]) _paragraphSpacing = [coder decodeDoubleForKey:@"NSParagraphSpacing"];
        if ([coder containsValueForKey:@"NSParagraphSpacingBefore"]) _paragraphSpacingBefore = [coder decodeDoubleForKey:@"NSParagraphSpacingBefore"];
        if ([coder containsValueForKey:@"NSFirstLineHeadIndent"]) _firstLineHeadIndent = [coder decodeDoubleForKey:@"NSFirstLineHeadIndent"];
        if ([coder containsValueForKey:@"NSHeadIndent"]) _headIndent = [coder decodeDoubleForKey:@"NSHeadIndent"];
        if ([coder containsValueForKey:@"NSTailIndent"]) _tailIndent = [coder decodeDoubleForKey:@"NSTailIndent"];
        if ([coder containsValueForKey:@"NSMinLineHeight"]) _minimumLineHeight = [coder decodeDoubleForKey:@"NSMinLineHeight"];
        if ([coder containsValueForKey:@"NSMaxLineHeight"]) _maximumLineHeight = [coder decodeDoubleForKey:@"NSMaxLineHeight"];
        if ([coder containsValueForKey:@"NSLineHeightMultiple"]) _lineHeightMultiple = [coder decodeDoubleForKey:@"NSLineHeightMultiple"];
        if ([coder containsValueForKey:@"NSWritingDirection"]) _baseWritingDirection = [coder decodeIntegerForKey:@"NSWritingDirection"];
        if ([coder containsValueForKey:@"NSHyphenationFactor"]) _hyphenationFactor = [coder decodeFloatForKey:@"NSHyphenationFactor"];
        if ([coder containsValueForKey:@"NSTighteningFactorForTruncation"]) _tighteningFactorForTruncation = [coder decodeFloatForKey:@"NSTighteningFactorForTruncation"];
        if ([coder containsValueForKey:@"NSHeaderLevel"]) _headerLevel = [coder decodeIntegerForKey:@"NSHeaderLevel"];
        if ([coder containsValueForKey:@"NSLineBreakStrategy"]) _lineBreakStrategy = (NSUInteger)[coder decodeIntegerForKey:@"NSLineBreakStrategy"];
        NSSet *classes = [NSSet setWithArray:@[NSArray.class,NSTextTab.class]];
        id stops = [coder decodeObjectOfClasses:classes forKey:@"NSTabStops"];
        if (stops && ![stops isKindOfClass:NSArray.class])
            @throw [NSException exceptionWithName:NSInvalidUnarchiveOperationException
                                          reason:@"Invalid paragraph tab stops"
                                        userInfo:nil];
        if (stops) { [_tabStops release]; _tabStops = [stops copy]; }
    }
    return self;
}
+ (NSParagraphStyle *)defaultParagraphStyle {
    static NSParagraphStyle *style;
    @synchronized(NSParagraphStyle.class) {
        if (!style)
            style = [NSParagraphStyle new];
    }
    return style;
}
+ (NSInteger)defaultWritingDirectionForLanguage:(NSString *)languageName {
    (void)languageName;
    return 0; /* NSWritingDirectionLeftToRight */
}
- (instancetype)init {
    if ((self = [super init])) {
        _alignment = NSTextAlignmentNatural;
        // macOS exposes no explicit tab stops by default; regular stops come
        // from the default interval. An archived empty style must therefore
        // report an empty tabStops array, not a synthesized grid.
        _defaultTabInterval = 28;
        _baseWritingDirection = -1; /* NSWritingDirectionNatural */
        _tighteningFactorForTruncation = 0.05f;
    }
    return self;
}
- (NSTextAlignment)alignment {
    return _alignment;
}
- (NSLineBreakMode)lineBreakMode { return _lineBreakMode; }
- (BOOL)allowsDefaultTighteningForTruncation { return _allowsDefaultTighteningForTruncation; }
- (NSArray *)tabStops { return _tabStops; }
- (CGFloat)defaultTabInterval { return _defaultTabInterval; }
- (CGFloat)lineSpacing { return _lineSpacing; }
- (CGFloat)paragraphSpacing { return _paragraphSpacing; }
- (CGFloat)paragraphSpacingBefore { return _paragraphSpacingBefore; }
- (CGFloat)firstLineHeadIndent { return _firstLineHeadIndent; }
- (CGFloat)headIndent { return _headIndent; }
- (CGFloat)tailIndent { return _tailIndent; }
- (CGFloat)minimumLineHeight { return _minimumLineHeight; }
- (CGFloat)maximumLineHeight { return _maximumLineHeight; }
- (CGFloat)lineHeightMultiple { return _lineHeightMultiple; }
- (NSInteger)baseWritingDirection { return _baseWritingDirection; }
- (float)hyphenationFactor { return _hyphenationFactor; }
- (float)tighteningFactorForTruncation { return _tighteningFactorForTruncation; }
- (NSInteger)headerLevel { return _headerLevel; }
- (NSUInteger)lineBreakStrategy { return _lineBreakStrategy; }
- (BOOL)usesDefaultHyphenation { return _usesDefaultHyphenation; }
- (NSArray *)textBlocks { return _textBlocks ?: @[]; }
- (NSArray *)textLists { return _textLists ?: @[]; }
- (void)encodeWithCoder:(NSCoder *)coder {
    if (!coder.allowsKeyedCoding) @throw [NSException exceptionWithName:NSInvalidArchiveOperationException
        reason:@"Paragraph styles require a keyed coder" userInfo:nil];
    [coder encodeInteger:_alignment forKey:@"NSAlignment"];
    [coder encodeInteger:_lineBreakMode forKey:@"NSLineBreakMode"];
    [coder encodeBool:_allowsDefaultTighteningForTruncation forKey:@"NSAllowsTighteningForTruncation"];
    [coder encodeObject:_tabStops forKey:@"NSTabStops"];
    [coder encodeDouble:_defaultTabInterval forKey:@"NSDefaultTabInterval"];
    if (_lineSpacing) [coder encodeDouble:_lineSpacing forKey:@"NSLineSpacing"];
    if (_paragraphSpacing) [coder encodeDouble:_paragraphSpacing forKey:@"NSParagraphSpacing"];
    if (_paragraphSpacingBefore) [coder encodeDouble:_paragraphSpacingBefore forKey:@"NSParagraphSpacingBefore"];
    if (_firstLineHeadIndent) [coder encodeDouble:_firstLineHeadIndent forKey:@"NSFirstLineHeadIndent"];
    if (_headIndent) [coder encodeDouble:_headIndent forKey:@"NSHeadIndent"];
    if (_tailIndent) [coder encodeDouble:_tailIndent forKey:@"NSTailIndent"];
    if (_minimumLineHeight) [coder encodeDouble:_minimumLineHeight forKey:@"NSMinLineHeight"];
    if (_maximumLineHeight) [coder encodeDouble:_maximumLineHeight forKey:@"NSMaxLineHeight"];
    if (_lineHeightMultiple) [coder encodeDouble:_lineHeightMultiple forKey:@"NSLineHeightMultiple"];
    if (_baseWritingDirection != -1) [coder encodeInteger:_baseWritingDirection forKey:@"NSWritingDirection"];
    if (_hyphenationFactor) [coder encodeFloat:_hyphenationFactor forKey:@"NSHyphenationFactor"];
    if (_headerLevel) [coder encodeInteger:_headerLevel forKey:@"NSHeaderLevel"];
    if (_lineBreakStrategy) [coder encodeInteger:(NSInteger)_lineBreakStrategy forKey:@"NSLineBreakStrategy"];
}
- (void)mineCopyFieldsFrom:(NSParagraphStyle *)other {
    if (!other) return;
    _alignment = other->_alignment;
    _lineBreakMode = other->_lineBreakMode;
    _allowsDefaultTighteningForTruncation = other->_allowsDefaultTighteningForTruncation;
    [_tabStops release]; _tabStops = [other->_tabStops copy];
    _defaultTabInterval = other->_defaultTabInterval;
    _lineSpacing = other->_lineSpacing;
    _paragraphSpacing = other->_paragraphSpacing;
    _paragraphSpacingBefore = other->_paragraphSpacingBefore;
    _firstLineHeadIndent = other->_firstLineHeadIndent;
    _headIndent = other->_headIndent;
    _tailIndent = other->_tailIndent;
    _minimumLineHeight = other->_minimumLineHeight;
    _maximumLineHeight = other->_maximumLineHeight;
    _lineHeightMultiple = other->_lineHeightMultiple;
    _baseWritingDirection = other->_baseWritingDirection;
    _hyphenationFactor = other->_hyphenationFactor;
    _tighteningFactorForTruncation = other->_tighteningFactorForTruncation;
    _headerLevel = other->_headerLevel;
    _lineBreakStrategy = other->_lineBreakStrategy;
    _usesDefaultHyphenation = other->_usesDefaultHyphenation;
    [_textBlocks release]; _textBlocks = [other->_textBlocks copy];
    [_textLists release]; _textLists = [other->_textLists copy];
}
- (id)copyWithZone:(NSZone *)zone {
    (void)zone;
    if ([self isMemberOfClass:NSParagraphStyle.class])
        return [self retain];
    NSParagraphStyle *style = [NSParagraphStyle new];
    [style mineCopyFieldsFrom:self];
    return style;
}
- (id)mutableCopyWithZone:(NSZone *)zone {
    (void)zone;
    NSMutableParagraphStyle *style = [NSMutableParagraphStyle new];
    [style mineCopyFieldsFrom:self];
    return style;
}
- (void)dealloc {
    [_tabStops release];
    [_textBlocks release];
    [_textLists release];
    [super dealloc];
}
@end
@implementation NSMutableParagraphStyle
@dynamic alignment, lineBreakMode, allowsDefaultTighteningForTruncation, tabStops, defaultTabInterval;
- (void)setParagraphStyle:(NSParagraphStyle *)obj { [self mineCopyFieldsFrom:obj]; }
- (void)setAlignment:(NSTextAlignment)value {
    _alignment = value;
}
- (void)setLineBreakMode:(NSLineBreakMode)value { _lineBreakMode = value; }
- (void)setAllowsDefaultTighteningForTruncation:(BOOL)value { _allowsDefaultTighteningForTruncation = value; }
- (void)setTabStops:(NSArray *)value {
    NSArray *copy = [value ?: @[] sortedArrayUsingComparator:^NSComparisonResult(NSTextTab *a,NSTextTab *b) {
        if (a.location < b.location) return NSOrderedAscending;
        return a.location > b.location ? NSOrderedDescending : NSOrderedSame;
    }];
    [_tabStops release];
    _tabStops = [copy retain];
}
- (void)setDefaultTabInterval:(CGFloat)interval { if (isfinite(interval) && interval >= 0) _defaultTabInterval = interval; }
- (void)setLineSpacing:(CGFloat)value { if (isfinite(value) && value >= 0) _lineSpacing = value; }
- (void)setParagraphSpacing:(CGFloat)value { if (isfinite(value) && value >= 0) _paragraphSpacing = value; }
- (void)setParagraphSpacingBefore:(CGFloat)value { if (isfinite(value) && value >= 0) _paragraphSpacingBefore = value; }
- (void)setFirstLineHeadIndent:(CGFloat)value { if (isfinite(value) && value >= 0) _firstLineHeadIndent = value; }
- (void)setHeadIndent:(CGFloat)value { if (isfinite(value) && value >= 0) _headIndent = value; }
- (void)setTailIndent:(CGFloat)value { if (isfinite(value)) _tailIndent = value; }
- (void)setMinimumLineHeight:(CGFloat)value { if (isfinite(value) && value >= 0) _minimumLineHeight = value; }
- (void)setMaximumLineHeight:(CGFloat)value { if (isfinite(value) && value >= 0) _maximumLineHeight = value; }
- (void)setLineHeightMultiple:(CGFloat)value { if (isfinite(value) && value >= 0) _lineHeightMultiple = value; }
- (void)setBaseWritingDirection:(NSInteger)value { _baseWritingDirection = value; }
- (void)setHyphenationFactor:(float)value { if (isfinite(value)) _hyphenationFactor = value < 0 ? 0 : (value > 1 ? 1 : value); }
- (void)setTighteningFactorForTruncation:(float)value { if (isfinite(value)) _tighteningFactorForTruncation = value; }
- (void)setHeaderLevel:(NSInteger)value { _headerLevel = value; }
- (void)setLineBreakStrategy:(NSUInteger)value { _lineBreakStrategy = value; }
- (void)setUsesDefaultHyphenation:(BOOL)value { _usesDefaultHyphenation = value; }
- (void)setTextBlocks:(NSArray *)value { [_textBlocks release]; _textBlocks = [value copy]; }
- (void)setTextLists:(NSArray *)value { [_textLists release]; _textLists = [value copy]; }
- (void)addTabStop:(NSTextTab *)stop {
    if ([stop isKindOfClass:NSTextTab.class] && ![_tabStops containsObject:stop]) self.tabStops = [_tabStops arrayByAddingObject:stop];
}
- (void)removeTabStop:(NSTextTab *)stop {
    NSMutableArray *stops = [[_tabStops mutableCopy] autorelease];
    [stops removeObject:stop]; self.tabStops = stops;
}
@end
