// SPDX-License-Identifier: MIT -- caller-owned Vulkan pipeline caches and descriptor identities.
using ArchiveKey = std::array<unsigned char,1+mine::sha256Size>;
constexpr size_t maxArchiveEntries = 65536;
constexpr std::array<unsigned char,8> archiveMagic{'M','I','N','E','P','S','O',2};
struct ArchiveHeader {
    std::array<unsigned char,8> magic;
    uint32_t driverVersion, entryCount, cacheSize;
    std::array<unsigned char,mine::sha256Size> checksum;
};
static_assert(sizeof(ArchiveHeader)==52);

struct PipelineArchive {
    std::shared_ptr<Device> owner;
    VkPipelineCache cache{};
    std::set<ArchiveKey> entries;
    ~PipelineArchive() {
        if (cache) vkDestroyPipelineCache(owner->device,cache,nullptr);
    }
};
} // namespace
struct mine_gfx_pipeline_archive { PipelineArchive object; };
namespace {
struct ArchiveSelection {
    PipelineArchive *archive = nullptr;
    ArchiveKey key{};
    bool add = false;
    bool strict = false;
    VkPipelineCache cache() const { return archive ? archive->cache : VK_NULL_HANDLE; }
    void record() const {
        if (add) archive->entries.insert(key);
    }
};
ArchiveSelection selectArchive(const Device &device,const mine_gfx_archive_use *use,
                               unsigned char kind,const std::string &pipelineKey) {
    if (!use || (!use->count && !use->strict)) return {};
    need((!use->count || use->archives) && (!use->capture || (use->count==1 && !use->strict)),
         "invalid pipeline archive selection");
    ArchiveSelection result;
    result.key[0]=kind;
    need(mine::sha256(reinterpret_cast<const unsigned char *>(pipelineKey.data()),pipelineKey.size(),
                     result.key.data()+1), "pipeline identity checksum failed");
    for (size_t i=0; i<use->count; ++i) {
        auto *handle=use->archives[i];
        need(handle && handle->object.owner.get()==&device,"pipeline archive belongs to a different device");
        if (!result.archive && handle->object.entries.contains(result.key))
            result.archive=&handle->object;
    }
    if (use->capture && !result.archive) {
        result.archive=&use->archives[0]->object;
        need(result.archive->entries.size()<maxArchiveEntries,"Metal pipeline archive is full");
        result.add=true;
    }
    if (use->strict && !result.archive)
        throw Error(MINE_GFX_ARCHIVE_MISS,"pipeline was not recorded in a supplied binary archive");
    result.strict=use->strict;
    return result;
}
VkPipelineCreateFlags archivePipelineFlags(const Device &d,const ArchiveSelection &archive) {
    if (!archive.strict) return 0;
    if (!d.pipelineCacheControl)
        throw Error(MINE_GFX_UNSUPPORTED,"Vulkan driver does not support archive-only pipeline creation");
    return VK_PIPELINE_CREATE_FAIL_ON_PIPELINE_COMPILE_REQUIRED_BIT;
}
void checkArchivePipeline(VkResult result,const char *operation) {
    if (result==VK_PIPELINE_COMPILE_REQUIRED)
        throw Error(MINE_GFX_ARCHIVE_MISS,"Vulkan requires compilation for this binary archive pipeline");
    vkcheck(result,operation);
}
