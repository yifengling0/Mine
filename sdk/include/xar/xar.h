/* SPDX-License-Identifier: MIT -- XAR C ABI. */
#pragma once
#include <stddef.h>
#include <stdint.h>
#ifdef __cplusplus
extern "C" {
#endif
typedef const struct __xar_t *xar_t;
typedef const struct __xar_file_t *xar_file_t;
typedef const struct __xar_iter_t *xar_iter_t;
typedef const struct __xar_subdoc_t *xar_subdoc_t;
#define READ 0
#define WRITE 1
xar_t xar_open(const char *path, int32_t flags);
int xar_close(xar_t archive);
xar_iter_t xar_iter_new(void);
void xar_iter_free(xar_iter_t);
xar_file_t xar_file_first(xar_t, xar_iter_t);
xar_file_t xar_file_next(xar_iter_t);
xar_file_t xar_add_frombuffer(xar_t, xar_file_t, const char *, char *, size_t);
xar_file_t xar_add_frompath(xar_t, xar_file_t, const char *, const char *);
char *xar_get_path(xar_file_t);
int32_t xar_opt_set(xar_t, const char *, const char *);
int32_t xar_prop_get(xar_file_t, const char *key, const char **value);
int32_t xar_prop_set(xar_file_t, const char *, const char *);
int32_t xar_extract_tofile(xar_t, xar_file_t, const char *path);
xar_subdoc_t xar_subdoc_first(xar_t);
xar_subdoc_t xar_subdoc_next(xar_subdoc_t);
const char *xar_subdoc_name(xar_subdoc_t);
int32_t xar_subdoc_prop_get(xar_subdoc_t, const char *key, const char **value);
xar_subdoc_t xar_subdoc_new(xar_t, const char *);
int32_t xar_subdoc_prop_set(xar_subdoc_t, const char *, const char *);
#ifdef __cplusplus
}
#endif
