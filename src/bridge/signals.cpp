// SPDX-License-Identifier: MIT
// Darwin signal translation. Guest `struct sigaction` carries a handler union
// plus 32-bit mask/flags. Every guest handler is installed behind one
// async-signal-safe trampoline so the guest can receive either the plain
// one-argument form or the real three-argument SA_SIGINFO form with a Darwin
// siginfo_t and ucontext_t built from the kernel's actual frame.
#include "signals.hpp"
#include "darwin_signal_abi.hpp"
#include "darwin_errno.hpp"
#if !defined(__OHOS__)
#include "../launcher/syscall_dispatch.hpp"
#include "../system/threads.hpp"
#endif
#include <algorithm>
#include <array>
#include <atomic>
#include <cerrno>
#include <cstring>
#include <mutex>
#include <pthread.h>
#include <poll.h>
#include <sys/signalfd.h>
#include <ucontext.h>
#include <unistd.h>
namespace mine {
extern thread_local int guest_errno;
namespace {
constexpr auto &signal_map = darwin_signal_map;
using Handler = void (*)(int);
using InfoHandler = void (*)(int, void *, void *);
std::array<std::atomic<Handler>, 32> handlers{};
// Darwin flags exactly as the guest registered them; the host flags differ
// because SUD and the arena add their own carrier semantics.
std::array<std::atomic<int>, 32> registered_flags{};
static_assert(std::atomic<Handler>::is_always_lock_free);
std::mutex actions_mutex;
int fail(int code = errno) {
    guest_errno = darwin_errno(code);
    return -1;
}
uint32_t guest_set(const sigset_t &native) {
    uint32_t mask = 0;
    for (int i = 1; i < 32; ++i)
        if (native_signal_number(i) > 0 && sigismember(&native, native_signal_number(i)) == 1)
            mask |= uint32_t(1) << (i - 1);
    return mask;
}
void invoke_handler(int native) {
    int saved = errno;
    int guest = guest_signal_number(native);
    if (guest > 0 && guest < 32) {
        Handler function = handlers[guest].load(std::memory_order_acquire);
        if (reinterpret_cast<uintptr_t>(function) > 1)
            function(guest);
    }
    errno = saved;
}
// ---- Darwin frame layouts (verified against the Apple SDK headers) ----
// Field names are local: only the byte offsets are ABI, and glibc already
// defines si_* as macros for its own siginfo layout.
static_assert(offsetof(GuestSignalInfo, code) == 8);
static_assert(offsetof(GuestSignalInfo, pid) == 12);
static_assert(offsetof(GuestSignalInfo, addr) == 24);
static_assert(offsetof(GuestSignalInfo, value) == 32);
static_assert(offsetof(GuestSignalInfo, band) == 40);
struct DarwinStack {
    void *ss_sp;
    uint64_t ss_size;
    int32_t ss_flags;
    int32_t reserved;
};
static_assert(sizeof(DarwinStack) == 24);
#if !defined(__OHOS__)
struct DarwinThreadState64 {
    uint64_t rax, rbx, rcx, rdx, rdi, rsi, rbp, rsp;
    uint64_t r8, r9, r10, r11, r12, r13, r14, r15;
    uint64_t rip, rflags, cs, fs, gs;
};
static_assert(sizeof(DarwinThreadState64) == 168);
struct DarwinExceptionState64 {
    uint16_t trapno, cpu;
    uint32_t err;
    uint64_t faultvaddr;
};
static_assert(sizeof(DarwinExceptionState64) == 16);
struct DarwinFloatState64 {
    int32_t reserved[2];
    uint16_t fcw, fsw;
    uint8_t ftw, rsrv1;
    uint16_t fop;
    uint32_t ip;
    uint16_t cs, rsrv2;
    uint32_t dp;
    uint16_t ds, rsrv3;
    uint32_t mxcsr, mxcsrmask;
    uint8_t st[8][16];
    uint8_t xmm[16][16];
    uint8_t rsrv4[6 * 16];
    int32_t reserved1;
};
static_assert(sizeof(DarwinFloatState64) == 524);
static_assert(offsetof(DarwinFloatState64, ftw) == 12 && offsetof(DarwinFloatState64, fop) == 14);
static_assert(offsetof(DarwinFloatState64, ip) == 16 && offsetof(DarwinFloatState64, dp) == 24);
struct DarwinMContext64 {
    DarwinExceptionState64 es;
    DarwinThreadState64 ss;
    DarwinFloatState64 fs;
    uint32_t pad;
};
static_assert(sizeof(DarwinMContext64) == 712);
static_assert(offsetof(DarwinMContext64, ss) == 16);
static_assert(offsetof(DarwinMContext64, fs) == 184);
struct DarwinAvxMContext64 {
    DarwinMContext64 legacy;
    // The first four bytes of the 64-byte reserved field are legacy padding.
    uint8_t reserved[60];
    std::array<uint8_t, 256> ymmHigh;
};
static_assert(sizeof(DarwinAvxMContext64) == 1032 && offsetof(DarwinAvxMContext64, ymmHigh) == 772);

constexpr uint64_t xstate_avx = 1u << 2;
constexpr size_t linux_xsave_header = sizeof(_libc_fpstate);
constexpr size_t linux_ymm_high = linux_xsave_header + sizeof(_xsave_hdr);
static_assert(linux_xsave_header == 512 && linux_ymm_high == 576);
uint8_t *native_avx_frame(ucontext_t *frame) {
    if (!frame || !frame->uc_mcontext.fpregs) return nullptr;
    auto *bytes = reinterpret_cast<uint8_t *>(frame->uc_mcontext.fpregs);
    _fpx_sw_bytes software;
    std::memcpy(&software, bytes + linux_xsave_header - sizeof software, sizeof software);
    if (software.magic1 != FP_XSTATE_MAGIC1 || !(software.xstate_bv & xstate_avx) ||
        software.xstate_size < linux_ymm_high + sizeof(DarwinAvxMContext64::ymmHigh) ||
        software.extended_size < uint64_t(software.xstate_size) + sizeof(uint32_t))
        return nullptr;
    uint64_t compacted;
    uint32_t endMagic;
    std::memcpy(&compacted, bytes + linux_xsave_header + sizeof(uint64_t), sizeof compacted);
    std::memcpy(&endMagic, bytes + software.xstate_size, sizeof endMagic);
    return !compacted && endMagic == FP_XSTATE_MAGIC2 ? bytes : nullptr;
}
#endif
struct DarwinUContext {
    int32_t uc_onstack;
    uint32_t uc_sigmask;
    DarwinStack uc_stack;
    DarwinUContext *uc_link;
    uint64_t uc_mcsize;
    void *uc_mcontext;
};
static_assert(sizeof(DarwinUContext) == 56);
static_assert(offsetof(DarwinUContext, uc_stack) == 8);
static_assert(offsetof(DarwinUContext, uc_mcsize) == 40);
static_assert(offsetof(DarwinUContext, uc_mcontext) == 48);

int darwin_code(int native, int code) {
    if (native == SIGILL) {
        switch (code) {
        case ILL_ILLOPN: return 4;
        case ILL_ILLADR: return 5;
        case ILL_ILLTRP: return 2;
        case ILL_PRVOPC: return 3;
        default: break;
        }
    } else if (native == SIGFPE) {
        switch (code) {
        case FPE_INTDIV: return 7;
        case FPE_INTOVF: return 8;
        case FPE_FLTDIV: return 1;
        case FPE_FLTOVF: return 2;
        case FPE_FLTUND: return 3;
        case FPE_FLTRES: return 4;
        case FPE_FLTINV: return 5;
        case FPE_FLTSUB: return 6;
        default: break;
        }
    }
    switch (code) {
    case SI_USER:
    case SI_TKILL:
        return 0x10001;
    case SI_QUEUE:
        return 0x10002;
    case SI_TIMER:
        return 0x10003;
    case SI_ASYNCIO:
        return 0x10004;
    case SI_MESGQ:
        return 0x10005;
    default:
        return code > 0 ? code : 0x10001;
    }
}
void build_siginfo(int native, const siginfo_t *source, GuestSignalInfo &out) {
    std::memset(&out, 0, sizeof out);
    out.signo = guest_signal_number(native);
    const int code = source ? source->si_code : SI_USER;
    out.errno_detail = source ? source->si_errno : 0;
    out.code = darwin_code(native, code);
    if (!source)
        return;
    if (code > 0) {
        if (native == SIGCHLD) {
            out.pid = source->si_pid;
            out.uid = source->si_uid;
            out.status = code == CLD_EXITED ? source->si_status : guest_signal_number(source->si_status);
        } else if (native == SIGSEGV || native == SIGBUS || native == SIGILL || native == SIGFPE || native == SIGTRAP) {
            out.addr = source->si_addr;
        } else if (native == SIGPOLL) {
            out.band = source->si_band;
        }
        return;
    }
    switch (code) {
    case SI_USER:
    case SI_TKILL:
        out.pid = source->si_pid;
        out.uid = source->si_uid;
        break;
    case SI_QUEUE:
    case SI_TIMER:
    case SI_ASYNCIO:
    case SI_MESGQ:
        out.pid = source->si_pid;
        out.uid = source->si_uid;
        out.value.pointer = source->si_value.sival_ptr;
        break;
    default:
        break;
    }
}
#if !defined(__OHOS__)
void build_mcontext(const ucontext_t *frame, DarwinMContext64 &out) {
    if (!frame)
        return;
    const greg_t *r = frame->uc_mcontext.gregs;
    DarwinThreadState64 &ss = out.ss;
    ss.rax = uint64_t(r[REG_RAX]);
    ss.rbx = uint64_t(r[REG_RBX]);
    ss.rcx = uint64_t(r[REG_RCX]);
    ss.rdx = uint64_t(r[REG_RDX]);
    ss.rdi = uint64_t(r[REG_RDI]);
    ss.rsi = uint64_t(r[REG_RSI]);
    ss.rbp = uint64_t(r[REG_RBP]);
    ss.rsp = uint64_t(r[REG_RSP]);
    ss.r8 = uint64_t(r[REG_R8]);
    ss.r9 = uint64_t(r[REG_R9]);
    ss.r10 = uint64_t(r[REG_R10]);
    ss.r11 = uint64_t(r[REG_R11]);
    ss.r12 = uint64_t(r[REG_R12]);
    ss.r13 = uint64_t(r[REG_R13]);
    ss.r14 = uint64_t(r[REG_R14]);
    ss.r15 = uint64_t(r[REG_R15]);
    ss.rip = uint64_t(r[REG_RIP]);
    ss.rflags = uint64_t(r[REG_EFL]);
    const uint64_t selectors = uint64_t(r[REG_CSGSFS]);
    ss.cs = selectors & 0xffff;
    ss.gs = (selectors >> 16) & 0xffff;
    ss.fs = (selectors >> 32) & 0xffff;
    out.es.trapno = uint16_t(r[REG_TRAPNO]);
    out.es.err = uint32_t(r[REG_ERR]);
    out.es.faultvaddr = uint64_t(r[REG_CR2]);
    const _libc_fpstate *fp = frame->uc_mcontext.fpregs;
    if (!fp)
        return;
    DarwinFloatState64 &fs = out.fs;
    fs.fcw = fp->cwd;
    fs.fsw = fp->swd;
    fs.ftw = uint8_t(fp->ftw);
    fs.fop = fp->fop;
    fs.ip = uint32_t(fp->rip);
    fs.dp = uint32_t(fp->rdp);
    fs.mxcsr = fp->mxcsr;
    fs.mxcsrmask = fp->mxcr_mask;
    std::memcpy(fs.st, fp->_st, sizeof fs.st);
    std::memcpy(fs.xmm, fp->_xmm, sizeof fs.xmm);
}
// Copy the writable Darwin register state into the frame the kernel restores.
void apply_mcontext(const DarwinMContext64 &in, ucontext_t *frame) {
    if (!frame)
        return;
    greg_t *r = frame->uc_mcontext.gregs;
    const DarwinThreadState64 &ss = in.ss;
    r[REG_RAX] = greg_t(ss.rax);
    r[REG_RBX] = greg_t(ss.rbx);
    r[REG_RCX] = greg_t(ss.rcx);
    r[REG_RDX] = greg_t(ss.rdx);
    r[REG_RDI] = greg_t(ss.rdi);
    r[REG_RSI] = greg_t(ss.rsi);
    r[REG_RBP] = greg_t(ss.rbp);
    r[REG_RSP] = greg_t(ss.rsp);
    r[REG_R8] = greg_t(ss.r8);
    r[REG_R9] = greg_t(ss.r9);
    r[REG_R10] = greg_t(ss.r10);
    r[REG_R11] = greg_t(ss.r11);
    r[REG_R12] = greg_t(ss.r12);
    r[REG_R13] = greg_t(ss.r13);
    r[REG_R14] = greg_t(ss.r14);
    r[REG_R15] = greg_t(ss.r15);
    r[REG_RIP] = greg_t(ss.rip);
    r[REG_EFL] = greg_t(ss.rflags);
    _libc_fpstate *fp = frame->uc_mcontext.fpregs;
    if (!fp)
        return;
    const DarwinFloatState64 &fs = in.fs;
    fp->cwd = fs.fcw;
    fp->swd = fs.fsw;
    fp->ftw = (fp->ftw & 0xff00u) | fs.ftw;
    fp->fop = (fp->fop & 0xf800u) | (fs.fop & 0x07ffu);
    // Darwin's legacy layout carries only the low words of these pointers.
    constexpr uint64_t high = 0xffffffff00000000ULL;
    fp->rip = (fp->rip & high) | fs.ip;
    fp->rdp = (fp->rdp & high) | fs.dp;
    fp->mxcsr = fs.mxcsr & (fp->mxcr_mask ? fp->mxcr_mask : 0xffbfu);
    for (size_t i = 0; i < 8; ++i)
        std::memcpy(&fp->_st[i], fs.st[i], 10); // Leave the six reserved bytes intact.
    std::memcpy(fp->_xmm, fs.xmm, sizeof fs.xmm);
}
// Installed as a SA_SIGINFO host handler for every guest `sigaction` handler.
// Runs in kernel signal context: no allocation, no locks, only atomics.
void guest_action(int native, siginfo_t *info, void *context) {
    int saved = errno;
    const int guest = guest_signal_number(native);
    if (guest <= 0 || guest >= 32) {
        errno = saved;
        return;
    }
    Handler entry = handlers[guest].load(std::memory_order_acquire);
    if (reinterpret_cast<uintptr_t>(entry) <= 1) {
        errno = saved;
        return;
    }
    const int flags = registered_flags[guest].load(std::memory_order_relaxed);
    if (!(flags & 0x40)) {
        entry(guest);
        errno = saved;
        return;
    }
    auto *frame = static_cast<ucontext_t *>(context);
    GuestSignalInfo darwin_info;
    build_siginfo(native, info, darwin_info);
    DarwinAvxMContext64 mcontext{};
    build_mcontext(frame, mcontext.legacy);
    uint8_t *nativeAvx = native_avx_frame(frame);
    uint64_t activeFeatures = 0;
    if (nativeAvx) {
        std::memcpy(&activeFeatures, nativeAvx + linux_xsave_header, sizeof activeFeatures);
        if (activeFeatures & xstate_avx)
            std::memcpy(mcontext.ymmHigh.data(), nativeAvx + linux_ymm_high, mcontext.ymmHigh.size());
    }
    DarwinUContext darwin_context{};
    if (frame) {
        darwin_context.uc_onstack = (frame->uc_stack.ss_flags & SS_ONSTACK) ? 1 : 0;
        darwin_context.uc_sigmask = guest_set(frame->uc_sigmask);
        darwin_context.uc_stack.ss_sp = frame->uc_stack.ss_sp;
        darwin_context.uc_stack.ss_size = frame->uc_stack.ss_size;
        darwin_context.uc_stack.ss_flags =
            (frame->uc_stack.ss_flags & SS_ONSTACK ? 0x0001 : 0) |
            (frame->uc_stack.ss_flags & SS_DISABLE ? 0x0004 : 0);
    }
    darwin_context.uc_link = nullptr;
    darwin_context.uc_mcsize = nativeAvx ? sizeof mcontext : sizeof mcontext.legacy;
    darwin_context.uc_mcontext = &mcontext.legacy;
    const uint32_t previousMask = darwin_context.uc_sigmask;
    reinterpret_cast<InfoHandler>(entry)(guest, &darwin_info, &darwin_context);
    apply_mcontext(mcontext.legacy, frame);
    if (nativeAvx && ((activeFeatures & xstate_avx) ||
                      std::any_of(mcontext.ymmHigh.begin(), mcontext.ymmHigh.end(), [](uint8_t byte) { return byte != 0; }))) {
        std::memcpy(nativeAvx + linux_ymm_high, mcontext.ymmHigh.data(), mcontext.ymmHigh.size());
        activeFeatures |= xstate_avx;
        std::memcpy(nativeAvx + linux_xsave_header, &activeFeatures, sizeof activeFeatures);
    }
    if (frame && previousMask != darwin_context.uc_sigmask) {
        // The SUD signal trampoline already projects its carrier mask here.
        // Preserve Linux-only bits that have no representation in the guest.
        const uint32_t changed = previousMask ^ darwin_context.uc_sigmask;
        for (int i = 1; i < 32; ++i) {
            const uint32_t bit = uint32_t(1) << (i - 1);
            if (!(changed & bit)) continue;
            const int signal = native_signal_number(i);
            if (signal <= 0 || signal == SIGKILL || signal == SIGSTOP) continue;
            if (darwin_context.uc_sigmask & bit)
                sigaddset(&frame->uc_sigmask, signal);
            else
                sigdelset(&frame->uc_sigmask, signal);
        }
    }
    errno = saved;
}
#else
fpsimd_context *find_fpsimd(mcontext_t &native) {
    auto *cursor = reinterpret_cast<unsigned char *>(native.__reserved);
    const auto *end = cursor + sizeof(native.__reserved);
    while (size_t(end - cursor) >= sizeof(_aarch64_ctx)) {
        auto *header = reinterpret_cast<_aarch64_ctx *>(cursor);
        if (header->size < 16 || (header->size & 15) || header->size > size_t(end - cursor)) break;
        if (header->magic == FPSIMD_MAGIC && header->size >= sizeof(fpsimd_context))
            return reinterpret_cast<fpsimd_context *>(header);
        cursor += header->size;
    }
    return nullptr;
}

void guest_action(int native, siginfo_t *info, void *context) {
    const int saved = errno;
    const int guest = guest_signal_number(native);
    if (guest <= 0 || guest >= 32) return;
    const auto entry = handlers[guest].load(std::memory_order_acquire);
    if (reinterpret_cast<uintptr_t>(entry) <= 1) return;
    if (!(registered_flags[guest].load(std::memory_order_relaxed) & 0x40)) {
        entry(guest);
        errno = saved;
        return;
    }
    auto &frame = *static_cast<ucontext_t *>(context);
    auto &cpu = frame.uc_mcontext;
    Arm64SignalContext machine{};
    auto &registers = machine.ss;
    machine.es.fault = cpu.fault_address;
    std::copy_n(cpu.regs, registers.x.size(), registers.x.begin());
    registers.fp = cpu.regs[29];
    registers.lr = cpu.regs[30];
    registers.sp = cpu.sp;
    registers.pc = cpu.pc;
    registers.cpsr = uint32_t(cpu.pstate);
    auto *fp = find_fpsimd(cpu);
    if (fp) {
        std::memcpy(machine.ns.v.data(), fp->vregs, sizeof(fp->vregs));
        machine.ns.fpsr = fp->fpsr;
        machine.ns.fpcr = fp->fpcr;
    }
    GuestSignalInfo signalInfo;
    build_siginfo(native, info, signalInfo);
    DarwinUContext guestContext{};
    guestContext.uc_onstack = (frame.uc_stack.ss_flags & SS_ONSTACK) != 0;
    guestContext.uc_sigmask = guest_set(frame.uc_sigmask);
    const uint32_t previousMask = guestContext.uc_sigmask;
    guestContext.uc_stack = {frame.uc_stack.ss_sp, frame.uc_stack.ss_size,
        (guestContext.uc_onstack ? 1 : 0) | (frame.uc_stack.ss_flags & SS_DISABLE ? 4 : 0), 0};
    guestContext.uc_mcsize = sizeof(machine);
    guestContext.uc_mcontext = &machine;
    reinterpret_cast<InfoHandler>(entry)(guest, &signalInfo, &guestContext);
    std::copy(registers.x.begin(), registers.x.end(), cpu.regs);
    cpu.regs[29] = registers.fp;
    cpu.regs[30] = registers.lr;
    cpu.sp = registers.sp;
    cpu.pc = registers.pc;
    constexpr uint64_t flagsMask = 0xf0000000;
    cpu.pstate = (cpu.pstate & ~flagsMask) | (registers.cpsr & flagsMask);
    if (fp) {
        std::memcpy(fp->vregs, machine.ns.v.data(), sizeof(fp->vregs));
        fp->fpsr = machine.ns.fpsr;
        fp->fpcr = machine.ns.fpcr;
    }
    const uint32_t changed = previousMask ^ guestContext.uc_sigmask;
    for (int number = 1; number < 32; ++number) {
        const int signum = native_signal_number(number);
        const uint32_t bit = 1u << (number - 1);
        if ((changed & bit) && signum > 0 && signum != SIGTRAP) {
            if (guestContext.uc_sigmask & bit) sigaddset(&frame.uc_sigmask, signum);
            else sigdelset(&frame.uc_sigmask, signum);
        }
    }
    errno = saved;
}
#endif
int signal_action_impl(int signal, const GuestSignalAction *action, GuestSignalAction *old,
                       Handler delivery, bool darwin_frames, GuestSignalCapture capture = nullptr) {
    int native = native_signal_number(signal);
#if defined(__OHOS__)
    if (native == SIGTRAP) return fail(ENOTSUP);
#endif
    if (native <= 0)
        return fail(signal == 7 ? ENOTSUP : EINVAL);
    GuestSignalAction value = action ? *action : GuestSignalAction{};
    if (action) {
        const int accepted = 0x0001 | 0x0002 | 0x0004 | 0x0008 | 0x0010 | 0x0020 | 0x0040 |
                             0x0100 | 0x0200;
        if (value.flags & ~accepted)
            return fail(ENOTSUP);
        // SA_USERTRAMP selects a 32-bit user trampoline. This ABI is 64-bit;
        // the kernel path is not meaningful, so report it instead of ignoring.
        if (value.flags & 0x0100)
            return fail(ENOTSUP);
        // SA_64REGSET only asks for the register set a 64-bit process already
        // has. Accepting it is a no-op, not a claim that 32-bit frames exist.
        if ((value.flags & 0x0040) && !darwin_frames && !capture)
            return fail(ENOTSUP);
        // The Linux carrier terminates by default. The kernel's one-shot
        // reset would restore that disposition instead of Darwin's ignore.
        if (signal == darwin_info_signal && (value.flags & 4) &&
            reinterpret_cast<uintptr_t>(value.handler) > 1)
            return fail(ENOTSUP);
        if (reinterpret_cast<uintptr_t>(value.handler) > 1 && !darwin_frames && value.flags & 0x0001)
            return fail(ENOTSUP);
    }
    if (action && reinterpret_cast<uintptr_t>(value.handler) == UINTPTR_MAX)
        return fail(EINVAL);
    struct sigaction next{}, previous{};
    if (action) {
        const bool guest_handler = reinterpret_cast<uintptr_t>(value.handler) > 1;
        if (guest_handler && (darwin_frames || capture))
            next.sa_sigaction = darwin_frames ? guest_action : capture;
        else
            next.sa_handler = guest_handler ? delivery : value.handler;
        if (signal == darwin_info_signal && value.handler == SIG_DFL)
            next.sa_handler = SIG_IGN;
        next.sa_mask = native_signal_set(value.mask);
        if (guest_handler && (darwin_frames || capture))
            next.sa_flags |= SA_SIGINFO;
        // A translated handler runs at a guest instruction boundary. Let the
        // host wait return first so the guest can receive it.
        if ((value.flags & 2) && (!guest_handler || darwin_frames || delivery == invoke_handler))
            next.sa_flags |= SA_RESTART;
        if (value.flags & 4)
            next.sa_flags |= SA_RESETHAND;
        if (value.flags & 8)
            next.sa_flags |= SA_NOCLDSTOP;
        if ((value.flags & 16) && !capture)
            next.sa_flags |= SA_NODEFER;
        if (value.flags & 32)
            next.sa_flags |= SA_NOCLDWAIT;
        if ((value.flags & 1) && guest_handler)
            next.sa_flags |= SA_ONSTACK;
    }
    sigset_t all = native_signal_set(0x7fffffff), saved;
    int status = pthread_sigmask(SIG_BLOCK, &all, &saved);
    if (status)
        return fail(status);
    int result;
    {
        // Block guest signals on the modifying thread before taking this lock,
        // so a handler cannot interrupt its own action-table update.
        std::lock_guard lock(actions_mutex);
        result = ::sigaction(native, action ? &next : nullptr, &previous);
        if (!result) {
            if (old) {
                const bool ours = previous.sa_flags & SA_SIGINFO
                                      ? (darwin_frames || capture) && previous.sa_sigaction == (darwin_frames ? guest_action : capture)
                                      : !darwin_frames && previous.sa_handler == delivery;
                old->handler = ours ? handlers[signal].load(std::memory_order_acquire)
                                    : (darwin_frames ? reinterpret_cast<Handler>(previous.sa_sigaction)
                                                     : previous.sa_handler);
                if (signal == darwin_info_signal && previous.sa_handler == SIG_IGN)
                    old->handler = handlers[signal].load(std::memory_order_acquire);
                old->mask = guest_set(previous.sa_mask);
                old->flags = ours ? registered_flags[signal].load(std::memory_order_relaxed)
                                  : ((previous.sa_flags & SA_RESTART) ? 0x0002 : 0) |
                                        ((previous.sa_flags & SA_RESETHAND) ? 0x0004 : 0) |
                                        ((previous.sa_flags & SA_NOCLDSTOP) ? 0x0008 : 0) |
                                        ((previous.sa_flags & SA_NODEFER) ? 0x0010 : 0) |
                                        ((previous.sa_flags & SA_NOCLDWAIT) ? 0x0020 : 0) |
                                        ((previous.sa_flags & SA_SIGINFO) ? 0x0040 : 0) |
                                        ((previous.sa_flags & SA_ONSTACK) ? 0x0001 : 0);
            }
            if (action) {
                handlers[signal].store(value.handler, std::memory_order_release);
                registered_flags[signal].store(value.flags, std::memory_order_relaxed);
            }
        } else
            fail();
    }
    pthread_sigmask(SIG_SETMASK, &saved, nullptr);
    return result;
}
int host_signal_action(int signal, const GuestSignalAction *action, GuestSignalAction *old) {
    return signal_action_impl(signal, action, old, invoke_handler, true);
}
int host_signal_mask(int how, const uint32_t *mask, uint32_t *old) {
    int native_how = how == 1 ? SIG_BLOCK : how == 2 ? SIG_UNBLOCK : SIG_SETMASK;
    if (mask && (how < 1 || how > 3))
        return 22;
    sigset_t next = native_signal_set(mask ? *mask : 0), previous;
    int error = pthread_sigmask(native_how, mask ? &next : nullptr, &previous);
    if (!error && old)
        *old = guest_set(previous);
    return darwin_errno(error);
}
int host_signal_pending(uint32_t *out) {
    if (!out) return fail(EFAULT);
    sigset_t pending{};
    if (::sigpending(&pending)) return fail();
    *out = guest_set(pending);
    return 0;
}
int host_signal_wait(const uint32_t *mask, int *received) {
    return mask ? guest_signal_wait(*mask, received) : darwin_errno(EFAULT);
}
int host_signal_suspend(const uint32_t *mask) {
    if (!mask)
        return fail(EFAULT);
    sigset_t native = native_signal_set(*mask);
    int result = ::sigsuspend(&native);
    if (result < 0)
        fail();
    return result;
}
int host_signal_kill(int pid, int signal) {
    int native = pid == ::getpid() ? native_signal_number(signal) : canonical_signal_number(signal);
    if (native < 0)
        return fail(signal == 7 ? ENOTSUP : EINVAL);
    int result = ::kill(pid, native);
    if (result < 0)
        fail();
    return result;
}
} // namespace
int initialize_guest_signals() {
    struct sigaction action{};
    if (::sigaction(darwin_info_carrier, nullptr, &action)) return errno;
    if (action.sa_handler != SIG_DFL) return 0;
    sigemptyset(&action.sa_mask);
    action.sa_handler = SIG_IGN;
    return ::sigaction(darwin_info_carrier, &action, nullptr) ? errno : 0;
}
int canonical_signal_number(int signal) {
    return signal >= 0 && signal < 32 ? signal_map[signal] : -1;
}
int native_signal_number(int signal) {
    // Native14/13 expose logical Native31; the arena alone owns carrier16.
    // Inclusive SUD does not rewrite native sigprocmask. Guest signal 12 must
    // block the carrier (SIGSTKFLT) so the dispatch signal (SIGSYS) stays up.
#if !defined(__OHOS__)
    if(sud_enabled() && signal==12)return sud_inclusive()?SIGSTKFLT:SIGSYS;
#endif
    return canonical_signal_number(signal);
}
int guest_signal_number(int signal) {
#if !defined(__OHOS__)
    if(sud_enabled() && (signal==SIGSYS || signal==SIGSTKFLT))return 12;
#endif
    for (int i = 1; i < 32; ++i)
        if (signal_map[i] == signal)
            return i;
    return signal;
}
sigset_t native_signal_set(uint32_t mask) {
    sigset_t result;
    sigemptyset(&result);
    for (int i = 1; i < 32; ++i) {
        const int signal = native_signal_number(i);
#if defined(__OHOS__)
        if (signal == SIGTRAP) continue;
#endif
        if ((mask & (uint32_t(1) << (i - 1))) && signal > 0) sigaddset(&result, signal);
    }
    return result;
}
int guest_signal_mask(int how, const uint32_t *mask, uint32_t *old) {
    return host_signal_mask(how, mask, old);
}
int guest_signal_pending(uint32_t *out) { return host_signal_pending(out); }
int guest_signal_wait(uint32_t mask, int *received, int cancelFd) {
    if (!received) return darwin_errno(EFAULT);
    sigset_t physical = native_signal_set(mask);
#if defined(__OHOS__)
    if (cancelFd >= 0) return darwin_errno(ENOTSUP);
    int native = 0;
    const int error = sigwait(&physical, &native);
    if (!error) *received = guest_signal_number(native);
    return darwin_errno(error);
#else
    if (sud_enabled() && !sud_inclusive() && sigismember(&physical, SIGSYS)) {
        // signalfd accepts physical signal numbers, unlike SUD's projected
        // rt_sigprocmask. The guest's SIGSYS is carried by SIGSTKFLT.
        sigdelset(&physical, SIGSYS);
        sigaddset(&physical, SIGSTKFLT);
    }
    struct SignalFd {
        int value;
        ~SignalFd() { if (value >= 0) ::close(value); }
    } fd{::signalfd(-1, &physical, SFD_CLOEXEC | SFD_NONBLOCK)};
    if (fd.value < 0) return darwin_errno(errno);

    sigset_t saved{}, wait{};
    const int guarded = thread_poll_wait_begin(&saved, &wait);
    if (guarded < 0) return darwin_errno(-guarded);
    struct WaitScope {
        int active;
        const sigset_t &saved;
        ~WaitScope() { if (active) thread_poll_wait_end(&saved); }
    } scope{guarded, saved};
    pollfd events[] = {{fd.value, POLLIN, 0}, {cancelFd, POLLIN, 0}};
    for (;;) {
        if (thread_cancel_pending()) return darwin_errno(EINTR);
        int ready = ::ppoll(events, cancelFd < 0 ? 1 : 2, nullptr, guarded ? &wait : nullptr);
        if (ready < 0) {
            if (errno == EINTR) continue;
            return darwin_errno(errno);
        }
        if (events[1].revents || thread_cancel_pending()) return darwin_errno(EINTR);
        signalfd_siginfo info{};
        ssize_t size = ::read(fd.value, &info, sizeof(info));
        if (size == sizeof(info)) {
            *received = guest_signal_number(int(info.ssi_signo));
            return 0;
        }
        if (size < 0 && (errno == EAGAIN || errno == EINTR)) continue;
        return darwin_errno(size < 0 ? errno : EIO);
    }
#endif
}
int guest_signal_suspend(const uint32_t *mask) { return host_signal_suspend(mask); }
int guest_signal_kill(int pid, int signal) { return host_signal_kill(pid, signal); }
int host_signal_altstack(const GuestAltStack *next, GuestAltStack *old) {
    if (!next && !old)
        return fail(EINVAL);
    stack_t native{}, previous{};
    if (next) {
        if (next->flags & 0x0001)
            return fail(EINVAL); // SS_ONSTACK is read-only in the Darwin ABI.
        if (!(next->flags & 0x0004) && next->size < 32768)
            return fail(ENOMEM);
        native.ss_sp = next->sp;
        native.ss_size = size_t(next->size);
        native.ss_flags = (next->flags & 0x0004) ? SS_DISABLE : 0;
    }
    if (::sigaltstack(next ? &native : nullptr, old ? &previous : nullptr) < 0)
        return fail();
    if (old) {
        old->sp = previous.ss_sp;
        old->size = previous.ss_size;
        old->flags = (previous.ss_flags & SS_ONSTACK ? 0x0001 : 0) |
                     (previous.ss_flags & SS_DISABLE ? 0x0004 : 0);
        old->reserved = 0;
    }
    return 0;
}
int translated_signal_action(int signal, const GuestSignalAction *next, GuestSignalAction *old,
                             void (*delivery)(int), GuestSignalCapture capture) {
    return signal_action_impl(signal, next, old, delivery, false, capture);
}
void guest_signal_info(int native, const siginfo_t *source, GuestSignalInfo &out) {
    build_siginfo(native, source, out);
}
uintptr_t signal_symbol(const std::string &name) {
#define SIGNAL(symbol)                                                                             \
    if (name == "_mine_host_signal_" #symbol)                                                      \
    return reinterpret_cast<uintptr_t>(&host_signal_##symbol)
    SIGNAL(action);
    SIGNAL(mask);
    SIGNAL(pending);
    SIGNAL(wait);
    SIGNAL(suspend);
    SIGNAL(altstack);
    SIGNAL(kill);
#undef SIGNAL
    return 0;
}
} // namespace mine
