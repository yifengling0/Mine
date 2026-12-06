/* SPDX-License-Identifier: MIT */
#pragma once
#include <sys/ipc.h>
#include <time.h>

typedef unsigned short shmatt_t;
struct shmid_ds {
    struct ipc_perm shm_perm;
    size_t shm_segsz;
    pid_t shm_lpid, shm_cpid;
    shmatt_t shm_nattch;
    time_t shm_atime, shm_dtime, shm_ctime;
    void *shm_internal;
};

#define SHM_RDONLY 010000
#define SHM_RND 020000
#if defined(__arm64__)
#define SHMLBA (16 * 1024)
#else
#define SHMLBA 4096
#endif

#ifdef __cplusplus
extern "C" {
#endif
int shmget(key_t, size_t, int);
void *shmat(int, const void *, int);
int shmdt(const void *);
int shmctl(int, int, struct shmid_ds *);
#ifdef __cplusplus
}
#endif
