/* SPDX-License-Identifier: MIT -- synchronous Guest callback boundary over real
 * encoded packets. No FFmpeg worker or driver thread invokes Guest code. */
#import <VideoToolbox/VideoToolbox.h>
#import "CodecRegistry.h"
#import "PluginDecoder.h"
#import "PluginEncoder.h"
#import <Foundation/Foundation.h>
#import <mine/encode_abi.h>
#import <mine/pixel_abi.h>
#import <mine/prores_abi.h>
#include <pthread.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

@interface NSObject (MineEncodeSurface)
- (id)mineCopyMetalProducer;
- (uint64_t)mineSurfaceMetalCommand;
- (void)mineWithSharedPixelBytes:(void (^)(const void *, size_t))read;
@end

typedef struct EncodePending {
    struct EncodePending *next;
    uint64_t token;
    void *refcon;
    CMTime pts,duration;
    BOOL asynchronous;
} EncodePending;

@interface MineVTCompression : NSObject {
@public mine_encode_config config;
    uintptr_t encoder;
    CVPixelBufferPoolRef pool;
    VTCompressionOutputCallback callback;
    void *callbackRefcon;
    NSMutableDictionary *properties;
    CFDataRef packetConfiguration;
    CMVideoFormatDescriptionRef packetFormat;
    pthread_mutex_t mutex;
    EncodePending *pending;
    uint64_t nextToken;
    CMTime lastPTS;
    BOOL invalid,failed,started,checkedSliceSize,hasSliceSize,checkedMain10,hasMain10;
}
@end

@implementation MineVTCompression
- (instancetype)init {
    if ((self=[super init])) {
        pthread_mutexattr_t attr;
        pthread_mutexattr_init(&attr);pthread_mutexattr_settype(&attr,PTHREAD_MUTEX_RECURSIVE);
        int error=pthread_mutex_init(&mutex,&attr);pthread_mutexattr_destroy(&attr);
        if(error){[super dealloc];return nil;}
        properties=[NSMutableDictionary new];nextToken=1;
    }
    return self;
}
- (void)dealloc {
    VTCompressionSessionInvalidate((VTCompressionSessionRef)self);
    [properties release];CVPixelBufferPoolRelease(pool);pthread_mutex_destroy(&mutex);[super dealloc];
}
@end

static MineVTCompression *compression(VTSessionRef session) {
    return session&&[(id)session isKindOfClass:[MineVTCompression class]]?(MineVTCompression *)session:nil;
}
static BOOL isP010(OSType format) {
    return format==kCVPixelFormatType_420YpCbCr10BiPlanarVideoRange ||
           format==kCVPixelFormatType_420YpCbCr10BiPlanarFullRange;
}
static BOOL encoder_format(CMVideoCodecType codec,OSType format) {
    int prores=mine_prores_profile(codec);
    if(prores>=0)return format==kCVPixelFormatType_32BGRA || (prores>=4?format==kCVPixelFormatType_4444AYpCbCr16:
        format==kCVPixelFormatType_422YpCbCr16 || format==kCVPixelFormatType_422YpCbCr10BiPlanarVideoRange);
    return format==kCVPixelFormatType_32BGRA || format==kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange ||
           format==kCVPixelFormatType_420YpCbCr8BiPlanarFullRange || (codec==kCMVideoCodecType_HEVC && isP010(format)) ||
           (codec==kCMVideoCodecType_H264 && format==kCVPixelFormatType_422YpCbCr8);
}
static BOOL full_range(OSType format) {
    return format==kCVPixelFormatType_420YpCbCr8BiPlanarFullRange || format==kCVPixelFormatType_420YpCbCr10BiPlanarFullRange;
}
static BOOL set_hdr10(mine_hdr10_metadata *hdr,uint32_t flag,id data) {
    BOOL mastering=flag==MINE_HDR10_MASTERING;
    uint8_t *bytes=mastering?hdr->mastering:hdr->light;
    size_t size=mastering?sizeof(hdr->mastering):sizeof(hdr->light);
    if(!data) {
        hdr->flags&=~flag;
        memset(bytes,0,size);
        return YES;
    }
    if(![data isKindOfClass:NSData.class] || [data length]!=size)return NO;
    memcpy(bytes,[data bytes],size);
    hdr->flags|=flag;
    return mine_hdr10_valid(hdr);
}
static OSStatus host_error(int status) {
    if(!status)return 0;
    return status==MINE_ENCODE_UNAVAILABLE?kVTVideoEncoderNotAvailableNowErr:
        status==MINE_ENCODE_UNSUPPORTED?kVTPixelTransferNotSupportedErr:
        status==MINE_ENCODE_INVALID?kVTParameterErr:kVTVideoEncoderMalfunctionErr;
}
static BOOL numeric(id value,double *out) {
    if(![value isKindOfClass:[NSNumber class]])return NO;
    double number=[value doubleValue];if(!__builtin_isfinite(number))return NO;
    *out=number;return YES;
}
static BOOL key_is(CFStringRef key,const char *name) {
    return [(NSString *)key isEqualToString:[NSString stringWithUTF8String:name]];
}
static BOOL valid_time(CMTime time) {
    return CMTIME_IS_VALID(time)&&!(time.flags&kCMTimeFlags_ImpliedValueFlagsMask)&&time.timescale>0;
}
static int64_t microseconds(CMTime time) {
    if(!valid_time(time))return INT64_MIN;
    __int128 value=(__int128)time.value*1000000/time.timescale;
    return value>INT64_MAX||value<=INT64_MIN?INT64_MIN:(int64_t)value;
}
// Byte-sized H.264 slices are optional even on NVENC devices which expose the option.
static int openSliceEncoder(const mine_encode_config *config, uintptr_t *encoder) {
    const char *forced = getenv("MINE_VIDEO_ENCODER");
    if (config->preferred_backend == MINE_ENCODE_BACKEND_VAAPI ||
        (forced && *forced && strcmp(forced, "nvenc")) || !(mine_encode_register() & 2))
        return MINE_ENCODE_UNSUPPORTED;
    int status = mine_encode_create(config, encoder);
    if (!status) status = mine_encode_prepare(*encoder);
    if (status) {
        mine_encode_destroy(*encoder);
        *encoder = 0;
    }
    return status;
}
static BOOL supportsSliceSize(MineVTCompression *session) {
    if (session->config.codec != kCMVideoCodecType_H264) return NO;
    if (!session->checkedSliceSize) {
        mine_encode_config trial = session->config;
        trial.max_h264_slice_bytes = 1500;
        uintptr_t candidate = 0;
        session->hasSliceSize = openSliceEncoder(&trial, &candidate) == 0;
        mine_encode_destroy(candidate);
        session->checkedSliceSize = YES;
    }
    return session->hasSliceSize;
}
static BOOL supportsMain10(MineVTCompression *session) {
    if(session->started && session->config.profile==MINE_ENCODE_HEVC_MAIN10)return YES;
    if(!session->checkedMain10) {
        mine_encode_config trial=session->config;
        trial.profile=MINE_ENCODE_HEVC_MAIN10;
        trial.pixel_format=kCVPixelFormatType_420YpCbCr10BiPlanarVideoRange;
        trial.color_range=0;
        uintptr_t candidate=0;
        int result=mine_encode_create(&trial,&candidate);
        session->hasMain10=!result && !mine_encode_prepare(candidate);
        mine_encode_destroy(candidate);
        session->checkedMain10=YES;
    }
    return session->hasMain10;
}
static OSStatus ensure_encoder(MineVTCompression *s) {
    if(s->invalid)return kVTInvalidSessionErr;
    if(s->failed)return kVTVideoEncoderMalfunctionErr;
    if(s->encoder)return 0;
    int result=mine_encode_create(&s->config,&s->encoder);
    return result?host_error(result):0;
}
static EncodePending **find_pending(MineVTCompression *s,uint64_t token) {
    EncodePending **link=&s->pending;
    while(*link&&(*link)->token!=token)link=&(*link)->next;
    return link;
}
static void fail_pending(MineVTCompression *s,OSStatus status) {
    s->failed=YES;
    while(s->pending&&!s->invalid) {
        EncodePending *p=s->pending;s->pending=p->next;
        void *refcon=p->refcon;VTEncodeInfoFlags flags=kVTEncodeInfo_FrameDropped|(p->asynchronous?kVTEncodeInfo_Asynchronous:0);
        free(p);s->callback(s->callbackRefcon,refcon,status,flags,NULL);
    }
}
static OSStatus hevc_description(const uint8_t *data, size_t size, NSDictionary *extensions,
                                 CMVideoFormatDescriptionRef *out) {
    const uint8_t *sets[64];
    size_t lengths[64], count=0;
    while(size) {
        if(size<4 || count==64)return kVTVideoEncoderMalfunctionErr;
        const size_t length=((size_t)data[0]<<24)|((size_t)data[1]<<16)|((size_t)data[2]<<8)|data[3];
        if(length<3 || length>size-4)return kVTVideoEncoderMalfunctionErr;
        sets[count]=data+4;
        lengths[count++]=length;
        data+=length+4;
        size-=length+4;
    }
    return CMVideoFormatDescriptionCreateFromHEVCParameterSets(NULL,count,sets,lengths,4,
                                                             (CFDictionaryRef)extensions,out);
}
static OSStatus update_packet_format(MineVTCompression *s,const mine_encode_packet *packet) {
    int prores=mine_prores_profile(s->config.codec);
    if(s->packetFormat && (prores>=0 || (CFDataGetLength(s->packetConfiguration)==packet->avcc_size &&
       !memcmp(CFDataGetBytePtr(s->packetConfiguration),packet->avcc,packet->avcc_size))))return 0;
    CFDataRef configuration=prores>=0 ? NULL : CFDataCreate(NULL,packet->avcc,packet->avcc_size);
    if(prores<0 && !configuration)return kVTAllocationFailedErr;
    NSMutableDictionary *extensions=[NSMutableDictionary dictionary];
    const mine_encode_config *c=&s->config;
    CFStringRef primaries=CVColorPrimariesGetStringForIntegerCodePoint(c->color_primaries);
    CFStringRef transfer=CVTransferFunctionGetStringForIntegerCodePoint(c->color_transfer);
    CFStringRef matrix=CVYCbCrMatrixGetStringForIntegerCodePoint(c->color_matrix);
    if(primaries)extensions[(id)kCMFormatDescriptionExtension_ColorPrimaries]=(id)primaries;
    if(transfer)extensions[(id)kCMFormatDescriptionExtension_TransferFunction]=(id)transfer;
    if(matrix)extensions[(id)kCMFormatDescriptionExtension_YCbCrMatrix]=(id)matrix;
    id aspect=s->properties[(id)kVTCompressionPropertyKey_PixelAspectRatio];
    if(aspect)extensions[(id)kCMFormatDescriptionExtension_PixelAspectRatio]=aspect;
    extensions[(id)kCMFormatDescriptionExtension_FullRangeVideo]=(id)(c->color_range?kCFBooleanTrue:kCFBooleanFalse);
    CMVideoFormatDescriptionRef format=NULL;
    OSStatus status;
    if(prores>=0 || s->config.codec==kCMVideoCodecType_HEVC) {
        NSMutableDictionary *atoms=nil;
        if(c->color_range || c->color_primaries!=2 || c->color_transfer!=2 || c->color_matrix!=2) {
            const uint8_t color[]={'n','c','l','x',0,c->color_primaries,0,c->color_transfer,0,c->color_matrix,
                                    c->color_range?0x80:0};
            atoms=[NSMutableDictionary dictionaryWithObject:[NSData dataWithBytes:color length:sizeof(color)] forKey:@"colr"];
        }
        if(c->hdr10.flags) {
            if(!atoms)atoms=[NSMutableDictionary dictionary];
            if(c->hdr10.flags&MINE_HDR10_MASTERING) {
                NSData *value=[NSData dataWithBytes:c->hdr10.mastering length:sizeof(c->hdr10.mastering)];
                atoms[@"mdcv"]=value;
                extensions[(id)kCMFormatDescriptionExtension_MasteringDisplayColorVolume]=value;
            }
            if(c->hdr10.flags&MINE_HDR10_CONTENT_LIGHT) {
                NSData *value=[NSData dataWithBytes:c->hdr10.light length:sizeof(c->hdr10.light)];
                atoms[@"clli"]=value;
                extensions[(id)kCMFormatDescriptionExtension_ContentLightLevelInfo]=value;
            }
        }
        if(atoms)extensions[(id)kCMFormatDescriptionExtension_SampleDescriptionExtensionAtoms]=atoms;
        if(prores>=0) {
            extensions[(id)kCMFormatDescriptionExtension_Depth]=prores>=4?@32:@24;
            status=CMVideoFormatDescriptionCreate(NULL,c->codec,c->width,c->height,(CFDictionaryRef)extensions,&format);
        } else status=hevc_description(packet->avcc,packet->avcc_size,extensions,&format);
    } else {
        extensions[(id)kCMFormatDescriptionExtension_SampleDescriptionExtensionAtoms]=@{@"avcC":(id)configuration};
        status=CMVideoFormatDescriptionCreate(NULL,s->config.codec,s->config.width,s->config.height,
                                              (CFDictionaryRef)extensions,&format);
    }
    if(status) {
        CFRelease(configuration);
        return status;
    }
    CFRelease(s->packetConfiguration);
    CFRelease(s->packetFormat);
    s->packetConfiguration=configuration;
    s->packetFormat=format;
    return 0;
}
static OSStatus deliver_packet(MineVTCompression *s,const mine_encode_packet *packet) {
    EncodePending **link=find_pending(s,packet->token);
    BOOL prores=mine_prores_profile(s->config.codec)>=0;
    if(!*link||!packet->data||!packet->size||(!prores&&(!packet->avcc||!packet->avcc_size)))
        return kVTVideoEncoderMalfunctionErr;
    EncodePending *p=*link;*link=p->next;
    CMBlockBufferRef block=NULL;CMSampleBufferRef sample=NULL;
    OSStatus status=update_packet_format(s,packet);
    if(!status)status=CMBlockBufferCreateWithMemoryBlock(NULL,NULL,packet->size,NULL,NULL,0,packet->size,kCMBlockBufferAssureMemoryNowFlag,&block);
    char *destination=NULL;
    if(!status)status=CMBlockBufferGetDataPointer(block,0,NULL,NULL,&destination);
    if(!status){if(!destination)status=kVTAllocationFailedErr;else memcpy(destination,packet->data,packet->size);}
    CMTime dts=prores?p->pts:packet->dts==INT64_MIN?kCMTimeInvalid:CMTimeMakeWithEpoch(packet->dts,1000000,p->pts.epoch);
    CMSampleTimingInfo timing={p->duration,p->pts,dts};
    size_t bytes=packet->size;
    if(!status)status=CMSampleBufferCreate(NULL,block,1,NULL,NULL,s->packetFormat,1,1,&timing,1,&bytes,&sample);
    if(!status) {
        CFArrayRef array=CMSampleBufferGetSampleAttachmentsArray(sample,1);
        CFMutableDictionaryRef attachment=array&&CFArrayGetCount(array)==1?(CFMutableDictionaryRef)CFArrayGetValueAtIndex(array,0):NULL;
        if(!attachment)status=kVTAllocationFailedErr;
        else {
            BOOL key=(packet->flags&MINE_ENCODE_PACKET_KEY)!=0;
            CFDictionarySetValue(attachment,kCMSampleAttachmentKey_NotSync,key?kCFBooleanFalse:kCFBooleanTrue);
            CFDictionarySetValue(attachment,kCMSampleAttachmentKey_DependsOnOthers,key?kCFBooleanFalse:kCFBooleanTrue);
            if(packet->flags&MINE_ENCODE_PACKET_DISPOSABLE)
                CFDictionarySetValue(attachment,kCMSampleAttachmentKey_IsDependedOnByOthers,kCFBooleanFalse);
        }
    }
    void *refcon=p->refcon;VTEncodeInfoFlags flags=p->asynchronous?kVTEncodeInfo_Asynchronous:0;free(p);
    s->callback(s->callbackRefcon,refcon,status,flags|(status?kVTEncodeInfo_FrameDropped:0),status?NULL:sample);
    CFRelease(sample);CFRelease(block);
    return status;
}
static OSStatus receive_packets(MineVTCompression *s) {
    while(!s->invalid&&s->encoder) {
        mine_encode_packet packet={0};int result=mine_encode_receive(s->encoder,&packet);
        if(result==MINE_ENCODE_AGAIN||result==MINE_ENCODE_END) {
            if(result==MINE_ENCODE_END&&s->pending){fail_pending(s,kVTVideoEncoderMalfunctionErr);return kVTVideoEncoderMalfunctionErr;}
            return 0;
        }
        if(result){OSStatus error=host_error(result);fail_pending(s,error);return error;}
        OSStatus error=deliver_packet(s,&packet);mine_encode_packet_release(packet.handle);
        if(error){if(!s->invalid)fail_pending(s,error);return error;}
    }
    return 0;
}
OSStatus VTCompressionSessionCreate(CFAllocatorRef allocator,int32_t width,int32_t height,CMVideoCodecType codec,
        CFDictionaryRef specification,CFDictionaryRef attributes,CFAllocatorRef compressedAllocator,
        VTCompressionOutputCallback callback,void *refcon,VTCompressionSessionRef *out) {
    if(!out)return kVTParameterErr;*out=NULL;
    if((allocator&&allocator!=kCFAllocatorSystemDefault)||(compressedAllocator&&compressedAllocator!=kCFAllocatorSystemDefault)||
        !callback||width<=0||height<=0||width>16384||height>16384)return kVTParameterErr;
    if(specification&&![(id)specification isKindOfClass:[NSDictionary class]])return kVTParameterErr;
    if(attributes&&![(id)attributes isKindOfClass:[NSDictionary class]])return kVTParameterErr;
    id enabled=[(NSDictionary *)specification objectForKey:(id)kVTVideoEncoderSpecification_EnableHardwareAcceleratedVideoEncoder];
    id required=[(NSDictionary *)specification objectForKey:(id)kVTVideoEncoderSpecification_RequireHardwareAcceleratedVideoEncoder];
    double value=0;
    if((enabled && !numeric(enabled,&value)) || (required && !numeric(required,&value)))return kVTParameterErr;
    NSString *identity=[(NSDictionary *)specification objectForKey:(id)kVTVideoEncoderSpecification_EncoderID];
    BOOL hevc=codec==kCMVideoCodecType_HEVC;
    int prores=mine_prores_profile(codec);
    NSString *vaapiID=hevc?@"org.mine.hevc.vaapi":@"org.mine.h264.vaapi";
    NSString *nvencID=hevc?@"org.mine.hevc.nvenc":@"org.mine.h264.nvenc";
    id pixel=[(NSDictionary *)attributes objectForKey:(id)kCVPixelBufferPixelFormatTypeKey];
    BOOL builtinID=!identity || (prores>=0?[identity isEqual:MineVTProResEncoderID(codec)]:
        [identity isEqual:vaapiID] || [identity isEqual:nvencID]);
    BOOL proresPlugin=prores>=0 && !identity &&
        ((prores<4 && (width&1)) || ([pixel isKindOfClass:NSNumber.class] &&
         !encoder_format(codec,[pixel unsignedIntValue])) || !(mine_encode_register()&MINE_ENCODE_PRORES_SOFTWARE));
    if ((codec!=kCMVideoCodecType_H264 && !hevc && prores<0) || !builtinID ||
        proresPlugin || (prores<0 && enabled && ![enabled boolValue]))
        return MineVTCreatePluginEncoder(allocator,(CMVideoDimensions){width,height},codec,(NSDictionary *)specification,
                                         (NSDictionary *)attributes,compressedAllocator,callback,refcon,out);
    if(prores>=0 && [required boolValue])
        return identity?kVTCouldNotFindVideoEncoderErr:
            MineVTCreatePluginEncoder(allocator,(CMVideoDimensions){width,height},codec,(NSDictionary *)specification,
                (NSDictionary *)attributes,compressedAllocator,callback,refcon,out);
    if (prores<0 ? (width&1)||(height&1) : prores<4&&(width&1))return kVTParameterErr;
    if(pixel && ![pixel isKindOfClass:NSNumber.class])return kVTParameterErr;
    uint32_t type=pixel?[pixel unsignedIntValue]:prores<0?kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange:
        prores<4?kCVPixelFormatType_422YpCbCr16:kCVPixelFormatType_4444AYpCbCr16;
    if(getenv("MINE_TRACE_VIDEO_ENCODE"))fprintf(stderr,"mine: VT encoder source attributes %s; initial pixel format 0x%08x\n",
        attributes?[[(id)attributes description] UTF8String]:"<null>",type);
    if(!encoder_format(codec,type))return kVTPixelTransferNotSupportedErr;
    for(NSString *key in @[(id)kCVPixelBufferWidthKey,(id)kCVPixelBufferHeightKey]) {
        id dimension=[(NSDictionary *)attributes objectForKey:key];
        if(dimension&&(!numeric(dimension,&value)||value!=([key isEqual:(id)kCVPixelBufferWidthKey]?width:height)))return kVTParameterErr;
    }
    MineVTCompression *s=[MineVTCompression new];if(!s)return kVTAllocationFailedErr;
    s->callback=callback;s->callbackRefcon=refcon;
    s->config=(mine_encode_config){.size=sizeof(mine_encode_config),.codec=codec,.width=width,.height=height,.pixel_format=type,
        .profile=prores>=0?(uint32_t)prores:hevc?(isP010(type)?MINE_ENCODE_HEVC_MAIN10:MINE_ENCODE_HEVC_MAIN):77,
        .gop=prores>=0?1:60,.quality_qp=UINT32_MAX,.entropy=UINT32_MAX,.color_primaries=2,.color_transfer=2,.color_matrix=2,
        .color_range=full_range(type),.fps_num=30,.fps_den=1,.par_num=1,.par_den=1};
    if(identity && prores<0) {
        if([identity isEqual:vaapiID])s->config.preferred_backend=MINE_ENCODE_BACKEND_VAAPI;
        else if([identity isEqual:nvencID])s->config.preferred_backend=MINE_ENCODE_BACKEND_NVENC;
        else{[s release];return kVTCouldNotFindVideoEncoderErr;}
    }
    NSMutableDictionary *poolAttributes=attributes?[[(NSDictionary *)attributes mutableCopy] autorelease]:[NSMutableDictionary dictionary];
    poolAttributes[(id)kCVPixelBufferWidthKey]=@(width);poolAttributes[(id)kCVPixelBufferHeightKey]=@(height);poolAttributes[(id)kCVPixelBufferPixelFormatTypeKey]=@(type);
    OSStatus status=CVPixelBufferPoolCreate(NULL,NULL,(CFDictionaryRef)poolAttributes,&s->pool);
    if(!status)status=ensure_encoder(s);
    if(!status && [required boolValue]) {
        mine_encode_state state={.size=sizeof(state)};
        int ready=mine_encode_prepare(s->encoder);
        if(ready)status=host_error(ready);
        else if(mine_encode_query(s->encoder,&state) || !state.opened ||
                (state.backend!=MINE_ENCODE_BACKEND_VAAPI && state.backend!=MINE_ENCODE_BACKEND_NVENC))
            status=kVTCouldNotFindVideoEncoderErr;
    }
    if(status){[s release];return status;}
    *out=(VTCompressionSessionRef)s;return 0;
}
OSStatus VTCompressionSessionPrepareToEncodeFrames(VTCompressionSessionRef value) {
    if ([(id)value isKindOfClass:MineVTPluginEncoder.class])return [(MineVTPluginEncoder *)value prepare];
    MineVTCompression *s=compression((VTSessionRef)value);if(!s)return kVTParameterErr;
    CFRetain(s);pthread_mutex_lock(&s->mutex);
    OSStatus status=ensure_encoder(s);if(!status)status=host_error(mine_encode_prepare(s->encoder));
    pthread_mutex_unlock(&s->mutex);CFRelease(s);return status;
}
static int sendSharedHost(MineVTCompression *session,CVPixelBufferRef image,
                          const mine_encode_input *original) {
    __block int result=MINE_ENCODE_UNSUPPORTED;
    mine_encode_input input=*original;
    input.gpu_frame=0;
    input.flags=(input.flags&~MINE_ENCODE_INPUT_METAL_SURFACE)|MINE_ENCODE_INPUT_SHARED_HOST;
    input.strides[0]=(uint32_t)CVPixelBufferGetBytesPerRow(image);
    [(id)image mineWithSharedPixelBytes:^(const void *bytes,size_t allocation) {
        if(allocation>UINT32_MAX)return;
        mine_encode_input borrowed=input;
        borrowed.planes[0]=bytes;
        borrowed.allocation_size=(uint32_t)allocation;
        result=mine_encode_send(session->encoder,&borrowed);
    }];
    return result;
}
CVPixelBufferPoolRef VTCompressionSessionGetPixelBufferPool(VTCompressionSessionRef value) {
    if ([(id)value isKindOfClass:MineVTPluginEncoder.class])return [(MineVTPluginEncoder *)value pool];
    MineVTCompression *s=compression((VTSessionRef)value);if(!s)return NULL;
    pthread_mutex_lock(&s->mutex);CVPixelBufferPoolRef result=s->invalid?NULL:s->pool;pthread_mutex_unlock(&s->mutex);return result;
}
OSStatus VTCompressionSessionEncodeFrame(VTCompressionSessionRef value,CVImageBufferRef image,CMTime pts,CMTime duration,
        CFDictionaryRef options,void *refcon,VTEncodeInfoFlags *outFlags) {
    if(outFlags)*outFlags=0;
    if ([(id)value isKindOfClass:MineVTPluginEncoder.class])
        return [(MineVTPluginEncoder *)value encode:image pts:pts duration:duration options:options refcon:refcon flags:outFlags];
    MineVTCompression *s=compression((VTSessionRef)value);
    BOOL trace=getenv("MINE_TRACE_VIDEO_ENCODE")!=NULL;
    if(!s||!image||!valid_time(pts)||microseconds(pts)==INT64_MIN||
        (CMTIME_IS_VALID(duration)&&(!valid_time(duration)||duration.value<0))) {
        if(trace)fprintf(stderr,"mine: VT encode rejected input session=%d image=%d pts=%lld/%d flags=0x%x duration=%lld/%d flags=0x%x\n",
            s!=nil,image!=NULL,(long long)pts.value,pts.timescale,pts.flags,(long long)duration.value,duration.timescale,duration.flags);
        return kVTParameterErr;
    }
    uint32_t format=CVPixelBufferGetPixelFormatType(image);
    if(CVPixelBufferGetWidth(image)!=s->config.width||CVPixelBufferGetHeight(image)!=s->config.height) {
        if(trace)fprintf(stderr,"mine: VT encode input mismatch actual=%zux%zu/0x%08x configured=%ux%u/0x%08x\n",
            CVPixelBufferGetWidth(image),CVPixelBufferGetHeight(image),format,
            s->config.width,s->config.height,s->config.pixel_format);
        return kVTParameterErr;
    }
    if(!encoder_format(s->config.codec,format))return kVTPixelTransferNotSupportedErr;
    if(options&&![(id)options isKindOfClass:[NSDictionary class]])return kVTParameterErr;
    BOOL force=NO;
    for(NSString *key in (NSDictionary *)options) {
        if(!CFEqual((CFTypeRef)key,kVTEncodeFrameOptionKey_ForceKeyFrame)) {
            if(trace)fprintf(stderr,"mine: VT encode rejected frame option %s\n",[[key description] UTF8String]);
            return kVTPropertyNotSupportedErr;
        }
        double number=0;
        if(!numeric([(NSDictionary *)options objectForKey:key],&number)) {
            if(trace)fprintf(stderr,"mine: VT encode force-keyframe value is not numeric\n");
            return kVTParameterErr;
        }
        force=number!=0;
    }
    CFRetain(s);CVPixelBufferRetain(image);pthread_mutex_lock(&s->mutex);
    OSStatus status=0;
    if(!s->invalid&&!s->failed && format!=s->config.pixel_format) {
        if(s->started)status=kVTPixelTransferNotSupportedErr;
        else {
            uint32_t profile=s->config.profile;
            if(s->config.codec==kCMVideoCodecType_HEVC && !s->properties[(id)kVTCompressionPropertyKey_ProfileLevel])
                profile=isP010(format)?MINE_ENCODE_HEVC_MAIN10:MINE_ENCODE_HEVC_MAIN;
            if(isP010(format) && profile!=MINE_ENCODE_HEVC_MAIN10)status=kVTPixelTransferNotSupportedErr;
            if(!status) {
                if(trace)fprintf(stderr,"mine: VT encoder selecting submitted source format 0x%08x instead of preferred 0x%08x\n",
                                 format,s->config.pixel_format);
                mine_encode_destroy(s->encoder);s->encoder=0;
                s->config.pixel_format=format;s->config.profile=profile;s->config.color_range=full_range(format);
            }
        }
    }
    if(!status && !s->invalid && !s->failed && format==kCVPixelFormatType_422YpCbCr8) {
        CFTypeRef range=CVBufferCopyAttachment(image,kCMFormatDescriptionExtension_FullRangeVideo,NULL);
        if(range && CFGetTypeID(range)==CFBooleanGetTypeID()) {
            uint32_t full=CFBooleanGetValue((CFBooleanRef)range);
            if(full!=s->config.color_range) {
                if(s->started)status=kVTPixelTransferNotSupportedErr;
                else {
                    mine_encode_destroy(s->encoder);s->encoder=0;
                    s->config.color_range=full;
                }
            }
        }
        CFRelease(range);
    }
    if(!status && !s->invalid && !s->failed && !s->started && s->config.codec==kCMVideoCodecType_HEVC &&
       s->config.profile==MINE_ENCODE_HEVC_MAIN10) {
        mine_hdr10_metadata hdr=s->config.hdr10;
        CFTypeRef mastering=hdr.flags&MINE_HDR10_MASTERING?NULL:
            CVBufferCopyAttachment(image,kCVImageBufferMasteringDisplayColorVolumeKey,NULL);
        CFTypeRef light=hdr.flags&MINE_HDR10_CONTENT_LIGHT?NULL:
            CVBufferCopyAttachment(image,kCVImageBufferContentLightLevelInfoKey,NULL);
        if((mastering && !set_hdr10(&hdr,MINE_HDR10_MASTERING,(id)mastering)) ||
           (light && !set_hdr10(&hdr,MINE_HDR10_CONTENT_LIGHT,(id)light)))status=kVTParameterErr;
        CFRelease(mastering);CFRelease(light);
        if(!status && hdr.flags!=s->config.hdr10.flags) {
            mine_encode_destroy(s->encoder);s->encoder=0;
            s->config.hdr10=hdr;
        }
    }
    if(!status)status=ensure_encoder(s);
    if(!status&&s->started&&CMTimeCompare(pts,s->lastPTS)<=0)status=kVTParameterErr;
    EncodePending *p=NULL;
    if(!status){p=calloc(1,sizeof(*p));if(!p)status=kVTAllocationFailedErr;}
    mine_encode_input input={.pts=microseconds(pts),.duration=microseconds(duration),.flags=force?MINE_ENCODE_FORCE_KEY:0};
    if(!status) {
        if(!s->nextToken)status=kVTVideoEncoderMalfunctionErr;
        else{p->token=s->nextToken++;p->refcon=refcon;p->pts=pts;p->duration=duration;input.token=p->token;}
    }
    BOOL locked=NO;
    id producer=nil;
    if(!status) {
        BOOL prores=mine_prores_profile(s->config.codec)>=0;
        if(!prores && format==kCVPixelFormatType_32BGRA) {
            if([(id)image respondsToSelector:@selector(mineCopyMetalProducer)])
                producer=[(id)image mineCopyMetalProducer];
            if([producer respondsToSelector:@selector(mineSurfaceMetalCommand)]) {
                input.gpu_frame=[producer mineSurfaceMetalCommand];
                input.flags|=MINE_ENCODE_INPUT_METAL_SURFACE;
            }
        } else if(!prores && format!=kCVPixelFormatType_422YpCbCr8) {
            input.gpu_frame=mine_cv_surface_decode_frame(CVPixelBufferGetIOSurface(image));
        }
        int result=input.gpu_frame?mine_encode_send(s->encoder,&input):MINE_ENCODE_UNSUPPORTED;
        if(!prores && result==MINE_ENCODE_UNSUPPORTED && format==kCVPixelFormatType_32BGRA &&
           [(id)image respondsToSelector:@selector(mineWithSharedPixelBytes:)]) {
            result=sendSharedHost(s,image,&input);
            if(result==MINE_ENCODE_AGAIN) {
                status=receive_packets(s);
                if(!status)result=s->invalid?MINE_ENCODE_INVALID:sendSharedHost(s,image,&input);
                if(result==MINE_ENCODE_AGAIN)result=MINE_ENCODE_FAILED;
            }
        }
        if(!status && result==MINE_ENCODE_UNSUPPORTED) {
            input.gpu_frame=0;
            input.flags&=~MINE_ENCODE_INPUT_METAL_SURFACE;
            if(CVPixelBufferLockBaseAddress(image,kCVPixelBufferLock_ReadOnly))status=kVTPixelTransferNotSupportedErr;
            else {
                locked=YES;
                if(CVPixelBufferIsPlanar(image)) {
                    for(unsigned n=0;n<2;++n){input.planes[n]=CVPixelBufferGetBaseAddressOfPlane(image,n);input.strides[n]=(uint32_t)CVPixelBufferGetBytesPerRowOfPlane(image,n);}
                } else {input.planes[0]=CVPixelBufferGetBaseAddress(image);input.strides[0]=(uint32_t)CVPixelBufferGetBytesPerRow(image);}
                result=mine_encode_send(s->encoder,&input);
            }
        }
        if(!status&&result==MINE_ENCODE_AGAIN) {
            status=receive_packets(s);
            if(!status)result=s->invalid?MINE_ENCODE_INVALID:mine_encode_send(s->encoder,&input);
        }
        if(!status&&result)status=host_error(result);
    }
    [producer release];
    if(locked)CVPixelBufferUnlockBaseAddress(image,kCVPixelBufferLock_ReadOnly);
    if(trace&&status)fprintf(stderr,"mine: VT encode returned %d pts=%lld/%d previous=%lld/%d\n",status,
        (long long)pts.value,pts.timescale,(long long)s->lastPTS.value,s->lastPTS.timescale);
    if(!status) {
        uint64_t token=p->token;p->next=s->pending;s->pending=p;p=NULL;s->started=YES;s->lastPTS=pts;
        status=receive_packets(s);
        EncodePending *remaining=*find_pending(s,token);
        if(remaining){remaining->asynchronous=YES;if(outFlags)*outFlags=kVTEncodeInfo_Asynchronous;}
    }
    free(p);pthread_mutex_unlock(&s->mutex);CVPixelBufferRelease(image);CFRelease(s);return status;
}
OSStatus VTCompressionSessionCompleteFrames(VTCompressionSessionRef value,CMTime until) {
    if ([(id)value isKindOfClass:MineVTPluginEncoder.class])return [(MineVTPluginEncoder *)value complete:until];
    MineVTCompression *s=compression((VTSessionRef)value);if(!s)return kVTParameterErr;
    CFRetain(s);pthread_mutex_lock(&s->mutex);
    OSStatus status=s->invalid?kVTInvalidSessionErr:s->failed?kVTVideoEncoderMalfunctionErr:0;
    if(!status&&s->encoder) {
        int result=mine_encode_complete(s->encoder);
        if(result==MINE_ENCODE_AGAIN){status=receive_packets(s);if(!status&&!s->invalid)result=mine_encode_complete(s->encoder);}
        if(!status&&result)status=host_error(result);
        if(!status)status=receive_packets(s);
        if(!status&&s->pending){status=kVTVideoEncoderMalfunctionErr;fail_pending(s,status);}
        if(getenv("MINE_TRACE_VIDEO_ENCODE") && s->encoder) {
            mine_encode_state state={.size=sizeof(state)};
            if(!mine_encode_query(s->encoder,&state) && state.accepted) {
                const char *backend=state.backend==MINE_ENCODE_BACKEND_VAAPI?"VAAPI":
                    state.backend==MINE_ENCODE_BACKEND_NVENC?"NVENC":
                    state.backend==MINE_ENCODE_BACKEND_PRORES?"ProRes software":"unknown";
                fprintf(stderr,"mine: VT encode %s status=%d frames=%llu packets=%llu GPU-input=%llu CPU-input=%llu uploads=%llu shared-host-input=%llu\n",
                    backend,status,(unsigned long long)state.accepted,(unsigned long long)state.packets,
                    (unsigned long long)state.gpu_frames,(unsigned long long)state.cpu_frames,(unsigned long long)state.uploads,
                    (unsigned long long)state.shared_host_frames);
            }
        }
    }
    pthread_mutex_unlock(&s->mutex);CFRelease(s);return status;
}
void VTCompressionSessionInvalidate(VTCompressionSessionRef value) {
    if ([(id)value isKindOfClass:MineVTPluginEncoder.class]) { [(MineVTPluginEncoder *)value invalidate];return; }
    MineVTCompression *s=compression((VTSessionRef)value);if(!s)return;
    pthread_mutex_lock(&s->mutex);s->invalid=YES;mine_encode_destroy(s->encoder);s->encoder=0;
    CFRelease(s->packetConfiguration);s->packetConfiguration=NULL;
    CFRelease(s->packetFormat);s->packetFormat=NULL;
    while(s->pending){EncodePending *p=s->pending;s->pending=p->next;free(p);}
    pthread_mutex_unlock(&s->mutex);
}
static int color_value(NSString *value,int kind) {
    if([value isEqual:@"ITU_R_709_2"])return 1;
    if([value isEqual:@"SMPTE_C"]||[value isEqual:@"ITU_R_601_4"])return 6;
    if([value isEqual:@"ITU_R_2020"])return kind==0?9:kind==1?14:9;
    if(kind==0&&[value isEqual:@"P3_D65"])return 12;
    if(kind==0&&[value isEqual:@"EBU_3213"])return 5;
    if(kind==0&&[value isEqual:@"DCI_P3"])return 11;
    if(kind!=0&&[value isEqual:@"SMPTE_240M_1995"])return 7;
    if(kind==1&&([value isEqual:@"sRGB"]||[value isEqual:(id)kCVImageBufferTransferFunction_sRGB]))return 13;
    if(kind==1&&[value isEqual:@"SMPTE_ST_2084_PQ"])return 16;
    if(kind==1&&[value isEqual:@"ITU_R_2100_HLG"])return 18;
    if(kind==1&&[value isEqual:@"Linear"])return 8;
    return -1;
}
static OSStatus pixel_transfer_properties(id object,mine_encode_config *config) {
    if(![object isKindOfClass:NSDictionary.class])return kVTParameterErr;
    for(id key in object) {
        id value=[object objectForKey:key];
        if([key isEqual:(id)kVTPixelTransferPropertyKey_ScalingMode]) {
            if(![value isEqual:(id)kVTScalingMode_Normal])return kVTPropertyNotSupportedErr;
            continue;
        }
        if([key isEqual:(id)kVTPixelTransferPropertyKey_RealTime]) {
            double realtime=0;
            if(!numeric(value,&realtime))return kVTParameterErr;
            if(realtime)config->flags|=MINE_ENCODE_REALTIME;else config->flags&=~MINE_ENCODE_REALTIME;
            continue;
        }
        int kind=[key isEqual:(id)kVTPixelTransferPropertyKey_DestinationColorPrimaries]?0:
            [key isEqual:(id)kVTPixelTransferPropertyKey_DestinationTransferFunction]?1:
            [key isEqual:(id)kVTPixelTransferPropertyKey_DestinationYCbCrMatrix]?2:-1;
        int mapped=kind>=0&&[value isKindOfClass:NSString.class]?color_value(value,kind):-1;
        if(mapped<0)return kVTPropertyNotSupportedErr;
        if(kind==0)config->color_primaries=mapped;
        else if(kind==1)config->color_transfer=mapped;
        else config->color_matrix=mapped;
    }
    return 0;
}
OSStatus VTSessionSetProperty(VTSessionRef value,CFStringRef key,CFTypeRef valueRef) {
    if(!value||!key||![(id)key isKindOfClass:[NSString class]])return kVTParameterErr;
    if ([(id)value conformsToProtocol:@protocol(MineVTDecoderProperties)])
        return [(id<MineVTDecoderProperties>)value setProperty:key value:valueRef];
    MineVTCompression *s=compression(value);
    if(!s)return kVTPropertyNotSupportedErr;
    CFRetain(s);pthread_mutex_lock(&s->mutex);
    OSStatus result=s->invalid?kVTInvalidSessionErr:s->failed?kVTVideoEncoderMalfunctionErr:0;
    if(!result&&s->started)result=kVTPropertyReadOnlyErr;
    uintptr_t candidate = 0;
    mine_encode_config c=s->config;id object=(id)valueRef;double number=0;
    BOOL prores=mine_prores_profile(c.codec)>=0;
    if(!result) {
        if (key_is(key,"EncoderID") || key_is(key,"UsingHardwareAcceleratedVideoEncoder") ||
            CFEqual(key,kVTCompressionPropertyKey_NumberOfPendingFrames)) result=kVTPropertyReadOnlyErr;
        else if(prores && (key_is(key,"AllowFrameReordering") || key_is(key,"MoreFramesBeforeStart") ||
                           key_is(key,"MoreFramesAfterEnd"))) {
            if(!numeric(object,&number))result=kVTParameterErr;
            else if(number)result=kVTPropertyNotSupportedErr;
        } else if(prores && !(key_is(key,"ExpectedFrameRate") || key_is(key,"PixelAspectRatio") ||
                              key_is(key,"ColorPrimaries") || key_is(key,"TransferFunction") ||
                              key_is(key,"YCbCrMatrix")))result=kVTPropertyNotSupportedErr;
        else if(key_is(key,"ProfileLevel") && c.codec==kCMVideoCodecType_HEVC) {
            if([object isEqual:(id)kVTProfileLevel_HEVC_Main10_AutoLevel])c.profile=MINE_ENCODE_HEVC_MAIN10;
            else if([object isEqual:(id)kVTProfileLevel_HEVC_Main_AutoLevel] && !isP010(c.pixel_format))
                c.profile=MINE_ENCODE_HEVC_MAIN;
            else result=kVTPropertyNotSupportedErr;
        } else if(key_is(key,"ProfileLevel")) {
            const char *text=[object isKindOfClass:[NSString class]]?[object UTF8String]:NULL;
            unsigned level=0,minor=0;char profile[32]={0},suffix[32]={0};
            if(!text||sscanf(text,"H264_%31[^_]_%31s",profile,suffix)!=2)result=kVTPropertyNotSupportedErr;
            else {
                c.profile=!strcmp(profile,"Baseline")?66:!strcmp(profile,"Main")?77:!strcmp(profile,"High")?100:0;
                if(!c.profile)result=kVTPropertyNotSupportedErr;
                else if(!strcmp(suffix,"AutoLevel"))c.level=0;
                else if(sscanf(suffix,"%u_%u",&level,&minor)!=2||level<1||level>6||minor>2)result=kVTPropertyNotSupportedErr;
                else c.level=level*10+minor;
                if(c.profile==66)c.bframes=0;
            }
        } else if(CFEqual(key,kVTCompressionPropertyKey_MasteringDisplayColorVolume) ||
                  CFEqual(key,kVTCompressionPropertyKey_ContentLightLevelInfo)) {
            uint32_t flag=CFEqual(key,kVTCompressionPropertyKey_MasteringDisplayColorVolume)?
                MINE_HDR10_MASTERING:MINE_HDR10_CONTENT_LIGHT;
            if(c.codec!=kCMVideoCodecType_HEVC)result=kVTPropertyNotSupportedErr;
            else if(!set_hdr10(&c.hdr10,flag,object))result=kVTParameterErr;
        } else if(key_is(key,"ColorPrimaries")||key_is(key,"TransferFunction")||key_is(key,"YCbCrMatrix")) {
            int kind=key_is(key,"ColorPrimaries")?0:key_is(key,"TransferFunction")?1:2;
            int mapped=[object isKindOfClass:[NSString class]]?color_value(object,kind):-1;
            if(mapped<0)result=kVTPropertyNotSupportedErr;
            else if(kind==0)c.color_primaries=mapped;else if(kind==1)c.color_transfer=mapped;else c.color_matrix=mapped;
        } else if(key_is(key,"PixelTransferProperties")) {
            result=pixel_transfer_properties(object,&c);
        } else if(key_is(key,"H264EntropyMode") && c.codec==kCMVideoCodecType_HEVC) {
            result=kVTPropertyNotSupportedErr;
        } else if(key_is(key,"H264EntropyMode")) {
            if([object isEqual:@"CABAC"])c.entropy=1;
            else if([object isEqual:@"CAVLC"])c.entropy=0;
            else result=kVTPropertyNotSupportedErr;
        } else if(key_is(key,"PixelAspectRatio")) {
            double horizontal=0,vertical=0;
            if(![object isKindOfClass:[NSDictionary class]]||
               !numeric([object objectForKey:@"HorizontalSpacing"],&horizontal)||
               !numeric([object objectForKey:@"VerticalSpacing"],&vertical)||horizontal<1||vertical<1||
               horizontal>INT32_MAX||vertical>INT32_MAX)result=kVTParameterErr;
            else{c.par_num=(uint32_t)horizontal;c.par_den=(uint32_t)vertical;}
        } else if(key_is(key,"DataRateLimits")) {
            if(![object isKindOfClass:[NSArray class]]||[object count]!=2)result=kVTPropertyNotSupportedErr;
            else {
                double bytes=0,seconds=0;
                if(!numeric([object objectAtIndex:0],&bytes)||!numeric([object objectAtIndex:1],&seconds)||bytes<=0||bytes>INT32_MAX/8||seconds<=0||bytes*8/seconds>INT64_MAX)result=kVTParameterErr;
                else{c.buffer_bits=(uint32_t)(bytes*8);c.max_rate=(uint64_t)(bytes*8/seconds);}
            }
        } else if(!numeric(object,&number))result=kVTParameterErr;
        else if(key_is(key,"RealTime")){if(number)c.flags|=MINE_ENCODE_REALTIME;else c.flags&=~MINE_ENCODE_REALTIME;}
        else if (CFEqual(key,kVTCompressionPropertyKey_PrioritizeEncodingSpeedOverQuality)) {
            if (number) c.flags|=MINE_ENCODE_PREFER_SPEED;
            else c.flags&=~MINE_ENCODE_PREFER_SPEED;
        }
        else if(key_is(key,"AllowFrameReordering"))c.bframes=number&&c.profile!=66?2:0;
        else if(key_is(key,"MaxH264SliceBytes")) {
            if (c.codec!=kCMVideoCodecType_H264) result = kVTPropertyNotSupportedErr;
            else if (number < 0 || number > INT32_MAX || (double)(uint32_t)number != number) result = kVTParameterErr;
            else {
                c.max_h264_slice_bytes = (uint32_t)number;
                if (number) {
                    int opened = openSliceEncoder(&c, &candidate);
                    if (opened) result = opened == MINE_ENCODE_FAILED ? kVTVideoEncoderMalfunctionErr : kVTPropertyNotSupportedErr;
                    else { s->checkedSliceSize = YES; s->hasSliceSize = YES; }
                }
            }
        }
        else if(key_is(key,"AverageBitRate")){if(number<0||number>INT64_MAX)result=kVTParameterErr;else c.bitrate=(uint64_t)number;}
        else if(key_is(key,"ExpectedFrameRate")){if(number<=0||number>1000)result=kVTParameterErr;else{c.fps_num=(uint32_t)(number*1000+0.5);c.fps_den=1000;}}
        else if(key_is(key,"MaxKeyFrameInterval")){if(number<1||number>INT32_MAX)result=kVTParameterErr;else c.gop=(uint32_t)number;}
        else if(key_is(key,"MaxKeyFrameIntervalDuration")){double frames=number*c.fps_num/c.fps_den;if(number<=0||frames>INT32_MAX)result=kVTParameterErr;else{uint32_t limit=(uint32_t)(frames+0.999999);if(!limit)limit=1;if(limit<c.gop)c.gop=limit;}}
        else if(key_is(key,"Quality")){if(number<0||number>1)result=kVTParameterErr;else c.quality_qp=(uint32_t)((1-number)*50+1);}
        else if(key_is(key,"MoreFramesBeforeStart")||key_is(key,"MoreFramesAfterEnd")){if(number)result=kVTPropertyNotSupportedErr;}
        else result=kVTPropertyNotSupportedErr;
        if(!result) {
            id copy=[object copy];
            if(copy)s->properties[(id)key]=copy;
            else [s->properties removeObjectForKey:(id)key];
            [copy release];s->config=c;
            mine_encode_destroy(s->encoder);s->encoder=candidate;
        } else if(getenv("MINE_TRACE_VIDEO_ENCODE")) {
            fprintf(stderr,"mine: VideoToolbox compression property %s=%s rejected with %d\n",
                    [(id)key UTF8String],[[object description] UTF8String]? : "<null>",result);
        }
    }
    pthread_mutex_unlock(&s->mutex);CFRelease(s);return result;
}
OSStatus VTSessionSetProperties(VTSessionRef session,CFDictionaryRef properties) {
    if(!session||!properties||![(id)properties isKindOfClass:[NSDictionary class]])return kVTParameterErr;
    for(id key in (NSDictionary *)properties){OSStatus result=VTSessionSetProperty(session,(CFStringRef)key,(CFTypeRef)[(NSDictionary *)properties objectForKey:key]);if(result)return result;}
    return 0;
}
OSStatus VTSessionCopySupportedPropertyDictionary(VTSessionRef value, CFDictionaryRef *out) {
    if (!out) return kVTParameterErr;
    *out = NULL;
    if (!value) return kVTParameterErr;
    if ([(id)value conformsToProtocol:@protocol(MineVTDecoderProperties)])
        return [(id<MineVTDecoderProperties>)value copySupportedProperties:out];
    MineVTCompression *s = compression(value);
    if (!s) return kVTPropertyNotSupportedErr;
    pthread_mutex_lock(&s->mutex);
    OSStatus status = s->invalid ? kVTInvalidSessionErr : 0;
    if (!status) {
        id access = s->started ? (id)kVTPropertyReadWriteStatus_ReadOnly : (id)kVTPropertyReadWriteStatus_ReadWrite;
        id type = (id)kVTPropertyTypeKey, rw = (id)kVTPropertyReadWriteStatusKey;
        NSDictionary *readonly = @{rw:(id)kVTPropertyReadWriteStatus_ReadOnly};
        NSDictionary *other = @{rw:access};
        NSDictionary *boolean = @{rw:access,type:(id)kVTPropertyType_Boolean};
        NSDictionary *number = @{rw:access,type:(id)kVTPropertyType_Number};
        NSDictionary *choice = @{rw:access,type:(id)kVTPropertyType_Enumeration};
        NSDictionary *onlyFalse = @{rw:access, type:(id)kVTPropertyType_Boolean,
                                    (id)kVTPropertySupportedValueListKey:@[(id)kCFBooleanFalse]};
        NSDictionary *quality = @{rw:access, type:(id)kVTPropertyType_Number,
                                  (id)kVTPropertySupportedValueMinimumKey:@0,
                                  (id)kVTPropertySupportedValueMaximumKey:@1};
        NSMutableDictionary *properties = [@{
            @"EncoderID":readonly, @"UsingHardwareAcceleratedVideoEncoder":
                @{rw:(id)kVTPropertyReadWriteStatus_ReadOnly,type:(id)kVTPropertyType_Boolean},
            (id)kVTCompressionPropertyKey_NumberOfPendingFrames:
                @{rw:(id)kVTPropertyReadWriteStatus_ReadOnly,type:(id)kVTPropertyType_Number},
            @"RealTime":boolean, @"AllowFrameReordering":boolean, @"MoreFramesBeforeStart":onlyFalse,
            (id)kVTCompressionPropertyKey_PrioritizeEncodingSpeedOverQuality:boolean,
            @"MoreFramesAfterEnd":onlyFalse, @"AverageBitRate":number, @"ExpectedFrameRate":number,
            @"MaxKeyFrameInterval":number, @"MaxKeyFrameIntervalDuration":number, @"Quality":quality,
            @"ProfileLevel":choice, @"ColorPrimaries":choice, @"TransferFunction":choice, @"YCbCrMatrix":choice,
            @"PixelAspectRatio":other, @"PixelTransferProperties":other, @"DataRateLimits":other
        } mutableCopy];
        if (mine_prores_profile(s->config.codec)>=0) {
            [properties removeObjectsForKeys:@[@"RealTime",@"AverageBitRate",@"MaxKeyFrameInterval",
                @"MaxKeyFrameIntervalDuration",@"Quality",@"ProfileLevel",@"PixelTransferProperties",@"DataRateLimits",
                (id)kVTCompressionPropertyKey_PrioritizeEncodingSpeedOverQuality]];
            properties[@"AllowFrameReordering"]=onlyFalse;
        } else if (s->config.codec==kCMVideoCodecType_HEVC) {
            NSArray *profiles=supportsMain10(s) ?
                @[(id)kVTProfileLevel_HEVC_Main_AutoLevel,(id)kVTProfileLevel_HEVC_Main10_AutoLevel] :
                @[(id)kVTProfileLevel_HEVC_Main_AutoLevel];
            properties[@"ProfileLevel"] = @{rw:access,type:(id)kVTPropertyType_Enumeration,
                (id)kVTPropertySupportedValueListKey:profiles};
            if([profiles containsObject:(id)kVTProfileLevel_HEVC_Main10_AutoLevel]) {
                properties[(id)kVTCompressionPropertyKey_MasteringDisplayColorVolume]=other;
                properties[(id)kVTCompressionPropertyKey_ContentLightLevelInfo]=other;
            }
        } else {
            properties[@"H264EntropyMode"]=@{rw:access,type:(id)kVTPropertyType_Enumeration,
                                (id)kVTPropertySupportedValueListKey:@[@"CABAC", @"CAVLC"]};
            if (supportsSliceSize(s))properties[(id)kVTCompressionPropertyKey_MaxH264SliceBytes]=number;
        }
        *out = (CFDictionaryRef)[properties copy];
        [properties release];
    }
    pthread_mutex_unlock(&s->mutex);
    return status;
}
static void encoderMetadataCallback(void *context, void *frame, OSStatus status,
                                    VTEncodeInfoFlags flags, CMSampleBufferRef sample) {
    /* A capability query does not submit frames. */
    (void)context; (void)frame; (void)status; (void)flags; (void)sample;
}
OSStatus VTCopySupportedPropertyDictionaryForEncoder(int32_t width, int32_t height, CMVideoCodecType codec,
        CFDictionaryRef specification, CFStringRef *encoderIDOut, CFDictionaryRef *supportedPropertiesOut) {
    if (encoderIDOut) *encoderIDOut=NULL;
    if (supportedPropertiesOut) *supportedPropertiesOut=NULL;
    VTCompressionSessionRef session=NULL;
    OSStatus status=VTCompressionSessionCreate(NULL,width,height,codec,specification,NULL,NULL,
                                               encoderMetadataCallback,NULL,&session);
    if (status) return status;
    CFTypeRef identity=NULL;
    CFDictionaryRef properties=NULL;
    if (encoderIDOut) {
        if (compression((VTSessionRef)session)) status=VTCompressionSessionPrepareToEncodeFrames(session);
        if (!status) status=VTSessionCopyProperty((VTSessionRef)session,kVTCompressionPropertyKey_EncoderID,NULL,&identity);
    }
    if (!status && supportedPropertiesOut)
        status=VTSessionCopySupportedPropertyDictionary((VTSessionRef)session,&properties);
    CFRelease(session);
    if (status) {
        CFRelease(identity);
        CFRelease(properties);
    } else {
        if (encoderIDOut) *encoderIDOut=(CFStringRef)identity;
        if (supportedPropertiesOut) *supportedPropertiesOut=properties;
    }
    return status;
}
OSStatus VTSessionCopyProperty(VTSessionRef value,CFStringRef key,CFAllocatorRef allocator,CFTypeRef *out) {
    if(!out)return kVTParameterErr;*out=NULL;
    if(!value||!key||(allocator&&allocator!=kCFAllocatorSystemDefault)||![(id)key isKindOfClass:[NSString class]])return kVTParameterErr;
    if ([(id)value conformsToProtocol:@protocol(MineVTDecoderProperties)])
        return [(id<MineVTDecoderProperties>)value copyProperty:key allocator:allocator out:out];
    MineVTCompression *s=compression(value);if(!s)return kVTPropertyNotSupportedErr;
    pthread_mutex_lock(&s->mutex);OSStatus status=s->invalid?kVTInvalidSessionErr:0;
    if(!status) {
        id object=s->properties[(id)key];mine_encode_state state={.size=sizeof(state)};
        if(s->encoder)mine_encode_query(s->encoder,&state);
        BOOL prores=mine_prores_profile(s->config.codec)>=0;
        if (CFEqual(key,kVTCompressionPropertyKey_NumberOfPendingFrames)) {
            int count = 0;
            for (EncodePending *pending = s->pending; pending; pending = pending->next) ++count;
            object = @(count);
        }
        else if(key_is(key,"UsingHardwareAcceleratedVideoEncoder"))
            object=(id)(state.opened && (state.backend==MINE_ENCODE_BACKEND_VAAPI ||
                                        state.backend==MINE_ENCODE_BACKEND_NVENC)?kCFBooleanTrue:kCFBooleanFalse);
        else if(key_is(key,"EncoderID")) {
            BOOL hevc=s->config.codec==kCMVideoCodecType_HEVC;
            if(prores)object=MineVTProResEncoderID(s->config.codec);
            else if(state.backend==MINE_ENCODE_BACKEND_VAAPI)object=hevc?@"org.mine.hevc.vaapi":@"org.mine.h264.vaapi";
            else if(state.backend==MINE_ENCODE_BACKEND_NVENC)object=hevc?@"org.mine.hevc.nvenc":@"org.mine.h264.nvenc";
        }
        else if(prores && (key_is(key,"AllowFrameReordering") || key_is(key,"MoreFramesBeforeStart") ||
                           key_is(key,"MoreFramesAfterEnd")))object=(id)kCFBooleanFalse;
        else if(!prores && CFEqual(key,kVTCompressionPropertyKey_PrioritizeEncodingSpeedOverQuality))
            object=(id)((s->config.flags&MINE_ENCODE_PREFER_SPEED)?kCFBooleanTrue:kCFBooleanFalse);
        else if(!object && s->config.codec==kCMVideoCodecType_HEVC && CFEqual(key,kVTCompressionPropertyKey_ProfileLevel))
            object=(id)(s->config.profile==MINE_ENCODE_HEVC_MAIN10?kVTProfileLevel_HEVC_Main10_AutoLevel:kVTProfileLevel_HEVC_Main_AutoLevel);
        else if(!object && (s->config.hdr10.flags&MINE_HDR10_MASTERING) && CFEqual(key,kVTCompressionPropertyKey_MasteringDisplayColorVolume))
            object=[NSData dataWithBytes:s->config.hdr10.mastering length:sizeof(s->config.hdr10.mastering)];
        else if(!object && (s->config.hdr10.flags&MINE_HDR10_CONTENT_LIGHT) && CFEqual(key,kVTCompressionPropertyKey_ContentLightLevelInfo))
            object=[NSData dataWithBytes:s->config.hdr10.light length:sizeof(s->config.hdr10.light)];
        if(object)*out=(CFTypeRef)[object copy];else status=kVTPropertyNotSupportedErr;
    }
    pthread_mutex_unlock(&s->mutex);return status;
}
OSStatus mine_vt_compression_state(VTCompressionSessionRef value,mine_encode_state *out) {
    MineVTCompression *s=compression((VTSessionRef)value);
    if(!s||!out||out->size!=sizeof(*out))return kVTParameterErr;
    pthread_mutex_lock(&s->mutex);
    OSStatus status=s->invalid?kVTInvalidSessionErr:0;
    if(!status) {
        if(s->encoder)status=host_error(mine_encode_query(s->encoder,out));
        else *out=(mine_encode_state){.size=sizeof(*out)};
    }
    pthread_mutex_unlock(&s->mutex);return status;
}
