/* SPDX-License-Identifier: MIT
 * Darwin's per-thread TSD and reserved slots. */
#ifndef MINE_PTHREAD_MACHDEP_H
#define MINE_PTHREAD_MACHDEP_H
#include <pthread.h>
#include <stdint.h>
#define _PTHREAD_TSD_SLOT_PTHREAD_SELF 0
#define _PTHREAD_TSD_SLOT_ERRNO 1
#define _PTHREAD_TSD_SLOT_MACH_THREAD_SELF 3
#define __PTK_FRAMEWORK_OBJC_KEY0 40
#define __PTK_FRAMEWORK_OBJC_KEY1 41
#define __PTK_FRAMEWORK_OBJC_KEY2 42
#define __PTK_FRAMEWORK_OBJC_KEY3 43
#define __PTK_FRAMEWORK_OBJC_KEY4 44
typedef pthread_mutex_t __darwin_pthread_mutex_t;
typedef pthread_rwlock_t __darwin_pthread_rwlock_t;
static inline int _pthread_has_direct_tsd(void) {
    return 1;
}
#if defined(__arm64__)
#if defined(MINE_ARM64_HOST_THREAD_SLOTS)
#ifdef __cplusplus
extern "C" {
#endif
extern void **mine_host_arm64_thread_slots(void);
#ifdef __cplusplus
}
#endif
static inline void **mine_pthread_direct_tsd(void) {
    return mine_host_arm64_thread_slots();
}
#else
static inline void **mine_pthread_direct_tsd(void) {
    uintptr_t table;
    __asm__ volatile("mrs %0, tpidrro_el0" : "=r"(table));
    return (void **)(table & ~(uintptr_t)7);
}
#endif
#endif
static inline void *_pthread_getspecific_direct(unsigned long slot) {
#if defined(__arm64__)
    return mine_pthread_direct_tsd()[slot];
#else
    void *value;
    __asm__ volatile("movq %%gs:(%1), %0" : "=r"(value) : "r"(slot * sizeof(void *)) : "memory");
    return value;
#endif
}
static inline int _pthread_setspecific_direct(unsigned long slot, void *value) {
#if defined(__arm64__)
    mine_pthread_direct_tsd()[slot] = value;
#else
    __asm__ volatile("movq %0, %%gs:(%1)" : : "r"(value), "r"(slot * sizeof(void *)) : "memory");
#endif
    return 0;
}
#endif
