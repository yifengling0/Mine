// SPDX-License-Identifier: MIT -- independently authored Vulkan compute runtime.
#include "../include/mine_vk.h"
#include "pipeline_cache.hpp"
#include "storage8_support.hpp"
#include <vulkan/vulkan.h>
#include "vulkan_instance.hpp"
#include <algorithm>
#include <atomic>
#include <chrono>
#include <cstdio>
#include <cstring>
#include <memory>
#include <mutex>
#include <stdexcept>
#include <string>
#include <unordered_map>
#include <vector>
namespace {
using Clock=std::chrono::steady_clock;
uint64_t elapsed(Clock::time_point t) {
    return std::chrono::duration_cast<std::chrono::nanoseconds>(Clock::now()-t).count();
}
struct Error:std::runtime_error {
    int status;
    Error(int s,const std::string &m):std::runtime_error(m),status(s){}
};
void need(bool b,const char *m) {if(!b)throw Error(MINE_VK_INVALID,m);}
void vkcheck(VkResult r,const char *op) {
    if(r!=VK_SUCCESS)throw Error(MINE_VK_FAILED,std::string(op)+": VkResult "+std::to_string(r));
}
template<class F> int guarded(char *d,size_t n,F f) {
    if(d&&n)d[0]=0;
    try {f();return MINE_VK_OK;}
    catch(const Error &e){if(d&&n)snprintf(d,n,"%s",e.what());return e.status;}
    catch(const std::exception &e){if(d&&n)snprintf(d,n,"%s",e.what());return MINE_VK_FAILED;}
}
struct Code {
    VkDevice device{};
    VkDescriptorSetLayout layout{};
    VkDescriptorSetLayout image_layout{};
    uint32_t set_count=1;
    VkPipelineLayout pipeline_layout{};
    VkShaderModule shader{};
    VkPipeline pipeline{};
    uint32_t local[3]{};
    std::vector<mine_air_binding> bindings;
    std::vector<mine_air_resource> resources,images;
    ~Code() {
        if(pipeline)vkDestroyPipeline(device,pipeline,nullptr);
        if(shader)vkDestroyShaderModule(device,shader,nullptr);
        if(pipeline_layout)vkDestroyPipelineLayout(device,pipeline_layout,nullptr);
        if(layout)vkDestroyDescriptorSetLayout(device,layout,nullptr);
        if(image_layout)vkDestroyDescriptorSetLayout(device,image_layout,nullptr);
    }
};
struct Device {
    VkInstance instance{};
    VkDebugUtilsMessengerEXT messenger{};
    VkPhysicalDevice physical{};
    VkPhysicalDeviceProperties properties{};
    VkPhysicalDeviceMemoryProperties memory{};
    VkDevice device{};
    VkQueue queue{};
    uint32_t family{};
    VkPipelineCache driver_cache{};
    std::string driverCachePath;
    bool driverCacheDirty=false, storage8=false;
    VkCommandPool pool{};
    VkCommandBuffer command{};
    VkFence fence{};
    std::atomic<uint32_t> errors{};
    std::mutex mutex;
    mine_vk_stats stats{};
    std::unordered_map<std::string,std::shared_ptr<Code>> codes;
    ~Device() {
        if(device) {
            vkDeviceWaitIdle(device);
            codes.clear();
            if(fence)vkDestroyFence(device,fence,nullptr);
            if(pool)vkDestroyCommandPool(device,pool,nullptr);
            if(driver_cache) {
                if(driverCacheDirty&&!driverCachePath.empty())
                    mine_pipeline_cache::save(driverCachePath,properties,mine_pipeline_cache::snapshot(device,driver_cache));
                vkDestroyPipelineCache(device,driver_cache,nullptr);
            }
            vkDestroyDevice(device,nullptr);
        }
        if(messenger) {
            auto f=(PFN_vkDestroyDebugUtilsMessengerEXT)vkGetInstanceProcAddr(instance,"vkDestroyDebugUtilsMessengerEXT");
            if(f)f(instance,messenger,nullptr);
        }
        if(instance)vkDestroyInstance(instance,nullptr);
    }
};
struct Buffer {
    std::shared_ptr<Device> owner;
    VkBuffer buffer{};
    VkDeviceMemory memory{};
    void *mapped{};
    uint64_t size{};
    ~Buffer() {
        if(mapped)vkUnmapMemory(owner->device,memory);
        if(buffer)vkDestroyBuffer(owner->device,buffer,nullptr);
        if(memory)vkFreeMemory(owner->device,memory,nullptr);
    }
};
struct Image {
    std::shared_ptr<Device> owner;
    std::shared_ptr<Buffer> staging;
    VkImage image{};
    VkImageView view{};
    VkDeviceMemory memory{};
    uint32_t width{},height{};
    ~Image(){
        if(view)vkDestroyImageView(owner->device,view,nullptr);
        if(image)vkDestroyImage(owner->device,image,nullptr);
        if(memory)vkFreeMemory(owner->device,memory,nullptr);
    }
};
struct Group {
    std::shared_ptr<Device> owner;
    std::shared_ptr<Code> code;
    std::vector<std::shared_ptr<Buffer>> buffers;
    std::vector<std::shared_ptr<Image>> images;
    VkDescriptorPool pool{};
    VkDescriptorSet set{};
    VkDescriptorSet image_set{};
    ~Group(){if(pool)vkDestroyDescriptorPool(owner->device,pool,nullptr);}
};
VKAPI_ATTR VkBool32 VKAPI_CALL debug(VkDebugUtilsMessageSeverityFlagBitsEXT severity,
        VkDebugUtilsMessageTypeFlagsEXT,const VkDebugUtilsMessengerCallbackDataEXT *data,void *user) {
    if(severity&VK_DEBUG_UTILS_MESSAGE_SEVERITY_ERROR_BIT_EXT) {
        ++*static_cast<std::atomic<uint32_t>*>(user);
        fprintf(stderr,"Vulkan validation: %s\n",data->pMessage);
    }
    return VK_FALSE;
}
void dependency(VkCommandBuffer c,VkPipelineStageFlags src,VkPipelineStageFlags dst,
        VkAccessFlags from,VkAccessFlags to) {
    VkMemoryBarrier m{VK_STRUCTURE_TYPE_MEMORY_BARRIER};
    m.srcAccessMask=from;m.dstAccessMask=to;
    vkCmdPipelineBarrier(c,src,dst,0,1,&m,0,nullptr,0,nullptr);
}
std::shared_ptr<Buffer> allocate_buffer(const std::shared_ptr<Device> &d, uint64_t size,
                                        VkBufferUsageFlags usage) {
    auto b = std::make_shared<Buffer>();
    b->owner = d;
    b->size = size;
    VkBufferCreateInfo bi{VK_STRUCTURE_TYPE_BUFFER_CREATE_INFO};
    bi.size = size;
    bi.usage = usage;
    bi.sharingMode = VK_SHARING_MODE_EXCLUSIVE;
    vkcheck(vkCreateBuffer(d->device, &bi, nullptr, &b->buffer), "vkCreateBuffer");
    VkMemoryRequirements req;
    vkGetBufferMemoryRequirements(d->device, b->buffer, &req);
    uint32_t type = 0;
    const auto flags = VK_MEMORY_PROPERTY_HOST_VISIBLE_BIT | VK_MEMORY_PROPERTY_HOST_COHERENT_BIT;
    for (; type < d->memory.memoryTypeCount; type++)
        if ((req.memoryTypeBits & (1u << type)) &&
            (d->memory.memoryTypes[type].propertyFlags & flags) == flags)
            break;
    if (type == d->memory.memoryTypeCount)
        throw Error(MINE_VK_UNSUPPORTED, "host-visible coherent memory unavailable");
    VkMemoryAllocateInfo ma{VK_STRUCTURE_TYPE_MEMORY_ALLOCATE_INFO};
    ma.allocationSize = req.size;
    ma.memoryTypeIndex = type;
    vkcheck(vkAllocateMemory(d->device, &ma, nullptr, &b->memory), "vkAllocateMemory");
    vkcheck(vkBindBufferMemory(d->device, b->buffer, b->memory, 0), "vkBindBufferMemory");
    vkcheck(vkMapMemory(d->device, b->memory, 0, VK_WHOLE_SIZE, 0, &b->mapped), "vkMapMemory");
    return b;
}
void begin_image_commands(Device &d) {
    vkcheck(vkResetCommandPool(d.device, d.pool, 0), "vkResetCommandPool");
    VkCommandBufferBeginInfo bi{VK_STRUCTURE_TYPE_COMMAND_BUFFER_BEGIN_INFO};
    bi.flags = VK_COMMAND_BUFFER_USAGE_ONE_TIME_SUBMIT_BIT;
    vkcheck(vkBeginCommandBuffer(d.command, &bi), "vkBeginCommandBuffer");
}
void finish_image_commands(Device &d) {
    vkcheck(vkEndCommandBuffer(d.command), "vkEndCommandBuffer");
    vkcheck(vkResetFences(d.device, 1, &d.fence), "vkResetFences");
    VkSubmitInfo si{VK_STRUCTURE_TYPE_SUBMIT_INFO};
    si.commandBufferCount = 1;
    si.pCommandBuffers = &d.command;
    vkcheck(vkQueueSubmit(d.queue, 1, &si, d.fence), "vkQueueSubmit");
    d.stats.queue_submits++;
    vkcheck(vkWaitForFences(d.device, 1, &d.fence, VK_TRUE, UINT64_MAX), "vkWaitForFences");
    d.stats.fence_waits++;
    if (d.errors.load())
        throw Error(MINE_VK_FAILED, "Vulkan validation reported image errors");
}
void image_barrier(Device &d, const Image &i, VkImageLayout before, VkImageLayout after,
                   VkPipelineStageFlags src, VkPipelineStageFlags dst, VkAccessFlags from,
                   VkAccessFlags to) {
    VkImageMemoryBarrier b{VK_STRUCTURE_TYPE_IMAGE_MEMORY_BARRIER};
    b.srcAccessMask = from;
    b.dstAccessMask = to;
    b.oldLayout = before;
    b.newLayout = after;
    b.srcQueueFamilyIndex = b.dstQueueFamilyIndex = VK_QUEUE_FAMILY_IGNORED;
    b.image = i.image;
    b.subresourceRange = {VK_IMAGE_ASPECT_COLOR_BIT, 0, 1, 0, 1};
    vkCmdPipelineBarrier(d.command, src, dst, 0, 0, nullptr, 0, nullptr, 1, &b);
}
} // namespace
struct mine_vk_device {std::shared_ptr<Device> object;};
struct mine_vk_buffer {std::shared_ptr<Buffer> object;};
struct mine_vk_image {std::shared_ptr<Image> object;};
struct mine_vk_pipeline {std::shared_ptr<Device> owner;std::shared_ptr<Code> object;};
struct mine_vk_group {std::shared_ptr<Group> object;};
extern "C" {
int mine_vk_device_create(uint32_t vendor,uint32_t flags,mine_vk_device **out,char *diag,size_t cap) {
    if(out)*out=nullptr;
    return guarded(diag,cap,[&] {
        need(out&&!(flags&~MINE_VK_VALIDATION),"invalid device output/flags");
        auto d=std::make_shared<Device>();
        const char *layer="VK_LAYER_KHRONOS_validation";
        const char *extension=VK_EXT_DEBUG_UTILS_EXTENSION_NAME;
        VkApplicationInfo app{VK_STRUCTURE_TYPE_APPLICATION_INFO};
        app.pApplicationName="Mine own compute backend";app.apiVersion=VK_API_VERSION_1_1;
        VkDebugUtilsMessengerCreateInfoEXT dbg{VK_STRUCTURE_TYPE_DEBUG_UTILS_MESSENGER_CREATE_INFO_EXT};
        dbg.messageSeverity=VK_DEBUG_UTILS_MESSAGE_SEVERITY_ERROR_BIT_EXT;
        dbg.messageType=VK_DEBUG_UTILS_MESSAGE_TYPE_GENERAL_BIT_EXT|VK_DEBUG_UTILS_MESSAGE_TYPE_VALIDATION_BIT_EXT|VK_DEBUG_UTILS_MESSAGE_TYPE_PERFORMANCE_BIT_EXT;
        dbg.pfnUserCallback=debug;dbg.pUserData=&d->errors;
        VkValidationFeatureEnableEXT sync=VK_VALIDATION_FEATURE_ENABLE_SYNCHRONIZATION_VALIDATION_EXT;
        VkValidationFeaturesEXT features{VK_STRUCTURE_TYPE_VALIDATION_FEATURES_EXT};
        features.enabledValidationFeatureCount=1;features.pEnabledValidationFeatures=&sync;
        features.pNext=&dbg;
        VkInstanceCreateInfo instance{VK_STRUCTURE_TYPE_INSTANCE_CREATE_INFO};
        instance.pApplicationInfo=&app;
        if(flags&MINE_VK_VALIDATION) {
            instance.pNext=&features;instance.enabledLayerCount=1;instance.ppEnabledLayerNames=&layer;
            instance.enabledExtensionCount=1;instance.ppEnabledExtensionNames=&extension;
        }
        vkcheck(mine::createVulkanInstance(instance,&d->instance),"vkCreateInstance");
        if(flags&MINE_VK_VALIDATION) {
            auto f=(PFN_vkCreateDebugUtilsMessengerEXT)vkGetInstanceProcAddr(d->instance,"vkCreateDebugUtilsMessengerEXT");
            need(f,"validation debug messenger unavailable");
            vkcheck(f(d->instance,&dbg,nullptr,&d->messenger),"vkCreateDebugUtilsMessengerEXT");
        }
        uint32_t n=0;
        vkcheck(vkEnumeratePhysicalDevices(d->instance,&n,nullptr),"vkEnumeratePhysicalDevices");
        std::vector<VkPhysicalDevice> devices(n);
        vkcheck(vkEnumeratePhysicalDevices(d->instance,&n,devices.data()),"vkEnumeratePhysicalDevices");
        for(auto p:devices) {
            VkPhysicalDeviceProperties props;
            vkGetPhysicalDeviceProperties(p,&props);
            if(props.deviceType==VK_PHYSICAL_DEVICE_TYPE_CPU||props.apiVersion<VK_API_VERSION_1_1||(vendor&&props.vendorID!=vendor))continue;
            uint32_t count=0;vkGetPhysicalDeviceQueueFamilyProperties(p,&count,nullptr);
            std::vector<VkQueueFamilyProperties> families(count);
            vkGetPhysicalDeviceQueueFamilyProperties(p,&count,families.data());
            for(uint32_t i=0;i<count;i++)if(families[i].queueCount&&(families[i].queueFlags&VK_QUEUE_COMPUTE_BIT)) {
                d->physical=p;d->properties=props;d->family=i;break;
            }
            if(d->physical)break;
        }
        if(!d->physical)throw Error(MINE_VK_UNSUPPORTED,"no matching hardware compute GPU; CPU/fallback rejected");
        vkGetPhysicalDeviceMemoryProperties(d->physical,&d->memory);
        float priority=1;
        VkDeviceQueueCreateInfo qi{VK_STRUCTURE_TYPE_DEVICE_QUEUE_CREATE_INFO};
        qi.queueFamilyIndex=d->family;qi.queueCount=1;qi.pQueuePriorities=&priority;
        VkDeviceCreateInfo ci{VK_STRUCTURE_TYPE_DEVICE_CREATE_INFO};
        ci.queueCreateInfoCount=1;ci.pQueueCreateInfos=&qi;
        const char *byteExtension = VK_KHR_8BIT_STORAGE_EXTENSION_NAME;
        uint32_t extensionCount = 0;
        vkcheck(vkEnumerateDeviceExtensionProperties(d->physical,nullptr,&extensionCount,nullptr),"enumerate device extensions");
        std::vector<VkExtensionProperties> extensions(extensionCount);
        vkcheck(vkEnumerateDeviceExtensionProperties(d->physical,nullptr,&extensionCount,extensions.data()),"read device extensions");
        VkPhysicalDevice8BitStorageFeatures byteFeatures{VK_STRUCTURE_TYPE_PHYSICAL_DEVICE_8BIT_STORAGE_FEATURES};
        if (std::any_of(extensions.begin(), extensions.end(), [&](const auto &e){return !std::strcmp(e.extensionName,byteExtension);}) &&
            mine_storage8::attach(d->physical, byteFeatures, ci)) {
            d->storage8 = true;
            ci.enabledExtensionCount = 1;
            ci.ppEnabledExtensionNames = &byteExtension;
        }
        vkcheck(vkCreateDevice(d->physical,&ci,nullptr,&d->device),"vkCreateDevice");
        vkGetDeviceQueue(d->device,d->family,0,&d->queue);
        d->driverCachePath=mine_pipeline_cache::path(d->properties,"compute");
        vkcheck(mine_pipeline_cache::create(d->device,d->properties,d->driverCachePath,&d->driver_cache),"vkCreatePipelineCache");
        VkCommandPoolCreateInfo cpi{VK_STRUCTURE_TYPE_COMMAND_POOL_CREATE_INFO};
        cpi.queueFamilyIndex=d->family;cpi.flags=VK_COMMAND_POOL_CREATE_RESET_COMMAND_BUFFER_BIT;
        vkcheck(vkCreateCommandPool(d->device,&cpi,nullptr,&d->pool),"vkCreateCommandPool");
        VkCommandBufferAllocateInfo ai{VK_STRUCTURE_TYPE_COMMAND_BUFFER_ALLOCATE_INFO};
        ai.commandPool=d->pool;ai.level=VK_COMMAND_BUFFER_LEVEL_PRIMARY;ai.commandBufferCount=1;
        vkcheck(vkAllocateCommandBuffers(d->device,&ai,&d->command),"vkAllocateCommandBuffers");
        VkFenceCreateInfo fi{VK_STRUCTURE_TYPE_FENCE_CREATE_INFO};
        vkcheck(vkCreateFence(d->device,&fi,nullptr,&d->fence),"vkCreateFence");
        *out=new mine_vk_device{d};
    });
}
void mine_vk_device_destroy(mine_vk_device *d){delete d;}
mine_vk_device_info mine_vk_device_get_info(const mine_vk_device *handle) {
    mine_vk_device_info result{};
    if(handle){auto &p=handle->object->properties;snprintf(result.name,sizeof(result.name),"%s",p.deviceName);
        result.vendor=p.vendorID;result.device=p.deviceID;result.api_version=p.apiVersion;result.driver_version=p.driverVersion;}
    return result;
}
mine_vk_stats mine_vk_device_get_stats(mine_vk_device *handle) {
    if(!handle)return {};
    auto d=handle->object;std::lock_guard lock(d->mutex);
    auto s=d->stats;s.validation_errors=d->errors.load();return s;
}
int mine_vk_buffer_create(mine_vk_device *handle,uint64_t size,mine_vk_buffer **out,char *diag,size_t cap) {
    if(out)*out=nullptr;
    return guarded(diag,cap,[&] {
        need(handle&&out&&size,"invalid shared storage buffer");
        auto d=handle->object;std::lock_guard lock(d->mutex);
        need(size<=d->properties.limits.maxStorageBufferRange,"buffer exceeds maxStorageBufferRange");
        auto b=allocate_buffer(d,size,VK_BUFFER_USAGE_STORAGE_BUFFER_BIT);
        *out=new mine_vk_buffer{b};d->stats.buffer_creates++;
    });
}
void *mine_vk_buffer_contents(mine_vk_buffer *b){return b?b->object->mapped:nullptr;}
void mine_vk_buffer_destroy(mine_vk_buffer *b){delete b;}
int mine_vk_image_create(mine_vk_device *handle, uint32_t width, uint32_t height, uint32_t format,
                         mine_vk_image **out, char *diag, size_t cap) {
    if (out)
        *out = nullptr;
    return guarded(diag, cap, [&] {
        need(handle && out && width && height, "invalid image arguments");
        if (format != MINE_AIR_IMAGE_RGBA32_FLOAT)
            throw Error(MINE_VK_UNSUPPORTED, "only RGBA32Float images are supported");
        auto d = handle->object;
        std::lock_guard lock(d->mutex);
        need(width <= d->properties.limits.maxImageDimension2D &&
                 height <= d->properties.limits.maxImageDimension2D,
             "image dimensions exceed device limits");
        VkFormatProperties fp;
        vkGetPhysicalDeviceFormatProperties(d->physical, VK_FORMAT_R32G32B32A32_SFLOAT, &fp);
        const VkFormatFeatureFlags required = VK_FORMAT_FEATURE_STORAGE_IMAGE_BIT |
                                              VK_FORMAT_FEATURE_TRANSFER_SRC_BIT |
                                              VK_FORMAT_FEATURE_TRANSFER_DST_BIT;
        if ((fp.optimalTilingFeatures & required) != required)
            throw Error(MINE_VK_UNSUPPORTED,
                        "RGBA32Float optimal storage/transfer features unavailable");
        VkImageUsageFlags usage = VK_IMAGE_USAGE_STORAGE_BIT | VK_IMAGE_USAGE_TRANSFER_SRC_BIT |
                                  VK_IMAGE_USAGE_TRANSFER_DST_BIT;
        VkImageFormatProperties ip;
        vkcheck(vkGetPhysicalDeviceImageFormatProperties(d->physical, VK_FORMAT_R32G32B32A32_SFLOAT,
                                                         VK_IMAGE_TYPE_2D, VK_IMAGE_TILING_OPTIMAL,
                                                         usage, 0, &ip),
                "vkGetPhysicalDeviceImageFormatProperties");
        uint64_t bytes = uint64_t(width) * height * 16;
        need(width <= ip.maxExtent.width && height <= ip.maxExtent.height &&
                 bytes <= ip.maxResourceSize && (ip.sampleCounts & VK_SAMPLE_COUNT_1_BIT),
             "image extent/resource exceeds format limits");
        auto image = std::make_shared<Image>();
        image->owner = d;
        image->width = width;
        image->height = height;
        VkImageCreateInfo ci{VK_STRUCTURE_TYPE_IMAGE_CREATE_INFO};
        ci.imageType = VK_IMAGE_TYPE_2D;
        ci.format = VK_FORMAT_R32G32B32A32_SFLOAT;
        ci.extent = {width, height, 1};
        ci.mipLevels = 1;
        ci.arrayLayers = 1;
        ci.samples = VK_SAMPLE_COUNT_1_BIT;
        ci.tiling = VK_IMAGE_TILING_OPTIMAL;
        ci.usage = usage;
        ci.sharingMode = VK_SHARING_MODE_EXCLUSIVE;
        ci.initialLayout = VK_IMAGE_LAYOUT_UNDEFINED;
        vkcheck(vkCreateImage(d->device, &ci, nullptr, &image->image), "vkCreateImage");
        VkMemoryRequirements memory;
        vkGetImageMemoryRequirements(d->device, image->image, &memory);
        uint32_t type = 0;
        for (; type < d->memory.memoryTypeCount; type++)
            if ((memory.memoryTypeBits & (1u << type)) &&
                (d->memory.memoryTypes[type].propertyFlags & VK_MEMORY_PROPERTY_DEVICE_LOCAL_BIT))
                break;
        if (type == d->memory.memoryTypeCount)
            for (type = 0; type < d->memory.memoryTypeCount; type++)
                if (memory.memoryTypeBits & (1u << type))
                    break;
        if (type == d->memory.memoryTypeCount)
            throw Error(MINE_VK_UNSUPPORTED, "image-compatible memory unavailable");
        VkMemoryAllocateInfo ma{VK_STRUCTURE_TYPE_MEMORY_ALLOCATE_INFO};
        ma.allocationSize = memory.size;
        ma.memoryTypeIndex = type;
        vkcheck(vkAllocateMemory(d->device, &ma, nullptr, &image->memory),
                "vkAllocateMemory(image)");
        vkcheck(vkBindImageMemory(d->device, image->image, image->memory, 0), "vkBindImageMemory");
        VkImageViewCreateInfo view{VK_STRUCTURE_TYPE_IMAGE_VIEW_CREATE_INFO};
        view.image = image->image;
        view.viewType = VK_IMAGE_VIEW_TYPE_2D;
        view.format = ci.format;
        view.subresourceRange = {VK_IMAGE_ASPECT_COLOR_BIT, 0, 1, 0, 1};
        vkcheck(vkCreateImageView(d->device, &view, nullptr, &image->view), "vkCreateImageView");
        image->staging = allocate_buffer(
            d, bytes, VK_BUFFER_USAGE_TRANSFER_SRC_BIT | VK_BUFFER_USAGE_TRANSFER_DST_BIT);
        begin_image_commands(*d);
        image_barrier(*d, *image, VK_IMAGE_LAYOUT_UNDEFINED, VK_IMAGE_LAYOUT_GENERAL,
                      VK_PIPELINE_STAGE_TOP_OF_PIPE_BIT, VK_PIPELINE_STAGE_COMPUTE_SHADER_BIT, 0,
                      VK_ACCESS_SHADER_READ_BIT | VK_ACCESS_SHADER_WRITE_BIT);
        finish_image_commands(*d);
        *out = new mine_vk_image{image};
    });
}
void mine_vk_image_destroy(mine_vk_image *image) { delete image; }
int mine_vk_image_write(mine_vk_image *handle, const void *data, size_t bytes, char *diag,
                        size_t cap) {
    return guarded(diag, cap, [&] {
        need(handle && data, "invalid image upload pointer");
        auto image = handle->object;
        auto d = image->owner;
        std::lock_guard lock(d->mutex);
        need(bytes == image->staging->size,
             "image upload must contain exactly packed RGBA32Float pixels");
        memcpy(image->staging->mapped, data, bytes);
        begin_image_commands(*d);
        dependency(d->command, VK_PIPELINE_STAGE_HOST_BIT, VK_PIPELINE_STAGE_TRANSFER_BIT,
                   VK_ACCESS_HOST_WRITE_BIT, VK_ACCESS_TRANSFER_READ_BIT);
        image_barrier(*d, *image, VK_IMAGE_LAYOUT_GENERAL, VK_IMAGE_LAYOUT_TRANSFER_DST_OPTIMAL,
                      VK_PIPELINE_STAGE_COMPUTE_SHADER_BIT | VK_PIPELINE_STAGE_TRANSFER_BIT,
                      VK_PIPELINE_STAGE_TRANSFER_BIT,
                      VK_ACCESS_SHADER_READ_BIT | VK_ACCESS_SHADER_WRITE_BIT |
                          VK_ACCESS_TRANSFER_READ_BIT | VK_ACCESS_TRANSFER_WRITE_BIT,
                      VK_ACCESS_TRANSFER_WRITE_BIT);
        VkBufferImageCopy copy{};
        copy.imageSubresource = {VK_IMAGE_ASPECT_COLOR_BIT, 0, 0, 1};
        copy.imageExtent = {image->width, image->height, 1};
        vkCmdCopyBufferToImage(d->command, image->staging->buffer, image->image,
                               VK_IMAGE_LAYOUT_TRANSFER_DST_OPTIMAL, 1, &copy);
        image_barrier(*d, *image, VK_IMAGE_LAYOUT_TRANSFER_DST_OPTIMAL, VK_IMAGE_LAYOUT_GENERAL,
                      VK_PIPELINE_STAGE_TRANSFER_BIT, VK_PIPELINE_STAGE_COMPUTE_SHADER_BIT,
                      VK_ACCESS_TRANSFER_WRITE_BIT,
                      VK_ACCESS_SHADER_READ_BIT | VK_ACCESS_SHADER_WRITE_BIT);
        finish_image_commands(*d);
    });
}
int mine_vk_image_read(mine_vk_image *handle, void *data, size_t bytes, char *diag, size_t cap) {
    return guarded(diag, cap, [&] {
        need(handle && data, "invalid image download pointer");
        auto image = handle->object;
        auto d = image->owner;
        std::lock_guard lock(d->mutex);
        need(bytes == image->staging->size,
             "image download must contain exactly packed RGBA32Float pixels");
        begin_image_commands(*d);
        image_barrier(*d, *image, VK_IMAGE_LAYOUT_GENERAL, VK_IMAGE_LAYOUT_TRANSFER_SRC_OPTIMAL,
                      VK_PIPELINE_STAGE_COMPUTE_SHADER_BIT | VK_PIPELINE_STAGE_TRANSFER_BIT,
                      VK_PIPELINE_STAGE_TRANSFER_BIT,
                      VK_ACCESS_SHADER_WRITE_BIT | VK_ACCESS_TRANSFER_WRITE_BIT,
                      VK_ACCESS_TRANSFER_READ_BIT);
        VkBufferImageCopy copy{};
        copy.imageSubresource = {VK_IMAGE_ASPECT_COLOR_BIT, 0, 0, 1};
        copy.imageExtent = {image->width, image->height, 1};
        vkCmdCopyImageToBuffer(d->command, image->image, VK_IMAGE_LAYOUT_TRANSFER_SRC_OPTIMAL,
                               image->staging->buffer, 1, &copy);
        dependency(d->command, VK_PIPELINE_STAGE_TRANSFER_BIT, VK_PIPELINE_STAGE_HOST_BIT,
                   VK_ACCESS_TRANSFER_WRITE_BIT, VK_ACCESS_HOST_READ_BIT);
        image_barrier(*d, *image, VK_IMAGE_LAYOUT_TRANSFER_SRC_OPTIMAL, VK_IMAGE_LAYOUT_GENERAL,
                      VK_PIPELINE_STAGE_TRANSFER_BIT, VK_PIPELINE_STAGE_COMPUTE_SHADER_BIT,
                      VK_ACCESS_TRANSFER_READ_BIT,
                      VK_ACCESS_SHADER_READ_BIT | VK_ACCESS_SHADER_WRITE_BIT);
        finish_image_commands(*d);
        memcpy(data, image->staging->mapped, bytes);
    });
}
int mine_vk_pipeline_create(mine_vk_device *handle,const mine_air_module *module,mine_vk_pipeline **out,char *diag,size_t cap) {
    if(out)*out=nullptr;
    return guarded(diag,cap,[&] {
        need(handle&&module&&out,"invalid pipeline arguments");
        const auto requirements=mine_air_module_requirements(module);
        if((requirements&MINE_AIR_REQUIRE_STORAGE8) && !handle->object->storage8)
            throw Error(MINE_VK_UNSUPPORTED,"AIR byte buffer requires storageBuffer8BitAccess");
        if(requirements&~(MINE_AIR_REQUIRE_FULL_WORKGROUPS|MINE_AIR_REQUIRE_STORAGE8))throw Error(MINE_VK_UNSUPPORTED,"strict half AIR requires the existing gfx Device public Metal path");
        need(!mine_air_module_flags(module),"bounds-aware AIR requires the same-device gfx compute command protocol");
        auto d=handle->object;std::lock_guard lock(d->mutex);
        size_t size=0,count=0,resourceCount=0;
        auto words=mine_air_module_words(module,&size);
        auto bindings=mine_air_module_bindings(module,&count);
        auto resources=mine_air_module_resources(module,&resourceCount);
        auto local=mine_air_module_local_size(module);
        const char *entry=mine_air_module_entry(module);
        need(words&&size&&size%4==0&&entry&&local&&(!count||bindings)&&resources&&resourceCount,"empty or invalid AIR module");
        auto &limits=d->properties.limits;
        if (mine_air_module_dynamic_threadgroup_mask(module)) throw Error(MINE_VK_INVALID,"compute requires dispatch-time threadgroup memory lengths");
        if(mine_air_module_workgroup_bytes(module)>limits.maxComputeSharedMemorySize)
            throw Error(MINE_VK_UNSUPPORTED,"total threadgroup memory exceeds device limit");
        need(count<=limits.maxPerStageDescriptorStorageBuffers&&count<=limits.maxDescriptorSetStorageBuffers,"too many buffer bindings for device");
        size_t imageCount=0;
        for(size_t n=0;n<resourceCount;n++){
            auto&r=resources[n];
            if(r.kind==MINE_AIR_RESOURCE_IMAGE_2D){need(r.descriptor_set==1&&r.image_format==MINE_AIR_IMAGE_RGBA32_FLOAT&&r.scalar_kind==MINE_AIR_F32&&r.components==4,"unsupported image descriptor metadata");imageCount++;}
            else need(r.kind==MINE_AIR_RESOURCE_BUFFER&&r.descriptor_set==0,"unsupported resource kind/set");
        }
        need(imageCount<=limits.maxPerStageDescriptorStorageImages&&imageCount<=limits.maxDescriptorSetStorageImages&&resourceCount<=limits.maxPerStageResources,"too many image/resource bindings for device");
        if(imageCount)need(limits.maxBoundDescriptorSets>=2,"texture set 1 unavailable on device");
        uint64_t product=1;
        for(int i=0;i<3;i++){need(local[i]&&local[i]<=limits.maxComputeWorkGroupSize[i],"local size exceeds device");product*=local[i];}
        need(product<=limits.maxComputeWorkGroupInvocations,"local invocation count exceeds device");
        uint64_t lengths[4]={size,strlen(entry),count,resourceCount};
        std::string key(reinterpret_cast<const char*>(lengths),sizeof lengths);
        key.append(reinterpret_cast<const char*>(words),size);
        key.append(entry,strlen(entry)+1);key.append(reinterpret_cast<const char*>(local),3*sizeof(uint32_t));
        if(count)key.append(reinterpret_cast<const char*>(bindings),count*sizeof(mine_air_binding));
        key.append(reinterpret_cast<const char*>(resources),resourceCount*sizeof(mine_air_resource));
        auto found=d->codes.find(key);
        if(found!=d->codes.end()){*out=new mine_vk_pipeline{d,found->second};d->stats.pipeline_hits++;return;}
        auto code=std::make_shared<Code>();code->device=d->device;
        std::copy_n(local,3,code->local);if(count)code->bindings.assign(bindings,bindings+count);code->resources.assign(resources,resources+resourceCount);
        for(auto&r:code->resources)if(r.kind==MINE_AIR_RESOURCE_IMAGE_2D)code->images.push_back(r);
        std::vector<VkDescriptorSetLayoutBinding> desc;
        for(auto &b:code->bindings){need(b.descriptor_set==0,"only descriptor set zero is supported");
            desc.push_back({b.binding,VK_DESCRIPTOR_TYPE_STORAGE_BUFFER,1,VK_SHADER_STAGE_COMPUTE_BIT,nullptr});}
        VkDescriptorSetLayoutCreateInfo li{VK_STRUCTURE_TYPE_DESCRIPTOR_SET_LAYOUT_CREATE_INFO};li.bindingCount=count;li.pBindings=desc.data();
        vkcheck(vkCreateDescriptorSetLayout(d->device,&li,nullptr,&code->layout),"vkCreateDescriptorSetLayout");
        std::vector<VkDescriptorSetLayoutBinding>imageDesc;for(auto&r:code->images)imageDesc.push_back({r.binding,VK_DESCRIPTOR_TYPE_STORAGE_IMAGE,1,VK_SHADER_STAGE_COMPUTE_BIT,nullptr});
        if(imageCount){li.bindingCount=imageCount;li.pBindings=imageDesc.data();vkcheck(vkCreateDescriptorSetLayout(d->device,&li,nullptr,&code->image_layout),"vkCreateDescriptorSetLayout(image)");code->set_count=2;}
        VkDescriptorSetLayout layouts[2]{code->layout,code->image_layout};
        VkPipelineLayoutCreateInfo pi{VK_STRUCTURE_TYPE_PIPELINE_LAYOUT_CREATE_INFO};pi.setLayoutCount=code->set_count;pi.pSetLayouts=layouts;
        vkcheck(vkCreatePipelineLayout(d->device,&pi,nullptr,&code->pipeline_layout),"vkCreatePipelineLayout");
        VkShaderModuleCreateInfo si{VK_STRUCTURE_TYPE_SHADER_MODULE_CREATE_INFO};si.codeSize=size;si.pCode=words;
        vkcheck(vkCreateShaderModule(d->device,&si,nullptr,&code->shader),"vkCreateShaderModule");
        VkComputePipelineCreateInfo ci{VK_STRUCTURE_TYPE_COMPUTE_PIPELINE_CREATE_INFO};
        ci.stage.sType=VK_STRUCTURE_TYPE_PIPELINE_SHADER_STAGE_CREATE_INFO;ci.stage.stage=VK_SHADER_STAGE_COMPUTE_BIT;
        ci.stage.module=code->shader;ci.stage.pName=entry;ci.layout=code->pipeline_layout;
        vkcheck(vkCreateComputePipelines(d->device,d->driver_cache,1,&ci,nullptr,&code->pipeline),"vkCreateComputePipelines");
        d->driverCacheDirty=true;
        d->codes.emplace(std::move(key),code);*out=new mine_vk_pipeline{d,code};d->stats.pipeline_creates++;
    });
}
void mine_vk_pipeline_destroy(mine_vk_pipeline *p){delete p;}
int mine_vk_group_create(mine_vk_pipeline *pipeline,const mine_vk_buffer_binding *bindings,size_t count,mine_vk_group **out,char *diag,size_t cap) {
    return mine_vk_group_create_resources(pipeline,bindings,count,nullptr,0,out,diag,cap);
}
int mine_vk_group_create_resources(mine_vk_pipeline *pipeline,const mine_vk_buffer_binding *bindings,size_t count,const mine_vk_image_binding*imageBindings,size_t imageCount,mine_vk_group **out,char *diag,size_t cap) {
    if(out)*out=nullptr;
    return guarded(diag,cap,[&] {
        need(pipeline&&(!count||bindings)&&(!imageCount||imageBindings)&&out&&count==pipeline->object->bindings.size()&&imageCount==pipeline->object->images.size(),"invalid binding group or missing resources");
        auto d=pipeline->owner;std::lock_guard lock(d->mutex);
        auto g=std::make_shared<Group>();g->owner=d;g->code=pipeline->object;
        std::vector<VkDescriptorBufferInfo> infos(count);
        std::vector<VkWriteDescriptorSet> writes(count);
        for(size_t i=0;i<count;i++) {
            auto meta=g->code->bindings[i];size_t index=count;
            for(size_t j=0;j<count;j++)if(bindings[j].binding==meta.binding){need(index==count,"duplicate buffer binding");index=j;}
            need(index!=count,"missing required buffer binding");
            auto &b=bindings[index];need(b.buffer,"null bound buffer");auto object=b.buffer->object;
            need(object->owner==d&&b.size&&b.offset<=object->size&&b.size<=object->size-b.offset,"bound range/device invalid");
            need(b.offset%d->properties.limits.minStorageBufferOffsetAlignment==0&&b.size%meta.stride==0,"bound range alignment invalid");
            need(b.size<=d->properties.limits.maxStorageBufferRange,"bound range exceeds device");
            g->buffers.push_back(object);infos[i]={object->buffer,b.offset,b.size};
        }
        std::vector<VkDescriptorImageInfo>imageInfos(imageCount);
        for(size_t i=0;i<imageCount;i++){
            auto&r=g->code->images[i];size_t index=imageCount;
            for(size_t j=0;j<imageCount;j++)if(imageBindings[j].binding==r.binding){need(index==imageCount,"duplicate image binding");index=j;}
            need(index!=imageCount&&imageBindings[index].image,"missing required image binding");auto image=imageBindings[index].image->object;
            need(image->owner==d,"bound image belongs to another device");g->images.push_back(image);imageInfos[i]={VK_NULL_HANDLE,image->view,VK_IMAGE_LAYOUT_GENERAL};
        }
        std::vector<VkDescriptorPoolSize>ps;
        if(count)ps.push_back({VK_DESCRIPTOR_TYPE_STORAGE_BUFFER,uint32_t(count)});
        if(imageCount)ps.push_back({VK_DESCRIPTOR_TYPE_STORAGE_IMAGE,uint32_t(imageCount)});
        VkDescriptorPoolCreateInfo pi{VK_STRUCTURE_TYPE_DESCRIPTOR_POOL_CREATE_INFO};pi.maxSets=g->code->set_count;pi.poolSizeCount=ps.size();pi.pPoolSizes=ps.data();
        vkcheck(vkCreateDescriptorPool(d->device,&pi,nullptr,&g->pool),"vkCreateDescriptorPool");
        VkDescriptorSetLayout layouts[2]{g->code->layout,g->code->image_layout};VkDescriptorSet sets[2]{};
        VkDescriptorSetAllocateInfo ai{VK_STRUCTURE_TYPE_DESCRIPTOR_SET_ALLOCATE_INFO};ai.descriptorPool=g->pool;ai.descriptorSetCount=g->code->set_count;ai.pSetLayouts=layouts;
        vkcheck(vkAllocateDescriptorSets(d->device,&ai,sets),"vkAllocateDescriptorSets");g->set=sets[0];g->image_set=sets[1];
        for(size_t i=0;i<count;i++){writes[i].sType=VK_STRUCTURE_TYPE_WRITE_DESCRIPTOR_SET;writes[i].dstSet=g->set;
            writes[i].dstBinding=g->code->bindings[i].binding;writes[i].descriptorCount=1;writes[i].descriptorType=VK_DESCRIPTOR_TYPE_STORAGE_BUFFER;writes[i].pBufferInfo=&infos[i];}
        vkUpdateDescriptorSets(d->device,uint32_t(count),writes.data(),0,nullptr);
        writes.assign(imageCount,{});
        for(size_t i=0;i<imageCount;i++){writes[i].sType=VK_STRUCTURE_TYPE_WRITE_DESCRIPTOR_SET;writes[i].dstSet=g->image_set;writes[i].dstBinding=g->code->images[i].binding;writes[i].descriptorCount=1;writes[i].descriptorType=VK_DESCRIPTOR_TYPE_STORAGE_IMAGE;writes[i].pImageInfo=&imageInfos[i];}
        vkUpdateDescriptorSets(d->device,uint32_t(imageCount),writes.data(),0,nullptr);
        *out=new mine_vk_group{g};d->stats.group_creates++;
    });
}
void mine_vk_group_destroy(mine_vk_group *g){delete g;}
int mine_vk_execute(mine_vk_device *handle,const mine_vk_dispatch *dispatches,size_t count,mine_vk_timing *timing,char *diag,size_t cap) {
    if(timing)*timing={};
    return guarded(diag,cap,[&] {
        need(handle&&dispatches&&count,"empty or invalid batch");
        auto d=handle->object;std::lock_guard lock(d->mutex);
        // Validate the complete batch before mutating any Vulkan command state.
        std::vector<std::shared_ptr<Group>> retained;retained.reserve(count);
        for(size_t i=0;i<count;i++) {
            need(dispatches[i].group,"null dispatch group");auto g=dispatches[i].group->object;
            need(g->owner==d,"dispatch group belongs to another device");
            for(int k=0;k<3;k++)need(dispatches[i].groups[k]&&dispatches[i].groups[k]<=d->properties.limits.maxComputeWorkGroupCount[k],"group count exceeds device");
            retained.push_back(g);
        }
        auto start=Clock::now();
        vkcheck(vkResetCommandPool(d->device,d->pool,0),"vkResetCommandPool");
        VkCommandBufferBeginInfo bi{VK_STRUCTURE_TYPE_COMMAND_BUFFER_BEGIN_INFO};bi.flags=VK_COMMAND_BUFFER_USAGE_ONE_TIME_SUBMIT_BIT;
        vkcheck(vkBeginCommandBuffer(d->command,&bi),"vkBeginCommandBuffer");
        dependency(d->command,VK_PIPELINE_STAGE_HOST_BIT|VK_PIPELINE_STAGE_COMPUTE_SHADER_BIT,VK_PIPELINE_STAGE_COMPUTE_SHADER_BIT,
                VK_ACCESS_HOST_WRITE_BIT|VK_ACCESS_SHADER_WRITE_BIT,VK_ACCESS_SHADER_READ_BIT|VK_ACCESS_SHADER_WRITE_BIT);
        std::unordered_map<void*,uint32_t> previous;
        Code *bound=nullptr;
        uint64_t barriers=0;
        for(size_t i=0;i<count;i++) {
            auto &g=retained[i];std::unordered_map<void*,uint32_t> current;
            for(size_t j=0;j<g->buffers.size();j++)current[g->buffers[j].get()]|=g->code->bindings[j].access;
            for(size_t j=0;j<g->images.size();j++)current[g->images[j].get()]|=g->code->images[j].access;
            bool hazard=false;
            for(auto [buffer,access]:current){auto found=previous.find(buffer);
                if(found!=previous.end()&&((access|found->second)&MINE_AIR_WRITE))hazard=true;}
            if(hazard) {
                dependency(d->command,VK_PIPELINE_STAGE_COMPUTE_SHADER_BIT,VK_PIPELINE_STAGE_COMPUTE_SHADER_BIT,
                        VK_ACCESS_SHADER_WRITE_BIT,VK_ACCESS_SHADER_READ_BIT|VK_ACCESS_SHADER_WRITE_BIT);
                previous.clear();barriers++;
            }
            for(auto [buffer,access]:current)previous[buffer]|=access;
            if(bound!=g->code.get()){vkCmdBindPipeline(d->command,VK_PIPELINE_BIND_POINT_COMPUTE,g->code->pipeline);bound=g->code.get();}
            VkDescriptorSet sets[2]{g->set,g->image_set};
            vkCmdBindDescriptorSets(d->command,VK_PIPELINE_BIND_POINT_COMPUTE,g->code->pipeline_layout,0,g->code->set_count,sets,0,nullptr);
            vkCmdDispatch(d->command,dispatches[i].groups[0],dispatches[i].groups[1],dispatches[i].groups[2]);
        }
        dependency(d->command,VK_PIPELINE_STAGE_COMPUTE_SHADER_BIT,VK_PIPELINE_STAGE_HOST_BIT,VK_ACCESS_SHADER_WRITE_BIT,VK_ACCESS_HOST_READ_BIT);
        vkcheck(vkEndCommandBuffer(d->command),"vkEndCommandBuffer");
        auto encoded=elapsed(start);
        vkcheck(vkResetFences(d->device,1,&d->fence),"vkResetFences");
        VkSubmitInfo si{VK_STRUCTURE_TYPE_SUBMIT_INFO};si.commandBufferCount=1;si.pCommandBuffers=&d->command;
        start=Clock::now();vkcheck(vkQueueSubmit(d->queue,1,&si,d->fence),"vkQueueSubmit");
        d->stats.queue_submits++;d->stats.dispatches+=count;d->stats.dependency_barriers+=barriers;
        vkcheck(vkWaitForFences(d->device,1,&d->fence,VK_TRUE,UINT64_MAX),"vkWaitForFences");d->stats.fence_waits++;
        if(timing){timing->encode_ns=encoded;timing->submit_wait_ns=elapsed(start);}
        if(d->errors.load())throw Error(MINE_VK_FAILED,"Vulkan validation reported errors");
    });
}
} // extern C
