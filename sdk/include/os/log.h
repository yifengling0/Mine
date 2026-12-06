/* SPDX-License-Identifier: MIT -- own Cocoa-backed os log API declarations. */
#pragma once
#include <stdint.h>
#include <stdbool.h>
#include <stdarg.h>
typedef uint8_t os_log_type_t __attribute__((swift_wrapper(enum),swift_name("OSLogType")));
static const os_log_type_t __OS_LOG_TYPE_DEFAULT=0,__OS_LOG_TYPE_INFO=1,__OS_LOG_TYPE_DEBUG=2,__OS_LOG_TYPE_ERROR=16,__OS_LOG_TYPE_FAULT=17;
#ifdef __OBJC__
#import <objc/NSObject.h>
@class NSString;
__attribute__((swift_name("OSLog")))
@interface OS_os_log : NSObject {
@public NSString *_subsystem,*_category;BOOL _disabled;
@private char *_subsystemUTF8, *_categoryUTF8;
}
- (instancetype _Nonnull)initWith__subsystem:(const char * _Nonnull)subsystem category:(const char * _Nonnull)category __attribute__((swift_name("init(__subsystem:category:)")));
- (BOOL)isEnabledWithType:(os_log_type_t)type __attribute__((swift_name("isEnabled(type:)")));
@end
typedef OS_os_log *os_log_t;
#define MINE_OS_LOG_GLOBAL(value) ((__bridge os_log_t)(void *)&(value))
#define MINE_OS_LOG_RETAINED __attribute__((ns_returns_retained))
#else
typedef struct os_log_s *os_log_t;
#define MINE_OS_LOG_GLOBAL(value) ((os_log_t)&(value))
#define MINE_OS_LOG_RETAINED
#endif
#ifdef __cplusplus
extern "C" {
#endif
extern const struct os_log_s _os_log_default, _os_log_disabled;
#define OS_LOG_DEFAULT MINE_OS_LOG_GLOBAL(_os_log_default)
#define OS_LOG_DISABLED MINE_OS_LOG_GLOBAL(_os_log_disabled)
os_log_t os_log_create(const char *subsystem, const char *category) MINE_OS_LOG_RETAINED;
os_log_t _os_log_create(void *dso, const char *subsystem, const char *category) MINE_OS_LOG_RETAINED;
bool os_log_type_enabled(os_log_t log, os_log_type_t type);
void _os_log_internal(void *dso, os_log_t log, os_log_type_t type, const char *format, ...);
void _os_log_impl(void *dso, os_log_t log, os_log_type_t type, const char *format, uint8_t *buf, uint32_t size);
void _os_log_debug_impl(void *dso, os_log_t log, os_log_type_t type, const char *format, uint8_t *buf, uint32_t size);
void _os_log_error_impl(void *dso, os_log_t log, os_log_type_t type, const char *format, uint8_t *buf, uint32_t size);
void _os_log_fault_impl(void *dso, os_log_t log, os_log_type_t type, const char *format, uint8_t *buf, uint32_t size);
#if defined(__clang__) && !defined(__swift__)
extern void *__dso_handle;
#endif
#ifdef __cplusplus
}
#endif
#ifndef __swift__
#define OS_LOG_TYPE_DEFAULT __OS_LOG_TYPE_DEFAULT
#define OS_LOG_TYPE_INFO __OS_LOG_TYPE_INFO
#define OS_LOG_TYPE_DEBUG __OS_LOG_TYPE_DEBUG
#define OS_LOG_TYPE_ERROR __OS_LOG_TYPE_ERROR
#define OS_LOG_TYPE_FAULT __OS_LOG_TYPE_FAULT
#if defined(__clang__)
#define MINE_OS_LOG_CALL(impl, log, type, format, ...) do { \
    os_log_t mine_log = (log); \
    os_log_type_t mine_type = (type); \
    if (os_log_type_enabled(mine_log, mine_type)) { \
        uint8_t mine_payload[__builtin_os_log_format_buffer_size(format, ##__VA_ARGS__)]; \
        __builtin_os_log_format(mine_payload, format, ##__VA_ARGS__); \
        impl(&__dso_handle, mine_log, mine_type, format, mine_payload, sizeof(mine_payload)); \
    } \
} while (0)
#define os_log_with_type(log, type, format, ...) MINE_OS_LOG_CALL(_os_log_impl, log, type, format, ##__VA_ARGS__)
#define os_log(log, format, ...) os_log_with_type(log, OS_LOG_TYPE_DEFAULT, format, ##__VA_ARGS__)
#define os_log_info(log, format, ...) os_log_with_type(log, OS_LOG_TYPE_INFO, format, ##__VA_ARGS__)
#define os_log_debug(log, format, ...) MINE_OS_LOG_CALL(_os_log_debug_impl, log, OS_LOG_TYPE_DEBUG, format, ##__VA_ARGS__)
#define os_log_error(log, format, ...) MINE_OS_LOG_CALL(_os_log_error_impl, log, OS_LOG_TYPE_ERROR, format, ##__VA_ARGS__)
#define os_log_fault(log, format, ...) MINE_OS_LOG_CALL(_os_log_fault_impl, log, OS_LOG_TYPE_FAULT, format, ##__VA_ARGS__)
#endif
#endif
