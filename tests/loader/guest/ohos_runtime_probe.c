/* SPDX-License-Identifier: MIT */
#include <pthread.h>
#include <mach/mach.h>
#include <mach/mach_vm.h>
#include <stdint.h>
#include <sys/mman.h>
#include <unistd.h>

static pthread_key_t key;
static mach_port_t worker_port;

static void *check_thread(void *value) {
    static _Thread_local int visits;
    if (++visits != 1 || pthread_main_np() || pthread_getspecific(key)) return NULL;
    if (pthread_setspecific(key, value)) return NULL;
    worker_port = mach_thread_self();
    return pthread_getspecific(key);
}

static void *cancel_thread(void *value) {
    if (pthread_cancel(pthread_self())) return value;
    pthread_testcancel();
    return value;
}

static const size_t caller_stack_size = 1024 * 1024;

static void *check_caller_stack(void *base) {
    char local;
    const uintptr_t start = (uintptr_t)base;
    if ((uintptr_t)&local < start || (uintptr_t)&local >= start + caller_stack_size ||
        pthread_get_stacksize_np(pthread_self()) != caller_stack_size ||
        (uintptr_t)pthread_get_stackaddr_np(pthread_self()) != start + caller_stack_size)
        return NULL;
    return base;
}

static int test_caller_stack(void) {
    void *base = mmap(NULL, caller_stack_size, PROT_READ | PROT_WRITE, MAP_ANON | MAP_PRIVATE, -1, 0);
    if (base == MAP_FAILED) return 13;
    pthread_attr_t attr;
    if (pthread_attr_init(&attr)) return 14;
    void *queried = NULL;
    size_t size = 0;
    if (!pthread_attr_setstack(&attr, (char *)base + 1, caller_stack_size) ||
        pthread_attr_setstack(&attr, base, caller_stack_size) ||
        pthread_attr_getstack(&attr, &queried, &size) || queried != base || size != caller_stack_size)
        return 15;
    pthread_t thread;
    void *result = NULL;
    if (pthread_create(&thread, &attr, check_caller_stack, base) || pthread_attr_destroy(&attr) ||
        pthread_join(thread, &result) || result != base) return 16;
    *(volatile char *)base = 42;
    return munmap(base, caller_stack_size) ? 17 : 0;
}

static pthread_mutex_t wait_lock = PTHREAD_MUTEX_INITIALIZER;
static pthread_cond_t ready = PTHREAD_COND_INITIALIZER;
static pthread_cond_t wake = PTHREAD_COND_INITIALIZER;
static unsigned waiting, awakened;

static void *test_waiter(void *value) {
    pthread_mutex_lock(&wait_lock);
    ++waiting;
    pthread_cond_signal(&ready);
    if (pthread_cond_wait(&wake, &wait_lock)) value = NULL;
    awakened |= (unsigned)(uintptr_t)value;
    pthread_cond_signal(&ready);
    pthread_mutex_unlock(&wait_lock);
    return value;
}

static int test_directed_condition(void) {
    pthread_t first, second;
    if (pthread_create(&first, NULL, test_waiter, (void *)1)) return 18;
    pthread_mutex_lock(&wait_lock);
    while (waiting < 1) pthread_cond_wait(&ready, &wait_lock);
    if (pthread_create(&second, NULL, test_waiter, (void *)2)) return 18;
    while (waiting < 2) pthread_cond_wait(&ready, &wait_lock);
    if (pthread_cond_signal_thread_np(&wake, second)) return 19;
    while (!awakened) pthread_cond_wait(&ready, &wait_lock);
    if (awakened != 2 || pthread_cond_signal_thread_np(&wake, NULL)) return 20;
    pthread_mutex_unlock(&wait_lock);
    if (pthread_join(first, NULL) || pthread_join(second, NULL) || awakened != 3) return 21;
    return 0;
}

int main(void) {
    if (getpid() <= 0 || !pthread_main_np()) return 1;
    pthread_t thread;
    int value = 37;
    void *result = NULL;
    if (pthread_key_create(&key, NULL) || pthread_setspecific(key, &key)) return 6;
    if (pthread_create(&thread, NULL, check_thread, &value)) return 2;
    if (pthread_join(thread, &result) || result != &value) return 3;
    task_t task = mach_task_self();
    mach_port_t self = pthread_mach_thread_np(pthread_self());
    mach_port_type_t rights = 0;
    mach_port_urefs_t refs = 0;
    unsigned object = 0, address = ~0U;
    if (mach_port_type(task, task, &rights) || rights != MACH_PORT_TYPE_SEND ||
        mach_port_type(task, self, &rights) || rights != MACH_PORT_TYPE_SEND ||
        mach_port_kernel_object(task, self, &object, &address) || object != IPC_OTYPE_THREAD_CONTROL ||
        address || thread_terminate(self) != KERN_DENIED) return 11;
    if (!worker_port || mach_port_type(task, worker_port, &rights) || rights != MACH_PORT_TYPE_DEAD_NAME ||
        mach_port_get_refs(task, worker_port, MACH_PORT_RIGHT_DEAD_NAME, &refs) || refs != 1 ||
        pthread_from_mach_thread_np(worker_port) || mach_port_deallocate(task, worker_port) ||
        mach_port_type(task, worker_port, &rights) != KERN_INVALID_NAME) return 12;
    if (pthread_getspecific(key) != &key || pthread_key_delete(key)) return 7;
    if (pthread_create(&thread, NULL, cancel_thread, &value)) return 4;
    if (pthread_join(thread, &result) || result != PTHREAD_CANCELED) return 5;
    int copy = 0;
    vm_size_t copied = 0;
    if (vm_read_overwrite(mach_task_self(), (vm_address_t)&value, sizeof(value),
                          (vm_address_t)&copy, &copied) || copy != value || copied != sizeof(value)) return 8;
    if (vm_read_overwrite(mach_task_self(), 0x38, 16, (vm_address_t)&copy, &copied)
        != KERN_INVALID_ADDRESS) return 9;
    if (mach_vm_read_overwrite(mach_task_self(), (uintptr_t)&value, sizeof(value), 0x38, NULL)
        != KERN_INVALID_ADDRESS) return 10;
    int stack_error = test_caller_stack();
    return stack_error ? stack_error : test_directed_condition();
}
