/* SPDX-License-Identifier: MIT -- AVPlayerLayer CALayer subclass compat. */
#import <QuartzCore/CALayer.h>
#import <AVFoundation/AVFoundation.h>

@interface AVPlayerLayer : CALayer {
    AVPlayer *_player;
    NSString *_videoGravity;
    BOOL _readyForDisplay;
}
+ (AVPlayerLayer *)playerLayerWithPlayer:(AVPlayer *)player;
@property (retain) AVPlayer *player;
@property (copy) NSString *videoGravity;
@property (readonly, getter=isReadyForDisplay) BOOL readyForDisplay;
@property (readonly) CGRect videoRect;
@end

@implementation AVPlayerLayer
@synthesize player = _player, videoGravity = _videoGravity, readyForDisplay = _readyForDisplay;
+ (AVPlayerLayer *)playerLayerWithPlayer:(AVPlayer *)player {
    AVPlayerLayer *layer = [[[self alloc] init] autorelease];
    layer.player = player;
    return layer;
}
- (instancetype)init {
    if ((self = [super init])) {
        _videoGravity = [@"AVLayerVideoGravityResizeAspect" retain];
    }
    return self;
}
- (CGRect)videoRect { return self.bounds; }
- (void)dealloc { [_player release]; [_videoGravity release]; [super dealloc]; }
@end
