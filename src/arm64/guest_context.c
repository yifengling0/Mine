/* SPDX-License-Identifier: MIT */
#define _XOPEN_SOURCE 700
#include <ucontext.h>
#include <errno.h>
#include <stdarg.h>
#include <stddef.h>
#include <stdint.h>
#include <stdlib.h>
#include <string.h>

typedef struct __darwin_mcontext64 MachineContext;
_Static_assert(offsetof(MachineContext, __ss.__x[19]) == 168, "context register offsets");
_Static_assert(offsetof(MachineContext, __ss.__sp) == 264, "context stack offset");
_Static_assert(offsetof(MachineContext, __ns.__v[8]) == 416, "context SIMD offsets");
_Static_assert(offsetof(MachineContext, __ns.__fpsr) == 800, "context status offsets");

extern void mine_context_resume(const MachineContext *) __attribute__((noreturn));
extern void mine_context_return(void);

__attribute__((visibility("hidden")))
MachineContext *mine_context_capture(ucontext_t *context) {
    if (!context) { errno = EINVAL; return NULL; }
    if (sigprocmask(SIG_SETMASK, NULL, &context->uc_sigmask)) return NULL;
    if (sigaltstack(NULL, &context->uc_stack)) return NULL;
    context->uc_onstack = (context->uc_stack.ss_flags & SS_ONSTACK) != 0;
    context->uc_link = NULL;
    context->uc_mcontext = &context->__mcontext_data;
    context->uc_mcsize = sizeof(context->__mcontext_data);
    memset(context->uc_mcontext, 0, context->uc_mcsize);
    return context->uc_mcontext;
}

int setcontext(const ucontext_t *context) {
    if (!context || !context->uc_mcontext || context->uc_mcsize < sizeof(MachineContext)) {
        errno = EINVAL;
        return -1;
    }
    if (sigprocmask(SIG_SETMASK, &context->uc_sigmask, NULL)) return -1;
    mine_context_resume(context->uc_mcontext);
}

void makecontext(ucontext_t *context, void (*entry)(void), int count, ...) {
    if (!context || !entry || count < 0 || !context->uc_stack.ss_sp ||
        context->uc_mcontext != &context->__mcontext_data || context->uc_mcsize != sizeof(MachineContext)) {
        errno = EINVAL;
        return;
    }
    uintptr_t base = (uintptr_t)context->uc_stack.ss_sp;
    size_t size = context->uc_stack.ss_size;
    // The public API passes int arguments. Darwin packs unnamed register
    // overflow arguments to the target's declared alignment on its stack.
    size_t spilled = count > 8 ? (size_t)(count - 8) * sizeof(int) : 0;
    if (size > UINTPTR_MAX - base || size <= spilled ||
        ((base + size - spilled) & ~(uintptr_t)15) <= base) {
        errno = ENOMEM;
        return;
    }
    uintptr_t sp = (base + size - spilled) & ~(uintptr_t)15;
    arm_thread_state64_t *state = &context->uc_mcontext->__ss;
    state->__sp = sp;
    state->__pc = (uintptr_t)entry;
    state->__lr = (uintptr_t)mine_context_return;
    state->__fp = 0;
    state->__x[19] = (uintptr_t)context->uc_link;
    va_list args;
    va_start(args, count);
    for (int i = 0; i < count; ++i) {
        int value = va_arg(args, int);
        if (i < 8) state->__x[i] = (uint32_t)value;
        else ((int *)sp)[i - 8] = value;
    }
    va_end(args);
}
