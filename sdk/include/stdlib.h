/* SPDX-License-Identifier: MIT */
#ifndef MINE_STDLIB_H
#define MINE_STDLIB_H
#include <mine/system.h>
#define EXIT_SUCCESS 0
#define EXIT_FAILURE 1
#define RAND_MAX 2147483647
#ifdef __cplusplus
extern "C" {
#endif
typedef struct {
    int quot, rem;
} div_t;
typedef struct {
    long quot, rem;
} ldiv_t;
typedef struct {
    long long quot, rem;
} lldiv_t;
int abs(int);
__attribute__((noreturn)) void _Exit(int);
void *reallocf(void *, size_t);
const char *getprogname(void);
int setenv(const char *, const char *, int);
int unsetenv(const char *);
int putenv(char *);
int system(const char *);
long labs(long);
long long llabs(long long);
void *bsearch(const void *, const void *, size_t, size_t,
               int (*)(const void *, const void *));
void qsort_r(void *, size_t, size_t, void *, int (*)(void *, const void *, const void *));
int mergesort_b(void *, size_t, size_t, void *);
void psort(void *, size_t, size_t, int (*)(const void *, const void *));
#ifdef __BLOCKS__
int atexit_b(void (^)(void));
void qsort_b(void *, size_t, size_t, int (^)(const void *, const void *));
#endif
div_t div(int, int);
ldiv_t ldiv(long, long);
lldiv_t lldiv(long long, long long);
int posix_memalign(void **, size_t, size_t);
void *valloc(size_t);
void *aligned_alloc(size_t, size_t);
extern int __mb_cur_max;
int ___mb_cur_max(void);
#define MB_CUR_MAX ___mb_cur_max()
int atoi(const char *);
long atol(const char *);
long long atoll(const char *);
double atof(const char *);
float strtof(const char *, char **);
double strtod(const char *, char **);
long double strtold(const char *, char **);
long strtol(const char *, char **, int);
unsigned long strtoul(const char *, char **, int);
long long strtoll(const char *, char **, int);
unsigned long long strtoull(const char *, char **, int);
unsigned int arc4random(void);
void arc4random_stir(void);
void arc4random_buf(void *, size_t);
unsigned int arc4random_uniform(unsigned int);
int rand(void);
int rand_r(unsigned int *);
long random(void);
void srandom(unsigned);
void srandomdev(void);
char *initstate(unsigned,char *,size_t);
char *setstate(const char *);
double drand48(void);
double erand48(unsigned short state[3]);
long jrand48(unsigned short state[3]);
long lrand48(void);
long mrand48(void);
long nrand48(unsigned short state[3]);
void lcong48(unsigned short parameters[7]);
unsigned short *seed48(unsigned short state[3]);
void srand48(long seed);
void srand(unsigned int);
char *realpath(const char *, char *);
char *mkdtemp(char *);
int mkstemp(char *);
char *mktemp(char *);
int posix_openpt(int);
int grantpt(int);
int unlockpt(int);
char *ptsname(int);
int ptsname_r(int, char *, size_t);
int mbtowc(wchar_t *, const char *, size_t);
int wctomb(char *, wchar_t);
int mblen(const char *, size_t);
size_t mbstowcs(wchar_t *, const char *, size_t);
size_t wcstombs(char *, const wchar_t *, size_t);
#ifdef __cplusplus
}
#endif
#endif
