/* SPDX-License-Identifier: MIT */
#include <errno.h>
#include <pthread.h>
#include <signal.h>
#if defined(__arm64__)
#define mine_host_signal_action mine_host_arm64_signal_action
#define mine_host_signal_mask mine_host_arm64_signal_mask
#define mine_host_signal_suspend mine_host_arm64_signal_suspend
#define mine_host_signal_pending mine_host_arm64_signal_pending
#define mine_host_signal_wait mine_host_arm64_signal_wait
#define mine_host_signal_altstack mine_host_arm64_signal_altstack
#define mine_host_signal_kill mine_host_arm64_signal_kill
#define mine_host_thread_kill mine_host_arm64_thread_kill
#endif
extern int mine_host_signal_action(int, const struct sigaction *, struct sigaction *);
extern int mine_host_signal_mask(int, const sigset_t *, sigset_t *);
extern int mine_host_signal_suspend(const sigset_t *);
extern int mine_host_signal_pending(sigset_t *);
extern int mine_host_signal_wait(const sigset_t *, int *);
extern int mine_host_signal_altstack(const stack_t *, stack_t *);
extern int mine_host_signal_kill(pid_t, int);
extern int mine_host_thread_kill(pthread_t, int);
int sigemptyset(sigset_t *mask) {
    *mask = 0;
    return 0;
}
int sigfillset(sigset_t *mask) {
    *mask = 0x7fffffff;
    return 0;
}
static int valid_signal(int signal) {
    if (signal > 0 && signal < NSIG)
        return 1;
    errno = EINVAL;
    return 0;
}
int sigaddset(sigset_t *mask, int signal) {
    if (!valid_signal(signal))
        return -1;
    *mask |= 1u << (signal - 1);
    return 0;
}
int sigdelset(sigset_t *mask, int signal) {
    if (!valid_signal(signal))
        return -1;
    *mask &= ~(1u << (signal - 1));
    return 0;
}
int sigismember(const sigset_t *mask, int signal) {
    if (!valid_signal(signal))
        return -1;
    return !!(*mask & (1u << (signal - 1)));
}
int sigaction(int signal, const struct sigaction *action, struct sigaction *old) {
    return mine_host_signal_action(signal, action, old);
}
int sigaltstack(const stack_t *next, stack_t *old) {
    return mine_host_signal_altstack(next, old);
}
void (*signal(int number, void (*handler)(int)))(int) {
    struct sigaction next = {.sa_handler = handler, .sa_flags = SA_RESTART};
    struct sigaction previous;
    return sigaction(number, &next, &previous) == 0 ? previous.sa_handler : SIG_ERR;
}
#if defined(__arm64__)
extern int mine_host_arm64_signal_action_authenticated(int, const struct sigaction *, struct sigaction *);
int mine_arm64e_sigaction(int number, const struct sigaction *action, struct sigaction *old) {
    return mine_host_arm64_signal_action_authenticated(number, action, old);
}
void (*mine_arm64e_signal(int number, void (*handler)(int)))(int) {
    struct sigaction next = {.sa_handler = handler, .sa_flags = SA_RESTART};
    struct sigaction previous;
    return mine_arm64e_sigaction(number, &next, &previous) == 0 ? previous.sa_handler : SIG_ERR;
}
#endif
int pthread_sigmask(int how, const sigset_t *mask, sigset_t *old) {
    return mine_host_signal_mask(how, mask, old);
}
int sigprocmask(int how, const sigset_t *mask, sigset_t *old) {
    int error = pthread_sigmask(how, mask, old);
    if (!error) return 0;
    errno = error;
    return -1;
}
int sigpending(sigset_t *mask) {
    return mine_host_signal_pending(mask);
}
int pause(void) {
    sigset_t current;
    if (sigprocmask(SIG_BLOCK,NULL,&current)) return -1;
    return sigsuspend(&current);
}
int sigwait(const sigset_t *mask, int *received) {
    pthread_testcancel();
    int result = mine_host_signal_wait(mask, received);
    pthread_testcancel();
    return result;
}
int sigsuspend(const sigset_t *mask) {
    return mine_host_signal_suspend(mask);
}
int kill(pid_t pid, int signal) {
    return mine_host_signal_kill(pid, signal);
}
int killpg(pid_t pgrp, int signal) {
    if (pgrp < 0) { errno = EINVAL; return -1; }
    return kill(-pgrp, signal);
}
int pthread_kill(pthread_t thread, int signal) {
    return mine_host_thread_kill(thread, signal);
}
