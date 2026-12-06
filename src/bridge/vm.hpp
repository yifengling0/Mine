// SPDX-License-Identifier: MIT
#pragma once
#include "../../sdk/include/mach/mach.h"
#include <memory>
#include <span>
#include <string>

namespace mine {
inline constexpr mach_port_t current_task_port = 0x101;
// Guest image maps, vm_allocate, POSIX mmap and vm_remap aliases.
// The guest VA arena is on by default so inclusive SUD has one interval.
// MINE_GUEST_VA_ARENA=0 keeps scattered maps. Native object anchors stay outside.
// prepare_guest_arena never throws; a failed default reservation stays off.
bool prepare_guest_arena(uintptr_t *base, uintptr_t *size);
struct VMForkState;
int vm_fork_prepare(VMForkState *&);
void vm_fork_finish(VMForkState *, bool child);
kern_return_t make_memory_entry(task_t, uint64_t *, uint64_t, vm_prot_t, mach_port_t *, mach_port_t,
                                size_t page_size);
kern_return_t map_memory_entry(task_t, uintptr_t *, uintptr_t, uintptr_t, int, mach_port_t, uint64_t,
                               boolean_t, vm_prot_t, vm_prot_t, vm_inherit_t, size_t page_size);
kern_return_t allocate_guest_vm(task_t, vm_address_t *, vm_size_t, int);
kern_return_t allocate_translated_vm(task_t, vm_address_t *, vm_size_t, int);
kern_return_t allocate_purgeable_heap(vm_address_t *, vm_size_t, size_t alignment, bool arm64);
kern_return_t control_guest_purgeable(task_t, mach_vm_address_t, vm_purgable_t, int *);
size_t purge_volatile_mappings(bool heap_only, size_t goal);
kern_return_t deallocate_guest_vm(task_t, vm_address_t, vm_size_t);
struct IpcVmDiscard;
std::shared_ptr<const IpcVmDiscard> prepare_ipc_vm_discard(uintptr_t start, uintptr_t end);
bool discard_ipc_vm_source(const IpcVmDiscard &);
uintptr_t map_ipc_vm_snapshot(int fd, size_t length, bool translated);
kern_return_t protect_guest_vm(task_t, vm_address_t, vm_size_t, boolean_t, vm_prot_t);
kern_return_t remap_guest_vm(task_t, vm_address_t *, vm_size_t, vm_address_t, int, task_t, vm_address_t,
                             boolean_t, vm_prot_t *, vm_prot_t *, vm_inherit_t,
                             size_t page_size = 4096);
kern_return_t allocate_image_vm(vm_address_t *, vm_size_t, size_t alignment = 4096,
                                bool translated = false);
kern_return_t protect_image_vm(vm_address_t, vm_size_t, vm_prot_t, vm_prot_t);
bool readonly_guest_vm(uintptr_t, size_t);
bool guest_executable_matches(uintptr_t, size_t, std::span<const uint8_t>);
bool translated_vm_region(uintptr_t address, uintptr_t &start, uintptr_t &end, unsigned &access);
bool translated_vm_range(uintptr_t address, size_t size, unsigned required,
                         uintptr_t &start, uintptr_t &end, unsigned &access);
bool next_translated_vm_region(uintptr_t address, uintptr_t &start, uintptr_t &end);
void *map_translated_posix(void *, size_t, int, int, int, int64_t);
int unmap_translated_posix(void *, size_t);
int protect_translated_posix(void *, size_t, int);
int sync_translated_posix(void *, size_t, int);
int guest_memory_residency(uintptr_t, size_t, char *, size_t);
uintptr_t vm_symbol(const std::string &);
} // namespace mine
