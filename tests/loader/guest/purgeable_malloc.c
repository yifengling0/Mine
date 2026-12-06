/* SPDX-License-Identifier: MIT */
#include <errno.h>
#include <mach/mach.h>
#include <malloc/malloc.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

#define CHECK(condition) do { \
    if (!(condition)) { fprintf(stderr, "line %d: %s\n", __LINE__, #condition); return 1; } \
} while (0)

int main(void) {
    malloc_zone_t *zone = malloc_default_purgeable_zone();
    CHECK(zone && zone != malloc_default_zone());
    unsigned char *small = malloc_zone_malloc(zone, 16);
    CHECK(small && malloc_zone_from_ptr(small) == malloc_default_zone());
    memset(small, 0x2a, 16);
    unsigned char *buffer = malloc_zone_realloc(zone, small, 64 * 1024);
    CHECK(buffer && buffer[0] == 0x2a && buffer[15] == 0x2a);
    CHECK(malloc_zone_from_ptr(buffer) == zone && malloc_size(buffer) >= 64 * 1024);
    CHECK(!((uintptr_t)buffer & vm_page_mask));
    buffer = realloc(buffer, 128 * 1024);
    CHECK(buffer && malloc_zone_from_ptr(buffer) == zone && buffer[15] == 0x2a);
    malloc_statistics_t stats = {0};
    malloc_zone_statistics(zone, &stats);
    CHECK(stats.blocks_in_use == 1 && stats.size_in_use >= 128 * 1024);

    memset(buffer, 0x5a, 128 * 1024);
    malloc_make_purgeable(buffer);
    int state = -1;
    CHECK(vm_purgable_control(mach_task_self(), (vm_address_t)buffer, VM_PURGABLE_GET_STATE, &state) == KERN_SUCCESS);
    CHECK(state == VM_PURGABLE_VOLATILE);
    CHECK(malloc_zone_pressure_relief(zone, 0) >= 128 * 1024);
    CHECK(malloc_make_nonpurgeable(buffer) == EFAULT);
    CHECK(buffer[0] == 0 && buffer[128 * 1024 - 1] == 0);
    free(buffer);

    buffer = malloc_zone_calloc(zone, 2, 32 * 1024);
    CHECK(buffer && !buffer[0] && !buffer[64 * 1024 - 1]);
    malloc_zone_free(zone, buffer);
    buffer = malloc_zone_memalign(zone, 64 * 1024, 64 * 1024);
    CHECK(buffer && !((uintptr_t)buffer & (64 * 1024 - 1)));
    zone->free_definite_size(zone, buffer, malloc_size(buffer));
    CHECK(!malloc_zone_calloc(zone, SIZE_MAX, 2) && errno == ENOMEM);
    malloc_zone_statistics(zone, &stats);
    CHECK(!stats.blocks_in_use && !stats.size_in_use);
    puts("purgeable malloc zone: ownership, pressure relief and allocator transitions");
    return 0;
}
