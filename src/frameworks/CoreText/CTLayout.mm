/* SPDX-License-Identifier: MIT -- Mine-owned CoreText line/run implementation. */
#import <Foundation/Foundation.h>
#import <CoreText/CoreText.h>
#import "MineCoreTextInternal.h"
#import "../CoreGraphics/MineContextInternal.h"
#include <mine/font_data_abi.h>
#include "GraphemeState.hpp"
#include "LigatureFeatures.h"
#include <unicode/ubidi.h>
#include <unicode/uscript.h>
#include <unicode/uchar.h>
#include <algorithm>
#include <cmath>
#include <cstdint>
#include <cstring>
#include <set>
#include <vector>

namespace {
struct Font {
    CTFontRef value=nullptr;
    explicit Font(CTFontRef f=nullptr):value(f){}
    Font(const Font &f):value(f.value?(CTFontRef)CFRetain(f.value):nullptr){}
    Font(Font &&f)noexcept:value(f.value){f.value=nullptr;}
    Font &operator=(const Font &f){if(this!=&f){if(f.value)CFRetain(f.value);if(value)CFRelease(value);value=f.value;}return *this;}
    ~Font(){if(value)CFRelease(value);}
};
struct Piece { uint32_t start,end;Font font;std::vector<mine_glyph> glyphs; };
struct Span {uint32_t start,end;bool backward;};
static uint32_t scalar(const std::vector<uint16_t> &text,uint32_t &i,uint32_t end) {
    uint32_t cp=text[i++];if(cp>=0xd800&&cp<=0xdbff&&i<end&&text[i]>=0xdc00&&text[i]<=0xdfff)cp=0x10000+((cp-0xd800)<<10)+text[i++]-0xdc00;return cp;
}
static bool resolved(CFRange range,NSUInteger count,NSRange &out) {
    if(range.location<0||range.length<0||(uint64_t)range.location>count)return false;
    NSUInteger length=range.length?range.length:count-range.location;
    if(length>count-(NSUInteger)range.location)return false;
    out=NSMakeRange(range.location,length);return true;
}
static bool number(id value,double &answer) {
    if(![value isKindOfClass:NSNumber.class])return false;answer=[value doubleValue];return std::isfinite(answer);
}
static bool identity(CGAffineTransform m){return m.a==1&&m.b==0&&m.c==0&&m.d==1&&m.tx==0&&m.ty==0;}
static uint32_t tag(const char *s){return ((uint32_t)(uint8_t)s[0]<<24)|((uint32_t)(uint8_t)s[1]<<16)|((uint32_t)(uint8_t)s[2]<<8)|(uint8_t)s[3];}
static void feature(std::vector<mine_font_feature> &out,const char *name,uint32_t value,uint32_t start,uint32_t end){out.push_back({tag(name),value,start,end});}
/* Public AAT feature identifiers, translated to their OpenType equivalents.
 * Unsupported requests fail the line rather than silently using defaults. */
static bool features(CTFontRef font,uint32_t start,uint32_t end,std::vector<mine_font_feature> &out) {
    id array=(id)CTFontCopyAttribute(font,kCTFontFeatureSettingsAttribute);
    @try {
        if(!array)return true;if(![array isKindOfClass:NSArray.class])return false;
        for(id entry in array) {
            if(![entry isKindOfClass:NSDictionary.class])return false;
            NSString *openTypeTag=[entry objectForKey:(id)kCTFontOpenTypeFeatureTag];
            if(openTypeTag) {
                double openTypeValue;
                if(![openTypeTag isKindOfClass:NSString.class] || openTypeTag.length!=4 || strlen(openTypeTag.UTF8String)!=4 ||
                    !number([entry objectForKey:(id)kCTFontOpenTypeFeatureValue],openTypeValue) ||
                    openTypeValue<0 || openTypeValue>UINT32_MAX || openTypeValue!=std::floor(openTypeValue))return false;
                feature(out,openTypeTag.UTF8String,(uint32_t)openTypeValue,start,end);
                continue;
            }
            double kind,selector;
            if(!number([entry objectForKey:(id)kCTFontFeatureTypeIdentifierKey],kind)||!number([entry objectForKey:(id)kCTFontFeatureSelectorIdentifierKey],selector)||kind!=std::floor(kind)||selector!=std::floor(selector)||selector<0||selector>UINT16_MAX)return false;
            const char *name=nullptr;uint32_t value=0;
            if(kind==1) {
                switch((int)selector) {
                    case 0:case 1:name="rlig";value=selector==0;break;
                    case 2:case 3:name="liga";value=selector==2;break;
                    case 4:case 5:name="dlig";value=selector==4;break;
                    case 18:case 19:name="clig";value=selector==18;break;
                    case 20:case 21:name="hlig";value=selector==20;break;
                    default:return false;
                }
            } else if(kind==6&&(selector==0||selector==1)) {
                feature(out,"tnum",selector==0,start,end);name="pnum";value=selector==1;
            } else if((kind==37||kind==38)&&(selector==0||selector==1)) {
                name=kind==37?"smcp":"c2sc";value=selector==1;
            } else return false;
            feature(out,name,value,start,end);
        }
        return true;
    } @finally { [array release]; }
}
static bool shape(CTFontRef font,const std::vector<uint16_t> &text,uint32_t start,uint32_t end,mine_font_shape_options options,std::vector<mine_glyph> &out) {
    uint64_t native=mine_ctfont_native(font);if(!native)return false;
    int32_t n=mine_font_shape_with_options(native,text.data(),text.size(),start,end-start,&options,nullptr,0,nullptr);if(n<0)return false;
    out.resize(n);
    if(n&&mine_font_shape_with_options(native,text.data(),text.size(),start,end-start,&options,out.data(),out.size(),nullptr)!=n)return false;
    return std::all_of(out.begin(),out.end(),[&](const mine_glyph &g){return g.cluster>=start&&g.cluster<end&&g.glyph<=UINT16_MAX;});
}
static bool fallback(CTFontRef font,const std::vector<uint16_t> &text,uint32_t start,uint32_t end,mine_font_shape_options options,std::vector<Piece> &pieces) {
    id cascade=(id)CTFontCopyAttribute(font,kCTFontCascadeListAttribute);
    @try {
        if(!cascade) {
            Piece p{start,end,Font((CTFontRef)CFRetain(font)),{}};
            if(!shape(font,text,start,end,options,p.glyphs))return false;pieces.push_back(std::move(p));return true;
        }
        if(![cascade isKindOfClass:NSArray.class])return false;
        options.flags|=MINE_FONT_SHAPE_NO_FALLBACK;
        std::vector<mine_glyph> original;if(!shape(font,text,start,end,options,original))return false;
        std::set<uint32_t> clusters,missing,unsafe;
        for(const auto &g:original){clusters.insert(g.cluster);if(!g.glyph)missing.insert(g.cluster);if(g.reserved&MINE_FONT_GLYPH_UNSAFE_TO_BREAK)unsafe.insert(g.cluster);}
        std::vector<uint32_t> bounds{start};mine::text::GraphemeState state;
        for(uint32_t i=start;i<end;) {
            uint32_t before=i,cp=scalar(text,i,end);uint8_t property=mine::text::property(cp);
            if(before>start&&state.boundary(property)&&clusters.count(before)&&!unsafe.count(before))bounds.push_back(before);
            state.consume(property);
        }
        bounds.push_back(end);
        std::vector<Font> candidates;
        for(id descriptor in cascade) {
            CGAffineTransform inherited=mine_ctfont_matrix(font);
            CTFontRef candidate=CTFontCreateWithFontDescriptor((CTFontDescriptorRef)descriptor,CTFontGetSize(font),&inherited);
            if(!candidate)return false;candidates.emplace_back(candidate);
        }
        struct Item {uint32_t start,end;CTFontRef font;};std::vector<Item> items;
        for(size_t i=1;i<bounds.size();i++) {
            uint32_t a=bounds[i-1],b=bounds[i];CTFontRef selected=font;auto it=missing.lower_bound(a);
            if(it!=missing.end()&&*it<b)for(const auto &candidate:candidates) {
                std::vector<mine_glyph> trial;
                if(!shape(candidate.value,text,a,b,options,trial))return false;
                if(!trial.empty()&&std::none_of(trial.begin(),trial.end(),[](const mine_glyph &g){return !g.glyph;})){selected=candidate.value;break;}
            }
            if(!items.empty()&&items.back().font==selected)items.back().end=b;
            else items.push_back({a,b,selected});
        }
        if(options.direction==MINE_FONT_DIRECTION_RTL||options.direction==MINE_FONT_DIRECTION_BTT)std::reverse(items.begin(),items.end());
        for(const auto &item:items) {
            Piece p{item.start,item.end,Font((CTFontRef)CFRetain(item.font)),{}};
            if(item.font==font)for(const auto &g:original){if(g.cluster>=item.start&&g.cluster<item.end)p.glyphs.push_back(g);}
            else {
                if(!shape(item.font,text,item.start,item.end,options,p.glyphs))return false;
                if(std::any_of(p.glyphs.begin(),p.glyphs.end(),[](const mine_glyph &g){return !g.glyph;})) {
                    p.font=Font((CTFontRef)CFRetain(font));p.glyphs.clear();
                    for(const auto &g:original)if(g.cluster>=item.start&&g.cluster<item.end)p.glyphs.push_back(g);
                }
            }
            pieces.push_back(std::move(p));
        }
        return true;
    } @finally { [cascade release]; }
}
}
@interface MineCTRun : NSObject {
@public
    NSDictionary *attributes;
    std::vector<CGGlyph> glyphs;
    std::vector<CGPoint> positions;
    std::vector<CFIndex> indices;
    std::vector<double> widths;
    std::vector<CGSize> advances;
    CFRange stringRange;
    CTRunStatus status;
    CGFloat ascent,descent,leading;
}
@end
@implementation MineCTRun
- (void)dealloc{[attributes release];[super dealloc];}
@end
const CFStringRef kCTRunDelegateAttributeName = (CFStringRef)@"CTRunDelegate";

@interface MineCTRunDelegate : NSObject {
@public
    CTRunDelegateCallbacks callbacks;
    void *context;
}
@end
@implementation MineCTRunDelegate
- (void)dealloc {
    if (callbacks.dealloc) callbacks.dealloc(context);
    [super dealloc];
}
@end

CFTypeID CTRunGetTypeID(void) { return (CFTypeID)MineCTRun.class; }
CFTypeID CTRunDelegateGetTypeID(void) { return (CFTypeID)MineCTRunDelegate.class; }
CTRunDelegateRef CTRunDelegateCreate(const CTRunDelegateCallbacks *callbacks, void *context) {
    if (!callbacks || callbacks->version != kCTRunDelegateVersion1) return nullptr;
    MineCTRunDelegate *delegate = [MineCTRunDelegate new];
    if (!delegate) return nullptr;
    delegate->context = context;
    delegate->callbacks = *callbacks;
    return (CTRunDelegateRef)delegate;
}
void *CTRunDelegateGetRefCon(CTRunDelegateRef ref) {
    MineCTRunDelegate *delegate = (MineCTRunDelegate *)ref;
    return [delegate isKindOfClass:MineCTRunDelegate.class] ? delegate->context : nullptr;
}
@interface MineCTLine : NSObject {
@public
    NSArray *runs;
    CFIndex glyphCount;
    NSString *source;
    bool rightToLeft, horizontal;
    CFRange stringRange;
    double trailing;
    CGPoint advance;
}
@end
@implementation MineCTLine
- (void)dealloc{[runs release];[source release];[super dealloc];}
@end
@interface MineCTTypesetter : NSObject {
@public
    NSAttributedString *input;
    NSDictionary *options;
    std::vector<uint16_t> units;
    UBiDi *bidi;
    int forced;
}
@end
@implementation MineCTTypesetter
- (void)dealloc{if(bidi)ubidi_close(bidi);[input release];[options release];[super dealloc];}
@end
NSAttributedString *mine_cttypesetter_attributed_string(CTTypesetterRef ref) {
    return [(id)ref isKindOfClass:MineCTTypesetter.class]?((MineCTTypesetter *)ref)->input:nil;
}
namespace {
static bool spans(MineCTTypesetter *setter,NSRange range,std::vector<Span> &result) {
    uint32_t start=range.location,end=NSMaxRange(range);
    if(start==end)return true;
    if(setter->forced>=0){result.push_back({start,end,(setter->forced&1)!=0});return true;}
    for(uint32_t p=start;p<end;) {
        UErrorCode error=U_ZERO_ERROR;int32_t limit=0;
        ubidi_getParagraph(setter->bidi,p,nullptr,&limit,nullptr,&error);if(U_FAILURE(error)||limit<=(int32_t)p)return false;
        uint32_t stop=std::min(end,(uint32_t)limit);UBiDi *line=ubidi_open();if(!line)return false;
        ubidi_setLine(setter->bidi,p,stop,line,&error);
        int32_t count=U_SUCCESS(error)?ubidi_countRuns(line,&error):0;
        if(U_FAILURE(error)){ubidi_close(line);return false;}
        for(int32_t i=0;i<count;i++){int32_t from=0,n=0;UBiDiDirection direction=ubidi_getVisualRun(line,i,&from,&n);result.push_back({p+(uint32_t)from,p+(uint32_t)(from+n),direction==UBIDI_RTL});}
        ubidi_close(line);p=stop;
    }
    return true;
}
struct Item {uint32_t start,end,script;NSDictionary *attributes;bool backward;};
static bool appendAttachment(NSMutableArray *runs, const Item &item, MineCTRunDelegate *delegate, CGPoint &pen) {
    if (![delegate isKindOfClass:MineCTRunDelegate.class]) return false;
    const auto &metrics = delegate->callbacks;
    const CGFloat width = metrics.getWidth ? metrics.getWidth(delegate->context) : 0;
    const CGFloat ascent = metrics.getAscent ? metrics.getAscent(delegate->context) : 0;
    const CGFloat descent = metrics.getDescent ? metrics.getDescent(delegate->context) : 0;
    if (!std::isfinite(width) || !std::isfinite(ascent) || !std::isfinite(descent)) return false;
    MineCTRun *run = [[[MineCTRun alloc] init] autorelease];
    run->attributes = [item.attributes copy];
    run->stringRange = CFRangeMake(item.start, item.end - item.start);
    run->positions.push_back(pen);
    run->glyphs.push_back(0);
    run->widths.push_back(width);
    run->advances.push_back(CGSizeMake(width, 0));
    run->indices.push_back(item.start);
    run->ascent = ascent;
    run->descent = descent;
    if (item.backward) run->status = kCTRunStatusRightToLeft;
    [runs addObject:run];
    pen.x += width;
    return true;
}
static bool items(MineCTTypesetter *setter,Span span,std::vector<Item> &out) {
    // Attribute boundaries are semantic shaping boundaries. Within one style,
    // script itemization preserves complete graphemes and inherited marks.
    for(uint32_t p=span.start;p<span.end;) {
        NSRange effective;NSDictionary *attrs=[setter->input attributesAtIndex:p effectiveRange:&effective];
        uint32_t stop=std::min(span.end,(uint32_t)NSMaxRange(effective));if(stop<=p)return false;
        struct Cluster {uint32_t start,end;UScriptCode script;};std::vector<Cluster> groups;
        mine::text::GraphemeState state;
        for(uint32_t i=p;i<stop;) {
            uint32_t before=i,cp=scalar(setter->units,i,stop);uint8_t flags=mine::text::property(cp);
            UErrorCode error=U_ZERO_ERROR;UScriptCode script=uscript_getScript(cp,&error);if(U_FAILURE(error))return false;
            if(groups.empty()||state.boundary(flags))groups.push_back({before,i,script});
            else {groups.back().end=i;if(groups.back().script==USCRIPT_COMMON||groups.back().script==USCRIPT_INHERITED)groups.back().script=script;}
            state.consume(flags);
        }
        UScriptCode previous=USCRIPT_INVALID_CODE;
        for(auto &g:groups){if(g.script==USCRIPT_COMMON||g.script==USCRIPT_INHERITED||g.script==USCRIPT_UNKNOWN)g.script=previous;else previous=g.script;}
        UScriptCode next=USCRIPT_LATIN;
        for(auto i=groups.rbegin();i!=groups.rend();i++){if(i->script==USCRIPT_INVALID_CODE)i->script=next;else next=i->script;}
        for(const auto &g:groups) {
            const char *name=uscript_getShortName(g.script);uint32_t script=name&&std::strlen(name)==4?tag(name):0;
            if(!out.empty()&&out.back().end==g.start&&out.back().script==script&&out.back().attributes==attrs)out.back().end=g.end;
            else out.push_back({g.start,g.end,script,attrs,span.backward});
        }
        p=stop;
    }
    if(span.backward)std::reverse(out.begin(),out.end());return true;
}
static bool append(NSMutableArray *runs,const Piece &piece,NSDictionary *attrs,const Item &item,bool vertical,double kern,uint32_t lineEnd,CGPoint &pen,uint32_t trailingStart,double &trailing) {
    if(piece.glyphs.empty())return true;
    std::set<uint32_t> allClusters;for(const auto &g:piece.glyphs)allClusters.insert(g.cluster);allClusters.insert(piece.end);
    size_t begin=0;
    while(begin<piece.glyphs.size()) {
        size_t end=begin+1;uint32_t slot=piece.glyphs[begin].font_slot;while(end<piece.glyphs.size()&&piece.glyphs[end].font_slot==slot)++end;
        Font owner(mine_ctfont_copy_slot(piece.font.value,slot));if(!owner.value)return false;
        MineCTRun *run=[MineCTRun new];
        @try {
            NSMutableDictionary *attributes=[attrs mutableCopy];
            @try { [attributes setObject:(id)owner.value forKey:(id)kCTFontAttributeName];run->attributes=[attributes copy]; }
            @finally { [attributes release]; }
            run->ascent=CTFontGetAscent(owner.value);run->descent=CTFontGetDescent(owner.value);run->leading=CTFontGetLeading(owner.value);
            CGAffineTransform m=mine_ctfont_matrix(owner.value);
            if(!identity(m))run->status|=kCTRunStatusHasNonIdentityMatrix;
            if(item.backward)run->status|=kCTRunStatusRightToLeft;
            uint32_t first=UINT32_MAX,last=0;double axisScale=vertical?std::hypot(m.c,m.d):std::hypot(m.a,m.b);
            for(size_t i=begin;i<end;i++) {
                const auto &g=piece.glyphs[i];auto next=allClusters.upper_bound(g.cluster);if(next==allClusters.end())return false;
                first=std::min(first,g.cluster);last=std::max(last,*next);
                run->glyphs.push_back(g.glyph);run->indices.push_back(g.cluster);
                run->positions.push_back({pen.x+m.a*g.xOffset+m.c*g.yOffset+m.tx,pen.y+m.b*g.xOffset+m.d*g.yOffset+m.ty});
                double x=g.xAdvance,y=g.yAdvance;
                bool afterCluster=i+1==piece.glyphs.size()||piece.glyphs[i+1].cluster!=g.cluster;
                // Explicit kern replaces contextual kern, and shifts the next
                // character. Never put a final tracking gap after the line.
                double extra=afterCluster&&*next<lineEnd?kern:0;
                if(vertical)y+=(item.backward?extra:-extra);else x+=extra;
                run->advances.push_back({m.a*x+m.c*y,m.b*x+m.d*y});
                double width=(vertical?(item.backward?y:-y):x)*axisScale;run->widths.push_back(width);
                if(g.cluster>=trailingStart)trailing+=width;
                pen.x+=m.a*x+m.c*y;pen.y+=m.b*x+m.d*y;
            }
            run->stringRange=CFRangeMake(first,last-first);
            for(size_t i=1;i<run->indices.size();i++)if(item.backward?run->indices[i]>run->indices[i-1]:run->indices[i]<run->indices[i-1])run->status|=kCTRunStatusNonMonotonic;
            [runs addObject:run];
        } @finally { [run release]; }
        begin=end;
    }
    return true;
}
static MineCTLine *makeLine(MineCTTypesetter *setter,NSRange range) {
    std::vector<Span> visual;if(!spans(setter,range,visual))return nil;
    uint32_t trailingStart=NSMaxRange(range);
    while(trailingStart>range.location) {
        uint32_t p=trailingStart-1;if(setter->units[p]>=0xdc00&&setter->units[p]<=0xdfff&&p>range.location&&setter->units[p-1]>=0xd800&&setter->units[p-1]<=0xdbff)--p;
        uint32_t q=p,cp=scalar(setter->units,q,trailingStart);if(!u_isUWhiteSpace(cp))break;trailingStart=p;
    }
    NSMutableArray *runs=[NSMutableArray new];CGPoint pen={0,0};double trailing=0;bool allHorizontal=true;
    @try {
        for(const auto &span:visual) {
            std::vector<Item> logical;if(!items(setter,span,logical))return nil;
            for(const auto &item:logical) {
                MineCTRunDelegate *attachment = item.attributes[(id)kCTRunDelegateAttributeName];
                if (attachment) {
                    if (!appendAttachment(runs, item, attachment, pen)) return nil;
                    continue;
                }
                id fontValue=[item.attributes objectForKey:(id)kCTFontAttributeName];
                Font font(fontValue?(CTFontRef)CFRetain(fontValue):CTFontCreateUIFontForLanguage(kCTFontUIFontSystem,12,nullptr));
                if(!font.value||!mine_ctfont_native(font.value))return nil;
                id verticalValue=[item.attributes objectForKey:(id)kCTVerticalFormsAttributeName];double verticalNumber=0;
                if(verticalValue&&!number(verticalValue,verticalNumber))return nil;bool vertical=verticalNumber!=0;allHorizontal&=!vertical;
                std::vector<mine_font_feature> settings;if(!features(font.value,item.start,item.end,settings))return nil;
                id ligatureValue=[item.attributes objectForKey:(id)kCTLigatureAttributeName];
                if(ligatureValue) {
                    double level=0;
                    if(!number(ligatureValue,level)||level!=std::floor(level)||level<0||level>2)return nil;
                    // Required shaping remains active. Explicit run attributes
                    // control optional ligatures after descriptor features.
                    mine_font_feature ligatures[4];
                    mine_ligature_features((uint32_t)level,item.start,item.end,ligatures);
                    settings.insert(settings.end(),ligatures,ligatures+4);
                }
                id kernValue=[item.attributes objectForKey:(id)kCTKernAttributeName];double kern=0;
                if(kernValue){if(!number(kernValue,kern))return nil;feature(settings,"kern",0,item.start,item.end);feature(settings,"vkrn",0,item.start,item.end);}
                NSString *language=item.attributes[(id)kCTLanguageAttributeName] ?: item.attributes[@"NSLanguage"];
                if(language&&![language isKindOfClass:NSString.class])return nil;
                mine_font_shape_options opts{};opts.direction=vertical?(item.backward?MINE_FONT_DIRECTION_BTT:MINE_FONT_DIRECTION_TTB):(item.backward?MINE_FONT_DIRECTION_RTL:MINE_FONT_DIRECTION_LTR);
                opts.script=item.script;opts.features=settings.data();opts.feature_count=settings.size();opts.language=language.UTF8String;
                std::vector<Piece> pieces;if(!fallback(font.value,setter->units,item.start,item.end,opts,pieces))return nil;
                for(const auto &piece:pieces)if(!append(runs,piece,item.attributes,item,vertical,kern,NSMaxRange(range),pen,trailingStart,trailing))return nil;
            }
        }
        // CoreText's RTL line origin excludes trailing logical whitespace.
        bool backward=setter->forced>=0?(setter->forced&1)!=0:false;
        if(setter->forced<0&&range.length){UErrorCode error=U_ZERO_ERROR;UBiDiLevel level=0;ubidi_getParagraph(setter->bidi,range.location,nullptr,nullptr,&level,&error);if(U_FAILURE(error))return nil;backward=(level&1)!=0;}
        if(backward&&allHorizontal&&trailing)for(MineCTRun *run in runs)for(auto &p:run->positions)p.x-=trailing;
        MineCTLine *line=[MineCTLine new];
        line->runs=[runs copy];line->trailing=trailing;line->advance=pen;
        line->source=[setter->input.string retain];line->rightToLeft=backward;line->horizontal=allHorizontal;
        line->stringRange=CFRangeMake(range.location,range.length);
        for(MineCTRun *run in runs)line->glyphCount+=static_cast<CFIndex>(run->glyphs.size());
        return line;
    } @finally { [runs release]; }
}
}
CTTypesetterRef CTTypesetterCreateWithAttributedStringAndOptions(CFAttributedStringRef input,CFDictionaryRef options) {
    if(![(id)input isKindOfClass:NSAttributedString.class]||(options&&![(id)options isKindOfClass:NSDictionary.class]))return nullptr;
    MineCTTypesetter *setter=[MineCTTypesetter new];setter->forced=-1;
    @try {
        setter->input=[(NSAttributedString *)input copy];setter->options=[(NSDictionary *)options copy];
        if(setter->input.length>INT32_MAX){[setter release];return nullptr;}
        setter->units.resize(setter->input.length);if(!setter->units.empty())[setter->input.string getCharacters:(unichar *)setter->units.data()];
        id level=[setter->options objectForKey:(id)kCTTypesetterOptionForcedEmbeddingLevel];
        if(level){double n;if(!number(level,n)||n<0||n>UBIDI_MAX_EXPLICIT_LEVEL||n!=std::floor(n)){[setter release];return nullptr;}setter->forced=n;}
        if(setter->forced<0&&!setter->units.empty()) {
            setter->bidi=ubidi_open();if(!setter->bidi){[setter release];return nullptr;}
            UErrorCode error=U_ZERO_ERROR;ubidi_setPara(setter->bidi,setter->units.data(),setter->units.size(),UBIDI_DEFAULT_LTR,nullptr,&error);
            if(U_FAILURE(error)){[setter release];return nullptr;}
        }
        return (CTTypesetterRef)setter;
    } @catch(id error){[setter release];@throw;}
}
CTLineRef CTTypesetterCreateLine(CTTypesetterRef ref,CFRange requested) {
    if(![(id)ref isKindOfClass:MineCTTypesetter.class])return nullptr;MineCTTypesetter *setter=(MineCTTypesetter *)ref;NSRange range;
    if(!resolved(requested,setter->units.size(),range))return nullptr;
    try{return (CTLineRef)makeLine(setter,range);}catch(const std::bad_alloc &){return nullptr;}
}
CFIndex CTLineGetGlyphCount(CTLineRef line) {
    return [(id)line isKindOfClass:MineCTLine.class]?((MineCTLine *)line)->glyphCount:0;
}
CFArrayRef CTLineGetGlyphRuns(CTLineRef line){return [(id)line isKindOfClass:MineCTLine.class]?(CFArrayRef)((MineCTLine *)line)->runs:nullptr;}
CFRange CTLineGetStringRange(CTLineRef line){return [(id)line isKindOfClass:MineCTLine.class]?((MineCTLine *)line)->stringRange:CFRangeMake(0,0);}
double CTLineGetTrailingWhitespaceWidth(CTLineRef line){return [(id)line isKindOfClass:MineCTLine.class]?((MineCTLine *)line)->trailing:0;}
double CTLineGetPenOffsetForFlush(CTLineRef line,CGFloat factor,double width) {
    if (![(id)line isKindOfClass:MineCTLine.class] || !std::isfinite(factor) || !std::isfinite(width)) return 0;
    double occupied=CTLineGetTypographicBounds(line,nullptr,nullptr,nullptr)-CTLineGetTrailingWhitespaceWidth(line);
    return std::clamp((double)factor,0.0,1.0)*(width-occupied);
}
CFDictionaryRef CTRunGetAttributes(CTRunRef run){return [(id)run isKindOfClass:MineCTRun.class]?(CFDictionaryRef)((MineCTRun *)run)->attributes:nullptr;}
CFIndex CTRunGetGlyphCount(CTRunRef run){return [(id)run isKindOfClass:MineCTRun.class]?((MineCTRun *)run)->glyphs.size():0;}
const CGGlyph *CTRunGetGlyphsPtr(CTRunRef run){return CTRunGetGlyphCount(run)?((MineCTRun *)run)->glyphs.data():nullptr;}
const CGPoint *CTRunGetPositionsPtr(CTRunRef run){return CTRunGetGlyphCount(run)?((MineCTRun *)run)->positions.data():nullptr;}
const CFIndex *CTRunGetStringIndicesPtr(CTRunRef run){return CTRunGetGlyphCount(run)?((MineCTRun *)run)->indices.data():nullptr;}
void CTRunGetGlyphs(CTRunRef run,CFRange range,CGGlyph *buffer){NSRange r;if(buffer&&[(id)run isKindOfClass:MineCTRun.class]&&resolved(range,CTRunGetGlyphCount(run),r)&&r.length)std::memcpy(buffer,((MineCTRun *)run)->glyphs.data()+r.location,r.length*sizeof(*buffer));}
void CTRunGetPositions(CTRunRef run,CFRange range,CGPoint *buffer){NSRange r;if(buffer&&[(id)run isKindOfClass:MineCTRun.class]&&resolved(range,CTRunGetGlyphCount(run),r)&&r.length)std::memcpy(buffer,((MineCTRun *)run)->positions.data()+r.location,r.length*sizeof(*buffer));}
void CTRunGetStringIndices(CTRunRef run,CFRange range,CFIndex *buffer){NSRange r;if(buffer&&[(id)run isKindOfClass:MineCTRun.class]&&resolved(range,CTRunGetGlyphCount(run),r)&&r.length)std::memcpy(buffer,((MineCTRun *)run)->indices.data()+r.location,r.length*sizeof(*buffer));}
CTRunStatus CTRunGetStatus(CTRunRef run){return [(id)run isKindOfClass:MineCTRun.class]?((MineCTRun *)run)->status:0;}
CFRange CTRunGetStringRange(CTRunRef run){return [(id)run isKindOfClass:MineCTRun.class]?((MineCTRun *)run)->stringRange:CFRangeMake(0,0);}
double CTRunGetTypographicBounds(CTRunRef run,CFRange range,CGFloat *ascent,CGFloat *descent,CGFloat *leading){
    NSRange r;if(![(id)run isKindOfClass:MineCTRun.class]||!resolved(range,CTRunGetGlyphCount(run),r))return 0;
    MineCTRun *value=(MineCTRun *)run;if(ascent)*ascent=value->ascent;if(descent)*descent=value->descent;if(leading)*leading=value->leading;
    double width=0;for(NSUInteger i=r.location;i<NSMaxRange(r);i++)width+=value->widths[i];return width;
}

/* All new constructors reuse the real bidi/script/fallback typesetter. */
CTTypesetterRef CTTypesetterCreateWithAttributedString(CFAttributedStringRef input){return CTTypesetterCreateWithAttributedStringAndOptions(input,nullptr);}
CTLineRef CTLineCreateWithAttributedString(CFAttributedStringRef input){CTTypesetterRef setter=CTTypesetterCreateWithAttributedString(input);if(!setter)return nullptr;CTLineRef line=nullptr;@try{line=CTTypesetterCreateLine(setter,CFRangeMake(0,0));}@finally{CFRelease(setter);}return line;}
namespace {
struct TruncGlyph {
    MineCTRun *run;
    size_t index;
    CGPoint offset;
    CFIndex cluster;
    bool whitespace;
};
struct TruncCluster { size_t first, end; double width; };

static std::vector<TruncGlyph> visualGlyphs(MineCTLine *line) {
    size_t start = line->stringRange.location, length = line->stringRange.length;
    std::vector<uint16_t> units(length);
    if (length) [line->source getCharacters:units.data() range:NSMakeRange(start, length)];
    std::vector<CFIndex> grapheme(length);
    mine::text::GraphemeState state;
    CFIndex boundary = start;
    for (uint32_t i = 0; i < length;) {
        uint32_t begin = i;
        uint8_t property = mine::text::property(scalar(units, i, length));
        if (state.boundary(property)) boundary = start + begin;
        std::fill(grapheme.begin() + begin, grapheme.begin() + i, boundary);
        state.consume(property);
    }
    std::vector<TruncGlyph> result;
    result.reserve(line->glyphCount);
    CGPoint pen = {line->rightToLeft && line->horizontal ? -line->trailing : 0, 0};
    for (MineCTRun *run in line->runs) {
        for (size_t i = 0; i < run->glyphs.size(); ++i) {
            auto logical = run->indices[i];
            bool inSource = logical >= 0 && (size_t)logical >= start && (size_t)logical - start < length;
            result.push_back({run, i, {run->positions[i].x - pen.x, run->positions[i].y - pen.y},
                              inSource ? grapheme[logical - start] : logical,
                              inSource && (bool)u_isUWhiteSpace(units[logical - start])});
            pen.x += run->advances[i].width;
            pen.y += run->advances[i].height;
        }
    }
    return result;
}

static void appendSlice(NSMutableArray *output, const std::vector<TruncGlyph> &glyphs,
                        size_t first, size_t end, bool token, CGPoint &pen) {
    for (size_t at = first; at < end;) {
        MineCTRun *original = glyphs[at].run;
        MineCTRun *run = [[MineCTRun new] autorelease];
        run->attributes = [original->attributes retain];
        run->status = original->status;
        run->ascent = original->ascent; run->descent = original->descent; run->leading = original->leading;
        CFIndex minimum = LONG_MAX, maximum = -1;
        do {
            const auto &glyph = glyphs[at++];
            size_t i = glyph.index;
            CFIndex index = token ? kCFNotFound : original->indices[i];
            run->glyphs.push_back(original->glyphs[i]);
            run->indices.push_back(index);
            run->positions.push_back({pen.x + glyph.offset.x, pen.y + glyph.offset.y});
            run->advances.push_back(original->advances[i]);
            run->widths.push_back(original->widths[i]);
            if (index >= 0) { minimum = std::min(minimum, index); maximum = std::max(maximum, index); }
            pen.x += original->advances[i].width;
            pen.y += original->advances[i].height;
        } while (at < end && glyphs[at].run == original);
        if (maximum >= 0) {
            CFIndex limit = original->stringRange.location + original->stringRange.length;
            for (CFIndex n : original->indices) if (n > maximum) limit = std::min(limit, n);
            run->stringRange = CFRangeMake(minimum, limit - minimum);
        } else run->stringRange = CFRangeMake(kCFNotFound, 0);
        [output addObject:run];
    }
}
}

CTLineRef CTLineCreateTruncatedLine(CTLineRef reference, double width, CTLineTruncationType type, CTLineRef tokenRef) {
    if (![(id)reference isKindOfClass:MineCTLine.class] || (tokenRef && ![(id)tokenRef isKindOfClass:MineCTLine.class]) ||
        std::isnan(width) || width < 0 || type > kCTLineTruncationMiddle) return nullptr;
    if (CTLineGetTypographicBounds(reference, nullptr, nullptr, nullptr) <= width) return (CTLineRef)CFRetain(reference);
    double available = width - CTLineGetTypographicBounds(tokenRef, nullptr, nullptr, nullptr);
    if (available < 0) return nullptr;
    auto *line = (MineCTLine *)reference;
    auto glyphs = visualGlyphs(line);
    std::vector<TruncCluster> clusters;
    for (size_t at = 0; at < glyphs.size();) {
        size_t first = at;
        double advance = 0;
        do { advance += glyphs[at].run->widths[glyphs[at].index]; ++at; }
        while (at < glyphs.size() && glyphs[at].cluster == glyphs[first].cluster);
        clusters.push_back({first, at, advance});
    }
    size_t left = 0, right = clusters.size();
    double usedLeft = 0, usedRight = 0;
    for (; left < right;) {
        bool keepLeft = type == kCTLineTruncationMiddle ? usedLeft <= usedRight :
                        ((type == kCTLineTruncationEnd) != line->rightToLeft);
        auto nextWidth = [&](bool front) { return clusters[front ? left : right - 1].width; };
        if (nextWidth(keepLeft) > available) {
            if (type != kCTLineTruncationMiddle || nextWidth(!keepLeft) > available) break;
            keepLeft = !keepLeft;
        }
        available -= nextWidth(keepLeft);
        if (keepLeft) usedLeft += clusters[left++].width;
        else usedRight += clusters[--right].width;
    }
    size_t prefix = left ? clusters[left - 1].end : 0;
    size_t suffix = right < clusters.size() ? clusters[right].first : glyphs.size();
    std::vector<TruncGlyph> token;
    if (tokenRef) token = visualGlyphs((MineCTLine *)tokenRef);
    MineCTLine *result = [MineCTLine new];
    NSMutableArray *runs = [NSMutableArray array];
    CGPoint pen = {0, 0};
    appendSlice(runs, glyphs, 0, prefix, false, pen);
    appendSlice(runs, token, 0, token.size(), true, pen);
    appendSlice(runs, glyphs, suffix, glyphs.size(), false, pen);
    double trailing = 0;
    bool accumulating = true;
    auto countSpace = [&](const std::vector<TruncGlyph> &part, size_t first, size_t end) {
        for (size_t i = 0; accumulating && i < end - first; ++i) {
            auto &g = part[line->rightToLeft ? first + i : end - i - 1];
            if (g.whitespace) trailing += g.run->widths[g.index];
            else accumulating = false;
        }
    };
    if (line->rightToLeft) {
        countSpace(glyphs, 0, prefix); countSpace(token, 0, token.size()); countSpace(glyphs, suffix, glyphs.size());
    } else {
        countSpace(glyphs, suffix, glyphs.size()); countSpace(token, 0, token.size()); countSpace(glyphs, 0, prefix);
    }
    if (line->rightToLeft && line->horizontal && trailing)
        for (MineCTRun *run in runs) for (auto &position : run->positions) position.x -= trailing;
    result->runs = [runs copy];
    result->source = [line->source retain];
    result->stringRange = line->stringRange;
    result->glyphCount = prefix + token.size() + glyphs.size() - suffix;
    result->rightToLeft = line->rightToLeft; result->horizontal = line->horizontal;
    result->advance = pen; result->trailing = trailing;
    return (CTLineRef)result;
}
const CGSize *CTRunGetAdvancesPtr(CTRunRef run){return CTRunGetGlyphCount(run)?((MineCTRun*)run)->advances.data():nullptr;}
void CTRunGetAdvances(CTRunRef run,CFRange range,CGSize*out){NSRange r;if(out&&[(id)run isKindOfClass:MineCTRun.class]&&resolved(range,CTRunGetGlyphCount(run),r)&&r.length)std::memcpy(out,((MineCTRun*)run)->advances.data()+r.location,r.length*sizeof(*out));}
double CTLineGetTypographicBounds(CTLineRef ref,CGFloat*ascent,CGFloat*descent,CGFloat*leading){if(![(id)ref isKindOfClass:MineCTLine.class])return 0;double width=0;CGFloat a=0,d=0,l=0;for(MineCTRun*run in ((MineCTLine*)ref)->runs){a=std::max(a,run->ascent);d=std::max(d,run->descent);l=std::max(l,run->leading);for(double w:run->widths)width+=w;}if(ascent)*ascent=a;if(descent)*descent=d;if(leading)*leading=l;return width;}
namespace {
static CGPathRef runInk(MineCTRun*run,NSRange range){CTFontRef font=(CTFontRef)[run->attributes objectForKey:(id)kCTFontAttributeName];if(!font)return nullptr;CGAffineTransform matrix=mine_ctfont_matrix(font);CGMutablePathRef ink=CGPathCreateMutable();if(!ink)return nullptr;@try{for(NSUInteger i=range.location;i<NSMaxRange(range);i++){CGGlyph glyph=run->glyphs[i];CGPathRef p=CTFontCreatePathForGlyph(font,glyph,nullptr);if(!p){CGPathRelease(ink);return nullptr;}@try{if(CGPathIsEmpty(p)){CGRect box=CTFontGetBoundingRectsForGlyphs(font,kCTFontOrientationHorizontal,&glyph,nullptr,1);if(!CGRectIsNull(box)&&(box.size.width!=0||box.size.height!=0))[[NSException exceptionWithName:NSInvalidArgumentException reason:@"CoreText bitmap/color glyph rasterization is not implemented" userInfo:nil]raise];}CGAffineTransform translate={1,0,0,1,run->positions[i].x-matrix.tx,run->positions[i].y-matrix.ty};CGPathAddPath(ink,&translate,p);}@finally{CGPathRelease(p);}}return ink;}@catch(id e){CGPathRelease(ink);@throw;}}
}
static CGFloat runStrokeWidth(MineCTRun *run) {
    double percentage;
    if (!number(run->attributes[(id)kCTStrokeWidthAttributeName], percentage)) return 0;
    CGFloat width = (percentage / 100) * CTFontGetSize((CTFontRef)run->attributes[(id)kCTFontAttributeName]);
    return std::isfinite(width) ? width : 0;
}
static CGRect runImageBounds(MineCTRun *run, CGContextRef context, NSRange range) {
    if (run->attributes[(id)kCTRunDelegateAttributeName]) return CGRectZero;
    CGPathRef path = runInk(run, range);
    if (!path) return CGRectNull;
    @try {
        if (CGPathIsEmpty(path)) return CGRectZero;
        CGFloat width = runStrokeWidth(run);
        return width ? mine_cgcontext_stroked_text_path_bounds(context, path, width)
                     : mine_cgcontext_text_path_bounds(context, path);
    } @finally { CGPathRelease(path); }
}
CGRect CTRunGetImageBounds(CTRunRef ref, CGContextRef context, CFRange requested) {
    NSRange range;
    if (![(id)ref isKindOfClass:MineCTRun.class] || !resolved(requested, CTRunGetGlyphCount(ref), range)) return CGRectNull;
    return runImageBounds((MineCTRun *)ref, context, range);
}
CGRect CTLineGetImageBounds(CTLineRef ref, CGContextRef context) {
    if (![(id)ref isKindOfClass:MineCTLine.class]) return CGRectNull;
    CGRect result = CGRectNull;
    for (MineCTRun *run in ((MineCTLine *)ref)->runs) {
        CGRect bounds = runImageBounds(run, context, NSMakeRange(0, run->glyphs.size()));
        if (CGRectIsNull(bounds)) return CGRectNull;
        if (!CGRectIsEmpty(bounds)) result = CGRectUnion(result, bounds);
    }
    return CGRectIsNull(result) ? CGRectZero : result;
}
void CTRunDraw(CTRunRef ref, CGContextRef context, CFRange requested) {
    NSRange range;
    if (!context || ![(id)ref isKindOfClass:MineCTRun.class] || !resolved(requested, CTRunGetGlyphCount(ref), range)) return;
    MineCTRun *run = (MineCTRun *)ref;
    if (run->attributes[(id)kCTRunDelegateAttributeName]) return;
    CGPathRef path = runInk(run, range);
    if (!path) [[NSException exceptionWithName:NSInternalInconsistencyException reason:@"CoreText could not obtain real glyph outlines" userInfo:nil] raise];
    @try {
        CGColorRef color = (CGColorRef)run->attributes[(id)kCTForegroundColorAttributeName];
        if ([run->attributes[(id)kCTForegroundColorFromContextAttributeName] boolValue]) color = nullptr;
        CGFloat width = runStrokeWidth(run);
        if (width) {
            CGColorRef stroke = (CGColorRef)run->attributes[(id)kCTStrokeColorAttributeName];
            mine_cgcontext_draw_styled_text_path(context, path, color, stroke, width);
        } else {
            mine_cgcontext_draw_text_path(context, path, color);
        }
    } @finally { CGPathRelease(path); }
}
void CTLineDraw(CTLineRef ref,CGContextRef context){if(!context||![(id)ref isKindOfClass:MineCTLine.class])return;MineCTLine*line=(MineCTLine*)ref;for(MineCTRun*run in line->runs)CTRunDraw((CTRunRef)run,context,CFRangeMake(0,0));CGAffineTransform m=CGContextGetTextMatrix(context);CGPoint p=CGContextGetTextPosition(context);CGContextSetTextPosition(context,p.x+m.a*line->advance.x+m.c*line->advance.y,p.y+m.b*line->advance.x+m.d*line->advance.y);}
extern "C" CGFloat CTLineGetOffsetForStringIndex(CTLineRef ref, CFIndex charIndex, CGFloat *secondaryOffset) {
    CGFloat offset = 0;
    if ([(id)ref isKindOfClass:MineCTLine.class]) {
        MineCTLine *line = (MineCTLine *)ref;
        if (charIndex >= line->stringRange.location + line->stringRange.length) {
            offset = line->advance.x;
        } else {
            bool found = false;
            for (MineCTRun *run in line->runs) {
                for (size_t i = 0; i < run->indices.size(); ++i) {
                    if (run->indices[i] >= charIndex) {
                        offset = run->positions[i].x;
                        found = true;
                        break;
                    }
                }
                if (found) break;
            }
            if (!found) offset = line->advance.x;
        }
    }
    if (secondaryOffset) *secondaryOffset = offset;
    return offset;
}
extern "C" CFIndex CTLineGetStringIndexForPosition(CTLineRef ref, CGPoint position) {
    if (![(id)ref isKindOfClass:MineCTLine.class]) return kCFNotFound;
    MineCTLine *line = (MineCTLine *)ref;
    if (position.x <= 0) return line->stringRange.location;
    if (position.x >= line->advance.x) return line->stringRange.location + line->stringRange.length;
    CFIndex best = line->stringRange.location;
    double bestDist = 1e30;
    for (MineCTRun *run in line->runs) {
        for (size_t i = 0; i < run->positions.size(); ++i) {
            double left = run->positions[i].x;
            double width = i < run->widths.size() ? run->widths[i] : 0;
            double mid = left + width * 0.5;
            double d = std::fabs(position.x - left);
            if (d < bestDist) {
                bestDist = d;
                best = run->indices[i] + (position.x > mid ? 1 : 0);
            }
        }
    }
    return best;
}
