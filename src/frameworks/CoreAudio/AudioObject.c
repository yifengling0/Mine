/* SPDX-License-Identifier: MIT */
#include <CoreAudio/CoreAudio.h>
#include <AudioToolbox/AudioHardwareService.h>
#include <CoreFoundation/CFString.h>
#include <math.h>
#include <mine/sound_abi.h>
#include <stdlib.h>
#include <string.h>
#define STREAM_BIT 0x40000000u
static OSStatus host_status(int status) {
    switch(status) {
    case MINE_SOUND_OK:return 0;
    case MINE_SOUND_OFFLINE:return kAudioHardwareNotRunningError;
    case MINE_SOUND_UNKNOWN_DEVICE:return kAudioHardwareBadObjectError;
    case MINE_SOUND_UNKNOWN_CHANNEL:return kAudioHardwareUnknownPropertyError;
    default:return kAudioHardwareIllegalOperationError;
    }
}
static OSStatus system_property_status(const AudioObjectPropertyAddress *a) {
    if(!a)return kAudioHardwareIllegalOperationError;
    if(a->mElement || (a->mScope!=kAudioObjectPropertyScopeGlobal && a->mScope!=kAudioObjectPropertyScopeOutput))
        return kAudioHardwareUnknownPropertyError;
    switch(a->mSelector) {
    case kAudioHardwarePropertyDevices:
    case kAudioHardwarePropertyDefaultOutputDevice:
    case kAudioHardwarePropertyRunLoop:return 0;
    default:return kAudioHardwareUnknownPropertyError;
    }
}
static OSStatus describe(AudioObjectID id,const AudioObjectPropertyAddress *a,UInt32 *size,
                         mine_sound_device_info *info) {
    if(!a || !size)return kAudioHardwareIllegalOperationError;
    if(!id)return kAudioHardwareBadObjectError;
    if(id==kAudioObjectSystemObject) {
        OSStatus status=system_property_status(a);if(status)return status;
        if(a->mSelector==kAudioHardwarePropertyDefaultOutputDevice){*size=4;return 0;}
        if(a->mSelector==kAudioHardwarePropertyRunLoop){*size=sizeof(void *);return 0;}
        if(a->mSelector==kAudioHardwarePropertyDevices) {
            uint32_t count=0;OSStatus e=host_status(mine_sound_devices(NULL,&count));
            if(!e)*size=count*4;return e;
        }
        return kAudioHardwareUnknownPropertyError;
    }
    int stream=!!(id&STREAM_BIT);
    OSStatus e=host_status(mine_sound_info(id&~STREAM_BIT,info));
    if(e && a->mSelector==kAudioDevicePropertyDeviceIsAlive && e==kAudioHardwareBadObjectError){*size=4;return 0;}
    if(e)return e;
    if(a->mSelector==kAudioObjectPropertyName && !a->mElement && a->mScope==kAudioObjectPropertyScopeGlobal){*size=sizeof(CFStringRef);return 0;}
    if(!stream && a->mSelector==kAudioDevicePropertyDeviceUID && !a->mElement && a->mScope==kAudioObjectPropertyScopeGlobal){*size=sizeof(CFStringRef);return 0;}
    if(stream) {
        if(a->mElement || a->mScope!=kAudioObjectPropertyScopeGlobal)return kAudioHardwareUnknownPropertyError;
        switch(a->mSelector) {
        case kAudioStreamPropertyPhysicalFormat:case kAudioStreamPropertyVirtualFormat:*size=sizeof(AudioStreamBasicDescription);return 0;
        case kAudioStreamPropertyAvailablePhysicalFormats:*size=sizeof(AudioStreamRangedDescription);return 0;
        default:return kAudioHardwareUnknownPropertyError;
        }
    }
    if(a->mSelector==kAudioHardwareServiceDeviceProperty_VirtualMainVolume) {
        if (a->mScope != kAudioObjectPropertyScopeOutput || a->mElement)
            return kAudioHardwareUnknownPropertyError;
        *size = sizeof(float);
        return 0;
    }
    if(a->mSelector==kAudioDevicePropertyVolumeScalar) {
        if(a->mScope!=kAudioObjectPropertyScopeOutput || a->mElement>info->channels)return kAudioHardwareUnknownPropertyError;
        *size=4;return 0;
    }
    if(a->mElement || (a->mScope!=kAudioObjectPropertyScopeGlobal && a->mScope!=kAudioObjectPropertyScopeOutput))return kAudioHardwareUnknownPropertyError;
    switch(a->mSelector) {
    case kAudioDevicePropertyStreams:case kAudioDevicePropertyDeviceIsAlive:
    case kAudioDevicePropertyLatency:case kAudioDevicePropertySafetyOffset:case kAudioDevicePropertyDataSource:*size=4;return 0;
    case kAudioDevicePropertyNominalSampleRate:*size=8;return 0;
    case kAudioDevicePropertyStreamFormat:*size=sizeof(AudioStreamBasicDescription);return 0;
    case kAudioDevicePropertyPreferredChannelLayout:
        *size=12+(info->channels>2?info->channels*sizeof(AudioChannelDescription):0);return 0;
    case kAudioDevicePropertyStreamConfiguration:*size=sizeof(AudioBufferList);return 0;
    default:return kAudioHardwareUnknownPropertyError;
    }
}
static AudioStreamBasicDescription format(const mine_sound_device_info *info) {
    AudioStreamBasicDescription f={.mSampleRate=info->sample_rate,.mFormatID=kAudioFormatLinearPCM,
        .mFormatFlags=kAudioFormatFlagIsFloat|kAudioFormatFlagIsPacked,.mBytesPerPacket=4*info->channels,
        .mFramesPerPacket=1,.mBytesPerFrame=4*info->channels,.mChannelsPerFrame=info->channels,.mBitsPerChannel=32};
    return f;
}
Boolean AudioObjectHasProperty(AudioObjectID id,const AudioObjectPropertyAddress *a) {
    if(id==kAudioObjectSystemObject)return system_property_status(a)==0;
    UInt32 size;mine_sound_device_info info={0};return describe(id,a,&size,&info)==0;
}
OSStatus AudioObjectIsPropertySettable(AudioObjectID id,const AudioObjectPropertyAddress *a,Boolean *out) {
    if(!out)return kAudioHardwareIllegalOperationError;
    UInt32 size;mine_sound_device_info info={0};
    OSStatus e=id==kAudioObjectSystemObject ? system_property_status(a) : describe(id,a,&size,&info);
    if(!e)*out=a->mSelector==kAudioDevicePropertyVolumeScalar ||
        a->mSelector==kAudioHardwareServiceDeviceProperty_VirtualMainVolume ||
        a->mSelector==kAudioHardwarePropertyRunLoop;return e;
}
OSStatus AudioObjectGetPropertyDataSize(AudioObjectID id,const AudioObjectPropertyAddress *a,
                                      UInt32 qs,const void *q,UInt32 *size) {
    (void)q;if(qs)return kAudioHardwareIllegalOperationError;
    mine_sound_device_info info={0};return describe(id,a,size,&info);
}
OSStatus AudioObjectGetPropertyData(AudioObjectID id,const AudioObjectPropertyAddress *a,
                                   UInt32 qs,const void *q,UInt32 *size,void *data) {
    (void)q;if(qs || !size || (!data && *size))return kAudioHardwareIllegalOperationError;
    UInt32 needed=0;mine_sound_device_info info={0};OSStatus e=describe(id,a,&needed,&info);
    if(e)return e;if(*size<needed)return kAudioHardwareBadPropertySizeError;
    uint32_t value=0;double rate=info.sample_rate;
    switch(a->mSelector) {
    case kAudioHardwarePropertyRunLoop: {
        const void *runloop=NULL;memcpy(data,&runloop,sizeof(runloop));*size=sizeof(runloop);return 0;
    }
    case kAudioHardwarePropertyDefaultOutputDevice:
        e=host_status(mine_sound_default(&value));if(e)return e;break;
    case kAudioHardwarePropertyDevices: {
        uint32_t count=*size/4;e=host_status(mine_sound_devices(data,&count));if(e)return e;
        *size=count*4;return 0;
    }
    case kAudioObjectPropertyName: {
        CFStringRef name=CFStringCreateWithCString(NULL,info.name,kCFStringEncodingUTF8);
        if(!name)return kAudioHardwareIllegalOperationError;
        memcpy(data,&name,sizeof(name));*size=needed;return 0;
    }
    case kAudioDevicePropertyDeviceUID: {
        uint32_t length=0;e=host_status(mine_sound_device_uid(id,NULL,&length));if(e)return e;
        char *uid=malloc(length);if(!uid)return kAudioHardwareIllegalOperationError;
        e=host_status(mine_sound_device_uid(id,uid,&length));
        CFStringRef string=e?NULL:CFStringCreateWithCString(NULL,uid,kCFStringEncodingUTF8);free(uid);
        if(e)return e;if(!string)return kAudioHardwareIllegalOperationError;
        memcpy(data,&string,sizeof(string));*size=sizeof(string);return 0;
    }
    case kAudioDevicePropertyStreams:value=id|STREAM_BIT;break;
    case kAudioDevicePropertyDeviceIsAlive:value=!!info.sample_rate;break;
    case kAudioDevicePropertyLatency:value=info.latency_frames;break;
    case kAudioDevicePropertySafetyOffset:value=0;break;
    case kAudioDevicePropertyDataSource:value=info.data_source;break;
    case kAudioDevicePropertyNominalSampleRate:memcpy(data,&rate,8);*size=8;return 0;
    case kAudioHardwareServiceDeviceProperty_VirtualMainVolume:
    case kAudioDevicePropertyVolumeScalar: {
        float volume;e=host_status(mine_sound_volume(id,a->mElement,&volume,0));if(e)return e;
        memcpy(data,&volume,sizeof(volume));*size=4;return 0;
    }
    case kAudioDevicePropertyPreferredChannelLayout: {
        AudioChannelLayout *layout=data;memset(data,0,needed);
        if(info.channels<=2)layout->mChannelLayoutTag=info.channels==1?kAudioChannelLayoutTag_Mono:kAudioChannelLayoutTag_Stereo;
        else {layout->mNumberChannelDescriptions=info.channels;
            for(UInt32 i=0;i<info.channels;i++)layout->mChannelDescriptions[i].mChannelLabel=i+1;}
        *size=needed;return 0;
    }
    case kAudioDevicePropertyStreamConfiguration: {
        AudioBufferList list={.mNumberBuffers=1,.mBuffers={{info.channels,0,NULL}}};
        memcpy(data,&list,sizeof(list));*size=needed;return 0;
    }
    case kAudioStreamPropertyPhysicalFormat:case kAudioStreamPropertyVirtualFormat: {
        AudioStreamBasicDescription f=format(&info);memcpy(data,&f,sizeof(f));*size=needed;return 0;
    }
    case kAudioStreamPropertyAvailablePhysicalFormats: {
        AudioStreamRangedDescription ranged={.mFormat=format(&info),.mSampleRateRange={info.sample_rate,info.sample_rate}};
        memcpy(data,&ranged,sizeof(ranged));*size=needed;return 0;
    }
    default:return kAudioHardwareUnknownPropertyError;
    }
    memcpy(data,&value,4);*size=4;return 0;
}
OSStatus AudioObjectSetPropertyData(AudioObjectID id,const AudioObjectPropertyAddress *a,
                                   UInt32 qs,const void *q,UInt32 size,const void *data) {
    (void)q;UInt32 needed;mine_sound_device_info info={0};OSStatus e=describe(id,a,&needed,&info);
    if(e)return e;
    if(qs || !data)return kAudioHardwareIllegalOperationError;
    if(a->mSelector==kAudioHardwarePropertyRunLoop) {
        if(size!=sizeof(void *))return kAudioHardwareBadPropertySizeError;
        /* NULL explicitly selects the HAL's own notification thread, which
         * AudioListener.c implements with a guest pthread. Custom run loops
         * are not supported yet. */
        const void *runloop;memcpy(&runloop,data,sizeof(runloop));
        return runloop?kAudioHardwareIllegalOperationError:0;
    }
    if(a->mSelector!=kAudioDevicePropertyVolumeScalar &&
       a->mSelector!=kAudioHardwareServiceDeviceProperty_VirtualMainVolume)return kAudioHardwareIllegalOperationError;
    if(size!=4)return kAudioHardwareBadPropertySizeError;
    float volume;memcpy(&volume,data,sizeof(volume));
    if(!isfinite(volume) || volume<0 || volume>1)return kAudioHardwareIllegalOperationError;
    return host_status(mine_sound_volume(id,a->mElement,&volume,1));
}

OSStatus AudioHardwareGetPropertyInfo(AudioHardwarePropertyID selector, UInt32 *size, Boolean *writable) {
    AudioObjectPropertyAddress address = {selector, kAudioObjectPropertyScopeGlobal, kAudioObjectPropertyElementMain};
    if (!size) return AudioObjectIsPropertySettable(kAudioObjectSystemObject, &address,
                                                   writable ? writable : &(Boolean){0});
    OSStatus status = AudioObjectGetPropertyDataSize(kAudioObjectSystemObject, &address, 0, NULL, size);
    if (!status && writable) status = AudioObjectIsPropertySettable(kAudioObjectSystemObject, &address, writable);
    return status;
}

OSStatus AudioHardwareGetProperty(AudioHardwarePropertyID selector, UInt32 *size, void *data) {
    AudioObjectPropertyAddress address = {selector, kAudioObjectPropertyScopeGlobal, kAudioObjectPropertyElementMain};
    return AudioObjectGetPropertyData(kAudioObjectSystemObject, &address, 0, NULL, size, data);
}

OSStatus AudioHardwareSetProperty(AudioHardwarePropertyID selector, UInt32 size, const void *data) {
    AudioObjectPropertyAddress address = {selector, kAudioObjectPropertyScopeGlobal, kAudioObjectPropertyElementMain};
    return AudioObjectSetPropertyData(kAudioObjectSystemObject, &address, 0, NULL, size, data);
}
