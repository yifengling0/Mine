/* SPDX-License-Identifier: MIT */
#ifndef MINE_PTHREAD_H
#define MINE_PTHREAD_H
#include <mine/system.h>
typedef unsigned int mach_port_t;
#ifdef __cplusplus
extern "C" {
#endif
mach_port_t pthread_mach_thread_np(pthread_t);
pthread_t pthread_from_mach_thread_np(mach_port_t);
#define PTHREAD_MAX_PARALLELISM_PHYSICAL 0x1
#define PTHREAD_MAX_PARALLELISM_CLUSTER 0x2
#define PTHREAD_MUTEX_POLICY_FAIRSHARE_NP 1
#define PTHREAD_MUTEX_POLICY_FIRSTFIT_NP 3
int pthread_mutexattr_setpolicy_np(pthread_mutexattr_t *, int);
int pthread_mutexattr_getpolicy_np(const pthread_mutexattr_t *, int *);
int pthread_time_constraint_max_parallelism(unsigned long);
int pthread_is_threaded_np(void);
int pthread_getname_np(pthread_t, char *, size_t);
int pthread_setname_np(const char *);
int pthread_kill(pthread_t, int);
int pthread_atfork(void (*)(void), void (*)(void), void (*)(void));
int pthread_chdir_np(const char *);
int pthread_fchdir_np(int);
#ifdef __cplusplus
}
#endif
#endif
