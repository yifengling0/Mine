// SPDX-License-Identifier: MIT
#pragma once

#include <filesystem>

namespace mine::ohos {
std::filesystem::path extractDiskImageApplication(int source,
                                                  const std::filesystem::path &applications);
}
