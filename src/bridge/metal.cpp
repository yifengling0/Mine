// SPDX-License-Identifier: MIT -- real Vulkan device and MSL compiler bridge.
#include "../../sdk/include/mine/metal_abi.h"
#include <mine_msl.h>
#include <mine_metallib.h>
#include "../../sdk/include/mine/color_program.h"
#include "../../experimental/metal/src/compute_layout.hpp"
#include <array>
#include <cstdio>
#include <ctime>
#include <map>
#include <mine_gfx.h>
#include <mine_tensor.h>
#include "../../experimental/metal/src/sha256.hpp"
#include "../platform/ui_gpu.hpp"
#ifdef MINE_HAVE_CGL_VIDEO
#include "../platform/video_present.hpp"
#endif
#include "../platform/drm_adapter.hpp"
#include "../platform/decode_devices.hpp"
#include "../platform/decode_metal.hpp"
#include "../platform/metal_surface_interop.hpp"
#include <unistd.h>
#include <algorithm>
#include <atomic>
#include <cstring>
#include <cstdlib>
#include <future>
#include <memory>
#include <mutex>
#include <optional>
#include <set>
#include <stdexcept>
#include <string>
#include <tuple>
#include <unordered_map>
#include <vector>
namespace mine {
namespace {
struct Failure { int code;std::string text; };
void require(bool value,int code,const char *message) {if(!value)throw Failure{code,message};}
int gfxStatus(int status) {
    if(status==MINE_GFX_UNSUPPORTED)return MINE_METAL_UNSUPPORTED;
    if(status==MINE_GFX_INVALID)return MINE_METAL_INVALID;
    if(status==MINE_GFX_TIMEOUT)return MINE_METAL_TIMEOUT;
    if(status==MINE_GFX_ARCHIVE_MISS)return MINE_METAL_ARCHIVE_MISS;
    return MINE_METAL_BACKEND;
}
/* Env-gated timing so a slow guest-visible pipeline build can be attributed to
 * the compile step (MSL/AIR) or the Vulkan pipeline step without changing any
 * behaviour when the trace is off. */
struct MetalTiming {
    std::string what;
    uint64_t start;
    explicit MetalTiming(std::string w):what(std::move(w)),start(enabled()?now():0){}
    ~MetalTiming(){
        if(what.empty()||!start)return;
        std::fprintf(stderr,"mine: metal timing %s ms=%.3f\n",what.c_str(),(now()-start)/1e6);
    }
    static bool enabled(){static const bool on=std::getenv("MINE_TRACE_METAL_TIMING")!=nullptr;return on;}
    static uint64_t now(){timespec t{};clock_gettime(CLOCK_MONOTONIC,&t);return uint64_t(t.tv_sec)*1000000000u+uint64_t(t.tv_nsec);}
};
void diagnostic(char *out,size_t cap,const char *text) noexcept {
    if(out && cap){size_t n=std::min(cap-1,std::strlen(text));std::memcpy(out,text,n);out[n]=0;}
}
template<class F> int guarded(char *out,size_t cap,F body) noexcept {
    diagnostic(out,cap,"");
    try{body();return MINE_METAL_OK;}
    catch(const Failure &e){diagnostic(out,cap,e.text.c_str());return e.code;}
    catch(const std::exception &e){diagnostic(out,cap,e.what());return MINE_METAL_INTERNAL;}
    catch(...){diagnostic(out,cap,"Mine Metal: unknown Native exception");return MINE_METAL_INTERNAL;}
}
enum class Kind {Device,Queue,Library,Function,Pipeline,Buffer,Texture,Command,ComputePipeline,Sampler,SurfaceMemory,Event,Archive,EventHandle,Heap,PassFence,TemporalScaler};
struct Object {Kind kind;explicit Object(Kind k):kind(k){} virtual ~Object()=default;};
struct SurfaceMemory final : Object {
    mine_gfx_host_memory *value=nullptr;
    SurfaceMemory():Object(Kind::SurfaceMemory){}
    ~SurfaceMemory(){mine_gfx_host_memory_destroy(value);}
};
struct LibraryData;
struct CachedLibraryData {
    std::shared_future<std::shared_ptr<LibraryData>> result;
    uint64_t lastUse;
    bool ready;
};
struct Device final:Object {
    mine_gfx_device *graphics=nullptr;
    std::shared_ptr<mine_gfx_peer_wake> peerWake;
    bool supportsVideo=false;
    Device():Object(Kind::Device){}
    ~Device(){if(graphics)mine_gfx_device_destroy(graphics);}
};
struct Archive final : Object {
    std::shared_ptr<Device> device;
    mine_gfx_pipeline_archive *value = nullptr;
    explicit Archive(std::shared_ptr<Device> d) : Object(Kind::Archive),device(std::move(d)) {}
    ~Archive() { mine_gfx_archive_destroy(value); }
};
bool videoRequested() {
    const char *video=std::getenv("MINE_VT_VULKAN_VIDEO");
    const char *vaapi=std::getenv("MINE_VAAPI_DEVICE");
    return (!video||std::strcmp(video,"0")!=0)&&!(vaapi&&*vaapi);
}
uint32_t graphicsFlags() {
    const char *sharing=std::getenv("MINE_METAL_ZERO_COPY");
    return (std::getenv("MINE_METAL_VALIDATION")?MINE_GFX_VALIDATION:0)|
           ((!sharing||std::strcmp(sharing,"0")!=0)?MINE_GFX_EXTERNAL_OPTIONAL:0);
}
std::shared_ptr<Device> sharedDevice(const uint8_t *uuid,uint32_t flags,bool videoOnly,char *diag,size_t cap) {
    const bool video=videoRequested();
    if(videoOnly && !video)return {};
    std::array<uint8_t,16> id;
    std::copy_n(uuid,id.size(),id.begin());
    static std::mutex mutex;
    static std::map<std::pair<std::array<uint8_t,16>,uint32_t>,std::weak_ptr<Device>> devices;
    std::lock_guard lock(mutex);
    auto &slot=devices[{id,flags|(video?MINE_GFX_VIDEO_DECODE:0)}];
    if(auto current=slot.lock())return (!videoOnly || current->supportsVideo)?current:nullptr;
    auto device=std::make_shared<Device>();
    if(video && !mine_gfx_device_create_adapter(uuid,flags|MINE_GFX_VIDEO_DECODE,&device->graphics,nullptr,0))
        device->supportsVideo=true;
    else if(videoOnly || mine_gfx_device_create_adapter(uuid,flags,&device->graphics,diag,cap))return {};
    if (auto *wake=mine_gfx_peer_wake_create(device->graphics))
        device->peerWake={wake,mine_gfx_peer_wake_destroy};
    slot=device;
    return device;
}
// Guest queues use the same Vulkan device as their buffers and textures.
// Separate Metal queues may serialize on its VkQueue. Device information comes
// from this device too, without constructing an unused second VkDevice.
struct Queue final:Object {
    std::shared_ptr<Device> device;std::mutex mutex;
    explicit Queue(std::shared_ptr<Device> d):Object(Kind::Queue),device(std::move(d)){}
};
struct Event final : Object {
    std::shared_ptr<Device> device;
    mine_gfx_event *value = nullptr;
    explicit Event(std::shared_ptr<Device> d) : Object(Kind::Event), device(std::move(d)) {}
    ~Event() { mine_gfx_event_destroy(value); }
};
struct PassFence final : Object {
    std::shared_ptr<Device> device;
    mine_gfx_pass_fence *value=nullptr;
    explicit PassFence(std::shared_ptr<Device> owner) : Object(Kind::PassFence),device(std::move(owner)) {}
    ~PassFence() { mine_gfx_pass_fence_destroy(value); }
};
struct EventHandle final : Object {
    std::shared_ptr<Device> device;
    mine_gfx_event_handle *value = nullptr;
    EventHandle() : Object(Kind::EventHandle) {}
    ~EventHandle() { mine_gfx_event_handle_destroy(value); }
};
struct ArgumentBufferLayout {
    mine_air_argument_buffer_info info{};
    std::vector<mine_air_argument_buffer_member> members;
};
struct Entry {
    std::string name;uint32_t type;mine_msl_module *module=nullptr;
    size_t binaryIndex=0;
    std::shared_ptr<mine_air_library> linkedKernelLibrary;
    std::optional<std::array<uint8_t,mine::sha256Size>> linkedKernelIdentity;
    // Share AIR modules between devices that use the same shader options.
    std::mutex argumentLayoutMutex;
    std::map<uint32_t,ArgumentBufferLayout> argumentLayouts;
    std::mutex computeMutex;
    std::map<std::pair<uint32_t,std::array<uint32_t,3>>,std::shared_ptr<mine_air_module>> computeModules;
    std::mutex renderMutex;
    std::map<std::weak_ptr<Entry>,std::shared_ptr<mine_air_render_pair>,std::owner_less<>> renderPairs;
    std::shared_ptr<mine_air_render_pair> vertexOnly;
    std::optional<std::vector<mine_shader_input_attribute>> binaryAttributes;
    std::unique_ptr<mine_color_program> colorProgram;
    ~Entry(){mine_msl_module_destroy(module);}
};
// Cached shader data does not retain the bridge Device, so device-local reuse
// cannot form a Device -> Library -> Device ownership cycle. Gfx programs retain
// their own native GPU owner until eviction and pending command retirement.
struct LibraryData {
    std::vector<std::shared_ptr<Entry>> entries;
    mine_msl_library *parsed=nullptr;
    mine_metallib_library *container=nullptr;
    ~LibraryData(){mine_msl_library_destroy(parsed);mine_metallib_library_destroy(container);}
};
struct Library final:Object {
    std::shared_ptr<Device> device;
    std::shared_ptr<LibraryData> data;
    std::vector<std::shared_ptr<Entry>> &entries;
    mine_msl_library *&parsed;
    mine_metallib_library *&container;
    explicit Library(std::shared_ptr<Device> d,std::shared_ptr<LibraryData> payload=std::make_shared<LibraryData>())
        :Object(Kind::Library),device(std::move(d)),data(std::move(payload)),entries(data->entries),parsed(data->parsed),container(data->container){}
};
struct LibraryKey {
    char kind{};
    uint64_t configuration{};
    uint64_t a{},b{},size{};
    bool operator==(const LibraryKey &o) const {
        return kind==o.kind && configuration==o.configuration && a==o.a && b==o.b && size==o.size;
    }
};
struct LibraryKeyHash {
    size_t operator()(const LibraryKey &k) const {
        return size_t(k.a ^ k.b ^ k.size ^ k.configuration ^ uint64_t((unsigned char)k.kind));
    }
};
static LibraryKey libraryKey(char kind,uint64_t configuration,const void *bytes,size_t count) {
    auto *s=static_cast<const unsigned char *>(bytes);
    uint64_t a=14695981039346656037ull,b=0x9ae16a3b2f90404full;
    size_t i=0;
    for(;i+16<=count;i+=16){
        uint64_t w0=0,w1=0;
        std::memcpy(&w0,s+i,8);
        std::memcpy(&w1,s+i+8,8);
        a=(a^w0)*1099511628211ull;
        b=(b^w1)*0x100000001b3ull;
    }
    for(;i<count;i++){
        a=(a^s[i])*1099511628211ull;
        b=(b^s[i])*0x100000001b3ull;
    }
    return {kind,configuration,a^count,b,count};
}
// Parsed metallib/MSL is device-independent. Dual GPU (iGPU+dGPU) shares one
// process-global table so Intel and NVIDIA do not reparse the same bytes.
constexpr size_t maxGlobalLibraries=32;
static std::mutex globalLibraryMutex;
static std::unordered_map<LibraryKey,CachedLibraryData,LibraryKeyHash> globalLibraries;
static uint64_t globalLibraryClock=0;
template<class Build>
std::shared_ptr<Library> cachedLibrary(std::shared_ptr<Device> device,char kind,const void *bytes,size_t count,Build build,uint64_t configuration=0) {
    const auto key = libraryKey(kind, configuration, bytes, count);
    std::optional<std::promise<std::shared_ptr<LibraryData>>> producer;
    std::shared_future<std::shared_ptr<LibraryData>> result;
    {
        std::lock_guard lock(globalLibraryMutex);
        auto found = globalLibraries.find(key);
        if (found != globalLibraries.end()) {
            result = found->second.result;
            found->second.lastUse = ++globalLibraryClock;
        } else {
            result = producer.emplace().get_future().share();
            globalLibraries.emplace(key, CachedLibraryData{result, ++globalLibraryClock, false});
        }
    }
    if (!producer) return std::make_shared<Library>(device, result.get());
    try {
        auto library = std::make_shared<Library>(device);
        build(*library);
        std::lock_guard lock(globalLibraryMutex);
        producer->set_value(library->data);
        auto &entry = globalLibraries.at(key);
        entry.ready = true;
        entry.lastUse = ++globalLibraryClock;
        // Keep concurrent parses in the table until all their callers can
        // obtain the result. Completed entries share the same LRU across GPUs.
        while (globalLibraries.size() > maxGlobalLibraries) {
            auto oldest = globalLibraries.end();
            for (auto it = globalLibraries.begin(); it != globalLibraries.end(); ++it)
                if (it->second.ready && (oldest == globalLibraries.end() ||
                                         it->second.lastUse < oldest->second.lastUse)) oldest = it;
            if (oldest == globalLibraries.end()) break;
            globalLibraries.erase(oldest);
        }
        return library;
    } catch (...) {
        std::lock_guard lock(globalLibraryMutex);
        globalLibraries.erase(key);
        producer->set_exception(std::current_exception());
        throw;
    }
}
struct Function final:Object {
    std::shared_ptr<Library> library;std::shared_ptr<Entry> entry;mine_msl_module *module=nullptr;
    std::shared_ptr<mine_air_render_specialization> specialization;
    struct LinkedStage {
        std::vector<std::shared_ptr<LibraryData>> providers;
        std::shared_ptr<Function> function;
    };
    std::mutex linkMutex;
    std::vector<LinkedStage> linkedStages;
    std::shared_ptr<mine_air_module> air;
    uint32_t computeFlags=MINE_AIR_DISPATCH_GUARD | MINE_AIR_DISPATCH_REGIONS;
    bool airCacheHit=false;
    Function(std::shared_ptr<Library> l,std::shared_ptr<Entry> e,mine_msl_module *m)
        :Object(Kind::Function),library(std::move(l)),entry(std::move(e)),module(m){}
    ~Function(){mine_msl_module_destroy(module);}
};
// Compiled variants for different function constants or providers cannot share an Entry.
std::shared_ptr<Entry> specializedEntry(const std::shared_ptr<Entry> &entry) {
    if (entry->type!=3) return entry;
    auto kernel=std::make_shared<Entry>();
    kernel->type=entry->type;
    kernel->name=entry->name;
    kernel->binaryIndex=entry->binaryIndex;
    return kernel;
}
std::shared_ptr<Function>binaryFunction(std::shared_ptr<Library>,std::shared_ptr<Entry>);
int airStatus(int);
struct Pipeline final:Object {
    struct Slot {uint32_t kind,index,bytes;bool storage=false;};
    std::shared_ptr<Device> device;mine_gfx_pipeline *value=nullptr;
    bool legacyVertexStorage=false,legacyFragmentStorage=false;
    uint32_t shaderFetchStreams=0;
    std::vector<Slot> slots;
    std::shared_ptr<Function> vertex,fragment;
    std::shared_ptr<mine_air_render_pair> air;
    Pipeline(std::shared_ptr<Device> d,mine_gfx_pipeline *v)
        :Object(Kind::Pipeline),device(std::move(d)),value(v){}
    ~Pipeline(){if(value)mine_gfx_pipeline_destroy(value);}
};
struct Sampler final:Object {
    std::shared_ptr<Device> device;mine_gfx_sampler *value=nullptr;
    explicit Sampler(std::shared_ptr<Device> d):Object(Kind::Sampler),device(std::move(d)){}
    ~Sampler(){mine_gfx_sampler_destroy(value);}
};
struct Buffer final:Object {
    std::shared_ptr<Device> device;mine_gfx_buffer *value=nullptr;
    Buffer(std::shared_ptr<Device> d,mine_gfx_buffer *v):Object(Kind::Buffer),device(std::move(d)),value(v){}
    ~Buffer(){if(value)mine_gfx_buffer_destroy(value);}
};
struct Heap final : Object {
    std::shared_ptr<Device> device;
    mine_gfx_heap *value = nullptr;
    explicit Heap(std::shared_ptr<Device> owner) : Object(Kind::Heap), device(std::move(owner)) {}
    ~Heap() { mine_gfx_heap_destroy(value); }
};
struct Texture final:Object {
 std::shared_ptr<Device> device;mine_gfx_target *value=nullptr;uint32_t width,height,format;
 Texture(std::shared_ptr<Device>d,mine_gfx_target*v,uint32_t w,uint32_t h,uint32_t f):Object(Kind::Texture),device(std::move(d)),value(v),width(w),height(h),format(f){}
 ~Texture(){mine_gfx_target_destroy(value);}
};
struct MetalTemporalScaler final:Object {
 std::shared_ptr<Device> device;
 mine_gfx_temporal_scaler *value=nullptr;
 explicit MetalTemporalScaler(std::shared_ptr<Device> owner):Object(Kind::TemporalScaler),device(std::move(owner)){}
 ~MetalTemporalScaler(){mine_gfx_temporal_destroy(value);}
};
struct Command final:Object {
    std::shared_ptr<Device> device;std::shared_ptr<Texture> texture;mine_gfx_command *value=nullptr;unsigned mode=1;
    std::mutex inlineComputeMutex;
    std::vector<mine_gfx_inline_slice> inlineCompute;
    Command(std::shared_ptr<Device> d,mine_gfx_command *v):Object(Kind::Command),device(std::move(d)),value(v){}
    ~Command(){if(value)mine_gfx_command_destroy(value);}
};
std::mutex handlesMutex;
std::unordered_map<uint64_t,std::shared_ptr<Object>> handles;
uint64_t nextHandle=1;
template<class T> std::shared_ptr<T> lookup(uint64_t h,Kind kind) {
    std::lock_guard lock(handlesMutex);auto it=handles.find(h);
    require(it!=handles.end()&&it->second->kind==kind,MINE_METAL_INVALID,"Mine Metal: invalid or wrong-kind handle");
    return std::static_pointer_cast<T>(it->second);
}
uint64_t save(std::shared_ptr<Object> object) {
    std::lock_guard lock(handlesMutex);
    require(nextHandle!=0,MINE_METAL_INTERNAL,"Mine Metal: handle space exhausted");
    uint64_t h=nextHandle++;handles.emplace(h,std::move(object));return h;
}
struct ArchiveUse {
    std::vector<std::shared_ptr<Archive>> owners;
    std::vector<mine_gfx_pipeline_archive *> archives;
    mine_gfx_archive_use options{};
    ArchiveUse(const mine_metal_archive_request *request,const std::shared_ptr<Device> &device) {
        if (!request) return;
        require(request->count<=MINE_METAL_ARCHIVE_MAX_SOURCES && (!request->count || request->archives) &&
                !(request->flags&~(MINE_METAL_ARCHIVE_CAPTURE|MINE_METAL_ARCHIVE_STRICT)),
                MINE_METAL_INVALID,"invalid Metal binary archive request");
        owners.reserve(request->count);
        archives.reserve(request->count);
        for (uint32_t i=0; i<request->count; ++i) {
            auto archive=lookup<Archive>(request->archives[i],Kind::Archive);
            require(archive->device==device,MINE_METAL_INVALID,"Metal binary archive belongs to a different device");
            archives.push_back(archive->value);
            owners.push_back(std::move(archive));
        }
        options={archives.data(),archives.size(),(request->flags&MINE_METAL_ARCHIVE_CAPTURE)!=0,
                 (request->flags&MINE_METAL_ARCHIVE_STRICT)!=0};
    }
};
int archiveCreate(uint64_t device,const void *data,size_t size,uint64_t *out,char *diag,size_t cap) {
    if (out) *out=0;
    return guarded(diag,cap,[&] {
        require(out && (!size || data),MINE_METAL_INVALID,"invalid binary archive input");
        auto archive=std::make_shared<Archive>(lookup<Device>(device,Kind::Device));
        int status=mine_gfx_archive_create(archive->device->graphics,data,size,&archive->value,diag,cap);
        if (status) throw Failure{gfxStatus(status),diag && cap && *diag ? diag : "binary archive creation failed"};
        *out=save(std::move(archive));
    });
}
int archiveData(uint64_t handle,void *data,size_t capacity,size_t *size,char *diag,size_t cap) {
    if (size) *size=0;
    return guarded(diag,cap,[&] {
        auto archive=lookup<Archive>(handle,Kind::Archive);
        int status=mine_gfx_archive_data(archive->value,data,capacity,size,diag,cap);
        if (status) throw Failure{gfxStatus(status),diag && cap && *diag ? diag : "binary archive serialization failed"};
    });
}
void fill(const Entry &entry,const mine_msl_module *module,mine_metal_function_info *out) {
    require(out&&out->struct_size==sizeof(*out),MINE_METAL_INVALID,"Mine Metal: function info ABI size mismatch");
    mine_metal_function_info result{};
    result.struct_size=sizeof(result);
    result.function_type=entry.type;
    if (module) {
        size_t count=0;
        auto words=mine_msl_module_words(module,&count);
        require(words&&count,MINE_METAL_INTERNAL,"Mine Metal: compiled entry has no SPIR-V");
        result.word_count=count;
    }
    require(entry.name.size()<sizeof(result.name),MINE_METAL_UNSUPPORTED,"Mine Metal: entry name exceeds bridge ABI");
    std::memcpy(result.name,entry.name.c_str(),entry.name.size()+1);
    *out=result;
}
std::shared_ptr<Function> sourceFunction(const std::shared_ptr<Library> &library,const std::shared_ptr<Entry> &entry,
                                        const mine_shader_constant *values,size_t count,mine_metal_function_info *info) {
    require(info&&info->struct_size==sizeof(*info),MINE_METAL_INVALID,"Mine Metal: function info ABI size mismatch");
    const uint32_t stage=entry->type==3?MINE_MSL_COMPUTE:
                         entry->type==1?MINE_MSL_VERTEX:MINE_MSL_FRAGMENT;
    mine_msl_options options{sizeof(options),stage,0,0};
    mine_msl_module *raw=nullptr;
    char message[4096]{};
    int status=mine_msl_compile_stage_with_constants(library->parsed,entry->name.c_str(),&options,values,count,
                                                     &raw,message,sizeof(message));
    std::unique_ptr<mine_msl_module,decltype(&mine_msl_module_destroy)> module(raw,mine_msl_module_destroy);
    if (status) throw Failure{MINE_METAL_COMPILE,message};
    require(raw,MINE_METAL_INTERNAL,"Mine Metal: source compiler returned no module");
    fill(*entry,raw,info);
    auto function=std::make_shared<Function>(library,entry,raw);
    module.release();
    return function;
}
void fillDeviceInfo(const Device &device,mine_metal_device_info *info) {
    auto native=mine_gfx_device_info(device.graphics);
    mine_metal_device_info result{};
    result.struct_size=info->struct_size;result.vendor=native.vendor;result.device=native.device;
    result.api_version=native.api_version;result.driver_version=native.driver_version;
    std::memcpy(result.name,native.name,sizeof(result.name));result.name[sizeof(result.name)-1]=0;
    if (result.struct_size >= MINE_METAL_DEVICE_INFO_V2_SIZE) {
        mine_gfx_threadgroup_limits limits{};
        if (!mine_gfx_compute_threadgroup_limits(device.graphics, &limits)) {
            result.max_threadgroup_memory_length = limits.memory_bytes;
            std::copy_n(limits.local, 3, result.max_threads_per_threadgroup);
        }
    }
    if (result.struct_size == sizeof(result)) {
        mine_gfx_capabilities caps{};
        if (!mine_gfx_device_capabilities(device.graphics, &caps)) {
            result.recommended_max_working_set_size = caps.recommended_working_set_bytes;
            result.max_buffer_length = caps.max_buffer_bytes;
            result.capability_flags = caps.feature_flags;
            result.max_texture_dimension_2d = caps.max_texture_dimension_2d;
        }
    }
    std::memcpy(info, &result, result.struct_size);
}
int deviceList(mine_gfx_adapter *out,size_t capacity,size_t *count,char *d,size_t cap) {
    int result=mine_gfx_device_list(0,out,capacity,count,d,cap);
    if(result==MINE_GFX_OK)return MINE_METAL_OK;
    return result==MINE_GFX_INVALID?MINE_METAL_INVALID:MINE_METAL_BACKEND;
}
int deviceCreateAdapter(const uint8_t *uuid,uint64_t *out,mine_metal_device_info *info,char *d,size_t cap) {
    if(out)*out=0;
    return guarded(d,cap,[&]{
        require(out && info && mine_metal_device_info_size_valid(info->struct_size) && uuid,
                MINE_METAL_INVALID, "Mine Metal: invalid device output or UUID");
        char message[512]{};
        auto device=sharedDevice(uuid,graphicsFlags(),false,message,sizeof(message));
        if(!device)throw Failure{MINE_METAL_BACKEND,"Mine Metal graphics device: "+std::string(message)};
        fillDeviceInfo(*device,info);
        *out=save(device);
    });
}
int deviceCreate(uint32_t vendor,uint64_t *out,mine_metal_device_info *info,char *d,size_t cap) {
    if(out)*out=0;
    if(!out || !info || !mine_metal_device_info_size_valid(info->struct_size)){
        diagnostic(d,cap,"Mine Metal: invalid device output/ABI size");
        return MINE_METAL_INVALID;
    }
    mine_gfx_adapter adapters[16]{};size_t count=0;
    if(mine_gfx_device_list(vendor,adapters,16,&count,d,cap))return MINE_METAL_BACKEND;
    if(!count){diagnostic(d,cap,"Mine Metal: requested hardware graphics device unavailable");return MINE_METAL_UNSUPPORTED;}
    const size_t n=std::min(count,size_t(16));
    size_t index=0;
    for(size_t i=0;i<n;i++) if(!adapters[i].low_power){index=i;break;}
    const auto preferred=metal_preferred_registry_id();
    for(size_t i=0;i<n&&preferred;++i)if(adapters[i].registry_id==preferred){index=i;break;}
    return deviceCreateAdapter(adapters[index].uuid,out,info,d,cap);
}
int deviceInfo(uint64_t h,mine_metal_device_info *info,char *d,size_t cap) {
    return guarded(d,cap,[&]{
        require(info && mine_metal_device_info_size_valid(info->struct_size),
                MINE_METAL_INVALID, "Mine Metal: device info ABI size mismatch");
        fillDeviceInfo(*lookup<Device>(h,Kind::Device),info);
    });
}
int deviceSampleTimestamps(uint64_t handle, uint64_t *cpu, uint64_t *gpu) {
    return guarded(nullptr, 0, [&] {
        auto device = lookup<Device>(handle, Kind::Device);
        const int status = mine_gfx_device_sample_timestamps(device->graphics, cpu, gpu);
        if (status)
            throw Failure{status == MINE_GFX_UNSUPPORTED ? MINE_METAL_UNSUPPORTED : MINE_METAL_BACKEND,
                          "Vulkan timestamp calibration unavailable"};
    });
}
uint64_t deviceAllocatedSize(uint64_t handle) {
    std::lock_guard lock(handlesMutex);
    const auto found = handles.find(handle);
    if (found == handles.end() || found->second->kind != Kind::Device) return 0;
    const auto &device = static_cast<const Device &>(*found->second);
    return mine_gfx_device_allocated_size(device.graphics);
}
int queueCreate(uint64_t h,uint64_t *out,char *d,size_t cap) {
    if(out)*out=0;
    return guarded(d,cap,[&]{require(out,MINE_METAL_INVALID,"Mine Metal: null queue output");
        *out=save(std::make_shared<Queue>(lookup<Device>(h,Kind::Device)));});
}
template<bool shared>
int eventCreate(uint64_t device, uint64_t *out, char *diag, size_t cap) {
    if (out) *out = 0;
    return guarded(diag, cap, [&] {
        require(out, MINE_METAL_INVALID, "Metal event needs an output handle");
        auto event = std::make_shared<Event>(lookup<Device>(device, Kind::Device));
        const auto create = shared ? mine_gfx_shared_event_create : mine_gfx_event_create;
        const int status = create(event->device->graphics, &event->value, diag, cap);
        if (status)
            throw Failure{gfxStatus(status), diag && cap && *diag ? diag : "Metal event creation failed"};
        *out = save(event);
    });
}
int eventHandleCreate(uint64_t eventHandle, uint64_t *out, char *diag, size_t cap) {
    if (out) *out = 0;
    return guarded(diag, cap, [&] {
        require(out, MINE_METAL_INVALID, "Metal event handle needs an output");
        auto event = lookup<Event>(eventHandle, Kind::Event);
        auto handle = std::make_shared<EventHandle>();
        handle->device = event->device;
        const int status = mine_gfx_event_handle_create(event->value, &handle->value, diag, cap);
        if (status)
            throw Failure{gfxStatus(status), diag && cap && *diag ? diag : "Metal event handle creation failed"};
        *out = save(handle);
    });
}
int eventHandleEncode(uint64_t id, mine_metal_event_token *token, char *diag, size_t cap) {
    static_assert(sizeof(mine_metal_event_token) == MINE_GFX_EVENT_TOKEN_SIZE);
    return guarded(diag, cap, [&] {
        auto handle = lookup<EventHandle>(id, Kind::EventHandle);
        const int status = mine_gfx_event_handle_encode(handle->value, token, sizeof(*token), diag, cap);
        if (status)
            throw Failure{gfxStatus(status), diag && cap && *diag ? diag : "Metal event handle encoding failed"};
    });
}
int eventHandleDecode(const mine_metal_event_token *token, uint64_t *out, char *diag, size_t cap) {
    if (out) *out = 0;
    return guarded(diag, cap, [&] {
        require(out, MINE_METAL_INVALID, "decoding the Metal event handle needs an output");
        auto handle = std::make_shared<EventHandle>();
        const int status = mine_gfx_event_handle_decode(token, sizeof(*token), &handle->value, diag, cap);
        if (status)
            throw Failure{gfxStatus(status), diag && cap && *diag ? diag : "Metal event handle decoding failed"};
        *out = save(handle);
    });
}
int eventHandleOpen(uint64_t device, uint64_t id, uint64_t *out, char *diag, size_t cap) {
    if (out) *out = 0;
    return guarded(diag, cap, [&] {
        require(out, MINE_METAL_INVALID, "opening the Metal event handle needs an output");
        auto handle = lookup<EventHandle>(id, Kind::EventHandle);
        auto event = std::make_shared<Event>(lookup<Device>(device, Kind::Device));
        const int status = mine_gfx_event_handle_open(event->device->graphics, handle->value,
                                                       &event->value, diag, cap);
        if (status)
            throw Failure{gfxStatus(status), diag && cap && *diag ? diag : "Metal event handle open failed"};
        *out = save(event);
    });
}
int eventGetValue(uint64_t eventHandle, uint64_t *value, char *diag, size_t cap) {
    if (value) *value = 0;
    return guarded(diag, cap, [&] {
        require(value, MINE_METAL_INVALID, "Metal event get_value needs output");
        auto event = lookup<Event>(eventHandle, Kind::Event);
        const int status = mine_gfx_event_get_value(event->value, value, diag, cap);
        if (status)
            throw Failure{gfxStatus(status), diag && cap && *diag ? diag : "Metal event get_value failed"};
    });
}
int eventSetValue(uint64_t eventHandle, uint64_t value, char *diag, size_t cap) {
    return guarded(diag, cap, [&] {
        auto event = lookup<Event>(eventHandle, Kind::Event);
        const int status = mine_gfx_event_set_value(event->value, value, diag, cap);
        if (status)
            throw Failure{gfxStatus(status), diag && cap && *diag ? diag : "Metal event set_value failed"};
    });
}
int eventWaitValue(uint64_t eventHandle, uint64_t value, uint64_t timeout, uint64_t *signaled,
                   char *diag, size_t cap) {
    if (signaled) *signaled = 0;
    return guarded(diag, cap, [&] {
        auto event = lookup<Event>(eventHandle, Kind::Event);
        const int status = mine_gfx_event_wait_value(event->value, value, timeout, signaled, diag, cap);
        if (status)
            throw Failure{gfxStatus(status), diag && cap && *diag ? diag : "Metal event wait_value failed"};
    });
}
int libraryCreateOptions(uint64_t h,const void *source,size_t length,const mine_metal_source_options *options,uint64_t *out,char *d,size_t cap) {
    if(out)*out=0;
    return guarded(d,cap,[&]{
        require(out&&source&&length&&options&&options->struct_size==sizeof(*options)&&!options->reserved&&options->fast_math_enabled<=1,
                MINE_METAL_INVALID,"Mine Metal: invalid MSL source/compile-options ABI");
        mine_msl_source_options compilerOptions{sizeof(compilerOptions),options->language_version,options->fast_math_enabled,0};
        uint64_t configuration=(uint64_t(options->language_version)<<32)|options->fast_math_enabled;
        auto library=cachedLibrary(lookup<Device>(h,Kind::Device),'S',source,length,[&](Library &object){
        auto *library=&object;
        mine_msl_library *raw=nullptr;char text[4096]{};
        int status=mine_msl_parse_library_options(source,length,&compilerOptions,&raw,text,sizeof(text));
        std::unique_ptr<mine_msl_library,decltype(&mine_msl_library_destroy)> parsed(raw,mine_msl_library_destroy);
        if(status)throw Failure{status==MINE_MSL_UNSUPPORTED?MINE_METAL_UNSUPPORTED:MINE_METAL_COMPILE,text};
        auto count=mine_msl_library_entry_count(parsed.get());
        require(count>0,MINE_METAL_COMPILE,"Mine Metal: source has no admitted entry");
        for(size_t i=0;i<count;++i) {
            const char *name=mine_msl_library_entry_name(parsed.get(),i);int stage=mine_msl_library_entry_stage(parsed.get(),i);
            require(name&&(stage==MINE_MSL_VERTEX||stage==MINE_MSL_FRAGMENT||stage==MINE_MSL_COMPUTE),
                    MINE_METAL_UNSUPPORTED,"Mine Metal: unsupported MSL entry stage");
            auto entry=std::make_shared<Entry>();
            entry->name=name;
            entry->type=stage==MINE_MSL_COMPUTE?3:stage==MINE_MSL_VERTEX?1:2;
            if (!mine_msl_library_entry_has_function_constants(parsed.get(),i)) {
                mine_msl_options options{sizeof(options),static_cast<uint32_t>(stage),0,0};
                status=mine_msl_compile_stage(parsed.get(),name,&options,&entry->module,text,sizeof(text));
                if(status)throw Failure{status==MINE_MSL_UNSUPPORTED?MINE_METAL_UNSUPPORTED:MINE_METAL_COMPILE,text};
            }
            library->entries.push_back(std::move(entry));
        }
        library->parsed=parsed.release();
        },configuration);
        *out=save(library);
    });
}
int libraryCreate(uint64_t h,const void *source,size_t length,uint64_t *out,char *d,size_t cap) {
    mine_metal_source_options options{sizeof(options),MINE_MSL_LANGUAGE_1_2,1,0};
    return libraryCreateOptions(h,source,length,&options,out,d,cap);
}

int libraryCount(uint64_t h,uint64_t *out,char *d,size_t cap) {
    return guarded(d,cap,[&]{require(out,MINE_METAL_INVALID,"Mine Metal: null count output");
        *out=lookup<Library>(h,Kind::Library)->entries.size();});
}
int libraryEntry(uint64_t h,uint64_t i,mine_metal_function_info *out,char *d,size_t cap) {
    return guarded(d,cap,[&]{auto l=lookup<Library>(h,Kind::Library);
        require(i<l->entries.size(),MINE_METAL_NOT_FOUND,"Mine Metal: entry index not found");
        const auto &entry=*l->entries[i];
        fill(entry,entry.module,out);});
}
int functionCreate(uint64_t h,const char *name,uint64_t *out,mine_metal_function_info *info,char *d,size_t cap) {
    if(out)*out=0;
    MetalTiming timing(std::string("function ")+(name?name:"?"));
    return guarded(d,cap,[&]{require(out&&name,MINE_METAL_INVALID,"Mine Metal: null function name/output");
        auto l=lookup<Library>(h,Kind::Library);
        auto it=std::find_if(l->entries.begin(),l->entries.end(),[&](auto &e){return e->name==name;});
        require(it!=l->entries.end(),MINE_METAL_NOT_FOUND,"Mine Metal: function not found");
        if(l->container){
            auto function=(*it)->type==3?binaryFunction(l,*it):std::make_shared<Function>(l,*it,nullptr);
            fill(**it,nullptr,info);
            if(function->air){size_t bytes=0;mine_air_module_words(function->air.get(),&bytes);info->word_count=bytes/4;}
            *out=save(function);
            return;
        }
        *out=save(sourceFunction(l,*it,nullptr,0,info));
    });
}
int functionCreateConstants(uint64_t handle,const char *name,const mine_shader_constant *values,size_t count,
        uint64_t *out,mine_metal_function_info *info,char *diagnostic,size_t capacity) {
    if (out) *out=0;
    return guarded(diagnostic,capacity,[&] {
        require(out && info && name && (!count || values) && count<=SIZE_MAX/sizeof(*values),
                MINE_METAL_INVALID,"invalid Metal function specialization arguments");
        for (size_t index=0;index<count;++index) {
            const auto &value=values[index];
            require(value.struct_size==sizeof(value) && value.abi_version==MINE_SHADER_CONSTANT_ABI &&
                    !(value.flags&~MINE_SHADER_CONSTANT_NAMED) && !value.reserved[0] && !value.reserved[1] &&
                    value.byte_count && value.byte_count==mine_shader_constant_type_size(value.data_type) &&
                    std::memchr(value.name,0,sizeof(value.name)) &&
                    ((value.flags&MINE_SHADER_CONSTANT_NAMED)?value.name[0]!=0:value.index<=65535),
                    MINE_METAL_INVALID,"invalid typed Metal function constant record");
        }
        auto library=lookup<Library>(handle,Kind::Library);
        auto entry=std::find_if(library->entries.begin(),library->entries.end(),[&](const auto &value){return value->name==name;});
        require(entry!=library->entries.end(),MINE_METAL_NOT_FOUND,"Mine Metal: function not found");
        if (!library->container) {
            MetalTiming timing(std::string("function ")+name);
            *out=save(sourceFunction(library,*entry,values,count,info));
            return;
        }
        if ((*entry)->type!=1 && (*entry)->type!=2 && !count) {
            int status=functionCreate(handle,name,out,info,diagnostic,capacity);
            if (status) throw Failure{status,diagnostic && *diagnostic?diagnostic:"Metal function creation failed"};
            return;
        }
        require((*entry)->type>=1 && (*entry)->type<=3,MINE_METAL_UNSUPPORTED,
                "AIR function constants require a binary pipeline stage");
        size_t bytes=0;
        auto *source=mine_metallib_entry_air(library->container,(*entry)->binaryIndex,&bytes);
        mine_air_render_input input{source,bytes,(*entry)->name.c_str(),nullptr};
        mine_air_render_specialization *raw=nullptr;
        char message[4096]{};
        int status=mine_air_render_specialize(&input,values,count,&raw,message,sizeof(message));
        if (status) throw Failure{airStatus(status),message};
        std::shared_ptr<mine_air_render_specialization> specialized(raw,mine_air_render_specialization_destroy);
        auto function=std::make_shared<Function>(library,specializedEntry(*entry),nullptr);
        function->specialization=std::move(specialized);
        if ((*entry)->type==3 && mine_gfx_compute_supports_formatless_image_writes(library->device->graphics))
            function->computeFlags|=MINE_AIR_BIND_TEXTURE_FORMATS;
        fill(**entry,nullptr,info);
        *out=save(std::move(function));
    });
}
int functionColorProgram(uint64_t handle,mine_color_program *out,char *diag,size_t capacity) {
    return guarded(diag,capacity,[&] {
        require(out,MINE_METAL_INVALID,"missing color program output");
        auto function=lookup<Function>(handle,Kind::Function);
        auto &entry=*function->entry;
        require(entry.type==MINE_METALLIB_VISIBLE+1 && function->library->container,
                MINE_METAL_UNSUPPORTED,"a binary visible Metal color function is required");
        std::lock_guard lock(entry.renderMutex);
        if (!entry.colorProgram) {
            size_t bytes=0;
            auto *air=mine_metallib_entry_air(function->library->container,entry.binaryIndex,&bytes);
            auto program=std::make_unique<mine_color_program>();
            char text[512]{};
            int status=mine_air_color_function(air,bytes,entry.name.c_str(),program.get(),text,sizeof(text));
            if (status) throw Failure{airStatus(status),text};
            entry.colorProgram=std::move(program);
        }
        *out=*entry.colorProgram;
    });
}
int functionInputAttributes(uint64_t handle,mine_shader_input_attribute *out,size_t capacity,size_t *count,
        char *diag,size_t diagCapacity) {
    if (count) *count=0;
    return guarded(diag,diagCapacity,[&] {
        require(out&&count,MINE_METAL_INVALID,"Metal stage inputs require output storage");
        auto function=lookup<Function>(handle,Kind::Function);
        auto &entry=*function->entry;
        require(entry.type==1||entry.type==2,MINE_METAL_INVALID,"Metal stage input query requires a render function");
        if (function->specialization) {
            mine_air_render_input input{};
            require(!mine_air_render_specialization_input(function->specialization.get(),&input),
                    MINE_METAL_INTERNAL,"specialized AIR input is unavailable");
            int status=mine_air_render_input_attributes(&input,entry.type==1?MINE_MSL_VERTEX:MINE_MSL_FRAGMENT,
                                                        out,capacity,count,diag,diagCapacity);
            if (status) throw Failure{airStatus(status),diag && *diag?diag:"specialized AIR attributes failed"};
            return;
        }
        if (function->module) {
            size_t n=0;
            auto *attributes=mine_msl_module_input_attributes(function->module,&n);
            require(n<=capacity,MINE_METAL_INVALID,"Metal stage input output is too small");
            if (n) std::copy_n(attributes,n,out);
            *count=n;
            return;
        }
        std::lock_guard lock(entry.renderMutex);
        if (!entry.binaryAttributes) {
            std::array<mine_shader_input_attribute,31> attributes{};
            size_t n=0;
            char message[4096]{};
            int status=mine_metallib_input_attributes(function->library->container,entry.binaryIndex,
                                                        attributes.data(),attributes.size(),&n,message,sizeof(message));
            if (status) throw Failure{airStatus(status),message};
            entry.binaryAttributes.emplace(attributes.begin(),attributes.begin()+n);
        }
        require(entry.binaryAttributes->size()<=capacity,MINE_METAL_INVALID,"Metal stage input output is too small");
        std::copy(entry.binaryAttributes->begin(),entry.binaryAttributes->end(),out);
        *count=entry.binaryAttributes->size();
    });
}
int functionWords(uint64_t h,uint32_t *words,uint64_t capacity,uint64_t *count,char *d,size_t cap) {
    return guarded(d,cap,[&]{require(count,MINE_METAL_INVALID,"Mine Metal: null word count");
        auto f=lookup<Function>(h,Kind::Function);require(f->air||f->module,MINE_METAL_UNSUPPORTED,"AIR graphics is linked per render pipeline");size_t n=0;const uint32_t*p=nullptr;if(f->air){p=mine_air_module_words(f->air.get(),&n);n/=4;}else p=mine_msl_module_words(f->module,&n);*count=n;
        if(!words){require(capacity==0,MINE_METAL_INVALID,"Mine Metal: null word output with nonzero capacity");return;}
        require(capacity>=n,MINE_METAL_INVALID,"Mine Metal: SPIR-V output capacity too small");std::memcpy(words,p,n*sizeof(uint32_t));});
}
int functionMetrics(uint64_t h,mine_metal_compile_metrics *out,char *d,size_t cap) {
    return guarded(d,cap,[&]{require(out,MINE_METAL_INVALID,"Mine Metal: null metrics output");
        auto f=lookup<Function>(h,Kind::Function);if(f->air){
            auto m=mine_air_module_metrics(f->air.get());
            if(f->airCacheHit) *out={0,0,0,1,m.reserved};
            else *out={m.parse_ns,m.lower_ns+m.emit_ns,m.validate_ns,m.cache_hit,m.reserved};
            return;
        }require(f->module,MINE_METAL_UNSUPPORTED,"AIR graphics is linked per render pipeline");
        auto m=mine_msl_module_metrics(f->module);
        *out={m.parse_ns,m.lower_emit_ns,m.validate_ns,m.cache_hit,m.reserved};});
}
mine_air_render_input renderInput(const Function &function) {
    mine_air_render_input input{};
    if (function.specialization) {
        require(!mine_air_render_specialization_input(function.specialization.get(), &input),
                MINE_METAL_INTERNAL, "specialized AIR input is unavailable");
    } else {
        input.bytes = mine_metallib_entry_air(function.library->container, function.entry->binaryIndex,
                                               &input.byte_count);
        input.entry = function.entry->name.c_str();
    }
    return input;
}

int binaryMetadata(uint64_t handle, uint32_t index, uint32_t *kind, uint32_t *count,
                   char *name, size_t capacity) {
    return guarded(nullptr, 0, [&] {
        auto library = lookup<Library>(handle, Kind::Library);
        require(name || !capacity, MINE_METAL_INVALID, "invalid binary metadata output");
        auto *container = library->container;
        if (kind) *kind = mine_metallib_is_dynamic(container) ? 1u : 0u;
        if (count) *count = uint32_t(mine_metallib_dependency_count(container));
        const char *value = "";
        if (index != UINT32_MAX) {
            value = mine_metallib_dependency_name(container, index);
            require(value, MINE_METAL_INVALID, "Metal library dependency index out of range");
        } else if (container) {
            value = mine_metallib_install_name(container);
        }
        if (name) {
            size_t size = std::strlen(value) + 1;
            require(size <= capacity, MINE_METAL_INVALID, "Metal library metadata string is too long");
            std::memcpy(name, value, size);
        }
    });
}

int argumentBufferLayout(uint64_t handle,uint32_t bufferIndex,mine_air_argument_buffer_info *info,
        mine_air_argument_buffer_member *members,size_t capacity,size_t *count,char *diagnostic,size_t diagnosticCapacity) {
    if (count) *count=0;
    if (info) *info={};
    return guarded(diagnostic,diagnosticCapacity,[&] {
        require(info && count && (members || !capacity) && bufferIndex<31,MINE_METAL_INVALID,
                "invalid Metal argument buffer layout query");
        auto function=lookup<Function>(handle,Kind::Function);
        require(function->library->container,MINE_METAL_UNSUPPORTED,"argument buffer reflection requires binary AIR");
        auto &entry=*function->entry;
        std::lock_guard lock(entry.argumentLayoutMutex);
        auto found=entry.argumentLayouts.find(bufferIndex);
        if (found==entry.argumentLayouts.end()) {
            size_t length=0;
            const void *bytes=mine_metallib_entry_air(function->library->container,entry.binaryIndex,&length);
            ArgumentBufferLayout layout;
            size_t total=0;
            char message[1024]{};
            int status=mine_air_argument_buffer_layout(bytes,length,entry.name.c_str(),bufferIndex,
                &layout.info,nullptr,0,&total,message,sizeof(message));
            if (status) throw Failure{airStatus(status),message};
            layout.members.resize(total);
            if (total) {
                status=mine_air_argument_buffer_layout(bytes,length,entry.name.c_str(),bufferIndex,
                    &layout.info,layout.members.data(),total,&total,message,sizeof(message));
                if (status) throw Failure{airStatus(status),message};
            }
            found=entry.argumentLayouts.emplace(bufferIndex,std::move(layout)).first;
        }
        const auto &layout=found->second;
        *info=layout.info;
        *count=layout.members.size();
        if (members) {
            require(capacity>=*count,MINE_METAL_INVALID,"Metal argument buffer member output is too small");
            std::copy(layout.members.begin(),layout.members.end(),members);
        }
    });
}

int functionLink(uint64_t handle, const uint64_t *libraryHandles, size_t count, uint64_t *out,
                 char *diagnostic, size_t capacity) {
    if (out) *out = 0;
    return guarded(diagnostic, capacity, [&] {
        require(out && (!count || libraryHandles), MINE_METAL_INVALID, "invalid Metal stage link arguments");
        auto function = lookup<Function>(handle, Kind::Function);
        std::vector<std::shared_ptr<LibraryData>> providers;
        for (size_t i = 0; i < count; ++i) {
            auto library = lookup<Library>(libraryHandles[i], Kind::Library);
            require(library->device == function->library->device && mine_metallib_is_dynamic(library->container),
                    MINE_METAL_INVALID, "Metal preloaded library must be dynamic and belong to the stage device");
            if (std::find(providers.begin(), providers.end(), library->data) == providers.end())
                providers.push_back(library->data);
        }
        if (providers.empty() || !function->library->container) {
            *out = save(function);
            return;
        }
        require(function->entry->type >= 1 && function->entry->type <= 3, MINE_METAL_UNSUPPORTED,
                "dynamic Metal linkage requires a binary pipeline stage");
        std::lock_guard lock(function->linkMutex);
        const auto cached = std::find_if(function->linkedStages.begin(), function->linkedStages.end(),
            [&](const Function::LinkedStage &record) { return record.providers == providers; });
        if (cached != function->linkedStages.end()) {
            *out = save(cached->function);
            return;
        }
        std::vector<mine_air_link_input> modules;
        for (const auto &provider : providers) {
            // A metallib can describe dozens of exported symbols backed by one AIR module.
            std::set<std::pair<uint64_t, uint64_t>> included;
            for (size_t i = 0; i < mine_metallib_entry_count(provider->container); ++i) {
                mine_metallib_entry info{};
                require(!mine_metallib_get_entry(provider->container, i, &info), MINE_METAL_INTERNAL,
                        "unreadable dynamic Metal library entry");
                if (info.function_type != MINE_METALLIB_EXTERN ||
                    !included.emplace(info.bitcode_offset, info.bitcode_size).second) continue;
                size_t size = 0;
                const void *bytes = mine_metallib_entry_air(provider->container, i, &size);
                modules.push_back({bytes, size});
            }
        }
        const auto source = renderInput(*function);
        mine_air_render_specialization *result = nullptr;
        char error[2048]{};
        int status = mine_air_render_link(&source, modules.data(), modules.size(), &result, error, sizeof(error));
        if (status) throw Failure{airStatus(status), error};
        std::shared_ptr<mine_air_render_specialization> specialized(result, mine_air_render_specialization_destroy);
        auto linked = std::make_shared<Function>(function->library, specializedEntry(function->entry), nullptr);
        linked->computeFlags = function->computeFlags;
        linked->specialization = std::move(specialized);
        if (function->linkedStages.size() == 8) function->linkedStages.erase(function->linkedStages.begin());
        function->linkedStages.push_back({std::move(providers), linked});
        *out = save(linked);
    });
}

std::shared_ptr<mine_air_render_pair> renderPair(const Function &vertex,const Function *fragment) {
    if (vertex.specialization || (fragment && fragment->specialization)) {
        auto v=renderInput(vertex),f=fragment?renderInput(*fragment):mine_air_render_input{};
        mine_air_render_pair *raw=nullptr;
        char error[4096]{};
        // The common compiler caches by specialized bitcode identity. Never
        // use Entry-only keys for functions with different constant values.
        int status=mine_air_render_compile_pair(&v,fragment?&f:nullptr,&raw,error,sizeof(error));
        if (status) throw Failure{airStatus(status),error};
        return {raw,mine_air_render_pair_destroy};
    }
    auto &entry=*vertex.entry;
    std::lock_guard lock(entry.renderMutex);
    if(fragment) {
        if (auto hit=entry.renderPairs.find(fragment->entry);hit!=entry.renderPairs.end()) return hit->second;
        std::erase_if(entry.renderPairs,[](const auto &item){return item.first.expired();});
    } else if(entry.vertexOnly) return entry.vertexOnly;
    mine_air_render_pair *raw=nullptr;
    char error[4096]{};
    int status=mine_metallib_compile_render_pair(vertex.library->container,entry.name.c_str(),
            fragment?fragment->library->container:nullptr,fragment?fragment->entry->name.c_str():nullptr,
            &raw,error,sizeof(error));
    if(status)throw Failure{airStatus(status),error};
    std::shared_ptr<mine_air_render_pair> pair(raw,mine_air_render_pair_destroy);
    if(fragment) {
        // Bound metadata/SPIR-V reuse per retained vertex function.
        if(entry.renderPairs.size()>=16)entry.renderPairs.erase(entry.renderPairs.begin());
        entry.renderPairs.emplace(fragment->entry,pair);
    } else entry.vertexOnly=pair;
    return pair;
}
int renderPipelineArchive(uint64_t vh,uint64_t fh,const mine_metal_render_options *o,
        const mine_metal_vertex_attribute *a,uint64_t *out,char *d,size_t cap,
        const mine_metal_archive_request *request) {
    if(out)*out=0;
    MetalTiming timing(std::string("render_pipeline vertex=")+(vh?"1":"0")+" fragment="+(fh?"1":"0"));
    return guarded(d,cap,[&]{
        require(out&&o&&o->struct_size==sizeof(*o)&&(!o->attribute_count||a)&&o->attribute_count<=31,
                MINE_METAL_INVALID,"Mine Metal: invalid render pipeline descriptor");
        const bool discard=(o->reserved[2]&MINE_GFX_RASTER_DISCARD)!=0;
        auto v=lookup<Function>(vh,Kind::Function);
        auto f=fh?lookup<Function>(fh,Kind::Function):nullptr;
        require(!f||v->library->device==f->library->device,MINE_METAL_INVALID,"Mine Metal: functions belong to different devices");
        require(v->entry->type==1&&(!f?discard:f->entry->type==2),MINE_METAL_INVALID,
                "Mine Metal: render pipeline requires a vertex function and a fragment function for rasterization");
        if(discard) f.reset();
        bool binary=v->library->container&&(!f||f->library->container);
        require(binary||(v->module&&(!f||f->module)),MINE_METAL_UNSUPPORTED,"mixed AIR/MSL render stage linkage unsupported");
        auto device=v->library->device;
        require(device->graphics,MINE_METAL_BACKEND,"Mine Metal: graphics backend unavailable");
        ArchiveUse archive(request,device);
        const auto *use=request ? &archive.options : nullptr;
        mine_gfx_pipeline_options options{};
        options.struct_size=sizeof(options);options.vertex_stride=o->vertex_stride;options.attribute_count=o->attribute_count;
        options.depth_test=o->depth_test;options.depth_write=o->depth_write;options.reserved[0]=o->reserved[0];
        options.reserved[1]=o->reserved[1];
        options.reserved[2]=o->reserved[2];
        std::vector<mine_gfx_vertex_attribute> attrs(o->attribute_count);
        for(size_t i=0;i<attrs.size();++i)attrs[i]={a[i].location,a[i].components,a[i].offset,a[i].reserved};
        bool legacyVertexStorage=false,legacyFragmentStorage=false;
        std::vector<Pipeline::Slot> slots;
        auto reflect=[&](uint32_t stage,const mine_msl_resource *resources,size_t count) {
            for(size_t i=0;i<count;++i) {
                const auto &resource=resources[i];
                switch(resource.kind) {
                    case MINE_MSL_VERTEX_STORAGE_BUFFER:
                    case MINE_MSL_DEVICE_STORAGE_BUFFER: {
                        const bool vertex=stage==MINE_MSL_VERTEX;
                        auto &legacy=vertex?legacyVertexStorage:legacyFragmentStorage;
                        legacy|=resource.slot==0;
                        slots.push_back({vertex?MINE_METAL_RENDER_VERTEX_CONSTANT:MINE_METAL_RENDER_FRAGMENT_CONSTANT,
                                         resource.slot,resource.byte_size,true});
                        break;
                    }
                    case MINE_MSL_BUFFER:
                        slots.push_back({stage==MINE_MSL_VERTEX?MINE_METAL_RENDER_VERTEX_CONSTANT:MINE_METAL_RENDER_FRAGMENT_CONSTANT,
                                         resource.slot,resource.byte_size});break;
                    case MINE_MSL_SAMPLED_IMAGE_2D:
                    case MINE_MSL_SAMPLED_IMAGE_2D_ARRAY:
                    case MINE_MSL_SAMPLED_IMAGE_CUBE:
                    case MINE_MSL_SAMPLED_IMAGE_3D:
                        slots.push_back({stage==MINE_MSL_VERTEX?MINE_METAL_RENDER_VERTEX_TEXTURE:MINE_METAL_RENDER_FRAGMENT_TEXTURE,
                                         resource.slot,0});break;
                    case MINE_MSL_SAMPLER:
                        slots.push_back({stage==MINE_MSL_VERTEX?MINE_METAL_RENDER_VERTEX_SAMPLER:MINE_METAL_RENDER_FRAGMENT_SAMPLER,
                                         resource.slot,0});break;
                }
            }
        };
        mine_gfx_pipeline *raw=nullptr;
        int status;
        std::shared_ptr<mine_air_render_pair> pair;
        if(binary) {
            pair=renderPair(*v,f.get());
            for(auto stage:{MINE_MSL_VERTEX,MINE_MSL_FRAGMENT}) {
                if(stage==MINE_MSL_FRAGMENT&&!f)break;
                mine_air_render_stage reflected{};
                require(!mine_air_render_pair_stage(pair.get(),stage,&reflected),MINE_METAL_INTERNAL,"AIR render reflection missing");
                reflect(stage,reflected.resources,reflected.resource_count);
            }
            status=mine_gfx_pipeline_create_air_with_archive(device->graphics,pair.get(),&options,attrs.data(),use,&raw,d,cap);
        } else {
            size_t count=0;
            auto *resources=mine_msl_module_resources(v->module,&count);
            reflect(MINE_MSL_VERTEX,resources,count);
            if(f) {
                resources=mine_msl_module_resources(f->module,&count);
                reflect(MINE_MSL_FRAGMENT,resources,count);
            }
            status=mine_gfx_pipeline_create_with_archive(device->graphics,v->module,f?f->module:nullptr,&options,
                attrs.data(),use,&raw,d,cap);
        }
        if(status)throw Failure{gfxStatus(status),d&&cap&&*d?d:"Mine Metal: render pipeline creation failed"};
        std::unique_ptr<mine_gfx_pipeline,decltype(&mine_gfx_pipeline_destroy)> owner(raw,mine_gfx_pipeline_destroy);
        auto pipeline=std::make_shared<Pipeline>(device,raw);
        owner.release();
        pipeline->legacyVertexStorage=legacyVertexStorage;
        pipeline->legacyFragmentStorage=legacyFragmentStorage;
        pipeline->slots=std::move(slots);
        pipeline->shaderFetchStreams=mine_gfx_pipeline_shader_vertex_streams(raw);
        pipeline->vertex=std::move(v);
        pipeline->fragment=std::move(f);
        pipeline->air=std::move(pair);
        *out=save(pipeline);
    });
}
int renderPipelineCreate(uint64_t vh,uint64_t fh,const mine_metal_render_options *o,
    const mine_metal_vertex_attribute *a,uint64_t *out,char *diag,size_t cap) {
    return renderPipelineArchive(vh,fh,o,a,out,diag,cap,nullptr);
}
int computePipelineReflection(uint64_t,size_t,size_t *,mine_shader_argument *,mine_shader_member *,size_t,char *,size_t);
int renderPipelineReflection(uint64_t handle,uint32_t stage,size_t index,size_t *count,
        mine_shader_argument *out,mine_shader_member *members,size_t capacity,char *diag,size_t diagCapacity) {
    if (stage==MINE_MSL_COMPUTE)
        return computePipelineReflection(handle,index,count,out,members,capacity,diag,diagCapacity);
    if (count) *count=0;
    return guarded(diag,diagCapacity,[&] {
        require(count&&(stage==MINE_MSL_VERTEX||stage==MINE_MSL_FRAGMENT),MINE_METAL_INVALID,
                "invalid Metal render reflection stage or output");
        auto pipeline=lookup<Pipeline>(handle,Kind::Pipeline);
        auto &function=stage==MINE_MSL_VERTEX?pipeline->vertex:pipeline->fragment;
        if(!function) { require(!out,MINE_METAL_INVALID,"render stage is absent");return; }
        auto *module=function->module;
        size_t n=0;
        auto *arguments=pipeline->air?mine_air_render_pair_arguments(pipeline->air.get(),stage,&n):
            mine_msl_module_arguments(module,&n);
        if (!out) { *count=n; return; }
        require(index<n,MINE_METAL_INVALID,"invalid Metal render reflection argument index");
        *out=arguments[index];
        if (members) {
            auto *data=pipeline->air?mine_air_render_pair_argument_members(pipeline->air.get(),stage,index,&n):
                mine_msl_module_argument_members(module,index,&n);
            require(n<=capacity,MINE_METAL_INVALID,"Metal render reflection member capacity too small");
            if (n) std::copy_n(data,n,members);
        }
        *count=out->member_count;
    });
}
int bufferCreate(uint64_t dh,uint64_t bytes,uint32_t usage,uint64_t *out,char *d,size_t cap) {
    if(out)*out=0;return guarded(d,cap,[&]{require(out&&bytes,MINE_METAL_INVALID,"Mine Metal: invalid buffer size");auto device=lookup<Device>(dh,Kind::Device);require(device->graphics,MINE_METAL_BACKEND,"Mine Metal: graphics backend unavailable");mine_gfx_buffer *raw=nullptr;int status=mine_gfx_buffer_create(device->graphics,bytes,usage,&raw,d,cap);if(status)throw Failure{status==MINE_GFX_UNSUPPORTED?MINE_METAL_UNSUPPORTED:MINE_METAL_BACKEND,d&&*d?d:"Mine Metal: buffer creation failed"};*out=save(std::make_shared<Buffer>(device,raw));});
}
void *bufferContents(uint64_t bh,char *d,size_t cap) {
    try {auto b=lookup<Buffer>(bh,Kind::Buffer);return mine_gfx_buffer_contents(b->value);}catch(...){diagnostic(d,cap,"Mine Metal: invalid buffer handle");return nullptr;}
}
void *bufferMapping(uint64_t handle, uint64_t *length, char *d, size_t cap) {
    *length = 0;
    try {
        auto buffer = lookup<Buffer>(handle, Kind::Buffer);
        void *data = mine_gfx_buffer_contents(buffer->value);
        if (data) *length = mine_gfx_buffer_size(buffer->value);
        return data;
    } catch (...) {
        diagnostic(d, cap, "Mine Metal: invalid buffer handle");
        return nullptr;
    }
}
void *bufferMappingSpan(uint64_t handle, void **base, uint64_t *length, char *diag, size_t cap) {
    try {
        auto buffer = lookup<Buffer>(handle, Kind::Buffer);
        return mine_gfx_buffer_mapping(buffer->value, base, length);
    } catch (...) {
        diagnostic(diag, cap, "Mine Metal: invalid buffer handle");
        return nullptr;
    }
}

int heapOperation(uint64_t handle, const mine_metal_heap_request *request,
                  mine_metal_heap_result *out, char *diag, size_t cap) {
    if (out) *out = {};
    return guarded(diag, cap, [&] {
        require(request && out, MINE_METAL_INVALID, "invalid Metal heap operation");
        constexpr uint32_t bufferKinds = MINE_GFX_VERTEX_BUFFER | MINE_GFX_CONSTANT_BUFFER |
            MINE_GFX_STORAGE_BUFFER | MINE_GFX_INDIRECT_BUFFER | MINE_GFX_INDEX_BUFFER;
        const uint32_t bufferUsage = bufferKinds |
            (request->flags & MINE_METAL_HEAP_PRIVATE ? MINE_GFX_PRIVATE_BUFFER : 0);
        const auto &t = request->texture;
        const mine_gfx_heap_texture texture{t.width,t.height,t.format,t.levels,t.layers,
                                           t.array_texture,t.usage,request->samples};
        mine_gfx_heap_size size{};
        int status = 0;
        switch (request->operation) {
        case MINE_METAL_HEAP_CREATE: {
            uint32_t flags = 0;
            if (request->flags & MINE_METAL_HEAP_PRIVATE) flags |= MINE_GFX_HEAP_PRIVATE;
            if (request->flags & MINE_METAL_HEAP_WRITE_COMBINED) flags |= MINE_GFX_HEAP_WRITE_COMBINED;
            if (request->flags & MINE_METAL_HEAP_PLACEMENT) flags |= MINE_GFX_HEAP_PLACEMENT;
            auto heap = std::make_shared<Heap>(lookup<Device>(handle, Kind::Device));
            status = mine_gfx_heap_create(heap->device->graphics, request->length, flags, &heap->value, diag, cap);
            if (!status) out->handle = save(heap);
            break;
        }
        case MINE_METAL_HEAP_STATS: {
            auto heap = lookup<Heap>(handle, Kind::Heap);
            mine_gfx_heap_stats stats{};
            status = mine_gfx_heap_get_stats(heap->value, request->length, &stats, diag, cap);
            out->used = stats.used;
            out->allocated = stats.allocated;
            out->available = stats.available;
            break;
        }
        case MINE_METAL_HEAP_BUFFER_SIZE: {
            auto device = lookup<Device>(handle, Kind::Device);
            status = mine_gfx_heap_buffer_size(device->graphics, request->length, bufferUsage, &size, diag, cap);
            break;
        }
        case MINE_METAL_HEAP_TEXTURE_SIZE: {
            auto device = lookup<Device>(handle, Kind::Device);
            status = mine_gfx_heap_texture_size(device->graphics, &texture, &size, diag, cap);
            break;
        }
        case MINE_METAL_HEAP_NEW_BUFFER: {
            auto heap = lookup<Heap>(handle, Kind::Heap);
            out->offset = request->offset;
            auto buffer = std::make_shared<Buffer>(heap->device, nullptr);
            status = mine_gfx_heap_buffer_create(heap->value, request->length, bufferUsage,
                                                  &out->offset, &size, &buffer->value, diag, cap);
            if (!status) out->handle = save(buffer);
            break;
        }
        case MINE_METAL_HEAP_NEW_TEXTURE: {
            auto heap = lookup<Heap>(handle, Kind::Heap);
            out->offset = request->offset;
            auto result = std::make_shared<Texture>(heap->device, nullptr, t.width, t.height, t.format);
            status = mine_gfx_heap_texture_create(heap->value, &texture, &out->offset, &size,
                                                   &result->value, diag, cap);
            if (!status) out->handle = save(result);
            break;
        }
        case MINE_METAL_HEAP_BUFFER_ALIAS:
            out->aliasable = mine_gfx_heap_buffer_alias(lookup<Buffer>(handle, Kind::Buffer)->value, request->flags);
            break;
        case MINE_METAL_HEAP_TEXTURE_ALIAS:
            out->aliasable = mine_gfx_heap_texture_alias(lookup<Texture>(handle, Kind::Texture)->value, request->flags);
            break;
        default:
            throw Failure{MINE_METAL_INVALID, "unknown Metal heap operation"};
        }
        if (status)
            throw Failure{gfxStatus(status), diag && cap && *diag ? diag : "Metal heap operation failed"};
        out->size = size.size;
        out->alignment = size.alignment;
    });
}
int commandCreate(uint64_t dh,uint32_t width,uint32_t height,const mine_metal_pass_options *o,uint64_t *out,char *d,size_t cap) {
    if(out)*out=0;return guarded(d,cap,[&]{require(out&&width&&height&&o&&o->struct_size==sizeof(*o),MINE_METAL_INVALID,"Mine Metal: invalid command descriptor");auto device=lookup<Device>(dh,Kind::Device);require(device->graphics,MINE_METAL_BACKEND,"Mine Metal: graphics backend unavailable");mine_gfx_target *target=nullptr;int status=mine_gfx_target_create(device->graphics,width,height,&target,d,cap);if(status)throw Failure{MINE_METAL_BACKEND,d&&*d?d:"Mine Metal: target creation failed"};mine_gfx_pass_options pass{};pass.struct_size=sizeof(pass);pass.flags=o->flags;std::memcpy(pass.clear_color,o->clear_color,sizeof(pass.clear_color));pass.clear_depth=o->clear_depth;mine_gfx_command *raw=nullptr;status=mine_gfx_command_create(device->graphics,target,&pass,&raw,d,cap);mine_gfx_target_destroy(target);if(status)throw Failure{MINE_METAL_BACKEND,d&&*d?d:"Mine Metal: command creation failed"};*out=save(std::make_shared<Command>(device,raw));});
}
int depthFormatSupported(uint64_t handle,uint32_t format) {
    try {return mine_gfx_depth_format_supported(lookup<Device>(handle,Kind::Device)->graphics,format);}
    catch(...) {return 0;}
}
int sampleCountSupported(uint64_t handle,uint32_t samples) {
    try {return mine_gfx_sample_count_supported(lookup<Device>(handle,Kind::Device)->graphics,samples);}
    catch(...) {return 0;}
}
int createTexture(uint64_t dh,uint32_t w,uint32_t h,uint32_t format,uint64_t *out,char *d,size_t cap,
                  bool sampledOnly,uint32_t samples=1) {
    if(out)*out=0;
    return guarded(d,cap,[&]{
        require(out&&w&&h,MINE_METAL_INVALID,"Mine Metal: invalid texture descriptor");
        auto device=lookup<Device>(dh,Kind::Device);
        mine_gfx_target *raw=nullptr;
        const bool color=format==10||format==25||format==30||format==55||format==65||
                         format==70||format==80||format==105||format==115;
        int st;
        if(samples>1)
            st=mine_gfx_multisample_target_create(device->graphics,w,h,format,samples,&raw,d,cap);
        else if(sampledOnly)
            st=mine_gfx_sampled_texture_create(device->graphics,w,h,format,&raw,d,cap);
        else if(color)
            st=mine_gfx_mip_texture_create(device->graphics,w,h,format,1,1,MINE_GFX_VIEW_2D,
                MINE_GFX_TEXTURE_RENDER_TARGET,&raw,d,cap);
        else
            st=mine_gfx_depth_target_create(device->graphics,w,h,format,&raw,d,cap);
        if(st)throw Failure{st==MINE_GFX_UNSUPPORTED?MINE_METAL_UNSUPPORTED:MINE_METAL_BACKEND,
            d&&cap&&*d?d:"texture allocation failed"};
        std::unique_ptr<mine_gfx_target,decltype(&mine_gfx_target_destroy)> owner(raw,mine_gfx_target_destroy);
        auto texture=std::make_shared<Texture>(device,raw,w,h,format);
        owner.release();
        *out=save(texture);
    });
}
int textureCreate(uint64_t d,uint32_t w,uint32_t h,uint32_t format,uint64_t *out,char *text,size_t cap) {
    return createTexture(d,w,h,format,out,text,cap,false);
}
int multisampleTextureCreate(uint64_t d,uint32_t w,uint32_t h,uint32_t format,uint32_t samples,
    uint64_t *out,char *text,size_t cap) {
    return createTexture(d,w,h,format,out,text,cap,false,samples);
}
int sampledTextureCreate(uint64_t d,uint32_t w,uint32_t h,uint32_t format,uint64_t *out,char *text,size_t cap) {
    return createTexture(d,w,h,format,out,text,cap,true);
}
int mipTextureCreate(uint64_t dh,const mine_metal_mip_texture *info,uint64_t *out,char *diag,size_t cap) {
    if(out)*out=0;
    return guarded(diag,cap,[&]{
        require(info&&out,MINE_METAL_INVALID,"invalid mipmap texture descriptor");
        auto device=lookup<Device>(dh,Kind::Device);
        mine_gfx_target *raw=nullptr;
        int status;
        if(info->usage&MINE_METAL_TEXTURE_IOSURFACE) {
            require(info->usage==(MINE_METAL_TEXTURE_RENDER_TARGET|MINE_METAL_TEXTURE_IOSURFACE)&&
                    info->levels==1&&info->layers==1&&info->array_texture==MINE_METAL_VIEW_2D,
                    MINE_METAL_INVALID,"invalid IOSurface target descriptor");
#ifdef __OHOS__
            const UIDisplayModifiers *display = nullptr;
#else
            auto display=ui_gpu_display_modifiers(info->format);
#endif
            status=mine_gfx_target_create_for_display(device->graphics,info->width,info->height,info->format,
                display?display->renderMajor:0,display?display->renderMinor:0,
                display?display->modifiers.data():nullptr,display?display->modifiers.size():0,&raw,diag,cap);
        } else {
            status=mine_gfx_mip_texture_create(device->graphics,info->width,info->height,info->format,
                info->levels,info->layers,info->array_texture,info->usage,&raw,diag,cap);
        }
        if(status)throw Failure{gfxStatus(status),diag&&cap&&*diag?diag:"mipmap texture allocation failed"};
        std::unique_ptr<mine_gfx_target,decltype(&mine_gfx_target_destroy)> owner(raw,mine_gfx_target_destroy);
        auto texture=std::make_shared<Texture>(device,raw,info->width,info->height,info->format);
        owner.release();
        *out=save(std::move(texture));
    });
}
int textureUpload(uint64_t handle,const void *bytes,size_t row,size_t length,char *diag,size_t capacity) {
    return guarded(diag,capacity,[&]{
        auto texture=lookup<Texture>(handle,Kind::Texture);
        if(int status=mine_gfx_target_upload(texture->value,bytes,row,length,diag,capacity))
            throw Failure{status==MINE_GFX_UNSUPPORTED?MINE_METAL_UNSUPPORTED:MINE_METAL_BACKEND,
                          diag&&capacity&&*diag?diag:"packed color texture upload failed"};
    });
}
std::shared_ptr<Command> makeTextureCommand(uint64_t device,uint64_t texture,uint64_t depth,uint64_t resolve,
    uint32_t width,uint32_t height,const mine_metal_pass_options *o,const mine_metal_depth_pass *a,char *d,size_t cap) {
    require(o&&o->struct_size==sizeof(*o)&&(!depth||a),MINE_METAL_INVALID,"Mine Metal: invalid render pass ABI");
    auto t=texture ? lookup<Texture>(texture,Kind::Texture) : nullptr;
    auto attachment=depth ? lookup<Texture>(depth,Kind::Texture) : nullptr;
    auto destination=resolve ? lookup<Texture>(resolve,Kind::Texture) : nullptr;
    require(device||t||attachment,MINE_METAL_INVALID,"render pass requires a device or texture");
    auto ownerDevice=device ? lookup<Device>(device,Kind::Device) : t ? t->device : attachment->device;
    mine_gfx_pass_options pass{};
    pass.struct_size=sizeof(pass);pass.flags=o->flags;pass.clear_depth=o->clear_depth;pass.reserved=o->reserved;
    std::memcpy(pass.clear_color,o->clear_color,sizeof(pass.clear_color));
    mine_gfx_depth_pass actions{};
    if(a)actions={a->depth_load,a->depth_store,a->stencil_load,a->stencil_store,a->clear_stencil};
    mine_gfx_command *raw=nullptr;
    int st=mine_gfx_command_create_render_resolve(ownerDevice->graphics,t?t->value:nullptr,attachment?attachment->value:nullptr,
        destination?destination->value:nullptr,width,height,&pass,a?&actions:nullptr,&raw,d,cap);
    if(st)throw Failure{st==MINE_GFX_INVALID?MINE_METAL_INVALID:MINE_METAL_BACKEND,d&&cap&&*d?d:"texture command creation failed"};
    std::unique_ptr<mine_gfx_command,decltype(&mine_gfx_command_destroy)> owner(raw,mine_gfx_command_destroy);
    auto command=std::make_shared<Command>(std::move(ownerDevice),raw);
    owner.release();
    command->texture=destination ? std::move(destination) : std::move(t);
    return command;
}
int commandForTexture(uint64_t texture,const mine_metal_pass_options *o,uint64_t *out,char *d,size_t cap) {
    if(out)*out=0;
    return guarded(d,cap,[&]{
        require(out,MINE_METAL_INVALID,"null render output");
        *out=save(makeTextureCommand(0,texture,0,0,0,0,o,nullptr,d,cap));
    });
}
void appendCommand(Command&root,mine_gfx_command*leaf,unsigned mode,char*d,size_t cap){
 int status=mine_gfx_command_chain_append(root.value,leaf,d,cap);if(status)throw Failure{MINE_METAL_BACKEND,d&&*d?d:"compound command append failed"};root.mode=mode;
}
int queueMarker(uint64_t queueHandle, uint64_t *out, char *diag, size_t cap) {
    if (out) *out = 0;
    return guarded(diag, cap, [&] {
        require(out, MINE_METAL_INVALID, "Missing Metal queue marker result");
        auto queue = lookup<Queue>(queueHandle, Kind::Queue);
        mine_gfx_command *raw = nullptr;
        const int status = mine_gfx_queue_marker(queue->device->graphics, queueHandle, &raw, diag, cap);
        if (status)
            throw Failure{gfxStatus(status), diag && cap && *diag ? diag : "Metal queue marker failed"};
        if (!raw) return;
        std::unique_ptr<mine_gfx_command, decltype(&mine_gfx_command_destroy)> owner(raw, mine_gfx_command_destroy);
        auto command = std::make_shared<Command>(queue->device, raw);
        owner.release();
        *out = save(command);
    });
}

int passFenceCreate(uint64_t device,uint64_t *out,char *diag,size_t cap) {
    if (out) *out=0;
    return guarded(diag,cap,[&] {
        require(out,MINE_METAL_INVALID,"Metal pass fence requires a handle output");
        auto fence=std::make_shared<PassFence>(lookup<Device>(device,Kind::Device));
        const auto status=mine_gfx_pass_fence_create(fence->device->graphics,&fence->value,diag,cap);
        if (status)
            throw Failure{gfxStatus(status),diag&&cap&&*diag?diag:"Metal pass fence creation failed"};
        *out=save(std::move(fence));
    });
}
int passFenceEncode(uint64_t command,uint64_t fence,uint32_t stages,uint32_t update,char *diag,size_t cap) {
    static_assert(unsigned(MINE_METAL_FENCE_VERTEX)==MINE_GFX_FENCE_VERTEX &&
                  unsigned(MINE_METAL_FENCE_FRAGMENT)==MINE_GFX_FENCE_FRAGMENT &&
                  unsigned(MINE_METAL_FENCE_COMPUTE)==MINE_GFX_FENCE_COMPUTE &&
                  unsigned(MINE_METAL_FENCE_BLIT)==MINE_GFX_FENCE_BLIT);
    return guarded(diag,cap,[&] {
        auto root=lookup<Command>(command,Kind::Command);
        auto object=lookup<PassFence>(fence,Kind::PassFence);
        require(update<=1,MINE_METAL_INVALID,"invalid Metal pass fence update flag");
        const auto status=mine_gfx_pass_fence_encode(root->value,object->value,stages,int(update),diag,cap);
        if (status)
            throw Failure{gfxStatus(status),diag&&cap&&*diag?diag:"Metal pass fence encoding failed"};
    });
}

int eventEncodeOnDevice(uint64_t deviceHandle, uint64_t previous, uint64_t eventHandle, uint64_t value,
                        uint32_t signal, uint64_t *out, char *diag, size_t cap) {
    if (out) *out = 0;
    return guarded(diag, cap, [&] {
        require(out && signal <= 1, MINE_METAL_INVALID, "Invalid Metal event operation");
        auto event = lookup<Event>(eventHandle, Kind::Event);
        auto root = previous ? lookup<Command>(previous, Kind::Command) : nullptr;
        auto device = deviceHandle ? lookup<Device>(deviceHandle, Kind::Device) : event->device;
        require(!root || root->device == device, MINE_METAL_INVALID,
                "Metal command buffer belongs to a different device");
        auto *valueOnDevice = event->value;
        std::unique_ptr<mine_gfx_event, decltype(&mine_gfx_event_destroy)> attachment(nullptr, mine_gfx_event_destroy);
        if (event->device != device) {
            mine_gfx_event_handle *handle = nullptr;
            int status = mine_gfx_event_handle_create(event->value, &handle, diag, cap);
            std::unique_ptr<mine_gfx_event_handle, decltype(&mine_gfx_event_handle_destroy)>
                release(handle, mine_gfx_event_handle_destroy);
            if (!status) {
                mine_gfx_event *attached = nullptr;
                status = mine_gfx_event_handle_open(device->graphics, handle, &attached, diag, cap);
                attachment.reset(attached);
            }
            if (status)
                throw Failure{gfxStatus(status), diag && cap && *diag ? diag : "cannot attach Metal event to the command device"};
            valueOnDevice = attachment.get();
        }
        mine_gfx_command *raw = nullptr;
        const int status = mine_gfx_event_command(valueOnDevice, value, signal, &raw, diag, cap);
        if (status)
            throw Failure{gfxStatus(status), diag && cap && *diag ? diag : "Metal event encoding failed"};
        std::unique_ptr<mine_gfx_command, decltype(&mine_gfx_command_destroy)> leaf(raw, mine_gfx_command_destroy);
        if (root) {
            appendCommand(*root, raw, 0, diag, cap);
            *out = previous;
        } else {
            auto command = std::make_shared<Command>(device, raw);
            leaf.release();
            command->mode = 0;
            *out = save(command);
        }
    });
}
int eventEncode(uint64_t previous, uint64_t eventHandle, uint64_t value, uint32_t signal,
                uint64_t *out, char *diag, size_t cap) {
    return eventEncodeOnDevice(0, previous, eventHandle, value, signal, out, diag, cap);
}
int renderAppendResolve(uint64_t device,uint64_t previous,uint64_t texture,uint64_t depth,uint64_t resolve,uint32_t width,uint32_t height,
    const mine_metal_pass_options *options,const mine_metal_depth_pass *actions,uint64_t *out,char *d,size_t cap) {
    if(out)*out=0;
    return guarded(d,cap,[&]{
        require(out,MINE_METAL_INVALID,"null render append output");
        auto leaf=makeTextureCommand(device,texture,depth,resolve,width,height,options,actions,d,cap);
        if(!previous){*out=save(leaf);return;}
        auto root=lookup<Command>(previous,Kind::Command);
        require(root->device==leaf->device,MINE_METAL_INVALID,"render image belongs to another device");
        appendCommand(*root,leaf->value,1,d,cap);
        if(leaf->texture)root->texture=leaf->texture;
        *out=previous;
    });
}
int renderAppendExtent(uint64_t device,uint64_t previous,uint64_t texture,uint64_t depth,uint32_t width,uint32_t height,
    const mine_metal_pass_options *options,const mine_metal_depth_pass *actions,uint64_t *out,char *d,size_t cap) {
    return renderAppendResolve(device,previous,texture,depth,0,width,height,options,actions,out,d,cap);
}
int renderAppendWithDepth(uint64_t previous,uint64_t texture,uint64_t depth,const mine_metal_pass_options *options,
    const mine_metal_depth_pass *actions,uint64_t *out,char *d,size_t cap) {
    return renderAppendExtent(0,previous,texture,depth,0,0,options,actions,out,d,cap);
}
int renderAppend(uint64_t previous,uint64_t texture,const mine_metal_pass_options *options,uint64_t *out,char *d,size_t cap) {
    return renderAppendWithDepth(previous,texture,0,options,nullptr,out,d,cap);
}
int outputCloneImpl(uint64_t command, uint64_t texture, uint64_t *out, char *diag, size_t cap,
                    decltype(&mine_gfx_command_output_clone) select) {
    if (out) *out = 0;
    return guarded(diag, cap, [&] {
        require(out, MINE_METAL_INVALID, "Null Metal producer clone output");
        auto root = lookup<Command>(command, Kind::Command);
        auto target = lookup<Texture>(texture, Kind::Texture);
        require(root->device == target->device, MINE_METAL_INVALID, "Metal producer image device mismatch");
        mine_gfx_command *raw = nullptr;
        const int status = select(root->value, target->value, &raw, diag, cap);
        if (status)
            throw Failure{gfxStatus(status), diag && cap && *diag ? diag : "Metal producer clone failed"};
        if (raw) {
            std::unique_ptr<mine_gfx_command, decltype(&mine_gfx_command_destroy)> owner(raw, mine_gfx_command_destroy);
            auto clone = std::make_shared<Command>(root->device, raw);
            owner.release();
            clone->texture = std::move(target);
            *out = save(clone);
        }
    });
}
int outputClone(uint64_t command, uint64_t texture, uint64_t *out, char *diag, size_t cap) {
    return outputCloneImpl(command, texture, out, diag, cap, mine_gfx_command_output_clone);
}
int outputCloneCurrent(uint64_t command, uint64_t texture, uint64_t *out, char *diag, size_t cap) {
    return outputCloneImpl(command, texture, out, diag, cap, mine_gfx_command_output_clone_current);
}
int imageFilterEncode(uint64_t dh,uint64_t previous,uint64_t source,uint64_t destination,uint32_t kind,const mine_metal_gaussian *blur,const mine_metal_spatial_extent *extent,uint64_t*out,char*d,size_t cap){
 if(out)*out=0;return guarded(d,cap,[&]{require(out,MINE_METAL_INVALID,"invalid scale command output");auto device=lookup<Device>(dh,Kind::Device);auto a=lookup<Texture>(source,Kind::Texture),b=lookup<Texture>(destination,Kind::Texture);require(a->device==device&&b->device==device,MINE_METAL_INVALID,"scale image device mismatch");std::shared_ptr<Command>root;if(previous){root=lookup<Command>(previous,Kind::Command);require(root->device==device,MINE_METAL_INVALID,"scale command device mismatch");}
 mine_gfx_command*raw=nullptr;int status=mine_gfx_scale_command_create_options(device->graphics,0,&raw,d,cap);if(status)throw Failure{MINE_METAL_BACKEND,d&&*d?d:"scale leaf creation failed"};std::unique_ptr<mine_gfx_command,decltype(&mine_gfx_command_destroy)>leaf(raw,mine_gfx_command_destroy);
 if(extent)status=mine_gfx_spatial_scale_command_append(raw,a->value,b->value,extent->width,extent->height,d,cap);
 else if(blur)status=mine_gfx_gaussian_command_append(raw,a->value,b->value,blur->sigma,blur->clamp_edge,d,cap);
 else status=mine_gfx_scale_command_append(raw,a->value,b->value,kind,d,cap);
 if(status)throw Failure{gfxStatus(status),d&&*d?d:"scale encoding failed"};if(root)appendCommand(*root,raw,3,d,cap);else{root=std::make_shared<Command>(device,leaf.release());root->mode=3;}root->texture=b;*out=previous?previous:save(root);
 });
}
int scaleEncode(uint64_t dh,uint64_t previous,uint64_t source,uint64_t destination,uint32_t kind,uint64_t*out,char*d,size_t cap){
 return imageFilterEncode(dh,previous,source,destination,kind,nullptr,nullptr,out,d,cap);
}
int gaussianEncode(uint64_t dh,uint64_t previous,uint64_t source,uint64_t destination,const mine_metal_gaussian*blur,uint64_t*out,char*d,size_t cap){
 if(!blur)return MINE_METAL_INVALID;
 return imageFilterEncode(dh,previous,source,destination,3,blur,nullptr,out,d,cap);
}
int spatialScaleEncode(uint64_t device,uint64_t previous,uint64_t source,uint64_t destination,
                       const mine_metal_spatial_extent *extent,uint64_t *out,char *diag,size_t cap) {
 if(!extent)return MINE_METAL_INVALID;
 return imageFilterEncode(device,previous,source,destination,2,nullptr,extent,out,diag,cap);
}

int temporalSupported(uint64_t device) {
    try {return mine_gfx_temporal_supported(lookup<Device>(device,Kind::Device)->graphics);}
    catch (...) {return 0;}
}
int temporalCreate(uint64_t device,const mine_metal_temporal_descriptor *desc,
    uint64_t *out,char *diag,size_t capacity) {
    if (out) *out=0;
    return guarded(diag,capacity,[&] {
        require(desc&&out,MINE_METAL_INVALID,"invalid MetalFX descriptor or output");
        auto scaler=std::make_shared<MetalTemporalScaler>(lookup<Device>(device,Kind::Device));
        const mine_gfx_temporal_descriptor configuration={desc->input_width,desc->input_height,
            desc->output_width,desc->output_height,desc->color_format,desc->depth_format,
            desc->motion_format,desc->output_format};
        const int status=mine_gfx_temporal_create(scaler->device->graphics,&configuration,&scaler->value,
                                                  diag,capacity);
        if (status) throw Failure{gfxStatus(status),diag&&capacity&&*diag?diag:"temporal scaler creation failed"};
        *out=save(std::move(scaler));
    });
}
int temporalEncode(uint64_t handle,uint64_t previous,const mine_metal_temporal_frame *frame,
    uint64_t *out,char *diag,size_t capacity) {
    if (out) *out=0;
    return guarded(diag,capacity,[&] {
        require(frame&&out,MINE_METAL_INVALID,"invalid MetalFX frame or command output");
        auto scaler=lookup<MetalTemporalScaler>(handle,Kind::TemporalScaler);
        auto color=lookup<Texture>(frame->color,Kind::Texture),depth=lookup<Texture>(frame->depth,Kind::Texture);
        auto motion=lookup<Texture>(frame->motion,Kind::Texture),output=lookup<Texture>(frame->output,Kind::Texture);
        auto exposure=frame->exposure?lookup<Texture>(frame->exposure,Kind::Texture):nullptr;
        auto root=previous?lookup<Command>(previous,Kind::Command):nullptr;
        require(!root||root->device==scaler->device,MINE_METAL_INVALID,"MetalFX command device mismatch");
        const auto &parameters=frame->parameters;
        const mine_gfx_temporal_frame input={color->value,depth->value,motion->value,output->value,
            exposure?exposure->value:nullptr,parameters.content_width,parameters.content_height,parameters.reset,
            parameters.depth_reversed,parameters.jitter_x,parameters.jitter_y,parameters.motion_x,
            parameters.motion_y,parameters.pre_exposure};
        mine_gfx_command *raw=nullptr;
        const int status=mine_gfx_temporal_command(scaler->value,&input,&raw,diag,capacity);
        if (status) throw Failure{gfxStatus(status),diag&&capacity&&*diag?diag:"temporal command encoding failed"};
        std::unique_ptr<mine_gfx_command,decltype(&mine_gfx_command_destroy)> leaf(raw,mine_gfx_command_destroy);
        if (root) appendCommand(*root,raw,3,diag,capacity);
        else {
            root=std::make_shared<Command>(scaler->device,raw);
            leaf.release();
            root->mode=3;
        }
        root->texture=std::move(output);
        *out=previous?previous:save(std::move(root));
    });
}

int halfCreate(uint64_t dh,uint32_t width,uint32_t height,uint64_t*out,char*d,size_t cap){
 if(out)*out=0;return guarded(d,cap,[&]{require(out,MINE_METAL_INVALID,"null half image output");auto device=lookup<Device>(dh,Kind::Device);mine_gfx_target*raw=nullptr;int status=mine_gfx_half_image_create(device->graphics,width,height,&raw,d,cap);if(status)throw Failure{status==MINE_GFX_UNSUPPORTED?MINE_METAL_UNSUPPORTED:MINE_METAL_BACKEND,d&&*d?d:"half image creation failed"};*out=save(std::make_shared<Texture>(device,raw,width,height,115));});
}
int tensorCreate(uint64_t dh,uint32_t w,uint32_t h,uint32_t layers,uint64_t*out,char*d,size_t cap){
 if(out)*out=0;return guarded(d,cap,[&]{require(out,MINE_METAL_INVALID,"null tensor output");auto device=lookup<Device>(dh,Kind::Device);mine_gfx_target*raw=nullptr;int st=mine_gfx_tensor_create(device->graphics,w,h,layers,&raw,d,cap);if(st)throw Failure{st==MINE_GFX_UNSUPPORTED?MINE_METAL_UNSUPPORTED:MINE_METAL_BACKEND,d&&*d?d:"tensor allocation failed"};*out=save(std::make_shared<Texture>(device,raw,w,h,125));});
}
int tensorCreateFormat(uint64_t dh,uint32_t w,uint32_t h,uint32_t layers,uint32_t format,uint64_t*out,char*d,size_t cap){
 if(out)*out=0;
 return guarded(d,cap,[&]{
  require(out,MINE_METAL_INVALID,"null typed tensor output");
  auto device=lookup<Device>(dh,Kind::Device);mine_gfx_target*raw=nullptr;
  int status=mine_gfx_tensor_create_format(device->graphics,w,h,layers,format,&raw,d,cap);
  if(status)throw Failure{status==MINE_GFX_UNSUPPORTED?MINE_METAL_UNSUPPORTED:MINE_METAL_BACKEND,d&&*d?d:"typed tensor allocation failed"};
  *out=save(std::make_shared<Texture>(device,raw,w,h,format));
 });
}
int tensorUpload(uint64_t th,const void*bytes,size_t length,char*d,size_t cap){return guarded(d,cap,[&]{auto t=lookup<Texture>(th,Kind::Texture);int st=mine_gfx_tensor_upload(t->value,bytes,length,d,cap);if(st)throw Failure{MINE_METAL_BACKEND,d&&*d?d:"tensor upload failed"};});}
int tensorEncodeOperation(uint64_t dh,uint64_t previous,uint64_t source,uint64_t secondary,uint64_t destination,const void*options,const void*values,size_t count,bool rearrange,uint64_t*out,char*d,size_t cap){
 if(out)*out=0;return guarded(d,cap,[&]{require(out&&options,MINE_METAL_INVALID,"invalid tensor encode output/options");auto device=lookup<Device>(dh,Kind::Device);auto a=lookup<Texture>(source,Kind::Texture),b=lookup<Texture>(destination,Kind::Texture);auto rhs=secondary?lookup<Texture>(secondary,Kind::Texture):nullptr;require(a->device==device&&b->device==device&&(!rhs||rhs->device==device),MINE_METAL_INVALID,"tensor resources belong to different Metal devices");std::shared_ptr<Command>root;if(previous){root=lookup<Command>(previous,Kind::Command);require(root->device==device,MINE_METAL_INVALID,"tensor command device mismatch");}
 mine_gfx_command*raw=nullptr;std::unique_ptr<mine_gfx_command,decltype(&mine_gfx_command_destroy)>leaf(nullptr,mine_gfx_command_destroy);bool fresh=!root||root->mode!=2;if(fresh){int status=mine_gfx_tensor_command_create(device->graphics,&raw,d,cap);if(status)throw Failure{MINE_METAL_BACKEND,d&&*d?d:"tensor leaf creation failed"};leaf.reset(raw);}else raw=root->value;
 int status;
 if(rearrange)status=mine_gfx_tensor_command_append_rearrange(raw,a->value,b->value,static_cast<const mine_tensor_rearrange_options*>(options),d,cap);
 else if(rhs)status=mine_gfx_tensor_command_append_binary(raw,a->value,rhs->value,b->value,static_cast<const mine_tensor_binary_options*>(options),d,cap);
 else status=mine_gfx_tensor_command_append(raw,a->value,b->value,static_cast<const mine_tensor_options*>(options),values,count,d,cap);
 if(status)throw Failure{status==MINE_GFX_UNSUPPORTED?MINE_METAL_UNSUPPORTED:MINE_METAL_BACKEND,d&&*d?d:"tensor encoding failed"};if(fresh){if(root)appendCommand(*root,raw,2,d,cap);else{root=std::make_shared<Command>(device,leaf.release());root->mode=2;}}root->texture=b;*out=previous?previous:save(root);
 });
}
int tensorEncode(uint64_t dh,uint64_t previous,uint64_t source,uint64_t destination,const void*options,const void*values,size_t count,uint64_t*out,char*d,size_t cap){
 return tensorEncodeOperation(dh,previous,source,0,destination,options,values,count,false,out,d,cap);
}
int tensorEncodeBinary(uint64_t dh,uint64_t previous,uint64_t source,uint64_t secondary,uint64_t destination,const void*options,uint64_t*out,char*d,size_t cap){
 if(!secondary){if(out)*out=0;return guarded(d,cap,[&]{throw Failure{MINE_METAL_INVALID,"missing binary tensor input"};});}
 return tensorEncodeOperation(dh,previous,source,secondary,destination,options,nullptr,0,false,out,d,cap);
}
int tensorEncodeRearrange(uint64_t dh,uint64_t previous,uint64_t source,uint64_t destination,const void*options,uint64_t*out,char*d,size_t cap){
 return tensorEncodeOperation(dh,previous,source,0,destination,options,nullptr,0,true,out,d,cap);
}
int tensorReadback(uint64_t h,void*bytes,size_t length,uint64_t timeout,char*d,size_t cap){return guarded(d,cap,[&]{auto c=lookup<Command>(h,Kind::Command);int st=mine_gfx_tensor_command_readback(c->value,bytes,length,timeout,d,cap);if(st)throw Failure{MINE_METAL_BACKEND,d&&*d?d:"tensor readback failed"};});}
int cloneHandle(uint64_t h,uint64_t *out,char *d,size_t cap){if(out)*out=0;return guarded(d,cap,[&]{require(out,MINE_METAL_INVALID,"null clone output");std::shared_ptr<Object> v;{std::lock_guard lock(handlesMutex);auto it=handles.find(h);require(it!=handles.end(),MINE_METAL_INVALID,"invalid clone handle");v=it->second;}*out=save(v);});}
int statsGet(uint64_t h,void *out,size_t bytes,char *d,size_t cap){return guarded(d,cap,[&]{require(out&&bytes==sizeof(mine_gfx_stats),MINE_METAL_INVALID,"invalid stats ABI");auto device=lookup<Device>(h,Kind::Device);auto stats=mine_gfx_device_stats(device->graphics);memcpy(out,&stats,sizeof(stats));});}
int interopStatsGet(uint64_t h,void *out,size_t bytes,char *d,size_t cap){return guarded(d,cap,[&]{require(out&&bytes==sizeof(mine_gfx_interop_stats),MINE_METAL_INVALID,"invalid interop stats ABI");auto device=lookup<Device>(h,Kind::Device);auto stats=mine_gfx_device_interop_stats(device->graphics);memcpy(out,&stats,sizeof(stats));});}
using DrawGroup=std::unique_ptr<mine_gfx_group,decltype(&mine_gfx_group_destroy)>;
mine_gfx_inline_slice uploadInline(const Command &command,const void *bytes,size_t length,uint32_t usage,
                                  char *diag,size_t capacity,bool indexedVertexInput=false) {
    mine_gfx_inline_slice slice{};
    const int status=mine_gfx_command_upload_inline(command.value,bytes,length,usage,indexedVertexInput,
                                                    &slice,diag,capacity);
    if(status)throw Failure{gfxStatus(status),diag&&capacity&&*diag?diag:"Metal inline upload failed"};
    return slice;
}
static void renderVertexBinding(const Command &command,const Pipeline &pipeline,const Buffer &vertices,
        uint64_t offset,std::vector<mine_gfx_buffer_binding> &bindings) {
    require(command.device==pipeline.device&&command.device==vertices.device,MINE_METAL_INVALID,
            "Metal render resources belong to different devices");
    if(!pipeline.legacyVertexStorage)return;
    uint64_t size=mine_gfx_buffer_size(vertices.value);
    require(offset<size,MINE_METAL_INVALID,"Metal vertex storage offset outside buffer");
    bindings.push_back({MINE_MSL_VERTEX,0,vertices.value,offset,size-offset});
}
DrawGroup renderGroup(const Command &command,const Pipeline &pipeline,const Buffer &vertices,uint64_t vertexOffset,
                      const void *fragmentBytes,size_t fragmentLength,char *diag,size_t capacity) {
    std::vector<mine_gfx_buffer_binding> bindings;
    renderVertexBinding(command,pipeline,vertices,vertexOffset,bindings);
    if(fragmentBytes&&fragmentLength){
        const uint32_t usage=pipeline.legacyFragmentStorage?MINE_GFX_STORAGE_BUFFER:MINE_GFX_CONSTANT_BUFFER;
        const auto slice=uploadInline(command,fragmentBytes,fragmentLength,usage,diag,capacity);
        bindings.push_back({MINE_MSL_FRAGMENT,0,slice.buffer,slice.offset,fragmentLength});
    }
    mine_gfx_group *group=nullptr;
    if(mine_gfx_group_create(pipeline.value,bindings.data(),bindings.size(),&group,diag,capacity))
        throw Failure{MINE_METAL_BACKEND,diag&&capacity&&*diag?diag:"Metal resource group creation failed"};
    return {group,mine_gfx_group_destroy};
}
int renderSamplerCreate(uint64_t deviceHandle,const mine_metal_render_sampler_options *options,uint64_t *out,
        char *diag,size_t capacity) {
    constexpr size_t legacySize=offsetof(mine_metal_render_sampler_options,mip_filter);
    static_assert(legacySize==24 && sizeof(mine_metal_render_sampler_options)==32);
    if(out)*out=0;
    return guarded(diag,capacity,[&] {
        require(out&&options&&(options->struct_size==legacySize||options->struct_size==sizeof(*options)),
                MINE_METAL_INVALID,"invalid Metal sampler descriptor");
        bool legacy=options->struct_size==legacySize;
        auto device=lookup<Device>(deviceHandle,Kind::Device);
        auto sampler=std::make_shared<Sampler>(device);
        mine_gfx_sampler_options config{options->min_filter,options->mag_filter,options->address_s,
                                        options->address_t,options->address_r};
        if(int status=mine_gfx_sampler_create_filtered(device->graphics,&config,legacy?0:options->mip_filter,
                legacy?1:options->max_anisotropy,&sampler->value,diag,capacity))
            throw Failure{status==MINE_GFX_UNSUPPORTED?MINE_METAL_UNSUPPORTED:MINE_METAL_BACKEND,
                          diag&&capacity&&*diag?diag:"Metal sampler creation failed"};
        *out=save(sampler);
    });
}
struct RenderStreams {
    std::vector<mine_gfx_vertex_buffer_binding> buffers;
    std::array<uint64_t,31> sizes{};
};
DrawGroup renderBoundGroup(const Command &command,const Pipeline &pipeline,const Buffer *vertices,
        uint64_t offset,const mine_metal_render_binding *bound,size_t count,
        RenderStreams *streams,
        std::vector<std::shared_ptr<Buffer>> &streamBuffers,bool indexed,
        char *diag,size_t capacity) {
    static_assert(sizeof(mine_metal_render_binding)==40);
    constexpr uint32_t bases[]{0,31,62,190,206,237,365,381};
    static_assert(bases[MINE_METAL_RENDER_VERTEX_SAMPLER]==MINE_METAL_RENDER_BINDING_LIMIT);
    require((bound||!count)&&count<=MINE_METAL_RENDER_BINDING_LIMIT&&command.device==pipeline.device,
            MINE_METAL_INVALID,"invalid Metal render resources or binding table");
    std::vector<mine_gfx_buffer_binding> buffers;
    std::vector<mine_gfx_render_texture> textures;
    std::vector<mine_gfx_render_sampler> samplers;
    std::vector<std::shared_ptr<Object>> retained;
    require(!vertices || vertices->device == command.device,
            MINE_METAL_INVALID, "foreign Metal vertex buffer");
    std::array<const mine_metal_render_binding *,MINE_METAL_RENDER_BINDING_LIMIT> bindings{};
    for(size_t i=0;i<count;++i) {
        const auto &entry=bound[i];
        require(entry.kind>=MINE_METAL_RENDER_VERTEX_CONSTANT&&entry.kind<=MINE_METAL_RENDER_VERTEX_SAMPLER,
                MINE_METAL_INVALID,"unknown Metal render resource kind");
        uint32_t base=bases[entry.kind-1];
        require(entry.index<bases[entry.kind]-base,MINE_METAL_INVALID,"invalid Metal render resource index");
        auto &binding=bindings[base+entry.index];
        require(!binding,MINE_METAL_INVALID,"duplicate Metal render resource index");
        binding=&entry;
        if(entry.kind==MINE_METAL_RENDER_VERTEX_STREAM) {
            require(streams,MINE_METAL_INVALID,"vertex streams require a stateful draw");
            mine_gfx_buffer *buffer=nullptr;
            uint64_t streamOffset=entry.offset;
            uint64_t inlineSize=0;
            const bool shaderFetch=pipeline.shaderFetchStreams&(1u<<entry.index);
            if(entry.handle) {
                require(!entry.bytes&&!entry.length,MINE_METAL_INVALID,"Metal vertex stream mixes buffer and inline data");
                auto owner=lookup<Buffer>(entry.handle,Kind::Buffer);
                require(owner->device==command.device,MINE_METAL_INVALID,"foreign Metal vertex stream buffer");
                buffer=owner->value;
                streamBuffers.push_back(std::move(owner));
            } else {
                require(!entry.offset&&entry.bytes&&entry.length&&entry.length<=4096,
                        MINE_METAL_INVALID,"invalid inline Metal vertex stream");
                uint32_t usage=MINE_GFX_VERTEX_BUFFER;
                if (shaderFetch) usage|=MINE_GFX_STORAGE_BUFFER;
                const auto slice=uploadInline(command,entry.bytes,entry.length,usage,diag,capacity,indexed&&!shaderFetch);
                buffer=slice.buffer;
                streamOffset=slice.offset;
                inlineSize=entry.length;
            }
            streams->sizes[streams->buffers.size()]=inlineSize;
            streams->buffers.push_back({entry.index,buffer,streamOffset});
            if (shaderFetch) {
                uint64_t size=mine_gfx_buffer_size(buffer);
                require(streamOffset<size,MINE_METAL_INVALID,"Metal shader vertex stream starts beyond its buffer");
                buffers.push_back({MINE_MSL_VERTEX,MINE_GFX_VERTEX_FETCH_BINDING_BASE+entry.index,
                                   buffer,streamOffset,inlineSize?inlineSize:size-streamOffset});
            }
        }
    }
    for(const auto &slot:pipeline.slots) {
        uint32_t base=bases[slot.kind-1];
        require(slot.index<bases[slot.kind]-base,MINE_METAL_UNSUPPORTED,"reflected render slot exceeds Metal limits");
        auto *binding=bindings[base+slot.index];
        if(!binding&&slot.kind==MINE_METAL_RENDER_VERTEX_CONSTANT)
            binding=bindings[bases[MINE_METAL_RENDER_VERTEX_STREAM-1]+slot.index];
        if (!binding && slot.kind == MINE_METAL_RENDER_VERTEX_CONSTANT && slot.index == 0 && vertices) {
            if (slot.storage) renderVertexBinding(command,pipeline,*vertices,offset,buffers);
            else buffers.push_back({MINE_MSL_VERTEX,0,vertices->value,offset,slot.bytes});
            continue;
        }
        if(!binding) {
            const char *kind=slot.kind==MINE_METAL_RENDER_VERTEX_CONSTANT?"vertex buffer":
                slot.kind==MINE_METAL_RENDER_FRAGMENT_CONSTANT?"fragment buffer":
                slot.kind==MINE_METAL_RENDER_VERTEX_TEXTURE?"vertex texture":
                slot.kind==MINE_METAL_RENDER_VERTEX_SAMPLER?"vertex sampler":
                slot.kind==MINE_METAL_RENDER_FRAGMENT_TEXTURE?"fragment texture":"fragment sampler";
            throw Failure{MINE_METAL_INVALID,"missing Metal "+std::string(kind)+" at index "+std::to_string(slot.index)};
        }
        const auto &entry=*binding;
        const bool isTexture = slot.kind == MINE_METAL_RENDER_FRAGMENT_TEXTURE || slot.kind == MINE_METAL_RENDER_VERTEX_TEXTURE;
        const bool isSampler = slot.kind == MINE_METAL_RENDER_FRAGMENT_SAMPLER || slot.kind == MINE_METAL_RENDER_VERTEX_SAMPLER;
        if (isTexture || isSampler) {
            const uint32_t stage = slot.kind == MINE_METAL_RENDER_VERTEX_TEXTURE || slot.kind == MINE_METAL_RENDER_VERTEX_SAMPLER
                ? MINE_GFX_RENDER_VERTEX_RESOURCE : 0;
            require(entry.handle&&!entry.offset&&!entry.bytes&&!entry.length,MINE_METAL_INVALID,"invalid Metal sampled resource binding");
            if (isTexture) {
                auto texture=lookup<Texture>(entry.handle,Kind::Texture);
                require(texture->device==command.device,MINE_METAL_INVALID,"foreign Metal render texture");
                textures.push_back({slot.index,stage,texture->value});
                retained.push_back(std::move(texture));
            } else {
                auto sampler=lookup<Sampler>(entry.handle,Kind::Sampler);
                require(sampler->device==command.device,MINE_METAL_INVALID,"foreign Metal render sampler");
                samplers.push_back({slot.index,stage,sampler->value});
                retained.push_back(std::move(sampler));
            }
            continue;
        }
        uint32_t stage=slot.kind==MINE_METAL_RENDER_VERTEX_CONSTANT?MINE_MSL_VERTEX:MINE_MSL_FRAGMENT;
        if(entry.handle) {
            require(!entry.bytes&&!entry.length,MINE_METAL_INVALID,"Metal constant has both a buffer and inline bytes");
            auto buffer=lookup<Buffer>(entry.handle,Kind::Buffer);
            require(buffer->device==command.device,MINE_METAL_INVALID,"foreign Metal render constant buffer");
            uint64_t length = slot.bytes;
            if (slot.storage) {
                const uint64_t size = mine_gfx_buffer_size(buffer->value);
                require(entry.offset < size,MINE_METAL_INVALID,"Metal render storage offset outside buffer");
                length = size - entry.offset;
            }
            buffers.push_back({stage,slot.index,buffer->value,entry.offset,length});
            retained.push_back(std::move(buffer));
        } else {
            require(!entry.offset&&entry.bytes&&entry.length>=slot.bytes&&entry.length<=4096,
                    MINE_METAL_INVALID,"invalid inline Metal render constant length");
            const size_t length = slot.storage ? entry.length : slot.bytes;
            const uint32_t usage = slot.storage ? MINE_GFX_STORAGE_BUFFER : MINE_GFX_CONSTANT_BUFFER;
            const auto slice=uploadInline(command,entry.bytes,length,usage,diag,capacity);
            buffers.push_back({stage,slot.index,slice.buffer,slice.offset,length});
        }
    }
    mine_gfx_group *group=nullptr;
    if(mine_gfx_group_create_render(pipeline.value,buffers.data(),buffers.size(),textures.data(),textures.size(),
                                    samplers.data(),samplers.size(),&group,diag,capacity))
        throw Failure{MINE_METAL_BACKEND,diag&&capacity&&*diag?diag:"Metal render resource binding failed"};
    return {group,mine_gfx_group_destroy};
}
int encoderDrawResources(uint64_t commandHandle,uint64_t pipelineHandle,uint64_t vertexHandle,uint64_t offset,
        uint32_t first,uint32_t count,const mine_metal_render_binding *bound,size_t bindingCount,
        char *diag,size_t capacity) {
    return guarded(diag,capacity,[&] {
        auto command=lookup<Command>(commandHandle,Kind::Command);
        auto pipeline=lookup<Pipeline>(pipelineHandle,Kind::Pipeline);
        auto vertices=lookup<Buffer>(vertexHandle,Kind::Buffer);
        std::vector<std::shared_ptr<Buffer>> streamBuffers;
        auto group=renderBoundGroup(*command,*pipeline,vertices.get(),offset,bound,bindingCount,nullptr,
                                    streamBuffers,false,diag,capacity);
        if(mine_gfx_command_draw(command->value,group.get(),vertices->value,offset,first,count,diag,capacity))
            throw Failure{MINE_METAL_BACKEND,diag&&capacity&&*diag?diag:"Metal bound render draw failed"};
    });
}
int encoderDrawState(uint64_t commandHandle,uint64_t pipelineHandle,uint64_t vertexHandle,uint64_t offset,
        const mine_metal_render_draw *draw,const mine_metal_render_binding *bound,size_t bindingCount,
        char *diag,size_t capacity) {
    return guarded(diag,capacity,[&] {
        require(draw&&(draw->struct_size==sizeof(*draw)||draw->struct_size==offsetof(mine_metal_render_draw,depth_clip_mode))&&
                !draw->reserved,MINE_METAL_INVALID,"invalid Metal render draw ABI");
        auto command=lookup<Command>(commandHandle,Kind::Command);
        auto pipeline=lookup<Pipeline>(pipelineHandle,Kind::Pipeline);
        auto vertices=vertexHandle ? lookup<Buffer>(vertexHandle,Kind::Buffer) : nullptr;
        auto indices=draw->indices ? lookup<Buffer>(draw->indices,Kind::Buffer) : nullptr;
        RenderStreams streams;
        std::vector<std::shared_ptr<Buffer>> streamBuffers;
        auto group=renderBoundGroup(*command,*pipeline,vertices.get(),offset,bound,bindingCount,&streams,
                                    streamBuffers,indices!=nullptr,diag,capacity);
        auto v=draw->viewport;
        mine_gfx_render_state state={{v[0],v[1],v[2],v[3],v[4],v[5]},
            {draw->scissor[0],draw->scissor[1],draw->scissor[2],draw->scissor[3]},draw->has_scissor,
            draw->cull_mode,draw->clockwise,draw->depth_compare,draw->depth_write,draw->triangle_strip};
        if(draw->struct_size==sizeof(*draw)) {
            state.depth_clip_mode=draw->depth_clip_mode;
            state.triangle_fill_mode=draw->triangle_fill_mode;
            state.depth_bias=draw->depth_bias;state.depth_bias_slope=draw->depth_bias_slope;state.depth_bias_clamp=draw->depth_bias_clamp;
            std::copy_n(draw->blend_color,4,state.blend_color);
        }
        int status=mine_gfx_command_draw_streams_with_ranges(command->value,group.get(),vertices?vertices->value:nullptr,offset,
            streams.buffers.data(),streams.sizes.data(),streams.buffers.size(),
            indices?indices->value:nullptr,draw->index_offset,draw->index_type,draw->first,draw->count,
            draw->instances,draw->base_vertex,draw->first_instance,&state,diag,capacity);
        if(status)throw Failure{MINE_METAL_BACKEND,diag&&capacity&&*diag?diag:"Metal render draw failed"};
    });
}
int encoderDraw(uint64_t commandHandle,uint64_t pipelineHandle,uint64_t vertexHandle,uint64_t vertexOffset,
                const void *fragmentBytes,size_t fragmentLength,uint32_t first,uint32_t count,char *diag,size_t capacity) {
    return guarded(diag,capacity,[&]{
        auto command=lookup<Command>(commandHandle,Kind::Command);
        auto pipeline=lookup<Pipeline>(pipelineHandle,Kind::Pipeline);
        auto vertices=lookup<Buffer>(vertexHandle,Kind::Buffer);
        auto group=renderGroup(*command,*pipeline,*vertices,vertexOffset,fragmentBytes,fragmentLength,diag,capacity);
        if(mine_gfx_command_draw(command->value,group.get(),vertices->value,vertexOffset,first,count,diag,capacity))
            throw Failure{MINE_METAL_BACKEND,diag&&capacity&&*diag?diag:"Metal draw failed"};
    });
}
int encoderDrawIndirect(uint64_t commandHandle,uint64_t pipelineHandle,uint64_t vertexHandle,uint64_t vertexOffset,
                        uint64_t argsHandle,uint64_t argsOffset,const void *fragmentBytes,size_t fragmentLength,
                        char *diag,size_t capacity) {
    return guarded(diag,capacity,[&]{
        auto command=lookup<Command>(commandHandle,Kind::Command);
        auto pipeline=lookup<Pipeline>(pipelineHandle,Kind::Pipeline);
        auto vertices=lookup<Buffer>(vertexHandle,Kind::Buffer);
        auto arguments=lookup<Buffer>(argsHandle,Kind::Buffer);
        require(arguments->device==command->device,MINE_METAL_INVALID,"Metal indirect buffer belongs to a different device");
        auto group=renderGroup(*command,*pipeline,*vertices,vertexOffset,fragmentBytes,fragmentLength,diag,capacity);
        int status=mine_gfx_command_draw_indirect(command->value,group.get(),vertices->value,vertexOffset,
                                                 arguments->value,argsOffset,diag,capacity);
        if(status)throw Failure{status==MINE_GFX_UNSUPPORTED?MINE_METAL_UNSUPPORTED:MINE_METAL_BACKEND,
                               diag&&capacity&&*diag?diag:"Metal indirect draw failed"};
    });
}
int commandCommit(uint64_t h,char *d,size_t cap){return guarded(d,cap,[&]{auto c=lookup<Command>(h,Kind::Command);int st=mine_gfx_command_commit(c->value,d,cap);if(st)throw Failure{MINE_METAL_BACKEND,d&&*d?d:"Mine Metal: commit failed"};});}
int commandCommitOrdered(uint64_t handle, uint64_t queueHandle, uint32_t *scheduled, char *diag, size_t cap) {
    if (scheduled) *scheduled = 0;
    return guarded(diag, cap, [&] {
        require(scheduled, MINE_METAL_INVALID, "Missing Metal submission state output");
        auto command = lookup<Command>(handle, Kind::Command);
        if (queueHandle) {
            auto queue = lookup<Queue>(queueHandle, Kind::Queue);
            require(queue->device == command->device, MINE_METAL_INVALID,
                    "Metal command queue belongs to a different device");
        }
        int submitted = 0;
        const int status = mine_gfx_command_commit_ordered(command->value, queueHandle, &submitted, diag, cap);
        if (status)
            throw Failure{gfxStatus(status), diag && cap && *diag ? diag : "Metal command submission failed"};
        *scheduled = submitted != 0;
    });
}
int commandWaitScheduled(uint64_t handle, uint64_t timeout, char *diag, size_t cap) {
    return guarded(diag, cap, [&] {
        auto command = lookup<Command>(handle, Kind::Command);
        int status = mine_gfx_command_wait_scheduled(command->value, timeout, diag, cap);
        if (status == MINE_GFX_TIMEOUT)
            status = mine_gfx_command_expire_deferred(command->value, diag, cap);
        if (status)
            throw Failure{gfxStatus(status), diag && cap && *diag ? diag : "Metal command did not schedule"};
    });
}
int commandFinish(uint64_t h,uint64_t timeout,char *d,size_t cap){
    return guarded(d,cap,[&]{ auto c=lookup<Command>(h,Kind::Command); int st=mine_gfx_command_finish(c->value,timeout,d,cap); if(st) throw Failure{gfxStatus(st),d&&cap&&*d?d:"Mine Metal: finish failed"}; });
}
int commandReadback(uint64_t h,void *data,size_t bytes,uint64_t timeout,char *d,size_t cap){
    return guarded(d,cap,[&]{ auto c=lookup<Command>(h,Kind::Command); int st=mine_gfx_command_readback(c->value,data,bytes,timeout,d,cap); if(st) throw Failure{MINE_METAL_BACKEND,d&&*d?d:"Mine Metal: readback failed"}; });
}
static int surfaceMemoryStatus(int status) {
    switch(status) {
        case MINE_GFX_OK:return MINE_METAL_OK;
        case MINE_GFX_INVALID:return MINE_METAL_INVALID;
        case MINE_GFX_UNSUPPORTED:return MINE_METAL_UNSUPPORTED;
        case MINE_GFX_TIMEOUT:return MINE_METAL_TIMEOUT;
        default:return MINE_METAL_BACKEND;
    }
}
int surfaceMemoryCreate(size_t bytes,uint64_t *out,void **address,size_t *allocation) {
    if(out)*out=0;
    if(address)*address=nullptr;
    if(allocation)*allocation=0;
    return guarded(nullptr,0,[&]{
        require(out&&address&&allocation,MINE_METAL_INVALID,"invalid host allocation output");
        auto memory=std::make_shared<SurfaceMemory>();
        void *pointer=nullptr;
        size_t length=0;
        int status=mine_gfx_host_memory_create(bytes,&memory->value,&pointer,&length);
        if(status)throw Failure{surfaceMemoryStatus(status),"host allocation failed"};
        *out=save(std::move(memory));
        *address=pointer;
        *allocation=length;
    });
}
int surfaceMemoryWait(uint64_t handle,uint64_t timeout) {
    return guarded(nullptr,0,[&]{
        auto memory=lookup<SurfaceMemory>(handle,Kind::SurfaceMemory);
        int status=mine_gfx_host_memory_wait(memory->value,timeout);
        if(status)throw Failure{surfaceMemoryStatus(status),"host readback wait failed"};
    });
}
int commandReadbackSurface(uint64_t handle,uint64_t destination,size_t row,uint64_t timeout,
                           char *diag,size_t cap) {
    return guarded(diag,cap,[&]{
        auto command=lookup<Command>(handle,Kind::Command);
        auto memory=lookup<SurfaceMemory>(destination,Kind::SurfaceMemory);
        int status=mine_gfx_command_readback_host(command->value,memory->value,row,timeout,diag,cap);
        if(status)throw Failure{surfaceMemoryStatus(status),
            diag&&cap&&*diag?diag:"Mine Metal: direct host readback failed"};
    });
}
int textureSharing(uint64_t texture,uint32_t*out,char*d,size_t cap){
    if(out)*out=0;
    return guarded(d,cap,[&]{
        require(out,MINE_METAL_INVALID,"null texture-sharing output");auto t=lookup<Texture>(texture,Kind::Texture);
        mine_gfx_interop_info info{};info.struct_size=sizeof(info);
        if(mine_gfx_target_interop_info(t->value,&info,d,cap))throw Failure{MINE_METAL_BACKEND,d&&*d?d:"target-sharing query failed"};
        *out=info.external;
    });
}
uint64_t surfaceVersion(uint64_t handle) {
    auto command=metal_surface_command(handle);
    return command ? mine_gfx_command_external_version(command.get()) : 0;
}
#ifdef __OHOS__
int drawSurfaceColorspace(uint64_t, uint64_t, const mine_ui_gpu_state *,
                const struct mine_ui_gpu_rect *, const struct mine_ui_gpu_rect *,
                float, int, int, uint32_t, char *diagnosticText, size_t capacity) {
    diagnostic(diagnosticText, capacity, "OHOS Metal texture composition requires a NativeBuffer");
    return MINE_METAL_UNSUPPORTED;
}
#else
int drawSurfaceColorspace(uint64_t command,uint64_t renderer,const mine_ui_gpu_state*state,
                const struct mine_ui_gpu_rect*source,const struct mine_ui_gpu_rect*destination,
                float alpha,int flip,int linear,uint32_t transfer,char*d,size_t cap){
    return guarded(d,cap,[&]{
        require(transfer<=MINE_UI_IMAGE_LINEAR_SRGB,MINE_METAL_INVALID,"invalid GPU surface transfer");
        auto c=lookup<Command>(command,Kind::Command);
        require(c->texture!=nullptr,MINE_METAL_INVALID,"surface command has no retained texture");
        mine_gfx_interop_info identity{};identity.struct_size=sizeof(identity);
        if(mine_gfx_target_interop_info(c->texture->value,&identity,d,cap)||!identity.external)
            throw Failure{MINE_METAL_UNSUPPORTED,"surface has no external allocation"};
        if (ui_gpu_dmabuf_draw_is_clipped(renderer, state, source, destination, alpha)) {
            if (std::getenv("MINE_TRACE_GPU_UI"))
                std::fprintf(stderr, "mine: DMA-BUF UI image clipped renderer=%llu\n",
                             static_cast<unsigned long long>(renderer));
            return;
        }
        mine_gfx_dmabuf image{};image.struct_size=sizeof(image);
        mine_gfx_command *producer=c->value;
        std::unique_ptr<mine_gfx_command,decltype(&mine_gfx_command_destroy)> peer(nullptr,mine_gfx_command_destroy);
        bool focused=false;
        if(ui_gpu_is_other_device(renderer,identity,focused)){
            int result=mine_gfx_command_for_interactive_peer_display(c->value,focused,&producer,d,cap);
            if(result)throw Failure{result==MINE_GFX_UNSUPPORTED?MINE_METAL_UNSUPPORTED:MINE_METAL_BACKEND,
                                     d&&*d?d:"cross-device IOSurface unavailable"};
            peer.reset(producer);
        }
        int status=mine_gfx_command_export_dmabuf(producer,&image,d,cap);
        if(status)throw Failure{MINE_METAL_BACKEND,d&&*d?d:"external surface export failed"};
        int completion=-1;
        int draw=ui_gpu_draw_dmabuf(renderer,state,&image,&identity,source,destination,alpha,flip,linear,transfer,&completion,d,cap);
        bool safeFallback=draw&&completion==-1;
        if(completion>=-1){
            char releaseText[1024]{};
            int released=mine_gfx_command_release_dmabuf(producer,completion,releaseText,sizeof(releaseText));
            if(released){safeFallback=false;if(completion>=0)close(completion);throw Failure{MINE_METAL_BACKEND,releaseText};}
        }
        if(draw)throw Failure{safeFallback?MINE_METAL_UNSUPPORTED:MINE_METAL_BACKEND,d&&*d?d:"external surface composition failed; reuse remains blocked"};
        if (peer && c->device->peerWake) ui_gpu_remember_peer(renderer,c->device->peerWake);
    });
}
#endif
int drawSurface(uint64_t command,uint64_t renderer,const mine_ui_gpu_state*state,
                const struct mine_ui_gpu_rect*source,const struct mine_ui_gpu_rect*destination,
                float alpha,int flip,int linear,char*d,size_t cap){
    return drawSurfaceColorspace(command,renderer,state,source,destination,alpha,flip,linear,MINE_UI_IMAGE_DISPLAY_ENCODED,d,cap);
}
#ifdef __OHOS__
int textureFromVideo(uint64_t, uintptr_t, uint32_t, uint32_t, uint32_t,
                     uint64_t *out, char *diagnosticText, size_t capacity) {
    if (out) *out = 0;
    diagnostic(diagnosticText, capacity, "OHOS Metal video texture import requires a NativeBuffer");
    return MINE_METAL_UNSUPPORTED;
}
#else
int textureFromVideo(uint64_t dh,uintptr_t frame,uint32_t plane,uint32_t width,uint32_t height,
                     uint64_t *out,char *diag,size_t cap) {
    if(out)*out=0;
    return guarded(diag,cap,[&]{
        require(out&&frame&&plane<2&&width&&height,MINE_METAL_INVALID,"invalid decoded IOSurface plane");
        auto device=lookup<Device>(dh,Kind::Device);
        mine_gfx_target *raw=nullptr;
        uint32_t format=0;int status=decode_metal_plane(frame,device->graphics,plane,width,height,&raw,diag,cap,&format);
        if(status)throw Failure{MINE_METAL_UNSUPPORTED,diag&&cap&&*diag?diag:"decoded plane unavailable on this Metal device"};
        std::unique_ptr<mine_gfx_target,decltype(&mine_gfx_target_destroy)> owner(raw,mine_gfx_target_destroy);
        auto texture=std::make_shared<Texture>(device,raw,width,height,format);
        owner.release();
        *out=save(texture);
    });
}
#endif
int commandState(uint64_t h,char *d,size_t cap){return guarded(d,cap,[&]{auto c=lookup<Command>(h,Kind::Command);if(d&&cap)std::snprintf(d,cap,"%d",mine_gfx_command_state(c->value));});}

int liveGet(uint64_t *out,size_t count,char *d,size_t cap){return guarded(d,cap,[&]{require(out&&count==6,MINE_METAL_INVALID,"Mine Metal: live-object ABI requires 6 counters");mine_gfx_live_objects(out);});}
int release(uint64_t h,char *d,size_t cap) {
    return guarded(d,cap,[&]{std::shared_ptr<Object> object;
        {std::lock_guard lock(handlesMutex);auto it=handles.find(h);require(it!=handles.end(),MINE_METAL_INVALID,"Mine Metal: releasing invalid handle");object=std::move(it->second);handles.erase(it);}
        // Finalizers run outside the handle registry mutex.
    });
}
void surfaceMemoryRelease(uint64_t handle) {
    (void)release(handle,nullptr,0);
}
#include "metal_compute.inc"
} // namespace
std::shared_ptr<mine_gfx_command> metal_surface_command(uint64_t handle,mine_gfx_interop_info *info) {
    try {
        auto command=lookup<Command>(handle,Kind::Command);
        if(info&&(!command->texture||mine_gfx_target_interop_info(command->texture->value,info,nullptr,0)))
            return {};
        auto *value=command->value;
        return std::shared_ptr<mine_gfx_command>(std::move(command),value);
    } catch (...) { return {}; }
}
size_t metal_tensor_element_size(uint64_t texture) {
    try {
        const uint32_t format = lookup<Texture>(texture, Kind::Texture)->format;
        if (format == 115) return sizeof(uint16_t); // MTLPixelFormatRGBA16Float
        if (format == 125) return sizeof(float);    // MTLPixelFormatRGBA32Float
    } catch (const Failure &) {}
    return 0;
}
std::shared_ptr<mine_gfx_device> metal_encode_graphics_device(const uint8_t uuid[16]) {
    try {
        auto owner=sharedDevice(uuid,graphicsFlags(),false,nullptr,0);
        return owner?std::shared_ptr<mine_gfx_device>(owner,owner->graphics):nullptr;
    } catch(const std::bad_alloc &) { return {}; }
}
uint64_t metal_preferred_registry_id() {
    const char *vendorText=std::getenv("MINE_METAL_DEVICE_VENDOR");
    // Vulkan device-selection layers already implement DRI_PRIME indices, PCI
    // selectors and visibility restrictions. Respect their enumeration order.
    const auto enabled=[](const char *name){const char *v=std::getenv(name);return v&&*v;};
    if(enabled("DRI_PRIME")||enabled("MESA_VK_DEVICE_SELECT")||enabled("__NV_PRIME_RENDER_OFFLOAD")) {
        uint32_t vendor=0;
        if(vendorText&&*vendorText&&!decode_devices::vendor_number(vendorText,vendor))return 0;
        mine_gfx_adapter first{};size_t count=0;
        return !mine_gfx_device_list(vendor,&first,1,&count,nullptr,0)&&count?first.registry_id:0;
    }
    if(vendorText&&*vendorText)return 0;
#ifdef MINE_HAVE_CGL_VIDEO
    if(auto *display=wayland_display_for_adapter()) {
        VideoPresenter feedback(display);
        auto physical=feedback.mainPhysicalDevice();
        if(!physical.empty()) {
            static std::mutex mutex;
            static std::string cachedPath;
            static uint64_t registry=0;
            std::lock_guard lock(mutex);
            if(physical!=cachedPath) {
                registry=registryForPhysical(physical);
                cachedPath=std::move(physical);
            }
            return registry;
        }
    }
#endif
    return 0;
}
bool metal_default_graphics_adapter(mine_gfx_adapter &out) {
    uint32_t vendor=0;
    if(const char *value=std::getenv("MINE_METAL_DEVICE_VENDOR");value&&*value){
        char *end=nullptr;unsigned long id=std::strtoul(value,&end,0);
        if(!end||*end||id>UINT32_MAX)return false;
        vendor=static_cast<uint32_t>(id);
    }
    try {
        size_t count=0;
        if(mine_gfx_device_list(vendor,nullptr,0,&count,nullptr,0)||!count)return false;
        std::vector<mine_gfx_adapter> adapters(count);
        if(mine_gfx_device_list(vendor,adapters.data(),adapters.size(),&count,nullptr,0)||
           !count||count>adapters.size())return false;
        const auto preferred=metal_preferred_registry_id();
        for(size_t i=0;i<count&&preferred;i++)if(adapters[i].registry_id==preferred){out=adapters[i];return true;}
        for(size_t i=0;i<count;i++)if(!adapters[i].low_power){out=adapters[i];return true;}
        out=adapters.front();return true;
    } catch(const std::bad_alloc &) { return false; }
}
std::shared_ptr<mine_gfx_device> metal_video_graphics_device() {
    if(!videoRequested())return {};
    uint32_t vendor=0;
    if(const char *value=std::getenv("MINE_METAL_DEVICE_VENDOR");value&&*value){
        char *end=nullptr;unsigned long id=std::strtoul(value,&end,0);
        if(!end||*end||id>UINT32_MAX)return {};
        vendor=static_cast<uint32_t>(id);
    }
    mine_gfx_adapter adapters[16]{};
    size_t count=0;
    if(mine_gfx_device_list(vendor,adapters,16,&count,nullptr,0) || !count)return {};
    const size_t n=std::min(count,size_t(16));
    if(const auto preferred=metal_preferred_registry_id()) {
        for(size_t i=0;i<n;++i)if(adapters[i].registry_id==preferred) {
            auto owner=sharedDevice(adapters[i].uuid,graphicsFlags(),true,nullptr,0);
            return owner?std::shared_ptr<mine_gfx_device>(owner,owner->graphics):nullptr;
        }
    }
    auto take=[&](bool discrete) -> std::shared_ptr<mine_gfx_device> {
        for(size_t i=0;i<n;i++) {
            if(bool(adapters[i].low_power)==discrete)continue;
            auto owner=sharedDevice(adapters[i].uuid,graphicsFlags(),true,nullptr,0);
            if(owner)return std::shared_ptr<mine_gfx_device>(owner,owner->graphics);
        }
        return {};
    };
    if(auto device=take(true))return device;
    return take(false);
}
uintptr_t metal_symbol(const std::string &name) {
    if (name == "_mine_host_metal_buffer_mapping") return reinterpret_cast<uintptr_t>(bufferMapping);
    if (name == "_mine_host_metal_buffer_mapping_span") return reinterpret_cast<uintptr_t>(bufferMappingSpan);
#define ENTRY(symbol,function) if(name=="_mine_host_metal_" symbol)return reinterpret_cast<uintptr_t>(&function)
    ENTRY("archive_create",archiveCreate);ENTRY("archive_data",archiveData);
    ENTRY("render_pipeline_archive",renderPipelineArchive);ENTRY("compute_pipeline_archive",computePipelineArchive);
    ENTRY("compute_indirect_bindings",computeIndirectBindings);ENTRY("argument_buffer_layout",argumentBufferLayout);ENTRY("binary_metadata",binaryMetadata);ENTRY("function_link",functionLink);
    ENTRY("binary_library_create",binaryLibraryCreate);ENTRY("compute_pipeline_create",computePipelineCreate);ENTRY("compute_command",computeCommand);ENTRY("compute_dispatch",computeDispatch);ENTRY("compute_copy",computeCopy);
    ENTRY("compute_set_bytes",computeSetBytes);
    ENTRY("scale_encode",scaleEncode);ENTRY("gaussian_encode",gaussianEncode);ENTRY("spatial_scale_encode",spatialScaleEncode);ENTRY("tensor_create",tensorCreate);ENTRY("tensor_create_format",tensorCreateFormat);ENTRY("half_create",halfCreate);ENTRY("tensor_upload",tensorUpload);ENTRY("tensor_encode",tensorEncode);ENTRY("tensor_encode_binary",tensorEncodeBinary);ENTRY("tensor_encode_rearrange",tensorEncodeRearrange);ENTRY("tensor_readback",tensorReadback);
    ENTRY("temporal_supported",temporalSupported);ENTRY("temporal_create",temporalCreate);ENTRY("temporal_encode",temporalEncode);
    ENTRY("texture_from_video",textureFromVideo);
    ENTRY("preferred_registry_id",metal_preferred_registry_id);ENTRY("device_list",deviceList);ENTRY("device_create_adapter",deviceCreateAdapter);
    ENTRY("depth_format_supported",depthFormatSupported);ENTRY("render_append_with_depth",renderAppendWithDepth);
    ENTRY("render_append_extent",renderAppendExtent);
    ENTRY("render_append_resolve",renderAppendResolve);
    ENTRY("sample_count_supported",sampleCountSupported);ENTRY("multisample_texture_create",multisampleTextureCreate);
    ENTRY("sampled_texture_create",sampledTextureCreate);
    ENTRY("mip_texture_create",mipTextureCreate);
    ENTRY("texture_upload",textureUpload);
    ENTRY("compute_copy_buffer",computeCopyBuffer);
    ENTRY("compute_barrier",computeBarrier);
    ENTRY("compute_icb_range",computeICBRange);
    ENTRY("compute_copy_texture",computeCopyTexture);
    ENTRY("compute_copy_texture_region",computeCopyTextureRegion);
    ENTRY("compute_mipmaps",computeMipmaps);
    ENTRY("draw_surface_colorspace",drawSurfaceColorspace);
    ENTRY("device_create",deviceCreate);ENTRY("device_info_get",deviceInfo);ENTRY("queue_create",queueCreate);
    ENTRY("device_sample_timestamps",deviceSampleTimestamps);
    ENTRY("device_allocated_size",deviceAllocatedSize);
    ENTRY("texture_sharing",textureSharing);
    ENTRY("surface_memory_create",surfaceMemoryCreate);
    ENTRY("surface_memory_wait",surfaceMemoryWait);
    ENTRY("surface_memory_release",surfaceMemoryRelease);
    ENTRY("command_readback_surface",commandReadbackSurface);
    ENTRY("surface_version",surfaceVersion);
    ENTRY("library_create_options",libraryCreateOptions);
    ENTRY("library_create",libraryCreate);ENTRY("library_count",libraryCount);ENTRY("library_entry",libraryEntry);
    ENTRY("function_input_attributes",functionInputAttributes);
    ENTRY("function_color_program",functionColorProgram);
    ENTRY("render_pipeline_reflection",renderPipelineReflection);
    ENTRY("function_create",functionCreate);ENTRY("function_create_constants",functionCreateConstants);ENTRY("function_words",functionWords);ENTRY("function_metrics",functionMetrics);ENTRY("render_pipeline_create",renderPipelineCreate);ENTRY("buffer_create",bufferCreate);ENTRY("buffer_contents",bufferContents);ENTRY("command_create",commandCreate);ENTRY("encoder_draw",encoderDraw);ENTRY("encoder_draw_indirect",encoderDrawIndirect);ENTRY("command_commit",commandCommit);ENTRY("command_finish",commandFinish);ENTRY("command_readback",commandReadback);ENTRY("command_state",commandState);ENTRY("handle_release",release);ENTRY("texture_create",textureCreate);ENTRY("command_for_texture",commandForTexture);ENTRY("render_append",renderAppend);ENTRY("command_output_clone",outputClone);ENTRY("handle_clone",cloneHandle);ENTRY("stats_get",statsGet);ENTRY("interop_stats_get",interopStatsGet);ENTRY("live_objects",liveGet);ENTRY("draw_surface",drawSurface);
    ENTRY("queue_marker",queueMarker);ENTRY("event_create",eventCreate<false>);ENTRY("event_encode",eventEncode);
    ENTRY("shared_event_create",eventCreate<true>);
    ENTRY("pass_fence_create",passFenceCreate);ENTRY("pass_fence_encode",passFenceEncode);
    ENTRY("heap_operation",heapOperation);
    ENTRY("event_encode_on_device",eventEncodeOnDevice);
    ENTRY("event_handle_create",eventHandleCreate);ENTRY("event_handle_encode",eventHandleEncode);
    ENTRY("event_handle_decode",eventHandleDecode);ENTRY("event_handle_open",eventHandleOpen);
    ENTRY("event_get_value",eventGetValue);ENTRY("event_set_value",eventSetValue);ENTRY("event_wait_value",eventWaitValue);
    ENTRY("command_commit_ordered",commandCommitOrdered);ENTRY("command_wait_scheduled",commandWaitScheduled);
    ENTRY("command_output_clone_current",outputCloneCurrent);
    ENTRY("render_sampler_create",renderSamplerCreate);ENTRY("encoder_draw_resources",encoderDrawResources);
    ENTRY("encoder_draw_state",encoderDrawState);
#undef ENTRY
    return 0;
}
} // namespace mine

#ifdef __OHOS__
extern "C" __attribute__((visibility("default"))) uintptr_t mine_ohos_metal_symbol(const char *name) {
    return mine::metal_symbol(name);
}
#endif
