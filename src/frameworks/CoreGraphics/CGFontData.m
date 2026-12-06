/* SPDX-License-Identifier: MIT -- native font data is reused through owned handles. */
#import <Foundation/Foundation.h>
#import <CoreGraphics/CoreGraphics.h>
#import "MineFontInternal.h"
#import "MineDataProvider.h"
#include "MinePathMath.h"
#include <mine/font_abi.h>
#include <math.h>
#include <limits.h>
#include <stdlib.h>
#include <string.h>

const CGAffineTransform CGAffineTransformIdentity={1,0,0,1,0,0};
CGAffineTransform CGAffineTransformScale(CGAffineTransform value,CGFloat sx,CGFloat sy) {
    value.a*=sx;value.b*=sx;value.c*=sy;value.d*=sy;return value;
}
CGAffineTransform CGAffineTransformMake(CGFloat a,CGFloat b,CGFloat c,CGFloat d,CGFloat tx,CGFloat ty) {
    return (CGAffineTransform){a,b,c,d,tx,ty};
}
CGAffineTransform CGAffineTransformMakeTranslation(CGFloat x,CGFloat y) {
    return (CGAffineTransform){1,0,0,1,x,y};
}
CGAffineTransform CGAffineTransformMakeScale(CGFloat x,CGFloat y) {
    return (CGAffineTransform){x,0,0,y,0,0};
}
CGAffineTransform CGAffineTransformMakeRotation(CGFloat angle) {
    CGFloat c=cos(angle),s=sin(angle);return (CGAffineTransform){c,s,-s,c,0,0};
}
CGAffineTransform CGAffineTransformTranslate(CGAffineTransform t,CGFloat x,CGFloat y) {
    t.tx+=t.a*x+t.c*y;t.ty+=t.b*x+t.d*y;return t;
}
CGAffineTransform CGAffineTransformRotate(CGAffineTransform t,CGFloat angle) {
    CGFloat c=cos(angle),s=sin(angle);
    return (CGAffineTransform){c*t.a+s*t.c,c*t.b+s*t.d,c*t.c-s*t.a,c*t.d-s*t.b,t.tx,t.ty};
}
CGAffineTransform CGAffineTransformConcat(CGAffineTransform a,CGAffineTransform b) {
    return (CGAffineTransform){a.a*b.a+a.b*b.c,a.a*b.b+a.b*b.d,
        a.c*b.a+a.d*b.c,a.c*b.b+a.d*b.d,a.tx*b.a+a.ty*b.c+b.tx,a.tx*b.b+a.ty*b.d+b.ty};
}
CGAffineTransform CGAffineTransformInvert(CGAffineTransform t) {
    CGFloat det=t.a*t.d-t.b*t.c;if(det==0)return t;
    return (CGAffineTransform){t.d/det,-t.b/det,-t.c/det,t.a/det,
        (t.c*t.ty-t.d*t.tx)/det,(t.b*t.tx-t.a*t.ty)/det};
}
bool CGAffineTransformEqualToTransform(CGAffineTransform a,CGAffineTransform b) {
    return a.a==b.a&&a.b==b.b&&a.c==b.c&&a.d==b.d&&a.tx==b.tx&&a.ty==b.ty;
}
bool CGAffineTransformIsIdentity(CGAffineTransform t) {
    return CGAffineTransformEqualToTransform(t,CGAffineTransformIdentity);
}
CGPoint CGPointApplyAffineTransform(CGPoint p,CGAffineTransform t) {
    return (CGPoint){t.a*p.x+t.c*p.y+t.tx,t.b*p.x+t.d*p.y+t.ty};
}
CGSize CGSizeApplyAffineTransform(CGSize s,CGAffineTransform t) {
    return (CGSize){t.a*s.width+t.c*s.height,t.b*s.width+t.d*s.height};
}
CGRect CGRectApplyAffineTransform(CGRect r,CGAffineTransform t) {
    if(CGRectIsNull(r))return CGRectNull;
    CGPoint p[4]={{r.origin.x,r.origin.y},{r.origin.x+r.size.width,r.origin.y},
        {r.origin.x,r.origin.y+r.size.height},{r.origin.x+r.size.width,r.origin.y+r.size.height}};
    p[0]=CGPointApplyAffineTransform(p[0],t);CGFloat x=p[0].x,y=p[0].y,X=x,Y=y;
    for(unsigned i=1;i<4;++i) {p[i]=CGPointApplyAffineTransform(p[i],t);
        x=fmin(x,p[i].x);y=fmin(y,p[i].y);X=fmax(X,p[i].x);Y=fmax(Y,p[i].y);}
    return (CGRect){{x,y},{X-x,Y-y}};
}
@implementation MineCGDataProvider
- (void)dealloc {
    if(releaseData)releaseData(info,bytes,length);
    if(sequential.releaseInfo)sequential.releaseInfo(info);
    if (releaseBytePointer) releaseBytePointer(info, bytes);
    if (releaseDirectInfo) releaseDirectInfo(info);
    free(copiedDirectBytes);
    if(backingData)CFRelease(backingData);
    [super dealloc];
}
@end
CGDataProviderRef CGDataProviderCreateWithData(void *info,const void *data,size_t length,CGDataProviderReleaseDataCallback releaseData) {
    if(length && !data)return NULL;
    MineCGDataProvider *provider=[MineCGDataProvider new];
    if(!provider)return NULL;
    provider->info=info;provider->bytes=data;provider->length=length;provider->releaseData=releaseData;
    return (CGDataProviderRef)provider;
}

CGDataProviderRef CGDataProviderCreateWithCFData(CFDataRef data) {
    // NSData retains itself when immutable and snapshots a mutable input.
    CFDataRef backing = CFDataCreateCopy(NULL, data);
    if (!backing) return NULL;
    MineCGDataProvider *provider = (MineCGDataProvider *)CGDataProviderCreateWithData(
        NULL, CFDataGetBytePtr(backing), (size_t)CFDataGetLength(backing), NULL);
    if (!provider) {
        CFRelease(backing);
        return NULL;
    }
    provider->backingData = backing;
    return (CGDataProviderRef)provider;
}
CGDataProviderRef CGDataProviderCreateWithURL(CFURLRef value) {
    if (![(id)value isKindOfClass:NSURL.class]) return NULL;
    NSData *data=[NSData dataWithContentsOfURL:(NSURL *)value options:NSDataReadingMappedIfSafe error:NULL];
    return data ? CGDataProviderCreateWithCFData((CFDataRef)data) : NULL;
}
CGDataProviderRef CGDataProviderCreateDirect(void *info, off_t size,
                                            const CGDataProviderDirectCallbacks *callbacks) {
    if (size < 0 || (uintmax_t)size > SIZE_MAX || !callbacks || callbacks->version != 0 ||
        (!callbacks->getBytePointer && !callbacks->getBytesAtPosition))
        return NULL;
    MineCGDataProvider *provider = [MineCGDataProvider new];
    if (!provider) return NULL;
    provider->info = info;
    provider->length = (size_t)size;
    provider->bytes = callbacks->getBytePointer ? callbacks->getBytePointer(info) : NULL;
    if (provider->bytes) {
        provider->releaseBytePointer = callbacks->releaseBytePointer;
    } else {
        if (!callbacks->getBytesAtPosition) {
            [provider release];
            return NULL;
        }
        unsigned char *copy = malloc(size ? (size_t)size : 1);
        if (!copy) {
            [provider release];
            return NULL;
        }
        provider->copiedDirectBytes = copy;
        for (size_t offset = 0; offset < (size_t)size;) {
            size_t remaining = (size_t)size - offset;
            size_t count = callbacks->getBytesAtPosition(info, copy + offset, (off_t)offset, remaining);
            if (!count || count > remaining) {
                [provider release];
                return NULL;
            }
            offset += count;
        }
        provider->bytes = copy;
    }
    provider->releaseDirectInfo = callbacks->releaseInfo;
    return (CGDataProviderRef)provider;
}
CGDataProviderRef CGDataProviderCreateSequential(void *info,const CGDataProviderSequentialCallbacks *callbacks) {
    if (!callbacks || callbacks->version || !callbacks->getBytes) return NULL;
    MineCGDataProvider *provider=[MineCGDataProvider new];
    if (!provider) return NULL;
    provider->info=info;provider->sequential=*callbacks;
    return (CGDataProviderRef)provider;
}

static bool loadSequentialData(MineCGDataProvider *source) {
    if (!source->sequential.getBytes) return true;
    @synchronized(source) {
        if (source->backingData) return true;
        // Consume the producer once. Later image and font reads share its immutable bytes.
        NSMutableData *data=[NSMutableData data];
        unsigned char buffer[16384];
        if (source->sequential.rewind) source->sequential.rewind(source->info);
        for (;;) {
            size_t count=source->sequential.getBytes(source->info,buffer,sizeof(buffer));
            if (!count) break;
            if (count>sizeof(buffer) || data.length>LONG_MAX-count) return false;
            [data appendBytes:buffer length:count];
        }
        source->backingData=(CFDataRef)[data copy];
        source->bytes=CFDataGetBytePtr(source->backingData);
        source->length=(size_t)CFDataGetLength(source->backingData);
        return true;
    }
}
void CGDataProviderRelease(CGDataProviderRef provider) { [(id)provider release]; }

CGDataProviderRef CGDataProviderRetain(CGDataProviderRef provider) {
    return (CGDataProviderRef)[(id)provider retain];
}
const void *mine_cg_data_provider_bytes(CGDataProviderRef provider, size_t *length) {
    MineCGDataProvider *source = (MineCGDataProvider *)provider;
    bool loaded=source && loadSequentialData(source);
    if (length) *length=loaded ? source->length : 0;
    return loaded ? source->bytes : NULL;
}
CFDataRef CGDataProviderCopyData(CGDataProviderRef provider) {
    MineCGDataProvider *source=(MineCGDataProvider *)provider;
    if(!source || !loadSequentialData(source) || source->length>LONG_MAX)return NULL;
    if(source->backingData)return CFRetain(source->backingData);
    return CFDataCreate(NULL,source->bytes,(CFIndex)source->length);
}

@interface MineCGFont : NSObject {
@public uint64_t face;MineCGDataProvider *provider;
}
@end
@implementation MineCGFont
- (void)dealloc {
    // Native close has returned and released fontMutex before guest callbacks.
    if(face)mine_font_close(face);
    [provider release];[super dealloc];
}
@end
uint64_t mine_cgfont_native_face(CGFontRef font) {
    return [(id)font isKindOfClass:MineCGFont.class]?((MineCGFont *)font)->face:0;
}
CGFontRef mine_cgfont_create_native_face(uint64_t owned) {
    if(!owned)return NULL;
    @try {
        MineCGFont *font=[MineCGFont new];
        if(!font){mine_font_close(owned);return NULL;}
        font->face=owned;return (CGFontRef)font;
    } @catch(id error) { mine_font_close(owned);@throw; }
}
CGFontRef CGFontCreateWithDataProvider(CGDataProviderRef value) {
    if(![(id)value isKindOfClass:MineCGDataProvider.class])return NULL;
    MineCGDataProvider *provider=[(id)value retain];
    @try {
        size_t length=0;
        const void *bytes=mine_cg_data_provider_bytes(value,&length);
        if (!bytes || !length) return NULL;
        uint64_t face=mine_font_open_memory(bytes,length,0,1.0);
        CGFontRef value=mine_cgfont_create_native_face(face);
        if(value)((MineCGFont *)value)->provider=[provider retain];
        return value;
    } @finally { [provider release]; }
}
CGFontRef CGFontRetain(CGFontRef font) { return (CGFontRef)[(id)font retain]; }
void CGFontRelease(CGFontRef font) { [(id)font release]; }
CFTypeID CGFontGetTypeID(void) { return (CFTypeID)MineCGFont.class; }
CGFontRef CGFontCreateWithFontName(CFStringRef name) {
    if (![(id)name isKindOfClass:NSString.class] || ![(NSString *)name length]) return NULL;
    struct mine_font_info info;
    return mine_cgfont_create_native_face(mine_font_open([(NSString *)name UTF8String], 1, 0, 0, &info));
}
static int fontVerticalMetric(CGFontRef font, BOOL ascent) {
    uint64_t face = mine_cgfont_native_face(font);
    CFDataRef table = CGFontCopyTableForTag(font, 'hhea');
    if (table && CFDataGetLength(table) >= 8) {
        const UInt8 *bytes = CFDataGetBytePtr(table) + (ascent ? 4 : 6);
        int result = (int16_t)(((uint16_t)bytes[0] << 8) | bytes[1]);
        CFRelease(table);
        return result;
    }
    CFRelease(table);
    struct mine_font_face_info info;
    return face && !mine_font_face_info(face, 0, &info) ?
        (int)lrint((ascent ? info.ascent : info.descent) * info.units_per_em) : 0;
}
int CGFontGetAscent(CGFontRef font) { return fontVerticalMetric(font, YES); }
int CGFontGetDescent(CGFontRef font) { return fontVerticalMetric(font, NO); }
int CGFontGetUnitsPerEm(CGFontRef font) {
    uint64_t face = mine_cgfont_native_face(font);
    struct mine_font_face_info info;
    return face && !mine_font_face_info(face, 0, &info) ? (int)info.units_per_em : 0;
}
static CFStringRef faceString(uint64_t face,uint32_t property) {
    int64_t length=mine_font_face_string(face,0,property,NULL,0);
    if(length<=0 || length>LONG_MAX)return NULL;
    char *bytes=malloc((size_t)length);if(!bytes)return NULL;
    CFStringRef result=NULL;
    if(mine_font_face_string(face,0,property,bytes,(uint64_t)length)==length)
        result=CFStringCreateWithBytes(NULL,(const UInt8 *)bytes,(CFIndex)length-1,kCFStringEncodingUTF8,0);
    free(bytes);return result;
}
CFStringRef CGFontCopyPostScriptName(CGFontRef font) {
    uint64_t face=mine_cgfont_native_face(font);return face?faceString(face,MINE_FONT_STRING_POSTSCRIPT_NAME):NULL;
}
CGGlyph CGFontGetGlyphWithGlyphName(CGFontRef font, CFStringRef name) {
    uint64_t face = mine_cgfont_native_face(font);
    if (!face || ![(id)name isKindOfClass:NSString.class]) return 0;
    uint32_t glyph = mine_font_glyph_with_name(face, [(NSString *)name UTF8String]);
    return glyph <= UINT16_MAX ? (CGGlyph)glyph : 0;
}
CFStringRef CGFontCopyGlyphNameForGlyph(CGFontRef font,CGGlyph glyph) {
    uint64_t face=mine_cgfont_native_face(font);if(!face)return NULL;
    int64_t length=mine_font_glyph_name(face,glyph,NULL,0);
    if(length<=0 || length>LONG_MAX)return NULL;
    char *bytes=malloc((size_t)length);if(!bytes)return NULL;
    CFStringRef result=NULL;
    if(mine_font_glyph_name(face,glyph,bytes,(uint64_t)length)==length)
        result=CFStringCreateWithBytes(NULL,(const UInt8 *)bytes,(CFIndex)length-1,kCFStringEncodingUTF8,0);
    free(bytes);return result;
}
CFDataRef CGFontCopyTableForTag(CGFontRef font,CGFontTableTag tag) {
    uint64_t face=mine_cgfont_native_face(font);if(!face)return NULL;
    int64_t length=mine_font_copy_table(face,tag,NULL,0);
    if(length<0 || length>LONG_MAX)return NULL;
    void *bytes=length?malloc((size_t)length):NULL;if(length && !bytes)return NULL;
    CFDataRef result=NULL;
    if(!length || mine_font_copy_table(face,tag,bytes,(uint64_t)length)==length)
        result=CFDataCreate(NULL,bytes,(CFIndex)length);
    free(bytes);return result;
}

@interface MineCGPath : NSObject {
@public struct mine_font_path_element *elements;uint32_t count,capacity;
    BOOL mutablePath,hasCurrent;CGPoint current,head;
}
@end
@implementation MineCGPath
- (void)dealloc {free(elements);[super dealloc];}
@end
static unsigned elementPoints(uint32_t operation) {
    static const unsigned counts[]={1,1,2,3,0};return operation<5?counts[operation]:UINT_MAX;
}
static MineCGPath *pathObject(CGPathRef value) {
    return [(id)value isKindOfClass:MineCGPath.class]?(MineCGPath *)value:nil;
}
static MineCGPath *mutablePath(CGMutablePathRef value) {
    MineCGPath *p=pathObject((CGPathRef)value);return p&&p->mutablePath?p:nil;
}
static void updatePathEnd(MineCGPath *path) {
    path->hasCurrent=NO;path->current=path->head=(CGPoint){0,0};
    for(uint32_t i=0;i<path->count;++i) {
        struct mine_font_path_element *e=path->elements+i;unsigned n=elementPoints(e->operation);
        if(e->operation==MINE_FONT_PATH_MOVE)path->head=(CGPoint){e->x[0],e->y[0]};
        if(n) {path->current=(CGPoint){e->x[n-1],e->y[n-1]};path->hasCurrent=YES;}
        else path->current=path->head;
    }
}
static BOOL reservePath(MineCGPath *path,uint32_t extra) {
    if(extra>UINT32_MAX-path->count)return NO;
    uint32_t need=path->count+extra;if(need<=path->capacity)return YES;
    uint64_t capacity=path->capacity?(uint64_t)path->capacity*2:16;
    if(capacity<need)capacity=need;if(capacity>UINT32_MAX)capacity=need;
    if(capacity>SIZE_MAX/sizeof(*path->elements))return NO;
    void *data=realloc(path->elements,(size_t)capacity*sizeof(*path->elements));if(!data)return NO;
    path->elements=data;path->capacity=(uint32_t)capacity;return YES;
}
static BOOL finiteTransform(const CGAffineTransform *t) {
    return !t||(isfinite(t->a)&&isfinite(t->b)&&isfinite(t->c)&&isfinite(t->d)&&isfinite(t->tx)&&isfinite(t->ty));
}
static BOOL appendPathElement(MineCGPath *path,unsigned operation,const CGAffineTransform *t,const CGPoint *points) {
    if(!path||!finiteTransform(t))return NO;
    unsigned n=elementPoints(operation);struct mine_font_path_element e={0};e.operation=operation;
    for(unsigned i=0;i<n;++i) {
        CGPoint p=points[i];if(!isfinite(p.x)||!isfinite(p.y))return NO;
        if(t)p=CGPointApplyAffineTransform(p,*t);
        if(!isfinite(p.x)||!isfinite(p.y))return NO;e.x[i]=p.x;e.y[i]=p.y;
    }
    if(!reservePath(path,1))return NO;
    path->elements[path->count++]=e;
    if(operation==MINE_FONT_PATH_MOVE)path->head=(CGPoint){e.x[0],e.y[0]};
    if(n){path->current=(CGPoint){e.x[n-1],e.y[n-1]};path->hasCurrent=YES;}
    else path->current=path->head;
    return YES;
}
CGPathRef mine_cgpath_create_elements(const struct mine_font_path_element *elements,uint32_t count,const CGAffineTransform *transform) {
    if(count && !elements)return NULL;
    CGAffineTransform t=transform?*transform:CGAffineTransformIdentity;
    if(!isfinite(t.a)||!isfinite(t.b)||!isfinite(t.c)||!isfinite(t.d)||!isfinite(t.tx)||!isfinite(t.ty))return NULL;
    if((uint64_t)count>SIZE_MAX/sizeof(*elements))return NULL;
    struct mine_font_path_element *copy=count?calloc(count,sizeof(*copy)):NULL;
    if(count && !copy)return NULL;
    for(uint32_t i=0;i<count;i++) {
        unsigned n=elementPoints(elements[i].operation);
        if(n==UINT_MAX){free(copy);return NULL;}
        copy[i].operation=elements[i].operation;
        for(unsigned j=0;j<n;j++) {
            double x=elements[i].x[j],y=elements[i].y[j];
            copy[i].x[j]=t.a*x+t.c*y+t.tx;copy[i].y[j]=t.b*x+t.d*y+t.ty;
            if(!isfinite(x)||!isfinite(y)||!isfinite(copy[i].x[j])||!isfinite(copy[i].y[j])){free(copy);return NULL;}
        }
    }
    MineCGPath *path=nil;
    @try {path=[MineCGPath new];}
    @catch(id error){free(copy);@throw;}
    if(!path){free(copy);return NULL;}
    path->elements=copy;path->count=path->capacity=count;updatePathEnd(path);return (CGPathRef)path;
}
CGMutablePathRef CGPathCreateMutable(void) {
    MineCGPath *path=[MineCGPath new];if(path)path->mutablePath=YES;return (CGMutablePathRef)path;
}
CFTypeID CGPathGetTypeID(void) { return (CFTypeID)MineCGPath.class; }
CGPathRef CGPathRetain(CGPathRef value) { return (CGPathRef)[(id)value retain]; }
void CGPathRelease(CGPathRef value) { [(id)value release]; }
CGPathRef CGPathCreateCopyByTransformingPath(CGPathRef value,const CGAffineTransform *t) {
    MineCGPath *path=pathObject(value);
    return path?mine_cgpath_create_elements(path->elements,path->count,t):NULL;
}
CGPathRef CGPathCreateCopy(CGPathRef value) { return CGPathCreateCopyByTransformingPath(value,NULL); }
CGMutablePathRef CGPathCreateMutableCopyByTransformingPath(CGPathRef value,const CGAffineTransform *t) {
    MineCGPath *path=(MineCGPath *)CGPathCreateCopyByTransformingPath(value,t);
    if(path)path->mutablePath=YES;return (CGMutablePathRef)path;
}
CGMutablePathRef CGPathCreateMutableCopy(CGPathRef value) {
    return CGPathCreateMutableCopyByTransformingPath(value,NULL);
}
void CGPathMoveToPoint(CGMutablePathRef value,const CGAffineTransform *t,CGFloat x,CGFloat y) {
    CGPoint p={x,y};appendPathElement(mutablePath(value),MINE_FONT_PATH_MOVE,t,&p);
}
void CGPathAddLineToPoint(CGMutablePathRef value,const CGAffineTransform *t,CGFloat x,CGFloat y) {
    MineCGPath *path=mutablePath(value);if(!path||!path->hasCurrent)return;
    CGPoint p={x,y};appendPathElement(path,MINE_FONT_PATH_LINE,t,&p);
}
void CGPathAddQuadCurveToPoint(CGMutablePathRef value,const CGAffineTransform *t,CGFloat cx,CGFloat cy,CGFloat x,CGFloat y) {
    MineCGPath *path=mutablePath(value);if(!path||!path->hasCurrent)return;
    CGPoint points[2]={{cx,cy},{x,y}};appendPathElement(path,MINE_FONT_PATH_QUADRATIC,t,points);
}
void CGPathAddCurveToPoint(CGMutablePathRef value,const CGAffineTransform *t,CGFloat x1,CGFloat y1,CGFloat x2,CGFloat y2,CGFloat x,CGFloat y) {
    MineCGPath *path=mutablePath(value);if(!path||!path->hasCurrent)return;
    CGPoint points[3]={{x1,y1},{x2,y2},{x,y}};appendPathElement(path,MINE_FONT_PATH_CUBIC,t,points);
}
void CGPathCloseSubpath(CGMutablePathRef value) {
    MineCGPath *path=mutablePath(value);
    if(path&&path->count&&path->elements[path->count-1].operation!=MINE_FONT_PATH_CLOSE)
        appendPathElement(path,MINE_FONT_PATH_CLOSE,NULL,NULL);
}
void CGPathAddPath(CGMutablePathRef value,const CGAffineTransform *t,CGPathRef other) {
    MineCGPath *path=mutablePath(value);if(!path)return;
    // The source may alias the destination; copy once before reserving/mutating.
    MineCGPath *copy=(MineCGPath *)CGPathCreateCopyByTransformingPath(other,t);if(!copy)return;
    @try {
        if(copy->count&&reservePath(path,copy->count)) {
            memcpy(path->elements+path->count,copy->elements,(size_t)copy->count*sizeof(*copy->elements));
            path->count+=copy->count;path->current=copy->current;path->head=copy->head;path->hasCurrent=copy->hasCurrent;
        }
    } @finally { [copy release]; }
}
bool CGPathIsEmpty(CGPathRef value) { MineCGPath *path=pathObject(value);return !path||!path->count; }
CGPoint CGPathGetCurrentPoint(CGPathRef value) {
    MineCGPath *path=pathObject(value);return path&&path->hasCurrent?path->current:(CGPoint){0,0};
}
bool CGPathEqualToPath(CGPathRef a,CGPathRef b) {
    if(a==b)return true;MineCGPath *x=pathObject(a),*y=pathObject(b);
    if(!x||!y||x->count!=y->count)return false;
    for(uint32_t i=0;i<x->count;++i) {
        struct mine_font_path_element *p=x->elements+i,*q=y->elements+i;
        if(p->operation!=q->operation)return false;
        for(unsigned j=0;j<elementPoints(p->operation);++j)
            if(p->x[j]!=q->x[j]||p->y[j]!=q->y[j])return false;
    }
    return true;
}
struct PathBox {CGFloat x,y,X,Y;BOOL valid;};
static void includePoint(struct PathBox *b,CGPoint p) {
    if(!b->valid){b->x=b->X=p.x;b->y=b->Y=p.y;b->valid=YES;}
    else {b->x=fmin(b->x,p.x);b->y=fmin(b->y,p.y);b->X=fmax(b->X,p.x);b->Y=fmax(b->Y,p.y);}
}
static CGRect pathBounds(CGPathRef value,BOOL controls) {
    MineCGPath *path=pathObject(value);if(!path||!path->count)return CGRectNull;
    struct PathBox box={0};CGPoint current={0,0},head={0,0};
    for(uint32_t i=0;i<path->count;++i) {
        struct mine_font_path_element *e=path->elements+i;unsigned n=elementPoints(e->operation);CGPoint p[3];
        for(unsigned j=0;j<n;++j){p[j]=(CGPoint){e->x[j],e->y[j]};if(controls)includePoint(&box,p[j]);}
        if(e->operation==MINE_FONT_PATH_MOVE)head=current=p[0];
        else if(e->operation==MINE_FONT_PATH_LINE)current=p[0];
        else if(e->operation==MINE_FONT_PATH_CLOSE)current=head;
        else {
            CGPoint b=p[0],c=p[1],d=n==2?p[1]:p[2];
            if(n==2){b=(CGPoint){current.x+(p[0].x-current.x)*2/3,current.y+(p[0].y-current.y)*2/3};
                c=(CGPoint){d.x+(p[0].x-d.x)*2/3,d.y+(p[0].y-d.y)*2/3};}
            if(!controls) {
                double roots[2];unsigned count=mine_path_cubic_extrema(current.x,b.x,c.x,d.x,roots);
                for(unsigned j=0;j<count;++j)includePoint(&box,mine_path_cubic(current,b,c,d,roots[j]));
                count=mine_path_cubic_extrema(current.y,b.y,c.y,d.y,roots);
                for(unsigned j=0;j<count;++j)includePoint(&box,mine_path_cubic(current,b,c,d,roots[j]));
            }
            current=d;
        }
        includePoint(&box,current);
    }
    return box.valid?(CGRect){{box.x,box.y},{box.X-box.x,box.Y-box.y}}:CGRectNull;
}
CGRect CGPathGetBoundingBox(CGPathRef value) { return pathBounds(value,YES); }
CGRect CGPathGetPathBoundingBox(CGPathRef value) { return pathBounds(value,NO); }
static BOOL shapeRect(CGRect *r) {
    if(!isfinite(r->origin.x)||!isfinite(r->origin.y)||!isfinite(r->size.width)||!isfinite(r->size.height))return NO;
    if(r->size.width<0){r->origin.x+=r->size.width;r->size.width=-r->size.width;}
    if(r->size.height<0){r->origin.y+=r->size.height;r->size.height=-r->size.height;}
    return isfinite(r->origin.x+r->size.width)&&isfinite(r->origin.y+r->size.height);
}
void CGPathAddLines(CGMutablePathRef path,const CGAffineTransform *transform,const CGPoint *points,size_t count) {
    if(!points||!count)return;
    CGPathMoveToPoint(path,transform,points[0].x,points[0].y);
    for(size_t i=1;i<count;i++)CGPathAddLineToPoint(path,transform,points[i].x,points[i].y);
}
void CGPathAddRects(CGMutablePathRef path,const CGAffineTransform *transform,const CGRect *rects,size_t count) {
    if(!rects)return;
    for(size_t i=0;i<count;i++)CGPathAddRect(path,transform,rects[i]);
}
void CGPathAddRect(CGMutablePathRef value,const CGAffineTransform *t,CGRect r) {
    MineCGPath *path=mutablePath(value);if(!path||!shapeRect(&r)||!finiteTransform(t)||!reservePath(path,5))return;
    CGFloat x=r.origin.x,y=r.origin.y,X=x+r.size.width,Y=y+r.size.height;
    CGPoint p={x,y};appendPathElement(path,MINE_FONT_PATH_MOVE,t,&p);
    p=(CGPoint){X,y};appendPathElement(path,MINE_FONT_PATH_LINE,t,&p);
    p=(CGPoint){X,Y};appendPathElement(path,MINE_FONT_PATH_LINE,t,&p);
    p=(CGPoint){x,Y};appendPathElement(path,MINE_FONT_PATH_LINE,t,&p);CGPathCloseSubpath(value);
}
void CGPathAddEllipseInRect(CGMutablePathRef value,const CGAffineTransform *t,CGRect r) {
    MineCGPath *path=mutablePath(value);if(!path||!shapeRect(&r)||!finiteTransform(t)||!reservePath(path,6))return;
    CGFloat rx=r.size.width/2,ry=r.size.height/2,x=r.origin.x,y=r.origin.y,X=x+r.size.width,Y=y+r.size.height;
    CGFloat mx=x+rx,my=y+ry,k=MINE_PATH_CIRCLE_KAPPA;CGPoint p={X,my};appendPathElement(path,MINE_FONT_PATH_MOVE,t,&p);
    CGPoint q[3]={{X,my-ry*k},{mx+rx*k,y},{mx,y}};appendPathElement(path,MINE_FONT_PATH_CUBIC,t,q);
    q[0]=(CGPoint){mx-rx*k,y};q[1]=(CGPoint){x,my-ry*k};q[2]=(CGPoint){x,my};appendPathElement(path,MINE_FONT_PATH_CUBIC,t,q);
    q[0]=(CGPoint){x,my+ry*k};q[1]=(CGPoint){mx-rx*k,Y};q[2]=(CGPoint){mx,Y};appendPathElement(path,MINE_FONT_PATH_CUBIC,t,q);
    q[0]=(CGPoint){mx+rx*k,Y};q[1]=(CGPoint){X,my+ry*k};q[2]=(CGPoint){X,my};appendPathElement(path,MINE_FONT_PATH_CUBIC,t,q);
    CGPathCloseSubpath(value);
}
void CGPathAddRoundedRect(CGMutablePathRef value,const CGAffineTransform *t,CGRect r,CGFloat rx,CGFloat ry) {
    MineCGPath *path=mutablePath(value);
    if(!path||!shapeRect(&r)||!finiteTransform(t)||!isfinite(rx)||!isfinite(ry)||!reservePath(path,10))return;
    rx=fmin(fmax(rx,0),r.size.width/2);ry=fmin(fmax(ry,0),r.size.height/2);
    if(!rx||!ry){CGPathAddRect(value,t,r);return;}
    CGFloat x=r.origin.x,y=r.origin.y,X=x+r.size.width,Y=y+r.size.height;
    CGFloat a=rx*(1-MINE_PATH_CIRCLE_KAPPA),b=ry*(1-MINE_PATH_CIRCLE_KAPPA);
    CGPoint p={x+rx,y};appendPathElement(path,MINE_FONT_PATH_MOVE,t,&p);
    CGPoint q[3]={{x+a,y},{x,y+b},{x,y+ry}};appendPathElement(path,MINE_FONT_PATH_CUBIC,t,q);
    if(Y-ry>y+ry){p=(CGPoint){x,Y-ry};appendPathElement(path,MINE_FONT_PATH_LINE,t,&p);}
    q[0]=(CGPoint){x,Y-b};q[1]=(CGPoint){x+a,Y};q[2]=(CGPoint){x+rx,Y};appendPathElement(path,MINE_FONT_PATH_CUBIC,t,q);
    if(X-rx>x+rx){p=(CGPoint){X-rx,Y};appendPathElement(path,MINE_FONT_PATH_LINE,t,&p);}
    q[0]=(CGPoint){X-a,Y};q[1]=(CGPoint){X,Y-b};q[2]=(CGPoint){X,Y-ry};appendPathElement(path,MINE_FONT_PATH_CUBIC,t,q);
    if(Y-ry>y+ry){p=(CGPoint){X,y+ry};appendPathElement(path,MINE_FONT_PATH_LINE,t,&p);}
    q[0]=(CGPoint){X,y+b};q[1]=(CGPoint){X-a,y};q[2]=(CGPoint){X-rx,y};appendPathElement(path,MINE_FONT_PATH_CUBIC,t,q);
    CGPathCloseSubpath(value);
}
void CGPathAddArc(CGMutablePathRef value,const CGAffineTransform *t,CGFloat x,CGFloat y,CGFloat radius,CGFloat start,CGFloat end,bool clockwise) {
    MineCGPath *path=mutablePath(value);
    if(!path||!finiteTransform(t)||!isfinite(x)||!isfinite(y)||!isfinite(radius)||radius<0||!isfinite(start)||!isfinite(end))return;
    const double tau=6.28318530717958647692;double difference=end-start;
    if(!isfinite(difference))difference=fmod(end,tau)-fmod(start,tau);
    double sweep=fmod(difference,tau);
    if(clockwise){if(sweep>0)sweep-=tau;if(sweep==0&&end!=start)sweep=-tau;}
    else {if(sweep<0)sweep+=tau;if(sweep==0&&end!=start)sweep=tau;}
    double angle=fmod(start,tau);CGPoint center={x,y},current={x+radius*cos(angle),y+radius*sin(angle)};
    CGPoint first=t?CGPointApplyAffineTransform(current,*t):current;
    if(!isfinite(first.x)||!isfinite(first.y)||!reservePath(path,5))return;
    if(!path->hasCurrent)appendPathElement(path,MINE_FONT_PATH_MOVE,t,&current);
    else if(path->current.x!=first.x||path->current.y!=first.y)appendPathElement(path,MINE_FONT_PATH_LINE,t,&current);
    unsigned pieces=(unsigned)ceil(fabs(sweep)/(tau/4));if(!pieces||radius==0)return;
    double delta=sweep/pieces;
    for(unsigned i=0;i<pieces;++i){CGPoint q[3];mine_path_arc_segment(current,center,radius,radius,angle,delta,q);
        if(!appendPathElement(path,MINE_FONT_PATH_CUBIC,t,q))return;current=q[2];angle+=delta;}
}
CGPathRef CGPathCreateWithRect(CGRect r,const CGAffineTransform *t) {
    if(!shapeRect(&r)||!finiteTransform(t))return NULL;
    MineCGPath *path=(MineCGPath *)CGPathCreateMutable();if(!path)return NULL;
    CGPathAddRect((CGMutablePathRef)path,t,r);path->mutablePath=NO;return (CGPathRef)path;
}
CGPathRef CGPathCreateWithEllipseInRect(CGRect r,const CGAffineTransform *t) {
    if(!shapeRect(&r)||!finiteTransform(t))return NULL;
    MineCGPath *path=(MineCGPath *)CGPathCreateMutable();if(!path)return NULL;
    CGPathAddEllipseInRect((CGMutablePathRef)path,t,r);path->mutablePath=NO;return (CGPathRef)path;
}
CGPathRef CGPathCreateWithRoundedRect(CGRect r,CGFloat rx,CGFloat ry,const CGAffineTransform *t) {
    if(!shapeRect(&r)||!finiteTransform(t)||!isfinite(rx)||!isfinite(ry))return NULL;
    MineCGPath *path=(MineCGPath *)CGPathCreateMutable();if(!path)return NULL;
    CGPathAddRoundedRect((CGMutablePathRef)path,t,r,rx,ry);path->mutablePath=NO;return (CGPathRef)path;
}
void CGPathAddRelativeArc(CGMutablePathRef path,const CGAffineTransform *transform,CGFloat x,CGFloat y,CGFloat radius,CGFloat start,CGFloat delta) {
    if(!isfinite(delta))return;
    CGPathAddArc(path,transform,x,y,radius,start,start+delta,delta<0);
}
void CGPathAddArcToPoint(CGMutablePathRef value,const CGAffineTransform *transform,CGFloat x1,CGFloat y1,CGFloat x2,CGFloat y2,CGFloat radius) {
    MineCGPath *path=mutablePath(value);
    if(!path||!path->hasCurrent||!isfinite(x1)||!isfinite(y1)||!isfinite(x2)||!isfinite(y2)||!isfinite(radius)||radius<0)return;
    CGPoint p0=path->current,p1={x1,y1},p2={x2,y2};
    if(transform){p1=CGPointApplyAffineTransform(p1,*transform);p2=CGPointApplyAffineTransform(p2,*transform);
        radius*=fmax(hypot(transform->a,transform->b),hypot(transform->c,transform->d));}
    double dx1=p0.x-p1.x,dy1=p0.y-p1.y,dx2=p2.x-p1.x,dy2=p2.y-p1.y;
    double len1=hypot(dx1,dy1),len2=hypot(dx2,dy2);
    if(!len1||!len2||!radius){CGPathAddLineToPoint(value,NULL,p1.x,p1.y);return;}
    dx1/=len1;dy1/=len1;dx2/=len2;dy2/=len2;
    double cosine=dx1*dx2+dy1*dy2,sine=dx1*dy2-dy1*dx2;
    if(fabs(sine)<1e-12){CGPathAddLineToPoint(value,NULL,p1.x,p1.y);return;}
    double half=atan2(fabs(sine),fmax(-1,fmin(1,cosine)))/2,distance=radius/tan(half);
    CGPoint t1={p1.x+dx1*distance,p1.y+dy1*distance},t2={p1.x+dx2*distance,p1.y+dy2*distance};
    double bx=dx1+dx2,by=dy1+dy2,bl=hypot(bx,by);
    if(!bl){CGPathAddLineToPoint(value,NULL,p1.x,p1.y);return;}
    double centerDistance=radius/sin(half);
    CGPoint center={p1.x+bx/bl*centerDistance,p1.y+by/bl*centerDistance};
    double start=atan2(t1.y-center.y,t1.x-center.x),end=atan2(t2.y-center.y,t2.x-center.x);
    CGPathAddLineToPoint(value,NULL,t1.x,t1.y);
    CGPathAddArc(value,NULL,center.x,center.y,radius,start,end,sine<0);
}
void CGPathApply(CGPathRef value,void *info,CGPathApplierFunction callback) {
    if(![(id)value isKindOfClass:MineCGPath.class] || !callback)return;
    MineCGPath *path=[(id)value retain];
    @try {
        for(uint32_t i=0;i<path->count;i++) {
            const struct mine_font_path_element *source=path->elements+i;
            unsigned n=elementPoints(source->operation);CGPoint points[3];
            for(unsigned j=0;j<n;j++)points[j]=(CGPoint){source->x[j],source->y[j]};
            CGPathElement element={(CGPathElementType)source->operation,n?points:NULL};
            callback(info,&element);
        }
    } @finally { [path release]; }
}

static void applyPathBlock(void *context, const CGPathElement *element) {
    ((CGPathApplyBlock)context)(element);
}

void CGPathApplyWithBlock(CGPathRef path, CGPathApplyBlock __attribute__((noescape)) block) {
    if (block) CGPathApply(path, (void *)block, applyPathBlock);
}
