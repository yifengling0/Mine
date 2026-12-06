/* SPDX-License-Identifier: MIT -- public LP64 CoreMedia data layout. */
#pragma once
#include <CoreFoundation/CoreFoundation.h>
#include <CoreVideo/CoreVideo.h>
#include <CoreAudio/CoreAudioTypes.h>
#include <Foundation/NSGeometry.h>
#include <stddef.h>
#include <stdbool.h>
typedef int32_t OSStatus;
typedef uint32_t CMVideoCodecType;
typedef long CMItemCount;
typedef int64_t CMTimeValue,CMTimeEpoch;
typedef int32_t CMTimeScale;
typedef enum __attribute__((flag_enum,enum_extensibility(open))) CMTimeFlags : uint32_t {
    kCMTimeFlags_Valid=1,kCMTimeFlags_HasBeenRounded=2,
    kCMTimeFlags_PositiveInfinity=4,kCMTimeFlags_NegativeInfinity=8,
    kCMTimeFlags_Indefinite=16,kCMTimeFlags_ImpliedValueFlagsMask=28
} CMTimeFlags;
typedef enum __attribute__((enum_extensibility(open))) CMTimeRoundingMethod : uint32_t {
    kCMTimeRoundingMethod_RoundHalfAwayFromZero=1,kCMTimeRoundingMethod_RoundTowardZero=2,
    kCMTimeRoundingMethod_RoundAwayFromZero=3,kCMTimeRoundingMethod_QuickTime=4,
    kCMTimeRoundingMethod_RoundTowardPositiveInfinity=5,kCMTimeRoundingMethod_RoundTowardNegativeInfinity=6,
    kCMTimeRoundingMethod_Default=kCMTimeRoundingMethod_RoundHalfAwayFromZero
} CMTimeRoundingMethod;
typedef struct { CMTimeValue value; CMTimeScale timescale; CMTimeFlags flags; CMTimeEpoch epoch; } CMTime;
typedef struct { CMTime start,duration; } CMTimeRange;
typedef struct { CMTimeRange source,target; } CMTimeMapping;
typedef int32_t CMPersistentTrackID;
enum { kCMPersistentTrackID_Invalid=0 };
typedef struct CMVideoDimensions { int32_t width,height; } CMVideoDimensions;
typedef struct CMSampleTimingInfo { CMTime duration,presentationTimeStamp,decodeTimeStamp; } CMSampleTimingInfo;
typedef const struct opaqueCMFormatDescription *CMFormatDescriptionRef, *CMVideoFormatDescriptionRef;
typedef CMFormatDescriptionRef CMAudioFormatDescriptionRef;
typedef CMFormatDescriptionRef CMMetadataFormatDescriptionRef, CMMuxedFormatDescriptionRef;
typedef uint32_t CMMetadataFormatType, CMMuxedStreamType;
typedef struct opaqueCMBlockBuffer *CMBlockBufferRef;
typedef struct OpaqueCMClock *CMClockRef;
typedef struct OpaqueCMTimebase *CMTimebaseRef;
typedef CFTypeRef CMClockOrTimebaseRef;
typedef struct opaqueCMSampleBuffer *CMSampleBufferRef;
typedef struct OpaqueCMTaggedBufferGroup *CMTaggedBufferGroupRef;
typedef CMFormatDescriptionRef CMTaggedBufferGroupFormatDescriptionRef;
enum { kCMMediaType_TaggedBufferGroup='tbgr', kCMTaggedBufferGroupFormatType_TaggedBufferGroup='tbgr' };
typedef struct opaqueCMMemoryPool *CMMemoryPoolRef;
typedef CFTypeRef CMAttachmentBearerRef;
typedef uint32_t CMAttachmentMode;
enum { kCMAttachmentMode_ShouldNotPropagate=0, kCMAttachmentMode_ShouldPropagate=1 };
#pragma pack(push, 4)
typedef struct CMBlockBufferCustomBlockSource {
    uint32_t version;void *(*AllocateBlock)(void *,size_t);void (*FreeBlock)(void *,void *,size_t);void *refCon;
} CMBlockBufferCustomBlockSource;
#pragma pack(pop)
typedef uint32_t CMBlockBufferFlags;
enum {
    kCMBlockBufferAssureMemoryNowFlag = 1, kCMBlockBufferAlwaysCopyDataFlag = 2,
    kCMBlockBufferDontOptimizeDepthFlag = 4, kCMBlockBufferPermitEmptyReferenceFlag = 8,
    kCMBlockBufferCustomBlockSourceVersion = 0
};
typedef OSStatus (*CMSampleBufferMakeDataReadyCallback)(CMSampleBufferRef,void *);
#if __has_feature(blocks)
typedef OSStatus (^CMSampleBufferMakeDataReadyHandler)(CMSampleBufferRef);
#endif
enum { kCMVideoCodecType_H264='avc1',kCMVideoCodecType_HEVC='hvc1',kCMVideoCodecType_AV1='av01',
       kCMVideoCodecType_AppleProRes422Proxy='apco',kCMVideoCodecType_AppleProRes422LT='apcs',
       kCMVideoCodecType_AppleProRes422='apcn',kCMVideoCodecType_AppleProRes422HQ='apch',
       kCMVideoCodecType_AppleProRes4444='ap4h',kCMVideoCodecType_AppleProRes4444XQ='ap4x',
       kCMTimeMaxTimescale=0x7fffffff };
enum {
    kCMBlockBufferNoErr=0, kCMBlockBufferStructureAllocationFailedErr=-12700,
    kCMBlockBufferBlockAllocationFailedErr=-12701, kCMBlockBufferBadCustomBlockSourceErr=-12702,
    kCMBlockBufferBadOffsetParameterErr=-12703, kCMBlockBufferBadLengthParameterErr=-12704,
    kCMBlockBufferBadPointerParameterErr=-12705, kCMBlockBufferEmptyBBufErr=-12706,
    kCMBlockBufferUnallocatedBlockErr=-12707, kCMBlockBufferInsufficientSpaceErr=-12708
};
enum { kCMFormatDescriptionError_InvalidParameter=-12710,kCMFormatDescriptionError_AllocationFailed=-12711,kCMFormatDescriptionError_ValueNotAvailable=-12718 };
enum {
    kCMSampleBufferError_AllocationFailed=-12730, kCMSampleBufferError_RequiredParameterMissing=-12731,
    kCMSampleBufferError_AlreadyHasDataBuffer=-12732,
    kCMSampleBufferError_BufferNotReady=-12733, kCMSampleBufferError_SampleIndexOutOfRange=-12734,
    kCMSampleBufferError_BufferHasNoSampleSizes=-12735, kCMSampleBufferError_BufferHasNoSampleTimingInfo=-12736,
    kCMSampleBufferError_ArrayTooSmall=-12737, kCMSampleBufferError_InvalidEntryCount=-12738,
    kCMSampleBufferError_InvalidMediaTypeForOperation=-12741, kCMSampleBufferError_InvalidSampleData=-12742,
    kCMSampleBufferError_InvalidMediaFormat=-12743, kCMSampleBufferError_Invalidated=-12744,
    kCMSampleBufferError_DataFailed=-16750
};
#define CMTIME_IS_VALID(t) (((t).flags&kCMTimeFlags_Valid)!=0)
#define CMTIME_IS_NUMERIC(t) (((t).flags&(kCMTimeFlags_Valid|kCMTimeFlags_ImpliedValueFlagsMask))==kCMTimeFlags_Valid)
#ifdef __cplusplus
extern "C" {
#endif
extern const CMTime kCMTimeInvalid,kCMTimeZero,kCMTimePositiveInfinity,kCMTimeNegativeInfinity,kCMTimeIndefinite;
extern const CMTimeRange kCMTimeRangeZero,kCMTimeRangeInvalid;
extern const CMTimeMapping kCMTimeMappingInvalid;
extern CFStringRef const kCMFormatDescriptionExtension_SampleDescriptionExtensionAtoms;
extern CFStringRef const kCMFormatDescriptionColorPrimaries_DCI_P3;
extern CFStringRef const kCMFormatDescriptionColorPrimaries_ITU_R_2020;
extern CFStringRef const kCMFormatDescriptionColorPrimaries_P3_D65;
extern CFStringRef const kCMFormatDescriptionExtension_Depth;
extern CFStringRef const kCMFormatDescriptionExtension_ContainsAlphaChannel;
extern CFStringRef const kCMFormatDescriptionExtension_FormatName;
extern CFStringRef const kCMMetadataBaseDataType_Float32;
extern CFStringRef const kCMMetadataBaseDataType_Float64;
extern CFStringRef const kCMMetadataBaseDataType_RawData;
extern CFStringRef const kCMMetadataBaseDataType_UTF8;
extern CFStringRef const kCMFormatDescriptionConformsToMPEG2VideoProfile;
extern CFStringRef const kCMSampleAttachmentKey_HasRedundantCoding;
extern CFStringRef const kCMSampleAttachmentKey_PartialSync;
extern CFStringRef const kCMMetadataBaseDataType_SInt8;
extern CFStringRef const kCMMetadataBaseDataType_SInt16;
extern CFStringRef const kCMMetadataBaseDataType_SInt32;
extern CFStringRef const kCMMetadataBaseDataType_SInt64;
extern CFStringRef const kCMMetadataBaseDataType_UInt8,kCMMetadataBaseDataType_UInt16,
    kCMMetadataBaseDataType_UInt32,kCMMetadataBaseDataType_UInt64,
    kCMMetadataBaseDataType_JPEG,kCMMetadataBaseDataType_JSON;
extern CFStringRef const kCMFormatDescriptionExtension_CleanAperture;
extern CFStringRef const kCMFormatDescriptionExtension_FieldCount;
extern CFStringRef const kCMFormatDescriptionExtension_FieldDetail;
extern CFStringRef const kCMFormatDescriptionExtension_PixelAspectRatio;
extern CFStringRef const kCMFormatDescriptionExtension_ColorPrimaries;
extern CFStringRef const kCMFormatDescriptionExtension_TransferFunction;
extern CFStringRef const kCMFormatDescriptionExtension_GammaLevel;
extern CFStringRef const kCMFormatDescriptionExtension_YCbCrMatrix;
extern CFStringRef const kCMFormatDescriptionExtension_ICCProfile;
extern CFStringRef const kCMFormatDescriptionExtension_ChromaLocationTopField;
extern CFStringRef const kCMFormatDescriptionExtension_ChromaLocationBottomField;
extern CFStringRef const kCMFormatDescriptionExtension_MasteringDisplayColorVolume;
extern CFStringRef const kCMFormatDescriptionExtension_ContentLightLevelInfo;
extern CFStringRef const kCMFormatDescriptionExtension_BytesPerRow;
extern CFStringRef const kCMFormatDescriptionExtension_FullRangeVideo;
extern CFStringRef const kCMFormatDescriptionExtension_VerbatimSampleDescription;
extern CFStringRef const kCMFormatDescriptionExtension_VerbatimISOSampleEntry,
    kCMFormatDescriptionExtension_AlphaChannelMode,kCMFormatDescriptionExtension_AmbientViewingEnvironment,
    kCMFormatDescriptionExtension_BitsPerComponent,kCMFormatDescriptionExtension_HasLeftStereoEyeView,
    kCMFormatDescriptionExtension_HasRightStereoEyeView,kCMFormatDescriptionExtension_HeroEye,
    kCMFormatDescriptionExtension_HorizontalDisparityAdjustment,kCMFormatDescriptionExtension_HorizontalFieldOfView,
    kCMFormatDescriptionExtension_SpatialQuality,kCMFormatDescriptionExtension_StereoCameraBaseline,
    kCMFormatDescriptionExtension_TemporalQuality,kCMFormatDescriptionExtension_Vendor;
extern CFStringRef const kCMFormatDescriptionAlphaChannelMode_PremultipliedAlpha,
    kCMFormatDescriptionAlphaChannelMode_StraightAlpha,kCMFormatDescriptionHeroEye_Left,
    kCMFormatDescriptionHeroEye_Right,kCMFormatDescriptionVendor_Apple;
extern CFStringRef const kCMFormatDescriptionKey_CleanApertureWidthRational,kCMFormatDescriptionKey_CleanApertureHeightRational,
    kCMFormatDescriptionKey_CleanApertureHorizontalOffsetRational,kCMFormatDescriptionKey_CleanApertureVerticalOffsetRational;
extern CFStringRef const kCMFormatDescriptionTransferFunction_ITU_R_2020;
extern CFStringRef const kCMFormatDescriptionTransferFunction_ITU_R_2100_HLG;
extern CFStringRef const kCMFormatDescriptionTransferFunction_Linear;
extern CFStringRef const kCMFormatDescriptionTransferFunction_SMPTE_ST_2084_PQ;
extern CFStringRef const kCMFormatDescriptionTransferFunction_SMPTE_ST_428_1;
extern CFStringRef const kCMFormatDescriptionTransferFunction_sRGB;
extern CFStringRef const kCMFormatDescriptionYCbCrMatrix_ITU_R_2020;
extern CFStringRef const kCMSampleAttachmentKey_DependsOnOthers;
extern CFStringRef const kCMSampleAttachmentKey_IsDependedOnByOthers;
extern CFStringRef const kCMSampleAttachmentKey_NotSync;
extern CFStringRef const kCMSampleAttachmentKey_HEVCTemporalLevelInfo;
extern CFStringRef const kCMHEVCTemporalLevelInfoKey_LevelIndex, kCMHEVCTemporalLevelInfoKey_ProfileIndex;
extern CFStringRef const kCMHEVCTemporalLevelInfoKey_TemporalLevel, kCMHEVCTemporalLevelInfoKey_TierFlag;
extern CFStringRef const kCMSampleBufferAttachmentKey_SampleReferenceURL;
extern CFStringRef const kCMSampleBufferAttachmentKey_SampleReferenceByteOffset;
extern CFStringRef const kCMSampleBufferAttachmentKey_DroppedFrameReason;
extern CFStringRef const kCMSampleBufferDroppedFrameReason_FrameWasLate;
extern CFStringRef const kCMSampleBufferDroppedFrameReason_OutOfBuffers;
extern CFStringRef const kCMSampleBufferDroppedFrameReason_Discontinuity;
extern CFStringRef const kCMSampleAttachmentKey_EarlierDisplayTimesAllowed;
extern CFStringRef const kCMSampleAttachmentKey_DisplayImmediately,kCMSampleAttachmentKey_HEVCSyncSampleNALUnitType,
    kCMSampleAttachmentKey_PostDecodeProcessingMetadata,kCMSampleBufferAttachmentKey_ForceKeyFrame,
    kCMSampleBufferAttachmentKey_ResetDecoderBeforeDecoding,kCMSampleBufferAttachmentKey_TrimDurationAtStart;
extern const CMSampleTimingInfo kCMTimingInfoInvalid;
extern CFStringRef const kCMTimeValueKey, kCMTimeScaleKey, kCMTimeFlagsKey, kCMTimeEpochKey;
extern CFStringRef const kCMTimeRangeStartKey, kCMTimeRangeDurationKey;
CFDictionaryRef CMTimeCopyAsDictionary(CMTime time, CFAllocatorRef allocator);
CMTime CMTimeMakeFromDictionary(CFDictionaryRef dictionary);
CFStringRef CMTimeCopyDescription(CFAllocatorRef allocator, CMTime time);
CFDictionaryRef CMTimeRangeCopyAsDictionary(CMTimeRange range, CFAllocatorRef allocator);
CMTimeRange CMTimeRangeMakeFromDictionary(CFDictionaryRef dictionary);
CFStringRef CMTimeRangeCopyDescription(CFAllocatorRef allocator, CMTimeRange range);
CMTime CMTimeMake(CMTimeValue,CMTimeScale);
CMTime CMTimeMakeWithEpoch(CMTimeValue,CMTimeScale,CMTimeEpoch);
CMTime CMTimeMakeWithSeconds(double,CMTimeScale);
double CMTimeGetSeconds(CMTime);
CMTime CMTimeConvertScale(CMTime,CMTimeScale,CMTimeRoundingMethod);
int32_t CMTimeCompare(CMTime,CMTime);
CMTime CMTimeAdd(CMTime,CMTime);
CMTime CMTimeSubtract(CMTime,CMTime);
CMTime CMTimeAbsoluteValue(CMTime);
CMTime CMTimeMultiplyByFloat64(CMTime,double);
CMTime CMTimeMultiply(CMTime, int32_t multiplier);
CMTime CMTimeMultiplyByRatio(CMTime,int32_t multiplier,int32_t divisor);
CMTime CMTimeMinimum(CMTime,CMTime);
CMTime CMTimeMaximum(CMTime,CMTime);
void CMTimeShow(CMTime);
CFTypeID CMClockGetTypeID(void);
CFTypeID CMTimebaseGetTypeID(void);
CMClockRef CMClockGetHostTimeClock(void);
OSStatus CMAudioDeviceClockCreateFromAudioDeviceID(CFAllocatorRef, uint32_t, CMClockRef *);
CMTime CMClockGetTime(CMClockRef);
CMTime CMSyncGetTime(CMClockOrTimebaseRef);
CMTime CMSyncConvertTime(CMTime,CMClockOrTimebaseRef,CMClockOrTimebaseRef);
CMTime CMClockMakeHostTimeFromSystemUnits(uint64_t);
uint64_t CMClockConvertHostTimeToSystemUnits(CMTime);
OSStatus CMTimebaseCreateWithSourceClock(CFAllocatorRef, CMClockRef, CMTimebaseRef *);
OSStatus CMTimebaseCreateWithSourceTimebase(CFAllocatorRef, CMTimebaseRef, CMTimebaseRef *);
CMTime CMTimebaseGetTime(CMTimebaseRef);
CMTime CMTimebaseGetTimeWithTimeScale(CMTimebaseRef, CMTimeScale, CMTimeRoundingMethod);
double CMTimebaseGetRate(CMTimebaseRef);
double CMTimebaseGetEffectiveRate(CMTimebaseRef);
enum {
    kCMTimebaseError_MissingRequiredParameter=-12748,
    kCMTimebaseError_InvalidParameter=-12749,
    kCMTimebaseError_AllocationFailed=-12750
};
OSStatus CMTimebaseGetTimeAndRate(CMTimebaseRef,CMTime *,double *);
OSStatus CMTimebaseSetTime(CMTimebaseRef, CMTime);
OSStatus CMTimebaseSetRate(CMTimebaseRef, double);
OSStatus CMTimebaseSetAnchorTime(CMTimebaseRef, CMTime, CMTime);
OSStatus CMTimebaseSetRateAndAnchorTime(CMTimebaseRef, double, CMTime, CMTime);
CMClockOrTimebaseRef CMTimebaseCopySource(CMTimebaseRef);
CMTimebaseRef CMTimebaseCopySourceTimebase(CMTimebaseRef);
CMClockRef CMTimebaseCopySourceClock(CMTimebaseRef);
CMClockRef CMTimebaseCopyUltimateSourceClock(CMTimebaseRef);
CMClockOrTimebaseRef CMTimebaseGetMaster(CMTimebaseRef);
CMClockRef CMTimebaseGetUltimateMasterClock(CMTimebaseRef);
OSStatus CMTimebaseSetSourceClock(CMTimebaseRef,CMClockRef);
OSStatus CMTimebaseSetSourceTimebase(CMTimebaseRef,CMTimebaseRef);
extern CFStringRef const kCMTimebaseNotification_EffectiveRateChanged;
CMTimeRange CMTimeRangeMake(CMTime,CMTime);
CMTimeRange CMTimeRangeFromTimeToTime(CMTime,CMTime);
CMTime CMTimeRangeGetEnd(CMTimeRange);
CMTime CMTimeClampToRange(CMTime,CMTimeRange);
CMTimeRange CMTimeRangeGetUnion(CMTimeRange,CMTimeRange);
CMTimeRange CMTimeRangeGetIntersection(CMTimeRange,CMTimeRange);
bool CMTimeRangeEqual(CMTimeRange,CMTimeRange);
bool CMTimeRangeContainsTime(CMTimeRange,CMTime);
bool CMTimeRangeContainsTimeRange(CMTimeRange,CMTimeRange);
CMTimeMapping CMTimeMappingMake(CMTimeRange source,CMTimeRange target);
CMTimeMapping CMTimeMappingMakeEmpty(CMTimeRange target);
CMTime CMTimeMapTimeFromRangeToRange(CMTime,CMTimeRange source,CMTimeRange target);
CMTime CMTimeMapDurationFromRangeToRange(CMTime,CMTimeRange source,CMTimeRange target);
OSStatus CMVideoFormatDescriptionCreate(CFAllocatorRef,CMVideoCodecType,int32_t,int32_t,CFDictionaryRef,CMVideoFormatDescriptionRef *);
OSStatus CMAudioFormatDescriptionCreate(CFAllocatorRef,const AudioStreamBasicDescription *,size_t,const AudioChannelLayout *,size_t,const void *,CFDictionaryRef,CMAudioFormatDescriptionRef *);
const AudioStreamBasicDescription *CMAudioFormatDescriptionGetStreamBasicDescription(CMAudioFormatDescriptionRef);
const AudioChannelLayout *CMAudioFormatDescriptionGetChannelLayout(CMAudioFormatDescriptionRef,size_t *);
const void *CMAudioFormatDescriptionGetMagicCookie(CMAudioFormatDescriptionRef,size_t *);
const AudioFormatListItem *CMAudioFormatDescriptionGetFormatList(CMAudioFormatDescriptionRef,size_t *);
const AudioFormatListItem *CMAudioFormatDescriptionGetMostCompatibleFormat(CMAudioFormatDescriptionRef);
const AudioFormatListItem *CMAudioFormatDescriptionGetRichestDecodableFormat(CMAudioFormatDescriptionRef);
uint32_t CMFormatDescriptionGetMediaType(CMFormatDescriptionRef);
CMVideoCodecType CMFormatDescriptionGetMediaSubType(CMFormatDescriptionRef);
Boolean CMFormatDescriptionEqual(CMFormatDescriptionRef,CMFormatDescriptionRef);
OSStatus CMMuxedFormatDescriptionCreate(CFAllocatorRef,CMMuxedStreamType,CFDictionaryRef,CMMuxedFormatDescriptionRef *);
OSStatus CMMetadataFormatDescriptionCreateWithMetadataSpecifications(CFAllocatorRef,CMMetadataFormatType,CFArrayRef,CMMetadataFormatDescriptionRef *);
CFArrayRef CMMetadataFormatDescriptionGetIdentifiers(CMMetadataFormatDescriptionRef);
extern const CFStringRef kCMMetadataFormatDescriptionMetadataSpecificationKey_Identifier;
extern const CFStringRef kCMMetadataFormatDescriptionMetadataSpecificationKey_DataType;
extern const CFStringRef kCMMetadataFormatDescriptionMetadataSpecificationKey_ExtendedLanguageTag;
extern const CFStringRef kCMMetadataKeySpace_QuickTimeUserData, kCMMetadataKeySpace_ISOUserData;
extern const CFStringRef kCMMetadataKeySpace_QuickTimeMetadata, kCMMetadataKeySpace_iTunes, kCMMetadataKeySpace_ID3;
OSStatus CMMetadataCreateIdentifierForKeyAndKeySpace(CFAllocatorRef,CFTypeRef,CFStringRef,CFStringRef *);
extern const CFStringRef kCMMemoryPoolOption_AgeOutPeriod;
CMMemoryPoolRef CMMemoryPoolCreate(CFDictionaryRef options);
CFTypeID CMMemoryPoolGetTypeID(void);
CFAllocatorRef CMMemoryPoolGetAllocator(CMMemoryPoolRef pool);
void CMMemoryPoolFlush(CMMemoryPoolRef pool);
void CMMemoryPoolInvalidate(CMMemoryPoolRef pool);
CFTypeRef CMGetAttachment(CMAttachmentBearerRef,CFStringRef,CMAttachmentMode *);
CFDictionaryRef CMCopyDictionaryOfAttachments(CFAllocatorRef,CMAttachmentBearerRef,CMAttachmentMode);
void CMSetAttachment(CMAttachmentBearerRef,CFStringRef,CFTypeRef,CMAttachmentMode);
void CMSetAttachments(CMAttachmentBearerRef,CFDictionaryRef,CMAttachmentMode);
void CMRemoveAttachment(CMAttachmentBearerRef,CFStringRef);
void CMRemoveAllAttachments(CMAttachmentBearerRef);
void CMPropagateAttachments(CMAttachmentBearerRef,CMAttachmentBearerRef);
CMVideoDimensions CMVideoFormatDescriptionGetDimensions(CMVideoFormatDescriptionRef);
CGRect CMVideoFormatDescriptionGetCleanAperture(CMVideoFormatDescriptionRef,Boolean originIsAtTopLeft);
CGSize CMVideoFormatDescriptionGetPresentationDimensions(CMVideoFormatDescriptionRef,Boolean usePixelAspectRatio,Boolean useCleanAperture);
OSStatus CMVideoFormatDescriptionCreateFromH264ParameterSets(CFAllocatorRef,size_t,const uint8_t *const *,const size_t *,int,CMVideoFormatDescriptionRef *);
OSStatus CMVideoFormatDescriptionCreateFromHEVCParameterSets(CFAllocatorRef,size_t,const uint8_t *const *,const size_t *,int,CFDictionaryRef,CMVideoFormatDescriptionRef *);
CFDictionaryRef CMFormatDescriptionGetExtensions(CMFormatDescriptionRef);
CFTypeRef CMFormatDescriptionGetExtension(CMFormatDescriptionRef, CFStringRef);
extern const CFStringRef kCMFormatDescriptionExtension_LogTransferFunction;
/* Returned NAL bytes are borrowed from the retained format description.
 * NULL pointer and size outputs request metadata only and ignore the index. */
OSStatus CMVideoFormatDescriptionGetH264ParameterSetAtIndex(CMFormatDescriptionRef,size_t,const uint8_t **,size_t *,size_t *,int *);
OSStatus CMVideoFormatDescriptionGetHEVCParameterSetAtIndex(CMFormatDescriptionRef,size_t,const uint8_t **,size_t *,size_t *,int *);
CFTypeID CMBlockBufferGetTypeID(void);
OSStatus CMBlockBufferCreateEmpty(CFAllocatorRef,uint32_t,CMBlockBufferFlags,CMBlockBufferRef *);
OSStatus CMBlockBufferAppendMemoryBlock(CMBlockBufferRef,void *,size_t,CFAllocatorRef,const CMBlockBufferCustomBlockSource *,size_t,size_t,CMBlockBufferFlags);
OSStatus CMBlockBufferAppendBufferReference(CMBlockBufferRef,CMBlockBufferRef,size_t,size_t,CMBlockBufferFlags);
OSStatus CMBlockBufferCreateWithBufferReference(CFAllocatorRef,CMBlockBufferRef,size_t,size_t,CMBlockBufferFlags,CMBlockBufferRef *);
OSStatus CMBlockBufferCreateContiguous(CFAllocatorRef,CMBlockBufferRef,CFAllocatorRef,const CMBlockBufferCustomBlockSource *,size_t,size_t,CMBlockBufferFlags,CMBlockBufferRef *);
OSStatus CMBlockBufferAssureBlockMemory(CMBlockBufferRef);
Boolean CMBlockBufferIsEmpty(CMBlockBufferRef);
Boolean CMBlockBufferIsRangeContiguous(CMBlockBufferRef,size_t,size_t);
OSStatus CMBlockBufferReplaceDataBytes(const void *,CMBlockBufferRef,size_t,size_t);
OSStatus CMBlockBufferFillDataBytes(char,CMBlockBufferRef,size_t,size_t);
OSStatus CMBlockBufferCreateWithMemoryBlock(CFAllocatorRef,void *,size_t,CFAllocatorRef,const CMBlockBufferCustomBlockSource *,size_t,size_t,uint32_t,CMBlockBufferRef *);
OSStatus CMBlockBufferGetDataPointer(CMBlockBufferRef,size_t,size_t *,size_t *,char **);
OSStatus CMBlockBufferAccessDataBytes(CMBlockBufferRef,size_t,size_t,void *,char **);
size_t CMBlockBufferGetDataLength(CMBlockBufferRef);
OSStatus CMBlockBufferCopyDataBytes(CMBlockBufferRef,size_t,size_t,void *);
OSStatus CMSampleBufferCreate(CFAllocatorRef,CMBlockBufferRef,Boolean,CMSampleBufferMakeDataReadyCallback,void *,CMFormatDescriptionRef,CMItemCount,CMItemCount,const CMSampleTimingInfo *,CMItemCount,const size_t *,CMSampleBufferRef *);
#if __has_feature(blocks)
OSStatus CMSampleBufferCreateWithMakeDataReadyHandler(CFAllocatorRef,CMBlockBufferRef,Boolean,CMFormatDescriptionRef,CMItemCount,CMItemCount,const CMSampleTimingInfo *,CMItemCount,const size_t *,CMSampleBufferRef *,CMSampleBufferMakeDataReadyHandler);
#endif
OSStatus CMSampleBufferCreateReady(CFAllocatorRef,CMBlockBufferRef,CMFormatDescriptionRef,CMItemCount,CMItemCount,const CMSampleTimingInfo *,CMItemCount,const size_t *,CMSampleBufferRef *);
OSStatus CMAudioSampleBufferCreateWithPacketDescriptions(CFAllocatorRef,CMBlockBufferRef,Boolean,CMSampleBufferMakeDataReadyCallback,void *,CMFormatDescriptionRef,CMItemCount,CMTime,const AudioStreamPacketDescription *,CMSampleBufferRef *);
OSStatus CMAudioSampleBufferCreateReadyWithPacketDescriptions(CFAllocatorRef,CMBlockBufferRef,CMFormatDescriptionRef,CMItemCount,CMTime,const AudioStreamPacketDescription *,CMSampleBufferRef *);
OSStatus CMSampleBufferCreateCopy(CFAllocatorRef,CMSampleBufferRef,CMSampleBufferRef *);
OSStatus CMSampleBufferCreateCopyWithNewTiming(CFAllocatorRef,CMSampleBufferRef,CMItemCount,const CMSampleTimingInfo *,CMSampleBufferRef *);
CFArrayRef CMVideoFormatDescriptionGetExtensionKeysCommonWithImageBuffers(void);
Boolean CMVideoFormatDescriptionMatchesImageBuffer(CMVideoFormatDescriptionRef,CVImageBufferRef);
OSStatus CMVideoFormatDescriptionCreateForImageBuffer(CFAllocatorRef,CVImageBufferRef,CMVideoFormatDescriptionRef *);
OSStatus CMSampleBufferCreateReadyWithImageBuffer(CFAllocatorRef,CVImageBufferRef,CMVideoFormatDescriptionRef,const CMSampleTimingInfo *,CMSampleBufferRef *);
OSStatus CMSampleBufferCreateForImageBuffer(CFAllocatorRef,CVImageBufferRef,Boolean,CMSampleBufferMakeDataReadyCallback,void *,CMVideoFormatDescriptionRef,const CMSampleTimingInfo *,CMSampleBufferRef *);
OSStatus CMSampleBufferCreateForTaggedBufferGroup(CFAllocatorRef,CMTaggedBufferGroupRef,CMTime,CMTime,CMTaggedBufferGroupFormatDescriptionRef,CMSampleBufferRef *);
CMTaggedBufferGroupRef CMSampleBufferGetTaggedBufferGroup(CMSampleBufferRef);
CFTypeID CMSampleBufferGetTypeID(void);
CVImageBufferRef CMSampleBufferGetImageBuffer(CMSampleBufferRef);
OSStatus CMSampleBufferInvalidate(CMSampleBufferRef);
Boolean CMSampleBufferIsValid(CMSampleBufferRef);
CMBlockBufferRef CMSampleBufferGetDataBuffer(CMSampleBufferRef);
CMFormatDescriptionRef CMSampleBufferGetFormatDescription(CMSampleBufferRef);
CMTime CMSampleBufferGetPresentationTimeStamp(CMSampleBufferRef);
CMTime CMSampleBufferGetOutputPresentationTimeStamp(CMSampleBufferRef);
OSStatus CMSampleBufferSetOutputPresentationTimeStamp(CMSampleBufferRef,CMTime);
CMTime CMSampleBufferGetDecodeTimeStamp(CMSampleBufferRef);
CMTime CMSampleBufferGetDuration(CMSampleBufferRef);
CMItemCount CMSampleBufferGetNumSamples(CMSampleBufferRef);
size_t CMSampleBufferGetTotalSampleSize(CMSampleBufferRef);
size_t CMSampleBufferGetSampleSize(CMSampleBufferRef,CMItemCount);
OSStatus CMSampleBufferGetSampleTimingInfo(CMSampleBufferRef,CMItemCount,CMSampleTimingInfo *);
OSStatus CMSampleBufferGetSampleTimingInfoArray(CMSampleBufferRef,CMItemCount,CMSampleTimingInfo *,CMItemCount *);
OSStatus CMSampleBufferGetOutputSampleTimingInfoArray(CMSampleBufferRef,CMItemCount,CMSampleTimingInfo *,CMItemCount *);
OSStatus CMSampleBufferGetSampleSizeArray(CMSampleBufferRef,CMItemCount,size_t *,CMItemCount *);
Boolean CMSampleBufferDataIsReady(CMSampleBufferRef);
OSStatus CMSampleBufferMakeDataReady(CMSampleBufferRef);
OSStatus CMSampleBufferSetDataReady(CMSampleBufferRef);
OSStatus CMSampleBufferSetDataFailed(CMSampleBufferRef,OSStatus);
Boolean CMSampleBufferHasDataFailed(CMSampleBufferRef,OSStatus *);
OSStatus CMSampleBufferSetDataBuffer(CMSampleBufferRef,CMBlockBufferRef);
OSStatus CMSampleBufferSetDataBufferFromAudioBufferList(CMSampleBufferRef,CFAllocatorRef,CFAllocatorRef,uint32_t,const AudioBufferList *);
extern CFStringRef const kCMSampleBufferNotification_DataBecameReady, kCMSampleBufferNotification_DataFailed;
enum { kCMSampleBufferFlag_AudioBufferList_Assure16ByteAlignment = 1 };
OSStatus CMSampleBufferGetAudioBufferListWithRetainedBlockBuffer(CMSampleBufferRef,size_t *,AudioBufferList *,size_t,CFAllocatorRef,CFAllocatorRef,uint32_t,CMBlockBufferRef *);
OSStatus CMSampleBufferCopyPCMDataIntoAudioBufferList(CMSampleBufferRef,int32_t,int32_t,AudioBufferList *);
OSStatus CMSampleBufferGetAudioStreamPacketDescriptionsPtr(CMSampleBufferRef,const AudioStreamPacketDescription **,size_t *);
OSStatus CMSampleBufferGetAudioStreamPacketDescriptions(CMSampleBufferRef,size_t,AudioStreamPacketDescription *,size_t *);
/* Borrowed array, containing one mutable dictionary per sample. */
CFArrayRef CMSampleBufferGetSampleAttachmentsArray(CMSampleBufferRef,Boolean);
#ifdef __cplusplus
}
#endif

#ifdef __OBJC__
#import <Foundation/NSValue.h>
@interface NSValue (CMTimeValues)
+ (instancetype)valueWithCMTime:(CMTime)time;
@property(readonly) CMTime CMTimeValue;
+ (instancetype)valueWithCMTimeRange:(CMTimeRange)timeRange;
@property(readonly) CMTimeRange CMTimeRangeValue;
@end
#endif

#include <CoreMedia/CMTag.h>
#include <CoreMedia/CMTaggedBufferGroup.h>
#include <CoreMedia/CMSimpleQueue.h>

#include <CoreMedia/CMFormatDescriptionBridge.h>
