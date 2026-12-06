/* SPDX-License-Identifier: MIT */
#ifndef MINE_MALLOC_H
#define MINE_MALLOC_H
#include <mach/mach_types.h>
#include <stddef.h>
#ifdef __cplusplus
extern "C" {
#endif
typedef struct malloc_introspection_t malloc_introspection_t;
typedef struct _malloc_zone_t {
    void *reserved1, *reserved2;
    size_t (*size)(struct _malloc_zone_t *, const void *);
    void *(*malloc)(struct _malloc_zone_t *, size_t);
    void *(*calloc)(struct _malloc_zone_t *, size_t, size_t);
    void *(*valloc)(struct _malloc_zone_t *, size_t);
    void (*free)(struct _malloc_zone_t *, void *);
    void *(*realloc)(struct _malloc_zone_t *, void *, size_t);
    void (*destroy)(struct _malloc_zone_t *);
    const char *zone_name;
    unsigned (*batch_malloc)(struct _malloc_zone_t *, size_t, void **, unsigned);
    void (*batch_free)(struct _malloc_zone_t *, void **, unsigned);
    malloc_introspection_t *introspect;
    unsigned version;
    void *(*memalign)(struct _malloc_zone_t *, size_t, size_t);
    void (*free_definite_size)(struct _malloc_zone_t *, void *, size_t);
    size_t (*pressure_relief)(struct _malloc_zone_t *, size_t);
    boolean_t (*claimed_address)(struct _malloc_zone_t *, void *);
    void (*try_free_default)(struct _malloc_zone_t *, void *);
} malloc_zone_t;
typedef struct malloc_statistics_t {
    unsigned blocks_in_use;
    size_t size_in_use, max_size_in_use, size_allocated;
} malloc_statistics_t;
typedef struct {
    vm_address_t address;
    vm_size_t size;
} vm_range_t;
typedef kern_return_t memory_reader_t(task_t, vm_address_t, vm_size_t, void **);
typedef void vm_range_recorder_t(task_t, void *, unsigned, vm_range_t *, unsigned);
kern_return_t malloc_get_all_zones(task_t, memory_reader_t *, vm_address_t **, unsigned *);
#define MALLOC_PTR_IN_USE_RANGE_TYPE 1
#define MALLOC_PTR_REGION_RANGE_TYPE 2
#define MALLOC_ADMIN_REGION_RANGE_TYPE 4
struct malloc_introspection_t {
    kern_return_t (*enumerator)(task_t, void *, unsigned, vm_address_t, memory_reader_t *,
                                vm_range_recorder_t *);
    size_t (*good_size)(malloc_zone_t *, size_t);
    boolean_t (*check)(malloc_zone_t *);
    void (*print)(malloc_zone_t *, boolean_t);
    void (*log)(malloc_zone_t *, void *);
    void (*force_lock)(malloc_zone_t *);
    void (*force_unlock)(malloc_zone_t *);
    void (*statistics)(malloc_zone_t *, malloc_statistics_t *);
    boolean_t (*zone_locked)(malloc_zone_t *);
};
malloc_zone_t *malloc_default_zone(void);
malloc_zone_t *malloc_default_purgeable_zone(void);
void malloc_make_purgeable(void *);
int malloc_make_nonpurgeable(void *);
malloc_zone_t *malloc_create_zone(vm_size_t, unsigned);
void malloc_destroy_zone(malloc_zone_t *);
void malloc_zone_register(malloc_zone_t *);
void malloc_zone_unregister(malloc_zone_t *);
void malloc_set_zone_name(malloc_zone_t *, const char *);
const char *malloc_get_zone_name(malloc_zone_t *);
malloc_zone_t *malloc_zone_from_ptr(const void *);
size_t malloc_size(const void *);
size_t malloc_good_size(size_t);
void *malloc_zone_malloc(malloc_zone_t *, size_t);
void *malloc_zone_calloc(malloc_zone_t *, size_t, size_t);
void *malloc_zone_realloc(malloc_zone_t *, void *, size_t);
void *malloc_zone_valloc(malloc_zone_t *, size_t);
void *malloc_zone_memalign(malloc_zone_t *, size_t, size_t);
void malloc_zone_free(malloc_zone_t *, void *);
unsigned malloc_zone_batch_malloc(malloc_zone_t *, size_t, void **, unsigned);
void malloc_zone_batch_free(malloc_zone_t *, void **, unsigned);
void malloc_zone_statistics(malloc_zone_t *, malloc_statistics_t *);
size_t malloc_zone_pressure_relief(malloc_zone_t *, size_t);
#ifdef __cplusplus
}
#endif
#endif
