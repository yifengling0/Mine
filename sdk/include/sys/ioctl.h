/* SPDX-License-Identifier: MIT */
#pragma once
#include "../mine/ioctl_abi.h"
#define TIOCGWINSZ 0x40087468UL
#define TIOCSWINSZ MINE_DARWIN_TIOCSWINSZ
#define FIONBIO MINE_DARWIN_FIONBIO
#define FIONREAD MINE_DARWIN_FIONREAD
struct winsize {
    unsigned short ws_row, ws_col, ws_xpixel, ws_ypixel;
};
#ifdef __cplusplus
extern "C" {
#endif
int ioctl(int, unsigned long, ...);
#ifdef __cplusplus
}
#endif
