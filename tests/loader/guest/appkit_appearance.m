/* SPDX-License-Identifier: MIT */
#import "cocoa_check.h"
#import <AppKit/AppKit.h>
#include <stdint.h>
#include <math.h>
#include <string.h>
@interface NSGraphicsContext (AppearanceProbe)
+ (instancetype)mineContextWithPixels:(uint32_t *)pixels width:(NSUInteger)width height:(NSUInteger)height;
- (void)mineSetView:(NSView *)view;
@end
static uint32_t *paint(NSVisualEffectView *view) {
    uint32_t *pixels=calloc(8*4,4);CHECK(pixels);
    [NSGraphicsContext saveGraphicsState];
    [NSGraphicsContext setCurrentContext:[NSGraphicsContext mineContextWithPixels:pixels width:8 height:4]];
    [view drawRect:view.bounds];[NSGraphicsContext restoreGraphicsState];return pixels;
}
@interface NamedColorCoder : NSCoder
@property(retain) NSDictionary *values;
@end
@implementation NamedColorCoder
- (BOOL)allowsKeyedCoding { return YES; }
- (NSInteger)decodeIntegerForKey:(NSString *)key { return [_values[key] integerValue]; }
- (id)decodeObjectForKey:(NSString *)key { return _values[key]; }
- (const uint8_t *)decodeBytesForKey:(NSString *)key returnedLength:(NSUInteger *)length {
    NSData *data=_values[key];if(length)*length=data.length;return data.bytes;
}
- (void)dealloc { [_values release];[super dealloc]; }
@end
static NSColor *decodedNamedColor(NSString *catalog,NSString *name,NSColor *fallback) {
    NamedColorCoder *coder=[[[NamedColorCoder alloc] init] autorelease];
    NSMutableDictionary *fields=[NSMutableDictionary dictionaryWithDictionary:@{@"NSColorSpace":@6,
        @"NSCatalogName":catalog,@"NSColorName":name}];
    if(fallback)fields[@"NSColor"]=fallback;coder.values=fields;
    return [[[NSColor alloc] initWithCoder:coder] autorelease];
}
static NSColor *decodedComponents(NSInteger space,NSData *bytes) {
    NamedColorCoder *coder=[[[NamedColorCoder alloc] init] autorelease];
    coder.values=@{@"NSColorSpace":@(space),(space==1 || space==2) ? @"NSRGB" : @"NSWhite":bytes};
    return [[[NSColor alloc] initWithCoder:coder] autorelease];
}
static void colorLists(void) {
    NSColorList *list = [[[NSColorList alloc] initWithName:@"Probe colors"] autorelease];
    NSColorList *system = [NSColorList colorListNamed:@"System"];
    CHECK(system && !system.isEditable && [system.allKeys containsObject:@"labelColor"]);
    CHECK([system colorWithKey:@"labelColor"] == NSColor.labelColor);
    __block unsigned changes = 0;
    id observer = [NSNotificationCenter.defaultCenter addObserverForName:NSColorListDidChangeNotification
        object:list queue:nil usingBlock:^(NSNotification *notification) {
            if (notification.object == list) changes++;
        }];
    [list setColor:NSColor.labelColor forKey:@"Label"];
    [list setColor:[NSColor colorWithSRGBRed:.25 green:.5 blue:.75 alpha:.8] forKey:@"Accent"];
    [list insertColor:NSColor.labelColor key:@"Label" atIndex:1];
    [list removeColorWithKey:@"Absent"];
    CHECK((changes == 3 && [list.allKeys isEqual:@[@"Accent", @"Label"]]));
    NSError *error = nil;
    NSData *encoded = [NSKeyedArchiver archivedDataWithRootObject:list requiringSecureCoding:YES error:&error];
    CHECK(encoded && !error);
    NSColorList *decoded = [NSKeyedUnarchiver unarchivedObjectOfClass:NSColorList.class fromData:encoded error:&error];
    CHECK(decoded && !error && [decoded.name isEqual:@"Probe colors"] && [decoded.allKeys isEqual:list.allKeys]);
    NSColor *accent = [decoded colorWithKey:@"Accent"];
    CHECK(accent && fabs(accent.redComponent - .25) < 1e-6 && fabs(accent.alphaComponent - .8) < 1e-6);
    CHECK([[[decoded colorWithKey:@"Label"] colorNameComponent] isEqual:@"labelColor"]);
    [list removeColorWithKey:@"Label"];
    CHECK(changes == 4 && ![list colorWithKey:@"Label"]);
    [NSNotificationCenter.defaultCenter removeObserver:observer];
}

static void archivedComponentColors(void) {
    // Independent archived fields, including all eleven unsupported RGB/gray
    // records observed by static NIBArchive decoding. No NSColor writer is used.
    const struct { NSInteger space;const char *bytes;CGFloat rgba[4]; } fixtures[]={
        {4,"1 0",{1,1,1,0}}, // GChromaVerbRoomTypeSelectorViewController#17
        {4,"1 0",{1,1,1,0}}, // FFAddEffectComponentChooserWindow#156
        {4,"1 0",{1,1,1,0}}, // FFAnchoredStackAuditioner#18
        {2,"0.9294118285 0.9294118285 0.9294118285",{.9294118285,.9294118285,.9294118285,1}},
        {2,"0.7921568627 0.7921568627 0.7921568627",{.7921568627,.7921568627,.7921568627,1}},
        {2,"0.7921568627 0.7921568627 0.7921568627",{.7921568627,.7921568627,.7921568627,1}},
        {2,"0.6745098233 0.8431373239 0.9647059441",{.6745098233,.8431373239,.9647059441,1}},
        {2,"0.2000000179 0.2000000179 0.2000000179",{.2000000179,.2000000179,.2000000179,1}},
        {4,"1 0",{1,1,1,0}}, // FFRoleEditorController#302
        {2,"0.8980392157 0.9254901961 0.9725490196 0",{.8980392157,.9254901961,.9725490196,0}},
        {4,"0.21",{.21,.21,.21,1}}, // PEWelcomeScreenWindowController#115
        {1,"0.25 0.5 0.75 0.5",{.25,.5,.75,.5}},
        {3,"0.25 0.75",{.25,.25,.25,.75}},
    };
    for(NSUInteger i=0;i<sizeof(fixtures)/sizeof(*fixtures);i++) {
        NSInteger space=fixtures[i].space;BOOL rgb=space==1 || space==2;
        NSColor *color=decodedComponents(space,[NSData dataWithBytes:fixtures[i].bytes length:strlen(fixtures[i].bytes)+1]);
        NSColorSpace *expected=space==1 ? NSColorSpace.genericRGBColorSpace :
            space==2 ? NSColorSpace.deviceRGBColorSpace :
            space==3 ? NSColorSpace.genericGrayColorSpace : NSColorSpace.deviceGrayColorSpace;
        CHECK(color.colorSpace==expected && color.numberOfComponents==(rgb ? 4 : 2));
        CHECK([color.colorSpaceName isEqual:rgb ? (space==2 ? NSDeviceRGBColorSpace : NSCalibratedRGBColorSpace) :
            (space==4 ? NSDeviceWhiteColorSpace : NSCalibratedWhiteColorSpace)]);
        CHECK(fabs(color.redComponent-fixtures[i].rgba[0])<1e-10 &&
              fabs(color.greenComponent-fixtures[i].rgba[1])<1e-10 &&
              fabs(color.blueComponent-fixtures[i].rgba[2])<1e-10 &&
              fabs(color.alphaComponent-fixtures[i].rgba[3])<1e-10);
        CGFloat values[4]={0};[color getComponents:values];
        CHECK(fabs(values[0]-fixtures[i].rgba[0])<1e-10 &&
            fabs(values[rgb ? 3 : 1]-fixtures[i].rgba[3])<1e-10 &&
            CGColorGetNumberOfComponents(color.CGColor)==(rgb ? 4 : 2));
    }
    const struct { NSInteger space;const char *bytes; } invalid[]={
        {2,"0.1 0.2"},{4,"0.1 0.2 0.3"},{2,"0.1 nan 0.3"},{4,"1 2"},
        {2,"0.1 0.2 0.3 garbage"},{2,"0.1 0.2 0.3 1 0"},{5,"0.1"},
    };
    for(NSUInteger i=0;i<sizeof(invalid)/sizeof(*invalid);i++) {
        BOOL caught=NO;
        @try { (void)decodedComponents(invalid[i].space,[NSData dataWithBytes:invalid[i].bytes length:strlen(invalid[i].bytes)+1]); }
        @catch(NSException *e) { caught=[e.name isEqual:NSInvalidUnarchiveOperationException]; }
        CHECK(caught);
    }
}
static void sameComponents(NSColor *left,NSColor *right) {
    CHECK(left && right && fabs(left.redComponent-right.redComponent)<1e-9 &&
          fabs(left.greenComponent-right.greenComponent)<1e-9 && fabs(left.blueComponent-right.blueComponent)<1e-9 &&
          fabs(left.alphaComponent-right.alphaComponent)<1e-9);
}
static void rgbConvenienceColors(void) {
    NSColor *color=[NSColor colorWithRed:.25 green:.5 blue:.75 alpha:.375];
    CHECK(color && color.colorSpace==NSColorSpace.sRGBColorSpace && color.numberOfComponents==4);
    sameComponents(color,[NSColor colorWithSRGBRed:.25 green:.5 blue:.75 alpha:.375]);
    const CGFloat values[][4]={
        {-.25,.5,.75,.375},{.25,1.5,.75,.375},{.25,.5,-.75,.375},
        {.25,.5,.75,-.5},{.25,.5,.75,1.5},
    };
    for(NSUInteger i=0;i<sizeof(values)/sizeof(*values);++i) {
        const CGFloat *v=values[i];color=[NSColor colorWithRed:v[0] green:v[1] blue:v[2] alpha:v[3]];
        CHECK(color && color.colorSpace==NSColorSpace.extendedSRGBColorSpace);
        CHECK(color.redComponent==v[0] && color.greenComponent==v[1] && color.blueComponent==v[2]);
        CHECK(color.alphaComponent==(i==3 ? 0 : i==4 ? 1 : .375));
        CGFloat decoded[4]={0};[color getComponents:decoded];
        CHECK(decoded[0]==v[0] && decoded[1]==v[1] && decoded[2]==v[2] && decoded[3]==color.alphaComponent);
        CHECK(CGColorGetComponents(color.CGColor)[0]==v[0] && CGColorGetAlpha(color.CGColor)==color.alphaComponent);
    }
}
static uint32_t paintSemantic(NSColor *color,NSAppearance *appearance) {
    uint32_t *pixels=calloc(32,4);CHECK(pixels);
    NSView *view=[[[NSView alloc] initWithFrame:NSMakeRect(0,0,8,4)] autorelease];view.appearance=appearance;
    [NSGraphicsContext saveGraphicsState];
    NSGraphicsContext *context=[NSGraphicsContext mineContextWithPixels:pixels width:8 height:4];
    [NSGraphicsContext setCurrentContext:context];[context mineSetView:view];
    [color setFill];NSRectFill(view.bounds);
    [NSGraphicsContext restoreGraphicsState];return pixels[0];
}
static void semanticColors(void) {
    NSApplication *app=NSApplication.sharedApplication;
    __unsafe_unretained NSColor *paletteReference;
    @autoreleasepool {
        paletteReference=NSColor.controlTextColor;
        CHECK(paletteReference==NSColor.controlTextColor);
    }
    // A framework's static palette may outlive the pool used during loading.
    CHECK(paletteReference.type==NSColorTypeCatalog &&
          [paletteReference.colorNameComponent isEqual:@"controlTextColor"]);
    NSColor *fallback=[NSColor colorWithSRGBRed:.25 green:.5 blue:.75 alpha:.5];
    NSColor *source=decodedNamedColor(@"System",@"_sourceListBackgroundColor",NSColor.redColor);
    CHECK([source.catalogNameComponent isEqual:@"System"]);
    CHECK([source.colorNameComponent isEqual:@"_sourceListBackgroundColor"]);
    CHECK(source.localizedCatalogNameComponent.length && source.localizedColorNameComponent.length);
    NSColor *transparentSource=[source colorWithAlphaComponent:.375];
    CHECK([transparentSource.catalogNameComponent isEqual:source.catalogNameComponent] &&
          [transparentSource.colorNameComponent isEqual:source.colorNameComponent]);
    NSColor *custom=decodedNamedColor(@"Authored Palette",@"Accent",NSColor.redColor);
    CHECK([custom.catalogNameComponent isEqual:@"Authored Palette"] &&
          [custom.colorNameComponent isEqual:@"Accent"] && custom.type==NSColorTypeCatalog);
    CHECK([custom colorWithAlphaComponent:.5].catalogNameComponent.length);
    BOOL rejectedComponentColor=NO;
    @try { (void)NSColor.redColor.catalogNameComponent; }
    @catch (NSException *exception) { rejectedComponentColor=YES; }
    CHECK(rejectedComponentColor);
    // Public colors used by a native-style palette must retain distinct names
    // through alpha changes and resolve through the current appearance.
    NSColor *palette[]={NSColor.unemphasizedSelectedContentBackgroundColor,NSColor.shadowColor,
        NSColor.highlightColor,NSColor.linkColor,NSColor.placeholderTextColor,
        NSColor.keyboardFocusIndicatorColor,NSColor.selectedContentBackgroundColor,NSColor.selectedMenuItemTextColor,
        NSColor.unemphasizedSelectedTextColor};
    NSString *names[]={@"unemphasizedSelectedContentBackgroundColor",@"shadowColor",@"highlightColor",
        @"linkColor",@"placeholderTextColor",@"keyboardFocusIndicatorColor",@"selectedContentBackgroundColor",
        @"selectedMenuItemTextColor",@"unemphasizedSelectedTextColor"};
    for(NSUInteger i=0;i<sizeof(palette)/sizeof(*palette);i++) {
        CHECK(palette[i].type==NSColorTypeCatalog && [palette[i].catalogNameComponent isEqual:@"System"]);
        CHECK([palette[i].colorNameComponent isEqual:names[i]]);
        CHECK([[palette[i] colorWithAlphaComponent:.5].colorNameComponent isEqual:names[i]]);
        sameComponents([NSColor colorWithCatalogName:@"System" colorName:names[i]],palette[i]);
    }
    sameComponents([fallback highlightWithLevel:0],fallback);
    sameComponents([fallback highlightWithLevel:2],NSColor.highlightColor);
    sameComponents([fallback shadowWithLevel:-1],fallback);
    sameComponents([fallback shadowWithLevel:1],NSColor.shadowColor);
    NSColor *bright=[fallback highlightWithLevel:.5];
    CHECK(fabs(bright.redComponent-.625)<1e-9 && fabs(bright.greenComponent-.75)<1e-9 &&
          fabs(bright.blueComponent-.875)<1e-9 && fabs(bright.alphaComponent-.75)<1e-9);
    NSColor *cmyk=[NSColor colorWithDeviceCyan:0 magenta:0 yellow:0 black:0 alpha:1];
    CHECK(![cmyk highlightWithLevel:.5] && ![cmyk shadowWithLevel:.5]);
    CHECK(source.redComponent>.9 && source.greenComponent>.9 && source.blueComponent>.9 && source.alphaComponent==1);
    sameComponents(decodedNamedColor(@"System",@"controlBackgroundColor",fallback),NSColor.controlBackgroundColor);
    NSColor *header=decodedNamedColor(@"System",@"headerColor",NSColor.whiteColor);
    sameComponents(header,NSColor.headerColor);CHECK(header.redComponent<.9);
    sameComponents(decodedNamedColor(@"Mine unknown catalog",@"headerColor",fallback),fallback);
    sameComponents(decodedNamedColor(@"System",@"Mine unknown color",fallback),fallback);
    CHECK(![NSColor colorWithCatalogName:@"Other" colorName:@"headerColor"] &&
          ![NSColor colorWithCatalogName:@"System" colorName:@"unknown"]);
    sameComponents(decodedNamedColor(@"System",@"headerColor",nil),NSColor.headerColor);
    BOOL caught=NO;
    @try { (void)decodedNamedColor(@"Other",@"unknown",nil); }
    @catch(NSException *exception) { caught=[exception.name isEqual:NSInvalidUnarchiveOperationException]; }
    CHECK(caught);
    CGFloat light=source.redComponent;NSUInteger stableHash=source.hash;
    NSColor *focus=NSColor.keyboardFocusIndicatorColor;
    CGFloat focusLight=focus.greenComponent;
    NSColor *translucent=[source colorWithAlphaComponent:.25];
    app.appearance=[NSAppearance appearanceNamed:NSAppearanceNameDarkAqua];
    CHECK(source.redComponent<light && source.hash==stableHash && translucent.alphaComponent==.25 &&
          translucent.redComponent==source.redComponent);
    CHECK(focus.greenComponent!=focusLight && focus.alphaComponent>0);
    app.appearance=nil;CHECK(source.redComponent==light);
    sameComponents([source blendedColorWithFraction:1 ofColor:NSColor.blueColor],NSColor.blueColor);
    uint32_t dark=paintSemantic(source,[NSAppearance appearanceNamed:NSAppearanceNameDarkAqua]);
    uint32_t lightPixel=paintSemantic(source,[NSAppearance appearanceNamed:NSAppearanceNameAqua]);
    CHECK((dark>>24)==255 && (lightPixel>>24)==255 && ((dark>>16)&255)<((lightPixel>>16)&255));
}
static void dynamicColors(void) {
    NSAppearance *light = [NSAppearance appearanceNamed:NSAppearanceNameAqua];
    NSAppearance *dark = [NSAppearance appearanceNamed:NSAppearanceNameDarkAqua];
    NSColor *color;
    @autoreleasepool {
        NSColor *accent = NSColor.redColor;
        color = [[NSColor colorWithName:@"Accent" dynamicProvider:^NSColor *(NSAppearance *appearance) {
            return appearance == dark ? NSColor.blueColor : accent;
        }] retain];
    }
    CHECK([color.colorNameComponent isEqual:@"Accent"]);
    [light performAsCurrentDrawingAppearance:^{ sameComponents(color, NSColor.redColor); }];
    [dark performAsCurrentDrawingAppearance:^{
        NSColor *transparent = [color colorWithAlphaComponent:.5];
        CHECK(transparent.blueComponent == 1 && transparent.alphaComponent == .5);
        CHECK(CGColorGetComponents(color.CGColor)[2] == 1);
    }];
    [color release];
}

int main(void) {
    @autoreleasepool {
        NSApplication *app=NSApplication.sharedApplication;
        CHECK([app.effectiveAppearance.name isEqual:NSAppearanceNameAqua]);
        semanticColors();
        dynamicColors();
        archivedComponentColors();
        colorLists();
        rgbConvenienceColors();
        CHECK(![NSAppearance appearanceNamed:@"unknown"] && ![NSAppearance appearanceNamed:nil]);
        CHECK([NSAppearance appearanceNamed:NSAppearanceNameAqua]==app.effectiveAppearance);
        CHECK(![app.effectiveAppearance bestMatchFromAppearancesWithNames:@[NSAppearanceNameDarkAqua]]);
        NSAppearance *dark=[NSAppearance appearanceNamed:NSAppearanceNameVibrantDark];
        CHECK((dark.allowsVibrancy && [[dark bestMatchFromAppearancesWithNames:@[NSAppearanceNameAqua,NSAppearanceNameDarkAqua]] isEqual:NSAppearanceNameDarkAqua]));
        NSWindow *window=[[[NSWindow alloc] init] autorelease];window.releasedWhenClosed=NO;
        NSView *parent=window.contentView,*child=[[[NSView alloc] init] autorelease];[parent addSubview:child];
        app.appearance=dark;CHECK(child.effectiveAppearance==dark);
        window.appearance=[NSAppearance appearanceNamed:NSAppearanceNameAqua];CHECK(!child.effectiveAppearance.allowsVibrancy);
        parent.appearance=dark;CHECK(child.effectiveAppearance==dark);
        child.appearance=[NSAppearance appearanceNamed:NSAppearanceNameVibrantLight];CHECK(child.effectiveAppearance!=dark);
        child.appearance=nil;CHECK(child.effectiveAppearance==dark);app.appearance=nil;
        NSVisualEffectView *view=[[[NSVisualEffectView alloc] initWithFrame:NSMakeRect(0,0,8,4)] autorelease];
        view.material=NSVisualEffectMaterialDark;view.state=NSVisualEffectStateActive;
        uint32_t *opaque=paint(view);CHECK((opaque[0]>>24)==255 && opaque[0]==opaque[31]);
        view.blendingMode=NSVisualEffectBlendingModeWithinWindow;
        uint32_t *pixels=paint(view);CHECK((pixels[0]>>24)==217 && pixels[0]==pixels[31]);
        unsigned darkChannel=(pixels[0]>>16)&255;view.material=NSVisualEffectMaterialLight;pixels=paint(view);
        CHECK(((pixels[0]>>16)&255)>darkChannel && (pixels[0]>>24)==217);
        view.maskImage=[NSImage imageWithSize:NSMakeSize(8,4) flipped:NO drawingHandler:^BOOL(NSRect rect) {
            [NSColor.whiteColor setFill];NSRectFill(NSMakeRect(0,0,4,4));return YES;
        }];
        pixels=paint(view);CHECK((pixels[0]>>24)==217 && pixels[7]==0 && pixels[31]==0);
        view.state=NSVisualEffectStateInactive;pixels=paint(view);CHECK((pixels[0]>>24)==179 && pixels[7]==0);
    }
    puts("appearance:inheritance named matching tint mask and active state");return 0;
}
