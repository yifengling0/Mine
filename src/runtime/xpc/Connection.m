/* SPDX-License-Identifier: MIT */
#import "ObjectsInternal.h"
#import "Wire.h"
#import <Foundation/NSTask.h>
#include <Block.h>
#include <dlfcn.h>
#include <errno.h>
#include <fcntl.h>
#include <limits.h>
#include <mine/xpc_transport.h>
#include <poll.h>
#include <pthread.h>
#include <servers/bootstrap.h>
#include <stdlib.h>
#include <string.h>
#include <sys/socket.h>
#include <unistd.h>

enum ConnectionRole { NamedClient, NamedListener, AcceptedPeer };
enum { MaxBufferedEvents = 64, MaxPendingReplies = 4096 };
static const size_t queuedBytesLimit = 2 * MINE_XPC_MAX_FRAME;
static const char socketPrefix[] = "mine-libxpc-";

// Foundation depends on libSystem, which reexports this image. Resolve the
// bundle manager on demand so the process's initial image graph stays unchanged.
static struct {
    NSTask *(*launch)(const char *, const struct mine_xpc_endpoint *);
    void (*retire)(NSTask *);
    BOOL (*context)(struct mine_xpc_endpoint *, pid_t *, BOOL *);
    void (*runLoop)(void);
} bundleServices;

static void loadBundleServices(void) {
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        void *framework = dlopen("/System/Library/Frameworks/Foundation.framework/Versions/C/Foundation",
                                 RTLD_LAZY | RTLD_LOCAL);
        if (!framework) return;
        bundleServices.launch = dlsym(framework, "mineXPCLaunchCService");
        bundleServices.retire = dlsym(framework, "mineXPCRetireService");
        bundleServices.context = dlsym(framework, "mineXPCGetCServiceContext");
        bundleServices.runLoop = dlsym(framework, "mineXPCRunCServiceLoop");
    });
}

static struct mine_xpc_endpoint newServiceEndpoint(void) {
    struct mine_xpc_endpoint endpoint = {.length = 1 + sizeof(socketPrefix) - 1 + 24};
    memcpy(endpoint.address + 1, socketPrefix, sizeof(socketPrefix) - 1);
    arc4random_buf(endpoint.address + sizeof(socketPrefix), 24);
    return endpoint;
}

static bool isCServiceEndpoint(const struct mine_xpc_endpoint *endpoint) {
    return endpoint->length == sizeof(socketPrefix) + 24 && !endpoint->address[0] &&
           !memcmp(endpoint->address + 1, socketPrefix, sizeof(socketPrefix) - 1);
}

typedef struct PendingReply {
    struct PendingReply *next;
    uint64_t identifier;
    xpc_handler_t handler;
    dispatch_queue_t queue;
    xpc_object_t answer;
    bool attempted;
} PendingReply;

@interface MineXPCConnection : OS_xpc_object <OS_xpc_connection> {
@public
    pthread_mutex_t lock;
    pthread_cond_t changed;
    bool lockInitialized, conditionInitialized;
    enum ConnectionRole role;
    bool allowsBundledService, endsBundledService;
    pid_t serviceParent;
    NSTask *serviceTask;
    char *serviceName;
    int descriptor, registration;
    struct mine_xpc_identity identity;
    dispatch_queue_t events, writes;
    xpc_handler_t handler;
    dispatch_function_t finalizer;
    void *context;
    bool started, ended, offline, readerActive, queuesPaused, discardEvents;
    unsigned suspensions, writerUsers, queuedEvents, pendingCount;
    size_t incomingBytes, outgoingBytes;
    uint64_t nextIdentifier, session;
    PendingReply *pending;
}
- (instancetype)initForRole:(enum ConnectionRole)type name:(const char *)name queue:(dispatch_queue_t)target;
@end

@interface MineXPCMessage : OS_xpc_object {
@public
    MineXPCConnection *remote;
    uint64_t requestID, replyID;
    bool isReply;
}
@end
@implementation MineXPCMessage
- (instancetype)init {
    self = [super init];
    if (self) kind = XPC_TYPE_DICTIONARY;
    return self;
}
- (void)dealloc {
    [remote release];
    [super dealloc];
}
@end

static MineXPCConnection *connection(xpc_connection_t object) {
    return xpc_get_type(object) == XPC_TYPE_CONNECTION ? (MineXPCConnection *)object : nil;
}

static MineXPCMessage *messageMetadata(xpc_object_t message) {
    return [message isKindOfClass:[MineXPCMessage class]] ? (MineXPCMessage *)message : nil;
}

static MineXPCMessage *receivedMessage(MineXPCConnection *peer, xpc_object_t decoded,
                                      enum MineXPCPacketType type, uint64_t identifier) {
    MineXPCMessage *message = [MineXPCMessage new];
    if (!message) return nil;
    OS_xpc_object *storage = (OS_xpc_object *)decoded;
    message->payload.collection = storage->payload.collection;
    storage->payload.collection = (Collection){0};
    message->remote = [peer retain];
    if (type == MineXPCRequest) message->requestID = identifier;
    return message;
}

xpc_object_t xpc_dictionary_create_reply(xpc_object_t dictionary) {
    MineXPCMessage *request = messageMetadata(dictionary);
    if (!request || !__atomic_load_n(&request->requestID, __ATOMIC_RELAXED)) return nil;
    MineXPCMessage *reply = [MineXPCMessage new];
    if (!reply) return nil;
    uint64_t identifier = __atomic_exchange_n(&request->requestID, 0, __ATOMIC_RELAXED);
    if (!identifier) { [reply release]; return nil; }
    reply->remote = [request->remote retain];
    reply->replyID = identifier;
    reply->isReply = true;
    return reply;
}

xpc_connection_t xpc_dictionary_get_remote_connection(xpc_object_t dictionary) {
    MineXPCMessage *message = messageMetadata(dictionary);
    return message ? message->remote : nil;
}

// Only call while holding lock. Closing waits until the receive thread and
// any active writer have both stopped using the descriptor number.
static void releaseSocket(MineXPCConnection *peer) {
    if ((peer->ended || peer->offline) && !peer->readerActive && !peer->writerUsers && peer->descriptor >= 0) {
        close(peer->descriptor);
        peer->descriptor = -1;
    }
}

static void updateQueues(MineXPCConnection *peer) {
    bool pause = !peer->ended && (!peer->started || peer->suspensions != 0);
    if (pause == peer->queuesPaused) return;
    peer->queuesPaused = pause;
    if (pause) {
        dispatch_suspend(peer->events);
        dispatch_suspend(peer->writes);
    } else {
        dispatch_resume(peer->events);
        dispatch_resume(peer->writes);
    }
    pthread_cond_broadcast(&peer->changed);
}

static void queueEvent(MineXPCConnection *peer, xpc_object_t event, size_t bytes, bool terminal) {
    peer->queuedEvents++;
    peer->incomingBytes += bytes;
    dispatch_async(peer->events, ^{
        @autoreleasepool {
            pthread_mutex_lock(&peer->lock);
            xpc_handler_t callback = peer->handler && (terminal || !peer->discardEvents)
                ? Block_copy(peer->handler) : NULL;
            xpc_handler_t old = NULL;
            if (terminal) {
                old = peer->handler;
                peer->handler = NULL;
            }
            pthread_mutex_unlock(&peer->lock);
            if (old) Block_release(old);
            if (callback) {
                callback(event);
                Block_release(callback);
            }

            pthread_mutex_lock(&peer->lock);
            peer->queuedEvents--;
            peer->incomingBytes -= bytes;
            pthread_cond_broadcast(&peer->changed);
            pthread_mutex_unlock(&peer->lock);
        }
    });
}

static PendingReply **replySlot(MineXPCConnection *peer, uint64_t identifier) {
    PendingReply **entry = &peer->pending;
    while (*entry && (*entry)->identifier != identifier) entry = &(*entry)->next;
    return entry;
}

static void scheduleReply(dispatch_queue_t queue, xpc_handler_t callback, xpc_object_t answer) {
    dispatch_async(queue, ^{
        @autoreleasepool {
            callback(answer);
        }
    });
}

// A synchronous request's record is on its caller's stack. Remove the record
// from the queue and wake it under lock before the caller may return.
static void finishReply(MineXPCConnection *peer, PendingReply *request, xpc_object_t answer) {
    peer->pendingCount--;
    if (!request->handler) {
        request->answer = xpc_retain(answer);
        pthread_cond_broadcast(&peer->changed);
        return;
    }
    scheduleReply(request->queue, request->handler, answer);
    Block_release(request->handler);
    dispatch_release(request->queue);
    free(request);
}

static void failReplies(MineXPCConnection *peer, bool interrupted) {
    while (peer->pending) {
        PendingReply *entry = peer->pending;
        peer->pending = entry->next;
        xpc_object_t error = interrupted && entry->attempted ? XPC_ERROR_CONNECTION_INTERRUPTED
                                                             : XPC_ERROR_CONNECTION_INVALID;
        finishReply(peer, entry, error);
    }
}

static void retireBundledService(MineXPCConnection *peer) {
    if (!peer->serviceTask) return;
    [peer->serviceTask terminate];
    bundleServices.retire(peer->serviceTask);
    [peer->serviceTask release];
    peer->serviceTask = nil;
}

static void endConnection(MineXPCConnection *peer, bool interrupted, bool discardEvents) {
    if (peer->ended) return;
    peer->ended = true;
    peer->discardEvents = discardEvents;
    if (peer->registration >= 0) {
        close(peer->registration);
        peer->registration = -1;
    }
    if (peer->descriptor >= 0) shutdown(peer->descriptor, SHUT_RDWR);
    releaseSocket(peer);
    retireBundledService(peer);
    updateQueues(peer);
    failReplies(peer, interrupted);
    queueEvent(peer, XPC_ERROR_CONNECTION_INVALID, 0, true);
    pthread_cond_broadcast(&peer->changed);
}

static void disconnect(MineXPCConnection *peer) {
    if (peer->ended || peer->offline) return;
    if (peer->role != NamedClient) {
        endConnection(peer, peer->role == AcceptedPeer, false);
        return;
    }
    // Retire this stream without replaying requests. The next outbound frame
    // belongs to a fresh session and can look up a restarted listener.
    peer->offline = true;
    peer->session++;
    if (peer->descriptor >= 0) shutdown(peer->descriptor, SHUT_RDWR);
    releaseSocket(peer);
    retireBundledService(peer);
    failReplies(peer, true);
    queueEvent(peer, XPC_ERROR_CONNECTION_INTERRUPTED, 0, false);
    pthread_cond_broadcast(&peer->changed);
}

@implementation MineXPCConnection
- (instancetype)initForRole:(enum ConnectionRole)type name:(const char *)name queue:(dispatch_queue_t)target {
    self = [super init];
    if (!self) return nil;
    kind = XPC_TYPE_CONNECTION;
    role = type;
    descriptor = registration = -1;
    lockInitialized = !pthread_mutex_init(&lock, NULL);
    conditionInitialized = lockInitialized && !pthread_cond_init(&changed, NULL);
    if (name) serviceName = strdup(name);
    events = dispatch_queue_create("org.mine.xpc.events", DISPATCH_QUEUE_SERIAL);
    writes = dispatch_queue_create("org.mine.xpc.writes", DISPATCH_QUEUE_SERIAL);
    if (!conditionInitialized || (name && !serviceName) || !events || !writes) {
        [self release];
        return nil;
    }
    if (target) dispatch_set_target_queue(events, target);
    updateQueues(self);
    return self;
}
- (void)dealloc {
    retireBundledService(self);
    if (registration >= 0) close(registration);
    if (descriptor >= 0) close(descriptor);
    if (queuesPaused) {
        dispatch_resume(events);
        dispatch_resume(writes);
    }
    if (handler) Block_release(handler);
    if (events) dispatch_release(events);
    if (writes) dispatch_release(writes);
    if (conditionInitialized) pthread_cond_destroy(&changed);
    if (lockInitialized) pthread_mutex_destroy(&lock);
    free(serviceName);
    if (finalizer && context) finalizer(context);
    [super dealloc];
}
@end

static bool authenticate(int fd, struct mine_xpc_identity *identity) {
    return fcntl(fd, F_SETFD, FD_CLOEXEC) == 0 &&
           mine_xpc_peer_identity(fd, identity) == 0 &&
           identity->uid == geteuid();
}

static bool acceptPeer(MineXPCConnection *listener, int descriptor) {
    struct mine_xpc_identity identity;
    if (!authenticate(descriptor, &identity) ||
        (listener->serviceParent && identity.pid != listener->serviceParent)) {
        close(descriptor);
        return false;
    }
    MineXPCConnection *peer = [[MineXPCConnection alloc] initForRole:AcceptedPeer name:NULL queue:NULL];
    if (!peer) { close(descriptor); return false; }
    peer->descriptor = descriptor;
    peer->identity = identity;
    peer->endsBundledService = listener->serviceParent != 0;
    pthread_mutex_lock(&listener->lock);
    bool admitted = !listener->ended;
    if (admitted) queueEvent(listener, peer, 0, false);
    pthread_mutex_unlock(&listener->lock);
    [peer release];
    return admitted;
}

static bool receiveOne(MineXPCConnection *peer, int descriptor) {
    void *data = NULL;
    uint32_t size = 0;
    if (mine_xpc_receive(descriptor, &data, &size) != 1) return false;
    enum MineXPCPacketType type;
    uint64_t identifier;
    xpc_object_t decoded = mine_xpc_decode(data, size, &type, &identifier);
    free(data);
    if (!decoded) return false;
    MineXPCMessage *message = receivedMessage(peer, decoded, type, identifier);
    xpc_release(decoded);
    if (!message) return false;

    pthread_mutex_lock(&peer->lock);
    if (!peer->ended && !peer->offline) {
        if (type == MineXPCReply) {
            PendingReply **slot = replySlot(peer, identifier);
            if (*slot) {
                PendingReply *request = *slot;
                *slot = request->next;
                finishReply(peer, request, message);
            }
        } else {
            queueEvent(peer, message, size, false);
        }
    }
    pthread_mutex_unlock(&peer->lock);
    [message release];
    return true;
}

static void *receiveThread(void *argument) {
    MineXPCConnection *peer = argument;
    for (;;) {
        pthread_mutex_lock(&peer->lock);
        while (!peer->ended && !peer->offline &&
               (peer->suspensions || peer->queuedEvents >= MaxBufferedEvents ||
                peer->incomingBytes >= queuedBytesLimit))
            pthread_cond_wait(&peer->changed, &peer->lock);
        bool ended = peer->ended || peer->offline;
        int descriptor = peer->descriptor;
        pthread_mutex_unlock(&peer->lock);
        if (ended) break;
        @autoreleasepool {
            if (peer->role == NamedListener) {
                if (peer->serviceParent) {
                    struct pollfd listener = {.fd = descriptor, .events = POLLIN};
                    int ready;
                    do { ready = poll(&listener, 1, 5000); } while (ready < 0 && errno == EINTR);
                    if (ready <= 0) _exit(EXIT_FAILURE);
                }
                int32_t pid;
                int accepted = mine_xpc_accept(descriptor, &pid);
                if (accepted < 0) break;
                bool admitted = acceptPeer(peer, accepted);
                if (peer->serviceParent && admitted) break;
            } else if (!receiveOne(peer, descriptor)) {
                break;
            }
        }
    }
    if (peer->endsBundledService) _exit(EXIT_SUCCESS);
    pthread_mutex_lock(&peer->lock);
    peer->readerActive = false;
    disconnect(peer);
    releaseSocket(peer);
    pthread_cond_broadcast(&peer->changed);
    pthread_mutex_unlock(&peer->lock);
    [peer release];
    return NULL;
}

static bool openBundledSocket(MineXPCConnection *peer) {
    @autoreleasepool {
        loadBundleServices();
        if (!bundleServices.launch || !bundleServices.retire) return false;
        const struct mine_xpc_endpoint endpoint = newServiceEndpoint();
        peer->serviceTask = [bundleServices.launch(peer->serviceName, &endpoint) retain];
        if (!peer->serviceTask) return false;
        for (unsigned attempt = 0; attempt < 300; ++attempt) {
            int fd = mine_xpc_connect(&endpoint);
            if (fd >= 0) {
                if (authenticate(fd, &peer->identity) &&
                    peer->identity.pid == peer->serviceTask.processIdentifier) {
                    peer->descriptor = fd;
                    return true;
                }
                close(fd);
                break;
            }
            if (!peer->serviceTask.running) break;
            usleep(10000);
        }
        retireBundledService(peer);
        return false;
    }
}

static bool openSocket(MineXPCConnection *peer) {
    if (peer->role == AcceptedPeer) return peer->descriptor >= 0;
    struct mine_xpc_endpoint endpoint = {0};
    if (peer->role == NamedListener) {
        if (peer->serviceParent) return peer->descriptor >= 0;
        endpoint = newServiceEndpoint();
        peer->descriptor = mine_xpc_listen_at(&endpoint);
        if (peer->descriptor < 0 || fcntl(peer->descriptor, F_SETFD, FD_CLOEXEC)) return false;
        peer->registration = mine_xpc_publish(peer->serviceName, &endpoint);
        return peer->registration >= 0;
    }
    if (mine_xpc_resolve(peer->serviceName, &endpoint) < 0)
        return peer->allowsBundledService && openBundledSocket(peer);
    if (!isCServiceEndpoint(&endpoint)) return false;
    peer->descriptor = mine_xpc_connect(&endpoint);
    return peer->descriptor >= 0 && authenticate(peer->descriptor, &peer->identity);
}

static bool startReader(MineXPCConnection *peer) {
    pthread_t thread;
    peer->readerActive = true;
    [peer retain];
    if (pthread_create(&thread, NULL, receiveThread, peer)) {
        [peer release];
        peer->readerActive = false;
        return false;
    }
    pthread_detach(thread);
    return true;
}

static void startConnection(MineXPCConnection *peer) {
    if (peer->started || peer->ended) return;
    peer->started = true;
    if (!openSocket(peer) || !startReader(peer)) {
        endConnection(peer, false, true);
        return;
    }
    updateQueues(peer);
}

xpc_connection_t xpc_connection_create_mach_service(const char *name, dispatch_queue_t target, uint64_t flags) {
    if (!name || !*name || strnlen(name, BOOTSTRAP_MAX_NAME_LEN) >= BOOTSTRAP_MAX_NAME_LEN ||
        (flags & ~XPC_CONNECTION_MACH_SERVICE_LISTENER))
        return nil;
    return [[MineXPCConnection alloc] initForRole:flags ? NamedListener : NamedClient name:name queue:target];
}

xpc_connection_t xpc_connection_create(const char *name, dispatch_queue_t target) {
    xpc_connection_t object = xpc_connection_create_mach_service(name, target, 0);
    MineXPCConnection *peer = connection(object);
    if (peer) peer->allowsBundledService = true;
    return object;
}

void xpc_main(xpc_connection_handler_t handler) {
    BOOL useRunLoop = NO;
    @autoreleasepool {
        loadBundleServices();
        struct mine_xpc_endpoint endpoint;
        pid_t parent = 0;
        if (!handler || !bundleServices.context ||
            !bundleServices.context(&endpoint, &parent, &useRunLoop) || !isCServiceEndpoint(&endpoint))
            _exit(EXIT_FAILURE);
        MineXPCConnection *listener = [[MineXPCConnection alloc] initForRole:NamedListener name:NULL
                                                                    queue:dispatch_get_main_queue()];
        if (!listener) _exit(EXIT_FAILURE);
        listener->serviceParent = parent;
        listener->descriptor = mine_xpc_listen_at(&endpoint);
        if (listener->descriptor < 0 || fcntl(listener->descriptor, F_SETFD, FD_CLOEXEC))
            _exit(EXIT_FAILURE);
        xpc_connection_set_event_handler((xpc_connection_t)listener, ^(xpc_object_t event) {
            if (xpc_get_type(event) != XPC_TYPE_CONNECTION) return;
            MineXPCConnection *client = (MineXPCConnection *)event;
            handler((xpc_connection_t)client);
            pthread_mutex_lock(&client->lock);
            bool active = client->readerActive && !client->ended;
            pthread_mutex_unlock(&client->lock);
            if (!active) _exit(EXIT_SUCCESS);
        });
        pthread_mutex_lock(&listener->lock);
        startConnection(listener);
        bool started = !listener->ended;
        pthread_mutex_unlock(&listener->lock);
        if (!started) _exit(EXIT_FAILURE);
        [listener release];
    }
    if (useRunLoop && bundleServices.runLoop) bundleServices.runLoop();
    dispatch_main();
}

void xpc_connection_activate(xpc_connection_t object) {
    MineXPCConnection *peer = connection(object);
    if (!peer) return;
    pthread_mutex_lock(&peer->lock);
    startConnection(peer);
    pthread_mutex_unlock(&peer->lock);
}

void xpc_connection_resume(xpc_connection_t object) {
    MineXPCConnection *peer = connection(object);
    if (!peer) return;
    pthread_mutex_lock(&peer->lock);
    if (!peer->started) startConnection(peer);
    else if (!peer->ended && peer->suspensions) {
        peer->suspensions--;
        updateQueues(peer);
    }
    pthread_mutex_unlock(&peer->lock);
}

void xpc_connection_suspend(xpc_connection_t object) {
    MineXPCConnection *peer = connection(object);
    if (!peer) return;
    pthread_mutex_lock(&peer->lock);
    if (!peer->ended && peer->suspensions < UINT_MAX) {
        peer->suspensions++;
        updateQueues(peer);
    }
    pthread_mutex_unlock(&peer->lock);
}

void xpc_connection_cancel(xpc_connection_t object) {
    MineXPCConnection *peer = connection(object);
    if (!peer) return;
    pthread_mutex_lock(&peer->lock);
    endConnection(peer, false, true);
    pthread_mutex_unlock(&peer->lock);
}

void xpc_connection_set_target_queue(xpc_connection_t object, dispatch_queue_t target) {
    MineXPCConnection *peer = connection(object);
    if (peer) dispatch_set_target_queue(peer->events, target);
}

void xpc_connection_set_event_handler(xpc_connection_t object, xpc_handler_t callback) {
    MineXPCConnection *peer = connection(object);
    if (!peer) return;
    xpc_handler_t replacement = callback ? Block_copy(callback) : NULL;
    pthread_mutex_lock(&peer->lock);
    xpc_handler_t previous = peer->handler;
    peer->handler = replacement;
    pthread_mutex_unlock(&peer->lock);
    if (previous) Block_release(previous);
}

const char *xpc_connection_get_name(xpc_connection_t object) {
    MineXPCConnection *peer = connection(object);
    return peer ? peer->serviceName : NULL;
}

static struct mine_xpc_identity getIdentity(xpc_connection_t object) {
    MineXPCConnection *peer = connection(object);
    struct mine_xpc_identity identity = {0, (uid_t)-1, (gid_t)-1};
    if (peer) {
        pthread_mutex_lock(&peer->lock);
        if (!peer->offline && peer->identity.pid > 0) identity = peer->identity;
        pthread_mutex_unlock(&peer->lock);
    }
    return identity;
}

pid_t xpc_connection_get_pid(xpc_connection_t object) { return getIdentity(object).pid; }
uid_t xpc_connection_get_euid(xpc_connection_t object) { return getIdentity(object).uid; }
gid_t xpc_connection_get_egid(xpc_connection_t object) { return getIdentity(object).gid; }

void xpc_connection_set_context(xpc_connection_t object, void *value) {
    MineXPCConnection *peer = connection(object);
    if (!peer) return;
    pthread_mutex_lock(&peer->lock);
    peer->context = value;
    pthread_mutex_unlock(&peer->lock);
}

void *xpc_connection_get_context(xpc_connection_t object) {
    MineXPCConnection *peer = connection(object);
    if (!peer) return NULL;
    pthread_mutex_lock(&peer->lock);
    void *value = peer->context;
    pthread_mutex_unlock(&peer->lock);
    return value;
}

void xpc_connection_set_finalizer_f(xpc_connection_t object, dispatch_function_t finalizer) {
    MineXPCConnection *peer = connection(object);
    if (!peer) return;
    pthread_mutex_lock(&peer->lock);
    peer->finalizer = finalizer;
    pthread_mutex_unlock(&peer->lock);
}

static bool reattach(MineXPCConnection *peer, uint64_t session) {
    if (!peer->offline) return true;
    while (!peer->ended && session == peer->session && peer->readerActive)
        pthread_cond_wait(&peer->changed, &peer->lock);
    if (peer->ended || session != peer->session) return false;
    if (openSocket(peer) && startReader(peer)) {
        peer->offline = false;
        return true;
    }
    // Only the current send fails when the service hasn't restarted yet.
    releaseSocket(peer);
    return false;
}

static void writePacket(MineXPCConnection *peer, MineXPCPacket packet, uint64_t requestID, uint64_t session) {
    pthread_mutex_lock(&peer->lock);
    bool attached = !peer->ended && session == peer->session && reattach(peer, session);
    int fd = attached ? peer->descriptor : -1;
    if (fd >= 0) {
        peer->writerUsers++;
        if (requestID) {
            PendingReply *request = *replySlot(peer, requestID);
            if (request) request->attempted = true;
        }
    } else if (requestID) {
        PendingReply **slot = replySlot(peer, requestID);
        if (*slot) {
            PendingReply *request = *slot;
            *slot = request->next;
            finishReply(peer, request, XPC_ERROR_CONNECTION_INVALID);
        }
    }
    pthread_mutex_unlock(&peer->lock);

    int error = fd >= 0 ? mine_xpc_send(fd, packet.data, packet.size) : 0;
    free(packet.data);
    pthread_mutex_lock(&peer->lock);
    if (fd >= 0) peer->writerUsers--;
    peer->outgoingBytes -= packet.size;
    if (error && session == peer->session) disconnect(peer);
    releaseSocket(peer);
    pthread_mutex_unlock(&peer->lock);
}

static bool queueMessage(MineXPCConnection *peer, MineXPCPacket packet, MineXPCMessage *metadata,
                         PendingReply *pending) {
    if (!packet.data || peer->ended || peer->role == NamedListener ||
        packet.size > queuedBytesLimit - peer->outgoingBytes ||
        (pending && peer->pendingCount >= MaxPendingReplies))
        return false;

    enum MineXPCPacketType type = MineXPCEvent;
    uint64_t identifier = 0;
    if (metadata && metadata->isReply) {
        identifier = __atomic_load_n(&metadata->replyID, __ATOMIC_RELAXED);
        if (!identifier || metadata->remote != peer || pending ||
            !__atomic_compare_exchange_n(&metadata->replyID, &identifier, 0, false,
                                         __ATOMIC_RELAXED, __ATOMIC_RELAXED))
            return false;
        type = MineXPCReply;
    } else if (pending) {
        if (++peer->nextIdentifier == 0) ++peer->nextIdentifier;
        identifier = pending->identifier = peer->nextIdentifier;
        pending->next = peer->pending;
        peer->pending = pending;
        peer->pendingCount++;
        type = MineXPCRequest;
    }
    mine_xpc_packet_route(packet, type, identifier);
    peer->outgoingBytes += packet.size;
    uint64_t requestID = pending ? pending->identifier : 0;
    uint64_t session = peer->session;
    dispatch_async(peer->writes, ^{
        @autoreleasepool {
            writePacket(peer, packet, requestID, session);
        }
    });
    return true;
}

void xpc_connection_send_message(xpc_connection_t object, xpc_object_t value) {
    MineXPCConnection *peer = connection(object);
    if (!peer) return;
    MineXPCPacket packet = mine_xpc_encode(value);
    MineXPCMessage *metadata = messageMetadata(value);
    pthread_mutex_lock(&peer->lock);
    bool queued = queueMessage(peer, packet, metadata, NULL);
    pthread_mutex_unlock(&peer->lock);
    if (!queued) free(packet.data);
}

xpc_object_t xpc_connection_send_message_with_reply_sync(xpc_connection_t object, xpc_object_t value) {
    MineXPCConnection *peer = connection(object);
    if (!peer) return XPC_ERROR_CONNECTION_INVALID;
    MineXPCPacket packet = mine_xpc_encode(value);
    MineXPCMessage *metadata = messageMetadata(value);
    PendingReply request = {0};
    pthread_mutex_lock(&peer->lock);
    bool queued = peer->started && !peer->suspensions && queueMessage(peer, packet, metadata, &request);
    if (queued) {
        while (!request.answer) pthread_cond_wait(&peer->changed, &peer->lock);
    }
    pthread_mutex_unlock(&peer->lock);
    if (!queued) free(packet.data);
    return queued ? request.answer : XPC_ERROR_CONNECTION_INVALID;
}

void xpc_connection_send_message_with_reply(xpc_connection_t object, xpc_object_t value,
                                            dispatch_queue_t queue, xpc_handler_t reply) {
    if (!reply) return;
    if (!queue) queue = dispatch_get_global_queue(DISPATCH_QUEUE_PRIORITY_DEFAULT, 0);
    MineXPCConnection *peer = connection(object);
    if (!peer) { scheduleReply(queue, reply, XPC_ERROR_CONNECTION_INVALID); return; }
    PendingReply *pending = calloc(1, sizeof(*pending));
    if (!pending) { scheduleReply(queue, reply, XPC_ERROR_CONNECTION_INVALID); return; }

    MineXPCPacket packet = mine_xpc_encode(value);
    MineXPCMessage *metadata = messageMetadata(value);
    pending->handler = Block_copy(reply);
    if (!pending->handler) {
        free(packet.data);
        free(pending);
        scheduleReply(queue, reply, XPC_ERROR_CONNECTION_INVALID);
        return;
    }
    pending->queue = queue;
    dispatch_retain(queue);
    pthread_mutex_lock(&peer->lock);
    bool queued = queueMessage(peer, packet, metadata, pending);
    pthread_mutex_unlock(&peer->lock);
    if (!queued) {
        scheduleReply(queue, reply, XPC_ERROR_CONNECTION_INVALID);
        free(packet.data);
        Block_release(pending->handler);
        dispatch_release(queue);
        free(pending);
    }
}

void xpc_connection_send_barrier(xpc_connection_t object, dispatch_block_t barrier) {
    if (!barrier) return;
    MineXPCConnection *peer = connection(object);
    if (!peer) { barrier(); return; }
    pthread_mutex_lock(&peer->lock);
    bool ended = peer->ended;
    if (!ended) dispatch_async(peer->writes, barrier);
    pthread_mutex_unlock(&peer->lock);
    if (ended) barrier();
}
