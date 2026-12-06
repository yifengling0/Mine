// SPDX-License-Identifier: MIT
#pragma once
#include <cstddef>
#include <cstdint>
#include <string>
#include <vector>
namespace mine {
uintptr_t http_symbol(const std::string &name);
// Reuses the native verified HTTP transport and its single global initializer.
// Only HTTP(S), bounded redirects/body, with no guest callbacks or ownership.
int http_fetch_certificate(const char *, double, size_t, std::vector<uint8_t> &);
}
