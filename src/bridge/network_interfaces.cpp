// SPDX-License-Identifier: MIT -- authored POSIX interface/socket ABI bridge.
#include "../launcher/supervisor.hpp"
#include "allocation.hpp"
#include "sockets.hpp"
#include <arpa/inet.h>
#include <net/if.h>
#include <netdb.h>
#include <cerrno>
#include <cstddef>
#include <cstdint>
#include <cstring>
#include <string>
#include <cstdlib>
namespace mine {
extern thread_local int guest_errno;
namespace {
static_assert(sizeof(struct if_nameindex)==16 && offsetof(struct if_nameindex,if_name)==8);
void *names() {
    auto *result=::if_nameindex();
    if(!result)guest_errno=darwin_errno(errno);
    return result;
}
void freeNames(void *value) {::if_freenameindex(static_cast<struct if_nameindex *>(value));}
unsigned nameIndex(const char *name) {
    auto result=::if_nametoindex(name);
    if(!result)guest_errno=darwin_errno(errno);
    return result;
}
char *indexName(unsigned index, char *name) {
    if (!name) { guest_errno = darwin_errno(EFAULT); return nullptr; }
    char *result = ::if_indextoname(index, name);
    if (!result) guest_errno = darwin_errno(errno);
    return result;
}
// get*ent_r fills aliases and address lists inside the caller's buffer.
// A later lookup on this thread replaces them as in the legacy API.
struct ResolverBuffer {
    char *data = nullptr;
    size_t capacity = 0;
    ~ResolverBuffer() { std::free(data); }
    bool grow() {
        if (capacity > SIZE_MAX / 2) return false;
        size_t size = capacity ? capacity * 2 : 1024;
        void *next = std::realloc(data, size);
        if (!next) return false;
        data = static_cast<char *>(next);
        capacity = size;
        return true;
    }
};
hostent *lookupHost(const char *name, const void *address, uint32_t length, int family, int *error) {
    const int nativeFamily = family == 2 ? AF_INET : family == 30 ? AF_INET6 : AF_UNSPEC;
    if (nativeFamily == AF_UNSPEC || (!name && (!address || length != (family == 2 ? 4u : 16u)))) {
        *error = NO_RECOVERY;
        guest_errno = darwin_errno(nativeFamily == AF_UNSPEC ? EAFNOSUPPORT : EINVAL);
        return nullptr;
    }
    static_assert(sizeof(hostent) == 32 && offsetof(hostent, h_addrtype) == 16 &&
                  offsetof(hostent, h_addr_list) == 24);
    thread_local ResolverBuffer buffer;
    thread_local hostent entry;
    if (!buffer.data && !buffer.grow()) {
        *error = NETDB_INTERNAL;
        guest_errno = darwin_errno(ENOMEM);
        return nullptr;
    }
    int status;
    hostent *result = nullptr;
    do {
        if (name)
            status = ::gethostbyname2_r(name, nativeFamily, &entry, buffer.data, buffer.capacity, &result, error);
        else
            status = ::gethostbyaddr_r(address, length, nativeFamily, &entry, buffer.data, buffer.capacity, &result, error);
        if (status == ERANGE && !buffer.grow()) status = ENOMEM;
    } while (status == ERANGE);
    if (status || !result) {
        if (status) guest_errno = darwin_errno(status);
        if (!*error || status == ENOMEM) *error = status ? NETDB_INTERNAL : HOST_NOT_FOUND;
        return nullptr;
    }
    entry.h_addrtype = family;
    *error = 0;
    return &entry;
}
protoent *lookupProtocol(const char *name, int number) {
    static_assert(sizeof(protoent) == 24 && offsetof(protoent, p_proto) == 16);
    thread_local ResolverBuffer buffer;
    thread_local protoent entry;
    protoent *result = nullptr;
    if (!buffer.data && !buffer.grow()) { guest_errno = darwin_errno(ENOMEM); return nullptr; }
    int status;
    do {
        status = name ? ::getprotobyname_r(name, &entry, buffer.data, buffer.capacity, &result)
                      : ::getprotobynumber_r(number, &entry, buffer.data, buffer.capacity, &result);
        if (status == ERANGE && !buffer.grow()) status = ENOMEM;
    } while (status == ERANGE);
    if (status) guest_errno = darwin_errno(status);
    return status ? nullptr : result;
}
uint32_t legacyAddressFromText(const char *text) {
    // Preserve BSD numbers-and-dots (one to four parts, octal and hex), the
    // network-order result, and INADDR_NONE's broadcast/error ambiguity.
    return ::inet_addr(text);
}
int parseLegacyAddress(const char *text, void *output) {
    in_addr address {};
    if (!text || !::inet_aton(text, &address)) return 0;
    if (output) std::memcpy(output, &address.s_addr, sizeof(address.s_addr));
    return 1;
}
}
uintptr_t network_interfaces_symbol(const std::string &name) {
#define ENTRY(symbol,address) if(name=="_mine_host_" #symbol)return reinterpret_cast<uintptr_t>(address)
    ENTRY(if_nameindex,&names);
    ENTRY(if_freenameindex,&freeNames);
    ENTRY(if_nametoindex,&nameIndex);
    ENTRY(if_indextoname,&indexName);
    ENTRY(lookup_host,&lookupHost);
    ENTRY(lookup_protocol,&lookupProtocol);
    ENTRY(inet_pton,&guest_inet_pton);
    ENTRY(inet_addr,&legacyAddressFromText);
    ENTRY(inet_aton,&parseLegacyAddress);
#undef ENTRY
    return 0;
}
}
