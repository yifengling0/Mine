#include <pthread.h>
#include <errno.h>
static pthread_mutex_t mutex = PTHREAD_MUTEX_INITIALIZER;
static pthread_cond_t condition = PTHREAD_COND_INITIALIZER;
static int go, finished, count;
static void *worker(void *unused) {
    (void)unused;
    if (pthread_mutex_lock(&mutex))
        return (void *)1;
    while (!go)
        if (pthread_cond_wait(&condition, &mutex))
            return (void *)2;
    if (pthread_mutex_unlock(&mutex))
        return (void *)3;
    for (int i = 0; i < 500; ++i) {
        if (pthread_mutex_lock(&mutex))
            return (void *)4;
        ++count;
        if (pthread_mutex_unlock(&mutex))
            return (void *)5;
    }
    pthread_mutex_lock(&mutex);
    ++finished;
    pthread_cond_broadcast(&condition);
    pthread_mutex_unlock(&mutex);
    return NULL;
}
int main(void) {
    _Static_assert(sizeof(pthread_mutex_t) == 64, "Darwin mutex ABI");
    _Static_assert(sizeof(pthread_cond_t) == 48, "Darwin condition ABI");
    _Static_assert(sizeof(pthread_mutexattr_t) == 16, "Darwin mutex attribute ABI");
    pthread_t threads[2];
    for (int i = 0; i < 2; ++i)
        if (pthread_create(&threads[i], NULL, worker, NULL))
            return 40;
    struct timespec deadline;
    if (clock_gettime(CLOCK_REALTIME, &deadline))
        return 41;
    deadline.tv_sec += 5;
    pthread_mutex_lock(&mutex);
    go = 1;
    pthread_cond_broadcast(&condition);
    while (finished != 2)
        if (pthread_cond_timedwait(&condition, &mutex, &deadline))
            return 42;
    if (count != 1000 || pthread_mutex_unlock(&mutex))
        return 43;
    for (int i = 0; i < 2; ++i) {
        void *result = (void *)1;
        if (pthread_join(threads[i], &result) || result)
            return 44;
    }
    pthread_mutex_lock(&mutex);
    struct timespec past = {0, 0};
    struct timespec relative = {0, 1000000};
    if (pthread_cond_timedwait_relative_np(&condition, &mutex, &relative) != 60 ||
        pthread_cond_timedwait(&condition, &mutex, &past) != 60)
        return 45;
    if (pthread_mutex_trylock(&mutex) != 16 || pthread_mutex_destroy(&mutex) != 16)
        return 46;
    pthread_mutex_unlock(&mutex);
    if (pthread_cond_destroy(&condition) || pthread_mutex_destroy(&mutex))
        return 47;
    if (pthread_mutex_lock(&mutex) != 22)
        return 48;

    pthread_mutexattr_t attr;
    pthread_mutex_t recursive;
    int type = -1;
    int policy = 0;
    if (pthread_mutexattr_init(&attr) ||
        pthread_mutexattr_setpolicy_np(&attr, 2) != EINVAL ||
        pthread_mutexattr_setpolicy_np(&attr, PTHREAD_MUTEX_POLICY_FAIRSHARE_NP) != ENOTSUP ||
        pthread_mutexattr_setpolicy_np(&attr, PTHREAD_MUTEX_POLICY_FIRSTFIT_NP) ||
        pthread_mutexattr_getpolicy_np(&attr, &policy) || policy != PTHREAD_MUTEX_POLICY_FIRSTFIT_NP ||
        pthread_mutexattr_settype(&attr, PTHREAD_MUTEX_RECURSIVE) ||
        pthread_mutexattr_gettype(&attr, &type) || type != PTHREAD_MUTEX_RECURSIVE ||
        pthread_mutex_init(&recursive, &attr) || pthread_mutexattr_destroy(&attr))
        return 49;
    if (pthread_mutex_lock(&recursive) || pthread_mutex_lock(&recursive) ||
        pthread_mutex_unlock(&recursive) || pthread_mutex_unlock(&recursive) ||
        pthread_mutex_destroy(&recursive))
        return 50;

    pthread_mutex_t checked = PTHREAD_ERRORCHECK_MUTEX_INITIALIZER;
    if (pthread_mutex_unlock(&checked) != 1 || pthread_mutex_lock(&checked) ||
        pthread_mutex_lock(&checked) != 11 || pthread_mutex_unlock(&checked) ||
        pthread_mutex_destroy(&checked))
        return 51;
    if (clock_gettime(CLOCK_MONOTONIC, &deadline) || deadline.tv_nsec < 0 ||
        deadline.tv_nsec >= 1000000000)
        return 52;
    if (clock_gettime(999, &deadline) != -1 || errno != 22)
        return 53;
    puts("sync:1000 timeout:60 recursive:errorcheck");
    return 0;
}
