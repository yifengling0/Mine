/* SPDX-License-Identifier: MIT -- interleaved linear PCM conversion. */
#include <AudioToolbox/AudioToolbox.h>
#include <math.h>
#include <stdlib.h>
#include <string.h>

struct MineAudioConverter {
    AudioStreamBasicDescription input, output;
};
static int pcm(const AudioStreamBasicDescription *f) {
    if (!f || f->mFormatID != kAudioFormatLinearPCM || !isfinite(f->mSampleRate) ||
        f->mSampleRate <= 0 || !f->mChannelsPerFrame || f->mChannelsPerFrame > 32 ||
        f->mFramesPerPacket != 1 || f->mBytesPerPacket != f->mBytesPerFrame ||
        f->mFormatFlags &
            ~(kAudioFormatFlagIsFloat | kAudioFormatFlagIsSignedInteger | kAudioFormatFlagIsPacked))
        return 0;
    if (f->mBytesPerFrame != f->mChannelsPerFrame * (f->mBitsPerChannel / 8))
        return 0;
    return (f->mFormatFlags & kAudioFormatFlagIsFloat)
               ? f->mBitsPerChannel == 32
               : (f->mFormatFlags & kAudioFormatFlagIsSignedInteger) &&
                     (f->mBitsPerChannel == 16 || f->mBitsPerChannel == 32);
}
OSStatus AudioConverterNew(const AudioStreamBasicDescription *input,
                           const AudioStreamBasicDescription *output, AudioConverterRef *out) {
    if (!out)
        return -50;
    *out = NULL;
    if (!pcm(input) || !pcm(output) || input->mSampleRate != output->mSampleRate ||
        input->mChannelsPerFrame != output->mChannelsPerFrame)
        return kAudioConverterErr_FormatNotSupported;
    AudioConverterRef c = malloc(sizeof(*c));
    if (!c)
        return -108;
    c->input = *input;
    c->output = *output;
    *out = c;
    return 0;
}
OSStatus AudioConverterNewSpecific(const AudioStreamBasicDescription *input,
                                   const AudioStreamBasicDescription *output,
                                   UInt32 count, const AudioClassDescription *codecs,
                                   AudioConverterRef *out) {
    if (count && !codecs) {
        if (out) *out = NULL;
        return -50;
    }
    // The linear PCM path uses the built-in converter and has no codec component to select.
    return AudioConverterNew(input, output, out);
}
OSStatus AudioConverterDispose(AudioConverterRef c) {
    if (!c)
        return -50;
    free(c);
    return 0;
}
OSStatus AudioConverterReset(AudioConverterRef c) {
    return c ? 0 : -50; /* PCM has no delayed packets. */
}
OSStatus AudioConverterGetPropertyInfo(AudioConverterRef c, AudioConverterPropertyID id,
                                       UInt32 *size, Boolean *writable) {
    if (!c || !size)
        return -50;
    switch (id) {
    case kAudioConverterCurrentInputStreamDescription:
    case kAudioConverterCurrentOutputStreamDescription:
        *size = sizeof(AudioStreamBasicDescription);
        break;
    case kAudioConverterPropertyMaximumOutputPacketSize:
        *size = sizeof(UInt32);
        break;
    default:
        return kAudioConverterErr_PropertyNotSupported;
    }
    if (writable)
        *writable = 0;
    return 0;
}
OSStatus AudioConverterGetProperty(AudioConverterRef c, AudioConverterPropertyID id, UInt32 *size,
                                   void *out) {
    if (!out || !size)
        return -50;
    UInt32 need;
    OSStatus rc = AudioConverterGetPropertyInfo(c, id, &need, NULL);
    if (rc)
        return rc;
    if (*size < need)
        return kAudioFormatBadPropertySizeError;
    if (id == kAudioConverterPropertyMaximumOutputPacketSize)
        memcpy(out, &c->output.mBytesPerPacket, need);
    else
        memcpy(out, id == kAudioConverterCurrentInputStreamDescription ? &c->input : &c->output,
               need);
    *size = need;
    return 0;
}
OSStatus AudioConverterSetProperty(AudioConverterRef c, AudioConverterPropertyID id, UInt32 size,
                                   const void *data) {
    (void)id;
    (void)size;
    (void)data;
    return c ? kAudioConverterErr_PropertyNotSupported : -50;
}
static double readSample(const unsigned char *at, const AudioStreamBasicDescription *f) {
    if (f->mFormatFlags & kAudioFormatFlagIsFloat) {
        float x;
        memcpy(&x, at, sizeof(x));
        return x;
    }
    if (f->mBitsPerChannel == 16) {
        int16_t x;
        memcpy(&x, at, sizeof(x));
        return x / 32768.;
    }
    int32_t x;
    memcpy(&x, at, sizeof(x));
    return x / 2147483648.;
}
static void writeSample(unsigned char *at, const AudioStreamBasicDescription *f, double value) {
    if (f->mFormatFlags & kAudioFormatFlagIsFloat) {
        float x = (float)value;
        memcpy(at, &x, sizeof(x));
        return;
    }
    if (isnan(value))
        value = 0;
    if (f->mBitsPerChannel == 16) {
        int16_t x = value >= 1 ? INT16_MAX : value <= -1 ? INT16_MIN : (int16_t)(value * 32768.);
        memcpy(at, &x, sizeof(x));
    } else {
        int32_t x = value >= 1    ? INT32_MAX
                    : value <= -1 ? INT32_MIN
                                  : (int32_t)(value * 2147483648.);
        memcpy(at, &x, sizeof(x));
    }
}
OSStatus AudioConverterFillComplexBuffer(AudioConverterRef c,
                                         AudioConverterComplexInputDataProc input, void *context,
                                         UInt32 *packets, AudioBufferList *out,
                                         AudioStreamPacketDescription *descriptions) {
    if (!c || !input || !out || !packets || out->mNumberBuffers != 1)
        return -50;
    UInt32 requested = *packets, capacity = out->mBuffers[0].mDataByteSize;
    const UInt32 inStride = c->input.mBytesPerFrame, outStride = c->output.mBytesPerFrame;
    if (requested > capacity / outStride || (requested && !out->mBuffers[0].mData))
        return kAudioConverterErr_InvalidOutputSize;
    *packets = 0;
    out->mBuffers[0].mDataByteSize = 0;
    out->mBuffers[0].mNumberChannels = c->output.mChannelsPerFrame;
    while (*packets < requested) {
        UInt32 count = requested - *packets;
        AudioBufferList supplied = {.mNumberBuffers = 1,
                                    .mBuffers = {{.mNumberChannels = c->input.mChannelsPerFrame}}};
        OSStatus rc = input(c, &count, &supplied, NULL, context);
        if (rc)
            return rc;
        if (!count)
            break;
        if (count > requested - *packets || supplied.mNumberBuffers != 1 ||
            !supplied.mBuffers[0].mData || count > supplied.mBuffers[0].mDataByteSize / inStride)
            return kAudioConverterErr_InvalidInputSize;
        unsigned char *dst =
            (unsigned char *)out->mBuffers[0].mData + out->mBuffers[0].mDataByteSize;
        const unsigned char *src = supplied.mBuffers[0].mData;
        size_t samples = (size_t)count * c->input.mChannelsPerFrame;
        if (c->input.mFormatFlags == c->output.mFormatFlags &&
            c->input.mBitsPerChannel == c->output.mBitsPerChannel)
            memmove(dst, src, (size_t)count * inStride);
        else
            for (size_t i = 0; i < samples; ++i)
                writeSample(dst + i * (c->output.mBitsPerChannel / 8), &c->output,
                            readSample(src + i * (c->input.mBitsPerChannel / 8), &c->input));
        if (descriptions)
            for (UInt32 i = 0; i < count; ++i)
                descriptions[*packets + i] = (AudioStreamPacketDescription){
                    (int64_t)(*packets + i) * outStride, 1, outStride};
        *packets += count;
        out->mBuffers[0].mDataByteSize += count * outStride;
    }
    return 0;
}
OSStatus AudioConverterConvertComplexBuffer(AudioConverterRef c, UInt32 frames,
                                            const AudioBufferList *in, AudioBufferList *out) {
    if (!c || !in || !out || in->mNumberBuffers != 1 || out->mNumberBuffers != 1)
        return -50;
    const UInt32 inStride = c->input.mBytesPerFrame, outStride = c->output.mBytesPerFrame;
    if (!frames)
        return 0;
    if (!in->mBuffers[0].mData || frames > in->mBuffers[0].mDataByteSize / inStride)
        return kAudioConverterErr_InvalidInputSize;
    if (!out->mBuffers[0].mData || frames > out->mBuffers[0].mDataByteSize / outStride)
        return kAudioConverterErr_InvalidOutputSize;
    out->mBuffers[0].mNumberChannels = c->output.mChannelsPerFrame;
    const unsigned char *src = in->mBuffers[0].mData;
    unsigned char *dst = out->mBuffers[0].mData;
    size_t samples = (size_t)frames * c->input.mChannelsPerFrame;
    if (c->input.mFormatFlags == c->output.mFormatFlags &&
        c->input.mBitsPerChannel == c->output.mBitsPerChannel)
        memmove(dst, src, (size_t)frames * inStride);
    else
        for (size_t i = 0; i < samples; ++i)
            writeSample(dst + i * (c->output.mBitsPerChannel / 8), &c->output,
                        readSample(src + i * (c->input.mBitsPerChannel / 8), &c->input));
    out->mBuffers[0].mDataByteSize = frames * outStride;
    return 0;
}

OSStatus AudioConverterConvertBuffer(AudioConverterRef converter, UInt32 inputSize,
                                     const void *input, UInt32 *outputSize, void *output) {
    if (!converter || !outputSize) return -50;
    UInt32 stride = converter->input.mBytesPerFrame;
    if (inputSize % stride) return kAudioConverterErr_InvalidInputSize;
    if (!inputSize) {
        *outputSize = 0;
        return 0;
    }
    AudioBufferList in = {1, {{converter->input.mChannelsPerFrame, inputSize, (void *)input}}};
    AudioBufferList out = {1, {{converter->output.mChannelsPerFrame, *outputSize, output}}};
    OSStatus result = AudioConverterConvertComplexBuffer(converter, inputSize / stride, &in, &out);
    if (!result) *outputSize = out.mBuffers[0].mDataByteSize;
    return result;
}
