/* SPDX-License-Identifier: MIT */
#include <stdint.h>
#include <stdlib.h>
#include <pthread.h>

static unsigned int rand_state = 1;

void srand(unsigned int seed) {
    __atomic_store_n(&rand_state, seed, __ATOMIC_RELAXED);
}

static unsigned int next_rand(unsigned int seed) {
    // Darwin's Park-Miller sequence uses a substitute seed for zero.
    uint64_t state = seed ? seed : 123459876;
    return (state * 16807) % RAND_MAX;
}

int rand_r(unsigned int *seed) {
    *seed = next_rand(*seed);
    return (int)*seed;
}

int rand(void) {
    unsigned int last = __atomic_load_n(&rand_state, __ATOMIC_RELAXED);
    unsigned int next;
    do {
        next = next_rand(last);
    } while (!__atomic_compare_exchange_n(&rand_state, &last, next, 0,
                                          __ATOMIC_RELAXED, __ATOMIC_RELAXED));
    return (int)next;
}

static const uint64_t defaultMultiplier = UINT64_C(0x5deece66d);
static const unsigned short defaultIncrement = 11;
static pthread_mutex_t random48Lock = PTHREAD_MUTEX_INITIALIZER;
static unsigned short globalState[3] = {0x330e, 0xabcd, 0x1234};
static unsigned short previousState[3];
static uint64_t multiplier = UINT64_C(0x5deece66d);
static unsigned short increment = 11;

static uint64_t loadState(const unsigned short state[3]) {
    return (uint64_t)state[0] | ((uint64_t)state[1] << 16) | ((uint64_t)state[2] << 32);
}

static void storeState(unsigned short state[3], uint64_t value) {
    state[0] = (unsigned short)value;
    state[1] = (unsigned short)(value >> 16);
    state[2] = (unsigned short)(value >> 32);
}

static uint64_t advance(unsigned short state[3]) {
    pthread_mutex_lock(&random48Lock);
    uint64_t value = (loadState(state) * multiplier + increment) & UINT64_C(0xffffffffffff);
    storeState(state, value);
    pthread_mutex_unlock(&random48Lock);
    return value;
}

long nrand48(unsigned short state[3]) {
    return (long)(advance(state) >> 17);
}
long jrand48(unsigned short state[3]) {
    return (int32_t)(advance(state) >> 16);
}
double erand48(unsigned short state[3]) {
    return (double)advance(state) * 0x1p-48;
}

double drand48(void) {
    return erand48(globalState);
}

long lrand48(void) {
    return nrand48(globalState);
}

long mrand48(void) {
    return jrand48(globalState);
}

void srand48(long seed) {
    pthread_mutex_lock(&random48Lock);
    storeState(globalState, ((uint64_t)(uint32_t)seed << 16) | 0x330e);
    multiplier = defaultMultiplier;
    increment = defaultIncrement;
    pthread_mutex_unlock(&random48Lock);
}

unsigned short *seed48(unsigned short state[3]) {
    pthread_mutex_lock(&random48Lock);
    uint64_t seed = loadState(state);
    storeState(previousState, loadState(globalState));
    storeState(globalState, seed);
    multiplier = defaultMultiplier;
    increment = defaultIncrement;
    pthread_mutex_unlock(&random48Lock);
    return previousState;
}

void lcong48(unsigned short parameters[7]) {
    pthread_mutex_lock(&random48Lock);
    storeState(globalState, loadState(parameters));
    multiplier = loadState(parameters + 3);
    increment = parameters[6];
    pthread_mutex_unlock(&random48Lock);
}
