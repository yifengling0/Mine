// SPDX-License-Identifier: MIT
#include "bootstrap_channel.hpp"
#include <array>
#include <algorithm>
#include <chrono>
#include <cerrno>
#include <cstddef>
#include <cstdio>
#include <cstdlib>
#include <cstring>
#include <fcntl.h>
#include <limits>
#include <map>
#include <mutex>
#include <new>
#if defined(__OHOS__)
#include <CryptoArchitectureKit/crypto_digest.h>
#else
#include <openssl/sha.h>
#endif
#include <poll.h>
#include <string>
#include <sys/epoll.h>
#include <sys/file.h>
#include <sys/socket.h>
#include <sys/stat.h>
#include <sys/un.h>
#include <thread>
#include <unistd.h>
#include <vector>

namespace mine {
namespace {
using Descriptor = BootstrapDescriptor;
std::string runtimeDirectory;
struct Registry {
    int epoll = epoll_create1(EPOLL_CLOEXEC);
    uint64_t next = 1;
    std::mutex mutex;
    std::map<uint64_t,std::weak_ptr<BootstrapChannel>> channels;
};
Registry &registry(){ static auto *instance = new Registry; return *instance; }
int directory(){
    const char *base = runtimeDirectory.empty() ? getenv("XDG_RUNTIME_DIR") : runtimeDirectory.c_str();
    Descriptor root{open(base && *base=='/' ? base : "/tmp", O_RDONLY|O_DIRECTORY|O_NOFOLLOW|O_CLOEXEC)};
    if(root.value < 0) return -1;
    const auto name="mine-mach-"+std::to_string(geteuid());
    if(mkdirat(root.value,name.c_str(),0700) && errno!=EEXIST) return -1;
    Descriptor fd{openat(root.value,name.c_str(),O_RDONLY|O_DIRECTORY|O_NOFOLLOW|O_CLOEXEC)};
    if(fd.value<0) return -1;
    struct stat st{};
    if(fstat(fd.value,&st)) return -1;
    if(st.st_uid!=geteuid() || (st.st_mode&077)) {errno=EACCES;return -1;}
    return fd.release();
}
std::string entryName(const char *name){
    std::array<unsigned char, 32> hash{};
#if defined(__OHOS__)
    OH_CryptoDigest *digest = nullptr;
    if (OH_CryptoDigest_Create("SHA256", &digest) != CRYPTO_SUCCESS) return {};
    Crypto_DataBlob input{reinterpret_cast<uint8_t *>(const_cast<char *>(name)), strlen(name)}, output{};
    const bool okay = OH_CryptoDigest_Update(digest, &input) == CRYPTO_SUCCESS &&
                      OH_CryptoDigest_Final(digest, &output) == CRYPTO_SUCCESS &&
                      output.len == hash.size();
    if (okay) memcpy(hash.data(), output.data, hash.size());
    OH_Crypto_FreeDataBlob(&output);
    OH_DigestCrypto_Destroy(digest);
    if (!okay) return {};
#else
    if (!SHA256(reinterpret_cast<const unsigned char *>(name), strlen(name), hash.data())) return {};
#endif
    const char hex[]="0123456789abcdef";std::string result;
    result.reserve(hash.size()*2);
    for(unsigned char v:hash){result+=hex[v>>4];result+=hex[v&15];}
    return result;
}
socklen_t addressFor(int directory,const std::string &name,sockaddr_un &address){
    address.sun_family=AF_UNIX;
    int n=snprintf(address.sun_path,sizeof(address.sun_path),"/proc/self/fd/%d/%s",directory,name.c_str());
    return offsetof(sockaddr_un,sun_path)+n+1;
}
bool sameSocket(int directory,const std::string &name,const struct stat &identity){
    struct stat now{};
    return !fstatat(directory,name.c_str(),&now,AT_SYMLINK_NOFOLLOW) && now.st_dev==identity.st_dev && now.st_ino==identity.st_ino;
}
}
struct BootstrapChannel {
    Descriptor socket, parent;
    std::string name;
    std::string serviceName;
    struct stat identity{};
    uint64_t token=0;
    uint32_t port=0;
    BootstrapInput input=nullptr;
    pid_t owner=getpid();
    ~BootstrapChannel(){
        // A fork child must not unregister a server still owned by its parent.
        if(owner!=getpid())return;
        if(token){
            auto &r=registry();std::lock_guard lock(r.mutex);
            epoll_ctl(r.epoll,EPOLL_CTL_DEL,socket.value,nullptr);
            r.channels.erase(token);
        }
        if(parent.value>=0 && !name.empty() && !flock(parent.value,LOCK_EX)){
            if(sameSocket(parent.value,name,identity))unlinkat(parent.value,name.c_str(),0);
            flock(parent.value,LOCK_UN);
        }
    }
};
BootstrapRef bootstrap_import_channel(BootstrapDescriptor &owner) {
    int type;
    socklen_t bytes = sizeof(type);
    sockaddr_storage peer{};
    socklen_t length = sizeof(peer);
    if (getsockopt(owner.value, SOL_SOCKET, SO_TYPE, &type, &bytes) || type != SOCK_DGRAM ||
        getpeername(owner.value, reinterpret_cast<sockaddr *>(&peer), &length) || peer.ss_family != AF_UNIX)
        return {};
    auto channel = std::make_shared<BootstrapChannel>();
    channel->socket.value = owner.release();
    return channel;
}
int bootstrap_channel_fd(const BootstrapRef &channel) { return channel->socket.value; }

namespace {
void pump(std::shared_ptr<BootstrapChannel> channel){
    std::array<unsigned char,65536> data;
    alignas(cmsghdr) char control[CMSG_SPACE(sizeof(ucred)) + CMSG_SPACE(bootstrap_max_rights * sizeof(int))];
    for(unsigned i=0;i<32;++i){
        iovec io{data.data(),data.size()};msghdr msg{};msg.msg_iov=&io;msg.msg_iovlen=1;
        msg.msg_control=control;msg.msg_controllen=sizeof(control);
        ssize_t count=recvmsg(channel->socket.value,&msg,MSG_DONTWAIT|MSG_CMSG_CLOEXEC);
        if(count<0){if(errno==EINTR)continue;return;}
        ucred sender{};
        bool authenticated = false, valid = !(msg.msg_flags & (MSG_TRUNC | MSG_CTRUNC));
        std::array<Descriptor, bootstrap_max_rights> received;
        size_t rights = 0;
        for(auto *h=CMSG_FIRSTHDR(&msg);h;h=CMSG_NXTHDR(&msg,h)){
            if(h->cmsg_level!=SOL_SOCKET)continue;
            if(h->cmsg_type==SCM_CREDENTIALS && h->cmsg_len==CMSG_LEN(sizeof(ucred))){
                memcpy(&sender,CMSG_DATA(h),sizeof(sender));authenticated=sender.pid>0 && sender.uid==geteuid();
            }
            if(h->cmsg_type==SCM_RIGHTS){
                size_t n=(h->cmsg_len-CMSG_LEN(0))/sizeof(int);
                for(size_t j=0;j<n;++j){
                    int fd;memcpy(&fd,CMSG_DATA(h)+j*sizeof(fd),sizeof(fd));
                    if (rights == received.size()) { close(fd); valid = false; }
                    else received[rights++].value = fd;
                }
            }
        }
        if (!valid || !authenticated) continue;
        try {
            channel->input(channel->port, data.data(), size_t(count), sender.pid, sender.uid,
                           sender.gid, std::span(received).first(rights));
        } catch (const std::bad_alloc &) {}
    }
}
void worker(){
    auto &r=registry();epoll_event events[16];
    for(;;){
        int count=epoll_wait(r.epoll,events,16,-1);
        if(count<0){if(errno==EINTR)continue;return;}
        for(int i=0;i<count;++i){
            std::shared_ptr<BootstrapChannel> c;
            { std::lock_guard lock(r.mutex);auto it=r.channels.find(events[i].data.u64);
              if(it!=r.channels.end())c=it->second.lock(); }
            if(c)pump(std::move(c));
        }
    }
}
int observe(BootstrapRef &c,uint32_t port,BootstrapInput input){
    int yes=1;if(setsockopt(c->socket.value,SOL_SOCKET,SO_PASSCRED,&yes,sizeof(yes)))return errno;
    auto &r=registry();if(r.epoll<0)return EMFILE;
    static std::once_flag thread;
    try{std::call_once(thread,[]{std::thread(worker).detach();});}catch(const std::system_error &e){return e.code().value();}
    std::lock_guard lock(r.mutex);
    uint64_t token=r.next++;if(!token)return ENOSPC;
    epoll_event event{};event.events=EPOLLIN;event.data.u64=token;
    r.channels.emplace(token,c);
    if(epoll_ctl(r.epoll,EPOLL_CTL_ADD,c->socket.value,&event)){int err=errno;r.channels.erase(token);return err;}
    c->token=token;c->port=port;c->input=input;return 0;
}
}
void bootstrap_set_directory(std::string path) { runtimeDirectory = std::move(path); }
int bootstrap_connect(const char *name,BootstrapRef &out){
    Descriptor parent{directory()};if(parent.value<0)return errno;
    auto c=std::make_shared<BootstrapChannel>();
    c->socket.value=socket(AF_UNIX,SOCK_DGRAM|SOCK_NONBLOCK|SOCK_CLOEXEC,0);if(c->socket.value<0)return errno;
    const auto key=entryName(name);if(key.empty())return EIO;
    sockaddr_un address{};auto size=addressFor(parent.value,key,address);
    if(connect(c->socket.value,reinterpret_cast<sockaddr *>(&address),size))return errno;
    out=std::move(c);return 0;
}
int bootstrap_bind(const char *name,uint32_t port,BootstrapInput input,BootstrapRef &out){
    auto c=std::make_shared<BootstrapChannel>();c->parent.value=directory();if(c->parent.value<0)return errno;
    c->serviceName = name;
    c->socket.value=socket(AF_UNIX,SOCK_DGRAM|SOCK_NONBLOCK|SOCK_CLOEXEC,0);if(c->socket.value<0)return errno;
    const auto key=entryName(name);if(key.empty())return EIO;
    sockaddr_un address{};auto size=addressFor(c->parent.value,key,address);
    if(flock(c->parent.value,LOCK_EX))return errno;
    struct Unlock {int fd;~Unlock(){flock(fd,LOCK_UN);} } unlock{c->parent.value};
    if(bind(c->socket.value,reinterpret_cast<sockaddr *>(&address),size)){
        if(errno!=EADDRINUSE)return errno;
        Descriptor check{socket(AF_UNIX,SOCK_DGRAM|SOCK_NONBLOCK|SOCK_CLOEXEC,0)};
        if(check.value<0)return errno;
        if(!connect(check.value,reinterpret_cast<sockaddr *>(&address),size) || errno!=ECONNREFUSED)return EADDRINUSE;
        struct stat old{};
        if(fstatat(c->parent.value,key.c_str(),&old,AT_SYMLINK_NOFOLLOW) || !S_ISSOCK(old.st_mode) ||
           old.st_uid!=geteuid())return EADDRINUSE;
        if(unlinkat(c->parent.value,key.c_str(),0) || bind(c->socket.value,reinterpret_cast<sockaddr *>(&address),size))return errno;
    }
    if(fstatat(c->parent.value,key.c_str(),&c->identity,AT_SYMLINK_NOFOLLOW))return errno;
    c->name=key;
    int error=observe(c,port,input);if(error)return error;
    out=std::move(c);return 0;
}
bool bootstrap_channel_names_service(const BootstrapRef &channel, const char *name) {
    return channel && channel->owner == getpid() && channel->serviceName == name;
}
void bootstrap_unbind(const BootstrapRef &channel) {
    if (!channel || channel->owner != getpid()) return;
    if (channel->parent.value >= 0 && !channel->name.empty() && !flock(channel->parent.value, LOCK_EX)) {
        if (sameSocket(channel->parent.value, channel->name, channel->identity))
            unlinkat(channel->parent.value, channel->name.c_str(), 0);
        flock(channel->parent.value, LOCK_UN);
    }
    bootstrap_stop_port_channel(channel);
}
int bootstrap_port_channel(uint32_t port, BootstrapInput input, BootstrapRef &listener, BootstrapRef &sender) {
    if (sender) return 0;
    auto readSide = std::make_shared<BootstrapChannel>();
    auto writeSide = std::make_shared<BootstrapChannel>();
    int pair[2];
    if (socketpair(AF_UNIX, SOCK_DGRAM | SOCK_NONBLOCK | SOCK_CLOEXEC, 0, pair)) return errno;
    readSide->socket.value = pair[0];
    writeSide->socket.value = pair[1];
    if (int error = observe(readSide, port, input)) return error;
    listener = std::move(readSide);
    sender = std::move(writeSide);
    return 0;
}
void bootstrap_stop_port_channel(const BootstrapRef &listener) {
    // Stop deliveries even when the poll worker still holds the socket open.
    if (listener) shutdown(listener->socket.value, SHUT_RD);
}
int bootstrap_send(const BootstrapRef &c, const void *bytes, size_t count,
                   std::span<const int> rights, int timeout) {
    if (count > 65536 || rights.size() > bootstrap_max_rights) return EMSGSIZE;
    iovec io{const_cast<void *>(bytes),count};msghdr msg{};msg.msg_iov=&io;msg.msg_iovlen=1;
    alignas(cmsghdr) char control[CMSG_SPACE(bootstrap_max_rights * sizeof(int))]{};
    if (!rights.empty()) {
        msg.msg_control = control;
        msg.msg_controllen = CMSG_SPACE(rights.size() * sizeof(int));
        auto *h = CMSG_FIRSTHDR(&msg);
        h->cmsg_level = SOL_SOCKET;
        h->cmsg_type = SCM_RIGHTS;
        h->cmsg_len = CMSG_LEN(rights.size() * sizeof(int));
        memcpy(CMSG_DATA(h), rights.data(), rights.size_bytes());
    }
    auto deadline=std::chrono::steady_clock::now()+std::chrono::milliseconds(std::max(timeout,0));
    for(;;){
        ssize_t rc=sendmsg(c->socket.value,&msg,MSG_DONTWAIT|MSG_NOSIGNAL);
        if(rc>=0)return size_t(rc)==count?0:EIO;
        if(errno==EINTR)continue;
        if(errno!=EAGAIN && errno!=EWOULDBLOCK)return errno;
        int wait=timeout<0?-1:std::max(0,int(std::chrono::duration_cast<std::chrono::milliseconds>(deadline-std::chrono::steady_clock::now()).count()));
        pollfd fd{c->socket.value,POLLOUT,0};int ready=poll(&fd,1,wait);
        if(!ready)return ETIMEDOUT;
        if(ready<0 && errno!=EINTR)return errno;
    }
}
}
