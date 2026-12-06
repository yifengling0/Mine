// SPDX-License-Identifier: MIT
#include "darwin_errno.hpp"
#include "calendar.hpp"
#include "locale.hpp"
#include <cerrno>
#include <cstddef>
#include <cstdlib>
#include <ctime>
#include <cwchar>
extern "C" char *strptime(const char *, const char *, struct tm *);
#include <sys/random.h>
#include <sys/time.h>

namespace mine {
extern thread_local int guest_errno;
namespace {
struct GuestTm {
    int second, minute, hour, day, month, year, weekday, yearday, daylight;
    long offset;
    const char *zone;
};
static_assert(sizeof(GuestTm) == 56 && offsetof(GuestTm, offset) == 40);
tm to_native(const GuestTm &value) {
    tm result{};
    result.tm_sec = value.second;
    result.tm_min = value.minute;
    result.tm_hour = value.hour;
    result.tm_mday = value.day;
    result.tm_mon = value.month;
    result.tm_year = value.year;
    result.tm_wday = value.weekday;
    result.tm_yday = value.yearday;
    result.tm_isdst = value.daylight;
    result.tm_gmtoff = value.offset;
    result.tm_zone = value.zone;
    return result;
}
void from_native(GuestTm &out, const tm &value) {
    out = {value.tm_sec,   value.tm_min,    value.tm_hour, value.tm_mday,
           value.tm_mon,   value.tm_year,   value.tm_wday, value.tm_yday,
           value.tm_isdst, value.tm_gmtoff, value.tm_zone};
}
long host_time(long *out) {
    auto value = ::time(nullptr);
    if (value == -1)
        guest_errno = darwin_errno(errno);
    else if (out)
        *out = value;
    return value;
}
unsigned long host_clock_ticks() {
    auto value = ::clock();
    if (value == -1)
        guest_errno = darwin_errno(errno);
    static_assert(CLOCKS_PER_SEC == 1000000);
    return static_cast<unsigned long>(value);
}
long host_mktime(GuestTm *value) {
    auto native = to_native(*value);
    int previous = errno;
    errno = 0;
    auto result = ::mktime(&native);
    if (errno)
        guest_errno = darwin_errno(errno);
    else
        from_native(*value, native);
    errno = previous;
    return result;
}
long host_timegm(GuestTm *value) {
    auto native = to_native(*value);
    int previous = errno;
    errno = 0;
    auto result = ::timegm(&native);
    if (errno)
        guest_errno = darwin_errno(errno);
    else
        from_native(*value, native);
    errno = previous;
    return result;
}
GuestTm *host_calendar(const long *time, GuestTm *out, int local) {
    tm native;
    if (!(local ? ::localtime_r(time, &native) : ::gmtime_r(time, &native))) {
        guest_errno = darwin_errno(errno);
        return nullptr;
    }
    thread_local GuestTm storage;
    if (!out)
        out = &storage;
    from_native(*out, native);
    return out;
}
char *host_strptime(const char *input, const char *format, GuestTm *value, void *token) {
    if (!input || !format || !value) {
        guest_errno = darwin_errno(EINVAL);
        return nullptr;
    }
    LocaleScope locale(token);
    if (!locale)
        return nullptr;
    tm native = to_native(*value);
    char *end = ::strptime(input, format, &native);
    if (end)
        from_native(*value, native);
    return end;
}
size_t host_strftime(char *out, size_t count, const char *format, const GuestTm *time,
                     void *token) {
    LocaleScope locale(token);
    if (!locale)
        return 0;
    auto native = to_native(*time);
    return ::strftime(out, count, format, &native);
}
size_t host_wcsftime(wchar_t *out, size_t count, const wchar_t *format, const GuestTm *time,
                     void *token) {
    LocaleScope locale(token);
    if (!locale)
        return 0;
    auto native = to_native(*time);
    return ::wcsftime(out, count, format, &native);
}
struct GuestTimeval {
    long seconds;
    int microseconds, padding;
};
int host_gettimeofday(GuestTimeval *out, void *zone) {
    timeval native;
    struct timezone native_zone;
    if (::gettimeofday(&native, zone ? &native_zone : nullptr)) {
        guest_errno = darwin_errno(errno);
        return -1;
    }
    if (out)
        *out = {native.tv_sec, static_cast<int>(native.tv_usec), 0};
    if (zone)
        *static_cast<struct timezone *>(zone) = native_zone;
    return 0;
}
void host_random_buf(void *out, size_t count) {
    auto *position = static_cast<unsigned char *>(out);
    while (count) {
        auto used = ::getrandom(position, count, 0);
        if (used < 0 && errno == EINTR)
            continue;
        // arc4random has no error return; never substitute predictable bytes.
        if (used <= 0)
            std::abort();
        position += used;
        count -= used;
    }
}
} // namespace
int arm64_calendar(long value, void *out, int local) {
    if (!out) { guest_errno = darwin_errno(EFAULT); return -1; }
    return host_calendar(&value, static_cast<GuestTm *>(out), local) ? 0 : -1;
}
long arm64_make_time(void *value, int local) {
    if (!value) { guest_errno = darwin_errno(EFAULT); return -1; }
    auto *calendar = static_cast<GuestTm *>(value);
    return local ? host_mktime(calendar) : host_timegm(calendar);
}

uintptr_t calendar_symbol(const std::string &name) {
#define CALENDAR(symbol)                                                                           \
    if (name == "_mine_host_" #symbol)                                                             \
    return reinterpret_cast<uintptr_t>(&host_##symbol)
    CALENDAR(time);
    CALENDAR(clock_ticks);
    CALENDAR(mktime);
    CALENDAR(timegm);
    CALENDAR(calendar);
    CALENDAR(strptime);
    CALENDAR(strftime);
    CALENDAR(wcsftime);
    CALENDAR(gettimeofday);
    CALENDAR(random_buf);
#undef CALENDAR
    return 0;
}
} // namespace mine
