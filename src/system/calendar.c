/* SPDX-License-Identifier: MIT */
#include <errno.h>
#include <stdio.h>
#include <stdlib.h>
#include <sys/stat.h>
#include <sys/time.h>
#include <time.h>
#include <xlocale.h>
_Static_assert(sizeof(struct tm) == 56 && offsetof(struct tm, tm_gmtoff) == 40,
               "Darwin calendar ABI");
_Static_assert(sizeof(struct timeval) == 16 && sizeof(((struct timeval *)0)->tv_usec) == 4,
               "Darwin timeval");
extern locale_t mine_host_current_locale(void);
extern time_t mine_host_time(time_t *);
extern clock_t mine_host_clock_ticks(void);
extern time_t mine_host_mktime(struct tm *);
extern time_t mine_host_timegm(struct tm *);
extern struct tm *mine_host_calendar(const time_t *, struct tm *, int);
extern char *mine_host_strptime(const char *, const char *, struct tm *, locale_t);
extern size_t mine_host_strftime(char *, size_t, const char *, const struct tm *, locale_t);
extern size_t mine_host_wcsftime(wchar_t *, size_t, const wchar_t *, const struct tm *, locale_t);
extern int mine_host_gettimeofday(struct timeval *, void *);
extern void mine_host_timezone(long *, int *, char **);
char *tzname[2];
long timezone;
int daylight;
void tzset(void) {
    mine_host_timezone(&timezone, &daylight, tzname);
}
__attribute__((visibility("hidden"))) void mine_initialize_timezone(void) {
    tzset();
}
time_t time(time_t *value) {
    return mine_host_time(value);
}
clock_t clock(void) {
    return mine_host_clock_ticks();
}
double difftime(time_t end, time_t beginning) {
    return (double)((long double)end - (long double)beginning);
}
time_t mktime(struct tm *value) {
    tzset();
    return mine_host_mktime(value);
}
time_t timegm(struct tm *value) {
    return mine_host_timegm(value);
}
struct tm *gmtime(const time_t *value) {
    return mine_host_calendar(value, NULL, 0);
}
struct tm *localtime(const time_t *value) {
    tzset();
    return mine_host_calendar(value, NULL, 1);
}
struct tm *gmtime_r(const time_t *value, struct tm *out) {
    return mine_host_calendar(value, out, 0);
}
struct tm *localtime_r(const time_t *value, struct tm *out) {
    tzset();
    return mine_host_calendar(value, out, 1);
}
#include "calendar_text.inc"
char *strptime_l(const char *input, const char *format, struct tm *value, locale_t locale) {
    return mine_host_strptime(input, format, value, locale);
}
char *strptime(const char *input, const char *format, struct tm *value) {
    return strptime_l(input, format, value, mine_host_current_locale());
}
size_t strftime_l(char *out, size_t count, const char *format, const struct tm *value,
                  locale_t locale) {
    return mine_host_strftime(out, count, format, value, locale);
}
size_t strftime(char *out, size_t count, const char *format, const struct tm *value) {
    return strftime_l(out, count, format, value, mine_host_current_locale());
}
size_t wcsftime_l(wchar_t *out, size_t count, const wchar_t *format, const struct tm *value,
                  locale_t locale) {
    return mine_host_wcsftime(out, count, format, value, locale);
}
size_t wcsftime(wchar_t *out, size_t count, const wchar_t *format, const struct tm *value) {
    return wcsftime_l(out, count, format, value, mine_host_current_locale());
}
int gettimeofday(struct timeval *out, void *zone) {
    return mine_host_gettimeofday(out, zone);
}
