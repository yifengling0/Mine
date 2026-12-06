/* SPDX-License-Identifier: MIT */
#pragma once
#include <stdarg.h>
#include <stdint.h>
#include <syslog.h>

typedef struct mine_asl_object *asl_object_t;
typedef asl_object_t aslmsg, aslclient, aslresponse;
#define ASL_TYPE_UNDEF UINT32_MAX
#define ASL_TYPE_MSG 0
#define ASL_TYPE_QUERY 1
#define ASL_TYPE_LIST 2
#define ASL_TYPE_CLIENT 5
#define ASL_LEVEL_EMERG LOG_EMERG
#define ASL_LEVEL_ALERT LOG_ALERT
#define ASL_LEVEL_CRIT LOG_CRIT
#define ASL_LEVEL_ERR LOG_ERR
#define ASL_LEVEL_WARNING LOG_WARNING
#define ASL_LEVEL_NOTICE LOG_NOTICE
#define ASL_LEVEL_INFO LOG_INFO
#define ASL_LEVEL_DEBUG LOG_DEBUG
#define ASL_KEY_TIME "Time"
#define ASL_KEY_TIME_NSEC "TimeNanoSec"
#define ASL_KEY_SENDER "Sender"
#define ASL_KEY_FACILITY "Facility"
#define ASL_KEY_LEVEL "Level"
#define ASL_KEY_MSG "Message"
#define ASL_KEY_PID "PID"
#define ASL_KEY_READ_UID "ReadUID"
#define ASL_KEY_READ_GID "ReadGID"
#define ASL_OPT_STDERR 1
#define ASL_OPT_NO_DELAY 2
#define ASL_OPT_NO_REMOTE 4
#define ASL_FILTER_MASK(level) LOG_MASK(level)
#define ASL_FILTER_MASK_UPTO(level) LOG_UPTO(level)
#define ASL_QUERY_OP_EQUAL 0x0001
#define ASL_QUERY_OP_GREATER 0x0002
#define ASL_QUERY_OP_GREATER_EQUAL 0x0003
#define ASL_QUERY_OP_LESS 0x0004
#define ASL_QUERY_OP_LESS_EQUAL 0x0005
#define ASL_QUERY_OP_NOT_EQUAL 0x0006
#define ASL_QUERY_OP_TRUE 0x0007
#define ASL_QUERY_OP_CASEFOLD 0x0010
#define ASL_QUERY_OP_PREFIX 0x0020
#define ASL_QUERY_OP_SUFFIX 0x0040
#define ASL_QUERY_OP_SUBSTRING 0x0060
#define ASL_QUERY_OP_NUMERIC 0x0080
#define ASL_QUERY_OP_REGEX 0x0100

#ifdef __cplusplus
extern "C" {
#endif
asl_object_t asl_new(uint32_t);
asl_object_t asl_retain(asl_object_t);
void asl_release(asl_object_t);
void asl_free(asl_object_t);
uint32_t asl_get_type(asl_object_t);
int asl_set(asl_object_t, const char *, const char *);
int asl_set_query(asl_object_t, const char *, const char *, uint32_t);
asl_object_t asl_search(asl_object_t, asl_object_t);
asl_object_t asl_next(asl_object_t);
asl_object_t aslresponse_next(asl_object_t);
void aslresponse_free(asl_object_t);
int asl_unset(asl_object_t, const char *);
const char *asl_get(asl_object_t, const char *);
const char *asl_key(asl_object_t, uint32_t);
aslclient asl_open(const char *, const char *, uint32_t);
void asl_close(aslclient);
int asl_set_filter(aslclient, int);
int asl_send(asl_object_t, asl_object_t);
int asl_log(asl_object_t, asl_object_t, int, const char *, ...) __attribute__((format(printf, 4, 5)));
int asl_vlog(asl_object_t, asl_object_t, int, const char *, va_list);
#ifdef __cplusplus
}
#endif
