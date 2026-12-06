// SPDX-License-Identifier: MIT
#import <AVFoundation/AVFoundation.h>
#include <stdio.h>
#include <stdlib.h>

#define CHECK(test) do { if (!(test)) { \
    fprintf(stderr,"Fragment writer line %d: %s\n",__LINE__,#test); exit(1); \
} } while (0)

enum { width=64, height=48, fps=20, rate=48000, framesPerSample=rate/fps, frameCount=38 };

static BOOL rejects(void (^change)(void)) {
    @try { change(); }
    @catch(NSException *failure) { return YES; }
    return NO;
}

static CMSampleBufferRef audioSample(CMAudioFormatDescriptionRef format,unsigned frame) {
    int16_t samples[framesPerSample*2];
    for(unsigned index=0;index<framesPerSample;index++) {
        unsigned offset=frame*framesPerSample+index;
        samples[2*index]=(int16_t)((offset*23)%12001-6000);
        samples[2*index+1]=(int16_t)(9000-(offset*41)%18001);
    }
    CMBlockBufferRef block=NULL;
    CHECK(!CMBlockBufferCreateWithMemoryBlock(NULL,NULL,sizeof(samples),NULL,NULL,0,sizeof(samples),0,&block));
    CHECK(!CMBlockBufferReplaceDataBytes(samples,block,0,sizeof(samples)));
    CMSampleTimingInfo timing={CMTimeMake(1,rate),CMTimeMake(frame,fps),kCMTimeInvalid};
    size_t sampleBytes=sizeof(int16_t)*2;
    CMSampleBufferRef sample=NULL;
    CHECK(!CMSampleBufferCreateReady(NULL,block,format,framesPerSample,1,&timing,1,&sampleBytes,&sample));
    CFRelease(block);
    return sample;
}

static void fillPicture(CVPixelBufferRef pixel,unsigned frame) {
    CHECK(!CVPixelBufferLockBaseAddress(pixel,0));
    uint8_t *luma=CVPixelBufferGetBaseAddressOfPlane(pixel,0);
    uint8_t *chroma=CVPixelBufferGetBaseAddressOfPlane(pixel,1);
    size_t yStride=CVPixelBufferGetBytesPerRowOfPlane(pixel,0),uvStride=CVPixelBufferGetBytesPerRowOfPlane(pixel,1);
    CHECK(luma && chroma && yStride>=2*width && uvStride>=2*width);
    for(unsigned row=0;row<height;row++) {
        uint16_t *y=(void *)(luma+row*yStride),*uv=(void *)(chroma+row*uvStride);
        for(unsigned column=0;column<width;column++) {
            y[column]=(150+frame*12+(column>=width/2?200:0))<<6;
            uv[column]=(column&1?580:430)<<6;
        }
    }
    CHECK(!CVPixelBufferUnlockBaseAddress(pixel,0));
}

static void verifyLengths(AVAssetWriter *writer) {
    CHECK(!CMTIME_IS_VALID(writer.movieFragmentInterval) && !CMTIME_IS_VALID(writer.initialMovieFragmentInterval));
    const CMTime invalid[]={kCMTimeZero,CMTimeMake(-1,4),kCMTimeIndefinite,kCMTimePositiveInfinity,
                            CMTimeMakeWithEpoch(1,4,1),CMTimeMake(1,2000000000)};
    for(size_t i=0;i<sizeof(invalid)/sizeof(*invalid);i++) {
        CMTime value=invalid[i];
        CHECK(rejects(^{writer.movieFragmentInterval=value;}));
        CHECK(rejects(^{writer.initialMovieFragmentInterval=value;}));
    }
    CHECK(!CMTIME_IS_VALID(writer.movieFragmentInterval) && !CMTIME_IS_VALID(writer.initialMovieFragmentInterval));
}

int main(int argc,char **argv) {
    CHECK(argc==2 || argc==5);
    @autoreleasepool {
        NSURL *url=[NSURL fileURLWithPath:[NSString stringWithUTF8String:argv[1]]];
        NSError *error=nil;
        AVAssetWriter *writer=[AVAssetWriter assetWriterWithURL:url fileType:AVFileTypeQuickTimeMovie error:&error];
        CHECK(writer && !error);
        NSMutableDictionary *aacSettings = [@{
            AVFormatIDKey: @(kAudioFormatMPEG4AAC), AVSampleRateKey: @48000,
            AVNumberOfChannelsKey: @2, AVEncoderBitRateKey: @128000,
        } mutableCopy];
        if ([writer canApplyOutputSettings:aacSettings forMediaType:AVMediaTypeAudio]) {
            aacSettings[AVEncoderBitRatePerChannelKey] = @64000;
            CHECK(![writer canApplyOutputSettings:aacSettings forMediaType:AVMediaTypeAudio]);
            [aacSettings removeObjectForKey:AVEncoderBitRateKey];
            CHECK([writer canApplyOutputSettings:aacSettings forMediaType:AVMediaTypeAudio]);
            aacSettings[AVEncoderBitRatePerChannelKey] = @64000.5;
            CHECK(![writer canApplyOutputSettings:aacSettings forMediaType:AVMediaTypeAudio]);
            aacSettings[AVEncoderBitRatePerChannelKey] = @300000;
            CHECK(![writer canApplyOutputSettings:aacSettings forMediaType:AVMediaTypeAudio]);
            if (argc == 2) {
                aacSettings[AVEncoderBitRatePerChannelKey] = @64000;
                AVAssetWriterInput *audio = [AVAssetWriterInput assetWriterInputWithMediaType:AVMediaTypeAudio
                                                                             outputSettings:aacSettings];
                CHECK([writer canAddInput:audio]);
                [writer addInput:audio];
                CHECK([writer startWriting]);
                [writer cancelWriting];
            }
        } else if (argc == 2) {
            [aacSettings release];
            return 77;
        }
        [aacSettings release];
        if (argc == 2) {
            puts("asset writer: per-channel AAC bit rate supported");
            return 0;
        }
        verifyLengths(writer);
        int interval=atoi(argv[2]),initial=atoi(argv[3]);
        CMTime steady=interval?CMTimeMake(interval,1000):kCMTimeInvalid;
        CMTime first=initial?CMTimeMake(initial,1000):kCMTimeInvalid;
        writer.movieFragmentInterval=CMTimeMake(1,2);
        writer.movieFragmentInterval=steady;
        writer.initialMovieFragmentInterval=first;
        CHECK(CMTimeCompare(writer.movieFragmentInterval,steady)==0 &&
              CMTimeCompare(writer.initialMovieFragmentInterval,first)==0);

        NSDictionary *videoSettings=@{
            AVVideoCodecKey:AVVideoCodecTypeAppleProRes422HQ,AVVideoWidthKey:@(width),AVVideoHeightKey:@(height),
            AVVideoCompressionPropertiesKey:@{AVVideoExpectedSourceFrameRateKey:@(fps)},
        };
        NSDictionary *audioSettings=@{AVFormatIDKey:@(kAudioFormatLinearPCM),AVSampleRateKey:@(rate),
                                      AVNumberOfChannelsKey:@2,AVLinearPCMBitDepthKey:@16};
        AVAssetWriterInput *video=[AVAssetWriterInput assetWriterInputWithMediaType:AVMediaTypeVideo outputSettings:videoSettings];
        AVAssetWriterInput *audio=[AVAssetWriterInput assetWriterInputWithMediaType:AVMediaTypeAudio outputSettings:audioSettings];
        const OSType pixels=kCVPixelFormatType_422YpCbCr10BiPlanarVideoRange;
        AVAssetWriterInputPixelBufferAdaptor *adaptor=[AVAssetWriterInputPixelBufferAdaptor
            assetWriterInputPixelBufferAdaptorWithAssetWriterInput:video sourcePixelBufferAttributes:@{
                (id)kCVPixelBufferPixelFormatTypeKey:@(pixels), (id)kCVPixelBufferWidthKey:@(width),
                (id)kCVPixelBufferHeightKey:@(height),
            }];
        CHECK(adaptor && [writer canAddInput:video]);[writer addInput:video];
        CHECK([writer canAddInput:audio]);[writer addInput:audio];
        if(![writer startWriting])fprintf(stderr,"Writer start: %s\n",writer.error.description.UTF8String ?: "unknown");
        CHECK(writer.status==AVAssetWriterStatusWriting);
        CHECK(rejects(^{writer.movieFragmentInterval=CMTimeMake(1,2);}));
        CHECK(rejects(^{writer.initialMovieFragmentInterval=CMTimeMake(1,2);}));
        [writer startSessionAtSourceTime:kCMTimeZero];

        CVPixelBufferRef pixel=NULL;
        CHECK(!CVPixelBufferCreate(NULL,width,height,pixels,NULL,&pixel));
        AudioStreamBasicDescription asbd={rate,kAudioFormatLinearPCM,kAudioFormatFlagIsSignedInteger|kAudioFormatFlagIsPacked,
                                          4,1,4,2,16,0};
        CMAudioFormatDescriptionRef format=NULL;
        CHECK(!CMAudioFormatDescriptionCreate(NULL,&asbd,0,NULL,0,NULL,NULL,&format));
        for(unsigned frame=0;frame<frameCount;frame++) @autoreleasepool {
            fillPicture(pixel,frame);
            if(![adaptor appendPixelBuffer:pixel withPresentationTime:CMTimeMake(frame,fps)]) {
                fprintf(stderr,"Video append %u: %s\n",frame,writer.error.description.UTF8String ?: "unknown");
                CHECK(NO);
            }
            CMSampleBufferRef sample=audioSample(format,frame);
            if(![audio appendSampleBuffer:sample]) {
                fprintf(stderr,"Audio append %u: %s\n",frame,writer.error.description.UTF8String ?: "unknown");
                CHECK(NO);
            }
            CFRelease(sample);
        }
        CFRelease(format);
        CVPixelBufferRelease(pixel);
        if(atoi(argv[4])) {
            CHECK(writer.status==AVAssetWriterStatusWriting);
            puts("ACTIVE");fflush(stdout);
            CHECK(getchar()=='F');
        }
        [video markAsFinished];[audio markAsFinished];
        CHECK([writer finishWriting] && writer.status==AVAssetWriterStatusCompleted);
        puts("FINISHED");fflush(stdout);
    }
    return 0;
}
