/* SPDX-License-Identifier: MIT -- CoreAudio HAL property ABI used by the VLC interface. */
#pragma once
#include <CoreFoundation/CFBase.h>
#include <CoreAudio/CoreAudioTypes.h>
#include <stdint.h>
#if __has_feature(blocks) && __has_include(<dispatch/dispatch.h>)
#include <dispatch/dispatch.h>
#define MINE_COREAUDIO_DISPATCH_DECLARATIONS 1
#endif
typedef uint32_t AudioObjectID, AudioDeviceID;
typedef uint32_t AudioDevicePropertyID, AudioHardwarePropertyID;
typedef uint32_t AudioStreamID;
typedef struct AudioValueRange { double mMinimum, mMaximum; } AudioValueRange;
typedef struct AudioStreamRangedDescription {
    AudioStreamBasicDescription mFormat; AudioValueRange mSampleRateRange;
} AudioStreamRangedDescription;
typedef struct AudioObjectPropertyAddress {
    uint32_t mSelector, mScope, mElement;
} AudioObjectPropertyAddress;
enum {
    kAudioObjectSystemObject = 1,
    kAudioObjectUnknown = 0,
    kAudioObjectPropertyElementMain = 0,
    kAudioHardwarePropertyDefaultOutputDevice = 'dOut',
    kAudioHardwarePropertyDevices = 'dev#',
    kAudioHardwarePropertyRunLoop = 'rnlp',
    kAudioObjectPropertyScopeGlobal = 'glob',
    kAudioObjectPropertyScopeInput = 'inpt',
    kAudioObjectPropertyScopeOutput = 'outp',
    kAudioObjectPropertyName = 'lnam',
    kAudioDevicePropertyDeviceName = 'name',
    kAudioDevicePropertyDeviceNameCFString = kAudioObjectPropertyName,
    kAudioDevicePropertyStreams = 'stm#',
    kAudioDevicePropertyDeviceUID = 'uid ',
    kAudioDevicePropertyDeviceIsAlive = 'livn',
    kAudioDevicePropertyLatency = 'ltnc',
    kAudioDevicePropertySafetyOffset = 'saft',
    kAudioDevicePropertyNominalSampleRate = 'nsrt',
    kAudioDevicePropertyStreamFormat = 'sfmt',
    kAudioDevicePropertyPreferredChannelLayout = 'srnd',
    kAudioDevicePropertyStreamConfiguration = 'slay',
    kAudioDevicePropertyDataSource = 'ssrc',
    kAudioStreamPropertyPhysicalFormat = 'pft ',
    kAudioStreamPropertyVirtualFormat = 'sfmt',
    kAudioStreamPropertyAvailablePhysicalFormats = 'pfta',
    kAudioDevicePropertyVolumeScalar = 'volm',
    kAudioHardwareBadObjectError = '!obj',
    kAudioHardwareUnknownPropertyError = 'who?',
    kAudioHardwareBadPropertySizeError = '!siz',
    kAudioHardwareIllegalOperationError = 'nope',
    kAudioHardwareNotRunningError = 'stop',
};
typedef OSStatus (*AudioObjectPropertyListenerProc)(AudioObjectID, UInt32,
    const AudioObjectPropertyAddress *, void *);
#if __has_feature(blocks)
typedef void (^AudioObjectPropertyListenerBlock)(UInt32,const AudioObjectPropertyAddress *);
#endif
typedef OSStatus (*AudioDeviceIOProc)(AudioDeviceID, const AudioTimeStamp *,
    const AudioBufferList *, const AudioTimeStamp *, AudioBufferList *, const AudioTimeStamp *, void *);
typedef struct MineAudioIOProc *AudioDeviceIOProcID;
#ifdef __cplusplus
extern "C" {
#endif
Boolean AudioObjectHasProperty(AudioObjectID, const AudioObjectPropertyAddress *);
OSStatus AudioObjectIsPropertySettable(AudioObjectID, const AudioObjectPropertyAddress *,
                                       Boolean *);
OSStatus AudioObjectGetPropertyDataSize(AudioObjectID, const AudioObjectPropertyAddress *, UInt32,
                                        const void *, UInt32 *);
OSStatus AudioObjectGetPropertyData(AudioObjectID, const AudioObjectPropertyAddress *, UInt32,
                                    const void *, UInt32 *, void *);
OSStatus AudioObjectSetPropertyData(AudioObjectID, const AudioObjectPropertyAddress *, UInt32,
                                    const void *, UInt32, const void *);
OSStatus AudioHardwareGetPropertyInfo(AudioHardwarePropertyID, UInt32 *, Boolean *);
OSStatus AudioHardwareGetProperty(AudioHardwarePropertyID, UInt32 *, void *);
OSStatus AudioHardwareSetProperty(AudioHardwarePropertyID, UInt32, const void *);
OSStatus AudioObjectAddPropertyListener(AudioObjectID, const AudioObjectPropertyAddress *,
                                       AudioObjectPropertyListenerProc, void *);
OSStatus AudioObjectRemovePropertyListener(AudioObjectID, const AudioObjectPropertyAddress *,
                                          AudioObjectPropertyListenerProc, void *);
#if defined(MINE_COREAUDIO_DISPATCH_DECLARATIONS)
OSStatus AudioObjectAddPropertyListenerBlock(AudioObjectID,const AudioObjectPropertyAddress *,dispatch_queue_t,AudioObjectPropertyListenerBlock);
OSStatus AudioObjectRemovePropertyListenerBlock(AudioObjectID,const AudioObjectPropertyAddress *,dispatch_queue_t,AudioObjectPropertyListenerBlock);
#undef MINE_COREAUDIO_DISPATCH_DECLARATIONS
#endif
OSStatus AudioDeviceGetProperty(AudioDeviceID,UInt32,Boolean,AudioDevicePropertyID,UInt32 *,void *);
OSStatus AudioDeviceGetPropertyInfo(AudioDeviceID,UInt32,Boolean,AudioDevicePropertyID,UInt32 *,Boolean *);
OSStatus AudioDeviceCreateIOProcID(AudioDeviceID, AudioDeviceIOProc, void *, AudioDeviceIOProcID *);
OSStatus AudioDeviceDestroyIOProcID(AudioDeviceID, AudioDeviceIOProcID);
OSStatus AudioDeviceStart(AudioDeviceID, AudioDeviceIOProcID);
OSStatus AudioDeviceStop(AudioDeviceID, AudioDeviceIOProcID);
uint64_t AudioGetCurrentHostTime(void);
double AudioGetHostClockFrequency(void);
uint32_t AudioGetHostClockMinimumTimeDelta(void);
uint64_t AudioConvertHostTimeToNanos(uint64_t hostTime);
uint64_t AudioConvertNanosToHostTime(uint64_t nanoseconds);
#ifdef __cplusplus
}
#endif
