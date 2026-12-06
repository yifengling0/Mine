// SPDX-License-Identifier: MIT
#include "src/stdio/vasprintf.h"
#include "src/stdio/vsnprintf.h"
#include "src/stdio/vsscanf.h"
#include "src/stdio/scanf_core/scanf_main.h"
#include "src/stdlib/bsearch.h"
#include "src/stdlib/qsort.h"
#include <errno.h>
#include <limits.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <wchar.h>
#include <pthread.h>
#include <locale.h>
#include <mine/stdio_abi.h>
#include "../system/stream_line_buffer.h"

extern "C" int mine_host_arm64_stdio_init(FILE *, FILE *, FILE *);
extern "C" FILE *mine_host_arm64_fopen(const char *, const char *, int, int);
extern "C" FILE *mine_host_arm64_fmemopen(void *, size_t, const char *);
extern "C" int mine_host_arm64_fclose(FILE *);
extern "C" FILE *mine_host_arm64_freopen(const char *, const char *, FILE *);
extern "C" int mine_host_arm64_pclose(FILE *);
extern "C" int mine_host_arm64_fbuffer(FILE *, char *, int, size_t);
extern "C" int mine_host_arm64_system(const char *);
extern "C" size_t mine_host_arm64_fread(void *, size_t, size_t, FILE *);
extern "C" size_t mine_host_arm64_fwrite(const void *, size_t, size_t, FILE *);
extern "C" int mine_host_arm64_fflush(FILE *);
extern "C" int mine_host_arm64_fstatus(FILE *, int);
extern "C" int mine_host_arm64_fcharacter(FILE *, int, int);
extern "C" int mine_host_arm64_wide_stream(FILE *, int, int, locale_t);
extern "C" locale_t mine_host_arm64_current_locale(void);
extern "C" int mine_host_arm64_vswprintf(wchar_t *, size_t, const wchar_t *, va_list, locale_t);
extern "C" long long mine_host_arm64_fposition(FILE *, int, long long, int);

static FILE streams[3];
FILE *__stdinp = &streams[0], *__stdoutp = &streams[1], *__stderrp = &streams[2];

extern "C" __attribute__((visibility("hidden"))) void mine_arm64_stdio_init() {
    if (mine_host_arm64_stdio_init(stdin, stdout, stderr))
        abort();
}
FILE *fopen(const char *path, const char *mode) { return mine_host_arm64_fopen(path, mode, -1, 0); }
FILE *fdopen(int fd, const char *mode) { return mine_host_arm64_fopen(nullptr, mode, fd, 1); }
FILE *fmemopen(void *buffer, size_t size, const char *mode) {
    return mine_host_arm64_fmemopen(buffer, size, mode);
}
FILE *popen(const char *command, const char *mode) { return mine_host_arm64_fopen(command, mode, -1, 3); }
int pclose(FILE *file) {
    release_stream_line_buffer(file);
    return mine_host_arm64_pclose(file);
}
FILE *freopen(const char *path, const char *mode, FILE *file) {
    release_stream_line_buffer(file);
    return mine_host_arm64_freopen(path, mode, file);
}
int setvbuf(FILE *stream, char *buffer, int mode, size_t size) { return mine_host_arm64_fbuffer(stream, buffer, mode, size); }
void setbuf(FILE *stream, char *buffer) { setvbuf(stream, buffer, buffer ? _IOFBF : _IONBF, BUFSIZ); }
int system(const char *command) { return mine_host_arm64_system(command); }
FILE *tmpfile() { return mine_host_arm64_fopen(nullptr, "w+b", -1, 2); }
int fclose(FILE *file) {
    release_stream_line_buffer(file);
    return mine_host_arm64_fclose(file);
}
size_t fread(void *out, size_t size, size_t count, FILE *file) {
    return size && count ? mine_host_arm64_fread(out, size, count, file) : 0;
}

size_t fwrite(const void *data, size_t size, size_t count, FILE *file) {
    return size && count ? mine_host_arm64_fwrite(data, size, count, file) : 0;
}
int fflush(FILE *file) { return mine_host_arm64_fflush(file); }
int fpurge(FILE *file) { return mine_host_arm64_fstatus(file, 4); }
/* Darwin provides per-stream recursive locking. The FILE's __sFILEX is owned by
 * the guest allocator, so the lock lives in guest memory and never crosses the
 * typed host boundary. A single process-global recursive mutex is correct here
 * because the host stream state machine is itself serialized: it gives the
 * recursive/thread-safe semantics Darwin guarantees (flockfile nesting, fgetc
 * inside flockfile) without pretending to finer-grained parallelism the
 * underlying adapter does not have. */
static pthread_mutex_t mine_stdio_lock = PTHREAD_RECURSIVE_MUTEX_INITIALIZER;
void flockfile(FILE *) { pthread_mutex_lock(&mine_stdio_lock); }
int ftrylockfile(FILE *) { return pthread_mutex_trylock(&mine_stdio_lock); }
void funlockfile(FILE *) { pthread_mutex_unlock(&mine_stdio_lock); }
int fileno(FILE *file) { return mine_host_arm64_fstatus(file, 3); }
int ferror(FILE *file) { return mine_host_arm64_fstatus(file, 0); }
int feof(FILE *file) { return mine_host_arm64_fstatus(file, 1); }
void clearerr(FILE *file) { mine_host_arm64_fstatus(file, 2); }
int fgetc(FILE *file) { return mine_host_arm64_fcharacter(file, 0, 0); }
int getc(FILE *file) { return fgetc(file); }
int getchar() { return fgetc(stdin); }
char *fgets(char *text, int capacity, FILE *stream) {
    if (capacity <= 0) return nullptr;
    int used = 0;
    while (used + 1 < capacity) {
        int next = fgetc(stream);
        if (next == EOF) {
            if (ferror(stream) || !used) return nullptr;
            break;
        }
        text[used++] = char(next);
        if (next == '\n') break;
    }
    text[used] = '\0';
    return text;
}
int ungetc(int value, FILE *file) { return mine_host_arm64_fcharacter(file, value, 2); }
int fwide(FILE *file, int mode) {
    return mine_host_arm64_wide_stream(file, mode, MINE_WIDE_STREAM_ORIENT, mine_host_arm64_current_locale());
}
wint_t fgetwc(FILE *file) {
    return mine_host_arm64_wide_stream(file, 0, MINE_WIDE_STREAM_READ, mine_host_arm64_current_locale());
}
wint_t getwc(FILE *file) { return fgetwc(file); }
wint_t getwchar(void) { return fgetwc(stdin); }
wint_t fputwc(wchar_t value, FILE *file) {
    return mine_host_arm64_wide_stream(file, value, MINE_WIDE_STREAM_WRITE, mine_host_arm64_current_locale());
}
wint_t putwc(wchar_t value, FILE *file) { return fputwc(value, file); }
wint_t putwchar(wchar_t value) { return fputwc(value, stdout); }
wint_t ungetwc(wint_t value, FILE *file) {
    return mine_host_arm64_wide_stream(file, value, MINE_WIDE_STREAM_PUSH, mine_host_arm64_current_locale());
}
extern "C" int vswprintf_l(wchar_t *out, size_t count, locale_t locale,
                           const wchar_t *format, va_list args) {
    return mine_host_arm64_vswprintf(out, count, format, args, locale);
}
int vswprintf(wchar_t *out, size_t count, const wchar_t *format, va_list args) {
    return vswprintf_l(out, count, mine_host_arm64_current_locale(), format, args);
}
int swprintf(wchar_t *out, size_t count, const wchar_t *format, ...) {
    va_list args;
    va_start(args, format);
    const int result = vswprintf(out, count, format, args);
    va_end(args);
    return result;
}
extern "C" int swprintf_l(wchar_t *out, size_t count, locale_t locale, const wchar_t *format, ...) {
    va_list args;
    va_start(args, format);
    const int result = vswprintf_l(out, count, locale, format, args);
    va_end(args);
    return result;
}
int __srget(FILE *file) { return fgetc(file); }
int __swbuf(int value, FILE *file) { return mine_host_arm64_fcharacter(file, value, 1); }
int fseeko(FILE *file, long long offset, int whence) {
    return mine_host_arm64_fposition(file, 1, offset, whence);
}
long long ftello(FILE *file) { return mine_host_arm64_fposition(file, 0, 0, 0); }
int fseek(FILE *file, long offset, int whence) { return fseeko(file, offset, whence); }
long ftell(FILE *file) { return ftello(file); }
void rewind(FILE *file) { fseeko(file, 0, SEEK_SET); clearerr(file); }
int fputs(const char *text, FILE *file) {
    size_t length = strlen(text);
    return fwrite(text, 1, length, file) == length ? 0 : EOF;
}
int fputc(int value, FILE *file) {
    const unsigned char byte = value;
    return fwrite(&byte, 1, 1, file) == 1 ? byte : EOF;
}
int putchar(int value) { return fputc(value, stdout); }
int putc(int value, FILE *file) { return fputc(value, file); }
int puts(const char *text) {
    return fputs(text, stdout) == EOF || fputc('\n', stdout) == EOF ? EOF : 0;
}

void qsort(void *base, size_t count, size_t size, int (*compare)(const void *, const void *)) {
    if (count > 1 && size && count <= SIZE_MAX / size)
        LIBC_NAMESPACE::qsort(base, count, size, compare);
}

void *bsearch(const void *key, const void *base, size_t count, size_t size,
              int (*compare)(const void *, const void *)) {
    return LIBC_NAMESPACE::bsearch(key, base, count, size, compare);
}

int vsnprintf(char *out, size_t size, const char *format, va_list args) {
    if (size > INT_MAX) { errno = EOVERFLOW; return -1; }
    return LIBC_NAMESPACE::vsnprintf(out, size, format, args);
}
int snprintf(char *out, size_t size, const char *format, ...) {
    va_list args;
    va_start(args, format);
    int count = vsnprintf(out, size, format, args);
    va_end(args);
    return count;
}
int vsprintf(char *out, const char *format, va_list args) {
    return vsnprintf(out, INT_MAX, format, args);
}
int sprintf(char *out, const char *format, ...) {
    va_list args;
    va_start(args, format);
    int count = vsprintf(out, format, args);
    va_end(args);
    return count;
}
int vasprintf(char **out, const char *format, va_list args) {
    return LIBC_NAMESPACE::vasprintf(out, format, args);
}
int asprintf(char **out, const char *format, ...) {
    va_list args;
    va_start(args, format);
    int count = vasprintf(out, format, args);
    va_end(args);
    return count;
}
int vfprintf(FILE *file, const char *format, va_list args) {
    char *text = nullptr;
    int count = vasprintf(&text, format, args);
    if (count < 0) return -1;
    auto written = fwrite(text, 1, count, file);
    free(text);
    return written == static_cast<size_t>(count) ? count : -1;
}
int fprintf(FILE *file, const char *format, ...) {
    va_list args;
    va_start(args, format);
    int count = vfprintf(file, format, args);
    va_end(args);
    return count;
}
int vprintf(const char *format, va_list args) { return vfprintf(stdout, format, args); }
int printf(const char *format, ...) {
    va_list args;
    va_start(args, format);
    int count = vprintf(format, args);
    va_end(args);
    return count;
}
int vsscanf(const char *text, const char *format, va_list args) {
    return LIBC_NAMESPACE::vsscanf(text, format, args);
}
int vfscanf(FILE *file, const char *format, va_list args) {
    struct Input { FILE *file; bool eof; } input{file, false};
    LIBC_NAMESPACE::scanf_core::Reader reader(&input,
        [](void *context) {
            auto &input = *static_cast<Input *>(context);
            const int c = fgetc(input.file);
            input.eof = c == EOF;
            return input.eof ? 0 : c;
        },
        [](int c, void *context) {
            auto &input = *static_cast<Input *>(context);
            if (!input.eof) ungetc(static_cast<unsigned char>(c), input.file);
        });
    LIBC_NAMESPACE::internal::ArgList arguments(args);
    flockfile(file);
    const int converted = LIBC_NAMESPACE::scanf_core::scanf_main(&reader, format, arguments);
    funlockfile(file);
    return converted == 0 && input.eof ? EOF : converted;
}
int fscanf(FILE *file, const char *format, ...) {
    va_list args;
    va_start(args, format);
    int count = vfscanf(file, format, args);
    va_end(args);
    return count;
}
int scanf(const char *format, ...) {
    va_list args;
    va_start(args, format);
    int count = vfscanf(stdin, format, args);
    va_end(args);
    return count;
}
int sscanf(const char *text, const char *format, ...) {
    va_list args;
    va_start(args, format);
    int count = vsscanf(text, format, args);
    va_end(args);
    return count;
}
