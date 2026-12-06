/* SPDX-License-Identifier: MIT */
#include <errno.h>
#include <wchar.h>

wchar_t *fgetws(wchar_t *buffer, int capacity, FILE *stream) {
    if (capacity <= 0) {
        errno = EINVAL;
        return NULL;
    }
    int count = 0;
    flockfile(stream);
    wchar_t *result = fwide(stream, 1) > 0 ? buffer : NULL;
    while (result && count < capacity - 1) {
        const wint_t next = fgetwc(stream);
        if (next == WEOF) {
            if (!count || ferror(stream)) result = NULL;
            break;
        }
        buffer[count++] = (wchar_t)next;
        if (next == L'\n') break;
    }
    if (result) buffer[count] = L'\0';
    funlockfile(stream);
    return result;
}

int fputws(const wchar_t *text, FILE *stream) {
    flockfile(stream);
    int result = fwide(stream, 1) > 0 ? 0 : -1;
    while (result == 0 && *text) {
        if (fputwc(*text++, stream) == WEOF) result = -1;
    }
    funlockfile(stream);
    return result;
}
