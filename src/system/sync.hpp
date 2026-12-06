// SPDX-License-Identifier: MIT
#pragma once
#include <atomic>

namespace mine {
int host_mutex(int operation, void *object, int type);
int host_mutex_trylock(void *object);
int host_mutexattr_protocol(int protocol);
int host_mutex_init_protocol(void *object, int type, int protocol);
int host_cond(int operation, void *object, void *mutex, long seconds, long nanoseconds);
int host_arm_cond(int operation, void *object, void *mutex, long seconds, long nanoseconds,
                  const std::atomic<bool> *cancel, void *thread);
int host_rwlock(int operation, void *object);
int host_clock(int clock, long *seconds, long *nanoseconds);
}
