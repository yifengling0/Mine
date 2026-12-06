/* SPDX-License-Identifier: MIT */
#pragma once
#include <CoreAudio/CoreAudio.h>

enum {
    kAudioHardwareServiceProperty_ServiceRestarted = 'srst',
    kAudioHardwareServiceDeviceProperty_VirtualMainVolume = 'vmvc',
    kAudioHardwareServiceDeviceProperty_VirtualMasterVolume = 'vmvc',
    kAudioHardwareServiceDeviceProperty_VirtualMainBalance = 'vmbc',
    kAudioHardwareServiceDeviceProperty_VirtualMasterBalance = 'vmbc',
};

#ifdef __cplusplus
extern "C" {
#endif
Boolean AudioHardwareServiceHasProperty(AudioObjectID, const AudioObjectPropertyAddress *);
OSStatus AudioHardwareServiceIsPropertySettable(AudioObjectID, const AudioObjectPropertyAddress *, Boolean *);
OSStatus AudioHardwareServiceGetPropertyDataSize(AudioObjectID, const AudioObjectPropertyAddress *,
                                                 UInt32, const void *, UInt32 *);
OSStatus AudioHardwareServiceGetPropertyData(AudioObjectID, const AudioObjectPropertyAddress *,
                                             UInt32, const void *, UInt32 *, void *);
OSStatus AudioHardwareServiceSetPropertyData(AudioObjectID, const AudioObjectPropertyAddress *,
                                             UInt32, const void *, UInt32, const void *);
OSStatus AudioHardwareServiceAddPropertyListener(AudioObjectID, const AudioObjectPropertyAddress *,
                                                 AudioObjectPropertyListenerProc, void *);
OSStatus AudioHardwareServiceRemovePropertyListener(AudioObjectID, const AudioObjectPropertyAddress *,
                                                    AudioObjectPropertyListenerProc, void *);
#ifdef __cplusplus
}
#endif
