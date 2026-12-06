/* SPDX-License-Identifier: MIT */
#include "cocoa_check.h"
#include <mach/mach.h>
#include <malloc/malloc.h>
#include <string.h>

static vm_address_t reader_copy[16];
static unsigned reads;

static kern_return_t memory_reader(task_t task, vm_address_t address, vm_size_t bytes, void **result) {
    CHECK(task == mach_task_self() && bytes <= sizeof(reader_copy));
    memcpy(reader_copy, (const void *)address, bytes);
    *result = reader_copy;
    ++reads;
    return KERN_SUCCESS;
}

static int has_zone(vm_address_t *zones, unsigned count, malloc_zone_t *zone) {
    for (unsigned i = 0; i < count; ++i) {
        if (zones[i] == (vm_address_t)zone) return 1;
    }
    return 0;
}

int main(void) {
    vm_address_t *zones = NULL;
    unsigned count = 0;
    task_t task = mach_task_self();
    CHECK(malloc_get_all_zones(task, NULL, &zones, &count) == KERN_SUCCESS && count);
    CHECK(zones[0] == (vm_address_t)malloc_default_zone());
    unsigned baseline = count;

    malloc_zone_t *zone = malloc_create_zone(0, 0);
    CHECK(zone);
    malloc_set_zone_name(zone, "Mine test zone");
    CHECK(!strcmp(malloc_get_zone_name(zone), "Mine test zone"));
    CHECK(malloc_get_all_zones(task, memory_reader, &zones, &count) == KERN_SUCCESS);
    CHECK(zones == reader_copy && reads == 1 && count == baseline + 1 && has_zone(zones, count, zone));
    malloc_zone_unregister(zone);
    CHECK(malloc_get_all_zones(task, NULL, &zones, &count) == KERN_SUCCESS);
    CHECK(count == baseline && !has_zone(zones, count, zone));
    malloc_zone_register(zone);
    CHECK(malloc_get_all_zones(task, NULL, &zones, &count) == KERN_SUCCESS);
    CHECK(count == baseline + 1 && has_zone(zones, count, zone));
    malloc_destroy_zone(zone);
    CHECK(malloc_get_all_zones(task, NULL, &zones, &count) == KERN_SUCCESS && count == baseline);
    CHECK(malloc_get_all_zones(MACH_PORT_NULL, NULL, &zones, &count) == KERN_NOT_SUPPORTED);
    CHECK(!zones && !count);
    puts("malloc zone snapshots, reader callback and registry lifetime passed");
    return 0;
}
