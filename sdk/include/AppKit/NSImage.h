/* SPDX-License-Identifier: MIT */
#pragma once
#import <Foundation/Foundation.h>
#import <AppKit/NSFont.h>
#include <CoreGraphics/CGImage.h>
typedef NSInteger NSImageResizingMode;
/* Intel macOS ABI; these differ from the newer arm64 AppKit constants. */
enum { NSImageResizingModeStretch=0,NSImageResizingModeTile=1 };
typedef NS_ENUM(NSUInteger, NSCompositingOperation) {
       NSCompositeClear = 0, NSCompositeCopy = 1, NSCompositeSourceOver = 2,
       NSCompositeSourceIn, NSCompositeSourceOut, NSCompositeSourceAtop, NSCompositeDestinationOver,
       NSCompositeDestinationIn, NSCompositeDestinationOut, NSCompositeDestinationAtop, NSCompositeXOR,
       NSCompositePlusDarker, NSCompositeHighlight, NSCompositePlusLighter };
@class NSGraphicsContext, NSImageRep, NSImageSymbolConfiguration;
typedef enum NSImageSymbolScale : NSInteger {
    NSImageSymbolScaleSmall = 1,
    NSImageSymbolScaleMedium = 2,
    NSImageSymbolScaleLarge = 3
} NSImageSymbolScale;
@interface NSImageSymbolConfiguration : NSObject <NSCopying, NSSecureCoding>
+ (instancetype)configurationWithPointSize:(CGFloat)pointSize weight:(NSFontWeight)weight
    scale:(NSImageSymbolScale)scale;
+ (instancetype)configurationWithPointSize:(CGFloat)pointSize weight:(NSFontWeight)weight;
+ (instancetype)configurationWithScale:(NSImageSymbolScale)scale;
- (instancetype)configurationByApplyingConfiguration:(NSImageSymbolConfiguration *)configuration;
@end
typedef NSString *NSImageHintKey;
FOUNDATION_EXPORT NSImageHintKey const NSImageHintCTM;
FOUNDATION_EXPORT NSImageHintKey const NSImageHintInterpolation;
typedef NSUInteger NSImageInterpolation;
enum { NSImageInterpolationDefault=0,NSImageInterpolationNone=1,NSImageInterpolationLow=2,
       NSImageInterpolationHigh=3,NSImageInterpolationMedium=4 };
FOUNDATION_EXPORT NSString *const NSImageNameActionTemplate, *const NSImageNameApplicationIcon,
    *const NSImageNameCaution, *const NSImageNameGoLeftTemplate, *const NSImageNameGoRightTemplate,
    *const NSImageNameInfo, *const NSImageNameMultipleDocuments, *const NSImageNameQuickLookTemplate,
    *const NSImageNameRevealFreestandingTemplate, *const NSImageNameSmartBadgeTemplate,
    *const NSImageNameTouchBarAudioOutputVolumeHighTemplate, *const NSImageNameTouchBarAudioOutputVolumeLowTemplate,
    *const NSImageNameTouchBarAudioOutputVolumeMediumTemplate, *const NSImageNameTouchBarFastForwardTemplate,
    *const NSImageNameTouchBarFavoriteOffTemplate, *const NSImageNameTouchBarFavoriteOnTemplate,
    *const NSImageNameTouchBarGetInfoTemplate, *const NSImageNameTouchBarPauseTemplate,
    *const NSImageNameTouchBarPlayTemplate, *const NSImageNameTouchBarRewindTemplate;
FOUNDATION_EXPORT NSString *const NSImageNameAddTemplate, *const NSImageNameRemoveTemplate,
    *const NSImageNameLockLockedTemplate, *const NSImageNameLockUnlockedTemplate,
    *const NSImageNameStatusAvailable, *const NSImageNameStatusNone,
    *const NSImageNameStatusPartiallyAvailable, *const NSImageNameStatusUnavailable;
@interface NSImage : NSObject <NSCopying>
+ (instancetype)imageNamed:(NSString *)name;
+ (instancetype)imageWithSystemSymbolName:(NSString *)name accessibilityDescription:(NSString *)description;
- (instancetype _Nullable)imageWithSymbolConfiguration:(NSImageSymbolConfiguration * _Nonnull)configuration;
+ (instancetype)imageWithSize:(NSSize)size flipped:(BOOL)flipped drawingHandler:(BOOL (^)(NSRect))handler;
- (instancetype)initWithSize:(NSSize)size;
- (instancetype _Nonnull)initWithMineImageLiteralResourceName:(NSString * _Nonnull)name
    __attribute__((swift_name("init(mineImageLiteralResourceName:)")));
- (instancetype)initWithData:(NSData *)data;
- (instancetype)initWithCGImage:(CGImageRef)image size:(NSSize)size;
- (instancetype)initWithCoder:(NSCoder *)coder;
- (instancetype)initWithContentsOfFile:(NSString *)path;
- (instancetype)initByReferencingFile:(NSString *)path;
- (instancetype)initWithContentsOfURL:(NSURL *)url;
@property NSSize size;
- (NSString *)name;
- (BOOL)setName:(NSString *)name;
@property(nonatomic) NSEdgeInsets capInsets;
@property(nonatomic) NSImageResizingMode resizingMode;
- (BOOL)isTemplate;
- (void)setTemplate:(BOOL)value;
@property(readonly, getter=isValid) BOOL valid;
@property(readonly, copy) NSArray<NSImageRep *> *representations;
- (NSImageRep *)bestRepresentationForRect:(NSRect)rect context:(NSGraphicsContext *)context hints:(NSDictionary *)hints;
- (BOOL)hitTestRect:(NSRect)testRect withImageDestinationRect:(NSRect)imageRect
            context:(nullable NSGraphicsContext *)context hints:(nullable NSDictionary<NSImageHintKey, id> *)hints flipped:(BOOL)flipped;
- (void)addRepresentation:(NSImageRep *)representation;
- (void)addRepresentations:(NSArray<NSImageRep *> *)representations;
- (void)removeRepresentation:(NSImageRep *)representation;
- (void)lockFocus;
- (void)lockFocusFlipped:(BOOL)flipped;
- (void)unlockFocus;
- (void)recache;
- (NSData *)TIFFRepresentation;
- (CGImageRef)CGImageForProposedRect:(NSRect *)rect context:(NSGraphicsContext *)context hints:(NSDictionary *)hints;
- (CGFloat)recommendedLayerContentsScale:(CGFloat)preferredScale;
- (id)layerContentsForContentsScale:(CGFloat)scale;
- (void)drawInRect:(NSRect)rect;
- (void)drawAtPoint:(NSPoint)point fromRect:(NSRect)source operation:(NSCompositingOperation)operation fraction:(CGFloat)fraction;
- (void)drawInRect:(NSRect)rect fromRect:(NSRect)source operation:(NSCompositingOperation)operation fraction:(CGFloat)fraction;
- (void)drawInRect:(NSRect)rect fromRect:(NSRect)source operation:(NSCompositingOperation)operation fraction:(CGFloat)fraction respectFlipped:(BOOL)flipped hints:(NSDictionary *)hints;
@end

@interface NSBundle (NSImageResourceLoading)
- (NSImage *)imageForResource:(NSString *)name;
- (NSString *)pathForImageResource:(NSString *)name;
- (NSURL *)URLForImageResource:(NSString *)name;
@end
