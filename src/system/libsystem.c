/* SPDX-License-Identifier: MIT
 * Application-side Darwin ABI. Only named scalar/pointer bridge calls cross
 * into ELF; no Linux FILE, pthread or stat object is exposed to Mach-O code. */
#include <dlfcn.h>
#include <pthread.h>
#include <pthread/qos.h>
#include <stdlib.h>
#include <string.h>
#include <sys/uio.h>
#include <sys/ioctl.h>
#include <limits.h>
#include <stdint.h>
#include <stdarg.h>
#include <errno.h>
#include <mine/system.h>
#include <malloc/malloc.h>
#include "allocation_log.h"
#include "pthread_attr.h"
extern long mine_host_readv(int, const struct iovec *, int);
extern long mine_host_writev(int, const struct iovec *, int);
extern long mine_host_write(int, const void *, size_t);
extern long mine_host_read(int, void *, size_t);
extern int mine_host_close(int);
extern void *mine_host_malloc(size_t);
extern void *mine_host_calloc(size_t, size_t);
extern void *mine_host_realloc(void *, size_t);
extern void mine_host_free(void *);
extern int mine_host_try_free(void *);
extern uintptr_t mine_host_allocation_owner(const void *);
extern char *mine_host_getenv(const char *);
extern int *mine_host_error(void);
extern int mine_host_atexit(void (*)(void *), void *, void *, int);
extern void mine_host_finalize(void *);
extern void mine_host_exit(int, int) __attribute__((noreturn));
extern void mine_host_abort(void) __attribute__((noreturn));
extern void *mine_host_dlopen(const char *, int, const void *);
extern void *mine_host_dlsym(void *, const char *, const void *);
extern int mine_host_dlclose(void *);
extern char *mine_host_dlerror(void);
extern int mine_host_thread_create(pthread_t *, void *(*)(void *), void *, size_t, size_t, int);
extern int mine_host_thread_create_on_stack(pthread_t *, void *(*)(void *), void *,
                                           const struct mine_thread_stack *);
extern int mine_host_thread_create_scheduled(pthread_t *, void *(*)(void *), void *, size_t,
                                            size_t, int, const struct mine_thread_schedule *);
extern int mine_host_thread_create_qos(pthread_t *, void *(*)(void *), void *, size_t,
                                      size_t, int, qos_class_t, int);
extern int mine_host_thread_get_schedule(pthread_t, struct mine_thread_schedule *);
extern int mine_host_thread_set_schedule(pthread_t, const struct mine_thread_schedule *);
extern int mine_host_thread_join(pthread_t, void **);
extern int mine_host_thread_detach(pthread_t);
extern void mine_host_thread_exit(void *) __attribute__((noreturn));
extern pthread_t mine_host_thread_self(void);
extern pthread_t mine_host_main_thread(void);
extern int mine_host_thread_id(pthread_t, unsigned long long *);
extern int mine_host_thread_is_threaded(void);
extern int mine_host_thread_getname(pthread_t, char *, size_t);
extern int mine_host_thread_setname(const char *);
extern unsigned int mine_host_thread_port(pthread_t);
extern int mine_host_stack_info(pthread_t, void **, size_t *);
extern int mine_host_thread_is_exiting(void);
extern int mine_host_key_create(pthread_key_t *, void (*)(void *));
extern int mine_host_key_delete(pthread_key_t);
extern int mine_host_key_init(int, void (*)(void *));
extern int mine_host_set_specific(pthread_key_t, const void *);
extern void *mine_host_get_specific(pthread_key_t);
extern int mine_host_thread_cancel(pthread_t);
extern int mine_host_cancel_state(int, int *);
extern int mine_host_cancel_type(int, int *);
extern int mine_host_cancel_pending(void);
extern int mine_host_once_wait(unsigned int *);
extern void mine_host_once_wake(unsigned int *);
extern void mine_host_qsort(void *, size_t, size_t, int (*)(const void *, const void *));
extern void mine_host_qsort_with_context(void *, size_t, size_t,
                                       int (*)(const void *, const void *, void *), void *);
extern int mine_host_executable_path(char *, unsigned int *);
extern void mine_host_tlv(void);

int *__error(void) {
    return mine_host_error();
}
unsigned int pthread_mach_thread_np(pthread_t thread) {
    return mine_host_thread_port(thread);
}
extern pthread_t mine_host_thread_from_port(unsigned int);
pthread_t pthread_from_mach_thread_np(unsigned int port) {
    return mine_host_thread_from_port(port);
}
extern int mine_host_thread_time_constraint_parallelism(unsigned long);
int pthread_time_constraint_max_parallelism(unsigned long flags) {
    return mine_host_thread_time_constraint_parallelism(flags);
}
static long checked(long v) {
    if (v < 0) {
        errno = (int)-v;
        return -1;
    }
    return v;
}
extern int mine_host_winsize(int, void *);
extern int mine_dispatch_ioctl(int, unsigned long, void *);
int ioctl(int fd, unsigned long request, ...) {
    if (request != TIOCGWINSZ && request != TIOCSWINSZ && request != FIONBIO && request != FIONREAD) {
        errno = ENOTTY;
        return -1;
    }
    va_list args;
    va_start(args, request);
    if (request == TIOCSWINSZ) {
        const struct winsize *value = va_arg(args, const struct winsize *);
        va_end(args);
        return mine_dispatch_ioctl(fd, request, (void *)value);
    }
    if (request != TIOCGWINSZ) {
        int *value = va_arg(args, int *);
        va_end(args);
        return mine_dispatch_ioctl(fd, request, value);
    }
    struct winsize *out = va_arg(args, struct winsize *);
    va_end(args);
    return (int)checked(mine_host_winsize(fd, out));
}
ssize_t readv(int fd, const struct iovec *iov, int count) {
    pthread_testcancel();
    ssize_t r = checked(mine_host_readv(fd, iov, count));
    if (r < 0) pthread_testcancel();
    return r;
}
ssize_t writev(int fd, const struct iovec *iov, int count) {
    pthread_testcancel();
    ssize_t r = checked(mine_host_writev(fd, iov, count));
    if (r < 0) pthread_testcancel();
    return r;
}
ssize_t write(int fd, const void *p, size_t n) {
    pthread_testcancel();
    ssize_t r = checked(mine_host_write(fd, p, n));
    if (r < 0) pthread_testcancel();
    return r;
}
ssize_t read(int fd, void *p, size_t n) {
    pthread_testcancel();
    ssize_t r = checked(mine_host_read(fd, p, n));
    if (r < 0) pthread_testcancel();
    return r;
}
int close(int fd) {
    return (int)checked(mine_host_close(fd));
}
int close_nocancel(int fd) __asm("_close$NOCANCEL");
int close_nocancel(int fd) {
    return close(fd);
}
size_t strlen(const char *s) {
    size_t n = 0;
    while (s[n])
        ++n;
    return n;
}
int strcmp(const char *a, const char *b) {
    while (*a && *a == *b) {
        ++a;
        ++b;
    }
    return (unsigned char)*a - (unsigned char)*b;
}
char *strcpy(char *destination, const char *source) {
    char *start = destination;
    while ((*destination++ = *source++))
        ;
    return start;
}
char *strchr(const char *string, int character) {
    unsigned char byte = (unsigned char)character;
    for (;;) {
        if ((unsigned char)*string == byte)
            return (char *)string;
        if (!*string++)
            return NULL;
    }
}
char *strdup(const char *source) {
    size_t size = strlen(source) + 1;
    char *result = malloc(size);
    if (result)
        memcpy(result, source, size);
    return result;
}
void *memcpy(void *d, const void *s, size_t n) {
#if defined(__x86_64__)
    // x86-64 enters public functions with the direction flag clear.
    if (n >= 128) {
        void *destination = d;
        __asm__ volatile("rep movsb" : "+D"(destination), "+S"(s), "+c"(n) : : "memory");
        return d;
    }
    // Cover short ranges with two fixed-size, unaligned moves. Both loads
    // stay inside the source even when its last byte borders an unmapped page.
    unsigned char *dst = d;
    const unsigned char *src = s;
    if (n < 4) {
        if (n >= 2) {
            __builtin_memcpy_inline(dst, src, 2);
            dst[n - 1] = src[n - 1];
        } else if (n == 1) {
            dst[0] = src[0];
        }
    } else if (n >= 64) {
        __builtin_memcpy_inline(dst, src, 64);
        __builtin_memcpy_inline(dst + n - 64, src + n - 64, 64);
    } else if (n >= 32) {
        __builtin_memcpy_inline(dst, src, 32);
        __builtin_memcpy_inline(dst + n - 32, src + n - 32, 32);
    } else if (n >= 16) {
        __builtin_memcpy_inline(dst, src, 16);
        __builtin_memcpy_inline(dst + n - 16, src + n - 16, 16);
    } else if (n >= 8) {
        __builtin_memcpy_inline(dst, src, 8);
        __builtin_memcpy_inline(dst + n - 8, src + n - 8, 8);
    } else {
        __builtin_memcpy_inline(dst, src, 4);
        __builtin_memcpy_inline(dst + n - 4, src + n - 4, 4);
    }
#else
    unsigned char *a = d;
    const unsigned char *b = s;
    for (size_t i = 0; i < n; ++i)
        a[i] = b[i];
#endif
    return d;
}
void *memmove(void *d, const void *s, size_t n) {
    unsigned char *a = d;
    const unsigned char *b = s;
    if (a < b) {
        for (size_t i = 0; i < n; ++i)
            a[i] = b[i];
    } else {
        while (n) {
            --n;
            a[n] = b[n];
        }
    }
    return d;
}
void *memset(void *d, int c, size_t n) {
    unsigned char *a = d;
#if defined(__x86_64__)
    if (n >= 128) {
        __asm__ volatile("rep stosb" : "+D"(a), "+c"(n) : "a"((unsigned char)c) : "memory");
    } else if (n < 4) {
        if (n >= 2) {
            __builtin_memset_inline(a, c, 2);
            a[n - 1] = (unsigned char)c;
        } else if (n == 1) {
            a[0] = (unsigned char)c;
        }
    } else if (n >= 64) {
        __builtin_memset_inline(a, c, 64);
        __builtin_memset_inline(a + n - 64, c, 64);
    } else if (n >= 32) {
        __builtin_memset_inline(a, c, 32);
        __builtin_memset_inline(a + n - 32, c, 32);
    } else if (n >= 16) {
        __builtin_memset_inline(a, c, 16);
        __builtin_memset_inline(a + n - 16, c, 16);
    } else if (n >= 8) {
        __builtin_memset_inline(a, c, 8);
        __builtin_memset_inline(a + n - 8, c, 8);
    } else {
        __builtin_memset_inline(a, c, 4);
        __builtin_memset_inline(a + n - 4, c, 4);
    }
#else
    for (size_t i = 0; i < n; ++i)
        a[i] = (unsigned char)c;
#endif
    return d;
}
int memcmp(const void *a, const void *b, size_t n) {
    const unsigned char *x = a;
    const unsigned char *y = b;
    for (size_t i = 0; i < n; ++i)
        if (x[i] != y[i])
            return x[i] - y[i];
    return 0;
}
void *malloc(size_t n) {
    void *result = mine_host_malloc(n);
    mine_allocation_log(stack_logging_type_alloc, NULL, n, 0, (uintptr_t)result);
    return result;
}
void *calloc(size_t n, size_t size) {
    void *result = mine_host_calloc(n, size);
    mine_allocation_log(stack_logging_type_alloc | stack_logging_flag_cleared,
                         NULL, n * size, 0, (uintptr_t)result);
    return result;
}
void *realloc(void *p, size_t n) {
    if (p && !mine_host_allocation_owner(p)) {
        malloc_zone_t *zone = malloc_zone_from_ptr(p);
        if (!zone || !zone->realloc) abort();
        return malloc_zone_realloc(zone, p, n);
    }
    uintptr_t old = (uintptr_t)p;
    void *result = mine_host_realloc(p, n);
    mine_allocation_log(stack_logging_type_alloc | stack_logging_type_dealloc,
                         NULL, old, n, (uintptr_t)result);
    return result;
}
void *reallocf(void *pointer, size_t size) {
    void *result = realloc(pointer, size);
    if (!result && pointer && size) {
        int saved = errno;
        free(pointer);
        errno = saved;
    }
    return result;
}
void free(void *p) {
    if (!p)
        return;
    if (__atomic_load_n(&malloc_logger, __ATOMIC_RELAXED) == NULL && mine_host_try_free(p))
        return;
    if (p && !mine_host_allocation_owner(p)) {
        malloc_zone_t *zone = malloc_zone_from_ptr(p);
        if (!zone) abort();
        malloc_zone_free(zone, p);
        return;
    }
    if (p)
        mine_allocation_log(stack_logging_type_dealloc, NULL, (uintptr_t)p, 0, 0);
    mine_host_free(p);
}
char *getenv(const char *s) {
    return mine_host_getenv(s);
}
int atexit(void (*fn)(void)) {
    return mine_host_atexit((void (*)(void *))fn, NULL, NULL, 1);
}
int __cxa_atexit(void (*fn)(void *), void *arg, void *dso) {
    return mine_host_atexit(fn, arg, dso, 0);
}
void __cxa_finalize(void *dso) {
    mine_host_finalize(dso);
}
void exit(int status) {
    mine_host_exit(status, 1);
}
void _exit(int status) {
    mine_host_exit(status, 0);
}
void abort(void) {
    mine_host_abort();
}
void *dlopen(const char *name, int mode) {
    return mine_host_dlopen(name, mode, __builtin_return_address(0));
}
void *dlsym(void *h, const char *name) {
    return mine_host_dlsym(h, name, __builtin_return_address(0));
}
int dlclose(void *h) {
    return mine_host_dlclose(h);
}
char *dlerror(void) {
    return mine_host_dlerror();
}
static void copy_sched_param(struct sched_param *out, const struct mine_thread_schedule *source) {
    out->sched_priority = source->priority;
    memcpy(out->__opaque, &source->quantum, sizeof(source->quantum));
}
static void read_sched_param(struct mine_thread_schedule *out, const struct sched_param *source) {
    out->priority = source->sched_priority;
    memcpy(&out->quantum, source->__opaque, sizeof(out->quantum));
}
int pthread_getschedparam(pthread_t thread, int *policy, struct sched_param *param) {
    struct mine_thread_schedule schedule;
    int error = mine_host_thread_get_schedule(thread, &schedule);
    if (!error) {
        if (policy)
            *policy = schedule.policy;
        if (param)
            copy_sched_param(param, &schedule);
    }
    return error;
}
int pthread_setschedparam(pthread_t thread, int policy, const struct sched_param *param) {
    if (!param)
        return 22;
    struct mine_thread_schedule schedule = { .policy = policy };
    read_sched_param(&schedule, param);
    return mine_host_thread_set_schedule(thread, &schedule);
}
int pthread_create(pthread_t *t, const pthread_attr_t *attr, void *(*fn)(void *), void *arg) {
    struct thread_options options = default_thread_options;
    if (attr && thread_options(attr, &options))
        return 22;
    if (options.stack_base) {
        const struct mine_thread_stack stack = {options.stack_base, options.stack_size,
            options.detached, options.explicit_schedule, options.schedule, options.qos,
            options.relative_priority};
        return mine_host_thread_create_on_stack(t, fn, arg, &stack);
    }
    if (options.explicit_schedule)
        return mine_host_thread_create_scheduled(t, fn, arg, options.stack_size, options.guard_size,
                                                 options.detached, &options.schedule);
    if (options.qos != QOS_CLASS_UNSPECIFIED)
        return mine_host_thread_create_qos(t, fn, arg, options.stack_size, options.guard_size,
                                           options.detached, options.qos, options.relative_priority);
    return mine_host_thread_create(t, fn, arg, options.stack_size, options.guard_size,
                                   options.detached);
}
int pthread_join(pthread_t t, void **result) {
    pthread_testcancel();
    int error = mine_host_thread_join(t, result);
    if (error == -1)
        pthread_testcancel();
    return error;
}
int pthread_detach(pthread_t t) {
    return mine_host_thread_detach(t);
}
void pthread_exit(void *result) {
    mine_host_thread_exit(result);
}
pthread_t pthread_self(void) {
    return mine_host_thread_self();
}
int pthread_equal(pthread_t a, pthread_t b) {
    return a == b;
}
int pthread_main_np(void) {
    return pthread_self() == mine_host_main_thread();
}
pthread_t pthread_main_thread_np(void) {
    return mine_host_main_thread();
}
int pthread_threadid_np(pthread_t t, unsigned long long *value) {
    return mine_host_thread_id(t, value);
}
int pthread_is_threaded_np(void) {
    return mine_host_thread_is_threaded();
}
int pthread_getname_np(pthread_t thread, char *buffer, size_t capacity) {
    return mine_host_thread_getname(thread, buffer, capacity);
}
int pthread_setname_np(const char *name) {
    return mine_host_thread_setname(name);
}
size_t pthread_get_stacksize_np(pthread_t t) {
    void *top;
    size_t size;
    return mine_host_stack_info(t, &top, &size) ? 0 : size;
}
void *pthread_get_stackaddr_np(pthread_t t) {
    void *top;
    size_t size;
    return mine_host_stack_info(t, &top, &size) ? NULL : top;
}
int pthread_self_is_exiting_np(void) {
    return mine_host_thread_is_exiting();
}
int pthread_key_create(pthread_key_t *key, void (*destructor)(void *)) {
    return mine_host_key_create(key, destructor);
}
int pthread_key_delete(pthread_key_t key) {
    return mine_host_key_delete(key);
}
int pthread_key_init_np(int key, void (*destructor)(void *)) {
    return mine_host_key_init(key, destructor);
}
int pthread_setspecific(pthread_key_t key, const void *value) {
    return mine_host_set_specific(key, value);
}
void *pthread_getspecific(pthread_key_t key) {
    return mine_host_get_specific(key);
}
int pthread_cancel(pthread_t t) {
    return mine_host_thread_cancel(t);
}
int pthread_setcancelstate(int state, int *old) {
    return mine_host_cancel_state(state, old);
}
int pthread_setcanceltype(int type, int *old) {
    return mine_host_cancel_type(type, old);
}
void pthread_testcancel(void) {
    if (mine_host_cancel_pending())
        pthread_exit(PTHREAD_CANCELED);
}
static void once_abandon(void *value) {
    unsigned int *state = value;
    __atomic_store_n(state, 0, __ATOMIC_RELEASE);
    mine_host_once_wake(state);
}
int pthread_once(pthread_once_t *once, void (*initialize)(void)) {
    if (!once || !initialize || once->signature != 0x30b1bcba)
        return 22;
    unsigned int *state = (unsigned int *)once->opaque;
    for (;;) {
        unsigned int expected = 0;
        if (__atomic_compare_exchange_n(state, &expected, 1, 0, __ATOMIC_ACQUIRE, __ATOMIC_ACQUIRE))
            break;
        if (expected == 2)
            return 0;
        if (expected != 1)
            return 22;
        int error = mine_host_once_wait(state);
        if (error)
            return error;
    }
    pthread_cleanup_push(once_abandon, state);
    initialize();
    pthread_cleanup_pop(0);
    __atomic_store_n(state, 2, __ATOMIC_RELEASE);
    mine_host_once_wake(state);
    return 0;
}

void qsort(void *p, size_t count, size_t size, int (*cmp)(const void *, const void *)) {
    mine_host_qsort(p, count, size, cmp);
}
struct MineSortContext {
    void *value;
    int (*compare)(void *, const void *, const void *);
};
static int compare_sort_context(const void *left, const void *right, void *context) {
    struct MineSortContext *sort = context;
    return sort->compare(sort->value, left, right);
}
void qsort_r(void *base, size_t count, size_t size, void *context,
             int (*compare)(void *, const void *, const void *)) {
    struct MineSortContext sort = {context, compare};
    mine_host_qsort_with_context(base, count, size, compare_sort_context, &sort);
}
typedef int (^MineSortComparator)(const void *, const void *);
static int compare_sort_block(const void *left, const void *right, void *context) {
    MineSortComparator compare = (MineSortComparator)context;
    return compare(left, right);
}
void qsort_b(void *base, size_t count, size_t size, MineSortComparator compare) {
    mine_host_qsort_with_context(base, count, size, compare_sort_block, (void *)compare);
}
int _NSGetExecutablePath(char *p, unsigned int *size) {
    return mine_host_executable_path(p, size);
}
/* TLS descriptors are replaced with the preserving ELF thunk before execution. */
void _tlv_bootstrap(void) {
    mine_host_tlv();
}

typedef struct MineTlvDestructor {
    void (*fn)(void *);
    void *object;
    struct MineTlvDestructor *next;
} MineTlvDestructor;
static _Thread_local MineTlvDestructor *tlv_dtors;
static pthread_key_t tlv_key;
static pthread_once_t tlv_once = PTHREAD_ONCE_INIT;
static void tlv_run(void *unused) {
    (void)unused;
    while (tlv_dtors) {
        MineTlvDestructor *dtor = tlv_dtors;
        tlv_dtors = dtor->next;
        dtor->fn(dtor->object);
        free(dtor);
    }
}
static void tlv_init(void) {
    if (pthread_key_create(&tlv_key, tlv_run))
        abort();
}
void _tlv_atexit(void (*fn)(void *), void *object) {
    if (!fn)
        return;
    if (!tlv_dtors && (pthread_once(&tlv_once, tlv_init) ||
                      pthread_setspecific(tlv_key, (void *)1)))
        abort();
    MineTlvDestructor *dtor = malloc(sizeof(*dtor));
    if (!dtor)
        abort();
    dtor->fn = fn;
    dtor->object = object;
    dtor->next = tlv_dtors;
    tlv_dtors = dtor;
}
void __tlv_atexit(void (*fn)(void *), void *object) {
    _tlv_atexit(fn, object);
}
void _tlv_exit(void) {
    tlv_run(NULL);
}
