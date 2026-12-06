/* SPDX-License-Identifier: MIT */
#pragma once
#import <Foundation/Foundation.h>
#import <AppKit/NSColorSpace.h>
@class NSAppearance, NSImage;
typedef NSInteger NSColorType;
enum { NSColorTypeComponentBased=0,NSColorTypePattern=1,NSColorTypeCatalog=2 };
typedef NSUInteger NSControlTint;
enum { NSDefaultControlTint=0,NSBlueControlTint=1,NSGraphiteControlTint=6,NSClearControlTint=7 };
@interface NSColor : NSObject <NSCopying, NSSecureCoding>
+ (NSColor *)colorWithPatternImage:(NSImage *)image;
@property(readonly) NSImage *patternImage;
+ (NSColor *)colorWithCGColor:(CGColorRef)color;
+ (NSColor *)colorWithColorSpace:(NSColorSpace *)space components:(const CGFloat *)components count:(NSInteger)count;
+ (NSColor *)colorWithDeviceCyan:(CGFloat)cyan magenta:(CGFloat)magenta yellow:(CGFloat)yellow black:(CGFloat)black alpha:(CGFloat)alpha;
@property(readonly) NSColorType type;
@property(readonly,retain) NSColorSpace *colorSpace;
@property(readonly) CGColorRef CGColor;
@property(readonly) NSInteger numberOfComponents;
- (void)getComponents:(CGFloat *)components;
- (NSColor *)colorUsingColorSpace:(NSColorSpace *)space;
@property(readonly, copy) NSString *colorSpaceName;
@property(readonly, copy) NSString *catalogNameComponent, *colorNameComponent;
@property(readonly, copy) NSString *localizedCatalogNameComponent, *localizedColorNameComponent;
- (NSColor *)colorUsingColorSpaceName:(NSString *)name;
- (NSColor *)colorUsingColorSpaceName:(NSString *)name device:(NSDictionary *)device;
- (void)getWhite:(CGFloat *)white alpha:(CGFloat *)alpha;
- (void)getCyan:(CGFloat *)cyan magenta:(CGFloat *)magenta yellow:(CGFloat *)yellow black:(CGFloat *)black alpha:(CGFloat *)alpha;
+ (NSControlTint)currentControlTint;
- (instancetype)initWithCoder:(NSCoder *)coder;
+ (NSColor *)colorNamed:(NSString *)name;
+ (NSColor *)colorNamed:(NSString *)name bundle:(NSBundle *)bundle;
+ (NSColor *)colorWithName:(NSString * _Nullable)name dynamicProvider:(NSColor * (^)(NSAppearance *))provider;
+ (NSColor *)colorWithCatalogName:(NSString *)catalog colorName:(NSString *)name;
- (instancetype)initWithSRGBRed:(CGFloat)red green:(CGFloat)green blue:(CGFloat)blue alpha:(CGFloat)alpha
    __attribute__((swift_name("init(red:green:blue:alpha:)"),returns_nonnull));
+ (NSColor *)colorWithSRGBRed:(CGFloat)red
                        green:(CGFloat)green
                         blue:(CGFloat)blue
                        alpha:(CGFloat)alpha;
+ (NSColor *)colorWithRed:(CGFloat)red green:(CGFloat)green blue:(CGFloat)blue alpha:(CGFloat)alpha;
+ (NSColor *)colorWithCalibratedRed:(CGFloat)red
                              green:(CGFloat)green
                               blue:(CGFloat)blue
                              alpha:(CGFloat)alpha;
+ (NSColor *)colorWithDeviceRed:(CGFloat)red
                          green:(CGFloat)green
                           blue:(CGFloat)blue
                          alpha:(CGFloat)alpha;
+ (NSColor *)colorWithCalibratedWhite:(CGFloat)white alpha:(CGFloat)alpha;
+ (NSColor *)colorWithWhite:(CGFloat)white alpha:(CGFloat)alpha;
+ (NSColor *)colorWithGenericGamma22White:(CGFloat)white alpha:(CGFloat)alpha;
+ (NSColor *)colorWithDeviceWhite:(CGFloat)white alpha:(CGFloat)alpha;
+ (NSColor *)blackColor;
+ (NSColor *)whiteColor;
+ (NSColor *)redColor;
+ (NSColor *)greenColor;
+ (NSColor *)blueColor;
+ (NSColor *)cyanColor;
+ (NSColor *)magentaColor;
+ (NSColor *)yellowColor;
+ (NSColor *)orangeColor;
+ (NSColor *)purpleColor;
+ (NSColor *)brownColor;
+ (NSColor *)grayColor;
+ (NSColor *)lightGrayColor;
+ (NSColor *)darkGrayColor;
+ (NSColor *)clearColor;
+ (NSColor *)windowBackgroundColor;
+ (NSColor *)controlColor;
+ (NSColor *)controlAccentColor;
+ (NSColor *)controlBackgroundColor;
+ (NSArray *)alternatingContentBackgroundColors;
+ (NSArray<NSColor *> *)controlAlternatingRowBackgroundColors;
+ (NSColor *)controlTextColor;
+ (NSColor *)disabledControlTextColor;
+ (NSColor *)headerColor;
+ (NSColor *)headerTextColor;
+ (NSColor *)textColor;
+ (NSColor *)textBackgroundColor;
+ (NSColor *)selectedTextColor;
+ (NSColor *)selectedTextBackgroundColor;
+ (NSColor *)selectedControlColor;
+ (NSColor *)selectedControlTextColor;
+ (NSColor *)alternateSelectedControlColor;
+ (NSColor *)alternateSelectedControlTextColor;
+ (NSColor *)secondarySelectedControlColor;
+ (NSColor *)keyboardFocusIndicatorColor;
+ (NSColor *)gridColor;
+ (NSColor *)separatorColor;
+ (NSColor *)labelColor;
+ (NSColor *)secondaryLabelColor;
+ (NSColor *)tertiaryLabelColor;
+ (NSColor *)quaternaryLabelColor;
+ (NSColor *)unemphasizedSelectedContentBackgroundColor;
+ (NSColor *)shadowColor;
+ (NSColor *)highlightColor;
+ (NSColor *)linkColor;
+ (NSColor *)placeholderTextColor;
+ (NSColor *)selectedContentBackgroundColor;
+ (NSColor *)selectedMenuItemColor;
+ (NSColor *)selectedMenuItemTextColor;
+ (NSColor *)unemphasizedSelectedTextColor;
+ (NSColor *)unemphasizedSelectedTextBackgroundColor;
+ (NSColor *)windowFrameColor;
+ (NSColor *)windowFrameTextColor;
+ (NSColor *)underPageBackgroundColor;
+ (NSColor *)findHighlightColor;
+ (NSColor *)controlHighlightColor;
+ (NSColor *)controlLightHighlightColor;
+ (NSColor *)controlShadowColor;
+ (NSColor *)controlDarkShadowColor;
+ (NSColor *)scrollBarColor;
+ (NSColor *)knobColor;
+ (NSColor *)selectedKnobColor;
+ (NSColor *)scrubberTexturedBackgroundColor;
+ (NSColor *)textInsertionPointColor;
+ (NSColor *)systemRedColor;
+ (NSColor *)systemGreenColor;
+ (NSColor *)systemBlueColor;
+ (NSColor *)systemOrangeColor;
+ (NSColor *)systemYellowColor;
+ (NSColor *)systemBrownColor;
+ (NSColor *)systemPinkColor;
+ (NSColor *)systemPurpleColor;
+ (NSColor *)systemGrayColor;
+ (NSColor *)systemTealColor;
+ (NSColor *)systemIndigoColor;
+ (NSColor *)systemMintColor;
+ (NSColor *)systemCyanColor;
@property(readonly) CGFloat redComponent, greenComponent, blueComponent, alphaComponent;
- (void)getRed:(CGFloat *)red green:(CGFloat *)green blue:(CGFloat *)blue alpha:(CGFloat *)alpha;
- (NSColor *)colorWithAlphaComponent:(CGFloat)alpha;
- (NSColor *)blendedColorWithFraction:(CGFloat)fraction ofColor:(NSColor *)color;
- (NSColor *)highlightWithLevel:(CGFloat)level;
- (NSColor *)shadowWithLevel:(CGFloat)level;
@end
@interface NSColor (MineSetColor)
- (void)set;
- (void)setFill;
- (void)setStroke;
@end
