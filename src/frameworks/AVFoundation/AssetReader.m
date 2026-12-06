/* SPDX-License-Identifier: MIT -- real file video samples through the locked host reader. */
#import <AVFoundation/AVFoundation.h>
#import "MineAVAssetReaderInternal.h"
#import "MineAVMetadataInternal.h"
#import "MineAVAudioReaderInternal.h"
#import "MineAVCompositionInternal.h"
#import "MineAVVideoComposition.h"
#import "MineMovieTransform.h"
#include <mine/asset_reader_abi.h>
#include <mine/prores_abi.h>
#include <fcntl.h>
#include <errno.h>
#include <stdlib.h>
#include <string.h>
#include <sys/stat.h>
#include <unistd.h>

static void readerRaise(NSString *reason) __attribute__((noreturn));
static void readerRaise(NSString *reason) {
    @throw [NSException exceptionWithName:NSInvalidArgumentException reason:reason userInfo:nil];
}
static NSError *readerError(int32_t status) {
    NSInteger code=EIO;
    if(status==MINE_READER_INVALID)code=EINVAL;
    else if(status==MINE_READER_MEMORY)code=ENOMEM;
    else if(status==MINE_READER_UNSUPPORTED)code=ENOTSUP;
    return [NSError errorWithDomain:NSPOSIXErrorDomain code:code userInfo:@{
        NSLocalizedDescriptionKey: status==MINE_READER_UNSUPPORTED ?
        @"The requested media output is unsupported." : @"The media reader could not read the asset."
    }];
}
static CMTime readerTime(mine_reader_time time) {
    return time.valid?CMTimeMake(time.value,time.scale):kCMTimeInvalid;
}
static int openAsset(AVURLAsset *asset) {
    return open(asset.URL.fileSystemRepresentation,O_RDONLY|O_CLOEXEC|O_NOFOLLOW|O_NONBLOCK);
}

static void readTrackGeometry(int fd, int32_t identifier, CGSize *size, CGAffineTransform *transform) {
    struct stat file;
    MovieBox movie;
    if (fstat(fd, &file) || !S_ISREG(file.st_mode) || file.st_size < 8 ||
        !findBox(fd, (MovieBox){0, (uint64_t)file.st_size, 0}, 'moov', &movie))
        return;
    uint64_t position = movie.begin;
    for (unsigned index = 0; position < movie.end && index < 4096; ++index) {
        MovieBox track, header;
        if (!boxAt(fd, position, movie.end, &track)) break;
        position = track.end;
        uint8_t fields[96];
        if (track.kind != 'trak' || !findBox(fd, track, 'tkhd', &header) ||
            header.end - header.begin < 84 || !readAt(fd, header.begin, fields, 1) || fields[0] > 1)
            continue;
        BOOL wide = fields[0] == 1;
        size_t length = wide ? 96 : 84;
        if (header.end - header.begin < length || !readAt(fd, header.begin, fields, length))
            continue;
        if (big32(fields + (wide ? 20 : 12)) != (uint32_t)identifier) continue;
        const uint8_t *matrix = fields + (wide ? 52 : 40);
        if (size->width <= 0 || size->height <= 0)
            *size = CGSizeMake(big32(matrix + 36) / 65536.0, big32(matrix + 40) / 65536.0);
        if (big32(matrix + 8) == 0 && big32(matrix + 20) == 0 && big32(matrix + 32) == (1U << 30))
            *transform = movieAffineTransform(matrix);
        return;
    }
}

@interface AVAssetTrack ()
- (instancetype)initWithMineAsset:(AVAsset *)asset metadata:(mine_reader_track)metadata;
@property(nonatomic,readonly) int32_t mineStreamIndex;
@end

@implementation AVAssetTrack {
    __weak AVAsset *_asset;
    mine_reader_track _metadata;
    NSArray *_fileMetadata;
    NSArray *_formatDescriptions;
    MineAVSampleTable *_sampleTable;
    BOOL _sampleTableLoaded;
    BOOL _geometryLoaded;
    CGSize _naturalSize;
    CGAffineTransform _transform;
}
- (instancetype)initWithMineAsset:(AVAsset *)asset metadata:(mine_reader_track)metadata {
    if((self=[super init])) {
        _asset=asset;
        _metadata=metadata;
    }
    return self;
}
- (AVAsset *)asset { return _asset; }
- (NSArray *)metadata {
    @synchronized(self) {
        AVAsset *asset = self.asset;
        if (!_fileMetadata && [asset isKindOfClass:AVURLAsset.class])
            _fileMetadata = mineAVReadMetadata(((AVURLAsset *)asset).URL, _metadata.index, _metadata.identifier);
        return _fileMetadata ?: @[];
    }
}
- (NSArray *)commonMetadata { return mineAVCommonMetadata(self.metadata); }
- (NSArray *)availableMetadataFormats { return mineAVMetadataFormats(self.metadata); }
- (NSArray *)metadataForFormat:(NSString *)format { return mineAVMetadataForFormat(self.metadata, format); }
- (int32_t)trackID { return _metadata.identifier; }
- (int32_t)mineStreamIndex { return _metadata.index; }
- (NSArray *)formatDescriptions {
    @synchronized(self) {
        if (_formatDescriptions) return _formatDescriptions;
        AVAsset *asset=self.asset;
        if (![asset isKindOfClass:AVURLAsset.class] || _metadata.index<0) return @[];
        int fd=openAsset((AVURLAsset *)asset);
        if (fd<0) return @[];
        void *storage=NULL;
        mine_reader_sample_table info={0};
        mine_hdr10_metadata hdr={0};
        @try {
            if (!mine_host_asset_reader_track_format_with_hdr(fd,_metadata.index,&storage,&info,&hdr)) {
                CMFormatDescriptionRef format=mineAVCopyTrackFormat(info,&hdr,fd,_metadata.identifier);
                if (format) _formatDescriptions=@[(__bridge_transfer id)format];
            }
        } @finally {
            free(storage);
            close(fd);
        }
        if (!_formatDescriptions) _formatDescriptions=@[];
        return _formatDescriptions;
    }
}
- (void)mineSetFormatDescriptions:(NSArray *)formats {
    @synchronized(self) { _formatDescriptions=[formats copy]; }
}
- (MineAVSampleTable *)mineSampleTable {
    @synchronized(self) {
        if (!_sampleTableLoaded) {
            AVAsset *asset=self.asset;
            if ([asset isKindOfClass:AVURLAsset.class])
                _sampleTable=mineAVOpenSampleTable(((AVURLAsset *)asset).URL,_metadata.index,_metadata.identifier);
            _sampleTableLoaded=YES;
        }
        return _sampleTable;
    }
}
- (uint32_t)mineAudioChannels { return _metadata.audio_format&255; }
- (uint32_t)mineAudioSampleRate { return _metadata.audio_format>>8; }
- (NSString *)mediaType {
    switch(_metadata.media_type) {
    case 'vide':return @"vide";
    case 'soun':return @"soun";
    case 'sbtl':return @"sbtl";
    case 'text':return @"text";
    case 'clcp':return @"clcp";
    case 'tmcd':return @"tmcd";
    default:return @"meta";
    }
}
- (void)mineLoadGeometry {
    @synchronized(self) {
        if (!_geometryLoaded) {
            _transform = CGAffineTransformIdentity;
            _naturalSize = CGSizeMake(_metadata.width, _metadata.height);
            AVAsset *asset = self.asset;
            if ([asset isKindOfClass:AVURLAsset.class]) {
                int fd = openAsset((AVURLAsset *)asset);
                if (fd >= 0) {
                    readTrackGeometry(fd, self.trackID, &_naturalSize, &_transform);
                    close(fd);
                }
            }
            _geometryLoaded = YES;
        }
    }
}
- (CGSize)naturalSize { [self mineLoadGeometry]; return _naturalSize; }
- (CGAffineTransform)preferredTransform { [self mineLoadGeometry]; return _transform; }
- (AVKeyValueStatus)statusOfValueForKey:(NSString *)key error:(NSError **)error {
    if (error) *error = nil;
    if ([@[@"naturalSize", @"preferredTransform", @"nominalFrameRate", @"estimatedDataRate", @"timeRange"]
        containsObject:key])
        return AVKeyValueStatusLoaded;
    if (error) *error = [NSError errorWithDomain:AVFoundationErrorDomain code:-11838
        userInfo:@{NSLocalizedDescriptionKey: @"This track does not provide the requested property."}];
    return AVKeyValueStatusFailed;
}
- (void)loadValuesAsynchronouslyForKeys:(NSArray<NSString *> *)keys
                      completionHandler:(void (^)(void))handler {
    if ([keys containsObject:@"preferredTransform"] || [keys containsObject:@"naturalSize"])
        [self mineLoadGeometry];
    if (handler) handler();
}
- (float)nominalFrameRate { return (float)_metadata.frame_rate; }
- (float)estimatedDataRate { return (float)_metadata.bit_rate; }
- (CMTimeRange)timeRange {
    CMTime start=readerTime(_metadata.start);
    if(!CMTIME_IS_VALID(start))start=kCMTimeZero;
    CMTime duration=readerTime(_metadata.duration);
    if(!CMTIME_IS_VALID(duration) && CMTIME_IS_VALID(self.asset.duration))duration=CMTimeSubtract(self.asset.duration,start);
    return CMTimeRangeMake(start,duration);
}
@end

NSArray *mineAVAssetCopyTracks(AVURLAsset *asset) {
    int fd=openAsset(asset);
    if(fd<0)return nil;
    mine_reader_track *records=NULL;
    uint32_t count=0;
    int32_t status=mine_host_asset_reader_probe(fd,&records,&count);
    close(fd);
    if(status)return nil;
    NSMutableArray *tracks=[NSMutableArray arrayWithCapacity:count];
    for(uint32_t i=0;i<count;i++) {
        AVAssetTrack *track=[[AVAssetTrack alloc] initWithMineAsset:asset metadata:records[i]];
        [tracks addObject:track];
    }
    free(records);
    return [tracks copy];
}

@interface AVAssetReaderOutput ()
@property(nonatomic,weak) AVAssetReader *mineReader;
@property(nonatomic) BOOL mineExhausted;
@property(nonatomic) BOOL mineFinal;
@end
@interface AVAssetReader ()
- (CMSampleBufferRef)mineCopySampleForOutput:(AVAssetReaderTrackOutput *)output;
- (CMSampleBufferRef)mineCopyReferenceForOutput:(AVAssetReaderSampleReferenceOutput *)output;
- (void)mineReset:(AVAssetReaderTrackOutput *)output ranges:(NSArray<NSValue *> *)ranges;
- (void)mineFinalize:(AVAssetReaderOutput *)output;
@end

@implementation AVAssetReaderOutput
- (instancetype)init {
    if((self=[super init])) {
        _alwaysCopiesSampleData=YES;
        _audioTimePitchAlgorithm=[AVAudioTimePitchAlgorithmSpectral copy];
    }
    return self;
}
- (NSString *)mediaType { return nil; }
- (CMSampleBufferRef)copyNextSampleBuffer { return NULL; }
- (void)resetForReadingTimeRanges:(NSArray<NSValue *> *)ranges {
    if((![self isKindOfClass:AVAssetReaderTrackOutput.class] && ![self isKindOfClass:AVAssetReaderVideoCompositionOutput.class] && ![self isKindOfClass:AVAssetReaderAudioMixOutput.class])||!self.supportsRandomAccess||self.mineFinal)
        readerRaise(@"This output does not permit time-range resets.");
    [self.mineReader mineReset:(AVAssetReaderTrackOutput *)self ranges:ranges];
}
- (void)markConfigurationAsFinal {
    self.mineFinal=YES;
    [self.mineReader mineFinalize:self];
}
- (void)setSupportsRandomAccess:(BOOL)value {
    AVAssetReader *reader=self.mineReader;
    if(reader&&reader.status!=AVAssetReaderStatusUnknown)
        readerRaise(@"Configure random access before starting the reader.");
    _supportsRandomAccess=value;
}
@end

@implementation AVAssetReaderTrackOutput
+ (instancetype)assetReaderTrackOutputWithTrack:(AVAssetTrack *)track outputSettings:(NSDictionary *)settings {
    return [[self alloc] initWithTrack:track outputSettings:settings];
}
- (instancetype)initWithTrack:(AVAssetTrack *)track outputSettings:(NSDictionary *)settings {
    if(![track isKindOfClass:AVAssetTrack.class]||
       (settings&&![settings isKindOfClass:NSDictionary.class]))return nil;
    if((self=[super init])) {
        _track=track;
        _outputSettings=[settings copy];
    }
    return self;
}
- (NSString *)mediaType { return self.track.mediaType; }
- (CMSampleBufferRef)copyNextSampleBuffer {
    return [self.mineReader mineCopySampleForOutput:self];
}
@end

@implementation AVAssetReaderSampleReferenceOutput
+ (instancetype)assetReaderSampleReferenceOutputWithTrack:(AVAssetTrack *)track {
    return [[self alloc] initWithTrack:track];
}
- (instancetype)initWithTrack:(AVAssetTrack *)track {
    if (![track isKindOfClass:AVAssetTrack.class]) return nil;
    if ((self = [super init])) _track = track;
    return self;
}
- (NSString *)mediaType { return _track.mediaType; }
- (CMSampleBufferRef)copyNextSampleBuffer { return [self.mineReader mineCopyReferenceForOutput:self]; }
@end

@implementation AVAssetReaderVideoCompositionOutput
+ (instancetype)assetReaderVideoCompositionOutputWithVideoTracks:(NSArray<AVAssetTrack *> *)tracks videoSettings:(NSDictionary *)settings {
    return [[self alloc]initWithVideoTracks:tracks videoSettings:settings];
}
- (instancetype)initWithVideoTracks:(NSArray<AVAssetTrack *> *)tracks videoSettings:(NSDictionary *)settings {
    if(![tracks isKindOfClass:NSArray.class] || !tracks.count || (settings && ![settings isKindOfClass:NSDictionary.class]))return nil;
    for(id track in tracks)if(![track isKindOfClass:AVAssetTrack.class] || ![[track mediaType]isEqual:AVMediaTypeVideo])return nil;
    if((self=[super init])){_videoTracks=[tracks copy];_videoSettings=[settings copy];}
    return self;
}
- (NSString *)mediaType { return AVMediaTypeVideo; }
- (AVAssetTrack *)track { return self.videoTracks.firstObject; }
- (NSDictionary *)outputSettings { return self.videoSettings; }
- (CMSampleBufferRef)copyNextSampleBuffer { return [self.mineReader mineCopySampleForOutput:(id)self]; }
@end

@implementation AVAssetReaderAudioMixOutput
+ (instancetype)assetReaderAudioMixOutputWithAudioTracks:(NSArray<AVAssetTrack *> *)tracks audioSettings:(NSDictionary *)settings {
    return [[self alloc]initWithAudioTracks:tracks audioSettings:settings];
}
- (instancetype)initWithAudioTracks:(NSArray<AVAssetTrack *> *)tracks audioSettings:(NSDictionary *)settings {
    if(![tracks isKindOfClass:NSArray.class] || !tracks.count || (settings && ![settings isKindOfClass:NSDictionary.class]))return nil;
    for(id track in tracks)if(![track isKindOfClass:AVAssetTrack.class] || ![[track mediaType]isEqual:AVMediaTypeAudio])return nil;
    if((self=[super init])){_audioTracks=[tracks copy];_audioSettings=[settings copy];}return self;
}
- (AVAssetTrack *)track{return self.audioTracks.firstObject;}
- (NSDictionary *)outputSettings{return self.audioSettings;}
- (NSString *)mediaType{return AVMediaTypeAudio;}
- (CMSampleBufferRef)copyNextSampleBuffer{return [self.mineReader mineCopySampleForOutput:(id)self];}
@end

static BOOL textTrackOutput(AVAssetReaderTrackOutput *output) {
    NSString *type=output.track.mediaType;
    return [type isEqual:AVMediaTypeSubtitle] || [type isEqual:AVMediaTypeText];
}
static BOOL storedTrackOutput(AVAssetReaderOutput *output) {
    if(![output isKindOfClass:AVAssetReaderTrackOutput.class])return NO;
    AVAssetReaderTrackOutput *trackOutput=(id)output;
    if(trackOutput.outputSettings)return NO;
    AVAssetTrack *track=trackOutput.track;
    return [track.mediaType isEqual:AVMediaTypeAudio] || [track.mediaType isEqual:AVMediaTypeVideo];
}
static BOOL p010Output(OSType format) {
    return format==kCVPixelFormatType_420YpCbCr10BiPlanarVideoRange ||
           format==kCVPixelFormatType_420YpCbCr10BiPlanarFullRange;
}
static BOOL packedProResOutput(OSType format) {
    return format==kCVPixelFormatType_4444AYpCbCr16 || format==kCVPixelFormatType_422YpCbCr16;
}

static BOOL supportedOutput(AVAssetReaderOutput *base) {
    if ([base isKindOfClass:AVAssetReaderSampleReferenceOutput.class]) {
        AVAssetReaderSampleReferenceOutput *reference = (id)base;
        return [reference.track.asset isKindOfClass:AVURLAsset.class] && !reference.supportsRandomAccess;
    } else if([base isKindOfClass:AVAssetReaderAudioMixOutput.class]) {
        AVAssetReaderAudioMixOutput *audio=(id)base;
        if(!audio.audioTracks.count || !mineAVAudioSettingsSupported(audio.audioSettings))return NO;
        AVAsset *asset=audio.audioTracks.firstObject.asset;
        for(AVAssetTrack *track in audio.audioTracks)if(track.asset!=asset || ![track.mediaType isEqual:AVMediaTypeAudio])return NO;
        return !audio.audioMix || [audio.audioMix isKindOfClass:AVAudioMix.class];
    }else if([base isKindOfClass:AVAssetReaderVideoCompositionOutput.class]) {
        AVAssetReaderVideoCompositionOutput *composition=(id)base;
        if(composition.videoComposition){
            if(![composition.videoComposition isKindOfClass:AVVideoComposition.class])return NO;
            AVAsset *asset=composition.videoTracks.firstObject.asset;
            for(AVAssetTrack *track in composition.videoTracks)if(track.asset!=asset)return NO;
            NSDictionary *settings=composition.videoSettings;
            if(!settings.count)return YES;
            NSNumber *format=settings[(id)kCVPixelBufferPixelFormatTypeKey];
            if(![format isKindOfClass:NSNumber.class] || (format.unsignedIntValue!=kCVPixelFormatType_32BGRA && format.unsignedIntValue!=kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange))return NO;
        }else if(composition.videoTracks.count!=1)return NO;
    }else if(![base isKindOfClass:AVAssetReaderTrackOutput.class])return NO;
    AVAssetReaderTrackOutput *output=(id)base;
    if(storedTrackOutput(base))
        return [output.track.asset isKindOfClass:AVURLAsset.class];
    if([output.track.mediaType isEqual:AVMediaTypeAudio])return output.outputSettings && mineAVAudioSettingsSupported(output.outputSettings);
    if(textTrackOutput(output))return !output.outputSettings.count && !output.supportsRandomAccess;
    if(![output.track.mediaType isEqualToString:AVMediaTypeVideo])return NO;
    NSDictionary *settings=output.outputSettings;
    NSNumber *format=settings[(id)kCVPixelBufferPixelFormatTypeKey];
    if(![format isKindOfClass:NSNumber.class])return NO;
    OSType pixelFormat=format.unsignedIntValue;
    BOOL p010=p010Output(pixelFormat), fullNV12=pixelFormat==kCVPixelFormatType_420YpCbCr8BiPlanarFullRange;
    BOOL p210=pixelFormat==kCVPixelFormatType_422YpCbCr10BiPlanarVideoRange;
    BOOL packedProRes=packedProResOutput(pixelFormat);
    BOOL nv12=fullNV12 || pixelFormat==kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange;
    if(!p010 && !p210 && !packedProRes && !nv12 &&
       pixelFormat!=kCVPixelFormatType_420YpCbCr8Planar && pixelFormat!=kCVPixelFormatType_32BGRA)return NO;
    if((p010 || p210 || packedProRes || fullNV12) && (![output.track.asset isKindOfClass:AVURLAsset.class] ||
                [base isKindOfClass:AVAssetReaderVideoCompositionOutput.class]))return NO;
    if(packedProRes) {
        CMFormatDescriptionRef source=(__bridge CMFormatDescriptionRef)output.track.formatDescriptions.firstObject;
        if(!source || mine_prores_profile(CMFormatDescriptionGetMediaSubType(source))<0)return NO;
    }
    for(id key in settings) {
        if([key isEqual:(id)kCVPixelBufferPixelFormatTypeKey])continue;
        if([key isEqual:(id)kCVPixelBufferMetalCompatibilityKey]) {
            id value=settings[key];
            if(![value isKindOfClass:NSNumber.class] || ([value boolValue] && !nv12 && !p010))return NO;
        }else if([key isEqual:(id)kCVPixelBufferOpenGLCompatibilityKey]) {
            id value=settings[key];
            if(![value isKindOfClass:NSNumber.class]||[value boolValue])return NO;
        } else return NO;
    }
    return YES;
}

static BOOL wireRange(CMTimeRange time,mine_reader_range *wire) {
    if(!CMTIME_IS_VALID(time.start)||time.start.timescale<=0||time.start.value<0||time.start.epoch||
       !CMTIME_IS_VALID(time.duration)||time.duration.epoch)return NO;
    if(time.start.flags&kCMTimeFlags_ImpliedValueFlagsMask)return NO;
    wire->start=(mine_reader_time){time.start.value,time.start.timescale,1};
    if(time.duration.flags&kCMTimeFlags_PositiveInfinity) {
        wire->end=(mine_reader_time){0};
        return YES;
    }
    if((time.duration.flags&kCMTimeFlags_ImpliedValueFlagsMask)||time.duration.value<0||time.duration.timescale<=0)
        return NO;
    CMTime end=CMTimeRangeGetEnd(time);
    if(!CMTIME_IS_VALID(end)||(end.flags&kCMTimeFlags_ImpliedValueFlagsMask)||end.timescale<=0)return NO;
    wire->end=(mine_reader_time){end.value,end.timescale,1};
    return YES;
}

@implementation AVAssetReader {
    AVAssetReaderTrackOutput *_output;
    AVAssetReaderStatus _status;
    NSError *_error;
    CMTimeRange _timeRange;
    void *_native;
    void *_text;
    MineAVSampleTable *_referenceTable;
    uint32_t _referenceIndex, _referenceLimit;
    NSArray<NSValue *> *_storedRanges;
    MineAVAudioReader *_audioReader;
    id<MineVideoSampleReader> _compositionReader;
    NSDictionary *_pixelAttachments;
}
+ (instancetype)assetReaderWithAsset:(AVAsset *)asset error:(NSError **)error {
    return [[self alloc] initWithAsset:asset error:error];
}
- (instancetype)initWithAsset:(AVAsset *)asset error:(NSError **)error {
    if(error)*error=nil;
    if(![asset isKindOfClass:AVComposition.class] && (![asset isKindOfClass:AVURLAsset.class]||![(AVURLAsset *)asset URL].isFileURL)) {
        if(error)*error=readerError(MINE_READER_UNSUPPORTED);
        return nil;
    }
    if((self=[super init])) {
        _asset=asset;
        _timeRange=CMTimeRangeMake(kCMTimeZero,kCMTimePositiveInfinity);
    }
    return self;
}
- (void)dealloc {
    if(_native)mine_host_asset_reader_close(_native);
    if(_text)mine_host_asset_reader_text_close(_text);
}
- (AVAssetReaderStatus)status { @synchronized(self) { return _status; } }
- (NSError *)error { @synchronized(self) { return _error; } }
- (NSArray *)outputs { @synchronized(self) { return _output?@[_output]:@[]; } }
- (CMTimeRange)timeRange { @synchronized(self) { return _timeRange; } }
- (void)setTimeRange:(CMTimeRange)timeRange {
    @synchronized(self) {
        if(_status!=AVAssetReaderStatusUnknown)
            readerRaise(@"Set the time range before starting the reader.");
        _timeRange=timeRange;
    }
}
- (BOOL)canAddOutput:(AVAssetReaderOutput *)output {
    @synchronized(self) {
        return _status==AVAssetReaderStatusUnknown&&!_output&&!output.mineReader&&
            supportedOutput(output)&&((AVAssetReaderTrackOutput *)output).track.asset==_asset;
    }
}
- (void)addOutput:(AVAssetReaderOutput *)output {
    @synchronized(self) {
        if(![self canAddOutput:output])
            readerRaise(@"The reader cannot add this output.");
        _output=(AVAssetReaderTrackOutput *)output;
        output.mineReader=self;
    }
}
- (void)mineFail:(int32_t)status {
    _error=readerError(status);
    _status=AVAssetReaderStatusFailed;
    if(_native)mine_host_asset_reader_close(_native);
    _native=NULL;
    if(_text)mine_host_asset_reader_text_close(_text);
    _text=NULL;
    _audioReader=nil;
    _compositionReader=nil;
    _referenceTable=nil;
    _storedRanges=nil;
}
- (void)minePositionStoredRanges {
    _referenceIndex=UINT32_MAX;
    _referenceLimit=0;
    for(NSValue *value in _storedRanges) {
        uint32_t first,limit;
        mineAVSampleReferenceBounds(_referenceTable,value.CMTimeRangeValue,&first,&limit);
        if(first<limit) {
            _referenceIndex=MIN(_referenceIndex,first);
            _referenceLimit=MAX(_referenceLimit,limit);
        }
    }
}
- (BOOL)mineStartSurfaceReader {
    NSError *error=nil;
    _compositionReader=[[MineAVSurfaceReader alloc]initWithTrack:_output.track settings:_output.outputSettings error:&error];
    if(!_compositionReader || ![_compositionReader setTimeRanges:@[[NSValue valueWithCMTimeRange:_timeRange]] error:&error]){
        _error=error;_status=AVAssetReaderStatusFailed;_compositionReader=nil;return NO;
    }
    _status=AVAssetReaderStatusReading;return YES;
}
- (BOOL)startReading {
    @synchronized(self) {
        if(_status!=AVAssetReaderStatusUnknown)return NO;
        mine_reader_range range;
        if(!_output||!supportedOutput(_output)||!wireRange(_timeRange,&range)) {
            [self mineFail:MINE_READER_UNSUPPORTED];
            return NO;
        }
        BOOL reference=[_output isKindOfClass:AVAssetReaderSampleReferenceOutput.class];
        BOOL stored=storedTrackOutput(_output);
        if(reference || stored) {
            _referenceTable = _output.track.mineSampleTable;
            if (!_referenceTable) {
                [self mineFail:MINE_READER_UNSUPPORTED];
                return NO;
            }
            if(stored) {
                _storedRanges=@[[NSValue valueWithCMTimeRange:_timeRange]];
                [self minePositionStoredRanges];
            } else mineAVSampleReferenceBounds(_referenceTable, _timeRange, &_referenceIndex, &_referenceLimit);
            _status = AVAssetReaderStatusReading;
            return YES;
        }
        if([_output isKindOfClass:AVAssetReaderVideoCompositionOutput.class] &&
           [(AVAssetReaderVideoCompositionOutput *)_output videoComposition]){
            AVAssetReaderVideoCompositionOutput *video=(id)_output;
            NSError *error=nil;
            _compositionReader=(id)[[MineAVVideoReader alloc]initWithComposition:video.videoComposition tracks:video.videoTracks
                nv12:[video.videoSettings[(id)kCVPixelBufferPixelFormatTypeKey]unsignedIntValue]==kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange error:&error];
            if(!_compositionReader || ![_compositionReader setTimeRanges:@[[NSValue valueWithCMTimeRange:_timeRange]] error:&error]){
                _error=error;_status=AVAssetReaderStatusFailed;_compositionReader=nil;return NO;
            }
            _status=AVAssetReaderStatusReading;return YES;
        }
        if (textTrackOutput(_output)) {
            if (![_asset isKindOfClass:AVURLAsset.class]) {
                [self mineFail:MINE_READER_UNSUPPORTED];
                return NO;
            }
            int fd=openAsset((AVURLAsset *)_asset);
            int32_t status=fd<0 ? MINE_READER_IO : mine_host_asset_reader_text_open(fd,_output.track.mineStreamIndex,&_text);
            if (fd>=0)close(fd);
            if (status) { [self mineFail:status];return NO; }
            _status=AVAssetReaderStatusReading;
            return YES;
        }
        if([_asset isKindOfClass:AVComposition.class] && ![_output.mediaType isEqual:AVMediaTypeAudio]) {
            NSArray *tracks=[_output isKindOfClass:AVAssetReaderAudioMixOutput.class]?[(AVAssetReaderAudioMixOutput *)_output audioTracks]:@[_output.track];
            AVAudioMix *mix=[_output isKindOfClass:AVAssetReaderAudioMixOutput.class]?[(AVAssetReaderAudioMixOutput *)_output audioMix]:nil;
            NSError *error=nil;
            _compositionReader=(id)[[MineAVCompositionReader alloc]initWithTracks:tracks settings:_output.outputSettings audioMix:mix error:&error];
            if(!_compositionReader || ![_compositionReader setTimeRanges:@[[NSValue valueWithCMTimeRange:_timeRange]]error:&error]) {
                _error=error;_status=AVAssetReaderStatusFailed;_compositionReader=nil;return NO;
            }
            _status=AVAssetReaderStatusReading;return YES;
        }
        if([_output.mediaType isEqual:AVMediaTypeAudio]) {
            NSArray *tracks=[_output isKindOfClass:AVAssetReaderAudioMixOutput.class]?[(AVAssetReaderAudioMixOutput *)_output audioTracks]:@[_output.track];
            AVAudioMix *mix=[_output isKindOfClass:AVAssetReaderAudioMixOutput.class]?[(AVAssetReaderAudioMixOutput *)_output audioMix]:nil;
            NSError *error=nil;
            _audioReader=[[MineAVAudioReader alloc]initWithAsset:_asset tracks:tracks settings:_output.outputSettings audioMix:mix error:&error];
            if(!_audioReader || ![_audioReader setTimeRanges:@[[NSValue valueWithCMTimeRange:_timeRange]]error:&error]) {
                _error=error;_status=AVAssetReaderStatusFailed;_audioReader=nil;return NO;
            }
            _status=AVAssetReaderStatusReading;return YES;
        }
        OSType pixelFormat=[_output.outputSettings[(id)kCVPixelBufferPixelFormatTypeKey]unsignedIntValue];
        if(p010Output(pixelFormat) || pixelFormat==kCVPixelFormatType_420YpCbCr8BiPlanarFullRange ||
           [_output.outputSettings[(id)kCVPixelBufferMetalCompatibilityKey]boolValue])
            return [self mineStartSurfaceReader];
        int fd=openAsset((AVURLAsset *)_asset);
        BOOL packedProRes=packedProResOutput(pixelFormat);
        int32_t status=MINE_READER_IO;
        if(fd>=0) {
            status=packedProRes?mine_host_asset_reader_open_packed_prores(fd,_output.track.mineStreamIndex,pixelFormat,&_native):
                mine_host_asset_reader_open(fd,_output.track.mineStreamIndex,&_native);
        }
        if(fd>=0)close(fd);
        if(status==MINE_READER_UNSUPPORTED && pixelFormat==kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange)
            return [self mineStartSurfaceReader];
        if(!status)status=mine_host_asset_reader_ranges(_native,&range,1);
        if(status) {
            [self mineFail:status];
            return NO;
        }
        if(packedProRes || pixelFormat==kCVPixelFormatType_422YpCbCr10BiPlanarVideoRange) {
            CMFormatDescriptionRef format=(__bridge CMFormatDescriptionRef)_output.track.formatDescriptions.firstObject;
            NSMutableDictionary *attachments=[NSMutableDictionary dictionary];
            for (id key in @[(__bridge id)kCMFormatDescriptionExtension_ColorPrimaries,
                             (__bridge id)kCMFormatDescriptionExtension_TransferFunction,
                             (__bridge id)kCMFormatDescriptionExtension_YCbCrMatrix]) {
                CFTypeRef value=CMFormatDescriptionGetExtension(format,(__bridge CFStringRef)key);
                if(value)attachments[key]=(__bridge id)value;
            }
            attachments[(__bridge id)kCMFormatDescriptionExtension_FullRangeVideo]=(__bridge id)kCFBooleanFalse;
            _pixelAttachments=[attachments copy];
        }
        _status=AVAssetReaderStatusReading;
        return YES;
    }
}
- (void)cancelReading {
    @synchronized(self) {
        if(_status!=AVAssetReaderStatusUnknown&&_status!=AVAssetReaderStatusReading)return;
        _status=AVAssetReaderStatusCancelled;
        if(_native)mine_host_asset_reader_close(_native);
        _native=NULL;
        if(_text)mine_host_asset_reader_text_close(_text);
        _text=NULL;
        _audioReader=nil;
        _compositionReader=nil;
        _referenceTable=nil;
        _storedRanges=nil;
    }
}
- (CMSampleBufferRef)mineCopyNextTextSample {
    for (;;) {
        mine_reader_text_packet packet={0};
        int32_t status=mine_host_asset_reader_text_next(_text,&packet);
        if (status==MINE_READER_END) {
            _status=AVAssetReaderStatusCompleted;
            _output.mineExhausted=YES;
            mine_host_asset_reader_text_close(_text);
            _text=NULL;
            return NULL;
        }
        if (status) { [self mineFail:status];return NULL; }
        CMTimeRange packetRange=CMTimeRangeMake(readerTime(packet.start),readerTime(packet.duration));
        CMTimeRange overlap=CMTimeRangeGetIntersection(_timeRange,packetRange);
        if (!CMTIME_IS_VALID(overlap.duration) || !overlap.duration.value)continue;

        CMBlockBufferRef data=NULL;
        CMFormatDescriptionRef format=NULL;
        CMSampleBufferRef sample=NULL;
        size_t length=packet.length;
        OSStatus media=CMBlockBufferCreateWithMemoryBlock(NULL,NULL,length,NULL,NULL,0,length,kCMBlockBufferAssureMemoryNowFlag,&data);
        if (!media)media=CMBlockBufferReplaceDataBytes(packet.bytes,data,0,length);
        if (!media)media=CMFormatDescriptionCreate(NULL,'sbtl',packet.format,NULL,&format);
        CMSampleTimingInfo timing={overlap.duration,overlap.start,kCMTimeInvalid};
        if (!media)media=CMSampleBufferCreateReady(NULL,data,format,1,1,&timing,1,&length,&sample);
        CFRelease(data);
        CFRelease(format);
        if (media) [self mineFail:MINE_READER_MEMORY];
        return sample;
    }
}
- (CMSampleBufferRef)mineCopyReferenceForOutput:(AVAssetReaderSampleReferenceOutput *)output {
    @synchronized (self) {
        if ((id)output != _output || _status != AVAssetReaderStatusReading || !_referenceTable) return NULL;
        CMSampleBufferRef sample = NULL;
        OSStatus status = mineAVSampleReferenceNext(_referenceTable, _timeRange, &_referenceIndex, _referenceLimit, &sample);
        if (status) [self mineFail:status == kCMSampleBufferError_AllocationFailed ? MINE_READER_MEMORY : MINE_READER_IO];
        else if (!sample) {
            _status = AVAssetReaderStatusCompleted;
            output.mineExhausted = YES;
            _referenceTable = nil;
        }
        return sample;
    }
}
- (CMSampleBufferRef)mineCopySampleForOutput:(AVAssetReaderTrackOutput *)output {
    @synchronized(self) {
        if (output==_output && _status==AVAssetReaderStatusReading && _text)return [self mineCopyNextTextSample];
        if(output==_output && _status==AVAssetReaderStatusReading && _storedRanges && !output.mineExhausted) {
            CMSampleBufferRef sample=NULL;
            OSStatus status=mineAVStoredSampleNext(_referenceTable,_storedRanges,&_referenceIndex,_referenceLimit,&sample);
            if(status) {
                [self mineFail:status==kCMSampleBufferError_AllocationFailed?MINE_READER_MEMORY:MINE_READER_IO];
                return NULL;
            }
            if(sample)return sample;
            output.mineExhausted=YES;
            if(!output.supportsRandomAccess || output.mineFinal) {
                _status=AVAssetReaderStatusCompleted;
                _referenceTable=nil;
                _storedRanges=nil;
            }
            return NULL;
        }
        if(output==_output && _status==AVAssetReaderStatusReading && _compositionReader && !output.mineExhausted) {
            CMSampleBufferRef sample=[_compositionReader copyNextSampleBuffer];
            if(!sample) {
                if(_compositionReader.error){_error=_compositionReader.error;_status=AVAssetReaderStatusFailed;_compositionReader=nil;}
                else {output.mineExhausted=YES;if(!output.supportsRandomAccess || output.mineFinal)_status=AVAssetReaderStatusCompleted;}
            }
            return sample;
        }
        if(output==_output && _status==AVAssetReaderStatusReading && _audioReader && !output.mineExhausted) {
            CMSampleBufferRef sample=[_audioReader copyNextSampleBuffer];
            if(!sample) {
                if(_audioReader.error){_error=_audioReader.error;_status=AVAssetReaderStatusFailed;_audioReader=nil;}
                else {output.mineExhausted=YES;if(!output.supportsRandomAccess || output.mineFinal)_status=AVAssetReaderStatusCompleted;}
            }
            return sample;
        }
        if(output!=_output||_status!=AVAssetReaderStatusReading||!_native||output.mineExhausted)return NULL;
        mine_reader_frame frame;
        int32_t status=mine_host_asset_reader_next(_native,&frame);
        if(status==MINE_READER_END) {
            output.mineExhausted=YES;
            if(!output.supportsRandomAccess||output.mineFinal)_status=AVAssetReaderStatusCompleted;
            return NULL;
        }
        if(status) {
            [self mineFail:status];
            return NULL;
        }
        CVPixelBufferRef image=NULL;
        OSType pixelFormat=[output.outputSettings[(id)kCVPixelBufferPixelFormatTypeKey]unsignedIntValue];
        if(CVPixelBufferCreate(NULL,frame.width,frame.height,pixelFormat,NULL,&image)||
           CVPixelBufferLockBaseAddress(image,0)) {
            if(image)CVPixelBufferRelease(image);
            [self mineFail:MINE_READER_MEMORY];
            return NULL;
        }
        mine_reader_plane planes[3]={0};
        size_t count=CVPixelBufferGetPlaneCount(image);
        if(count) {
            for(size_t p=0;p<count;++p) {
                planes[p].data=CVPixelBufferGetBaseAddressOfPlane(image,p);
                planes[p].stride=CVPixelBufferGetBytesPerRowOfPlane(image,p);
                planes[p].capacity=planes[p].stride*CVPixelBufferGetHeightOfPlane(image,p);
            }
        } else {
            size_t stride=CVPixelBufferGetBytesPerRow(image);
            planes[0]=(mine_reader_plane){CVPixelBufferGetBaseAddress(image),stride,stride*frame.height};
        }
        status=pixelFormat==kCVPixelFormatType_420YpCbCr8Planar?mine_host_asset_reader_copy(_native,planes):
            mine_host_asset_reader_copy_image(_native,pixelFormat,planes);
        CVPixelBufferUnlockBaseAddress(image,0);
        if(status) {
            CVPixelBufferRelease(image);
            [self mineFail:status];
            return NULL;
        }
        CMVideoFormatDescriptionRef format=NULL;
        CMSampleBufferRef sample=NULL;
        CMSampleTimingInfo timing={readerTime(frame.duration),readerTime(frame.pts),kCMTimeInvalid};
        if(_pixelAttachments)CVBufferSetAttachments(image,(__bridge CFDictionaryRef)_pixelAttachments,kCVAttachmentMode_ShouldPropagate);
        OSStatus media=CMVideoFormatDescriptionCreateForImageBuffer(NULL,image,&format);
        if(!media)media=CMSampleBufferCreateReadyWithImageBuffer(NULL,image,format,&timing,&sample);
        if(format)CFRelease(format);
        CVPixelBufferRelease(image);
        if(media)[self mineFail:MINE_READER_MEMORY];
        return sample;
    }
}
- (void)mineReset:(AVAssetReaderTrackOutput *)output ranges:(NSArray<NSValue *> *)ranges {
    @synchronized(self) {
        BOOL stored=output==_output && storedTrackOutput(output);
        if(stored && (_status==AVAssetReaderStatusFailed || _status==AVAssetReaderStatusCancelled))return;
        if(output!=_output||_status!=AVAssetReaderStatusReading||(!_native && !_audioReader && !_compositionReader && !_storedRanges))
            readerRaise(@"This reader is not available for range resets.");
        if(![ranges isKindOfClass:NSArray.class]||ranges.count>UINT32_MAX)
            readerRaise(@"Invalid media time ranges.");
        if(stored) {
            if(!output.mineExhausted)readerRaise(@"Read all media data before resetting the output.");
            CMTime priorStart=kCMTimeInvalid,priorEnd=kCMTimeInvalid;
            for(NSValue *value in ranges) {
                mine_reader_range wire;
                if(![value isKindOfClass:NSValue.class] || strcmp(value.objCType,@encode(CMTimeRange)) ||
                   !wireRange(value.CMTimeRangeValue,&wire))readerRaise(@"Invalid media time ranges.");
                CMTimeRange range=value.CMTimeRangeValue;
                if(CMTIME_IS_VALID(priorStart) &&
                   (CMTimeCompare(range.start,priorStart)<=0 || CMTimeCompare(range.start,priorEnd)<0))
                    readerRaise(@"Media time ranges must strictly increase without overlap.");
                priorStart=range.start;
                priorEnd=CMTimeRangeGetEnd(range);
            }
            _storedRanges=[ranges copy];
            output.mineExhausted=NO;
            [self minePositionStoredRanges];
            return;
        }
        mine_reader_range *wire=ranges.count?calloc(ranges.count,sizeof(*wire)):NULL;
        if(ranges.count&&!wire) {
            [self mineFail:MINE_READER_MEMORY];
            return;
        }
        BOOL valid=YES;
        for(NSUInteger i=0;i<ranges.count;i++) {
            NSValue *value=ranges[i];
            if(![value isKindOfClass:NSValue.class]||strcmp(value.objCType,@encode(CMTimeRange))||
               !wireRange(value.CMTimeRangeValue,&wire[i])) { valid=NO;break; }
        }
        if(!valid) {
            free(wire);
            readerRaise(@"Invalid media time ranges.");
        }
        if(_compositionReader) {
            free(wire);NSError *error=nil;
            if(![_compositionReader setTimeRanges:ranges error:&error]){_error=error;_status=AVAssetReaderStatusFailed;_compositionReader=nil;}
            else output.mineExhausted=NO;
            return;
        }
        if(_audioReader) {
            free(wire);NSError *error=nil;
            if(![_audioReader setTimeRanges:ranges error:&error]){_error=error;_status=AVAssetReaderStatusFailed;_audioReader=nil;}
            else output.mineExhausted=NO;
            return;
        }
        int32_t status=mine_host_asset_reader_ranges(_native,wire,(uint32_t)ranges.count);
        free(wire);
        if(status)[self mineFail:status];
        else output.mineExhausted=NO;
    }
}
- (void)mineFinalize:(AVAssetReaderOutput *)output {
    @synchronized(self) {
        if(output==_output&&output.mineExhausted&&_status==AVAssetReaderStatusReading) {
            _status=AVAssetReaderStatusCompleted;
            if(_storedRanges) {
                _storedRanges=nil;
                _referenceTable=nil;
            }
        }
    }
}
@end
