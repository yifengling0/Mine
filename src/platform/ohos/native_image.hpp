// SPDX-License-Identifier: MIT
#pragma once
#include "native_threads.hpp"
#include <filesystem>
#include <vector>

namespace mine::session { struct TaskCommand; }

namespace mine::ohos {
std::filesystem::path guestRoot(const std::filesystem::path &executable);
int runProbeImage(const std::filesystem::path &file, bool diagnoseCalls, int control, GuestFailure failure,
                  std::vector<std::string> arguments, bool desktopMenu = false);
int runManagedTaskImage(const std::filesystem::path &file, int report, GuestFailure failure,
                        mine::session::TaskCommand task);
}
