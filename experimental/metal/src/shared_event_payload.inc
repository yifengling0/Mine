// SPDX-License-Identifier: MIT
// A live handle carries a synchronization FD and a shared submission record.
namespace shared_event {
using Identifier = std::array<uint8_t, 16>;
using Token = std::array<uint8_t, MINE_GFX_EVENT_TOKEN_SIZE>;
constexpr std::array<uint8_t, 8> wireVersion{'M', 'i', 'n', 'e', 'E', 'v', 't', 1};
constexpr std::array<uint8_t, 8> portableVersion{'M', 'i', 'n', 'e', 'E', 'v', 't', 2};
constexpr auto opaqueFd = VK_EXTERNAL_SEMAPHORE_HANDLE_TYPE_OPAQUE_FD_BIT;
constexpr int sizeSeals = F_SEAL_GROW | F_SEAL_SHRINK | F_SEAL_SEAL;

struct Fd {
    int value = -1;
    Fd() = default;
    explicit Fd(int fd) : value(fd) {}
    Fd(const Fd &) = delete;
    Fd &operator=(const Fd &) = delete;
    Fd(Fd &&other) noexcept : value(other.release()) {}
    ~Fd() { if (value >= 0) close(value); }
    int release() { return std::exchange(value, -1); }
};

struct Record {
    std::array<uint8_t, 8> version;
    Identifier device;
    Identifier driver;
    pthread_mutex_t mutex;
    uint64_t submitted;
};

struct PortableRecord {
    Record common;
    uint32_t renderMajor;
    uint32_t renderMinor;
    uint32_t failed;
};

struct Payload {
    Fd syncFd;
    Fd memory;
    Record *record = nullptr;
    size_t recordSize = sizeof(Record);
    std::shared_ptr<Fd> drmFile;
    uint32_t timeline = 0;
    uint32_t temporarySyncobj = 0;
    Identifier exportId{};
    bool portable() const { return recordSize == sizeof(PortableRecord); }
    PortableRecord &drmRecord() const { return *reinterpret_cast<PortableRecord *>(record); }
    ~Payload();
};

void destroySyncobj(int fd, uint32_t handle);
void attachDrmTimeline(Payload &payload);

void requireSystem(bool success, const char *message) {
    if (!success) throw Error(MINE_GFX_FAILED, message);
}

Identifier randomIdentifier() {
    Identifier id;
    size_t offset = 0;
    while (offset < id.size()) {
        auto size = getrandom(id.data() + offset, id.size() - offset, 0);
        if (size < 0 && errno == EINTR) continue;
        requireSystem(size > 0, "generate shared Metal event capability");
        offset += size;
    }
    return id;
}

class RecordLock {
    pthread_mutex_t *mutex = nullptr;
public:
    explicit RecordLock(const std::shared_ptr<Payload> &payload) {
        if (!payload) return;
        auto *candidate = &payload->record->mutex;
        const int status = pthread_mutex_lock(candidate);
        // A producer may have died inside vkQueueSubmit. The published tail is
        // ambiguous, so leave the mutex unrecoverable and fail future operations.
        if (status == EOWNERDEAD) pthread_mutex_unlock(candidate);
        requireSystem(status == 0, "shared Metal event submission state is unavailable");
        mutex = candidate;
    }
    RecordLock(const RecordLock &) = delete;
    RecordLock &operator=(const RecordLock &) = delete;
    ~RecordLock() { if (mutex) pthread_mutex_unlock(mutex); }
};

void mapRecord(Payload &payload) {
    auto *mapped = mmap(nullptr, payload.recordSize, PROT_READ | PROT_WRITE,
                        MAP_SHARED, payload.memory.value, 0);
    requireSystem(mapped != MAP_FAILED, "map shared Metal event state");
    payload.record = static_cast<Record *>(mapped);
}

void initializeRecord(Payload &payload, const Identifier &device, const Identifier &driver,
                      uint64_t tail) {
    auto &record = payload.portable()
        ? (new (payload.record) PortableRecord{})->common : *new (payload.record) Record{};
    pthread_mutexattr_t attributes;
    requireSystem(pthread_mutexattr_init(&attributes) == 0,
                  "initialize shared Metal event mutex attributes");
    int status = pthread_mutexattr_setpshared(&attributes, PTHREAD_PROCESS_SHARED);
#ifdef __OHOS__
    // The OHOS SDK does not export robust mutex attributes. The shared
    // broker record must recover its lock if its peer exits while holding it.
    if (!status) status = ENOTSUP;
#else
    if (!status) status = pthread_mutexattr_setrobust(&attributes, PTHREAD_MUTEX_ROBUST);
#endif
    if (!status) status = pthread_mutex_init(&record.mutex, &attributes);
    pthread_mutexattr_destroy(&attributes);
    requireSystem(!status, "initialize shared Metal event mutex");
    record.device = device;
    record.driver = driver;
    record.submitted = tail;
    record.version = payload.portable() ? portableVersion : wireVersion;
}

bool sameUser(int fd) {
    ucred peer{};
    socklen_t size = sizeof(peer);
    return !getsockopt(fd, SOL_SOCKET, SO_PEERCRED, &peer, &size)
        && size == sizeof(peer) && peer.uid == geteuid();
}

constexpr char socketPrefix[] = "mine-metal-event";
constexpr socklen_t addressLength = offsetof(sockaddr_un, sun_path) + sizeof(socketPrefix) + Identifier{}.size();

sockaddr_un address(const Identifier &endpoint) {
    sockaddr_un result{};
    result.sun_family = AF_UNIX;
    std::memcpy(result.sun_path + 1, socketPrefix, sizeof(socketPrefix) - 1);
    std::memcpy(result.sun_path + sizeof(socketPrefix), endpoint.data(), endpoint.size());
    return result;
}

void socketTimeout(int fd) {
    const timeval timeout{1, 0};
    setsockopt(fd, SOL_SOCKET, SO_RCVTIMEO, &timeout, sizeof(timeout));
    setsockopt(fd, SOL_SOCKET, SO_SNDTIMEO, &timeout, sizeof(timeout));
}

class Broker {
    Identifier endpoint = randomIdentifier();
    Fd listener{socket(AF_UNIX, SOCK_SEQPACKET | SOCK_CLOEXEC, 0)};
    std::mutex mutex;
    std::map<Identifier, std::weak_ptr<Payload>> exports;

    void serve(int fd) {
        if (!sameUser(fd)) return;
        socketTimeout(fd);
        Identifier id;
        if (recv(fd, id.data(), id.size(), MSG_TRUNC) != ssize_t(id.size())) return;
        std::shared_ptr<Payload> payload;
        {
            std::lock_guard lock(mutex);
            auto found = exports.find(id);
            if (found != exports.end()) payload = found->second.lock();
        }
        if (!payload) return;
        char byte = 1;
        iovec body{&byte, 1};
        alignas(cmsghdr) char control[CMSG_SPACE(2 * sizeof(int))]{};
        msghdr message{};
        message.msg_iov = &body;
        message.msg_iovlen = 1;
        message.msg_control = control;
        message.msg_controllen = sizeof(control);
        auto *header = CMSG_FIRSTHDR(&message);
        header->cmsg_len = CMSG_LEN(2 * sizeof(int));
        header->cmsg_level = SOL_SOCKET;
        header->cmsg_type = SCM_RIGHTS;
        const int fds[]{payload->syncFd.value, payload->memory.value};
        std::memcpy(CMSG_DATA(header), fds, sizeof(fds));
        sendmsg(fd, &message, MSG_NOSIGNAL);
    }

public:
    Broker() {
        const auto local = address(endpoint);
        requireSystem(listener.value >= 0 &&
                      !bind(listener.value, reinterpret_cast<const sockaddr *>(&local), addressLength) &&
                      !listen(listener.value, 64), "start shared Metal event broker");
        std::thread([this] {
            while (true) {
                Fd client(accept4(listener.value, nullptr, nullptr, SOCK_CLOEXEC));
                if (client.value >= 0) serve(client.value);
                else if (errno != EINTR) std::this_thread::sleep_for(std::chrono::milliseconds(10));
            }
        }).detach();
    }

    static Broker &instance() {
        // The listener services live handles until process exit.
        static auto *broker = new Broker;
        return *broker;
    }

    Token encode(const std::shared_ptr<Payload> &payload) {
        std::lock_guard lock(mutex);
        if (payload->exportId == Identifier{}) {
            Identifier id;
            do { id = randomIdentifier(); } while (id == Identifier{} || exports.contains(id));
            exports.emplace(id, payload);
            payload->exportId = id;
        }
        Token token{};
        auto pos = std::copy(wireVersion.begin(), wireVersion.end(), token.begin());
        pos = std::copy(endpoint.begin(), endpoint.end(), pos);
        std::copy(payload->exportId.begin(), payload->exportId.end(), pos);
        return token;
    }

    void revoke(const Identifier &id) {
        std::lock_guard lock(mutex);
        exports.erase(id);
    }
};

Payload::~Payload() {
    if (exportId != Identifier{}) Broker::instance().revoke(exportId);
    if (temporarySyncobj) destroySyncobj(drmFile->value, temporarySyncobj);
    if (timeline) destroySyncobj(drmFile->value, timeline);
    if (record) munmap(record, recordSize);
}

std::shared_ptr<Payload> receive(const Token &token) {
    need(std::equal(wireVersion.begin(), wireVersion.end(), token.begin()),
         "invalid shared Metal event capability version");
    Identifier endpoint, id;
    std::copy_n(token.begin() + wireVersion.size(), endpoint.size(), endpoint.begin());
    std::copy_n(token.begin() + wireVersion.size() + endpoint.size(), id.size(), id.begin());
    const auto remote = address(endpoint);
    Fd socketFd(socket(AF_UNIX, SOCK_SEQPACKET | SOCK_CLOEXEC, 0));
    requireSystem(socketFd.value >= 0, "open shared Metal event broker connection");
    socketTimeout(socketFd.value);
    requireSystem(!connect(socketFd.value, reinterpret_cast<const sockaddr *>(&remote), addressLength)
                  && sameUser(socketFd.value), "shared Metal event source is unavailable");
    requireSystem(send(socketFd.value, id.data(), id.size(), MSG_NOSIGNAL) == ssize_t(id.size()),
                  "send shared Metal event capability");

    char byte = 0;
    iovec body{&byte, 1};
    alignas(cmsghdr) char control[CMSG_SPACE(2 * sizeof(int))]{};
    msghdr message{};
    message.msg_iov = &body;
    message.msg_iovlen = 1;
    message.msg_control = control;
    message.msg_controllen = sizeof(control);
    const auto size = recvmsg(socketFd.value, &message, MSG_CMSG_CLOEXEC);
    int fds[]{-1, -1};
    size_t count = 0;
    for (auto *header = CMSG_FIRSTHDR(&message); header; header = CMSG_NXTHDR(&message, header)) {
        if (header->cmsg_level != SOL_SOCKET || header->cmsg_type != SCM_RIGHTS ||
            header->cmsg_len < CMSG_LEN(0)) continue;
        auto available = (header->cmsg_len - CMSG_LEN(0)) / sizeof(int);
        for (size_t i = 0; i < available; ++i) {
            int fd;
            std::memcpy(&fd, CMSG_DATA(header) + i * sizeof(int), sizeof(fd));
            if (count < std::size(fds)) fds[count++] = fd;
            else close(fd);
        }
    }
    Fd synchronization(fds[0]), memory(fds[1]);
    requireSystem(size == 1 && byte == 1 && count == 2 &&
                  !(message.msg_flags & (MSG_TRUNC | MSG_CTRUNC)),
                  "shared Metal event capability expired or was rejected");
    struct stat status{};
    const int seals = fcntl(memory.value, F_GET_SEALS);
    requireSystem(!fstat(memory.value, &status) && S_ISREG(status.st_mode) &&
                  (status.st_size == sizeof(Record) || status.st_size == sizeof(PortableRecord)) &&
                  seals >= 0 && (seals & sizeSeals) == sizeSeals,
                  "invalid shared Metal event state descriptor");
    auto payload = std::make_shared<Payload>();
    payload->syncFd.value = synchronization.release();
    payload->memory.value = memory.release();
    payload->recordSize = status.st_size;
    mapRecord(*payload);
    need(payload->record->version == (payload->portable() ? portableVersion : wireVersion),
         "invalid shared Metal event state version");
    if (payload->portable()) attachDrmTimeline(*payload);
    return payload;
}
} // namespace shared_event
