/* SPDX-License-Identifier: MIT */

enum { mineReadDirection = 1, mineWriteDirection = 2 };

static int mineStreamConnect(NSString *host, uint16_t port) {
    char service[6];
    snprintf(service, sizeof(service), "%u", (unsigned)port);
    struct addrinfo hints = {.ai_family = AF_UNSPEC, .ai_socktype = SOCK_STREAM};
    struct addrinfo *addresses = NULL;
    int resolution = getaddrinfo(host.UTF8String, service, &hints, &addresses);
    if (resolution) {
        if (resolution != EAI_SYSTEM) errno = EHOSTUNREACH;
        return -1;
    }
    int failure = ECONNREFUSED;
    int connected = -1;
    for (const struct addrinfo *address = addresses; address; address = address->ai_next) {
        int fd = socket(address->ai_family, address->ai_socktype, address->ai_protocol);
        if (fd < 0) {
            failure = errno;
            continue;
        }
        if (fcntl(fd, F_SETFD, FD_CLOEXEC) < 0 || fcntl(fd, F_SETFL, O_NONBLOCK) < 0) {
            failure = errno;
            close(fd);
            continue;
        }
        failure = connect(fd, address->ai_addr, address->ai_addrlen) == 0 ? 0 : errno;
        if (failure == EINPROGRESS || failure == EINTR) {
            struct pollfd wait = {fd, POLLOUT, 0};
            int ready = poll(&wait, 1, 5000);
            if (ready > 0) {
                socklen_t length = sizeof(failure);
                if (getsockopt(fd, SOL_SOCKET, SO_ERROR, &failure, &length) < 0) failure = errno;
            } else {
                failure = ready == 0 ? ETIMEDOUT : errno;
            }
        }
        if (!failure && fcntl(fd, F_SETFL, 0) == 0) {
            connected = fd;
            break;
        }
        if (!failure) failure = errno;
        close(fd);
    }
    freeaddrinfo(addresses);
    if (connected < 0) errno = failure;
    return connected;
}

static int mineSOCKSTransfer(int fd, uint8_t *bytes, size_t size, BOOL writing) {
    size_t offset = 0;
    while (offset < size) {
        ssize_t amount = writing ? send(fd, bytes + offset, size - offset, MSG_NOSIGNAL)
                                 : recv(fd, bytes + offset, size - offset, 0);
        if (amount < 0 && errno == EINTR) continue;
        if (amount <= 0) return amount < 0 ? errno : ECONNRESET;
        offset += (size_t)amount;
    }
    return 0;
}

static int mineSOCKS5Connect(int fd, NSString *host, uint16_t port, NSDictionary *proxy) {
    NSString *username = proxy[NSStreamSOCKSProxyUserKey];
    NSString *password = proxy[NSStreamSOCKSProxyPasswordKey];
    uint8_t packet[513] = {5, 1, username ? 2 : 0};
    int error = mineSOCKSTransfer(fd, packet, 3, YES);
    if (!error) error = mineSOCKSTransfer(fd, packet, 2, NO);
    if (error) return error;
    if (packet[0] != 5 || packet[1] != (username ? 2 : 0)) return EACCES;
    if (username) {
        NSData *user = [username dataUsingEncoding:NSUTF8StringEncoding];
        NSData *secret = [password dataUsingEncoding:NSUTF8StringEncoding];
        packet[0] = 1;
        packet[1] = (uint8_t)user.length;
        memcpy(packet + 2, user.bytes, user.length);
        packet[2 + user.length] = (uint8_t)secret.length;
        memcpy(packet + 3 + user.length, secret.bytes, secret.length);
        error = mineSOCKSTransfer(fd, packet, 3 + user.length + secret.length, YES);
        if (!error) error = mineSOCKSTransfer(fd, packet, 2, NO);
        if (error) return error;
        if (packet[0] != 1 || packet[1] != 0) return EACCES;
    }

    packet[0] = 5;
    packet[1] = 1;
    packet[2] = 0;
    size_t end = 4;
    if (inet_pton(AF_INET, host.UTF8String, packet + end) == 1) {
        packet[3] = 1;
        end += 4;
    } else if (inet_pton(AF_INET6, host.UTF8String, packet + end) == 1) {
        packet[3] = 4;
        end += 16;
    } else {
        size_t count = strlen(host.UTF8String);
        if (count == 0 || count > 255) return EINVAL;
        packet[3] = 3;
        packet[end++] = (uint8_t)count;
        memcpy(packet + end, host.UTF8String, count);
        end += count;
    }
    packet[end++] = (uint8_t)(port >> 8);
    packet[end++] = (uint8_t)port;
    error = mineSOCKSTransfer(fd, packet, end, YES);
    if (!error) error = mineSOCKSTransfer(fd, packet, 4, NO);
    if (error) return error;
    if (packet[0] != 5 || packet[2] != 0) return EPROTO;
    if (packet[1] != 0) return packet[1] == 2 ? EACCES : ECONNREFUSED;
    size_t addressSize;
    switch (packet[3]) {
        case 1: addressSize = 4; break;
        case 4: addressSize = 16; break;
        case 3:
            error = mineSOCKSTransfer(fd, packet, 1, NO);
            if (error) return error;
            addressSize = packet[0];
            break;
        default: return EPROTO;
    }
    return mineSOCKSTransfer(fd, packet, addressSize + 2, NO);
}

@interface MineStreamConnection : NSObject {
    NSCondition *_state;
    NSString *_host, *_serviceType;
    NSDictionary *_socksProxy;
    uint16_t _port;
    unsigned _pending;
    int _socket, _error;
    BOOL _started, _connecting;
}
- (instancetype)initWithHost:(NSString *)host port:(uint16_t)port directions:(unsigned)directions;
- (BOOL)configureSOCKSProxy:(id)value;
- (BOOL)configureServiceType:(id)value;
- (NSDictionary *)socksProxy;
- (NSString *)serviceType;
- (int)takeDirection:(int)direction error:(int *)error;
- (void)discardDirection:(int)direction;
@end

@implementation MineStreamConnection
- (instancetype)initWithHost:(NSString *)host port:(uint16_t)port directions:(unsigned)directions {
    if ((self = [super init])) {
        _state = [NSCondition new];
        _host = [host copy];
        _port = port;
        _pending = directions;
        _socket = -1;
    }
    return self;
}

- (BOOL)configureSOCKSProxy:(id)value {
    NSDictionary *configuration = nil;
    if (value) {
        if (![value isKindOfClass:NSDictionary.class]) return NO;
        NSString *host = value[NSStreamSOCKSProxyHostKey];
        NSNumber *port = value[NSStreamSOCKSProxyPortKey];
        NSString *user = value[NSStreamSOCKSProxyUserKey];
        NSString *password = value[NSStreamSOCKSProxyPasswordKey];
        id version = value[@"SOCKSVersion"];
        if (![host isKindOfClass:NSString.class] || !host.length ||
            ![port isKindOfClass:NSNumber.class] || port.longLongValue < 1 || port.longLongValue > 65535 ||
            (version && ![version isEqual:@"kCFStreamSocketSOCKSVersion5"]) ||
            ((user || password) && (![user isKindOfClass:NSString.class] || ![password isKindOfClass:NSString.class] ||
              !user.length || !password.length || [user lengthOfBytesUsingEncoding:NSUTF8StringEncoding] > 255 ||
              [password lengthOfBytesUsingEncoding:NSUTF8StringEncoding] > 255))) return NO;
        NSMutableDictionary *normalized = [NSMutableDictionary dictionary];
        normalized[NSStreamSOCKSProxyHostKey] = [[host copy] autorelease];
        normalized[NSStreamSOCKSProxyPortKey] = @(port.unsignedShortValue);
        if (version) normalized[@"SOCKSVersion"] = @"kCFStreamSocketSOCKSVersion5";
        if (user) {
            normalized[NSStreamSOCKSProxyUserKey] = [[user copy] autorelease];
            normalized[NSStreamSOCKSProxyPasswordKey] = [[password copy] autorelease];
        }
        configuration = normalized;
    }
    [_state lock];
    BOOL accepted = !_started;
    if (accepted) {
        [_socksProxy release];
        _socksProxy = [configuration copy];
    }
    [_state unlock];
    return accepted;
}

- (BOOL)configureServiceType:(id)value {
    if (value && ![@[NSStreamNetworkServiceTypeBackground, NSStreamNetworkServiceTypeVideo,
                       NSStreamNetworkServiceTypeVoIP, NSStreamNetworkServiceTypeVoice] containsObject:value])
        return NO;
    [_state lock];
    BOOL accepted = !_started;
    if (accepted) {
        [_serviceType release];
        _serviceType = [value copy];
    }
    [_state unlock];
    return accepted;
}

- (NSDictionary *)socksProxy {
    [_state lock];
    NSDictionary *value = [[_socksProxy retain] autorelease];
    [_state unlock];
    return value;
}

- (NSString *)serviceType {
    [_state lock];
    NSString *value = [[_serviceType retain] autorelease];
    [_state unlock];
    return value;
}

- (int)connectSocket {
    NSString *proxyHost = _socksProxy[NSStreamSOCKSProxyHostKey];
    int fd = mineStreamConnect(proxyHost ?: _host,
        proxyHost ? [_socksProxy[NSStreamSOCKSProxyPortKey] unsignedShortValue] : _port);
    if (fd < 0 || !proxyHost) return fd;
    struct timeval timeout = {.tv_sec = 5};
    int error = 0;
    if (setsockopt(fd, SOL_SOCKET, SO_RCVTIMEO, &timeout, sizeof(timeout)) < 0 ||
        setsockopt(fd, SOL_SOCKET, SO_SNDTIMEO, &timeout, sizeof(timeout)) < 0) {
        error = errno;
    } else {
        error = mineSOCKS5Connect(fd, _host, _port, _socksProxy);
        timeout.tv_sec = 0;
        if (!error && (setsockopt(fd, SOL_SOCKET, SO_RCVTIMEO, &timeout, sizeof(timeout)) < 0 ||
                       setsockopt(fd, SOL_SOCKET, SO_SNDTIMEO, &timeout, sizeof(timeout)) < 0)) error = errno;
    }
    if (!error) return fd;
    close(fd);
    errno = error;
    return -1;
}

- (void)discardDirection:(int)direction {
    [_state lock];
    unsigned bit = direction == SHUT_RD ? mineReadDirection : mineWriteDirection;
    if (_pending & bit) {
        _pending &= ~bit;
        [_state broadcast];
        if (_socket >= 0) {
            shutdown(_socket, direction);
            if (!_pending) {
                close(_socket);
                _socket = -1;
            }
        }
    }
    [_state unlock];
}

- (int)takeDirection:(int)direction error:(int *)error {
    unsigned bit = direction == SHUT_RD ? mineReadDirection : mineWriteDirection;
    [_state lock];
    if (!_started && (_pending & bit)) {
        _started = _connecting = YES;
        [_state unlock];
        int socket = [self connectSocket];
        int failure = socket < 0 ? errno : 0;
        [_state lock];
        if (socket >= 0) {
            if (!(_pending & mineReadDirection)) shutdown(socket, SHUT_RD);
            if (!(_pending & mineWriteDirection)) shutdown(socket, SHUT_WR);
            if (!_pending) {
                close(socket);
                socket = -1;
            }
        }
        _socket = socket;
        _error = failure;
        _connecting = NO;
        [_state broadcast];
    }
    while (_connecting && (_pending & bit)) [_state wait];
    int fd = -1;
    if (_pending & bit) {
        if (_socket >= 0) {
            fd = fcntl(_socket, F_DUPFD_CLOEXEC, 0);
            if (fd < 0) {
                *error = errno;
                shutdown(_socket, direction);
            }
        } else {
            *error = _error ?: ENOTCONN;
        }
        _pending &= ~bit;
        if (!_pending && _socket >= 0) {
            close(_socket);
            _socket = -1;
        }
    } else {
        *error = ECANCELED;
    }
    [_state unlock];
    return fd;
}

- (void)dealloc {
    if (_socket >= 0) close(_socket);
    [_state release];
    [_host release];
    [_socksProxy release];
    [_serviceType release];
    [super dealloc];
}
@end
