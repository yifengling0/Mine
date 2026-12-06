/* SPDX-License-Identifier: MIT */
#include <errno.h>
#include <stdio.h>
#include <string.h>
#include <sys/sem.h>
#include <sys/shm.h>

#define CHECK(condition) do { \
    if (!(condition)) { \
        fprintf(stderr, "SysV IPC line %d: %s (errno %d)\n", __LINE__, #condition, errno); \
        return 1; \
    } \
} while (0)

int main(int argc, char **argv) {
    CHECK(argc == 3);
    const char *mode = argv[1];
    key_t key = ftok(argv[2], 'M');
    CHECK(key != (key_t)-1);
    int sem = semget(key, 2, mode[0] == 'c' ? IPC_CREAT | IPC_EXCL | 0600 : 0);
    CHECK(sem >= 0);
    int shm = shmget(key, 4097, mode[0] == 'c' ? IPC_CREAT | IPC_EXCL | 0600 : 0);
    CHECK(shm >= 0);
    char *memory = shmat(shm, NULL, 0);
    CHECK(memory != (void *)-1);
    if (mode[0] == 'c') {
        unsigned short values[] = {3, 0};
        CHECK(!semctl(sem, 0, SETALL, (union semun){.array = values}));
        strcpy(memory, "parent");
        CHECK(!shmdt(memory));
    } else if (mode[0] == 'w') {
        CHECK(!strcmp(memory, "parent"));
        struct sembuf reject[] = {{0, -1, 0}, {1, -1, IPC_NOWAIT}};
        CHECK(semop(sem, reject, 2) == -1 && errno == EAGAIN);
        CHECK(semctl(sem, 0, GETVAL) == 3);
        struct sembuf ops[] = {{0, -2, SEM_UNDO}, {1, 1, 0}};
        CHECK(!semop(sem, ops, 2) && semctl(sem, 0, GETVAL) == 1);
        strcpy(memory, "child");
        CHECK(!shmdt(memory));
    } else {
        struct semid_ds sem_info;
        struct shmid_ds shm_info;
        CHECK(!semctl(sem, 0, IPC_STAT, (union semun){.buf = &sem_info}));
        CHECK(sem_info.sem_nsems == 2 && sem_info.sem_otime > 0);
        CHECK(semctl(sem, 0, GETVAL) == 3 && semctl(sem, 1, GETVAL) == 1);
        CHECK(!shmctl(shm, IPC_STAT, &shm_info));
        CHECK(shm_info.shm_segsz == 4097 && shm_info.shm_nattch == 1 && !strcmp(memory, "child"));
        CHECK(!shmctl(shm, IPC_RMID, NULL));
        CHECK(!strcmp(memory, "child") && !shmdt(memory));
        CHECK(!semctl(sem, 0, IPC_RMID));
        CHECK(semget(key, 0, 0) == -1 && errno == ENOENT);
        CHECK(shmget(key, 0, 0) == -1 && errno == ENOENT);
        puts("SysV IPC cross-process memory, atomic semop, SEM_UNDO and removal passed");
    }
    return 0;
}
