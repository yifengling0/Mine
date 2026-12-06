/* SPDX-License-Identifier: MIT */
#pragma once
#include <pthread.h>
#include <pthread/qos.h>

/* The attribute's public size is Darwin's; its opaque payload belongs to Mine. */
#define MINE_THREADATTR_SIGNATURE 0x4d494e4554484154L
struct thread_options {
    size_t stack_size, guard_size;
    int detached, explicit_schedule;
    struct mine_thread_schedule schedule;
    qos_class_t qos;
    int relative_priority, schedule_configured;
    void *stack_base;
};
_Static_assert(sizeof(struct thread_options) <= sizeof(((pthread_attr_t *)0)->opaque),
               "scheduler options must fit the Darwin pthread attribute");
extern __attribute__((visibility("hidden"))) const struct thread_options default_thread_options;
__attribute__((visibility("hidden"))) int thread_options(const pthread_attr_t *, struct thread_options *);
