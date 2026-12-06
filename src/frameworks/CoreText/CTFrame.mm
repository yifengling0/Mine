/* SPDX-License-Identifier: MIT */
#import <CoreText/CoreText.h>
#import <Foundation/Foundation.h>
#import "MineCoreTextInternal.h"
#include <unicode/ubidi.h>
#include <unicode/ubrk.h>
#include <algorithm>
#include <cmath>
#include <vector>

@interface NSObject (MineParagraphStyleSelectors)
- (NSInteger)alignment;
- (NSInteger)lineBreakMode;
@end

const CFStringRef kCTFramePathFillRuleAttributeName=CFSTR("CTFramePathFillRule");
const CFStringRef kCTFrameProgressionAttributeName=CFSTR("CTFrameProgression");

@interface MineCTFramesetter : NSObject { @public CTTypesetterRef typesetter; }
@end
@implementation MineCTFramesetter
- (void)dealloc { CFRelease(typesetter); [super dealloc]; }
@end
@interface MineCTFrame : NSObject {
@public
    NSArray *lines;
    std::vector<CGPoint> origins;
    CGPathRef path;
    CGRect bounds;
    CGSize measured;
    CFRange requested, visible;
    BOOL evenOdd;
}
@end
@implementation MineCTFrame
- (void)dealloc { [lines release]; CGPathRelease(path); [super dealloc]; }
@end

namespace {
struct Segment { CGPoint first, last; };
static double distance(CGPoint first,CGPoint last) { return std::hypot(first.x-last.x,first.y-last.y); }
static CGPoint middle(CGPoint a,CGPoint b) { return {(a.x+b.x)*0.5,(a.y+b.y)*0.5}; }
struct Edges {
    std::vector<Segment> segments;
    CGPoint last{}, start{};
    bool opened=false;
    void line(CGPoint next) {
        if (last.y!=next.y) segments.push_back({last,next});
        last=next;
    }
    void close() { if (opened) line(start); opened=false; }
    bool boundsRectangle(CGRect bounds) const {
        if (segments.size() != 2) return false;
        const Segment &a = segments[0], &b = segments[1];
        return a.first.x == a.last.x && b.first.x == b.last.x &&
            std::min(a.first.x, b.first.x) == CGRectGetMinX(bounds) &&
            std::max(a.first.x, b.first.x) == CGRectGetMaxX(bounds) &&
            a.first.x != b.first.x && a.first.y == b.last.y && a.last.y == b.first.y &&
            std::min(a.first.y, a.last.y) == CGRectGetMinY(bounds) &&
            std::max(a.first.y, a.last.y) == CGRectGetMaxY(bounds);
    }
    void cubic(CGPoint a,CGPoint b,CGPoint c,CGPoint d,unsigned depth=0) {
        double total=distance(a,b)+distance(b,c)+distance(c,d);
        if (depth==10 || total-distance(a,d)<0.2) { line(d); return; }
        CGPoint ab=middle(a,b), bc=middle(b,c), cd=middle(c,d);
        CGPoint abc=middle(ab,bc), bcd=middle(bc,cd), abcd=middle(abc,bcd);
        cubic(a,ab,abc,abcd,depth+1);
        cubic(abcd,bcd,cd,d,depth+1);
    }
};
static void addEdge(void *context,const CGPathElement *element) {
    auto &edges=*static_cast<Edges *>(context);
    const CGPoint *p=element->points;
    switch (element->type) {
    case kCGPathElementMoveToPoint: edges.close(); edges.start=edges.last=p[0]; edges.opened=true; break;
    case kCGPathElementAddLineToPoint: edges.line(p[0]); break;
    case kCGPathElementAddQuadCurveToPoint: {
        CGPoint a=edges.last;
        CGPoint b={a.x+(p[0].x-a.x)*2/3,a.y+(p[0].y-a.y)*2/3};
        CGPoint c={p[1].x+(p[0].x-p[1].x)*2/3,p[1].y+(p[0].y-p[1].y)*2/3};
        edges.cubic(a,b,c,p[1]); break;
    }
    case kCGPathElementAddCurveToPoint: edges.cubic(edges.last,p[0],p[1],p[2]); break;
    case kCGPathElementCloseSubpath: edges.close(); break;
    }
}
struct Interval { double left, right; };
struct Crossing { double x; int direction; };
static std::vector<Interval> spansAt(const Edges &edges,double y,bool evenOdd) {
    std::vector<Crossing> crossings;
    crossings.reserve(edges.segments.size());
    for (const Segment &edge:edges.segments) {
        CGPoint a=edge.first,b=edge.last;
        if (y<std::min(a.y,b.y) || y>=std::max(a.y,b.y)) continue;
        crossings.push_back({a.x+(b.x-a.x)*(y-a.y)/(b.y-a.y),b.y>a.y?1:-1});
    }
    std::sort(crossings.begin(),crossings.end(),[](const Crossing &a,const Crossing &b){return a.x<b.x;});
    std::vector<Interval> spans;
    int winding=0;
    for (size_t i=0; i<crossings.size(); ++i) {
        winding+=crossings[i].direction;
        if (i+1<crossings.size() && (evenOdd?(winding&1):winding) && crossings[i].x<crossings[i+1].x)
            spans.push_back({crossings[i].x,crossings[i+1].x});
    }
    return spans;
}
static std::vector<Interval> commonSpans(const std::vector<Interval> &a,const std::vector<Interval> &b) {
    std::vector<Interval> result;
    size_t i=0,j=0;
    while (i<a.size() && j<b.size()) {
        double start=std::max(a[i].left,b[j].left), stop=std::min(a[i].right,b[j].right);
        if (start<stop) result.push_back({start,stop});
        if (a[i].right<b[j].right) ++i;
        else ++j;
    }
    return result;
}
static Interval lineInterval(const Edges &edges,double top,double bottom,bool evenOdd,bool rightToLeft) {
    double inset=std::min(1e-5,(top-bottom)*0.25);
    auto upper=spansAt(edges,top-inset,evenOdd);
    auto lower=spansAt(edges,bottom+inset,evenOdd);
    auto center=spansAt(edges,(top+bottom)*0.5,evenOdd);
    auto valid=commonSpans(commonSpans(upper,lower),center);
    if (valid.empty()) return {};
    auto widest=std::max_element(valid.begin(),valid.end(),[rightToLeft](const Interval &a,const Interval &b) {
        double widthA=a.right-a.left,widthB=b.right-b.left;
        if (widthA==widthB) return rightToLeft?a.right<b.right:a.left>b.left;
        return widthA<widthB;
    });
    return *widest;
}
struct Paragraph {
    CTTextAlignment alignment=kCTTextAlignmentNatural;
    CTLineBreakMode mode=kCTLineBreakByWordWrapping;
    CTWritingDirection direction=kCTWritingDirectionNatural;
    double firstIndent=0,indent=0,tail=0,multiple=0,maxHeight=0,minHeight=0,spacing=0,before=0,after=0,
        minSpacing=0,maxSpacing=HUGE_VAL;
};
static void readParagraph(NSAttributedString *text,CFIndex index,Paragraph &value) {
    id style=[text attribute:(id)kCTParagraphStyleAttributeName atIndex:index effectiveRange:nullptr];
    if (!style) return;
    if (CFGetTypeID(style)!=CTParagraphStyleGetTypeID()) {
        if ([style respondsToSelector:@selector(alignment)]) value.alignment=(CTTextAlignment)[style alignment];
        if ([style respondsToSelector:@selector(lineBreakMode)]) value.mode=(CTLineBreakMode)[style lineBreakMode];
        return;
    }
    CTParagraphStyleRef ref=(CTParagraphStyleRef)style;
    CTParagraphStyleGetValueForSpecifier(ref,kCTParagraphStyleSpecifierAlignment,sizeof(value.alignment),&value.alignment);
    CTParagraphStyleGetValueForSpecifier(ref,kCTParagraphStyleSpecifierLineBreakMode,sizeof(value.mode),&value.mode);
    CTParagraphStyleGetValueForSpecifier(ref,kCTParagraphStyleSpecifierBaseWritingDirection,sizeof(value.direction),&value.direction);
    const struct { CTParagraphStyleSpecifier spec; double *field; } fields[]={
        {kCTParagraphStyleSpecifierFirstLineHeadIndent,&value.firstIndent},{kCTParagraphStyleSpecifierHeadIndent,&value.indent},
        {kCTParagraphStyleSpecifierTailIndent,&value.tail},{kCTParagraphStyleSpecifierLineHeightMultiple,&value.multiple},
        {kCTParagraphStyleSpecifierMaximumLineHeight,&value.maxHeight},{kCTParagraphStyleSpecifierMinimumLineHeight,&value.minHeight},
        {kCTParagraphStyleSpecifierLineSpacingAdjustment,&value.spacing},{kCTParagraphStyleSpecifierParagraphSpacingBefore,&value.before},
        {kCTParagraphStyleSpecifierParagraphSpacing,&value.after},{kCTParagraphStyleSpecifierMinimumLineSpacing,&value.minSpacing},
        {kCTParagraphStyleSpecifierMaximumLineSpacing,&value.maxSpacing}
    };
    for (const auto &field:fields) CTParagraphStyleGetValueForSpecifier(ref,field.spec,sizeof(*field.field),field.field);
    if (!value.spacing) CTParagraphStyleGetValueForSpecifier(ref,kCTParagraphStyleSpecifierLineSpacing,sizeof(value.spacing),&value.spacing);
}
static bool paragraphBreak(UChar character) {
    return character=='\n' || character=='\r' || character==0x2028 || character==0x2029 || character==0x0085;
}
struct Line { CTLineRef ref=nullptr; CFIndex end=0; double width=0; CGFloat ascent=0,descent=0,leading=0; };
static Line makeLine(CTTypesetterRef typesetter,CFIndex from,CFIndex end) {
    if (end<=from) return {nullptr,end};
    Line result={CTTypesetterCreateLine(typesetter,CFRangeMake(from,end-from)),end};
    result.width=CTLineGetTypographicBounds(result.ref,&result.ascent,&result.descent,&result.leading);
    result.width-=CTLineGetTrailingWhitespaceWidth(result.ref);
    return result;
}
struct LineBreaks {
    UBreakIterator *words=nullptr,*characters=nullptr;
    const std::vector<UChar> &text;
    explicit LineBreaks(const std::vector<UChar> &value):text(value) {
        UErrorCode error=U_ZERO_ERROR;
        words=ubrk_open(UBRK_LINE,nullptr,text.data(),text.size(),&error);
        error=U_ZERO_ERROR;
        characters=ubrk_open(UBRK_CHARACTER,nullptr,text.data(),text.size(),&error);
    }
    ~LineBreaks() { if (words) ubrk_close(words); if (characters) ubrk_close(characters); }
    CFIndex next(UBreakIterator *iterator,CFIndex from,CFIndex end) const {
        if (from>=end) return end;
        if (iterator) {
            int32_t candidate=ubrk_following(iterator,from);
            return candidate==UBRK_DONE?end:std::min((CFIndex)candidate,end);
        }
        CFIndex index=from+1;
        if (index<end && U16_IS_LEAD(text[from]) && U16_IS_TRAIL(text[index])) ++index;
        return index;
    }
};
static Line fittingLine(const LineBreaks &breaks,CTTypesetterRef typesetter,CFIndex from,CFIndex end,
                        CTLineBreakMode mode,double width) {
    if (mode>=kCTLineBreakByClipping) return makeLine(typesetter,from,end);
    Line best={nullptr,from};
    UBreakIterator *iterator=mode==kCTLineBreakByCharWrapping?breaks.characters:breaks.words;
    CFIndex start=from,limit=end;
    for (unsigned pass=0; pass<2; ++pass) {
        for (CFIndex edge=breaks.next(iterator,start,limit); edge>start; edge=breaks.next(iterator,edge,limit)) {
            Line candidate=makeLine(typesetter,from,edge);
            if (!candidate.ref) return best;
            if (candidate.width>width) {
                CFRelease(candidate.ref);
                limit=edge;
                break;
            }
            CFRelease(best.ref);
            best=candidate;
            if (edge==limit) return best;
        }
        if (best.ref || iterator==breaks.characters) return best;
        iterator=breaks.characters;
    }
    return best;
}

static bool placeLines(MineCTFrame *frame,CTTypesetterRef typesetter,NSAttributedString *input,NSRange requested,
                       NSMutableArray *lines) {
    if (!requested.length || CGPathIsEmpty(frame->path)) return true;
    Edges edges;
    CGPathApply(frame->path,&edges,addEdge);
    edges.close();
    std::vector<UChar> text(input.length);
    [input.string getCharacters:text.data() range:NSMakeRange(0,input.length)];
    LineBreaks breaks(text);
    double top=CGRectGetMaxY(frame->bounds), bottom=CGRectGetMinY(frame->bounds);
    if (!std::isfinite(top) || !std::isfinite(bottom) || !std::isfinite(CGRectGetWidth(frame->bounds))) return false;
    const bool rectangle = edges.boundsRectangle(frame->bounds);
    if (rectangle) {
        // Measure from the top so finite line heights still advance within a DBL_MAX rectangle.
        top = 0;
        bottom = -CGRectGetHeight(frame->bounds);
    }
    const double initialTop = top;
    auto availableInterval = [&](double lineHeight, bool rtl) {
        if (rectangle)
            return Interval{CGRectGetMinX(frame->bounds), CGRectGetMaxX(frame->bounds)};
        return lineInterval(edges, top, top - lineHeight, frame->evenOdd, rtl);
    };
    auto retryBelow = [&](double step) {
        const double nextTop = top - step;
        if (rectangle || !(nextTop < top)) return false;
        top = nextTop;
        return true;
    };
    CFIndex cursor=requested.location,stop=NSMaxRange(requested), paragraphEnd=cursor;
    Paragraph paragraph;
    bool first=true,rtl=false;
    CTTypesetterRef directionTypesetter=nullptr;
    @try {
        while (cursor<stop && top>bottom) {
            if (first) {
                paragraph=Paragraph{};
                readParagraph(input,cursor,paragraph);
                paragraphEnd=cursor;
                while (paragraphEnd<stop && !paragraphBreak(text[paragraphEnd])) ++paragraphEnd;
                rtl=paragraph.direction==kCTWritingDirectionRightToLeft ||
                    (paragraph.direction==kCTWritingDirectionNatural && ubidi_getBaseDirection(text.data()+cursor,paragraphEnd-cursor)==UBIDI_RTL);
                CFRelease(directionTypesetter);
                directionTypesetter=nullptr;
                if (paragraph.direction!=kCTWritingDirectionNatural) {
                    directionTypesetter=CTTypesetterCreateWithAttributedStringAndOptions((CFAttributedStringRef)input,
                        (CFDictionaryRef)@{(id)kCTTypesetterOptionForcedEmbeddingLevel:@(rtl?1:0)});
                }
                top-=std::max(0.0,paragraph.before);
            }
            CTTypesetterRef selected=directionTypesetter?:typesetter;
            CFIndex firstCluster=breaks.next(breaks.characters,cursor,paragraphEnd);
            Line estimate=makeLine(selected,cursor,firstCluster);
            if (firstCluster>cursor && !estimate.ref) return false;
            double ascent=estimate.ascent?:9, descent=estimate.descent?:3;
            CFRelease(estimate.ref);
            if (top-ascent-descent<bottom) break;
            double indent=std::max(0.0,first?paragraph.firstIndent:paragraph.indent);
            Interval interval=availableInterval(ascent+descent,rtl);
            auto applyIndents=[&](Interval span) {
                if (rtl) {
                    double base=span.right;
                    span.right-=indent;
                    span.left=paragraph.tail>0?std::max(span.left,base-paragraph.tail):span.left-paragraph.tail;
                } else {
                    double base=span.left;
                    span.left+=indent;
                    span.right=paragraph.tail>0?std::min(span.right,base+paragraph.tail):span.right+paragraph.tail;
                }
                return span;
            };
            interval=applyIndents(interval);
            const double retryStep = std::max(1.0,(ascent+descent)*0.5);
            if (interval.right<=interval.left) {
                if (!retryBelow(retryStep)) break;
                continue;
            }
            Line line=fittingLine(breaks,selected,cursor,paragraphEnd,paragraph.mode,interval.right-interval.left);
            if (cursor<paragraphEnd && !line.ref) {
                if (!retryBelow(retryStep)) break;
                continue;
            }
            if (line.ref && (line.ascent>ascent || line.descent>descent)) {
                ascent=std::max(ascent,(double)line.ascent);
                descent=std::max(descent,(double)line.descent);
                Interval actual=applyIndents(availableInterval(ascent+descent,rtl));
                if (top-ascent-descent<bottom) { CFRelease(line.ref); break; }
                if (actual.right<=actual.left) {
                    CFRelease(line.ref);
                    if (!retryBelow((ascent+descent)*0.5)) break;
                    continue;
                }
                if (line.width>actual.right-actual.left && paragraph.mode<kCTLineBreakByClipping) {
                    CFRelease(line.ref);
                    line=fittingLine(breaks,selected,cursor,paragraphEnd,paragraph.mode,actual.right-actual.left);
                    if (!line.ref) {
                        if (!retryBelow((ascent+descent)*0.5)) break;
                        continue;
                    }
                }
                interval=actual;
            }
            CFIndex next=line.end;
            bool endsParagraph=next==paragraphEnd;
            if (endsParagraph && next<stop) {
                ++next;
                if (next<stop && text[next-1]=='\r' && text[next]=='\n') ++next;
                CFRelease(line.ref);
                line=makeLine(selected,cursor,next);
            }
            if (line.ref) {
                double flush=paragraph.alignment==kCTTextAlignmentCenter?0.5:
                    paragraph.alignment==kCTTextAlignmentRight || (paragraph.alignment==kCTTextAlignmentNatural && rtl)?1.0:0.0;
                double width=interval.right-interval.left;
                double x=interval.left+CTLineGetPenOffsetForFlush(line.ref,flush,width);
                @try {
                    frame->measured.width=std::max(frame->measured.width,indent+line.width);
                    frame->measured.height=std::max(frame->measured.height,initialTop-top+ascent+descent);
                    [lines addObject:(id)line.ref];
                    frame->origins.push_back({x-frame->bounds.origin.x,top-ascent-bottom});
                } @finally { CFRelease(line.ref); }
            }
            double height=(ascent+descent)*(paragraph.multiple>0?paragraph.multiple:1.0);
            if (paragraph.maxHeight>0) height=std::min(height,paragraph.maxHeight);
            height=std::max(height,paragraph.minHeight);
            double spacing=std::min(std::max((double)line.leading+paragraph.spacing,paragraph.minSpacing),paragraph.maxSpacing);
            top-=std::max(1.0,height+spacing);
            if (endsParagraph) top-=std::max(0.0,paragraph.after);
            cursor=next;
            first=endsParagraph;
        }
    } @finally { CFRelease(directionTypesetter); }
    frame->visible=CFRangeMake(requested.location,cursor-requested.location);
    return true;
}
}

CTFramesetterRef CTFramesetterCreateWithAttributedString(CFAttributedStringRef value) {
    CTTypesetterRef typesetter=CTTypesetterCreateWithAttributedString(value);
    if (!typesetter) return nullptr;
    MineCTFramesetter *setter=[MineCTFramesetter new];
    if (!setter) { CFRelease(typesetter); return nullptr; }
    setter->typesetter=typesetter;
    return (CTFramesetterRef)setter;
}
CTTypesetterRef CTFramesetterGetTypesetter(CTFramesetterRef ref) {
    return [(id)ref isKindOfClass:MineCTFramesetter.class]?((MineCTFramesetter *)ref)->typesetter:nullptr;
}
CTFrameRef CTFramesetterCreateFrame(CTFramesetterRef ref,CFRange range,CGPathRef path,CFDictionaryRef attributes) {
    CTTypesetterRef typesetter=CTFramesetterGetTypesetter(ref);
    NSAttributedString *input=mine_cttypesetter_attributed_string(typesetter);
    if (!input || !path || CFGetTypeID(path)!=CGPathGetTypeID() ||
        (attributes && ![(id)attributes isKindOfClass:NSDictionary.class]) || range.location<0 || range.length<0 ||
        (NSUInteger)range.location>input.length || (NSUInteger)range.length>input.length-range.location) return nullptr;
    NSNumber *progression=[(NSDictionary *)attributes objectForKey:(id)kCTFrameProgressionAttributeName];
    if (progression && (![progression isKindOfClass:NSNumber.class] || [progression unsignedIntValue]!=kCTFrameProgressionTopToBottom)) return nullptr;
    NSNumber *fill=[(NSDictionary *)attributes objectForKey:(id)kCTFramePathFillRuleAttributeName];
    if (fill && (![fill isKindOfClass:NSNumber.class] || [fill unsignedIntValue]>kCTFramePathFillWindingNumber)) return nullptr;
    @autoreleasepool {
        MineCTFrame *frame=[MineCTFrame new];
        if (!frame) return nullptr;
        @try {
            frame->path=CGPathCreateCopy(path);
            if (!frame->path) { [frame release]; return nullptr; }
            frame->bounds=CGPathGetPathBoundingBox(path);
            frame->requested=range;
            frame->visible=CFRangeMake(range.location,0);
            frame->evenOdd=[fill unsignedIntValue]!=kCTFramePathFillWindingNumber;
            NSUInteger length=range.length?:input.length-range.location;
            NSMutableArray *lines=[NSMutableArray array];
            try {
                if (!placeLines(frame,typesetter,input,NSMakeRange(range.location,length),lines)) { [frame release]; return nullptr; }
            } catch (const std::bad_alloc &) { [frame release]; return nullptr; }
            frame->lines=[lines copy];
            return (CTFrameRef)frame;
        } @catch (id error) { [frame release]; @throw; }
    }
}
CFArrayRef CTFrameGetLines(CTFrameRef ref) {
    return [(id)ref isKindOfClass:MineCTFrame.class]?(CFArrayRef)((MineCTFrame *)ref)->lines:nullptr;
}
CFRange CTFrameGetStringRange(CTFrameRef ref) {
    return [(id)ref isKindOfClass:MineCTFrame.class]?((MineCTFrame *)ref)->requested:CFRangeMake(0,0);
}
CGSize CTFramesetterSuggestFrameSizeWithConstraints(CTFramesetterRef ref,CFRange range,CFDictionaryRef attributes,
                                                    CGSize constraints,CFRange *fit) {
    if (fit) *fit=CFRangeMake(range.location,0);
    if (!(constraints.width>0 && constraints.height>0)) return CGSizeZero;
    // Keep unconstrained layout inside the precise coordinate range of the
    // path-intersection scanner, including its subpixel baseline offsets.
    constexpr double extent=0x1p40;
    CGRect bounds=CGRectMake(0,0,std::min(constraints.width,extent),std::min(constraints.height,extent));
    CGPathRef path=CGPathCreateWithRect(bounds,nullptr);
    if (!path) return CGSizeZero;
    CTFrameRef frame=CTFramesetterCreateFrame(ref,range,path,attributes);
    CGPathRelease(path);
    if (!frame) return CGSizeZero;
    MineCTFrame *value=(MineCTFrame *)frame;
    if (fit) *fit=value->visible;
    CGSize size=value->measured;
    CFRelease(frame);
    return CGSizeMake(std::min(constraints.width,size.width),std::min(constraints.height,size.height));
}
CFRange CTFrameGetVisibleStringRange(CTFrameRef ref) {
    return [(id)ref isKindOfClass:MineCTFrame.class]?((MineCTFrame *)ref)->visible:CFRangeMake(0,0);
}
void CTFrameGetLineOrigins(CTFrameRef ref,CFRange range,CGPoint *output) {
    if (!output || range.location<0 || range.length<0 || ![(id)ref isKindOfClass:MineCTFrame.class]) return;
    const auto &origins=((MineCTFrame *)ref)->origins;
    size_t start=range.location;
    if (start>=origins.size()) return;
    size_t count=range.length?std::min((size_t)range.length,origins.size()-start):origins.size()-start;
    std::copy_n(origins.data()+start,count,output);
}
void CTFrameDraw(CTFrameRef ref,CGContextRef context) {
    if (!context || ![(id)ref isKindOfClass:MineCTFrame.class]) return;
    MineCTFrame *frame=(MineCTFrame *)ref;
    CGContextSaveGState(context);
    @try {
        CGContextBeginPath(context);
        CGContextAddPath(context,frame->path);
        if (frame->evenOdd) CGContextEOClip(context);
        else CGContextClip(context);
        for (size_t index=0; index<frame->origins.size(); ++index) {
            CGPoint origin=frame->origins[index];
            CGContextSetTextPosition(context,origin.x+frame->bounds.origin.x,origin.y+frame->bounds.origin.y);
            CTLineDraw((CTLineRef)frame->lines[index],context);
        }
    } @finally { CGContextRestoreGState(context); }
}
