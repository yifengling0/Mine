/* SPDX-License-Identifier: MIT */
#include <errno.h>
#include <limits.h>
#include <stdio.h>
#include <stdlib.h>

char *fgetln(FILE *stream, size_t *length) {
    if (!length) {
        errno = EINVAL;
        return NULL;
    }
    *length = 0;
    if (!stream) {
        errno = EINVAL;
        return NULL;
    }
    flockfile(stream);
    char *line = (char *)stream->_lb._base;
    size_t capacity = stream->_lb._size;
    const ssize_t result = getline(&line, &capacity, stream);
    if (capacity > INT_MAX) {
        free(line);
        line = NULL;
        capacity = 0;
        errno = EOVERFLOW;
    }
    stream->_lb._base = (unsigned char *)line;
    stream->_lb._size = (int)capacity;
    funlockfile(stream);
    if (result < 0 || !line)
        return NULL;
    *length = (size_t)result;
    return line;
}
