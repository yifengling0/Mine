/* SPDX-License-Identifier: MIT */
#import "../Foundation/FoundationPrivate.h"
#import "AppKitPrivate.h"
#import <AppKit/NSImageRep.h>
#import <AppKit/NSLayoutGuide.h>
@interface NSView (MineTrackingRegistration)
- (void)mineTrackingAreasDidMoveToWindow;
- (void)mineTrackingAreasWillDeallocate;
- (void)mineTrackingGeometryDidChange;
@end
#import "TitlebarAccessoryPrivate.h"
#import "MineCanvas.h"
#import "../Foundation/MineAutoresizing.h"
#include <string.h>
#include <stdatomic.h>
#import <objc/runtime.h>
#include <math.h>
@interface NSObject (MineToolTipOwner)
- (NSString *)view:(NSView *)view stringForToolTip:(NSToolTipTag)tag
             point:(NSPoint)point userData:(void *)data;
@end
@interface MineViewToolTip : NSObject {
@public
    NSRect rect;
    NSToolTipTag tag;
    __weak id owner;
    void *userData;
}
@end
@implementation MineViewToolTip @end
#include <limits.h>
#import <QuartzCore/QuartzCore.h>
#import "../QuartzCore/CAAnimationPrivate.h"
#import "../CoreText/MineCoreTextInternal.h"
static atomic_uint_least64_t geometryGeneration = 1;
uint64_t mineViewGeometryGeneration(void) {
    return atomic_load_explicit(&geometryGeneration, memory_order_relaxed);
}
static void invalidateViewGeometry(void) {
    atomic_fetch_add_explicit(&geometryGeneration, 1, memory_order_relaxed);
}
NSNotificationName const NSViewFocusDidChangeNotification = @"NSViewFocusDidChangeNotification";
NSNotificationName const NSViewGlobalFrameDidChangeNotification = @"NSViewGlobalFrameDidChangeNotification";
@interface CALayer (MineViewHosting)
- (void)mineSetHost:(id)view;
- (void)mineDisplayTree;
- (id)mineCachedContentsAtVersion:(NSUInteger)version;
- (void)mineCacheContents:(id)value version:(NSUInteger)version;
@end
@interface CAOpenGLLayer (MineViewHosting)
- (BOOL)mineAttachOpenGLToWindow:(int64_t)window x:(int32_t)x y:(int32_t)y
                          width:(int32_t)width height:(int32_t)height scale:(int32_t)scale;
- (BOOL)mineHasDirectOpenGLDrawable;
@end
@interface NSObject (MineLayerScaleDelegate)
- (BOOL)layer:(CALayer *)layer shouldInheritContentsScale:(CGFloat)scale fromWindow:(NSWindow *)window;
@end
static CGFloat larger(CGFloat a, CGFloat b) {
    return a > b ? a : b;
}
static CGFloat smaller(CGFloat a, CGFloat b) {
    return a < b ? a : b;
}
static unsigned alignment(NSAlignmentOptions options,unsigned component) {
    unsigned value=((options>>component)&1) | (((options>>(component+8))&1)<<1) | (((options>>(component+16))&1)<<2);
    if(value && value!=1 && value!=2 && value!=4)
        mineRaise(NSInvalidArgumentException,@"Conflicting backing alignment rules");
    return value;
}
static CGFloat alignedValue(CGFloat value,unsigned rule,BOOL minimum) {
    if(rule==4)return floor(value+.5);
    if(rule==1)return minimum ? ceil(value) : floor(value);
    if(rule==2)return minimum ? floor(value) : ceil(value);
    return value;
}
static void alignAxis(CGFloat *lo,CGFloat *hi,unsigned lower,unsigned upper,unsigned extent) {
    if(lower && upper && extent)mineRaise(NSInvalidArgumentException,@"Backing alignment overconstrains an axis");
    CGFloat size=alignedValue(*hi-*lo,extent,NO);
    *lo=alignedValue(*lo,lower,YES);*hi=alignedValue(*hi,upper,NO);
    if(extent){if(upper && !lower)*lo=*hi-size;else *hi=*lo+size;}
    if(*hi<*lo)*hi=*lo;
}

static NSUInteger indexOfView(NSArray *views, NSView *target) {
    for (NSUInteger i = 0; i < views.count; i++)
        if (views[i] == target)
            return i;
    return NSNotFound;
}
@interface NSObject (MineLayerPixels)
- (NSData *)mineCopyLayerPixels;
- (NSUInteger)minePixelWidth;
- (NSUInteger)minePixelVersion;
- (NSUInteger)minePixelHeight;
- (BOOL)mineHasGPUProducer;
- (BOOL)minePrepareCPULayer;
- (BOOL)mineDrawLayerGPU:(uint64_t)renderer state:(const struct mine_ui_gpu_state *)state source:(const struct mine_ui_gpu_rect *)source destination:(const struct mine_ui_gpu_rect *)destination opacity:(float)opacity flip:(BOOL)flip;
@end
static NSColor *mineLayerColor(CGColorRef color,CGFloat opacity) {
 if(!color)return nil;CGColorSpaceRef space=CGColorSpaceCreateWithName(kCGColorSpaceSRGB);
 CGColorRef rgb=CGColorCreateCopyByMatchingToColorSpace(space,kCGRenderingIntentDefault,color,NULL);CGColorSpaceRelease(space);
 if(!rgb)return nil;const CGFloat *v=CGColorGetComponents(rgb);
 NSColor *result=[NSColor colorWithSRGBRed:v[0] green:v[1] blue:v[2] alpha:v[3]*opacity];CGColorRelease(rgb);return result;
}
typedef struct {NSBezierPath *path;NSPoint current,head;} MineLayerPath;
static void mineLayerPathElement(void *raw,const CGPathElement *element) {
 MineLayerPath *b=raw;const CGPoint *p=element->points;
 switch(element->type){
 case kCGPathElementMoveToPoint:[b->path moveToPoint:p[0]];b->current=b->head=p[0];break;
 case kCGPathElementAddLineToPoint:[b->path lineToPoint:p[0]];b->current=p[0];break;
 case kCGPathElementAddCurveToPoint:[b->path curveToPoint:p[2] controlPoint1:p[0] controlPoint2:p[1]];b->current=p[2];break;
 case kCGPathElementAddQuadCurveToPoint:{NSPoint a={b->current.x+(p[0].x-b->current.x)*2/3,b->current.y+(p[0].y-b->current.y)*2/3},c={p[1].x+(p[0].x-p[1].x)*2/3,p[1].y+(p[0].y-p[1].y)*2/3};[b->path curveToPoint:p[1] controlPoint1:a controlPoint2:c];b->current=p[1];break;}
 default:[b->path closePath];b->current=b->head;break;
 }
}
static NSBezierPath *mineLayerBezier(CGPathRef path,NSPoint at,NSPoint origin) {
 MineLayerPath b={[NSBezierPath bezierPath],{0,0},{0,0}};if(path)CGPathApply(path,&b,mineLayerPathElement);
 NSAffineTransform *t=[NSAffineTransform transform];[t translateXBy:at.x-origin.x yBy:at.y-origin.y];[b.path transformUsingAffineTransform:t];return b.path;
}
static NSBezierPath *mineLayerTrimmedPath(NSBezierPath *original,CGFloat from,CGFloat to) {
 if(from<=0&&to>=1)return original;NSBezierPath *flat=original.bezierPathByFlatteningPath,*out=[NSBezierPath bezierPath];
 double total=0;NSPoint current={0,0},head={0,0},p[3];for(NSInteger i=0;i<flat.elementCount;++i){NSInteger kind=[flat elementAtIndex:i associatedPoints:p];if(kind==NSMoveToBezierPathElement)current=head=p[0];else{NSPoint q=kind==NSClosePathBezierPathElement?head:p[0];total+=hypot(q.x-current.x,q.y-current.y);current=q;}}
 double lo=fmax(0,fmin(1,from))*total,hi=fmax(0,fmin(1,to))*total,at=0;BOOL open=NO;current=head=NSZeroPoint;
 for(NSInteger i=0;i<flat.elementCount;++i){NSInteger kind=[flat elementAtIndex:i associatedPoints:p];if(kind==NSMoveToBezierPathElement){current=head=p[0];open=NO;}else{NSPoint q=kind==NSClosePathBezierPathElement?head:p[0];double dx=q.x-current.x,dy=q.y-current.y,n=hypot(dx,dy),a=fmax(lo,at),b=fmin(hi,at+n);if(b>a&&n){NSPoint start={current.x+dx*(a-at)/n,current.y+dy*(a-at)/n},end={current.x+dx*(b-at)/n,current.y+dy*(b-at)/n};if(!open){[out moveToPoint:start];open=YES;}[out lineToPoint:end];}at+=n;current=q;}}
 return out;
}
static BOOL mineLayerNativeText(CALayer *layer) {
 if(![layer isKindOfClass:CATextLayer.class])return NO;
 if(class_getMethodImplementation(layer.class,@selector(display))!=class_getMethodImplementation(CATextLayer.class,@selector(display)) ||
    class_getMethodImplementation(layer.class,@selector(drawInContext:))!=class_getMethodImplementation(CATextLayer.class,@selector(drawInContext:)))return NO;
 id string=((CATextLayer *)layer).string;
 if([string isKindOfClass:NSAttributedString.class]) {
  for(NSUInteger at=0;at<[string length];) {
   NSRange range;NSDictionary *attributes=[string attributesAtIndex:at effectiveRange:&range];
   // Ambient CGContext ink has no GPU layer-local equivalent yet. Preserve
   // the existing CoreText display path instead of substituting a text color.
   if([attributes[(id)kCTForegroundColorFromContextAttributeName] boolValue])return NO;
   at=NSMaxRange(range);
  }
 }
 return YES;
}
static BOOL mineDrawLayerGeometry(CALayer *layer,NSPoint at,CGFloat opacity) {
 if(mineLayerNativeText(layer) && NSGraphicsContext.currentContext.mineCanvas.gpu) {
  CATextLayer *text=(CATextLayer *)layer;NSGraphicsContext *context=NSGraphicsContext.currentContext;
  [context saveGraphicsState];@try {
   NSRectClip((NSRect){at,layer.bounds.size});
   mineCAEnumerateTextLayer(text,^(CTLineRef line,CGPoint position) {
    if(text.allowsFontSubpixelQuantization) {
     NSAffineTransformStruct map=context.mineCanvas.transform;
     NSPoint origin=NSMakePoint(at.x+position.x-layer.bounds.origin.x,at.y+position.y-layer.bounds.origin.y);
     NSPoint device=mineTransformPoint(map,origin);
     device.x=round(device.x*4)/4;device.y=round(device.y*4)/4;
     CGAffineTransform inverse=CGAffineTransformInvert((CGAffineTransform){map.m11,map.m12,map.m21,map.m22,map.tX,map.tY});
     CGPoint snapped=CGPointApplyAffineTransform(device,inverse);
     position.x+=snapped.x-origin.x;position.y+=snapped.y-origin.y;
    }
    for(id object in (NSArray *)CTLineGetGlyphRuns(line)) {
     CTRunRef run=(CTRunRef)object;NSDictionary *attributes=(NSDictionary *)CTRunGetAttributes(run);
     CTFontRef font=(CTFontRef)attributes[(id)kCTFontAttributeName];
     if(!font){[context mineRequireCPU:@"Text run has no resolved CoreText font"];continue;}
     CFIndex count=CTRunGetGlyphCount(run);const CGGlyph *glyphs=CTRunGetGlyphsPtr(run);
     const CGPoint *positions=CTRunGetPositionsPtr(run);
     CGAffineTransform matrix=mine_ctfont_matrix(font);CGMutablePathRef ink=CGPathCreateMutable();
     @try {
      for(CFIndex i=0;i<count;++i) {
       CGPathRef glyph=CTFontCreatePathForGlyph(font,glyphs[i],NULL);
       if(!glyph){[context mineRequireCPU:@"Text glyph has no vector outline"];continue;}
       CGAffineTransform offset={1,0,0,1,position.x+positions[i].x-matrix.tx,position.y+positions[i].y-matrix.ty};
       CGPathAddPath(ink,&offset,glyph);CGPathRelease(glyph);
      }
      NSBezierPath *path=mineLayerBezier(ink,at,layer.bounds.origin);
      path.flatness=.125;
      CGColorRef fill=(CGColorRef)attributes[(id)kCTForegroundColorAttributeName];
      if([attributes[(id)kCTForegroundColorFromContextAttributeName] boolValue])fill=NULL;
      NSColor *color=mineLayerColor(fill?:text.foregroundColor,opacity)?:NSColor.blackColor;
      CGFloat stroke=[attributes[(id)kCTStrokeWidthAttributeName] doubleValue]/100*CTFontGetSize(font);
      if(stroke<=0){[color setFill];[path fill];}
      if(stroke!=0){NSColor *outline=mineLayerColor((CGColorRef)attributes[(id)kCTStrokeColorAttributeName],opacity)?:color;[outline setStroke];path.lineWidth=fabs(stroke);[path stroke];}
     } @finally {CGPathRelease(ink);}
    }
   });
  } @finally {[context restoreGraphicsState];}
  return YES;
 }
 if([layer isKindOfClass:CAShapeLayer.class]){
  CAShapeLayer *shape=(CAShapeLayer *)layer;NSBezierPath *path=mineLayerBezier(shape.path,at,layer.bounds.origin);
  path.windingRule=[shape.fillRule isEqualToString:kCAFillRuleEvenOdd]?NSEvenOddWindingRule:NSNonZeroWindingRule;
  NSColor *fill=mineLayerColor(shape.fillColor,opacity);if(fill){[fill setFill];[path fill];}
  NSColor *stroke=mineLayerColor(shape.strokeColor,opacity);if(stroke&&shape.lineWidth>0){path=mineLayerTrimmedPath(path,shape.strokeStart,shape.strokeEnd);path.lineWidth=shape.lineWidth;path.miterLimit=fmax(1,shape.miterLimit);path.lineCapStyle=[shape.lineCap isEqualToString:kCALineCapRound]?NSRoundLineCapStyle:[shape.lineCap isEqualToString:kCALineCapSquare]?NSSquareLineCapStyle:NSButtLineCapStyle;path.lineJoinStyle=[shape.lineJoin isEqualToString:kCALineJoinRound]?NSRoundLineJoinStyle:[shape.lineJoin isEqualToString:kCALineJoinBevel]?NSBevelLineJoinStyle:NSMiterLineJoinStyle;
   NSUInteger n=shape.lineDashPattern.count;if(n){CGFloat *dash=mineAlloc(n,sizeof(CGFloat));for(NSUInteger i=0;i<n;++i)dash[i]=[shape.lineDashPattern[i] doubleValue];[path setLineDash:dash count:n phase:shape.lineDashPhase];free(dash);}[stroke setStroke];[path stroke];
  }return YES;
 }
 if([layer isKindOfClass:CAGradientLayer.class]){
  CAGradientLayer *gradient=(CAGradientLayer *)layer;NSGraphicsContext *context=NSGraphicsContext.currentContext;MineCanvas canvas=context.mineCanvas;
  if(![gradient.type isEqualToString:kCAGradientLayerAxial]||!canvas.gpu||canvas.mask)return NO;
  NSUInteger n=gradient.colors.count;if(!n)return YES;if(gradient.locations&&gradient.locations.count!=n)mineRaise(NSInvalidArgumentException,@"Gradient locations and colors count differ");
  struct mine_ui_gpu_gradient_stop *stops=mineAlloc(n,sizeof(*stops));
  @try{for(NSUInteger i=0;i<n;++i){NSColor *c=mineLayerColor((CGColorRef)gradient.colors[i],opacity);stops[i]=(struct mine_ui_gpu_gradient_stop){gradient.locations?[gradient.locations[i] doubleValue]:(n==1?0:(double)i/(n-1)),c.redComponent,c.greenComponent,c.blueComponent,c.alphaComponent};}
   NSSize size=layer.bounds.size;double ax=(gradient.endPoint.x-gradient.startPoint.x)*size.width,ay=(gradient.endPoint.y-gradient.startPoint.y)*size.height,denom=ax*ax+ay*ay;
   struct mine_ui_gpu_gradient g={at.x+gradient.startPoint.x*size.width+ax*.5,at.y+gradient.startPoint.y*size.height+ay*.5,ax,ay,denom,0,0};
   struct mine_ui_gpu_rect rectangle={at.x,at.y,size.width,size.height};struct mine_ui_gpu_state state=mineGPUState(canvas,0xffffffff,MINE_UI_SOURCE_OVER);
   if(denom>0&&mine_ui_gpu_gradient(canvas.gpu,&state,&rectangle,&g,stops,(uint32_t)n))[context mineRequireCPU:@"GPU layer gradient failed"];
  }@finally{free(stops);}return YES;
 }return NO;
}
static NSRect mineLayerContentsRect(CALayer *layer,NSPoint at,NSSize source,BOOL flipped) {
 NSSize size=layer.bounds.size;NSRect result={at,size};NSString *gravity=layer.contentsGravity;
 if([gravity isEqualToString:kCAGravityResize]||!source.width||!source.height)return result;
 NSSize natural={source.width/fmax(layer.contentsScale,.001),source.height/fmax(layer.contentsScale,.001)};
 if([gravity isEqualToString:kCAGravityResizeAspect]||[gravity isEqualToString:kCAGravityResizeAspectFill]){double x=size.width/natural.width,y=size.height/natural.height,scale=[gravity isEqualToString:kCAGravityResizeAspect]?fmin(x,y):fmax(x,y);natural.width*=scale;natural.height*=scale;}
 result.size=natural;result.origin.x+=(size.width-natural.width)*.5;result.origin.y+=(size.height-natural.height)*.5;
 if([gravity isEqualToString:kCAGravityLeft]||[gravity isEqualToString:kCAGravityTopLeft]||[gravity isEqualToString:kCAGravityBottomLeft])result.origin.x=at.x;
 if([gravity isEqualToString:kCAGravityRight]||[gravity isEqualToString:kCAGravityTopRight]||[gravity isEqualToString:kCAGravityBottomRight])result.origin.x=at.x+size.width-natural.width;
 if([gravity isEqualToString:kCAGravityBottom]||[gravity isEqualToString:kCAGravityBottomLeft]||[gravity isEqualToString:kCAGravityBottomRight])
  result.origin.y=at.y+(flipped?size.height-natural.height:0);
 if([gravity isEqualToString:kCAGravityTop]||[gravity isEqualToString:kCAGravityTopLeft]||[gravity isEqualToString:kCAGravityTopRight])
  result.origin.y=at.y+(flipped?0:size.height-natural.height);
 return result;
}
@interface NSObject (MineLayerImageVersion)
- (NSUInteger)mineLayerContentsVersion;
@end
@interface MineLayerGPURaster : NSObject {
@public
 uint64_t renderer,handle,generation;
 uint32_t width,height;
 CGRect bounds;
 CGFloat scale;
 NSArray *versions;
}
@end
@implementation MineLayerGPURaster
- (void)dealloc {
 if(handle)mine_ui_gpu_raster_release(renderer,handle);
 [versions release];[super dealloc];
}
@end
static BOOL mineLayerNativeDrawing(CALayer *layer) {
 Class type=nil;
 if([layer isKindOfClass:CAShapeLayer.class])type=CAShapeLayer.class;
 else if(mineLayerNativeText(layer))type=CATextLayer.class;
 else if([layer isKindOfClass:CAGradientLayer.class] && [((CAGradientLayer *)layer).type isEqual:kCAGradientLayerAxial])type=CAGradientLayer.class;
 return type && class_getMethodImplementation(layer.class,@selector(display))==class_getMethodImplementation(type,@selector(display)) &&
  class_getMethodImplementation(layer.class,@selector(drawInContext:))==class_getMethodImplementation(type,@selector(drawInContext:));
}
static BOOL mineLayerCanRasterGPU(CALayer *layer) {
 if(layer.hidden)return YES;
 if([layer isKindOfClass:CATextLayer.class] && !mineLayerNativeText(layer))return NO;
 if(layer.filters.count || layer.backgroundFilters.count || layer.mask || layer.geometryFlipped ||
    !CATransform3DIsAffine(layer.transform) || !CATransform3DIsIdentity(layer.sublayerTransform) ||
    (layer.shadowOpacity>0 && CGColorGetAlpha(layer.shadowColor)>0) ||
    [layer isKindOfClass:CATransformLayer.class] || [layer isKindOfClass:CAReplicatorLayer.class] ||
    [layer isKindOfClass:CAEmitterLayer.class] || [layer isKindOfClass:CAOpenGLLayer.class])return NO;
 if(!mineLayerNativeDrawing(layer) && !layer.contents &&
    (class_getMethodImplementation(layer.class,@selector(drawInContext:))!=class_getMethodImplementation(CALayer.class,@selector(drawInContext:)) ||
     [layer.delegate respondsToSelector:@selector(drawLayer:inContext:)]))return NO;
 if([layer isKindOfClass:CAGradientLayer.class] && !mineLayerNativeDrawing(layer))return NO;
 for(CALayer *child in layer.sublayers)if(!mineLayerCanRasterGPU(child))return NO;
 return YES;
}
static void mineLayerCollectVersions(CALayer *layer,NSMutableArray *versions) {
 id contents=layer.contents;
 if([contents respondsToSelector:@selector(minePixelVersion)])[versions addObject:@([contents minePixelVersion])];
 else if([contents respondsToSelector:@selector(mineLayerContentsVersion)])[versions addObject:@([contents mineLayerContentsVersion])];
 for(CALayer *child in layer.sublayers)mineLayerCollectVersions(child,versions);
}
static void mineComposeLayerContent(CALayer *,NSPoint,CGFloat,BOOL,void (^)(void));
static BOOL mineDrawLayerRasterGPU(CALayer *layer,NSPoint at,CGFloat opacity) {
 NSGraphicsContext *drawing=NSGraphicsContext.currentContext;MineCanvas canvas=drawing.mineCanvas;
 if(!canvas.gpu || canvas.mask || drawing.mineGPUFailure || !mineLayerCanRasterGPU(layer))return NO;
 CGRect bounds=[layer mineRasterLocalBounds];CGFloat scale=layer.rasterizationScale;
 double width=ceil(bounds.size.width*scale),height=ceil(bounds.size.height*scale);
 if(!(scale>0) || !isfinite(scale) || !isfinite(bounds.origin.x) || !isfinite(bounds.origin.y) ||
    !(width>0 && height>0 && width<=INT32_MAX && height<=INT32_MAX))return NO;
 uint64_t generation=[layer mineRasterGeneration];
 NSMutableArray *versions=[NSMutableArray array];mineLayerCollectVersions(layer,versions);
 MineLayerGPURaster *cache=[[layer mineGPURasterRepresentation] retain];
 if(cache && (cache->renderer!=canvas.gpu || cache->scale!=scale || !CGRectEqualToRect(cache->bounds,bounds))) {
  [cache release];cache=nil;
 }
 if(!cache){cache=[MineLayerGPURaster new];cache->renderer=canvas.gpu;cache->width=(uint32_t)width;cache->height=(uint32_t)height;cache->bounds=bounds;cache->scale=scale;}
 @try {
  if(!cache->handle || cache->generation!=generation || ![cache->versions isEqual:versions]) {
   uint64_t handle=mine_ui_gpu_raster_begin(canvas.gpu,cache->handle,(uint32_t)width,(uint32_t)height);
   if(!handle)return NO;
   cache->handle=handle;
   NSGraphicsContext *local=[NSGraphicsContext mineContextWithGPU:canvas.gpu width:(NSUInteger)width height:(NSUInteger)height backingScale:1];
   [local mineSetTransform:(NSAffineTransformStruct){width/bounds.size.width,0,0,height/bounds.size.height,-bounds.origin.x*width/bounds.size.width,-bounds.origin.y*height/bounds.size.height} append:NO];
   BOOL complete=NO;
   [NSGraphicsContext saveGraphicsState];[NSGraphicsContext setCurrentContext:local];
   @try { mineComposeLayerContent(layer,NSZeroPoint,1,YES,nil);complete=!local.mineGPUFailure; }
   @finally {
    [NSGraphicsContext restoreGraphicsState];
    if(mine_ui_gpu_raster_end(canvas.gpu,handle,complete))complete=NO;
   }
   if(!complete)return NO;
   cache->generation=generation;[cache->versions release];cache->versions=[versions copy];
   NSMutableArray *after=[NSMutableArray array];mineLayerCollectVersions(layer,after);
   if([versions isEqual:after])[layer mineCacheGPURasterRepresentation:cache generation:generation];
  }
  NSRect destination=NSOffsetRect(bounds,at.x-layer.bounds.origin.x,at.y-layer.bounds.origin.y);
  NSAffineTransformStruct map=canvas.transform;
  CGFloat compositionScale=fmax(hypot(map.m11,map.m12),hypot(map.m21,map.m22));
  NSString *filter=compositionScale<scale ? layer.minificationFilter : layer.magnificationFilter;
  struct mine_ui_gpu_state state=mineGPUState(canvas,0xffffffff,MINE_UI_SOURCE_OVER);
  struct mine_ui_gpu_rect target={destination.origin.x,destination.origin.y,destination.size.width,destination.size.height};
  if(mine_ui_gpu_raster_draw(canvas.gpu,&state,cache->handle,&target,fmin(1,opacity),drawing.isFlipped,![filter isEqual:kCAFilterNearest])) {
   [drawing mineRequireCPU:@"GPU raster texture composition failed"];return YES;
  }
  return YES;
 } @finally { [cache release]; }
}
static void mineComposeLayer(CALayer *layer,NSPoint origin,CGFloat parentOpacity) {
 mineComposeLayerContent(layer,origin,parentOpacity,NO,nil);
}
static void mineComposeLayerContent(CALayer *layer,NSPoint origin,CGFloat parentOpacity,BOOL rasterContent,void (^drawBackingContents)(void)) {
 layer=layer.presentationLayer;
 if(layer.hidden||layer.opacity<=0)return;
 CGFloat opacity=rasterContent?1:parentOpacity*layer.opacity;NSRect frame=layer.frame;
 NSPoint at=rasterContent?layer.bounds.origin:NSMakePoint(origin.x+frame.origin.x,origin.y+frame.origin.y);
 NSGraphicsContext *drawing=NSGraphicsContext.currentContext;BOOL alphaGroup=NO;CGFloat groupOpacity=opacity;[drawing saveGraphicsState];@try{
 if ([layer isKindOfClass:CATransformLayer.class]) {
     mineCAEnumerateTransformPlanes((CATransformLayer *)layer,at,^(CALayer *child,const double *matrix,CGFloat alpha) {
         CGRect b=child.bounds;
         CGImageRef contents=mineCACopyLayerRaster(child,child.contentsScale);
         if (!contents) return;
         NSImage *image=[[[NSImage alloc] initWithCGImage:contents size:b.size] autorelease];
         CGImageRelease(contents);
         [drawing mineDrawProjective:matrix inRect:b content:^{
             [image drawInRect:b fromRect:NSZeroRect operation:NSCompositeSourceOver fraction:opacity*alpha respectFlipped:YES hints:nil];
         }];
     });
     return;
 }
 if(!rasterContent&&!CATransform3DIsIdentity(layer.transform)){NSAffineTransform *map=[NSAffineTransform transform];NSPoint anchor={at.x+frame.size.width*layer.anchorPoint.x,at.y+frame.size.height*layer.anchorPoint.y};[map translateXBy:anchor.x yBy:anchor.y];NSAffineTransform *value=[NSAffineTransform transform];CGAffineTransform a=layer.affineTransform;value.transformStruct=(NSAffineTransformStruct){a.a,a.b,a.c,a.d,a.tx,a.ty};[map appendTransform:value];[map translateXBy:-anchor.x yBy:-anchor.y];[map concat];}
 if(layer.shouldRasterize && !rasterContent) {
  if(mineDrawLayerRasterGPU(layer,at,opacity))return;
  CGRect rasterBounds;
  CGImageRef raster=mineCACopyRasterizedLayer(layer,&rasterBounds);
  if(raster) {
   @try {
   NSImage *image=[layer mineRasterRepresentationForImage:raster];
   if(!image) {
    image=[[[NSImage alloc] initWithCGImage:raster size:rasterBounds.size] autorelease];
    [layer mineCacheRasterRepresentation:image image:raster];
   }
   NSRect destination=NSOffsetRect(rasterBounds,at.x-layer.bounds.origin.x,at.y-layer.bounds.origin.y);
   NSAffineTransformStruct map=drawing.mineCanvas.transform;
   CGFloat scale=fmax(hypot(map.m11,map.m12),hypot(map.m21,map.m22));
   NSString *filter=scale<layer.rasterizationScale ? layer.minificationFilter : layer.magnificationFilter;
   NSDictionary *hints=[filter isEqual:kCAFilterNearest] ? @{NSImageHintInterpolation:@(NSImageInterpolationNone)} : nil;
   [image drawInRect:destination fromRect:NSZeroRect operation:NSCompositeSourceOver
       fraction:opacity respectFlipped:YES hints:hints];
   } @finally { CGImageRelease(raster); }
  }
  return;
 }
 if(mineCALayerHasMonochromeFilter(layer)) {
  CGImageRef raster=mineCACopyLayerRaster(layer,layer.contentsScale);
  if(raster){
   NSImage *image=[[[NSImage alloc] initWithCGImage:raster size:frame.size] autorelease];
   CGImageRelease(raster);
   [image drawInRect:(NSRect){at,frame.size} fromRect:NSZeroRect operation:NSCompositeSourceOver
      fraction:opacity respectFlipped:YES hints:nil];
  }
  return;
 }
 if(drawing.mineCanvas.gpu && !rasterContent && layer.allowsGroupOpacity && opacity<1 && layer.sublayers.count) {
  if(mine_ui_gpu_group_begin(drawing.mineCanvas.gpu)){[drawing mineRequireCPU:@"Layer opacity group allocation failed"];return;}
  alphaGroup=YES;opacity=1;
 }
 NSBezierPath *border=layer.cornerRadius>0?[NSBezierPath bezierPathWithRoundedRect:(NSRect){at,frame.size} xRadius:layer.cornerRadius yRadius:layer.cornerRadius]:[NSBezierPath bezierPathWithRect:(NSRect){at,frame.size}];
 NSColor *background=mineLayerColor(layer.backgroundColor,opacity);if(background){[background setFill];[border fill];}
 if(layer.masksToBounds)[border addClip];
 if ([layer isKindOfClass:CAEmitterLayer.class]) {
     CAEmitterLayer *emitter=(CAEmitterLayer *)layer;
     NSCache *cache=objc_getAssociatedObject(emitter.modelLayer ?: emitter, @selector(mineEnumerateParticles:));
     if (!cache) {
         cache=[[[NSCache alloc] init] autorelease]; cache.countLimit=128;
         objc_setAssociatedObject(emitter.modelLayer ?: emitter,@selector(mineEnumerateParticles:),cache,OBJC_ASSOCIATION_RETAIN_NONATOMIC);
     }
     BOOL additive=[emitter.renderMode isEqual:kCAEmitterLayerAdditive];
     [emitter mineEnumerateParticles:^(CGImageRef sprite,CGPoint p,CGSize size,CGFloat angle,CGFloat alpha) {
         NSImage *image=[cache objectForKey:(id)sprite];
         if (!image) {
             image=[[[NSImage alloc] initWithCGImage:sprite size:NSMakeSize(CGImageGetWidth(sprite),CGImageGetHeight(sprite))] autorelease];
             if (!image) return;
             [cache setObject:image forKey:(id)sprite];
         }
         [drawing saveGraphicsState];
         NSAffineTransform *matrix=[NSAffineTransform transform];
         [matrix translateXBy:at.x+p.x-layer.bounds.origin.x yBy:at.y+p.y-layer.bounds.origin.y];
         if(angle) [matrix rotateByRadians:angle];
         [matrix concat];
         [image drawInRect:NSMakeRect(-size.width/2,-size.height/2,size.width,size.height) fromRect:NSZeroRect
                    operation:additive?NSCompositePlusLighter:NSCompositeSourceOver fraction:alpha*opacity respectFlipped:YES hints:nil];
         [drawing restoreGraphicsState];
     }];
 }
 BOOL geometry=mineDrawLayerGeometry(layer,at,opacity);
 id contents=geometry?nil:layer.contents;
 CALayer *cacheOwner=layer.modelLayer;if(!cacheOwner||cacheOwner.contents!=contents)cacheOwner=layer;
 if([cacheOwner isKindOfClass:CAOpenGLLayer.class]&&[(CAOpenGLLayer *)cacheOwner mineHasDirectOpenGLDrawable]){
  [NSColor.clearColor setFill];NSRectFill((NSRect){at,frame.size});contents=nil;
 }
 if ([contents isKindOfClass:NSImage.class]) {
     NSImage *image=contents;
     CGFloat scale=[image recommendedLayerContentsScale:layer.contentsScale];
     NSRect destination=mineLayerContentsRect(layer,at,NSMakeSize(image.size.width*scale,image.size.height*scale),drawing.isFlipped);
     CGRect crop=layer.contentsRect;
     NSRect source=NSMakeRect(crop.origin.x*image.size.width,crop.origin.y*image.size.height,
         crop.size.width*image.size.width,crop.size.height*image.size.height);
     [image drawInRect:destination fromRect:source operation:NSCompositeSourceOver fraction:opacity respectFlipped:NO hints:nil];
 }
 if([contents isKindOfClass:(Class)CGImageGetTypeID()]){NSImage *image=[cacheOwner mineCachedContentsAtVersion:0];if(!image){image=[[[NSImage alloc]initWithCGImage:(CGImageRef)contents size:NSZeroSize]autorelease];[cacheOwner mineCacheContents:image version:0];}NSRect destination=mineLayerContentsRect(layer,at,image.size,drawing.isFlipped);CGRect crop=layer.contentsRect;NSRect source={{crop.origin.x*image.size.width,crop.origin.y*image.size.height},{crop.size.width*image.size.width,crop.size.height*image.size.height}};[image drawInRect:destination fromRect:source operation:NSCompositeSourceOver fraction:opacity respectFlipped:NO hints:nil];}
 if([contents respondsToSelector:@selector(mineCopyLayerPixels)]){
 @synchronized(contents){
  BOOL external=[contents respondsToSelector:@selector(mineHasGPUProducer)]&&[contents mineHasGPUProducer];
  NSGraphicsContext *context=NSGraphicsContext.currentContext;MineCanvas initial=context.mineCanvas;
  BOOL flipped=context.isFlipped;
  BOOL direct=external&&initial.gpu&&!initial.mask&&!context.mineGPUFailure,drawn=NO;
  if(direct){
   [context saveGraphicsState];@try{
    NSRectClip((NSRect){at,frame.size});MineCanvas canvas=context.mineCanvas;
    if(canvas.gpu&&!canvas.mask&&!context.mineGPUFailure){
    struct mine_ui_gpu_state state=mineGPUState(canvas,0xffffffff,MINE_UI_SOURCE_OVER);
    struct mine_ui_gpu_rect source={0,0,[contents minePixelWidth],[contents minePixelHeight]};
    NSRect placement=mineLayerContentsRect(layer,at,NSMakeSize(source.width,source.height),flipped);
    struct mine_ui_gpu_rect destination={placement.origin.x,placement.origin.y,placement.size.width,placement.size.height};
    drawn=[contents mineDrawLayerGPU:canvas.gpu state:&state source:&source destination:&destination opacity:opacity<1?opacity:1 flip:!flipped];
    // Only a producer which explicitly relinquished sharing before sampling
    // permits a CPU fallback. A submitted/unsynchronized consumer stays fatal.
    if(!drawn&&[contents mineHasGPUProducer])mineRaise(NSInternalInconsistencyException,@"External GPU layer import or synchronization failed");
    }else if(canvas.gpu&&canvas.mask)[context mineRequireCPU:@"CPU clip mask on external GPU layer"];
   }@finally{[context restoreGraphicsState];}
  }
  if(!drawn){
   if(external&&initial.gpu&&initial.mask)[context mineRequireCPU:@"CPU clip mask on external GPU layer"];
   if(external&&![contents minePrepareCPULayer])mineRaise(NSInternalInconsistencyException,@"External layer CPU synchronization failed");
  NSUInteger version=[contents minePixelVersion];NSImage *image=[cacheOwner mineCachedContentsAtVersion:version];
  if(!image){
   NSData *pixels=[contents mineCopyLayerPixels];NSUInteger width=[contents minePixelWidth],height=[contents minePixelHeight];
   if(external&&(!pixels||pixels.length!=width*height*4))mineRaise(NSInternalInconsistencyException,@"External layer CPU synchronization failed");
   if(pixels&&width&&height&&pixels.length==width*height*4){image=[NSImage mineImageWithPremultipliedPixels:pixels.bytes width:width height:height];[cacheOwner mineCacheContents:image version:[contents minePixelVersion]];}[pixels release];
  }
  if(image) {
   NSRect placement=mineLayerContentsRect(layer,at,image.size,flipped);
   [image drawInRect:placement fromRect:NSZeroRect operation:NSCompositeSourceOver fraction:opacity respectFlipped:YES hints:nil];
  }
  }
 }
 }
 if (drawBackingContents) {
  [drawing saveGraphicsState];
  @try { drawBackingContents(); } @finally { [drawing restoreGraphicsState]; }
 }
 NSColor *stroke=mineLayerColor(layer.borderColor,opacity);if(stroke&&layer.borderWidth>0){[stroke setStroke];border.lineWidth=layer.borderWidth;[border stroke];}
 NSArray *children=layer.sublayers;
 if (children.count>1) children=[children sortedArrayUsingComparator:^NSComparisonResult(CALayer *a,CALayer *b){return a.zPosition<b.zPosition?NSOrderedAscending:a.zPosition>b.zPosition?NSOrderedDescending:NSOrderedSame;}];
 [NSGraphicsContext saveGraphicsState];@try{
  if(layer.masksToBounds)NSRectClip((NSRect){at,frame.size});
  NSPoint childOrigin=NSMakePoint(at.x-layer.bounds.origin.x,at.y-layer.bounds.origin.y);
  if([layer isKindOfClass:CAReplicatorLayer.class] && children.count) {
   CAReplicatorLayer *replicator=(CAReplicatorLayer *)layer;
   CGAffineTransform value=mineCAReplicatorStep(replicator,NSMakePoint(at.x+frame.size.width/2,at.y+frame.size.height/2));
   NSAffineTransform *step=[NSAffineTransform transform];
   step.transformStruct=(NSAffineTransformStruct){value.a,value.b,value.c,value.d,value.tx,value.ty};
   for(NSInteger i=0;i<replicator.instanceCount;++i){
    for(CALayer *child in children)mineComposeLayer(child,childOrigin,opacity);
    [step concat];
   }
  } else {
   for(CALayer *child in children)mineComposeLayer(child,childOrigin,opacity);
  }
 }@finally{[NSGraphicsContext restoreGraphicsState];}
 }@finally{
  if(alphaGroup && mine_ui_gpu_group_end(drawing.mineCanvas.gpu,fmin(1,groupOpacity)))
   [drawing mineRequireCPU:@"Layer opacity group composition failed"];
  [drawing restoreGraphicsState];
 }
}

static void mineDetachOpenGLLayer(CALayer *layer) {
    if ([layer isKindOfClass:CAOpenGLLayer.class])
        [(CAOpenGLLayer *)layer mineAttachOpenGLToWindow:0 x:0 y:0 width:0 height:0 scale:1];
}

static void mineUpdateLayerScale(CALayer *layer, NSWindow *window, CGFloat scale, BOOL automatic) {
    if (!layer) return;
    if (layer.contentsScale != scale) {
        id delegate = layer.delegate;
        BOOL inherits = [delegate respondsToSelector:@selector(layer:shouldInheritContentsScale:fromWindow:)]
            ? [delegate layer:layer shouldInheritContentsScale:scale fromWindow:window]
            : automatic;
        if (inherits) {
            layer.contentsScale = scale;
            [layer setNeedsDisplay];
        }
    }
    for (CALayer *child in layer.sublayers)
        mineUpdateLayerScale(child, window, scale, NO);
}

static void mineAttachOpenGLLayer(CALayer *layer, NSView *view, NSGraphicsContext *drawing) {
    if (![layer isKindOfClass:CAOpenGLLayer.class]) return;
    NSWindow *window = view.window;
    if (layer.hidden || layer.opacity <= 0) {
        mineDetachOpenGLLayer(layer);
        return;
    }
    CAOpenGLLayer *gl = (CAOpenGLLayer *)layer;
    CGFloat scale = window.backingScaleFactor ?: 1;
    if (layer.contentsScale != scale) {
        id delegate = layer.delegate;
        if (![delegate respondsToSelector:@selector(layer:shouldInheritContentsScale:fromWindow:)] ||
            [delegate layer:layer shouldInheritContentsScale:scale fromWindow:window])
            layer.contentsScale = scale;
    }
    NSRect rect = [view convertRect:view.bounds toView:nil];
    BOOL direct = layer.opaque && layer.opacity == 1 && !layer.cornerRadius && !layer.mask &&
        !layer.borderWidth && NSEqualSizes(layer.bounds.size, view.bounds.size) &&
        CATransform3DIsIdentity(layer.transform) && window.visible && window.alphaValue == 1 &&
        NSEqualRects(view.visibleRect, view.bounds) && scale == layer.contentsScale &&
        scale >= 1 && scale <= 8 && fabs(scale - round(scale)) < .000001;
    if (drawing) {
        NSRect device = [drawing mineWindowRectToDevice:rect];
        MineCanvas canvas = drawing.mineCanvas;
        direct = direct && !canvas.mask && !canvas.gpuMask && canvas.transform.m12 == 0 &&
            canvas.transform.m21 == 0 && NSEqualRects(NSIntersectionRect(device, canvas.clip), device) &&
            NSEqualRects(NSIntersectionRect(device, canvas.baseClip), device);
    }
    for (NSView *ancestor = view; direct && ancestor; ancestor = ancestor.superview)
        if (ancestor.alphaValue != 1) direct = NO;
    CGFloat geometry[] = {rect.origin.x, window.frame.size.height - NSMaxY(rect),
                          rect.size.width, rect.size.height};
    for (unsigned i = 0; direct && i < 4; ++i)
        if (!isfinite(geometry[i]) || fabs(geometry[i] - round(geometry[i])) > .000001 ||
            fabs(geometry[i]) > INT_MAX) direct = NO;
    if (direct) {
        [gl mineAttachOpenGLToWindow:window.windowNumber x:lround(geometry[0]) y:lround(geometry[1])
                             width:lround(geometry[2]) height:lround(geometry[3]) scale:lround(scale)];
    } else {
        CGFloat width = ceil(layer.bounds.size.width * layer.contentsScale);
        CGFloat height = ceil(layer.bounds.size.height * layer.contentsScale);
        if (width > 0 && height > 0 && width <= 16384 && height <= 16384)
            [gl mineAttachOpenGLToWindow:0 x:0 y:0 width:width height:height scale:1];
        else
            [gl mineAttachOpenGLToWindow:0 x:0 y:0 width:0 height:0 scale:1];
    }
}

@implementation NSView {
    NSMutableArray *_cursorRects;
    BOOL _cursorRectsValid;
    NSRect _frame, _bounds, _dirty;
    BOOL _allowsDrawingOutsideBounds;
    const NSRect *_drawingRect;
    BOOL _needsSeparateDrawingSurface;
    BOOL _automaticLayer, _explicitRedrawPolicy, _explicitContentsPlacement;
    NSViewLayerContentsRedrawPolicy _redrawPolicy;
    NSViewLayerContentsPlacement _contentsPlacement;
    CGFloat _lastBackingScale;
    NSView *_parent;
    NSWindow *_rootWindow;
    __weak NSViewController *_controller;
    __weak NSView *_nextKeyView, *_previousKeyView;
    BOOL _appearanceTransition;
    NSMutableArray *_children;
    NSArray *_subviewSnapshot;
    BOOL _hidden, _autoresizes;
    NSAutoresizingMaskOptions _mask;
    NSArray *_draggedTypes;
    NSMutableArray *_toolTips;
    NSToolTipTag _nextToolTipTag;
    NSUserInterfaceLayoutDirection _layoutDirection;
    BOOL _explicitLayoutDirection;
    NSFocusRingType _focusRingType;
    NSTouchTypeMask _allowedTouchTypes;
    BOOL _postsFrameChanges, _postsBoundsChanges, _pendingFrameChange, _pendingBoundsChange;
    NSUInteger _frameChangeDepth;
    NSShadow *_shadow;
    BOOL _canDrawConcurrently, _canDrawSubviewsIntoLayer;
    NSArray *_contentFilters, *_backgroundFilters;
    id _compositingFilter;
}
@synthesize allowedTouchTypes = _allowedTouchTypes;
- (BOOL)acceptsTouchEvents {
    return (self.allowedTouchTypes & NSTouchTypeMaskIndirect) != 0;
}
- (void)setAcceptsTouchEvents:(BOOL)accepts {
    NSTouchTypeMask types = self.allowedTouchTypes;
    self.allowedTouchTypes = accepts ? types | NSTouchTypeMaskIndirect : types & ~NSTouchTypeMaskIndirect;
}
- (BOOL)needsPanelToBecomeKey { return NO; }
- (NSToolTipTag)addToolTipRect:(NSRect)rect owner:(id)owner userData:(void *)data {
    MineViewToolTip *entry = [[[MineViewToolTip alloc] init] autorelease];
    entry->rect = rect;
    entry->owner = owner;
    entry->userData = data;
    // Zero is reserved for an invalid tooltip tag.
    entry->tag = ++_nextToolTipTag;
    if (!_toolTips) _toolTips = [NSMutableArray new];
    [_toolTips addObject:entry];
    return entry->tag;
}
- (void)removeToolTip:(NSToolTipTag)tag {
    for (NSUInteger i = 0; i < _toolTips.count; ++i) {
        MineViewToolTip *entry = _toolTips[i];
        if (entry->tag == tag) { [_toolTips removeObjectAtIndex:i]; break; }
    }
}
- (void)removeAllToolTips {
    [_toolTips removeAllObjects];
    self.toolTip = nil;
}
- (NSString *)mineToolTipAtWindowPoint:(NSPoint)point {
    NSPoint local = [self convertPoint:point fromView:nil];
    // An owner may remove its tooltip from inside the dynamic text callback.
    for (MineViewToolTip *entry in [[_toolTips copy] autorelease]) {
        id owner = entry->owner;
        if (!owner || ![self mouse:local inRect:entry->rect]) continue;
        NSString *text = [owner respondsToSelector:@selector(view:stringForToolTip:point:userData:)]
            ? [owner view:self stringForToolTip:entry->tag point:local userData:entry->userData]
            : [owner description];
        if ([text isKindOfClass:NSString.class] && text.length) return text;
    }
    return self.toolTip;
}
- (BOOL)inLiveResize { return self.window.inLiveResize; }
@dynamic appearance,effectiveAppearance;
+ (NSFocusRingType)defaultFocusRingType { return NSFocusRingTypeExterior; }
- (NSFocusRingType)focusRingType { return _focusRingType; }
- (void)setFocusRingType:(NSFocusRingType)type {
    if (_focusRingType == type) return;
    _focusRingType = type;
    // This is drawing policy. A custom view remains responsible for drawing
    // its own ring; changing policy invalidates any previous decoration.
    self.needsDisplay = YES;
}
- (NSView *)nextKeyView { return _nextKeyView; }
- (NSView *)previousKeyView { return _previousKeyView; }
- (void)setNextKeyView:(NSView *)view {
    if (view && ![view isKindOfClass:NSView.class])
        mineRaise(NSInvalidArgumentException,@"Key view must be an NSView");
    if (_nextKeyView == view)return;
    if (_nextKeyView && _nextKeyView->_previousKeyView == self)_nextKeyView->_previousKeyView=nil;
    _nextKeyView=view;
    if (view)view->_previousKeyView=self;
}
- (BOOL)canBecomeKeyView {
    return self.window && self.window.canBecomeKeyWindow &&
        !self.hiddenOrHasHiddenAncestor && self.acceptsFirstResponder;
}
- (NSView *)mineValidKeyViewForward:(BOOL)forward {
    NSMutableArray *visited=[NSMutableArray array];
    NSView *view=forward ? self.nextKeyView : self.previousKeyView;
    while(view && indexOfView(visited,view)==NSNotFound) {
        if(view==self)return nil;
        if(view.canBecomeKeyView)return view;
        [visited addObject:view];
        view=forward ? view.nextKeyView : view.previousKeyView;
    }
    return nil;
}
- (NSView *)nextValidKeyView { return [self mineValidKeyViewForward:YES]; }
- (NSView *)previousValidKeyView { return [self mineValidKeyViewForward:NO]; }
static void appendKeyViews(NSView *parent, NSMutableArray *order) {
    for (NSView *child in parent.subviews) {
        [order addObject:child];
        appendKeyViews(child,order);
    }
}
- (void)_setDefaultKeyViewLoop {
    NSMutableArray *order=[NSMutableArray arrayWithObject:self];
    appendKeyViews(self,order);
    NSView *previous=self;
    for (NSUInteger i=1;i<order.count;++i) {
        NSView *next=order[i]; previous.nextKeyView=next; previous=next;
    }
    previous.nextKeyView=self;
}
- (NSView *)_findLastViewInKeyViewLoopStartingAtView:(NSView *)first {
    if (![first isDescendantOf:self]) return nil;
    NSHashTable *visited=[NSHashTable hashTableWithOptions:NSPointerFunctionsObjectPointerPersonality];
    NSView *last=first;
    for (NSView *view=first; [view isDescendantOf:self] && ![visited containsObject:view]; view=view.nextKeyView) {
        [visited addObject:view];
        last=view;
    }
    return last;
}
- (NSUserInterfaceLayoutDirection)userInterfaceLayoutDirection {
    return _explicitLayoutDirection ? _layoutDirection : NSApplication.sharedApplication.userInterfaceLayoutDirection;
}
- (void)setUserInterfaceLayoutDirection:(NSUserInterfaceLayoutDirection)direction {
    if(direction!=NSUserInterfaceLayoutDirectionLeftToRight && direction!=NSUserInterfaceLayoutDirectionRightToLeft)
        mineRaise(NSInvalidArgumentException,@"Invalid user interface layout direction");
    _layoutDirection=direction;_explicitLayoutDirection=YES;self.needsLayout=YES;self.needsDisplay=YES;
}
- (void)registerForDraggedTypes:(NSArray<NSString *> *)types {
    NSMutableArray *all=[NSMutableArray arrayWithArray:self.registeredDraggedTypes];
    for(NSString *type in types)if(![all containsObject:type])[all addObject:type];
    NSArray *snapshot=[all copy];[_draggedTypes release];_draggedTypes=snapshot;
}
- (void)unregisterDraggedTypes { [_draggedTypes release];_draggedTypes=nil; }
- (NSRect)backingAlignedRect:(NSRect)rect options:(NSAlignmentOptions)options {
    if(options & ~0x3F3F3FUL)
        mineRaise(NSInvalidArgumentException,[NSString stringWithFormat:@"Unsupported backing alignment options: 0x%lx",(unsigned long)options]);
    CGFloat scale=self.window ? self.window.backingScaleFactor : 1;
    NSRect backing=[self convertRect:rect toView:nil];
    CGFloat x=NSMinX(backing)*scale,y=NSMinY(backing)*scale,right=NSMaxX(backing)*scale,top=NSMaxY(backing)*scale;
    unsigned minY=alignment(options,1),maxY=alignment(options,3);
    if([self convertPoint:NSMakePoint(0,1) toView:nil].y<[self convertPoint:NSZeroPoint toView:nil].y){unsigned swap=minY;minY=maxY;maxY=swap;}
    alignAxis(&x,&right,alignment(options,0),alignment(options,2),alignment(options,4));
    alignAxis(&y,&top,minY,maxY,alignment(options,5));
    return [self convertRect:NSMakeRect(x/scale,y/scale,(right-x)/scale,(top-y)/scale) fromView:nil];
}
- (NSRect)centerScanRect:(NSRect)rect {
    // Snap both corners in device space, then return to the caller's logical
    // coordinates. The window transform includes fractional frame positions,
    // scaled bounds and flipped ancestors; snapping in local space loses them.
    CGFloat scale = self.window ? self.window.backingScaleFactor : 1;
    NSRect device = [self convertRect:rect toView:nil];
    CGFloat x = floor(NSMinX(device) * scale) + .5;
    CGFloat y = floor(NSMinY(device) * scale) + .5;
    CGFloat right = floor(NSMaxX(device) * scale) + .5;
    CGFloat top = floor(NSMaxY(device) * scale) + .5;
    return [self convertRect:NSMakeRect(x/scale, y/scale,
                                      (right-x)/scale, (top-y)/scale) fromView:nil];
}
- (NSArray *)registeredDraggedTypes { return _draggedTypes ?: @[]; }
- (NSSize)convertSizeToBacking:(NSSize)size {
    NSPoint origin=[self convertPoint:NSZeroPoint toView:nil],unit=[self convertPoint:NSMakePoint(1,1) toView:nil];
    CGFloat scale=self.window ? self.window.backingScaleFactor : 1;
    return NSMakeSize(size.width*fabs(unit.x-origin.x)*scale,size.height*fabs(unit.y-origin.y)*scale);
}
- (NSSize)convertSizeFromBacking:(NSSize)size {
    NSSize scale=[self convertSizeToBacking:NSMakeSize(1,1)];
    return NSMakeSize(scale.width ? size.width/scale.width : 0,scale.height ? size.height/scale.height : 0);
}
- (NSPoint)convertPointToBacking:(NSPoint)point {
    NSSize offset=[self convertSizeToBacking:NSMakeSize(point.x-_bounds.origin.x,point.y-_bounds.origin.y)];
    return NSMakePoint(offset.width,offset.height);
}
- (NSPoint)convertPointFromBacking:(NSPoint)point {
    NSSize offset=[self convertSizeFromBacking:NSMakeSize(point.x,point.y)];
    return NSMakePoint(offset.width+_bounds.origin.x,offset.height+_bounds.origin.y);
}
- (NSRect)convertRectToBacking:(NSRect)rect { return (NSRect){[self convertPointToBacking:rect.origin],[self convertSizeToBacking:rect.size]}; }
- (NSRect)convertRectFromBacking:(NSRect)rect { return (NSRect){[self convertPointFromBacking:rect.origin],[self convertSizeFromBacking:rect.size]}; }
// Layer coordinates are logical points, independent of contentsScale. A view
// can be flipped while its backing layer uses an unflipped coordinate system.
// Use both bounds origins so scrolling and custom layer bounds round-trip.
- (NSPoint)convertPointToLayer:(NSPoint)point {
    if (!_layer) return point;
    NSRect target = _layer.bounds;
    CGFloat x = _bounds.size.width ? (point.x - _bounds.origin.x) / _bounds.size.width : 0;
    CGFloat y = _bounds.size.height ? (point.y - _bounds.origin.y) / _bounds.size.height : 0;
    if (self.isFlipped) y = 1 - y;
    return NSMakePoint(target.origin.x + x * target.size.width,
                       target.origin.y + y * target.size.height);
}
- (NSPoint)convertPointFromLayer:(NSPoint)point {
    if (!_layer) return point;
    NSRect source = _layer.bounds;
    CGFloat x = source.size.width ? (point.x - source.origin.x) / source.size.width : 0;
    CGFloat y = source.size.height ? (point.y - source.origin.y) / source.size.height : 0;
    if (self.isFlipped) y = 1 - y;
    return NSMakePoint(_bounds.origin.x + x * _bounds.size.width,
                       _bounds.origin.y + y * _bounds.size.height);
}
- (NSRect)convertRectToLayer:(NSRect)rect {
    NSPoint a = [self convertPointToLayer:rect.origin];
    NSPoint b = [self convertPointToLayer:NSMakePoint(NSMaxX(rect),NSMaxY(rect))];
    return NSMakeRect(smaller(a.x,b.x),smaller(a.y,b.y),fabs(b.x-a.x),fabs(b.y-a.y));
}
- (NSRect)convertRectFromLayer:(NSRect)rect {
    NSPoint a = [self convertPointFromLayer:rect.origin];
    NSPoint b = [self convertPointFromLayer:NSMakePoint(NSMaxX(rect),NSMaxY(rect))];
    return NSMakeRect(smaller(a.x,b.x),smaller(a.y,b.y),fabs(b.x-a.x),fabs(b.y-a.y));
}
- (NSSize)convertSizeToLayer:(NSSize)size {
    if (!_layer) return size;
    NSSize target = _layer.bounds.size;
    return NSMakeSize(_bounds.size.width ? size.width * target.width / _bounds.size.width : 0,
                      _bounds.size.height ? size.height * target.height / _bounds.size.height : 0);
}
- (NSSize)convertSizeFromLayer:(NSSize)size {
    if (!_layer) return size;
    NSSize source = _layer.bounds.size;
    return NSMakeSize(source.width ? size.width * _bounds.size.width / source.width : 0,
                      source.height ? size.height * _bounds.size.height / source.height : 0);
}
- (void)renewGState { self.needsDisplay=YES; }
- (void)setAlphaValue:(CGFloat)value {
    _alphaValue = value > 0 ? (value < 1 ? value : 1) : 0;
    self.needsDisplay = YES;
}
- (instancetype)animator { return (id)mineAnimator(self); }
@synthesize animations = _animations;
- (NSDictionary *)animations { return _animations ?: @{}; }
- (id)animationForKey:(NSString *)key {
    id animation=self.animations[key] ?: [self.class defaultAnimationForKey:key];
    return animation==NSNull.null ? nil : animation;
}
+ (id)defaultAnimationForKey:(NSString *)key {
    return [@[@"alphaValue",@"frame",@"frameOrigin",@"frameSize",@"bounds",@"boundsOrigin",@"boundsSize"] containsObject:key]
        ? [CABasicAnimation animationWithKeyPath:key] : nil;
}
- (BOOL)mouseDownCanMoveWindow { return !self.opaque; }
- (instancetype)init {
    return [self initWithFrame:NSZeroRect];
}
- (NSSize)sizeThatFits:(NSSize)limit {
    NSSize size = self.fittingSize;
    if (size.width <= 0) size.width = _frame.size.width;
    if (size.height <= 0) size.height = _frame.size.height;
    if (limit.width > 0 && size.width > limit.width) size.width = limit.width;
    if (limit.height > 0 && size.height > limit.height) size.height = limit.height;
    return size;
}
- (instancetype)initWithFrame:(NSRect)frame {
    if ((self = [super init])) {
        _alphaValue = 1;
        _frame = frame;
        _bounds = (NSRect){NSZeroPoint, frame.size};
        _dirty = _bounds;
        _autoresizes = YES;
        _postsFrameChanges = _postsBoundsChanges = YES;
        _children = [NSMutableArray new];
    }
    return self;
}
- (void)mineInvalidateCompositorRect:(NSRect)rect {
    if (NSIsEmptyRect(rect)) return;
    _dirty = NSUnionRect(_dirty, rect);
    [self.window mineInvalidateView:self rect:rect];
}
- (void)mineLayerNeedsDisplay { [self mineInvalidateCompositorRect:_bounds]; }
- (BOOL)wantsUpdateLayer { return NO; }
- (void)updateLayer {}
- (NSViewLayerContentsRedrawPolicy)layerContentsRedrawPolicy {
    return _explicitRedrawPolicy ? _redrawPolicy : (_automaticLayer ? NSViewLayerContentsRedrawDuringViewResize : NSViewLayerContentsRedrawNever);
}
- (void)setLayerContentsRedrawPolicy:(NSViewLayerContentsRedrawPolicy)policy {
    if (policy<NSViewLayerContentsRedrawNever || policy>NSViewLayerContentsRedrawCrossfade)
        mineRaise(NSInvalidArgumentException,@"Invalid layer contents redraw policy");
    _explicitRedrawPolicy=YES;
    _redrawPolicy=policy;
    if (_wantsLayer) [self setNeedsDisplay:YES];
}
- (NSViewLayerContentsPlacement)layerContentsPlacement { return _contentsPlacement; }
- (void)mineApplyLayerContentsPlacement {
    if (!_layer) return;
    NSViewLayerContentsPlacement placement=self.layerContentsPlacement;
    NSString *gravities[]={kCAGravityResize,kCAGravityResizeAspect,kCAGravityResizeAspectFill,kCAGravityCenter,
        kCAGravityTop,kCAGravityTopRight,kCAGravityRight,kCAGravityBottomRight,kCAGravityBottom,
        kCAGravityBottomLeft,kCAGravityLeft,kCAGravityTopLeft};
    if (placement>=NSViewLayerContentsPlacementScaleAxesIndependently &&
        placement<=NSViewLayerContentsPlacementTopLeft)
        _layer.contentsGravity=gravities[placement];
}
- (void)setLayerContentsPlacement:(NSViewLayerContentsPlacement)placement {
    if (placement<NSViewLayerContentsPlacementScaleAxesIndependently || placement>NSViewLayerContentsPlacementTopLeft)
        mineRaise(NSInvalidArgumentException,@"Invalid layer contents placement");
    _contentsPlacement=placement;
    _explicitContentsPlacement=YES;
    [self mineApplyLayerContentsPlacement];
    [self mineLayerNeedsDisplay];
}
- (void)mineApplyShadowToLayer {
    if (!_layer) return;
    if (_shadow) {
        _layer.shadowColor = _shadow.shadowColor.CGColor;
        _layer.shadowOffset = _shadow.shadowOffset;
        _layer.shadowRadius = _shadow.shadowBlurRadius;
        _layer.shadowOpacity = 1.0f;
    } else {
        _layer.shadowOpacity = 0.0f;
    }
}
- (NSShadow *)shadow { return _shadow; }
- (void)setShadow:(NSShadow *)shadow {
    if (_shadow == shadow) return;
    NSShadow *copy = [shadow copy];
    [_shadow release];
    _shadow = copy;
    [self mineApplyShadowToLayer];
    self.needsDisplay = YES;
}
- (BOOL)canDrawConcurrently { return _canDrawConcurrently; }
- (BOOL)isFirstResponder { return self.window.firstResponder == self; }
- (BOOL)lockFocusIfCanDraw {
    NSGraphicsContext *context = NSGraphicsContext.currentContext;
    NSView *drawingView = context.mineDrawingView;
    NSRect visible = self.visibleRect;
    if (NSIsEmptyRect(visible) || self.hiddenOrHasHiddenAncestor) return NO;
    if (drawingView != self && (!self.window || drawingView.window != self.window)) return NO;
    [NSGraphicsContext saveGraphicsState];
    [context mineSetView:self];
    NSRectClip(visible);
    return YES;
}
- (void)unlockFocus { [NSGraphicsContext restoreGraphicsState]; }
- (void)setCanDrawConcurrently:(BOOL)flag { _canDrawConcurrently = !!flag; }
- (BOOL)canDrawSubviewsIntoLayer { return _canDrawSubviewsIntoLayer; }
- (void)setCanDrawSubviewsIntoLayer:(BOOL)flag { _canDrawSubviewsIntoLayer = !!flag; }
- (BOOL)allowsVibrancy { return NO; }
- (BOOL)wantsDefaultClipping { return YES; }
- (BOOL)clipsToBounds { return !_allowsDrawingOutsideBounds; }
- (void)setClipsToBounds:(BOOL)clips {
    if (clips == self.clipsToBounds) return;
    _allowsDrawingOutsideBounds = !clips;
    self.window.viewsNeedDisplay = YES;
}
- (BOOL)preservesContentDuringLiveResize { return NO; }
- (void)prepareForReuse {}
- (NSArray *)contentFilters { return _contentFilters ?: @[]; }
- (void)setContentFilters:(NSArray *)filters {
    NSArray *copy = [filters copy]; [_contentFilters release]; _contentFilters = copy;
    if (_layer) _layer.filters = _contentFilters;
    self.needsDisplay = YES;
}
- (NSArray *)backgroundFilters { return _backgroundFilters ?: @[]; }
- (void)setBackgroundFilters:(NSArray *)filters {
    NSArray *copy = [filters copy]; [_backgroundFilters release]; _backgroundFilters = copy;
    if (_layer) _layer.backgroundFilters = _backgroundFilters;
    self.needsDisplay = YES;
}
- (id)compositingFilter { return _compositingFilter; }
- (void)setCompositingFilter:(id)filter {
    if (_compositingFilter == filter) return;
    [filter retain]; [_compositingFilter release]; _compositingFilter = filter;
    self.needsDisplay = YES;
}
- (CALayer *)makeBackingLayer { return [CALayer layer]; }
- (void)setLayer:(CALayer *)layer {
    if (_layer == layer) return;
    mineDetachOpenGLLayer(_layer);
    [_layer mineSetHost:nil];
    [layer retain];
    [_layer release];
    _layer = layer;
    _automaticLayer = NO;
    [_layer mineSetHost:self];
    if (_explicitContentsPlacement) [self mineApplyLayerContentsPlacement];
    if (_shadow) [self mineApplyShadowToLayer];
    if (_contentFilters.count) _layer.filters = _contentFilters;
    if (_backgroundFilters.count) _layer.backgroundFilters = _backgroundFilters;
    if (_wantsLayer && self.window.visible) mineAttachOpenGLLayer(_layer, self, nil);
    self.needsDisplay = YES;
}
- (void)setWantsLayer:(BOOL)wants {
    _wantsLayer = wants;
    if (wants && !_layer) {
        CALayer *layer = [self makeBackingLayer];
        NSWindow *window = self.window;
        if (window) layer.contentsScale = window.backingScaleFactor;
        self.layer = layer;
        _automaticLayer = YES;
        _layer.frame = _bounds;
        if (!_explicitContentsPlacement &&
            self.layerContentsPlacement!=NSViewLayerContentsPlacementScaleAxesIndependently)
            [self mineApplyLayerContentsPlacement];
        if (self.layerContentsRedrawPolicy!=NSViewLayerContentsRedrawNever) [_layer setNeedsDisplay];
    } else if (!wants) {
        if (_automaticLayer) self.layer = nil;
        else mineDetachOpenGLLayer(_layer);
    }
    if (wants && self.window.visible) mineAttachOpenGLLayer(_layer, self, nil);
    self.needsDisplay = YES;
}
- (NSRect)frame {
    return _frame;
}
- (NSEdgeInsets)alignmentRectInsets { return NSEdgeInsetsZero; }
- (NSRect)alignmentRectForFrame:(NSRect)frame {
    NSEdgeInsets insets=self.alignmentRectInsets;
    frame.origin.x+=insets.left;
    frame.origin.y+=self.superview.isFlipped ? insets.top : insets.bottom;
    frame.size.width-=insets.left+insets.right;
    frame.size.height-=insets.top+insets.bottom;
    return frame;
}
- (NSRect)frameForAlignmentRect:(NSRect)rect {
    NSEdgeInsets insets=self.alignmentRectInsets;
    rect.origin.x-=insets.left;
    rect.origin.y-=self.superview.isFlipped ? insets.top : insets.bottom;
    rect.size.width+=insets.left+insets.right;
    rect.size.height+=insets.top+insets.bottom;
    return rect;
}
- (CGFloat)firstBaselineOffsetFromTop { return 0; }
- (CGFloat)lastBaselineOffsetFromBottom { return 0; }
- (NSRect)bounds {
    return _bounds;
}
- (BOOL)postsFrameChangedNotifications { return _postsFrameChanges; }
- (BOOL)postsBoundsChangedNotifications { return _postsBoundsChanges; }
- (void)minePostFrameChange {
    _pendingFrameChange = YES;
    if (_postsFrameChanges) {
        _pendingFrameChange = NO;
        [NSNotificationCenter.defaultCenter postNotificationName:NSViewFrameDidChangeNotification object:self];
    }
}
- (void)minePostBoundsChange {
    _pendingBoundsChange = YES;
    if (_postsBoundsChanges) {
        _pendingBoundsChange = NO;
        [NSNotificationCenter.defaultCenter postNotificationName:NSViewBoundsDidChangeNotification object:self];
    }
}
- (void)setPostsFrameChangedNotifications:(BOOL)value {
    _postsFrameChanges = !!value;
    if (_postsFrameChanges && _pendingFrameChange) [self minePostFrameChange];
}
- (void)setPostsBoundsChangedNotifications:(BOOL)value {
    _postsBoundsChanges = !!value;
    if (_postsBoundsChanges && _pendingBoundsChange) [self minePostBoundsChange];
}
- (void)minePostGlobalFrameChange {
    if (!self.window) return;
    [NSNotificationCenter.defaultCenter postNotificationName:NSViewGlobalFrameDidChangeNotification object:self];
    for (NSView *child in self.subviews) [child minePostGlobalFrameChange];
}
- (void)mineFrameDidChange {
    [self minePostFrameChange];
    [self minePostGlobalFrameChange];
}
- (void)mineApplyFrame:(NSRect)frame {
    if (NSEqualRects(_frame, frame))
        return;
    // The whole-frame setter already supplies automatic KVO. A direct
    // component setter still changes the observable frame property.
    BOOL notify = !_frameChangeDepth && [[self class] automaticallyNotifiesObserversForKey:@"frame"];
    if (notify) [self willChangeValueForKey:@"frame"];
    _cursorRectsValid = NO;
    NSRect previous = _frame;
    NSSize oldBounds = _bounds.size;
    invalidateViewGeometry();
    _frame = frame;
    _bounds.size.width = previous.size.width
                             ? _bounds.size.width * frame.size.width / previous.size.width
                             : frame.size.width;
    _bounds.size.height = previous.size.height
                              ? _bounds.size.height * frame.size.height / previous.size.height
                              : frame.size.height;
    // A bounds scale changes the coordinate system. Native spring/strut
    // resizing applies to an unscaled parent's frame-size change; restoring
    // a 1:1 bounds size makes subsequent frame resizing participate again.
    if (_autoresizes && NSEqualSizes(oldBounds, previous.size) &&
        !NSEqualSizes(oldBounds, _bounds.size))
        [self resizeSubviewsWithOldSize:oldBounds];
    if (_automaticLayer) _layer.frame = _bounds;
    if (_wantsLayer && self.window.visible) mineAttachOpenGLLayer(_layer, self, nil);
    [_parent setNeedsDisplayInRect:NSUnionRect(previous, frame)];
    if (_wantsLayer && !NSEqualSizes(oldBounds,_bounds.size) &&
            self.layerContentsRedrawPolicy>=NSViewLayerContentsRedrawDuringViewResize)
        [_layer setNeedsDisplay];
    [self mineLayerNeedsDisplay];
    self.needsLayout = YES;
    if(_controller && [_controller respondsToSelector:@selector(mineViewMetricsDidChange:)])
        [_controller mineViewMetricsDidChange:self];
    [self mineTrackingGeometryDidChange];
    if (!_frameChangeDepth) [self mineFrameDidChange];
    if (notify) [self didChangeValueForKey:@"frame"];
}
- (void)setFrame:(NSRect)frame {
    // AppKit dispatches both setters so subclasses can react to size changes.
    NSRect previous = _frame;
    ++_frameChangeDepth;
    @try {
        [self setFrameOrigin:frame.origin];
        [self setFrameSize:frame.size];
    } @finally {
        --_frameChangeDepth;
    }
    if (!_frameChangeDepth && !NSEqualRects(previous, _frame)) [self mineFrameDidChange];
}
- (void)setFrameOrigin:(NSPoint)p {
    [self mineApplyFrame:(NSRect){p, _frame.size}];
}
- (void)setFrameSize:(NSSize)s {
    [self mineApplyFrame:(NSRect){_frame.origin, s}];
}
- (void)setBounds:(NSRect)bounds {
    if (NSEqualRects(_bounds, bounds)) return;
    _cursorRectsValid = NO;
    invalidateViewGeometry();
    NSSize oldSize=_bounds.size;
    _bounds = bounds;
    if (_automaticLayer) _layer.frame = bounds;
    if (_wantsLayer && self.window.visible) mineAttachOpenGLLayer(_layer, self, nil);
    if (_wantsLayer && !NSEqualSizes(oldSize,bounds.size) &&
            self.layerContentsRedrawPolicy>=NSViewLayerContentsRedrawDuringViewResize)
        [_layer setNeedsDisplay];
    [self mineLayerNeedsDisplay];
    [self mineTrackingGeometryDidChange];
    [self minePostBoundsChange];
    for (NSView *child in self.subviews) [child minePostGlobalFrameChange];
}
- (void)setBoundsOrigin:(NSPoint)p {
    [self setBounds:(NSRect){p, _bounds.size}];
}
- (void)setBoundsSize:(NSSize)s {
    [self setBounds:(NSRect){_bounds.origin, s}];
}
- (void)translateOriginToPoint:(NSPoint)p {
    [self setBoundsOrigin:NSMakePoint(_bounds.origin.x - p.x, _bounds.origin.y - p.y)];
}
- (void)resetCursorRects {}
- (void)discardCursorRects {
    [_cursorRects removeAllObjects];
    _cursorRectsValid = NO;
}
- (void)addCursorRect:(NSRect)rect cursor:(NSCursor *)cursor {
    if (!_cursorRects) _cursorRects = [NSMutableArray new];
    [_cursorRects addObject:@[[NSValue valueWithRect:rect], cursor]];
    _cursorRectsValid = YES;
}
- (NSCursor *)mineCursorAtWindowPoint:(NSPoint)p {
    if (!_cursorRectsValid) {
        [_cursorRects removeAllObjects];
        _cursorRectsValid = YES;
        [self resetCursorRects];
    }
    NSPoint local = [self convertPoint:p fromView:nil];
    for (NSUInteger i = _cursorRects.count; i > 0; --i) {
        NSArray *entry = _cursorRects[i - 1];
        if ([self mouse:local inRect:[entry[0] rectValue]]) return entry[1];
    }
    return [self.superview mineCursorAtWindowPoint:p];
}
- (BOOL)isOpaque {
    return NO;
}
- (BOOL)isFlipped {
    return NO;
}
- (BOOL)isHidden {
    return _hidden;
}
- (BOOL)isHiddenOrHasHiddenAncestor {
    return _hidden || _parent.isHiddenOrHasHiddenAncestor;
}
- (void)setHidden:(BOOL)hidden {
    if (hidden != _hidden) {
        invalidateViewGeometry();
        _hidden = hidden;
        _parent.needsLayout = YES;
        [_parent setNeedsDisplayInRect:_frame];
        [self setNeedsDisplay:YES];
    }
}
- (BOOL)autoresizesSubviews {
    return _autoresizes;
}
- (void)setAutoresizesSubviews:(BOOL)value {
    _autoresizes = value;
}
- (NSAutoresizingMaskOptions)autoresizingMask {
    return _mask;
}
- (void)setAutoresizingMask:(NSAutoresizingMaskOptions)value {
    _mask = value;
}
- (void)resizeWithOldSuperviewSize:(NSSize)old {
    if (!_parent)
        return;
    [self setFrame:mineAutoresizingFrame(_frame,_parent.bounds,old,_mask)];
}
- (void)resizeSubviewsWithOldSize:(NSSize)old {
    for (NSView *child in self.subviews)
        [child resizeWithOldSuperviewSize:old];
}
- (NSView *)superview {
    return _parent;
}
- (NSWindow *)window {
    return _parent ? _parent.window : _rootWindow;
}
- (NSArray *)subviews {
    if (!_subviewSnapshot) _subviewSnapshot = [_children copy];
    // A caller can mutate the hierarchy while enumerating this array. Keep its
    // snapshot alive independently of the next invalidation until pool drain.
    return [[_subviewSnapshot retain] autorelease];
}
- (void)mineInvalidateSubviewSnapshot {
    NSArray *old = _subviewSnapshot;
    _subviewSnapshot = nil;
    [old release];
}
- (void)viewWillMoveToSuperview:(NSView *)parent {
}
- (void)viewDidMoveToSuperview {
}
- (void)viewWillStartLiveResize {
}
- (void)viewDidEndLiveResize {
}
- (void)mineLiveResizeChanged:(BOOL)resizing {
    if (resizing) [self viewWillStartLiveResize];
    else [self viewDidEndLiveResize];
    for (NSView *child in self.subviews) [child mineLiveResizeChanged:resizing];
}
- (void)viewWillMoveToWindow:(NSWindow *)window {
}
- (void)viewDidMoveToWindow {
}
- (void)viewDidChangeBackingProperties {
}
- (void)mineUpdateOwnBackingProperties:(BOOL)colorChanged {
    NSWindow *window = self.window;
    if (!window) return;
    CGFloat scale = window.backingScaleFactor;
    CGFloat previous = _lastBackingScale ?: 1;
    if (!colorChanged && scale == previous) return;
    _lastBackingScale = scale;
    if (scale != previous) mineUpdateLayerScale(_layer, window, scale, _automaticLayer);
    [self viewDidChangeBackingProperties];
    if (_wantsLayer) [_layer setNeedsDisplay];
}
- (void)mineBackingPropertiesChanged:(BOOL)colorChanged {
    [self mineUpdateOwnBackingProperties:colorChanged];
    if (_children.count)
        for (NSView *child in self.subviews)
            [child mineBackingPropertiesChanged:colorChanged];
}
- (void)didAddSubview:(NSView *)child {
}
- (void)willRemoveSubview:(NSView *)child {
}
- (void)mineWillMoveToWindow:(NSWindow *)to {
    _appearanceTransition = self.window.visible != to.visible;
    if (_appearanceTransition) {
        if (to.visible)
            [_controller viewWillAppear];
        else
            [_controller viewWillDisappear];
    }
    [self viewWillMoveToWindow:to];
    for (NSView *v in self.subviews)
        [v mineWillMoveToWindow:to];
}
- (void)mineDidMoveToWindow {
    _cursorRectsValid = NO;
    if (!self.window) mineDetachOpenGLLayer(_layer);
    else if (_wantsLayer && self.window.visible) mineAttachOpenGLLayer(_layer, self, nil);
    [self mineTrackingAreasDidMoveToWindow];
    [self viewDidMoveToWindow];
    [self mineUpdateOwnBackingProperties:NO];
    if (_appearanceTransition) {
        _appearanceTransition = NO;
        if (self.window.visible)
            [_controller viewDidAppear];
        else
            [_controller viewDidDisappear];
    }
    for (NSView *v in self.subviews)
        [v mineDidMoveToWindow];
}
- (void)mineSetRootWindow:(NSWindow *)window {
    if (window == _rootWindow)
        return;
    [self mineWillMoveToWindow:window];
    _rootWindow = window;
    self.nextResponder = window;
    [self mineDidMoveToWindow];
    [self setNeedsDisplay:YES];
}
- (NSViewController *)mineOwnerController {
    return _controller;
}
- (void)mineSetOwnerController:(NSViewController *)controller {
    if (controller == _controller)
        return;
    _controller.nextResponder = nil;
    _controller = controller;
    controller.nextResponder = [super nextResponder];
}
- (NSResponder *)nextResponder {
    return _controller ?: [super nextResponder];
}
- (void)setNextResponder:(NSResponder *)next {
    if (next == _controller && next)
        return;
    _controller.nextResponder = next;
    [super setNextResponder:next];
}
- (void)mineVisibility:(BOOL)visible will:(BOOL)will {
    if (visible) {
        if (will)
            [_controller viewWillAppear];
        else
            [_controller viewDidAppear];
    } else {
        if (will)
            [_controller viewWillDisappear];
        else
            [_controller viewDidDisappear];
    }
    for (NSView *child in self.subviews)
        [child mineVisibility:visible will:will];
}
- (BOOL)_isAncestorOfViewIdenticalTo:(NSView *)view {
    return [view isDescendantOf:self];
}
- (BOOL)isDescendantOf:(NSView *)view {
    for (NSView *node = self; node; node = node.superview)
        if (node == view)
            return YES;
    return NO;
}
- (NSView *)ancestorSharedWithView:(NSView *)other {
    for (NSView *node = self; node; node = node.superview)
        if ([other isDescendantOf:node])
            return node;
    return nil;
}
- (void)mineValidateChild:(NSView *)view {
    if (!view || [self isDescendantOf:view])
        mineRaise(NSInvalidArgumentException, @"Invalid view hierarchy");
}
- (void)minePrepareToLeaveSuperview:(NSView *)parent window:(NSWindow *)window {
    [window mineInvalidateKeyViewLoop];
    for (NSView *ancestor = parent; ancestor; ancestor = ancestor.superview) {
        for (NSLayoutConstraint *constraint in ancestor.constraints) {
            id first = constraint.firstItem, second = constraint.secondItem;
            if ([first isKindOfClass:NSLayoutGuide.class]) first = [(NSLayoutGuide *)first owningView];
            if ([second isKindOfClass:NSLayoutGuide.class]) second = [(NSLayoutGuide *)second owningView];
            if ([(NSView *)first isDescendantOf:self] || [(NSView *)second isDescendantOf:self])
                [ancestor removeConstraint:constraint];
        }
    }
    if ([window.firstResponder isKindOfClass:[NSView class]] &&
        [(NSView *)window.firstResponder isDescendantOf:self])
        [window makeFirstResponder:nil];
    [parent willRemoveSubview:self];
}
- (void)addSubview:(NSView *)view {
    [self addSubview:view positioned:NSWindowAbove relativeTo:nil];
}
- (void)addSubview:(NSView *)view
        positioned:(NSWindowOrderingMode)place
        relativeTo:(NSView *)other {
    if (!view) return;
    [self mineValidateChild:view];
    if (view == other)
        return;
    [view retain];
    NSView *previousParent = nil;
    @try {
        if (view->_parent == self) {
            NSUInteger index = indexOfView(_children, view);
            [_children removeObjectAtIndex:index];
            [self mineInvalidateSubviewSnapshot];
        } else {
            NSWindow *oldWindow = view.window;
            if (oldWindow.contentView == view)
                [oldWindow setContentView:nil];
            NSWindow *window = self.window;
            if (view->_parent && window && view.window == window) {
                // AppKit keeps the window and its backing metrics available
                // during a move between two parents in that window.
                previousParent = [view->_parent retain];
                [view minePrepareToLeaveSuperview:previousParent window:window];
            } else if (view->_parent) {
                [view removeFromSuperview];
            }
            [view viewWillMoveToSuperview:self];
            if (previousParent) {
                NSUInteger index = indexOfView(previousParent->_children, view);
                if (index != NSNotFound) {
                    [previousParent->_children removeObjectAtIndex:index];
                    [previousParent mineInvalidateSubviewSnapshot];
                }
                [previousParent setNeedsDisplayInRect:view.frame];
            } else if (self.window) {
                [view mineWillMoveToWindow:self.window];
            }
        }
        NSUInteger at = other ? indexOfView(_children, other) : NSNotFound;
        if (at == NSNotFound)
            at = (place == NSWindowBelow) ? 0 : _children.count;
        else if (place != NSWindowBelow)
            at++;
        [_children insertObject:view atIndex:at];
        [self mineInvalidateSubviewSnapshot];
        [self.window mineInvalidateKeyViewLoop];
        if (view->_parent != self) {
            invalidateViewGeometry();
            view->_parent = self;
            NSWindow *window = self.window;
            view.nextResponder = window.contentView == view ? window : self;
            [view viewDidMoveToSuperview];
            if (previousParent && self.window)
                [view mineWillMoveToWindow:self.window];
            if (self.window)
                [view mineDidMoveToWindow];
            [self didAddSubview:view];
        }
        [self setNeedsDisplay:YES];
        self.needsLayout = YES;
    } @finally {
        [previousParent release];
        [view release];
    }
}
- (void)replaceSubview:(NSView *)oldView with:(NSView *)newView {
    if (oldView == newView)
        return;
    if (oldView.superview != self || !oldView)
        mineRaise(NSInvalidArgumentException, @"Expected a direct subview");
    if (newView)
        [self addSubview:newView positioned:NSWindowBelow relativeTo:oldView];
    [oldView removeFromSuperview];
}
- (void)setSubviews:(NSArray *)views {
    NSArray *order = [[views copy] autorelease];
    for (NSUInteger i = 0; i < order.count; i++) {
        NSView *child = order[i];
        [self mineValidateChild:child];
        for (NSUInteger j = 0; j < i; j++)
            if (order[j] == child)
                mineRaise(NSInvalidArgumentException, @"Duplicate subview");
    }
    for (NSView *old in self.subviews)
        if (indexOfView(order, old) == NSNotFound)
            [old removeFromSuperview];
    for (NSView *child in order)
        [self addSubview:child];
}
- (void)sortSubviewsUsingFunction:(NSComparisonResult (*)(NSView *, NSView *, void *))compare
                         context:(void *)context {
    NSArray *ordered = [self.subviews sortedArrayUsingFunction:(NSInteger (*)(id,id,void *))compare
                                                      context:context];
    // Sorting only changes z order. Calling -setSubviews: or -addSubview: here
    // re-enters subclasses that sort after adding a child, and can recurse
    // until the stack overflows. Keep all existing parent links and hooks.
    [_children setArray:ordered];
    [self mineInvalidateSubviewSnapshot];
    [self.window mineInvalidateKeyViewLoop];
    self.needsDisplay=YES;
    self.needsLayout=YES;
}
- (void)mineRemoveRedrawing:(BOOL)redraw {
    if (!_parent)
        return;
    NSWindow *oldWindow = self.window;
    if (oldWindow.contentView == self) {
        [oldWindow setContentView:nil];
        return;
    }
    [self retain];
    NSView *parent = _parent;
    @try {
        [self minePrepareToLeaveSuperview:parent window:oldWindow];
        [self viewWillMoveToSuperview:nil];
        if (oldWindow)
            [self mineWillMoveToWindow:nil];
        NSUInteger at = indexOfView(parent->_children, self);
        if (at != NSNotFound) {
            [parent->_children removeObjectAtIndex:at];
            [parent mineInvalidateSubviewSnapshot];
        }
        invalidateViewGeometry();
        _parent = nil;
        self.nextResponder = nil;
        [self viewDidMoveToSuperview];
        if (oldWindow)
            [self mineDidMoveToWindow];
        if (redraw)
            [parent setNeedsDisplayInRect:_frame];
    } @finally {
        [self release];
    }
}
- (void)removeFromSuperview {
    [self mineRemoveRedrawing:YES];
}
- (void)removeFromSuperviewWithoutNeedingDisplay {
    [self mineRemoveRedrawing:NO];
}
- (NSInteger)tag {
    return -1;
}
- (NSView *)viewWithTag:(NSInteger)tag {
    if (self.tag == tag)
        return self;
    for (NSView *child in _children) {
        NSView *view = [child viewWithTag:tag];
        if (view)
            return view;
    }
    return nil;
}
static NSPoint toParent(NSView *v, NSPoint p) {
    NSRect f = v.frame, b = v.bounds;
    // An empty bounds axis supplies no scale. Its coordinate transform still
    // carries the translation and flipping of the containing view.
    double x = p.x - b.origin.x, y = p.y - b.origin.y;
    if (b.size.width) x *= f.size.width / b.size.width;
    if (b.size.height) y *= f.size.height / b.size.height;
    if (v.isFlipped != v.superview.isFlipped)
        y = f.size.height - y;
    return NSMakePoint(f.origin.x + x, f.origin.y + y);
}
static NSPoint fromParent(NSView *v, NSPoint p) {
    NSRect f = v.frame, b = v.bounds;
    double x = p.x - f.origin.x, y = p.y - f.origin.y;
    if (v.isFlipped != v.superview.isFlipped)
        y = f.size.height - y;
    if (b.size.width) x = f.size.width ? x * b.size.width / f.size.width : 0;
    if (b.size.height) y = f.size.height ? y * b.size.height / f.size.height : 0;
    return NSMakePoint(b.origin.x + x, b.origin.y + y);
}
static NSPoint fromBase(NSView *view, NSPoint p) {
    return view ? fromParent(view, fromBase(view.superview, p)) : p;
}
static NSPoint convertPoint(NSPoint p, NSView *from, NSView *to) {
    if (from == to)
        return p;
    // Visible-rect clipping crosses one parent at each level. Going up to
    // the window and back at every level needlessly reapplies the ancestors.
    if (from && from.superview == to)
        return toParent(from, p);
    if (to && to.superview == from)
        return fromParent(to, p);
    for (NSView *v = from; v; v = v.superview)
        p = toParent(v, p);
    return fromBase(to, p);
}
static NSRect convertRect(NSRect r, NSView *from, NSView *to) {
    NSPoint a = convertPoint(r.origin, from, to),
            b = convertPoint(NSMakePoint(NSMaxX(r), NSMaxY(r)), from, to);
    return NSMakeRect(smaller(a.x, b.x), smaller(a.y, b.y), fabs(b.x - a.x), fabs(b.y - a.y));
}
- (NSPoint)convertPoint:(NSPoint)p fromView:(NSView *)view {
    return convertPoint(p, view, self);
}
- (NSPoint)convertPoint:(NSPoint)p toView:(NSView *)view {
    return convertPoint(p, self, view);
}
- (NSRect)convertRect:(NSRect)r fromView:(NSView *)view {
    return convertRect(r, view, self);
}
- (NSRect)convertRect:(NSRect)r toView:(NSView *)view {
    return convertRect(r, self, view);
}
- (NSSize)convertSize:(NSSize)s fromView:(NSView *)view {
    return convertRect((NSRect){NSZeroPoint, s}, view, self).size;
}
- (NSSize)convertSize:(NSSize)s toView:(NSView *)view {
    return convertRect((NSRect){NSZeroPoint, s}, self, view).size;
}
- (NSRect)mineDrawingClip {
    if (self.isHiddenOrHasHiddenAncestor)
        return NSZeroRect;
    if (!_parent) return _bounds;
    NSRect parentClip = [self convertRect:[_parent mineDrawingClip] fromView:_parent];
    return self.clipsToBounds ? NSIntersectionRect(_bounds, parentClip) : parentClip;
}
- (NSRect)visibleRect {
    NSRect clip = [self mineDrawingClip];
    return self.clipsToBounds ? clip : NSIntersectionRect(_bounds, clip);
}
- (BOOL)mouse:(NSPoint)p inRect:(NSRect)r {
    return NSMouseInRect(p, r, self.isFlipped);
}
- (NSView *)hitTest:(NSPoint)parentPoint {
    if (self.isHiddenOrHasHiddenAncestor)
        return nil;
    NSPoint local = fromParent(self, parentPoint);
    if (![self mouse:local inRect:_bounds])
        return nil;
    for (NSUInteger i = _children.count; i; i--) {
        NSView *hit = [_children[i - 1] hitTest:local];
        if (hit)
            return hit;
    }
    return self;
}
- (BOOL)needsDisplay {
    return !NSIsEmptyRect(_dirty);
}
- (void)setNeedsDisplay:(BOOL)dirty {
    if (dirty)
        [self setNeedsDisplayInRect:_bounds];
    else
        _dirty = NSZeroRect;
}
- (void)setNeedsDisplayInRect:(NSRect)rect {
    rect = NSIntersectionRect(rect, self.clipsToBounds ? _bounds : [self mineDrawingClip]);
    if (!NSIsEmptyRect(rect)) {
        if (_wantsLayer && self.layerContentsRedrawPolicy!=NSViewLayerContentsRedrawNever && !_layer.needsDisplay)
            [_layer setNeedsDisplayInRect:rect];
        [self mineInvalidateCompositorRect:rect];
    }
}
- (void)drawRect:(NSRect)dirtyRect {
}
- (void)getRectsBeingDrawn:(const NSRect **)rects count:(NSInteger *)count {
    if (rects) *rects = _drawingRect;
    if (count) *count = _drawingRect ? 1 : 0;
}
- (BOOL)performKeyEquivalent:(NSEvent *)event {
    if (self.isHiddenOrHasHiddenAncestor)
        return NO;
    if(self==self.window.contentView) {
        NSResponder *tracking=self.window.firstResponder;
        if([tracking respondsToSelector:@selector(mineHandleTrackingKeyEquivalent:)] &&
           [tracking mineHandleTrackingKeyEquivalent:event])return YES;
    }
    for (NSView *child in self.subviews)
        if ([child performKeyEquivalent:event])
            return YES;
    return NO;
}
- (void)display {
    [self setNeedsDisplay:YES];
    [self.window display];
}
- (void)displayIfNeeded {
    if (self.needsDisplay)
        [self.window displayIfNeeded];
}
- (NSBitmapImageRep *)bitmapImageRepForCachingDisplayInRect:(NSRect)rect {
    if (NSIsEmptyRect(rect)) return nil;
    NSRect windowRect = [self convertRect:rect toView:nil];
    CGFloat scale = self.window ? self.window.backingScaleFactor : 1;
    CGFloat width = ceil(NSWidth(windowRect) * scale), height = ceil(NSHeight(windowRect) * scale);
    if (!(width > 0 && width <= INT_MAX && height > 0 && height <= INT_MAX)) return nil;
    NSBitmapImageRep *bitmap = [[[NSBitmapImageRep alloc] initWithBitmapDataPlanes:NULL
        pixelsWide:(NSInteger)width pixelsHigh:(NSInteger)height bitsPerSample:8 samplesPerPixel:4
        hasAlpha:YES isPlanar:NO colorSpaceName:NSDeviceRGBColorSpace bytesPerRow:0 bitsPerPixel:0] autorelease];
    bitmap.size = windowRect.size;
    return bitmap;
}
- (void)cacheDisplayInRect:(NSRect)rect toBitmapImageRep:(NSBitmapImageRep *)bitmap {
    if (NSIsEmptyRect(rect)) return;
    NSGraphicsContext *context = [NSGraphicsContext graphicsContextWithBitmapImageRep:bitmap];
    if (!context) return;
    NSRect windowRect = [self convertRect:rect toView:nil];
    [context mineSetWindowOffset:NSMakePoint(-NSMinX(windowRect), -NSMinY(windowRect))];
    NSGraphicsContext *previous = [NSGraphicsContext.currentContext retain];
    @try {
        [NSGraphicsContext setCurrentContext:context];
        [self mineDrawTreeInContext:context windowDamage:&windowRect];
        [context flushGraphics];
    } @finally {
        [NSGraphicsContext setCurrentContext:previous];
        [previous release];
    }
}
- (void)mineDrawTreeInContext:(NSGraphicsContext *)context {
    [self mineDrawTreeInContext:context windowDamage:NULL];
}
- (void)mineDrawTreeInContext:(NSGraphicsContext *)context windowDamage:(const NSRect *)damage {

    NSRect visible = [self mineDrawingClip];
    if (NSIsEmptyRect(visible) || _alphaValue == 0) {
        mineDetachOpenGLLayer(_layer);
        return;
    }
    // Preserve the ancestor clip for filters and native GL children. The root
    // GPU attachment clips their final writes to the invalidated backing pixels.
    if (damage && !NSIntersectsRect(*damage, [self convertRect:visible toView:nil])) return;
    if (_alphaValue < 1) {
        MineCanvas canvas = [context mineCanvas];
        if(canvas.gpu) {
            if(mine_ui_gpu_group_begin(canvas.gpu)){[context mineRequireCPU:@"GPU group begin failed"];return;}
            @try { [self mineDrawContents:visible inContext:context windowDamage:damage]; }
            @finally { if(mine_ui_gpu_group_end(canvas.gpu,_alphaValue))[context mineRequireCPU:@"GPU group composite failed"]; }
            return;
        }
        NSRect region = NSIntersectionRect([context mineWindowRectToDevice:[self convertRect:visible toView:nil]],
                                           NSMakeRect(0, 0, canvas.width, canvas.height));
        if (NSIsEmptyRect(region)) return;
        NSUInteger left = floor(NSMinX(region)), top = canvas.height - ceil(NSMaxY(region));
        NSUInteger width = ceil(NSMaxX(region)) - left;
        NSUInteger height = canvas.height - floor(NSMinY(region)) - top;
        uint32_t *before = mineAlloc(width * height, sizeof(*before));
        @try {
            for (NSUInteger y = 0; y < height; ++y)
                memcpy(before + y * width, canvas.pixels + (top + y) * canvas.width + left,
                       width * sizeof(*before));
            [self mineDrawContents:visible inContext:context windowDamage:damage];
            unsigned weight = (unsigned)(_alphaValue * 256 + .5);
            for (NSUInteger y = 0; y < height; ++y) {
                uint32_t *row = canvas.pixels + (top + y) * canvas.width + left;
                for (NSUInteger x = 0; x < width; ++x)
                    row[x] = mineMixPixels(before[y * width + x], row[x], weight);
            }
        } @finally {
            free(before);
        }
    } else {
        [self mineDrawContents:visible inContext:context windowDamage:damage];
    }
}
- (void)mineDidCopyTranslucentPixels {
    if (!_drawingRect || _needsSeparateDrawingSurface || !_parent || self.isOpaque) return;
    for (NSView *view=self; view; view=view.superview) {
        if (view.wantsLayer) {
            // A copy replaces pixels in this backing layer. The parent is
            // composited underneath it, including where the copy is transparent.
            _needsSeparateDrawingSurface = YES;
            [self setNeedsDisplay:YES];
            break;
        }
    }
}
- (void)mineDrawRect:(NSRect)rect inContext:(NSGraphicsContext *)context {
    const NSRect *previous = _drawingRect;
    _drawingRect = &rect;
    @try {
        if (_needsSeparateDrawingSurface && context.isDrawingToScreen) {
            struct mine_ui_gpu_effect group = {.kind=MINE_UI_EFFECT_GROUP, .color=0xff000000};
            [context mineDrawEffect:group inRect:rect content:^{ [self drawRect:rect]; } mask:nil];
        } else {
            [self drawRect:rect];
        }
    } @finally { _drawingRect = previous; }
}
- (void)mineDrawContents:(NSRect)visible inContext:(NSGraphicsContext *)context windowDamage:(const NSRect *)damage {
    if (context.isDrawingToScreen) _dirty = NSZeroRect;
    [context saveGraphicsState];
    @try {
        [context mineSetView:self];
        NSRectClip(visible);
        NSRect drawingRect = self.clipsToBounds ? visible : NSIntersectionRect(visible, _bounds);
        BOOL drawControlOverLayer = NO;
        BOOL drawInBackingLayer = NO;
        if (!mineDrawOpenGLView(self,drawingRect)) {
            if (_wantsLayer && self.wantsUpdateLayer) {
                if (_layer.needsDisplay) [self updateLayer];
                if ([self isKindOfClass:NSControl.class] && !_layer.contents)
                    drawControlOverLayer = YES;
            } else if (!_wantsLayer || self.layerContentsRedrawPolicy!=NSViewLayerContentsRedrawNever) {
                // A layer-backed control's cell is drawn between its background and its sublayers.
                drawInBackingLayer = _wantsLayer && [self isKindOfClass:NSControl.class] &&
                    !_layer.contents && !_layer.shouldRasterize &&
                    ![_layer isKindOfClass:CATransformLayer.class] && !mineCALayerHasMonochromeFilter(_layer);
                if (!drawInBackingLayer) [self mineDrawRect:drawingRect inContext:context];
            }
        }
        mineCompositeOpenGLView(self);
        if (_wantsLayer) {
            mineAttachOpenGLLayer(_layer, self, context);
            if(context.mineCanvas.gpu)[_layer mineDisplayTreeForGPU:^BOOL(CALayer *candidate){return mineLayerNativeDrawing(candidate);}];
            else [_layer mineDisplayTree];
            NSPoint origin = NSMakePoint(-_layer.frame.origin.x,-_layer.frame.origin.y);
            if (drawInBackingLayer)
                mineComposeLayerContent(_layer,origin,1,NO,^{ [self mineDrawRect:drawingRect inContext:context]; });
            else mineComposeLayer(_layer,origin,1);
        }
        if (drawControlOverLayer) {
            [self mineDrawRect:drawingRect inContext:context];
        }
    } @finally {
        [context restoreGraphicsState];
    }
    for (NSView *v in self.subviews)
        [v mineDrawTreeInContext:context windowDamage:damage];
}
- (void)dealloc {
    [self mineTrackingAreasWillDeallocate];
    mineDetachOpenGLLayer(_layer);
    invalidateViewGeometry();
    for (NSView *child in _children) {
        child->_parent = nil;
        child.nextResponder = nil;
    }
    [_layer mineSetHost:nil];
    [_layer release];
    [_cursorRects release];
    [_animations release];
    [_draggedTypes release];
    [_toolTips release];
    [_subviewSnapshot release];
    [_children release];
    [_toolTip release];
    [_shadow release];
    [_contentFilters release];
    [_backgroundFilters release];
    [_compositingFilter release];
    [super dealloc];
}
@end
