/* SPDX-License-Identifier: MIT */
#ifndef MINE_XPC_H
#define MINE_XPC_H
#include <stdbool.h>
#include <stddef.h>
#include <stdint.h>
#include <sys/types.h>
#include <uuid/uuid.h>
#include <dispatch/dispatch.h>

#ifdef __OBJC__
#import <objc/NSObject.h>
@protocol OS_xpc_object <NSObject>
@end
typedef id<OS_xpc_object> xpc_object_t;
@protocol OS_xpc_connection <OS_xpc_object>
@end
typedef id<OS_xpc_connection> xpc_connection_t;
#define MINE_XPC_GLOBAL(value) ((__bridge xpc_object_t)(void *)&(value))
#define MINE_XPC_RETAINED __attribute__((ns_returns_retained))
#else
typedef void *xpc_object_t;
typedef xpc_object_t xpc_connection_t;
#define MINE_XPC_GLOBAL(value) ((xpc_object_t)&(value))
#define MINE_XPC_RETAINED
#endif
#ifdef __cplusplus
extern "C" {
#endif
typedef const struct _xpc_type_s *xpc_type_t;
extern const struct _xpc_type_s _xpc_type_activity;
#define XPC_TYPE_ACTIVITY (&_xpc_type_activity)
extern const struct _xpc_type_s _xpc_type_array;
#define XPC_TYPE_ARRAY (&_xpc_type_array)
extern const struct _xpc_type_s _xpc_type_bool;
#define XPC_TYPE_BOOL (&_xpc_type_bool)
extern const struct _xpc_type_s _xpc_type_connection;
#define XPC_TYPE_CONNECTION (&_xpc_type_connection)
extern const struct _xpc_type_s _xpc_type_data;
#define XPC_TYPE_DATA (&_xpc_type_data)
extern const struct _xpc_type_s _xpc_type_date;
#define XPC_TYPE_DATE (&_xpc_type_date)
extern const struct _xpc_type_s _xpc_type_dictionary;
#define XPC_TYPE_DICTIONARY (&_xpc_type_dictionary)
extern const struct _xpc_type_s _xpc_type_double;
#define XPC_TYPE_DOUBLE (&_xpc_type_double)
extern const struct _xpc_type_s _xpc_type_endpoint;
#define XPC_TYPE_ENDPOINT (&_xpc_type_endpoint)
extern const struct _xpc_type_s _xpc_type_error;
#define XPC_TYPE_ERROR (&_xpc_type_error)
extern const struct _xpc_type_s _xpc_type_fd;
#define XPC_TYPE_FD (&_xpc_type_fd)
extern const struct _xpc_type_s _xpc_type_int64;
#define XPC_TYPE_INT64 (&_xpc_type_int64)
extern const struct _xpc_type_s _xpc_type_null;
#define XPC_TYPE_NULL (&_xpc_type_null)
extern const struct _xpc_type_s _xpc_type_shmem;
#define XPC_TYPE_SHMEM (&_xpc_type_shmem)
extern const struct _xpc_type_s _xpc_type_string;
#define XPC_TYPE_STRING (&_xpc_type_string)
extern const struct _xpc_type_s _xpc_type_uint64;
#define XPC_TYPE_UINT64 (&_xpc_type_uint64)
extern const struct _xpc_type_s _xpc_type_uuid;
#define XPC_TYPE_UUID (&_xpc_type_uuid)
extern const struct _xpc_bool_s _xpc_bool_true;
#define XPC_BOOL_TRUE MINE_XPC_GLOBAL(_xpc_bool_true)
extern const struct _xpc_bool_s _xpc_bool_false;
#define XPC_BOOL_FALSE MINE_XPC_GLOBAL(_xpc_bool_false)
extern const struct _xpc_dictionary_s _xpc_error_connection_interrupted;
#define XPC_ERROR_CONNECTION_INTERRUPTED MINE_XPC_GLOBAL(_xpc_error_connection_interrupted)
extern const struct _xpc_dictionary_s _xpc_error_connection_invalid;
#define XPC_ERROR_CONNECTION_INVALID MINE_XPC_GLOBAL(_xpc_error_connection_invalid)
extern const struct _xpc_dictionary_s _xpc_error_termination_imminent;
#define XPC_ERROR_TERMINATION_IMMINENT MINE_XPC_GLOBAL(_xpc_error_termination_imminent)

extern const char *const _xpc_error_key_description;
extern const char *const _xpc_event_key_name;
#define XPC_ERROR_KEY_DESCRIPTION _xpc_error_key_description
#define XPC_EVENT_KEY_NAME _xpc_event_key_name
#define XPC_ARRAY_APPEND ((size_t)-1)
#define XPC_CONNECTION_MACH_SERVICE_LISTENER (1u << 0)
#define XPC_CONNECTION_MACH_SERVICE_PRIVILEGED (1u << 1)

xpc_type_t xpc_get_type(xpc_object_t);
const char *xpc_type_get_name(xpc_type_t);
xpc_object_t xpc_retain(xpc_object_t);
void xpc_release(xpc_object_t);
xpc_object_t xpc_copy(xpc_object_t) MINE_XPC_RETAINED;
bool xpc_equal(xpc_object_t, xpc_object_t);
size_t xpc_hash(xpc_object_t);
xpc_object_t xpc_null_create(void) MINE_XPC_RETAINED;
xpc_object_t xpc_bool_create(bool) MINE_XPC_RETAINED;
bool xpc_bool_get_value(xpc_object_t);
xpc_object_t xpc_int64_create(int64_t) MINE_XPC_RETAINED;
int64_t xpc_int64_get_value(xpc_object_t);
xpc_object_t xpc_uint64_create(uint64_t) MINE_XPC_RETAINED;
uint64_t xpc_uint64_get_value(xpc_object_t);
xpc_object_t xpc_double_create(double) MINE_XPC_RETAINED;
double xpc_double_get_value(xpc_object_t);
xpc_object_t xpc_date_create(int64_t) MINE_XPC_RETAINED;
xpc_object_t xpc_date_create_from_current(void) MINE_XPC_RETAINED;
int64_t xpc_date_get_value(xpc_object_t);
xpc_object_t xpc_string_create(const char *) MINE_XPC_RETAINED;
const char *xpc_string_get_string_ptr(xpc_object_t);
size_t xpc_string_get_length(xpc_object_t);
xpc_object_t xpc_data_create(const void *, size_t) MINE_XPC_RETAINED;
const void *xpc_data_get_bytes_ptr(xpc_object_t);
size_t xpc_data_get_length(xpc_object_t);
size_t xpc_data_get_bytes(xpc_object_t, void *, size_t offset, size_t length);
xpc_object_t xpc_uuid_create(const uuid_t) MINE_XPC_RETAINED;
const unsigned char *xpc_uuid_get_bytes(xpc_object_t);
xpc_object_t xpc_fd_create(int) MINE_XPC_RETAINED;
int xpc_fd_dup(xpc_object_t);
xpc_object_t xpc_array_create(const xpc_object_t *, size_t) MINE_XPC_RETAINED;
xpc_object_t xpc_array_create_empty(void) MINE_XPC_RETAINED;
size_t xpc_array_get_count(xpc_object_t);
xpc_object_t xpc_array_get_value(xpc_object_t, size_t);
void xpc_array_set_value(xpc_object_t, size_t, xpc_object_t);
void xpc_array_append_value(xpc_object_t, xpc_object_t);
xpc_object_t xpc_dictionary_create(const char *const *, const xpc_object_t *, size_t) MINE_XPC_RETAINED;
xpc_object_t xpc_dictionary_create_empty(void) MINE_XPC_RETAINED;
xpc_object_t xpc_dictionary_create_reply(xpc_object_t) MINE_XPC_RETAINED;
xpc_connection_t xpc_dictionary_get_remote_connection(xpc_object_t);
size_t xpc_dictionary_get_count(xpc_object_t);
xpc_object_t xpc_dictionary_get_value(xpc_object_t, const char *);
void xpc_dictionary_set_value(xpc_object_t, const char *, xpc_object_t);
#ifdef __BLOCKS__
typedef bool (^xpc_array_applier_t)(size_t, xpc_object_t);
typedef bool (^xpc_dictionary_applier_t)(const char *, xpc_object_t);
bool xpc_array_apply(xpc_object_t, xpc_array_applier_t);
bool xpc_dictionary_apply(xpc_object_t, xpc_dictionary_applier_t);
#endif
bool xpc_array_get_bool(xpc_object_t, size_t);
void xpc_array_set_bool(xpc_object_t, size_t, bool);
double xpc_array_get_double(xpc_object_t, size_t);
void xpc_array_set_double(xpc_object_t, size_t, double);
int64_t xpc_array_get_int64(xpc_object_t, size_t);
void xpc_array_set_int64(xpc_object_t, size_t, int64_t);
uint64_t xpc_array_get_uint64(xpc_object_t, size_t);
void xpc_array_set_uint64(xpc_object_t, size_t, uint64_t);
int64_t xpc_array_get_date(xpc_object_t, size_t);
void xpc_array_set_date(xpc_object_t, size_t, int64_t);
const char * xpc_array_get_string(xpc_object_t, size_t);
void xpc_array_set_string(xpc_object_t, size_t, const char *);
const unsigned char * xpc_array_get_uuid(xpc_object_t, size_t);
void xpc_array_set_uuid(xpc_object_t, size_t, const unsigned char *);
const void *xpc_array_get_data(xpc_object_t, size_t, size_t *length);
void xpc_array_set_data(xpc_object_t, size_t, const void *, size_t);
int xpc_array_dup_fd(xpc_object_t, size_t);
void xpc_array_set_fd(xpc_object_t, size_t, int);
xpc_object_t xpc_array_get_array(xpc_object_t, size_t);
xpc_object_t xpc_array_get_dictionary(xpc_object_t, size_t);
bool xpc_dictionary_get_bool(xpc_object_t, const char *);
void xpc_dictionary_set_bool(xpc_object_t, const char *, bool);
double xpc_dictionary_get_double(xpc_object_t, const char *);
void xpc_dictionary_set_double(xpc_object_t, const char *, double);
int64_t xpc_dictionary_get_int64(xpc_object_t, const char *);
void xpc_dictionary_set_int64(xpc_object_t, const char *, int64_t);
uint64_t xpc_dictionary_get_uint64(xpc_object_t, const char *);
void xpc_dictionary_set_uint64(xpc_object_t, const char *, uint64_t);
int64_t xpc_dictionary_get_date(xpc_object_t, const char *);
void xpc_dictionary_set_date(xpc_object_t, const char *, int64_t);
const char * xpc_dictionary_get_string(xpc_object_t, const char *);
void xpc_dictionary_set_string(xpc_object_t, const char *, const char *);
const unsigned char * xpc_dictionary_get_uuid(xpc_object_t, const char *);
void xpc_dictionary_set_uuid(xpc_object_t, const char *, const unsigned char *);
const void *xpc_dictionary_get_data(xpc_object_t, const char *, size_t *length);
void xpc_dictionary_set_data(xpc_object_t, const char *, const void *, size_t);
int xpc_dictionary_dup_fd(xpc_object_t, const char *);
void xpc_dictionary_set_fd(xpc_object_t, const char *, int);
xpc_object_t xpc_dictionary_get_array(xpc_object_t, const char *);
xpc_object_t xpc_dictionary_get_dictionary(xpc_object_t, const char *);

xpc_connection_t xpc_connection_create(const char *, dispatch_queue_t) MINE_XPC_RETAINED;
xpc_connection_t xpc_connection_create_mach_service(const char *, dispatch_queue_t, uint64_t) MINE_XPC_RETAINED;
void xpc_connection_set_target_queue(xpc_connection_t, dispatch_queue_t);
void xpc_connection_activate(xpc_connection_t);
void xpc_connection_resume(xpc_connection_t);
void xpc_connection_suspend(xpc_connection_t);
void xpc_connection_cancel(xpc_connection_t);
const char *xpc_connection_get_name(xpc_connection_t);
pid_t xpc_connection_get_pid(xpc_connection_t);
uid_t xpc_connection_get_euid(xpc_connection_t);
gid_t xpc_connection_get_egid(xpc_connection_t);
void xpc_connection_set_context(xpc_connection_t, void *);
void *xpc_connection_get_context(xpc_connection_t);
void xpc_connection_set_finalizer_f(xpc_connection_t, dispatch_function_t);
void xpc_connection_send_message(xpc_connection_t, xpc_object_t);
xpc_object_t xpc_connection_send_message_with_reply_sync(xpc_connection_t, xpc_object_t) MINE_XPC_RETAINED;
#ifdef __BLOCKS__
typedef void (^xpc_handler_t)(xpc_object_t);
typedef void (^xpc_connection_handler_t)(xpc_connection_t);
__attribute__((noreturn)) void xpc_main(xpc_connection_handler_t);
void xpc_connection_set_event_handler(xpc_connection_t, xpc_handler_t);
void xpc_connection_send_message_with_reply(xpc_connection_t, xpc_object_t, dispatch_queue_t, xpc_handler_t);
void xpc_connection_send_barrier(xpc_connection_t, dispatch_block_t);
#endif
#ifdef __cplusplus
}
#endif
#endif
