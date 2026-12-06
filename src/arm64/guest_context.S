/* SPDX-License-Identifier: MIT -- synchronous Darwin ARM64 register contexts. */
.text
.p2align 2
.globl _getcontext, _swapcontext, _mine_context_resume, _mine_context_return
.private_extern _mine_context_resume, _mine_context_return
_getcontext:
    mov x1, xzr
    b Lcapture
_swapcontext:
    cbz x1, Linvalid
Lcapture:
    sub sp, sp, #32
    stp x0, x1, [sp]
    str x30, [sp, #16]
    bl _mine_context_capture
    mov x9, x0
    ldp x0, x1, [sp]
    ldr x30, [sp, #16]
    add sp, sp, #32
    cbz x9, Lfailed
    stp x19, x20, [x9, #168]
    stp x21, x22, [x9, #184]
    stp x23, x24, [x9, #200]
    stp x25, x26, [x9, #216]
    stp x27, x28, [x9, #232]
    stp x29, x30, [x9, #248]
    mov x10, sp
    stp x10, x30, [x9, #264]
    stp q8, q9, [x9, #416]
    stp q10, q11, [x9, #448]
    stp q12, q13, [x9, #480]
    stp q14, q15, [x9, #512]
    mrs x10, fpsr
    str w10, [x9, #800]
    mrs x10, fpcr
    str w10, [x9, #804]
    cbz x1, Lsuccess
    mov x0, x1
    b _setcontext
Lsuccess:
    mov w0, wzr
    ret
Linvalid:
    mov x0, xzr
    b _setcontext
Lfailed:
    mov w0, #-1
    ret

_mine_context_resume:
    mov x9, x0
    ldp x19, x20, [x9, #168]
    ldp x21, x22, [x9, #184]
    ldp x23, x24, [x9, #200]
    ldp x25, x26, [x9, #216]
    ldp x27, x28, [x9, #232]
    ldp x29, x30, [x9, #248]
    ldp x10, x11, [x9, #264]
    ldp q8, q9, [x9, #416]
    ldp q10, q11, [x9, #448]
    ldp q12, q13, [x9, #480]
    ldp q14, q15, [x9, #512]
    ldr w12, [x9, #800]
    msr fpsr, x12
    ldr w12, [x9, #804]
    msr fpcr, x12
    ldp x0, x1, [x9, #16]
    ldp x2, x3, [x9, #32]
    ldp x4, x5, [x9, #48]
    ldp x6, x7, [x9, #64]
    mov sp, x10
    br x11

_mine_context_return:
    cbz x19, Lexit
    mov x0, x19
    bl _setcontext
    mov w0, #1
    b _exit
Lexit:
    mov w0, wzr
    b _exit
