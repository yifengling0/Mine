// SPDX-License-Identifier: MIT
#include "../../../sdk/include/mine/sound_abi.h"
#include <ohaudio/native_audio_routing_manager.h>
#include <ohaudio/native_audio_volume_manager.h>
#include <algorithm>
#include <charconv>
#include <cstdio>
#include <cstring>
#include <dlfcn.h>
#include <string_view>

namespace mine::ohos {
namespace {
struct DeviceList {
    OH_AudioRoutingManager *manager = nullptr;
    OH_AudioDeviceDescriptorArray *devices = nullptr;
    explicit DeviceList(bool preferred = false) {
        if (OH_AudioManager_GetAudioRoutingManager(&manager) != AUDIOCOMMON_RESULT_SUCCESS) return;
        if (preferred) OH_AudioRoutingManager_GetPreferredOutputDevice(manager, AUDIOSTREAM_USAGE_MUSIC, &devices);
        else OH_AudioRoutingManager_GetDevices(manager, AUDIO_DEVICE_FLAG_OUTPUT, &devices);
    }
    ~DeviceList() { if (devices) OH_AudioRoutingManager_ReleaseDevices(manager, devices); }
    DeviceList(const DeviceList &) = delete;
    DeviceList &operator=(const DeviceList &) = delete;
    uint32_t size() const { return devices ? devices->size : 0; }
    OH_AudioDeviceDescriptor *at(uint32_t index) const { return devices->descriptors[index]; }
};

constexpr uint32_t firstDevice = 16;
constexpr std::string_view uidPrefix = "mine:ohos:output:";

uint32_t deviceId(OH_AudioDeviceDescriptor *device) {
    uint32_t identifier = 0;
    if (device && OH_AudioDeviceDescriptor_GetDeviceId(device, &identifier) == AUDIOCOMMON_RESULT_SUCCESS &&
        identifier <= UINT32_MAX - firstDevice) return identifier + firstDevice;
    return 0;
}
OH_AudioDeviceDescriptor *findDevice(const DeviceList &list, uint32_t id) {
    for (uint32_t index = 0; index < list.size(); ++index)
        if (id && deviceId(list.at(index)) == id) return list.at(index);
    return nullptr;
}
int defaultDevice(uint32_t *device) {
    if (!device) return MINE_SOUND_FAILED;
    *device = 0;
    DeviceList list(true);
    for (uint32_t index = 0; index < list.size(); ++index) {
        *device = deviceId(list.at(index));
        if (*device) return MINE_SOUND_OK;
    }
    return MINE_SOUND_OFFLINE;
}
int allDevices(uint32_t *output, uint32_t *count) {
    if (!count) return MINE_SOUND_FAILED;
    DeviceList list;
    uint32_t capacity = output ? *count : 0;
    *count = 0;
    for (uint32_t index = 0; index < list.size(); ++index) if (deviceId(list.at(index))) ++*count;
    if (!output) return MINE_SOUND_OK;
    if (capacity < *count) return MINE_SOUND_FAILED;
    for (uint32_t index = 0; index < list.size(); ++index)
        if (auto id = deviceId(list.at(index))) *output++ = id;
    return MINE_SOUND_OK;
}
int deviceInfo(uint32_t id, mine_sound_device_info *output) {
    if (!output) return MINE_SOUND_FAILED;
    DeviceList list;
    auto *device = findDevice(list, id);
    if (!device) return MINE_SOUND_UNKNOWN_DEVICE;
    *output = {};
    uint32_t *rates = nullptr, *channels = nullptr, count = 0;
    if (OH_AudioDeviceDescriptor_GetDeviceSampleRates(device, &rates, &count) == AUDIOCOMMON_RESULT_SUCCESS && rates && count)
        output->sample_rate = rates[0];
    if (OH_AudioDeviceDescriptor_GetDeviceChannelCounts(device, &channels, &count) == AUDIOCOMMON_RESULT_SUCCESS && channels && count)
        output->channels = channels[0];
    char *name = nullptr;
    if (OH_AudioDeviceDescriptor_GetDeviceDisplayName(device, &name) != AUDIOCOMMON_RESULT_SUCCESS || !name || !*name)
        OH_AudioDeviceDescriptor_GetDeviceName(device, &name);
    std::snprintf(output->name, sizeof(output->name), "%s", name && *name ? name : "HarmonyOS audio output");
    OH_AudioDevice_Type type = AUDIO_DEVICE_TYPE_INVALID;
    if (OH_AudioDeviceDescriptor_GetDeviceType(device, &type) == AUDIOCOMMON_RESULT_SUCCESS)
        output->data_source = static_cast<uint32_t>(type);
    return MINE_SOUND_OK;
}
int deviceUID(uint32_t id, char *output, uint32_t *size) {
    if (!size) return MINE_SOUND_FAILED;
    DeviceList list;
    if (!findDevice(list, id)) return MINE_SOUND_UNKNOWN_DEVICE;
    char uid[48];
    uint32_t required = static_cast<uint32_t>(std::snprintf(uid, sizeof(uid), "%.*s%u",
        static_cast<int>(uidPrefix.size()), uidPrefix.data(), id)) + 1;
    if (output && *size < required) { *size = required; return MINE_SOUND_FAILED; }
    *size = required;
    if (output) std::memcpy(output, uid, required);
    return MINE_SOUND_OK;
}
int deviceForUID(const char *uid, uint32_t *output) {
    if (!output) return MINE_SOUND_FAILED;
    std::string_view name = uid ? uid : "";
    if (!name.starts_with(uidPrefix)) return MINE_SOUND_UNKNOWN_DEVICE;
    name.remove_prefix(uidPrefix.size());
    uint32_t id = 0;
    const auto parsed = std::from_chars(name.begin(), name.end(), id);
    DeviceList list;
    if (parsed.ec != std::errc{} || parsed.ptr != name.end() || !findDevice(list, id)) return MINE_SOUND_UNKNOWN_DEVICE;
    *output = id;
    return MINE_SOUND_OK;
}
int deviceVolume(uint32_t id, uint32_t channel, float *output, int set) {
    if (!output || set) return MINE_SOUND_FAILED;
    if (channel) return MINE_SOUND_UNKNOWN_CHANNEL;
    uint32_t active = 0;
    if (defaultDevice(&active) || id != active) return MINE_SOUND_UNKNOWN_DEVICE;
    // Volume manager was introduced after the app's minimum platform version.
    static const auto manager = reinterpret_cast<decltype(&OH_AudioManager_GetAudioVolumeManager)>(
        dlsym(RTLD_DEFAULT, "OH_AudioManager_GetAudioVolumeManager"));
    static const auto get = reinterpret_cast<decltype(&OH_AudioVolumeManager_GetVolumeByUsage)>(
        dlsym(RTLD_DEFAULT, "OH_AudioVolumeManager_GetVolumeByUsage"));
    static const auto max = reinterpret_cast<decltype(&OH_AudioVolumeManager_GetMaxVolumeByUsage)>(
        dlsym(RTLD_DEFAULT, "OH_AudioVolumeManager_GetMaxVolumeByUsage"));
    OH_AudioVolumeManager *handle = nullptr;
    int32_t value = 0, maximum = 0;
    if (!manager || !get || !max || manager(&handle) != AUDIOCOMMON_RESULT_SUCCESS ||
        get(handle, AUDIOSTREAM_USAGE_MUSIC, &value) != AUDIOCOMMON_RESULT_SUCCESS ||
        max(handle, AUDIOSTREAM_USAGE_MUSIC, &maximum) != AUDIOCOMMON_RESULT_SUCCESS || maximum <= 0) return MINE_SOUND_FAILED;
    *output = std::clamp(static_cast<float>(value) / maximum, 0.f, 1.f);
    return MINE_SOUND_OK;
}
} // namespace

uintptr_t nativeSoundExport(std::string_view name) {
    if (name == "default") return reinterpret_cast<uintptr_t>(&defaultDevice);
    if (name == "devices") return reinterpret_cast<uintptr_t>(&allDevices);
    if (name == "info") return reinterpret_cast<uintptr_t>(&deviceInfo);
    if (name == "device_uid") return reinterpret_cast<uintptr_t>(&deviceUID);
    if (name == "device_for_uid") return reinterpret_cast<uintptr_t>(&deviceForUID);
    if (name == "volume") return reinterpret_cast<uintptr_t>(&deviceVolume);
    return 0;
}
} // namespace mine::ohos
