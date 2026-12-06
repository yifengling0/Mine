/* SPDX-License-Identifier: MIT */
#pragma once
#import <AVFoundation/AVAsset.h>
#import <CoreGraphics/CGAffineTransform.h>

@class AVSampleCursor;

@interface AVAssetTrack : NSObject <AVAsynchronousKeyValueLoading>
@property (nonatomic, readonly, copy) NSArray<AVMetadataItem *> *metadata;
@property (nonatomic, readonly, copy) NSArray<AVMetadataItem *> *commonMetadata;
@property (nonatomic, readonly, copy) NSArray<NSString *> *availableMetadataFormats;
- (NSArray<AVMetadataItem *> *)metadataForFormat:(NSString *)format;
@property (nonatomic, readonly, weak) AVAsset *asset;
@property (nonatomic, readonly) int32_t trackID;
@property (nonatomic, readonly, copy) NSString *mediaType;
@property (nonatomic, readonly, copy) NSArray *formatDescriptions;
@property (nonatomic, readonly) CGSize naturalSize;
@property (nonatomic, readonly) CGAffineTransform preferredTransform;
@property (nonatomic, readonly) float nominalFrameRate;
@property (nonatomic, readonly) float estimatedDataRate;
@property (nonatomic, readonly) CMTimeRange timeRange;
@end

@interface AVAssetTrack (AVSampleCursor)
@property (nonatomic, readonly) BOOL canProvideSampleCursors;
- (AVSampleCursor *)makeSampleCursorWithPresentationTimeStamp:(CMTime)time;
- (AVSampleCursor *)makeSampleCursorAtFirstSampleInDecodeOrder;
- (AVSampleCursor *)makeSampleCursorAtLastSampleInDecodeOrder;
@end
