/* SPDX-License-Identifier: MIT */
#pragma once
#import <AVFAudio/AVFAudio.h>
#import <Foundation/NSArray.h>
#import <Foundation/NSString.h>
#import <Foundation/NSNotification.h>
#import <Foundation/NSError.h>
#import <AVFoundation/AVCaption.h>
#import <AVFoundation/AVCaptionFormatConformer.h>
#import <AVFoundation/AVCaptionConversionValidator.h>
#import <AVFoundation/AVCaptionRenderer.h>
#import <AVFoundation/AVSampleBufferDisplayLayer.h>
#import <AVFoundation/AVSampleBufferGenerator.h>
#import <AVFoundation/AVCaptureDevice.h>
#import <AVFoundation/AVCaptureInput.h>
#import <AVFoundation/AVCaptureScreenInput.h>
#import <AVFoundation/AVCaptureOutput.h>
#import <AVFoundation/AVCaptureDataOutputSynchronizer.h>
#import <AVFoundation/AVCapturePhotoOutput.h>
#import <AVFoundation/AVCaptureSession.h>
#import <AVFoundation/AVCaptureVideoPreviewLayer.h>

#import <AVFoundation/AVAsset.h>
#import <AVFoundation/AVMetadataItem.h>
#import <AVFoundation/AVMetadataGroup.h>

typedef NSString *AVAudioTimePitchAlgorithm;
FOUNDATION_EXPORT AVAudioTimePitchAlgorithm const AVAudioTimePitchAlgorithmVarispeed,
    AVAudioTimePitchAlgorithmSpectral, AVAudioTimePitchAlgorithmTimeDomain;

#import <AVFoundation/AVAssetTrack.h>
#import <AVFoundation/AVMovie.h>
#import <AVFoundation/AVComposition.h>
#import <AVFoundation/AVVideoComposition.h>
#import <AVFoundation/AVPlayer.h>
#import <AVFoundation/AVAudioMix.h>
#import <AVFoundation/AVAssetReader.h>
#import <AVFoundation/AVAssetExportSession.h>
#import <AVFoundation/AVAssetImageGenerator.h>
#import <AVFoundation/AVAssetWriter.h>

/* Public data identities; provider bodies are documented separately. */
FOUNDATION_EXPORT NSString * const AVAssetExportPreset1280x720;
FOUNDATION_EXPORT NSString * const AVAssetExportPreset960x540;
FOUNDATION_EXPORT NSString * const AVAssetExportPresetAppleM4A;
FOUNDATION_EXPORT NSString * const AVAssetExportPresetHighestQuality;
FOUNDATION_EXPORT NSString * const AVAssetExportPresetMediumQuality;
FOUNDATION_EXPORT NSString * const AVAssetExportPresetLowQuality;
FOUNDATION_EXPORT NSString * const AVAssetExportPresetPassthrough;
FOUNDATION_EXPORT NSNotificationName const AVCaptureDeviceWasConnectedNotification;
FOUNDATION_EXPORT NSNotificationName const AVCaptureDeviceWasDisconnectedNotification;
FOUNDATION_EXPORT NSNotificationName const AVCaptureSessionDidStartRunningNotification;
FOUNDATION_EXPORT NSNotificationName const AVCaptureSessionDidStopRunningNotification;
FOUNDATION_EXPORT NSString * const AVCaptureSessionErrorKey;
FOUNDATION_EXPORT NSString * const AVCaptureSessionPreset1280x720;
FOUNDATION_EXPORT NSString * const AVCaptureSessionPreset352x288;
FOUNDATION_EXPORT NSString * const AVCaptureSessionPreset320x240;
FOUNDATION_EXPORT NSString * const AVCaptureSessionPreset960x540;
FOUNDATION_EXPORT NSString * const AVCaptureSessionPreset640x480;
FOUNDATION_EXPORT NSString * const AVCaptureSessionPresetHigh;
FOUNDATION_EXPORT NSString * const AVCaptureSessionPresetLow;
FOUNDATION_EXPORT NSString * const AVCaptureSessionPresetMedium;
FOUNDATION_EXPORT NSString * const AVCaptureSessionPresetPhoto;
FOUNDATION_EXPORT NSString * const AVCaptureSessionPresetiFrame1280x720;
FOUNDATION_EXPORT NSString * const AVCaptureSessionPresetiFrame960x540;
FOUNDATION_EXPORT NSNotificationName const AVCaptureSessionRuntimeErrorNotification;
FOUNDATION_EXPORT NSString * const AVEncoderBitRateKey;
FOUNDATION_EXPORT NSString * const AVEncoderBitRatePerChannelKey;
FOUNDATION_EXPORT NSString * const AVErrorDeviceKey;
FOUNDATION_EXPORT NSString * const AVErrorFileSizeKey;
FOUNDATION_EXPORT NSString * const AVErrorMediaSubTypeKey;
FOUNDATION_EXPORT NSString * const AVErrorMediaTypeKey;
FOUNDATION_EXPORT NSString * const AVErrorPIDKey;
FOUNDATION_EXPORT NSString * const AVErrorRecordingSuccessfullyFinishedKey;
FOUNDATION_EXPORT NSString * const AVErrorTimeKey;
FOUNDATION_EXPORT NSString * const AVFileTypeAppleM4A;
FOUNDATION_EXPORT NSString * const AVFileTypeQuickTimeMovie;
FOUNDATION_EXPORT NSString * const AVFileTypeMPEG4;
FOUNDATION_EXPORT NSString * const AVFileTypeWAVE;
typedef NSString *AVFileType;
FOUNDATION_EXPORT AVFileType const AVFileTypeAIFC,AVFileTypeAIFF,AVFileTypeAppleM4V,
    AVFileTypeAppleiTT,AVFileTypeCoreAudioFormat,AVFileTypeMPEGLayer3,AVFileTypeSCC;
FOUNDATION_EXPORT NSErrorDomain const AVFoundationErrorDomain;
FOUNDATION_EXPORT AVMediaType const AVMediaTypeMetadata;
FOUNDATION_EXPORT AVMediaType const AVMediaTypeClosedCaption,AVMediaTypeSubtitle,AVMediaTypeText,AVMediaTypeTimecode;
typedef NSString *AVMediaCharacteristic;
FOUNDATION_EXPORT AVMediaCharacteristic const AVMediaCharacteristicAudible,AVMediaCharacteristicContainsStereoMultiviewVideo,
    AVMediaCharacteristicDescribesVideoForAccessibility,AVMediaCharacteristicIsAuxiliaryContent,
    AVMediaCharacteristicLegible,AVMediaCharacteristicVisual;
typedef NSString *AVTrackAssociationType;
FOUNDATION_EXPORT AVTrackAssociationType const AVTrackAssociationTypeAudioFallback,AVTrackAssociationTypeChapterList,
    AVTrackAssociationTypeMetadataReferent,AVTrackAssociationTypeTimecode;
FOUNDATION_EXPORT NSString * const AVMetadataCommonKeyArtwork;
FOUNDATION_EXPORT NSString * const AVMetadataCommonKeyCopyrights;
FOUNDATION_EXPORT NSString * const AVMetadataCommonKeyDescription;
FOUNDATION_EXPORT NSString * const AVMetadataCommonKeySoftware;
FOUNDATION_EXPORT NSString * const AVMetadataCommonKeyType;
FOUNDATION_EXPORT NSString * const AVMetadataKeySpaceCommon;
FOUNDATION_EXPORT NSString * const AVMetadataKeySpaceQuickTimeMetadata;
FOUNDATION_EXPORT NSString * const AVMetadataQuickTimeMetadataKeyArtwork;
FOUNDATION_EXPORT NSString * const AVMetadataQuickTimeMetadataKeyComment;
FOUNDATION_EXPORT NSString * const AVMetadataQuickTimeMetadataKeyComposer;
FOUNDATION_EXPORT NSString * const AVMetadataQuickTimeMetadataKeyCopyright;
FOUNDATION_EXPORT NSString * const AVMetadataQuickTimeMetadataKeyCreationDate;
FOUNDATION_EXPORT NSString * const AVMetadataQuickTimeMetadataKeyContentIdentifier;
FOUNDATION_EXPORT NSString * const AVMetadataQuickTimeMetadataKeyDescription;
FOUNDATION_EXPORT NSString * const AVMetadataQuickTimeMetadataKeyInformation;
FOUNDATION_EXPORT NSString * const AVMetadataQuickTimeMetadataKeySoftware;
FOUNDATION_EXPORT NSNotificationName const AVPlayerItemFailedToPlayToEndTimeNotification;
FOUNDATION_EXPORT NSNotificationName const AVPlayerItemPlaybackStalledNotification;
FOUNDATION_EXPORT NSString * const AVURLAssetPreferPreciseDurationAndTimingKey;
FOUNDATION_EXPORT NSString * const AVURLAssetReferenceRestrictionsKey;
FOUNDATION_EXPORT NSString * const AVURLAssetShouldSupportAliasDataReferencesKey;
FOUNDATION_EXPORT NSString * const AVURLAssetShouldUseFileSystemCachingKey;
FOUNDATION_EXPORT NSString * const AVVideoAllowFrameReorderingKey;
FOUNDATION_EXPORT NSString * const AVVideoAverageBitRateKey;
FOUNDATION_EXPORT NSString * const AVVideoExpectedSourceFrameRateKey;
FOUNDATION_EXPORT NSString * const AVVideoQualityKey;
FOUNDATION_EXPORT NSString * const AVVideoCleanApertureHeightKey;
FOUNDATION_EXPORT NSString * const AVVideoCleanApertureHorizontalOffsetKey;
FOUNDATION_EXPORT NSString * const AVVideoCleanApertureKey;
FOUNDATION_EXPORT NSString * const AVVideoCleanApertureVerticalOffsetKey;
FOUNDATION_EXPORT NSString * const AVVideoCleanApertureWidthKey;
FOUNDATION_EXPORT NSString * const AVVideoCodecH264;
FOUNDATION_EXPORT NSString * const AVVideoCodecHEVC;
FOUNDATION_EXPORT NSString * const AVVideoCodecJPEG;
FOUNDATION_EXPORT NSString * const AVVideoDecompressionPropertiesKey;
FOUNDATION_EXPORT NSString * const AVVideoEncoderSpecificationKey;
FOUNDATION_EXPORT NSString * const AVVideoCodecKey;
FOUNDATION_EXPORT NSString * const AVVideoCodecTypeJPEG;
FOUNDATION_EXPORT NSString * const AVVideoCodecTypeH264;
FOUNDATION_EXPORT NSString * const AVVideoCodecTypeHEVC;
FOUNDATION_EXPORT NSString * const AVVideoCodecTypeAppleProRes422Proxy;
FOUNDATION_EXPORT NSString * const AVVideoCodecTypeAppleProRes422LT;
FOUNDATION_EXPORT NSString * const AVVideoCodecTypeAppleProRes422;
FOUNDATION_EXPORT NSString * const AVVideoCodecTypeAppleProRes422HQ;
FOUNDATION_EXPORT NSString * const AVVideoCodecTypeAppleProRes4444;
FOUNDATION_EXPORT NSString * const AVVideoCodecTypeAppleProRes4444XQ;
FOUNDATION_EXPORT NSString * const AVVideoColorPrimariesKey;
FOUNDATION_EXPORT NSString * const AVVideoColorPrimaries_ITU_R_2020;
FOUNDATION_EXPORT NSString * const AVVideoColorPrimaries_ITU_R_709_2;
FOUNDATION_EXPORT NSString * const AVVideoColorPrimaries_P3_D65;
FOUNDATION_EXPORT NSString * const AVVideoColorPrimaries_SMPTE_C;
FOUNDATION_EXPORT NSString * const AVVideoColorPropertiesKey;
FOUNDATION_EXPORT NSString * const AVVideoCompressionPropertiesKey;
FOUNDATION_EXPORT NSString * const AVVideoH264EntropyModeCABAC;
FOUNDATION_EXPORT NSString * const AVVideoH264EntropyModeCAVLC;
FOUNDATION_EXPORT NSString * const AVVideoH264EntropyModeKey;
FOUNDATION_EXPORT NSString * const AVVideoHeightKey;
FOUNDATION_EXPORT NSString * const AVVideoMaxKeyFrameIntervalDurationKey;
FOUNDATION_EXPORT NSString * const AVVideoMaxKeyFrameIntervalKey;
FOUNDATION_EXPORT NSString * const AVVideoPixelAspectRatioHorizontalSpacingKey;
FOUNDATION_EXPORT NSString * const AVVideoPixelAspectRatioKey;
FOUNDATION_EXPORT NSString * const AVVideoPixelAspectRatioVerticalSpacingKey;
FOUNDATION_EXPORT NSString * const AVVideoProfileLevelH264Baseline30;
FOUNDATION_EXPORT NSString * const AVVideoProfileLevelH264Baseline31;
FOUNDATION_EXPORT NSString * const AVVideoProfileLevelH264Baseline41;
FOUNDATION_EXPORT NSString * const AVVideoProfileLevelH264BaselineAutoLevel;
FOUNDATION_EXPORT NSString * const AVVideoProfileLevelH264High40;
FOUNDATION_EXPORT NSString * const AVVideoProfileLevelH264High41;
FOUNDATION_EXPORT NSString * const AVVideoProfileLevelH264HighAutoLevel;
FOUNDATION_EXPORT NSString * const AVVideoProfileLevelH264Main30;
FOUNDATION_EXPORT NSString * const AVVideoProfileLevelH264Main31;
FOUNDATION_EXPORT NSString * const AVVideoProfileLevelH264Main32;
FOUNDATION_EXPORT NSString * const AVVideoProfileLevelH264Main41;
FOUNDATION_EXPORT NSString * const AVVideoProfileLevelH264MainAutoLevel;
FOUNDATION_EXPORT NSString * const AVVideoProfileLevelKey;
FOUNDATION_EXPORT NSString * const AVVideoScalingModeKey;
FOUNDATION_EXPORT NSString * const AVVideoScalingModeResizeAspectFill;
FOUNDATION_EXPORT NSString * const AVVideoTransferFunctionKey;
FOUNDATION_EXPORT NSString * const AVVideoTransferFunction_ITU_R_2100_HLG;
FOUNDATION_EXPORT NSString * const AVVideoTransferFunction_ITU_R_709_2;
FOUNDATION_EXPORT NSString * const AVVideoTransferFunction_SMPTE_ST_2084_PQ;
FOUNDATION_EXPORT NSString * const AVVideoWidthKey;
FOUNDATION_EXPORT NSString * const AVVideoYCbCrMatrixKey;
FOUNDATION_EXPORT NSString * const AVVideoYCbCrMatrix_ITU_R_2020;
FOUNDATION_EXPORT NSString * const AVVideoYCbCrMatrix_ITU_R_601_4;
FOUNDATION_EXPORT NSString * const AVVideoYCbCrMatrix_ITU_R_709_2;
