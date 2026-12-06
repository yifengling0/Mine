// SPDX-License-Identifier: MIT -- own private Vulkan graphics backend.
#include <mine_gfx.h>
#include <mine_gfx_video.h>
#include <mine_tensor.h>
#include "tensor_layout.hpp"
#include "tensor_state.hpp"
#include "compute_layout.hpp"
#include "sequence_policy.hpp"
#include "float16_support.hpp"
#include "storage8_support.hpp"
#include "pipeline_cache.hpp"
#include "vulkan_instance.hpp"
#include <algorithm>
#include <array>
#include <atomic>
#include <bit>
#include <bitset>
#include <cerrno>
#include <chrono>
#include <cmath>
#include <condition_variable>
#include <cstdio>
#include <cstdlib>
#include <cstring>
#include <exception>
#include <iterator>
#include <glslang/SPIRV/spirv.hpp11>
#include <spirv-tools/libspirv.hpp>
#include <list>
#include <map>
#include <memory>
#include <memory_resource>
#include <mutex>
#include "sha256.hpp"
#include <set>
#include <stdexcept>
#include <string>
#include <thread>
#include <vector>
#include <utility>
#include <vulkan/vulkan.h>
#include <drm.h>
#include <drm_fourcc.h>
#include <sys/stat.h>
#include <fcntl.h>
#include <linux/sync_file.h>
#include <poll.h>
#include <sys/ioctl.h>
#include <sys/mman.h>
#include <sys/random.h>
#include <sys/socket.h>
#include <sys/sysmacros.h>
#include <sys/time.h>
#include <sys/un.h>
#include <unistd.h>
namespace {
using Clock = std::chrono::steady_clock;
static uint64_t ns(Clock::time_point t) {
    return std::chrono::duration_cast<std::chrono::nanoseconds>(Clock::now() - t).count();
}
static std::array<std::atomic<uint64_t>, 6> live{};
struct Track {
    unsigned kind;
    explicit Track(unsigned k) : kind(k) {
        live[k]++;
    }
    ~Track() {
        live[kind]--;
    }
};
struct Error : std::runtime_error {
    int code;
    Error(int c, const std::string &s) : runtime_error(s), code(c) {}
};
void need(bool yes, const char *s) {
    if (!yes)
        throw Error(MINE_GFX_INVALID, s);
}
void vkcheck(VkResult r, const char *s) {
    if (r != VK_SUCCESS)
        throw Error(MINE_GFX_FAILED, std::string(s) + ": " + std::to_string(r));
}
template <class F> int guarded(char *d, size_t n, F f) {
    if (d && n)
        d[0] = 0;
    try {
        f();
        return MINE_GFX_OK;
    } catch (const Error &e) {
        if (d && n)
            snprintf(d, n, "%s", e.what());
        return e.code;
    } catch (const std::exception &e) {
        if (d && n)
            snprintf(d, n, "%s", e.what());
        return MINE_GFX_FAILED;
    }
}
struct Code;
struct Command;
struct OrderedSubmission {
    std::shared_ptr<Command> command;
    size_t next = 0;
};
constexpr int commandQueued = 4; // Internal state, reported as encoding until scheduled.
bool commandSubmitted(int state) {
    return state == MINE_GFX_SUBMITTED || state == MINE_GFX_COMPLETED;
}
struct HostMemory {
    void *bytes=nullptr;
    size_t size=0,allocation=0;
    bool mapped=false;
    std::mutex mutex;
    std::weak_ptr<Command> pending;
    std::atomic_bool failed=false;
    ~HostMemory() {
        if (mapped) munmap(bytes,allocation);
        else std::free(bytes);
    }
};
struct Target;
struct Device;
struct TensorProgram;
struct ScaleProgram;
struct TemporalProgram;
struct ScaleCommand;
struct TemporalCommand;
struct TensorCommand;
struct ComputeCode;
struct ComputeBatch;
struct VideoEncodeProgram;
struct ExternalRead {
    std::shared_ptr<Target> target;
    int fd=-1,importFd=-1;
    ~ExternalRead(){if(fd>=0)close(fd);if(importFd>=0)close(importFd);}
};
struct Wake {
    std::mutex mutex;
    std::condition_variable cv;
    bool stopping = false, processExit = false;
    uint64_t event = 0;
    Clock::time_point peerFocusRequest{};
};
// An asynchronous retire can own the last Device reference. Keep the
// joinable thread outside Device so process shutdown can join even a worker
// that destroys its own Device, before Vulkan layers tear down their globals.
struct ReaperRegistry {
    struct Worker { std::weak_ptr<Wake> wake; std::thread thread; };
    std::mutex mutex;
    std::list<Worker> workers;
    std::set<PFN_vkVoidFunction> drivers;
    const pid_t process = getpid();
    static ReaperRegistry &instance() {
        // Static client destructors can release handles after the last worker
        // joined. Keep the empty registry available. A fork child must never
        // acquire a mutex or join a vanished thread inherited from its parent.
        static std::atomic<ReaperRegistry *> current{nullptr};
        auto *registry = current.load();
        if (!registry || registry->process != getpid()) {
            auto fresh = std::make_unique<ReaperRegistry>();
            if (current.compare_exchange_strong(registry, fresh.get())) registry = fresh.release();
        }
        return *registry;
    }
    static void shutdown() {
        auto &registry=instance();
        std::list<Worker> workers;
        {
            std::lock_guard lock(registry.mutex);
            workers.swap(registry.workers);
            registry.drivers.clear();
        }
        for (auto &worker:workers) if (auto wake=worker.wake.lock()) {
            std::lock_guard lock(wake->mutex);
            wake->processExit=true;
            ++wake->event;
            wake->cv.notify_all();
        }
        for (auto &worker:workers) worker.thread.join();
    }
    template<class Run> void start(PFN_vkVoidFunction driver, const std::shared_ptr<Wake> &wake, Run run) {
        std::lock_guard lock(mutex);
        // A new layer or ICD may initialize after the first device.
        if (drivers.insert(driver).second && std::atexit(shutdown)) {
            drivers.erase(driver);
            throw Error(MINE_GFX_FAILED,"cannot register graphics thread teardown");
        }
        workers.remove_if([](auto &worker){
            if (!worker.wake.expired()) return false;
            worker.thread.join();
            return true;
        });
        auto &worker=workers.emplace_back();
        try { worker.wake=wake; worker.thread=std::thread(std::move(run)); }
        catch (...) { workers.pop_back(); throw; }
    }
    void retire(const std::shared_ptr<Wake> &wake) {
        std::thread thread;
        {
            std::lock_guard lock(mutex);
            auto worker=std::find_if(workers.begin(),workers.end(),[&](auto &w){return w.wake.lock()==wake;});
            if (worker==workers.end() || worker->thread.get_id()==std::this_thread::get_id()) return;
            thread=std::move(worker->thread);
            workers.erase(worker);
        }
        thread.join();
    }
};
struct CommandResources {
    VkCommandPool pool{};
    VkCommandBuffer command{};
    VkFence fence{};
};
#include "video_device.inc"
// Cache only ordinary, completed buffer resources. Imported/exported storage
// keeps its original ownership and allocation contract.
struct BufferStorage {
    VkBuffer buffer{};
    VkDeviceMemory memory{};
    void *mapped{};
    uint64_t capacity{}, allocation{};
    VkBufferUsageFlags flags{};
    bool deviceLocal=false,hostCached=false;
    void destroy(Device &device);
};
struct BufferPool {
    static constexpr uint64_t maxBufferBytes=4ull*1024*1024;
    static constexpr uint64_t byteLimit=32ull*1024*1024;
    static constexpr size_t slotLimit=64;
    std::mutex mutex;
    bool enabled=true;
    std::array<BufferStorage,slotLimit> idle{};
    size_t count=0;
    uint64_t cachedBytes=0,peakBytes=0,requests=0,allocations=0,hits=0,privateHits=0,returns=0,discards=0,maxRequest=0;
    bool take(uint64_t bytes,VkBufferUsageFlags flags,bool deviceLocal,bool hostCached,bool reuse,BufferStorage &result) {
        std::lock_guard lock(mutex);
        ++requests;
        maxRequest=std::max(maxRequest,bytes);
        // Fully overwritten internal scratch can reuse private storage.
        // Guest-visible private allocations keep their initialization path.
        if (!enabled || !reuse) return false;
        size_t best=count;
        for (size_t i=0;i<count;i++) {
            const auto &entry=idle[i];
            if (entry.capacity>=bytes && entry.flags==flags && entry.deviceLocal==deviceLocal && entry.hostCached==hostCached &&
                (best==count || entry.capacity<idle[best].capacity)) best=i;
        }
        if (best==count) return false;
        result=idle[best];
        cachedBytes-=result.allocation;
        idle[best]=idle[--count];
        idle[count]={};
        ++hits;
        if (deviceLocal) ++privateHits;
        return true;
    }
    void disable() {
        std::lock_guard lock(mutex);
        enabled=false;
    }
    void allocated() {
        std::lock_guard lock(mutex);
        ++allocations;
    }
    bool put(BufferStorage &storage) {
        std::lock_guard lock(mutex);
        if (!enabled || storage.capacity>maxBufferBytes || count==slotLimit ||
            storage.allocation>byteLimit-cachedBytes) {
            ++discards;
            return false;
        }
        idle[count++]=storage;
        cachedBytes+=storage.allocation;
        peakBytes=std::max(peakBytes,cachedBytes);
        storage={};
        ++returns;
        return true;
    }
    void clear(Device &device) {
        for (size_t i=0;i<count;i++) idle[i].destroy(device);
        count=0;
        cachedBytes=0;
    }
    void trace(const char *phase,uint32_t vendor) {
        static const bool enabled=[] {
            const char *value=std::getenv("MINE_TRACE_GPU_ALLOCATIONS");
            return value && !std::strcmp(value,"1");
        }();
        if (!enabled) return;
        std::lock_guard lock(mutex);
        std::fprintf(stderr,"{\"event\":\"gfx_buffer_pool\",\"phase\":\"%s\",\"vendor\":%u,\"requests\":%llu,\"allocations\":%llu,\"reuse_hits\":%llu,\"private_reuse_hits\":%llu,\"returns\":%llu,\"discards\":%llu,\"cached_buffers\":%zu,\"cached_bytes\":%llu,\"peak_cached_bytes\":%llu,\"max_request_bytes\":%llu,\"slot_limit\":%zu,\"byte_limit\":%llu,\"max_buffer_bytes\":%llu}\n",
            phase,vendor,(unsigned long long)requests,(unsigned long long)allocations,
            (unsigned long long)hits,(unsigned long long)privateHits,(unsigned long long)returns,(unsigned long long)discards,
            count,(unsigned long long)cachedBytes,(unsigned long long)peakBytes,
            (unsigned long long)maxRequest,slotLimit,(unsigned long long)byteLimit,
            (unsigned long long)maxBufferBytes);
    }
};
struct Device : std::enable_shared_from_this<Device>, Track {
    VkInstance instance{};
    VkDebugUtilsMessengerEXT messenger{};
    VkPhysicalDevice physical{};
    VkPhysicalDeviceProperties properties{};
    VkPhysicalDeviceFeatures coreFeatures{};
    VkPhysicalDeviceMemoryProperties memory{};
    VkDevice device{};
    VkQueue queue{};
    // Only the reaper submits to this auxiliary queue. Driver power transitions
    // must never block UI rendering while a device or render queue lock is held.
    VkQueue peerReadyQueue{};
    Clock::time_point peerActiveUntil{};
    Clock::time_point peerReadyDue=Clock::time_point::max();
    uint64_t peerObservedSubmits=0;
    bool peerQueueUsed=false,peerQueueFailed=false;
    uint32_t family{};
    bool queueCompute=false;
    VkPipelineCache driverCache{};
    bool pipelineCacheControl=false;
    std::string driverCachePath;
    std::atomic<Clock::time_point> driverCacheDue{Clock::time_point::max()};
    VkRenderPass pass{}, bgraPass{}, rgbaHalfPass{}, r8Pass{}, rg8Pass{};
    VkRenderPass r16Pass{}, r32Pass{}, rg16Pass{}, rg32Pass{};
    std::map<std::array<uint32_t,9>,VkRenderPass> renderPasses;
    bool depth24Stencil8=false, depth32Stencil8=false;
    bool unrestrictedTopology=false;
    PFN_vkCmdSetCullModeEXT cmdCullMode=nullptr;
    PFN_vkCmdBindVertexBuffers2 cmdBindVertexRanges=nullptr;
    PFN_vkCmdSetFrontFaceEXT cmdFrontFace=nullptr;
    PFN_vkCmdSetPrimitiveTopologyEXT cmdTopology=nullptr;
    PFN_vkCmdSetDepthTestEnableEXT cmdDepthTest=nullptr;
    PFN_vkCmdSetDepthWriteEnableEXT cmdDepthWrite=nullptr;
    PFN_vkCmdSetDepthCompareOpEXT cmdDepthCompare=nullptr;
    PFN_vkCmdSetDepthClampEnableEXT cmdDepthClamp=nullptr;
    PFN_vkCmdSetPolygonModeEXT cmdPolygonMode=nullptr;
    PFN_vkCmdDrawMultiEXT cmdDrawMulti=nullptr;
    PFN_vkCmdDrawMultiIndexedEXT cmdDrawMultiIndexed=nullptr;
    uint32_t maxMultiDrawCount=0;
    std::atomic<uint32_t> errors{};
    std::atomic<uint64_t> allocatedBytes{};
    std::atomic<uint64_t> pipelineCreates{},pipelineHits{};
    std::atomic<uint64_t> groupCreates{};
    std::mutex mutex;
    BufferPool bufferPool;
    mine_gfx_stats stats{};
    mine_gfx_interop_stats interopStats{};
    std::map<std::string, std::shared_ptr<Code>> codes;
    std::map<std::string, std::shared_ptr<ComputeCode>> computeCodes;
    mine_gfx_compute_limits computeCapabilities{};
    std::mutex formatFeaturesMutex;
    std::map<VkFormat,VkFormatFeatureFlags> renderSamplingFeatures;
    std::map<std::pair<VkFormat,uint64_t>,VkFormatFeatureFlags> modifierSamplingFeatures;
    bool formatFeatureFlags2=false;
    std::map<VkFormat,bool> formatlessWriteFormats;
    std::array<std::shared_ptr<TensorProgram>,10> tensorPrograms;
    std::shared_ptr<ScaleProgram> scaleProgram;
    std::shared_ptr<TemporalProgram> temporalProgram;
    std::shared_ptr<VideoEncodeProgram> videoEncoder;
    std::shared_ptr<VideoEncodeProgram> hostVideoEncoder;
    // Successful fenced submissions on Device::queue, in queue submission
    // order under mutex. Other Vulkan queues retain their own resources.
    std::vector<std::shared_ptr<Command>> pending;
    void reservePending(size_t count) {
        if (count <= pending.capacity() - pending.size()) return;
        const auto capacity = pending.capacity();
        const auto limit = pending.max_size();
        if (count > limit - pending.size())
            throw std::length_error("too many pending graphics submissions");
        // Reserve before submitting to Vulkan without growing exactly one
        // slot at a time when the GPU is behind a burst of CPU submissions.
        const auto grown = capacity + std::min(capacity, limit - capacity);
        pending.reserve(std::max(pending.size() + count, grown));
    }
    std::map<uint64_t, std::list<OrderedSubmission>> orderedQueues;
    std::condition_variable orderedChanged;
    bool orderedClosed = false;
    std::atomic<bool> sharedWaitPending{false};
    uint64_t timelineDistance = 0;
    bool sharedTimeline = false;
    bool sharedSyncFile = false;
    std::array<uint8_t, VK_UUID_SIZE> eventDeviceId{}, eventDriverId{};
    PFN_vkGetSemaphoreCounterValue semaphoreCounter = nullptr;
    PFN_vkSignalSemaphore semaphoreSignal = nullptr;
    PFN_vkWaitSemaphores semaphoreWait = nullptr;
    PFN_vkGetCalibratedTimestampsEXT calibratedTimestamps = nullptr;
    std::mutex commandResourcesMutex;
    std::array<CommandResources,16> idleCommandResources{};
    size_t idleCommandCount=0;
    std::mutex passEventPoolMutex;
    std::array<VkEvent,64> idlePassEvents{};
    size_t idlePassEventCount=0;
    std::mutex descriptorPoolMutex;
    static constexpr size_t renderDescriptorCacheSize = 64;
    struct DescriptorPoolKey {
        uint32_t uniformCount, storageCount, textureCount, samplerCount;
        bool operator==(const DescriptorPoolKey &o) const = default;
    };
    struct PooledDescriptorPool {
        DescriptorPoolKey key;
        VkDescriptorPool pool;
    };
    std::vector<PooledDescriptorPool> idleDescriptorPools;
    struct ComputeDescriptorCapacity {
        uint32_t sets, buffers, storageImages, sampledImages, samplers;
        bool cacheable() const {
            return sets<=2048 && uint64_t(buffers)+storageImages+sampledImages+samplers<=8192;
        }
    };
    struct ComputeDescriptorGroup {
        std::shared_ptr<ComputeCode> code;
        std::array<VkDescriptorSet,3> sets;
    };
    struct ComputeDescriptorPool {
        VkDescriptorPool pool{};
        std::vector<ComputeDescriptorGroup> groups;
    };
    std::mutex computeDescriptorMutex;
    std::array<ComputeDescriptorPool,16> idleComputeDescriptors{};
    size_t idleComputeDescriptorCount=0;
    size_t nextComputeDescriptorEviction=0;
    std::vector<std::shared_ptr<ExternalRead>> externalReads;
    // An exported lease pins its allocation even if a consumer cannot return a
    // usable fence. Such an unsafe lease remains quarantined, not reusable.
    std::vector<std::shared_ptr<Target>> activeExternalLeases;
    uint64_t nextStatsTrace=1000;
    bool storage8 = false;
    mine_half::Profile halfProfile;
    VideoDevice video;
    bool external=false,externalOptional=false;
    bool videoDmaBuf=false;
    bool foreignQueues=false;
    VkDeviceSize hostImportAlignment=0;
    PFN_vkGetMemoryHostPointerPropertiesEXT getMemoryHostPointerProperties=nullptr;
    VkPhysicalDeviceDrmPropertiesEXT drm{VK_STRUCTURE_TYPE_PHYSICAL_DEVICE_DRM_PROPERTIES_EXT};
    PFN_vkGetMemoryFdPropertiesKHR getMemoryFdProperties=nullptr;
    PFN_vkGetMemoryFdKHR getMemoryFd=nullptr;
    PFN_vkGetSemaphoreFdKHR getSemaphoreFd=nullptr;
    PFN_vkImportSemaphoreFdKHR importSemaphoreFd=nullptr;
    PFN_vkGetImageDrmFormatModifierPropertiesEXT getModifier=nullptr;
    std::shared_ptr<Wake> wake = std::make_shared<Wake>();
    Device() : Track(0) { idleDescriptorPools.reserve(renderDescriptorCacheSize); }
    VkResult allocateMemory(const VkMemoryAllocateInfo &info, VkDeviceMemory &memory, uint64_t &bytes) {
        VkDeviceMemory allocated{};
        const VkResult status = vkAllocateMemory(device, &info, nullptr, &allocated);
        if (status == VK_SUCCESS) {
            memory = allocated;
            bytes = info.allocationSize;
            allocatedBytes.fetch_add(bytes, std::memory_order_relaxed);
        }
        return status;
    }
    void freeMemory(VkDeviceMemory memory, uint64_t bytes) {
        if (!memory) return;
        vkFreeMemory(device, memory, nullptr);
        if (bytes) allocatedBytes.fetch_sub(bytes, std::memory_order_relaxed);
    }
    uint32_t memoryType(uint32_t bits, VkMemoryPropertyFlags flags) {
        for (unsigned i = 0; i < memory.memoryTypeCount; i++)
            if ((bits & (1u << i)) && (memory.memoryTypes[i].propertyFlags & flags) == flags)
                return i;
        throw Error(MINE_GFX_UNSUPPORTED, "compatible memory unavailable");
    }
    void startReaper();
    void notify() {
        std::lock_guard lock(wake->mutex);
        wake->event++;
        wake->cv.notify_one();
    }
    void scheduleDriverCache() {
        if (driverCachePath.empty() || driverCacheDue.load()!=Clock::time_point::max()) return;
        auto idle=Clock::time_point::max();
        if (driverCacheDue.compare_exchange_strong(idle,Clock::now()+std::chrono::milliseconds(300)))
            notify();
    }
    ~Device();
};
#include "shared_event_payload.inc"
#include "shared_event_drm.inc"
#include "pipeline_archive.inc"
void BufferStorage::destroy(Device &device) {
    if (mapped) vkUnmapMemory(device.device, memory);
    if (buffer) vkDestroyBuffer(device.device, buffer, nullptr);
    device.freeMemory(memory, allocation);
    *this = {};
}
struct Event {
    std::shared_ptr<Device> owner;
    VkSemaphore semaphore{};
    uint64_t value = 0; // Guest value reached by submitted GPU or CPU signals.
    uint64_t point = 0; // Compact, strictly increasing Vulkan timeline point.
    uint64_t completedPoint = 0;
    uint64_t completedValue = 0; // Guest value confirmed completed on GPU or set by CPU.
    // Maps strictly increasing Vulkan timeline points to the guest values they signal.
    std::vector<std::pair<uint64_t, uint64_t>> milestones;
    std::condition_variable hostChanged;
    bool exportable = false;
    bool shareable = false;
    bool portableUnavailable = false;
    std::atomic<bool> portable{false};
    uint64_t lastLocalPortableSignal = 0;
    std::shared_ptr<shared_event::Payload> shared;
    size_t handles = 1;
    bool destroyed = false;
    ~Event() { if (semaphore) vkDestroySemaphore(owner->device, semaphore, nullptr); }
};
struct EventOperation {
    std::shared_ptr<Event> event;
    uint64_t value = 0;
    bool signal = false;
};
#include "video_allocations.inc"
#include "resource_heap.inc"
struct Buffer : Track, BufferStorage {
    std::shared_ptr<Device> owner;
    std::shared_ptr<HostMemory> hostMemory;
    std::unique_ptr<HeapAllocation> heap;
    uint64_t size{};
    uint32_t usage{};
    bool inlineUpload=false;
    bool recyclable=false;
    Buffer() : Track(1) {}
    ~Buffer() {
        if (heap) {
            if (buffer) vkDestroyBuffer(owner->device, buffer, nullptr);
            return;
        }
        // Draw/group/compute commands retain Buffer until their real fence
        // retires. An ObjC handle release alone cannot return this storage.
        if (recyclable && owner->bufferPool.put(*this)) return;
        if (owner) destroy(*owner);
    }
};
struct Attachment {
    VkImage image{};
    VkDeviceMemory memory{};
    VkImageView view{};
    uint64_t allocation{};
};
struct Target : Track {
    std::shared_ptr<Device> owner;
    std::unique_ptr<HeapAllocation> heap;
    uint32_t width{}, height{}, format=70;
    uint32_t arrayLength=1, mipLevels=1;
    bool arrayTexture=false, cubeTexture=false;
    VkSampleCountFlagBits samples=VK_SAMPLE_COUNT_1_BIT;
    bool tensor=false,half=false,sampleable=false,shaderWritable=false,blittable=false,uploadable=false;
    VkFormatFeatureFlags importedSamplingFeatures=0;
    std::shared_ptr<Buffer> pendingUpload;
    Attachment color, depth;
    VkImageView computeView{}, mipView{};
    std::array<VkImageView,5> cubeFaceViews{};
    mine_gfx_video_frame videoFrame{};
    std::shared_ptr<void> importedVideo;
    int importedAcquireFd=-1;
    VkFramebuffer framebuffer{};
    // Mixed layouts are published with the submission, in mip-major order.
    VkImageLayout colorLayout = VK_IMAGE_LAYOUT_UNDEFINED;
    std::shared_ptr<const std::vector<VkImageLayout>> colorLayouts;
    VkImageLayout depthLayout = VK_IMAGE_LAYOUT_UNDEFINED;
    bool external=false, externalOwned=false, consumerHeld=false, consumerWrites=false;
    bool externalSyncFailed=false,peerAccessible=false;
    std::shared_ptr<Target> displayMirror;
    int availabilityFd=-1;
    uint32_t externalPlanes=0;
    int exportFd=-1;
    uint32_t exportOffset=0, exportStride=0;
    uint64_t externalKey=0;
    uint64_t modifier=0;
    uint64_t externalVersion=0;
    std::vector<std::shared_ptr<ExternalRead>> readers;
    std::weak_ptr<Command> latestCommand;
    Target() : Track(2) {}
    uint32_t externalQueue() const { return peerAccessible ? VK_QUEUE_FAMILY_FOREIGN_EXT : VK_QUEUE_FAMILY_EXTERNAL; }
    bool isColorAttachment() const { return framebuffer || (samples!=VK_SAMPLE_COUNT_1_BIT && color.view); }
    VkImageSubresourceRange colorRange() const {
        return {VK_IMAGE_ASPECT_COLOR_BIT,0,mipLevels,0,arrayLength};
    }
    VkImageLayout colorLayoutAt(uint32_t mip,uint32_t layer) const {
        return colorLayouts ? (*colorLayouts)[size_t(mip)*arrayLength+layer] : colorLayout;
    }
    void setUniformColorLayout(VkImageLayout layout) {
        colorLayout=layout;
        colorLayouts.reset();
    }
    uint32_t mipWidth(uint32_t level) const { return std::max(1u,width>>level); }
    uint32_t mipHeight(uint32_t level) const { return std::max(1u,height>>level); }
    VkImageView sampledView() const { return mipView ? mipView : color.view; }
    ~Target() {
        if(exportFd>=0)close(exportFd);
        if(importedAcquireFd>=0)close(importedAcquireFd);
        if(availabilityFd>=0)close(availabilityFd);
        auto d = owner->device;
        if (framebuffer)
            vkDestroyFramebuffer(d, framebuffer, nullptr);
        if(computeView)vkDestroyImageView(d,computeView,nullptr);
        if(mipView)vkDestroyImageView(d,mipView,nullptr);
        for(auto view:cubeFaceViews)if(view)vkDestroyImageView(d,view,nullptr);
        for (auto a : {color, depth}) {
            if (a.view)
                vkDestroyImageView(d, a.view, nullptr);
            if (a.image && !videoFrame.opaque)
                vkDestroyImage(d, a.image, nullptr);
            owner->freeMemory(a.memory, a.allocation);
        }
        if (videoFrame.opaque)
            videoFrame.release(videoFrame.opaque);
    }
};

static std::pair<VkPipelineStageFlags, VkAccessFlags> layoutSyncSource(VkImageLayout layout) {
    switch (layout) {
    case VK_IMAGE_LAYOUT_UNDEFINED:
        return {VK_PIPELINE_STAGE_TOP_OF_PIPE_BIT, 0};
    case VK_IMAGE_LAYOUT_COLOR_ATTACHMENT_OPTIMAL:
        return {VK_PIPELINE_STAGE_COLOR_ATTACHMENT_OUTPUT_BIT,
                VK_ACCESS_COLOR_ATTACHMENT_READ_BIT | VK_ACCESS_COLOR_ATTACHMENT_WRITE_BIT};
    case VK_IMAGE_LAYOUT_DEPTH_STENCIL_ATTACHMENT_OPTIMAL:
        return {VK_PIPELINE_STAGE_EARLY_FRAGMENT_TESTS_BIT | VK_PIPELINE_STAGE_LATE_FRAGMENT_TESTS_BIT,
                VK_ACCESS_DEPTH_STENCIL_ATTACHMENT_READ_BIT | VK_ACCESS_DEPTH_STENCIL_ATTACHMENT_WRITE_BIT};
    case VK_IMAGE_LAYOUT_TRANSFER_SRC_OPTIMAL:
        // Render passes leave single-sample color targets in TRANSFER_SRC_OPTIMAL
        // via finalLayout, so writers may have been color attachment output or transfer.
        return {VK_PIPELINE_STAGE_COLOR_ATTACHMENT_OUTPUT_BIT | VK_PIPELINE_STAGE_TRANSFER_BIT,
                VK_ACCESS_COLOR_ATTACHMENT_WRITE_BIT | VK_ACCESS_TRANSFER_READ_BIT | VK_ACCESS_TRANSFER_WRITE_BIT};
    case VK_IMAGE_LAYOUT_TRANSFER_DST_OPTIMAL:
        return {VK_PIPELINE_STAGE_TRANSFER_BIT, VK_ACCESS_TRANSFER_WRITE_BIT};
    case VK_IMAGE_LAYOUT_SHADER_READ_ONLY_OPTIMAL:
        return {VK_PIPELINE_STAGE_VERTEX_SHADER_BIT | VK_PIPELINE_STAGE_FRAGMENT_SHADER_BIT |
                    VK_PIPELINE_STAGE_COMPUTE_SHADER_BIT,
                VK_ACCESS_SHADER_READ_BIT};
    default:
        return {VK_PIPELINE_STAGE_ALL_COMMANDS_BIT,
                VK_ACCESS_MEMORY_READ_BIT | VK_ACCESS_MEMORY_WRITE_BIT};
    }
}

// Render and scale can consume a mixed image with a single barrier call.
// Their existing command paths publish a uniform layout after submission.
static void transitionMixedColor(VkCommandBuffer command,const Target &target,VkImageLayout layout,
                                 VkAccessFlags access,VkPipelineStageFlags stage) {
    std::vector<VkImageMemoryBarrier> barriers;
    VkPipelineStageFlags srcStages = 0;
    for(uint32_t mip=0;mip<target.mipLevels;++mip) {
        for(uint32_t layer=0;layer<target.arrayLength;) {
            VkImageMemoryBarrier barrier{VK_STRUCTURE_TYPE_IMAGE_MEMORY_BARRIER};
            barrier.oldLayout=target.colorLayoutAt(mip,layer);
            barrier.newLayout=layout;
            const auto [srcStage, srcAccess] = layoutSyncSource(barrier.oldLayout);
            srcStages |= srcStage;
            barrier.srcAccessMask=srcAccess;
            barrier.dstAccessMask=access;
            barrier.srcQueueFamilyIndex=barrier.dstQueueFamilyIndex=VK_QUEUE_FAMILY_IGNORED;
            barrier.image=target.color.image;
            uint32_t end=layer+1;
            while(end<target.arrayLength&&target.colorLayoutAt(mip,end)==barrier.oldLayout)++end;
            barrier.subresourceRange={VK_IMAGE_ASPECT_COLOR_BIT,mip,1,layer,end-layer};
            barriers.push_back(barrier);
            layer=end;
        }
    }
    if (!barriers.empty()) {
        vkCmdPipelineBarrier(command,srcStages ? srcStages : VK_PIPELINE_STAGE_TOP_OF_PIPE_BIT,stage,
                             0,0,nullptr,0,nullptr,uint32_t(barriers.size()),barriers.data());
    }
}
struct Slot {
    uint32_t set, binding, bytes;
    VkDescriptorType descriptor;
    bool wordRange=false;
    bool vertexPull=false;
    bool wordAligned=false;
    bool writable=false;
    uint32_t sampledKind=0;
};
struct Sampler {
    std::shared_ptr<Device> owner;
    VkSampler value{};
    bool linear=false;
    ~Sampler(){if(value)vkDestroySampler(owner->device,value,nullptr);}
};
struct StaticRasterState {
    VkCullModeFlags cull;
    VkFrontFace winding;
    VkBool32 depthTest, depthWrite;
    VkCompareOp depthCompare;

    auto operator<=>(const StaticRasterState &) const = default;
};
struct Code : Track {
    struct VertexStream {
        uint32_t index, binding, stride, extent, alignment;
        VkVertexInputRate rate;
        bool shaderFetch;
    };
    VkDevice device{};
    VkPipeline pipeline{},pointPipeline{},linePipeline{},lineStripPipeline{},triangleVariant{};
    std::map<std::pair<VkPrimitiveTopology, StaticRasterState>, VkPipeline> rasterVariants;
    VkPipelineLayout layout{};
    std::array<VkDescriptorSetLayout, 2> sets{};
    std::array<VkShaderModule, 2> shaders{};
    std::array<std::array<VkSampler,16>,2> constexprSamplers{};
    uint32_t constexprSamplerCount=0;
    std::array<bool,2> constexprLinear{};
    uint32_t stride{}, format=70, depthFormat=0;
    VkSampleCountFlagBits samples=VK_SAMPLE_COUNT_1_BIT;
    bool vertexPull=false;
    bool explicitStreams=false;
    bool perDrawRaster=false, triangleStrip=false,dynamicTopology=false;
    bool writesPointSize=false,variablePointSize=false;
    bool shaderDrawParameters=false;
    uint32_t deviceStorageStages=0;
    VkPipelineStageFlags deviceWriteStages=0;
    uint32_t topologyClass=MINE_GFX_TOPOLOGY_UNSPECIFIED;
    std::vector<VkVertexInputBindingDescription> vertexBindings;
    std::vector<VkVertexInputAttributeDescription> vertexAttributes;
    VkCullModeFlags staticCullMode=VK_CULL_MODE_NONE;
    VkFrontFace staticWinding=VK_FRONT_FACE_CLOCKWISE;
    bool staticDepthTest=false,staticDepthWrite=false;
    VkPipelineColorBlendAttachmentState blend{};
    VkRenderPass renderPass{};
    std::string vertexEntry,fragmentEntry;
    bool rasterDiscard=false,blendConstant=false;
    std::vector<VertexStream> streams;
    std::vector<Slot> slots;
    Code() : Track(3) {}
    ~Code() {
        for(auto variant:{pipeline,pointPipeline,linePipeline,lineStripPipeline,triangleVariant})
            if(variant)vkDestroyPipeline(device,variant,nullptr);
        for (const auto &[key, variant] : rasterVariants)
            if (variant) vkDestroyPipeline(device, variant, nullptr);
        if (layout)
            vkDestroyPipelineLayout(device, layout, nullptr);
        for (auto s : sets)
            if (s)
                vkDestroyDescriptorSetLayout(device, s, nullptr);
        for (const auto &stage : constexprSamplers)
            for (const auto sampler : stage)
                if (sampler) vkDestroySampler(device,sampler,nullptr);
        for (auto s : shaders)
            if (s)
                vkDestroyShaderModule(device, s, nullptr);
    }
};
struct Group : Track {
    struct TextureRead { std::shared_ptr<Target> texture; VkPipelineStageFlags stage; };
    std::shared_ptr<Device> owner;
    std::shared_ptr<Code> code;
    std::vector<std::shared_ptr<Buffer>> buffers;
    std::vector<TextureRead> textures;
    std::vector<std::shared_ptr<Sampler>> samplers;
    const Buffer *vertexStore=nullptr;
    uint64_t vertexOffset=0,vertexCount=UINT64_MAX;
    std::array<std::array<uint32_t,MINE_MSL_DEVICE_OFFSET_WORDS>,2> deviceOffsets{};
    VkPipelineStageFlags hostWrites=0;
    VkDescriptorPool pool{};
    Device::DescriptorPoolKey poolKey{};
    std::array<VkDescriptorSet, 2> sets{};
    Group() : Track(4) {}
    ~Group() {
        if (!pool) return;
        if (vkResetDescriptorPool(owner->device, pool, 0) == VK_SUCCESS) {
            std::lock_guard lock(owner->descriptorPoolMutex);
            if (owner->idleDescriptorPools.size() < Device::renderDescriptorCacheSize) {
                owner->idleDescriptorPools.push_back({poolKey, pool});
                pool = VK_NULL_HANDLE;
                return;
            }
        }
        vkDestroyDescriptorPool(owner->device, pool, nullptr);
    }
};
struct Draw {
    struct VertexStream {
        uint32_t binding;
        std::shared_ptr<Buffer> buffer;
        VkDeviceSize offset, size;
        bool operator==(const VertexStream &) const = default;
    };
    std::shared_ptr<Group> group;
    std::shared_ptr<Buffer> vertices;
    uint64_t offset;
    uint32_t first, count;
    std::shared_ptr<Buffer> indirect{};
    uint64_t argumentsOffset=0;
    std::shared_ptr<Buffer> indices;
    uint64_t indexOffset=0;
    uint32_t indexType=0,instances=1,firstInstance=0;
    int32_t baseVertex=0;
    mine_gfx_render_state state{};
    VkPrimitiveTopology topology=VK_PRIMITIVE_TOPOLOGY_TRIANGLE_LIST;
    VkPipeline pipeline{};
    std::vector<VertexStream> streams;
};

constexpr uint32_t MultiDrawBatchSize=256;

bool sameDrawState(const Draw &a,const Draw &b) {
    return a.group==b.group && !b.indirect && a.pipeline==b.pipeline && a.topology==b.topology &&
           a.vertices==b.vertices && a.offset==b.offset && a.indices==b.indices &&
           a.indexOffset==b.indexOffset && a.indexType==b.indexType &&
           a.instances==b.instances && a.firstInstance==b.firstInstance &&
           std::memcmp(&a.state,&b.state,sizeof(a.state))==0 && a.streams==b.streams;
}

void recordMultiDraw(const Device &device,VkCommandBuffer command,std::span<const Draw> draws) {
    const auto &first=draws.front();
    if (first.indices) {
        std::array<VkMultiDrawIndexedInfoEXT,MultiDrawBatchSize> indices;
        for (size_t i=0;i<draws.size();++i)
            indices[i]={draws[i].first,draws[i].count,draws[i].baseVertex};
        device.cmdDrawMultiIndexed(command,uint32_t(draws.size()),indices.data(),first.instances,
                                   first.firstInstance,sizeof(indices[0]),nullptr);
    } else {
        std::array<VkMultiDrawInfoEXT,MultiDrawBatchSize> vertices;
        for (size_t i=0;i<draws.size();++i)
            vertices[i]={draws[i].first,draws[i].count};
        device.cmdDrawMulti(command,uint32_t(draws.size()),vertices.data(),first.instances,
                            first.firstInstance,sizeof(vertices[0]));
    }
}

struct VertexBinding {
    VkBuffer buffer{};
    VkDeviceSize offset{}, size{};
    bool operator==(const VertexBinding &) const = default;
};

struct BatchCompletion {
    VkDevice device;
    VkFence fence{};
    std::atomic<VkResult> result{VK_NOT_READY};
    explicit BatchCompletion(VkDevice d) : device(d) {}
    ~BatchCompletion() {
        if (fence) vkDestroyFence(device,fence,nullptr);
    }
};
enum class PassFenceState { Pending, Recorded, Submitted, Failed };
struct PassFenceSignal {
    std::shared_ptr<Device> owner;
    VkEvent event{};
    VkPipelineStageFlags stages{};
    PassFenceState state=PassFenceState::Pending; // Protected by Device::mutex.
    ~PassFenceSignal();
};
struct PassFence {
    std::shared_ptr<Device> owner;
    std::shared_ptr<PassFenceSignal> latest;
};
struct PassFenceOperation {
    std::shared_ptr<PassFence> fence;
    std::shared_ptr<PassFenceSignal> signal;
    uint32_t stages;
    bool update;
};
void recycleComputeDescriptors(Command &command);
struct Command : Track {
    std::shared_ptr<Device> owner;
    std::shared_ptr<Target> target;
    std::shared_ptr<Target> computeOutput;
    std::shared_ptr<Target> depthTarget;
    std::shared_ptr<Target> resolveSource;
    VkSampleCountFlagBits samples=VK_SAMPLE_COUNT_1_BIT;
    VkExtent2D renderExtent{};
    VkRenderPass renderPass{};
    VkFramebuffer framebuffer{};
    std::vector<Draw> draws;
    std::vector<std::shared_ptr<Buffer>> renderUploads;
    bool hasIndirectDraw=false;
    std::vector<std::shared_ptr<Command>> children;
    std::shared_ptr<Command> displayCopy;
    uint64_t displayCopyVersion=0;
    bool sequenceHasEvent=false;
    bool sequenceHasPassFence=false;
    bool queueMarker=false;
    mine_gfx_pass_options options{};
    uint32_t clearStencil=0;
    VkViewport viewport{};
    VkCommandPool pool{};
    VkCommandBuffer command{};
    VkFence fence{};
    std::shared_ptr<BatchCompletion> batchCompletion;
    VkSemaphore producerSemaphore{};
    // Semaphore-only video exports must also pin the decoder's timeline and
    // pool until the GPU has finished waiting, even if the plane is released.
    std::shared_ptr<void> producerFrame;
    std::vector<VkSemaphore> consumerSemaphores;
    std::vector<VkPipelineStageFlags> consumerStages;
    int producerFence=-1;
    bool producerFenceExported=false;
    bool recycleCommandResources=false;
    std::shared_ptr<Buffer> readback;
    std::shared_ptr<Command> readbackCommand;
    uint64_t readbackVersion=0;
    std::shared_ptr<TensorCommand> tensor;
    std::shared_ptr<ComputeBatch> compute;
    std::shared_ptr<ScaleCommand> scale;
    std::shared_ptr<TemporalCommand> temporal;
    EventOperation event;
    std::vector<PassFenceOperation> passFences;
    std::exception_ptr submissionError;
    std::atomic<int> state{MINE_GFX_ENCODING};
    std::atomic<int> failure{VK_SUCCESS};
    std::mutex finishMutex;
    mine_gfx_timing timing{};
    Command() : Track(5) {}
    bool hasEvent() const { return event.event || sequenceHasEvent; }
    bool hasPassFence() const { return !passFences.empty() || sequenceHasPassFence; }
    VkFence completionFence() const { return batchCompletion ? batchCompletion->fence : fence; }
    Target *colorAttachment() const { return resolveSource ? resolveSource.get() : target.get(); }
    std::shared_ptr<Target> imageOutput() const {
        if (compute) {
            auto image=std::atomic_load(&computeOutput);
            if (image) return image;
        }
        return target;
    }
    ~Command() {
        // A failed producer must never publish its storage as completed work.
        if (state.load()==MINE_GFX_COMMAND_FAILED)
            owner->bufferPool.disable();
        if(producerFence>=0)close(producerFence);
        if(producerSemaphore)vkDestroySemaphore(owner->device,producerSemaphore,nullptr);
        for(auto s:consumerSemaphores)vkDestroySemaphore(owner->device,s,nullptr);
        // The final reference cannot retire while the reaper or a waiter can
        // still use these handles. Return only work with a successful fence.
        if (recycleCommandResources && state.load()==MINE_GFX_COMPLETED) {
            std::lock_guard lock(owner->commandResourcesMutex);
            if (owner->idleCommandCount<owner->idleCommandResources.size() &&
                vkResetCommandPool(owner->device,pool,0)==VK_SUCCESS &&
                (!fence || vkResetFences(owner->device,1,&fence)==VK_SUCCESS)) {
                owner->idleCommandResources[owner->idleCommandCount++]={pool,command,fence};
                pool=VK_NULL_HANDLE;
                fence=VK_NULL_HANDLE;
            }
        }
        if (fence)
            vkDestroyFence(owner->device, fence, nullptr);
        if (pool)
            vkDestroyCommandPool(owner->device, pool, nullptr);
        if (framebuffer)
            vkDestroyFramebuffer(owner->device, framebuffer, nullptr);
        if (compute && state.load()==MINE_GFX_COMPLETED)
            recycleComputeDescriptors(*this);
    }
};

#include "pass_fence.inc"

void ensureCommandFence(Command &command) {
    if (command.fence) return;
    VkFenceCreateInfo info{VK_STRUCTURE_TYPE_FENCE_CREATE_INFO};
    vkcheck(vkCreateFence(command.owner->device,&info,nullptr,&command.fence),"create command fence");
}

void traceDrawStats(Device &device) {
    if(device.stats.draws<device.nextStatsTrace || !std::getenv("MINE_TRACE_GPU_STATS"))return;
    device.nextStatsTrace=device.stats.draws+1000;
    std::fprintf(stderr,"mine: gfx trace device=%s draws=%llu submits=%llu pipelines=%llu/%llu exports=%llu consumer-releases=%llu cpu-readbacks=%llu cpu-readback-bytes=%llu\n",
        device.properties.deviceName,(unsigned long long)device.stats.draws,(unsigned long long)device.stats.queue_submits,
        (unsigned long long)device.pipelineHits.load(std::memory_order_relaxed),(unsigned long long)device.pipelineCreates.load(std::memory_order_relaxed),
        (unsigned long long)device.interopStats.exports,(unsigned long long)device.interopStats.consumer_releases,
        (unsigned long long)device.interopStats.cpu_readbacks,(unsigned long long)device.interopStats.cpu_readback_bytes);
}

// Record adjacent private leaves with their normal barriers. The device mutex
// keeps projected image state private until submission succeeds. Later leaves
// use those layouts when encoding, even if they sample an earlier leaf's image.
class QueueSubmissionBatch {
    struct ImageState {
        VkImageLayout color, depth;
        std::shared_ptr<const std::vector<VkImageLayout>> colorLayouts;
        std::shared_ptr<Buffer> upload;
        std::weak_ptr<Command> producer;
    };
public:
    static constexpr size_t capacity = 32;
    explicit QueueSubmissionBatch(Device &d) : device(d) {}

    void remember(Target *image) {
        if (!image) return;
        auto [entry,inserted] = images.try_emplace(image);
        if (inserted)
            entry->second = {image->colorLayout,image->depthLayout,image->colorLayouts,
                             image->pendingUpload,image->latestCommand};
    }
    void add(const std::shared_ptr<Command> &command) {
        markPassFenceSignals(*command,PassFenceState::Recorded);
        buffers[count] = command->command;
        leaves[count++] = command;
    }
    void flush() {
        if (!count) return;
        VkResult result = VK_ERROR_OUT_OF_HOST_MEMORY;
        uint64_t submitTime;
        std::shared_ptr<BatchCompletion> completion;
        try {
            device.reservePending(count);
            if (count > 1) completion = std::make_shared<BatchCompletion>(device.device);
            auto &last = *leaves[count-1];
            ensureCommandFence(last);
            if (completion) completion->fence = std::exchange(last.fence,VK_NULL_HANDLE);
            VkSubmitInfo submit{VK_STRUCTURE_TYPE_SUBMIT_INFO};
            submit.commandBufferCount = uint32_t(count);
            submit.pCommandBuffers = buffers.data();
            const auto start = Clock::now();
            result = vkQueueSubmit(device.queue,1,&submit,completion ? completion->fence : last.fence);
            submitTime = ns(start);
            vkcheck(result,"submit compound command buffers");
        } catch (...) {
            for (const auto &[image,state] : images) {
                image->colorLayout = state.color;
                image->depthLayout = state.depth;
                image->colorLayouts = state.colorLayouts;
                image->pendingUpload = state.upload;
                image->latestCommand = state.producer;
            }
            for (size_t i=0; i<count; ++i) {
                markPassFenceSignals(*leaves[i],PassFenceState::Failed);
                leaves[i]->failure.store(result);
                leaves[i]->state.store(MINE_GFX_COMMAND_FAILED);
            }
            throw;
        }
        // Charge the driver call once, even though the leaves report separate
        // encoding times. Device::pending owns all resources until this fence.
        leaves[count-1]->timing.submit_ns = submitTime;
        for (size_t i=0; i<count; ++i) {
            auto &leaf = leaves[i];
            leaf->batchCompletion = completion;
            markPassFenceSignals(*leaf,PassFenceState::Submitted);
            leaf->state.store(MINE_GFX_SUBMITTED);
            device.stats.draws += leaf->draws.size();
            device.pending.push_back(std::move(leaf));
        }
        ++device.stats.queue_submits;
        traceDrawStats(device);
        device.notify();
    }

private:
    Device &device;
    std::array<std::shared_ptr<Command>,capacity> leaves;
    std::array<VkCommandBuffer,capacity> buffers;
    std::map<Target *,ImageState> images;
    size_t count = 0;
};
// Read the leaf order with the device lock or the owning command handle's graph lock.
std::shared_ptr<Command> activeCommand(const std::shared_ptr<Command>&c){return c->children.empty()?c:c->children.back();}
std::shared_ptr<Command> outputCommand(const std::shared_ptr<Command>&c,const Target*target=nullptr){
 auto matches=[&](const Command &command) {
    auto image=command.imageOutput();
    return image&&(!target||image.get()==target);
 };
 if(c->children.empty()){need(matches(*c),"command has no matching image output");return c;}
 for(auto i=c->children.rbegin();i!=c->children.rend();++i)if(matches(**i))return *i;
 throw Error(MINE_GFX_INVALID,"compound command has no matching image output");
}
int commandStateLocked(const std::shared_ptr<Command>&c);
void cancelOrderedSubmissions(Device &);
// Called with the device mutex held. Consumer completion stays on the GPU
// timeline; retaining ExternalRead also prevents allocation retirement while GL
// still owns it. The same helper serves render and explicit CPU-copy commands.
void requireExternalSync(const Target&target){
    if(target.externalSyncFailed)throw Error(MINE_GFX_FAILED,"external image synchronization failed; target quarantined");
}
void importConsumers(Command& command,Target& target,VkPipelineStageFlags stage=VK_PIPELINE_STAGE_ALL_COMMANDS_BIT){
    auto d=command.owner;
    requireExternalSync(target);
    need(!target.consumerHeld,"target has an active external consumer lease");
    // Imports transfer FD ownership into this attempt. Keep the image closed
    // to all later attempts until this command really submits AND publishes
    // its replacement fence. End/submit failure must not lose imported waits.
    target.externalSyncFailed=true;
    try{
    for(auto&reader:target.readers){
        if(reader->importFd<0)continue;
        VkSemaphore semaphore{};VkSemaphoreCreateInfo create{VK_STRUCTURE_TYPE_SEMAPHORE_CREATE_INFO};
        vkcheck(vkCreateSemaphore(d->device,&create,nullptr,&semaphore),"vkCreateSemaphore(consumer sync_fd)");
        command.consumerSemaphores.push_back(semaphore);command.consumerStages.push_back(stage);
        VkImportSemaphoreFdInfoKHR info{VK_STRUCTURE_TYPE_IMPORT_SEMAPHORE_FD_INFO_KHR};
        info.semaphore=semaphore;info.flags=VK_SEMAPHORE_IMPORT_TEMPORARY_BIT;
        info.handleType=VK_EXTERNAL_SEMAPHORE_HANDLE_TYPE_SYNC_FD_BIT;info.fd=reader->importFd;
        vkcheck(d->importSemaphoreFd(d->device,&info),"vkImportSemaphoreFdKHR(consumer)");reader->importFd=-1;
    }
    target.readers.clear();
    }catch(...){
        // A successful temporary semaphore import consumes its FD. If any
        // later import fails, destroying this failed command loses that wait.
        // Reject every retry/use rather than silently omitting the dependency.
        target.externalSyncFailed=true;throw;
    }
}
void createAvailabilitySemaphore(Command&command){
    VkExportSemaphoreCreateInfo external{VK_STRUCTURE_TYPE_EXPORT_SEMAPHORE_CREATE_INFO};
    external.handleTypes=VK_EXTERNAL_SEMAPHORE_HANDLE_TYPE_SYNC_FD_BIT;
    VkSemaphoreCreateInfo create{VK_STRUCTURE_TYPE_SEMAPHORE_CREATE_INFO};create.pNext=&external;
    vkcheck(vkCreateSemaphore(command.owner->device,&create,nullptr,&command.producerSemaphore),"vkCreateSemaphore(producer sync_fd)");
}
void publishAvailability(Command&command,Target&target){
    // The caller has already submitted a new producer/CPU-copy operation. Its
    // previous fence cannot describe that work, even if exporting the new one
    // fails. Invalidate before the first fallible operation, then publish only
    // once both export and duplication succeeded.
    target.externalSyncFailed=true;
    if(target.availabilityFd>=0)close(target.availabilityFd);
    target.availabilityFd=-1;
    auto d=command.owner;VkSemaphoreGetFdInfoKHR info{VK_STRUCTURE_TYPE_SEMAPHORE_GET_FD_INFO_KHR};
    info.semaphore=command.producerSemaphore;info.handleType=VK_EXTERNAL_SEMAPHORE_HANDLE_TYPE_SYNC_FD_BIT;
    if(!command.producerFenceExported){vkcheck(d->getSemaphoreFd(d->device,&info,&command.producerFence),"vkGetSemaphoreFdKHR(producer)");command.producerFenceExported=true;}
    int fd=-1;if(command.producerFence>=0){fd=fcntl(command.producerFence,F_DUPFD_CLOEXEC,0);if(fd<0)throw Error(MINE_GFX_FAILED,"availability sync_fd duplication failed");}
    target.availabilityFd=fd;target.externalSyncFailed=false;
}
// Reusable for a sampled MPS source, a transfer source/destination, or a color
// destination. Caller records the final layout/owner only after successful
// submit. Each externally used image must be released and published afterward.
void acquireExternalColor(Command&command,Target&target,VkImageLayout layout,
                          VkAccessFlags access,VkPipelineStageFlags stage){
    need(target.external&&target.externalOwned,"image has no external ownership to acquire");
    importConsumers(command,target,stage);
    VkImageMemoryBarrier barrier{VK_STRUCTURE_TYPE_IMAGE_MEMORY_BARRIER};barrier.dstAccessMask=access;
    barrier.oldLayout=target.colorLayout;barrier.newLayout=layout;
    barrier.srcQueueFamilyIndex=target.externalQueue();barrier.dstQueueFamilyIndex=command.owner->family;
    barrier.image=target.color.image;barrier.subresourceRange={VK_IMAGE_ASPECT_COLOR_BIT,0,1,0,1};
    vkCmdPipelineBarrier(command.command,VK_PIPELINE_STAGE_TOP_OF_PIPE_BIT,stage,0,0,nullptr,0,nullptr,1,&barrier);
}
void releaseExternalColor(Command&command,Target&target,VkImageLayout layout,
                          VkAccessFlags access,VkPipelineStageFlags stage){
    need(target.external,"cannot externally release a nonexternal image");
    VkImageMemoryBarrier barrier{VK_STRUCTURE_TYPE_IMAGE_MEMORY_BARRIER};barrier.srcAccessMask=access;
    barrier.oldLayout=layout;barrier.newLayout=VK_IMAGE_LAYOUT_GENERAL;
    barrier.srcQueueFamilyIndex=command.owner->family;barrier.dstQueueFamilyIndex=target.externalQueue();
    barrier.image=target.color.image;barrier.subresourceRange={VK_IMAGE_ASPECT_COLOR_BIT,0,1,0,1};
    vkCmdPipelineBarrier(command.command,stage,VK_PIPELINE_STAGE_BOTTOM_OF_PIPE_BIT,0,0,nullptr,0,nullptr,1,&barrier);
}
// Only the reaper touches the auxiliary queue. A driver resume may sleep for
// seconds, so never enter the driver holding the focus or render mutex.
static void submitPeerWake(Device &d) {
    if (d.peerQueueFailed) return;
    VkSubmitInfo tick{VK_STRUCTURE_TYPE_SUBMIT_INFO};
    auto result=vkQueueSubmit(d.peerReadyQueue,1,&tick,VK_NULL_HANDLE);
    std::lock_guard lock(d.mutex);
    if (result==VK_SUCCESS) d.peerQueueUsed=true;
    else {d.peerQueueFailed=true; d.peerReadyDue=Clock::time_point::max();}
}
void pollSharedEventQueues(Device &);

static void retireQueuePrefixLocked(Device &device, std::vector<std::shared_ptr<Command>> &retired) {
    auto end=device.pending.begin();
    for (; end!=device.pending.end(); ++end) {
        const auto &command=*end;
        auto *batch=command->batchCompletion.get();
        auto result=batch ? batch->result.load() : VK_NOT_READY;
        if (result==VK_NOT_READY) {
            result=vkGetFenceStatus(device.device,command->completionFence());
            ++device.stats.completion_polls;
            if (batch && result!=VK_NOT_READY) batch->result.store(result);
        }
        // A queue fence's signal scope includes earlier fence signals. Once
        // a fence is pending, later submissions on this queue cannot retire.
        if (result==VK_NOT_READY) break;
        command->failure.store(result);
        if (result!=VK_SUCCESS && command->readback && command->readback->hostMemory)
            command->readback->hostMemory->failed.store(true);
        command->state.store(result==VK_SUCCESS ? MINE_GFX_COMPLETED : MINE_GFX_COMMAND_FAILED);
        retired.push_back(std::move(*end));
    }
    device.pending.erase(device.pending.begin(),end);
}

void Device::startReaper() {
    auto weak = weak_from_this();
    auto signal = wake;
    ReaperRegistry::instance().start(vkGetDeviceProcAddr(device,"vkDestroyDevice"),signal,[weak, signal]() {
        uint64_t observed = 0;
        for (;;) {
            auto d = weak.lock();
            if (!d)
                return;
            if (d->sharedWaitPending.load())
                pollSharedEventQueues(*d);
            Clock::time_point focusRequest;
            {
                std::lock_guard lock(signal->mutex);
                focusRequest=std::exchange(signal->peerFocusRequest,{});
            }
            if (focusRequest!=Clock::time_point{}) {
                auto started=Clock::now();
                submitPeerWake(*d);
                if (std::getenv("MINE_TRACE_GPU_UI")) {
                    using Ns=std::chrono::nanoseconds;
                    auto ns=[](Clock::time_point t){return (long long)std::chrono::duration_cast<Ns>(t.time_since_epoch()).count();};
                    std::fprintf(stderr,"mine: GPU UI peer-focus request-ns=%lld submit-ns=%lld done-ns=%lld\n",ns(focusRequest),ns(started),ns(Clock::now()));
                }
            }
            bool more = false;
            Clock::time_point cacheDue;
            bool refreshPeer=false;
            bool snapshotCache=false;
            std::vector<std::shared_ptr<Command>> retired;
            {
                std::lock_guard lock(d->mutex);
                retireQueuePrefixLocked(*d,retired);
                more = !d->pending.empty() || d->sharedWaitPending.load();
                for(auto i=d->externalReads.begin();i!=d->externalReads.end();){
                    pollfd p{(*i)->fd,POLLIN,0};
                    if(p.fd<0 || (poll(&p,1,0)>0 && (p.revents&POLLIN))){
                        auto&r=(*i)->target->readers;
                        r.erase(std::remove(r.begin(),r.end(),*i),r.end());
                        i=d->externalReads.erase(i);
                    }
                    else ++i;
                }
                more=more||!d->externalReads.empty();
                auto deadline=d->driverCacheDue.load();
                if (deadline<=Clock::now())
                    snapshotCache=d->driverCacheDue.compare_exchange_strong(deadline,Clock::time_point::max());
                auto now=Clock::now();
                if (d->peerReadyDue<=now) {
                    bool active=now<d->peerActiveUntil;
                    // Real submissions already keep the producer awake during playback.
                    refreshPeer=active && d->stats.queue_submits==d->peerObservedSubmits;
                    d->peerObservedSubmits=d->stats.queue_submits;
                    d->peerReadyDue=active ? now+std::chrono::seconds(1) : Clock::time_point::max();
                }
                cacheDue=std::min(d->driverCacheDue.load(),d->peerReadyDue);
            }
            if (refreshPeer) submitPeerWake(*d);
            // The Vulkan cache was created with internal synchronization.
            // A concurrent creation schedules another snapshot if this one
            // races a cache size change between the two Vulkan queries.
            if (snapshotCache) {
                auto data=mine_pipeline_cache::snapshot(d->device,d->driverCache);
                if (!data.empty()) mine_pipeline_cache::save(d->driverCachePath,d->properties,data);
            }
            // Never hold a device mutex or strong Device reference while idle.
            // Retiring the last Command can destroy Device on this very thread.
            d.reset();
            retired.clear();
            std::unique_lock lock(signal->mutex);
            if (signal->stopping || signal->processExit)
                return;
            auto changed = [&]() { return signal->stopping || signal->event != observed; };
            if (more)
                signal->cv.wait_for(lock, std::chrono::milliseconds(1), changed);
            else if (cacheDue!=Clock::time_point::max())
                signal->cv.wait_until(lock,cacheDue,changed);
            else signal->cv.wait(lock, changed);
            observed = signal->event;
            if (signal->stopping)
                return;
        }
    });
}
Device::~Device() {
    if (peerQueueUsed) vkQueueWaitIdle(peerReadyQueue);
    untrackVideoDevice(device);
    {
        std::lock_guard lock(wake->mutex);
        wake->stopping = true;
        wake->event++;
    }
    wake->cv.notify_one();
    ReaperRegistry::instance().retire(wake);
    // The pending ownership cycle is broken by the reaper only after fence
    // completion. At the last Device reference there can be no submitted work.
    codes.clear();
    computeCodes.clear();
    for(auto &program:tensorPrograms)program.reset();
    scaleProgram.reset();
    temporalProgram.reset();
    videoEncoder.reset();
    hostVideoEncoder.reset();
    if (driverCache) {
        if (driverCacheDue.load()!=Clock::time_point::max())
            mine_pipeline_cache::save(driverCachePath,properties,mine_pipeline_cache::snapshot(device,driverCache));
        vkDestroyPipelineCache(device, driverCache, nullptr);
    }
    if (pass)
        vkDestroyRenderPass(device, pass, nullptr);
    if (r8Pass) vkDestroyRenderPass(device, r8Pass, nullptr);
    if (rg8Pass) vkDestroyRenderPass(device, rg8Pass, nullptr);
    if (bgraPass) vkDestroyRenderPass(device, bgraPass, nullptr);
    if (rgbaHalfPass) vkDestroyRenderPass(device, rgbaHalfPass, nullptr);
    for (VkRenderPass floating : {r16Pass, r32Pass, rg16Pass, rg32Pass})
        if (floating) vkDestroyRenderPass(device, floating, nullptr);
    for (const auto &[key, renderPass] : renderPasses)
        vkDestroyRenderPass(device, renderPass, nullptr);
    for (size_t i=0;i<idleCommandCount;i++) {
        vkDestroyFence(device,idleCommandResources[i].fence,nullptr);
        vkDestroyCommandPool(device,idleCommandResources[i].pool,nullptr);
    }
    for (size_t i=0;i<idlePassEventCount;++i)
        vkDestroyEvent(device,idlePassEvents[i],nullptr);
    for (const auto &entry : idleDescriptorPools)
        if (entry.pool) vkDestroyDescriptorPool(device, entry.pool, nullptr);
    idleDescriptorPools.clear();
    for(size_t i=0;i<idleComputeDescriptorCount;++i) {
        auto &entry=idleComputeDescriptors[i];
        vkDestroyDescriptorPool(device,entry.pool,nullptr);
        entry.groups.clear();
    }
    bufferPool.trace("destroy",properties.vendorID);
    bufferPool.clear(*this);
    if (device)
        vkDestroyDevice(device, nullptr);
    if (messenger) {
        auto f = (PFN_vkDestroyDebugUtilsMessengerEXT)vkGetInstanceProcAddr(
            instance, "vkDestroyDebugUtilsMessengerEXT");
        if (f)
            f(instance, messenger, nullptr);
    }
    if (instance)
        vkDestroyInstance(instance, nullptr);
}
VKAPI_ATTR VkBool32 VKAPI_CALL debug(VkDebugUtilsMessageSeverityFlagBitsEXT severity,
                                     VkDebugUtilsMessageTypeFlagsEXT,
                                     const VkDebugUtilsMessengerCallbackDataEXT *data, void *user) {
    if (severity & VK_DEBUG_UTILS_MESSAGE_SEVERITY_ERROR_BIT_EXT) {
        ++*static_cast<std::atomic<uint32_t> *>(user);
        fprintf(stderr, "Mine graphics validation: %s\n", data->pMessage);
        for(uint32_t i=0;i<data->objectCount;i++)
            fprintf(stderr,"Mine graphics validation object: type=%u handle=0x%llx name=%s\n",
                unsigned(data->pObjects[i].objectType),(unsigned long long)data->pObjects[i].objectHandle,
                data->pObjects[i].pObjectName?data->pObjects[i].pObjectName:"");
    }
    return VK_FALSE;
}
VkFormat depthFormat(uint32_t format) {
    switch(format) {
    case MINE_GFX_DEPTH32_FLOAT: return VK_FORMAT_D32_SFLOAT;
    case MINE_GFX_DEPTH24_STENCIL8: return VK_FORMAT_D24_UNORM_S8_UINT;
    case MINE_GFX_DEPTH32_STENCIL8: return VK_FORMAT_D32_SFLOAT_S8_UINT;
    default: return VK_FORMAT_UNDEFINED;
    }
}
VkImageAspectFlags depthAspects(uint32_t format) {
    return format==MINE_GFX_DEPTH32_FLOAT ? VK_IMAGE_ASPECT_DEPTH_BIT :
        VK_IMAGE_ASPECT_DEPTH_BIT|VK_IMAGE_ASPECT_STENCIL_BIT;
}
VkFormat sampledColorFormat(uint32_t format) {
    switch(format) {
    case 10: return VK_FORMAT_R8_UNORM;
    case 25: return VK_FORMAT_R16_SFLOAT;
    case 30: return VK_FORMAT_R8G8_UNORM;
    case 55: return VK_FORMAT_R32_SFLOAT;
    case 65: return VK_FORMAT_R16G16_SFLOAT;
    case 70: return VK_FORMAT_R8G8B8A8_UNORM;
    case 71: return VK_FORMAT_R8G8B8A8_SRGB;
    case 80: return VK_FORMAT_B8G8R8A8_UNORM;
    case 81: return VK_FORMAT_B8G8R8A8_SRGB;
    case 105: return VK_FORMAT_R32G32_SFLOAT;
    case 115: return VK_FORMAT_R16G16B16A16_SFLOAT;
    case 125: return VK_FORMAT_R32G32B32A32_SFLOAT;
    default: return VK_FORMAT_UNDEFINED;
    }
}
VkFormatFeatureFlags optimalFormatFeatures(Device &device,VkFormat format) {
    std::lock_guard lock(device.formatFeaturesMutex);
    auto [found,inserted]=device.renderSamplingFeatures.try_emplace(format);
    if (inserted) {
        VkFormatProperties properties{};
        vkGetPhysicalDeviceFormatProperties(device.physical,format,&properties);
        found->second=properties.optimalTilingFeatures;
    }
    return found->second;
}
bool supportsFormatlessStorageWrite(Device &d, VkFormat format) {
    if(!d.coreFeatures.shaderStorageImageWriteWithoutFormat) return false;
    std::lock_guard lock(d.formatFeaturesMutex);
    auto [found,inserted]=d.formatlessWriteFormats.try_emplace(format);
    if(!inserted) return found->second;
    if(d.formatFeatureFlags2) {
        VkFormatProperties3 extended{VK_STRUCTURE_TYPE_FORMAT_PROPERTIES_3};
        VkFormatProperties2 props{VK_STRUCTURE_TYPE_FORMAT_PROPERTIES_2,&extended};
        vkGetPhysicalDeviceFormatProperties2(d.physical,format,&props);
        const auto required=VK_FORMAT_FEATURE_2_STORAGE_IMAGE_BIT|VK_FORMAT_FEATURE_2_STORAGE_WRITE_WITHOUT_FORMAT_BIT;
        found->second=(extended.optimalTilingFeatures&required)==required;
    } else {
        // These supported Metal formats belong to Vulkan's legacy storage-without-format list.
        switch(format) {
        case VK_FORMAT_R8G8B8A8_UNORM:
        case VK_FORMAT_R16G16B16A16_SFLOAT: case VK_FORMAT_R32G32B32A32_SFLOAT: {
            VkFormatProperties props{};
            vkGetPhysicalDeviceFormatProperties(d.physical,format,&props);
            found->second=(props.optimalTilingFeatures&VK_FORMAT_FEATURE_STORAGE_IMAGE_BIT)!=0;
            break;
        }
        default: break;
        }
    }
    return found->second;
}
VkRenderPass defaultColorPass(Device &d, uint32_t format) {
    if (format==10) return d.r8Pass;
    if (format==25) return d.r16Pass;
    if (format==30) return d.rg8Pass;
    if (format==55) return d.r32Pass;
    if (format==65) return d.rg16Pass;
    if (format==80) return d.bgraPass;
    if (format==105) return d.rg32Pass;
    if (format==115) return d.rgbaHalfPass;
    return format==70 ? d.pass : VK_NULL_HANDLE;
}
uint32_t colorPixelBytes(uint32_t format) {
    switch(format) {
    case 10: return 1;
    case 25: case 30: return 2;
    case 105:
    case 115: return 8;
    case 125: return 16;
    default: return 4;
    }
}
bool supportsDepthFormat(Device &d, uint32_t format) {
    return format==MINE_GFX_DEPTH32_FLOAT || (format==MINE_GFX_DEPTH24_STENCIL8 && d.depth24Stencil8) ||
           (format==MINE_GFX_DEPTH32_STENCIL8 && d.depth32Stencil8);
}
bool probeDepthFormat(Device &d, VkFormat format) {
    VkImageFormatProperties properties{};
    return vkGetPhysicalDeviceImageFormatProperties(d.physical,format,VK_IMAGE_TYPE_2D,VK_IMAGE_TILING_OPTIMAL,
        VK_IMAGE_USAGE_DEPTH_STENCIL_ATTACHMENT_BIT,0,&properties)==VK_SUCCESS &&
        (properties.sampleCounts&VK_SAMPLE_COUNT_1_BIT);
}
bool hasSampleCount(VkSampleCountFlags supported,uint32_t samples) {
    return samples && !(samples&(samples-1)) && (supported&samples);
}
bool supportsSampleCount(const Device &d,uint32_t samples) {
    const auto &limits=d.properties.limits;
    return hasSampleCount(limits.framebufferColorSampleCounts&limits.framebufferDepthSampleCounts&
        limits.framebufferStencilSampleCounts,samples);
}
constexpr uint32_t colorActions=MINE_GFX_COLOR_LOAD|MINE_GFX_COLOR_LOAD_DONT_CARE|MINE_GFX_COLOR_STORE_DONT_CARE;
void renderPass(Device &d, VkFormat format, VkRenderPass *out, uint32_t depthPixelFormat=MINE_GFX_DEPTH32_FLOAT,
                const mine_gfx_depth_pass &actions={2,0,0,0,0},uint32_t colorFlags=0,
                VkSampleCountFlagBits samples=VK_SAMPLE_COUNT_1_BIT,bool resolve=false) {
    constexpr VkAttachmentLoadOp loadOps[]={VK_ATTACHMENT_LOAD_OP_DONT_CARE,VK_ATTACHMENT_LOAD_OP_LOAD,VK_ATTACHMENT_LOAD_OP_CLEAR};
    constexpr VkAttachmentStoreOp storeOps[]={VK_ATTACHMENT_STORE_OP_DONT_CARE,VK_ATTACHMENT_STORE_OP_STORE};
    VkAttachmentDescription a[3]{};
    uint32_t count=0;
    VkAttachmentReference color{count,VK_IMAGE_LAYOUT_COLOR_ATTACHMENT_OPTIMAL};
    if(format!=VK_FORMAT_UNDEFINED) {
        auto &attachment=a[count++];
        attachment.format=format;
        attachment.samples=samples;
        attachment.loadOp=colorFlags&MINE_GFX_COLOR_LOAD ? VK_ATTACHMENT_LOAD_OP_LOAD :
            colorFlags&MINE_GFX_COLOR_LOAD_DONT_CARE ? VK_ATTACHMENT_LOAD_OP_DONT_CARE : VK_ATTACHMENT_LOAD_OP_CLEAR;
        attachment.storeOp=colorFlags&MINE_GFX_COLOR_STORE_DONT_CARE ? VK_ATTACHMENT_STORE_OP_DONT_CARE :
            VK_ATTACHMENT_STORE_OP_STORE;
        attachment.initialLayout=color.layout;
        attachment.finalLayout=samples==VK_SAMPLE_COUNT_1_BIT ?
            VK_IMAGE_LAYOUT_TRANSFER_SRC_OPTIMAL : VK_IMAGE_LAYOUT_COLOR_ATTACHMENT_OPTIMAL;
    }
    VkAttachmentReference depth{count,VK_IMAGE_LAYOUT_DEPTH_STENCIL_ATTACHMENT_OPTIMAL};
    if(depthPixelFormat) {
        auto &attachment=a[count++];
        attachment.format=depthFormat(depthPixelFormat);
        attachment.samples=samples;
        attachment.loadOp=loadOps[actions.depth_load];
        attachment.storeOp=storeOps[actions.depth_store];
        attachment.stencilLoadOp=loadOps[actions.stencil_load];
        attachment.stencilStoreOp=storeOps[actions.stencil_store];
        attachment.initialLayout=depth.layout;
        attachment.finalLayout=depth.layout;
    }
    VkAttachmentReference resolved{count,VK_IMAGE_LAYOUT_COLOR_ATTACHMENT_OPTIMAL};
    if(resolve) {
        auto &attachment=a[count++];
        attachment.format=format;
        attachment.samples=VK_SAMPLE_COUNT_1_BIT;
        attachment.loadOp=VK_ATTACHMENT_LOAD_OP_DONT_CARE;
        attachment.storeOp=VK_ATTACHMENT_STORE_OP_STORE;
        attachment.stencilLoadOp=VK_ATTACHMENT_LOAD_OP_DONT_CARE;
        attachment.stencilStoreOp=VK_ATTACHMENT_STORE_OP_DONT_CARE;
        attachment.initialLayout=resolved.layout;
        attachment.finalLayout=VK_IMAGE_LAYOUT_TRANSFER_SRC_OPTIMAL;
    }
    VkSubpassDescription sub{};
    sub.pipelineBindPoint = VK_PIPELINE_BIND_POINT_GRAPHICS;
    sub.colorAttachmentCount = format!=VK_FORMAT_UNDEFINED;
    sub.pColorAttachments = sub.colorAttachmentCount ? &color : nullptr;
    sub.pResolveAttachments = resolve ? &resolved : nullptr;
    sub.pDepthStencilAttachment = depthPixelFormat ? &depth : nullptr;
    VkSubpassDependency deps[2]{};
    deps[0].srcSubpass = VK_SUBPASS_EXTERNAL;
    deps[0].dstSubpass = 0;
    deps[0].srcStageMask = VK_PIPELINE_STAGE_COLOR_ATTACHMENT_OUTPUT_BIT |
                           VK_PIPELINE_STAGE_EARLY_FRAGMENT_TESTS_BIT |
                           VK_PIPELINE_STAGE_LATE_FRAGMENT_TESTS_BIT |
                           VK_PIPELINE_STAGE_TRANSFER_BIT;
    deps[0].dstStageMask =
        VK_PIPELINE_STAGE_COLOR_ATTACHMENT_OUTPUT_BIT | VK_PIPELINE_STAGE_EARLY_FRAGMENT_TESTS_BIT |
        VK_PIPELINE_STAGE_LATE_FRAGMENT_TESTS_BIT;
    deps[0].srcAccessMask = VK_ACCESS_COLOR_ATTACHMENT_WRITE_BIT |
                            VK_ACCESS_DEPTH_STENCIL_ATTACHMENT_WRITE_BIT |
                            VK_ACCESS_TRANSFER_READ_BIT | VK_ACCESS_TRANSFER_WRITE_BIT;
    deps[0].dstAccessMask =
        VK_ACCESS_COLOR_ATTACHMENT_READ_BIT | VK_ACCESS_COLOR_ATTACHMENT_WRITE_BIT | VK_ACCESS_DEPTH_STENCIL_ATTACHMENT_READ_BIT |
        VK_ACCESS_DEPTH_STENCIL_ATTACHMENT_WRITE_BIT;
    deps[1].srcSubpass = 0;
    deps[1].dstSubpass = VK_SUBPASS_EXTERNAL;
    deps[1].srcStageMask = VK_PIPELINE_STAGE_COLOR_ATTACHMENT_OUTPUT_BIT;
    deps[1].dstStageMask = VK_PIPELINE_STAGE_TRANSFER_BIT;
    deps[1].srcAccessMask = VK_ACCESS_COLOR_ATTACHMENT_WRITE_BIT;
    deps[1].dstAccessMask = VK_ACCESS_TRANSFER_READ_BIT;
    VkRenderPassCreateInfo r{VK_STRUCTURE_TYPE_RENDER_PASS_CREATE_INFO};
    r.attachmentCount = count;
    r.pAttachments = a;
    r.subpassCount = 1;
    r.pSubpasses = &sub;
    r.dependencyCount = sub.colorAttachmentCount ? 2 : !!depthPixelFormat;
    r.pDependencies = deps;
    vkcheck(vkCreateRenderPass(d.device, &r, nullptr, out), "vkCreateRenderPass");
}
VkRenderPass configuredPass(Device &d,uint32_t color,uint32_t depth,const mine_gfx_depth_pass &actions,
                            uint32_t colorFlags=0,VkSampleCountFlagBits samples=VK_SAMPLE_COUNT_1_BIT,bool resolve=false) {
    const std::array key{color,depth,actions.depth_load,actions.depth_store,actions.stencil_load,actions.stencil_store,
        colorFlags,uint32_t(samples),uint32_t(resolve)};
    auto [entry,inserted]=d.renderPasses.try_emplace(key);
    if(inserted) {
        try {renderPass(d,sampledColorFormat(color),&entry->second,depth,actions,colorFlags,samples,resolve);}
        catch(...) {d.renderPasses.erase(entry);throw;}
    }
    return entry->second;
}
// Device::mutex is held by callers. Every leaf command shares this bounded
// pool of command resources. Only final-reference retirement after a successful
// fence observation resets and returns them; no in-flight fence is reused.
bool acquireCommandResources(const std::shared_ptr<Command> &command, bool needsFence=true) {
    auto d=command->owner;
    {
        std::lock_guard lock(d->commandResourcesMutex);
        if (d->idleCommandCount) {
            const auto &resources=d->idleCommandResources[--d->idleCommandCount];
            command->pool=resources.pool;
            command->command=resources.command;
            command->fence=resources.fence;
        }
    }
    const bool reused=command->pool!=VK_NULL_HANDLE;
    if (!reused) {
        VkCommandPoolCreateInfo pool{VK_STRUCTURE_TYPE_COMMAND_POOL_CREATE_INFO};
        pool.queueFamilyIndex=d->family;
        vkcheck(vkCreateCommandPool(d->device,&pool,nullptr,&command->pool),"create command pool");
        VkCommandBufferAllocateInfo allocate{VK_STRUCTURE_TYPE_COMMAND_BUFFER_ALLOCATE_INFO};
        allocate.commandPool=command->pool;
        allocate.level=VK_COMMAND_BUFFER_LEVEL_PRIMARY;
        allocate.commandBufferCount=1;
        vkcheck(vkAllocateCommandBuffers(d->device,&allocate,&command->command),"allocate command buffer");
    }
    if (needsFence) ensureCommandFence(*command);
    command->recycleCommandResources=true;
    return reused;
}
void initializePrivateBufferLocked(const std::shared_ptr<Buffer> &buffer) {
    auto d=buffer->owner;
    auto command=std::make_shared<Command>();
    command->owner=d;
    // Reuse the retained upload list: no public handle needs to remain alive
    // while the asynchronous initialization is still executing on the GPU.
    command->renderUploads.push_back(buffer);
    d->reservePending(1);
    const bool reused=acquireCommandResources(command);
    VkCommandBufferBeginInfo begin{VK_STRUCTURE_TYPE_COMMAND_BUFFER_BEGIN_INFO};
    begin.flags=VK_COMMAND_BUFFER_USAGE_ONE_TIME_SUBMIT_BIT;
    vkcheck(vkBeginCommandBuffer(command->command,&begin),"begin private buffer initialization");
    const uint64_t fillBytes=(buffer->size+3)&~uint64_t(3);
    vkCmdFillBuffer(command->command,buffer->buffer,0,fillBytes,0);
    VkBufferMemoryBarrier barrier{VK_STRUCTURE_TYPE_BUFFER_MEMORY_BARRIER};
    barrier.srcAccessMask=VK_ACCESS_TRANSFER_WRITE_BIT;
    barrier.dstAccessMask=VK_ACCESS_MEMORY_READ_BIT|VK_ACCESS_MEMORY_WRITE_BIT;
    barrier.srcQueueFamilyIndex=barrier.dstQueueFamilyIndex=VK_QUEUE_FAMILY_IGNORED;
    barrier.buffer=buffer->buffer;
    barrier.size=fillBytes;
    vkCmdPipelineBarrier(command->command,VK_PIPELINE_STAGE_TRANSFER_BIT,VK_PIPELINE_STAGE_ALL_COMMANDS_BIT,
                         0,0,nullptr,1,&barrier,0,nullptr);
    vkcheck(vkEndCommandBuffer(command->command),"end private buffer initialization");
    VkSubmitInfo submit{VK_STRUCTURE_TYPE_SUBMIT_INFO};
    submit.commandBufferCount=1;
    submit.pCommandBuffers=&command->command;
    const auto result=vkQueueSubmit(d->queue,1,&submit,command->fence);
    if (result!=VK_SUCCESS) {
        command->failure.store(result);
        command->state.store(MINE_GFX_COMMAND_FAILED);
        vkcheck(result,"submit private buffer initialization");
    }
    // Every later user command submits to this same serialized queue. The
    // barrier publishes zeroes before a later shader, vertex or transfer use.
    command->state.store(MINE_GFX_SUBMITTED);
    d->pending.push_back(command);
    ++d->stats.queue_submits;
    d->notify();
    static const bool trace=[] {
        const char *value=std::getenv("MINE_TRACE_GPU_ALLOCATIONS");
        return value&&!std::strcmp(value,"1");
    }();
    if (trace) std::fprintf(stderr,"{\"event\":\"gfx_private_zero\",\"logical_bytes\":%llu,\"fill_bytes\":%llu,\"reused_command_resources\":%s}\n",
        (unsigned long long)buffer->size,(unsigned long long)fillBytes,reused?"true":"false");
}
enum class PrivateBufferInitialization { Zero, Deferred };
std::shared_ptr<Buffer> allocateBuffer(const std::shared_ptr<Device> &d, uint64_t bytes,
                                       uint32_t usage, VkBufferUsageFlags flags,bool hostCached=false,
                                       PrivateBufferInitialization initialization=PrivateBufferInitialization::Zero) {
    auto b = std::make_shared<Buffer>();
    b->owner = d;
    b->size = bytes;
    b->usage = usage;
    const bool deviceLocal=usage&MINE_GFX_PRIVATE_BUFFER;
    const bool reuse=!deviceLocal || initialization==PrivateBufferInitialization::Deferred;
    const bool padWords=deviceLocal || (flags&(VK_BUFFER_USAGE_UNIFORM_BUFFER_BIT|VK_BUFFER_USAGE_STORAGE_BUFFER_BIT));
    need(!padWords || bytes<=UINT64_MAX-3,"graphics buffer word alignment overflow");
    const uint64_t capacity=padWords ? (bytes+3)&~uint64_t(3) : bytes;
    if (deviceLocal) flags|=VK_BUFFER_USAGE_TRANSFER_DST_BIT;
    if (d->bufferPool.take(capacity,flags,deviceLocal,hostCached,reuse,*b)) {
        // A new Metal logical buffer is zero initialized, including when its
        // Vulkan storage came from an earlier, completed resource.
        if (b->mapped) std::memset(b->mapped,0,capacity);
        b->recyclable=true;
        return b;
    }
    b->capacity=capacity;
    if (capacity<=BufferPool::maxBufferBytes) {
        b->capacity=256;
        while (b->capacity<capacity) b->capacity*=2;
    }
    b->flags=flags;
    b->deviceLocal=deviceLocal;
    b->hostCached=hostCached;
    VkBufferCreateInfo ci{VK_STRUCTURE_TYPE_BUFFER_CREATE_INFO};
    ci.size = b->capacity;
    ci.usage = flags;
    ci.sharingMode = VK_SHARING_MODE_EXCLUSIVE;
    vkcheck(vkCreateBuffer(d->device, &ci, nullptr, &b->buffer), "vkCreateBuffer");
    VkMemoryRequirements req;
    vkGetBufferMemoryRequirements(d->device, b->buffer, &req);
    VkMemoryAllocateInfo alloc{VK_STRUCTURE_TYPE_MEMORY_ALLOCATE_INFO};
    alloc.allocationSize = req.size;
    VkMemoryPropertyFlags memory=deviceLocal?VK_MEMORY_PROPERTY_DEVICE_LOCAL_BIT:
        VK_MEMORY_PROPERTY_HOST_VISIBLE_BIT|VK_MEMORY_PROPERTY_HOST_COHERENT_BIT;
    if(hostCached)memory|=VK_MEMORY_PROPERTY_HOST_CACHED_BIT;
    alloc.memoryTypeIndex=d->memoryType(req.memoryTypeBits,memory);
    vkcheck(d->allocateMemory(alloc,b->memory,b->allocation),"vkAllocateMemory(buffer)");
    vkcheck(vkBindBufferMemory(d->device,b->buffer,b->memory,0),"vkBindBufferMemory");
    if (!deviceLocal) {
        vkcheck(vkMapMemory(d->device,b->memory,0,b->capacity,0,&b->mapped),"vkMapMemory");
        std::memset(b->mapped,0,capacity);
    }
    d->bufferPool.allocated();
    b->recyclable=reuse;
    if (deviceLocal && initialization==PrivateBufferInitialization::Zero) initializePrivateBufferLocked(b);
    return b;
}
std::shared_ptr<Buffer> importHostBuffer(const std::shared_ptr<Device> &device,
                                         void *bytes,size_t allocation,uint64_t length,
                                         VkBufferUsageFlags usage) {
    constexpr auto handle=VK_EXTERNAL_MEMORY_HANDLE_TYPE_HOST_ALLOCATION_BIT_EXT;
    const auto alignment=device->hostImportAlignment;
    if(!device->getMemoryHostPointerProperties || !alignment || !bytes ||
       reinterpret_cast<uintptr_t>(bytes)%alignment || allocation%alignment ||
       !length || length>allocation)
        throw Error(MINE_GFX_UNSUPPORTED,"host allocation does not meet Vulkan import requirements");

    VkPhysicalDeviceExternalBufferInfo query{VK_STRUCTURE_TYPE_PHYSICAL_DEVICE_EXTERNAL_BUFFER_INFO};
    query.usage=usage;
    query.handleType=handle;
    VkExternalBufferProperties external{VK_STRUCTURE_TYPE_EXTERNAL_BUFFER_PROPERTIES};
    vkGetPhysicalDeviceExternalBufferProperties(device->physical,&query,&external);
    const auto features=external.externalMemoryProperties.externalMemoryFeatures;
    if(!(features&VK_EXTERNAL_MEMORY_FEATURE_IMPORTABLE_BIT))
        throw Error(MINE_GFX_UNSUPPORTED,"Vulkan cannot import host memory for this buffer usage");

    auto buffer=std::make_shared<Buffer>();
    buffer->owner=device;
    buffer->size=length;
    buffer->capacity=length;
    if (usage&(VK_BUFFER_USAGE_UNIFORM_BUFFER_BIT|VK_BUFFER_USAGE_STORAGE_BUFFER_BIT)) {
        if (length>UINT64_MAX-3 || ((length+3)&~uint64_t(3))>allocation)
            throw Error(MINE_GFX_UNSUPPORTED,"host allocation has no space for the final shader buffer word");
        buffer->capacity=(length+3)&~uint64_t(3);
    }
    VkExternalMemoryBufferCreateInfo host{VK_STRUCTURE_TYPE_EXTERNAL_MEMORY_BUFFER_CREATE_INFO};
    host.handleTypes=handle;
    VkBufferCreateInfo info{VK_STRUCTURE_TYPE_BUFFER_CREATE_INFO,&host};
    info.size=buffer->capacity;
    info.usage=usage;
    info.sharingMode=VK_SHARING_MODE_EXCLUSIVE;
    if(vkCreateBuffer(device->device,&info,nullptr,&buffer->buffer)!=VK_SUCCESS)
        throw Error(MINE_GFX_UNSUPPORTED,"Vulkan could not create a host-backed buffer");

    VkMemoryRequirements req;
    vkGetBufferMemoryRequirements(device->device,buffer->buffer,&req);
    VkMemoryHostPointerPropertiesEXT hostProperties{VK_STRUCTURE_TYPE_MEMORY_HOST_POINTER_PROPERTIES_EXT};
    if(req.size>allocation ||
       device->getMemoryHostPointerProperties(device->device,handle,bytes,&hostProperties)!=VK_SUCCESS)
        throw Error(MINE_GFX_UNSUPPORTED,"Vulkan rejected the host pointer");

    VkMemoryDedicatedAllocateInfo dedicated{VK_STRUCTURE_TYPE_MEMORY_DEDICATED_ALLOCATE_INFO};
    dedicated.buffer=buffer->buffer;
    VkImportMemoryHostPointerInfoEXT import{VK_STRUCTURE_TYPE_IMPORT_MEMORY_HOST_POINTER_INFO_EXT};
    import.handleType=handle;
    import.pHostPointer=bytes;
    if(features&VK_EXTERNAL_MEMORY_FEATURE_DEDICATED_ONLY_BIT)import.pNext=&dedicated;
    VkMemoryAllocateInfo memory{VK_STRUCTURE_TYPE_MEMORY_ALLOCATE_INFO,&import};
    memory.allocationSize=allocation;
    // CPU access uses the original allocation. Reject noncoherent types whose
    // cache maintenance cannot be expressed through that pointer.
    memory.memoryTypeIndex=device->memoryType(req.memoryTypeBits&hostProperties.memoryTypeBits,
        VK_MEMORY_PROPERTY_HOST_VISIBLE_BIT|VK_MEMORY_PROPERTY_HOST_COHERENT_BIT);
    VkDeviceMemory imported=VK_NULL_HANDLE;
    if(vkAllocateMemory(device->device,&memory,nullptr,&imported)!=VK_SUCCESS)
        throw Error(MINE_GFX_UNSUPPORTED,"Vulkan could not import the host pages");
    buffer->memory=imported;
    if(vkBindBufferMemory(device->device,buffer->buffer,buffer->memory,0)!=VK_SUCCESS)
        throw Error(MINE_GFX_UNSUPPORTED,"Vulkan could not bind the imported host pages");
    return buffer;
}
void allocateAttachment(Device &d, Attachment &a, uint32_t width, uint32_t height, VkFormat format,
                        VkImageUsageFlags usage,VkImageAspectFlags aspect,VkSampleCountFlagBits samples=VK_SAMPLE_COUNT_1_BIT,
                        uint32_t levels=1,uint32_t layers=1,bool arrayTexture=false,bool cube=false,
                        HeapImageBinding *binding=nullptr) {
    VkFormatProperties props;
    vkGetPhysicalDeviceFormatProperties(d.physical, format, &props);
    VkFormatFeatureFlags required=0;
    if(usage&VK_IMAGE_USAGE_COLOR_ATTACHMENT_BIT) required|=VK_FORMAT_FEATURE_COLOR_ATTACHMENT_BIT;
    if(usage&VK_IMAGE_USAGE_DEPTH_STENCIL_ATTACHMENT_BIT) required|=VK_FORMAT_FEATURE_DEPTH_STENCIL_ATTACHMENT_BIT;
    if(usage&VK_IMAGE_USAGE_SAMPLED_BIT) required|=VK_FORMAT_FEATURE_SAMPLED_IMAGE_BIT;
    if(usage&VK_IMAGE_USAGE_STORAGE_BIT) required|=VK_FORMAT_FEATURE_STORAGE_IMAGE_BIT;
    if((props.optimalTilingFeatures&required)!=required)
        throw Error(MINE_GFX_UNSUPPORTED,"image format does not support the requested usages");
    const VkImageCreateFlags flags=(cube?VK_IMAGE_CREATE_CUBE_COMPATIBLE_BIT:0) |
                                   (binding?VK_IMAGE_CREATE_ALIAS_BIT:0);
    if(binding||samples!=VK_SAMPLE_COUNT_1_BIT||levels>1||layers>1||(usage&VK_IMAGE_USAGE_STORAGE_BIT)) {
        VkImageFormatProperties image{};
        if(vkGetPhysicalDeviceImageFormatProperties(d.physical,format,VK_IMAGE_TYPE_2D,VK_IMAGE_TILING_OPTIMAL,
            usage,flags,&image)!=VK_SUCCESS||!(image.sampleCounts&samples))
            throw Error(MINE_GFX_UNSUPPORTED,"image format or sample count unsupported");
        need(width<=image.maxExtent.width&&height<=image.maxExtent.height&&
             levels<=image.maxMipLevels&&layers<=image.maxArrayLayers,"image exceeds format limits");
    }
    VkImageCreateInfo ci{VK_STRUCTURE_TYPE_IMAGE_CREATE_INFO};
    ci.imageType = VK_IMAGE_TYPE_2D;
    ci.flags = flags;
    ci.format = format;
    ci.extent = {width, height, 1};
    ci.mipLevels = levels;
    ci.arrayLayers = layers;
    ci.samples = samples;
    ci.tiling = VK_IMAGE_TILING_OPTIMAL;
    ci.usage = usage;
    ci.sharingMode = VK_SHARING_MODE_EXCLUSIVE;
    ci.initialLayout = VK_IMAGE_LAYOUT_UNDEFINED;
    // Color attachments stay OPTIMAL. Video DPB/OUTPUT images use a separate
    // path that never combines VkVideoProfileListInfoKHR with DRM-modifier
    // tiling (VUID-VkImageCreateInfo-pNext-06811).
    vkcheck(vkCreateImage(d.device, &ci, nullptr, &a.image), "vkCreateImage");
    if (binding) {
        VkMemoryDedicatedRequirements dedicated{VK_STRUCTURE_TYPE_MEMORY_DEDICATED_REQUIREMENTS};
        VkMemoryRequirements2 req{VK_STRUCTURE_TYPE_MEMORY_REQUIREMENTS_2, &dedicated};
        VkImageMemoryRequirementsInfo2 query{VK_STRUCTURE_TYPE_IMAGE_MEMORY_REQUIREMENTS_INFO_2};
        query.image = a.image;
        vkGetImageMemoryRequirements2(d.device, &query, &req);
        *binding->requirements = heapRequirements(d, req, dedicated);
        if (!binding->heap) return;
        auto lease = reserveHeapRange(binding->heap, *binding->requirements,
                                      req.memoryRequirements.memoryTypeBits, binding->offset);
        *binding->lease = std::move(lease);
        vkcheck(vkBindImageMemory(d.device, a.image, binding->heap->memory, (*binding->lease)->offset),
                "bind Metal heap image memory");
    } else {
        VkMemoryRequirements req;
        vkGetImageMemoryRequirements(d.device, a.image, &req);
        VkMemoryAllocateInfo alloc{VK_STRUCTURE_TYPE_MEMORY_ALLOCATE_INFO};
        alloc.allocationSize = req.size;
        alloc.memoryTypeIndex = d.memoryType(req.memoryTypeBits, VK_MEMORY_PROPERTY_DEVICE_LOCAL_BIT);
        vkcheck(d.allocateMemory(alloc, a.memory, a.allocation), "vkAllocateMemory(image)");
        vkcheck(vkBindImageMemory(d.device, a.image, a.memory, 0), "vkBindImageMemory");
    }
    VkImageViewCreateInfo vi{VK_STRUCTURE_TYPE_IMAGE_VIEW_CREATE_INFO};
    vi.image = a.image;
    vi.viewType = arrayTexture ? VK_IMAGE_VIEW_TYPE_2D_ARRAY : VK_IMAGE_VIEW_TYPE_2D;
    vi.format = format;
    vi.subresourceRange = {aspect, 0, 1, 0, cube ? 1u : layers};
    vkcheck(vkCreateImageView(d.device, &vi, nullptr, &a.view), "vkCreateImageView");
}
void allocateMipView(Target &target,VkFormat format) {
    VkImageViewCreateInfo view{VK_STRUCTURE_TYPE_IMAGE_VIEW_CREATE_INFO};
    view.image=target.color.image;
    view.viewType=target.cubeTexture ? VK_IMAGE_VIEW_TYPE_CUBE : target.arrayTexture ? VK_IMAGE_VIEW_TYPE_2D_ARRAY : VK_IMAGE_VIEW_TYPE_2D;
    view.format=format;
    view.subresourceRange=target.colorRange();
    vkcheck(vkCreateImageView(target.owner->device,&view,nullptr,&target.mipView),"vkCreateImageView(mip chain)");
}
bool allocateExternalColor(Target&t,VkFormat format,const uint64_t *consumer=nullptr,size_t count=0,bool transferOnly=false){
    auto&d=*t.owner;
    VkDrmFormatModifierPropertiesListEXT list{VK_STRUCTURE_TYPE_DRM_FORMAT_MODIFIER_PROPERTIES_LIST_EXT};
    VkFormatProperties2 properties{VK_STRUCTURE_TYPE_FORMAT_PROPERTIES_2};properties.pNext=&list;
    vkGetPhysicalDeviceFormatProperties2(d.physical,format,&properties);
    std::vector<VkDrmFormatModifierPropertiesEXT> modifiers(list.drmFormatModifierCount);
    list.pDrmFormatModifierProperties=modifiers.data();vkGetPhysicalDeviceFormatProperties2(d.physical,format,&properties);
    std::stable_sort(modifiers.begin(),modifiers.end(),[](auto&a,auto&b){return a.drmFormatModifier!=0 && b.drmFormatModifier==0;});
    const VkImageUsageFlags baseUsage=VK_IMAGE_USAGE_SAMPLED_BIT|VK_IMAGE_USAGE_TRANSFER_SRC_BIT|
        (transferOnly?VK_IMAGE_USAGE_TRANSFER_DST_BIT:VK_IMAGE_USAGE_COLOR_ATTACHMENT_BIT);
    std::vector<uint64_t> acceptedModifiers;
    auto findModifier=[&](VkImageUsageFlags usage) {
        acceptedModifiers.clear();
        for(auto &m:modifiers) {
            VkFormatFeatureFlags required=VK_FORMAT_FEATURE_SAMPLED_IMAGE_BIT|VK_FORMAT_FEATURE_TRANSFER_SRC_BIT;
            if(usage&VK_IMAGE_USAGE_COLOR_ATTACHMENT_BIT)required|=VK_FORMAT_FEATURE_COLOR_ATTACHMENT_BIT;
            if(usage&VK_IMAGE_USAGE_TRANSFER_DST_BIT)required|=VK_FORMAT_FEATURE_TRANSFER_DST_BIT;
            if(m.drmFormatModifierPlaneCount!=1||(m.drmFormatModifierTilingFeatures&required)!=required)continue;
            if(consumer&&std::find(consumer,consumer+count,m.drmFormatModifier)==consumer+count)continue;
            VkPhysicalDeviceImageDrmFormatModifierInfoEXT mi{VK_STRUCTURE_TYPE_PHYSICAL_DEVICE_IMAGE_DRM_FORMAT_MODIFIER_INFO_EXT};mi.drmFormatModifier=m.drmFormatModifier;mi.sharingMode=VK_SHARING_MODE_EXCLUSIVE;
            VkPhysicalDeviceExternalImageFormatInfo ei{VK_STRUCTURE_TYPE_PHYSICAL_DEVICE_EXTERNAL_IMAGE_FORMAT_INFO};ei.handleType=VK_EXTERNAL_MEMORY_HANDLE_TYPE_DMA_BUF_BIT_EXT;ei.pNext=&mi;
            VkPhysicalDeviceImageFormatInfo2 fi{VK_STRUCTURE_TYPE_PHYSICAL_DEVICE_IMAGE_FORMAT_INFO_2};fi.pNext=&ei;fi.format=format;fi.type=VK_IMAGE_TYPE_2D;fi.tiling=VK_IMAGE_TILING_DRM_FORMAT_MODIFIER_EXT;fi.usage=usage;
            VkExternalImageFormatProperties ep{VK_STRUCTURE_TYPE_EXTERNAL_IMAGE_FORMAT_PROPERTIES};VkImageFormatProperties2 ip{VK_STRUCTURE_TYPE_IMAGE_FORMAT_PROPERTIES_2};ip.pNext=&ep;
            if(vkGetPhysicalDeviceImageFormatProperties2(d.physical,&fi,&ip)!=VK_SUCCESS ||
               !(ep.externalMemoryProperties.externalMemoryFeatures&VK_EXTERNAL_MEMORY_FEATURE_EXPORTABLE_BIT))
                continue;
            const auto &limits=ip.imageFormatProperties;
            if(t.width<=limits.maxExtent.width && t.height<=limits.maxExtent.height &&
               limits.maxExtent.depth>=1 && limits.maxMipLevels>=1 && limits.maxArrayLayers>=1 &&
               (limits.sampleCounts&VK_SAMPLE_COUNT_1_BIT))
                acceptedModifiers.push_back(m.drmFormatModifier);
        }
        return !acceptedModifiers.empty();
    };
    VkImageUsageFlags usage=baseUsage|VK_IMAGE_USAGE_TRANSFER_DST_BIT;
    t.uploadable=findModifier(usage);
    if(!t.uploadable&&!findModifier(usage=baseUsage)){
        if(consumer||d.externalOptional)return false; // No allocation has been created yet.
        throw Error(MINE_GFX_UNSUPPORTED,"exportable single-plane DRM color image unavailable");
    }
    // Every entry must support this image. Let Vulkan choose its optimal layout
    // for the actual extent, then query that choice below for DMA-BUF export.
    VkImageDrmFormatModifierListCreateInfoEXT modifier{VK_STRUCTURE_TYPE_IMAGE_DRM_FORMAT_MODIFIER_LIST_CREATE_INFO_EXT};modifier.drmFormatModifierCount=acceptedModifiers.size();modifier.pDrmFormatModifiers=acceptedModifiers.data();
    VkExternalMemoryImageCreateInfo external{VK_STRUCTURE_TYPE_EXTERNAL_MEMORY_IMAGE_CREATE_INFO};external.pNext=&modifier;external.handleTypes=VK_EXTERNAL_MEMORY_HANDLE_TYPE_DMA_BUF_BIT_EXT;
    VkImageCreateInfo ci{VK_STRUCTURE_TYPE_IMAGE_CREATE_INFO};ci.pNext=&external;ci.imageType=VK_IMAGE_TYPE_2D;ci.format=format;ci.extent={t.width,t.height,1};ci.mipLevels=ci.arrayLayers=1;ci.samples=VK_SAMPLE_COUNT_1_BIT;ci.tiling=VK_IMAGE_TILING_DRM_FORMAT_MODIFIER_EXT;ci.usage=usage;ci.sharingMode=VK_SHARING_MODE_EXCLUSIVE;ci.initialLayout=VK_IMAGE_LAYOUT_UNDEFINED;
    vkcheck(vkCreateImage(d.device,&ci,nullptr,&t.color.image),"vkCreateImage(external DRM)");
    VkMemoryRequirements requirements;vkGetImageMemoryRequirements(d.device,t.color.image,&requirements);
    VkMemoryDedicatedAllocateInfo dedicated{VK_STRUCTURE_TYPE_MEMORY_DEDICATED_ALLOCATE_INFO};dedicated.image=t.color.image;
    VkExportMemoryAllocateInfo exportInfo{VK_STRUCTURE_TYPE_EXPORT_MEMORY_ALLOCATE_INFO};exportInfo.handleTypes=VK_EXTERNAL_MEMORY_HANDLE_TYPE_DMA_BUF_BIT_EXT;exportInfo.pNext=&dedicated;
    VkMemoryAllocateInfo alloc{VK_STRUCTURE_TYPE_MEMORY_ALLOCATE_INFO};alloc.pNext=&exportInfo;alloc.allocationSize=requirements.size;
    if(consumer) {
        // A successful DMA-BUF import says nothing about PCI peer access to
        // discrete VRAM. Both adapters can DMA system RAM without a CPU map.
        uint32_t type=0;
        for(;type<d.memory.memoryTypeCount;++type) {
            const auto &memory=d.memory.memoryTypes[type];
            if(!(requirements.memoryTypeBits&(1u<<type))||!(memory.propertyFlags&VK_MEMORY_PROPERTY_HOST_VISIBLE_BIT))continue;
            if(d.properties.deviceType==VK_PHYSICAL_DEVICE_TYPE_DISCRETE_GPU&&
               (d.memory.memoryHeaps[memory.heapIndex].flags&VK_MEMORY_HEAP_DEVICE_LOCAL_BIT))continue;
            break;
        }
        if(type==d.memory.memoryTypeCount) {
            vkDestroyImage(d.device,t.color.image,nullptr);t.color.image=VK_NULL_HANDLE;
            return false;
        }
        alloc.memoryTypeIndex=type;t.peerAccessible=true;
    } else alloc.memoryTypeIndex=d.memoryType(requirements.memoryTypeBits,VK_MEMORY_PROPERTY_DEVICE_LOCAL_BIT);
    vkcheck(d.allocateMemory(alloc,t.color.memory,t.color.allocation),"vkAllocateMemory(external DRM)");
    vkcheck(vkBindImageMemory(d.device,t.color.image,t.color.memory,0),"vkBindImageMemory(external DRM)");
    VkImageDrmFormatModifierPropertiesEXT actual{VK_STRUCTURE_TYPE_IMAGE_DRM_FORMAT_MODIFIER_PROPERTIES_EXT};vkcheck(d.getModifier(d.device,t.color.image,&actual),"vkGetImageDrmFormatModifierPropertiesEXT");t.modifier=actual.drmFormatModifier;t.externalPlanes=1;
    VkImageViewCreateInfo vi{VK_STRUCTURE_TYPE_IMAGE_VIEW_CREATE_INFO};vi.image=t.color.image;vi.viewType=VK_IMAGE_VIEW_TYPE_2D;vi.format=format;vi.subresourceRange={VK_IMAGE_ASPECT_COLOR_BIT,0,1,0,1};
    vkcheck(vkCreateImageView(d.device,&vi,nullptr,&t.color.view),"vkCreateImageView(external DRM)");t.external=true;return true;
}
bool allocateExternalPlane(Target&t,VkFormat format){
    auto&d=*t.owner;
    need(d.getMemoryFd,"dma-buf export procedure unavailable");
    VkImageUsageFlags usage=VK_IMAGE_USAGE_TRANSFER_DST_BIT|VK_IMAGE_USAGE_TRANSFER_SRC_BIT|VK_IMAGE_USAGE_SAMPLED_BIT;
    auto tryTiling=[&](VkImageTiling tiling,uint64_t modifier)->bool{
        VkPhysicalDeviceImageDrmFormatModifierInfoEXT mi{VK_STRUCTURE_TYPE_PHYSICAL_DEVICE_IMAGE_DRM_FORMAT_MODIFIER_INFO_EXT};
        mi.drmFormatModifier=modifier;mi.sharingMode=VK_SHARING_MODE_EXCLUSIVE;
        VkPhysicalDeviceExternalImageFormatInfo ei{VK_STRUCTURE_TYPE_PHYSICAL_DEVICE_EXTERNAL_IMAGE_FORMAT_INFO};
        ei.handleType=VK_EXTERNAL_MEMORY_HANDLE_TYPE_DMA_BUF_BIT_EXT;
        if(tiling==VK_IMAGE_TILING_DRM_FORMAT_MODIFIER_EXT)ei.pNext=&mi;
        VkPhysicalDeviceImageFormatInfo2 fi{VK_STRUCTURE_TYPE_PHYSICAL_DEVICE_IMAGE_FORMAT_INFO_2};
        fi.pNext=&ei;fi.format=format;fi.type=VK_IMAGE_TYPE_2D;fi.tiling=tiling;fi.usage=usage;
        VkExternalImageFormatProperties ep{VK_STRUCTURE_TYPE_EXTERNAL_IMAGE_FORMAT_PROPERTIES};
        VkImageFormatProperties2 ip{VK_STRUCTURE_TYPE_IMAGE_FORMAT_PROPERTIES_2,&ep};
        if(vkGetPhysicalDeviceImageFormatProperties2(d.physical,&fi,&ip)!=VK_SUCCESS)return false;
        if(!(ep.externalMemoryProperties.externalMemoryFeatures&VK_EXTERNAL_MEMORY_FEATURE_EXPORTABLE_BIT))return false;
        if(t.width>ip.imageFormatProperties.maxExtent.width||t.height>ip.imageFormatProperties.maxExtent.height)return false;
        VkImageDrmFormatModifierListCreateInfoEXT modifierInfo{VK_STRUCTURE_TYPE_IMAGE_DRM_FORMAT_MODIFIER_LIST_CREATE_INFO_EXT};
        modifierInfo.drmFormatModifierCount=1;modifierInfo.pDrmFormatModifiers=&modifier;
        VkExternalMemoryImageCreateInfo external{VK_STRUCTURE_TYPE_EXTERNAL_MEMORY_IMAGE_CREATE_INFO};
        external.handleTypes=VK_EXTERNAL_MEMORY_HANDLE_TYPE_DMA_BUF_BIT_EXT;
        if(tiling==VK_IMAGE_TILING_DRM_FORMAT_MODIFIER_EXT)external.pNext=&modifierInfo;
        VkImageCreateInfo ci{VK_STRUCTURE_TYPE_IMAGE_CREATE_INFO};ci.pNext=&external;ci.imageType=VK_IMAGE_TYPE_2D;
        ci.format=format;ci.extent={t.width,t.height,1};ci.mipLevels=ci.arrayLayers=1;ci.samples=VK_SAMPLE_COUNT_1_BIT;
        ci.tiling=tiling;ci.usage=usage;ci.sharingMode=VK_SHARING_MODE_EXCLUSIVE;ci.initialLayout=VK_IMAGE_LAYOUT_UNDEFINED;
        if(vkCreateImage(d.device,&ci,nullptr,&t.color.image)!=VK_SUCCESS)return false;
        VkMemoryRequirements requirements;vkGetImageMemoryRequirements(d.device,t.color.image,&requirements);
        VkMemoryDedicatedAllocateInfo dedicated{VK_STRUCTURE_TYPE_MEMORY_DEDICATED_ALLOCATE_INFO};dedicated.image=t.color.image;
        VkExportMemoryAllocateInfo exportInfo{VK_STRUCTURE_TYPE_EXPORT_MEMORY_ALLOCATE_INFO};
        exportInfo.handleTypes=VK_EXTERNAL_MEMORY_HANDLE_TYPE_DMA_BUF_BIT_EXT;exportInfo.pNext=&dedicated;
        VkMemoryAllocateInfo alloc{VK_STRUCTURE_TYPE_MEMORY_ALLOCATE_INFO};alloc.pNext=&exportInfo;
        alloc.allocationSize=requirements.size;
        alloc.memoryTypeIndex=d.memoryType(requirements.memoryTypeBits,VK_MEMORY_PROPERTY_DEVICE_LOCAL_BIT);
        if(d.allocateMemory(alloc,t.color.memory,t.color.allocation)!=VK_SUCCESS){
            vkDestroyImage(d.device,t.color.image,nullptr);t.color.image=VK_NULL_HANDLE;return false;
        }
        if(vkBindImageMemory(d.device,t.color.image,t.color.memory,0)!=VK_SUCCESS){
            d.freeMemory(t.color.memory,t.color.allocation);
            t.color.memory=VK_NULL_HANDLE;t.color.allocation=0;
            vkDestroyImage(d.device,t.color.image,nullptr);t.color.image=VK_NULL_HANDLE;return false;
        }
        t.modifier=modifier;t.externalPlanes=1;t.external=true;t.externalOwned=true;return true;
    };
    VkDrmFormatModifierPropertiesListEXT list{VK_STRUCTURE_TYPE_DRM_FORMAT_MODIFIER_PROPERTIES_LIST_EXT};
    VkFormatProperties2 properties{VK_STRUCTURE_TYPE_FORMAT_PROPERTIES_2,&list};
    vkGetPhysicalDeviceFormatProperties2(d.physical,format,&properties);
    std::vector<VkDrmFormatModifierPropertiesEXT> modifiers(list.drmFormatModifierCount);
    list.pDrmFormatModifierProperties=modifiers.data();
    vkGetPhysicalDeviceFormatProperties2(d.physical,format,&properties);
    for(auto&m:modifiers)
        if(m.drmFormatModifierPlaneCount==1 && tryTiling(VK_IMAGE_TILING_DRM_FORMAT_MODIFIER_EXT,m.drmFormatModifier))
            return true;
    return tryTiling(VK_IMAGE_TILING_LINEAR,0);
}
struct Module {
    std::vector<uint32_t> words;
    std::vector<mine_msl_resource> resources;
    std::string entry;
};
#include "vertex_fetch.inc"
Module copyStage(const uint32_t *words,size_t wordCount,const char *entry,
                 const mine_msl_resource *resources,size_t resourceCount,uint32_t stage) {
    need(words && wordCount>=5 && words[0]==0x07230203 && entry && (resources||!resourceCount),"invalid graphics SPIR-V module");
    Module out;
    out.words.assign(words,words+wordCount);
    out.entry=entry;
    if (resourceCount) out.resources.assign(resources,resources+resourceCount);
    bool found = false;
    for (size_t i = 5; i < out.words.size();) {
        uint32_t count = out.words[i] >> 16, op = out.words[i] & 65535;
        need(count && count <= out.words.size() - i, "invalid SPIR-V instruction");
        if (op == uint32_t(spv::Op::OpEntryPoint)) {
            need(count >= 4 && out.words[i + 1] == stage, "module stage mismatch");
            const char *s = (const char *)&out.words[i + 3];
            size_t bytes = (count - 3) * 4;
            need(memchr(s, 0, bytes) && out.entry == s, "module entry mismatch");
            found = true;
        }
        i += count;
    }
    need(found, "module missing entry point");
    return out;
}
Module copyModule(const mine_msl_module *module,uint32_t stage) {
    need(module,"null MSL module");
    size_t words=0,resources=0;
    const auto *bytecode=mine_msl_module_words(module,&words);
    const auto *reflection=mine_msl_module_resources(module,&resources);
    return copyStage(bytecode,words,mine_msl_module_entry(module),reflection,resources,stage);
}
void linkVaryings(const mine_msl_module *vertex,const mine_msl_module *fragment,Module &fragmentCode) {
    size_t outputCount=0,inputCount=0;
    const auto *outputs=mine_msl_module_varyings(vertex,&outputCount);
    const auto *inputs=mine_msl_module_varyings(fragment,&inputCount);
    std::map<uint32_t,uint32_t> relocated;
    std::map<uint32_t,uint32_t> reflectedLocations;
    for (size_t i=0;i<inputCount;++i) {
        const auto &input=inputs[i];
        const mine_msl_varying *matching=nullptr;
        for (size_t j=0;j<outputCount;++j)
            if (!std::strcmp(outputs[j].semantic,input.semantic)) { matching=&outputs[j]; break; }
        need(matching && matching->type==input.type,"vertex/fragment varying name or type mismatch");
        if (matching->location==input.location) continue;
        relocated.emplace(input.spirv_id,matching->location);
        reflectedLocations.emplace(input.location,matching->location);
    }
    if (relocated.empty()) return;
    for (auto &resource:fragmentCode.resources)
        if (resource.kind==MINE_MSL_INPUT) {
            auto location=reflectedLocations.find(resource.slot);
            if (location!=reflectedLocations.end()) resource.slot=location->second;
        }
    auto &words=fragmentCode.words;
    for (size_t i=5;i<words.size();) {
        uint32_t length=words[i]>>16,op=words[i]&0xffff;
        if (op==uint32_t(spv::Op::OpDecorate) && length==4 && words[i+2]==uint32_t(spv::Decoration::Location)) {
            auto location=relocated.find(words[i+1]);
            if (location!=relocated.end()) words[i+3]=location->second;
        }
        i+=length;
    }
}
Module copyAirStage(const mine_air_render_pair *pair,uint32_t stage) {
    mine_air_render_stage reflection{};
    need(mine_air_render_pair_stage(pair,stage,&reflection)==MINE_AIR_OK,"invalid AIR render stage");
    return copyStage(reflection.words,reflection.word_count,reflection.entry,
                     reflection.resources,reflection.resource_count,stage);
}
void append(std::string &s, const void *p, size_t n) {
    if (n) s.append(static_cast<const char *>(p),n);
}
std::string keyFor(const Module &v, const Module &f, const mine_gfx_pipeline_options &o,
                   const mine_gfx_vertex_attribute *a) {
    std::string key;
    for (auto *m : {&v, &f}) {
        uint64_t n = m->words.size();
        append(key, &n, sizeof n);
        append(key, m->words.data(), m->words.size() * 4);
        n = m->entry.size();
        append(key, &n, sizeof n);
        append(key, m->entry.data(), m->entry.size());
        n = m->resources.size();
        append(key, &n, sizeof n);
        append(key, m->resources.data(), m->resources.size() * sizeof(mine_msl_resource));
    }
    append(key, &o, sizeof o);
    append(key, a, o.attribute_count * sizeof(*a));
    return key;
}
VkFormat attributeFormat(uint32_t n,uint32_t encoding) {
    if(encoding==MINE_GFX_VERTEX_UNORM8) {
        constexpr VkFormat formats[]={VK_FORMAT_UNDEFINED,VK_FORMAT_R8_UNORM,VK_FORMAT_R8G8_UNORM,
            VK_FORMAT_R8G8B8_UNORM,VK_FORMAT_R8G8B8A8_UNORM};
        if(n>=1&&n<=4)return formats[n];
        throw Error(MINE_GFX_INVALID,"invalid normalized byte vertex components");
    }
    switch (n) {
    case 1:
        return VK_FORMAT_R32_SFLOAT;
    case 2:
        return VK_FORMAT_R32G32_SFLOAT;
    case 3:
        return VK_FORMAT_R32G32B32_SFLOAT;
    case 4:
        return VK_FORMAT_R32G32B32A32_SFLOAT;
    default:
        throw Error(MINE_GFX_INVALID, "invalid vertex components");
    }
}
VkPipelineColorBlendAttachmentState colorBlend(Device &device,uint32_t colorFormat,uint32_t options) {
    constexpr VkBlendFactor factors[]={VK_BLEND_FACTOR_ZERO,VK_BLEND_FACTOR_ONE,VK_BLEND_FACTOR_SRC_COLOR,
        VK_BLEND_FACTOR_ONE_MINUS_SRC_COLOR,VK_BLEND_FACTOR_SRC_ALPHA,VK_BLEND_FACTOR_ONE_MINUS_SRC_ALPHA,
        VK_BLEND_FACTOR_DST_COLOR,VK_BLEND_FACTOR_ONE_MINUS_DST_COLOR,VK_BLEND_FACTOR_DST_ALPHA,
        VK_BLEND_FACTOR_ONE_MINUS_DST_ALPHA,VK_BLEND_FACTOR_SRC_ALPHA_SATURATE,
        VK_BLEND_FACTOR_CONSTANT_COLOR,VK_BLEND_FACTOR_ONE_MINUS_CONSTANT_COLOR,
        VK_BLEND_FACTOR_CONSTANT_ALPHA,VK_BLEND_FACTOR_ONE_MINUS_CONSTANT_ALPHA};
    constexpr VkBlendOp operations[]={VK_BLEND_OP_ADD,VK_BLEND_OP_SUBTRACT,VK_BLEND_OP_REVERSE_SUBTRACT,VK_BLEND_OP_MIN,VK_BLEND_OP_MAX};
    VkPipelineColorBlendAttachmentState blend{};
    if(options&MINE_GFX_BLEND_CONFIGURED) {
        auto mask=options&15;
        if(mask&8)blend.colorWriteMask|=VK_COLOR_COMPONENT_R_BIT;
        if(mask&4)blend.colorWriteMask|=VK_COLOR_COMPONENT_G_BIT;
        if(mask&2)blend.colorWriteMask|=VK_COLOR_COMPONENT_B_BIT;
        if(mask&1)blend.colorWriteMask|=VK_COLOR_COMPONENT_A_BIT;
        blend.blendEnable=(options&MINE_GFX_BLEND_ENABLED)!=0;
        if(blend.blendEnable) {
            uint32_t src=(options>>4)&15,dst=(options>>8)&15,srcAlpha=(options>>12)&15,dstAlpha=(options>>16)&15;
            uint32_t colorOp=(options>>20)&7,alphaOp=(options>>23)&7;
            need(src<std::size(factors)&&dst<std::size(factors)&&srcAlpha<std::size(factors)&&dstAlpha<std::size(factors)&&
                 colorOp<std::size(operations)&&alphaOp<std::size(operations),"unsupported Metal blend configuration");
            blend.srcColorBlendFactor=factors[src];blend.dstColorBlendFactor=factors[dst];
            blend.srcAlphaBlendFactor=factors[srcAlpha];blend.dstAlphaBlendFactor=factors[dstAlpha];
            blend.colorBlendOp=operations[colorOp];blend.alphaBlendOp=operations[alphaOp];
        }
    } else {
        need(options<=MINE_GFX_BLEND_ADDITIVE,"invalid legacy blend option");
        blend.colorWriteMask=15;
        if(options==MINE_GFX_BLEND_ADDITIVE) {
            blend.blendEnable=VK_TRUE;
            blend.srcColorBlendFactor=blend.dstColorBlendFactor=VK_BLEND_FACTOR_ONE;
            blend.srcAlphaBlendFactor=blend.dstAlphaBlendFactor=VK_BLEND_FACTOR_ONE;
            blend.colorBlendOp=blend.alphaBlendOp=VK_BLEND_OP_ADD;
        }
    }
    if(blend.blendEnable) {
        VkFormatProperties format{};
        vkGetPhysicalDeviceFormatProperties(device.physical,sampledColorFormat(colorFormat),&format);
        if(!(format.optimalTilingFeatures&VK_FORMAT_FEATURE_COLOR_ATTACHMENT_BLEND_BIT))
            throw Error(MINE_GFX_UNSUPPORTED,"color format does not support blending");
    }
    return blend;
}
VkPrimitiveTopology defaultTopology(const Code &code) {
    if(code.topologyClass==MINE_GFX_TOPOLOGY_POINT)return VK_PRIMITIVE_TOPOLOGY_POINT_LIST;
    if(code.topologyClass==MINE_GFX_TOPOLOGY_LINE)return VK_PRIMITIVE_TOPOLOGY_LINE_LIST;
    return code.triangleStrip ? VK_PRIMITIVE_TOPOLOGY_TRIANGLE_STRIP : VK_PRIMITIVE_TOPOLOGY_TRIANGLE_LIST;
}
uint32_t primitiveClass(VkPrimitiveTopology topology) {
    if (topology==VK_PRIMITIVE_TOPOLOGY_POINT_LIST) return MINE_GFX_TOPOLOGY_POINT;
    if (topology==VK_PRIMITIVE_TOPOLOGY_LINE_LIST || topology==VK_PRIMITIVE_TOPOLOGY_LINE_STRIP)
        return MINE_GFX_TOPOLOGY_LINE;
    return MINE_GFX_TOPOLOGY_TRIANGLE;
}
void requirePointRasterization(const Device &device,const Code &code) {
    if (!code.writesPointSize)
        throw Error(MINE_GFX_UNSUPPORTED,"point draw requires a vertex shader that writes point size");
    if (!code.rasterDiscard && code.variablePointSize && !device.coreFeatures.largePoints)
        throw Error(MINE_GFX_UNSUPPORTED,"programmable point size requires Vulkan largePoints");
}
VkPipeline createTopologyPipeline(Device &d,const Code &code,VkPrimitiveTopology topology,
                                  const ArchiveSelection &archive = {}, const StaticRasterState *state = nullptr) {
    const bool discard=code.rasterDiscard;
    const bool perDrawRaster=code.perDrawRaster && d.cmdCullMode;
    const auto depth=code.depthFormat;
    VkPipelineShaderStageCreateInfo stages[2]{};
    for (unsigned i = 0; i < (discard?1u:2u); i++) {
        stages[i].sType = VK_STRUCTURE_TYPE_PIPELINE_SHADER_STAGE_CREATE_INFO;
        stages[i].stage = i ? VK_SHADER_STAGE_FRAGMENT_BIT : VK_SHADER_STAGE_VERTEX_BIT;
        stages[i].module = code.shaders[i];
        stages[i].pName = (i ? code.fragmentEntry : code.vertexEntry).c_str();
    }
    VkPipelineVertexInputStateCreateInfo vi{
        VK_STRUCTURE_TYPE_PIPELINE_VERTEX_INPUT_STATE_CREATE_INFO};
    vi.vertexBindingDescriptionCount=code.vertexBindings.size();
    vi.pVertexBindingDescriptions=code.vertexBindings.data();
    vi.vertexAttributeDescriptionCount = code.vertexAttributes.size();
    vi.pVertexAttributeDescriptions = code.vertexAttributes.data();
    VkPipelineInputAssemblyStateCreateInfo ia{
        VK_STRUCTURE_TYPE_PIPELINE_INPUT_ASSEMBLY_STATE_CREATE_INFO};
    ia.topology = topology;
    VkPipelineViewportStateCreateInfo vp{VK_STRUCTURE_TYPE_PIPELINE_VIEWPORT_STATE_CREATE_INFO};
    vp.viewportCount = vp.scissorCount = 1;
    VkPipelineRasterizationStateCreateInfo rs{
        VK_STRUCTURE_TYPE_PIPELINE_RASTERIZATION_STATE_CREATE_INFO};
    rs.rasterizerDiscardEnable=discard;
    rs.polygonMode = VK_POLYGON_MODE_FILL;
    rs.cullMode = state ? state->cull : code.staticCullMode;
    rs.frontFace = state ? state->winding : code.staticWinding;
    rs.depthBiasEnable=!discard&&depth;
    rs.lineWidth = 1;
    VkPipelineMultisampleStateCreateInfo ms{
        VK_STRUCTURE_TYPE_PIPELINE_MULTISAMPLE_STATE_CREATE_INFO};
    ms.rasterizationSamples = code.samples;
    VkPipelineDepthStencilStateCreateInfo ds{
        VK_STRUCTURE_TYPE_PIPELINE_DEPTH_STENCIL_STATE_CREATE_INFO};
    ds.depthTestEnable = state ? state->depthTest : code.staticDepthTest;
    ds.depthWriteEnable = state ? state->depthWrite : code.staticDepthWrite;
    ds.depthCompareOp = state ? state->depthCompare : VK_COMPARE_OP_LESS;
    VkPipelineColorBlendStateCreateInfo cb{
        VK_STRUCTURE_TYPE_PIPELINE_COLOR_BLEND_STATE_CREATE_INFO};
    cb.attachmentCount = !!code.format;
    cb.pAttachments = code.format ? &code.blend : nullptr;
    std::vector<VkDynamicState> dynamic{VK_DYNAMIC_STATE_VIEWPORT,VK_DYNAMIC_STATE_SCISSOR};
    if(!discard) {
        if(depth)dynamic.push_back(VK_DYNAMIC_STATE_DEPTH_BIAS);
        if(code.blendConstant)dynamic.push_back(VK_DYNAMIC_STATE_BLEND_CONSTANTS);
        if(d.cmdDepthClamp)dynamic.push_back(VK_DYNAMIC_STATE_DEPTH_CLAMP_ENABLE_EXT);
        if(d.cmdPolygonMode)dynamic.push_back(VK_DYNAMIC_STATE_POLYGON_MODE_EXT);
    }
    if(perDrawRaster)dynamic.insert(dynamic.end(),{VK_DYNAMIC_STATE_CULL_MODE,VK_DYNAMIC_STATE_FRONT_FACE});
    if(perDrawRaster&&depth&&!discard)dynamic.insert(dynamic.end(),{VK_DYNAMIC_STATE_DEPTH_TEST_ENABLE,
        VK_DYNAMIC_STATE_DEPTH_WRITE_ENABLE,VK_DYNAMIC_STATE_DEPTH_COMPARE_OP});
    if(code.dynamicTopology)dynamic.push_back(VK_DYNAMIC_STATE_PRIMITIVE_TOPOLOGY);
    VkPipelineDynamicStateCreateInfo dyn{VK_STRUCTURE_TYPE_PIPELINE_DYNAMIC_STATE_CREATE_INFO};
    dyn.dynamicStateCount = dynamic.size();
    dyn.pDynamicStates = dynamic.data();
    VkGraphicsPipelineCreateInfo pc{VK_STRUCTURE_TYPE_GRAPHICS_PIPELINE_CREATE_INFO};
    pc.flags = archivePipelineFlags(d,archive);
    pc.stageCount = discard ? 1 : 2;
    pc.pStages = stages;
    pc.pVertexInputState = &vi;
    pc.pInputAssemblyState = &ia;
    pc.pViewportState = &vp;
    pc.pRasterizationState = &rs;
    pc.pMultisampleState = &ms;
    pc.pDepthStencilState = &ds;
    pc.pColorBlendState = &cb;
    pc.pDynamicState = &dyn;
    pc.layout = code.layout;
    pc.renderPass = code.renderPass;
    VkPipeline pipeline{};
    checkArchivePipeline(vkCreateGraphicsPipelines(d.device,archive.archive ? archive.cache() : d.driverCache,
                         1,&pc,nullptr,&pipeline),"vkCreateGraphicsPipelines");
    if (!archive.archive) d.scheduleDriverCache();
    return pipeline;
}
VkSampler constexprSampler(Device &d,const mine_air_sampler &sampler);
std::shared_ptr<Code> createCode(Device &d, const Module &v, const Module &f,
                                 const mine_gfx_pipeline_options &o,
                                 const mine_gfx_vertex_attribute *a,const ArchiveSelection &archive) {
    bool shaderDrawParameters=false;
    for (const auto *module:{&v,&f}) {
        bool half=false,denorm32=false;
        for (size_t index=5;index<module->words.size();) {
            const auto *instruction=module->words.data()+index;
            auto count=instruction[0]>>16,opcode=instruction[0]&0xffff;
            need(count && count<=module->words.size()-index,"invalid graphics SPIR-V instruction");
            if (opcode==uint32_t(spv::Op::OpCapability) && count==2) {
                half|=instruction[1]==uint32_t(spv::Capability::Float16);
                shaderDrawParameters|=instruction[1]==uint32_t(spv::Capability::DrawParameters);
            }
            denorm32|=opcode==uint32_t(spv::Op::OpExecutionMode) && count==4 &&
                      instruction[2]==uint32_t(spv::ExecutionMode::DenormPreserve) && instruction[3]==32;
            index+=count;
        }
        if (half && (!d.halfProfile.enabled || (denorm32 && !d.halfProfile.denorm32)))
            throw Error(MINE_GFX_UNSUPPORTED,denorm32 && !d.halfProfile.denorm32?
                "AIR graphics requires Float32 denormal preservation with Float16":d.halfProfile.reason);
    }
    auto storage=std::find_if(v.resources.begin(),v.resources.end(),[](const auto &r){return r.kind==MINE_MSL_VERTEX_STORAGE_BUFFER;});
    bool pullsVertices=storage!=v.resources.end();
    const auto depth=(o.reserved[2]>>MINE_GFX_DEPTH_FORMAT_SHIFT)&MINE_GFX_DEPTH_FORMAT_MASK;
    const auto topologyClass=(o.reserved[2]>>MINE_GFX_TOPOLOGY_CLASS_SHIFT)&MINE_GFX_TOPOLOGY_CLASS_MASK;
    const auto sampleCount=(o.reserved[2]>>MINE_GFX_SAMPLE_COUNT_SHIFT) ?: 1;
    const auto raster=o.reserved[2]&7;
    const bool perDrawRaster=(o.reserved[2]&MINE_GFX_DRAW_RASTER)!=0;
    const bool noColor=(o.reserved[2]&MINE_GFX_RENDER_NO_COLOR)!=0;
    const bool discard=(o.reserved[2]&MINE_GFX_RASTER_DISCARD)!=0;
    need(o.struct_size==sizeof(o) && o.attribute_count<=d.properties.limits.maxVertexInputAttributes &&
         o.depth_test<=1 && o.depth_write<=1 && (!o.reserved[0] || defaultColorPass(d,o.reserved[0])) &&
         raster<=6 && (raster&3)!=3 && (discard||!f.words.empty()) &&
         (!noColor||!o.reserved[0]) && (!depth||supportsDepthFormat(d,depth)),"invalid pipeline options");
    if(!supportsSampleCount(d,sampleCount)||(noColor&&!depth&&
        !hasSampleCount(d.properties.limits.framebufferNoAttachmentsSampleCounts,sampleCount)))
        throw Error(MINE_GFX_UNSUPPORTED,"pipeline sample count unsupported by the device");
    need(!o.attribute_count||a,"vertex layout is missing");
    std::map<unsigned, unsigned> expected;
    for (auto &r : v.resources)
        if (r.kind == MINE_MSL_INPUT)
            expected.emplace(r.slot, r.type);
    need(expected.size() == o.attribute_count, "vertex layout does not match module inputs");
    std::set<unsigned> seen;
    std::vector<VkVertexInputAttributeDescription> attrs;
    std::map<uint32_t,Code::VertexStream> streams;
    std::vector<ShaderFetchAttribute> shaderAttributes;
    uint32_t nativeBindings=0;
    bool explicitStreams=false;
    for (unsigned i = 0; i < o.attribute_count; i++) {
        uint32_t packed=a[i].reserved, encoding=packed&MINE_GFX_VERTEX_ENCODING_MASK;
        uint32_t stride=packed>>MINE_GFX_VERTEX_STRIDE_SHIFT;
        uint32_t binding=(packed>>MINE_GFX_VERTEX_BINDING_SHIFT)&MINE_GFX_VERTEX_BINDING_MASK;
        bool perInstance=(packed&MINE_GFX_VERTEX_PER_INSTANCE)!=0;
        explicitStreams|=stride!=0;
        need((!stride||!o.vertex_stride) && (stride||(!binding&&!perInstance)) &&
                 !(packed&0xc000u) && encoding<=MINE_GFX_VERTEX_UNORM8 &&
                 a[i].location < d.properties.limits.maxVertexInputAttributes && seen.insert(a[i].location).second,
             "invalid/duplicate vertex attribute");
        stride=stride?stride:o.vertex_stride;
        need(stride,"invalid zero vertex stream stride");
        need(expected.count(a[i].location) && (explicitStreams || expected.at(a[i].location)==a[i].components),
             "vertex attribute type mismatch");
        uint32_t componentBytes=encoding==MINE_GFX_VERTEX_UNORM8 ? 1 : 4;
        uint32_t size=a[i].components*componentBytes;
        need(a[i].components >= 1 && a[i].components <= 4 && a[i].offset <= stride &&
                 size<=stride-a[i].offset && !((a[i].offset|stride)%componentBytes) &&
                 a[i].offset <= d.properties.limits.maxVertexInputAttributeOffset,
             "vertex attribute offset/extent invalid");
        auto rate=perInstance?VK_VERTEX_INPUT_RATE_INSTANCE:VK_VERTEX_INPUT_RATE_VERTEX;
        auto [entry,inserted]=streams.try_emplace(binding,Code::VertexStream{binding,nativeBindings,stride,0,1,rate,false});
        auto &stream=entry->second;
        need(inserted||(stream.stride==stride&&stream.rate==rate),"inconsistent vertex stream layout");
        if (inserted) {
            stream.shaderFetch=stride>d.properties.limits.maxVertexInputBindingStride ||
                nativeBindings>=d.properties.limits.maxVertexInputBindings;
            if (!stream.shaderFetch) ++nativeBindings;
        }
        stream.extent=std::max(stream.extent,a[i].offset+size);
        stream.alignment=std::max(stream.alignment,componentBytes);
        if (stream.shaderFetch) {
            if (!explicitStreams || encoding || !d.coreFeatures.robustBufferAccess ||
                expected.at(a[i].location)!=a[i].components)
                throw Error(MINE_GFX_UNSUPPORTED,"shader vertex fetch requires explicit Float1–4 streams and robust buffer access");
            shaderAttributes.push_back({a[i].location,binding,stride/4,a[i].offset/4,a[i].components,perInstance});
        } else {
            auto format=attributeFormat(a[i].components,encoding);
            VkFormatProperties properties{};
            vkGetPhysicalDeviceFormatProperties(d.physical,format,&properties);
            if (!(properties.bufferFeatures&VK_FORMAT_FEATURE_VERTEX_BUFFER_BIT))
                throw Error(MINE_GFX_UNSUPPORTED,"physical device does not support the vertex attribute format");
            attrs.push_back({a[i].location,stream.binding,format,a[i].offset});
        }
    }
    std::vector<uint32_t> shaderFetchWords;
    if (!shaderAttributes.empty()) {
        shaderFetchWords=v.words;
        lowerVertexFetch(shaderFetchWords,shaderAttributes);
    }
    auto code = std::make_shared<Code>();
    code->device = d.device;
    code->vertexPull=pullsVertices;
    code->stride=o.vertex_stride;
    code->explicitStreams=explicitStreams;
    std::vector<VkVertexInputBindingDescription> vertexBindings;
    for(const auto &[binding,stream]:streams) {
        code->streams.push_back(stream);
        if (!stream.shaderFetch) vertexBindings.push_back({stream.binding,stream.stride,stream.rate});
    }
    code->format = noColor ? 0 : (o.reserved[0]?:70);
    code->depthFormat=depth;
    code->samples=static_cast<VkSampleCountFlagBits>(sampleCount);
    code->perDrawRaster=perDrawRaster;
    code->triangleStrip=(o.reserved[2]&MINE_GFX_TRIANGLE_STRIP)!=0;
    code->dynamicTopology=(o.reserved[2]&MINE_GFX_DYNAMIC_TOPOLOGY)!=0 && d.cmdTopology;
    code->topologyClass=topologyClass;
    code->rasterDiscard=discard;
    code->shaderDrawParameters=shaderDrawParameters;
    for (const auto &resource:v.resources) {
        if (resource.kind!=MINE_MSL_POINT_SIZE) continue;
        code->writesPointSize=true;
        code->variablePointSize=(resource.reserved&MINE_MSL_POINT_SIZE_DEFAULT)==0;
    }
    if (topologyClass==MINE_GFX_TOPOLOGY_POINT) requirePointRasterization(d,*code);
    std::array<std::vector<VkDescriptorSetLayoutBinding>, 2> bindings;
    for (unsigned set = 0; set < 2; set++) {
        const auto &m = set ? f : v;
        uint32_t uniforms=0,storageBuffers=0,textures=0,samplers=0;
        if (!set) {
            for (const auto &[index,stream]:streams) {
                if (!stream.shaderFetch) continue;
                uint32_t binding=MINE_GFX_VERTEX_FETCH_BINDING_BASE+index;
                code->slots.push_back({0,binding,stream.extent,VK_DESCRIPTOR_TYPE_STORAGE_BUFFER});
                bindings[0].push_back({binding,VK_DESCRIPTOR_TYPE_STORAGE_BUFFER,1,VK_SHADER_STAGE_VERTEX_BIT,nullptr});
                ++storageBuffers;
            }
        }
        for (auto &r : m.resources) {
            if (r.kind == MINE_MSL_BUFFER) {
                const bool wordRange=r.reserved&MINE_MSL_BUFFER_WORD_RANGE;
                const uint64_t range=wordRange ? (uint64_t(r.byte_size)+3)&~uint64_t(3) : r.byte_size;
                need(r.descriptor_set == set && r.byte_size &&
                         range <= d.properties.limits.maxUniformBufferRange,
                     "invalid constant buffer reflection");
                code->slots.push_back({set,r.slot,r.byte_size,VK_DESCRIPTOR_TYPE_UNIFORM_BUFFER,wordRange});
                bindings[set].push_back(
                    {r.slot, VK_DESCRIPTOR_TYPE_UNIFORM_BUFFER, 1,
                     set ? VK_SHADER_STAGE_FRAGMENT_BIT : VK_SHADER_STAGE_VERTEX_BIT, nullptr});
                uniforms++;
            }
            if (r.kind==MINE_MSL_VERTEX_STORAGE_BUFFER || r.kind==MINE_MSL_DEVICE_STORAGE_BUFFER) {
                const bool vertexPull=r.kind==MINE_MSL_VERTEX_STORAGE_BUFFER;
                const bool writable=!vertexPull && (r.reserved&MINE_MSL_DEVICE_WRITABLE)!=0;
                need((!vertexPull || !set) && r.descriptor_set==set && r.slot<31 && r.byte_size &&
                     r.byte_size<=d.properties.limits.maxStorageBufferRange,"invalid AIR storage buffer reflection");
                if (writable) {
                    if (!(set?d.coreFeatures.fragmentStoresAndAtomics:d.coreFeatures.vertexPipelineStoresAndAtomics))
                        throw Error(MINE_GFX_UNSUPPORTED,set?
                            "Vulkan device does not support fragment buffer stores and atomics":
                            "Vulkan device does not support vertex buffer stores and atomics");
                    code->deviceWriteStages|=set?VK_PIPELINE_STAGE_FRAGMENT_SHADER_BIT:VK_PIPELINE_STAGE_VERTEX_SHADER_BIT;
                }
                code->slots.push_back({set,r.slot,r.byte_size,VK_DESCRIPTOR_TYPE_STORAGE_BUFFER,!vertexPull,vertexPull,
                    !vertexPull && (r.reserved&MINE_MSL_DEVICE_WORD_ALIGNED)!=0,writable});
                if (!vertexPull) code->deviceStorageStages|=1u<<set;
                bindings[set].push_back({r.slot,VK_DESCRIPTOR_TYPE_STORAGE_BUFFER,1,
                    set ? VK_SHADER_STAGE_FRAGMENT_BIT : VK_SHADER_STAGE_VERTEX_BIT,nullptr});
                storageBuffers++;
            }
            const bool image=r.kind==MINE_MSL_SAMPLED_IMAGE_2D || r.kind==MINE_MSL_SAMPLED_IMAGE_2D_ARRAY ||
                             r.kind==MINE_MSL_SAMPLED_IMAGE_CUBE || r.kind==MINE_MSL_SAMPLED_IMAGE_3D;
            if (image || r.kind==MINE_MSL_SAMPLER) {
                need(r.descriptor_set==set && r.slot<(image?128u:16u),
                     "invalid graphics sampled resource");
                auto descriptor=image?VK_DESCRIPTOR_TYPE_SAMPLED_IMAGE:VK_DESCRIPTOR_TYPE_SAMPLER;
                const uint32_t base = image
                    ? (set ? MINE_MSL_FRAGMENT_TEXTURE_BASE : MINE_MSL_VERTEX_TEXTURE_BASE)
                    : (set ? MINE_MSL_FRAGMENT_SAMPLER_BASE : MINE_MSL_VERTEX_SAMPLER_BASE);
                const uint32_t binding = r.slot + base;
                code->slots.push_back({set,binding,0,descriptor});
                if(image) code->slots.back().sampledKind=r.kind;
                bindings[set].push_back({binding,descriptor,1,
                    set ? VK_SHADER_STAGE_FRAGMENT_BIT : VK_SHADER_STAGE_VERTEX_BIT,nullptr});
                if (image) textures++;
                else samplers++;
            }
            if(r.kind==MINE_MSL_CONSTEXPR_SAMPLER) {
                auto &stageSamplers = code->constexprSamplers[set];
                need(r.descriptor_set==set && r.slot<stageSamplers.size() && !stageSamplers[r.slot],
                     "invalid AIR graphics constexpr sampler slot");
                const uint32_t binding = (set ? MINE_MSL_FRAGMENT_CONSTEXPR_SAMPLER_BASE
                                              : MINE_MSL_VERTEX_CONSTEXPR_SAMPLER_BASE) + r.slot;
                mine_air_sampler descriptor{set,binding,r.member,r.type,r.byte_offset&0xff,
                    (r.byte_offset>>8)&0xff,(r.byte_offset>>16)&0xff,r.byte_size,0,0};
                auto &sampler=stageSamplers[r.slot];
                sampler=constexprSampler(d,descriptor);
                bindings[set].push_back({binding,VK_DESCRIPTOR_TYPE_SAMPLER,1,
                    set ? VK_SHADER_STAGE_FRAGMENT_BIT : VK_SHADER_STAGE_VERTEX_BIT,&sampler});
                code->constexprSamplerCount++;
                code->constexprLinear[set] |= descriptor.mag_filter != 0 || descriptor.min_filter != 0;
                samplers++;
            }
            if (set && r.kind == MINE_MSL_OUTPUT)
                need(r.slot == 0, "only color attachment0 supported");
        }
        auto &limits=d.properties.limits;
        need(uniforms<=limits.maxPerStageDescriptorUniformBuffers &&
             storageBuffers<=limits.maxPerStageDescriptorStorageBuffers &&
             textures<=limits.maxPerStageDescriptorSampledImages && samplers<=limits.maxPerStageDescriptorSamplers &&
             bindings[set].size()<=limits.maxPerStageResources,"too many graphics stage resources");
        VkDescriptorSetLayoutCreateInfo sl{VK_STRUCTURE_TYPE_DESCRIPTOR_SET_LAYOUT_CREATE_INFO};
        sl.bindingCount = bindings[set].size();
        sl.pBindings = bindings[set].data();
        vkcheck(vkCreateDescriptorSetLayout(d.device, &sl, nullptr, &code->sets[set]),
                "vkCreateDescriptorSetLayout");
        if(set&&discard)continue;
        VkShaderModuleCreateInfo sm{VK_STRUCTURE_TYPE_SHADER_MODULE_CREATE_INFO};
        const auto &words=!set&&!shaderFetchWords.empty()?shaderFetchWords:m.words;
        sm.codeSize = words.size() * 4;
        sm.pCode = words.data();
        vkcheck(vkCreateShaderModule(d.device, &sm, nullptr, &code->shaders[set]),
                "vkCreateShaderModule");
    }
    // Stage interface linkage is checked before invoking the driver.
    std::map<unsigned, unsigned> varying;
    for (auto &r : v.resources)
        if (r.kind == MINE_MSL_OUTPUT)
            varying.emplace(r.slot, r.type);
    if(!discard)for (auto &r : f.resources)
        if (r.kind == MINE_MSL_INPUT)
            need(varying.count(r.slot) && varying.at(r.slot) == r.type,
                 "vertex/fragment varying mismatch");
    VkPipelineLayoutCreateInfo pl{VK_STRUCTURE_TYPE_PIPELINE_LAYOUT_CREATE_INFO};
    pl.setLayoutCount = 2;
    pl.pSetLayouts = code->sets.data();
    constexpr uint32_t deviceOffsetBytes=MINE_MSL_DEVICE_OFFSET_WORDS*sizeof(uint32_t);
    std::array<VkPushConstantRange,2> offsets{};
    for (unsigned set=0;set<2;++set)
        if (code->deviceStorageStages&(1u<<set))
            offsets[pl.pushConstantRangeCount++]={set?VK_SHADER_STAGE_FRAGMENT_BIT:VK_SHADER_STAGE_VERTEX_BIT,
                set*deviceOffsetBytes,deviceOffsetBytes};
    pl.pPushConstantRanges=offsets.data();
    vkcheck(vkCreatePipelineLayout(d.device, &pl, nullptr, &code->layout),
            "vkCreatePipelineLayout");
    code->vertexBindings=std::move(vertexBindings);
    code->vertexAttributes=std::move(attrs);
    code->vertexEntry=v.entry;
    code->fragmentEntry=f.entry;
    code->staticCullMode=(o.reserved[2]&MINE_GFX_CULL_FRONT)?VK_CULL_MODE_FRONT_BIT:
        (o.reserved[2]&MINE_GFX_CULL_BACK)?VK_CULL_MODE_BACK_BIT:VK_CULL_MODE_NONE;
    code->staticWinding=(o.reserved[2]&MINE_GFX_FRONT_CLOCKWISE)||!(o.reserved[2]&3)?
        VK_FRONT_FACE_CLOCKWISE:VK_FRONT_FACE_COUNTER_CLOCKWISE;
    code->staticDepthTest=o.depth_test;
    code->staticDepthWrite=o.depth_write;
    if(!noColor) {
        code->blend=colorBlend(d,code->format,o.reserved[1]);
        const auto &blend=code->blend;
        auto constantFactor=[](VkBlendFactor factor){return factor>=VK_BLEND_FACTOR_CONSTANT_COLOR&&factor<=VK_BLEND_FACTOR_ONE_MINUS_CONSTANT_ALPHA;};
        code->blendConstant=blend.blendEnable&&(constantFactor(blend.srcColorBlendFactor)||constantFactor(blend.dstColorBlendFactor)||
            constantFactor(blend.srcAlphaBlendFactor)||constantFactor(blend.dstAlphaBlendFactor));
    }
    code->renderPass=depth||noColor||code->samples!=VK_SAMPLE_COUNT_1_BIT ?
        configuredPass(d,code->format,depth,{2,0,0,0,0},0,code->samples) : defaultColorPass(d,code->format);
    code->pipeline=createTopologyPipeline(d,*code,defaultTopology(*code),archive);
    return code;
}
#include "tensor_backend.inc"
#include "scale_backend.inc"
#include "temporal_scale_backend.inc"
#include "video_foreign.inc"
#include "compute_backend.inc"
int commandStateLocked(const std::shared_ptr<Command>&c){
 if(c->submissionError)return MINE_GFX_COMMAND_FAILED;
 if(c->state.load()==commandQueued)return MINE_GFX_ENCODING;
 if(!c->children.empty()){
  if(c->state.load()==MINE_GFX_ENCODING||c->state.load()==MINE_GFX_COMMAND_FAILED)return c->state.load();
  return mine_sequence::state(c->children,c->state.load(),[](const auto&child){return commandStateLocked(child);});
 }
 if(c->scale&&c->scale->failed)return MINE_GFX_COMMAND_FAILED;
 const auto image=c->imageOutput();
 return mine_tensor::commandState(bool(image),image&&image->externalSyncFailed,c->state.load(),MINE_GFX_COMMAND_FAILED);
}

} // namespace
struct mine_gfx_peer_wake {std::shared_ptr<Wake> signal;};
struct mine_gfx_device {
    std::shared_ptr<Device> object;
};
extern "C" int mine_gfx_archive_create(mine_gfx_device *device,const void *bytes,size_t size,
    mine_gfx_pipeline_archive **out,char *diag,size_t cap) {
    if (out) *out=nullptr;
    return guarded(diag,cap,[&] {
        need(device && out && (!size || bytes),"invalid pipeline archive creation arguments");
        auto handle=std::make_unique<mine_gfx_pipeline_archive>();
        auto &archive=handle->object;
        archive.owner=device->object;
        auto &d=*archive.owner;
        VkPipelineCacheCreateInfo info{VK_STRUCTURE_TYPE_PIPELINE_CACHE_CREATE_INFO};
        if (size) {
            ArchiveHeader header{};
            need(size>=sizeof(header),"truncated pipeline archive header");
            std::memcpy(&header,bytes,sizeof(header));
            need(header.magic==archiveMagic && header.entryCount<=maxArchiveEntries &&
                 header.cacheSize<=mine_pipeline_cache::maxBytes &&
                 header.driverVersion==d.properties.driverVersion,
                 "pipeline archive version or driver is incompatible");
            const size_t keyBytes=header.entryCount*sizeof(ArchiveKey);
            need(size==sizeof(header)+keyBytes+header.cacheSize,"invalid pipeline archive length");
            const auto *body=static_cast<const unsigned char *>(bytes)+sizeof(header);
            decltype(header.checksum) digest{};
            need(mine::sha256(body,keyBytes+header.cacheSize,digest.data()) && digest==header.checksum,
                 "pipeline archive checksum mismatch");
            auto data=std::span(body+keyBytes,header.cacheSize);
            need(mine_pipeline_cache::compatible(data,d.properties),"pipeline archive belongs to another GPU");
            VkPipelineCacheHeaderVersionOne cacheHeader{};
            std::memcpy(&cacheHeader,data.data(),sizeof(cacheHeader));
            need(!header.entryCount || data.size()>cacheHeader.headerSize,"pipeline archive has no driver binaries");
            for (size_t i=0; i<header.entryCount; ++i) {
                ArchiveKey key{};
                std::memcpy(key.data(),body+i*sizeof(key),sizeof(key));
                need((key[0]=='C' || key[0]=='R') && archive.entries.insert(key).second,
                     "invalid or duplicate pipeline archive identity");
            }
            info.initialDataSize=data.size();
            info.pInitialData=data.data();
        }
        vkcheck(vkCreatePipelineCache(d.device,&info,nullptr,&archive.cache),"create Vulkan binary archive cache");
        *out=handle.release();
    });
}
extern "C" int mine_gfx_archive_data(mine_gfx_pipeline_archive *handle,void *out,size_t capacity,
    size_t *size,char *diag,size_t cap) {
    if (size) *size=0;
    return guarded(diag,cap,[&] {
        need(handle && size && (out || !capacity),"invalid pipeline archive output");
        auto &archive=handle->object;
        auto &device=*archive.owner;
        std::lock_guard lock(device.mutex);
        auto cache=mine_pipeline_cache::snapshot(device.device,archive.cache,true);
        if (!mine_pipeline_cache::compatible(cache,device.properties))
            throw Error(MINE_GFX_FAILED,"could not obtain the Vulkan binary archive cache");
        VkPipelineCacheHeaderVersionOne cacheHeader{};
        std::memcpy(&cacheHeader,cache.data(),sizeof(cacheHeader));
        if (!archive.entries.empty() && cache.size()<=cacheHeader.headerSize)
            throw Error(MINE_GFX_UNSUPPORTED,"the Vulkan driver did not provide pipeline binaries for serialization");
        const size_t entryBytes=archive.entries.size()*sizeof(ArchiveKey);
        *size=sizeof(ArchiveHeader)+entryBytes+cache.size();
        if (!out || capacity<*size) return;
        auto *body=static_cast<unsigned char *>(out)+sizeof(ArchiveHeader);
        auto *cursor=body;
        for (const auto &key:archive.entries) {
            std::memcpy(cursor,key.data(),sizeof(key));
            cursor+=sizeof(key);
        }
        std::memcpy(cursor,cache.data(),cache.size());
        ArchiveHeader header{archiveMagic,device.properties.driverVersion,
                             uint32_t(archive.entries.size()),uint32_t(cache.size()),{}};
        need(mine::sha256(body,entryBytes+cache.size(),header.checksum.data()),"pipeline archive checksum failed");
        std::memcpy(out,&header,sizeof(header));
    });
}
extern "C" void mine_gfx_archive_destroy(mine_gfx_pipeline_archive *archive) { delete archive; }
struct mine_gfx_buffer {
    std::shared_ptr<Buffer> object;
};
struct mine_gfx_target {
    std::shared_ptr<Target> object;
};
struct mine_gfx_heap {
    std::shared_ptr<Heap> object;
};
struct mine_gfx_pipeline {
    std::shared_ptr<Device> owner;
    std::shared_ptr<Code> object;
};
struct mine_gfx_group {
    std::shared_ptr<Group> object;
};
struct mine_gfx_sampler {
    std::shared_ptr<Sampler> object;
};
struct mine_gfx_command {
    std::shared_ptr<Command> object;
    std::mutex graphMutex;
    std::vector<std::unique_ptr<mine_gfx_buffer>> inlineBuffers;
    mine_gfx_buffer *inlinePage=nullptr;
    uint64_t inlineCursor=0;

    explicit mine_gfx_command(std::shared_ptr<Command> initial={}) : object(std::move(initial)) {}
};
static std::shared_ptr<Device> commandDevice(mine_gfx_command &handle) {
    std::lock_guard lock(handle.graphMutex);
    return handle.object->owner;
}
struct ComputeRecording {
    Command *pass;
    std::unique_lock<std::mutex> lock;

    explicit ComputeRecording(mine_gfx_command &handle) {
        std::lock_guard graph(handle.graphMutex);
        const auto &root=*handle.object;
        // A live handle keeps all its existing leaves when the graph grows.
        pass=root.children.empty()?handle.object.get():root.children.back().get();
        need(bool(pass->compute),"operation requires a compute or blit command");
        lock=std::unique_lock(pass->compute->recordingMutex);
        need(root.state.load()==MINE_GFX_ENCODING&&pass->state.load()==MINE_GFX_ENCODING&&
             !pass->compute->recordingClosed,"operation requires an uncommitted compute or blit command");
    }
};
// Both Device::mutex and the destination handle's graphMutex are held.
static void appendLeafLocked(mine_gfx_command &handle,const std::shared_ptr<Command> &child) {
    auto root=handle.object;
    auto device=root->owner;
    need(child!=root&&child->owner==device&&child->children.empty()&&
         root->state.load()==MINE_GFX_ENCODING&&child->state.load()==MINE_GFX_ENCODING,
         "compound requires distinct uncommitted same-device leaves");
    if (root->children.empty()) {
        auto compound=std::make_shared<Command>();
        compound->owner=device;
        compound->children={root,child};
        compound->sequenceHasEvent=root->hasEvent()||child->hasEvent();
        compound->sequenceHasPassFence=root->hasPassFence()||child->hasPassFence();
        handle.object=std::move(compound);
        ++device->stats.command_creates;
    } else {
        need(root->children.size()<1024,"compound leaf command bound exceeded");
        need(std::find(root->children.begin(),root->children.end(),child)==root->children.end(),
             "duplicate compound leaf");
        root->children.push_back(child);
        root->sequenceHasEvent|=child->hasEvent();
        root->sequenceHasPassFence|=child->hasPassFence();
    }
}
struct mine_gfx_event {
    std::shared_ptr<Event> object;
};
struct mine_gfx_pass_fence {
    std::shared_ptr<PassFence> object;
};
struct mine_gfx_event_handle {
    std::shared_ptr<Event> local;
    std::shared_ptr<shared_event::Payload> imported;
};
struct mine_gfx_host_memory {
    std::shared_ptr<HostMemory> object;
    // A separately retained import lets commands keep the host allocation
    // alive after the public handle has been destroyed.
    std::shared_ptr<Buffer> readbackBuffer;
};
struct mine_gfx_compute_pipeline {std::shared_ptr<Device> owner;std::shared_ptr<ComputeCode> code;};
struct mine_gfx_video_device {
    std::shared_ptr<Device> owner;
    mine_gfx_video_context context{};
};
namespace {
#include "video_setup.inc"
}
namespace {
using DeviceUUID = std::array<uint8_t, VK_UUID_SIZE>;
static_assert(sizeof(mine_gfx_adapter) == 32);
struct GraphicsAdapter {
    VkPhysicalDevice physical;
    VkPhysicalDeviceProperties properties;
    uint32_t family;
    VkQueueFlags queueFlags;
    DeviceUUID uuid;
};
std::vector<GraphicsAdapter> graphicsAdapters(VkInstance instance, uint32_t apiVersion) {
    std::vector<VkPhysicalDevice> devices;
    VkResult result;
    uint32_t count;
    do {
        vkcheck(vkEnumeratePhysicalDevices(instance, &count, nullptr), "count physical devices");
        devices.resize(count);
        if (!count) return {};
        result = vkEnumeratePhysicalDevices(instance, &count, devices.data());
    } while (result == VK_INCOMPLETE);
    vkcheck(result, "enumerate physical devices");
    devices.resize(count);

    std::vector<GraphicsAdapter> adapters;
    std::set<DeviceUUID> seen;
    for (auto physical : devices) {
        VkPhysicalDeviceIDProperties id{VK_STRUCTURE_TYPE_PHYSICAL_DEVICE_ID_PROPERTIES};
        VkPhysicalDeviceProperties2 props{VK_STRUCTURE_TYPE_PHYSICAL_DEVICE_PROPERTIES_2, &id};
        vkGetPhysicalDeviceProperties2(physical, &props);
        if (props.properties.apiVersion < apiVersion ||
            props.properties.deviceType == VK_PHYSICAL_DEVICE_TYPE_CPU) continue;
        DeviceUUID uuid;
        std::copy_n(id.deviceUUID, uuid.size(), uuid.begin());
        if (seen.count(uuid)) continue;
        uint32_t families = 0;
        vkGetPhysicalDeviceQueueFamilyProperties(physical, &families, nullptr);
        std::vector<VkQueueFamilyProperties> queues(families);
        vkGetPhysicalDeviceQueueFamilyProperties(physical, &families, queues.data());
        for (uint32_t i = 0; i < families; ++i) {
            if (queues[i].queueCount && (queues[i].queueFlags & VK_QUEUE_GRAPHICS_BIT)) {
                adapters.push_back({physical,props.properties,i,queues[i].queueFlags,uuid});
                seen.insert(uuid);
                break;
            }
        }
    }
    return adapters;
}
struct DiscoveryInstance {
    VkInstance instance{};
    std::mutex mutex;
    DiscoveryInstance() {
        VkApplicationInfo app{VK_STRUCTURE_TYPE_APPLICATION_INFO};
        app.pApplicationName = "Mine Metal device discovery";
        app.apiVersion = VK_API_VERSION_1_1;
        VkInstanceCreateInfo info{VK_STRUCTURE_TYPE_INSTANCE_CREATE_INFO};
        info.pApplicationInfo = &app;
        vkcheck(mine::createVulkanInstance(info, &instance), "create GPU discovery instance");
    }
    ~DiscoveryInstance() { vkDestroyInstance(instance, nullptr); }
};
DiscoveryInstance &discoveryInstance() {
    static DiscoveryInstance discovery;
    return discovery;
}
std::map<DeviceUUID, uint64_t> registryIdentifiers(const std::vector<GraphicsAdapter> &cards) {
    std::map<DeviceUUID, uint64_t> identifiers;
    for (const auto &card : cards) identifiers.emplace(card.uuid, 0);
    std::set<uint64_t> used;
    for (auto &[uuid, id] : identifiers) {
        id = UINT64_C(14695981039346656037);
        for (auto b : uuid) id = (id ^ b) * UINT64_C(1099511628211);
        while (!id || !used.insert(id).second) ++id;
    }
    return identifiers;
}
}
// Keep Vulkan's enumeration order for the default. Build public 64-bit identifiers
// in UUID order so loader ordering and vendor preferences never distinguish cards.
extern "C" int mine_gfx_device_list(uint32_t vendor, mine_gfx_adapter *out, size_t capacity,
                                     size_t *count, char *diag, size_t cap) {
    if (count) *count = 0;
    return guarded(diag, cap, [&] {
        need(count && (out || !capacity), "invalid graphics device list output");
        auto &discovery = discoveryInstance();
        std::lock_guard guard(discovery.mutex);
        auto cards = graphicsAdapters(discovery.instance, VK_API_VERSION_1_1);
        const auto identifiers = registryIdentifiers(cards);
        for (const auto &card : cards) {
            if (vendor && card.properties.vendorID != vendor) continue;
            if (*count < capacity) {
                auto &entry = out[*count];
                std::copy(card.uuid.begin(), card.uuid.end(), entry.uuid);
                entry.registry_id = identifiers.at(card.uuid);
                entry.vendor = card.properties.vendorID;
                entry.low_power = card.properties.deviceType == VK_PHYSICAL_DEVICE_TYPE_INTEGRATED_GPU;
            }
            ++*count;
        }
    });
}
extern "C" int mine_gfx_pci_device(uint32_t domain, uint32_t bus, uint32_t slot, uint32_t function,
                                    mine_gfx_pci_info *out) {
    if (!out) return 0;
    *out = {};
    bool found = false;
    const int status = guarded(nullptr, 0, [&] {
        auto &discovery = discoveryInstance();
        std::lock_guard guard(discovery.mutex);
        const auto cards = graphicsAdapters(discovery.instance, VK_API_VERSION_1_1);
        for (const auto &card : cards) {
            uint32_t count = 0;
            vkcheck(vkEnumerateDeviceExtensionProperties(card.physical, nullptr, &count, nullptr), "count GPU extensions");
            std::vector<VkExtensionProperties> extensions(count);
            vkcheck(vkEnumerateDeviceExtensionProperties(card.physical, nullptr, &count, extensions.data()), "list GPU extensions");
            if (std::none_of(extensions.begin(), extensions.end(), [](const auto &ext) {
                return !std::strcmp(ext.extensionName, VK_EXT_PCI_BUS_INFO_EXTENSION_NAME);
            })) continue;
            VkPhysicalDevicePCIBusInfoPropertiesEXT address{VK_STRUCTURE_TYPE_PHYSICAL_DEVICE_PCI_BUS_INFO_PROPERTIES_EXT};
            VkPhysicalDeviceProperties2 props{VK_STRUCTURE_TYPE_PHYSICAL_DEVICE_PROPERTIES_2, &address};
            vkGetPhysicalDeviceProperties2(card.physical, &props);
            if (address.pciDomain != domain || address.pciBus != bus || address.pciDevice != slot ||
                address.pciFunction != function) continue;
            out->registry_id = registryIdentifiers(cards).at(card.uuid);
            std::snprintf(out->model, sizeof(out->model), "%s", card.properties.deviceName);
            if (card.properties.deviceType == VK_PHYSICAL_DEVICE_TYPE_DISCRETE_GPU) {
                VkPhysicalDeviceMemoryProperties memory;
                vkGetPhysicalDeviceMemoryProperties(card.physical, &memory);
                for (uint32_t i = 0; i < memory.memoryHeapCount; ++i)
                    if (memory.memoryHeaps[i].flags & VK_MEMORY_HEAP_DEVICE_LOCAL_BIT)
                        out->dedicated_bytes += memory.memoryHeaps[i].size;
            }
            found = true;
            break;
        }
    });
    return !status && found;
}
static int createGraphicsDevice(uint32_t vendor, const uint8_t *uuid, uint32_t flags,
                                mine_gfx_device **out, char *diag, size_t cap) {
    if (out)
        *out = nullptr;
    return guarded(diag, cap, [&]() {
        need(out && !(flags & ~(MINE_GFX_VALIDATION|MINE_GFX_EXTERNAL|MINE_GFX_EXTERNAL_OPTIONAL|MINE_GFX_VIDEO_DECODE)), "invalid device args");
        bool video=flags&MINE_GFX_VIDEO_DECODE;
        auto d = std::make_shared<Device>();
        VkApplicationInfo app{VK_STRUCTURE_TYPE_APPLICATION_INFO};
        app.pApplicationName = "Mine own graphics backend";
        app.apiVersion = video?VK_API_VERSION_1_3:VK_API_VERSION_1_1;
        VkDebugUtilsMessengerCreateInfoEXT debugInfo{
            VK_STRUCTURE_TYPE_DEBUG_UTILS_MESSENGER_CREATE_INFO_EXT};
        debugInfo.messageSeverity = VK_DEBUG_UTILS_MESSAGE_SEVERITY_ERROR_BIT_EXT;
        debugInfo.messageType = VK_DEBUG_UTILS_MESSAGE_TYPE_GENERAL_BIT_EXT |
                                VK_DEBUG_UTILS_MESSAGE_TYPE_VALIDATION_BIT_EXT |
                                VK_DEBUG_UTILS_MESSAGE_TYPE_PERFORMANCE_BIT_EXT;
        debugInfo.pfnUserCallback = debug;
        debugInfo.pUserData = &d->errors;
        VkValidationFeatureEnableEXT sync =
            VK_VALIDATION_FEATURE_ENABLE_SYNCHRONIZATION_VALIDATION_EXT;
        VkValidationFeaturesEXT features{VK_STRUCTURE_TYPE_VALIDATION_FEATURES_EXT};
        features.enabledValidationFeatureCount = 1;
        features.pEnabledValidationFeatures = &sync;
        features.pNext = &debugInfo;
        const char *layer = "VK_LAYER_KHRONOS_validation",
                   *extension = VK_EXT_DEBUG_UTILS_EXTENSION_NAME;
        VkInstanceCreateInfo ci{VK_STRUCTURE_TYPE_INSTANCE_CREATE_INFO};
        ci.pApplicationInfo = &app;
        if (flags & MINE_GFX_VALIDATION) {
            ci.pNext = &features;
            ci.enabledLayerCount = 1;
            ci.ppEnabledLayerNames = &layer;
            ci.enabledExtensionCount = 1;
            ci.ppEnabledExtensionNames = &extension;
            if(video)d->video.instanceExtensions.push_back(extension);
        }
        vkcheck(mine::createVulkanInstance(ci, &d->instance), "vkCreateInstance");
        if (flags & MINE_GFX_VALIDATION) {
            auto fn = (PFN_vkCreateDebugUtilsMessengerEXT)vkGetInstanceProcAddr(
                d->instance, "vkCreateDebugUtilsMessengerEXT");
            need(fn, "debug messenger unavailable");
            vkcheck(fn(d->instance, &debugInfo, nullptr, &d->messenger),
                    "vkCreateDebugUtilsMessengerEXT");
        }
        for (const auto &card : graphicsAdapters(d->instance, app.apiVersion)) {
            if ((vendor && card.properties.vendorID != vendor) ||
                (uuid && std::memcmp(card.uuid.data(), uuid, card.uuid.size()) != 0)) continue;
            d->physical = card.physical;
            d->properties = card.properties;
            d->family = card.family;
            d->queueCompute=card.queueFlags&VK_QUEUE_COMPUTE_BIT;
            break;
        }
        if (!d->physical)
            throw Error(MINE_GFX_UNSUPPORTED, "required hardware graphics device unavailable");
        vkGetPhysicalDeviceMemoryProperties(d->physical, &d->memory);
        float priority = 1;
        std::array<VkDeviceQueueCreateInfo,2> queues{{{VK_STRUCTURE_TYPE_DEVICE_QUEUE_CREATE_INFO},
                                                      {VK_STRUCTURE_TYPE_DEVICE_QUEUE_CREATE_INFO}}};
        queues[0].queueFamilyIndex = d->family;
        queues[0].queueCount = 1;
        const float priorities[] = {priority,0.0f};
        if (d->properties.deviceType == VK_PHYSICAL_DEVICE_TYPE_DISCRETE_GPU &&
            (flags & (MINE_GFX_EXTERNAL | MINE_GFX_EXTERNAL_OPTIONAL))) {
            uint32_t count=0;
            vkGetPhysicalDeviceQueueFamilyProperties(d->physical,&count,nullptr);
            std::vector<VkQueueFamilyProperties> families(count);
            vkGetPhysicalDeviceQueueFamilyProperties(d->physical,&count,families.data());
            if (d->family<count && families[d->family].queueCount>1) queues[0].queueCount=2;
        }
        queues[0].pQueuePriorities = priorities;
        VkDeviceCreateInfo dc{VK_STRUCTURE_TYPE_DEVICE_CREATE_INFO};
        dc.queueCreateInfoCount = 1;
        dc.pQueueCreateInfos = queues.data();
        VkPhysicalDeviceFeatures supported{};
        vkGetPhysicalDeviceFeatures(d->physical,&supported);
        d->coreFeatures.robustBufferAccess=supported.robustBufferAccess;
        d->coreFeatures.drawIndirectFirstInstance=supported.drawIndirectFirstInstance;
        d->coreFeatures.samplerAnisotropy=supported.samplerAnisotropy;
        d->coreFeatures.depthClamp=supported.depthClamp;
        d->coreFeatures.depthBiasClamp=supported.depthBiasClamp;
        d->coreFeatures.fillModeNonSolid=supported.fillModeNonSolid;
        d->coreFeatures.largePoints=supported.largePoints;
        d->coreFeatures.vertexPipelineStoresAndAtomics=supported.vertexPipelineStoresAndAtomics;
        d->coreFeatures.fragmentStoresAndAtomics=supported.fragmentStoresAndAtomics;
        d->coreFeatures.shaderStorageImageWriteWithoutFormat=supported.shaderStorageImageWriteWithoutFormat;
        dc.pEnabledFeatures=&d->coreFeatures;
        const char*externalExtensions[]={VK_KHR_EXTERNAL_MEMORY_FD_EXTENSION_NAME,VK_EXT_EXTERNAL_MEMORY_DMA_BUF_EXTENSION_NAME,VK_EXT_IMAGE_DRM_FORMAT_MODIFIER_EXTENSION_NAME,VK_KHR_EXTERNAL_SEMAPHORE_FD_EXTENSION_NAME,VK_KHR_IMAGE_FORMAT_LIST_EXTENSION_NAME};
        std::vector<const char*>enabledExtensions;
        uint32_t extensionCount=0;
        vkcheck(vkEnumerateDeviceExtensionProperties(d->physical,nullptr,&extensionCount,nullptr),"enumerate graphics device extensions");
        std::vector<VkExtensionProperties> availableExtensions(extensionCount);
        vkcheck(vkEnumerateDeviceExtensionProperties(d->physical,nullptr,&extensionCount,availableExtensions.data()),"read graphics device extensions");
        auto hasExtension=[&](const char *name){return std::any_of(availableExtensions.begin(),availableExtensions.end(),[&](const auto &e){return !strcmp(e.extensionName,name);});};
        const char *timestampQueryName = nullptr;
        const char *timestampDomainsName = nullptr;
#ifdef VK_KHR_calibrated_timestamps
        if (hasExtension(VK_KHR_CALIBRATED_TIMESTAMPS_EXTENSION_NAME)) {
            enabledExtensions.push_back(VK_KHR_CALIBRATED_TIMESTAMPS_EXTENSION_NAME);
            timestampQueryName = "vkGetCalibratedTimestampsKHR";
            timestampDomainsName = "vkGetPhysicalDeviceCalibrateableTimeDomainsKHR";
        }
#endif
        if (!timestampQueryName && hasExtension(VK_EXT_CALIBRATED_TIMESTAMPS_EXTENSION_NAME)) {
            enabledExtensions.push_back(VK_EXT_CALIBRATED_TIMESTAMPS_EXTENSION_NAME);
            timestampQueryName = "vkGetCalibratedTimestampsEXT";
            timestampDomainsName = "vkGetPhysicalDeviceCalibrateableTimeDomainsEXT";
        }
        d->formatFeatureFlags2=app.apiVersion>=VK_API_VERSION_1_3;
        if(!d->formatFeatureFlags2&&hasExtension(VK_KHR_FORMAT_FEATURE_FLAGS_2_EXTENSION_NAME)) {
            enabledExtensions.push_back(VK_KHR_FORMAT_FEATURE_FLAGS_2_EXTENSION_NAME);
            d->formatFeatureFlags2=true;
        }
        if(hasExtension(VK_EXT_EXTERNAL_MEMORY_HOST_EXTENSION_NAME)) {
            VkPhysicalDeviceExternalMemoryHostPropertiesEXT host{VK_STRUCTURE_TYPE_PHYSICAL_DEVICE_EXTERNAL_MEMORY_HOST_PROPERTIES_EXT};
            VkPhysicalDeviceProperties2 properties{VK_STRUCTURE_TYPE_PHYSICAL_DEVICE_PROPERTIES_2,&host};
            vkGetPhysicalDeviceProperties2(d->physical,&properties);
            d->hostImportAlignment=host.minImportedHostPointerAlignment;
            enabledExtensions.push_back(VK_EXT_EXTERNAL_MEMORY_HOST_EXTENSION_NAME);
        }
        if(hasExtension(VK_EXT_PHYSICAL_DEVICE_DRM_EXTENSION_NAME)){
            VkPhysicalDeviceProperties2 properties{VK_STRUCTURE_TYPE_PHYSICAL_DEVICE_PROPERTIES_2};properties.pNext=&d->drm;
            vkGetPhysicalDeviceProperties2(d->physical,&properties);
        }
        if(flags&(MINE_GFX_EXTERNAL|MINE_GFX_EXTERNAL_OPTIONAL)){
            d->externalOptional=(flags&MINE_GFX_EXTERNAL_OPTIONAL)&&!(flags&MINE_GFX_EXTERNAL);
            bool capable=d->drm.hasRender&&std::all_of(std::begin(externalExtensions),std::end(externalExtensions),hasExtension);
            VkPhysicalDeviceExternalSemaphoreInfo si{VK_STRUCTURE_TYPE_PHYSICAL_DEVICE_EXTERNAL_SEMAPHORE_INFO};si.handleType=VK_EXTERNAL_SEMAPHORE_HANDLE_TYPE_SYNC_FD_BIT;VkExternalSemaphoreProperties sp{VK_STRUCTURE_TYPE_EXTERNAL_SEMAPHORE_PROPERTIES};vkGetPhysicalDeviceExternalSemaphoreProperties(d->physical,&si,&sp);
            capable=capable&&(sp.externalSemaphoreFeatures&(VK_EXTERNAL_SEMAPHORE_FEATURE_IMPORTABLE_BIT|VK_EXTERNAL_SEMAPHORE_FEATURE_EXPORTABLE_BIT))==(VK_EXTERNAL_SEMAPHORE_FEATURE_IMPORTABLE_BIT|VK_EXTERNAL_SEMAPHORE_FEATURE_EXPORTABLE_BIT);
            if(!capable&&!d->externalOptional)throw Error(MINE_GFX_UNSUPPORTED,"external DRM image, physical identity or sync_fd import/export unavailable");
            if(capable){
                enabledExtensions.insert(enabledExtensions.end(),std::begin(externalExtensions),std::end(externalExtensions));
                enabledExtensions.push_back(VK_EXT_PHYSICAL_DEVICE_DRM_EXTENSION_NAME);d->external=true;
            }
        }
        if(hasExtension(VK_EXT_QUEUE_FAMILY_FOREIGN_EXTENSION_NAME)) {
            d->foreignQueues=true;
            enabledExtensions.push_back(VK_EXT_QUEUE_FAMILY_FOREIGN_EXTENSION_NAME);
        }
        const char *videoImportExtensions[]={VK_KHR_EXTERNAL_MEMORY_FD_EXTENSION_NAME,VK_EXT_EXTERNAL_MEMORY_DMA_BUF_EXTENSION_NAME,
            VK_EXT_IMAGE_DRM_FORMAT_MODIFIER_EXTENSION_NAME,VK_KHR_IMAGE_FORMAT_LIST_EXTENSION_NAME,
            VK_EXT_QUEUE_FAMILY_FOREIGN_EXTENSION_NAME,VK_EXT_PHYSICAL_DEVICE_DRM_EXTENSION_NAME};
        if(std::all_of(std::begin(videoImportExtensions),std::end(videoImportExtensions),hasExtension)) {
            VkPhysicalDeviceProperties2 properties{VK_STRUCTURE_TYPE_PHYSICAL_DEVICE_PROPERTIES_2};
            properties.pNext=&d->drm;
            vkGetPhysicalDeviceProperties2(d->physical,&properties);
            if(d->drm.hasRender) {
                d->videoDmaBuf=true;
                for(auto name:videoImportExtensions)
                    if(std::none_of(enabledExtensions.begin(),enabledExtensions.end(),[&](auto value){return !strcmp(value,name);}))
                        enabledExtensions.push_back(name);
            }
        }
        d->halfProfile=mine_half::query(d->physical);
        if(d->halfProfile.enabled){enabledExtensions.push_back(VK_KHR_SHADER_FLOAT16_INT8_EXTENSION_NAME);enabledExtensions.push_back(VK_KHR_SHADER_FLOAT_CONTROLS_EXTENSION_NAME);dc.pNext=&d->halfProfile.features;}
        VkPhysicalDevice8BitStorageFeatures byteFeatures{VK_STRUCTURE_TYPE_PHYSICAL_DEVICE_8BIT_STORAGE_FEATURES};
        if (!video && hasExtension(VK_KHR_8BIT_STORAGE_EXTENSION_NAME) &&
            mine_storage8::attach(d->physical, byteFeatures, dc)) {
            d->storage8 = true;
            enabledExtensions.push_back(VK_KHR_8BIT_STORAGE_EXTENSION_NAME);
        }
        // Integrated and discrete video devices both need to publish the decode
        // image itself. This is not a vendor policy: enable the fd extensions
        // wherever the physical device actually implements them.
        if(video && hasExtension(VK_KHR_EXTERNAL_MEMORY_FD_EXTENSION_NAME) && hasExtension(VK_KHR_EXTERNAL_SEMAPHORE_FD_EXTENSION_NAME)) {
            for(auto name:{VK_KHR_EXTERNAL_MEMORY_FD_EXTENSION_NAME,VK_KHR_EXTERNAL_SEMAPHORE_FD_EXTENSION_NAME})
                if(std::none_of(enabledExtensions.begin(),enabledExtensions.end(),[&](auto value){return !strcmp(value,name);}))enabledExtensions.push_back(name);
        }
        if(video) {
            videoSetup(*d,enabledExtensions);
            dc.pNext=&d->video.features11;
            if(d->video.family!=d->family) {
                queues[1].queueFamilyIndex=d->video.family;
                queues[1].queueCount=1;
                queues[1].pQueuePriorities=&priority;
                dc.queueCreateInfoCount=2;
            }
            d->video.deviceExtensions=enabledExtensions;
        }
        VkPhysicalDeviceTimelineSemaphoreFeatures timeline{VK_STRUCTURE_TYPE_PHYSICAL_DEVICE_TIMELINE_SEMAPHORE_FEATURES};
        const char *semaphoreFdExtension = VK_KHR_EXTERNAL_SEMAPHORE_FD_EXTENSION_NAME;
        const bool supportsSemaphoreFd = hasExtension(semaphoreFdExtension);
        auto semaphoreFdSupported = [&](VkExternalSemaphoreHandleTypeFlagBits type, const void *next) {
            VkPhysicalDeviceExternalSemaphoreInfo query{VK_STRUCTURE_TYPE_PHYSICAL_DEVICE_EXTERNAL_SEMAPHORE_INFO, next};
            query.handleType = type;
            VkExternalSemaphoreProperties support{VK_STRUCTURE_TYPE_EXTERNAL_SEMAPHORE_PROPERTIES};
            vkGetPhysicalDeviceExternalSemaphoreProperties(d->physical, &query, &support);
            constexpr auto required = VK_EXTERNAL_SEMAPHORE_FEATURE_EXPORTABLE_BIT |
                                      VK_EXTERNAL_SEMAPHORE_FEATURE_IMPORTABLE_BIT;
            return (support.externalSemaphoreFeatures & required) == required;
        };
        if (supportsSemaphoreFd)
            d->sharedSyncFile = semaphoreFdSupported(shared_event::syncFile, nullptr);
        if (!video && hasExtension(VK_KHR_TIMELINE_SEMAPHORE_EXTENSION_NAME)) {
            VkPhysicalDeviceFeatures2 features{VK_STRUCTURE_TYPE_PHYSICAL_DEVICE_FEATURES_2,&timeline};
            vkGetPhysicalDeviceFeatures2(d->physical,&features);
            if (timeline.timelineSemaphore) {
                timeline.pNext=const_cast<void *>(dc.pNext);
                dc.pNext=&timeline;
                enabledExtensions.push_back(VK_KHR_TIMELINE_SEMAPHORE_EXTENSION_NAME);
            }
        }
        if (video || timeline.timelineSemaphore) {
            VkPhysicalDeviceTimelineSemaphoreProperties limits{VK_STRUCTURE_TYPE_PHYSICAL_DEVICE_TIMELINE_SEMAPHORE_PROPERTIES};
            VkPhysicalDeviceProperties2 properties{VK_STRUCTURE_TYPE_PHYSICAL_DEVICE_PROPERTIES_2,&limits};
            VkPhysicalDeviceIDProperties identity{VK_STRUCTURE_TYPE_PHYSICAL_DEVICE_ID_PROPERTIES};
            limits.pNext = &identity;
            vkGetPhysicalDeviceProperties2(d->physical,&properties);
            d->timelineDistance=limits.maxTimelineSemaphoreValueDifference;
            // External events use Metal values directly across the imported timeline.
            if (d->timelineDistance == UINT64_MAX && supportsSemaphoreFd) {
                VkSemaphoreTypeCreateInfo type{VK_STRUCTURE_TYPE_SEMAPHORE_TYPE_CREATE_INFO};
                type.semaphoreType = VK_SEMAPHORE_TYPE_TIMELINE;
                if (semaphoreFdSupported(shared_event::opaqueFd, &type)) {
                    d->sharedTimeline = true;
                    std::copy_n(identity.deviceUUID, VK_UUID_SIZE, d->eventDeviceId.begin());
                    std::copy_n(identity.driverUUID, VK_UUID_SIZE, d->eventDriverId.begin());
                }
            }
        }
        if ((d->sharedTimeline || d->sharedSyncFile) &&
            std::none_of(enabledExtensions.begin(), enabledExtensions.end(),
                         [=](auto name) { return !strcmp(name, semaphoreFdExtension); }))
            enabledExtensions.push_back(semaphoreFdExtension);
        VkPhysicalDeviceExtendedDynamicStateFeaturesEXT dynamic{VK_STRUCTURE_TYPE_PHYSICAL_DEVICE_EXTENDED_DYNAMIC_STATE_FEATURES_EXT};
        if(hasExtension(VK_EXT_EXTENDED_DYNAMIC_STATE_EXTENSION_NAME)) {
            VkPhysicalDeviceFeatures2 features{VK_STRUCTURE_TYPE_PHYSICAL_DEVICE_FEATURES_2,&dynamic};
            vkGetPhysicalDeviceFeatures2(d->physical,&features);
            if(dynamic.extendedDynamicState) {
                dynamic.pNext=const_cast<void *>(dc.pNext);
                dc.pNext=&dynamic;
                enabledExtensions.push_back(VK_EXT_EXTENDED_DYNAMIC_STATE_EXTENSION_NAME);
                if(video)d->video.deviceExtensions=enabledExtensions;
            }
        }
        VkPhysicalDeviceExtendedDynamicState3FeaturesEXT raster{VK_STRUCTURE_TYPE_PHYSICAL_DEVICE_EXTENDED_DYNAMIC_STATE_3_FEATURES_EXT};
        if(hasExtension(VK_EXT_EXTENDED_DYNAMIC_STATE_3_EXTENSION_NAME)) {
            VkPhysicalDeviceExtendedDynamicState3FeaturesEXT available{VK_STRUCTURE_TYPE_PHYSICAL_DEVICE_EXTENDED_DYNAMIC_STATE_3_FEATURES_EXT};
            VkPhysicalDeviceFeatures2 features{VK_STRUCTURE_TYPE_PHYSICAL_DEVICE_FEATURES_2,&available};
            vkGetPhysicalDeviceFeatures2(d->physical,&features);
            VkPhysicalDeviceExtendedDynamicState3PropertiesEXT topology{VK_STRUCTURE_TYPE_PHYSICAL_DEVICE_EXTENDED_DYNAMIC_STATE_3_PROPERTIES_EXT};
            VkPhysicalDeviceProperties2 properties{VK_STRUCTURE_TYPE_PHYSICAL_DEVICE_PROPERTIES_2,&topology};
            vkGetPhysicalDeviceProperties2(d->physical,&properties);
            d->unrestrictedTopology=topology.dynamicPrimitiveTopologyUnrestricted;
            raster.extendedDynamicState3DepthClampEnable=available.extendedDynamicState3DepthClampEnable;
            raster.extendedDynamicState3PolygonMode=available.extendedDynamicState3PolygonMode;
            if(d->unrestrictedTopology||raster.extendedDynamicState3DepthClampEnable||raster.extendedDynamicState3PolygonMode) {
                raster.pNext=const_cast<void *>(dc.pNext);
                dc.pNext=&raster;
                enabledExtensions.push_back(VK_EXT_EXTENDED_DYNAMIC_STATE_3_EXTENSION_NAME);
                if(video)d->video.deviceExtensions=enabledExtensions;
            }
        }
        VkPhysicalDeviceMultiDrawFeaturesEXT multiDraw{VK_STRUCTURE_TYPE_PHYSICAL_DEVICE_MULTI_DRAW_FEATURES_EXT};
        if (hasExtension(VK_EXT_MULTI_DRAW_EXTENSION_NAME)) {
            VkPhysicalDeviceFeatures2 features{VK_STRUCTURE_TYPE_PHYSICAL_DEVICE_FEATURES_2,&multiDraw};
            vkGetPhysicalDeviceFeatures2(d->physical,&features);
            if (multiDraw.multiDraw) {
                VkPhysicalDeviceMultiDrawPropertiesEXT limits{VK_STRUCTURE_TYPE_PHYSICAL_DEVICE_MULTI_DRAW_PROPERTIES_EXT};
                VkPhysicalDeviceProperties2 properties{VK_STRUCTURE_TYPE_PHYSICAL_DEVICE_PROPERTIES_2,&limits};
                vkGetPhysicalDeviceProperties2(d->physical,&properties);
                d->maxMultiDrawCount=std::min(limits.maxMultiDrawCount,MultiDrawBatchSize);
                multiDraw.pNext=const_cast<void *>(dc.pNext);
                dc.pNext=&multiDraw;
                enabledExtensions.push_back(VK_EXT_MULTI_DRAW_EXTENSION_NAME);
                if (video) d->video.deviceExtensions=enabledExtensions;
            }
        }
        VkPhysicalDevicePipelineCreationCacheControlFeatures cacheControl{
            VK_STRUCTURE_TYPE_PHYSICAL_DEVICE_PIPELINE_CREATION_CACHE_CONTROL_FEATURES};
        if (video || hasExtension(VK_EXT_PIPELINE_CREATION_CACHE_CONTROL_EXTENSION_NAME)) {
            VkPhysicalDeviceFeatures2 features{VK_STRUCTURE_TYPE_PHYSICAL_DEVICE_FEATURES_2,&cacheControl};
            vkGetPhysicalDeviceFeatures2(d->physical,&features);
            if (cacheControl.pipelineCreationCacheControl) {
                d->pipelineCacheControl=true;
                if (video) {
                    d->video.features13.pipelineCreationCacheControl=VK_TRUE;
                } else {
                    cacheControl.pNext=const_cast<void *>(dc.pNext);
                    dc.pNext=&cacheControl;
                    enabledExtensions.push_back(VK_EXT_PIPELINE_CREATION_CACHE_CONTROL_EXTENSION_NAME);
                }
            }
        }
        dc.enabledExtensionCount=enabledExtensions.size();dc.ppEnabledExtensionNames=enabledExtensions.data();
        vkcheck(vkCreateDevice(d->physical, &dc, nullptr, &d->device), "vkCreateDevice");
        if (d->maxMultiDrawCount>1) {
            d->cmdDrawMulti=reinterpret_cast<PFN_vkCmdDrawMultiEXT>(vkGetDeviceProcAddr(d->device,"vkCmdDrawMultiEXT"));
            d->cmdDrawMultiIndexed=reinterpret_cast<PFN_vkCmdDrawMultiIndexedEXT>(
                vkGetDeviceProcAddr(d->device,"vkCmdDrawMultiIndexedEXT"));
            if (!d->cmdDrawMulti || !d->cmdDrawMultiIndexed) d->maxMultiDrawCount=0;
        }
        if (timestampDomainsName) {
            const auto domainsFor = reinterpret_cast<PFN_vkGetPhysicalDeviceCalibrateableTimeDomainsEXT>(
                vkGetInstanceProcAddr(d->instance, timestampDomainsName));
            uint32_t count = 0;
            if (domainsFor && domainsFor(d->physical, &count, nullptr) == VK_SUCCESS && count) {
                std::vector<VkTimeDomainEXT> domains(count);
                if (domainsFor(d->physical, &count, domains.data()) == VK_SUCCESS) {
                    domains.resize(count);
                    if (std::ranges::find(domains, VK_TIME_DOMAIN_CLOCK_MONOTONIC_RAW_EXT) != domains.end() &&
                        std::ranges::find(domains, VK_TIME_DOMAIN_DEVICE_EXT) != domains.end()) {
                        d->calibratedTimestamps = reinterpret_cast<PFN_vkGetCalibratedTimestampsEXT>(
                            vkGetDeviceProcAddr(d->device, timestampQueryName));
                    }
                }
            }
        }
        if (d->timelineDistance) {
            d->semaphoreCounter=reinterpret_cast<PFN_vkGetSemaphoreCounterValue>(vkGetDeviceProcAddr(
                d->device,video ? "vkGetSemaphoreCounterValue" : "vkGetSemaphoreCounterValueKHR"));
            d->semaphoreSignal=reinterpret_cast<PFN_vkSignalSemaphore>(vkGetDeviceProcAddr(
                d->device,video ? "vkSignalSemaphore" : "vkSignalSemaphoreKHR"));
            d->semaphoreWait=reinterpret_cast<PFN_vkWaitSemaphores>(vkGetDeviceProcAddr(
                d->device,video ? "vkWaitSemaphores" : "vkWaitSemaphoresKHR"));
        }
        if (d->sharedTimeline || d->sharedSyncFile) {
            d->getSemaphoreFd = reinterpret_cast<PFN_vkGetSemaphoreFdKHR>(
                vkGetDeviceProcAddr(d->device, "vkGetSemaphoreFdKHR"));
            d->importSemaphoreFd = reinterpret_cast<PFN_vkImportSemaphoreFdKHR>(
                vkGetDeviceProcAddr(d->device, "vkImportSemaphoreFdKHR"));
            const bool fdFunctions = d->getSemaphoreFd && d->importSemaphoreFd;
            d->sharedSyncFile = d->sharedSyncFile && fdFunctions;
            d->sharedTimeline = d->sharedTimeline && fdFunctions && d->semaphoreCounter &&
                                d->semaphoreWait && d->semaphoreSignal;
        }
        if(d->hostImportAlignment)
            d->getMemoryHostPointerProperties=reinterpret_cast<PFN_vkGetMemoryHostPointerPropertiesEXT>(
                vkGetDeviceProcAddr(d->device,"vkGetMemoryHostPointerPropertiesEXT"));
        if(app.apiVersion>=VK_API_VERSION_1_3)
            d->cmdBindVertexRanges=reinterpret_cast<PFN_vkCmdBindVertexBuffers2>(
                vkGetDeviceProcAddr(d->device,"vkCmdBindVertexBuffers2"));
        if(dynamic.extendedDynamicState) {
            if(!d->cmdBindVertexRanges)
                d->cmdBindVertexRanges=reinterpret_cast<PFN_vkCmdBindVertexBuffers2>(
                    vkGetDeviceProcAddr(d->device,"vkCmdBindVertexBuffers2EXT"));
            d->cmdCullMode=reinterpret_cast<PFN_vkCmdSetCullModeEXT>(vkGetDeviceProcAddr(d->device,"vkCmdSetCullModeEXT"));
            d->cmdFrontFace=reinterpret_cast<PFN_vkCmdSetFrontFaceEXT>(vkGetDeviceProcAddr(d->device,"vkCmdSetFrontFaceEXT"));
            d->cmdTopology=reinterpret_cast<PFN_vkCmdSetPrimitiveTopologyEXT>(vkGetDeviceProcAddr(d->device,"vkCmdSetPrimitiveTopologyEXT"));
            d->cmdDepthTest=reinterpret_cast<PFN_vkCmdSetDepthTestEnableEXT>(vkGetDeviceProcAddr(d->device,"vkCmdSetDepthTestEnableEXT"));
            d->cmdDepthWrite=reinterpret_cast<PFN_vkCmdSetDepthWriteEnableEXT>(vkGetDeviceProcAddr(d->device,"vkCmdSetDepthWriteEnableEXT"));
            d->cmdDepthCompare=reinterpret_cast<PFN_vkCmdSetDepthCompareOpEXT>(vkGetDeviceProcAddr(d->device,"vkCmdSetDepthCompareOpEXT"));
            if(!d->cmdFrontFace||!d->cmdTopology||!d->cmdDepthTest||!d->cmdDepthWrite||!d->cmdDepthCompare)d->cmdCullMode=nullptr;
        }
        if(raster.extendedDynamicState3DepthClampEnable)
            d->cmdDepthClamp=reinterpret_cast<PFN_vkCmdSetDepthClampEnableEXT>(vkGetDeviceProcAddr(d->device,"vkCmdSetDepthClampEnableEXT"));
        if(raster.extendedDynamicState3PolygonMode)
            d->cmdPolygonMode=reinterpret_cast<PFN_vkCmdSetPolygonModeEXT>(vkGetDeviceProcAddr(d->device,"vkCmdSetPolygonModeEXT"));
        if(d->videoDmaBuf) {
            d->getMemoryFdProperties=reinterpret_cast<PFN_vkGetMemoryFdPropertiesKHR>(vkGetDeviceProcAddr(d->device,"vkGetMemoryFdPropertiesKHR"));
            need(d->getMemoryFdProperties,"dma-buf memory procedure unavailable");
            if(!d->getMemoryFd)
                d->getMemoryFd=reinterpret_cast<PFN_vkGetMemoryFdKHR>(vkGetDeviceProcAddr(d->device,"vkGetMemoryFdKHR"));
        }
        if(video) {
            auto enabledName=[&](const char *name){return std::any_of(enabledExtensions.begin(),enabledExtensions.end(),[&](auto value){return !strcmp(value,name);});};
            if(enabledName(VK_KHR_EXTERNAL_MEMORY_FD_EXTENSION_NAME)) {
                if(!d->getMemoryFd)
                    d->getMemoryFd=reinterpret_cast<PFN_vkGetMemoryFdKHR>(vkGetDeviceProcAddr(d->device,"vkGetMemoryFdKHR"));
                if(!d->getMemoryFdProperties)
                    d->getMemoryFdProperties=reinterpret_cast<PFN_vkGetMemoryFdPropertiesKHR>(vkGetDeviceProcAddr(d->device,"vkGetMemoryFdPropertiesKHR"));
            }
            if(enabledName(VK_KHR_EXTERNAL_SEMAPHORE_FD_EXTENSION_NAME) && !d->getSemaphoreFd)
                d->getSemaphoreFd=reinterpret_cast<PFN_vkGetSemaphoreFdKHR>(vkGetDeviceProcAddr(d->device,"vkGetSemaphoreFdKHR"));
        }
        if(d->external){
            d->getMemoryFd=reinterpret_cast<PFN_vkGetMemoryFdKHR>(vkGetDeviceProcAddr(d->device,"vkGetMemoryFdKHR"));d->getSemaphoreFd=reinterpret_cast<PFN_vkGetSemaphoreFdKHR>(vkGetDeviceProcAddr(d->device,"vkGetSemaphoreFdKHR"));d->importSemaphoreFd=reinterpret_cast<PFN_vkImportSemaphoreFdKHR>(vkGetDeviceProcAddr(d->device,"vkImportSemaphoreFdKHR"));d->getModifier=reinterpret_cast<PFN_vkGetImageDrmFormatModifierPropertiesEXT>(vkGetDeviceProcAddr(d->device,"vkGetImageDrmFormatModifierPropertiesEXT"));need(d->getMemoryFd&&d->getSemaphoreFd&&d->importSemaphoreFd&&d->getModifier,"external image procedures unavailable");
        }
        vkGetDeviceQueue(d->device, d->family, 0, &d->queue);
        if (queues[0].queueCount==2) vkGetDeviceQueue(d->device,d->family,1,&d->peerReadyQueue);
        if(video)vkGetDeviceQueue(d->device,d->video.family,0,&d->video.queue);
        d->driverCachePath=mine_pipeline_cache::path(d->properties,"graphics");
        vkcheck(mine_pipeline_cache::create(d->device,d->properties,d->driverCachePath,&d->driverCache),"vkCreatePipelineCache");
        d->depth24Stencil8=probeDepthFormat(*d,VK_FORMAT_D24_UNORM_S8_UINT);
        d->depth32Stencil8=probeDepthFormat(*d,VK_FORMAT_D32_SFLOAT_S8_UINT);
        renderPass(*d,VK_FORMAT_R8G8B8A8_UNORM,&d->pass);
        renderPass(*d,VK_FORMAT_B8G8R8A8_UNORM,&d->bgraPass);
        const auto optionalColorPass=[&](VkFormat format,VkRenderPass &pass) {
            VkFormatProperties properties{};
            vkGetPhysicalDeviceFormatProperties(d->physical,format,&properties);
            if (properties.optimalTilingFeatures&VK_FORMAT_FEATURE_COLOR_ATTACHMENT_BIT)
                renderPass(*d,format,&pass);
        };
        optionalColorPass(VK_FORMAT_R8_UNORM,d->r8Pass);
        optionalColorPass(VK_FORMAT_R8G8_UNORM,d->rg8Pass);
        optionalColorPass(VK_FORMAT_R16_SFLOAT,d->r16Pass);
        optionalColorPass(VK_FORMAT_R32_SFLOAT,d->r32Pass);
        optionalColorPass(VK_FORMAT_R16G16_SFLOAT,d->rg16Pass);
        optionalColorPass(VK_FORMAT_R32G32_SFLOAT,d->rg32Pass);
        optionalColorPass(VK_FORMAT_R16G16B16A16_SFLOAT,d->rgbaHalfPass);
        d->startReaper();
        *out = new mine_gfx_device{d};
    });
}
extern "C" int mine_gfx_device_create(uint32_t vendor, uint32_t flags, mine_gfx_device **out,
                                      char *diag, size_t cap) {
    return createGraphicsDevice(vendor, nullptr, flags, out, diag, cap);
}
extern "C" int mine_gfx_device_create_adapter(const uint8_t uuid[16], uint32_t flags,
                                               mine_gfx_device **out, char *diag, size_t cap) {
    if (!uuid) {
        if (out) *out = nullptr;
        return guarded(diag, cap, [] { need(false, "missing physical device UUID"); });
    }
    return createGraphicsDevice(0, uuid, flags, out, diag, cap);
}
extern "C" mine_gfx_peer_wake *mine_gfx_peer_wake_create(mine_gfx_device *handle) {
    if (!handle || !handle->object->peerReadyQueue) return nullptr;
    return new(std::nothrow) mine_gfx_peer_wake{handle->object->wake};
}
extern "C" void mine_gfx_peer_wake_request(mine_gfx_peer_wake *handle) {
    if (!handle) return;
    auto &signal=*handle->signal;
    std::lock_guard lock(signal.mutex);
    if (signal.stopping || signal.processExit || signal.peerFocusRequest!=Clock::time_point{}) return;
    signal.peerFocusRequest=Clock::now();
    ++signal.event;
    signal.cv.notify_one();
}
extern "C" void mine_gfx_peer_wake_destroy(mine_gfx_peer_wake *handle) {delete handle;}
extern "C" void mine_gfx_device_destroy(mine_gfx_device *d) {
    if (d) cancelOrderedSubmissions(*d->object);
    delete d;
}
extern "C" int mine_gfx_video_device_acquire(mine_gfx_device *handle,mine_gfx_video_device **out,char *diag,size_t cap) {
    if(out)*out=nullptr;
    return guarded(diag,cap,[&] {
        need(handle&&out,"invalid Vulkan Video device lease arguments");
        auto d=handle->object;
        auto &state=d->video;
        if(!state.queue)throw Error(MINE_GFX_UNSUPPORTED,"gfx device was not created with a Vulkan Video queue");
        auto lease=std::make_unique<mine_gfx_video_device>();
        lease->owner=d;
        auto &ctx=lease->context;
        ctx.instance=d->instance;ctx.physical=d->physical;ctx.device=d->device;
        ctx.graphics_queue=d->queue;ctx.decode_queue=state.queue;
        ctx.graphics_family=d->family;ctx.decode_family=state.family;
        ctx.graphics_flags=state.graphicsFlags;ctx.decode_flags=state.decodeFlags;ctx.decode_operations=state.operations;
        ctx.enabled_features={VK_STRUCTURE_TYPE_PHYSICAL_DEVICE_FEATURES_2,&state.features11,d->coreFeatures};
        ctx.instance_extensions=state.instanceExtensions.data();ctx.instance_extension_count=state.instanceExtensions.size();
        ctx.device_extensions=state.deviceExtensions.data();ctx.device_extension_count=state.deviceExtensions.size();
        trackVideoDevice(d);
        ctx.get_instance_proc_addr=videoInstanceProcAddr;
        *out=lease.release();
    });
}
extern "C" const mine_gfx_video_context *mine_gfx_video_device_context(const mine_gfx_video_device *lease) {
    return lease?&lease->context:nullptr;
}
extern "C" void mine_gfx_video_device_release(mine_gfx_video_device *lease) {delete lease;}
extern "C" void mine_gfx_video_queue_lock(mine_gfx_video_device *lease,uint32_t family) {
    auto &d=*lease->owner;
    (family==d.family?d.mutex:d.video.decodeMutex).lock();
}
extern "C" void mine_gfx_video_queue_unlock(mine_gfx_video_device *lease,uint32_t family) {
    auto &d=*lease->owner;
    (family==d.family?d.mutex:d.video.decodeMutex).unlock();
}
extern "C" void mine_gfx_video_frames_lock(mine_gfx_video_device *lease) {
    lease->owner->video.framesMutex.lock();
}
extern "C" void mine_gfx_video_frames_unlock(mine_gfx_video_device *lease) {
    lease->owner->video.framesMutex.unlock();
}
static std::shared_ptr<Buffer> readVideoPlanes(mine_gfx_video_device *lease,const mine_gfx_video_frame *frame,
        unsigned sampleBytes,uint64_t yStride,uint64_t uvStride,uint64_t uvOffset,uint64_t size,bool hostCached) {
    need(lease && frame && frame->image && frame->opaque && frame->lock && frame->unlock,
         "invalid Vulkan video readback");
    auto d=lease->owner;
    const uint32_t width=frame->width,height=frame->height;
    const uint32_t limit=d->properties.limits.maxImageDimension2D;
    need(frame->device==d->device && width && height && width<=limit && height<=limit,
         "invalid Vulkan video frame dimensions or device");
    const uint32_t cw=(width+1)/2,ch=(height+1)/2;
    const uint64_t yBytes=uint64_t(width)*sampleBytes, uvBytes=2ULL*cw*sampleBytes;
    need(yStride>=yBytes && yStride<=UINT32_MAX && uvStride>=uvBytes && uvStride<=UINT32_MAX &&
         !(yStride%sampleBytes) && !(uvStride%(2*sampleBytes)) && !(uvOffset%4) &&
         uvOffset>=yStride*(height-1)+yBytes && uvOffset<=size &&
         size-uvOffset>=uvStride*(ch-1)+uvBytes,"invalid bi-planar video transfer layout");
    auto q=std::make_shared<Command>();q->owner=d;
    q->readback=allocateBuffer(d,size,0,VK_BUFFER_USAGE_TRANSFER_DST_BIT,hostCached);
    {
        std::lock_guard frames(d->video.framesMutex);
        std::lock_guard queue(d->mutex);
        VkCommandPoolCreateInfo pool{VK_STRUCTURE_TYPE_COMMAND_POOL_CREATE_INFO};
        pool.queueFamilyIndex=d->family;vkcheck(vkCreateCommandPool(d->device,&pool,nullptr,&q->pool),"video readback pool");
        VkCommandBufferAllocateInfo allocate{VK_STRUCTURE_TYPE_COMMAND_BUFFER_ALLOCATE_INFO};
        allocate.commandPool=q->pool;allocate.level=VK_COMMAND_BUFFER_LEVEL_PRIMARY;allocate.commandBufferCount=1;
        vkcheck(vkAllocateCommandBuffers(d->device,&allocate,&q->command),"video readback commands");
        VkFenceCreateInfo fence{VK_STRUCTURE_TYPE_FENCE_CREATE_INFO};
        vkcheck(vkCreateFence(d->device,&fence,nullptr,&q->fence),"video readback fence");
        VkCommandBufferBeginInfo begin{VK_STRUCTURE_TYPE_COMMAND_BUFFER_BEGIN_INFO};
        begin.flags=VK_COMMAND_BUFFER_USAGE_ONE_TIME_SUBMIT_BIT;
        vkcheck(vkBeginCommandBuffer(q->command,&begin),"begin video readback");
        VideoReadSet reads;
        reads.use(q->command,*frame,VK_PIPELINE_STAGE_2_COPY_BIT,VK_IMAGE_LAYOUT_TRANSFER_SRC_OPTIMAL,VK_ACCESS_2_TRANSFER_READ_BIT);
        VkBufferImageCopy regions[2]{};
        regions[0].imageSubresource={VK_IMAGE_ASPECT_PLANE_0_BIT,0,frame->layer,1};
        regions[0].imageExtent={width,height,1};regions[0].bufferRowLength=uint32_t(yStride/sampleBytes);
        regions[1].imageSubresource={VK_IMAGE_ASPECT_PLANE_1_BIT,0,frame->layer,1};
        regions[1].imageExtent={cw,ch,1};regions[1].bufferRowLength=uint32_t(uvStride/(2*sampleBytes));regions[1].bufferOffset=uvOffset;
        vkCmdCopyImageToBuffer(q->command,frame->image,VK_IMAGE_LAYOUT_TRANSFER_SRC_OPTIMAL,q->readback->buffer,2,regions);
        reads.restore(q->command);
        VkBufferMemoryBarrier host{VK_STRUCTURE_TYPE_BUFFER_MEMORY_BARRIER};
        host.srcAccessMask=VK_ACCESS_TRANSFER_WRITE_BIT;host.dstAccessMask=VK_ACCESS_HOST_READ_BIT;
        host.srcQueueFamilyIndex=host.dstQueueFamilyIndex=VK_QUEUE_FAMILY_IGNORED;
        host.buffer=q->readback->buffer;host.size=VK_WHOLE_SIZE;
        vkCmdPipelineBarrier(q->command,VK_PIPELINE_STAGE_TRANSFER_BIT,VK_PIPELINE_STAGE_HOST_BIT,0,0,nullptr,1,&host,0,nullptr);
        vkcheck(vkEndCommandBuffer(q->command),"end video readback");
        vkcheck(reads.submit(d->queue,q->command,q->fence),"submit video readback");
    }
    vkcheck(vkWaitForFences(d->device,1,&q->fence,VK_TRUE,UINT64_MAX),"wait video readback");
    return q->readback;
}
static int readVideoMapped(mine_gfx_video_device *lease,const mine_gfx_video_frame *frame,unsigned sampleBytes,
        size_t yStride,size_t uvStride,size_t uvOffset,size_t size,mine_gfx_buffer **out,char *diag,size_t cap) {
    if(out)*out=nullptr;
    return guarded(diag,cap,[&] {
        need(out,"missing video transfer output");
        auto buffer=readVideoPlanes(lease,frame,sampleBytes,yStride,uvStride,uvOffset,size,true);
        *out=new mine_gfx_buffer{std::move(buffer)};
    });
}
static int readVideo(mine_gfx_video_device *lease,const mine_gfx_video_frame *frame,unsigned sampleBytes,
        uint8_t *y,size_t yStride,uint8_t *uv,size_t uvStride,char *diag,size_t cap) {
    return guarded(diag,cap,[&] {
        need(frame && y && uv,"missing video destination");
        const uint64_t width=frame->width,height=frame->height;
        const uint64_t lumaBytes=width*sampleBytes, chromaBytes=2*((width+1)/2)*sampleBytes,ch=(height+1)/2;
        need(yStride>=lumaBytes && uvStride>=chromaBytes,"invalid video destination row stride");
        const uint64_t uvOffset=(lumaBytes*height+3)&~uint64_t(3);
        auto buffer=readVideoPlanes(lease,frame,sampleBytes,lumaBytes,chromaBytes,uvOffset,uvOffset+chromaBytes*ch,false);
        const auto *mapped=static_cast<const uint8_t *>(buffer->mapped);
        for(uint32_t row=0;row<height;row++)std::memcpy(y+row*yStride,mapped+row*lumaBytes,lumaBytes);
        for(uint32_t row=0;row<ch;row++)std::memcpy(uv+row*uvStride,mapped+uvOffset+row*chromaBytes,chromaBytes);
    });
}
extern "C" int mine_gfx_video_readback_nv12_mapped(mine_gfx_video_device *lease,const mine_gfx_video_frame *frame,
        size_t yStride,size_t uvStride,size_t uvOffset,size_t size,mine_gfx_buffer **out,char *diag,size_t cap) {
    return readVideoMapped(lease,frame,1,yStride,uvStride,uvOffset,size,out,diag,cap);
}
extern "C" int mine_gfx_video_readback_p010_mapped(mine_gfx_video_device *lease,const mine_gfx_video_frame *frame,
        size_t yStride,size_t uvStride,size_t uvOffset,size_t size,mine_gfx_buffer **out,char *diag,size_t cap) {
    return readVideoMapped(lease,frame,2,yStride,uvStride,uvOffset,size,out,diag,cap);
}
extern "C" int mine_gfx_video_readback_nv12(mine_gfx_video_device *lease,const mine_gfx_video_frame *frame,
        uint8_t *y,size_t yStride,uint8_t *uv,size_t uvStride,char *diag,size_t cap) {
    return readVideo(lease,frame,1,y,yStride,uv,uvStride,diag,cap);
}
extern "C" int mine_gfx_video_readback_p010(mine_gfx_video_device *lease,const mine_gfx_video_frame *frame,
        uint8_t *y,size_t yStride,uint8_t *uv,size_t uvStride,char *diag,size_t cap) {
    return readVideo(lease,frame,2,y,yStride,uv,uvStride,diag,cap);
}
#include "video_export_buffer.inc"

extern "C" int mine_gfx_video_plane_import(mine_gfx_device *handle,const mine_gfx_video_frame *frame,
                                           uint32_t plane,mine_gfx_target **out,char *diag,size_t cap) {
    if (out) *out=nullptr;
    return guarded(diag,cap,[&] {
        need(handle&&frame&&out&&plane<2&&frame->image&&frame->identity&&frame->opaque&&frame->width&&frame->height&&
             frame->retain&&frame->release&&frame->lock&&frame->unlock,"invalid video plane import");
        auto device=handle->object;
        need(device->video.queue&&device->device==frame->device,"video plane belongs to a different Vulkan device");
        auto target=std::make_shared<Target>();
        target->owner=device;
        target->width=plane?(frame->width+1)/2:frame->width;
        target->height=plane?(frame->height+1)/2:frame->height;
        target->format=plane?30:10;
        target->sampleable=true;
        target->videoFrame=*frame;
        target->videoFrame.opaque=frame->retain(frame->opaque);
        if (!target->videoFrame.opaque) throw Error(MINE_GFX_FAILED,"cannot retain video frame");
        target->color.image=frame->image;
        VkImageViewUsageCreateInfo usage{VK_STRUCTURE_TYPE_IMAGE_VIEW_USAGE_CREATE_INFO};
        usage.usage=VK_IMAGE_USAGE_SAMPLED_BIT;
        VkImageViewCreateInfo view{VK_STRUCTURE_TYPE_IMAGE_VIEW_CREATE_INFO};
        view.pNext=&usage;
        view.image=frame->image;
        view.viewType=VK_IMAGE_VIEW_TYPE_2D;
        view.format=plane?VK_FORMAT_R8G8_UNORM:VK_FORMAT_R8_UNORM;
        view.subresourceRange={VkImageAspectFlags(plane?VK_IMAGE_ASPECT_PLANE_1_BIT:VK_IMAGE_ASPECT_PLANE_0_BIT),0,1,frame->layer,1};
        vkcheck(vkCreateImageView(device->device,&view,nullptr,&target->computeView),"view of decoded NV12 plane");
        *out=new mine_gfx_target{std::move(target)};
    });
}
extern "C" int mine_gfx_video_copy_visible_planes(mine_gfx_device *handle,const mine_gfx_video_frame *frame,
                                                  mine_gfx_target **planes,char *diag,size_t cap) {
    if (planes) planes[0]=planes[1]=nullptr;
    return guarded(diag,cap,[&] {
        need(handle && frame && planes && frame->image && frame->identity && frame->opaque &&
            frame->width && frame->height && frame->retain && frame->release && frame->lock && frame->unlock,
            "invalid decode crop request");
        auto device=handle->object;
        need(device->video.queue && device->device==frame->device,"decode crop needs the decoder's Vulkan device");
        struct CropStorage {
            std::shared_ptr<void> source;
            std::array<std::shared_ptr<Target>,2> targets;
        };
        auto storage=std::make_shared<CropStorage>();
        auto *source=frame->retain(frame->opaque);
        if (!source) throw Error(MINE_GFX_FAILED,"cannot retain video frame for crop");
        storage->source=std::shared_ptr<void>(source,frame->release);
        auto command=std::make_shared<Command>();
        command->owner=device;
        command->producerFrame=storage;
        std::array<std::unique_ptr<mine_gfx_target>,2> output;
        for (unsigned plane=0;plane<output.size();++plane) {
            auto target=std::make_shared<Target>();
            target->owner=device;
            target->width=plane ? (frame->width+1)/2 : frame->width;
            target->height=plane ? (frame->height+1)/2 : frame->height;
            target->format=plane ? 30 : 10;
            target->sampleable=true;
            target->blittable=true;
            allocateAttachment(*device,target->color,target->width,target->height,sampledColorFormat(target->format),
                VK_IMAGE_USAGE_TRANSFER_DST_BIT|VK_IMAGE_USAGE_TRANSFER_SRC_BIT|VK_IMAGE_USAGE_SAMPLED_BIT,
                VK_IMAGE_ASPECT_COLOR_BIT);
            storage->targets[plane]=target;
            output[plane]=std::make_unique<mine_gfx_target>(mine_gfx_target{std::move(target)});
        }
        std::lock_guard frames(device->video.framesMutex);
        std::lock_guard queue(device->mutex);
        device->reservePending(1);
        acquireCommandResources(command);
        VkCommandBufferBeginInfo begin{VK_STRUCTURE_TYPE_COMMAND_BUFFER_BEGIN_INFO};
        begin.flags=VK_COMMAND_BUFFER_USAGE_ONE_TIME_SUBMIT_BIT;
        vkcheck(vkBeginCommandBuffer(command->command,&begin),"begin visible video plane copy");
        VideoReadSet reads;
        reads.use(command->command,*frame,VK_PIPELINE_STAGE_2_COPY_BIT,
                  VK_IMAGE_LAYOUT_TRANSFER_SRC_OPTIMAL,VK_ACCESS_2_TRANSFER_READ_BIT);
        for (unsigned plane=0;plane<output.size();++plane) {
            auto &target=*storage->targets[plane];
            VkImageMemoryBarrier toCopy{VK_STRUCTURE_TYPE_IMAGE_MEMORY_BARRIER};
            toCopy.dstAccessMask=VK_ACCESS_TRANSFER_WRITE_BIT;
            toCopy.oldLayout=VK_IMAGE_LAYOUT_UNDEFINED;
            toCopy.newLayout=VK_IMAGE_LAYOUT_TRANSFER_DST_OPTIMAL;
            toCopy.srcQueueFamilyIndex=toCopy.dstQueueFamilyIndex=VK_QUEUE_FAMILY_IGNORED;
            toCopy.image=target.color.image;
            toCopy.subresourceRange=target.colorRange();
            vkCmdPipelineBarrier(command->command,VK_PIPELINE_STAGE_TOP_OF_PIPE_BIT,VK_PIPELINE_STAGE_TRANSFER_BIT,
                                 0,0,nullptr,0,nullptr,1,&toCopy);
            VkImageCopy region{};
            region.srcSubresource={VkImageAspectFlags(plane ? VK_IMAGE_ASPECT_PLANE_1_BIT : VK_IMAGE_ASPECT_PLANE_0_BIT),
                                   0,frame->layer,1};
            region.dstSubresource={VK_IMAGE_ASPECT_COLOR_BIT,0,0,1};
            region.extent={target.width,target.height,1};
            vkCmdCopyImage(command->command,frame->image,VK_IMAGE_LAYOUT_TRANSFER_SRC_OPTIMAL,
                           target.color.image,VK_IMAGE_LAYOUT_TRANSFER_DST_OPTIMAL,1,&region);
        }
        reads.restore(command->command);
        vkcheck(vkEndCommandBuffer(command->command),"end visible video plane copy");
        const auto start=Clock::now();
        vkcheck(reads.submit(device->queue,command->command,command->fence),"submit visible video plane copy");
        command->timing.submit_ns=ns(start);
        command->state.store(MINE_GFX_SUBMITTED);
        device->pending.push_back(command);
        ++device->stats.queue_submits;
        for (unsigned plane=0;plane<output.size();++plane) {
            storage->targets[plane]->setUniformColorLayout(VK_IMAGE_LAYOUT_TRANSFER_DST_OPTIMAL);
            planes[plane]=output[plane].release();
        }
        device->notify();
    });
}
extern "C" int mine_gfx_video_retain_plane(const mine_gfx_target *plane,mine_gfx_target **out,char *diag,size_t cap) {
    if (out) *out=nullptr;
    return guarded(diag,cap,[&] {
        need(plane && plane->object && out,"invalid decoded plane reference");
        *out=new mine_gfx_target{plane->object};
    });
}
extern "C" int mine_gfx_video_plane_export_copy(mine_gfx_target *plane,mine_gfx_dmabuf *out,char *diag,size_t cap) {
    if(out){std::memset(out,0,sizeof(*out));out->struct_size=sizeof(*out);std::fill(std::begin(out->fds),std::end(out->fds),-1);out->sync_fd=-1;}
    return guarded(diag,cap,[&] {
        need(plane&&plane->object&&out&&out->struct_size==sizeof(*out),"invalid video plane export-copy");
        auto src=plane->object;
        need(src->videoFrame.opaque&&src->videoFrame.image&&(src->format==10||src->format==30),"export-copy requires an imported NV12 plane");
        auto d=src->owner;
        auto dest=std::make_shared<Target>();
        dest->owner=d;dest->width=src->width;dest->height=src->height;dest->format=src->format;
        VkFormat vkFormat=src->format==30?VK_FORMAT_R8G8_UNORM:VK_FORMAT_R8_UNORM;
        need(allocateExternalPlane(*dest,vkFormat),"exportable R8/RG8 plane image unavailable");
        auto q=std::make_shared<Command>();q->owner=d;
        {
            std::lock_guard frames(d->video.framesMutex);
            std::lock_guard queue(d->mutex);
            VkCommandPoolCreateInfo pool{VK_STRUCTURE_TYPE_COMMAND_POOL_CREATE_INFO};
            pool.queueFamilyIndex=d->family;
            vkcheck(vkCreateCommandPool(d->device,&pool,nullptr,&q->pool),"plane copy pool");
            VkCommandBufferAllocateInfo allocate{VK_STRUCTURE_TYPE_COMMAND_BUFFER_ALLOCATE_INFO};
            allocate.commandPool=q->pool;allocate.level=VK_COMMAND_BUFFER_LEVEL_PRIMARY;allocate.commandBufferCount=1;
            vkcheck(vkAllocateCommandBuffers(d->device,&allocate,&q->command),"plane copy commands");
            VkFenceCreateInfo fence{VK_STRUCTURE_TYPE_FENCE_CREATE_INFO};
            vkcheck(vkCreateFence(d->device,&fence,nullptr,&q->fence),"plane copy fence");
            VkCommandBufferBeginInfo begin{VK_STRUCTURE_TYPE_COMMAND_BUFFER_BEGIN_INFO};
            begin.flags=VK_COMMAND_BUFFER_USAGE_ONE_TIME_SUBMIT_BIT;
            vkcheck(vkBeginCommandBuffer(q->command,&begin),"begin plane copy");
            VideoReadSet reads;
            reads.use(q->command,src->videoFrame,VK_PIPELINE_STAGE_2_COPY_BIT,VK_IMAGE_LAYOUT_TRANSFER_SRC_OPTIMAL,VK_ACCESS_2_TRANSFER_READ_BIT);
            VkImageMemoryBarrier2 toDst{VK_STRUCTURE_TYPE_IMAGE_MEMORY_BARRIER_2};
            toDst.srcStageMask=VK_PIPELINE_STAGE_2_NONE;toDst.dstStageMask=VK_PIPELINE_STAGE_2_COPY_BIT;
            toDst.dstAccessMask=VK_ACCESS_2_TRANSFER_WRITE_BIT;
            toDst.oldLayout=VK_IMAGE_LAYOUT_UNDEFINED;toDst.newLayout=VK_IMAGE_LAYOUT_TRANSFER_DST_OPTIMAL;
            toDst.srcQueueFamilyIndex=toDst.dstQueueFamilyIndex=VK_QUEUE_FAMILY_IGNORED;
            toDst.image=dest->color.image;toDst.subresourceRange={VK_IMAGE_ASPECT_COLOR_BIT,0,1,0,1};
            VkDependencyInfo dep{VK_STRUCTURE_TYPE_DEPENDENCY_INFO};dep.imageMemoryBarrierCount=1;dep.pImageMemoryBarriers=&toDst;
            vkCmdPipelineBarrier2(q->command,&dep);
            VkImageCopy region{};
            region.srcSubresource={VkImageAspectFlags(src->format==30?VK_IMAGE_ASPECT_PLANE_1_BIT:VK_IMAGE_ASPECT_PLANE_0_BIT),0,src->videoFrame.layer,1};
            region.dstSubresource={VK_IMAGE_ASPECT_COLOR_BIT,0,0,1};
            region.extent={src->width,src->height,1};
            vkCmdCopyImage(q->command,src->videoFrame.image,VK_IMAGE_LAYOUT_TRANSFER_SRC_OPTIMAL,
                           dest->color.image,VK_IMAGE_LAYOUT_TRANSFER_DST_OPTIMAL,1,&region);
            reads.restore(q->command);
            vkcheck(vkEndCommandBuffer(q->command),"end plane copy");
            vkcheck(reads.submit(d->queue,q->command,q->fence),"submit plane copy");
        }
        vkcheck(vkWaitForFences(d->device,1,&q->fence,VK_TRUE,UINT64_MAX),"wait plane copy");
        VkImageSubresource sub{VK_IMAGE_ASPECT_COLOR_BIT,0,0};
        if(dest->modifier)sub.aspectMask=VK_IMAGE_ASPECT_MEMORY_PLANE_0_BIT_EXT;
        VkSubresourceLayout layout{};vkGetImageSubresourceLayout(d->device,dest->color.image,&sub,&layout);
        need(layout.offset<=UINT32_MAX&&layout.rowPitch<=UINT32_MAX,"export plane layout exceeds ABI");
        mine_gfx_dmabuf value{};value.struct_size=sizeof(value);std::fill(std::begin(value.fds),std::end(value.fds),-1);value.sync_fd=-1;
        value.width=dest->width;value.height=dest->height;
        value.fourcc=src->format==30?DRM_FORMAT_GR88:DRM_FORMAT_R8;
        value.modifier=dest->modifier;value.plane_count=1;value.offsets[0]=uint32_t(layout.offset);value.strides[0]=uint32_t(layout.rowPitch);
        VkMemoryGetFdInfoKHR info{VK_STRUCTURE_TYPE_MEMORY_GET_FD_INFO_KHR};info.memory=dest->color.memory;info.handleType=VK_EXTERNAL_MEMORY_HANDLE_TYPE_DMA_BUF_BIT_EXT;
        vkcheck(d->getMemoryFd(d->device,&info,&value.fds[0]),"vkGetMemoryFdKHR(plane copy)");
        *out=value;
    });
}
#include "video_dmabuf.inc"
#include "video_output.inc"
#include "video_image_export.inc"
extern "C" mine_gfx_info mine_gfx_device_info(const mine_gfx_device *h) {
    mine_gfx_info o{};
    if (h) {
        auto &p = h->object->properties;
        memcpy(o.name, p.deviceName, sizeof o.name);
        o.vendor = p.vendorID;
        o.device = p.deviceID;
        o.api_version = p.apiVersion;
        o.driver_version = p.driverVersion;
    }
    return o;
}
extern "C" int mine_gfx_device_capabilities(const mine_gfx_device *h, mine_gfx_capabilities *out) {
    if (!h || !h->object || !out) return MINE_GFX_INVALID;
    const auto &d = *h->object;
    mine_gfx_capabilities caps{};
    const bool integrated = d.properties.deviceType == VK_PHYSICAL_DEVICE_TYPE_INTEGRATED_GPU;
    uint64_t deviceLocalBytes = 0;
    for (uint32_t i = 0; i < d.memory.memoryHeapCount; ++i) {
        if (d.memory.memoryHeaps[i].flags & VK_MEMORY_HEAP_DEVICE_LOCAL_BIT)
            deviceLocalBytes += d.memory.memoryHeaps[i].size;
    }
    caps.recommended_working_set_bytes = deviceLocalBytes ? deviceLocalBytes
                                                          : (integrated ? (1ull << 31) : (1ull << 32));
    uint64_t maxBuf = d.properties.limits.maxStorageBufferRange;
    if (!maxBuf) maxBuf = 1ull << 27;
    if (deviceLocalBytes) maxBuf = std::min(maxBuf, deviceLocalBytes / 2);
    caps.max_buffer_bytes = std::max<uint64_t>(maxBuf, 256ull << 20);
    caps.max_texture_dimension_2d = d.properties.limits.maxImageDimension2D;

    VkPhysicalDeviceFeatures supported{};
    vkGetPhysicalDeviceFeatures(d.physical, &supported);
    if (integrated) caps.feature_flags |= MINE_GFX_CAP_UNIFIED_MEMORY;
    if (supported.textureCompressionBC) caps.feature_flags |= MINE_GFX_CAP_BC_COMPRESSION;
    if (d.coreFeatures.depthClamp) caps.feature_flags |= MINE_GFX_CAP_DEPTH_CLAMP;
    if (d.coreFeatures.samplerAnisotropy) caps.feature_flags |= MINE_GFX_CAP_ANISOTROPY;
    if (d.coreFeatures.shaderStorageImageWriteWithoutFormat)
        caps.feature_flags |= MINE_GFX_CAP_READ_WRITE_TIER2;
    VkFormatProperties fp32{};
    vkGetPhysicalDeviceFormatProperties(d.physical, VK_FORMAT_R32G32B32A32_SFLOAT, &fp32);
    if (fp32.optimalTilingFeatures & VK_FORMAT_FEATURE_SAMPLED_IMAGE_FILTER_LINEAR_BIT)
        caps.feature_flags |= MINE_GFX_CAP_FLOAT32_FILTERING;
    VkImageFormatProperties fp32Msaa{};
    if (vkGetPhysicalDeviceImageFormatProperties(
            d.physical, VK_FORMAT_R32G32B32A32_SFLOAT, VK_IMAGE_TYPE_2D, VK_IMAGE_TILING_OPTIMAL,
            VK_IMAGE_USAGE_COLOR_ATTACHMENT_BIT | VK_IMAGE_USAGE_SAMPLED_BIT, 0, &fp32Msaa) == VK_SUCCESS &&
        (fp32Msaa.sampleCounts & VK_SAMPLE_COUNT_4_BIT)) {
        caps.feature_flags |= MINE_GFX_CAP_FLOAT32_MSAA;
    }
    caps.feature_flags |= MINE_GFX_CAP_QUERY_TEXTURE_LOD;
    *out = caps;
    return MINE_GFX_OK;
}
extern "C" int mine_gfx_device_sample_timestamps(const mine_gfx_device *h, uint64_t *cpu, uint64_t *gpu) {
    if (!h || !h->object->calibratedTimestamps) return MINE_GFX_UNSUPPORTED;
    const auto &device = *h->object;
    const VkCalibratedTimestampInfoEXT domains[] = {
        {VK_STRUCTURE_TYPE_CALIBRATED_TIMESTAMP_INFO_EXT, nullptr, VK_TIME_DOMAIN_CLOCK_MONOTONIC_RAW_EXT},
        {VK_STRUCTURE_TYPE_CALIBRATED_TIMESTAMP_INFO_EXT, nullptr, VK_TIME_DOMAIN_DEVICE_EXT},
    };
    uint64_t sampled[2], deviation;
    if (device.calibratedTimestamps(device.device, 2, domains, sampled, &deviation) != VK_SUCCESS)
        return MINE_GFX_FAILED;
    const auto ns = static_cast<long double>(sampled[1]) * device.properties.limits.timestampPeriod;
    if (!(ns >= 0 && ns < 0x1p64L)) return MINE_GFX_UNSUPPORTED;
    if (cpu) *cpu = sampled[0];
    if (gpu) *gpu = static_cast<uint64_t>(ns);
    return 0;
}
extern "C" uint64_t mine_gfx_device_allocated_size(const mine_gfx_device *h) {
    return h && h->object ? h->object->allocatedBytes.load(std::memory_order_relaxed) : 0;
}
extern "C" mine_gfx_interop_stats mine_gfx_device_interop_stats(mine_gfx_device*h){
    if(!h)return {};auto d=h->object;std::lock_guard lock(d->mutex);return d->interopStats;
}
extern "C" mine_gfx_stats mine_gfx_device_stats(mine_gfx_device *h) {
    if (!h)
        return {};
    auto d = h->object;
    std::lock_guard lock(d->mutex);
    auto s = d->stats;
    s.pipeline_creates=d->pipelineCreates.load(std::memory_order_relaxed);
    s.pipeline_hits=d->pipelineHits.load(std::memory_order_relaxed);
    s.group_creates=d->groupCreates.load(std::memory_order_relaxed);
    s.inflight = d->pending.size();
    s.validation_errors = d->errors.load();
    d->bufferPool.trace("query",d->properties.vendorID);
    return s;
}
static VkBufferUsageFlags metalBufferFlags(uint32_t usage) {
    constexpr unsigned kinds=MINE_GFX_VERTEX_BUFFER|MINE_GFX_CONSTANT_BUFFER|MINE_GFX_STORAGE_BUFFER|
                             MINE_GFX_INDIRECT_BUFFER|MINE_GFX_INDEX_BUFFER;
    need((usage&kinds) && !(usage&~(kinds|MINE_GFX_PRIVATE_BUFFER)), "invalid graphics buffer usage");
    VkBufferUsageFlags flags = 0;
    if (usage & MINE_GFX_VERTEX_BUFFER) flags |= VK_BUFFER_USAGE_VERTEX_BUFFER_BIT;
    if (usage & MINE_GFX_CONSTANT_BUFFER) flags |= VK_BUFFER_USAGE_UNIFORM_BUFFER_BIT;
    if (usage & MINE_GFX_STORAGE_BUFFER)
        flags |= VK_BUFFER_USAGE_STORAGE_BUFFER_BIT | VK_BUFFER_USAGE_TRANSFER_SRC_BIT | VK_BUFFER_USAGE_TRANSFER_DST_BIT;
    if (usage & MINE_GFX_INDIRECT_BUFFER) flags |= VK_BUFFER_USAGE_INDIRECT_BUFFER_BIT;
    if (usage & MINE_GFX_INDEX_BUFFER) flags |= VK_BUFFER_USAGE_INDEX_BUFFER_BIT;
    return flags;
}

extern "C" int mine_gfx_command_upload_inline(mine_gfx_command *h,const void *bytes,size_t length,
        uint32_t usage,int indexedVertexInput,mine_gfx_inline_slice *out,char *diag,size_t cap) {
    if(out)*out={};
    return guarded(diag,cap,[&] {
        constexpr uint32_t pageUsage=MINE_GFX_VERTEX_BUFFER|MINE_GFX_CONSTANT_BUFFER|MINE_GFX_STORAGE_BUFFER;
        constexpr uint64_t firstPageSize=4096, maxPageSize=65536;
        need(h&&out&&bytes&&length&&length<=SIZE_MAX-3&&usage&&!(usage&~pageUsage)&&
             (!indexedVertexInput||(usage&MINE_GFX_VERTEX_BUFFER)),
             "invalid inline command buffer upload");
        auto d=h->object->owner;
        std::lock_guard lock(d->mutex);
        need(h->object->state.load()==MINE_GFX_ENCODING,"inline upload requires an encoding command");
        const uint64_t size=(length+3)&~uint64_t(3);
        auto newBuffer=[&](uint64_t capacity,uint32_t flags) {
            auto buffer=allocateBuffer(d,capacity,flags,metalBufferFlags(flags));
            buffer->inlineUpload=true;
            h->inlineBuffers.push_back(std::make_unique<mine_gfx_buffer>(mine_gfx_buffer{std::move(buffer)}));
            ++d->stats.buffer_creates;
            return h->inlineBuffers.back().get();
        };
        uint64_t offset=0;
        mine_gfx_buffer *page=nullptr;
        // With plain vkCmdBindVertexBuffers, indexed fetches can read to the end
        // of the VkBuffer. Give such inputs their original dedicated range.
        if((indexedVertexInput&&!d->cmdBindVertexRanges)||size>maxPageSize) {
            page=newBuffer(length,usage);
        } else {
            const auto &limits=d->properties.limits;
            uint64_t alignment=4;
            if(usage&MINE_GFX_CONSTANT_BUFFER)alignment=std::max(alignment,limits.minUniformBufferOffsetAlignment);
            if(usage&MINE_GFX_STORAGE_BUFFER)alignment=std::max(alignment,limits.minStorageBufferOffsetAlignment);
            page=h->inlinePage;
            if(page)offset=(h->inlineCursor+alignment-1)&~(alignment-1);
            if(!page||offset+size>page->object->size) {
                const uint64_t nextSize=page?std::min(page->object->size*4,maxPageSize):firstPageSize;
                h->inlinePage=page=newBuffer(std::max(nextSize,size),pageUsage);
                offset=0;
            }
            h->inlineCursor=offset+size;
        }
        auto *target=static_cast<char *>(page->object->mapped)+offset;
        std::memcpy(target,bytes,length);
        if(size!=length&&size<=page->object->capacity-offset)std::memset(target+length,0,size-length);
        *out={page,offset,std::min(size,page->object->size-offset)};
    });
}

extern "C" int mine_gfx_buffer_create(mine_gfx_device *h, uint64_t bytes, uint32_t usage,
                                      mine_gfx_buffer **out, char *diag, size_t cap) {
    if (out) *out = nullptr;
    return guarded(diag, cap, [&] {
        need(h && out && bytes && bytes <= SIZE_MAX, "invalid buffer args");
        auto d = h->object;
        std::lock_guard lock(d->mutex);
        *out = new mine_gfx_buffer{allocateBuffer(d, bytes, usage, metalBufferFlags(usage))};
        d->stats.buffer_creates++;
    });
}
extern "C" void *mine_gfx_buffer_contents(mine_gfx_buffer *b) {
    return b ? b->object->mapped : nullptr;
}
extern "C" void *mine_gfx_buffer_mapping(mine_gfx_buffer *handle, void **base, uint64_t *length) {
    *base = nullptr;
    *length = 0;
    if (!handle || !handle->object->mapped) return nullptr;
    const auto &buffer = *handle->object;
    *base = buffer.heap ? buffer.heap->heap->mapped : buffer.mapped;
    *length = buffer.heap ? buffer.heap->heap->size : buffer.size;
    return buffer.mapped;
}
extern "C" void mine_gfx_buffer_destroy(mine_gfx_buffer *b) {
    delete b;
}
#include "resource_heap_api.inc"
static int createColorTexture(mine_gfx_device *h,uint32_t width,uint32_t height,uint32_t format,
    uint32_t levels,uint32_t layers,uint32_t arrayTexture,uint32_t textureUsage,
    mine_gfx_target **out,char *diag,size_t cap,bool exportable,
    const uint64_t *consumer=nullptr,size_t count=0,HeapImageBinding *binding=nullptr) {
    if (out)
        *out = nullptr;
    return guarded(diag, cap, [&]() {
        const bool renderTarget=textureUsage&MINE_GFX_TEXTURE_RENDER_TARGET;
        const bool shaderWrite=textureUsage&MINE_GFX_TEXTURE_SHADER_WRITE;
        const bool cube=arrayTexture==MINE_GFX_VIEW_CUBE;
        const bool array=arrayTexture==MINE_GFX_VIEW_2D_ARRAY;
        need(h&&(out||(binding&&!binding->heap))&&width&&height&&layers&&arrayTexture<=MINE_GFX_VIEW_CUBE&&
            (!cube||(width==height&&layers==6))&&
            !(textureUsage&~(MINE_GFX_TEXTURE_RENDER_TARGET|MINE_GFX_TEXTURE_SHADER_WRITE))&&
            (layers==1||arrayTexture)&&levels&&levels<=std::bit_width(std::max(width,height)),
            "invalid color texture dimensions");
        need(!shaderWrite||!arrayTexture,"writable color textures require a single-layer 2D image");
        need(!renderTarget||(!array&&defaultColorPass(*h->object,format)),
            "unsupported color attachment type or format");
        VkFormat color=sampledColorFormat(format);
        if(color==VK_FORMAT_UNDEFINED)
            throw Error(MINE_GFX_UNSUPPORTED,"sampled color format unsupported");
        auto d = h->object;
        const auto &limits=d->properties.limits;
        need(width<=limits.maxImageDimension2D&&height<=limits.maxImageDimension2D&&layers<=limits.maxImageArrayLayers&&
            (!renderTarget||(width<=limits.maxFramebufferWidth&&height<=limits.maxFramebufferHeight)),
            "color texture exceeds device limits");
        std::lock_guard lock(d->mutex);
        auto t = std::make_shared<Target>();
        t->owner = d;
        if(binding) binding->lease=&t->heap;
        t->width = width;
        t->height = height;
        t->format = format;
        t->mipLevels=levels;
        t->arrayLength=layers;
        t->arrayTexture=array;
        t->cubeTexture=cube;
        t->sampleable=true;
        t->shaderWritable=shaderWrite;
        t->blittable=!renderTarget||levels>1||shaderWrite||cube;
        const bool presentationFormat=format==70||format==80||format==115;
        bool shared=false;
        if(exportable&&renderTarget&&presentationFormat&&!cube&&!shaderWrite&&levels==1&&d->external) {
            shared=allocateExternalColor(*t,color,consumer,count);
            if(!shared&&consumer) {
                shared=allocateExternalColor(*t,color);
                if(shared) {
                    // Some discrete GPUs cannot rasterize to linear images.
                    // Keep their tiled attachment and copy to a shareable DMA-BUF on demand.
                    auto mirror=std::make_shared<Target>();
                    mirror->owner=d;mirror->width=width;mirror->height=height;mirror->format=format;
                    mirror->blittable=true;
                    if(allocateExternalColor(*mirror,color,consumer,count,true))t->displayMirror=std::move(mirror);
                }
            }
        }
        if(!shared) {
            VkImageUsageFlags usage=VK_IMAGE_USAGE_TRANSFER_SRC_BIT|VK_IMAGE_USAGE_TRANSFER_DST_BIT|VK_IMAGE_USAGE_SAMPLED_BIT;
            if(renderTarget) usage|=VK_IMAGE_USAGE_COLOR_ATTACHMENT_BIT;
            if(shaderWrite) usage|=VK_IMAGE_USAGE_STORAGE_BIT;
            allocateAttachment(*d,t->color,width,height,color,usage,
                VK_IMAGE_ASPECT_COLOR_BIT,VK_SAMPLE_COUNT_1_BIT,levels,layers,array,cube,binding);
            if(binding&&!binding->heap)return;
            t->uploadable=true;
        }
        if(levels>1||cube)allocateMipView(*t,color);
        if(renderTarget) {
            VkRenderPass pass=defaultColorPass(*d,format);
            if(!pass)throw Error(MINE_GFX_UNSUPPORTED,"physical device does not support the render target format");
            allocateAttachment(*d,t->depth,width,height,VK_FORMAT_D32_SFLOAT,
                VK_IMAGE_USAGE_DEPTH_STENCIL_ATTACHMENT_BIT,VK_IMAGE_ASPECT_DEPTH_BIT);
            VkImageView views[]={t->color.view,t->depth.view};
            VkFramebufferCreateInfo ci{VK_STRUCTURE_TYPE_FRAMEBUFFER_CREATE_INFO};
            ci.renderPass=pass;
            ci.attachmentCount=2;
            ci.pAttachments=views;
            ci.width=width;
            ci.height=height;
            ci.layers=1;
            vkcheck(vkCreateFramebuffer(d->device,&ci,nullptr,&t->framebuffer),"vkCreateFramebuffer");
        }
        *out = new mine_gfx_target{std::move(t)};
        d->stats.target_creates++;
    });
}
extern "C" int mine_gfx_target_create_format(mine_gfx_device *h,uint32_t width,uint32_t height,uint32_t format,
    mine_gfx_target **out,char *diag,size_t cap) {
    return createColorTexture(h,width,height,format,1,1,0,MINE_GFX_TEXTURE_RENDER_TARGET,out,diag,cap,true);
}
extern "C" int mine_gfx_target_create_for_display(mine_gfx_device *h,uint32_t width,uint32_t height,uint32_t format,
    uint32_t major,uint32_t minor,const uint64_t *modifiers,size_t count,mine_gfx_target **out,char *diag,size_t cap) {
    if(!h||!h->object->drm.hasRender||!major||!count||!modifiers||!h->object->foreignQueues||
       (h->object->drm.renderMajor==major&&h->object->drm.renderMinor==minor))
        return mine_gfx_target_create_format(h,width,height,format,out,diag,cap);
    return createColorTexture(h,width,height,format,1,1,0,MINE_GFX_TEXTURE_RENDER_TARGET,
                              out,diag,cap,true,modifiers,count);
}
extern "C" int mine_gfx_target_create(mine_gfx_device *h,uint32_t w,uint32_t ht,mine_gfx_target **out,char *d,size_t c) {return mine_gfx_target_create_format(h,w,ht,70,out,d,c);}
extern "C" int mine_gfx_target_upload(mine_gfx_target *handle,const void *bytes,size_t row,size_t length,
    char *diag,size_t capacity) {
    return guarded(diag,capacity,[&]{
        need(handle&&bytes,"missing packed color upload");
        auto target=handle->object;
        std::lock_guard lock(target->owner->mutex);
        if(!target->framebuffer||!target->uploadable)
            throw Error(MINE_GFX_UNSUPPORTED,"packed target cannot receive CPU pixels");
        const size_t packedRow=size_t(target->width)*colorPixelBytes(target->format);
        need(row>=packedRow&&length/row>=target->height,"invalid packed color upload extent");
        auto upload=allocateBuffer(target->owner,packedRow*target->height,0,VK_BUFFER_USAGE_TRANSFER_SRC_BIT);
        auto *destination=static_cast<uint8_t *>(upload->mapped);
        auto *source=static_cast<const uint8_t *>(bytes);
        for(uint32_t y=0;y<target->height;++y)
            std::memcpy(destination+y*packedRow,source+y*row,packedRow);
        target->pendingUpload=std::move(upload);
    });
}
extern "C" int mine_gfx_sampled_texture_create(mine_gfx_device *handle,uint32_t width,uint32_t height,
    uint32_t format,mine_gfx_target **out,char *diag,size_t cap) {
    return createColorTexture(handle,width,height,format,1,1,0,0,out,diag,cap,false);
}
extern "C" int mine_gfx_mip_texture_create(mine_gfx_device *h,uint32_t width,uint32_t height,uint32_t format,
    uint32_t levels,uint32_t layers,uint32_t arrayTexture,uint32_t usage,mine_gfx_target **out,char *diag,size_t cap) {
    return createColorTexture(h,width,height,format,levels,layers,arrayTexture,usage,out,diag,cap,false);
}
extern "C" int mine_gfx_depth_format_supported(const mine_gfx_device *device,uint32_t format) {
    return device && supportsDepthFormat(*device->object,format);
}
extern "C" int mine_gfx_sample_count_supported(const mine_gfx_device *device,uint32_t samples) {
    return device&&supportsSampleCount(*device->object,samples);
}
static int createAttachmentTarget(mine_gfx_device *handle,uint32_t width,uint32_t height,
    uint32_t format,uint32_t samples,mine_gfx_target **out,char *diag,size_t cap,HeapImageBinding *binding=nullptr) {
    if(out)*out=nullptr;
    return guarded(diag,cap,[&]{
        need(handle&&(out||(binding&&!binding->heap))&&width&&height&&samples,"invalid attachment texture arguments");
        auto d=handle->object;
        const bool color=defaultColorPass(*d,format)!=VK_NULL_HANDLE;
        if(!supportsSampleCount(*d,samples)||(!color&&!supportsDepthFormat(*d,format)))
            throw Error(MINE_GFX_UNSUPPORTED,"attachment format or sample count unsupported");
        need(width<=d->properties.limits.maxImageDimension2D&&height<=d->properties.limits.maxImageDimension2D,
             "attachment exceeds device limits");
        std::lock_guard lock(d->mutex);
        auto target=std::make_shared<Target>();
        target->owner=d;
        if(binding) binding->lease=&target->heap;
        target->width=width;
        target->height=height;
        target->format=format;
        target->samples=static_cast<VkSampleCountFlagBits>(samples);
        if(color) {
            allocateAttachment(*d,target->color,width,height,sampledColorFormat(format),
                VK_IMAGE_USAGE_COLOR_ATTACHMENT_BIT,VK_IMAGE_ASPECT_COLOR_BIT,target->samples,1,1,false,false,binding);
        } else {
            auto usage=VkImageUsageFlags(VK_IMAGE_USAGE_DEPTH_STENCIL_ATTACHMENT_BIT);
            if (format==MINE_GFX_DEPTH32_FLOAT && samples==1 &&
                (optimalFormatFeatures(*d,VK_FORMAT_D32_SFLOAT)&VK_FORMAT_FEATURE_SAMPLED_IMAGE_BIT)) {
                usage|=VK_IMAGE_USAGE_SAMPLED_BIT;
                target->sampleable=true;
            }
            allocateAttachment(*d,target->depth,width,height,depthFormat(format),
                usage,depthAspects(format),target->samples,1,1,false,false,binding);
        }
        if(binding&&!binding->heap)return;
        *out=new mine_gfx_target{std::move(target)};
        d->stats.target_creates++;
    });
}
extern "C" int mine_gfx_multisample_target_create(mine_gfx_device *handle,uint32_t width,uint32_t height,
    uint32_t format,uint32_t samples,mine_gfx_target **out,char *diag,size_t cap) {
    if(samples<=1) {
        if(out)*out=nullptr;
        return guarded(diag,cap,[]{need(false,"invalid multisample texture arguments");});
    }
    return createAttachmentTarget(handle,width,height,format,samples,out,diag,cap);
}
extern "C" int mine_gfx_depth_target_create(mine_gfx_device *handle,uint32_t width,uint32_t height,
    uint32_t format,mine_gfx_target **out,char *diag,size_t cap) {
    if(depthFormat(format)==VK_FORMAT_UNDEFINED) {
        if(out)*out=nullptr;
        return guarded(diag,cap,[]{throw Error(MINE_GFX_UNSUPPORTED,"depth attachment format unsupported");});
    }
    return createAttachmentTarget(handle,width,height,format,1,out,diag,cap);
}
static int heapTexture(mine_gfx_device *device,const mine_gfx_heap_texture &desc,HeapImageBinding &binding,
                       mine_gfx_target **out,char *diag,size_t cap) {
    if(depthFormat(desc.format)!=VK_FORMAT_UNDEFINED || desc.samples!=1) {
        if(desc.shape!=MINE_GFX_VIEW_2D || desc.layers!=1 || desc.levels!=1 ||
           desc.usage!=MINE_GFX_TEXTURE_RENDER_TARGET || (binding.heap&&!binding.heap->deviceLocal))
            return guarded(diag,cap,[]{need(false,"invalid Metal heap attachment descriptor");});
        return createAttachmentTarget(device,desc.width,desc.height,desc.format,desc.samples,out,diag,cap,&binding);
    }
    return createColorTexture(device,desc.width,desc.height,desc.format,desc.levels,desc.layers,
                              desc.shape,desc.usage,out,diag,cap,false,nullptr,0,&binding);
}
extern "C" int mine_gfx_heap_texture_size(mine_gfx_device *device,const mine_gfx_heap_texture *desc,
                                          mine_gfx_heap_size *out,char *diag,size_t cap) {
    if(out)*out={};
    if(!device||!desc||!out)
        return guarded(diag,cap,[]{need(false,"invalid Metal heap texture size query");});
    HeapImageBinding binding{{},nullptr,0,out};
    return heapTexture(device,*desc,binding,nullptr,diag,cap);
}
extern "C" int mine_gfx_heap_texture_create(mine_gfx_heap *heap,const mine_gfx_heap_texture *desc,
    uint64_t *offset,mine_gfx_heap_size *size,mine_gfx_target **out,char *diag,size_t cap) {
    if(out)*out=nullptr;
    if(!heap||!desc||!offset||!size||!out)
        return guarded(diag,cap,[]{need(false,"invalid Metal heap texture creation");});
    mine_gfx_device device{heap->object->owner};
    HeapImageBinding binding{heap->object,nullptr,*offset,size};
    const auto status=heapTexture(&device,*desc,binding,out,diag,cap);
    if(!status)*offset=(*out)->object->heap->offset;
    return status;
}
extern "C" void mine_gfx_target_destroy(mine_gfx_target *t) {
    delete t;
}
static void makePipeline(mine_gfx_device *handle,const Module &vertex,const Module &fragment,
                         const mine_gfx_pipeline_options &options,const mine_gfx_vertex_attribute *attributes,
                         mine_gfx_pipeline **out,const mine_gfx_archive_use *archiveUse = nullptr) {
    auto device=handle->object;
    std::lock_guard lock(device->mutex);
    auto key=keyFor(vertex,fragment,options,attributes);
    auto archive=selectArchive(*device,archiveUse,'R',key);
    auto hit=device->codes.find(key);
    std::shared_ptr<Code> code;
    if (hit!=device->codes.end()) {
        code=hit->second;
        if (archive.add) {
            auto compiled=createTopologyPipeline(*device,*code,defaultTopology(*code),archive);
            vkDestroyPipeline(device->device,compiled,nullptr);
            device->pipelineCreates.fetch_add(1,std::memory_order_relaxed);
        }
        device->pipelineHits.fetch_add(1,std::memory_order_relaxed);
    } else {
        code=createCode(*device,vertex,fragment,options,attributes,archive);
        device->codes.emplace(std::move(key),code);
        device->pipelineCreates.fetch_add(1,std::memory_order_relaxed);
    }
    archive.record();
    *out=new mine_gfx_pipeline{device,std::move(code)};
}
extern "C" int mine_gfx_pipeline_create(mine_gfx_device *h,const mine_msl_module *vertex,
                                        const mine_msl_module *fragment,const mine_gfx_pipeline_options *o,
                                        const mine_gfx_vertex_attribute *a,mine_gfx_pipeline **out,
                                        char *diag,size_t cap) {
    return mine_gfx_pipeline_create_with_archive(h,vertex,fragment,o,a,nullptr,out,diag,cap);
}
extern "C" int mine_gfx_pipeline_create_with_archive(mine_gfx_device *h,const mine_msl_module *vertex,
    const mine_msl_module *fragment,const mine_gfx_pipeline_options *o,const mine_gfx_vertex_attribute *a,
    const mine_gfx_archive_use *archive,mine_gfx_pipeline **out,char *diag,size_t cap) {
    if (out) *out=nullptr;
    return guarded(diag,cap,[&] {
        need(h&&o&&(a||!o->attribute_count)&&out&&o->attribute_count<=128,"invalid pipeline args");
        auto vertexCode=copyModule(vertex,MINE_MSL_VERTEX);
        Module fragmentCode{};
        if(!(o->reserved[2]&MINE_GFX_RASTER_DISCARD)){
            fragmentCode=copyModule(fragment,MINE_MSL_FRAGMENT);
            linkVaryings(vertex,fragment,fragmentCode);
        }
        makePipeline(h,vertexCode,fragmentCode,*o,a,out,archive);
    });
}
extern "C" int mine_gfx_pipeline_create_air(mine_gfx_device *h,const mine_air_render_pair *pair,
                                            const mine_gfx_pipeline_options *o,mine_gfx_pipeline **out,
                                            char *diag,size_t cap) {
    if (out) *out=nullptr;
    return guarded(diag,cap,[&] {
        need(h&&o&&pair&&out&&!o->attribute_count&&!o->vertex_stride,"invalid AIR vertex-pulling pipeline args");
        auto fragment=(o->reserved[2]&MINE_GFX_RASTER_DISCARD) ? Module{} : copyAirStage(pair,MINE_MSL_FRAGMENT);
        makePipeline(h,copyAirStage(pair,MINE_MSL_VERTEX),fragment,*o,nullptr,out);
    });
}
extern "C" int mine_gfx_pipeline_create_air_attributes(mine_gfx_device *h,const mine_air_render_pair *pair,
        const mine_gfx_pipeline_options *o,const mine_gfx_vertex_attribute *attributes,
        mine_gfx_pipeline **out,char *diag,size_t cap) {
    return mine_gfx_pipeline_create_air_with_archive(h,pair,o,attributes,nullptr,out,diag,cap);
}
extern "C" int mine_gfx_pipeline_create_air_with_archive(mine_gfx_device *h,const mine_air_render_pair *pair,
    const mine_gfx_pipeline_options *o,const mine_gfx_vertex_attribute *attributes,
    const mine_gfx_archive_use *archive,mine_gfx_pipeline **out,char *diag,size_t cap) {
    if (out) *out=nullptr;
    return guarded(diag,cap,[&] {
        need(h&&o&&pair&&out&&(attributes||!o->attribute_count)&&o->attribute_count<=128,
             "invalid AIR graphics pipeline attributes");
        auto fragment=(o->reserved[2]&MINE_GFX_RASTER_DISCARD) ? Module{} : copyAirStage(pair,MINE_MSL_FRAGMENT);
        makePipeline(h,copyAirStage(pair,MINE_MSL_VERTEX),fragment,*o,attributes,out,archive);
    });
}
extern "C" int mine_gfx_pipeline_create_stages(mine_gfx_device *device,const mine_air_render_stage *vs,
    const mine_air_render_stage *fs,const mine_gfx_pipeline_options *options,
    const mine_gfx_vertex_attribute *attributes,mine_gfx_pipeline **out,char *diag,size_t cap) {
    if (out) *out=nullptr;
    return guarded(diag,cap,[&] {
        need(device && vs && options && out && (fs||(options->reserved[2]&MINE_GFX_RASTER_DISCARD)) &&
             (attributes||!options->attribute_count) &&
             options->attribute_count<=128,"invalid fixed-attribute graphics stage arguments");
        auto vertex=copyStage(vs->words,vs->word_count,vs->entry,vs->resources,vs->resource_count,MINE_MSL_VERTEX);
        Module fragment{};
        if(!(options->reserved[2]&MINE_GFX_RASTER_DISCARD))
            fragment=copyStage(fs->words,fs->word_count,fs->entry,fs->resources,fs->resource_count,MINE_MSL_FRAGMENT);
        makePipeline(device,vertex,fragment,*options,attributes,out);
    });
}
extern "C" uint32_t mine_gfx_pipeline_shader_vertex_streams(const mine_gfx_pipeline *p) {
    uint32_t slots=0;
    if (p) for (const auto &stream:p->object->streams)
        if (stream.shaderFetch) slots|=1u<<stream.index;
    return slots;
}
extern "C" void mine_gfx_pipeline_destroy(mine_gfx_pipeline *p) {
    delete p;
}
static VkSamplerAddressMode renderSamplerMode(uint32_t value) {
    switch(value) {
        case 0:return VK_SAMPLER_ADDRESS_MODE_CLAMP_TO_EDGE;
        case 2:return VK_SAMPLER_ADDRESS_MODE_REPEAT;
        case 3:return VK_SAMPLER_ADDRESS_MODE_MIRRORED_REPEAT;
        case 4:return VK_SAMPLER_ADDRESS_MODE_CLAMP_TO_BORDER;
        default:throw Error(MINE_GFX_UNSUPPORTED,"unsupported Metal sampler address mode");
    }
}
extern "C" int mine_gfx_sampler_create(mine_gfx_device *h,const mine_gfx_sampler_options *o,
        mine_gfx_sampler **out,char *diag,size_t cap) {
    return mine_gfx_sampler_create_filtered(h,o,0,1,out,diag,cap);
}
extern "C" int mine_gfx_sampler_create_filtered(mine_gfx_device *h,const mine_gfx_sampler_options *o,
        uint32_t mipFilter,uint32_t maxAnisotropy,mine_gfx_sampler **out,char *diag,size_t cap) {
    if (out) *out=nullptr;
    return guarded(diag,cap,[&] {
        need(h&&o&&out&&o->min_filter<=1&&o->mag_filter<=1&&mipFilter<=2&&maxAnisotropy>=1&&maxAnisotropy<=16,
             "invalid render sampler options");
        auto d=h->object;
        if (maxAnisotropy>1&&(!d->coreFeatures.samplerAnisotropy||maxAnisotropy>d->properties.limits.maxSamplerAnisotropy))
            throw Error(MINE_GFX_UNSUPPORTED,"requested sampler anisotropy unavailable on this GPU");
        std::lock_guard lock(d->mutex);
        auto sampler=std::make_shared<Sampler>();
        sampler->owner=d;
        sampler->linear=o->min_filter||o->mag_filter||mipFilter==2;
        VkSamplerCreateInfo create{VK_STRUCTURE_TYPE_SAMPLER_CREATE_INFO};
        create.minFilter=o->min_filter?VK_FILTER_LINEAR:VK_FILTER_NEAREST;
        create.magFilter=o->mag_filter?VK_FILTER_LINEAR:VK_FILTER_NEAREST;
        create.mipmapMode=mipFilter==2?VK_SAMPLER_MIPMAP_MODE_LINEAR:VK_SAMPLER_MIPMAP_MODE_NEAREST;
        // A fractional cap selects mip zero and retains the min/mag distinction.
        create.maxLod=mipFilter?VK_LOD_CLAMP_NONE:0.25f;
        create.anisotropyEnable=maxAnisotropy>1;
        create.maxAnisotropy=float(maxAnisotropy);
        create.addressModeU=renderSamplerMode(o->address_s);
        create.addressModeV=renderSamplerMode(o->address_t);
        create.addressModeW=renderSamplerMode(o->address_r);
        create.borderColor=VK_BORDER_COLOR_FLOAT_TRANSPARENT_BLACK;
        vkcheck(vkCreateSampler(d->device,&create,nullptr,&sampler->value),"render texture sampler");
        *out=new mine_gfx_sampler{std::move(sampler)};
    });
}
extern "C" void mine_gfx_sampler_destroy(mine_gfx_sampler *sampler) { delete sampler; }

struct RenderBindingKey {
    const void *resource;
    uint64_t offset, size;
    uint32_t slot, stage;
    bool operator==(const RenderBindingKey &) const = default;
};
struct RenderGroupCache {
    std::weak_ptr<Group> group;
    const Code *code = nullptr;
    std::array<size_t, 3> counts{};
    std::vector<RenderBindingKey> bindings;
};
static RenderGroupCache *renderGroupCache(const mine_gfx_buffer_binding *buffers, size_t count) {
    // Each inline upload gets its own byte range. Skip the cache for these
    // descriptors so changing constant data uses the original recording path.
    for (size_t i = 0; i < count; ++i)
        if (buffers[i].buffer && buffers[i].buffer->object->inlineUpload)
            return nullptr;
    thread_local RenderGroupCache cache;
    return &cache;
}
static RenderBindingKey renderBindingKey(const mine_gfx_buffer_binding &b) {
    return {b.buffer ? b.buffer->object.get() : nullptr, b.offset, b.size, b.binding, b.stage};
}
static RenderBindingKey renderBindingKey(const mine_gfx_render_sampler &s) {
    return {s.sampler ? s.sampler->object.get() : nullptr, 0, 0, s.index, s.reserved};
}
static RenderBindingKey renderBindingKey(const mine_gfx_render_texture &t) {
    return {t.target ? t.target->object.get() : nullptr, 0, 0, t.index, t.reserved};
}
static bool equivalentRenderBindings(const RenderGroupCache &cache, const Code *code,
        const mine_gfx_buffer_binding *buffers, size_t bufferCount,
        const mine_gfx_render_texture *textures, size_t textureCount,
        const mine_gfx_render_sampler *samplers, size_t samplerCount) {
    if (cache.code != code || cache.counts != std::array{bufferCount, samplerCount, textureCount})
        return false;
    auto binding = cache.bindings.begin();
    for (size_t i = 0; i < bufferCount; ++i, ++binding)
        if (*binding != renderBindingKey(buffers[i]))
            return false;
    for (size_t i = 0; i < samplerCount; ++i, ++binding)
        if (*binding != renderBindingKey(samplers[i]))
            return false;
    for (size_t i = 0; i < textureCount; ++i, ++binding)
        if (*binding != renderBindingKey(textures[i]))
            return false;
    return true;
}

extern "C" int mine_gfx_group_create_render(mine_gfx_pipeline *p,const mine_gfx_buffer_binding *b,
        size_t count,const mine_gfx_render_texture *textures,size_t textureCount,
        const mine_gfx_render_sampler *samplers,size_t samplerCount,mine_gfx_group **out,char *diag,size_t cap) {
    if (out)
        *out = nullptr;
    return guarded(diag, cap, [&]() {
        constexpr size_t maxBuffers = 93, maxTextures = 256, maxSamplers = 32;
        need(p&&out&&(!count||b)&&(!textureCount||textures)&&(!samplerCount||samplers) &&
             count<=maxBuffers&&textureCount<=maxTextures&&samplerCount<=maxSamplers,"invalid graphics group args");
        // Descriptor sets are never changed after publication. Consecutive
        // draws on this thread can share bindings while a command owns them.
        auto *cache = renderGroupCache(b, count);
        if (cache && equivalentRenderBindings(*cache, p->object.get(), b, count, textures, textureCount,
                                             samplers, samplerCount)) {
            if (auto found = cache->group.lock()) {
                *out = new mine_gfx_group{std::move(found)};
                return;
            }
        }
        const size_t total = count + textureCount + samplerCount;
        if (cache) cache->bindings.reserve(total);
        auto d = p->owner;
        // Reflection and ordinary views are immutable. Each group exclusively
        // owns its borrowed descriptor pool until the last reference retires.
        auto code = p->object;
        need(total==code->slots.size(),"graphics resource binding count mismatch");
        auto g = std::make_shared<Group>();
        g->owner = d;
        g->code = code;
        std::bitset<maxBuffers+maxTextures+maxSamplers> seen;
        auto markSlot = [&](auto slot) {
            if (slot == code->slots.end()) return false;
            const auto index = size_t(slot-code->slots.begin());
            if (seen[index]) return false;
            seen.set(index);
            return true;
        };
        std::vector<VkDescriptorBufferInfo> infos(count);
        std::vector<VkWriteDescriptorSet> writes(total);
        std::vector<VkDescriptorImageInfo> images(textureCount+samplerCount);
        uint32_t uniformCount=0,storageCount=0;
        for (size_t i = 0; i < count; i++) {
            need((b[i].stage == 0 || b[i].stage == 4) && b[i].buffer,
                 "invalid binding stage/buffer");
            unsigned set = b[i].stage == 0 ? 0 : 1;
            auto resource = b[i].buffer->object;
            auto slot=std::find_if(code->slots.begin(),code->slots.end(),[&](const Slot &s) {
                return s.set==set&&s.binding==b[i].binding;
            });
            need(slot!=code->slots.end() && resource->owner==d &&
                 (slot->descriptor==VK_DESCRIPTOR_TYPE_UNIFORM_BUFFER ||
                  slot->descriptor==VK_DESCRIPTOR_TYPE_STORAGE_BUFFER),"foreign or unknown graphics buffer binding");
            need(markSlot(slot),"duplicate stage binding");
            const bool storage=slot->descriptor==VK_DESCRIPTOR_TYPE_STORAGE_BUFFER;
            const bool device=storage && slot->wordRange;
            auto &limits=d->properties.limits;
            uint64_t maxRange=storage?limits.maxStorageBufferRange:limits.maxUniformBufferRange;
            uint64_t alignment=storage?limits.minStorageBufferOffsetAlignment:limits.minUniformBufferOffsetAlignment;
            need((resource->usage&(storage?MINE_GFX_STORAGE_BUFFER:MINE_GFX_CONSTANT_BUFFER)) &&
                 b[i].size>=slot->bytes && b[i].size<=maxRange && b[i].offset<=resource->size &&
                 b[i].size<=resource->size-b[i].offset &&
                 (device ? !slot->wordAligned || b[i].offset%4==0 : b[i].offset%alignment==0),
                 "graphics buffer usage/range/alignment invalid");
            uint64_t offset=b[i].offset,range=b[i].size;
            if (device) {
                // Keep the original GPU allocation and account for Metal's
                // byte offset in the shader's addressing.
                const uint64_t bias=offset%std::max<uint64_t>(alignment,4);
                need(bias<=UINT8_MAX,"Vulkan storage buffer alignment exceeds the AIR offset table");
                offset-=bias;
                range=(range+bias+3)&~uint64_t(3);
                g->deviceOffsets[set][slot->binding/4]|=uint32_t(bias)<<((slot->binding%4)*8);
            } else if (slot->wordRange) range=std::max(range,(uint64_t(slot->bytes)+3)&~uint64_t(3));
            if (slot->wordRange)
                need(range<=maxRange && offset<=resource->capacity && range<=resource->capacity-offset,
                     "graphics shader word extends beyond its buffer");
            if (storage) {
                storageCount++;
                if (slot->writable && (resource->mapped || resource->hostMemory))
                    g->hostWrites|=set?VK_PIPELINE_STAGE_FRAGMENT_SHADER_BIT:VK_PIPELINE_STAGE_VERTEX_SHADER_BIT;
                if (slot->vertexPull) {
                    g->vertexCount = std::min(g->vertexCount, b[i].size / slot->bytes);
                    if (b[i].binding == 0) {
                        g->vertexStore = resource.get();
                        g->vertexOffset = b[i].offset;
                    }
                }
            } else uniformCount++;
            g->buffers.push_back(resource);
            infos[i] = {resource->buffer, offset, range};
            writes[i].sType = VK_STRUCTURE_TYPE_WRITE_DESCRIPTOR_SET;
            writes[i].dstBinding = b[i].binding;
            writes[i].descriptorCount = 1;
            writes[i].descriptorType=slot->descriptor;
            writes[i].pBufferInfo = &infos[i];
        }
        auto writeSampled=[&](size_t i,unsigned set,uint32_t binding,VkDescriptorType type,
                              VkDescriptorImageInfo info,uint32_t sampledKind=0) {
            const auto slot=std::find_if(code->slots.begin(),code->slots.end(),[&](const Slot &candidate) {
                return candidate.set==set && candidate.binding==binding && candidate.descriptor==type;
            });
            need(markSlot(slot),"invalid or duplicate graphics sampled binding");
            need(slot->sampledKind==sampledKind,"graphics texture view shape differs from its shader declaration");
            images[i]=info;
            auto &write=writes[count+i];
            write.sType=VK_STRUCTURE_TYPE_WRITE_DESCRIPTOR_SET;
            write.dstBinding=binding;
            write.descriptorCount=1;
            write.descriptorType=type;
            write.pImageInfo=&images[i];
        };
        auto linear=code->constexprLinear;
        for (size_t i=0;i<samplerCount;i++) {
            const auto &binding=samplers[i];
            need(binding.reserved<=MINE_GFX_RENDER_VERTEX_RESOURCE&&binding.index<16&&
                 binding.sampler&&binding.sampler->object->owner==d,
                 "invalid or foreign render sampler");
            auto sampler=binding.sampler->object;
            const unsigned set = binding.reserved ? 0 : 1;
            linear[set] |= sampler->linear;
            const auto base = set ? MINE_MSL_FRAGMENT_SAMPLER_BASE : MINE_MSL_VERTEX_SAMPLER_BASE;
            writeSampled(textureCount+i,set,base+binding.index,
                         VK_DESCRIPTOR_TYPE_SAMPLER,{sampler->value,VK_NULL_HANDLE,VK_IMAGE_LAYOUT_UNDEFINED});
            g->samplers.push_back(std::move(sampler));
        }
        for (size_t i=0;i<textureCount;i++) {
            const auto &binding=textures[i];
            need(binding.reserved<=MINE_GFX_RENDER_VERTEX_RESOURCE&&binding.index<128&&
                 binding.target&&binding.target->object->owner==d,
                 "invalid or foreign render texture");
            auto texture=binding.target->object;
            need(texture->sampleable,"image has no sampled usage");
            bool video=texture->videoFrame.opaque||bool(texture->importedVideo);
            if(!video && !texture->blittable && !texture->framebuffer)requireComputeImage(*texture);
            auto format=sampledColorFormat(texture->format);
            if(format==VK_FORMAT_UNDEFINED)format=texture->half?VK_FORMAT_R16G16B16A16_SFLOAT:VK_FORMAT_R32G32B32A32_SFLOAT;
            VkFormatFeatureFlags features=VK_FORMAT_FEATURE_SAMPLED_IMAGE_BIT;
            const unsigned set = binding.reserved ? 0 : 1;
            if(linear[set])features|=VK_FORMAT_FEATURE_SAMPLED_IMAGE_FILTER_LINEAR_BIT;
            auto supported=texture->importedVideo?texture->importedSamplingFeatures:optimalFormatFeatures(*d,format);
            if((supported&features)!=features)
                throw Error(MINE_GFX_UNSUPPORTED,"image format does not support render sampling/filter");
            auto view=video ? texture->computeView : texture->sampledView();
            if(!view) {
                std::lock_guard lock(d->mutex);
                view=computeView(*texture);
            }
            const auto base = set ? MINE_MSL_FRAGMENT_TEXTURE_BASE : MINE_MSL_VERTEX_TEXTURE_BASE;
            writeSampled(i,set,base+binding.index,VK_DESCRIPTOR_TYPE_SAMPLED_IMAGE,
                         {VK_NULL_HANDLE,view,VK_IMAGE_LAYOUT_SHADER_READ_ONLY_OPTIMAL},
                         texture->cubeTexture?MINE_MSL_SAMPLED_IMAGE_CUBE:
                         texture->arrayTexture?MINE_MSL_SAMPLED_IMAGE_2D_ARRAY:MINE_MSL_SAMPLED_IMAGE_2D);
            g->textures.push_back({std::move(texture),set ? VK_PIPELINE_STAGE_FRAGMENT_SHADER_BIT
                                                         : VK_PIPELINE_STAGE_VERTEX_SHADER_BIT});
        }
        const uint32_t totalSamplers = uint32_t(samplerCount) + code->constexprSamplerCount;
        const Device::DescriptorPoolKey wantKey{uniformCount, storageCount, uint32_t(textureCount), totalSamplers};
        {
            std::lock_guard lock(d->descriptorPoolMutex);
            for (size_t i = d->idleDescriptorPools.size(); i > 0; --i) {
                const auto &cand = d->idleDescriptorPools[i - 1];
                if (cand.key.uniformCount >= wantKey.uniformCount &&
                    cand.key.storageCount >= wantKey.storageCount &&
                    cand.key.textureCount >= wantKey.textureCount &&
                    cand.key.samplerCount >= wantKey.samplerCount) {
                    g->pool = cand.pool;
                    g->poolKey = cand.key;
                    d->idleDescriptorPools[i - 1] = d->idleDescriptorPools.back();
                    d->idleDescriptorPools.pop_back();
                    break;
                }
            }
        }
        if (!g->pool) {
            std::vector<VkDescriptorPoolSize> sizes;
            if (uniformCount) sizes.push_back({VK_DESCRIPTOR_TYPE_UNIFORM_BUFFER,uniformCount});
            if (storageCount) sizes.push_back({VK_DESCRIPTOR_TYPE_STORAGE_BUFFER,storageCount});
            if (textureCount) sizes.push_back({VK_DESCRIPTOR_TYPE_SAMPLED_IMAGE,uint32_t(textureCount)});
            if(totalSamplers)
                sizes.push_back({VK_DESCRIPTOR_TYPE_SAMPLER,totalSamplers});
            VkDescriptorPoolCreateInfo pool{VK_STRUCTURE_TYPE_DESCRIPTOR_POOL_CREATE_INFO};
            pool.maxSets=2;
            pool.poolSizeCount=sizes.size();
            pool.pPoolSizes=sizes.data();
            vkcheck(vkCreateDescriptorPool(d->device, &pool, nullptr, &g->pool),
                    "vkCreateDescriptorPool");
            g->poolKey = wantKey;
        }
        VkDescriptorSetAllocateInfo alloc{VK_STRUCTURE_TYPE_DESCRIPTOR_SET_ALLOCATE_INFO};
        alloc.descriptorPool = g->pool;
        alloc.descriptorSetCount = 2;
        alloc.pSetLayouts = code->sets.data();
        vkcheck(vkAllocateDescriptorSets(d->device, &alloc, g->sets.data()),
                "vkAllocateDescriptorSets");
        for (size_t i = 0; i < count; i++)
            writes[i].dstSet = g->sets[b[i].stage == 0 ? 0 : 1];
        for (size_t i=0;i<textureCount;i++) writes[count+i].dstSet=g->sets[textures[i].reserved ? 0 : 1];
        for (size_t i=0;i<samplerCount;i++) writes[count+textureCount+i].dstSet=g->sets[samplers[i].reserved ? 0 : 1];
        vkUpdateDescriptorSets(d->device, total, writes.data(), 0, nullptr);
        *out = new mine_gfx_group{g};
        if (cache) {
            cache->bindings.clear();
            for (size_t i = 0; i < count; ++i)
                cache->bindings.push_back(renderBindingKey(b[i]));
            for (size_t i = 0; i < samplerCount; ++i)
                cache->bindings.push_back(renderBindingKey(samplers[i]));
            for (size_t i = 0; i < textureCount; ++i)
                cache->bindings.push_back(renderBindingKey(textures[i]));
            cache->code = code.get();
            cache->counts = {count, samplerCount, textureCount};
            cache->group = g;
        }
        d->groupCreates.fetch_add(1,std::memory_order_relaxed);
    });
}
extern "C" int mine_gfx_group_create(mine_gfx_pipeline *p,const mine_gfx_buffer_binding *b,size_t count,
        mine_gfx_group **out,char *diag,size_t cap) {
    return mine_gfx_group_create_render(p,b,count,nullptr,0,nullptr,0,out,diag,cap);
}
extern "C" void mine_gfx_group_destroy(mine_gfx_group *g) {
    delete g;
}
extern "C" int mine_gfx_command_create(mine_gfx_device *h, mine_gfx_target *t,
                                       const mine_gfx_pass_options *o, mine_gfx_command **out,
                                       char *diag, size_t cap) {
    return mine_gfx_command_create_with_depth(h,t,nullptr,o,nullptr,out,diag,cap);
}
extern "C" int mine_gfx_command_create_with_depth(mine_gfx_device *h,mine_gfx_target *t,
    mine_gfx_target *depth,const mine_gfx_pass_options *o,const mine_gfx_depth_pass *actions,
    mine_gfx_command **out,char *diag,size_t cap) {
    return mine_gfx_command_create_render(h,t,depth,0,0,o,actions,out,diag,cap);
}
extern "C" int mine_gfx_command_create_render(mine_gfx_device *h,mine_gfx_target *t,mine_gfx_target *depth,
    uint32_t width,uint32_t height,const mine_gfx_pass_options *o,const mine_gfx_depth_pass *actions,
    mine_gfx_command **out,char *diag,size_t cap) {
    return mine_gfx_command_create_render_resolve(h,t,depth,nullptr,width,height,o,actions,out,diag,cap);
}
extern "C" int mine_gfx_command_create_render_resolve(mine_gfx_device *h,mine_gfx_target *t,mine_gfx_target *depth,
    mine_gfx_target *resolve,uint32_t width,uint32_t height,const mine_gfx_pass_options *o,
    const mine_gfx_depth_pass *actions,mine_gfx_command **out,char *diag,size_t cap) {
    if (out)
        *out = nullptr;
    return guarded(diag, cap, [&]() {
        constexpr uint32_t readback=uint32_t(MINE_GFX_READBACK);
        need(h && o && out && o->struct_size == sizeof(*o) &&
                 !(o->flags & ~(readback|colorActions)) &&
                 (!o->reserved || (!t&&!depth) || (t&&t->object->cubeTexture&&o->reserved<6&&!resolve)) &&
                 (t || (!o->flags&&!resolve)) &&
                 (o->flags&(MINE_GFX_COLOR_LOAD|MINE_GFX_COLOR_LOAD_DONT_CARE))!=
                    (MINE_GFX_COLOR_LOAD|MINE_GFX_COLOR_LOAD_DONT_CARE) &&
                 (resolve||(o->flags&(readback|MINE_GFX_COLOR_STORE_DONT_CARE))!=
                    (readback|MINE_GFX_COLOR_STORE_DONT_CARE)),
             "invalid command/pass args");
        for (auto v : o->clear_color)
            need(std::isfinite(v), "nonfinite clear color");
        need(std::isfinite(o->clear_depth) && o->clear_depth >= 0 && o->clear_depth <= 1,
             "invalid clear depth");
        auto d = h->object;
        std::lock_guard lock(d->mutex);
        auto c = std::make_shared<Command>();
        c->owner = d;
        c->options = *o;
        const uint32_t samples=t ? uint32_t(t->object->samples) :
            depth ? uint32_t(depth->object->samples) : (o->reserved ?: 1);
        need(supportsSampleCount(*d,samples)&&((t||depth)||
            hasSampleCount(d->properties.limits.framebufferNoAttachmentsSampleCounts,samples)),
            "unsupported render pass sample count");
        c->samples=static_cast<VkSampleCountFlagBits>(samples);
        const bool inlineResolve=resolve&&samples>1;
        uint32_t maxWidth=d->properties.limits.maxFramebufferWidth,maxHeight=d->properties.limits.maxFramebufferHeight;
        VkImageView views[3]{};
        uint32_t viewCount=0;
        if(t) {
            c->target=t->object;
            auto &target=*c->target;
            need(target.owner==d&&target.isColorAttachment(),"incompatible packed render target");
            maxWidth=std::min(maxWidth,target.width);
            maxHeight=std::min(maxHeight,target.height);
            VkImageView colorView=target.color.view;
            if(o->reserved) {
                auto &face=target.cubeFaceViews.at(o->reserved-1);
                if(!face) {
                    VkImageViewCreateInfo info{VK_STRUCTURE_TYPE_IMAGE_VIEW_CREATE_INFO};
                    info.image=target.color.image;
                    info.format=sampledColorFormat(target.format);
                    info.viewType=VK_IMAGE_VIEW_TYPE_2D;
                    info.subresourceRange={VK_IMAGE_ASPECT_COLOR_BIT,0,1,o->reserved,1};
                    vkcheck(vkCreateImageView(d->device,&info,nullptr,&face),"create cube face attachment view");
                }
                colorView=face;
            }
            views[viewCount++]=colorView;
        }
        if (depth) {
            auto &attachment=*depth->object;
            need(actions && actions->depth_load<=2 && actions->stencil_load<=2 &&
                 actions->depth_store<=1 && actions->stencil_store<=1 && actions->clear_stencil<=255,
                 "invalid depth/stencil attachment actions");
            need(attachment.owner==d && attachment.depth.view && supportsDepthFormat(*d,attachment.format) &&
                 attachment.samples==c->samples,
                 "incompatible depth/stencil texture");
            need(attachment.format!=MINE_GFX_DEPTH32_FLOAT || (!actions->stencil_load && !actions->stencil_store),
                 "stencil actions require a stencil aspect");
            c->depthTarget=depth->object;
            c->clearStencil=actions->clear_stencil;
            maxWidth=std::min(maxWidth,attachment.width);
            maxHeight=std::min(maxHeight,attachment.height);
            views[viewCount++]=attachment.depth.view;
        } else if (t && t->object->depth.view) {
            views[viewCount++]=t->object->depth.view;
        }
        if(resolve) {
            const auto &dst=*resolve->object;
            need(resolve->object!=t->object&&dst.owner==d&&dst.framebuffer&&dst.samples==VK_SAMPLE_COUNT_1_BIT&&
                 dst.format==t->object->format&&(inlineResolve||dst.uploadable),
                 "incompatible color resolve texture");
            maxWidth=std::min(maxWidth,dst.width);
            maxHeight=std::min(maxHeight,dst.height);
            c->resolveSource=c->target;
            c->target=resolve->object;
            if(inlineResolve)views[viewCount++]=dst.color.view;
        }
        need(!(o->flags&MINE_GFX_READBACK)||c->target->samples==VK_SAMPLE_COUNT_1_BIT,
            "multisample color requires resolve before CPU access");
        if(viewCount) {
            if(!width) width=maxWidth;
            if(!height) height=maxHeight;
        }
        need(width&&height&&width<=maxWidth&&height<=maxHeight,"render pass extent exceeds framebuffer");
        c->renderExtent={width,height};
        auto colorFormat=t ? t->object->format : 0;
        uint32_t passDepth=depth ? depth->object->format : t&&t->object->depth.view ? MINE_GFX_DEPTH32_FLOAT : 0;
        const auto depthActions=depth ? *actions : mine_gfx_depth_pass{2,0,0,0,0};
        uint32_t colorFlags=o->flags&colorActions;
        // A client may retain a resolve attachment after reducing its effective
        // sample count to one. Preserve the rendered pixels for a GPU copy.
        if(resolve&&!inlineResolve)colorFlags&=~MINE_GFX_COLOR_STORE_DONT_CARE;
        c->renderPass=t&&!depth&&samples==1&&!colorFlags ? defaultColorPass(*d,colorFormat) :
            configuredPass(*d,colorFormat,passDepth,depthActions,colorFlags,c->samples,inlineResolve);
        if(!t||depth||o->reserved||samples>1||width!=t->object->width||height!=t->object->height) {
            VkFramebufferCreateInfo fb{VK_STRUCTURE_TYPE_FRAMEBUFFER_CREATE_INFO};
            fb.renderPass=c->renderPass;fb.attachmentCount=viewCount;fb.pAttachments=views;
            fb.width=width;fb.height=height;fb.layers=1;
            vkcheck(vkCreateFramebuffer(d->device,&fb,nullptr,&c->framebuffer),"vkCreateFramebuffer");
        }
        *out = new mine_gfx_command{c};
        d->stats.command_creates++;
    });
}
extern "C" int mine_gfx_command_viewport(mine_gfx_command *handle,const mine_gfx_viewport *v,char *diag,size_t cap) {
    return guarded(diag,cap,[&] {
        need(handle && v,"missing render viewport");
        auto c=handle->object;
        std::lock_guard lock(c->owner->mutex);
        need(c->renderPass && c->children.empty() && c->draws.empty() && c->state.load()==MINE_GFX_ENCODING,
             "viewport must precede render draws");
        const auto &limits=c->owner->properties.limits;
        need(std::isfinite(v->x) && std::isfinite(v->y) && v->width>0 && std::isfinite(v->height) &&
             v->width<=limits.maxViewportDimensions[0] && std::abs(v->height)<=limits.maxViewportDimensions[1] &&
             v->x>=limits.viewportBoundsRange[0] && v->y>=limits.viewportBoundsRange[0] &&
             v->x+v->width<=limits.viewportBoundsRange[1] && v->y<=limits.viewportBoundsRange[1] &&
             v->y+v->height>=limits.viewportBoundsRange[0] && v->y+v->height<=limits.viewportBoundsRange[1] &&
             v->min_depth>=0 && v->min_depth<=1 && v->max_depth>=0 && v->max_depth<=1,"unsupported render viewport");
        c->viewport={v->x,v->y,v->width,v->height,v->min_depth,v->max_depth};
    });
}
extern "C" int mine_gfx_command_draw(mine_gfx_command *h, mine_gfx_group *g, mine_gfx_buffer *v,
                                     uint64_t offset, uint32_t first, uint32_t count, char *diag,
                                     size_t cap) {
    return mine_gfx_command_draw_state(h,g,v,offset,nullptr,0,0,first,count,1,0,0,nullptr,diag,cap);
}
extern "C" int mine_gfx_command_draw_state(mine_gfx_command *h,mine_gfx_group *g,mine_gfx_buffer *v,uint64_t offset,
    mine_gfx_buffer *indices,uint64_t indexOffset,uint32_t indexType,uint32_t first,uint32_t count,
    uint32_t instances,int32_t baseVertex,uint32_t firstInstance,const mine_gfx_render_state *state,char *diag,size_t cap) {
    return mine_gfx_command_draw_streams(h,g,v,offset,nullptr,0,indices,indexOffset,indexType,first,count,
        instances,baseVertex,firstInstance,state,diag,cap);
}
extern "C" int mine_gfx_command_draw_streams(mine_gfx_command *h,mine_gfx_group *g,mine_gfx_buffer *v,uint64_t offset,
    const mine_gfx_vertex_buffer_binding *streams,size_t streamCount,mine_gfx_buffer *indices,uint64_t indexOffset,
    uint32_t indexType,uint32_t first,uint32_t count,uint32_t instances,int32_t baseVertex,uint32_t firstInstance,
    const mine_gfx_render_state *state,char *diag,size_t cap) {
    return mine_gfx_command_draw_streams_with_ranges(h,g,v,offset,streams,nullptr,streamCount,indices,indexOffset,
        indexType,first,count,instances,baseVertex,firstInstance,state,diag,cap);
}
extern "C" int mine_gfx_command_draw_streams_with_ranges(mine_gfx_command *h,mine_gfx_group *g,
    mine_gfx_buffer *v,uint64_t offset,const mine_gfx_vertex_buffer_binding *streams,const uint64_t *streamSizes,
    size_t streamCount,mine_gfx_buffer *indices,uint64_t indexOffset,uint32_t indexType,uint32_t first,uint32_t count,
    uint32_t instances,int32_t baseVertex,uint32_t firstInstance,const mine_gfx_render_state *state,char *diag,size_t cap) {
    return guarded(diag, cap, [&]() {
        need(h&&g&&(streams||!streamCount)&&streamCount<=32,"invalid draw args");
        auto c = activeCommand(h->object);
        auto d = c->owner;
        std::lock_guard lock(d->mutex);
        need(h->object->state.load()==MINE_GFX_ENCODING&&c->state.load() == MINE_GFX_ENCODING, "command is no longer encoding");
        need(g->object->owner==d,"foreign render group");
        need(c->renderPass,"draw requires a render command");
        auto &code=*g->object->code;
        need(code.format==(c->target?c->target->format:0)&&code.depthFormat==(c->depthTarget?c->depthTarget->format:0)&&
             code.samples==c->samples,"pipeline and target attachment formats or sample counts differ");
        if(!count||!instances)return;
        auto topology=defaultTopology(code);
        if(state&&state->triangle_strip) {
            constexpr VkPrimitiveTopology topologies[]={VK_PRIMITIVE_TOPOLOGY_TRIANGLE_LIST,VK_PRIMITIVE_TOPOLOGY_TRIANGLE_STRIP,
                VK_PRIMITIVE_TOPOLOGY_LINE_LIST,VK_PRIMITIVE_TOPOLOGY_LINE_STRIP,VK_PRIMITIVE_TOPOLOGY_TRIANGLE_LIST,
                VK_PRIMITIVE_TOPOLOGY_POINT_LIST};
            need(state->triangle_strip<std::size(topologies),"invalid Metal primitive topology");
            topology=topologies[state->triangle_strip];
        } else if(code.dynamicTopology && state && primitiveClass(topology)==MINE_GFX_TOPOLOGY_TRIANGLE) {
            // Existing callers used zero for a dynamic triangle list.
            topology=VK_PRIMITIVE_TOPOLOGY_TRIANGLE_LIST;
        }
        const auto kind=primitiveClass(topology);
        const bool line=kind==MINE_GFX_TOPOLOGY_LINE,point=kind==MINE_GFX_TOPOLOGY_POINT;
        need(!code.topologyClass || code.topologyClass==kind,
            "draw primitive conflicts with the pipeline topology class");
        if (point) requirePointRasterization(*d,code);
        if(count<(point?1u:line?2u:3u))return;
        uint64_t end=uint64_t(first)+count;
        if (code.vertexPull) {
            need(indices || end <= g->object->vertexCount, "AIR vertex storage view does not cover draw");
            if (v && g->object->vertexStore)
                need(g->object->vertexStore == v->object.get() && g->object->vertexOffset == offset,
                     "legacy AIR vertex buffer disagrees with slot zero");
        }
        if(indices) {
            const auto &buffer=*indices->object;
            const uint64_t indexBytes=indexType==0 ? 2 : 4;
            need(buffer.owner==d&&(buffer.usage&MINE_GFX_INDEX_BUFFER)&&indexType<=1&&
                 indexOffset%indexBytes==0&&indexOffset<=buffer.size&&end<=(buffer.size-indexOffset)/indexBytes,
                 "invalid index buffer range");
            need(d->coreFeatures.robustBufferAccess,"indexed draw requires Vulkan robust vertex buffer access");
        }
        Draw draw{g->object,v?v->object:nullptr,offset,first,count};
        draw.topology=topology;
        if (code.explicitStreams) {
            need(!v&&streamCount==code.streams.size(),"vertex streams do not match the pipeline layout");
            std::array<const mine_gfx_vertex_buffer_binding *,32> byBinding{};
            for(size_t i=0;i<streamCount;++i) {
                const auto &entry=streams[i];
                need(entry.binding<byBinding.size()&&!byBinding[entry.binding]&&entry.buffer,
                     "invalid or duplicate vertex stream slot");
                byBinding[entry.binding]=&entry;
            }
            draw.streams.reserve(streamCount);
            for(const auto &layout:code.streams) {
                auto *entry=byBinding[layout.index];
                need(entry,"missing vertex stream buffer");
                auto buffer=entry->buffer->object;
                uint64_t elements=layout.rate==VK_VERTEX_INPUT_RATE_INSTANCE?uint64_t(firstInstance)+instances:indices?1:end;
                const uint64_t size=streamSizes?streamSizes[entry-streams]:0;
                need(entry->offset<=buffer->size&&size<=buffer->size-entry->offset,
                     "vertex stream subrange is outside its buffer");
                const uint64_t available=size?size:buffer->size-entry->offset;
                need(buffer->owner==d&&(buffer->usage&MINE_GFX_VERTEX_BUFFER)&&entry->offset%layout.alignment==0&&
                     layout.extent<=available&&elements-1<=(available-layout.extent)/layout.stride,
                     "foreign, unaligned or undersized vertex stream");
                if (!layout.shaderFetch) {
                    need(!indices||!size||d->cmdBindVertexRanges||size==buffer->size-entry->offset,
                         "indexed draw requires a bounded vertex binding");
                    draw.streams.push_back({layout.binding,std::move(buffer),entry->offset,size});
                }
            }
        } else if(code.stride) {
            need(v&&!streamCount&&v->object->owner==d&&(v->object->usage&MINE_GFX_VERTEX_BUFFER),
                 "foreign or missing legacy vertex buffer");
            uint64_t stride=code.stride;
            need(offset%4==0&&offset<=v->object->size&&stride&&stride<=v->object->size-offset&&
                 (indices||end<=(v->object->size-offset)/stride),"invalid legacy vertex buffer range");
        } else need(!streamCount,"procedural vertex shader has no vertex streams");
        draw.indices=indices?indices->object:nullptr;
        draw.indexOffset=indexOffset;draw.indexType=indexType;draw.instances=instances;
        draw.baseVertex=baseVertex;draw.firstInstance=firstInstance;
        draw.state.depth_compare=8;
        if(state) {
            const auto &limits=d->properties.limits;
            const auto &vp=state->viewport;
            need(state->clockwise<=1&&state->cull_mode<=2&&state->depth_compare<=8&&state->depth_write<=1&&state->has_scissor<=1&&
                 state->triangle_strip<=MINE_GFX_PRIMITIVE_POINT,
                 "invalid Metal render state");
            need(state->depth_clip_mode<=1&&state->triangle_fill_mode<=1&&
                 std::isfinite(state->depth_bias)&&std::isfinite(state->depth_bias_slope)&&std::isfinite(state->depth_bias_clamp)&&
                 std::all_of(std::begin(state->blend_color),std::end(state->blend_color),[](float value){return std::isfinite(value);}),
                 "invalid Metal dynamic raster parameters");
            if((state->depth_clip_mode&&(!d->coreFeatures.depthClamp||!d->cmdDepthClamp))||
               (state->triangle_fill_mode&&(!d->coreFeatures.fillModeNonSolid||!d->cmdPolygonMode))||
               (state->depth_bias_clamp&&!d->coreFeatures.depthBiasClamp))
                throw Error(MINE_GFX_UNSUPPORTED,"requested Metal dynamic raster state is unavailable on the physical device");
            need(!vp.width||(std::isfinite(vp.x)&&std::isfinite(vp.y)&&vp.width>0&&std::isfinite(vp.height)&&
                 vp.width<=limits.maxViewportDimensions[0]&&std::abs(vp.height)<=limits.maxViewportDimensions[1]&&
                 vp.x>=limits.viewportBoundsRange[0]&&vp.y>=limits.viewportBoundsRange[0]&&
                 vp.x+vp.width<=limits.viewportBoundsRange[1]&&vp.y<=limits.viewportBoundsRange[1]&&
                 vp.y+vp.height>=limits.viewportBoundsRange[0]&&vp.y+vp.height<=limits.viewportBoundsRange[1]&&
                 vp.min_depth>=0&&vp.min_depth<=1&&vp.max_depth>=0&&vp.max_depth<=1),"invalid Metal viewport");
            draw.state=*state;
        }
        auto base=defaultTopology(code);
        if (code.perDrawRaster && !d->cmdCullMode) {
            const auto &requested = draw.state;
            const bool depthEnabled = code.depthFormat && !code.rasterDiscard;
            const StaticRasterState raster{
                requested.cull_mode == 1 ? VK_CULL_MODE_FRONT_BIT :
                    requested.cull_mode == 2 ? VK_CULL_MODE_BACK_BIT : VK_CULL_MODE_NONE,
                requested.clockwise ? VK_FRONT_FACE_CLOCKWISE : VK_FRONT_FACE_COUNTER_CLOCKWISE,
                depthEnabled && (requested.depth_compare < 7 || requested.depth_write),
                depthEnabled && requested.depth_write,
                depthEnabled ? VkCompareOp(std::min(requested.depth_compare, 7u)) : VK_COMPARE_OP_LESS
            };
            auto &variant = code.rasterVariants[{topology, raster}];
            if (!variant) variant = createTopologyPipeline(*d, code, topology, {}, &raster);
            draw.pipeline = variant;
        } else if(topology!=base && (!code.dynamicTopology || (!d->unrestrictedTopology && kind!=primitiveClass(base)))) {
            auto &variant=point ? code.pointPipeline
                : !line ? code.triangleVariant
                : topology==VK_PRIMITIVE_TOPOLOGY_LINE_STRIP && !code.dynamicTopology ? code.lineStripPipeline
                : code.linePipeline;
            if(!variant)variant=createTopologyPipeline(*d,code,code.dynamicTopology && line ? VK_PRIMITIVE_TOPOLOGY_LINE_LIST : topology);
            draw.pipeline=variant;
        }
        c->draws.push_back(std::move(draw));
    });
}
extern "C" int mine_gfx_command_draw_indirect(mine_gfx_command *handle,mine_gfx_group *group,mine_gfx_buffer *vertex,
                                             uint64_t vertexOffset,mine_gfx_buffer *arguments,uint64_t argumentsOffset,
                                             char *diag,size_t capacity) {
    static_assert(sizeof(VkDrawIndirectCommand)==16);
    return guarded(diag,capacity,[&] {
        need(handle&&group&&vertex&&arguments,"invalid indirect draw arguments");
        auto command=activeCommand(handle->object);
        auto device=command->owner;
        auto resources=group->object;
        auto vertices=vertex->object;
        auto args=arguments->object;
        std::lock_guard lock(device->mutex);
        need(handle->object->state.load()==MINE_GFX_ENCODING&&command->state.load()==MINE_GFX_ENCODING&&
             command->renderPass,"indirect draw requires an uncommitted render pass");
        need(resources->owner==device&&vertices->owner==device&&args->owner==device&&
             primitiveClass(defaultTopology(*resources->code))==MINE_GFX_TOPOLOGY_TRIANGLE&&
             resources->code->format==(command->target?command->target->format:0)&&
             resources->code->depthFormat==(command->depthTarget?command->depthTarget->format:0)&&
             resources->code->samples==command->samples,"indirect draw resources or attachment formats differ");
        if (!resources->code->vertexPull||!device->coreFeatures.robustBufferAccess||!device->coreFeatures.drawIndirectFirstInstance)
            throw Error(MINE_GFX_UNSUPPORTED,"indirect triangles require vertex pulling and robust indirect hardware features");
        need(resources->vertexStore==vertices.get()&&resources->vertexOffset==vertexOffset&&resources->vertexCount,
             "indirect draw has no matching vertex storage view");
        need((args->usage&MINE_GFX_INDIRECT_BUFFER)&&argumentsOffset%4==0&&argumentsOffset<=args->size&&
             sizeof(VkDrawIndirectCommand)<=args->size-argumentsOffset,"indirect argument record usage, alignment or range invalid");
        command->draws.push_back({resources,vertices,vertexOffset,0,0,args,argumentsOffset});
        command->draws.back().topology=resources->code->dynamicTopology ? VK_PRIMITIVE_TOPOLOGY_TRIANGLE_LIST :
            defaultTopology(*resources->code);
        command->hasIndirectDraw=true;
    });
}
static void submitFenceLocked(const std::shared_ptr<Command> &command, const VkSubmitInfo &submit) {
    auto &device = *command->owner;
    device.reservePending(1);
    VkFenceCreateInfo fence{VK_STRUCTURE_TYPE_FENCE_CREATE_INFO};
    vkcheck(vkCreateFence(device.device, &fence, nullptr, &command->fence), "create queue fence");
    const auto start = Clock::now();
    const auto result = vkQueueSubmit(device.queue, 1, &submit, command->fence);
    command->timing.submit_ns = ns(start);
    vkcheck(result, "submit queue synchronization");
    command->state.store(MINE_GFX_SUBMITTED);
    device.pending.push_back(command);
    device.stats.queue_submits++;
    device.notify();
}

static bool privateTarget(const Target *image) {
    return !image || (!image->external && !image->videoFrame.opaque && !image->importedVideo);
}

static bool canBatch(const Command &command) {
    if (command.queueMarker || command.temporal || command.hasEvent() || !privateTarget(command.imageOutput().get()) ||
        !privateTarget(command.resolveSource.get()) || !privateTarget(command.depthTarget.get()))
        return false;
    if (command.compute) {
        for (const auto &op : command.compute->operations) {
            if (!privateTarget(op.source.get()) || !privateTarget(op.image.get()))
                return false;
            for (const auto &resource : op.resources)
                if (!privateTarget(resource.image.get())) return false;
        }
    }
    if (command.scale)
        for (const auto &op : command.scale->operations)
            if (!privateTarget(op.source.get()) || !privateTarget(op.destination.get()))
                return false;
    if (command.tensor)
        for (const auto &op : command.tensor->operations)
            if (!privateTarget(op.source.get()) || !privateTarget(op.secondary.get()) ||
                !privateTarget(op.destination.get()))
                return false;
    for (const auto &draw : command.draws)
        for (const auto &texture : draw.group->textures)
            if (!privateTarget(texture.texture.get())) return false;
    return true;
}

static void commitCommandLocked(const std::shared_ptr<Command>&,QueueSubmissionBatch * = nullptr);

// Submit one leaf with its own synchronization, or the next contiguous run of
// private leaves. An encode failure still submits the valid prefix, as the
// old per-leaf commit did, before propagating the original error.
static size_t commitLeafGroup(const Command &root, size_t first) {
    auto end = first+1;
    const auto limit = first+std::min(QueueSubmissionBatch::capacity,root.children.size()-first);
    if (end<limit && canBatch(*root.children[first]))
        while (end<limit && canBatch(*root.children[end])) ++end;
    if (end==first+1) {
        auto &leaf = root.children[first];
        leaf->state.store(MINE_GFX_ENCODING);
        commitCommandLocked(leaf);
        return end;
    }
    QueueSubmissionBatch submission(*root.owner);
    auto next=first;
    try {
        for (; next<end; ++next) {
            auto &leaf = root.children[next];
            if (root.sequenceHasPassFence && !passFencesReady(*leaf)) break;
            leaf->state.store(MINE_GFX_ENCODING);
            commitCommandLocked(leaf,&submission);
        }
    } catch (...) {
        submission.flush();
        throw;
    }
    submission.flush();
    return next;
}

static void commitCommandLocked(const std::shared_ptr<Command>&c,QueueSubmissionBatch *submission){
    auto d=c->owner;
        need(c->state.load() == MINE_GFX_ENCODING, "command already committed");

        if (c->queueMarker) {
            submitFenceLocked(c, VkSubmitInfo{VK_STRUCTURE_TYPE_SUBMIT_INFO});
            return;
        }
        if(!c->children.empty()){
            for(auto&child:c->children)need(child->owner==d&&child->children.empty()&&child->state.load()==MINE_GFX_ENCODING,"compound child is not an encoding same-device leaf");
            try {
                for (size_t i=0; i<c->children.size();)
                    i = commitLeafGroup(*c,i);
                c->state.store(MINE_GFX_SUBMITTED);
            } catch (...) {
                c->state.store(MINE_GFX_COMMAND_FAILED);
                throw;
            }
            return;
        }
        // A quarantined target must reject every command kind before any
        // Vulkan object is allocated. Render commits checked this only after
        // the render-pass requirement, so an encoding compute/tensor/invalid
        // command could slip past the poison gate and allocate.
        if(const auto image=c->imageOutput())requireExternalSync(*image);
        if(!submission)d->reservePending(1);
        if(c->compute){mine_tensor::commitOnce(c->state,MINE_GFX_ENCODING,MINE_GFX_COMMAND_FAILED,[&]{commitCompute(c,submission);});return;}
        if(c->scale){try{commitScale(c,submission);}catch(...){failScale(*c);throw;}return;}
        if(c->temporal){mine_tensor::commitOnce(c->state,MINE_GFX_ENCODING,MINE_GFX_COMMAND_FAILED,[&]{commitTemporal(c);});return;}
        if(c->tensor){mine_tensor::commitOnce(c->state,MINE_GFX_ENCODING,MINE_GFX_COMMAND_FAILED,[&]{commitTensor(c,submission);});return;}
        need(c->renderPass,"missing graphics render pass");
        auto *target=c->colorAttachment();
        auto *resolve=c->resolveSource ? c->target.get() : nullptr;
        const bool inlineResolve=resolve&&c->samples!=VK_SAMPLE_COUNT_1_BIT;
        if(target)requireExternalSync(*target);
        if(resolve)requireExternalSync(*resolve);
        std::map<Target *, VkPipelineStageFlags> sampledTextures;
        std::map<Target *, VkPipelineStageFlags> videoTextures;
        VkPipelineStageFlags deviceWrites=0,hostWrites=0;
        for (const auto &draw:c->draws) {
            deviceWrites|=draw.group->code->deviceWriteStages;
            hostWrites|=draw.group->hostWrites;
            for (const auto &[texture,stage]:draw.group->textures) {
                if (texture->videoFrame.opaque || texture->importedVideo) {
                    videoTextures[texture.get()] |= stage;
                    continue;
                }
                need(texture.get()!=target&&texture.get()!=resolve&&
                    (texture->colorLayout!=VK_IMAGE_LAYOUT_UNDEFINED||texture->pendingUpload),
                    "render sampled texture aliases its target or has no completed upload");
                if(texture->colorLayouts||texture->colorLayout!=VK_IMAGE_LAYOUT_SHADER_READ_ONLY_OPTIMAL||texture->pendingUpload)
                    sampledTextures[texture.get()] |= stage;
            }
        }
        auto start = Clock::now();
        acquireCommandResources(c,!submission);
        if (c->options.flags & MINE_GFX_READBACK)
            c->readback = allocateBuffer(d, uint64_t(c->target->width) * c->target->height * colorPixelBytes(c->target->format), 0,
                                         VK_BUFFER_USAGE_TRANSFER_DST_BIT);
        VkCommandBufferBeginInfo begin{VK_STRUCTURE_TYPE_COMMAND_BUFFER_BEGIN_INFO};
        begin.flags = VK_COMMAND_BUFFER_USAGE_ONE_TIME_SUBMIT_BIT;
        vkcheck(vkBeginCommandBuffer(c->command, &begin), "vkBeginCommandBuffer");
        recordPassFenceWaits(*c);
        if ((c->target && c->target->heap) || (c->depthTarget && c->depthTarget->heap) ||
            (c->resolveSource && c->resolveSource->heap) ||
            std::any_of(sampledTextures.begin(),sampledTextures.end(),[](const auto &entry){return bool(entry.first->heap);}))
            heapMemoryBarrier(c->command,VK_PIPELINE_STAGE_ALL_COMMANDS_BIT,
                              VK_ACCESS_MEMORY_READ_BIT|VK_ACCESS_MEMORY_WRITE_BIT);
        VideoReadSet videoReads;
        ForeignVideoReadSet foreignReads;
        VkPipelineStageFlags foreignStages=0;
        for (const auto &[texture,stage] : videoTextures) {
            if(texture->videoFrame.opaque) videoReads.use(c->command,texture->videoFrame,stage);
            else {
                foreignReads.use(*c,*texture,stage);
                foreignStages |= stage;
            }
        }
        VkMemoryBarrier host{VK_STRUCTURE_TYPE_MEMORY_BARRIER};
        host.srcAccessMask = VK_ACCESS_HOST_WRITE_BIT | VK_ACCESS_SHADER_WRITE_BIT |
                             VK_ACCESS_TRANSFER_WRITE_BIT;
        host.dstAccessMask=VK_ACCESS_UNIFORM_READ_BIT|VK_ACCESS_VERTEX_ATTRIBUTE_READ_BIT|VK_ACCESS_INDEX_READ_BIT|VK_ACCESS_SHADER_READ_BIT;
        if (deviceWrites) host.dstAccessMask|=VK_ACCESS_SHADER_WRITE_BIT;
        VkPipelineStageFlags readers=VK_PIPELINE_STAGE_VERTEX_INPUT_BIT|VK_PIPELINE_STAGE_VERTEX_SHADER_BIT|
                                     VK_PIPELINE_STAGE_FRAGMENT_SHADER_BIT;
        if (c->hasIndirectDraw) {
            readers|=VK_PIPELINE_STAGE_DRAW_INDIRECT_BIT;
            host.dstAccessMask|=VK_ACCESS_INDIRECT_COMMAND_READ_BIT;
        }
        // Earlier compute or transfer children are submitted to this same VkQueue.
        // Narrow the source stages to host/transfer/compute/shader writers instead of ALL_COMMANDS.
        vkCmdPipelineBarrier(c->command,
                             VK_PIPELINE_STAGE_HOST_BIT | VK_PIPELINE_STAGE_TRANSFER_BIT |
                                 VK_PIPELINE_STAGE_COMPUTE_SHADER_BIT |
                                 VK_PIPELINE_STAGE_VERTEX_SHADER_BIT |
                                 VK_PIPELINE_STAGE_FRAGMENT_SHADER_BIT,
                             readers,0,1,&host,0,nullptr,0,nullptr);
        auto uploadPacked=[&](Target &image) {
            auto upload=image.pendingUpload;
            c->renderUploads.push_back(upload);
            VkMemoryBarrier visible{VK_STRUCTURE_TYPE_MEMORY_BARRIER};
            visible.srcAccessMask=VK_ACCESS_HOST_WRITE_BIT;
            visible.dstAccessMask=VK_ACCESS_TRANSFER_READ_BIT;
            vkCmdPipelineBarrier(c->command,VK_PIPELINE_STAGE_HOST_BIT,VK_PIPELINE_STAGE_TRANSFER_BIT,
                                 0,1,&visible,0,nullptr,0,nullptr);
            if(image.external&&!c->producerSemaphore)createAvailabilitySemaphore(*c);
            if(image.external&&image.externalOwned) {
                acquireExternalColor(*c,image,VK_IMAGE_LAYOUT_TRANSFER_DST_OPTIMAL,
                                     VK_ACCESS_TRANSFER_WRITE_BIT,VK_PIPELINE_STAGE_TRANSFER_BIT);
            } else if(image.colorLayouts) {
                transitionMixedColor(c->command,image,VK_IMAGE_LAYOUT_TRANSFER_DST_OPTIMAL,
                                     VK_ACCESS_TRANSFER_WRITE_BIT,VK_PIPELINE_STAGE_TRANSFER_BIT);
            } else {
                const auto [srcStage, srcAccess] = layoutSyncSource(image.colorLayout);
                VkImageMemoryBarrier barrier{VK_STRUCTURE_TYPE_IMAGE_MEMORY_BARRIER};
                barrier.oldLayout=image.colorLayout;
                barrier.newLayout=VK_IMAGE_LAYOUT_TRANSFER_DST_OPTIMAL;
                barrier.srcAccessMask=srcAccess;
                barrier.dstAccessMask=VK_ACCESS_TRANSFER_WRITE_BIT;
                barrier.srcQueueFamilyIndex=barrier.dstQueueFamilyIndex=VK_QUEUE_FAMILY_IGNORED;
                barrier.image=image.color.image;
                barrier.subresourceRange=image.colorRange();
                vkCmdPipelineBarrier(c->command,srcStage,VK_PIPELINE_STAGE_TRANSFER_BIT,
                                     0,0,nullptr,0,nullptr,1,&barrier);
            }
            VkBufferImageCopy copy{};
            copy.imageSubresource={VK_IMAGE_ASPECT_COLOR_BIT,0,0,1};
            copy.imageExtent={image.width,image.height,1};
            vkCmdCopyBufferToImage(c->command,upload->buffer,image.color.image,VK_IMAGE_LAYOUT_TRANSFER_DST_OPTIMAL,1,&copy);
        };
        std::vector<VkImageMemoryBarrier> sampledBarriers;
        VkPipelineStageFlags sampledSrcStages = 0;
        VkPipelineStageFlags sampledDstStages = 0;
        sampledBarriers.reserve(sampledTextures.size());
        for (const auto &[texture,stage] : sampledTextures) {
            bool hasUpload=bool(texture->pendingUpload);
            if(hasUpload)uploadPacked(*texture);
            else if(texture->external) {
                if(!c->producerSemaphore)createAvailabilitySemaphore(*c);
                acquireExternalColor(*c,*texture,VK_IMAGE_LAYOUT_SHADER_READ_ONLY_OPTIMAL,
                                     VK_ACCESS_SHADER_READ_BIT,stage);
                continue;
            }
            if(!hasUpload&&texture->colorLayouts) {
                transitionMixedColor(c->command,*texture,VK_IMAGE_LAYOUT_SHADER_READ_ONLY_OPTIMAL,
                                     VK_ACCESS_SHADER_READ_BIT,stage);
                continue;
            }
            const VkImageLayout oldLayout = hasUpload ? VK_IMAGE_LAYOUT_TRANSFER_DST_OPTIMAL : texture->colorLayout;
            const auto [srcStage, srcAccess] = layoutSyncSource(oldLayout);
            VkImageMemoryBarrier sampled{VK_STRUCTURE_TYPE_IMAGE_MEMORY_BARRIER};
            sampled.srcAccessMask=srcAccess;
            sampled.dstAccessMask=VK_ACCESS_SHADER_READ_BIT;
            sampled.oldLayout=oldLayout;
            sampled.newLayout=VK_IMAGE_LAYOUT_SHADER_READ_ONLY_OPTIMAL;
            sampled.srcQueueFamilyIndex=sampled.dstQueueFamilyIndex=VK_QUEUE_FAMILY_IGNORED;
            sampled.image=texture->color.image;
            sampled.subresourceRange=texture->colorRange();
            sampledBarriers.push_back(sampled);
            sampledSrcStages |= srcStage;
            sampledDstStages |= stage;
        }
        if (!sampledBarriers.empty()) {
            vkCmdPipelineBarrier(c->command, sampledSrcStages, sampledDstStages,
                                 0, 0, nullptr, 0, nullptr,
                                 uint32_t(sampledBarriers.size()), sampledBarriers.data());
        }
        auto *depthTarget=c->depthTarget ? c->depthTarget.get() : target&&target->depth.view ? target : nullptr;
        need(!target||!target->consumerHeld,"target has an active external consumer lease");
        need(!resolve||!resolve->consumerHeld,"resolve texture has an active external consumer lease");
        const bool targetUpload=target&&target->pendingUpload&&
            ((c->options.flags&MINE_GFX_COLOR_LOAD)||c->renderExtent.width!=target->width||c->renderExtent.height!=target->height);
        const bool resolveUpload=resolve&&resolve->pendingUpload&&
            (c->renderExtent.width!=resolve->width||c->renderExtent.height!=resolve->height);
        auto prepareColor=[&](Target &image,bool upload) {
            if(upload)uploadPacked(image);
            else if(image.external){
                if(!c->producerSemaphore)createAvailabilitySemaphore(*c);
                importConsumers(*c,image);
            }
        };
        if(target)prepareColor(*target,targetUpload);
        if(resolve)prepareColor(*resolve,resolveUpload);
        auto colorBarrier=[&](const Target &image,bool upload,VkImageLayout layout,VkAccessFlags access) {
            VkImageMemoryBarrier barrier{VK_STRUCTURE_TYPE_IMAGE_MEMORY_BARRIER};
            barrier.oldLayout=upload ? VK_IMAGE_LAYOUT_TRANSFER_DST_OPTIMAL : image.colorLayout;
            barrier.newLayout=layout;
            barrier.srcAccessMask=layoutSyncSource(barrier.oldLayout).second;
            barrier.dstAccessMask=access;
            barrier.srcQueueFamilyIndex=barrier.dstQueueFamilyIndex=VK_QUEUE_FAMILY_IGNORED;
            if(image.externalOwned&&!upload){
                barrier.srcAccessMask=0;
                barrier.srcQueueFamilyIndex=image.externalQueue();
                barrier.dstQueueFamilyIndex=d->family;
            }
            barrier.image=image.color.image;
            barrier.subresourceRange=image.colorRange();
            return barrier;
        };
        VkImageMemoryBarrier imageBarriers[3]{};
        VkClearValue clears[3]{};
        uint32_t attachmentCount=0,barrierCount=0;
        VkPipelineStageFlags attachmentSrcStages=0;
        auto prepareAttachment=[&](const Target &image,bool upload,VkAccessFlags access) {
            constexpr auto layout=VK_IMAGE_LAYOUT_COLOR_ATTACHMENT_OPTIMAL;
            if(!upload&&image.colorLayouts) {
                transitionMixedColor(c->command,image,layout,access,VK_PIPELINE_STAGE_COLOR_ATTACHMENT_OUTPUT_BIT);
                return;
            }
            auto barrier=colorBarrier(image,upload,layout,access);
            attachmentSrcStages |= (image.externalOwned && !upload)
                ? VK_PIPELINE_STAGE_TOP_OF_PIPE_BIT
                : layoutSyncSource(barrier.oldLayout).first;
            imageBarriers[barrierCount++]=barrier;
        };
        if (target) {
            memcpy(clears[attachmentCount++].color.float32,c->options.clear_color,sizeof(c->options.clear_color));
            prepareAttachment(*target,targetUpload,VK_ACCESS_COLOR_ATTACHMENT_READ_BIT|VK_ACCESS_COLOR_ATTACHMENT_WRITE_BIT);
        }
        if (depthTarget) {
            auto &barrier=imageBarriers[barrierCount++];
            clears[attachmentCount++].depthStencil={c->options.clear_depth,c->clearStencil};
            barrier.sType=VK_STRUCTURE_TYPE_IMAGE_MEMORY_BARRIER;
            const auto [depthStage, depthAccess] = layoutSyncSource(depthTarget->depthLayout);
            attachmentSrcStages |= depthStage;
            barrier.srcAccessMask=depthAccess;
            barrier.dstAccessMask=VK_ACCESS_DEPTH_STENCIL_ATTACHMENT_READ_BIT|VK_ACCESS_DEPTH_STENCIL_ATTACHMENT_WRITE_BIT;
            barrier.oldLayout=depthTarget->depthLayout;
            barrier.newLayout=VK_IMAGE_LAYOUT_DEPTH_STENCIL_ATTACHMENT_OPTIMAL;
            barrier.srcQueueFamilyIndex=barrier.dstQueueFamilyIndex=VK_QUEUE_FAMILY_IGNORED;
            barrier.image=depthTarget->depth.image;
            barrier.subresourceRange={c->depthTarget ? depthAspects(depthTarget->format) : VK_IMAGE_ASPECT_DEPTH_BIT,0,1,0,1};
        }
        if(inlineResolve) {
            ++attachmentCount;
            prepareAttachment(*resolve,resolveUpload,VK_ACCESS_COLOR_ATTACHMENT_WRITE_BIT);
        }
        if (barrierCount) {
            vkCmdPipelineBarrier(c->command,
                attachmentSrcStages ? attachmentSrcStages : VK_PIPELINE_STAGE_TOP_OF_PIPE_BIT,
                VK_PIPELINE_STAGE_COLOR_ATTACHMENT_OUTPUT_BIT|VK_PIPELINE_STAGE_EARLY_FRAGMENT_TESTS_BIT|
                    VK_PIPELINE_STAGE_LATE_FRAGMENT_TESTS_BIT,
                0,0,nullptr,0,nullptr,barrierCount,imageBarriers);
        }
        const auto extent=c->renderExtent;
        VkRenderPassBeginInfo rp{VK_STRUCTURE_TYPE_RENDER_PASS_BEGIN_INFO};
        rp.renderPass = c->renderPass;
        rp.framebuffer = c->framebuffer ? c->framebuffer : target->framebuffer;
        rp.renderArea = {{0, 0},extent};
        rp.clearValueCount = attachmentCount;
        rp.pClearValues = clears;
        vkCmdBeginRenderPass(c->command, &rp, VK_SUBPASS_CONTENTS_INLINE);
        VkViewport viewport=c->viewport.width ? c->viewport : VkViewport{0,0,float(extent.width),float(extent.height),0,1};
        VkRect2D scissor{{0,0},extent};
        const Group *previousOffsets=nullptr;
        const Group *previousGroup=nullptr;
        const Draw *previousDraw=nullptr;
        VkPipeline boundPipeline=VK_NULL_HANDLE;
        VkViewport boundViewport{};
        VkRect2D boundScissor{};
        bool hasBoundViewport=false, hasBoundScissor=false;
        std::array<VertexBinding,32> boundVertices{};
        VkBuffer boundIndex=VK_NULL_HANDLE;
        VkDeviceSize boundIndexOffset=0;
        VkIndexType boundIndexType=VK_INDEX_TYPE_UINT16;
        const auto bindVertex=[&](uint32_t binding,VkBuffer buffer,VkDeviceSize offset,VkDeviceSize size) {
            if (!d->cmdBindVertexRanges) size=0;
            const VertexBinding requested{buffer,offset,size};
            if (boundVertices[binding]==requested) return;
            if (size)
                d->cmdBindVertexRanges(c->command,binding,1,&buffer,&offset,&size,nullptr);
            else
                vkCmdBindVertexBuffers(c->command,binding,1,&buffer,&offset);
            boundVertices[binding]=requested;
        };
        for (size_t drawIndex=0;drawIndex<c->draws.size();) {
            const auto &draw=c->draws[drawIndex];
            const auto &code=*draw.group->code;
            const auto &state=draw.state;
            const auto &vp=state.viewport;
            VkViewport drawViewport=vp.width ? VkViewport{vp.x,vp.y,vp.width,vp.height,vp.min_depth,vp.max_depth} : viewport;
            VkRect2D drawScissor=scissor;
            if(state.has_scissor) {
                uint32_t x=std::min(state.scissor[0],extent.width), y=std::min(state.scissor[1],extent.height);
                drawScissor={{int32_t(x),int32_t(y)},{std::min(state.scissor[2],extent.width-x),
                    std::min(state.scissor[3],extent.height-y)}};
            }
            if (!hasBoundViewport || std::memcmp(&boundViewport, &drawViewport, sizeof(VkViewport)) != 0) {
                vkCmdSetViewport(c->command,0,1,&drawViewport);
                boundViewport=drawViewport;
                hasBoundViewport=true;
            }
            if (!hasBoundScissor || std::memcmp(&boundScissor, &drawScissor, sizeof(VkRect2D)) != 0) {
                vkCmdSetScissor(c->command,0,1,&drawScissor);
                boundScissor=drawScissor;
                hasBoundScissor=true;
            }
            VkPipeline nextPipeline=draw.pipeline?:code.pipeline;
            const bool pipelineChanged=!previousDraw || boundPipeline!=nextPipeline;
            if (pipelineChanged) {
                vkCmdBindPipeline(c->command,VK_PIPELINE_BIND_POINT_GRAPHICS,nextPipeline);
                boundPipeline=nextPipeline;
            }
            if (code.deviceStorageStages && previousOffsets!=draw.group.get() &&
                (!previousOffsets || previousOffsets->code.get()!=&code ||
                 previousOffsets->deviceOffsets!=draw.group->deviceOffsets)) {
                constexpr uint32_t offsetBytes=MINE_MSL_DEVICE_OFFSET_WORDS*sizeof(uint32_t);
                for (unsigned set=0;set<2;++set)
                    if (code.deviceStorageStages&(1u<<set))
                        vkCmdPushConstants(c->command,code.layout,
                            set?VK_SHADER_STAGE_FRAGMENT_BIT:VK_SHADER_STAGE_VERTEX_BIT,
                            set*offsetBytes,offsetBytes,draw.group->deviceOffsets[set].data());
            }
            if (code.deviceStorageStages) previousOffsets=draw.group.get();
            // A different pipeline can specify static values for previously
            // dynamic state. Establish its values again whenever it is bound.
            const auto &prior=previousDraw ? previousDraw->state : state;
            if (code.dynamicTopology && (pipelineChanged || previousDraw->topology!=draw.topology))
                d->cmdTopology(c->command,draw.topology);
            if (!code.rasterDiscard) {
                if (code.depthFormat && (pipelineChanged || prior.depth_bias!=state.depth_bias ||
                    prior.depth_bias_clamp!=state.depth_bias_clamp || prior.depth_bias_slope!=state.depth_bias_slope))
                    vkCmdSetDepthBias(c->command,state.depth_bias,state.depth_bias_clamp,state.depth_bias_slope);
                if (code.blendConstant && (pipelineChanged ||
                    std::memcmp(prior.blend_color,state.blend_color,sizeof(state.blend_color))!=0))
                    vkCmdSetBlendConstants(c->command,state.blend_color);
                if (d->cmdDepthClamp && (pipelineChanged || prior.depth_clip_mode!=state.depth_clip_mode))
                    d->cmdDepthClamp(c->command,state.depth_clip_mode!=0);
                if (d->cmdPolygonMode && (pipelineChanged || prior.triangle_fill_mode!=state.triangle_fill_mode))
                    d->cmdPolygonMode(c->command,state.triangle_fill_mode ? VK_POLYGON_MODE_LINE : VK_POLYGON_MODE_FILL);
            }
            if (code.perDrawRaster && d->cmdCullMode) {
                if (pipelineChanged || prior.cull_mode!=state.cull_mode)
                    d->cmdCullMode(c->command,state.cull_mode==1 ? VK_CULL_MODE_FRONT_BIT :
                        state.cull_mode==2 ? VK_CULL_MODE_BACK_BIT : VK_CULL_MODE_NONE);
                if (pipelineChanged || prior.clockwise!=state.clockwise)
                    d->cmdFrontFace(c->command,state.clockwise ? VK_FRONT_FACE_CLOCKWISE : VK_FRONT_FACE_COUNTER_CLOCKWISE);
                if (code.depthFormat&&!code.rasterDiscard) {
                    const bool depthTest=state.depth_compare<7 || state.depth_write;
                    const auto depthCompare=std::min(state.depth_compare,7u);
                    if (pipelineChanged || depthTest!=(prior.depth_compare<7 || prior.depth_write))
                        d->cmdDepthTest(c->command,depthTest);
                    if (pipelineChanged || prior.depth_write!=state.depth_write)
                        d->cmdDepthWrite(c->command,state.depth_write);
                    if (pipelineChanged || std::min(prior.depth_compare,7u)!=depthCompare)
                        d->cmdDepthCompare(c->command,VkCompareOp(depthCompare));
                }
            }
            if (previousGroup != draw.group.get()) {
                vkCmdBindDescriptorSets(c->command, VK_PIPELINE_BIND_POINT_GRAPHICS,
                                        draw.group->code->layout, 0, 2, draw.group->sets.data(), 0,
                                        nullptr);
                previousGroup = draw.group.get();
            }
            if (code.explicitStreams) {
                for (const auto &stream:draw.streams)
                    bindVertex(stream.binding,stream.buffer->buffer,stream.offset,stream.size);
            } else if (draw.vertices&&code.stride) {
                bindVertex(0,draw.vertices->buffer,draw.offset,0);
            }
            if (draw.indices) {
                const auto type=draw.indexType ? VK_INDEX_TYPE_UINT32 : VK_INDEX_TYPE_UINT16;
                if (boundIndex!=draw.indices->buffer || boundIndexOffset!=draw.indexOffset || boundIndexType!=type) {
                    vkCmdBindIndexBuffer(c->command,draw.indices->buffer,draw.indexOffset,type);
                    boundIndex=draw.indices->buffer;
                    boundIndexOffset=draw.indexOffset;
                    boundIndexType=type;
                }
            }
            size_t drawCount=1;
            // Vulkan multidraw exposes an intra-command draw index. Keep
            // single draws for shaders with draw parameters or buffer writes.
            if (d->maxMultiDrawCount>1 && !draw.indirect &&
                !code.shaderDrawParameters && !code.deviceWriteStages) {
                const auto limit=std::min<size_t>(d->maxMultiDrawCount,c->draws.size()-drawIndex);
                while (drawCount<limit && sameDrawState(draw,c->draws[drawIndex+drawCount]))
                    ++drawCount;
            }
            if (drawCount>1)
                recordMultiDraw(*d,c->command,{&draw,drawCount});
            else if (draw.indirect)
                vkCmdDrawIndirect(c->command,draw.indirect->buffer,draw.argumentsOffset,1,sizeof(VkDrawIndirectCommand));
            else if (draw.indices)
                vkCmdDrawIndexed(c->command,draw.count,draw.instances,draw.first,draw.baseVertex,draw.firstInstance);
            else
                vkCmdDraw(c->command,draw.count,draw.instances,draw.first,draw.firstInstance);
            previousDraw=&draw;
            drawIndex+=drawCount;
        }
        vkCmdEndRenderPass(c->command);
        // A render pass transitions only its attachment view. Keep all remaining
        // subresources in the same final layout used by the image tracker.
        for(auto *image:{target,inlineResolve?resolve:nullptr}) {
            if(!image||(image->mipLevels==1&&image->arrayLength==1))continue;
            auto barrier=colorBarrier(*image,false,VK_IMAGE_LAYOUT_TRANSFER_SRC_OPTIMAL,VK_ACCESS_TRANSFER_READ_BIT);
            barrier.oldLayout=VK_IMAGE_LAYOUT_COLOR_ATTACHMENT_OPTIMAL;
            barrier.srcAccessMask=VK_ACCESS_COLOR_ATTACHMENT_WRITE_BIT;
            auto finishRange=[&](uint32_t mip,uint32_t levels,uint32_t layer,uint32_t layers) {
                if(!levels||!layers)return;
                barrier.subresourceRange={VK_IMAGE_ASPECT_COLOR_BIT,mip,levels,layer,layers};
                vkCmdPipelineBarrier(c->command,VK_PIPELINE_STAGE_COLOR_ATTACHMENT_OUTPUT_BIT,VK_PIPELINE_STAGE_TRANSFER_BIT,
                    0,0,nullptr,0,nullptr,1,&barrier);
            };
            const uint32_t face=(image==target&&image->cubeTexture)?c->options.reserved:0;
            finishRange(0,1,0,face);
            finishRange(0,1,face+1,image->arrayLength-face-1);
            finishRange(1,image->mipLevels-1,0,image->arrayLength);
        }
        if (hostWrites) {
            VkMemoryBarrier visible{VK_STRUCTURE_TYPE_MEMORY_BARRIER};
            visible.srcAccessMask=VK_ACCESS_SHADER_WRITE_BIT;
            visible.dstAccessMask=VK_ACCESS_HOST_READ_BIT;
            vkCmdPipelineBarrier(c->command,hostWrites,VK_PIPELINE_STAGE_HOST_BIT,0,1,&visible,0,nullptr,0,nullptr);
        }
        if(resolve&&!inlineResolve) {
            auto barrier=colorBarrier(*resolve,resolveUpload,VK_IMAGE_LAYOUT_TRANSFER_DST_OPTIMAL,VK_ACCESS_TRANSFER_WRITE_BIT);
            if(!resolveUpload&&resolve->colorLayouts)
                transitionMixedColor(c->command,*resolve,barrier.newLayout,barrier.dstAccessMask,VK_PIPELINE_STAGE_TRANSFER_BIT);
            else {
                const VkPipelineStageFlags resolveSrcStage =
                    (resolve->externalOwned && !resolveUpload)
                        ? VK_PIPELINE_STAGE_TOP_OF_PIPE_BIT
                        : layoutSyncSource(barrier.oldLayout).first;
                vkCmdPipelineBarrier(c->command,resolveSrcStage,VK_PIPELINE_STAGE_TRANSFER_BIT,
                    0,0,nullptr,0,nullptr,1,&barrier);
            }
            VkImageCopy copy{};
            copy.srcSubresource=copy.dstSubresource={VK_IMAGE_ASPECT_COLOR_BIT,0,0,1};
            copy.extent={extent.width,extent.height,1};
            vkCmdCopyImage(c->command,target->color.image,VK_IMAGE_LAYOUT_TRANSFER_SRC_OPTIMAL,
                resolve->color.image,VK_IMAGE_LAYOUT_TRANSFER_DST_OPTIMAL,1,&copy);
            barrier.srcAccessMask=VK_ACCESS_TRANSFER_WRITE_BIT;
            barrier.dstAccessMask=VK_ACCESS_TRANSFER_READ_BIT;
            barrier.oldLayout=VK_IMAGE_LAYOUT_TRANSFER_DST_OPTIMAL;
            barrier.newLayout=VK_IMAGE_LAYOUT_TRANSFER_SRC_OPTIMAL;
            barrier.srcQueueFamilyIndex=barrier.dstQueueFamilyIndex=VK_QUEUE_FAMILY_IGNORED;
            vkCmdPipelineBarrier(c->command,VK_PIPELINE_STAGE_TRANSFER_BIT,VK_PIPELINE_STAGE_TRANSFER_BIT,
                0,0,nullptr,0,nullptr,1,&barrier);
        }
        if (c->readback) {
            VkBufferImageCopy copy{};
            copy.imageSubresource = {VK_IMAGE_ASPECT_COLOR_BIT, 0, c->target->cubeTexture?c->options.reserved:0, 1};
            copy.imageExtent = {c->target->width, c->target->height, 1};
            vkCmdCopyImageToBuffer(c->command, c->target->color.image,
                                   VK_IMAGE_LAYOUT_TRANSFER_SRC_OPTIMAL, c->readback->buffer, 1,
                                   &copy);
            VkBufferMemoryBarrier barrier{VK_STRUCTURE_TYPE_BUFFER_MEMORY_BARRIER};
            barrier.srcAccessMask = VK_ACCESS_TRANSFER_WRITE_BIT;
            barrier.dstAccessMask = VK_ACCESS_HOST_READ_BIT;
            barrier.srcQueueFamilyIndex = barrier.dstQueueFamilyIndex = VK_QUEUE_FAMILY_IGNORED;
            barrier.buffer = c->readback->buffer;
            barrier.size = VK_WHOLE_SIZE;
            vkCmdPipelineBarrier(c->command, VK_PIPELINE_STAGE_TRANSFER_BIT,
                                 VK_PIPELINE_STAGE_HOST_BIT, 0, 0, nullptr, 1, &barrier, 0,
                                 nullptr);
        }
        if(target&&target->external){
            releaseExternalColor(*c,*target,VK_IMAGE_LAYOUT_TRANSFER_SRC_OPTIMAL,
                VK_ACCESS_COLOR_ATTACHMENT_WRITE_BIT|((c->readback||resolve)?VK_ACCESS_TRANSFER_READ_BIT:0),
                VK_PIPELINE_STAGE_COLOR_ATTACHMENT_OUTPUT_BIT|VK_PIPELINE_STAGE_TRANSFER_BIT);
        }
        if(resolve&&resolve->external) {
            releaseExternalColor(*c,*resolve,VK_IMAGE_LAYOUT_TRANSFER_SRC_OPTIMAL,
                (inlineResolve?VK_ACCESS_COLOR_ATTACHMENT_WRITE_BIT:VK_ACCESS_TRANSFER_WRITE_BIT)|
                    (c->readback?VK_ACCESS_TRANSFER_READ_BIT:0),
                VK_PIPELINE_STAGE_COLOR_ATTACHMENT_OUTPUT_BIT|VK_PIPELINE_STAGE_TRANSFER_BIT);
        }
        for (const auto &[texture,stage] : sampledTextures) if(texture->external)
            releaseExternalColor(*c,*texture,VK_IMAGE_LAYOUT_SHADER_READ_ONLY_OPTIMAL,VK_ACCESS_SHADER_READ_BIT,stage);
        videoReads.restore(c->command);
        if (foreignStages) foreignReads.restore(c->command,foreignStages);
        recordPassFenceUpdates(*c);
        vkcheck(vkEndCommandBuffer(c->command), "vkEndCommandBuffer");
        c->timing.encode_ns = ns(start);
        if (submission) {
            for (auto *image : {target,resolve,depthTarget}) submission->remember(image);
            for (const auto &[image,stage] : sampledTextures) submission->remember(image);
            submission->add(c);
        } else {
            start = Clock::now();
            auto result = videoReads.submit(d->queue,c->command,c->fence,c->consumerSemaphores,c->consumerStages,c->producerSemaphore);
            c->timing.submit_ns = ns(start);
            if (result != VK_SUCCESS) {
                c->failure.store(result);
                c->state.store(MINE_GFX_COMMAND_FAILED);
                vkcheck(result, "vkQueueSubmit");
            }
            markPassFenceSignals(*c,PassFenceState::Submitted);
        }
        for(auto *image:{target,resolve}) {
            if(!image)continue;
            image->setUniformColorLayout(image->external ? VK_IMAGE_LAYOUT_GENERAL : image->samples!=VK_SAMPLE_COUNT_1_BIT ?
                VK_IMAGE_LAYOUT_COLOR_ATTACHMENT_OPTIMAL : VK_IMAGE_LAYOUT_TRANSFER_SRC_OPTIMAL);
            image->externalOwned=image->external;
            image->pendingUpload.reset();
            image->latestCommand=c;
        }
        for (const auto &[texture,stage] : sampledTextures) {
            texture->setUniformColorLayout(texture->external?VK_IMAGE_LAYOUT_GENERAL:VK_IMAGE_LAYOUT_SHADER_READ_ONLY_OPTIMAL);
            texture->pendingUpload.reset();
            if(texture->external)texture->externalOwned=true;
        }
        if(depthTarget)depthTarget->depthLayout=VK_IMAGE_LAYOUT_DEPTH_STENCIL_ATTACHMENT_OPTIMAL;
        if(submission)return;
        c->state.store(MINE_GFX_SUBMITTED);
        d->pending.push_back(c);
        d->stats.queue_submits++;
        d->stats.draws += c->draws.size();
        traceDrawStats(*d);
        d->notify();
        try {
            if(target&&target->external)publishAvailability(*c,*target);
            if(resolve&&resolve->external)publishAvailability(*c,*resolve);
            for(const auto &[texture,stage]:sampledTextures)if(texture->external)publishAvailability(*c,*texture);
        } catch(...) {
            if(target&&target->external)target->externalSyncFailed=true;
            if(resolve&&resolve->external)resolve->externalSyncFailed=true;
            for(const auto &[texture,stage]:sampledTextures)if(texture->external)texture->externalSyncFailed=true;
            throw;
        }

}
#include "event_api.inc"
extern "C" int mine_gfx_target_write_available(const mine_gfx_target *target) {
    if(!target)return 0;
    const auto &t=*target->object;
    std::lock_guard lock(t.owner->mutex);
    return !t.consumerHeld && !t.externalSyncFailed;
}
extern "C" int mine_gfx_target_external_modifier(const mine_gfx_target *target,uint64_t *modifier,char *diag,size_t cap) {
    return guarded(diag,cap,[&] {
        need(target && modifier,"invalid external modifier query");
        if(!target->object->external)throw Error(MINE_GFX_UNSUPPORTED,"target has no external modifier");
        *modifier=target->object->modifier;
    });
}
extern "C" int mine_gfx_target_interop_info(const mine_gfx_target*h,mine_gfx_interop_info*out,char*diag,size_t cap){
    return guarded(diag,cap,[&]{
        need(h&&out&&out->struct_size==sizeof(*out),"invalid target interop-info ABI");
        const auto&t=*h->object;mine_gfx_interop_info info{};info.struct_size=sizeof(info);
        if(t.external){info.external=1;info.render_major=t.owner->drm.renderMajor;info.render_minor=t.owner->drm.renderMinor;}
        *out=info;
    });
}
extern "C" int mine_gfx_command_for_peer_display(mine_gfx_command *h,mine_gfx_command **out,char *diag,size_t cap) {
    return mine_gfx_command_for_interactive_peer_display(h,0,out,diag,cap);
}
extern "C" int mine_gfx_command_for_interactive_peer_display(mine_gfx_command *h,int focused,mine_gfx_command **out,char *diag,size_t cap) {
    if(out)*out=nullptr;
    return guarded(diag,cap,[&] {
        need(h&&out,"missing display producer");
        auto d=h->object->owner;
        std::lock_guard lock(d->mutex);
        auto source=outputCommand(h->object);
        auto target=source->imageOutput();
        need(target&&target->latestCommand.lock()==source&&commandSubmitted(source->state.load()),"surface producer is no longer current");
        if (!target->peerAccessible) {
            auto mirror=target->displayMirror;
            if(!mirror)throw Error(MINE_GFX_UNSUPPORTED,"no peer-accessible IOSurface layout");
            if(!source->displayCopy||source->displayCopyVersion!=target->externalVersion||
               mirror->latestCommand.lock()!=source->displayCopy) {
                auto copy=std::make_shared<Command>();
                copy->owner=d;copy->target=mirror;
                copy->compute=std::make_shared<ComputeBatch>();copy->compute->device=d->device;
                ComputeOperation op;op.kind=ComputeOperation::ImageToImage;op.source=target;op.image=mirror;
                op.width=target->width;op.height=target->height;
                copy->compute->operations.push_back(std::move(op));
                commitCompute(copy);
                source->displayCopy=std::move(copy);
                source->displayCopyVersion=target->externalVersion;
                if(std::getenv("MINE_TRACE_GPU_UI"))
                    std::fprintf(stderr,"mine: cross-device IOSurface GPU layout copy %ux%u CPU-pixel-copy=0\n",target->width,target->height);
            }
            source=source->displayCopy;
        }
        *out=new mine_gfx_command{source};
        if (focused && d->peerReadyQueue && !d->peerQueueFailed) {
            auto now=Clock::now();
            d->peerActiveUntil=now+std::chrono::seconds(2);
            if (d->peerReadyDue==Clock::time_point::max()) {
                d->peerObservedSubmits=d->stats.queue_submits;
                d->peerReadyDue=now+std::chrono::seconds(1);
                d->notify();
            }
        }
    });
}
static void includeReaderFence(int &combined, int reader) {
    if (reader < 0) return;
    if (combined < 0) {
        combined = fcntl(reader, F_DUPFD_CLOEXEC, 0);
        if (combined < 0) throw Error(MINE_GFX_FAILED, "external reader sync_fd duplication failed");
        return;
    }
    sync_merge_data merge{};
    std::memcpy(merge.name, "Mine shared image", sizeof("Mine shared image"));
    merge.fd2 = reader;
    if (ioctl(combined, SYNC_IOC_MERGE, &merge) < 0)
        throw Error(MINE_GFX_FAILED, "external image fence merge failed");
    close(combined);
    combined = merge.fence;
}
static int exportDmabuf(mine_gfx_command*h,mine_gfx_dmabuf*out,bool write,char*diag,size_t cap){
    return guarded(diag,cap,[&]{
        need(h&&out&&out->struct_size==sizeof(*out),"invalid external-image output ABI");
        auto d=commandDevice(*h);std::lock_guard lock(d->mutex);auto c=outputCommand(h->object);
        auto image=c->imageOutput();need(image&&!c->tensor,"external export requires a packed image command");auto&t=*image;
        requireExternalSync(t);
        auto latest=t.latestCommand.lock();
        need(t.external&&t.externalOwned&&
             (write ? latest&&commandSubmitted(latest->state.load()) :
                      latest==c&&commandSubmitted(c->state.load())),
             "target is not the current exported producer image");
        need(!t.consumerHeld,"target already has an active external consumer");
        // The memory and plane layout are immutable. Duplicate the same dma-buf
        // on each lease, while exporting a fresh synchronization fence below.
        if(t.exportFd<0) {
            VkImageSubresource sub{VK_IMAGE_ASPECT_MEMORY_PLANE_0_BIT_EXT,0,0};
            VkSubresourceLayout layout{};
            vkGetImageSubresourceLayout(d->device,t.color.image,&sub,&layout);
            need(layout.offset<=UINT32_MAX&&layout.rowPitch<=UINT32_MAX,"DMA-BUF plane layout exceeds ABI");
            VkMemoryGetFdInfoKHR info{VK_STRUCTURE_TYPE_MEMORY_GET_FD_INFO_KHR};
            info.memory=t.color.memory;
            info.handleType=VK_EXTERNAL_MEMORY_HANDLE_TYPE_DMA_BUF_BIT_EXT;
            int fd=-1;
            vkcheck(d->getMemoryFd(d->device,&info,&fd),"vkGetMemoryFdKHR(DMA-BUF)");
            t.exportFd=fd;
            t.exportOffset=static_cast<uint32_t>(layout.offset);
            t.exportStride=static_cast<uint32_t>(layout.rowPitch);
            static std::atomic<uint64_t> nextAllocationKey{1};
            t.externalKey=nextAllocationKey.fetch_add(1,std::memory_order_relaxed);
        }
        mine_gfx_dmabuf value{};value.struct_size=sizeof(value);std::fill(std::begin(value.fds),std::end(value.fds),-1);value.sync_fd=-1;value.width=t.width;value.height=t.height;
        value.fourcc=t.format==80 ? DRM_FORMAT_ARGB8888 : t.format==115 ? DRM_FORMAT_ABGR16161616F : DRM_FORMAT_ABGR8888;
        value.modifier=t.modifier;value.plane_count=1;value.offsets[0]=t.exportOffset;value.strides[0]=t.exportStride;
        value.allocation_key=t.externalKey;
        if(t.peerAccessible)value.flags=MINE_GFX_DMABUF_SHARED_SYSTEM_MEMORY;
        struct Descriptors{mine_gfx_dmabuf&value;bool transferred=false;~Descriptors(){if(!transferred){for(int fd:value.fds)if(fd>=0)close(fd);if(value.sync_fd>=0)close(value.sync_fd);}}}descriptors{value};
        value.fds[0]=fcntl(t.exportFd,F_DUPFD_CLOEXEC,0);
        if(value.fds[0]<0)throw Error(MINE_GFX_FAILED,"DMA-BUF descriptor duplication failed");
        includeReaderFence(value.sync_fd,t.availabilityFd);
        if(write)for(const auto &reader:t.readers)includeReaderFence(value.sync_fd,reader->fd);
        if(std::getenv("MINE_TRACE_METAL_DRAWABLE")){
            struct stat st{};if(value.fds[0]>=0&&!fstat(value.fds[0],&st))std::fprintf(stderr,"mine: dmabuf export image=%p memory=%p ino=%llu\n",(void*)t.color.image,(void*)t.color.memory,(unsigned long long)st.st_ino);
        }
        d->activeExternalLeases.push_back(image);
        t.consumerHeld=true;t.consumerWrites=write;*out=value;descriptors.transferred=true;d->interopStats.exports++;
    });
}
extern "C" int mine_gfx_command_export_dmabuf(mine_gfx_command*h,mine_gfx_dmabuf*out,char*diag,size_t cap){
    return exportDmabuf(h,out,false,diag,cap);
}
extern "C" int mine_gfx_command_export_dmabuf_write(mine_gfx_command*h,mine_gfx_dmabuf*out,char*diag,size_t cap){
    return exportDmabuf(h,out,true,diag,cap);
}
static int releaseDmabuf(mine_gfx_command*h,int fd,bool wrote,char*diag,size_t cap){
    return guarded(diag,cap,[&]{
        need(h&&fd>=-1,"invalid consumer sync_fd");auto d=commandDevice(*h);std::lock_guard lock(d->mutex);auto c=outputCommand(h->object);auto t=c->imageOutput();
        need(t&&!c->tensor,"external release requires a packed image command");
        need(t->external&&t->externalOwned&&t->consumerHeld,"no active external consumer lease");
        need(!wrote||t->consumerWrites,"write requires a writable external consumer lease");
        auto reader=std::make_shared<ExternalRead>();reader->target=t;
        int availability=-1;
        if(fd>=0){reader->importFd=fcntl(fd,F_DUPFD_CLOEXEC,0);if(reader->importFd<0)throw Error(MINE_GFX_FAILED,"consumer sync_fd duplication failed");}
        if(wrote&&fd>=0){availability=fcntl(fd,F_DUPFD_CLOEXEC,0);if(availability<0)throw Error(MINE_GFX_FAILED,"writer sync_fd duplication failed");}
        // Ownership of the original fd transfers only after every allocation
        // which can fail. The reaper retains image/device until GL signals it.
        try {
            t->readers.push_back(reader);
            try{d->externalReads.push_back(reader);}catch(...){t->readers.pop_back();throw;}
        } catch(...) {if(availability>=0)close(availability);throw;}
        if(wrote){
            if(t->availabilityFd>=0)close(t->availabilityFd);
            t->availabilityFd=availability;
            ++t->externalVersion;
        }
        reader->fd=fd;t->consumerHeld=false;t->consumerWrites=false;d->interopStats.consumer_releases++;d->notify();
        auto&active=d->activeExternalLeases;
        active.erase(std::remove(active.begin(),active.end(),t),active.end());
    });
}
extern "C" int mine_gfx_command_release_dmabuf(mine_gfx_command*h,int fd,char*diag,size_t cap){
    return releaseDmabuf(h,fd,false,diag,cap);
}
extern "C" int mine_gfx_command_release_dmabuf_write(mine_gfx_command*h,int fd,char*diag,size_t cap){
    return releaseDmabuf(h,fd,true,diag,cap);
}
extern "C" uint64_t mine_gfx_command_external_version(mine_gfx_command*h) {
    if(!h)return 0;
    auto d=h->object->owner;std::lock_guard lock(d->mutex);
    try{const auto image=outputCommand(h->object)->imageOutput();return image?image->externalVersion:0;}
    catch(...){return 0;}
}
extern "C" int mine_gfx_command_finish(mine_gfx_command *h, uint64_t timeout, char *diag,
                                       size_t cap) {
    return guarded(diag, cap, [&]() {
        need(h, "null command");
        auto c = h->object;
        std::lock_guard finish(c->finishMutex);
        const auto start = Clock::now();
        auto state = c->state.load();
        if (state == commandQueued || state == MINE_GFX_ENCODING) {
            waitForCommandSubmission(c, timeout);
            state = c->state.load();
        }
        if(!c->children.empty()){
            if(state==MINE_GFX_COMMAND_FAILED)throw Error(MINE_GFX_FAILED,"compound submission failed; submitted leaves remain retained");
            for(auto&child:c->children){uint64_t elapsed=ns(start),remaining=mine_sequence::remaining(timeout,elapsed);mine_gfx_command leaf{child};char text[2048]{};int status=mine_gfx_command_finish(&leaf,remaining,text,sizeof(text));if(status){if(status!=MINE_GFX_TIMEOUT)c->state.store(MINE_GFX_COMMAND_FAILED);throw Error(status,text);}}
            c->state.store(MINE_GFX_COMPLETED);return;
        }
        need(!c->scale||!c->scale->failed,"scale transaction failed");
        if (state == MINE_GFX_COMMAND_FAILED)
            throw Error(MINE_GFX_FAILED, "submitted command failed");
        // Completion is published only after a successful fence observation.
        // The retained command never resets or resubmits that fence.
        if (state == MINE_GFX_COMPLETED)
            return;
        auto *batch = c->batchCompletion.get();
        auto r = batch ? batch->result.load() : VK_NOT_READY;
        if (r == VK_NOT_READY) {
            const auto waitStart = Clock::now();
            const auto budget = mine_sequence::remaining(timeout, ns(start));
            const auto fence = c->completionFence();
            r = vkWaitForFences(c->owner->device, 1, &fence, VK_TRUE, budget);
            const auto elapsed = ns(waitStart);
            {
                std::lock_guard lock(c->owner->mutex);
                c->timing.wait_ns += elapsed;
                c->owner->stats.fence_waits++;
            }
            if (batch && (r == VK_SUCCESS || r == VK_ERROR_DEVICE_LOST)) batch->result.store(r);
        }
        if (r == VK_TIMEOUT)
            throw Error(MINE_GFX_TIMEOUT, "fence timeout; work remains retained/in flight");
        c->failure.store(r);
        c->state.store(r == VK_SUCCESS ? MINE_GFX_COMPLETED : MINE_GFX_COMMAND_FAILED);
        vkcheck(r, "vkWaitForFences");
    });
}
static std::shared_ptr<Command> submitReadback(const std::shared_ptr<Command> &source,
                                              std::shared_ptr<Buffer> buffer,size_t rowBytes,
                                              bool reusedImport=false) {
    auto d=source->owner;
    auto image=source->imageOutput();
    need(bool(image),"readback source has no image");
    auto &t=*image;
    auto q=std::make_shared<Command>();
    q->owner=d;
    q->target=std::move(image);
    q->readback=std::move(buffer);
    d->reservePending(1);
    const bool reused=acquireCommandResources(q);
    if(t.external)createAvailabilitySemaphore(*q);
    VkCommandBufferBeginInfo begin{VK_STRUCTURE_TYPE_COMMAND_BUFFER_BEGIN_INFO};
    begin.flags=VK_COMMAND_BUFFER_USAGE_ONE_TIME_SUBMIT_BIT;
    vkcheck(vkBeginCommandBuffer(q->command,&begin),"begin readback command");
    if(t.external) {
        acquireExternalColor(*q,t,VK_IMAGE_LAYOUT_TRANSFER_SRC_OPTIMAL,VK_ACCESS_TRANSFER_READ_BIT,
                             VK_PIPELINE_STAGE_TRANSFER_BIT);
    } else if(t.colorLayouts) {
        transitionMixedColor(q->command,t,VK_IMAGE_LAYOUT_TRANSFER_SRC_OPTIMAL,
                             VK_ACCESS_TRANSFER_READ_BIT,VK_PIPELINE_STAGE_TRANSFER_BIT);
    } else {
        const auto [srcStage, srcAccess] = layoutSyncSource(t.colorLayout);
        VkImageMemoryBarrier image{VK_STRUCTURE_TYPE_IMAGE_MEMORY_BARRIER};
        image.srcAccessMask=srcAccess;
        image.dstAccessMask=VK_ACCESS_TRANSFER_READ_BIT;
        image.oldLayout=t.colorLayout;
        image.newLayout=VK_IMAGE_LAYOUT_TRANSFER_SRC_OPTIMAL;
        image.srcQueueFamilyIndex=image.dstQueueFamilyIndex=VK_QUEUE_FAMILY_IGNORED;
        image.image=t.color.image;
        image.subresourceRange=t.colorRange();
        vkCmdPipelineBarrier(q->command,srcStage,VK_PIPELINE_STAGE_TRANSFER_BIT,
                             0,0,nullptr,0,nullptr,1,&image);
    }
    VkBufferImageCopy region{};
    region.bufferRowLength=static_cast<uint32_t>(rowBytes/colorPixelBytes(t.format));
    region.imageSubresource={VK_IMAGE_ASPECT_COLOR_BIT,0,0,1};
    region.imageExtent={t.width,t.height,1};
    vkCmdCopyImageToBuffer(q->command,t.color.image,VK_IMAGE_LAYOUT_TRANSFER_SRC_OPTIMAL,
                           q->readback->buffer,1,&region);
    VkBufferMemoryBarrier host{VK_STRUCTURE_TYPE_BUFFER_MEMORY_BARRIER};
    host.srcAccessMask=VK_ACCESS_TRANSFER_WRITE_BIT;
    host.dstAccessMask=VK_ACCESS_HOST_READ_BIT;
    host.srcQueueFamilyIndex=host.dstQueueFamilyIndex=VK_QUEUE_FAMILY_IGNORED;
    host.buffer=q->readback->buffer;
    host.size=VK_WHOLE_SIZE;
    vkCmdPipelineBarrier(q->command,VK_PIPELINE_STAGE_TRANSFER_BIT,VK_PIPELINE_STAGE_HOST_BIT,0,
                         0,nullptr,1,&host,0,nullptr);
    if(t.external)releaseExternalColor(*q,t,VK_IMAGE_LAYOUT_TRANSFER_SRC_OPTIMAL,VK_ACCESS_TRANSFER_READ_BIT,
                                       VK_PIPELINE_STAGE_TRANSFER_BIT);
    vkcheck(vkEndCommandBuffer(q->command),"end readback command");
    VkSubmitInfo submit{VK_STRUCTURE_TYPE_SUBMIT_INFO};
    submit.waitSemaphoreCount=q->consumerSemaphores.size();
    submit.pWaitSemaphores=q->consumerSemaphores.data();
    submit.pWaitDstStageMask=q->consumerStages.data();
    submit.commandBufferCount=1;
    submit.pCommandBuffers=&q->command;
    if(t.external) {
        submit.signalSemaphoreCount=1;
        submit.pSignalSemaphores=&q->producerSemaphore;
    }
    vkcheck(vkQueueSubmit(d->queue,1,&submit,q->fence),"submit readback command");
    q->state.store(MINE_GFX_SUBMITTED);
    d->pending.push_back(q);
    if(q->readback->hostMemory)q->readback->hostMemory->pending=q;
    d->stats.queue_submits++;
    d->notify();
    if(t.external) {
        try {publishAvailability(*q,t);}
        catch(...) {
            if(q->readback->hostMemory)q->readback->hostMemory->failed.store(true);
            throw;
        }
    } else t.setUniformColorLayout(VK_IMAGE_LAYOUT_TRANSFER_SRC_OPTIMAL);
    const uint64_t bytes=uint64_t(t.width)*t.height*colorPixelBytes(t.format);
    d->interopStats.cpu_readbacks++;
    d->interopStats.cpu_readback_bytes+=bytes;
    if(std::getenv("MINE_TRACE_GPU_UI"))
        std::fprintf(stderr,"mine: explicit IOSurface CPU access bytes=%llu (not presentation) backing=%s resources=%s import=%s\n",
                     (unsigned long long)bytes,q->readback->hostMemory?"direct-host":"staging",
                     reused?"reused":"new",q->readback->hostMemory?(reusedImport?"reused":"new"):"none");
    return q;
}
static std::shared_ptr<Target> readbackTarget(const Command &source) {
    need(!source.scale||!source.scale->failed,"scale transaction failed");
    auto image=source.imageOutput();
    need(image&&!image->tensor&&!image->half&&
         image->samples==VK_SAMPLE_COUNT_1_BIT,"command requires a readable single-sample color output");
    return image;
}
static void checkReadbackProducer(const std::shared_ptr<Command> &source, const Target &target) {
    auto state=source->state.load();
    need(target.latestCommand.lock()==source&&commandSubmitted(state)&&
         (target.external?target.externalOwned:target.colorLayout!=VK_IMAGE_LAYOUT_UNDEFINED),
         "on-demand CPU access requires the current image producer");
}
extern "C" int mine_gfx_command_readback(mine_gfx_command *h, void *data, size_t bytes,
                                         uint64_t timeout, char *diag, size_t cap) {
    if (!h || !data)
        return guarded(diag, cap,
                       [&]() { throw Error(MINE_GFX_INVALID, "invalid readback args"); });
    auto c = h->object;
    if(!c->children.empty()){mine_gfx_command leaf;int status=guarded(diag,cap,[&]{std::lock_guard lock(c->owner->mutex);need(commandSubmitted(c->state.load()),"compound producer is not successfully submitted");leaf.object=outputCommand(c);});return status?status:mine_gfx_command_readback(&leaf,data,bytes,timeout,diag,cap);}
    std::shared_ptr<Command> copy;
    std::shared_ptr<Buffer> readback;
    int prepare=guarded(diag,cap,[&]{
        std::lock_guard serial(c->finishMutex);
        auto d=c->owner;std::lock_guard lock(d->mutex);const auto image=readbackTarget(*c);auto&t=*image;
        requireExternalSync(t);
        need(!t.consumerHeld||(!t.consumerWrites&&c->readback&&c->readbackVersion==t.externalVersion),
            "CPU access during active external consumer lease");
        if(!c->readback||c->readbackVersion!=t.externalVersion){
            checkReadbackProducer(c,t);
            need(bytes==uint64_t(t.width)*t.height*colorPixelBytes(t.format),"readback byte extent mismatch");
            auto q=submitReadback(c,allocateBuffer(d,bytes,0,VK_BUFFER_USAGE_TRANSFER_DST_BIT),0);
            c->readback=q->readback;c->readbackCommand=q;
            c->readbackVersion=t.externalVersion;
        }
        need(bytes==c->readback->size,"readback byte extent mismatch");
        copy=c->readbackCommand;readback=c->readback;
    });
    if(prepare)return prepare;
    mine_gfx_command copyHandle{copy};
    int result = mine_gfx_command_finish(copy?&copyHandle:h, timeout, diag, cap);
    if (result)
        return result;
    memcpy(data, readback->mapped, bytes);
    return MINE_GFX_OK;
}
extern "C" int mine_gfx_host_memory_create(size_t bytes,mine_gfx_host_memory **out,void **address,
                                            size_t *allocation) {
    if(!out||!address||!allocation)return MINE_GFX_INVALID;
    *out=nullptr;
    *address=nullptr;
    *allocation=0;
    return guarded(nullptr,0,[&]{
        const long pageSize=sysconf(_SC_PAGESIZE);
        need(pageSize>0&&bytes&&bytes<=SIZE_MAX-size_t(pageSize-1),"invalid host memory extent");
        const size_t page=size_t(pageSize);
        auto memory=std::make_shared<HostMemory>();
        memory->size=bytes;
        memory->allocation=((bytes+page-1)/page)*page;
        void *pointer=nullptr;
        // Large video surfaces get zero-filled pages on demand. Keep small
        // surfaces in the allocator so they can share its existing pages.
        if(memory->allocation>=512*1024) {
            void *mapping=mmap(nullptr,memory->allocation,PROT_READ|PROT_WRITE,
                               MAP_PRIVATE|MAP_ANONYMOUS,-1,0);
            if(mapping!=MAP_FAILED) {
                pointer=mapping;
                memory->mapped=true;
            }
        }
        if(!memory->mapped) {
            if(posix_memalign(&pointer,page,memory->allocation))
                throw Error(MINE_GFX_FAILED,"host memory allocation failed");
            std::memset(pointer,0,memory->allocation);
        }
        memory->bytes=pointer;
        auto handle=std::make_unique<mine_gfx_host_memory>();
        handle->object=std::move(memory);
        *address=handle->object->bytes;
        *allocation=handle->object->allocation;
        *out=handle.release();
    });
}
static int waitHostMemory(HostMemory &memory,uint64_t timeout,char *diag,size_t cap,
                          std::shared_ptr<Command> work={}) {
    if(!work)work=memory.pending.lock();
    if(work) {
        mine_gfx_command command{work};
        int status=mine_gfx_command_finish(&command,timeout,diag,cap);
        if(status==MINE_GFX_TIMEOUT)return status;
        if(status)memory.failed.store(true);
        memory.pending.reset();
    }
    if(!memory.failed.load())return MINE_GFX_OK;
    if(diag&&cap&&!*diag)std::snprintf(diag,cap,"host memory readback failed");
    return MINE_GFX_FAILED;
}
extern "C" int mine_gfx_host_memory_wait(mine_gfx_host_memory *handle,uint64_t timeout) {
    if(!handle)return MINE_GFX_INVALID;
    return guarded(nullptr,0,[&]{
        auto &memory=*handle->object;
        std::lock_guard lock(memory.mutex);
        int status=waitHostMemory(memory,timeout,nullptr,0);
        if(status)throw Error(status,"host memory readback wait failed");
    });
}
extern "C" void mine_gfx_host_memory_destroy(mine_gfx_host_memory *handle) {
    delete handle;
}
extern "C" int mine_gfx_command_readback_host(mine_gfx_command *handle,mine_gfx_host_memory *destination,
                                               size_t rowBytes,uint64_t timeout,char *diag,size_t cap) {
    if(!handle||!destination)return MINE_GFX_INVALID;
    if(diag&&cap)diag[0]=0;
    return guarded(diag,cap,[&]{
        auto memory=destination->object;
        std::lock_guard lock(memory->mutex);
        const auto start=Clock::now();
        char waitError[256]={0};
        if(int status=waitHostMemory(*memory,timeout,waitError,sizeof(waitError)))
            throw Error(status,waitError);
        auto source=handle->object;
        auto d=source->owner;
        if(!source->children.empty()) {
            std::lock_guard lock(d->mutex);
            auto state=source->state.load();
            need(commandSubmitted(state),
                 "compound producer is not successfully submitted");
            source=outputCommand(source);
        }
        std::shared_ptr<Command> submitted;
        {
            std::lock_guard serial(source->finishMutex);
            std::lock_guard queue(d->mutex);
            const auto image=readbackTarget(*source);
            auto &target=*image;
            requireExternalSync(target);
            if(target.consumerHeld)
                throw Error(MINE_GFX_UNSUPPORTED,"active external consumer requires the ordinary readback path");
            const size_t pixel=colorPixelBytes(target.format);
            if(target.arrayLength!=1||!target.height||rowBytes%pixel||rowBytes<size_t(target.width)*pixel||
               rowBytes>UINT32_MAX||rowBytes>memory->size/target.height)
                throw Error(MINE_GFX_UNSUPPORTED,"host readback layout is unsupported");
            if(source->readback&&source->readbackVersion==target.externalVersion)
                throw Error(MINE_GFX_UNSUPPORTED,"the current producer already has a cached CPU readback");
            checkReadbackProducer(source,target);
            const uint64_t length=uint64_t(rowBytes)*target.height;
            auto &buffer=destination->readbackBuffer;
            const bool reused=buffer && buffer->owner==d && buffer->size>=length;
            if (!reused) {
                // The prior readback completed above. Release the old import
                // before changing device or growing the Vulkan buffer range.
                buffer.reset();
                auto imported=importHostBuffer(d,memory->bytes,memory->allocation,length,
                                               VK_BUFFER_USAGE_TRANSFER_DST_BIT);
                imported->hostMemory=memory;
                buffer=std::move(imported);
            }
            submitted=submitReadback(source,buffer,rowBytes,reused);
        }
        if(int status=waitHostMemory(*memory,mine_sequence::remaining(timeout,ns(start)),
                                     waitError,sizeof(waitError),std::move(submitted)))
            throw Error(status,waitError);
    });
}
extern "C" int mine_gfx_command_state(const mine_gfx_command*c){if(!c)return -1;std::lock_guard lock(c->object->owner->mutex);return commandStateLocked(c->object);}
extern "C" mine_gfx_timing mine_gfx_command_timing(const mine_gfx_command *h) {
    if (!h)
        return {};
    auto c = h->object;
    std::lock_guard lock(c->owner->mutex);
    if(!c->children.empty()){mine_gfx_timing total{};for(auto&child:c->children){total.encode_ns+=child->timing.encode_ns;total.submit_ns+=child->timing.submit_ns;total.wait_ns+=child->timing.wait_ns;}return total;}
    return c->timing;
}
extern "C" void mine_gfx_command_destroy(mine_gfx_command *c) {
    delete c;
}
extern "C" void mine_gfx_live_objects(uint64_t out[6]) {
    if (out)
        for (unsigned i = 0; i < 6; i++)
            out[i] = live[i].load();
}
#include "tensor_api.inc"

#include "scale_api.inc"
#include "temporal_scale_api.inc"

#include "compute_api.inc"

#include "sequence_api.inc"

#include "half_api.inc"
