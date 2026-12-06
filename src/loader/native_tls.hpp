// SPDX-License-Identifier: MIT
#pragma once
#include <cstddef>
#include <cstdint>
#include <vector>

namespace mine {
uint64_t register_tls(const uint8_t *, uint64_t size, size_t alignment,
                      std::vector<uintptr_t> initializers);
void unregister_tls(uint64_t key);
void clear_thread_tls();
extern "C" void mine_tlv_thunk();
} // namespace mine
