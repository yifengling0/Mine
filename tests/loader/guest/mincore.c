/* SPDX-License-Identifier: MIT */
#include "cocoa_check.h"
#include <errno.h>
#include <mach/vm_param.h>
#include <sys/mman.h>

int main(void) {
    volatile char *mapping = mmap(NULL, PAGE_SIZE * 3, PROT_READ | PROT_WRITE,
                                  MAP_PRIVATE | MAP_ANON, -1, 0);
    CHECK(mapping != MAP_FAILED);
    for (size_t offset = 0; offset < PAGE_SIZE; offset += PAGE_MIN_SIZE) {
        mapping[offset] = 1;
        mapping[PAGE_SIZE * 2 + offset] = 2;
    }
    CHECK(munmap((void *)(mapping + PAGE_SIZE), PAGE_SIZE) == 0);
    char pages[4] = {-1, -1, -1, 81};
    CHECK(mincore((const void *)(mapping + 1), PAGE_SIZE * 2, pages) == 0);
    CHECK(pages[0] == MINCORE_INCORE && pages[1] == 0);
    CHECK(pages[2] == MINCORE_INCORE && pages[3] == 81);
    CHECK(mincore((const void *)mapping, PAGE_SIZE, NULL) == -1 && errno == EFAULT);
    CHECK(mincore((const void *)mapping, PAGE_SIZE, (char *)1) == -1 && errno == EFAULT);
    CHECK(mincore(NULL, 0, NULL) == 0);
    CHECK(munmap((void *)mapping, PAGE_SIZE) == 0);
    CHECK(munmap((void *)(mapping + PAGE_SIZE * 2), PAGE_SIZE) == 0);
    puts("mincore guest pages, unmapped range and output bounds passed");
    return 0;
}
