/* SPDX-License-Identifier: MIT */
#ifndef MINE_ICONV_H
#define MINE_ICONV_H
#include <stddef.h>
#include <stdint.h>
#ifdef __cplusplus
extern "C" {
#endif
typedef void *iconv_t;
typedef struct { void *spaceholder[64]; } iconv_allocation_t;
struct iconv_hooks {
    void (*uc_hook)(unsigned int, void *);
    void (*wc_hook)(wchar_t, void *);
    void *data;
};
#define ICONV_TRIVIALP 0
#define ICONV_GET_TRANSLITERATE 1
#define ICONV_SET_TRANSLITERATE 2
#define ICONV_GET_DISCARD_ILSEQ 3
#define ICONV_SET_DISCARD_ILSEQ 4
#define ICONV_SET_HOOKS 5
#define ICONV_SET_FALLBACKS 6
#define ICONV_GET_ILSEQ_INVALID 128
#define ICONV_SET_ILSEQ_INVALID 129
#define __ICONV_F_HIDE_INVALID 1
extern int _libiconv_version;
iconv_t iconv_open(const char *tocode, const char *fromcode);
int iconv_open_into(const char *tocode, const char *fromcode, iconv_allocation_t *);
size_t iconv(iconv_t cd, char **input, size_t *input_left, char **output, size_t *output_left);
size_t __iconv(iconv_t cd, char **input, size_t *input_left, char **output, size_t *output_left,
               uint32_t flags, size_t *invalid);
int iconv_close(iconv_t cd);
int iconvctl(iconv_t cd, int request, void *argument);
#ifdef __cplusplus
}
#endif
#endif
