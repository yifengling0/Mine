/* SPDX-License-Identifier: MIT */
#pragma once
#include <stdint.h>
typedef struct mine_terminal_attributes {
    uint64_t iflag,oflag,cflag,lflag;uint8_t chars[20];uint64_t ispeed,ospeed;
} mine_terminal_attributes;

enum mine_terminal_operation {
    MINE_TERMINAL_DRAIN,
    MINE_TERMINAL_FLUSH,
    MINE_TERMINAL_FLOW,
    MINE_TERMINAL_SEND_BREAK,
};
