// SPDX-License-Identifier: MIT
#include "../../sdk/include/mine/window_abi.h"
#include "../../sdk/include/mine/display_abi.h"
#include "mine-xdg-shell-client.h"
#ifdef MINE_HAVE_PRESENTATION_TIME
#include "mine-presentation-time-client.h"
#endif
#ifdef MINE_HAVE_XDG_ACTIVATION
#include "mine-xdg-activation-client.h"
#endif
#if defined(MINE_HAVE_POINTER_CONSTRAINTS_UNSTABLE_V1) && defined(MINE_HAVE_RELATIVE_POINTER_UNSTABLE_V1)
#define MINE_HAVE_RELATIVE_CURSOR 1
#include "mine-pointer-constraints-unstable-v1-client.h"
#include "mine-relative-pointer-unstable-v1-client.h"
#endif
#ifdef MINE_HAVE_POINTER_WARP_V1
#include "mine-pointer-warp-v1-client.h"
#endif
#include "window_gl.hpp"
#include "screen_window.hpp"
#ifdef __OHOS__
#include "display_uuid.hpp"
#include "iokit.hpp"
#include "native_drawable.h"
extern "C" void mine_gfx_peer_wake_request(mine_gfx_peer_wake *) __attribute__((weak));
#else
#include <mine_gfx.h>
#endif
#include "keyboard_layout.hpp"
#include "input_queue_time.hpp"
#include <algorithm>
#include <array>
#include <bitset>
#include <cerrno>
#include <chrono>
#include <climits>
#include <cmath>
#include <cstring>
#include <cstdio>
#ifdef __OHOS__
namespace {
std::string mineWindowApplicationId;
}
void mine::ohos::SetWindowApplicationId(std::string appId) { mineWindowApplicationId = std::move(appId); }
#endif
#include <cstdlib>
#include <ctime>
#include <cstddef>
#include <deque>
#include <dirent.h>
#include <fcntl.h>
#include <linux/input.h>
#ifdef MINE_HAVE_PRESENTATION_TIME
#include <linux/sync_file.h>
#endif
#include <list>
#include <memory>
#include <mutex>
#include <poll.h>
#include <string>
#include <sys/ioctl.h>
#include <sys/mman.h>
#include <sys/syscall.h>
#include <unistd.h>
#ifndef __OHOS__
#include "../launcher/native_arena.h"
#endif
#include <unordered_map>
#include <unordered_set>
#include <utility>
#include <vector>
#include <wayland-client.h>
#include <wayland-cursor.h>
#include <wayland-egl.h>
#include <xkbcommon/xkbcommon.h>

namespace mine {
uint64_t active_workspace_token();
struct WaylandUISwapTrace {
    uint64_t id = 0, requested = 0, swapBegin = 0, swapEnd = 0, presented = 0, received = 0;
    uint64_t inputSequence = 0, presentationSequence = 0;
    int64_t window = 0;
    uint32_t output = 0, flags = 0, refresh = 0;
    int fence = -1;
    const char *result = nullptr;
    ~WaylandUISwapTrace() { if (fence >= 0) close(fence); }
};
namespace {
uint64_t host_nanoseconds(clockid_t clock) {
    timespec ts{};
    // On inclusive SUD the host vDSO and libc can run without interception.
#ifndef __OHOS__
    if (mine_arena_inclusive() ||
        mine_native_bridge_syscall(SYS_clock_gettime, clock, reinterpret_cast<long>(&ts), 0, 0, 0, 0))
#endif
        clock_gettime(clock, &ts);
    return uint64_t(ts.tv_sec) * 1000000000 + uint64_t(ts.tv_nsec);
}
double host_time(clockid_t clock) {
    return double(host_nanoseconds(clock)) * 1e-9;
}
struct QueuedInput : mine_window_event {
    QueuedInput(const mine_window_event &event, input_time::Source source = {}, bool paired = false)
        : mine_window_event(event), wire(source), hasReceipt(paired) {}
    input_time::Source wire;
    bool hasReceipt;
    bool prepared = false;
};
static input_time::Receipt clockSample() {
    const double before = host_time(CLOCK_MONOTONIC);
    const double boot = host_time(CLOCK_BOOTTIME);
    const double raw = host_time(CLOCK_MONOTONIC_RAW);
    return {before, boot, raw, host_time(CLOCK_MONOTONIC)};
}
#ifdef MINE_HAVE_PRESENTATION_TIME
struct InputFrameTrace {
    uint64_t sequence = 0, input = 0, dispatch = 0;
    uint32_t type = 0;
};
#endif
struct Buffer;
struct Window {
    int64_t number;
    uint64_t creationSpace=0;
    bool spaceAssigned=false;
    int width, height, requestedWidth = 0, requestedHeight = 0;
    int lastConfigureWidth=0,lastConfigureHeight=0;
    uint32_t configureSerial=0;
    bool activated=false,pendingActivated=false;
    bool hasNonActivationState=false,pendingHasNonActivationState=false;
    int pixelWidth=0,pixelHeight=0,bufferScale=1,appliedScale=1;
    // Size of the buffer the compositor currently holds for this surface.
    // A resize updates the target size before the next swap/attach, so sheet
    // placement must compare against this instead.
    int presentedWidth=0,presentedHeight=0;
    int preferredScale=0;
    bool queuedBackingChange=false;
    wl_surface *surface = nullptr;
    xdg_surface *shell = nullptr;
    xdg_toplevel *top = nullptr;
    xdg_popup *popup = nullptr;
    wl_subsurface *sheetRole=nullptr;
    int64_t sheetParent=0,activeSheet=0,activeChild=0;
    bool ordinaryChild=false,childAbove=true;
    int64_t childSibling=0;
    std::string title;
    int sheetX=0,sheetY=0,popupOffsetX=0,popupOffsetY=0;
    uint64_t sheetParentSerial=0;
    int64_t popupParent = 0;
    int popupX = 0, popupY = 0;
    bool popupConfigurePending = false, popupDone = false;
    uint32_t popupGrabSerial = 0;
    bool configured = false, dirty = false;
    bool fullscreen=false,pendingFullscreen=false,maximized=false,pendingMaximized=false;
    bool resizing=false,pendingResizing=false;
    bool opaque=true;
    bool closing=false;
    bool gpuUI=false,contentEmpty=false;
    unsigned inFlight = 0;
    std::vector<uint32_t> outputs;
    std::vector<uint32_t> pixels;
    Buffer *lastShm = nullptr;
    std::weak_ptr<WindowCaptureSource> capture;
    std::vector<std::weak_ptr<WaylandGLWindow>> glChildren;
    uint64_t childStateSerial=0;
    std::weak_ptr<WaylandUIWindow> uiDrawable;
    std::vector<std::weak_ptr<mine_gfx_peer_wake>> peerProducers;
#ifdef MINE_HAVE_PRESENTATION_TIME
    uint64_t lastInputTrace = 0;
    InputFrameTrace pendingInputTrace;
#endif
};
struct Buffer {
    wl_buffer *buffer;
    int64_t window;
    void *mapping = nullptr;
    int width = 0, height = 0;
    size_t bytes = 0;
    bool busy = false;
    bool retired = false;
    uint32_t format = WL_SHM_FORMAT_ARGB8888;
    void destroyMapping() {
        if (mapping) {
            munmap(mapping, bytes);
            mapping = nullptr;
        }
    }
};
struct CursorBuffer {
    wl_buffer *buffer;
    int width, height, scale, hotX, hotY;
    bool released = true, retired = false;
};
struct Output {
    uint32_t id;
    int scale = 0;
    int32_t modeWidth = 0, modeHeight = 0, refresh = 0;
};
#ifdef MINE_HAVE_PRESENTATION_TIME
struct PresentationFeedback {
    wl_surface *surface = nullptr;
    struct wp_presentation_feedback *request = nullptr;
    uint32_t output = 0;
    InputFrameTrace input;
    uint64_t submitted = 0;
    int64_t window = 0;
    const char *route = nullptr;
    std::shared_ptr<WaylandUISwapTrace> uiSwap;
    bool videoTrace = false;
};
struct SurfacePresentation {
    // A presentation reply can still be queued as the next buffer is submitted.
    std::array<PresentationFeedback, 2> timing;
    PresentationFeedback input;
    // Explicit tracing may follow several commits while a frame is in flight.
    std::list<PresentationFeedback> traced;

    bool empty() const {
        return !input.request && traced.empty() &&
               std::ranges::none_of(timing, [](const auto &entry) { return entry.request; });
    }
};
#endif
#ifdef MINE_HAVE_XDG_ACTIVATION
struct ActivationRequest { xdg_activation_token_v1 *token;int64_t target; };
#endif
struct Connection {
    wl_display *display = nullptr;
    wl_registry *registry = nullptr;
    wl_compositor *compositor = nullptr;
    wl_subcompositor *subcompositor = nullptr;
#ifdef MINE_HAVE_PRESENTATION_TIME
    wp_presentation *presentation = nullptr;
    uint32_t presentationName = 0;
    clockid_t presentationClock = -1;
    std::unordered_map<wl_surface *, SurfacePresentation> presentationRequests;
    uint64_t inputTraceSequence = 0;
    uint64_t uiSwapSequence = 0;
#endif
#ifdef MINE_HAVE_XDG_ACTIVATION
    xdg_activation_v1 *activation=nullptr;
    uint32_t activationName=0;
    std::list<ActivationRequest> activationRequests;
#endif
    std::string providedActivationToken;
    uint32_t activationSerial=0;
    int64_t activationSource=0;
    double activationTime=0;
    xdg_wm_base *wm = nullptr;
    wl_shm *shm = nullptr;
    wl_seat *seat = nullptr;
    uint32_t seatName = 0;
    bool keyboardSeatPending = false;
    wl_pointer *pointer = nullptr;
#ifdef MINE_HAVE_RELATIVE_CURSOR
    zwp_pointer_constraints_v1 *pointerConstraints = nullptr;
    zwp_relative_pointer_manager_v1 *relativePointerManager = nullptr;
    zwp_locked_pointer_v1 *pointerLock = nullptr;
    zwp_relative_pointer_v1 *relativePointer = nullptr;
    Window *lockWindow = nullptr;
    bool pointerLocked = false;
    uint32_t constraintsName = 0, relativePointerName = 0;
#endif
#ifdef MINE_HAVE_POINTER_WARP_V1
    wp_pointer_warp_v1 *pointerWarp = nullptr;
    uint32_t pointerWarpName = 0;
    Window *warpWindow = nullptr;
    wl_fixed_t warpX = 0, warpY = 0;
#endif
    wl_cursor_theme *cursorTheme = nullptr;
    wl_surface *cursorSurface = nullptr;
    CursorBuffer *customCursor = nullptr;
    std::string cursorName = "default";
    bool cursorHidden = false;
    uint32_t enterSerial = 0;
    uint32_t leftPressSerial = 0;
    wl_keyboard *keyboard = nullptr;
    std::bitset<128> pressedKeys;
    bool keyboardKeymapPending = false;
    xkb_context *context = nullptr;
    xkb_keymap *keymap = nullptr;
    xkb_state *keys = nullptr, *plain = nullptr;
    xkb_compose_table *composeTable = nullptr;
    xkb_compose_state *compose = nullptr;
    uint64_t keyboardGeneration=0;
    std::unordered_map<uint32_t,std::vector<uint8_t>> keyboardSnapshots;
    Window *pointerWindow = nullptr, *keyWindow = nullptr, *logicalKeyWindow = nullptr;
    double x = 0, y = 0;
    double mouseDeltaX = 0, mouseDeltaY = 0;
    bool invertedAxis[2] = {};
    bool preciseScroll = false;
    /* Finger-axis gesture staging for NSEvent phase/momentumPhase: a finger
     * source runs Began/Moved and axis_stop closes it with Ended; continuous
     * deltas after that stop are momentum, ended by the next stop. */
    uint32_t scrollSource = 0, scrollStopAxes = 0;
    bool scrollGestureBegan = false, scrollMomentum = false, scrollMomentumPending = false;
    uint64_t pointerClock = 1, keyboardClock = 2, relativeClock = 3;
    input_time::QueueTime clock;
    input_time::Receipt firstReceipt{};
    bool expectSingle = true;
    std::vector<QueuedInput> scrollFrame;
    uint32_t modifiers = 0;
    std::unordered_map<int64_t, std::unique_ptr<Window>> windows;
    std::vector<int64_t> popupStack;
    std::unordered_set<int64_t> dismissedPopups;
    std::unordered_map<wl_output *,Output> outputs;
    std::list<Buffer> buffers;
    std::deque<QueuedInput> events;
};
/* AppKit dispatches its default queue on the guest main thread. EGL may use
 * the same display with a private queue; connection maps are serialized and no
 * native thread enters Objective-C through a borrowed guest context. */
Connection display;
std::atomic<bool> applicationLaunch{false}, displayConnected{false};
std::recursive_mutex connectionMutex;
#ifdef MINE_HAVE_PRESENTATION_TIME
static Window *windowFor(int64_t number);
constexpr uint64_t inputTraceLifetime = 2000000000;

bool tracesInputPresentation() {
    static const bool enabled = std::getenv("MINE_TRACE_INPUT_PRESENT") != nullptr;
    return enabled;
}
bool tracesUISwaps() {
    static const bool enabled = std::getenv("MINE_TRACE_UI_PRESENTATION") != nullptr;
    return enabled;
}
bool tracesVideoPresentation() {
    static const bool enabled = std::getenv("MINE_TRACE_VIDEO_PRESENTATION") != nullptr;
    return enabled;
}

uint64_t toRawClock(uint64_t wire, clockid_t clock, uint64_t maxAge) {
    if (clock == CLOCK_MONOTONIC_RAW) return wire;
    if (clock < 0) return 0;
    const auto before = host_nanoseconds(CLOCK_MONOTONIC_RAW);
    const auto source = host_nanoseconds(clock);
    const auto after = host_nanoseconds(CLOCK_MONOTONIC_RAW);
    if (!before || after < before || after - before > 100000 ||
        wire > source || source - wire > maxAge || source - wire > before)
        return 0;
    return before + (after - before) / 2 - (source - wire);
}

uint64_t renderReadyTime(int fd, const char *&state) {
    if (fd < 0) { state = "unavailable"; return 0; }
    std::array<sync_fence_info, 8> fences{};
    sync_file_info info{};
    info.num_fences = fences.size();
    info.sync_fence_info = reinterpret_cast<uintptr_t>(fences.data());
    if (ioctl(fd, SYNC_IOC_FILE_INFO, &info) || !info.num_fences || info.num_fences > fences.size()) {
        state = "query-error";
        return 0;
    }
    if (info.status <= 0) { state = info.status ? "fence-error" : "pending"; return 0; }
    uint64_t last = 0;
    for (unsigned i = 0; i < info.num_fences; ++i) {
        if (fences[i].status <= 0 || !fences[i].timestamp_ns) {
            state = "missing-timestamp";
            return 0;
        }
        last = std::max(last, uint64_t(fences[i].timestamp_ns));
    }
    // Linux DMA-fence signal timestamps are in the CLOCK_MONOTONIC domain.
    const auto raw = toRawClock(last, CLOCK_MONOTONIC, inputTraceLifetime);
    state = raw ? "signaled" : "invalid-clock";
    return raw;
}

void logUISwap(const WaylandUISwapTrace &swap) {
    if (!swap.swapEnd || !swap.result) return;
    const char *fenceState = nullptr;
    const auto ready = renderReadyTime(swap.fence, fenceState);
    std::fprintf(stderr, "mine: ui-present window=%lld commit=%llu input_seq=%llu output=%u "
                         "result=%s fence=%s request_ns=%llu swap_begin_ns=%llu swap_end_ns=%llu "
                         "ready_ns=%llu present_ns=%llu received_ns=%llu refresh_ns=%u retrace=%llu flags=0x%x\n",
                 (long long)swap.window, (unsigned long long)swap.id, (unsigned long long)swap.inputSequence,
                 swap.output, swap.result, fenceState, (unsigned long long)swap.requested,
                 (unsigned long long)swap.swapBegin, (unsigned long long)swap.swapEnd,
                 (unsigned long long)ready, (unsigned long long)swap.presented,
                 (unsigned long long)swap.received, swap.refresh,
                 (unsigned long long)swap.presentationSequence, swap.flags);
}

struct OutputPresentation {
    mine_display_presentation timing{};
    uint64_t sequence = 0;
    uint64_t modeChanged = 0;
    bool fixed = false;
};
constexpr uint64_t presentationPredictionLifetime = 1000000000;
std::mutex presentationMutex;
std::unordered_map<uint32_t, OutputPresentation> presentationSamples;
std::atomic<uint64_t> presentationDemand{0};

void presentationClock(void *, wp_presentation *, uint32_t clock) {
    if (clock == CLOCK_MONOTONIC || clock == CLOCK_MONOTONIC_RAW)
        display.presentationClock = clockid_t(clock);
}
const wp_presentation_listener presentationListener = {presentationClock};

void presentationOutput(void *context, struct wp_presentation_feedback *, wl_output *output) {
    auto it = display.outputs.find(output);
    if (it != display.outputs.end())
        static_cast<PresentationFeedback *>(context)->output = it->second.id;
}
void retirePresentation(void *context, struct wp_presentation_feedback *request) {
    auto *feedback = static_cast<PresentationFeedback *>(context);
    auto surface = feedback->surface;
    wp_presentation_feedback_destroy(request);
    *feedback = {};
    if (auto entry = display.presentationRequests.find(surface); entry != display.presentationRequests.end()) {
        entry->second.traced.remove_if([&](auto &candidate) { return &candidate == feedback; });
        if (entry->second.empty()) display.presentationRequests.erase(entry);
    }
}
void restoreInputTrace(const PresentationFeedback &feedback) {
    if (feedback.input.sequence) {
        auto *window = windowFor(feedback.window);
        if (window && !window->closing && window->lastInputTrace == feedback.input.sequence &&
            !window->pendingInputTrace.sequence)
            window->pendingInputTrace = feedback.input;
    }
}
void presentationDiscarded(void *context, struct wp_presentation_feedback *request) {
    const auto &feedback = *static_cast<PresentationFeedback *>(context);
    restoreInputTrace(feedback);
    if (auto &swap = feedback.uiSwap; swap && !swap->result) {
        swap->result = "discarded";
        swap->received = host_nanoseconds(CLOCK_MONOTONIC_RAW);
        logUISwap(*swap);
    }
    retirePresentation(context, request);
}
uint32_t measuredRefresh(const OutputPresentation &previous, uint64_t now, uint64_t sequence,
                         uint32_t refresh) {
    if (!refresh || refresh != previous.timing.refresh_ns ||
        !previous.timing.host_time_ns || now - previous.timing.host_time_ns > 1000000000)
        return 0;
    uint64_t elapsed = now - previous.timing.host_time_ns;
    // Some compositors leave the retrace count zero. Only measure from their
    // timestamps if the observed interval agrees with the advertised cadence.
    uint64_t ticks = 0;
    if (sequence > previous.sequence && previous.sequence)
        ticks = sequence - previous.sequence;
    else if (!sequence && !previous.sequence)
        ticks = (elapsed + refresh / 2) / refresh;
    if (!ticks) return 0;
    uint64_t measured = elapsed / ticks;
    uint64_t error = measured > refresh ? measured - refresh : refresh - measured;
    return error <= refresh / 32 ? uint32_t(measured) : 0;
}
void presentationComplete(void *context, struct wp_presentation_feedback *request,
                          uint32_t secondsHigh, uint32_t secondsLow, uint32_t ns,
                          uint32_t refresh, uint32_t sequenceHigh, uint32_t sequenceLow, uint32_t flags) {
    const auto feedback = *static_cast<PresentationFeedback *>(context);
    auto output = feedback.output;
    retirePresentation(context, request);
    // Some compositors omit sync_output. The association is still
    // unambiguous on a single-output connection.
    if (!output && display.outputs.size() == 1) output = display.outputs.begin()->second.id;
    constexpr uint64_t second = 1000000000;
    const uint64_t seconds = (uint64_t(secondsHigh) << 32) | secondsLow;
    const bool syncSample = output && (flags & WP_PRESENTATION_FEEDBACK_KIND_VSYNC);
    if (!syncSample && !feedback.input.sequence && !feedback.uiSwap && !feedback.videoTrace) return;
    const bool validTime = seconds < UINT64_MAX / second && ns < second;
    const uint64_t wire = validTime ? seconds * second + ns : 0;
    const uint64_t raw = wire ? toRawClock(wire, display.presentationClock, second) : 0;
    if (auto &swap = feedback.uiSwap; swap && !swap->result) {
        swap->result = raw ? "presented" : "invalid-clock";
        swap->presented = raw;
        swap->received = host_nanoseconds(CLOCK_MONOTONIC_RAW);
        swap->refresh = refresh;
        swap->flags = flags;
        swap->output = output;
        swap->presentationSequence = (uint64_t(sequenceHigh) << 32) | sequenceLow;
        logUISwap(*swap);
    }
    if (!raw) return;
    if (feedback.videoTrace) {
        std::fprintf(stderr, "mine: video-present window=%lld route=%s output=%u "
                             "submit_ns=%llu present_ns=%llu refresh_ns=%u flags=0x%x\n",
                     (long long)feedback.window, feedback.route, output,
                     (unsigned long long)feedback.submitted, (unsigned long long)raw, refresh, flags);
    }
    if (feedback.input.sequence && raw >= feedback.submitted &&
        raw - feedback.input.dispatch <= inputTraceLifetime) {
        std::fprintf(stderr,
            "mine: input-present window=%lld type=%u seq=%llu route=%s input_ns=%llu dispatch_ns=%llu submit_ns=%llu present_ns=%llu\n",
            (long long)feedback.window, feedback.input.type, (unsigned long long)feedback.input.sequence,
            feedback.route, (unsigned long long)feedback.input.input, (unsigned long long)feedback.input.dispatch,
            (unsigned long long)feedback.submitted, (unsigned long long)raw);
    }
    if (!syncSample || !display.presentation) return;
    // Version 3's variable_rate flag gives a minimum interval, which cannot
    // be used to extrapolate a periodic display phase. Keep the time sample.
    constexpr uint32_t fixedPresentationRate = 0x10, variablePresentationRate = 0x20;
    if (flags & variablePresentationRate) refresh = 0;
    const bool fixed = refresh && (wp_presentation_get_version(display.presentation) == 1 ||
                                   (flags & fixedPresentationRate));
    std::lock_guard lock(presentationMutex);
    auto &sample = presentationSamples[output];
    if (raw > sample.timing.host_time_ns && raw > sample.modeChanged) {
        uint64_t sequence = (uint64_t(sequenceHigh) << 32) | sequenceLow;
        uint32_t measured = measuredRefresh(sample, raw, sequence, refresh);
        sample.timing = {raw, refresh, measured};
        sample.sequence = sequence;
        sample.fixed = fixed;
    }
}
const wp_presentation_feedback_listener presentationFeedbackListener = {
    presentationOutput, presentationComplete, presentationDiscarded
};

void requestPresentation(wl_surface *surface, Window *window, const char *route,
                         const std::shared_ptr<WaylandUISwapTrace> &uiSwap = {}, bool videoTrace = false) {
    if (!display.presentation || display.presentationClock < 0) return;
    auto demand = presentationDemand.load(std::memory_order_relaxed);
    if (!uiSwap && !videoTrace && !demand &&
        (!window || !window->pendingInputTrace.sequence)) return;
    const uint64_t submitted = host_nanoseconds(CLOCK_MONOTONIC_RAW);
    auto entry = display.presentationRequests.find(surface);
    const bool traceAvailable = entry == display.presentationRequests.end() || !entry->second.input.request;
    InputFrameTrace pending{};
    if (window && window->pendingInputTrace.sequence && traceAvailable) {
        const auto &trace = window->pendingInputTrace;
        if (submitted >= trace.dispatch && submitted - trace.dispatch <= inputTraceLifetime)
            pending = trace;
        else
            window->pendingInputTrace = {};
    }
    if (!uiSwap && !videoTrace && !pending.sequence && (!demand || submitted > demand)) {
        if (demand)
            presentationDemand.compare_exchange_strong(demand, 0, std::memory_order_relaxed);
        return;
    }
    if (entry == display.presentationRequests.end())
        entry = display.presentationRequests.try_emplace(surface).first;
    auto &slots = entry->second;
    auto *feedback = &slots.input;
    if (!pending.sequence && (uiSwap || videoTrace)) {
        if (slots.traced.size() >= 16) return;
        slots.traced.emplace_back();
        feedback = &slots.traced.back();
    } else if (!pending.sequence) {
        auto slot = std::ranges::find_if(slots.timing, [](const auto &item) { return !item.request; });
        if (slot == slots.timing.end()) return;
        feedback = &*slot;
    }

    auto *request = wp_presentation_feedback(display.presentation, surface);
    if (!request || wp_presentation_feedback_add_listener(request, &presentationFeedbackListener, feedback)) {
        if (request) wp_presentation_feedback_destroy(request);
        if (!pending.sequence && (uiSwap || videoTrace)) slots.traced.pop_back();
        if (slots.empty()) display.presentationRequests.erase(entry);
        return;
    }
    *feedback = {surface, request, 0, pending, submitted, window ? window->number : 0, route, uiSwap, videoTrace};
    if (uiSwap) {
        uiSwap->id = ++display.uiSwapSequence;
        uiSwap->requested = submitted;
        uiSwap->window = window->number;
        uiSwap->inputSequence = pending.sequence;
    }
    if (pending.sequence)
        window->pendingInputTrace = {};
}
#endif

void destroySurface(wl_surface *surface) {
#ifdef MINE_HAVE_PRESENTATION_TIME
    if (auto it = display.presentationRequests.find(surface); it != display.presentationRequests.end()) {
        for (const auto &feedback : it->second.timing)
            if (feedback.request) wp_presentation_feedback_destroy(feedback.request);
        if (const auto &feedback = it->second.input; feedback.request) {
            restoreInputTrace(feedback);
            wp_presentation_feedback_destroy(feedback.request);
        }
        for (const auto &feedback : it->second.traced)
            wp_presentation_feedback_destroy(feedback.request);
        display.presentationRequests.erase(it);
    }
#endif
    wl_surface_destroy(surface);
}
static bool validSize(int w, int h) {
    return w > 0 && h > 0 && uint64_t(w) * uint64_t(h) <= INT_MAX / sizeof(uint32_t);
}
static Window *windowFor(int64_t number) {
    auto it = display.windows.find(number);
    return it == display.windows.end() ? nullptr : it->second.get();
}
static void traceInput(int64_t number, uint32_t type, uint64_t inputTime) {
#ifdef MINE_HAVE_PRESENTATION_TIME
    if (!tracesInputPresentation()) return;
    std::lock_guard guard(connectionMutex);
    auto *window = windowFor(number);
    if (!window || window->closing || !display.presentation || display.presentationClock < 0) return;
    auto now = host_nanoseconds(CLOCK_MONOTONIC_RAW);
    if (!inputTime || inputTime > now) return;
    window->lastInputTrace = ++display.inputTraceSequence;
    window->pendingInputTrace = {window->lastInputTrace, inputTime, now, type};
#else
    (void)number;
    (void)type;
    (void)inputTime;
#endif
}
static Window *surfaceOwner(wl_surface *s) {
    return s ? static_cast<Window *>(wl_surface_get_user_data(s)) : nullptr;
}
// Subsurfaces do not invent compositor focus. Resolve only the sheet chain
// belonging to the actually focused document; menu popups keep their own route.
static Window *documentWindow(Window *w,int *x=nullptr,int *y=nullptr) {
    while(w && w->sheetRole){if(x)*x+=w->sheetX;if(y)*y+=w->sheetY;w=windowFor(w->sheetParent);}
    return w;
}
static Window *keyboardTarget() {
    Window *w=display.keyWindow;
    if(w && w->sheetRole)w=documentWindow(w);
    while(w && !w->closing) {
        Window *next=windowFor(w->activeSheet);
        if(!next || next->closing || next->ordinaryChild || next->sheetParent!=w->number)
            next=windowFor(w->activeChild);
        if(!next || next->closing || next->contentEmpty || next->sheetParent!=w->number)break;
        w=next;
    }
    return w && !w->closing&&!w->contentEmpty?w:nullptr;
}
// Select only within the family that the compositor actually focuses. This
// does not synthesize compositor focus or make ordinary children modal sheets.
static void selectOrdinaryChild(Window *window) {
    if(!window || window->popup)return;
    window->activeChild=0;
    while(window && window->sheetRole) {
        Window *parent=windowFor(window->sheetParent);
        if(!parent)break;
        if(window->ordinaryChild)parent->activeChild=window->number;
        window=parent;
    }
}
static mine_window_event input(Window *w, uint32_t kind, double now = host_time(CLOCK_MONOTONIC_RAW)) {
    mine_window_event ev{};
    ev.window = w ? w->number : 0;
    ev.kind = kind;
    ev.modifiers = display.modifiers;
    ev.x = display.x;
    ev.y = display.y;
    // NSEvent timestamps share the awake-time clock with mach_absolute_time.
    ev.time = now;
    return ev;
}
static QueuedInput physical(Window *window, uint32_t kind, input_time::Source source) {
    if (display.expectSingle && display.events.empty() && display.scrollFrame.empty()) {
        display.firstReceipt = clockSample();
        return {input(window, kind, display.firstReceipt.raw), source, true};
    }
    return {input(window, kind), source};
}
static void push(Window *w, uint32_t kind) {
    if (w)
        display.events.push_back(input(w, kind));
}
static void backingChanged(Window &window) {
    if (window.closing || window.queuedBackingChange) return;
    window.queuedBackingChange=true;
    mine_window_event event{};
    event.window=window.number;
    event.kind=MINE_WIN_BACKING_CHANGED;
    display.events.push_back(event);
}
static void outputChanged(uint32_t id) {
    for (auto &[number, window] : display.windows)
        if (std::find(window->outputs.begin(), window->outputs.end(), id) != window->outputs.end())
            backingChanged(*window);
}
static const wl_output_listener outputListener = {
    .geometry=[](void *,wl_output *,int32_t,int32_t,int32_t,int32_t,int32_t,const char *,const char *,int32_t){},
    .mode=[](void *,wl_output *native,uint32_t flags,int32_t width,int32_t height,int32_t refresh){
        auto it = display.outputs.find(native);
        if (!(flags & WL_OUTPUT_MODE_CURRENT) || it == display.outputs.end()) return;
        auto &output = it->second;
#ifdef MINE_HAVE_PRESENTATION_TIME
        if (output.modeWidth && (output.modeWidth != width || output.modeHeight != height ||
                                 output.refresh != refresh)) {
            std::lock_guard lock(presentationMutex);
            auto &sample = presentationSamples[output.id];
            sample = {};
            sample.modeChanged = host_nanoseconds(CLOCK_MONOTONIC_RAW);
        }
#endif
        output.modeWidth = width;
        output.modeHeight = height;
        output.refresh = refresh;
    },
    .done=[](void *,wl_output *){},
    .scale=[](void *,wl_output *native,int32_t scale){
        auto it=display.outputs.find(native);
        if (it!=display.outputs.end() && it->second.scale!=scale) {
            it->second.scale=scale;
            outputChanged(it->second.id);
        }
    },
    .name=nullptr,.description=nullptr
};
static void transferKeyboardFocus() {
    Window *next=keyboardTarget(),*old=display.logicalKeyWindow;
    if(old==next)return;
    if(old&&!old->closing)display.events.push_back(input(old,MINE_WIN_FOCUS));
    display.logicalKeyWindow=next;
    auto *document=documentWindow(next);
    if (document && document!=documentWindow(old)) {
        for (const auto &[number,owner]:display.windows) {
            if (owner->closing || owner->contentEmpty || owner->peerProducers.empty() || documentWindow(owner.get())!=document) continue;
            for (auto &producer:owner->peerProducers)
                if (auto signal=producer.lock(); signal && mine_gfx_peer_wake_request)
                    mine_gfx_peer_wake_request(signal.get());
        }
    }
    if(next){auto event=input(next,MINE_WIN_FOCUS);event.pressed=1;display.events.push_back(event);}
}
static int flush() {
    int rc = wl_display_flush(display.display);
    return rc < 0 && errno != EAGAIN ? -1 : 0;
}
// Called under connectionMutex only after the parent buffer commit succeeds.
// Do not take a child mutex here: child updates acquire it before this lock.
static bool release_pending_children(Window &owner,uint64_t serial) {
    bool changed=false;
    for(auto &entry:owner.glChildren)if(auto child=entry.lock()) {
        if(child->alive && child->role && child->pendingParentSerial && child->pendingParentSerial<=serial) {
            wl_subsurface_set_desync(child->role);if(child->videoRole)wl_subsurface_set_desync(child->videoRole);child->pendingParentSerial=0;changed=true;
            if(std::getenv("MINE_TRACE_GL_PARENT"))std::fprintf(stderr,"mine: GL parent release window=%lld serial=%llu rect=%d,%d %dx%d gpu=%d\n",(long long)owner.number,(unsigned long long)serial,child->x,child->y,child->width,child->height,owner.gpuUI?1:0);
        }
    }
    for(auto &[id,child]:display.windows)if(child->sheetRole && child->sheetParent==owner.number && child->sheetParentSerial && child->sheetParentSerial<=serial){
        wl_subsurface_set_desync(child->sheetRole);child->sheetParentSerial=0;changed=true;
    }
    return changed;
}
static void activationInput(Window *window,uint32_t serial) {
    display.activationSource=window->number;display.activationSerial=serial;display.activationTime=host_time(CLOCK_MONOTONIC);
}
#ifdef MINE_HAVE_XDG_ACTIVATION
static void cancelActivation(int64_t number) {
    for(auto it=display.activationRequests.begin();it!=display.activationRequests.end();) {
        if(!number || it->target==number){xdg_activation_token_v1_destroy(it->token);it=display.activationRequests.erase(it);}
        else ++it;
    }
}
static void activationReady(void *data,xdg_activation_token_v1 *token,const char *value) {
    std::lock_guard guard(connectionMutex);auto *request=static_cast<ActivationRequest *>(data);
    auto *window=windowFor(request->target);
    if(window && !window->closing && display.activation && value && *value)xdg_activation_v1_activate(display.activation,value,window->surface);
    xdg_activation_token_v1_destroy(token);
    auto it=std::find_if(display.activationRequests.begin(),display.activationRequests.end(),[request](auto &entry){return &entry==request;});
    if(it!=display.activationRequests.end())display.activationRequests.erase(it);flush();
}
static const xdg_activation_token_v1_listener activationListener={activationReady};
#endif
static int attach(Window &);
static void endWindowCapture(Window &window) {
    auto source = window.capture.lock();
    window.capture.reset();
    if (!source) return;
    {
        std::lock_guard lock(source->mutex);
        source->closed = true;
    }
    source->changed.notify_all();
}
static bool hasIndependentGLSurface(const Window &window) {
    return std::any_of(window.glChildren.begin(), window.glChildren.end(), [](const auto &entry) {
        auto child = entry.lock();
        return child && child->alive.load();
    });
}
static void snapshotShmWindow(const Window &window, const std::shared_ptr<WindowCaptureSource> &source) {
    if (!source || !window.lastShm || window.contentEmpty) return;
    const auto &buffer = *window.lastShm;
    try {
        auto frame = std::make_shared<WindowCaptureFrame>();
        frame->width = buffer.width;
        frame->height = buffer.height;
        const auto *pixels = static_cast<const uint32_t *>(buffer.mapping);
        frame->pixels.assign(pixels, pixels + buffer.bytes / sizeof(*pixels));
        wayland_publish_window_frame(source, std::move(frame));
    } catch (const std::bad_alloc &) {
        // Preserve the last complete frame when an allocation cannot be made.
    }
}
static void released(void *data, wl_buffer *buffer) {
    auto *tag = static_cast<Buffer *>(data);
    auto *w = windowFor(tag->window);
    tag->busy = false;
    if (!w || w->closing || tag->retired ||
        tag->width != w->pixelWidth || tag->height != w->pixelHeight) {
        if (w && w->lastShm == tag) w->lastShm = nullptr;
        wl_buffer_destroy(buffer);
        tag->destroyMapping();
        auto it = std::find_if(display.buffers.begin(), display.buffers.end(),
                               [&](const Buffer &b) { return &b == tag; });
        if (it != display.buffers.end())
            display.buffers.erase(it);
    }
    if (w) {
        if (w->inFlight) --w->inFlight;
        if (w->dirty)
            attach(*w);
    }
}
static const wl_buffer_listener bufferListener = {released};
static Buffer *acquireShmBuffer(Window &w, size_t bytes) {
#ifdef __OHOS__
    const uint32_t format = w.opaque ? WL_SHM_FORMAT_XRGB8888 : WL_SHM_FORMAT_ARGB8888;
#else
    const uint32_t format = WL_SHM_FORMAT_ARGB8888;
#endif
    // Reuse a released SHM slot with matching dimensions to avoid per-frame
    // memfd_create + ftruncate + mmap + wl_shm_create_pool syscalls.
    for (auto it = display.buffers.begin(); it != display.buffers.end();) {
        if (it->window == w.number && !it->busy) {
            if (!it->retired && it->width == w.pixelWidth && it->height == w.pixelHeight &&
                it->bytes == bytes && it->format == format && it->mapping) {
                return &(*it);
            }
            wl_buffer_destroy(it->buffer);
            if (w.lastShm == &*it) w.lastShm = nullptr;
            it->destroyMapping();
            it = display.buffers.erase(it);
        } else {
            ++it;
        }
    }
    int fd = memfd_create("mine-appkit", MFD_CLOEXEC);
    if (fd < 0)
        return nullptr;
    if (ftruncate(fd, bytes)) {
        close(fd);
        return nullptr;
    }
    void *mapping = mmap(nullptr, bytes, PROT_READ | PROT_WRITE, MAP_SHARED, fd, 0);
    if (mapping == MAP_FAILED) {
        close(fd);
        return nullptr;
    }
    wl_shm_pool *pool = wl_shm_create_pool(display.shm, fd, int(bytes));
    close(fd);
    if (!pool) {
        munmap(mapping, bytes);
        return nullptr;
    }
    wl_buffer *buffer =
        wl_shm_pool_create_buffer(pool,0,w.pixelWidth,w.pixelHeight,w.pixelWidth*4,format);
    wl_shm_pool_destroy(pool);
    if (!buffer) {
        munmap(mapping, bytes);
        return nullptr;
    }
    display.buffers.push_back({buffer, w.number, mapping, w.pixelWidth, w.pixelHeight, bytes, false, false, format});
    wl_buffer_add_listener(buffer, &bufferListener, &display.buffers.back());
    return &display.buffers.back();
}
static bool validWindowGeometry(const Window &w, int width, int height) {
    if (w.fullscreen)
        return (!w.lastConfigureWidth || width <= w.lastConfigureWidth) &&
               (!w.lastConfigureHeight || height <= w.lastConfigureHeight);
    if (w.maximized)
        return (!w.lastConfigureWidth || width == w.lastConfigureWidth) &&
               (!w.lastConfigureHeight || height == w.lastConfigureHeight);
    return true;
}
static void applyWindowGeometry(Window &w, int width, int height) {
    if (!w.shell)
        return;
    if (w.configureSerial) {
        xdg_surface_ack_configure(w.shell, w.configureSerial);
        w.configureSerial = 0;
    }
    // The window frame excludes independently resized GL subsurfaces.
    xdg_surface_set_window_geometry(w.shell, 0, 0, width, height);
}
struct PixelDamage {
    int left, top, right, bottom;
};
static PixelDamage changedPixels(const Window &w) {
    const Buffer *previous = w.lastShm;
    if (!previous || previous->width != w.pixelWidth || previous->height != w.pixelHeight ||
        w.presentedWidth != w.width || w.presentedHeight != w.height || w.appliedScale != w.bufferScale)
        return {0, 0, w.pixelWidth, w.pixelHeight};

    const auto *oldRow = static_cast<const uint32_t *>(previous->mapping);
    const auto *newRow = w.pixels.data();
    const size_t rowBytes = w.pixelWidth * sizeof(*newRow);
    PixelDamage damage{w.pixelWidth, w.pixelHeight, 0, 0};
    // Compare full scanlines first. On changed rows, skip matching cache lines
    // at each edge; a small overestimate of the damaged area is harmless.
    constexpr int block = 16;
    for (int y = 0; y < w.pixelHeight; ++y, oldRow += w.pixelWidth, newRow += w.pixelWidth) {
        if (std::memcmp(oldRow, newRow, rowBytes) == 0) continue;
        int left = 0, right = w.pixelWidth;
        while (left + block <= right && !std::memcmp(oldRow + left, newRow + left, block * sizeof(*newRow)))
            left += block;
        while (right - block >= left && !std::memcmp(oldRow + right - block, newRow + right - block,
                                                       block * sizeof(*newRow)))
            right -= block;
        damage.left = std::min(damage.left, left);
        damage.right = std::max(damage.right, right);
        damage.top = std::min(damage.top, y);
        damage.bottom = y + 1;
    }
    return damage;
}
static int attach(Window &w) {
    if (w.closing || w.gpuUI || !w.configured || !w.dirty || w.inFlight >= 2 || w.pixels.empty())
        return 0;
    if (!validWindowGeometry(w, w.width, w.height))
        return 0;
    PixelDamage damage = changedPixels(w);
    bool needsFeedbackBuffer = false;
#ifdef MINE_HAVE_PRESENTATION_TIME
    needsFeedbackBuffer = display.presentation &&
        (w.pendingInputTrace.sequence ||
         presentationDemand.load(std::memory_order_relaxed) > host_nanoseconds(CLOCK_MONOTONIC_RAW));
#endif
    if (damage.right <= damage.left) {
        if (!needsFeedbackBuffer) {
            applyWindowGeometry(w, w.width, w.height);
            // The existing buffer remains current. Commit pending child state and callbacks.
            wl_surface_commit(w.surface);
            release_pending_children(w, w.childStateSerial);
            w.dirty = false;
            return flush();
        }
        // A presentation timing request needs a buffer the compositor can present.
        damage = {0, 0, 1, 1};
    }
    size_t bytes = w.pixels.size() * sizeof(uint32_t);
    Buffer *slot = acquireShmBuffer(w, bytes);
    if (!slot)
        return -1;
    // A different writable slot may still hold an older frame. The damage
    // sent to the compositor is relative to its last commit, not to that slot.
    if (slot != w.lastShm || (damage.left == 0 && damage.right == w.pixelWidth &&
                              damage.top == 0 && damage.bottom == w.pixelHeight)) {
        std::memcpy(slot->mapping, w.pixels.data(), bytes);
    } else {
        for (int y = damage.top; y < damage.bottom; ++y) {
            size_t start = size_t(y) * w.pixelWidth + damage.left;
            std::memcpy(static_cast<uint32_t *>(slot->mapping) + start, w.pixels.data() + start,
                        (damage.right - damage.left) * sizeof(uint32_t));
        }
    }
    slot->busy = true;
    wl_buffer *buffer = slot->buffer;
    if(w.appliedScale!=w.bufferScale){wl_surface_set_buffer_scale(w.surface,w.bufferScale);w.appliedScale=w.bufferScale;}
    applyWindowGeometry(w, w.width, w.height);
    if(!w.spaceAssigned) {
        w.creationSpace=active_workspace_token();
        w.spaceAssigned=true;
    }
    wl_surface_attach(w.surface, buffer, 0, 0);
    w.presentedWidth=w.width;w.presentedHeight=w.height;
    // Never mark translucent bitmap pixels as opaque, including group fades.
    wl_region *opaque=nullptr;
    if(w.opaque) {
        // Fast vectorized-friendly check: AND all alpha bytes; if 0xff, all pixels are opaque.
        uint32_t alphaMask = 0xff000000u;
        const uint32_t *data = w.pixels.data();
        const size_t n = w.pixels.size();
        for (size_t i = 0; i < n; ++i) {
            alphaMask &= data[i];
            if ((alphaMask & 0xff000000u) != 0xff000000u) break;
        }
        if ((alphaMask & 0xff000000u) == 0xff000000u) {
            opaque=wl_compositor_create_region(display.compositor);
            wl_region_add(opaque,0,0,w.width,w.height);
        }
    }
    wl_surface_set_opaque_region(w.surface,opaque);
    if(opaque)wl_region_destroy(opaque);
    if (wl_surface_get_version(w.surface) >= WL_SURFACE_DAMAGE_BUFFER_SINCE_VERSION) {
        wl_surface_damage_buffer(w.surface, damage.left, damage.top, damage.right - damage.left,
                                 damage.bottom - damage.top);
    } else {
        wl_surface_damage(w.surface, 0, 0, w.width, w.height);
    }
#ifdef MINE_HAVE_PRESENTATION_TIME
    requestPresentation(w.surface, &w, "shm");
#endif
    wl_surface_commit(w.surface);
    w.lastShm = slot;
    snapshotShmWindow(w, w.capture.lock());
    release_pending_children(w,w.childStateSerial);
    w.dirty = false;
    ++w.inFlight;
    return flush();
}
static void configured(void *data, xdg_surface *s, uint32_t serial) {
    auto &w = *static_cast<Window *>(data);
    bool wasConfigured=w.configured;
    w.configured = true;
    // A maximized/fullscreen configure describes a buffer we may still be
    // drawing. Buffer release and surface property commits can run first.
    // Acknowledge it with the frame that supplies the configured geometry.
    if (w.pendingMaximized || w.pendingFullscreen) {
        w.configureSerial = serial;
    } else {
        xdg_surface_ack_configure(s, serial);
        w.configureSerial = 0;
    }
    if (w.popup && w.popupConfigurePending) {
        w.popupConfigurePending = false;
        int width = w.requestedWidth, height = w.requestedHeight;
        if (width > 0 && height > 0) {
            auto ev = input(&w, MINE_WIN_RESIZE);
            ev.flags = MINE_WINDOW_FLAG_POPUP;
            ev.x = w.popupX-w.popupOffsetX; ev.y = w.popupY-w.popupOffsetY;
            ev.width = width; ev.height = height;
            display.events.push_back(ev);
            if (w.width != width || w.height != height) {
                w.width = width; w.height = height;
                // The caller must paint the compositor's configured dimensions.
                w.pixels.clear(); w.dirty = false;
            }
        }
        w.requestedWidth = w.requestedHeight = 0;
        if (!w.closing) attach(w);
        return;
    }
    // A normal-state activation change may repeat a size hint sent before
    // the client published its own newer size. Preserve that client choice
    // only for this unchanged hint; real size or constrained-state updates
    // remain authoritative inputs to the toolkit.
    bool activationOnly=wasConfigured && w.activated!=w.pendingActivated &&
        !w.hasNonActivationState && !w.pendingHasNonActivationState &&
        w.requestedWidth==w.lastConfigureWidth && w.requestedHeight==w.lastConfigureHeight;
    w.lastConfigureWidth=w.requestedWidth;w.lastConfigureHeight=w.requestedHeight;
    w.activated=w.pendingActivated;w.hasNonActivationState=w.pendingHasNonActivationState;
    bool stateChanged=w.fullscreen!=w.pendingFullscreen;
    bool resizing=w.pendingResizing && !w.pendingFullscreen && !w.pendingMaximized;
    stateChanged |= w.resizing!=resizing;
    w.resizing=resizing;
    w.fullscreen=w.pendingFullscreen;
    w.maximized=w.pendingMaximized;
    int width=!activationOnly && w.requestedWidth>0 ? w.requestedWidth : w.width;
    int height=!activationOnly && w.requestedHeight>0 ? w.requestedHeight : w.height;
    if (stateChanged || w.width!=width || w.height!=height) {
        auto ev = input(&w, MINE_WIN_RESIZE);
        ev.flags=(w.fullscreen ? MINE_WINDOW_FLAG_FULLSCREEN : 0) |
            (w.maximized ? MINE_WINDOW_FLAG_MAXIMIZED : 0) |
            (w.resizing ? MINE_WINDOW_FLAG_RESIZING : 0);
        ev.width = width;
        ev.height = height;
        display.events.push_back(ev);
    }
    w.requestedWidth = w.requestedHeight = 0;
    attach(w);
}
static const xdg_surface_listener surfaceListener = {configured};
static void popupConfigure(void *p, xdg_popup *, int32_t x, int32_t y, int32_t width, int32_t height) {
    auto &w = *static_cast<Window *>(p);
    w.popupX = x; w.popupY = y;
    w.requestedWidth = width; w.requestedHeight = height;
    w.popupConfigurePending = true;
}
static void popupDone(void *p, xdg_popup *) {
    auto &w = *static_cast<Window *>(p);
    if (w.popupDone) return;
    w.popupDone = true; w.closing = true;
    auto event = input(&w, MINE_WIN_CLOSE);
    event.flags = MINE_WINDOW_FLAG_POPUP;
    display.events.push_back(event);
}
static const xdg_popup_listener popupListener = {
    .configure=popupConfigure, .popup_done=popupDone, .repositioned=nullptr
};
static void topConfigure(void *p, xdg_toplevel *, int32_t w, int32_t h, wl_array *states) {
    auto &window = *static_cast<Window *>(p);
    window.requestedWidth = w;
    window.requestedHeight = h;
    window.pendingFullscreen=false;
    window.pendingMaximized=false;
    window.pendingResizing=false;
    window.pendingActivated=false;window.pendingHasNonActivationState=false;
    if(states){
        const uint32_t *values=static_cast<const uint32_t *>(states->data);
        for(size_t i=0;i<states->size/sizeof(*values);++i) {
            if(values[i]==XDG_TOPLEVEL_STATE_ACTIVATED)window.pendingActivated=true;
            else window.pendingHasNonActivationState=true;
            if(values[i]==XDG_TOPLEVEL_STATE_FULLSCREEN)window.pendingFullscreen=true;
            if(values[i]==XDG_TOPLEVEL_STATE_MAXIMIZED)window.pendingMaximized=true;
            if(values[i]==XDG_TOPLEVEL_STATE_RESIZING)window.pendingResizing=true;
        }
    }
}
static void topClose(void *p, xdg_toplevel *) {
    push(static_cast<Window *>(p), MINE_WIN_CLOSE);
}
static const xdg_toplevel_listener topListener = {.configure = topConfigure,
                                                  .close = topClose,
                                                  .configure_bounds = nullptr,
                                                  .wm_capabilities = nullptr};
static void ping(void *, xdg_wm_base *wm, uint32_t serial) {
    xdg_wm_base_pong(wm, serial);
}
static const xdg_wm_base_listener wmListener = {ping};

static void applyCursor() {
    if (!display.pointerWindow || !display.pointer)
        return;
    if (display.cursorHidden) {
        wl_pointer_set_cursor(display.pointer, display.enterSerial, nullptr, 0, 0);
    } else if (auto *custom = display.customCursor) {
        if (!display.cursorSurface)
            display.cursorSurface = wl_compositor_create_surface(display.compositor);
        wl_surface_set_buffer_scale(display.cursorSurface, custom->scale);
        wl_pointer_set_cursor(display.pointer, display.enterSerial, display.cursorSurface,
                              custom->hotX, custom->hotY);
        wl_surface_attach(display.cursorSurface, custom->buffer, 0, 0);
        wl_surface_damage(display.cursorSurface, 0, 0,
                          (custom->width + custom->scale - 1) / custom->scale,
                          (custom->height + custom->scale - 1) / custom->scale);
        custom->released = false;
        wl_surface_commit(display.cursorSurface);
    } else {
        if (!display.cursorTheme)
            display.cursorTheme = wl_cursor_theme_load(nullptr, 24, display.shm);
        if (!display.cursorTheme) return;
        wl_cursor *cursor = wl_cursor_theme_get_cursor(display.cursorTheme, display.cursorName.c_str());
        if (!cursor) cursor = wl_cursor_theme_get_cursor(display.cursorTheme, "left_ptr");
        if (!cursor || !cursor->image_count) return;
        auto *image = cursor->images[0];
        auto *buffer = wl_cursor_image_get_buffer(image);
        if (!buffer) return;
        if (!display.cursorSurface)
            display.cursorSurface = wl_compositor_create_surface(display.compositor);
        wl_surface_set_buffer_scale(display.cursorSurface, 1);
        wl_pointer_set_cursor(display.pointer, display.enterSerial, display.cursorSurface,
                              image->hotspot_x, image->hotspot_y);
        wl_surface_attach(display.cursorSurface, buffer, 0, 0);
        wl_surface_damage(display.cursorSurface, 0, 0, image->width, image->height);
        wl_surface_commit(display.cursorSurface);
    }
    flush();
}
static void cursorReleased(void *data, wl_buffer *) {
    auto *cursor = static_cast<CursorBuffer *>(data);
    cursor->released = true;
    if (cursor->retired) { wl_buffer_destroy(cursor->buffer); delete cursor; }
}
static const wl_buffer_listener cursorBufferListener = {cursorReleased};
static void retireCursor() {
    if (auto *cursor = display.customCursor) {
        display.customCursor = nullptr;
        cursor->retired = true;
        if (cursor->released) { wl_buffer_destroy(cursor->buffer); delete cursor; }
    }
}
static void setCursor(const char *name, int hidden) {
    std::lock_guard guard(connectionMutex);
    if (!display.customCursor && display.cursorName == name && display.cursorHidden == bool(hidden)) return;
    retireCursor();
    display.cursorName = name;
    display.cursorHidden = hidden;
    applyCursor();
}
static int setCursorImage(int32_t width,int32_t height,int32_t scale,
                           int32_t hotX,int32_t hotY,const uint32_t *pixels,int hidden) {
    if (!pixels || width <= 0 || height <= 0 || scale < 1 || scale > 8 ||
        width > INT_MAX / 4 || height > INT_MAX / (width * 4) ||
        width % scale || height % scale || hotX < 0 || hotY < 0 ||
        hotX >= width / scale || hotY >= height / scale) return -1;
    std::lock_guard guard(connectionMutex);
    if (!display.shm) return -1;
    int bytes = width * height * 4;
    int fd = memfd_create("mine-cursor", MFD_CLOEXEC);
    if (fd < 0) return -1;
    if (ftruncate(fd, bytes)) { close(fd); return -1; }
    void *mapping = mmap(nullptr, bytes, PROT_READ | PROT_WRITE, MAP_SHARED, fd, 0);
    if (mapping == MAP_FAILED) { close(fd); return -1; }
    std::memcpy(mapping, pixels, bytes);
    munmap(mapping, bytes);
    wl_shm_pool *pool = wl_shm_create_pool(display.shm, fd, bytes);
    close(fd);
    if (!pool) return -1;
    wl_buffer *buffer = wl_shm_pool_create_buffer(pool, 0, width, height, width * 4, WL_SHM_FORMAT_ARGB8888);
    wl_shm_pool_destroy(pool);
    if (!buffer) return -1;
    auto *cursor = new CursorBuffer{buffer, width, height, scale, hotX, hotY};
    wl_buffer_add_listener(buffer, &cursorBufferListener, cursor);
    retireCursor();
    display.customCursor = cursor;
    display.cursorHidden = hidden;
    applyCursor();
    return 0;
}
static void queuePointerMotion(Window *window, double dx, double dy, input_time::Source source) {
    display.mouseDeltaX = dx;
    display.mouseDeltaY = dy;
    auto event = physical(window, MINE_WIN_MOTION, source);
    event.serial = display.leftPressSerial;
    event.dx = dx;
    event.dy = dy;
    display.events.push_back(event);
}
#ifdef MINE_HAVE_RELATIVE_CURSOR
static void releasePointerLock() {
    if (display.pointerLock)
        zwp_locked_pointer_v1_destroy(display.pointerLock);
    if (display.relativePointer)
        zwp_relative_pointer_v1_destroy(display.relativePointer);
    display.pointerLock = nullptr;
    display.relativePointer = nullptr;
    display.lockWindow = nullptr;
    display.pointerLocked = false;
}
static void pointerLocked(void *, zwp_locked_pointer_v1 *lock) {
    if (lock == display.pointerLock) {
        display.pointerLocked = true;
        display.mouseDeltaX = display.mouseDeltaY = 0;
    }
}
static void pointerUnlocked(void *, zwp_locked_pointer_v1 *lock) {
    if (lock == display.pointerLock) releasePointerLock();
}
static const zwp_locked_pointer_v1_listener pointerLockListener = {pointerLocked, pointerUnlocked};
static void relativeMotion(void *, zwp_relative_pointer_v1 *relative, uint32_t hi, uint32_t lo,
                           wl_fixed_t dx, wl_fixed_t dy, wl_fixed_t, wl_fixed_t) {
    if (relative == display.relativePointer && display.pointerLocked &&
        display.pointerWindow && display.pointerWindow == display.lockWindow)
        queuePointerMotion(display.pointerWindow, wl_fixed_to_double(dx), wl_fixed_to_double(dy),
                           {display.relativeClock, (uint64_t(hi) << 32) | lo});
}
static const zwp_relative_pointer_v1_listener relativePointerListener = {relativeMotion};
#endif
static int associatePointer(int connected) {
    std::lock_guard guard(connectionMutex);
    if (connected) {
#ifdef MINE_HAVE_RELATIVE_CURSOR
        if (display.pointerLock) {
            releasePointerLock();
            return flush() < 0 ? MINE_WINDOW_POINTER_UNAVAILABLE : MINE_WINDOW_POINTER_OK;
        }
#endif
        return MINE_WINDOW_POINTER_OK;
    }
#ifdef MINE_HAVE_RELATIVE_CURSOR
    Window *window = display.pointerWindow;
    if (!display.pointerConstraints || !display.relativePointerManager)
        return MINE_WINDOW_POINTER_UNSUPPORTED;
    if (!window || window->closing || !display.pointer)
        return MINE_WINDOW_POINTER_UNAVAILABLE;
    if (display.pointerLock && display.lockWindow != window)
        releasePointerLock();
    if (!display.pointerLock) {
        display.relativePointer = zwp_relative_pointer_manager_v1_get_relative_pointer(
            display.relativePointerManager, display.pointer);
        display.pointerLock = zwp_pointer_constraints_v1_lock_pointer(
            display.pointerConstraints, window->surface, display.pointer, nullptr,
            ZWP_POINTER_CONSTRAINTS_V1_LIFETIME_ONESHOT);
        if (!display.relativePointer || !display.pointerLock) {
            releasePointerLock();
            return MINE_WINDOW_POINTER_UNAVAILABLE;
        }
        display.lockWindow = window;
        display.relativeClock += 4;
        zwp_relative_pointer_v1_add_listener(display.relativePointer, &relativePointerListener, nullptr);
        zwp_locked_pointer_v1_add_listener(display.pointerLock, &pointerLockListener, nullptr);
    }
    if (!display.pointerLocked && wl_display_roundtrip(display.display) < 0) {
        releasePointerLock();
        return MINE_WINDOW_POINTER_UNAVAILABLE;
    }
    if (display.pointerLocked) return MINE_WINDOW_POINTER_OK;
    releasePointerLock();
    flush();
    return MINE_WINDOW_POINTER_UNAVAILABLE;
#else
    return MINE_WINDOW_POINTER_UNSUPPORTED;
#endif
}
static int64_t focusedPointerWindow() {
    std::lock_guard guard(connectionMutex);
    return display.pointerWindow && !display.pointerWindow->closing ? display.pointerWindow->number : 0;
}
static int warpPointer(int64_t number, double x, double y) {
    std::lock_guard guard(connectionMutex);
    Window *window = display.pointerWindow;
    if (!window || window->number != number || window->closing || !display.pointer ||
        !(x >= 0 && x < window->width && y >= 0 && y < window->height))
        return MINE_WINDOW_POINTER_UNAVAILABLE;
#if defined(MINE_HAVE_RELATIVE_CURSOR) || defined(MINE_HAVE_POINTER_WARP_V1)
    wl_fixed_t fx = wl_fixed_from_double(x), fy = wl_fixed_from_double(y);
#endif
#ifdef MINE_HAVE_RELATIVE_CURSOR
    if (display.pointerLocked && display.lockWindow == window) {
        zwp_locked_pointer_v1_set_cursor_position_hint(display.pointerLock, fx, fy);
        wl_surface_commit(window->surface);
        if (flush() < 0) return MINE_WINDOW_POINTER_UNAVAILABLE;
        return MINE_WINDOW_POINTER_OK;
    }
#endif
#ifdef MINE_HAVE_POINTER_WARP_V1
    if (display.pointerWarp) {
        if (wl_fixed_from_double(display.x) == fx && wl_fixed_from_double(display.y) == fy)
            return MINE_WINDOW_POINTER_OK;
        display.warpWindow = window;
        display.warpX = fx;
        display.warpY = fy;
        wp_pointer_warp_v1_warp_pointer(display.pointerWarp, window->surface, display.pointer,
                                       fx, fy, display.enterSerial);
        if (wl_display_roundtrip(display.display) < 0 || display.warpWindow || display.pointerWindow != window) {
            display.warpWindow = nullptr;
            return MINE_WINDOW_POINTER_UNAVAILABLE;
        }
        return wl_fixed_from_double(display.x) == fx && wl_fixed_from_double(display.y) == fy
                   ? MINE_WINDOW_POINTER_OK : MINE_WINDOW_POINTER_UNAVAILABLE;
    }
#endif
    return MINE_WINDOW_POINTER_UNSUPPORTED;
}
static void pointerDelta(double *dx, double *dy) {
    std::lock_guard guard(connectionMutex);
    if (dx) *dx = display.mouseDeltaX;
    if (dy) *dy = display.mouseDeltaY;
}
static void pointerEnter(void *, wl_pointer *, uint32_t serial, wl_surface *s, wl_fixed_t x,
                         wl_fixed_t y) {
    display.enterSerial = serial;
    display.pointerWindow = surfaceOwner(s);
    if (std::getenv("MINE_TRACE_SHEET")) {
        Window *w = display.pointerWindow;
        std::fprintf(stderr, "mine: enter surface-window=%lld sheetParent=%lld sheet=%d,%d size=%dx%d at %.2f,%.2f\n",
                     w ? (long long)w->number : -1LL, w ? (long long)w->sheetParent : -1LL,
                     w ? w->sheetX : 0, w ? w->sheetY : 0, w ? w->width : 0, w ? w->height : 0,
                     wl_fixed_to_double(x), wl_fixed_to_double(y));
    }
    applyCursor();
    display.x = wl_fixed_to_double(x);
    display.y = wl_fixed_to_double(y);
    display.mouseDeltaX = display.mouseDeltaY = 0;
    push(display.pointerWindow, MINE_WIN_ENTER);
}
static void pointerLeave(void *, wl_pointer *, uint32_t, wl_surface *) {
    push(display.pointerWindow, MINE_WIN_LEAVE);
#ifdef MINE_HAVE_RELATIVE_CURSOR
    if (display.pointerLock) releasePointerLock();
#endif
#ifdef MINE_HAVE_POINTER_WARP_V1
    display.warpWindow = nullptr;
#endif
    display.pointerWindow = nullptr;
    display.leftPressSerial = 0;
}
static void pointerMotion(void *, wl_pointer *, uint32_t time, wl_fixed_t x, wl_fixed_t y) {
    double oldX = display.x, oldY = display.y;
    display.x = wl_fixed_to_double(x);
    display.y = wl_fixed_to_double(y);
    if (auto *w = display.pointerWindow) {
#ifdef MINE_HAVE_POINTER_WARP_V1
        if (display.warpWindow == w && display.warpX == x && display.warpY == y) {
            display.warpWindow = nullptr;
            display.events.push_back(physical(w, MINE_WIN_CURSOR_POSITION, {display.pointerClock, time}));
            return;
        }
#endif
        queuePointerMotion(w, display.x - oldX, display.y - oldY, {display.pointerClock,time});
    }
}
static void pointerButton(void *, wl_pointer *, uint32_t serial, uint32_t time, uint32_t code, uint32_t state) {
    if (auto *w = display.pointerWindow) {
        if(state==WL_POINTER_BUTTON_STATE_PRESSED){activationInput(w,serial);selectOrdinaryChild(w);transferKeyboardFocus();}
        auto ev = physical(w, MINE_WIN_BUTTON, {display.pointerClock,time});
        ev.serial=serial;
        if(code==BTN_LEFT)display.leftPressSerial=state==WL_POINTER_BUTTON_STATE_PRESSED ? serial : 0;
        ev.code = code == BTN_LEFT     ? 0
                  : code == BTN_RIGHT  ? 1
                  : code >= BTN_MIDDLE ? 2 + code - BTN_MIDDLE
                                       : 2;
        ev.pressed = state == WL_POINTER_BUTTON_STATE_PRESSED;
        display.events.push_back(ev);
    }
}
static void pointerAxis(void *, wl_pointer *pointer, uint32_t time, uint32_t axis, wl_fixed_t value) {
    if (axis > WL_POINTER_AXIS_HORIZONTAL_SCROLL)
        return;
    bool inverted = display.invertedAxis[axis];
    display.invertedAxis[axis] = false;
    if (auto *w = display.pointerWindow) {
        auto ev = physical(w, MINE_WIN_SCROLL, {display.pointerClock,time});
        ev.flags = inverted ? MINE_SCROLL_INVERTED : 0;
        if (display.scrollSource == WL_POINTER_AXIS_SOURCE_FINGER)
            ev.flags |= mine_scroll_flags_phase(display.scrollGestureBegan ? MINE_NSEVENT_PHASE_MOVED
                                                                          : MINE_NSEVENT_PHASE_BEGAN);
        else if (display.scrollMomentum)
            ev.flags |= mine_scroll_flags_momentum(display.scrollGestureBegan ? MINE_NSEVENT_PHASE_MOVED
                                                                              : MINE_NSEVENT_PHASE_BEGAN);
        if (display.scrollSource == WL_POINTER_AXIS_SOURCE_FINGER || display.scrollMomentum)
            display.scrollGestureBegan = true;
        if (axis == WL_POINTER_AXIS_VERTICAL_SCROLL)
            ev.dy = -wl_fixed_to_double(value);
        else
            ev.dx = -wl_fixed_to_double(value);
        if (wl_pointer_get_version(pointer) >= WL_POINTER_FRAME_SINCE_VERSION)
            display.scrollFrame.push_back(ev);
        else
            display.events.push_back(ev);
    }
}
static void pointerFrame(void *, wl_pointer *) {
    for (auto &event : display.scrollFrame) {
        if (display.preciseScroll)
            event.flags |= MINE_SCROLL_PRECISE;
        display.events.push_back(event);
    }
    display.scrollFrame.clear();
    if (display.scrollStopAxes && display.pointerWindow) {
        /* One zero-delta event closes the gesture, matching the macOS
         * phase-Ended scroll event after a trackpad lift. */
        auto ev = physical(display.pointerWindow, MINE_WIN_SCROLL, {display.pointerClock,0});
        if (display.preciseScroll)
            ev.flags |= MINE_SCROLL_PRECISE;
        if (display.scrollMomentum)
            ev.flags |= mine_scroll_flags_momentum(MINE_NSEVENT_PHASE_ENDED);
        else if (display.scrollSource == WL_POINTER_AXIS_SOURCE_FINGER)
            ev.flags |= mine_scroll_flags_phase(MINE_NSEVENT_PHASE_ENDED);
        display.events.push_back(ev);
        if (display.scrollMomentum)
            display.scrollMomentumPending = false;
        display.scrollGestureBegan = false;
    }
    display.scrollStopAxes = 0;
    display.invertedAxis[0] = display.invertedAxis[1] = display.preciseScroll = false;
}
static void axisSource(void *, wl_pointer *, uint32_t source) {
    display.preciseScroll = source == WL_POINTER_AXIS_SOURCE_FINGER ||
                            source == WL_POINTER_AXIS_SOURCE_CONTINUOUS;
    display.scrollSource = source;
    if (source == WL_POINTER_AXIS_SOURCE_FINGER) {
        display.scrollGestureBegan = false;
        display.scrollMomentum = display.scrollMomentumPending = false;
    } else if (source == WL_POINTER_AXIS_SOURCE_CONTINUOUS && display.scrollMomentumPending) {
        /* Compositor-driven momentum after a finger lift. */
        display.scrollMomentum = true;
        display.scrollGestureBegan = false;
    }
}
static void axisStop(void *, wl_pointer *, uint32_t, uint32_t axis) {
    if (axis > WL_POINTER_AXIS_HORIZONTAL_SCROLL)
        return;
    if (!display.scrollGestureBegan && !display.scrollMomentum)
        return;
    display.scrollStopAxes |= 1u << axis;
}
static void axisDirection(void *, wl_pointer *, uint32_t axis, uint32_t direction) {
    if (axis <= WL_POINTER_AXIS_HORIZONTAL_SCROLL)
        display.invertedAxis[axis] = direction == WL_POINTER_AXIS_RELATIVE_DIRECTION_INVERTED;
}
static const wl_pointer_listener pointerListener = {.enter = pointerEnter,
                                                    .leave = pointerLeave,
                                                    .motion = pointerMotion,
                                                    .button = pointerButton,
                                                    .axis = pointerAxis,
                                                    .frame = pointerFrame,
                                                    .axis_source = axisSource,
                                                    .axis_stop = axisStop,
                                                    .axis_discrete = [](void *,wl_pointer *,uint32_t,int32_t) {},
                                                    .axis_value120 = [](void *,wl_pointer *,uint32_t,int32_t) {},
                                                    .axis_relative_direction = axisDirection};
static unsigned virtualKey(unsigned code) {
    /* Physical evdev positions to macOS virtual key codes; text comes from the compositor keymap.
     */
    static constexpr uint16_t codes[] = {
        0xffff, 53, 18,  19, 20, 21, 23, 22, 26,  28,  25, 29,  27, 24, 51, 48,  12,
        13,     14, 15,  17, 16, 32, 34, 31, 35,  33,  30, 36,  59, 0,  1,  2,   3,
        5,      4,  38,  40, 37, 41, 39, 50, 56,  42,  6,  7,   8,  9,  11, 45,  46,
        43,     47, 44,  60, 67, 58, 49, 57, 122, 120, 99, 118, 96, 97, 98, 100, 101,
        109,    71, 107, 89, 91, 92, 78, 86, 87,  88,  69, 83,  84, 85, 82, 65};
    if (code < sizeof(codes) / sizeof(*codes))
        return codes[code];
    switch (code) {
    case KEY_102ND:
        return 10;
    case KEY_F11:
        return 103;
    case KEY_F12:
        return 111;
    case KEY_KPENTER:
        return 76;
    case KEY_RIGHTCTRL:
        return 62;
    case KEY_KPSLASH:
        return 75;
    case KEY_RIGHTALT:
        return 61;
    case KEY_HOME:
        return 115;
    case KEY_UP:
        return 126;
    case KEY_PAGEUP:
        return 116;
    case KEY_LEFT:
        return 123;
    case KEY_RIGHT:
        return 124;
    case KEY_END:
        return 119;
    case KEY_DOWN:
        return 125;
    case KEY_PAGEDOWN:
        return 121;
    case KEY_INSERT:
        return 114;
    case KEY_DELETE:
        return 117;
    case KEY_LEFTMETA:
        return 55;
    case KEY_RIGHTMETA:
        return 54;
    default:
        return 0xffff;
    }
}
static int connectDisplay();
static int readEvents();
static size_t keyboardSnapshot(int32_t requested,void *out,size_t capacity) {
    std::lock_guard guard(connectionMutex);
    if(connectDisplay()||readEvents()<0)return 0;
    // Registry discovery queues the seat bind. Receive its capabilities before
    // deciding whether a keyboard exists, even when no window was ever opened.
    if(display.keyboardSeatPending&&wl_display_roundtrip(display.display)<0)return 0;
    // A new keyboard queues get_keyboard; wait for its real keymap, never use
    // an older device's cached map or invent a default layout during discovery.
    if(display.keyboardKeymapPending&&wl_display_roundtrip(display.display)<0)return 0;
    if(!display.keyboard||display.keyboardKeymapPending||!display.keymap||!display.keys||wl_display_get_error(display.display))return 0;
    uint32_t current=xkb_state_serialize_layout(display.keys,XKB_STATE_LAYOUT_EFFECTIVE),groups=xkb_keymap_num_layouts(display.keymap);
    if(current>=groups||requested<MINE_KEYBOARD_ASCII)return 0;
    auto get=[&](uint32_t group)->const std::vector<uint8_t>& {
        auto &bytes=display.keyboardSnapshots[group];if(!bytes.empty())return bytes;
        auto layout=keyboard_layout::build(display.keymap,group,virtualKey,display.composeTable);
        mine_keyboard_snapshot header{display.keyboardGeneration,1,group,groups,layout.flags,uint32_t(layout.name.size()),uint32_t(layout.data.size())};
        bytes.resize(sizeof(header)+layout.name.size()+layout.data.size());
        memcpy(bytes.data(),&header,sizeof(header));memcpy(bytes.data()+sizeof(header),layout.name.data(),layout.name.size());
        if(!layout.data.empty())memcpy(bytes.data()+sizeof(header)+layout.name.size(),layout.data.data(),layout.data.size());return bytes;
    };
    uint32_t group=requested>=0?uint32_t(requested):current;if(group>=groups)return 0;
    if(requested==MINE_KEYBOARD_ASCII){
        bool found=false;for(uint32_t n=0;n<groups;n++){
            uint32_t candidate=(current+n)%groups;const auto &value=get(candidate);mine_keyboard_snapshot header;memcpy(&header,value.data(),sizeof(header));
            if((header.flags&(MINE_KEYBOARD_ASCII_KNOWN|MINE_KEYBOARD_ASCII_CAPABLE))==(MINE_KEYBOARD_ASCII_KNOWN|MINE_KEYBOARD_ASCII_CAPABLE)){group=candidate;found=true;break;}
        }if(!found)return 0;
    }
    const auto &bytes=get(group);if(out&&capacity>=bytes.size())memcpy(out,bytes.data(),bytes.size());return bytes.size();
}
static void clearKeymap() {
    if (display.compose) xkb_compose_state_reset(display.compose);
    if (display.keys)
        xkb_state_unref(display.keys);
    if (display.plain)
        xkb_state_unref(display.plain);
    if (display.keymap)
        xkb_keymap_unref(display.keymap);
    display.keymap = nullptr;
    display.keys = display.plain = nullptr;
}
static void keymap(void *, wl_keyboard *, uint32_t format, int fd, uint32_t size) {
    display.keyboardKeymapPending=false;
    ++display.keyboardGeneration;display.keyboardSnapshots.clear();
    clearKeymap();
    if (format == WL_KEYBOARD_KEYMAP_FORMAT_XKB_V1 && size) {
        void *p = mmap(nullptr, size, PROT_READ, MAP_PRIVATE, fd, 0);
        if (p != MAP_FAILED) {
            size_t len = strnlen(static_cast<const char *>(p), size);
            if (!display.context)
#ifdef __OHOS__
                // The compositor sends a complete compiled keymap. The app
                // sandbox has no system XKB include tree.
                display.context = xkb_context_new(XKB_CONTEXT_NO_DEFAULT_INCLUDES);
#else
                display.context = xkb_context_new(XKB_CONTEXT_NO_FLAGS);
#endif
            if (display.context && !display.composeTable) {
                display.composeTable = keyboard_layout::composeTable(display.context);
                if (display.composeTable)
                    display.compose = xkb_compose_state_new(display.composeTable,XKB_COMPOSE_STATE_NO_FLAGS);
            }
            if (display.context)
                display.keymap = xkb_keymap_new_from_buffer(
                    display.context, static_cast<const char *>(p), len, XKB_KEYMAP_FORMAT_TEXT_V1,
                    XKB_KEYMAP_COMPILE_NO_FLAGS);
            munmap(p, size);
            if (display.keymap) {
                display.keys = xkb_state_new(display.keymap);
                display.plain = xkb_state_new(display.keymap);
            }
        }
    }
    close(fd);
}
static void keyEnter(void *, wl_keyboard *, uint32_t, wl_surface *s, wl_array *pressed) {
    display.keyWindow = surfaceOwner(s);
    display.pressedKeys.reset();
    if (display.keyWindow && pressed) {
        auto codes = static_cast<const uint32_t *>(pressed->data);
        for (size_t i = 0; i < pressed->size / sizeof(*codes); ++i) {
            unsigned code = virtualKey(codes[i]);
            if (code < display.pressedKeys.size()) display.pressedKeys.set(code);
        }
    }
    transferKeyboardFocus();
}
static void keyLeave(void *, wl_keyboard *, uint32_t, wl_surface *) {
    display.keyWindow = nullptr;
    display.pressedKeys.reset();
    if (display.compose) xkb_compose_state_reset(display.compose);
    transferKeyboardFocus();
}
static void key(void *, wl_keyboard *, uint32_t serial, uint32_t time, uint32_t code, uint32_t state) {
    // The compositor can deliver already queued keys after a focused surface
    // was locally destroyed and before its leave/enter pair. Preserve those
    // as application events without inventing a new focused window.
    auto *target=keyboardTarget();
    if(target && state==WL_KEYBOARD_KEY_STATE_PRESSED)activationInput(target,serial);
    auto ev = physical(target, MINE_WIN_KEY, {display.keyboardClock,time});
    ev.serial = serial;
    ev.code = virtualKey(code);
    ev.pressed = state == WL_KEYBOARD_KEY_STATE_PRESSED;
    if (target && ev.code < display.pressedKeys.size())
        display.pressedKeys.set(ev.code, ev.pressed);
    if (display.keys)
        xkb_state_key_get_utf8(display.keys, code + 8, ev.characters, sizeof(ev.characters));
    if (display.plain)
        xkb_state_key_get_utf8(display.plain, code + 8, ev.plain, sizeof(ev.plain));
    constexpr uint32_t commandOrControl = (1u << 18) | (1u << 20);
    if (target && display.compose && display.keys && ev.pressed && !(display.modifiers & commandOrControl)) {
        xkb_keysym_t symbol = xkb_state_key_get_one_sym(display.keys,code+8);
        if (xkb_compose_state_feed(display.compose,symbol) == XKB_COMPOSE_FEED_ACCEPTED) {
            switch (xkb_compose_state_get_status(display.compose)) {
            case XKB_COMPOSE_COMPOSING:
                ev.characters[0] = 0;
                break;
            case XKB_COMPOSE_COMPOSED:
                xkb_compose_state_get_utf8(display.compose,ev.characters,sizeof(ev.characters));
                xkb_compose_state_reset(display.compose);
                break;
            case XKB_COMPOSE_CANCELLED:
                xkb_compose_state_reset(display.compose);
                break;
            case XKB_COMPOSE_NOTHING:
                break;
            }
        }
    }
    switch (code) {
    case KEY_LEFTSHIFT:
    case KEY_RIGHTSHIFT:
    case KEY_LEFTCTRL:
    case KEY_RIGHTCTRL:
    case KEY_CAPSLOCK:
    case KEY_LEFTALT:
    case KEY_RIGHTALT:
    case KEY_LEFTMETA:
    case KEY_RIGHTMETA:
        ev.kind = MINE_WIN_MODIFIERS;
        break;
    }
    display.events.push_back(ev);
}
static int keyIsPressed(uint32_t code) {
    std::lock_guard guard(connectionMutex);
    return keyboardTarget() && code < display.pressedKeys.size() && display.pressedKeys.test(code);
}

static int hapticFeedback(uint32_t pattern) {
#ifdef FF_HAPTIC
    if (pattern>2) return -EINVAL;
    {
        std::lock_guard guard(connectionMutex);
        if (!display.pointerWindow || display.pointerWindow->closing) return -ENODEV;
    }
    // Wayland supplies no haptic output. Only use a session-accessible haptic
    // pointer with the kernel's dedicated output capability and ordinary ACLs.
    static std::mutex lock;
    static int fd=-1;
    static int16_t effects[3]={-1,-1,-1};
    static auto nextScan=std::chrono::steady_clock::time_point{};
    std::lock_guard guard(lock);
    if (fd<0) {
        auto now=std::chrono::steady_clock::now();
        if (now<nextScan) return -ENODEV;
        nextScan=now+std::chrono::seconds(2);
        DIR *devices=opendir("/dev/input");
        if (!devices) return -errno;
        while (dirent *entry=readdir(devices)) {
            if (std::strncmp(entry->d_name,"event",5)) continue;
            int candidate=openat(dirfd(devices),entry->d_name,O_RDWR|O_NONBLOCK|O_CLOEXEC|O_NOFOLLOW);
            if (candidate<0) continue;
            unsigned char capabilities[(FF_MAX+8)/8]={},properties[(INPUT_PROP_MAX+8)/8]={};
            if (ioctl(candidate,EVIOCGBIT(EV_FF,sizeof(capabilities)),capabilities)>=0 &&
                (capabilities[FF_HAPTIC/8] & (1U<<(FF_HAPTIC%8))) &&
                ioctl(candidate,EVIOCGPROP(sizeof(properties)),properties)>=0 &&
                (properties[INPUT_PROP_POINTER/8] & (1U<<(INPUT_PROP_POINTER%8)))) {
                fd=candidate;break;
            }
            close(candidate);
        }
        closedir(devices);
        if (fd<0) return -ENODEV;
    }
    if (effects[pattern]<0) {
        constexpr uint16_t click=0x1003;
        constexpr uint16_t intensities[]={35,50,75};
        ff_effect effect{};
        effect.type=FF_HAPTIC;effect.id=-1;
        effect.u.haptic.hid_usage=click;effect.u.haptic.intensity=intensities[pattern];
        if (ioctl(fd,EVIOCSFF,&effect)<0) {
            int error=errno;close(fd);fd=-1;
            for (auto &stored:effects) stored=-1;
            return -error;
        }
        effects[pattern]=effect.id;
    }
    input_event event{};
    event.type=EV_FF;event.code=effects[pattern];event.value=1;
    ssize_t written;
    do written=write(fd,&event,sizeof(event));while (written<0 && errno==EINTR);
    if (written==sizeof(event)) return 0;
    int error=written<0 ? errno : EIO;
    close(fd);fd=-1;for (auto &stored:effects) stored=-1;
    return -error;
#else
    (void)pattern;
    return -ENOTSUP;
#endif
}
static void modifiers(void *, wl_keyboard *, uint32_t, uint32_t down, uint32_t latched,
                      uint32_t locked, uint32_t group) {
    if (!display.keys || !display.plain)
        return;
    auto changed = xkb_state_update_mask(display.keys, down, latched, locked, 0, 0, group);
    if (display.compose && (changed & XKB_STATE_LAYOUT_EFFECTIVE))
        xkb_compose_state_reset(display.compose);
    xkb_state_update_mask(display.plain, 0, 0, 0, 0, 0, group);
    display.modifiers = 0;
    const char *names[] = {XKB_MOD_NAME_CAPS, XKB_MOD_NAME_SHIFT, XKB_MOD_NAME_CTRL,
                           XKB_MOD_NAME_ALT, XKB_MOD_NAME_LOGO};
    for (unsigned i = 0; i < 5; i++)
        if (xkb_state_mod_name_is_active(display.keys, names[i], XKB_STATE_MODS_EFFECTIVE) > 0)
            display.modifiers |= 1u << (16 + i);
    if (!display.events.empty() && display.events.back().kind == MINE_WIN_MODIFIERS)
        display.events.back().modifiers = display.modifiers;
}
static void repeatInfo(void *, wl_keyboard *, int32_t, int32_t) {}
static const wl_keyboard_listener keyListener = {keymap, keyEnter,  keyLeave,
                                                 key,    modifiers, repeatInfo};
static void capabilities(void *, wl_seat *seat, uint32_t caps) {
    display.keyboardSeatPending=false;
    if ((caps & WL_SEAT_CAPABILITY_POINTER) && !display.pointer) {
        display.pointer = wl_seat_get_pointer(seat);
        display.pointerClock += 4;
        wl_pointer_add_listener(display.pointer, &pointerListener, nullptr);
    }
    if (!(caps & WL_SEAT_CAPABILITY_POINTER) && display.pointer) {
#ifdef MINE_HAVE_RELATIVE_CURSOR
        releasePointerLock();
#endif
#ifdef MINE_HAVE_POINTER_WARP_V1
        display.warpWindow = nullptr;
#endif
        display.scrollFrame.clear();
        display.invertedAxis[0] = display.invertedAxis[1] = display.preciseScroll = false;
        display.scrollSource = display.scrollStopAxes = 0;
        display.scrollGestureBegan = display.scrollMomentum = display.scrollMomentumPending = false;
        wl_pointer_destroy(display.pointer);
        display.pointer = nullptr;
        display.pointerWindow = nullptr;
        display.mouseDeltaX = display.mouseDeltaY = 0;
    }
    if ((caps & WL_SEAT_CAPABILITY_KEYBOARD) && !display.keyboard) {
        display.keyboard = wl_seat_get_keyboard(seat);
        display.keyboardKeymapPending=true;
        display.keyboardClock += 4;
        wl_keyboard_add_listener(display.keyboard, &keyListener, nullptr);
    }
    if (!(caps & WL_SEAT_CAPABILITY_KEYBOARD) && display.keyboard) {
        wl_keyboard_destroy(display.keyboard);
        display.keyboard = nullptr;
        display.keyboardKeymapPending=false;
        display.keyWindow = nullptr;
        display.pressedKeys.reset();
        transferKeyboardFocus();
    }
}
static void seatName(void *, wl_seat *, const char *) {}
static const wl_seat_listener seatListener = {capabilities, seatName};
static void global(void *, wl_registry *r, uint32_t name, const char *type, uint32_t version) {
#ifdef MINE_HAVE_PRESENTATION_TIME
    if (!display.presentation && !std::strcmp(type, wp_presentation_interface.name)) {
        // Version 2 may advertise a VRR interval without identifying it as such.
        unsigned protocol = version >= 3 && wp_presentation_interface.version >= 3 ? 3 : 1;
        display.presentation = static_cast<wp_presentation *>(
            wl_registry_bind(r, name, &wp_presentation_interface, protocol));
        if (display.presentation) {
            display.presentationName = name;
            wp_presentation_add_listener(display.presentation, &presentationListener, nullptr);
        }
        return;
    }
#endif
#ifdef MINE_HAVE_RELATIVE_CURSOR
    if (!std::strcmp(type, zwp_pointer_constraints_v1_interface.name) && !display.pointerConstraints) {
        display.pointerConstraints = static_cast<zwp_pointer_constraints_v1 *>(
            wl_registry_bind(r, name, &zwp_pointer_constraints_v1_interface, 1));
        display.constraintsName = name;
        return;
    }
    if (!std::strcmp(type, zwp_relative_pointer_manager_v1_interface.name) && !display.relativePointerManager) {
        display.relativePointerManager = static_cast<zwp_relative_pointer_manager_v1 *>(
            wl_registry_bind(r, name, &zwp_relative_pointer_manager_v1_interface, 1));
        display.relativePointerName = name;
        return;
    }
#endif
#ifdef MINE_HAVE_POINTER_WARP_V1
    if (!std::strcmp(type, wp_pointer_warp_v1_interface.name) && !display.pointerWarp) {
        display.pointerWarp = static_cast<wp_pointer_warp_v1 *>(
            wl_registry_bind(r, name, &wp_pointer_warp_v1_interface, 1));
        display.pointerWarpName = name;
        return;
    }
#endif
#ifdef MINE_HAVE_XDG_ACTIVATION
    if(!std::strcmp(type,xdg_activation_v1_interface.name)) {
        display.activation=static_cast<xdg_activation_v1 *>(wl_registry_bind(r,name,&xdg_activation_v1_interface,1));display.activationName=name;return;
    }
#endif
    if (!std::strcmp(type, wl_compositor_interface.name))
        display.compositor = static_cast<wl_compositor *>(
            wl_registry_bind(r, name, &wl_compositor_interface, std::min(version, 6u)));
    else if (!std::strcmp(type,wl_subcompositor_interface.name))
        display.subcompositor=static_cast<wl_subcompositor *>(wl_registry_bind(r,name,&wl_subcompositor_interface,1));
    else if (!std::strcmp(type,wl_output_interface.name)) {
        auto *out=static_cast<wl_output *>(wl_registry_bind(r,name,&wl_output_interface,std::min(version,2u)));
        if (out) {
            display.outputs.emplace(out,Output{name,version<2 ? 1 : 0});
            wl_output_add_listener(out,&outputListener,nullptr);
        }
    }
    else if (!std::strcmp(type, wl_shm_interface.name))
        display.shm = static_cast<wl_shm *>(wl_registry_bind(r, name, &wl_shm_interface, 1));
    else if (!std::strcmp(type, xdg_wm_base_interface.name))
        display.wm =
            static_cast<xdg_wm_base *>(wl_registry_bind(r, name, &xdg_wm_base_interface, 1));
    else if (!std::strcmp(type, wl_seat_interface.name) && !display.seat) {
        display.seat = static_cast<wl_seat *>(
            wl_registry_bind(r, name, &wl_seat_interface, std::min(version, 9u)));
        display.seatName = name;
        display.keyboardSeatPending=true;
        wl_seat_add_listener(display.seat, &seatListener, nullptr);
    }
}
static void unglobal(void *, wl_registry *, uint32_t name) {
#ifdef MINE_HAVE_PRESENTATION_TIME
    if (display.presentation && display.presentationName == name) {
        wp_presentation_destroy(display.presentation);
        display.presentation = nullptr;
        display.presentationClock = -1;
        std::lock_guard lock(presentationMutex);
        presentationSamples.clear();
    }
#endif
#ifdef MINE_HAVE_RELATIVE_CURSOR
    if (display.pointerConstraints && name == display.constraintsName) {
        releasePointerLock();
        zwp_pointer_constraints_v1_destroy(display.pointerConstraints);
        display.pointerConstraints = nullptr;
        display.constraintsName = 0;
    }
    if (display.relativePointerManager && name == display.relativePointerName) {
        releasePointerLock();
        zwp_relative_pointer_manager_v1_destroy(display.relativePointerManager);
        display.relativePointerManager = nullptr;
        display.relativePointerName = 0;
    }
#endif
#ifdef MINE_HAVE_POINTER_WARP_V1
    if (display.pointerWarp && name == display.pointerWarpName) {
        wp_pointer_warp_v1_destroy(display.pointerWarp);
        display.pointerWarp = nullptr;
        display.pointerWarpName = 0;
        display.warpWindow = nullptr;
    }
#endif
#ifdef MINE_HAVE_XDG_ACTIVATION
    if(display.activation && name==display.activationName) {
        cancelActivation(0);xdg_activation_v1_destroy(display.activation);display.activation=nullptr;display.activationName=0;
    }
#endif
    for(auto it=display.outputs.begin();it!=display.outputs.end();++it) {
        if(it->second.id==name) {
#ifdef MINE_HAVE_PRESENTATION_TIME
            {
                std::lock_guard lock(presentationMutex);
                presentationSamples.erase(name);
            }
#endif
            for(auto &[id,w]:display.windows)
                if (std::erase(w->outputs,name)) backingChanged(*w);
            wl_output_destroy(it->first); display.outputs.erase(it); break;
        }
    }
    if (name == display.seatName && display.seat) {
        capabilities(nullptr, display.seat, 0);
        wl_seat_destroy(display.seat);
        display.seat = nullptr;
        display.seatName = 0;
    }
}
static const wl_registry_listener registryListener = {global, unglobal};
static int connectDisplay() {
    if (display.display)
        return wl_display_get_error(display.display) ? -1 : 0;
    display.display = wl_display_connect(nullptr);
    if (!display.display)
        return -1;
    auto now = clockSample();
    display.clock.born = display.clock.last = now.raw;
    display.clock.calibrated = true;
    display.clock.sleepLo = now.boot - now.after;
    display.clock.sleepHi = now.boot - now.before;
    display.registry = wl_display_get_registry(display.display);
    wl_registry_add_listener(display.registry, &registryListener, nullptr);
    if (wl_display_roundtrip(display.display) < 0 || !display.compositor || !display.wm ||
        !display.shm) {
        for (auto &[output, id] : display.outputs) wl_output_destroy(output);
        if (display.registry)
            wl_registry_destroy(display.registry);
        if (display.shm)
            wl_shm_destroy(display.shm);
        if (display.wm)
            xdg_wm_base_destroy(display.wm);
        if (display.seat)
            wl_seat_destroy(display.seat);
        if (display.compositor)
            wl_compositor_destroy(display.compositor);
        if (display.subcompositor)
            wl_subcompositor_destroy(display.subcompositor);
#ifdef MINE_HAVE_XDG_ACTIVATION
        if(display.activation)xdg_activation_v1_destroy(display.activation);
#endif
#ifdef MINE_HAVE_RELATIVE_CURSOR
        if (display.pointerConstraints) zwp_pointer_constraints_v1_destroy(display.pointerConstraints);
        if (display.relativePointerManager) zwp_relative_pointer_manager_v1_destroy(display.relativePointerManager);
#endif
#ifdef MINE_HAVE_POINTER_WARP_V1
        if (display.pointerWarp) wp_pointer_warp_v1_destroy(display.pointerWarp);
#endif
#ifdef MINE_HAVE_PRESENTATION_TIME
        if (display.presentation) wp_presentation_destroy(display.presentation);
#endif
        wl_display_disconnect(display.display);
        display = Connection{};
        return -1;
    }
    xdg_wm_base_add_listener(display.wm, &wmListener, nullptr);
    displayConnected.store(true);
    return 0;
}
static const wl_surface_listener enteredOutputs = {
    .enter=[](void *p,wl_surface *,wl_output *output){
        auto &window=*static_cast<Window *>(p);
        auto it=display.outputs.find(output);
        if (it!=display.outputs.end() &&
            std::find(window.outputs.begin(), window.outputs.end(), it->second.id) == window.outputs.end()) {
            window.outputs.push_back(it->second.id);
            backingChanged(window);
        }
    },
    .leave=[](void *p,wl_surface *,wl_output *output){
        auto it=display.outputs.find(output);
        auto &window=*static_cast<Window *>(p);
        if(it!=display.outputs.end() && std::erase(window.outputs,it->second.id))
            backingChanged(window);
    },
    .preferred_buffer_scale=[](void *p,wl_surface *,int32_t scale){
        auto &window=*static_cast<Window *>(p);
        if (scale>0 && scale<=8 && window.preferredScale!=scale) {
            window.preferredScale=scale;
            backingChanged(window);
        }
    },
    .preferred_buffer_transform=[](void *,wl_surface *,uint32_t){}
};
static uint32_t windowOutput(int64_t id) {
    std::lock_guard guard(connectionMutex);
    auto *w=windowFor(id);while(w&&w->outputs.empty()&&w->sheetRole)w=windowFor(w->sheetParent);
    return w && !w->outputs.empty() ? w->outputs.back() : 0;
}
static int windowBackingScale(int64_t id) {
    std::lock_guard guard(connectionMutex);
    for (Window *window=windowFor(id); window; window=windowFor(window->sheetRole ? window->sheetParent : window->popupParent)) {
        if (window->preferredScale) return window->preferredScale;
        int scale=0;
        for (const auto &[native, output]:display.outputs)
            if (std::find(window->outputs.begin(), window->outputs.end(), output.id) != window->outputs.end())
                scale=std::max(scale,output.scale);
        if (scale>0 && scale<=8) return scale;
    }
    return 0;
}
static int openWindow(int64_t id, int32_t w, int32_t h, const char *title) {
    std::lock_guard guard(connectionMutex);
    if (!validSize(w, h) || windowFor(id) || display.dismissedPopups.contains(id)) {
        std::fprintf(stderr, "mine: Wayland window rejected id=%lld size=%dx%d existing=%d dismissed=%d\n",
                     static_cast<long long>(id), w, h, windowFor(id) != nullptr, display.dismissedPopups.contains(id));
        return -1;
    }
    if (connectDisplay()) {
        std::fprintf(stderr, "mine: Wayland window display unavailable (errno=%d)\n", errno);
        return -1;
    }
    auto window = std::make_unique<Window>();
    window->number = id;
    window->creationSpace = active_workspace_token();
    window->width = w;
    window->height = h;
    window->title=title?title:"";
    window->surface = wl_compositor_create_surface(display.compositor);
    if (!window->surface)
        return -1;
    wl_surface_add_listener(window->surface,&enteredOutputs,window.get());
    window->shell = xdg_wm_base_get_xdg_surface(display.wm, window->surface);
    xdg_surface_add_listener(window->shell, &surfaceListener, window.get());
    window->top = xdg_surface_get_toplevel(window->shell);
    xdg_toplevel_add_listener(window->top, &topListener, window.get());
    xdg_toplevel_set_title(window->top, title ? title : "");
#ifdef __OHOS__
    xdg_toplevel_set_app_id(window->top, mineWindowApplicationId.empty() ? "mine.appkit" : mineWindowApplicationId.c_str());
#else
    xdg_toplevel_set_app_id(window->top, "mine.appkit");
#endif
    wl_surface_commit(window->surface);
    display.windows.emplace(id, std::move(window));
    int status = flush();
    if (status)
        std::fprintf(stderr, "mine: Wayland window flush failed (errno=%d)\n", errno);
    return status;
}
static_assert(sizeof(mine_window_popup_options) == 52);
static_assert(offsetof(mine_window_popup_options, width) == 16);
static_assert(offsetof(mine_window_popup_options, anchor) == 32);
static_assert(offsetof(mine_window_popup_options, flags) == 44);
static_assert(offsetof(mine_window_popup_options, serial) == 48);
static int openPopup(int64_t id, int64_t parent, const mine_window_popup_options *o) {
    std::lock_guard guard(connectionMutex);
    auto *owner = windowFor(parent);int sheetX=0,sheetY=0;
    auto *protocolOwner=documentWindow(owner,&sheetX,&sheetY);
    if (!o || !owner || owner->closing || !protocolOwner || protocolOwner->closing || !protocolOwner->configured || !protocolOwner->shell ||
        id == parent || windowFor(id) || display.dismissedPopups.contains(id) || !validSize(o->width, o->height) ||
        o->anchor_width <= 0 || o->anchor_height <= 0 || o->anchor_x < 0 || o->anchor_y < 0 ||
        int64_t(o->anchor_x) + o->anchor_width > owner->width ||
        int64_t(o->anchor_y) + o->anchor_height > owner->height ||
        o->anchor > 8 || o->gravity > 8 || (o->constraint_adjustment & ~63u) ||
        (o->flags & ~uint32_t(MINE_POPUP_GRAB)) ||
        (!display.popupStack.empty() && display.popupStack.back() != parent)) return -1;
    uint32_t serial = o->serial;
    if (o->flags & MINE_POPUP_GRAB) {
        if (!display.seat) return -1;
        if (owner->popup) {
            if (!owner->popupGrabSerial) return -1;
            if (!serial) serial = owner->popupGrabSerial;
            if (serial != owner->popupGrabSerial &&
                (serial != display.activationSerial || display.activationSource != parent)) return -1;
        } else {
            if (!serial) serial = display.activationSerial;
            if (!serial || serial != display.activationSerial || display.activationSource != parent) return -1;
        }
    }
    xdg_positioner *position = xdg_wm_base_create_positioner(display.wm);
    if (!position) return -1;
    xdg_positioner_set_size(position, o->width, o->height);
    int64_t desiredX=int64_t(o->anchor_x)+sheetX,desiredY=int64_t(o->anchor_y)+sheetY;
    int anchorWidth=std::min(o->anchor_width,protocolOwner->width),anchorHeight=std::min(o->anchor_height,protocolOwner->height);
    int anchorX=int(std::clamp<int64_t>(desiredX,0,protocolOwner->width-anchorWidth));
    int anchorY=int(std::clamp<int64_t>(desiredY,0,protocolOwner->height-anchorHeight));
    xdg_positioner_set_anchor_rect(position,anchorX,anchorY,anchorWidth,anchorHeight);
    xdg_positioner_set_anchor(position,o->anchor);
    xdg_positioner_set_gravity(position,o->gravity);
    xdg_positioner_set_constraint_adjustment(position,o->constraint_adjustment);
    auto anchorPoint=[](unsigned edge,int extent,bool horizontal){
        if(horizontal){if(edge==MINE_POPUP_LEFT||edge==MINE_POPUP_TOP_LEFT||edge==MINE_POPUP_BOTTOM_LEFT)return 0;
            if(edge==MINE_POPUP_RIGHT||edge==MINE_POPUP_TOP_RIGHT||edge==MINE_POPUP_BOTTOM_RIGHT)return extent;}
        else {if(edge==MINE_POPUP_TOP||edge==MINE_POPUP_TOP_LEFT||edge==MINE_POPUP_TOP_RIGHT)return 0;
            if(edge==MINE_POPUP_BOTTOM||edge==MINE_POPUP_BOTTOM_LEFT||edge==MINE_POPUP_BOTTOM_RIGHT)return extent;}
        return extent/2;
    };
    int64_t offsetX=int64_t(o->offset_x)+desiredX-anchorX+anchorPoint(o->anchor,o->anchor_width,true)-anchorPoint(o->anchor,anchorWidth,true);
    int64_t offsetY=int64_t(o->offset_y)+desiredY-anchorY+anchorPoint(o->anchor,o->anchor_height,false)-anchorPoint(o->anchor,anchorHeight,false);
    if(offsetX<INT_MIN||offsetX>INT_MAX||offsetY<INT_MIN||offsetY>INT_MAX){xdg_positioner_destroy(position);return -1;}
    xdg_positioner_set_offset(position,int(offsetX),int(offsetY));
    auto w = std::make_unique<Window>();
    w->number = id; w->width = o->width; w->height = o->height; w->popupParent = parent;
    w->popupGrabSerial = (o->flags & MINE_POPUP_GRAB) ? serial : 0;
    w->popupOffsetX=sheetX;w->popupOffsetY=sheetY;
    w->surface = wl_compositor_create_surface(display.compositor);
    if (!w->surface) { xdg_positioner_destroy(position); return -1; }
    wl_surface_add_listener(w->surface,&enteredOutputs,w.get());
    w->shell = xdg_wm_base_get_xdg_surface(display.wm,w->surface);
    w->popup = xdg_surface_get_popup(w->shell,protocolOwner->shell,position);
    xdg_positioner_destroy(position);
    xdg_surface_add_listener(w->shell,&surfaceListener,w.get());
    xdg_popup_add_listener(w->popup,&popupListener,w.get());
    if (o->flags & MINE_POPUP_GRAB) xdg_popup_grab(w->popup,display.seat,serial);
    display.popupStack.push_back(id);
    wl_surface_commit(w->surface);
    display.windows.emplace(id,std::move(w));
    return flush();
}
static void closeWindow(int64_t id) {
    std::vector<std::shared_ptr<WaylandGLWindow>> children;
    std::shared_ptr<WaylandUIWindow> ui;
    std::vector<mine_window_event> popupChildren;
    std::vector<int64_t> sheetChildren;
    {
        std::lock_guard guard(connectionMutex);
        auto *w = windowFor(id);
        if (!w) {
            if (display.dismissedPopups.erase(id))
                std::erase_if(display.events, [id](const auto &event) { return event.window == id; });
            return;
        }
        w->closing = true;
        endWindowCapture(*w);
        // The xdg protocol requires destruction from the topmost popup down.
        for (auto it=display.popupStack.rbegin();it!=display.popupStack.rend();++it) {
            auto *candidate=windowFor(*it);
            for (auto *ancestor=candidate;ancestor && ancestor->popup;ancestor=windowFor(ancestor->popupParent))
                if (ancestor->popupParent == id) {
                    auto event = input(candidate, MINE_WIN_CLOSE);
                    event.flags = MINE_WINDOW_FLAG_POPUP;
                    display.dismissedPopups.insert(event.window);
                    popupChildren.push_back(event);
                    break;
                }
        }
        for(auto &[number,child]:display.windows)if(child->sheetRole && child->sheetParent==id)sheetChildren.push_back(number);
        for(auto &entry:w->glChildren)if(auto child=entry.lock())children.push_back(std::move(child));
        ui=w->uiDrawable.lock();
    }
    for (const auto &event:popupChildren) closeWindow(event.window);
    for (int64_t number:sheetChildren) closeWindow(number);
    // Do not hold the connection lock while waiting for an EGL swap. Its driver
    // may need to read its private Wayland event queue to release a buffer.
    for(auto &child:children) {
        std::lock_guard guard(child->mutex);std::lock_guard connection(connectionMutex);child->alive=false;
        if(child->videoRole){wl_subsurface_destroy(child->videoRole);child->videoRole=nullptr;}
        if(child->videoSurface){destroySurface(child->videoSurface);child->videoSurface=nullptr;}
        if(child->role){wl_subsurface_destroy(child->role);child->role=nullptr;}
        wl_surface_attach(child->surface,nullptr,0,0);wl_surface_commit(child->surface);
    }
    if(ui) {
        std::lock_guard guard(ui->mutex);ui->alive=false;
        if(ui->window){wl_egl_window_destroy(ui->window);ui->window=nullptr;}
    }
    std::lock_guard guard(connectionMutex);
    auto *w = windowFor(id);
    if (!w)
        return;
#ifdef MINE_HAVE_XDG_ACTIVATION
    cancelActivation(id);
#endif
    if (display.pointerWindow == w) {
#ifdef MINE_HAVE_RELATIVE_CURSOR
        if (display.lockWindow == w) releasePointerLock();
#endif
#ifdef MINE_HAVE_POINTER_WARP_V1
        display.warpWindow = nullptr;
#endif
        display.pointerWindow = nullptr;
    }
    if (display.keyWindow == w) {
        // A locally dismissed focused popup can be followed by queued keys
        // before the compositor enters its parent again. Preserve routing to
        // the closest live parent, but never revive a closing toplevel.
        Window *parent = w->popup ? windowFor(w->popupParent) : w->sheetRole ? documentWindow(w) : nullptr;
        while (parent && parent->closing && parent->popup)
            parent = windowFor(parent->popupParent);
        display.keyWindow = parent && !parent->closing ? parent : nullptr;
    }
    if (display.activationSource==id) { display.activationSerial=0; display.activationSource=0; }
    if(auto *parent=windowFor(w->sheetParent);parent){if(parent->activeSheet==id)parent->activeSheet=0;if(parent->activeChild==id)parent->activeChild=0;}
    if(display.logicalKeyWindow==w)display.logicalKeyWindow=nullptr;
    if(w->sheetRole)wl_subsurface_destroy(w->sheetRole);
    if (w->popup) xdg_popup_destroy(w->popup);
    if (w->top) xdg_toplevel_destroy(w->top);
    if(w->shell)xdg_surface_destroy(w->shell);
    destroySurface(w->surface);
    for (auto it = display.buffers.begin(); it != display.buffers.end();) {
        if (it->window == id) {
            wl_buffer_destroy(it->buffer);
            it->destroyMapping();
            it = display.buffers.erase(it);
        } else
            ++it;
    }
    const auto belongsToWindow = [id](const auto &event) {
        return event.window == id;
    };
    std::erase_if(display.events, belongsToWindow);
    std::erase_if(display.scrollFrame, belongsToWindow);
    display.windows.erase(id);
    std::erase(display.popupStack,id);
    transferKeyboardFocus();
    // Their Wayland roles are already destroyed. Keep accepting late draws
    // until AppKit handles the close and acknowledges it with closeWindow.
    for (const auto &event : popupChildren) {
        display.events.push_back(event);
    }
    flush();
}
static int displayFD() {
    std::lock_guard guard(connectionMutex);
    return display.display ? wl_display_get_fd(display.display) : -1;
}
static int readEvents() {
    std::lock_guard guard(connectionMutex);
    if (!display.display)
        return -1;
    if (wl_display_dispatch_pending(display.display) < 0)
        return -1;
    while (wl_display_prepare_read(display.display) != 0)
        if (wl_display_dispatch_pending(display.display) < 0)
            return -1;
    pollfd fd = {displayFD(), POLLIN, 0};
#ifdef __OHOS__
    int n = poll(&fd, 1, 0);
#else
    int n = int(mine_native_bridge_syscall(SYS_poll, reinterpret_cast<long>(&fd), 1, 0, 0, 0, 0));
#endif
    if (n <= 0) {
        wl_display_cancel_read(display.display);
        return n < 0 && errno != EINTR ? -1 : flush();
    }
    if (wl_display_read_events(display.display) < 0 ||
        wl_display_dispatch_pending(display.display) < 0)
        return -1;
    return flush();
}
static int nextEvent(mine_window_event *out) {
    std::lock_guard guard(connectionMutex);
    if (!out || display.events.empty())
        return 0;
    if (!display.events.front().prepared) {
        auto &events = display.events;
        if (std::any_of(events.begin(), events.end(), [](auto &e) { return e.wire.id != 0; })) {
            const auto &first = display.firstReceipt;
            auto sample = events.size() == 1 && events.front().hasReceipt ? first : clockSample();
            display.clock.prepare(events, sample);
            display.expectSingle = events.size() == 1;
        }
        // Closing a window can remove either prepared or newly appended entries.
        // Keep preparation on each surviving event and publish the floor on pop.
        double previous = display.clock.last;
        for (auto &e : events) {
            if (e.time) e.time = previous = std::max(previous, e.time);
            e.prepared = true;
        }
    }
    *out = display.events.front();
    display.events.pop_front();
    if (out->time) display.clock.last = out->time;
    if (out->kind==MINE_WIN_BACKING_CHANGED)
        if (auto *window=windowFor(out->window)) window->queuedBackingChange=false;
    return 1;
}
static int setTitle(int64_t id, const char *title) {
    std::lock_guard guard(connectionMutex);
    auto *w = windowFor(id);
    if(w)w->title=title?title:"";
    if(w&&(w->sheetRole || w->popup))return 0;
    if (!w || !w->top)
        return -1;
    xdg_toplevel_set_title(w->top, title ? title : "");
    return flush();
}
static int fullscreenState(int64_t id) { std::lock_guard guard(connectionMutex);auto *window=documentWindow(windowFor(id));return window && window->fullscreen ? 1 : 0; }
static int onActiveSpace(int64_t id) {
    std::lock_guard guard(connectionMutex);
    auto *window=windowFor(id);
    // An unmapped window has no retained server surface. Its next map is
    // placed on the compositor's then-current workspace.
    if(!window)return 1;
    while(window && (window->popup || window->sheetRole))
        window=windowFor(window->popup ? window->popupParent : window->sheetParent);
    if(!window)return -1;
    if(!window->spaceAssigned)return 1;
    uint64_t current=active_workspace_token();
    if(!current || !window->creationSpace)return -1;
    return current==window->creationSpace;
}
static int maximizedState(int64_t id) { std::lock_guard guard(connectionMutex);auto *window=windowFor(id);return window && window->maximized ? 1 : 0; }
static int minimize(int64_t id) {
    std::lock_guard guard(connectionMutex);auto *window=windowFor(id);if(!window || !window->top)return -1;
    xdg_toplevel_set_minimized(window->top);return flush();
}
static int setMaximized(int64_t id,int enabled) {
    std::lock_guard guard(connectionMutex);auto *window=windowFor(id);if(!window || !window->top)return -1;
    if(enabled)xdg_toplevel_set_maximized(window->top);else xdg_toplevel_unset_maximized(window->top);
    return flush();
}
static int beginMove(int64_t id,uint32_t serial) {
    std::lock_guard guard(connectionMutex);
    auto *window=windowFor(id);
    if(!window || !window->top || !display.seat || !serial)return -1;
    xdg_toplevel_move(window->top,display.seat,serial);
    return flush();
}
static int setFullscreen(int64_t id,int enabled) {
    std::lock_guard guard(connectionMutex);
    auto *window=windowFor(id);if(!window || !window->top)return -1;
    if(enabled)xdg_toplevel_set_fullscreen(window->top,nullptr);
    else xdg_toplevel_unset_fullscreen(window->top);
    return flush();
}
static int setSizeLimits(int64_t id,int32_t width,int32_t height,int32_t maxWidth,int32_t maxHeight) {
    std::lock_guard guard(connectionMutex);
    auto *window=windowFor(id);
    if(window && (window->sheetRole || window->popup))return 0;
    if(!window || !window->top || width<0 || height<0 || maxWidth<0 || maxHeight<0 ||
       (maxWidth && maxWidth<width) || (maxHeight && maxHeight<height))return -1;
    xdg_toplevel_set_min_size(window->top,width,height);
    xdg_toplevel_set_max_size(window->top,maxWidth,maxHeight);
    wl_surface_commit(window->surface);
    return flush();
}
static int setOpaque(int64_t id,int value) {
    std::lock_guard guard(connectionMutex);
    auto *window = windowFor(id);
    if (!window) return -1;
    if (window->opaque != (value != 0)) {
        window->opaque = value != 0;
        window->lastShm = nullptr;
    }
    return 0;
}
static int setIgnoresMouse(int64_t id,int value) {
    std::lock_guard guard(connectionMutex);
    auto *window=windowFor(id);
    if(!window || !window->surface)return -1;
    wl_region *region=value ? wl_compositor_create_region(display.compositor) : nullptr;
    if(value && !region)return -1;
    wl_surface_set_input_region(window->surface,region);
    if(region)wl_region_destroy(region);
    wl_surface_commit(window->surface);
    return flush();
}
static void setActivationToken(const char *token) {
    std::lock_guard guard(connectionMutex);display.providedActivationToken=token?token:"";
}
static int activate(int64_t id) {
    std::lock_guard guard(connectionMutex);auto *target=windowFor(id);selectOrdinaryChild(target);transferKeyboardFocus();auto *window=documentWindow(target);
    if(!window || !window->top || window->closing)return -1;
    id=window->number;
#ifdef MINE_HAVE_XDG_ACTIVATION
    if(!display.activation)return -1;
    if(!display.providedActivationToken.empty()) {
        cancelActivation(id);std::string token;token.swap(display.providedActivationToken);
        xdg_activation_v1_activate(display.activation,token.c_str(),window->surface);return flush();
    }
    auto *source=windowFor(display.activationSource);
    if(!display.seat || !display.activationSerial || !source || source->closing ||
       host_time(CLOCK_MONOTONIC)-display.activationTime>5)return -1;
    cancelActivation(id);auto *token=xdg_activation_v1_get_activation_token(display.activation);if(!token)return -1;
    display.activationRequests.push_back({token,id});auto *request=&display.activationRequests.back();
    xdg_activation_token_v1_add_listener(token,&activationListener,request);
    xdg_activation_token_v1_set_serial(token,display.activationSerial,display.seat);
    xdg_activation_token_v1_set_surface(token,source->surface);xdg_activation_token_v1_set_app_id(token,"mine.appkit");
    xdg_activation_token_v1_commit(token);return flush();
#else
    return -1;
#endif
}
static int placeSheet(int64_t id,int64_t parent,int32_t x,int32_t y) {
    std::lock_guard guard(connectionMutex);auto *child=windowFor(id),*owner=windowFor(parent);
    if(!child||!child->sheetRole||child->ordinaryChild||child->closing||!owner||owner->closing||id==parent)return -1;
    for(auto *ancestor=owner;ancestor&&ancestor->sheetRole;ancestor=windowFor(ancestor->sheetParent))if(ancestor->sheetParent==id)return -1;
    if(child->sheetParent==parent&&child->sheetX==x&&child->sheetY==y)return 0;
    if(child->sheetParent!=parent){
        if(auto *old=windowFor(child->sheetParent);old&&old->activeSheet==id)old->activeSheet=0;
        wl_subsurface_destroy(child->sheetRole);
        child->sheetRole=wl_subcompositor_get_subsurface(display.subcompositor,child->surface,owner->surface);
        if(!child->sheetRole){child->closing=true;transferKeyboardFocus();return -1;}
    } else wl_subsurface_set_sync(child->sheetRole);
    child->sheetParent=parent;child->sheetX=x;child->sheetY=y;owner->activeSheet=id;
    wl_subsurface_set_position(child->sheetRole,x,y);wl_subsurface_place_above(child->sheetRole,owner->surface);
    child->sheetParentSerial=++owner->childStateSerial;transferKeyboardFocus();return flush();
}
static int sheetSizeMatches(int64_t id,int32_t width,int32_t height) {
    std::lock_guard guard(connectionMutex);
    auto *w=windowFor(id);
    if(!w||!w->sheetRole||width<=0||height<=0)return 0;
    if(!w->presentedWidth||!w->presentedHeight)return 1; // nothing published yet
    return w->presentedWidth==width&&w->presentedHeight==height;
}
static int openSheet(int64_t id,int64_t parent,int32_t x,int32_t y,int32_t width,int32_t height) {
    std::lock_guard guard(connectionMutex);auto *owner=windowFor(parent);
    if(!owner||owner->closing||!display.subcompositor||windowFor(id)||display.dismissedPopups.contains(id)||id==parent||!validSize(width,height))return -1;
    auto child=std::make_unique<Window>();child->number=id;child->width=width;child->height=height;child->configured=true;
    child->surface=wl_compositor_create_surface(display.compositor);if(!child->surface)return -1;
    wl_surface_add_listener(child->surface,&enteredOutputs,child.get());
    child->sheetRole=wl_subcompositor_get_subsurface(display.subcompositor,child->surface,owner->surface);
    if(!child->sheetRole){wl_surface_destroy(child->surface);return -1;}
    child->sheetParent=parent;child->sheetX=x;child->sheetY=y;owner->activeSheet=id;
    wl_subsurface_set_position(child->sheetRole,x,y);wl_subsurface_place_above(child->sheetRole,owner->surface);
    child->sheetParentSerial=++owner->childStateSerial;
    if (std::getenv("MINE_TRACE_SHEET"))
        std::fprintf(stderr, "mine: open-sheet id=%lld parent=%lld at %d,%d size=%dx%d owner=%dx%d\n",
                     (long long)id, (long long)parent, x, y, width, height, owner->width, owner->height);
    display.windows.emplace(id,std::move(child));transferKeyboardFocus();return flush();
}
static bool validChildParent(Window *child,Window *parent) {
    for(Window *ancestor=parent;ancestor;ancestor=ancestor->sheetRole?windowFor(ancestor->sheetParent):nullptr)
        if(ancestor==child)return false;
    return !parent || !parent->closing;
}
static wl_surface *childSiblingSurface(Window &child,Window &owner,int64_t sibling) {
    if(!sibling || sibling==owner.number)return owner.surface;
    Window *relative=windowFor(sibling);
    return relative && relative!=&child && relative->sheetRole && relative->sheetParent==owner.number && !relative->closing ? relative->surface : nullptr;
}
static int positionChild(Window &child,Window &owner,int32_t x,int32_t y,int64_t sibling,bool above) {
    wl_surface *relative=childSiblingSurface(child,owner,sibling);if(!relative)return -1;
    int64_t target=sibling?sibling:owner.number;
    if(child.sheetX==x&&child.sheetY==y&&child.childSibling==target&&child.childAbove==above)return 0;
    wl_subsurface_set_sync(child.sheetRole);
    wl_subsurface_set_position(child.sheetRole,x,y);
    if(above)wl_subsurface_place_above(child.sheetRole,relative);else wl_subsurface_place_below(child.sheetRole,relative);
    child.sheetX=x;child.sheetY=y;child.childAbove=above;child.childSibling=sibling?sibling:owner.number;
    child.sheetParentSerial=++owner.childStateSerial;
    return flush();
}
static int openChild(int64_t id,int64_t parent,int32_t x,int32_t y,int32_t width,int32_t height,int above) {
    std::lock_guard guard(connectionMutex);auto *owner=windowFor(parent);
    if(!owner || owner->closing || !display.subcompositor || windowFor(id) || display.dismissedPopups.contains(id) || id==parent || !validSize(width,height))return -1;
    auto child=std::make_unique<Window>();child->number=id;child->width=width;child->height=height;child->configured=true;child->ordinaryChild=true;
    child->surface=wl_compositor_create_surface(display.compositor);if(!child->surface)return -1;
    wl_surface_add_listener(child->surface,&enteredOutputs,child.get());
    child->sheetRole=wl_subcompositor_get_subsurface(display.subcompositor,child->surface,owner->surface);
    if(!child->sheetRole){wl_surface_destroy(child->surface);return -1;}
    child->sheetParent=parent;
    int status=positionChild(*child,*owner,x,y,parent,above!=0);display.windows.emplace(id,std::move(child));return status;
}
// Replacing a toplevel role needs a new wl_surface. EGL GL/video drawables
// own their own surfaces, so only their subsurface roles move. The UI EGL
// drawable borrows the old parent surface and must already have been released.
static int placeChild(int64_t id,int64_t parent,int32_t x,int32_t y,int64_t sibling,int above) {
    std::vector<std::shared_ptr<WaylandGLWindow>> gl;
    {
        std::lock_guard guard(connectionMutex);Window *child=windowFor(id),*owner=windowFor(parent);
        if(!child || child->closing || child->popup || (parent&&!owner) || !validChildParent(child,owner) || (child->sheetRole&&!child->ordinaryChild))return -1;
        if(child->ordinaryChild && parent) {
            if(child->sheetParent!=parent) {
                if(!childSiblingSurface(*child,*owner,sibling))return -1;
                if(auto *previous=windowFor(child->sheetParent);previous&&previous->activeChild==id)previous->activeChild=0;
                wl_subsurface_destroy(child->sheetRole);
                child->sheetRole=wl_subcompositor_get_subsurface(display.subcompositor,child->surface,owner->surface);
                if(!child->sheetRole)return -1;
                child->sheetParent=parent;child->childSibling=0;
            }
            int result=positionChild(*child,*owner,x,y,sibling,above!=0);transferKeyboardFocus();return result;
        }
        if(!parent && child->top)return 0;
        if(!child->uiDrawable.expired())return -1;
        for(auto &entry:child->glChildren)if(auto drawable=entry.lock())gl.push_back(std::move(drawable));
    }
    // EGL swap takes drawable->mutex before connectionMutex. Preserve that
    // lock order while replacing roles, without holding the connection during
    // a driver wait.
    std::vector<std::unique_lock<std::mutex>> locks;for(auto &drawable:gl)locks.emplace_back(drawable->mutex);
    std::lock_guard guard(connectionMutex);Window *child=windowFor(id),*owner=windowFor(parent);
    if(!child || child->closing || (parent&&!owner) || !validChildParent(child,owner) || !child->uiDrawable.expired())return -1;
    wl_surface *replacement=wl_compositor_create_surface(display.compositor);if(!replacement)return -1;
    wl_surface_add_listener(replacement,&enteredOutputs,child);
    wl_subsurface *role=nullptr;xdg_surface *shell=nullptr;xdg_toplevel *top=nullptr;
    if(owner) {
        if(!childSiblingSurface(*child,*owner,sibling)){wl_surface_destroy(replacement);return -1;}
        role=wl_subcompositor_get_subsurface(display.subcompositor,replacement,owner->surface);
        if(!role){wl_surface_destroy(replacement);return -1;}
    } else {
        shell=xdg_wm_base_get_xdg_surface(display.wm,replacement);
        if(!shell){wl_surface_destroy(replacement);return -1;}
        xdg_surface_add_listener(shell,&surfaceListener,child);top=xdg_surface_get_toplevel(shell);
        if(!top){xdg_surface_destroy(shell);wl_surface_destroy(replacement);return -1;}
        xdg_toplevel_add_listener(top,&topListener,child);xdg_toplevel_set_title(top,child->title.c_str());xdg_toplevel_set_app_id(top,"mine.appkit");
    }
    if(auto *oldParent=windowFor(child->sheetParent);oldParent){if(oldParent->activeChild==id)oldParent->activeChild=0;}
    if(display.pointerWindow==child)display.pointerWindow=nullptr;
    if(display.keyWindow==child)display.keyWindow=nullptr;
    for(auto &drawable:gl)if(drawable->alive) {
        if(drawable->videoRole)wl_subsurface_destroy(drawable->videoRole);
        if(drawable->role)wl_subsurface_destroy(drawable->role);
        drawable->role=wl_subcompositor_get_subsurface(display.subcompositor,drawable->surface,replacement);
        if(drawable->videoSurface)drawable->videoRole=wl_subcompositor_get_subsurface(display.subcompositor,drawable->videoSurface,replacement);
        if(!drawable->role || (drawable->videoSurface&&!drawable->videoRole))return -1;
        wl_subsurface_set_position(drawable->role,drawable->x,drawable->y);wl_subsurface_place_below(drawable->role,replacement);
        if(drawable->videoRole){wl_subsurface_set_position(drawable->videoRole,drawable->x,drawable->y);wl_subsurface_place_above(drawable->videoRole,replacement);}
        drawable->pendingParentSerial=++child->childStateSerial;
    }
    for(auto &[number,nested]:display.windows)if(nested->sheetRole && nested->sheetParent==id) {
        wl_subsurface_destroy(nested->sheetRole);nested->sheetRole=wl_subcompositor_get_subsurface(display.subcompositor,nested->surface,replacement);
        if(!nested->sheetRole)return -1;
        wl_subsurface_set_position(nested->sheetRole,nested->sheetX,nested->sheetY);
        if(!nested->ordinaryChild || nested->childAbove)wl_subsurface_place_above(nested->sheetRole,replacement);else wl_subsurface_place_below(nested->sheetRole,replacement);
        nested->sheetParentSerial=++child->childStateSerial;
    }
    if(child->sheetRole)wl_subsurface_destroy(child->sheetRole);
    if(child->top)xdg_toplevel_destroy(child->top);
    if(child->shell)xdg_surface_destroy(child->shell);
    destroySurface(child->surface);
    child->surface=replacement;child->sheetRole=role;child->shell=shell;child->top=top;
    child->lastShm=nullptr;
    child->ordinaryChild=owner!=nullptr;child->sheetParent=parent;child->configured=owner!=nullptr;child->outputs.clear();child->preferredScale=0;child->appliedScale=1;
    child->configureSerial=0;
    child->fullscreen=child->maximized=child->pendingFullscreen=child->pendingMaximized=false;
    child->presentedWidth=child->presentedHeight=0;child->dirty=!child->pixels.empty();
    if(owner)positionChild(*child,*owner,x,y,sibling,above!=0);else wl_surface_commit(replacement);
    transferKeyboardFocus();return flush();
}
static int setParent(int64_t id, int64_t parent) {
    std::lock_guard guard(connectionMutex);
    auto *child=windowFor(id), *owner=windowFor(parent);
    if(child&&child->sheetRole&&child->ordinaryChild) {
        // Modal ownership inside one compositor family does not replace an
        // ordinary attachment with a document-sheet role or steal activeSheet.
        return !parent || (owner&&documentWindow(child)==documentWindow(owner)) ? 0 : -1;
    }
    if(child&&child->sheetRole)return placeSheet(id,parent,child->sheetX,child->sheetY);
    if(!child || !child->top || (parent && (!owner || !owner->top)) || id==parent)return -1;
    xdg_toplevel_set_parent(child->top, owner ? owner->top : nullptr);
    return flush();
}
static int presentScaled(int64_t id,int32_t width,int32_t height,int32_t scale,const uint32_t *pixels) {
    std::lock_guard guard(connectionMutex);
    auto *w = windowFor(id);
    // A configure round-trip during drawing can dismiss a popup before
    // AppKit has dispatched its queued close event. Drop that late frame.
    if ((w && w->popupDone) || display.dismissedPopups.contains(id))
        return 0;
    if(w&&!w->closing&&width==0&&height==0&&!pixels&&scale>=1&&scale<=8) {
        if(!w->uiDrawable.expired())return -1;
        if(w->sheetRole)wl_subsurface_set_sync(w->sheetRole);
        wl_surface_attach(w->surface,nullptr,0,0);wl_surface_commit(w->surface);
        // xdg-shell unmapping resets its initial configure handshake. Prime a
        // new empty commit now; later positive content waits for its ack.
        if(w->shell){w->configured=false;w->configureSerial=0;wl_surface_commit(w->surface);}
        w->pixels.clear();w->dirty=false;w->contentEmpty=true;w->presentedWidth=w->presentedHeight=0;
        w->lastShm=nullptr;
        w->activeChild=0;
        if(auto *parent=windowFor(w->sheetParent);parent) {
            if(parent->activeChild==id)parent->activeChild=0;
            w->sheetParentSerial=++parent->childStateSerial;
            if(!parent->gpuUI)wl_surface_commit(parent->surface);
        }
        transferKeyboardFocus();return flush();
    }
    if (!w || w->closing || width <= 0 || height <= 0 || scale < 1 || scale > 8 ||
        width > INT_MAX/scale || height > INT_MAX/scale || !validSize(width*scale,height*scale) ||
        !pixels || (scale != 1 && wl_surface_get_version(w->surface) < 3)) {
        const char *reason = !w ? "no host surface" : w->closing ? "host surface closing" : "invalid frame";
        std::fprintf(stderr, "mine: Wayland bitmap window=%lld size=%dx%d scale=%d: %s\n",
                     static_cast<long long>(id), width, height, scale, reason);
        return -1;
    }
    int pixelWidth=width*scale,pixelHeight=height*scale;
    try {
        w->pixels.assign(pixels,pixels+size_t(pixelWidth)*pixelHeight);
    } catch (const std::bad_alloc &) {
        std::fprintf(stderr, "mine: Wayland bitmap window=%lld size=%dx%d scale=%d: staging allocation failed\n",
                     static_cast<long long>(id), width, height, scale);
        return -1;
    }
    w->contentEmpty=false;
    w->width = width;
    w->height = height;
    w->pixelWidth=pixelWidth;w->pixelHeight=pixelHeight;w->bufferScale=scale;
    w->dirty = true;
    if (!attach(*w)) return 0;
    const int systemError = errno;
    const int displayError = wl_display_get_error(display.display);
    const wl_interface *interface = nullptr;
    uint32_t object = 0;
    const uint32_t protocolError = wl_display_get_protocol_error(display.display, &interface, &object);
    std::fprintf(stderr,
                 "mine: Wayland bitmap window=%lld size=%dx%d scale=%d: SHM submit failed "
                 "errno=%d display=%d protocol=%u object=%s@%u\n",
                 static_cast<long long>(id), width, height, scale, systemError, displayError,
                 protocolError, interface ? interface->name : "none", object);
    return -1;
}
static int present(int64_t id,int32_t width,int32_t height,const uint32_t *pixels) {
    return presentScaled(id,width,height,1,pixels);
}
} // namespace
std::shared_ptr<WindowCaptureSource> wayland_capture_window(int64_t number) {
    std::lock_guard lock(connectionMutex);
    auto *window = windowFor(number);
    if (!window || window->closing || hasIndependentGLSurface(*window))
        return {};
    if (auto source = window->capture.lock())
        return source;
    auto source = std::make_shared<WindowCaptureSource>();
    window->capture = source;
    if (!window->gpuUI)
        snapshotShmWindow(*window, source);
    return source;
}
void wayland_publish_window_frame(const std::shared_ptr<WindowCaptureSource> &source,
                                  std::shared_ptr<WindowCaptureFrame> frame) {
    frame->pts = host_nanoseconds(CLOCK_MONOTONIC_RAW);
    {
        std::lock_guard lock(source->mutex);
        if (source->closed) return;
        source->latest = std::move(frame);
    }
    source->changed.notify_all();
}
void wayland_close_window(int64_t id) { closeWindow(id); }
#ifdef __OHOS__
uint32_t wayland_native_drawable_surface(int64_t id) {
    std::lock_guard guard(connectionMutex);
    auto *window = windowFor(id);
    return window && !window->closing && !window->popupDone && window->top && window->surface
        ? wl_proxy_get_id(reinterpret_cast<wl_proxy *>(window->surface)) : 0;
}

bool wayland_native_drawable_commit(int64_t id) {
    std::lock_guard guard(connectionMutex);
    auto *window = windowFor(id);
    if (!window || window->closing || !window->surface || !window->top) return false;
    wl_surface_damage(window->surface, 0, 0, 1, 1);
    wl_surface_commit(window->surface);
    return flush() >= 0;
}
#endif
void WaylandGLWindow::hideVideo() {
    if(videoSurface && videoVisible){wl_surface_attach(videoSurface,nullptr,0,0);wl_surface_commit(videoSurface);videoVisible=false;}
}
WaylandGLWindow::~WaylandGLWindow() {
    std::lock_guard guard(mutex);
    std::lock_guard connectionGuard(connectionMutex);
    if(window)wl_egl_window_destroy(window);
    if(videoRole)wl_subsurface_destroy(videoRole);
    if(videoSurface)destroySurface(videoSurface);
    if(role)wl_subsurface_destroy(role);
    if(surface)destroySurface(surface);
    if(display.display)flush();
}
WaylandUIWindow::~WaylandUIWindow() {
    std::lock_guard guard(mutex);
    std::lock_guard connectionGuard(connectionMutex);
    if(window)wl_egl_window_destroy(window);
    auto *owner=windowFor(parent);
    if(owner && owner->uiDrawable.expired()){owner->gpuUI=false;owner->peerProducers.clear();}
}
std::shared_ptr<WaylandUIWindow> wayland_ui_create(int64_t parent,int width,int height,int scale) {
    std::lock_guard guard(connectionMutex);
    auto *owner=windowFor(parent);
    if(!owner || owner->closing || !owner->uiDrawable.expired() || width<=0 || height<=0 ||
       scale<1 || scale>8 || width>INT_MAX/scale || height>INT_MAX/scale || !validSize(width*scale,height*scale))return {};
    // The first GPU buffer, like the first shm buffer, follows the initial
    // xdg configure acknowledgement. EGL's private queue cannot dispatch ours.
    if(!owner->configured && (wl_display_roundtrip(display.display)<0 || !owner->configured))return {};
    auto drawable=std::make_shared<WaylandUIWindow>();drawable->parent=parent;
    drawable->window=wl_egl_window_create(owner->surface,width*scale,height*scale);
    if(!drawable->window)return {};
    drawable->width=width;drawable->height=height;drawable->scale=scale;
    owner->width=width;owner->height=height;owner->bufferScale=scale;
    // UI frames may contain the clear area through which the video child is
    // visible. Never assert an opaque region for that RGBA EGL parent.
    wl_surface_set_opaque_region(owner->surface,nullptr);
    owner->gpuUI=true;owner->dirty=false;owner->pixels.clear();owner->uiDrawable=drawable;
    owner->lastShm=nullptr;
    flush();return drawable;
}
void wayland_ui_remember_peer(const std::shared_ptr<WaylandUIWindow>& drawable,const std::shared_ptr<mine_gfx_peer_wake>& wake) {
    std::lock_guard guard(connectionMutex);
    auto *owner=windowFor(drawable->parent);
    if (!owner || owner->closing || owner->uiDrawable.lock()!=drawable) return;
    auto &producers=owner->peerProducers;
    for (auto it=producers.begin(); it!=producers.end();) {
        auto known=it->lock();
        if (known==wake) return;
        if (!known) it=producers.erase(it); else ++it;
    }
    producers.emplace_back(wake);
}
bool wayland_ui_has_focus(const std::shared_ptr<WaylandUIWindow>& drawable) {
    if (!drawable || !drawable->alive.load()) return false;
    std::lock_guard guard(connectionMutex);
    auto *owner = windowFor(drawable->parent);
    auto *focus = keyboardTarget();
    return owner && !owner->closing && !owner->contentEmpty && focus &&
           documentWindow(owner) == documentWindow(focus);
}
bool wayland_ui_update(const std::shared_ptr<WaylandUIWindow>& drawable,int width,int height,int scale) {
    if(!drawable || width<=0 || height<=0 || scale<1 || scale>8 || width>INT_MAX/scale ||
       height>INT_MAX/scale || !validSize(width*scale,height*scale))return false;
    std::lock_guard guard(drawable->mutex);std::lock_guard connectionGuard(connectionMutex);
    auto *owner=windowFor(drawable->parent);if(!drawable->alive || !owner || owner->closing)return false;
    const bool resize=width!=drawable->width || height!=drawable->height || scale!=drawable->scale;
    if(!resize && owner->width==width && owner->height==height && owner->bufferScale==scale)return true;
    if(resize) {
        wl_egl_window_resize(drawable->window,width*scale,height*scale,0,0);
        drawable->width=width;drawable->height=height;drawable->scale=scale;
    }
    owner->width=width;owner->height=height;owner->bufferScale=scale;
    return true;
}
bool wayland_ui_before_present(const std::shared_ptr<WaylandUIWindow>& drawable, uint64_t *serial,
                               std::shared_ptr<WaylandUISwapTrace> *trace) {
    if(!drawable || !serial)return false;
    std::lock_guard guard(connectionMutex);
    auto *owner=windowFor(drawable->parent);
    if(!drawable->alive || !owner || owner->closing || owner->uiDrawable.lock()!=drawable)return false;
    if (!validWindowGeometry(*owner, drawable->width, drawable->height))
        return false;
    if (owner->appliedScale != drawable->scale) {
        wl_surface_set_buffer_scale(owner->surface, drawable->scale);
        owner->appliedScale = drawable->scale;
    }
    applyWindowGeometry(*owner, drawable->width, drawable->height);
    if(!owner->spaceAssigned) {
        owner->creationSpace=active_workspace_token();
        owner->spaceAssigned=true;
    }
    *serial=owner->childStateSerial;
#ifdef MINE_HAVE_PRESENTATION_TIME
    if (trace && tracesUISwaps() && display.presentation && display.presentationClock >= 0) {
        auto swap = std::make_shared<WaylandUISwapTrace>();
        requestPresentation(owner->surface, owner, "egl-ui", swap);
        if (swap->id) *trace = std::move(swap);
    } else
        requestPresentation(owner->surface, owner, "egl-ui");
#else
    (void)trace;
#endif
    if(std::getenv("MINE_TRACE_GL_PARENT"))std::fprintf(stderr,"mine: GL parent snapshot window=%lld serial=%llu\n",(long long)drawable->parent,(unsigned long long)*serial);
    return true;
}
uint64_t wayland_ui_trace_now() {
    return host_nanoseconds(CLOCK_MONOTONIC_RAW);
}
void wayland_ui_record_swap(const std::shared_ptr<WaylandUISwapTrace> &trace, uint64_t begin,
                            uint64_t end, int fence, bool swapped) {
#ifdef MINE_HAVE_PRESENTATION_TIME
    if (fence >= 0) {
        // Arm kernel fence notification even if the fence is still pending.
        // The zero-timeout poll never waits for rendering on the AppKit thread.
        pollfd fd{fence, POLLIN, 0};
        poll(&fd, 1, 0);
    }
    std::lock_guard guard(connectionMutex);
    trace->swapBegin = begin;
    trace->swapEnd = end;
    trace->fence = fence;
    if (!swapped) trace->result = "swap-failed";
    logUISwap(*trace);
#else
    (void)trace;
    (void)begin;
    (void)end;
    (void)swapped;
    if (fence >= 0) close(fence);
#endif
}
bool wayland_ui_after_present(const std::shared_ptr<WaylandUIWindow>& drawable, uint64_t serial,
                              std::shared_ptr<WindowCaptureSource> *capture) {
    if(!drawable)return false;
    std::lock_guard guard(connectionMutex);
    auto *owner=windowFor(drawable->parent);
    if(!drawable->alive || !owner || owner->closing || owner->uiDrawable.lock()!=drawable)return false;
    // The swap that just completed used the drawable's current size.
    owner->presentedWidth=drawable->width;owner->presentedHeight=drawable->height;owner->contentEmpty=false;
    if (capture) *capture = owner->capture.lock();
    bool changed=release_pending_children(*owner,serial);
    return !changed || flush()==0;
}
void wayland_note_application_launch() { applicationLaunch.store(true); }
void wayland_request_presentation(wl_surface *surface, int64_t window, const char *route) {
#ifdef MINE_HAVE_PRESENTATION_TIME
    if (!surface) return;
    const bool videoTrace = tracesVideoPresentation();
    if (!videoTrace && !presentationDemand.load(std::memory_order_relaxed) && !tracesInputPresentation()) return;
    std::lock_guard guard(connectionMutex);
    requestPresentation(surface, windowFor(window), route, {}, videoTrace);
#else
    (void)surface;
    (void)window;
    (void)route;
#endif
}
int wayland_copy_display_presentation(uint32_t id, mine_display_presentation *out) {
#ifdef MINE_HAVE_PRESENTATION_TIME
    if (!out || !id) return -1;
    const uint64_t now = host_nanoseconds(CLOCK_MONOTONIC_RAW);
    presentationDemand.store(now + 250000000, std::memory_order_relaxed);
    std::lock_guard lock(presentationMutex);
    if (auto sample = presentationSamples.find(id); sample != presentationSamples.end()) {
        const auto &entry = sample->second;
        if (!entry.timing.host_time_ns || entry.timing.host_time_ns > now ||
            (!entry.fixed && now - entry.timing.host_time_ns > presentationPredictionLifetime))
            return -1;
        *out = entry.timing;
        return 0;
    }
#else
    (void)id;
    (void)out;
#endif
    return -1;
}
wl_display *wayland_display_for_adapter() {
    // Plain compute tools may inherit a desktop environment without using a display.
    if(!displayConnected.load()&&(!applicationLaunch.load()||(!std::getenv("WAYLAND_DISPLAY")&&!std::getenv("WAYLAND_SOCKET"))))
        return nullptr;
    std::lock_guard guard(connectionMutex);
    return connectDisplay()==0?display.display:nullptr;
}
wl_display *wayland_gl_display() {
    std::lock_guard guard(connectionMutex);
    return !connectDisplay() && display.subcompositor?display.display:nullptr;
}
std::shared_ptr<WaylandGLWindow> wayland_gl_create(int64_t parent,int x,int y,int width,int height,int scale,bool externalVideo) {
    std::lock_guard guard(connectionMutex);
    auto *owner=windowFor(parent);
    if(!owner || owner->closing || !display.subcompositor || width<=0 || height<=0 || scale<1 || scale>8 || width>INT_MAX/scale || height>INT_MAX/scale || !validSize(width*scale,height*scale))return {};
    auto child=std::make_shared<WaylandGLWindow>();child->parent=parent;
    child->surface=wl_compositor_create_surface(display.compositor);if(!child->surface)return {};
    child->role=wl_subcompositor_get_subsurface(display.subcompositor,child->surface,owner->surface);if(!child->role)return {};
    if(externalVideo) {
        child->videoSurface=wl_compositor_create_surface(display.compositor);
        if(child->videoSurface)child->videoRole=wl_subcompositor_get_subsurface(display.subcompositor,child->videoSurface,owner->surface);
        if(child->videoSurface && !child->videoRole){wl_surface_destroy(child->videoSurface);child->videoSurface=nullptr;}
    }
    // A new subsurface is synchronized by default. Keep GPU children hidden
    // until a complete parent UI buffer publishes their position and stacking.
    if(owner->gpuUI)child->pendingParentSerial=++owner->childStateSerial;
    else {wl_subsurface_set_desync(child->role);if(child->videoRole)wl_subsurface_set_desync(child->videoRole);}
    wl_subsurface_set_position(child->role,x,y);wl_subsurface_place_below(child->role,owner->surface);
    // Video occupies only the child rectangle. Place it above the parent so an
    // opaque chrome/EGL fill cannot cover decoded pixels in that hole.
    if(child->videoRole){wl_subsurface_set_position(child->videoRole,x,y);wl_subsurface_place_above(child->videoRole,owner->surface);}
    wl_region *input=wl_compositor_create_region(display.compositor);wl_surface_set_input_region(child->surface,input);if(child->videoSurface)wl_surface_set_input_region(child->videoSurface,input);wl_region_destroy(input);
    wl_region *opaque=wl_compositor_create_region(display.compositor);wl_region_add(opaque,0,0,width,height);wl_surface_set_opaque_region(child->surface,opaque);if(child->videoSurface)wl_surface_set_opaque_region(child->videoSurface,opaque);wl_region_destroy(opaque);
    wl_surface_set_buffer_scale(child->surface,scale);if(child->videoSurface)wl_surface_set_buffer_scale(child->videoSurface,scale);
    child->window=wl_egl_window_create(child->surface,width*scale,height*scale);if(!child->window)return {};
    child->x=x;child->y=y;child->width=width;child->height=height;child->scale=scale;
    std::erase_if(owner->glChildren,[](const auto &entry){return entry.expired();});owner->glChildren.push_back(child);
    endWindowCapture(*owner);
    // An acknowledged resize must be paired with the new UI buffer. Committing
    // the old parent here lets a child update consume that configure first.
    // GPU parents apply child state on their UI EGL swap; shm parents still
    // need this commit to publish the new subsurface.
    if(!owner->gpuUI)wl_surface_commit(owner->surface);
    flush();return child;
}
bool wayland_gl_update(const std::shared_ptr<WaylandGLWindow>& child,int x,int y,int width,int height,int scale) {
    if(!child || width<=0 || height<=0 || scale<1 || scale>8 || width>INT_MAX/scale || height>INT_MAX/scale || !validSize(width*scale,height*scale))return false;
    std::lock_guard childGuard(child->mutex);std::lock_guard guard(connectionMutex);
    auto *owner=windowFor(child->parent);if(!child->alive || !owner || owner->closing)return false;
    bool position=child->x!=x || child->y!=y;
    bool size=child->width!=width || child->height!=height || child->scale!=scale;
    if(position){wl_subsurface_set_position(child->role,x,y);if(child->videoRole){wl_subsurface_set_position(child->videoRole,x,y);wl_subsurface_place_above(child->videoRole,owner->surface);}}
    if(size) {
        // The old EGL buffer retains its old dimensions until another swap.
        // Publish its removal with the resized parent, unless a fresh child
        // buffer replaces this cached null state before that parent commit.
        if(!child->pendingParentSerial){wl_subsurface_set_sync(child->role);if(child->videoRole)wl_subsurface_set_sync(child->videoRole);}
        child->hideVideo();
        if(child->videoRole)wl_subsurface_place_above(child->videoRole,owner->surface);
        child->pendingParentSerial=++owner->childStateSerial;
        wl_surface_attach(child->surface,nullptr,0,0);wl_surface_commit(child->surface);
        if(child->videoSurface)wl_surface_set_buffer_scale(child->videoSurface,scale);
        wl_surface_set_buffer_scale(child->surface,scale);wl_egl_window_resize(child->window,width*scale,height*scale,0,0);
        wl_region *opaque=wl_compositor_create_region(display.compositor);wl_region_add(opaque,0,0,width,height);wl_surface_set_opaque_region(child->surface,opaque);if(child->videoSurface)wl_surface_set_opaque_region(child->videoSurface,opaque);wl_region_destroy(opaque);
    }
    child->x=x;child->y=y;child->width=width;child->height=height;child->scale=scale;
    if(position || size){
        if(child->pendingParentSerial && !size)child->pendingParentSerial=++owner->childStateSerial;
        // Keep GPU parent state and its resized buffer in the same UI commit.
        if(!owner->gpuUI)wl_surface_commit(owner->surface);
        flush();
    }return true;
}
uint32_t wayland_window_output(int64_t id) { return windowOutput(id); }
uintptr_t window_symbol(const std::string &symbol) {
#define ENTRY(name, fn)                                                                            \
    if (symbol == "_mine_host_window_" #name)                                                      \
    return reinterpret_cast<uintptr_t>(&fn)
    ENTRY(keyboard_snapshot,keyboardSnapshot);
    ENTRY(open, openWindow);
    ENTRY(popup_open, openPopup);
    ENTRY(child_open, openChild);
    ENTRY(child_place, placeChild);
    ENTRY(sheet_open, openSheet);
    ENTRY(sheet_place, placeSheet);
    ENTRY(sheet_size_matches, sheetSizeMatches);
    ENTRY(close, closeWindow);
    ENTRY(cursor, setCursor);
    ENTRY(cursor_image, setCursorImage);
    ENTRY(pointer_associate, associatePointer);
    ENTRY(pointer_focused_window, focusedPointerWindow);
    ENTRY(pointer_warp, warpPointer);
    ENTRY(pointer_delta, pointerDelta);
    ENTRY(key_is_pressed, keyIsPressed);
    ENTRY(haptic_feedback, hapticFeedback);
    ENTRY(output, windowOutput);
    ENTRY(backing_scale, windowBackingScale);
    ENTRY(fullscreen_state, fullscreenState);
    ENTRY(on_active_space, onActiveSpace);
    ENTRY(begin_move, beginMove);
    ENTRY(set_fullscreen, setFullscreen);
    ENTRY(minimize,minimize);
    ENTRY(set_maximized,setMaximized);
    ENTRY(maximized_state,maximizedState);
    ENTRY(set_size_limits, setSizeLimits);
    ENTRY(set_opaque, setOpaque);
    ENTRY(set_ignores_mouse, setIgnoresMouse);
    ENTRY(set_activation_token,setActivationToken);
    ENTRY(activate,activate);
    ENTRY(title, setTitle);
    ENTRY(parent, setParent);
    ENTRY(present, present);
    ENTRY(present_scaled,presentScaled);
    ENTRY(display_fd, displayFD);
    ENTRY(read, readEvents);
    ENTRY(next, nextEvent);
    ENTRY(trace_input, traceInput);
#undef ENTRY
    return 0;
}

#ifdef __OHOS__
int wayland_visit_displays(mine_display_visitor visitor, void *context) {
    if (!visitor) return -1;
    std::vector<mine_display_info> outputs;
    {
        std::lock_guard guard(connectionMutex);
        if (connectDisplay() || wl_display_roundtrip(display.display) < 0) return -1;
        for (const auto &[native, output] : display.outputs) {
            if (output.modeWidth <= 0 || output.modeHeight <= 0) continue;
            mine_display_info info{};
            info.id = output.id;
            info.scale = std::max(1, output.scale);
            info.width = output.modeWidth / info.scale;
            info.height = output.modeHeight / info.scale;
            info.refresh_millihz = output.refresh;
            std::snprintf(info.name, sizeof(info.name), "HarmonyOS");
            outputs.push_back(info);
        }
    }
    for (const auto &output : outputs) visitor(&output, context);
    return 0;
}

static std::optional<DisplayUuid> harmonyDisplayUuid(uint32_t id) {
    return displayUuidForName("mine:harmony-wayland-output:registry:" + std::to_string(id));
}

int wayland_copy_display_uuid(uint32_t id, uint8_t *bytes) {
    if (!bytes) return -1;
    struct Query { uint32_t id; uint8_t *bytes; bool found; } query{id, bytes, false};
    const int status = wayland_visit_displays([](const mine_display_info *output, void *context) {
        auto &query = *static_cast<Query *>(context);
        if (query.found || (query.id && query.id != output->id)) return;
        const auto uuid = harmonyDisplayUuid(output->id);
        if (!uuid) return;
        std::memcpy(query.bytes, uuid->data(), uuid->size());
        query.found = true;
    }, &query);
    return status == 0 && query.found ? 0 : -1;
}

uint32_t wayland_find_display_uuid(const uint8_t *bytes) {
    if (!bytes) return 0;
    struct Query { const uint8_t *bytes; uint32_t id; } query{bytes, 0};
    const int status = wayland_visit_displays([](const mine_display_info *output, void *context) {
        auto &query = *static_cast<Query *>(context);
        const auto uuid = harmonyDisplayUuid(output->id);
        if (uuid && std::equal(uuid->begin(), uuid->end(), query.bytes)) query.id = output->id;
    }, &query);
    return status == 0 ? query.id : 0;
}

int wayland_display_mode(uint32_t id, mine_display_mode_info *out) {
    if (!out || !id) return -1;
    const auto size = out->struct_size;
    if (size != sizeof(*out) && size != MINE_DISPLAY_MODE_INFO_V1_SIZE) return -1;
    std::lock_guard guard(connectionMutex);
    if (connectDisplay() || wl_display_roundtrip(display.display) < 0) return -1;
    for (const auto &[native, output] : display.outputs) {
        if (output.id != id || output.modeWidth <= 0 || output.modeHeight <= 0) continue;
        mine_display_mode_info mode{};
        mode.struct_size = size;
        mode.id = id;
        mode.pixel_width = output.modeWidth;
        mode.pixel_height = output.modeHeight;
        mode.refresh_millihz = output.refresh;
        std::memcpy(out, &mode, size);
        return 0;
    }
    return -1;
}

bool display_registry_lookup(uint32_t id, mine_iokit_display_info &out, std::filesystem::path &connector) {
    mine_display_mode_info mode{};
    mode.struct_size = sizeof(mode);
    if (wayland_display_mode(id, &mode)) return false;
    connector.clear();
    out = {};
    out.id = mode.id;
    out.pixel_width = mode.pixel_width;
    out.pixel_height = mode.pixel_height;
    out.refresh_millihz = mode.refresh_millihz;
    std::snprintf(out.name, sizeof(out.name), "HarmonyOS");
    return true;
}

int wayland_visit_display_timings(uint32_t id, mine_display_timing_visitor visitor, void *context) {
    if (!visitor) return -1;
    mine_display_mode_info mode{};
    mode.struct_size = sizeof(mode);
    if (wayland_display_mode(id, &mode)) return -1;
    mine_display_timing timing{};
    timing.pixel_width = timing.logical_width = mode.pixel_width;
    timing.pixel_height = timing.logical_height = mode.pixel_height;
    timing.refresh_millihz = mode.refresh_millihz;
    timing.current = 1;
    visitor(&timing, context);
    return 0;
}
#endif
} // namespace mine
