/* SPDX-License-Identifier: MIT */
#pragma once
#include <stdint.h>
enum { MINE_POWER_DISPLAY=1, MINE_POWER_IDLE=2, MINE_POWER_SLEEP=3 };
enum { MINE_POWER_SOURCE_BATTERY=1, MINE_POWER_SOURCE_UPS=2 };
enum { MINE_POWER_SOURCE_AC=1, MINE_POWER_SOURCE_CHARGING=2, MINE_POWER_SOURCE_PRESENT=4,
       MINE_POWER_CHARGING_UNKNOWN=8, MINE_POWER_SUPPLY_UNKNOWN=16 };
struct mine_power_source {
    char name[96];
    int32_t type, flags;
    int32_t capacity, empty_minutes, full_minutes, voltage_mv;
};
struct mine_power_adapter {
    int32_t watts, milliamps;
};
#ifdef __cplusplus
extern "C" {
#endif
int32_t mine_power_create(uint32_t kind, uint32_t level, const char *reason, uint32_t *out);
int32_t mine_power_release(uint32_t assertion);
int32_t mine_power_activity(const char *reason, int32_t user, uint32_t *inout);
/* Seconds remaining. -1 unknown, -2 unlimited (AC / no battery). */
double mine_power_time_remaining(void);
int mine_power_sources(struct mine_power_source *, uint32_t);
int mine_power_external_adapter(struct mine_power_adapter *);
int mine_power_watch_open(void);
int mine_power_watch_drain(int);
enum { MINE_SLEEP_PREPARING = 1, MINE_SLEEP_RESUMED = 2 };
struct mine_sleep_change {
    unsigned state;
    uintptr_t token;
};
int32_t mine_power_sleep_open(uint32_t *connection, uint32_t *notifier, int *fd);
int mine_power_sleep_read(uint32_t notifier, struct mine_sleep_change *);
int32_t mine_power_sleep_deregister(uint32_t notifier);
int32_t mine_power_sleep_acknowledge(uint32_t connection, uintptr_t token);
#ifdef __cplusplus
}
#endif
