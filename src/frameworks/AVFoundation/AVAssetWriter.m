/* SPDX-License-Identifier: MIT -- shared VT hardware encoders plus the locked packet muxer.
 * The writer accepts one H.264 or HEVC video input in MOV/MP4. Unsupported
 * tracks/settings fail capability queries; media is never silently discarded. */
#import <AVFoundation/AVFoundation.h>
#import <AudioToolbox/AudioToolbox.h>
#import <VideoToolbox/VideoToolbox.h>
#import "MineAVMetadataInternal.h"
#import "MineAVMovieFragmentInterval.h"
#include <mine/asset_export_abi.h>
#include <mine/prores_abi.h>
#include <errno.h>
#include <fcntl.h>
#include <limits.h>
#include <math.h>
#include <stddef.h>
#include <string.h>
#include <sys/stat.h>
#include <unistd.h>

static NSError *writerError(NSInteger code,NSString *message) {
    return [NSError errorWithDomain:AVFoundationErrorDomain code:code userInfo:@{NSLocalizedDescriptionKey:message}];
}
static BOOL writerTime(CMTime time) {
    return CMTIME_IS_VALID(time) && !(time.flags&kCMTimeFlags_ImpliedValueFlagsMask) && time.timescale>0;
}
static int64_t writerMicros(CMTime time) {
    if(!writerTime(time))return INT64_MIN;
    __int128 value=(__int128)time.value*1000000/time.timescale;
    return value>INT64_MAX || value<=INT64_MIN?INT64_MIN:(int64_t)value;
}
static uint32_t proresTag(NSDictionary *settings) {
    if(![settings isKindOfClass:NSDictionary.class])return 0;
    id value=settings[AVVideoCodecKey];
    const char *code=[value isKindOfClass:NSString.class]?[value UTF8String]:NULL;
    if(!code || strlen(code)!=4)return 0;
    uint32_t tag=(uint32_t)(uint8_t)code[0]<<24|(uint32_t)(uint8_t)code[1]<<16|
                 (uint32_t)(uint8_t)code[2]<<8|(uint8_t)code[3];
    return mine_prores_profile(tag)>=0?tag:0;
}
static BOOL videoSettings(NSDictionary *settings) {
    if(!settings)return YES; // compressed-sample passthrough
    if(![settings isKindOfClass:NSDictionary.class])return NO;
    BOOL h264=[settings[AVVideoCodecKey]isEqual:AVVideoCodecH264];
    uint32_t prores=proresTag(settings);
    if(!h264 && !prores && ![settings[AVVideoCodecKey]isEqual:AVVideoCodecTypeHEVC])return NO;
    if(prores && settings[AVVideoPixelAspectRatioKey])return NO;
    for(NSString *key in @[AVVideoWidthKey,AVVideoHeightKey]) {
        id value=settings[key];if(![value isKindOfClass:NSNumber.class])return NO;
        double dimension=[value doubleValue];
        BOOL evenRequired=!prores || (mine_prores_profile(prores)<4 && [key isEqual:AVVideoWidthKey]);
        if(!isfinite(dimension) || dimension<(evenRequired?2:1) || dimension>16384 ||
           floor(dimension)!=dimension || (evenRequired && ((unsigned)dimension&1)))return NO;
    }
    for(id key in settings) {
        if([@[AVVideoCodecKey,AVVideoWidthKey,AVVideoHeightKey]containsObject:key])continue;
        if([@[AVVideoCompressionPropertiesKey,AVVideoColorPropertiesKey,AVVideoPixelAspectRatioKey]containsObject:key] && [settings[key]isKindOfClass:NSDictionary.class])continue;
        return NO;
    }
    NSDictionary *compression=settings[AVVideoCompressionPropertiesKey];
    NSArray *numeric=@[AVVideoAverageBitRateKey,AVVideoMaxKeyFrameIntervalKey,AVVideoMaxKeyFrameIntervalDurationKey,AVVideoAllowFrameReorderingKey,AVVideoExpectedSourceFrameRateKey,AVVideoQualityKey];
    for(id key in compression) {
        id value=compression[key];
        if(prores && ![key isEqual:AVVideoExpectedSourceFrameRateKey])return NO;
        if([numeric containsObject:key]) { if(![value isKindOfClass:NSNumber.class] || !isfinite([value doubleValue]))return NO; }
        else if([key isEqual:AVVideoProfileLevelKey]) {
            if(![value isKindOfClass:NSString.class] ||
               (!h264 && ![value isEqual:(id)kVTProfileLevel_HEVC_Main_AutoLevel] &&
                ![value isEqual:(id)kVTProfileLevel_HEVC_Main10_AutoLevel]))return NO;
        } else if(h264 && [key isEqual:AVVideoH264EntropyModeKey]) {
            if(![value isKindOfClass:NSString.class])return NO;
        } else if(!h264 && [key isEqual:(id)kVTCompressionPropertyKey_MasteringDisplayColorVolume]) {
            if(![value isKindOfClass:NSData.class] || [value length]!=sizeof(((mine_hdr10_metadata *)0)->mastering))return NO;
        } else if(!h264 && [key isEqual:(id)kVTCompressionPropertyKey_ContentLightLevelInfo]) {
            if(![value isKindOfClass:NSData.class] || [value length]!=sizeof(((mine_hdr10_metadata *)0)->light))return NO;
        }
        else return NO;
    }
    NSDictionary *color=settings[AVVideoColorPropertiesKey];
    for(id key in color)if(![@[AVVideoColorPrimariesKey,AVVideoTransferFunctionKey,AVVideoYCbCrMatrixKey]containsObject:key] || ![color[key]isKindOfClass:NSString.class])return NO;
    return YES;
}
static uint32_t writerColorAtom(id atom) {
    if(![atom isKindOfClass:NSData.class])return 0;
    NSData *color=atom;
    if(color.length!=10 && color.length!=11)return 0;
    const uint8_t *bytes=color.bytes;
    BOOL hasRange=color.length==11;
    if(memcmp(bytes,hasRange?"nclx":"nclc",4) || bytes[4] || bytes[6] || bytes[8])return 0;
    uint32_t range=hasRange?(bytes[10]&0x80?2:1):0;
    return bytes[5]|((uint32_t)bytes[7]<<8)|((uint32_t)bytes[9]<<16)|(range<<24);
}
static uint32_t writerColor(CMFormatDescriptionRef format,id atom) {
    CFTypeRef fullRange=CMFormatDescriptionGetExtension(format,kCMFormatDescriptionExtension_FullRangeVideo);
    uint32_t range=0;
    if(fullRange && CFGetTypeID(fullRange)==CFBooleanGetTypeID())range=CFBooleanGetValue((CFBooleanRef)fullRange)?2:1;
    uint32_t tagged=writerColorAtom(atom);
    if(tagged)return tagged|(tagged>>24?0:range<<24);
    CFStringRef primaries=(CFStringRef)CMFormatDescriptionGetExtension(format,kCMFormatDescriptionExtension_ColorPrimaries);
    CFStringRef transfer=(CFStringRef)CMFormatDescriptionGetExtension(format,kCMFormatDescriptionExtension_TransferFunction);
    CFStringRef matrix=(CFStringRef)CMFormatDescriptionGetExtension(format,kCMFormatDescriptionExtension_YCbCrMatrix);
    uint32_t p=primaries?CVColorPrimariesGetIntegerCodePointForString(primaries):2;
    uint32_t t=transfer?CVTransferFunctionGetIntegerCodePointForString(transfer):2;
    uint32_t m=matrix?CVYCbCrMatrixGetIntegerCodePointForString(matrix):2;
    if(p==2 && t==2 && m==2 && !range)return 0;
    return p|(t<<8)|(m<<16)|(range<<24);
}
static uint32_t proresInputColor(NSDictionary *settings,CVPixelBufferRef image) {
    NSDictionary *color=settings[AVVideoColorPropertiesKey];
    id p=color[AVVideoColorPrimariesKey]?:[(id)CVBufferCopyAttachment(image,kCVImageBufferColorPrimariesKey,NULL) autorelease];
    id t=color[AVVideoTransferFunctionKey]?:[(id)CVBufferCopyAttachment(image,kCVImageBufferTransferFunctionKey,NULL) autorelease];
    id m=color[AVVideoYCbCrMatrixKey]?:[(id)CVBufferCopyAttachment(image,kCVImageBufferYCbCrMatrixKey,NULL) autorelease];
    uint32_t primaries=p?CVColorPrimariesGetIntegerCodePointForString((CFStringRef)p):2;
    uint32_t transfer=t?CVTransferFunctionGetIntegerCodePointForString((CFStringRef)t):2;
    uint32_t matrix=m?CVYCbCrMatrixGetIntegerCodePointForString((CFStringRef)m):2;
    return primaries|(transfer<<8)|(matrix<<16)|(1u<<24);
}
static BOOL writerHDR10(CMFormatDescriptionRef format,NSDictionary *atoms,mine_hdr10_metadata *hdr) {
    id mastering=atoms[@"mdcv"] ?: (id)CMFormatDescriptionGetExtension(format,kCMFormatDescriptionExtension_MasteringDisplayColorVolume);
    id light=atoms[@"clli"] ?: (id)CMFormatDescriptionGetExtension(format,kCMFormatDescriptionExtension_ContentLightLevelInfo);
    if(mastering) {
        if(![mastering isKindOfClass:NSData.class] || [mastering length]!=sizeof(hdr->mastering))return NO;
        memcpy(hdr->mastering,[mastering bytes],sizeof(hdr->mastering));
        hdr->flags|=MINE_HDR10_MASTERING;
    }
    if(light) {
        if(![light isKindOfClass:NSData.class] || [light length]!=sizeof(hdr->light))return NO;
        memcpy(hdr->light,[light bytes],sizeof(hdr->light));
        hdr->flags|=MINE_HDR10_CONTENT_LIGHT;
    }
    return mine_hdr10_valid(hdr);
}
static BOOL pcmSettings(NSDictionary *settings) {
    if (![settings isKindOfClass:NSDictionary.class]) return NO;
    for (id k in settings) if (![@[AVFormatIDKey,AVSampleRateKey,AVNumberOfChannelsKey,AVLinearPCMBitDepthKey,
                                    AVLinearPCMIsFloatKey,AVLinearPCMIsBigEndianKey,AVLinearPCMIsNonInterleaved] containsObject:k] ||
                                 ![settings[k] isKindOfClass:NSNumber.class]) return NO;
    if ([settings[AVFormatIDKey] unsignedIntValue] != kAudioFormatLinearPCM || [settings[AVLinearPCMBitDepthKey] doubleValue] != 16 ||
        [settings[AVLinearPCMIsFloatKey] boolValue] || [settings[AVLinearPCMIsBigEndianKey] boolValue] || [settings[AVLinearPCMIsNonInterleaved] boolValue]) return NO;
    double rate=[settings[AVSampleRateKey] doubleValue], channels=[settings[AVNumberOfChannelsKey] doubleValue];
    return rate>=1 && rate<=192000 && rate==floor(rate) && channels>=1 && channels<=8 && channels==floor(channels);
}
static BOOL standardAACLayout(NSData *data, unsigned channels) {
    if (!data) return YES;
    const size_t headerSize=offsetof(AudioChannelLayout,mChannelDescriptions);
    if (![data isKindOfClass:NSData.class] || data.length<headerSize) return NO;
    AudioChannelLayout header={0};
    memcpy(&header,data.bytes,headerSize);
    AudioChannelDescription descriptions[2];
    if (header.mChannelLayoutTag==kAudioChannelLayoutTag_UseChannelDescriptions) {
        if (header.mNumberChannelDescriptions!=channels ||
            data.length-headerSize<channels*sizeof(descriptions[0])) return NO;
        memcpy(descriptions,(const unsigned char *)data.bytes+headerSize,channels*sizeof(descriptions[0]));
    } else {
        AudioFormatPropertyID property=kAudioFormatProperty_ChannelLayoutForTag;
        UInt32 specifier=header.mChannelLayoutTag;
        if (specifier==kAudioChannelLayoutTag_UseChannelBitmap) {
            property=kAudioFormatProperty_ChannelLayoutForBitmap;
            specifier=header.mChannelBitmap;
        }
        struct { AudioChannelLayout layout; AudioChannelDescription second; } expanded;
        UInt32 size=sizeof(expanded);
        if (AudioFormatGetProperty(property,sizeof(specifier),&specifier,&size,&expanded) ||
            expanded.layout.mNumberChannelDescriptions!=channels) return NO;
        memcpy(descriptions,(const unsigned char *)&expanded+headerSize,channels*sizeof(descriptions[0]));
    }
    // The muxer writes its native AAC channel order. Check that the explicit
    // layout describes the same center (mono) or left/right (stereo) channels.
    if (descriptions[0].mChannelFlags || (channels==2 && descriptions[1].mChannelFlags)) return NO;
    return channels==1 ? (descriptions[0].mChannelLabel==3 || descriptions[0].mChannelLabel==42)
                       : (descriptions[0].mChannelLabel==1 && descriptions[1].mChannelLabel==2);
}
static unsigned aacBitRate(NSDictionary *settings, unsigned rate, unsigned channels) {
    NSNumber *total = settings[AVEncoderBitRateKey];
    NSNumber *perChannel = settings[AVEncoderBitRatePerChannelKey];
    if (total && perChannel) return 0;
    if (!total && !perChannel) return MIN(96000 * channels, 6 * rate * channels);
    double requested = [(total ?: perChannel) doubleValue];
    if (!isfinite(requested) || requested != floor(requested)) return 0;
    if (perChannel) requested *= channels;
    return requested >= 8000 && requested <= MIN(512000, 6 * rate * channels)
        ? (unsigned)requested : 0;
}
static BOOL aacSettings(NSDictionary *settings) {
    if (![settings isKindOfClass:NSDictionary.class]) return NO;
    for (id key in settings) {
        if ([key isEqual:AVChannelLayoutKey]) continue;
        if (![@[AVFormatIDKey, AVSampleRateKey, AVNumberOfChannelsKey,
                AVEncoderBitRateKey, AVEncoderBitRatePerChannelKey] containsObject:key] ||
            ![settings[key] isKindOfClass:NSNumber.class]) return NO;
    }
    if ([settings[AVFormatIDKey] unsignedIntValue]!=kAudioFormatMPEG4AAC || !mine_host_asset_export_aac_available()) return NO;
    NSNumber *rate=settings[AVSampleRateKey], *channelCount=settings[AVNumberOfChannelsKey];
    double channels=channelCount.doubleValue;
    return (channels==1 || channels==2) &&
        [@[@7350,@8000,@11025,@12000,@16000,@22050,@24000,@32000,@44100,@48000,@64000,@88200,@96000] containsObject:rate] &&
        aacBitRate(settings, rate.unsignedIntValue, (unsigned)channels) &&
        standardAACLayout(settings[AVChannelLayoutKey],(unsigned)channels);
}
static NSString *writerMetadataKey(AVMetadataItem *item) {
    NSString *key=[item.key isKindOfClass:NSString.class] ? (id)item.key : nil;
    if ([item.keySpace isEqual:AVMetadataKeySpaceQuickTimeMetadata]) return key;
    if (![item.keySpace isEqual:AVMetadataKeySpaceCommon]) return nil;
    NSDictionary *common=@{
        AVMetadataCommonKeyTitle : @"com.apple.quicktime.title",
        AVMetadataCommonKeyArtist : @"com.apple.quicktime.artist",
        AVMetadataCommonKeyAuthor : @"com.apple.quicktime.author",
        AVMetadataCommonKeyAlbumName : @"com.apple.quicktime.album",
        AVMetadataCommonKeyCreationDate : @"com.apple.quicktime.creationdate",
        AVMetadataCommonKeyCopyrights : @"com.apple.quicktime.copyright",
        AVMetadataCommonKeyDescription : @"com.apple.quicktime.description",
        AVMetadataCommonKeySoftware : @"com.apple.quicktime.software",
        AVMetadataCommonKeyArtwork : @"com.apple.quicktime.artwork",
        AVMetadataCommonKeyMake : @"com.apple.quicktime.make",
        AVMetadataCommonKeyModel : @"com.apple.quicktime.model",
        AVMetadataCommonKeyLocation : AVMetadataQuickTimeMetadataKeyLocationISO6709
    };
    return key ? common[key] ?: key : nil;
}
static int32_t writeMetadata(void *writer, NSArray *items) {
    for (AVMetadataItem *item in items) {
        if (item.locale || item.extendedLanguageTag ||
            (item.dataType && ![item.dataType isEqual:(id)kCMMetadataBaseDataType_UTF8])) return MINE_EXPORT_UNSUPPORTED;
        NSString *key=writerMetadataKey(item);
        NSString *value=[item.value isKindOfClass:NSString.class] || [item.value isKindOfClass:NSData.class]
            ? item.stringValue : nil;
        const char *k=key.UTF8String, *v=value.UTF8String;
        if (!k || !*k || !v || strlen(k)!=[key lengthOfBytesUsingEncoding:NSUTF8StringEncoding] ||
            strlen(v)!=[value lengthOfBytesUsingEncoding:NSUTF8StringEncoding]) return MINE_EXPORT_UNSUPPORTED;
        int32_t status=mine_host_asset_export_writer_text_metadata(writer,k,v);
        if (status) return status;
    }
    return MINE_EXPORT_OK;
}
static BOOL textMediaType(NSString *type) {
    return [type isEqual:AVMediaTypeSubtitle] || [type isEqual:AVMediaTypeText];
}
static BOOL textSettings(NSDictionary *settings) {
    if (!settings)return YES;
    if (![settings isKindOfClass:NSDictionary.class])return NO;
    id type=settings[AVCaptionMediaTypeKey],subtype=settings[AVCaptionMediaSubTypeKey];
    for (NSString *key in settings) {
        if (![key isEqual:AVCaptionMediaTypeKey] && ![key isEqual:AVCaptionMediaSubTypeKey] &&
            ![key isEqual:AVCaptionTimeCodeFrameDurationKey] && ![key isEqual:AVCaptionUseDropFrameTimeCodeKey])return NO;
    }
    return (!type || textMediaType(type)) && (!subtype || [subtype isEqual:@"tx3g"] || [subtype isEqual:@((uint32_t)'tx3g')]);
}
@interface AVAssetWriter ()
- (BOOL)mineReady;
- (BOOL)mineAppendPCM:(CMSampleBufferRef)sample input:(AVAssetWriterInput *)input;
- (BOOL)mineFail:(NSError *)error;
- (BOOL)mineAppendImage:(CVPixelBufferRef)image pts:(CMTime)pts duration:(CMTime)duration input:(AVAssetWriterInput *)input;
- (BOOL)mineAppendCompressed:(CMSampleBufferRef)sample input:(AVAssetWriterInput *)input;
- (BOOL)mineAppendText:(NSData *)data timeRange:(CMTimeRange)range input:(AVAssetWriterInput *)input;
- (BOOL)mineAppendMetadata:(CMSampleBufferRef)sample input:(AVAssetWriterInput *)input;
- (void)mineSetRealTime:(BOOL)realTime forInput:(AVAssetWriterInput *)input;
- (void)mineSetMultiplePasses:(BOOL)multiple forInput:(AVAssetWriterInput *)input;
@end
@interface AVAssetWriterInput ()
@property(nonatomic,weak) AVAssetWriter *mineWriter;
- (void)mineSetRealTime:(BOOL)realTime;
- (void)mineSetMultiplePasses:(BOOL)multiple;
- (BOOL)mineEncodeImage:(CVPixelBufferRef)image pts:(CMTime)pts duration:(CMTime)duration;
- (CMTime)mineFrameDuration;
- (void)mineAccept;
- (BOOL)mineFinished;
- (void)mineSchedule;
- (OSStatus)mineFlush;
- (void)mineInvalidate;
@end
static void writerEncoded(void *refcon,void *frame,OSStatus status,VTEncodeInfoFlags flags,CMSampleBufferRef sample) {
    AVAssetWriterInput *input=(id)refcon;AVAssetWriter *writer=input.mineWriter;
    if(!writer)return;
    if(status || !sample)[writer mineFail:writerError(-11800,@"The hardware video encoder could not produce a sample.")];
    else [writer mineAppendCompressed:sample input:input];
}
@implementation AVAssetWriterInput {
    NSString *_mediaType;
    NSDictionary *_outputSettings;
    CMFormatDescriptionRef _sourceFormatHint;
    VTCompressionSessionRef _compression;
    BOOL _finished,_requestScheduled,_expectsMediaDataInRealTime,_performsMultiPassEncodingIfSupported;
    uint64_t _accepted;
    uint32_t _pixelFormat;
    dispatch_queue_t _requestQueue;
    void (^_requestBlock)(void);
}
@synthesize mediaType=_mediaType,outputSettings=_outputSettings,sourceFormatHint=_sourceFormatHint;
@synthesize expectsMediaDataInRealTime=_expectsMediaDataInRealTime;
@synthesize performsMultiPassEncodingIfSupported=_performsMultiPassEncodingIfSupported;
+ (instancetype)assetWriterInputWithMediaType:(NSString *)type outputSettings:(NSDictionary *)settings { return [[[self alloc]initWithMediaType:type outputSettings:settings]autorelease]; }
+ (instancetype)assetWriterInputWithMediaType:(NSString *)type outputSettings:(NSDictionary *)settings sourceFormatHint:(CMFormatDescriptionRef)format { return [[[self alloc]initWithMediaType:type outputSettings:settings sourceFormatHint:format]autorelease]; }
- (instancetype)initWithMediaType:(NSString *)type outputSettings:(NSDictionary *)settings { return [self initWithMediaType:type outputSettings:settings sourceFormatHint:NULL]; }
- (instancetype)initWithMediaType:(NSString *)type outputSettings:(NSDictionary *)settings sourceFormatHint:(CMFormatDescriptionRef)format {
    if(!(self=[super init]))return nil;
    if(![type isKindOfClass:NSString.class] || (settings && ![settings isKindOfClass:NSDictionary.class])){[self release];return nil;}
    _mediaType=[type copy];_outputSettings=[settings copy];_sourceFormatHint=format?(CMFormatDescriptionRef)CFRetain(format):NULL;
    _transform=CGAffineTransformIdentity;return self;
}
- (void)mineSetRealTime:(BOOL)value {
    if(value && _performsMultiPassEncodingIfSupported)
        @throw [NSException exceptionWithName:NSInvalidArgumentException reason:@"Real-time input cannot request multiple encoding passes." userInfo:nil];
    _expectsMediaDataInRealTime=value;
}
- (void)mineSetMultiplePasses:(BOOL)value {
    if(value && _expectsMediaDataInRealTime)
        @throw [NSException exceptionWithName:NSInvalidArgumentException reason:@"Real-time input cannot request multiple encoding passes." userInfo:nil];
    _performsMultiPassEncodingIfSupported=value;
}
- (void)setExpectsMediaDataInRealTime:(BOOL)value {
    AVAssetWriter *writer=self.mineWriter;
    if(writer)[writer mineSetRealTime:value forInput:self];else [self mineSetRealTime:value];
}
- (void)setPerformsMultiPassEncodingIfSupported:(BOOL)value {
    AVAssetWriter *writer=self.mineWriter;
    if(writer)[writer mineSetMultiplePasses:value forInput:self];else [self mineSetMultiplePasses:value];
}
/* VAAPI and NVENC sessions currently accept one chronological pass. */
- (BOOL)canPerformMultiplePasses { return NO; }
- (AVAssetWriterInputPassDescription *)currentPassDescription { return nil; }
- (void)markCurrentPassAsFinished {
    @throw [NSException exceptionWithName:NSInternalInconsistencyException reason:@"There is no active multipass encoding pass." userInfo:nil];
}
- (void)respondToEachPassDescriptionOnQueue:(dispatch_queue_t)queue usingBlock:(void (^)(void))block {
    if(!queue || !block)
        @throw [NSException exceptionWithName:NSInvalidArgumentException reason:@"Pass description requests require a queue and block." userInfo:nil];
    if(!self.canPerformMultiplePasses)
        @throw [NSException exceptionWithName:NSInternalInconsistencyException reason:@"The current writer input does not support multiple encoding passes." userInfo:nil];
}
- (BOOL)mineFinished { @synchronized(self){return _finished;} }
- (BOOL)isReadyForMoreMediaData { return !self.mineFinished && [self.mineWriter mineReady]; }
- (CMTime)mineFrameDuration {
    double rate=[_outputSettings[AVVideoCompressionPropertiesKey][AVVideoExpectedSourceFrameRateKey]doubleValue];if(rate<=0 || rate>1000)rate=30;
    return CMTimeMakeWithSeconds(1/rate,1000000);
}
- (BOOL)minePrepareEncoder:(CVPixelBufferRef)image {
    AVAssetWriter *writer=self.mineWriter;
    if(!_outputSettings)return [writer mineFail:writerError(-11838,@"Pixel-buffer input requires video output settings.")];
    uint32_t format=CVPixelBufferGetPixelFormatType(image);
    CMVideoCodecType codec=[_outputSettings[AVVideoCodecKey]isEqual:AVVideoCodecTypeHEVC]?kCMVideoCodecType_HEVC:kCMVideoCodecType_H264;
    BOOL tenBit=codec==kCMVideoCodecType_HEVC && (format==kCVPixelFormatType_420YpCbCr10BiPlanarVideoRange ||
                                               format==kCVPixelFormatType_420YpCbCr10BiPlanarFullRange);
    BOOL packed=codec==kCMVideoCodecType_H264 && format==kCVPixelFormatType_422YpCbCr8;
    if(!tenBit && !packed && format!=kCVPixelFormatType_32BGRA && format!=kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange &&
       format!=kCVPixelFormatType_420YpCbCr8BiPlanarFullRange)
        return [writer mineFail:writerError(-11838,@"This video input pixel format is unavailable to the hardware encoder.")];
    if(_compression)return format==_pixelFormat || [writer mineFail:writerError(-11800,@"Video input pixel format changed during writing.")];
    NSDictionary *attributes=@{(id)kCVPixelBufferPixelFormatTypeKey:@(format)};
    OSStatus status=VTCompressionSessionCreate(NULL,[_outputSettings[AVVideoWidthKey]intValue],[_outputSettings[AVVideoHeightKey]intValue],
        codec,NULL,(CFDictionaryRef)attributes,NULL,writerEncoded,self,&_compression);
    if(!status)status=VTSessionSetProperty((VTSessionRef)_compression,kVTCompressionPropertyKey_RealTime,(CFTypeRef)@(_expectsMediaDataInRealTime));
    NSDictionary *mapping=@{AVVideoAverageBitRateKey:(id)kVTCompressionPropertyKey_AverageBitRate,
        AVVideoProfileLevelKey:(id)kVTCompressionPropertyKey_ProfileLevel,AVVideoMaxKeyFrameIntervalKey:(id)kVTCompressionPropertyKey_MaxKeyFrameInterval,
        AVVideoMaxKeyFrameIntervalDurationKey:(id)kVTCompressionPropertyKey_MaxKeyFrameIntervalDuration,
        AVVideoAllowFrameReorderingKey:(id)kVTCompressionPropertyKey_AllowFrameReordering,AVVideoH264EntropyModeKey:(id)kVTCompressionPropertyKey_H264EntropyMode,
        AVVideoExpectedSourceFrameRateKey:(id)kVTCompressionPropertyKey_ExpectedFrameRate,AVVideoQualityKey:(id)kVTCompressionPropertyKey_Quality,
        (id)kVTCompressionPropertyKey_MasteringDisplayColorVolume:(id)kVTCompressionPropertyKey_MasteringDisplayColorVolume,
        (id)kVTCompressionPropertyKey_ContentLightLevelInfo:(id)kVTCompressionPropertyKey_ContentLightLevelInfo};
    NSDictionary *compression=_outputSettings[AVVideoCompressionPropertiesKey];
    for(id key in compression)if(!status)status=VTSessionSetProperty((VTSessionRef)_compression,(CFStringRef)mapping[key],(CFTypeRef)compression[key]);
    NSDictionary *color=_outputSettings[AVVideoColorPropertiesKey];
    NSArray *avKeys=@[AVVideoColorPrimariesKey,AVVideoTransferFunctionKey,AVVideoYCbCrMatrixKey];
    NSArray *cvKeys=@[(id)kCVImageBufferColorPrimariesKey,(id)kCVImageBufferTransferFunctionKey,(id)kCVImageBufferYCbCrMatrixKey];
    NSArray *vtKeys=@[(id)kVTCompressionPropertyKey_ColorPrimaries,(id)kVTCompressionPropertyKey_TransferFunction,(id)kVTCompressionPropertyKey_YCbCrMatrix];
    // The real editor restores these CVBuffer attachments immediately before
    // append. Preserve them when output settings have not overridden the field.
    for(unsigned i=0;i<3 && !status;++i) {
        id value=color[avKeys[i]];if(!value)value=(id)CVBufferGetAttachment(image,(CFStringRef)cvKeys[i],NULL);
        if(value)status=VTSessionSetProperty((VTSessionRef)_compression,(CFStringRef)vtKeys[i],(CFTypeRef)value);
    }
    id aspect=_outputSettings[AVVideoPixelAspectRatioKey];
    if(aspect && !status)status=VTSessionSetProperty((VTSessionRef)_compression,kVTCompressionPropertyKey_PixelAspectRatio,(CFTypeRef)aspect);
    if(status){VTCompressionSessionInvalidate(_compression);CFRelease(_compression);_compression=NULL;return [writer mineFail:writerError(-11838,@"The requested hardware video encoding settings are unavailable.")];}
    _pixelFormat=format;return YES;
}
- (BOOL)mineEncodeImage:(CVPixelBufferRef)image pts:(CMTime)pts duration:(CMTime)duration {
    if(![self minePrepareEncoder:image])return NO;
    // VT first offers a retained GPU surface to encode.cpp. CPU views are
    // requested only by its existing explicit fallback, never by this adaptor.
    OSStatus status=VTCompressionSessionEncodeFrame(_compression,image,pts,duration,NULL,NULL,NULL);
    if(status)return [self.mineWriter mineFail:writerError(-11800,@"The hardware encoder could not accept the input image.")];
    return self.mineWriter.status==AVAssetWriterStatusWriting;
}
- (BOOL)appendSampleBuffer:(CMSampleBufferRef)sample {
    if(!sample || !self.readyForMoreMediaData)return NO;
    if ([_mediaType isEqual:AVMediaTypeMetadata]) return [self.mineWriter mineAppendMetadata:sample input:self];
    if ([_mediaType isEqual:AVMediaTypeAudio]) {
        BOOL result=[self.mineWriter mineAppendPCM:sample input:self];
        if (result) [self mineAccept];
        return result;
    }
    CVImageBufferRef image=CMSampleBufferGetImageBuffer(sample);
    if(image)return [self.mineWriter mineAppendImage:image pts:CMSampleBufferGetPresentationTimeStamp(sample) duration:CMSampleBufferGetDuration(sample) input:self];
    if(_outputSettings)return [self.mineWriter mineFail:writerError(-11838,@"Compressed samples require passthrough input settings.")];
    BOOL result=[self.mineWriter mineAppendCompressed:sample input:self];if(result)[self mineAccept];return result;
}
- (void)mineAccept { @synchronized(self){++_accepted;} }
- (void)markAsFinished { @synchronized(self){_finished=YES;}[self stopRequestingMediaData]; }
- (OSStatus)mineFlush { return _compression?VTCompressionSessionCompleteFrames(_compression,kCMTimeInvalid):0; }
- (void)mineInvalidate { [self stopRequestingMediaData];if(_compression){VTCompressionSessionInvalidate(_compression);CFRelease(_compression);_compression=NULL;} }
- (void)mineSchedule {
    if(!self.readyForMoreMediaData)return;
    @synchronized(self) {
        if(!_requestBlock || !_requestQueue || _requestScheduled || _finished)return;
        _requestScheduled=YES;
        dispatch_async(_requestQueue,^{@autoreleasepool{
            void (^block)(void)=nil;uint64_t before;
            @synchronized(self){block=[_requestBlock copy];before=_accepted;}
            if(block && self.readyForMoreMediaData)block();[block release];
            BOOL changed;@synchronized(self){_requestScheduled=NO;changed=before!=_accepted;}
            if(changed)[self mineSchedule];
        }});
    }
}
- (void)requestMediaDataWhenReadyOnQueue:(dispatch_queue_t)queue usingBlock:(void (^)(void))block {
    if(!queue || !block)@throw [NSException exceptionWithName:NSInvalidArgumentException reason:@"Media input requests require a queue and block." userInfo:nil];
    [self stopRequestingMediaData];@synchronized(self){_requestQueue=queue;dispatch_retain(queue);_requestBlock=[block copy];}
    [self mineSchedule];
}
- (void)stopRequestingMediaData { @synchronized(self){[_requestBlock release];_requestBlock=nil;if(_requestQueue)dispatch_release(_requestQueue);_requestQueue=NULL;} }
- (void)dealloc { [self mineInvalidate];[_mediaType release];[_outputSettings release];CFRelease(_sourceFormatHint);[super dealloc]; }
@end

@implementation AVAssetWriter {
    NSURL *_outputURL;
    NSString *_outputFileType;
    NSMutableArray *_inputs;
    NSArray *_metadata;
    AVAssetWriterStatus _status;
    NSError *_error;
    int _descriptor;
    void *_native;
    CMVideoCodecType _videoCodec;
    NSData *_compressedConfiguration;
    CMFormatDescriptionRef _compressedFormat;
    mine_hdr10_metadata _hdr10;
    uint32_t _compressedColor;
    BOOL _started,_configured,_finishing,_created,_ended;
    CMTime _startTime,_lastInputPTS,_lastInputEnd;
    CMTime _movieFragmentInterval,_initialMovieFragmentInterval;
}
@synthesize outputURL=_outputURL,outputFileType=_outputFileType;
+ (instancetype)assetWriterWithURL:(NSURL *)url fileType:(NSString *)type error:(NSError **)error { return [[[self alloc]initWithURL:url fileType:type error:error]autorelease]; }
- (instancetype)initWithURL:(NSURL *)url fileType:(NSString *)type error:(NSError **)error {
    if(error)*error=nil;if(!(self=[super init]))return nil;_descriptor=-1;
    if(![url isKindOfClass:NSURL.class] || !url.isFileURL || (url.host.length && ![url.host.lowercaseString isEqual:@"localhost"]) ||
       (![type isEqual:AVFileTypeQuickTimeMovie] && ![type isEqual:AVFileTypeMPEG4] && ![type isEqual:AVFileTypeAppleM4A])) {
        if(error)*error=writerError(-11838,@"The writer requires a local MOV, MP4 or M4A output URL.");[self release];return nil;
    }
    if(access(url.fileSystemRepresentation,F_OK)==0){if(error)*error=writerError(-11823,@"The output file already exists.");[self release];return nil;}
    _outputURL=[url copy];_outputFileType=[type copy];_inputs=[NSMutableArray new];
    _movieFragmentInterval=_initialMovieFragmentInterval=kCMTimeInvalid;
    return self;
}
- (NSArray *)inputs { @synchronized(self){return [[_inputs copy]autorelease];} }
- (CMTime)movieFragmentInterval { @synchronized(self) { return _movieFragmentInterval; } }
- (CMTime)initialMovieFragmentInterval { @synchronized(self) { return _initialMovieFragmentInterval; } }
- (void)mineSetMovieFragmentInterval:(CMTime)interval initial:(BOOL)initial {
    @synchronized(self) {
        if (_status!=AVAssetWriterStatusUnknown)
            @throw [NSException exceptionWithName:NSInternalInconsistencyException
                reason:@"Configure the movie fragment interval before starting the writer." userInfo:nil];
        if (!MineAVMovieFragmentIntervalMicros(interval,NULL))
            @throw [NSException exceptionWithName:NSInvalidArgumentException
                reason:@"A movie fragment interval must be a positive, representable duration or kCMTimeInvalid." userInfo:nil];
        if (initial) _initialMovieFragmentInterval=interval;
        else _movieFragmentInterval=interval;
    }
}
- (void)setMovieFragmentInterval:(CMTime)interval { [self mineSetMovieFragmentInterval:interval initial:NO]; }
- (void)setInitialMovieFragmentInterval:(CMTime)interval { [self mineSetMovieFragmentInterval:interval initial:YES]; }
- (NSArray *)metadata { @synchronized(self){return [[_metadata retain]autorelease];} }
- (void)setMetadata:(NSArray *)items {
    @synchronized(self) {
        if (_status!=AVAssetWriterStatusUnknown)
            @throw [NSException exceptionWithName:NSInternalInconsistencyException reason:@"Configure movie metadata before starting the writer." userInfo:nil];
        if (items && ![items isKindOfClass:NSArray.class])
            @throw [NSException exceptionWithName:NSInvalidArgumentException reason:@"Movie metadata requires an array of metadata items." userInfo:nil];
        NSMutableArray *snapshot=[NSMutableArray arrayWithCapacity:items.count];
        for (AVMetadataItem *item in items) {
            if (![item isKindOfClass:AVMetadataItem.class])
                @throw [NSException exceptionWithName:NSInvalidArgumentException reason:@"Movie metadata requires AVMetadataItem values." userInfo:nil];
            [snapshot addObject:[[item copy]autorelease]];
        }
        NSArray *copy=[snapshot copy];
        [_metadata release];_metadata=copy;
    }
}
- (AVAssetWriterStatus)status { @synchronized(self){return _status;} }
- (NSError *)error { @synchronized(self){return [[_error retain]autorelease];} }
- (BOOL)canApplyOutputSettings:(NSDictionary *)settings forMediaType:(NSString *)type { return ([type isEqual:AVMediaTypeVideo] && ![_outputFileType isEqual:AVFileTypeAppleM4A] &&
           (!proresTag(settings) || [_outputFileType isEqual:AVFileTypeQuickTimeMovie]) && videoSettings(settings)) ||
           ([type isEqual:AVMediaTypeAudio] && (aacSettings(settings) || ([_outputFileType isEqual:AVFileTypeQuickTimeMovie] && pcmSettings(settings)))) ||
           (textMediaType(type) && ![_outputFileType isEqual:AVFileTypeAppleM4A] && textSettings(settings)) ||
           ([type isEqual:AVMediaTypeMetadata] && !settings && ![_outputFileType isEqual:AVFileTypeAppleM4A]); }
- (BOOL)canAddInput:(AVAssetWriterInput *)input {
    @synchronized(self) {
        if (_status!=AVAssetWriterStatusUnknown || ![input isKindOfClass:AVAssetWriterInput.class] ||
            input.mineWriter || ![self canApplyOutputSettings:input.outputSettings forMediaType:input.mediaType]) return NO;
        if ([input.mediaType isEqual:AVMediaTypeVideo] && !input.outputSettings && input.sourceFormatHint &&
            mine_prores_profile(CMFormatDescriptionGetMediaSubType(input.sourceFormatHint))>=0 &&
            ![_outputFileType isEqual:AVFileTypeQuickTimeMovie])return NO;
        if ([input.mediaType isEqual:AVMediaTypeMetadata] && !mineAVBoxedMetadataDescription(input.sourceFormatHint)) return NO;
        for (AVAssetWriterInput *old in _inputs)
            if ([old.mediaType isEqual:input.mediaType] || (textMediaType(old.mediaType) && textMediaType(input.mediaType)) ||
                (old.performsMultiPassEncodingIfSupported && input.expectsMediaDataInRealTime) ||
                (old.expectsMediaDataInRealTime && input.performsMultiPassEncodingIfSupported))return NO;
        return YES;
    }
}
- (void)addInput:(AVAssetWriterInput *)input {
    @synchronized(self){if(![self canAddInput:input])@throw [NSException exceptionWithName:NSInvalidArgumentException reason:@"This media input cannot be added to the writer." userInfo:nil];[_inputs addObject:input];input.mineWriter=self;}
}
- (void)mineSetRealTime:(BOOL)realTime forInput:(AVAssetWriterInput *)input {
    @synchronized(self) {
        if(_status!=AVAssetWriterStatusUnknown)
            @throw [NSException exceptionWithName:NSInternalInconsistencyException reason:@"Configure real-time input before starting the writer." userInfo:nil];
        for(AVAssetWriterInput *other in _inputs)
            if(realTime && other.performsMultiPassEncodingIfSupported)
                @throw [NSException exceptionWithName:NSInvalidArgumentException reason:@"A writer cannot mix real-time input with multipass encoding." userInfo:nil];
        [input mineSetRealTime:realTime];
    }
}
- (void)mineSetMultiplePasses:(BOOL)multiple forInput:(AVAssetWriterInput *)input {
    @synchronized(self) {
        if(_status!=AVAssetWriterStatusUnknown)
            @throw [NSException exceptionWithName:NSInternalInconsistencyException reason:@"Configure multipass encoding before starting the writer." userInfo:nil];
        for(AVAssetWriterInput *other in _inputs)
            if(multiple && other.expectsMediaDataInRealTime)
                @throw [NSException exceptionWithName:NSInvalidArgumentException reason:@"A writer cannot mix real-time input with multipass encoding." userInfo:nil];
        [input mineSetMultiplePasses:multiple];
    }
}
- (void)mineCleanup:(BOOL)discard {
    if(_native){mine_host_asset_export_writer_close(_native);_native=NULL;}
    if(_descriptor>=0){close(_descriptor);_descriptor=-1;}
    if(discard && _created){unlink(_outputURL.fileSystemRepresentation);_created=NO;}
}
- (BOOL)mineFail:(NSError *)error {
    @synchronized(self){if(_status==AVAssetWriterStatusUnknown || _status==AVAssetWriterStatusWriting){_status=AVAssetWriterStatusFailed;_error=[error retain];[self mineCleanup:YES];}return NO;}
}
- (BOOL)startWriting {
    @synchronized(self) {
        if(_status!=AVAssetWriterStatusUnknown)return NO;
        if(!_inputs.count)return [self mineFail:writerError(-11838,@"The writer requires a supported media input.")];
        uint32_t type=[_outputFileType isEqual:AVFileTypeMPEG4]?MINE_EXPORT_MP4:
            [_outputFileType isEqual:AVFileTypeAppleM4A]?MINE_EXPORT_M4A:MINE_EXPORT_MOV;
        uint32_t flags=_shouldOptimizeForNetworkUse?MINE_EXPORT_OPTIMIZE_NETWORK:0;
        int64_t fragmentMicros=0,initialMicros=0;
        MineAVMovieFragmentIntervalMicros(_movieFragmentInterval,&fragmentMicros);
        MineAVMovieFragmentIntervalMicros(_initialMovieFragmentInterval,&initialMicros);
        if (fragmentMicros && (type!=MINE_EXPORT_MOV || _shouldOptimizeForNetworkUse))
            return [self mineFail:writerError(-11838,@"Movie fragments require QuickTime MOV with network optimization disabled.")];
        _descriptor=open(_outputURL.fileSystemRepresentation,O_RDWR|O_CREAT|O_EXCL|O_CLOEXEC,0666);
        if(_descriptor<0)return [self mineFail:writerError(errno==EEXIST?-11823:-11800,@"The output file could not be created.")];
        _created=YES;
        BOOL expectsVideo=NO,expectsAudio=NO,expectsText=NO;
        for (AVAssetWriterInput *input in _inputs) {
            expectsVideo|=[input.mediaType isEqual:AVMediaTypeVideo];
            expectsAudio|=[input.mediaType isEqual:AVMediaTypeAudio];
            expectsText|=textMediaType(input.mediaType);
            if ([input.mediaType isEqual:AVMediaTypeAudio] && input.expectsMediaDataInRealTime)
                flags|=MINE_EXPORT_REALTIME_AUDIO_LEADIN;
        }
        if(mine_host_asset_export_writer_open(_descriptor,type,flags,&_native))
            return [self mineFail:writerError(-11800,@"The output movie container could not be opened.")];
        if (fragmentMicros) {
            int32_t status=mine_host_asset_export_writer_fragment(_native,fragmentMicros,initialMicros);
            if (status) return [self mineFail:writerError(status==MINE_EXPORT_IO?-11800:-11838,
                @"The output movie container could not configure the requested fragment intervals.")];
        }
        int32_t metadataStatus=writeMetadata(_native,_metadata);
        if (metadataStatus) return [self mineFail:writerError(metadataStatus==MINE_EXPORT_UNSUPPORTED?-11838:-11800,
            @"The output movie container could not write the requested metadata.")];
        for (AVAssetWriterInput *input in _inputs) if ([input.mediaType isEqual:AVMediaTypeMetadata]) {
            NSData *desc=mineAVBoxedMetadataDescription(input.sourceFormatHint);
            uint32_t scale=input.mediaTimeScale>0 ? (uint32_t)input.mediaTimeScale : 1000000;
            if (!desc || desc.length>UINT32_MAX || mine_host_asset_export_writer_metadata_track(_native,scale,
                    expectsText || expectsVideo || expectsAudio,desc.bytes,(uint32_t)desc.length))
                return [self mineFail:writerError(-11838,@"The movie cannot store the requested metadata stream.")];
        }
        for (AVAssetWriterInput *input in _inputs) if (textMediaType(input.mediaType)) {
            uint32_t scale=input.mediaTimeScale>0 ? (uint32_t)input.mediaTimeScale : 1000000;
            if (mine_host_asset_export_writer_text_track(_native,scale,expectsAudio || expectsVideo))
                return [self mineFail:writerError(-11838,@"The movie cannot store the requested timed-text stream.")];
        }
        for (AVAssetWriterInput *input in _inputs) if ([input.mediaType isEqual:AVMediaTypeAudio]) {
            NSDictionary *settings=input.outputSettings;
            unsigned rate=[settings[AVSampleRateKey]unsignedIntValue],channels=[settings[AVNumberOfChannelsKey]unsignedIntValue];
            BOOL aac=[settings[AVFormatIDKey]unsignedIntValue]==kAudioFormatMPEG4AAC;
            int status=aac?mine_host_asset_export_writer_aac(_native,rate,channels,aacBitRate(settings,rate,channels),expectsVideo):
                mine_host_asset_export_writer_audio(_native,rate,channels,expectsVideo);
            if(status)return [self mineFail:writerError(-11838,@"The movie cannot encode or store the requested audio stream.")];
        }
        _status=AVAssetWriterStatusWriting;return YES;
    }
}
- (BOOL)mineAppendText:(NSData *)data timeRange:(CMTimeRange)range input:(AVAssetWriterInput *)input {
    @synchronized(self) {
        BOOL metadata=[input.mediaType isEqual:AVMediaTypeMetadata];
        if (![self mineReady] || input.mineWriter!=self || input.mineFinished || !data || (!metadata && data.length<2) ||
            data.length>UINT32_MAX || !writerTime(range.start) || range.start.epoch!=_startTime.epoch ||
            !writerTime(range.duration) || range.duration.epoch || range.duration.value<=0)
            return NO;
        int64_t pts=writerMicros(CMTimeSubtract(range.start,_startTime));
        int64_t duration=writerMicros(range.duration);
        if (pts<0 || duration<=0)return NO;
        int status=metadata ? mine_host_asset_export_writer_metadata_sample(_native,data.bytes,(uint32_t)data.length,pts,duration)
                            : mine_host_asset_export_writer_text_sample(_native,data.bytes,(uint32_t)data.length,pts,duration);
        if (status==MINE_EXPORT_INVALID)return NO;
        if (status)return [self mineFail:writerError(-11800,@"The timed-text sample could not be written.")];
        CMTime end=CMTimeRangeGetEnd(range);
        if (!writerTime(_lastInputEnd) || CMTimeCompare(end,_lastInputEnd)>0)_lastInputEnd=end;
        [input mineAccept];
        return YES;
    }
}
- (BOOL)mineAppendMetadata:(CMSampleBufferRef)sample input:(AVAssetWriterInput *)input {
    CMFormatDescriptionRef actual=CMSampleBufferGetFormatDescription(sample);
    if (CMSampleBufferMakeDataReady(sample) || CMSampleBufferGetNumSamples(sample)!=1 ||
        (actual!=input.sourceFormatHint && ![mineAVBoxedMetadataDescription(actual)
             isEqual:mineAVBoxedMetadataDescription(input.sourceFormatHint)])) return NO;
    CMBlockBufferRef block=CMSampleBufferGetDataBuffer(sample);
    size_t length=CMSampleBufferGetSampleSize(sample,0), available=0;
    char *bytes=NULL; NSData *data=nil;
    if (!length) data=[NSData data];
    else if (!block || length>UINT32_MAX || CMBlockBufferGetDataPointer(block,0,&available,NULL,&bytes)) return NO;
    else if (available>=length) data=[NSData dataWithBytesNoCopy:bytes length:length freeWhenDone:NO];
    else {
        NSMutableData *copy=[NSMutableData dataWithLength:length];
        if (CMBlockBufferCopyDataBytes(block,0,length,copy.mutableBytes)) return NO;
        data=copy;
    }
    return [self mineAppendText:data timeRange:CMTimeRangeMake(CMSampleBufferGetPresentationTimeStamp(sample),
                                                               CMSampleBufferGetDuration(sample)) input:input];
}
- (BOOL)mineReady { @synchronized(self){return _status==AVAssetWriterStatusWriting && _started && !_finishing && !_ended;} }
- (void)startSessionAtSourceTime:(CMTime)time {
    @synchronized(self) {
        if(_status!=AVAssetWriterStatusWriting || _started || !writerTime(time))
            @throw [NSException exceptionWithName:NSInvalidArgumentException reason:@"Start a writer session once with a valid source time after startWriting." userInfo:nil];
        _started=YES;_startTime=time;
    }
    for(AVAssetWriterInput *input in self.inputs)[input mineSchedule];
}
- (void)endSessionAtSourceTime:(CMTime)time {
    @synchronized(self) {
        if(_status!=AVAssetWriterStatusWriting || !_started || !writerTime(time) || !writerTime(_lastInputEnd) || CMTimeCompare(time,_lastInputEnd)!=0)
            [self mineFail:writerError(-11838,@"An edited session endpoint requires the composition writer.")];
        else _ended=YES;
    }
}
- (BOOL)mineEncodeProResImage:(CVPixelBufferRef)image pts:(CMTime)pts duration:(CMTime)duration
                         input:(AVAssetWriterInput *)input codec:(uint32_t)codec {
    uint32_t width=[input.outputSettings[AVVideoWidthKey]unsignedIntValue];
    uint32_t height=[input.outputSettings[AVVideoHeightKey]unsignedIntValue];
    OSType pixelFormat=CVPixelBufferGetPixelFormatType(image);
    BOOL alpha=mine_prores_profile(codec)>=4;
    BOOL validFormat=alpha?(pixelFormat==kCVPixelFormatType_32BGRA || pixelFormat==kCVPixelFormatType_4444AYpCbCr16):
        pixelFormat==kCVPixelFormatType_422YpCbCr10BiPlanarVideoRange;
    if(!validFormat ||
       CVPixelBufferGetWidth(image)!=width || CVPixelBufferGetHeight(image)!=height ||
       CVPixelBufferGetPlaneCount(image)!=(alpha?0:2))
        return [self mineFail:writerError(-11838,@"The ProRes profile requires matching input dimensions and pixel format.")];
    if(!_configured) {
        CMTime cadence=duration.value<=INT32_MAX?duration:[input mineFrameDuration];
        CGAffineTransform t=input.transform;
        mine_asset_writer_video video={
            .width=width,.height=height,.time_scale=input.mediaTimeScale>0?(uint32_t)input.mediaTimeScale:0,
            .frame_rate_numerator=(uint32_t)cadence.timescale,.frame_rate_denominator=(uint32_t)cadence.value,
            .transform={t.a,t.b,t.c,t.d,t.tx,t.ty}};
        uint32_t color=proresInputColor(input.outputSettings,image);
        if(mine_host_asset_export_writer_prores(_native,&video,codec,color))
            return [self mineFail:writerError(-11838,@"The requested ProRes settings are unavailable.")];
        _videoCodec=codec;_configured=YES;
    }
    if(CVPixelBufferLockBaseAddress(image,kCVPixelBufferLock_ReadOnly))
        return [self mineFail:writerError(-11800,@"The ProRes input pixels could not be read.")];
    mine_asset_writer_prores_frame frame={
        .luma=alpha?CVPixelBufferGetBaseAddress(image):CVPixelBufferGetBaseAddressOfPlane(image,0),
        .chroma=alpha?NULL:CVPixelBufferGetBaseAddressOfPlane(image,1),
        .luma_stride=(uint32_t)(alpha?CVPixelBufferGetBytesPerRow(image):CVPixelBufferGetBytesPerRowOfPlane(image,0)),
        .chroma_stride=alpha?0:(uint32_t)CVPixelBufferGetBytesPerRowOfPlane(image,1),
        .width=width,.height=height,.pts=writerMicros(CMTimeSubtract(pts,_startTime)),.duration=writerMicros(duration)};
    int status=alpha?mine_host_asset_export_writer_prores_frame_for_format(_native,&frame,pixelFormat):
        mine_host_asset_export_writer_prores_frame(_native,&frame);
    CVPixelBufferUnlockBaseAddress(image,kCVPixelBufferLock_ReadOnly);
    return !status || [self mineFail:writerError(-11800,@"The ProRes frame could not be encoded and written.")];
}
- (BOOL)mineAppendImage:(CVPixelBufferRef)image pts:(CMTime)pts duration:(CMTime)duration input:(AVAssetWriterInput *)input {
    @synchronized(self) {
        if(![self mineReady] || input.mineFinished || input.mineWriter!=self || !image || !writerTime(pts) || pts.epoch!=_startTime.epoch || CMTimeCompare(pts,_startTime)<0 ||
           (writerTime(_lastInputPTS) && CMTimeCompare(pts,_lastInputPTS)<=0))return NO;
        if(!writerTime(duration) || duration.value<=0)duration=[input mineFrameDuration];
        uint32_t prores=proresTag(input.outputSettings);
        BOOL accepted=prores?[self mineEncodeProResImage:image pts:pts duration:duration input:input codec:prores]:
            [input mineEncodeImage:image pts:pts duration:duration];
        if(!accepted)return NO;
        _lastInputPTS=pts;CMTime end=CMTimeAdd(pts,duration);
        if(!writerTime(_lastInputEnd) || CMTimeCompare(end,_lastInputEnd)>0)_lastInputEnd=end;[input mineAccept];return YES;
    }
}
- (BOOL)mineAppendPCM:(CMSampleBufferRef)sample input:(AVAssetWriterInput *)input {
    if (!sample) return NO;
    OSStatus status=CMSampleBufferMakeDataReady(sample);
    @synchronized(self) {
        if (![self mineReady] || input.mineWriter!=self) return NO;
        const AudioStreamBasicDescription *asbd=CMAudioFormatDescriptionGetStreamBasicDescription(CMSampleBufferGetFormatDescription(sample));
        uint32_t rate=[input.outputSettings[AVSampleRateKey] unsignedIntValue], channels=[input.outputSettings[AVNumberOfChannelsKey] unsignedIntValue];
        CMItemCount frames=CMSampleBufferGetNumSamples(sample);
        uint32_t format=0,frameBytes=0;
        if (asbd && asbd->mFormatID==kAudioFormatLinearPCM && asbd->mChannelsPerFrame==channels && asbd->mSampleRate==rate &&
            !(asbd->mFormatFlags & (kAudioFormatFlagIsBigEndian|kAudioFormatFlagIsNonInterleaved))) {
            if (asbd->mBitsPerChannel==16 && (asbd->mFormatFlags & kAudioFormatFlagIsSignedInteger) &&
                !(asbd->mFormatFlags & kAudioFormatFlagIsFloat)) {
                format=MINE_EXPORT_PCM_S16LE;frameBytes=2*channels;
            } else if ([input.outputSettings[AVFormatIDKey] unsignedIntValue]==kAudioFormatMPEG4AAC &&
                       asbd->mBitsPerChannel==32 && (asbd->mFormatFlags & kAudioFormatFlagIsFloat)) {
                format=MINE_EXPORT_PCM_F32LE;frameBytes=4*channels;
            }
        }
        if (!frameBytes || asbd->mBytesPerFrame!=frameBytes || frames<=0 || frames>INT32_MAX/frameBytes)
            return [self mineFail:writerError(-11838,@"The sample does not match the PCM output settings.")];
        CMTime position=CMTimeConvertScale(CMTimeSubtract(CMSampleBufferGetPresentationTimeStamp(sample),_startTime),rate,kCMTimeRoundingMethod_Default);
        if (!writerTime(position) || position.value<0) return [self mineFail:writerError(-11800,@"The audio sample has an invalid timestamp.")];
        size_t bytes=(size_t)frames*frameBytes;
        // Interleaved PCM can already have a complete block installed while
        // its sample readiness flag remains clear. Honor any readiness handler
        // or recorded failure before consuming the complete block directly.
        CMBlockBufferRef block=(CMBlockBufferRef)CFRetain(CMSampleBufferGetDataBuffer(sample)),contiguous=NULL;
        if (status==kCMSampleBufferError_BufferNotReady && block && !CMSampleBufferHasDataFailed(sample,NULL))status=0;
        char *data=NULL;size_t available=0;
        if (!status && (!block || CMSampleBufferGetTotalSampleSize(sample)!=bytes || CMBlockBufferGetDataLength(block)<bytes))
            status=kCMSampleBufferError_InvalidSampleData;
        if (!status)status=CMBlockBufferGetDataPointer(block,0,&available,NULL,&data);
        if (!status && available<bytes) {
            status=CMBlockBufferCreateContiguous(NULL,block,NULL,NULL,0,bytes,0,&contiguous);
            if (!status)status=CMBlockBufferGetDataPointer(contiguous,0,NULL,NULL,&data);
        }
        BOOL ok=!status && data && !mine_host_asset_export_writer_pcm_interleaved(_native,(const uint8_t *)data,
            (uint32_t)frames,position.value,format);
        CFRelease(contiguous);CFRelease(block);
        if(ok) {
            CMTime end=CMTimeAdd(CMSampleBufferGetPresentationTimeStamp(sample),CMTimeMake(frames,rate));
            if(!writerTime(_lastInputEnd) || CMTimeCompare(end,_lastInputEnd)>0)_lastInputEnd=end;
        }
        return ok || [self mineFail:writerError(-11800,@"The PCM audio sample could not be written.")];
    }
}
- (BOOL)mineAppendCompressed:(CMSampleBufferRef)sample input:(AVAssetWriterInput *)input {
    @synchronized(self) {
        if(_status!=AVAssetWriterStatusWriting || !_started || input.mineWriter!=self || !sample || CMSampleBufferGetNumSamples(sample)!=1)return NO;
        CMFormatDescriptionRef format=CMSampleBufferGetFormatDescription(sample);
        CMBlockBufferRef block=CMSampleBufferGetDataBuffer(sample);
        CMVideoCodecType codec=CMFormatDescriptionGetMediaSubType(format);
        BOOL hevc=codec==kCMVideoCodecType_HEVC;
        BOOL prores=mine_prores_profile(codec)>=0;
        if((!hevc && !prores && codec!=kCMVideoCodecType_H264) || !block)
            return [self mineFail:writerError(-11838,@"This writer accepts H.264, HEVC and ProRes video samples.")];
        if(prores && ![_outputFileType isEqual:AVFileTypeQuickTimeMovie])
            return [self mineFail:writerError(-11838,@"ProRes samples require QuickTime MOV.")];
        if(_configured && _videoCodec!=codec)
            return [self mineFail:writerError(-11838,@"The compressed video codec changed during writing.")];
        NSData *configuration=nil;
        uint32_t color=0;
        mine_hdr10_metadata hdr={0};
        if(!_configured || ((hevc||prores) && _compressedFormat!=format)) {
            NSDictionary *atoms=(id)CMFormatDescriptionGetExtension(format,kCMFormatDescriptionExtension_SampleDescriptionExtensionAtoms);
            if(!prores)configuration=atoms[hevc?@"hvcC":@"avcC"];
            if(hevc||prores || atoms[@"colr"] ||
               CMFormatDescriptionGetExtension(format,kCMFormatDescriptionExtension_ColorPrimaries) ||
               CMFormatDescriptionGetExtension(format,kCMFormatDescriptionExtension_TransferFunction) ||
               CMFormatDescriptionGetExtension(format,kCMFormatDescriptionExtension_YCbCrMatrix))
                color=writerColor(format,atoms[@"colr"]);
            if(hevc && !writerHDR10(format,atoms,&hdr))
                return [self mineFail:writerError(-11838,@"The HEVC sample has invalid HDR10 metadata.")];
            if(_configured) {
                CMVideoDimensions previous=CMVideoFormatDescriptionGetDimensions(_compressedFormat);
                CMVideoDimensions next=CMVideoFormatDescriptionGetDimensions(format);
                if((!prores && ![_compressedConfiguration isEqual:configuration]) || _compressedColor!=color ||
                   memcmp(&_hdr10,&hdr,sizeof(hdr)) || previous.width!=next.width || previous.height!=next.height)
                    return [self mineFail:writerError(-11838,@"The compressed video configuration changed during writing.")];
                CFRelease(_compressedFormat);
                _compressedFormat=(CMFormatDescriptionRef)CFRetain(format);
            }
        }
        CMTime pts=CMSampleBufferGetPresentationTimeStamp(sample),dts=CMSampleBufferGetDecodeTimeStamp(sample),duration=CMSampleBufferGetDuration(sample);
        if(!_configured) {
            BOOL cadence=writerTime(duration) && duration.value>0 && duration.value<=INT32_MAX;
            if(!prores && (![configuration isKindOfClass:NSData.class] || configuration.length>UINT32_MAX))
                return [self mineFail:writerError(-11800,@"The compressed sample has no writable decoder configuration.")];
            CMVideoDimensions dimensions=CMVideoFormatDescriptionGetDimensions(format);
            CGAffineTransform t=input.transform;
            mine_asset_writer_video video={.avcc=configuration.bytes,.avcc_size=(uint32_t)configuration.length,.width=dimensions.width,.height=dimensions.height,
                .time_scale=input.mediaTimeScale>0?(uint32_t)input.mediaTimeScale:0,.frame_rate_numerator=cadence?(uint32_t)duration.timescale:0,
                .frame_rate_denominator=cadence?(uint32_t)duration.value:0,
                .transform={t.a,t.b,t.c,t.d,t.tx,t.ty}};
            int status=hevc?mine_host_asset_export_writer_video_hdr10(_native,&video,codec,color,&hdr):
                (prores||color)?mine_host_asset_export_writer_video_color(_native,&video,codec,color):
                       mine_host_asset_export_writer_video(_native,&video);
            if(status)
                return [self mineFail:writerError(-11800,@"The compressed sample has no writable video format description.")];
            if(hevc||prores) {
                _compressedConfiguration=[configuration copy];_compressedFormat=(CMFormatDescriptionRef)CFRetain(format);
                _compressedColor=color;_hdr10=hdr;
            }
            _videoCodec=codec;_configured=YES;
        }
        if(!writerTime(pts) || pts.epoch!=_startTime.epoch || (writerTime(dts) && dts.epoch!=_startTime.epoch))return [self mineFail:writerError(-11800,@"The input sample has an invalid presentation or decode timestamp.")];
        int64_t p=writerMicros(CMTimeSubtract(pts,_startTime));
        int64_t d=writerTime(dts)?writerMicros(CMTimeSubtract(dts,_startTime)):p;
        int64_t length=writerMicros(duration);if(length<0)length=0;
        char *data=NULL;size_t bytes=0,available=0;
        if(CMBlockBufferGetDataPointer(block,0,&available,&bytes,&data) || !data || !bytes)
            return [self mineFail:writerError(-11800,@"The compressed sample has no readable packet bytes.")];
        size_t sampleBytes=CMSampleBufferGetTotalSampleSize(sample);
        if(sampleBytes>bytes)return [self mineFail:writerError(-11800,@"The compressed sample size exceeds its packet buffer.")];
        if(sampleBytes)bytes=sampleBytes;
        CFArrayRef attachments=CMSampleBufferGetSampleAttachmentsArray(sample,0);BOOL key=YES;
        if(attachments && CFArrayGetCount(attachments))key=![(id)CFDictionaryGetValue((CFDictionaryRef)CFArrayGetValueAtIndex(attachments,0),kCMSampleAttachmentKey_NotSync)boolValue];
        CMBlockBufferRef contiguous=NULL;
        if(available<bytes) {
            if(CMBlockBufferCreateContiguous(NULL,block,NULL,NULL,0,bytes,0,&contiguous) ||
               CMBlockBufferGetDataPointer(contiguous,0,NULL,NULL,&data)) {
                CFRelease(contiguous);
                return [self mineFail:writerError(-11800,@"The compressed sample bytes could not be read.")];
            }
        }
        int writeError=mine_host_asset_export_writer_append(_native,(const uint8_t *)data,bytes,p,d,length,key?1:0);
        CFRelease(contiguous);
        if(writeError)
            return [self mineFail:writerError(-11800,@"The compressed sample could not be written with its timestamps.")];
        if(!input.outputSettings){_lastInputPTS=pts;CMTime end=CMTimeAdd(pts,duration);
        if(!writerTime(_lastInputEnd) || CMTimeCompare(end,_lastInputEnd)>0)_lastInputEnd=end;}
        return YES;
    }
}
- (void)mineFinishWriting {
    @synchronized(self) {
        if(_status!=AVAssetWriterStatusWriting)return;
        for(AVAssetWriterInput *input in _inputs){[input markAsFinished];if([input mineFlush]){[self mineFail:writerError(-11800,@"The hardware encoder could not finish pending video frames.")];return;}}
        if(_status!=AVAssetWriterStatusWriting)return;
        if(mine_host_asset_export_writer_finish(_native) || fsync(_descriptor)){[self mineFail:writerError(-11800,@"The output movie could not be finalized.")];return;}
        [self mineCleanup:NO];_status=AVAssetWriterStatusCompleted;
        for(AVAssetWriterInput *input in _inputs)[input mineInvalidate];
    }
}
- (void)finishWritingWithCompletionHandler:(void (^)(void))handler {
    @synchronized(self){if(_finishing)@throw [NSException exceptionWithName:NSInvalidArgumentException reason:@"The writer is already finishing." userInfo:nil];_finishing=YES;}
    dispatch_async(dispatch_get_global_queue(DISPATCH_QUEUE_PRIORITY_DEFAULT,0),^{@autoreleasepool{[self mineFinishWriting];if(handler)handler();}});
}
- (BOOL)finishWriting { @synchronized(self){_finishing=YES;}[self mineFinishWriting];return self.status==AVAssetWriterStatusCompleted; }
- (void)cancelWriting {
    @synchronized(self){if(_status==AVAssetWriterStatusUnknown || _status==AVAssetWriterStatusWriting){_status=AVAssetWriterStatusCancelled;for(AVAssetWriterInput *input in _inputs)[input mineInvalidate];[self mineCleanup:YES];}}
}
- (void)dealloc { [self cancelWriting];[self mineCleanup:NO];[_outputURL release];[_outputFileType release];[_inputs release];[_error release];[_metadata release];[_compressedConfiguration release];CFRelease(_compressedFormat);[super dealloc]; }
@end

static void appendTextU16(NSMutableData *data,uint16_t value) {
    uint8_t bytes[]={value>>8,value};
    [data appendBytes:bytes length:sizeof(bytes)];
}
static void appendTextU32(NSMutableData *data,uint32_t value) {
    appendTextU16(data,value>>16);
    appendTextU16(data,value);
}
static uint8_t textColorComponent(CGFloat value) {
    return (uint8_t)round(fmin(1,fmax(0,value))*255);
}
static void appendCaptionStyles(AVCaption *caption,NSUInteger offset,NSMutableData *styles,uint16_t *count) {
    NSUInteger length=caption.text.length;
    for (NSUInteger start=0;start<length;) {
        NSRange weight=NSMakeRange(start,length-start),face=weight,decoration=weight,colorRange=weight;
        BOOL bold=[caption fontWeightAtIndex:(NSInteger)start range:&weight]==AVCaptionFontWeightBold;
        BOOL italic=[caption fontStyleAtIndex:(NSInteger)start range:&face]==AVCaptionFontStyleItalic;
        BOOL underline=([caption decorationAtIndex:(NSInteger)start range:&decoration]&AVCaptionDecorationUnderline)!=0;
        CGColorRef color=[caption textColorAtIndex:(NSInteger)start range:&colorRange];
        NSUInteger end=MIN(length,MIN(MIN(NSMaxRange(weight),NSMaxRange(face)),MIN(NSMaxRange(decoration),NSMaxRange(colorRange))));
        if (end<=start)end=start+1;
        if (bold || italic || underline || color) {
            appendTextU16(styles,(uint16_t)(offset+start));
            appendTextU16(styles,(uint16_t)(offset+end));
            appendTextU16(styles,1);
            uint8_t fields[]={(uint8_t)((bold?1:0)|(italic?2:0)|(underline?4:0)),18,255,255,255,255};
            const CGFloat *components=color ? CGColorGetComponents(color) : NULL;
            size_t n=color ? CGColorGetNumberOfComponents(color) : 0;
            if (components && n==4)
                for (unsigned index=0;index<4;++index)fields[index+2]=textColorComponent(components[index]);
            else if (components && n==2) {
                fields[2]=fields[3]=fields[4]=textColorComponent(components[0]);
                fields[5]=textColorComponent(components[1]);
            }
            [styles appendBytes:fields length:sizeof(fields)];
            ++*count;
        }
        if (color)CGColorRelease(color);
        start=end;
    }
}
static NSData *captionSample(NSArray<AVCaption *> *captions) {
    NSMutableArray *lines=[NSMutableArray arrayWithCapacity:captions.count];
    for (AVCaption *caption in captions)[lines addObject:caption.text];
    NSString *joined=[lines componentsJoinedByString:@"\n"];
    NSData *text=[joined dataUsingEncoding:NSUTF8StringEncoding];
    if (!text || text.length>UINT16_MAX || joined.length>UINT16_MAX)return nil;
    NSMutableData *data=[NSMutableData dataWithCapacity:text.length+2];
    appendTextU16(data,(uint16_t)text.length);
    [data appendData:text];
    NSMutableData *styles=[NSMutableData data];
    uint16_t count=0;
    NSUInteger offset=0;
    for (AVCaption *caption in captions) {
        appendCaptionStyles(caption,offset,styles,&count);
        offset+=caption.text.length+1;
    }
    if (count) {
        appendTextU32(data,(uint32_t)styles.length+10);
        appendTextU32(data,'styl');
        appendTextU16(data,count);
        [data appendData:styles];
    }
    return data;
}

@implementation AVAssetWriterInputGroup
+ (instancetype)assetWriterInputGroupWithInputs:(NSArray<AVAssetWriterInput *> *)inputs
                                    defaultInput:(AVAssetWriterInput *)defaultInput {
    return [[[self alloc] initWithInputs:inputs defaultInput:defaultInput] autorelease];
}
- (instancetype)initWithInputs:(NSArray<AVAssetWriterInput *> *)inputs
                    defaultInput:(AVAssetWriterInput *)defaultInput {
    self = [super init];
    if (!self) return nil;
    if (!inputs.count || (defaultInput && [inputs indexOfObjectIdenticalTo:defaultInput] == NSNotFound)) {
        [self release];
        return nil;
    }
    for (id input in inputs) {
        if (![input isKindOfClass:AVAssetWriterInput.class]) {
            [self release];
            return nil;
        }
    }
    _inputs = [inputs copy];
    _defaultInput = [defaultInput retain];
    return self;
}
- (void)dealloc {
    [_inputs release];
    [_defaultInput release];
    [super dealloc];
}
@end

@implementation AVAssetWriterInputCaptionAdaptor
+ (instancetype)assetWriterInputCaptionAdaptorWithAssetWriterInput:(AVAssetWriterInput *)input {
    return [[[self alloc] initWithAssetWriterInput:input] autorelease];
}
- (instancetype)initWithAssetWriterInput:(AVAssetWriterInput *)input {
    if (!(self=[super init]))return nil;
    if (![input isKindOfClass:AVAssetWriterInput.class] || !textMediaType(input.mediaType) || !textSettings(input.outputSettings)) {
        [self release];
        return nil;
    }
    _assetWriterInput=[input retain];
    return self;
}
- (void)dealloc { [_assetWriterInput release];[super dealloc]; }
- (BOOL)appendCaption:(AVCaption *)caption {
    if (![caption isKindOfClass:AVCaption.class])return NO;
    return [_assetWriterInput.mineWriter mineAppendText:captionSample(@[caption]) timeRange:caption.timeRange input:_assetWriterInput];
}
- (BOOL)appendCaptionGroup:(AVCaptionGroup *)group {
    if (![group isKindOfClass:AVCaptionGroup.class])return NO;
    return [_assetWriterInput.mineWriter mineAppendText:captionSample(group.captions) timeRange:group.timeRange input:_assetWriterInput];
}
@end

@implementation AVAssetWriterInputPixelBufferAdaptor {
    AVAssetWriterInput *_assetWriterInput;
    NSDictionary *_sourcePixelBufferAttributes;
    CVPixelBufferPoolRef _pixelBufferPool;
}
@synthesize assetWriterInput=_assetWriterInput,sourcePixelBufferAttributes=_sourcePixelBufferAttributes;
+ (instancetype)assetWriterInputPixelBufferAdaptorWithAssetWriterInput:(AVAssetWriterInput *)input sourcePixelBufferAttributes:(NSDictionary *)attributes { return [[[self alloc]initWithAssetWriterInput:input sourcePixelBufferAttributes:attributes]autorelease]; }
- (instancetype)initWithAssetWriterInput:(AVAssetWriterInput *)input sourcePixelBufferAttributes:(NSDictionary *)attributes {
    if(!(self=[super init]))return nil;
    if(![input isKindOfClass:AVAssetWriterInput.class] || ![input.mediaType isEqual:AVMediaTypeVideo] || (attributes && ![attributes isKindOfClass:NSDictionary.class])){[self release];return nil;}
    _assetWriterInput=[input retain];_sourcePixelBufferAttributes=[attributes copy];return self;
}
- (CVPixelBufferPoolRef)pixelBufferPool {
    @synchronized(self) {
        if(![_assetWriterInput.mineWriter mineReady])return NULL;
        if(!_pixelBufferPool) {
            NSMutableDictionary *attributes=_sourcePixelBufferAttributes?[[_sourcePixelBufferAttributes mutableCopy]autorelease]:[NSMutableDictionary dictionary];
            if(!attributes[(id)kCVPixelBufferWidthKey])attributes[(id)kCVPixelBufferWidthKey]=_assetWriterInput.outputSettings[AVVideoWidthKey];
            if(!attributes[(id)kCVPixelBufferHeightKey])attributes[(id)kCVPixelBufferHeightKey]=_assetWriterInput.outputSettings[AVVideoHeightKey];
            if(!attributes[(id)kCVPixelBufferPixelFormatTypeKey])attributes[(id)kCVPixelBufferPixelFormatTypeKey]=@(kCVPixelFormatType_32BGRA);
            if(CVPixelBufferPoolCreate(NULL,NULL,(CFDictionaryRef)attributes,&_pixelBufferPool))return NULL;
        }
        return _pixelBufferPool;
    }
}
- (BOOL)appendPixelBuffer:(CVPixelBufferRef)buffer withPresentationTime:(CMTime)time {
    return [_assetWriterInput.mineWriter mineAppendImage:buffer pts:time duration:[_assetWriterInput mineFrameDuration] input:_assetWriterInput];
}
- (void)dealloc { CVPixelBufferPoolRelease(_pixelBufferPool);[_assetWriterInput release];[_sourcePixelBufferAttributes release];[super dealloc]; }
@end
