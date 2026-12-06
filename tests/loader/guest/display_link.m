/* SPDX-License-Identifier: MIT */
#include "cocoa_check.h"
#import <CoreGraphics/CoreGraphics.h>
#include <CoreVideo/CoreVideo.h>
#include <mach/mach_time.h>
#include <mine/display_abi.h>
#include <mine/window_abi.h>
#include <stdbool.h>
#include <string.h>
#include <unistd.h>
static unsigned frames;
static uint64_t previousOutput;
static CVReturn tick(CVDisplayLinkRef link, const CVTimeStamp *now, const CVTimeStamp *next,
                     CVOptionFlags flags, CVOptionFlags *out, void *ctx) {
    CHECK(ctx == &frames && !flags && out && now->version == 0 && now->videoTimeScale > 0);
    CHECK((now->flags & kCVTimeStampHostTimeValid) && next->hostTime > now->hostTime &&
          next->videoTime >= now->videoTime && now->videoRefreshPeriod == 1000);
    CHECK(now->hostTime <= mach_absolute_time() &&
          next->hostTime > __atomic_load_n(&previousOutput, __ATOMIC_RELAXED));
    if (now->flags & kCVTimeStampRateScalarValid)
        CHECK(now->rateScalar > 0 && next->rateScalar == now->rateScalar);
    __atomic_store_n(&previousOutput, next->hostTime, __ATOMIC_RELEASE);
    __atomic_add_fetch(&frames, 1, __ATOMIC_RELEASE);
    return 0;
}
static bool readWindow(void) {
    CHECK(mine_window_read() == 0);
    struct mine_window_event event;
    bool configured = false;
    while (mine_window_next(&event))
        configured |= event.kind == MINE_WIN_RESIZE;
    return configured;
}
static void checkPresentation(CVDisplayLinkRef link) {
    const int window = 42;
    const uint32_t fixedPeriod = 17000000;
    uint32_t pixels[32 * 32];
    for (unsigned i = 0; i < sizeof(pixels) / sizeof(*pixels); ++i)
        pixels[i] = 0xff00cc22;
    CHECK(!mine_window_open(window, 32, 32, "DisplayLink timing"));
    bool configured = false;
    for (int i = 0; i < 100 && !configured; ++i) {
        configured = readWindow();
        usleep(1000);
    }
    CHECK(configured);
    CHECK(!CVDisplayLinkStart(link));
    for (int i = 0; i < 100 && !__atomic_load_n(&frames, __ATOMIC_ACQUIRE); ++i) {
        readWindow();
        usleep(1000);
    }
    CHECK(__atomic_load_n(&frames, __ATOMIC_ACQUIRE));
    uint32_t id = CVDisplayLinkGetCurrentCGDisplay(link);
    CHECK(id);
    CHECK(!mine_window_present(window, 32, 32, pixels));
    pixels[0] ^= 0xff;
    CHECK(!mine_window_present(window, 32, 32, pixels));
    struct mine_display_presentation fixed = {0};
    double actual = 0;
    for (int i = 0; i < 100; ++i) {
        readWindow();
        mine_copy_display_presentation(id, &fixed);
        actual = CVDisplayLinkGetActualOutputVideoRefreshPeriod(link);
        if (fixed.measured_refresh_ns && actual > 0)
            break;
        usleep(1000);
    }
    CHECK(fixed.refresh_ns == fixedPeriod && fixed.measured_refresh_ns == fixedPeriod);
    CHECK(actual > 0.016999 && actual < 0.017001);
    // Skip several retraces with no submitted buffers. The measured rate
    // expires, but upcoming fixed-rate callback targets retain their phase.
    usleep(105000);
    uint64_t target = __atomic_load_n(&previousOutput, __ATOMIC_ACQUIRE);
    CHECK(target > fixed.host_time_ns && (target - fixed.host_time_ns) % fixedPeriod == 0);
    CHECK(CVDisplayLinkGetActualOutputVideoRefreshPeriod(link) == 0);

    // An idle surface supplies no additional presentation samples. A fixed
    // output must still target the same phase after the measurement expires.
    uint64_t idleUntil = fixed.host_time_ns + 1300000000;
    while (mach_absolute_time() < idleUntil)
        usleep(1000);
    uint64_t idleTarget = __atomic_load_n(&previousOutput, __ATOMIC_ACQUIRE);
    uint64_t remainder = (idleTarget - fixed.host_time_ns) % fixedPeriod;
    printf("display:idle fixed-phase remainder=%llu ns\n", (unsigned long long)remainder);
    CHECK(idleTarget > target && remainder == 0);
    CHECK(CVDisplayLinkGetActualOutputVideoRefreshPeriod(link) == 0);

    CHECK(!mine_window_present(window, 32, 32, pixels));
    int invalidated = 0;
    for (int i = 0; i < 100 && !invalidated; ++i) {
        readWindow();
        struct mine_display_presentation stale;
        invalidated = mine_copy_display_presentation(id, &stale);
        usleep(1000);
    }
    CHECK(invalidated);
    CHECK(CVDisplayLinkGetActualOutputVideoRefreshPeriod(link) == 0);

    CHECK(!mine_window_present(window, 32, 32, pixels));
    struct mine_display_presentation variable = {0};
    for (int i = 0; i < 100 && variable.host_time_ns <= fixed.host_time_ns; ++i) {
        readWindow();
        mine_copy_display_presentation(id, &variable);
        usleep(1000);
    }
    CHECK(variable.host_time_ns > fixed.host_time_ns);
    CHECK(!variable.refresh_ns && !variable.measured_refresh_ns);
    CHECK(!CVDisplayLinkStop(link));
    mine_window_close(window);
    puts("display:pipelined fixed and variable compositor feedback");
}
int main(int argc, char **argv) {
    @autoreleasepool {
        CHECK(CGRectEqualToRect(CGRectZero, NSZeroRect));
        CGRect rect = NSMakeRect(5, 6, 7, 8), inside = NSMakeRect(6, 8, 3, 2);
        CHECK(CGRectContainsRect(rect, inside) && CGRectContainsPoint(rect, NSMakePoint(7, 7)));
        CHECK(CGRectEqualToRect(CGRectIntersection(rect, inside), inside));
        CHECK(CGRectEqualToRect(CGRectIntersection(rect, NSMakeRect(0, 0, 1, 1)), CGRectNull));
        CGColorRef gray = CGColorCreateGenericGray(.25, .75);
        CHECK(CGColorGetNumberOfComponents(gray) == 2 && CGColorGetComponents(gray)[0] == .25 &&
              CGColorGetComponents(gray)[1] == .75);
        CGColorRelease(gray);
        CHECK(CVDisplayLinkCreateWithActiveCGDisplays(NULL) == kCVReturnInvalidArgument);
        CHECK(CVDisplayLinkSetCurrentCGDisplayFromOpenGLContext(NULL, NULL, NULL) ==
              kCVReturnInvalidArgument);
        CHECK(CVDisplayLinkGetNominalOutputVideoRefreshPeriod(NULL).flags == kCVIndefiniteTime.flags);
        CHECK(CVDisplayLinkGetActualOutputVideoRefreshPeriod(NULL) == 0);
        if (argc > 1) {
            uint32_t n = 0, actual = 0;
            CHECK(!CGGetOnlineDisplayList(0, NULL, &n) && n);
            CGDirectDisplayID *ids = calloc(n, sizeof(*ids));
            CHECK(ids);
            CHECK(!CGGetOnlineDisplayList(n, ids, &actual) && actual > 0 && actual <= n);
            CHECK(ids[0] && CGMainDisplayID() == ids[0]);
            CGRect bounds = CGDisplayBounds(ids[0]);
            CHECK(bounds.size.width > 0 && bounds.size.height > 0);
            free(ids);
            CVDisplayLinkRef link = NULL;
            CHECK(!CVDisplayLinkCreateWithActiveCGDisplays(&link));
            const CGLPixelFormatAttribute attributes[] = {kCGLPFAOffScreen, kCGLPFAColorSize, 24, 0};
            CGLPixelFormatObj format = NULL;
            GLint screens = 0;
            CGLContextObj context = NULL;
            CHECK(!CGLChoosePixelFormat(attributes, &format, &screens) && format && screens > 0);
            CHECK(!CGLCreateContext(format, NULL, &context) && context);
            CHECK(CVDisplayLinkSetCurrentCGDisplayFromOpenGLContext(link, context, NULL) ==
                  kCVReturnInvalidArgument);
            CHECK(!CVDisplayLinkSetCurrentCGDisplayFromOpenGLContext(link, context, format));
            CHECK(CVDisplayLinkGetCurrentCGDisplay(link));
            CGLReleaseContext(context);
            CGLReleasePixelFormat(format);
            CHECK(CVDisplayLinkGetActualOutputVideoRefreshPeriod(link) == 0);
            CVTime period = CVDisplayLinkGetNominalOutputVideoRefreshPeriod(link);
            CVTimeStamp current = {0};
            CHECK(period.timeValue > 0 && period.timeScale > 0 && !period.flags);
            CHECK(!CVDisplayLinkGetCurrentTime(link, &current));
            CHECK(current.videoTimeScale == period.timeScale &&
                  current.videoRefreshPeriod == period.timeValue &&
                  (current.flags & kCVTimeStampHostTimeValid) && current.hostTime);
            current.version = 1;
            CHECK(CVDisplayLinkGetCurrentTime(link, &current) == kCVReturnInvalidArgument);
            CHECK(CVDisplayLinkStart(link) == kCVReturnDisplayLinkCallbacksNotSet);
            CHECK(!CVDisplayLinkSetOutputCallback(link, tick, &frames));
            if (!strcmp(argv[1], "presentation")) {
                checkPresentation(link);
                CVDisplayLinkRelease(link);
                return 0;
            }
            for (unsigned round = 1; round <= 2; ++round) {
                unsigned begin = __atomic_load_n(&frames, __ATOMIC_ACQUIRE);
                CHECK(!CVDisplayLinkStart(link));
                CHECK(CVDisplayLinkStart(link) == kCVReturnDisplayLinkAlreadyRunning);
                for (int i = 0; i < 200 && __atomic_load_n(&frames, __ATOMIC_ACQUIRE) < begin + 3;
                     ++i)
                    usleep(10000);
                CHECK(!CVDisplayLinkStop(link));
                CHECK(CVDisplayLinkGetActualOutputVideoRefreshPeriod(link) == 0);
                CHECK(__atomic_load_n(&frames, __ATOMIC_ACQUIRE) >= begin + 3);
                CHECK(CVDisplayLinkStop(link) == kCVReturnDisplayLinkNotRunning);
            }
            CVDisplayLinkRelease(link);
            printf("displays=%u first=%.0fx%.0f callbacks=%u\n", actual, bounds.size.width,
                   bounds.size.height, frames);
        }
    }
    puts("display:geometry gray color and display link ABI");
    return 0;
}
