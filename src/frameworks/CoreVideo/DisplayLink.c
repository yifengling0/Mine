/* SPDX-License-Identifier: MIT */
#include <CoreVideo/CoreVideo.h>
#include <mach/mach_time.h>
#include <mine/display_abi.h>
#include <mine/opengl_abi.h>
#include <pthread.h>
#include <stdbool.h>
#include <stdlib.h>

_Static_assert(sizeof(CVTime) == 16, "Darwin CVTime layout");
_Static_assert(sizeof(CVTimeStamp) == 80, "Darwin CVTimeStamp layout");
const CVTime kCVIndefiniteTime = {.flags = kCVTimeIsIndefinite};
struct MineDisplayLink {
    pthread_mutex_t mutex;
    pthread_cond_t changed;
    pthread_t worker;
    unsigned references, generation, callback_generation;
    bool created, active, in_callback, shutdown, free_on_exit;
    int refresh;
    uint32_t display;
    uint64_t period, deadline, origin, presentation_time, presentation_period;
    CVDisplayLinkOutputCallback callback;
    void *context;
};
struct DisplayChoice { uint32_t id; int rate; };
static void select_output(const struct mine_display_info *screen, void *state) {
    struct DisplayChoice *choice = state;
    if (screen->refresh_millihz > 0 && !choice->rate)
        *choice = (struct DisplayChoice){screen->id, screen->refresh_millihz};
}
CVReturn CVDisplayLinkCreateWithActiveCGDisplays(CVDisplayLinkRef *out) {
    if (!out)
        return kCVReturnInvalidArgument;
    *out = NULL;
    struct DisplayChoice choice = {0};
    if (mine_visit_displays(select_output, &choice) || !choice.rate)
        return kCVReturnInvalidDisplay;
    CVDisplayLinkRef l = calloc(1, sizeof(*l));
    if (!l)
        return kCVReturnAllocationFailed;
    if (pthread_mutex_init(&l->mutex, NULL)) {
        free(l);
        return kCVReturnAllocationFailed;
    }
    if (pthread_cond_init(&l->changed, NULL)) {
        pthread_mutex_destroy(&l->mutex);
        free(l);
        return kCVReturnAllocationFailed;
    }
    l->display = choice.id;
    l->refresh = choice.rate;
    l->period = 1000000000000ULL / choice.rate;
    l->origin = mach_absolute_time();
    l->references = 1;
    *out = l;
    return kCVReturnSuccess;
}
static void destroy(CVDisplayLinkRef l) {
    pthread_cond_destroy(&l->changed);
    pthread_mutex_destroy(&l->mutex);
    free(l);
}
CVDisplayLinkRef CVDisplayLinkRetain(CVDisplayLinkRef l) {
    if (l) {
        pthread_mutex_lock(&l->mutex);
        ++l->references;
        pthread_mutex_unlock(&l->mutex);
    }
    return l;
}
void CVDisplayLinkRelease(CVDisplayLinkRef l) {
    if (!l)
        return;
    pthread_mutex_lock(&l->mutex);
    if (--l->references) {
        pthread_mutex_unlock(&l->mutex);
        return;
    }
    l->shutdown = true;
    bool join = l->created && !pthread_equal(l->worker, pthread_self());
    l->free_on_exit = l->created && !join;
    if (l->free_on_exit)
        pthread_detach(l->worker);
    bool defer = l->free_on_exit;
    pthread_cond_broadcast(&l->changed);
    pthread_mutex_unlock(&l->mutex);
    if (defer)
        return;
    if (join)
        pthread_join(l->worker, NULL);
    destroy(l);
}
static uint64_t measuredPeriod(CVDisplayLinkRef l, uint64_t now) {
    return l->active && l->presentation_period && now >= l->presentation_time &&
           now - l->presentation_time <= 4 * l->period ? l->presentation_period : 0;
}
static CVTimeStamp stamp(CVDisplayLinkRef l, uint64_t host, uint64_t measurement) {
    uint64_t elapsed = host - l->origin;
    CVTimeStamp t = {0};
    t.videoTimeScale = l->refresh;
    t.videoTime =
        (elapsed / 1000000000) * l->refresh + (elapsed % 1000000000) * l->refresh / 1000000000;
    t.hostTime = host;
    t.videoRefreshPeriod = 1000;
    t.flags = kCVTimeStampVideoTimeValid | kCVTimeStampHostTimeValid |
              kCVTimeStampVideoRefreshPeriodValid;
    if (measurement) {
        t.rateScalar = (double)l->period / measurement;
        t.flags |= kCVTimeStampRateScalarValid;
    }
    return t;
}
CVTime CVDisplayLinkGetNominalOutputVideoRefreshPeriod(CVDisplayLinkRef l) {
    if (!l)
        return kCVIndefiniteTime;
    pthread_mutex_lock(&l->mutex);
    int refresh = l->refresh;
    pthread_mutex_unlock(&l->mutex);
    // Wayland supplies millihertz, matching the callback's video time scale.
    return (CVTime){.timeValue = 1000, .timeScale = refresh};
}
double CVDisplayLinkGetActualOutputVideoRefreshPeriod(CVDisplayLinkRef l) {
    if (!l) return 0;
    pthread_mutex_lock(&l->mutex);
    uint64_t period = measuredPeriod(l, mach_absolute_time());
    pthread_mutex_unlock(&l->mutex);
    return (double)period / 1000000000.0;
}
CVReturn CVDisplayLinkGetCurrentTime(CVDisplayLinkRef l, CVTimeStamp *out) {
    if (!l || !out || out->version != 0)
        return kCVReturnInvalidArgument;
    pthread_mutex_lock(&l->mutex);
    uint64_t now = mach_absolute_time();
    *out = stamp(l, now, measuredPeriod(l, now));
    pthread_mutex_unlock(&l->mutex);
    return kCVReturnSuccess;
}
static uint64_t nextPresentation(CVDisplayLinkRef l, uint64_t now,
                                 const struct mine_display_presentation *sample) {
    uint64_t phase = l->deadline, period = l->period;
    l->presentation_period = 0;
    // Hold the fixed-rate phase across sparse commits. An old sample may
    // still predict the next retrace even after its measurement expires.
    // The Wayland cache expires predictions whose fixed rate is unconfirmed.
    if (sample->host_time_ns && sample->host_time_ns <= now &&
        sample->refresh_ns >= l->period / 2 && sample->refresh_ns <= 2 * l->period) {
        phase = sample->host_time_ns;
        period = sample->refresh_ns;
        if (sample->measured_refresh_ns) {
            l->presentation_time = phase;
            l->presentation_period = sample->measured_refresh_ns;
        }
    }
    // A late wake must leave time to produce the frame. Select the first
    // vertical blanking interval with at least half a period of lead time.
    uint64_t earliest = now + period / 2;
    return phase + ((earliest - phase) / period + 1) * period;
}

// Callbacks stay on a guest pthread. Fixed-rate Wayland presentation feedback
// calibrates their phase, with nominal pacing when periodic timing is unknown.
static void *run(void *context) {
    CVDisplayLinkRef l = context;
    pthread_mutex_lock(&l->mutex);
    while (!l->shutdown) {
        if (!l->active) {
            pthread_cond_wait(&l->changed, &l->mutex);
            continue;
        }
        uint64_t now = mach_absolute_time();
        if (now < l->deadline) {
            uint64_t remaining = l->deadline - now;
            struct timespec wait = {remaining / 1000000000ULL, remaining % 1000000000ULL};
            pthread_cond_timedwait_relative_np(&l->changed, &l->mutex, &wait);
            continue;
        }
        struct mine_display_presentation sample = {0};
        if (mine_copy_display_presentation(l->display, &sample)) sample.host_time_ns = 0;
        now = mach_absolute_time();
        l->deadline = nextPresentation(l, now, &sample);
        uint64_t measurement = measuredPeriod(l, now);
        CVTimeStamp current = stamp(l, now, measurement), next = stamp(l, l->deadline, measurement);
        CVOptionFlags flags = 0;
        CVDisplayLinkOutputCallback callback = l->callback;
        void *arg = l->context;
        l->in_callback = true;
        l->callback_generation = l->generation;
        pthread_mutex_unlock(&l->mutex);
        callback(l, &current, &next, 0, &flags, arg);
        pthread_mutex_lock(&l->mutex);
        l->in_callback = false;
        pthread_cond_broadcast(&l->changed);
    }
    bool cleanup = l->free_on_exit;
    pthread_mutex_unlock(&l->mutex);
    if (cleanup)
        destroy(l);
    return NULL;
}
CVReturn CVDisplayLinkSetOutputCallback(CVDisplayLinkRef l, CVDisplayLinkOutputCallback callback,
                                        void *context) {
    if (!l || !callback)
        return kCVReturnInvalidArgument;
    pthread_mutex_lock(&l->mutex);
    while (l->in_callback && !pthread_equal(l->worker, pthread_self()))
        pthread_cond_wait(&l->changed, &l->mutex);
    l->callback = callback;
    l->context = context;
    pthread_mutex_unlock(&l->mutex);
    return kCVReturnSuccess;
}
CVReturn CVDisplayLinkSetCurrentCGDisplay(CVDisplayLinkRef l, uint32_t displayID) {
    if (!l)
        return kCVReturnInvalidArgument;
    struct mine_display_mode_info mode = {.struct_size = sizeof(mode)};
    if (displayID && mine_get_display_mode(displayID, &mode))
        return kCVReturnInvalidDisplay;
    int rate = displayID ? mode.refresh_millihz : 0;
    if (!displayID) {
        struct DisplayChoice choice = {0};
        if (mine_visit_displays(select_output, &choice) || !choice.rate)
            return kCVReturnInvalidDisplay;
        displayID = choice.id;
        rate = choice.rate;
    } else if (rate <= 0)
        return kCVReturnInvalidDisplay;
    pthread_mutex_lock(&l->mutex);
    l->display = displayID;
    l->refresh = rate;
    l->period = 1000000000000ULL / (uint64_t)rate;
    l->presentation_period = 0;
    if (l->active) {
        l->deadline = mach_absolute_time() + l->period;
        pthread_cond_broadcast(&l->changed);
    }
    pthread_mutex_unlock(&l->mutex);
    return kCVReturnSuccess;
}
CVReturn CVDisplayLinkSetCurrentCGDisplayFromOpenGLContext(CVDisplayLinkRef link,
                                                         CGLContextObj context,
                                                         CGLPixelFormatObj format) {
    if (!link || !context || !format)
        return kCVReturnInvalidArgument;
    uint32_t display = 0;
    if (mine_cgl_display(context, format, &display) != kCGLNoError)
        return kCVReturnInvalidArgument;
    // The drawable may be offscreen, or its output may have disconnected.
    CVReturn result = CVDisplayLinkSetCurrentCGDisplay(link, display);
    if (display && result == kCVReturnInvalidDisplay)
        return CVDisplayLinkSetCurrentCGDisplay(link, 0);
    return result;
}
uint32_t CVDisplayLinkGetCurrentCGDisplay(CVDisplayLinkRef l) {
    if (!l) return 0;
    pthread_mutex_lock(&l->mutex);
    uint32_t display = l->display;
    pthread_mutex_unlock(&l->mutex);
    return display;
}
CVReturn CVDisplayLinkStart(CVDisplayLinkRef l) {
    if (!l)
        return kCVReturnInvalidArgument;
    pthread_mutex_lock(&l->mutex);
    CVReturn result = kCVReturnSuccess;
    if (l->active)
        result = kCVReturnDisplayLinkAlreadyRunning;
    else if (!l->callback)
        result = kCVReturnDisplayLinkCallbacksNotSet;
    else if (!l->created && pthread_create(&l->worker, NULL, run, l))
        result = kCVReturnAllocationFailed;
    else {
        const bool first = !l->created;
        l->created = true;
        l->active = true;
        ++l->generation;
        l->presentation_period = 0;
        // The first callback can already produce content for the next retrace.
        l->deadline = mach_absolute_time() + (first ? 0 : l->period);
        pthread_cond_broadcast(&l->changed);
    }
    pthread_mutex_unlock(&l->mutex);
    return result;
}
CVReturn CVDisplayLinkStop(CVDisplayLinkRef l) {
    if (!l)
        return kCVReturnInvalidArgument;
    pthread_mutex_lock(&l->mutex);
    if (!l->active) {
        pthread_mutex_unlock(&l->mutex);
        return kCVReturnDisplayLinkNotRunning;
    }
    unsigned previous = l->generation;
    l->active = false;
    pthread_cond_broadcast(&l->changed);
    while (l->in_callback && l->callback_generation == previous &&
           !pthread_equal(l->worker, pthread_self()))
        pthread_cond_wait(&l->changed, &l->mutex);
    pthread_mutex_unlock(&l->mutex);
    return kCVReturnSuccess;
}

CVReturn CVDisplayLinkCreateWithCGDisplay(uint32_t displayID, CVDisplayLinkRef *out) {
    if (!out)
        return kCVReturnInvalidArgument;
    *out = NULL;
    CVDisplayLinkRef l = NULL;
    CVReturn result = CVDisplayLinkCreateWithActiveCGDisplays(&l);
    if (result != kCVReturnSuccess)
        return result;
    result = CVDisplayLinkSetCurrentCGDisplay(l, displayID);
    if (result != kCVReturnSuccess) {
        CVDisplayLinkRelease(l);
        return result;
    }
    *out = l;
    return kCVReturnSuccess;
}
Boolean CVDisplayLinkIsRunning(CVDisplayLinkRef l) {
    if (!l)
        return false;
    pthread_mutex_lock(&l->mutex);
    bool running = l->active;
    pthread_mutex_unlock(&l->mutex);
    return running;
}
