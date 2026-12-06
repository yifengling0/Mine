/* SPDX-License-Identifier: MIT -- Message data comes from pinned Apple Libc. */
#include <errno.h>
#include <stdio.h>
#include <string.h>
extern const char *const sys_errlist[];
extern const int sys_nerr;
static void unknown_error(char *buffer, int error) {
    const char prefix[] = "Unknown error: ";
    memcpy(buffer, prefix, sizeof(prefix) - 1);
    buffer += sizeof(prefix) - 1;
    unsigned value = error < 0 ? 0U - (unsigned)error : (unsigned)error;
    if (error < 0)
        *buffer++ = '-';
    char digits[10];
    unsigned count = 0;
    do {
        digits[count++] = '0' + value % 10;
        value /= 10;
    } while (value);
    while (count)
        *buffer++ = digits[--count];
    *buffer = 0;
}
int strerror_r(int error, char *out, size_t size) {
    char unknown[64];
    int valid = error >= 0 && error < sys_nerr;
    if (!valid)
        unknown_error(unknown, error);
    const char *message = valid ? sys_errlist[error] : unknown;
    size_t length = strlen(message);
    if (size) {
        size_t count = length < size - 1 ? length : size - 1;
        memcpy(out, message, count);
        out[count] = 0;
    }
    return !valid ? EINVAL : length >= size ? ERANGE : 0;
}
char *strerror(int error) {
    if (error >= 0 && error < sys_nerr)
        return (char *)sys_errlist[error];
    static __thread char unknown[64];
    unknown_error(unknown, error);
    errno = EINVAL;
    return unknown;
}
void perror(const char *prefix) {
    int error = errno;
    char message[256];
    strerror_r(error, message, sizeof(message));
    if (prefix && *prefix)
        fprintf(stderr, "%s: %s\n", prefix, message);
    else
        fprintf(stderr, "%s\n", message);
    errno = error;
}
char *strsignal(int sig) {
    static const char *const names[32] = {
        "Signal 0", "Hangup: 1", "Interrupt: 2", "Quit: 3",
        "Illegal instruction: 4", "Trace/BPT trap: 5", "Abort trap: 6", "EMT trap: 7",
        "Floating point exception: 8", "Killed: 9", "Bus error: 10", "Segmentation fault: 11",
        "Bad system call: 12", "Broken pipe: 13", "Alarm clock: 14", "Terminated: 15",
        "Urgent I/O condition: 16", "Suspended (signal): 17", "Suspended: 18", "Continued: 19",
        "Child exited: 20", "Stopped (tty input): 21", "Stopped (tty output): 22", "I/O possible: 23",
        "Cputime limit exceeded: 24", "Filesize limit exceeded: 25", "Virtual timer expired: 26",
        "Profiling timer expired: 27", "Window size changes: 28", "Information request: 29",
        "User defined signal 1: 30", "User defined signal 2: 31"
    };
    if (sig >= 0 && sig < 32)
        return (char *)names[sig];
    static __thread char unknown[48];
    snprintf(unknown, sizeof(unknown), "Unknown signal: %d", sig);
    return unknown;
}
