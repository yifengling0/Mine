/* SPDX-License-Identifier: MIT -- SpriteKit SKEmitterNode & SKKeyframeSequence compat classes. */
#import <SpriteKit/SpriteKit.h>

@interface SKKeyframeSequence : NSObject <NSCopying> {
    NSMutableArray *_values;
    NSMutableArray *_times;
    NSInteger _interpolationMode;
    NSInteger _repeatMode;
}
- (instancetype)initWithKeyframeValues:(NSArray *)values times:(NSArray *)times;
- (instancetype)initWithCapacity:(NSUInteger)numItems;
- (NSUInteger)count;
- (void)addKeyframeValue:(id)value time:(CGFloat)time;
- (id)getKeyframeValueForIndex:(NSUInteger)index;
- (CGFloat)getKeyframeTimeForIndex:(NSUInteger)index;
- (id)sampleAtTime:(CGFloat)time;
@property NSInteger interpolationMode;
@property NSInteger repeatMode;
@end
@implementation SKKeyframeSequence
@synthesize interpolationMode = _interpolationMode, repeatMode = _repeatMode;
- (instancetype)initWithCapacity:(NSUInteger)numItems {
    if ((self = [super init])) {
        _values = [[NSMutableArray alloc] initWithCapacity:numItems];
        _times = [[NSMutableArray alloc] initWithCapacity:numItems];
    }
    return self;
}
- (instancetype)initWithKeyframeValues:(NSArray *)values times:(NSArray *)times {
    if ((self = [super init])) {
        _values = [values mutableCopy] ?: [[NSMutableArray alloc] init];
        _times = [times mutableCopy] ?: [[NSMutableArray alloc] init];
    }
    return self;
}
- (NSUInteger)count { return _values.count; }
- (void)addKeyframeValue:(id)value time:(CGFloat)time {
    if (value) { [_values addObject:value]; [_times addObject:@(time)]; }
}
- (id)getKeyframeValueForIndex:(NSUInteger)i { return i < _values.count ? _values[i] : nil; }
- (CGFloat)getKeyframeTimeForIndex:(NSUInteger)i { return i < _times.count ? [_times[i] doubleValue] : 0.0; }
- (id)sampleAtTime:(CGFloat)time { (void)time; return _values.firstObject; }
- (id)copyWithZone:(NSZone *)zone { return [[[self class] allocWithZone:zone] initWithKeyframeValues:_values times:_times]; }
- (void)dealloc { [_values release]; [_times release]; [super dealloc]; }
@end

@interface SKEmitterNode : SKNode {
    SKTexture *_particleTexture;
    CGFloat _particleBirthRate;
    NSUInteger _numParticlesToEmit;
    CGFloat _particleLifetime;
    CGFloat _particleAlpha;
    CGFloat _particleScale;
    NSColor *_particleColor;
    SKNode *_targetNode;
}
@property (retain) SKTexture *particleTexture;
@property CGFloat particleBirthRate;
@property NSUInteger numParticlesToEmit;
@property CGFloat particleLifetime;
@property CGFloat particleAlpha;
@property CGFloat particleScale;
@property (retain) NSColor *particleColor;
@property (assign) SKNode *targetNode;
- (void)advanceSimulationTime:(NSTimeInterval)sec;
- (void)resetSimulation;
@end
@implementation SKEmitterNode
@synthesize particleTexture = _particleTexture, particleBirthRate = _particleBirthRate,
            numParticlesToEmit = _numParticlesToEmit, particleLifetime = _particleLifetime,
            particleAlpha = _particleAlpha, particleScale = _particleScale,
            particleColor = _particleColor, targetNode = _targetNode;
- (void)advanceSimulationTime:(NSTimeInterval)sec { (void)sec; }
- (void)resetSimulation {}
- (void)dealloc { [_particleTexture release]; [_particleColor release]; [super dealloc]; }
@end
