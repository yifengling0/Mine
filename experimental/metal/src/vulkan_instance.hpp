// SPDX-License-Identifier: MIT
#pragma once

#include <vulkan/vulkan.h>

#ifdef __OHOS__
#include <vector>
#endif

namespace mine {

inline VkResult createVulkanInstance(const VkInstanceCreateInfo &options, VkInstance *instance) {
#ifdef __OHOS__
    // Use the same instance extensions as HSL's native Vulkan context.
    std::vector<const char *> extensions{VK_KHR_SURFACE_EXTENSION_NAME, "VK_OHOS_surface"};
    for (uint32_t index = 0; index < options.enabledExtensionCount; ++index)
        extensions.push_back(options.ppEnabledExtensionNames[index]);
    auto native = options;
    native.enabledExtensionCount = static_cast<uint32_t>(extensions.size());
    native.ppEnabledExtensionNames = extensions.data();
    VkResult result = vkCreateInstance(&native, nullptr, instance);
    if (result != VK_ERROR_EXTENSION_NOT_PRESENT && result != VK_ERROR_INCOMPATIBLE_DRIVER)
        return result;
#endif
    return vkCreateInstance(&options, nullptr, instance);
}

}
