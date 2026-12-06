// SPDX-License-Identifier: MIT
// Prelinked IMP slots for hosts that cannot remap the objc4 text template.
// Each eight-byte entry corresponds to one pointer in the writable data bank.
.text
.p2align 3
.private_extern _mine_objc_callback_text
_mine_objc_callback_text:
    .rept 32768
    adr x16, .
    b LcallBlock
    .endr
.private_extern _mine_objc_callback_text_end
_mine_objc_callback_text_end:
LcallBlock:
    adrp x17, _mine_objc_callback_text@PAGE
    add x17, x17, _mine_objc_callback_text@PAGEOFF
    sub x16, x16, x17
    adrp x17, _mine_objc_callback_data@PAGE
    add x17, x17, _mine_objc_callback_data@PAGEOFF
    mov x1, x0                      // block's first argument is the receiver
    ldr x0, [x17, x16]              // implicit block argument replaces self
    ldr x16, [x0, #16]              // Block ABI invoke pointer
    br x16

.zerofill __DATA,__bss,_mine_objc_callback_data,32768*8,3
.private_extern _mine_objc_callback_data
