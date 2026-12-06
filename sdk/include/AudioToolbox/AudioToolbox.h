/* SPDX-License-Identifier: MIT */
#pragma once
#include <stdint.h>
#include <AudioUnit/AudioUnit.h>
#include <AudioToolbox/AudioFile.h>
#include <AudioToolbox/AudioHardwareService.h>
#include <AudioToolbox/MusicPlayer.h>
#include <AudioToolbox/AudioUnitUtilities.h>
#include <CoreAudio/CoreAudioTypes.h>
#include <CoreFoundation/CFBase.h>
#include <CoreFoundation/CFRunLoop.h>
#include <CoreFoundation/CFString.h>
#include <CoreFoundation/CFURL.h>
typedef struct MineAUGraph *AUGraph;
typedef SInt32 AUNode;
typedef struct MineAudioConverter *AudioConverterRef;
typedef struct AudioClassDescription {
    UInt32 mType;
    UInt32 mSubType;
    UInt32 mManufacturer;
} AudioClassDescription;
typedef struct MineExtAudioFile *ExtAudioFileRef;
typedef struct MineAudioQueue *AudioQueueRef;
typedef struct AudioQueueBuffer {
    const UInt32 mAudioDataBytesCapacity;
    void *const mAudioData;
    UInt32 mAudioDataByteSize;
    void *mUserData;
    const UInt32 mPacketDescriptionCapacity;
    AudioStreamPacketDescription *const mPacketDescriptions;
    UInt32 mPacketDescriptionCount;
} AudioQueueBuffer, *AudioQueueBufferRef;
extern const CFStringRef kAudioComponentInstanceInvalidationNotification;
typedef UInt32 ExtAudioFilePropertyID, AudioQueuePropertyID, AudioQueueParameterID;
typedef float AudioQueueParameterValue;
typedef void (*AudioQueueOutputCallback)(void *, AudioQueueRef, AudioQueueBufferRef);
typedef void (*AudioQueuePropertyListenerProc)(void *, AudioQueueRef, AudioQueuePropertyID);
typedef uint32_t AudioFormatPropertyID, AudioConverterPropertyID;
enum {
    kExtAudioFileProperty_FileDataFormat='ffmt', kExtAudioFileProperty_FileChannelLayout='fclo',
    kExtAudioFileProperty_ClientDataFormat='cfmt', kExtAudioFileProperty_AudioConverter='acnv',
    kExtAudioFileProperty_AudioFile='afil', kExtAudioFileProperty_FileMaxPacketSize='fmps',
    kExtAudioFileProperty_ClientMaxPacketSize='cmps', kExtAudioFileProperty_FileLengthFrames='#frm',
    kExtAudioFileProperty_PacketTable='xpti',
    kExtAudioFileError_InvalidProperty=-66561, kExtAudioFileError_InvalidPropertySize=-66562,
    kExtAudioFileError_NonPCMClientFormat=-66563, kExtAudioFileError_InvalidDataFormat=-66566,
    kExtAudioFileError_InvalidSeek=-66568,
};
typedef OSStatus (*AudioConverterComplexInputDataProc)(AudioConverterRef,UInt32 *,AudioBufferList *,AudioStreamPacketDescription **,void *);
enum {
    kAudioFormatProperty_FormatInfo='fmti', kAudioFormatProperty_ChannelLayoutForTag='cmpl',
    kAudioFormatProperty_ChannelLayoutForBitmap='cmpb', kAudioConverterCurrentInputStreamDescription='acid',
    kAudioConverterCurrentOutputStreamDescription='acod', kAudioConverterPropertyMaximumOutputPacketSize='xops',
    kAudioConverterErr_FormatNotSupported='fmt?', kAudioConverterErr_PropertyNotSupported='prop',
    kAudioConverterErr_InvalidInputSize='insz', kAudioConverterErr_InvalidOutputSize='otsz',
    kAudioFormatBadPropertySizeError='!siz', kAudioFormatBadSpecifierSizeError='!spc'
};
enum {
    kAudioQueueProperty_IsRunning = 'aqrn', kAudioQueueProperty_StreamDescription = 'aqft',
    kAudioQueueProperty_CurrentDevice = 'aqcd', kAudioQueueDeviceProperty_SampleRate = 'aqsr',
    kAudioQueueDeviceProperty_NumberChannels = 'aqdc', kAudioQueueParam_Volume = 1,
    kAudioQueueErr_InvalidBuffer = -66687, kAudioQueueErr_BufferEmpty = -66686,
    kAudioQueueErr_DisposalPending = -66685, kAudioQueueErr_InvalidProperty = -66684,
    kAudioQueueErr_InvalidPropertySize = -66683, kAudioQueueErr_InvalidParameter = -66682,
    kAudioQueueErr_CannotStart = -66681, kAudioQueueErr_InvalidDevice = -66680,
    kAudioQueueErr_BufferInQueue = -66679, kAudioQueueErr_InvalidRunState = -66678,
    kAudioQueueErr_InvalidPropertyValue = -66675, kAudioQueueErr_BufferEnqueuedTwice = -66666,
    kAudioQueueErr_EnqueueDuringReset = -66632
};
#ifdef __cplusplus
extern "C" {
#endif
OSStatus AudioFormatGetPropertyInfo(AudioFormatPropertyID,UInt32,const void *,UInt32 *);
OSStatus AudioFormatGetProperty(AudioFormatPropertyID,UInt32,const void *,UInt32 *,void *);
OSStatus AudioConverterNew(const AudioStreamBasicDescription *,const AudioStreamBasicDescription *,AudioConverterRef *);
OSStatus AudioConverterNewSpecific(const AudioStreamBasicDescription *, const AudioStreamBasicDescription *,
                                   UInt32, const AudioClassDescription *, AudioConverterRef *);
OSStatus AudioConverterDispose(AudioConverterRef);
OSStatus AudioConverterReset(AudioConverterRef);
OSStatus AudioConverterGetPropertyInfo(AudioConverterRef,AudioConverterPropertyID,UInt32 *,Boolean *);
OSStatus AudioConverterGetProperty(AudioConverterRef,AudioConverterPropertyID,UInt32 *,void *);
OSStatus AudioConverterSetProperty(AudioConverterRef,AudioConverterPropertyID,UInt32,const void *);
OSStatus AudioConverterFillComplexBuffer(AudioConverterRef,AudioConverterComplexInputDataProc,void *,UInt32 *,AudioBufferList *,AudioStreamPacketDescription *);
OSStatus AudioConverterConvertComplexBuffer(AudioConverterRef,UInt32,const AudioBufferList *,AudioBufferList *);
OSStatus AudioConverterConvertBuffer(AudioConverterRef, UInt32 inputSize, const void *input,
                                    UInt32 *outputSize, void *output);
OSStatus ExtAudioFileOpenURL(CFURLRef,ExtAudioFileRef *);
OSStatus ExtAudioFileCreateWithURL(CFURLRef,AudioFileTypeID,const AudioStreamBasicDescription *,const AudioChannelLayout *,UInt32,ExtAudioFileRef *);
OSStatus ExtAudioFileDispose(ExtAudioFileRef);
OSStatus ExtAudioFileGetProperty(ExtAudioFileRef,ExtAudioFilePropertyID,UInt32 *,void *);
OSStatus ExtAudioFileSetProperty(ExtAudioFileRef,ExtAudioFilePropertyID,UInt32,const void *);
OSStatus ExtAudioFileRead(ExtAudioFileRef,UInt32 *,AudioBufferList *);
OSStatus ExtAudioFileWrite(ExtAudioFileRef,UInt32,const AudioBufferList *);
OSStatus ExtAudioFileSeek(ExtAudioFileRef,int64_t);
OSStatus ExtAudioFileTell(ExtAudioFileRef,int64_t *);
OSStatus AudioQueueNewOutput(const AudioStreamBasicDescription *, AudioQueueOutputCallback, void *, CFRunLoopRef,
                             CFStringRef, UInt32, AudioQueueRef *);
OSStatus AudioQueueDispose(AudioQueueRef, Boolean);
OSStatus AudioQueueAllocateBuffer(AudioQueueRef, UInt32, AudioQueueBufferRef *);
OSStatus AudioQueueFreeBuffer(AudioQueueRef, AudioQueueBufferRef);
OSStatus AudioQueueEnqueueBuffer(AudioQueueRef, AudioQueueBufferRef, UInt32, const AudioStreamPacketDescription *);
OSStatus AudioQueueStart(AudioQueueRef, const AudioTimeStamp *);
OSStatus AudioQueuePause(AudioQueueRef);
OSStatus AudioQueueStop(AudioQueueRef, Boolean);
OSStatus AudioQueueReset(AudioQueueRef);
OSStatus AudioQueueFlush(AudioQueueRef);
OSStatus AudioQueueGetPropertySize(AudioQueueRef, AudioQueuePropertyID, UInt32 *);
OSStatus AudioQueueGetProperty(AudioQueueRef, AudioQueuePropertyID, void *, UInt32 *);
OSStatus AudioQueueSetProperty(AudioQueueRef, AudioQueuePropertyID, const void *, UInt32);
OSStatus AudioQueueGetParameter(AudioQueueRef, AudioQueueParameterID, AudioQueueParameterValue *);
OSStatus AudioQueueSetParameter(AudioQueueRef, AudioQueueParameterID, AudioQueueParameterValue);
OSStatus AudioQueueAddPropertyListener(AudioQueueRef, AudioQueuePropertyID, AudioQueuePropertyListenerProc, void *);
OSStatus AudioQueueRemovePropertyListener(AudioQueueRef, AudioQueuePropertyID, AudioQueuePropertyListenerProc, void *);
OSStatus AudioQueueDeviceGetCurrentTime(AudioQueueRef, AudioTimeStamp *);
OSStatus NewAUGraph(AUGraph *);
OSStatus DisposeAUGraph(AUGraph);
OSStatus AUGraphOpen(AUGraph);
OSStatus AUGraphClose(AUGraph);
OSStatus AUGraphInitialize(AUGraph);
OSStatus AUGraphUninitialize(AUGraph);
OSStatus AUGraphStart(AUGraph);
OSStatus AUGraphStop(AUGraph);
OSStatus AUGraphUpdate(AUGraph, Boolean *);
OSStatus AUGraphAddNode(AUGraph, const AudioComponentDescription *, AUNode *);
OSStatus AUGraphRemoveNode(AUGraph, AUNode);
OSStatus AUGraphNodeInfo(AUGraph, AUNode, AudioComponentDescription *, AudioUnit *);
OSStatus AUGraphConnectNodeInput(AUGraph, AUNode, UInt32, AUNode, UInt32);
OSStatus AUGraphDisconnectNodeInput(AUGraph, AUNode, UInt32);
OSStatus AUGraphSetNodeInputCallback(AUGraph, AUNode, UInt32, const AURenderCallbackStruct *);
#ifdef __cplusplus
}
#endif
