/* SPDX-License-Identifier: MIT -- real localhost DNS and Darwin sockaddr ownership. */
#import <CFNetwork/CFNetwork.h>
#import <Foundation/Foundation.h>
#include <netinet/in.h>
#include <arpa/inet.h>
#include <errno.h>
#include <pthread.h>
#include <stdio.h>
#include <string.h>
#include <unistd.h>
static unsigned checks;
#define CHECK(x) do { ++checks; if (!(x)) { fprintf(stderr,"cfhost:%d %s\n",__LINE__,#x); return 1; } } while(0)

struct StreamPeer { int listener; int proxy; BOOL ok; };
struct StreamObserver { CFOptionFlags events; unsigned retained, released; };

static const void *retainObserver(const void *argument) {
    ++((struct StreamObserver *)argument)->retained;
    return argument;
}

static void releaseObserver(const void *argument) {
    ++((struct StreamObserver *)argument)->released;
}

static void streamEvent(CFReadStreamRef stream, CFStreamEventType event, void *argument) {
    (void)stream;
    ((struct StreamObserver *)argument)->events |= event;
}

static BOOL waitForStreamEvent(struct StreamObserver *observer, CFStreamEventType event) {
    NSDate *deadline = [NSDate dateWithTimeIntervalSinceNow:3];
    while (!(observer->events & event) && deadline.timeIntervalSinceNow > 0)
        CFRunLoopRunInMode(kCFRunLoopDefaultMode, .05, true);
    return (observer->events & event) != 0;
}

static BOOL exchange(int fd, const void *expected, size_t length, const void *reply, size_t replyLength) {
    unsigned char bytes[32];
    if (length > sizeof(bytes)) return NO;
    size_t received = 0;
    while (received < length) {
        ssize_t count = read(fd, bytes + received, length - received);
        if (count <= 0) return NO;
        received += (size_t)count;
    }
    return !memcmp(bytes, expected, length) && write(fd, reply, replyLength) == (ssize_t)replyLength;
}

static void *streamPeer(void *argument) {
    struct StreamPeer *peer = argument;
    int fd = accept(peer->listener, NULL, NULL);
    if (fd < 0) return NULL;
    const unsigned char anonymousGreeting[] = {5, 1, 0}, anonymousReply[] = {5, 0};
    const unsigned char authenticatedGreeting[] = {5, 1, 2}, authenticatedReply[] = {5, 2};
    const unsigned char credentials[] = {1, 3, 'u', 's', 'r', 2, 'p', 'w'}, credentialsReply[] = {1, 0};
    const unsigned char target[] = {5,1,0,3,12,'t','e','s','t','.','i','n','v','a','l','i','d',1,187};
    const unsigned char connected[] = {5,0,0,1,127,0,0,1,0,0};
    BOOL negotiated = peer->proxy != 2 ||
        (exchange(fd, authenticatedGreeting, sizeof(authenticatedGreeting), authenticatedReply, sizeof(authenticatedReply)) &&
         exchange(fd, credentials, sizeof(credentials), credentialsReply, sizeof(credentialsReply)));
    if (peer->proxy == 1)
        negotiated = exchange(fd, anonymousGreeting, sizeof(anonymousGreeting), anonymousReply, sizeof(anonymousReply));
    if (negotiated && peer->proxy)
        negotiated = exchange(fd, target, sizeof(target), connected, sizeof(connected));
    peer->ok = negotiated && exchange(fd, "ping", 4, "pong", 4);
    close(fd);
    return NULL;
}

static int checkStreamPair(int proxy) {
    int listener = socket(AF_INET, SOCK_STREAM, 0);
    CHECK(listener >= 0);
    struct sockaddr_in address = {.sin_len = sizeof(address), .sin_family = AF_INET};
    CHECK(inet_pton(AF_INET, "127.0.0.1", &address.sin_addr) == 1);
    CHECK(bind(listener, (const struct sockaddr *)&address, sizeof(address)) == 0 && listen(listener, 1) == 0);
    socklen_t size = sizeof(address);
    CHECK(getsockname(listener, (struct sockaddr *)&address, &size) == 0);
    uint16_t port = ntohs(address.sin_port);
    pthread_t thread;
    struct StreamPeer peer = {listener, proxy, NO};
    CHECK(pthread_create(&thread, NULL, streamPeer, &peer) == 0);
    CFReadStreamRef input = NULL;
    CFWriteStreamRef output = NULL;
    CFStreamCreatePairWithSocketToHost(NULL, proxy ? CFSTR("test.invalid") : CFSTR("127.0.0.1"),
                                      proxy ? 443 : port, &input, &output);
    CHECK(input && output && CFReadStreamGetStatus(input) == kCFStreamStatusNotOpen);
    if (proxy) {
        NSMutableDictionary *settings = [@{
            NSStreamSOCKSProxyHostKey: @"127.0.0.1", NSStreamSOCKSProxyPortKey: @(port)
        } mutableCopy];
        if (proxy == 2) {
            settings[NSStreamSOCKSProxyUserKey] = @"usr";
            settings[NSStreamSOCKSProxyPasswordKey] = @"pw";
        }
        CHECK(CFReadStreamSetProperty(input, (CFStringRef)NSStreamSOCKSProxyConfigurationKey, (CFTypeRef)settings));
        [settings removeAllObjects];
        [settings release];
    }
    struct StreamObserver observer = {0};
    CFRunLoopRef loop = CFRunLoopGetCurrent();
    if (proxy == 2) {
        CFStreamClientContext context = {0, &observer, retainObserver, releaseObserver, NULL};
        CHECK(CFReadStreamSetClient(input, kCFStreamEventOpenCompleted | kCFStreamEventHasBytesAvailable,
                                    streamEvent, &context) && observer.retained == 1);
        CFReadStreamScheduleWithRunLoop(input, loop, kCFRunLoopDefaultMode);
    }
    CHECK(CFWriteStreamSetProperty(output, (CFStringRef)NSStreamNetworkServiceType, (CFTypeRef)NSStreamNetworkServiceTypeVideo));
    CHECK(CFReadStreamOpen(input) && CFWriteStreamOpen(output));
    if (proxy == 2) CHECK(waitForStreamEvent(&observer, kCFStreamEventOpenCompleted));
    CHECK(!CFWriteStreamSetProperty(output, (CFStringRef)NSStreamNetworkServiceType, (CFTypeRef)NSStreamNetworkServiceTypeVoice));
    CFTypeRef hint = CFReadStreamCopyProperty(input, (CFStringRef)NSStreamNetworkServiceType);
    CHECK([(id)hint isEqual:NSStreamNetworkServiceTypeVideo]);
    CFRelease(hint);
    CFDataRef handle = CFReadStreamCopyProperty(input, kCFStreamPropertySocketNativeHandle);
    CHECK(handle && CFDataGetLength(handle) == sizeof(int));
    int fd = -1;
    memcpy(&fd, CFDataGetBytePtr(handle), sizeof(fd));
    CFRelease(handle);
    CHECK(fd >= 0 && getpeername(fd, (struct sockaddr *)&address, &size) == 0);
    CHECK(CFWriteStreamWrite(output, (const UInt8 *)"ping", 4) == 4);
    if (proxy == 2) {
        CHECK(waitForStreamEvent(&observer, kCFStreamEventHasBytesAvailable));
        CFReadStreamUnscheduleFromRunLoop(input, loop, kCFRunLoopDefaultMode);
        CHECK(CFReadStreamSetClient(input, kCFStreamEventNone, NULL, NULL) && observer.released == 1);
    }
    UInt8 bytes[4];
    size_t received = 0;
    while (received < sizeof(bytes)) {
        CFIndex count = CFReadStreamRead(input, bytes + received, sizeof(bytes) - received);
        CHECK(count > 0);
        received += (size_t)count;
    }
    CHECK(!memcmp(bytes, "pong", 4));
    CFReadStreamClose(input);
    CFWriteStreamClose(output);
    CHECK(!CFReadStreamCopyProperty(input, kCFStreamPropertySocketNativeHandle));
    CFRelease(input);
    CFRelease(output);
    CHECK(!pthread_join(thread, NULL) && peer.ok);
    close(listener);
    return 0;
}

int main(void) { @autoreleasepool {
    CHECK(!CFHostCreateWithName(NULL,NULL));
    CHECK(!CFHostCreateWithName(NULL,CFSTR("")));
    CHECK(!CFHostCreateWithAddress(NULL,(CFDataRef)[NSData dataWithBytes:"x" length:1]));
    CFHostRef host=CFHostCreateWithName(NULL,CFSTR("localhost"));
    CHECK(host && CFGetTypeID(host)==CFHostGetTypeID());
    Boolean resolved=1;
    CHECK(!CFHostGetAddressing(host,&resolved) && !resolved);
    CFStreamError error={99,99};
    CHECK(CFHostStartInfoResolution(host,kCFHostAddresses,&error));
    CHECK(!error.domain && !error.error);
    NSArray *addresses=(NSArray *)CFHostGetAddressing(host,&resolved);
    CHECK(resolved && addresses.count);
    BOOL loopback=NO;
    for (NSData *data in addresses) {
        const struct sockaddr *address=data.bytes;
        CHECK(data.length>=sizeof(*address) && address->sa_len==data.length);
        if (address->sa_family==AF_INET) {
            CHECK(data.length==sizeof(struct sockaddr_in));
            const struct sockaddr_in *v4=(const void *)address;
            loopback|=((const unsigned char *)&v4->sin_addr)[0]==127;
        } else if (address->sa_family==AF_INET6) {
            CHECK(data.length==sizeof(struct sockaddr_in6));
            loopback|=IN6_IS_ADDR_LOOPBACK(&((const struct sockaddr_in6 *)address)->sin6_addr);
        } else CHECK(0);
    }
    CHECK(loopback);
    CFHostRef copy=CFHostCreateCopy(NULL,host);
    CHECK(copy && copy!=host && [(id)CFHostGetAddressing(copy,NULL) isEqual:addresses]);
    CFHostRef addressHost=CFHostCreateWithAddress(NULL,(CFDataRef)addresses.firstObject);
    CHECK(addressHost && CFHostStartInfoResolution(addressHost,kCFHostAddresses,&error));
    CFRelease(host);
    CHECK([(id)CFHostGetAddressing(copy,NULL) count]>0);
    CHECK(CFHostStartInfoResolution(addressHost,kCFHostNames,&error));
    CHECK([(id)CFHostGetNames(addressHost,&resolved) count]>0 && resolved);
    CHECK(!CFHostStartInfoResolution(copy,kCFHostReachability,&error));
    CHECK(error.domain==kCFStreamErrorDomainPOSIX && error.error==ENOTSUP);
    CFHostCancelInfoResolution(copy,kCFHostAddresses);
    CFRelease(copy); CFRelease(addressHost);
    host=CFHostCreateWithName(NULL,CFSTR("invalid host/name"));
    CHECK(!CFHostStartInfoResolution(host,kCFHostAddresses,&error));
    CHECK(error.domain==kCFStreamErrorDomainNetDB && error.error);
    CHECK(!CFHostGetAddressing(host,&resolved) && !resolved);
    CFRelease(host);
    CHECK([(id)kCFStreamSSLPeerName isEqual:@"kCFStreamSSLPeerName"]);
    CHECK([(id)kCFStreamSocketSecurityLevelNegotiatedSSL isEqual:@"kCFStreamSocketSecurityLevelNegotiatedSSL"]);
    for (int mode = 0; mode < 3; ++mode) CHECK(!checkStreamPair(mode));
    printf("cfhost: %u checks, DNS, ownership, TCP streams and SOCKS5\n",checks);
    return 0;
} }
