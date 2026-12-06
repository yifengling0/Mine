/* SPDX-License-Identifier: MIT -- all handles are opaque on both sides of the bridge. */
#include <xar/xar.h>
#define FORWARD(result, name, signature, arguments) \
    extern result mine_host_##name signature; \
    result name signature { return mine_host_##name arguments; }
FORWARD(xar_t, xar_open, (const char *path, int32_t flags), (path, flags))
FORWARD(int, xar_close, (xar_t archive), (archive))
FORWARD(xar_iter_t, xar_iter_new, (void), ())
extern void mine_host_xar_iter_free(xar_iter_t);
void xar_iter_free(xar_iter_t iter) { mine_host_xar_iter_free(iter); }
FORWARD(xar_file_t, xar_file_first, (xar_t x, xar_iter_t iter), (x, iter))
FORWARD(xar_file_t, xar_file_next, (xar_iter_t iter), (iter))
FORWARD(xar_file_t, xar_add_frombuffer, (xar_t x, xar_file_t parent, const char *name, char *buffer, size_t size), (x, parent, name, buffer, size))
FORWARD(xar_file_t, xar_add_frompath, (xar_t x, xar_file_t parent, const char *name, const char *path), (x, parent, name, path))
FORWARD(char *, xar_get_path, (xar_file_t f), (f))
FORWARD(int32_t, xar_opt_set, (xar_t x, const char *key, const char *value), (x, key, value))
FORWARD(int32_t, xar_prop_get, (xar_file_t f, const char *key,const char **value), (f,key,value))
FORWARD(int32_t, xar_prop_set, (xar_file_t f, const char *key, const char *value), (f, key, value))
FORWARD(int32_t, xar_extract_tofile, (xar_t x, xar_file_t f,const char *path), (x,f,path))
FORWARD(xar_subdoc_t, xar_subdoc_first, (xar_t x), (x))
FORWARD(xar_subdoc_t, xar_subdoc_next, (xar_subdoc_t d), (d))
FORWARD(const char *, xar_subdoc_name, (xar_subdoc_t d), (d))
FORWARD(int32_t, xar_subdoc_prop_get, (xar_subdoc_t d,const char *key,const char **value), (d,key,value))
FORWARD(xar_subdoc_t, xar_subdoc_new, (xar_t x, const char *name), (x, name))
FORWARD(int32_t, xar_subdoc_prop_set, (xar_subdoc_t d, const char *key, const char *value), (d, key, value))
