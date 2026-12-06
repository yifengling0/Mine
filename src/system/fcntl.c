/* SPDX-License-Identifier: MIT */
#include <errno.h>
#include <fcntl.h>
#include <stdarg.h>
#include <stdint.h>

#if defined(__arm64__)
#define mine_host_fcntl mine_host_arm64_fcntl
#endif
extern int mine_host_fcntl(int, int, uintptr_t);

int fcntl(int fd, int command, ...) {
    uintptr_t argument = 0;
    va_list args;
    va_start(args, command);
    switch (command) {
    case F_DUPFD:
    case F_SETFD:
    case F_SETFL:
    case F_DUPFD_CLOEXEC:
    case F_RDAHEAD:
    case F_NOCACHE:
        argument = va_arg(args, int);
        break;
    case F_GETLK:
    case F_SETLK:
    case F_SETLKW:
        argument = (uintptr_t)va_arg(args, struct flock *);
        break;
    case F_RDADVISE:
        argument = (uintptr_t)va_arg(args, void *);
        break;
    case F_GETPATH:
        argument = (uintptr_t)va_arg(args, char *);
        break;
    case F_GETFD:
    case F_GETFL:
    case F_FULLFSYNC:
    case F_BARRIERFSYNC:
        break;
    default:
        va_end(args);
        errno = EINVAL;
        return -1;
    }
    va_end(args);
    return mine_host_fcntl(fd, command, argument);
}
