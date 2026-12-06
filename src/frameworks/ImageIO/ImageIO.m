/* SPDX-License-Identifier: MIT -- ImageIO over Mine bitmap codecs and zlib.
 * JPEG writing uses the unmodified, locked MIT alternative of stb_image_write. */
#import <Foundation/Foundation.h>
#import <ImageIO/ImageIO.h>
#import <CoreGraphics/CoreGraphics.h>
#import "MetadataInternal.h"
#import "../CoreGraphics/ImageDecode.h"
#import "../CoreGraphics/MineImageInternal.h"
#include <zlib.h>
#include <stdint.h>
#include <limits.h>
#include <math.h>
#include <stdlib.h>
#include <string.h>
#define STB_IMAGE_WRITE_IMPLEMENTATION
#define STB_IMAGE_WRITE_STATIC
#define STBI_WRITE_NO_STDIO
#include "../../../third_party/stb-image/stb_image_write.h"

const CFStringRef kCGImagePropertyPixelWidth=(CFStringRef)@"PixelWidth";
const CFStringRef kCGImagePropertyPixelHeight=(CFStringRef)@"PixelHeight";
const CFStringRef kCGImagePropertyOrientation=(CFStringRef)@"Orientation";
const CFStringRef kCGImagePropertyHasAlpha=(CFStringRef)@"HasAlpha";
const CFStringRef kCGImagePropertyFileSize=(CFStringRef)@"FileSize";
const CFStringRef kCGImagePropertyDPIWidth=(CFStringRef)@"DPIWidth";
const CFStringRef kCGImagePropertyDPIHeight=(CFStringRef)@"DPIHeight";
const CFStringRef kCGImagePropertyExifDictionary=(CFStringRef)@"{Exif}";
const CFStringRef kCGImagePropertyExifDateTimeOriginal=(CFStringRef)@"DateTimeOriginal";
const CFStringRef kCGImagePropertyExifUserComment=(CFStringRef)@"UserComment";
const CFStringRef kCGImageProperty8BIMDictionary=(CFStringRef)@"{8BIM}";
const CFStringRef kCGImagePropertyCIFFDictionary=(CFStringRef)@"{CIFF}";
const CFStringRef kCGImagePropertyDNGDictionary=(CFStringRef)@"{DNG}";
const CFStringRef kCGImagePropertyExifAuxDictionary=(CFStringRef)@"{ExifAux}";
const CFStringRef kCGImagePropertyGPSDictionary=(CFStringRef)@"{GPS}";
const CFStringRef kCGImagePropertyGPSLatitude=(CFStringRef)@"Latitude", kCGImagePropertyGPSLatitudeRef=(CFStringRef)@"LatitudeRef";
const CFStringRef kCGImagePropertyGPSLongitude=(CFStringRef)@"Longitude", kCGImagePropertyGPSLongitudeRef=(CFStringRef)@"LongitudeRef";
const CFStringRef kCGImagePropertyTIFFDateTime=(CFStringRef)@"DateTime";
const CFStringRef kCGImagePropertyIPTCDictionary=(CFStringRef)@"{IPTC}";
const CFStringRef kCGImagePropertyMakerCanonDictionary=(CFStringRef)@"{MakerCanon}";
const CFStringRef kCGImagePropertyMakerAppleDictionary=(CFStringRef)@"{MakerApple}";
const CFStringRef kCGImagePropertyMakerNikonDictionary=(CFStringRef)@"{MakerNikon}";
const CFStringRef kCGImagePropertyPNGDictionary=(CFStringRef)@"{PNG}";
const CFStringRef kCGImagePropertyRawDictionary=(CFStringRef)@"{Raw}";
const CFStringRef kCGImagePropertyTIFFDictionary=(CFStringRef)@"{TIFF}";
const CFStringRef kCGImagePropertyTIFFImageDescription=(CFStringRef)@"ImageDescription";
const CFStringRef kCGImagePropertyColorModel=(CFStringRef)@"ColorModel";
const CFStringRef kCGImagePropertyDepth=(CFStringRef)@"Depth";
const CFStringRef kCGImagePropertyProfileName=(CFStringRef)@"ProfileName";
const CFStringRef kCGImagePropertyAPNGDelayTime=(CFStringRef)@"DelayTime";
const CFStringRef kCGImagePropertyAPNGUnclampedDelayTime=(CFStringRef)@"UnclampedDelayTime";
const CFStringRef kCGImagePropertyAPNGLoopCount=(CFStringRef)@"LoopCount";
const CFStringRef kCGImagePropertyGIFDictionary=(CFStringRef)@"{GIF}";
const CFStringRef kCGImagePropertyGIFDelayTime=(CFStringRef)@"DelayTime";
const CFStringRef kCGImagePropertyGIFUnclampedDelayTime=(CFStringRef)@"UnclampedDelayTime";
const CFStringRef kCGImagePropertyGIFLoopCount=(CFStringRef)@"LoopCount";
const CFStringRef kCGImagePropertyGIFHasGlobalColorMap=(CFStringRef)@"HasGlobalColorMap";
const CFStringRef kCGImageDestinationLossyCompressionQuality=(CFStringRef)@"kCGImageDestinationLossyCompressionQuality";
const CFStringRef kCGImageDestinationBackgroundColor=(CFStringRef)@"kCGImageDestinationBackgroundColor";
const CFStringRef kCGImageDestinationEmbedThumbnail=(CFStringRef)@"kCGImageDestinationEmbedThumbnail";
const CFStringRef kCGImageDestinationImageMaxPixelSize=(CFStringRef)@"kCGImageDestinationImageMaxPixelSize";
const CFStringRef kCGImageSourceShouldAllowFloat=(CFStringRef)@"kCGImageSourceShouldAllowFloat";
const CFStringRef kCGImageSourceShouldCache=(CFStringRef)@"kCGImageSourceShouldCache";
const CFStringRef kCGImageSourceShouldCacheImmediately=(CFStringRef)@"kCGImageSourceShouldCacheImmediately";
const CFStringRef kCGImageSourceTypeIdentifierHint=(CFStringRef)@"kCGImageSourceTypeIdentifierHint";
const CFStringRef kCGImageSourceCreateThumbnailFromImageAlways=(CFStringRef)@"kCGImageSourceCreateThumbnailFromImageAlways";
const CFStringRef kCGImageSourceCreateThumbnailWithTransform=(CFStringRef)@"kCGImageSourceCreateThumbnailWithTransform";
const CFStringRef kCGImageSourceThumbnailMaxPixelSize=(CFStringRef)@"kCGImageSourceThumbnailMaxPixelSize";
const CFStringRef kCGImageSourceSubsampleFactor=(CFStringRef)@"kCGImageSourceSubsampleFactor";

static const size_t maxXMPBytes=4*1024*1024;
static const size_t maxICCBytes=16*1024*1024;
static const char jpegICCPrefix[]="ICC_PROFILE";
enum { JPEGICCPartBytes = 65519 };
static const char jpegXMPPrefix[]="http://ns.adobe.com/xap/1.0/";
static const char pngXMPKeyword[]="XML:com.adobe.xmp";

static BOOL emptyOptions(CFDictionaryRef options) {
    return !options||([(id)options isKindOfClass:NSDictionary.class]&&![(NSDictionary *)options count]);
}

static unsigned subsampleFactor(id value) {
    if (![value isKindOfClass:NSNumber.class]) return 0;
    double n=[value doubleValue];
    return n==2 || n==4 || n==8 ? (unsigned)n : 0;
}

static BOOL sourceOptions(CFDictionaryRef options) {
    if(!options)return YES;
    if(![(id)options isKindOfClass:NSDictionary.class])return NO;
    NSDictionary *values=(NSDictionary *)options;
    for(id key in values) {
        if([key isEqual:(id)kCGImageSourceTypeIdentifierHint]) {
            if(![values[key] isKindOfClass:NSString.class])return NO;
        } else if([key isEqual:(id)kCGImageSourceShouldAllowFloat] ||
                  [key isEqual:(id)kCGImageSourceShouldCache] || [key isEqual:(id)kCGImageSourceShouldCacheImmediately]) {
            if(![values[key] isKindOfClass:NSNumber.class])return NO;
        } else if([key isEqual:(id)kCGImageSourceSubsampleFactor]) {
            if(!subsampleFactor(values[key]))return NO;
        } else return NO;
    }
    return YES;
}

static uint16_t read16(const unsigned char *p,BOOL little) {
    return little ? (uint16_t)p[0]|(uint16_t)p[1]<<8 : (uint16_t)p[0]<<8|p[1];
}
static uint32_t read32(const unsigned char *p,BOOL little) {
    return little ? (uint32_t)read16(p,YES)|((uint32_t)read16(p+2,YES)<<16) :
        ((uint32_t)read16(p,NO)<<16)|read16(p+2,NO);
}

typedef struct {
    CFStringRef type;
    BOOL hasAlpha,gray,srgb;
    unsigned depth;
    uint32_t orientation,exifWidth,exifHeight,exifColorSpace;
    uint32_t width,height;
    uint32_t pngGamma,pngSRGB,apngLoopCount;
    BOOL animatedPNG;
    double dpiWidth,dpiHeight;
    NSString *exifDate,*exifComment,*tiffDescription,*tiffDate;
    NSDictionary *gps;
    NSData *xmp,*icc;
    size_t gifWidth,gifHeight;
    int gifLoopCount;
    BOOL gifGlobalMap;
} SourceMetadata;

typedef struct { const unsigned char *bytes;size_t length;BOOL little; } ExifData;

static const unsigned char *exifField(ExifData t,uint32_t directory,uint16_t tag) {
    if(directory<8||directory>t.length||t.length-directory<2)return NULL;
    const unsigned char *fields=t.bytes+directory;
    uint16_t count=read16(fields,t.little);
    if(count>(t.length-directory-2)/12)return NULL;
    for(uint16_t i=0;i<count;++i) {
        const unsigned char *entry=fields+2+(size_t)i*12;
        if(read16(entry,t.little)==tag)return entry;
    }
    return NULL;
}

static uint32_t exifUnsigned(ExifData t,uint32_t directory,uint16_t tag) {
    const unsigned char *entry=exifField(t,directory,tag);
    if(!entry||read32(entry+4,t.little)!=1)return 0;
    uint16_t type=read16(entry+2,t.little);
    if(type==3)return read16(entry+8,t.little);
    if(type==4)return read32(entry+8,t.little);
    return 0;
}

static double exifRational(ExifData t,uint32_t directory,uint16_t tag) {
    const unsigned char *entry=exifField(t,directory,tag);
    if(!entry||read16(entry+2,t.little)!=5||read32(entry+4,t.little)!=1)return 0;
    uint32_t offset=read32(entry+8,t.little);
    if(offset>t.length||t.length-offset<8)return 0;
    uint32_t denominator=read32(t.bytes+offset+4,t.little);
    return denominator?(double)read32(t.bytes+offset,t.little)/denominator:0;
}

static NSString *exifText(ExifData t,uint32_t directory,uint16_t tag,BOOL comment) {
    const unsigned char *entry=exifField(t,directory,tag);
    if(!entry||read16(entry+2,t.little)!=(comment?7:2))return nil;
    size_t length=read32(entry+4,t.little);
    if(!length||length>65525)return nil;
    const unsigned char *bytes=entry+8;
    if(length>4) {
        size_t offset=read32(bytes,t.little);
        if(offset>t.length||length>t.length-offset)return nil;
        bytes=t.bytes+offset;
    }
    NSStringEncoding encoding=NSASCIIStringEncoding;
    if(comment) {
        if(length<8)return nil;
        if(!memcmp(bytes,"UNICODE\0",8)) {
            encoding=t.little?NSUTF16LittleEndianStringEncoding:NSUTF16BigEndianStringEncoding;
            if(length>=10 && read16(bytes+8,NO)==0xfeff) { encoding=NSUTF16BigEndianStringEncoding;bytes+=2;length-=2; }
            else if(length>=10 && read16(bytes+8,YES)==0xfeff) { encoding=NSUTF16LittleEndianStringEncoding;bytes+=2;length-=2; }
        } else if(memcmp(bytes,"ASCII\0\0\0",8)) return nil;
        bytes+=8;length-=8;
    }
    if(encoding==NSASCIIStringEncoding) {
        const unsigned char *end=memchr(bytes,0,length);
        if(end)length=(size_t)(end-bytes);
    } else {
        if(length%2)return nil;
        while(length>=2 && !bytes[length-1] && !bytes[length-2])length-=2;
    }
    return [[[NSString alloc] initWithBytes:bytes length:length encoding:encoding] autorelease];
}

static NSNumber *gpsCoordinate(ExifData t,uint32_t dir,uint16_t tag,unsigned limit) {
    const uint8_t *field=exifField(t,dir,tag);
    if (!field || read16(field+2,t.little)!=5 || read32(field+4,t.little)!=3) return nil;
    size_t start=read32(field+8,t.little);
    if (start>t.length || t.length-start<24) return nil;
    double value=0,scale=1;
    for (unsigned index=0;index<3;++index) {
        const uint8_t *part=t.bytes+start+index*8;
        uint32_t den=read32(part+4,t.little);
        if (!den) return nil;
        double amount=(double)read32(part,t.little)/den;
        if (index && amount>=60) return nil;
        value+=amount/scale;scale*=60;
    }
    return value<=limit ? @(value) : nil;
}
static void readExif(const unsigned char *bytes,size_t length,SourceMetadata *metadata) {
    if(length<8)return;
    BOOL little=bytes[0]=='I'&&bytes[1]=='I';
    if(!little&&(bytes[0]!='M'||bytes[1]!='M'))return;
    ExifData t={bytes,length,little};
    if(read16(bytes+2,little)!=42)return;
    uint32_t directory=read32(bytes+4,little);
    metadata->tiffDescription=exifText(t,directory,0x010e,NO) ?: metadata->tiffDescription;
    metadata->tiffDate=exifText(t,directory,0x0132,NO) ?: metadata->tiffDate;
    uint32_t gps=exifUnsigned(t,directory,0x8825);
    if (gps) {
        NSMutableDictionary *values=[NSMutableDictionary dictionary];
        NSNumber *lat=gpsCoordinate(t,gps,2,90),*lon=gpsCoordinate(t,gps,4,180);
        NSString *ns=exifText(t,gps,1,NO),*ew=exifText(t,gps,3,NO);
        if (lat) values[(id)kCGImagePropertyGPSLatitude]=lat;
        if (lon) values[(id)kCGImagePropertyGPSLongitude]=lon;
        if ([ns isEqual:@"N"] || [ns isEqual:@"S"]) values[(id)kCGImagePropertyGPSLatitudeRef]=ns;
        if ([ew isEqual:@"W"] || [ew isEqual:@"E"]) values[(id)kCGImagePropertyGPSLongitudeRef]=ew;
        if (values.count) metadata->gps=[[values copy] autorelease];
    }
    uint32_t orientation=exifUnsigned(t,directory,0x0112);
    if(orientation>=1&&orientation<=8)metadata->orientation=orientation;
    uint32_t unit=exifUnsigned(t,directory,0x0128);
    if(unit==2||unit==3) {
        double scale=unit==2?1:2.54;
        metadata->dpiWidth=scale*exifRational(t,directory,0x011a);
        metadata->dpiHeight=scale*exifRational(t,directory,0x011b);
    }
    uint32_t exif=exifUnsigned(t,directory,0x8769);
    metadata->exifWidth=exifUnsigned(t,exif,0xa002);
    metadata->exifHeight=exifUnsigned(t,exif,0xa003);
    metadata->exifColorSpace=exifUnsigned(t,exif,0xa001);
    metadata->exifDate=exifText(t,exif,0x9003,NO)?:metadata->exifDate;
    metadata->exifComment=exifText(t,exif,0x9286,YES)?:metadata->exifComment;
}

static NSData *readPNGXMP(const unsigned char *bytes,size_t length) {
    if(length<sizeof(pngXMPKeyword)+4||memcmp(bytes,pngXMPKeyword,sizeof(pngXMPKeyword)))return nil;
    bytes+=sizeof(pngXMPKeyword);length-=sizeof(pngXMPKeyword);
    unsigned compressed=bytes[0];
    if(compressed>1||bytes[1])return nil;
    bytes+=2;length-=2;
    for(unsigned field=0;field<2;++field) {
        const unsigned char *end=memchr(bytes,0,length);
        if(!end)return nil;
        length-=(size_t)(end+1-bytes);bytes=end+1;
    }
    if(!length||length>maxXMPBytes)return nil;
    if(!compressed)return [NSData dataWithBytes:bytes length:length];
    NSMutableData *result=[NSMutableData dataWithLength:maxXMPBytes];
    uLongf written=result.length;
    if(uncompress(result.mutableBytes,&written,bytes,length)!=Z_OK)return nil;
    result.length=written;
    return result;
}

static NSData *readPNGICC(const unsigned char *bytes,size_t length) {
    const unsigned char *end=memchr(bytes,0,length);
    if(!end || end==bytes || end-bytes>79 || (size_t)(end-bytes)+2>=length || end[1])return nil;
    length-=(size_t)(end+2-bytes);bytes=end+2;
    /* Grow only to the size declared by the validated ICC header. */
    z_stream stream={0};
    unsigned char header[128];
    if(length>UINT_MAX || inflateInit(&stream)!=Z_OK)return nil;
    stream.next_in=(Bytef *)bytes;stream.avail_in=(uInt)length;
    stream.next_out=header;stream.avail_out=sizeof(header);
    int result=inflate(&stream,Z_NO_FLUSH);
    uint32_t size=stream.avail_out?0:read32(header,NO);
    NSData *profile=nil;
    if((result==Z_OK || result==Z_STREAM_END) && size>=sizeof(header) && size<=maxICCBytes) {
        NSMutableData *buffer=[NSMutableData dataWithLength:size];
        memcpy(buffer.mutableBytes,header,sizeof(header));
        stream.next_out=(Bytef *)buffer.mutableBytes+sizeof(header);
        stream.avail_out=size-sizeof(header);
        if(result!=Z_STREAM_END)result=inflate(&stream,Z_FINISH);
        if(result==Z_STREAM_END && !stream.avail_out)profile=buffer;
    }
    inflateEnd(&stream);
    return profile;
}

static BOOL pngMetadata(const unsigned char *p,size_t n,SourceMetadata *m) {
    if(n<33||read32(p+8,NO)!=13||memcmp(p+12,"IHDR",4)||p[24]!=8)return NO;
    m->type=(CFStringRef)@"public.png";
    m->hasAlpha=p[25]==4||p[25]==6;
    m->gray=p[25]==0||p[25]==4;
    m->depth=p[24];
    m->width=read32(p+16,NO);
    m->height=read32(p+20,NO);
    double dpiWidth=0,dpiHeight=0;
    for(size_t at=8;n-at>=12;) {
        uint32_t length=read32(p+at,NO);
        if(length>n-at-12)return NO;
        const unsigned char *name=p+at+4,*payload=p+at+8;
        if (!memcmp(name,"acTL",4)) {
            if (m->animatedPNG || length != 8 || !read32(payload, NO)) return NO;
            m->animatedPNG = YES;
            m->apngLoopCount = read32(payload + 4, NO);
        }
        if(!memcmp(name,"iCCP",4)) {
            if(m->icc || !(m->icc=readPNGICC(payload,length)))return NO;
        }
        if(!memcmp(name,"tRNS",4)&&length)m->hasAlpha=YES;
        if(!memcmp(name,"pHYs",4)&&length==9&&payload[8]==1) {
            dpiWidth=read32(payload,NO)*0.0254;
            dpiHeight=read32(payload+4,NO)*0.0254;
        }
        if(!memcmp(name,"eXIf",4))readExif(payload,length,m);
        if(!memcmp(name,"iTXt",4)&&!m->xmp)m->xmp=readPNGXMP(payload,length);
        if(!memcmp(name,"gAMA",4)&&length==4)m->pngGamma=read32(payload,NO);
        if(!memcmp(name,"sRGB",4)&&length==1&&payload[0]<=3) { m->srgb=YES;m->pngSRGB=payload[0]; }
        if(!memcmp(name,"IEND",4)) {
            if(dpiWidth>0)m->dpiWidth=dpiWidth;
            if(dpiHeight>0)m->dpiHeight=dpiHeight;
            return length==0;
        }
        at+=length+12;
    }
    return NO;
}

static BOOL jpegMetadata(const unsigned char *p,size_t n,SourceMetadata *m) {
    m->type=(CFStringRef)@"public.jpeg";
    double dpiWidth=0,dpiHeight=0;
    const unsigned char *iccParts[256]={0};
    uint16_t iccSizes[256]={0};
    unsigned iccCount=0;
    size_t iccLength=0;
    for(size_t at=2;at<n;) {
        if(p[at++]!=255)return NO;
        while(at<n&&p[at]==255)++at;
        if(at>=n)return NO;
        unsigned marker=p[at++];
        if(marker==217)return NO;
        if(marker==216||(marker>=208&&marker<=215))continue;
        if(n-at<2)return NO;
        size_t length=read16(p+at,NO);
        if(length<2||length>n-at)return NO;
        const unsigned char *payload=p+at+2;
        if(marker==226&&length>=6&&!memcmp(payload,"MPF\0",4))return NO;
        if(marker==226&&length>=2+sizeof(jpegICCPrefix)&&!memcmp(payload,jpegICCPrefix,sizeof(jpegICCPrefix))) {
            if(length<=4+sizeof(jpegICCPrefix))return NO;
            unsigned part=payload[sizeof(jpegICCPrefix)],total=payload[sizeof(jpegICCPrefix)+1];
            size_t bytes=length-4-sizeof(jpegICCPrefix);
            if(!part || part>total || iccParts[part] || (iccCount && iccCount!=total) ||
               bytes>maxICCBytes-iccLength)return NO;
            iccCount=total;iccParts[part]=payload+sizeof(jpegICCPrefix)+2;
            iccSizes[part]=(uint16_t)bytes;iccLength+=bytes;
        }
        if(marker==224&&length>=16&&!memcmp(payload,"JFIF\0",5)&&
           (payload[7]==1||payload[7]==2)) {
            double scale=payload[7]==1?1:2.54;
            dpiWidth=scale*read16(payload+8,NO);
            dpiHeight=scale*read16(payload+10,NO);
        }
        if(marker==225&&length>=8&&!memcmp(payload,"Exif\0\0",6))readExif(payload+6,length-8,m);
        if(marker==225&&!m->xmp&&length>2+sizeof(jpegXMPPrefix)&&!memcmp(payload,jpegXMPPrefix,sizeof(jpegXMPPrefix)))
            m->xmp=[NSData dataWithBytes:payload+sizeof(jpegXMPPrefix) length:length-2-sizeof(jpegXMPPrefix)];
        if((marker==192||marker==193||marker==194)&&length>=8) {
            m->depth=payload[0];m->gray=payload[5]==1;
            m->width=read16(payload+3,NO);m->height=read16(payload+1,NO);
        }
        at+=length;
        if(marker==218) {
            if(iccCount) {
                NSMutableData *icc=[NSMutableData dataWithCapacity:iccLength];
                for(unsigned i=1;i<=iccCount;++i) {
                    if(!iccParts[i])return NO;
                    [icc appendBytes:iccParts[i] length:iccSizes[i]];
                }
                m->icc=icc;
            }
            if(!m->dpiWidth)m->dpiWidth=dpiWidth;
            if(!m->dpiHeight)m->dpiHeight=dpiHeight;
            for(;n-at>=2;++at)
                if(p[at]==255&&p[at+1]==217)return YES;
            return NO;
        }
    }
    return NO;
}

static BOOL tiffICC(const unsigned char *bytes,size_t length,SourceMetadata *metadata) {
    BOOL little=bytes[0]=='I';
    uint32_t first=read32(bytes+4,little);
    if(first<8 || first>length || length-first<6)return NO;
    unsigned count=read16(bytes+first,little);
    if(count>(length-first-6)/12)return NO;
    const unsigned char *field=bytes+first+2;
    for(unsigned i=0;i<count;++i,field+=12) {
        switch(read16(field,little)) {
        case 262:
            if(read16(field+2,little)==3 && read32(field+4,little)==1)
                metadata->gray=read16(field+8,little)<2;
            break;
        case 338:metadata->hasAlpha=YES;break;
        case 34675: {
            uint32_t size=read32(field+4,little),offset=read32(field+8,little);
            if(metadata->icc || read16(field+2,little)!=7 || size<128 || size>maxICCBytes ||
               offset>length || size>length-offset)return NO;
            metadata->icc=[NSData dataWithBytes:bytes+offset length:size];
            break;
        }
        }
    }
    ExifData fields={bytes,length,little};
    metadata->width=exifUnsigned(fields,first,256);
    metadata->height=exifUnsigned(fields,first,257);
    readExif(bytes,length,metadata);
    metadata->type=(CFStringRef)@"public.tiff";
    metadata->depth=8;
    return YES;
}

static BOOL readMetadata(NSData *data,SourceMetadata *metadata) {
    const unsigned char *p=data.bytes;size_t n=data.length;
    if(n>=26 && !memcmp(p,"8BPS",4)) {
        unsigned channels=read16(p+12,NO), bits=read16(p+22,NO);
        if(read16(p+4,NO)!=1 || read16(p+24,NO)!=3 || channels<3 || channels>16 ||
           (bits!=8 && bits!=16)) return NO;
        metadata->type=(CFStringRef)@"com.adobe.photoshop-image";
        metadata->height=read32(p+14,NO); metadata->width=read32(p+18,NO);
        metadata->depth=bits; metadata->hasAlpha=channels>=4;
        return YES;
    }
    if(n>=8&&!memcmp(p,"\211PNG\r\n\032\n",8))return pngMetadata(p,n,metadata);
    if(n>=4&&p[0]==255&&p[1]==216)return jpegMetadata(p,n,metadata);
    if(n>=8&&(!memcmp(p,"II\052\000",4)||!memcmp(p,"MM\000\052",4)))return tiffICC(p,n,metadata);
    return NO;
}

static BOOL gifSubblocks(const unsigned char *p,size_t n,size_t *at) {
    while(*at<n) {
        size_t size=p[(*at)++];
        if(!size)return YES;
        if(size>n-*at)return NO;
        *at+=size;
    }
    return NO;
}
static BOOL gifMetadata(NSData *data,SourceMetadata *m,NSMutableArray *delays) {
    const unsigned char *p=data.bytes;size_t n=data.length;
    if(n<13 || (memcmp(p,"GIF87a",6) && memcmp(p,"GIF89a",6)))return NO;
    m->type=(CFStringRef)@"com.compuserve.gif";m->gifWidth=read16(p+6,YES);m->gifHeight=read16(p+8,YES);
    if(!m->gifWidth || !m->gifHeight)return NO;
    m->gifLoopCount=-1;m->gifGlobalMap=(p[10]&128)!=0;
    size_t at=13,colors=(size_t)2<<(p[10]&7);
    if(m->gifGlobalMap) {
        if(3*colors>n-at || p[11]>=colors)return NO;
        at+=3*colors;
    }
    double delay=0;
    while(at<n) {
        unsigned kind=p[at++];
        if(kind==0x3b)return delays.count>0;
        if(kind==0x21) {
            if(at==n)return NO;
            unsigned label=p[at++];
            if(label==0xf9) {
                if(n-at<6 || p[at]!=4 || p[at+5])return NO;
                delay=read16(p+at+2,YES)/100.;if(p[at+1]&1)m->hasAlpha=YES;
                at+=6;
            } else if(label==0xff) {
                if(at==n)return NO;
                size_t size=p[at++];if(size>n-at)return NO;
                BOOL loop=size==11 && (!memcmp(p+at,"NETSCAPE2.0",11) || !memcmp(p+at,"ANIMEXTS1.0",11));
                at+=size;
                if(loop && n-at>=4 && p[at]==3 && p[at+1]==1)m->gifLoopCount=read16(p+at+2,YES);
                if(!gifSubblocks(p,n,&at))return NO;
            } else if(!gifSubblocks(p,n,&at))return NO;
        } else if(kind==0x2c) {
            if(n-at<9)return NO;
            size_t x=read16(p+at,YES),y=read16(p+at+2,YES),width=read16(p+at+4,YES),height=read16(p+at+6,YES);
            if(!width || !height || x+width>m->gifWidth || y+height>m->gifHeight)return NO;
            unsigned flags=p[at+8];at+=9;
            if(flags&128) { size_t length=3*((size_t)2<<(flags&7));if(length>n-at)return NO;at+=length; }
            if(at==n)return NO;
            ++at;
            if(!gifSubblocks(p,n,&at))return NO;
            [delays addObject:@(delay)];delay=0;
        } else return NO;
    }
    return NO;
}

@interface MineCGImageSource : NSObject {
@public
    CGImageRef image;
    CGColorSpaceRef profile;
    NSData *encoded;
    const uint32_t *pixels;
    SourceMetadata metadata;
    size_t byteCount;
    unsigned subsample;
    CGImageMetadataRef imageMetadata;
    BOOL metadataLoaded,ownsPixels,cacheImage,decodeFailed;
    NSData *gifData;
    NSArray *gifDelays;
    MineGIFDecoder *gifDecoder;
    size_t gifNext,gifCached;
}
@end
@implementation MineCGImageSource
- (void)dealloc {
    if(ownsPixels)free((void *)pixels);
    mineGIFClose(gifDecoder);[gifData release];[gifDelays release];
    [encoded release];CGImageRelease(image);CGColorSpaceRelease(profile);
    [metadata.exifDate release];[metadata.exifComment release];[metadata.xmp release];[metadata.icc release];
    [metadata.tiffDescription release]; [metadata.tiffDate release]; [metadata.gps release];
    if(imageMetadata)CFRelease(imageMetadata);
    [super dealloc];
}
@end

@interface MineIncrementalImageSource : NSObject {
    NSDictionary *_options;
    NSData *_data;
    MineCGImageSource *_decoder;
    BOOL _final, _attempted;
}
- (instancetype)initWithOptions:(NSDictionary *)options;
- (void)updateData:(NSData *)data final:(BOOL)final;
- (MineCGImageSource *)decoder;
- (CGImageSourceStatus)status;
@end

@implementation MineIncrementalImageSource
- (instancetype)initWithOptions:(NSDictionary *)options {
    if ((self = [super init])) _options = [options copy];
    return self;
}
- (void)dealloc {
    [_options release];
    [_data release];
    [_decoder release];
    [super dealloc];
}
- (void)updateData:(NSData *)data final:(BOOL)final {
    @synchronized (self) {
        if (_final) return;
        NSData *snapshot = [data copy];
        [_data release];
        _data = snapshot;
        [_decoder release];
        _decoder = nil;
        _attempted = NO;
        _final = final;
    }
}
// The caller holds the source lock. As in HSM, only PNG and JPEG are
// offered to a decoder before the stream has delivered its final data.
- (void)prepareDecoder {
    if (!_data || _attempted) return;
    _attempted = YES;
    const unsigned char *bytes = _data.bytes;
    BOOL png = _data.length >= 8 && !memcmp(bytes, "\x89PNG\r\n\x1a\n", 8);
    BOOL jpeg = _data.length >= 2 && bytes[0] == 0xff && bytes[1] == 0xd8;
    if (_final || png || jpeg)
        _decoder = (MineCGImageSource *)CGImageSourceCreateWithData((CFDataRef)_data, (CFDictionaryRef)_options);
}
- (MineCGImageSource *)decoder {
    @synchronized (self) {
        [self prepareDecoder];
        return [[_decoder retain] autorelease];
    }
}
- (CGImageSourceStatus)status {
    @synchronized (self) {
        [self prepareDecoder];
        if (_final) return _decoder ? CGImageSourceGetStatus((CGImageSourceRef)_decoder) : kCGImageStatusUnknownType;
        return _decoder ? kCGImageStatusIncomplete : kCGImageStatusReadingHeader;
    }
}
@end

static MineCGImageSource *imageSource(CGImageSourceRef source) {
    if ([(id)source isKindOfClass:MineIncrementalImageSource.class])
        return [(MineIncrementalImageSource *)source decoder];
    return [(id)source isKindOfClass:MineCGImageSource.class]?(MineCGImageSource *)source:nil;
}

CGImageSourceRef CGImageSourceCreateIncremental(CFDictionaryRef options) {
    if (!sourceOptions(options)) return NULL;
    return (CGImageSourceRef)[[MineIncrementalImageSource alloc] initWithOptions:(NSDictionary *)options];
}

void CGImageSourceUpdateData(CGImageSourceRef ref, CFDataRef data, bool final) {
    if ([(id)ref isKindOfClass:MineIncrementalImageSource.class] && [(id)data isKindOfClass:NSData.class])
        [(MineIncrementalImageSource *)ref updateData:(NSData *)data final:final];
}

CFArrayRef CGImageSourceCopyTypeIdentifiers(void) {
    return (CFArrayRef)[@[@"public.png",@"public.jpeg",@"public.tiff",@"com.compuserve.gif",@"com.adobe.photoshop-image"] copy];
}

static void releaseProfilePixels(void *context,const void *bytes,size_t length) { free((void *)bytes); }
static CGImageRef imageWithProfile(uint32_t *pixels,size_t width,size_t height,CGColorSpaceRef profile) {
    if(!profile)return mine_cgimage_from_bitmap(pixels,width,height);
    if(CGColorSpaceGetModel(profile)==kCGColorSpaceModelRGB) {
        CGImageRef bitmap=mine_cgimage_from_bitmap(pixels,width,height);
        CGImageRef result=CGImageCreateCopyWithColorSpace(bitmap,profile);
        CGImageRelease(bitmap);return result;
    }
    for(size_t i=0;i<width*height;++i) {
        uint32_t value=pixels[i];
        unsigned char *gray=(unsigned char *)pixels+2*i;
        gray[0]=value;gray[1]=value>>24;
    }
    CGDataProviderRef provider=CGDataProviderCreateWithData(NULL,pixels,width*height*2,releaseProfilePixels);
    if(!provider){free(pixels);return NULL;}
    CGImageRef result=CGImageCreate(width,height,8,16,width*2,profile,kCGImageAlphaPremultipliedLast,
                                    provider,NULL,false,kCGRenderingIntentDefault);
    CGDataProviderRelease(provider);return result;
}

static BOOL decodeStillImage(MineCGImageSource *source) {
    if (source->image) return YES;
    NSData *data=source->encoded;
    int width=0,height=0;
    uint32_t *pixels=mineDecodeBitmap(data.bytes,data.length,&width,&height);
    if(!pixels)return NO;
    /* A source retains the BGRA decoder output for transforms. A gray ICC
     * image uses an independent gray/alpha buffer for its data provider. */
    uint32_t *samples=pixels;
    if(source->profile && source->metadata.gray) {
        size_t size=(size_t)width*height*sizeof(*samples);
        samples=malloc(size);
        if(!samples){free(pixels);return NO;}
        memcpy(samples,pixels,size);
    }
    CGImageRef image=imageWithProfile(samples,(size_t)width,(size_t)height,source->profile);
    if(!image){if(samples!=pixels)free(pixels);return NO;}
    mine_cgimage_set_type(image, source->metadata.type);
    source->image=image;
    source->pixels=pixels;
    source->ownsPixels=samples!=pixels;
    return YES;
}

static BOOL cacheDecodedImage(CFDictionaryRef options,BOOL fallback) {
    NSNumber *option=[(NSDictionary *)options objectForKey:(id)kCGImageSourceShouldCache];
    return option ? option.boolValue : fallback;
}

CGImageSourceRef CGImageSourceCreateWithData(CFDataRef bytes,CFDictionaryRef options) {
    if(!sourceOptions(options)||![(id)bytes isKindOfClass:NSData.class])return NULL;
    NSData *data=[[(NSData *)bytes copy] autorelease];
    BOOL cache=cacheDecodedImage(options,YES);
    SourceMetadata metadata={0};
    if(data.length>=6 && (!memcmp(data.bytes,"GIF87a",6) || !memcmp(data.bytes,"GIF89a",6))) {
        NSMutableArray *delays=[NSMutableArray array];
        if(!gifMetadata(data,&metadata,delays))return NULL;
        MineCGImageSource *source=[MineCGImageSource new];
        source->gifData=[data retain];source->gifDelays=[delays copy];source->metadata=metadata;
        source->cacheImage=cache;
        source->gifCached=SIZE_MAX;source->byteCount=data.length;
        int width=0,height=0;source->gifDecoder=mineGIFCreate(source->gifData.bytes,source->gifData.length,&width,&height);
        if(!source->gifDecoder) { [source release];return NULL; }
        return(CGImageSourceRef)source;
    }
    if(!readMetadata(data,&metadata) || !metadata.width || !metadata.height ||
       metadata.width>16384 || metadata.height>16384 ||
       (uint64_t)metadata.width*metadata.height>32*1024*1024)return NULL;
    MineCGImageSource *source=[MineCGImageSource new];
    source->metadata=metadata;
    [metadata.exifDate retain];[metadata.exifComment retain];[metadata.xmp retain];[metadata.icc retain];
    [metadata.tiffDescription retain]; [metadata.tiffDate retain]; [metadata.gps retain];
    source->encoded=[data retain];
    source->cacheImage=cache;
    source->profile=metadata.icc?CGColorSpaceCreateWithICCData((CFDataRef)metadata.icc):NULL;
    source->byteCount=data.length;
    source->subsample=subsampleFactor([(NSDictionary *)options objectForKey:(id)kCGImageSourceSubsampleFactor]);
    if((metadata.icc && CGColorSpaceGetNumberOfComponents(source->profile)!=(metadata.gray?1:3)) ||
       (cache && !decodeStillImage(source))) { [source release];return NULL; }
    return (CGImageSourceRef)source;
}

CGImageSourceRef CGImageSourceCreateWithDataProvider(CGDataProviderRef provider,CFDictionaryRef options) {
    if(!provider||!sourceOptions(options))return NULL;
    CFDataRef data=CGDataProviderCopyData(provider);
    if(!data)return NULL;
    CGImageSourceRef source=CGImageSourceCreateWithData(data,options);
    CFRelease(data);
    return source;
}

CGImageSourceRef CGImageSourceCreateWithURL(CFURLRef ref,CFDictionaryRef options) {
    NSURL *url=(NSURL *)ref;
    if(![url isKindOfClass:NSURL.class]||!url.isFileURL||!sourceOptions(options))return NULL;
    NSString *host=url.host;
    if(host.length&&![host.lowercaseString isEqual:@"localhost"])return NULL;
    NSData *data=[NSData dataWithContentsOfURL:url];
    return CGImageSourceCreateWithData((CFDataRef)data,options);
}

CFStringRef CGImageSourceGetType(CGImageSourceRef ref) {
    MineCGImageSource *source=imageSource(ref);
    return source?source->metadata.type:NULL;
}

static size_t imageCount(MineCGImageSource *source) {
    return source?(source->gifData?source->gifDelays.count:1):0;
}

size_t CGImageSourceGetCount(CGImageSourceRef ref) {
    return imageCount(imageSource(ref));
}

CGImageSourceStatus CGImageSourceGetStatus(CGImageSourceRef ref) {
    if ([(id)ref isKindOfClass:MineIncrementalImageSource.class])
        return [(MineIncrementalImageSource *)ref status];
    MineCGImageSource *source=imageSource(ref);
    if(!source)return kCGImageStatusInvalidData;
    @synchronized(source) { return source->decodeFailed?kCGImageStatusInvalidData:kCGImageStatusComplete; }
}

static NSDictionary *gifProperties(MineCGImageSource *source,size_t index) {
    NSMutableDictionary *properties=[NSMutableDictionary dictionary];
    properties[(id)kCGImagePropertyGIFHasGlobalColorMap]=@(source->metadata.gifGlobalMap);
    if(source->metadata.gifLoopCount>=0)properties[(id)kCGImagePropertyGIFLoopCount]=@(source->metadata.gifLoopCount);
    if(index<source->gifDelays.count) {
        double delay=[source->gifDelays[index]doubleValue];
        properties[(id)kCGImagePropertyGIFUnclampedDelayTime]=@(delay);
        properties[(id)kCGImagePropertyGIFDelayTime]=@(delay<.1?.1:delay);
    }
    return [[properties copy]autorelease];
}

CFDictionaryRef CGImageSourceCopyProperties(CGImageSourceRef ref,CFDictionaryRef options) {
    MineCGImageSource *source=imageSource(ref);
    if(!source||!sourceOptions(options))return NULL;
    NSMutableDictionary *properties=[NSMutableDictionary dictionaryWithDictionary:@{(id)kCGImagePropertyFileSize:@(source->byteCount)}];
    if(source->gifData) {
        properties[(id)kCGImagePropertyGIFDictionary]=gifProperties(source,SIZE_MAX);
        properties[(id)kCGImagePropertyPixelWidth]=@(source->metadata.gifWidth);
        properties[(id)kCGImagePropertyPixelHeight]=@(source->metadata.gifHeight);
    }
    return(CFDictionaryRef)[properties copy];
}

CFDictionaryRef CGImageSourceCopyPropertiesAtIndex(CGImageSourceRef ref,size_t index,CFDictionaryRef options) {
    MineCGImageSource *source=imageSource(ref);
    if(!source||index>=imageCount(source)||!sourceOptions(options))return NULL;
    SourceMetadata m=source->metadata;
    NSMutableDictionary *properties=[NSMutableDictionary dictionaryWithDictionary:@{
        (id)kCGImagePropertyPixelWidth:@(source->gifData?m.gifWidth:m.width),
        (id)kCGImagePropertyPixelHeight:@(source->gifData?m.gifHeight:m.height),
        (id)kCGImagePropertyHasAlpha:@(m.hasAlpha)
    }];
    if(source->gifData)properties[(id)kCGImagePropertyGIFDictionary]=gifProperties(source,index);
    if(m.depth)properties[(id)kCGImagePropertyDepth]=@(m.depth);
    properties[(id)kCGImagePropertyColorModel]=m.gray?@"Gray":@"RGB";
    if(m.icc) {
        NSString *description=[(id)CGColorSpaceCopyICCProfileDescription(source->profile) autorelease];
        if(description)properties[(id)kCGImagePropertyProfileName]=description;
    } else if(m.srgb||m.exifColorSpace==1)properties[(id)kCGImagePropertyProfileName]=@"sRGB IEC61966-2.1";
    if([(id)m.type isEqual:@"public.png"]) {
        NSMutableDictionary *png=[NSMutableDictionary dictionary];
        if(m.pngGamma)png[@"Gamma"]=@(m.pngGamma);
        if(m.srgb)png[@"sRGBIntent"]=@(m.pngSRGB);
        if(m.animatedPNG)png[(id)kCGImagePropertyAPNGLoopCount]=@(m.apngLoopCount);
        if(png.count)properties[(id)kCGImagePropertyPNGDictionary]=[[png copy] autorelease];
    }
    if(m.gps) properties[(id)kCGImagePropertyGPSDictionary]=m.gps;
    if(m.orientation || m.tiffDescription || m.tiffDate) {
        NSMutableDictionary *tiff=[NSMutableDictionary dictionary];
        if(m.orientation) {
            properties[(id)kCGImagePropertyOrientation]=@(m.orientation);
            tiff[@"Orientation"]=@(m.orientation);
        }
        if(m.tiffDescription)tiff[(id)kCGImagePropertyTIFFImageDescription]=m.tiffDescription;
        if(m.tiffDate)tiff[(id)kCGImagePropertyTIFFDateTime]=m.tiffDate;
        properties[(id)kCGImagePropertyTIFFDictionary]=[[tiff copy] autorelease];
    }
    if(m.dpiWidth>0)properties[(id)kCGImagePropertyDPIWidth]=@(m.dpiWidth);
    if(m.dpiHeight>0)properties[(id)kCGImagePropertyDPIHeight]=@(m.dpiHeight);
    if(m.exifWidth||m.exifHeight||m.exifColorSpace||m.exifDate||m.exifComment) {
        NSMutableDictionary *exif=[NSMutableDictionary dictionaryWithCapacity:5];
        if(m.exifWidth)exif[@"PixelXDimension"]=@(m.exifWidth);
        if(m.exifHeight)exif[@"PixelYDimension"]=@(m.exifHeight);
        if(m.exifColorSpace)exif[@"ColorSpace"]=@(m.exifColorSpace);
        if(m.exifDate)exif[(id)kCGImagePropertyExifDateTimeOriginal]=m.exifDate;
        if(m.exifComment)exif[(id)kCGImagePropertyExifUserComment]=m.exifComment;
        properties[(id)kCGImagePropertyExifDictionary]=[[exif copy] autorelease];
    }
    return (CFDictionaryRef)[properties copy];
}

static void addPropertyTag(CGMutableImageMetadataRef metadata,CFStringRef path,id value) {
    if(!value)return;
    CGImageMetadataTagRef existing=CGImageMetadataCopyTagWithPath(metadata,NULL,path);
    if(existing)CFRelease(existing);
    else CGImageMetadataSetValueWithPath(metadata,NULL,path,(CFTypeRef)value);
}

CGImageMetadataRef CGImageSourceCopyMetadataAtIndex(CGImageSourceRef ref,size_t index,CFDictionaryRef options) {
    MineCGImageSource *source=imageSource(ref);
    if(!source||index>=imageCount(source)||!sourceOptions(options)||source->gifData)return NULL;
    @synchronized(source) {
        if(!source->metadataLoaded) {
            SourceMetadata m=source->metadata;
            CGImageMetadataRef xmp=m.xmp?CGImageMetadataCreateFromXMPData((CFDataRef)m.xmp):NULL;
            BOOL hasExif=m.orientation||m.exifWidth||m.exifHeight||m.exifColorSpace||m.exifDate||m.exifComment||m.tiffDescription;
            if(hasExif) {
                CGMutableImageMetadataRef metadata=xmp?CGImageMetadataCreateMutableCopy(xmp):CGImageMetadataCreateMutable();
                if(xmp)CFRelease(xmp);
                if(m.orientation)addPropertyTag(metadata,CFSTR("tiff:Orientation"),@(m.orientation));
                addPropertyTag(metadata,CFSTR("tiff:ImageDescription"),m.tiffDescription);
                if(m.exifWidth)addPropertyTag(metadata,CFSTR("exif:PixelXDimension"),@(m.exifWidth));
                if(m.exifHeight)addPropertyTag(metadata,CFSTR("exif:PixelYDimension"),@(m.exifHeight));
                if(m.exifColorSpace)addPropertyTag(metadata,CFSTR("exif:ColorSpace"),@(m.exifColorSpace));
                addPropertyTag(metadata,CFSTR("exif:DateTimeOriginal"),m.exifDate);
                addPropertyTag(metadata,CFSTR("exif:UserComment"),m.exifComment);
                xmp=mineImageMetadataMakeImmutable(metadata);
            }
            source->imageMetadata=xmp;
            source->metadataLoaded=YES;
        }
        return source->imageMetadata?(CGImageMetadataRef)CFRetain(source->imageMetadata):NULL;
    }
}

/* Caller holds the source lock while accessing the single-frame cache. Each
 * returned CGImage owns a separate snapshot and can outlive this source. */
static CGImageRef sourceImageAtIndex(MineCGImageSource *source,size_t index) {
    if(index>=CGImageSourceGetCount((CGImageSourceRef)source))return NULL;
    if(source->decodeFailed)return NULL;
    if(!source->gifData) {
        if(!decodeStillImage(source))source->decodeFailed=YES;
        return source->image;
    }
    if(source->image && source->gifCached==index)return source->image;
    if(index<source->gifNext) {
        mineGIFClose(source->gifDecoder);int width=0,height=0;
        source->gifDecoder=mineGIFCreate(source->gifData.bytes,source->gifData.length,&width,&height);
        source->gifNext=0;
    }
    uint32_t *pixels=NULL;
    while(source->gifNext<=index) {
        if(mineGIFNext(source->gifDecoder,source->gifNext==index?&pixels:NULL)!=1) {
            source->decodeFailed=YES;return NULL;
        }
        ++source->gifNext;
    }
    CGImageRef image=mine_cgimage_from_bitmap(pixels,source->metadata.gifWidth,source->metadata.gifHeight);
    if(!image) { source->decodeFailed=YES;return NULL; }
    mine_cgimage_set_type(image, source->metadata.type);
    CGImageRelease(source->image);source->image=image;source->pixels=pixels;source->gifCached=index;
    return image;
}
static void discardDecodedImage(MineCGImageSource *source) {
    if(source->ownsPixels)free((void *)source->pixels);
    CGImageRelease(source->image);
    source->image=NULL;
    source->pixels=NULL;
    source->ownsPixels=NO;
    source->gifCached=SIZE_MAX;
}
static uint32_t orientedPixel(const uint32_t *source,size_t w,size_t h,size_t x,size_t y,unsigned orientation) {
    size_t column=x,row=y;
    switch(orientation) {
        case 2: column=w-1-x;break;
        case 3: column=w-1-x;row=h-1-y;break;
        case 4: row=h-1-y;break;
        case 5: column=y;row=x;break;
        case 6: column=y;row=h-1-x;break;
        case 7: column=w-1-y;row=h-1-x;break;
        case 8: column=w-1-y;row=x;break;
    }
    return source[row*w+column];
}

static double samplePosition(size_t target,size_t sourceLength,size_t targetLength) {
    double p=(target+0.5)*sourceLength/targetLength-0.5;
    return p<0?0:p>sourceLength-1?sourceLength-1:p;
}

static CGImageRef resizedImage(CGImageRef image,const uint32_t *source,size_t maximum,unsigned orientation,BOOL preserveProfile) {
    size_t w=CGImageGetWidth(image),h=CGImageGetHeight(image);
    size_t orientedW=orientation>=5?h:w,orientedH=orientation>=5?w:h;
    size_t width=orientedW,height=orientedH,largest=width>height?width:height;
    if(maximum&&largest>maximum) {
        width=(width*maximum+largest/2)/largest;
        height=(height*maximum+largest/2)/largest;
        if(!width)width=1;
        if(!height)height=1;
    }
    if(orientation<=1&&width==w&&height==h)return CGImageRetain(image);
    uint32_t *pixels=malloc(width*height*sizeof(*pixels));
    if(!pixels)return NULL;
    for(size_t y=0;y<height;++y) {
        double sy=samplePosition(y,orientedH,height);
        size_t y0=(size_t)sy,y1=y0+1<orientedH?y0+1:y0;
        double dy=sy-y0;
        for(size_t x=0;x<width;++x) {
            double sx=samplePosition(x,orientedW,width);
            size_t x0=(size_t)sx,x1=x0+1<orientedW?x0+1:x0;
            double dx=sx-x0;
            uint32_t a=orientedPixel(source,w,h,x0,y0,orientation);
            uint32_t b=orientedPixel(source,w,h,x1,y0,orientation);
            uint32_t c=orientedPixel(source,w,h,x0,y1,orientation);
            uint32_t d=orientedPixel(source,w,h,x1,y1,orientation);
            uint32_t out=0;
            // Interpolate premultiplied channels so transparent edges stay correct.
            for(unsigned shift=0;shift<32;shift+=8) {
                double top=((a>>shift)&255)*(1-dx)+((b>>shift)&255)*dx;
                double bottom=((c>>shift)&255)*(1-dx)+((d>>shift)&255)*dx;
                out|=(uint32_t)(top*(1-dy)+bottom*dy+0.5)<<shift;
            }
            pixels[y*width+x]=out;
        }
    }
    return preserveProfile ? imageWithProfile(pixels,width,height,CGImageGetColorSpace(image))
                                : mine_cgimage_from_bitmap(pixels,width,height);
}

static CGImageRef makeThumbnail(MineCGImageSource *source,size_t maximum,unsigned orientation) {
    return resizedImage(source->image, source->pixels, maximum, orientation, source->metadata.icc != nil);
}

static CGImageRef resizeDestination(CGImageRef image, size_t maximum) {
    if (!maximum || (CGImageGetWidth(image) <= maximum && CGImageGetHeight(image) <= maximum)) return CGImageRetain(image);
    size_t size = 0;
    unsigned char *bytes = mine_cgimage_copy_rgba8(image, &size);
    if (!bytes) return NULL;
    uint32_t *pixels = (uint32_t *)bytes;
    for (size_t index = 0; index < size / 4; ++index) {
        const unsigned char *rgba = bytes + index * 4;
        uint32_t a = rgba[3], r = (rgba[0] * a + 127) / 255, g = (rgba[1] * a + 127) / 255, b = (rgba[2] * a + 127) / 255;
        pixels[index] = (a << 24) | (r << 16) | (g << 8) | b;
    }
    CGImageRef result = resizedImage(image, pixels, maximum, 1, NO);
    free(bytes);
    return result;
}

CGImageRef CGImageSourceCreateImageAtIndex(CGImageSourceRef ref,size_t index,CFDictionaryRef options) {
    MineCGImageSource *source=imageSource(ref);
    if(!source || !sourceOptions(options))return NULL;
    unsigned factor=subsampleFactor([(NSDictionary *)options objectForKey:(id)kCGImageSourceSubsampleFactor]);
    if(!factor)factor=source->subsample;
    @synchronized(source) {
        CGImageRef image=sourceImageAtIndex(source,index);
        if(!image)return NULL;
        CGImageRef result;
        if(!factor||source->gifData)result=CGImageRetain(image);
        else {
            size_t w=CGImageGetWidth(image),h=CGImageGetHeight(image),largest=w>h?w:h;
            result=makeThumbnail(source,(largest+factor-1)/factor,1);
        }
        if(!cacheDecodedImage(options,source->cacheImage))discardDecodedImage(source);
        return result;
    }
}

CGImageRef CGImageSourceCreateThumbnailAtIndex(CGImageSourceRef ref,size_t index,CFDictionaryRef options) {
    MineCGImageSource *source=imageSource(ref);
    if(!source||index>=imageCount(source)||![(id)options isKindOfClass:NSDictionary.class])return NULL;
    NSDictionary *values=(NSDictionary *)options;
    BOOL create=NO,transform=NO;
    size_t maximum=0;
    unsigned factor=source->subsample;
    for(id key in values) {
        NSNumber *value=values[key];
        if(![value isKindOfClass:NSNumber.class])return NULL;
        if([key isEqual:(id)kCGImageSourceCreateThumbnailFromImageAlways])create=value.boolValue;
        else if([key isEqual:(id)kCGImageSourceCreateThumbnailWithTransform])transform=value.boolValue;
        else if([key isEqual:(id)kCGImageSourceShouldAllowFloat] || [key isEqual:(id)kCGImageSourceShouldCache])continue;
        else if([key isEqual:(id)kCGImageSourceSubsampleFactor]) {
            factor=subsampleFactor(value);
            if(!factor)return NULL;
        }
        else if([key isEqual:(id)kCGImageSourceThumbnailMaxPixelSize]) {
            double limit=value.doubleValue;
            if(!isfinite(limit)||limit<1)return NULL;
            // Decoder dimensions are bounded below 16384, so larger caps need no conversion.
            maximum=limit>=16384?16384:(size_t)limit;
        } else return NULL;
    }
    if(!create)return NULL;
    @synchronized(source) {
        if(!sourceImageAtIndex(source,index))return NULL;
        if(factor&&!source->gifData) {
            size_t w=CGImageGetWidth(source->image),h=CGImageGetHeight(source->image),largest=w>h?w:h;
            size_t scaled=(largest+factor-1)/factor;
            if(!maximum||maximum>scaled)maximum=scaled;
        }
        CGImageRef result=makeThumbnail(source,maximum,transform?source->metadata.orientation:1);
        if(!cacheDecodedImage(options,source->cacheImage))discardDecodedImage(source);
        return result;
    }
}
static void append32(NSMutableData *data,uint32_t value) {
    unsigned char p[4]={value>>24,value>>16,value>>8,value};[data appendBytes:p length:4];
}
static void chunk(NSMutableData *data,const char type[4],const unsigned char *bytes,uint32_t length) {
    append32(data,length);[data appendBytes:type length:4];if(length)[data appendBytes:bytes length:length];
    uLong checksum=crc32(0,(const Bytef *)type,4);if(length)checksum=crc32(checksum,bytes,length);append32(data,(uint32_t)checksum);
}

static void put16(unsigned char *p,uint16_t value) { p[0]=value>>8;p[1]=value; }
static void put32(unsigned char *p,uint32_t value) { p[0]=value>>24;p[1]=value>>16;p[2]=value>>8;p[3]=value; }
static void ifdEntry(unsigned char *p,uint16_t tag,uint16_t type,uint32_t value) {
    put16(p,tag);put16(p+2,type);put32(p+4,1);put32(p+8,type==3?value<<16:value);
}
static void ifdText(unsigned char *p,unsigned char *tiff,size_t *offset,uint16_t tag,uint16_t type,NSData *data) {
    put16(p,tag);put16(p+2,type);put32(p+4,(uint32_t)data.length);
    if(data.length<=4) memcpy(p+8,data.bytes,data.length);
    else {
        put32(p+8,(uint32_t)*offset);
        memcpy(tiff+*offset,data.bytes,data.length);
        *offset+=(data.length+1)&~(size_t)1;
    }
}
static void rational(unsigned char *p,double value) {
    uint32_t denominator=1000;
    while(value*denominator>UINT32_MAX && denominator>1)denominator/=10;
    put32(p,(uint32_t)llround(value*denominator));put32(p+4,denominator);
}
static NSData *destinationExif(NSDictionary *properties,size_t width,size_t height,BOOL embeddedICC,NSData *thumbnail) {
    NSNumber *orientation=properties[(id)kCGImagePropertyOrientation];
    double dx=[properties[(id)kCGImagePropertyDPIWidth]doubleValue],dy=[properties[(id)kCGImagePropertyDPIHeight]doubleValue];
    NSDictionary *exifProperties=properties[(id)kCGImagePropertyExifDictionary];
    NSString *date=exifProperties[(id)kCGImagePropertyExifDateTimeOriginal];
    NSString *comment=exifProperties[(id)kCGImagePropertyExifUserComment];
    NSString *description=properties[(id)kCGImagePropertyTIFFDictionary][(id)kCGImagePropertyTIFFImageDescription];
    NSData *descriptionASCII=[description dataUsingEncoding:NSASCIIStringEncoding];
    NSMutableData *descriptionField=descriptionASCII?[NSMutableData dataWithData:descriptionASCII]:nil;
    [descriptionField appendBytes:"\0" length:1];
    NSData *dateASCII=[date dataUsingEncoding:NSASCIIStringEncoding];
    NSMutableData *dateField=dateASCII?[NSMutableData dataWithData:dateASCII]:nil;
    [dateField appendBytes:"\0" length:1];
    NSMutableData *commentField=nil;
    if(comment) {
        NSData *ascii=[comment dataUsingEncoding:NSASCIIStringEncoding];
        NSData *characters=ascii?:[comment dataUsingEncoding:NSUTF16BigEndianStringEncoding];
        if(characters) {
            commentField=[NSMutableData data];
            [commentField appendBytes:ascii?"ASCII\0\0\0":"UNICODE\0" length:8];
            [commentField appendData:characters];
        }
    }
    BOOL dpi=dx>0 || dy>0,exif=exifProperties.count>0;
    if(!orientation && !dpi && !exif && !descriptionField && !thumbnail.length)return nil;
    unsigned count=(orientation?1:0)+(dpi?3:0)+(exif?1:0)+(descriptionField?1:0);
    unsigned exifCount=3+(dateField?1:0)+(commentField?1:0);
    size_t exifTable=2+12*exifCount+4;
    size_t tableEnd=8+2+count*12+4,length=tableEnd+(dpi?16:0)+((descriptionField.length+1)&~(size_t)1);
    if(exif)length+=exifTable+((dateField.length+1)&~(size_t)1)+((commentField.length+1)&~(size_t)1);
    const size_t thumbTable = 2 + 3 * 12 + 4;
    if (thumbnail.length) length += thumbTable + thumbnail.length;
    NSMutableData *data=[NSMutableData dataWithLength:length];unsigned char *p=data.mutableBytes;
    memcpy(p,"MM\0*",4);put32(p+4,8);put16(p+8,count);
    unsigned entry=0;size_t extra=tableEnd;
    if(descriptionField)ifdText(p+10+12*entry++,p,&extra,0x010e,2,descriptionField);
    if(orientation)ifdEntry(p+10+12*entry++,0x0112,3,orientation.unsignedIntValue);
    if(dpi) {
        if(dx<=0)dx=dy;if(dy<=0)dy=dx;
        ifdEntry(p+10+12*entry++,0x011a,5,(uint32_t)extra);rational(p+extra,dx);extra+=8;
        ifdEntry(p+10+12*entry++,0x011b,5,(uint32_t)extra);rational(p+extra,dy);extra+=8;
        ifdEntry(p+10+12*entry++,0x0128,3,2);
    }
    if(exif) {
        ifdEntry(p+10+12*entry,0x8769,4,(uint32_t)extra);put16(p+extra,exifCount);
        unsigned char *field=p+extra+2;
        extra+=exifTable;
        if(dateField) { ifdText(field,p,&extra,0x9003,2,dateField);field+=12; }
        if(commentField) { ifdText(field,p,&extra,0x9286,7,commentField);field+=12; }
        ifdEntry(field,0xa001,3,embeddedICC ? 65535 : 1);
        ifdEntry(field+12,0xa002,4,(uint32_t)width);
        ifdEntry(field+24,0xa003,4,(uint32_t)height);
    }
    if (thumbnail.length) {
        size_t offset = length - thumbTable - thumbnail.length;
        put32(p + 10 + 12 * count, (uint32_t)offset);
        put16(p + offset, 3);
        ifdEntry(p + offset + 2, 0x0103, 3, 6);
        ifdEntry(p + offset + 14, 0x0201, 4, (uint32_t)(offset + thumbTable));
        ifdEntry(p + offset + 26, 0x0202, 4, (uint32_t)thumbnail.length);
        memcpy(p + offset + thumbTable, thumbnail.bytes, thumbnail.length);
    }
    return data;
}
static NSData *destinationICC(CGImageRef image,BOOL allowGray) {
    CGColorSpaceRef space=CGImageGetColorSpace(image);
    CFStringRef name=CGColorSpaceGetName(space);
    /* The normal sRGB path uses the standard PNG marker or JPEG defaults. */
    if ([(id)name isEqual:(id)kCGColorSpaceSRGB] ||
        [(id)name isEqual:(id)kCGColorSpaceGenericRGB]) return nil;
    CGColorSpaceModel model=CGColorSpaceGetModel(space);
    if(model!=kCGColorSpaceModelRGB && !(allowGray && model==kCGColorSpaceModelMonochrome))return nil;
    return [(id)CGColorSpaceCopyICCData(space) autorelease];
}

static NSData *pngICC(NSData *profile) {
    static const char name[]="ICC Profile";
    uLongf size=compressBound(profile.length);
    NSMutableData *chunkData=[NSMutableData dataWithLength:sizeof(name)+1+size];
    unsigned char *bytes=chunkData.mutableBytes;
    if(!bytes)return nil;
    memcpy(bytes,name,sizeof(name));bytes[sizeof(name)]=0;
    if(compress2(bytes+sizeof(name)+1,&size,profile.bytes,profile.length,Z_DEFAULT_COMPRESSION)!=Z_OK)return nil;
    chunkData.length=sizeof(name)+1+size;
    return chunkData;
}

static NSData *encodePNG(CGImageRef image,NSDictionary *properties,NSData *xmp) {
    size_t width=CGImageGetWidth(image),height=CGImageGetHeight(image),bytes=0;
    NSData *profile=destinationICC(image,YES);
    if(profile.length>maxICCBytes)return nil;
    CGColorSpaceRef space=CGImageGetColorSpace(image);
    BOOL gray=profile && CGColorSpaceGetModel(space)==kCGColorSpaceModelMonochrome;
    unsigned char *pixels=profile ? mine_cgimage_copy_rgba8_in_space(image,space,&bytes)
                                  : mine_cgimage_copy_rgba8(image,&bytes);
    if(!pixels)return nil;
    if(!width||!height||width>UINT32_MAX||height>UINT32_MAX||width>SIZE_MAX/4||height>SIZE_MAX/(width*4+1)){free(pixels);return nil;}
    size_t row=width*(gray?2:4)+1,length=row*height;unsigned char *filtered=malloc(length);
    if(!filtered){free(pixels);return nil;}
    for(size_t y=0;y<height;y++) {
        unsigned char *output=filtered+y*row,*input=pixels+y*width*4;
        *output++=0;
        if(!gray)memcpy(output,input,width*4);
        else for(size_t x=0;x<width;x++){output[2*x]=input[4*x];output[2*x+1]=input[4*x+3];}
    }
    free(pixels);
    uLongf capacity=compressBound((uLong)length);unsigned char *compressed=malloc((size_t)capacity);if(!compressed){free(filtered);return nil;}
    int result=compress2(compressed,&capacity,filtered,(uLong)length,6);free(filtered);
    if(result!=Z_OK||capacity>UINT32_MAX){free(compressed);return nil;}
    NSMutableData *data=[NSMutableData data];[data appendBytes:"\211PNG\r\n\032\n" length:8];
    unsigned char header[13]={width>>24,width>>16,width>>8,width,height>>24,height>>16,height>>8,height,8,gray?4:6,0,0,0};
    chunk(data,"IHDR",header,13);
    if(profile) {
        NSData *encodedProfile=pngICC(profile);
        if(!encodedProfile){free(compressed);return nil;}
        chunk(data,"iCCP",encodedProfile.bytes,(uint32_t)encodedProfile.length);
    } else {unsigned char intent=0;chunk(data,"sRGB",&intent,1);}
    double dx=[properties[(id)kCGImagePropertyDPIWidth]doubleValue],dy=[properties[(id)kCGImagePropertyDPIHeight]doubleValue];
    if(dx>0 || dy>0) {
        if(dx<=0)dx=dy;if(dy<=0)dy=dx;
        unsigned char resolution[9];put32(resolution,(uint32_t)llround(dx/.0254));put32(resolution+4,(uint32_t)llround(dy/.0254));resolution[8]=1;
        chunk(data,"pHYs",resolution,9);
    }
    NSData *exif=destinationExif(properties,width,height,profile!=nil,nil);
    if(exif)chunk(data,"eXIf",exif.bytes,(uint32_t)exif.length);
    if(xmp.length) {
        NSMutableData *text=[NSMutableData data];
        [text appendBytes:pngXMPKeyword length:sizeof(pngXMPKeyword)];
        [text appendBytes:"\0\0\0\0" length:4];
        [text appendData:xmp];
        chunk(data,"iTXt",text.bytes,(uint32_t)text.length);
    }
    chunk(data,"IDAT",compressed,(uint32_t)capacity);chunk(data,"IEND",NULL,0);free(compressed);return data;
}
static void appendJPEG(void *context,void *bytes,int length) { [(NSMutableData *)context appendBytes:bytes length:(NSUInteger)length]; }
static void appendJPEGApp1(NSMutableData *out,const char *name,size_t nameLength,NSData *value) {
    unsigned char marker[4]={255,225,0,0};
    put16(marker+2,(uint16_t)(nameLength+value.length+2));
    [out appendBytes:marker length:4];[out appendBytes:name length:nameLength];[out appendData:value];
}
static void appendJPEGICC(NSMutableData *out,NSData *profile) {
    unsigned count=(unsigned)((profile.length+JPEGICCPartBytes-1)/JPEGICCPartBytes);
    for(unsigned part=1;part<=count;++part) {
        size_t offset=(part-1)*JPEGICCPartBytes,length=profile.length-offset;
        if(length>JPEGICCPartBytes)length=JPEGICCPartBytes;
        unsigned char marker[4]={255,226,0,0};
        put16(marker+2,(uint16_t)(length+sizeof(jpegICCPrefix)+4));
        [out appendBytes:marker length:sizeof(marker)];
        [out appendBytes:jpegICCPrefix length:sizeof(jpegICCPrefix)];
        unsigned char index[2]={part,count};
        [out appendBytes:index length:sizeof(index)];
        [out appendBytes:(const unsigned char *)profile.bytes+offset length:length];
    }
}
static NSData *encodeJPEG(CGImageRef image,NSDictionary *properties,NSData *xmp) {
    size_t width=CGImageGetWidth(image),height=CGImageGetHeight(image),length=0;
    if(!width || !height || width>65535 || height>65535)return nil;
    NSData *profile=destinationICC(image,NO);
    if(profile.length>JPEGICCPartBytes*255u)return nil;
    CGColorSpaceRef space=profile ? CGColorSpaceRetain(CGImageGetColorSpace(image))
                                  : CGColorSpaceCreateWithName(kCGColorSpaceSRGB);
    unsigned char *pixels=mine_cgimage_copy_rgba8_in_space(image,space,&length);
    if(!pixels){CGColorSpaceRelease(space);return nil;}
    unsigned matte[3]={255,255,255};CGColorRef background=(CGColorRef)properties[(id)kCGImageDestinationBackgroundColor];
    if(background) {
        CGColorRef converted=CGColorCreateCopyByMatchingToColorSpace(space,kCGRenderingIntentDefault,background,NULL);
        if(!converted) { CGColorSpaceRelease(space);free(pixels);return nil; }
        const CGFloat *values=CGColorGetComponents(converted);
        for(unsigned i=0;i<3;++i)matte[i]=(unsigned)llround(fmin(1,fmax(0,values[i]))*255);
        CGColorRelease(converted);
    }
    CGColorSpaceRelease(space);
    for(size_t i=0;i<width*height;++i) {
        unsigned char *p=pixels+4*i;unsigned alpha=p[3];
        for(unsigned c=0;c<3;++c)p[c]=(p[c]*alpha+matte[c]*(255-alpha)+127)/255;
        p[3]=255;
    }
    NSNumber *quality=properties[(id)kCGImageDestinationLossyCompressionQuality];
    int level=quality?(int)llround(quality.doubleValue*100):80;if(level<1)level=1;
    NSMutableData *encoded=[NSMutableData data];
    int result=stbi_write_jpg_to_func(appendJPEG,encoded,(int)width,(int)height,4,pixels,level);free(pixels);
    if(!result)return nil;
    NSData *thumbnail = nil;
    NSNumber *embed = properties[(id)kCGImageDestinationEmbedThumbnail];
    if ([embed isKindOfClass:NSNumber.class] && embed.boolValue) {
        CGImageRef small = resizeDestination(image, 160);
        if (small) {
            thumbnail = encodeJPEG(small, @{(id)kCGImageDestinationLossyCompressionQuality:@0.65}, nil);
            CGImageRelease(small);
        }
    }
    NSData *exif=destinationExif(properties,width,height,profile!=nil,thumbnail);
    if(exif.length>65527||xmp.length>65533-sizeof(jpegXMPPrefix))return nil;
    if(exif||xmp.length||profile.length) {
        NSMutableData *wrapped=[NSMutableData data];[wrapped appendBytes:encoded.bytes length:2];
        if(profile.length)appendJPEGICC(wrapped,profile);
        if(exif)appendJPEGApp1(wrapped,"Exif\0\0",6,exif);
        if(xmp.length)appendJPEGApp1(wrapped,jpegXMPPrefix,sizeof(jpegXMPPrefix),xmp);
        [wrapped appendBytes:(const unsigned char *)encoded.bytes+2 length:encoded.length-2];return wrapped;
    }
    return encoded;
}

@interface MineCGImageDestination : NSObject {
@public
    NSMutableData *data;
    NSURL *url;
    NSString *type;
    CGImageRef image;
    NSData *xmp;
    NSDictionary *properties,*globalProperties;
    BOOL failed,finalized;
}
@end
@implementation MineCGImageDestination
- (void)dealloc { CGImageRelease(image);[data release];[url release];[type release];[xmp release];[properties release];[globalProperties release];[super dealloc]; }
@end
static MineCGImageDestination *destinationObject(CGImageDestinationRef ref) { return [(id)ref isKindOfClass:MineCGImageDestination.class]?(id)ref:nil; }
static MineCGImageDestination *newDestination(CFStringRef type,size_t count,CFDictionaryRef options) {
    if(count!=1 || !emptyOptions(options) || ![(id)type isKindOfClass:NSString.class] ||
       (![(id)type isEqual:@"public.png"] && ![(id)type isEqual:@"public.jpeg"]))return nil;
    MineCGImageDestination *d=[MineCGImageDestination new];d->type=[(id)type copy];return d;
}
CFArrayRef CGImageDestinationCopyTypeIdentifiers(void) { return(CFArrayRef)[@[@"public.png",@"public.jpeg"]copy]; }
CGImageDestinationRef CGImageDestinationCreateWithData(CFMutableDataRef bytes,CFStringRef type,size_t count,CFDictionaryRef options) {
    if(![(id)bytes isKindOfClass:NSMutableData.class])return NULL;
    MineCGImageDestination *d=newDestination(type,count,options);if(!d)return NULL;
    d->data=[(id)bytes retain];return(CGImageDestinationRef)d;
}
CGImageDestinationRef CGImageDestinationCreateWithURL(CFURLRef ref,CFStringRef type,size_t count,CFDictionaryRef options) {
    NSURL *url=(NSURL *)ref;
    if(![url isKindOfClass:NSURL.class] || !url.isFileURL || !url.path.length ||
       (url.host.length && ![url.host.lowercaseString isEqual:@"localhost"]))return NULL;
    MineCGImageDestination *d=newDestination(type,count,options);if(!d)return NULL;
    d->url=[url copy];return(CGImageDestinationRef)d;
}
static NSDictionary *combinedProperties(NSDictionary *defaults,NSDictionary *overrides) {
    NSMutableDictionary *result=[NSMutableDictionary dictionary];
    for(id key in defaults)if(defaults[key]!=NSNull.null)result[key]=defaults[key];
    for(id key in overrides) {
        id value=overrides[key];
        if(value==NSNull.null)[result removeObjectForKey:key];else result[key]=value;
    }
    return result;
}
static BOOL destinationProperties(NSDictionary *p,CGImageRef image) {
    for(id key in p) {
        id value=p[key];
        if(value==NSNull.null)continue;
        if([key isEqual:(id)kCGImagePropertyExifDictionary] || [key isEqual:(id)kCGImagePropertyGIFDictionary]) {
            if(![value isKindOfClass:NSDictionary.class])return NO;
            if([key isEqual:(id)kCGImagePropertyExifDictionary]) {
                NSString *date=[value objectForKey:(id)kCGImagePropertyExifDateTimeOriginal];
                NSString *comment=[value objectForKey:(id)kCGImagePropertyExifUserComment];
                if(date && (![date isKindOfClass:NSString.class] || date.length>65524 ||
                    ![date dataUsingEncoding:NSASCIIStringEncoding]))return NO;
                if(comment && (![comment isKindOfClass:NSString.class] || comment.length>32758 ||
                    ![comment dataUsingEncoding:NSUTF16BigEndianStringEncoding]))return NO;
            }
        } else if([key isEqual:(id)kCGImagePropertyTIFFDictionary]) {
            if(![value isKindOfClass:NSDictionary.class])return NO;
            NSString *description=[value objectForKey:(id)kCGImagePropertyTIFFImageDescription];
            if(description) {
                if(![description isKindOfClass:NSString.class] || description.length>65524)return NO;
                NSData *ascii=[description dataUsingEncoding:NSASCIIStringEncoding];
                if(!ascii || (ascii.length && memchr(ascii.bytes,0,ascii.length)))return NO;
            }
        } else if ([key isEqual:(id)kCGImageDestinationEmbedThumbnail]) {
            if (![value isKindOfClass:NSNumber.class]) return NO;
        } else if ([key isEqual:(id)kCGImageDestinationImageMaxPixelSize]) {
            if (![value isKindOfClass:NSNumber.class]) return NO;
            double size = [value doubleValue];
            if (!isfinite(size) || size < 1 || size > UINT32_MAX || floor(size) != size) return NO;
        } else if([key isEqual:(id)kCGImageDestinationBackgroundColor]) {
            if(CFGetTypeID((CFTypeRef)value)!=CGColorGetTypeID() || CGColorGetAlpha((CGColorRef)value)!=1)return NO;
        } else if([key isEqual:(id)kCGImageDestinationLossyCompressionQuality] ||
                  [key isEqual:(id)kCGImagePropertyDPIWidth] || [key isEqual:(id)kCGImagePropertyDPIHeight] ||
                  [key isEqual:(id)kCGImagePropertyPixelWidth] || [key isEqual:(id)kCGImagePropertyPixelHeight] ||
                  [key isEqual:(id)kCGImagePropertyOrientation]) {
            if(![value isKindOfClass:NSNumber.class] || !isfinite([value doubleValue]))return NO;
            double n=[value doubleValue];
            if([key isEqual:(id)kCGImageDestinationLossyCompressionQuality] && (n<0 || n>1))return NO;
            if(([key isEqual:(id)kCGImagePropertyDPIWidth] || [key isEqual:(id)kCGImagePropertyDPIHeight]) && (n<=0 || n>UINT32_MAX*.0254))return NO;
            if([key isEqual:(id)kCGImagePropertyOrientation] && (n<1 || n>8 || floor(n)!=n))return NO;
            if([key isEqual:(id)kCGImagePropertyPixelWidth] && n!=CGImageGetWidth(image))return NO;
            if([key isEqual:(id)kCGImagePropertyPixelHeight] && n!=CGImageGetHeight(image))return NO;
        }
    }
    return YES;
}
void CGImageDestinationSetProperties(CGImageDestinationRef ref,CFDictionaryRef properties) {
    MineCGImageDestination *d=destinationObject(ref);if(!d)return;
    if(d->failed || d->finalized || (properties && ![(id)properties isKindOfClass:NSDictionary.class])) { d->failed=YES;return; }
    NSDictionary *copy=[(id)properties copy];[d->globalProperties release];d->globalProperties=copy;
}
void CGImageDestinationAddImage(CGImageDestinationRef ref,CGImageRef image,CFDictionaryRef properties) {
    MineCGImageDestination *d=destinationObject(ref);if(!d)return;
    if(d->failed || d->finalized || d->image || !image || (properties && ![(id)properties isKindOfClass:NSDictionary.class])) { d->failed=YES;return; }
    d->properties=[(id)properties copy];d->image=CGImageRetain(image);
}

void CGImageDestinationAddImageAndMetadata(CGImageDestinationRef ref,CGImageRef image,CGImageMetadataRef metadata,CFDictionaryRef options) {
    MineCGImageDestination *d=destinationObject(ref);if(!d)return;
    if(!metadata) { CGImageDestinationAddImage(ref,image,options);return; }
    if(options && ![(id)options isKindOfClass:NSDictionary.class]) { d->failed=YES;return; }
    CGMutableImageMetadataRef snapshot=CGImageMetadataCreateMutableCopy(metadata);
    if(!snapshot) { d->failed=YES;return; }
    CFArrayRef tags=CGImageMetadataCopyTags(snapshot);
    NSData *packet=(id)CGImageMetadataCreateXMPData(snapshot,NULL);
    if(CFArrayGetCount(tags) && !packet) {
        d->failed=YES;CFRelease(tags);CFRelease(snapshot);return;
    }
    CFRelease(tags);
    NSMutableDictionary *properties=options?[[(id)options mutableCopy] autorelease]:[NSMutableDictionary dictionary];
    NSString *date=[(id)CGImageMetadataCopyStringValueWithPath(snapshot,NULL,CFSTR("exif:DateTimeOriginal")) autorelease];
    NSString *comment=[(id)CGImageMetadataCopyStringValueWithPath(snapshot,NULL,CFSTR("exif:UserComment")) autorelease];
    if(!comment)comment=[(id)CGImageMetadataCopyStringValueWithPath(snapshot,NULL,CFSTR("exif:UserComment[x-default]")) autorelease];
    NSString *orientation=[(id)CGImageMetadataCopyStringValueWithPath(snapshot,NULL,CFSTR("tiff:Orientation")) autorelease];
    if(!properties[(id)kCGImagePropertyOrientation]&&orientation.intValue>=1&&orientation.intValue<=8)
        properties[(id)kCGImagePropertyOrientation]=@(orientation.intValue);
    if(date||comment) {
        id original=properties[(id)kCGImagePropertyExifDictionary];
        if(!original || [original isKindOfClass:NSDictionary.class]) {
            NSMutableDictionary *exif=original?[[original mutableCopy] autorelease]:[NSMutableDictionary dictionary];
            if(date && !exif[(id)kCGImagePropertyExifDateTimeOriginal])exif[(id)kCGImagePropertyExifDateTimeOriginal]=date;
            if(comment && !exif[(id)kCGImagePropertyExifUserComment])exif[(id)kCGImagePropertyExifUserComment]=comment;
            properties[(id)kCGImagePropertyExifDictionary]=exif;
        }
    }
    CFRelease(snapshot);
    CGImageDestinationAddImage(ref,image,(CFDictionaryRef)properties);
    if(d->failed)[packet release];else d->xmp=packet;
}

void CGImageDestinationAddImageFromSource(CGImageDestinationRef ref,CGImageSourceRef source,size_t index,CFDictionaryRef properties) {
    MineCGImageDestination *d=destinationObject(ref);if(!d)return;
    if(properties && ![(id)properties isKindOfClass:NSDictionary.class]) { d->failed=YES;return; }
    MineCGImageSource *input=imageSource(source);
    CGImageRef image=NULL;
    if(input)@synchronized(input) {
        image=CGImageRetain(sourceImageAtIndex(input,index));
        if(!input->cacheImage)discardDecodedImage(input);
    }
    if(!image) { d->failed=YES;return; }
    CFDictionaryRef inherited=CGImageSourceCopyPropertiesAtIndex(source,index,NULL);
    NSDictionary *merged=combinedProperties((id)inherited,(id)properties);
    CGImageDestinationAddImage(ref,image,(CFDictionaryRef)merged);
    if(!d->failed)d->xmp=[input->metadata.xmp copy];
    CFRelease(inherited);CGImageRelease(image);
}
Boolean CGImageDestinationFinalize(CGImageDestinationRef ref) {
    MineCGImageDestination *d=destinationObject(ref);
    if(!d || d->failed || d->finalized || !d->image)return 0;
    d->finalized=YES;
    NSDictionary *properties=combinedProperties(d->globalProperties,d->properties);
    if(!destinationProperties(properties,d->image)) { d->failed=YES;return 0; }
    NSNumber *maximum = properties[(id)kCGImageDestinationImageMaxPixelSize];
    CGImageRef image = resizeDestination(d->image, [maximum isKindOfClass:NSNumber.class] ? maximum.unsignedIntegerValue : 0);
    NSData *encoded = image ? ([d->type isEqual:@"public.png"] ? encodePNG(image,properties,d->xmp) : encodeJPEG(image,properties,d->xmp)) : nil;
    CGImageRelease(image);
    if(!encoded) { d->failed=YES;return 0; }
    if(d->url) {
        if(![encoded writeToFile:d->url.path atomically:YES]) { d->failed=YES;return 0; }
    } else {
        d->data.length=0;[d->data appendData:encoded];
    }
    return 1;
}
