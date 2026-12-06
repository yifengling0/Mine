/* SPDX-License-Identifier: MIT */
#ifndef MINE_MACH_H
#define MINE_MACH_H
#if defined(__arm64__)
#include "arm/thread_status.h"
#else
#include "i386/thread_status.h"
#endif
#include "kern_return.h"
#include "mach_error.h"
#include "port.h"
#include "message.h"
#include "semaphore.h"
#include "vm_inherit.h"
#include "memory_object_types.h"
#include "vm_prot.h"
#include "vm_purgable.h"
#include "vm_statistics.h"
#include "host_priv.h"
#include "mach_host.h"
#include "vm_region.h"
#include "task.h"
#include "thread_act.h"
#include "thread_switch.h"
#ifndef TRUE
#define TRUE 1
#define FALSE 0
#endif
#ifdef __cplusplus
extern "C" {
#endif
extern mach_port_t mach_task_self_;
extern mach_port_t bootstrap_port;
#define TASK_BOOTSTRAP_PORT 4
kern_return_t task_get_special_port(task_t task, int which, mach_port_t *port);
#define task_get_bootstrap_port(task, port) task_get_special_port((task), TASK_BOOTSTRAP_PORT, (port))
#define mach_task_self() (mach_task_self_)
extern vm_size_t vm_page_size;
extern vm_size_t vm_page_mask;
extern int vm_page_shift;
extern vm_size_t vm_kernel_page_size;
extern vm_size_t vm_kernel_page_mask;
extern int vm_kernel_page_shift;
mach_port_t mach_thread_self(void);
mach_port_t task_self_trap(void);
mach_port_t mach_reply_port(void);
kern_return_t mach_port_allocate(task_t, mach_port_right_t, mach_port_t *);
kern_return_t mach_port_construct(task_t, mach_port_options_t *, mach_port_context_t, mach_port_t *);
kern_return_t mach_port_insert_member(task_t, mach_port_t, mach_port_t);
kern_return_t mach_port_extract_member(task_t, mach_port_t, mach_port_t);
kern_return_t mach_port_peek(task_t, mach_port_t, mach_msg_trailer_type_t, mach_port_seqno_t *,
                            mach_msg_size_t *, mach_msg_id_t *, mach_msg_trailer_info_t,
                            mach_msg_type_number_t *);
kern_return_t mach_port_get_context(task_t, mach_port_t, mach_port_context_t *);
kern_return_t mach_port_set_context(task_t, mach_port_t, mach_port_context_t);
kern_return_t mach_port_get_attributes(task_t, mach_port_name_t, mach_port_flavor_t,
                                       mach_port_info_t, mach_msg_type_number_t *);
kern_return_t mach_port_set_attributes(task_t, mach_port_name_t, mach_port_flavor_t,
                                       mach_port_info_t, mach_msg_type_number_t);
kern_return_t mach_port_get_set_status(task_t, mach_port_name_t, mach_port_name_array_t *, mach_msg_type_number_t *);
kern_return_t mach_port_insert_right(task_t, mach_port_t, mach_port_t, unsigned);
kern_return_t mach_port_extract_right(task_t, mach_port_t, mach_msg_type_name_t, mach_port_t *, mach_msg_type_name_t *);
kern_return_t mach_port_destroy(task_t, mach_port_t);
kern_return_t mach_port_mod_refs(task_t, mach_port_t, mach_port_right_t, mach_port_delta_t);
kern_return_t mach_port_deallocate(task_t, mach_port_t);
kern_return_t mach_port_get_refs(task_t, mach_port_t, mach_port_right_t, mach_port_urefs_t *);
kern_return_t mach_port_type(task_t, mach_port_t, mach_port_type_t *);
kern_return_t mach_port_kobject(task_t, mach_port_name_t, ipc_info_object_type_t *, mach_vm_address_t *);
kern_return_t mach_port_kernel_object(task_t, mach_port_name_t, unsigned *, unsigned *);
kern_return_t mach_port_names(task_t, mach_port_t **, mach_msg_type_number_t *,
                              mach_port_type_t **, mach_msg_type_number_t *);
kern_return_t mach_port_request_notification(task_t, mach_port_name_t, mach_msg_id_t,
                                              mach_port_mscount_t, mach_port_t,
                                              mach_msg_type_name_t, mach_port_t *);
kern_return_t task_threads(task_t, thread_act_array_t *, mach_msg_type_number_t *);
kern_return_t thread_get_state(thread_t, thread_state_flavor_t, thread_state_t,
                               mach_msg_type_number_t *);
kern_return_t mach_make_memory_entry_64(vm_map_t, memory_object_size_t *, memory_object_offset_t,
                                        vm_prot_t, mem_entry_name_port_t *, mem_entry_name_port_t);
kern_return_t mach_vm_map(vm_map_t, mach_vm_address_t *, mach_vm_size_t, mach_vm_offset_t, int,
                          mem_entry_name_port_t, memory_object_offset_t, boolean_t, vm_prot_t,
                          vm_prot_t, vm_inherit_t);
kern_return_t vm_map(vm_map_t, vm_address_t *, vm_size_t, vm_address_t, int, mem_entry_name_port_t,
                     vm_offset_t, boolean_t, vm_prot_t, vm_prot_t, vm_inherit_t);
kern_return_t vm_allocate(task_t, vm_address_t *, vm_size_t, int);
kern_return_t vm_deallocate(task_t, vm_address_t, vm_size_t);
kern_return_t vm_read_overwrite(vm_map_t, vm_address_t, vm_size_t, vm_address_t, vm_size_t *);
kern_return_t mach_vm_allocate(task_t, mach_vm_address_t *, mach_vm_size_t, int);
kern_return_t mach_vm_deallocate(task_t, mach_vm_address_t, mach_vm_size_t);
kern_return_t vm_purgable_control(task_t, vm_address_t, vm_purgable_t, int *);
kern_return_t mach_vm_purgable_control(task_t, mach_vm_address_t, vm_purgable_t, int *);
kern_return_t vm_protect(task_t, vm_address_t, vm_size_t, boolean_t, vm_prot_t);
kern_return_t mach_vm_protect(task_t, mach_vm_address_t, mach_vm_size_t, boolean_t, vm_prot_t);
kern_return_t vm_remap(task_t, vm_address_t *, vm_size_t, vm_address_t, int, task_t, vm_address_t,
                       boolean_t, vm_prot_t *, vm_prot_t *, vm_inherit_t);
kern_return_t mach_vm_remap(task_t, mach_vm_address_t *, mach_vm_size_t, mach_vm_address_t, int,
                            task_t, mach_vm_address_t, boolean_t, vm_prot_t *, vm_prot_t *,
                            vm_inherit_t);
#ifdef __cplusplus
}
#endif
#endif
