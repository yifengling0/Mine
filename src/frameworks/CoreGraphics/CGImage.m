/* SPDX-License-Identifier: MIT -- immutable CoreGraphics raster images. */
#import <CoreGraphics/CoreGraphics.h>
#import "MineDataProvider.h"
#import "MineImageInternal.h"
#import "MineColorInternal.h"
#import "ImageDecode.h"
#include <stdlib.h>
#include <string.h>
#include <math.h>
#include <stdint.h>

@interface MineCGImage : NSObject {
@public
    size_t width,height,bitsPerPixel,bytesPerRow;
    CGColorSpaceRef space;
    CGDataProviderRef provider;
    CFStringRef sourceType;
    CGBitmapInfo info;
    CGColorRenderingIntent intent;
    CGFloat decode[6];
    bool hasDecode,shouldInterpolate,isMask;
}
@end
@implementation MineCGImage
- (void)dealloc {
    CGDataProviderRelease(provider);
    CGColorSpaceRelease(space);
    if (sourceType) CFRelease(sourceType);
    [super dealloc];
}
@end

CFTypeID CGImageGetTypeID(void) { return (CFTypeID)MineCGImage.class; }
CFStringRef CGImageGetUTType(CGImageRef ref) {
    MineCGImage *image = (MineCGImage *)ref;
    return [image isKindOfClass:MineCGImage.class] ? image->sourceType : NULL;
}
void mine_cgimage_set_type(CGImageRef ref, CFStringRef type) {
    MineCGImage *image = (MineCGImage *)ref;
    if (image && type && !image->sourceType) image->sourceType = CFRetain(type);
}
CGImageRef CGImageCreate(size_t width,size_t height,size_t bitsPerComponent,
    size_t bitsPerPixel,size_t bytesPerRow,CGColorSpaceRef space,CGBitmapInfo info,
    CGDataProviderRef provider,const CGFloat *decode,bool shouldInterpolate,
    CGColorRenderingIntent intent) {
    if(!provider || !space || !width || !height || bitsPerComponent!=8 ||
       info & ~(kCGBitmapAlphaInfoMask|kCGBitmapByteOrderMask))return NULL;
    CGColorSpaceModel model=CGColorSpaceGetModel(space);
    if(model!=kCGColorSpaceModelMonochrome && model!=kCGColorSpaceModelRGB)return NULL;
    size_t channels=model==kCGColorSpaceModelRGB?3:1;
    if(decode) for(size_t i=0;i<2*channels;i++) if(!isfinite(decode[i]))return NULL;
    unsigned alpha=info&kCGBitmapAlphaInfoMask,order=info&kCGBitmapByteOrderMask;
    size_t pixelBytes=channels+(alpha!=kCGImageAlphaNone);
    if(alpha>kCGImageAlphaNoneSkipFirst || bitsPerPixel!=8*pixelBytes ||
       width>SIZE_MAX/pixelBytes || bytesPerRow<width*pixelBytes)return NULL;
    bool order16=pixelBytes==2 && (order==kCGBitmapByteOrder16Little || order==kCGBitmapByteOrder16Big);
    bool order32=pixelBytes==4 && (order==kCGBitmapByteOrder32Little || order==kCGBitmapByteOrder32Big);
    if(order && !order16 && !order32)return NULL;
    size_t length=0;
    if(!mine_cg_data_provider_bytes(provider,&length) || height>length/bytesPerRow)return NULL;
    MineCGImage *image=[MineCGImage new];
    if(!image)return NULL;
    image->width=width;
    image->height=height;
    image->bitsPerPixel=bitsPerPixel;
    image->bytesPerRow=bytesPerRow;
    image->space=CGColorSpaceRetain(space);
    image->provider=CGDataProviderRetain(provider);
    image->info=info;
    image->intent=intent;
    image->shouldInterpolate=shouldInterpolate;
    image->hasDecode=decode!=NULL;
    if(decode)memcpy(image->decode,decode,2*channels*sizeof(*decode));
    return (CGImageRef)image;
}

CGImageRef CGImageMaskCreate(size_t width, size_t height, size_t bitsPerComponent,
    size_t bitsPerPixel, size_t bytesPerRow, CGDataProviderRef provider,
    const CGFloat *decode, bool shouldInterpolate) {
    if (!width || !height || bitsPerComponent != bitsPerPixel ||
        (bitsPerPixel != 1 && bitsPerPixel != 2 && bitsPerPixel != 4 && bitsPerPixel != 8) ||
        (decode && (!isfinite(decode[0]) || !isfinite(decode[1]))))
        return NULL;
    size_t samplesPerByte = 8 / bitsPerPixel;
    size_t minimumRow = width / samplesPerByte + (width % samplesPerByte != 0);
    size_t length = 0;
    if (!mine_cg_data_provider_bytes(provider, &length) ||
        bytesPerRow < minimumRow || height > length / bytesPerRow)
        return NULL;
    MineCGImage *image = [MineCGImage new];
    if (!image) return NULL;
    image->isMask = true;
    image->width = width;
    image->height = height;
    image->bitsPerPixel = bitsPerPixel;
    image->bytesPerRow = bytesPerRow;
    image->provider = CGDataProviderRetain(provider);
    image->shouldInterpolate = shouldInterpolate;
    image->hasDecode = decode != NULL;
    if (decode) memcpy(image->decode, decode, 2 * sizeof(*decode));
    return (CGImageRef)image;
}

static unsigned maskSample(const uint8_t *row, size_t x, unsigned bits) {
    unsigned samplesPerByte = 8 / bits;
    unsigned shift = 8 - bits * (x % samplesPerByte + 1);
    return (row[x / samplesPerByte] >> shift) & ((1u << bits) - 1);
}

static void releaseCroppedPixels(void *info,const void *bytes,size_t length) {
    (void)info;
    (void)length;
    free((void *)bytes);
}
static CGImageRef imageFromEncodedBytes(const uint8_t *bytes, size_t length, CGImageAlphaInfo alpha,
    const CGFloat *decode, bool shouldInterpolate, CGColorRenderingIntent intent, CFStringRef type) {
    int width=0,height=0;
    uint32_t *pixels=mineDecodeBitmap(bytes,length,&width,&height);
    if(!pixels)return NULL;
    size_t row=(size_t)width*4;
    CGDataProviderRef provider=CGDataProviderCreateWithData(NULL,pixels,row*(size_t)height,releaseCroppedPixels);
    if(!provider){free(pixels);return NULL;}
    CGColorSpaceRef color=CGColorSpaceCreateWithName(kCGColorSpaceSRGB);
    CGImageRef result=CGImageCreate(width,height,8,32,row,color,alpha|kCGBitmapByteOrder32Little,
        provider,decode,shouldInterpolate,intent);
    mine_cgimage_set_type(result, type);
    CGColorSpaceRelease(color);
    CGDataProviderRelease(provider);
    return result;
}
CGImageRef CGImageCreateWithJPEGDataProvider(CGDataProviderRef source, const CGFloat *decode,
    bool shouldInterpolate, CGColorRenderingIntent intent) {
    static const uint8_t signature[] = {0xff, 0xd8, 0xff};
    size_t length = 0;
    const uint8_t *bytes = mine_cg_data_provider_bytes(source, &length);
    if (!bytes || length < sizeof(signature) || memcmp(bytes, signature, sizeof(signature)))
        return NULL;
    return imageFromEncodedBytes(bytes, length, kCGImageAlphaNoneSkipFirst, decode, shouldInterpolate, intent,
                                 (CFStringRef)@"public.jpeg");
}
CGImageRef CGImageCreateWithPNGDataProvider(CGDataProviderRef source, const CGFloat *decode,
    bool shouldInterpolate, CGColorRenderingIntent intent) {
    static const uint8_t signature[] = {137, 'P', 'N', 'G', 13, 10, 26, 10};
    size_t length = 0;
    const uint8_t *bytes = mine_cg_data_provider_bytes(source, &length);
    if (!bytes || length < sizeof(signature) || memcmp(bytes, signature, sizeof(signature)))
        return NULL;
    return imageFromEncodedBytes(bytes, length, kCGImageAlphaPremultipliedFirst, decode, shouldInterpolate, intent,
                                 (CFStringRef)@"public.png");
}
CGImageRef CGImageCreateWithImageInRect(CGImageRef ref,CGRect rect) {
    MineCGImage *image=(MineCGImage *)ref;
    if(!image || !isfinite(rect.origin.x) || !isfinite(rect.origin.y) ||
       !isfinite(rect.size.width) || !isfinite(rect.size.height))return NULL;
    CGRect bounds={{0,0},{image->width,image->height}};
    CGRect clipped=CGRectIntersection(bounds,rect);
    if(CGRectIsNull(clipped) || clipped.size.width<=0 || clipped.size.height<=0)return NULL;
    size_t x=(size_t)floor(clipped.origin.x),y=(size_t)floor(clipped.origin.y);
    size_t w=(size_t)ceil(CGRectGetMaxX(clipped))-x,h=(size_t)ceil(CGRectGetMaxY(clipped))-y;
    if(w==image->width && h==image->height)return CGImageRetain(ref);
    if (image->isMask) {
        unsigned bits = image->bitsPerPixel;
        unsigned samplesPerByte = 8 / bits;
        size_t rowBytes = w / samplesPerByte + (w % samplesPerByte != 0);
        uint8_t *bytes = calloc(h, rowBytes);
        if (!bytes) return NULL;
        const uint8_t *original = mine_cg_data_provider_bytes(image->provider, NULL);
        for (size_t row = 0; row < h; ++row) {
            const uint8_t *input = original + (y + row) * image->bytesPerRow;
            uint8_t *output = bytes + row * rowBytes;
            for (size_t i = 0; i < w; ++i) {
                unsigned shift = 8 - bits * (i % samplesPerByte + 1);
                output[i / samplesPerByte] |= maskSample(input, x + i, bits) << shift;
            }
        }
        CGDataProviderRef provider = CGDataProviderCreateWithData(NULL, bytes, rowBytes * h, releaseCroppedPixels);
        if (!provider) { free(bytes); return NULL; }
        CGImageRef result = CGImageMaskCreate(w, h, bits, bits, rowBytes, provider,
            CGImageGetDecode(ref), image->shouldInterpolate);
        CGDataProviderRelease(provider);
        return result;
    }
    size_t pixelBytes=image->bitsPerPixel/8,rowBytes=w*pixelBytes;
    uint8_t *bytes=malloc(rowBytes*h);
    if(!bytes)return NULL;
    const uint8_t *original=((MineCGDataProvider *)image->provider)->bytes;
    for(size_t row=0;row<h;++row)
        memcpy(bytes+row*rowBytes,original+(y+row)*image->bytesPerRow+x*pixelBytes,rowBytes);
    CGDataProviderRef provider=CGDataProviderCreateWithData(NULL,bytes,rowBytes*h,releaseCroppedPixels);
    if(!provider){free(bytes);return NULL;}
    CGImageRef result=CGImageCreate(w,h,8,image->bitsPerPixel,rowBytes,image->space,image->info,
        provider,CGImageGetDecode(ref),image->shouldInterpolate,image->intent);
    CGDataProviderRelease(provider);
    return result;
}

CGImageRef CGImageCreateWithMaskingColors(CGImageRef ref,const CGFloat *components) {
    if(!ref||!components)return NULL;
    size_t channels=CGColorSpaceGetNumberOfComponents(CGImageGetColorSpace(ref));
    if(channels!=1 && channels!=3)return NULL;
    for(size_t i=0;i<2*channels;++i)if(!isfinite(components[i]))return NULL;
    size_t length=0;unsigned char *rgba=mine_cgimage_copy_rgba8(ref,&length);
    if(!rgba)return NULL;
    size_t width=CGImageGetWidth(ref),height=CGImageGetHeight(ref);
    for(size_t i=0;i<width*height;++i){
        unsigned char *p=rgba+i*4;
        double sample[3]={p[0]/255.,p[1]/255.,p[2]/255.};
        BOOL masked=YES;
        for(size_t c=0;c<channels;++c){
            double value=channels==1?0.2126*sample[0]+0.7152*sample[1]+0.0722*sample[2]:sample[c];
            CGFloat lo=components[2*c],hi=components[2*c+1];
            if(value<fmin(lo,hi)||value>fmax(lo,hi)){masked=NO;break;}
        }
        if(masked)p[0]=p[1]=p[2]=p[3]=0;
    }
    CGDataProviderRef provider=CGDataProviderCreateWithData(NULL,rgba,length,releaseCroppedPixels);
    if(!provider){free(rgba);return NULL;}
    CGColorSpaceRef space=CGColorSpaceCreateDeviceRGB();
    CGImageRef image=CGImageCreate(width,height,8,32,width*4,space,kCGImageAlphaLast,provider,NULL,
        CGImageGetShouldInterpolate(ref),CGImageGetRenderingIntent(ref));
    CGColorSpaceRelease(space);CGDataProviderRelease(provider);
    return image;
}
CGImageRef CGImageRetain(CGImageRef image) { return (CGImageRef)[(id)image retain]; }
void CGImageRelease(CGImageRef image) { [(id)image release]; }
size_t CGImageGetWidth(CGImageRef image) { return image?((MineCGImage *)image)->width:0; }
size_t CGImageGetHeight(CGImageRef image) { return image?((MineCGImage *)image)->height:0; }
size_t CGImageGetBitsPerComponent(CGImageRef image) { return CGImageIsMask(image)?CGImageGetBitsPerPixel(image):image?8:0; }
size_t CGImageGetBitsPerPixel(CGImageRef image) { return image?((MineCGImage *)image)->bitsPerPixel:0; }
size_t CGImageGetBytesPerRow(CGImageRef image) { return image?((MineCGImage *)image)->bytesPerRow:0; }
CGColorSpaceRef CGImageGetColorSpace(CGImageRef image) { return image?((MineCGImage *)image)->space:NULL; }
CGDataProviderRef CGImageGetDataProvider(CGImageRef image) { return image?((MineCGImage *)image)->provider:NULL; }
CGImageAlphaInfo CGImageGetAlphaInfo(CGImageRef image) { return CGImageGetBitmapInfo(image)&kCGBitmapAlphaInfoMask; }
CGBitmapInfo CGImageGetBitmapInfo(CGImageRef image) { return image?((MineCGImage *)image)->info:0; }
CGImageByteOrderInfo CGImageGetByteOrderInfo(CGImageRef image) { return CGImageGetBitmapInfo(image)&kCGBitmapByteOrderMask; }
const CGFloat *CGImageGetDecode(CGImageRef image) {
    MineCGImage *bitmap=(MineCGImage *)image;
    return bitmap && bitmap->hasDecode ? bitmap->decode : NULL;
}
bool CGImageGetShouldInterpolate(CGImageRef image) { return image&&((MineCGImage *)image)->shouldInterpolate; }
bool CGImageIsMask(CGImageRef image) { return image && ((MineCGImage *)image)->isMask; }
CGColorRenderingIntent CGImageGetRenderingIntent(CGImageRef image) {
    return image?((MineCGImage *)image)->intent:kCGRenderingIntentDefault;
}

CGImageRef mine_cgimage_from_bitmap(uint32_t *pixels,size_t width,size_t height) {
    const size_t maximumPixels=32*1024*1024;
    if(!pixels || !width || !height || width>maximumPixels/height) {
        free(pixels);
        return NULL;
    }
    CGDataProviderRef provider=CGDataProviderCreateWithData(NULL,pixels,width*height*4,releaseCroppedPixels);
    if(!provider) {
        free(pixels);
        return NULL;
    }
    CGColorSpaceRef space=CGColorSpaceCreateDeviceRGB();
    CGImageRef image=CGImageCreate(width,height,8,32,width*4,space,
        kCGImageAlphaPremultipliedFirst|kCGBitmapByteOrder32Little,provider,NULL,false,kCGRenderingIntentDefault);
    CGColorSpaceRelease(space);
    CGDataProviderRelease(provider);
    return image;
}

unsigned char *mine_cgimage_copy_rgba8_in_space(CGImageRef ref,CGColorSpaceRef target,size_t *length) {
    if(!length)return NULL;
    *length=0;
    if(![(id)ref isKindOfClass:MineCGImage.class])return NULL;
    MineCGImage *image=(MineCGImage *)ref;
    const size_t maximumPixels=32*1024*1024;
    if(!image->width || !image->height || image->width>maximumPixels/image->height)
        return NULL;
    MineCGDataProvider *provider=(MineCGDataProvider *)image->provider;
    if(!provider || !provider->bytes || !image->bytesPerRow || image->height>provider->length/image->bytesPerRow)
        return NULL;
    if (image->isMask) {
        const size_t bytes = image->width * image->height * 4;
        uint8_t *rgba = calloc(1, bytes);
        if (!rgba) return NULL;
        CGFloat low = image->hasDecode ? image->decode[0] : 0;
        CGFloat high = image->hasDecode ? image->decode[1] : 1;
        unsigned bits = image->bitsPerPixel;
        CGFloat maxSample = (1u << bits) - 1;
        for (size_t y = 0; y < image->height; ++y) {
            const uint8_t *row = (const uint8_t *)provider->bytes + y * image->bytesPerRow;
            for (size_t x = 0; x < image->width; ++x) {
                CGFloat sample = maskSample(row, x, bits) / maxSample;
                CGFloat inverseAlpha = fmin(1, fmax(0, (1 - sample) * low + sample * high));
                rgba[(y * image->width + x) * 4 + 3] = (uint8_t)lround((1 - inverseAlpha) * 255);
            }
        }
        *length = bytes;
        return rgba;
    }
    size_t channels=CGColorSpaceGetNumberOfComponents(image->space);
    if(channels!=1 && channels!=3)return NULL;
    const size_t pixelBytes=image->bitsPerPixel/8;
    const unsigned alphaInfo=image->info&kCGBitmapAlphaInfoMask;
    const unsigned order=image->info&kCGBitmapByteOrderMask;
    const bool little=order==kCGBitmapByteOrder32Little || order==kCGBitmapByteOrder16Little;
    const bool first=alphaInfo==kCGImageAlphaFirst || alphaInfo==kCGImageAlphaPremultipliedFirst ||
                     alphaInfo==kCGImageAlphaNoneSkipFirst;
    const bool hasAlpha=alphaInfo>=kCGImageAlphaPremultipliedLast && alphaInfo<=kCGImageAlphaFirst;
    const bool premultiplied=alphaInfo==kCGImageAlphaPremultipliedFirst || alphaInfo==kCGImageAlphaPremultipliedLast;
    uint8_t samples[3][256];
    if(image->hasDecode) {
        for(size_t c=0;c<channels;c++) for(unsigned value=0;value<256;value++) {
            double fraction=value/255.0;
            double sample=image->decode[2*c]*(1-fraction)+image->decode[2*c+1]*fraction;
            samples[c][value]=(uint8_t)lround(fmax(0,fmin(1,sample))*255);
        }
    }
    const size_t bytes=image->width*image->height*4;
    unsigned char *rgba=malloc(bytes);
    if(!rgba)return NULL;
    for(size_t y=0;y<image->height;++y) {
        const unsigned char *pixel=(const unsigned char *)provider->bytes+y*image->bytesPerRow;
        for(size_t x=0;x<image->width;++x,pixel+=pixelBytes) {
            unsigned char *out=rgba+(y*image->width+x)*4;
            size_t alphaIndex=first?0:channels;
            unsigned alpha=hasAlpha?pixel[little?pixelBytes-1-alphaIndex:alphaIndex]:255;
            out[3]=(unsigned char)alpha;
            for(size_t c=0;c<3;++c) {
                size_t channel=channels==1?0:c;
                size_t index=channel+(first?1:0);
                unsigned value=pixel[little?pixelBytes-1-index:index];
                if(premultiplied) {
                    value=alpha?(value*255+alpha/2)/alpha:0;
                    if(value>255)value=255;
                }
                out[c]=image->hasDecode?samples[channel][value]:(unsigned char)value;
            }
        }
    }
    if(!mine_cgcolor_convert_rgba8(image->space,target,rgba,image->width*image->height)) {
        free(rgba);return NULL;
    }
    *length=bytes;
    return rgba;
}

unsigned char *mine_cgimage_copy_rgba8(CGImageRef ref,size_t *length) {
    CGColorSpaceRef target=CGColorSpaceCreateWithName(kCGColorSpaceSRGB);
    unsigned char *pixels=mine_cgimage_copy_rgba8_in_space(ref,target,length);
    CGColorSpaceRelease(target);return pixels;
}

static CGImageRef copyImage(MineCGImage *image,CGColorSpaceRef space) {
    MineCGImage *copy=[MineCGImage new];
    if(!copy)return NULL;
    copy->width=image->width;copy->height=image->height;
    copy->bitsPerPixel=image->bitsPerPixel;copy->bytesPerRow=image->bytesPerRow;
    copy->space=CGColorSpaceRetain(space);
    copy->provider=CGDataProviderRetain(image->provider);
    copy->info=image->info;copy->intent=image->intent;
    copy->hasDecode=image->hasDecode;copy->shouldInterpolate=image->shouldInterpolate;
    copy->isMask=image->isMask;
    mine_cgimage_set_type((CGImageRef)copy, image->sourceType);
    memcpy(copy->decode,image->decode,sizeof(copy->decode));
    return (CGImageRef)copy;
}

CGImageRef CGImageCreateCopy(CGImageRef image) {
    if (![(id)image isKindOfClass:MineCGImage.class]) return NULL;
    return copyImage((MineCGImage *)image, ((MineCGImage *)image)->space);
}

CGImageRef CGImageCreateCopyWithColorSpace(CGImageRef ref,CGColorSpaceRef space) {
    MineCGImage *image = (MineCGImage *)ref;
    if (![image isKindOfClass:MineCGImage.class] || image->isMask || !space) return NULL;
    CGColorSpaceModel model = CGColorSpaceGetModel(space);
    if (model != kCGColorSpaceModelMonochrome && model != kCGColorSpaceModelRGB) return NULL;
    return copyImage(image, space);
}

// Quartz's byte blitter takes byte width and independent signed row strides.
void CGBlt_copyBytes(uint32_t width, uint32_t height, const void *source, void *destination,
                    int32_t sourceStride, int32_t destinationStride, const void *options) {
    (void)options;
    if (!width || !height || !source || !destination ||
        (source == destination && sourceStride == destinationStride)) return;
    const uint8_t *src = source;
    uint8_t *dst = destination;
    if (sourceStride == destinationStride && (sourceStride == (int64_t)width || sourceStride == -(int64_t)width)) {
        int64_t offset = sourceStride < 0 ? (int64_t)sourceStride * (height - 1) : 0;
        if (height <= SIZE_MAX / width)
            memmove(dst + offset, src + offset, (size_t)height * width);
        return;
    }
    int64_t sourceEnd = (int64_t)(height - 1) * sourceStride;
    int64_t destinationEnd = (int64_t)(height - 1) * destinationStride;
    uintptr_t sourceLow = (uintptr_t)(src + (sourceEnd < 0 ? sourceEnd : 0));
    uintptr_t sourceHigh = (uintptr_t)(src + (sourceEnd > 0 ? sourceEnd : 0)) + width;
    uintptr_t destinationLow = (uintptr_t)(dst + (destinationEnd < 0 ? destinationEnd : 0));
    uintptr_t destinationHigh = (uintptr_t)(dst + (destinationEnd > 0 ? destinationEnd : 0)) + width;
    bool overlap = sourceLow < destinationHigh && destinationLow < sourceHigh;
    if (overlap && sourceStride != destinationStride) {
        if (height > SIZE_MAX / width) return;
        uint8_t *snapshot = malloc((size_t)height * width);
        if (!snapshot) return;
        for (uint32_t row = 0; row < height; ++row)
            memcpy(snapshot + (size_t)row * width, src + (int64_t)row * sourceStride, width);
        for (uint32_t row = 0; row < height; ++row)
            memcpy(dst + (int64_t)row * destinationStride, snapshot + (size_t)row * width, width);
        free(snapshot);
        return;
    }
    if (overlap && (((uintptr_t)dst > (uintptr_t)src) == (sourceStride > 0))) {
        for (uint32_t row = height; row; --row) {
            int64_t offset = (int64_t)(row - 1) * sourceStride;
            memmove(dst + offset, src + offset, width);
        }
        return;
    }
    for (uint32_t row = 0; row < height; ++row)
        memmove(dst + (int64_t)row * destinationStride, src + (int64_t)row * sourceStride, width);
}
