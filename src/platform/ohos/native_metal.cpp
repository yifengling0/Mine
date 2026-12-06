// SPDX-License-Identifier: MIT
#include "../../../sdk/include/mine/metal_abi.h"
#include <mine_gfx_adapter.h>
#include <cstdio>
#include <dlfcn.h>
#include <hilog/log.h>
#include <optional>
#include <string>
#include <string_view>

namespace mine::ohos {
namespace {
int reportNoMetalCommands(char *diagnostic, size_t capacity) {
    if (diagnostic && capacity) std::snprintf(diagnostic, capacity, "Metal commands are unavailable on this host");
    return MINE_METAL_UNSUPPORTED;
}

int listDevices(mine_gfx_adapter *out, size_t capacity, size_t *count, char *, size_t) {
    if (!count || (capacity && !out)) return MINE_METAL_INVALID;
    *count = 0;
    return MINE_METAL_OK;
}

int deviceInfo(const uint8_t *, mine_metal_handle *handle, mine_metal_device_info *,
               char *diagnostic, size_t capacity) {
    if (handle) *handle = 0;
    return reportNoMetalCommands(diagnostic, capacity);
}

int queueCreate(mine_metal_handle, mine_metal_handle *out, char *diagnostic, size_t capacity) {
    if (out) *out = 0;
    return reportNoMetalCommands(diagnostic, capacity);
}

int textureCreate(mine_metal_handle, uint32_t, uint32_t, uint32_t,
                  mine_metal_handle *out, char *diagnostic, size_t capacity) {
    if (out) *out = 0;
    return reportNoMetalCommands(diagnostic, capacity);
}

int bufferCreate(mine_metal_handle, uint64_t, uint32_t,
                 mine_metal_handle *out, char *diagnostic, size_t capacity) {
    if (out) *out = 0;
    return reportNoMetalCommands(diagnostic, capacity);
}

int binaryLibraryCreate(mine_metal_handle, const void *, size_t, mine_metal_handle *out,
                        char *diagnostic, size_t capacity) {
    if (out) *out = 0;
    return reportNoMetalCommands(diagnostic, capacity);
}

int cloneOutput(mine_metal_handle, mine_metal_handle, mine_metal_handle *out, char *diagnostic, size_t capacity) {
    if (out) *out = 0;
    return reportNoMetalCommands(diagnostic, capacity);
}
} // namespace

std::optional<uintptr_t> nativeMetalExport(std::string_view name) {
    if (!name.starts_with("_mine_host_metal_")) return std::nullopt;
    using Resolve = uintptr_t (*)(const char *);
    static const auto resolve = [] {
        auto *library = dlopen("libmine_metal_ohos.so", RTLD_NOW | RTLD_LOCAL);
        auto symbol = library ? reinterpret_cast<Resolve>(dlsym(library, "mine_ohos_metal_symbol")) : nullptr;
        if (symbol) {
            OH_LOG_Print(LOG_APP, LOG_INFO, 0x1200, "MineGpu", "Metal backend loaded: OHOS Vulkan");
        } else {
            const char *error = dlerror();
            OH_LOG_Print(LOG_APP, LOG_WARN, 0x1200, "MineGpu", "Metal backend unavailable: %{public}s",
                         error ? error : "resolver missing");
            if (library) dlclose(library);
        }
        return symbol;
    }();
    if (resolve) {
        if (const auto address = resolve(std::string(name).c_str())) return address;
        return std::nullopt;
    }
    if (name == "_mine_host_metal_preferred_registry_id") return uintptr_t(+[]() -> uint64_t { return 0; });
    if (name == "_mine_host_metal_device_list") return uintptr_t(&listDevices);
    if (name == "_mine_host_metal_device_create_adapter") return uintptr_t(&deviceInfo);
    if (name == "_mine_host_metal_device_allocated_size")
        return uintptr_t(+[](mine_metal_handle) -> uint64_t { return 0; });
    // Capability queries use a boolean ABI even without a backend.
    if (name == "_mine_host_metal_sample_count_supported" || name == "_mine_host_metal_depth_format_supported")
        return uintptr_t(+[](mine_metal_handle, uint32_t) -> int { return 0; });
    if (name == "_mine_host_metal_queue_create") return uintptr_t(&queueCreate);
    if (name == "_mine_host_metal_texture_create" || name == "_mine_host_metal_sampled_texture_create")
        return uintptr_t(&textureCreate);
    if (name == "_mine_host_metal_buffer_create") return uintptr_t(&bufferCreate);
    if (name == "_mine_host_metal_binary_library_create") return uintptr_t(&binaryLibraryCreate);
    if (name == "_mine_host_metal_command_output_clone" || name == "_mine_host_metal_command_output_clone_current")
        return uintptr_t(&cloneOutput);
    return std::nullopt;
}
} // namespace mine::ohos
