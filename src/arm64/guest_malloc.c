/* SPDX-License-Identifier: MIT */
#include <errno.h>
#include <mach/mach.h>
#include <mach/vm_param.h>
#include <malloc/malloc.h>
#include <pthread.h>
#include <stdlib.h>
#include <string.h>

extern void mine_host_arm64_heap_statistics(malloc_statistics_t *);
extern void *mine_host_arm64_purgeable_allocate(size_t, size_t);
extern size_t mine_host_arm64_purgeable_size(const void *);
extern void mine_host_arm64_purgeable_statistics(malloc_statistics_t *);
extern size_t mine_host_arm64_purgeable_pressure_relief(size_t);
_Static_assert(sizeof(malloc_statistics_t) == 32, "Darwin ARM64 allocator statistics ABI");

enum { purgeable_threshold = 32 * 1024 };

static size_t zone_size(malloc_zone_t *zone, const void *pointer) {
    (void)zone;
    size_t size = malloc_size(pointer);
    if (size >= PAGE_SIZE && !((uintptr_t)pointer & PAGE_MASK) &&
        mine_host_arm64_purgeable_size(pointer)) return 0;
    return size;
}
static void *zone_malloc(malloc_zone_t *zone, size_t size) {
    (void)zone;
    return malloc(size);
}
static void *zone_calloc(malloc_zone_t *zone, size_t count, size_t size) {
    (void)zone;
    return calloc(count, size);
}
static void *zone_memalign(malloc_zone_t *zone, size_t alignment, size_t size) {
    (void)zone;
    void *result = NULL;
    int error = posix_memalign(&result, alignment, size);
    if (error) errno = error;
    return result;
}
static void *zone_valloc(malloc_zone_t *zone, size_t size) {
    return zone_memalign(zone, PAGE_SIZE, size);
}
static void *zone_realloc(malloc_zone_t *zone, void *pointer, size_t size) {
    (void)zone;
    return realloc(pointer, size);
}
static void zone_free(malloc_zone_t *zone, void *pointer) {
    (void)zone;
    free(pointer);
}
static void zone_free_definite(malloc_zone_t *zone, void *pointer, size_t size) {
    if (pointer && size != malloc_size(pointer)) abort();
    zone_free(zone, pointer);
}
static void zone_destroy(malloc_zone_t *zone) { (void)zone; abort(); }
static void zone_statistics(malloc_zone_t *zone, malloc_statistics_t *out) {
    (void)zone;
    mine_host_arm64_heap_statistics(out);
}
static malloc_introspection_t default_introspection = { .statistics = zone_statistics };

static malloc_zone_t default_zone = {
    .size = zone_size, .malloc = zone_malloc, .calloc = zone_calloc, .valloc = zone_valloc,
    .free = zone_free, .realloc = zone_realloc, .destroy = zone_destroy,
    .zone_name = "Mine default zone", .introspect = &default_introspection, .version = 6, .memalign = zone_memalign,
    .free_definite_size = zone_free_definite,
};

static size_t purgeable_size(malloc_zone_t *zone, const void *pointer) {
    (void)zone;
    return mine_host_arm64_purgeable_size(pointer);
}

static void *purgeable_malloc(malloc_zone_t *zone, size_t size) {
    return size <= purgeable_threshold ? zone_malloc(zone, size) :
           mine_host_arm64_purgeable_allocate(size, 0);
}

static void *purgeable_calloc(malloc_zone_t *zone, size_t count, size_t size) {
    if (count && size > SIZE_MAX / count) {
        errno = ENOMEM;
        return NULL;
    }
    return count * size <= purgeable_threshold ? zone_calloc(zone, count, size) :
           mine_host_arm64_purgeable_allocate(count * size, 0);
}

static void *purgeable_memalign(malloc_zone_t *zone, size_t alignment, size_t size) {
    if (alignment < sizeof(void *) || (alignment & (alignment - 1))) {
        errno = EINVAL;
        return NULL;
    }
    return size <= purgeable_threshold ? zone_memalign(zone, alignment, size) :
           mine_host_arm64_purgeable_allocate(size, alignment);
}

static void *purgeable_valloc(malloc_zone_t *zone, size_t size) {
    return purgeable_memalign(zone, PAGE_SIZE, size);
}

static void *purgeable_realloc(malloc_zone_t *zone, void *pointer, size_t size) {
    if (!pointer) return purgeable_malloc(zone, size);
    if (size <= purgeable_threshold || mine_host_arm64_purgeable_size(pointer))
        return realloc(pointer, size);
    size_t current = malloc_size(pointer);
    if (!current) abort();
    void *replacement = mine_host_arm64_purgeable_allocate(size, 0);
    if (!replacement) return NULL;
    memcpy(replacement, pointer, current < size ? current : size);
    free(pointer);
    return replacement;
}

static size_t purgeable_good_size(malloc_zone_t *zone, size_t size) {
    (void)zone;
    if (size <= purgeable_threshold) return malloc_good_size(size);
    return size > SIZE_MAX - PAGE_MASK ? size : (size + PAGE_MASK) & ~PAGE_MASK;
}

static void purgeable_statistics(malloc_zone_t *zone, malloc_statistics_t *out) {
    (void)zone;
    mine_host_arm64_purgeable_statistics(out);
}

static size_t purgeable_pressure_relief(malloc_zone_t *zone, size_t goal) {
    (void)zone;
    return mine_host_arm64_purgeable_pressure_relief(goal);
}

static malloc_introspection_t purgeable_introspection = {
    .good_size = purgeable_good_size, .statistics = purgeable_statistics,
};
static malloc_zone_t purgeable_zone = {
    .size = purgeable_size, .malloc = purgeable_malloc, .calloc = purgeable_calloc,
    .valloc = purgeable_valloc, .free = zone_free, .realloc = purgeable_realloc,
    .destroy = zone_destroy, .zone_name = "DefaultPurgeableMallocZone",
    .introspect = &purgeable_introspection, .version = 8, .memalign = purgeable_memalign,
    .free_definite_size = zone_free_definite, .pressure_relief = purgeable_pressure_relief,
};

typedef struct ZoneEntry {
    malloc_zone_t *zone;
    struct ZoneEntry *next;
} ZoneEntry;

static pthread_mutex_t zone_lock = PTHREAD_MUTEX_INITIALIZER;
static ZoneEntry purgeable_entry = {.zone = &purgeable_zone};
static ZoneEntry *zones = &purgeable_entry;

static size_t snapshot_local_zones(vm_address_t *addresses, size_t capacity) {
    pthread_mutex_lock(&zone_lock);
    size_t count = 1;
    if (capacity) addresses[0] = (vm_address_t)&default_zone;
    for (ZoneEntry *entry = zones; entry; entry = entry->next) {
        if (count < capacity) addresses[count] = (vm_address_t)entry->zone;
        ++count;
    }
    pthread_mutex_unlock(&zone_lock);
    return count;
}
#include "../system/allocation_zone_snapshot.inc"

static int register_zone(malloc_zone_t *zone) {
    if (zone == &default_zone || zone == &purgeable_zone) return 0;
    ZoneEntry *entry = malloc(sizeof(*entry));
    if (!entry) return -1;
    pthread_mutex_lock(&zone_lock);
    for (ZoneEntry *current = zones; current; current = current->next) {
        if (current->zone == zone) {
            pthread_mutex_unlock(&zone_lock);
            free(entry);
            return 0;
        }
    }
    *entry = (ZoneEntry){zone, zones};
    zones = entry;
    pthread_mutex_unlock(&zone_lock);
    return 0;
}

void malloc_zone_register(malloc_zone_t *zone) {
    if (!zone || !zone->size || !zone->malloc || !zone->free || register_zone(zone)) abort();
}

void malloc_zone_unregister(malloc_zone_t *zone) {
    if (zone == &purgeable_zone) return;
    pthread_mutex_lock(&zone_lock);
    ZoneEntry **entry = &zones;
    while (*entry && (*entry)->zone != zone) entry = &(*entry)->next;
    ZoneEntry *removed = *entry;
    if (removed) *entry = removed->next;
    pthread_mutex_unlock(&zone_lock);
    free(removed);
}

malloc_zone_t *malloc_default_zone(void) { return &default_zone; }
malloc_zone_t *malloc_default_purgeable_zone(void) { return &purgeable_zone; }
size_t malloc_zone_pressure_relief(malloc_zone_t *zone, size_t goal) {
    if (!zone) zone = &purgeable_zone;
    return zone->version >= 8 && zone->pressure_relief ? zone->pressure_relief(zone, goal) : 0;
}
void malloc_zone_statistics(malloc_zone_t *zone, malloc_statistics_t *out) {
    if (!out) return;
    if (!zone) zone = &default_zone;
    *out = (malloc_statistics_t){0};
    if (zone->introspect && zone->introspect->statistics)
        zone->introspect->statistics(zone, out);
}
malloc_zone_t *malloc_zone_from_ptr(const void *pointer) {
    if (mine_host_arm64_purgeable_size(pointer)) return &purgeable_zone;
    return malloc_size(pointer) ? &default_zone : NULL;
}
void *malloc_zone_malloc(malloc_zone_t *zone, size_t size) { return zone->malloc(zone, size); }
void *malloc_zone_calloc(malloc_zone_t *zone, size_t count, size_t size) {
    return zone->calloc(zone, count, size);
}
void *malloc_zone_realloc(malloc_zone_t *zone, void *pointer, size_t size) {
    return zone->realloc(zone, pointer, size);
}
void *malloc_zone_valloc(malloc_zone_t *zone, size_t size) { return zone->valloc(zone, size); }
void *malloc_zone_memalign(malloc_zone_t *zone, size_t alignment, size_t size) {
    if (zone->version < 5 || !zone->memalign) {
        errno = ENOTSUP;
        return NULL;
    }
    return zone->memalign(zone, alignment, size);
}
void malloc_zone_free(malloc_zone_t *zone, void *pointer) { zone->free(zone, pointer); }
unsigned malloc_zone_batch_malloc(malloc_zone_t *zone, size_t size, void **out, unsigned count) {
    if (zone->batch_malloc) return zone->batch_malloc(zone, size, out, count);
    unsigned done = 0;
    while (done < count && (out[done] = zone->malloc(zone, size))) ++done;
    return done;
}
/* A created zone is a named view over the same ARM allocator: blocks are not
 * segregated, so a zone pointer never owns a distinct arena. Reporting that
 * honestly matters because malloc_zone_from_ptr() must keep answering with the
 * default zone for every live block. */
static void destroy_created_zone(malloc_zone_t *zone) {
    malloc_set_zone_name(zone, NULL);
    free(zone);
}

malloc_zone_t *malloc_create_zone(vm_size_t initial, unsigned flags) {
    (void)initial; /* Arenas grow on demand. */
    if (flags) {
        errno = ENOTSUP;
        return NULL;
    }
    malloc_zone_t *zone = malloc(sizeof(*zone));
    if (!zone) return NULL;
    *zone = default_zone;
    zone->zone_name = "Mine allocation zone";
    zone->destroy = destroy_created_zone;
    if (register_zone(zone)) {
        free(zone);
        return NULL;
    }
    return zone;
}
void malloc_destroy_zone(malloc_zone_t *zone) {
    if (!zone || zone == &default_zone) return;
    malloc_zone_unregister(zone);
    if (zone->destroy) zone->destroy(zone);
}
void malloc_set_zone_name(malloc_zone_t *zone, const char *name) {
    if (!zone) return;
    char *copy = NULL;
    if (name) {
        size_t length = strlen(name) + 1;
        copy = zone->malloc(zone, length);
        if (!copy) return;
        memcpy(copy, name, length);
    }
    pthread_mutex_lock(&zone_lock);
    const char *old = zone->zone_name;
    zone->zone_name = copy;
    pthread_mutex_unlock(&zone_lock);
    if (old && zone->size(zone, old)) zone->free(zone, (void *)old);
}
const char *malloc_get_zone_name(malloc_zone_t *zone) {
    return zone ? zone->zone_name : NULL;
}
void malloc_zone_batch_free(malloc_zone_t *zone, void **pointers, unsigned count) {
    if (zone->batch_free) {
        zone->batch_free(zone, pointers, count);
        return;
    }
    for (unsigned i = 0; i < count; ++i) zone->free(zone, pointers[i]);
}
