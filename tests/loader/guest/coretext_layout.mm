/* SPDX-License-Identifier: MIT -- public CoreText layout and ownership contracts. */
#import <Foundation/Foundation.h>
#import <CoreText/CoreText.h>
#import "../../../src/frameworks/CoreText/MineCoreTextInternal.h"
#include <mine/font_data_abi.h>
#include <algorithm>
#include <cmath>
#include <cstdio>
#include <cstdlib>
#include <cstring>
#include <limits>
#include <vector>
static int checks;
#define CHECK(x) do{++checks;if(!(x)){std::fprintf(stderr,"check %d line %d: %s\n",checks,__LINE__,#x);std::exit(1);}}while(0)
static bool near(double a,double b){return std::abs(a-b)<1e-8;}
static NSDictionary *attrs(CTFontRef font){return @{(id)kCTFontAttributeName:(id)font,@"ProbeMarker":@17};}
static CTLineRef line(NSString *text,CTFontRef font,int forced=-1,NSDictionary *extra=nil,CFRange range=CFRangeMake(0,0)){
 NSMutableDictionary *a=[NSMutableDictionary dictionaryWithDictionary:attrs(font)];if(extra)[a addEntriesFromDictionary:extra];
 NSAttributedString *s=[[NSAttributedString alloc] initWithString:text attributes:a];
 NSDictionary *o=forced<0?nil:@{(id)kCTTypesetterOptionForcedEmbeddingLevel:@(forced)};
 CTTypesetterRef setter=CTTypesetterCreateWithAttributedStringAndOptions((CFAttributedStringRef)s,(CFDictionaryRef)o);CHECK(setter);[s release];
 CTLineRef l=CTTypesetterCreateLine(setter,range);CFRelease(setter);CHECK(l);return l;
}
static std::vector<CTRunRef> runs(CTLineRef l){CFArrayRef a=CTLineGetGlyphRuns(l);CHECK(a);std::vector<CTRunRef> out;for(CFIndex i=0;i<CFArrayGetCount(a);i++)out.push_back((CTRunRef)CFArrayGetValueAtIndex(a,i));return out;}
static std::vector<uint16_t> units(NSString *s){std::vector<uint16_t> t(s.length);if(!t.empty())[s getCharacters:t.data()];return t;}
static std::vector<mine_glyph> expected(CTFontRef font,NSString *s,uint32_t start,uint32_t count,uint32_t direction,uint32_t flags=0,const mine_font_feature *features=nullptr,uint32_t featureCount=0){
 auto t=units(s);mine_font_shape_options o{};o.direction=direction;o.flags=flags;o.features=features;o.feature_count=featureCount;
 int n=mine_font_shape_with_options(mine_ctfont_native(font),t.data(),t.size(),start,count,&o,nullptr,0,nullptr);CHECK(n>=0);std::vector<mine_glyph> g(n);if(n)CHECK(mine_font_shape_with_options(mine_ctfont_native(font),t.data(),t.size(),start,count,&o,g.data(),g.size(),nullptr)==n);return g;
}
static CTFontRef with(CTFontRef font,NSDictionary *properties,const CGAffineTransform *matrix=nullptr){CTFontDescriptorRef desc=CTFontDescriptorCreateWithAttributes((CFDictionaryRef)properties);CHECK(desc);CTFontRef f=CTFontCreateCopyWithAttributes(font,0,matrix,desc);CFRelease(desc);CHECK(f);return f;}
static void checkCopies(CTRunRef run){
 CFIndex n=CTRunGetGlyphCount(run);CHECK(n>0);auto g=CTRunGetGlyphsPtr(run);auto p=CTRunGetPositionsPtr(run);auto i=CTRunGetStringIndicesPtr(run);CHECK(g&&p&&i);
 std::vector<CGGlyph> copied(n+1,0xbeef);std::vector<CGPoint> positions(n+1,CGPoint{9876,5432});std::vector<CFIndex> indices(n+1,-999);
 CTRunGetGlyphs(run,CFRangeMake(0,0),copied.data());CTRunGetPositions(run,CFRangeMake(0,0),positions.data());CTRunGetStringIndices(run,CFRangeMake(0,0),indices.data());
 CHECK(!std::memcmp(g,copied.data(),n*sizeof(*g)));CHECK(!std::memcmp(p,positions.data(),n*sizeof(*p)));CHECK(!std::memcmp(i,indices.data(),n*sizeof(*i)));CHECK(copied[n]==0xbeef&&indices[n]==-999&&positions[n].x==9876);
 if(n>1){std::fill(copied.begin(),copied.end(),0xbeef);std::fill(indices.begin(),indices.end(),-999);CTRunGetGlyphs(run,CFRangeMake(1,0),copied.data());CTRunGetStringIndices(run,CFRangeMake(1,0),indices.data());CHECK(!std::memcmp(g+1,copied.data(),(n-1)*sizeof(*g))&&copied[n-1]==0xbeef);CHECK(!std::memcmp(i+1,indices.data(),(n-1)*sizeof(*i))&&indices[n-1]==-999);}
 CHECK(g==CTRunGetGlyphsPtr(run)&&p==CTRunGetPositionsPtr(run)&&i==CTRunGetStringIndicesPtr(run));
 CGFloat a=-1,d=-1,l=-1;CHECK(CTRunGetTypographicBounds(run,CFRangeMake(0,0),&a,&d,&l)>0);CHECK(a>0&&d>=0&&l>=0);
}
static void basic(CTFontRef base){
 CTFontRef font=with(base,@{(id)kCTFontCascadeListAttribute:@[]});NSString *text=@"prefix office suffix";CTLineRef l=line(text,font,0,nil,CFRangeMake(7,6));auto r=runs(l);CHECK(r.size()==1);CTRunRef run=r[0];checkCopies(run);auto g=expected(font,text,7,6,MINE_FONT_DIRECTION_LTR,MINE_FONT_SHAPE_NO_FALLBACK);CHECK(g.size()==(size_t)CTRunGetGlyphCount(run)&&g.size()<6);
 const CGGlyph *ids=CTRunGetGlyphsPtr(run);const CFIndex *indices=CTRunGetStringIndicesPtr(run);const CGPoint *p=CTRunGetPositionsPtr(run);double x=0;
 for(size_t k=0;k<g.size();k++){CHECK(ids[k]==g[k].glyph&&indices[k]==g[k].cluster);CHECK(near(p[k].x,x+g[k].xOffset)&&near(p[k].y,g[k].yOffset));x+=g[k].xAdvance;}
 CHECK(near(CTRunGetTypographicBounds(run,CFRangeMake(0,0),nullptr,nullptr,nullptr),x));CHECK(CTRunGetStringRange(run).location==7&&CTRunGetStringRange(run).length==6);CHECK(CFEqual(CFDictionaryGetValue(CTRunGetAttributes(run),kCTFontAttributeName),font));CHECK([(id)CFDictionaryGetValue(CTRunGetAttributes(run),CFSTR("ProbeMarker")) isEqual:@17]);
 double partial=0;for(size_t k=1;k<g.size();k++)partial+=g[k].xAdvance;CHECK(near(CTRunGetTypographicBounds(run,CFRangeMake(1,0),nullptr,nullptr,nullptr),partial));CFRelease(l);
 l=line(text,font,0,nil,CFRangeMake(7,0));r=runs(l);CHECK(r.size()==1&&CTRunGetStringRange(r[0]).location==7&&CTRunGetStringRange(r[0]).length==(CFIndex)text.length-7);CFRelease(l);
 // Input and options are snapshots; the run's arrays/attributes remain valid
 // when independently retained beyond line/typesetter/input lifetimes.
 NSMutableAttributedString *s=[[NSMutableAttributedString alloc] initWithString:@"office" attributes:attrs(font)];NSMutableDictionary *o=[@{(id)kCTTypesetterOptionForcedEmbeddingLevel:@0} mutableCopy];
 CTTypesetterRef setter=CTTypesetterCreateWithAttributedStringAndOptions((CFAttributedStringRef)s,(CFDictionaryRef)o);CHECK(setter);[s replaceCharactersInRange:NSMakeRange(0,6) withString:@"X"];o[(id)kCTTypesetterOptionForcedEmbeddingLevel]=@1;[s release];[o release];l=CTTypesetterCreateLine(setter,CFRangeMake(0,0));CFRelease(setter);r=runs(l);CHECK(r.size()==1);run=(CTRunRef)CFRetain(r[0]);ids=CTRunGetGlyphsPtr(run);CGGlyph saved=ids[0];CFRelease(l);CHECK(CTRunGetStringRange(run).length==6&&!(CTRunGetStatus(run)&kCTRunStatusRightToLeft));CHECK(CTRunGetGlyphsPtr(run)==ids&&ids[0]==saved);CFRelease(run);
 NSAttributedString *empty=[[NSAttributedString alloc] initWithString:@"" attributes:attrs(font)];setter=CTTypesetterCreateWithAttributedStringAndOptions((CFAttributedStringRef)empty,nullptr);[empty release];CHECK(setter);l=CTTypesetterCreateLine(setter,CFRangeMake(0,0));CHECK(l&&CFArrayGetCount(CTLineGetGlyphRuns(l))==0&&CTLineGetTrailingWhitespaceWidth(l)==0);CHECK(!CTTypesetterCreateLine(setter,CFRangeMake(1,0)));CFRelease(l);CFRelease(setter);
 CHECK(!CTTypesetterCreateWithAttributedStringAndOptions(nullptr,nullptr));CFRelease(font);
}
static void clusters(CTFontRef font){
 NSString *text=@"A\U0001d11ee\u0301 fi";CTLineRef l=line(text,font,0);auto r=runs(l);bool foundPair=false,foundMark=false;
 for(auto run:r){auto indices=CTRunGetStringIndicesPtr(run);for(CFIndex k=0;k<CTRunGetGlyphCount(run);k++){CHECK(indices[k]!=2&&indices[k]!=4&&indices[k]>=0&&indices[k]<(CFIndex)text.length);foundPair|=indices[k]==1;foundMark|=indices[k]==3;}}CHECK(foundPair&&foundMark);CFRelease(l);
 // Attribute changes yield independent immutable dictionaries and real sizes.
 CTFontRef large=CTFontCreateCopyWithAttributes(font,24,nullptr,nullptr);CHECK(large);NSMutableAttributedString *s=[[NSMutableAttributedString alloc] initWithString:@"AB" attributes:attrs(font)];[s addAttribute:(id)kCTFontAttributeName value:(id)large range:NSMakeRange(1,1)];CTTypesetterRef setter=CTTypesetterCreateWithAttributedStringAndOptions((CFAttributedStringRef)s,nullptr);CHECK(setter);[s release];l=CTTypesetterCreateLine(setter,CFRangeMake(0,0));CFRelease(setter);r=runs(l);CHECK(r.size()==2);CHECK(near(CTFontGetSize((CTFontRef)CFDictionaryGetValue(CTRunGetAttributes(r[1]),kCTFontAttributeName)),24));CHECK(CTRunGetPositionsPtr(r[1])[0].x>0);CFRelease(l);CFRelease(large);
}
static void bidi(CTFontRef font){
 NSString *text=@"\u05d0\u05d1\u05d2  ";CTLineRef l=line(text,font,1);auto r=runs(l);CHECK(!r.empty());double total=0;
 for(auto run:r){CHECK(CTRunGetStatus(run)&kCTRunStatusRightToLeft);total+=CTRunGetTypographicBounds(run,CFRangeMake(0,0),nullptr,nullptr,nullptr);const CFIndex *idx=CTRunGetStringIndicesPtr(run);for(CFIndex k=1;k<CTRunGetGlyphCount(run);k++)CHECK(idx[k]<=idx[k-1]);}
 double trailing=CTLineGetTrailingWhitespaceWidth(l);CHECK(trailing>0&&trailing<total);CHECK(near(CTRunGetPositionsPtr(r[0])[0].x,-trailing));CFRelease(l);
 text=@"abc \u05d0\u05d1\u05d2 def";l=line(text,font);r=runs(l);CHECK(r.size()>=3);bool sawRTL=false,sawLTR=false;for(auto run:r){sawRTL|=(CTRunGetStatus(run)&kCTRunStatusRightToLeft)!=0;sawLTR|=(CTRunGetStatus(run)&kCTRunStatusRightToLeft)==0;}CHECK(sawRTL&&sawLTR);CHECK(CTRunGetStringIndicesPtr(r.front())[0]==0);CFRelease(l);
 // A forced level overrides Unicode direction controls instead of treating
 // the level as just the paragraph's default direction.
 text=@"ab\u202eCD\u202c";l=line(text,font,0);r=runs(l);for(auto run:r){CHECK(!(CTRunGetStatus(run)&kCTRunStatusRightToLeft));CHECK(!(CTRunGetStatus(run)&kCTRunStatusNonMonotonic));}CFRelease(l);
 NSAttributedString *s=[[NSAttributedString alloc] initWithString:@"x\n\u05d0\u05d1  " attributes:attrs(font)];CTTypesetterRef setter=CTTypesetterCreateWithAttributedStringAndOptions((CFAttributedStringRef)s,nullptr);CHECK(setter);[s release];l=CTTypesetterCreateLine(setter,CFRangeMake(2,0));CHECK(l);r=runs(l);CHECK(!r.empty()&&(CTRunGetStatus(r[0])&kCTRunStatusRightToLeft));CHECK(near(CTRunGetPositionsPtr(r[0])[0].x,-CTLineGetTrailingWhitespaceWidth(l)));CFRelease(l);CFRelease(setter);
}
static void finite(CTFontRef font,CTFontDescriptorRef cjk){
 NSString *text=@"A\u684c\u9762B";CTFontRef none=with(font,@{(id)kCTFontCascadeListAttribute:@[]});CTLineRef l=line(text,none,0);auto r=runs(l);bool notdef=false;for(auto run:r){CHECK(CFEqual(CFDictionaryGetValue(CTRunGetAttributes(run),kCTFontAttributeName),none));for(CFIndex k=0;k<CTRunGetGlyphCount(run);k++)notdef|=CTRunGetGlyphsPtr(run)[k]==0;}CHECK(notdef);CFRelease(l);CFRelease(none);
 CTFontRef finite=with(font,@{(id)kCTFontCascadeListAttribute:@[(id)cjk]});l=line(text,finite,0);r=runs(l);CHECK(r.size()>=3);bool actualFallback=false;
 for(auto run:r){CTFontRef owner=(CTFontRef)CFDictionaryGetValue(CTRunGetAttributes(run),kCTFontAttributeName);auto idx=CTRunGetStringIndicesPtr(run);auto gs=CTRunGetGlyphsPtr(run);for(CFIndex k=0;k<CTRunGetGlyphCount(run);k++){CHECK(gs[k]!=0);if(idx[k]==1||idx[k]==2){CHECK(!CFEqual(owner,finite));UniChar ch=[text characterAtIndex:idx[k]];CGGlyph mapped=0;CHECK(CTFontGetGlyphsForCharacters(owner,&ch,&mapped,1)&&mapped==gs[k]);actualFallback=true;}}}CHECK(actualFallback);CFRelease(l);
 l=line(@"\U0010ffff",finite,0);r=runs(l);CHECK(r.size()==1&&CTRunGetGlyphCount(r[0])==1&&CTRunGetGlyphsPtr(r[0])[0]==0);CFRelease(l);CFRelease(finite);
 // Host's normal cascade must also publish a real fallback owner for glyph IDs.
 l=line(text,font,0);r=runs(l);actualFallback=false;for(auto run:r){CTFontRef owner=(CTFontRef)CFDictionaryGetValue(CTRunGetAttributes(run),kCTFontAttributeName);auto idx=CTRunGetStringIndicesPtr(run);for(CFIndex k=0;k<CTRunGetGlyphCount(run);k++)if(idx[k]==1||idx[k]==2){CHECK(!CFEqual(owner,font)&&CTRunGetGlyphsPtr(run)[k]);actualFallback=true;}}CHECK(actualFallback);CFRelease(l);
}
static void joining(CTFontRef base,CTFontDescriptorRef arabic){
 // Primary .notdef clusters must not make the finite cascade split a joining
 // word. Compare actual native HB glyphs and
 // global clusters from the same real fallback face, not glyphs from primary.
 CTFontRef finite=with(base,@{(id)kCTFontCascadeListAttribute:@[(id)arabic]});CTFontRef owner=CTFontCreateWithFontDescriptor(arabic,12,nullptr);CHECK(owner);
 NSString *text=@"\u0633\u0644\u0627\u0645";CTLineRef l=line(text,finite,1);auto r=runs(l);CHECK(r.size()==1);auto expectedGlyphs=expected(owner,text,0,text.length,MINE_FONT_DIRECTION_RTL,MINE_FONT_SHAPE_NO_FALLBACK);CHECK(expectedGlyphs.size()==(size_t)CTRunGetGlyphCount(r[0]));CHECK(std::any_of(expectedGlyphs.begin(),expectedGlyphs.end(),[](const mine_glyph &g){return (g.reserved&MINE_FONT_GLYPH_UNSAFE_TO_BREAK)!=0;}));
 CHECK(!CFEqual(CFDictionaryGetValue(CTRunGetAttributes(r[0]),kCTFontAttributeName),finite));CHECK(CTRunGetStringRange(r[0]).location==0&&CTRunGetStringRange(r[0]).length==(CFIndex)text.length);
 const CGGlyph *g=CTRunGetGlyphsPtr(r[0]);const CFIndex *idx=CTRunGetStringIndicesPtr(r[0]);const CGPoint *positions=CTRunGetPositionsPtr(r[0]);double pen=0;
 for(size_t i=0;i<expectedGlyphs.size();i++){CHECK(g[i]&&g[i]==expectedGlyphs[i].glyph&&idx[i]==expectedGlyphs[i].cluster);CHECK(near(positions[i].x,pen+expectedGlyphs[i].xOffset)&&near(positions[i].y,expectedGlyphs[i].yOffset));pen+=expectedGlyphs[i].xAdvance;}
 CFRelease(l);CFRelease(owner);CFRelease(finite);
}
static double width(CTLineRef l){double result=0;for(auto run:runs(l))result+=CTRunGetTypographicBounds(run,CFRangeMake(0,0),nullptr,nullptr,nullptr);return result;}
static void options(CTFontRef font,CTFontDescriptorRef cjk){
 CTLineRef a=line(@"AV",font,0),b=line(@"AV",font,0,@{(id)kCTKernAttributeName:@0});CHECK(width(b)>width(a));CFRelease(a);CFRelease(b);
 CTFontRef plain=with(font,@{(id)kCTFontFeatureSettingsAttribute:@[@{(id)kCTFontFeatureTypeIdentifierKey:@1,(id)kCTFontFeatureSelectorIdentifierKey:@3}]});a=line(@"office",plain,0);auto r=runs(a);CHECK(r.size()==1&&CTRunGetGlyphCount(r[0])==6);CFRelease(a);CFRelease(plain);
 // Unsupported requested features are explicit failures, never a successful
 // default-looking line that discards the request.
 plain=with(font,@{(id)kCTFontFeatureSettingsAttribute:@[@{(id)kCTFontFeatureTypeIdentifierKey:@999,(id)kCTFontFeatureSelectorIdentifierKey:@0}]});NSAttributedString *s=[[NSAttributedString alloc] initWithString:@"office" attributes:attrs(plain)];CTTypesetterRef setter=CTTypesetterCreateWithAttributedStringAndOptions((CFAttributedStringRef)s,nullptr);CHECK(setter);CHECK(!CTTypesetterCreateLine(setter,CFRangeMake(0,0)));[s release];CFRelease(setter);CFRelease(plain);
 CGAffineTransform m={2,0,0,1.5,3,-4};plain=CTFontCreateCopyWithAttributes(font,0,&m,nullptr);CHECK(plain);a=line(@"AB",plain,0);r=runs(a);CHECK(r.size()==1&&(CTRunGetStatus(r[0])&kCTRunStatusHasNonIdentityMatrix));CHECK(near(CTRunGetPositionsPtr(r[0])[0].x,3)&&near(CTRunGetPositionsPtr(r[0])[0].y,-4));b=line(@"AB",font,0);CHECK(near(width(a),2*width(b)));CFRelease(a);CFRelease(b);CFRelease(plain);
 plain=CTFontCreateWithFontDescriptor(cjk,12,nullptr);CHECK(plain);a=line(@"\u684c\u9762",plain,0,@{(id)kCTVerticalFormsAttributeName:@YES});r=runs(a);CHECK(r.size()==1&&CTRunGetGlyphCount(r[0])==2);CHECK(CTRunGetPositionsPtr(r[0])[1].y<CTRunGetPositionsPtr(r[0])[0].y);CHECK(width(a)>0);CFRelease(a);CFRelease(plain);
}
static void frameRectangles(CTFontRef font) {
    NSString *text = @"Office\nDocument";
    NSAttributedString *input = [[[NSAttributedString alloc] initWithString:text attributes:attrs(font)] autorelease];
    CTFramesetterRef setter = CTFramesetterCreateWithAttributedString((CFAttributedStringRef)input);
    CHECK(setter);
    for (double height : {100.0, std::numeric_limits<double>::max()}) {
        CGPathRef path = CGPathCreateWithRect(CGRectMake(12, 0, 120, height), nullptr);
        CTFrameRef frame = CTFramesetterCreateFrame(setter, CFRangeMake(0, 0), path, nullptr);
        CHECK(frame && CTFrameGetVisibleStringRange(frame).length == (CFIndex)text.length);
        CHECK(CFArrayGetCount(CTFrameGetLines(frame)) == 2);
        if (height == 100.0) {
            CGPoint origins[2];
            CTFrameGetLineOrigins(frame, CFRangeMake(0, 0), origins);
            CHECK(origins[0].y < height && origins[0].y > origins[1].y && origins[1].y > 0);
        }
        CFRelease(frame);
        CGPathRelease(path);
    }
    CGPathRef narrow = CGPathCreateWithRect(CGRectMake(0, 0, 0.01, std::numeric_limits<double>::max()), nullptr);
    CTFrameRef frame = CTFramesetterCreateFrame(setter, CFRangeMake(0, 0), narrow, nullptr);
    CHECK(frame && CTFrameGetVisibleStringRange(frame).length == 0);
    CFRelease(frame);
    CGPathRelease(narrow);
    CFRelease(setter);
}
extern "C" int main(int argc,char **argv){@autoreleasepool{
 CHECK(argc==4);CFURLRef latinURL=(CFURLRef)[NSURL fileURLWithPath:[NSString stringWithUTF8String:argv[1]]];CFURLRef cjkURL=(CFURLRef)[NSURL fileURLWithPath:[NSString stringWithUTF8String:argv[2]]];CFArrayRef latin=CTFontManagerCreateFontDescriptorsFromURL(latinURL),cjk=CTFontManagerCreateFontDescriptorsFromURL(cjkURL);CHECK(latin&&cjk&&CFArrayGetCount(latin)>0&&CFArrayGetCount(cjk)>0);
 CTFontRef font=CTFontCreateWithFontDescriptor((CTFontDescriptorRef)CFArrayGetValueAtIndex(latin,0),12,nullptr);CHECK(font&&mine_ctfont_native(font));CTFontDescriptorRef fallback=(CTFontDescriptorRef)CFArrayGetValueAtIndex(cjk,0);
 CFArrayRef arabic=CTFontManagerCreateFontDescriptorsFromURL((CFURLRef)[NSURL fileURLWithPath:[NSString stringWithUTF8String:argv[3]]]);CHECK(arabic&&CFArrayGetCount(arabic)>0);
 basic(font);clusters(font);bidi(font);finite(font,fallback);joining(font,(CTFontDescriptorRef)CFArrayGetValueAtIndex(arabic,0));options(font,fallback);frameRectangles(font);CFRelease(arabic);CFRelease(font);CFRelease(latin);CFRelease(cjk);
 std::printf("coretext-layout: %d checks; shaping, UTF16, bidi, finite cascade, run lifetime and ranges passed\n",checks);
}return 0;}
