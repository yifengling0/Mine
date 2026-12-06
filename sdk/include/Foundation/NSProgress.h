/* SPDX-License-Identifier: MIT */
#pragma once
#import <Foundation/NSDictionary.h>

typedef NSString *NSProgressKind;
typedef NSString *NSProgressUserInfoKey;
FOUNDATION_EXPORT NSProgressKind const NSProgressKindFile;
FOUNDATION_EXPORT NSProgressUserInfoKey const NSProgressEstimatedTimeRemainingKey, NSProgressThroughputKey;
FOUNDATION_EXPORT NSProgressUserInfoKey const NSProgressFileOperationKindKey, NSProgressFileURLKey;
FOUNDATION_EXPORT NSProgressUserInfoKey const NSProgressFileTotalCountKey, NSProgressFileCompletedCountKey;
FOUNDATION_EXPORT NSProgressUserInfoKey const NSProgressFileAnimationImageKey, NSProgressFileAnimationImageOriginalRectKey;
FOUNDATION_EXPORT NSString *const NSProgressFileOperationKindDownloading, *const NSProgressFileOperationKindDecompressing;
FOUNDATION_EXPORT NSString *const NSProgressFileOperationKindReceiving, *const NSProgressFileOperationKindCopying;

@class NSURL;
#if __has_feature(blocks)
typedef void (^NSProgressUnpublishingHandler)(void);
@class NSProgress;
typedef NSProgressUnpublishingHandler (^NSProgressPublishingHandler)(NSProgress *progress);
#endif

@interface NSProgress : NSObject
+ (NSProgress *)currentProgress;
+ (NSProgress *)progressWithTotalUnitCount:(int64_t)unitCount;
+ (NSProgress *)discreteProgressWithTotalUnitCount:(int64_t)unitCount;
+ (NSProgress *)progressWithTotalUnitCount:(int64_t)unitCount parent:(NSProgress *)parent
                        pendingUnitCount:(int64_t)pendingUnitCount;
- (instancetype)initWithParent:(NSProgress *)parent userInfo:(NSDictionary *)userInfo;
- (void)addChild:(NSProgress *)child withPendingUnitCount:(int64_t)unitCount;
- (void)becomeCurrentWithPendingUnitCount:(int64_t)unitCount;
- (void)resignCurrent;
#if __has_feature(blocks)
+ (id)addSubscriberForFileURL:(NSURL *)url withPublishingHandler:(NSProgressPublishingHandler)publishingHandler;
- (void)performAsCurrentWithPendingUnitCount:(int64_t)unitCount usingBlock:(void (^)(void))block;
@property(copy) void (^cancellationHandler)(void);
@property(copy) void (^pausingHandler)(void);
@property(copy) void (^resumingHandler)(void);
#endif
+ (void)removeSubscriber:(id)subscriber;
- (void)publish;
- (void)unpublish;
@property int64_t totalUnitCount, completedUnitCount;
@property(readonly) double fractionCompleted;
@property(readonly, getter=isIndeterminate) BOOL indeterminate;
@property(readonly, getter=isFinished) BOOL finished;
@property(getter=isCancellable) BOOL cancellable;
@property(getter=isPausable) BOOL pausable;
@property(readonly, getter=isCancelled) BOOL cancelled;
@property(readonly, getter=isPaused) BOOL paused;
@property(copy) NSString *localizedDescription, *localizedAdditionalDescription;
@property(copy) NSProgressKind kind;
@property(readonly, copy) NSDictionary *userInfo;
- (void)setUserInfoObject:(id)object forKey:(NSProgressUserInfoKey)key;
- (void)cancel;
- (void)pause;
- (void)resume;
@end
