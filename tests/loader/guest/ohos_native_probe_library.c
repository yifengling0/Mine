/* SPDX-License-Identifier: MIT */
extern int mine_host_arm64_getpid(void);

static volatile int base = 17;
static volatile int *volatile rebased = &base;
static int state;
static _Thread_local volatile int value = 5;
static _Thread_local _Alignas(32) volatile int initialized;

static void initialize_tls(void) {
    initialized += value + 2;
}

__attribute__((used, section("__DATA,__thread_init,thread_local_init_function_pointers")))
static void (*const tls_initializer)(void) = initialize_tls;

__attribute__((constructor)) static void initialize(void) {
    if (mine_host_arm64_getpid() > 0) state = 37;
}

int mine_probe_library_value(void) {
    return state + *rebased;
}

int mine_probe_tls_next(void) {
    if (((__UINTPTR_TYPE__)&initialized & 31) || initialized != 7) return -1;
    return value++;
}
