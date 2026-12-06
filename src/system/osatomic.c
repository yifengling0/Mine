/* SPDX-License-Identifier: MIT */
#include <libkern/OSAtomic.h>
#include <os/lock.h>

int32_t OSAtomicAdd32Barrier(int32_t amount, volatile int32_t *value) {
    return __atomic_add_fetch(value, amount, __ATOMIC_SEQ_CST);
}
bool OSAtomicCompareAndSwap32Barrier(int32_t old, int32_t value, volatile int32_t *where) {
    return __atomic_compare_exchange_n(where, &old, value, false, __ATOMIC_SEQ_CST, __ATOMIC_SEQ_CST);
}
bool OSAtomicCompareAndSwapIntBarrier(int old, int value, volatile int *where) {
    return __atomic_compare_exchange_n(where, &old, value, false, __ATOMIC_SEQ_CST, __ATOMIC_SEQ_CST);
}
int32_t OSAtomicIncrement32Barrier(volatile int32_t *where) {
    return OSAtomicAdd32Barrier(1, where);
}
int32_t OSAtomicDecrement32Barrier(volatile int32_t *where) {
    return OSAtomicAdd32Barrier(-1, where);
}
int64_t OSAtomicIncrement64(volatile int64_t *where) {
    return __atomic_add_fetch(where, 1, __ATOMIC_RELAXED);
}
int64_t OSAtomicAdd64(int64_t amount, volatile int64_t *where) {
    return __atomic_add_fetch(where, amount, __ATOMIC_RELAXED);
}
void OSMemoryBarrier(void) {
    __atomic_thread_fence(__ATOMIC_SEQ_CST);
}

static void *volatile *queue_link(void *item, size_t offset) {
    return (void *volatile *)((char *)item + offset);
}

#if defined(__x86_64__) || defined(__arm64__)
#if defined(__x86_64__)
#define MINE_QUEUE_CAS __attribute__((target("cx16")))
#else
#define MINE_QUEUE_CAS
#endif
static inline unsigned __int128 queue_state(void *item, uint64_t generation) {
    return ((unsigned __int128)generation << 64) | (uintptr_t)item;
}

/* The generation makes a head removed and later re-enqueued discernible. */
MINE_QUEUE_CAS void OSAtomicEnqueue(OSQueueHead *queue, void *item, size_t offset) {
    volatile unsigned __int128 *state = (volatile unsigned __int128 *)queue;
    unsigned __int128 previous = __atomic_load_n(state, __ATOMIC_RELAXED);
    for (;;) {
        __atomic_store_n(queue_link(item, offset), (void *)(uintptr_t)previous, __ATOMIC_RELAXED);
        unsigned __int128 next = queue_state(item, (uint64_t)(previous >> 64) + 1);
        if (__atomic_compare_exchange_n(state, &previous, next, false, __ATOMIC_RELEASE, __ATOMIC_RELAXED))
            return;
    }
}
MINE_QUEUE_CAS void *OSAtomicDequeue(OSQueueHead *queue, size_t offset) {
    volatile unsigned __int128 *state = (volatile unsigned __int128 *)queue;
    unsigned __int128 previous = __atomic_load_n(state, __ATOMIC_ACQUIRE);
    for (;;) {
        void *item = (void *)(uintptr_t)previous;
        if (!item) return NULL;
        void *link = __atomic_load_n(queue_link(item, offset), __ATOMIC_RELAXED);
        unsigned __int128 next = queue_state(link, (uint64_t)(previous >> 64) + 1);
        if (__atomic_compare_exchange_n(state, &previous, next, false, __ATOMIC_ACQUIRE, __ATOMIC_ACQUIRE))
            return item;
    }
}
#undef MINE_QUEUE_CAS
#endif

_Static_assert(sizeof(((OSFifoQueueHead *)0)->opaque3) == sizeof(os_unfair_lock),
               "FIFO lock must occupy its ABI lock word");
static os_unfair_lock_t fifo_lock(OSFifoQueueHead *queue) {
    return (os_unfair_lock_t)(uintptr_t)&queue->opaque3;
}
void OSAtomicFifoEnqueue(OSFifoQueueHead *queue, void *item, size_t offset) {
    os_unfair_lock_t lock = fifo_lock(queue);
    os_unfair_lock_lock(lock);
    *queue_link(item, offset) = NULL;
    if (queue->opaque2) *queue_link(queue->opaque2, offset) = item;
    else queue->opaque1 = item;
    queue->opaque2 = item;
    os_unfair_lock_unlock(lock);
}
void *OSAtomicFifoDequeue(OSFifoQueueHead *queue, size_t offset) {
    os_unfair_lock_t lock = fifo_lock(queue);
    os_unfair_lock_lock(lock);
    void *item = queue->opaque1;
    if (item) {
        queue->opaque1 = *queue_link(item, offset);
        if (!queue->opaque1) queue->opaque2 = NULL;
    }
    os_unfair_lock_unlock(lock);
    return item;
}
