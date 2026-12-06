// SPDX-License-Identifier: MIT
.text
.hidden mine_tlv_resolve
.hidden mine_resolve_native_stub

// Darwin TLV and dyld use private register-preserving call conventions.
.macro save_guest
    sub sp, sp, #784
    .cfi_def_cfa_offset 784
    str x29, [sp, #768]
    str x30, [sp, #776]
    .cfi_offset x29, -16
    .cfi_offset x30, -8
    add x29, sp, #768
    .cfi_def_cfa x29, 16
    stp x1, x2, [sp, #0]
    stp x3, x4, [sp, #16]
    stp x5, x6, [sp, #32]
    stp x7, x8, [sp, #48]
    stp x9, x10, [sp, #64]
    stp x11, x12, [sp, #80]
    stp x13, x14, [sp, #96]
    stp x15, x16, [sp, #112]
    stp x17, x18, [sp, #128]
    stp x19, x20, [sp, #144]
    stp x21, x22, [sp, #160]
    stp x23, x24, [sp, #176]
    stp x25, x26, [sp, #192]
    stp x27, x28, [sp, #208]
    mrs x9, nzcv
    mrs x10, fpcr
    mrs x11, fpsr
    stp x9, x10, [sp, #224]
    str x11, [sp, #240]
    stp q0, q1, [sp, #256]
    stp q2, q3, [sp, #288]
    stp q4, q5, [sp, #320]
    stp q6, q7, [sp, #352]
    stp q8, q9, [sp, #384]
    stp q10, q11, [sp, #416]
    stp q12, q13, [sp, #448]
    stp q14, q15, [sp, #480]
    stp q16, q17, [sp, #512]
    stp q18, q19, [sp, #544]
    stp q20, q21, [sp, #576]
    stp q22, q23, [sp, #608]
    stp q24, q25, [sp, #640]
    stp q26, q27, [sp, #672]
    stp q28, q29, [sp, #704]
    stp q30, q31, [sp, #736]
.endm

.macro restore_guest
    ldp q0, q1, [sp, #256]
    ldp q2, q3, [sp, #288]
    ldp q4, q5, [sp, #320]
    ldp q6, q7, [sp, #352]
    ldp q8, q9, [sp, #384]
    ldp q10, q11, [sp, #416]
    ldp q12, q13, [sp, #448]
    ldp q14, q15, [sp, #480]
    ldp q16, q17, [sp, #512]
    ldp q18, q19, [sp, #544]
    ldp q20, q21, [sp, #576]
    ldp q22, q23, [sp, #608]
    ldp q24, q25, [sp, #640]
    ldp q26, q27, [sp, #672]
    ldp q28, q29, [sp, #704]
    ldp q30, q31, [sp, #736]
    ldp x9, x10, [sp, #224]
    ldr x11, [sp, #240]
    msr nzcv, x9
    msr fpcr, x10
    msr fpsr, x11
    ldp x1, x2, [sp, #0]
    ldp x3, x4, [sp, #16]
    ldp x5, x6, [sp, #32]
    ldp x7, x8, [sp, #48]
    ldp x9, x10, [sp, #64]
    ldp x11, x12, [sp, #80]
    ldp x13, x14, [sp, #96]
    ldp x15, x16, [sp, #112]
    ldp x17, x18, [sp, #128]
    ldp x19, x20, [sp, #144]
    ldp x21, x22, [sp, #160]
    ldp x23, x24, [sp, #176]
    ldp x25, x26, [sp, #192]
    ldp x27, x28, [sp, #208]
    .cfi_def_cfa sp, 784
    ldr x29, [sp, #768]
    ldr x30, [sp, #776]
    .cfi_restore x29
    .cfi_restore x30
    add sp, sp, #784
    .cfi_def_cfa_offset 0
.endm

.p2align 2
.globl mine_tlv_thunk
.hidden mine_tlv_thunk
.type mine_tlv_thunk, %function
mine_tlv_thunk:
    .cfi_startproc
    save_guest
    bl mine_tlv_resolve
    restore_guest
    ret
    .cfi_endproc
.size mine_tlv_thunk, .-mine_tlv_thunk

.p2align 2
.globl mine_lazy_bind_thunk
.hidden mine_lazy_bind_thunk
.type mine_lazy_bind_thunk, %function
mine_lazy_bind_thunk:
    .cfi_startproc
    save_guest
    str x0, [sp, #248]
    // The guest binder saved x29/x30 below the offset and cookie.
    ldr x0, [sp, #800]
    ldr x1, [sp, #808]
    bl mine_resolve_native_stub
    str x0, [sp, #120] // Return the bound target in x16.
    ldr x0, [sp, #248]
    restore_guest
    ret
    .cfi_endproc
.size mine_lazy_bind_thunk, .-mine_lazy_bind_thunk

// Darwin supplies the frame size in x9 and keeps the caller's registers live.
.p2align 2
.globl mine_native_chkstk
.hidden mine_native_chkstk
.type mine_native_chkstk, %function
mine_native_chkstk:
    .cfi_startproc
    cbz x9, .Lstack_done
    stp x10, x11, [sp, #-16]!
    .cfi_adjust_cfa_offset 16
    .cfi_offset x10, -16
    .cfi_offset x11, -8
    add x10, sp, #16
    mov x11, x9
.Lstack_page:
    cmp x11, #4096
    b.lo .Lstack_tail
    sub x10, x10, #4096
    ldrb wzr, [x10]
    sub x11, x11, #4096
    b .Lstack_page
.Lstack_tail:
    sub x10, x10, x11
    ldrb wzr, [x10]
    ldp x10, x11, [sp], #16
    .cfi_restore x10
    .cfi_restore x11
    .cfi_adjust_cfa_offset -16
.Lstack_done:
    ret
    .cfi_endproc
.size mine_native_chkstk, .-mine_native_chkstk
.section .note.GNU-stack,"",%progbits
