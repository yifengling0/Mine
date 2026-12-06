/* SPDX-License-Identifier: MIT */
#import "../Foundation/FoundationPrivate.h"
#import "AppKitPrivate.h"
#import "MineFontDescriptor.h"
#import "MineGlyphInfo.h"
#import "../CoreText/MineCoreTextInternal.h"
#include <math.h>
#include <stdio.h>
#import "MineTextLineBreaks.h"
#include "../../text/LigatureFeatures.h"
#include <mine/font_abi.h>
#include <mine/font_data_abi.h>
const NSFontWeight NSFontWeightUltraLight=-.8,NSFontWeightThin=-.6,NSFontWeightLight=-.4,NSFontWeightRegular=0,NSFontWeightMedium=.23,NSFontWeightSemibold=.3,NSFontWeightBold=.4,NSFontWeightHeavy=.56,NSFontWeightBlack=.62;
NSString *const NSFontAttributeName = @"NSFont", *const NSForegroundColorAttributeName = @"NSColor";

// NSArray hashes only its count. Font requests need all of their components in
// the hash, without changing the equality or hashing of public collections.
@interface MineFontCacheKey : NSObject <NSCopying>
- (instancetype)initWithObjects:(const id[])objects count:(NSUInteger)count;
@end
@implementation MineFontCacheKey {
    id _objects[5];
    NSUInteger _count, _hash;
}
- (instancetype)initWithObjects:(const id[])objects count:(NSUInteger)count {
    if ((self = [super init])) {
        @try {
            if (count > sizeof(_objects) / sizeof(*_objects))
                mineRaise(NSInvalidArgumentException, @"Too many font cache key components");
            uint64_t hash = count;
            for (NSUInteger i = 0; i < count; ++i) {
                if (!objects[i])
                    mineRaise(NSInvalidArgumentException, @"Missing font cache key component");
                id component = [objects[i] copy];
                _objects[_count++] = component;
                hash ^= [component hash] + UINT64_C(0x9e3779b97f4a7c15) + (hash << 6) + (hash >> 2);
            }
            // NSNumber hashes carry floating-point bits; mix the high bits
            // down before a dictionary masks the hash to its bucket count.
            hash = (hash ^ (hash >> 30)) * UINT64_C(0xbf58476d1ce4e5b9);
            hash = (hash ^ (hash >> 27)) * UINT64_C(0x94d049bb133111eb);
            _hash = hash ^ (hash >> 31);
        } @catch (id error) {
            [self release];
            @throw;
        }
    }
    return self;
}
- (NSUInteger)hash { return _hash; }
- (BOOL)isEqual:(id)object {
    if (object == self) return YES;
    if (![object isKindOfClass:MineFontCacheKey.class]) return NO;
    MineFontCacheKey *other = object;
    if (_count != other->_count) return NO;
    for (NSUInteger i = 0; i < _count; ++i)
        if (_objects[i] != other->_objects[i] && ![_objects[i] isEqual:other->_objects[i]])
            return NO;
    return YES;
}
- (id)copyWithZone:(NSZone *)zone { return [self retain]; }
- (void)dealloc {
    for (NSUInteger i = 0; i < _count; ++i) [_objects[i] release];
    [super dealloc];
}
@end

@implementation NSFont {
    uint64_t _face;
    CTFontRef _coreTextFont;
    BOOL _ownsFace;
    BOOL _systemFont;
    NSFontWeight _systemWeight;
    CGFloat _size;
    struct mine_font_info _font;
    BOOL _hasStrikeMetrics;
    CGFloat _strikeThickness,_strikePosition;
    // Traits the requested family has no real face for. AppKit still reports
    // them (and callers rely on them for text attributes); the rasterizer uses
    // the closest real face.
    NSFontTraitMask _syntheticTraits;
}
+ (BOOL)supportsSecureCoding { return YES; }
- (instancetype)initWithCoder:(NSCoder *)coder {
    if (!coder.allowsKeyedCoding) { [self release]; return nil; }
    NSString *name = [coder decodeObjectOfClass:NSString.class forKey:@"NSName"];
    CGFloat size = [coder decodeDoubleForKey:@"NSSize"];
    NSFont *font = nil;
    if ([coder containsValueForKey:@"NSSystemFontWeight"])
        font = [NSFont systemFontOfSize:size weight:[coder decodeDoubleForKey:@"NSSystemFontWeight"]];
    if (!font) {
        NSFontDescriptor *descriptor = [coder decodeObjectOfClass:NSFontDescriptor.class forKey:@"NSDescriptor"];
        if (descriptor) font = [NSFont fontWithDescriptor:descriptor size:size];
    }
    if (!font && [name isEqual:@".AppleSystemUIFontBold"])
        font = [NSFont boldSystemFontOfSize:size];
    else if (!font && [name isEqual:@".AppleSystemUIFont"])
        font = [NSFont systemFontOfSize:size];
    else if (!font)
        font = [NSFont fontWithName:name size:size];
    if (!font)
        font = [NSFont systemFontOfSize:size];
    [self release];
    return [font retain];
}
- (void)encodeWithCoder:(NSCoder *)coder {
    if (!coder.allowsKeyedCoding)
        mineRaise(NSInvalidArchiveOperationException, @"Fonts require a keyed coder");
    [coder encodeObject:self.fontName forKey:@"NSName"];
    [coder encodeDouble:self.pointSize forKey:@"NSSize"];
    if (_systemFont) [coder encodeDouble:_systemWeight forKey:@"NSSystemFontWeight"];
    [coder encodeObject:self.fontDescriptor forKey:@"NSDescriptor"];
}
+ (NSFont *)mineFont:(NSString *)family
                size:(CGFloat)points
                bold:(BOOL)bold
            fallback:(BOOL)fallback {
    // Fonts are immutable. Keep common requests alive across draw passes so
    // their actual font owners and the GPU glyph atlas can be reused.
    static NSMutableDictionary *fonts;
    CGFloat size = points > 0 ? points : self.systemFontSize;
    const id components[] = {NSStringFromClass(self), family, @(size), @(bold), @(fallback)};
    MineFontCacheKey *key = [[[MineFontCacheKey alloc] initWithObjects:components count:5] autorelease];
    @synchronized(NSFont.class) {
        if (!fonts) fonts = [NSMutableDictionary new];
        NSFont *font = [fonts objectForKey:key];
        if (font) return [[font retain] autorelease];
        font = [self new];
        font->_size = size;
        font->_face = mine_font_open(family.UTF8String, size, bold, fallback, &font->_font);
        if (!font->_face) {
            [font release];
            return nil;
        }
        font->_ownsFace = YES;
        if (fonts.count >= 128) [fonts removeAllObjects];
        [fonts setObject:font forKey:key];
        return [font autorelease];
    }
}
+ (NSFont *)mineFamily:(NSString *)family size:(CGFloat)size traits:(NSFontTraitMask)traits {
    NSFontTraitMask requested = traits & (NSBoldFontMask | NSItalicFontMask);
    if (family.length && isfinite(size) && size > 0) {
        // Prefer an exact face. Families without a bold or italic instance
        // (common for CJK/serif defaults) keep the closest real face and
        // remember the missing traits instead of silently dropping them.
        NSFontTraitMask attempts[] = {requested, requested & ~NSItalicFontMask,
                                      requested & ~NSBoldFontMask, 0};
        for (unsigned i = 0; i < sizeof attempts / sizeof *attempts; ++i) {
            if (i && attempts[i] == attempts[i - 1]) continue;
            NSFont *font = [[self alloc] init];
            font->_size = size;
            font->_face = mine_font_open_traits(family.UTF8String, size, (unsigned)attempts[i],
                                                &font->_font);
            if (font->_face) {
                font->_ownsFace = YES;
                // A successful lookup can still return a face without the
                // requested style (many families have no bold/italic cut).
                // Report the request through synthetic traits instead of
                // silently dropping it.
                NSFontTraitMask actual = mine_font_traits(font->_face) &
                                         (NSBoldFontMask | NSItalicFontMask);
                font->_syntheticTraits = requested & ~actual;
                return [font autorelease];
            }
            [font release];
        }
    }
    return nil;
}
+ (NSFont *)fontWithName:(NSString *)name size:(CGFloat)size {
    if (!name)
        return nil;
    if ([name isEqual:@".AppleSystemUIFont"]) return [self systemFontOfSize:size];
    if ([name isEqual:@".AppleSystemUIFontBold"]) return [self boldSystemFontOfSize:size];
    NSFont *font = [self mineFont:name size:size bold:NO fallback:NO];
    if (font)
        return font;
    NSDictionary *aliases = @{
        @"Helvetica" : @"sans-serif",
        @"Helvetica Neue" : @"sans-serif",
        @"Arial" : @"sans-serif",
        @"Times" : @"serif",
        @"Times New Roman" : @"serif",
        @"Courier" : @"monospace",
        @"Menlo" : @"monospace",
        @"Monaco" : @"monospace"
    };
    NSString *generic = aliases[name];
    return generic ? [self mineFont:generic size:size bold:NO fallback:YES] : nil;
}
+ (NSFont *)mineFontWithDescriptor:(NSFontDescriptor *)descriptor size:(CGFloat)size transform:(NSAffineTransform *)transform {
    if (![descriptor isKindOfClass:NSFontDescriptor.class] || !isfinite(size) || size < 0) return nil;
    if (!size) size = descriptor.pointSize;
    if (!size) size = self.systemFontSize;
    CGAffineTransform matrix = CGAffineTransformIdentity;
    if (transform) {
        NSAffineTransformStruct value = transform.transformStruct;
        matrix = CGAffineTransformMake(value.m11,value.m12,value.m21,value.m22,value.tX,value.tY);
    }
    CTFontRef ct = CTFontCreateWithFontDescriptor(descriptor.mineCoreTextDescriptor,size,&matrix);
    if (!ct) return nil;
    NSFont *font = [self new];
    font->_coreTextFont = ct;
    font->_face = mine_ctfont_native(ct);
    font->_size = CTFontGetSize(ct);
    struct mine_font_face_info face;
    if (mine_font_face_info(font->_face,0,&face)) { [font release]; return nil; }
    NSString *name = [(id)CTFontCopyPostScriptName(ct) autorelease];
    NSString *family = [(id)CTFontCopyFamilyName(ct) autorelease];
    snprintf(font->_font.name,sizeof(font->_font.name),"%s",name.UTF8String ?: "");
    snprintf(font->_font.family,sizeof(font->_font.family),"%s",family.UTF8String ?: "");
    font->_font.ascent = face.ascent;
    font->_font.descent = face.descent;
    font->_font.leading = face.leading;
    font->_font.glyphCount = face.glyph_count;
    font->_font.underlinePosition = CTFontGetUnderlinePosition(ct);
    font->_font.underlineThickness = CTFontGetUnderlineThickness(ct);
    return [font autorelease];
}
+ (NSFont *)fontWithDescriptor:(NSFontDescriptor *)descriptor size:(CGFloat)size {
    return [self mineFontWithDescriptor:descriptor size:size transform:descriptor.matrix];
}
+ (NSFont *)fontWithDescriptor:(NSFontDescriptor *)descriptor textTransform:(NSAffineTransform *)transform {
    if (transform && ![transform isKindOfClass:NSAffineTransform.class]) return nil;
    return [self mineFontWithDescriptor:descriptor size:0 transform:transform ?: descriptor.matrix];
}
+ (CGFloat)systemFontSize {
    return 13;
}
+ (CGFloat)smallSystemFontSize {
    return 11;
}
+ (CGFloat)systemFontSizeForControlSize:(NSControlSize)controlSize {
    switch (controlSize) {
    case NSControlSizeMini: return 9;
    case NSControlSizeSmall: return self.smallSystemFontSize;
    case NSControlSizeLarge: return 15;
    default: return self.systemFontSize;
    }
}
+ (CGFloat)labelFontSize {
    return 10;
}
+ (NSFont *)systemFontOfSize:(CGFloat)n {
    return [self systemFontOfSize:n weight:NSFontWeightRegular];
}
+ (NSFont *)monospacedDigitSystemFontOfSize:(CGFloat)size weight:(NSFontWeight)weight {
    NSFont *base=[self systemFontOfSize:size weight:weight];
    NSFontDescriptor *desc=[base.fontDescriptor fontDescriptorByAddingAttributes:@{
        NSFontFeatureSettingsAttribute:@[@{NSFontFeatureTypeIdentifierKey:@6,NSFontFeatureSelectorIdentifierKey:@0}]
    }];
    return [self fontWithDescriptor:desc size:base.pointSize];
}
+ (NSFont *)monospacedSystemFontOfSize:(CGFloat)size weight:(NSFontWeight)weight {
    NSFont *base=[self systemFontOfSize:size weight:weight];
    return [self fontWithDescriptor:[base.fontDescriptor fontDescriptorWithDesign:NSFontDescriptorSystemDesignMonospaced]
                               size:base.pointSize];
}
+ (NSFont *)systemFontOfSize:(CGFloat)n weight:(NSFontWeight)weight {
    if(!isfinite(n)||!isfinite(weight))return nil;
    CGFloat size=n>0?n:self.systemFontSize;
    static NSMutableDictionary *fonts;
    NSString *language=NSLocale.preferredLanguages.firstObject ?: @"";
    const id components[]={NSStringFromClass(self),@(size),@(weight),language};
    MineFontCacheKey *key=[[[MineFontCacheKey alloc] initWithObjects:components count:4] autorelease];
    @synchronized(NSFont.class) {
        if(!fonts)fonts=[NSMutableDictionary new];
        NSFont *font=fonts[key];if(font)return [[font retain] autorelease];
        font=[self new];font->_size=size;
        font->_face=mine_font_open_ui(language.UTF8String,size,weight,&font->_font);
        if(!font->_face){[font release];return nil;}
        font->_ownsFace=YES;
        font->_systemFont=YES;
        font->_systemWeight=weight;
        if(fonts.count>=128)[fonts removeAllObjects];
        fonts[key]=font;return [font autorelease];
    }
}
+ (NSFont *)boldSystemFontOfSize:(CGFloat)n {
    return [self systemFontOfSize:n weight:NSFontWeightBold];
}
+ (NSFont *)userFontOfSize:(CGFloat)n {
    return [self systemFontOfSize:n];
}
+ (NSFont *)userFixedPitchFontOfSize:(CGFloat)n {
    return [self mineFont:@"monospace" size:n bold:NO fallback:YES];
}
+ (NSFont *)menuFontOfSize:(CGFloat)n {
    return [self systemFontOfSize:n];
}
+ (NSFont *)labelFontOfSize:(CGFloat)n {
    return [self systemFontOfSize:n > 0 ? n : self.labelFontSize];
}
+ (NSFont *)controlContentFontOfSize:(CGFloat)n {
    return [self systemFontOfSize:n];
}
+ (NSFont *)titleBarFontOfSize:(CGFloat)n {
    return [self boldSystemFontOfSize:n];
}
+ (NSFont *)toolTipsFontOfSize:(CGFloat)size {
    return [self systemFontOfSize:size > 0 ? size : 11.0];
}
- (NSFontTraitMask)mineSyntheticTraits { return _syntheticTraits; }
- (NSString *)fontName {
    return [NSString stringWithUTF8String:_font.name];
}
- (NSString *)familyName {
    return [NSString stringWithUTF8String:_font.family];
}
- (NSString *)displayName {
    return _ownsFace ? self.familyName : ([(id)CTFontCopyName(_coreTextFont,kCTFontFullNameKey) autorelease] ?: self.familyName);
}
- (CTFontRef)mineCoreTextFont {
    @synchronized(self) {
        if (!_coreTextFont && _face) _coreTextFont = mine_ctfont_create_from_native(_face,_size);
        return _coreTextFont;
    }
}
- (NSArray *)mineFeatureSettings {
    if (_ownsFace || !_coreTextFont) return nil;
    return [(id)CTFontCopyAttribute(_coreTextFont,kCTFontFeatureSettingsAttribute) autorelease];
}
- (NSFontDescriptor *)fontDescriptor {
    CTFontRef font = [self mineCoreTextFont];
    CTFontDescriptorRef descriptor = CTFontCopyFontDescriptor(font);
    NSFontDescriptor *result = [[[NSFontDescriptor alloc] mineInitWithCoreTextDescriptor:descriptor] autorelease];
    if (descriptor) CFRelease(descriptor);
    CGAffineTransform matrix = mine_ctfont_matrix(font);
    if (result && !CGAffineTransformIsIdentity(matrix)) {
        NSAffineTransform *transform = [NSAffineTransform transform];
        transform.transformStruct = (NSAffineTransformStruct){matrix.a,matrix.b,matrix.c,matrix.d,matrix.tx,matrix.ty};
        result = [result fontDescriptorWithMatrix:transform];
    }
    return result;
}
- (CGFloat)pointSize {
    return _size;
}
- (CGFloat)ascender {
    return _font.ascent;
}
- (CGFloat)descender {
    return _font.descent;
}
- (CGFloat)capHeight {
    return CTFontGetCapHeight(self.mineCoreTextFont);
}
- (CGFloat)xHeight {
    return CTFontGetXHeight(self.mineCoreTextFont);
}
- (CGFloat)leading {
    return _font.leading;
}
- (CGFloat)underlinePosition {
    return _font.underlinePosition;
}
- (CGFloat)underlineThickness {
    return _font.underlineThickness;
}
- (void)mineStrikePosition:(CGFloat *)position thickness:(CGFloat *)thickness {
    @synchronized(self) {
        if(!_hasStrikeMetrics) {
            _strikeThickness=self.underlineThickness;_strikePosition=.3*self.ascender;
            struct mine_font_face_info info;
            uint8_t table[128];
            int64_t bytes=mine_font_copy_table(_face,0x4f532f32,table,sizeof(table));
            if(bytes>=30 && bytes<=sizeof(table) && !mine_font_face_info(_face,0,&info) && info.units_per_em) {
                CGFloat scale=_size/info.units_per_em;
                int16_t size=(int16_t)((table[26]<<8)|table[27]);
                int16_t offset=(int16_t)((table[28]<<8)|table[29]);
                if(size>0)_strikeThickness=size*scale;
                _strikePosition=offset*scale;
            }
            _hasStrikeMetrics=YES;
        }
        *position=_strikePosition;*thickness=_strikeThickness;
    }
}
- (NSUInteger)numberOfGlyphs {
    return _font.glyphCount;
}
- (uint64_t)mineFace {
    return _face;
}
- (BOOL)mineIsSystemFont { return _systemFont; }
- (NSAffineTransformStruct)mineTextTransform {
    // Ordinary fonts always use the identity matrix, with no CoreText allocation on draw.
    if (_ownsFace) return (NSAffineTransformStruct){1,0,0,1,0,0};
    CGAffineTransform matrix = mine_ctfont_matrix(_coreTextFont);
    return (NSAffineTransformStruct){matrix.a,matrix.b,matrix.c,matrix.d,matrix.tx,matrix.ty};
}
- (id)copyWithZone:(NSZone *)zone {
    return [self retain];
}
- (BOOL)isEqual:(id)o {
    struct mine_font_face_info a,b;
    if(![o isKindOfClass:NSFont.class]||mine_font_face_info(_face,0,&a)||mine_font_face_info([(NSFont *)o mineFace],0,&b)||a.weight!=b.weight||a.slant!=b.slant)return NO;
    NSAffineTransformStruct first = self.mineTextTransform, second = [(NSFont *)o mineTextTransform];
    if (first.m11 != second.m11 || first.m12 != second.m12 || first.m21 != second.m21 || first.m22 != second.m22 ||
        first.tX != second.tX || first.tY != second.tY) return NO;
    return self.pointSize == [(NSFont *)o pointSize] &&
           [self.fontName isEqual:[o fontName]];
}
- (NSUInteger)hash {
    return self.fontName.hash;
}
- (void)dealloc {
    if (_coreTextFont) CFRelease(_coreTextFont);
    if (_face && _ownsFace)
        mine_font_close(_face);
    [super dealloc];
}
@end
static NSFont *drawingFont(NSDictionary *attrs) {
    return attrs[NSFontAttributeName] ?: [NSFont systemFontOfSize:0];
}
static double measure(NSFont *font, NSString *text, NSGraphicsContext *context, NSPoint point,
                      NSColor *color, NSDictionary *attributes) {
    if (!font || !text.length)
        return 0;
    if (text.length > INT32_MAX)
        mineRaise(NSRangeException, @"Text run is too large");
    struct mine_glyph replacement;
    NSUInteger substituted;
    NSFont *glyphFont = font;
    if (mineGlyphInfoAt(attributes,&glyphFont,text,NSMakeRange(0,text.length),&replacement,&substituted)) {
        NSAffineTransformStruct transform = glyphFont.mineTextTransform;
        CGFloat advance = replacement.xAdvance*hypot(transform.m11,transform.m12);
        if (context) [context mineDrawGlyphs:&replacement count:1 font:glyphFont at:point color:color];
        point.x += advance;
        if (substituted < text.length) {
            NSMutableDictionary *remaining = [[attributes mutableCopy] autorelease];
            [remaining removeObjectForKey:NSGlyphInfoAttributeName];
            advance += measure(font,[text substringFromIndex:substituted],context,point,color,remaining);
        }
        return advance;
    }
    struct mine_font_feature features[6];
    struct mine_font_shape_options options = {0};
    id ligature = attributes[NSLigatureAttributeName];
    CGFloat tracking = [attributes[NSKernAttributeName] doubleValue];
    if (!isfinite(tracking)) tracking = 0;
    if (ligature) {
        double level = [ligature isKindOfClass:NSNumber.class] ? [ligature doubleValue] : -1;
        if (!isfinite(level) || level != floor(level) || level < 0 || level > 2)
            mineRaise(NSInvalidArgumentException, @"Ligature attribute requires an integer from 0 to 2");
        mine_ligature_features((uint32_t)level, 0, (uint32_t)text.length, features);
        options.feature_count = 4;
    }
    for (NSDictionary *entry in font.mineFeatureSettings) {
        if (![entry[(id)kCTFontFeatureTypeIdentifierKey] isEqual:@6]) continue;
        int selector = [entry[(id)kCTFontFeatureSelectorIdentifierKey] intValue];
        if (selector != 0 && selector != 1) continue;
        const uint32_t tabularNumbers = 0x746e756d, proportionalNumbers = 0x706e756d;
        features[options.feature_count++] = (struct mine_font_feature){tabularNumbers,selector==0,0,(uint32_t)text.length};
        features[options.feature_count++] = (struct mine_font_feature){proportionalNumbers,selector==1,0,(uint32_t)text.length};
        break;
    }
    options.features = features;
    enum { inlineCapacity = 64 };
    uint32_t length = (uint32_t)text.length;
    unichar inlineCharacters[inlineCapacity];
    struct mine_glyph inlineGlyphs[inlineCapacity];
    unichar *chars = length <= inlineCapacity ? inlineCharacters : mineAlloc(length, sizeof(*chars));
    struct mine_glyph *glyphs = (context || tracking) ? inlineGlyphs : NULL;
    uint32_t capacity = glyphs ? inlineCapacity : 0;
    double width = 0;
    @try {
        [text getCharacters:chars];
        uint64_t face = font.mineFace;
        const struct mine_font_shape_options *shapeOptions = options.feature_count ? &options : NULL;
        int32_t count = mine_font_shape_with_options(face, chars, length, 0, length,
                                                     shapeOptions, glyphs, capacity, &width);
        if (count < 0)
            mineRaise(NSInternalInconsistencyException, @"Could not shape text");
        if (glyphs && count) {
            if ((uint32_t)count > capacity) {
                glyphs = mineAlloc((NSUInteger)count, sizeof(*glyphs));
                if (mine_font_shape_with_options(face, chars, length, 0, length,
                                                 shapeOptions, glyphs, (uint32_t)count, NULL) != count)
                    mineRaise(NSInternalInconsistencyException, @"Glyph count changed during drawing");
            }
            if (tracking) for (int32_t i=0; i+1<count; ++i) {
                if (glyphs[i].cluster == glyphs[i+1].cluster) continue;
                CGFloat amount = glyphs[i].xAdvance < 0 ? -tracking : tracking;
                glyphs[i].xAdvance += amount;
                width += amount;
            }
            if (context) [context mineDrawGlyphs:glyphs count:count font:font at:point color:color];
        }
    } @finally {
        if (chars != inlineCharacters) free(chars);
        if (glyphs != inlineGlyphs) free(glyphs);
    }
    NSAffineTransformStruct transform = font.mineTextTransform;
    return width * hypot(transform.m11,transform.m12);
}
static NSAttributedString *coreTextDrawingString(NSAttributedString *text) {
    NSMutableAttributedString *converted = [[text mutableCopy] autorelease];
    [text enumerateAttributesInRange:NSMakeRange(0,text.length) options:0
                         usingBlock:^(NSDictionary *attributes, NSRange range, BOOL *stop) {
        id font = attributes[NSFontAttributeName] ?: [NSFont systemFontOfSize:0];
        if ([font isKindOfClass:NSFont.class])
            [converted addAttribute:NSFontAttributeName value:(id)[font mineCoreTextFont] range:range];
    }];
    return converted;
}
static NSRect drawingBounds(NSAttributedString *text, NSSize size, NSStringDrawingOptions options) {
    if (!text.length) return NSZeroRect;
    NSAttributedString *converted = coreTextDrawingString(text);
    if (!(options & NSStringDrawingUsesLineFragmentOrigin)) {
        CTLineRef line = CTLineCreateWithAttributedString((CFAttributedStringRef)converted);
        if (!line) mineRaise(NSInvalidArgumentException,@"Could not shape the attributed string");
        NSRect result;
        if (options & NSStringDrawingUsesDeviceMetrics) result = CTLineGetImageBounds(line,NULL);
        else {
            CGFloat ascent=0,descent=0,leading=0;
            CGFloat width=CTLineGetTypographicBounds(line,&ascent,&descent,&leading);
            result=NSMakeRect(0,-descent,width,ascent+descent+((options & NSStringDrawingUsesFontLeading)?leading:0));
        }
        CFRelease(line);
        return result;
    }
    // Bounding size is a layout guide: preserve the requested width, but allow
    // height to grow unless the caller asks to truncate the visible last line.
    const CGFloat extent=0x1p40;
    CGFloat width=size.width>0 ? fmin(size.width,extent) : extent;
    CGFloat height=(options & NSStringDrawingTruncatesLastVisibleLine) && size.height>0
        ? fmin(size.height,extent) : extent;
    CTFramesetterRef setter=CTFramesetterCreateWithAttributedString((CFAttributedStringRef)converted);
    if (!setter) mineRaise(NSInvalidArgumentException,@"Could not create the text framesetter");
    CGPathRef path=CGPathCreateWithRect(NSMakeRect(0,0,width,height),NULL);
    CTFrameRef frame=path ? CTFramesetterCreateFrame(setter,CFRangeMake(0,0),path,NULL) : NULL;
    CGPathRelease(path); CFRelease(setter);
    if (!frame) mineRaise(NSInvalidArgumentException,@"Could not lay out the attributed string");
    NSArray *lines=(id)CTFrameGetLines(frame);
    CGPoint *origins=mineAlloc(lines.count,sizeof(CGPoint));
    NSRect result=NSZeroRect;
    @try {
        CTFrameGetLineOrigins(frame,CFRangeMake(0,0),origins);
        CGFloat left=INFINITY,right=-INFINITY,bottom=INFINITY,top=-INFINITY;
        for (NSUInteger i=0;i<lines.count;++i) {
            CTLineRef line=(CTLineRef)lines[i];
            NSRect bounds;
            if (options & NSStringDrawingUsesDeviceMetrics) bounds=CTLineGetImageBounds(line,NULL);
            else {
                CGFloat ascent=0,descent=0,leading=0;
                CGFloat advance=CTLineGetTypographicBounds(line,&ascent,&descent,&leading);
                bounds=NSMakeRect(0,-descent,advance,ascent+descent+((options & NSStringDrawingUsesFontLeading)?leading:0));
            }
            left=fmin(left,origins[i].x+NSMinX(bounds)); right=fmax(right,origins[i].x+NSMaxX(bounds));
            bottom=fmin(bottom,origins[i].y+NSMinY(bounds)); top=fmax(top,origins[i].y+NSMaxY(bounds));
        }
        if (lines.count) result=NSMakeRect(left,0,right-left,top-bottom);
    } @finally { free(origins); CFRelease(frame); }
    return result;
}
@implementation NSStringDrawingContext {
    CGFloat _minimumScaleFactor;
    CGFloat _actualScaleFactor;
    NSRect _totalBounds;
}
@synthesize minimumScaleFactor = _minimumScaleFactor, actualScaleFactor = _actualScaleFactor, totalBounds = _totalBounds;
- (instancetype)init {
    if ((self = [super init])) _actualScaleFactor = 1.0;
    return self;
}
- (void)mineSetTotalBounds:(NSRect)bounds { _totalBounds = bounds; _actualScaleFactor = 1.0; }
- (id)copyWithZone:(NSZone *)zone {
    NSStringDrawingContext *c = [[[self class] alloc] init];
    c->_minimumScaleFactor = _minimumScaleFactor;
    c->_actualScaleFactor = _actualScaleFactor;
    c->_totalBounds = _totalBounds;
    return c;
}
@end
@implementation NSString (NSStringDrawing)
- (NSRect)boundingRectWithSize:(NSSize)size options:(NSStringDrawingOptions)options attributes:(NSDictionary *)attrs {
    NSAttributedString *text=[[[NSAttributedString alloc] initWithString:self attributes:attrs] autorelease];
    return drawingBounds(text,size,options);
}
- (NSRect)boundingRectWithSize:(NSSize)size options:(NSStringDrawingOptions)options attributes:(NSDictionary *)attrs context:(NSStringDrawingContext *)context {
    NSRect r = [self boundingRectWithSize:size options:options attributes:attrs];
    if ([context isKindOfClass:NSStringDrawingContext.class]) [context mineSetTotalBounds:r];
    return r;
}
- (void)drawWithRect:(NSRect)rect options:(NSStringDrawingOptions)options attributes:(NSDictionary *)attrs {
    [self drawWithRect:rect options:options attributes:attrs context:nil];
}
- (void)drawWithRect:(NSRect)rect options:(NSStringDrawingOptions)options attributes:(NSDictionary *)attrs context:(NSStringDrawingContext *)context {
    NSAttributedString *text = [[[NSAttributedString alloc] initWithString:self attributes:attrs] autorelease];
    [text drawWithRect:rect options:options context:context];
}
- (NSSize)sizeWithAttributes:(NSDictionary *)attrs {
    NSFont *font = drawingFont(attrs);
    NSArray *lines = [self componentsSeparatedByString:@"\n"];
    double width = 0;
    for (NSString *line in lines) {
        double w = measure(font, line, nil, NSZeroPoint, nil, attrs);
        if (w > width)
            width = w;
    }
    return NSMakeSize(width, ceil(font.ascender - font.descender + font.leading) * lines.count);
}
- (void)drawAtPoint:(NSPoint)p withAttributes:(NSDictionary *)attrs {
    NSGraphicsContext *ctx = NSGraphicsContext.currentContext;
    if (!ctx)
        return;
    NSFont *font = drawingFont(attrs);
    NSColor *color = attrs[NSForegroundColorAttributeName] ?: NSColor.blackColor;
    CGFloat height = ceil(font.ascender - font.descender + font.leading);
    for (NSString *line in [self componentsSeparatedByString:@"\n"]) {
        measure(font, line, ctx, p, color, attrs);
        p.y += ctx.isFlipped ? height : -height;
    }
}
- (void)drawInRect:(NSRect)rect withAttributes:(NSDictionary *)attrs {
    NSGraphicsContext *c = NSGraphicsContext.currentContext;
    if (!c)
        return;
    NSFont *font = drawingFont(attrs);
    NSPoint origin = rect.origin;
    if (!c.flipped)
        origin.y = NSMaxY(rect) - ceil(font.ascender - font.descender + font.leading);
    [c saveGraphicsState];
    @try {
        NSRectClip(rect);
        [self drawAtPoint:origin withAttributes:attrs];
    } @finally {
        [c restoreGraphicsState];
    }
}
@end
NSString *const NSSuperscriptAttributeName = @"NSSuperscript";
static CGFloat largerMetric(CGFloat a, CGFloat b) {
    return a > b ? a : b;
}
static NSTextAttachment *runAttachment(NSString *string, NSUInteger index, NSDictionary *attributes) {
    id attachment = attributes[NSAttachmentAttributeName];
    return attachment && [string characterAtIndex:index] == NSAttachmentCharacter &&
           [attachment isKindOfClass:NSTextAttachment.class] ? attachment : nil;
}
static CGFloat attachmentPadding(NSTextAttachment *attachment) {
    CGFloat padding = attachment.lineLayoutPadding;
    return isfinite(padding) && padding > 0 ? padding : 0;
}

static void drawTextRule(CGFloat x, CGFloat y, CGFloat width, CGFloat thickness, NSUInteger pattern, NSColor *color) {
    static const CGFloat lengths[][6] = {
        {0}, {1, 2}, {4, 2}, {4, 2, 1, 2}, {4, 2, 1, 2, 1, 2}
    };
    static const NSInteger counts[] = {0, 2, 2, 4, 6};
    if (pattern == 0 || pattern >= sizeof(counts)/sizeof(counts[0])) {
        [color setFill];
        NSRectFillUsingOperation(NSMakeRect(x,y-thickness/2,width,thickness),NSCompositeSourceOver);
        return;
    }
    CGFloat dash[6];
    NSInteger count = counts[pattern];
    for (NSInteger i = 0; i < count; ++i) dash[i] = lengths[pattern][i]*thickness;
    NSBezierPath *rule = [NSBezierPath bezierPath];
    rule.lineWidth = thickness;
    [rule setLineDash:dash count:count phase:0];
    [rule moveToPoint:NSMakePoint(x,y)];
    [rule lineToPoint:NSMakePoint(x+width,y)];
    [color setStroke];
    [rule stroke];
}

// Lay out complete lines first so runs of different sizes share one baseline.
static NSSize attributedText(NSAttributedString *text, NSGraphicsContext *ctx, NSPoint origin,
                             BOOL fromTop, CGFloat available) {
    if (!text.length)
        return NSZeroSize;
    NSString *s = text.string;
    NSSize total = NSZeroSize;
    NSUInteger start = 0;
    do {
        NSRange remainder = NSMakeRange(start, s.length - start);
        NSRange newline = mineTextHardBreakInRange(s,remainder);
        NSUInteger stop = newline.location == NSNotFound ? s.length : newline.location;
        CGFloat ascent = 0, below = 0, advance = 0;
        NSRange line = NSMakeRange(start, stop - start);
        if (!line.length) {
            NSFont *font = drawingFont([text attributesAtIndex:start ? start - 1 : 0
                                                effectiveRange:NULL]);
            ascent = font.ascender;
            below = font.leading - font.descender;
        }
        CGFloat alignedWidth = 0;
        NSParagraphStyle *style = (fromTop && line.length) ?
            [text attribute:NSParagraphStyleAttributeName atIndex:start effectiveRange:NULL] : nil;
        NSTextAlignment alignment = style.alignment;
        BOOL align = alignment == NSTextAlignmentRight || alignment == NSTextAlignmentCenter;
        for (NSUInteger i = start; i < stop;) {
            NSRange run;
            NSDictionary *a = [text attributesAtIndex:i effectiveRange:&run];
            NSRange span = NSIntersectionRange(run,line);
            NSTextAttachment *attachment = runAttachment(s,i,a);
            if (attachment) {
                id<NSTextAttachmentCell> cell = attachment.attachmentCell;
                NSSize size = cell.cellSize;
                NSPoint offset = cell.cellBaselineOffset;
                ascent = largerMetric(ascent,size.height+offset.y);
                below = largerMetric(below,-offset.y);
                if (align || !ctx) alignedWidth += size.width+2*attachmentPadding(attachment);
                ++i;
                continue;
            }
            NSFont *f = drawingFont(a);
            CGFloat shift = [a[NSSuperscriptAttributeName] integerValue] * f.pointSize / 3.0 + [a[NSBaselineOffsetAttributeName] doubleValue];
            ascent = largerMetric(ascent, f.ascender + shift);
            below = largerMetric(below, -f.descender + f.leading - shift);
            if (align || !ctx) {
                NSString *runText=span.length==s.length ? s : [s substringWithRange:span];
                alignedWidth += measure(f,runText,nil,NSZeroPoint,nil,a);
            }
            i = NSMaxRange(span);
        }
        CGFloat x = origin.x;
        if (align) x += (available - alignedWidth) * (alignment == NSTextAlignmentCenter ? .5 : 1);
        CGFloat height = ceil(ascent + below);
        if (!ctx) advance=alignedWidth;
        for (NSUInteger i = start; ctx && i < stop;) {
            NSRange span;
            NSDictionary *a = [text attributesAtIndex:i effectiveRange:&span];
            span = NSIntersectionRange(span, line);
            NSTextAttachment *attachment = runAttachment(s,i,a);
            if (attachment) {
                id<NSTextAttachmentCell> cell = attachment.attachmentCell;
                NSSize size = cell.cellSize;
                NSPoint offset = cell.cellBaselineOffset;
                CGFloat padding = attachmentPadding(attachment);
                if (ctx) {
                    CGFloat baseline = ctx.flipped ? origin.y+total.height+ascent : origin.y+(fromTop ? -height : 0)-total.height+below;
                    CGFloat y = ctx.flipped ? baseline-offset.y-size.height : baseline+offset.y;
                    NSRect frame = NSMakeRect(x+advance+padding+offset.x,y,size.width,size.height);
                    [cell drawWithFrame:frame inView:nil characterIndex:i];
                }
                advance += size.width+2*padding;
                ++i;
                continue;
            }
            NSFont *font = drawingFont(a);
            CGFloat shift = [a[NSSuperscriptAttributeName] integerValue] * font.pointSize / 3.0 + [a[NSBaselineOffsetAttributeName] doubleValue];
            NSPoint point = NSMakePoint(x + advance, origin.y);
            if (ctx.flipped)
                point.y += total.height + ascent - font.ascender - shift;
            else
                point.y += (fromTop ? -height : 0) - total.height + below + font.descender + shift;
            NSString *runText = span.length == s.length ? s : [s substringWithRange:span];
            NSColor *background = a[NSBackgroundColorAttributeName];
            if (background) {
                CGFloat width = measure(font,runText,nil,NSZeroPoint,nil,a);
                CGFloat y = ctx.flipped ? origin.y+total.height : origin.y+(fromTop ? -height : 0)-total.height;
                [ctx saveGraphicsState];
                @try {
                    [background setFill];
                    NSRectFillUsingOperation(NSMakeRect(point.x,y,width,height),NSCompositeSourceOver);
                } @finally { [ctx restoreGraphicsState]; }
            }
            NSShadow *shadow = a[NSShadowAttributeName];
            if (ctx && shadow) [ctx saveGraphicsState];
            @try {
                if (ctx && shadow) [shadow set];
                NSColor *ink=a[NSForegroundColorAttributeName] ?: NSColor.blackColor;
                CGFloat runWidth=measure(font,runText,ctx,point,ink,a);
                if(ctx) {
                    NSUInteger underline=[a[NSUnderlineStyleAttributeName] unsignedIntegerValue];
                    NSUInteger strike=[a[NSStrikethroughStyleAttributeName] unsignedIntegerValue];
                    CGFloat baseline=ctx.flipped ? point.y+font.ascender : point.y-font.descender;
                    for(unsigned line=0;line<2;++line) {
                        NSUInteger style=line ? strike : underline;
                        unsigned type=style&15;
                        if(type!=1 && type!=2 && type!=9)continue;
                        CGFloat thickness=font.underlineThickness,position=font.underlinePosition;
                        if(line)[font mineStrikePosition:&position thickness:&thickness];
                        if(type==2)thickness*=2;
                        if(!(thickness>0))continue;
                        CGFloat y=baseline+(ctx.flipped ? -position : position);
                        NSColor *color=a[line ? NSStrikethroughColorAttributeName : NSUnderlineColorAttributeName] ?: ink;
                        NSUInteger pattern = (style >> 8) & 15;
                        [ctx saveGraphicsState];
                        @try {
                            if(type==9) {
                                drawTextRule(point.x,y-thickness,runWidth,thickness,pattern,color);
                                drawTextRule(point.x,y+thickness,runWidth,thickness,pattern,color);
                            } else drawTextRule(point.x,y,runWidth,thickness,pattern,color);
                        } @finally { [ctx restoreGraphicsState]; }
                    }
                }
                advance += runWidth;
            } @finally { if (ctx && shadow) [ctx restoreGraphicsState]; }
            i = NSMaxRange(span);
        }
        total.width = largerMetric(total.width, advance);
        total.height += height;
        if (newline.location == NSNotFound)
            break;
        start = stop + 1;
    } while (start <= s.length);
    return total;
}
@implementation NSAttributedString (NSAttributedStringDrawing)
- (NSRect)boundingRectWithSize:(NSSize)size options:(NSStringDrawingOptions)options {
    return drawingBounds(self,size,options);
}
- (NSRect)boundingRectWithSize:(NSSize)size options:(NSStringDrawingOptions)options context:(NSStringDrawingContext *)context {
    NSRect r = drawingBounds(self, size, options);
    if ([context isKindOfClass:NSStringDrawingContext.class]) [context mineSetTotalBounds:r];
    return r;
}
- (NSSize)size {
    return attributedText(self, nil, NSZeroPoint, NO, 0);
}
- (void)drawAtPoint:(NSPoint)p {
    NSGraphicsContext *c = NSGraphicsContext.currentContext;
    if (c)
        attributedText(self, c, p, NO, 0);
}
- (void)drawInRect:(NSRect)r {
    NSGraphicsContext *c = NSGraphicsContext.currentContext;
    if (!c)
        return;
    [c saveGraphicsState];
    @try {
        NSRectClip(r);
        attributedText(self, c, NSMakePoint(r.origin.x, c.flipped ? r.origin.y : NSMaxY(r)), YES, r.size.width);
    } @finally {
        [c restoreGraphicsState];
    }
}
- (void)drawWithRect:(NSRect)rect options:(NSStringDrawingOptions)options {
    [self drawWithRect:rect options:options context:nil];
}
- (void)drawWithRect:(NSRect)rect options:(NSStringDrawingOptions)options context:(NSStringDrawingContext *)context {
    NSGraphicsContext *c = NSGraphicsContext.currentContext;
    if (!c) return;
    NSSize drawn = NSZeroSize;
    [c saveGraphicsState];
    @try {
        if (options & NSStringDrawingUsesLineFragmentOrigin) {
            if (rect.size.width > 0 && rect.size.height > 0) NSRectClip(rect);
            CGFloat topY = c.flipped ? rect.origin.y : (rect.size.height > 0 ? NSMaxY(rect) : rect.origin.y);
            drawn = attributedText(self, c, NSMakePoint(rect.origin.x, topY), YES, rect.size.width);
        } else {
            NSFont *font = self.length ? drawingFont([self attributesAtIndex:0 effectiveRange:NULL]) : [NSFont systemFontOfSize:0];
            CGFloat originY = c.flipped ? (rect.origin.y - font.ascender) : (rect.origin.y - (font.leading - font.descender));
            drawn = attributedText(self, c, NSMakePoint(rect.origin.x, originY), NO, rect.size.width);
        }
    } @finally {
        [c restoreGraphicsState];
    }
    if ([context isKindOfClass:NSStringDrawingContext.class])
        [context mineSetTotalBounds:NSMakeRect(0, 0, drawn.width, drawn.height)];
}
@end
@implementation NSMutableAttributedString (NSScriptingTextSuite)
- (void)mineChangeScript:(NSInteger)n range:(NSRange)range {
    [self enumerateAttribute:NSSuperscriptAttributeName
                     inRange:range
                     options:0
                  usingBlock:^(id value, NSRange r, BOOL *stop) {
                    NSInteger level = [value integerValue] + n;
                    if (level)
                        [self addAttribute:NSSuperscriptAttributeName value:@(level) range:r];
                    else
                        [self removeAttribute:NSSuperscriptAttributeName range:r];
                  }];
}
- (void)superscriptRange:(NSRange)r {
    [self mineChangeScript:1 range:r];
}
- (void)subscriptRange:(NSRange)r {
    [self mineChangeScript:-1 range:r];
}
- (void)unscriptRange:(NSRange)r {
    [self removeAttribute:NSSuperscriptAttributeName range:r];
}
@end
