/* SPDX-License-Identifier: MIT */
#include <mine/window_abi.h>
#include <poll.h>
#include <unistd.h>

int main(void) {
    enum { width = 320, height = 240 };
    static uint32_t pixels[width * height];
    for (int y = 0; y < height; ++y)
        for (int x = 0; x < width; ++x)
            pixels[y * width + x] = y < height / 2 ?
                (x < width / 2 ? 0xffed4245 : 0xff57f287) :
                (x < width / 2 ? 0xff5865f2 : 0xfffee75c);
    if (mine_window_open(1, width, height, "Mine Wayland") ||
        mine_window_present(1, width, height, pixels)) return 1;
    struct pollfd display = {mine_window_display_fd(), POLLIN, 0};
    struct mine_window_event event;
    int result = 2;
    for (int attempt = 0; attempt < 600; ++attempt) {
        if (poll(&display, 1, 100) < 0 || mine_window_read() < 0) break;
        while (mine_window_next(&event) > 0)
            if (event.window == 1 && event.kind == MINE_WIN_BUTTON && event.pressed) {
                result = 0;
                goto done;
            }
    }
done:
    mine_window_close(1);
    return result;
}
