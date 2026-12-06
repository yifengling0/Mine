// SPDX-License-Identifier: MIT
#include "session_bus.hpp"
#include <algorithm>
#include <array>
#include <cerrno>
#include <chrono>
#include <cstring>
#include <poll.h>
#include <sys/socket.h>
#include <unistd.h>

namespace mine::session {
namespace {
constexpr size_t headerSize = 20;
constexpr size_t maxPayload = 64 * 1024;
constexpr uint32_t magic = 0x4d494e45;
constexpr uint16_t version = 1;

void encode(char *out, uint64_t value, size_t bytes) {
    for (size_t i = 0; i < bytes; ++i)
        out[i] = static_cast<char>(value >> (8 * (bytes - i - 1)));
}
uint64_t decode(const char *value, size_t bytes) {
    uint64_t result = 0;
    for (size_t i = 0; i < bytes; ++i) result = (result << 8) | static_cast<unsigned char>(value[i]);
    return result;
}
bool supported(uint64_t type) {
    return (type >= uint16_t(Message::hello) && type <= uint16_t(Message::probeResult)) ||
           (type >= uint16_t(Message::openUrl) && type <= uint16_t(Message::taskReady));
}
bool validAttachmentCount(Message type, size_t count) {
    if (type == Message::taskLaunch) return count == taskDescriptors;
    if (type == Message::taskStarted) return count <= 1;
    return count == 0;
}
}
bool encodeTask(const TaskCommand &task, std::string &payload) {
    if (task.path.empty() || task.arguments.empty() ||
        task.arguments.size() > UINT16_MAX || task.environment.size() > UINT16_MAX) return false;
    std::string encoded(4, '\0');
    encode(encoded.data(), task.arguments.size(), 2);
    encode(encoded.data() + 2, task.environment.size(), 2);
    auto append = [&](std::string_view value) {
        if (value.find('\0') != value.npos || value.size() >= maxPayload - encoded.size()) return false;
        encoded.append(value);
        encoded.push_back('\0');
        return true;
    };
    if (!append(task.path) || !append(task.directory) || !append(task.guestRoot)) return false;
    for (const auto &argument : task.arguments) if (!append(argument)) return false;
    for (const auto &value : task.environment) if (!append(value)) return false;
    payload = std::move(encoded);
    return true;
}

bool decodeTask(std::string_view payload, TaskCommand &task) {
    if (payload.size() < 4 || payload.size() > maxPayload) return false;
    const auto argumentCount = decode(payload.data(), 2);
    const auto environmentCount = decode(payload.data() + 2, 2);
    payload.remove_prefix(4);
    if (!argumentCount || argumentCount + environmentCount + 3 > payload.size()) return false;
    auto take = [&](std::string &value) {
        const auto end = payload.find('\0');
        if (end == payload.npos) return false;
        value = payload.substr(0, end);
        payload.remove_prefix(end + 1);
        return true;
    };
    TaskCommand decoded;
    if (!take(decoded.path) || decoded.path.empty() || !take(decoded.directory) || !take(decoded.guestRoot)) return false;
    decoded.arguments.resize(argumentCount);
    decoded.environment.resize(environmentCount);
    for (auto &argument : decoded.arguments) if (!take(argument)) return false;
    for (auto &value : decoded.environment)
        if (!take(value) || value.find('=') == value.npos || value.front() == '=') return false;
    if (!payload.empty()) return false;
    task = std::move(decoded);
    return true;
}
bool send(int descriptor, Message type, uint64_t request, std::string_view payload, std::span<const int> attachments) {
    if (!supported(uint16_t(type)) || payload.size() > maxPayload ||
        !validAttachmentCount(type, attachments.size())) {
        errno = EINVAL;
        return false;
    }
    std::array<char, headerSize> header{};
    encode(header.data(), magic, 4);
    encode(header.data() + 4, version, 2);
    encode(header.data() + 6, uint16_t(type), 2);
    encode(header.data() + 8, request, 8);
    encode(header.data() + 16, payload.size(), 4);
    iovec parts[] = {{header.data(), header.size()}, {const_cast<char *>(payload.data()), payload.size()}};
    msghdr packet{};
    packet.msg_iov = parts;
    packet.msg_iovlen = payload.empty() ? 1 : 2;
    alignas(cmsghdr) std::array<char, CMSG_SPACE(sizeof(int) * taskDescriptors)> ancillary{};
    if (!attachments.empty()) {
        packet.msg_control = ancillary.data();
        packet.msg_controllen = ancillary.size();
        auto *rights = CMSG_FIRSTHDR(&packet);
        rights->cmsg_level = SOL_SOCKET;
        rights->cmsg_type = SCM_RIGHTS;
        rights->cmsg_len = CMSG_LEN(attachments.size_bytes());
        std::memcpy(CMSG_DATA(rights), attachments.data(), attachments.size_bytes());
    }
    ssize_t written;
    do { written = sendmsg(descriptor, &packet, MSG_NOSIGNAL | MSG_DONTWAIT); } while (written < 0 && errno == EINTR);
    return written == static_cast<ssize_t>(header.size() + payload.size());
}
bool receive(int descriptor, Frame &frame, int timeoutMs, std::span<int> attachments) {
    if (timeoutMs < 0) { errno = EINVAL; return false; }
    using namespace std::chrono;
    const auto deadline = steady_clock::now() + milliseconds(timeoutMs);
    pollfd wait{descriptor, POLLIN, 0};
    for (;;) {
        const auto budget = std::max(0ll, static_cast<long long>(
            duration_cast<milliseconds>(deadline - steady_clock::now()).count()));
        const int ready = poll(&wait, 1, static_cast<int>(budget));
        if (ready > 0) break;
        if (ready == 0) { errno = ETIMEDOUT; return false; }
        if (errno != EINTR) return false;
    }
    std::string data(headerSize + maxPayload, '\0');
    iovec body{data.data(), data.size()};
    msghdr packet{};
    alignas(cmsghdr) std::array<char, CMSG_SPACE(sizeof(int) * taskDescriptors)> ancillary{};
    packet.msg_iov = &body;
    packet.msg_iovlen = 1;
    packet.msg_control = ancillary.data();
    packet.msg_controllen = ancillary.size();
    ssize_t received;
    do {
        received = recvmsg(descriptor, &packet, MSG_TRUNC | MSG_DONTWAIT | MSG_CMSG_CLOEXEC);
    } while (received < 0 && errno == EINTR);
    if (received < 0) return false;
    std::array<int, taskDescriptors> descriptors{};
    size_t count = 0;
    bool badAttachments = packet.msg_flags & MSG_CTRUNC;
    for (auto *rights = CMSG_FIRSTHDR(&packet); rights; rights = CMSG_NXTHDR(&packet, rights)) {
        if (rights->cmsg_level != SOL_SOCKET || rights->cmsg_type != SCM_RIGHTS ||
            rights->cmsg_len < CMSG_LEN(0)) {
            badAttachments = true;
            continue;
        }
        const auto size = rights->cmsg_len - CMSG_LEN(0);
        const auto *fds = reinterpret_cast<const int *>(CMSG_DATA(rights));
        for (size_t i = 0; i < size / sizeof(int); ++i) {
            if (count < descriptors.size()) descriptors[count++] = fds[i];
            else { close(fds[i]); badAttachments = true; }
        }
    }
    const auto type = decode(data.data() + 6, 2);
    if (badAttachments || count > attachments.size() ||
        !validAttachmentCount(Message(type), count) ||
        received < ssize_t(headerSize) || size_t(received) > data.size() ||
        decode(data.data(), 4) != magic || decode(data.data() + 4, 2) != version ||
        !supported(type) ||
        decode(data.data() + 16, 4) != size_t(received) - headerSize) {
        for (size_t i = 0; i < count; ++i) close(descriptors[i]);
        errno = !received && !count ? ECONNRESET : EPROTO;
        return false;
    }
    frame = {Message(type), decode(data.data() + 8, 8),
             data.substr(headerSize, size_t(received) - headerSize)};
    std::copy_n(descriptors.begin(), count, attachments.begin());
    return true;
}
}
