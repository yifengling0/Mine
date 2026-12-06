/* SPDX-License-Identifier: MIT */
#include <errno.h>
#include <mach/mach_vm.h>
#include <netdb.h>
#include <stdlib.h>
#include <string.h>
#include <unistd.h>

extern int ptsname_r(int, char *, size_t);

kern_return_t mach_vm_read_overwrite(vm_map_t task, mach_vm_address_t address, mach_vm_size_t size,
                                     mach_vm_address_t data, mach_vm_size_t *outsize) {
    if (task != mach_task_self()) return KERN_FAILURE;
    if (size) {
        if (!address || !data || size - 1 > UINTPTR_MAX - address || size - 1 > UINTPTR_MAX - data)
            return KERN_INVALID_ADDRESS;
        // The kernel checks access on both ends, even if a concurrent unmap occurs.
        // Keep a whole chunk in the pipe so overlapping ranges also copy correctly.
        int fds[2];
        if (pipe(fds) < 0) return KERN_RESOURCE_SHORTAGE;
        kern_return_t status = KERN_SUCCESS;
        const int backwards = data > address && data - address < size;
        for (mach_vm_size_t done = 0; done < size;) {
            size_t chunk = size - done > 4096 ? 4096 : (size_t)(size - done);
            mach_vm_size_t offset = backwards ? size - done - chunk : done;
            ssize_t n;
            do n = write(fds[1], (const void *)(uintptr_t)(address + offset), chunk);
            while (n < 0 && errno == EINTR);
            if (n == (ssize_t)chunk) {
                do n = read(fds[0], (void *)(uintptr_t)(data + offset), chunk);
                while (n < 0 && errno == EINTR);
            }
            if (n != (ssize_t)chunk) { status = KERN_INVALID_ADDRESS; break; }
            done += chunk;
        }
        close(fds[0]);
        close(fds[1]);
        if (status != KERN_SUCCESS) return status;
    }
    if (outsize) *outsize = size;
    return KERN_SUCCESS;
}
kern_return_t vm_read_overwrite(vm_map_t task, vm_address_t address, vm_size_t size,
                                vm_address_t data, vm_size_t *outsize) {
    mach_vm_size_t copied = 0;
    kern_return_t status = mach_vm_read_overwrite(task, address, size, data, &copied);
    if (status == KERN_SUCCESS && outsize) *outsize = copied;
    return status;
}
long gethostid(void) {
    unsigned char id[16] = {0};
    if (gethostuuid(id, NULL)) return -1;
    uint32_t v = (uint32_t)id[0] | ((uint32_t)id[1] << 8) | ((uint32_t)id[2] << 16) | ((uint32_t)id[3] << 24);
    return (long)v;
}
char *ptsname(int fd) {
    static _Thread_local char buf[128];
    int err = ptsname_r(fd, buf, sizeof(buf));
    if (err) { errno = err; return NULL; }
    return buf;
}
#include <netdb.h>
struct hostent *getipnodebyname(const char *name, int af, int flags, int *error_num) {
    (void)flags;
    if (!name) { if (error_num) *error_num = 1; return NULL; }
    struct addrinfo hints, *res = NULL;
    memset(&hints, 0, sizeof(hints));
    hints.ai_family = af;
    if (getaddrinfo(name, NULL, &hints, &res) != 0 || !res) {
        if (error_num) *error_num = 1;
        return NULL;
    }
    int addrlen = (res->ai_family == AF_INET6) ? 16 : 4;
    size_t count = 0;
    for (struct addrinfo *p = res; p; p = p->ai_next)
        if (p->ai_family == res->ai_family) ++count;
    size_t namelen = strlen(name) + 1;
    size_t total = sizeof(struct hostent) + sizeof(char *) * (count + 2) + namelen + count * (size_t)addrlen;
    unsigned char *mem = calloc(1, total);
    if (!mem) { freeaddrinfo(res); if (error_num) *error_num = 3; return NULL; }
    struct hostent *h = (struct hostent *)mem;
    char **aliases = (char **)(mem + sizeof(struct hostent));
    char **list = aliases + 1;
    char *cname = (char *)(list + count + 1);
    unsigned char *addrs = (unsigned char *)(cname + namelen);
    memcpy(cname, name, namelen);
    h->h_name = cname;
    h->h_aliases = aliases;
    h->h_addrtype = res->ai_family;
    h->h_length = addrlen;
    h->h_addr_list = list;
    size_t idx = 0;
    for (struct addrinfo *p = res; p && idx < count; p = p->ai_next) {
        if (p->ai_family != res->ai_family) continue;
        unsigned char *dst = addrs + idx * (size_t)addrlen;
        if (res->ai_family == AF_INET6)
            memcpy(dst, (const unsigned char *)p->ai_addr + 8, 16);
        else
            memcpy(dst, (const unsigned char *)p->ai_addr + 4, 4);
        list[idx++] = (char *)dst;
    }
    freeaddrinfo(res);
    if (error_num) *error_num = 0;
    return h;
}
void freehostent(struct hostent *ptr) { free(ptr); }
