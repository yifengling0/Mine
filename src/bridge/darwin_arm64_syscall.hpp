// SPDX-License-Identifier: MIT
#pragma once
#include <cstdint>
#include <unistd.h>

namespace mine {
inline constexpr uint32_t darwin_arm64_svc = 0xd4001001; // svc #0x80
inline constexpr uint64_t darwin_arm64_carry = 1ull << 29;

inline bool darwin_arm64_process_syscall(uint64_t number, int64_t &first, uint64_t &second) {
    switch (number) {
    case 20: first = ::getpid(); second = ::getppid(); return true;
    case 24: first = ::getuid(); second = ::geteuid(); return true;
    case 25: first = ::geteuid(); return true;
    case 39: first = ::getppid(); return true;
    case 43: first = ::getegid(); return true;
    case 47: first = ::getgid(); second = ::getegid(); return true;
    default: return false;
    }
}
} // namespace mine
