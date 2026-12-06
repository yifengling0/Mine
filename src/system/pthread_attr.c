/* SPDX-License-Identifier: MIT */
#include "pthread_attr.h"
#include <errno.h>
#include <mach/vm_param.h>
#include <stdint.h>
#include <string.h>

const struct thread_options default_thread_options = {
    512 * 1024, PAGE_SIZE, PTHREAD_CREATE_JOINABLE, 0, {SCHED_OTHER, mine_thread_default_priority, 10},
    QOS_CLASS_UNSPECIFIED, 0, 0, NULL
};
static void copy_sched_param(struct sched_param *out, const struct mine_thread_schedule *source) {
    out->sched_priority = source->priority;
    memcpy(out->__opaque, &source->quantum, sizeof(source->quantum));
}
static void read_sched_param(struct mine_thread_schedule *out, const struct sched_param *source) {
    out->priority = source->sched_priority;
    memcpy(&out->quantum, source->__opaque, sizeof(out->quantum));
}
int sched_get_priority_min(int policy) {
    (void)policy; /* Darwin libpthread reports one range for all policies. */
    return mine_thread_default_priority - mine_thread_priority_span;
}
int sched_get_priority_max(int policy) {
    (void)policy;
    return mine_thread_default_priority + mine_thread_priority_span;
}
int thread_options(const pthread_attr_t *attr, struct thread_options *out) {
    if (!attr || attr->signature != MINE_THREADATTR_SIGNATURE)
        return 22;
    memcpy(out, attr->opaque, sizeof(*out));
    // Attributes created by earlier runtimes have zeroes beyond detach state.
    if (!out->schedule.policy)
        out->schedule = default_thread_options.schedule;
    return 0;
}
int pthread_attr_getinheritsched(const pthread_attr_t *attr, int *mode) {
    struct thread_options options;
    if (!mode || thread_options(attr, &options))
        return 22;
    *mode = options.explicit_schedule ? PTHREAD_EXPLICIT_SCHED : PTHREAD_INHERIT_SCHED;
    return 0;
}
int pthread_attr_setinheritsched(pthread_attr_t *attr, int mode) {
    struct thread_options options;
    if ((mode != PTHREAD_INHERIT_SCHED && mode != PTHREAD_EXPLICIT_SCHED) ||
        thread_options(attr, &options))
        return 22;
    if (mode == PTHREAD_EXPLICIT_SCHED && options.qos != QOS_CLASS_UNSPECIFIED) return EINVAL;
    options.explicit_schedule = mode == PTHREAD_EXPLICIT_SCHED;
    memcpy(attr->opaque, &options, sizeof(options));
    return 0;
}
int pthread_attr_getschedpolicy(const pthread_attr_t *attr, int *policy) {
    struct thread_options options;
    if (!policy || thread_options(attr, &options))
        return 22;
    *policy = options.schedule.policy;
    return 0;
}
int pthread_attr_setschedpolicy(pthread_attr_t *attr, int policy) {
    struct thread_options options;
    if ((policy != SCHED_OTHER && policy != SCHED_RR && policy != SCHED_FIFO) ||
        thread_options(attr, &options))
        return 22;
    options.schedule.policy = policy;
    options.schedule_configured = 1;
    options.qos = QOS_CLASS_UNSPECIFIED;
    options.relative_priority = 0;
    memcpy(attr->opaque, &options, sizeof(options));
    return 0;
}
int pthread_attr_getschedparam(const pthread_attr_t *attr, struct sched_param *param) {
    struct thread_options options;
    if (!param || thread_options(attr, &options))
        return 22;
    copy_sched_param(param, &options.schedule);
    return 0;
}
int pthread_attr_setschedparam(pthread_attr_t *attr, const struct sched_param *param) {
    struct thread_options options;
    if (!param || thread_options(attr, &options))
        return 22;
    read_sched_param(&options.schedule, param);
    options.schedule_configured = 1;
    options.qos = QOS_CLASS_UNSPECIFIED;
    options.relative_priority = 0;
    memcpy(attr->opaque, &options, sizeof(options));
    return 0;
}
int pthread_attr_init(pthread_attr_t *attr) {
    if (!attr)
        return 22;
    struct thread_options options = default_thread_options;
    memset(attr, 0, sizeof(*attr));
    attr->signature = MINE_THREADATTR_SIGNATURE;
    memcpy(attr->opaque, &options, sizeof(options));
    return 0;
}
int pthread_attr_destroy(pthread_attr_t *attr) {
    if (!attr || attr->signature != MINE_THREADATTR_SIGNATURE)
        return 22;
    attr->signature = 0;
    return 0;
}
int pthread_attr_setdetachstate(pthread_attr_t *attr, int state) {
    struct thread_options options;
    if ((state != 1 && state != 2) || thread_options(attr, &options))
        return 22;
    options.detached = state;
    memcpy(attr->opaque, &options, sizeof(options));
    return 0;
}
int pthread_attr_getdetachstate(const pthread_attr_t *attr, int *state) {
    struct thread_options options;
    if (!state || thread_options(attr, &options))
        return 22;
    *state = options.detached;
    return 0;
}
int pthread_attr_setstacksize(pthread_attr_t *attr, size_t size) {
    struct thread_options options;
    if (size < PTHREAD_STACK_MIN || (size & PAGE_MASK) || thread_options(attr, &options))
        return 22;
    options.stack_size = size;
    memcpy(attr->opaque, &options, sizeof(options));
    return 0;
}
int pthread_attr_getstacksize(const pthread_attr_t *attr, size_t *size) {
    struct thread_options options;
    if (!size || thread_options(attr, &options))
        return 22;
    *size = options.stack_size;
    return 0;
}
int pthread_attr_setstack(pthread_attr_t *attr, void *base, size_t size) {
    struct thread_options options;
    if (!base || ((uintptr_t)base & PAGE_MASK) || size < PTHREAD_STACK_MIN ||
        (size & PAGE_MASK) || size > UINTPTR_MAX - (uintptr_t)base || thread_options(attr, &options))
        return EINVAL;
    options.stack_base = base;
    options.stack_size = size;
    memcpy(attr->opaque, &options, sizeof(options));
    return 0;
}
int pthread_attr_getstack(const pthread_attr_t *attr, void **base, size_t *size) {
    struct thread_options options;
    if (!base || !size || thread_options(attr, &options)) return EINVAL;
    *base = options.stack_base;
    *size = options.stack_size;
    return 0;
}
int pthread_attr_setguardsize(pthread_attr_t *attr, size_t size) {
    struct thread_options options;
    if ((size & PAGE_MASK) || thread_options(attr, &options))
        return 22;
    options.guard_size = size;
    memcpy(attr->opaque, &options, sizeof(options));
    return 0;
}
int pthread_attr_getguardsize(const pthread_attr_t *attr, size_t *size) {
    struct thread_options options;
    if (!size || thread_options(attr, &options))
        return 22;
    *size = options.guard_size;
    return 0;
}
int pthread_attr_setscope(pthread_attr_t *attr, int scope) {
    struct thread_options options;
    if ((scope != 1 && scope != 2) || thread_options(attr, &options))
        return 22;
    return 0;
}
int pthread_attr_set_qos_class_np(pthread_attr_t *attr, qos_class_t qos, int relative) {
    struct thread_options options;
    if (thread_options(attr, &options) || options.schedule_configured || options.explicit_schedule) return EINVAL;
    if (relative < QOS_MIN_RELATIVE_PRIORITY || relative > 0 ||
        (qos != QOS_CLASS_BACKGROUND && qos != QOS_CLASS_UTILITY && qos != QOS_CLASS_DEFAULT &&
         qos != QOS_CLASS_USER_INITIATED && qos != QOS_CLASS_USER_INTERACTIVE)) {
        qos = QOS_CLASS_UNSPECIFIED;
        relative = 0;
    }
    options.qos = qos;
    options.relative_priority = relative;
    memcpy(attr->opaque, &options, sizeof(options));
    return 0;
}
int pthread_attr_get_qos_class_np(pthread_attr_t *attr, qos_class_t *qos, int *relative) {
    struct thread_options options;
    if (thread_options(attr, &options)) return EINVAL;
    if (qos) *qos = options.qos;
    if (relative) *relative = options.relative_priority;
    return 0;
}
