// SPDX-License-Identifier: MIT
#pragma once
#include <cstddef>
#include <cstdint>

namespace mine {
int host_hardware_value(int32_t key, void *output, size_t *length);
uint64_t host_physical_memory();
#if defined(__OHOS__)
long host_active_processors();
#endif
}
