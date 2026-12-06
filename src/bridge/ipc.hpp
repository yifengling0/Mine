// SPDX-License-Identifier: MIT
#pragma once
#include "vm.hpp"
#include <memory>
#include <utility>
#include <vector>
namespace mine {
audit_token_t ipc_self_audit_token();
// Odd names identify pthread endpoints. Reserve even names after the task
// bootstrap endpoint for task-owned receive rights.
inline bool ipc_name(mach_port_t name) {
    return name >= 0x104 && !(name & 1);
}
kern_return_t ipc_type(mach_port_t, mach_port_type_t *);
void ipc_port_types(std::vector<std::pair<mach_port_t, mach_port_type_t>> &);
kern_return_t ipc_refs(mach_port_t, mach_port_right_t, mach_port_urefs_t *);
kern_return_t ipc_port_object_type(mach_port_t, ipc_info_object_type_t *);
kern_return_t ipc_drop_send(mach_port_t);
kern_return_t ipc_copy_send(mach_port_t);
int ipc_fileport_makeport(int, mach_port_t *);
int ipc_fileport_makefd(mach_port_t);
kern_return_t ipc_allocate(task_t, mach_port_right_t, mach_port_t *);
kern_return_t ipc_get_port_attributes(task_t, mach_port_name_t, mach_port_flavor_t, mach_port_info_t,
                                      mach_msg_type_number_t *);
kern_return_t ipc_set_port_attributes(task_t, mach_port_name_t, mach_port_flavor_t, mach_port_info_t,
                                      mach_msg_type_number_t);
kern_return_t ipc_get_port_set_status(task_t, mach_port_name_t, mach_port_name_array_t *,
                                      mach_msg_type_number_t *, bool translated);
kern_return_t ipc_peek(task_t, mach_port_t, mach_msg_trailer_type_t, mach_port_seqno_t *,
                       mach_msg_size_t *, mach_msg_id_t *, mach_msg_trailer_info_t,
                       mach_msg_type_number_t *);
kern_return_t ipc_insert_right(task_t, mach_port_t, mach_port_t, unsigned);
kern_return_t ipc_extract_right(task_t, mach_port_t, mach_msg_type_name_t, mach_port_t *,
                                mach_msg_type_name_t *);
kern_return_t ipc_destroy(task_t, mach_port_t);
kern_return_t ipc_modify_refs(task_t, mach_port_t, mach_port_right_t, int32_t);
kern_return_t ipc_request_notification(task_t, mach_port_t, mach_msg_id_t, mach_port_mscount_t,
                                       mach_port_t, mach_msg_type_name_t, mach_port_t *);
mach_msg_return_t ipc_message(mach_msg_header_t *, int, unsigned, unsigned, mach_port_t,
                             unsigned, mach_port_t);
struct IpcGuestMemory {
    void *context;
    bool (*copy)(void *, uintptr_t, void *, size_t);
    void (*discard)(void *, const IpcVmDiscard &, uintptr_t, size_t);
};
bool ipc_copy_memory(uintptr_t source, void *destination, size_t);
mach_msg_return_t ipc_translated_message(mach_msg_header_t *, int, unsigned, unsigned, mach_port_t,
                                        unsigned, mach_port_t, const IpcGuestMemory &);
int dispatch_mach_recv_validate(uintptr_t);
int dispatch_mach_send_open(uintptr_t);
int dispatch_mach_send_close(mach_port_t, int);
// Host-backed objects use the same task namespace and send-right accounting.
// The owner lives until its last right and any in-flight operation are released.
mach_port_t ipc_reference(const void *domain, std::shared_ptr<void> owner);
mach_port_t ipc_reference(const void *domain, std::shared_ptr<void> owner, ipc_info_object_type_t type);
std::shared_ptr<void> ipc_owner(mach_port_t,const void *domain);
int ipc_open_receive_watch(mach_port_t);
int ipc_close_receive_watch(int);
mach_port_t ipc_ready_port(mach_port_t);
mach_msg_return_t ipc_try_receive(mach_port_t, int, mach_msg_header_t *, mach_msg_size_t,
                                  mach_port_t *, size_t *, bool translated = false);
// Thread-owned names hold their registry lock over checking the right and attaching
// the watch, so an exit racing source creation delivers exactly one terminal event.
enum class SendRightEvent : uint64_t { dead = 1, deleted = 2 };
int ipc_attach_external_send_watch(mach_port_t name, bool already_dead);
void ipc_external_send_event(mach_port_t name, SendRightEvent event);
int thread_open_send_watch(mach_port_t name);
kern_return_t thread_modify_send_refs(mach_port_t, mach_port_right_t, int32_t);
uintptr_t ipc_symbol(const std::string &);
} // namespace mine
