/* SPDX-License-Identifier: MIT */
#include <stdarg.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

void *__memcpy_chk(void *out, const void *src, size_t length, size_t available) {
    if (length > available) abort();
    return memcpy(out, src, length);
}
void *__memmove_chk(void *out, const void *src, size_t length, size_t available) {
    if (length > available) abort();
    return memmove(out, src, length);
}
void *__memset_chk(void *out, int value, size_t length, size_t available) {
    if (length > available) abort();
    return memset(out, value, length);
}
char *__strncpy_chk(char *out, const char *src, size_t length, size_t available) {
    if (length > available) abort();
    return strncpy(out, src, length);
}
char *__strcpy_chk(char *out, const char *src, size_t available) {
    __memcpy_chk(out, src, strlen(src) + 1, available);
    return out;
}
char *__strcat_chk(char *out, const char *src, size_t available) {
    size_t used = strnlen(out, available);
    if (used == available) abort();
    __strcpy_chk(out + used, src, available - used);
    return out;
}
char *__strncat_chk(char *out, const char *src, size_t count, size_t available) {
    size_t used = strnlen(out, available);
    if (used == available) abort();
    size_t remaining = available - used;
    size_t copied = strnlen(src, count < remaining ? count : remaining);
    if (copied == remaining) abort();
    memcpy(out + used, src, copied);
    out[used + copied] = '\0';
    return out;
}
size_t __strlcpy_chk(char *out, const char *src, size_t length, size_t available) {
    if (length > available) abort();
    return strlcpy(out, src, length);
}
size_t __strlcat_chk(char *out, const char *src, size_t length, size_t available) {
    if (length > available) abort();
    return strlcat(out, src, length);
}

int __vsprintf_chk(char *out, int flags, size_t available, const char *format, va_list args) {
    (void)flags;
    int written = available == (size_t)-1 ? vsprintf(out, format, args)
                                          : vsnprintf(out, available, format, args);
    if (written >= 0 && (size_t)written >= available) abort();
    return written;
}
int __vsnprintf_chk(char *out, size_t maxlen, int flags, size_t available, const char *format, va_list args) {
    (void)flags;
    if (maxlen > available) abort();
    return vsnprintf(out, maxlen, format, args);
}
int __sprintf_chk(char *out, int flags, size_t available, const char *format, ...) {
    va_list args;
    va_start(args, format);
    int written = __vsprintf_chk(out, flags, available, format, args);
    va_end(args);
    return written;
}
int __snprintf_chk(char *out, size_t maxlen, int flags, size_t available, const char *format, ...) {
    va_list args;
    va_start(args, format);
    int written = __vsnprintf_chk(out, maxlen, flags, available, format, args);
    va_end(args);
    return written;
}
int memset_s(void *s, size_t smax, int c, size_t n) {
    if (!s) return 22;
    size_t count = n < smax ? n : smax;
    volatile unsigned char *p = (volatile unsigned char *)s;
    for (size_t i = 0; i < count; ++i)
        p[i] = (unsigned char)c;
    return n > smax ? 34 : 0;
}
