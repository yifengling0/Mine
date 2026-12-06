/* SPDX-License-Identifier: MIT */
#include <errno.h>
#include <malloc/malloc.h>
#include <mach/mach.h>
#include <pthread.h>
#include <stdlib.h>
#include <string.h>
#include "allocation_log.inc"

extern void *mine_host_zone_allocate(uintptr_t, size_t, size_t, size_t, int);
extern void mine_host_zone_free(uintptr_t, void *);
extern void *mine_host_zone_realloc(uintptr_t, void *, size_t);
extern void mine_host_zone_destroy(uintptr_t);
extern size_t mine_host_allocation_size(uintptr_t, const void *);
extern uintptr_t mine_host_allocation_owner(const void *);
extern size_t mine_host_malloc_good_size(size_t);
extern size_t mine_host_purgeable_good_size(size_t);
extern size_t mine_host_purgeable_pressure_relief(size_t);
extern void mine_host_zone_statistics(uintptr_t, malloc_statistics_t *);

_Static_assert(offsetof(malloc_zone_t, size) == 16, "Darwin zone callbacks");
_Static_assert(offsetof(malloc_zone_t, version) == 104, "Darwin zone version");
_Static_assert(offsetof(malloc_zone_t, memalign) == 112, "Darwin zone memalign");
_Static_assert(sizeof(malloc_zone_t) == 152, "Darwin version 13 zone layout");

static malloc_zone_t default_zone, purgeable_zone;
typedef struct ZoneEntry {
    malloc_zone_t *zone;
    struct ZoneEntry *next;
    uint64_t sequence;
    unsigned readers;
    int owned;
} ZoneEntry;
static ZoneEntry default_entry = {.zone = &default_zone};
static ZoneEntry purgeable_entry = {.zone = &purgeable_zone, .next = &default_entry,
                                    .sequence = 1, .owned = 1};
static ZoneEntry *zones = &purgeable_entry;
static pthread_mutex_t zone_lock = PTHREAD_MUTEX_INITIALIZER;
static pthread_cond_t zone_changed = PTHREAD_COND_INITIALIZER;
static uint64_t next_sequence = 2;

static size_t snapshot_local_zones(vm_address_t *addresses, size_t capacity) {
    pthread_mutex_lock(&zone_lock);
    size_t count = 1;
    if (capacity) addresses[0] = (vm_address_t)&default_zone;
    for (ZoneEntry *entry = zones; entry; entry = entry->next) {
        if (entry->zone == &default_zone) continue;
        if (count < capacity) addresses[count] = (vm_address_t)entry->zone;
        ++count;
    }
    pthread_mutex_unlock(&zone_lock);
    return count;
}
#include "allocation_zone_snapshot.inc"

static uintptr_t identifier(malloc_zone_t *zone) {
    if (zone == &default_zone) return 1;
    if (zone == &purgeable_zone) return 2;
    return (uintptr_t)zone;
}
static size_t zone_size(malloc_zone_t *zone, const void *pointer) {
    return mine_host_allocation_size(identifier(zone), pointer);
}
static void *zone_malloc(malloc_zone_t *zone, size_t size) {
    return mine_host_zone_allocate(identifier(zone), 1, size, 0, 0);
}
static void *zone_calloc(malloc_zone_t *zone, size_t count, size_t size) {
    return mine_host_zone_allocate(identifier(zone), count, size, 0, 1);
}
static void *zone_valloc(malloc_zone_t *zone, size_t size) {
    return mine_host_zone_allocate(identifier(zone), 1, size, 4096, 1);
}
static void *zone_memalign(malloc_zone_t *zone, size_t alignment, size_t size) {
    if (alignment < sizeof(void *) || (alignment & (alignment - 1))) {
        errno = EINVAL;
        return NULL;
    }
    return mine_host_zone_allocate(identifier(zone), 1, size, alignment, 0);
}
static void zone_free(malloc_zone_t *zone, void *pointer) {
    mine_host_zone_free(identifier(zone), pointer);
}
static void *zone_realloc(malloc_zone_t *zone, void *pointer, size_t size) {
    return mine_host_zone_realloc(identifier(zone), pointer, size);
}
static void zone_free_definite(malloc_zone_t *zone, void *pointer, size_t size) {
    size_t known = zone_size(zone, pointer);
    if (!known && zone == &purgeable_zone)
        known = zone_size(&default_zone, pointer);
    if (pointer && known != size)
        abort();
    zone_free(zone, pointer);
}
static void zone_stats(malloc_zone_t *zone, malloc_statistics_t *out) {
    mine_host_zone_statistics(identifier(zone), out);
}
static size_t zone_good_size(malloc_zone_t *zone, size_t size) {
    return zone == &purgeable_zone ? mine_host_purgeable_good_size(size) :
                                    mine_host_malloc_good_size(size);
}
static size_t purgeable_pressure_relief(malloc_zone_t *zone, size_t goal) {
    (void)zone;
    return mine_host_purgeable_pressure_relief(goal);
}
static void zone_destroy(malloc_zone_t *zone) {
    if (zone == &default_zone || zone == &purgeable_zone)
        abort();
    mine_host_zone_destroy(identifier(zone));
    free(zone);
}
/* Only supported introspection entries are advertised. Remote enumeration,
 * debugger locking and allocator logging require separate implementation. */
static malloc_introspection_t introspection = {.good_size = zone_good_size,
                                               .statistics = zone_stats};
static malloc_zone_t default_zone = {.size = zone_size,
                                     .malloc = zone_malloc,
                                     .calloc = zone_calloc,
                                     .valloc = zone_valloc,
                                     .free = zone_free,
                                     .realloc = zone_realloc,
                                     .destroy = zone_destroy,
                                     .zone_name = "Mine default zone",
                                     .introspect = &introspection,
                                     .version = 6,
                                     .memalign = zone_memalign,
                                     .free_definite_size = zone_free_definite};
malloc_zone_t *malloc_default_zone(void) {
    return &default_zone;
}
static malloc_zone_t purgeable_zone = {.size = zone_size,
                                       .malloc = zone_malloc,
                                       .calloc = zone_calloc,
                                       .valloc = zone_valloc,
                                       .free = zone_free,
                                       .realloc = zone_realloc,
                                       .destroy = zone_destroy,
                                       .zone_name = "DefaultPurgeableMallocZone",
                                       .introspect = &introspection,
                                       .version = 8,
                                       .memalign = zone_memalign,
                                       .free_definite_size = zone_free_definite,
                                       .pressure_relief = purgeable_pressure_relief};
malloc_zone_t *malloc_default_purgeable_zone(void) {
    return &purgeable_zone;
}
static ZoneEntry *find_zone(malloc_zone_t *zone) {
    for (ZoneEntry *entry = zones; entry; entry = entry->next)
        if (entry->zone == zone)
            return entry;
    return NULL;
}
static int register_zone(malloc_zone_t *zone, int owned) {
    ZoneEntry *entry = malloc(sizeof(*entry));
    if (!entry)
        return -1;
    *entry = (ZoneEntry){.zone = zone, .owned = owned};
    pthread_mutex_lock(&zone_lock);
    if (find_zone(zone)) {
        pthread_mutex_unlock(&zone_lock);
        free(entry);
        return 0;
    }
    entry->sequence = next_sequence++;
    entry->next = zones;
    zones = entry;
    pthread_mutex_unlock(&zone_lock);
    return 0;
}
void malloc_zone_register(malloc_zone_t *zone) {
    if (!zone || !zone->size || !zone->malloc || !zone->free || register_zone(zone, 0))
        abort();
}
void malloc_zone_unregister(malloc_zone_t *zone) {
    if (zone == &default_zone || zone == &purgeable_zone)
        abort();
    pthread_mutex_lock(&zone_lock);
    ZoneEntry **link = &zones;
    while (*link && (*link)->zone != zone)
        link = &(*link)->next;
    ZoneEntry *entry = *link;
    if (entry)
        *link = entry->next;
    while (entry && entry->readers)
        pthread_cond_wait(&zone_changed, &zone_lock);
    pthread_mutex_unlock(&zone_lock);
    free(entry);
}
malloc_zone_t *malloc_create_zone(vm_size_t initial, unsigned flags) {
    (void)initial; // Allocation arenas grow on demand.
    if (flags) {
        errno = ENOTSUP;
        return NULL;
    }
    malloc_zone_t *zone = malloc(sizeof(*zone));
    if (!zone)
        return NULL;
    *zone = default_zone;
    zone->zone_name = "Mine allocation zone";
    if (register_zone(zone, 1)) {
        free(zone);
        return NULL;
    }
    return zone;
}
void malloc_destroy_zone(malloc_zone_t *zone) {
    if (zone == &default_zone || zone == &purgeable_zone)
        abort();
    malloc_set_zone_name(zone, NULL);
    malloc_zone_unregister(zone);
    zone->destroy(zone);
}
void malloc_set_zone_name(malloc_zone_t *zone, const char *name) {
    size_t length = name ? strlen(name) + 1 : 0;
    char *copy = name ? zone->malloc(zone, length) : NULL;
    if (name && !copy)
        return;
    if (copy)
        memcpy(copy, name, length);
    pthread_mutex_lock(&zone_lock);
    const char *old = zone->zone_name;
    zone->zone_name = copy;
    pthread_mutex_unlock(&zone_lock);
    if (old) {
        /* Names survive unregistration. They are allocated by their own zone;
         * also accept a client-supplied name from another registered allocator. */
        if (zone->size(zone, old))
            zone->free(zone, (void *)old);
        else {
            malloc_zone_t *owner = malloc_zone_from_ptr(old);
            if (owner)
                owner->free(owner, (void *)old);
        }
    }
}
const char *malloc_get_zone_name(malloc_zone_t *zone) {
    return zone->zone_name;
}
/* Each callback retains its registry entry. Unregistration removes it from
 * future searches and waits for active callbacks before permitting destruction.
 * Sequence cursors avoid keeping a pointer to another entry across a callback;
 * callbacks may register/unregister other zones without invalidating traversal.
 * A callback must not unregister its own zone while it is executing. */
static ZoneEntry *acquire_zone(uint64_t *cursor, int custom_only) {
    pthread_mutex_lock(&zone_lock);
    ZoneEntry *entry = zones;
    while (entry && (entry->sequence >= *cursor ||
                     (custom_only && (entry->owned || entry->zone == &default_zone))))
        entry = entry->next;
    if (entry) {
        ++entry->readers;
        *cursor = entry->sequence;
    }
    pthread_mutex_unlock(&zone_lock);
    return entry;
}
static void release_zone(ZoneEntry *entry) {
    pthread_mutex_lock(&zone_lock);
    if (!--entry->readers)
        pthread_cond_broadcast(&zone_changed);
    pthread_mutex_unlock(&zone_lock);
}
malloc_zone_t *malloc_zone_from_ptr(const void *pointer) {
    if (!pointer)
        return NULL;
    uintptr_t owner = mine_host_allocation_owner(pointer);
    if (owner == 1)
        return &default_zone;
    if (owner == 2)
        return &purgeable_zone;
    if (owner) {
        pthread_mutex_lock(&zone_lock);
        ZoneEntry *entry = find_zone((malloc_zone_t *)owner);
        malloc_zone_t *zone = entry ? entry->zone : NULL;
        pthread_mutex_unlock(&zone_lock);
        return zone;
    }
    uint64_t cursor = UINT64_MAX;
    ZoneEntry *entry;
    while ((entry = acquire_zone(&cursor, 1))) {
        malloc_zone_t *zone = entry->zone;
        size_t size = zone->size(zone, pointer);
        release_zone(entry);
        if (size)
            return zone;
    }
    return NULL;
}
size_t malloc_size(const void *pointer) {
    if (!pointer)
        return 0;
    // A normal malloc is in the default zone. One host lookup suffices when
    // the application has left its size callback in place.
    if (default_zone.size == zone_size) {
        size_t size = mine_host_allocation_size(1, pointer);
        if (size)
            return size;
    }
    malloc_zone_t *zone = malloc_zone_from_ptr(pointer);
    return zone ? zone->size(zone, pointer) : 0;
}
size_t malloc_good_size(size_t size) {
    return mine_host_malloc_good_size(size);
}
void *malloc_zone_malloc(malloc_zone_t *zone, size_t size) {
    void *result = zone->malloc(zone, size);
    mine_allocation_log(stack_logging_type_alloc, zone, size, 0, (uintptr_t)result);
    return result;
}
void *malloc_zone_calloc(malloc_zone_t *zone, size_t count, size_t size) {
    void *result = zone->calloc(zone, count, size);
    mine_allocation_log(stack_logging_type_alloc | stack_logging_flag_cleared,
                         zone, count * size, 0, (uintptr_t)result);
    return result;
}
void *malloc_zone_realloc(malloc_zone_t *zone, void *pointer, size_t size) {
    uintptr_t old = (uintptr_t)pointer;
    void *result = zone->realloc(zone, pointer, size);
    mine_allocation_log(stack_logging_type_alloc | stack_logging_type_dealloc,
                         zone, old, size, (uintptr_t)result);
    return result;
}
void *malloc_zone_valloc(malloc_zone_t *zone, size_t size) {
    void *result = zone->valloc(zone, size);
    mine_allocation_log(stack_logging_type_alloc, zone, size, 0, (uintptr_t)result);
    return result;
}
void *malloc_zone_memalign(malloc_zone_t *zone, size_t alignment, size_t size) {
    if (zone->version < 5 || !zone->memalign) {
        errno = ENOTSUP;
        return NULL;
    }
    void *result = zone->memalign(zone, alignment, size);
    mine_allocation_log(stack_logging_type_alloc, zone, size, 0, (uintptr_t)result);
    return result;
}
void malloc_zone_free(malloc_zone_t *zone, void *pointer) {
    mine_allocation_log(stack_logging_type_dealloc, zone, (uintptr_t)pointer, 0, 0);
    zone->free(zone, pointer);
}
unsigned malloc_zone_batch_malloc(malloc_zone_t *zone, size_t size, void **out, unsigned count) {
    unsigned done = 0;
    if (zone->batch_malloc)
        done = zone->batch_malloc(zone, size, out, count);
    else
        while (done < count && (out[done] = zone->malloc(zone, size)))
            ++done;
    for (unsigned i = 0; i < done; ++i)
        mine_allocation_log(stack_logging_type_alloc, zone, size, 0, (uintptr_t)out[i]);
    return done;
}
void malloc_zone_batch_free(malloc_zone_t *zone, void **pointers, unsigned count) {
    for (unsigned i = 0; i < count; ++i)
        mine_allocation_log(stack_logging_type_dealloc, zone, (uintptr_t)pointers[i], 0, 0);
    if (zone->batch_free) {
        zone->batch_free(zone, pointers, count);
        return;
    }
    for (unsigned i = 0; i < count; ++i)
        zone->free(zone, pointers[i]);
}
void malloc_zone_statistics(malloc_zone_t *zone, malloc_statistics_t *stats) {
    if (!zone) {
        memset(stats, 0, sizeof(*stats));
        uint64_t cursor = UINT64_MAX;
        ZoneEntry *entry;
        while ((entry = acquire_zone(&cursor, 0))) {
            malloc_statistics_t current;
            malloc_zone_statistics(entry->zone, &current);
            release_zone(entry);
            uint64_t blocks = (uint64_t)stats->blocks_in_use + current.blocks_in_use;
            stats->blocks_in_use = blocks > UINT32_MAX ? UINT32_MAX : (unsigned)blocks;
            stats->size_in_use += current.size_in_use;
            stats->max_size_in_use += current.max_size_in_use;
            stats->size_allocated += current.size_allocated;
        }
        return;
    }
    if (!zone->introspect || !zone->introspect->statistics) {
        memset(stats, 0, sizeof(*stats));
        return;
    }
    zone->introspect->statistics(zone, stats);
}
size_t malloc_zone_pressure_relief(malloc_zone_t *zone, size_t goal) {
    if (zone)
        return zone->version >= 8 && zone->pressure_relief ? zone->pressure_relief(zone, goal) : 0;
    size_t released = 0;
    uint64_t cursor = UINT64_MAX;
    ZoneEntry *entry;
    while ((!goal || released < goal) && (entry = acquire_zone(&cursor, 0))) {
        released += malloc_zone_pressure_relief(entry->zone, goal ? goal - released : 0);
        release_zone(entry);
    }
    return released;
}
