/* SPDX-License-Identifier: MIT -- typed ARM64 socket bridge; guest-owned lists. */
#include <arpa/inet.h>
#include <errno.h>
#include <ifaddrs.h>
#include <netdb.h>
#include <net/if.h>
#include <poll.h>
#include <pthread.h>
#include <stddef.h>
#include <stdlib.h>
#include <string.h>
#include <sys/socket.h>
#include <sys/uio.h>
_Static_assert(sizeof(struct addrinfo)==48&&offsetof(struct addrinfo,ai_addr)==32,"Darwin addrinfo pointers");
_Static_assert(sizeof(struct sockaddr_storage)==128&&sizeof(socklen_t)==4,"Darwin socket address ABI");
_Static_assert(sizeof(struct iovec)==16 && offsetof(struct iovec,iov_len)==8, "Darwin LP64 iovec");
_Static_assert(sizeof(struct msghdr)==48 && offsetof(struct msghdr,msg_namelen)==8 &&
               offsetof(struct msghdr,msg_iov)==16 && offsetof(struct msghdr,msg_iovlen)==24 &&
               offsetof(struct msghdr,msg_control)==32 && offsetof(struct msghdr,msg_controllen)==40 &&
               offsetof(struct msghdr,msg_flags)==44, "Darwin LP64 msghdr");
_Static_assert(sizeof(nfds_t)==4 && sizeof(struct pollfd)==8 &&
               offsetof(struct pollfd,events)==4 && offsetof(struct pollfd,revents)==6, "Darwin pollfd");

extern int mine_host_arm64_socket(int,int,int);
extern int mine_host_arm64_poll(struct pollfd *,nfds_t,int);
extern ssize_t mine_host_arm64_readv(int,const struct iovec *,int);
extern ssize_t mine_host_arm64_writev(int,const struct iovec *,int);
extern unsigned int mine_host_arm64_if_nametoindex(const char *);
extern char *mine_host_arm64_if_indextoname(unsigned int, char *);
extern in_addr_t mine_host_arm64_inet_addr(const char *);
extern int mine_host_arm64_inet_aton(const char *, struct in_addr *);
char *if_indextoname(unsigned int index, char *name) { return mine_host_arm64_if_indextoname(index, name); }
in_addr_t inet_addr(const char *text) { return mine_host_arm64_inet_addr(text); }
extern int mine_host_arm64_socketpair(int,int,int,int[2]);
extern int mine_host_arm64_bind(int,const struct sockaddr *,socklen_t);
extern int mine_host_arm64_connect(int,const struct sockaddr *,socklen_t);
extern int mine_host_arm64_accept(int,struct sockaddr *,socklen_t *);
extern int mine_host_arm64_listen(int,int);
extern int mine_host_arm64_shutdown(int,int);
extern int mine_host_arm64_getsockname(int,struct sockaddr *,socklen_t *);
extern int mine_host_arm64_getpeername(int,struct sockaddr *,socklen_t *);
extern ssize_t mine_host_arm64_sendmsg(int,const struct msghdr *,int);
extern ssize_t mine_host_arm64_recvmsg(int,struct msghdr *,int);
extern ssize_t mine_host_arm64_sendto(int,const void *,size_t,int,const struct sockaddr *,socklen_t);
extern ssize_t mine_host_arm64_recvfrom(int,void *,size_t,int,struct sockaddr *,socklen_t *);
extern int mine_host_arm64_setsockopt(int,int,int,const void *,socklen_t);
extern int mine_host_arm64_getaddrinfo(const char *,const char *,const struct addrinfo *,struct addrinfo **);
extern const char *mine_host_arm64_gai_strerror(int);
extern int mine_host_arm64_getnameinfo(const struct sockaddr *,socklen_t,char *,socklen_t,char *,socklen_t,int);
extern int mine_host_arm64_inet_pton(int,const char *,void *);
extern const char *mine_host_arm64_inet_ntop(int,const void *,char *,socklen_t);

int socket(int f,int t,int p){return mine_host_arm64_socket(f,t,p);}
int poll(struct pollfd *fds,nfds_t count,int timeout) {
    pthread_testcancel();
    int result=mine_host_arm64_poll(fds,count,timeout);
    pthread_testcancel();
    return result;
}
ssize_t readv(int fd,const struct iovec *vectors,int count){return mine_host_arm64_readv(fd,vectors,count);}
ssize_t writev(int fd,const struct iovec *vectors,int count){return mine_host_arm64_writev(fd,vectors,count);}
unsigned int if_nametoindex(const char *name){return mine_host_arm64_if_nametoindex(name);}
int socketpair(int f,int t,int p,int out[2]){return mine_host_arm64_socketpair(f,t,p,out);}
int bind(int fd,const struct sockaddr *p,socklen_t n){return mine_host_arm64_bind(fd,p,n);}
int connect(int fd,const struct sockaddr *p,socklen_t n){return mine_host_arm64_connect(fd,p,n);}
int accept(int fd,struct sockaddr *p,socklen_t *n){return mine_host_arm64_accept(fd,p,n);}
int listen(int fd,int n){return mine_host_arm64_listen(fd,n);}
int shutdown(int fd,int how){return mine_host_arm64_shutdown(fd,how);}
int getsockname(int fd,struct sockaddr *p,socklen_t *n){return mine_host_arm64_getsockname(fd,p,n);}
int getpeername(int fd,struct sockaddr *p,socklen_t *n){return mine_host_arm64_getpeername(fd,p,n);}
ssize_t sendmsg(int fd,const struct msghdr *message,int flags){return mine_host_arm64_sendmsg(fd,message,flags);}
ssize_t recvmsg(int fd,struct msghdr *message,int flags){return mine_host_arm64_recvmsg(fd,message,flags);}
ssize_t sendto(int fd,const void *p,size_t n,int f,const struct sockaddr *a,socklen_t z){return mine_host_arm64_sendto(fd,p,n,f,a,z);}
ssize_t recvfrom(int fd,void *p,size_t n,int f,struct sockaddr *a,socklen_t *z){return mine_host_arm64_recvfrom(fd,p,n,f,a,z);}
ssize_t send(int fd,const void *p,size_t n,int f){return sendto(fd,p,n,f,NULL,0);}
ssize_t recv(int fd,void *p,size_t n,int f){return recvfrom(fd,p,n,f,NULL,NULL);}
int setsockopt(int fd,int l,int o,const void *p,socklen_t n){return mine_host_arm64_setsockopt(fd,l,o,p,n);}
int getaddrinfo(const char *h,const char *s,const struct addrinfo *p,struct addrinfo **out){return mine_host_arm64_getaddrinfo(h,s,p,out);}
void freeaddrinfo(struct addrinfo *p){
    while(p){struct addrinfo *next=p->ai_next;free(p->ai_canonname);free(p->ai_addr);free(p);p=next;}
}
const char *gai_strerror(int e){return mine_host_arm64_gai_strerror(e);}
int getnameinfo(const struct sockaddr *a,socklen_t n,char *h,socklen_t z,char *s,socklen_t w,int f){return mine_host_arm64_getnameinfo(a,n,h,z,s,w,f);}
int inet_pton(int f,const char *s,void *p){return mine_host_arm64_inet_pton(f,s,p);}
const char *inet_ntop(int f,const void *p,char *s,socklen_t n){return mine_host_arm64_inet_ntop(f,p,s,n);}
int inet_aton(const char *text, struct in_addr *address) { return mine_host_arm64_inet_aton(text, address); }
char *inet_ntoa(struct in_addr address) {
    static __thread char text[INET_ADDRSTRLEN];
    return inet_ntop(AF_INET, &address, text, sizeof(text)) ? text : NULL;
}
const struct in6_addr in6addr_any=IN6ADDR_ANY_INIT;
const struct in6_addr in6addr_loopback=IN6ADDR_LOOPBACK_INIT;

// Reuse the existing normalized snapshots and guest-allocation list builder.
// Host handles are never exposed as ifaddrs pointers, and no host node/string
// address is returned to the translated guest.
#define mine_host_ifaddrs_create mine_host_arm64_ifaddrs_create
#define mine_host_ifaddrs_copy mine_host_arm64_ifaddrs_copy
#define mine_host_ifaddrs_release mine_host_arm64_ifaddrs_release
#define mine_host_ifaddrs_live_snapshots mine_host_arm64_ifaddrs_live_snapshots
#include "../system/ifaddrs.c"

void if_freenameindex(struct if_nameindex *entries) {
    if (!entries) return;
    for (struct if_nameindex *entry = entries; entry->if_index; ++entry)
        free(entry->if_name);
    free(entries);
}

struct if_nameindex *if_nameindex(void) {
    struct ifaddrs *addresses;
    if (getifaddrs(&addresses)) return NULL;
    size_t count = 0;
    for (const struct ifaddrs *address = addresses; address; address = address->ifa_next)
        ++count;
    struct if_nameindex *entries = calloc(count + 1, sizeof(*entries));
    if (!entries) {
        freeifaddrs(addresses);
        return NULL;
    }
    size_t used = 0;
    for (const struct ifaddrs *address = addresses; address; address = address->ifa_next) {
        unsigned int index = if_nametoindex(address->ifa_name);
        if (!index) continue;
        size_t position = 0;
        while (position < used && entries[position].if_index != index) ++position;
        if (position < used) continue;
        entries[used].if_name = strdup(address->ifa_name);
        if (!entries[used].if_name) {
            if_freenameindex(entries);
            freeifaddrs(addresses);
            return NULL;
        }
        entries[used++].if_index = index;
    }
    freeifaddrs(addresses);
    return entries;
}

#include <stdlib.h>
#include <string.h>
int h_errno;
static __thread struct hostent hostRecord;
static __thread char *hostCanonical,**hostAddresses;
static __thread char *hostAliases[1];
static int hostLookupError(int error) {
    switch (error) {
    case EAI_AGAIN: return TRY_AGAIN;
    case EAI_NONAME: return HOST_NOT_FOUND;
    case EAI_NODATA: return NO_DATA;
    default: return NO_RECOVERY;
    }
}
static void clearHost(void) {
    if(hostAddresses){for(char **ip=hostAddresses;*ip;ip++)free(*ip);free(hostAddresses);hostAddresses=NULL;}
    free(hostCanonical);hostCanonical=NULL;
}
struct hostent *gethostbyname2(const char *name,int family){
    if(!name || (family!=AF_INET && family!=AF_INET6)){h_errno=NO_RECOVERY;return NULL;}
    struct addrinfo hints={.ai_flags=AI_CANONNAME,.ai_family=family,.ai_socktype=SOCK_STREAM},*entries=NULL;
    int error=getaddrinfo(name,NULL,&hints,&entries);
    if(error){h_errno=hostLookupError(error);return NULL;}
    size_t count=0,used=0,bytes=family==AF_INET?4u:16u;
    for(struct addrinfo *it=entries;it;it=it->ai_next)if(it->ai_family==family)count++;
    clearHost();hostAddresses=calloc(count+1,sizeof(char *));
    hostCanonical=strdup(entries && entries->ai_canonname?entries->ai_canonname:name);
    if(hostAddresses && hostCanonical)for(struct addrinfo *it=entries;it;it=it->ai_next){
        if(it->ai_family!=family||!it->ai_addr)continue;
        const void *ip=family==AF_INET?(const void *)&((struct sockaddr_in *)it->ai_addr)->sin_addr:
                                      (const void *)&((struct sockaddr_in6 *)it->ai_addr)->sin6_addr;
        size_t i=0;while(i<used&&memcmp(hostAddresses[i],ip,bytes))i++;
        if(i!=used)continue;
        char *copy=malloc(bytes);if(!copy){clearHost();break;}
        memcpy(copy,ip,bytes);hostAddresses[used++]=copy;
    }
    freeaddrinfo(entries);
    if(!used||!hostCanonical||!hostAddresses){clearHost();h_errno=NO_DATA;return NULL;}
    hostRecord=(struct hostent){hostCanonical,hostAliases,family,(int)bytes,hostAddresses};h_errno=0;return &hostRecord;
}
struct hostent *gethostbyname(const char *name){return gethostbyname2(name,AF_INET);}

struct hostent *gethostbyaddr(const void *address, socklen_t length, int family)
{
    struct sockaddr_in ipv4 = {.sin_len = sizeof(ipv4), .sin_family = AF_INET};
    struct sockaddr_in6 ipv6 = {.sin6_len = sizeof(ipv6), .sin6_family = AF_INET6};
    const struct sockaddr *socketAddress;
    socklen_t socketLength;
    if (address && family == AF_INET && length == sizeof(ipv4.sin_addr)) {
        memcpy(&ipv4.sin_addr, address, length);
        socketAddress = (const struct sockaddr *)&ipv4;
        socketLength = sizeof(ipv4);
    } else if (address && family == AF_INET6 && length == sizeof(ipv6.sin6_addr)) {
        memcpy(&ipv6.sin6_addr, address, length);
        socketAddress = (const struct sockaddr *)&ipv6;
        socketLength = sizeof(ipv6);
    } else {
        h_errno = NO_RECOVERY;
        return NULL;
    }
    char canonical[1025];
    int error = getnameinfo(socketAddress, socketLength, canonical, sizeof(canonical), NULL, 0,
                            NI_NAMEREQD);
    if (error) {
        h_errno = hostLookupError(error);
        return NULL;
    }
    char *ip = malloc(length);
    char **addresses = calloc(2, sizeof(char *));
    char *name = strdup(canonical);
    if (!ip || !addresses || !name) {
        free(ip);
        free(addresses);
        free(name);
        h_errno = NO_RECOVERY;
        return NULL;
    }
    memcpy(ip, address, length);
    addresses[0] = ip;
    clearHost();
    hostCanonical = name;
    hostAddresses = addresses;
    hostRecord = (struct hostent){name, hostAliases, family, (int)length, addresses};
    h_errno = 0;
    return &hostRecord;
}

extern int mine_host_arm64_lookup_protocol(const char *, int, struct protoent *, char *, size_t);
static struct protoent *lookupProtocol(const char *name, int number)
{
    static _Thread_local struct protoent entry;
    static _Thread_local char *buffer;
    static _Thread_local size_t capacity;
    for (;;) {
        int result = buffer ? mine_host_arm64_lookup_protocol(name, number, &entry, buffer, capacity) : -ERANGE;
        if (result != -ERANGE) {
            if (result < 0) errno = -result;
            return result == 1 ? &entry : NULL;
        }
        if (capacity > SIZE_MAX / 2) {
            errno = ENOMEM;
            return NULL;
        }
        size_t next = capacity ? capacity * 2 : 256;
        char *memory = realloc(buffer, next);
        if (!memory) return NULL;
        buffer = memory;
        capacity = next;
    }
}

struct protoent *getprotobyname(const char *name) {
    return name ? lookupProtocol(name, 0) : NULL;
}
struct protoent *getprotobynumber(int number) { return lookupProtocol(NULL, number); }
