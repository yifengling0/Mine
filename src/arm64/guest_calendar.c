/* SPDX-License-Identifier: MIT */
#include <locale.h>
#include <stdint.h>
#include <time.h>
#include <xlocale.h>

extern time_t mine_host_arm64_time(time_t *);
extern int mine_host_arm64_calendar(time_t, struct tm *, int);
extern void mine_host_arm64_timezone(long *, int *, char **);
extern time_t mine_host_arm64_make_time(struct tm *, int);
extern size_t mine_host_arm64_strftime(char *, size_t, const char *, const struct tm *, locale_t);
extern char *mine_host_arm64_strptime(const char *, const char *, struct tm *, locale_t);
extern size_t mine_host_arm64_wcsftime(wchar_t *, size_t, const wchar_t *, const struct tm *, locale_t);
extern locale_t mine_host_arm64_current_locale(void);

long timezone;
int daylight;
char *tzname[2];
static _Thread_local struct tm calendar;

time_t time(time_t *out) { return mine_host_arm64_time(out); }
clock_t clock(void) {
    struct timespec now;
    if (clock_gettime(CLOCK_PROCESS_CPUTIME_ID, &now)) return (clock_t)-1;
    return (clock_t)now.tv_sec * CLOCKS_PER_SEC + now.tv_nsec / (1000000000 / CLOCKS_PER_SEC);
}
double difftime(time_t end, time_t start) {
    return end >= start ? (double)((uint64_t)end - (uint64_t)start)
                        : -(double)((uint64_t)start - (uint64_t)end);
}
void tzset(void) { mine_host_arm64_timezone(&timezone, &daylight, tzname); }
struct tm *localtime_r(const time_t *value, struct tm *out) {
    return mine_host_arm64_calendar(*value, out, 1) ? NULL : out;
}
struct tm *gmtime_r(const time_t *value, struct tm *out) {
    return mine_host_arm64_calendar(*value, out, 0) ? NULL : out;
}
struct tm *localtime(const time_t *value) { return localtime_r(value, &calendar); }
struct tm *gmtime(const time_t *value) { return gmtime_r(value, &calendar); }
time_t mktime(struct tm *value) {
    tzset();
    return mine_host_arm64_make_time(value, 1);
}
time_t timegm(struct tm *value) { return mine_host_arm64_make_time(value, 0); }
size_t strftime_l(char *out, size_t size, const char *format, const struct tm *value, locale_t locale) {
    return mine_host_arm64_strftime(out, size, format, value, locale);
}
size_t strftime(char *out, size_t size, const char *format, const struct tm *value) {
    return strftime_l(out, size, format, value, mine_host_arm64_current_locale());
}
char *strptime_l(const char *input, const char *format, struct tm *value, locale_t locale) {
    return mine_host_arm64_strptime(input, format, value, locale);
}
char *strptime(const char *input, const char *format, struct tm *value) {
    return strptime_l(input, format, value, mine_host_arm64_current_locale());
}
size_t wcsftime_l(wchar_t *out, size_t size, const wchar_t *format, const struct tm *value, locale_t locale) {
    return mine_host_arm64_wcsftime(out, size, format, value, locale);
}
size_t wcsftime(wchar_t *out, size_t size, const wchar_t *format, const struct tm *value) {
    return wcsftime_l(out, size, format, value, mine_host_arm64_current_locale());
}

#include "../system/calendar_text.inc"
