/* SPDX-License-Identifier: MIT
 * Darwin x86_64 FILE layout. Native FILE objects stay in the host adapter. */
#ifndef MINE_STDIO_H
#define MINE_STDIO_H
#include <stdarg.h>
#include <stddef.h>
#include <sys/types.h>
typedef long long fpos_t;
struct __sbuf {
    unsigned char *_base;
    int _size;
};
struct __sFILEX;
typedef struct __sFILE {
    unsigned char *_p;
    int _r, _w;
    short _flags, _file;
    struct __sbuf _bf;
    int _lbfsize;
    void *_cookie;
    int (*_close)(void *);
    int (*_read)(void *, char *, int);
    fpos_t (*_seek)(void *, fpos_t, int);
    int (*_write)(void *, const char *, int);
    struct __sbuf _ub;
    struct __sFILEX *_extra;
    int _ur;
    unsigned char _ubuf[3], _nbuf[1];
    struct __sbuf _lb;
    int _blksize;
    fpos_t _offset;
} FILE;
#define EOF (-1)
#define SEEK_SET 0
#define SEEK_CUR 1
#define SEEK_END 2
#define BUFSIZ 1024
#define FILENAME_MAX 1024
#define P_tmpdir "/var/tmp/"
#define L_tmpnam 1024
#define _IOFBF 0
#define _IOLBF 1
#define _IONBF 2
#ifdef __cplusplus
extern "C" {
#endif
extern FILE *__stdinp, *__stdoutp, *__stderrp;
#define stdin __stdinp
#define stdout __stdoutp
#define stderr __stderrp
const char *fmtcheck(const char *,const char *);
int snprintf(char *, size_t, const char *, ...) __attribute__((format(printf, 3, 4)));
int vsnprintf(char *, size_t, const char *, va_list) __attribute__((format(printf, 3, 0)));
int printf(const char *, ...) __attribute__((format(printf, 1, 2)));
int vprintf(const char *, va_list) __attribute__((format(printf, 1, 0)));
int fprintf(FILE *, const char *, ...) __attribute__((format(printf, 2, 3)));
int vfprintf(FILE *, const char *, va_list) __attribute__((format(printf, 2, 0)));
int puts(const char *);
int fputs(const char *, FILE *);
int fputc(int, FILE *);
size_t fwrite(const void *, size_t, size_t, FILE *);
int fflush(FILE *);
int fpurge(FILE *);
int ferror(FILE *);
void clearerr(FILE *);
int remove(const char *);
int rename(const char *, const char *);
int renameat(int, const char *, int, const char *);
#define RENAME_SWAP 0x00000002
#define RENAME_EXCL 0x00000004
int renamex_np(const char *, const char *, unsigned);
int renameatx_np(int, const char *, int, const char *, unsigned);
FILE *fopen(const char *, const char *);
FILE *freopen(const char *, const char *, FILE *);
FILE *fdopen(int, const char *);
FILE *fmemopen(void *, size_t, const char *);
int fclose(FILE *);
FILE *popen(const char *, const char *);
int pclose(FILE *);
FILE *tmpfile(void);
char *tempnam(const char *, const char *);
char *tmpnam(char *);
size_t fread(void *, size_t, size_t, FILE *);
int fgetc(FILE *);
int getc(FILE *);
int getchar(void);
int putc(int, FILE *);
int putchar(int);
int ungetc(int, FILE *);
char *fgets(char *, int, FILE *);
char *fgetln(FILE *, size_t *);
ssize_t getdelim(char **, size_t *, int, FILE *);
ssize_t getline(char **, size_t *, FILE *);
int fseek(FILE *, long, int);
long ftell(FILE *);
int fseeko(FILE *, long long, int);
long long ftello(FILE *);
int fgetpos(FILE *, fpos_t *);
int fsetpos(FILE *, const fpos_t *);
void rewind(FILE *);
int fileno(FILE *);
int feof(FILE *);
void setbuf(FILE *, char *);
int setvbuf(FILE *, char *, int, size_t);
void flockfile(FILE *);
void perror(const char *);
int ftrylockfile(FILE *);
void funlockfile(FILE *);
int getc_unlocked(FILE *);
int putc_unlocked(int, FILE *);
int __srget(FILE *);
int __swbuf(int, FILE *);
int sprintf(char *, const char *, ...) __attribute__((format(printf, 2, 3)));
int vsprintf(char *, const char *, va_list) __attribute__((format(printf, 2, 0)));
int asprintf(char **, const char *, ...) __attribute__((format(printf, 2, 3)));
int vasprintf(char **, const char *, va_list) __attribute__((format(printf, 2, 0)));
int dprintf(int, const char *, ...) __attribute__((format(printf, 2, 3)));
int vdprintf(int, const char *, va_list) __attribute__((format(printf, 2, 0)));
int fscanf(FILE *,const char *,...) __attribute__((format(scanf,2,3)));
int vfscanf(FILE *,const char *,va_list) __attribute__((format(scanf,2,0)));
int sscanf(const char *, const char *, ...) __attribute__((format(scanf, 2, 3)));
int vsscanf(const char *, const char *, va_list) __attribute__((format(scanf, 2, 0)));
#ifdef __cplusplus
}
#endif
#endif
