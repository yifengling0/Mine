// SPDX-License-Identifier: MIT
#include "hardware.hpp"
#include "../../sdk/include/mine/task_abi.h"
#include "../launcher/supervisor.hpp"
#include "../launcher/exec_signals.hpp"
#include "loader.hpp"
#include "guest_target.hpp"
#include "namespace_path.hpp"
#include "signals.hpp"
#include <cerrno>
#include "process.hpp"
#include <cstddef>
#include <csignal>
#include <cstring>
#include <fcntl.h>
#include <spawn.h>
#include <sys/socket.h>
#include <sys/stat.h>
#include <sys/syscall.h>
#include <sys/sysinfo.h>
#include <sys/wait.h>
#include <unistd.h>
#include <vector>
namespace mine {
extern thread_local int guest_errno;
uintptr_t mach_statistics_symbol(const std::string &);
namespace {
struct Descriptors {
    std::vector<int> owned;
    ~Descriptors() {
        for (int fd : owned)
            if (fd >= 0)
                close(fd);
    }
    int copy(int fd) {
        int n = fcntl(fd, F_DUPFD_CLOEXEC, 10);
        if (n >= 0)
            owned.push_back(n);
        return n;
    }
};
struct Actions {
    posix_spawn_file_actions_t actions;
    int error = posix_spawn_file_actions_init(&actions);
    bool initialized = !error;
    ~Actions() {
        if (initialized)
            posix_spawn_file_actions_destroy(&actions);
    }
    void dup(int a, int b) {
        if (!error)
            error = posix_spawn_file_actions_adddup2(&actions, a, b);
    }
};
pid_t guestWait4(pid_t pid, int *out, int options, DarwinRusage *usage) {
    constexpr int noHang = 1, untraced = 2, continued = 16;
    if (options & ~(noHang | untraced | continued)) {
        guest_errno = darwin_errno(EINVAL);
        return -1;
    }
    int flags = ((options & noHang) ? WNOHANG : 0) | ((options & untraced) ? WUNTRACED : 0) |
                ((options & continued) ? WCONTINUED : 0);
    int status;
    rusage nativeUsage{};
    pid_t result = ::wait4(pid, out ? &status : nullptr, flags, usage ? &nativeUsage : nullptr);
    if (result > 0 && usage) *usage = darwin_rusage(nativeUsage);
    if (result < 0)
        guest_errno = darwin_errno(errno);
    if (result > 0 && out) {
        if (WIFCONTINUED(status))
            *out = (guest_signal_number(SIGCONT) << 8) | 0177;
        else if (WIFSTOPPED(status))
            *out = (guest_signal_number(WSTOPSIG(status)) << 8) | 0177;
        else if (WIFSIGNALED(status))
            *out = guest_signal_number(WTERMSIG(status)) | (WCOREDUMP(status) ? 0x80 : 0);
        else
            *out = WEXITSTATUS(status) << 8;
    }
    return result;
}
pid_t guestWaitpid(pid_t pid, int *out, int options) {
    return guestWait4(pid, out, options, nullptr);
}
int waitFor(pid_t pid, int &status) {
    int r;
    do {
        r = waitpid(pid, &status, 0);
    } while (r < 0 && errno == EINTR);
    return r;
}
/* Darwin siginfo_t on x86_64 is 64 bytes with si_signo/si_errno/si_code as
 * 32-bit fields followed by the pid/uid pair and a 64-bit status/address
 * union. Only the fields waitid must publish are written; the caller's
 * remaining bytes keep whatever it passed in, matching the Darwin ABI where
 * waitid fills the documented members. The layout below mirrors the guest
 * <signal.h> struct __siginfo, not the Linux siginfo_t. */
struct DarwinSiginfo {
    int32_t signo;
    int32_t error;
    int32_t code;
    int32_t child;
    uint32_t owner;
    int32_t status;
    int32_t pad;
    void *address;
    int64_t value;
    int64_t band;
    uint64_t padding[6];
};
/* Mirrors the guest <signal.h> struct __siginfo: three 32-bit selectors, the
 * pid/uid pair, si_status, then an 8-aligned address/value/band tail. */
static_assert(offsetof(DarwinSiginfo,child)==12,"si_pid offset");
static_assert(offsetof(DarwinSiginfo,status)==20,"si_status offset");
static_assert(sizeof(DarwinSiginfo)==104,"guest siginfo_t layout");
int guestWaitid(int idtype, unsigned int id, DarwinSiginfo *info, int options) {
    constexpr int exited = 0x00000004, stopped = 0x00000008, continued = 0x00000010,
                  nowait = 0x00000020, noHang = 1;
    // P_ALL=0, P_PID=1, P_PGID=2, P_PID_FAST=3, P_PGID_FAST=4. The "fast"
    // variants ask for the same target without an extra scan; they map to the
    // same wait, so no selector is silently ignored.
    idtype_t nativeType;
    switch (idtype) {
    case 0: nativeType = P_ALL; break;
    case 1: case 3: nativeType = P_PID; break;
    case 2: case 4: nativeType = P_PGID; break;
    default:
        guest_errno = darwin_errno(EINVAL);
        return -1;
    }
    if (options & ~(exited | stopped | continued | nowait | noHang)) {
        guest_errno = darwin_errno(EINVAL);
        return -1;
    }
    int flags = (options & noHang) ? WNOHANG : 0;
    if (options & stopped)
        flags |= WUNTRACED;
    if (options & continued)
        flags |= WCONTINUED;
    // WNOWAIT must leave the child waitable. Linux reports the state with
    // WNOWAIT too but the Darwin contract only needs the siginfo; use the
    // non-reaping form where the kernel supports it.
#ifdef WNOWAIT
    if (options & nowait)
        flags |= WNOWAIT;
#endif
    siginfo_t native{};
    int result;
    do {
        result = ::waitid(nativeType, nativeType == P_ALL ? id_t(0) : id_t(id),
                          &native, flags | (options & exited ? WEXITED : 0));
    } while (result < 0 && errno == EINTR && !(options & noHang));
    if (result < 0) {
        guest_errno = darwin_errno(errno);
        return -1;
    }
    if (!info)
        return 0;
    // A non-blocking wait that observed no change reports si_pid==0 and the
    // caller must treat that as "no child ready", exactly as Darwin does.
    int nativeCode = native.si_code;
    int signo = 0, code = 0, status = 0;
    if (nativeCode == CLD_EXITED || nativeCode == CLD_KILLED || nativeCode == CLD_DUMPED) {
        code = nativeCode == CLD_EXITED ? CLD_EXITED
             : nativeCode == CLD_DUMPED ? CLD_DUMPED : CLD_KILLED;
        signo = nativeCode == CLD_EXITED ? SIGCHLD : SIGCHLD;
        status = nativeCode == CLD_EXITED ? native.si_status
                                         : guest_signal_number(native.si_status);
    } else if (nativeCode == CLD_STOPPED || nativeCode == CLD_TRAPPED) {
        code = nativeCode == CLD_TRAPPED ? CLD_TRAPPED : CLD_STOPPED;
        signo = SIGCHLD;
        status = guest_signal_number(native.si_status);
    } else if (nativeCode == CLD_CONTINUED) {
        code = CLD_CONTINUED;
        signo = SIGCHLD;
        status = guest_signal_number(SIGCONT);
    }
    info->signo = signo;
    info->error = 0;
    info->code = code;
    info->child = native.si_pid;
    info->owner = native.si_uid;
    info->status = status;
    return 0;
}
bool receive(int fd, int &value) {
    ssize_t n;
    do {
        n = recv(fd, &value, sizeof(value), 0);
    } while (n < 0 && errno == EINTR);
    return n == sizeof(value);
}
int launchConfigured(const char *path, const char *const args[], const char *const env[], const char *cwd,
                     const int32_t descriptors[3], mine_task_process *child, bool serviceSignals) {
    if (!path || !args || !args[0] || !env || !descriptors || !child)
        return darwin_errno(EINVAL);
    try {
        auto resolved = std::filesystem::absolute(std::filesystem::path(cwd ? cwd : ".") / path);
        NamespacePath executable(resolved.c_str());
        if (executable.error()) return darwin_errno(executable.error());
        if (executable.mapped()) resolved=executable.get();
        if (access(resolved.c_str(), X_OK))
            return darwin_errno(errno);
        struct stat st;
        if (stat(resolved.c_str(), &st) < 0)
            return darwin_errno(errno);
        if (!S_ISREG(st.st_mode))
            return darwin_errno(EACCES);
        int file = open(resolved.c_str(), O_RDONLY | O_CLOEXEC);
        if (file < 0)
            return darwin_errno(errno);
        uint32_t magic = 0;
        ssize_t n;
        do {
            n = read(file, &magic, sizeof(magic));
        } while (n < 0 && errno == EINTR);
        int readError = errno;
        close(file);
        if (n < 0)
            return darwin_errno(readError);
        bool guest = n == sizeof(magic) && macho_file_magic(magic);
        Descriptors fds;
        Actions setup;
        for (int i = 0; i < 3; i++)
            if (descriptors[i] >= 0) {
                int temp = fds.copy(descriptors[i]);
                if (temp < 0)
                    return darwin_errno(errno);
                setup.dup(temp, i);
            }
        if (cwd && !setup.error)
            setup.error = posix_spawn_file_actions_addchdir_np(&setup.actions, cwd);
        int reports[2] = {-1, -1};
        if (guest) {
            if (socketpair(AF_UNIX, SOCK_SEQPACKET | SOCK_CLOEXEC, 0, reports) < 0)
                return darwin_errno(errno);
            fds.owned.push_back(reports[0]);
            fds.owned.push_back(reports[1]);
            int temp = fds.copy(reports[1]);
            if (temp < 0)
                return darwin_errno(errno);
            setup.dup(temp, 3);
        }
        ExecSpawn spawn(guest?4:3);
        if(!setup.error)setup.error=spawn.prepare(&setup.actions);
        if (!setup.error)
            setup.error = posix_spawn_file_actions_addclosefrom_np(&setup.actions, spawn.close_from());
        if (setup.error)
            return darwin_errno(setup.error);
        std::vector<char *> command;
        std::string prefix;
        auto append = [&](const char *arg) { command.push_back(const_cast<char *>(arg)); };
        if (guest) {
            // __task selects its own architecture directory beneath the runtime root.
            prefix = (active_loader->cpu == cpu_arm64 ? active_loader->runtime.parent_path()
                                                      : active_loader->runtime).string();
            append("mine");
            append("__task");
            append("--runtime");
            append(prefix.c_str());
            append("--guest-target");
            append(selected_guest_target());
            append(resolved.c_str());
        }
        for (size_t i = guest ? 1 : 0; args[i]; i++)
            append(args[i]);
        command.push_back(nullptr);
        pid_t pid;
        posix_spawnattr_t serviceAttributes;
        const posix_spawnattr_t *attributes = nullptr;
        int err = 0;
        if (serviceSignals) {
            err = posix_spawnattr_init(&serviceAttributes);
            if (err) return darwin_errno(err);
            sigset_t mask, defaults;
            sigemptyset(&mask);
            sigfillset(&defaults);
            sigdelset(&defaults, SIGKILL);
            sigdelset(&defaults, SIGSTOP);
            if (!(err = posix_spawnattr_setsigmask(&serviceAttributes, &mask)))
                err = posix_spawnattr_setsigdefault(&serviceAttributes, &defaults);
            if (!err)
                err = posix_spawnattr_setflags(&serviceAttributes,
                    POSIX_SPAWN_SETSIGMASK | POSIX_SPAWN_SETSIGDEF);
            if (err) { posix_spawnattr_destroy(&serviceAttributes); return darwin_errno(err); }
            attributes = &serviceAttributes;
        }
        err = spawn.spawn(&pid, guest ? "/proc/self/exe" : resolved.c_str(), &setup.actions,
                          attributes, command.data(), const_cast<char *const *>(env));
        if (serviceSignals) posix_spawnattr_destroy(&serviceAttributes);
        if (err)
            return darwin_errno(err);
        *child = {pid, pid, -1, -1};
        if (guest) {
            // Close every local copy of the sending end before waiting for the handshake.
            for (int &fd : fds.owned) {
                if (fd != reports[0]) {
                    close(fd);
                    fd = -1;
                }
            }
            int tracee;
            if (!receive(reports[0], tracee) || tracee <= 0) {
                int status;
                waitFor(pid, status);
                return darwin_errno(ENOEXEC);
            }
            child->process = tracee;
            child->report = reports[0];
            for (int &fd : fds.owned)
                if (fd == reports[0])
                    fd = -1;
        }
        child->signal_fd = syscall(SYS_pidfd_open, child->process, 0);
        if (child->signal_fd < 0 && errno != ESRCH) {
            int failure = errno, status;
            kill(pid, SIGKILL);
            waitFor(pid, status);
            if (child->report >= 0)
                close(child->report);
            return darwin_errno(failure);
        }
        return 0;
    } catch (const std::bad_alloc &) {
        return darwin_errno(ENOMEM);
    } catch (const std::filesystem::filesystem_error &e) {
        return darwin_errno(e.code().value());
    }
}
int launch(const char *path, const char *const args[], const char *const env[], const char *cwd,
           const int32_t descriptors[3], mine_task_process *child) {
    return launchConfigured(path,args,env,cwd,descriptors,child,false);
}
int launchService(const char *path, const char *const args[], const char *const env[], const char *cwd,
                  const int32_t descriptors[3], mine_task_process *child) {
    return launchConfigured(path,args,env,cwd,descriptors,child,true);
}
int waitTask(mine_task_process child, int32_t *exitCode, int32_t *signaled) {
    int status = 0;
    if (waitFor(child.waiter, status) < 0) {
        int err = errno;
        if (child.report >= 0)
            close(child.report);
        return darwin_errno(err);
    }
    if (child.report >= 0) {
        int actual;
        if (receive(child.report, actual))
            status = actual;
        close(child.report);
    }
    *signaled = WIFSIGNALED(status);
    *exitCode = *signaled ? guest_signal_number(WTERMSIG(status)) : WEXITSTATUS(status);
    return 0;
}
int signalTask(mine_task_process child, int signal) {
    int native = canonical_signal_number(signal);
    if (native <= 0)
        return darwin_errno(EINVAL);
    if (child.signal_fd < 0)
        return darwin_errno(ESRCH);
    return syscall(SYS_pidfd_send_signal, child.signal_fd, native, nullptr, 0) < 0
               ? darwin_errno(errno)
               : 0;
}
} // namespace
uintptr_t task_symbol(const std::string &s) {
    if (s == "_mine_host_wait4")
        return reinterpret_cast<uintptr_t>(&guestWait4);
    if (s == "_mine_host_waitpid")
        return reinterpret_cast<uintptr_t>(&guestWaitpid);
    if (s == "_mine_host_waitid")
        return reinterpret_cast<uintptr_t>(&guestWaitid);
    if (s == "_mine_host_task_launch")
        return reinterpret_cast<uintptr_t>(&launch);
    if (s == "_mine_host_task_launch_service")
        return reinterpret_cast<uintptr_t>(&launchService);
    if (s == "_mine_host_task_wait")
        return reinterpret_cast<uintptr_t>(&waitTask);
    if (s == "_mine_host_task_signal")
        return reinterpret_cast<uintptr_t>(&signalTask);
    if (s == "_mine_host_task_physical_memory")
        return reinterpret_cast<uintptr_t>(&host_physical_memory);
    return mach_statistics_symbol(s);
}
} // namespace mine
