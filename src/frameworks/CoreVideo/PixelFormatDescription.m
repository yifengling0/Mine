/* SPDX-License-Identifier: MIT */
#import <CoreVideo/CoreVideo.h>
#import <Foundation/NSArray.h>
#import <Foundation/NSData.h>
#import <Foundation/NSDictionary.h>
#import <Foundation/NSNumber.h>
#import <Foundation/NSString.h>

CFStringRef const kCVPixelFormatName=CFSTR("Name");
CFStringRef const kCVPixelFormatConstant=CFSTR("PixelFormat");
CFStringRef const kCVPixelFormatPlanes=CFSTR("Planes");
CFStringRef const kCVPixelFormatContainsAlpha=CFSTR("ContainsAlpha");
CFStringRef const kCVPixelFormatContainsRGB=CFSTR("ContainsRGB");
CFStringRef const kCVPixelFormatContainsYCbCr=CFSTR("ContainsYCbCr");
CFStringRef const kCVPixelFormatOpenGLCompatibility=CFSTR("OpenGLCompatibility");
CFStringRef const kCVPixelFormatComponentRange=CFSTR("ComponentRange");
CFStringRef const kCVPixelFormatComponentRange_VideoRange=CFSTR("VideoRange");
CFStringRef const kCVPixelFormatComponentRange_FullRange=CFSTR("FullRange");
CFStringRef const kCVPixelFormatBitsPerBlock=CFSTR("BitsPerBlock");
CFStringRef const kCVPixelFormatBlockWidth=CFSTR("BlockWidth");
CFStringRef const kCVPixelFormatBlockHeight=CFSTR("BlockHeight");
CFStringRef const kCVPixelFormatBlackBlock=CFSTR("BlackBlock");
CFStringRef const kCVPixelFormatHorizontalSubsampling=CFSTR("HorizontalSubsampling");
CFStringRef const kCVPixelFormatVerticalSubsampling=CFSTR("VerticalSubsampling");

typedef struct { OSType code; NSString *name; uint8_t bits, planes; BOOL videoRange, rgb; } PixelFormat;
static const PixelFormat formats[]={
    {kCVPixelFormatType_32ARGB,@"32-bit ARGB",32,1,NO,YES},
    {kCVPixelFormatType_32BGRA,@"32-bit BGRA",32,1,NO,YES},
    {kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange,@"8-bit Bi-Planar YCbCr 4:2:0 (video range)",8,2,YES,NO},
    {kCVPixelFormatType_420YpCbCr8BiPlanarFullRange,@"8-bit Bi-Planar YCbCr 4:2:0 (full range)",8,2,NO,NO},
    {kCVPixelFormatType_420YpCbCr10BiPlanarVideoRange,@"10-bit Bi-Planar YCbCr 4:2:0 (video range)",16,2,YES,NO},
    {kCVPixelFormatType_420YpCbCr10BiPlanarFullRange,@"10-bit Bi-Planar YCbCr 4:2:0 (full range)",16,2,NO,NO},
    {kCVPixelFormatType_422YpCbCr10BiPlanarVideoRange,@"10-bit Bi-Planar YCbCr 4:2:2 (video range)",16,2,YES,NO},
    {kCVPixelFormatType_422YpCbCr16,@"16-bit CbY'CrY' 4:2:2 (video range)",64,1,YES,NO},
    {kCVPixelFormatType_4444AYpCbCr16,@"16-bit AY'CbCr 4:4:4:4 (video range)",64,1,YES,NO},
    {kCVPixelFormatType_420YpCbCr8Planar,@"8-bit Planar YCbCr 4:2:0",8,3,YES,NO},
    {kCVPixelFormatType_DisparityFloat16,@"16-bit floating-point disparity",16,1,NO,NO},
    {kCVPixelFormatType_DisparityFloat32,@"32-bit floating-point disparity",32,1,NO,NO},
    {kCVPixelFormatType_DepthFloat16,@"16-bit floating-point depth",16,1,NO,NO},
    {kCVPixelFormatType_DepthFloat32,@"32-bit floating-point depth",32,1,NO,NO}
};
static NSMutableDictionary *registeredFormats;
static NSMutableDictionary *builtInDescriptions;

static NSDictionary *planeDescription(unsigned bits,unsigned horizontal,unsigned vertical,const uint8_t *black) {
    return @{
        (id)kCVPixelFormatBitsPerBlock:@(bits), (id)kCVPixelFormatBlockWidth:@1, (id)kCVPixelFormatBlockHeight:@1,
        (id)kCVPixelFormatHorizontalSubsampling:@(horizontal), (id)kCVPixelFormatVerticalSubsampling:@(vertical),
        (id)kCVPixelFormatBlackBlock:[NSData dataWithBytes:black length:bits/8]
    };
}
static NSDictionary *describe(const PixelFormat *format) {
    uint8_t black[8]={0};
    BOOL planar=format->planes>1;
    BOOL ayuv16=format->code==kCVPixelFormatType_4444AYpCbCr16;
    BOOL v216=format->code==kCVPixelFormatType_422YpCbCr16;
    NSMutableDictionary *description=[NSMutableDictionary dictionaryWithDictionary:@{
        (id)kCVPixelFormatName:format->name, (id)kCVPixelFormatConstant:@(format->code),
        (id)kCVPixelFormatContainsAlpha:@(format->rgb || ayuv16), (id)kCVPixelFormatContainsRGB:@(format->rgb),
        (id)kCVPixelFormatContainsYCbCr:@(planar || ayuv16 || v216),
        (id)kCVPixelFormatOpenGLCompatibility:@(format->code == kCVPixelFormatType_32BGRA),
        (id)kCVPixelFormatComponentRange:(id)(format->videoRange?kCVPixelFormatComponentRange_VideoRange:
                                                               kCVPixelFormatComponentRange_FullRange)
    }];
    if (planar) {
        if (format->bits==16) black[1]=format->videoRange?0x10:0;
        else black[0]=format->videoRange?16:0;
        NSDictionary *luma=planeDescription(format->bits,1,1,black);
        if (format->bits==16) black[1]=black[3]=0x80;
        else black[0]=black[1]=128;
        unsigned vertical=format->code==kCVPixelFormatType_422YpCbCr10BiPlanarVideoRange?1:2;
        NSDictionary *chroma=planeDescription(format->planes==2?format->bits*2:format->bits,2,vertical,black);
        description[(id)kCVPixelFormatPlanes]=format->planes==2?@[luma,chroma]:@[luma,chroma,chroma];
    } else {
        if (format->rgb) black[format->code==kCVPixelFormatType_32ARGB ? 0 : 3]=255;
        if (ayuv16) {
            black[0]=black[1]=255;
            black[3]=0x10;
            black[5]=black[7]=0x80;
        }
        if (v216) {
            black[1]=black[5]=0x80;
            black[3]=black[7]=0x10;
        }
        [description addEntriesFromDictionary:planeDescription(format->bits,1,1,black)];
        if (v216)description[(id)kCVPixelFormatBlockWidth]=@2;
    }
    return [[description copy] autorelease];
}
static BOOL acceptsAllocator(CFAllocatorRef allocator) {
    return !allocator || allocator==kCFAllocatorSystemDefault || allocator==kCFAllocatorMalloc || allocator==kCFAllocatorMallocZone;
}
CFDictionaryRef CVPixelFormatDescriptionCreateWithPixelFormatType(CFAllocatorRef allocator,OSType code) {
    if (!acceptsAllocator(allocator)) return NULL;
    @autoreleasepool {
        NSNumber *key=@(code);
        @synchronized (NSDictionary.class) {
            NSDictionary *value=registeredFormats[key]?:builtInDescriptions[key];
            if (!value) {
                for (size_t i=0; i<sizeof(formats)/sizeof(formats[0]); ++i) {
                    if (formats[i].code!=code) continue;
                    value=describe(&formats[i]);
                    if (!builtInDescriptions) builtInDescriptions=[NSMutableDictionary new];
                    builtInDescriptions[key]=value;
                    break;
                }
            }
            return (CFDictionaryRef)[value retain];
        }
    }
}
void CVPixelFormatDescriptionRegisterDescriptionWithPixelFormatType(CFDictionaryRef description,OSType code) {
    if (!code || ![(id)description isKindOfClass:NSDictionary.class]) return;
    @autoreleasepool {
        NSMutableDictionary *copy=[[(NSDictionary *)description mutableCopy] autorelease];
        copy[(id)kCVPixelFormatConstant]=@(code);
        NSDictionary *snapshot=[[copy copy] autorelease];
        @synchronized (NSDictionary.class) {
            if (!registeredFormats) registeredFormats=[NSMutableDictionary new];
            registeredFormats[@(code)]=snapshot;
        }
    }
}
CFArrayRef CVPixelFormatDescriptionArrayCreateWithAllPixelFormatTypes(CFAllocatorRef allocator) {
    if (!acceptsAllocator(allocator)) return NULL;
    @autoreleasepool {
        NSMutableArray *values=[NSMutableArray arrayWithCapacity:sizeof(formats)/sizeof(formats[0])];
        for (size_t i=0; i<sizeof(formats)/sizeof(formats[0]); ++i) [values addObject:@(formats[i].code)];
        @synchronized (NSDictionary.class) {
            for (NSNumber *registered in registeredFormats)
                if (![values containsObject:registered]) [values addObject:registered];
        }
        return (CFArrayRef)[values copy];
    }
}
