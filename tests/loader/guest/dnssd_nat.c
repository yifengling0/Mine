/* SPDX-License-Identifier: MIT */
#include <arpa/inet.h>
#include <dns_sd.h>
#include <net/if.h>
#include <poll.h>
#include <stdio.h>

#define CHECK(value) do { if (!(value)) { fprintf(stderr, "NAT assertion failed at line %d\n", __LINE__); return 1; } } while (0)

struct Result {
    unsigned calls;
    uint32_t interface, address, lifetime;
    DNSServiceErrorType error;
    DNSServiceProtocol protocol;
    uint16_t internal, external;
};

static void record(DNSServiceRef reference, DNSServiceFlags flags, uint32_t interface,
    DNSServiceErrorType error, uint32_t address, DNSServiceProtocol protocol,
    uint16_t internal, uint16_t external, uint32_t lifetime, void *context) {
    (void)reference;
    (void)flags;
    struct Result *result = context;
    *result = (struct Result){result->calls + 1, interface, address, lifetime,
        error, protocol, ntohs(internal), ntohs(external)};
}

static int receive(DNSServiceRef reference) {
    struct pollfd descriptor = {DNSServiceRefSockFD(reference), POLLIN, 0};
    return poll(&descriptor, 1, 4000) == 1 && (descriptor.revents & POLLIN) &&
           DNSServiceProcessResult(reference) == kDNSServiceErr_NoError;
}

int main(void) {
    DNSServiceRef reference = (void *)1;
    struct Result result = {0};
    CHECK(DNSServiceNATPortMappingCreate(&reference, 1, 0, 0, 0, 0, 0, record, &result) ==
          kDNSServiceErr_BadFlags && !reference);
    CHECK(DNSServiceNATPortMappingCreate(&reference, 0, 0, kDNSServiceProtocol_TCP, 0, 0, 0,
          record, &result) == kDNSServiceErr_BadParam && !reference);
    uint32_t interface = if_nametoindex("lo");
    CHECK(interface);
    CHECK(DNSServiceNATPortMappingCreate(&reference, 0, interface, 0, 0, 0, 0, record, &result) == 0);
    CHECK(receive(reference));
    CHECK(result.calls == 1 && result.interface == interface && result.error == kDNSServiceErr_DoubleNAT &&
          result.address == htonl(0x64400002) && !result.protocol && !result.internal && !result.external);
    DNSServiceRefDeallocate(reference);

    result = (struct Result){0};
    CHECK(DNSServiceNATPortMappingCreate(&reference, 0, 0,
          kDNSServiceProtocol_TCP | kDNSServiceProtocol_UDP, htons(4567), htons(4568), 12,
          record, &result) == 0);
    CHECK(receive(reference) && result.calls == 1 && result.error == kDNSServiceErr_DoubleNAT &&
          result.protocol == kDNSServiceProtocol_UDP && result.internal == 4567 &&
          result.external == 4569 && result.lifetime == 2);
    CHECK(receive(reference) && result.calls == 2 && result.protocol == kDNSServiceProtocol_TCP &&
          result.internal == 4567 && result.external == 4570 && result.lifetime == 2);
    CHECK(receive(reference) && result.calls == 3 && result.protocol == kDNSServiceProtocol_UDP &&
          result.external == 4569);
    DNSServiceRefDeallocate(reference);
    puts("DNS-SD NAT-PMP address, both protocols, renewal and release passed");
    return 0;
}
