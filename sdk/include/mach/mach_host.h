/* SPDX-License-Identifier: MIT */
#pragma once
#include "host_info.h"
#include "kern_return.h"
#ifdef __cplusplus
extern "C" {
#endif
mach_port_t mach_host_self(void);
kern_return_t host_info(host_t, host_flavor_t, host_info_t, mach_msg_type_number_t *);
kern_return_t host_page_size(host_t, vm_size_t *);
kern_return_t host_statistics(host_t, host_flavor_t, host_info_t, mach_msg_type_number_t *);
kern_return_t host_statistics64(host_t, host_flavor_t, host_info64_t, mach_msg_type_number_t *);
kern_return_t host_processor_info(host_t, int, natural_t *, integer_t **, mach_msg_type_number_t *);
#ifdef __cplusplus
}
#endif
