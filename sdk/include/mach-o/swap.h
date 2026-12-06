/* SPDX-License-Identifier: MIT */
#pragma once
#include <mach-o/arch.h>
#include <mach-o/fat.h>
#ifdef __cplusplus
extern "C" {
#endif
void swap_fat_header(struct fat_header *, enum NXByteOrder);
void swap_fat_arch(struct fat_arch *, uint32_t count, enum NXByteOrder);
void swap_fat_arch_64(struct fat_arch_64 *, uint32_t count, enum NXByteOrder);
#ifdef __cplusplus
}
#endif
