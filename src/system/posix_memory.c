/* SPDX-License-Identifier: MIT */
#include <errno.h>
#include <mach/vm_param.h>
#include <sys/mman.h>
#include <sys/mount.h>
#include <unistd.h>

extern int mine_host_madvise(void *, size_t, int);
extern int mine_host_mlock(const void *, size_t, int);
extern int mine_host_mincore(uintptr_t, size_t, char *, size_t);

int mincore(const void *address, size_t length, char *residency) {
    if (!length) return 0;
    uintptr_t start = (uintptr_t)address;
    if (length > UINTPTR_MAX - start || start + length > UINTPTR_MAX - PAGE_MASK) {
        errno = EINVAL;
        return -1;
    }
    uintptr_t end = round_page(start + length);
    start = trunc_page(start);
    return mine_host_mincore(start, end - start, residency, PAGE_SIZE);
}

int madvise(void *address, size_t length, int advice) {
    return mine_host_madvise(address, length, advice);
}

int mlock(const void *address, size_t length) {
    return mine_host_mlock(address, length, 1);
}

int munlock(const void *address, size_t length) {
    return mine_host_mlock(address, length, 0);
}

int fsctl(const char *path, unsigned long request, void *data, unsigned int options) {
    (void)path;
    (void)request;
    (void)data;
    (void)options;
    errno = ENOTSUP;
    return -1;
}
int posix_madvise(void *addr, size_t len, int advice) {
    int saved = errno;
    int rc = madvise(addr, len, advice);
    int err = rc ? errno : 0;
    errno = saved;
    return err;
}
void *sbrk(int incr) {
    (void)incr;
    errno = ENOMEM;
    return (void *)-1;
}
