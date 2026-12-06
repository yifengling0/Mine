/* SPDX-License-Identifier: MIT
 * Mine declarations of the Darwin thread and cleanup layouts.
 * Native Linux pthread objects must never be stored here. */
#ifndef MINE_THREAD_ABI_H
#define MINE_THREAD_ABI_H
#include <stddef.h>
struct __darwin_pthread_handler_rec {
    void (*__routine)(void *);
    void *__arg;
    struct __darwin_pthread_handler_rec *__next;
};
/* XNU BASEPRI_DEFAULT and the public libpthread priority interval. */
enum { mine_thread_default_priority = 31, mine_thread_priority_span = 16 };
enum {
    mine_pthread_tsd_offset = 224,
    mine_pthread_tsd_slots = 768,
    mine_pthread_mig_reply_slot = 2,
    mine_pthread_static_key_first = 10,
    mine_pthread_dynamic_key_first = 256,
    mine_pthread_main_port = 0x103,
};
struct mine_thread_schedule {
    int policy, priority, quantum;
};
struct mine_thread_stack {
    void *base;
    size_t size;
    int detached, explicit_schedule;
    struct mine_thread_schedule schedule;
    unsigned qos;
    int relative_priority;
};
struct mine_pthread {
    long __sig;
    struct __darwin_pthread_handler_rec *__cleanup_stack;
    char __opaque[8176];
};
#endif
