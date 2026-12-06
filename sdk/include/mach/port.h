/* SPDX-License-Identifier: MIT */
#ifndef MINE_MACH_PORT_H
#define MINE_MACH_PORT_H
#include "mach_types.h"
#define MACH_MSG_TYPE_COPY_SEND 19U
#define MACH_MSG_TYPE_MAKE_SEND 20U
#define MACH_PORT_NULL ((mach_port_t)0)
#define MACH_PORT_DEAD ((mach_port_t)~0U)
#define MACH_PORT_VALID(name) ((name) != MACH_PORT_NULL && (name) != MACH_PORT_DEAD)
#define MACH_PORT_RIGHT_SEND 0U
#define MACH_PORT_RIGHT_RECEIVE 1U
#define MACH_PORT_RIGHT_SEND_ONCE 2U
#define MACH_PORT_RIGHT_PORT_SET 3U
#define MACH_PORT_RIGHT_DEAD_NAME 4U
#define MACH_PORT_RIGHT_NUMBER 6U
#define MACH_PORT_TYPE(right) ((mach_port_type_t)(1U << ((right) + 16)))
#define MACH_PORT_TYPE_NONE 0U
#define MACH_PORT_TYPE_SEND MACH_PORT_TYPE(MACH_PORT_RIGHT_SEND)
#define MACH_PORT_TYPE_RECEIVE MACH_PORT_TYPE(MACH_PORT_RIGHT_RECEIVE)
#define MACH_PORT_TYPE_SEND_ONCE MACH_PORT_TYPE(MACH_PORT_RIGHT_SEND_ONCE)
#define MACH_PORT_TYPE_PORT_SET MACH_PORT_TYPE(MACH_PORT_RIGHT_PORT_SET)
#define MACH_PORT_TYPE_DEAD_NAME MACH_PORT_TYPE(MACH_PORT_RIGHT_DEAD_NAME)
#define MACH_PORT_TYPE_DNREQUEST ((mach_port_type_t)0x80000000U)

#define MACH_PORT_QLIMIT_DEFAULT 5U
#define MACH_PORT_QLIMIT_MAX 1024U
#define MPO_QLIMIT 0x02U
#define MPO_INSERT_SEND_RIGHT 0x10U
typedef uint64_t mach_port_context_t;
typedef natural_t mach_port_seqno_t;
typedef natural_t mach_port_mscount_t;
typedef natural_t mach_port_msgcount_t;
typedef natural_t mach_port_rights_t;
typedef mach_port_name_t *mach_port_name_array_t;
typedef int mach_port_flavor_t;
typedef integer_t *mach_port_info_t;
typedef natural_t ipc_info_object_type_t;
#define IPC_OTYPE_THREAD_CONTROL 1U
#define IPC_OTYPE_TASK_CONTROL 2U
#define IPC_OTYPE_HOST 3U
#define IPC_OTYPE_SEMAPHORE 23U
#define IPC_OTYPE_NAMED_ENTRY 28U
#define IPC_OTYPE_IOKIT_OBJECT 30U
#define IPC_OTYPE_FILEPORT 34U
#define IPC_OTYPE_UNKNOWN (~0U)
typedef struct mach_port_limits {
    mach_port_msgcount_t mpl_qlimit;
} mach_port_limits_t;
typedef struct mach_port_status {
    mach_port_rights_t mps_pset;
    mach_port_seqno_t mps_seqno;
    mach_port_mscount_t mps_mscount;
    mach_port_msgcount_t mps_qlimit;
    mach_port_msgcount_t mps_msgcount;
    mach_port_rights_t mps_sorights;
    boolean_t mps_srights;
    boolean_t mps_pdrequest;
    boolean_t mps_nsrequest;
    natural_t mps_flags;
} mach_port_status_t;
typedef struct mach_port_info_ext {
    mach_port_status_t mpie_status;
    mach_port_msgcount_t mpie_boost_cnt;
    uint32_t reserved[6];
} mach_port_info_ext_t;
#define MACH_PORT_LIMITS_INFO 1
#define MACH_PORT_RECEIVE_STATUS 2
#define MACH_PORT_DNREQUESTS_SIZE 3
#define MACH_PORT_INFO_EXT 7
#define MACH_PORT_LIMITS_INFO_COUNT ((natural_t)(sizeof(mach_port_limits_t) / sizeof(natural_t)))
#define MACH_PORT_RECEIVE_STATUS_COUNT ((natural_t)(sizeof(mach_port_status_t) / sizeof(natural_t)))
#define MACH_PORT_DNREQUESTS_SIZE_COUNT 1U
#define MACH_PORT_INFO_EXT_COUNT ((natural_t)(sizeof(mach_port_info_ext_t) / sizeof(natural_t)))
typedef struct mach_port_options {
    uint32_t flags;
    mach_port_limits_t mpl;
    uint64_t reserved[2];
} mach_port_options_t;
#endif
