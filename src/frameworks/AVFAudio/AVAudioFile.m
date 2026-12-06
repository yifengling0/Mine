/* SPDX-License-Identifier: MIT -- AVFAudio file access over the Mine PCM file service. */
#import <AVFAudio/AVFAudio.h>
#import <AudioToolbox/AudioToolbox.h>
#import <Foundation/Foundation.h>
#include <string.h>

static BOOL reportStatus(OSStatus status, NSError **error) {
    if (error) *error = status ? [NSError errorWithDomain:NSOSStatusErrorDomain code:status userInfo:nil] : nil;
    return status == 0;
}

static AudioFileTypeID fileType(NSURL *url) {
    NSString *extension = url.pathExtension.lowercaseString;
    if ([extension isEqualToString:@"wav"] || [extension isEqualToString:@"wave"]) return kAudioFileWAVEType;
    if ([extension isEqualToString:@"caf"]) return kAudioFileCAFType;
    if ([extension isEqualToString:@"aif"] || [extension isEqualToString:@"aiff"]) return kAudioFileAIFFType;
    if ([extension isEqualToString:@"aifc"]) return kAudioFileAIFCType;
    return 0;
}

static void copyPCM(const AudioBufferList *input, AudioBufferList *output, AVAudioFormat *format,
                    AVAudioFrameCount frames, BOOL toInterleaved) {
    const size_t bytes = format.streamDescription->mBitsPerChannel / 8;
    const size_t channels = format.channelCount;
    for (size_t channel = 0; channel < channels; ++channel) {
        const char *source = input->mBuffers[toInterleaved ? channel : 0].mData;
        char *destination = output->mBuffers[toInterleaved ? 0 : channel].mData;
        for (size_t frame = 0; frame < frames; ++frame) {
            const size_t packed = (frame * channels + channel) * bytes;
            const size_t planar = frame * bytes;
            memcpy(destination + (toInterleaved ? packed : planar), source + (toInterleaved ? planar : packed), bytes);
        }
    }
}

@interface AVAudioFile ()
- (instancetype)mineInitWithURL:(NSURL *)url fileFormat:(AVAudioFormat *)fileFormat writing:(BOOL)writing
                    commonFormat:(AVAudioCommonFormat)format interleaved:(BOOL)interleaved error:(NSError **)error;
@end

@implementation AVAudioFile {
    ExtAudioFileRef _file;
    AVAudioFormat *_clientFormat;
    AVAudioPCMBuffer *_scratch;
    BOOL _writing;
}
- (instancetype)initForReading:(NSURL *)url error:(NSError **)error {
    return [self initForReading:url commonFormat:AVAudioPCMFormatFloat32 interleaved:NO error:error];
}
- (instancetype)initForReading:(NSURL *)url commonFormat:(AVAudioCommonFormat)format
                   interleaved:(BOOL)interleaved error:(NSError **)error {
    return [self mineInitWithURL:url fileFormat:nil writing:NO commonFormat:format interleaved:interleaved error:error];
}
- (instancetype)initForWriting:(NSURL *)url settings:(NSDictionary *)settings error:(NSError **)error {
    return [self initForWriting:url settings:settings commonFormat:AVAudioPCMFormatFloat32 interleaved:NO error:error];
}
- (instancetype)initForWriting:(NSURL *)url settings:(NSDictionary *)settings
                  commonFormat:(AVAudioCommonFormat)format interleaved:(BOOL)interleaved error:(NSError **)error {
    AVAudioFormat *fileFormat = [[[AVAudioFormat alloc] initWithSettings:settings] autorelease];
    return [self mineInitWithURL:url fileFormat:fileFormat writing:YES commonFormat:format interleaved:interleaved error:error];
}
- (instancetype)mineInitWithURL:(NSURL *)url fileFormat:(AVAudioFormat *)fileFormat writing:(BOOL)writing
                    commonFormat:(AVAudioCommonFormat)format interleaved:(BOOL)interleaved error:(NSError **)error {
    if (!(self = [super init])) return nil;
    OSStatus status = -50;
    if ([url isKindOfClass:NSURL.class] && url.isFileURL) {
        if (!writing) status = ExtAudioFileOpenURL((CFURLRef)url, &_file);
        else if (fileFormat.commonFormat != AVAudioOtherFormat && format >= AVAudioPCMFormatFloat32 &&
                 format <= AVAudioPCMFormatInt32) {
            AudioFileTypeID type = fileType(url);
            AVAudioFormat *packed = fileFormat.isInterleaved ? fileFormat : [[[AVAudioFormat alloc]
                initWithCommonFormat:fileFormat.commonFormat sampleRate:fileFormat.sampleRate
                channels:fileFormat.channelCount interleaved:YES] autorelease];
            if (type && packed) {
                status = ExtAudioFileCreateWithURL((CFURLRef)url, type, packed.streamDescription,
                    fileFormat.channelLayout.layout, kAudioFileFlags_EraseFile, &_file);
            } else status = kAudioFileUnsupportedFileTypeError;
        }
    }
    if (!status) {
        AudioStreamBasicDescription description;
        UInt32 size = sizeof(description);
        status = ExtAudioFileGetProperty(_file, kExtAudioFileProperty_FileDataFormat, &size, &description);
        if (!status) _fileFormat = [[AVAudioFormat alloc] initWithStreamDescription:&description];
    }
    if (!status && _fileFormat) {
        _processingFormat = [[AVAudioFormat alloc] initWithCommonFormat:format sampleRate:_fileFormat.sampleRate
            channels:_fileFormat.channelCount interleaved:interleaved];
        _clientFormat = interleaved ? [_processingFormat retain] : [[AVAudioFormat alloc]
            initWithCommonFormat:format sampleRate:_fileFormat.sampleRate channels:_fileFormat.channelCount interleaved:YES];
    }
    if (!status) {
        status = _processingFormat && _clientFormat ? ExtAudioFileSetProperty(_file, kExtAudioFileProperty_ClientDataFormat,
            sizeof(AudioStreamBasicDescription), _clientFormat.streamDescription) : kExtAudioFileError_InvalidDataFormat;
    }
    if (!reportStatus(status, error)) {
        [self release];
        return nil;
    }
    _url = [url copy];
    _writing = writing;
    return self;
}
- (void)dealloc {
    if (_file) ExtAudioFileDispose(_file);
    [_scratch release];
    [_clientFormat release];
    [_processingFormat release];
    [_fileFormat release];
    [_url release];
    [super dealloc];
}
- (AVAudioFramePosition)length {
    AVAudioFramePosition frames = 0;
    UInt32 size = sizeof(frames);
    ExtAudioFileGetProperty(_file, kExtAudioFileProperty_FileLengthFrames, &size, &frames);
    return frames;
}
- (AVAudioFramePosition)framePosition {
    AVAudioFramePosition frame = 0;
    ExtAudioFileTell(_file, &frame);
    return frame;
}
- (void)setFramePosition:(AVAudioFramePosition)frame {
    if (ExtAudioFileSeek(_file, frame))
        [NSException raise:NSInvalidArgumentException format:@"Invalid audio file frame position %lld", (long long)frame];
}
- (AVAudioPCMBuffer *)mineScratchForFrames:(AVAudioFrameCount)frames {
    if (!_scratch || frames > _scratch.frameCapacity) {
        AVAudioPCMBuffer *buffer = [[AVAudioPCMBuffer alloc] initWithPCMFormat:_clientFormat frameCapacity:frames];
        if (!buffer) return nil;
        [_scratch release];
        _scratch = buffer;
    }
    return _scratch;
}
- (BOOL)readIntoBuffer:(AVAudioPCMBuffer *)buffer error:(NSError **)error {
    return [self readIntoBuffer:buffer frameCount:buffer.frameCapacity error:error];
}
- (BOOL)readIntoBuffer:(AVAudioPCMBuffer *)buffer frameCount:(AVAudioFrameCount)frames error:(NSError **)error {
    if (_writing) return reportStatus(kAudioFilePermissionsError, error);
    if (![buffer isKindOfClass:AVAudioPCMBuffer.class] || ![buffer.format isEqual:_processingFormat] ||
        frames > buffer.frameCapacity) return reportStatus(-50, error);
    if (!frames) {
        buffer.frameLength = 0;
        return reportStatus(0, error);
    }
    AVAudioPCMBuffer *target = _processingFormat.isInterleaved ? buffer : [self mineScratchForFrames:frames];
    if (!target) return reportStatus(-108, error);
    AudioBufferList *data = target.mutableAudioBufferList;
    OSStatus status = ExtAudioFileRead(_file, &frames, data);
    if (status) return reportStatus(status, error);
    if (target != buffer) copyPCM(data, buffer.mutableAudioBufferList, _processingFormat, frames, NO);
    buffer.frameLength = frames;
    return reportStatus(0, error);
}
- (BOOL)writeFromBuffer:(AVAudioPCMBuffer *)buffer error:(NSError **)error {
    if (!_writing) return reportStatus(kAudioFilePermissionsError, error);
    if (![buffer isKindOfClass:AVAudioPCMBuffer.class] || ![buffer.format isEqual:_processingFormat])
        return reportStatus(-50, error);
    AVAudioFrameCount frames = buffer.frameLength;
    if (!frames) return reportStatus(0, error);
    const AudioBufferList *data = buffer.audioBufferList;
    if (!_processingFormat.isInterleaved) {
        AVAudioPCMBuffer *target = [self mineScratchForFrames:frames];
        if (!target) return reportStatus(-108, error);
        copyPCM(data, target.mutableAudioBufferList, _processingFormat, frames, YES);
        target.frameLength = frames;
        data = target.audioBufferList;
    }
    return reportStatus(ExtAudioFileWrite(_file, frames, data), error);
}
@end
