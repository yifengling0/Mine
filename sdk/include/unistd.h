/* SPDX-License-Identifier: MIT */
#ifndef MINE_UNISTD_H
#define MINE_UNISTD_H
#include <sys/types.h>
#define STDIN_FILENO 0
#define STDOUT_FILENO 1
#define STDERR_FILENO 2
#define SEEK_SET 0
#define SEEK_CUR 1
#define SEEK_END 2
#define _POSIX_TIMERS 200112L
#define _POSIX_VERSION 200809L
#define _PC_NAME_MAX 4
#define _PC_PATH_MAX 5
#define _PC_LINK_MAX 1
#define _PC_MAX_CANON 2
#define _PC_MAX_INPUT 3
#define _PC_PIPE_BUF 6
#define _PC_CHOWN_RESTRICTED 7
#define _PC_NO_TRUNC 8
#define _PC_VDISABLE 9
#define _PC_NAME_CHARS_MAX 10
#define _PC_CASE_SENSITIVE 11
#define _PC_CASE_PRESERVING 12
#define _PC_EXTENDED_SECURITY_NP 13
#define _PC_AUTH_OPAQUE_NP 14
#define _PC_2_SYMLINKS 15
#define _PC_ALLOC_SIZE_MIN 16
#define _PC_ASYNC_IO 17
#define _PC_FILESIZEBITS 18
#define _PC_PRIO_IO 19
#define _PC_REC_INCR_XFER_SIZE 20
#define _PC_REC_MAX_XFER_SIZE 21
#define _PC_REC_MIN_XFER_SIZE 22
#define _PC_REC_XFER_ALIGN 23
#define _PC_SYMLINK_MAX 24
#define _PC_SYNC_IO 25
#define _PC_XATTR_SIZE_BITS 26
#define _PC_MIN_HOLE_SIZE 27
#define _SC_CLK_TCK 3
#define _SC_OPEN_MAX 5
#define _SC_PAGESIZE 29
#define _SC_PAGE_SIZE _SC_PAGESIZE
#define _SC_NPROCESSORS_CONF 57
#define _SC_NPROCESSORS_ONLN 58
#define _CS_PATH 1
#define _CS_DARWIN_USER_TEMP_DIR 65537
#define _CS_DARWIN_USER_CACHE_DIR 65538
#define F_OK 0
#define X_OK 1
#define W_OK 2
#define R_OK 4
#ifdef __cplusplus
extern "C" {
#endif
char *getpass(const char *);
struct timespec;
int syscall(int, ...);
int isatty(int);
off_t lseek(int, off_t, int);
int access(const char *, int);
int faccessat(int, const char *, int, int);
int unlink(const char *);
void swab(const void *, void *, ssize_t);
int rmdir(const char *);
int mkpath_np(const char *, mode_t);
int mkpathat_np(int, const char *, mode_t);
int mkstemps(char *, int);
int mkostemps(char *, int, int);
int mkstempsat_np(int, char *, int);
int mkostempsat_np(int, char *, int, int);
int chdir(const char *);
int fchdir(int);
int chown(const char *, uid_t, gid_t);
int fchown(int, uid_t, gid_t);
int fchownat(int, const char *, uid_t, gid_t, int);
int lchown(const char *, uid_t, gid_t);
int gethostname(char *, size_t);
char *getcwd(char *, size_t);
ssize_t readlink(const char *, char *, size_t);
ssize_t readlinkat(int, const char *, char *, size_t);
int symlink(const char *, const char *);
int symlinkat(const char *, int, const char *);
int link(const char *, const char *);
int linkat(int, const char *, int, const char *, int);
int ftruncate(int, off_t);
int truncate(const char *, off_t);
int unlinkat(int, const char *, int);
long pathconf(const char *, int);
long fpathconf(int, int);
int dup(int);
int dup2(int, int);
int pipe(int[2]);
int fsync(int);
pid_t fork(void);
pid_t vfork(void);
int execve(const char *, char *const[], char *const[]);
int execv(const char *, char *const[]);
int execvp(const char *, char *const[]);
int execl(const char *, const char *, ...);
int execle(const char *, const char *, ...);
int execlp(const char *, const char *, ...);
pid_t getpgid(pid_t);
pid_t getpgrp(void);
int setpgid(pid_t, pid_t);
int setpgrp(void);
pid_t getsid(pid_t);
pid_t setsid(void);
pid_t tcgetpgrp(int);
int tcsetpgrp(int, pid_t);
int getentropy(void *, size_t);
int gethostuuid(unsigned char[16], const struct timespec *);
int confstr(int, char *, size_t);
pid_t getpid(void);
pid_t getppid(void);
uid_t getuid(void);
uid_t geteuid(void);
int setuid(uid_t);
gid_t getgid(void);
gid_t getegid(void);
int setgid(gid_t);
int getgroups(int, gid_t *);
int setgroups(int, const gid_t *);
int initgroups(const char *, gid_t);
char *getlogin(void);
int getlogin_r(char *, size_t);
int getloadavg(double *, int);
int issetugid(void);
ssize_t pread(int, void *, size_t, off_t);
ssize_t pwrite(int, const void *, size_t, off_t);
int usleep(unsigned int);
unsigned int sleep(unsigned int);
int pause(void);
#define F_ULOCK 0
#define F_LOCK 1
#define F_TLOCK 2
#define F_TEST 3
int lockf(int,int,off_t);
int getpagesize(void);
int getopt(int, char *const[], const char *);
extern char *optarg;
extern int optind, opterr, optopt, optreset;
extern char **environ;
extern char *__progname;
long sysconf(int);
#ifdef __cplusplus
}
#endif
#define SEEK_HOLE 3
#define SEEK_DATA 4
#endif
