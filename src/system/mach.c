/* SPDX-License-Identifier: MIT */
#include <mach/mach.h>
#include <sys/fileport.h>

extern int mine_host_fileport_makeport(int, fileport_t *);
extern int mine_host_fileport_makefd(fileport_t);

int fileport_makeport(int fd, fileport_t *port) { return mine_host_fileport_makeport(fd, port); }
int fileport_makefd(fileport_t port) { return mine_host_fileport_makefd(port); }
#include <mach/vm_param.h>
#include "mach_error.inc"

mach_port_t mach_task_self_ = 0x101;
mach_port_t bootstrap_port;
extern kern_return_t mine_host_task_get_special_port(task_t, int, mach_port_t *);
kern_return_t task_get_special_port(task_t task, int which, mach_port_t *port) {
    return mine_host_task_get_special_port(task, which, port);
}
void mine_initialize_mach(void) {
    if (task_get_bootstrap_port(mach_task_self(), &bootstrap_port) != KERN_SUCCESS)
        __builtin_trap();
}
vm_size_t vm_page_size = 4096, vm_page_mask = 4095;
int vm_page_shift = 12;
/* The supported x86_64 guest and its kernel VM backend both use 4 KiB pages.
 * Keep the kernel geometry distinct in the ABI: other architectures may
 * eventually have different user and kernel page sizes. */
vm_size_t vm_kernel_page_size = PAGE_SIZE, vm_kernel_page_mask = PAGE_MASK;
int vm_kernel_page_shift = PAGE_SHIFT;
_Static_assert(sizeof(x86_thread_state64_t) == 42 * sizeof(natural_t), "Darwin thread state");

extern mach_port_t mine_host_mach_thread_self(void);
extern kern_return_t mine_host_mach_port_deallocate(task_t, mach_port_t);
extern kern_return_t mine_host_mach_port_get_refs(task_t, mach_port_t, mach_port_right_t,
                                                  mach_port_urefs_t *);
extern kern_return_t mine_host_mach_port_type(task_t, mach_port_t, mach_port_type_t *);
extern kern_return_t mine_host_task_threads(task_t, thread_act_array_t *, mach_msg_type_number_t *);
extern kern_return_t mine_host_thread_get_state(thread_t, thread_state_flavor_t, thread_state_t,
                                                mach_msg_type_number_t *);
extern kern_return_t mine_host_thread_info(thread_act_t, thread_flavor_t, thread_info_t,
                                           mach_msg_type_number_t *);
extern kern_return_t mine_host_vm_allocate(task_t, vm_address_t *, vm_size_t, int);
extern kern_return_t mine_host_vm_deallocate(task_t, vm_address_t, vm_size_t);
extern kern_return_t mine_host_vm_purgable_control(task_t, mach_vm_address_t, vm_purgable_t, int *);
extern kern_return_t mine_host_vm_protect(task_t, vm_address_t, vm_size_t, boolean_t, vm_prot_t);
extern kern_return_t mine_host_vm_remap(task_t, vm_address_t *, vm_size_t, vm_address_t, int,
                                        task_t, vm_address_t, boolean_t, vm_prot_t *, vm_prot_t *,
                                        vm_inherit_t);

extern kern_return_t mine_host_mach_port_allocate(task_t, mach_port_right_t, mach_port_t *);
extern kern_return_t mine_host_mach_port_construct(task_t, const mach_port_options_t *,
                                                   mach_port_context_t, mach_port_t *);
extern kern_return_t mine_host_mach_port_get_context(task_t, mach_port_t, mach_port_context_t *);
extern kern_return_t mine_host_mach_port_set_context(task_t, mach_port_t, mach_port_context_t);
extern kern_return_t mine_host_mach_port_get_attributes(task_t, mach_port_name_t, mach_port_flavor_t,
    mach_port_info_t, mach_msg_type_number_t *);
extern kern_return_t mine_host_mach_port_set_attributes(task_t, mach_port_name_t, mach_port_flavor_t,
    mach_port_info_t, mach_msg_type_number_t);
extern kern_return_t mine_host_mach_port_get_set_status(task_t, mach_port_name_t, mach_port_name_array_t *,
    mach_msg_type_number_t *);
extern kern_return_t mine_host_mach_port_insert_member(task_t, mach_port_t, mach_port_t);
extern kern_return_t mine_host_mach_port_extract_member(task_t, mach_port_t, mach_port_t);
extern kern_return_t mine_host_mach_port_peek(task_t, mach_port_t, mach_msg_trailer_type_t,
                                             mach_port_seqno_t *, mach_msg_size_t *, mach_msg_id_t *,
                                             mach_msg_trailer_info_t, mach_msg_type_number_t *);
extern kern_return_t mine_host_mach_port_insert_right(task_t, mach_port_t, mach_port_t, unsigned);
extern kern_return_t mine_host_mach_port_extract_right(task_t, mach_port_t, mach_msg_type_name_t,
                                                      mach_port_t *, mach_msg_type_name_t *);
extern kern_return_t mine_host_mach_port_destroy(task_t, mach_port_t);
kern_return_t mach_port_allocate(task_t task, mach_port_right_t right, mach_port_t *out) {
    return mine_host_mach_port_allocate(task, right, out);
}
kern_return_t mach_port_construct(task_t task, mach_port_options_t *options,
                                  mach_port_context_t context, mach_port_t *out) {
    return mine_host_mach_port_construct(task, options, context, out);
}
kern_return_t mach_port_get_context(task_t task, mach_port_t name, mach_port_context_t *context) {
    return mine_host_mach_port_get_context(task, name, context);
}
kern_return_t mach_port_set_context(task_t task, mach_port_t name, mach_port_context_t context) {
    return mine_host_mach_port_set_context(task, name, context);
}
kern_return_t mach_port_get_attributes(task_t task, mach_port_name_t name, mach_port_flavor_t flavor,
                                      mach_port_info_t info, mach_msg_type_number_t *count) {
    return mine_host_mach_port_get_attributes(task, name, flavor, info, count);
}
kern_return_t mach_port_set_attributes(task_t task, mach_port_name_t name, mach_port_flavor_t flavor,
                                      mach_port_info_t info, mach_msg_type_number_t count) {
    return mine_host_mach_port_set_attributes(task, name, flavor, info, count);
}
kern_return_t mach_port_get_set_status(task_t task, mach_port_name_t name, mach_port_name_array_t *members,
                                      mach_msg_type_number_t *count) {
    return mine_host_mach_port_get_set_status(task, name, members, count);
}
kern_return_t mach_port_insert_member(task_t task, mach_port_t port, mach_port_t set) {
    return mine_host_mach_port_insert_member(task, port, set);
}
kern_return_t mach_port_extract_member(task_t task, mach_port_t port, mach_port_t set) {
    return mine_host_mach_port_extract_member(task, port, set);
}
kern_return_t mach_port_peek(task_t task, mach_port_t port, mach_msg_trailer_type_t trailer_type,
                             mach_port_seqno_t *sequence, mach_msg_size_t *size, mach_msg_id_t *id,
                             mach_msg_trailer_info_t trailer, mach_msg_type_number_t *trailer_size) {
    return mine_host_mach_port_peek(task, port, trailer_type, sequence, size, id, trailer, trailer_size);
}
kern_return_t mach_port_insert_right(task_t task, mach_port_t name, mach_port_t source, unsigned type) {
    return mine_host_mach_port_insert_right(task, name, source, type);
}
kern_return_t mach_port_extract_right(task_t task, mach_port_t name, mach_msg_type_name_t disposition,
                                      mach_port_t *right, mach_msg_type_name_t *acquired) {
    return mine_host_mach_port_extract_right(task, name, disposition, right, acquired);
}
kern_return_t mach_port_destroy(task_t task, mach_port_t name) {
    return mine_host_mach_port_destroy(task, name);
}
extern kern_return_t mine_host_mach_port_mod_refs(task_t, mach_port_t, mach_port_right_t,
                                                 mach_port_delta_t);
kern_return_t mach_port_mod_refs(task_t task, mach_port_t name, mach_port_right_t right,
                                 mach_port_delta_t delta) {
    return mine_host_mach_port_mod_refs(task, name, right, delta);
}
mach_port_t mach_thread_self(void) {
    return mine_host_mach_thread_self();
}
kern_return_t mach_port_deallocate(task_t task, mach_port_t port) {
    return mine_host_mach_port_deallocate(task, port);
}
kern_return_t mach_port_get_refs(task_t task, mach_port_t port, mach_port_right_t right,
                                 mach_port_urefs_t *refs) {
    return mine_host_mach_port_get_refs(task, port, right, refs);
}
kern_return_t mach_port_type(task_t task, mach_port_t port, mach_port_type_t *type) {
    return mine_host_mach_port_type(task, port, type);
}
extern kern_return_t mine_host_mach_port_request_notification(task_t, mach_port_t, mach_msg_id_t,
                                                              mach_port_mscount_t, mach_port_t,
                                                              mach_msg_type_name_t, mach_port_t *);
kern_return_t mach_port_request_notification(task_t task, mach_port_name_t name, mach_msg_id_t id,
                                              mach_port_mscount_t sync, mach_port_t notify,
                                              mach_msg_type_name_t disposition, mach_port_t *previous) {
    return mine_host_mach_port_request_notification(task, name, id, sync, notify, disposition, previous);
}
kern_return_t task_threads(task_t task, thread_act_array_t *threads,
                           mach_msg_type_number_t *count) {
    return mine_host_task_threads(task, threads, count);
}
kern_return_t thread_get_state(thread_t thread, thread_state_flavor_t flavor, thread_state_t state,
                               mach_msg_type_number_t *count) {
    return mine_host_thread_get_state(thread, flavor, state, count);
}
kern_return_t thread_info(thread_act_t thread, thread_flavor_t flavor, thread_info_t info,
                          mach_msg_type_number_t *count) {
    return mine_host_thread_info(thread, flavor, info, count);
}
extern kern_return_t mine_host_make_memory_entry(task_t, memory_object_size_t *, memory_object_offset_t,
    vm_prot_t, mach_port_t *, mach_port_t);
extern kern_return_t mine_host_map_memory_entry(task_t, vm_address_t *, vm_size_t, vm_address_t, int,
    mach_port_t, memory_object_offset_t, boolean_t, vm_prot_t, vm_prot_t, vm_inherit_t);
kern_return_t mach_make_memory_entry_64(vm_map_t task, memory_object_size_t *size,
    memory_object_offset_t offset, vm_prot_t access, mach_port_t *handle, mach_port_t parent) {
    return mine_host_make_memory_entry(task, size, offset, access, handle, parent);
}
kern_return_t vm_map(vm_map_t task, vm_address_t *address, vm_size_t size, vm_address_t mask,
    int flags, mach_port_t handle, vm_offset_t offset, boolean_t copy, vm_prot_t current,
    vm_prot_t maximum, vm_inherit_t inheritance) {
    return mine_host_map_memory_entry(task, address, size, mask, flags, handle, offset, copy,
                                     current, maximum, inheritance);
}
kern_return_t mach_vm_map(vm_map_t task, mach_vm_address_t *address, mach_vm_size_t size,
    mach_vm_offset_t mask, int flags, mach_port_t handle, memory_object_offset_t offset,
    boolean_t copy, vm_prot_t current, vm_prot_t maximum, vm_inherit_t inheritance) {
    if (!address) return KERN_INVALID_ARGUMENT;
    vm_address_t at = flags & VM_FLAGS_ANYWHERE ? 0 : (vm_address_t)*address;
    kern_return_t result = vm_map(task, &at, size, mask, flags, handle, offset, copy, current, maximum, inheritance);
    if (result == KERN_SUCCESS) *address = at;
    return result;
}
kern_return_t vm_allocate(task_t task, vm_address_t *address, vm_size_t size, int flags) {
    return mine_host_vm_allocate(task, address, size, flags);
}
kern_return_t vm_deallocate(task_t task, vm_address_t address, vm_size_t size) {
    return mine_host_vm_deallocate(task, address, size);
}
kern_return_t vm_purgable_control(task_t task, vm_address_t address, vm_purgable_t control, int *state) {
    return mine_host_vm_purgable_control(task, address, control, state);
}
kern_return_t mach_vm_purgable_control(task_t task, mach_vm_address_t address, vm_purgable_t control,
                                      int *state) {
    return mine_host_vm_purgable_control(task, address, control, state);
}
kern_return_t mach_vm_allocate(task_t task, mach_vm_address_t *address, mach_vm_size_t size,
                               int flags) {
    /* These typedefs have the same representation on the supported x86_64 ABI. */
    vm_address_t value = (flags & VM_FLAGS_ANYWHERE) || !address ? 0 : *address;
    if (!address)
        return KERN_INVALID_ARGUMENT;
    kern_return_t result = mine_host_vm_allocate(task, &value, size, flags);
    if (!result)
        *address = value;
    return result;
}
kern_return_t mach_vm_deallocate(task_t task, mach_vm_address_t address, mach_vm_size_t size) {
    return mine_host_vm_deallocate(task, address, size);
}
kern_return_t vm_protect(task_t task, vm_address_t address, vm_size_t size, boolean_t maximum,
                         vm_prot_t protection) {
    return mine_host_vm_protect(task, address, size, maximum, protection);
}
kern_return_t mach_vm_protect(task_t task, mach_vm_address_t address, mach_vm_size_t size,
                              boolean_t maximum, vm_prot_t protection) {
    return mine_host_vm_protect(task, address, size, maximum, protection);
}
kern_return_t vm_remap(task_t task, vm_address_t *address, vm_size_t size, vm_address_t mask,
                       int flags, task_t source_task, vm_address_t source, boolean_t copy,
                       vm_prot_t *current, vm_prot_t *maximum, vm_inherit_t inheritance) {
    return mine_host_vm_remap(task, address, size, mask, flags, source_task, source, copy, current,
                              maximum, inheritance);
}
kern_return_t mach_vm_remap(task_t task, mach_vm_address_t *address, mach_vm_size_t size,
                            mach_vm_address_t mask, int flags, task_t source_task,
                            mach_vm_address_t source, boolean_t copy, vm_prot_t *current,
                            vm_prot_t *maximum, vm_inherit_t inheritance) {
    if (!address)
        return KERN_INVALID_ARGUMENT;
    vm_address_t value = (flags & VM_FLAGS_ANYWHERE) ? 0 : *address;
    kern_return_t result = mine_host_vm_remap(task, &value, size, mask, flags, source_task, source,
                                              copy, current, maximum, inheritance);
    if (!result)
        *address = value;
    return result;
}

#include <sys/mman.h>
#include <pthread.h>
extern void *mine_host_mmap(void *, size_t, int, int, int, off_t);
extern int mine_host_munmap(void *, size_t);
extern int mine_host_mprotect(void *, size_t, int);
extern int mine_host_msync(void *, size_t, int);
void *mmap(void *hint, size_t size, int prot, int flags, int fd, off_t offset) {
    return mine_host_mmap(hint, size, prot, flags, fd, offset);
}
int munmap(void *address, size_t size) {
    return mine_host_munmap(address, size);
}
int mprotect(void *address, size_t size, int protection) {
    return mine_host_mprotect(address, size, protection);
}
int msync_nocancel(void *address, size_t size, int flags) __asm("_msync$NOCANCEL");
int msync_nocancel(void *address, size_t size, int flags) {
    return mine_host_msync(address, size, flags);
}
int msync(void *address, size_t size, int flags) {
    pthread_testcancel();
    return msync_nocancel(address, size, flags);
}

extern mach_msg_return_t mine_host_mach_msg(mach_msg_header_t *, int, unsigned, unsigned,
                                            mach_port_t, unsigned, mach_port_t);
mach_msg_return_t mach_msg(mach_msg_header_t *message, mach_msg_option_t options,
                           mach_msg_size_t send_size, mach_msg_size_t receive_size,
                           mach_port_t receive, mach_msg_timeout_t timeout, mach_port_t notify) {
    return mine_host_mach_msg(message, options, send_size, receive_size, receive, timeout, notify);
}
#include "mach_message.inc"
extern kern_return_t mine_host_thread_policy(thread_act_t, policy_t, policy_base_t,
                                             mach_msg_type_number_t, boolean_t);
kern_return_t thread_policy(thread_act_t thread, policy_t policy, policy_base_t base,
                            mach_msg_type_number_t count, boolean_t set_limit) {
    return mine_host_thread_policy(thread, policy, base, count, set_limit);
}
extern kern_return_t mine_host_thread_policy_set(thread_act_t, thread_policy_flavor_t,
                                                 thread_policy_t, mach_msg_type_number_t);
extern kern_return_t mine_host_thread_policy_get(thread_act_t, thread_policy_flavor_t,
                                                 thread_policy_t, mach_msg_type_number_t *, boolean_t *);
kern_return_t thread_policy_set(thread_act_t thread, thread_policy_flavor_t flavor,
                                thread_policy_t policy, mach_msg_type_number_t count) {
    return mine_host_thread_policy_set(thread, flavor, policy, count);
}
kern_return_t thread_policy_get(thread_act_t thread, thread_policy_flavor_t flavor,
                                thread_policy_t policy, mach_msg_type_number_t *count,
                                boolean_t *get_default) {
    return mine_host_thread_policy_get(thread, flavor, policy, count, get_default);
}
