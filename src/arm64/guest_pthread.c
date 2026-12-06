/* SPDX-License-Identifier: MIT */
#define MINE_ARM64_HOST_THREAD_SLOTS 1
#include <System/pthread_machdep.h>
#include <mach/mig.h>
#include <errno.h>
#include <stdint.h>
#include "../system/pthread_attr.h"

struct Key {
    int allocated;
    void (*destructor)(void *);
};
static struct Key keys[mine_pthread_tsd_slots];
static pthread_mutex_t keysLock = PTHREAD_MUTEX_INITIALIZER;
static _Thread_local int threadExiting;

extern int mine_host_arm64_thread_id(pthread_t, unsigned long long *);
extern int mine_host_arm64_get_thread_name(pthread_t, char *, size_t);
extern int mine_host_arm64_set_thread_name(const char *);
extern int mine_host_arm64_thread_create(pthread_t *, void *(*)(void *), void *, size_t, size_t, int);
extern int mine_host_arm64_thread_create_scheduled(pthread_t *, void *(*)(void *), void *, size_t, size_t,
                                                  int, const struct mine_thread_schedule *);
extern int mine_host_arm64_thread_create_qos(pthread_t *, void *(*)(void *), void *, size_t, size_t,
                                            int, qos_class_t, int);
extern int mine_host_arm64_thread_create_on_stack(pthread_t *, void *(*)(void *), void *,
                                                 const struct mine_thread_stack *);
extern int mine_host_arm64_thread_join(pthread_t, void **);
extern int mine_host_arm64_thread_detach(pthread_t);
extern _Noreturn void mine_host_arm64_thread_exit(void *);
extern int mine_host_arm64_setcancelstate(int, int *);
extern pthread_t mine_host_arm64_main_thread(void);
extern int mine_host_arm64_is_threaded(void);
extern uintptr_t mine_host_arm64_thread_stack(pthread_t, int);
extern mach_port_t mine_host_arm64_thread_port(pthread_t);
extern pthread_t mine_host_arm64_thread_from_port(mach_port_t);
extern void mine_host_arm64_clear_thread_key(unsigned);
extern int mine_host_arm64_lock_wait(uint32_t *, uint32_t);
extern int mine_host_arm64_lock_wake_all(uint32_t *);
extern uintptr_t mine_host_arm64_authenticate_callback(uintptr_t);

pthread_t pthread_self(void) {
    return _pthread_getspecific_direct(_PTHREAD_TSD_SLOT_PTHREAD_SELF);
}
int pthread_equal(pthread_t a, pthread_t b) { return a == b; }
int pthread_main_np(void) { return pthread_self() == pthread_main_thread_np(); }
pthread_t pthread_main_thread_np(void) { return mine_host_arm64_main_thread(); }
int pthread_is_threaded_np(void) { return mine_host_arm64_is_threaded(); }
int pthread_self_is_exiting_np(void) { return threadExiting; }
mach_port_t pthread_mach_thread_np(pthread_t thread) {
    return thread == pthread_self()
        ? (mach_port_t)(uintptr_t)_pthread_getspecific_direct(_PTHREAD_TSD_SLOT_MACH_THREAD_SELF)
        : mine_host_arm64_thread_port(thread);
}
pthread_t pthread_from_mach_thread_np(mach_port_t port) {
    return mine_host_arm64_thread_from_port(port);
}
int pthread_threadid_np(pthread_t thread, unsigned long long *id) {
    return mine_host_arm64_thread_id(thread, id);
}
int pthread_getname_np(pthread_t thread, char *buffer, size_t capacity) {
    return mine_host_arm64_get_thread_name(thread, buffer, capacity);
}
int pthread_setname_np(const char *name) { return mine_host_arm64_set_thread_name(name); }
size_t pthread_get_stacksize_np(pthread_t thread) { return mine_host_arm64_thread_stack(thread, 0); }
void *pthread_get_stackaddr_np(pthread_t thread) { return (void *)mine_host_arm64_thread_stack(thread, 1); }

int pthread_create(pthread_t *thread, const pthread_attr_t *attr, void *(*function)(void *), void *arg) {
    struct thread_options options = default_thread_options;
    if (attr && thread_options(attr, &options)) return EINVAL;
    if (options.stack_base) {
        const struct mine_thread_stack stack = {options.stack_base, options.stack_size,
            options.detached, options.explicit_schedule, options.schedule, options.qos,
            options.relative_priority};
        return mine_host_arm64_thread_create_on_stack(thread, function, arg, &stack);
    }
    if (options.explicit_schedule)
        return mine_host_arm64_thread_create_scheduled(thread, function, arg, options.stack_size,
            options.guard_size, options.detached == PTHREAD_CREATE_DETACHED, &options.schedule);
    if (options.qos != QOS_CLASS_UNSPECIFIED)
        return mine_host_arm64_thread_create_qos(thread, function, arg, options.stack_size,
            options.guard_size, options.detached == PTHREAD_CREATE_DETACHED, options.qos,
            options.relative_priority);
    return mine_host_arm64_thread_create(thread, function, arg, options.stack_size,
                                        options.guard_size, options.detached == PTHREAD_CREATE_DETACHED);
}
int pthread_join(pthread_t thread, void **result) {
    pthread_testcancel();
    int error = mine_host_arm64_thread_join(thread, result);
    pthread_testcancel();
    return error;
}
int pthread_detach(pthread_t thread) { return mine_host_arm64_thread_detach(thread); }
void pthread_exit(void *result) {
    threadExiting = 1;
    mine_host_arm64_setcancelstate(PTHREAD_CANCEL_DISABLE, NULL);
    pthread_t thread = pthread_self();
    while (thread->__cleanup_stack) {
        struct __darwin_pthread_handler_rec *handler = thread->__cleanup_stack;
        thread->__cleanup_stack = handler->__next;
        handler->__routine(handler->__arg);
    }
    mine_host_arm64_thread_exit(result);
}

/* Keep slots in the Darwin pthread object for inlined TPIDRRO_EL0 access. */
int pthread_key_init_np(int key, void (*destructor)(void *)) {
    if (key < mine_pthread_static_key_first || key >= mine_pthread_dynamic_key_first) return EINVAL;
    pthread_mutex_lock(&keysLock);
    if (!keys[key].allocated) keys[key] = (struct Key){1, destructor};
    pthread_mutex_unlock(&keysLock);
    return 0;
}
int pthread_key_create(pthread_key_t *key, void (*destructor)(void *)) {
    if (!key) return EINVAL;
    pthread_mutex_lock(&keysLock);
    for (size_t slot = mine_pthread_dynamic_key_first; slot < mine_pthread_tsd_slots; ++slot) {
        if (keys[slot].allocated) continue;
        keys[slot] = (struct Key){1, destructor};
        *key = slot;
        pthread_mutex_unlock(&keysLock);
        return 0;
    }
    pthread_mutex_unlock(&keysLock);
    return EAGAIN;
}
int pthread_key_delete(pthread_key_t key) {
    if (key < mine_pthread_dynamic_key_first || key >= mine_pthread_tsd_slots) return EINVAL;
    pthread_mutex_lock(&keysLock);
    if (!keys[key].allocated) {
        pthread_mutex_unlock(&keysLock);
        return EINVAL;
    }
    mine_host_arm64_clear_thread_key(key);
    keys[key] = (struct Key){0};
    pthread_mutex_unlock(&keysLock);
    return 0;
}
int pthread_setspecific(pthread_key_t key, const void *value) {
    if (key < mine_pthread_static_key_first || key >= mine_pthread_tsd_slots) return EINVAL;
    pthread_mutex_lock(&keysLock);
    int result = key >= mine_pthread_dynamic_key_first && !keys[key].allocated
        ? EINVAL : _pthread_setspecific_direct(key, (void *)value);
    pthread_mutex_unlock(&keysLock);
    return result;
}
void *pthread_getspecific(pthread_key_t key) {
    return key < mine_pthread_tsd_slots ? _pthread_getspecific_direct(key) : NULL;
}
static int runKeyDestructors(size_t first, size_t limit) {
    int called = 0;
    for (size_t slot = first; slot < limit; ++slot) {
        if (!_pthread_getspecific_direct(slot)) continue;
        pthread_mutex_lock(&keysLock);
        void (*destructor)(void *) = keys[slot].destructor;
        void *value = _pthread_getspecific_direct(slot);
        _pthread_setspecific_direct(slot, NULL);
        pthread_mutex_unlock(&keysLock);
        if (destructor && value) {
            destructor(value);
            called = 1;
        }
    }
    return called;
}
__attribute__((visibility("hidden"))) void mine_arm64_pthread_finish(void) {
    threadExiting = 1;
    for (int pass = 0; pass < PTHREAD_DESTRUCTOR_ITERATIONS; ++pass) {
        int called = runKeyDestructors(mine_pthread_dynamic_key_first, mine_pthread_tsd_slots);
        called |= runKeyDestructors(mine_pthread_static_key_first, mine_pthread_dynamic_key_first);
        if (!called) break;
    }
    mig_dealloc_reply_port(MACH_PORT_NULL);
}
int pthread_once(pthread_once_t *once, void (*initialize)(void)) {
    if (!once || once->signature != 0x30b1bcba || !initialize) return EINVAL;
    uint32_t *state = (void *)once->opaque;
    const uint32_t finished = UINT32_MAX;
    const uint32_t owner = (uint32_t)(uintptr_t)_pthread_getspecific_direct(_PTHREAD_TSD_SLOT_MACH_THREAD_SELF);
    for (;;) {
        uint32_t expected = 0;
        if (__atomic_compare_exchange_n(state, &expected, owner, 0, __ATOMIC_ACQUIRE, __ATOMIC_ACQUIRE))
            break;
        if (expected == finished) return 0;
        if (expected == owner) return EDEADLK;
        int error = mine_host_arm64_lock_wait(state, expected);
        if (error) return error;
    }
    initialize();
    __atomic_store_n(state, finished, __ATOMIC_RELEASE);
    mine_host_arm64_lock_wake_all(state);
    return 0;
}

// ARM64e imports use these entries. The worker and all stored callbacks in
// the unsigned system library continue to use ordinary ARM64 addresses.
int mine_arm64e_pthread_create(pthread_t *thread, const pthread_attr_t *attr,
                             void *(*function)(void *), void *arg) {
    uintptr_t entry = mine_host_arm64_authenticate_callback((uintptr_t)function);
    return pthread_create(thread, attr, (void *(*)(void *))entry, arg);
}
int mine_arm64e_pthread_once(pthread_once_t *once, void (*initialize)(void)) {
    uintptr_t entry = mine_host_arm64_authenticate_callback((uintptr_t)initialize);
    return pthread_once(once, (void (*)(void))entry);
}
int mine_arm64e_pthread_key_create(pthread_key_t *key, void (*destructor)(void *)) {
    uintptr_t entry = mine_host_arm64_authenticate_callback((uintptr_t)destructor);
    return pthread_key_create(key, (void (*)(void *))entry);
}
int mine_arm64e_pthread_key_init_np(int key, void (*destructor)(void *)) {
    uintptr_t entry = mine_host_arm64_authenticate_callback((uintptr_t)destructor);
    return pthread_key_init_np(key, (void (*)(void *))entry);
}

extern int mine_host_arm64_thread_cancel(pthread_t);
extern int mine_host_arm64_setcanceltype(int, int *, void (*)(void));
extern int mine_host_arm64_cancel_pending(void);
int pthread_cancel(pthread_t thread) { return mine_host_arm64_thread_cancel(thread); }
int pthread_setcancelstate(int state, int *old) {
    int result = mine_host_arm64_setcancelstate(state, old);
    if (!result && state == PTHREAD_CANCEL_ENABLE) pthread_testcancel();
    return result;
}
static _Noreturn void cancel_async(void) {
    pthread_exit(PTHREAD_CANCELED);
}
int pthread_setcanceltype(int type, int *old) {
    return mine_host_arm64_setcanceltype(type, old, cancel_async);
}
void pthread_testcancel(void) {
    if (mine_host_arm64_cancel_pending()) pthread_exit(PTHREAD_CANCELED);
}
