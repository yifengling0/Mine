/* SPDX-License-Identifier: MIT -- authorized portal updates delivered on the caller's run loop or queue. */
#import <CoreGraphics/CGDisplayStream.h>
#import <CoreVideo/CoreVideo.h>
#import <IOSurface/IOSurface.h>
#import <Foundation/Foundation.h>
#import <Foundation/NSMapTable.h>
#include <dispatch/dispatch.h>
#include <mine/screen_capture_abi.h>
#include <mine/display_abi.h>
#include <mine/decode_abi.h>
#include <Block.h>
#include <dlfcn.h>
#include <math.h>
#include <string.h>

@interface MineDisplayUpdate : NSObject {
@public CGRect dirty;
    size_t dropped;
    uint64_t timestamp;
    IOSurfaceRef surface;
}
@end
@implementation MineDisplayUpdate
- (void)dealloc { if(surface)CFRelease(surface);[super dealloc]; }
@end

@interface MineDisplayStream : NSObject {
@public mine_screen_request request;
    CGRect target;
    size_t width,height,depth,dropped;
    CFRunLoopSourceRef source;
    dispatch_queue_t queue;
    NSMutableArray *pending;
    NSMapTable *loops;
    CGDisplayStreamFrameAvailableHandler handler;
    void *native;
    BOOL started,stopping,scheduled;
}
- (void)deliver;
- (void)capture;
@end

static void schedule(void *context,CFRunLoopRef loop,CFStringRef mode) {
    MineDisplayStream *s=context;
    @synchronized(s) {
        NSUInteger count=[[s->loops objectForKey:(id)loop] unsignedIntegerValue];
        [s->loops setObject:@(count+1) forKey:(id)loop];
    }
}
static void cancel(void *context,CFRunLoopRef loop,CFStringRef mode) {
    MineDisplayStream *s=context;
    @synchronized(s) {
        NSUInteger count=[[s->loops objectForKey:(id)loop] unsignedIntegerValue];
        if(count<=1)[s->loops removeObjectForKey:(id)loop];
        else [s->loops setObject:@(count-1) forKey:(id)loop];
    }
}
static void perform(void *context) { [(MineDisplayStream *)context deliver]; }

typedef struct { CGDirectDisplayID wanted;uint32_t count;struct mine_display_info display; } Lookup;
static void visit(const struct mine_display_info *info,void *context) {
    Lookup *l=context;++l->count;if(info->id==l->wanted)l->display=*info;
}
static BOOL validRect(id property,CGRect bounds,CGRect *r) {
    if(![(id)property isKindOfClass:NSDictionary.class] || !CGRectMakeWithDictionaryRepresentation((CFDictionaryRef)property,r)) return NO;
    double v[]={r->origin.x,r->origin.y,r->size.width,r->size.height};
    for(size_t i=0;i<4;++i)if(!isfinite(v[i]) || v[i]<0 || v[i]!=floor(v[i]))return NO;
    return r->size.width>0 && r->size.height>0 && CGRectGetMaxX(*r)<=bounds.size.width && CGRectGetMaxY(*r)<=bounds.size.height;
}
static MineDisplayStream *make(CGDirectDisplayID display,size_t w,size_t h,int32_t format,
                               NSDictionary *p,dispatch_queue_t queue,CGDisplayStreamFrameAvailableHandler callback) {
    if(!display || !callback || !w || !h || w>16384 || h>16384 ||
       (format!=kCVPixelFormatType_32BGRA && format!=kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange) ||
       (p && ![p isKindOfClass:NSDictionary.class]))return nil;
    Lookup lookup={.wanted=display};
    if(mine_visit_displays(visit,&lookup) || !lookup.display.id) return nil;
    struct mine_display_info info=lookup.display;
    uint32_t sw=info.width*info.scale,sh=info.height*info.scale;
    CGRect source=CGRectMake(0,0,sw,sh),target=CGRectMake(0,0,w,h);
    if(p[(id)kCGDisplayStreamSourceRect] && !validRect(p[(id)kCGDisplayStreamSourceRect],source,&source))return nil;
    if(p[(id)kCGDisplayStreamDestinationRect] && !validRect(p[(id)kCGDisplayStreamDestinationRect],target,&target))return nil;
    id space=p[(id)kCGDisplayStreamColorSpace];
    if(space && (CFGetTypeID((CFTypeRef)space)!=CGColorSpaceGetTypeID() ||
       ![(id)CGColorSpaceGetName((CGColorSpaceRef)space) isEqual:(id)kCGColorSpaceSRGB]))return nil;
    uint32_t matrix = MINE_SCREEN_MATRIX_ITU_709;
    id requestedMatrix = p[(id)kCGDisplayStreamYCbCrMatrix];
    if (requestedMatrix && format == kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange) {
        if ([requestedMatrix isEqual:(id)kCGDisplayStreamYCbCrMatrix_ITU_R_601_4])
            matrix = MINE_SCREEN_MATRIX_ITU_601;
        else if ([requestedMatrix isEqual:(id)kCGDisplayStreamYCbCrMatrix_SMPTE_240M_1995])
            matrix = MINE_SCREEN_MATRIX_SMPTE_240M;
        else if (![requestedMatrix isEqual:(id)kCGDisplayStreamYCbCrMatrix_ITU_R_709_2])
            return nil;
    }
    id min=p[(id)kCGDisplayStreamMinimumFrameTime],depth=p[(id)kCGDisplayStreamQueueDepth];
    double seconds=min?[min doubleValue]:0;
    NSUInteger queueDepth=depth?[depth unsignedIntegerValue]:3;
    if(!isfinite(seconds) || seconds<0 || seconds>1000 || !queueDepth || queueDepth>8)return nil;
    id preserve=p[(id)kCGDisplayStreamPreserveAspectRatio];
    if(!preserve || [preserve boolValue]) {
        double factor=fmin(target.size.width/source.size.width,target.size.height/source.size.height);
        double dw=fmax(1.,floor(source.size.width*factor)),dh=fmax(1.,floor(source.size.height*factor));
        target.origin.x+=floor((target.size.width-dw)/2);target.origin.y+=floor((target.size.height-dh)/2);
        target.size=CGSizeMake(dw,dh);
    }
    if(format==kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange && (((int)target.origin.x|(int)target.origin.y)&1))return nil;
    MineDisplayStream *s=[MineDisplayStream new];if(!s)return nil;
    s->request=(mine_screen_request){.struct_size=sizeof(s->request),.display_id=display,.display_count=lookup.count,
        .logical_x=info.x,.logical_y=info.y,.logical_width=info.width,.logical_height=info.height,
        .preferred_pixel_width=sw,.preferred_pixel_height=sh,
        .crop_x=source.origin.x,.crop_y_from_bottom=sh-CGRectGetMaxY(source),
        .crop_width=source.size.width,.crop_height=source.size.height,
        .output_width=target.size.width,.output_height=target.size.height,.pixel_format=format,
        .max_rate_numerator=1000000,.max_rate_denominator=seconds>0?fmax(1.,round(1000000*seconds)):16667,
        .captures_cursor=p[(id)kCGDisplayStreamShowCursor]?[p[(id)kCGDisplayStreamShowCursor] boolValue]:YES,
        .discards_late=1,.color_matrix=matrix};
    if(source.size.width==sw && source.size.height==sh)s->request.crop_width=s->request.crop_height=0;
    s->width=w;s->height=h;s->target=target;s->depth=queueDepth;s->handler=Block_copy(callback);
    s->pending=[NSMutableArray new];s->loops=[[NSMapTable weakToStrongObjectsMapTable] retain];
    if(queue){s->queue=queue;dispatch_retain(queue);}
    else {
        CFRunLoopSourceContext context={.info=s,.schedule=schedule,.cancel=cancel,.perform=perform};
        s->source=CFRunLoopSourceCreate(NULL,0,&context);
        if(!s->source){[s release];return nil;}
    }
    if(mine_host_capture_screen_create(&s->native)){[s release];return nil;}
    return s;
}
static IOSurfaceRef gpuSurface(mine_screen_frame *f) {
    // CoreVideo is an optional client above CoreGraphics. Resolve its shared
    // frame owner only when loaded, keeping the public dependency graph acyclic.
    typedef CVPixelBufferRef (*Wrap)(mine_decode_image *,CFDictionaryRef);
    typedef IOSurfaceRef (*Get)(CVPixelBufferRef);
    Wrap wrap=(Wrap)dlsym(RTLD_DEFAULT,"mine_cv_pixel_from_decode_image");
    Get get=(Get)dlsym(RTLD_DEFAULT,"CVPixelBufferGetIOSurface");
    if(!wrap || !get)return NULL;
    mine_decode_image gpu={0};
    if(mine_host_capture_screen_frame_image(f->token,&gpu))return NULL;
    CVPixelBufferRef pixel=wrap(&gpu,NULL);
    if(!pixel){mine_decode_image_release(gpu.frame);return NULL;}
    IOSurfaceRef surface=get(pixel);if(surface)CFRetain(surface);CFRelease(pixel);
    return surface;
}
static IOSurfaceRef newSurface(MineDisplayStream *s,mine_screen_frame *frame) {
    BOOL full=!s->target.origin.x && !s->target.origin.y && s->width==frame->width && s->height==frame->height;
    if(full && frame->memory_type==MINE_SCREEN_MEMORY_DMABUF) {
        IOSurfaceRef result=gpuSurface(frame);if(result)return result;
    }
    BOOL rgb=frame->pixel_format==kCVPixelFormatType_32BGRA;
    size_t w=s->width,h=s->height,tw=frame->width,th=frame->height,x=s->target.origin.x,y=s->target.origin.y;
    if(x+tw>w || y+th>h)return NULL;
    NSMutableDictionary *options=[NSMutableDictionary dictionaryWithDictionary:@{
        (id)kIOSurfaceWidth:@(w),(id)kIOSurfaceHeight:@(h),(id)kIOSurfacePixelFormat:@(frame->pixel_format),
        (id)kIOSurfaceBytesPerElement:@(rgb?4:1)}];
    if(!rgb) {
        size_t cw=(w+1)/2,ch=(h+1)/2;
        options[(id)kIOSurfacePlaneInfo]=@[
            @{(id)kIOSurfacePlaneWidth:@(w),(id)kIOSurfacePlaneHeight:@(h),(id)kIOSurfacePlaneBytesPerElement:@1,(id)kIOSurfacePlaneBytesPerRow:@(cw*2)},
            @{(id)kIOSurfacePlaneWidth:@(cw),(id)kIOSurfacePlaneHeight:@(ch),(id)kIOSurfacePlaneBytesPerElement:@2}];
    }
    IOSurfaceRef surface=IOSurfaceCreate((CFDictionaryRef)options);
    if(!surface)return NULL;
    if(IOSurfaceLock(surface,0,NULL)){CFRelease(surface);return NULL;}
    mine_screen_destination planes[3]={0};BOOL ok=YES;
    for(size_t i=0;i<(rgb?1:2);++i) {
        size_t stride=IOSurfaceGetBytesPerRowOfPlane(surface,i),rows=i?(h+1)/2:h;
        uint8_t *base=IOSurfaceGetBaseAddressOfPlane(surface,i);
        if(!base){ok=NO;break;}
        if(!full) {
            memset(base,rgb?0:i?128:16,stride*rows);
            if(rgb)for(size_t row=0;row<h;row++)for(size_t col=0;col<w;col++)base[row*stride+col*4+3]=255;
        }
        size_t first=(i?y/2:y)*stride+(rgb?x*4:x);
        planes[i]=(mine_screen_destination){base+first,stride,stride*rows-first};
    }
    if(ok)ok=!mine_host_capture_screen_frame_copy(frame->token,planes);
    IOSurfaceUnlock(surface,0,NULL);
    if(!ok){CFRelease(surface);return NULL;}
    return surface;
}
@implementation MineDisplayStream
- (void)enqueue:(MineDisplayUpdate *)update {
    NSArray *wake=nil;
    @synchronized(self) {
        if(update->surface && pending.count>=depth){[pending removeObjectAtIndex:0];++dropped;}
        update->dropped=dropped;dropped=0;
        [pending addObject:update];
        if(queue && !scheduled){scheduled=YES;dispatch_async(queue,^{ [self deliver]; });}
        if(source){
            CFRunLoopSourceSignal(source);
            wake=[loops.keyEnumerator.allObjects retain];
        }
    }
    for(id loop in wake)CFRunLoopWakeUp((CFRunLoopRef)loop);[wake release];
}
- (void)deliver {
    NSArray *batch;
    @synchronized(self){batch=[pending copy];[pending removeAllObjects];scheduled=NO;}
    @try {
        for(MineDisplayUpdate *update in batch)
            handler(update->surface?kCGDisplayStreamFrameStatusFrameComplete:kCGDisplayStreamFrameStatusStopped,
                    update->timestamp,update->surface,update->surface?(CGDisplayStreamUpdateRef)update:NULL);
    } @finally {[batch release];}
}
- (void)capture {
    @autoreleasepool {
        for(;;){@autoreleasepool{
            mine_screen_frame frame={0};int status=mine_host_capture_screen_next(native,200,&frame);
            if(status==MINE_SCREEN_TIMEOUT)continue;
            if(status)break;
            @try {
                MineDisplayUpdate *update=[[MineDisplayUpdate new] autorelease];
                update->surface=newSurface(self,&frame);
                if(!update->surface)break;
                update->timestamp=frame.pts_nanoseconds;update->dirty=CGRectMake(0,0,width,height);
                [self enqueue:update];
            } @finally {mine_host_capture_screen_frame_release(frame.token);}
        }}
        @synchronized(self){stopping=YES;}
        [self enqueue:[[MineDisplayUpdate new] autorelease]];
    }
}
- (void)dealloc {
    if(source){CFRunLoopSourceInvalidate(source);CFRelease(source);}
    if(native)mine_host_capture_screen_close(native);
    if(queue)dispatch_release(queue);
    if(handler)Block_release(handler);
    [pending release];[loops release];[super dealloc];
}
@end
CGDisplayStreamRef CGDisplayStreamCreate(CGDirectDisplayID id,size_t w,size_t h,int32_t fmt,CFDictionaryRef cfg,CGDisplayStreamFrameAvailableHandler cb) {
    return (CGDisplayStreamRef)make(id,w,h,fmt,(NSDictionary *)cfg,NULL,cb);
}
CGDisplayStreamRef CGDisplayStreamCreateWithDispatchQueue(CGDirectDisplayID id,size_t w,size_t h,int32_t fmt,CFDictionaryRef cfg,dispatch_queue_t q,CGDisplayStreamFrameAvailableHandler cb) {
    return q?(CGDisplayStreamRef)make(id,w,h,fmt,(NSDictionary *)cfg,q,cb):NULL;
}
CFTypeID CGDisplayStreamGetTypeID(void){return (CFTypeID)MineDisplayStream.class;}
CFTypeID CGDisplayStreamUpdateGetTypeID(void){return (CFTypeID)MineDisplayUpdate.class;}
CFRunLoopSourceRef CGDisplayStreamGetRunLoopSource(CGDisplayStreamRef ref){MineDisplayStream *s=(id)ref;return s?s->source:NULL;}
CGError CGDisplayStreamStart(CGDisplayStreamRef ref) {
    MineDisplayStream *s=(id)ref;if(!s)return kCGErrorIllegalArgument;
    @synchronized(s){if(s->started)return kCGErrorIllegalArgument;s->started=YES;}
    if(mine_host_capture_screen_start(s->native,&s->request))return kCGErrorCannotComplete;
    [NSThread detachNewThreadSelector:@selector(capture) toTarget:s withObject:nil];
    return kCGErrorSuccess;
}
CGError CGDisplayStreamStop(CGDisplayStreamRef ref) {
    MineDisplayStream *s=(id)ref;if(!s)return kCGErrorIllegalArgument;
    @synchronized(s){if(!s->started || s->stopping)return kCGErrorIllegalArgument;s->stopping=YES;}
    mine_host_capture_screen_stop(s->native);return kCGErrorSuccess;
}
const CGRect *CGDisplayStreamUpdateGetRects(CGDisplayStreamUpdateRef ref,CGDisplayStreamUpdateRectType type,size_t *count) {
    if(!count)return NULL;*count=0;
    if(!ref || type<0 || type>3 || type==kCGDisplayStreamUpdateMovedRects)return NULL;
    *count=1;return &((MineDisplayUpdate *)ref)->dirty;
}
size_t CGDisplayStreamUpdateGetDropCount(CGDisplayStreamUpdateRef ref){return ref?((MineDisplayUpdate *)ref)->dropped:0;}
void CGDisplayStreamUpdateGetMovedRectsDelta(CGDisplayStreamUpdateRef ref,CGFloat *dx,CGFloat *dy){if(dx)*dx=0;if(dy)*dy=0;}
