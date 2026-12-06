/* SPDX-License-Identifier: MIT */
#include <string.h>
#include <strings.h>
size_t strnlen(const char *text, size_t limit) {
    size_t length = 0;
    while (length < limit && text[length])
        ++length;
    return length;
}
void bcopy(const void *source, void *destination, size_t count) {
    memmove(destination, source, count);
}
void *memchr(const void *memory, int character, size_t size) {
    const unsigned char *bytes = memory;
    for (size_t i = 0; i < size; ++i)
        if (bytes[i] == (unsigned char)character)
            return (void *)(bytes + i);
    return NULL;
}
void *memmem(const void *memory, size_t size, const void *pattern, size_t length) {
    if (!length) return (void *)memory;
    if (length > size) return NULL;
    const unsigned char *bytes = memory, *needle = pattern;
    if (length == 1) return memchr(memory, *needle, size);
    size_t skip[256];
    for (size_t i = 0; i < 256; ++i) skip[i] = length;
    for (size_t i = 0; i < length - 1; ++i) skip[needle[i]] = length - 1 - i;
    const size_t limit = size - length;
    size_t offset = 0;
    for (;;) {
        unsigned char last = bytes[offset + length - 1];
        if (last == needle[length - 1] && !memcmp(bytes + offset, needle, length - 1))
            return (void *)(bytes + offset);
        size_t step = skip[last];
        if (step > limit - offset) return NULL;
        offset += step;
    }
}
int fls(int value) {
    unsigned int bits = (unsigned int)value;
    int position = 0;
    while (bits) {
        ++position;
        bits >>= 1;
    }
    return position;
}
int flsl(long value) {
    unsigned long bits = (unsigned long)value;
    return bits ? (int)(sizeof(bits) * 8) - __builtin_clzl(bits) : 0;
}
size_t strlcpy(char *destination, const char *source, size_t capacity) {
    size_t length = strlen(source);
    if (capacity) {
        size_t copied = length < capacity - 1 ? length : capacity - 1;
        memcpy(destination, source, copied);
        destination[copied] = 0;
    }
    return length;
}
size_t strlcat(char *destination, const char *source, size_t capacity) {
    size_t used = strnlen(destination, capacity), length = strlen(source);
    if (used < capacity) {
        size_t remaining = capacity - used - 1;
        size_t copied = length < remaining ? length : remaining;
        memcpy(destination + used, source, copied);
        destination[used + copied] = 0;
    }
    return used + length;
}
void __bzero(void *buffer, size_t count) {
    memset(buffer, 0, count);
}
void bzero(void *buffer, size_t count) {
    memset(buffer, 0, count);
}
#include <wchar.h>

char *strcat(char *destination, const char *source) {
    strcpy(destination + strlen(destination), source);
    return destination;
}
char *strncpy(char *destination, const char *source, size_t size) {
    size_t used = 0;
    while (used < size && source[used]) {
        destination[used] = source[used];
        ++used;
    }
    if (used < size)
        memset(destination + used, 0, size - used);
    return destination;
}
char *strncat(char *destination, const char *source, size_t count) {
    char *tail = destination + strlen(destination);
    while (count-- && *source)
        *tail++ = *source++;
    *tail = 0;
    return destination;
}
int strncmp(const char *left, const char *right, size_t size) {
    for (size_t i = 0; i < size; ++i) {
        int difference = (unsigned char)left[i] - (unsigned char)right[i];
        if (difference || !left[i])
            return difference;
    }
    return 0;
}
char *strrchr(const char *text, int character) {
    const char *last = NULL;
    do {
        if ((unsigned char)*text == (unsigned char)character)
            last = text;
    } while (*text++);
    return (char *)last;
}
char *strstr(const char *text, const char *needle) {
    if (!*needle)
        return (char *)text;
    size_t count = strlen(needle);
    for (; *text; ++text)
        if (*text == *needle && !strncmp(text, needle, count))
            return (char *)text;
    return NULL;
}
char *strcasestr(const char *text, const char *needle) {
    size_t length = strlen(needle);
    if (!length) return (char *)text;
    for (; *text; ++text)
        if (!strncasecmp(text, needle, length)) return (char *)text;
    return NULL;
}
char *index(const char *text, int character) {
    return strchr(text, character);
}
static void fill_pattern(void *destination, const void *pattern, size_t length, size_t period) {
    if (!length) return;
    unsigned char seed[16];
    memcpy(seed, pattern, period);
    size_t filled = length < period ? length : period;
    unsigned char *bytes = destination;
    memcpy(bytes, seed, filled);
    while (filled < length) {
        size_t n = length - filled;
        if (n > filled) n = filled;
        memcpy(bytes + filled, bytes, n);
        filled += n;
    }
}
void memset_pattern4(void *destination, const void *pattern, size_t length) {
    fill_pattern(destination, pattern, length, 4);
}
void memset_pattern8(void *destination, const void *pattern, size_t length) {
    fill_pattern(destination, pattern, length, 8);
}
void memset_pattern16(void *destination, const void *pattern, size_t length) {
    fill_pattern(destination, pattern, length, 16);
}
size_t strspn(const char *text, const char *accept) {
    size_t count = 0;
    while (text[count] && strchr(accept, (unsigned char)text[count]))
        ++count;
    return count;
}
size_t strcspn(const char *text, const char *reject) {
    size_t count = 0;
    while (text[count] && !strchr(reject, (unsigned char)text[count]))
        ++count;
    return count;
}
char *strpbrk(const char *text, const char *accept) {
    text += strcspn(text, accept);
    return *text ? (char *)text : NULL;
}
size_t wcslen(const wchar_t *text) {
    size_t count = 0;
    while (text[count])
        ++count;
    return count;
}
int wcscmp(const wchar_t *left, const wchar_t *right) {
    while (*left && *left == *right) {
        ++left;
        ++right;
    }
    return (*left > *right) - (*left < *right);
}
int wcsncmp(const wchar_t *left, const wchar_t *right, size_t size) {
    for (size_t i = 0; i < size; ++i)
        if (left[i] != right[i] || !left[i])
            return (left[i] > right[i]) - (left[i] < right[i]);
    return 0;
}
int wmemcmp(const wchar_t *left, const wchar_t *right, size_t size) {
    for (size_t i = 0; i < size; ++i)
        if (left[i] != right[i])
            return (left[i] > right[i]) - (left[i] < right[i]);
    return 0;
}
wchar_t *wmemcpy(wchar_t *destination, const wchar_t *source, size_t count) {
    for (size_t i = 0; i < count; ++i)
        destination[i] = source[i];
    return destination;
}
wchar_t *wmemmove(wchar_t *destination, const wchar_t *source, size_t count) {
    if (destination < source)
        return wmemcpy(destination, source, count);
    while (count) {
        --count;
        destination[count] = source[count];
    }
    return destination;
}
wchar_t *wmemset(wchar_t *destination, wchar_t value, size_t count) {
    for (size_t i = 0; i < count; ++i)
        destination[i] = value;
    return destination;
}
wchar_t *wmemchr(const wchar_t *text, wchar_t value, size_t count) {
    for (size_t i = 0; i < count; ++i)
        if (text[i] == value)
            return (wchar_t *)(text + i);
    return NULL;
}
wchar_t *wcscpy(wchar_t *destination, const wchar_t *source) {
    wchar_t *result = destination;
    while ((*destination++ = *source++))
        ;
    return result;
}
wchar_t *wcsncpy(wchar_t *destination, const wchar_t *source, size_t count) {
    size_t i = 0;
    while (i < count && source[i]) {
        destination[i] = source[i];
        ++i;
    }
    while (i < count)
        destination[i++] = 0;
    return destination;
}
wchar_t *wcschr(const wchar_t *text, wchar_t character) {
    do {
        if (*text == character)
            return (wchar_t *)text;
    } while (*text++);
    return NULL;
}
wchar_t *wcsrchr(const wchar_t *text, wchar_t character) {
    const wchar_t *last = NULL;
    do {
        if (*text == character)
            last = text;
    } while (*text++);
    return (wchar_t *)last;
}
wchar_t *wcscat(wchar_t *destination, const wchar_t *source) {
    wcscpy(destination + wcslen(destination), source);
    return destination;
}
wchar_t *wcsncat(wchar_t *destination, const wchar_t *source, size_t count) {
    wchar_t *tail = destination + wcslen(destination);
    while (count-- && *source)
        *tail++ = *source++;
    *tail = 0;
    return destination;
}
wchar_t *wcsstr(const wchar_t *text, const wchar_t *needle) {
    if (!*needle)
        return (wchar_t *)text;
    size_t count = wcslen(needle);
    for (; *text; ++text)
        if (*text == *needle && !wcsncmp(text, needle, count))
            return (wchar_t *)text;
    return NULL;
}
size_t wcsspn(const wchar_t *text, const wchar_t *accept) {
    size_t count = 0;
    while (text[count] && wcschr(accept, text[count]))
        ++count;
    return count;
}
size_t wcscspn(const wchar_t *text, const wchar_t *reject) {
    size_t count = 0;
    while (text[count] && !wcschr(reject, text[count]))
        ++count;
    return count;
}
wchar_t *wcspbrk(const wchar_t *text, const wchar_t *accept) {
    text += wcscspn(text, accept);
    return *text ? (wchar_t *)text : NULL;
}

char *stpcpy(char *out, const char *source) {
    size_t length = strlen(source);
    memcpy(out, source, length + 1);
    return out + length;
}

char *strtok_r(char *text, const char *delimiters, char **next) {
    if (!text) text = *next;
    if (!text) return NULL;
    text += strspn(text, delimiters);
    if (!*text) {
        *next = NULL;
        return NULL;
    }
    char *end = text + strcspn(text, delimiters);
    if (*end) {
        *end = 0;
        *next = end + 1;
    } else {
        *next = NULL;
    }
    return text;
}

char *strtok(char *text, const char *delimiters) {
    static char *next;
    return strtok_r(text, delimiters, &next);
}

char *strndup(const char *text, size_t limit) {
    size_t length = strnlen(text, limit);
    char *copy = malloc(length + 1);
    if (copy) {
        memcpy(copy, text, length);
        copy[length] = 0;
    }
    return copy;
}

void swab(const void *source, void *destination, ssize_t length) {
    const unsigned char *src = source;
    unsigned char *dst = destination;
    for (ssize_t i = 1; i < length; i += 2) {
        unsigned char first = src[i-1];
        dst[i-1] = src[i];
        dst[i] = first;
    }
}

// Search only the bounded, NUL-terminated prefix; an empty needle matches first.
char *strnstr(const char *text, const char *needle, size_t limit) {
    size_t wanted = strlen(needle);
    if (!wanted) return (char *)text;
    size_t available = strnlen(text, limit);
    if (wanted > available) return NULL;
    for (size_t offset = 0; offset <= available - wanted; ++offset)
        if (!memcmp(text + offset, needle, wanted)) return (char *)text + offset;
    return NULL;
}
// Return every field, including empty fields; mutate only a found delimiter.
char *strsep(char **next, const char *delimiters) {
    char *field = *next;
    if (!field) return NULL;
    char *tail = field;
    while (*tail && !strchr(delimiters, (unsigned char)*tail)) ++tail;
    if (*tail) { *tail = 0; *next = tail + 1; }
    else *next = NULL;
    return field;
}
wchar_t *wcstok(wchar_t *text, const wchar_t *delimiters, wchar_t **next) {
    if (!text) text = *next;
    if (!text) return NULL;
    text += wcsspn(text, delimiters);
    if (!*text) {
        *next = NULL;
        return NULL;
    }
    wchar_t *end = text + wcscspn(text, delimiters);
    if (*end) {
        *end = 0;
        *next = end + 1;
    } else {
        *next = NULL;
    }
    return text;
}
int wcswidth(const wchar_t *text, size_t n) {
    int total = 0;
    for (size_t i = 0; i < n && text[i]; ++i) {
        int w = wcwidth(text[i]);
        if (w < 0) return -1;
        total += w;
    }
    return total;
}
