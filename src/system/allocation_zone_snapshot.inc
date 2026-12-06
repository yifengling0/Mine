/* SPDX-License-Identifier: MIT */
#include <limits.h>

typedef struct LocalZoneSnapshot {
    size_t capacity;
    vm_address_t addresses[];
} LocalZoneSnapshot;

static pthread_key_t zone_snapshot_key;
static pthread_once_t zone_snapshot_once = PTHREAD_ONCE_INIT;
static int zone_snapshot_key_error;

static void init_zone_snapshot(void) {
    zone_snapshot_key_error = pthread_key_create(&zone_snapshot_key, free);
}

kern_return_t malloc_get_all_zones(task_t task, memory_reader_t *reader,
                                  vm_address_t **addresses, unsigned *count) {
    if (!addresses || !count) return KERN_INVALID_ARGUMENT;
    *addresses = NULL;
    *count = 0;
    if (task != mach_task_self()) return KERN_NOT_SUPPORTED;

    pthread_once(&zone_snapshot_once, init_zone_snapshot);
    if (zone_snapshot_key_error) return KERN_RESOURCE_SHORTAGE;
    LocalZoneSnapshot *snapshot = pthread_getspecific(zone_snapshot_key);
    size_t total;
    for (;;) {
        total = snapshot_local_zones(snapshot ? snapshot->addresses : NULL,
                                     snapshot ? snapshot->capacity : 0);
        if (snapshot && total <= snapshot->capacity) break;
        if (total > UINT_MAX || total > (SIZE_MAX - sizeof(*snapshot)) / sizeof(vm_address_t))
            return KERN_RESOURCE_SHORTAGE;
        LocalZoneSnapshot *next = malloc(sizeof(*snapshot) + total * sizeof(vm_address_t));
        if (!next) return KERN_RESOURCE_SHORTAGE;
        next->capacity = total;
        if (pthread_setspecific(zone_snapshot_key, next)) {
            free(next);
            return KERN_RESOURCE_SHORTAGE;
        }
        free(snapshot);
        snapshot = next;
    }

    // The direct result is borrowed until the next snapshot on this thread.
    void *result = snapshot->addresses;
    if (reader) {
        kern_return_t status = reader(task, (vm_address_t)snapshot->addresses,
                                      total * sizeof(vm_address_t), &result);
        if (status != KERN_SUCCESS) return status;
        if (!result) return KERN_INVALID_ADDRESS;
    }
    *addresses = result;
    *count = (unsigned)total;
    return KERN_SUCCESS;
}
