/* SPDX-License-Identifier: MIT */
#include <glob.h>
#include <locale.h>
#include <stdlib.h>
#include <wchar.h>
#include <xlocale.h>

static void *resizeArray(void *memory, size_t count, size_t size) {
    size_t total;
    if (__builtin_mul_overflow(count, size, &total)) return NULL;
    return realloc(memory, total);
}

static int mineGlobRange(wchar_t start, wchar_t value, wchar_t end, locale_t locale) {
    wchar_t left[] = {start, 0}, middle[] = {value, 0}, right[] = {end, 0};
    return wcscoll_l(left, middle, locale) <= 0 && wcscoll_l(middle, right, locale) <= 0;
}

#define __FBSDID(value)
#define __private_extern__ static
#define __current_locale() uselocale(NULL)
#define reallocarray resizeArray
#include "../../third_party/apple-glob/glob.c"

#if defined(__x86_64__)
int mineGlobUnversioned(const char *, int, int (*)(const char *, int), glob_t *) __asm("_glob");
int mineGlobUnversioned(const char *pattern, int flags, int (*onError)(const char *, int), glob_t *out) {
    return glob(pattern, flags, onError, out);
}
#if defined(__BLOCKS__)
int mineGlobBlockUnversioned(const char *, int, int (^)(const char *, int), glob_t *) __asm("_glob_b");
int mineGlobBlockUnversioned(const char *pattern, int flags, int (^onError)(const char *, int), glob_t *out) {
    return glob_b(pattern, flags, onError, out);
}
#endif
#endif
