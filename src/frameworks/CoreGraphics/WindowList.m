/* SPDX-License-Identifier: MIT */
#import <CoreGraphics/CoreGraphics.h>
#import <Foundation/Foundation.h>
#import <CoreFoundation/CFPreferences.h>
#include <errno.h>
#include <stdlib.h>

#define WINDOW_KEY(name) CFStringRef const name=CFSTR(#name)
WINDOW_KEY(kCGWindowNumber);
WINDOW_KEY(kCGWindowStoreType);
WINDOW_KEY(kCGWindowLayer);
WINDOW_KEY(kCGWindowBounds);
WINDOW_KEY(kCGWindowSharingState);
WINDOW_KEY(kCGWindowAlpha);
WINDOW_KEY(kCGWindowOwnerPID);
WINDOW_KEY(kCGWindowMemoryUsage);
WINDOW_KEY(kCGWindowName);
WINDOW_KEY(kCGWindowOwnerName);
WINDOW_KEY(kCGWindowIsOnscreen);
#undef WINDOW_KEY

@interface NSObject (MineQuartzWindowProvider)
+ (NSArray *)mineQuartzWindowDescriptionsWithDisplayHeight:(CGFloat)height;
+ (CGError)mineSetQuartzWindow:(CGWindowID)number alpha:(float)alpha;
+ (CGError)mineSetQuartzWindow:(CGWindowID)number warp:(const CGSWarpPoint *)points;
+ (void)mineSetQuartzUpdatesDisabled:(BOOL)disabled;
@end
CGError CGSSetWindowAlpha(uint32_t connection,CGWindowID number,float alpha) {
    if (connection || !number || !isfinite(alpha) || alpha<0 || alpha>1) return kCGErrorIllegalArgument;
    Class application=NSClassFromString(@"NSApplication");
    if (![application respondsToSelector:@selector(mineSetQuartzWindow:alpha:)]) return kCGErrorCannotComplete;
    return [application mineSetQuartzWindow:number alpha:alpha];
}
static CGError setQuartzUpdatesDisabled(uint32_t connection,BOOL disabled) {
    if (connection) return kCGErrorIllegalArgument;
    Class application=NSClassFromString(@"NSApplication");
    if (![application respondsToSelector:@selector(mineSetQuartzUpdatesDisabled:)])
        return kCGErrorCannotComplete;
    [application mineSetQuartzUpdatesDisabled:disabled];
    return kCGErrorSuccess;
}
CGError CGSDisableUpdate(uint32_t connection) { return setQuartzUpdatesDisabled(connection,YES); }
CGError CGSReenableUpdate(uint32_t connection) { return setQuartzUpdatesDisabled(connection,NO); }
CGError CGSSetWindowWarp(uint32_t connection,CGWindowID number,int32_t columns,int32_t rows,
                         const CGSWarpPoint *points) {
    if (connection || !number || columns<0 || rows<0 ||
        (points ? (!columns || !rows) : (columns || rows))) return kCGErrorIllegalArgument;
    if (points && (columns!=2 || rows!=2)) return kCGErrorNotImplemented;
    Class application=NSClassFromString(@"NSApplication");
    if (![application respondsToSelector:@selector(mineSetQuartzWindow:warp:)])
        return kCGErrorCannotComplete;
    return [application mineSetQuartzWindow:number warp:points];
}

@interface MineQuartzRegistration : NSObject {
@public
    CGSNotifyProcPtr callback;
    void *context;
    uint32_t type;
    BOOL active;
}
@end
@implementation MineQuartzRegistration
@end

@interface MineQuartzHotKeys : NSObject
+ (void)refresh;
@end
static NSMutableArray<MineQuartzRegistration *> *hotKeyCallbacks;
static NSDictionary *hotKeySnapshot;

static NSDictionary *copySymbolicHotKeys(void) {
    id settings=(id)CFPreferencesCopyAppValue(CFSTR("AppleSymbolicHotKeys"),CFSTR("com.apple.symbolichotkeys"));
    if ([settings isKindOfClass:NSDictionary.class]) return settings;
    [settings release];
    return [@{} retain];
}
static void postSymbolicHotKey(NSArray<MineQuartzRegistration *> *callbacks,uint32_t type,uint32_t key) {
    for (MineQuartzRegistration *entry in callbacks) {
        BOOL deliver;
        @synchronized (MineQuartzHotKeys.class) { deliver=entry->active && entry->type==type; }
        if (deliver) entry->callback(type,&key,sizeof(key),entry->context);
    }
}
@implementation MineQuartzHotKeys
+ (void)preferencesChanged:(NSNotification *)notification {
    (void)notification;
    if (NSThread.isMainThread) [self refresh];
    else [self performSelectorOnMainThread:@selector(refresh) withObject:nil waitUntilDone:NO];
}
+ (void)refresh {
    NSDictionary *old,*current;
    NSArray *callbacks;
    @synchronized (self) {
        if (!hotKeyCallbacks.count) return;
        current=[copySymbolicHotKeys() autorelease];
        if ([hotKeySnapshot isEqual:current]) return;
        old=[hotKeySnapshot autorelease];
        hotKeySnapshot=[current retain];
        callbacks=[[hotKeyCallbacks copy] autorelease];
    }
    NSMutableSet *keys=[NSMutableSet setWithArray:old.allKeys];
    [keys addObjectsFromArray:current.allKeys];
    for (id key in keys) {
        const char *text=[key isKindOfClass:NSString.class] ? [key UTF8String] : NULL;
        if (!text || text[0]<'0' || text[0]>'9') continue;
        char *end;
        errno=0;
        unsigned long value=strtoul(text,&end,10);
        if (*end || errno==ERANGE || value>UINT32_MAX) continue;
        NSDictionary *before=old[key],*after=current[key];
        if (![before isKindOfClass:NSDictionary.class]) before=nil;
        if (![after isKindOfClass:NSDictionary.class]) after=nil;
        id oldValue=before[@"value"],newValue=after[@"value"];
        BOOL oldEnabled=[before[@"enabled"] respondsToSelector:@selector(boolValue)] && [before[@"enabled"] boolValue];
        BOOL newEnabled=[after[@"enabled"] respondsToSelector:@selector(boolValue)] && [after[@"enabled"] boolValue];
        if (oldValue!=newValue && ![oldValue isEqual:newValue])
            postSymbolicHotKey(callbacks,kCGSEventNotificationSymbolicHotKeyChanged,(uint32_t)value);
        if (oldEnabled!=newEnabled)
            postSymbolicHotKey(callbacks,newEnabled ? kCGSEventNotificationSymbolicHotKeyEnabled :
                kCGSEventNotificationSymbolicHotKeyDisabled,(uint32_t)value);
    }
}
@end
static MineQuartzRegistration *hotKeyRegistration(CGSNotifyProcPtr callback,uint32_t type,void *context) {
    for (MineQuartzRegistration *entry in hotKeyCallbacks)
        if (entry->callback==callback && entry->type==type && entry->context==context) return entry;
    return nil;
}
CGError CGSRegisterNotifyProc(CGSNotifyProcPtr callback,uint32_t type,void *context) {
    if (!callback) return kCGErrorIllegalArgument;
    if (type<kCGSEventNotificationSymbolicHotKeyChanged || type>kCGSEventNotificationSymbolicHotKeyEnabled)
        return kCGErrorNotImplemented;
    @autoreleasepool { @synchronized (MineQuartzHotKeys.class) {
        if (hotKeyRegistration(callback,type,context)) return kCGErrorSuccess;
        if (!hotKeyCallbacks) {
            hotKeyCallbacks=[NSMutableArray new];
            [NSNotificationCenter.defaultCenter addObserver:MineQuartzHotKeys.class
                selector:@selector(preferencesChanged:) name:NSUserDefaultsDidChangeNotification object:nil];
            hotKeySnapshot=copySymbolicHotKeys();
        }
        MineQuartzRegistration *entry=[MineQuartzRegistration new];
        entry->callback=callback;entry->type=type;entry->context=context;entry->active=YES;
        [hotKeyCallbacks addObject:entry];[entry release];
    } }
    return kCGErrorSuccess;
}
CGError CGSRemoveNotifyProc(CGSNotifyProcPtr callback,uint32_t type,void *context) {
    if (!callback) return kCGErrorIllegalArgument;
    @synchronized (MineQuartzHotKeys.class) {
        MineQuartzRegistration *entry=hotKeyRegistration(callback,type,context);
        if (!entry) return kCGErrorIllegalArgument;
        entry->active=NO;
        [hotKeyCallbacks removeObjectIdenticalTo:entry];
        if (!hotKeyCallbacks.count) {
            [NSNotificationCenter.defaultCenter removeObserver:MineQuartzHotKeys.class
                name:NSUserDefaultsDidChangeNotification object:nil];
            [hotKeyCallbacks release];hotKeyCallbacks=nil;
            [hotKeySnapshot release];hotKeySnapshot=nil;
        }
    }
    return kCGErrorSuccess;
}
static NSArray *sessionWindows(void) {
    CGDirectDisplayID display=CGMainDisplayID();
    if (!display) return nil;
    Class application=NSClassFromString(@"NSApplication");
    if (![application respondsToSelector:@selector(mineQuartzWindowDescriptionsWithDisplayHeight:)]) return @[];
    return [application mineQuartzWindowDescriptionsWithDisplayHeight:CGDisplayBounds(display).size.height];
}
static CGWindowID windowID(NSDictionary *info) {
    return [info[(NSString *)kCGWindowNumber] unsignedIntValue];
}
CFArrayRef CGWindowListCopyWindowInfo(CGWindowListOption option,CGWindowID relative) {
    unsigned selection=option&7;
    if ((option&~31U) || (selection && (selection&(selection-1)))) return NULL;
    NSArray *windows=sessionWindows();
    if (!windows) return NULL;
    BOOL above=selection==kCGWindowListOptionOnScreenAboveWindow, below=selection==kCGWindowListOptionOnScreenBelowWindow;
    BOOL include=(option&kCGWindowListOptionIncludingWindow)!=0;
    NSUInteger pivot=NSNotFound;
    if (above || below || include) {
        for (NSUInteger i=0;i<windows.count;++i) {
            if (windowID(windows[i])==relative) {pivot=i;break;}
        }
        if (pivot==NSNotFound) return (CFArrayRef)[@[] retain];
    }
    if (include && !above && !below && !selection) return (CFArrayRef)[@[windows[pivot]] retain];
    NSMutableArray *result=[NSMutableArray array];
    for (NSUInteger i=0;i<windows.count;++i) {
        NSDictionary *info=windows[i];
        if ((above && i>pivot) || (below && i<pivot) || ((above||below) && i==pivot && !include)) continue;
        if (selection && ![info[(NSString *)kCGWindowIsOnscreen] boolValue]) continue;
        [result addObject:info];
    }
    return (CFArrayRef)[result copy];
}
CFArrayRef CGWindowListCreate(CGWindowListOption option,CGWindowID relative) {
    CFArrayRef info=CGWindowListCopyWindowInfo(option,relative);
    if (!info) return NULL;
    CFIndex count=CFArrayGetCount(info);
    const void **values=count ? calloc((size_t)count,sizeof(*values)) : NULL;
    if (count && !values) { CFRelease(info);return NULL; }
    for (CFIndex i=0;i<count;++i)
        values[i]=(const void *)(uintptr_t)windowID((NSDictionary *)CFArrayGetValueAtIndex(info,i));
    CFArrayRef result=CFArrayCreate(NULL,values,count,NULL);
    free(values);CFRelease(info);return result;
}
CFArrayRef CGWindowListCreateDescriptionFromArray(CFArrayRef identifiers) {
    if (!identifiers) return NULL;
    NSArray *windows=sessionWindows();
    if (!windows) return NULL;
    NSMutableDictionary *byID=[NSMutableDictionary dictionaryWithCapacity:windows.count];
    for (NSDictionary *window in windows) byID[window[(NSString *)kCGWindowNumber]]=window;
    CFIndex count=CFArrayGetCount(identifiers);
    NSMutableArray *result=[NSMutableArray array];
    for (CFIndex i=0;i<count;++i) {
        uintptr_t value=(uintptr_t)CFArrayGetValueAtIndex(identifiers,i);
        if (value>UINT32_MAX) continue;
        NSDictionary *window=byID[@((CGWindowID)value)];
        if (window) [result addObject:window];
    }
    return (CFArrayRef)[result copy];
}
CGWindowLevel CGShieldingWindowLevel(void) { return 2147483630; }

@interface NSObject (MineQuartzCapture)
+ (CGImageRef)mineQuartzCopyImageForWindowNumber:(NSInteger)number;
@end
static bool quartzRect(CFDictionaryRef info,CGRect *out) {
    return CGRectMakeWithDictionaryRepresentation(CFDictionaryGetValue(info,kCGWindowBounds),out);
}
static CGFloat captureScale(CGWindowImageOption option,CGRect bounds) {
    if (option&kCGWindowImageNominalResolution) return 1;
    size_t pixels=CGDisplayPixelsWide(CGMainDisplayID());
    CGFloat logical=CGDisplayBounds(CGMainDisplayID()).size.width;
    if (!logical || !pixels) return 1;
    CGFloat scale=pixels/logical;
    if (!isfinite(scale) || scale<1) scale=1;
    (void)bounds;
    return (option&kCGWindowImageBestResolution) || scale>1 ? scale : 1;
}
static CGImageRef compositeWindows(CGRect bounds,NSArray *windows,CGWindowImageOption option) {
    if (!windows) return NULL;
    if (CGRectIsNull(bounds) || CGRectIsEmpty(bounds) ||
        !isfinite(bounds.origin.x) || !isfinite(bounds.origin.y) ||
        !isfinite(bounds.size.width) || !isfinite(bounds.size.height)) {
        bounds=CGRectNull;
        for (NSDictionary *info in windows) {
            CGRect box;
            if (quartzRect((CFDictionaryRef)info,&box))
                bounds=CGRectIsNull(bounds)?box:NSUnionRect(bounds,box);
        }
    }
    if (CGRectIsNull(bounds) || bounds.size.width<=0 || bounds.size.height<=0) return NULL;
    CGFloat scale=captureScale(option,bounds);
    size_t width=(size_t)ceil(bounds.size.width*scale),height=(size_t)ceil(bounds.size.height*scale);
    if (!width || !height || width>32768 || height>32768 || height>SIZE_MAX/width) return NULL;
    CGColorSpaceRef space=CGColorSpaceCreateDeviceRGB();
    CGBitmapInfo info=kCGImageAlphaPremultipliedFirst|kCGBitmapByteOrder32Little;
    if (option&kCGWindowImageShouldBeOpaque) info=kCGImageAlphaNoneSkipFirst|kCGBitmapByteOrder32Little;
    CGContextRef context=CGBitmapContextCreate(NULL,width,height,8,0,space,info);
    CGColorSpaceRelease(space);
    if (!context) return NULL;
    Class application=NSClassFromString(@"NSApplication");
    for (NSInteger i=(NSInteger)windows.count-1;i>=0;--i) {
        NSDictionary *window=windows[(NSUInteger)i];
        if ([window[(NSString *)kCGWindowSharingState] unsignedIntValue]==kCGWindowSharingNone) continue;
        CGRect box;
        if (!quartzRect((CFDictionaryRef)window,&box) || box.size.width<=0 || box.size.height<=0) continue;
        CGImageRef image=NULL;
        if ([application respondsToSelector:@selector(mineQuartzCopyImageForWindowNumber:)])
            image=[application mineQuartzCopyImageForWindowNumber:[window[(NSString *)kCGWindowNumber] integerValue]];
        if (!image) continue;
        CGRect dest={{(box.origin.x-bounds.origin.x)*scale,
                      (CGRectGetMaxY(bounds)-CGRectGetMaxY(box))*scale},
                     {box.size.width*scale,box.size.height*scale}};
        CGContextDrawImage(context,dest,image);
        CGImageRelease(image);
    }
    CGImageRef result=CGBitmapContextCreateImage(context);
    CGContextRelease(context);
    return result;
}
CGImageRef CGWindowListCreateImage(CGRect screenBounds,CGWindowListOption option,CGWindowID relative,CGWindowImageOption imageOption) {
    CFArrayRef info=CGWindowListCopyWindowInfo(option,relative);
    if (!info) return NULL;
    CGImageRef image=compositeWindows(screenBounds,(NSArray *)info,imageOption);
    CFRelease(info);
    return image;
}
CGImageRef CGWindowListCreateImageFromArray(CGRect screenBounds,CFArrayRef identifiers,CGWindowImageOption imageOption) {
    CFArrayRef info=CGWindowListCreateDescriptionFromArray(identifiers);
    if (!info) return NULL;
    CGImageRef image=compositeWindows(screenBounds,(NSArray *)info,imageOption);
    CFRelease(info);
    return image;
}
bool CGPreflightScreenCaptureAccess(void) {
    // WindowList composites the current guest's surfaces. No system-wide
    // screen-recording permission or backend is exposed to the guest.
    return false;
}

CGImageRef CGDisplayCreateImage(CGDirectDisplayID display) {
    CGRect bounds=CGDisplayBounds(display?display:CGMainDisplayID());
    if (CGRectIsEmpty(bounds)) return NULL;
    return CGWindowListCreateImage(bounds,kCGWindowListOptionOnScreenOnly,kCGNullWindowID,kCGWindowImageDefault);
}
CGImageRef CGDisplayCreateImageForRect(CGDirectDisplayID display,CGRect rect) {
    CGRect bounds=CGDisplayBounds(display?display:CGMainDisplayID());
    if (CGRectIsEmpty(bounds) || !isfinite(rect.origin.x) || !isfinite(rect.origin.y) ||
        !isfinite(rect.size.width) || !isfinite(rect.size.height)) return NULL;
    rect.origin.x+=bounds.origin.x;
    rect.origin.y+=bounds.origin.y;
    return CGWindowListCreateImage(rect,kCGWindowListOptionOnScreenOnly,kCGNullWindowID,kCGWindowImageDefault);
}

const CFStringRef kCGDisplayStreamSourceRect = CFSTR("SourceRect");
const CFStringRef kCGDisplayStreamDestinationRect = CFSTR("DestinationRect");
const CFStringRef kCGDisplayStreamColorSpace = CFSTR("ColorSpace");
const CFStringRef kCGDisplayStreamMinimumFrameTime = CFSTR("MinimumFrameTime");
const CFStringRef kCGDisplayStreamPreserveAspectRatio = CFSTR("PreserveAspectRatio");
const CFStringRef kCGDisplayStreamShowCursor = CFSTR("ShowCursor");
const CFStringRef kCGDisplayStreamQueueDepth = CFSTR("QueueDepth");
const CFStringRef kCGDisplayStreamYCbCrMatrix = CFSTR("YCbCrMatrix");
const CFStringRef kCGDisplayStreamYCbCrMatrix_ITU_R_709_2 = CFSTR("ITU_R_709_2");
const CFStringRef kCGDisplayStreamYCbCrMatrix_ITU_R_601_4 = CFSTR("ITU_R_601_4");
const CFStringRef kCGDisplayStreamYCbCrMatrix_SMPTE_240M_1995 = CFSTR("SMPTE_240M_1995");
