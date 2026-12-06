/* SPDX-License-Identifier: MIT -- ImageIO codecs, metadata and image ownership. */
#import <Foundation/Foundation.h>
#import <ImageIO/ImageIO.h>
#import <CoreGraphics/CoreGraphics.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <math.h>

static unsigned checks,failures;
static void check(BOOL okay,const char *name) { ++checks;if(!okay){++failures;fprintf(stderr,"FAIL %s\n",name);} }
static NSString *path(NSString *root,NSString *leaf) { return [root stringByAppendingPathComponent:leaf]; }
static BOOL gifPixels(CGImageRef image,NSData *expected) {
    if(!image)return NO;
    CFDataRef data=CGDataProviderCopyData(CGImageGetDataProvider(image));
    BOOL okay=data && CFDataGetLength(data)==expected.length;
    const unsigned char *rgba=expected.bytes,*bgra=CFDataGetBytePtr(data);
    if(okay)for(size_t i=0;i<expected.length;i+=4) {
        unsigned a=rgba[i+3];
        if(bgra[i]!=(rgba[i+2]*a+127)/255 || bgra[i+1]!=(rgba[i+1]*a+127)/255 ||
           bgra[i+2]!=(rgba[i]*a+127)/255 || bgra[i+3]!=a){okay=NO;break;}
    }
    if(data)CFRelease(data);return okay;
}
static void releasePixels(void *info,const void *bytes,size_t count) { free((void *)bytes); }
typedef struct {
    NSData *data;
    unsigned reads, releasePointer, releaseInfo;
} DirectImageInput;
static const void *directImageBytes(void *info) {
    return ((DirectImageInput *)info)->data.bytes;
}
static void releaseDirectImageBytes(void *info, const void *bytes) {
    DirectImageInput *input = info;
    if (bytes == input->data.bytes) ++input->releasePointer;
}
static void releaseDirectImageInfo(void *info) {
    ++((DirectImageInput *)info)->releaseInfo;
}
static size_t readDirectImageBytes(void *info, void *buffer, off_t offset, size_t length) {
    DirectImageInput *input = info;
    size_t count = length > 11 ? 11 : length;
    memcpy(buffer, (const char *)input->data.bytes + offset, count);
    ++input->reads;
    return count;
}
static void checkDirectPNG(NSData *data, NSData *expected) {
    for (unsigned usePointer = 0; usePointer <= 1; ++usePointer) {
        DirectImageInput input = {.data = data};
        CGDataProviderDirectCallbacks callbacks = {
            .getBytePointer = usePointer ? directImageBytes : NULL,
            .releaseBytePointer = releaseDirectImageBytes,
            .getBytesAtPosition = readDirectImageBytes,
            .releaseInfo = releaseDirectImageInfo
        };
        CGDataProviderRef provider = CGDataProviderCreateDirect(&input, data.length, &callbacks);
        CGImageRef png = CGImageCreateWithPNGDataProvider(provider, NULL, false, kCGRenderingIntentDefault);
        CGDataProviderRelease(provider);
        check(png && CGImageGetWidth(png) == 32 && CGImageGetHeight(png) == 24 &&
              gifPixels(png, expected), "direct provider PNG preserves dimensions and premultiplied pixels");
        check(input.releaseInfo == 1 && input.releasePointer == usePointer &&
              (usePointer ? input.reads == 0 : input.reads > 1), "direct provider owns its callbacks");
        CGImageRelease(png);
    }
}
static CGImageRef sampleImage(NSString *output) {
    size_t width=32,height=24;unsigned char *pixels=malloc(width*height*4);
    for(size_t y=0;y<height;++y)for(size_t x=0;x<width;++x) {
        unsigned char *p=pixels+4*(y*width+x);p[0]=20+x*7;p[1]=30+y*8;p[2]=60+x*3+y*2;p[3]=64+x*6;
    }
    [[NSData dataWithBytes:pixels length:width*height*4]writeToFile:path(output,@"original.rgba") atomically:NO];
    CGDataProviderRef provider=CGDataProviderCreateWithData(NULL,pixels,width*height*4,releasePixels);
    CGColorSpaceRef space=CGColorSpaceCreateWithName(kCGColorSpaceSRGB);
    CGImageRef image=CGImageCreate(width,height,8,32,width*4,space,kCGImageAlphaLast,provider,NULL,false,kCGRenderingIntentDefault);
    CGColorSpaceRelease(space);CGDataProviderRelease(provider);return image;
}
int main(int argc,char **argv) { @autoreleasepool {
    if(argc!=3)return 2;
    NSString *fixtures=[NSString stringWithUTF8String:argv[1]],*output=[NSString stringWithUTF8String:argv[2]];
    for(NSString *name in @[@"restore_background",@"restore_previous"]) {
        NSData *bytes=[NSData dataWithContentsOfFile:path(fixtures,[name stringByAppendingString:@".gif"])];
        CGImageSourceRef source=CGImageSourceCreateWithData((CFDataRef)bytes,NULL);
        check(source && CGImageSourceGetCount(source)==4,"animated GIF has four frames");
        CFDictionaryRef props=CGImageSourceCopyProperties(source,NULL);
        NSDictionary *gif=((NSDictionary *)props)[(id)kCGImagePropertyGIFDictionary];
        check([gif[(id)kCGImagePropertyGIFLoopCount]intValue]==2 && [gif[(id)kCGImagePropertyGIFHasGlobalColorMap]boolValue],"GIF loop and global palette metadata");
        if(props)CFRelease(props);
        CGImageRef retained=NULL;
        for(size_t index=0;index<4;++index) {
            CGImageRef frame=CGImageSourceCreateImageAtIndex(source,index,NULL);
            NSData *expected=[NSData dataWithContentsOfFile:path(fixtures,[NSString stringWithFormat:@"%@-%lu.rgba",name,(unsigned long)index])];
            check(frame && CGImageGetWidth(frame)==12 && CGImageGetHeight(frame)==8 && gifPixels(frame,expected),"GIF compositing matches independent decoder");
            CFDictionaryRef frameProps=CGImageSourceCopyPropertiesAtIndex(source,index,NULL);
            NSDictionary *frameGIF=((NSDictionary *)frameProps)[(id)kCGImagePropertyGIFDictionary];
            check([frameGIF[(id)kCGImagePropertyGIFDelayTime]doubleValue]>=.1 &&
                  [frameGIF[(id)kCGImagePropertyGIFUnclampedDelayTime]doubleValue]>=0,"GIF delays expose clamped and original values");
            if(frameProps)CFRelease(frameProps);
            if(index==0)retained=CGImageRetain(frame);
            CGImageRelease(frame);
        }
        CGImageRef rewind=CGImageSourceCreateImageAtIndex(source,1,NULL);
        check(gifPixels(rewind,[NSData dataWithContentsOfFile:path(fixtures,[name stringByAppendingString:@"-1.rgba"])]),"GIF backward seek reconstructs disposal state");
        CGImageRelease(rewind);
        check(!CGImageSourceCreateImageAtIndex(source,4,NULL),"out of range GIF index fails");
        if(source)CFRelease(source);
        check(gifPixels(retained,[NSData dataWithContentsOfFile:path(fixtures,[name stringByAppendingString:@"-0.rgba"])]),"GIF snapshot survives cache replacement and source release");
        CGImageRelease(retained);
        check(!CGImageSourceCreateWithData((CFDataRef)[bytes subdataWithRange:NSMakeRange(0,bytes.length-1)],NULL),"truncated GIF fails explicitly");
    }
    CGImageRef image=sampleImage(output);check(image!=NULL,"sample image creation");
    NSDictionary *properties=@{(id)kCGImagePropertyOrientation:@6,(id)kCGImagePropertyDPIWidth:@144,
        (id)kCGImagePropertyDPIHeight:@72,(id)kCGImagePropertyExifDictionary:@{@"ColorSpace":@1},
        (id)kCGImageDestinationLossyCompressionQuality:@.95};
    for(NSString *type in @[@"public.png",@"public.jpeg"]) {
        NSMutableData *data=[NSMutableData data];
        CGImageDestinationRef dest=CGImageDestinationCreateWithData((CFMutableDataRef)data,(CFStringRef)type,1,NULL);
        check(dest!=NULL,"PNG/JPEG destination creation");
        CGImageDestinationSetProperties(dest,(CFDictionaryRef)properties);
        CGImageDestinationAddImage(dest,image,NULL);
        check(CGImageDestinationFinalize(dest),"PNG/JPEG encoding succeeds");
        check(!CGImageDestinationFinalize(dest),"destination finalizes once");
        NSString *leaf=[type isEqual:@"public.png"]?@"encoded.png":@"encoded.jpg";
        if ([type isEqual:@"public.png"])
            checkDirectPNG(data, [NSData dataWithContentsOfFile:path(output, @"original.rgba")]);
        check([data writeToFile:path(output,leaf) atomically:NO],"encoded bytes saved for independent decoding");
        CGImageSourceRef source=CGImageSourceCreateWithData((CFDataRef)data,NULL);
        check(source && CGImageSourceGetCount(source)==1 && [(id)CGImageSourceGetType(source)isEqual:type],"encoder output decodes with the correct type");
        CGImageSourceRef stream = CGImageSourceCreateIncremental(NULL);
        check(stream && CGImageSourceGetStatus(stream) == kCGImageStatusReadingHeader &&
              CGImageSourceGetCount(stream) == 0, "incremental source starts empty");
        CGImageSourceUpdateData(stream, (CFDataRef)[data subdataWithRange:NSMakeRange(0, 4)], false);
        check(CGImageSourceGetStatus(stream) != kCGImageStatusComplete, "partial data does not complete the source");
        CGImageSourceUpdateData(stream, (CFDataRef)data, true);
        CGImageRef streamed = CGImageSourceCreateImageAtIndex(stream, 0, NULL);
        check(CGImageSourceGetStatus(stream) == kCGImageStatusComplete &&
              streamed && CGImageGetWidth(streamed) == 32 && CGImageGetHeight(streamed) == 24,
              "final data decodes on the original incremental source");
        CGImageSourceUpdateData(stream, (CFDataRef)[NSData data], true);
        check(CGImageSourceGetCount(stream) == 1, "final data cannot be replaced");
        CGImageRelease(streamed);
        if (stream) CFRelease(stream);
        CFDictionaryRef props=CGImageSourceCopyPropertiesAtIndex(source,0,NULL);
        NSDictionary *metadata=(NSDictionary *)props;
        check([metadata[(id)kCGImagePropertyOrientation]intValue]==6 &&
              fabs([metadata[(id)kCGImagePropertyDPIWidth]doubleValue]-144)<.03 &&
              fabs([metadata[(id)kCGImagePropertyDPIHeight]doubleValue]-72)<.03,"PNG/JPEG preserve orientation and resolution");
        check([metadata[(id)kCGImagePropertyExifDictionary][@"PixelXDimension"]intValue]==32 &&
              [metadata[(id)kCGImagePropertyExifDictionary][@"PixelYDimension"]intValue]==24,"EXIF encoded dimensions follow actual pixels");
        if(props)CFRelease(props);
        NSURL *url=[NSURL fileURLWithPath:path(output,[leaf stringByAppendingString:@".copy.png"])];
        CGImageDestinationRef copy=CGImageDestinationCreateWithURL((CFURLRef)url,(CFStringRef)@"public.png",1,NULL);
        CGImageDestinationAddImageFromSource(copy,source,0,(CFDictionaryRef)@{(id)kCGImagePropertyOrientation:NSNull.null});
        check(CGImageDestinationFinalize(copy),"AddImageFromSource encodes to file URL");
        CGImageSourceRef copied=CGImageSourceCreateWithURL((CFURLRef)url,NULL);
        CFDictionaryRef copiedProps=CGImageSourceCopyPropertiesAtIndex(copied,0,NULL);
        check(copied && !((NSDictionary *)copiedProps)[(id)kCGImagePropertyOrientation],"source metadata can be explicitly removed");
        if(copiedProps)CFRelease(copiedProps);if(copied)CFRelease(copied);if(copy)CFRelease(copy);
        if(source)CFRelease(source);if(dest)CFRelease(dest);
    }
    NSMutableData *unchanged=[NSMutableData dataWithBytes:"keep" length:4];
    CGImageDestinationRef bad=CGImageDestinationCreateWithData((CFMutableDataRef)unchanged,(CFStringRef)@"public.jpeg",1,NULL);
    CGImageDestinationAddImage(bad,image,(CFDictionaryRef)@{(id)kCGImageDestinationLossyCompressionQuality:@2});
    check(!CGImageDestinationFinalize(bad) && unchanged.length==4 && !memcmp(unchanged.bytes,"keep",4),"invalid encoding properties fail without modifying output");
    if(bad)CFRelease(bad);
    check(!CGImageDestinationCreateWithData((CFMutableDataRef)unchanged,(CFStringRef)@"public.png",0,NULL),"invalid destination image count fails");
    check(!CGImageDestinationCreateWithURL((CFURLRef)[NSURL URLWithString:@"https://example.invalid/output.png"],(CFStringRef)@"public.png",1,NULL),"unsupported URL scheme fails");
    CGImageRelease(image);
    printf("imageio_write_gif: %u checks, %u failures\n",checks,failures);return failures?1:0;
} }
