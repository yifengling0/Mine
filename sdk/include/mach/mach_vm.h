/* SPDX-License-Identifier: MIT -- Darwin mach_vm read ABI. */
#pragma once
#include <mach/mach.h>
#ifdef __cplusplus
extern "C" {
#endif
kern_return_t mach_vm_read(vm_map_t, mach_vm_address_t, mach_vm_size_t, vm_offset_t *,
                           mach_msg_type_number_t *);
kern_return_t mach_vm_read_overwrite(vm_map_t, mach_vm_address_t, mach_vm_size_t,
                                     mach_vm_address_t, mach_vm_size_t *);
#ifdef __cplusplus
}
#endif
