/* SPDX-License-Identifier: MIT */
#include <sys/ipc.h>
#include <sys/sem.h>
#include <sys/shm.h>
#include <sys/stat.h>

_Static_assert(sizeof(struct ipc_perm) == 24, "Darwin ipc_perm");
_Static_assert(sizeof(struct semid_ds) == 80, "Darwin semid_ds");
_Static_assert(sizeof(struct shmid_ds) == 80, "Darwin shmid_ds");
_Static_assert(sizeof(struct sembuf) == 6, "Darwin sembuf");

key_t ftok(const char *path, int project) {
    struct stat info;
    if (stat(path, &info) < 0)
        return (key_t)-1;
    return (key_t)(((unsigned)project & 0xff) << 24 |
                   ((unsigned)info.st_dev & 0xff) << 16 |
                   ((unsigned)info.st_ino & 0xffff));
}
