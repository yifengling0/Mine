/* SPDX-License-Identifier: MIT */
#import "MinePaths.hpp"
#import <AppKit/NSGraphics.h>
using namespace mine::path;
namespace {
void valid(P p) {
    if (!std::isfinite(p.x) || !std::isfinite(p.y))
        mineRaise(NSInvalidArgumentException, @"Non-finite path coordinate");
}
constexpr double circle = MINE_PATH_CIRCLE_KAPPA;
} // namespace
@interface NSBezierPath (MineRasterizing)
- (void)minePaint:(MinePaint)op context:(NSGraphicsContext *)ctx;
@end
@implementation NSBezierPath {
    std::vector<Element> _elements;
    std::vector<double> _dash;
    double _phase;
    NSPoint _current, _head;
}
+ (instancetype)bezierPath {
    return [[[self alloc] init] autorelease];
}
+ (instancetype)bezierPathWithRect:(NSRect)r {
    NSBezierPath *p = [self bezierPath];
    [p appendBezierPathWithRect:r];
    return p;
}
+ (instancetype)bezierPathWithOvalInRect:(NSRect)r {
    NSBezierPath *p = [self bezierPath];
    [p appendBezierPathWithOvalInRect:r];
    return p;
}
+ (instancetype)bezierPathWithRoundedRect:(NSRect)r xRadius:(CGFloat)x yRadius:(CGFloat)y {
    NSBezierPath *p = [self bezierPath];
    [p appendBezierPathWithRoundedRect:r xRadius:x yRadius:y];
    return p;
}
+ (void)fillRect:(NSRect)r {
    [[self bezierPathWithRect:r] fill];
}
+ (void)strokeRect:(NSRect)r {
    [[self bezierPathWithRect:r] stroke];
}
+ (void)strokeLineFromPoint:(P)a toPoint:(P)b {
    NSBezierPath *p = [self bezierPath];
    [p moveToPoint:a];
    [p lineToPoint:b];
    [p stroke];
}
static CGFloat defaultLineWidthVal = 1.0, defaultFlatnessVal = 0.6, defaultMiterLimitVal = 10.0;
static NSWindingRule defaultWindingRuleVal = NSNonZeroWindingRule;
static NSLineCapStyle defaultLineCapStyleVal = NSButtLineCapStyle;
static NSLineJoinStyle defaultLineJoinStyleVal = NSMiterLineJoinStyle;

+ (void)clipRect:(NSRect)r {
    NSRectClip(r);
}
+ (CGFloat)defaultLineWidth { return defaultLineWidthVal; }
+ (void)setDefaultLineWidth:(CGFloat)w { defaultLineWidthVal = w; }
+ (CGFloat)defaultFlatness { return defaultFlatnessVal; }
+ (void)setDefaultFlatness:(CGFloat)f { defaultFlatnessVal = f; }
+ (CGFloat)defaultMiterLimit { return defaultMiterLimitVal; }
+ (void)setDefaultMiterLimit:(CGFloat)m { defaultMiterLimitVal = m; }
+ (NSWindingRule)defaultWindingRule { return defaultWindingRuleVal; }
+ (void)setDefaultWindingRule:(NSWindingRule)r { defaultWindingRuleVal = r; }
+ (NSLineCapStyle)defaultLineCapStyle { return defaultLineCapStyleVal; }
+ (void)setDefaultLineCapStyle:(NSLineCapStyle)s { defaultLineCapStyleVal = s; }
+ (NSLineJoinStyle)defaultLineJoinStyle { return defaultLineJoinStyleVal; }
+ (void)setDefaultLineJoinStyle:(NSLineJoinStyle)s { defaultLineJoinStyleVal = s; }
- (instancetype)init {
    if ((self = [super init])) {
        _lineWidth = defaultLineWidthVal;
        _flatness = defaultFlatnessVal;
        _miterLimit = defaultMiterLimitVal;
        _windingRule = defaultWindingRuleVal;
        _lineCapStyle = defaultLineCapStyleVal;
        _lineJoinStyle = defaultLineJoinStyleVal;
    }
    return self;
}
- (id)copyWithZone:(NSZone *)z {
    NSBezierPath *p = [[[self class] alloc] init];
    p->_elements = _elements;
    p->_dash = _dash;
    p->_phase = _phase;
    p->_current = _current;
    p->_head = _head;
    p->_lineWidth = _lineWidth;
    p->_flatness = _flatness;
    p->_miterLimit = _miterLimit;
    p->_windingRule = _windingRule;
    p->_lineCapStyle = _lineCapStyle;
    p->_lineJoinStyle = _lineJoinStyle;
    return p;
}
- (P)currentPoint {
    if (_elements.empty())
        mineRaise(NSGenericException, @"Path has no current point");
    return _current;
}
- (BOOL)isEmpty {
    return _elements.empty();
}
- (NSInteger)elementCount {
    return _elements.size();
}
- (void)moveToPoint:(P)p {
    valid(p);
    _elements.push_back({NSMoveToBezierPathElement, {p}});
    _head = _current = p;
}
- (void)lineToPoint:(P)p {
    valid(p);
    (void)self.currentPoint;
    _elements.push_back({NSLineToBezierPathElement, {p}});
    _current = p;
}
- (void)curveToPoint:(P)d controlPoint1:(P)b controlPoint2:(P)c {
    valid(b);
    valid(c);
    valid(d);
    (void)self.currentPoint;
    _elements.push_back({NSCurveToBezierPathElement, {b, c, d}});
    _current = d;
}
- (void)relativeMoveToPoint:(P)p {
    [self moveToPoint:add(_elements.empty() ? NSZeroPoint : _current, p)];
}
- (void)relativeLineToPoint:(P)p {
    [self lineToPoint:add(self.currentPoint, p)];
}
- (void)relativeCurveToPoint:(P)d controlPoint1:(P)b controlPoint2:(P)c {
    P a = self.currentPoint;
    [self curveToPoint:add(a, d) controlPoint1:add(a, b) controlPoint2:add(a, c)];
}
- (void)closePath {
    if (!_elements.empty() && _elements.back().kind != NSClosePathBezierPathElement) {
        _elements.push_back({NSClosePathBezierPathElement, {}});
        _current = _head;
    }
}
- (void)removeAllPoints {
    _elements.clear();
    _current = _head = NSZeroPoint;
}
- (void)appendBezierPathWithRect:(NSRect)r {
    [self moveToPoint:r.origin];
    [self lineToPoint:NSMakePoint(NSMaxX(r), NSMinY(r))];
    [self lineToPoint:NSMakePoint(NSMaxX(r), NSMaxY(r))];
    [self lineToPoint:NSMakePoint(NSMinX(r), NSMaxY(r))];
    [self closePath];
}
- (void)appendBezierPathWithRoundedRect:(NSRect)r xRadius:(CGFloat)rx yRadius:(CGFloat)ry {
    if (NSIsEmptyRect(r))
        return;
    rx = std::clamp(rx, 0., NSWidth(r) / 2);
    ry = std::clamp(ry, 0., NSHeight(r) / 2);
    if (!rx || !ry) {
        [self appendBezierPathWithRect:r];
        return;
    }
    double x = NSMinX(r), y = NSMinY(r), X = NSMaxX(r), Y = NSMaxY(r), a = rx * (1 - circle),
           b = ry * (1 - circle);
    [self moveToPoint:P{x + rx, y}];
    if (X - rx > x + rx)
        [self lineToPoint:P{X - rx, y}];
    [self curveToPoint:P{X, y + ry} controlPoint1:P{X - a, y} controlPoint2:P{X, y + b}];
    if (Y - ry > y + ry)
        [self lineToPoint:P{X, Y - ry}];
    [self curveToPoint:P{X - rx, Y} controlPoint1:P{X, Y - b} controlPoint2:P{X - a, Y}];
    if (X - rx > x + rx)
        [self lineToPoint:P{x + rx, Y}];
    [self curveToPoint:P{x, Y - ry} controlPoint1:P{x + a, Y} controlPoint2:P{x, Y - b}];
    if (Y - ry > y + ry)
        [self lineToPoint:P{x, y + ry}];
    [self curveToPoint:P{x + rx, y} controlPoint1:P{x, y + b} controlPoint2:P{x + a, y}];
    [self closePath];
}
- (void)appendBezierPathWithOvalInRect:(NSRect)r {
    [self appendBezierPathWithRoundedRect:r xRadius:r.size.width / 2 yRadius:r.size.height / 2];
}
- (void)appendBezierPathWithArcWithCenter:(P)center radius:(CGFloat)radius startAngle:(CGFloat)start endAngle:(CGFloat)end {
    [self appendBezierPathWithArcWithCenter:center radius:radius startAngle:start endAngle:end clockwise:NO];
}
- (void)appendBezierPathWithArcWithCenter:(P)center radius:(CGFloat)radius startAngle:(CGFloat)start endAngle:(CGFloat)end clockwise:(BOOL)clockwise {
    valid(center);
    if(!std::isfinite(radius) || radius<0 || !std::isfinite(start) || !std::isfinite(end))
        mineRaise(NSInvalidArgumentException,@"Invalid circular arc");
    constexpr double radians=3.14159265358979323846/180;
    double sweep=std::fmod(end-start,360.);
    if(clockwise){if(sweep>0)sweep-=360;if(!sweep && end!=start)sweep=-360;}
    else {if(sweep<0)sweep+=360;if(!sweep && end!=start)sweep=360;}
    double angle=std::fmod(start,360.)*radians;
    P first={center.x+radius*std::cos(angle),center.y+radius*std::sin(angle)};
    if(_elements.empty())[self moveToPoint:first];
    else if(!NSEqualPoints(_current,first))[self lineToPoint:first];
    unsigned pieces=(unsigned)std::ceil(std::abs(sweep)/90.);
    if(!pieces || radius==0)return;
    double delta=sweep*radians/pieces;
    for(unsigned i=0;i<pieces;++i) {
        P points[3];mine_path_arc_segment(_current,center,radius,radius,angle,delta,points);
        [self curveToPoint:points[2] controlPoint1:points[0] controlPoint2:points[1]];angle+=delta;
    }
}
- (void)appendBezierPath:(NSBezierPath *)p {
    if (!p || p.isEmpty)
        return;
    if (p == self) {
        auto copy = _elements;
        _elements.insert(_elements.end(), copy.begin(), copy.end());
    } else
        _elements.insert(_elements.end(), p->_elements.begin(), p->_elements.end());
    _head = p->_head;
    _current = p->_current;
}
- (NSInteger)elementAtIndex:(NSInteger)i {
    return [self elementAtIndex:i associatedPoints:NULL];
}
- (NSInteger)elementAtIndex:(NSInteger)i associatedPoints:(P *)pts {
    if (i < 0 || (size_t)i >= _elements.size())
        mineRaise(NSRangeException, @"Path element index out of range");
    const auto &e = _elements[i];
    if (pts)
        std::copy_n(e.p, arity(e.kind), pts);
    return e.kind;
}
- (void)mineUpdateEndpoints {
    for (const auto &e : _elements) {
        if (e.kind == NSMoveToBezierPathElement)
            _head = e.p[0];
        _current = arity(e.kind) ? e.p[arity(e.kind) - 1] : _head;
    }
}
- (void)setAssociatedPoints:(const P *)pts atIndex:(NSInteger)i {
    int n = arity([self elementAtIndex:i]);
    if (n && !pts)
        mineRaise(NSInvalidArgumentException, @"Missing path element points");
    for (int k = 0; k < n; k++)
        valid(pts[k]);
    if (n)
        std::copy_n(pts, n, _elements[i].p);
    [self mineUpdateEndpoints];
}
- (NSRect)bounds {
    return bounds(_elements, false);
}
- (NSRect)controlPointBounds {
    return bounds(_elements, true);
}
- (BOOL)containsPoint:(P)p {
    return contains(flatten(_elements, _flatness), p, _windingRule == NSEvenOddWindingRule);
}
- (void)setFlatness:(CGFloat)f {
    if (!std::isfinite(f) || f <= 0)
        mineRaise(NSInvalidArgumentException, @"Flatness must be positive");
    _flatness = f;
}
- (void)setLineWidth:(CGFloat)w {
    if (!std::isfinite(w) || w < 0)
        mineRaise(NSInvalidArgumentException, @"Negative or non-finite line width");
    _lineWidth = w;
}
- (void)setLineDash:(const CGFloat *)pattern count:(NSInteger)n phase:(CGFloat)phase {
    if (n < 0 || (n && !pattern) || !std::isfinite(phase))
        mineRaise(NSInvalidArgumentException, @"Invalid dash pattern");
    double sum = 0;
    for (NSInteger i = 0; i < n; i++) {
        if (!std::isfinite(pattern[i]) || pattern[i] < 0)
            mineRaise(NSInvalidArgumentException, @"Invalid dash length");
        sum += pattern[i];
    }
    if (n && (!sum || !std::isfinite(sum)))
        mineRaise(NSInvalidArgumentException, @"Dash cycle must have a positive length");
    if (n)
        _dash.assign(pattern, pattern + n);
    else
        _dash.clear();
    _phase = phase;
}
- (void)getLineDash:(CGFloat *)p count:(NSInteger *)n phase:(CGFloat *)phase {
    if (n)
        *n = _dash.size();
    if (phase)
        *phase = _phase;
    if (p)
        std::copy(_dash.begin(), _dash.end(), p);
}
- (void)transformUsingAffineTransform:(NSAffineTransform *)t {
    auto matrix = t.transformStruct;
    auto changed = _elements;
    for (auto &e : changed)
        for (int i = 0; i < arity(e.kind); i++) {
            e.p[i] = mineTransformPoint(matrix, e.p[i]);
            valid(e.p[i]);
        }
    _elements.swap(changed);
    [self mineUpdateEndpoints];
}
- (NSBezierPath *)bezierPathByFlatteningPath {
    NSBezierPath *p = [[self copy] autorelease];
    [p removeAllPoints];
    for (const auto &c : flatten(_elements, _flatness)) {
        if (c.points.empty())
            continue;
        [p moveToPoint:c.points.front()];
        for (size_t i = 1; i < c.points.size(); i++)
            [p lineToPoint:c.points[i]];
        if (c.closed)
            [p closePath];
    }
    return p;
}
- (void)minePaint:(MinePaint)op context:(NSGraphicsContext *)ctx {
    if (!ctx)
        return;
    MineCanvas c = [ctx mineCanvas];
    if (!c.pixels && !c.gpu)
        return;
    if (op!=MineAddClip && op!=MineReplaceClip) {
        if ([ctx mineDrawWithFocusRing:^{ [self minePaint:op context:ctx]; } outline:nil]) return;
        [ctx mineShadowForDrawing:^{ [self minePaint:op context:ctx]; }];
    }
    if (op == MineReplaceClip) {
        c.clip = c.baseClip;
        c.mask = nullptr;
        c.gpuMask=0;
    }
    double scale = std::max(std::abs(c.transform.m11) + std::abs(c.transform.m21),
                            std::abs(c.transform.m12) + std::abs(c.transform.m22));
    if (!std::isfinite(scale))
        mineRaise(NSInvalidArgumentException, @"Non-finite drawing transform");
    double tol = _flatness / std::max(1., scale);
    Contours lines = flatten(_elements, tol);
    bool even = _windingRule == NSEvenOddWindingRule;
    if (op == MineStrokePath) {
        lines =
            stroke(dashed(lines, _dash, _phase), _lineWidth ? _lineWidth : 1 / std::max(1., scale),
                   _lineCapStyle, _lineJoinStyle, _miterLimit, tol);
        even = false;
    }
    if (op != MineAddClip && op != MineReplaceClip) {
        BOOL stroke = op == MineStrokePath;
        if ([ctx mineHasPatternForStroke:stroke]) {
            if (c.gpu) {
                [ctx mineRequireCPU:@"AppKit pattern color"];
                return;
            }
            CGColorRef color = [ctx minePatternForStroke:stroke];
            if (!color) return;
            [ctx saveGraphicsState];
            @try {
                CGContextRef port = ctx.CGContext;
                if (!port) return;
                CGContextSetFillColorWithColor(port, color);
                if (op == MineCopyPath) CGContextSetBlendMode(port, kCGBlendModeCopy);
                CGContextBeginPath(port);
                for (const auto &line : lines) {
                    if (line.points.size() < 3) continue;
                    CGContextAddLines(port, line.points.data(), line.points.size());
                    CGContextClosePath(port);
                }
                if (even) CGContextEOFillPath(port);
                else CGContextFillPath(port);
            } @finally { [ctx restoreGraphicsState]; }
            return;
        }
    }
    if (c.gpu && ctx.mineGPUFailure) return;
    const bool clipping = op == MineAddClip || op == MineReplaceClip;
    const bool solidFill = !c.gpu && !c.mask &&
        (op == MineCopyPath || (op == MineFillPath && c.fill >> 24 == 255));
    // Axis-aligned rectangles can skip edge sorting and scanline coverage.
    if ((clipping || solidFill) && lines.size() == 1 &&
        lines.front().points.size() == 4) {
        P p[4];
        bool rectangle = true, integral = true;
        for(unsigned i=0;i<4;i++) {
            p[i]=mineTransformPoint(c.transform,lines.front().points[i]);
            rectangle &= std::isfinite(p[i].x) && std::isfinite(p[i].y) &&
                std::abs(p[i].x)<16777216 && std::abs(p[i].y)<16777216;
            integral &= p[i].x==std::trunc(p[i].x) && p[i].y==std::trunc(p[i].y);
        }
        for(unsigned i=0;i<4 && rectangle;i++) {
            const P a=p[i],b=p[(i+1)%4],next=p[(i+2)%4];
            bool horizontal=a.y==b.y && a.x!=b.x;
            bool vertical=a.x==b.x && a.y!=b.y;
            rectangle=(horizontal && b.x==next.x && b.y!=next.y) ||
                      (vertical && b.y==next.y && b.x!=next.x);
        }
        if (rectangle && (integral || (clipping && !c.gpu))) {
            CGFloat left=std::min(p[0].x,p[2].x),bottom=std::min(p[0].y,p[2].y);
            NSRect bounds=NSMakeRect(left,bottom,std::abs(p[2].x-p[0].x),std::abs(p[2].y-p[0].y));
            NSRect clipped = NSIntersectionRect(c.clip, bounds);
            if (!clipping) {
                if (NSIsEmptyRect(clipped)) return;
                NSRect pixels = NSIntersectionRect(NSIntegralRect(clipped),
                                                    NSMakeRect(0, 0, c.width, c.height));
                const size_t leftPixel = NSMinX(pixels), rightPixel = NSMaxX(pixels);
                for (size_t y = NSMinY(pixels); y < NSMaxY(pixels); ++y) {
                    uint32_t *row = c.pixels + (c.height - 1 - y) * c.width;
                    std::fill(row + leftPixel, row + rightPixel, c.fill);
                }
                return;
            }
            if (c.gpu || NSIsEmptyRect(clipped)) {
                [ctx mineInstallClipRect:clipped replacing:op==MineReplaceClip];
                return;
            }
            NSRect pixels = NSIntersectionRect(NSIntegralRect(clipped), NSMakeRect(0, 0, c.width, c.height));
            if (integral || NSIsEmptyRect(pixels)) {
                [ctx mineInstallClipRect:pixels replacing:op==MineReplaceClip];
                return;
            }
            NSMutableData *mask = [NSMutableData dataWithLength:c.width * c.height];
            rasterRectangularClip(bounds, pixels, c, (uint8_t *)mask.mutableBytes);
            [ctx mineInstallClip:mask bounds:pixels];
            return;
        }
    }
    if(c.gpu) {
        std::vector<struct mine_ui_gpu_point> points;
        std::vector<uint32_t> ends;
        NSRect bounds=NSZeroRect;bool haveBounds=false;
        for(const auto &contour:lines) {
            if(contour.points.size()<3)continue;
            for(const auto &point:contour.points) {
                points.push_back({point.x,point.y});
                NSPoint device=mineTransformPoint(c.transform,point);
                if(!haveBounds){bounds=NSMakeRect(device.x,device.y,0,0);haveBounds=true;}
                else {CGFloat left=std::min(NSMinX(bounds),device.x),bottom=std::min(NSMinY(bounds),device.y);
                    CGFloat right=std::max(NSMaxX(bounds),device.x),top=std::max(NSMaxY(bounds),device.y);
                    bounds=NSMakeRect(left,bottom,right-left,top-bottom);}
            }
            ends.push_back((uint32_t)points.size());
        }
        struct mine_ui_gpu_state state=mineGPUState(c,op==MineStrokePath?c.stroke:c.fill,
            op==MineCopyPath?MINE_UI_COPY:MINE_UI_SOURCE_OVER);
        if(op==MineAddClip || op==MineReplaceClip) {
            uint64_t mask=mine_ui_gpu_clip_path(c.gpu,&state,points.data(),(uint32_t)points.size(),
                ends.data(),(uint32_t)ends.size(),even?MINE_UI_EVEN_ODD:MINE_UI_NONZERO);
            if(!mask){[ctx mineRequireCPU:@"GPU path clip failed"];return;}
            [ctx mineInstallGPUClip:mask bounds:NSIntersectionRect(c.clip,haveBounds?bounds:NSZeroRect)];
        } else if(!points.empty() && mine_ui_gpu_path(c.gpu,&state,points.data(),(uint32_t)points.size(),
                    ends.data(),(uint32_t)ends.size(),even?MINE_UI_EVEN_ODD:MINE_UI_NONZERO))
            [ctx mineRequireCPU:@"GPU path drawing failed"];
        return;
    }
    NSMutableData *mask = nil;
    if (op == MineAddClip || op == MineReplaceClip)
        mask = [NSMutableData dataWithLength:c.width * c.height];
    NSRect used = raster(lines, c, even, op, (uint8_t *)mask.mutableBytes);
    if (mask)
        [ctx mineInstallClip:mask bounds:used];
}
- (void)fill {
    [self minePaint:MineFillPath context:NSGraphicsContext.currentContext];
}
- (void)stroke {
    [self minePaint:MineStrokePath context:NSGraphicsContext.currentContext];
}
- (void)addClip {
    [self minePaint:MineAddClip context:NSGraphicsContext.currentContext];
}
- (void)setClip {
    [self minePaint:MineReplaceClip context:NSGraphicsContext.currentContext];
}
@end
void mineRasterRect(NSGraphicsContext *context, NSRect rect, MinePaint op) {
    [[NSBezierPath bezierPathWithRect:rect] minePaint:op context:context];
}
@implementation NSAffineTransform (NSAffineTransformDrawing)
- (void)concat {
    [NSGraphicsContext.currentContext mineSetTransform:self.transformStruct append:YES];
}
- (void)set {
    [NSGraphicsContext.currentContext mineSetTransform:self.transformStruct append:NO];
}
- (NSBezierPath *)transformBezierPath:(NSBezierPath *)path {
    NSBezierPath *p = [[path copy] autorelease];
    [p transformUsingAffineTransform:self];
    return p;
}
@end
