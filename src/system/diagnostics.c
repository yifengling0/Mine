/* SPDX-License-Identifier: MIT */
#include <_simple.h>
#include <stdarg.h>
#include <stdio.h>
#include <stdlib.h>
#include <sys/guarded.h>
#include <sys/reason.h>
#if defined(__arm64__)
#define mine_host_simple_log mine_host_arm64_simple_log
#define mine_host_abort_reason mine_host_arm64_abort_reason
#define mine_host_guarded_close_np mine_host_arm64_guarded_close_np
#define mine_host_change_fdguard_np mine_host_arm64_change_fdguard_np
#endif
extern void mine_host_simple_log(int, const char *, const char *, const char *);
extern void mine_host_abort_reason(uint32_t, uint64_t, const char *, uint64_t)
    __attribute__((noreturn));
extern int mine_host_guarded_close_np(int, const guardid_t *);
extern int mine_host_change_fdguard_np(int, const guardid_t *, unsigned,
                                      const guardid_t *, unsigned, int *);

int guarded_close_np(int fd, const guardid_t *guard) {
    return mine_host_guarded_close_np(fd, guard);
}
int change_fdguard_np(int fd, const guardid_t *before, unsigned beforeFlags,
                      const guardid_t *after, unsigned afterFlags, int *flags) {
    return mine_host_change_fdguard_np(fd, before, beforeFlags, after, afterFlags, flags);
}
void _simple_asl_log(int level, const char *facility, const char *message) {
    mine_host_simple_log(level, facility, message, getprogname());
}
void abort_with_reason(uint32_t space, uint64_t code, const char *message, uint64_t flags) {
    mine_host_abort_reason(space, code, message, flags);
}

_Noreturn void abort_report_np(const char *format, ...) {
    if (format) {
        va_list arguments;
        va_start(arguments, format);
        vfprintf(stderr, format, arguments);
        va_end(arguments);
        fputc('\n', stderr);
        fflush(stderr);
    }
    abort();
}
