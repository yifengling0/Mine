/* SPDX-License-Identifier: MIT */
#include <crt_externs.h>
#include <errno.h>
#include <fcntl.h>
#include <libproc.h>
#include <locale.h>
#include <malloc/malloc.h>
#include <pthread.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <strings.h>
#include <time.h>
#include <unistd.h>
#define REQUIRE(x)                                                                                 \
    do {                                                                                           \
        if (!(x)) {                                                                                \
            fprintf(stderr, "process:%d: %s\n", __LINE__, #x);                                     \
            exit(1);                                                                               \
        }                                                                                          \
    } while (0)
extern int NXArgc;
extern char **NXArgv, *__progname;
extern int process_fixture_constructor_ok(char **);
extern char ***process_fixture_environment(void), ***process_fixture_argv(void);
extern char **process_fixture_progname(void);
extern int *process_fixture_argc(void);
extern char *process_fixture_getenv(const char *);
static void unexpected_exit(void) {
    write(1, "unexpected-finalizer\n", 21);
}
static void *environment_worker(void *argument) {
    char key[32], value[32];
    snprintf(key, sizeof(key), "MINE_CRT_WORKER_%ld", (long)argument);
    for (int i = 0; i < 150; ++i) {
        snprintf(value, sizeof(value), "%d", i);
        REQUIRE(!setenv(key, value, 1));
        REQUIRE(!strcmp(getenv(key), value));
        REQUIRE(!strcmp(process_fixture_getenv(key), value));
    }
    REQUIRE(!unsetenv(key) && !getenv(key));
    return NULL;
}
static void check_environment(void) {
    REQUIRE(process_fixture_environment() == _NSGetEnviron() && _NSGetEnviron() == &environ);
    REQUIRE(!strcmp(getenv("MINE_CRT_CONSTRUCTOR"), "ready"));
    char value[] = "copied";
    REQUIRE(!setenv("MINE_CRT_VALUE", value, 1));
    value[0] = 'X';
    REQUIRE(!strcmp(getenv("MINE_CRT_VALUE"), "copied"));
    REQUIRE(!setenv("MINE_CRT_VALUE", "ignored", 0));
    REQUIRE(!strcmp(getenv("MINE_CRT_VALUE=ignored-suffix"), "copied"));
    static char mutable[] = "MINE_CRT_VALUE=shared";
    REQUIRE(!putenv(mutable) && getenv("MINE_CRT_VALUE") == strchr(mutable, '=') + 1);
    mutable[15] = 'S';
    REQUIRE(!strcmp(process_fixture_getenv("MINE_CRT_VALUE"), "Shared"));
    errno = 73;
    REQUIRE(!getenv("MINE_CRT_MISSING") && errno == 73);
    REQUIRE(setenv("", "x", 1) == -1 && errno == EINVAL);
    REQUIRE(setenv("bad=name", "x", 1) == -1 && errno == EINVAL);
    REQUIRE(unsetenv("bad=name") == -1 && errno == EINVAL);
    REQUIRE(putenv("MINE_CRT_VALUE") == -1 && errno == EINVAL);
    REQUIRE(!strcmp(getenv("MINE_CRT_VALUE"), "Shared"));
    static char *foreign[] = {"MINE_DIRECT=one", "MINE_DUP=a", "MINE_DUP=b", "LANG=C.UTF-8", NULL};
    *_NSGetEnviron() = foreign;
    REQUIRE(environ == foreign && !getenv("MINE_CRT_INITIAL"));
    REQUIRE(!strcmp(process_fixture_getenv("MINE_DIRECT"), "one"));
    REQUIRE(setlocale(LC_ALL, "") && MB_CUR_MAX == 4);
    REQUIRE(!unsetenv("MINE_DUP") && !getenv("MINE_DUP"));
    REQUIRE(!setenv("MINE_DIRECT", "two", 1));
    REQUIRE(!strcmp(process_fixture_getenv("MINE_DIRECT"), "two"));
    pthread_t workers[4];
    for (long i = 0; i < 4; ++i)
        REQUIRE(!pthread_create(workers + i, NULL, environment_worker, (void *)i));
    for (int i = 0; i < 4; ++i)
        REQUIRE(!pthread_join(workers[i], NULL));
    *_NSGetEnviron() = NULL;
    REQUIRE(!getenv("MINE_DIRECT") && !unsetenv("MINE_DIRECT"));
    REQUIRE(!setenv("MINE_EMPTY", "restored", 1) && environ && environ[0] && !environ[1]);
    REQUIRE(!strcmp(getenv("MINE_EMPTY"), "restored"));
}
static void check_identity_and_file(void) {
    char buffer[4096];
    int fd = open("/proc/self/status", O_RDONLY);
    REQUIRE(fd >= 0);
    ssize_t count = read(fd, buffer, sizeof(buffer) - 1);
    REQUIRE(count > 0 && !close(fd));
    buffer[count] = 0;
    int pid, parent;
    unsigned uid, euid, gid, egid;
    REQUIRE(sscanf(strstr(buffer, "\nPid:"), "\nPid:\t%d", &pid) == 1);
    REQUIRE(sscanf(strstr(buffer, "\nPPid:"), "\nPPid:\t%d", &parent) == 1);
    REQUIRE(sscanf(strstr(buffer, "\nUid:"), "\nUid:\t%u\t%u", &uid, &euid) == 2);
    REQUIRE(sscanf(strstr(buffer, "\nGid:"), "\nGid:\t%u\t%u", &gid, &egid) == 2);
    REQUIRE(pid == getpid() && parent == getppid() && uid == getuid() && euid == geteuid());
    REQUIRE(gid == getgid() && egid == getegid());
    int capacity = proc_listpids(PROC_PPID_ONLY, (uint32_t)parent, NULL, 0);
    REQUIRE(capacity >= sizeof(pid_t));
    pid_t *children = malloc((size_t)capacity);
    REQUIRE(children);
    int found = 0;
    int childCount = proc_listchildpids(parent, children, capacity);
    REQUIRE(childCount > 0 && childCount <= capacity / (int)sizeof(pid_t));
    for (int i = 0; i < childCount; ++i)
        if (children[i] == pid) found = 1;
    REQUIRE(found);
    free(children);
    fd = open("/proc/self/auxv", O_RDONLY);
    REQUIRE(fd >= 0);
    uint64_t pair[2], secure = 0;
    while (read(fd, pair, sizeof(pair)) == sizeof(pair))
        if (pair[0] == 23)
            secure = pair[1]; /* Linux AT_SECURE, independent host evidence. */
    REQUIRE(!close(fd) && issetugid() == !!(secure || uid != euid || gid != egid));
    char path[] = "/tmp/mine-pread-XXXXXX";
    fd = mkstemp(path);
    REQUIRE(fd >= 0 && !unlink(path));
    REQUIRE(write(fd, "abcdef", 6) == 6 && lseek(fd, 2, SEEK_SET) == 2);
    REQUIRE(pread(fd, buffer, 4, 1) == 4 && !memcmp(buffer, "bcde", 4));
    REQUIRE(lseek(fd, 0, SEEK_CUR) == 2 && pread(fd, buffer, 1, 6) == 0);
    REQUIRE(pread(fd, buffer, 0, 0) == 0);
    REQUIRE(pread(fd, buffer, 1, -1) == -1 && errno == EINVAL);
    REQUIRE(pread(-1, buffer, 1, 0) == -1 && errno == EBADF);
    off_t distant = (off_t)5 << 30;
    REQUIRE(lseek(fd, distant, SEEK_SET) == distant && write(fd, "Z", 1) == 1);
    REQUIRE(pread(fd, buffer, 1, distant) == 1 && buffer[0] == 'Z');
    REQUIRE(lseek(fd, 0, SEEK_CUR) == distant + 1 && !close(fd));
}
static void check_clock_and_helpers(void) {
    int clocks[] = {CLOCK_REALTIME,   CLOCK_MONOTONIC,          CLOCK_MONOTONIC_RAW,
                    CLOCK_UPTIME_RAW, CLOCK_PROCESS_CPUTIME_ID, CLOCK_THREAD_CPUTIME_ID};
    for (unsigned i = 0; i < sizeof(clocks) / sizeof(clocks[0]); ++i) {
        struct timespec before, after;
        REQUIRE(!clock_gettime(clocks[i], &before));
        uint64_t value = clock_gettime_nsec_np(clocks[i]);
        REQUIRE(value && !clock_gettime(clocks[i], &after));
        REQUIRE(value >= (uint64_t)before.tv_sec * 1000000000 + before.tv_nsec);
        REQUIRE(value <= (uint64_t)after.tv_sec * 1000000000 + after.tv_nsec);
    }
    errno = 73;
    REQUIRE(clock_gettime_nsec_np(CLOCK_THREAD_CPUTIME_ID) && errno == 73);
    REQUIRE(!clock_gettime_nsec_np(-1) && errno == EINVAL);
    char text[16] = "abcdefgh";
    bcopy(text, text + 2, 6);
    REQUIRE(!memcmp(text, "ababcdef", 8));
    bcopy(text + 2, text, 6);
    REQUIRE(!memcmp(text, "abcdef", 6));
    text[3] = '!';
    REQUIRE(strlcpy(text, "hello", 3) == 5 && !memcmp(text, "he\0!", 4));
    REQUIRE(strlcpy(NULL, "length", 0) == 6);
    REQUIRE(strlcpy(text, "", 1) == 0 && !text[0]);
    REQUIRE(fls(0) == 0 && fls(1) == 1 && fls(-1) == 32 && fls((int)0x80000000u) == 32);
    for (unsigned i = 0; i < 31; ++i)
        REQUIRE(fls((int)(1u << i)) == (int)i + 1);
    malloc_statistics_t before, after;
    malloc_zone_statistics(malloc_default_zone(), &before);
    char *memory = reallocf(NULL, 40);
    REQUIRE(memory);
    strcpy(memory, "preserved");
    memory = reallocf(memory, 80);
    REQUIRE(memory && !strcmp(memory, "preserved"));
    REQUIRE(!reallocf(memory, SIZE_MAX) && errno == ENOMEM);
    malloc_zone_statistics(malloc_default_zone(), &after);
    REQUIRE(after.blocks_in_use == before.blocks_in_use);
    memory = malloc(10);
    REQUIRE(memory && (memory = reallocf(memory, 0)) && malloc_size(memory));
    free(memory);
}
int main(int argc, char **argv, char **envp) {
    REQUIRE(argc == 2 && process_fixture_constructor_ok(envp));
    REQUIRE(_NSGetArgc() == &NXArgc && _NSGetArgv() == &NXArgv && NXArgc == argc && NXArgv == argv);
    REQUIRE(process_fixture_argc() == _NSGetArgc() && process_fixture_argv() == _NSGetArgv());
    REQUIRE(process_fixture_progname() == &__progname && getprogname() == __progname);
    if (!strcmp(argv[1], "_Exit")) {
        static char output[128];
        REQUIRE(!atexit(unexpected_exit) && !setvbuf(stdout, output, _IOFBF, sizeof(output)));
        fputs("unflushed", stdout);
        _Exit(29);
    }
    REQUIRE(!strcmp(argv[1], "argument"));
    char changed[] = "changed";
    *_NSGetProgname() = changed;
    REQUIRE(getprogname() == changed && *process_fixture_progname() == changed);
    check_environment();
    check_identity_and_file();
    check_clock_and_helpers();
    puts("process:crt constructors environment identity pread64 clocks libc-ownership");
    return 0;
}
