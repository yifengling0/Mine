// SPDX-License-Identifier: MIT
#include "../bridge/allocation.hpp"
#include <xar.h>
namespace mine {
namespace {
char *path(xar_file_t file) {
    return static_cast<char *>(adopt_guest_allocation(xar_get_path(file)));
}
} // namespace
uintptr_t xar_symbol(const std::string &symbol) {
#define XAR_BRIDGE(name, fn)                                                                       \
    if (symbol == "_mine_host_" #name)                                                             \
    return reinterpret_cast<uintptr_t>(&fn)
    XAR_BRIDGE(xar_open, xar_open);
    XAR_BRIDGE(xar_close, xar_close);
    XAR_BRIDGE(xar_iter_new, xar_iter_new);
    XAR_BRIDGE(xar_iter_free, xar_iter_free);
    XAR_BRIDGE(xar_file_first, xar_file_first);
    XAR_BRIDGE(xar_file_next, xar_file_next);
    XAR_BRIDGE(xar_add_frombuffer, xar_add_frombuffer);
    XAR_BRIDGE(xar_add_frompath, xar_add_frompath);
    XAR_BRIDGE(xar_opt_set, xar_opt_set);
    XAR_BRIDGE(xar_get_path, path);
    XAR_BRIDGE(xar_prop_get, xar_prop_get);
    XAR_BRIDGE(xar_prop_set, xar_prop_set);
    XAR_BRIDGE(xar_extract_tofile, xar_extract_tofile);
    XAR_BRIDGE(xar_subdoc_first, xar_subdoc_first);
    XAR_BRIDGE(xar_subdoc_next, xar_subdoc_next);
    XAR_BRIDGE(xar_subdoc_name, xar_subdoc_name);
    XAR_BRIDGE(xar_subdoc_prop_get, xar_subdoc_prop_get);
    XAR_BRIDGE(xar_subdoc_new, xar_subdoc_new);
    XAR_BRIDGE(xar_subdoc_prop_set, xar_subdoc_prop_set);
#undef XAR_BRIDGE
    return 0;
}
} // namespace mine
