// SPDX-License-Identifier: MIT
#pragma once
#include <cstddef>
#include <cstdint>
#include <string>
namespace mine {
size_t guest_good_size(size_t);
size_t guest_allocation_size(const void *);
void guest_allocation_statistics(void *);
void *guest_malloc(size_t);
void *guest_calloc(size_t, size_t);
void *guest_realloc(void *, size_t);
void guest_free(void *);
void *guest_arm64_purgeable_allocate(size_t, size_t);
size_t guest_arm64_purgeable_size(const void *);
void *guest_arm64_purgeable_resize(void *, size_t);
void guest_arm64_purgeable_free(void *);
void guest_arm64_purgeable_statistics(void *);
size_t guest_purgeable_pressure_relief(size_t);
int guest_try_free(void *);
int guest_posix_memalign(void **, size_t, size_t);
void *adopt_guest_allocation(void *);
void allocation_fork_prepare();
void allocation_fork_finish(bool child);
uintptr_t allocation_symbol(const std::string &);
} // namespace mine
