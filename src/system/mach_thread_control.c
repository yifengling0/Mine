/* SPDX-License-Identifier: MIT */
#include <mach/mach.h>
#include <pthread.h>

#if defined(__arm64__)
#define mine_host_mach_port_object_type mine_host_arm64_mach_port_object_type
#endif
extern kern_return_t mine_host_mach_port_object_type(task_t, mach_port_name_t, ipc_info_object_type_t *);

kern_return_t mach_port_kobject(task_t task, mach_port_name_t name, ipc_info_object_type_t *type,
                              mach_vm_address_t *address) {
    kern_return_t status = mine_host_mach_port_object_type(task, name, type);
    if (status == KERN_SUCCESS && address) *address = 0;
    return status;
}

kern_return_t mach_port_kernel_object(task_t task, mach_port_name_t name, unsigned *type, unsigned *address) {
    mach_vm_address_t object_address;
    kern_return_t status = mach_port_kobject(task, name, type, &object_address);
    if (status == KERN_SUCCESS && address) *address = (unsigned)object_address;
    return status;
}

kern_return_t thread_terminate(thread_act_t thread) {
    mach_port_type_t type;
    if (mach_port_type(mach_task_self(), thread, &type) != KERN_SUCCESS ||
        !(type & MACH_PORT_TYPE_SEND) || !pthread_from_mach_thread_np(thread))
        return MACH_SEND_INVALID_DEST;

    // Every guest thread is owned by pthread. Darwin's public Mach call
    // rejects pthread-managed threads even when the caller holds a send right.
    return KERN_DENIED;
}
