/* SPDX-License-Identifier: MIT */
#include <stdint.h>
extern int mine_host_arm64_atexit(uintptr_t, void *, void *, int);

static uintptr_t state;

__attribute__((constructor)) static void initialize(int argc, char **argv) {
    if (argc == 1 && argv && argv[0])
        __asm__ volatile("mrs %0, tpidrro_el0" : "=r"(state));
}

uintptr_t mine_probe_plugin_tsd(void) {
    return state;
}

static void finish(void *argument) {
    *(int *)argument = 73;
}

int mine_probe_add_finalizer(int *flag) {
    return mine_host_arm64_atexit((uintptr_t)finish, flag, 0, 0);
}
