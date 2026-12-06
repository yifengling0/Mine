// SPDX-License-Identifier: MIT -- dispatch vnode and memory pressure observations from Linux.
#include "dispatch_resource.hpp"
#include "namespace_path.hpp"
#include "vm.hpp"
#include "../../sdk/include/mine/fsevents_abi.h"
#ifdef __OHOS__
#include "../platform/ohos/native_files.hpp"
#endif

#include <algorithm>
#include <array>
#include <atomic>
#include <cerrno>
#include <chrono>
#include <climits>
#include <cstdio>
#include <cstring>
#include <fcntl.h>
#include <filesystem>
#include <memory>
#include <mutex>
#include <new>
#include <string>
#include <sys/inotify.h>
#include <sys/stat.h>
#include <sys/timerfd.h>
#include <unordered_map>
#include <vector>
#include <unistd.h>

namespace mine {
extern thread_local int guest_errno;
int darwin_errno(int);
namespace {
enum { Vnode=1, Pressure=2 };
enum : uint32_t { Delete=1, Write=2, Extend=4, Attribute=8, Link=16, Rename=32, Revoke=64 };
enum : uint32_t { Normal=1, Warning=2, Critical=4 };

struct ResourceWatch {
    int pollFd=-1, fileFd=-1;
    struct stat last{};
    std::filesystem::path group;
    uint32_t level=Normal;
    ~ResourceWatch() {
        if(fileFd>=0)close(fileFd);
        if(pollFd>=0)close(pollFd);
    }
};
std::mutex registryMutex;
std::unordered_map<int,std::unique_ptr<ResourceWatch>> watches;

int fail(int error) {
    guest_errno=darwin_errno(error);
    return -1;
}
int openVnode(ResourceWatch &w,uintptr_t handle) {
    if(handle>INT_MAX)return EINVAL;
    w.fileFd=fcntl(static_cast<int>(handle),F_DUPFD_CLOEXEC,0);
    if(w.fileFd<0 || fstat(w.fileFd,&w.last)<0)return errno;
    w.pollFd=inotify_init1(IN_CLOEXEC|IN_NONBLOCK);
    if(w.pollFd<0)return errno;
    char path[64];
    std::snprintf(path,sizeof(path),"/proc/self/fd/%d",w.fileFd);
    constexpr uint32_t mask=IN_MODIFY|IN_ATTRIB|IN_CREATE|IN_DELETE|IN_MOVED_FROM|IN_MOVED_TO|
                            IN_MOVE_SELF|IN_DELETE_SELF|IN_UNMOUNT;
    return inotify_add_watch(w.pollFd,path,mask)<0?errno:0;
}
uint32_t vnodeChanges(ResourceWatch &w) {
    uint32_t flags=0;
    alignas(inotify_event) std::array<unsigned char,8192> bytes{};
    bool overflow=false;
    for(unsigned batch=0;batch<64;batch++){
        auto count=read(w.pollFd,bytes.data(),bytes.size());
        if(count<0 && errno==EINTR)continue;
        if(count<=0)break;
        for(size_t offset=0;offset<static_cast<size_t>(count);) {
            const auto *event=reinterpret_cast<const inotify_event *>(bytes.data()+offset);
            offset+=sizeof(*event)+event->len;
            if(event->len) {
                if(event->mask&(IN_CREATE|IN_DELETE|IN_MOVED_FROM|IN_MOVED_TO))flags|=Write;
                continue;
            }
            if(event->mask&IN_MODIFY)flags|=Write;
            if(event->mask&IN_ATTRIB)flags|=Attribute;
            if(event->mask&IN_MOVE_SELF)flags|=Rename;
            if(event->mask&IN_DELETE_SELF)flags|=Delete;
            if(event->mask&IN_UNMOUNT)flags|=Revoke;
            // inotify reports lost events without identifying the change.
            if(event->mask&IN_Q_OVERFLOW)overflow=true;
        }
    }
    struct stat now{};
    if(fstat(w.fileFd,&now)==0) {
        if(overflow && (now.st_mtim.tv_sec!=w.last.st_mtim.tv_sec || now.st_mtim.tv_nsec!=w.last.st_mtim.tv_nsec))flags|=Write;
        if(now.st_size>w.last.st_size)flags|=Extend;
        if(now.st_size!=w.last.st_size)flags|=Write;
        if(now.st_nlink!=w.last.st_nlink)flags|=Link;
        if(!now.st_nlink && w.last.st_nlink)flags|=Delete;
        w.last=now;
    }
    return flags;
}
std::filesystem::path ownGroup() {
    FILE *file=std::fopen("/proc/self/cgroup","re");
    if(!file)return {};
    char line[4096];
    std::filesystem::path path;
    while(std::fgets(line,sizeof(line),file)) {
        if(std::strncmp(line,"0::/",4)!=0)continue;
        line[std::strcspn(line,"\n")]=0;
        auto relative=std::filesystem::path(line+3).relative_path();
        if(std::find(relative.begin(),relative.end(),"..")==relative.end())
            path=std::filesystem::path("/sys/fs/cgroup")/relative;
        break;
    }
    std::fclose(file);
    return path;
}
int openPressure(ResourceWatch &w,uintptr_t handle) {
    if(handle)return EINVAL;
    w.group=ownGroup();
    w.pollFd=timerfd_create(CLOCK_MONOTONIC,TFD_CLOEXEC|TFD_NONBLOCK);
    if(w.pollFd<0)return errno;
    itimerspec interval{{1,0},{0,1000000}};
    return timerfd_settime(w.pollFd,0,&interval,nullptr)<0?errno:0;
}
uint64_t readCount(const std::filesystem::path &file) {
    FILE *in=std::fopen(file.c_str(),"re");
    if(!in)return UINT64_MAX;
    unsigned long long value;
    bool ok=std::fscanf(in,"%llu",&value)==1;
    std::fclose(in);
    return ok?value:UINT64_MAX;
}
unsigned pressureLevel(double headroom,double some,double full) {
    // Percent of available RAM and ten-second Linux PSI stall percentages.
    if(headroom<=.04 || full>=20)return Critical;
    if(headroom<=.10 || some>=10 || full>=5)return Warning;
    return Normal;
}
unsigned currentPressure(const std::filesystem::path &group) {
    uint64_t available=0,total=0;
    char line[256];
    if(FILE *in=std::fopen("/proc/meminfo","re")) {
        while(std::fgets(line,sizeof(line),in)) {
            unsigned long long value;
            if(std::sscanf(line,"MemTotal: %llu",&value)==1)total=value;
            else if(std::sscanf(line,"MemAvailable: %llu",&value)==1)available=value;
            if(total && available)break;
        }
        std::fclose(in);
    }
    double headroom=total?static_cast<double>(available)/total:1;
    const std::filesystem::path root("/sys/fs/cgroup");
    bool highReached=false;
    for(auto p=group;!p.empty() && p!=p.root_path();p=p.parent_path()) {
        uint64_t used=readCount(p/"memory.current");
        if(used!=UINT64_MAX) {
            uint64_t high=readCount(p/"memory.high"),limit=readCount(p/"memory.max");
            if(high!=UINT64_MAX && used>=high)highReached=true;
            if(limit!=UINT64_MAX && limit)
                headroom=std::min(headroom,used>=limit?0.0:static_cast<double>(limit-used)/limit);
        }
        if(p==root)break;
    }
    double some=0,full=0;
    FILE *psi=group.empty()?nullptr:std::fopen((group/"memory.pressure").c_str(),"re");
    if(!psi)psi=std::fopen("/proc/pressure/memory","re");
    if(psi) {
        while(std::fgets(line,sizeof(line),psi)) {
            if(std::sscanf(line,"some avg10=%lf",&some)==1)continue;
            std::sscanf(line,"full avg10=%lf",&full);
        }
        std::fclose(psi);
    }
    return std::max(pressureLevel(headroom,some,full),static_cast<unsigned>(highReached?Warning:Normal));
}
int openResource(unsigned kind,uintptr_t handle) {
    try {
        auto watch=std::make_unique<ResourceWatch>();
        int error=kind==Vnode?openVnode(*watch,handle):kind==Pressure?openPressure(*watch,handle):EINVAL;
        if(error)return fail(error);
        int descriptor=watch->pollFd;
        std::lock_guard lock(registryMutex);
        watches.emplace(descriptor,std::move(watch));
        return descriptor;
    } catch(const std::bad_alloc &) {return fail(ENOMEM);}
}
uint32_t readResource(int descriptor) {
    std::lock_guard lock(registryMutex);
    auto it=watches.find(descriptor);
    if(it==watches.end())return 0;
    auto &w=*it->second;
    if(w.fileFd>=0)return vnodeChanges(w);
    uint64_t ticks=0;
    if(read(w.pollFd,&ticks,sizeof(ticks))!=sizeof(ticks))return 0;
    unsigned level;
    try {level=currentPressure(w.group);}
    catch(const std::bad_alloc &){return 0;}
    if(w.level==level)return 0;
    w.level=level;
    if(level!=Normal) purge_volatile_mappings(false, 0);
    return level;
}
int closeResource(int descriptor) {
    std::lock_guard lock(registryMutex);
    return watches.erase(descriptor)?0:fail(EBADF);
}

namespace fs = std::filesystem;
constexpr uint32_t fileEvents = 0x10, watchRoot = 0x04;
constexpr uint32_t mustScan = 0x01, kernelDropped = 0x04, rootChanged = 0x20, unmount = 0x80;
constexpr uint32_t created = 0x100, removed = 0x200, metadata = 0x400, renamed = 0x800,
    modified = 0x1000, isFile = 0x10000, isDirectory = 0x20000, isSymlink = 0x40000;
constexpr uint32_t fsMask = IN_MODIFY | IN_ATTRIB | IN_CREATE | IN_DELETE | IN_MOVED_FROM |
    IN_MOVED_TO | IN_MOVE_SELF | IN_DELETE_SELF | IN_UNMOUNT;
std::atomic<uint64_t> currentEvent = 0;

uint64_t eventID(int advance) {
    if (!advance) return currentEvent.load(std::memory_order_relaxed);
    auto now = std::chrono::system_clock::now().time_since_epoch();
    auto ticks = static_cast<uint64_t>(std::chrono::duration_cast<std::chrono::microseconds>(now).count());
    uint64_t previous = currentEvent.load(std::memory_order_relaxed);
    uint64_t next;
    do { next = std::max(previous + 1, ticks); }
    while (!currentEvent.compare_exchange_weak(previous, next, std::memory_order_relaxed));
    return next;
}

bool atOrBelow(std::string_view path, std::string_view root) {
    return root == "/" || namespace_paths::prefix(path, root);
}
struct EventPath {
    fs::path host;
    std::string guest;
};
struct FileEvents {
    int fd = -1;
    uint32_t options;
    std::vector<EventPath> roots;
    std::unordered_map<int, std::vector<EventPath>> watched;
    alignas(inotify_event) std::array<unsigned char, 8192> buffer{};
    size_t offset = 0, available = 0, nextRoot = 0;
    uint32_t rescan = 0;
    std::vector<std::pair<std::string, uint32_t>> pending;
    size_t nextPending = 0;

    explicit FileEvents(uint32_t flags) : options(flags) {}
    ~FileEvents() { if (fd >= 0) close(fd); }

    bool addWatch(const fs::path &host, const std::string &guest) {
        int watch = inotify_add_watch(fd, host.c_str(), fsMask | IN_DONT_FOLLOW);
        if (watch < 0) return false;
        auto &names = watched[watch];
        if (std::none_of(names.begin(), names.end(), [&](const auto &entry) { return entry.guest == guest; }))
            names.push_back({host, guest});
        return true;
    }

    bool addTree(const fs::path &host, const std::string &guest) {
        if (!addWatch(host, guest)) return false;
        std::error_code error;
        if (!fs::is_directory(fs::symlink_status(host, error))) return !error;
        for (fs::directory_iterator it(host, error); !error && it != fs::directory_iterator(); it.increment(error)) {
            auto status = it->symlink_status(error);
            if (!error && fs::is_directory(status) &&
                !addTree(it->path(), namespace_paths::append(guest, it->path().filename().native())))
                return false;
        }
        return !error;
    }

    bool isRoot(std::string_view guest) const {
        return std::any_of(roots.begin(), roots.end(), [&](const auto &root) { return root.guest == guest; });
    }

    void removeSubtree(std::string_view subtree) {
        for (auto it = watched.begin(); it != watched.end();) {
            auto &paths = it->second;
            std::erase_if(paths, [&](const auto &entry) { return atOrBelow(entry.guest, subtree); });
            if (paths.empty()) {
                inotify_rm_watch(fd, it->first);
                it = watched.erase(it);
            } else ++it;
        }
    }

    void enqueue(const EventPath &entry, const inotify_event &change) {
        uint32_t mask = change.mask, flags = 0;
        bool child = change.len && change.name[0], directory = mask & IN_ISDIR;
        std::string name = child ? namespace_paths::append(entry.guest, change.name) : entry.guest;
        if (child && directory && (mask & (IN_MOVED_FROM | IN_DELETE))) removeSubtree(name);
        if (child && directory && (mask & (IN_MOVED_TO | IN_CREATE))) {
            addTree(entry.host / change.name, name);
            flags |= mustScan;
        }
        if (!child && (mask & (IN_MOVE_SELF | IN_DELETE_SELF | IN_UNMOUNT))) {
            bool root = isRoot(entry.guest);
            if (root || (mask & (IN_DELETE_SELF | IN_UNMOUNT))) removeSubtree(entry.guest);
            if (root && (options & watchRoot)) flags |= rootChanged;
            flags |= mustScan;
        }
        if (mask & IN_UNMOUNT) flags |= unmount;
        if (options & fileEvents) {
            auto host = child ? entry.host / change.name : entry.host;
            struct stat status{};
            if (!::lstat(host.c_str(), &status)) {
                if (S_ISLNK(status.st_mode)) flags |= isSymlink;
                else if (S_ISDIR(status.st_mode)) directory = true;
                else if (S_ISREG(status.st_mode)) flags |= isFile;
            }
            if (directory) flags |= isDirectory;
            if (mask & IN_CREATE) flags |= created;
            if (mask & (IN_DELETE | IN_DELETE_SELF)) flags |= removed;
            if (mask & IN_ATTRIB) flags |= metadata;
            if (mask & (IN_MOVED_FROM | IN_MOVED_TO | IN_MOVE_SELF)) flags |= renamed;
            if (mask & IN_MODIFY) flags |= modified;
        } else {
            // In directory mode notify the parent and ask clients to rescan
            // when a subtree could have changed before watches were attached.
            name = entry.guest;
            if (directory && (mask & (IN_MOVED_FROM | IN_DELETE))) flags |= mustScan;
        }
        pending.emplace_back(std::move(name), flags);
    }

    bool next(mine_fs_change &out) {
        for (;;) {
            if (rescan) {
                const auto &root = roots[nextRoot++].guest;
                std::memcpy(out.path, root.c_str(), root.size() + 1);
                out.id = eventID(1);
                out.flags = rescan;
                if (nextRoot == roots.size()) rescan = 0;
                return true;
            }
            if (nextPending < pending.size()) {
                auto &[name, flags] = pending[nextPending++];
                if (name.size() >= sizeof(out.path)) {
                    nextRoot = 0;
                    rescan = mustScan;
                    continue;
                }
                std::memcpy(out.path, name.c_str(), name.size() + 1);
                out.id = flags & rootChanged ? 0 : eventID(1);
                out.flags = flags;
                return true;
            }
            pending.clear();
            nextPending = 0;
            if (offset == available) {
                ssize_t length;
                do { length = read(fd, buffer.data(), buffer.size()); }
                while (length < 0 && errno == EINTR);
                if (length <= 0) return false;
                offset = 0;
                available = size_t(length);
            }
            const auto &change = *reinterpret_cast<const inotify_event *>(buffer.data() + offset);
            offset += sizeof(change) + change.len;
            if (change.mask & IN_Q_OVERFLOW) {
                for (const auto &root : roots) addTree(root.host, root.guest);
                nextRoot = 0;
                rescan = mustScan | kernelDropped;
                continue;
            }
            auto it = watched.find(change.wd);
            if (it == watched.end()) continue;
            if (change.mask & IN_IGNORED) {
                watched.erase(it);
                continue;
            }
            // A move can remove or add entries in the descriptor map.
            auto names = it->second;
            for (const auto &entry : names) enqueue(entry, change);
        }
    }
};

void *openFileEvents(const char *const *paths, size_t count, uint32_t options, int *fd) {
    if (!paths || !count || !fd) return nullptr;
    try {
        auto stream = std::make_unique<FileEvents>(options);
        stream->fd = inotify_init1(IN_CLOEXEC | IN_NONBLOCK);
        if (stream->fd < 0) return nullptr;
        for (size_t i = 0; i < count; ++i) {
            if (!paths[i] || paths[i][0] != '/') return nullptr;
            std::string guest = fs::path(paths[i]).lexically_normal().native();
            while (guest.size() > 1 && guest.back() == '/') guest.pop_back();
            if (guest.size() >= MINE_FS_EVENT_PATH_CAPACITY) return nullptr;
#ifdef __OHOS__
            NamespacePath resolved(guest.c_str(), AT_FDCWD, true, ohos::guestFileRoot());
#else
            NamespacePath resolved(guest.c_str());
#endif
            if (resolved.error()) return nullptr;
            EventPath root{resolved.get(), std::move(guest)};
            if (!stream->addTree(root.host, root.guest)) return nullptr;
            stream->roots.push_back(std::move(root));
        }
        *fd = stream->fd;
        return stream.release();
    } catch (const std::bad_alloc &) { return nullptr; }
}
void closeFileEvents(void *watch) { delete static_cast<FileEvents *>(watch); }
int readFileEvents(void *watch, mine_fs_change *change) {
    if (!watch || !change) return 0;
    try { return static_cast<FileEvents *>(watch)->next(*change); }
    catch (const std::bad_alloc &) { return 0; }
}
}
int dispatch_resource_open(unsigned kind, uintptr_t handle) { return openResource(kind, handle); }
uint32_t dispatch_resource_read(int fd) { return readResource(fd); }
int dispatch_resource_close(int fd) { return closeResource(fd); }
uintptr_t dispatch_resource_symbol(const std::string &name) {
    if(name=="_mine_host_dispatch_resource_open")return reinterpret_cast<uintptr_t>(&openResource);
    if(name=="_mine_host_dispatch_resource_read")return reinterpret_cast<uintptr_t>(&readResource);
    if(name=="_mine_host_dispatch_resource_close")return reinterpret_cast<uintptr_t>(&closeResource);
    if(name=="_mine_host_fsevents_open")return reinterpret_cast<uintptr_t>(&openFileEvents);
    if(name=="_mine_host_fsevents_close")return reinterpret_cast<uintptr_t>(&closeFileEvents);
    if(name=="_mine_host_fsevents_read")return reinterpret_cast<uintptr_t>(&readFileEvents);
    if(name=="_mine_host_fsevents_id")return reinterpret_cast<uintptr_t>(&eventID);
    return 0;
}
}
