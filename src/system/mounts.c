/* SPDX-License-Identifier: MIT */
#include <errno.h>
#include <limits.h>
#include <stdlib.h>
#include <sys/mount.h>

extern int mine_host_getmntinfo(struct statfs *, int);

int getfsstat(struct statfs *buffer, int bytes, int flags) {
    (void)flags;
    if (bytes < 0) {
        errno = EINVAL;
        return -1;
    }
    int capacity = bytes / (int)sizeof(*buffer);
    if (buffer && !capacity) return 0;
    return mine_host_getmntinfo(buffer, capacity);
}

int getmntinfo(struct statfs **result, int flags) {
    static struct statfs *table;
    static int capacity;
    if (!result) {
        errno = EFAULT;
        return 0;
    }
    *result = NULL;
    int count = getfsstat(NULL, 0, flags);
    if (count <= 0) return 0;
    if (count > INT_MAX / (int)sizeof(*table)) {
        errno = EOVERFLOW;
        return 0;
    }
    if (count > capacity) {
        struct statfs *grown = realloc(table, (size_t)count * sizeof(*table));
        if (!grown) return 0;
        table = grown;
        capacity = count;
    }
    int written = getfsstat(table, capacity * (int)sizeof(*table), flags);
    if (written <= 0) return 0;
    *result = table;
    return written;
}
