/* SPDX-License-Identifier: MIT */
#include <errno.h>
#include <mach/mach.h>
#include <servers/bootstrap.h>
#include <pthread.h>
#include <sched.h>
#include <stdio.h>
#include <string.h>
#include <time.h>

static int running, stop;
struct Spin {
    int ready, stop;
};
static struct Spin spin;
extern void *mach_spin(void *);
extern char mach_spin_begin[], mach_spin_end[];
__asm__(".text\n.globl _mach_spin\n_mach_spin:\n"
        "pushq %r12\npushq %r13\n"
        "movabsq $0x1122334455667788, %r12\n"
        "movabsq $0x23456789abcdef01, %r13\n"
        "movl $1, (%rdi)\n.globl _mach_spin_begin\n_mach_spin_begin:\n"
        "cmpl $0, 4(%rdi)\npause\nje _mach_spin_begin\n"
        ".globl _mach_spin_end\n_mach_spin_end:\n"
        "popq %r13\npopq %r12\nxorl %eax, %eax\nretq\n");
static mach_port_t spin_port;
static int sample_spin(void) {
    x86_thread_state64_t state;
    memset(&state, 0xa5, sizeof(state));
    mach_msg_type_number_t count = 48;
    if (thread_get_state(spin_port, x86_THREAD_STATE64, (thread_state_t)&state, &count))
        return 1;
    if (count != 42 || state.__rip < (uintptr_t)mach_spin_begin ||
        state.__rip >= (uintptr_t)mach_spin_end || state.__r12 != 0x1122334455667788ULL ||
        state.__r13 != 0x23456789abcdef01ULL || !state.__rsp || !state.__cs ||
        !(state.__rflags & 2))
        return 2;
    return 0;
}
static void *sampler(void *unused) {
    (void)unused;
    errno = 73;
    for (int i = 0; i < 12; ++i)
        if (sample_spin() || errno != 73)
            return (void *)1;
    return NULL;
}
static void *sleeper(void *unused) {
    (void)unused;
    struct timespec duration = {0, 180000000}, begin, end;
    if (clock_gettime(CLOCK_MONOTONIC, &begin))
        return (void *)1;
    errno = 71;
    __atomic_store_n(&running, 1, __ATOMIC_RELEASE);
    if (nanosleep(&duration, NULL) || errno != 71)
        return (void *)2;
    if (clock_gettime(CLOCK_MONOTONIC, &end) ||
        (end.tv_sec - begin.tv_sec) * 1000000000L + end.tv_nsec - begin.tv_nsec < 180000000)
        return (void *)3;
    __atomic_store_n(&stop, 1, __ATOMIC_RELEASE);
    return NULL;
}
static mach_port_t peer_ports[2];
static int peers_ready;
static void *sample_peer(void *argument) {
    int index = (int)(uintptr_t)argument;
    while (!__atomic_load_n(&peers_ready, __ATOMIC_ACQUIRE))
        sched_yield();
    for (int i = 0; i < 12; ++i) {
        x86_thread_state64_t state;
        mach_msg_type_number_t count = 42;
        if (thread_get_state(peer_ports[1 - index], 4, (thread_state_t)&state, &count) ||
            !state.__rip || !state.__rsp)
            return (void *)1;
    }
    // Keep both endpoints alive until every request has finished.
    __atomic_fetch_add(&peers_ready, 1, __ATOMIC_ACQ_REL);
    while (__atomic_load_n(&peers_ready, __ATOMIC_ACQUIRE) != 3)
        sched_yield();
    return NULL;
}
struct Exiting {
    int ready, go;
    mach_port_t port;
};
static void *exiter(void *argument) {
    struct Exiting *race = argument;
    race->port = mach_thread_self(); // Transfer this reference to the observer.
    __atomic_store_n(&race->ready, 1, __ATOMIC_RELEASE);
    while (!__atomic_load_n(&race->go, __ATOMIC_ACQUIRE))
        sched_yield();
    return NULL;
}
int main(void) {
    errno = 67;
    mach_port_t self = pthread_mach_thread_np(pthread_self());
    mach_port_urefs_t refs = 0;
    mach_port_type_t type = 0;
    mach_port_t boot = 0, inbox = 0;
    if (thread_terminate(self) != KERN_DENIED ||
        thread_terminate(MACH_PORT_NULL) != MACH_SEND_INVALID_DEST ||
        thread_terminate(mach_task_self()) != MACH_SEND_INVALID_DEST)
        return 39;
    if (task_get_bootstrap_port(mach_task_self(), &boot) || !boot || boot != bootstrap_port ||
        mach_port_get_refs(mach_task_self(), boot, MACH_PORT_RIGHT_SEND, &refs) || refs != 2 ||
        mach_port_deallocate(mach_task_self(), boot) ||
        mach_port_type(mach_task_self(), boot, &type) || type != MACH_PORT_TYPE_SEND)
        return 40;
    if (mach_port_allocate(mach_task_self(), MACH_PORT_RIGHT_RECEIVE, &inbox) ||
        mach_port_type(mach_task_self(), inbox, &type) || type != MACH_PORT_TYPE_RECEIVE ||
        mach_port_insert_right(mach_task_self(), inbox, inbox, MACH_MSG_TYPE_MAKE_SEND) ||
        mach_port_insert_right(mach_task_self(), inbox, inbox, MACH_MSG_TYPE_COPY_SEND) ||
        mach_port_get_refs(mach_task_self(), inbox, MACH_PORT_RIGHT_SEND, &refs) || refs != 2 ||
        mach_port_deallocate(mach_task_self(), inbox) ||
        mach_port_type(mach_task_self(), inbox, &type) ||
        type != (MACH_PORT_TYPE_SEND | MACH_PORT_TYPE_RECEIVE))
        return 41;
    struct { mach_msg_header_t header; uint32_t data; mach_msg_trailer_t trailer; } packet = {0};
    packet.header.msgh_bits = MACH_MSG_TYPE_COPY_SEND;
    packet.header.msgh_remote_port = inbox;
    packet.header.msgh_id = 109;
    packet.data = 0xbadc0de;
    unsigned length = sizeof(packet.header) + sizeof(packet.data);
    if (mach_msg(&packet.header, MACH_SEND_MSG, length, 0, 0, 0, 0) ||
        mach_msg(&packet.header, MACH_RCV_MSG | MACH_RCV_LARGE, 0, sizeof(packet.header),
                 inbox, 0, 0) != MACH_RCV_TOO_LARGE || packet.header.msgh_size != length)
        return 42;
    memset(&packet, 0, sizeof(packet));
    if (mach_msg(&packet.header, MACH_RCV_MSG, 0, sizeof(packet), inbox, 0, 0) ||
        packet.header.msgh_local_port != inbox || packet.header.msgh_remote_port ||
        packet.header.msgh_id != 109 || packet.data != 0xbadc0de || packet.trailer.msgh_trailer_size != 8 ||
        mach_msg(&packet.header, MACH_RCV_MSG | MACH_RCV_TIMEOUT, 0, sizeof(packet), inbox, 0, 0)
            != MACH_RCV_TIMED_OUT || mach_port_destroy(mach_task_self(), inbox) ||
        mach_port_type(mach_task_self(), inbox, &type) != KERN_INVALID_NAME)
        return 43;
    if (!self || self == mach_task_self() || mach_thread_self() != self ||
        mach_thread_self() != self ||
        mach_port_get_refs(mach_task_self(), self, MACH_PORT_RIGHT_SEND, &refs) || refs != 3 ||
        mach_port_deallocate(mach_task_self(), self) ||
        mach_port_deallocate(mach_task_self(), self) ||
        mach_port_type(mach_task_self(), self, &type) || type != MACH_PORT_TYPE_SEND)
        return 10;
    x86_thread_state64_t state;
    memset(&state, 0xa5, sizeof(state));
    mach_msg_type_number_t count = 41;
    if (thread_get_state(self, 4, (thread_state_t)&state, &count) != KERN_INVALID_ARGUMENT ||
        count != 41 || state.__rip != 0xa5a5a5a5a5a5a5a5ULL)
        return 11;
    count = 42;
    if (thread_get_state(self, 1234, (thread_state_t)&state, &count) != KERN_INVALID_ARGUMENT ||
        thread_get_state(MACH_PORT_DEAD, 4, (thread_state_t)&state, &count) !=
            MACH_SEND_INVALID_DEST ||
        thread_get_state(self, 4, (thread_state_t)&state, &count) || !state.__rip || !state.__rsp)
        return 12;
    pthread_t worker;
    if (pthread_create(&worker, NULL, mach_spin, &spin))
        return 13;
    while (!__atomic_load_n(&spin.ready, __ATOMIC_ACQUIRE))
        sched_yield();
    spin_port = pthread_mach_thread_np(worker);
    if (!spin_port || spin_port == self || sample_spin())
        return 14;
    thread_act_array_t list = NULL;
    count = 0;
    if (task_threads(mach_task_self(), &list, &count) || count != 2 || !list ||
        ((uintptr_t)list & 4095) || list[0] == list[1] || (list[0] != self && list[1] != self) ||
        (list[0] != spin_port && list[1] != spin_port))
        return 15;
    if (mach_port_get_refs(mach_task_self(), spin_port, MACH_PORT_RIGHT_SEND, &refs) || refs != 2 ||
        mach_port_deallocate(mach_task_self(), self) ||
        vm_deallocate(mach_task_self(), (vm_address_t)list, count * sizeof(*list)))
        return 16;
    pthread_t samplers[3];
    for (int i = 0; i < 3; ++i)
        if (pthread_create(samplers + i, NULL, sampler, NULL))
            return 17;
    for (int i = 0; i < 3; ++i) {
        void *result;
        if (pthread_join(samplers[i], &result) || result)
            return 18;
    }
    pthread_t peers[2];
    for (int i = 0; i < 2; ++i) {
        if (pthread_create(peers + i, NULL, sample_peer, (void *)(uintptr_t)i))
            return 19;
        peer_ports[i] = pthread_mach_thread_np(peers[i]);
    }
    __atomic_store_n(&peers_ready, 1, __ATOMIC_RELEASE);
    for (int i = 0; i < 2; ++i) {
        void *result;
        if (pthread_join(peers[i], &result) || result)
            return 20;
    }
    pthread_t sleeping;
    if (pthread_create(&sleeping, NULL, sleeper, NULL))
        return 21;
    while (!__atomic_load_n(&running, __ATOMIC_ACQUIRE))
        sched_yield();
    mach_port_t sleeping_port = pthread_mach_thread_np(sleeping);
    for (int i = 0; i < 12 && !__atomic_load_n(&stop, __ATOMIC_ACQUIRE); ++i) {
        count = 42;
        kern_return_t result = thread_get_state(sleeping_port, 4, (thread_state_t)&state, &count);
        if (result && result != MACH_SEND_INVALID_DEST)
            return 22;
    }
    void *result;
    if (pthread_join(sleeping, &result) || result)
        return 23;
    __atomic_store_n(&spin.stop, 1, __ATOMIC_RELEASE);
    if (pthread_join(worker, &result) || result || pthread_mach_thread_np(worker) ||
        mach_port_type(mach_task_self(), spin_port, &type) || type != MACH_PORT_TYPE_DEAD_NAME ||
        mach_port_get_refs(mach_task_self(), spin_port, MACH_PORT_RIGHT_DEAD_NAME, &refs) ||
        refs != 1 || mach_port_get_refs(mach_task_self(), spin_port, MACH_PORT_RIGHT_SEND, &refs) ||
        refs != 0)
        return 24;
    count = 42;
    memset(&state, 0xa5, sizeof(state));
    if (thread_get_state(spin_port, 4, (thread_state_t)&state, &count) != MACH_SEND_INVALID_DEST ||
        state.__rip != 0xa5a5a5a5a5a5a5a5ULL || mach_port_deallocate(mach_task_self(), spin_port) ||
        mach_port_type(mach_task_self(), spin_port, &type) != KERN_INVALID_NAME ||
        mach_port_deallocate(mach_task_self(), spin_port) != KERN_INVALID_NAME)
        return 25;
    if (task_threads(mach_task_self(), &list, &count) || count != 1 || list[0] != self ||
        mach_port_deallocate(mach_task_self(), list[0]) ||
        vm_deallocate(mach_task_self(), (vm_address_t)list, sizeof(*list)) ||
        mach_port_get_refs(mach_task_self(), self, MACH_PORT_RIGHT_SEND, &refs) || refs != 1)
        return 26;
    if (mach_port_deallocate(mach_task_self(), MACH_PORT_NULL) ||
        mach_port_deallocate(mach_task_self(), MACH_PORT_DEAD) ||
        mach_port_type(mach_task_self(), MACH_PORT_DEAD, &type) ||
        type != MACH_PORT_TYPE_DEAD_NAME ||
        mach_port_get_refs(mach_task_self(), MACH_PORT_NULL, MACH_PORT_RIGHT_SEND, &refs) ||
        refs != 1 || mach_port_get_refs(mach_task_self(), self, 6, &refs) != KERN_INVALID_VALUE ||
        task_threads(MACH_PORT_NULL, &list, &count) != KERN_INVALID_TASK || errno != 67)
        return 27;
    mach_port_t previous = 0;
    for (int i = 0; i < 12; ++i) {
        struct Exiting race = {0};
        pthread_t exiting;
        if (pthread_create(&exiting, NULL, exiter, &race))
            return 28;
        while (!__atomic_load_n(&race.ready, __ATOMIC_ACQUIRE))
            sched_yield();
        if (!race.port || race.port == previous || ((i & 1) && pthread_detach(exiting)))
            return 29;
        previous = race.port;
        __atomic_store_n(&race.go, 1, __ATOMIC_RELEASE);
        count = 42;
        kern_return_t captured = thread_get_state(race.port, 4, (thread_state_t)&state, &count);
        if (captured && captured != MACH_SEND_INVALID_DEST)
            return 30;
        if (!(i & 1) && (pthread_join(exiting, &result) || result))
            return 31;
        do {
            if (mach_port_type(mach_task_self(), race.port, &type))
                return 32;
            sched_yield();
        } while (type != MACH_PORT_TYPE_DEAD_NAME);
        if (mach_port_get_refs(mach_task_self(), race.port, MACH_PORT_RIGHT_DEAD_NAME, &refs) ||
            refs != 1 || mach_port_deallocate(mach_task_self(), race.port))
            return 33;
    }
    puts("mach:live-registers concurrent-sampling sleep port-references dead-names task-list");
    return 0;
}
