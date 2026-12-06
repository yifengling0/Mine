/* SPDX-License-Identifier: MIT -- native float PCM device IOProc path. */
#include <CoreAudio/CoreAudio.h>
#include <CoreFoundation/CFString.h>
#include <mach/mach_time.h>
#include <mine/sound_abi.h>
#include <pthread.h>
#include <stdlib.h>
#include <string.h>
#include <time.h>
struct MineAudioIOProc {
    AudioDeviceID device;
    AudioDeviceIOProc callback;
    void *user;
    pthread_mutex_t lock;
    pthread_t thread;
    uintptr_t stream;
    mine_sound_device_info info;
    int running, joinable;
};

static AudioObjectPropertyAddress legacyProperty(UInt32 channel,Boolean input,AudioDevicePropertyID selector) {
    uint32_t scope=input ? kAudioObjectPropertyScopeInput : kAudioObjectPropertyScopeOutput;
    switch (selector) {
    case kAudioDevicePropertyDeviceName:
        selector=kAudioObjectPropertyName;
        /* Fall through to the equivalent global CFString property. */
    case kAudioObjectPropertyName:
    case kAudioDevicePropertyDeviceUID:
    case kAudioDevicePropertyDeviceIsAlive:
    case kAudioDevicePropertyNominalSampleRate:
        scope=kAudioObjectPropertyScopeGlobal;
        break;
    }
    return (AudioObjectPropertyAddress){selector,scope,channel};
}

static OSStatus legacyDeviceName(AudioDeviceID device,const AudioObjectPropertyAddress *address,char *name,UInt32 *size) {
    CFStringRef string=NULL;
    UInt32 bytes=sizeof(string);
    OSStatus status=AudioObjectGetPropertyData(device,address,0,NULL,&bytes,&string);
    if (status)return status;
    CFIndex maximum=CFStringGetMaximumSizeForEncoding(CFStringGetLength(string),kCFStringEncodingUTF8)+1;
    char *encoded=maximum>0 ? malloc((size_t)maximum) : NULL;
    if (!encoded || !CFStringGetCString(string,encoded,maximum,kCFStringEncodingUTF8)) {
        status=kAudioHardwareIllegalOperationError;
    } else {
        size_t length=strlen(encoded)+1;
        if (name && *size<length)status=kAudioHardwareBadPropertySizeError;
        else if (name)memcpy(name,encoded,length);
        *size=(UInt32)length;
    }
    free(encoded);CFRelease(string);
    return status;
}

OSStatus AudioDeviceGetProperty(AudioDeviceID device,UInt32 channel,Boolean input,AudioDevicePropertyID selector,UInt32 *size,void *data) {
    AudioObjectPropertyAddress address=legacyProperty(channel,input,selector);
    if (selector==kAudioDevicePropertyDeviceName) {
        if (!size || !data)return kAudioHardwareIllegalOperationError;
        return legacyDeviceName(device,&address,data,size);
    }
    return AudioObjectGetPropertyData(device,&address,0,NULL,size,data);
}

OSStatus AudioDeviceGetPropertyInfo(AudioDeviceID device,UInt32 channel,Boolean input,AudioDevicePropertyID selector,UInt32 *size,Boolean *writable) {
    AudioObjectPropertyAddress address=legacyProperty(channel,input,selector);
    UInt32 ignored=0;
    if (selector==kAudioDevicePropertyDeviceName) {
        OSStatus status=legacyDeviceName(device,&address,NULL,size ? size : &ignored);
        if (!status && writable)*writable=0;
        return status;
    }
    OSStatus status=AudioObjectGetPropertyDataSize(device,&address,0,NULL,size ? size : &ignored);
    return !status && writable ? AudioObjectIsPropertySettable(device,&address,writable) : status;
}

OSStatus AudioDeviceCreateIOProcID(AudioDeviceID device,AudioDeviceIOProc callback,void *user,AudioDeviceIOProcID *out) {
    if(!out || !callback)return kAudioHardwareIllegalOperationError;
    *out=NULL;
    AudioDeviceIOProcID proc=calloc(1,sizeof(*proc));if(!proc)return kAudioHardwareIllegalOperationError;
    if(mine_sound_info(device,&proc->info)){free(proc);return kAudioHardwareBadObjectError;}
    if(pthread_mutex_init(&proc->lock,NULL)){free(proc);return kAudioHardwareIllegalOperationError;}
    proc->device=device;proc->callback=callback;proc->user=user;*out=proc;return 0;
}
static void *io_worker(void *value) {
    AudioDeviceIOProcID p=value;UInt32 frames=512,bytes=frames*p->info.channels*4;
    float *samples=malloc(bytes);if(!samples)return NULL;
    mach_timebase_info_data_t tb;mach_timebase_info(&tb);double sample_time=0;
    for(;;) {
        pthread_mutex_lock(&p->lock);int running=p->running;pthread_mutex_unlock(&p->lock);if(!running)break;
        uint64_t latency=0;mine_sound_latency(p->stream,&latency);
        AudioTimeStamp now={.mHostTime=mach_absolute_time(),.mFlags=kAudioTimeStampHostTimeValid};
        AudioTimeStamp output={.mHostTime=now.mHostTime+latency*1000*tb.denom/tb.numer,
            .mSampleTime=sample_time,.mRateScalar=1,.mFlags=kAudioTimeStampHostTimeValid|kAudioTimeStampSampleTimeValid};
        AudioBufferList buffers={.mNumberBuffers=1,.mBuffers={{p->info.channels,bytes,samples}}};
        memset(samples,0,bytes);
        if(p->callback(p->device,&now,NULL,NULL,&buffers,&output,p->user))break;
        if(buffers.mNumberBuffers!=1 || !buffers.mBuffers[0].mData || buffers.mBuffers[0].mDataByteSize<bytes)break;
        if(mine_sound_write(p->stream,buffers.mBuffers[0].mData,bytes))break;
        sample_time+=frames;
    }
    free(samples);pthread_mutex_lock(&p->lock);p->running=0;pthread_mutex_unlock(&p->lock);return NULL;
}
OSStatus AudioDeviceStart(AudioDeviceID device,AudioDeviceIOProcID proc) {
    if(!proc || proc->device!=device)return kAudioHardwareBadObjectError;
    if(proc->joinable)return proc->running?0:kAudioHardwareIllegalOperationError;
    if(mine_sound_open(device,proc->info.sample_rate,proc->info.channels,&proc->stream))return kAudioHardwareNotRunningError;
    proc->running=1;
    if(pthread_create(&proc->thread,NULL,io_worker,proc)) {
        proc->running=0;mine_sound_close(proc->stream);proc->stream=0;return kAudioHardwareIllegalOperationError;
    }
    proc->joinable=1;return 0;
}
OSStatus AudioDeviceStop(AudioDeviceID device,AudioDeviceIOProcID proc) {
    if(!proc || proc->device!=device)return kAudioHardwareBadObjectError;
    if(!proc->joinable)return 0;
    if(pthread_equal(pthread_self(),proc->thread))return kAudioHardwareIllegalOperationError;
    pthread_mutex_lock(&proc->lock);proc->running=0;pthread_mutex_unlock(&proc->lock);
    pthread_join(proc->thread,NULL);proc->joinable=0;mine_sound_close(proc->stream);proc->stream=0;return 0;
}
OSStatus AudioDeviceDestroyIOProcID(AudioDeviceID device,AudioDeviceIOProcID proc) {
    OSStatus error=AudioDeviceStop(device,proc);if(error)return error;
    pthread_mutex_destroy(&proc->lock);free(proc);return 0;
}
uint64_t AudioGetCurrentHostTime(void) {
    return mach_absolute_time();
}
double AudioGetHostClockFrequency(void) {
    mach_timebase_info_data_t tb = {0, 0};
    mach_timebase_info(&tb);
    if (!tb.numer || !tb.denom) return 1000000000.0;
    return 1000000000.0 * (double)tb.denom / (double)tb.numer;
}
static uint64_t scaleTicks(uint64_t value, uint32_t numerator, uint32_t denominator) {
    if (!numerator || !denominator || numerator == denominator) return value;
    uint64_t whole = value / denominator;
    uint64_t fraction = (value % denominator) * numerator / denominator;
    if (whole > (UINT64_MAX - fraction) / numerator) return UINT64_MAX;
    return whole * numerator + fraction;
}
uint64_t AudioConvertHostTimeToNanos(uint64_t hostTime) {
    mach_timebase_info_data_t timebase = {0};
    mach_timebase_info(&timebase);
    return scaleTicks(hostTime, timebase.numer, timebase.denom);
}
uint64_t AudioConvertNanosToHostTime(uint64_t nanoseconds) {
    mach_timebase_info_data_t timebase = {0};
    mach_timebase_info(&timebase);
    return scaleTicks(nanoseconds, timebase.denom, timebase.numer);
}
uint32_t AudioGetHostClockMinimumTimeDelta(void) {
    struct timespec resolution;
    if (clock_getres(CLOCK_UPTIME_RAW, &resolution)) return 1;
    uint64_t ticks = AudioConvertNanosToHostTime(
        (uint64_t)resolution.tv_sec * 1000000000 + resolution.tv_nsec);
    if (!ticks) return 1;
    return ticks > UINT32_MAX ? UINT32_MAX : (uint32_t)ticks;
}
