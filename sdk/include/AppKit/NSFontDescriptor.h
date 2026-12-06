/* SPDX-License-Identifier: MIT */
#pragma once
#import <Foundation/Foundation.h>

typedef NSString *NSFontDescriptorAttributeName;
typedef NSString *NSFontTextStyle __attribute__((swift_wrapper(struct)));
FOUNDATION_EXPORT NSFontTextStyle const NSFontTextStyleBody;
typedef NSString *NSFontDescriptorTraitKey;
typedef NSString *NSFontDescriptorFeatureKey;
typedef NSString *NSFontDescriptorSystemDesign __attribute__((swift_wrapper(struct)));
typedef uint32_t NSFontSymbolicTraits;
enum {
    NSFontItalicTrait = 1u, NSFontBoldTrait = 2u,
    NSFontExpandedTrait = 1u << 5, NSFontCondensedTrait = 1u << 6,
    NSFontMonoSpaceTrait = 1u << 10, NSFontVerticalTrait = 1u << 11,
    NSFontUIOptimizedTrait = 1u << 12
};
FOUNDATION_EXPORT NSFontDescriptorAttributeName const NSFontFamilyAttribute, NSFontNameAttribute,
    NSFontFaceAttribute, NSFontVisibleNameAttribute, NSFontSizeAttribute, NSFontMatrixAttribute,
    NSFontVariationAttribute, NSFontCharacterSetAttribute, NSFontCascadeListAttribute,
    NSFontTraitsAttribute, NSFontFeatureSettingsAttribute, NSFontFixedAdvanceAttribute,
    NSFontTextStyleAttribute;
FOUNDATION_EXPORT NSFontDescriptorTraitKey const NSFontSymbolicTrait, NSFontWeightTrait, NSFontWidthTrait, NSFontSlantTrait;
FOUNDATION_EXPORT NSFontDescriptorFeatureKey const NSFontFeatureTypeIdentifierKey, NSFontFeatureSelectorIdentifierKey;
FOUNDATION_EXPORT NSFontDescriptorSystemDesign const NSFontDescriptorSystemDesignDefault,
    NSFontDescriptorSystemDesignMonospaced, NSFontDescriptorSystemDesignRounded, NSFontDescriptorSystemDesignSerif;

@interface NSFontDescriptor : NSObject <NSCopying, NSSecureCoding>
+ (instancetype)fontDescriptorWithFontAttributes:(NSDictionary<NSFontDescriptorAttributeName, id> *)attributes;
+ (instancetype)fontDescriptorWithName:(NSString *)name size:(CGFloat)size;
+ (instancetype)fontDescriptorWithName:(NSString *)name matrix:(NSAffineTransform *)matrix;
- (instancetype)initWithFontAttributes:(NSDictionary<NSFontDescriptorAttributeName, id> *)attributes;
@property(readonly, copy) NSDictionary<NSFontDescriptorAttributeName, id> *fontAttributes;
@property(readonly, copy) NSString *postscriptName;
@property(readonly) CGFloat pointSize;
@property(readonly, copy) NSAffineTransform *matrix;
@property(readonly) NSFontSymbolicTraits symbolicTraits;
- (id)objectForKey:(NSFontDescriptorAttributeName)key;
- (instancetype)fontDescriptorByAddingAttributes:(NSDictionary<NSFontDescriptorAttributeName, id> *)attributes;
- (instancetype)fontDescriptorWithFamily:(NSString *)family;
- (instancetype)fontDescriptorWithFace:(NSString *)face;
- (instancetype)fontDescriptorWithSize:(CGFloat)size;
- (instancetype)fontDescriptorWithMatrix:(NSAffineTransform *)matrix;
- (instancetype)fontDescriptorWithSymbolicTraits:(NSFontSymbolicTraits)traits;
- (instancetype _Nullable)fontDescriptorWithDesign:(NSFontDescriptorSystemDesign _Nonnull)design;
- (NSArray<NSFontDescriptor *> *)matchingFontDescriptorsWithMandatoryKeys:(NSSet<NSFontDescriptorAttributeName> *)keys;
- (NSFontDescriptor *)matchingFontDescriptorWithMandatoryKeys:(NSSet<NSFontDescriptorAttributeName> *)keys;
@end
