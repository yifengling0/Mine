/* SPDX-License-Identifier: MIT */
#include <ctype.h>
#include <inttypes.h>
#include <math.h>
#include <locale.h>
#include <stdlib.h>
#include <string.h>
#include <wchar.h>
#include <wctype.h>
#include <xlocale.h>
#include "wide_ctype.inc"
extern locale_t mine_host_current_locale(void);
extern unsigned mine_host_classify(int, int, locale_t);
extern int mine_host_case(int, int, int, locale_t);
extern int mine_host_strncasecmp(const char *, const char *, size_t, locale_t);
extern int mine_host_text_language(const char *, size_t, char *, size_t);

int mine_text_language(const char *text, size_t length, char *tag, size_t capacity) {
    return mine_host_text_language(text, length, tag, capacity);
}

int strncasecmp_l(const char *a, const char *b, size_t count, locale_t locale) {
    return mine_host_strncasecmp(a, b, count, locale);
}
int strncasecmp(const char *a, const char *b, size_t count) {
    return strncasecmp_l(a, b, count, mine_host_current_locale());
}

#define CLASSIFY(name, mask)                                                                       \
    int is##name##_l(int c, locale_t l) {                                                          \
        return mine_host_classify(c, 0, l) & (mask);                                               \
    }                                                                                              \
    int is##name(int c) {                                                                          \
        return is##name##_l(c, mine_host_current_locale());                                        \
    }
CLASSIFY(alnum, _CTYPE_A | _CTYPE_D)
CLASSIFY(alpha, _CTYPE_A)
CLASSIFY(blank, _CTYPE_B)
CLASSIFY(cntrl, _CTYPE_C)
CLASSIFY(digit, _CTYPE_D)
CLASSIFY(graph, _CTYPE_G)
CLASSIFY(lower, _CTYPE_L)
CLASSIFY(print, _CTYPE_R)
CLASSIFY(punct, _CTYPE_P)
CLASSIFY(space, _CTYPE_S)
CLASSIFY(upper, _CTYPE_U)
CLASSIFY(xdigit, _CTYPE_X)
#undef CLASSIFY
int tolower_l(int c, locale_t l) {
    return mine_host_case(c, 0, 0, l);
}
int toupper_l(int c, locale_t l) {
    return mine_host_case(c, 0, 1, l);
}
int tolower(int c) {
    return tolower_l(c, mine_host_current_locale());
}
int toupper(int c) {
    return toupper_l(c, mine_host_current_locale());
}
int __fpclassifyf(float x) { return fpclassify(x); }
int __fpclassifyd(double x) { return fpclassify(x); }
int __fpclassifyl(long double x) { return fpclassify(x); }
int __isfinitef(float x) { return isfinite(x); }
int __isfinited(double x) { return isfinite(x); }
int __isfinitel(long double x) { return isfinite(x); }
intmax_t strtoimax(const char *s, char **end, int base) { return strtoll(s, end, base); }
uintmax_t strtoumax(const char *s, char **end, int base) { return strtoull(s, end, base); }
int isascii(int c) {
    return (unsigned)c < 128;
}
int toascii(int c) {
    return c & 127;
}

#define REAL(name, host, type, text_type)                                                          \
    extern type host(const text_type *, text_type **, locale_t);                                   \
    type name##_l(const text_type *text, text_type **end, locale_t l) {                            \
        return host(text, end, l);                                                                 \
    }                                                                                              \
    type name(const text_type *text, text_type **end) {                                            \
        return name##_l(text, end, mine_host_current_locale());                                    \
    }
#define INTEGER(name, host, type, text_type)                                                       \
    extern type host(const text_type *, text_type **, int, locale_t);                              \
    type name##_l(const text_type *text, text_type **end, int base, locale_t l) {                  \
        return host(text, end, base, l);                                                           \
    }                                                                                              \
    type name(const text_type *text, text_type **end, int base) {                                  \
        return name##_l(text, end, base, mine_host_current_locale());                              \
    }
REAL(strtof, mine_host_strtof, float, char)
REAL(strtod, mine_host_strtod, double, char)
REAL(strtold, mine_host_strtold, long double, char)
REAL(wcstof, mine_host_wcstof, float, wchar_t)
REAL(wcstod, mine_host_wcstod, double, wchar_t)
REAL(wcstold, mine_host_wcstold, long double, wchar_t)
INTEGER(strtol, mine_host_strtol, long, char)
INTEGER(strtoul, mine_host_strtoul, unsigned long, char)
INTEGER(strtoll, mine_host_strtoll, long long, char)
INTEGER(strtoull, mine_host_strtoull, unsigned long long, char)
INTEGER(wcstol, mine_host_wcstol, long, wchar_t)
INTEGER(wcstoul, mine_host_wcstoul, unsigned long, wchar_t)
INTEGER(wcstoll, mine_host_wcstoll, long long, wchar_t)
INTEGER(wcstoull, mine_host_wcstoull, unsigned long long, wchar_t)
#undef REAL
#undef INTEGER
int atoi(const char *s) {
    return (int)strtol(s, NULL, 10);
}
long atol(const char *s) {
    return strtol(s, NULL, 10);
}
long long atoll(const char *s) {
    return strtoll(s, NULL, 10);
}
extern int mine_host_wcscoll(const wchar_t *, const wchar_t *, locale_t);
extern size_t mine_host_strxfrm(char *, const char *, size_t, locale_t);
extern size_t mine_host_wcsxfrm(wchar_t *, const wchar_t *, size_t, locale_t);
int wcscoll_l(const wchar_t *a, const wchar_t *b, locale_t l) {
    return mine_host_wcscoll(a, b, l);
}
int wcscoll(const wchar_t *a, const wchar_t *b) {
    return wcscoll_l(a, b, mine_host_current_locale());
}
size_t strxfrm_l(char *a, const char *b, size_t n, locale_t l) {
    return mine_host_strxfrm(a, b, n, l);
}
size_t strxfrm(char *a, const char *b, size_t n) {
    return strxfrm_l(a, b, n, mine_host_current_locale());
}
size_t wcsxfrm_l(wchar_t *a, const wchar_t *b, size_t n, locale_t l) {
    return mine_host_wcsxfrm(a, b, n, l);
}
size_t wcsxfrm(wchar_t *a, const wchar_t *b, size_t n) {
    return wcsxfrm_l(a, b, n, mine_host_current_locale());
}

