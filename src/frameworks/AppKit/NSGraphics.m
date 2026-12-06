/* SPDX-License-Identifier: MIT */
#import "../Foundation/FoundationPrivate.h"
#import "AppKitPrivate.h"
#import "MineCanvas.h"
#import "MineColorEffect.h"
#import <AppKit/NSColorList.h>
#import "../CoreGraphics/MineProjective.h"
#import "../CoreGraphics/MineContextInternal.h"
#import "../CoreText/MineCoreTextInternal.h"
#import <CoreFoundation/CFNumber.h>
#import <CoreFoundation/CFPreferences.h>
#include <math.h>
#include <pthread.h>
#include <stdlib.h>
#include <string.h>
#include <dispatch/dispatch.h>

@interface NSFont (MineQuartzDrawing)
- (CTFontRef)mineCoreTextFont;
@end

@interface MineScreenUpdates : NSObject
+ (void)arm;
+ (void)flush;
+ (void)expire:(NSTimer *)timer;
@end
static NSUInteger screenUpdatesDepth;
static NSTimer *screenUpdatesTimer;
@implementation MineScreenUpdates
+ (void)arm {
    @synchronized(self) {
        if (!screenUpdatesDepth || screenUpdatesTimer) return;
        screenUpdatesTimer=[[NSTimer timerWithTimeInterval:1 target:self selector:@selector(expire:)
            userInfo:nil repeats:NO] retain];
        [NSRunLoop.mainRunLoop addTimer:screenUpdatesTimer forMode:NSRunLoopCommonModes];
    }
}
+ (void)flush { [NSApp updateWindows]; }
+ (void)expire:(NSTimer *)timer {
    @synchronized(self) {
        if (timer!=screenUpdatesTimer) return;
        screenUpdatesDepth=0;[screenUpdatesTimer release];screenUpdatesTimer=nil;
    }
    [self flush];
}
@end
BOOL mineScreenUpdatesDisabled(void) {
    @synchronized(MineScreenUpdates.class) { return screenUpdatesDepth!=0; }
}
void NSDisableScreenUpdates(void) {
    @synchronized(MineScreenUpdates.class) { ++screenUpdatesDepth; }
    if (NSThread.isMainThread) [MineScreenUpdates arm];
    else [MineScreenUpdates performSelectorOnMainThread:@selector(arm) withObject:nil waitUntilDone:NO];
}
void NSEnableScreenUpdates(void) {
    @synchronized(MineScreenUpdates.class) {
        if (!screenUpdatesDepth || --screenUpdatesDepth) return;
        [screenUpdatesTimer invalidate];[screenUpdatesTimer release];screenUpdatesTimer=nil;
    }
    if (NSThread.isMainThread) [MineScreenUpdates flush];
    else [MineScreenUpdates performSelectorOnMainThread:@selector(flush) withObject:nil waitUntilDone:NO];
}

@interface NSGraphicsContext (MineSemanticColors)
- (NSAppearance *)mineColorAppearance;
- (BOOL)mineLinearPaint;
@end
typedef struct { CGFloat red,green,blue,alpha; } MineColorComponents;
typedef struct { NSString *name; MineColorComponents light,dark; } MineSystemColor;
enum { MineControlAccentColorIndex = 0 };
// Light roles were measured through native NSColor -> sRGB on macOS 26.6.2
// (Aqua, blue accent). Dark roles are Mine's current approximation.
// These are API observations, not archived fallbacks or Apple implementation code.
static const MineSystemColor systemColors[]={
    [MineControlAccentColorIndex]={@"controlAccentColor",{0,100./255,225./255,1},{0,.38,.88,1}},
    {@"_sourceListBackgroundColor",{.9647,.9647,.9647,1},{.16,.16,.16,1}},
    {@"controlBackgroundColor",{1,1,1,1},{.118,.118,.118,1}},
    {@"windowBackgroundColor",{236./255,236./255,236./255,1},{.196,.196,.196,1}},
    {@"controlColor",{1,1,1,1},{.24,.24,.24,1}},
    {@"controlTextColor",{0,0,0,216./255},{1,1,1,.85}},
    {@"disabledControlTextColor",{0,0,0,63./255},{1,1,1,.25}},
    {@"headerColor",{2./3,2./3,2./3,1},{.6,.6,.6,1}},
    {@"headerTextColor",{0,0,0,216./255},{1,1,1,.85}},
    {@"textColor",{0,0,0,1},{1,1,1,.85}},
    {@"textBackgroundColor",{1,1,1,1},{.118,.118,.118,1}},
    {@"selectedTextColor",{0,0,0,1},{1,1,1,1}},
    {@"selectedTextBackgroundColor",{179./255,215./255,1,1},{.22,.36,.56,1}},
    {@"selectedControlColor",{179./255,215./255,1,1},{.22,.36,.56,1}},
    {@"selectedControlTextColor",{0,0,0,216./255},{1,1,1,1}},
    {@"alternateSelectedControlColor",{0,100./255,225./255,1},{0,.38,.88,1}},
    {@"alternateSelectedControlTextColor",{1,1,1,1},{1,1,1,1}},
    {@"secondarySelectedControlColor",{220./255,220./255,220./255,1},{.32,.32,.32,1}},
    {@"gridColor",{230./255,230./255,230./255,1},{.3,.3,.3,1}},
    {@"separatorColor",{0,0,0,25./255},{1,1,1,.1}},
    {@"labelColor",{0,0,0,216./255},{1,1,1,.85}},
    {@"secondaryLabelColor",{0,0,0,127./255},{1,1,1,.55}},
    {@"tertiaryLabelColor",{0,0,0,66./255},{1,1,1,.25}},
    {@"quaternaryLabelColor",{0,0,0,25./255},{1,1,1,.1}},
    // Keep the existing light stripe; the dark tint follows Mine's palette.
    {@"_alternatingContentBackgroundColor",{.95,.95,.95,1},{.16,.16,.16,1}},
    // These additional roles use Mine's palette approximations in both modes.
    // Keep their identities distinct so themes can supply each semantic role.
    {@"unemphasizedSelectedContentBackgroundColor",{220./255,220./255,220./255,1},{.32,.32,.32,1}},
    {@"shadowColor",{0,0,0,1},{0,0,0,1}},
    {@"highlightColor",{1,1,1,1},{1,1,1,1}},
    {@"linkColor",{0,.408,.8,1},{.235,.612,1,1}},
    {@"placeholderTextColor",{0,0,0,.25},{1,1,1,.25}},
    {@"keyboardFocusIndicatorColor",{0,100./255,225./255,.9},{0,.38,.88,.9}},
    {@"selectedContentBackgroundColor",{0,100./255,225./255,1},{0,.38,.88,1}},
    {@"selectedMenuItemColor",{0,100./255,225./255,1},{0,.38,.88,1}},
    {@"selectedMenuItemTextColor",{1,1,1,1},{1,1,1,1}},
    {@"unemphasizedSelectedTextColor",{0,0,0,216./255},{1,1,1,.85}},
    {@"unemphasizedSelectedTextBackgroundColor",{220./255,220./255,220./255,1},{.32,.32,.32,1}},
    {@"windowFrameColor",{170./255,170./255,170./255,1},{.24,.24,.24,1}},
    {@"windowFrameTextColor",{0,0,0,216./255},{1,1,1,.85}},
    {@"underPageBackgroundColor",{150./255,150./255,150./255,1},{.157,.157,.157,1}},
    {@"findHighlightColor",{1,1,0,1},{1,1,0,1}},
    {@"controlHighlightColor",{1,1,1,1},{.5,.5,.5,1}},
    {@"controlLightHighlightColor",{1,1,1,1},{.6,.6,.6,1}},
    {@"controlShadowColor",{142./255,142./255,147./255,1},{.1,.1,.1,1}},
    {@"controlDarkShadowColor",{0,0,0,1},{0,0,0,1}},
    {@"scrollBarColor",{170./255,170./255,170./255,1},{.25,.25,.25,1}},
    {@"knobColor",{128./255,128./255,128./255,1},{.45,.45,.45,1}},
    {@"selectedKnobColor",{96./255,96./255,96./255,1},{.6,.6,.6,1}},
    {@"scrubberTexturedBackgroundColor",{1,1,1,1},{.16,.16,.16,1}},
    {@"textInsertionPointColor",{0,100./255,225./255,1},{0,.38,.88,1}},
    {@"systemRedColor",{1,59./255,48./255,1},{1,69./255,58./255,1}},
    {@"systemGreenColor",{40./255,205./255,65./255,1},{50./255,215./255,75./255,1}},
    {@"systemBlueColor",{0,122./255,1,1},{10./255,132./255,1,1}},
    {@"systemOrangeColor",{1,149./255,0,1},{1,159./255,10./255,1}},
    {@"systemYellowColor",{1,204./255,0,1},{1,214./255,10./255,1}},
    {@"systemBrownColor",{162./255,132./255,94./255,1},{172./255,142./255,104./255,1}},
    {@"systemPinkColor",{1,45./255,85./255,1},{1,55./255,95./255,1}},
    {@"systemPurpleColor",{175./255,82./255,222./255,1},{191./255,90./255,242./255,1}},
    {@"systemGrayColor",{142./255,142./255,147./255,1},{152./255,152./255,157./255,1}},
    {@"systemTealColor",{89./255,173./255,196./255,1},{106./255,196./255,220./255,1}},
    {@"systemIndigoColor",{88./255,86./255,214./255,1},{94./255,92./255,230./255,1}},
    {@"systemMintColor",{0,199./255,190./255,1},{102./255,212./255,207./255,1}},
    {@"systemCyanColor",{85./255,190./255,240./255,1},{90./255,200./255,245./255,1}}
};
__attribute__((visibility("hidden"))) NSArray *mineSystemColorNames(void) {
    NSMutableArray *names = [NSMutableArray arrayWithCapacity:sizeof(systemColors) / sizeof(systemColors[0])];
    for (NSUInteger index = 0; index < sizeof(systemColors) / sizeof(systemColors[0]); index++)
        [names addObject:systemColors[index].name];
    return names;
}
static NSUInteger systemColorRole(NSString *catalog,NSString *name) {
    if(![catalog isKindOfClass:NSString.class] || ![catalog isEqual:@"System"] || ![name isKindOfClass:NSString.class])return 0;
    for(NSUInteger i=0;i<sizeof(systemColors)/sizeof(systemColors[0]);++i)
        if([name isEqual:systemColors[i].name])return i+1;
    return 0;
}
static MineColorComponents controlAccentComponents(BOOL dark, MineColorComponents fallback) {
    CFPropertyListRef value=CFPreferencesCopyValue(CFSTR("AppleAccentColor"),
        kCFPreferencesAnyApplication,kCFPreferencesCurrentUser,kCFPreferencesAnyHost);
    CFIndex accent=0;
    BOOL valid=value && CFGetTypeID(value)==CFNumberGetTypeID() &&
        !CFNumberIsFloatType((CFNumberRef)value) &&
        CFNumberGetValue((CFNumberRef)value,kCFNumberCFIndexType,&accent);
    if (value) CFRelease(value);

    // Mine sRGB approximations in AppleAccentColor order, starting at graphite (-1).
    static const uint8_t colors[][2][3]={
        {{142,142,147},{152,152,157}}, // Graphite
        {{255,59,48},{255,69,58}},     // Red
        {{255,149,0},{255,159,10}},    // Orange
        {{255,204,0},{255,214,10}},    // Yellow
        {{52,199,89},{48,209,88}},     // Green
        {{0,0,0},{0,0,0}},            // Blue uses Mine's default accent.
        {{175,82,222},{191,90,242}},   // Purple
        {{255,45,85},{255,55,95}},     // Pink
    };
    if (!valid || accent < -1 || accent >= (CFIndex)(sizeof(colors)/sizeof(colors[0]))-1 || accent == 4)
        return fallback;
    const uint8_t *rgb=colors[accent+1][dark];
    return (MineColorComponents){rgb[0]/255.,rgb[1]/255.,rgb[2]/255.,1};
}
// Generic RGB and gray retain Mine's existing numerical RGB drawing policy.
// No proprietary Generic RGB/CMYK profile is fabricated. The named sRGB and
// linear-sRGB spaces below have their standard transfer relation.
@implementation NSColorSpace {
    CGColorSpaceRef _space;
}
+ (NSColorSpace *)mineSpace:(unsigned)index {
    static NSColorSpace *spaces[12];
    CFStringRef names[]={kCGColorSpaceGenericRGB,kCGColorSpaceGenericGray,kCGColorSpaceGenericCMYK,
      kCGColorSpaceSRGB,kCGColorSpaceExtendedSRGB,kCGColorSpaceLinearSRGB,kCGColorSpaceExtendedLinearSRGB};
    @synchronized(NSColorSpace.class) {
        if(!spaces[index]) {
            CGColorSpaceRef cg;
            if (index == 7) cg=CGColorSpaceCreateDeviceRGB();
            else if (index == 8) cg=CGColorSpaceCreateDeviceGray();
            else if (index == 9) cg=CGColorSpaceCreateDeviceCMYK();
            else if (index == 10) cg=CGColorSpaceCreateWithName(kCGColorSpaceGenericGrayGamma2_2);
            else if (index == 11) cg=CGColorSpaceCreateWithName(kCGColorSpaceExtendedGray);
            else cg=CGColorSpaceCreateWithName(names[index]);
            spaces[index]=[[NSColorSpace alloc] initWithCGColorSpace:cg];CGColorSpaceRelease(cg);
        }
        return spaces[index];
    }
}
+ (NSColorSpace *)genericRGBColorSpace{return [self mineSpace:0];}
+ (NSColorSpace *)genericGrayColorSpace{return [self mineSpace:1];}
+ (NSColorSpace *)genericCMYKColorSpace{return [self mineSpace:2];}
+ (NSColorSpace *)deviceRGBColorSpace{return [self mineSpace:7];}
+ (NSColorSpace *)deviceGrayColorSpace{return [self mineSpace:8];}
+ (NSColorSpace *)deviceCMYKColorSpace{return [self mineSpace:9];}
+ (NSColorSpace *)sRGBColorSpace{return [self mineSpace:3];}
+ (NSColorSpace *)extendedSRGBColorSpace{return [self mineSpace:4];}
+ (NSColorSpace *)linearSRGBColorSpace{return [self mineSpace:5];}
+ (NSColorSpace *)extendedLinearSRGBColorSpace{return [self mineSpace:6];}
- (instancetype)initWithCGColorSpace:(CGColorSpaceRef)space {
    if(!(self=[super init]))return nil;
    if(!space){[self release];return nil;}
    _space=CGColorSpaceRetain(space);return self;
}
- (instancetype)initWithICCProfileData:(NSData *)data {
    CGColorSpaceRef space=CGColorSpaceCreateWithICCData((CFDataRef)data);
    self=[self initWithCGColorSpace:space];
    CGColorSpaceRelease(space);
    return self;
}
- (CGColorSpaceRef)CGColorSpace{return _space;}
- (NSColorSpaceModel)colorSpaceModel{return CGColorSpaceGetModel(_space);}
- (NSInteger)numberOfColorComponents{return CGColorSpaceGetNumberOfComponents(_space);}
- (NSString *)localizedName {
    CFStringRef name=CGColorSpaceCopyName(_space);
    CFStringRef names[]={kCGColorSpaceGenericRGB,kCGColorSpaceGenericGray,kCGColorSpaceGenericCMYK,
      kCGColorSpaceSRGB,kCGColorSpaceExtendedSRGB,kCGColorSpaceLinearSRGB,kCGColorSpaceExtendedLinearSRGB};
    NSString *labels[]={@"Generic RGB",@"Generic Gray",@"Generic CMYK",@"sRGB",@"Extended sRGB",@"Linear sRGB",@"Extended Linear sRGB"};
    NSString *result=nil;for(unsigned n=0;n<7;n++)if([(id)name isEqual:(id)names[n]]){result=labels[n];break;}
    [(id)name release];return result;
}
- (NSData *)ICCProfileData{return [(NSData *)CGColorSpaceCopyICCData(_space) autorelease];}
- (id)copyWithZone:(NSZone *)zone{return [self retain];}
- (void)dealloc{CGColorSpaceRelease(_space);[super dealloc];}
@end
static NSColorSpace *legacyColorSpace(NSString *name) {
    if ([name isEqual:NSDeviceRGBColorSpace]) return NSColorSpace.deviceRGBColorSpace;
    if ([name isEqual:NSCalibratedRGBColorSpace]) return NSColorSpace.genericRGBColorSpace;
    if ([name isEqual:NSDeviceWhiteColorSpace]) return NSColorSpace.deviceGrayColorSpace;
    if ([name isEqual:NSCalibratedWhiteColorSpace]) return NSColorSpace.genericGrayColorSpace;
    if ([name isEqual:NSDeviceCMYKColorSpace]) return NSColorSpace.deviceCMYKColorSpace;
    if ([name isEqual:NSCalibratedBlackColorSpace]) return NSColorSpace.genericGrayColorSpace;
    if ([name isEqual:NSDeviceBlackColorSpace]) return NSColorSpace.deviceGrayColorSpace;
    return nil;
}
static BOOL needsICCTransform(NSColorSpace *space) {
    CFStringRef name=CGColorSpaceCopyName(space.CGColorSpace);
    CFStringRef builtin[]={kCGColorSpaceGenericRGB,kCGColorSpaceGenericGray,kCGColorSpaceGenericCMYK,
        kCGColorSpaceSRGB,kCGColorSpaceExtendedSRGB,kCGColorSpaceLinearSRGB,kCGColorSpaceExtendedLinearSRGB};
    BOOL custom=YES;
    for(unsigned i=0;i<sizeof(builtin)/sizeof(*builtin);++i) {
        if([(id)name isEqual:(id)builtin[i]]) { custom=NO; break; }
    }
    [(id)name release];
    return custom;
}
static CGColorRef matchComponents(NSColorSpace *from, const CGFloat *components, NSColorSpace *to) {
    CGColorRef color=CGColorCreate(from.CGColorSpace,components);
    CGColorRef result=color ? CGColorCreateCopyByMatchingToColorSpace(to.CGColorSpace,kCGRenderingIntentDefault,color,NULL) : NULL;
    CGColorRelease(color);
    return result;
}
static BOOL mineLinearColorSpace(NSColorSpace *space) {
    CFStringRef name=CGColorSpaceCopyName(space.CGColorSpace);
    BOOL linear=[(id)name isEqual:(id)kCGColorSpaceLinearSRGB]||[(id)name isEqual:(id)kCGColorSpaceExtendedLinearSRGB];
    [(id)name release];return linear;
}
static CGFloat mineSRGBToLinear(CGFloat value) {
    CGFloat sign=value<0?-1:1,a=fabs(value);
    return sign*(a<=.04045?a/12.92:pow((a+.055)/1.055,2.4));
}
static CGFloat mineLinearToSRGB(CGFloat value) {
    CGFloat sign=value<0?-1:1,a=fabs(value);
    return sign*(a<=.0031308?12.92*a:1.055*pow(a,1/2.4)-.055);
}
static void drawColorPattern(void *info, CGContextRef context) {
    NSImage *image = (NSImage *)info;
    NSRect tile = {NSZeroPoint, image.size};
    CGImageRef pixels = [image CGImageForProposedRect:&tile context:nil hints:nil];
    if (pixels)
        CGContextDrawImage(context, tile, pixels);
}
static void releaseColorPattern(void *info) {
    [(NSImage *)info release];
}
@interface MineSharedGrayColor : NSColor
@end

@implementation MineSharedGrayColor
- (instancetype)retain { return self; }
- (oneway void)release {}
- (instancetype)autorelease { return self; }
- (NSUInteger)retainCount { return NSUIntegerMax; }
@end

@implementation NSColor {
    CGFloat _red, _green, _blue, _alpha;
    NSUInteger _semanticRole;
    BOOL _semanticAlphaOverride;
    NSString *_assetName;
    NSBundle *_assetBundle;
    MineColorComponents _assetLight, _assetDark;
    NSColorSpace *_mineSpace;
    CGFloat _mineValues[5];
    BOOL _mineExplicitComponents;
    NSString *_catalogName;
    NSImage *_patternImage;
    NSColor *(^_dynamicProvider)(NSAppearance *);
}
+ (NSColor *)colorWithPatternImage:(NSImage *)image {
    if (![image isKindOfClass:NSImage.class])
        mineRaise(NSInvalidArgumentException, @"A pattern color requires an image");
    NSColor *color = [[[self alloc] init] autorelease];
    color->_patternImage = [image retain];
    color->_alpha = 1;
    CGColorSpaceRef space = CGColorSpaceCreatePattern(NULL);
    color->_mineSpace = [[NSColorSpace alloc] initWithCGColorSpace:space];
    CGColorSpaceRelease(space);
    return color;
}
- (NSImage *)patternImage { return _patternImage; }
+ (NSColor *)colorWithCGColor:(CGColorRef)color {
    if(!color)return nil;
    NSColorSpace *space=[[[NSColorSpace alloc] initWithCGColorSpace:CGColorGetColorSpace(color)] autorelease];
    return [self colorWithColorSpace:space components:CGColorGetComponents(color) count:CGColorGetNumberOfComponents(color)];
}
+ (NSColor *)colorWithColorSpace:(NSColorSpace *)space components:(const CGFloat *)values count:(NSInteger)count {
    if(![space isKindOfClass:NSColorSpace.class]||!values)return nil;
    NSInteger colors=space.numberOfColorComponents;
    if(colors<1||colors>4||count!=colors+1)return nil;
    NSColorSpaceModel model=space.colorSpaceModel;
    if(model!=NSRGBColorSpaceModel&&model!=NSGrayColorSpaceModel&&model!=NSCMYKColorSpaceModel)return nil;
    for(NSInteger n=0;n<count;n++)if(!isfinite(values[n]))return nil;
    if(values[colors]<0||values[colors]>1)return nil;
    if(model==NSCMYKColorSpaceModel)for(NSInteger n=0;n<colors;n++)if(values[n]<0||values[n]>1)return nil;
    NSColor *color=[[[self alloc] init] autorelease];color->_mineSpace=[space retain];
    color->_mineExplicitComponents=YES;memcpy(color->_mineValues,values,count*sizeof(CGFloat));
    color->_alpha=values[colors];
    if (model!=NSCMYKColorSpaceModel && needsICCTransform(space)) {
        CGColorRef matched=matchComponents(space,values,NSColorSpace.sRGBColorSpace);
        if (!matched) return nil;
        const CGFloat *rgb=CGColorGetComponents(matched);
        color->_red=rgb[0];color->_green=rgb[1];color->_blue=rgb[2];
        CGColorRelease(matched);
    } else if(model==NSRGBColorSpaceModel) {
        BOOL linear=mineLinearColorSpace(space);
        color->_red=linear?mineLinearToSRGB(values[0]):values[0];
        color->_green=linear?mineLinearToSRGB(values[1]):values[1];
        color->_blue=linear?mineLinearToSRGB(values[2]):values[2];
    }else if(model==NSGrayColorSpaceModel)color->_red=color->_green=color->_blue=values[0];
    return color;
}
+ (NSColor *)colorWithDeviceCyan:(CGFloat)c magenta:(CGFloat)m yellow:(CGFloat)y black:(CGFloat)k alpha:(CGFloat)a {
    CGFloat values[]={c,m,y,k,a};return [self colorWithColorSpace:NSColorSpace.deviceCMYKColorSpace components:values count:5];
}
- (NSColorType)type {
    if (_patternImage) return NSColorTypePattern;
    return (_semanticRole || _assetName || _dynamicProvider) ? NSColorTypeCatalog : NSColorTypeComponentBased;
}
- (NSColorSpace *)colorSpace{return _mineSpace?:NSColorSpace.genericRGBColorSpace;}
- (CGColorRef)minePatternColorWithScale:(CGFloat)scale {
    NSSize size = _patternImage.size;
    CGPatternCallbacks callbacks = {0, drawColorPattern, releaseColorPattern};
    CGPatternRef pattern = CGPatternCreate([_patternImage retain], (NSRect){NSZeroPoint, size},
        CGAffineTransformMakeScale(scale, scale), size.width, size.height, kCGPatternTilingNoDistortion, true, &callbacks);
    if (!pattern) {
        [_patternImage release];
        return NULL;
    }
    CGColorRef color = CGColorCreateWithPattern(self.colorSpace.CGColorSpace, pattern, &_alpha);
    CGPatternRelease(pattern);
    return (CGColorRef)[(id)color autorelease];
}
- (CGColorRef)CGColor {
    if (_patternImage) return [self minePatternColorWithScale:1];
    CGFloat components[5];
    [self getComponents:components];
    return (CGColorRef)[(id)CGColorCreate(self.colorSpace.CGColorSpace,components) autorelease];
}
- (NSInteger)numberOfComponents{return self.colorSpace.numberOfColorComponents+1;}
- (NSString *)colorSpaceName {
    if (_patternImage) return NSPatternColorSpace;
    if (_semanticRole || _assetName || _dynamicProvider) return NSNamedColorSpace;
    NSColorSpace *space=self.colorSpace;
    if (space==NSColorSpace.genericRGBColorSpace) return NSCalibratedRGBColorSpace;
    if (space==NSColorSpace.deviceRGBColorSpace) return NSDeviceRGBColorSpace;
    if (space==NSColorSpace.genericGrayColorSpace) return NSCalibratedWhiteColorSpace;
    if (space==NSColorSpace.deviceGrayColorSpace) return NSDeviceWhiteColorSpace;
    if (space==NSColorSpace.deviceCMYKColorSpace) return NSDeviceCMYKColorSpace;
    return NSCustomColorSpace;
}
- (NSString *)catalogNameComponent {
    if (_semanticRole) return @"System";
    if (_catalogName) return _catalogName;
    if (_assetName) return _assetBundle.bundleIdentifier ?: _assetBundle.bundlePath;
    mineRaise(NSInvalidArgumentException,@"The color is not in the named color space");
    return nil;
}
- (NSString *)colorNameComponent {
    if (_semanticRole) return systemColors[_semanticRole-1].name;
    if (_assetName || _dynamicProvider) return _assetName;
    mineRaise(NSInvalidArgumentException,@"The color is not in the named color space");
    return nil;
}
- (NSString *)localizedCatalogNameComponent {
    NSString *name=self.catalogNameComponent;
    NSBundle *bundle=_assetBundle ?: [NSBundle bundleForClass:NSColor.class];
    return [bundle localizedStringForKey:name value:name table:@"ColorLists"] ?: name;
}
- (NSString *)localizedColorNameComponent {
    NSString *name=self.colorNameComponent;
    NSBundle *bundle=_assetBundle ?: [NSBundle bundleForClass:NSColor.class];
    return [bundle localizedStringForKey:name value:name table:self.catalogNameComponent] ?: name;
}
- (NSColor *)colorUsingColorSpaceName:(NSString *)name {
    return [self colorUsingColorSpaceName:name device:nil];
}
- (NSColor *)colorUsingColorSpaceName:(NSString *)name device:(NSDictionary *)device {
    if (!name) name=device[@"NSDeviceColorSpaceName"] ?: NSCalibratedRGBColorSpace;
    if ([name isEqual:self.colorSpaceName]) return self;
    return [self colorUsingColorSpace:legacyColorSpace(name)];
}
- (void)getComponents:(CGFloat *)out {
    if(!out)mineRaise(NSInvalidArgumentException,@"Color component destination is null");
    if (_patternImage) mineRaise(NSInvalidArgumentException, @"Pattern colors have no color components");
    if(_mineExplicitComponents){memcpy(out,_mineValues,self.numberOfComponents*sizeof(CGFloat));return;}
    MineColorComponents value=[self mineComponents];out[0]=value.red;out[1]=value.green;out[2]=value.blue;out[3]=value.alpha;
}
- (NSColor *)colorUsingColorSpace:(NSColorSpace *)space {
    if(![space isKindOfClass:NSColorSpace.class])return nil;
    NSColorSpace *from=self.colorSpace;
    if(space==from&&!_semanticRole&&!_assetName&&!_dynamicProvider)return self;
    NSColorSpaceModel source=from.colorSpaceModel,target=space.colorSpaceModel;
    // Without an actual CMYK profile an RGB conversion would invent colors.
    if(source==NSCMYKColorSpaceModel||target==NSCMYKColorSpaceModel) {
        if(source!=target)return nil;
        CGFloat values[5];[self getComponents:values];return [NSColor colorWithColorSpace:space components:values count:5];
    }
    if(source!=NSRGBColorSpaceModel&&source!=NSGrayColorSpaceModel)return nil;
    if(target!=NSRGBColorSpaceModel&&target!=NSGrayColorSpaceModel)return nil;
    if (needsICCTransform(from) || needsICCTransform(space)) {
        CGFloat sourceValues[5];[self getComponents:sourceValues];
        CGColorRef matched=matchComponents(from,sourceValues,space);
        if (!matched) return nil;
        NSColor *result=[NSColor colorWithColorSpace:space components:CGColorGetComponents(matched)
                                               count:CGColorGetNumberOfComponents(matched)];
        CGColorRelease(matched);return result;
    }
    MineColorComponents c=[self mineComponents];CGFloat values[4]={c.red,c.green,c.blue,c.alpha};
    if(target==NSGrayColorSpaceModel) {
        if(source==NSGrayColorSpaceModel){values[0]=c.red;values[1]=c.alpha;}
        else { // IEC sRGB luminance, encoded with the same sRGB transfer.
            values[0]=mineLinearToSRGB(.2126*mineSRGBToLinear(c.red)+.7152*mineSRGBToLinear(c.green)+.0722*mineSRGBToLinear(c.blue));values[1]=c.alpha;
        }
        return [NSColor colorWithColorSpace:space components:values count:2];
    }
    if(mineLinearColorSpace(space))for(unsigned n=0;n<3;n++)values[n]=mineSRGBToLinear(values[n]);
    return [NSColor colorWithColorSpace:space components:values count:4];
}
- (void)getWhite:(CGFloat *)white alpha:(CGFloat *)alpha {
    if(self.colorSpace.colorSpaceModel!=NSGrayColorSpaceModel)mineRaise(NSInvalidArgumentException,@"Color is not grayscale");
    if(white)*white=_mineValues[0];if(alpha)*alpha=_alpha;
}
- (void)getCyan:(CGFloat *)cyan magenta:(CGFloat *)magenta yellow:(CGFloat *)yellow black:(CGFloat *)black alpha:(CGFloat *)alpha {
    if(self.colorSpace.colorSpaceModel!=NSCMYKColorSpaceModel)mineRaise(NSInvalidArgumentException,@"Color is not CMYK");
    if(cyan)*cyan=_mineValues[0];if(magenta)*magenta=_mineValues[1];if(yellow)*yellow=_mineValues[2];if(black)*black=_mineValues[3];if(alpha)*alpha=_alpha;
}
+ (NSControlTint)currentControlTint {
    // Mine's current control painter uses a fixed blue accent palette.
    return NSBlueControlTint;
}
- (instancetype)initWithCoder:(NSCoder *)coder {
    if(!(self=[super init]))return nil;
    NSInteger space=[coder decodeIntegerForKey:@"NSColorSpace"];
    if(space==6) {
        NSString *catalog=coder.requiresSecureCoding ? [coder decodeObjectOfClass:NSString.class forKey:@"NSCatalogName"] :
            [coder decodeObjectForKey:@"NSCatalogName"];
        NSString *name=coder.requiresSecureCoding ? [coder decodeObjectOfClass:NSString.class forKey:@"NSColorName"] :
            [coder decodeObjectForKey:@"NSColorName"];
        _semanticRole=systemColorRole(catalog,name);
        if(_semanticRole)return self;
        NSColor *fallback=coder.requiresSecureCoding ? [coder decodeObjectOfClass:NSColor.class forKey:@"NSColor"] :
            [coder decodeObjectForKey:@"NSColor"];
        if(![fallback isKindOfClass:NSColor.class])
            mineRaise(NSInvalidUnarchiveOperationException,@"Named color has no supported fallback");
        _red=fallback.redComponent;_green=fallback.greenComponent;_blue=fallback.blueComponent;_alpha=fallback.alphaComponent;
        if ([catalog isKindOfClass:NSString.class] && catalog.length &&
            [name isKindOfClass:NSString.class] && name.length) {
            _catalogName=[catalog copy];_assetName=[name copy];
            _assetLight=_assetDark=(MineColorComponents){_red,_green,_blue,_alpha};
        }
        return self;
    }
    BOOL rgb=space==1 || space==2, gray=space==3 || space==4;
    if(!rgb && !gray)
        mineRaise(NSInvalidUnarchiveOperationException,@"Unsupported archived color space");
    NSUInteger length=0;
    const uint8_t *data=[coder decodeBytesForKey:rgb ? @"NSRGB" : @"NSWhite" returnedLength:&length];
    char *text=mineAlloc(length+1,1);if(length)memcpy(text,data,length);text[length]=0;
    CGFloat components[4]={0,0,0,1};NSUInteger count=0;char *cursor=text;
    BOOL valid=YES;
    while(cursor<text+length) {
        while(*cursor==' ' || *cursor=='\t' || *cursor=='\r' || *cursor=='\n')++cursor;
        if(!*cursor) {
            while(cursor<text+length && !*cursor)++cursor;
            valid=cursor==text+length;break;
        }
        if(count==4){valid=NO;break;}
        char *end=cursor;double value=strtod(cursor,&end);
        if(end==cursor || !isfinite(value)){valid=NO;break;}
        components[count++]=value;cursor=end;
        if(*cursor && *cursor!=' ' && *cursor!='\t' && *cursor!='\r' && *cursor!='\n'){valid=NO;break;}
    }
    free(text);
    if(!valid || (rgb && count!=3 && count!=4) || (gray && count!=1 && count!=2))
        mineRaise(NSInvalidUnarchiveOperationException,@"Invalid archived color components");
    if(rgb) { _red=components[0];_green=components[1];_blue=components[2];_alpha=count==4 ? components[3] : 1;
        _mineSpace=[(space==2 ? NSColorSpace.deviceRGBColorSpace : NSColorSpace.genericRGBColorSpace) retain];
        _mineExplicitComponents=YES;_mineValues[0]=_red;_mineValues[1]=_green;_mineValues[2]=_blue;_mineValues[3]=_alpha; }
    else { _red=_green=_blue=components[0];_alpha=count==2 ? components[1] : 1;
        _mineSpace=[(space==4 ? NSColorSpace.deviceGrayColorSpace : NSColorSpace.genericGrayColorSpace) retain];
        _mineExplicitComponents=YES;_mineValues[0]=_red;_mineValues[1]=_alpha; }
    if(_alpha<0 || _alpha>1)
        mineRaise(NSInvalidUnarchiveOperationException,@"Invalid archived color alpha");
    return self;
}
+ (BOOL)supportsSecureCoding { return YES; }
- (void)encodeWithCoder:(NSCoder *)coder {
    if (_patternImage) mineRaise(NSInvalidArchiveOperationException, @"Pattern colors require an image archive");
    if (_semanticRole || _catalogName) {
        [coder encodeInteger:6 forKey:@"NSColorSpace"];
        [coder encodeObject:self.catalogNameComponent forKey:@"NSCatalogName"];
        [coder encodeObject:self.colorNameComponent forKey:@"NSColorName"];
        if (!_semanticRole)
            [coder encodeObject:[NSColor colorWithSRGBRed:_red green:_green blue:_blue alpha:_alpha] forKey:@"NSColor"];
        return;
    }
    NSString *values;
    NSInteger model = self.colorSpace.colorSpaceModel;
    BOOL gray = model == NSGrayColorSpaceModel && !_assetName && !_dynamicProvider;
    if (gray) {
        CGFloat white, alpha;
        [self getWhite:&white alpha:&alpha];
        values = [NSString stringWithFormat:@"%.17g %.17g", white, alpha];
    } else {
        NSColor *rgb = [self colorUsingColorSpace:NSColorSpace.sRGBColorSpace];
        if (!rgb) mineRaise(NSInvalidArchiveOperationException, @"The color cannot be converted to RGB");
        values = [NSString stringWithFormat:@"%.17g %.17g %.17g %.17g",
                  rgb.redComponent, rgb.greenComponent, rgb.blueComponent, rgb.alphaComponent];
    }
    NSData *bytes = [values dataUsingEncoding:NSASCIIStringEncoding];
    [coder encodeInteger:gray ? 3 : 1 forKey:@"NSColorSpace"];
    [coder encodeBytes:bytes.bytes length:bytes.length forKey:gray ? @"NSWhite" : @"NSRGB"];
}
- (MineColorComponents)mineComponents {
    if(_mineSpace.colorSpaceModel==NSCMYKColorSpaceModel)mineRaise(NSInvalidArgumentException,@"CMYK rendering requires a color profile");
    if(!_semanticRole&&!_assetName&&!_dynamicProvider)return (MineColorComponents){_red,_green,_blue,_alpha};
    NSAppearance *appearance=NSAppearance.currentDrawingAppearance;
    BOOL dark=[appearance mineIsDark];
    MineColorComponents color;
    if (_dynamicProvider) {
        NSColor *resolved = _dynamicProvider(appearance);
        NSColor *rgb = resolved == self ? nil : [resolved colorUsingColorSpace:NSColorSpace.sRGBColorSpace];
        color = rgb ? [rgb mineComponents] : (MineColorComponents){0,0,0,0};
    } else if (_assetName) color=dark ? _assetDark : _assetLight;
    else {
        const MineSystemColor *role=&systemColors[_semanticRole-1];
        color=dark ? role->dark : role->light;
        CGFloat rgba[4];
        if ([appearance mineThemeColor:role->name components:rgba])
            color=(MineColorComponents){rgba[0],rgba[1],rgba[2],rgba[3]};
        else if (role == &systemColors[MineControlAccentColorIndex])
            color=controlAccentComponents(dark,color);
        else if ([appearance mineIsHighContrast] && color.alpha < 1 &&
                 color.red == dark && color.green == dark && color.blue == dark)
            color.alpha += (1 - color.alpha) / 3;
    }
    if(_semanticAlphaOverride)color.alpha=_alpha;
    return color;
}
+ (NSColor *)colorNamed:(NSString *)name { return [self colorNamed:name bundle:nil]; }
+ (NSColor *)colorWithName:(NSString *)name dynamicProvider:(NSColor * (^)(NSAppearance *))provider {
    if (!provider) mineRaise(NSInvalidArgumentException, @"A dynamic color requires a provider");
    NSColor *color = [[[self alloc] init] autorelease];
    color->_dynamicProvider = [provider copy];
    color->_assetName = [name copy];
    color->_catalogName = [@"Dynamic" retain];
    color->_mineSpace = [NSColorSpace.sRGBColorSpace retain];
    return color;
}
+ (NSColor *)colorNamed:(NSString *)name bundle:(NSBundle *)bundle {
    if (!name.length) return nil;
    if (!bundle) bundle=NSBundle.mainBundle;
    CGFloat light[4], dark[4];
    BOOL hasLight=mineCatalogColor(bundle,name,NSAppearanceNameAqua,light);
    BOOL hasDark=mineCatalogColor(bundle,name,NSAppearanceNameDarkAqua,dark);
    if (!hasLight && !hasDark) return nil;
    if (!hasLight) memcpy(light,dark,sizeof(light));
    if (!hasDark) memcpy(dark,light,sizeof(dark));
    NSColor *color=[[[self alloc] init] autorelease];
    color->_assetName=[name copy]; color->_assetBundle=[bundle retain];
    color->_assetLight=(MineColorComponents){light[0],light[1],light[2],light[3]};
    color->_assetDark=(MineColorComponents){dark[0],dark[1],dark[2],dark[3]};
    color->_mineSpace=[NSColorSpace.sRGBColorSpace retain];
    return color;
}
+ (NSColor *)colorWithCatalogName:(NSString *)catalog colorName:(NSString *)name {
    if (![catalog isKindOfClass:NSString.class] || ![name isKindOfClass:NSString.class]) return nil;
    NSUInteger role=systemColorRole(catalog,name);
    if(!role) {
        NSColor *listed = [[NSColorList colorListNamed:catalog] colorWithKey:name];
        if (listed) return listed;
        NSBundle *bundle=[NSBundle bundleWithIdentifier:catalog];
        if (!bundle && [catalog hasPrefix:@"/"]) bundle=[NSBundle bundleWithPath:catalog];
        return bundle ? [self colorNamed:name bundle:bundle] : nil;
    }
    // System roles are shared for the life of the process. Frameworks can keep
    // their pointers in static palettes initialized before an autorelease pool
    // drains. Their components still resolve against the drawing appearance.
    static NSColor *colors[sizeof(systemColors)/sizeof(systemColors[0])];
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        for (NSUInteger index=0;index<sizeof(colors)/sizeof(colors[0]);++index) {
            NSColor *color=[[NSColor alloc] init];color->_semanticRole=index+1;
            colors[index]=color;
        }
    });
    return colors[role-1];
}
- (instancetype)initWithSRGBRed:(CGFloat)r green:(CGFloat)g blue:(CGFloat)b alpha:(CGFloat)a {
    if ((self=[super init])) {
        _red=r;_green=g;_blue=b;_alpha=a;
        _mineSpace=[NSColorSpace.sRGBColorSpace retain];
    }
    return self;
}
+ (NSColor *)colorWithSRGBRed:(CGFloat)r green:(CGFloat)g blue:(CGFloat)b alpha:(CGFloat)a {
    return [[[self alloc] initWithSRGBRed:r green:g blue:b alpha:a] autorelease];
}
+ (NSColor *)colorWithRed:(CGFloat)r green:(CGFloat)g blue:(CGFloat)b alpha:(CGFloat)a {
    BOOL extended=r<0 || r>1 || g<0 || g>1 || b<0 || b>1 || a<0 || a>1;
    CGFloat values[]={r,g,b,a<0 ? 0 : a>1 ? 1 : a};
    return [self colorWithColorSpace:extended ? NSColorSpace.extendedSRGBColorSpace : NSColorSpace.sRGBColorSpace
                         components:values count:4];
}
+ (NSColor *)colorWithCalibratedRed:(CGFloat)r green:(CGFloat)g blue:(CGFloat)b alpha:(CGFloat)a {
    NSColor *color=[self colorWithSRGBRed:r green:g blue:b alpha:a];[color->_mineSpace release];
    color->_mineSpace=[NSColorSpace.genericRGBColorSpace retain];return color;
}
+ (NSColor *)colorWithDeviceRed:(CGFloat)r green:(CGFloat)g blue:(CGFloat)b alpha:(CGFloat)a {
    CGFloat values[]={r,g,b,a};
    return [self colorWithColorSpace:NSColorSpace.deviceRGBColorSpace components:values count:4];
}
+ (NSColor *)colorWithCalibratedWhite:(CGFloat)w alpha:(CGFloat)a {
    NSColor *color=[self colorWithSRGBRed:w green:w blue:w alpha:a];[color->_mineSpace release];
    color->_mineSpace=[NSColorSpace.genericGrayColorSpace retain];color->_mineExplicitComponents=YES;
    color->_mineValues[0]=w;color->_mineValues[1]=a;return color;
}
+ (NSColor *)colorWithDeviceWhite:(CGFloat)w alpha:(CGFloat)a {
    CGFloat values[]={w,a};
    return [self colorWithColorSpace:NSColorSpace.deviceGrayColorSpace components:values count:2];
}
+ (NSColor *)colorWithGenericGamma22White:(CGFloat)white alpha:(CGFloat)alpha {
    CGFloat values[]={white,alpha};
    return [self colorWithColorSpace:[NSColorSpace mineSpace:10] components:values count:2];
}
+ (NSColor *)colorWithWhite:(CGFloat)white alpha:(CGFloat)alpha {
    BOOL extended = white < 0 || white > 1;
    CGFloat values[] = {white, alpha < 0 ? 0 : alpha > 1 ? 1 : alpha};
    return [self colorWithColorSpace:[NSColorSpace mineSpace:extended ? 11 : 10]
                         components:values count:2];
}
+ (NSColor *)blackColor {
    return [self colorWithCalibratedWhite:0 alpha:1];
}
+ (NSColor *)whiteColor {
    return [self colorWithCalibratedWhite:1 alpha:1];
}
+ (NSColor *)grayColor {
    // Keep the immutable preset alive across nib loads and static palettes.
    static NSColor *color;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        color = [MineSharedGrayColor colorWithCalibratedWhite:.5 alpha:1];
    });
    return color;
}
+ (NSColor *)lightGrayColor {
    return [self colorWithCalibratedWhite:2.0 / 3.0 alpha:1];
}
+ (NSColor *)darkGrayColor {
    return [self colorWithCalibratedWhite:1.0 / 3.0 alpha:1];
}
+ (NSColor *)clearColor {
    return [self colorWithCalibratedWhite:0 alpha:0];
}
+ (NSColor *)redColor {
    return [self colorWithSRGBRed:1 green:0 blue:0 alpha:1];
}
+ (NSColor *)greenColor {
    return [self colorWithSRGBRed:0 green:1 blue:0 alpha:1];
}
+ (NSColor *)blueColor {
    return [self colorWithSRGBRed:0 green:0 blue:1 alpha:1];
}
+ (NSColor *)cyanColor {
    return [self colorWithSRGBRed:0 green:1 blue:1 alpha:1];
}
+ (NSColor *)magentaColor {
    return [self colorWithSRGBRed:1 green:0 blue:1 alpha:1];
}
+ (NSColor *)yellowColor {
    return [self colorWithSRGBRed:1 green:1 blue:0 alpha:1];
}
+ (NSColor *)orangeColor {
    return [self colorWithSRGBRed:1 green:0.5 blue:0 alpha:1];
}
+ (NSColor *)purpleColor {
    return [self colorWithSRGBRed:0.5 green:0 blue:0.5 alpha:1];
}
+ (NSColor *)brownColor {
    return [self colorWithSRGBRed:0.6 green:0.4 blue:0.2 alpha:1];
}
+ (NSColor *)windowBackgroundColor { return [self colorWithCatalogName:@"System" colorName:@"windowBackgroundColor"]; }
+ (NSColor *)controlColor { return [self colorWithCatalogName:@"System" colorName:@"controlColor"]; }
+ (NSColor *)controlAccentColor { return [self colorWithCatalogName:@"System" colorName:@"controlAccentColor"]; }
+ (NSColor *)controlBackgroundColor { return [self colorWithCatalogName:@"System" colorName:@"controlBackgroundColor"]; }
+ (NSArray *)alternatingContentBackgroundColors {
    return @[[self textBackgroundColor],
        [self colorWithCatalogName:@"System" colorName:@"_alternatingContentBackgroundColor"]];
}
+ (NSArray<NSColor *> *)controlAlternatingRowBackgroundColors {
    return [self alternatingContentBackgroundColors];
}
+ (NSColor *)controlTextColor { return [self colorWithCatalogName:@"System" colorName:@"controlTextColor"]; }
+ (NSColor *)disabledControlTextColor { return [self colorWithCatalogName:@"System" colorName:@"disabledControlTextColor"]; }
+ (NSColor *)headerColor { return [self colorWithCatalogName:@"System" colorName:@"headerColor"]; }
+ (NSColor *)headerTextColor { return [self colorWithCatalogName:@"System" colorName:@"headerTextColor"]; }
+ (NSColor *)textColor { return [self colorWithCatalogName:@"System" colorName:@"textColor"]; }
+ (NSColor *)textBackgroundColor { return [self colorWithCatalogName:@"System" colorName:@"textBackgroundColor"]; }
+ (NSColor *)selectedTextColor { return [self colorWithCatalogName:@"System" colorName:@"selectedTextColor"]; }
+ (NSColor *)selectedTextBackgroundColor { return [self colorWithCatalogName:@"System" colorName:@"selectedTextBackgroundColor"]; }
+ (NSColor *)selectedControlColor { return [self colorWithCatalogName:@"System" colorName:@"selectedControlColor"]; }
+ (NSColor *)selectedControlTextColor { return [self colorWithCatalogName:@"System" colorName:@"selectedControlTextColor"]; }
+ (NSColor *)alternateSelectedControlColor { return [self colorWithCatalogName:@"System" colorName:@"alternateSelectedControlColor"]; }
+ (NSColor *)alternateSelectedControlTextColor { return [self colorWithCatalogName:@"System" colorName:@"alternateSelectedControlTextColor"]; }
+ (NSColor *)secondarySelectedControlColor { return [self colorWithCatalogName:@"System" colorName:@"secondarySelectedControlColor"]; }
+ (NSColor *)keyboardFocusIndicatorColor { return [self colorWithCatalogName:@"System" colorName:@"keyboardFocusIndicatorColor"]; }
+ (NSColor *)gridColor { return [self colorWithCatalogName:@"System" colorName:@"gridColor"]; }
+ (NSColor *)separatorColor { return [self colorWithCatalogName:@"System" colorName:@"separatorColor"]; }
+ (NSColor *)labelColor { return [self colorWithCatalogName:@"System" colorName:@"labelColor"]; }
+ (NSColor *)secondaryLabelColor { return [self colorWithCatalogName:@"System" colorName:@"secondaryLabelColor"]; }
+ (NSColor *)tertiaryLabelColor { return [self colorWithCatalogName:@"System" colorName:@"tertiaryLabelColor"]; }
+ (NSColor *)quaternaryLabelColor { return [self colorWithCatalogName:@"System" colorName:@"quaternaryLabelColor"]; }
+ (NSColor *)unemphasizedSelectedContentBackgroundColor { return [self colorWithCatalogName:@"System" colorName:@"unemphasizedSelectedContentBackgroundColor"]; }
+ (NSColor *)shadowColor { return [self colorWithCatalogName:@"System" colorName:@"shadowColor"]; }
+ (NSColor *)highlightColor { return [self colorWithCatalogName:@"System" colorName:@"highlightColor"]; }
+ (NSColor *)linkColor { return [self colorWithCatalogName:@"System" colorName:@"linkColor"]; }
+ (NSColor *)placeholderTextColor { return [self colorWithCatalogName:@"System" colorName:@"placeholderTextColor"]; }
+ (NSColor *)selectedContentBackgroundColor { return [self colorWithCatalogName:@"System" colorName:@"selectedContentBackgroundColor"]; }
+ (NSColor *)selectedMenuItemColor { return [self colorWithCatalogName:@"System" colorName:@"selectedMenuItemColor"]; }
+ (NSColor *)selectedMenuItemTextColor { return [self colorWithCatalogName:@"System" colorName:@"selectedMenuItemTextColor"]; }
+ (NSColor *)unemphasizedSelectedTextColor { return [self colorWithCatalogName:@"System" colorName:@"unemphasizedSelectedTextColor"]; }
+ (NSColor *)unemphasizedSelectedTextBackgroundColor { return [self colorWithCatalogName:@"System" colorName:@"unemphasizedSelectedTextBackgroundColor"]; }
+ (NSColor *)windowFrameColor { return [self colorWithCatalogName:@"System" colorName:@"windowFrameColor"]; }
+ (NSColor *)windowFrameTextColor { return [self colorWithCatalogName:@"System" colorName:@"windowFrameTextColor"]; }
+ (NSColor *)underPageBackgroundColor { return [self colorWithCatalogName:@"System" colorName:@"underPageBackgroundColor"]; }
+ (NSColor *)findHighlightColor { return [self colorWithCatalogName:@"System" colorName:@"findHighlightColor"]; }
+ (NSColor *)controlHighlightColor { return [self colorWithCatalogName:@"System" colorName:@"controlHighlightColor"]; }
+ (NSColor *)controlLightHighlightColor { return [self colorWithCatalogName:@"System" colorName:@"controlLightHighlightColor"]; }
+ (NSColor *)controlShadowColor { return [self colorWithCatalogName:@"System" colorName:@"controlShadowColor"]; }
+ (NSColor *)controlDarkShadowColor { return [self colorWithCatalogName:@"System" colorName:@"controlDarkShadowColor"]; }
+ (NSColor *)scrollBarColor { return [self colorWithCatalogName:@"System" colorName:@"scrollBarColor"]; }
+ (NSColor *)knobColor { return [self colorWithCatalogName:@"System" colorName:@"knobColor"]; }
+ (NSColor *)selectedKnobColor { return [self colorWithCatalogName:@"System" colorName:@"selectedKnobColor"]; }
+ (NSColor *)scrubberTexturedBackgroundColor { return [self colorWithCatalogName:@"System" colorName:@"scrubberTexturedBackgroundColor"]; }
+ (NSColor *)textInsertionPointColor { return [self colorWithCatalogName:@"System" colorName:@"textInsertionPointColor"]; }
+ (NSColor *)systemRedColor { return [self colorWithCatalogName:@"System" colorName:@"systemRedColor"]; }
+ (NSColor *)systemGreenColor { return [self colorWithCatalogName:@"System" colorName:@"systemGreenColor"]; }
+ (NSColor *)systemBlueColor { return [self colorWithCatalogName:@"System" colorName:@"systemBlueColor"]; }
+ (NSColor *)systemOrangeColor { return [self colorWithCatalogName:@"System" colorName:@"systemOrangeColor"]; }
+ (NSColor *)systemYellowColor { return [self colorWithCatalogName:@"System" colorName:@"systemYellowColor"]; }
+ (NSColor *)systemBrownColor { return [self colorWithCatalogName:@"System" colorName:@"systemBrownColor"]; }
+ (NSColor *)systemPinkColor { return [self colorWithCatalogName:@"System" colorName:@"systemPinkColor"]; }
+ (NSColor *)systemPurpleColor { return [self colorWithCatalogName:@"System" colorName:@"systemPurpleColor"]; }
+ (NSColor *)systemGrayColor { return [self colorWithCatalogName:@"System" colorName:@"systemGrayColor"]; }
+ (NSColor *)systemTealColor { return [self colorWithCatalogName:@"System" colorName:@"systemTealColor"]; }
+ (NSColor *)systemIndigoColor { return [self colorWithCatalogName:@"System" colorName:@"systemIndigoColor"]; }
+ (NSColor *)systemMintColor { return [self colorWithCatalogName:@"System" colorName:@"systemMintColor"]; }
+ (NSColor *)systemCyanColor { return [self colorWithCatalogName:@"System" colorName:@"systemCyanColor"]; }
- (CGFloat)redComponent { return _mineExplicitComponents&&self.colorSpace.colorSpaceModel==NSRGBColorSpaceModel?_mineValues[0]:[self mineComponents].red; }
- (CGFloat)greenComponent { return _mineExplicitComponents&&self.colorSpace.colorSpaceModel==NSRGBColorSpaceModel?_mineValues[1]:[self mineComponents].green; }
- (CGFloat)blueComponent { return _mineExplicitComponents&&self.colorSpace.colorSpaceModel==NSRGBColorSpaceModel?_mineValues[2]:[self mineComponents].blue; }
- (CGFloat)alphaComponent { return (_semanticRole || _assetName)?[self mineComponents].alpha:_alpha; }
- (void)getRed:(CGFloat *)r green:(CGFloat *)g blue:(CGFloat *)b alpha:(CGFloat *)a {
    MineColorComponents color=[self mineComponents];
    if(_mineExplicitComponents&&self.colorSpace.colorSpaceModel==NSRGBColorSpaceModel)color=(MineColorComponents){_mineValues[0],_mineValues[1],_mineValues[2],_alpha};
    if(r)*r=color.red;if(g)*g=color.green;if(b)*b=color.blue;if(a)*a=color.alpha;
}
- (NSColor *)colorWithAlphaComponent:(CGFloat)alpha {
    if (_patternImage) {
        NSColor *color = [NSColor colorWithPatternImage:_patternImage];
        color->_alpha = alpha;
        return color;
    }
    if(_mineExplicitComponents){CGFloat values[5];[self getComponents:values];values[self.numberOfComponents-1]=alpha;return [NSColor colorWithColorSpace:self.colorSpace components:values count:self.numberOfComponents];}
    if(_semanticRole || _assetName || _dynamicProvider) {
        NSColor *color=[[[NSColor alloc] init] autorelease];color->_semanticRole=_semanticRole;
        color->_assetName=[_assetName retain]; color->_assetBundle=[_assetBundle retain];
        color->_catalogName=[_catalogName retain];
        color->_dynamicProvider=[_dynamicProvider copy];
        color->_assetLight=_assetLight; color->_assetDark=_assetDark; color->_mineSpace=[_mineSpace retain];
        color->_semanticAlphaOverride=YES;color->_alpha=alpha;return color;
    }
    NSColor *color=[NSColor colorWithSRGBRed:_red green:_green blue:_blue alpha:alpha];
    [color->_mineSpace release];color->_mineSpace=[_mineSpace retain];return color;
}
- (NSColor *)blendedColorWithFraction:(CGFloat)fraction ofColor:(NSColor *)color {
    if(!color)return nil;
    CGFloat f=fraction<0 ? 0 : fraction>1 ? 1 : fraction;
    MineColorComponents value=[self mineComponents],other=[color mineComponents];
    return [NSColor colorWithSRGBRed:(1-f)*value.red+f*other.red
        green:(1-f)*value.green+f*other.green blue:(1-f)*value.blue+f*other.blue
        alpha:(1-f)*value.alpha+f*other.alpha];
}
- (NSColor *)highlightWithLevel:(CGFloat)level {
    NSColor *base=[self colorUsingColorSpace:NSColorSpace.genericRGBColorSpace];
    NSColor *highlight=[NSColor.highlightColor colorUsingColorSpace:NSColorSpace.genericRGBColorSpace];
    return base && highlight ? [base blendedColorWithFraction:level ofColor:highlight] : nil;
}
- (NSColor *)shadowWithLevel:(CGFloat)level {
    NSColor *base=[self colorUsingColorSpace:NSColorSpace.genericRGBColorSpace];
    NSColor *shadow=[NSColor.shadowColor colorUsingColorSpace:NSColorSpace.genericRGBColorSpace];
    return base && shadow ? [base blendedColorWithFraction:level ofColor:shadow] : nil;
}
- (NSColor *)colorWithSystemEffect:(NSInteger)systemEffect {
    switch (systemEffect) {
    case 1: return [self shadowWithLevel:0.15] ?: self;
    case 2: return [self shadowWithLevel:0.30] ?: self;
    case 3: return [self colorWithAlphaComponent:self.alphaComponent * 0.5];
    case 4: return [self highlightWithLevel:0.12] ?: self;
    default: return self;
    }
}
static unsigned channel(double v) {
    return v > 0 ? (v < 1 ? (unsigned)(v * 255 + .5) : 255) : 0;
}
- (uint32_t)minePixel {
    MineColorComponents color=[self mineComponents];unsigned a=channel(color.alpha);
    if ([NSGraphicsContext.currentContext mineLinearPaint]) {
        color.red=mineSRGBToLinear(color.red);color.green=mineSRGBToLinear(color.green);color.blue=mineSRGBToLinear(color.blue);
    }
    return a<<24 | ((channel(color.red)*a+127)/255)<<16 |
           ((channel(color.green)*a+127)/255)<<8 | (channel(color.blue)*a+127)/255;
}
- (BOOL)isEqual:(id)other {
    if (other == self) return YES;
    if(![other isKindOfClass:NSColor.class])return NO;
    NSColor *color=other;
    if (_dynamicProvider || color->_dynamicProvider)
        return _dynamicProvider == color->_dynamicProvider &&
            (_assetName == color->_assetName || [_assetName isEqual:color->_assetName]) &&
            _semanticAlphaOverride == color->_semanticAlphaOverride && (!_semanticAlphaOverride || _alpha == color->_alpha);
    if (_patternImage || color->_patternImage)
        return _patternImage == color->_patternImage && _alpha == color->_alpha;
    if(self.colorSpace.colorSpaceModel==NSCMYKColorSpaceModel||color.colorSpace.colorSpaceModel==NSCMYKColorSpaceModel){if(self.colorSpace.colorSpaceModel!=color.colorSpace.colorSpaceModel)return NO;CGFloat a[5],b[5];[self getComponents:a];[color getComponents:b];return !memcmp(a,b,5*sizeof(CGFloat));}
    if (_assetName || color->_assetName)
        return [_assetName isEqual:color->_assetName] &&
            ((_catalogName || color->_catalogName) ? [_catalogName isEqual:color->_catalogName] :
             [_assetBundle.bundlePath isEqual:color->_assetBundle.bundlePath]) &&
            _semanticAlphaOverride==color->_semanticAlphaOverride && (!_semanticAlphaOverride || _alpha==color->_alpha);
    if(_semanticRole || color->_semanticRole)
        return _semanticRole==color->_semanticRole && _semanticAlphaOverride==color->_semanticAlphaOverride &&
            (!_semanticAlphaOverride || _alpha==color->_alpha);
    MineColorComponents value=[color mineComponents];
    return _red==value.red&&_green==value.green&&_blue==value.blue&&_alpha==value.alpha;
}
- (NSUInteger)hash {
    if (_dynamicProvider) return (NSUInteger)(uintptr_t)_dynamicProvider ^ _assetName.hash ^
        (_semanticAlphaOverride ? channel(_alpha) : 256);
    if (_patternImage) return _patternImage.hash ^ channel(_alpha);
    if(self.colorSpace.colorSpaceModel==NSCMYKColorSpaceModel){NSUInteger result=0;for(unsigned n=0;n<5;n++)result=result*31+channel(_mineValues[n]);return result;}
    if (_assetName) return _assetName.hash ^ (_catalogName ?: _assetBundle.bundlePath).hash ^ (_semanticAlphaOverride ? channel(_alpha) : 256);
    return _semanticRole ? (_semanticRole<<8)^(_semanticAlphaOverride ? channel(_alpha) : 256) : self.minePixel;
}
- (id)copyWithZone:(NSZone *)zone {
    return [self retain];
}
- (void)dealloc {[_patternImage release];[_mineSpace release];[_assetName release];[_assetBundle release];[_catalogName release];[_dynamicProvider release];[super dealloc];}
@end

@interface MineGPUClip : NSObject {
  @public uint64_t renderer,handle;
}
@end
@implementation MineGPUClip
- (void)dealloc { if(handle)mine_ui_gpu_clip_release(renderer,handle);[super dealloc]; }
@end
typedef struct {
    __unsafe_unretained NSView *view;
    BOOL explicitFlipped;
    NSRect clip;
    NSAffineTransformStruct matrix;
    __unsafe_unretained NSData *mask;
    __unsafe_unretained NSShadow *shadow;
    __unsafe_unretained MineGPUClip *gpuClip;
    __unsafe_unretained NSColor *fillPattern, *strokePattern;
    uint32_t fill, stroke;
    NSUInteger focusRingPlacementPlusOne;
} RasterState;
typedef struct SavedState {
    RasterState saved;
    CGContextRef graphicsPort;
    BOOL sharedQuartzState;
    struct SavedState *prior;
    NSUInteger compositingOperation;
} SavedState;
@interface NSGraphicsContext () {
  @package
    uint32_t *_pixels;
    NSUInteger _width, _height;
    CGFloat _backingScale;
    NSPoint _mineWindowOffset;
    RasterState _state;
    __unsafe_unretained NSView *_geometryView;
    uint64_t _geometryGeneration;
    NSAffineTransformStruct _geometryBase;
    NSRect _geometryClip;
    BOOL _linearPaint;
    SavedState *_stack;
    CGContextRef _graphicsPort;
    BOOL _capturingShadow,_borrowedPixels,_externalCGContext,_shouldAntialias;
    NSUInteger _imageInterpolation,_compositingOperation;
    NSPoint _patternPhase;
    NSBitmapImageRep *_bitmapRep;
    uint64_t _gpu;
    NSString *_gpuFailure;
}
@end
/* Class save/restore also restores which context was current on this thread. */
@interface MineGraphicsThread : NSObject {
  @public
    NSGraphicsContext *current;
    NSMutableArray *contexts;
}
@end
@implementation MineGraphicsThread
- (void)dealloc {
    [current release];
    [contexts release];
    [super dealloc];
}
@end
// The key owns the state and its saved contexts. Clear the fast lookup first
// so later pthread destructors may safely set up another drawing context.
static _Thread_local MineGraphicsThread *graphicsThread;
static pthread_key_t graphicsThreadKey;
static pthread_once_t graphicsThreadOnce = PTHREAD_ONCE_INIT;
static void releaseGraphicsThread(void *state) {
    graphicsThread = nil;
    [(MineGraphicsThread *)state release];
}
static void createGraphicsThreadKey(void) {
    if (pthread_key_create(&graphicsThreadKey, releaseGraphicsThread)) abort();
}
static MineGraphicsThread *threadState(void) {
    if (graphicsThread) return graphicsThread;
    pthread_once(&graphicsThreadOnce, createGraphicsThreadKey);
    MineGraphicsThread *state = [MineGraphicsThread new];
    state->contexts = [NSMutableArray new];
    if (pthread_setspecific(graphicsThreadKey, state)) {
        [state release];
        mineRaise(NSInternalInconsistencyException, @"Could not establish the thread's drawing context");
    }
    graphicsThread = state;
    return state;
}
@implementation NSGraphicsContext
- (instancetype)init {
    if ((self = [super init])) _compositingOperation = NSCompositeSourceOver;
    return self;
}
+ (instancetype)mineContextWithPixels:(uint32_t *)pixels
                                width:(NSUInteger)width
                               height:(NSUInteger)height {
    return [self mineContextWithPixels:pixels width:width height:height backingScale:1];
}
+ (instancetype)mineContextWithPixels:(uint32_t *)pixels
                                width:(NSUInteger)width
                               height:(NSUInteger)height
                         backingScale:(CGFloat)scale {
    if (!isfinite(scale) || scale <= 0)
        mineRaise(NSInvalidArgumentException, @"Invalid bitmap backing scale");
    NSGraphicsContext *c = [[[self alloc] init] autorelease];
    c->_pixels = pixels;
    c->_width = width;
    c->_height = height;
    c->_backingScale = scale;
    c->_state.clip = NSMakeRect(0, 0, width, height);
    c->_state.matrix = mineIdentity();
    c->_state.fill = c->_state.stroke = 0xff000000;
    c->_shouldAntialias = YES;
    return c;
}
+ (NSGraphicsContext *)graphicsContextWithBitmapImageRep:(NSBitmapImageRep *)rep {
    if (![rep isKindOfClass:NSBitmapImageRep.class]) return nil;
    NSInteger w = rep.pixelsWide, h = rep.pixelsHigh;
    if (w <= 0 || h <= 0) return nil;
    unsigned char *src = rep.bitmapData;
    uint32_t *pixels = calloc((size_t)w * (size_t)h, sizeof(uint32_t));
    if (!pixels) return nil;
    if (src && !rep.isPlanar && rep.bitsPerSample == 8 && (rep.samplesPerPixel == 3 || rep.samplesPerPixel == 4)) {
        NSInteger rowBytes = rep.bytesPerRow;
        NSInteger spp = rep.samplesPerPixel;
        NSBitmapFormat fmt = rep.bitmapFormat;
        BOOL hasAlpha = rep.hasAlpha && spp == 4;
        BOOL alphaFirst = hasAlpha && (fmt & NSBitmapFormatAlphaFirst);
        BOOL rev32 = spp == 4 && (fmt & NSBitmapFormatThirtyTwoBitLittleEndian);
        BOOL nonPremul = hasAlpha && (fmt & NSBitmapFormatAlphaNonpremultiplied);
        for (NSInteger y = 0; y < h; ++y) {
            const unsigned char *row = src + y * rowBytes;
            for (NSInteger x = 0; x < w; ++x) {
                const unsigned char *p = row + x * spp;
                unsigned char c[4] = {0, 0, 0, 255};
                for (NSInteger i = 0; i < spp; ++i) c[i] = p[rev32 ? (3 - i) : i];
                unsigned a = hasAlpha ? c[alphaFirst ? 0 : 3] : 255;
                unsigned r = c[alphaFirst ? 1 : 0];
                unsigned g = c[alphaFirst ? 2 : 1];
                unsigned b = c[alphaFirst ? 3 : 2];
                if (nonPremul && a < 255) {
                    r = (r * a + 127) / 255;
                    g = (g * a + 127) / 255;
                    b = (b * a + 127) / 255;
                }
                pixels[(size_t)y * (size_t)w + (size_t)x] = (a << 24) | (r << 16) | (g << 8) | b;
            }
        }
    }
    CGFloat scale = (rep.size.width > 0 && isfinite(rep.size.width)) ? ((CGFloat)w / rep.size.width) : 1.0;
    if (!isfinite(scale) || scale <= 0) scale = 1.0;
    NSGraphicsContext *ctx = [self mineContextWithPixels:pixels width:(NSUInteger)w height:(NSUInteger)h backingScale:scale];
    ctx->_bitmapRep = [rep retain];
    return ctx;
}
+ (NSGraphicsContext *)graphicsContextWithCGContext:(CGContextRef)cg flipped:(BOOL)initialFlippedState {
    if (!cg) return nil;
    size_t w = CGBitmapContextGetWidth(cg);
    size_t h = CGBitmapContextGetHeight(cg);
    NSGraphicsContext *ctx = [self mineContextWithBorrowedPixels:NULL width:w height:h backingScale:1.0];
    ctx->_graphicsPort = CGContextRetain(cg);
    ctx->_externalCGContext = YES;
    ctx->_state.explicitFlipped = initialFlippedState;
    return ctx;
}
+ (NSGraphicsContext *)graphicsContextWithGraphicsPort:(void *)graphicsPort flipped:(BOOL)initialFlippedState {
    return [self graphicsContextWithCGContext:(CGContextRef)graphicsPort flipped:initialFlippedState];
}
+ (NSGraphicsContext *)graphicsContextWithWindow:(NSWindow *)window {
    (void)window;
    return [self currentContext];
}
- (BOOL)isDrawingToScreen {
    return !_bitmapRep && !_externalCGContext;
}
+ (BOOL)currentContextDrawingToScreen {
    NSGraphicsContext *c = [self currentContext];
    return c ? [c isDrawingToScreen] : YES;
}
- (void)mineFlushBitmapRep {
    if (!_bitmapRep || !_pixels) return;
    unsigned char *dst = _bitmapRep.bitmapData;
    if (!dst || _bitmapRep.isPlanar || _bitmapRep.bitsPerSample != 8) return;
    NSInteger w = _bitmapRep.pixelsWide, h = _bitmapRep.pixelsHigh;
    if ((NSUInteger)w != _width || (NSUInteger)h != _height) return;
    NSInteger spp = _bitmapRep.samplesPerPixel;
    if (spp != 3 && spp != 4) return;
    NSInteger rowBytes = _bitmapRep.bytesPerRow;
    NSBitmapFormat fmt = _bitmapRep.bitmapFormat;
    BOOL hasAlpha = _bitmapRep.hasAlpha && spp == 4;
    BOOL alphaFirst = hasAlpha && (fmt & NSBitmapFormatAlphaFirst);
    BOOL rev32 = spp == 4 && (fmt & NSBitmapFormatThirtyTwoBitLittleEndian);
    BOOL nonPremul = hasAlpha && (fmt & NSBitmapFormatAlphaNonpremultiplied);
    for (NSInteger y = 0; y < h; ++y) {
        unsigned char *row = dst + y * rowBytes;
        for (NSInteger x = 0; x < w; ++x) {
            uint32_t px = _pixels[(size_t)y * (size_t)w + (size_t)x];
            unsigned a = (px >> 24) & 255;
            unsigned r = (px >> 16) & 255;
            unsigned g = (px >> 8) & 255;
            unsigned b = px & 255;
            if (nonPremul && a > 0 && a < 255) {
                r = (r * 255 + a / 2) / a; if (r > 255) r = 255;
                g = (g * 255 + a / 2) / a; if (g > 255) g = 255;
                b = (b * 255 + a / 2) / a; if (b > 255) b = 255;
            }
            unsigned char c[4];
            if (hasAlpha) {
                if (alphaFirst) { c[0] = (unsigned char)a; c[1] = (unsigned char)r; c[2] = (unsigned char)g; c[3] = (unsigned char)b; }
                else { c[0] = (unsigned char)r; c[1] = (unsigned char)g; c[2] = (unsigned char)b; c[3] = (unsigned char)a; }
            } else {
                c[0] = (unsigned char)r; c[1] = (unsigned char)g; c[2] = (unsigned char)b; c[3] = 255;
            }
            unsigned char *p = row + x * spp;
            for (NSInteger i = 0; i < spp; ++i) p[rev32 ? (3 - i) : i] = c[i];
        }
    }
}
- (void)flushGraphics {
    [self mineFlushBitmapRep];
}
- (BOOL)shouldAntialias { return _shouldAntialias; }
- (void)setShouldAntialias:(BOOL)flag { _shouldAntialias = !!flag; }
- (NSUInteger)imageInterpolation { return _imageInterpolation; }
- (void)setImageInterpolation:(NSUInteger)interp { _imageInterpolation = interp; }
- (NSUInteger)compositingOperation { return _compositingOperation; }
- (void)setCompositingOperation:(NSUInteger)op { _compositingOperation = op; }
- (NSPoint)patternPhase { return _patternPhase; }
- (void)setPatternPhase:(NSPoint)phase { _patternPhase = phase; }
+ (instancetype)mineContextWithBorrowedPixels:(uint32_t *)pixels width:(NSUInteger)width height:(NSUInteger)height backingScale:(CGFloat)scale {
    NSGraphicsContext *context=[self mineContextWithPixels:pixels width:width height:height backingScale:scale];
    context->_borrowedPixels=YES;return context;
}
+ (instancetype)mineContextWithGPU:(uint64_t)gpu width:(NSUInteger)width height:(NSUInteger)height backingScale:(CGFloat)scale {
    if(!gpu)mineRaise(NSInvalidArgumentException,@"Missing GPU UI target");
    NSGraphicsContext *context=[self mineContextWithPixels:NULL width:width height:height backingScale:scale];
    context->_gpu=gpu;return context;
}
- (NSString *)mineGPUFailure { return _gpuFailure; }
- (void)mineRequireCPU:(NSString *)reason { if(_gpu && !_gpuFailure)_gpuFailure=[reason copy]; }
static void quartzBitmapAccess(void *owner, const char *operation) {
    NSGraphicsContext *context = owner;
    if (!context.mineGPUFailure) [context mineRequireCPU:[NSString stringWithUTF8String:operation]];
}
static bool quartzSolidRectangle(void *owner, CGRect rect, uint32_t argb) {
    NSGraphicsContext *context = owner;
    if (context.mineGPUFailure) return false;
    MineCanvas canvas = context.mineCanvas;
    struct mine_ui_gpu_state state = {1, 0, 0, 1, 0, 0,
        0, 0, (int32_t)canvas.width, (int32_t)canvas.height, argb, MINE_UI_SOURCE_OVER, canvas.gpuMask};
    struct mine_ui_gpu_rect target = {rect.origin.x, rect.origin.y, rect.size.width, rect.size.height};
    return mine_ui_gpu_rect(canvas.gpu, &state, &target) == 0;
}
+ (NSGraphicsContext *)currentContext {
    return threadState()->current;
}
+ (void)setCurrentContext:(NSGraphicsContext *)context {
    MineGraphicsThread *s = threadState();
    NSGraphicsContext *old = s->current;
    if (old && old != context) [old mineFlushBitmapRep];
    s->current = [context retain];
    [old release];
}
+ (void)saveGraphicsState {
    MineGraphicsThread *s = threadState();
    [s->current saveGraphicsState];
    [s->contexts addObject:s->current ?: (id)NSNull.null];
}
+ (void)restoreGraphicsState {
    MineGraphicsThread *s = threadState();
    NSUInteger n = s->contexts.count;
    if (!n)
        mineRaise(NSInternalInconsistencyException, @"No saved graphics context");
    id saved = [s->contexts lastObject];
    [self setCurrentContext:saved == NSNull.null ? nil : saved];
    [s->contexts removeLastObject];
    [s->current restoreGraphicsState];
}
- (void)saveGraphicsState {
    SavedState *entry = mineAlloc(1, sizeof(*entry));
    entry->saved = _state;
    entry->compositingOperation = _compositingOperation;
    entry->sharedQuartzState = [self mineActiveQuartzTarget] != NULL;
    if (entry->sharedQuartzState) {
        CGContextSaveGState(_graphicsPort);
        entry->graphicsPort = NULL;
    } else {
        entry->graphicsPort = _graphicsPort;
        _graphicsPort = NULL;
    }
    [_state.mask retain];
    [_state.shadow retain];
    [_state.gpuClip retain];
    [_state.fillPattern retain];
    [_state.strokePattern retain];
    entry->prior = _stack;
    _stack = entry;
}
- (void)restoreGraphicsState {
    if (!_stack)
        mineRaise(NSInternalInconsistencyException, @"No saved drawing state");
    SavedState *entry = _stack;
    _stack = entry->prior;
    if (entry->sharedQuartzState) {
        CGContextRestoreGState(_graphicsPort);
    } else {
        if (_gpu) mine_cgcontext_set_drawing_callbacks(_graphicsPort, NULL, NULL, NULL);
        CGContextRelease(_graphicsPort);
        _graphicsPort = entry->graphicsPort;
    }
    [_state.mask release];
    [_state.shadow release];
    [_state.gpuClip release];
    [_state.fillPattern release];
    [_state.strokePattern release];
    _state = entry->saved;
    _compositingOperation = entry->compositingOperation;
    free(entry);
}
- (void)mineSetShadow:(NSShadow *)shadow {
    NSShadow *copy=[shadow copy]; [_state.shadow release]; _state.shadow=copy;
}
- (void)mineRenderFocusRing:(void (^)(void))capture {
    if (_gpu) { [self mineRequireCPU:@"Legacy focus-ring coverage on GPU target"];return; }
    if (!_pixels || !_width || !_height || _height>SIZE_MAX/_width) return;
    MineCanvas destination=self.mineCanvas;
    uint32_t *mask=calloc(_width*_height,sizeof(*mask));
    if (!mask) return;
    @try {
        [self saveGraphicsState];
        _pixels=mask;
        @try {
            [_state.shadow release];_state.shadow=nil;
            capture();
        } @finally {
            _pixels=destination.pixels;
            [self restoreGraphicsState];
        }
        uint32_t accent=NSColor.keyboardFocusIndicatorColor.minePixel;
        mineCompositeFocusRing(destination,mask,accent,_backingScale);
    } @finally { free(mask); }
}
- (BOOL)mineDrawWithFocusRing:(void (^)(void))draw outline:(void (^)(void))outline {
    NSUInteger active=_state.focusRingPlacementPlusOne;
    if (!active || _capturingShadow) return NO;
    NSFocusRingPlacement placement=active-1;
    void (^drawOutline)(void)=outline ?: ^{ [self mineRenderFocusRing:draw]; };
    _state.focusRingPlacementPlusOne=0;
    @try {
        if (placement!=NSFocusRingAbove) drawOutline();
        if (placement!=NSFocusRingOnly) draw();
        if (placement==NSFocusRingAbove) drawOutline();
    } @finally { _state.focusRingPlacementPlusOne=active; }
    return YES;
}
- (void)mineSetFocusRingPlacement:(NSFocusRingPlacement)placement {
    _state.focusRingPlacementPlusOne=placement+1;
}
- (void)mineShadowForDrawing:(void (^)(void))capture {
    if(_gpu && _state.shadow.shadowColor && _state.shadow.shadowColor.alphaComponent>0) {
        [self mineRequireCPU:@"GPU shadow not implemented"];return;
    }
    if (_capturingShadow || !_state.shadow.shadowColor || !_pixels) return;
    MineCanvas destination=self.mineCanvas;
    uint32_t *layer=calloc(_width*_height,sizeof(*layer));
    if (!layer) mineRaise(NSMallocException,@"Could not allocate shadow mask");
    @try {
        [self saveGraphicsState];
        _pixels=layer; _capturingShadow=YES;
        @try {
            [_state.mask release]; _state.mask=nil;
            _state.clip=NSMakeRect(0,0,_width,_height);
            capture();
        } @finally {
            _pixels=destination.pixels; _capturingShadow=NO;
            [self restoreGraphicsState];
        }
        mineCompositeShadow(destination,layer,_state.shadow,_backingScale);
    } @finally { free(layer); }
}
static uint32_t mineEffectSample(const uint32_t *pixels, size_t width, size_t height, double x, double y) {
    if (x <= -1 || x >= width || y <= -1 || y >= height) return 0;
    int left = floor(x), top = floor(y);
    unsigned wx = (unsigned)round((x - left) * 256), wy = (unsigned)round((y - top) * 256);
    uint32_t corners[4] = {0};
    for (int row = 0; row < 2; ++row)
        for (int column = 0; column < 2; ++column) {
            int px = left + column, py = top + row;
            if (px >= 0 && py >= 0 && (size_t)px < width && (size_t)py < height)
                corners[2 * row + column] = pixels[(size_t)py * width + px];
        }
    return mineMixPixels(mineMixPixels(corners[0], corners[1], wx),
                         mineMixPixels(corners[2], corners[3], wx), wy);
}
static void mineBlurEffectPass(const uint32_t *source, uint32_t *destination, size_t width, size_t height,
                               double radius, BOOL vertical) {
    static const double positions[] = {0, -1.3846153846, 1.3846153846, -3.2307692308, 3.2307692308};
    static const unsigned weights[] = {58, 81, 81, 18, 18};
    for (size_t y = 0; y < height; ++y)
        for (size_t x = 0; x < width; ++x) {
            unsigned channels[4] = {0};
            for (size_t i = 0; i < sizeof(positions) / sizeof(positions[0]); ++i) {
                double offset = positions[i] * radius / 1.7;
                uint32_t pixel = mineEffectSample(source, width, height,
                                                  x + (vertical ? 0 : offset), y + (vertical ? offset : 0));
                for (unsigned c = 0; c < 4; ++c) channels[c] += ((pixel >> (8*c)) & 255) * weights[i];
            }
            destination[y*width+x] = ((channels[0]+128)>>8) | (((channels[1]+128)>>8)<<8) |
                                     (((channels[2]+128)>>8)<<16) | (((channels[3]+128)>>8)<<24);
        }
}
static uint32_t mineEffectOver(uint32_t below, uint32_t above) {
    unsigned inverse = 255 - (above >> 24);
    uint32_t output = 0;
    for (unsigned shift = 0; shift < 32; shift += 8) {
        unsigned channel = ((above >> shift) & 255) + (((below >> shift) & 255) * inverse + 127) / 255;
        output |= (channel > 255 ? 255 : channel) << shift;
    }
    return output;
}
- (void)mineDrawEffect:(struct mine_ui_gpu_effect)effect inRect:(NSRect)bounds
               content:(void (^)(void))content mask:(void (^)(void))mask {
    [self mineDrawEffect:effect inRect:bounds projection:NULL color:NULL content:content mask:mask];
}
- (void)mineDrawProjective:(const double *)forward inRect:(NSRect)bounds content:(void (^)(void))content {
    MineProjective projection;
    memcpy(projection.v, forward, sizeof(projection.v));
    struct mine_ui_gpu_effect effect = {.kind=MINE_UI_EFFECT_PROJECTIVE};
    [self mineDrawEffect:effect inRect:bounds projection:&projection color:NULL content:content mask:nil];
}
- (void)mineDrawColorFunction:(const struct mine_color_program *)program uniforms:(const float *)uniforms
                        count:(NSUInteger)count inRect:(NSRect)bounds content:(void (^)(void))content {
    if (!program || !program->count || program->count>MINE_COLOR_LIMIT || count!=program->uniform_count ||
        count>MINE_COLOR_UNIFORMS) return;
    const NSAffineTransformStruct t=self.mineCanvas.transform;
    const double det=t.m11*t.m22-t.m12*t.m21;
    if (!isfinite(det) || fabs(det)<1e-20) return;
    struct mine_ui_gpu_color_effect color={.base={.kind=MINE_UI_EFFECT_COLOR}};
    color.position[0][0]=t.m22/det;
    color.position[0][1]=-t.m21/det;
    color.position[0][2]=(t.m21*t.tY-t.m22*t.tX)/det-NSMinX(bounds);
    color.position[1][0]=-t.m12/det;
    color.position[1][1]=t.m11/det;
    color.position[1][2]=(t.m12*t.tX-t.m11*t.tY)/det-NSMinY(bounds);
    if (count) memcpy(color.uniforms,uniforms,count*sizeof(color.uniforms[0]));
    memcpy(&color.program,program,offsetof(struct mine_color_program,code)+program->count*sizeof(program->code[0]));
    [self mineDrawEffect:color.base inRect:bounds projection:NULL color:&color content:content mask:nil];
}
- (void)mineDrawEffect:(struct mine_ui_gpu_effect)effect inRect:(NSRect)bounds projection:(MineProjective *)projection
                 color:(struct mine_ui_gpu_color_effect *)color
               content:(void (^)(void))content mask:(void (^)(void))mask {
    if (!content || effect.kind == 5 || effect.kind > MINE_UI_EFFECT_COLOR ||
        !isfinite(effect.radius) ||
        !isfinite(effect.offset_x) || !isfinite(effect.offset_y) ||
        (effect.kind == MINE_UI_EFFECT_ALPHA_MASK) != (mask != nil)) return;
    const BOOL drawingGroup=effect.kind==MINE_UI_EFFECT_GROUP && (effect.options&8);
    const BOOL parentLinear=_linearPaint;
    const BOOL groupLinear=drawingGroup?(effect.options&2)!=0:parentLinear;
    if (drawingGroup && parentLinear) effect.options|=4;
    MineCanvas target = self.mineCanvas;
    NSAffineTransformStruct transform = target.transform;
    effect.radius *= fmax(hypot(transform.m11, transform.m12), hypot(transform.m21, transform.m22));
    double x = effect.offset_x, y = effect.offset_y;
    effect.offset_x = transform.m11*x + transform.m21*y;
    effect.offset_y = -(transform.m12*x + transform.m22*y);
    effect.radius = fmin(fmax(effect.radius, 0), fmax(target.width, target.height));
    if (!isfinite(effect.offset_x) || !isfinite(effect.offset_y) ||
        fabs(effect.offset_x) >= 1e8 || fabs(effect.offset_y) >= 1e8) return;

    NSPoint corners[] = {NSMakePoint(NSMinX(bounds), NSMinY(bounds)), NSMakePoint(NSMaxX(bounds), NSMinY(bounds)),
                         NSMakePoint(NSMinX(bounds), NSMaxY(bounds)), NSMakePoint(NSMaxX(bounds), NSMaxY(bounds))};
    for (unsigned i = 0; i < 4; ++i) {
        corners[i] = mineTransformPoint(transform, corners[i]);
        if (!isfinite(corners[i].x) || !isfinite(corners[i].y)) return;
    }
    double left = corners[0].x, right = left, bottom = corners[0].y, top = bottom;
    for (unsigned i = 1; i < 4; ++i) {
        left = fmin(left, corners[i].x); right = fmax(right, corners[i].x);
        bottom = fmin(bottom, corners[i].y); top = fmax(top, corners[i].y);
    }
    double extentX = fabs(effect.offset_x) + ceil(effect.radius*2) + 1;
    double extentY = fabs(effect.offset_y) + ceil(effect.radius*2) + 1;
    NSRect extent = NSIntersectionRect(target.baseClip,
        NSMakeRect(left-extentX, bottom-extentY, right-left+2*extentX, top-bottom+2*extentY));
    NSRect output = extent;
    MineProjective inverse = {0};
    if (projection) {
        CGAffineTransform ctm = {transform.m11,transform.m12,transform.m21,transform.m22,transform.tX,transform.tY};
        MineProjective device = mineProjectiveFromAffine(ctm), userFromDevice;
        if (!mineProjectiveInvert(device, &userFromDevice)) return;
        MineProjective mapped = mineProjectiveMultiply(device, mineProjectiveMultiply(*projection, userFromDevice));
        if (!mineProjectiveInvert(mapped, &inverse)) return;
        bool behindCamera = false;
        for (unsigned i = 0; i < 4; ++i) {
            double x = corners[i].x, y = corners[i].y;
            if (mapped.v[2][0]*x + mapped.v[2][1]*y + mapped.v[2][2] <= 0 ||
                !mineProjectivePoint(mapped, &x, &y)) { behindCamera = true; break; }
            if (i == 0) { left = right = x; bottom = top = y; }
            else { left = fmin(left,x); right = fmax(right,x); bottom = fmin(bottom,y); top = fmax(top,y); }
        }
        // A polygon crossing the eye plane may intersect any point of the viewport.
        output = behindCamera ? target.baseClip : NSMakeRect(left-1, bottom-1, right-left+2, top-bottom+2);
    }
    if (effect.kind == MINE_UI_EFFECT_OPAQUE_BLUR || color || (drawingGroup && (effect.options&1)))
        output = NSIntersectionRect(output, NSMakeRect(left, bottom, right-left, top-bottom));
    NSRect result = NSIntersectionRect(output, target.clip);
    if (NSIsEmptyRect(result)) return;

    if (target.gpu) {
        if (self.mineGPUFailure) return;
        target.clip = result;
        struct mine_ui_gpu_state state = mineGPUState(target, 0, MINE_UI_SOURCE_OVER);
        unsigned layers = 0;
        [self saveGraphicsState];
        @try {
            // Parent coverage is applied once during composition. Clips made
            // by the recorded content still operate on the transparent layer.
            [self mineInstallClipRect:extent replacing:YES];
            if (mine_ui_gpu_effect_begin(target.gpu)) {
                [self mineRequireCPU:@"GPU effect allocation failed"];
                return;
            }
            ++layers;
            [self saveGraphicsState];
            @try { _linearPaint=groupLinear;content(); } @finally { _linearPaint=parentLinear;[self restoreGraphicsState]; }
            if (mask) {
                if (mine_ui_gpu_effect_begin(target.gpu)) {
                    [self mineRequireCPU:@"GPU mask allocation failed"];
                    return;
                }
                ++layers;
                mask();
            }
            struct mine_ui_gpu_projective_effect projected;
            if (projection) {
                projected.base = effect;
                memcpy(projected.inverse, inverse.v, sizeof(projected.inverse));
            }
            if (mine_ui_gpu_effect_end(target.gpu, &state, color ? &color->base : projection ? &projected.base : &effect))
                [self mineRequireCPU:@"GPU effect composition failed"];
            layers = 0;
        } @finally {
            while (layers) { mine_ui_gpu_effect_cancel(target.gpu); --layers; }
            [self restoreGraphicsState];
        }
        return;
    }
    if (!target.pixels || !target.width || target.height > SIZE_MAX / target.width / sizeof(uint32_t)) return;
    size_t count = target.width * target.height;
    uint32_t *source = calloc(count, sizeof(*source));
    uint32_t *filtered = mask || effect.radius > 0 ? calloc(count, sizeof(*filtered)) : NULL;
    uint32_t *scratch = effect.radius > 0 && !mask ? calloc(count, sizeof(*scratch)) : NULL;
    if (!source || ((mask || effect.radius > 0) && !filtered) || (effect.radius > 0 && !mask && !scratch)) {
        free(source); free(filtered); free(scratch);
        mineRaise(NSMallocException, @"Could not allocate drawing effect");
    }
    @try {
        [self saveGraphicsState];
        @try {
            [self mineInstallClip:nil bounds:extent];
            _pixels = source;
            [self saveGraphicsState];
            @try { _linearPaint=groupLinear;content(); } @finally { _linearPaint=parentLinear;[self restoreGraphicsState]; }
            if (mask) { _pixels = filtered; mask(); }
        } @finally {
            _pixels = target.pixels;
            [self restoreGraphicsState];
        }
        if (scratch) {
            mineBlurEffectPass(source, scratch, target.width, target.height, effect.radius, NO);
            mineBlurEffectPass(scratch, filtered, target.width, target.height, effect.radius, YES);
        }
        const uint32_t *image = filtered ?: source;
        const unsigned xStart = floor(NSMinX(result)), xEnd = ceil(NSMaxX(result));
        const unsigned yStart = target.height-ceil(NSMaxY(result)), yEnd = target.height-floor(NSMinY(result));
        for (unsigned row = yStart; row < yEnd; ++row)
            for (unsigned col = xStart; col < xEnd; ++col) {
                size_t index = (size_t)row*target.width+col;
                uint32_t pixel = source[index];
                if (effect.kind == MINE_UI_EFFECT_BLEND) {
                    if (pixel >> 24) target.pixels[index] = mine_cg_blend_pixels(pixel, target.pixels[index],
                        effect.options, target.mask ? target.mask[index] : 255);
                    continue;
                }
                if (color) pixel=mineColorEffectPixel(color,pixel,col+.5,target.height-row-.5);
                else if (projection) {
                    double px = col + .5, py = target.height - row - .5;
                    const double *w = inverse.v[2];
                    if (w[0]*px + w[1]*py + w[2] <= 0 || !mineProjectivePoint(inverse, &px, &py)) continue;
                    pixel = mineEffectSample(source, target.width, target.height, px-.5, target.height-py-.5);
                } else if (effect.kind == MINE_UI_EFFECT_GROUP) {
                    unsigned alpha=pixel>>24;
                    if (drawingGroup && (effect.options&1)) alpha=255;
                    if (drawingGroup && groupLinear!=parentLinear && alpha) {
                        uint32_t converted=alpha<<24;
                        for (unsigned shift=0;shift<24;shift+=8) {
                            double component=((pixel>>shift)&255)/(double)alpha;
                            double value=groupLinear?mineLinearToSRGB(component):mineSRGBToLinear(component);
                            converted|=channel(value*alpha/255.)<<shift;
                        }
                        pixel=converted;
                    } else pixel=(pixel&0xffffff)|(alpha<<24);
                    pixel=mineMixPixels(0,pixel,((effect.color>>24)*256+127)/255);
                }
                else if (effect.kind == MINE_UI_EFFECT_BLUR) pixel = image[index];
                else if (effect.kind == MINE_UI_EFFECT_OPAQUE_BLUR) {
                    uint32_t sample = image[index], alpha = sample >> 24;
                    pixel = 0xff000000;
                    if (alpha) for (unsigned shift = 0; shift < 24; shift += 8) {
                        unsigned channel = (((sample>>shift)&255)*255+alpha/2)/alpha;
                        pixel |= (channel > 255 ? 255 : channel) << shift;
                    }
                }
                else if (effect.kind == MINE_UI_EFFECT_ALPHA_MASK) pixel = mineMixPixels(0, pixel, ((image[index]>>24)*256+127)/255);
                else {
                    BOOL inner = effect.kind == MINE_UI_EFFECT_INNER_SHADOW;
                    int direction = inner ? 1 : -1;
                    unsigned alpha = mineEffectSample(image, target.width, target.height,
                        col + direction*effect.offset_x, row + direction*effect.offset_y) >> 24;
                    if (inner || (effect.options & MINE_UI_SHADOW_INVERTS_ALPHA)) alpha = 255-alpha;
                    uint32_t shade = mineMixPixels(0, effect.color, (alpha*256+127)/255);
                    if (inner) {
                        unsigned coverage = pixel >> 24;
                        uint32_t darkened = coverage << 24;
                        for (unsigned shift = 0; shift < 24; shift += 8) {
                            unsigned value = (((pixel >> shift)&255)*(255-(shade>>24)) + ((shade >> shift)&255)*coverage + 127)/255;
                            darkened |= value << shift;
                        }
                        pixel = darkened;
                    } else if (effect.options & MINE_UI_SHADOW_ONLY) pixel = shade;
                    else if (effect.options & MINE_UI_SHADOW_ABOVE) pixel = mineEffectOver(pixel, shade);
                    else pixel = mineEffectOver(shade, pixel);
                }
                if (target.mask) pixel = mineMixPixels(0, pixel, (target.mask[index]*256+127)/255);
                target.pixels[index] = mineEffectOver(target.pixels[index], pixel);
            }
    } @finally { free(source); free(filtered); free(scratch); }
}
- (BOOL)mineLinearPaint { return _linearPaint; }
- (NSAppearance *)mineColorAppearance {
    return _state.view.effectiveAppearance ?: NSApp.effectiveAppearance;
}
- (BOOL)isFlipped {
    return _state.view ? _state.view.isFlipped : _state.explicitFlipped;
}
- (void)mineSetFlipped:(BOOL)flipped {
    _state.explicitFlipped = flipped;
}
- (void)mineSetWindowOffset:(NSPoint)offset {
    _mineWindowOffset = offset;
    _geometryGeneration = 0;
}
- (void)mineSetView:(NSView *)view {
    _state.view = view;
    // Recompute geometry on first use in each drawRect:, including subclasses
    // whose flipped/visible geometry depends on their own drawing state.
    _geometryGeneration = 0;
}
- (NSView *)mineDrawingView { return _state.view; }
- (NSRect)mineWindowRectToDevice:(NSRect)rect {
    return NSMakeRect((rect.origin.x+_mineWindowOffset.x) * _backingScale,
                      (rect.origin.y+_mineWindowOffset.y) * _backingScale,
                      rect.size.width * _backingScale, rect.size.height * _backingScale);
}
- (MineCanvas)mineCanvas {
    NSAffineTransformStruct base = mineIdentity();
    NSRect baseClip = NSMakeRect(0, 0, _width, _height);
    NSView *v = _state.view;
    if (v) {
        uint64_t generation = mineViewGeometryGeneration();
        if (_geometryGeneration != generation || _geometryView != v) {
            NSPoint o = [v convertPoint:NSZeroPoint toView:nil],
                    x = [v convertPoint:NSMakePoint(1, 0) toView:nil],
                    y = [v convertPoint:NSMakePoint(0, 1) toView:nil];
            _geometryBase = (NSAffineTransformStruct){x.x-o.x, x.y-o.y, y.x-o.x, y.y-o.y, o.x, o.y};
            _geometryClip = NSIntersectionRect(baseClip,
                [self mineWindowRectToDevice:[v convertRect:v.visibleRect toView:nil]]);
            _geometryView = v;
            _geometryGeneration = generation;
        }
        base = _geometryBase;
        baseClip = _geometryClip;
    }
    base = mineCompose((NSAffineTransformStruct){_backingScale, 0, 0, _backingScale,
                        _mineWindowOffset.x*_backingScale,_mineWindowOffset.y*_backingScale}, base);
    return (MineCanvas){_pixels,     _width,        _height,
                        _state.clip, baseClip,      _state.mask.bytes,
                        _state.fill, _state.stroke, mineCompose(base, _state.matrix),_gpu,_state.gpuClip ? _state.gpuClip->handle : 0};
}
- (CGContextRef)CGContext {
    if (_graphicsPort) return _graphicsPort;
    MineCanvas canvas = self.mineCanvas;
    if (!canvas.width || !canvas.height) return NULL;
    // Keep a real port for state queries. Bitmap operations mark the GPU pass
    // for replay so Quartz and AppKit draws still share the same pixels.
    CGColorSpaceRef space = CGColorSpaceCreateDeviceRGB();
    _graphicsPort = CGBitmapContextCreate(canvas.pixels, canvas.width, canvas.height, 8, 0, space,
                                          kCGImageAlphaPremultipliedFirst | kCGBitmapByteOrder32Little);
    CGColorSpaceRelease(space);
    if (!_graphicsPort) return NULL;
    uint32_t colors[] = { _state.fill, _state.stroke };
    for (unsigned i = 0; i < 2; ++i) {
        NSColor *pattern = i ? _state.strokePattern : _state.fillPattern;
        if (pattern) {
            CGColorRef color = [pattern minePatternColorWithScale:_backingScale];
            if (i) CGContextSetStrokeColorWithColor(_graphicsPort, color);
            else CGContextSetFillColorWithColor(_graphicsPort, color);
        } else {
            uint32_t pixel = colors[i];
            CGFloat alpha = pixel >> 24;
            CGFloat inv = alpha ? 1 / alpha : 0;
            CGFloat red = ((pixel >> 16) & 255) * inv, green = ((pixel >> 8) & 255) * inv, blue = (pixel & 255) * inv;
            if (i) CGContextSetRGBStrokeColor(_graphicsPort, red, green, blue, alpha / 255);
            else CGContextSetRGBFillColor(_graphicsPort, red, green, blue, alpha / 255);
        }
    }
    if (canvas.gpu) mine_cgcontext_set_drawing_callbacks(_graphicsPort, quartzBitmapAccess, quartzSolidRectangle, self);
    CGContextClipToRect(_graphicsPort, NSIntersectionRect(canvas.clip, canvas.baseClip));
    NSAffineTransformStruct transform = canvas.transform;
    CGContextConcatCTM(_graphicsPort, CGAffineTransformMake(transform.m11, transform.m12,
                                                            transform.m21, transform.m22,
                                                            transform.tX, transform.tY));
    return _graphicsPort;
}
- (void *)graphicsPort { return self.CGContext; }
- (CGContextRef)mineActiveQuartzTarget {
    return _graphicsPort && (_externalCGContext || mine_cgcontext_has_layer(_graphicsPort)) ? _graphicsPort : NULL;
}
- (BOOL)mineHasPatternForStroke:(BOOL)stroke {
    return (stroke ? _state.strokePattern : _state.fillPattern) != nil;
}
- (CGColorRef)minePatternForStroke:(BOOL)stroke {
    NSColor *pattern = stroke ? _state.strokePattern : _state.fillPattern;
    return [pattern minePatternColorWithScale:_backingScale];
}
- (void)mineSetTransform:(NSAffineTransformStruct)t append:(BOOL)append {
    CGContextRef target = [self mineActiveQuartzTarget];
    if (target) {
        if (!append) {
            NSAffineTransformStruct old = _state.matrix;
            CGContextConcatCTM(target, CGAffineTransformInvert(CGAffineTransformMake(
                old.m11, old.m12, old.m21, old.m22, old.tX, old.tY)));
        }
        CGContextConcatCTM(target, CGAffineTransformMake(t.m11,t.m12,t.m21,t.m22,t.tX,t.tY));
    }
    _state.matrix = append ? mineCompose(_state.matrix, t) : t;
}
- (void)mineInstallClip:(NSData *)mask bounds:(NSRect)bounds {
    if(_gpu){[self mineRequireCPU:@"CPU coverage mask on GPU target"];return;}
    NSData *old = _state.mask;
    _state.mask = [mask retain];
    _state.clip = bounds;
    [old release];
}
- (void)mineInstallGPUClip:(uint64_t)clip bounds:(NSRect)bounds {
    if(!_gpu)return;
    MineGPUClip *value=nil;
    if(clip){value=[MineGPUClip new];value->renderer=_gpu;value->handle=clip;}
    [_state.gpuClip release];_state.gpuClip=value;_state.clip=bounds;
}
- (void)mineInstallClipRect:(NSRect)bounds replacing:(BOOL)replace {
    if (replace) {
        [_state.gpuClip release];
        [_state.mask release];
        _state.gpuClip = nil;
        _state.mask = nil;
    }
    _state.clip = bounds;
}
- (void)mineDrawGlyphs:(const struct mine_glyph *)glyphs
                 count:(uint32_t)count
                  font:(NSFont *)font
                    at:(NSPoint)point
                 color:(NSColor *)color {
    if ([self mineActiveQuartzTarget]) {
        if (!count) return;
        CTFontRef baseFont = [font mineCoreTextFont];
        if (!baseFont) return;
        CGGlyph *ids = mineAlloc(count, sizeof(*ids));
        CGPoint *positions = NULL;
        CGContextRef context = _graphicsPort;
        CGContextSaveGState(context);
        @try {
            positions = mineAlloc(count, sizeof(*positions));
            const BOOL flipped = self.isFlipped;
            point.y += flipped ? font.ascender : -font.descender;
            CGContextTranslateCTM(context, point.x, point.y);
            if (flipped) CGContextScaleCTM(context, 1, -1);
            CGContextSetTextMatrix(context, CGAffineTransformIdentity);
            CGContextSetTextDrawingMode(context, kCGTextFill);
            CGContextSetFillColorWithColor(context, color.CGColor);
            CGAffineTransform fontMatrix = mine_ctfont_matrix(baseFont);
            fontMatrix.tx = fontMatrix.ty = 0;
            CGPoint pen = CGPointZero;
            uint32_t start = 0;
            for (uint32_t i = 0; i < count; ++i) {
                const struct mine_glyph *glyph = &glyphs[i];
                ids[i] = (CGGlyph)glyph->glyph;
                positions[i] = CGPointApplyAffineTransform(
                    CGPointMake(pen.x + glyph->xOffset, pen.y + glyph->yOffset), fontMatrix);
                pen.x += glyph->xAdvance;
                pen.y += glyph->yAdvance;
                if (i + 1 == count || glyph->font_slot != glyphs[i + 1].font_slot) {
                    CTFontRef face = mine_ctfont_copy_slot(baseFont, glyph->font_slot);
                    @try {
                        CTFontDrawGlyphs(face, ids + start, positions + start, i + 1 - start, context);
                    } @finally {
                        CFRelease(face);
                    }
                    start = i + 1;
                }
            }
        } @finally {
            CGContextRestoreGState(context);
            free(positions);
            free(ids);
        }
        return;
    }
    [self mineShadowForDrawing:^{ [self mineDrawGlyphs:glyphs count:count font:font at:point color:color]; }];
    BOOL flipped = self.isFlipped;
    point.y += flipped ? font.ascender : -font.descender;
    MineCanvas drawing = [self mineCanvas];
    NSAffineTransformStruct t = drawing.transform;
    double up = flipped ? -1 : 1;
    NSAffineTransformStruct fontMatrix = font.mineTextTransform;
    point.x += fontMatrix.tX;
    point.y += up * fontMatrix.tY;
    point = mineTransformPoint(t, point);
    struct mine_text_target canvas = {_pixels,
                                      (uint32_t)_width,
                                      (uint32_t)_height,
                                      (int32_t)floor(NSMinX(_state.clip)),
                                      (int32_t)floor(_height - NSMaxY(_state.clip)),
                                      (int32_t)ceil(NSMaxX(_state.clip)),
                                      (int32_t)ceil(_height - NSMinY(_state.clip)),
                                      point.x,
                                      _height - point.y,
                                      t.m11 * fontMatrix.m11 + t.m21 * up * fontMatrix.m12,
                                      t.m11 * fontMatrix.m21 + t.m21 * up * fontMatrix.m22,
                                      t.m12 * fontMatrix.m11 + t.m22 * up * fontMatrix.m12,
                                      t.m12 * fontMatrix.m21 + t.m22 * up * fontMatrix.m22,
                                      color.minePixel,
                                      drawing.mask};
    if(_gpu) {
        if(!_gpuFailure && mine_ui_gpu_font_draw(_gpu,font.mineFace,glyphs,count,&canvas,drawing.gpuMask))
            [self mineRequireCPU:@"GPU glyph drawing failed"];
        return;
    }
    if (mine_font_draw(font.mineFace, glyphs, count, &canvas))
        mineRaise(NSInternalInconsistencyException, @"Could not draw glyph run");
}
- (void)dealloc {
    while (_stack) {
        SavedState *p = _stack;
        _stack = p->prior;
        if (_gpu) mine_cgcontext_set_drawing_callbacks(p->graphicsPort, NULL, NULL, NULL);
        CGContextRelease(p->graphicsPort);
        [p->saved.mask release];
        [p->saved.shadow release];
        [p->saved.gpuClip release];
        [p->saved.fillPattern release];
        [p->saved.strokePattern release];
        free(p);
    }
    [_state.mask release];
    [_state.shadow release];
    [_state.gpuClip release];[_gpuFailure release];
    [_state.fillPattern release];
    [_state.strokePattern release];
    [self mineFlushBitmapRep];
    [_bitmapRep release];
    if (_gpu) mine_cgcontext_set_drawing_callbacks(_graphicsPort, NULL, NULL, NULL);
    CGContextRelease(_graphicsPort);
    if(!_borrowedPixels)free(_pixels);
    [super dealloc];
}
@end
void NSSetFocusRingStyle(NSFocusRingPlacement placement) {
    if (placement<=NSFocusRingAbove) [NSGraphicsContext.currentContext mineSetFocusRingPlacement:placement];
}
@implementation NSColor (MineSetColor)
- (void)setFill {
    NSGraphicsContext *c = NSGraphicsContext.currentContext;
    if (c) {
        NSColor *old = c->_state.fillPattern;
        c->_state.fillPattern = self.type == NSColorTypePattern ? [self retain] : nil;
        [old release];
        c->_state.fill = c->_state.fillPattern ? 0 : self.minePixel;
        if (c->_graphicsPort) CGContextSetFillColorWithColor(c->_graphicsPort, self.CGColor);
    }
}
- (void)setStroke {
    NSGraphicsContext *c = NSGraphicsContext.currentContext;
    if (c) {
        NSColor *old = c->_state.strokePattern;
        c->_state.strokePattern = self.type == NSColorTypePattern ? [self retain] : nil;
        [old release];
        c->_state.stroke = c->_state.strokePattern ? 0 : self.minePixel;
        if (c->_graphicsPort) CGContextSetStrokeColorWithColor(c->_graphicsPort, self.CGColor);
    }
}
- (void)set {
    [self setFill];
    [self setStroke];
}
@end
static NSRect windowRect(NSGraphicsContext *context, NSRect rect) {
    NSAffineTransformStruct t = context->_state.matrix;
    NSPoint a = mineTransformPoint(t, rect.origin),
            b = mineTransformPoint(t, NSMakePoint(NSMaxX(rect), NSMaxY(rect)));
    rect =
        NSMakeRect(a.x < b.x ? a.x : b.x, a.y < b.y ? a.y : b.y, fabs(b.x - a.x), fabs(b.y - a.y));
    if (context->_state.view)
        rect = [context->_state.view convertRect:rect toView:nil];
    return [context mineWindowRectToDevice:rect];
}
void NSRectClip(NSRect rect) {
    NSGraphicsContext *c = NSGraphicsContext.currentContext;
    CGContextRef target = [c mineActiveQuartzTarget];
    if (target) CGContextClipToRect(target, rect);
    if (c && NSIsEmptyRect(rect)) {
        c->_state.clip = NSZeroRect;
        return;
    }
    if (c && (c->_state.matrix.m12 != 0 || c->_state.matrix.m21 != 0))
        mineRasterRect(c, rect, MineAddClip);
    else if (c)
        c->_state.clip = NSIntersectionRect(c->_state.clip, windowRect(c, rect));
}
static void quartzFill(NSGraphicsContext *context, CGContextRef target, NSRect rect, CGBlendMode blend) {
    CGContextSaveGState(target);
    @try {
        CGContextSetBlendMode(target, blend);
        if (context->_state.fillPattern) {
            CGContextSetFillColorWithColor(target, [context minePatternForStroke:NO]);
        } else {
            uint32_t pixel = context->_state.fill;
            CGFloat alpha = pixel >> 24;
            CGFloat scale = alpha ? 1 / alpha : 0;
            CGContextSetRGBFillColor(target, ((pixel >> 16) & 255) * scale,
                ((pixel >> 8) & 255) * scale, (pixel & 255) * scale, alpha / 255);
        }
        CGContextFillRect(target, rect);
    } @finally {
        CGContextRestoreGState(target);
    }
}
void NSRectFill(NSRect rect) {
    NSGraphicsContext *c = NSGraphicsContext.currentContext;
    if (NSIsEmptyRect(rect))
        return;
    if (c && c.isDrawingToScreen && (c->_state.fill >> 24) < 255 && !c->_state.fillPattern)
        [c->_state.view mineDidCopyTranslucentPixels];
    CGContextRef target = [c mineActiveQuartzTarget];
    if (target) { quartzFill(c, target, rect, kCGBlendModeCopy); return; }
    if ([c mineHasPatternForStroke:NO]) {
        mineRasterRect(c, rect, MineCopyPath);
        return;
    }
    if (c && c->_state.focusRingPlacementPlusOne && [c mineDrawWithFocusRing:^{ NSRectFill(rect); } outline:^{
        [c saveGraphicsState];
        @try {
            [c mineSetShadow:nil];
            [[NSColor.alternateSelectedControlColor colorWithAlphaComponent:.9] setFill];
            NSBezierPath *outline=[NSBezierPath bezierPathWithRoundedRect:NSInsetRect(rect,-2.5,-2.5) xRadius:2.5 yRadius:2.5];
            [outline appendBezierPathWithRect:rect];
            outline.windingRule=NSEvenOddWindingRule;
            [outline fill];
        } @finally { [c restoreGraphicsState]; }
    }]) return;
    if(c && c->_gpu) {
        [c mineShadowForDrawing:^{ NSRectFill(rect); }];
        if(!c->_gpuFailure) {
            MineCanvas canvas=c.mineCanvas;
            struct mine_ui_gpu_state state=mineGPUState(canvas,canvas.fill,MINE_UI_COPY);
            struct mine_ui_gpu_rect target={rect.origin.x,rect.origin.y,rect.size.width,rect.size.height};
            if(mine_ui_gpu_rect(c->_gpu,&state,&target))[c mineRequireCPU:@"GPU rectangle drawing failed"];
        }
        return;
    }
    if (c && (c->_state.mask || c->_state.matrix.m12 != 0 || c->_state.matrix.m21 != 0)) {
        mineRasterRect(c, rect, MineCopyPath);
        return;
    }
    if (!c || !c->_pixels)
        return;
    [c mineShadowForDrawing:^{ NSRectFill(rect); }];
    NSRect visible = NSIntersectionRect(windowRect(c, rect), c->_state.clip);
    if (NSIsEmptyRect(visible))
        return;
    NSUInteger left = (NSUInteger)floor(NSMinX(visible)), right = (NSUInteger)ceil(NSMaxX(visible));
    NSUInteger bottom = (NSUInteger)floor(NSMinY(visible)), top = (NSUInteger)ceil(NSMaxY(visible));
    for (NSUInteger y = bottom; y < top; y++) {
        uint32_t *row = c->_pixels + (c->_height - 1 - y) * c->_width;
        for (NSUInteger x = left; x < right; x++)
            row[x] = c->_state.fill;
    }
}
void NSRectFillList(const NSRect *rects, NSInteger count) {
    for (NSInteger i = 0; i < count; i++)
        NSRectFill(rects[i]);
}
void NSRectFillListUsingOperation(const NSRect *rects, NSInteger count, NSCompositingOperation operation) {
    if (!rects) return;
    for (NSInteger i=0;i<count;i++) NSRectFillUsingOperation(rects[i],operation);
}
static uint32_t minePorterDuff(uint32_t dst, uint32_t src, NSCompositingOperation op) {
    unsigned da = (dst >> 24) & 255, dr = (dst >> 16) & 255, dg = (dst >> 8) & 255, db = dst & 255;
    unsigned sa = (src >> 24) & 255, sr = (src >> 16) & 255, sg = (src >> 8) & 255, sb = src & 255;
    unsigned oa = da, or_ = dr, og = dg, ob = db;
    unsigned invSa = 255 - sa, invDa = 255 - da;
    switch (op) {
    case NSCompositeClear: return 0;
    case NSCompositeCopy: return src;
    case NSCompositeSourceIn:
        oa = (sa * da + 127) / 255; or_ = (sr * da + 127) / 255;
        og = (sg * da + 127) / 255; ob = (sb * da + 127) / 255;
        break;
    case NSCompositeSourceOut:
        oa = (sa * invDa + 127) / 255; or_ = (sr * invDa + 127) / 255;
        og = (sg * invDa + 127) / 255; ob = (sb * invDa + 127) / 255;
        break;
    case NSCompositeSourceAtop:
        oa = da;
        or_ = (sr * da + dr * invSa + 127) / 255;
        og = (sg * da + dg * invSa + 127) / 255;
        ob = (sb * da + db * invSa + 127) / 255;
        break;
    case NSCompositeDestinationOver:
        oa = da + (sa * invDa + 127) / 255;
        or_ = dr + (sr * invDa + 127) / 255;
        og = dg + (sg * invDa + 127) / 255;
        ob = db + (sb * invDa + 127) / 255;
        break;
    case NSCompositeDestinationIn:
        oa = (da * sa + 127) / 255; or_ = (dr * sa + 127) / 255;
        og = (dg * sa + 127) / 255; ob = (db * sa + 127) / 255;
        break;
    case NSCompositeDestinationOut:
        oa = (da * invSa + 127) / 255; or_ = (dr * invSa + 127) / 255;
        og = (dg * invSa + 127) / 255; ob = (db * invSa + 127) / 255;
        break;
    case NSCompositeDestinationAtop:
        oa = sa;
        or_ = (dr * sa + sr * invDa + 127) / 255;
        og = (dg * sa + sg * invDa + 127) / 255;
        ob = (db * sa + sb * invDa + 127) / 255;
        break;
    case NSCompositeXOR:
        oa = (sa * invDa + da * invSa + 127) / 255;
        or_ = (sr * invDa + dr * invSa + 127) / 255;
        og = (sg * invDa + dg * invSa + 127) / 255;
        ob = (sb * invDa + db * invSa + 127) / 255;
        break;
    case NSCompositePlusLighter:
        oa = sa + da > 255 ? 255 : sa + da;
        or_ = sr + dr > 255 ? 255 : sr + dr;
        og = sg + dg > 255 ? 255 : sg + dg;
        ob = sb + db > 255 ? 255 : sb + db;
        break;
    case NSCompositePlusDarker:
        oa = sa + da > 255 ? 255 : sa + da;
        or_ = sr + dr > 255 ? sr + dr - 255 : 0;
        og = sg + dg > 255 ? sg + dg - 255 : 0;
        ob = sb + db > 255 ? sb + db - 255 : 0;
        break;
    default: // SourceOver / Highlight / blend modes
        oa = sa + (da * invSa + 127) / 255;
        or_ = sr + (dr * invSa + 127) / 255;
        og = sg + (dg * invSa + 127) / 255;
        ob = sb + (db * invSa + 127) / 255;
        break;
    }
    if (oa > 255) oa = 255; if (or_ > 255) or_ = 255;
    if (og > 255) og = 255; if (ob > 255) ob = 255;
    return (oa << 24) | (or_ << 16) | (og << 8) | ob;
}
void NSRectFillUsingOperation(NSRect rect, NSCompositingOperation operation) {
    NSGraphicsContext *context=NSGraphicsContext.currentContext;
    if (!context || NSIsEmptyRect(rect)) return;
    CGContextRef target = [context mineActiveQuartzTarget];
    if (target && operation <= 27) {
        static const CGBlendMode modes[] = {
            kCGBlendModeClear, kCGBlendModeCopy, kCGBlendModeNormal, kCGBlendModeSourceIn,
            kCGBlendModeSourceOut, kCGBlendModeSourceAtop, kCGBlendModeDestinationOver,
            kCGBlendModeDestinationIn, kCGBlendModeDestinationOut, kCGBlendModeDestinationAtop,
            kCGBlendModeXOR, kCGBlendModePlusDarker, kCGBlendModeNormal, kCGBlendModePlusLighter
        };
        CGBlendMode mode = operation <= NSCompositePlusLighter ? modes[operation]
                            : (CGBlendMode)(operation - NSCompositePlusLighter);
        quartzFill(context, target, rect, mode);
        return;
    }
    if (operation==NSCompositeCopy) { NSRectFill(rect); return; }
    if (operation==NSCompositeSourceOver || operation==NSCompositeHighlight) {
        [[NSBezierPath bezierPathWithRect:rect] fill];
        return;
    }
    if (operation==NSCompositeClear) {
        [context saveGraphicsState];
        @try { [NSColor.clearColor setFill]; NSRectFill(rect); }
        @finally { [context restoreGraphicsState]; }
        return;
    }
    if (operation > 27)
        mineRaise(NSInvalidArgumentException,@"The requested rectangle compositing operation is not implemented");
    if (context->_gpu) {
        [context mineRequireCPU:@"Porter-Duff rectangle compositing on GPU target"];
        return;
    }
    if (!context->_pixels) return;
    NSRect visible = NSIntersectionRect(windowRect(context, rect), context->_state.clip);
    if (NSIsEmptyRect(visible)) return;
    NSUInteger left = (NSUInteger)floor(NSMinX(visible)), right = (NSUInteger)ceil(NSMaxX(visible));
    NSUInteger bottom = (NSUInteger)floor(NSMinY(visible)), top = (NSUInteger)ceil(NSMaxY(visible));
    if (right > context->_width) right = context->_width;
    if (top > context->_height) top = context->_height;
    uint32_t src = context->_state.fill;
    const uint8_t *mask = context->_state.mask.bytes;
    for (NSUInteger y = bottom; y < top; ++y) {
        NSUInteger rowIdx = context->_height - 1 - y;
        uint32_t *row = context->_pixels + rowIdx * context->_width;
        const uint8_t *mrow = mask ? mask + rowIdx * context->_width : NULL;
        for (NSUInteger x = left; x < right; ++x) {
            uint32_t s = src;
            if (mrow) {
                unsigned cov = mrow[x];
                if (!cov) continue;
                if (cov < 255) {
                    unsigned sa = (((s >> 24) & 255) * cov + 127) / 255;
                    unsigned sr = (((s >> 16) & 255) * cov + 127) / 255;
                    unsigned sg = (((s >> 8) & 255) * cov + 127) / 255;
                    unsigned sb = ((s & 255) * cov + 127) / 255;
                    s = (sa << 24) | (sr << 16) | (sg << 8) | sb;
                }
            }
            row[x] = minePorterDuff(row[x], s, operation);
        }
    }
}
void NSFrameRectWithWidth(NSRect r, CGFloat width) {
    NSFrameRectWithWidthUsingOperation(r,width,NSCompositeCopy);
}
void NSFrameRectWithWidthUsingOperation(NSRect r,CGFloat width,NSCompositingOperation operation) {
    if (width <= 0 || NSIsEmptyRect(r))
        return;
    if (2 * width >= r.size.width || 2 * width >= r.size.height) {
        NSRectFillUsingOperation(r,operation);
        return;
    }
    NSRect edges[] = {
        NSMakeRect(NSMinX(r), NSMinY(r), r.size.width, width),
        NSMakeRect(NSMinX(r), NSMaxY(r) - width, r.size.width, width),
        NSMakeRect(NSMinX(r), NSMinY(r) + width, width, r.size.height - 2 * width),
        NSMakeRect(NSMaxX(r) - width, NSMinY(r) + width, width, r.size.height - 2 * width)};
    if (operation==NSCompositeCopy) NSRectFillList(edges,4);
    else for (unsigned i=0;i<4;++i) NSRectFillUsingOperation(edges[i],operation);
}
void NSFrameRect(NSRect r) {
    NSFrameRectWithWidth(r, 1);
}
