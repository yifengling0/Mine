/* SPDX-License-Identifier: MIT -- independently authored imported CoreText API surface. */
#pragma once
#include <CoreFoundation/CoreFoundation.h>
#include <CoreFoundation/CFAttributedString.h>
#include <CoreGraphics/CoreGraphics.h>
#include <stdbool.h>
typedef const struct __CTFont *CTFontRef;
typedef const struct __CTFontDescriptor *CTFontDescriptorRef;
typedef const struct __CTFontCollection *CTFontCollectionRef;
typedef const struct __CTTypesetter *CTTypesetterRef;
typedef const struct __CTLine *CTLineRef;
typedef const struct __CTRun *CTRunRef;
typedef const struct __CTRunDelegate *CTRunDelegateRef;
typedef void (*CTRunDelegateDeallocateCallback)(void *);
typedef CGFloat (*CTRunDelegateGetAscentCallback)(void *);
typedef CGFloat (*CTRunDelegateGetDescentCallback)(void *);
typedef CGFloat (*CTRunDelegateGetWidthCallback)(void *);
typedef struct {
    CFIndex version;
    CTRunDelegateDeallocateCallback dealloc;
    CTRunDelegateGetAscentCallback getAscent;
    CTRunDelegateGetDescentCallback getDescent;
    CTRunDelegateGetWidthCallback getWidth;
} CTRunDelegateCallbacks;
enum { kCTRunDelegateVersion1 = 1, kCTRunDelegateCurrentVersion = kCTRunDelegateVersion1 };
typedef const struct __CTFrame *CTFrameRef;
typedef const struct __CTFramesetter *CTFramesetterRef;
typedef const struct __CTParagraphStyle *CTParagraphStyleRef;
typedef const struct __CTTextTab *CTTextTabRef;
typedef uint32_t CTParagraphStyleSpecifier, CTFrameProgression;
typedef uint8_t CTTextAlignment, CTLineBreakMode;
typedef uint32_t CTLineTruncationType;
enum { kCTLineTruncationStart, kCTLineTruncationEnd, kCTLineTruncationMiddle };
typedef int8_t CTWritingDirection;
typedef CFOptionFlags CTLineBoundsOptions;
typedef struct { CTParagraphStyleSpecifier spec; size_t valueSize; const void *value; } CTParagraphStyleSetting;
enum {
    kCTTextAlignmentLeft, kCTTextAlignmentRight, kCTTextAlignmentCenter, kCTTextAlignmentJustified, kCTTextAlignmentNatural
};
enum {
    kCTLineBreakByWordWrapping, kCTLineBreakByCharWrapping, kCTLineBreakByClipping,
    kCTLineBreakByTruncatingHead, kCTLineBreakByTruncatingTail, kCTLineBreakByTruncatingMiddle
};
enum { kCTWritingDirectionNatural=-1, kCTWritingDirectionLeftToRight=0, kCTWritingDirectionRightToLeft=1 };
enum {
    kCTParagraphStyleSpecifierAlignment, kCTParagraphStyleSpecifierFirstLineHeadIndent, kCTParagraphStyleSpecifierHeadIndent,
    kCTParagraphStyleSpecifierTailIndent, kCTParagraphStyleSpecifierTabStops, kCTParagraphStyleSpecifierDefaultTabInterval,
    kCTParagraphStyleSpecifierLineBreakMode, kCTParagraphStyleSpecifierLineHeightMultiple, kCTParagraphStyleSpecifierMaximumLineHeight,
    kCTParagraphStyleSpecifierMinimumLineHeight, kCTParagraphStyleSpecifierLineSpacing, kCTParagraphStyleSpecifierParagraphSpacing,
    kCTParagraphStyleSpecifierParagraphSpacingBefore, kCTParagraphStyleSpecifierBaseWritingDirection, kCTParagraphStyleSpecifierMaximumLineSpacing,
    kCTParagraphStyleSpecifierMinimumLineSpacing, kCTParagraphStyleSpecifierLineSpacingAdjustment,
    kCTParagraphStyleSpecifierLineBoundsOptions, kCTParagraphStyleSpecifierCount
};
typedef uint32_t CTFontTableTag,CTFontTableOptions,CTRunStatus,CTFontOrientation;
typedef uint32_t CTFontSymbolicTraits;
enum {kCTFontItalicTrait=1u,kCTFontBoldTrait=2u,kCTFontMonoSpaceTrait=1u<<10};
typedef int32_t CTFontUIFontType;
enum {kCTFontOrientationDefault=0,kCTFontOrientationHorizontal=1,kCTFontOrientationVertical=2};
enum {
    kCTFontUIFontUser, kCTFontUIFontUserFixedPitch, kCTFontUIFontSystem, kCTFontUIFontEmphasizedSystem,
    kCTFontUIFontSmallSystem, kCTFontUIFontSmallEmphasizedSystem,
    kCTFontUIFontMiniSystem, kCTFontUIFontMiniEmphasizedSystem,
    kCTFontUIFontViews, kCTFontUIFontApplication, kCTFontUIFontLabel,
    kCTFontUIFontMenuTitle, kCTFontUIFontMenuItem, kCTFontUIFontMenuItemMark, kCTFontUIFontMenuItemCmdKey,
    kCTFontUIFontWindowTitle, kCTFontUIFontPushButton, kCTFontUIFontUtilityWindowTitle,
    kCTFontUIFontAlertHeader, kCTFontUIFontSystemDetail, kCTFontUIFontEmphasizedSystemDetail,
    kCTFontUIFontToolbar, kCTFontUIFontSmallToolbar, kCTFontUIFontMessage, kCTFontUIFontPalette,
    kCTFontUIFontToolTip, kCTFontUIFontControlContent,
};
#define kCTFontUIFontNone ((CTFontUIFontType)-1)
enum {kCTFontTableOptionNoOptions=0};
enum {kCTFontTableOptionExcludeSynthetic=1};
enum {kCTRunStatusNoStatus=0,kCTRunStatusRightToLeft=1,kCTRunStatusNonMonotonic=2,kCTRunStatusHasNonIdentityMatrix=4};
#ifdef __cplusplus
extern "C" {
#endif
extern const CFStringRef kCTFontPriorityAttribute, kCTFontManagerRegisteredFontsChangedNotification;
extern const CFStringRef kCTFontWidthTrait,kCTFontFormatAttribute,kCTFontVariationAxisDefaultValueKey,kCTFontVariationAxisIdentifierKey,kCTFontFamilyNameKey,kCTFontVariationAxisMaximumValueKey,kCTFontVariationAxisMinimumValueKey,kCTLanguageAttributeName,kCTFontOpenTypeFeatureValue,kCTFontOpenTypeFeatureTag;
extern const CFStringRef kCTFontVariationAxesAttribute,kCTFontVariationAxisNameKey;
extern const CFStringRef kCTFontAttributeName,kCTFontCascadeListAttribute,kCTFontDisplayNameAttribute,
    kCTFontFamilyNameAttribute,kCTFontFeatureSelectorIdentifierKey,kCTFontFeatureSettingsAttribute,
    kCTFontFeatureTypeIdentifierKey,kCTFontNameAttribute,kCTFontPostScriptNameKey,kCTFontSlantTrait,
    kCTFontTraitsAttribute,kCTFontURLAttribute,kCTFontVariationAttribute,kCTFontWeightTrait,
    kCTForegroundColorAttributeName,kCTStrokeColorAttributeName,kCTStrokeWidthAttributeName,
    kCTKernAttributeName,kCTLigatureAttributeName,kCTTypesetterOptionForcedEmbeddingLevel,kCTVerticalFormsAttributeName;
extern const CFStringRef kCTFontCopyrightNameKey,kCTFontUniqueNameKey,kCTFontFullNameKey,kCTFontStyleNameKey,kCTFontStyleNameAttribute,
    kCTFontSizeAttribute,kCTFontLanguagesAttribute,kCTFontSymbolicTrait;
extern const CFStringRef kCTFontFeatureTypeNameKey,kCTFontFeatureTypeSelectorsKey,kCTFontFeatureSelectorNameKey,
    kCTFontFeatureTypeExclusiveKey,kCTFontFeatureSelectorDefaultKey,kCTFontFeatureSelectorSettingKey;
extern const CFStringRef kCTForegroundColorFromContextAttributeName,kCTParagraphStyleAttributeName,kCTFramePathFillRuleAttributeName;
extern const CFStringRef kCTFrameProgressionAttributeName;
enum { kCTFrameProgressionTopToBottom, kCTFrameProgressionRightToLeft, kCTFrameProgressionLeftToRight };
enum { kCTFramePathFillEvenOdd, kCTFramePathFillWindingNumber };
CTFontDescriptorRef CTFontDescriptorCreateWithAttributes(CFDictionaryRef);
CTFontDescriptorRef CTFontDescriptorCreateWithNameAndSize(CFStringRef,CGFloat);
CTFontDescriptorRef CTFontDescriptorCreateCopyWithAttributes(CTFontDescriptorRef,CFDictionaryRef);
CTFontDescriptorRef CTFontDescriptorCreateCopyWithVariation(CTFontDescriptorRef,CFNumberRef,CGFloat);
CTFontDescriptorRef CTFontDescriptorCreateCopyWithFeature(CTFontDescriptorRef,CFNumberRef,CFNumberRef);
CTFontDescriptorRef CTFontDescriptorCreateMatchingFontDescriptor(CTFontDescriptorRef,CFSetRef);
CFArrayRef CTFontDescriptorCreateMatchingFontDescriptors(CTFontDescriptorRef,CFSetRef);
CFTypeRef CTFontDescriptorCopyAttribute(CTFontDescriptorRef,CFStringRef);
CFDictionaryRef CTFontDescriptorCopyAttributes(CTFontDescriptorRef);
CFTypeID CTFontDescriptorGetTypeID(void);
CTFontCollectionRef CTFontCollectionCreateWithFontDescriptors(CFArrayRef,CFDictionaryRef);
CFArrayRef CTFontCollectionCreateMatchingFontDescriptors(CTFontCollectionRef);
CFArrayRef CTFontCollectionCreateMatchingFontDescriptorsWithOptions(CTFontCollectionRef, CFDictionaryRef);
CFArrayRef CTFontCollectionCreateMatchingFontDescriptorsForFamily(CTFontCollectionRef, CFStringRef, CFDictionaryRef);
CFArrayRef CTFontManagerCopyAvailableFontFamilyNames(void);
CFArrayRef CTFontManagerCreateFontDescriptorsFromURL(CFURLRef);
CTFontDescriptorRef CTFontManagerCreateFontDescriptorFromData(CFDataRef);
typedef uint32_t CTFontManagerScope;
enum {
    kCTFontManagerScopeNone=0,
    kCTFontManagerScopeProcess=1,
    kCTFontManagerScopePersistent=2,
    kCTFontManagerScopeUser=2,
    kCTFontManagerScopeSession=3,
};
typedef CFIndex CTFontManagerError;
enum {
    kCTFontManagerErrorFileNotFound=101,
    kCTFontManagerErrorInsufficientPermissions=102,
    kCTFontManagerErrorUnrecognizedFormat=103,
    kCTFontManagerErrorInvalidFontData=104,
    kCTFontManagerErrorAlreadyRegistered=105,
    kCTFontManagerErrorNotRegistered=201,
    kCTFontManagerErrorInUse=202,
    kCTFontManagerErrorRegistrationFailed=301,
    kCTFontManagerErrorDuplicatedName=305,
    kCTFontManagerErrorInvalidFilePath=306,
    kCTFontManagerErrorUnsupportedScope=307,
};
extern const CFStringRef kCTFontManagerErrorDomain;
extern const CFStringRef kCTFontManagerErrorFontURLsKey;
bool CTFontManagerRegisterFontsForURL(CFURLRef,CTFontManagerScope,CFErrorRef *error);
bool CTFontManagerUnregisterFontsForURL(CFURLRef,CTFontManagerScope,CFErrorRef *error);
#if __BLOCKS__
void CTFontManagerRegisterFontURLs(CFArrayRef,CTFontManagerScope,bool,bool (^)(CFArrayRef,bool));
#endif
CTFontRef CTFontCreateWithName(CFStringRef,CGFloat,const CGAffineTransform *);
CTFontRef CTFontCreateWithFontDescriptor(CTFontDescriptorRef,CGFloat,const CGAffineTransform *);
CTFontRef CTFontCreateWithGraphicsFont(CGFontRef,CGFloat,const CGAffineTransform *,CTFontDescriptorRef);
CTFontRef CTFontCreateCopyWithAttributes(CTFontRef,CGFloat,const CGAffineTransform *,CTFontDescriptorRef);
CTFontRef CTFontCreateUIFontForLanguage(CTFontUIFontType,CGFloat,CFStringRef);
CTFontRef CTFontCreateForString(CTFontRef,CFStringRef,CFRange);
CTFontRef CTFontCreateForStringWithLanguage(CTFontRef,CFStringRef,CFRange,CFStringRef language);
CFTypeRef CTFontCopyAttribute(CTFontRef,CFStringRef);
CFTypeID CTFontGetTypeID(void);
CFArrayRef CTFontCopyFeatures(CTFontRef);
CFStringRef CTFontCopyFamilyName(CTFontRef);
CFStringRef CTFontCopyFullName(CTFontRef);
CFStringRef CTFontCopyPostScriptName(CTFontRef);
CFDictionaryRef CTFontCopyTraits(CTFontRef);
CFStringRef CTFontCopyName(CTFontRef,CFStringRef);
CFStringRef CTFontCopyLocalizedName(CTFontRef,CFStringRef,CFStringRef *actualLanguage);
CTFontDescriptorRef CTFontCopyFontDescriptor(CTFontRef);
CFDataRef CTFontCopyTable(CTFontRef,CTFontTableTag,CTFontTableOptions);
CFDictionaryRef CTFontCopyVariation(CTFontRef);
CFArrayRef CTFontCopyVariationAxes(CTFontRef);
CFArrayRef CTFontCopyAvailableTables(CTFontRef,CTFontTableOptions);
CGFontRef CTFontCopyGraphicsFont(CTFontRef,CTFontDescriptorRef *);
CGFloat CTFontGetSize(CTFontRef);
CGFloat CTFontGetAscent(CTFontRef);
CGFloat CTFontGetDescent(CTFontRef);
CGFloat CTFontGetLeading(CTFontRef);
CGFloat CTFontGetXHeight(CTFontRef);
CGFloat CTFontGetCapHeight(CTFontRef);
CGFloat CTFontGetUnderlinePosition(CTFontRef);
CGFloat CTFontGetUnderlineThickness(CTFontRef);
CGFloat CTFontGetSlantAngle(CTFontRef);
CGRect CTFontGetBoundingBox(CTFontRef);
uint32_t CTFontGetUnitsPerEm(CTFontRef);
CTFontSymbolicTraits CTFontGetSymbolicTraits(CTFontRef);
void CTFontDrawGlyphs(CTFontRef,const CGGlyph *,const CGPoint *,size_t,CGContextRef);
CFArrayRef CTFontCopyDefaultCascadeListForLanguages(CTFontRef,CFArrayRef);
bool CTFontGetGlyphsForCharacters(CTFontRef,const UniChar *,CGGlyph *,CFIndex);
CGGlyph CTFontGetGlyphWithName(CTFontRef,CFStringRef);
double CTFontGetAdvancesForGlyphs(CTFontRef,CTFontOrientation,const CGGlyph *,CGSize *,CFIndex);
CGRect CTFontGetBoundingRectsForGlyphs(CTFontRef,CTFontOrientation,const CGGlyph *,CGRect *,CFIndex);
void CTFontGetVerticalTranslationsForGlyphs(CTFontRef,const CGGlyph *,CGSize *,CFIndex);
CGPathRef CTFontCreatePathForGlyph(CTFontRef,CGGlyph,const CGAffineTransform *);
uint32_t CTGetCoreTextVersion(void);
CTTypesetterRef CTTypesetterCreateWithAttributedString(CFAttributedStringRef);
CTLineRef CTLineCreateWithAttributedString(CFAttributedStringRef);
CTLineRef CTLineCreateTruncatedLine(CTLineRef,double,CTLineTruncationType,CTLineRef);
CTTypesetterRef CTTypesetterCreateWithAttributedStringAndOptions(CFAttributedStringRef,CFDictionaryRef);
CTLineRef CTTypesetterCreateLine(CTTypesetterRef,CFRange);
void CTLineDraw(CTLineRef,CGContextRef);
CGRect CTLineGetImageBounds(CTLineRef,CGContextRef);
double CTLineGetTypographicBounds(CTLineRef,CGFloat *,CGFloat *,CGFloat *);
CFIndex CTLineGetGlyphCount(CTLineRef);
CFArrayRef CTLineGetGlyphRuns(CTLineRef);
double CTLineGetTrailingWhitespaceWidth(CTLineRef);
CFRange CTLineGetStringRange(CTLineRef);
CGFloat CTLineGetOffsetForStringIndex(CTLineRef,CFIndex,CGFloat *);
CFIndex CTLineGetStringIndexForPosition(CTLineRef,CGPoint);
double CTLineGetPenOffsetForFlush(CTLineRef,CGFloat,double);
CTParagraphStyleRef CTParagraphStyleCreate(const CTParagraphStyleSetting *,size_t);
CTParagraphStyleRef CTParagraphStyleCreateCopy(CTParagraphStyleRef);
CFTypeID CTParagraphStyleGetTypeID(void);
bool CTParagraphStyleGetValueForSpecifier(CTParagraphStyleRef,CTParagraphStyleSpecifier,size_t,void *);
CTTextTabRef CTTextTabCreate(CTTextAlignment,double,CFDictionaryRef);
CTTextAlignment CTTextTabGetAlignment(CTTextTabRef);
double CTTextTabGetLocation(CTTextTabRef);
CFDictionaryRef CTTextTabGetOptions(CTTextTabRef);
CTFramesetterRef CTFramesetterCreateWithAttributedString(CFAttributedStringRef);
CTTypesetterRef CTFramesetterGetTypesetter(CTFramesetterRef);
CTFrameRef CTFramesetterCreateFrame(CTFramesetterRef,CFRange,CGPathRef,CFDictionaryRef);
CGSize CTFramesetterSuggestFrameSizeWithConstraints(CTFramesetterRef,CFRange,CFDictionaryRef,CGSize,CFRange *fitRange);
CFArrayRef CTFrameGetLines(CTFrameRef);
CFRange CTFrameGetStringRange(CTFrameRef);
CFRange CTFrameGetVisibleStringRange(CTFrameRef);
void CTFrameGetLineOrigins(CTFrameRef,CFRange,CGPoint *);
void CTFrameDraw(CTFrameRef,CGContextRef);
CFDictionaryRef CTRunGetAttributes(CTRunRef);
CFTypeID CTRunGetTypeID(void);
CFTypeID CTRunDelegateGetTypeID(void);
CTRunDelegateRef CTRunDelegateCreate(const CTRunDelegateCallbacks *, void *);
void *CTRunDelegateGetRefCon(CTRunDelegateRef);
extern const CFStringRef kCTRunDelegateAttributeName;
CFIndex CTRunGetGlyphCount(CTRunRef);
const CGGlyph *CTRunGetGlyphsPtr(CTRunRef);
void CTRunGetGlyphs(CTRunRef,CFRange,CGGlyph *);
const CGSize *CTRunGetAdvancesPtr(CTRunRef);
void CTRunGetAdvances(CTRunRef,CFRange,CGSize *);
void CTRunDraw(CTRunRef,CGContextRef,CFRange);
CGRect CTRunGetImageBounds(CTRunRef,CGContextRef,CFRange);
const CGPoint *CTRunGetPositionsPtr(CTRunRef);
void CTRunGetPositions(CTRunRef,CFRange,CGPoint *);
const CFIndex *CTRunGetStringIndicesPtr(CTRunRef);
void CTRunGetStringIndices(CTRunRef,CFRange,CFIndex *);
CTRunStatus CTRunGetStatus(CTRunRef);
CFRange CTRunGetStringRange(CTRunRef);
double CTRunGetTypographicBounds(CTRunRef,CFRange,CGFloat *,CGFloat *,CGFloat *);
extern const CFStringRef kCTFontCharacterSetAttribute, kCTFontCollectionRemoveDuplicatesOption;
#ifdef __cplusplus
}
#endif

