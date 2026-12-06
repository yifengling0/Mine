/* SPDX-License-Identifier: MIT -- Quartz object ownership, callback consumers and drawable bitmap layers. */
#import <CoreGraphics/CoreGraphics.h>
#import <Foundation/Foundation.h>
#import "MineColorInternal.h"
#import "MinePaintInternal.h"
#include <mine/display_abi.h>
#include <math.h>
#include <stdio.h>
#include <stdlib.h>

#define REFERENCE(T) T##Ref T##Retain(T##Ref ref){return (T##Ref)[(id)ref retain];} \
                     void T##Release(T##Ref ref){[(id)ref release];}
REFERENCE(CGDisplayMode)
REFERENCE(CGDataConsumer)
REFERENCE(CGFunction)
REFERENCE(CGGradient)
REFERENCE(CGLayer)
REFERENCE(CGPDFContentStream)
REFERENCE(CGPDFDocument)
REFERENCE(CGPDFOperatorTable)
REFERENCE(CGPDFPage)
REFERENCE(CGPDFScanner)
REFERENCE(CGPattern)
REFERENCE(CGShading)
#undef REFERENCE

@interface MineDisplayMode : NSObject {
@public struct mine_display_timing timing;
}
@end
@implementation MineDisplayMode @end
static void selectTiming(const struct mine_display_timing *item, void *context) {
    if (item->current) *(struct mine_display_timing *)context = *item;
}
static MineDisplayMode *makeMode(const struct mine_display_timing *item) {
    MineDisplayMode *mode = [MineDisplayMode new];
    if (mode) mode->timing = *item;
    return mode;
}
CGDisplayModeRef CGDisplayCopyDisplayMode(CGDirectDisplayID display) {
    struct mine_display_timing selected = {0};
    if (mine_visit_display_timings(display, selectTiming, &selected) || !selected.current) return NULL;
    return (CGDisplayModeRef)makeMode(&selected);
}
static void collectTiming(const struct mine_display_timing *item, void *context) {
    MineDisplayMode *mode = makeMode(item);
    if (mode) {
        [(NSMutableArray *)context addObject:mode];
        [mode release];
    }
}
CFArrayRef CGDisplayCopyAllDisplayModes(CGDirectDisplayID display, CFDictionaryRef options) {
    (void)options;
    NSMutableArray *modes = [NSMutableArray new];
    if (!modes) return NULL;
    int result = mine_visit_display_timings(display, collectTiming, modes);
    CFArrayRef snapshot = result ? NULL : (CFArrayRef)[modes copy];
    [modes release];
    return snapshot;
}
CGSize CGDisplayScreenSize(CGDirectDisplayID display) {
    struct mine_display_timing selected = {0};
    if (mine_visit_display_timings(display, selectTiming, &selected) || !selected.current) return CGSizeZero;
    if (selected.physical_width_mm && selected.physical_height_mm)
        return CGSizeMake(selected.physical_width_mm, selected.physical_height_mm);
    return CGSizeMake(selected.logical_width * (25.4 / 72), selected.logical_height * (25.4 / 72));
}
CFTypeID CGDisplayModeGetTypeID(void){return (CFTypeID)MineDisplayMode.class;}
CFTypeID CGLayerGetTypeID(void);
CGColorSpaceRef CGDisplayCopyColorSpace(CGDirectDisplayID display) {
    if (CGRectIsEmpty(CGDisplayBounds(display))) return NULL;
    return CGColorSpaceCreateWithName(kCGColorSpaceSRGB);
}

@interface MinePattern : NSObject {
@public
    MinePatternCell cell;
    CGPatternReleaseInfoCallback releaseInfo;
}
@end
@implementation MinePattern
- (void)dealloc {
    if (releaseInfo) releaseInfo(cell.info);
    [super dealloc];
}
@end

CGPatternRef CGPatternCreate(void *info, CGRect bounds, CGAffineTransform transform,
    CGFloat xStep, CGFloat yStep, CGPatternTiling tiling, bool colored, const CGPatternCallbacks *callbacks) {
    bounds = CGRectStandardize(bounds);
    double determinant = transform.a*transform.d - transform.b*transform.c;
    if (!callbacks || callbacks->version || !callbacks->drawPattern ||
        !isfinite(bounds.origin.x) || !isfinite(bounds.origin.y) ||
        !isfinite(bounds.size.width) || !isfinite(bounds.size.height) || CGRectIsEmpty(bounds) ||
        !isfinite(xStep) || !isfinite(yStep) || xStep <= 0 || yStep <= 0 ||
        !isfinite(determinant) || determinant == 0 || !isfinite(transform.tx) || !isfinite(transform.ty) ||
        tiling < kCGPatternTilingNoDistortion || tiling > kCGPatternTilingConstantSpacing)
        return NULL;
    MinePattern *pattern = [MinePattern new];
    pattern->cell = (MinePatternCell){bounds, transform, xStep, yStep, colored, info, callbacks->drawPattern};
    pattern->releaseInfo = callbacks->releaseInfo;
    return (CGPatternRef)pattern;
}
bool mine_cgpattern_cell(CGPatternRef value, MinePatternCell *out) {
    if (![(id)value isKindOfClass:MinePattern.class] || !out) return false;
    *out = ((MinePattern *)value)->cell;
    return true;
}

@interface MineGradient : NSObject {
@public
    CGColorSpaceRef space;
    MineGradientStop *stops;
    size_t count;
}
@end
@implementation MineGradient
- (void)dealloc {
    CGColorSpaceRelease(space);
    free(stops);
    [super dealloc];
}
@end

CGGradientRef CGGradientCreateWithColorComponents(CGColorSpaceRef space, const CGFloat *components,
                                                     const CGFloat *locations, size_t count) {
    size_t channels = CGColorSpaceGetNumberOfComponents(space);
    if (!space || !components || !channels || count < 2 || count > SIZE_MAX / sizeof(CGFloat) / (channels + 1))
        return NULL;
    NSMutableArray *colors = [NSMutableArray arrayWithCapacity:count];
    for (size_t i = 0; i < count; ++i) {
        CGColorRef color = CGColorCreate(space, components + i * (channels + 1));
        if (!color) return NULL;
        [colors addObject:(id)color];
        CGColorRelease(color);
    }
    return CGGradientCreateWithColors(space, (CFArrayRef)colors, locations);
}
CGGradientRef CGGradientCreateWithColors(CGColorSpaceRef space, CFArrayRef colors, const CGFloat *locations) {
    if (![(id)colors isKindOfClass:NSArray.class]) return NULL;
    NSArray *values = (NSArray *)colors;
    if (values.count < 2 || values.count > SIZE_MAX / sizeof(MineGradientStop)) return NULL;
    if (space && CGColorSpaceGetModel(space) != kCGColorSpaceModelRGB &&
        CGColorSpaceGetModel(space) != kCGColorSpaceModelMonochrome) return NULL;
    MineGradient *gradient = [MineGradient new];
    gradient->space = space ? CGColorSpaceRetain(space) : CGColorSpaceCreateWithName(kCGColorSpaceExtendedSRGB);
    gradient->count = values.count;
    gradient->stops = calloc(gradient->count, sizeof(*gradient->stops));
    if (!gradient->space || !gradient->stops) { [gradient release]; return NULL; }
    for (size_t index = 0; index < gradient->count; ++index) {
        CGColorRef color = (CGColorRef)values[index];
        if (CFGetTypeID(color) != CGColorGetTypeID() || CGColorGetPattern(color)) {
            [gradient release]; return NULL;
        }
        CGFloat location = locations ? locations[index] : (CGFloat)index / (gradient->count - 1);
        if (!isfinite(location) || location < 0 || location > 1 ||
            (index && location < gradient->stops[index - 1].location)) {
            [gradient release]; return NULL;
        }
        MineGradientStop *stop = &gradient->stops[index];
        const CGFloat *components = CGColorGetComponents(color);
        size_t channels = CGColorGetNumberOfComponents(color) - 1;
        double rgb[3] = {components[0], components[channels == 1 ? 0 : 1], components[channels == 1 ? 0 : 2]};
        if (!mine_cgcolor_convert_rgb(CGColorGetColorSpace(color), gradient->space,
                                      kCGRenderingIntentDefault, rgb, stop->rgb)) {
            [gradient release]; return NULL;
        }
        stop->location = location;
        stop->alpha = fmax(0, fmin(1, CGColorGetAlpha(color)));
    }
    return (CGGradientRef)gradient;
}
const MineGradientStop *mine_cggradient_stops(CGGradientRef value, size_t *count, CGColorSpaceRef *space) {
    if (![(id)value isKindOfClass:MineGradient.class]) return NULL;
    MineGradient *gradient = (MineGradient *)value;
    *count = gradient->count;
    *space = gradient->space;
    return gradient->stops;
}
size_t CGDisplayModeGetPixelWidth(CGDisplayModeRef d){return d?((MineDisplayMode *)d)->timing.pixel_width:0;}
size_t CGDisplayModeGetPixelHeight(CGDisplayModeRef d){return d?((MineDisplayMode *)d)->timing.pixel_height:0;}
size_t CGDisplayModeGetWidth(CGDisplayModeRef d){return d?((MineDisplayMode *)d)->timing.logical_width:0;}
size_t CGDisplayModeGetHeight(CGDisplayModeRef d){return d?((MineDisplayMode *)d)->timing.logical_height:0;}
double CGDisplayModeGetRefreshRate(CGDisplayModeRef d){return d?((MineDisplayMode *)d)->timing.refresh_millihz/1000.:0;}
uint32_t CGDisplayModeGetIOFlags(CGDisplayModeRef d){return d?((MineDisplayMode *)d)->timing.io_flags:0;}
bool CGDisplayModeIsUsableForDesktopGUI(CGDisplayModeRef mode) {
    return CGDisplayModeGetWidth(mode) != 0 && CGDisplayModeGetHeight(mode) != 0;
}

@interface MineDataConsumer : NSObject { @public void *info;CGDataConsumerCallbacks callbacks; }
@end
@implementation MineDataConsumer
- (void)dealloc {if(callbacks.releaseConsumer)callbacks.releaseConsumer(info);[super dealloc];}
@end
CFTypeID CGDataConsumerGetTypeID(void){return (CFTypeID)MineDataConsumer.class;}
CGDataConsumerRef CGDataConsumerCreate(void *info,const CGDataConsumerCallbacks *callbacks) {
    if(!callbacks || !callbacks->putBytes)return NULL;
    MineDataConsumer *consumer=[MineDataConsumer new];
    if(consumer){consumer->info=info;consumer->callbacks=*callbacks;}
    return (CGDataConsumerRef)consumer;
}
static size_t append(void *info,const void *buffer,size_t length){[(NSMutableData *)info appendBytes:buffer length:length];return length;}
static void releaseData(void *info){[(id)info release];}
CGDataConsumerRef CGDataConsumerCreateWithCFData(CFMutableDataRef data) {
    if(![(id)data isKindOfClass:NSMutableData.class])return NULL;
    CGDataConsumerCallbacks callbacks={append,releaseData};
    CGDataConsumerRef result=CGDataConsumerCreate((void *)data,&callbacks);
    if(result)[(id)data retain];
    return result;
}
static size_t writeFile(void *info,const void *buffer,size_t length){return fwrite(buffer,1,length,info);}
static void closeFile(void *info){fclose(info);}
CGDataConsumerRef CGDataConsumerCreateWithURL(CFURLRef url) {
    if(![(id)url isKindOfClass:NSURL.class] || ![(NSURL *)url isFileURL])return NULL;
    FILE *file=fopen([(NSURL *)url fileSystemRepresentation],"wb");if(!file)return NULL;
    CGDataConsumerCallbacks callbacks={writeFile,closeFile};
    CGDataConsumerRef result=CGDataConsumerCreate(file,&callbacks);if(!result)fclose(file);
    return result;
}
@interface MineCGFunction : NSObject {
@public void *info;CGFunctionCallbacks callbacks;NSData *domain,*range;size_t inputs,outputs;
}
@end
@implementation MineCGFunction
- (void)dealloc {if(callbacks.releaseInfo)callbacks.releaseInfo(info);[domain release];[range release];[super dealloc];}
@end
CGFunctionRef CGFunctionCreate(void *info,size_t inputs,const CGFloat *domain,size_t outputs,
                               const CGFloat *range,const CGFunctionCallbacks *callbacks) {
    if(!callbacks || callbacks->version!=0 || !callbacks->evaluate || !inputs || !outputs ||
       inputs>SIZE_MAX/(2*sizeof(CGFloat)) || outputs>SIZE_MAX/(2*sizeof(CGFloat)))return NULL;
    for(size_t i=0;domain && i<inputs;i++)if(!(domain[2*i]<=domain[2*i+1]))return NULL;
    for(size_t i=0;range && i<outputs;i++)if(!(range[2*i]<=range[2*i+1]))return NULL;
    MineCGFunction *f=[MineCGFunction new];
    if(!f)return NULL;
    if(domain)f->domain=[[NSData alloc]initWithBytes:domain length:2*inputs*sizeof(CGFloat)];
    if(range)f->range=[[NSData alloc]initWithBytes:range length:2*outputs*sizeof(CGFloat)];
    if((domain && !f->domain) || (range && !f->range)){[f release];return NULL;}
    f->inputs=inputs;f->outputs=outputs;f->info=info;f->callbacks=*callbacks;
    return (CGFunctionRef)f;
}
@interface MineShading : NSObject {
@public CGGradientRef gradient; CGFunctionRef function; CGPoint start,end; CGFloat r0,r1; CGGradientDrawingOptions options; BOOL radial;
}
@end
@implementation MineShading
- (void)dealloc { CGGradientRelease(gradient); CGFunctionRelease(function); [super dealloc]; }
@end
static CGShadingRef makeShading(CGColorSpaceRef space,CGPoint start,CGFloat r0,CGPoint end,CGFloat r1,
                                CGFunctionRef reference,bool extendStart,bool extendEnd,bool radial) {
    if (![(id)reference isKindOfClass:MineCGFunction.class] || !space || !isfinite(start.x) || !isfinite(start.y) ||
        !isfinite(end.x) || !isfinite(end.y) || !(r0>=0 && r1>=0) || !isfinite(r0) || !isfinite(r1)) return NULL;
    MineCGFunction *function=(MineCGFunction *)reference;
    CGColorSpaceModel model=CGColorSpaceGetModel(space);
    size_t n=CGColorSpaceGetNumberOfComponents(space)+1;
    if ((model!=kCGColorSpaceModelRGB && model!=kCGColorSpaceModelMonochrome) || function->inputs!=1 || function->outputs!=n) return NULL;
    const CGFloat *domain=function->domain.bytes,*range=function->range.bytes;
    MineGradient *g=[MineGradient new];
    g->space=CGColorSpaceRetain(space); g->count=1025; g->stops=calloc(g->count,sizeof(*g->stops));
    if(!g->stops){[g release];return NULL;}
    for(size_t i=0;i<g->count;i++) {
        CGFloat t=(CGFloat)i/(g->count-1), argument=domain?fmax(domain[0],fmin(domain[1],t)):t, v[4]={0};
        function->callbacks.evaluate(function->info,&argument,v);
        for(size_t j=0;j<n;j++) if(range)v[j]=fmax(range[j*2],fmin(range[j*2+1],v[j]));
        g->stops[i]=(MineGradientStop){t,{v[0],v[n==2?0:1],v[n==2?0:2]},fmax(0,fmin(1,v[n-1]))};
    }
    MineShading *shading=[MineShading new];
    shading->gradient=(CGGradientRef)g; shading->function=CGFunctionRetain(reference); shading->start=start; shading->end=end; shading->r0=r0; shading->r1=r1; shading->radial=radial;
    shading->options=(extendStart?kCGGradientDrawsBeforeStartLocation:0)|(extendEnd?kCGGradientDrawsAfterEndLocation:0);
    return (CGShadingRef)shading;
}
CGShadingRef CGShadingCreateAxial(CGColorSpaceRef space,CGPoint start,CGPoint end,CGFunctionRef function,bool before,bool after) {
    return makeShading(space,start,0,end,0,function,before,after,false);
}
CGShadingRef CGShadingCreateRadial(CGColorSpaceRef space,CGPoint start,CGFloat r0,CGPoint end,CGFloat r1,
                                    CGFunctionRef function,bool before,bool after) {
    return makeShading(space,start,r0,end,r1,function,before,after,true);
}
void CGContextDrawShading(CGContextRef context,CGShadingRef ref) {
    if (![(id)ref isKindOfClass:MineShading.class]) return;
    MineShading *s=(MineShading *)ref;
    if (s->radial) CGContextDrawRadialGradient(context,s->gradient,s->start,s->r0,s->end,s->r1,s->options);
    else CGContextDrawLinearGradient(context,s->gradient,s->start,s->end,s->options);
}
@interface MineDrawableLayer : NSObject { @public CGContextRef context;CGSize size; } @end
@implementation MineDrawableLayer
- (void)dealloc {CGContextRelease(context);[super dealloc];}
@end
CFTypeID CGLayerGetTypeID(void) { return (CFTypeID)MineDrawableLayer.class; }
CGLayerRef CGLayerCreateWithContext(CGContextRef base,CGSize size,CFDictionaryRef options) {
    if(!base || !isfinite(size.width) || !isfinite(size.height) || size.width<=0 || size.height<=0 ||
       size.width>(double)(SIZE_MAX/4) || size.height>(double)(SIZE_MAX/4) || (options && CFDictionaryGetCount(options)))return NULL;
    size_t w=(size_t)ceil(size.width),h=(size_t)ceil(size.height);
    CGColorSpaceRef space=CGBitmapContextGetColorSpace(base);
    size_t bpc=CGBitmapContextGetBitsPerComponent(base);CGBitmapInfo info=CGBitmapContextGetBitmapInfo(base);
    CGContextRef context=CGBitmapContextCreate(NULL,w,h,bpc,0,space,info);
    if(!context)return NULL;
    MineDrawableLayer *layer=[MineDrawableLayer new];
    if(!layer){CGContextRelease(context);return NULL;}
    layer->context=context;layer->size=size;return (CGLayerRef)layer;
}
CGSize CGLayerGetSize(CGLayerRef layer){return layer?((MineDrawableLayer *)layer)->size:CGSizeZero;}
CGContextRef CGLayerGetContext(CGLayerRef layer){return layer?((MineDrawableLayer *)layer)->context:NULL;}
void CGContextDrawLayerInRect(CGContextRef dest,CGRect rect,CGLayerRef layer) {
    if(!dest || !layer)return;
    CGImageRef image=CGBitmapContextCreateImage(CGLayerGetContext(layer));
    if(image){CGContextDrawImage(dest,rect,image);CGImageRelease(image);}
}
void CGContextDrawLayerAtPoint(CGContextRef dest,CGPoint origin,CGLayerRef layer) {
    CGContextDrawLayerInRect(dest,(CGRect){origin,CGLayerGetSize(layer)},layer);
}
