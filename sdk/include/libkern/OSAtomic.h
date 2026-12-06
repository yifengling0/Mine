/* SPDX-License-Identifier: MIT */
#ifndef MINE_OSATOMIC_H
#define MINE_OSATOMIC_H
#include <stdbool.h>
#include <stddef.h>
#include <stdint.h>
#if __LP64__
#define MINE_OS_QUEUE_ALIGNMENT __attribute__((aligned(16)))
#else
#define MINE_OS_QUEUE_ALIGNMENT
#endif
typedef volatile struct {
    void *opaque1;
    long opaque2;
} MINE_OS_QUEUE_ALIGNMENT OSQueueHead;
typedef volatile struct {
    void *opaque1;
    void *opaque2;
    int opaque3;
} MINE_OS_QUEUE_ALIGNMENT OSFifoQueueHead;
#undef MINE_OS_QUEUE_ALIGNMENT
#define OS_ATOMIC_QUEUE_INIT { NULL, 0 }
#define OS_ATOMIC_FIFO_QUEUE_INIT { NULL, NULL, 0 }
#ifdef __cplusplus
extern "C" {
#endif
int32_t OSAtomicAdd32Barrier(int32_t, volatile int32_t *);
bool OSAtomicCompareAndSwap32Barrier(int32_t, int32_t, volatile int32_t *);
bool OSAtomicCompareAndSwapIntBarrier(int, int, volatile int *);
int32_t OSAtomicIncrement32Barrier(volatile int32_t *);
int32_t OSAtomicDecrement32Barrier(volatile int32_t *);
int64_t OSAtomicIncrement64(volatile int64_t *);
int64_t OSAtomicAdd64(int64_t, volatile int64_t *);
void OSAtomicEnqueue(OSQueueHead *, void *, size_t);
void *OSAtomicDequeue(OSQueueHead *, size_t);
void OSAtomicFifoEnqueue(OSFifoQueueHead *, void *, size_t);
void *OSAtomicFifoDequeue(OSFifoQueueHead *, size_t);
void OSMemoryBarrier(void);
#ifdef __cplusplus
}
#endif
static inline bool OSAtomicCompareAndSwapLong(long old, long value, volatile long *where) {
    return __atomic_compare_exchange_n(where, &old, value, false, __ATOMIC_RELAXED, __ATOMIC_RELAXED);
}
static inline bool OSAtomicCompareAndSwapPtr(void *old, void *value, void *volatile *where) {
    return __atomic_compare_exchange_n(where, &old, value, false, __ATOMIC_RELAXED, __ATOMIC_RELAXED);
}
static inline bool OSAtomicCompareAndSwapPtrBarrier(void *old, void *value, void *volatile *where) {
    return __atomic_compare_exchange_n(where, &old, value, false, __ATOMIC_SEQ_CST, __ATOMIC_SEQ_CST);
}
static inline int32_t OSAtomicOr32Barrier(uint32_t bits, volatile uint32_t *where) {
    return __atomic_or_fetch(where, bits, __ATOMIC_SEQ_CST);
}
static inline int32_t OSAtomicXor32Barrier(uint32_t bits, volatile uint32_t *where) {
    return __atomic_xor_fetch(where, bits, __ATOMIC_SEQ_CST);
}
#endif
