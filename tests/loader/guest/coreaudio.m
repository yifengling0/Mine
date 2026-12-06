/* SPDX-License-Identifier: MIT */
#include "cocoa_check.h"
#include <CoreAudio/CoreAudio.h>
#include <string.h>
int main(int argc, char **argv) {
    AudioObjectPropertyAddress output = {kAudioHardwarePropertyDefaultOutputDevice,
                                         kAudioObjectPropertyScopeOutput, 0};
    AudioObjectPropertyAddress channel = {kAudioDevicePropertyVolumeScalar,
                                          kAudioObjectPropertyScopeOutput, 1};
    UInt32 size = 0, device = 0;
    Boolean settable = 1;
    CHECK(AudioObjectHasProperty(1, &output) && !AudioObjectHasProperty(0, &output));
    CHECK(!AudioObjectGetPropertyDataSize(1, &output, 0, NULL, &size) && size == 4);
    CHECK(!AudioObjectIsPropertySettable(1, &output, &settable) && !settable);
    size = 2;
    CHECK(AudioObjectGetPropertyData(1, &output, 0, NULL, &size, &device) ==
          kAudioHardwareBadPropertySizeError);
    size = 0;
    settable = 1;
    CHECK(!AudioHardwareGetPropertyInfo(output.mSelector, &size, &settable) && size == 4 && !settable);
    CHECK(!AudioHardwareGetPropertyInfo(output.mSelector, NULL, NULL));
    CHECK(AudioHardwareGetPropertyInfo(0, NULL, &settable) == kAudioHardwareUnknownPropertyError);
    size = 2;
    CHECK(AudioHardwareGetProperty(output.mSelector, &size, &device) == kAudioHardwareBadPropertySizeError);
    CHECK(AudioHardwareSetProperty(output.mSelector, sizeof(device), &device) == kAudioHardwareIllegalOperationError);
    const void *runLoop = NULL;
    CHECK(!AudioHardwareGetPropertyInfo(kAudioHardwarePropertyRunLoop, &size, &settable) &&
          size == sizeof(runLoop) && settable);
    CHECK(!AudioHardwareSetProperty(kAudioHardwarePropertyRunLoop, sizeof(runLoop), &runLoop));
    CHECK(!AudioHardwareGetProperty(kAudioHardwarePropertyRunLoop, &size, &runLoop) && !runLoop);
    if (argc > 1) {
        size = 4;
        if (!strcmp(argv[1], "private-sink")) {
            CHECK(argc == 3);
            device = (UInt32)strtoul(argv[2], NULL, 10);
        } else {
            CHECK(!AudioObjectGetPropertyData(1, &output, 0, NULL, &size, &device) && device > 1);
        }
        CHECK(!AudioObjectIsPropertySettable(device, &channel, &settable) && settable);
        float sample = 0;
        if (!strcmp(argv[1], "private-sink")) {
            sample = .375f;
            CHECK(!AudioObjectSetPropertyData(device, &channel, 0, NULL, 4, &sample));
        }
        CHECK(!AudioObjectGetPropertyData(device, &channel, 0, NULL, &size, &sample) &&
              sample >= 0 && sample <= 1);
        if (!strcmp(argv[1], "private-sink"))
            CHECK(sample == .375f);
        printf("device=%u left=%.3f\n", device, (double)sample);
    }
    puts("coreaudio:default device property metadata");
    return 0;
}
