/* SPDX-License-Identifier: MIT -- AVFoundation classes for Office 16.55 PowerPoint. */
#import <AVFoundation/AVFoundation.h>
#import <Foundation/Foundation.h>
#include <dispatch/dispatch.h>

@interface AVAudioPlayer : NSObject {
    NSURL *_url;
    NSData *_data;
    id _delegate;
    BOOL _playing;
    float _volume;
    float _rate;
    float _pan;
    BOOL _enableRate;
    BOOL _meteringEnabled;
    NSInteger _numberOfLoops;
    NSTimeInterval _duration;
    NSTimeInterval _currentTime;
}
- (instancetype)initWithContentsOfURL:(NSURL *)url error:(NSError **)outError;
- (instancetype)initWithData:(NSData *)data error:(NSError **)outError;
- (BOOL)prepareToPlay;
- (BOOL)play;
- (BOOL)playAtTime:(NSTimeInterval)time;
- (void)pause;
- (void)stop;
@property (readonly, getter=isPlaying) BOOL playing;
@property (readonly) NSUInteger numberOfChannels;
@property (readonly) NSTimeInterval duration;
@property (assign) id delegate;
@property (readonly) NSURL *url;
@property (readonly) NSData *data;
@property float pan;
@property float volume;
@property BOOL enableRate;
@property float rate;
@property NSTimeInterval currentTime;
@property (readonly) NSTimeInterval deviceCurrentTime;
@property NSInteger numberOfLoops;
@property (getter=isMeteringEnabled) BOOL meteringEnabled;
@end

@implementation AVAudioPlayer
@synthesize playing = _playing, duration = _duration, delegate = _delegate,
            url = _url, data = _data, pan = _pan, volume = _volume,
            enableRate = _enableRate, rate = _rate, currentTime = _currentTime,
            numberOfLoops = _numberOfLoops, meteringEnabled = _meteringEnabled;
- (instancetype)init {
    if ((self = [super init])) { _volume = 1.0f; _rate = 1.0f; }
    return self;
}
- (instancetype)initWithContentsOfURL:(NSURL *)url error:(NSError **)outError {
    if (outError) *outError = nil;
    if ((self = [self init])) _url = [url copy];
    return self;
}
- (instancetype)initWithData:(NSData *)data error:(NSError **)outError {
    if (outError) *outError = nil;
    if ((self = [self init])) _data = [data copy];
    return self;
}
- (NSUInteger)numberOfChannels { return 2; }
- (NSTimeInterval)deviceCurrentTime { return 0.0; }
- (BOOL)prepareToPlay { return YES; }
- (BOOL)play { _playing = YES; return YES; }
- (BOOL)playAtTime:(NSTimeInterval)time { (void)time; _playing = YES; return YES; }
- (void)pause { _playing = NO; }
- (void)stop { _playing = NO; _currentTime = 0.0; }
- (void)updateMeters {}
- (float)peakPowerForChannel:(NSUInteger)channelNumber { (void)channelNumber; return -160.0f; }
- (float)averagePowerForChannel:(NSUInteger)channelNumber { (void)channelNumber; return -160.0f; }
- (void)dealloc { [_url release]; [_data release]; [super dealloc]; }
@end

@interface AVAudioRecorder : NSObject {
    NSURL *_url;
    NSDictionary *_settings;
    id _delegate;
    BOOL _recording;
    BOOL _meteringEnabled;
    NSTimeInterval _currentTime;
}
- (instancetype)initWithURL:(NSURL *)url settings:(NSDictionary *)settings error:(NSError **)outError;
- (BOOL)prepareToRecord;
- (BOOL)record;
- (BOOL)recordAtTime:(NSTimeInterval)time;
- (BOOL)recordForDuration:(NSTimeInterval)duration;
- (void)pause;
- (void)stop;
- (BOOL)deleteRecording;
@property (readonly, getter=isRecording) BOOL recording;
@property (readonly) NSURL *url;
@property (readonly) NSDictionary *settings;
@property (assign) id delegate;
@property (readonly) NSTimeInterval currentTime;
@property (readonly) NSTimeInterval deviceCurrentTime;
@property (getter=isMeteringEnabled) BOOL meteringEnabled;
@end

@implementation AVAudioRecorder
@synthesize recording = _recording, url = _url, settings = _settings,
            delegate = _delegate, currentTime = _currentTime,
            meteringEnabled = _meteringEnabled;
- (instancetype)initWithURL:(NSURL *)url settings:(NSDictionary *)settings error:(NSError **)outError {
    if (outError) *outError = nil;
    if ((self = [super init])) { _url = [url copy]; _settings = [settings copy]; }
    return self;
}
- (NSTimeInterval)deviceCurrentTime { return 0.0; }
- (BOOL)prepareToRecord { return NO; }
- (BOOL)record { return NO; }
- (BOOL)recordAtTime:(NSTimeInterval)time { (void)time; return NO; }
- (BOOL)recordForDuration:(NSTimeInterval)duration { (void)duration; return NO; }
- (void)pause { _recording = NO; }
- (void)stop { _recording = NO; }
- (BOOL)deleteRecording { return NO; }
- (void)updateMeters {}
- (float)peakPowerForChannel:(NSUInteger)channelNumber { (void)channelNumber; return -160.0f; }
- (float)averagePowerForChannel:(NSUInteger)channelNumber { (void)channelNumber; return -160.0f; }
- (void)dealloc { [_url release]; [_settings release]; [super dealloc]; }
@end

@interface AVMediaSelectionGroup : NSObject <NSCopying> {
    NSArray *_options;
    BOOL _allowsEmptySelection;
}
@property (readonly) NSArray *options;
@property (readonly) id defaultOption;
@property (readonly) BOOL allowsEmptySelection;
- (id)mediaSelectionOptionWithPropertyList:(id)plist;
+ (NSArray *)playableMediaSelectionOptionsFromArray:(NSArray *)mediaSelectionOptions;
+ (NSArray *)mediaSelectionOptionsFromArray:(NSArray *)mediaSelectionOptions filteredAndSortedAccordingToPreferredLanguages:(NSArray *)preferredLanguages;
+ (NSArray *)mediaSelectionOptionsFromArray:(NSArray *)mediaSelectionOptions withLocale:(NSLocale *)locale;
+ (NSArray *)mediaSelectionOptionsFromArray:(NSArray *)mediaSelectionOptions withMediaCharacteristics:(NSArray *)mediaCharacteristics;
+ (NSArray *)mediaSelectionOptionsFromArray:(NSArray *)mediaSelectionOptions withoutMediaCharacteristics:(NSArray *)mediaCharacteristics;
@end

@implementation AVMediaSelectionGroup
@synthesize options = _options, allowsEmptySelection = _allowsEmptySelection;
- (instancetype)init {
    if ((self = [super init])) { _options = [[NSArray alloc] init]; _allowsEmptySelection = YES; }
    return self;
}
- (id)defaultOption { return _options.firstObject; }
- (id)mediaSelectionOptionWithPropertyList:(id)plist { (void)plist; return nil; }
+ (NSArray *)playableMediaSelectionOptionsFromArray:(NSArray *)opts { return opts ?: @[]; }
+ (NSArray *)mediaSelectionOptionsFromArray:(NSArray *)opts filteredAndSortedAccordingToPreferredLanguages:(NSArray *)langs {
    (void)langs; return opts ?: @[];
}
+ (NSArray *)mediaSelectionOptionsFromArray:(NSArray *)opts withLocale:(NSLocale *)locale {
    (void)locale; return opts ?: @[];
}
+ (NSArray *)mediaSelectionOptionsFromArray:(NSArray *)opts withMediaCharacteristics:(NSArray *)chars {
    (void)chars; return opts ?: @[];
}
+ (NSArray *)mediaSelectionOptionsFromArray:(NSArray *)opts withoutMediaCharacteristics:(NSArray *)chars {
    (void)chars; return opts ?: @[];
}
- (id)copyWithZone:(NSZone *)zone { (void)zone; return [self retain]; }
- (void)dealloc { [_options release]; [super dealloc]; }
@end

@interface AVPlayerItemLegibleOutput : NSObject {
    id _delegate;
    dispatch_queue_t _delegateQueue;
    NSTimeInterval _advanceIntervalForDelegateInvocation;
    BOOL _suppressesPlayerRendering;
    NSString *_textStylingResolution;
}
- (instancetype)initWithMediaSubtypesForNativeRepresentation:(NSArray *)subtypes;
- (void)setDelegate:(id)delegate queue:(dispatch_queue_t)delegateQueue;
@property (readonly, assign) id delegate;
@property (readonly) dispatch_queue_t delegateQueue;
@property NSTimeInterval advanceIntervalForDelegateInvocation;
@property BOOL suppressesPlayerRendering;
@property (copy) NSString *textStylingResolution;
@end

@implementation AVPlayerItemLegibleOutput
@synthesize delegate = _delegate, delegateQueue = _delegateQueue,
            advanceIntervalForDelegateInvocation = _advanceIntervalForDelegateInvocation,
            suppressesPlayerRendering = _suppressesPlayerRendering,
            textStylingResolution = _textStylingResolution;
- (instancetype)initWithMediaSubtypesForNativeRepresentation:(NSArray *)subtypes {
    (void)subtypes;
    return [self init];
}
- (void)setDelegate:(id)delegate queue:(dispatch_queue_t)delegateQueue {
    _delegate = delegate;
    if (_delegateQueue != delegateQueue) {
        if (delegateQueue) dispatch_retain(delegateQueue);
        if (_delegateQueue) dispatch_release(_delegateQueue);
        _delegateQueue = delegateQueue;
    }
}
- (void)dealloc {
    if (_delegateQueue) dispatch_release(_delegateQueue);
    [_textStylingResolution release];
    [super dealloc];
}
@end
