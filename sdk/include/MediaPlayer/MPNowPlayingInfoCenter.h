/* SPDX-License-Identifier: MIT */
#pragma once
#import <Foundation/Foundation.h>

FOUNDATION_EXPORT NSString *const MPNowPlayingInfoPropertyElapsedPlaybackTime;
FOUNDATION_EXPORT NSString *const MPNowPlayingInfoPropertyIsLiveStream;
FOUNDATION_EXPORT NSString *const MPNowPlayingInfoPropertyPlaybackProgress;
FOUNDATION_EXPORT NSString *const MPNowPlayingInfoPropertyPlaybackRate;
FOUNDATION_EXPORT NSString *const MPNowPlayingInfoPropertyDefaultPlaybackRate;
FOUNDATION_EXPORT NSString *const MPNowPlayingInfoPropertyPlaybackQueueIndex;
FOUNDATION_EXPORT NSString *const MPNowPlayingInfoPropertyPlaybackQueueCount;
FOUNDATION_EXPORT NSString *const MPNowPlayingInfoPropertyChapterNumber;
FOUNDATION_EXPORT NSString *const MPNowPlayingInfoPropertyChapterCount;
FOUNDATION_EXPORT NSString *const MPNowPlayingInfoPropertyAvailableLanguageOptions;
FOUNDATION_EXPORT NSString *const MPNowPlayingInfoPropertyCurrentLanguageOptions;
FOUNDATION_EXPORT NSString *const MPNowPlayingInfoCollectionIdentifier;
FOUNDATION_EXPORT NSString *const MPNowPlayingInfoPropertyExternalContentIdentifier;
FOUNDATION_EXPORT NSString *const MPNowPlayingInfoPropertyExternalUserProfileIdentifier;
FOUNDATION_EXPORT NSString *const MPNowPlayingInfoPropertyServiceIdentifier;
FOUNDATION_EXPORT NSString *const MPNowPlayingInfoPropertyMediaType;
FOUNDATION_EXPORT NSString *const MPNowPlayingInfoPropertyAssetURL;
FOUNDATION_EXPORT NSString *const MPNowPlayingInfoPropertyCurrentPlaybackDate;
FOUNDATION_EXPORT NSString *const MPNowPlayingInfoPropertyAdTimeRanges;
FOUNDATION_EXPORT NSString *const MPNowPlayingInfoPropertyCreditsStartTime;
FOUNDATION_EXPORT NSString *const MPNowPlayingInfoPropertyInternationalStandardRecordingCode;
FOUNDATION_EXPORT NSString *const MPNowPlayingInfoPropertyExcludeFromSuggestions;
FOUNDATION_EXPORT NSString *const MPNowPlayingInfoProperty1x1AnimatedArtwork;
FOUNDATION_EXPORT NSString *const MPNowPlayingInfoProperty3x4AnimatedArtwork;

typedef NS_ENUM(NSUInteger, MPNowPlayingInfoMediaType) {
    MPNowPlayingInfoMediaTypeNone = 0,
    MPNowPlayingInfoMediaTypeAudio,
    MPNowPlayingInfoMediaTypeVideo,
};

typedef NS_ENUM(NSUInteger, MPNowPlayingPlaybackState) {
    MPNowPlayingPlaybackStateUnknown = 0,
    MPNowPlayingPlaybackStatePlaying,
    MPNowPlayingPlaybackStatePaused,
    MPNowPlayingPlaybackStateStopped,
    MPNowPlayingPlaybackStateInterrupted,
};

@interface MPNowPlayingInfoCenter : NSObject
+ (MPNowPlayingInfoCenter *)defaultCenter;
@property(nonatomic, copy, nullable) NSDictionary<NSString *, id> *nowPlayingInfo;
@property(nonatomic) MPNowPlayingPlaybackState playbackState;
@end
