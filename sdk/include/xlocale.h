/* SPDX-License-Identifier: MIT */
#ifndef MINE_XLOCALE_H
#define MINE_XLOCALE_H
#include <locale.h>
#include <stdarg.h>
#include <stdio.h>
#include <time.h>
#include <wctype.h>
#ifdef __cplusplus
extern "C" {
#endif
int ___mb_cur_max_l(locale_t);
int __maskrune_l(int, unsigned long, locale_t);
#define MB_CUR_MAX_L(locale) ___mb_cur_max_l(locale)
#define MINE_CTYPE_LOCALE(name) int name##_l(int, locale_t);
MINE_CTYPE_LOCALE(isalnum)
MINE_CTYPE_LOCALE(isalpha)
MINE_CTYPE_LOCALE(isblank)
MINE_CTYPE_LOCALE(iscntrl)
MINE_CTYPE_LOCALE(isdigit)
MINE_CTYPE_LOCALE(isgraph)
MINE_CTYPE_LOCALE(islower)
MINE_CTYPE_LOCALE(isprint)
MINE_CTYPE_LOCALE(ispunct)
MINE_CTYPE_LOCALE(isspace)
MINE_CTYPE_LOCALE(isupper)
MINE_CTYPE_LOCALE(isxdigit)
MINE_CTYPE_LOCALE(tolower)
MINE_CTYPE_LOCALE(toupper)
#undef MINE_CTYPE_LOCALE
#define MINE_WCTYPE_LOCALE(name) int name##_l(wint_t, locale_t);
MINE_WCTYPE_LOCALE(iswalnum)
MINE_WCTYPE_LOCALE(iswalpha)
MINE_WCTYPE_LOCALE(iswblank)
MINE_WCTYPE_LOCALE(iswcntrl)
MINE_WCTYPE_LOCALE(iswdigit)
MINE_WCTYPE_LOCALE(iswgraph)
MINE_WCTYPE_LOCALE(iswlower)
MINE_WCTYPE_LOCALE(iswprint)
MINE_WCTYPE_LOCALE(iswpunct)
MINE_WCTYPE_LOCALE(iswspace)
MINE_WCTYPE_LOCALE(iswupper)
MINE_WCTYPE_LOCALE(iswxdigit)
#undef MINE_WCTYPE_LOCALE
wint_t towlower_l(wint_t, locale_t);
wint_t towupper_l(wint_t, locale_t);
int iswctype_l(wint_t, wctype_t, locale_t);
wctype_t wctype_l(const char *, locale_t);
wint_t towctrans_l(wint_t, wctrans_t, locale_t);
wctrans_t wctrans_l(const char *, locale_t);
int strcoll_l(const char *, const char *, locale_t);
int strncasecmp_l(const char *, const char *, size_t, locale_t);
int fprintf_l(FILE *, locale_t, const char *, ...) __attribute__((format(printf, 3, 4)));
int vfprintf_l(FILE *, locale_t, const char *, va_list) __attribute__((format(printf, 3, 0)));
size_t strxfrm_l(char *, const char *, size_t, locale_t);
int wcscoll_l(const wchar_t *, const wchar_t *, locale_t);
size_t wcsxfrm_l(wchar_t *, const wchar_t *, size_t, locale_t);
float strtof_l(const char *, char **, locale_t);
double strtod_l(const char *, char **, locale_t);
long double strtold_l(const char *, char **, locale_t);
long strtol_l(const char *, char **, int, locale_t);
unsigned long strtoul_l(const char *, char **, int, locale_t);
long long strtoll_l(const char *, char **, int, locale_t);
unsigned long long strtoull_l(const char *, char **, int, locale_t);
float wcstof_l(const wchar_t *, wchar_t **, locale_t);
double wcstod_l(const wchar_t *, wchar_t **, locale_t);
long double wcstold_l(const wchar_t *, wchar_t **, locale_t);
long wcstol_l(const wchar_t *, wchar_t **, int, locale_t);
unsigned long wcstoul_l(const wchar_t *, wchar_t **, int, locale_t);
long long wcstoll_l(const wchar_t *, wchar_t **, int, locale_t);
unsigned long long wcstoull_l(const wchar_t *, wchar_t **, int, locale_t);
wint_t btowc_l(int, locale_t);
int wctob_l(wint_t, locale_t);
size_t mbrtowc_l(wchar_t *, const char *, size_t, mbstate_t *, locale_t);
size_t mbrlen_l(const char *, size_t, mbstate_t *, locale_t);
size_t wcrtomb_l(char *, wchar_t, mbstate_t *, locale_t);
int mbtowc_l(wchar_t *, const char *, size_t, locale_t);
int mbsinit_l(const mbstate_t *, locale_t);
int mblen_l(const char *, size_t, locale_t);
int wctomb_l(char *, wchar_t, locale_t);
size_t mbstowcs_l(wchar_t *, const char *, size_t, locale_t);
size_t wcstombs_l(char *, const wchar_t *, size_t, locale_t);
size_t mbsnrtowcs_l(wchar_t *, const char **, size_t, size_t, mbstate_t *, locale_t);
size_t wcsnrtombs_l(char *, const wchar_t **, size_t, size_t, mbstate_t *, locale_t);
size_t mbsrtowcs_l(wchar_t *, const char **, size_t, mbstate_t *, locale_t);
size_t wcsrtombs_l(char *, const wchar_t **, size_t, mbstate_t *, locale_t);
size_t strftime_l(char *, size_t, const char *, const struct tm *, locale_t);
char *strptime_l(const char *, const char *, struct tm *, locale_t);
size_t wcsftime_l(wchar_t *, size_t, const wchar_t *, const struct tm *, locale_t);
int snprintf_l(char *, size_t, locale_t, const char *, ...) __attribute__((format(printf, 4, 5)));
int vsnprintf_l(char *, size_t, locale_t, const char *, va_list)
    __attribute__((format(printf, 4, 0)));
int asprintf_l(char **, locale_t, const char *, ...) __attribute__((format(printf, 3, 4)));
int vasprintf_l(char **, locale_t, const char *, va_list) __attribute__((format(printf, 3, 0)));
int fscanf_l(FILE *,locale_t,const char *,...) __attribute__((format(scanf,3,4)));
int vfscanf_l(FILE *,locale_t,const char *,va_list) __attribute__((format(scanf,3,0)));
int sscanf_l(const char *, locale_t, const char *, ...) __attribute__((format(scanf, 3, 4)));
int vsscanf_l(const char *, locale_t, const char *, va_list) __attribute__((format(scanf, 3, 0)));
int swprintf_l(wchar_t *, size_t, locale_t, const wchar_t *, ...);
int vswprintf_l(wchar_t *, size_t, locale_t, const wchar_t *, va_list);
#ifdef __cplusplus
}
#endif
#endif
