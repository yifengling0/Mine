/* SPDX-License-Identifier: MIT */
#include <errno.h>
#include <grp.h>
#include <stdint.h>
#include <stdlib.h>

extern int mine_host_getgrent_r(struct group *, char *, size_t, struct group **);
extern void mine_host_setgrent(void);
extern void mine_host_endgrent(void);

static _Thread_local struct group entry;
static _Thread_local char *storage;
static _Thread_local size_t capacity;

struct group *getgrent(void)
{
    for (;;) {
        struct group *result = NULL;
        int error = storage ? mine_host_getgrent_r(&entry, storage, capacity, &result) : ERANGE;
        if (error != ERANGE) {
            if (error) errno = error;
            return result;
        }
        if (capacity > SIZE_MAX / 2) {
            errno = ENOMEM;
            return NULL;
        }
        const size_t next = capacity ? 2 * capacity : 1024;
        char *replacement = realloc(storage, next);
        if (!replacement) return NULL;
        storage = replacement;
        capacity = next;
    }
}

void setgrent(void) { mine_host_setgrent(); }

void endgrent(void)
{
    mine_host_endgrent();
    free(storage);
    storage = NULL;
    capacity = 0;
}
