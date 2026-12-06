// SPDX-License-Identifier: MIT
#pragma once
#include <array>
#include <csignal>

namespace mine {
// Linux reserves a 64-bit signal namespace. The two higher realtime signals
// are already reserved by Mine for native thread sampling and cancellation.
inline constexpr int darwin_info_carrier = 62;
inline constexpr int darwin_info_signal = 29;
inline constexpr std::array<int, 32> darwin_signal_map = {
    0,       SIGHUP,  SIGINT,    SIGQUIT, SIGILL,   SIGTRAP, SIGABRT, -1,
    SIGFPE,  SIGKILL, SIGBUS,    SIGSEGV, SIGSYS,   SIGPIPE, SIGALRM, SIGTERM,
    SIGURG,  SIGSTOP, SIGTSTP,   SIGCONT, SIGCHLD,  SIGTTIN, SIGTTOU, SIGIO,
    SIGXCPU, SIGXFSZ, SIGVTALRM, SIGPROF, SIGWINCH, darwin_info_carrier, SIGUSR1, SIGUSR2};
}
