/* SPDX-License-Identifier: MIT */
#import <CoreMedia/CoreMedia.h>
#include <dispatch/dispatch.h>
#import <Foundation/NSObjCRuntime.h>
#import <Foundation/NSDictionary.h>
#import <Foundation/NSNumber.h>
#import <Foundation/NSData.h>
#import <Foundation/NSArray.h>
#import <Foundation/NSSet.h>
#import <Foundation/NSOrderedSet.h>
#import <Foundation/NSNotification.h>
#include <stdlib.h>
#include <string.h>
#include <math.h>

_Static_assert(sizeof(CMTime)==24,"LP64 CMTime layout");
CFStringRef const kCMFormatDescriptionExtension_ContainsAlphaChannel=CFSTR("ContainsAlphaChannel");
CFStringRef const kCMFormatDescriptionExtension_FormatName=CFSTR("FormatName");
CFStringRef const kCMMetadataBaseDataType_Float32=CFSTR("com.apple.metadata.datatype.float32");
CFStringRef const kCMMetadataBaseDataType_Float64=CFSTR("com.apple.metadata.datatype.float64");
CFStringRef const kCMMetadataBaseDataType_RawData=CFSTR("com.apple.metadata.datatype.raw-data");
CFStringRef const kCMMetadataBaseDataType_UTF8=CFSTR("com.apple.metadata.datatype.UTF-8");
CFStringRef const kCMFormatDescriptionConformsToMPEG2VideoProfile=CFSTR("ConformsToMPEG2VideoProfile");
CFStringRef const kCMSampleAttachmentKey_HasRedundantCoding=CFSTR("HasRedundantCoding");
CFStringRef const kCMSampleAttachmentKey_PartialSync=CFSTR("PartialSync");
CFStringRef const kCMMetadataBaseDataType_SInt8=CFSTR("com.apple.metadata.datatype.int8");
CFStringRef const kCMMetadataBaseDataType_SInt16=CFSTR("com.apple.metadata.datatype.int16");
CFStringRef const kCMMetadataBaseDataType_SInt32=CFSTR("com.apple.metadata.datatype.int32");
CFStringRef const kCMMetadataBaseDataType_SInt64=CFSTR("com.apple.metadata.datatype.int64");
CFStringRef const kCMMetadataBaseDataType_UInt8=CFSTR("com.apple.metadata.datatype.uint8");
CFStringRef const kCMMetadataBaseDataType_UInt16=CFSTR("com.apple.metadata.datatype.uint16");
CFStringRef const kCMMetadataBaseDataType_UInt32=CFSTR("com.apple.metadata.datatype.uint32");
CFStringRef const kCMMetadataBaseDataType_UInt64=CFSTR("com.apple.metadata.datatype.uint64");
CFStringRef const kCMMetadataBaseDataType_JPEG=CFSTR("com.apple.metadata.datatype.JPEG");
CFStringRef const kCMMetadataBaseDataType_JSON=CFSTR("com.apple.metadata.datatype.JSON");
CFStringRef const kCMMetadataFormatDescriptionMetadataSpecificationKey_Identifier=CFSTR("MetadataIdentifier");
CFStringRef const kCMMetadataFormatDescriptionMetadataSpecificationKey_DataType=CFSTR("MetadataDataType");
CFStringRef const kCMMetadataFormatDescriptionMetadataSpecificationKey_ExtendedLanguageTag=CFSTR("MetadataExtendedLanguageTag");
CFStringRef const kCMMetadataKeySpace_QuickTimeUserData=CFSTR("udta");
CFStringRef const kCMMetadataKeySpace_ISOUserData=CFSTR("uiso");
CFStringRef const kCMMetadataKeySpace_QuickTimeMetadata=CFSTR("mdta");
CFStringRef const kCMMetadataKeySpace_iTunes=CFSTR("itsk");
CFStringRef const kCMMetadataKeySpace_ID3=CFSTR("org.id3");
CFStringRef const kCMFormatDescriptionExtension_CleanAperture=CFSTR("CVCleanAperture");
CFStringRef const kCMFormatDescriptionExtension_FieldCount=CFSTR("FieldCount");
CFStringRef const kCMFormatDescriptionExtension_FieldDetail=CFSTR("FieldDetail");
CFStringRef const kCMFormatDescriptionExtension_PixelAspectRatio=CFSTR("CVPixelAspectRatio");
CFStringRef const kCMFormatDescriptionExtension_ColorPrimaries=CFSTR("CVImageBufferColorPrimaries");
CFStringRef const kCMFormatDescriptionExtension_TransferFunction=CFSTR("CVImageBufferTransferFunction");
CFStringRef const kCMFormatDescriptionExtension_GammaLevel=CFSTR("CVImageBufferGammaLevel");
CFStringRef const kCMFormatDescriptionExtension_YCbCrMatrix=CFSTR("CVImageBufferYCbCrMatrix");
CFStringRef const kCMFormatDescriptionExtension_ICCProfile=CFSTR("CVImageBufferICCProfile");
CFStringRef const kCMFormatDescriptionExtension_ChromaLocationTopField=CFSTR("CVImageBufferChromaLocationTopField");
CFStringRef const kCMFormatDescriptionExtension_ChromaLocationBottomField=CFSTR("CVImageBufferChromaLocationBottomField");
CFStringRef const kCMFormatDescriptionExtension_MasteringDisplayColorVolume=CFSTR("MasteringDisplayColorVolume");
CFStringRef const kCMFormatDescriptionExtension_ContentLightLevelInfo=CFSTR("ContentLightLevelInfo");
CFStringRef const kCMFormatDescriptionExtension_BytesPerRow=CFSTR("BytesPerRow");
CFStringRef const kCMFormatDescriptionExtension_SampleDescriptionExtensionAtoms=(CFStringRef)@"SampleDescriptionExtensionAtoms";
CFStringRef const kCMFormatDescriptionColorPrimaries_DCI_P3=(CFStringRef)@"DCI_P3";
CFStringRef const kCMFormatDescriptionColorPrimaries_ITU_R_2020=(CFStringRef)@"ITU_R_2020";
CFStringRef const kCMFormatDescriptionColorPrimaries_P3_D65=(CFStringRef)@"P3_D65";
CFStringRef const kCMFormatDescriptionExtension_Depth=(CFStringRef)@"Depth";
CFStringRef const kCMFormatDescriptionExtension_FullRangeVideo=(CFStringRef)@"FullRangeVideo";
CFStringRef const kCMFormatDescriptionExtension_VerbatimSampleDescription=(CFStringRef)@"VerbatimSampleDescription";
CFStringRef const kCMFormatDescriptionExtension_VerbatimISOSampleEntry=CFSTR("VerbatimISOSampleEntry");
CFStringRef const kCMFormatDescriptionExtension_AlphaChannelMode=CFSTR("AlphaChannelMode");
CFStringRef const kCMFormatDescriptionExtension_AmbientViewingEnvironment=CFSTR("AmbientViewingEnvironment");
CFStringRef const kCMFormatDescriptionExtension_BitsPerComponent=CFSTR("BitsPerComponent");
CFStringRef const kCMFormatDescriptionExtension_HasLeftStereoEyeView=CFSTR("HasLeftStereoEyeView");
CFStringRef const kCMFormatDescriptionExtension_HasRightStereoEyeView=CFSTR("HasRightStereoEyeView");
CFStringRef const kCMFormatDescriptionExtension_HeroEye=CFSTR("HeroEye");
CFStringRef const kCMFormatDescriptionExtension_HorizontalDisparityAdjustment=CFSTR("HorizontalDisparityAdjustment");
CFStringRef const kCMFormatDescriptionExtension_HorizontalFieldOfView=CFSTR("HorizontalFieldOfView");
CFStringRef const kCMFormatDescriptionExtension_SpatialQuality=CFSTR("SpatialQuality");
CFStringRef const kCMFormatDescriptionExtension_StereoCameraBaseline=CFSTR("StereoCameraBaseline");
CFStringRef const kCMFormatDescriptionExtension_TemporalQuality=CFSTR("TemporalQuality");
CFStringRef const kCMFormatDescriptionExtension_Vendor=CFSTR("Vendor");
CFStringRef const kCMFormatDescriptionAlphaChannelMode_PremultipliedAlpha=CFSTR("PremultipliedAlpha");
CFStringRef const kCMFormatDescriptionAlphaChannelMode_StraightAlpha=CFSTR("StraightAlpha");
CFStringRef const kCMFormatDescriptionHeroEye_Left=CFSTR("Left");
CFStringRef const kCMFormatDescriptionHeroEye_Right=CFSTR("Right");
CFStringRef const kCMFormatDescriptionVendor_Apple=CFSTR("appl");
CFStringRef const kCMFormatDescriptionKey_CleanApertureWidthRational=CFSTR("WidthAsRational");
CFStringRef const kCMFormatDescriptionKey_CleanApertureHeightRational=CFSTR("HeightAsRational");
CFStringRef const kCMFormatDescriptionKey_CleanApertureHorizontalOffsetRational=CFSTR("HorizontalOffsetAsRational");
CFStringRef const kCMFormatDescriptionKey_CleanApertureVerticalOffsetRational=CFSTR("VerticalOffsetAsRational");
CFStringRef const kCMFormatDescriptionTransferFunction_ITU_R_2020=(CFStringRef)@"ITU_R_2020";
CFStringRef const kCMFormatDescriptionTransferFunction_ITU_R_2100_HLG=(CFStringRef)@"ITU_R_2100_HLG";
CFStringRef const kCMFormatDescriptionTransferFunction_Linear=(CFStringRef)@"Linear";
CFStringRef const kCMFormatDescriptionTransferFunction_SMPTE_ST_2084_PQ=(CFStringRef)@"SMPTE_ST_2084_PQ";
CFStringRef const kCMFormatDescriptionTransferFunction_SMPTE_ST_428_1=(CFStringRef)@"SMPTE_ST_428_1";
CFStringRef const kCMFormatDescriptionTransferFunction_sRGB=(CFStringRef)@"sRGB";
CFStringRef const kCMFormatDescriptionYCbCrMatrix_ITU_R_2020=(CFStringRef)@"ITU_R_2020";
CFStringRef const kCMSampleAttachmentKey_DependsOnOthers=(CFStringRef)@"DependsOnOthers";
CFStringRef const kCMSampleAttachmentKey_IsDependedOnByOthers=(CFStringRef)@"IsDependedOnByOthers";
CFStringRef const kCMSampleAttachmentKey_NotSync=(CFStringRef)@"NotSync";
CFStringRef const kCMSampleBufferAttachmentKey_SampleReferenceURL=(CFStringRef)@"SampleReferenceURL";
CFStringRef const kCMSampleBufferAttachmentKey_SampleReferenceByteOffset=(CFStringRef)@"SampleReferenceByteOffset";
CFStringRef const kCMSampleBufferAttachmentKey_DroppedFrameReason=CFSTR("DroppedFrameReason");
CFStringRef const kCMSampleBufferDroppedFrameReason_FrameWasLate=CFSTR("FrameWasLate");
CFStringRef const kCMSampleBufferDroppedFrameReason_OutOfBuffers=CFSTR("OutOfBuffers");
CFStringRef const kCMSampleBufferDroppedFrameReason_Discontinuity=CFSTR("Discontinuity");
CFStringRef const kCMSampleAttachmentKey_EarlierDisplayTimesAllowed=(CFStringRef)@"EarlierDisplayTimesAllowed";
CFStringRef const kCMSampleAttachmentKey_DisplayImmediately=CFSTR("DisplayImmediately");
CFStringRef const kCMSampleAttachmentKey_HEVCTemporalLevelInfo=CFSTR("HEVCTemporalLevelInfo");
CFStringRef const kCMHEVCTemporalLevelInfoKey_LevelIndex=CFSTR("LevelIndex");
CFStringRef const kCMHEVCTemporalLevelInfoKey_ProfileIndex=CFSTR("ProfileIndex");
CFStringRef const kCMHEVCTemporalLevelInfoKey_TemporalLevel=CFSTR("TemporalLevel");
CFStringRef const kCMHEVCTemporalLevelInfoKey_TierFlag=CFSTR("TierFlag");
CFStringRef const kCMSampleAttachmentKey_HEVCSyncSampleNALUnitType=CFSTR("HEVCSyncSampleNALUnitType");
CFStringRef const kCMSampleAttachmentKey_PostDecodeProcessingMetadata=CFSTR("PostDecodeProcessingMetadata");
CFStringRef const kCMSampleBufferAttachmentKey_ForceKeyFrame=CFSTR("ForceKeyFrame");
CFStringRef const kCMSampleBufferAttachmentKey_ResetDecoderBeforeDecoding=CFSTR("ResetDecoderBeforeDecoding");
CFStringRef const kCMSampleBufferAttachmentKey_TrimDurationAtStart=CFSTR("TrimDurationAtStart");
const CMSampleTimingInfo kCMTimingInfoInvalid={0};
CFStringRef const kCMSampleBufferNotification_DataBecameReady=CFSTR("CMSampleBufferDataBecameReady");
CFStringRef const kCMSampleBufferNotification_DataFailed=CFSTR("CMSampleBufferDataFailed");
static int allocator_supported(CFAllocatorRef allocator) { return !allocator || allocator==kCFAllocatorSystemDefault || allocator==kCFAllocatorMalloc || allocator==kCFAllocatorMallocZone; }
/* Decoder configuration bytes are borrowed by the public parameter-set getters.
 * Snapshot the nested atom dictionary and its data, not just the outer map. */
static CFDictionaryRef copy_format_extensions(CFDictionaryRef source) {
    if(!source)return NULL;
    NSMutableDictionary *copy=[(NSDictionary *)source mutableCopy];
    NSMutableDictionary *atoms=nil;
    @try {
        id original=[copy objectForKey:(id)kCMFormatDescriptionExtension_SampleDescriptionExtensionAtoms];
        if([original isKindOfClass:[NSDictionary class]]) {
            atoms=[original mutableCopy];
            for(NSString *key in @[@"avcC",@"hvcC"]) {
                id data=[atoms objectForKey:key];
                if([data isKindOfClass:[NSData class]]) {
                    NSData *bytes=[[NSData alloc] initWithBytes:[data bytes] length:[data length]];
                    @try { [atoms setObject:bytes forKey:key]; }
                    @finally { [bytes release]; }
                }
            }
            NSDictionary *snapshot=[atoms copy];
            @try { [copy setObject:snapshot forKey:(id)kCMFormatDescriptionExtension_SampleDescriptionExtensionAtoms]; }
            @finally { [snapshot release]; }
        }
        return (CFDictionaryRef)[copy copy];
    } @finally { [atoms release];[copy release]; }
}
@interface MineCMFormat : NSObject {
@public CMVideoCodecType codec;CMVideoDimensions dimensions;CFDictionaryRef extensions;
    uint32_t mediaType;AudioFormatListItem audio;NSData *audioLayout,*magicCookie;
    NSArray *metadataIdentifiers;
}
- (BOOL)matchesMediaFields:(MineCMFormat *)other;
@end
static BOOL equalValues(id lhs,id rhs) { return lhs==rhs || (lhs && [lhs isEqual:rhs]); }
@implementation MineCMFormat
- (BOOL)matchesMediaFields:(MineCMFormat *)other {
    const AudioStreamBasicDescription *lhs=&audio.mASBD,*rhs=&other->audio.mASBD;
    return mediaType==other->mediaType && codec==other->codec &&
           dimensions.width==other->dimensions.width && dimensions.height==other->dimensions.height &&
           lhs->mSampleRate==rhs->mSampleRate && lhs->mFormatID==rhs->mFormatID && lhs->mFormatFlags==rhs->mFormatFlags &&
           lhs->mBytesPerPacket==rhs->mBytesPerPacket && lhs->mFramesPerPacket==rhs->mFramesPerPacket &&
           lhs->mBytesPerFrame==rhs->mBytesPerFrame && lhs->mChannelsPerFrame==rhs->mChannelsPerFrame &&
           lhs->mBitsPerChannel==rhs->mBitsPerChannel && equalValues(audioLayout,other->audioLayout) &&
           equalValues(magicCookie,other->magicCookie) && equalValues((id)extensions,(id)other->extensions);
}
- (BOOL)isEqual:(id)other {
    return self==other || ([other class]==[self class] && [self matchesMediaFields:other]);
}
- (NSUInteger)hash { return ((NSUInteger)mediaType<<32)|codec; }
- (void)dealloc { CFRelease(extensions);[audioLayout release];[magicCookie release];[metadataIdentifiers release];[super dealloc]; }
@end
/* Generic and timecode descriptions retain immutable copies of all property-list
 * extension values. The specialised audio/video fields stay in their creators. */
static id immutableExtension(id value) {
    if ([value isKindOfClass:[NSDictionary class]]) {
        NSMutableDictionary *result = [NSMutableDictionary dictionary];
        for (id key in value) {
            id child = immutableExtension([value objectForKey:key]);
            if (!child) return nil;
            [result setObject:child forKey:key];
        }
        return [[result copy] autorelease];
    }
    if ([value isKindOfClass:[NSArray class]]) {
        NSMutableArray *result = [NSMutableArray arrayWithCapacity:[value count]];
        for (id element in value) {
            id child = immutableExtension(element);
            if (!child) return nil;
            [result addObject:child];
        }
        return [[result copy] autorelease];
    }
    if ([value conformsToProtocol:@protocol(NSCopying)]) return [[value copy] autorelease];
    return nil;
}
static NSArray *metadataIdentifiersForExtensions(CFDictionaryRef extensions) {
    NSArray *keys=[(id)extensions objectForKey:(id)kCMFormatDescriptionExtensionKey_MetadataKeyTable];
    if (![keys isKindOfClass:NSArray.class])return nil;
    NSMutableOrderedSet *identifiers=[NSMutableOrderedSet orderedSet];
    for (NSDictionary *key in keys) {
        if (![key isKindOfClass:NSDictionary.class])continue;
        NSNumber *space=key[(id)kCMMetadataFormatDescriptionKey_Namespace];
        if (![space isKindOfClass:NSNumber.class])continue;
        uint32_t code=space.unsignedIntValue;
        char bytes[]={(char)(code>>24),(char)(code>>16),(char)(code>>8),(char)code};
        size_t length=sizeof(bytes);
        while (length && (bytes[length-1]==' ' || !bytes[length-1]))--length;
        NSString *keySpace=[[[NSString alloc] initWithBytes:bytes length:length encoding:NSASCIIStringEncoding] autorelease];
        if ([keySpace isEqual:@"id3"])keySpace=(id)kCMMetadataKeySpace_ID3;
        CFStringRef identifier=NULL;
        if (!CMMetadataCreateIdentifierForKeyAndKeySpace(NULL,key[(id)kCMMetadataFormatDescriptionKey_Value],(CFStringRef)keySpace,&identifier)) {
            [identifiers addObject:(id)identifier];
            CFRelease(identifier);
        }
    }
    return identifiers.array;
}
static OSStatus finishFormat(MineCMFormat *format, uint32_t media, uint32_t codec,
                             CFDictionaryRef extensions, CMFormatDescriptionRef *out) {
    if (!format) return kCMFormatDescriptionError_AllocationFailed;
    if (extensions) {
        if (![(id)extensions isKindOfClass:[NSDictionary class]]) { [format release]; return kCMFormatDescriptionError_InvalidParameter; }
        format->extensions = (CFDictionaryRef)[immutableExtension((id)extensions) retain];
        if (!format->extensions) { [format release]; return kCMFormatDescriptionError_InvalidParameter; }
    }
    format->mediaType = media; format->codec = codec;
    if (media=='meta' && !format->metadataIdentifiers)
        format->metadataIdentifiers=[metadataIdentifiersForExtensions(format->extensions) copy];
    *out = (CMFormatDescriptionRef)format;
    return 0;
}
OSStatus CMFormatDescriptionCreate(CFAllocatorRef allocator, uint32_t media, uint32_t codec,
                                   CFDictionaryRef extensions, CMFormatDescriptionRef *out) {
    if (!out) return kCMFormatDescriptionError_InvalidParameter;
    *out = NULL;
    if (!allocator_supported(allocator)) return kCMFormatDescriptionError_InvalidParameter;
    return finishFormat([MineCMFormat new], media, codec, extensions, out);
}
OSStatus CMMuxedFormatDescriptionCreate(CFAllocatorRef allocator,CMMuxedStreamType type,
        CFDictionaryRef extensions,CMMuxedFormatDescriptionRef *out) {
    return CMFormatDescriptionCreate(allocator,'muxx',type,extensions,out);
}

static BOOL validKeySpace(id space) {
    if (![space isKindOfClass:NSString.class])return NO;
    if ([space isEqual:(id)kCMMetadataKeySpace_ID3])return YES;
    if (![space length] || [space length]>4)return NO;
    for (NSUInteger index=0;index<[space length];++index) {
        unichar code=[space characterAtIndex:index];
        if (code<0x21 || code>0x7e || code=='/' || code=='%')return NO;
    }
    return YES;
}

OSStatus CMMetadataCreateIdentifierForKeyAndKeySpace(CFAllocatorRef allocator,CFTypeRef key,
        CFStringRef keySpace,CFStringRef *out) {
    if (!out)return kCMFormatDescriptionError_InvalidParameter;
    *out=NULL;
    NSString *space=(id)keySpace;
    if (!allocator_supported(allocator) || !validKeySpace(space))return kCMFormatDescriptionError_InvalidParameter;
    BOOL fixed=[space isEqual:(id)kCMMetadataKeySpace_QuickTimeUserData] || [space isEqual:(id)kCMMetadataKeySpace_ISOUserData] ||
               [space isEqual:(id)kCMMetadataKeySpace_iTunes] || [space isEqual:(id)kCMMetadataKeySpace_ID3];
    NSData *data=nil;
    if ([(id)key isKindOfClass:NSString.class]) {
        data=[(NSString *)key dataUsingEncoding:fixed ? NSISOLatin1StringEncoding : NSUTF8StringEncoding];
    } else if ([(id)key isKindOfClass:NSData.class]) {
        data=(NSData *)key;
    } else if (fixed && [(id)key isKindOfClass:NSNumber.class]) {
        long long value=[(NSNumber *)key longLongValue];
        if (value<INT32_MIN || value>UINT32_MAX)return kCMFormatDescriptionError_InvalidParameter;
        uint32_t code=(uint32_t)value;
        uint8_t bytes[]={code>>24,code>>16,code>>8,code};
        data=[NSData dataWithBytes:bytes length:sizeof(bytes)];
    }
    if (!data.length || (fixed && data.length!=4))return kCMFormatDescriptionError_InvalidParameter;
    NSMutableString *identifier=[NSMutableString stringWithFormat:@"%@/",space];
    const uint8_t *bytes=data.bytes;
    for (NSUInteger index=0;index<data.length;++index) {
        unsigned byte=bytes[index];
        if ((byte>='0' && byte<='9') || (byte>='A' && byte<='Z') || (byte>='a' && byte<='z') || byte=='.' || byte=='_' || byte=='-')
            [identifier appendFormat:@"%c",byte];
        else [identifier appendFormat:@"%%%02X",byte];
    }
    *out=(CFStringRef)[identifier copy];
    return 0;
}

@interface MineCMMetadataFormat : MineCMFormat {
@public NSArray *specifications;
}
@end
@implementation MineCMMetadataFormat
- (BOOL)matchesMediaFields:(MineCMFormat *)other {
    return [super matchesMediaFields:other] && [specifications isEqual:((MineCMMetadataFormat *)other)->specifications];
}
- (void)dealloc {
    [specifications release];
    [super dealloc];
}
@end

OSStatus CMMetadataFormatDescriptionCreateWithMetadataSpecifications(CFAllocatorRef allocator,
        CMMetadataFormatType type,CFArrayRef specifications,CMMetadataFormatDescriptionRef *out) {
    if (!out)return kCMFormatDescriptionError_InvalidParameter;
    *out=NULL;
    if (!allocator_supported(allocator) || type!=kCMMetadataFormatType_Boxed || ![(id)specifications isKindOfClass:NSArray.class])
        return kCMFormatDescriptionError_InvalidParameter;
    NSMutableArray *identifiers=[NSMutableArray array];
    NSMutableArray *keys=[NSMutableArray array];
    NSMutableSet *seen=[NSMutableSet set];
    for (NSDictionary *specification in (NSArray *)specifications) {
        if (![specification isKindOfClass:NSDictionary.class])return kCMFormatDescriptionError_InvalidParameter;
        NSString *identifier=[specification objectForKey:(id)kCMMetadataFormatDescriptionMetadataSpecificationKey_Identifier];
        NSString *dataType=[specification objectForKey:(id)kCMMetadataFormatDescriptionMetadataSpecificationKey_DataType];
        NSString *language=[specification objectForKey:(id)kCMMetadataFormatDescriptionMetadataSpecificationKey_ExtendedLanguageTag];
        if (![identifier isKindOfClass:NSString.class] || ![dataType isKindOfClass:NSString.class] || !dataType.length ||
            (language && ![language isKindOfClass:NSString.class]))return kCMFormatDescriptionError_InvalidParameter;
        NSRange slash=[identifier rangeOfString:@"/"];
        if (slash.location==NSNotFound || slash.location+1>=identifier.length ||
            !validKeySpace([identifier substringToIndex:slash.location]))return kCMFormatDescriptionError_InvalidParameter;
        if (![seen containsObject:identifier]) {
            NSString *snapshot=[identifier copy];
            [identifiers addObject:snapshot];
            [seen addObject:snapshot];
            [snapshot release];
        }
        NSMutableDictionary *key=[NSMutableDictionary dictionaryWithDictionary:specification];
        key[(id)kCMMetadataFormatDescriptionKey_LocalID]=@(keys.count+1);
        [keys addObject:key];
    }
    NSArray *snapshot=immutableExtension((id)specifications);
    if (!snapshot)return kCMFormatDescriptionError_InvalidParameter;
    MineCMMetadataFormat *format=[MineCMMetadataFormat new];
    if (!format)return kCMFormatDescriptionError_AllocationFailed;
    format->metadataIdentifiers=[identifiers copy];
    format->specifications=[snapshot retain];
    return finishFormat(format,'meta',type,(CFDictionaryRef)@{(id)kCMFormatDescriptionExtensionKey_MetadataKeyTable:keys},out);
}

CFArrayRef CMMetadataFormatDescriptionGetIdentifiers(CMMetadataFormatDescriptionRef value) {
    if (![(id)value isKindOfClass:MineCMFormat.class] || ((MineCMFormat *)value)->mediaType!='meta')return NULL;
    return (CFArrayRef)((MineCMFormat *)value)->metadataIdentifiers;
}
@interface MineCMTimeCodeFormat : MineCMFormat {
@public CMTime frameDuration; uint32_t frameQuanta, timeCodeFlags;
}
@end
@implementation MineCMTimeCodeFormat
- (BOOL)matchesMediaFields:(MineCMFormat *)other {
    MineCMTimeCodeFormat *timeCode=(MineCMTimeCodeFormat *)other;
    return [super matchesMediaFields:other] && !CMTimeCompare(frameDuration,timeCode->frameDuration) &&
           frameQuanta==timeCode->frameQuanta && timeCodeFlags==timeCode->timeCodeFlags;
}
@end
OSStatus CMTimeCodeFormatDescriptionCreate(CFAllocatorRef allocator, CMTimeCodeFormatType type, CMTime duration,
                                          uint32_t quanta, uint32_t flags, CFDictionaryRef extensions,
                                          CMTimeCodeFormatDescriptionRef *out) {
    if (!out) return kCMFormatDescriptionError_InvalidParameter;
    *out = NULL;
    if (!allocator_supported(allocator) || (!CMTIME_IS_VALID(duration) || (duration.flags & kCMTimeFlags_ImpliedValueFlagsMask)) || duration.epoch || duration.value <= 0 ||
        duration.timescale <= 0 || !quanta || (flags & ~7u) ||
        (type != 'tmcd' && type != 'tc64' && type != 'cn32' && type != 'cn64'))
        return kCMFormatDescriptionError_InvalidParameter;
    MineCMTimeCodeFormat *format = [MineCMTimeCodeFormat new];
    if (!format) return kCMFormatDescriptionError_AllocationFailed;
    format->frameDuration = duration; format->frameQuanta = quanta; format->timeCodeFlags = flags;
    return finishFormat(format, 'tmcd', type, extensions, out);
}
static MineCMTimeCodeFormat *timeCode(CMTimeCodeFormatDescriptionRef format) {
    return [(id)format isKindOfClass:[MineCMTimeCodeFormat class]] ? (MineCMTimeCodeFormat *)format : nil;
}
CMTime CMTimeCodeFormatDescriptionGetFrameDuration(CMTimeCodeFormatDescriptionRef format) {
    MineCMTimeCodeFormat *value = timeCode(format);
    return value ? value->frameDuration : kCMTimeInvalid;
}
uint32_t CMTimeCodeFormatDescriptionGetFrameQuanta(CMTimeCodeFormatDescriptionRef format) {
    MineCMTimeCodeFormat *value = timeCode(format);
    return value ? value->frameQuanta : 0;
}
uint32_t CMTimeCodeFormatDescriptionGetTimeCodeFlags(CMTimeCodeFormatDescriptionRef format) {
    MineCMTimeCodeFormat *value = timeCode(format);
    return value ? value->timeCodeFlags : 0;
}

OSStatus CMVideoFormatDescriptionCreate(CFAllocatorRef allocator,CMVideoCodecType codec,int32_t width,int32_t height,CFDictionaryRef extensions,CMVideoFormatDescriptionRef *out) {
    if(!out)return -50;*out=NULL;
    if(!allocator_supported(allocator) || width<=0 || height<=0)return -50;
    MineCMFormat *format=[MineCMFormat new];if(!format)return -108;
    format->codec=codec;format->dimensions=(CMVideoDimensions){width,height};format->mediaType='vide';
    @try { format->extensions=copy_format_extensions(extensions); }
    @catch(id exception) { [format release];@throw; }
    *out=(CMVideoFormatDescriptionRef)format;return 0;
}
CMVideoCodecType CMFormatDescriptionGetMediaSubType(CMFormatDescriptionRef format) { return format?((MineCMFormat *)format)->codec:0; }
CMVideoDimensions CMVideoFormatDescriptionGetDimensions(CMVideoFormatDescriptionRef format) { return format?((MineCMFormat *)format)->dimensions:(CMVideoDimensions){0}; }
CFDictionaryRef CMFormatDescriptionGetExtensions(CMFormatDescriptionRef format) { return format?((MineCMFormat *)format)->extensions:NULL; }
const CFStringRef kCMFormatDescriptionExtension_LogTransferFunction = CFSTR("LogTransferFunction");
CFTypeRef CMFormatDescriptionGetExtension(CMFormatDescriptionRef format, CFStringRef name) {
    CFDictionaryRef extensions=CMFormatDescriptionGetExtensions(format);
    return extensions && name ? CFDictionaryGetValue(extensions,name) : NULL;
}
uint32_t CMFormatDescriptionGetMediaType(CMFormatDescriptionRef format) { return format?((MineCMFormat *)format)->mediaType:0; }
Boolean CMFormatDescriptionEqual(CMFormatDescriptionRef first,CMFormatDescriptionRef second) {
    return equalValues((id)first,(id)second);
}
OSStatus CMAudioFormatDescriptionCreate(CFAllocatorRef allocator,const AudioStreamBasicDescription *audio,size_t layoutSize,const AudioChannelLayout *layout,
    size_t cookieSize,const void *cookie,CFDictionaryRef extensions,CMAudioFormatDescriptionRef *out) {
    if(!out)return -50;*out=NULL;
    if(!allocator_supported(allocator) || !audio || !isfinite(audio->mSampleRate) || audio->mSampleRate<=0 || !audio->mChannelsPerFrame || audio->mChannelsPerFrame>32 ||
       (layoutSize && (!layout || layoutSize<offsetof(AudioChannelLayout,mChannelDescriptions))) || (cookieSize && !cookie))return -50;
    if(layoutSize && layout->mNumberChannelDescriptions>(layoutSize - offsetof(AudioChannelLayout,mChannelDescriptions))/sizeof(AudioChannelDescription))return -50;
    MineCMFormat *format=[MineCMFormat new];if(!format)return -108;
    format->codec=audio->mFormatID;format->audio.mASBD=*audio;format->mediaType='soun';
    if(layoutSize)format->audio.mChannelLayoutTag=layout->mChannelLayoutTag;
    else if(audio->mChannelsPerFrame==1)format->audio.mChannelLayoutTag=kAudioChannelLayoutTag_Mono;
    else if(audio->mChannelsPerFrame==2)format->audio.mChannelLayoutTag=kAudioChannelLayoutTag_Stereo;
    else format->audio.mChannelLayoutTag=kAudioChannelLayoutTag_Unknown|audio->mChannelsPerFrame;
    @try {
        format->extensions=copy_format_extensions(extensions);
        if(layoutSize)format->audioLayout=[[NSData alloc]initWithBytes:layout length:layoutSize];
        if(cookieSize)format->magicCookie=[[NSData alloc]initWithBytes:cookie length:cookieSize];
    } @catch(id exception){[format release];@throw;}
    *out=(CMAudioFormatDescriptionRef)format;return 0;
}
const AudioStreamBasicDescription *CMAudioFormatDescriptionGetStreamBasicDescription(CMAudioFormatDescriptionRef ref) {
    const AudioFormatListItem *item=CMAudioFormatDescriptionGetFormatList(ref,NULL);
    return item?&item->mASBD:NULL;
}
const AudioFormatListItem *CMAudioFormatDescriptionGetFormatList(CMAudioFormatDescriptionRef ref,size_t *size) {
    if(size)*size=0;
    MineCMFormat *format=(id)ref;
    if(![format isKindOfClass:MineCMFormat.class] || format->mediaType!='soun' || !format->audio.mASBD.mChannelsPerFrame)return NULL;
    if(size)*size=sizeof(format->audio);
    return &format->audio;
}
const AudioFormatListItem *CMAudioFormatDescriptionGetMostCompatibleFormat(CMAudioFormatDescriptionRef ref) {
    return CMAudioFormatDescriptionGetFormatList(ref,NULL);
}
const AudioFormatListItem *CMAudioFormatDescriptionGetRichestDecodableFormat(CMAudioFormatDescriptionRef ref) {
    return CMAudioFormatDescriptionGetFormatList(ref,NULL);
}
const AudioChannelLayout *CMAudioFormatDescriptionGetChannelLayout(CMAudioFormatDescriptionRef ref,size_t *size) {
    if(size)*size=0;MineCMFormat *format=(id)ref;if(!CMAudioFormatDescriptionGetStreamBasicDescription(ref))return NULL;
    if(size)*size=format->audioLayout.length;return format->audioLayout.bytes;
}
const void *CMAudioFormatDescriptionGetMagicCookie(CMAudioFormatDescriptionRef ref,size_t *size) {
    if(size)*size=0;MineCMFormat *format=(id)ref;if(!CMAudioFormatDescriptionGetStreamBasicDescription(ref))return NULL;
    if(size)*size=format->magicCookie.length;return format->magicCookie.bytes;
}

/* ISO/IEC 14496-15 AVCDecoderConfigurationRecord and HEVCDecoderConfigurationRecord.
 * Traversal validates the entire record before publishing any borrowed pointer. */
typedef struct {
    const uint8_t *bytes,*selected;size_t length,offset,index,count,selectedSize;
} MineCMParameterCursor;
static int parameter_byte(MineCMParameterCursor *c,uint8_t *out) {
    if(c->offset>=c->length)return 0;
    *out=c->bytes[c->offset++];return 1;
}
static int parameter_nal(MineCMParameterCursor *c,unsigned type,int hevc,int include) {
    if(c->length-c->offset<2)return 0;
    size_t n=((size_t)c->bytes[c->offset]<<8)|c->bytes[c->offset+1];c->offset+=2;
    if(n<(hevc?2u:1u)||n>c->length-c->offset)return 0;
    const uint8_t *p=c->bytes+c->offset;
    if((p[0]&0x80)||(hevc?((p[0]>>1)&63)!=(type&63)||!(p[1]&7):(p[0]&31)!=type))return 0;
    if(include) {
        if(c->count==c->index){c->selected=p;c->selectedSize=n;}
        ++c->count;
    }
    c->offset+=n;return 1;
}
static OSStatus get_parameter_set(CMFormatDescriptionRef value,int hevc,size_t index,
        const uint8_t **pointer,size_t *size,size_t *count,int *headerLength) {
    if(pointer)*pointer=NULL;if(size)*size=0;if(count)*count=0;if(headerLength)*headerLength=0;
    if(!value||![(id)value isKindOfClass:[MineCMFormat class]])return kCMFormatDescriptionError_InvalidParameter;
    MineCMFormat *format=(MineCMFormat *)value;
    if(format->codec!=(hevc?kCMVideoCodecType_HEVC:kCMVideoCodecType_H264))return kCMFormatDescriptionError_InvalidParameter;
    id atoms=[(NSDictionary *)format->extensions objectForKey:(id)kCMFormatDescriptionExtension_SampleDescriptionExtensionAtoms];
    if(!atoms)return kCMFormatDescriptionError_ValueNotAvailable;
    if(![atoms isKindOfClass:[NSDictionary class]])return kCMFormatDescriptionError_InvalidParameter;
    id data=[atoms objectForKey:hevc?@"hvcC":@"avcC"];
    if(!data)return kCMFormatDescriptionError_ValueNotAvailable;
    if(![data isKindOfClass:[NSData class]])return kCMFormatDescriptionError_InvalidParameter;
    MineCMParameterCursor c={.bytes=[data bytes],.length=[data length],.index=index};
    if(c.length<(hevc?23u:7u)||c.bytes[0]!=1)return kCMFormatDescriptionError_InvalidParameter;
    int naluLength=(c.bytes[hevc?21:4]&3)+1;
    if(naluLength==3)return kCMFormatDescriptionError_InvalidParameter;
    if(hevc) {
        unsigned arrays=c.bytes[22];c.offset=23;
        for(unsigned a=0;a<arrays;++a) {
            uint8_t array;if(!parameter_byte(&c,&array)||c.length-c.offset<2)return kCMFormatDescriptionError_InvalidParameter;
            unsigned n=((unsigned)c.bytes[c.offset]<<8)|c.bytes[c.offset+1];c.offset+=2;
            unsigned type=array&63;
            /* Configuration records may also contain SEI. It is retained, but
             * is not a VPS/SPS/PPS parameter set and is not indexed here. */
            for(unsigned i=0;i<n;++i)
                if(!parameter_nal(&c,type,1,type>=32&&type<=34))return kCMFormatDescriptionError_InvalidParameter;
        }
    } else {
        unsigned n=c.bytes[5]&31;c.offset=6;
        for(unsigned i=0;i<n;++i)if(!parameter_nal(&c,7,0,1))return kCMFormatDescriptionError_InvalidParameter;
        uint8_t pps;if(!parameter_byte(&c,&pps))return kCMFormatDescriptionError_InvalidParameter;
        for(unsigned i=0;i<pps;++i)if(!parameter_nal(&c,8,0,1))return kCMFormatDescriptionError_InvalidParameter;
        if(c.offset<c.length) {
            /* High-profile records can append chroma/bit-depth fields and SPS extensions. */
            if(c.length-c.offset<4)return kCMFormatDescriptionError_InvalidParameter;
            c.offset+=3;uint8_t ext;parameter_byte(&c,&ext);
            for(unsigned i=0;i<ext;++i)if(!parameter_nal(&c,13,0,1))return kCMFormatDescriptionError_InvalidParameter;
        }
    }
    if(c.offset!=c.length)return kCMFormatDescriptionError_InvalidParameter;
    if(!c.count)return kCMFormatDescriptionError_ValueNotAvailable;
    /* Apple permits metadata-only queries without consulting parameterSetIndex. */
    if((pointer||size)&&index>=c.count)return kCMFormatDescriptionError_InvalidParameter;
    if(pointer)*pointer=c.selected;if(size)*size=c.selectedSize;
    if(count)*count=c.count;if(headerLength)*headerLength=naluLength;
    return 0;
}
OSStatus CMVideoFormatDescriptionGetH264ParameterSetAtIndex(CMFormatDescriptionRef format,size_t index,
        const uint8_t **pointer,size_t *size,size_t *count,int *headerLength) {
    return get_parameter_set(format,0,index,pointer,size,count,headerLength);
}
OSStatus CMVideoFormatDescriptionGetHEVCParameterSetAtIndex(CMFormatDescriptionRef format,size_t index,
        const uint8_t **pointer,size_t *size,size_t *count,int *headerLength) {
    return get_parameter_set(format,1,index,pointer,size,count,headerLength);
}
@interface MineCMSample : NSObject {
@public CMBlockBufferRef block;CMFormatDescriptionRef format;CMSampleTimingInfo timing;CMItemCount count;
    CVImageBufferRef image;BOOL invalid;size_t totalSampleSize;NSArray *sampleAttachments;
    CMTaggedBufferGroupRef tagged;
    size_t constantSampleSize;BOOL hasSampleSizes,hasTiming;NSData *sampleSizes,*sampleTimings;
    NSData *packetDescriptions;
    CMBlockBufferRef borrowedAudio[2];
    NSMutableDictionary *attachments[2];
    BOOL ready,loading,hasOutputPTS;
    OSStatus dataError;
    CMTime outputPTS;
    CMSampleBufferMakeDataReadyCallback makeReady;
    CMSampleBufferMakeDataReadyHandler readyHandler;
    NSMutableArray *readinessObservers;
    void *readyContext;
    MineCMSample *readySource;
}
@end
@implementation MineCMSample
- (void)dealloc { CFRelease(borrowedAudio[0]);CFRelease(borrowedAudio[1]);CFRelease(block);CFRelease(format);CFRelease(tagged);CVPixelBufferRelease(image);[sampleAttachments release];[sampleSizes release];[sampleTimings release];[packetDescriptions release];[attachments[0] release];[attachments[1] release];[readyHandler release];[readinessObservers release];[readySource release];[super dealloc]; }
@end
CFTypeID CMSampleBufferGetTypeID(void) { return (CFTypeID)MineCMSample.class; }
static MineCMSample *sampleAttachmentBearer(CMAttachmentBearerRef bearer) {
    return [(id)bearer isKindOfClass:MineCMSample.class] ? (MineCMSample *)bearer : nil;
}
CFTypeRef CMGetAttachment(CMAttachmentBearerRef bearer,CFStringRef key,CMAttachmentMode *mode) {
    MineCMSample *sample=sampleAttachmentBearer(bearer);
    if(!key || !sample)return NULL;
    @synchronized(sample) {
        for(int index=kCMAttachmentMode_ShouldPropagate;index>=0;index--) {
            id item=[sample->attachments[index] objectForKey:(id)key];
            if(item){if(mode)*mode=(CMAttachmentMode)index;return item;}
        }
    }
    return NULL;
}
CFDictionaryRef CMCopyDictionaryOfAttachments(CFAllocatorRef allocator,CMAttachmentBearerRef bearer,CMAttachmentMode mode) {
    MineCMSample *sample=sampleAttachmentBearer(bearer);
    if(!allocator_supported(allocator) || !sample || mode>kCMAttachmentMode_ShouldPropagate)return NULL;
    @synchronized(sample) {
        NSMutableDictionary *items=sample->attachments[mode];
        return items.count ? (CFDictionaryRef)[items copy] : NULL;
    }
}
void CMSetAttachments(CMAttachmentBearerRef bearer,CFDictionaryRef value,CMAttachmentMode mode) {
    MineCMSample *sample=sampleAttachmentBearer(bearer);
    if(!sample || mode>kCMAttachmentMode_ShouldPropagate || ![(id)value isKindOfClass:NSDictionary.class])return;
    NSDictionary *items=(id)value;
    if(!items.count)return;
    @synchronized(sample) {
        if(!sample->attachments[mode])sample->attachments[mode]=[NSMutableDictionary new];
        NSMutableDictionary *target=sample->attachments[mode],*other=sample->attachments[!mode];
        for(id key in items) {
            [target setObject:[items objectForKey:key] forKey:key];
            [other removeObjectForKey:key];
        }
    }
}
void CMSetAttachment(CMAttachmentBearerRef bearer,CFStringRef key,CFTypeRef value,CMAttachmentMode mode) {
    if(key && value)CMSetAttachments(bearer,(CFDictionaryRef)@{(id)key:(id)value},mode);
}
void CMRemoveAttachment(CMAttachmentBearerRef bearer,CFStringRef key) {
    MineCMSample *sample=sampleAttachmentBearer(bearer);
    if(!sample || !key)return;
    @synchronized(sample) {
        [sample->attachments[0] removeObjectForKey:(id)key];
        [sample->attachments[1] removeObjectForKey:(id)key];
    }
}
void CMRemoveAllAttachments(CMAttachmentBearerRef bearer) {
    MineCMSample *sample=sampleAttachmentBearer(bearer);
    if(!sample)return;
    @synchronized(sample) {
        [sample->attachments[0] removeAllObjects];
        [sample->attachments[1] removeAllObjects];
    }
}
void CMPropagateAttachments(CMAttachmentBearerRef source,CMAttachmentBearerRef destination) {
    if(source==destination)return;
    CFDictionaryRef items=CMCopyDictionaryOfAttachments(NULL,source,kCMAttachmentMode_ShouldPropagate);
    if(items){CMSetAttachments(destination,items,kCMAttachmentMode_ShouldPropagate);CFRelease(items);}
}
OSStatus CMSampleBufferCreate(CFAllocatorRef allocator,CMBlockBufferRef data,Boolean ready,CMSampleBufferMakeDataReadyCallback makeReady,void *refcon,CMFormatDescriptionRef format,CMItemCount samples,CMItemCount timingCount,const CMSampleTimingInfo *timing,CMItemCount sizeCount,const size_t *sizes,CMSampleBufferRef *out) {
    if(!out)return -50;*out=NULL;
    if(!allocator_supported(allocator) || !format || samples<1 || (ready && !data) ||
       (timingCount!=0 && timingCount!=1 && timingCount!=samples) || (timingCount && !timing) ||
       (sizeCount!=0 && sizeCount!=1 && sizeCount!=samples) || (sizeCount && !sizes) ||
       (size_t)samples>SIZE_MAX/sizeof(CMSampleTimingInfo))return -50;
    const AudioStreamBasicDescription *audio=CMAudioFormatDescriptionGetStreamBasicDescription(format);
    size_t constant=0,total=0;
    if(sizeCount==1)constant=*sizes;
    else if(!sizeCount && audio && audio->mFormatID==kAudioFormatLinearPCM)
        constant=(size_t)audio->mBytesPerFrame*((audio->mFormatFlags&kAudioFormatFlagIsNonInterleaved)?audio->mChannelsPerFrame:1);
    if(sizeCount==samples && sizeCount>1) {
        for(CMItemCount i=0;i<samples;++i){if(sizes[i]>SIZE_MAX-total)return -50;total+=sizes[i];}
    }else {if(constant && (size_t)samples>SIZE_MAX/constant)return -50;total=(size_t)samples*constant;}
    if(data && total>CMBlockBufferGetDataLength(data))return -50;
    MineCMSample *sample=[MineCMSample new];if(!sample)return -108;
    sample->block=(CMBlockBufferRef)CFRetain(data);sample->format=(CMFormatDescriptionRef)CFRetain(format);sample->count=samples;
    sample->timing=timingCount ? *timing : kCMTimingInfoInvalid;
    sample->totalSampleSize=total;sample->constantSampleSize=constant;
    sample->hasSampleSizes=sizeCount || constant;
    sample->hasTiming=timingCount>0;
    sample->ready=!!ready;
    sample->makeReady=makeReady;
    sample->readyContext=refcon;
    if(sizeCount>1)sample->sampleSizes=[[NSData alloc]initWithBytes:sizes length:(size_t)sizeCount*sizeof(*sizes)];
    if(timingCount>1)sample->sampleTimings=[[NSData alloc]initWithBytes:timing length:(size_t)timingCount*sizeof(*timing)];
    *out=(CMSampleBufferRef)sample;return 0;
}
OSStatus CMSampleBufferCreateWithMakeDataReadyHandler(CFAllocatorRef allocator,CMBlockBufferRef data,
        Boolean ready,CMFormatDescriptionRef format,CMItemCount count,CMItemCount timingCount,
        const CMSampleTimingInfo *timing,CMItemCount sizeCount,const size_t *sizes,
        CMSampleBufferRef *out,CMSampleBufferMakeDataReadyHandler handler) {
    OSStatus status=CMSampleBufferCreate(allocator,data,ready,NULL,NULL,format,count,timingCount,timing,sizeCount,sizes,out);
    if (!status && !ready)((MineCMSample *)*out)->readyHandler=[handler copy];
    return status;
}
OSStatus CMSampleBufferCreateReady(CFAllocatorRef allocator,CMBlockBufferRef data,CMFormatDescriptionRef format,
        CMItemCount count,CMItemCount timingCount,const CMSampleTimingInfo *timing,
        CMItemCount sizeCount,const size_t *sizes,CMSampleBufferRef *out) {
    return CMSampleBufferCreate(allocator,data,1,NULL,NULL,format,count,timingCount,timing,sizeCount,sizes,out);
}
OSStatus CMAudioSampleBufferCreateWithPacketDescriptions(CFAllocatorRef allocator,CMBlockBufferRef data,Boolean ready,
        CMSampleBufferMakeDataReadyCallback callback,void *context,CMFormatDescriptionRef format,
        CMItemCount count,CMTime pts,const AudioStreamPacketDescription *packets,CMSampleBufferRef *out) {
    if (!out)return kCMSampleBufferError_RequiredParameterMissing;
    *out=NULL;
    const AudioStreamBasicDescription *audio=CMAudioFormatDescriptionGetStreamBasicDescription(format);
    if (!audio || audio->mSampleRate>INT32_MAX)return kCMSampleBufferError_InvalidMediaFormat;
    if (count<1 || (size_t)count>SIZE_MAX/sizeof(CMSampleTimingInfo))return kCMSampleBufferError_InvalidEntryCount;
    double sampleRate=audio->mSampleRate;
    CMSampleTimingInfo constantTiming={CMTimeMakeWithSeconds(audio->mFramesPerPacket/sampleRate,(CMTimeScale)sampleRate),pts,kCMTimeInvalid};
    if (!packets) {
        if (!audio->mFramesPerPacket || !audio->mBytesPerPacket)return kCMSampleBufferError_InvalidMediaFormat;
        size_t size=audio->mBytesPerPacket;
        if (audio->mFormatID==kAudioFormatLinearPCM && (audio->mFormatFlags&kAudioFormatFlagIsNonInterleaved))size*=audio->mChannelsPerFrame;
        return CMSampleBufferCreate(allocator,data,ready,callback,context,format,count,1,&constantTiming,1,&size,out);
    }
    CMSampleTimingInfo *timings=malloc((size_t)count*sizeof(*timings));
    size_t *sizes=malloc((size_t)count*sizeof(*sizes));
    OSStatus status=kCMSampleBufferError_AllocationFailed;
    if (timings && sizes) {
        uint64_t lastByte=0;
        CMTime start=pts;
        status=0;
        for (CMItemCount index=0;index<count;++index) {
            AudioStreamPacketDescription packet=packets[index];
            uint32_t frames=packet.mVariableFramesInPacket ?: audio->mFramesPerPacket;
            if (!frames || packet.mStartOffset<0 || (uint64_t)packet.mStartOffset<lastByte) { status=kCMSampleBufferError_InvalidSampleData;break; }
            lastByte=(uint64_t)packet.mStartOffset+packet.mDataByteSize;
            CMTime duration=CMTimeMakeWithSeconds(frames/sampleRate,(CMTimeScale)sampleRate);
            timings[index]=(CMSampleTimingInfo){duration,start,kCMTimeInvalid};
            start=CMTimeAdd(start,duration);
            sizes[index]=packet.mDataByteSize;
        }
        if (!status && data && lastByte>CMBlockBufferGetDataLength(data))status=kCMSampleBufferError_InvalidSampleData;
        if (!status)status=CMSampleBufferCreate(allocator,data,ready,callback,context,format,count,count,timings,count,sizes,out);
        if (!status) {
            MineCMSample *sample=(id)*out;
            sample->packetDescriptions=[[NSData alloc] initWithBytes:packets length:(size_t)count*sizeof(*packets)];
            sample->totalSampleSize=lastByte;
        }
    }
    free(timings);free(sizes);
    return status;
}
OSStatus CMAudioSampleBufferCreateReadyWithPacketDescriptions(CFAllocatorRef allocator,CMBlockBufferRef data,
        CMFormatDescriptionRef format,CMItemCount count,CMTime pts,const AudioStreamPacketDescription *packets,
        CMSampleBufferRef *out) {
    return CMAudioSampleBufferCreateWithPacketDescriptions(allocator,data,1,NULL,NULL,format,count,pts,packets,out);
}
static OSStatus copySample(CFAllocatorRef allocator,CMSampleBufferRef value,BOOL replaceTiming,
        CMItemCount timingCount,const CMSampleTimingInfo *timing,
        const CMBlockBufferRef *replacement,CMSampleBufferRef *out) {
    if (!out)return kCMSampleBufferError_RequiredParameterMissing;
    *out=NULL;
    MineCMSample *sample=sampleAttachmentBearer(value);
    if (!allocator_supported(allocator) || !sample)return kCMSampleBufferError_RequiredParameterMissing;
    @synchronized(sample) {
        if (sample->invalid)return kCMSampleBufferError_Invalidated;
        if (replaceTiming && ((timingCount!=0 && timingCount!=1 && timingCount!=sample->count) || (timingCount && !timing)))return kCMSampleBufferError_InvalidEntryCount;
        MineCMSample *copy=[MineCMSample new];
        if (!copy)return kCMSampleBufferError_AllocationFailed;
        copy->block=(CMBlockBufferRef)CFRetain(replacement ? *replacement : sample->block);
        copy->format=(CMFormatDescriptionRef)CFRetain(sample->format);
        copy->image=CVPixelBufferRetain(sample->image);
        copy->tagged=(CMTaggedBufferGroupRef)CFRetain(sample->tagged);
        copy->count=sample->count;
        copy->totalSampleSize=sample->totalSampleSize;
        copy->constantSampleSize=sample->constantSampleSize;
        copy->hasSampleSizes=sample->hasSampleSizes;
        copy->sampleSizes=[sample->sampleSizes retain];
        copy->packetDescriptions=[sample->packetDescriptions retain];
        copy->ready=sample->ready;
        copy->dataError=sample->dataError;
        if (!replacement && !copy->ready && !copy->dataError)copy->readySource=[sample retain];
        if (replacement) {
            copy->ready=YES;
            copy->dataError=0;
            copy->attachments[kCMAttachmentMode_ShouldNotPropagate]=
                [sample->attachments[kCMAttachmentMode_ShouldNotPropagate] mutableCopy];
        }
        copy->attachments[kCMAttachmentMode_ShouldPropagate]=[sample->attachments[kCMAttachmentMode_ShouldPropagate] mutableCopy];
        if (sample->sampleAttachments) {
            NSMutableArray *items=[NSMutableArray arrayWithCapacity:sample->sampleAttachments.count];
            for (NSDictionary *item in sample->sampleAttachments) {
                NSMutableDictionary *cloned=[item mutableCopy];
                [items addObject:cloned];
                [cloned release];
            }
            copy->sampleAttachments=[items copy];
        }
        if (replaceTiming) {
            copy->hasTiming=timingCount>0;
            copy->timing=timingCount ? *timing : kCMTimingInfoInvalid;
            if (timingCount>1)copy->sampleTimings=[[NSData alloc] initWithBytes:timing length:(size_t)timingCount*sizeof(*timing)];
        } else {
            copy->hasTiming=sample->hasTiming;
            copy->timing=sample->timing;
            copy->sampleTimings=[sample->sampleTimings retain];
            copy->hasOutputPTS=sample->hasOutputPTS;
            copy->outputPTS=sample->outputPTS;
        }
        *out=(CMSampleBufferRef)copy;
    }
    return 0;
}
OSStatus CMSampleBufferCreateCopy(CFAllocatorRef allocator,CMSampleBufferRef value,CMSampleBufferRef *out) {
    return copySample(allocator,value,NO,0,NULL,NULL,out);
}
OSStatus CMSampleBufferCreateCopyWithNewTiming(CFAllocatorRef allocator,CMSampleBufferRef value,
        CMItemCount timingCount,const CMSampleTimingInfo *timing,CMSampleBufferRef *out) {
    return copySample(allocator,value,YES,timingCount,timing,NULL,out);
}
@implementation MineCMSample (MineFrameSiloCopy)
- (OSStatus)mineCopyReadySampleReplacingDataBuffer:(CMBlockBufferRef)data
                                              into:(CMSampleBufferRef *)out {
    return copySample(NULL,(CMSampleBufferRef)self,NO,0,NULL,&data,out);
}
@end
Boolean CMSampleBufferDataIsReady(CMSampleBufferRef value) {
    MineCMSample *sample=sampleAttachmentBearer(value);
    if (!sample)return NO;
    @synchronized(sample) {
        return !sample->invalid && !sample->dataError && (sample->ready || CMSampleBufferDataIsReady((CMSampleBufferRef)sample->readySource));
    }
}
Boolean CMSampleBufferHasDataFailed(CMSampleBufferRef value,OSStatus *status) {
    if (status)*status=0;
    MineCMSample *sample=sampleAttachmentBearer(value);
    if (!sample)return NO;
    @synchronized(sample) {
        if (!sample->dataError)return CMSampleBufferHasDataFailed((CMSampleBufferRef)sample->readySource,status);
        if (status)*status=sample->dataError;
        return YES;
    }
}
void mineCMSampleBufferObserveDataReady(CMSampleBufferRef value,void (^handler)(OSStatus)) {
    if (!handler)return;
    MineCMSample *sample=sampleAttachmentBearer(value),*source=nil;
    OSStatus status=0;
    if (!sample) { handler(kCMSampleBufferError_RequiredParameterMissing);return; }
    @synchronized(sample) {
        if (sample->invalid)status=kCMSampleBufferError_Invalidated;
        else if (sample->dataError)status=sample->dataError;
        else if (!sample->ready) {
            source=[sample->readySource retain];
            if (!source) {
                if (!sample->readinessObservers)sample->readinessObservers=[NSMutableArray new];
                id observer=[handler copy];
                [sample->readinessObservers addObject:observer];
                [observer release];
                return;
            }
        }
    }
    if (source) {
        mineCMSampleBufferObserveDataReady((CMSampleBufferRef)source,handler);
        [source release];
    } else handler(status);
}
static NSArray *takeReadinessObservers(MineCMSample *sample) {
    NSArray *observers=sample->readinessObservers;
    sample->readinessObservers=nil;
    [sample->readyHandler release];
    sample->readyHandler=nil;
    return observers;
}
static void deliverReadiness(NSArray *observers,OSStatus status) {
    @try {
        for (void (^observer)(OSStatus) in observers)observer(status);
    } @finally { [observers release]; }
}
OSStatus CMSampleBufferSetDataReady(CMSampleBufferRef value) {
    MineCMSample *sample=sampleAttachmentBearer(value);
    if (!sample)return kCMSampleBufferError_RequiredParameterMissing;
    NSArray *observers;
    @synchronized(sample) {
        if (sample->invalid)return kCMSampleBufferError_Invalidated;
        if (sample->dataError)return sample->dataError;
        if (sample->ready)return 0;
        if (!sample->block && !sample->image && !sample->tagged && !sample->readySource)return kCMSampleBufferError_BufferNotReady;
        sample->ready=YES;
        observers=takeReadinessObservers(sample);
    }
    [[NSNotificationCenter defaultCenter] postNotificationName:(id)kCMSampleBufferNotification_DataBecameReady object:sample];
    deliverReadiness(observers,0);
    return 0;
}
OSStatus CMSampleBufferSetDataFailed(CMSampleBufferRef value,OSStatus status) {
    MineCMSample *sample=sampleAttachmentBearer(value);
    if (!sample || !status)return kCMSampleBufferError_RequiredParameterMissing;
    NSArray *observers;
    @synchronized(sample) {
        if (sample->invalid)return kCMSampleBufferError_Invalidated;
        sample->ready=NO;
        sample->dataError=status;
        observers=takeReadinessObservers(sample);
    }
    [[NSNotificationCenter defaultCenter] postNotificationName:(id)kCMSampleBufferNotification_DataFailed object:sample];
    deliverReadiness(observers,status);
    return 0;
}
OSStatus CMSampleBufferMakeDataReady(CMSampleBufferRef value) {
    MineCMSample *sample=sampleAttachmentBearer(value);
    if (!sample)return kCMSampleBufferError_RequiredParameterMissing;
    CMSampleBufferMakeDataReadyCallback callback;
    CMSampleBufferMakeDataReadyHandler handler;
    void *context;
    MineCMSample *source;
    @synchronized(sample) {
        if (sample->invalid)return kCMSampleBufferError_Invalidated;
        if (sample->dataError)return sample->dataError;
        if (sample->ready)return 0;
        if (sample->loading || (!sample->makeReady && !sample->readyHandler && !sample->readySource))return kCMSampleBufferError_BufferNotReady;
        callback=sample->makeReady;
        handler=[sample->readyHandler retain];
        context=sample->readyContext;
        source=sample->readySource;
        sample->loading=YES;
    }
    @try {
        OSStatus status=source ? CMSampleBufferMakeDataReady((CMSampleBufferRef)source) :
            handler ? handler(value) : callback(value,context);
        return status ? status : CMSampleBufferSetDataReady(value);
    } @finally {
        @synchronized(sample) { sample->loading=NO; }
        [handler release];
    }
}
OSStatus CMSampleBufferSetDataBuffer(CMSampleBufferRef value,CMBlockBufferRef data) {
    MineCMSample *sample=sampleAttachmentBearer(value);
    if (!sample || !data)return kCMSampleBufferError_RequiredParameterMissing;
    @synchronized(sample) {
        if (sample->invalid)return kCMSampleBufferError_Invalidated;
        if (sample->block || sample->image || sample->tagged || sample->readySource)return kCMSampleBufferError_AlreadyHasDataBuffer;
        if (CMBlockBufferGetDataLength(data)<sample->totalSampleSize)return kCMSampleBufferError_InvalidSampleData;
        sample->block=(CMBlockBufferRef)CFRetain(data);
    }
    return 0;
}
OSStatus CMSampleBufferSetDataBufferFromAudioBufferList(CMSampleBufferRef value,CFAllocatorRef structureAllocator,
        CFAllocatorRef memoryAllocator,uint32_t flags,const AudioBufferList *list) {
    MineCMSample *sample=sampleAttachmentBearer(value);
    if (!sample || !list)return kCMSampleBufferError_RequiredParameterMissing;
    const AudioStreamBasicDescription *audio=CMAudioFormatDescriptionGetStreamBasicDescription(sample->format);
    if (!audio || audio->mFormatID!=kAudioFormatLinearPCM || !audio->mBytesPerFrame || flags&~1u)
        return kCMSampleBufferError_InvalidMediaFormat;
    BOOL planar=!!(audio->mFormatFlags&kAudioFormatFlagIsNonInterleaved);
    uint32_t buffers=planar ? audio->mChannelsPerFrame : 1;
    if (list->mNumberBuffers!=buffers || (size_t)sample->count>SIZE_MAX/audio->mBytesPerFrame/buffers)
        return kCMSampleBufferError_InvalidMediaFormat;
    size_t length=(size_t)sample->count*audio->mBytesPerFrame;
    for (uint32_t index=0;index<buffers;++index) {
        const AudioBuffer *input=&list->mBuffers[index];
        if (input->mNumberChannels!=(planar ? 1 : audio->mChannelsPerFrame) || input->mDataByteSize<length || !input->mData)
            return kCMSampleBufferError_InvalidMediaFormat;
    }
    CMBlockBufferRef data=NULL;
    OSStatus status=CMBlockBufferCreateWithMemoryBlock(structureAllocator,NULL,length*buffers,memoryAllocator,NULL,0,length*buffers,
        kCMBlockBufferAssureMemoryNowFlag,&data);
    for (uint32_t index=0;!status && index<buffers;++index)
        status=CMBlockBufferReplaceDataBytes(list->mBuffers[index].mData,data,(size_t)index*length,length);
    if (!status)status=CMSampleBufferSetDataBuffer(value,data);
    CFRelease(data);
    return status;
}
CMBlockBufferRef CMSampleBufferGetDataBuffer(CMSampleBufferRef value) {
    MineCMSample *sample=(id)value;
    if (!sample)return NULL;
    @synchronized(sample) {
        return sample->invalid ? NULL : sample->block ?: CMSampleBufferGetDataBuffer((CMSampleBufferRef)sample->readySource);
    }
}
CMFormatDescriptionRef CMSampleBufferGetFormatDescription(CMSampleBufferRef sample) { return sample&&!((MineCMSample *)sample)->invalid?((MineCMSample *)sample)->format:NULL; }
static CMTime earliestSampleTime(MineCMSample *sample,BOOL decode) {
    if (!sample || sample->invalid)return kCMTimeInvalid;
    CMTime earliest=decode ? sample->timing.decodeTimeStamp : sample->timing.presentationTimeStamp;
    const CMSampleTimingInfo *timing=sample->sampleTimings.bytes;
    for (CMItemCount index=1;timing && index<sample->count;++index) {
        CMTime time=decode ? timing[index].decodeTimeStamp : timing[index].presentationTimeStamp;
        if (CMTIME_IS_VALID(time) && (!CMTIME_IS_VALID(earliest) || CMTimeCompare(time,earliest)<0))earliest=time;
    }
    return earliest;
}
CMTime CMSampleBufferGetPresentationTimeStamp(CMSampleBufferRef value) { return earliestSampleTime((id)value,NO); }
CMTime CMSampleBufferGetOutputPresentationTimeStamp(CMSampleBufferRef value) {
    MineCMSample *sample=sampleAttachmentBearer(value);
    if (!sample)return kCMTimeInvalid;
    @synchronized(sample) {
        return sample->invalid ? kCMTimeInvalid : sample->hasOutputPTS ? sample->outputPTS : earliestSampleTime(sample,NO);
    }
}
OSStatus CMSampleBufferSetOutputPresentationTimeStamp(CMSampleBufferRef value,CMTime time) {
    MineCMSample *sample=sampleAttachmentBearer(value);
    if (!sample)return kCMSampleBufferError_RequiredParameterMissing;
    @synchronized(sample) {
        if (sample->invalid)return kCMSampleBufferError_Invalidated;
        sample->hasOutputPTS=YES;
        sample->outputPTS=time;
    }
    return 0;
}
CMTime CMSampleBufferGetDecodeTimeStamp(CMSampleBufferRef value) { return earliestSampleTime((id)value,YES); }
CMTime CMSampleBufferGetDuration(CMSampleBufferRef value) {
    MineCMSample *sample=(id)value;if(!sample || sample->invalid)return kCMTimeInvalid;
    if(sample->sampleTimings) {
        const CMSampleTimingInfo *timing=sample->sampleTimings.bytes;
        CMTime duration=timing[0].duration;
        for (CMItemCount index=1;index<sample->count;++index)duration=CMTimeAdd(duration,timing[index].duration);
        return duration;
    }
    if (sample->count==1) return sample->timing.duration;
    if (sample->count<=INT32_MAX) return CMTimeMultiply(sample->timing.duration,(int32_t)sample->count);
    return CMTimeMultiplyByFloat64(sample->timing.duration,(double)sample->count);
}
CMItemCount CMSampleBufferGetNumSamples(CMSampleBufferRef sample) { return sample&&!((MineCMSample *)sample)->invalid?((MineCMSample *)sample)->count:0; }
size_t CMSampleBufferGetTotalSampleSize(CMSampleBufferRef value) {
    MineCMSample *sample=(MineCMSample *)value;
    return sample&&!sample->invalid?sample->totalSampleSize:0;
}
size_t CMSampleBufferGetSampleSize(CMSampleBufferRef value,CMItemCount index) {
    MineCMSample *sample=(id)value;if(!sample || sample->invalid || index<0 || index>=sample->count)return 0;
    return sample->sampleSizes?((const size_t *)sample->sampleSizes.bytes)[index]:sample->constantSampleSize;
}
OSStatus CMSampleBufferGetSampleTimingInfo(CMSampleBufferRef value,CMItemCount index,CMSampleTimingInfo *out) {
    MineCMSample *sample=(id)value;if(!out || !sample || sample->invalid || index<0 || index>=sample->count)return -50;
    if(!sample->hasTiming)return kCMSampleBufferError_BufferHasNoSampleTimingInfo;
    if(sample->sampleTimings)*out=((const CMSampleTimingInfo *)sample->sampleTimings.bytes)[index];
    else {
        *out=sample->timing;
        if (index) {
            CMTime offset=CMTimeMultiplyByFloat64(out->duration,(double)index);
            out->presentationTimeStamp=CMTimeAdd(out->presentationTimeStamp,offset);
            if(CMTIME_IS_VALID(out->decodeTimeStamp))out->decodeTimeStamp=CMTimeAdd(out->decodeTimeStamp,offset);
        }
    }
    return 0;
}
OSStatus CMSampleBufferGetSampleTimingInfoArray(CMSampleBufferRef value,CMItemCount capacity,CMSampleTimingInfo *out,CMItemCount *needed) {
    if (needed)*needed=0;
    MineCMSample *sample=sampleAttachmentBearer(value);
    if (!sample || capacity<0 || (!out && !needed))return kCMSampleBufferError_RequiredParameterMissing;
    if (sample->invalid)return kCMSampleBufferError_Invalidated;
    if (!sample->hasTiming)return kCMSampleBufferError_BufferHasNoSampleTimingInfo;
    CMItemCount count=sample->sampleTimings ? sample->count : 1;
    if (needed)*needed=count;
    if (!out)return 0;
    if (capacity<count)return kCMSampleBufferError_ArrayTooSmall;
    memcpy(out,sample->sampleTimings ? sample->sampleTimings.bytes : &sample->timing,(size_t)count*sizeof(*out));
    return 0;
}
OSStatus CMSampleBufferGetOutputSampleTimingInfoArray(CMSampleBufferRef value,CMItemCount capacity,CMSampleTimingInfo *out,CMItemCount *needed) {
    CMItemCount count=0;
    OSStatus status=CMSampleBufferGetSampleTimingInfoArray(value,capacity,out,needed ?: &count);
    if (status || !out)return status;
    CMTime delta=CMTimeSubtract(CMSampleBufferGetOutputPresentationTimeStamp(value),CMSampleBufferGetPresentationTimeStamp(value));
    if (!CMTIME_IS_VALID(delta) || !delta.value)return 0;
    for (CMItemCount index=0;index<(needed ? *needed : count);++index) {
        out[index].presentationTimeStamp=CMTimeAdd(out[index].presentationTimeStamp,delta);
        if (CMTIME_IS_VALID(out[index].decodeTimeStamp))out[index].decodeTimeStamp=CMTimeAdd(out[index].decodeTimeStamp,delta);
    }
    return 0;
}
OSStatus CMSampleBufferGetSampleSizeArray(CMSampleBufferRef value,CMItemCount capacity,size_t *out,CMItemCount *needed) {
    if (needed)*needed=0;
    MineCMSample *sample=sampleAttachmentBearer(value);
    if (!sample || capacity<0 || (!out && !needed))return kCMSampleBufferError_RequiredParameterMissing;
    if (sample->invalid)return kCMSampleBufferError_Invalidated;
    if (!sample->hasSampleSizes)return kCMSampleBufferError_BufferHasNoSampleSizes;
    CMItemCount count=sample->sampleSizes ? sample->count : 1;
    if (needed)*needed=count;
    if (!out)return 0;
    if (capacity<count)return kCMSampleBufferError_ArrayTooSmall;
    memcpy(out,sample->sampleSizes ? sample->sampleSizes.bytes : &sample->constantSampleSize,(size_t)count*sizeof(*out));
    return 0;
}
OSStatus CMSampleBufferGetAudioStreamPacketDescriptionsPtr(CMSampleBufferRef value,
        const AudioStreamPacketDescription **out,size_t *size) {
    if (out)*out=NULL;
    if (size)*size=0;
    MineCMSample *sample=sampleAttachmentBearer(value);
    if (!sample)return kCMSampleBufferError_RequiredParameterMissing;
    @synchronized(sample) {
        if (sample->invalid)return kCMSampleBufferError_Invalidated;
        const AudioStreamBasicDescription *audio=CMAudioFormatDescriptionGetStreamBasicDescription(sample->format);
        if (!audio)return kCMSampleBufferError_InvalidMediaTypeForOperation;
        if (!sample->packetDescriptions && (!audio->mBytesPerPacket || !audio->mFramesPerPacket)) {
            if (!sample->hasSampleSizes)return kCMSampleBufferError_BufferHasNoSampleSizes;
            if ((size_t)sample->count>SIZE_MAX/sizeof(AudioStreamPacketDescription))return kCMSampleBufferError_InvalidEntryCount;
            size_t bytes=(size_t)sample->count*sizeof(AudioStreamPacketDescription);
            AudioStreamPacketDescription *packets=malloc(bytes);
            if (!packets)return kCMSampleBufferError_AllocationFailed;
            uint64_t offset=0;
            for (CMItemCount index=0;index<sample->count;++index) {
                size_t length=CMSampleBufferGetSampleSize(value,index);
                CMSampleTimingInfo timing;
                if (length>UINT32_MAX || offset>INT64_MAX || CMSampleBufferGetSampleTimingInfo(value,index,&timing)) {
                    free(packets);return kCMSampleBufferError_InvalidSampleData;
                }
                double frames=audio->mFramesPerPacket ?: round(CMTimeGetSeconds(timing.duration)*audio->mSampleRate);
                if (!isfinite(frames) || frames<1 || frames>UINT32_MAX) { free(packets);return kCMSampleBufferError_InvalidSampleData; }
                packets[index]=(AudioStreamPacketDescription){(int64_t)offset,(uint32_t)frames,(uint32_t)length};
                offset+=length;
            }
            sample->packetDescriptions=[[NSData alloc] initWithBytesNoCopy:packets length:bytes freeWhenDone:YES];
        }
        if (out)*out=sample->packetDescriptions.bytes;
        if (size)*size=sample->packetDescriptions.length;
    }
    return 0;
}
OSStatus CMSampleBufferGetAudioStreamPacketDescriptions(CMSampleBufferRef value,size_t capacity,
        AudioStreamPacketDescription *out,size_t *needed) {
    const AudioStreamPacketDescription *items=NULL;
    size_t size=0;
    OSStatus status=CMSampleBufferGetAudioStreamPacketDescriptionsPtr(value,&items,&size);
    if (needed)*needed=size;
    if (status || !out || !size)return status;
    if (capacity<size)return kCMSampleBufferError_ArrayTooSmall;
    memcpy(out,items,size);
    return 0;
}
OSStatus CMSampleBufferCopyPCMDataIntoAudioBufferList(CMSampleBufferRef value,int32_t offset,int32_t count,AudioBufferList *list) {
    MineCMSample *sample=sampleAttachmentBearer(value);
    if (!sample || !list)return kCMSampleBufferError_RequiredParameterMissing;
    if (sample->invalid)return kCMSampleBufferError_Invalidated;
    const AudioStreamBasicDescription *audio=CMAudioFormatDescriptionGetStreamBasicDescription(sample->format);
    if (!audio)return kCMSampleBufferError_InvalidMediaTypeForOperation;
    if (audio->mFormatID!=kAudioFormatLinearPCM || !audio->mBytesPerFrame)return kCMSampleBufferError_InvalidMediaFormat;
    CMBlockBufferRef data=CMSampleBufferGetDataBuffer(value);
    if (!data || !CMSampleBufferDataIsReady(value))return kCMSampleBufferError_BufferNotReady;
    if (offset<0 || count<0 || (int64_t)offset+count>sample->count)return kCMSampleBufferError_SampleIndexOutOfRange;
    BOOL planar=!!(audio->mFormatFlags&kAudioFormatFlagIsNonInterleaved);
    uint32_t buffers=planar ? audio->mChannelsPerFrame : 1;
    uint32_t channels=planar ? 1 : audio->mChannelsPerFrame;
    if (list->mNumberBuffers!=buffers)return kCMSampleBufferError_InvalidMediaFormat;
    if ((size_t)sample->count>SIZE_MAX/audio->mBytesPerFrame)return kCMSampleBufferError_InvalidSampleData;
    size_t planeSize=(size_t)sample->count*audio->mBytesPerFrame;
    size_t byteOffset=(size_t)offset*audio->mBytesPerFrame;
    size_t length=(size_t)count*audio->mBytesPerFrame;
    if (planeSize>sample->totalSampleSize/buffers)return kCMSampleBufferError_InvalidSampleData;
    for (uint32_t i=0;i<buffers;++i) {
        const AudioBuffer *buffer=&list->mBuffers[i];
        if (buffer->mNumberChannels!=channels)return kCMSampleBufferError_InvalidMediaFormat;
        if (buffer->mDataByteSize<length || (length && !buffer->mData))return kCMSampleBufferError_ArrayTooSmall;
    }
    if (!length)return 0;
    for (uint32_t i=0;i<buffers;++i) {
        OSStatus status=CMBlockBufferCopyDataBytes(data,(size_t)i*planeSize+byteOffset,length,list->mBuffers[i].mData);
        if (status)return status;
    }
    return 0;
}
OSStatus CMSampleBufferGetAudioBufferListWithRetainedBlockBuffer(CMSampleBufferRef value,size_t *needed,AudioBufferList *list,size_t capacity,
    CFAllocatorRef structureAllocator,CFAllocatorRef blockAllocator,uint32_t flags,CMBlockBufferRef *retained) {
    if(needed)*needed=0;if(retained)*retained=NULL;
    MineCMSample *sample=(id)value;
    if(!sample || sample->invalid || !allocator_supported(structureAllocator) || !allocator_supported(blockAllocator) || flags&~1u)return -50;
    const AudioStreamBasicDescription *audio=CMAudioFormatDescriptionGetStreamBasicDescription(sample->format);
    CMBlockBufferRef data=CMSampleBufferGetDataBuffer(value);
    if(!audio || audio->mFormatID!=kAudioFormatLinearPCM || !data)return -12741;
    if(!CMSampleBufferDataIsReady(value))return kCMSampleBufferError_BufferNotReady;
    BOOL planar=(audio->mFormatFlags&kAudioFormatFlagIsNonInterleaved)!=0;uint32_t count=planar?audio->mChannelsPerFrame:1;
    size_t required=offsetof(AudioBufferList,mBuffers)+(size_t)count*sizeof(AudioBuffer);if(needed)*needed=required;
    if (!list && !retained) return 0;
    if (list && capacity < required) return -12737;
    if (!count || sample->totalSampleSize % count) return -50;
    size_t each = sample->totalSampleSize / count;
    if (each > UINT32_MAX) return -50;
    BOOL direct = YES;
    if (list) list->mNumberBuffers = 0;
    for (uint32_t i = 0; i < count; ++i) {
        char *bytes = NULL;
        size_t available = 0;
        if (each) {
            OSStatus status = CMBlockBufferGetDataPointer(data, i * each, &available, NULL, &bytes);
            if (status) return status;
        }
        if (available < each || ((flags & 1) && ((uintptr_t)bytes & 15))) { direct = NO; break; }
        if (list) list->mBuffers[i] = (AudioBuffer){planar ? 1 : audio->mChannelsPerFrame, (uint32_t)each, bytes};
    }
    if (direct) {
        if (list) list->mNumberBuffers = count;
        if (retained) *retained = (CMBlockBufferRef)CFRetain(data);
        return 0;
    }

    // Each AudioBuffer needs one contiguous span. The logical PCM planes have no padding.
    size_t stride = (flags & 1) ? (each + 15) & ~(size_t)15 : each;
    if (stride > SIZE_MAX / count) return -50;
    @synchronized(sample) {
        CMBlockBufferRef buffer = retained ? NULL : sample->borrowedAudio[flags & 1];
        BOOL fresh = !buffer;
        if (fresh) {
            OSStatus status = CMBlockBufferCreateWithMemoryBlock(structureAllocator, NULL, stride * count, blockAllocator,
                NULL, 0, stride * count, kCMBlockBufferAssureMemoryNowFlag, &buffer);
            if (status) return status;
        }
        char *destination = NULL;
        OSStatus status = CMBlockBufferGetDataPointer(buffer, 0, NULL, NULL, &destination);
        for (uint32_t i = 0; !status && i < count; ++i) {
            status = CMBlockBufferCopyDataBytes(data, i * each, each, destination + i * stride);
            if (list && !status)
                list->mBuffers[i] = (AudioBuffer){planar ? 1 : audio->mChannelsPerFrame, (uint32_t)each, destination + i * stride};
        }
        if (status) { if (fresh) CFRelease(buffer); return status; }
        if (retained) *retained = buffer;
        else if (fresh) sample->borrowedAudio[flags & 1] = buffer;
        if (list) list->mNumberBuffers = count;
        return 0;
    }
}
CFArrayRef CMSampleBufferGetSampleAttachmentsArray(CMSampleBufferRef value,Boolean createIfNecessary) {
    if(!value)return NULL;
    MineCMSample *sample=(MineCMSample *)value;
    @synchronized(sample) {
        if(sample->invalid)return NULL;
        if(!sample->sampleAttachments&&createIfNecessary&&sample->count>0) {
            NSMutableArray *array=[[NSMutableArray alloc] initWithCapacity:(NSUInteger)sample->count];
            @try {
                for(CMItemCount i=0;i<sample->count;++i) {
                    NSMutableDictionary *entry=[[NSMutableDictionary alloc] init];
                    @try { [array addObject:entry]; }
                    @finally { [entry release]; }
                }
                sample->sampleAttachments=[array copy];
            } @finally { [array release]; }
        }
        return (CFArrayRef)sample->sampleAttachments;
    }
}

CFArrayRef CMVideoFormatDescriptionGetExtensionKeysCommonWithImageBuffers(void) {
    static CFArrayRef keys;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        const void *values[] = {
            kCMFormatDescriptionExtension_CleanAperture, kCMFormatDescriptionExtension_FieldCount,
            kCMFormatDescriptionExtension_FieldDetail, kCMFormatDescriptionExtension_PixelAspectRatio,
            kCMFormatDescriptionExtension_ColorPrimaries, kCMFormatDescriptionExtension_TransferFunction,
            kCMFormatDescriptionExtension_GammaLevel, kCMFormatDescriptionExtension_YCbCrMatrix,
            kCMFormatDescriptionExtension_ICCProfile, kCMFormatDescriptionExtension_ChromaLocationTopField,
            kCMFormatDescriptionExtension_ChromaLocationBottomField, kCMFormatDescriptionExtension_MasteringDisplayColorVolume,
            kCMFormatDescriptionExtension_ContentLightLevelInfo
        };
        keys = CFArrayCreate(NULL, values, sizeof(values) / sizeof(values[0]), &kCFTypeArrayCallBacks);
    });
    return keys;
}
OSStatus CMVideoFormatDescriptionCreateForImageBuffer(CFAllocatorRef allocator, CVImageBufferRef image,
                                                    CMVideoFormatDescriptionRef *out) {
    if (!out) return kCMFormatDescriptionError_InvalidParameter;
    *out = NULL;
    if (!allocator_supported(allocator) || !image || CFGetTypeID(image) != CVPixelBufferGetTypeID())
        return kCMFormatDescriptionError_InvalidParameter;
    size_t width = CVPixelBufferGetWidth(image), height = CVPixelBufferGetHeight(image);
    if (!width || !height || width > INT32_MAX || height > INT32_MAX) return kCMFormatDescriptionError_InvalidParameter;
    @autoreleasepool {
        NSMutableDictionary *extensions = [NSMutableDictionary dictionary];
        CFArrayRef keys = CMVideoFormatDescriptionGetExtensionKeysCommonWithImageBuffers();
        for (CFIndex i = 0; i < CFArrayGetCount(keys); ++i) {
            CFStringRef key = CFArrayGetValueAtIndex(keys, i);
            CFTypeRef item = CVBufferCopyAttachment(image, key, NULL);
            if (!item) continue;
            @try {
                id snapshot = immutableExtension((id)item);
                if (!snapshot) return kCMFormatDescriptionError_InvalidParameter;
                [extensions setObject:snapshot forKey:(id)key];
            } @finally { CFRelease(item); }
        }
        // GPU-backed buffers report layout through their metadata without mapping their pixels.
        if (!CVPixelBufferIsPlanar(image)) {
            size_t stride = CVPixelBufferGetBytesPerRow(image);
            if (stride) [extensions setObject:[NSNumber numberWithUnsignedInteger:stride] forKey:(id)kCMFormatDescriptionExtension_BytesPerRow];
        }
        return CMVideoFormatDescriptionCreate(allocator, CVPixelBufferGetPixelFormatType(image), (int32_t)width,
                                             (int32_t)height, (CFDictionaryRef)extensions, out);
    }
}
Boolean CMVideoFormatDescriptionMatchesImageBuffer(CMVideoFormatDescriptionRef format, CVImageBufferRef image) {
    if (!format || !image || CFGetTypeID(image) != CVPixelBufferGetTypeID() || CMFormatDescriptionGetMediaType(format) != 'vide') return false;
    CMVideoDimensions dimensions = CMVideoFormatDescriptionGetDimensions(format);
    if (dimensions.width != (int64_t)CVPixelBufferGetWidth(image) || dimensions.height != (int64_t)CVPixelBufferGetHeight(image) ||
        CMFormatDescriptionGetMediaSubType(format) != CVPixelBufferGetPixelFormatType(image)) return false;
    CFArrayRef keys = CMVideoFormatDescriptionGetExtensionKeysCommonWithImageBuffers();
    for (CFIndex i = 0; i < CFArrayGetCount(keys); ++i) {
        CFStringRef key = CFArrayGetValueAtIndex(keys, i);
        CFTypeRef expected = CMFormatDescriptionGetExtension(format, key);
        CFTypeRef incoming = CVBufferCopyAttachment(image, key, NULL);
        Boolean matches = incoming == expected || (incoming && expected && CFEqual(incoming,expected));
        if (incoming) CFRelease(incoming);
        if (!matches) return false;
    }
    id row = (id)CMFormatDescriptionGetExtension(format, kCMFormatDescriptionExtension_BytesPerRow);
    return !row || CVPixelBufferIsPlanar(image) ||
        ([row isKindOfClass:[NSNumber class]] && [row unsignedIntegerValue] == CVPixelBufferGetBytesPerRow(image));
}

OSStatus CMSampleBufferCreateForImageBuffer(CFAllocatorRef allocator,CVImageBufferRef image,Boolean ready,
        CMSampleBufferMakeDataReadyCallback makeReady,void *context,CMVideoFormatDescriptionRef format,
        const CMSampleTimingInfo *timing,CMSampleBufferRef *out) {
    if(!out)return -50;
    *out=NULL;
    if(!allocator_supported(allocator)||!image||!format||!timing)return -50;
    if (!CMVideoFormatDescriptionMatchesImageBuffer(format, image)) return -50;
    MineCMSample *sample=[MineCMSample new];
    if(!sample)return -108;
    sample->image=CVPixelBufferRetain(image);
    sample->format=(CMFormatDescriptionRef)CFRetain(format);
    sample->count=1;
    sample->timing=*timing;
    sample->hasTiming=YES;
    sample->ready=!!ready;
    sample->makeReady=makeReady;
    sample->readyContext=context;
    *out=(CMSampleBufferRef)sample;
    return 0;
}
OSStatus CMSampleBufferCreateReadyWithImageBuffer(CFAllocatorRef allocator,CVImageBufferRef image,
        CMVideoFormatDescriptionRef format,const CMSampleTimingInfo *timing,CMSampleBufferRef *out) {
    return CMSampleBufferCreateForImageBuffer(allocator,image,1,NULL,NULL,format,timing,out);
}
CVImageBufferRef CMSampleBufferGetImageBuffer(CMSampleBufferRef ref) {
    MineCMSample *sample=(MineCMSample *)ref;
    return sample&&!sample->invalid?sample->image:NULL;
}
OSStatus CMSampleBufferCreateForTaggedBufferGroup(CFAllocatorRef allocator,CMTaggedBufferGroupRef group,CMTime pts,
        CMTime duration,CMTaggedBufferGroupFormatDescriptionRef format,CMSampleBufferRef *out) {
    if (!out)return kCMSampleBufferError_RequiredParameterMissing;
    *out=NULL;
    if (!allocator_supported(allocator) || !group || !format || !CMTaggedBufferGroupFormatDescriptionMatchesTaggedBufferGroup(format,group))
        return kCMSampleBufferError_InvalidMediaFormat;
    MineCMSample *sample=[MineCMSample new];
    if (!sample)return kCMSampleBufferError_AllocationFailed;
    sample->tagged=(CMTaggedBufferGroupRef)CFRetain(group);
    sample->format=(CMFormatDescriptionRef)CFRetain(format);
    sample->timing=(CMSampleTimingInfo){duration,pts,kCMTimeInvalid};
    sample->count=1;
    sample->hasTiming=YES;
    sample->ready=YES;
    *out=(CMSampleBufferRef)sample;
    return 0;
}
CMTaggedBufferGroupRef CMSampleBufferGetTaggedBufferGroup(CMSampleBufferRef value) {
    MineCMSample *sample=sampleAttachmentBearer(value);
    return sample && !sample->invalid ? sample->tagged : NULL;
}
Boolean CMSampleBufferIsValid(CMSampleBufferRef ref) {
    return ref&&!((MineCMSample *)ref)->invalid;
}
OSStatus CMSampleBufferInvalidate(CMSampleBufferRef ref) {
    if(!ref)return -50;
    MineCMSample *sample=(MineCMSample *)ref;
    NSArray *observers;
    @synchronized(sample) { sample->invalid=YES;observers=takeReadinessObservers(sample); }
    deliverReadiness(observers,kCMSampleBufferError_Invalidated);
    return 0;
}
@implementation NSValue (CMTimeValues)
+ (instancetype)valueWithCMTime:(CMTime)time {
    return [self valueWithBytes:&time objCType:@encode(CMTime)];
}
- (CMTime)CMTimeValue {
    CMTime time=kCMTimeInvalid;
    if (self.objCType && !strcmp(self.objCType,@encode(CMTime))) [self getValue:&time size:sizeof(time)];
    return time;
}
+ (instancetype)valueWithCMTimeRange:(CMTimeRange)range {
    return [self valueWithBytes:&range objCType:@encode(CMTimeRange)];
}
- (CMTimeRange)CMTimeRangeValue {
    CMTimeRange range=kCMTimeRangeInvalid;
    if(!strcmp(self.objCType,@encode(CMTimeRange)))
        [self getValue:&range size:sizeof(range)];
    return range;
}
@end
