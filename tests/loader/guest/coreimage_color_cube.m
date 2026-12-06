/* SPDX-License-Identifier: MIT */
#import <CoreImage/CIFilterBuiltins.h>
#import <AVFoundation/AVFoundation.h>
#import <Metal/Metal.h>
#include <mine/half.h>
#include <math.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

#define CHECK(x) do { if (!(x)) { fprintf(stderr, "line %d: %s\n", __LINE__, #x); return 1; } } while (0)

static void tableValue(float r, float g, float b, float out[4]) {
    // Trilinear cross terms reveal a wrong axis order or use of nearest samples.
    out[0]=.1f+.2f*r*g+.1f*b;
    out[1]=.1f+.15f*g*b+.1f*r;
    out[2]=.05f+.2f*r*b+.1f*g;
    out[3]=.6f+.1f*r+.1f*g;
}
static NSMutableData *makeTable(void) {
    NSMutableData *data=[NSMutableData dataWithLength:3*3*3*4*sizeof(float)];
    float *cells=data.mutableBytes;
    for (unsigned b=0;b<3;++b) for (unsigned g=0;g<3;++g) for (unsigned r=0;r<3;++r)
        tableValue(r*.5f,g*.5f,b*.5f,cells+4*(b*9+g*3+r));
    return data;
}
static void halfPixel(uint16_t *target, float r, float g, float b, float a) {
    target[0]=mine_float_to_half(r*a);
    target[1]=mine_float_to_half(g*a);
    target[2]=mine_float_to_half(b*a);
    target[3]=mine_float_to_half(a);
}
static int compareHalf(const uint16_t *actual,float r,float g,float b,float alpha) {
    float expected[4];
    tableValue(r,g,b,expected);
    for (unsigned i=0;i<3;++i) expected[i]*=expected[3];
    for (unsigned i=0;i<4;++i)
        if (fabsf(mine_half_to_float(actual[i])-alpha*expected[i])>.0025f) return 0;
    return 1;
}
static int software(void) {
    CIContext *context=[CIContext contextWithOptions:@{kCIContextUseSoftwareRenderer:@YES,
        kCIContextWorkingColorSpace:NSNull.null,kCIContextOutputColorSpace:NSNull.null,
        kCIContextWorkingFormat:@(kCIFormatRGBAf)}];
    CHECK(context && context.workingFormat==kCIFormatRGBAf && kCIFormatRGBAf==2312);
    CIFilter<CIColorCube> *filter=[CIFilter colorCubeFilter];
    CHECK(filter && filter.cubeDimension==2 && filter.cubeData.length==128 && !filter.extrapolate);
    CHECK(![[CIFilter colorCubeWithColorSpaceFilter] valueForKey:@"inputExtrapolate"]);
    NSArray *filters=[CIFilter filterNamesInCategory:kCICategoryColorEffect];
    CHECK([filters containsObject:@"CIColorCube"] && [filters containsObject:@"CIColorCubeWithColorSpace"]);
    CHECK([filter.inputKeys containsObject:@"inputCubeData"] && !filter.outputImage);

    uint16_t source[4][4], result[4][4];
    halfPixel(source[0],.3f,.55f,.8f,.7f);
    halfPixel(source[1],1.25f,-.2f,.75f,1);
    halfPixel(source[2],1,1,1,0);
    halfPixel(source[3],1,0,0,1);
    CIImage *image=[CIImage imageWithBitmapData:[NSData dataWithBytes:source length:sizeof(source)]
        bytesPerRow:sizeof(source) size:CGSizeMake(4,1) format:kCIFormatRGBAh colorSpace:NULL];
    filter.inputImage=[image imageByApplyingTransform:CGAffineTransformMakeTranslation(10,-4)];
    filter.cubeDimension=3;
    NSMutableData *data=makeTable();
    filter.cubeData=data;
    CIImage *clamped=filter.outputImage;
    CHECK(clamped && CGRectEqualToRect(clamped.extent,CGRectMake(10,-4,4,1)));
    filter.extrapolate=YES;
    CIImage *extended=filter.outputImage;
    memset(data.mutableBytes,0,data.length);
    [context render:clamped toBitmap:result rowBytes:sizeof(result) bounds:clamped.extent
        format:kCIFormatRGBAh colorSpace:NULL];
    CHECK(compareHalf(result[0],.3f,.55f,.8f,.7f));
    CHECK(compareHalf(result[1],1,0,.75f,1));
    CHECK((result[2][0]|result[2][1]|result[2][2]|result[2][3])==0);
    CHECK(compareHalf(result[3],1,0,0,1));
    [context render:extended toBitmap:result rowBytes:sizeof(result) bounds:CGRectMake(11,-4,1,1)
        format:kCIFormatRGBAh colorSpace:NULL];
    CHECK(compareHalf(result[0],1.25f,-.2f,.75f,1));

    filter.cubeDimension=2.5f;
    CHECK(filter.outputImage==nil);
    [filter setValue:@128 forKey:@"inputCubeDimension"];
    CHECK(filter.cubeDimension==128 && filter.outputImage==nil);
    [filter setValue:nil forKey:@"inputCubeData"];
    CHECK(filter.outputImage==nil);
    [filter setDefaults];
    CHECK(filter.cubeDimension==2 && !filter.extrapolate && filter.outputImage);
    [context render:filter.outputImage toBitmap:result rowBytes:sizeof(result) bounds:CGRectMake(10,-4,1,1)
        format:kCIFormatRGBAh colorSpace:NULL];
    for (unsigned c=0;c<4;++c) CHECK(source[0][c]==result[0][c]);

    float constant[8][4];
    for (unsigned i=0;i<8;++i) {
        constant[i][0]=.2f;constant[i][1]=.3f;constant[i][2]=.4f;constant[i][3]=.8f;
    }
    filter.cubeData=[NSData dataWithBytes:constant length:sizeof(constant)];
    [context render:filter.outputImage toBitmap:result rowBytes:sizeof(result) bounds:CGRectMake(10,-4,1,1)
        format:kCIFormatRGBAh colorSpace:NULL];
    const float reference[]={.11200003f,.16909806f,.22400005f,.56000006f};
    for (unsigned c=0;c<4;++c) CHECK(fabsf(mine_half_to_float(result[0][c])-reference[c])<.0015f);

    for (unsigned i=0;i<8;++i) {
        constant[i][0]=(i&1) ? .9f : .1f;
        constant[i][3]=(i&1) ? .8f : .2f;
    }
    const float midpoint[]={.5f,.35f,.75f,1};
    filter.inputImage=[CIImage imageWithBitmapData:[NSData dataWithBytes:midpoint length:sizeof(midpoint)]
        bytesPerRow:sizeof(midpoint) size:CGSizeMake(1,1) format:kCIFormatRGBAf colorSpace:NULL];
    filter.cubeData=[NSData dataWithBytes:constant length:sizeof(constant)];
    float floatResult[4];
    [context render:filter.outputImage toBitmap:floatResult rowBytes:sizeof(floatResult) bounds:CGRectMake(0,0,1,1)
        format:kCIFormatRGBAf colorSpace:NULL];
    CHECK(fabsf(floatResult[0]-.25f)<1e-6f && fabsf(floatResult[0]-.25089484f)<.0015f);
    CHECK(fabsf(floatResult[3]-.5f)<1e-6f && fabsf(floatResult[3]-.49992678f)<.0015f);

    CIImage *infinite=[CIImage imageWithColor:[CIColor colorWithRed:.3 green:.55 blue:.8 alpha:.7]];
    filter.inputImage=infinite;
    filter.cubeData=makeTable();
    filter.cubeDimension=3;
    CHECK(CGRectIsInfinite(filter.outputImage.extent));
    [context render:filter.outputImage toBitmap:result rowBytes:sizeof(result) bounds:CGRectMake(5000,-5000,1,1)
        format:kCIFormatRGBAh colorSpace:NULL];
    CHECK(compareHalf(result[0],.3f,.55f,.8f,.7f));

    CGColorSpaceRef srgb=CGColorSpaceCreateWithName(kCGColorSpaceSRGB);
    CGColorSpaceRef linear=CGColorSpaceCreateWithName(kCGColorSpaceExtendedLinearSRGB);
    CHECK(srgb && linear);
    uint8_t mid[4]={128,128,128,255};
    image=[CIImage imageWithBitmapData:[NSData dataWithBytes:mid length:sizeof(mid)] bytesPerRow:4
        size:CGSizeMake(1,1) format:kCIFormatRGBA8 colorSpace:srgb];
    float identity[8][4];
    for (unsigned i=0;i<8;++i) {
        identity[i][0]=(i&1)!=0;identity[i][1]=(i&2)!=0;identity[i][2]=(i&4)!=0;identity[i][3]=1;
    }
    CIFilter *named=[CIFilter filterWithName:@"CIColorCubeWithColorSpace" withInputParameters:@{
        kCIInputImageKey:image,@"inputCubeData":[NSData dataWithBytes:identity length:sizeof(identity)],
        @"inputCubeDimension":@2,@"inputColorSpace":(id)linear}];
    CHECK(named.outputImage && named.outputImage.colorSpace==linear);
    CIContext *managed=[CIContext contextWithOptions:@{kCIContextUseSoftwareRenderer:@YES}];
    [managed render:named.outputImage toBitmap:result rowBytes:sizeof(result) bounds:image.extent
        format:kCIFormatRGBAh colorSpace:linear];
    CHECK(fabsf(mine_half_to_float(result[0][0])-.21586f)<.003f);
    [managed render:named.outputImage toBitmap:result rowBytes:sizeof(result) bounds:image.extent
        format:kCIFormatRGBA8 colorSpace:srgb];
    CHECK(memcmp(result,mid,4)==0);
    CIFilter *variadic = [CIFilter filterWithName:@"CIColorCubeWithColorSpace"
        keysAndValues:kCIInputImageKey, image, @"inputCubeDimension", @2,
        @"inputCubeData", [NSData dataWithBytes:identity length:sizeof(identity)],
        @"inputColorSpace", (id)linear, nil];
    CHECK(variadic.outputImage && variadic.outputImage.colorSpace == linear);
    [managed render:variadic.outputImage toBitmap:result rowBytes:sizeof(result) bounds:image.extent
        format:kCIFormatRGBA8 colorSpace:srgb];
    CHECK(memcmp(result, mid, 4) == 0);
    CGColorSpaceRelease(linear);CGColorSpaceRelease(srgb);
    puts("CoreImage color cube software passed");
    return 0;
}

enum { Width=96, Height=64 };

static int compareSurface(CIContext *renderer, CIContext *oracle, CIFilter *filter, CVPixelBufferRef output) {
    size_t width=CVPixelBufferGetWidth(output),height=CVPixelBufferGetHeight(output);
    size_t bytesPerRow=width*4;
    NSMutableData *expected=[NSMutableData dataWithLength:bytesPerRow*height];
    for (unsigned repeat=0;repeat<2;++repeat) {
        CIImage *cube=filter.outputImage;
        CHECK(cube);
        [renderer render:cube toCVPixelBuffer:output];
        if (!repeat) [oracle render:cube toBitmap:expected.mutableBytes rowBytes:bytesPerRow bounds:cube.extent
            format:kCIFormatBGRA8 colorSpace:NULL];
        CHECK(!CVPixelBufferLockBaseAddress(output,kCVPixelBufferLock_ReadOnly));
        const unsigned char *actual=CVPixelBufferGetBaseAddress(output);
        const size_t outStride=CVPixelBufferGetBytesPerRow(output);
        const unsigned char *reference=expected.bytes;
        for (size_t y=0;y<height;++y) for (size_t x=0;x<bytesPerRow;++x)
            CHECK(abs((int)actual[y*outStride+x]-reference[y*bytesPerRow+x])<=1);
        CVPixelBufferUnlockBaseAddress(output,kCVPixelBufferLock_ReadOnly);
    }
    return 0;
}

static int gpu(const char *video) {
    id<MTLDevice> device=MTLCreateSystemDefaultDevice();
    if (!device) return 77;
    [device release];
    CVPixelBufferRef input=NULL, output=NULL;
    CMSampleBufferRef sample=NULL;
    NSDictionary *attrs=@{(id)kCVPixelBufferIOSurfacePropertiesKey:@{}};
    if (video) {
        NSURL *url=[NSURL fileURLWithPath:[NSString stringWithUTF8String:video]];
        AVURLAsset *asset=[AVURLAsset URLAssetWithURL:url options:nil];
        AVAssetTrack *track=[asset tracksWithMediaType:AVMediaTypeVideo].firstObject;
        AVAssetReader *reader=[AVAssetReader assetReaderWithAsset:asset error:NULL];
        AVAssetReaderTrackOutput *source=[AVAssetReaderTrackOutput assetReaderTrackOutputWithTrack:track
            outputSettings:@{(id)kCVPixelBufferPixelFormatTypeKey:@(kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange),
                             (id)kCVPixelBufferMetalCompatibilityKey:@YES}];
        source.alwaysCopiesSampleData=NO;
        CHECK(track && [reader canAddOutput:source]);
        [reader addOutput:source];
        CHECK([reader startReading]);
        sample=[source copyNextSampleBuffer];
        input=CMSampleBufferGetImageBuffer(sample);
        CHECK(input && CVPixelBufferIsPlanar(input));
    } else {
        CHECK(!CVPixelBufferCreate(NULL,Width,Height,kCVPixelFormatType_32BGRA,(CFDictionaryRef)attrs,&input));
        CHECK(!CVPixelBufferLockBaseAddress(input,0));
        const size_t stride=CVPixelBufferGetBytesPerRow(input);
        unsigned char *bytes=CVPixelBufferGetBaseAddress(input);
        for (unsigned y=0;y<Height;++y) for (unsigned x=0;x<Width;++x) {
            unsigned char *pixel=bytes+y*stride+4*x;
            pixel[3]=128+(x+y)%128;
            pixel[0]=(x+y*3)%pixel[3];pixel[1]=(x*4+y)%pixel[3];pixel[2]=(x*2+y*5)%pixel[3];
        }
        CVPixelBufferUnlockBaseAddress(input,0);
    }
    size_t width=CVPixelBufferGetWidth(input),height=CVPixelBufferGetHeight(input);
    CHECK(!CVPixelBufferCreate(NULL,width,height,kCVPixelFormatType_32BGRA,(CFDictionaryRef)attrs,&output));
    CHECK(CVPixelBufferGetIOSurface(input) && CVPixelBufferGetIOSurface(output));
    CIImage *image=[CIImage imageWithCVPixelBuffer:input options:@{kCIImageColorSpace:NSNull.null}];
    CIFilter<CIColorCube> *filter=[CIFilter colorCubeFilter];
    filter.inputImage=image;filter.cubeDimension=3;filter.cubeData=[NSData dataWithData:makeTable()];
    CIContext *renderer=[CIContext contextWithOptions:@{kCIContextWorkingColorSpace:NSNull.null}];
    CIContext *oracle=[CIContext contextWithOptions:@{kCIContextWorkingColorSpace:NSNull.null,kCIContextUseSoftwareRenderer:@YES}];
    CHECK(!compareSurface(renderer,oracle,filter,output));
    CVPixelBufferRelease(output);
    if (sample) CFRelease(sample); else CVPixelBufferRelease(input);
    puts("CoreImage color cube IOSurface output passed");
    return 0;
}

int main(int argc,const char *argv[]) {
    @autoreleasepool {
        return argc>=2 && !strcmp(argv[1],"gpu") ? gpu(argc==3 ? argv[2] : NULL) : software();
    }
}
