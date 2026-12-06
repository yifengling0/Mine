#pragma once

#include <cstdint>
#include <memory>
#include <string>
#include <vector>


enum class GuestWindowAction : int32_t { Frame = 1, Minimize, ToggleSize, LastWindowClosed, DesktopReady, Rehosted };

struct GuestWindowEvent {
    GuestWindowAction action;
    int32_t width = 0;
    int32_t height = 0;
    uint64_t surface = 0;
};

struct FullscreenWindow {
    uint64_t token;
    std::string appId;
};

enum class WaylandControl : uint8_t {
    Input, Stop, ToggleMaximized, SetMaximized, SetRestored, Scroll, ResizeViewport, SuspendOutput, ResumeOutput,
    RefreshOutput, ReleaseInput, DetachWindow, ReturnWindow, ActivateApplication, ToggleFullscreen
};

inline constexpr int32_t WaylandFrameLimit = 4096;

struct WaylandInputEvent {
    double x;
    double y;
    double width;
    double height;
    double scrollX;
    double scrollY;
    // Positive Linux input button code for press, negative for release, zero for motion.
    int32_t code;
    bool keyboard;
    bool wheel;
    bool scrollEnd;
    WaylandControl control;
    uint32_t queuedMs;
    uint64_t detachedSurface = 0;
    uint64_t windowToken = 0;
};

// Owns the display and its socket inside the session's private directory.
class WaylandProbe {
public:
    WaylandProbe(const char *socket, int report, int frameFd, int inputFd, const char *keymap,
                 int frameReady = -1, bool desktop = false, uint64_t surfaceId = 0, bool forceCpu = false,
                 bool traceChildPixels = false, bool observeColorBars = false);
    ~WaylandProbe();
    explicit operator bool() const;
    // Takes ownership of fd on success.
    bool ConnectClient(int fd);
    void Dispatch();
    int EventFd() const;
    uint64_t SubmittedFrames() const;
    void WaitForEvents(int timeoutMs) const;
    bool HasFrame() const;
    bool HasColorBars() const;
    bool StopRequested() const;
    std::string ActiveApplication() const;
    std::vector<FullscreenWindow> FullscreenWindows() const;

private:
    struct State;
    std::unique_ptr<State> state_;
};

struct WaylandFrameTiming {
    uint64_t readyNs;
    uint64_t submitNs;
    uint64_t publishUs;
    uint64_t queueUs;
    uint64_t submitUs;
    uint64_t fenceUs;
};

class WaylandFramePresenter {
public:
    WaylandFramePresenter();
    ~WaylandFramePresenter();
    const char *Present(int frameFd, uint64_t surfaceId, uint64_t &sequence, WaylandFrameTiming *timing);

private:
    struct State;
    std::unique_ptr<State> state_;
};
