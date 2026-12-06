// SPDX-License-Identifier: MIT
#pragma once
#include <cstdint>
#include <optional>
#include <string_view>

namespace mine::ohos {
std::optional<uintptr_t> nativeHostExport(std::string_view);
void setGuestEnvironmentSlot(char ***slot);
}
