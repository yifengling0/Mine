/* SPDX-License-Identifier: MIT -- file writer and hardware video input. */
#pragma once
#import <AVFoundation/AVAsset.h>
#import <CoreGraphics/CGAffineTransform.h>
#import <dispatch/dispatch.h>
typedef NSInteger AVAssetWriterStatus;
enum { AVAssetWriterStatusUnknown=0,AVAssetWriterStatusWriting,AVAssetWriterStatusCompleted,AVAssetWriterStatusFailed,AVAssetWriterStatusCancelled };
@class AVAssetWriterInput, AVAssetWriterInputPassDescription;
@interface AVAssetWriter : NSObject
+ (instancetype)assetWriterWithURL:(NSURL *)url fileType:(NSString *)type error:(NSError **)error;
- (instancetype)initWithURL:(NSURL *)url fileType:(NSString *)type error:(NSError **)error;
@property(nonatomic,readonly,copy) NSURL *outputURL;
@property(nonatomic,readonly,copy) NSString *outputFileType;
@property(nonatomic,readonly,copy) NSArray<AVAssetWriterInput *> *inputs;
@property(nonatomic,readonly) AVAssetWriterStatus status;
@property(nonatomic,readonly,retain) NSError *error;
@property(nonatomic) BOOL shouldOptimizeForNetworkUse;
@property(nonatomic,copy) NSArray *metadata;
@property(nonatomic) CMTime movieFragmentInterval;
@property(nonatomic) CMTime initialMovieFragmentInterval;
- (BOOL)canApplyOutputSettings:(NSDictionary *)settings forMediaType:(NSString *)type;
- (BOOL)canAddInput:(AVAssetWriterInput *)input;
- (void)addInput:(AVAssetWriterInput *)input;
- (BOOL)startWriting;
- (void)startSessionAtSourceTime:(CMTime)time;
- (void)endSessionAtSourceTime:(CMTime)time;
- (void)finishWritingWithCompletionHandler:(void (^)(void))handler;
- (BOOL)finishWriting;
- (void)cancelWriting;
@end
@interface AVAssetWriterInput : NSObject
+ (instancetype)assetWriterInputWithMediaType:(NSString *)type outputSettings:(NSDictionary *)settings;
+ (instancetype)assetWriterInputWithMediaType:(NSString *)type outputSettings:(NSDictionary *)settings sourceFormatHint:(CMFormatDescriptionRef)format;
- (instancetype)initWithMediaType:(NSString *)type outputSettings:(NSDictionary *)settings;
- (instancetype)initWithMediaType:(NSString *)type outputSettings:(NSDictionary *)settings sourceFormatHint:(CMFormatDescriptionRef)format;
@property(nonatomic,readonly,copy) NSString *mediaType;
@property(nonatomic,readonly,copy) NSDictionary *outputSettings;
@property(nonatomic,readonly) CMFormatDescriptionRef sourceFormatHint;
@property(nonatomic,getter=isReadyForMoreMediaData,readonly) BOOL readyForMoreMediaData;
@property(nonatomic) BOOL expectsMediaDataInRealTime;
@property(nonatomic) BOOL performsMultiPassEncodingIfSupported;
@property(readonly) BOOL canPerformMultiplePasses;
@property(readonly,retain) AVAssetWriterInputPassDescription *currentPassDescription;
@property(nonatomic) int32_t mediaTimeScale;
@property(nonatomic) CGAffineTransform transform;
- (BOOL)appendSampleBuffer:(CMSampleBufferRef)sample;
- (void)markAsFinished;
- (void)requestMediaDataWhenReadyOnQueue:(dispatch_queue_t)queue usingBlock:(void (^)(void))block;
- (void)stopRequestingMediaData;
- (void)markCurrentPassAsFinished;
- (void)respondToEachPassDescriptionOnQueue:(dispatch_queue_t)queue usingBlock:(void (^)(void))block;
@end
@interface AVAssetWriterInputGroup : NSObject
+ (instancetype)assetWriterInputGroupWithInputs:(NSArray<AVAssetWriterInput *> *)inputs
                                    defaultInput:(AVAssetWriterInput *)defaultInput;
- (instancetype)initWithInputs:(NSArray<AVAssetWriterInput *> *)inputs
                    defaultInput:(AVAssetWriterInput *)defaultInput;
@property(nonatomic,readonly,copy) NSArray<AVAssetWriterInput *> *inputs;
@property(nonatomic,readonly,retain) AVAssetWriterInput *defaultInput;
@end
@interface AVAssetWriterInputPixelBufferAdaptor : NSObject
+ (instancetype)assetWriterInputPixelBufferAdaptorWithAssetWriterInput:(AVAssetWriterInput *)input sourcePixelBufferAttributes:(NSDictionary *)attributes;
- (instancetype)initWithAssetWriterInput:(AVAssetWriterInput *)input sourcePixelBufferAttributes:(NSDictionary *)attributes;
@property(nonatomic,readonly,retain) AVAssetWriterInput *assetWriterInput;
@property(nonatomic,readonly,copy) NSDictionary *sourcePixelBufferAttributes;
@property(nonatomic,readonly) CVPixelBufferPoolRef pixelBufferPool;
- (BOOL)appendPixelBuffer:(CVPixelBufferRef)buffer withPresentationTime:(CMTime)time;
@end

@class AVTimedMetadataGroup;
@interface AVAssetWriterInputMetadataAdaptor : NSObject
+ (instancetype)assetWriterInputMetadataAdaptorWithAssetWriterInput:(AVAssetWriterInput *)input;
- (instancetype)initWithAssetWriterInput:(AVAssetWriterInput *)input;
@property(nonatomic, readonly, retain) AVAssetWriterInput *assetWriterInput;
- (BOOL)appendTimedMetadataGroup:(AVTimedMetadataGroup *)group;
@end

@class AVCaption, AVCaptionGroup;
@interface AVAssetWriterInputCaptionAdaptor : NSObject
+ (instancetype)assetWriterInputCaptionAdaptorWithAssetWriterInput:(AVAssetWriterInput *)input;
- (instancetype)initWithAssetWriterInput:(AVAssetWriterInput *)input;
@property(nonatomic,readonly,retain) AVAssetWriterInput *assetWriterInput;
- (BOOL)appendCaption:(AVCaption *)caption;
- (BOOL)appendCaptionGroup:(AVCaptionGroup *)captionGroup;
@end
