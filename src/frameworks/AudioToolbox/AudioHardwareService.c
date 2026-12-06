/* SPDX-License-Identifier: MIT */
#include <AudioToolbox/AudioHardwareService.h>

Boolean AudioHardwareServiceHasProperty(AudioObjectID object, const AudioObjectPropertyAddress *address) {
    return AudioObjectHasProperty(object, address);
}
OSStatus AudioHardwareServiceIsPropertySettable(AudioObjectID object, const AudioObjectPropertyAddress *address,
                                                Boolean *settable) {
    return AudioObjectIsPropertySettable(object, address, settable);
}
OSStatus AudioHardwareServiceGetPropertyDataSize(AudioObjectID object, const AudioObjectPropertyAddress *address,
                                                 UInt32 size, const void *qualifier, UInt32 *resultSize) {
    return AudioObjectGetPropertyDataSize(object, address, size, qualifier, resultSize);
}
OSStatus AudioHardwareServiceGetPropertyData(AudioObjectID object, const AudioObjectPropertyAddress *address,
                                             UInt32 size, const void *qualifier, UInt32 *resultSize, void *data) {
    return AudioObjectGetPropertyData(object, address, size, qualifier, resultSize, data);
}
OSStatus AudioHardwareServiceSetPropertyData(AudioObjectID object, const AudioObjectPropertyAddress *address,
                                             UInt32 size, const void *qualifier, UInt32 dataSize, const void *data) {
    return AudioObjectSetPropertyData(object, address, size, qualifier, dataSize, data);
}
OSStatus AudioHardwareServiceAddPropertyListener(AudioObjectID object, const AudioObjectPropertyAddress *address,
                                                 AudioObjectPropertyListenerProc listener, void *context) {
    return AudioObjectAddPropertyListener(object, address, listener, context);
}
OSStatus AudioHardwareServiceRemovePropertyListener(AudioObjectID object, const AudioObjectPropertyAddress *address,
                                                    AudioObjectPropertyListenerProc listener, void *context) {
    return AudioObjectRemovePropertyListener(object, address, listener, context);
}
