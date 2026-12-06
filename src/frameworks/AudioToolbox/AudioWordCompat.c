/* SPDX-License-Identifier: MIT -- AudioToolbox SystemSound & AudioQueue input compat. */
#include <stdint.h>
#include <stddef.h>

typedef int32_t OSStatus;
typedef uint32_t SystemSoundID;

OSStatus AudioQueueNewInput(const void *inFormat, void *inCallbackProc, void *inUserData,
                            void *inCallbackRunLoop, void *inCallbackRunLoopMode,
                            uint32_t inFlags, void **outAQ) {
    (void)inFormat; (void)inCallbackProc; (void)inUserData;
    (void)inCallbackRunLoop; (void)inCallbackRunLoopMode; (void)inFlags;
    if (outAQ) *outAQ = NULL;
    return -50;
}
OSStatus AudioServicesCreateSystemSoundID(const void *inFileURL, SystemSoundID *outSystemSoundID) {
    (void)inFileURL;
    static SystemSoundID nextId = 0x1000;
    if (outSystemSoundID) *outSystemSoundID = nextId++;
    return 0;
}
OSStatus AudioServicesDisposeSystemSoundID(SystemSoundID inSystemSoundID) { (void)inSystemSoundID; return 0; }
void AudioServicesPlayAlertSound(SystemSoundID inSystemSoundID) { (void)inSystemSoundID; }
void AudioServicesPlaySystemSound(SystemSoundID inSystemSoundID) { (void)inSystemSoundID; }
OSStatus AudioServicesAddSystemSoundCompletion(SystemSoundID sid, void *rl, void *mode, void *proc, void *clientData) {
    (void)sid; (void)rl; (void)mode; (void)proc; (void)clientData; return 0;
}
void AudioServicesRemoveSystemSoundCompletion(SystemSoundID sid) { (void)sid; }
