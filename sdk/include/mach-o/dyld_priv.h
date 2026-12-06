/* SPDX-License-Identifier: MIT */
#ifndef MINE_DYLD_PRIV_H
#define MINE_DYLD_PRIV_H
#include <mach-o/loader.h>
#include <stdbool.h>
#include <stddef.h>
typedef uint32_t dyld_platform_t;
typedef struct {
    dyld_platform_t platform;
    uint32_t version;
} dyld_build_version_t;
/* Map private release-set checks to their macOS SDK thresholds. */
#define dyld_fall_2018_os_versions ((dyld_build_version_t){1, 0x000a0e00})
#define dyld_fall_2020_os_versions ((dyld_build_version_t){1, 0x000a1000})
#define dyld_platform_version_macOS_10_11 ((dyld_build_version_t){1, 0x000a0b00})
#define dyld_platform_version_macOS_10_12 ((dyld_build_version_t){1, 0x000a0c00})
#define dyld_platform_version_macOS_10_13 ((dyld_build_version_t){1, 0x000a0d00})
#define dyld_platform_version_iOS_10_0 ((dyld_build_version_t){2, 0x000a0000})
#define dyld_platform_version_tvOS_10_0 ((dyld_build_version_t){3, 0x000a0000})
#define dyld_platform_version_watchOS_3_0 ((dyld_build_version_t){4, 0x00030000})
#define dyld_platform_version_bridgeOS_2_0 ((dyld_build_version_t){5, 0x00020000})
typedef void (*_dyld_objc_notify_mapped)(unsigned, const char *const[],
                                         const struct mach_header *const[]);
typedef void (*_dyld_objc_notify_init)(const char *, const struct mach_header *);
typedef void (*_dyld_objc_notify_unmapped)(const char *, const struct mach_header *);
#ifdef __cplusplus
extern "C" {
#endif
void _dyld_objc_notify_register(_dyld_objc_notify_mapped, _dyld_objc_notify_init,
                                _dyld_objc_notify_unmapped);
bool _dyld_is_memory_immutable(const void *, size_t);
bool _availability_version_check(uint32_t,const dyld_build_version_t *);
bool dyld_program_sdk_at_least(dyld_build_version_t);
bool dyld_program_minos_at_least(dyld_build_version_t);
const char *dyld_image_path_containing_address(const void *);
const struct mach_header *dyld_image_header_containing_address(const void *);
const void *_dyld_get_shared_cache_range(size_t *);
bool _dyld_shared_cache_contains_path(const char *);
bool dyld_shared_cache_some_image_overridden(void);
const char *_dyld_get_objc_selector(const char *);
#ifdef __BLOCKS__
void _dyld_for_each_objc_class(const char *, void (^)(void *, bool, bool *));
void _dyld_for_each_objc_protocol(const char *, void (^)(void *, bool, bool *));
#endif
#ifdef __cplusplus
}
#endif
#endif
