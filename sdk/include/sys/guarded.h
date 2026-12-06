/* SPDX-License-Identifier: MIT */
#pragma once
#include <stdint.h>
#include <sys/cdefs.h>

typedef uint64_t guardid_t;
#define GUARD_CLOSE      (1u << 0)
#define GUARD_DUP        (1u << 1)
#define GUARD_SOCKET_IPC (1u << 2)
#define GUARD_FILEPORT   (1u << 3)
#define GUARD_WRITE      (1u << 4)

__BEGIN_DECLS
int guarded_close_np(int, const guardid_t *);
int change_fdguard_np(int, const guardid_t *, unsigned, const guardid_t *, unsigned, int *);
__END_DECLS
