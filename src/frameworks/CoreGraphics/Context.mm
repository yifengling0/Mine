/* SPDX-License-Identifier: MIT -- independent bitmap context, shared Mine path math.
 * No AppKit classes, native display surfaces or replacement font engine. */
#import <Foundation/Foundation.h>
#import <CoreGraphics/CoreGraphics.h>
#import "MineContextInternal.h"
#import "MineColorInternal.h"
#import "MineImageInternal.h"
#import "MineFontInternal.h"
#import "MinePaintInternal.h"
#include "MineBitmapPaths.hpp"
#include "MinePathDifference.hpp"
#include <algorithm>
#include <array>
#include <cmath>
#include <memory>
#include <vector>
#include <limits>
#include <cstring>
#include <cstdlib>
#include <unicode/ucnv.h>
#include "MineProjective.h"
namespace {
using namespace mine::cgraster;
struct Color{double r=0,g=0,b=0,a=1;};
#include "BlendModes.hpp"
using OwnedSpace=std::shared_ptr<CGColorSpace>;
static OwnedSpace ownedSpace(CGColorSpaceRef space){return {CGColorSpaceRetain(space),CGColorSpaceRelease};}
struct OwnedFont {
 CGFontRef p=nullptr;
 OwnedFont()=default;
 explicit OwnedFont(CGFontRef f):p(f?CGFontRetain(f):nullptr){}
 OwnedFont(const OwnedFont&o):p(o.p?CGFontRetain(o.p):nullptr){}
 OwnedFont& operator=(const OwnedFont&o){CGFontRef n=o.p?CGFontRetain(o.p):nullptr;if(p)CGFontRelease(p);p=n;return *this;}
 ~OwnedFont(){if(p)CGFontRelease(p);}
};
// Masks use top-left bitmap coordinates. Small paths and clips must not
// allocate or scan a full window-sized buffer for each draw operation.
struct PixelBounds {
    size_t left, top, right, bottom;
    bool contains(size_t x, size_t y) const {
        return x >= left && x < right && y >= top && y < bottom;
    }
    PixelBounds intersect(PixelBounds other) const {
        PixelBounds result{std::max(left, other.left), std::max(top, other.top),
                           std::min(right, other.right), std::min(bottom, other.bottom)};
        if (result.left >= result.right || result.top >= result.bottom) return {};
        return result;
    }
};
template <typename T> struct PixelMask {
    PixelBounds bounds;
    std::vector<T> values;
    explicit PixelMask(PixelBounds area, T initial = {})
        : bounds(area), values((area.right-area.left)*(area.bottom-area.top), initial) {}
    T *row(size_t y) { return values.data()+(y-bounds.top)*(bounds.right-bounds.left); }
    const T *row(size_t y) const { return values.data()+(y-bounds.top)*(bounds.right-bounds.left); }
    T value(size_t x, size_t y) const {
        return bounds.contains(x, y) ? row(y)[x-bounds.left] : T{};
    }
};
using CoverageMask = PixelMask<float>;
struct ClipMask : PixelMask<uint8_t> {
    using PixelMask<uint8_t>::PixelMask;
    static std::shared_ptr<ClipMask> rectangle(PixelBounds area) {
        auto mask = std::make_shared<ClipMask>(PixelBounds{});
        mask->bounds = area;
        return mask;
    }
    uint8_t coverageAt(size_t x, size_t y) const {
        return values.empty() ? (bounds.contains(x,y) ? 255 : 0) : value(x,y);
    }
};
struct State {
 CGAffineTransform ctm={1,0,0,1,0,0},text={1,0,0,1,0,0};Color fill,stroke,shadow{0,0,0,0};
 CGFloat alpha=1,lineWidth=1,miter=10,blur=0,dashPhase=0,fontSize=0;CGSize offset={0,0};
 CGSize patternPhase={0,0};
 int join=0,cap=0,mode=0,quality=0;bool aa=true,smooth=true,subpixel=true,quantize=true;
 CGTextEncoding textEncoding=kCGEncodingFontSpecific;
 CGBlendMode blend=kCGBlendModeNormal;
 OwnedSpace fillSpace,strokeSpace;
 std::shared_ptr<CGColor> fillPattern,strokePattern;
 OwnedFont font;
 std::vector<double> dash;
 std::shared_ptr<ClipMask> clip;
};
static void invalid(NSString*s){[[NSException exceptionWithName:NSInvalidArgumentException reason:s userInfo:nil]raise];}
static void finite(double x){if(!std::isfinite(x))invalid(@"CoreGraphics bitmap state must be finite");}
static void matrix(CGAffineTransform m){for(double x:{m.a,m.b,m.c,m.d,m.tx,m.ty})finite(x);}
static Color rgba(double r,double g,double b,double a){finite(r);finite(g);finite(b);finite(a);return{std::clamp(r,0.,1.),std::clamp(g,0.,1.),std::clamp(b,0.,1.),std::clamp(a,0.,1.)};}
static Color fromColor(CGColorRef color,CGColorSpaceRef target) {
 const CGFloat *p=CGColorGetComponents(color);size_t count=CGColorGetNumberOfComponents(color);
 if(!p || (count!=2 && count!=4))invalid(@"Bitmap drawing requires a genuine RGB or gray CGColor");
 double input[3]={p[0],p[count==2?0:1],p[count==2?0:2]},output[3];
 if(!target)return rgba(input[0],input[1],input[2],p[count-1]);
 if(!mine_cgcolor_convert_rgb(CGColorGetColorSpace(color),target,kCGRenderingIntentDefault,input,output))
     invalid(@"The bitmap color spaces do not support this conversion");
 return rgba(output[0],output[1],output[2],p[count-1]);
}
static CGAffineTransform compose(CGAffineTransform a,CGAffineTransform b){return{a.a*b.a+a.c*b.b,a.b*b.a+a.d*b.b,a.a*b.c+a.c*b.d,a.b*b.c+a.d*b.d,a.a*b.tx+a.c*b.ty+a.tx,a.b*b.tx+a.d*b.ty+a.ty};}
static CGPoint point(CGAffineTransform m,CGPoint p){return{m.a*p.x+m.c*p.y+m.tx,m.b*p.x+m.d*p.y+m.ty};}
struct PathBuilder {std::vector<Element>elements;CGPoint current{},head{};};
static void add(void*raw,const CGPathElement*e){auto*p=(PathBuilder*)raw;Element a{};if(e->type==kCGPathElementMoveToPoint){a.kind=Move;a.p[0]=p->head=p->current=e->points[0];}else if(e->type==kCGPathElementAddLineToPoint){a.kind=Line;a.p[0]=p->current=e->points[0];}else if(e->type==kCGPathElementAddQuadCurveToPoint){a.kind=Cubic;CGPoint c=e->points[0],end=e->points[1];a.p[0]={p->current.x+(c.x-p->current.x)*2/3,p->current.y+(c.y-p->current.y)*2/3};a.p[1]={end.x+(c.x-end.x)*2/3,end.y+(c.y-end.y)*2/3};a.p[2]=p->current=end;}else if(e->type==kCGPathElementAddCurveToPoint){a.kind=Cubic;std::copy(e->points,e->points+3,a.p);p->current=a.p[2];}else{a.kind=Close;p->current=p->head;}p->elements.push_back(a);}
static Contours contours(CGPathRef path,double tolerance){PathBuilder p;CGPathApply(path,&p,add);return flatten(p.elements,tolerance);}
struct TransparencyLayer {
    PixelMask<uint32_t> pixels;
    std::shared_ptr<ClipMask> clip;
    size_t stackDepth;
    CGFloat alpha, blur;
    CGSize offset;
    Color shadow;
    CGBlendMode blend;
};
}
@interface MineCGContext:NSObject {@public
 void*data;size_t width,height,row,pixelBytes;CGColorSpaceRef space;CGBitmapInfo info;bool owned,little,first,premul,hasAlpha,gray,onlyAlpha;
 CGBitmapContextReleaseDataCallback callback;void*callbackInfo;CGMutablePathRef currentPath;
 MineCGBitmapAccess bitmapAccess;
 MineCGSolidRectangle solidRectangle;
 void *drawingOwner;
 State state;std::vector<State>stack;std::vector<TransparencyLayer>layers;bool allowAA,allowSmooth,allowSubpixel,allowQuantize;
}
@end
@implementation MineCGContext
- (void)dealloc{CGPathRelease(currentPath);if(callback)callback(callbackInfo,data);else if(owned)free(data);CGColorSpaceRelease(space);[super dealloc];}
@end
namespace {
static MineCGContext*ctx(CGContextRef p){return [(id)p isKindOfClass:MineCGContext.class]?(MineCGContext*)p:nil;}
static MineCGContext*required(CGContextRef p){MineCGContext*c=ctx(p);if(!c)invalid(@"A Mine bitmap CGContext is required");return c;}
static void bitmapAccess(MineCGContext *context, const char *operation) {
    if (context->bitmapAccess) context->bitmapAccess(context->drawingOwner, operation);
}
static uint8_t byte(double value) {
    return (uint8_t)std::lround(std::clamp(value, 0., 1.) * 255);
}
static Color unpackRGBA(uint32_t value) {
    return {(value & 255) / 255., ((value >> 8) & 255) / 255.,
            ((value >> 16) & 255) / 255., (value >> 24) / 255.};
}
static Color readPixel(MineCGContext*c,size_t x,size_t y){if(!c->layers.empty())return unpackRGBA(c->layers.back().pixels.value(x,y));const uint8_t*p=(const uint8_t*)c->data+y*c->row+x*c->pixelBytes;uint8_t v[4];for(size_t i=0;i<c->pixelBytes;i++)v[i]=p[c->little?c->pixelBytes-1-i:i];if(c->onlyAlpha)return{0,0,0,v[0]/255.};size_t start=c->first?1:0;double a=c->hasAlpha?v[c->first?0:c->pixelBytes-1]/255.:1;double r=v[start]/255.,g=c->gray?r:v[start+1]/255.,b=c->gray?r:v[start+2]/255.;if(!c->premul){r*=a;g*=a;b*=a;}return{r,g,b,a};}
static void writePixel(MineCGContext*c,size_t x,size_t y,Color color){if(!c->layers.empty()){
    auto &pixels = c->layers.back().pixels;
    if (!pixels.bounds.contains(x,y)) return;
    pixels.row(y)[x-pixels.bounds.left] = uint32_t(byte(color.r))|(uint32_t(byte(color.g))<<8)|(uint32_t(byte(color.b))<<16)|(uint32_t(byte(color.a))<<24);return;}uint8_t*p=(uint8_t*)c->data+y*c->row+x*c->pixelBytes;uint8_t v[4]={0};if(c->onlyAlpha){p[0]=byte(color.a);return;}size_t start=c->first?1:0;double r=color.r,g=color.g,b=color.b;if(!c->premul&&color.a>0){r/=color.a;g/=color.a;b/=color.a;}if(c->gray)v[start]=byte(.2126*r+.7152*g+.0722*b);else{v[start]=byte(r);v[start+1]=byte(g);v[start+2]=byte(b);}if(c->pixelBytes>(c->gray?1:3))v[c->first?0:c->pixelBytes-1]=c->hasAlpha?byte(color.a):255;for(size_t i=0;i<c->pixelBytes;i++)p[c->little?c->pixelBytes-1-i:i]=v[i];}
template <typename Paint>
static void compositeMask(MineCGContext *c, const CoverageMask &mask, Paint paint) {
    const auto &clip = c->state.clip;
    PixelBounds area = clip ? mask.bounds.intersect(clip->bounds) : mask.bounds;
    if (area.left == area.right || area.top == area.bottom) return;
    if (c->layers.empty()) bitmapAccess(c, "CoreGraphics raster compositing");
    for (size_t y = area.top; y < area.bottom; ++y) {
        const float *coverageRow = mask.row(y);
        const uint8_t *clipRow = clip && !clip->values.empty() ? clip->row(y) : nullptr;
        for (size_t x = area.left; x < area.right; ++x) {
            double covered = coverageRow[x-mask.bounds.left];
            if (clipRow) covered *= clipRow[x-clip->bounds.left] / 255.;
            if (covered) paint(x, y, covered);
        }
    }
}
static void composite(MineCGContext *c, const CoverageMask &mask, Color ink, bool clear = false) {
    double alpha = ink.a*c->state.alpha;
    Color source{ink.r*alpha, ink.g*alpha, ink.b*alpha, alpha};
    CGBlendMode mode = clear ? kCGBlendModeClear : c->state.blend;
    compositeMask(c, mask, [&](size_t x, size_t y, double covered) {
        writePixel(c, x, y, blended(source, readPixel(c,x,y), mode, covered));
    });
}
static CoverageMask coverage(MineCGContext *c, const Contours &path,
                             CGAffineTransform transform, bool evenOdd = false) {
    Box box;
    auto segments = edges(path, transform, box);
    if (!box.initialized) return CoverageMask(PixelBounds{});
    double x0 = std::max(0., std::floor(box.x0));
    double x1 = std::min((double)c->width, std::ceil(box.x1));
    double y0 = std::max(0., std::floor(box.y0));
    double y1 = std::min((double)c->height, std::ceil(box.y1));
    if (x1 <= x0 || y1 <= y0) return CoverageMask(PixelBounds{});
    int lo = (int)x0, hi = (int)x1, bottom = (int)y0, top = (int)y1;
    CoverageMask mask({size_t(lo), c->height-top, size_t(hi), c->height-bottom});
    bool aa = c->allowAA && c->state.aa;
    unsigned samples = aa ? 4 : 1;
    std::vector<double> alpha(hi-lo);
    std::vector<std::pair<double,int>> hits;
    for (int y = bottom; y < top; ++y) {
        std::fill(alpha.begin(), alpha.end(), 0);
        for (unsigned sub = 0; sub < samples; ++sub) {
            double sy = y+(sub+.5)/samples;
            hits.clear();
            for (const Edge &edge : segments)
                if (edge.lo.y <= sy && sy < edge.hi.y)
                    hits.emplace_back(hit(edge,sy), edge.direction);
            std::sort(hits.begin(), hits.end());
            int winding = 0;
            double last = lo;
            for (const auto &crossing : hits) {
                if (evenOdd ? (winding&1) : winding) {
                    double a = std::max(last, (double)lo), b = std::min(crossing.first, (double)hi);
                    if (a < b)
                        for (int x = (int)std::floor(a); x < (int)std::ceil(b); ++x)
                            alpha[x-lo] += aa ? std::min(b,x+1.)-std::max(a,(double)x)
                                              : ((x+.5>=a && x+.5<b) ? 1 : 0);
                }
                last = crossing.first;
                winding += crossing.second;
            }
        }
        float *row = mask.row(c->height-1-y);
        for (int x = lo; x < hi; ++x) row[x-lo] = std::clamp(alpha[x-lo]/samples, 0., 1.);
    }
    return mask;
}
static CoverageMask shadowMask(MineCGContext *c, const CoverageMask &source) {
    double dx=c->state.ctm.a*c->state.offset.width+c->state.ctm.c*c->state.offset.height;
    double dy=c->state.ctm.b*c->state.offset.width+c->state.ctm.d*c->state.offset.height;
    CoverageMask shifted({0,0,c->width,c->height});
    for (size_t y=0; y<c->height; ++y) for (size_t x=0; x<c->width; ++x) {
        double sx=x-dx, sy=y+dy;
        int ix=(int)std::floor(sx), iy=(int)std::floor(sy);
        double fx=sx-ix, fy=sy-iy;
        for (int j=0; j<2; ++j) for (int i=0; i<2; ++i)
            shifted.row(y)[x] += source.value(ix+i,iy+j)*(i?fx:1-fx)*(j?fy:1-fy);
    }
    double scale=std::max(std::hypot(c->state.ctm.a,c->state.ctm.b),std::hypot(c->state.ctm.c,c->state.ctm.d));
    double sigma=c->state.blur*scale/2;
    if (sigma==0) return shifted;
    if (!std::isfinite(sigma)||sigma>std::max(c->width,c->height)*4)
        invalid(@"CoreGraphics shadow blur is outside this bitmap's finite support");
    int radius=(int)std::ceil(sigma*3);
    std::vector<double> kernel(radius*2+1);
    double sum=0;
    for (int i=-radius; i<=radius; ++i) {
        double value=std::exp(-i*(double)i/(2*sigma*sigma));
        kernel[i+radius]=value;
        sum+=value;
    }
    for (double &value : kernel) value/=sum;
    CoverageMask tmp(shifted.bounds), out(shifted.bounds);
    for (size_t y=0; y<c->height; ++y) for (size_t x=0; x<c->width; ++x)
        for (int i=-radius; i<=radius; ++i) tmp.row(y)[x]+=shifted.value(x+i,y)*kernel[i+radius];
    for (size_t y=0; y<c->height; ++y) for (size_t x=0; x<c->width; ++x)
        for (int i=-radius; i<=radius; ++i) out.row(y)[x]+=tmp.value(x,y+i)*kernel[i+radius];
    return out;
}
static void paint(MineCGContext *c, const CoverageMask &mask, Color ink, bool clear = false) {
    if (!clear && c->state.shadow.a > 0) {
        auto shadow = shadowMask(c, mask);
        Color color = c->state.shadow;
        color.a *= ink.a;
        composite(c, shadow, color);
    }
    composite(c, mask, ink, clear);
}
template <typename Sample>
static void paintSamples(MineCGContext *c, const CoverageMask &mask, Sample sample) {
    if (c->state.shadow.a > 0) {
        CoverageMask alpha(mask.bounds);
        for (size_t y = mask.bounds.top; y < mask.bounds.bottom; ++y)
            for (size_t x = mask.bounds.left; x < mask.bounds.right; ++x) {
                size_t offset = x-mask.bounds.left;
                if (auto covered = mask.row(y)[offset])
                    alpha.row(y)[offset] = covered * sample(x,y).a;
            }
        auto shadow = shadowMask(c, alpha);
        composite(c, shadow, c->state.shadow);
    }
    const double alpha = c->state.alpha;
    compositeMask(c, mask, [&](size_t x, size_t y, double covered) {
        Color ink = sample(x,y);
        writePixel(c,x,y,blended({ink.r*alpha,ink.g*alpha,ink.b*alpha,ink.a*alpha},
                                 readPixel(c,x,y),c->state.blend,covered));
    });
}
static void paintInk(MineCGContext *context, const CoverageMask &mask, bool stroke) {
    auto pattern = stroke ? context->state.strokePattern : context->state.fillPattern;
    if (!pattern) {
        paint(context, mask, stroke ? context->state.stroke : context->state.fill);
        return;
    }
    MinePatternCell cell;
    if (!mine_cgpattern_cell(CGColorGetPattern(pattern.get()), &cell)) return;
    CGAffineTransform transform = cell.transform;
    transform.tx += context->state.patternPhase.width;
    transform.ty += context->state.patternPhase.height;
    double scaleX = std::hypot(transform.a, transform.b), scaleY = std::hypot(transform.c, transform.d);
    double width = std::ceil(scaleX * cell.bounds.size.width);
    double height = std::ceil(scaleY * cell.bounds.size.height);
    if (!(width >= 1 && height >= 1 && width <= 4096 && height <= 4096)) return;
    CGColorSpaceRef colorSpace = context->space ? CGColorSpaceRetain(context->space) : CGColorSpaceCreateDeviceRGB();
    OwnedSpace space(colorSpace, CGColorSpaceRelease);
    CGColorSpaceRef tileSpace = cell.colored ? space.get() : nullptr;
    auto format = cell.colored ? kCGImageAlphaPremultipliedLast : kCGImageAlphaOnly;
    CGContextRef tile = CGBitmapContextCreate(NULL, (size_t)width, (size_t)height, 8, 0, tileSpace, format);
    if (!tile) return;
    std::unique_ptr<CGContext, decltype(&CGContextRelease)> scopedTile(tile, CGContextRelease);
    CGContextScaleCTM(tile, width / cell.bounds.size.width, height / cell.bounds.size.height);
    CGContextTranslateCTM(tile, -cell.bounds.origin.x, -cell.bounds.origin.y);
    cell.draw(cell.info, tile);
    Color tint{0,0,0,1};
    const CGFloat *components = CGColorGetComponents(pattern.get());
    double alpha = std::clamp(CGColorGetAlpha(pattern.get()), 0., 1.);
    if (!cell.colored) {
        auto base = mine_cgcolor_pattern_base(CGColorGetColorSpace(pattern.get()));
        CGColorRef color = CGColorCreate(base, components);
        if (!color) return;
        std::unique_ptr<CGColor, decltype(&CGColorRelease)> scopedColor(color, CGColorRelease);
        tint = fromColor(color, space.get());
    }
    CGAffineTransform inverse = CGAffineTransformInvert(transform);
    auto tileContext = ctx(tile);
    auto sample = [&](size_t x, size_t y) {
        CGPoint location = point(inverse, {x + .5, context->height - y - .5});
        double rx = location.x - cell.bounds.origin.x;
        double ry = location.y - cell.bounds.origin.y;
        rx -= std::floor(rx/cell.xStep)*cell.xStep;
        ry -= std::floor(ry/cell.yStep)*cell.yStep;
        if (rx >= cell.bounds.size.width || ry >= cell.bounds.size.height) return Color{0,0,0,0};
        size_t tx = std::min(tileContext->width-1, (size_t)(rx / cell.bounds.size.width * width));
        size_t ty = std::min(tileContext->height-1, (size_t)(ry / cell.bounds.size.height * height));
        Color value = readPixel(tileContext, tx, tileContext->height-1-ty);
        if (cell.colored) return Color{value.r*alpha,value.g*alpha,value.b*alpha,value.a*alpha};
        double a = value.a * alpha;
        return Color{tint.r*a,tint.g*a,tint.b*a,a};
    };
    paintSamples(context, mask, sample);
}
struct Stroked {Contours path;CGAffineTransform matrix;};
static Stroked strokeOutline(const Contours&shape,CGAffineTransform m,const State&state,double tolerance){
 Contours work=state.dash.empty()?shape:dashed(shape,state.dash,state.dashPhase);
 if(state.lineWidth==0){Contours device=work;for(auto&c:device)for(auto&p:c.points)p=point(m,p);return{mine::cgraster::stroke(device,1,state.cap,state.join,state.miter,tolerance),{1,0,0,1,0,0}};}
 double scale=std::max(std::hypot(m.a,m.b),std::hypot(m.c,m.d));return{mine::cgraster::stroke(work,state.lineWidth,state.cap,state.join,state.miter,tolerance/std::max(scale,.001)),m};
}
static CGAffineTransform textTransform(MineCGContext*c){CGAffineTransform text=c->state.text;if(!c->allowSubpixel||!c->state.subpixel){CGPoint p=point(c->state.ctm,{text.tx,text.ty});p.x=std::round(p.x);p.y=std::round(p.y);CGAffineTransform inverse=CGAffineTransformInvert(c->state.ctm);CGPoint origin=point(inverse,p);text.tx=origin.x;text.ty=origin.y;}else if(c->allowQuantize&&c->state.quantize){CGPoint p=point(c->state.ctm,{text.tx,text.ty});p.x=std::round(p.x*4)/4;p.y=std::round(p.y*4)/4;CGAffineTransform inverse=CGAffineTransformInvert(c->state.ctm);CGPoint origin=point(inverse,p);text.tx=origin.x;text.ty=origin.y;}return compose(c->state.ctm,text);}
}
uint32_t mine_cg_blend_pixels(uint32_t source, uint32_t backdrop, CGBlendMode mode, uint8_t coverage) {
    auto unpack = [](uint32_t p) {
        return Color{((p >> 16) & 255) / 255., ((p >> 8) & 255) / 255., (p & 255) / 255., (p >> 24) / 255.};
    };
    Color result = blended(unpack(source), unpack(backdrop), mode, coverage / 255.);
    return (uint32_t(byte(result.a)) << 24) | (uint32_t(byte(result.r)) << 16) |
           (uint32_t(byte(result.g)) << 8) | byte(result.b);
}
CGContextRef CGBitmapContextCreateWithData(void*data,size_t width,size_t height,size_t bits,size_t row,CGColorSpaceRef space,CGBitmapInfo info,CGBitmapContextReleaseDataCallback callback,void*user){if(!width||!height||width>INT32_MAX||height>INT32_MAX||bits!=8||(info&~(kCGBitmapAlphaInfoMask|kCGBitmapByteOrderMask)))return NULL;CGColorSpaceModel model=space?CGColorSpaceGetModel(space):kCGColorSpaceModelUnknown;unsigned alpha=info&kCGBitmapAlphaInfoMask,order=info&kCGBitmapByteOrderMask;bool only=alpha==kCGImageAlphaOnly;if(only&&space)return NULL;if(!only&&model!=kCGColorSpaceModelRGB&&model!=kCGColorSpaceModelMonochrome)return NULL;if(alpha>7||(!only&&alpha==0&&model==kCGColorSpaceModelRGB))return NULL;size_t bytes=only?1:(model==kCGColorSpaceModelRGB?3:1)+(alpha!=0);if(order&&!(bytes==4&&(order==kCGBitmapByteOrder32Little||order==kCGBitmapByteOrder32Big))&&!(bytes==2&&(order==kCGBitmapByteOrder16Little||order==kCGBitmapByteOrder16Big)))return NULL;if(width>SIZE_MAX/bytes)return NULL;if(!row)row=width*bytes;if(row<width*bytes||height>SIZE_MAX/row||height>SIZE_MAX/width||(!data&&callback))return NULL;MineCGContext*c=[MineCGContext new];c->width=width;c->height=height;c->row=row;c->pixelBytes=bytes;c->info=info;c->space=CGColorSpaceRetain(space);c->little=order==kCGBitmapByteOrder32Little||order==kCGBitmapByteOrder16Little;c->first=alpha==2||alpha==4||alpha==6;c->hasAlpha=alpha>=1&&alpha<=4;c->premul=alpha==1||alpha==2;c->gray=model==kCGColorSpaceModelMonochrome;c->onlyAlpha=only;c->owned=!data;c->data=data?:calloc(height,row);if(!c->data){[c release];return NULL;}c->callback=callback;c->callbackInfo=user;c->allowAA=c->allowSmooth=c->allowSubpixel=c->allowQuantize=true;return(CGContextRef)c;}
CGContextRef CGBitmapContextCreate(void*p,size_t w,size_t h,size_t bits,size_t row,CGColorSpaceRef space,CGBitmapInfo info){return CGBitmapContextCreateWithData(p,w,h,bits,row,space,info,NULL,NULL);}
CGContextRef CGContextRetain(CGContextRef c){return(CGContextRef)[(id)c retain];}void CGContextRelease(CGContextRef c){[(id)c release];}
void *CGBitmapContextGetData(CGContextRef reference) {
    MineCGContext *context = ctx(reference);
    if (!context) return NULL;
    bitmapAccess(context, "CGBitmapContextGetData");
    return context->data;
}
size_t CGBitmapContextGetWidth(CGContextRef c){return ctx(c)?ctx(c)->width:0;}size_t CGBitmapContextGetHeight(CGContextRef c){return ctx(c)?ctx(c)->height:0;}size_t CGBitmapContextGetBitsPerComponent(CGContextRef c){return ctx(c)?8:0;}size_t CGBitmapContextGetBitsPerPixel(CGContextRef c){return ctx(c)?ctx(c)->pixelBytes*8:0;}size_t CGBitmapContextGetBytesPerRow(CGContextRef c){return ctx(c)?ctx(c)->row:0;}CGColorSpaceRef CGBitmapContextGetColorSpace(CGContextRef c){return ctx(c)?ctx(c)->space:NULL;}CGImageAlphaInfo CGBitmapContextGetAlphaInfo(CGContextRef c){return ctx(c)?ctx(c)->info&kCGBitmapAlphaInfoMask:0;}CGBitmapInfo CGBitmapContextGetBitmapInfo(CGContextRef c){return ctx(c)?ctx(c)->info:0;}
static void releaseImage(void*info,const void*bytes,size_t size){(void)info;(void)size;free((void*)bytes);}
CGImageRef CGBitmapContextCreateImage(CGContextRef ref){MineCGContext*c=ctx(ref);if(!c||c->onlyAlpha)return NULL;bitmapAccess(c,"CGBitmapContextCreateImage");size_t n=c->row*c->height;void*p=malloc(n);if(!p)return NULL;memcpy(p,c->data,n);CGDataProviderRef provider=CGDataProviderCreateWithData(NULL,p,n,releaseImage);if(!provider){free(p);return NULL;}CGImageRef image=CGImageCreate(c->width,c->height,8,c->pixelBytes*8,c->row,c->space,c->info,provider,NULL,false,kCGRenderingIntentDefault);CGDataProviderRelease(provider);return image;}
void CGContextSaveGState(CGContextRef r){MineCGContext*c=required(r);c->stack.push_back(c->state);}void CGContextRestoreGState(CGContextRef r){MineCGContext*c=required(r);if(c->stack.empty())invalid(@"CoreGraphics state stack underflow");c->state=c->stack.back();c->stack.pop_back();}
void CGContextSetRGBFillColor(CGContextRef r,CGFloat red,CGFloat green,CGFloat blue,CGFloat alpha) {
 CGColorSpaceRef source=CGColorSpaceCreateDeviceRGB();
 CGFloat values[4]={red,green,blue,alpha};CGColorRef color=CGColorCreate(source,values);
 if(!color){CGColorSpaceRelease(source);invalid(@"CoreGraphics bitmap state must be finite");}
 @try{CGContextSetFillColorWithColor(r,color);} @finally{CGColorRelease(color);CGColorSpaceRelease(source);}
}
void CGContextSetRGBStrokeColor(CGContextRef r,CGFloat red,CGFloat green,CGFloat blue,CGFloat alpha) {
 CGColorSpaceRef source=CGColorSpaceCreateDeviceRGB();
 CGFloat values[4]={red,green,blue,alpha};CGColorRef color=CGColorCreate(source,values);
 if(!color){CGColorSpaceRelease(source);invalid(@"CoreGraphics bitmap state must be finite");}
 @try{CGContextSetStrokeColorWithColor(r,color);} @finally{CGColorRelease(color);CGColorSpaceRelease(source);}
}
void CGContextSetGrayFillColor(CGContextRef r,CGFloat v,CGFloat a){CGColorRef col=CGColorCreateGenericGray(v,a);if(col){CGContextSetFillColorWithColor(r,col);CGColorRelease(col);}}
void CGContextSetBlendMode(CGContextRef r,CGBlendMode mode){
 if(mode>=kCGBlendModeNormal && mode<=kCGBlendModePlusLighter)required(r)->state.blend=mode;
}
static void setSpace(CGContextRef r,CGColorSpaceRef s,bool stroke){
 auto *ctx=required(r);
 if(!s)return;
 auto &space=stroke?ctx->state.strokeSpace:ctx->state.fillSpace;
 auto &color=stroke?ctx->state.stroke:ctx->state.fill;
 space=ownedSpace(s);color={0,0,0,1};
 (stroke ? ctx->state.strokePattern : ctx->state.fillPattern).reset();
}
void CGContextSetFillColorSpace(CGContextRef r,CGColorSpaceRef s){setSpace(r,s,false);}
void CGContextSetStrokeColorSpace(CGContextRef r,CGColorSpaceRef s){setSpace(r,s,true);}
static void setColor(CGContextRef r,CGColorRef value,bool stroke){
 auto *ctx=required(r);
 if(!value)return;
 auto &space=stroke?ctx->state.strokeSpace:ctx->state.fillSpace;
 auto &color=stroke?ctx->state.stroke:ctx->state.fill;
 auto &pattern=stroke?ctx->state.strokePattern:ctx->state.fillPattern;
 if (CGColorGetPattern(value))
     pattern = {CGColorRetain(value), CGColorRelease};
 else {
     color = fromColor(value, ctx->space);
     pattern.reset();
 }
 space = ownedSpace(CGColorGetColorSpace(value));
}
void CGContextSetFillColorWithColor(CGContextRef r,CGColorRef v){setColor(r,v,false);}
void CGContextSetStrokeColorWithColor(CGContextRef r,CGColorRef v){setColor(r,v,true);}
static void setComponents(CGContextRef r,const CGFloat *values,bool stroke){
 if(!values)return;
 auto *ctx=required(r);auto &selected=stroke?ctx->state.strokeSpace:ctx->state.fillSpace;
 CGColorSpaceRef space=selected?CGColorSpaceRetain(selected.get()):CGColorSpaceCreateDeviceGray();
 CGColorRef color=CGColorCreate(space,values);CGColorSpaceRelease(space);
 if(color){setColor(r,color,stroke);CGColorRelease(color);}
}
void CGContextSetFillColor(CGContextRef r,const CGFloat *v){setComponents(r,v,false);}
void CGContextSetStrokeColor(CGContextRef r,const CGFloat *v){setComponents(r,v,true);}
static void setPattern(CGContextRef reference, CGPatternRef pattern, const CGFloat *components, bool stroke) {
    auto context = required(reference);
    auto &space = stroke ? context->state.strokeSpace : context->state.fillSpace;
    if (!space) return;
    CGColorRef color = CGColorCreateWithPattern(space.get(), pattern, components);
    if (!color) return;
    setColor(reference, color, stroke);
    CGColorRelease(color);
}
void CGContextSetFillPattern(CGContextRef context, CGPatternRef pattern, const CGFloat *components) {
    setPattern(context, pattern, components, false);
}
void CGContextSetStrokePattern(CGContextRef context, CGPatternRef pattern, const CGFloat *components) {
    setPattern(context, pattern, components, true);
}
void CGContextSetPatternPhase(CGContextRef context, CGSize phase) {
    finite(phase.width);
    finite(phase.height);
    required(context)->state.patternPhase = phase;
}
void CGContextSetAlpha(CGContextRef r,CGFloat x){finite(x);required(r)->state.alpha=std::clamp((double)x,0.,1.);}
CGFloat mine_cgcontext_alpha(CGContextRef r){return required(r)->state.alpha;}
bool mine_cgcontext_has_layer(CGContextRef r){return !required(r)->layers.empty();}
void mine_cgcontext_set_drawing_callbacks(CGContextRef reference, MineCGBitmapAccess access,
                                          MineCGSolidRectangle rectangle, void *owner) {
    MineCGContext *context = ctx(reference);
    if (!context) return;
    context->bitmapAccess = access;
    context->solidRectangle = rectangle;
    context->drawingOwner = owner;
}

void CGContextSetLineWidth(CGContextRef r,CGFloat x){finite(x);if(x<0)invalid(@"Negative CoreGraphics line width");required(r)->state.lineWidth=x;}void CGContextSetLineJoin(CGContextRef r,CGLineJoin x){if(x<0||x>2)invalid(@"Unknown CoreGraphics line join");required(r)->state.join=x;}void CGContextSetLineCap(CGContextRef r,CGLineCap x){if(x<0||x>2)invalid(@"Unknown CoreGraphics line cap");required(r)->state.cap=x;}void CGContextSetMiterLimit(CGContextRef r,CGFloat x){finite(x);if(x<1)invalid(@"Invalid CoreGraphics miter limit");required(r)->state.miter=x;}
void CGContextSetShadowWithColor(CGContextRef r,CGSize offset,CGFloat blur,CGColorRef color){finite(offset.width);finite(offset.height);finite(blur);if(blur<0)invalid(@"Negative CoreGraphics shadow blur");MineCGContext*c=required(r);c->state.offset=offset;c->state.blur=blur;c->state.shadow=color?fromColor(color,c->space):Color{0,0,0,0};}
void CGContextSetShadow(CGContextRef context, CGSize offset, CGFloat blur) {
    CGColorRef color = CGColorCreateGenericGray(0, 1.0 / 3.0);
    @try { CGContextSetShadowWithColor(context, offset, blur, color); }
    @finally { CGColorRelease(color); }
}
void CGContextSetTextPosition(CGContextRef r,CGFloat x,CGFloat y){finite(x);finite(y);required(r)->state.text.tx=x;required(r)->state.text.ty=y;}CGPoint CGContextGetTextPosition(CGContextRef r){MineCGContext*c=required(r);return{c->state.text.tx,c->state.text.ty};}void CGContextSetTextMatrix(CGContextRef r,CGAffineTransform m){matrix(m);required(r)->state.text=m;}CGAffineTransform CGContextGetTextMatrix(CGContextRef r){return required(r)->state.text;}void CGContextSetTextDrawingMode(CGContextRef r,CGTextDrawingMode m){if(m<0||m>7)invalid(@"Unknown CoreGraphics text mode");required(r)->state.mode=m;}
void CGContextConcatCTM(CGContextRef r,CGAffineTransform m){matrix(m);MineCGContext*c=required(r);c->state.ctm=compose(c->state.ctm,m);}void CGContextTranslateCTM(CGContextRef r,CGFloat x,CGFloat y){CGContextConcatCTM(r,{1,0,0,1,x,y});}void CGContextScaleCTM(CGContextRef r,CGFloat x,CGFloat y){CGContextConcatCTM(r,{x,0,0,y,0,0});}void CGContextRotateCTM(CGContextRef r,CGFloat a){finite(a);CGContextConcatCTM(r,{cos(a),sin(a),-sin(a),cos(a),0,0});}CGAffineTransform CGContextGetCTM(CGContextRef r){return required(r)->state.ctm;}
#define ALLOW(Name,field) void CGContextSetAllows##Name(CGContextRef r,bool x){required(r)->field=x;}
ALLOW(Antialiasing,allowAA) ALLOW(FontSmoothing,allowSmooth) ALLOW(FontSubpixelPositioning,allowSubpixel) ALLOW(FontSubpixelQuantization,allowQuantize)
#define SHOULD(Name,field) void CGContextSetShould##Name(CGContextRef r,bool x){required(r)->state.field=x;}
SHOULD(Antialias,aa) SHOULD(SmoothFonts,smooth) SHOULD(SubpixelPositionFonts,subpixel) SHOULD(SubpixelQuantizeFonts,quantize)
void CGContextSetInterpolationQuality(CGContextRef r,CGInterpolationQuality q){if(q<0||q>4)invalid(@"Unknown CoreGraphics interpolation quality");required(r)->state.quality=q;}
extern "C" CGInterpolationQuality CGContextGetInterpolationQuality(CGContextRef r){return (CGInterpolationQuality)required(r)->state.quality;}
CGAffineTransform CGContextGetUserSpaceToDeviceSpaceTransform(CGContextRef context) {
    auto *bitmap = ctx(context);
    return bitmap ? bitmap->state.ctm : CGAffineTransformIdentity;
}
CGPoint CGContextConvertPointToDeviceSpace(CGContextRef context, CGPoint location) {
    return point(required(context)->state.ctm, location);
}
CGPoint CGContextConvertPointToUserSpace(CGContextRef context, CGPoint location) {
    return point(CGAffineTransformInvert(required(context)->state.ctm), location);
}
CGRect CGContextConvertRectToDeviceSpace(CGContextRef context, CGRect rect) {
    if (!context) return CGRectZero;
    return CGRectApplyAffineTransform(rect, CGContextGetUserSpaceToDeviceSpaceTransform(context));
}
CGRect CGContextConvertRectToUserSpace(CGContextRef context, CGRect rect) {
    if (!context) return CGRectZero;
    auto toDevice = CGContextGetUserSpaceToDeviceSpaceTransform(context);
    return CGRectApplyAffineTransform(rect, CGAffineTransformInvert(toDevice));
}
void CGContextFlush(CGContextRef context) {
    // Bitmap drawing is synchronous, so there is no deferred display work.
    (void)required(context);
}
void CGContextSynchronize(CGContextRef context) {
    // Supported bitmap contexts commit pixels during drawing. Flushing one
    // publishes all preceding operations before its next presentation.
    CGContextFlush(context);
}
static Contours rectangle(CGRect rect){for(double x:{rect.origin.x,rect.origin.y,rect.size.width,rect.size.height})finite(x);double x=CGRectGetMinX(rect),y=CGRectGetMinY(rect),X=CGRectGetMaxX(rect),Y=CGRectGetMaxY(rect);return{{{{x,y},{X,y},{X,Y},{x,Y}},true}};}
static Contours rectangleList(const CGRect *rects,size_t count) {
    Contours result;
    if(!rects)return result;
    result.reserve(count);
    for(size_t i=0;i<count;i++){
        auto shape=rectangle(rects[i]);
        if(!shape.empty())result.push_back(std::move(shape.front()));
    }
    return result;
}
static void intersectClip(MineCGContext *c,const Contours &shape,CGAffineTransform transform,bool evenOdd) {
    auto mask = coverage(c, shape, transform, evenOdd);
    const auto &previous = c->state.clip;
    auto area = previous ? mask.bounds.intersect(previous->bounds) : mask.bounds;
    auto clip = std::make_shared<ClipMask>(area);
    for (size_t y = area.top; y < area.bottom; ++y)
        for (size_t x = area.left; x < area.right; ++x)
            clip->row(y)[x-area.left] = std::lround(mask.value(x,y)*(previous ? previous->coverageAt(x,y) : 255));
    c->state.clip = std::move(clip);
}
CGRect CGContextGetClipBoundingBox(CGContextRef reference) {
    auto context = required(reference);
    CGRect device = CGRectMake(0, 0, context->width, context->height);
    if (auto clip = context->state.clip) {
        size_t left = context->width, top = context->height, right = 0, bottom = 0;
        if (clip->values.empty()) {
            left=clip->bounds.left; right=clip->bounds.right;
            top=clip->bounds.top; bottom=clip->bounds.bottom;
        } else for (size_t y = clip->bounds.top; y < clip->bounds.bottom; ++y)
            for (size_t x = clip->bounds.left; x < clip->bounds.right; ++x) {
                if (!clip->row(y)[x-clip->bounds.left]) continue;
                left = std::min(left, x);
                top = std::min(top, y);
                right = std::max(right, x+1);
                bottom = std::max(bottom, y+1);
            }
        if (left >= right || top >= bottom) return CGRectNull;
        device = CGRectMake(left, context->height-bottom, right-left, bottom-top);
    }
    return CGRectApplyAffineTransform(device, CGAffineTransformInvert(context->state.ctm));
}
static void beginLayer(MineCGContext *context, std::shared_ptr<ClipMask> newClip) {
    auto &state = context->state;
    PixelBounds area = newClip ? newClip->bounds : PixelBounds{0,0,context->width,context->height};
    context->layers.push_back({PixelMask<uint32_t>(area), state.clip, context->stack.size(),
                               state.alpha, state.blur, state.offset, state.shadow, state.blend});
    state.clip = std::move(newClip);
    state.alpha = 1;
    state.shadow = {0,0,0,0};
    state.blend = kCGBlendModeNormal;
}
void CGContextBeginTransparencyLayer(CGContextRef reference, CFDictionaryRef auxiliaryInfo) {
    (void)auxiliaryInfo;
    beginLayer(required(reference), nullptr);
}
void CGContextBeginTransparencyLayerWithRect(CGContextRef reference, CGRect bounds, CFDictionaryRef auxiliaryInfo) {
    (void)auxiliaryInfo;
    auto context = required(reference);
    auto mask = coverage(context, rectangle(bounds), context->state.ctm);
    auto clip = std::make_shared<ClipMask>(mask.bounds);
    std::transform(mask.values.begin(), mask.values.end(), clip->values.begin(), byte);
    beginLayer(context, std::move(clip));
}
void CGContextEndTransparencyLayer(CGContextRef reference) {
    auto context = required(reference);
    if (context->layers.empty()) invalid(@"CoreGraphics transparency layer stack underflow");
    TransparencyLayer layer = std::move(context->layers.back());
    context->layers.pop_back();
    auto &state = context->state;
    state.clip = std::move(layer.clip);
    state.alpha = layer.alpha;
    state.blur = layer.blur;
    state.offset = layer.offset;
    state.shadow = layer.shadow;
    state.blend = layer.blend;
    if (context->stack.size() > layer.stackDepth)
        context->stack.resize(layer.stackDepth);
    CoverageMask mask(layer.pixels.bounds, 1);
    if (state.shadow.a > 0 || state.blend != kCGBlendModeNormal)
        for (size_t index = 0; index < mask.values.size(); ++index)
            mask.values[index] = (layer.pixels.values[index] >> 24) ? 1 : 0;
    paintSamples(context, mask, [&](size_t x,size_t y) {
        return unpackRGBA(layer.pixels.value(x,y));
    });
}
// Match HSM's aligned solid rectangle semantics. All other fills retain the
// bitmap path's fractional coverage, pattern, blend and transparency rules.
static bool drawSolidDeviceRectangle(MineCGContext *context, CGRect rect) {
    const State &state = context->state;
    if (!context->solidRectangle || !context->layers.empty() || state.fillPattern ||
        state.shadow.a || state.fill.a != 1 || state.alpha != 1 ||
        (state.blend != kCGBlendModeNormal && state.blend != kCGBlendModeCopy) ||
        state.ctm.b || state.ctm.c || (state.clip && !state.clip->values.empty()) ||
        CGRectIsInfinite(rect) || CGRectIsNull(rect)) return false;

    CGRect device = CGRectApplyAffineTransform(rect, state.ctm);
    const double left = CGRectGetMinX(device), right = CGRectGetMaxX(device);
    const double bottom = CGRectGetMinY(device), top = CGRectGetMaxY(device);
    for (double edge : {left, right, bottom, top})
        if (!std::isfinite(edge) || std::floor(edge) != edge) return false;
    const double width = context->width, height = context->height;
    PixelBounds area{size_t(std::clamp(left, 0., width)), size_t(std::clamp(height-top, 0., height)),
                     size_t(std::clamp(right, 0., width)), size_t(std::clamp(height-bottom, 0., height))};
    if (state.clip) area = area.intersect(state.clip->bounds);
    if (area.left >= area.right || area.top >= area.bottom) return true;
    uint32_t argb = 0xff000000u | (uint32_t(byte(state.fill.r)) << 16) |
                    (uint32_t(byte(state.fill.g)) << 8) | byte(state.fill.b);
    return context->solidRectangle(context->drawingOwner,
        CGRectMake(area.left, area.top, area.right-area.left, area.bottom-area.top), argb);
}

void CGContextFillRects(CGContextRef r,const CGRect *rects,size_t count) {
    auto *c=required(r);
    if (count && rects && (count != 1 || !drawSolidDeviceRectangle(c, *rects)))
        paintInk(c, coverage(c, rectangleList(rects, count), c->state.ctm), false);
    CGContextBeginPath(r);
}
void CGContextFillRect(CGContextRef r,CGRect rect) {CGContextFillRects(r,&rect,1);}
void CGContextFillEllipseInRect(CGContextRef context, CGRect rect) {
    CGContextBeginPath(context);
    CGContextAddEllipseInRect(context, rect);
    CGContextFillPath(context);
}
void CGContextStrokeEllipseInRect(CGContextRef context, CGRect rect) {
    CGContextBeginPath(context);
    CGContextAddEllipseInRect(context, rect);
    CGContextStrokePath(context);
}
void CGContextClipToRects(CGContextRef r,const CGRect *rects,size_t count) {
    auto *c=required(r);
    const auto &m=c->state.ctm;
    if (count==1 && rects && m.b==0 && m.c==0 && !CGRectIsInfinite(*rects) &&
        !CGRectIsNull(*rects) && rects->size.width>0 && rects->size.height>0 &&
        (!c->state.clip || c->state.clip->values.empty())) {
        CGRect rect=CGRectApplyAffineTransform(*rects,m);
        double left=std::clamp(CGRectGetMinX(rect),0.,double(c->width));
        double right=std::clamp(CGRectGetMaxX(rect),0.,double(c->width));
        double low=std::clamp(CGRectGetMinY(rect),0.,double(c->height));
        double high=std::clamp(CGRectGetMaxY(rect),0.,double(c->height));
        if (floor(left)==left && floor(right)==right && floor(low)==low && floor(high)==high) {
            PixelBounds area{size_t(left),c->height-size_t(high),size_t(right),c->height-size_t(low)};
            if (c->state.clip) area=area.intersect(c->state.clip->bounds);
            c->state.clip=ClipMask::rectangle(area);
            CGContextBeginPath(r);
            return;
        }
    }
    Contours rectangles;
    if (rects) {
        rectangles.reserve(count);
        for (size_t i = 0; i < count; ++i) {
            if (CGRectIsInfinite(rects[i])) {
                CGContextBeginPath(r);
                return;
            }
            if (CGRectIsNull(rects[i])) continue;
            auto shape = rectangle(rects[i]);
            rectangles.push_back(std::move(shape.front()));
        }
    }
    intersectClip(c,rectangles,c->state.ctm,false);
    CGContextBeginPath(r);
}
void CGContextClipToRect(CGContextRef r,CGRect rect) {CGContextClipToRects(r,&rect,1);}
void CGContextResetClip(CGContextRef r) { required(r)->state.clip.reset(); }
void CGContextClearRect(CGContextRef r,CGRect rect){MineCGContext*c=required(r);auto mask=coverage(c,rectangle(rect),c->state.ctm);paint(c,mask,{},true);}
bool CGContextIsPathEmpty(CGContextRef reference) {
    auto path = required(reference)->currentPath;
    return !path || CGPathIsEmpty(path);
}
void CGContextBeginPath(CGContextRef r) {
 MineCGContext *c=required(r);CGPathRelease(c->currentPath);c->currentPath=NULL;
}
void CGContextAddRect(CGContextRef r,CGRect rect) {
 MineCGContext *c=required(r);
 rectangle(rect);
 if(!c->currentPath)c->currentPath=CGPathCreateMutable();
 CGPathAddRect(c->currentPath,&c->state.ctm,rect);
}
static CGMutablePathRef currentPath(MineCGContext *c) {
 if(!c->currentPath)c->currentPath=CGPathCreateMutable();
 return c->currentPath;
}
void CGContextAddLines(CGContextRef r,const CGPoint *points,size_t count) {
    auto *c=required(r);
    if(count && points)CGPathAddLines(currentPath(c),&c->state.ctm,points,count);
}
void CGContextAddRects(CGContextRef r,const CGRect *rects,size_t count) {
    auto *c=required(r);
    if(count && rects)CGPathAddRects(currentPath(c),&c->state.ctm,rects,count);
}
void CGContextAddArc(CGContextRef r,CGFloat x,CGFloat y,CGFloat radius,CGFloat start,CGFloat end,int clockwise) {
    auto *c=required(r);
    CGPathAddArc(currentPath(c),&c->state.ctm,x,y,radius,start,end,clockwise!=0);
}
void CGContextAddArcToPoint(CGContextRef r,CGFloat x1,CGFloat y1,CGFloat x2,CGFloat y2,CGFloat radius) {
    auto *c=required(r);
    CGPathAddArcToPoint(currentPath(c),&c->state.ctm,x1,y1,x2,y2,radius);
}
void CGContextSetLineDash(CGContextRef r,CGFloat phase,const CGFloat *lengths,size_t count) {
    finite(phase);
    auto *c=required(r);
    if((count&&!lengths)||phase<0)invalid(@"Invalid CoreGraphics line dash");
    c->state.dashPhase=phase;
    c->state.dash.clear();
    for(size_t i=0;i<count;++i){finite(lengths[i]);if(lengths[i]<0)invalid(@"Negative CoreGraphics dash length");c->state.dash.push_back(lengths[i]);}
}
void CGContextStrokeLineSegments(CGContextRef r,const CGPoint *points,size_t count) {
    auto *c=required(r);
    CGContextBeginPath(r);
    if(!points || count<2)return;
    auto path=currentPath(c);
    for(size_t pair=0;pair<count/2;++pair)CGPathAddLines(path,&c->state.ctm,points+2*pair,2);
    CGContextStrokePath(r);
}
void CGContextAddPath(CGContextRef r,CGPathRef path){MineCGContext*c=required(r);if(path)CGPathAddPath(currentPath(c),&c->state.ctm,path);}
void CGContextMoveToPoint(CGContextRef r,CGFloat x,CGFloat y){finite(x);finite(y);MineCGContext*c=required(r);CGPathMoveToPoint(currentPath(c),&c->state.ctm,x,y);}
void CGContextAddLineToPoint(CGContextRef r,CGFloat x,CGFloat y){finite(x);finite(y);MineCGContext*c=required(r);CGPathAddLineToPoint(currentPath(c),&c->state.ctm,x,y);}
void CGContextAddQuadCurveToPoint(CGContextRef r,CGFloat x,CGFloat y,CGFloat X,CGFloat Y){for(double a:{x,y,X,Y})finite(a);MineCGContext*c=required(r);CGPathAddQuadCurveToPoint(currentPath(c),&c->state.ctm,x,y,X,Y);}
void CGContextAddCurveToPoint(CGContextRef r,CGFloat x,CGFloat y,CGFloat X,CGFloat Y,CGFloat xx,CGFloat yy){for(double a:{x,y,X,Y,xx,yy})finite(a);MineCGContext*c=required(r);CGPathAddCurveToPoint(currentPath(c),&c->state.ctm,x,y,X,Y,xx,yy);}
void CGContextClosePath(CGContextRef r){MineCGContext*c=required(r);CGPathCloseSubpath(currentPath(c));}
void CGContextAddEllipseInRect(CGContextRef r,CGRect rect){rectangle(rect);MineCGContext*c=required(r);CGPathAddEllipseInRect(currentPath(c),&c->state.ctm,rect);}
void CGContextDrawPath(CGContextRef r,CGPathDrawingMode mode) {
 if(mode<kCGPathFill||mode>kCGPathEOFillStroke)invalid(@"Unknown CoreGraphics path drawing mode");
 MineCGContext*c=required(r);if(!c->currentPath)return;
 if(mode!=kCGPathStroke){auto shape=contours(c->currentPath,.125);auto mask=coverage(c,shape,{1,0,0,1,0,0},mode==kCGPathEOFill||mode==kCGPathEOFillStroke);paintInk(c,mask,false);}
 if(mode==kCGPathStroke||mode==kCGPathFillStroke||mode==kCGPathEOFillStroke){
  CGAffineTransform inverse=CGAffineTransformInvert(c->state.ctm);CGPathRef logical=CGPathCreateCopyByTransformingPath(c->currentPath,&inverse);
  auto shape=contours(logical,.125);CGPathRelease(logical);auto outline=strokeOutline(shape,c->state.ctm,c->state,.125);
  auto mask=coverage(c,outline.path,outline.matrix);paintInk(c,mask,true);
 }
 CGContextBeginPath(r);
}
void CGContextFillPath(CGContextRef r){CGContextDrawPath(r,kCGPathFill);}
void CGContextEOFillPath(CGContextRef r){CGContextDrawPath(r,kCGPathEOFill);}
void CGContextStrokePath(CGContextRef r){CGContextDrawPath(r,kCGPathStroke);}
extern "C" void CGContextStrokeRect(CGContextRef r,CGRect rect){CGContextBeginPath(r);CGContextAddRect(r,rect);CGContextStrokePath(r);}
static void clipCurrentPath(CGContextRef r,bool evenOdd) {
    auto *c=required(r);
    intersectClip(c, c->currentPath ? contours(c->currentPath,.125) : Contours{},
                  CGAffineTransformIdentity, evenOdd);
    CGContextBeginPath(r);
}
void CGContextClip(CGContextRef r) {clipCurrentPath(r,false);}
void CGContextEOClip(CGContextRef r) {clipCurrentPath(r,true);}
static void drawImage(CGContextRef r,CGRect rect,CGImageRef image,const MineProjective *projection) {
 MineCGContext *c=required(r);
 auto shape=rectangle(rect);
 if(!image || !rect.size.width || !rect.size.height)return;
 double determinant=c->state.ctm.a*c->state.ctm.d-c->state.ctm.b*c->state.ctm.c;
 if(!std::isfinite(determinant) || determinant==0)return;
 CGColorSpaceRef target=c->space?:CGColorSpaceCreateDeviceRGB();
 size_t length=0;
 std::unique_ptr<unsigned char,decltype(&free)>pixels(mine_cgimage_copy_rgba8_in_space(image,target,&length),free);
 if(!c->space)CGColorSpaceRelease(target);
 if(!pixels)invalid(@"The image format or color conversion is not supported by this bitmap context");
 size_t width=CGImageGetWidth(image),height=CGImageGetHeight(image);
 MineProjective unproject={0};
 if(projection) {
     if(!mineProjectiveInvert(*projection,&unproject))return;
     for(auto &contour:shape) for(auto &p:contour.points) {
         if(projection->v[2][0]*p.x+projection->v[2][1]*p.y+projection->v[2][2]<=0 ||
            !mineProjectivePoint(*projection,&p.x,&p.y))return;
     }
 }
 auto mask=coverage(c,shape,c->state.ctm);
 CGAffineTransform inverse=CGAffineTransformInvert(c->state.ctm);
 bool interpolate=CGImageGetShouldInterpolate(image) && c->state.quality!=kCGInterpolationNone;
 auto fetch=[&](int64_t x,int64_t y) {
     x=std::clamp<int64_t>(x,0,width-1);y=std::clamp<int64_t>(y,0,height-1);
     const unsigned char *p=pixels.get()+(y*width+x)*4;
     double a=p[3]/255.;return Color{p[0]/255.*a,p[1]/255.*a,p[2]/255.*a,a};
 };
 auto sample=[&](size_t x,size_t y) {
     CGPoint p=point(inverse,{x+.5,c->height-y-.5});
     if(projection && !mineProjectivePoint(unproject,&p.x,&p.y))return Color{0,0,0,0};
     double u=std::clamp((p.x-rect.origin.x)/rect.size.width,0.,1.);
     double v=std::clamp((p.y-rect.origin.y)/rect.size.height,0.,1.);
     double sx=u*width-.5,sy=(1-v)*height-.5;
     if(!interpolate)return fetch((int64_t)std::floor(sx+.5),(int64_t)std::floor(sy+.5));
     int64_t ix=(int64_t)std::floor(sx),iy=(int64_t)std::floor(sy);
     double fx=sx-ix,fy=sy-iy;Color out{0,0,0,0};
     for(int j=0;j<2;++j)for(int i=0;i<2;++i) {
         double w=(i?fx:1-fx)*(j?fy:1-fy);Color value=fetch(ix+i,iy+j);
         out.r+=value.r*w;out.g+=value.g*w;out.b+=value.b*w;out.a+=value.a*w;
     }
     return out;
 };
 if (CGImageIsMask(image)) {
     for (size_t y = mask.bounds.top; y < mask.bounds.bottom; ++y)
         for (size_t x = mask.bounds.left; x < mask.bounds.right; ++x) {
             auto &covered = mask.row(y)[x-mask.bounds.left];
             if (covered) covered *= sample(x, y).a;
         }
     paintInk(c, mask, false);
     return;
 }
 paintSamples(c, mask, sample);
}
void CGContextDrawImage(CGContextRef context, CGRect rect, CGImageRef image) { drawImage(context,rect,image,nullptr); }
void mine_cgcontext_draw_projective_image(CGContextRef context, CGRect rect, CGImageRef image, const double *forward) {
    MineProjective projection;
    std::memcpy(projection.v,forward,sizeof(projection.v));
    drawImage(context,rect,image,&projection);
}

void mine_cgcontext_draw_text_path(CGContextRef r,CGPathRef path,CGColorRef color){MineCGContext*c=required(r);int mode=c->state.mode;if(mode==kCGTextInvisible)return;CGAffineTransform m=textTransform(c);double scale=std::max(std::hypot(m.a,m.b),std::hypot(m.c,m.d));auto shape=contours(path,.125/std::max(scale,.001));bool fill=mode==0||mode==2||mode==4||mode==6,stroke=mode==1||mode==2||mode==5||mode==6,clip=mode>=4;Color ink=color?fromColor(color,c->space):c->state.fill;if(fill)paint(c,coverage(c,shape,m),ink);if(stroke){auto outline=strokeOutline(shape,m,c->state,.125);paint(c,coverage(c,outline.path,outline.matrix),color?ink:c->state.stroke);}if(clip)intersectClip(c,shape,m,false);}
void mine_cgcontext_draw_styled_text_path(CGContextRef r, CGPathRef path, CGColorRef fillColor,
                                         CGColorRef strokeColor, CGFloat width) {
    MineCGContext *c = required(r);
    if (c->state.mode == kCGTextInvisible) return;
    CGAffineTransform transform = textTransform(c);
    double scale = std::max(std::hypot(transform.a,transform.b),std::hypot(transform.c,transform.d));
    auto shape = contours(path,.125/std::max(scale,.001));
    Color ink = fillColor ? fromColor(fillColor,c->space) : c->state.fill;
    if (width < 0) paint(c,coverage(c,shape,transform),ink);
    State stroke;
    stroke.lineWidth = std::abs(width);
    auto outline = strokeOutline(shape,transform,stroke,.125);
    paint(c,coverage(c,outline.path,outline.matrix),strokeColor ? fromColor(strokeColor,c->space) : ink);
}
CGRect mine_cgcontext_text_path_bounds(CGContextRef r,CGPathRef path){if(!r)return CGPathGetPathBoundingBox(path);MineCGContext*c=required(r);CGAffineTransform m=textTransform(c);bool stroke=c->state.mode==1||c->state.mode==2||c->state.mode==5||c->state.mode==6;if(!stroke){CGPathRef transformed=CGPathCreateCopyByTransformingPath(path,&m);if(!transformed)return CGRectNull;CGRect result=CGPathGetPathBoundingBox(transformed);CGPathRelease(transformed);return result;}double scale=std::max(std::hypot(m.a,m.b),std::hypot(m.c,m.d));auto shape=contours(path,.015625/std::max(scale,.001));auto outline=strokeOutline(shape,m,c->state,.015625);Box box;edges(outline.path,outline.matrix,box);if(c->state.mode==2||c->state.mode==6)edges(shape,m,box);return box.initialized?box.rect():CGRectZero;}
CGRect mine_cgcontext_stroked_text_path_bounds(CGContextRef r, CGPathRef path, CGFloat width) {
    CGAffineTransform transform = r ? textTransform(required(r)) : CGAffineTransformIdentity;
    double scale = std::max(std::hypot(transform.a,transform.b),std::hypot(transform.c,transform.d));
    auto shape = contours(path,.015625/std::max(scale,.001));
    State stroke;
    stroke.lineWidth = std::abs(width);
    auto outline = strokeOutline(shape,transform,stroke,.015625);
    Box box;
    edges(outline.path,outline.matrix,box);
    if (width < 0) edges(shape,transform,box);
    return box.initialized ? box.rect() : CGRectZero;
}
void CGContextDrawTiledImage(CGContextRef r,CGRect rect,CGImageRef image) {
 required(r);
 if(!image || !(rect.size.width>0) || !(rect.size.height>0))return;
 for(double v:{rect.origin.x,rect.origin.y,rect.size.width,rect.size.height})finite(v);
 CGRect clip=CGContextGetClipBoundingBox(r);
 if(CGRectIsEmpty(clip))return;
 CGFloat minX=CGRectGetMinX(clip),minY=CGRectGetMinY(clip),maxX=CGRectGetMaxX(clip),maxY=CGRectGetMaxY(clip);
 CGFloat w=rect.size.width,h=rect.size.height;
 CGFloat x0=rect.origin.x+floor((minX-rect.origin.x)/w)*w,y0=rect.origin.y+floor((minY-rect.origin.y)/h)*h;
 for(CGFloat y=y0;y<maxY && y+h>y;y+=h)
     for(CGFloat x=x0;x<maxX && x+w>x;x+=w)
         CGContextDrawImage(r,CGRectMake(x,y,w,h),image);
}
template <class Progress>
static void drawGradient(CGContextRef reference, CGGradientRef gradient, CGGradientDrawingOptions options,
                         Progress progress) {
    auto context = required(reference);
    if (options & ~(kCGGradientDrawsBeforeStartLocation | kCGGradientDrawsAfterEndLocation)) return;
    size_t count = 0;
    CGColorSpaceRef gradientSpace = nullptr;
    const MineGradientStop *stops = mine_cggradient_stops(gradient, &count, &gradientSpace);
    if (!stops) return;
    auto ctm = context->state.ctm;
    if (ctm.a * ctm.d == ctm.b * ctm.c) return;
    auto inverse = CGAffineTransformInvert(ctm);
    // Color management runs once per table entry, independent of the bitmap area.
    std::array<Color,1025> table;
    size_t segment = 0;
    for (size_t i = 0; i < table.size(); ++i) {
        double t = double(i) / (table.size()-1);
        while (segment+1 < count-1 && stops[segment+1].location <= t) ++segment;
        const auto &a = stops[segment], &b = stops[segment+1];
        double range = b.location - a.location;
        double f = range ? std::clamp((t-a.location)/range, 0., 1.) : double(t >= b.location);
        double rgb[3], converted[3];
        for (unsigned channel = 0; channel < 3; ++channel)
            rgb[channel] = a.rgb[channel] + (b.rgb[channel] - a.rgb[channel])*f;
        if (context->space) {
            if (!mine_cgcolor_convert_rgb(gradientSpace, context->space, kCGRenderingIntentDefault, rgb, converted))
                return;
        } else {
            std::copy(rgb,rgb+3,converted);
        }
        double alpha = a.alpha + (b.alpha-a.alpha)*f;
        table[i] = {converted[0]*alpha,converted[1]*alpha,converted[2]*alpha,alpha};
    }
    CoverageMask coverage({0,0,context->width,context->height});
    std::vector<uint16_t> colors(coverage.values.size());
    for (size_t y = 0; y < context->height; ++y) {
        for (size_t x = 0; x < context->width; ++x) {
            CGPoint p = point(inverse, {x + .5, context->height - y - .5});
            double t = progress(p);
            if (!std::isfinite(t) || (t < 0 && !(options & kCGGradientDrawsBeforeStartLocation)) ||
                (t > 1 && !(options & kCGGradientDrawsAfterEndLocation))) continue;
            size_t at = y * context->width + x;
            coverage.values[at] = 1;
            colors[at] = (uint16_t)std::lround(std::clamp(t, 0., 1.) * (table.size() - 1));
        }
    }
    paintSamples(context, coverage, [&](size_t x, size_t y) { return table[colors[y * context->width + x]]; });
}

void CGContextDrawLinearGradient(CGContextRef reference, CGGradientRef gradient, CGPoint start, CGPoint end,
                                 CGGradientDrawingOptions options) {
    double dx = end.x - start.x, dy = end.y - start.y;
    double lengthSquared = dx * dx + dy * dy;
    if (!(lengthSquared > 0) || !std::isfinite(lengthSquared)) return;
    drawGradient(reference, gradient, options, [&](CGPoint p) {
        return ((p.x - start.x) * dx + (p.y - start.y) * dy) / lengthSquared;
    });
}

void CGContextDrawRadialGradient(CGContextRef reference, CGGradientRef gradient, CGPoint start, CGFloat r0,
                                 CGPoint end, CGFloat r1, CGGradientDrawingOptions options) {
    if (!(r0 >= 0 && r1 >= 0) || !std::isfinite(r0) || !std::isfinite(r1)) return;
    const double dx = end.x - start.x, dy = end.y - start.y, dr = r1 - r0;
    const double a = dx * dx + dy * dy - dr * dr;
    if (!std::isfinite(a) || (dx == 0 && dy == 0 && dr == 0)) return;
    drawGradient(reference, gradient, options, [&](CGPoint p) -> double {
        double x = p.x - start.x, y = p.y - start.y;
        if (dx == 0 && dy == 0) return (std::hypot(x, y) - r0) / dr;
        // Intersect the point with the family of interpolated circles. Regions
        // covered twice take the later circle in drawing order.
        double b = -(x * dx + y * dy + r0 * dr);
        double c = x * x + y * y - r0 * r0;
        auto visible = [&](double t) {
            return std::isfinite(t) && r0 + t * dr >= 0 &&
                   (t >= 0 || (options & kCGGradientDrawsBeforeStartLocation)) &&
                   (t <= 1 || (options & kCGGradientDrawsAfterEndLocation));
        };
        if (a == 0) {
            if (b == 0) return NAN;
            double t = -c / (2 * b);
            return visible(t) ? t : NAN;
        }
        double discriminant = b * b - a * c;
        if (discriminant < 0) return NAN;
        double q = -b - std::copysign(std::sqrt(discriminant), b);
        double t0 = q / a, t1 = q ? c / q : t0;
        if (t1 > t0) std::swap(t0, t1);
        if (visible(t0)) return t0;
        return visible(t1) ? t1 : NAN;
    });
}
void CGContextSetFont(CGContextRef r,CGFontRef font){required(r)->state.font=OwnedFont(font);}
void CGContextSetFontSize(CGContextRef r,CGFloat size){finite(size);if(size<0)invalid(@"Negative CoreGraphics font size");required(r)->state.fontSize=size;}
void CGContextSelectFont(CGContextRef reference, const char *name, CGFloat size, CGTextEncoding encoding) {
    auto context = required(reference);
    if (!name || (encoding != kCGEncodingFontSpecific && encoding != kCGEncodingMacRoman)) return;
    finite(size);
    if (size < 0) return;
    CGFontRef font = CGFontCreateWithFontName((CFStringRef)[NSString stringWithUTF8String:name]);
    if (!font) return;
    context->state.font = OwnedFont(font);
    CGFontRelease(font);
    context->state.fontSize = size;
    context->state.textEncoding = encoding;
}
void CGContextShowTextAtPoint(CGContextRef reference, CGFloat x, CGFloat y, const char *bytes, size_t length) {
    auto context = required(reference);
    uint64_t face = mine_cgfont_native_face(context->state.font.p);
    if (!face || !bytes || !length || length > INT32_MAX || context->state.fontSize <= 0) return;
    finite(x);
    finite(y);
    std::vector<uint32_t> glyphs(length);
    if (context->state.textEncoding == kCGEncodingMacRoman) {
        UErrorCode status = U_ZERO_ERROR;
        UConverter *converter = ucnv_open("macintosh", &status);
        if (!converter) return;
        std::unique_ptr<UConverter, decltype(&ucnv_close)> scoped(converter, ucnv_close);
        std::vector<UChar> decoded(length);
        int32_t written = ucnv_toUChars(converter, decoded.data(), (int32_t)length, bytes, (int32_t)length, &status);
        if (U_FAILURE(status) || written != length) return;
        std::vector<uint32_t> scalars(length);
        std::copy(decoded.begin(), decoded.end(), scalars.begin());
        if (mine_font_map_scalars(face, scalars.data(), (uint32_t)length, glyphs.data())) return;
    } else {
        for (size_t i = 0; i < length; ++i) glyphs[i] = (uint8_t)bytes[i];
    }
    std::vector<struct mine_font_glyph_metrics> metrics(length);
    if (mine_font_glyph_metrics(face, glyphs.data(), (uint32_t)length, metrics.data())) return;
    std::vector<CGGlyph> codes(length);
    std::vector<CGPoint> positions(length);
    const double size = context->state.fontSize;
    CGAffineTransform transform = context->state.text;
    for (size_t i = 0; i < length; ++i) {
        codes[i] = glyphs[i] <= UINT16_MAX ? (CGGlyph)glyphs[i] : 0;
        positions[i] = {x,y};
        double dx = metrics[i].advance_x*size, dy = metrics[i].advance_y*size;
        x += transform.a*dx + transform.c*dy;
        y += transform.b*dx + transform.d*dy;
    }
    CGContextShowGlyphsAtPositions(reference, codes.data(), positions.data(), length);
    CGContextSetTextPosition(reference, x, y);
}
void CGContextShowGlyphsWithAdvances(CGContextRef ref,const CGGlyph *glyphs,const CGSize *advances,size_t count) {
    if (!glyphs || !advances || !count) return;
    std::vector<CGPoint> positions;
    positions.reserve(count);
    CGPoint position=CGContextGetTextPosition(ref);
    CGAffineTransform text=CGContextGetTextMatrix(ref);
    for (size_t i=0;i<count;i++) {
        positions.push_back(position);
        position.x+=text.a*advances[i].width+text.c*advances[i].height;
        position.y+=text.b*advances[i].width+text.d*advances[i].height;
    }
    CGContextShowGlyphsAtPositions(ref,glyphs,positions.data(),count);
    CGContextSetTextPosition(ref,position.x,position.y);
}
void CGContextShowGlyphsAtPositions(CGContextRef r,const CGGlyph *glyphs,const CGPoint *positions,size_t count) {
 MineCGContext *c=required(r);
 if(!count)return;
 if(!glyphs||!positions||!c->state.font.p||c->state.fontSize<=0)return;
 uint64_t face=mine_cgfont_native_face(c->state.font.p);
 if(!face)return;
 CGAffineTransform saved=c->state.text;
 for(size_t i=0;i<count;++i){
  finite(positions[i].x);finite(positions[i].y);
  int n=mine_font_glyph_outline(face,glyphs[i],NULL,0);if(n<0)continue;
  struct mine_font_path_element *elements=n?(struct mine_font_path_element *)calloc(n,sizeof(*elements)):NULL;
  if(n&&!elements)continue;
  CGPathRef path=NULL;
  if(mine_font_glyph_outline(face,glyphs[i],elements,(uint32_t)n)==n){
   CGAffineTransform m=CGAffineTransformMakeScale(c->state.fontSize,c->state.fontSize);
   path=mine_cgpath_create_elements(elements,(uint32_t)n,&m);
  }
  free(elements);
  if(path){c->state.text.tx=positions[i].x;c->state.text.ty=positions[i].y;mine_cgcontext_draw_text_path(r,path,NULL);CGPathRelease(path);}
 }
 c->state.text=saved;
}
static CGPathRef pathFromContours(const Contours &shapes) {
 CGMutablePathRef path=CGPathCreateMutable();
 if(!path)return NULL;
 for(const auto &contour:shapes){
  if(contour.points.empty())continue;
  CGPathMoveToPoint(path,NULL,contour.points[0].x,contour.points[0].y);
  for(size_t i=1;i<contour.points.size();++i)CGPathAddLineToPoint(path,NULL,contour.points[i].x,contour.points[i].y);
  if(contour.closed)CGPathCloseSubpath(path);
 }
 return path;
}
CGPathRef CGPathCreateCopyBySubtractingPath(CGPathRef path, CGPathRef other, bool evenOdd) {
    if (!path || !other) return NULL;
    if (CGPathIsEmpty(path) || CGPathIsEmpty(other) ||
        !CGRectIntersectsRect(CGPathGetPathBoundingBox(path), CGPathGetPathBoundingBox(other)))
        return CGPathCreateCopy(path);
    return pathFromContours(subtractContours(contours(path,.0625), contours(other,.0625), evenOdd));
}
CGPathRef CGPathCreateCopyByDashingPath(CGPathRef path,const CGAffineTransform *transform,CGFloat phase,const CGFloat *lengths,size_t count) {
 if((count&&!lengths)||!isfinite(phase))return NULL;
 CGPathRef source=CGPathCreateCopyByTransformingPath(path,transform);
 if(!source)return NULL;
 std::vector<double> pattern;
 for(size_t i=0;i<count;++i){if(!isfinite(lengths[i])||lengths[i]<0){CGPathRelease(source);return NULL;}pattern.push_back(lengths[i]);}
 CGPathRef result=pathFromContours(dashed(contours(source,.125),pattern,phase));
 CGPathRelease(source);
 return result;
}
CGPathRef CGPathCreateCopyByStrokingPath(CGPathRef path,const CGAffineTransform *transform,CGFloat lineWidth,CGLineCap lineCap,CGLineJoin lineJoin,CGFloat miterLimit) {
 if(!isfinite(lineWidth)||lineWidth<0||!isfinite(miterLimit)||miterLimit<1||lineCap<0||lineCap>2||lineJoin<0||lineJoin>2)return NULL;
 CGPathRef source=CGPathCreateCopyByTransformingPath(path,transform);
 if(!source)return NULL;
 State state;state.lineWidth=lineWidth;state.cap=lineCap;state.join=lineJoin;state.miter=miterLimit;
 auto outline=strokeOutline(contours(source,.125),{1,0,0,1,0,0},state,.125);
 CGPathRelease(source);
 return pathFromContours(outline.path);
}
bool CGPathContainsPoint(CGPathRef path,const CGAffineTransform *transform,CGPoint point,bool eoFill) {
 if(!isfinite(point.x)||!isfinite(point.y))return false;
 CGPathRef source=CGPathCreateCopyByTransformingPath(path,transform);
 if(!source)return false;
 auto shapes=contours(source,.125);CGPathRelease(source);
 int winding=0;bool odd=false;
 for(const auto &contour:shapes){
  size_t n=contour.points.size();
  if(n<2)continue;
  for(size_t i=0,j=n-1;i<n;j=i++){
   CGPoint a=contour.points[j],b=contour.points[i];
   if((a.y>point.y)!=(b.y>point.y)){
    double x=a.x+(b.x-a.x)*(point.y-a.y)/(b.y-a.y);
    if(point.x<x){odd=!odd;winding+=a.y<b.y?1:-1;}
   }
  }
 }
 return eoFill?odd:winding!=0;
}
