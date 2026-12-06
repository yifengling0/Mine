/* SPDX-License-Identifier: MIT */
#include <pthread.h>
#include <errno.h>
#include <string.h>

#if defined(__arm64__)
#define mine_host_mutex mine_host_arm64_mutex
#define mine_host_mutexattr_protocol mine_host_arm64_mutexattr_protocol
#define mine_host_mutex_init_protocol mine_host_arm64_mutex_init_protocol
#define mine_host_cond mine_host_arm64_cond
#define mine_host_rwlock mine_host_arm64_rwlock
#endif
extern int mine_host_mutex(int, void *, int);
extern int mine_host_mutexattr_protocol(int);
extern int mine_host_mutex_init_protocol(void *, int, int);
extern int mine_host_cond(int, void *, void *, long, long);
extern int mine_host_rwlock(int, void *);

static void testCancellation(void) {
    pthread_testcancel();
}

/* Attributes are guest storage. Native pthread objects never occupy it. */
#define MINE_MUTEXATTR_SIGNATURE 0x4d494e454d415454L
int pthread_mutexattr_init(pthread_mutexattr_t *a) {
    if (!a)
        return 22;
    memset(a, 0, sizeof(*a));
    a->signature = MINE_MUTEXATTR_SIGNATURE;
    return 0;
}
int pthread_mutexattr_destroy(pthread_mutexattr_t *a) {
    if (!a || a->signature != MINE_MUTEXATTR_SIGNATURE)
        return 22;
    a->signature = 0;
    return 0;
}
int pthread_mutexattr_settype(pthread_mutexattr_t *a, int type) {
    if (!a || a->signature != MINE_MUTEXATTR_SIGNATURE || type < 0 || type > 2)
        return 22;
    memcpy(a->opaque, &type, sizeof(type));
    return 0;
}
int pthread_mutexattr_gettype(const pthread_mutexattr_t *a, int *type) {
    if (!a || !type || a->signature != MINE_MUTEXATTR_SIGNATURE)
        return 22;
    memcpy(type, a->opaque, sizeof(*type));
    return 0;
}
int pthread_mutexattr_setpolicy_np(pthread_mutexattr_t *attr, int policy) {
    if (!attr || attr->signature != MINE_MUTEXATTR_SIGNATURE) return EINVAL;
    // The native mutex path lets an arriving thread acquire an available lock.
    // FIFO handoff would also have to cover condition-wait reacquisition.
    if (policy == PTHREAD_MUTEX_POLICY_FIRSTFIT_NP) return 0;
    if (policy == PTHREAD_MUTEX_POLICY_FAIRSHARE_NP) return ENOTSUP;
    return EINVAL;
}
int pthread_mutexattr_getpolicy_np(const pthread_mutexattr_t *attr, int *policy) {
    if (!attr || !policy || attr->signature != MINE_MUTEXATTR_SIGNATURE) return EINVAL;
    *policy = PTHREAD_MUTEX_POLICY_FIRSTFIT_NP;
    return 0;
}
int pthread_mutexattr_setpshared(pthread_mutexattr_t *attr, int shared) {
    if (!attr || attr->signature != MINE_MUTEXATTR_SIGNATURE ||
        (shared != PTHREAD_PROCESS_PRIVATE && shared != PTHREAD_PROCESS_SHARED))
        return 22;
    return shared == PTHREAD_PROCESS_SHARED ? 45 : 0;
}
int pthread_mutexattr_getpshared(const pthread_mutexattr_t *attr, int *shared) {
    if (!attr || !shared || attr->signature != MINE_MUTEXATTR_SIGNATURE)
        return 22;
    *shared = PTHREAD_PROCESS_PRIVATE;
    return 0;
}
int pthread_mutexattr_setprotocol(pthread_mutexattr_t *a, int protocol) {
    if (!a || a->signature != MINE_MUTEXATTR_SIGNATURE ||
        protocol < PTHREAD_PRIO_NONE || protocol > PTHREAD_PRIO_PROTECT)
        return 22;
    int error = mine_host_mutexattr_protocol(protocol);
    if (error) return error;
    memcpy(a->opaque + sizeof(int), &protocol, sizeof(protocol));
    return 0;
}
int pthread_mutexattr_getprotocol(const pthread_mutexattr_t *a, int *protocol) {
    if (!a || !protocol || a->signature != MINE_MUTEXATTR_SIGNATURE)
        return 22;
    int value;
    memcpy(&value, a->opaque + sizeof(int), sizeof(value));
    if (value < PTHREAD_PRIO_NONE || value > PTHREAD_PRIO_PROTECT) return 22;
    *protocol = value;
    return 0;
}
int pthread_mutex_init(pthread_mutex_t *m, const pthread_mutexattr_t *a) {
    int type = PTHREAD_MUTEX_NORMAL, protocol = PTHREAD_PRIO_NONE, error;
    if (a && ((error = pthread_mutexattr_gettype(a, &type)) ||
              (error = pthread_mutexattr_getprotocol(a, &protocol))))
        return error;
    return mine_host_mutex_init_protocol(m, type, protocol);
}
int pthread_mutex_destroy(pthread_mutex_t *m) {
    return mine_host_mutex(1, m, 0);
}
int pthread_mutex_lock(pthread_mutex_t *m) {
    return mine_host_mutex(2, m, 0);
}
int pthread_mutex_trylock(pthread_mutex_t *m) {
    return mine_host_mutex(3, m, 0);
}
int pthread_mutex_unlock(pthread_mutex_t *m) {
    return mine_host_mutex(4, m, 0);
}
#define MINE_CONDATTR_SIGNATURE 0x4d494e4543415454L
int pthread_condattr_init(pthread_condattr_t *attr) {
    if (!attr)
        return 22;
    memset(attr, 0, sizeof(*attr));
    attr->signature = MINE_CONDATTR_SIGNATURE;
    return 0;
}
int pthread_condattr_destroy(pthread_condattr_t *attr) {
    if (!attr || attr->signature != MINE_CONDATTR_SIGNATURE)
        return 22;
    attr->signature = 0;
    return 0;
}
int pthread_condattr_setpshared(pthread_condattr_t *attr, int shared) {
    if (!attr || attr->signature != MINE_CONDATTR_SIGNATURE ||
        (shared != PTHREAD_PROCESS_PRIVATE && shared != PTHREAD_PROCESS_SHARED))
        return 22;
    return shared == PTHREAD_PROCESS_SHARED ? 45 : 0;
}
int pthread_condattr_getpshared(const pthread_condattr_t *attr, int *shared) {
    if (!attr || !shared || attr->signature != MINE_CONDATTR_SIGNATURE)
        return 22;
    *shared = PTHREAD_PROCESS_PRIVATE;
    return 0;
}
int pthread_cond_init(pthread_cond_t *c, const pthread_condattr_t *a) {
    if (a && a->signature != MINE_CONDATTR_SIGNATURE)
        return 22;
    return mine_host_cond(0, c, NULL, 0, 0);
}
int pthread_cond_destroy(pthread_cond_t *c) {
    return mine_host_cond(1, c, NULL, 0, 0);
}
int pthread_cond_wait(pthread_cond_t *c, pthread_mutex_t *m) {
    testCancellation();
    int error = mine_host_cond(2, c, m, 0, 0);
    testCancellation();
    return error;
}
int pthread_cond_timedwait_relative_np(pthread_cond_t *c, pthread_mutex_t *m, const struct timespec *t) {
    if (!t || t->tv_sec < 0 || t->tv_nsec < 0 || t->tv_nsec >= 1000000000) return 22;
    testCancellation();
    int error = mine_host_cond(6, c, m, t->tv_sec, t->tv_nsec);
    testCancellation();
    return error;
}
int pthread_cond_timedwait(pthread_cond_t *c, pthread_mutex_t *m, const struct timespec *time) {
    if (!time)
        return 22;
    testCancellation();
    int error = mine_host_cond(3, c, m, time->tv_sec, time->tv_nsec);
    testCancellation();
    return error;
}
int pthread_cond_signal(pthread_cond_t *c) {
    return mine_host_cond(4, c, NULL, 0, 0);
}
int pthread_cond_signal_thread_np(pthread_cond_t *c, pthread_t thread) {
    return thread ? mine_host_cond(7, c, thread, 0, 0) : pthread_cond_signal(c);
}
int pthread_cond_broadcast(pthread_cond_t *c) {
    return mine_host_cond(5, c, NULL, 0, 0);
}
#define MINE_RWLOCKATTR_SIGNATURE 0x4d494e4552415454L
int pthread_rwlockattr_init(pthread_rwlockattr_t *attr) {
    if (!attr)
        return 22;
    memset(attr, 0, sizeof(*attr));
    attr->signature = MINE_RWLOCKATTR_SIGNATURE;
    return 0;
}
int pthread_rwlockattr_destroy(pthread_rwlockattr_t *attr) {
    if (!attr || attr->signature != MINE_RWLOCKATTR_SIGNATURE)
        return 22;
    attr->signature = 0;
    return 0;
}
int pthread_rwlockattr_setpshared(pthread_rwlockattr_t *attr, int shared) {
    if (!attr || attr->signature != MINE_RWLOCKATTR_SIGNATURE ||
        (shared != PTHREAD_PROCESS_PRIVATE && shared != PTHREAD_PROCESS_SHARED))
        return 22;
    return shared == PTHREAD_PROCESS_SHARED ? 45 : 0;
}
int pthread_rwlockattr_getpshared(const pthread_rwlockattr_t *attr, int *shared) {
    if (!attr || !shared || attr->signature != MINE_RWLOCKATTR_SIGNATURE)
        return 22;
    *shared = PTHREAD_PROCESS_PRIVATE;
    return 0;
}
int pthread_rwlock_init(pthread_rwlock_t *lock, const pthread_rwlockattr_t *attr) {
    if (attr && attr->signature != MINE_RWLOCKATTR_SIGNATURE)
        return 22;
    return mine_host_rwlock(0, lock);
}
int pthread_rwlock_destroy(pthread_rwlock_t *lock) {
    return mine_host_rwlock(1, lock);
}
int pthread_rwlock_rdlock(pthread_rwlock_t *lock) {
    return mine_host_rwlock(2, lock);
}
int pthread_rwlock_tryrdlock(pthread_rwlock_t *lock) {
    return mine_host_rwlock(3, lock);
}
int pthread_rwlock_wrlock(pthread_rwlock_t *lock) {
    return mine_host_rwlock(4, lock);
}
int pthread_rwlock_trywrlock(pthread_rwlock_t *lock) {
    return mine_host_rwlock(5, lock);
}
int pthread_rwlock_unlock(pthread_rwlock_t *lock) {
    return mine_host_rwlock(6, lock);
}
