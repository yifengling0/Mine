/* SPDX-License-Identifier: MIT -- translated signals and private POSIX semaphores. */
#include <errno.h>
#include <limits.h>
#include <pthread.h>
#include <semaphore.h>
#include <signal.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <time.h>
#include <unistd.h>
#define CHECK(x)                                                                                   \
    do {                                                                                           \
        if (!(x)) {                                                                                \
            dprintf(2, "signals:%d: %s\n", __LINE__, #x);                                          \
            abort();                                                                               \
        }                                                                                          \
    } while (0)
_Static_assert(sizeof(sigset_t) == 4 && sizeof(struct sigaction) == 16 && sizeof(sem_t) == 4,
               "Darwin ABI");
static sem_t delivered, ready, proceed, count;
static volatile sig_atomic_t number;
static pthread_t handler_thread, relay_target;
static void handler(int signal) {
    int saved = errno;
    number = signal;
    handler_thread = pthread_self();
    sem_post(&delivered);
    errno = saved;
}
static void relay(int signal) {
    int saved = errno;
    if (signal != SIGUSR1 || pthread_kill(relay_target, SIGUSR2))
        _Exit(77);
    errno = saved;
}
static struct timespec deadline(void) {
    struct timespec until;
    CHECK(!clock_gettime(CLOCK_REALTIME, &until));
    until.tv_sec += 3;
    return until;
}
static void wait_for(sem_t *semaphore) {
    struct timespec until = deadline();
    int result;
    do {
        result = sem_timedwait(semaphore, &until);
    } while (result && errno == EINTR);
    CHECK(!result);
}
static void *masked_worker(void *unused) {
    (void)unused;
    sigset_t mask;
    CHECK(!pthread_sigmask(0, NULL, &mask) && sigismember(&mask, SIGUSR1) == 1);
    CHECK(!sem_post(&ready));
    wait_for(&proceed);
    CHECK(!pthread_sigmask(SIG_UNBLOCK, &mask, NULL));
    wait_for(&delivered);
    CHECK(number == SIGUSR1 && pthread_equal(handler_thread, pthread_self()));
    return NULL;
}
static void *relay_worker(void *unused) {
    (void)unused;
    CHECK(!sem_post(&ready));
    wait_for(&proceed);
    return NULL;
}
static void cleanup(void *context) {
    CHECK(!sem_post(context));
}
static void *canceled_worker(void *unused) {
    (void)unused;
    pthread_cleanup_push(cleanup, &ready);
    CHECK(!sem_post(&proceed));
    sem_wait(&count);
    pthread_cleanup_pop(1);
    return NULL;
}
static void *consumer(void *unused) {
    (void)unused;
    for (int i = 0; i < 200; i++)
        wait_for(&count);
    return NULL;
}
int main(int argc, char **argv) {
    if (argc > 1) {
        if (!strcmp(argv[1], "default-usr1")) {
            kill(getpid(), SIGUSR1);
            return 88;
        }
        if (!strcmp(argv[1], "default-bus")) {
            kill(getpid(), SIGBUS);
            return 89;
        }
        return 90;
    }
    CHECK(!sem_init(&delivered, 0, 0) && !sem_init(&ready, 0, 0) && !sem_init(&proceed, 0, 0) &&
          !sem_init(&count, 0, 0));
    sigset_t set, old;
    CHECK(!sigemptyset(&set));
    CHECK(!sigaddset(&set, SIGUSR1));
    CHECK(set == (1u << 29) && sigismember(&set, SIGUSR1) == 1);
    CHECK(sigaddset(&set, 0) == -1 && errno == EINVAL);
    CHECK(sigdelset(&set, 32) == -1 && errno == EINVAL);
    CHECK(!sigfillset(&old) && old == 0x7fffffff && !sigdelset(&old, SIGUSR2) &&
          !sigismember(&old, SIGUSR2));
    struct sigaction action = {handler, 0, SA_RESTART}, previous, queried;
    CHECK(!sigaction(SIGUSR1, &action, &previous));
    CHECK(!sigaction(SIGUSR1, NULL, &queried));
    CHECK(queried.sa_handler == handler && queried.sa_flags == SA_RESTART);
    errno = EDOM;
    CHECK(!pthread_kill(pthread_self(), SIGUSR1));
    wait_for(&delivered);
    CHECK(errno == EDOM && number == SIGUSR1 && pthread_equal(handler_thread, pthread_self()));
    CHECK(!pthread_sigmask(SIG_BLOCK, &set, &old));
    pthread_t worker;
    CHECK(!pthread_create(&worker, NULL, masked_worker, NULL));
    wait_for(&ready);
    CHECK(!pthread_kill(worker, SIGUSR1));
    CHECK(sem_trywait(&delivered) == -1 && errno == EAGAIN);
    CHECK(!sem_post(&proceed));
    CHECK(!pthread_join(worker, NULL));
    CHECK(!pthread_sigmask(SIG_SETMASK, &old, NULL));
    // Relay to another thread from inside a handler; no host registry lock.
    CHECK(!pthread_create(&relay_target, NULL, relay_worker, NULL));
    wait_for(&ready);
    action.sa_handler = relay;
    CHECK(!sigaction(SIGUSR1, &action, NULL));
    action.sa_handler = handler;
    CHECK(!sigaction(SIGUSR2, &action, NULL));
    CHECK(!pthread_kill(pthread_self(), SIGUSR1));
    wait_for(&delivered);
    CHECK(number == SIGUSR2 && pthread_equal(handler_thread, relay_target));
    CHECK(!sem_post(&proceed));
    CHECK(!pthread_join(relay_target, NULL));
    // The native execution path builds a real Darwin siginfo/ucontext, so a
    // This check covers registration. The context fixture invokes the
    // three-argument handler and checks its ABI and return state.
    action.sa_flags = SA_SIGINFO;
    CHECK(!sigaction(SIGUSR1, &action, NULL));
    CHECK(sigaction(SIGEMT, NULL, NULL) == -1 && errno == ENOTSUP);
    CHECK(!sigaction(SIGINFO, NULL, &queried) && queried.sa_handler == SIG_DFL);
    CHECK(!pthread_kill(pthread_self(), SIGINFO));
    struct sigaction infoAction = {handler, 0, SA_RESTART}, infoPrevious;
    CHECK(!sigaction(SIGINFO, &infoAction, &infoPrevious) && infoPrevious.sa_handler == SIG_DFL);
    CHECK(!pthread_kill(pthread_self(), SIGINFO));
    wait_for(&delivered);
    CHECK(number == SIGINFO);
    CHECK(!sigaction(SIGINFO, &infoPrevious, NULL));
    CHECK(!pthread_kill(pthread_self(), SIGINFO));
    CHECK(pthread_kill(pthread_self(), 32) == EINVAL);
    CHECK(pthread_sigmask(0, &set, NULL) == EINVAL);
    CHECK(!sigaction(SIGUSR1, &previous, NULL));
    sem_t maximum;
    CHECK(!sem_init(&maximum, 0, SEM_VALUE_MAX));
    CHECK(sem_post(&maximum) == -1 && errno == EOVERFLOW);
    CHECK(!sem_destroy(&maximum));
    CHECK(sem_wait(&maximum) == -1 && errno == EINVAL);
    // Process-shared semaphores are supported (shared state lives in the
    // caller's mapping and waits use a process-shared futex).
    CHECK(!sem_init(&maximum, 1, 0));
    CHECK(!sem_post(&maximum));
    CHECK(!sem_wait(&maximum));
    CHECK(!sem_destroy(&maximum));
    CHECK(sem_init(&maximum, 0, SEM_VALUE_MAX + 1u) == -1 && errno == EINVAL);
    struct timespec until;
    CHECK(!clock_gettime(CLOCK_REALTIME, &until));
    until.tv_nsec += 20000000;
    if (until.tv_nsec >= 1000000000) {
        until.tv_nsec -= 1000000000;
        until.tv_sec++;
    }
    uint64_t start = clock_gettime_nsec_np(CLOCK_UPTIME_RAW);
    CHECK(sem_timedwait(&count, &until) == -1 && errno == ETIMEDOUT);
    CHECK(clock_gettime_nsec_np(CLOCK_UPTIME_RAW) - start >= 15000000);
    until.tv_nsec = 1000000000;
    CHECK(sem_timedwait(&count, &until) == -1 && errno == EINVAL);
    CHECK(!sem_post(&count));
    CHECK(!sem_timedwait(&count, &until)); // Immediate acquisition ignores deadline.
    pthread_t consumers[4];
    for (int i = 0; i < 4; i++)
        CHECK(!pthread_create(&consumers[i], NULL, consumer, NULL));
    for (int i = 0; i < 800; i++)
        CHECK(!sem_post(&count));
    for (int i = 0; i < 4; i++)
        CHECK(!pthread_join(consumers[i], NULL));
    int value = -1;
    CHECK(!sem_getvalue(&count, &value) && value == 0);
    CHECK(!pthread_create(&worker, NULL, canceled_worker, NULL));
    wait_for(&proceed);
    CHECK(!pthread_cancel(worker));
    void *result = NULL;
    CHECK(!pthread_join(worker, &result) && result == PTHREAD_CANCELED);
    wait_for(&ready);
    CHECK(!sem_destroy(&count) && !sem_destroy(&proceed) && !sem_destroy(&ready) &&
          !sem_destroy(&delivered));
    puts("signals:darwin-numbers mask-inheritance thread-relay semaphores timeouts cancel errors");
    return 0;
}
