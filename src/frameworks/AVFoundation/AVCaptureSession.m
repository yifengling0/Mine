/* SPDX-License-Identifier: MIT -- native screen, audio and camera capture sessions. */
#import "MineAVScreenCaptureInternal.h"
#import "MineAVCaptureColor.h"
#include <dispatch/dispatch.h>
#import <mine/media_private.h>

@interface MineCaptureRun : NSObject {
@public
    void *screen, *camera, *audio;
    AVCaptureScreenInput *screenInput;
    AVCaptureDeviceInput *cameraInput, *audioInput;
    NSArray<AVCaptureOutput *> *outputs, *videoOutputs, *audioOutputs;
    BOOL hasPreview;
    mine_capture_video_format cameraFormat;
    mine_capture_audio_format audioFormat;
    CMTime minimumVideoDuration;
    __weak AVCaptureSession *session;
    NSCondition *condition;
    NSUInteger workers;
    BOOL done, stopRequested, started;
    NSError *failure;
}
@end
@implementation MineCaptureRun
- (instancetype)init {
    if ((self=[super init])) condition=[NSCondition new];
    return self;
}
- (void)dealloc {
    [screenInput release];[cameraInput release];[audioInput release];
    [outputs release];[videoOutputs release];[audioOutputs release];
    [condition release];[failure release];
    [super dealloc];
}
@end

@interface AVCaptureSession (MineRun)
- (void)mineRunWillEnd:(MineCaptureRun *)run;
- (void)mineRunEnded:(MineCaptureRun *)run;
- (void)mineDeliverToPreviews:(CMSampleBufferRef)sample;
- (void)mineStopPreviews;
@end

@interface AVCaptureFileOutput (MineRunFailure)
- (void)mineStopDeliveryWithError:(NSError *)error;
@end

// The caller holds the run lock. Provider stops only signal their readers;
// all handles remain owned by the run until every producer has retired.
static void requestStop(MineCaptureRun *run) {
    if (!run->stopRequested) {
        run->stopRequested=YES;
        if (run->audio) mine_host_capture_audio_stop(run->audio);
        if (run->screen) mine_host_capture_screen_stop(run->screen);
    }
}

static BOOL stopped(MineCaptureRun *run) {
    @synchronized(run) { return run->stopRequested; }
}

static NSError *screenError(int status,void *native) {
    char text[512]={0};if(native)mine_host_capture_screen_error(native,text,sizeof(text));
    NSString *message=text[0]?[NSString stringWithUTF8String:text]:status==MINE_SCREEN_CANCELLED?@"Screen capture was cancelled.":@"The capture source could not produce the requested media.";
    return [NSError errorWithDomain:AVFoundationErrorDomain code:status==MINE_SCREEN_CANCELLED?-11847:status==MINE_CAPTURE_PERMISSION?-11852:-11800 userInfo:@{NSLocalizedDescriptionKey:message}];
}
static void finishRun(MineCaptureRun *run) {
    AVCaptureSession *session=[run->session retain];
    // Close capture admission before cancelling requests queued for the next frame.
    [session mineRunWillEnd:run];
    void *screen, *camera, *audio;
    @synchronized(run) {
        screen=run->screen;run->screen=NULL;
        camera=run->camera;run->camera=NULL;
        audio=run->audio;run->audio=NULL;
    }
    if (screen) mine_host_capture_screen_close(screen);
    if (camera) mine_host_capture_video_stream_close(camera);
    if (audio) mine_host_capture_audio_close(audio);
    for (AVCaptureOutput *output in run->outputs) {
        if (run->failure && [output isKindOfClass:AVCaptureFileOutput.class])
            [(AVCaptureFileOutput *)output mineStopDeliveryWithError:run->failure];
        else
            [output mineStopDelivery];
    }
    [session mineStopPreviews];
    [session mineRunEnded:run];
    [run->condition lock];run->done=YES;[run->condition broadcast];[run->condition unlock];
    [session release];
}

static void retireWorker(MineCaptureRun *run,NSError *failure) {
    BOOL last;
    @synchronized(run) {
        if (failure && !run->stopRequested) {
            run->failure=[failure retain];
            requestStop(run);
        }
        last=!--run->workers;
    }
    if (last) finishRun(run);
}

static int deliverVideo(MineCaptureRun *run,CVPixelBufferRef image,CMSampleTimingInfo timing) {
    CMVideoFormatDescriptionRef format=NULL;
    CMSampleBufferRef sample=NULL;
    int status=MINE_CAPTURE_OK;
    @try {
        if (CMVideoFormatDescriptionCreateForImageBuffer(NULL,image,&format) ||
            CMSampleBufferCreateReadyWithImageBuffer(NULL,image,format,&timing,&sample))
            return MINE_CAPTURE_MEMORY;
        for (AVCaptureOutput *output in run->videoOutputs)
            if (![output mineDeliver:sample]) status=MINE_CAPTURE_IO;
        [run->session mineDeliverToPreviews:sample];
    } @finally {
        if (sample) CFRelease(sample);
        if (format) CFRelease(format);
    }
    return status;
}

static void captureFrames(MineCaptureRun *run) {
    @autoreleasepool {
        NSError *error=nil;void *native=run->screen;
        @try {
            while(!stopped(run)){@autoreleasepool{
                mine_screen_frame frame={0};int status=mine_host_capture_screen_next(native,200,&frame);
                if(status==MINE_SCREEN_TIMEOUT)continue;
                if(status){if(!stopped(run))error=[screenError(status,native)retain];break;}
                CVPixelBufferRef image=NULL;
                @try {
                    if(stopped(run))break;
                    [run->screenInput mineUpdateWidth:frame.source_width height:frame.source_height];
                    if(frame.memory_type==MINE_SCREEN_MEMORY_DMABUF){
                        mine_decode_image backing={0};int gpu=mine_host_capture_screen_frame_image(frame.token,&backing);
                        if(!gpu){image=mine_cv_pixel_from_decode_image(&backing,NULL);if(!image){mine_decode_image_release(backing.frame);status=MINE_CAPTURE_MEMORY;}}
                        else if(gpu!=MINE_CAPTURE_UNSUPPORTED && gpu!=MINE_DECODE_UNAVAILABLE)status=gpu;
                    }
                    BOOL mapped=NO;
                    if(!status&&!image){
                        if(CVPixelBufferCreate(NULL,frame.width,frame.height,frame.pixel_format,NULL,&image) || CVPixelBufferLockBaseAddress(image,0))status=MINE_CAPTURE_MEMORY;
                        else mapped=YES;
                    }
                    if(!status&&mapped) {
                        mine_screen_destination planes[3]={0};size_t count=CVPixelBufferGetPlaneCount(image);
                        if(!count)planes[0]=(mine_screen_destination){CVPixelBufferGetBaseAddress(image),CVPixelBufferGetBytesPerRow(image),CVPixelBufferGetDataSize(image)};
                        else for(size_t i=0;i<count && i<3;++i)planes[i]=(mine_screen_destination){CVPixelBufferGetBaseAddressOfPlane(image,i),CVPixelBufferGetBytesPerRowOfPlane(image,i),CVPixelBufferGetBytesPerRowOfPlane(image,i)*CVPixelBufferGetHeightOfPlane(image,i)};
                        status=mine_host_capture_screen_frame_copy(frame.token,planes);CVPixelBufferUnlockBaseAddress(image,0);
                    }
                    if(!status) {
                        CVBufferSetAttachment(image,kCVImageBufferColorPrimariesKey,kCVImageBufferColorPrimaries_ITU_R_709_2,kCVAttachmentMode_ShouldPropagate);
                        CVBufferSetAttachment(image,kCVImageBufferTransferFunctionKey,kCVImageBufferTransferFunction_sRGB,kCVAttachmentMode_ShouldPropagate);
                        if(frame.pixel_format!=kCVPixelFormatType_32BGRA)CVBufferSetAttachment(image,kCVImageBufferYCbCrMatrixKey,kCVImageBufferYCbCrMatrix_ITU_R_709_2,kCVAttachmentMode_ShouldPropagate);
                        CMSampleTimingInfo timing={frame.duration_nanoseconds>0?CMTimeMake(frame.duration_nanoseconds,1000000000):kCMTimeInvalid,CMTimeMake(frame.pts_nanoseconds,1000000000),kCMTimeInvalid};
                        status=deliverVideo(run,image,timing);
                    }
                } @finally {if(image)CVPixelBufferRelease(image);mine_host_capture_screen_frame_release(frame.token);}
                if(status){error=[screenError(status,native)retain];break;}
            }}
        } @finally {
            retireWorker(run,error);[error release];
        }
    }
}

static void captureCamera(MineCaptureRun *run) {
    @autoreleasepool {
        mine_capture_video_format format=run->cameraFormat;
        CMTime minimum=run->minimumVideoDuration;
        CMTime duration=format.min_duration_numerator && format.min_duration_denominator &&
            format.min_duration_denominator<=INT32_MAX?
            CMTimeMake(format.min_duration_numerator,format.min_duration_denominator):kCMTimeInvalid;
        if (CMTIME_IS_VALID(minimum) &&
            (!CMTIME_IS_VALID(duration) || CMTimeCompare(minimum,duration)>0)) duration=minimum;
        CMTime last=kCMTimeInvalid;
        CVPixelBufferRef image=NULL;
        int status=MINE_CAPTURE_OK;
        @try {
            while (!stopped(run)) @autoreleasepool {
                if ((!image && CVPixelBufferCreate(NULL,format.width,format.height,format.pixel_format,NULL,&image)) ||
                    CVPixelBufferLockBaseAddress(image,0)) { status=MINE_CAPTURE_MEMORY;break; }
                int64_t timestamp=0;
                status=mine_host_capture_video_stream_read(run->camera,CVPixelBufferGetBaseAddress(image),
                    (uint32_t)CVPixelBufferGetBytesPerRow(image),CVPixelBufferGetDataSize(image),&timestamp);
                CVPixelBufferUnlockBaseAddress(image,0);
                if (status==MINE_CAPTURE_TIMEOUT) continue;
                if (status || stopped(run)) break;
                if (timestamp<=0) continue;
                CMTime pts=CMTimeMake(timestamp,1000000000);
                if (CMTIME_IS_VALID(last) && (CMTimeCompare(pts,last)<=0 ||
                    (CMTIME_IS_VALID(minimum) && CMTimeCompare(CMTimeSubtract(pts,last),minimum)<0))) continue;
                MineAVCaptureAttachCameraColor(image,&format);
                status=deliverVideo(run,image,(CMSampleTimingInfo){duration,pts,kCMTimeInvalid});
                if (status) break;
                last=pts;
                CVPixelBufferRelease(image); image=NULL;
            }
        } @finally {
            if (image) CVPixelBufferRelease(image);
            NSError *error=nil;
            if (status && status!=MINE_CAPTURE_TIMEOUT && !stopped(run))
                error=MineCaptureError(status,run->cameraInput.device,@"Read camera capture");
            retireWorker(run,error);
        }
    }
}
static void captureAudio(MineCaptureRun *run) {
    @autoreleasepool {
        mine_capture_audio_format audio=run->audioFormat;
        AVCaptureDevice *device=run->audioInput.device;
        NSError *error=nil;
        NSMutableData *bytes=[NSMutableData dataWithLength:65536];
        uint32_t frameBytes=audio.channels*(audio.bits/8);
        uint32_t flags=kAudioFormatFlagIsPacked|(audio.floating_point?kAudioFormatFlagIsFloat:kAudioFormatFlagIsSignedInteger);
        AudioStreamBasicDescription asbd={audio.rate,kAudioFormatLinearPCM,flags,frameBytes,1,frameBytes,audio.channels,audio.bits,0};
        CMAudioFormatDescriptionRef format=NULL;
        @try {
            if (CMAudioFormatDescriptionCreate(NULL,&asbd,0,NULL,0,NULL,NULL,&format))
                error=[MineCaptureError(MINE_CAPTURE_MEMORY,device,@"Configure audio capture") retain];
            while (!error && !stopped(run)) @autoreleasepool {
                mine_capture_audio_packet packet={0};
                int status=mine_host_capture_audio_read(run->audio,bytes.mutableBytes,(uint32_t)bytes.length,200,&packet);
                if (status==MINE_CAPTURE_TIMEOUT) continue;
                if (stopped(run)) break;
                if (status) {
                    error=[MineCaptureError(status,device,@"Read audio capture") retain];
                    break;
                }
                CMBlockBufferRef block=NULL;
                CMSampleBufferRef sample=NULL;
                @try {
                    if (!packet.frames || packet.bytes!=(uint64_t)packet.frames*frameBytes ||
                        packet.bytes>bytes.length || packet.pts_nanoseconds<=0) status=MINE_CAPTURE_INVALID;
                    if (!status) status=CMBlockBufferCreateWithMemoryBlock(NULL,NULL,packet.bytes,NULL,NULL,0,packet.bytes,0,&block);
                    if (!status) status=CMBlockBufferReplaceDataBytes(bytes.bytes,block,0,packet.bytes);
                    CMSampleTimingInfo timing={CMTimeMake(1,audio.rate),CMTimeMake(packet.pts_nanoseconds,1000000000),kCMTimeInvalid};
                    size_t size=frameBytes;
                    if (!status) status=CMSampleBufferCreateReady(NULL,block,format,packet.frames,1,&timing,1,&size,&sample);
                    if (!status) for (AVCaptureOutput *output in run->audioOutputs)
                        if (![output mineDeliver:sample]) status=MINE_CAPTURE_IO;
                } @finally {
                    if (sample) CFRelease(sample);
                    if (block) CFRelease(block);
                }
                if (status) error=[MineCaptureError(MINE_CAPTURE_IO,device,@"Deliver audio capture") retain];
            }
        } @finally {
            if (format) CFRelease(format);
            retireWorker(run,error);
            [error release];
        }
    }
}

static BOOL presetSize(NSString *preset,uint32_t *width,uint32_t *height) {
    if([preset isEqual:AVCaptureSessionPresetPhoto] || [preset isEqual:AVCaptureSessionPresetHigh]){*width=*height=0;return YES;}
    if([preset isEqual:AVCaptureSessionPresetLow]){*width=320;*height=240;return YES;}
    if([preset isEqual:AVCaptureSessionPresetMedium] || [preset isEqual:AVCaptureSessionPreset640x480]){*width=640;*height=480;return YES;}
    if([preset isEqual:AVCaptureSessionPreset352x288]){*width=352;*height=288;return YES;}
    if([preset isEqual:AVCaptureSessionPreset320x240]){*width=320;*height=240;return YES;}
    if([preset isEqual:AVCaptureSessionPreset960x540]){*width=960;*height=540;return YES;}
    if([preset isEqual:AVCaptureSessionPreset1280x720] || [preset isEqual:AVCaptureSessionPresetiFrame1280x720]){*width=1280;*height=720;return YES;}
    if([preset isEqual:AVCaptureSessionPresetiFrame960x540]){*width=960;*height=540;return YES;}
    return NO;
}
static AVCaptureDeviceInput *cameraInput(AVCaptureInput *input) {
    if (![input isKindOfClass:AVCaptureDeviceInput.class]) return nil;
    AVCaptureDeviceInput *device=(id)input;
    return device.mineVideoIdentifier?device:nil;
}

static AVCaptureInput *videoSource(NSArray<AVCaptureInput *> *inputs) {
    for (AVCaptureInput *input in inputs)
        if ([input isKindOfClass:AVCaptureScreenInput.class] || cameraInput(input)) return input;
    return nil;
}

static AVCaptureDeviceInput *audioSource(NSArray<AVCaptureInput *> *inputs) {
    for (AVCaptureInput *input in inputs)
        if ([input isKindOfClass:AVCaptureDeviceInput.class] && [(AVCaptureDeviceInput *)input mineAudioIdentifier])
            return (AVCaptureDeviceInput *)input;
    return nil;
}

static BOOL deviceDataOutput(AVCaptureOutput *output) {
    return [output isKindOfClass:AVCaptureVideoDataOutput.class] ||
        [output isKindOfClass:AVCaptureAudioDataOutput.class] ||
        [output isKindOfClass:AVCaptureAudioPreviewOutput.class] ||
        [output isKindOfClass:AVCaptureMovieFileOutput.class];
}

static BOOL cameraPreset(NSString *preset,const mine_capture_video_format *format) {
    uint32_t width=0,height=0;
    return ![preset isEqual:AVCaptureSessionPresetPhoto] && presetSize(preset,&width,&height) &&
        (!width || (width==format->width && height==format->height));
}

static NSArray<AVCaptureOutput *> *connectedOutputs(NSArray<AVCaptureOutput *> *outputs,
        AVCaptureInput *input, AVMediaType type) {
    NSMutableArray *selected=[NSMutableArray array];
    if (input) for (AVCaptureOutput *output in outputs)
        if ([output connectionWithMediaType:type].inputPorts.firstObject.input==input)
            [selected addObject:output];
    return selected;
}

static NSError *prepareScreen(MineCaptureRun *run,NSString *preset) {
    if (!run->videoOutputs.count && !run->hasPreview) return screenError(MINE_CAPTURE_INVALID,NULL);
    mine_screen_request request={0};
    NSError *error=nil;
    void *native=NULL;
    int status=mine_host_capture_screen_create(&native);
    @synchronized(run) { run->screen=native; }
    if (stopped(run)) return nil;
    if (!status && ![run->screenInput mineRequest:&request error:&error]) status=MINE_CAPTURE_UNSUPPORTED;
    if (!status) {
        presetSize(preset,&request.output_width,&request.output_height);
        request.pixel_format=kCVPixelFormatType_32BGRA;request.discards_late=YES;
        for (AVCaptureOutput *output in run->videoOutputs)
            if ([output isKindOfClass:AVCaptureVideoDataOutput.class] &&
                ![(AVCaptureVideoDataOutput *)output mineApplyToRequest:&request])
                status=MINE_CAPTURE_UNSUPPORTED;
    }
    if (!status) {
        uint32_t modes=0;
        status=mine_host_capture_screen_available(&modes);
        if (!status && !(modes & (request.captures_cursor ? 2 : 1))) status=MINE_CAPTURE_UNSUPPORTED;
    }
    if (!status && !stopped(run)) status=mine_host_capture_screen_start(native,&request);
    return status ? error ?: screenError(status,native) : nil;
}

static NSError *prepareDevices(MineCaptureRun *run,NSString *preset) {
    AVCaptureDeviceInput *camera=run->videoOutputs.count || run->hasPreview ? run->cameraInput : nil;
    AVCaptureDeviceInput *audio=run->audioOutputs.count ? run->audioInput : nil;
    if (!camera && !audio) return screenError(MINE_CAPTURE_INVALID,NULL);
    AVCaptureVideoDataOutput *videoOutput=nil;
    for (AVCaptureOutput *output in run->videoOutputs)
        if ([output isKindOfClass:AVCaptureVideoDataOutput.class]) {
            videoOutput=(AVCaptureVideoDataOutput *)output;
            break;
        }

    run->audioFormat=(mine_capture_audio_format){44100,2,32,1};
    for (AVCaptureOutput *output in run->audioOutputs)
        if ([output isKindOfClass:AVCaptureAudioDataOutput.class] &&
            ![(AVCaptureAudioDataOutput *)output mineAudioFormat:&run->audioFormat])
            return MineCaptureError(MINE_CAPTURE_UNSUPPORTED,audio.device,@"Configure audio capture output");

    run->minimumVideoDuration=kCMTimeInvalid;
    if (camera) {
        int status=[camera mineProbeVideo:&run->cameraFormat];
        if (!status && (!cameraPreset(preset,&run->cameraFormat) ||
            (videoOutput && ![videoOutput mineAcceptCameraFormat:&run->cameraFormat minimum:&run->minimumVideoDuration])))
            status=MINE_CAPTURE_UNSUPPORTED;
        if (status) return MineCaptureError(status,camera.device,@"Configure camera capture output");
    }
    if (audio && !stopped(run)) {
        void *native=NULL;
        int status=mine_host_capture_audio_open(audio.mineAudioIdentifier.UTF8String,&run->audioFormat,&native);
        @synchronized(run) { run->audio=native; }
        if (status) return MineCaptureError(status,audio.device,@"Start audio capture");
    }
    if (camera && !stopped(run)) {
        void *native=NULL;
        int status=mine_host_capture_video_stream_start(camera.mineVideoIdentifier.UTF8String,&native,&run->cameraFormat);
        @synchronized(run) { run->camera=native; }
        if (!status && (!cameraPreset(preset,&run->cameraFormat) ||
            (videoOutput && ![videoOutput mineAcceptCameraFormat:&run->cameraFormat minimum:&run->minimumVideoDuration])))
            status=MINE_CAPTURE_UNSUPPORTED;
        if (status) return MineCaptureError(status,camera.device,@"Start camera capture");
    }
    return nil;
}

static AVCaptureInput *previewInput(AVCaptureInput *source) {
    if ([source isKindOfClass:AVCaptureScreenInput.class]) return source;
    AVCaptureDeviceInput *camera=cameraInput(source);
    mine_capture_video_format format={0};
    if (!camera || [camera mineProbeVideo:&format]) return nil;
    return format.pixel_format==kCVPixelFormatType_32BGRA ||
        format.pixel_format==kCVPixelFormatType_422YpCbCr8 ? source : nil;
}
@implementation AVCaptureSession {
    NSMutableArray<AVCaptureInput *> *_inputs;
    NSMutableArray<AVCaptureOutput *> *_outputs;
    NSHashTable<AVCaptureVideoPreviewLayer *> *_previews;
    NSString *_preset;
    MineCaptureRun *_run;
    BOOL _running;
    NSUInteger _configurationDepth;
    dispatch_queue_t _events;
}
- (instancetype)init {
    if((self=[super init])) {
        _preset=[AVCaptureSessionPresetHigh copy];_inputs=[NSMutableArray new];_outputs=[NSMutableArray new];
        _previews=[[NSHashTable weakObjectsHashTable] retain];
        _events=dispatch_queue_create("Mine capture session events",DISPATCH_QUEUE_SERIAL);
    }
    return self;
}
- (BOOL)mineConfigurationAllowed{@synchronized(self){return !_run;}}
- (void)mineRequireConfiguration{if(_run)MineAVCaptureRaise(NSGenericException,[NSString stringWithFormat:@"Stop capture before changing session configuration."]);}
- (BOOL)isRunning{@synchronized(self){return _running;}}
- (BOOL)isInterrupted{return NO;}
- (CMClockRef)synchronizationClock {
    @synchronized(self) {
        return _running && (_run->cameraInput || _run->audioInput) ? CMClockGetHostTimeClock() : NULL;
    }
}
- (CMClockRef)masterClock { return self.synchronizationClock; }
- (NSString *)sessionPreset{@synchronized(self){return [[_preset retain]autorelease];}}
- (BOOL)canSetSessionPreset:(NSString *)preset {
    AVCaptureDeviceInput *camera;
    @synchronized(self) { camera=[[cameraInput(videoSource(_inputs)) retain] autorelease]; }
    if (!camera) { uint32_t w,h;return presetSize(preset,&w,&h); }
    mine_capture_video_format format={0};
    return ![camera mineProbeVideo:&format] && cameraPreset(preset,&format);
}
- (void)setSessionPreset:(NSString *)preset {
    if(![self canSetSessionPreset:preset])MineAVCaptureRaise(NSInvalidArgumentException,[NSString stringWithFormat:@"Unsupported capture preset: %@",preset]);
    @synchronized(self){[self mineRequireConfiguration];NSString *copy=[preset copy];[_preset release];_preset=copy;}
}
- (NSArray *)inputs { @synchronized(self) { return [[_inputs copy] autorelease]; } }
- (NSArray *)outputs { @synchronized(self) { return [[_outputs copy] autorelease]; } }
- (NSArray *)minePreviews { @synchronized(self) { return _previews.allObjects; } }
- (NSArray *)connections {
    NSMutableArray *connections=[NSMutableArray array];
    for (AVCaptureOutput *output in self.outputs) [connections addObjectsFromArray:output.connections];
    for (AVCaptureVideoPreviewLayer *layer in self.minePreviews)
        if (layer.connection) [connections addObject:layer.connection];
    return [[connections copy] autorelease];
}
- (BOOL)canAddInput:(AVCaptureInput *)input {
    @synchronized(self) {
        if (_run) return NO;
        AVCaptureInput *video=videoSource(_inputs);
        if ([input isKindOfClass:AVCaptureScreenInput.class]) return _inputs.count==0;
        if ([video isKindOfClass:AVCaptureScreenInput.class]) return NO;
        if (![input isKindOfClass:AVCaptureDeviceInput.class]) return NO;
        AVCaptureDeviceInput *device=(id)input;
        if (device.mineAudioIdentifier) return !audioSource(_inputs);
        if (video) return NO;
        for (AVCaptureOutput *output in _outputs)
            if (!deviceDataOutput(output)) return NO;
        mine_capture_video_format format={0};
        return device.mineVideoIdentifier && ![device mineProbeVideo:&format] && cameraPreset(_preset,&format);
    }
}
- (BOOL)canAddOutput:(AVCaptureOutput *)output {
    if (![output isKindOfClass:AVCaptureOutput.class] || !output.mineMediaTypes.count || output.connections.count) return NO;
    @synchronized(self) {
        if (_run || [_outputs containsObject:output]) return NO;
        if (cameraInput(videoSource(_inputs)) && !deviceDataOutput(output)) return NO;
        for (AVCaptureOutput *existing in _outputs)
            if (([output isKindOfClass:AVCaptureVideoDataOutput.class] && [existing isKindOfClass:AVCaptureVideoDataOutput.class]) ||
                ([output isKindOfClass:AVCaptureFileOutput.class] && [existing isKindOfClass:AVCaptureFileOutput.class]) ||
                ([output isKindOfClass:AVCaptureAudioDataOutput.class] && [existing isKindOfClass:AVCaptureAudioDataOutput.class])) return NO;
        return YES;
    }
}
- (void)mineConnect {
    NSArray *inputs=self.inputs;
    AVCaptureInput *source=videoSource(inputs);
    AVCaptureScreenInput *input=[source isKindOfClass:AVCaptureScreenInput.class]?(id)source:nil;
    [input mineSetSession:self];
    for (AVCaptureOutput *output in self.outputs) [output mineAttachInputs:inputs session:self];
    NSArray *previews=self.minePreviews;
    if (previews.count) {
        AVCaptureInput *video=previewInput(source);
        for (AVCaptureVideoPreviewLayer *layer in previews) [layer mineAttachVideoInput:video session:self];
    }
}
- (void)mineRegisterVideoPreview:(AVCaptureVideoPreviewLayer *)layer {
    AVCaptureInput *input;
    @synchronized(self) { [_previews addObject:layer];input=[[videoSource(_inputs) retain] autorelease]; }
    [layer mineAttachVideoInput:previewInput(input) session:self];
}
- (void)mineUnregisterVideoPreview:(AVCaptureVideoPreviewLayer *)layer {
    @synchronized(self) { [_previews removeObject:layer]; }
}
- (void)mineDeliverToPreviews:(CMSampleBufferRef)sample {
    for (AVCaptureVideoPreviewLayer *layer in self.minePreviews) [layer mineDisplayCaptureSample:sample fromSession:self];
}
- (void)mineStopPreviews {
    for (AVCaptureVideoPreviewLayer *layer in self.minePreviews) [layer mineSessionStopped:self];
}
- (void)addInput:(AVCaptureInput *)input {
    @synchronized(self) {
        if (![self canAddInput:input]) MineAVCaptureRaise(NSInvalidArgumentException,@"This session requires a supported capture input.");
        [_inputs addObject:input];
    }
    [self mineConnect];
}
- (void)addOutput:(AVCaptureOutput *)output {
    @synchronized(self) {
        if (![self canAddOutput:output]) MineAVCaptureRaise(NSInvalidArgumentException,@"Capture output cannot be added to this session.");
        [_outputs addObject:output];
    }
    [self mineConnect];
}
- (void)removeInput:(AVCaptureInput *)input {
    AVCaptureInput *old=nil;
    @synchronized(self) {
        [self mineRequireConfiguration];
        if ([_inputs indexOfObjectIdenticalTo:input]!=NSNotFound) {
            old=[input retain];[_inputs removeObjectIdenticalTo:input];
        }
    }
    if ([old isKindOfClass:AVCaptureScreenInput.class]) [(AVCaptureScreenInput *)old mineSetSession:nil];
    [self mineConnect];
    [old release];
}
- (void)removeOutput:(AVCaptureOutput *)output {
    AVCaptureOutput *old=nil;
    @synchronized(self) {
        [self mineRequireConfiguration];
        if ([_outputs containsObject:output]) { old=[output retain];[_outputs removeObjectIdenticalTo:output]; }
    }
    [old mineAttachInputs:@[] session:nil];[old release];
}
- (void)beginConfiguration{@synchronized(self){[self mineRequireConfiguration];++_configurationDepth;}}
- (void)commitConfiguration{@synchronized(self){if(!_configurationDepth)MineAVCaptureRaise(NSGenericException,[NSString stringWithFormat:@"No capture configuration is open."]);--_configurationDepth;}}
- (void)minePost:(NSString *)name userInfo:(NSDictionary *)info {
    dispatch_async(_events,^{@autoreleasepool{[[NSNotificationCenter defaultCenter]postNotificationName:name object:self userInfo:info];}});
}
- (void)startRunning {
    MineCaptureRun *run;
    NSString *preset;
    @synchronized(self) {
        if (_run) return;
        if (_configurationDepth) MineAVCaptureRaise(NSGenericException,@"Commit capture configuration before starting.");
        AVCaptureInput *video=videoSource(_inputs);
        AVCaptureDeviceInput *audio=audioSource(_inputs);
        run=[MineCaptureRun new];
        if ([video isKindOfClass:AVCaptureScreenInput.class]) run->screenInput=[(AVCaptureScreenInput *)video retain];
        else run->cameraInput=[cameraInput(video) retain];
        run->audioInput=[audio retain];
        run->outputs=[_outputs copy];
        run->videoOutputs=[connectedOutputs(run->outputs,video,AVMediaTypeVideo) copy];
        run->audioOutputs=[connectedOutputs(run->outputs,audio,AVMediaTypeAudio) copy];
        run->hasPreview=_previews.count!=0;
        run->session=self;
        preset=[_preset copy];
        _run=[run retain];
    }

    NSError *error=nil;
    BOOL started=NO;
    @try {
        error=run->screenInput ? prepareScreen(run,preset) : prepareDevices(run,preset);
        @synchronized(self) {
            @synchronized(run) {
                if (!error && !run->stopRequested) {
                    run->workers=(run->screen!=NULL)+(run->camera!=NULL)+(run->audio!=NULL);
                    if (run->workers) {
                        _running=YES;
                        run->started=YES;
                        started=YES;
                        for (AVCaptureOutput *output in run->outputs) [output mineRefreshSynchronizationRoute];
                        [self minePost:AVCaptureSessionDidStartRunningNotification userInfo:nil];
                        dispatch_queue_t queue=dispatch_get_global_queue(DISPATCH_QUEUE_PRIORITY_DEFAULT,0);
                        if (run->screen) dispatch_async(queue,^{ captureFrames(run); });
                        if (run->camera) dispatch_async(queue,^{ captureCamera(run); });
                        if (run->audio) dispatch_async(queue,^{ captureAudio(run); });
                    } else {
                        error=screenError(MINE_CAPTURE_IO,NULL);
                    }
                }
            }
        }
    } @finally {
        if (!started) {
            @synchronized(run) { if (!run->stopRequested) run->failure=[error retain]; }
            finishRun(run);
        }
        [preset release];[run release];
    }
}

- (void)mineRunWillEnd:(MineCaptureRun *)run {
    @synchronized(self) { if (_run==run) _running=NO; }
}

- (void)mineRunEnded:(MineCaptureRun *)run {
    @synchronized(self) {
        if (_run!=run) return;
        // Queue the old notifications before releasing admission for a restart.
        if (run->failure)
            [self minePost:AVCaptureSessionRuntimeErrorNotification userInfo:@{AVCaptureSessionErrorKey:run->failure}];
        if (run->started) [self minePost:AVCaptureSessionDidStopRunningNotification userInfo:nil];
        [_run release];_run=nil;
    }
}

- (void)stopRunning {
    MineCaptureRun *run;
    @synchronized(self) { run=[_run retain]; }
    if (!run) return;
    @synchronized(run) { requestStop(run); }
    // Delegate callbacks can call stopRunning. Only producer retirement is awaited.
    [run->condition lock];
    while (!run->done) [run->condition wait];
    [run->condition unlock];
    [run release];
}

- (void)dealloc {
    [self stopRunning];
    [_run release];
    for (AVCaptureInput *input in _inputs)
        if ([input isKindOfClass:AVCaptureScreenInput.class]) [(AVCaptureScreenInput *)input mineSetSession:nil];
    for (AVCaptureOutput *output in _outputs) [output mineAttachInputs:@[] session:nil];
    [_inputs release];[_outputs release];[_previews release];[_preset release];
    dispatch_release(_events);[super dealloc];
}
@end
