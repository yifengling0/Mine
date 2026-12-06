/* SPDX-License-Identifier: MIT -- CG ownership, table bytes and callback geometry. */
#import <Foundation/Foundation.h>
#include <CoreGraphics/CoreGraphics.h>
#include "../../../src/frameworks/CoreGraphics/MineFontInternal.h"
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <math.h>
static unsigned checks,released;
#define CHECK(x) do{checks++;if(!(x)){fprintf(stderr,"CG font data:%d:%s\n",__LINE__,#x);return 1;}}while(0)
static void releaseBytes(void *info,const void *bytes,size_t length){if(info==&released && length)released++;free((void *)bytes);}
static uint16_t be16(const unsigned char *p){return (uint16_t)((p[0]<<8)|p[1]);}
static uint32_t be32(const unsigned char *p){return ((uint32_t)p[0]<<24)|((uint32_t)p[1]<<16)|((uint32_t)p[2]<<8)|p[3];}
struct PathCheck{unsigned items,points;int error;};
static void pathCallback(void *info,const CGPathElement *element){
    struct PathCheck *check=info;const unsigned counts[]={1,1,2,3,0};
    const unsigned order[]={0,2,3,1,4};const double expected[][2]={{6.5,13.5},{10,20.5},{13.5,27.5},{17,34.5},{20.5,41.5},{24,48.5},{27.5,55.5}};
    if(check->items>=5 || element->type!=order[check->items]){check->error=1;return;}
    unsigned n=counts[element->type];if(!n && element->points)check->error=2;
    for(unsigned i=0;i<n;i++,check->points++)if(element->points[i].x!=expected[check->points][0] || element->points[i].y!=expected[check->points][1])check->error=3;
    check->items++;
}
int main(void){@autoreleasepool{
    CGAffineTransform scaled=CGAffineTransformScale((CGAffineTransform){1,2,3,4,5,6},2,3);
    CHECK(scaled.a==2&&scaled.b==4&&scaled.c==9&&scaled.d==12&&scaled.tx==5&&scaled.ty==6);
    CHECK(CGAffineTransformIdentity.a==1&&CGAffineTransformIdentity.d==1&&CGAffineTransformIdentity.b==0);
    NSData *data=[NSData dataWithContentsOfFile:@"/usr/share/fonts/noto/NotoSans-Regular.ttf"];CHECK(data.length>1000);
    unsigned char *bytes=malloc(data.length);CHECK(bytes);memcpy(bytes,data.bytes,data.length);
    CGDataProviderRef provider=CGDataProviderCreateWithData(&released,bytes,data.length,releaseBytes);CHECK(provider);
    CGFontRef font=CGFontCreateWithDataProvider(provider);CHECK(font);CGDataProviderRelease(provider);CHECK(!released);
    uint64_t face=mine_cgfont_native_face(font);CHECK(face);
    uint32_t scalar='A',glyph=0;CHECK(!mine_font_map_scalars(face,&scalar,1,&glyph)&&glyph&&glyph<=65535);
    CFStringRef name=CGFontCopyGlyphNameForGlyph(font,(CGGlyph)glyph);
    CHECK(name && CFStringGetLength(name) && CGFontGetGlyphWithGlyphName(font, name) == glyph);
    CFRelease(name);
    name=CGFontCopyPostScriptName(font);CHECK(name&&CFStringGetLength(name));CFRelease(name);
    const unsigned char *raw=data.bytes;uint32_t offset=0,length=0;
    for(unsigned i=0;i<be16(raw+4);i++)if(be32(raw+12+i*16)==0x68656164){offset=be32(raw+20+i*16);length=be32(raw+24+i*16);}
    CHECK(length>=54 && offset+length<=data.length);
    CFDataRef table=CGFontCopyTableForTag(font,0x68656164);CHECK(table&&CFDataGetLength(table)==length);CHECK(!memcmp(CFDataGetBytePtr(table),raw+offset,length));CFRelease(table);
    CHECK(!CGFontCopyTableForTag(font,0xffffffff));
    CHECK(CGFontRetain(font)==font);CGFontRelease(font);CHECK(!released);
    struct mine_font_face_info info;CHECK(!mine_font_face_info(face,0,&info));CGFontRelease(font);CHECK(released==1);CHECK(mine_font_face_info(face,0,&info)<0);
    uint64_t owned=mine_font_open_file("/usr/share/fonts/noto/NotoSans-Regular.ttf",0,12);CHECK(owned);
    font=mine_cgfont_create_native_face(owned);CHECK(font&&mine_cgfont_native_face(font)==owned);CGFontRelease(font);CHECK(mine_font_face_info(owned,0,&info)<0);
    char *bad=malloc(3);memcpy(bad,"bad",3);provider=CGDataProviderCreateWithData(&released,bad,3,releaseBytes);CHECK(provider);CHECK(!CGFontCreateWithDataProvider(provider));CHECK(released==1);CGDataProviderRelease(provider);CHECK(released==2);
    struct mine_font_path_element elements[5]={0};elements[0].operation=0;elements[0].x[0]=1;elements[0].y[0]=2;
    elements[1].operation=2;elements[1].x[0]=3;elements[1].y[0]=4;elements[1].x[1]=5;elements[1].y[1]=6;
    elements[2].operation=3;elements[2].x[0]=7;elements[2].y[0]=8;elements[2].x[1]=9;elements[2].y[1]=10;elements[2].x[2]=11;elements[2].y[2]=12;
    elements[3].operation=1;elements[3].x[0]=13;elements[3].y[0]=14;elements[4].operation=4;
    CGAffineTransform transform={2,.5,-.25,3,5,7};CGPathRef path=mine_cgpath_create_elements(elements,5,&transform);CHECK(path);memset(elements,0,sizeof(elements));
    struct PathCheck pc={0};CGPathApply(path,&pc,pathCallback);CHECK(pc.items==5&&pc.points==7&&!pc.error);
    struct PathCheck blockCheck={0};
    struct PathCheck *blockState=&blockCheck;
    CGPathApplyWithBlock(path, ^(const CGPathElement *element) { pathCallback(blockState,element); });
    CHECK(blockCheck.items==5 && blockCheck.points==7 && !blockCheck.error);
    CFRelease(path);
    path=mine_cgpath_create_elements(NULL,0,NULL);CHECK(path);pc=(struct PathCheck){0};CGPathApply(path,&pc,pathCallback);CHECK(!pc.items);CFRelease(path);
    elements[0].operation=9;CHECK(!mine_cgpath_create_elements(elements,1,NULL));elements[0].operation=0;elements[0].x[0]=NAN;CHECK(!mine_cgpath_create_elements(elements,1,NULL));CHECK(!mine_cgpath_create_elements(NULL,1,NULL));
    printf("CG font data:checks=%u real provider font/table/name/owned face and transformed path callbacks\n",checks);return 0;
}}
