/* SPDX-License-Identifier: MIT */
#import "AppKitPrivate.h"
#import "MinePaths.hpp"

NSString *const NSShadowAttributeName = @"NSShadow";
@implementation NSShadow
- (instancetype)init {
    if ((self = [super init]))
        _shadowColor = [[NSColor colorWithCalibratedWhite:0 alpha:1. / 3] retain];
    return self;
}
- (void)setShadowBlurRadius:(CGFloat)r {
    if (!std::isfinite(r) || r < 0)
        mineRaise(NSInvalidArgumentException, @"Invalid shadow radius");
    _shadowBlurRadius = r;
}
- (id)copyWithZone:(NSZone *)zone {
    NSShadow *copy = [[self.class alloc] init];
    copy.shadowColor = self.shadowColor;
    copy.shadowOffset = self.shadowOffset;
    copy.shadowBlurRadius = self.shadowBlurRadius;
    return copy;
}
- (void)set {
    [NSGraphicsContext.currentContext mineSetShadow:self];
}
- (void)dealloc {
    [_shadowColor release];
    [super dealloc];
}
@end
namespace {
// Sliding box filters approximate a Gaussian in linear time across each row or column.
void blurLine(const float *src, float *dst, int n, int stride, int radius) {
    double sum = 0;
    for (int x = 0; x <= radius && x < n; ++x)
        sum += src[(size_t)x * stride];
    for (int x = 0; x < n; ++x) {
        dst[(size_t)x * stride] = sum / (2. * radius + 1);
        if (x >= radius)
            sum -= src[(size_t)(x - radius) * stride];
        if ((int64_t)x + radius + 1 < n)
            sum += src[(size_t)(x + radius + 1) * stride];
    }
}
} // namespace
void mineCompositeShadow(MineCanvas c, const uint32_t *source, NSShadow *shadow, CGFloat backingScale) {
    NSSize offset = shadow.shadowOffset;
    offset.width *= backingScale;
    offset.height *= backingScale;
    if (!std::isfinite(offset.width) || !std::isfinite(offset.height))
        return;
    const int w = (int)c.width, h = (int)c.height;
    NSRect clip = NSIntersectionRect(c.clip, c.baseClip);
    if (NSIsEmptyRect(clip)) return;
    const uint32_t color = shadow.shadowColor.minePixel;
    if (!(color >> 24)) return;
    const int left = std::max(0, (int)floor(NSMinX(clip)));
    const int right = std::min(w, (int)ceil(NSMaxX(clip)));
    const int top = std::max(0, h - (int)ceil(NSMaxY(clip)));
    const int bottom = std::min(h, h - (int)floor(NSMinY(clip)));
    const double radius = std::min(shadow.shadowBlurRadius * backingScale, double(std::max(w, h)) * 2);
    const int filterRadius = radius > 0 ? std::max(1, int(radius * .5 + .5)) : 0;
    const double padding = 3. * filterRadius;
    // Include the bilinear taps and the full support of the three box filters.
    const int sourceLeft = std::clamp(floor(left - offset.width) - padding, 0., double(w));
    const int sourceTop = std::clamp(floor(top - offset.height) - padding, 0., double(h));
    const int sourceRight = std::clamp(floor(right - 1 - offset.width) + padding + 2, 0., double(w));
    const int sourceBottom = std::clamp(floor(bottom - 1 - offset.height) + padding + 2, 0., double(h));
    const int width = sourceRight - sourceLeft, height = sourceBottom - sourceTop;
    if (width <= 0 || height <= 0) return;
    std::vector<float> alpha;
    if (filterRadius) {
        alpha.resize(size_t(width) * height);
        bool anyAlpha = false;
        for (int y = 0; y < height; ++y) {
            const uint32_t *row = source + size_t(sourceTop + y) * w + sourceLeft;
            float *out = alpha.data() + size_t(y) * width;
            for (int x = 0; x < width; ++x) {
                const unsigned coverage = row[x] >> 24;
                out[x] = coverage;
                anyAlpha |= coverage != 0;
            }
        }
        if (!anyAlpha) return;
        std::vector<float> scratch(alpha.size());
        for (int pass = 0; pass < 3; ++pass) {
            for (int y = 0; y < height; ++y)
                blurLine(alpha.data() + size_t(y) * width, scratch.data() + size_t(y) * width,
                         width, 1, filterRadius);
            for (int x = 0; x < width; ++x)
                blurLine(scratch.data() + x, alpha.data() + x, height, width, filterRadius);
        }
    }
    auto at = [&](int px, int py) -> double {
        if (px < sourceLeft || px >= sourceRight || py < sourceTop || py >= sourceBottom) return 0;
        if (!filterRadius) return source[size_t(py) * w + px] >> 24;
        return alpha[size_t(py - sourceTop) * width + px - sourceLeft];
    };
    for (int y = top; y < bottom; ++y) {
        for (int x = left; x < right; ++x) {
            double sx = x - offset.width, sy = y - offset.height;
            if (!(sx > -1 && sx < w && sy > -1 && sy < h))
                continue;
            int left = floor(sx), top = floor(sy);
            double fx = sx - left, fy = sy - top;
            double coverage = (1 - fy) * ((1 - fx) * at(left, top) + fx * at(left + 1, top)) +
                              fy * ((1 - fx) * at(left, top + 1) + fx * at(left + 1, top + 1));
            size_t i = size_t(y) * w + x;
            if (c.mask)
                coverage *= c.mask[i] / 255.;
            if (coverage >= .5)
                c.pixels[i] =
                    mine::path::composite(c.pixels[i], color, (unsigned)(coverage + .5), false);
        }
    }
}
void mineCompositeFocusRing(MineCanvas canvas,const uint32_t *source,uint32_t color,CGFloat backingScale) {
    int width=(int)canvas.width,height=(int)canvas.height;
    NSRect clip=NSIntersectionRect(canvas.clip,canvas.baseClip);
    int left=std::max(0,(int)floor(NSMinX(clip))),right=std::min(width,(int)ceil(NSMaxX(clip)));
    int top=std::max(0,height-(int)ceil(NSMaxY(clip))),bottom=std::min(height,height-(int)floor(NSMinY(clip)));
    int radius=(int)std::min(12.,std::max(1.,ceil(2.5*backingScale)));
    int minX=width,minY=height,maxX=-1,maxY=-1;
    for (int y=std::max(0,top-radius);y<std::min(height,bottom+radius);++y)
        for (int x=std::max(0,left-radius);x<std::min(width,right+radius);++x)
            if (source[(size_t)y*width+x]>>24) {
                minX=std::min(minX,x);minY=std::min(minY,y);
                maxX=std::max(maxX,x);maxY=std::max(maxY,y);
            }
    if (maxX<0) return;
    left=std::max(left,minX-radius);right=std::min(right,maxX+radius+1);
    top=std::max(top,minY-radius);bottom=std::min(bottom,maxY+radius+1);
    for (int y=top;y<bottom;++y) for (int x=left;x<right;++x) {
        size_t index=(size_t)y*width+x;
        unsigned inside=source[index]>>24;
        if (inside==255) continue;
        unsigned coverage=0;
        for (int dy=-radius;dy<=radius && coverage<255;++dy) {
            if (y+dy<0 || y+dy>=height) continue;
            for (int dx=-radius;dx<=radius;++dx) {
                if (dx*dx+dy*dy>radius*radius || x+dx<0 || x+dx>=width) continue;
                coverage=std::max(coverage,source[(size_t)(y+dy)*width+x+dx]>>24);
            }
        }
        coverage=coverage>inside ? coverage-inside : 0;
        if (canvas.mask) coverage=(coverage*canvas.mask[index]+127)/255;
        if (coverage) canvas.pixels[index]=mine::path::composite(canvas.pixels[index],color,coverage,false);
    }
}
