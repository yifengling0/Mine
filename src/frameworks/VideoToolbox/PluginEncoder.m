/* SPDX-License-Identifier: MIT */
#import "PluginEncoder.h"
#import "CodecRegistry.h"
#include <stdio.h>
#include <stdlib.h>

#if defined(__x86_64__) || defined(__i386__)
#pragma pack(push, 4)
#endif
typedef struct {
    uint32_t version;
    OSStatus (*start)(CMBaseObjectRef, void *, CMVideoDimensions, CFAllocatorRef);
    OSStatus (*encode)(CMBaseObjectRef, void *, CVImageBufferRef, CMTime, CMTime, CFDictionaryRef, VTEncodeInfoFlags *);
    OSStatus (*complete)(CMBaseObjectRef, CMTime);
    OSStatus (*copySupportedProperties)(CMBaseObjectRef, CFDictionaryRef *);
} MineVTEncoderClass;
#if defined(__x86_64__) || defined(__i386__)
#pragma pack(pop)
#endif

@interface MineVTEncoderFrame : NSObject {
@public
    void *refcon;
    CMTime pts;
    CVImageBufferRef image;
}
@end
@implementation MineVTEncoderFrame
- (void)dealloc { CVPixelBufferRelease(image); [super dealloc]; }
@end

@implementation MineVTPluginEncoder {
    CMBaseObjectRef _component;
    const CMBaseVTable *_vtable;
    const MineVTEncoderClass *_methods;
    CMVideoDimensions _size;
    NSDictionary *_requested;
    CFAllocatorRef _compressedAllocator;
    CVPixelBufferPoolRef _pool;
    VTCompressionOutputCallback _callback;
    void *_context;
    NSRecursiveLock *_calls;
    NSCondition *_state;
    NSMutableDictionary *_pending;
    NSMutableArray *_presentationTimes;
    CMTime _decodeLead;
    CMTimeEpoch _decodeEpoch;
    NSString *_identity;
    BOOL _hardware, _invalid, _started;
    OSStatus _pixelAttributesError;
}
- (instancetype)initWithComponent:(CMBaseObjectRef)component entry:(MineVTCodec *)entry
                             size:(CMVideoDimensions)size attributes:(NSDictionary *)attributes
                        allocator:(CFAllocatorRef)allocator callback:(VTCompressionOutputCallback)callback refcon:(void *)refcon {
    if ((self=[super init])) {
        _component=(CMBaseObjectRef)CFRetain(component);
        _vtable=CMBaseObjectGetVTable(component);
        _methods=_vtable->derivedClass;
        _size=size; _requested=[attributes copy];
        _compressedAllocator=(CFAllocatorRef)CFRetain(allocator);
        _callback=callback; _context=refcon;
        _identity=[entry.identity copy];
        _hardware=[(entry.info[@"IsHardwareAccelerated"] ?: entry.info[@"CMMatchingInfo"][@"IsHardwareAccelerated"]) boolValue];
        _calls=[NSRecursiveLock new]; _state=[NSCondition new]; _pending=[NSMutableDictionary new];
    }
    return self;
}
- (OSStatus)prepare {
    [_calls lock];
    @try {
        if (_invalid) return kVTInvalidSessionErr;
        if (_started) return 0;
        if (!_methods || !_methods->start || !_methods->encode) return kVTCouldNotFindVideoEncoderErr;
        _pixelAttributesError=0;
        OSStatus status=_methods->start(_component,self,_size,_compressedAllocator);
        if (!status) status=_pixelAttributesError;
        if (!status) _started=YES;
        return status;
    } @finally { [_calls unlock]; }
}
- (OSStatus)configurePixelPool:(NSDictionary *)requirements {
    if (![requirements isKindOfClass:NSDictionary.class]) return kVTParameterErr;
    NSMutableDictionary *attributes=[[requirements mutableCopy] autorelease];
    if (_requested) [attributes addEntriesFromDictionary:_requested];
    NSString *key=(id)kCVPixelBufferPixelFormatTypeKey;
    id allowed=requirements[key], requested=_requested[key];
    NSArray *offered=[allowed isKindOfClass:NSArray.class] ? allowed : allowed ? @[allowed] : nil;
    NSArray *wanted=[requested isKindOfClass:NSArray.class] ? requested : requested ? @[requested] : offered;
    if (!wanted) return kVTPixelTransferNotSupportedErr;
    if (!attributes[(id)kCVPixelBufferWidthKey]) attributes[(id)kCVPixelBufferWidthKey]=@(_size.width);
    if (!attributes[(id)kCVPixelBufferHeightKey]) attributes[(id)kCVPixelBufferHeightKey]=@(_size.height);
    CVPixelBufferPoolRef pool=NULL;
    OSStatus error=kVTPixelTransferNotSupportedErr;
    for (id candidate in wanted) {
        if (![candidate isKindOfClass:NSNumber.class] || (offered && ![offered containsObject:candidate])) continue;
        attributes[key]=candidate;
        error=CVPixelBufferPoolCreate(NULL,NULL,(CFDictionaryRef)attributes,&pool);
        if (!error) break;
    }
    if (error) return error;
    [_state lock];
    if (_invalid) error=kVTInvalidSessionErr;
    else { CVPixelBufferPoolRef old=_pool; _pool=pool; pool=old; }
    [_state unlock];
    CFRelease(pool);
    return error;
}
- (OSStatus)setPixelAttributes:(NSDictionary *)requirements {
    [_calls lock];
    @try {
        _pixelAttributesError=[self configurePixelPool:requirements];
        return _pixelAttributesError;
    } @finally { [_calls unlock]; }
}
- (CVPixelBufferPoolRef)pool {
    if ([self prepare]) return NULL;
    [_state lock];
    CVPixelBufferPoolRef pool=(CVPixelBufferPoolRef)[[(id)_pool retain] autorelease];
    [_state unlock];
    return pool;
}
- (OSStatus)emit:(void *)frame status:(OSStatus)status flags:(VTEncodeInfoFlags)flags sample:(CMSampleBufferRef)sample {
    if (!frame) return kVTParameterErr;
    if (!sample && !status) flags|=kVTEncodeInfo_FrameDropped;
    if (getenv("MINE_TRACE_VIDEO_ENCODE"))
        fprintf(stderr,"mine: component encoder output frame=%p status=%d flags=%u sample=%p\n",frame,status,flags,sample);
    NSValue *key=[NSValue valueWithPointer:frame];
    [_state lock];
    MineVTEncoderFrame *record=[_pending[key] retain];
    if (record) [_pending removeObjectForKey:key];
    BOOL invalid=_invalid; [_state broadcast]; [_state unlock];
    if (!record) return invalid ? kVTInvalidSessionErr : kVTParameterErr;
    @try { _callback(_context,record->refcon,status,flags,sample); }
    @finally { [record release]; }
    return 0;
}
- (OSStatus)encode:(CVImageBufferRef)image pts:(CMTime)pts duration:(CMTime)duration
           options:(CFDictionaryRef)options refcon:(void *)refcon flags:(VTEncodeInfoFlags *)out {
    if (out) *out=0;
    if (!image || !CMTIME_IS_NUMERIC(pts) || pts.timescale<=0 ||
        (CMTIME_IS_VALID(duration) && (!CMTIME_IS_NUMERIC(duration) || duration.timescale<=0 || duration.value<0)) ||
        (options && ![(id)options isKindOfClass:NSDictionary.class])) return kVTParameterErr;
    [self retain]; [_calls lock];
    @try {
        OSStatus status=[self prepare];
        if (status) return status;
        MineVTEncoderFrame *frame=[MineVTEncoderFrame new];
        if (!frame) return kVTAllocationFailedErr;
        @try {
            frame->refcon=refcon; frame->pts=pts; frame->image=CVPixelBufferRetain(image);
            NSValue *key=[NSValue valueWithPointer:frame];
            [_state lock]; _pending[key]=frame; [_state unlock];
            VTEncodeInfoFlags flags=0;
            status=_methods->encode(_component,frame,image,pts,duration,options,&flags);
            [_state lock]; BOOL pending=_pending[key]!=nil;
            if (status && pending) { [_pending removeObjectForKey:key]; [_state broadcast]; }
            [_state unlock];
            if (!status && pending) {
                if (flags & kVTEncodeInfo_FrameDropped) [self emit:frame status:0 flags:flags sample:NULL];
                else flags |= kVTEncodeInfo_Asynchronous;
            }
            if (!status && out) *out=flags;
        } @finally { [frame release]; }
        return status;
    } @finally { [_calls unlock]; [self release]; }
}
- (OSStatus)complete:(CMTime)until {
    [_calls lock];
    OSStatus status=_invalid ? kVTInvalidSessionErr : 0;
    if (!status && _started && _methods->complete) status=_methods->complete(_component,until);
    [_calls unlock];
    if (status) return status;
    [_state lock];
    @try {
        for (;;) {
            if (_invalid) return kVTInvalidSessionErr;
            BOOL pending=NO;
            for (MineVTEncoderFrame *frame in _pending.allValues)
                if (!CMTIME_IS_NUMERIC(until) || CMTimeCompare(frame->pts,until)<=0) { pending=YES; break; }
            if (!pending) return 0;
            [_state wait];
        }
    } @finally { [_state unlock]; }
}
- (OSStatus)copyProperty:(CFStringRef)key allocator:(CFAllocatorRef)allocator out:(CFTypeRef *)out {
    [_calls lock];
    @try {
        if (_invalid) return kVTInvalidSessionErr;
        if (CFEqual(key,kVTVideoEncoderSpecification_EncoderID)) { *out=CFRetain(_identity); return 0; }
        if (CFEqual(key,kVTCompressionPropertyKey_UsingHardwareAcceleratedVideoEncoder)) {
            *out=CFRetain(_hardware ? kCFBooleanTrue : kCFBooleanFalse); return 0;
        }
        if (CFEqual(key,kVTCompressionPropertyKey_NumberOfPendingFrames)) {
            [_state lock];
            int count = (int)_pending.count;
            [_state unlock];
            *out = CFNumberCreate(allocator, kCFNumberIntType, &count);
            return *out ? 0 : kVTAllocationFailedErr;
        }
        return _vtable->baseClass->copyProperty ? _vtable->baseClass->copyProperty(_component,key,allocator,out) : kVTPropertyNotSupportedErr;
    } @finally { [_calls unlock]; }
}
- (OSStatus)copySupportedProperties:(CFDictionaryRef *)out {
    [_calls lock];
    @try {
        if (_invalid) return kVTInvalidSessionErr;
        return _methods && _methods->version>=1 && _methods->copySupportedProperties ?
            _methods->copySupportedProperties(_component,out) : kVTPropertyNotSupportedErr;
    } @finally { [_calls unlock]; }
}
- (OSStatus)setProperty:(CFStringRef)key value:(CFTypeRef)value {
    [_calls lock];
    @try {
        if (_invalid) return kVTInvalidSessionErr;
        if (CFEqual(key,kVTCompressionPropertyKey_NumberOfPendingFrames)) return kVTPropertyReadOnlyErr;
        return _vtable->baseClass->setProperty ? _vtable->baseClass->setProperty(_component,key,value) : kVTPropertyNotSupportedErr;
    } @finally { [_calls unlock]; }
}
- (void)invalidate {
    [_calls lock]; [_state lock];
    if (_invalid) { [_state unlock]; [_calls unlock]; return; }
    _invalid=YES;
    NSArray *pending=[_pending.allValues copy];
    [_pending removeAllObjects]; [_state broadcast]; [_state unlock];
    if (_vtable->baseClass->invalidate) _vtable->baseClass->invalidate(_component);
    [_calls unlock];
    @try {
        for (MineVTEncoderFrame *frame in pending)
            _callback(_context,frame->refcon,kVTInvalidSessionErr,kVTEncodeInfo_FrameDropped,NULL);
    } @finally { [pending release]; }
}
- (OSStatus)createBlock:(size_t)bytes out:(CMBlockBufferRef *)out {
    if (!out) return kVTParameterErr;
    *out=NULL;
    [_state lock]; BOOL invalid=_invalid; [_state unlock];
    if (invalid) return kVTInvalidSessionErr;
    OSStatus result=CMBlockBufferCreateWithMemoryBlock(NULL,NULL,bytes,_compressedAllocator,NULL,0,bytes,kCMBlockBufferAssureMemoryNowFlag,out);
    if (getenv("MINE_TRACE_VIDEO_ENCODE"))
        fprintf(stderr,"mine: component encoder compressed block bytes=%zu status=%d\n",bytes,result);
    return result;
}
- (OSStatus)createFormat:(CMVideoCodecType)codec width:(int32_t)width height:(int32_t)height
               extensions:(CFDictionaryRef)extensions out:(CMVideoFormatDescriptionRef *)out {
    [_state lock]; BOOL invalid=_invalid; [_state unlock];
    if (invalid) return kVTInvalidSessionErr;
    return CMVideoFormatDescriptionCreate(NULL,codec,width,height,extensions,out);
}
- (OSStatus)enqueueTime:(CMTime)time {
    if (!CMTIME_IS_NUMERIC(time) || time.timescale<=0) return kVTParameterErr;
    [_state lock];
    @try {
        if (_invalid) return kVTInvalidSessionErr;
        if (!_presentationTimes) _presentationTimes=[NSMutableArray new];
        [_presentationTimes addObject:[NSValue valueWithCMTime:time]];
        return 0;
    } @finally { [_state unlock]; }
}
- (OSStatus)dequeueTime:(CMTime *)out {
    if (!out) return kVTParameterErr;
    *out=kCMTimeInvalid;
    [_state lock];
    @try {
        if (_invalid) return kVTInvalidSessionErr;
        NSValue *value=_presentationTimes.firstObject;
        if (!value) return kVTParameterErr;
        CMTime first=value.CMTimeValue;
        if (!CMTIME_IS_NUMERIC(_decodeLead) || first.epoch!=_decodeEpoch) {
            // A codec can hold several presentation times before emitting its
            // first access unit. Start its decode clock that far before the
            // presentation clock, so reordered frames can be decoded in time.
            _decodeLead=kCMTimeZero;
            _decodeEpoch=first.epoch;
            CMTime latest=[_presentationTimes.lastObject CMTimeValue];
            if (latest.epoch==first.epoch && CMTimeCompare(latest,first)>0)
                _decodeLead=CMTimeSubtract(latest,first);
        }
        *out=CMTimeSubtract(first,_decodeLead);
        [_presentationTimes removeObjectAtIndex:0];
        return 0;
    } @finally { [_state unlock]; }
}
- (void)dealloc {
    [self invalidate];
    [_state release]; [_calls release]; [_pending release]; [_presentationTimes release]; [_identity release]; [_requested release];
    CFRelease(_component); CFRelease(_compressedAllocator); CFRelease(_pool);
    [super dealloc];
}
@end

static MineVTPluginEncoder *encoderSession(void *token) {
    return [(id)token isKindOfClass:MineVTPluginEncoder.class] ? token : nil;
}
OSStatus VTEncoderSessionSetPixelBufferAttributes(void *token, CFDictionaryRef attributes) {
    MineVTPluginEncoder *session=encoderSession(token);
    return session ? [session setPixelAttributes:(NSDictionary *)attributes] : kVTParameterErr;
}
OSStatus VTEncoderSessionCreateCMBlockBuffer(void *token, size_t length, CMBlockBufferRef *out) {
    MineVTPluginEncoder *session=encoderSession(token);
    return session ? [session createBlock:length out:out] : kVTParameterErr;
}
OSStatus VTEncoderSessionCreateVideoFormatDescription(void *token, CMVideoCodecType codec, int32_t width,
                                                      int32_t height, CFDictionaryRef extensions,
                                                      CMVideoFormatDescriptionRef *out) {
    if (!out) return kVTParameterErr;
    *out=NULL;
    MineVTPluginEncoder *session=encoderSession(token);
    if (!session || (extensions && ![(id)extensions isKindOfClass:NSDictionary.class])) return kVTParameterErr;
    return [session createFormat:codec width:width height:height extensions:extensions out:out];
}
OSStatus VTEncoderSessionEmitEncodedFrame(void *token, void *frame, OSStatus status,
                                         VTEncodeInfoFlags flags, CMSampleBufferRef sample) {
    MineVTPluginEncoder *session=encoderSession(token);
    return session ? [session emit:frame status:status flags:flags sample:sample] : kVTParameterErr;
}
OSStatus VTEncoderSessionEnqueuePresentationTimeStamp(void *token, CMTime pts) {
    MineVTPluginEncoder *session=encoderSession(token);
    return session ? [session enqueueTime:pts] : kVTParameterErr;
}
OSStatus VTEncoderSessionDequeueDecodeTimeStamp(void *token, CMTime *out) {
    if (out) *out=kCMTimeInvalid;
    MineVTPluginEncoder *session=encoderSession(token);
    return session ? [session dequeueTime:out] : kVTParameterErr;
}

OSStatus MineVTCreatePluginEncoder(CFAllocatorRef allocator, CMVideoDimensions dimensions, CMVideoCodecType codec,
                                   NSDictionary *settings, NSDictionary *attributes, CFAllocatorRef compressedAllocator,
                                   VTCompressionOutputCallback callback, void *refcon, VTCompressionSessionRef *out) {
    id identity=settings[(id)kVTVideoEncoderSpecification_EncoderID];
    if (identity && ![identity isKindOfClass:NSString.class]) return kVTParameterErr;
    id required=settings[(id)kVTVideoEncoderSpecification_RequireHardwareAcceleratedVideoEncoder];
    id enabled=settings[(id)kVTVideoEncoderSpecification_EnableHardwareAcceleratedVideoEncoder];
    OSStatus status=kVTCouldNotFindVideoEncoderErr;
    for (MineVTCodec *entry in MineVTCodecs(MineCMVideoEncoderClass,codec)) {
        if (identity && ![identity isEqual:entry.identity]) continue;
        id hardware=entry.info[@"IsHardwareAccelerated"] ?: entry.info[@"CMMatchingInfo"][@"IsHardwareAccelerated"];
        if (([required boolValue] && ![hardware boolValue]) || (enabled && ![enabled boolValue] && [hardware boolValue])) continue;
        VTVideoCodecFactory create=entry.factory;
        if (!create) continue;
        CMBaseObjectRef component=NULL;
        status=create(codec,allocator,&component);
        if (!status && !VTVideoEncoderGetCMBaseObject(component)) status=kVTCouldNotFindVideoEncoderErr;
        if (!status) {
            MineVTPluginEncoder *encoder=[[MineVTPluginEncoder alloc] initWithComponent:component entry:entry
                size:dimensions attributes:attributes allocator:compressedAllocator callback:callback refcon:refcon];
            if (encoder) *out=(VTCompressionSessionRef)encoder;
            else status=kVTAllocationFailedErr;
        }
        CFRelease(component);
        if (!status) break;
    }
    return status;
}
