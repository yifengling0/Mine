/* SPDX-License-Identifier: MIT -- queued sample delivery and concrete capture connections. */
#import "MineAVScreenCaptureInternal.h"
#import "MineAVMovieFragmentInterval.h"
#import "MineAVCaptureSynchronizerInternal.h"
#import <AudioToolbox/AudioToolbox.h>
#include <math.h>
#include <pthread.h>
#include <stdlib.h>
#include <string.h>
#include <sys/stat.h>

@interface AVCaptureOutput () {
@protected
    __weak AVCaptureDataOutputSynchronizer *_mineSynchronizer;
    uint64_t _mineSynchronizerRevision;
}
- (void)mineStopSynchronization;
@end

CMSampleBufferRef MineAVCaptureCopyDroppedSample(CMSampleBufferRef sample,AVCaptureOutputDataDroppedReason reason) {
    CMSampleTimingInfo timing;
    CMFormatDescriptionRef format=CMSampleBufferGetFormatDescription(sample);
    if (!format || CMSampleBufferGetSampleTimingInfo(sample,0,&timing)) return NULL;
    CMSampleBufferRef dropped=NULL;
    const size_t noPayload=0;
    if (CMSampleBufferCreate(NULL,NULL,false,NULL,NULL,format,CMSampleBufferGetNumSamples(sample),
                             1,&timing,1,&noPayload,&dropped)) return NULL;
    CMPropagateAttachments(sample,dropped);
    CFStringRef value=NULL;
    switch (reason) {
    case AVCaptureOutputDataDroppedReasonLateData:value=kCMSampleBufferDroppedFrameReason_FrameWasLate;break;
    case AVCaptureOutputDataDroppedReasonOutOfBuffers:value=kCMSampleBufferDroppedFrameReason_OutOfBuffers;break;
    case AVCaptureOutputDataDroppedReasonDiscontinuity:value=kCMSampleBufferDroppedFrameReason_Discontinuity;break;
    case AVCaptureOutputDataDroppedReasonNone:break;
    }
    if (value) CMSetAttachment(dropped,kCMSampleBufferAttachmentKey_DroppedFrameReason,value,
                               kCMAttachmentMode_ShouldPropagate);
    return dropped;
}

@implementation AVCaptureConnection {
    NSArray *_ports;
    __weak AVCaptureSession *_session;
    __weak AVCaptureOutput *_output;
    __weak AVCaptureVideoPreviewLayer *_preview;
    BOOL _enabled;
    CMTime _minimum,_maximum;
}
- (instancetype)mineInitWithInput:(AVCaptureInput *)input output:(AVCaptureOutput *)output
                         session:(AVCaptureSession *)session mediaTypes:(NSArray<NSString *> *)types {
    NSMutableArray *ports=[NSMutableArray array];
    for (AVCaptureInputPort *port in input.ports)
        if ([types containsObject:port.mediaType]) [ports addObject:port];
    if (!ports.count) { [self release];return nil; }
    if ((self=[super init])) {
        _ports=[ports copy];_output=output;_session=session;_enabled=YES;_minimum=_maximum=kCMTimeInvalid;
        if (output) for (AVCaptureInputPort *port in _ports) [port mineRegisterCaptureConnection:self];
    }
    return self;
}
- (instancetype)mineInitWithInput:(AVCaptureInput *)input preview:(AVCaptureVideoPreviewLayer *)preview session:(AVCaptureSession *)session {
    if ((self=[self mineInitWithInput:input output:nil session:session mediaTypes:@[AVMediaTypeVideo]])) _preview=preview;
    return self;
}
- (NSArray *)inputPorts{return _ports;}
- (AVCaptureOutput *)output{return _output;}
- (AVCaptureVideoPreviewLayer *)videoPreviewLayer { return _preview; }
- (BOOL)isEnabled{@synchronized(self){return _enabled;}}
- (void)setEnabled:(BOOL)value {
    @synchronized(self) { if (_enabled==!!value) return; _enabled=!!value; }
    [self minePortStateChanged];
}
- (void)minePortStateChanged {
    AVCaptureOutput *output;
    @synchronized(self) { output=[_output retain]; }
    [output mineRefreshSynchronizationRoute];
    [output release];
}
- (BOOL)isActive {
    if (!self.enabled || !_session.running) return NO;
    for (AVCaptureInputPort *port in _ports) if (port.enabled) return YES;
    return NO;
}
- (BOOL)mineAllowsMediaType:(AVMediaType)type {
    if (!self.active) return NO;
    for (AVCaptureInputPort *port in _ports) if (port.enabled && [port.mediaType isEqual:type]) return YES;
    return NO;
}
- (CMTime)videoMinFrameDuration{@synchronized(self){return _minimum;}}
- (CMTime)videoMaxFrameDuration{@synchronized(self){return _maximum;}}
- (void)setVideoMinFrameDuration:(CMTime)value {
    if(_session && ![_session mineConfigurationAllowed])MineAVCaptureRaise(NSGenericException,[NSString stringWithFormat:@"Configure frame timing before starting capture."]);
    if((value.flags&1) && ((value.flags&(4|8|16)) || value.epoch || value.value<0 || value.timescale<=0))MineAVCaptureRaise(NSInvalidArgumentException,[NSString stringWithFormat:@"Invalid capture frame duration."]);
    @synchronized(self){_minimum=value;}
}
- (void)setVideoMaxFrameDuration:(CMTime)value {
    if(value.flags&1)MineAVCaptureRaise(NSInvalidArgumentException,[NSString stringWithFormat:@"The screen provider cannot guarantee a maximum frame duration."]);
    @synchronized(self){_maximum=value;}
}
- (void)mineDetach {
    @synchronized(self) { _output=nil;_preview=nil;_session=nil; }
    for (AVCaptureInputPort *port in _ports) [port mineUnregisterCaptureConnection:self];
}
- (void)dealloc{[_ports release];[super dealloc];}
@end

@implementation AVCaptureVideoPreviewLayer {
    AVCaptureSession *_session;
    AVSampleBufferDisplayLayer *_display;
    AVCaptureConnection *_connection;
    CGSize _videoSize;
    BOOL _automaticConnection;
}
+ (instancetype)layerWithSession:(AVCaptureSession *)session { return [[[self alloc] initWithSession:session] autorelease]; }
+ (instancetype)layerWithSessionWithNoConnection:(AVCaptureSession *)session {
    return [[[self alloc] initWithSessionWithNoConnection:session] autorelease];
}
- (instancetype)init {
    if ((self=[super init])) {
        _display=[AVSampleBufferDisplayLayer new];
        [self addSublayer:_display];self.masksToBounds=YES;
    }
    return self;
}
- (instancetype)initWithSession:(AVCaptureSession *)session {
    if ((self=[self init])) self.session=session;
    return self;
}
- (instancetype)initWithSessionWithNoConnection:(AVCaptureSession *)session {
    if ((self=[self init])) [self setSessionWithNoConnection:session];
    return self;
}
- (AVCaptureSession *)session { @synchronized(self) { return [[_session retain] autorelease]; } }
- (AVCaptureConnection *)connection { @synchronized(self) { return [[_connection retain] autorelease]; } }
- (void)mineSetSession:(AVCaptureSession *)session automatic:(BOOL)automatic {
    AVCaptureSession *previous;
    @synchronized(self) {
        if (_session==session && _automaticConnection==automatic) return;
        previous=_session;_session=[session retain];_automaticConnection=automatic;
        [_connection mineDetach];[_connection release];_connection=nil;
        _videoSize=CGSizeZero;[_display flushAndRemoveImage];
    }
    [previous mineUnregisterVideoPreview:self];[previous release];
    if (automatic) [session mineRegisterVideoPreview:self];
}
- (void)setSession:(AVCaptureSession *)session { [self mineSetSession:session automatic:YES]; }
- (void)setSessionWithNoConnection:(AVCaptureSession *)session { [self mineSetSession:session automatic:NO]; }
- (void)mineAttachVideoInput:(AVCaptureInput *)input session:(AVCaptureSession *)session {
    @synchronized(self) {
        if (_session!=session || !_automaticConnection || (input && _connection.inputPorts.firstObject.input==input)) return;
        [_connection mineDetach];[_connection release];_connection=nil;
        if (input) _connection=[[AVCaptureConnection alloc] mineInitWithInput:input preview:self session:session];
        _videoSize=CGSizeZero;[_display flushAndRemoveImage];
    }
}
- (void)mineDisplayCaptureSample:(CMSampleBufferRef)sample fromSession:(AVCaptureSession *)session {
    if (![mineCaptureSampleType(sample) isEqual:AVMediaTypeVideo]) return;
    @synchronized(self) {
        if (_session!=session || ![_connection mineAllowsMediaType:AVMediaTypeVideo]) return;
        CMVideoDimensions size=CMVideoFormatDescriptionGetDimensions(CMSampleBufferGetFormatDescription(sample));
        if ([_display mineEnqueueSampleBuffer:sample immediate:YES] && size.width>0 && size.height>0)
            _videoSize=CGSizeMake(size.width,size.height);
    }
}
- (void)mineSessionStopped:(AVCaptureSession *)session {
    @synchronized(self) { if (_session==session) [_display flushAndRemoveImage]; }
}
- (BOOL)isPreviewing { return self.connection.active && _display.readyForDisplay; }
- (AVLayerVideoGravity)videoGravity { return _display.videoGravity; }
- (void)setVideoGravity:(AVLayerVideoGravity)value { _display.videoGravity=value; }
- (void)layoutSublayers {
    [super layoutSublayers];
    [CATransaction begin];[CATransaction setDisableActions:YES];_display.frame=self.bounds;[CATransaction commit];
}
- (CGRect)mineFrameForVideo {
    CGRect bounds=self.bounds;
    CGSize size;
    @synchronized(self) { size=_videoSize; }
    if (size.width<=0 || size.height<=0 || [self.videoGravity isEqual:AVLayerVideoGravityResize]) return bounds;
    CGFloat sx=bounds.size.width/size.width,sy=bounds.size.height/size.height;
    CGFloat scale=[self.videoGravity isEqual:AVLayerVideoGravityResizeAspectFill] ? fmax(sx,sy) : fmin(sx,sy);
    CGSize fitted=CGSizeMake(size.width*scale,size.height*scale);
    return CGRectMake(NSMidX(bounds)-fitted.width/2,NSMidY(bounds)-fitted.height/2,fitted.width,fitted.height);
}
- (CGPoint)pointForCaptureDevicePointOfInterest:(CGPoint)point {
    CGRect frame=[self mineFrameForVideo];
    CGFloat y=self.geometryFlipped ? point.y : 1-point.y;
    return CGPointMake(frame.origin.x+point.x*frame.size.width,frame.origin.y+y*frame.size.height);
}
- (CGPoint)captureDevicePointOfInterestForPoint:(CGPoint)point {
    CGRect frame=[self mineFrameForVideo];
    if (CGRectIsEmpty(frame)) return CGPointZero;
    CGFloat x=(point.x-frame.origin.x)/frame.size.width,y=(point.y-frame.origin.y)/frame.size.height;
    return CGPointMake(x,self.geometryFlipped ? y : 1-y);
}
- (CGRect)rectForMetadataOutputRectOfInterest:(CGRect)rect {
    CGPoint a=[self pointForCaptureDevicePointOfInterest:rect.origin];
    CGPoint b=[self pointForCaptureDevicePointOfInterest:CGPointMake(CGRectGetMaxX(rect),CGRectGetMaxY(rect))];
    return CGRectMake(fmin(a.x,b.x),fmin(a.y,b.y),fabs(a.x-b.x),fabs(a.y-b.y));
}
- (CGRect)metadataOutputRectOfInterestForRect:(CGRect)rect {
    CGPoint a=[self captureDevicePointOfInterestForPoint:rect.origin];
    CGPoint b=[self captureDevicePointOfInterestForPoint:CGPointMake(CGRectGetMaxX(rect),CGRectGetMaxY(rect))];
    return CGRectMake(fmin(a.x,b.x),fmin(a.y,b.y),fabs(a.x-b.x),fabs(a.y-b.y));
}
- (void)dealloc {
    [_session mineUnregisterVideoPreview:self];[_session release];
    [_connection mineDetach];[_connection release];[_display release];[super dealloc];
}
@end

enum { MinePreviewAudioSlots=6 };
typedef struct {
    pthread_mutex_t lock;
    AudioQueueBufferRef buffers[MinePreviewAudioSlots];
    BOOL used[MinePreviewAudioSlots];
} MinePreviewAudioBuffers;

static void recyclePreviewBuffer(void *context,AudioQueueRef queue,AudioQueueBufferRef buffer) {
    (void)queue;
    MinePreviewAudioBuffers *state=context;
    pthread_mutex_lock(&state->lock);
    for (unsigned i=0;i<MinePreviewAudioSlots;++i) if (state->buffers[i]==buffer) { state->used[i]=NO;break; }
    pthread_mutex_unlock(&state->lock);
}

@implementation AVCaptureAudioPreviewOutput {
    AudioQueueRef _audio;
    AudioStreamBasicDescription _format;
    MinePreviewAudioBuffers _buffers;
    NSString *_outputDeviceUniqueID;
    float _volume;
    BOOL _started,_attempted;
}
- (instancetype)init {
    if ((self=[super init])) { pthread_mutex_init(&_buffers.lock,NULL);_volume=1; }
    return self;
}
- (NSArray *)mineMediaTypes { return @[AVMediaTypeAudio]; }
- (void)mineCloseAudio {
    if (_audio) AudioQueueDispose(_audio,1);
    _audio=NULL;_format=(AudioStreamBasicDescription){0};_started=_attempted=NO;
    memset(_buffers.buffers,0,sizeof(_buffers.buffers));memset(_buffers.used,0,sizeof(_buffers.used));
}
- (float)volume { @synchronized(self) { return _volume; } }
- (void)setVolume:(float)value {
    @synchronized(self) { _volume=isfinite(value) ? fmaxf(0,fminf(1,value)) : 0;
        if (_audio) AudioQueueSetParameter(_audio,kAudioQueueParam_Volume,_volume);
    }
}
- (NSString *)outputDeviceUniqueID { @synchronized(self) { return [[_outputDeviceUniqueID retain] autorelease]; } }
- (void)setOutputDeviceUniqueID:(NSString *)value {
    @synchronized(self) {
        if (_outputDeviceUniqueID==value || [_outputDeviceUniqueID isEqual:value]) return;
        NSString *copy=[value copy];[_outputDeviceUniqueID release];_outputDeviceUniqueID=copy;[self mineCloseAudio];
    }
}
- (BOOL)mineConfigureAudio:(const AudioStreamBasicDescription *)format capacity:(uint32_t)capacity {
    [self mineCloseAudio];_attempted=YES;_format=*format;
    if (AudioQueueNewOutput(format,recyclePreviewBuffer,&_buffers,NULL,NULL,0,&_audio)) return NO;
    OSStatus status=AudioQueueSetParameter(_audio,kAudioQueueParam_Volume,_volume);
    if (!status && _outputDeviceUniqueID) {
        CFStringRef device=(CFStringRef)_outputDeviceUniqueID;
        status=AudioQueueSetProperty(_audio,kAudioQueueProperty_CurrentDevice,&device,sizeof(device));
    }
    for (unsigned i=0;i<MinePreviewAudioSlots && !status;++i)
        status=AudioQueueAllocateBuffer(_audio,capacity,&_buffers.buffers[i]);
    if (status) { [self mineCloseAudio];_attempted=YES;_format=*format;return NO; }
    return YES;
}
- (BOOL)mineDeliver:(CMSampleBufferRef)sample {
    if (![mineCaptureSampleType(sample) isEqual:AVMediaTypeAudio] ||
        ![[self connectionWithMediaType:AVMediaTypeAudio] mineAllowsMediaType:AVMediaTypeAudio] ||
        CMSampleBufferMakeDataReady(sample)) return YES;
    const AudioStreamBasicDescription *format=CMAudioFormatDescriptionGetStreamBasicDescription(CMSampleBufferGetFormatDescription(sample));
    CMBlockBufferRef block=CMSampleBufferGetDataBuffer(sample);
    size_t length=block ? CMBlockBufferGetDataLength(block) : 0;
    if (!format || !length || length>1024*1024 || !format->mBytesPerFrame || length%format->mBytesPerFrame) return YES;
    @synchronized(self) {
        if ((!_attempted || memcmp(&_format,format,sizeof(_format))) &&
            ![self mineConfigureAudio:format capacity:(uint32_t)fmax(65536,length)]) return YES;
        if (!_audio) return YES;
        AudioQueueBufferRef buffer=NULL;
        pthread_mutex_lock(&_buffers.lock);
        for (unsigned i=0;i<MinePreviewAudioSlots;++i)
            if (!_buffers.used[i] && _buffers.buffers[i]->mAudioDataBytesCapacity>=length) {
                _buffers.used[i]=YES;buffer=_buffers.buffers[i];break;
            }
        pthread_mutex_unlock(&_buffers.lock);
        if (!buffer) return YES;
        buffer->mAudioDataByteSize=(uint32_t)length;
        if (CMBlockBufferCopyDataBytes(block,0,length,buffer->mAudioData) || AudioQueueEnqueueBuffer(_audio,buffer,0,NULL)) {
            recyclePreviewBuffer(&_buffers,_audio,buffer);return YES;
        }
        if (!_started) {
            if (AudioQueueStart(_audio,NULL)) { [self mineCloseAudio];_attempted=YES;_format=*format; }
            else _started=YES;
        }
    }
    return YES;
}
- (void)mineStopDelivery { @synchronized(self) { [self mineCloseAudio]; } }
- (void)dealloc { [self mineCloseAudio];pthread_mutex_destroy(&_buffers.lock);[_outputDeviceUniqueID release];[super dealloc]; }
@end
@implementation AVCaptureOutput {
    NSArray<AVCaptureConnection *> *_connections;
}
- (NSArray *)connections { @synchronized(self) { return [[_connections retain] autorelease] ?: @[]; } }
- (NSArray *)mineMediaTypes { return @[]; }
- (void)mineAttachInputs:(NSArray<AVCaptureInput *> *)inputs session:(AVCaptureSession *)session {
    @synchronized(self) {
        NSMutableArray *connections=[NSMutableArray array];
        for (AVCaptureInput *input in inputs) {
            AVCaptureConnection *existing=nil;
            for (AVCaptureConnection *connection in _connections)
                if (connection.inputPorts.firstObject.input==input) { existing=connection;break; }
            if (existing) [connections addObject:existing];
            else {
                AVCaptureConnection *connection=[[AVCaptureConnection alloc] mineInitWithInput:input
                        output:self session:session mediaTypes:self.mineMediaTypes];
                if (connection) { [connections addObject:connection];[connection release]; }
            }
        }
        for (AVCaptureConnection *connection in _connections)
            if (![connections containsObject:connection]) [connection mineDetach];
        [_connections release];_connections=[connections copy];
    }
    [self mineRefreshSynchronizationRoute];
}
- (BOOL)mineInstallSynchronizer:(AVCaptureDataOutputSynchronizer *)synchronizer {
    @synchronized(self) {
        AVCaptureDataOutputSynchronizer *current=_mineSynchronizer;
        if (current==synchronizer) return YES;
        if (current) return NO;
        _mineSynchronizer=synchronizer;
        ++_mineSynchronizerRevision;
        return YES;
    }
}
- (void)mineRemoveSynchronizer:(AVCaptureDataOutputSynchronizer *)synchronizer {
    @synchronized(self) {
        if (_mineSynchronizer==synchronizer) {
            _mineSynchronizer=nil;
            ++_mineSynchronizerRevision;
        }
    }
}
- (BOOL)mineSynchronizerRouteActive {
    for (AVCaptureConnection *connection in self.connections)
        if (connection.active) return YES;
    return NO;
}
- (void)mineRefreshSynchronizationRoute {
    AVCaptureDataOutputSynchronizer *synchronizer;
    @synchronized(self) { synchronizer=[_mineSynchronizer retain]; }
    if (synchronizer) {
        [synchronizer mineOutput:self setActive:self.mineSynchronizerRouteActive];
        [synchronizer release];
    }
}
- (void)mineStopSynchronization {
    AVCaptureDataOutputSynchronizer *synchronizer;
    @synchronized(self) { synchronizer=[_mineSynchronizer retain]; }
    [synchronizer mineOutputStopped:self];
    [synchronizer release];
}
- (BOOL)mineDeliver:(CMSampleBufferRef)sample { (void)sample;return YES; }
- (void)mineStopDelivery {}
- (AVCaptureConnection *)connectionWithMediaType:(AVMediaType)type {
    for(AVCaptureConnection *connection in self.connections)for(AVCaptureInputPort *port in connection.inputPorts)if([port.mediaType isEqual:type])return connection;
    return nil;
}
- (void)dealloc {
    for (AVCaptureConnection *connection in _connections) [connection mineDetach];
    [_connections release];[super dealloc];
}
@end
static BOOL timing(CMTime time) {return (time.flags&1) && !(time.flags&(4|8|16)) && !time.epoch && time.value>0 && time.value<=INT_MAX && time.timescale>0;}
static BOOL dimension(id value,uint32_t *out) {
    if(![value isKindOfClass:NSNumber.class])return NO;double n=[value doubleValue];if(!isfinite(n) || n<1 || n>16384 || n!=floor(n))return NO;*out=(uint32_t)n;return YES;
}
@implementation AVCaptureVideoDataOutput {
    NSDictionary *_videoSettings;
    __weak id<AVCaptureVideoDataOutputSampleBufferDelegate> _delegate;
    __weak AVCaptureSession *_session;
    __weak AVCaptureDeviceInput *_cameraInput;
    dispatch_queue_t _callbackQueue;
    BOOL _discardsLate;
    CMTime _minimum;
    NSCondition *_pendingCondition;
    NSUInteger _pending;
    uint64_t _generation;
    CMSampleBufferRef _lastDropped;
}
- (instancetype)init {if((self=[super init])){_discardsLate=YES;_minimum=kCMTimeInvalid;_pendingCondition=[NSCondition new];}return self;}
- (void)mineRequireConfiguration {if(_session && ![_session mineConfigurationAllowed])MineAVCaptureRaise(NSGenericException,[NSString stringWithFormat:@"Configure capture output before starting the session."]);}
- (NSDictionary *)videoSettings{@synchronized(self){return [[_videoSettings retain]autorelease];}}
- (void)setVideoSettings:(NSDictionary *)settings {
    if(settings && ![settings isKindOfClass:NSDictionary.class])MineAVCaptureRaise(NSInvalidArgumentException,[NSString stringWithFormat:@"Capture video settings must be a dictionary."]);
    [self mineRequireConfiguration];@synchronized(self){NSDictionary *copy=[settings copy];[_videoSettings release];_videoSettings=copy;}
}
- (BOOL)alwaysDiscardsLateVideoFrames{@synchronized(self){return _discardsLate;}}
- (void)setAlwaysDiscardsLateVideoFrames:(BOOL)value{[self mineRequireConfiguration];@synchronized(self){_discardsLate=!!value;}}
- (CMTime)minFrameDuration{@synchronized(self){return _minimum;}}
- (void)setMinFrameDuration:(CMTime)value {
    [self mineRequireConfiguration];if((value.flags&1) && value.value && !timing(value))MineAVCaptureRaise(NSInvalidArgumentException,[NSString stringWithFormat:@"Invalid minimum output frame duration."]);
    @synchronized(self){_minimum=value;}
}
- (id)sampleBufferDelegate{@synchronized(self){return [[_delegate retain]autorelease];}}
- (dispatch_queue_t)sampleBufferCallbackQueue{@synchronized(self){return _callbackQueue;}}
- (NSArray *)availableVideoCVPixelFormatTypes {
    AVCaptureDeviceInput *camera;
    @synchronized(self) { camera=[[_cameraInput retain] autorelease]; }
    if (!camera) return @[@(kCVPixelFormatType_32BGRA),@(kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange)];
    mine_capture_video_format format={0};
    return [camera mineProbeVideo:&format] ? @[] : @[@(format.pixel_format)];
}
- (void)setSampleBufferDelegate:(id)delegate queue:(dispatch_queue_t)queue {
    if(delegate && !queue)MineAVCaptureRaise(NSInvalidArgumentException,[NSString stringWithFormat:@"A callback queue is required for the capture delegate."]);
    @synchronized(self){if(queue)dispatch_retain(queue);dispatch_queue_t previous=_callbackQueue;_callbackQueue=queue;_delegate=delegate;++_generation;if(previous)dispatch_release(previous);}
}
- (NSArray *)mineMediaTypes { return @[AVMediaTypeVideo]; }
- (void)mineAttachInputs:(NSArray<AVCaptureInput *> *)inputs session:(AVCaptureSession *)session {
    [super mineAttachInputs:inputs session:session];
    AVCaptureInput *input=[self connectionWithMediaType:AVMediaTypeVideo].inputPorts.firstObject.input;
    AVCaptureDeviceInput *device=[input isKindOfClass:AVCaptureDeviceInput.class]?(id)input:nil;
    @synchronized(self) { _session=session;_cameraInput=device.mineVideoIdentifier?device:nil; }
}
- (CMTime)mineMinimumFrameDuration {
    CMTime minimum=_minimum,connectionMinimum=[self connectionWithMediaType:AVMediaTypeVideo].videoMinFrameDuration;
    if(timing(connectionMinimum) && (!timing(minimum) || CMTimeCompare(connectionMinimum,minimum)>0))
        minimum=connectionMinimum;
    return timing(minimum)?minimum:kCMTimeInvalid;
}
- (BOOL)mineAcceptCameraFormat:(const mine_capture_video_format *)format minimum:(CMTime *)minimum {
    @synchronized(self) {
        NSDictionary *settings=_videoSettings;
        for(id key in settings) {
            NSNumber *number=settings[key];
            uint32_t value=0;
            if ([key isEqual:(id)kCVPixelBufferPixelFormatTypeKey]) {
                if (![number isKindOfClass:NSNumber.class] || number.doubleValue!=format->pixel_format) return NO;
            } else if ([key isEqual:(id)kCVPixelBufferWidthKey] || [key isEqual:AVVideoWidthKey]) {
                if (!dimension(number,&value) || value!=format->width) return NO;
            } else if ([key isEqual:(id)kCVPixelBufferHeightKey] || [key isEqual:AVVideoHeightKey]) {
                if (!dimension(number,&value) || value!=format->height) return NO;
            } else return NO;
        }
        if(minimum) *minimum=[self mineMinimumFrameDuration];
        return YES;
    }
}
- (BOOL)mineApplyToRequest:(mine_screen_request *)request {
    @synchronized(self){
        NSDictionary *s=_videoSettings;request->pixel_format=kCVPixelFormatType_32BGRA;request->discards_late=_discardsLate;
        id pixel=s[(id)kCVPixelBufferPixelFormatTypeKey];
        if(pixel){if(![pixel isKindOfClass:NSNumber.class])return NO;request->pixel_format=[pixel unsignedIntValue];}
        if(request->pixel_format!=kCVPixelFormatType_32BGRA && request->pixel_format!=kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange)return NO;
        id width=s[(id)kCVPixelBufferWidthKey]?:s[AVVideoWidthKey],height=s[(id)kCVPixelBufferHeightKey]?:s[AVVideoHeightKey];
        if((width || height) && (!dimension(width,&request->output_width) || !dimension(height,&request->output_height)))return NO;
        for(id key in s) {
            if([key isEqual:(id)kCVPixelBufferPixelFormatTypeKey] || [key isEqual:(id)kCVPixelBufferWidthKey] || [key isEqual:(id)kCVPixelBufferHeightKey] || [key isEqual:AVVideoWidthKey] || [key isEqual:AVVideoHeightKey])continue;
            if([key isEqual:AVVideoScalingModeKey] && [s[key]isEqual:AVVideoScalingModeResizeAspectFill])request->scaling_mode=1;
            else return NO;
        }
        CMTime minimum=[self mineMinimumFrameDuration];
        if(timing(minimum)) {
            CMTime input=CMTimeMake(request->max_rate_denominator,request->max_rate_numerator);
            if(!timing(input) || CMTimeCompare(minimum,input)>0){request->max_rate_numerator=minimum.timescale;request->max_rate_denominator=(uint32_t)minimum.value;}
        }
        return YES;
    }
}
- (BOOL)mineDeliver:(CMSampleBufferRef)sample {
    id delegate=nil;dispatch_queue_t queue=NULL;AVCaptureConnection *connection=nil;
    AVCaptureDataOutputSynchronizer *synchronizer;
    BOOL discards;uint64_t generation,revision;
    @synchronized(self) {
        synchronizer=[_mineSynchronizer retain];
        if (!synchronizer) {
            delegate=[_delegate retain];queue=_callbackQueue;if(queue)dispatch_retain(queue);
        }
        connection=[[self connectionWithMediaType:AVMediaTypeVideo] retain];
        discards=_discardsLate;generation=_generation;revision=_mineSynchronizerRevision;
    }
    BOOL enabled=[connection mineAllowsMediaType:AVMediaTypeVideo] && [mineCaptureSampleType(sample) isEqual:AVMediaTypeVideo];
    if (synchronizer) {
        if (enabled) [synchronizer mineReceiveSample:sample fromOutput:self reason:AVCaptureOutputDataDroppedReasonNone];
        [synchronizer release];[connection release];
        return YES;
    }
    if(!delegate || !queue || !enabled || ![delegate respondsToSelector:@selector(captureOutput:didOutputSampleBuffer:fromConnection:)]){[delegate release];[connection release];if(queue)dispatch_release(queue);return YES;}
    [_pendingCondition lock];
    if(discards && _pending){if(_lastDropped)CFRelease(_lastDropped);_lastDropped=(CMSampleBufferRef)CFRetain(sample);[_pendingCondition unlock];[delegate release];[connection release];dispatch_release(queue);return YES;}
    if(_pending>=64){[_pendingCondition unlock];[delegate release];[connection release];dispatch_release(queue);return NO;}
    ++_pending;[_pendingCondition unlock];CFRetain(sample);
    dispatch_async(queue,^{@autoreleasepool{
        BOOL current;
        @synchronized(self) { current=generation==_generation && revision==_mineSynchronizerRevision; }
        @try { if(current)[delegate captureOutput:self didOutputSampleBuffer:sample fromConnection:connection]; }
        @finally {
            CFRelease(sample);[_pendingCondition lock];CMSampleBufferRef dropped=_lastDropped;_lastDropped=NULL;--_pending;[_pendingCondition broadcast];[_pendingCondition unlock];
            if (dropped) {
                CMSampleBufferRef metadata=NULL;
                @synchronized(self) { current=generation==_generation && revision==_mineSynchronizerRevision; }
                @try {
                    if (current && [delegate respondsToSelector:@selector(captureOutput:didDropSampleBuffer:fromConnection:)]) {
                        metadata=MineAVCaptureCopyDroppedSample(dropped,AVCaptureOutputDataDroppedReasonLateData);
                        if (metadata) [delegate captureOutput:self didDropSampleBuffer:metadata fromConnection:connection];
                    }
                } @finally { CFRelease(metadata);CFRelease(dropped); }
            }
        }
    }});
    [delegate release];[connection release];dispatch_release(queue);return YES;
}
- (void)mineDrain {[_pendingCondition lock];while(_pending)[_pendingCondition wait];[_pendingCondition unlock];}
- (void)mineStopDelivery {
    @synchronized(self) { ++_generation; }
    [self mineStopSynchronization];
    [_pendingCondition lock];CFRelease(_lastDropped);_lastDropped=NULL;[_pendingCondition unlock];
}
- (void)dealloc {[_videoSettings release];if(_callbackQueue)dispatch_release(_callbackQueue);if(_lastDropped)CFRelease(_lastDropped);[_pendingCondition release];[super dealloc];}
@end

@implementation AVCaptureAudioDataOutput {
    NSDictionary *_audioSettings;
    __weak id<AVCaptureAudioDataOutputSampleBufferDelegate> _delegate;
    __weak AVCaptureSession *_session;
    dispatch_queue_t _callbackQueue;
    NSCondition *_pendingCondition;NSUInteger _pending;uint64_t _generation;
}
- (instancetype)init {if((self=[super init]))_pendingCondition=[NSCondition new];return self;}
- (NSDictionary *)audioSettings {@synchronized(self){return [[_audioSettings retain]autorelease];}}
- (void)setAudioSettings:(NSDictionary *)settings {
    if(settings && ![settings isKindOfClass:NSDictionary.class])MineAVCaptureRaise(NSInvalidArgumentException,@"Capture audio settings must be a dictionary.");
    if(_session && ![_session mineConfigurationAllowed])MineAVCaptureRaise(NSGenericException,@"Configure audio settings before starting capture.");
    @synchronized(self){NSDictionary *copy=[settings copy];[_audioSettings release];_audioSettings=copy;}
}
- (NSArray *)availableAudioSampleRates {return @[@8000,@16000,@22050,@32000,@44100,@48000,@88200,@96000,@192000];}
- (NSArray *)availableAudioChannelNumbers {return @[@1,@2];}
- (id)sampleBufferDelegate {@synchronized(self){return [[_delegate retain]autorelease];}}
- (dispatch_queue_t)sampleBufferCallbackQueue {@synchronized(self){return _callbackQueue;}}
- (void)setSampleBufferDelegate:(id)delegate queue:(dispatch_queue_t)queue {
    if(delegate&&!queue)MineAVCaptureRaise(NSInvalidArgumentException,@"A callback queue is required for the capture delegate.");
    @synchronized(self){if(queue)dispatch_retain(queue);dispatch_queue_t old=_callbackQueue;_callbackQueue=queue;_delegate=delegate;++_generation;if(old)dispatch_release(old);}
}
- (NSArray *)mineMediaTypes {return @[AVMediaTypeAudio];}
- (void)mineAttachInputs:(NSArray *)inputs session:(AVCaptureSession *)session {[super mineAttachInputs:inputs session:session];@synchronized(self){_session=session;}}
- (BOOL)mineAudioFormat:(mine_capture_audio_format *)format {
    @synchronized(self){NSDictionary *s=_audioSettings;*format=(mine_capture_audio_format){44100,2,32,1};
        for(id key in s)if(![key isEqual:AVFormatIDKey]&&![key isEqual:AVSampleRateKey]&&![key isEqual:AVNumberOfChannelsKey]&&![key isEqual:AVLinearPCMBitDepthKey]&&![key isEqual:AVLinearPCMIsFloatKey]&&![key isEqual:AVLinearPCMIsBigEndianKey]&&![key isEqual:AVLinearPCMIsNonInterleaved])return NO;
        for(id key in s)if(![s[key]isKindOfClass:NSNumber.class])return NO;
        if(s[AVFormatIDKey]&&[s[AVFormatIDKey]unsignedIntValue]!=kAudioFormatLinearPCM)return NO;
        if([s[AVLinearPCMIsBigEndianKey]boolValue]||[s[AVLinearPCMIsNonInterleaved]boolValue])return NO;
        double rate=s[AVSampleRateKey]?[s[AVSampleRateKey]doubleValue]:44100,channels=s[AVNumberOfChannelsKey]?[s[AVNumberOfChannelsKey]doubleValue]:2,bits=s[AVLinearPCMBitDepthKey]?[s[AVLinearPCMBitDepthKey]doubleValue]:32;
        if(!isfinite(rate)||rate<8000||rate>384000||rate!=floor(rate)||!isfinite(channels)||channels<1||channels>32||channels!=floor(channels))return NO;
        BOOL floating=s[AVLinearPCMIsFloatKey]?[s[AVLinearPCMIsFloatKey]boolValue]:bits==32;
        if(!((bits==32&&floating)||(bits==16&&!floating)))return NO;
        *format=(mine_capture_audio_format){(uint32_t)rate,(uint32_t)channels,(uint32_t)bits,floating};return YES;
    }
}
- (BOOL)mineDeliver:(CMSampleBufferRef)sample {
    id delegate=nil;dispatch_queue_t queue=NULL;AVCaptureConnection *connection=nil;
    AVCaptureDataOutputSynchronizer *synchronizer;
    uint64_t generation,revision;
    @synchronized(self) {
        synchronizer=[_mineSynchronizer retain];
        if (!synchronizer) {
            delegate=[_delegate retain];queue=_callbackQueue;if(queue)dispatch_retain(queue);
        }
        connection=[[self connectionWithMediaType:AVMediaTypeAudio] retain];
        generation=_generation;revision=_mineSynchronizerRevision;
    }
    BOOL enabled=[connection mineAllowsMediaType:AVMediaTypeAudio] && [mineCaptureSampleType(sample) isEqual:AVMediaTypeAudio];
    if (synchronizer) {
        if (enabled) [synchronizer mineReceiveSample:sample fromOutput:self reason:AVCaptureOutputDataDroppedReasonNone];
        [synchronizer release];[connection release];
        return YES;
    }
    if(!delegate||!queue||!enabled||![delegate respondsToSelector:@selector(captureOutput:didOutputSampleBuffer:fromConnection:)]){[delegate release];[connection release];if(queue)dispatch_release(queue);return YES;}
    [_pendingCondition lock];if(_pending>=64){[_pendingCondition unlock];[delegate release];[connection release];dispatch_release(queue);return NO;}++_pending;[_pendingCondition unlock];CFRetain(sample);
    dispatch_async(queue,^{@autoreleasepool{BOOL current;@synchronized(self){current=generation==_generation && revision==_mineSynchronizerRevision;}
        @try{if(current)[delegate captureOutput:self didOutputSampleBuffer:sample fromConnection:connection];}
        @finally{CFRelease(sample);[_pendingCondition lock];--_pending;[_pendingCondition broadcast];[_pendingCondition unlock];}
    }});[delegate release];[connection release];dispatch_release(queue);return YES;
}
- (void)mineStopDelivery {
    @synchronized(self) { ++_generation; }
    [self mineStopSynchronization];
}
- (void)dealloc {[_audioSettings release];if(_callbackQueue)dispatch_release(_callbackQueue);[_pendingCondition release];[super dealloc];}
@end

static NSError *recordingError(NSInteger code,NSString *reason) {
    return [NSError errorWithDomain:AVFoundationErrorDomain code:code userInfo:@{NSLocalizedDescriptionKey:reason}];
}
enum { MineRecordingTrackCount=2, MineRecordingMaxPrimingSamples=48 };
static const size_t recordingPrimingBytes=48*1024*1024;
static const int64_t recordingPrimingTimeout=3*NSEC_PER_SEC;

typedef struct {
    AVCaptureConnection *connection;
    AVAssetWriterInput *input;
    CMTime firstPTS,lastPTS,lastEnd;
    BOOL atLimit;
} MineRecordingTrack;

static NSUInteger recordingTrackIndex(AVMediaType type) {
    return [type isEqual:AVMediaTypeVideo] ? 0 : 1;
}

static BOOL recordingTime(CMTime time) {
    return CMTIME_IS_VALID(time) && !(time.flags&kCMTimeFlags_ImpliedValueFlagsMask) && time.timescale>0;
}

@interface AVCaptureFileOutput ()
- (NSDictionary *)mineRecordingSettings:(AVCaptureConnection *)connection sample:(CMSampleBufferRef)sample;
- (NSArray *)mineRecordingMetadata;
- (CMTime)mineRecordingFragmentInterval;
@end

@implementation AVCaptureFileOutput {
    dispatch_queue_t _recordingEvents;
    NSURL *_recordingURL;
    NSArray *_recordingConnections;
    id<AVCaptureFileOutputRecordingDelegate> _recordingDelegate;
    AVAssetWriter *_writer;
    MineRecordingTrack _tracks[MineRecordingTrackCount];
    NSMutableArray *_primingSamples;
    size_t _primingBytes;
    uint64_t _primingGeneration,_deliveryGeneration;
    CMTime _start,_lastEnd,_duration,_pausedAt,_pausedOffset;
    CMTime _maxRecordedDuration;
    int64_t _maxRecordedFileSize,_fileSize;
    BOOL _recording,_paused,_resuming,_finishing;
}
- (instancetype)init {
    if ((self=[super init])) {
        _recordingEvents=dispatch_queue_create("Mine capture file events",DISPATCH_QUEUE_SERIAL);
        _maxRecordedDuration=kCMTimeInvalid;_duration=kCMTimeZero;
    }
    return self;
}
- (BOOL)isRecording { @synchronized(self) { return _recording; } }
- (BOOL)isRecordingPaused { @synchronized(self) { return _recording && _paused; } }
- (NSURL *)outputFileURL { @synchronized(self) { return [[_recordingURL retain] autorelease]; } }
- (CMTime)recordedDuration { @synchronized(self) { return _duration; } }
- (int64_t)recordedFileSize { @synchronized(self) { return _fileSize; } }
- (CMTime)maxRecordedDuration { @synchronized(self) { return _maxRecordedDuration; } }
- (void)setMaxRecordedDuration:(CMTime)value {
    if (CMTIME_IS_VALID(value) && (!recordingTime(value) || value.value<0))
        MineAVCaptureRaise(NSInvalidArgumentException,@"Invalid maximum recording duration.");
    @synchronized(self) { _maxRecordedDuration=value; }
}
- (int64_t)maxRecordedFileSize { @synchronized(self) { return _maxRecordedFileSize; } }
- (void)setMaxRecordedFileSize:(int64_t)value {
    if (value<0) MineAVCaptureRaise(NSInvalidArgumentException,@"Invalid maximum recording size.");
    @synchronized(self) { _maxRecordedFileSize=value; }
}
- (void)mineNotifyRecording:(SEL)selector {
    id<AVCaptureFileOutputRecordingDelegate> delegate=_recordingDelegate;
    if (![delegate respondsToSelector:selector]) return;
    NSURL *url=_recordingURL;NSArray *connections=_recordingConnections;
    dispatch_async(_recordingEvents,^{ @autoreleasepool {
        if (selector==@selector(captureOutput:didStartRecordingToOutputFileAtURL:fromConnections:))
            [delegate captureOutput:self didStartRecordingToOutputFileAtURL:url fromConnections:connections];
        else if (selector==@selector(captureOutput:didPauseRecordingToOutputFileAtURL:fromConnections:))
            [delegate captureOutput:self didPauseRecordingToOutputFileAtURL:url fromConnections:connections];
        else [delegate captureOutput:self didResumeRecordingToOutputFileAtURL:url fromConnections:connections];
    }});
}
- (void)mineRefreshFileSize {
    struct stat info;
    const char *path=_recordingURL.fileSystemRepresentation;
    _fileSize=path && stat(path,&info)==0 ? (int64_t)info.st_size : 0;
}
- (void)mineClearPriming {
    ++_primingGeneration;
    [_primingSamples release];_primingSamples=nil;_primingBytes=0;
    for (NSUInteger i=0;i<MineRecordingTrackCount;++i) _tracks[i].firstPTS=kCMTimeInvalid;
}
- (void)mineFinishWithError:(NSError *)failure preserveFile:(BOOL)preserve {
    if (!_recording) return;
    _recording=_paused=_resuming=NO;_finishing=YES;
    NSURL *url=[_recordingURL retain];
    NSArray *connections=[_recordingConnections retain];
    id<AVCaptureFileOutputRecordingDelegate> delegate=[_recordingDelegate retain];
    AVAssetWriter *writer=[_writer retain];
    [_recordingDelegate release];_recordingDelegate=nil;
    [_recordingConnections release];_recordingConnections=nil;
    [self mineClearPriming];
    for (NSUInteger i=0;i<MineRecordingTrackCount;++i) [_tracks[i].input release];
    memset(_tracks,0,sizeof(_tracks));
    [_writer release];_writer=nil;
    dispatch_async(_recordingEvents,^{ @autoreleasepool {
        NSError *result=failure;
        BOOL complete=NO;
        if (!failure || preserve) {
            if (writer.status==AVAssetWriterStatusWriting && [writer finishWriting]) complete=YES;
            else result=writer.error ?: failure ?: recordingError(-11800,@"The capture movie could not be finalized.");
        }
        if (!complete) [writer cancelWriting];
        if (complete && failure) {
            NSMutableDictionary *info=[NSMutableDictionary dictionaryWithDictionary:failure.userInfo ?: @{}];
            info[AVErrorRecordingSuccessfullyFinishedKey]=@YES;
            result=[NSError errorWithDomain:failure.domain code:failure.code userInfo:info];
        }
        @synchronized(self) { [self mineRefreshFileSize];_finishing=NO; }
        [delegate captureOutput:self didFinishRecordingToOutputFileAtURL:url fromConnections:connections error:result];
    }});
    [writer release];[delegate release];[connections release];[url release];
}
- (void)mineBeginPriming {
    _primingSamples=[NSMutableArray new];
    uint64_t generation=++_primingGeneration;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW,recordingPrimingTimeout),_recordingEvents,^{ @autoreleasepool {
        @synchronized(self) {
            if (_recording && _primingGeneration==generation)
                [self mineFinishWithError:recordingError(-11800,@"An active recording track did not produce a sample in time.")
                             preserveFile:recordingTime(_start)];
        }
    }});
}
- (void)startRecordingToOutputFileURL:(NSURL *)url recordingDelegate:(id<AVCaptureFileOutputRecordingDelegate>)delegate {
    if (![url isKindOfClass:NSURL.class] || !url.isFileURL ||
        ![delegate respondsToSelector:@selector(captureOutput:didFinishRecordingToOutputFileAtURL:fromConnections:error:)])
        MineAVCaptureRaise(NSInvalidArgumentException,@"Recording requires a local file URL and completion delegate.");
    NSArray *connections;
    uint64_t generation;
    @synchronized(self) { connections=self.connections;generation=_deliveryGeneration; }
    NSMutableArray *active=[NSMutableArray array];
    for (AVCaptureConnection *connection in connections)
        if (connection.active) [active addObject:connection];
    @synchronized(self) {
        if (_recording || _finishing) MineAVCaptureRaise(NSGenericException,@"A capture recording is already active.");
        if (_deliveryGeneration!=generation) [active removeAllObjects];
        for (AVCaptureConnection *connection in active) {
            AVMediaType type=connection.inputPorts.firstObject.mediaType;
            if (![type isEqual:AVMediaTypeVideo] && ![type isEqual:AVMediaTypeAudio]) continue;
            MineRecordingTrack *track=&_tracks[recordingTrackIndex(type)];
            if (track->connection) continue;
            track->connection=connection;
            track->firstPTS=track->lastPTS=track->lastEnd=kCMTimeInvalid;
        }
        [_recordingURL release];_recordingURL=[url copy];
        _recordingDelegate=[delegate retain];_recordingConnections=[active copy];_recording=YES;
        _start=_lastEnd=_pausedAt=kCMTimeInvalid;_pausedOffset=_duration=kCMTimeZero;_fileSize=0;
        if (!active.count) {
            [self mineFinishWithError:recordingError(-11803,@"No active capture connection is available.") preserveFile:NO];
            return;
        }
        NSError *error=nil;
        _writer=[[AVAssetWriter alloc] initWithURL:url fileType:AVFileTypeQuickTimeMovie error:&error];
        if (!_writer) { [self mineFinishWithError:error preserveFile:NO];return; }
        _writer.metadata=[self mineRecordingMetadata];
        _writer.movieFragmentInterval=[self mineRecordingFragmentInterval];
        [self mineBeginPriming];
    }
}
- (void)stopRecording { @synchronized(self) { [self mineFinishWithError:nil preserveFile:YES]; } }
- (void)pauseRecording {
    @synchronized(self) {
        if (!_recording || _paused) return;
        if (!_resuming) _pausedAt=recordingTime(_lastEnd) ? CMTimeAdd(_lastEnd,_pausedOffset) : kCMTimeInvalid;
        _paused=YES;_resuming=NO;
        [self mineClearPriming];
        [self mineNotifyRecording:@selector(captureOutput:didPauseRecordingToOutputFileAtURL:fromConnections:)];
    }
}
- (void)resumeRecording {
    @synchronized(self) {
        if (!_recording || !_paused) return;
        _paused=NO;_resuming=recordingTime(_pausedAt);
        [self mineBeginPriming];
        [self mineNotifyRecording:@selector(captureOutput:didResumeRecordingToOutputFileAtURL:fromConnections:)];
    }
}
- (NSArray *)mineRecordingMetadata { return nil; }
- (CMTime)mineRecordingFragmentInterval { return kCMTimeInvalid; }
- (NSDictionary *)mineRecordingSettings:(AVCaptureConnection *)connection sample:(CMSampleBufferRef)sample { (void)connection;(void)sample;return nil; }
- (BOOL)mineConfigureTrack:(MineRecordingTrack *)track type:(AVMediaType)type sample:(CMSampleBufferRef)sample {
    NSDictionary *settings=[self mineRecordingSettings:track->connection sample:sample];
    AVAssetWriterInput *input=[AVAssetWriterInput assetWriterInputWithMediaType:type outputSettings:settings
                             sourceFormatHint:CMSampleBufferGetFormatDescription(sample)];
    input.expectsMediaDataInRealTime=YES;
    if (![_writer canAddInput:input]) {
        [self mineFinishWithError:recordingError(-11838,@"A capture track cannot be encoded with the requested movie settings.")
                     preserveFile:NO];
        return NO;
    }
    [_writer addInput:input];track->input=[input retain];
    return YES;
}
- (void)mineAppendRecordingSample:(CMSampleBufferRef)sample {
    AVMediaType type=mineCaptureSampleType(sample);
    MineRecordingTrack *track=&_tracks[recordingTrackIndex(type)];
    if (track->atLimit) return;
    CMTime sourcePTS=CMSampleBufferGetPresentationTimeStamp(sample);
    CMTime pts=CMTimeSubtract(sourcePTS,_pausedOffset);
    if (recordingTime(track->lastPTS) && CMTimeCompare(pts,track->lastPTS)<=0) return;
    CMTime duration=CMSampleBufferGetDuration(sample);
    CVPixelBufferRef image=CMSampleBufferGetImageBuffer(sample);
    if (image && (!recordingTime(duration) || duration.value<=0)) {
        // Match the writer's default for providers that omit video frame duration.
        double rate=[track->input.outputSettings[AVVideoCompressionPropertiesKey][AVVideoExpectedSourceFrameRateKey] doubleValue];
        duration=CMTimeMakeWithSeconds(1/(rate>0 && rate<=1000 ? rate : 30),1000000);
    }
    CMTime maximum=_maxRecordedDuration;
    BOOL limited=recordingTime(maximum);
    CMTime remaining=limited ? CMTimeSubtract(maximum,CMTimeSubtract(pts,_start)) : kCMTimeInvalid;
    if (limited && remaining.value<=0) {
        track->atLimit=YES;
    } else {
        BOOL shorten=limited && recordingTime(duration) && CMTimeCompare(duration,remaining)>0;
        CMSampleBufferRef adjusted=NULL;
        if (shorten && [type isEqual:AVMediaTypeAudio]) {
            CMFormatDescriptionRef format=CMSampleBufferGetFormatDescription(sample);
            const AudioStreamBasicDescription *asbd=CMAudioFormatDescriptionGetStreamBasicDescription(format);
            CMTime frames=asbd ? CMTimeConvertScale(remaining,(int32_t)asbd->mSampleRate,kCMTimeRoundingMethod_RoundTowardZero) : kCMTimeInvalid;
            if (recordingTime(frames) && frames.value==0) {
                track->atLimit=YES;
            } else if (recordingTime(frames) && frames.value>0 && asbd->mBytesPerFrame) {
                CMBlockBufferRef data=NULL;
                size_t frameBytes=asbd->mBytesPerFrame;
                CMSampleTimingInfo timing={CMTimeMake(1,frames.timescale),pts,kCMTimeInvalid};
                if (!CMBlockBufferCreateWithBufferReference(NULL,CMSampleBufferGetDataBuffer(sample),0,
                                                            (size_t)frames.value*frameBytes,0,&data))
                    CMSampleBufferCreateReady(NULL,data,format,frames.value,1,&timing,1,&frameBytes,&adjusted);
                if (data) CFRelease(data);
                duration=CMTimeMake(frames.value,frames.timescale);
            }
        } else if (shorten || _pausedOffset.value) {
            CMSampleTimingInfo timing={0};
            if (!CMSampleBufferGetSampleTimingInfo(sample,0,&timing)) {
                timing.presentationTimeStamp=pts;
                if (recordingTime(timing.decodeTimeStamp)) timing.decodeTimeStamp=CMTimeSubtract(timing.decodeTimeStamp,_pausedOffset);
                if (shorten) duration=timing.duration=remaining;
                CMSampleBufferCreateCopyWithNewTiming(NULL,sample,1,&timing,&adjusted);
            }
        }
        if (!track->atLimit) {
            if (((shorten || _pausedOffset.value) && !adjusted) ||
                ![track->input appendSampleBuffer:adjusted ?: sample]) {
                if (adjusted) CFRelease(adjusted);
                [self mineFinishWithError:_writer.error ?: recordingError(-11800,@"A capture sample could not be recorded.")
                             preserveFile:NO];
                return;
            }
            if (adjusted) CFRelease(adjusted);
            track->lastPTS=pts;
            track->lastEnd=recordingTime(duration) && duration.value>0 ? CMTimeAdd(pts,duration) : pts;
            if (!recordingTime(_lastEnd) || CMTimeCompare(track->lastEnd,_lastEnd)>0) _lastEnd=track->lastEnd;
            _duration=CMTimeSubtract(_lastEnd,_start);
            track->atLimit=limited && (shorten || CMTimeCompare(CMTimeSubtract(track->lastEnd,_start),maximum)>=0);
        }
    }
    if (limited && track->atLimit &&
        (!_tracks[0].connection || _tracks[0].atLimit) && (!_tracks[1].connection || _tracks[1].atLimit)) {
        [self mineFinishWithError:recordingError(-11810,@"The capture reached its maximum recording duration.") preserveFile:YES];
    } else if (_maxRecordedFileSize) {
        [self mineRefreshFileSize];
        if (_fileSize>=_maxRecordedFileSize)
            [self mineFinishWithError:recordingError(-11811,@"The capture reached its maximum file size.") preserveFile:YES];
    }
}
- (void)minePrimeRecordingSample:(CMSampleBufferRef)sample track:(MineRecordingTrack *)track type:(AVMediaType)type {
    CMTime pts=CMSampleBufferGetPresentationTimeStamp(sample);
    if (!recordingTime(track->firstPTS)) {
        track->firstPTS=pts;
        if (!track->input && ![self mineConfigureTrack:track type:type sample:sample]) return;
    }
    CVPixelBufferRef image=CMSampleBufferGetImageBuffer(sample);
    size_t bytes=image ? CVPixelBufferGetDataSize(image) : CMSampleBufferGetTotalSampleSize(sample);
    if (_primingSamples.count>=MineRecordingMaxPrimingSamples || bytes>recordingPrimingBytes-_primingBytes) {
        [self mineFinishWithError:recordingError(-11800,@"The active capture tracks could not be aligned within the recording buffer.")
                     preserveFile:recordingTime(_start)];
        return;
    }
    [_primingSamples addObject:(id)sample];_primingBytes+=bytes;
    CMTime firstPTS=kCMTimeInvalid;
    for (NSUInteger i=0;i<MineRecordingTrackCount;++i) {
        MineRecordingTrack *candidate=&_tracks[i];
        if (!candidate->connection || candidate->atLimit) continue;
        if (!recordingTime(candidate->firstPTS)) return;
        if (!recordingTime(firstPTS) || CMTimeCompare(candidate->firstPTS,firstPTS)<0) firstPTS=candidate->firstPTS;
    }
    if (!recordingTime(_start)) {
        if (![_writer startWriting]) { [self mineFinishWithError:_writer.error preserveFile:NO];return; }
        [_writer startSessionAtSourceTime:firstPTS];_start=firstPTS;
        [self mineNotifyRecording:@selector(captureOutput:didStartRecordingToOutputFileAtURL:fromConnections:)];
    } else if (_resuming) {
        if (CMTimeCompare(firstPTS,_pausedAt)>0)
            _pausedOffset=CMTimeAdd(_pausedOffset,CMTimeSubtract(firstPTS,_pausedAt));
        _resuming=NO;
    }
    NSArray *samples=[_primingSamples retain];
    [self mineClearPriming];
    for (id pending in samples) {
        if (!_recording) break;
        [self mineAppendRecordingSample:(CMSampleBufferRef)pending];
    }
    [samples release];
}
- (BOOL)mineDeliver:(CMSampleBufferRef)sample {
    AVMediaType type=mineCaptureSampleType(sample);
    if (!type || !recordingTime(CMSampleBufferGetPresentationTimeStamp(sample))) return YES;
    @synchronized(self) {
        if (!_recording || _paused) return YES;
        MineRecordingTrack *track=&_tracks[recordingTrackIndex(type)];
        if (!track->atLimit && [track->connection mineAllowsMediaType:type]) {
            if (_primingSamples) [self minePrimeRecordingSample:sample track:track type:type];
            else [self mineAppendRecordingSample:sample];
        }
    }
    return YES;
}
- (void)mineStopDelivery { [self mineStopDeliveryWithError:nil]; }
- (void)mineStopDeliveryWithError:(NSError *)error {
    @synchronized(self) {
        ++_deliveryGeneration;
        [self mineFinishWithError:error preserveFile:YES];
    }
}
- (void)dealloc {
    [_writer cancelWriting];[_writer release];[self mineClearPriming];
    for (NSUInteger i=0;i<MineRecordingTrackCount;++i) [_tracks[i].input release];
    [_recordingDelegate release];[_recordingConnections release];[_recordingURL release];
    if (_recordingEvents) dispatch_release(_recordingEvents);
    [super dealloc];
}
@end

@implementation AVCaptureMovieFileOutput {
    NSMutableDictionary<NSString *,NSDictionary *> *_settings;
    NSArray *_metadata;
    CMTime _movieFragmentInterval;
}
- (instancetype)init {
    if ((self=[super init])) { _settings=[NSMutableDictionary new];_movieFragmentInterval=CMTimeMake(10,1); }
    return self;
}
- (NSArray *)mineMediaTypes { return @[AVMediaTypeVideo,AVMediaTypeAudio]; }
- (NSArray *)mineRecordingMetadata { return self.metadata; }
- (CMTime)mineRecordingFragmentInterval { return self.movieFragmentInterval; }
- (NSArray *)metadata { @synchronized(self) { return [[_metadata retain] autorelease]; } }
- (void)setMetadata:(NSArray *)metadata {
    @synchronized(self) { NSArray *copy=[metadata copy];[_metadata release];_metadata=copy; }
}
- (CMTime)movieFragmentInterval { @synchronized(self) { return _movieFragmentInterval; } }
- (void)setMovieFragmentInterval:(CMTime)value {
    if (!MineAVMovieFragmentIntervalMicros(value,NULL))
        MineAVCaptureRaise(NSInvalidArgumentException,@"A movie fragment interval must be a positive, representable duration or kCMTimeInvalid.");
    @synchronized(self) { _movieFragmentInterval=value; }
}
- (NSArray *)availableVideoCodecTypes { return @[AVVideoCodecH264]; }
- (NSArray *)supportedOutputSettingsKeysForConnection:(AVCaptureConnection *)connection {
    if (![self.connections containsObject:connection]) return @[];
    NSString *type=connection.inputPorts.firstObject.mediaType;
    if ([type isEqual:AVMediaTypeVideo]) return @[AVVideoCodecKey,AVVideoCompressionPropertiesKey,AVVideoColorPropertiesKey];
    return @[AVFormatIDKey, AVSampleRateKey, AVNumberOfChannelsKey,
             AVEncoderBitRateKey, AVEncoderBitRatePerChannelKey];
}
- (NSDictionary *)outputSettingsForConnection:(AVCaptureConnection *)connection {
    if (![self.connections containsObject:connection]) return nil;
    @synchronized(self) { return [[_settings[connection.inputPorts.firstObject.mediaType] retain] autorelease]; }
}
- (void)setOutputSettings:(NSDictionary *)settings forConnection:(AVCaptureConnection *)connection {
    if (![self.connections containsObject:connection] || (settings && ![settings isKindOfClass:NSDictionary.class]))
        MineAVCaptureRaise(NSInvalidArgumentException,@"Invalid capture movie connection or settings.");
    NSString *type=connection.inputPorts.firstObject.mediaType;
    @synchronized(self) {
        if (self.recording) MineAVCaptureRaise(NSGenericException,@"Stop recording before changing capture settings.");
        if (settings) _settings[type]=[[settings copy] autorelease];
        else [_settings removeObjectForKey:type];
    }
}
- (NSDictionary *)mineRecordingSettings:(AVCaptureConnection *)connection sample:(CMSampleBufferRef)sample {
    NSDictionary *specified=[self outputSettingsForConnection:connection];
    CMFormatDescriptionRef format=CMSampleBufferGetFormatDescription(sample);
    NSMutableDictionary *settings=[NSMutableDictionary dictionary];
    if ([mineCaptureSampleType(sample) isEqual:AVMediaTypeVideo]) {
        if (!CMSampleBufferGetImageBuffer(sample) && !specified.count) return nil;
        CMVideoDimensions size=CMVideoFormatDescriptionGetDimensions(format);
        settings[AVVideoCodecKey]=AVVideoCodecH264;settings[AVVideoWidthKey]=@(size.width);settings[AVVideoHeightKey]=@(size.height);
    } else {
        const AudioStreamBasicDescription *audio=CMAudioFormatDescriptionGetStreamBasicDescription(format);
        if (!audio) return nil;
        settings[AVFormatIDKey]=@(kAudioFormatMPEG4AAC);settings[AVSampleRateKey]=@(audio->mSampleRate);
        settings[AVNumberOfChannelsKey]=@(audio->mChannelsPerFrame);
    }
    if (specified) [settings addEntriesFromDictionary:specified];
    return settings;
}
- (void)dealloc { [_settings release];[_metadata release];[super dealloc]; }
@end
