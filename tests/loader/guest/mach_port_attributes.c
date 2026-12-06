/* SPDX-License-Identifier: MIT */
#include <mach/mach.h>
#include <pthread.h>
#include <stdio.h>

#define CHECK(condition) do { \
    if (!(condition)) { \
        fprintf(stderr, "Mach port line %d: %s\n", __LINE__, #condition); \
        return 1; \
    } \
} while (0)

static void *self_port(void *out) {
    *(mach_port_t *)out = mach_thread_self();
    return NULL;
}

static int check_objects(task_t task, mach_port_t port, mach_port_t set) {
    mach_vm_address_t address = ~0ULL;
    ipc_info_object_type_t type = 0;
    CHECK(mach_port_kobject(task, task, &type, &address) == KERN_SUCCESS);
    CHECK(type == IPC_OTYPE_TASK_CONTROL && !address);
    mach_port_t host = mach_host_self();
    CHECK(mach_port_kobject(task, host, &type, &address) == KERN_SUCCESS && type == IPC_OTYPE_HOST);
    CHECK(mach_port_deallocate(task, host) == KERN_SUCCESS);
    mach_port_t thread = mach_thread_self();
    CHECK(mach_port_kobject(task, thread, &type, &address) == KERN_SUCCESS && type == IPC_OTYPE_THREAD_CONTROL);
    CHECK(thread_terminate(thread) == KERN_DENIED && mach_port_deallocate(task, thread) == KERN_SUCCESS);
    unsigned legacy_type = 0, legacy_address = ~0U;
    CHECK(mach_port_kernel_object(task, port, &legacy_type, &legacy_address) == KERN_SUCCESS);
    CHECK(legacy_type == IPC_OTYPE_UNKNOWN && !legacy_address);
    CHECK(mach_port_kernel_object(task, port, &legacy_type, NULL) == KERN_SUCCESS);
    CHECK(mach_port_kobject(task, set, &type, &address) == KERN_INVALID_RIGHT);
    CHECK(type == IPC_OTYPE_THREAD_CONTROL);
    CHECK(mach_port_kobject(task, MACH_PORT_NULL, &type, &address) == KERN_INVALID_NAME);
    CHECK(mach_port_kobject(MACH_PORT_NULL, port, &type, &address) == KERN_INVALID_TASK);

    semaphore_t semaphore;
    CHECK(semaphore_create(task, &semaphore, SYNC_POLICY_FIFO, 0) == KERN_SUCCESS);
    CHECK(mach_port_kobject(task, semaphore, &type, &address) == KERN_SUCCESS && type == IPC_OTYPE_SEMAPHORE);
    CHECK(semaphore_destroy(task, semaphore) == KERN_SUCCESS);

    pthread_t worker;
    CHECK(pthread_create(&worker, NULL, self_port, &thread) == 0);
    CHECK(pthread_join(worker, NULL) == 0);
    mach_port_type_t rights = 0;
    mach_port_urefs_t refs = 0;
    CHECK(mach_port_type(task, thread, &rights) == KERN_SUCCESS && rights == MACH_PORT_TYPE_DEAD_NAME);
    CHECK(mach_port_get_refs(task, thread, MACH_PORT_RIGHT_DEAD_NAME, &refs) == KERN_SUCCESS && refs == 1);
    CHECK(mach_port_kobject(task, thread, &type, &address) == KERN_INVALID_RIGHT);
    CHECK(thread_terminate(thread) == MACH_SEND_INVALID_DEST);
    CHECK(mach_port_deallocate(task, thread) == KERN_SUCCESS);
    CHECK(mach_port_type(task, thread, &rights) == KERN_INVALID_NAME);
    return 0;
}

int main(void) {
    mach_port_t task = mach_task_self(), port = MACH_PORT_NULL, set = MACH_PORT_NULL;
    mach_port_options_t options = { .flags = MPO_INSERT_SEND_RIGHT | MPO_QLIMIT, .mpl = { 2 } };
    CHECK(mach_port_construct(task, &options, 123, &port) == KERN_SUCCESS);
    CHECK(mach_port_allocate(task, MACH_PORT_RIGHT_PORT_SET, &set) == KERN_SUCCESS);
    CHECK(check_objects(task, port, set) == 0);
    CHECK(mach_port_insert_member(task, port, set) == KERN_SUCCESS);
    mach_port_context_t context = 0;
    CHECK(mach_port_get_context(task, port, &context) == KERN_SUCCESS && context == 123);
    CHECK(mach_port_set_context(task, port, 987) == KERN_SUCCESS);
    CHECK(mach_port_get_context(task, port, &context) == KERN_SUCCESS && context == 987);

    mach_port_limits_t limits;
    mach_msg_type_number_t count = MACH_PORT_LIMITS_INFO_COUNT;
    CHECK(mach_port_get_attributes(task, port, MACH_PORT_LIMITS_INFO, (mach_port_info_t)&limits, &count) == KERN_SUCCESS);
    CHECK(limits.mpl_qlimit == 2 && count == MACH_PORT_LIMITS_INFO_COUNT);
    limits.mpl_qlimit = MACH_PORT_QLIMIT_MAX + 1;
    CHECK(mach_port_set_attributes(task, port, MACH_PORT_LIMITS_INFO, (mach_port_info_t)&limits, count) == KERN_INVALID_VALUE);
    limits.mpl_qlimit = 3;
    CHECK(mach_port_set_attributes(task, port, MACH_PORT_LIMITS_INFO, (mach_port_info_t)&limits, count) == KERN_SUCCESS);

    mach_msg_header_t message = {
        .msgh_bits = MACH_MSGH_BITS(MACH_MSG_TYPE_COPY_SEND, 0),
        .msgh_size = sizeof(message),
        .msgh_remote_port = port,
        .msgh_id = 42,
    };
    CHECK(mach_msg(&message, MACH_SEND_MSG, sizeof(message), 0, MACH_PORT_NULL, 0, MACH_PORT_NULL) == MACH_MSG_SUCCESS);
    mach_port_info_ext_t ext;
    count = MACH_PORT_INFO_EXT_COUNT;
    CHECK(mach_port_get_attributes(task, port, MACH_PORT_INFO_EXT, (mach_port_info_t)&ext, &count) == KERN_SUCCESS);
    CHECK(count == MACH_PORT_INFO_EXT_COUNT);
    CHECK(ext.mpie_status.mps_pset == 1 && ext.mpie_status.mps_qlimit == 3 &&
          ext.mpie_status.mps_msgcount == 1 && ext.mpie_status.mps_srights && ext.mpie_status.mps_mscount == 1);

    mach_port_name_array_t members = NULL;
    CHECK(mach_port_get_set_status(task, set, &members, &count) == KERN_SUCCESS);
    CHECK(count == 1 && members[0] == port);
    CHECK(vm_deallocate(task, (vm_address_t)members, count * sizeof(*members)) == KERN_SUCCESS);
    CHECK(mach_port_extract_member(task, port, set) == KERN_SUCCESS);
    CHECK(mach_port_get_set_status(task, set, &members, &count) == KERN_SUCCESS && count == 0);
    CHECK(mach_port_destroy(task, set) == KERN_SUCCESS);
    CHECK(mach_port_destroy(task, port) == KERN_SUCCESS);
    puts("Mach port rights, object types, queue limits, contexts and set membership passed");
    return 0;
}
