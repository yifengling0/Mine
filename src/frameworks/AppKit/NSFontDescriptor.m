/* SPDX-License-Identifier: MIT */
#import "../Foundation/FoundationPrivate.h"
#import "MineFontDescriptor.h"
#import <AppKit/NSFont.h>
#include <math.h>

#define FONT_KEY(name) NSString *const name = @#name
NSFontTextStyle const NSFontTextStyleBody = @"UICTFontTextStyleBody";
FONT_KEY(NSFontFamilyAttribute);
FONT_KEY(NSFontNameAttribute);
FONT_KEY(NSFontFaceAttribute);
FONT_KEY(NSFontVisibleNameAttribute);
FONT_KEY(NSFontSizeAttribute);
FONT_KEY(NSFontMatrixAttribute);
FONT_KEY(NSFontVariationAttribute);
FONT_KEY(NSFontCharacterSetAttribute);
FONT_KEY(NSFontCascadeListAttribute);
FONT_KEY(NSFontTraitsAttribute);
FONT_KEY(NSFontFeatureSettingsAttribute);
FONT_KEY(NSFontFixedAdvanceAttribute);
FONT_KEY(NSFontTextStyleAttribute);
FONT_KEY(NSFontSymbolicTrait);
FONT_KEY(NSFontWeightTrait);
FONT_KEY(NSFontWidthTrait);
FONT_KEY(NSFontSlantTrait);
FONT_KEY(NSFontFeatureTypeIdentifierKey);
FONT_KEY(NSFontFeatureSelectorIdentifierKey);
FONT_KEY(NSFontDescriptorSystemDesignDefault);
FONT_KEY(NSFontDescriptorSystemDesignMonospaced);
FONT_KEY(NSFontDescriptorSystemDesignRounded);
FONT_KEY(NSFontDescriptorSystemDesignSerif);
#undef FONT_KEY

typedef struct { NSString *const *app; const CFStringRef *ct; } FontKey;
static const FontKey fontKeys[] = {
    {&NSFontFamilyAttribute,&kCTFontFamilyNameAttribute}, {&NSFontNameAttribute,&kCTFontNameAttribute},
    {&NSFontFaceAttribute,&kCTFontStyleNameAttribute}, {&NSFontVisibleNameAttribute,&kCTFontDisplayNameAttribute},
    {&NSFontSizeAttribute,&kCTFontSizeAttribute}, {&NSFontVariationAttribute,&kCTFontVariationAttribute},
    {&NSFontCharacterSetAttribute,&kCTFontCharacterSetAttribute}, {&NSFontCascadeListAttribute,&kCTFontCascadeListAttribute},
    {&NSFontTraitsAttribute,&kCTFontTraitsAttribute}, {&NSFontFeatureSettingsAttribute,&kCTFontFeatureSettingsAttribute},
    {&NSFontSymbolicTrait,&kCTFontSymbolicTrait}, {&NSFontWeightTrait,&kCTFontWeightTrait},
    {&NSFontWidthTrait,&kCTFontWidthTrait}, {&NSFontSlantTrait,&kCTFontSlantTrait},
    {&NSFontFeatureTypeIdentifierKey,&kCTFontFeatureTypeIdentifierKey},
    {&NSFontFeatureSelectorIdentifierKey,&kCTFontFeatureSelectorIdentifierKey}
};

static NSString *mappedKey(NSString *key, BOOL toCoreText) {
    for (NSUInteger i = 0; i < sizeof(fontKeys)/sizeof(fontKeys[0]); ++i) {
        NSString *app = *fontKeys[i].app;
        NSString *ct = (NSString *)*fontKeys[i].ct;
        if ([key isEqual:toCoreText ? app : ct]) return toCoreText ? ct : app;
    }
    return key;
}

static id mappedValue(id object, BOOL toCoreText) {
    if ([object isKindOfClass:NSDictionary.class]) {
        NSMutableDictionary *result = [NSMutableDictionary dictionaryWithCapacity:[object count]];
        for (id key in object) result[mappedKey(key,toCoreText)] = mappedValue([object objectForKey:key],toCoreText);
        return [[result copy] autorelease];
    }
    if ([object isKindOfClass:NSArray.class]) {
        NSMutableArray *result = [NSMutableArray arrayWithCapacity:[object count]];
        for (id item in object) [result addObject:mappedValue(item,toCoreText)];
        return [[result copy] autorelease];
    }
    if (toCoreText && [object isKindOfClass:NSFontDescriptor.class])
        return (id)[object mineCoreTextDescriptor];
    if (!toCoreText && CFGetTypeID((CFTypeRef)object) == CTFontDescriptorGetTypeID())
        return [[[NSFontDescriptor alloc] mineInitWithCoreTextDescriptor:(CTFontDescriptorRef)object] autorelease];
    if ([object conformsToProtocol:@protocol(NSCopying)]) return [[object copy] autorelease];
    return object;
}

static NSSet *mappedKeys(NSSet *keys) {
    if (!keys) return nil;
    NSMutableSet *result = [NSMutableSet setWithCapacity:keys.count];
    for (id key in keys) [result addObject:mappedKey(key,YES)];
    return result;
}

@implementation NSFontDescriptor {
    NSDictionary *_attributes;
    CTFontDescriptorRef _descriptor;
}
+ (instancetype)fontDescriptorWithFontAttributes:(NSDictionary *)attributes {
    return [[[self alloc] initWithFontAttributes:attributes] autorelease];
}
+ (instancetype)fontDescriptorWithName:(NSString *)name size:(CGFloat)size {
    if (![name isKindOfClass:NSString.class] || !name.length || !isfinite(size) || size < 0) return nil;
    return [self fontDescriptorWithFontAttributes:@{NSFontNameAttribute:name,NSFontSizeAttribute:@(size)}];
}
+ (instancetype)fontDescriptorWithName:(NSString *)name matrix:(NSAffineTransform *)matrix {
    if (![name isKindOfClass:NSString.class] || !name.length || ![matrix isKindOfClass:NSAffineTransform.class]) return nil;
    return [self fontDescriptorWithFontAttributes:@{NSFontNameAttribute:name,NSFontMatrixAttribute:matrix}];
}
- (instancetype)init { return [self initWithFontAttributes:nil]; }
- (instancetype)initWithFontAttributes:(NSDictionary *)attributes {
    if (attributes && ![attributes isKindOfClass:NSDictionary.class]) { [self release]; return nil; }
    if ((self = [super init])) {
        NSDictionary *core = mappedValue(attributes ?: @{},YES);
        _descriptor = CTFontDescriptorCreateWithAttributes((CFDictionaryRef)core);
        if (!_descriptor) { [self release]; return nil; }
        _attributes = [mappedValue(core,NO) retain];
    }
    return self;
}
- (instancetype)mineInitWithCoreTextDescriptor:(CTFontDescriptorRef)descriptor {
    if (!descriptor) { [self release]; return nil; }
    if ((self = [super init])) {
        _descriptor = (CTFontDescriptorRef)CFRetain(descriptor);
        NSDictionary *core = [(id)CTFontDescriptorCopyAttributes(descriptor) autorelease];
        _attributes = [mappedValue(core,NO) retain];
    }
    return self;
}
- (CTFontDescriptorRef)mineCoreTextDescriptor { return _descriptor; }
- (NSDictionary *)fontAttributes { return mappedValue(_attributes,NO); }
- (id)objectForKey:(NSString *)key {
    id value = _attributes[key];
    if (value) return mappedValue(value,NO);
    value = [(id)CTFontDescriptorCopyAttribute(_descriptor,(CFStringRef)mappedKey(key,YES)) autorelease];
    return value ? mappedValue(value,NO) : nil;
}
- (NSString *)postscriptName {
    id value = [self objectForKey:NSFontNameAttribute];
    return [value isKindOfClass:NSString.class] ? value : nil;
}
- (CGFloat)pointSize { return [[self objectForKey:NSFontSizeAttribute] doubleValue]; }
- (NSAffineTransform *)matrix {
    id value = [self objectForKey:NSFontMatrixAttribute];
    return [value isKindOfClass:NSAffineTransform.class] ? value : nil;
}
- (NSFontSymbolicTraits)symbolicTraits {
    NSDictionary *traits = mappedValue([(id)CTFontDescriptorCopyAttribute(_descriptor,kCTFontTraitsAttribute) autorelease],NO);
    return [traits isKindOfClass:NSDictionary.class] ? [traits[NSFontSymbolicTrait] unsignedIntValue] : 0;
}
- (instancetype)fontDescriptorByAddingAttributes:(NSDictionary *)attributes {
    if (!attributes.count) return [[self retain] autorelease];
    if (![attributes isKindOfClass:NSDictionary.class]) return nil;
    CTFontDescriptorRef updated = CTFontDescriptorCreateCopyWithAttributes(_descriptor,(CFDictionaryRef)mappedValue(attributes,YES));
    id result = [[[[self class] alloc] mineInitWithCoreTextDescriptor:updated] autorelease];
    if (updated) CFRelease(updated);
    return result;
}
- (instancetype)fontDescriptorWithSize:(CGFloat)size {
    return isfinite(size) && size >= 0 ? [self fontDescriptorByAddingAttributes:@{NSFontSizeAttribute:@(size)}] : nil;
}
- (instancetype)fontDescriptorWithMatrix:(NSAffineTransform *)matrix {
    return [matrix isKindOfClass:NSAffineTransform.class] ? [self fontDescriptorByAddingAttributes:@{NSFontMatrixAttribute:matrix}] : nil;
}
- (instancetype)mineWithIdentity:(NSDictionary *)identity {
    NSMutableDictionary *attributes = [_attributes mutableCopy];
    [attributes removeObjectsForKeys:@[NSFontNameAttribute,NSFontVisibleNameAttribute,(id)kCTFontURLAttribute]];
    [attributes addEntriesFromDictionary:identity];
    id result = [[self class] fontDescriptorWithFontAttributes:attributes];
    [attributes release];
    return result;
}
- (instancetype)fontDescriptorWithFamily:(NSString *)family {
    if (![family isKindOfClass:NSString.class] || !family.length) return nil;
    NSMutableDictionary *attributes = [_attributes mutableCopy];
    [attributes removeObjectsForKeys:@[NSFontNameAttribute,NSFontVisibleNameAttribute,NSFontFaceAttribute,(id)kCTFontURLAttribute]];
    attributes[NSFontFamilyAttribute] = family;
    id result = [[self class] fontDescriptorWithFontAttributes:attributes];
    [attributes release];
    return result;
}
- (instancetype)fontDescriptorWithFace:(NSString *)face {
    if (![face isKindOfClass:NSString.class] || !face.length) return nil;
    NSString *family = [self objectForKey:NSFontFamilyAttribute];
    return [self mineWithIdentity:family ? @{NSFontFamilyAttribute:family,NSFontFaceAttribute:face} : @{NSFontFaceAttribute:face}];
}
- (instancetype)fontDescriptorWithDesign:(NSFontDescriptorSystemDesign)design {
    NSDictionary *traits = [self objectForKey:NSFontTraitsAttribute];
    NSNumber *weight = traits[NSFontWeightTrait];
    CGFloat size = self.pointSize;
    NSArray<NSString *> *families;
    if ([design isEqual:NSFontDescriptorSystemDesignRounded]) {
        families = @[@".SF NS Rounded", @"SF Pro Rounded"];
    } else {
        NSFont *fallback;
        if ([design isEqual:NSFontDescriptorSystemDesignDefault])
            fallback = [NSFont systemFontOfSize:size weight:weight.doubleValue];
        else if ([design isEqual:NSFontDescriptorSystemDesignMonospaced])
            fallback = [NSFont userFixedPitchFontOfSize:size];
        else if ([design isEqual:NSFontDescriptorSystemDesignSerif])
            fallback = [NSFont fontWithName:@"Times" size:size];
        else
            return nil;
        NSArray *preferred = [design isEqual:NSFontDescriptorSystemDesignMonospaced] ? @[@".SF NS Mono", @"SF Mono"] :
                             [design isEqual:NSFontDescriptorSystemDesignSerif] ? @[@".New York", @"New York"] : @[];
        families = fallback.familyName.length ? [preferred arrayByAddingObject:fallback.familyName] : preferred;
    }
    NSMutableDictionary *attributes = [NSMutableDictionary dictionaryWithDictionary:_attributes];
    [attributes removeObjectsForKeys:@[NSFontNameAttribute, NSFontVisibleNameAttribute, NSFontFaceAttribute,
        NSFontVariationAttribute, NSFontCharacterSetAttribute, NSFontFixedAdvanceAttribute, (id)kCTFontURLAttribute]];
    for (NSString *family in families) {
        attributes[NSFontFamilyAttribute] = family;
        NSFontDescriptor *query = [[self class] fontDescriptorWithFontAttributes:attributes];
        NSFontDescriptor *match = [query matchingFontDescriptorWithMandatoryKeys:nil];
        if (!match) continue;
        if (!weight) return match;
        NSMutableDictionary *resolved = [NSMutableDictionary dictionaryWithDictionary:
            [match objectForKey:NSFontTraitsAttribute] ?: @{}];
        resolved[NSFontWeightTrait] = weight;
        return [match fontDescriptorByAddingAttributes:@{NSFontTraitsAttribute:resolved}];
    }
    return nil;
}
- (instancetype)fontDescriptorWithSymbolicTraits:(NSFontSymbolicTraits)traits {
    if ((traits & NSFontCondensedTrait) && (traits & NSFontExpandedTrait)) return nil;
    NSString *family = [self objectForKey:NSFontFamilyAttribute];
    NSMutableDictionary *attributes = [_attributes mutableCopy];
    [attributes removeObjectsForKeys:@[NSFontNameAttribute,NSFontVisibleNameAttribute,NSFontFaceAttribute,(id)kCTFontURLAttribute]];
    if (family) attributes[NSFontFamilyAttribute] = family;
    attributes[NSFontTraitsAttribute] = @{NSFontSymbolicTrait:@(traits),
        NSFontWeightTrait:@((traits & NSFontBoldTrait) ? .4 : 0.),
        NSFontSlantTrait:@((traits & NSFontItalicTrait) ? .2 : 0.)};
    NSFontDescriptor *candidate = [[self class] fontDescriptorWithFontAttributes:attributes];
    [attributes release];
    if (!candidate) return nil;
    NSFontDescriptor *resolved = [candidate matchingFontDescriptorWithMandatoryKeys:nil];
    NSFontSymbolicTraits visible = NSFontBoldTrait | NSFontItalicTrait | NSFontMonoSpaceTrait |
                                  NSFontCondensedTrait | NSFontExpandedTrait;
    return resolved && (resolved.symbolicTraits & visible) == (traits & visible) ? resolved : nil;
}
- (NSArray *)matchingFontDescriptorsWithMandatoryKeys:(NSSet *)keys {
    NSArray *matches = [(id)CTFontDescriptorCreateMatchingFontDescriptors(_descriptor,(CFSetRef)mappedKeys(keys)) autorelease];
    NSMutableArray *result = [NSMutableArray arrayWithCapacity:matches.count];
    for (id match in matches) {
        NSFontDescriptor *descriptor = [[[[self class] alloc] mineInitWithCoreTextDescriptor:(CTFontDescriptorRef)match] autorelease];
        if (descriptor) [result addObject:descriptor];
    }
    return [[result copy] autorelease];
}
- (NSFontDescriptor *)matchingFontDescriptorWithMandatoryKeys:(NSSet *)keys {
    CTFontDescriptorRef match = CTFontDescriptorCreateMatchingFontDescriptor(_descriptor,(CFSetRef)mappedKeys(keys));
    NSFontDescriptor *descriptor = [[[[self class] alloc] mineInitWithCoreTextDescriptor:match] autorelease];
    if (match) CFRelease(match);
    return descriptor;
}
- (NSUInteger)hash { return _attributes.hash; }
- (BOOL)isEqual:(id)object {
    return self == object || ([object isKindOfClass:NSFontDescriptor.class] && [_attributes isEqual:((NSFontDescriptor *)object)->_attributes]);
}
- (id)copyWithZone:(NSZone *)zone { return [self retain]; }
+ (BOOL)supportsSecureCoding { return YES; }
- (instancetype)initWithCoder:(NSCoder *)coder {
    if (!coder.allowsKeyedCoding) { [self release]; return nil; }
    NSSet *classes = [NSSet setWithArray:@[NSDictionary.class,NSArray.class,NSNumber.class,NSString.class,
                                          NSURL.class,NSData.class,NSValue.class,NSFontDescriptor.class,NSCharacterSet.class]];
    NSDictionary *attributes = [coder decodeObjectOfClasses:classes forKey:@"NSAttributes"];
    NSAffineTransform *matrix = nil;
    if ([coder decodeBoolForKey:@"NSHasFontMatrix"]) {
        NSAffineTransformStruct components = {[coder decodeDoubleForKey:@"NSM11"],[coder decodeDoubleForKey:@"NSM12"],
            [coder decodeDoubleForKey:@"NSM21"],[coder decodeDoubleForKey:@"NSM22"],
            [coder decodeDoubleForKey:@"NSTX"],[coder decodeDoubleForKey:@"NSTY"]};
        matrix = [NSAffineTransform transform];
        matrix.transformStruct = components;
    }
    if (!matrix) return [self initWithFontAttributes:attributes];
    NSMutableDictionary *values = [NSMutableDictionary dictionaryWithDictionary:attributes ?: @{}];
    values[NSFontMatrixAttribute] = matrix;
    return [self initWithFontAttributes:values];
}
- (void)encodeWithCoder:(NSCoder *)coder {
    if (!coder.allowsKeyedCoding) mineRaise(NSInvalidArchiveOperationException,@"Font descriptors require a keyed coder");
    NSMutableDictionary *attributes = [_attributes mutableCopy];
    NSAffineTransform *matrix = self.matrix;
    [attributes removeObjectForKey:NSFontMatrixAttribute];
    [coder encodeObject:attributes forKey:@"NSAttributes"];
    [attributes release];
    if (matrix) {
        NSAffineTransformStruct components = matrix.transformStruct;
        [coder encodeBool:YES forKey:@"NSHasFontMatrix"];
        [coder encodeDouble:components.m11 forKey:@"NSM11"];
        [coder encodeDouble:components.m12 forKey:@"NSM12"];
        [coder encodeDouble:components.m21 forKey:@"NSM21"];
        [coder encodeDouble:components.m22 forKey:@"NSM22"];
        [coder encodeDouble:components.tX forKey:@"NSTX"];
        [coder encodeDouble:components.tY forKey:@"NSTY"];
    }
}
- (void)dealloc {
    if (_descriptor) CFRelease(_descriptor);
    [_attributes release];
    [super dealloc];
}
@end
