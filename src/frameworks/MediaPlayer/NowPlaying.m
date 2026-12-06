/* SPDX-License-Identifier: MIT */
#import <MediaPlayer/MediaPlayer.h>
#include <Block.h>
#include <dispatch/dispatch.h>
#include <math.h>

NSString *const MPMediaItemPropertyAlbumTitle = @"albumTitle";
NSString *const MPMediaItemPropertyAlbumTrackNumber = @"albumTrackNumber";
NSString *const MPMediaItemPropertyArtist = @"artist";
NSString *const MPMediaItemPropertyArtwork = @"artwork";
NSString *const MPMediaItemPropertyPlaybackDuration = @"playbackDuration";
NSString *const MPMediaItemPropertyTitle = @"title";
NSString *const MPNowPlayingInfoPropertyElapsedPlaybackTime = @"elapsedPlaybackTime";
NSString *const MPNowPlayingInfoPropertyIsLiveStream = @"isLiveStream";
NSString *const MPNowPlayingInfoPropertyPlaybackProgress = @"playbackProgress";
NSString *const MPNowPlayingInfoPropertyPlaybackRate = @"playbackRate";
NSString *const MPNowPlayingInfoPropertyDefaultPlaybackRate = @"defaultPlaybackRate";
NSString *const MPNowPlayingInfoPropertyPlaybackQueueIndex = @"playbackQueueIndex";
NSString *const MPNowPlayingInfoPropertyPlaybackQueueCount = @"playbackQueueCount";
NSString *const MPNowPlayingInfoPropertyChapterNumber = @"chapterNumber";
NSString *const MPNowPlayingInfoPropertyChapterCount = @"chapterCount";
NSString *const MPNowPlayingInfoPropertyAvailableLanguageOptions = @"availableLanguageOptions";
NSString *const MPNowPlayingInfoPropertyCurrentLanguageOptions = @"currentLanguageOptions";
NSString *const MPNowPlayingInfoCollectionIdentifier = @"collectionIdentifier";
NSString *const MPNowPlayingInfoPropertyExternalContentIdentifier = @"externalContentIdentifier";
NSString *const MPNowPlayingInfoPropertyExternalUserProfileIdentifier = @"externalUserProfileIdentifier";
NSString *const MPNowPlayingInfoPropertyServiceIdentifier = @"serviceIdentifier";
NSString *const MPNowPlayingInfoPropertyMediaType = @"mediaType";
NSString *const MPNowPlayingInfoPropertyAssetURL = @"assetURL";
NSString *const MPNowPlayingInfoPropertyCurrentPlaybackDate = @"currentPlaybackDate";
NSString *const MPNowPlayingInfoPropertyAdTimeRanges = @"adTimeRanges";
NSString *const MPNowPlayingInfoPropertyCreditsStartTime = @"creditsStartTime";
NSString *const MPNowPlayingInfoPropertyInternationalStandardRecordingCode = @"internationalStandardRecordingCode";
NSString *const MPNowPlayingInfoPropertyExcludeFromSuggestions = @"excludeFromSuggestions";
NSString *const MPNowPlayingInfoProperty1x1AnimatedArtwork = @"1x1AnimatedArtwork";
NSString *const MPNowPlayingInfoProperty3x4AnimatedArtwork = @"3x4AnimatedArtwork";

@implementation MPNowPlayingInfoCenter {
    NSDictionary *_nowPlayingInfo;
    MPNowPlayingPlaybackState _playbackState;
}

+ (MPNowPlayingInfoCenter *)defaultCenter {
    static MPNowPlayingInfoCenter *center;
    static dispatch_once_t once;
    dispatch_once(&once, ^{ center = [[MPNowPlayingInfoCenter alloc] init]; });
    return center;
}

- (NSDictionary *)nowPlayingInfo {
    @synchronized(self) {
        return [[_nowPlayingInfo retain] autorelease];
    }
}

- (void)setNowPlayingInfo:(NSDictionary *)nowPlayingInfo {
    NSDictionary *replacement = [nowPlayingInfo copy];
    NSDictionary *previous;
    @synchronized(self) {
        previous = _nowPlayingInfo;
        _nowPlayingInfo = replacement;
    }
    [previous release];
}

- (MPNowPlayingPlaybackState)playbackState {
    @synchronized(self) {
        return _playbackState;
    }
}

- (void)setPlaybackState:(MPNowPlayingPlaybackState)playbackState {
    @synchronized(self) {
        _playbackState = playbackState;
    }
}

- (void)dealloc {
    [_nowPlayingInfo release];
    [super dealloc];
}
@end

@implementation MPMediaItemArtwork {
    NSImage *(^_requestHandler)(CGSize);
}

- (instancetype)initWithBoundsSize:(CGSize)boundsSize
                     requestHandler:(NSImage *(^)(CGSize size))requestHandler {
    if (!(self = [super init]))
        return nil;
    if (!requestHandler || !isfinite(boundsSize.width) || !isfinite(boundsSize.height) ||
        boundsSize.width < 0 || boundsSize.height < 0) {
        [self release];
        return nil;
    }
    _bounds = (CGRect){{0, 0}, boundsSize};
    _requestHandler = Block_copy(requestHandler);
    return self;
}

- (CGRect)imageCropRect {
    return _bounds;
}

- (NSImage *)imageWithSize:(CGSize)size {
    if (!_requestHandler || !isfinite(size.width) || !isfinite(size.height) ||
        size.width <= 0 || size.height <= 0)
        return nil;
    if (size.width > _bounds.size.width || size.height > _bounds.size.height)
        return nil;
    return _requestHandler(size);
}

- (void)dealloc {
    if (_requestHandler)
        Block_release(_requestHandler);
    [super dealloc];
}
@end
