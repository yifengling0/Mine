// SPDX-License-Identifier: MIT
#pragma once
#include <array>
#include <cstddef>
#include <csignal>
#include <cstdint>
#include <string>
namespace mine {
// Darwin x86_64 struct sigaction is 16 bytes: a handler union, a 32-bit mask
// and 32-bit flags. A plain handler and the SA_SIGINFO form share the union,
// so this one layout carries both; `flags` decides how the pointer is called.
struct GuestSignalAction {
    void (*handler)(int);
    uint32_t mask;
    int flags;
};
static_assert(sizeof(GuestSignalAction) == 16);
struct GuestSignalInfo {
    int signo, errno_detail, code;
    int pid;
    unsigned int uid;
    int status;
    void *addr;
    union { int integer; void *pointer; } value;
    long band;
    unsigned long pad[7];
};
static_assert(sizeof(GuestSignalInfo) == 104);
using GuestSignalCapture = void (*)(int, siginfo_t *, void *);
// Darwin stack_t: spill pointer, byte size, flags (Linux orders flags second).
struct GuestAltStack {
    void *sp;
    uint64_t size;
    int32_t flags;
    int32_t reserved;
};
static_assert(sizeof(GuestAltStack) == 24);
struct Arm64SignalContext {
    struct { uint64_t fault; uint32_t syndrome, exception; } es;
    struct {
        std::array<uint64_t, 29> x;
        uint64_t fp, lr, sp, pc;
        uint32_t cpsr, pad;
    } ss;
    struct alignas(16) {
        std::array<std::array<uint64_t, 2>, 32> v;
        uint32_t fpsr, fpcr;
    } ns;
};
static_assert(sizeof(Arm64SignalContext) == 816);
static_assert(offsetof(Arm64SignalContext, ss) == 16 && offsetof(Arm64SignalContext, ns) == 288);
int initialize_guest_signals();
int native_signal_number(int);
// A different process may use ptrace, SUD or native Linux: wire canonical signals.
int canonical_signal_number(int);
int guest_signal_number(int);
sigset_t native_signal_set(uint32_t);
// The optional capture receives native siginfo for deferred guest delivery.
int translated_signal_action(int, const GuestSignalAction *, GuestSignalAction *,
                             void (*delivery)(int), GuestSignalCapture = nullptr);
void guest_signal_info(int, const siginfo_t *, GuestSignalInfo &);
int guest_signal_mask(int, const uint32_t *, uint32_t *);
int guest_signal_suspend(const uint32_t *);
int guest_signal_pending(uint32_t *);
int guest_signal_wait(uint32_t mask, int *received, int cancelFd = -1);
int guest_signal_kill(int, int);
// Private guest ABI used by src/system/signals.c.
int host_signal_altstack(const GuestAltStack *, GuestAltStack *);
uintptr_t signal_symbol(const std::string &);
} // namespace mine
