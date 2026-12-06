/* SPDX-License-Identifier: MIT -- additional Darwin libSystem ABI used by original apps. */
#include <errno.h>
#include <libproc.h>
#include <mach-o/arch.h>
#include <mine/guest_identity.h>
#include <mach/exception.h>
#include <mach/mach.h>
#include <mach/mach_host.h>
#include <mach/mach_vm.h>
#include <mach/task.h>
#include <mach/thread_act.h>
#include <pthread.h>
#include <servers/bootstrap.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/mount.h>
#include <sys/resource.h>
#include <sys/socket.h>
#include <sys/sysctl.h>
#include <sys/time.h>
#include <sys/times.h>
#include <sys/types.h>
#include <sys/utsname.h>
#include <sys/wait.h>
#include <time.h>
#include <unistd.h>
#include <uuid/uuid.h>
#include <wchar.h>

extern void mine_host_random_buf(void *, size_t);
extern pid_t mine_host_fork(void);
extern pid_t mine_host_vfork(void);
extern int mine_host_atfork(void (*)(void), void (*)(void), void (*)(void));
extern int mine_host_execve(const char *, char *const[], char *const[]);
extern int mine_host_execvp(const char *, char *const[]);
extern int mine_host_getrusage(int, struct rusage *);
extern int mine_host_proc_pidinfo(int, int, uint64_t, void *, int);
extern int mine_host_proc_pidpath(int, void *, uint32_t);
extern int mine_host_proc_listpids(uint32_t, uint32_t, void *, int);
extern int mine_host_gethostuuid(unsigned char[16]);
extern int mine_host_socketpair(int, int, int, int[2]);
extern int mine_host_statfs(const char *, struct statfs *);
extern pid_t mine_host_waitpid(pid_t, int *, int);
extern pid_t mine_host_getpid(void);
_Static_assert(sizeof(struct timeval) == 16 && sizeof(((struct timeval *)0)->tv_usec) == 4,
               "Darwin timeval");
_Static_assert(sizeof(struct rusage) == 144, "Darwin rusage");

int getentropy(void *buffer, size_t length) {
    if (!buffer && length) {
        errno = EFAULT;
        return -1;
    }
    if (length > 256) {
        errno = EIO;
        return -1;
    }
    if (length)
        mine_host_random_buf(buffer, length);
    return 0;
}

int gethostuuid(uuid_t id, const struct timespec *wait) {
    (void)wait;
    if (!id) {
        errno = EINVAL;
        return -1;
    }
    return mine_host_gethostuuid(id);
}


pid_t fork(void) {
    return mine_host_fork();
}
pid_t vfork(void) {
    return mine_host_vfork();
}
int pthread_atfork(void (*prepare)(void), void (*parent)(void), void (*child)(void)) {
    return mine_host_atfork(prepare, parent, child);
}
int execve(const char *path, char *const argv[], char *const envp[]) {
    return mine_host_execve(path, argv, envp);
}
int execv(const char *path, char *const argv[]) {
    return execve(path, argv, environ);
}
int execvp(const char *file, char *const argv[]) {
    return mine_host_execvp(file, argv);
}

int getrusage(int who, struct rusage *usage) {
    return mine_host_getrusage(who, usage);
}



int proc_pidinfo(int pid, int flavor, uint64_t arg, void *buffer, int buffersize) {
    return mine_host_proc_pidinfo(pid, flavor, arg, buffer, buffersize);
}
int proc_pidpath(int pid, void *buffer, uint32_t buffersize) {
    return mine_host_proc_pidpath(pid, buffer, buffersize);
}
int proc_listpids(uint32_t type, uint32_t typeinfo, void *buffer, int buffersize) {
    return mine_host_proc_listpids(type, typeinfo, buffer, buffersize);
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

int socketpair(int domain, int type, int protocol, int sockets[2]) {
    return mine_host_socketpair(domain, type, protocol, sockets);
}

int statfs(const char *path, struct statfs *out) {
    return mine_host_statfs(path, out);
}

/* Darwin's architecture table. The names, cpu types and descriptions are the
 * public values Breakpad and other introspection code match on; the local entry
 * is the guest's declared machine, not the host's. */
static const NXArchInfo mine_arch_infos[] = {
    {"any",       -1,          -1, NX_LittleEndian, "This is the mask of all architectures"},
    {"x86_64",    0x01000007,   3, NX_LittleEndian, "Intel x86-64"},
    {"arm64",     0x0100000C,   0, NX_LittleEndian, "ARM64"},
    {"x86_64h",   0x01000007,   8, NX_LittleEndian, "Intel x86-64h Haswell"},
    {"i386",      7,            3, NX_LittleEndian, "Intel 386"},
    {"arm",       12,           0, NX_LittleEndian, "ARM"},
    {"ppc",       18,           0, NX_BigEndian,    "PowerPC"},
    {"ppc64",     0x01000012,   0, NX_BigEndian,    "PowerPC 64-bit"},
    {0, 0, 0, NX_UnknownByteOrder, 0}
};

const NXArchInfo *NXGetLocalArchInfo(void) {
    /* The guest's own machine identity decides which entry is "local". */
    const struct mine_guest_identity *p = mine_guest_identity_profile();
    const NXArchInfo *match = NXGetArchInfoFromName(p->machine);
    return match ? match : &mine_arch_infos[1];
}

const NXArchInfo *NXGetAllArchInfos(void) {
    return mine_arch_infos;
}

const NXArchInfo *NXGetArchInfoFromName(const char *name) {
    if (!name) return 0;
    for (const NXArchInfo *it = mine_arch_infos; it->name; ++it)
        if (!strcmp(it->name, name)) return it;
    return 0;
}

const NXArchInfo *NXGetArchInfoFromCpuType(cpu_type_t cputype, cpu_subtype_t cpusubtype) {
    /* A subtype of -1 (CPU_SUBTYPE_MASK-free wildcard) matches any subtype of
     * the requested type, which is how callers ask "any x86_64 image". */
    cpu_subtype_t wanted = cpusubtype & ~(cpu_subtype_t)0xff000000;
    for (const NXArchInfo *it = mine_arch_infos; it->name; ++it) {
        if (it->cputype != cputype) continue;
        if (cpusubtype == -1 || (it->cpusubtype & ~(cpu_subtype_t)0xff000000) == wanted)
            return it;
    }
    return 0;
}

extern int mine_host_bootstrap_service(unsigned, mach_port_t, const char *, mach_port_t *, mach_port_t);
kern_return_t bootstrap_check_in(mach_port_t bp, const char *name, mach_port_t *port) {
    return mine_host_bootstrap_service(0,bp,name,port,MACH_PORT_NULL);
}
kern_return_t bootstrap_look_up(mach_port_t bp, const char *name, mach_port_t *port) {
    return mine_host_bootstrap_service(1,bp,name,port,MACH_PORT_NULL);
}
kern_return_t bootstrap_register(mach_port_t bp, const char *name, mach_port_t port) {
    return mine_host_bootstrap_service(2,bp,name,NULL,port);
}
const char *bootstrap_strerror(kern_return_t code){
    switch(code){
        case BOOTSTRAP_SUCCESS:return "Success";
        case BOOTSTRAP_NOT_PRIVILEGED:return "Not privileged";
        case BOOTSTRAP_NAME_IN_USE:return "Service name already in use";
        case BOOTSTRAP_UNKNOWN_SERVICE:return "Unknown service";
        case BOOTSTRAP_SERVICE_ACTIVE:return "Service is active";
        case BOOTSTRAP_INVALID_ARGUMENT:return "Invalid bootstrap request";
        case BOOTSTRAP_NO_MEMORY:return "Out of memory";
        default:return mach_error_string(code);
    }
}

kern_return_t exception_raise(mach_port_t exception_port, mach_port_t thread, mach_port_t task,
                              exception_type_t exception, exception_data_t code,
                              mach_msg_type_number_t code_count) {
    (void)exception_port;
    (void)thread;
    (void)task;
    (void)exception;
    (void)code;
    (void)code_count;
    return KERN_NOT_SUPPORTED;
}
boolean_t exc_server(mach_msg_header_t *request, mach_msg_header_t *reply) {
    (void)request;
    (void)reply;
    return FALSE;
}

kern_return_t mach_vm_read(vm_map_t task, mach_vm_address_t address, mach_vm_size_t size,
                           vm_offset_t *data, mach_msg_type_number_t *count) {
    if (task != mach_task_self())
        return KERN_FAILURE;
    if (!data || !count)
        return KERN_INVALID_ARGUMENT;
    vm_address_t out = 0;
    kern_return_t result = vm_allocate(mach_task_self(), &out, size ? size : 1, VM_FLAGS_ANYWHERE);
    if (result)
        return result;
    if (size)
        memcpy((void *)out, (const void *)(uintptr_t)address, (size_t)size);
    *data = out;
    *count = (mach_msg_type_number_t)size;
    return KERN_SUCCESS;
}

kern_return_t pid_for_task(mach_port_name_t task, int *pid) {
    if (!pid)
        return KERN_INVALID_ARGUMENT;
    if (task != mach_task_self())
        return KERN_FAILURE;
    *pid = mine_host_getpid();
    return KERN_SUCCESS;
}

kern_return_t task_suspend(task_t task) {
    (void)task;
    return KERN_NOT_SUPPORTED;
}
kern_return_t task_resume(task_t task) {
    (void)task;
    return KERN_NOT_SUPPORTED;
}
kern_return_t thread_suspend(thread_act_t thread) {
    (void)thread;
    return KERN_NOT_SUPPORTED;
}
kern_return_t thread_resume(thread_act_t thread) {
    (void)thread;
    return KERN_NOT_SUPPORTED;
}
extern unsigned int mine_host_alarm(unsigned int);

unsigned int alarm(unsigned int seconds) { return mine_host_alarm(seconds); }







int getcontext(void *ucp) {
    (void)ucp;
    errno = ENOTSUP;
    return -1;
}
void makecontext(void *ucp, void (*func)(void), int argc, ...) {
    (void)ucp; (void)func; (void)argc;
}
int swapcontext(void *oucp, const void *ucp) {
    (void)oucp; (void)ucp;
    errno = ENOTSUP;
    return -1;
}
int setcontext(const void *ucp) {
    (void)ucp;
    errno = ENOTSUP;
    return -1;
}
void _sigtramp(void *handler, int infostyle, int sig, void *sinfo, void *uctx) {
    (void)handler; (void)infostyle; (void)sig; (void)sinfo; (void)uctx;
}
