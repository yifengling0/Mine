/* SPDX-License-Identifier: MIT */
#pragma once
#include "MineMovieBox.h"
#include <CoreGraphics/CGAffineTransform.h>

static inline CGAffineTransform movieAffineTransform(const uint8_t *matrix) {
    return CGAffineTransformMake(
        (int32_t)big32(matrix) / 65536.0, (int32_t)big32(matrix + 4) / 65536.0,
        (int32_t)big32(matrix + 12) / 65536.0, (int32_t)big32(matrix + 16) / 65536.0,
        (int32_t)big32(matrix + 24) / 65536.0, (int32_t)big32(matrix + 28) / 65536.0);
}
