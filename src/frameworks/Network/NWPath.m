/* SPDX-License-Identifier: MIT -- Darwin nw_path_monitor C ABI over Mine netlink monitor. */
#import <Foundation/Foundation.h>
#include <Network/MineNetworkShims.h>
#include <dispatch/dispatch.h>
#include <pthread.h>
#include <stdbool.h>
#include <stdint.h>

extern void *_Block_copy(const void *);
extern void _Block_release(const void *);

typedef enum {
    nw_path_status_invalid = 0,
    nw_path_status_satisfied = 1,
    nw_path_status_unsatisfied = 2,
    nw_path_status_satisfiable = 3,
} nw_path_status_t;

typedef enum {
    nw_interface_type_other = 0,
    nw_interface_type_wifi = 1,
    nw_interface_type_cellular = 2,
    nw_interface_type_wired = 3,
    nw_interface_type_loopback = 4,
} nw_interface_type_t;

@interface MineNWPath : NSObject {
@public
    struct mine_network_path snapshot;
}
@end

@implementation MineNWPath
@end

@interface MineNWPathMonitor : NSObject {
@public
    pthread_mutex_t mutex;
    void *monitor;
    dispatch_queue_t queue;
    void (^updateHandler)(id path);
    BOOL started;
    BOOL cancelled;
}
@end

@implementation MineNWPathMonitor
- (instancetype)init {
    if ((self = [super init])) {
        pthread_mutex_init(&mutex, NULL);
        monitor = mine_network_monitor_create();
    }
    return self;
}
- (void)dealloc {
    if (monitor) {
        mine_network_monitor_release(monitor);
        monitor = NULL;
    }
    if (updateHandler) {
        _Block_release(updateHandler);
        updateHandler = nil;
    }
    if (queue) {
        dispatch_release(queue);
        queue = NULL;
    }
    pthread_mutex_destroy(&mutex);
    [super dealloc];
}
@end

void *nw_retain(void *obj) {
    return obj ? [(id)obj retain] : NULL;
}

void nw_release(void *obj) {
    if (obj) [(id)obj release];
}

void *nw_path_monitor_create(void) {
    return [[MineNWPathMonitor alloc] init];
}

void nw_path_monitor_set_queue(void *raw, dispatch_queue_t queue) {
    if (!raw) return;
    MineNWPathMonitor *m = (MineNWPathMonitor *)raw;
    pthread_mutex_lock(&m->mutex);
    if (queue) dispatch_retain(queue);
    if (m->queue) dispatch_release(m->queue);
    m->queue = queue;
    pthread_mutex_unlock(&m->mutex);
}

void nw_path_monitor_set_update_handler(void *raw, void (^handler)(void *path)) {
    if (!raw) return;
    MineNWPathMonitor *m = (MineNWPathMonitor *)raw;
    pthread_mutex_lock(&m->mutex);
    if (m->updateHandler) {
        _Block_release(m->updateHandler);
        m->updateHandler = nil;
    }
    if (handler) {
        m->updateHandler = (void (^)(id))_Block_copy(handler);
    }
    pthread_mutex_unlock(&m->mutex);
}

void nw_path_monitor_start(void *raw) {
    if (!raw) return;
    MineNWPathMonitor *m = (MineNWPathMonitor *)raw;
    pthread_mutex_lock(&m->mutex);
    if (m->started || m->cancelled) {
        pthread_mutex_unlock(&m->mutex);
        return;
    }
    dispatch_queue_t target = m->queue ? m->queue : dispatch_get_global_queue(DISPATCH_QUEUE_PRIORITY_DEFAULT, 0);
    dispatch_retain(target);
    void (^handler)(id) = m->updateHandler ? (void (^)(id))_Block_copy(m->updateHandler) : nil;
    void *mon = m->monitor;
    m->started = YES;
    pthread_mutex_unlock(&m->mutex);

    if (mon && handler) {
        int rc = mine_network_monitor_start(mon, target, ^(const struct mine_network_path *path, const struct mine_network_interface *ifaces) {
            (void)ifaces;
            MineNWPath *obj = [[MineNWPath alloc] init];
            if (path) obj->snapshot = *path;
            handler(obj);
            [obj release];
        });
        if (rc != 0) {
            // Fallback single snapshot if netlink event fd is unavailable.
            dispatch_async(target, ^{
                @autoreleasepool {
                    MineNWPath *obj = [[MineNWPath alloc] init];
                    obj->snapshot.version = MINE_NETWORK_PATH_VERSION;
                    mine_network_path_snapshot(&obj->snapshot, NULL, 0);
                    handler(obj);
                    [obj release];
                }
            });
        }
        _Block_release(handler);
    }
    dispatch_release(target);
}

void nw_path_monitor_cancel(void *raw) {
    if (!raw) return;
    MineNWPathMonitor *m = (MineNWPathMonitor *)raw;
    pthread_mutex_lock(&m->mutex);
    if (m->cancelled) {
        pthread_mutex_unlock(&m->mutex);
        return;
    }
    m->cancelled = YES;
    void *mon = m->monitor;
    pthread_mutex_unlock(&m->mutex);
    if (mon) mine_network_monitor_cancel(mon);
}

nw_path_status_t nw_path_get_status(void *raw) {
    if (!raw || ![(id)raw isKindOfClass:MineNWPath.class]) return nw_path_status_invalid;
    MineNWPath *p = (MineNWPath *)raw;
    return p->snapshot.satisfied ? nw_path_status_satisfied : nw_path_status_unsatisfied;
}

bool nw_path_is_expensive(void *raw) {
    if (!raw || ![(id)raw isKindOfClass:MineNWPath.class]) return false;
    MineNWPath *p = (MineNWPath *)raw;
    return (p->snapshot.used_types & (1u << MINE_NETWORK_TYPE_CELLULAR)) != 0;
}

bool nw_path_is_constrained(void *raw) {
    (void)raw;
    return false;
}

bool nw_path_has_ipv4(void *raw) {
    if (!raw || ![(id)raw isKindOfClass:MineNWPath.class]) return false;
    MineNWPath *p = (MineNWPath *)raw;
    return p->snapshot.satisfied != 0;
}

bool nw_path_has_ipv6(void *raw) {
    (void)raw;
    return false;
}

bool nw_path_has_dns(void *raw) {
    if (!raw || ![(id)raw isKindOfClass:MineNWPath.class]) return false;
    MineNWPath *p = (MineNWPath *)raw;
    return p->snapshot.satisfied != 0;
}

bool nw_path_is_equal(void *a, void *b) {
    if (a == b) return true;
    if (!a || !b || ![(id)a isKindOfClass:MineNWPath.class] || ![(id)b isKindOfClass:MineNWPath.class]) return false;
    MineNWPath *pa = (MineNWPath *)a, *pb = (MineNWPath *)b;
    return pa->snapshot.satisfied == pb->snapshot.satisfied && pa->snapshot.used_types == pb->snapshot.used_types;
}

void *nw_path_monitor_create_with_type(nw_interface_type_t required_interface_type) {
    (void)required_interface_type;
    return nw_path_monitor_create();
}

void nw_path_monitor_prohibit_interface_type(void *raw, nw_interface_type_t interface_type) {
    (void)raw; (void)interface_type;
}

void nw_path_monitor_set_cancel_handler(void *raw, void (^handler)(void)) {
    (void)raw; (void)handler;
}

bool nw_path_uses_interface_type(void *raw, nw_interface_type_t type) {
    if (!raw || ![(id)raw isKindOfClass:MineNWPath.class]) return false;
    MineNWPath *p = (MineNWPath *)raw;
    if ((unsigned)type > 4u) return false;
    return (p->snapshot.used_types & (1u << (unsigned)type)) != 0;
}
