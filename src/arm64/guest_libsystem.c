/* SPDX-License-Identifier: MIT */
#include <stddef.h>
#include <stdint.h>
#include <inttypes.h>
#include <stdlib.h>
#include <sched.h>
#include <stdarg.h>
#include <errno.h>
#include <fcntl.h>
#include <libproc.h>
#include <pthread.h>
#include <mach/mach.h>
#include <mach/vm_param.h>
#include <sys/stat.h>
#include <sys/time.h>
#include <time.h>
#include <unistd.h>
#include <wchar.h>
#include <mine/guest_identity.h>
#include "../system/allocation_log.inc"

extern int *mine_host_arm64_error(void);
extern void *mine_host_arm64_malloc(size_t);
extern void *mine_host_arm64_calloc(size_t, size_t);
extern void *mine_host_arm64_realloc(void *, size_t);
extern void mine_host_arm64_free(void *);
extern size_t mine_host_arm64_malloc_size(const void *);
extern int mine_host_arm64_posix_memalign(void **, size_t, size_t);
extern void *mine_host_arm64_memcpy(void *, const void *, size_t);
extern void *mine_host_arm64_memmove(void *, const void *, size_t);
extern void *mine_host_arm64_memset(void *, int, size_t);
extern int mine_host_arm64_memcmp(const void *, const void *, size_t);
extern size_t mine_host_arm64_strlen(const char *);
extern char **environ;
extern char *mine_host_arm64_getenv(const char *, char **);
extern long mine_host_arm64_read(int, void *, size_t);
extern long mine_host_arm64_write(int, const void *, size_t);
extern int mine_host_arm64_pipe(int *);
extern int mine_host_arm64_ulock_wait(uint32_t, void *, uint64_t, uint32_t);
extern int mine_host_arm64_ulock_wake(uint32_t, void *, uint64_t);
extern int mine_host_arm64_openat(int, const char *, int, unsigned);
extern int mine_host_arm64_stat_at(int, const char *, struct stat *, int);
extern ssize_t mine_host_arm64_pread(int, void *, size_t, off_t);
extern ssize_t mine_host_arm64_pwrite(int, const void *, size_t, off_t);
extern off_t mine_host_arm64_lseek(int, off_t, int);
extern int mine_host_arm64_ftruncate(int, off_t);
extern int mine_host_arm64_fsync(int);
extern int mine_host_arm64_issetugid(void);
extern long mine_host_arm64_sysconf(int);
extern int mine_host_arm64_close(int);
extern int mine_host_arm64_dup(int);
extern int mine_host_arm64_dup2(int, int);
extern int mine_host_arm64_getpid(void);
extern int mine_host_arm64_getppid(void);
extern unsigned mine_host_arm64_getuid(void);
extern unsigned mine_host_arm64_geteuid(void);
extern unsigned mine_host_arm64_getgid(void);
extern unsigned mine_host_arm64_getegid(void);
extern int mine_host_arm64_isatty(int);
extern int mine_host_arm64_entropy(void *, size_t);
extern int mine_host_arm64_atexit(uintptr_t, void *, void *, int);
extern void mine_host_arm64_finalize(void *);
extern void *mine_host_arm64_dlsym(void *, const char *, int);
extern uintptr_t mine_host_arm64_authenticate_callback(uintptr_t);
extern int mine_host_arm64_dlclose(void *);
extern char *mine_host_arm64_dlerror(void);
extern int mine_host_arm64_executable_path(char *, unsigned int *);
extern int mine_host_arm64_nanosleep(const struct timespec *, struct timespec *);
extern int mine_host_arm64_gettimeofday(struct timeval *, void *);
extern int mine_host_arm64_sched_yield(void);
extern uint64_t mine_host_arm64_parse_integer(const char *, char **, int, int);
extern uint64_t mine_host_arm64_parse_wide_integer(const wchar_t *, wchar_t **, int, int);
extern uint64_t mine_host_arm64_parse_real(const void *, void *, int, int);
extern _Noreturn void mine_host_arm64_abort(void);
extern _Noreturn void mine_host_arm64_exit(int, int);

int *__error(void) { return mine_host_arm64_error(); }
void *malloc(size_t size) {
    void *result = mine_host_arm64_malloc(size);
    mine_allocation_log(stack_logging_type_alloc, NULL, size, 0, (uintptr_t)result);
    return result;
}
void *calloc(size_t count, size_t size) {
    void *result = mine_host_arm64_calloc(count, size);
    mine_allocation_log(stack_logging_type_alloc | stack_logging_flag_cleared, NULL,
                        count * size, 0, (uintptr_t)result);
    return result;
}
void *realloc(void *address, size_t size) {
    const uintptr_t old = (uintptr_t)address;
    void *result = mine_host_arm64_realloc(address, size);
    mine_allocation_log(stack_logging_type_alloc | stack_logging_type_dealloc, NULL,
                        old, size, (uintptr_t)result);
    return result;
}
void free(void *address) {
    if (!address)
        return;
    mine_allocation_log(stack_logging_type_dealloc, NULL, (uintptr_t)address, 0, 0);
    mine_host_arm64_free(address);
}
size_t malloc_size(const void *address) { return mine_host_arm64_malloc_size(address); }
extern size_t mine_host_arm64_malloc_good_size(size_t);
size_t malloc_good_size(size_t size) { return mine_host_arm64_malloc_good_size(size); }
int posix_memalign(void **result, size_t alignment, size_t size) {
    return mine_host_arm64_posix_memalign(result, alignment, size);
}
void *reallocf(void *address, size_t size) {
    void *result = realloc(address, size);
    if (!result) free(address);
    return result;
}
void *memcpy(void *out, const void *in, size_t size) { return mine_host_arm64_memcpy(out, in, size); }
void *memmove(void *out, const void *in, size_t size) { return mine_host_arm64_memmove(out, in, size); }
void *memset(void *out, int c, size_t size) { return mine_host_arm64_memset(out, c, size); }
int memcmp(const void *left, const void *right, size_t size) {
    return mine_host_arm64_memcmp(left, right, size);
}
size_t strlen(const char *text) { return mine_host_arm64_strlen(text); }
char *getenv(const char *name) { return mine_host_arm64_getenv(name,environ); }
long read(int fd, void *out, size_t size) {
    long result = mine_host_arm64_read(fd, out, size);
    if (result < 0 && errno == EINTR) pthread_testcancel();
    return result;
}
long write(int fd, const void *in, size_t size) {
    long result = mine_host_arm64_write(fd, in, size);
    if (result < 0 && errno == EINTR) pthread_testcancel();
    return result;
}
int pipe(int descriptors[2]) { return mine_host_arm64_pipe(descriptors); }
int __ulock_wait(uint32_t op, void *address, uint64_t value, uint32_t timeout) {
    return mine_host_arm64_ulock_wait(op, address, value, timeout);
}
int __ulock_wake(uint32_t op, void *address, uint64_t value) {
    return mine_host_arm64_ulock_wake(op, address, value);
}
static unsigned fileMode(int flags, va_list arguments) {
    return flags & O_CREAT ? (unsigned)va_arg(arguments, int) : 0;
}
int open(const char *path, int flags, ...) {
    va_list arguments;
    va_start(arguments, flags);
    unsigned mode = fileMode(flags, arguments);
    va_end(arguments);
    return mine_host_arm64_openat(AT_FDCWD, path, flags, mode);
}
int openat(int directory, const char *path, int flags, ...) {
    va_list arguments;
    va_start(arguments, flags);
    unsigned mode = fileMode(flags, arguments);
    va_end(arguments);
    return mine_host_arm64_openat(directory, path, flags, mode);
}
int creat(const char *path, mode_t mode) {
    return mine_host_arm64_openat(AT_FDCWD, path, O_WRONLY | O_TRUNC | O_CREAT, mode);
}
int stat(const char *path, struct stat *out) {
    return mine_host_arm64_stat_at(AT_FDCWD, path, out, 0);
}
int lstat(const char *path, struct stat *out) {
    return mine_host_arm64_stat_at(AT_FDCWD, path, out, AT_SYMLINK_NOFOLLOW);
}
int fstat(int fd, struct stat *out) { return mine_host_arm64_stat_at(fd, NULL, out, 0); }
int fstatat(int fd, const char *path, struct stat *out, int flags) {
    return mine_host_arm64_stat_at(fd, path, out, flags);
}
ssize_t pread(int fd, void *out, size_t size, off_t offset) {
    return mine_host_arm64_pread(fd, out, size, offset);
}
ssize_t pwrite(int fd, const void *data, size_t size, off_t offset) {
    return mine_host_arm64_pwrite(fd, data, size, offset);
}
off_t lseek(int fd, off_t offset, int origin) {
    return mine_host_arm64_lseek(fd, offset, origin);
}
int ftruncate(int fd, off_t size) { return mine_host_arm64_ftruncate(fd, size); }
int fsync(int fd) { return mine_host_arm64_fsync(fd); }
int issetugid(void) { return mine_host_arm64_issetugid(); }
extern unsigned int mine_host_arm64_alarm(unsigned int);
unsigned int alarm(unsigned int seconds) { return mine_host_arm64_alarm(seconds); }

extern int mine_host_arm64_gethostuuid(unsigned char[16]);
int gethostuuid(unsigned char id[16], const struct timespec *wait) {
    (void)wait;
    if (!id) { errno = EINVAL; return -1; }
    return mine_host_arm64_gethostuuid(id);
}
int close(int fd) { return mine_host_arm64_close(fd); }
int close_nocancel(int fd) __asm("_close$NOCANCEL");
int close_nocancel(int fd) { return close(fd); }
int dup(int fd) { return mine_host_arm64_dup(fd); }
int dup2(int fd, int target) {
    if (target < 0) { errno = EBADF; return -1; }
    return mine_host_arm64_dup2(fd, target);
}
int getpid(void) { return mine_host_arm64_getpid(); }
int getppid(void) { return mine_host_arm64_getppid(); }
extern int mine_host_arm64_proc_name(int, void *, uint32_t);
extern int mine_host_arm64_proc_pidinfo(int, int, uint64_t, void *, int);
extern int mine_host_arm64_proc_pid_rusage(int, int, void *) __attribute__((weak_import));
extern int mine_host_arm64_proc_pidpath(int, void *, uint32_t);
extern int mine_host_arm64_proc_listpids(uint32_t, uint32_t, void *, int);
int proc_name(int pid, void *buffer, uint32_t buffersize) {
    return mine_host_arm64_proc_name(pid, buffer, buffersize);
}
int proc_pidinfo(int pid, int flavor, uint64_t arg, void *buffer, int buffersize) {
    return mine_host_arm64_proc_pidinfo(pid, flavor, arg, buffer, buffersize);
}
int proc_pid_rusage(int pid, int flavor, rusage_info_t *buffer) {
    if (mine_host_arm64_proc_pid_rusage) return mine_host_arm64_proc_pid_rusage(pid, flavor, buffer);
    errno = ENOTSUP;
    return -1;
}
int proc_pidpath(int pid, void *buffer, uint32_t buffersize) {
    return mine_host_arm64_proc_pidpath(pid, buffer, buffersize);
}
int proc_listpids(uint32_t type, uint32_t typeinfo, void *buffer, int buffersize) {
    return mine_host_arm64_proc_listpids(type, typeinfo, buffer, buffersize);
}
int proc_listallpids(void *buffer, int buffersize) {
    return proc_listpids(PROC_ALL_PIDS, 0, buffer, buffersize) / (int)sizeof(pid_t);
}
int proc_listpgrppids(pid_t pgrpid, void *buffer, int buffersize) {
    return proc_listpids(PROC_PGRP_ONLY, (uint32_t)pgrpid, buffer, buffersize) / (int)sizeof(pid_t);
}
int proc_listchildpids(pid_t ppid, void *buffer, int buffersize) {
    return proc_listpids(PROC_PPID_ONLY, (uint32_t)ppid, buffer, buffersize) / (int)sizeof(pid_t);
}
unsigned getuid(void) { return mine_host_arm64_getuid(); }
unsigned geteuid(void) { return mine_host_arm64_geteuid(); }
unsigned getgid(void) { return mine_host_arm64_getgid(); }
unsigned getegid(void) { return mine_host_arm64_getegid(); }
int isatty(int fd) { return mine_host_arm64_isatty(fd); }
long sysconf(int name) { return name == _SC_PAGESIZE ? PAGE_SIZE : mine_host_arm64_sysconf(name); }
int getentropy(void *bytes, size_t size) { return mine_host_arm64_entropy(bytes, size); }
int nanosleep(const struct timespec *request, struct timespec *remaining) {
    return mine_host_arm64_nanosleep(request, remaining);
}
int gettimeofday(struct timeval *value, void *zone) {
    return mine_host_arm64_gettimeofday(value, zone);
}
int sched_yield(void) { return mine_host_arm64_sched_yield(); }
#include <ctype.h>
int isprint(int c) { return c>=0 && c<=255 && __maskrune(c,_CTYPE_R); }
int ispunct(int c) { return c>=0 && c<=255 && __maskrune(c,_CTYPE_P); }
int isalpha(int c) { return c>=0 && c<=255 && __maskrune(c,_CTYPE_A); }
int islower(int c) { return c>=0 && c<=255 && __maskrune(c,_CTYPE_L); }
int isupper(int c) { return c>=0 && c<=255 && __maskrune(c,_CTYPE_U); }
int isblank(int c) { return c >= 0 && c <= 255 && __maskrune(c, _CTYPE_B); }
int iscntrl(int c) { return c >= 0 && c <= 255 && __maskrune(c, _CTYPE_C); }
int isgraph(int c) { return c >= 0 && c <= 255 && __maskrune(c, _CTYPE_G); }
int isascii(int c) { return (unsigned)c < 128; }
int toascii(int c) { return c & 127; }
int isdigit(int c) { return (unsigned)c - '0' <= 9; }
int isalnum(int c) { return isdigit(c) || ((unsigned)c | 32u) - 'a' <= 25; }
int isspace(int c) { return c == ' ' || (unsigned)c - '\t' <= '\r' - '\t'; }
int isxdigit(int c) { return isdigit(c) || ((unsigned)c | 32u) - 'a' <= 5; }
int tolower(int c) { return (unsigned)c - 'A' <= 25 ? c + 32 : c; }
int toupper(int c) { return (unsigned)c - 'a' <= 25 ? c - 32 : c; }
long strtol(const char *text, char **end, int base) {
    return (long)mine_host_arm64_parse_integer(text, end, base, 1);
}
int atoi(const char *text) { return (int)strtol(text, NULL, 10); }
long atol(const char *text) { return strtol(text, NULL, 10); }
long long atoll(const char *text) { return (long long)strtol(text, NULL, 10); }
int abs(int value) { return value < 0 ? -value : value; }
long labs(long value) { return value < 0 ? -value : value; }
long long llabs(long long value) { return value < 0 ? -value : value; }
unsigned long strtoul(const char *text, char **end, int base) {
    return mine_host_arm64_parse_integer(text, end, base, 0);
}
long long strtoll(const char *text, char **end, int base) { return strtol(text, end, base); }
unsigned long long strtoull(const char *text, char **end, int base) { return strtoul(text, end, base); }
intmax_t strtoimax(const char *text, char **end, int base) { return strtoll(text, end, base); }
uintmax_t strtoumax(const char *text, char **end, int base) { return strtoull(text, end, base); }
long wcstol(const wchar_t *text, wchar_t **end, int base) {
    return (long)mine_host_arm64_parse_wide_integer(text, end, base, 1);
}
unsigned long wcstoul(const wchar_t *text, wchar_t **end, int base) {
    return mine_host_arm64_parse_wide_integer(text, end, base, 0);
}
long long wcstoll(const wchar_t *text, wchar_t **end, int base) { return wcstol(text, end, base); }
unsigned long long wcstoull(const wchar_t *text, wchar_t **end, int base) {
    return wcstoul(text, end, base);
}
float strtof(const char *text, char **end) {
    return __builtin_bit_cast(float, (uint32_t)mine_host_arm64_parse_real(text, end, 0, 1));
}
double strtod(const char *text, char **end) {
    return __builtin_bit_cast(double, mine_host_arm64_parse_real(text, end, 0, 0));
}
long double strtold(const char *text, char **end) { return strtod(text, end); }
float wcstof(const wchar_t *text, wchar_t **end) {
    return __builtin_bit_cast(float, (uint32_t)mine_host_arm64_parse_real(text, end, 1, 1));
}
double wcstod(const wchar_t *text, wchar_t **end) {
    return __builtin_bit_cast(double, mine_host_arm64_parse_real(text, end, 1, 0));
}
long double wcstold(const wchar_t *text, wchar_t **end) { return wcstod(text, end); }
_Noreturn void abort(void) { mine_host_arm64_abort(); }
_Noreturn void __assert_rtn(const char *function, const char *file, int line, const char *expression) {
    (void)line;
    write(2, "Assertion failed: ", 18);
    write(2, expression, strlen(expression));
    if (function) { write(2, " in ", 4); write(2, function, strlen(function)); }
    if (file) { write(2, " at ", 4); write(2, file, strlen(file)); }
    write(2, "\n", 1);
    abort();
}
_Noreturn void _exit(int status) { mine_host_arm64_exit(status, 0); }
_Noreturn void _Exit(int status) { _exit(status); }
_Noreturn void exit(int status) { mine_host_arm64_exit(status, 1); }
int atexit(void (*function)(void)) {
    return mine_host_arm64_atexit((uintptr_t)function, NULL, NULL, 1);
}
int __cxa_atexit(void (*function)(void *), void *argument, void *dso) {
    return mine_host_arm64_atexit((uintptr_t)function, argument, dso, 0);
}
void __cxa_finalize(void *dso) { mine_host_arm64_finalize(dso); }
void *dlsym(void *handle, const char *name) { return mine_host_arm64_dlsym(handle, name, 0); }
void *mine_arm64e_dlsym(void *handle, const char *name) { return mine_host_arm64_dlsym(handle, name, 1); }
void mine_arm64e_dyld_register_func_for_add_image(void (*callback)(const void *, long)) {
    uintptr_t entry = mine_host_arm64_authenticate_callback((uintptr_t)callback);
    _dyld_register_func_for_add_image((void (*)(const void *, long))entry);
}
void mine_arm64e_dyld_register_func_for_remove_image(void (*callback)(const struct mach_header *, long)) {
    uintptr_t entry = mine_host_arm64_authenticate_callback((uintptr_t)callback);
    _dyld_register_func_for_remove_image((void (*)(const struct mach_header *, long))entry);
}
int dlclose(void *handle) { return mine_host_arm64_dlclose(handle); }
char *dlerror(void) { return mine_host_arm64_dlerror(); }
int _NSGetExecutablePath(char *path, unsigned int *size) {
    return size ? mine_host_arm64_executable_path(path, size) : -1;
}
struct ThreadDestructor {
    void (*function)(void *);
    void *object;
    struct ThreadDestructor *next;
};
static _Thread_local struct ThreadDestructor *threadDestructors;
void _tlv_atexit(void (*function)(void *), void *object) {
    if (!function) return;
    struct ThreadDestructor *entry = malloc(sizeof(*entry));
    if (!entry) abort();
    *entry = (struct ThreadDestructor){function, object, threadDestructors};
    threadDestructors = entry;
}
void __tlv_atexit(void (*function)(void *), void *object) {
    _tlv_atexit(function, object);
}
int mine_arm64e_atexit(void (*function)(void)) {
    uintptr_t entry = mine_host_arm64_authenticate_callback((uintptr_t)function);
    return atexit((void (*)(void))entry);
}
int mine_arm64e_cxa_atexit(void (*function)(void *), void *argument, void *dso) {
    uintptr_t entry = mine_host_arm64_authenticate_callback((uintptr_t)function);
    return __cxa_atexit((void (*)(void *))entry, argument, dso);
}
void mine_arm64e_tlv_atexit(void (*function)(void *), void *object) {
    uintptr_t entry = mine_host_arm64_authenticate_callback((uintptr_t)function);
    _tlv_atexit((void (*)(void *))entry, object);
}
void mine_arm64e_qsort(void *base, size_t count, size_t size, int (*compare)(const void *, const void *)) {
    uintptr_t entry = mine_host_arm64_authenticate_callback((uintptr_t)compare);
    qsort(base, count, size, (int (*)(const void *, const void *))entry);
}
void *mine_arm64e_bsearch(const void *key, const void *base, size_t count, size_t size,
                         int (*compare)(const void *, const void *)) {
    uintptr_t entry = mine_host_arm64_authenticate_callback((uintptr_t)compare);
    return bsearch(key, base, count, size, (int (*)(const void *, const void *))entry);
}
void _tlv_exit(void) {
    while (threadDestructors) {
        struct ThreadDestructor *entry = threadDestructors;
        threadDestructors = entry->next;
        void (*function)(void *) = entry->function;
        void *object = entry->object;
        free(entry);
        function(object);
    }
}
extern void mine_arm64_pthread_finish(void);
// A thread exit runs pthread key destructors. Process exit invokes _tlv_exit
// for the current thread's C++ objects and then runs process-wide finalizers.
void mine_arm64_thread_finish(void) {
    _tlv_exit();
    mine_arm64_pthread_finish();
}
_Noreturn void __stack_chk_fail(void) { abort(); }

uintptr_t __stack_chk_guard;
static int argumentCount;
static char **argumentVector;
char *__progname;
char **environ;
int *_NSGetArgc(void) { return &argumentCount; }
char ***_NSGetArgv(void) { return &argumentVector; }
char ***_NSGetEnviron(void) { return &environ; }
void mine_libsystem_init(int argc, char **argv, char **envp);
char **_NSGetProgname(void) { return &__progname; }
const char *getprogname(void) { return __progname; }
extern void mine_arm64_stdio_init(void);
extern void mine_initialize_runes(void);
void mine_libsystem_init(int argc, char **argv, char **envp) {
    if (argumentVector) return;
    argumentCount = argc;
    argumentVector = argv;
    environ = envp;
    __progname = argc > 0 ? argv[0] : "";
    for (char *scan = __progname; *scan; ++scan)
        if (*scan == '/') __progname = scan + 1;
    if (task_get_bootstrap_port(mach_task_self(), &bootstrap_port) != KERN_SUCCESS) abort();
    mine_initialize_runes();
    mine_arm64_stdio_init();
}
__attribute__((constructor)) static void initializeVectors(int argc, char **argv, char **envp) {
    mine_libsystem_init(argc, argv, envp);
}
__attribute__((constructor)) static void initializeStackGuard(void) {
    if (getentropy(&__stack_chk_guard, sizeof(__stack_chk_guard)))
        abort();
    __stack_chk_guard &= ~(uintptr_t)255;
}

int strcmp(const char *left, const char *right) {
    while (*left && *left == *right) {
        ++left;
        ++right;
    }
    return (unsigned char)*left - (unsigned char)*right;
}
static unsigned char lowercase(unsigned char c) {
    return c >= 'A' && c <= 'Z' ? c + ('a' - 'A') : c;
}
int strncasecmp(const char *left, const char *right, size_t size) {
    for (size_t i = 0; i < size; ++i) {
        int difference = lowercase(left[i]) - lowercase(right[i]);
        if (difference || !left[i])
            return difference;
    }
    return 0;
}
char *strcpy(char *destination, const char *source) {
    return memcpy(destination, source, strlen(source) + 1);
}
char *strchr(const char *text, int character) {
    do {
        if ((unsigned char)*text == (unsigned char)character)
            return (char *)text;
    } while (*text++);
    return NULL;
}
char *strdup(const char *source) {
    size_t size = strlen(source) + 1;
    char *copy = malloc(size);
    return copy ? memcpy(copy, source, size) : NULL;
}

#include <locale.h>
extern int mine_host_arm64_localeconv(locale_t,struct lconv *);
extern locale_t mine_host_arm64_current_locale(void);
extern unsigned mine_host_arm64_umask(unsigned);
mode_t umask(mode_t mode){return (mode_t)mine_host_arm64_umask(mode);}
struct lconv *localeconv_l(locale_t locale){
    static __thread struct lconv result;
    return mine_host_arm64_localeconv(locale,&result) ? NULL : &result;
}
struct lconv *localeconv(void){return localeconv_l(mine_host_arm64_current_locale());}
