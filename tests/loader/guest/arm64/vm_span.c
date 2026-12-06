/* SPDX-License-Identifier: MIT */
#include <mach/mach.h>
#include <stdio.h>
#include <string.h>
#include <sys/mman.h>

int main(int argc, char **argv) {
    const size_t page = vm_page_size;
    if (page < 4096) return 1;
    char *base = mmap(NULL, 2 * page, PROT_READ | PROT_WRITE, MAP_PRIVATE | MAP_ANON, -1, 0);
    if (base == MAP_FAILED) return 2;
    if (mmap(base + page, page, PROT_READ | PROT_WRITE,
             MAP_FIXED | MAP_PRIVATE | MAP_ANON, -1, 0) != base + page)
        return 3;

    char source[256];
    for (size_t i = 0; i < sizeof(source); ++i) source[i] = (char)i;
    char *across = base + page - sizeof(source) / 2;
    memset(across, 0x40, sizeof(source));
    memcpy(across, source, sizeof(source));
    if (memcmp(across, source, sizeof(source))) return 4;
    memmove(across + 1, across, sizeof(source));
    if (memcmp(across + 1, source, sizeof(source))) return 5;

    if (argc == 2 && !strcmp(argv[1], "gap")) {
        if (munmap(base + page, page)) return 6;
        puts("span before denied access");
        fflush(stdout);
        memcpy(across, source, sizeof(source));
        return 7;
    }
    if (mprotect(base + page, page, PROT_READ)) return 8;
    if (memcmp(across + 1, source, sizeof(source))) return 9;
    if (argc == 2 && !strcmp(argv[1], "readonly")) {
        puts("span before denied access");
        fflush(stdout);
        memcpy(across, source, sizeof(source));
        return 10;
    }
    if (munmap(base, 2 * page)) return 11;
    puts("ARM64 contiguous VM span passed");
    return 0;
}
