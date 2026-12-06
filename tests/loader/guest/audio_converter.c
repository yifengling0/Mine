/* SPDX-License-Identifier: MIT */
#include <AudioToolbox/AudioToolbox.h>
#include <math.h>
#include <stddef.h>
#include <stdint.h>
#include <stdio.h>
#include <string.h>

_Static_assert(sizeof(AudioStreamBasicDescription) == 40, "Core Audio stream ABI");
_Static_assert(sizeof(AudioBufferList) == 24, "Core Audio buffer ABI");
_Static_assert(sizeof(AudioStreamPacketDescription) == 16, "Core Audio packet ABI");
#define CHECK(expression)                                                                          \
    do {                                                                                           \
        if (!(expression)) {                                                                       \
            fprintf(stderr, "audio-converter:%d: %s\n", __LINE__, #expression);                    \
            return 1;                                                                              \
        }                                                                                          \
    } while (0)
static AudioStreamBasicDescription pcm(UInt32 bits, UInt32 channels, int floating) {
    AudioStreamBasicDescription f = {0};
    f.mSampleRate = 48000;
    f.mFormatID = kAudioFormatLinearPCM;
    f.mFormatFlags = kAudioFormatFlagIsPacked |
                     (floating ? kAudioFormatFlagIsFloat : kAudioFormatFlagIsSignedInteger);
    f.mChannelsPerFrame = channels;
    f.mBitsPerChannel = bits;
    f.mFramesPerPacket = 1;
    f.mBytesPerPacket = f.mBytesPerFrame = channels * (bits / 8);
    return f;
}
struct Source {
    const unsigned char *data;
    UInt32 frames, stride, position, calls, chunk;
    OSStatus error;
    int invalid_size;
};
static OSStatus pull(AudioConverterRef converter, UInt32 *packets, AudioBufferList *data,
                     AudioStreamPacketDescription **descriptions, void *context) {
    (void)converter;
    (void)descriptions;
    struct Source *source = context;
    ++source->calls;
    if (source->error)
        return source->error;
    UInt32 count = source->frames - source->position;
    if (count > *packets)
        count = *packets;
    if (source->chunk && count > source->chunk)
        count = source->chunk;
    *packets = count;
    data->mNumberBuffers = 1;
    data->mBuffers[0].mData = (void *)(source->data + source->position * source->stride);
    data->mBuffers[0].mDataByteSize =
        count * source->stride - (source->invalid_size && count ? 1 : 0);
    source->position += count;
    return 0;
}
static int conversions(void) {
    AudioStreamBasicDescription input = pcm(16, 2, 0), output = pcm(32, 2, 1);
    AudioConverterRef c = NULL;
    CHECK(!AudioConverterNewSpecific(&input, &output, 0, NULL, &c) && c);
    CHECK(!AudioConverterDispose(c));
    CHECK(AudioConverterNewSpecific(&input, &output, 1, NULL, &c) == -50 && !c);
    CHECK(!AudioConverterNew(&input, &output, &c) && c);
    UInt32 size = 0;
    Boolean writable = 1;
    CHECK(!AudioConverterGetPropertyInfo(c, kAudioConverterCurrentInputStreamDescription, &size,
                                         &writable) &&
          size == sizeof(input) && !writable);
    AudioStreamBasicDescription obtained = {0};
    CHECK(!AudioConverterGetProperty(c, kAudioConverterCurrentInputStreamDescription, &size,
                                     &obtained) &&
          !memcmp(&input, &obtained, sizeof(input)));
    size = sizeof(UInt32);
    UInt32 maximum = 0;
    CHECK(!AudioConverterGetProperty(c, kAudioConverterPropertyMaximumOutputPacketSize, &size,
                                     &maximum) &&
          maximum == 8);
    size = 1;
    CHECK(AudioConverterGetProperty(c, kAudioConverterCurrentInputStreamDescription, &size,
                                    &obtained) == kAudioFormatBadPropertySizeError);
    CHECK(AudioConverterGetPropertyInfo(c, 'nope', &size, NULL) ==
              kAudioConverterErr_PropertyNotSupported &&
          AudioConverterSetProperty(c, kAudioConverterCurrentInputStreamDescription, sizeof(input),
                                    &input) == kAudioConverterErr_PropertyNotSupported);
    const int16_t samples[] = {INT16_MIN, INT16_MAX, -16384, 16384, 0, 8192};
    float converted[10] = {0};
    size = sizeof(converted);
    CHECK(!AudioConverterConvertBuffer(c, sizeof(samples), samples, &size, converted) &&
          size == 24 && converted[0] == -1.f && converted[5] == .25f);
    size = 23;
    CHECK(AudioConverterConvertBuffer(c, sizeof(samples), samples, &size, converted) ==
              kAudioConverterErr_InvalidOutputSize && size == 23);
    CHECK(AudioConverterConvertBuffer(c, sizeof(samples) - 1, samples, &size, converted) ==
          kAudioConverterErr_InvalidInputSize);
    CHECK(!AudioConverterConvertBuffer(c, 0, NULL, &size, NULL) && !size);
    struct Source source = {(const unsigned char *)samples, 3, 4, 0, 0, 1, 0, 0};
    AudioBufferList buffers = {.mNumberBuffers = 1,
                               .mBuffers = {{2, sizeof(converted), converted}}};
    AudioStreamPacketDescription descriptions[5];
    UInt32 packets = 5;
    CHECK(!AudioConverterFillComplexBuffer(c, pull, &source, &packets, &buffers, descriptions) &&
          packets == 3 && buffers.mBuffers[0].mDataByteSize == 24 && source.calls == 4 &&
          converted[0] == -1.f && converted[1] == 32767.f / 32768.f && converted[2] == -.5f &&
          converted[3] == .5f && converted[4] == 0.f && converted[5] == .25f);
    for (unsigned i = 0; i < 3; ++i)
        CHECK(descriptions[i].mStartOffset == (int64_t)i * 8 &&
              descriptions[i].mVariableFramesInPacket == 1 && descriptions[i].mDataByteSize == 8);
    packets = 5;
    buffers.mBuffers[0].mDataByteSize = sizeof(converted);
    CHECK(!AudioConverterFillComplexBuffer(c, pull, &source, &packets, &buffers, NULL) &&
          !packets && !buffers.mBuffers[0].mDataByteSize && !AudioConverterReset(c));
    source.position = 0;
    source.calls = 0;
    packets = 1;
    buffers.mBuffers[0].mDataByteSize = 7;
    CHECK(AudioConverterFillComplexBuffer(c, pull, &source, &packets, &buffers, NULL) ==
              kAudioConverterErr_InvalidOutputSize &&
          !source.calls);
    buffers.mBuffers[0].mDataByteSize = sizeof(converted);
    source.invalid_size = 1;
    CHECK(AudioConverterFillComplexBuffer(c, pull, &source, &packets, &buffers, NULL) ==
              kAudioConverterErr_InvalidInputSize &&
          !packets && !buffers.mBuffers[0].mDataByteSize);
    source.invalid_size = 0;
    source.error = -1234;
    packets = 1;
    buffers.mBuffers[0].mDataByteSize = sizeof(converted);
    CHECK(AudioConverterFillComplexBuffer(c, pull, &source, &packets, &buffers, NULL) == -1234 &&
          !packets);
    CHECK(!AudioConverterDispose(c));

    input = pcm(32, 1, 1);
    output = pcm(16, 1, 0);
    CHECK(!AudioConverterNew(&input, &output, &c));
    const float clipping[] = {-2, -1, -.5f, 0, .5f, 1, 2, NAN};
    const int16_t expected[] = {INT16_MIN, INT16_MIN, -16384, 0, 16384, INT16_MAX, INT16_MAX, 0};
    int16_t integers[8];
    source = (struct Source){(const unsigned char *)clipping, 8, 4, 0, 0, 3, 0, 0};
    buffers.mBuffers[0] = (AudioBuffer){1, sizeof(integers), integers};
    packets = 8;
    CHECK(!AudioConverterFillComplexBuffer(c, pull, &source, &packets, &buffers, NULL) &&
          packets == 8 && !memcmp(integers, expected, sizeof(expected)) &&
          !AudioConverterDispose(c));
    output = pcm(32, 1, 0);
    CHECK(!AudioConverterNew(&input, &output, &c));
    int32_t wide[8];
    source.position = source.calls = 0;
    buffers.mBuffers[0] = (AudioBuffer){1, sizeof(wide), wide};
    packets = 8;
    CHECK(!AudioConverterFillComplexBuffer(c, pull, &source, &packets, &buffers, NULL) &&
          packets == 8 && wide[0] == INT32_MIN && wide[2] == -1073741824 && wide[4] == 1073741824 &&
          wide[5] == INT32_MAX && wide[7] == 0 && !AudioConverterDispose(c));
    input = pcm(32, 1, 0);
    output = pcm(32, 1, 1);
    CHECK(!AudioConverterNew(&input, &output, &c));
    source = (struct Source){(const unsigned char *)wide, 8, 4, 0, 0, 2, 0, 0};
    float floats[8];
    buffers.mBuffers[0] = (AudioBuffer){1, sizeof(floats), floats};
    packets = 8;
    CHECK(!AudioConverterFillComplexBuffer(c, pull, &source, &packets, &buffers, NULL) &&
          floats[0] == -1.f && floats[2] == -.5f && floats[4] == .5f && !AudioConverterDispose(c));
    output.mSampleRate = 44100;
    c = (void *)1;
    CHECK(AudioConverterNew(&input, &output, &c) == kAudioConverterErr_FormatNotSupported && !c);
    output = pcm(32, 1, 1);
    input.mFormatFlags |= kAudioFormatFlagIsNonInterleaved;
    CHECK(AudioConverterNew(&input, &output, &c) == kAudioConverterErr_FormatNotSupported && !c);
    input = pcm(24, 1, 0);
    CHECK(AudioConverterNew(&input, &output, &c) == kAudioConverterErr_FormatNotSupported && !c);
    input = pcm(32, 1, 0);
    input.mFormatFlags |= 1u << 7; /* A fixed-point fraction count requires different scaling. */
    CHECK(AudioConverterNew(&input, &output, &c) == kAudioConverterErr_FormatNotSupported && !c);
    return 0;
}
static int layouts(void) {
    UInt32 tag = kAudioChannelLayoutTag_Stereo, size = 0;
    CHECK(!AudioFormatGetPropertyInfo(kAudioFormatProperty_ChannelLayoutForTag, sizeof(tag), &tag,
                                      &size) &&
          size == offsetof(AudioChannelLayout, mChannelDescriptions) +
                      2 * sizeof(AudioChannelDescription));
    unsigned char storage[sizeof(AudioChannelLayout) + sizeof(AudioChannelDescription)];
    AudioChannelLayout *layout = (void *)storage;
    CHECK(!AudioFormatGetProperty(kAudioFormatProperty_ChannelLayoutForTag, sizeof(tag), &tag,
                                  &size, layout) &&
          layout->mChannelLayoutTag == kAudioChannelLayoutTag_UseChannelDescriptions &&
          layout->mNumberChannelDescriptions == 2 &&
          layout->mChannelDescriptions[0].mChannelLabel == 1 &&
          layout->mChannelDescriptions[1].mChannelLabel == 2);
    tag = kAudioChannelLayoutTag_Mono;
    CHECK(!AudioFormatGetProperty(kAudioFormatProperty_ChannelLayoutForTag, sizeof(tag), &tag,
                                  &size, layout) &&
          layout->mNumberChannelDescriptions == 1 &&
          layout->mChannelDescriptions[0].mChannelLabel == 3);
    UInt32 bitmap = 5;
    size = sizeof(storage);
    CHECK(!AudioFormatGetProperty(kAudioFormatProperty_ChannelLayoutForBitmap, sizeof(bitmap),
                                  &bitmap, &size, layout) &&
          layout->mNumberChannelDescriptions == 2 &&
          layout->mChannelDescriptions[0].mChannelLabel == 1 &&
          layout->mChannelDescriptions[1].mChannelLabel == 3);
    bitmap = 1u << 21;
    CHECK(!AudioFormatGetProperty(kAudioFormatProperty_ChannelLayoutForBitmap, sizeof(bitmap),
                                  &bitmap, &size, layout) &&
          layout->mNumberChannelDescriptions == 1 &&
          layout->mChannelDescriptions[0].mChannelLabel == 49);
    bitmap = 1u << 18; /* Reserved bitmap positions have no defined channel label. */
    CHECK(AudioFormatGetPropertyInfo(kAudioFormatProperty_ChannelLayoutForBitmap, sizeof(bitmap),
                                     &bitmap, &size) == kAudioConverterErr_FormatNotSupported);
    size = 1;
    CHECK(AudioFormatGetProperty(kAudioFormatProperty_ChannelLayoutForTag, sizeof(tag), &tag, &size,
                                 layout) == kAudioFormatBadPropertySizeError);
    CHECK(AudioFormatGetPropertyInfo(kAudioFormatProperty_ChannelLayoutForTag, 1, &tag, &size) ==
          kAudioFormatBadSpecifierSizeError);
    tag = 0x12340003;
    CHECK(AudioFormatGetPropertyInfo(kAudioFormatProperty_ChannelLayoutForTag, sizeof(tag), &tag,
                                     &size) == kAudioConverterErr_FormatNotSupported);
    AudioStreamBasicDescription format = pcm(16, 2, 0);
    format.mBytesPerPacket = format.mBytesPerFrame = format.mFramesPerPacket = 0;
    size = sizeof(format);
    CHECK(!AudioFormatGetProperty(kAudioFormatProperty_FormatInfo, 0, NULL, &size, &format) &&
          format.mBytesPerPacket == 4 && format.mBytesPerFrame == 4 &&
          format.mFramesPerPacket == 1);
    return 0;
}
static int legacyHardwareProperties(void) {
    const AudioObjectPropertyAddress address = {
        kAudioHardwarePropertyRunLoop, kAudioObjectPropertyScopeGlobal, 0,
    };
    const AudioObjectID system = kAudioObjectSystemObject;
    UInt32 size = 0;
    Boolean settable = 0;
    CFRunLoopRef runLoop = (CFRunLoopRef)(uintptr_t)1;
    CHECK(AudioHardwareServiceHasProperty(system, &address));
    CHECK(!AudioHardwareServiceIsPropertySettable(system, &address, &settable) && settable);
    CHECK(!AudioHardwareServiceGetPropertyDataSize(system, &address, 0, NULL, &size) &&
          size == sizeof(runLoop));
    CHECK(!AudioHardwareServiceGetPropertyData(system, &address, 0, NULL, &size, &runLoop) && !runLoop);
    CHECK(!AudioHardwareServiceSetPropertyData(system, &address, 0, NULL, size, &runLoop));
    return 0;
}
int main(void) {
    if (conversions() || layouts() || legacyHardwareProperties())
        return 1;
    uint64_t now = AudioGetCurrentHostTime(), nanos = AudioConvertHostTimeToNanos(now);
    CHECK(now && nanos && AudioGetHostClockFrequency() > 0 &&
          AudioGetHostClockMinimumTimeDelta() > 0);
    uint64_t roundTrip = AudioConvertNanosToHostTime(nanos);
    CHECK(roundTrip <= now && now - roundTrip <= 1);
    puts("audio-converter:PCM pull EOF saturation properties layouts size errors unsupported "
         "formats");
    return 0;
}
