/* SPDX-License-Identifier: MIT -- independently declared Darwin thread exception ABI. */
#ifndef MINE_MACH_THREAD_ACT_H
#define MINE_MACH_THREAD_ACT_H
#include "exception_types.h"
#include "kern_return.h"
#include "policy.h"
#include "thread_info.h"
#include "thread_policy.h"
#ifdef __cplusplus
extern "C" {
#endif
kern_return_t thread_info(thread_act_t, thread_flavor_t, thread_info_t, mach_msg_type_number_t *);
kern_return_t thread_suspend(thread_act_t);
kern_return_t thread_resume(thread_act_t);
kern_return_t thread_terminate(thread_act_t);
kern_return_t thread_get_exception_ports(thread_act_t, exception_mask_t, exception_mask_array_t,
    mach_msg_type_number_t *, exception_handler_array_t, exception_behavior_array_t, exception_flavor_array_t);
kern_return_t thread_set_exception_ports(thread_act_t, exception_mask_t, mach_port_t,
    exception_behavior_t, thread_state_flavor_t);
kern_return_t thread_swap_exception_ports(thread_act_t, exception_mask_t, mach_port_t,
    exception_behavior_t, thread_state_flavor_t, exception_mask_array_t, mach_msg_type_number_t *,
    exception_handler_array_t, exception_behavior_array_t, exception_flavor_array_t);
kern_return_t thread_policy(thread_act_t, policy_t, policy_base_t, mach_msg_type_number_t, boolean_t);
kern_return_t thread_policy_set(thread_act_t, thread_policy_flavor_t, thread_policy_t, mach_msg_type_number_t);
kern_return_t thread_policy_get(thread_act_t, thread_policy_flavor_t, thread_policy_t, mach_msg_type_number_t *, boolean_t *);
#ifdef __cplusplus
}
#endif
#endif
