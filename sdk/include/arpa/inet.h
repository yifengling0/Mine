/* SPDX-License-Identifier: MIT */
#pragma once
#include <stddef.h>
#include <netinet/in.h>
#define INET_ADDRSTRLEN 16
#define INET6_ADDRSTRLEN 46
#define INADDR_ANY ((in_addr_t)0U)
#define INADDR_LOOPBACK ((in_addr_t)0x7f000001U)
#define PF_UNSPEC AF_UNSPEC
#define PF_INET AF_INET
#define PF_INET6 AF_INET6
#define IN6_IS_ADDR_LINKLOCAL(a) ((a)->s6_addr[0]==0xfe && ((a)->s6_addr[1]&0xc0)==0x80)
static inline uint16_t htons(uint16_t value) { return __BYTE_ORDER__==__ORDER_LITTLE_ENDIAN__?__builtin_bswap16(value):value; }
static inline uint16_t ntohs(uint16_t value) { return htons(value); }
static inline uint32_t htonl(uint32_t value) { return __BYTE_ORDER__==__ORDER_LITTLE_ENDIAN__?__builtin_bswap32(value):value; }
static inline uint32_t ntohl(uint32_t value) { return htonl(value); }

#ifdef __cplusplus
extern "C" {
#endif
int inet_pton(int, const char *, void *);
int inet_net_pton(int, const char *, void *, size_t);
in_addr_t inet_addr(const char *);
int inet_aton(const char *, struct in_addr *);
char *inet_ntoa(struct in_addr);
const char *inet_ntop(int family,const void *address,char *buffer,socklen_t size);
char *inet_net_ntop(int, const void *, int, char *, size_t);
#ifdef __cplusplus
}
#endif
