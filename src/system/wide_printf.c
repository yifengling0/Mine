/* SPDX-License-Identifier: MIT */
#include <errno.h>
#include <limits.h>
#include <stdint.h>
#include <stdlib.h>
#include <wchar.h>

int vfwprintf(FILE *stream, const wchar_t *format, va_list args) {
    wchar_t local[256], *buffer = local;
    size_t capacity = sizeof(local) / sizeof(local[0]);
    const int saved_errno = errno;
    int count;
    for (;;) {
        va_list copy;
        va_copy(copy, args);
        errno = 0;
        count = vswprintf(buffer, capacity, format, copy);
        va_end(copy);
        if (count >= 0 || (errno && errno != E2BIG)) break;
        if (capacity > (size_t)INT_MAX / 2 || capacity > SIZE_MAX / (2 * sizeof(wchar_t))) {
            errno = EOVERFLOW;
            break;
        }
        capacity *= 2;
        wchar_t *larger = realloc(buffer == local ? NULL : buffer, capacity * sizeof(*buffer));
        if (!larger) break;
        buffer = larger;
    }
    if (count >= 0) {
        errno = saved_errno;
        flockfile(stream);
        if (fwide(stream, 1) <= 0) {
            count = -1;
        } else {
            for (int i = 0; i < count; ++i) {
                if (fputwc(buffer[i], stream) == WEOF) {
                    count = -1;
                    break;
                }
            }
        }
        funlockfile(stream);
    }
    if (buffer != local) free(buffer);
    return count;
}

int fwprintf(FILE *stream, const wchar_t *format, ...) {
    va_list args;
    va_start(args, format);
    const int count = vfwprintf(stream, format, args);
    va_end(args);
    return count;
}

int vwprintf(const wchar_t *format, va_list args) {
    return vfwprintf(stdout, format, args);
}

int wprintf(const wchar_t *format, ...) {
    va_list args;
    va_start(args, format);
    const int count = vwprintf(format, args);
    va_end(args);
    return count;
}
