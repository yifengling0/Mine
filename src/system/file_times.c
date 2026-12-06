/* SPDX-License-Identifier: MIT */
#include <errno.h>
#include <fcntl.h>
#include <sys/stat.h>
#include <sys/time.h>
#include <utime.h>

static int update_times(const char *path, int fd, const struct timeval values[2], int flags) {
    struct timespec times[2];
    if (values)
        for (int i = 0; i < 2; ++i) {
            if (values[i].tv_usec < 0 || values[i].tv_usec >= 1000000) {
                errno = EINVAL;
                return -1;
            }
            times[i].tv_sec = values[i].tv_sec;
            times[i].tv_nsec = (long)values[i].tv_usec * 1000;
        }
    return path ? utimensat(AT_FDCWD, path, values ? times : NULL, flags)
                : futimens(fd, values ? times : NULL);
}
int utimes(const char *path, const struct timeval times[2]) {
    if (!path) { errno = EFAULT; return -1; }
    return update_times(path, -1, times, 0);
}
int lutimes(const char *path, const struct timeval times[2]) {
    if (!path) { errno = EFAULT; return -1; }
    return update_times(path, -1, times, AT_SYMLINK_NOFOLLOW);
}

int futimes(int fd, const struct timeval times[2]) {
    return update_times(NULL, fd, times, 0);
}

int utime(const char *path, const struct utimbuf *times) {
    if (!times)
        return utimes(path, NULL);
    struct timeval values[2] = {{times->actime, 0}, {times->modtime, 0}};
    return utimes(path, values);
}
