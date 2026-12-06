// SPDX-License-Identifier: MIT
#include "process.hpp"
#include "process_snapshot.hpp"
#include "environment_snapshot.hpp"
#include "allocation.hpp"
#include "guest_target.hpp"
#include "hardware.hpp"
#include "kqueue.hpp"
#include "namespace_path.hpp"
#include "signals.hpp"
#include "sockets.hpp"
#include "vm.hpp"
#include "../system/threads.hpp"
#include "../launcher/exec_signals.hpp"
#include "../launcher/syscall_dispatch.hpp"
#include "../launcher/native_arena.h"
#include <sys/syscall.h>
#include <algorithm>
#include <array>
#include <charconv>
#include <elf.h>
#include <fcntl.h>
#include <unordered_map>
#include <sys/wait.h>
#include "../../sdk/include/libproc.h"
#include "../../sdk/include/mine/kinfo_abi.h"
#include <string_view>
#include <sys/resource.h>
#include <sys/time.h>
#include <sys/single_threaded.h>
#include <sys/uio.h>
#include <vector>
#include <set>
#include <utility>
#include <grp.h>
#include "../launcher/supervisor.hpp"
#include "loader.hpp"
#include <atomic>
#include <cerrno>
#include <cstdlib>
#include <cstring>
#include <ctime>
#include <mutex>
#include <sys/auxv.h>
#include <unistd.h>

namespace mine {
extern thread_local int guest_errno;
namespace {
std::mutex environment_mutex;
char ***environment_slot = nullptr;
// Remember secure exec and credential changes for the lifetime of the guest.
std::atomic<bool> tainted{false};
bool forked_guest = false;
void host_process_init(int *argc, char ***argv, char ***environment, char **name) {
    std::lock_guard lock(environment_mutex);
    *argc = active_loader->argc;
    *argv = active_loader->argv;
    *environment = active_loader->envp;
    environment_slot = environment;
    *name = *argc && (*argv)[0] ? (*argv)[0] : const_cast<char *>("");
    if (auto slash = std::strrchr(*name, '/'))
        *name = slash + 1;
    tainted = getauxval(AT_SECURE) || getuid() != geteuid() || getgid() != getegid();
}
char **environment_locked() {
    return environment_slot ? *environment_slot : active_loader->envp;
}
int host_environment(int operation, const char *name, const char *value, int overwrite) {
    // Linux's putenv("NAME") removes a variable; Darwin UNIX03 rejects it.
    if (!name || !*name ||
        (operation == 2 ? !std::strchr(name, '=') : std::strchr(name, '=') != nullptr) ||
        (operation == 0 && !value)) {
        guest_errno = 22;
        return -1;
    }
    std::lock_guard lock(environment_mutex);
    // These arrays contain only ABI-identical char pointers. The guest's CRT
    // slot is authoritative, including direct _NSGetEnviron replacements.
    ::environ = environment_locked();
    int status = operation == 0   ? ::setenv(name, value, overwrite)
                 : operation == 1 ? ::unsetenv(name)
                                  : ::putenv(const_cast<char *>(name));
    if (environment_slot)
        *environment_slot = ::environ;
    if (status)
        guest_errno = darwin_errno(errno);
    return status;
}
int host_current_kinfo(kinfo_proc *record) {
    const auto name = active_loader->executable.filename().string();
    return current_kinfo(record, name.c_str());
}
int host_issetugid() {
    if (getauxval(AT_SECURE) || getuid() != geteuid() || getgid() != getegid())
        tainted.store(true, std::memory_order_relaxed);
    return tainted.load(std::memory_order_relaxed);
}
int host_setuid(uid_t uid) {
    constexpr uid_t unchanged = static_cast<uid_t>(-1);
    if (uid == unchanged) {
        guest_errno = darwin_errno(EINVAL);
        return -1;
    }

    uid_t real, effective, saved;
    if (::getresuid(&real, &effective, &saved)) {
        guest_errno = darwin_errno(errno);
        return -1;
    }
    bool privileged = effective == 0;
    if (!privileged && uid != real && uid != saved) {
        guest_errno = darwin_errno(EPERM);
        return -1;
    }

    // libc applies the change to every Linux thread. Darwin updates the real
    // and saved IDs only for a privileged caller.
    const uid_t permanent = privileged ? uid : unchanged;
    if (::setresuid(permanent, uid, permanent)) {
        guest_errno = darwin_errno(errno);
        return -1;
    }
    if (uid != effective || (privileged && (uid != real || uid != saved)))
        tainted.store(true, std::memory_order_relaxed);
    return 0;
}
int host_setgid(gid_t gid) {
    constexpr gid_t unchanged = static_cast<gid_t>(-1);
    if (gid == unchanged) {
        guest_errno = darwin_errno(EINVAL);
        return -1;
    }
    gid_t real, effective, saved;
    if (::getresgid(&real, &effective, &saved)) {
        guest_errno = darwin_errno(errno);
        return -1;
    }
    bool privileged = effective == 0;
    if (!privileged && gid != real && gid != saved) {
        guest_errno = darwin_errno(EPERM);
        return -1;
    }
    const gid_t permanent = privileged ? gid : unchanged;
    if (::setresgid(permanent, gid, permanent)) {
        guest_errno = darwin_errno(errno);
        return -1;
    }
    if (gid != effective || (privileged && (gid != real || gid != saved)))
        tainted.store(true, std::memory_order_relaxed);
    return 0;
}
int host_getgroups(int count, gid_t *groups) {
    int result = ::getgroups(count, groups);
    if (result < 0) guest_errno = darwin_errno(errno);
    return result;
}
int host_setgroups(int count, const gid_t *groups) {
    if (count < 0) {
        guest_errno = darwin_errno(EINVAL);
        return -1;
    }
    if (::setgroups(size_t(count), groups)) {
        guest_errno = darwin_errno(errno);
        return -1;
    }
    return 0;
}
int host_initgroups(const char *name, gid_t base) {
    if (!name) {
        guest_errno = darwin_errno(EINVAL);
        return -1;
    }
    if (::initgroups(name, base)) {
        guest_errno = darwin_errno(errno);
        return -1;
    }
    return 0;
}
int host_getlogin(char *name, size_t length) {
    if (!name || !length) {
        guest_errno = darwin_errno(EINVAL);
        return -1;
    }
    const char *login = ::getlogin();
    if (!login) {
        guest_errno = darwin_errno(errno);
        return -1;
    }
    const size_t needed = std::strlen(login);
    if (needed + 1 > length) {
        guest_errno = darwin_errno(ERANGE);
        return -1;
    }
    std::memcpy(name, login, needed + 1);
    return 0;
}
int host_getloadavg(double *averages, int count) {
    if (!averages || count < 0 || count > 3) {
        guest_errno = darwin_errno(EINVAL);
        return -1;
    }
    const int result = ::getloadavg(averages, count);
    if (result < 0) guest_errno = darwin_errno(errno);
    return result;
}
int host_gethostname(char *name, size_t size) {
    int status = ::gethostname(name, size);
    if (status)
        guest_errno = darwin_errno(errno);
    return status;
}
int host_io_policy(int setting, int type, int scope, int policy) {
    // Darwin's disk classes ordered as Linux best effort tiers, plus idle.
    static constexpr int best_effort = 2 << 13;
    static constexpr int idle = 3 << 13;
    static constexpr int native[] = {0, best_effort, best_effort | 7, idle,
                                     best_effort | 6, best_effort | 4};
    auto failure = [](int error) { guest_errno = darwin_errno(error); return -1; };
    if (scope < 0 || scope > 2 || type < 0) return failure(EINVAL);
    if (type != 0 || scope == 2) return failure(ENOTSUP);
    if (setting && (policy < 0 || policy >= int(sizeof(native) / sizeof(*native))))
        return failure(EINVAL);
    constexpr int process_or_tid = 1; // IOPRIO_WHO_PROCESS also accepts a Linux TID.
    if (setting) {
        if (scope == 0) {
            int error = set_process_disk_priority(native[policy]);
            return error ? failure(error) : 0;
        }
        if (::syscall(SYS_ioprio_set, process_or_tid, 0, native[policy])) return failure(errno);
        return 0;
    }
    int value = 0;
    if (scope == 0) {
        if (int error = get_process_disk_priority(&value)) return failure(error);
    } else {
        value = ::syscall(SYS_ioprio_get, process_or_tid, 0);
        if (value < 0) return failure(errno);
    }
    switch (value >> 13) {
    case 0: return 0;
    case 1: return 1;
    case 2:
        if ((value & 7) < 4) return 1;
        if ((value & 7) == 4) return 5;
        return (value & 7) < 7 ? 4 : 2;
    case 3: return 3;
    default: return failure(ENOTSUP);
    }
}
int host_proc_name(int pid, void *buffer, uint32_t capacity) {
    // The Darwin long process name field occupies 32 bytes, including NUL.
    char name[32]{};
    auto fail_name = [](int error) {
        guest_errno = darwin_errno(error);
        return 0;
    };
    if (capacity < sizeof(name)) return fail_name(ENOMEM);
    if (!buffer) return fail_name(EFAULT);
    if (pid <= 0) return fail_name(ESRCH);

    pid_t self = ::getpid();
    if (pid == self && active_loader) {
        // The Linux executable is Mine. Return the running Mach-O's name.
        auto filename = active_loader->executable.filename().string();
        auto size = filename.copy(name, sizeof(name) - 1);
        name[size] = '\0';
    } else {
        char path[64];
        std::snprintf(path, sizeof(path), "/proc/%d/comm", pid);
        int fd = ::open(path, O_RDONLY | O_CLOEXEC);
        if (fd < 0) return fail_name(errno == ENOENT ? ESRCH : errno);
        ssize_t count;
        do { count = ::read(fd, name, sizeof(name) - 1); } while (count < 0 && errno == EINTR);
        int read_error = errno;
        ::close(fd);
        if (count <= 0) return fail_name(count < 0 ? read_error : ESRCH);
        if (name[count - 1] == '\n') name[count - 1] = '\0';
    }

    iovec local{name, sizeof(name)}, remote{buffer, sizeof(name)};
    if (::process_vm_writev(self, &local, 1, &remote, 1, 0) != sizeof(name))
        return fail_name(EFAULT);
    return static_cast<int>(std::strlen(name));
}
void host_timezone(long *seconds_west, int *uses_dst, char **names) {
    std::lock_guard lock(environment_mutex);
    // Match getenv/setenv, including a directly replaced guest CRT environment.
    ::environ = environment_locked();
    ::tzset();
    *seconds_west = ::timezone;
    *uses_dst = ::daylight;
    names[0] = ::tzname[0];
    names[1] = ::tzname[1];
}
size_t host_environment_snapshot(char *out, size_t capacity) {
    std::lock_guard lock(environment_mutex);
    return copyEnvironment(environment_locked(), out, capacity);
}
} // namespace
int process_issetugid() {
    return host_issetugid();
}
int replace_translated_environment(int operation,const char *name,const char *value,int overwrite,
                                   char **guestVector) {
    std::lock_guard lock(environment_mutex);
    int result=operation==0 ? ::setenv(name,value,overwrite)
        : operation==1 ? ::unsetenv(name) : ::putenv(const_cast<char *>(name));
    if (result) guest_errno=darwin_errno(errno);
    else active_loader->envp=guestVector;
    return result;
}
char *process_getenv(const char *name) {
    if (!name)
        return nullptr;
    // Darwin's finder treats the first '=' as the end of the lookup name.
    size_t length = std::strcspn(name, "=");
    std::lock_guard lock(environment_mutex);
    char **environment = environment_locked();
    for (char **entry = environment; entry && *entry; ++entry)
        if (!std::strncmp(*entry, name, length) && (*entry)[length] == '=')
            return *entry + length + 1;
    return nullptr;
}
static const char *exec_path_locked() {
    for (char **entry = environment_locked(); entry && *entry; ++entry)
        if (!std::strncmp(*entry, "PATH=", 5))
            return *entry + 5;
    return "/usr/bin:/bin:/usr/sbin:/sbin";
}
std::string process_exec_path() {
    std::lock_guard lock(environment_mutex);
    return exec_path_locked();
}
namespace {
std::mutex pipe_mutex;
std::unordered_map<FILE *, pid_t> owned_pipes;
struct ShellTools {
    fs::path directory;
    std::unordered_map<std::string,fs::path> paths;
    std::unordered_map<std::string,fs::path> absolute_paths;
    pid_t owner = getpid();
    ~ShellTools() {
        if (!directory.empty() && owner == getpid()) {
            std::error_code ignored;
            fs::remove_all(directory, ignored);
        }
    }
};
// Accessed under environment_mutex. All wrappers share the existing native
// exec bootstrap, and contain no application-specific command parsing.
std::unordered_map<std::string, std::unique_ptr<ShellTools>> shell_tools;
std::string native_executable() {
    char path[PATH_MAX];
    ssize_t n = ::readlink("/proc/self/exe", path, sizeof(path) - 1);
    if (n <= 0 || n == ssize_t(sizeof(path) - 1)) return {};
    return std::string(path, size_t(n));
}
ShellTools *runtime_shell_tools(const std::string &loader) {
    if (!active_loader) return nullptr;
    std::string key = active_loader->runtime.string() + ":" + std::to_string(active_loader->cpu);
    if (auto found = shell_tools.find(key); found != shell_tools.end()) return found->second.get();
    std::vector<std::pair<std::string,fs::path>> tools;
    for(const char *directory:{"usr/bin","usr/sbin"}) {
        std::error_code error;
        fs::directory_iterator iterator(active_loader->runtime/directory,error),end;
        while (!error && iterator != end) {
            if (iterator->is_regular_file(error)) {
                try {
                    MachO image(iterator->path(), active_loader->cpu);
                    if (image.filetype==2 && image.cpu==active_loader->cpu) tools.emplace_back(directory,iterator->path());
                } catch (const Error &) { /* Native files retain their normal PATH resolution. */ }
            }
            iterator.increment(error);
        }
    }
    auto value = std::make_unique<ShellTools>();
    if (!tools.empty()) {
        std::string pattern = "/tmp/mine-shell-tools-XXXXXX";
        if (!::mkdtemp(pattern.data())) throw std::system_error(errno, std::generic_category());
        value->directory = pattern;
        auto helper = fs::path(loader).parent_path() / "mine-exec-normalize";
        for (const auto &[directory,tool]:tools) {
            auto destination=value->directory/directory;
            fs::create_directories(destination);
            value->paths["/"+directory]=destination;
            auto wrapper = destination / tool.filename();
            if (::symlink(helper.c_str(), wrapper.c_str()))
                throw std::system_error(errno, std::generic_category());
            value->absolute_paths.emplace((fs::path("/") / directory / tool.filename()).string(),
                                          std::move(wrapper));
        }
    }
    auto *result = value.get();
    shell_tools.emplace(std::move(key), std::move(value));
    return result;
}
std::string shell_absolute_tool(std::string_view command, const ShellTools &tools) {
    constexpr std::string_view separators = " \t\r\n;|&()<>";
    size_t first = command.find_first_not_of(" \t\r\n");
    if (first == command.npos) return {};
    const char quote = command[first];
    const bool quoted = quote == '\'' || quote == '"';
    size_t start = first + quoted;
    size_t end = quoted ? command.find(quote, start) : command.find_first_of(separators, start);
    if (quoted && (end == command.npos ||
                   (end + 1 < command.size() && separators.find(command[end + 1]) == separators.npos)))
        return {};
    if (end == command.npos) end = command.size();
    auto path = command.substr(start, end - start);
    // Let the host shell handle expansions and compound words unchanged.
    if (!path.starts_with('/') || path.find_first_not_of(
            "/._-+0123456789ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz") != path.npos)
        return {};
    auto tool = tools.absolute_paths.find(std::string(path));
    if (tool == tools.absolute_paths.end()) return {};
    std::string result(command.substr(0, first));
    result += tool->second.native();
    result += command.substr(end + quoted);
    return result;
}
int wait_child(pid_t child) {
    int status;
    pid_t done;
    do {
        done = ::waitpid(child, &status, 0);
    } while (done < 0 && errno == EINTR);
    return done < 0 ? -1 : status;
}
int shell_spawn(pid_t *pid, const char *command, posix_spawn_file_actions_t *actions,
                const posix_spawnattr_t *attributes, ExecSpawn &spawn) {
    char *args[] = {const_cast<char *>("sh"), const_cast<char *>("-c"), const_cast<char *>("--"),
                    const_cast<char *>(command), nullptr};
    // The authoritative environment remains stable throughout libc's spawn.
    // Neither the shell lifetime nor the wait holds this lock.
    std::lock_guard lock(environment_mutex);
    try {
        const std::string loader = native_executable();
        ShellTools *tools = runtime_shell_tools(loader);
        if (!tools || tools->directory.empty())
            return spawn.spawn(pid, "/bin/sh", actions, attributes, args, environment_locked());
        std::string rewritten = shell_absolute_tool(command, *tools);
        if (!rewritten.empty()) args[3] = rewritten.data();
        std::string path;
        for (std::string_view remaining(exec_path_locked());;) {
            auto colon = remaining.find(':');
            auto component = remaining.substr(0, colon);
            for(const auto &[directory,wrappers]:tools->paths)
                if(component==directory || component==(active_loader->runtime/directory.substr(1)).string()) {
                    path+=wrappers.string();path+=':';break;
                }
            path.append(component);
            if (colon == remaining.npos) break;
            path += ':'; remaining.remove_prefix(colon + 1);
        }
        std::vector<std::string> values;
        for (char **entry = environment_locked(); entry && *entry; ++entry)
            if (std::strncmp(*entry, "PATH=", 5) && std::strncmp(*entry, "MINE_SHELL_TOOL_", 16))
                values.emplace_back(*entry);
        values.push_back("PATH=" + path);
        values.push_back("MINE_SHELL_TOOL_LOADER=" + loader);
        values.push_back("MINE_SHELL_TOOL_RUNTIME=" + active_loader->runtime.string());
        values.push_back("MINE_SHELL_TOOL_DIRECTORY=" + tools->directory.string());
        values.push_back(std::string("MINE_SHELL_TOOL_TARGET=") + selected_guest_target());
        values.push_back(std::string("MINE_SHELL_TOOL_ENTRY=") +
                         (active_loader->cpu == cpu_arm64 ? "__exec_arm64" : "__exec"));
        std::vector<char *> environment;
        for (auto &value : values) environment.push_back(value.data());
        environment.push_back(nullptr);
        return spawn.spawn(pid, "/bin/sh", actions, attributes, args, environment.data());
    } catch (const std::bad_alloc &) { return ENOMEM; }
      catch (const std::system_error &error) { return error.code().value(); }
}
std::mutex system_mutex;
unsigned system_users = 0;
struct sigaction system_interrupt{}, system_quit{};
struct SystemSignals {
    sigset_t previous{}, canonical{};
    sigset_t defaults{};
    int error = 0;
    bool active = false;
    SystemSignals() {
        error = exec_signal_mask(&canonical);
        if (error)
            return;
        sigset_t child;
        sigemptyset(&child);
        sigaddset(&child, SIGCHLD);
        error = pthread_sigmask(SIG_BLOCK, &child, &previous);
        if (error)
            return;
        std::lock_guard lock(system_mutex);
        if (!system_users) {
            struct sigaction ignore{};
            ignore.sa_handler = SIG_IGN;
            sigemptyset(&ignore.sa_mask);
            if (sigaction(SIGINT, &ignore, &system_interrupt)) {
                error = errno;
            } else if (sigaction(SIGQUIT, &ignore, &system_quit)) {
                error = errno;
                sigaction(SIGINT, &system_interrupt, nullptr);
            }
        }
        if (error) {
            pthread_sigmask(SIG_SETMASK, &previous, nullptr);
            return;
        }
        ++system_users;
        active = true;
        sigemptyset(&defaults);
        if (system_interrupt.sa_handler != SIG_IGN)
            sigaddset(&defaults, SIGINT);
        if (system_quit.sa_handler != SIG_IGN)
            sigaddset(&defaults, SIGQUIT);
    }
    ~SystemSignals() {
        if (!active)
            return;
        {
            std::lock_guard lock(system_mutex);
            if (!--system_users) {
                sigaction(SIGINT, &system_interrupt, nullptr);
                sigaction(SIGQUIT, &system_quit, nullptr);
            }
        }
        pthread_sigmask(SIG_SETMASK, &previous, nullptr);
    }
};
int normalized_system(const char *command) {
    SystemSignals signals;
    if (signals.error) {
        errno = signals.error;
        return -1;
    }
    posix_spawnattr_t attributes;
    int error = posix_spawnattr_init(&attributes);
    if (error) {
        errno = error;
        return -1;
    }
    if (!error)
        error = posix_spawnattr_setsigmask(&attributes, &signals.canonical);
    if (!error)
        error = posix_spawnattr_setsigdefault(&attributes, &signals.defaults);
    if (!error)
        error =
            posix_spawnattr_setflags(&attributes, POSIX_SPAWN_SETSIGMASK | POSIX_SPAWN_SETSIGDEF);
    posix_spawn_file_actions_t actions;
    bool initialized = false;
    if (!error) {
        error = posix_spawn_file_actions_init(&actions);
        initialized = !error;
    }
    ExecSpawn spawn(-1);
    if (!error)
        error = spawn.prepare(&actions);
    pid_t child = -1;
    if (!error)
        error = shell_spawn(&child, command ? command : "exit 0", &actions, &attributes, spawn);
    if (initialized)
        posix_spawn_file_actions_destroy(&actions);
    posix_spawnattr_destroy(&attributes);
    int status;
    if (error) {
        errno = error;
        status = 127 << 8;
    } else
        status = wait_child(child);
    if (!command)
        return status == 0;
    return status;
}
} // namespace
FILE *process_popen(const char *command, const char *mode) {
    // Use one owned fdopen stream representation for both backends. This keeps
    // pipe close/reopen and child ownership independent of host proc streams.
    if (!command || !mode || (std::strcmp(mode, "r") && std::strcmp(mode, "w"))) {
        errno = EINVAL;
        return nullptr;
    }
    // Serialize pipe creation/registration so a child closes every earlier
    // popen descriptor, without closing unrelated inheritable descriptors.
    std::lock_guard lock(pipe_mutex);
    int pair[2];
    if (pipe2(pair, O_CLOEXEC))
        return nullptr;
    bool reading = *mode == 'r';
    int parent = pair[reading ? 0 : 1], childfd = pair[reading ? 1 : 0];
    FILE *file = ::fdopen(parent, mode);
    if (!file) {
        int error = errno;
        close(pair[0]);
        close(pair[1]);
        errno = error;
        return nullptr;
    }
    int error = 0;
    int flags = fcntl(parent, F_GETFD);
    if (flags < 0 || fcntl(parent, F_SETFD, flags & ~FD_CLOEXEC) < 0)
        error = errno;
    if (!error)
        try {
            owned_pipes.emplace(file, -1);
        } catch (const std::bad_alloc &) {
            error = ENOMEM;
        }
    posix_spawn_file_actions_t actions;
    bool initialized = false;
    if (!error) {
        error = posix_spawn_file_actions_init(&actions);
        initialized = !error;
    }
    int target = reading ? STDOUT_FILENO : STDIN_FILENO;
    if (!error)
        error = posix_spawn_file_actions_adddup2(&actions, childfd, target);
    for (auto [other, pid] : owned_pipes) {
        if (error)
            break;
        int fd = ::fileno(other);
        if (fd != target)
            error = posix_spawn_file_actions_addclose(&actions, fd);
    }
    if (!error && childfd != target)
        error = posix_spawn_file_actions_addclose(&actions, childfd);
    ExecSpawn spawn(-1);
    if (!error)
        error = spawn.prepare(&actions);
    pid_t pid = -1;
    if (!error)
        error = shell_spawn(&pid, command, &actions, nullptr, spawn);
    if (initialized)
        posix_spawn_file_actions_destroy(&actions);
    close(childfd);
    if (error) {
        owned_pipes.erase(file);
        ::fclose(file);
        errno = error;
        return nullptr;
    }
    // Portable r/w popen descriptors are inheritable; future popen children
    // close them explicitly. Do not change the process-wide FD limit.
    owned_pipes.find(file)->second = pid;
    return file;
}
int process_pclose(FILE *file) {
    pid_t child = -1;
    {
        std::lock_guard lock(pipe_mutex);
        auto it = owned_pipes.find(file);
        if (it != owned_pipes.end()) {
            child = it->second;
            owned_pipes.erase(it);
        }
    }
    if (child < 0)
        return ::pclose(file);
    int closed = ::fclose(file), close_error = errno;
    int status = wait_child(child);
    if (closed) {
        errno = close_error;
        return -1;
    }
    return status;
}
FILE *process_freopen(const char *path, const char *mode, FILE *file) {
    pid_t child = -1;
    {
        std::lock_guard lock(pipe_mutex);
        auto it = owned_pipes.find(file);
        if (it != owned_pipes.end()) {
            child = it->second;
            owned_pipes.erase(it);
        }
    }
    FILE *result = ::freopen(path, mode, file);
    int saved = errno;
    if (child >= 0)
        (void)wait_child(child);
    errno = saved;
    return result;
}
int host_system(const char *command) {
    int status;
    if (sud_enabled())
        status = normalized_system(command);
    else {
        {
            std::lock_guard lock(environment_mutex);
            ::environ = environment_locked();
        }
        status = ::system(command);
    }
    if (status < 0) {
        guest_errno = darwin_errno(errno);
        return -1;
    }
    if (!command)
        return status;
    if (WIFSIGNALED(status))
        return guest_signal_number(WTERMSIG(status)) | (WCOREDUMP(status) ? 0x80 : 0);
    return WEXITSTATUS(status) << 8;
}
// Exact own non-cancelling identity boundaries; no libc/driver interposition.
static pid_t bridge_getpid(){return static_cast<pid_t>(mine_native_bridge_syscall(SYS_getpid,0,0,0,0,0,0));}
static pid_t bridge_getppid(){return static_cast<pid_t>(mine_native_bridge_syscall(SYS_getppid,0,0,0,0,0,0));}
static uid_t bridge_getuid(){return static_cast<uid_t>(mine_native_bridge_syscall(SYS_getuid,0,0,0,0,0,0));}
static uid_t bridge_geteuid(){return static_cast<uid_t>(mine_native_bridge_syscall(SYS_geteuid,0,0,0,0,0,0));}
static gid_t bridge_getgid(){return static_cast<gid_t>(mine_native_bridge_syscall(SYS_getgid,0,0,0,0,0,0));}
static gid_t bridge_getegid(){return static_cast<gid_t>(mine_native_bridge_syscall(SYS_getegid,0,0,0,0,0,0));}
struct ForkCallbacks {
    void (*prepare)();
    void (*parent)();
    void (*child)();
};
std::mutex fork_callbacks_mutex;
std::vector<ForkCallbacks> fork_callbacks;

int host_atfork(void (*prepare)(), void (*parent)(), void (*child)()) {
    try {
        std::lock_guard lock(fork_callbacks_mutex);
        fork_callbacks.push_back({prepare, parent, child});
        return 0;
    } catch (const std::bad_alloc &) {
        return darwin_errno(ENOMEM);
    }
}

pid_t fork_guest(bool run_callbacks) {
    // ptrace only follows this launcher's original task and its threads.
    // The SUD child can restore its own syscall dispatcher without a tracer.
    if (!sud_enabled()) {
        guest_errno = darwin_errno(ENOTSUP);
        return -1;
    }
    std::vector<ForkCallbacks> callbacks;
    if (run_callbacks) {
        try {
            std::lock_guard lock(fork_callbacks_mutex);
            callbacks = fork_callbacks;
        } catch (const std::bad_alloc &) {
            guest_errno = darwin_errno(ENOMEM);
            return -1;
        }
    }
    for (auto it = callbacks.rbegin(); it != callbacks.rend(); ++it)
        if (it->prepare)
            it->prepare();

    // A guest SIGCHLD handler can write to a pipe while the VM snapshot is
    // being copied. Defer guest callbacks until all fork locks are released.
    // Keep hardware faults and the native syscall-dispatch signal deliverable.
    sigset_t asynchronous = native_signal_set(0x7fffffff);
    // The raw kernel mask uses this carrier for the guest's SIGSYS.
    sigaddset(&asynchronous, SIGSTKFLT);
    for (int signal : {SIGBUS, SIGFPE, SIGILL, SIGSEGV, SIGTRAP, SIGSYS})
        sigdelset(&asynchronous, signal);
    uint64_t caller_mask = 0;
    long mask_status = mine_arena_syscall(SYS_rt_sigprocmask, SIG_BLOCK,
        reinterpret_cast<long>(&asynchronous), reinterpret_cast<long>(&caller_mask),
        sizeof(caller_mask), 0, 0);
    if (mask_status < 0) {
        for (auto &entry : callbacks)
            if (entry.parent) entry.parent();
        guest_errno = darwin_errno(static_cast<int>(-mask_status));
        return -1;
    }

    active_loader->mutex.lock();
    environment_mutex.lock();
    fork_callbacks_mutex.lock();
    sockets_fork_prepare();
    kqueue_fork_prepare();
    threads_fork_prepare();
    allocation_fork_prepare();
    VMForkState *vm = nullptr;
    int error = vm_fork_prepare(vm);
    void *snapshot = error ? nullptr : guest_ranges_for_fork();
    uint64_t mask;
    if (!error)
        error = snapshot ? mine_arena_fork_begin(&mask) : errno;
    const bool dispatch_paused = error == 0;
    pid_t pid = -1;
    if (dispatch_paused) {
        pid = ::fork();
        error = pid < 0 ? errno : 0;
    }
    const bool child = pid == 0;
    if (snapshot)
        guest_ranges_fork_done(snapshot, child);
    if (vm)
        vm_fork_finish(vm, child);
    allocation_fork_finish(child);
    if (child) {
        forked_guest = true;
        threads_fork_child();
    } else {
        threads_fork_parent();
    }
    kqueue_fork_finish(child);
    sockets_fork_finish(child);
    if (child) {
        new (&fork_callbacks_mutex) std::mutex;
        new (&environment_mutex) std::mutex;
        new (&active_loader->mutex) std::recursive_mutex;
    } else {
        fork_callbacks_mutex.unlock();
        environment_mutex.unlock();
        active_loader->mutex.unlock();
    }
    if (dispatch_paused && mine_arena_fork_attach(child))
        ::_exit(125);
    mine_arena_fork_restore(caller_mask);
    for (auto &entry : callbacks) {
        auto callback = child ? entry.child : entry.parent;
        if (callback)
            callback();
    }
    if (pid < 0)
        guest_errno = darwin_errno(error);
    return pid;
}

pid_t host_fork() { return fork_guest(true); }
pid_t host_vfork() {
    // Suspend the caller until child exec/exit. Private VM permits the child
    // to enter the loader and translate libc without corrupting the parent.
    int release[2];
    if (::pipe2(release, O_CLOEXEC)) {
        guest_errno = darwin_errno(errno);
        return -1;
    }
    pid_t child = fork_guest(false);
    if (child == 0) {
        ::close(release[0]);
        return 0;
    }
    ::close(release[1]);
    if (child > 0) {
        char unused;
        while (::read(release[0], &unused, 1) < 0 && errno == EINTR) {}
    }
    ::close(release[0]);
    return child;
}

int validate_macho_executable(const char *path, bool &is_macho) {
    is_macho = false;
    uint32_t magic = 0;
    int fd = ::open(path, O_RDONLY | O_NONBLOCK | O_CLOEXEC);
    if (fd < 0) return errno;
    ssize_t count;
    do {
        count = ::read(fd, &magic, sizeof(magic));
    } while (count < 0 && errno == EINTR);
    int read_error = count < 0 ? errno : 0;
    ::close(fd);
    if (read_error) return read_error;
    is_macho = count == sizeof(magic) && macho_file_magic(magic);
    if (!is_macho) return 0;
    if (!active_loader || (active_loader->cpu != cpu_arm64 && !sud_enabled())) return ENOTSUP;
    // The Linux kernel checked execute permission before returning ENOEXEC.
    // Mine does not adopt another file owner's identity on guest exec.
    struct stat file{};
    if (::stat(path, &file))
        return errno;
    if (file.st_mode & (S_ISUID | S_ISGID))
        return ENOTSUP;
    try {
        // A universal child follows the parent's selected ISA. Translated
        // children start a fresh interpreter/JIT process and need no SUD.
        MachO image(path, active_loader->cpu);
        if ((image.cpu == cpu_arm64 && (image.subtype & 0xffffff) > 1) ||
            (image.cpu == cpu_x86_64 && (image.subtype & 0xffffff) != 3))
            return -86; // Darwin EBADARCH has no native errno equivalent.
        if (image.filetype != 2 || image.encrypted || (!image.entry && !image.unixthread) ||
            (image.unixthread && (!image.unixthread->pc || !image.unixthread->default_state)))
            return ENOEXEC;
    } catch (const Error &error) {
        if (error.code == "architecture") return -86;
        return ENOEXEC;
    }
    return 0;
}
std::vector<char *> macho_launcher_arguments(const char *path, char *const argv[]) {
    const char *entry = active_loader->cpu == cpu_arm64 ? "__exec_arm64" : "__exec";
    std::vector<char *> args{const_cast<char *>("mine"), const_cast<char *>(entry),
                             const_cast<char *>(active_loader->runtime.c_str()),
                             const_cast<char *>(selected_guest_target()), const_cast<char *>(path)};
    if (argv)
        for (size_t i = 0; argv[i]; ++i)
            args.push_back(argv[i]);
    args.push_back(nullptr);
    return args;
}

int exec_one(const char *path, char *const argv[], char *const envp[], std::string *shell_script) {
    NamespacePath name(path);
    if (name.error())
        return name.error();
    std::string utility;
    if (active_loader) {
        for(const char *directory:{"usr/bin","usr/sbin"}) {
            std::string prefix=std::string("/")+directory+"/";
            if(!std::string_view(path).starts_with(prefix))continue;
            std::string_view leaf(path+prefix.size());
            if (leaf.find('/')==leaf.npos && leaf!="." && leaf!="..") {
                auto installed=active_loader->runtime/directory/leaf;
                struct stat info{};
                if(!::lstat(installed.c_str(),&info) && S_ISREG(info.st_mode))utility=installed.native();
            }
            break;
        }
    }
    const char *native = utility.empty() ? name.get() : utility.c_str();
    const bool single = __libc_single_threaded || (forked_guest && threads_fork_child_is_single());
    const int error = exec_native_image(native, argv, envp, single);
    if (error == ENOEXEC) {
        bool is_macho;
        if (int validation = validate_macho_executable(native, is_macho))
            return is_macho ? validation : error;
        if (is_macho) {
            // Reenter the ELF loader in the caller's existing PID.
            auto args = macho_launcher_arguments(native, argv);
            return exec_native_image("/proc/self/exe", args.data(), envp, single);
        }
        if (shell_script)
            *shell_script = native;
    }
    return error;
}

int exec_search(const char *file, char *const argv[], char *const envp[], std::string_view path) {
    auto candidate = [&](const char *name) {
        std::string script;
        int error = exec_one(name, argv, envp, &script);
        if (error != ENOEXEC || script.empty())
            return error;
        char shell[] = "sh";
        std::vector<char *> args{argv && argv[0] ? argv[0] : shell, script.data()};
        if (argv && argv[0])
            for (size_t i = 1; argv[i]; ++i)
                args.push_back(argv[i]);
        args.push_back(nullptr);
        return exec_one("/bin/sh", args.data(), envp, nullptr);
    };
    if (std::strchr(file, '/'))
        return candidate(file);
    bool denied = false;
    for (std::string_view remaining(path);;) {
        auto colon = remaining.find(':');
        auto directory = remaining.substr(0, colon);
        std::string name(directory.empty() ? "." : directory);
        if (name.back() != '/')
            name.push_back('/');
        name += file;
        if (name.size() < 1024) {
            int error = candidate(name.c_str());
            if (error == EACCES)
                denied = true;
            else if (error != ENOENT && error != ENOTDIR && error != ELOOP && error != ENAMETOOLONG)
                return error;
        }
        if (colon == remaining.npos)
            break;
        remaining.remove_prefix(colon + 1);
    }
    return denied ? EACCES : ENOENT;
}

int execute_guest(const char *path, char *const argv[], char *const envp[], bool search) {
    if (!path) {
        guest_errno = darwin_errno(EFAULT);
        return -1;
    }
    if (!*path) {
        guest_errno = darwin_errno(ENOENT);
        return -1;
    }
    if (std::strlen(path) >= 1024) {
        guest_errno = darwin_errno(ENAMETOOLONG);
        return -1;
    }
    try {
        int error;
        if (search) {
            std::lock_guard lock(environment_mutex);
            error = exec_search(path, argv, environment_locked(), exec_path_locked());
        } else {
            error = exec_one(path, argv, envp, nullptr);
        }
        guest_errno = error < 0 ? -error : darwin_errno(error);
    } catch (const std::bad_alloc &) {
        guest_errno = darwin_errno(ENOMEM);
    }
    return -1;
}
int host_execve(const char *path, char *const argv[], char *const envp[]) {
    return execute_guest(path, argv, envp, false);
}
int host_execvp(const char *path, char *const argv[]) {
    return execute_guest(path, argv, nullptr, true);
}
int host_setpgid(pid_t pid, pid_t pgid) {
    if (::setpgid(pid, pgid)) {
        guest_errno = darwin_errno(errno);
        return -1;
    }
    return 0;
}
pid_t host_setsid() {
    pid_t result = ::setsid();
    if (result < 0)
        guest_errno = darwin_errno(errno);
    return result;
}
int host_proc_pidinfo(int pid, int flavor, uint64_t arg, void *buffer, int buffersize) {
    const std::string_view executable = active_loader ? active_loader->executable.native() : std::string_view{};
    const auto name = executable.substr(executable.find_last_of('/') + 1);
    return snapshot_proc_pidinfo(pid, flavor, arg, buffer, buffersize, name,
                                 tainted.load(std::memory_order_relaxed));
}

int host_proc_pidpath(int pid, void *buffer, uint32_t capacity) {
    if (!buffer) {
        guest_errno = darwin_errno(EFAULT);
        return 0;
    }
    if (!capacity) {
        guest_errno = darwin_errno(ENOMEM);
        return 0;
    }
    std::string path;
    if (pid == ::getpid() && active_loader)
        path = active_loader->executable.string();
    else {
        char link[64];
        std::snprintf(link, sizeof(link), "/proc/%d/exe", pid);
        char resolved[4096];
        ssize_t n = ::readlink(link, resolved, sizeof(resolved) - 1);
        if (n < 0) {
            guest_errno = darwin_errno(errno == ENOENT ? ESRCH : errno);
            return 0;
        }
        resolved[n] = 0;
        path = resolved;
    }
    if (path.size() + 1 > capacity) {
        guest_errno = darwin_errno(ENOMEM);
        return 0;
    }
    std::memcpy(buffer, path.c_str(), path.size() + 1);
    return static_cast<int>(path.size());
}
int host_gethostuuid(unsigned char id[16]) {
    return host_uuid("/etc/machine-id", id);
}
struct DarwinItimerTimeval { int64_t tv_sec; int32_t tv_usec; int32_t pad; };
struct DarwinItimerval { DarwinItimerTimeval it_interval, it_value; };
static_assert(sizeof(DarwinItimerval) == 32);

unsigned int host_alarm(unsigned int seconds) { return ::alarm(seconds); }
int host_getgrouplist(const char *user, int basegid, int *groups, int *ngroups) {
    if (!user || !ngroups || *ngroups < 0 || (*ngroups > 0 && !groups)) {
        guest_errno = darwin_errno(EINVAL);
        return -1;
    }
    return ::getgrouplist(user, static_cast<gid_t>(basegid), reinterpret_cast<gid_t *>(groups), ngroups);
}
int host_getitimer(int which, void *value) {
    if (!value) { guest_errno = darwin_errno(EFAULT); return -1; }
    itimerval native{};
    if (::getitimer(which, &native)) { guest_errno = darwin_errno(errno); return -1; }
    DarwinItimerval out{{native.it_interval.tv_sec, int32_t(native.it_interval.tv_usec), 0},
                        {native.it_value.tv_sec, int32_t(native.it_value.tv_usec), 0}};
    std::memcpy(value, &out, sizeof(out));
    return 0;
}
int host_setitimer(int which, const void *value, void *ovalue) {
    if (!value) { guest_errno = darwin_errno(EFAULT); return -1; }
    DarwinItimerval in{};
    std::memcpy(&in, value, sizeof(in));
    itimerval native{{in.it_interval.tv_sec, in.it_interval.tv_usec},
                     {in.it_value.tv_sec, in.it_value.tv_usec}}, prev{};
    if (::setitimer(which, &native, ovalue ? &prev : nullptr)) { guest_errno = darwin_errno(errno); return -1; }
    if (ovalue) {
        DarwinItimerval out{{prev.it_interval.tv_sec, int32_t(prev.it_interval.tv_usec), 0},
                            {prev.it_value.tv_sec, int32_t(prev.it_value.tv_usec), 0}};
        std::memcpy(ovalue, &out, sizeof(out));
    }
    return 0;
}
pid_t host_getpgid(pid_t pid) {
    pid_t r = ::getpgid(pid);
    if (r < 0) guest_errno = darwin_errno(errno);
    return r;
}
pid_t host_getpgrp() { return ::getpgrp(); }
int host_getpriority(int which, unsigned int who) {
    errno = 0;
    int r = ::getpriority(which, who);
    if (r == -1 && errno) guest_errno = darwin_errno(errno);
    return r;
}
pid_t host_getsid(pid_t pid) {
    pid_t r = ::getsid(pid);
    if (r < 0) guest_errno = darwin_errno(errno);
    return r;
}
int host_grantpt(int fd) {
    int r = ::grantpt(fd);
    if (r < 0) guest_errno = darwin_errno(errno);
    return r;
}
int host_nice(int incr) {
    errno = 0;
    int r = ::nice(incr);
    if (r == -1 && errno) guest_errno = darwin_errno(errno);
    return r;
}
int host_posix_openpt(int oflag) {
    int nflags = (oflag & 3);
    if (oflag & 0x20000) nflags |= O_NOCTTY;
    if (oflag & 0x1000000) nflags |= O_CLOEXEC;
    int r = ::posix_openpt(nflags);
    if (r < 0) guest_errno = darwin_errno(errno);
    return r;
}
int host_ptsname_r(int fd, char *buf, size_t len) {
    int r = ::ptsname_r(fd, buf, len);
    return r ? darwin_errno(r) : 0;
}
int host_setegid(gid_t egid) {
    int r = ::setegid(egid);
    if (r < 0) guest_errno = darwin_errno(errno);
    return r;
}
int host_seteuid(uid_t euid) {
    int r = ::seteuid(euid);
    if (r < 0) guest_errno = darwin_errno(errno);
    return r;
}
int host_setregid(gid_t rgid, gid_t egid) {
    int r = ::setregid(rgid, egid);
    if (r < 0) guest_errno = darwin_errno(errno);
    return r;
}
int host_setreuid(uid_t ruid, uid_t euid) {
    int r = ::setreuid(ruid, euid);
    if (r < 0) guest_errno = darwin_errno(errno);
    return r;
}
pid_t host_tcgetpgrp(int fd) {
    pid_t r = ::tcgetpgrp(fd);
    if (r < 0) guest_errno = darwin_errno(errno);
    return r;
}
int host_tcsetpgrp(int fd, pid_t pgrp) {
    int r = ::tcsetpgrp(fd, pgrp);
    if (r < 0) guest_errno = darwin_errno(errno);
    return r;
}
int host_ttyname_r(int fd, char *buf, size_t len) {
    int r = ::ttyname_r(fd, buf, len);
    return r ? darwin_errno(r) : 0;
}
int host_unlockpt(int fd) {
    int r = ::unlockpt(fd);
    if (r < 0) guest_errno = darwin_errno(errno);
    return r;
}
uintptr_t process_symbol(const std::string &name) {
    const bool fast=mine_native_bridge_fast_enabled();
#define PROCESS(symbol, function)                                                                  \
    if (name == "_mine_host_" symbol)                                                              \
    return reinterpret_cast<uintptr_t>(&function)
    PROCESS("current_kinfo", host_current_kinfo);
    PROCESS("process_init", host_process_init);
    PROCESS("system", host_system);
    PROCESS("io_policy", host_io_policy);
    PROCESS("environment", host_environment);
    PROCESS("getenv", process_getenv);
    if(name=="_mine_host_getpid")return reinterpret_cast<uintptr_t>(fast ? &bridge_getpid : &::getpid);
    PROCESS("task_environment", host_environment_snapshot);
    if(name=="_mine_host_getppid")return reinterpret_cast<uintptr_t>(fast ? &bridge_getppid : &::getppid);
    if(name=="_mine_host_getuid")return reinterpret_cast<uintptr_t>(fast ? &bridge_getuid : &::getuid);
    if(name=="_mine_host_geteuid")return reinterpret_cast<uintptr_t>(fast ? &bridge_geteuid : &::geteuid);
    if(name=="_mine_host_getgid")return reinterpret_cast<uintptr_t>(fast ? &bridge_getgid : &::getgid);
    if(name=="_mine_host_getegid")return reinterpret_cast<uintptr_t>(fast ? &bridge_getegid : &::getegid);
    PROCESS("setuid", host_setuid);
    PROCESS("setgid", host_setgid);
    PROCESS("getgroups", host_getgroups);
    PROCESS("setgroups", host_setgroups);
    PROCESS("initgroups", host_initgroups);
    PROCESS("getlogin", host_getlogin);
    PROCESS("getloadavg", host_getloadavg);
    PROCESS("issetugid", host_issetugid);
    PROCESS("gethostname", host_gethostname);
    PROCESS("resource_limit", host_resource_limit);
    PROCESS("proc_name", host_proc_name);
    PROCESS("proc_pidinfo", host_proc_pidinfo);
    PROCESS("proc_pidfdinfo", snapshot_proc_pidfdinfo);
    PROCESS("proc_regionfilename", snapshot_proc_regionfilename);
    PROCESS("proc_pidpath", host_proc_pidpath);
    PROCESS("proc_listpids", snapshot_proc_listpids);
    PROCESS("gethostuuid", host_gethostuuid);
    PROCESS("atfork", host_atfork);
    PROCESS("fork", host_fork);
    PROCESS("vfork", host_vfork);
    PROCESS("execve", host_execve);
    PROCESS("execvp", host_execvp);
    PROCESS("setpgid", host_setpgid);
    PROCESS("setsid", host_setsid);
    PROCESS("getrusage", host_getrusage);
    PROCESS("hardware_value", host_hardware_value);
    PROCESS("timezone", host_timezone);
    PROCESS("alarm", host_alarm);
    PROCESS("getgrouplist", host_getgrouplist);
    PROCESS("getitimer", host_getitimer);
    PROCESS("setitimer", host_setitimer);
    PROCESS("getpgid", host_getpgid);
    PROCESS("getpgrp", host_getpgrp);
    PROCESS("getpriority", host_getpriority);
    PROCESS("getsid", host_getsid);
    PROCESS("grantpt", host_grantpt);
    PROCESS("nice", host_nice);
    PROCESS("posix_openpt", host_posix_openpt);
    PROCESS("ptsname_r", host_ptsname_r);
    PROCESS("setegid", host_setegid);
    PROCESS("seteuid", host_seteuid);
    PROCESS("setregid", host_setregid);
    PROCESS("setreuid", host_setreuid);
    PROCESS("tcgetpgrp", host_tcgetpgrp);
    PROCESS("tcsetpgrp", host_tcsetpgrp);
    PROCESS("ttyname_r", host_ttyname_r);
    PROCESS("unlockpt", host_unlockpt);
#undef PROCESS
    return 0;
}
} // namespace mine
