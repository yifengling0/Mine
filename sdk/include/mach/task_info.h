/* SPDX-License-Identifier: MIT -- x86_64 Mach task information is four-byte packed. */
#pragma once
#include "kern_return.h"
#include "message.h"
#include "time_value.h"
#include <stddef.h>
typedef integer_t task_flavor_t, *task_info_t;
enum { TASK_THREAD_TIMES_INFO=3, TASK_BASIC_INFO_64=5, TASK_AUDIT_TOKEN=15, MACH_TASK_BASIC_INFO=20, TASK_VM_INFO=23 };
#pragma pack(push,4)
typedef struct task_basic_info_64 {
    integer_t suspend_count;
    mach_vm_size_t virtual_size, resident_size;
    time_value_t user_time, system_time;
    integer_t policy;
} task_basic_info_64_data_t, *task_basic_info_64_t;
typedef struct mach_task_basic_info {
    mach_vm_size_t virtual_size, resident_size, resident_size_max;
    time_value_t user_time, system_time;
    integer_t policy, suspend_count;
} mach_task_basic_info_data_t, *mach_task_basic_info_t;
typedef struct task_thread_times_info { time_value_t user_time, system_time; } task_thread_times_info_data_t;
typedef struct task_vm_info {
    mach_vm_size_t virtual_size;
    integer_t region_count, page_size;
    mach_vm_size_t resident_size, resident_size_peak, device, device_peak, internal, internal_peak,
        external, external_peak, reusable, reusable_peak, purgeable_volatile_pmap, purgeable_volatile_resident,
        purgeable_volatile_virtual, compressed, compressed_peak, compressed_lifetime, phys_footprint;
    mach_vm_address_t min_address, max_address;
    int64_t ledger_phys_footprint_peak, ledger_purgeable_nonvolatile, ledger_purgeable_novolatile_compressed,
        ledger_purgeable_volatile, ledger_purgeable_volatile_compressed, ledger_tag_network_nonvolatile,
        ledger_tag_network_nonvolatile_compressed, ledger_tag_network_volatile, ledger_tag_network_volatile_compressed,
        ledger_tag_media_footprint, ledger_tag_media_footprint_compressed, ledger_tag_media_nofootprint,
        ledger_tag_media_nofootprint_compressed, ledger_tag_graphics_footprint, ledger_tag_graphics_footprint_compressed,
        ledger_tag_graphics_nofootprint, ledger_tag_graphics_nofootprint_compressed, ledger_tag_neural_footprint,
        ledger_tag_neural_footprint_compressed, ledger_tag_neural_nofootprint, ledger_tag_neural_nofootprint_compressed;
    uint64_t limit_bytes_remaining;
    integer_t decompressions;
    int64_t ledger_swapins, ledger_tag_neural_nofootprint_total, ledger_tag_neural_nofootprint_peak;
} task_vm_info_data_t, *task_vm_info_t;
#pragma pack(pop)
#define TASK_BASIC_INFO_64_COUNT (sizeof(task_basic_info_64_data_t)/sizeof(natural_t))
#define MACH_TASK_BASIC_INFO_COUNT (sizeof(mach_task_basic_info_data_t)/sizeof(natural_t))
#define TASK_THREAD_TIMES_INFO_COUNT (sizeof(task_thread_times_info_data_t)/sizeof(natural_t))
#define TASK_AUDIT_TOKEN_COUNT (sizeof(audit_token_t)/sizeof(natural_t))
#define TASK_VM_INFO_REV0_COUNT (offsetof(task_vm_info_data_t,phys_footprint)/sizeof(natural_t))
#define TASK_VM_INFO_REV1_COUNT (offsetof(task_vm_info_data_t,min_address)/sizeof(natural_t))
#define TASK_VM_INFO_REV2_COUNT (offsetof(task_vm_info_data_t,ledger_phys_footprint_peak)/sizeof(natural_t))
#define TASK_VM_INFO_REV3_COUNT (offsetof(task_vm_info_data_t,limit_bytes_remaining)/sizeof(natural_t))
#define TASK_VM_INFO_REV4_COUNT (offsetof(task_vm_info_data_t,decompressions)/sizeof(natural_t))
#define TASK_VM_INFO_REV5_COUNT (offsetof(task_vm_info_data_t,ledger_swapins)/sizeof(natural_t))
#define TASK_VM_INFO_REV6_COUNT (offsetof(task_vm_info_data_t,ledger_tag_neural_nofootprint_total)/sizeof(natural_t))
#define TASK_VM_INFO_COUNT (sizeof(task_vm_info_data_t)/sizeof(natural_t))
#ifdef __cplusplus
extern "C" {
#endif
kern_return_t task_info(task_t, task_flavor_t, task_info_t, mach_msg_type_number_t *);
#ifdef __cplusplus
}
#endif
