/* SPDX-License-Identifier: MIT */
#include <errno.h>
#include <limits.h>
#include <mine/stdio_abi.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <xlocale.h>
#include "stream_line_buffer.h"
struct __sFILEX {
    mbstate_t state;
    locale_t locale;
    int orientation;
};
_Static_assert(sizeof(FILE) == sizeof(struct mine_stdio_file), "Darwin FILE");
_Static_assert(sizeof(struct __sFILEX) == sizeof(struct mine_stdio_state), "Mine stream state");
extern int mine_host_stdio_init(FILE *, FILE *, FILE *);
extern FILE *mine_host_fopen(const char *, const char *, int, int);
extern FILE *mine_host_fmemopen(void *, size_t, const char *);
extern FILE *mine_host_freopen(const char *, const char *, FILE *);
extern int mine_host_fclose(FILE *);
extern FILE *mine_host_popen(const char *, const char *);
extern int mine_host_pclose(FILE *, locale_t *);
extern size_t mine_host_ftransfer(void *, size_t, size_t, FILE *, int);
extern int mine_host_fcharacter(FILE *, int, int);
extern int mine_host_fflush(FILE *);
extern int mine_host_fstatus(FILE *, int);
extern long long mine_host_fposition(FILE *, int, long long, int);
extern int mine_host_fbuffer(FILE *, char *, int, size_t);
extern int mine_host_flock(FILE *, int);
static FILE standard[3];
FILE *__stdinp = &standard[0], *__stdoutp = &standard[1], *__stderrp = &standard[2];
__attribute__((visibility("hidden"))) void mine_initialize_stdio(void) {
    if (mine_host_stdio_init(stdin, stdout, stderr))
        abort();
}
static void release_locale(FILE *file) {
    if (file && file->_extra && file->_extra->locale) {
        freelocale(file->_extra->locale);
        file->_extra->locale = NULL;
    }
}
FILE *fopen(const char *path, const char *mode) {
    return mine_host_fopen(path, mode, -1, 0);
}
FILE *fdopen(int fd, const char *mode) {
    return mine_host_fopen(NULL, mode, fd, 1);
}
FILE *fmemopen(void *buffer, size_t size, const char *mode) {
    return mine_host_fmemopen(buffer, size, mode);
}
FILE *popen(const char *command, const char *mode) {
    return mine_host_popen(command, mode);
}
int pclose(FILE *file) {
    locale_t locale = NULL;
    release_stream_line_buffer(file);
    int result = mine_host_pclose(file, &locale);
    if (locale) {
        int saved = errno;
        freelocale(locale);
        errno = saved;
    }
    return result;
}
FILE *tmpfile(void) {
    return mine_host_fopen(NULL, "w+b", -1, 2);
}
FILE *freopen(const char *path, const char *mode, FILE *file) {
    release_locale(file);
    release_stream_line_buffer(file);
    return mine_host_freopen(path, mode, file);
}
int fclose(FILE *file) {
    release_locale(file);
    release_stream_line_buffer(file);
    return mine_host_fclose(file);
}
size_t fwrite(const void *data, size_t size, size_t count, FILE *file) {
    if (!size || !count)
        return 0;
    flockfile(file);
    if (file && file->_extra && !file->_extra->orientation)
        file->_extra->orientation = -1;
    size_t result = mine_host_ftransfer((void *)data, size, count, file, 1);
    funlockfile(file);
    return result;
}
size_t fread(void *data, size_t size, size_t count, FILE *file) {
    if (!size || !count)
        return 0;
    flockfile(file);
    if (file && file->_extra && !file->_extra->orientation)
        file->_extra->orientation = -1;
    size_t result = mine_host_ftransfer(data, size, count, file, 0);
    funlockfile(file);
    return result;
}
int fflush(FILE *file) {
    return mine_host_fflush(file);
}
int fpurge(FILE *file) {
    return mine_host_fstatus(file, 4);
}
int ferror(FILE *file) {
    return mine_host_fstatus(file, 0);
}
int feof(FILE *file) {
    return mine_host_fstatus(file, 1);
}
void clearerr(FILE *file) {
    mine_host_fstatus(file, 2);
}
int fileno(FILE *file) {
    return mine_host_fstatus(file, 3);
}
void flockfile(FILE *file) {
    mine_host_flock(file, 0);
}
int ftrylockfile(FILE *file) {
    return mine_host_flock(file, 1);
}
void funlockfile(FILE *file) {
    mine_host_flock(file, 2);
}
int fgetc(FILE *file) {
    flockfile(file);
    if (file && file->_extra && !file->_extra->orientation)
        file->_extra->orientation = -1;
    int result = mine_host_fcharacter(file, 0, 0);
    funlockfile(file);
    return result;
}
int getc(FILE *file) {
    return fgetc(file);
}
int getc_unlocked(FILE *file) {
    return fgetc(file);
}
int getchar(void) {
    return fgetc(stdin);
}
int __srget(FILE *file) {
    return fgetc(file);
}
int fputc(int value, FILE *file) {
    flockfile(file);
    if (file && file->_extra && !file->_extra->orientation)
        file->_extra->orientation = -1;
    int result = mine_host_fcharacter(file, value, 1);
    funlockfile(file);
    return result;
}
int putc(int value, FILE *file) {
    return fputc(value, file);
}
int putc_unlocked(int value, FILE *file) {
    return fputc(value, file);
}
int putchar(int value) {
    return fputc(value, stdout);
}
int __swbuf(int value, FILE *file) {
    return fputc(value, file);
}
int ungetc(int value, FILE *file) {
    flockfile(file);
    if (file && file->_extra && !file->_extra->orientation)
        file->_extra->orientation = -1;
    int result = mine_host_fcharacter(file, value, 2);
    funlockfile(file);
    return result;
}
int fputs(const char *text, FILE *file) {
    size_t size = strlen(text);
    return fwrite(text, 1, size, file) == size ? 0 : EOF;
}
int puts(const char *text) {
    flockfile(stdout);
    int result = fputs(text, stdout) == EOF || fputc('\n', stdout) == EOF ? EOF : 0;
    funlockfile(stdout);
    return result;
}
char *fgets(char *out, int size, FILE *file) {
    if (size <= 0) {
        errno = EINVAL;
        return NULL;
    }
    flockfile(file);
    int count = 0, byte = 0;
    while (count < size - 1 && (byte = fgetc(file)) != EOF) {
        out[count++] = (char)byte;
        if (byte == '\n')
            break;
    }
    char *result = out;
    if (byte == EOF && (ferror(file) || !count))
        result = NULL;
    else
        out[count] = 0;
    funlockfile(file);
    return result;
}
long long ftello(FILE *file) {
    return mine_host_fposition(file, 0, 0, 0);
}
long ftell(FILE *file) {
    return (long)ftello(file);
}
int fseeko(FILE *file, long long offset, int origin) {
    int result = (int)mine_host_fposition(file, 1, offset, origin);
    if (!result && file->_extra)
        memset(&file->_extra->state, 0, sizeof(mbstate_t));
    return result;
}
int fseek(FILE *file, long offset, int origin) {
    return fseeko(file, offset, origin);
}
int fgetpos(FILE *file, fpos_t *position) {
    fpos_t value = ftello(file);
    if (value < 0)
        return -1;
    *position = value;
    return 0;
}
int fsetpos(FILE *file, const fpos_t *position) {
    return fseeko(file, *position, SEEK_SET);
}
void rewind(FILE *file) {
    fseeko(file, 0, SEEK_SET);
    clearerr(file);
}
int setvbuf(FILE *file, char *buffer, int mode, size_t size) {
    return mine_host_fbuffer(file, buffer, mode, size);
}
void setbuf(FILE *file, char *buffer) {
    setvbuf(file, buffer, buffer ? _IOFBF : _IONBF, BUFSIZ);
}
int fwide(FILE *file, int mode) {
    if (!file || !file->_extra) {
        errno = EBADF;
        return 0;
    }
    flockfile(file);
    struct __sFILEX *state = file->_extra;
    if (!state->orientation && mode) {
        if (mode < 0)
            state->orientation = -1;
        else if ((state->locale = duplocale(uselocale(NULL))))
            state->orientation = 1;
    }
    int result = state->orientation;
    funlockfile(file);
    return result;
}
wint_t fgetwc(FILE *file) {
    flockfile(file);
    wint_t result = WEOF;
    if (fwide(file, 1) > 0)
        for (;;) {
            int byte = mine_host_fcharacter(file, 0, 0);
            if (byte == EOF) {
                if (!mbsinit_l(&file->_extra->state, file->_extra->locale)) {
                    errno = EILSEQ;
                    file->_flags |= 0x40;
                }
                break;
            }
            char input = (char)byte;
            wchar_t value;
            size_t used = mbrtowc_l(&value, &input, 1, &file->_extra->state, file->_extra->locale);
            if (used == (size_t)-1) {
                file->_flags |= 0x40;
                break;
            }
            if (used != (size_t)-2) {
                result = (wint_t)value;
                break;
            }
        }
    funlockfile(file);
    return result;
}
wint_t getwc(FILE *file) {
    return fgetwc(file);
}
wint_t getwchar(void) {
    return fgetwc(stdin);
}
wint_t fputwc(wchar_t value, FILE *file) {
    flockfile(file);
    wint_t result = WEOF;
    if (fwide(file, 1) > 0) {
        char bytes[MB_LEN_MAX];
        size_t size = wcrtomb_l(bytes, value, &file->_extra->state, file->_extra->locale);
        if (size == (size_t)-1)
            file->_flags |= 0x40;
        else if (mine_host_ftransfer(bytes, 1, size, file, 1) == size)
            result = (wint_t)value;
    }
    funlockfile(file);
    return result;
}
wint_t putwc(wchar_t value, FILE *file) {
    return fputwc(value, file);
}
wint_t putwchar(wchar_t value) {
    return fputwc(value, stdout);
}
wint_t ungetwc(wint_t value, FILE *file) {
    if (value == WEOF)
        return WEOF;
    flockfile(file);
    wint_t result = WEOF;
    if (fwide(file, 1) > 0) {
        char bytes[MB_LEN_MAX];
        mbstate_t state = {0};
        size_t size = wcrtomb_l(bytes, (wchar_t)value, &state, file->_extra->locale);
        if (size != (size_t)-1) {
            result = value;
            while (size)
                if (mine_host_fcharacter(file, (unsigned char)bytes[--size], 2) == EOF) {
                    result = WEOF;
                    break;
                }
            if (result != WEOF)
                memset(&file->_extra->state, 0, sizeof(mbstate_t));
        }
    }
    funlockfile(file);
    return result;
}

/* Darwin's unlimited-stream entry points share the dynamically sized stream table. */
FILE *mine_unlimited_fopen(const char *, const char *) __asm__("_fopen$DARWIN_EXTSN");
FILE *mine_unlimited_fdopen(int, const char *) __asm__("_fdopen$DARWIN_EXTSN");
FILE *mine_unlimited_fopen(const char *path, const char *mode) { return fopen(path, mode); }
FILE *mine_unlimited_fdopen(int fd, const char *mode) { return fdopen(fd, mode); }
