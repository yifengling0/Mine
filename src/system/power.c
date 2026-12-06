/* SPDX-License-Identifier: MIT */
#include <mine/power_abi.h>
extern int32_t mine_host_power_create(uint32_t,uint32_t,const char *,uint32_t *);
extern int32_t mine_host_power_release(uint32_t);
extern int32_t mine_host_power_activity(const char *,int32_t,uint32_t *);
extern double mine_host_power_time_remaining(void);
extern int mine_host_power_sources(struct mine_power_source *,uint32_t);
extern int mine_host_power_external_adapter(struct mine_power_adapter *);
extern int mine_host_power_watch_open(void);
extern int mine_host_power_watch_drain(int);
extern int32_t mine_host_power_sleep_open(uint32_t *, uint32_t *, int *);
extern int mine_host_power_sleep_read(uint32_t, struct mine_sleep_change *);
extern int32_t mine_host_power_sleep_deregister(uint32_t);
extern int32_t mine_host_power_sleep_acknowledge(uint32_t, uintptr_t);
int32_t mine_power_create(uint32_t k,uint32_t l,const char *r,uint32_t *o) { return mine_host_power_create(k,l,r,o); }
int32_t mine_power_release(uint32_t a) { return mine_host_power_release(a); }
int32_t mine_power_activity(const char *r,int32_t u,uint32_t *a) { return mine_host_power_activity(r,u,a); }
double mine_power_time_remaining(void) { return mine_host_power_time_remaining(); }
int mine_power_sources(struct mine_power_source *sources, uint32_t capacity) {
    return mine_host_power_sources(sources, capacity);
}
int mine_power_external_adapter(struct mine_power_adapter *adapter) {
    return mine_host_power_external_adapter(adapter);
}
int mine_power_watch_open(void) { return mine_host_power_watch_open(); }
int mine_power_watch_drain(int fd) { return mine_host_power_watch_drain(fd); }
int32_t mine_power_sleep_open(uint32_t *connection, uint32_t *notifier, int *fd) {
    return mine_host_power_sleep_open(connection, notifier, fd);
}
int mine_power_sleep_read(uint32_t notifier, struct mine_sleep_change *change) {
    return mine_host_power_sleep_read(notifier, change);
}
int32_t mine_power_sleep_deregister(uint32_t notifier) { return mine_host_power_sleep_deregister(notifier); }
int32_t mine_power_sleep_acknowledge(uint32_t connection, uintptr_t token) {
    return mine_host_power_sleep_acknowledge(connection, token);
}
