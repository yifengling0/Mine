// SPDX-License-Identifier: MIT
#include "process_snapshot.hpp"
#include "darwin_errno.hpp"
#include "file_abi.hpp"
#include "signals.hpp"
#include "../../sdk/include/mine/kinfo_abi.h"
#include "../../sdk/include/sys/proc_info.h"
#include <algorithm>
#include <array>
#include <charconv>
#include <cerrno>
#include <cstddef>
#include <cstdio>
#include <cstring>
#include <dirent.h>
#include <elf.h>
#include <fcntl.h>
#include <fstream>
#include <limits>
#include <memory>
#include <sstream>
#include <sys/resource.h>
#include <sys/stat.h>
#include <sys/statfs.h>
#include <sys/sysmacros.h>
#include <sys/uio.h>
#include <sys/wait.h>
#include <time.h>
#include <unistd.h>
#include <vector>
#ifndef __OHOS__
#include "../launcher/native_arena.h"
#include <sys/syscall.h>
#endif

namespace mine {
extern thread_local int guest_errno;
namespace {
int snapshot_clock(clockid_t id, timespec *time) {
#ifdef __OHOS__
    return clock_gettime(id, time);
#else
    return mine_native_bridge_syscall(SYS_clock_gettime, id, reinterpret_cast<long>(time), 0, 0, 0, 0);
#endif
}

int snapshot_rusage(rusage *usage) {
#ifdef __OHOS__
    return getrusage(RUSAGE_SELF, usage);
#else
    return mine_native_bridge_syscall(SYS_getrusage, RUSAGE_SELF, reinterpret_cast<long>(usage), 0, 0, 0, 0);
#endif
}
}

static_assert(sizeof(kinfo_proc) == 648 && offsetof(kinfo_proc, kp_eproc) == 296);
static_assert(offsetof(extern_proc, p_flag) == 32 && offsetof(extern_proc, p_comm) == 243);
static_assert(offsetof(eproc, e_ppid) == 264);
int process_birth_time(uint64_t start, int64_t &seconds, int32_t &microseconds) {
    timespec realtime{}, uptime{};
    if (snapshot_clock(CLOCK_REALTIME, &realtime) ||
        snapshot_clock(CLOCK_BOOTTIME, &uptime))
        return errno;
    static const long ticks = sysconf(_SC_CLK_TCK);
    if (ticks <= 0) return EIO;
    const auto hertz = static_cast<uint64_t>(ticks);
    seconds = realtime.tv_sec - uptime.tv_sec + static_cast<int64_t>(start / hertz);
    const int64_t usec = (realtime.tv_nsec - uptime.tv_nsec) / 1000 +
                         static_cast<int64_t>((start % hertz) * 1000000 / hertz);
    seconds += usec / 1000000;
    microseconds = usec % 1000000;
    if (microseconds < 0) {
        microseconds += 1000000;
        --seconds;
    }
    return 0;
}
uint64_t process_start_ticks(const char *statPath) {
    // Field 22 follows a parenthesized comm that may contain spaces.
    std::ifstream stat(statPath);
    std::string line, field;
    if (!std::getline(stat, line) || line.rfind(')') == std::string::npos) return 0;
    std::istringstream fields(line.substr(line.rfind(')') + 1));
    for (int i = 3; i < 22; ++i) fields >> field;
    uint64_t start = 0;
    return fields >> start ? start : 0;
}

int current_kinfo(kinfo_proc *record, const char *name) {
    kinfo_proc info{};
    auto &p = info.kp_proc;
    auto &e = info.kp_eproc;
    p.p_pid = getpid();
    p.p_stat = 2; // SRUN: the querying guest thread is executing.
    p.p_flag = 0x4; // P_LP64. Exclusive SUD is TracerPid=0; ptrace fallback stays outside the guest.
    p.p_nice = getpriority(PRIO_PROCESS, 0);
    std::snprintf(p.p_comm, sizeof(p.p_comm), "%s", name);
    const uint64_t start = process_start_ticks("/proc/self/stat");
    if (!start) return darwin_errno(EIO);
    if (int error = process_birth_time(start, p.p_starttime.seconds, p.p_starttime.microseconds))
        return darwin_errno(error);
    rusage usage{};
    if (snapshot_rusage(&usage))
        return darwin_errno(errno);
    int64_t cpu = (usage.ru_utime.tv_sec + usage.ru_stime.tv_sec) * 1000000LL +
                  usage.ru_utime.tv_usec + usage.ru_stime.tv_usec;
    p.p_rtime = {cpu / 1000000, int32_t(cpu % 1000000), 0};
    e.e_ppid = getppid();
    e.e_pgid = getpgrp();
    gid_t egid;
    if (getresuid(&e.real_uid, &e.effective_uid, &e.saved_uid) ||
        getresgid(&e.real_gid, &egid, &e.saved_gid))
        return darwin_errno(errno);
    e.groups[e.group_count++] = egid;
    int count = getgroups(0, nullptr);
    if (count < 0) return darwin_errno(errno);
    std::vector<gid_t> groups(count);
    if (count && getgroups(count, groups.data()) < 0) return darwin_errno(errno);
    for (auto group : groups)
        if (group != egid && e.group_count < 16)
            e.groups[e.group_count++] = group;
    *record = info;
    return 0;
}
namespace {
static_assert(sizeof(proc_bsdinfo) == 136 && offsetof(proc_bsdinfo, pbi_start_tvsec) == 120);
static_assert(sizeof(proc_bsdshortinfo) == 64 && offsetof(proc_bsdshortinfo, pbsi_flags) == 32);

struct ProcDescriptor {
    int fd;
    ~ProcDescriptor() { if (fd >= 0) ::close(fd); }
};

int read_proc_file(int directory, const char *name, std::string &output) {
    const ProcDescriptor file{::openat(directory, name, O_RDONLY | O_CLOEXEC)};
    if (file.fd < 0) return errno == ENOENT ? ESRCH : errno;
    char buffer[4096];
    for (;;) {
        const ssize_t bytes = ::read(file.fd, buffer, sizeof(buffer));
        if (bytes < 0 && errno == EINTR) continue;
        if (bytes <= 0) return bytes < 0 ? errno : 0;
        output.append(buffer, static_cast<size_t>(bytes));
    }
}

std::string_view proc_word(std::string_view &line) {
    constexpr std::string_view whitespace = " \t\r\n";
    const auto start = line.find_first_not_of(whitespace);
    if (start == line.npos) {
        line = {};
        return {};
    }
    line.remove_prefix(start);
    const auto end = line.find_first_of(whitespace);
    const auto word = line.substr(0, end);
    line.remove_prefix(word.size());
    return word;
}

template<class Value>
bool proc_number(std::string_view word, Value &value, int base = 10) {
    if (word.empty()) return false;
    auto [end, error] = std::from_chars(word.data(), word.data() + word.size(), value, base);
    return error == std::errc{} && end == word.data() + word.size();
}

int open_proc_directory(int pid) {
    char path[64];
    std::snprintf(path, sizeof(path), "/proc/%d", pid);
    return ::open(path, O_RDONLY | O_DIRECTORY | O_CLOEXEC);
}

int proc_failure(int error) {
    guest_errno = darwin_errno(error);
    return 0;
}

int proc_copy_result(const void *src, void *dst, size_t bytes) {
    iovec local{const_cast<void *>(src), bytes};
    iovec remote{dst, bytes};
    if (::process_vm_writev(::getpid(), &local, 1, &remote, 1, 0) != static_cast<ssize_t>(bytes))
        return proc_failure(EFAULT);
    return static_cast<int>(bytes);
}

bool proc_ids(std::string_view text, uint32_t &real, uint32_t &effective, uint32_t &saved) {
    return proc_number(proc_word(text), real) && proc_number(proc_word(text), effective) &&
           proc_number(proc_word(text), saved);
}

bool proc_elf64(int directory) {
    const ProcDescriptor executable{::openat(directory, "exe", O_RDONLY | O_CLOEXEC)};
    if (executable.fd < 0) return false;
    unsigned char ident[EI_CLASS + 1]{};
    ssize_t bytes;
    do {
        bytes = ::read(executable.fd, ident, sizeof(ident));
    } while (bytes < 0 && errno == EINTR);
    return bytes == sizeof(ident) && !std::memcmp(ident, ELFMAG, SELFMAG) && ident[EI_CLASS] == ELFCLASS64;
}

int read_proc_bsdinfo(int pid, bool allow_zombie, bool full, std::string_view guestName,
                      bool secureExecution, proc_bsdinfo &record) {
    // Keep the proc directory open so reads cannot switch to a reused PID.
    const ProcDescriptor directory{open_proc_directory(pid)};
    if (directory.fd < 0) return errno == ENOENT ? ESRCH : errno;

    std::string stat, status;
    if (int error = read_proc_file(directory.fd, "stat", stat)) return error;
    const auto comm_start = stat.find('('), comm_end = stat.rfind(')');
    if (comm_start == stat.npos || comm_end == stat.npos || comm_end <= comm_start) return EIO;
    std::array<std::string_view, 53> fields{};
    auto tail = std::string_view(stat).substr(comm_end + 1);
    for (size_t index = 3; index < fields.size(); ++index) fields[index] = proc_word(tail);

    uint32_t session = 0;
    if (!proc_number(fields[4], record.pbi_ppid) || !proc_number(fields[5], record.pbi_pgid) ||
        !proc_number(fields[6], session) || !proc_number(fields[19], record.pbi_nice))
        return EIO;
    if (fields[3].size() != 1) return EIO;
    enum { runnable = 2, sleeping = 3, stopped = 4, zombie = 5 };
    switch (fields[3].front()) {
        case 'R': record.pbi_status = runnable; break;
        case 'T': case 't': record.pbi_status = stopped; break;
        case 'Z': case 'X': case 'x': record.pbi_status = zombie; break;
        default: record.pbi_status = sleeping; break;
    }
    if (record.pbi_status == zombie && !allow_zombie) return ESRCH;
    if (int error = read_proc_file(directory.fd, "status", status)) return error;

    bool found_uid = false, found_gid = false;
    uint32_t tracer = 0, kernel_thread = 0, descriptor_slots = 0;
    auto lines = std::string_view(status);
    while (!lines.empty()) {
        const auto newline = lines.find('\n');
        auto line = lines.substr(0, newline);
        lines.remove_prefix(line.size() + (newline != lines.npos));
        if (line.starts_with("Uid:"))
            found_uid = proc_ids(line.substr(4), record.pbi_ruid, record.pbi_uid, record.pbi_svuid);
        else if (line.starts_with("Gid:"))
            found_gid = proc_ids(line.substr(4), record.pbi_rgid, record.pbi_gid, record.pbi_svgid);
        else if (line.starts_with("TracerPid:")) {
            line.remove_prefix(10);
            proc_number(proc_word(line), tracer);
        } else if (line.starts_with("Kthread:")) {
            line.remove_prefix(8);
            proc_number(proc_word(line), kernel_thread);
        } else if (line.starts_with("FDSize:")) {
            line.remove_prefix(7);
            proc_number(proc_word(line), descriptor_slots);
        }
    }
    if (!found_uid || !found_gid) return EIO;
    const uid_t caller = ::geteuid();
    if (full && caller && caller != record.pbi_uid) return EPERM;

    const bool self_guest = pid == ::getpid() && !guestName.empty();
    const auto name = self_guest ? guestName :
        std::string_view(stat).substr(comm_start + 1, comm_end - comm_start - 1);
    std::copy_n(name.begin(), std::min(name.size(), sizeof(record.pbi_comm) - 1), record.pbi_comm);
    std::copy_n(name.begin(), std::min(name.size(), sizeof(record.pbi_name) - 1), record.pbi_name);
    record.pbi_pid = static_cast<uint32_t>(pid);
    if (tracer) record.pbi_flags |= PROC_FLAG_TRACED;
    if (kernel_thread) record.pbi_flags |= PROC_FLAG_SYSTEM;
    if (record.pbi_status == zombie) record.pbi_flags |= PROC_FLAG_INEXIT;
    if (record.pbi_pid == session) record.pbi_flags |= PROC_FLAG_SLEADER;
    if (self_guest) record.pbi_flags |= PROC_FLAG_EXEC;
    if (self_guest || proc_elf64(directory.fd)) record.pbi_flags |= PROC_FLAG_LP64;
    if (record.pbi_uid != record.pbi_ruid || record.pbi_uid != record.pbi_svuid ||
        record.pbi_gid != record.pbi_rgid || record.pbi_gid != record.pbi_svgid ||
        (pid == ::getpid() && secureExecution))
        record.pbi_flags |= PROC_FLAG_PSUGID;

    int32_t tty = 0, tty_pgid = -1;
    if (!proc_number(fields[7], tty) || !proc_number(fields[8], tty_pgid)) return EIO;
    record.e_tdev = UINT32_MAX;  // Darwin NODEV.
    if (tty) {
        const uint32_t encoded = static_cast<uint32_t>(tty);
        const uint32_t major = (encoded >> 8) & 0xfff;
        const uint32_t minor = (encoded & 0xff) | ((encoded >> 12) & 0xfff00);
        if (major <= 0xff) record.e_tdev = (major << 24) | minor;
        record.e_tpgid = static_cast<uint32_t>(tty_pgid);
        record.pbi_flags |= PROC_FLAG_CTTY | PROC_FLAG_CONTROLT;
    }
    if (!full) return 0;

    // XNU's fd_nfiles and Linux's FDSize both count allocated fd table slots.
    record.pbi_nfiles = descriptor_slots;
    // Linux does not expose the Darwin process-group job-control count.
    uint64_t start = 0;
    int64_t seconds = 0;
    int32_t microseconds = 0;
    if (!proc_number(fields[22], start)) return EIO;
    if (int error = process_birth_time(start, seconds, microseconds)) return error;
    if (seconds < 0) return EOVERFLOW;
    record.pbi_start_tvsec = seconds;
    record.pbi_start_tvusec = microseconds;
    if (record.pbi_status == zombie) {
        int exit_status = 0;
        if (proc_number(fields[52], exit_status)) {
            if (WIFSIGNALED(exit_status))
                record.pbi_xstatus = guest_signal_number(WTERMSIG(exit_status)) | (WCOREDUMP(exit_status) ? 0x80 : 0);
            else if (WIFEXITED(exit_status))
                record.pbi_xstatus = WEXITSTATUS(exit_status) << 8;
        }
    }
    return 0;
}
}

int snapshot_proc_pidinfo(int pid, int flavor, uint64_t arg, void *buffer, int buffersize,
                          std::string_view guestName, bool secureExecution) {
    const auto fail = [](int error) {
        guest_errno = darwin_errno(error);
        return 0;
    };
    const bool full = flavor == PROC_PIDTBSDINFO;
    if (!full && flavor != PROC_PIDT_SHORTBSDINFO) return fail(EINVAL);
    const int size = full ? sizeof(proc_bsdinfo) : sizeof(proc_bsdshortinfo);
    if (buffersize < size) return fail(buffersize < 0 ? EINVAL : ENOMEM);
    if (pid <= 0) return fail(ESRCH);
    if (!buffer) return fail(EFAULT);
    proc_bsdinfo bsd{};
    try {
        if (int error = read_proc_bsdinfo(pid, arg != 0, full, guestName, secureExecution, bsd)) return fail(error);
    } catch (const std::bad_alloc &) {
        return fail(ENOMEM);
    }
    proc_bsdshortinfo brief{};
    if (!full) {
        brief.pbsi_pid = bsd.pbi_pid;
        brief.pbsi_ppid = bsd.pbi_ppid;
        brief.pbsi_pgid = bsd.pbi_pgid;
        brief.pbsi_status = bsd.pbi_status;
        std::memcpy(brief.pbsi_comm, bsd.pbi_comm, sizeof(brief.pbsi_comm));
        brief.pbsi_flags = bsd.pbi_flags & ~(PROC_FLAG_SLEADER | PROC_FLAG_CTTY);
        brief.pbsi_uid = bsd.pbi_uid;
        brief.pbsi_gid = bsd.pbi_gid;
        brief.pbsi_ruid = bsd.pbi_ruid;
        brief.pbsi_rgid = bsd.pbi_rgid;
        brief.pbsi_svuid = bsd.pbi_svuid;
        brief.pbsi_svgid = bsd.pbi_svgid;
    }
    return proc_copy_result(full ? static_cast<const void *>(&bsd) : static_cast<const void *>(&brief),
                            buffer, static_cast<size_t>(size));
}

int snapshot_proc_pidfdinfo(int pid, int fd, int flavor, void *buffer, int buffersize) {
    static_assert(sizeof(vnode_fdinfo) == 176 && sizeof(vnode_fdinfowithpath) == 1200);
    if (pid <= 0) return proc_failure(ESRCH);
    if (fd < 0) return proc_failure(EBADF);
    const bool withPath = flavor == PROC_PIDFDVNODEPATHINFO;
    if (!withPath && flavor != PROC_PIDFDVNODEINFO) return proc_failure(EINVAL);
    const int size = withPath ? sizeof(vnode_fdinfowithpath) : sizeof(vnode_fdinfo);
    if (!buffer) return proc_failure(EFAULT);
    if (buffersize < size) return proc_failure(buffersize < 0 ? EINVAL : ENOMEM);

    const ProcDescriptor process{open_proc_directory(pid)};
    if (process.fd < 0) return proc_failure(errno == ENOENT ? ESRCH : errno);
    char name[32];
    std::snprintf(name, sizeof(name), "fd/%d", fd);
    const ProcDescriptor file{::openat(process.fd, name, O_PATH | O_CLOEXEC)};
    if (file.fd < 0) return proc_failure(errno == ENOENT ? EBADF : errno);
    struct stat st{};
    if (::fstat(file.fd, &st)) return proc_failure(errno);

    vnode_fdinfowithpath result{};
    auto &vnode = result.pvip.vip_vi;
    switch (st.st_mode & S_IFMT) {
        case S_IFREG: vnode.vi_type = 1; break;
        case S_IFDIR: vnode.vi_type = 2; break;
        case S_IFBLK: vnode.vi_type = 3; break;
        case S_IFCHR: vnode.vi_type = 4; break;
        case S_IFLNK: vnode.vi_type = 5; break;
        default: return proc_failure(EBADF);
    }
    auto &out = vnode.vi_stat;
    int32_t dev, rdev;
    if (!device_name(major(st.st_dev), minor(st.st_dev), dev) ||
        !device_name(major(st.st_rdev), minor(st.st_rdev), rdev)) return 0;
    if (st.st_nlink > UINT16_MAX || st.st_blksize > INT32_MAX) return proc_failure(EOVERFLOW);
    out.vst_dev = dev;
    out.vst_rdev = rdev;
    out.vst_mode = st.st_mode;
    out.vst_nlink = st.st_nlink;
    out.vst_ino = st.st_ino;
    out.vst_uid = st.st_uid;
    out.vst_gid = st.st_gid;
    out.vst_atime = st.st_atim.tv_sec;
    out.vst_atimensec = st.st_atim.tv_nsec;
    out.vst_mtime = st.st_mtim.tv_sec;
    out.vst_mtimensec = st.st_mtim.tv_nsec;
    out.vst_ctime = st.st_ctim.tv_sec;
    out.vst_ctimensec = st.st_ctim.tv_nsec;
    out.vst_size = st.st_size;
    out.vst_blocks = st.st_blocks;
    out.vst_blksize = st.st_blksize;
    struct statfs volume{};
    if (::fstatfs(file.fd, &volume))
        return proc_failure(errno);
    static_assert(sizeof(volume.f_fsid) == sizeof(vnode.vi_fsid));
    std::memcpy(&vnode.vi_fsid, &volume.f_fsid, sizeof(vnode.vi_fsid));

    if (withPath) {
        const auto length = ::readlinkat(process.fd, name, result.pvip.vip_path, sizeof(result.pvip.vip_path));
        if (length < 0) return proc_failure(errno == ENOENT ? EBADF : errno);
        if (size_t(length) == sizeof(result.pvip.vip_path)) return proc_failure(ENAMETOOLONG);
    }

    // Linux fdinfo identifies descriptor flags and the live OFD position.
    std::snprintf(name, sizeof(name), "fdinfo/%d", fd);
    try {
        std::string info;
        if (int error = read_proc_file(process.fd, name, info))
            return proc_failure(error == ESRCH ? EBADF : error);
        std::string_view lines(info);
        int flags = 0;
        bool foundFlags = false, foundOffset = false;
        while (!lines.empty()) {
            const auto newline = lines.find('\n');
            auto line = lines.substr(0, newline);
            lines.remove_prefix(line.size() + (newline != lines.npos));
            if (line.starts_with("flags:")) {
                line.remove_prefix(6);
                foundFlags = proc_number(proc_word(line), flags, 8);
            } else if (line.starts_with("pos:")) {
                line.remove_prefix(4);
                foundOffset = proc_number(proc_word(line), result.pfi.fi_offset);
            }
        }
        if (!foundFlags || !foundOffset) return proc_failure(EIO);
        result.pfi.fi_openflags = darwin_open_flags(flags & ~O_CLOEXEC);
        if (!(flags & O_PATH)) ++result.pfi.fi_openflags;
        result.pfi.fi_status = flags & O_CLOEXEC ? PROC_FP_CLEXEC : 0;
        result.pfi.fi_type = PROX_FDTYPE_VNODE;
    } catch (const std::bad_alloc &) {
        return proc_failure(ENOMEM);
    }
    return proc_copy_result(&result, buffer, size);
}

int snapshot_proc_regionfilename(int pid, uint64_t address, void *buffer, uint32_t buffersize) {
    constexpr uint32_t maximumGuestPath = sizeof(vnode_info_path::vip_path);
    if (buffersize < maximumGuestPath) return proc_failure(ENOMEM);
    if (pid <= 0) return proc_failure(ESRCH);
    if (!buffer) return proc_failure(EFAULT);
    const ProcDescriptor directory{open_proc_directory(pid)};
    if (directory.fd < 0) return proc_failure(errno == ENOENT ? ESRCH : errno);
    try {
        std::string maps;
        if (int error = read_proc_file(directory.fd, "maps", maps)) return proc_failure(error);
        std::string_view lines(maps);
        while (!lines.empty()) {
            const auto newline = lines.find('\n');
            auto line = lines.substr(0, newline);
            lines.remove_prefix(line.size() + (newline != lines.npos));
            const auto range = proc_word(line);
            const auto dash = range.find('-');
            uint64_t start, end;
            if (dash == range.npos || !proc_number(range.substr(0, dash), start, 16) ||
                !proc_number(range.substr(dash + 1), end, 16)) continue;
            if (address < start) break;
            if (address >= end) continue;
            for (unsigned field = 0; field < 4; ++field) proc_word(line);
            const auto position = line.find_first_not_of(" \t");
            if (position == line.npos || line[position] != '/') return proc_failure(ENOENT);
            line.remove_prefix(position);
            std::string path(line);
            if (path.size() >= maximumGuestPath) return proc_failure(ENAMETOOLONG);
            return proc_copy_result(path.c_str(), buffer, path.size() + 1) ? int(path.size()) : 0;
        }
    } catch (const std::bad_alloc &) {
        return proc_failure(ENOMEM);
    }
    return proc_failure(ENOENT);
}

int snapshot_proc_listpids(uint32_t type, uint32_t typeinfo, void *buffer, int buffersize) {
    const auto fail = [](int error) {
        guest_errno = darwin_errno(error);
        return 0;
    };
    if (type < PROC_ALL_PIDS || type > PROC_PPID_ONLY) return fail(EINVAL);
    constexpr int pidSize = sizeof(int32_t);
    if (buffer && buffersize < pidSize) return fail(buffersize < 0 ? EINVAL : ENOMEM);

    std::unique_ptr<DIR, decltype(&::closedir)> directory(::opendir("/proc"), ::closedir);
    if (!directory) return fail(errno);
    // Leave spare entries for processes created between the size and data queries.
    constexpr int spare = 20;
    const int limit = buffer ? buffersize / pidSize : std::numeric_limits<int>::max() / pidSize - spare;
    int count = 0;
    try {
        while (count < limit) {
            errno = 0;
            const dirent *entry = ::readdir(directory.get());
            if (!entry) {
                if (errno) return fail(errno);
                break;
            }
            int32_t pid;
            if (!proc_number(entry->d_name, pid) || pid <= 0) continue;
            if (type != PROC_ALL_PIDS) {
                proc_bsdinfo process{};
                if (read_proc_bsdinfo(pid, true, false, {}, false, process)) continue;
                switch (type) {
                    case PROC_PGRP_ONLY: if (process.pbi_pgid != typeinfo) continue; break;
                    case PROC_TTY_ONLY:
                        if (!(process.pbi_flags & PROC_FLAG_CONTROLT) || process.e_tdev != typeinfo) continue;
                        break;
                    case PROC_UID_ONLY: if (process.pbi_uid != typeinfo) continue; break;
                    case PROC_RUID_ONLY: if (process.pbi_ruid != typeinfo) continue; break;
                    case PROC_PPID_ONLY: if (process.pbi_ppid != typeinfo) continue; break;
                }
            }
            if (buffer) std::memcpy(static_cast<unsigned char *>(buffer) + count * pidSize, &pid, pidSize);
            ++count;
        }
    } catch (const std::bad_alloc &) {
        return fail(ENOMEM);
    }
    return (count + (buffer ? 0 : spare)) * pidSize;
}

int snapshot_self_rusage(int pid, int flavor, void *buffer) {
    const auto fail = [](int error) {
        guest_errno = darwin_errno(error);
        return -1;
    };
    // Darwin's versions append 64-bit fields after the common UUID.
    constexpr std::array<size_t, 7> fieldsByVersion{10, 16, 18, 27, 35, 36, 48};
    if (flavor < 0 || size_t(flavor) >= fieldsByVersion.size()) return fail(EINVAL);
    if (!buffer) return fail(EFAULT);
    if (pid != ::getpid()) return fail(ESRCH);
    rusage usage{};
    if (snapshot_rusage(&usage)) return fail(errno);

    struct {
        uint8_t uuid[16];
        uint64_t userTime, systemTime, idleWakeups, interruptWakeups, pageIns;
        uint64_t wiredSize, residentSize;
        uint64_t remaining[41];
    } result{};
    static_assert(sizeof(result) == 16 + 48 * sizeof(uint64_t));
    const auto nanoseconds = [](timeval time) {
        return uint64_t(time.tv_sec) * 1000000000 + uint64_t(time.tv_usec) * 1000;
    };
    result.userTime = nanoseconds(usage.ru_utime);
    result.systemTime = nanoseconds(usage.ru_stime);
    result.pageIns = usage.ru_majflt;
    uint64_t totalPages, residentPages;
    std::ifstream memory("/proc/self/statm");
    const long pageSize = sysconf(_SC_PAGESIZE);
    if (pageSize > 0 && memory >> totalPages >> residentPages)
        result.residentSize = residentPages * uint64_t(pageSize);
    const auto bytes = 16 + fieldsByVersion[size_t(flavor)] * sizeof(uint64_t);
    iovec local{&result, bytes}, remote{buffer, bytes};
    if (::process_vm_writev(::getpid(), &local, 1, &remote, 1, 0) != ssize_t(bytes)) return fail(EFAULT);
    return 0;
}

int host_uuid(const char *machineId, unsigned char id[16]) {
    if (!id) {
        guest_errno = darwin_errno(EFAULT);
        return -1;
    }
    std::memset(id, 0, 16);
    int fd = ::open(machineId, O_RDONLY | O_CLOEXEC);
    char text[64]{};
    ssize_t n = fd >= 0 ? ::read(fd, text, sizeof(text) - 1) : -1;
    if (fd >= 0)
        ::close(fd);
    const char *src = n > 0 ? text : "mine-host";
    uint64_t h1 = 14695981039346656037ull, h2 = 1099511628211ull;
    for (size_t i = 0; src[i]; ++i) {
        h1 = (h1 ^ static_cast<unsigned char>(src[i])) * 1099511628211ull;
        h2 = (h2 ^ static_cast<unsigned char>(src[i])) * 14695981039346656037ull;
    }
    std::memcpy(id, &h1, 8);
    std::memcpy(id + 8, &h2, 8);
    id[6] = static_cast<unsigned char>((id[6] & 0x0f) | 0x50);
    id[8] = static_cast<unsigned char>((id[8] & 0x3f) | 0x80);
    return 0;
}
} // namespace mine
