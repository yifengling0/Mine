/* SPDX-License-Identifier: MIT */
#pragma once
#include <stdio.h>
#include <stdlib.h>

static inline void release_stream_line_buffer(FILE *stream) {
    if (!stream) return;
    free(stream->_lb._base);
    stream->_lb._base = NULL;
    stream->_lb._size = 0;
}
