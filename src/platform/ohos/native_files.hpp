// SPDX-License-Identifier: MIT
#pragma once
#include "bridge/namespace_path.hpp"

namespace mine::ohos {
class GuestFiles {
public:
    GuestFiles(const fs::path &sessionRoot, const fs::path &runtime, const fs::path &executable);
    ~GuestFiles();

private:
    namespace_paths::Root paths;
    const namespace_paths::Root *previous;
    const fs::path *previousExecutable;
};
std::optional<uintptr_t> nativeFileExport(std::string_view);
const namespace_paths::Root &guestFileRoot();
} // namespace mine::ohos
