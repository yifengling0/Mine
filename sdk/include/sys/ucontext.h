/* SPDX-License-Identifier: MIT -- Darwin signal context layouts. */
#pragma once
#include <signal.h>
#include <stdint.h>

#if defined(__arm64__)
#include <mach/arm/thread_status.h>
struct __darwin_arm_exception_state64 {
    uint64_t __far;
    uint32_t __esr, __exception;
};
struct __darwin_arm_neon_state64 {
    __uint128_t __v[32];
    uint32_t __fpsr, __fpcr;
};
struct __darwin_mcontext64 {
    struct __darwin_arm_exception_state64 __es;
    arm_thread_state64_t __ss;
    struct __darwin_arm_neon_state64 __ns;
};
#elif defined(__x86_64__)
#include <mach/i386/thread_status.h>
struct __darwin_x86_exception_state64 {
    uint16_t __trapno, __cpu;
    uint32_t __err;
    uint64_t __faultvaddr;
};
struct __darwin_mmst_reg { uint8_t __mmst_reg[10], __mmst_rsrv[6]; };
struct __darwin_xmm_reg { uint8_t __xmm_reg[16]; };
#define __MINE_DARWIN_FLOAT_MEMBERS \
    int32_t __fpu_reserved[2]; \
    uint16_t __fpu_fcw, __fpu_fsw; \
    uint8_t __fpu_ftw, __fpu_rsrv1; \
    uint16_t __fpu_fop; \
    uint32_t __fpu_ip; \
    uint16_t __fpu_cs, __fpu_rsrv2; \
    uint32_t __fpu_dp; \
    uint16_t __fpu_ds, __fpu_rsrv3; \
    uint32_t __fpu_mxcsr, __fpu_mxcsrmask; \
    struct __darwin_mmst_reg __fpu_stmm0, __fpu_stmm1, __fpu_stmm2, __fpu_stmm3; \
    struct __darwin_mmst_reg __fpu_stmm4, __fpu_stmm5, __fpu_stmm6, __fpu_stmm7; \
    struct __darwin_xmm_reg __fpu_xmm0, __fpu_xmm1, __fpu_xmm2, __fpu_xmm3; \
    struct __darwin_xmm_reg __fpu_xmm4, __fpu_xmm5, __fpu_xmm6, __fpu_xmm7; \
    struct __darwin_xmm_reg __fpu_xmm8, __fpu_xmm9, __fpu_xmm10, __fpu_xmm11; \
    struct __darwin_xmm_reg __fpu_xmm12, __fpu_xmm13, __fpu_xmm14, __fpu_xmm15; \
    uint8_t __fpu_rsrv4[96]; \
    int32_t __fpu_reserved1;
struct __darwin_x86_float_state64 { __MINE_DARWIN_FLOAT_MEMBERS };
struct __darwin_x86_avx_state64 {
    __MINE_DARWIN_FLOAT_MEMBERS
    uint8_t __avx_reserved1[64];
    struct __darwin_xmm_reg __fpu_ymmh0, __fpu_ymmh1, __fpu_ymmh2, __fpu_ymmh3;
    struct __darwin_xmm_reg __fpu_ymmh4, __fpu_ymmh5, __fpu_ymmh6, __fpu_ymmh7;
    struct __darwin_xmm_reg __fpu_ymmh8, __fpu_ymmh9, __fpu_ymmh10, __fpu_ymmh11;
    struct __darwin_xmm_reg __fpu_ymmh12, __fpu_ymmh13, __fpu_ymmh14, __fpu_ymmh15;
};
#undef __MINE_DARWIN_FLOAT_MEMBERS
struct __darwin_mcontext64 {
    struct __darwin_x86_exception_state64 __es;
    x86_thread_state64_t __ss;
    struct __darwin_x86_float_state64 __fs;
};
#define _STRUCT_X86_AVX_STATE64 struct __darwin_x86_avx_state64
#define _STRUCT_MCONTEXT_AVX64 struct __darwin_mcontext_avx64
_STRUCT_MCONTEXT_AVX64 {
    struct __darwin_x86_exception_state64 __es;
    x86_thread_state64_t __ss;
    _STRUCT_X86_AVX_STATE64 __fs;
};
#endif

typedef struct __darwin_mcontext64 *mcontext_t;
typedef struct __darwin_ucontext {
    int uc_onstack;
    sigset_t uc_sigmask;
    stack_t uc_stack;
    struct __darwin_ucontext *uc_link;
    size_t uc_mcsize;
    mcontext_t uc_mcontext;
#ifdef _XOPEN_SOURCE
    struct __darwin_mcontext64 __mcontext_data;
#endif
} ucontext_t;
