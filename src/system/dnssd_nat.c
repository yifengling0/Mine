/* SPDX-License-Identifier: MIT */
#include <dns_sd.h>
#include <arpa/inet.h>
#include <errno.h>
#include <fcntl.h>
#include <limits.h>
#include <net/if.h>
#include <netinet/in.h>
#include <poll.h>
#include <pthread.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <unistd.h>

#ifndef timercmp
#define timercmp(a, b, op) ((a)->tv_sec == (b)->tv_sec ? (a)->tv_usec op (b)->tv_usec : (a)->tv_sec op (b)->tv_sec)
#endif
static int getdefaultgateway(in_addr_t *);
#include "../../third_party/libnatpmp/natpmp.c"

struct NATResult {
    DNSServiceErrorType error;
    uint32_t interface, address, lifetime;
    DNSServiceProtocol protocol;
    uint16_t port;
};

struct _DNSServiceRef_t {
    int control[2], results[2];
    pthread_t worker;
    uint32_t interface, lifetime;
    DNSServiceProtocol protocol;
    uint16_t internalPort, externalPort;
    DNSServiceNATPortMappingReply callback;
    void *context;
};

static int default_gateway(uint32_t requested, uint32_t *interface, in_addr_t *address) {
#ifdef MINE_TEST_NAT_LOOPBACK
    *interface = requested ? requested : if_nametoindex("lo");
    *address = htonl(0x7f000001);
    return 0;
#else
    FILE *routes = fopen("/proc/net/route", "r");
    if (!routes) return -1;
    char line[256], name[IFNAMSIZ];
    unsigned best = UINT_MAX;
    int found = 0;
    while (fgets(line, sizeof(line), routes)) {
        unsigned long destination, gateway, mask;
        unsigned flags, metric;
        if (sscanf(line, "%15s %lx %lx %x %*u %*u %u %lx", name, &destination,
                   &gateway, &flags, &metric, &mask) != 6 ||
            destination || mask || !gateway || gateway > UINT32_MAX ||
            (flags & 3) != 3 || (found && metric >= best)) continue;
        unsigned index = if_nametoindex(name);
        if (!index || (requested && requested != index)) continue;
        found = 1;
        best = metric;
        *address = (in_addr_t)gateway;
        *interface = index;
    }
    fclose(routes);
    return found ? 0 : -1;
#endif
}

static int getdefaultgateway(in_addr_t *address) {
    uint32_t interface;
    return default_gateway(0, &interface, address);
}

static int wait_for_result(DNSServiceRef reference, natpmp_t *client, natpmpresp_t *reply) {
    struct pollfd pollfds[] = {{reference->control[0], POLLIN, 0}, {client->s, POLLIN, 0}};
    for (;;) {
        struct timeval time;
        if (getnatpmprequesttimeout(client, &time) < 0) return NATPMP_ERR_NETWORKFAILURE;
        int milliseconds = (int)(time.tv_sec * 1000 + (time.tv_usec + 999) / 1000);
        int ready = poll(pollfds, 2, milliseconds);
        if (ready < 0 && errno == EINTR) continue;
        if (ready < 0 || pollfds[0].revents) return NATPMP_ERR_NETWORKFAILURE;
        int status = readnatpmpresponseorretry(client, reply);
        if (status != NATPMP_TRYAGAIN) return status;
    }
}

static DNSServiceErrorType mapping_error(int status) {
    switch (status) {
    case 0: return kDNSServiceErr_NoError;
    case NATPMP_ERR_NOGATEWAYSUPPORT:
    case NATPMP_ERR_UNSUPPORTEDVERSION:
    case NATPMP_ERR_UNSUPPORTEDOPCODE: return kDNSServiceErr_NATPortMappingUnsupported;
    case NATPMP_ERR_NOTAUTHORIZED: return kDNSServiceErr_NATPortMappingDisabled;
    default: return kDNSServiceErr_NATTraversal;
    }
}

static void publish_result(DNSServiceRef reference, const struct NATResult *result) {
    (void)send(reference->results[1], result, sizeof(*result), MSG_DONTWAIT);
}

static void *mapping_worker(void *opaque) {
    DNSServiceRef reference = opaque;
    natpmp_t client;
    struct NATResult destination = {0};
    uint16_t ports[2] = {0, 0};
    unsigned requestedPorts = 0;
    const DNSServiceProtocol protocols[] = {kDNSServiceProtocol_UDP, kDNSServiceProtocol_TCP};
    in_addr_t gateway;
    if (default_gateway(reference->interface, &destination.interface, &gateway)) {
        destination.error = kDNSServiceErr_NoRouter;
        publish_result(reference, &destination);
        return NULL;
    }
    int status = initnatpmp(&client, 1, gateway);
    if (status < 0) {
        if (client.s >= 0) closenatpmp(&client);
        destination.error = mapping_error(status);
        publish_result(reference, &destination);
        return NULL;
    }
    fcntl(client.s, F_SETFD, FD_CLOEXEC);
    struct pollfd control = {reference->control[0], POLLIN, 0};
    int cancelled = 0;
    for (;;) {
        natpmpresp_t reply;
        status = sendpublicaddressrequest(&client);
        if (status >= 0) status = wait_for_result(reference, &client, &reply);
        if (poll(&control, 1, 0) > 0) break;
        if (status < 0) {
            destination.error = mapping_error(status);
            publish_result(reference, &destination);
            break;
        }
        destination.address = reply.pnu.publicaddress.addr.s_addr;
        uint32_t external = ntohl(destination.address);
        destination.error = ((external >> 24) == 10 || (external >> 20) == 0xac1 ||
            (external >> 16) == 0xc0a8 || (external >> 22) == 0x191) ?
            kDNSServiceErr_DoubleNAT : kDNSServiceErr_NoError;
        if (!reference->protocol) {
            publish_result(reference, &destination);
            if (poll(&control, 1, 30000) != 0) break;
            continue;
        }
        uint32_t renew_after = UINT_MAX;
        for (unsigned i = 0; i < 2; i++) {
            if (!(reference->protocol & protocols[i])) continue;
            struct NATResult result = destination;
            result.protocol = protocols[i];
            uint16_t requested = ports[i] ? ports[i] : reference->externalPort;
            status = sendnewportmappingrequest(&client, (int)i + 1, reference->internalPort,
                                               requested, reference->lifetime);
            if (status >= 0) {
                requestedPorts |= 1u << i;
                status = wait_for_result(reference, &client, &reply);
            }
            if (poll(&control, 1, 0) > 0) {
                cancelled = 1;
                break;
            }
            if (!status && reply.pnu.newportmapping.lifetime && reply.pnu.newportmapping.mappedpublicport) {
                result.port = ports[i] = reply.pnu.newportmapping.mappedpublicport;
                result.lifetime = reply.pnu.newportmapping.lifetime;
                uint32_t half = result.lifetime > 1 ? result.lifetime / 2 : 1;
                if (half < renew_after) renew_after = half;
            } else {
                result.error = status ? mapping_error(status) : kDNSServiceErr_NATTraversal;
            }
            publish_result(reference, &result);
        }
        if (cancelled || renew_after == UINT_MAX) break;
        int delay = renew_after > INT_MAX / 1000 ? INT_MAX : (int)(renew_after * 1000);
        int ready;
        do { ready = poll(&control, 1, delay); } while (ready < 0 && errno == EINTR);
        if (ready != 0) break;
    }
    for (unsigned i = 0; i < 2; i++) {
        if (requestedPorts & (1u << i))
            sendnewportmappingrequest(&client, (int)i + 1, reference->internalPort, 0, 0);
    }
    closenatpmp(&client);
    return NULL;
}

static void close_pair(int pair[2]) {
    if (pair[0] >= 0) close(pair[0]);
    if (pair[1] >= 0) close(pair[1]);
}

DNSServiceErrorType DNSServiceNATPortMappingCreate(DNSServiceRef *out, DNSServiceFlags flags,
    uint32_t interface, DNSServiceProtocol protocol, uint16_t internalPort, uint16_t externalPort,
    uint32_t lifetime, DNSServiceNATPortMappingReply callback, void *context) {
    if (!out) return kDNSServiceErr_BadParam;
    *out = NULL;
    if (flags) return kDNSServiceErr_BadFlags;
    if (!callback || (protocol & ~(kDNSServiceProtocol_TCP | kDNSServiceProtocol_UDP)) ||
        (protocol ? !internalPort : (internalPort || externalPort || lifetime))) return kDNSServiceErr_BadParam;
    char name[IFNAMSIZ];
    if (interface && !if_indextoname(interface, name)) return kDNSServiceErr_BadInterfaceIndex;
    DNSServiceRef reference = calloc(1, sizeof(*reference));
    if (!reference) return kDNSServiceErr_NoMemory;
    reference->interface = interface;
    reference->protocol = protocol;
    reference->lifetime = lifetime ? lifetime : 7200;
    reference->internalPort = ntohs(internalPort);
    reference->externalPort = ntohs(externalPort);
    reference->callback = callback;
    reference->context = context;
    reference->control[0] = reference->control[1] = -1;
    reference->results[0] = reference->results[1] = -1;
    if (pipe(reference->control) || socketpair(AF_UNIX, SOCK_DGRAM, 0, reference->results)) goto failure;
    for (unsigned i = 0; i < 2; i++) {
        if (fcntl(reference->control[i], F_SETFD, FD_CLOEXEC) ||
            fcntl(reference->results[i], F_SETFD, FD_CLOEXEC)) goto failure;
    }
    if (pthread_create(&reference->worker, NULL, mapping_worker, reference)) goto failure;
    *out = reference;
    return kDNSServiceErr_NoError;
failure:
    close_pair(reference->results);
    close_pair(reference->control);
    free(reference);
    return kDNSServiceErr_Unknown;
}

int DNSServiceRefSockFD(DNSServiceRef reference) { return reference ? reference->results[0] : -1; }

DNSServiceErrorType DNSServiceProcessResult(DNSServiceRef reference) {
    if (!reference) return kDNSServiceErr_BadParam;
    struct NATResult result;
    ssize_t received;
    do { received = recv(reference->results[0], &result, sizeof(result), 0); }
    while (received < 0 && errno == EINTR);
    if (received != sizeof(result)) return kDNSServiceErr_DefunctConnection;
    reference->callback(reference, 0, result.interface, result.error, result.address, result.protocol,
        htons(reference->internalPort), htons(result.port), result.lifetime, reference->context);
    return kDNSServiceErr_NoError;
}

void DNSServiceRefDeallocate(DNSServiceRef reference) {
    if (!reference) return;
    close(reference->control[1]);
    pthread_join(reference->worker, NULL);
    close(reference->control[0]);
    close_pair(reference->results);
    free(reference);
}
