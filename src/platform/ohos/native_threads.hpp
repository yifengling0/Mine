// SPDX-License-Identifier: MIT
#pragma once
#include <cstdint>
#include <memory>
#include <optional>
#include <string>
#include <string_view>
#include <utility>
#include <vector>

namespace mine {
struct Image;

namespace ohos {
struct GuestTrap {
    uintptr_t pc;
    uint32_t instruction;
    std::string unavailable;
};
struct GuestThreadSample {
    int tid;
    uintptr_t pc, lr;
};
using GuestTraps = std::vector<GuestTrap>;
using GuestFailure = void (*)(int, std::string_view);
void patchGuestTraps(Image &, GuestTraps &);
uintptr_t patchUnavailableImport(Image &, uint64_t stub, std::string_view name, GuestTraps &);
std::optional<uintptr_t> nativeThreadExport(std::string_view);
int waitGuestSocket(int fd, short events);

class GuestThreads {
public:
    GuestThreads(GuestTraps, int control, GuestFailure, bool sampleThreads = false);
    ~GuestThreads();
    void addTraps(GuestTraps);
    void removeTraps(const Image &);
    std::vector<GuestThreadSample> sample();
    static bool cancellationPending();
    static void *threadIdentity();
    static bool hostPortValid(uint32_t port);
    static int attachPortWatch(uint32_t port);
    static int portType(uint32_t port, uint32_t *type);
    static int portRefs(uint32_t port, unsigned right, uint32_t *refs);
    static int portObjectType(uint32_t port, uint32_t *type);
    static int dropPort(uint32_t port);
    static int modifyPortRefs(uint32_t port, unsigned right, int32_t delta);
    static int specialPort(uint32_t task, int kind, uint32_t *port);

private:
    struct State;
    std::unique_ptr<State> state;
    friend std::optional<uintptr_t> nativeThreadExport(std::string_view);
    friend int waitGuestSocket(int, short);
};
} // namespace ohos
} // namespace mine
