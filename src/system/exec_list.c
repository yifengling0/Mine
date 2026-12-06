/* SPDX-License-Identifier: MIT */
#include <errno.h>
#include <stdarg.h>
#include <unistd.h>

// The exec family must remain usable after a multithreaded fork.
static int exec_list(const char *path, const char *first, va_list args,
                     int search, int explicit_environment) {
    va_list count_args;
    va_copy(count_args, args);
    size_t count = first != NULL;
    if (first)
        while (va_arg(count_args, const char *)) {
            if (++count == 65536) {
                va_end(count_args);
                errno = E2BIG;
                return -1;
            }
        }
    va_end(count_args);
    char *argv[count + 1];
    if (first) {
        argv[0] = (char *)first;
        for (size_t index = 1; index <= count; ++index)
            argv[index] = va_arg(args, char *);
    } else
        argv[0] = NULL;
    char *const *envp = explicit_environment ? va_arg(args, char *const *) : environ;
    return search ? execvp(path, argv) : execve(path, argv, envp);
}

#define EXEC_LIST(name, search, envp) \
int name(const char *path, const char *first, ...) { \
    va_list args; \
    va_start(args, first); \
    int result = exec_list(path, first, args, search, envp); \
    va_end(args); \
    return result; \
}
EXEC_LIST(execl, 0, 0)
EXEC_LIST(execlp, 1, 0)
EXEC_LIST(execle, 0, 1)
#undef EXEC_LIST
