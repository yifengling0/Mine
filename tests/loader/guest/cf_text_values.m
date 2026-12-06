/* SPDX-License-Identifier: MIT -- public CF behavior plus Foundation interoperation. */
#import <Foundation/Foundation.h>
#include <CoreFoundation/CoreFoundation.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <stdint.h>
static unsigned checks;
#define CHECK(x) do { ++checks;if(!(x)){fprintf(stderr,"CF subtitles:%d:%s\n",__LINE__,#x);return 1;} }while(0)
#define ROUND(T,type,number) do{T in=(number),out=0;CFNumberRef n=CFNumberCreate(NULL,type,&in);CHECK(n);CHECK(CFNumberGetValue(n,type,&out));CHECK(!memcmp(&in,&out,sizeof(in)));CFRelease(n);}while(0)
int main(void) {@autoreleasepool {
    ROUND(int8_t,kCFNumberSInt8Type,-100);ROUND(int16_t,kCFNumberSInt16Type,-12345);
    ROUND(int32_t,kCFNumberSInt32Type,INT32_MIN);ROUND(int64_t,kCFNumberSInt64Type,INT64_C(9007199254740993));
    ROUND(float,kCFNumberFloat32Type,.4f);ROUND(double,kCFNumberFloat64Type,.4);
    ROUND(signed char,kCFNumberCharType,127);ROUND(short,kCFNumberShortType,-321);
    ROUND(int,kCFNumberIntType,42);ROUND(long,kCFNumberLongType,-1234567);
    ROUND(long long,kCFNumberLongLongType,INT64_MIN);ROUND(float,kCFNumberFloatType,-.4f);
    ROUND(double,kCFNumberDoubleType,-.75);ROUND(CFIndex,kCFNumberCFIndexType,123456789);
    ROUND(NSInteger,kCFNumberNSIntegerType,-987654321);ROUND(CGFloat,kCFNumberCGFloatType,1.25);
    double fraction=.4;CFNumberRef n=CFNumberCreate(NULL,kCFNumberDoubleType,&fraction);float rounded=0;
    CHECK(!CFNumberGetValue(n,kCFNumberFloatType,&rounded));CHECK(rounded==.4f);CFRelease(n);
    int64_t precise=INT64_C(9007199254740993);n=CFNumberCreate(NULL,kCFNumberSInt64Type,&precise);double loss=0;
    CHECK(!CFNumberGetValue(n,kCFNumberDoubleType,&loss));CHECK(loss==9007199254740992.);CFRelease(n);
    int sentinel=123;CHECK(!CFNumberGetValue(NULL,kCFNumberIntType,&sentinel));CHECK(sentinel==123);
    CHECK(!CFNumberCreate(NULL,99,&sentinel));
    char literal[] = "ABC\216";
    CFStringRef constant = __CFStringMakeConstantString(literal);
    literal[0] = 'Z';
    CHECK(constant && constant == __CFStringMakeConstantString("ABC\216"));
    CHECK(CFEqual(constant, CFSTR("ABCé")));
    CHECK(CFEqual(__CFStringMakeConstantString(""), CFSTR("")));
    uint32_t scalars[]={0x41,0,0x4e2d,0x1f600};
    CFStringRef text=CFStringCreateWithBytes(NULL,(UInt8 *)scalars,sizeof(scalars),kCFStringEncodingUTF32LE,0);
    CHECK(text && CFStringGetLength(text)==5);CHECK(CFStringGetCharacterAtIndex(text,3)==0xd83d);CHECK(CFStringGetCharacterAtIndex(text,4)==0xde00);
    unsigned char encoded[16];memset(encoded,0xa5,sizeof(encoded));CFIndex used=0;
    CHECK(CFStringGetBytes(text,CFRangeMake(0,5),kCFStringEncodingUTF8,0,0,encoded,sizeof(encoded),&used)==5);
    const unsigned char expected[]={0x41,0,0xe4,0xb8,0xad,0xf0,0x9f,0x98,0x80};CHECK(used==sizeof(expected));CHECK(!memcmp(encoded,expected,sizeof(expected)));CHECK(encoded[9]==0xa5);
    UInt8 be[sizeof(scalars)];for(unsigned i=0;i<4;i++)for(unsigned k=0;k<4;k++)be[4*i+k]=scalars[i]>>(24-8*k);
    CFStringRef same=CFStringCreateWithBytes(NULL,be,sizeof(be),kCFStringEncodingUTF32BE,0);CHECK(CFEqual(text,same));CFRelease(same);
    uint32_t invalid[]={0xd800,0x110000};for(unsigned i=0;i<2;i++)CHECK(!CFStringCreateWithBytes(NULL,(UInt8 *)&invalid[i],4,kCFStringEncodingUTF32LE,0));
    CHECK(!CFStringCreateWithBytes(NULL,(UInt8 *)scalars,15,kCFStringEncodingUTF32LE,0));CFRelease(text);
    const UInt8 bom[]={0xef,0xbb,0xbf,'A'};text=CFStringCreateWithBytes(NULL,bom,sizeof(bom),kCFStringEncodingUTF8,1);CHECK(CFEqual(text,CFSTR("A")));CFRelease(text);
    text=CFStringCreateWithBytes(NULL,bom,sizeof(bom),kCFStringEncodingUTF8,0);CHECK(CFStringGetLength(text)==2 && CFStringGetCharacterAtIndex(text,0)==0xfeff);CFRelease(text);
    char *borrowed=strdup("Noto Sans");text=CFStringCreateWithCStringNoCopy(NULL,borrowed,kCFStringEncodingASCII,kCFAllocatorNull);CHECK(CFEqual(text,CFSTR("Noto Sans")));CFRelease(text);CHECK(!strcmp(borrowed,"Noto Sans"));free(borrowed);
    UniChar *units=malloc(4);units[0]='A';units[1]=0x4e2d;text=CFStringCreateWithCharactersNoCopy(NULL,units,2,kCFAllocatorNull);CHECK(CFEqual(text,CFSTR("A中")));CFRelease(text);CHECK(units[1]==0x4e2d);free(units);
    char *owned=strdup("owned");text=CFStringCreateWithCStringNoCopy(NULL,owned,kCFStringEncodingUTF8,NULL);CHECK(text);CFRelease(text);
    CHECK(CFStringCompare(CFSTR("Noto Sans"),CFSTR("NOTO SANS"),kCFCompareCaseInsensitive)==kCFCompareEqualTo);
    CHECK(CFStringCompare(CFSTR("font2"),CFSTR("font10"),kCFCompareNumerically)<0);
    CHECK(CFStringCompare(CFSTR("e\u0301"),CFSTR("é"),0)!=kCFCompareEqualTo);
    CHECK(CFStringCompare(CFSTR("e\u0301"),CFSTR("é"),kCFCompareNonliteral)==kCFCompareEqualTo);
    CHECK(CFStringHasPrefix(CFSTR("中文.ttf"),CFSTR("中")));CHECK(CFStringHasSuffix(CFSTR("中文.ttf"),CFSTR(".ttf")));
    CFMutableStringRef folded = CFStringCreateMutableCopy(NULL, 0, CFSTR("Ｃafé Straße ①"));
    CFStringFold(folded, kCFCompareNumerically, NULL);
    CHECK(CFEqual(folded, CFSTR("Ｃafé Straße ①")));
    CFStringFold(folded, kCFCompareCaseInsensitive | kCFCompareDiacriticInsensitive | kCFCompareWidthInsensitive, NULL);
    CHECK(CFEqual(folded, CFSTR("cafe strasse ①")));
    CFRelease(folded);
    NSMutableString *kana = [NSMutableString stringWithString:@"外かな外"];
    CFRange selection = CFRangeMake(1,2);
    CHECK(CFStringTransform((CFMutableStringRef)kana,&selection,kCFStringTransformHiraganaKatakana,false));
    CHECK([kana isEqual:@"外カナ外"] && selection.location==1 && selection.length==2);
    const char *path="/tmp/Mine 字幕 name.ttf";CFURLRef url=CFURLCreateFromFileSystemRepresentation(NULL,(const UInt8 *)path,strlen(path),0);CHECK(url);
    text=CFURLCopyFileSystemPath(url,kCFURLPOSIXPathStyle);CHECK(CFEqual(text,CFSTR("/tmp/Mine 字幕 name.ttf")));CFRelease(text);CFRelease(url);
    CFMutableAttributedStringRef attr=CFAttributedStringCreateMutable(NULL,0);CHECK(attr);
    CFAttributedStringReplaceString(attr,CFRangeMake(0,0),CFSTR("A中😀"));CHECK([(id)attr length]==4);
    float weight=.4f;n=CFNumberCreate(NULL,kCFNumberFloatType,&weight);CFAttributedStringSetAttribute(attr,CFRangeMake(1,3),CFSTR("weight"),n);CFRelease(n);
    NSRange effective;NSNumber *held=[(NSAttributedString *)attr attribute:@"weight" atIndex:1 effectiveRange:&effective];CHECK(held.floatValue==weight && effective.location==1 && effective.length==3);
    CFAttributedStringReplaceString(attr,CFRangeMake(1,1),CFSTR("BC"));CHECK([[(id)attr string] isEqual:@"ABC😀"]);
    CFAttributedStringRemoveAttribute(attr,CFRangeMake(2,1),CFSTR("weight"));CHECK(![(NSAttributedString *)attr attribute:@"weight" atIndex:2 effectiveRange:NULL]);CHECK([(NSAttributedString *)attr attribute:@"weight" atIndex:1 effectiveRange:NULL]);CFRelease(attr);
    attr=CFAttributedStringCreateMutable(NULL,2);CFAttributedStringReplaceString(attr,CFRangeMake(0,0),CFSTR("AB"));BOOL raised=NO;
    @try {CFAttributedStringReplaceString(attr,CFRangeMake(2,0),CFSTR("C"));}@catch(NSException *e){raised=[e.name isEqual:NSRangeException];}
    CHECK(raised && [[(id)attr string] isEqual:@"AB"]);CFRelease(attr);
    printf("CF subtitles:number/string/UTF32/NoCopy/URL/attributed checks=%u\n",checks);return 0;
}}
