/* SPDX-License-Identifier: MIT */
#include <errno.h>
#include <libproc.h>
#include <mach/mach.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <unistd.h>
#include <sys/resource.h>
#include <sys/time.h>
#include <sys/times.h>
#include <time.h>
#include <sys/wait.h>

extern pid_t mine_host_getpgid(pid_t);
extern pid_t mine_host_getpgrp(void);
extern pid_t mine_host_getsid(pid_t);
extern int mine_host_getpriority(int, unsigned int);
extern int mine_host_nice(int);
extern int mine_host_grantpt(int);
extern int mine_host_posix_openpt(int);
extern int mine_host_unlockpt(int);
extern pid_t mine_host_tcgetpgrp(int);
extern int mine_host_tcsetpgrp(int, pid_t);
extern int mine_host_setegid(gid_t);
extern int mine_host_seteuid(uid_t);
extern int mine_host_setregid(gid_t, gid_t);
extern int mine_host_setreuid(uid_t, uid_t);
extern int mine_host_setpgid(pid_t, pid_t);
extern int mine_host_setsid(void);
extern int mine_host_ptsname_r(int, char *, size_t);
extern int mine_host_ttyname_r(int, char *, size_t);
extern int mine_host_getitimer(int, void *);
extern int mine_host_setitimer(int, const void *, void *);
extern int mine_host_setuid(uid_t);
extern int mine_host_setgid(gid_t);
extern int mine_host_getlogin(char *, size_t);
extern int mine_host_getloadavg(double *, int);
extern int mine_host_getgroups(int, gid_t *);
extern int mine_host_setgroups(int, const gid_t *);
extern int mine_host_initgroups(const char *, gid_t);
extern int mine_host_getgrouplist(const char *, int, int *, int *);
extern pid_t mine_host_wait4(pid_t, int *, int, struct rusage *);
extern int mine_host_proc_pidfdinfo(int, int, int, void *, int);
extern int mine_host_proc_regionfilename(int, uint64_t, void *, uint32_t);

int proc_pidfdinfo(int pid, int fd, int flavor, void *buffer, int buffersize) {
    return mine_host_proc_pidfdinfo(pid, fd, flavor, buffer, buffersize);
}

int proc_regionfilename(int pid, uint64_t address, void *buffer, uint32_t buffersize) {
    return mine_host_proc_regionfilename(pid, address, buffer, buffersize);
}

int confstr(int name, char *buffer, size_t length) {
    const char *value = NULL;
    switch (name) {
    case _CS_PATH:
        value = "/usr/bin:/bin:/usr/sbin:/sbin";
        break;
    case _CS_DARWIN_USER_TEMP_DIR:
        value = getenv("TMPDIR");
        if (!value || !*value)
            value = "/tmp/";
        break;
    case _CS_DARWIN_USER_CACHE_DIR:
        value = getenv("XDG_CACHE_HOME");
        if (!value || !*value)
            value = "/tmp/";
        break;
    default:
        errno = EINVAL;
        return 0;
    }
    size_t needed = strlen(value) + 1;
    if (buffer && length) {
        size_t copy = needed < length ? needed : length;
        memcpy(buffer, value, copy);
        buffer[copy - 1] = 0;
    }
    return (int)needed;
}

clock_t times(struct tms *buffer) {
    struct rusage self, children;
    if (getrusage(RUSAGE_SELF, &self) || getrusage(RUSAGE_CHILDREN, &children))
        return (clock_t)-1;
    if (buffer) {
        buffer->tms_utime = (clock_t)self.ru_utime.tv_sec * CLOCKS_PER_SEC + (clock_t)self.ru_utime.tv_usec;
        buffer->tms_stime = (clock_t)self.ru_stime.tv_sec * CLOCKS_PER_SEC + (clock_t)self.ru_stime.tv_usec;
        buffer->tms_cutime =
            (clock_t)children.ru_utime.tv_sec * CLOCKS_PER_SEC + (clock_t)children.ru_utime.tv_usec;
        buffer->tms_cstime =
            (clock_t)children.ru_stime.tv_sec * CLOCKS_PER_SEC + (clock_t)children.ru_stime.tv_usec;
    }
    struct timeval now;
    if (gettimeofday(&now, NULL))
        return (clock_t)-1;
    return (clock_t)now.tv_sec * CLOCKS_PER_SEC + (clock_t)now.tv_usec;
}

char *ctermid_r(char *buf) {
    if (!buf) return NULL;
    strcpy(buf, "/dev/tty");
    return buf;
}

pid_t wait(int *status) { return waitpid(-1, status, 0); }

pid_t getpgid(pid_t pid) { return mine_host_getpgid(pid); }

pid_t getpgrp(void) { return mine_host_getpgrp(); }

pid_t getsid(pid_t pid) { return mine_host_getsid(pid); }

int getpriority(int which, unsigned int who) { return mine_host_getpriority(which, who); }

int nice(int incr) { return mine_host_nice(incr); }

int grantpt(int fd) { return mine_host_grantpt(fd); }

int posix_openpt(int oflag) { return mine_host_posix_openpt(oflag); }

int unlockpt(int fd) { return mine_host_unlockpt(fd); }

pid_t tcgetpgrp(int fd) { return mine_host_tcgetpgrp(fd); }

int tcsetpgrp(int fd, pid_t pgrp) { return mine_host_tcsetpgrp(fd, pgrp); }

int setegid(gid_t egid) { return mine_host_setegid(egid); }

int seteuid(uid_t euid) { return mine_host_seteuid(euid); }

int setregid(gid_t rgid, gid_t egid) { return mine_host_setregid(rgid, egid); }

int setreuid(uid_t ruid, uid_t euid) { return mine_host_setreuid(ruid, euid); }

int setpgrp(void) { return setpgid(0, 0); }

int setpgid(pid_t pid, pid_t pgid) {
    return mine_host_setpgid(pid, pgid);
}

pid_t setsid(void) {
    return mine_host_setsid();
}

int ptsname_r(int fd, char *buf, size_t len) { return mine_host_ptsname_r(fd, buf, len); }

int ttyname_r(int fd, char *buf, size_t len) { return mine_host_ttyname_r(fd, buf, len); }

int getitimer(int which, void *value) { return mine_host_getitimer(which, value); }

int setitimer(int which, const void *value, void *ovalue) {
    return mine_host_setitimer(which, value, ovalue);
}

int setuid(uid_t uid) {
    return mine_host_setuid(uid);
}

int setgid(gid_t gid) {
    return mine_host_setgid(gid);
}

char *getlogin(void) {
    static _Thread_local char name[256];
    return mine_host_getlogin(name, sizeof(name)) ? NULL : name;
}

int getlogin_r(char *name, size_t length) {
    return mine_host_getlogin(name, length);
}

int getloadavg(double *averages, int count) {
    return mine_host_getloadavg(averages, count);
}

int getgroups(int count, gid_t *groups) {
    return mine_host_getgroups(count, groups);
}

int mine_getgroups_extsn(int count, gid_t *groups) __asm("_getgroups$DARWIN_EXTSN");
int mine_getgroups_extsn(int count, gid_t *groups) {
    return getgroups(count, groups);
}

int setgroups(int count, const gid_t *groups) {
    return mine_host_setgroups(count, groups);
}

int initgroups(const char *name, gid_t base) {
    return mine_host_initgroups(name, base);
}

int getgrouplist(const char *user, int basegid, int *groups, int *ngroups) {
    return mine_host_getgrouplist(user, basegid, groups, ngroups);
}

pid_t wait4(pid_t pid, int *status, int options, struct rusage *usage) {
    return mine_host_wait4(pid, status, options, usage);
}

pid_t wait3(int *status, int options, struct rusage *rusage) {
    return wait4(-1, status, options, rusage);
}

kern_return_t task_for_pid(mach_port_name_t task, int pid, mach_port_name_t *result) {
    if (!result) return KERN_INVALID_ARGUMENT;
    *result = MACH_PORT_NULL;
    if (task != mach_task_self() || pid != getpid()) return KERN_FAILURE;
    *result = mach_task_self();
    return KERN_SUCCESS;
}
