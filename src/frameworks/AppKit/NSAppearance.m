/* SPDX-License-Identifier: MIT */
#import "../Foundation/FoundationPrivate.h"
#import "AppKitPrivate.h"
#import "MineCanvas.h"
#import <objc/runtime.h>
#include <math.h>
#include <pthread.h>

NSAppearanceName const NSAppearanceNameAqua=@"NSAppearanceNameAqua";
NSAppearanceName const NSAppearanceNameDarkAqua=@"NSAppearanceNameDarkAqua";
NSAppearanceName const NSAppearanceNameVibrantLight=@"NSAppearanceNameVibrantLight";
NSAppearanceName const NSAppearanceNameVibrantDark=@"NSAppearanceNameVibrantDark";
NSAppearanceName const NSAppearanceNameAccessibilityHighContrastAqua=@"NSAppearanceNameAccessibilityHighContrastAqua";
NSAppearanceName const NSAppearanceNameAccessibilityHighContrastDarkAqua=@"NSAppearanceNameAccessibilityHighContrastDarkAqua";
NSAppearanceName const NSAppearanceNameAccessibilityHighContrastVibrantLight=@"NSAppearanceNameAccessibilityHighContrastVibrantLight";
NSAppearanceName const NSAppearanceNameAccessibilityHighContrastVibrantDark=@"NSAppearanceNameAccessibilityHighContrastVibrantDark";

enum { appearanceVibrant = 1, appearanceHighContrast = 2, appearanceDark = 4, appearanceBuiltin = 8 };
static unsigned appearanceTraits(NSAppearanceName name) {
    static const struct { NSAppearanceName const *name; unsigned traits; } candidates[] = {
        {&NSAppearanceNameAqua, 0},
        {&NSAppearanceNameDarkAqua, appearanceDark},
        {&NSAppearanceNameVibrantLight, appearanceVibrant},
        {&NSAppearanceNameVibrantDark, appearanceVibrant | appearanceDark},
        {&NSAppearanceNameAccessibilityHighContrastAqua, appearanceHighContrast},
        {&NSAppearanceNameAccessibilityHighContrastDarkAqua, appearanceHighContrast | appearanceDark},
        {&NSAppearanceNameAccessibilityHighContrastVibrantLight, appearanceHighContrast | appearanceVibrant},
        {&NSAppearanceNameAccessibilityHighContrastVibrantDark, appearanceHighContrast | appearanceVibrant | appearanceDark},
    };
    for (unsigned i = 0; i < sizeof(candidates) / sizeof(*candidates); ++i) {
        NSAppearanceName candidate = *candidates[i].name;
        if (name == candidate || [name isEqual:candidate]) return appearanceBuiltin | candidates[i].traits;
    }
    return 0;
}
static pthread_key_t appearanceThreadKey;
static pthread_once_t appearanceThreadOnce=PTHREAD_ONCE_INIT;
static void releaseAppearance(void *appearance) { [(NSAppearance *)appearance release]; }
static void makeAppearanceKey(void) { pthread_key_create(&appearanceThreadKey,releaseAppearance); }
static NSAppearance *explicitThreadAppearance(void) {
    pthread_once(&appearanceThreadOnce,makeAppearanceKey);
    return (NSAppearance *)pthread_getspecific(appearanceThreadKey);
}
@implementation NSAppearance {
    id _mineTheme;
    unsigned _mineTraits;
}
- (instancetype)initWithAppearanceNamed:(NSAppearanceName)name bundle:(NSBundle *)bundle {
    if (!(self=[super init])) return nil;
    _mineTheme=[mineAppearanceCatalog(bundle ?: NSBundle.mainBundle,name) retain];
    if (!_mineTheme) { [self release]; return nil; }
    _name=[name copy];
    _mineTraits=appearanceTraits(name);
    return self;
}
- (BOOL)mineThemeColor:(NSString *)name components:(CGFloat *)values {
    return mineThemeColor(_mineTheme,name,values);
}
+ (NSAppearance *)currentDrawingAppearance {
    return explicitThreadAppearance() ?: [NSGraphicsContext.currentContext mineColorAppearance] ?:
        NSApp.effectiveAppearance ?: [self appearanceNamed:NSAppearanceNameAqua];
}
+ (NSAppearance *)currentAppearance { return self.currentDrawingAppearance; }
+ (void)setCurrentAppearance:(NSAppearance *)value {
    NSAppearance *prior=explicitThreadAppearance();
    if (value==prior) return;
    [value retain];
    pthread_setspecific(appearanceThreadKey,value);
    [prior release];
}
- (void)performAsCurrentDrawingAppearance:(void (^)(void))actions {
    if (!actions) return;
    NSAppearance *prior=[explicitThreadAppearance() retain];
    NSAppearance.currentAppearance=self;
    @try { actions(); }
    @finally { NSAppearance.currentAppearance=prior; [prior release]; }
}
+ (instancetype)appearanceNamed:(NSAppearanceName)name {
    unsigned traits = appearanceTraits(name);
    if (!traits) return nil;
    static char builtinsKey;
    @synchronized(self) {
        NSMutableDictionary *builtins=objc_getAssociatedObject(self,&builtinsKey);
        if (!builtins) {
            builtins=[NSMutableDictionary dictionary];
            objc_setAssociatedObject(self,&builtinsKey,builtins,OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        }
        NSAppearance *value=builtins[name];
        if (!value) {
            value=[[[self alloc] init] autorelease];
            value->_name=[name copy];
            value->_mineTraits=traits;
            builtins[name]=value;
        }
        return value;
    }
}
- (BOOL)allowsVibrancy { return (_mineTraits & appearanceVibrant) != 0; }
- (BOOL)mineIsDark { return (_mineTraits & appearanceDark) != 0; }
- (BOOL)mineIsHighContrast { return (_mineTraits & appearanceHighContrast) != 0; }
- (NSAppearanceName)bestMatchFromAppearancesWithNames:(NSArray *)names {
    if ([names containsObject:_name]) return _name;
    NSAppearanceName family = self.mineIsDark ? NSAppearanceNameDarkAqua : NSAppearanceNameAqua;
    return [names containsObject:family] ? family : nil;
}
- (void)dealloc { [_name release];[_mineTheme release];[super dealloc]; }
@end
static char appearanceKey;
static NSAppearance *explicitAppearance(id object) { return objc_getAssociatedObject(object,&appearanceKey); }
static void setAppearance(id object,NSAppearance *appearance) {
    if(appearance==explicitAppearance(object))return;
    [object willChangeValueForKey:@"effectiveAppearance"];
    objc_setAssociatedObject(object,&appearanceKey,appearance,OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    [object didChangeValueForKey:@"effectiveAppearance"];
}
@implementation NSApplication (MineAppearance)
- (NSAppearance *)appearance { return explicitAppearance(self); }
- (void)setAppearance:(NSAppearance *)appearance {
    setAppearance(self,appearance);
    for(NSWindow *window in self.windows)window.viewsNeedDisplay=YES;
}
- (NSAppearance *)effectiveAppearance {
    static NSAppearance *fallback;
    if(!fallback)fallback=[[NSAppearance appearanceNamed:NSAppearanceNameAqua] retain];
    return self.appearance ?: fallback;
}
@end
@implementation NSWindow (MineAppearance)
- (NSAppearance *)appearance { return explicitAppearance(self); }
- (void)setAppearance:(NSAppearance *)appearance { setAppearance(self,appearance);self.viewsNeedDisplay=YES; }
- (NSAppearance *)effectiveAppearance {
    if (self.appearance) return self.appearance;
    if (self.styleMask & NSWindowStyleMaskHUDWindow) {
        static NSAppearance *hud;
        if (!hud) hud=[[NSAppearance appearanceNamed:NSAppearanceNameVibrantDark] retain];
        return hud;
    }
    return NSApplication.sharedApplication.effectiveAppearance;
}
@end
@implementation NSView (MineAppearance)
- (NSAppearance *)appearance { return explicitAppearance(self); }
- (void)setAppearance:(NSAppearance *)appearance { setAppearance(self,appearance);self.needsDisplay=YES; }
- (NSAppearance *)effectiveAppearance {
    return self.appearance ?: (self.superview ? self.superview.effectiveAppearance :
        (self.window ? self.window.effectiveAppearance : NSApplication.sharedApplication.effectiveAppearance));
}
@end
@implementation NSVisualEffectView
- (void)mineWindowKeyStateChanged:(NSNotification *)notification {
    if (_state == NSVisualEffectStateFollowsWindowActiveState &&
        _blendingMode == NSVisualEffectBlendingModeWithinWindow)
        [self setNeedsDisplayInRect:self.bounds];
}
- (void)viewWillMoveToWindow:(NSWindow *)window {
    if (self.window) {
        [NSNotificationCenter.defaultCenter removeObserver:self name:NSWindowDidBecomeKeyNotification object:self.window];
        [NSNotificationCenter.defaultCenter removeObserver:self name:NSWindowDidResignKeyNotification object:self.window];
    }
    [super viewWillMoveToWindow:window];
}
- (void)viewDidMoveToWindow {
    [super viewDidMoveToWindow];
    if (!self.window) return;
    [NSNotificationCenter.defaultCenter addObserver:self selector:@selector(mineWindowKeyStateChanged:)
                                               name:NSWindowDidBecomeKeyNotification object:self.window];
    [NSNotificationCenter.defaultCenter addObserver:self selector:@selector(mineWindowKeyStateChanged:)
                                               name:NSWindowDidResignKeyNotification object:self.window];
}
- (void)setMaterial:(NSVisualEffectMaterial)value { _material=value;self.needsDisplay=YES; }
- (void)setBlendingMode:(NSVisualEffectBlendingMode)value { _blendingMode=value;self.needsDisplay=YES; }
- (void)setState:(NSVisualEffectState)value { _state=value;self.needsDisplay=YES; }
- (void)setMaskImage:(NSImage *)image {
    [image retain];[_maskImage release];_maskImage=image;self.needsDisplay=YES;
}
- (void)drawRect:(NSRect)dirty {
    if(NSIsEmptyRect(self.bounds))return;
    BOOL dark=_material==NSVisualEffectMaterialDark || (_material==NSVisualEffectMaterialAppearanceBased &&
        [self.effectiveAppearance mineIsDark]);
    BOOL active=_state==NSVisualEffectStateActive || (_state==NSVisualEffectStateFollowsWindowActiveState && self.window.keyWindow);
    // The current host ABI has no behind-window backdrop capability.
    CGFloat alpha = _blendingMode == NSVisualEffectBlendingModeBehindWindow ? 1 : (active ? .85 : .70);
    NSColor *color=[NSColor colorWithCalibratedWhite:dark ? .16 : .92 alpha:alpha];
    NSRect bounds = self.bounds;
    NSGraphicsContext *context = NSGraphicsContext.currentContext;
    void (^fill)(void) = ^{
        [context saveGraphicsState];
        @try {
            [color setFill];
            NSRectFillUsingOperation(bounds,NSCompositeSourceOver);
        } @finally {
            [context restoreGraphicsState];
        }
    };
    if (!_maskImage) {
        fill();
        return;
    }
    struct mine_ui_gpu_effect effect = {.kind=MINE_UI_EFFECT_ALPHA_MASK};
    [context mineDrawEffect:effect inRect:bounds content:fill mask:^{
        [_maskImage mineDrawMaskInRect:bounds];
    }];
}
- (void)dealloc {
    [NSNotificationCenter.defaultCenter removeObserver:self];
    [_maskImage release];
    [super dealloc];
}
@end
