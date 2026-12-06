/* SPDX-License-Identifier: MIT -- authored Darwin ABI adapters, no external implementation. */
#include <net/if.h>
#include <netinet/in.h>
#include <arpa/inet.h>
#include <netdb.h>
extern struct if_nameindex *mine_host_if_nameindex(void);
extern void mine_host_if_freenameindex(struct if_nameindex *);
extern unsigned int mine_host_if_nametoindex(const char *);
extern char *mine_host_if_indextoname(unsigned int, char *);
extern int mine_host_inet_pton(int, const char *, void *);
extern in_addr_t mine_host_inet_addr(const char *);
extern int mine_host_inet_aton(const char *, struct in_addr *);
struct if_nameindex *if_nameindex(void) {return mine_host_if_nameindex();}
void if_freenameindex(struct if_nameindex *p) {mine_host_if_freenameindex(p);}
unsigned int if_nametoindex(const char *name) {return mine_host_if_nametoindex(name);}
char *if_indextoname(unsigned int index, char *name) {
    return mine_host_if_indextoname(index, name);
}
int inet_pton(int family,const char *text,void *address) {return mine_host_inet_pton(family,text,address);}
in_addr_t inet_addr(const char *text) {return mine_host_inet_addr(text);}
int inet_aton(const char *text, struct in_addr *address) { return mine_host_inet_aton(text, address); }
const struct in6_addr in6addr_any = IN6ADDR_ANY_INIT;
const struct in6_addr in6addr_loopback = IN6ADDR_LOOPBACK_INIT;
char *inet_ntoa(struct in_addr address) {
    static __thread char text[INET_ADDRSTRLEN];
    return inet_ntop(AF_INET, &address, text, sizeof(text)) ? text : NULL;
}

/* h_errno is a legacy data symbol in the Darwin ABI. The returned records
 * and their backing strings use independent storage per caller thread. */
int h_errno;
extern struct hostent *mine_host_lookup_host(const char *, const void *, socklen_t, int, int *);
extern struct protoent *mine_host_lookup_protocol(const char *, int);
static struct hostent *lookupHost(const char *name, const void *address, socklen_t length, int family) {
    int error = 0;
    struct hostent *record = mine_host_lookup_host(name, address, length, family, &error);
    __atomic_store_n(&h_errno, error, __ATOMIC_RELAXED);
    return record;
}
struct hostent *gethostbyname2(const char *name, int family) {
    return lookupHost(name, NULL, 0, family);
}
struct hostent *gethostbyname(const char *name) { return gethostbyname2(name, AF_INET); }
struct hostent *gethostbyaddr(const void *address, socklen_t length, int family) {
    return lookupHost(NULL, address, length, family);
}
struct protoent *getprotobyname(const char *name) {
    return name ? mine_host_lookup_protocol(name, 0) : NULL;
}
struct protoent *getprotobynumber(int number) { return mine_host_lookup_protocol(NULL, number); }
