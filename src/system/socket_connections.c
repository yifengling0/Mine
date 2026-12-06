/* SPDX-License-Identifier: MIT */
#include <errno.h>
#include <limits.h>
#include <netinet/in.h>
#include <pthread.h>
#include <sys/socket.h>

_Static_assert(sizeof(sa_endpoints_t) == 40, "Darwin connectx endpoint layout");

static int connectionError(int error) {
    errno = error;
    return -1;
}

static int validEndpoint(const struct sockaddr *address, socklen_t length) {
    if (length < 2 || length > sizeof(struct sockaddr_storage)) return EINVAL;
    switch (address->sa_family) {
    case AF_INET: return length >= sizeof(struct sockaddr_in) ? 0 : EINVAL;
    case AF_INET6: return length >= sizeof(struct sockaddr_in6) ? 0 : EINVAL;
    default: return EAFNOSUPPORT;
    }
}

int connectx(int fd, const sa_endpoints_t *endpoints, sae_associd_t association, unsigned int flags,
             const struct iovec *vectors, unsigned int count, size_t *length,
             sae_connid_t *connection) {
    pthread_testcancel();
    if (!endpoints || !endpoints->sae_dstaddr || association != SAE_ASSOCID_ANY ||
        (flags & ~(CONNECT_RESUME_ON_READ_WRITE | CONNECT_DATA_IDEMPOTENT | CONNECT_DATA_AUTHENTICATED)))
        return connectionError(EINVAL);
    if (vectors ? (!count || count > 1024 || !length) : count != 0)
        return connectionError(EINVAL);
    size_t total = 0;
    for (unsigned int i = 0; i < count; ++i) {
        if (vectors[i].iov_len > SSIZE_MAX - total) return connectionError(EINVAL);
        if (vectors[i].iov_len && !vectors[i].iov_base) return connectionError(EFAULT);
        total += vectors[i].iov_len;
    }
    int error = validEndpoint(endpoints->sae_dstaddr, endpoints->sae_dstaddrlen);
    if (!error && endpoints->sae_srcaddr)
        error = validEndpoint(endpoints->sae_srcaddr, endpoints->sae_srcaddrlen);
    if (error) return connectionError(error);

    // Late connect and TCP Fast Open need transport support on the guest socket.
    if (endpoints->sae_srcif || (!vectors && (flags & CONNECT_RESUME_ON_READ_WRITE)) ||
        (flags & (CONNECT_DATA_IDEMPOTENT | CONNECT_DATA_AUTHENTICATED)))
        return connectionError(EOPNOTSUPP);
    if (length) *length = 0;
    if (connection) *connection = SAE_CONNID_ANY;
    if (endpoints->sae_srcaddr && bind(fd, endpoints->sae_srcaddr, endpoints->sae_srcaddrlen))
        return -1;
    if (connect(fd, endpoints->sae_dstaddr, endpoints->sae_dstaddrlen)) return -1;
    if (vectors) {
        ssize_t written = writev(fd, vectors, (int)count);
        if (written < 0) return -1;
        *length = (size_t)written;
    }
    return 0;
}

int disconnectx(int fd, sae_associd_t association, sae_connid_t connection) {
    pthread_testcancel();
    if (association != SAE_ASSOCID_ANY || connection != SAE_CONNID_ANY)
        return connectionError(EINVAL);
    struct sockaddr_storage peer;
    socklen_t length = sizeof(peer);
    if (getpeername(fd, (struct sockaddr *)&peer, &length)) return -1;
    if (peer.ss_family != AF_INET && peer.ss_family != AF_INET6)
        return connectionError(EAFNOSUPPORT);
    struct sockaddr address = {.sa_len = sizeof(address), .sa_family = AF_UNSPEC};
    return connect(fd, &address, sizeof(address));
}
