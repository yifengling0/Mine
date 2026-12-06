/* SPDX-License-Identifier: MIT -- DNS-SD connection and IPv4 NAT mapping ABI. */
#pragma once
#include <stdint.h>
#ifdef __cplusplus
extern "C" {
#endif
typedef struct _DNSServiceRef_t *DNSServiceRef;
typedef uint32_t DNSServiceFlags, DNSServiceProtocol;
typedef int32_t DNSServiceErrorType;
enum {
    kDNSServiceProtocol_UDP = 0x10,
    kDNSServiceProtocol_TCP = 0x20,
};
enum {
    kDNSServiceErr_NoError = 0,
    kDNSServiceErr_Unknown = -65537,
    kDNSServiceErr_NoMemory = -65539,
    kDNSServiceErr_BadParam = -65540,
    kDNSServiceErr_BadFlags = -65543,
    kDNSServiceErr_NoSuchKey = -65547,
    kDNSServiceErr_BadInterfaceIndex = -65552,
    kDNSServiceErr_NATTraversal = -65557,
    kDNSServiceErr_DoubleNAT = -65558,
    kDNSServiceErr_ServiceNotRunning = -65563,
    kDNSServiceErr_NATPortMappingUnsupported = -65564,
    kDNSServiceErr_NATPortMappingDisabled = -65565,
    kDNSServiceErr_NoRouter = -65566,
    kDNSServiceErr_DefunctConnection = -65569,
};
typedef void (*DNSServiceNATPortMappingReply)(DNSServiceRef, DNSServiceFlags, uint32_t,
    DNSServiceErrorType, uint32_t, DNSServiceProtocol, uint16_t, uint16_t, uint32_t, void *);
DNSServiceErrorType DNSServiceNATPortMappingCreate(DNSServiceRef *, DNSServiceFlags, uint32_t,
    DNSServiceProtocol, uint16_t, uint16_t, uint32_t, DNSServiceNATPortMappingReply, void *);
int DNSServiceRefSockFD(DNSServiceRef);
DNSServiceErrorType DNSServiceProcessResult(DNSServiceRef);
void DNSServiceRefDeallocate(DNSServiceRef);
#ifdef __cplusplus
}
#endif
