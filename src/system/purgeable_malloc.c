/* SPDX-License-Identifier: MIT */
#include <errno.h>
#include <mach/mach.h>
#include <malloc/malloc.h>

static int update_purgeable_allocation(void *pointer, int state) {
    if (pointer && !((uintptr_t)pointer & vm_page_mask)) {
        const size_t size = malloc_size(pointer);
        if (size >= vm_page_size && !(size & vm_page_mask) &&
            vm_purgable_control(mach_task_self(), (vm_address_t)pointer, VM_PURGABLE_SET_STATE,
                                &state) == KERN_SUCCESS && state == VM_PURGABLE_EMPTY)
            return EFAULT;
    }
    return 0;
}

void malloc_make_purgeable(void *pointer) {
    update_purgeable_allocation(pointer, VM_PURGABLE_VOLATILE);
}

int malloc_make_nonpurgeable(void *pointer) {
    return update_purgeable_allocation(pointer, VM_PURGABLE_NONVOLATILE);
}
