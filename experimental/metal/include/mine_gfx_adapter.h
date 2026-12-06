/* SPDX-License-Identifier: MIT */
#pragma once
#include <stdint.h>

typedef struct mine_gfx_adapter {
    uint8_t uuid[16];
    uint64_t registry_id;
    uint32_t vendor, low_power;
} mine_gfx_adapter;
