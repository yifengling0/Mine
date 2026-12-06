// SPDX-License-Identifier: MIT
#pragma once
#include <cstdint>
#include <string>

namespace mine {
int arm64_calendar(long, void *, int);
long arm64_make_time(void *, int);
uintptr_t calendar_symbol(const std::string &);
}
