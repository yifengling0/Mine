/* SPDX-License-Identifier: MIT -- real public font/catalog contracts, no AppKit. */
#import <Foundation/Foundation.h>
#import <CoreText/CoreText.h>
#import "../../../src/frameworks/CoreText/MineCoreTextInternal.h"
#import <mine/font_data_abi.h>
#include <math.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
static int checks;
#define CHECK(x) do{++checks;if(!(x)){fprintf(stderr,"font30 check %d line %d: %s\n",checks,__LINE__,#x);exit(1);}}while(0)
static BOOL near(double a,double b){return fabs(a-b)<1e-8;}
static id take(CFTypeRef p){return [(id)p autorelease];}
static CTFontDescriptorRef descriptor(NSDictionary *a){CTFontDescriptorRef d=CTFontDescriptorCreateWithAttributes((CFDictionaryRef)a);CHECK(d);return d;}
static NSString *faceString(uint64_t h,unsigned key){int64_t n=mine_font_face_string(h,0,key,NULL,0);CHECK(n>0);char *p=malloc(n);CHECK(p);CHECK(mine_font_face_string(h,0,key,p,n)==n);NSString *v=[NSString stringWithUTF8String:p];free(p);return v;}
static void validFont(CTFontRef f){CHECK(f&&mine_ctfont_native(f));struct mine_font_face_info info;CHECK(!mine_font_face_info(mine_ctfont_native(f),0,&info));CHECK(info.units_per_em&&info.glyph_count);CHECK(near(CTFontGetAscent(f),info.ascent));CHECK(near(CTFontGetDescent(f),-info.descent));CHECK(near(CTFontGetLeading(f),info.leading));CHECK([take(CTFontCopyFamilyName(f)) isEqual:faceString(mine_ctfont_native(f),1)]);CHECK([take(CTFontCopyPostScriptName(f)) isEqual:faceString(mine_ctfont_native(f),3)]);CHECK([take(CTFontCopyName(f,kCTFontPostScriptNameKey)) isEqual:faceString(mine_ctfont_native(f),3)]);}
static void catalogs(NSString *ttf,NSString *ttc,CTFontRef *base){
 CFArrayRef latin=CTFontManagerCreateFontDescriptorsFromURL((CFURLRef)[NSURL fileURLWithPath:ttf]);CHECK(latin&&CFArrayGetCount(latin)==1);
 CFArrayRef cjk=CTFontManagerCreateFontDescriptorsFromURL((CFURLRef)[NSURL fileURLWithPath:ttc]);CHECK(cjk&&CFArrayGetCount(cjk)>1);
 for(CFIndex i=0;i<CFArrayGetCount(cjk);i++){CTFontDescriptorRef d=(CTFontDescriptorRef)CFArrayGetValueAtIndex(cjk,i);CTFontRef f=CTFontCreateWithFontDescriptor(d,11,NULL);CHECK(f);struct mine_font_face_info info;CHECK(!mine_font_face_info(mine_ctfont_native(f),0,&info)&&info.face_index==i);NSURL *u=take(CTFontDescriptorCopyAttribute(d,kCTFontURLAttribute));CHECK([u.path isEqual:ttc]);CFRelease(f);}
 *base=CTFontCreateWithFontDescriptor((CTFontDescriptorRef)CFArrayGetValueAtIndex(latin,0),12,NULL);CHECK(*base);validFont(*base);CFRelease(latin);CFRelease(cjk);
 NSString *family=take(CTFontCopyFamilyName(*base)),*post=take(CTFontCopyPostScriptName(*base)),*display=take(CTFontCopyAttribute(*base,kCTFontDisplayNameAttribute));
 const CFStringRef keys[]={kCTFontFamilyNameAttribute,kCTFontNameAttribute,kCTFontDisplayNameAttribute};NSArray *names=@[family,post,display];
 for(unsigned i=0;i<3;i++){CTFontDescriptorRef d=descriptor(@{(id)keys[i]:names[i]});CTFontCollectionRef c=CTFontCollectionCreateWithFontDescriptors((CFArrayRef)@[(id)d],NULL);CHECK(c);CFArrayRef matches=CTFontCollectionCreateMatchingFontDescriptors(c);CHECK(matches&&CFArrayGetCount(matches)>0);BOOL found=NO;for(CFIndex k=0;k<CFArrayGetCount(matches);k++){CTFontDescriptorRef m=(CTFontDescriptorRef)CFArrayGetValueAtIndex(matches,k);NSURL *u=take(CTFontDescriptorCopyAttribute(m,kCTFontURLAttribute));CHECK([u isFileURL]&&[[NSFileManager defaultManager] fileExistsAtPath:u.path]);found|=[u.path isEqual:ttf];NSDictionary *traits=take(CTFontDescriptorCopyAttribute(m,kCTFontTraitsAttribute));CHECK([traits[(id)kCTFontWeightTrait] isKindOfClass:NSNumber.class]&&[traits[(id)kCTFontSlantTrait] isKindOfClass:NSNumber.class]);}CHECK(found);CFRelease(matches);CFRelease(c);CFRelease(d);}
 CTFontDescriptorRef absent=CTFontDescriptorCreateWithNameAndSize(CFSTR("Mine_No_Such_Font_0913"),12);CHECK(absent);CTFontCollectionRef collection=CTFontCollectionCreateWithFontDescriptors((CFArrayRef)@[(id)absent],NULL);CFArrayRef empty=CTFontCollectionCreateMatchingFontDescriptors(collection);CHECK(empty&&CFArrayGetCount(empty)==0);CHECK(!CTFontCreateWithFontDescriptor(absent,12,NULL));CFRelease(empty);CFRelease(collection);CFRelease(absent);
 CHECK(!CTFontCreateWithFontDescriptor(NULL,12,NULL));CHECK(!CTFontCreateWithFontDescriptor((CTFontDescriptorRef)@"bad",12,NULL));CHECK(!CTFontManagerCreateFontDescriptorsFromURL((CFURLRef)[NSURL URLWithString:@"https://invalid.invalid/font"]));
 CTFontRef named=CTFontCreateWithName((CFStringRef)post,13,NULL);CHECK(named&&near(CTFontGetSize(named),13));validFont(named);CFRelease(named);
 for(int type=2;type<=3;type++){CTFontRef ui=CTFontCreateUIFontForLanguage(type,0,NULL);CHECK(ui&&near(CTFontGetSize(ui),13));validFont(ui);NSURL *u=take(CTFontCopyAttribute(ui,kCTFontURLAttribute));CHECK([[NSFileManager defaultManager] fileExistsAtPath:u.path]);CFRelease(ui);}CHECK(!CTFontCreateUIFontForLanguage(999,12,NULL));
}
struct Path {struct mine_font_path_element *expected;int count,index;CGAffineTransform matrix;};
static void pathElement(void *context,const CGPathElement *e){struct Path *p=context;CHECK(p->index<p->count);struct mine_font_path_element *n=p->expected+p->index++;CHECK((unsigned)e->type==n->operation);unsigned count=e->type==kCGPathElementAddCurveToPoint?3:e->type==kCGPathElementAddQuadCurveToPoint?2:e->type==kCGPathElementCloseSubpath?0:1;for(unsigned i=0;i<count;i++){CHECK(near(e->points[i].x,p->matrix.a*n->x[i]+p->matrix.c*n->y[i]+p->matrix.tx));CHECK(near(e->points[i].y,p->matrix.b*n->x[i]+p->matrix.d*n->y[i]+p->matrix.ty));}}
static void glyphs(CTFontRef f){
 UniChar text[]={'A','V',' '};CGGlyph gs[4]={0};CHECK(CTFontGetGlyphsForCharacters(f,text,gs,3));CHECK(gs[0]&&gs[1]&&gs[2]);uint32_t ids[]={gs[0],gs[1],gs[2]};struct mine_font_glyph_metrics ms[3];CHECK(!mine_font_glyph_metrics(mine_ctfont_native(f),ids,3,ms));
 CGSize adv[3];double total=CTFontGetAdvancesForGlyphs(f,kCTFontOrientationHorizontal,gs,adv,3);CHECK(near(total,ms[0].advance_x+ms[1].advance_x+ms[2].advance_x));for(int i=0;i<3;i++){CHECK(near(adv[i].width,ms[i].advance_x)&&near(adv[i].height,0));}CHECK(near(CTFontGetAdvancesForGlyphs(f,1,gs,NULL,3),total));
 CGRect boxes[3];CGRect box=CTFontGetBoundingRectsForGlyphs(f,1,gs,boxes,3);CHECK(!CGRectEqualToRect(box,CGRectNull));for(int i=0;i<3;i++)CHECK(near(boxes[i].origin.x,ms[i].x_min)&&near(boxes[i].origin.y,ms[i].y_min)&&near(boxes[i].size.width,ms[i].width)&&near(boxes[i].size.height,ms[i].height));
 CTFontGetVerticalTranslationsForGlyphs(f,gs,adv,3);for(int i=0;i<3;i++)CHECK(near(adv[i].width,ms[i].vertical_origin_x)&&near(adv[i].height,ms[i].vertical_origin_y));
 int64_t n=mine_font_glyph_name(mine_ctfont_native(f),gs[0],NULL,0);CHECK(n>0);char *name=malloc(n);CHECK(mine_font_glyph_name(mine_ctfont_native(f),gs[0],name,n)==n);CHECK(CTFontGetGlyphWithName(f,(CFStringRef)[NSString stringWithUTF8String:name])==gs[0]);free(name);
 UniChar missing[]={0xdbff,0xdfff};CGGlyph pair[]={123,123};CHECK(!CTFontGetGlyphsForCharacters(f,missing,pair,2)&&!pair[0]&&!pair[1]);CHECK(CTFontGetGlyphsForCharacters(f,NULL,NULL,0));
 CFArrayRef tags=CTFontCopyAvailableTables(f,0);CHECK(tags&&CFArrayGetCount(tags)>10);BOOL head=NO;for(CFIndex i=0;i<CFArrayGetCount(tags);i++)head|=(uintptr_t)CFArrayGetValueAtIndex(tags,i)==0x68656164;CHECK(head);CFRelease(tags);
 int count=mine_font_glyph_outline(mine_ctfont_native(f),gs[0],NULL,0);CHECK(count>0);struct mine_font_path_element *elements=calloc(count,sizeof(*elements));CHECK(mine_font_glyph_outline(mine_ctfont_native(f),gs[0],elements,count)==count);CGPathRef path=CTFontCreatePathForGlyph(f,gs[0],NULL);CHECK(path);struct Path state={elements,count,0,CGAffineTransformIdentity};CGPathApply(path,&state,pathElement);CHECK(state.index==count);CFRelease(path);
 CGAffineTransform m={2,.25,.125,1.5,4,-3};CTFontRef transformed=CTFontCreateCopyWithAttributes(f,0,&m,NULL);CHECK(transformed);CGSize a;CHECK(near(CTFontGetAdvancesForGlyphs(transformed,1,gs,&a,1),ms[0].advance_x*2));CHECK(near(a.height,ms[0].advance_x*.25));path=CTFontCreatePathForGlyph(transformed,gs[0],NULL);CHECK(path);state.index=0;state.matrix=m;CGPathApply(path,&state,pathElement);CHECK(state.index==count);CFRelease(path);CFRelease(transformed);free(elements);
 CTFontRef doubled=CTFontCreateCopyWithAttributes(f,24,NULL,NULL);CHECK(doubled&&near(CTFontGetSize(doubled),24));CHECK(near(CTFontGetAdvancesForGlyphs(doubled,1,gs,NULL,3),total*2));CHECK(near(CTFontGetSize(f),12));CFRelease(doubled);
 CHECK(!CTFontCopyVariation(f));CHECK(!CTFontCopyGraphicsFont(NULL,NULL));CHECK(!CTFontCreatePathForGlyph(NULL,0,NULL));
}
static int released;
static void providerRelease(void *info,const void *data,size_t n){CHECK(info==&released&&n>100);++released;free((void *)data);}
static void memoryFont(NSString *file){NSData *data=[NSData dataWithContentsOfFile:file];CHECK(data.length>100);void *bytes=malloc(data.length);memcpy(bytes,data.bytes,data.length);CGDataProviderRef provider=CGDataProviderCreateWithData(&released,bytes,data.length,providerRelease);CHECK(provider);CGFontRef cg=CGFontCreateWithDataProvider(provider);CHECK(cg);CGDataProviderRelease(provider);CHECK(!released);CTFontRef font=CTFontCreateWithGraphicsFont(cg,17,NULL,NULL);CHECK(font);CGFontRelease(cg);CHECK(!released);validFont(font);CHECK(!CTFontCopyAttribute(font,kCTFontURLAttribute));CTFontDescriptorRef d=NULL;cg=CTFontCopyGraphicsFont(font,&d);CHECK(cg&&d);CFDataRef table=CGFontCopyTableForTag(cg,0x68656164);CHECK(table&&CFDataGetLength(table)>20);CFRelease(table);CTFontRef copy=CTFontCreateWithGraphicsFont(cg,21,NULL,d);CHECK(copy&&near(CTFontGetSize(copy),21));CFRelease(d);CGFontRelease(cg);CFRelease(font);CHECK(!released);CFRelease(copy);CHECK(released==1);}
static void snapshots(CTFontRef f){
 NSMutableArray *cascade=[NSMutableArray array];NSMutableDictionary *feature=[@{(id)kCTFontFeatureTypeIdentifierKey:@1,(id)kCTFontFeatureSelectorIdentifierKey:@3} mutableCopy];NSMutableArray *features=[NSMutableArray arrayWithObject:feature];CTFontDescriptorRef d=descriptor(@{(id)kCTFontCascadeListAttribute:cascade,(id)kCTFontFeatureSettingsAttribute:features});CTFontRef copy=CTFontCreateCopyWithAttributes(f,0,NULL,d);CHECK(copy);CFRelease(d);[cascade addObject:@"changed"];feature[(id)kCTFontFeatureSelectorIdentifierKey]=@2;[features removeAllObjects];[feature release];NSArray *a=take(CTFontCopyAttribute(copy,kCTFontCascadeListAttribute));CHECK(a.count==0);a=take(CTFontCopyAttribute(copy,kCTFontFeatureSettingsAttribute));CHECK(a.count==1&&[a[0][(id)kCTFontFeatureSelectorIdentifierKey] intValue]==3);CFRelease(copy);
 CTFontRef same=CTFontCreateForString(f,CFSTR("abc"),CFRangeMake(0,3));CHECK(same&&CFEqual(same,f));CFRelease(same);CTFontRef fallback=CTFontCreateForString(f,CFSTR("桌面"),CFRangeMake(0,2));CHECK(fallback);UniChar ch=0x684c;CGGlyph g;CHECK(CTFontGetGlyphsForCharacters(fallback,&ch,&g,1)&&g);CHECK(!CFEqual(fallback,f));validFont(fallback);CFRelease(fallback);
}
static void variation(NSString *file) {
    CFArrayRef descriptors = CTFontManagerCreateFontDescriptorsFromURL((CFURLRef)[NSURL fileURLWithPath:file]);
    CHECK(descriptors && CFArrayGetCount(descriptors) > 0);
    CTFontDescriptorRef source = CFArrayGetValueAtIndex(descriptors, 0);
    CTFontRef base = CTFontCreateWithFontDescriptor(source, 20, NULL);
    CHECK(base);
    NSDictionary *original = take(CTFontCopyVariation(base));
    NSNumber *weight = @0x77676874;
    CHECK(original[weight]);

    NSArray *axes = take(CTFontCopyVariationAxes(base));
    CHECK(axes.count > 0);
    CHECK([axes isEqual:take(CTFontDescriptorCopyAttribute(source, kCTFontVariationAxesAttribute))]);
    NSDictionary *weightAxis = nil;
    for (NSDictionary *axis in axes) {
        if ([axis[(id)kCTFontVariationAxisIdentifierKey] isEqual:weight]) weightAxis = axis;
    }
    CHECK(weightAxis && [weightAxis[(id)kCTFontVariationAxisMinimumValueKey] doubleValue] <= 700);
    CHECK([weightAxis[(id)kCTFontVariationAxisMaximumValueKey] doubleValue] >= 700);
    CHECK(near([weightAxis[(id)kCTFontVariationAxisDefaultValueKey] doubleValue], [original[weight] doubleValue]));

    CTFontDescriptorRef modified = CTFontDescriptorCreateCopyWithVariation(source, (CFNumberRef)weight, 700);
    CHECK(modified);
    CFRelease(descriptors);
    CTFontRef bold = CTFontCreateCopyWithAttributes(base, 0, NULL, modified);
    CFRelease(modified);
    CHECK(bold);
    NSDictionary *now = take(CTFontCopyVariation(bold));
    CHECK(near([now[weight] doubleValue], 700));
    CHECK([take(CTFontCopyVariation(base)) isEqual:original]);
    UniChar character = 'm';
    CGGlyph a, b;
    CHECK(CTFontGetGlyphsForCharacters(base, &character, &a, 1) &&
          CTFontGetGlyphsForCharacters(bold, &character, &b, 1) && a == b);
    CHECK(!near(CTFontGetAdvancesForGlyphs(base, 1, &a, NULL, 1),
                CTFontGetAdvancesForGlyphs(bold, 1, &b, NULL, 1)));
    CTFontDescriptorRef attributes = NULL;
    CGFontRef graphics = CTFontCopyGraphicsFont(bold, &attributes);
    CHECK(graphics && attributes);
    CTFontRef reconstructed = CTFontCreateWithGraphicsFont(graphics, 20, NULL, attributes);
    CFRelease(attributes);
    CGFontRelease(graphics);
    CHECK(reconstructed && [take(CTFontCopyVariation(reconstructed)) isEqual:now]);
    CFRelease(reconstructed);
    CFRelease(bold);
    CFRelease(base);
}
static void identity(CTFontRef f){CTFontDescriptorRef d=descriptor(@{(id)kCTFontNameAttribute:@"NotoSerif-Regular"});CTFontRef serif=CTFontCreateCopyWithAttributes(f,15,NULL,d);CFRelease(d);CHECK(serif);CHECK([take(CTFontCopyFamilyName(serif)) isEqual:@"Noto Serif"]);CHECK([take(CTFontCopyFamilyName(f)) isEqual:@"Noto Sans"]);CHECK(near(CTFontGetSize(serif),15));CFRelease(serif);d=descriptor(@{(id)kCTFontFamilyNameAttribute:@"Noto Serif"});serif=CTFontCreateCopyWithAttributes(f,0,NULL,d);CFRelease(d);CHECK(serif&&[take(CTFontCopyFamilyName(serif)) isEqual:@"Noto Serif"]);CFRelease(serif);}
int main(int argc,char **argv){@autoreleasepool{CHECK(argc==4);CTFontRef f=NULL;catalogs([NSString stringWithUTF8String:argv[1]],[NSString stringWithUTF8String:argv[2]],&f);glyphs(f);memoryFont([NSString stringWithUTF8String:argv[1]]);snapshots(f);variation([NSString stringWithUTF8String:argv[3]]);identity(f);CFRelease(f);CHECK(CTGetCoreTextVersion()==0x70000);printf("coretext-fonts: %d checks; real catalog/TTC, names, glyph metrics/outlines, copy ownership, snapshots, variation and identity passed\n",checks);}return 0;}
