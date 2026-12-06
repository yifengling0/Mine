/* SPDX-License-Identifier: MIT */
#pragma once
#include <sys/ipc.h>
#include <time.h>

struct semid_ds {
    struct ipc_perm sem_perm;
    int sem_base;
    unsigned short sem_nsems;
    time_t sem_otime;
    int sem_pad1;
    time_t sem_ctime;
    int sem_pad2, sem_pad3[4];
};

struct sembuf {
    unsigned short sem_num;
    short sem_op;
    short sem_flg;
};

union semun {
    int val;
    struct semid_ds *buf;
    unsigned short *array;
};

#define GETNCNT 3
#define GETPID 4
#define GETVAL 5
#define GETALL 6
#define GETZCNT 7
#define SETVAL 8
#define SETALL 9
#define SEM_UNDO 010000

#ifdef __cplusplus
extern "C" {
#endif
int semget(key_t, int, int);
int semop(int, struct sembuf *, size_t);
int semctl(int, int, int, ...);
#ifdef __cplusplus
}
#endif
