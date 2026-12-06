// SPDX-License-Identifier: MIT
#include "session_bus.hpp"
#include <array>
#include <cerrno>
#include <cstdlib>
#include <fcntl.h>
#include <sys/socket.h>
#include <unistd.h>

using namespace mine::session;

static void check(bool value) {
    if (!value) std::abort();
}

int main() {
    TaskCommand command{"/guest/Applications/Archive.app/Contents/MacOS/worker", "/guest/home", "/guest",
                        {"worker", "", "档案.zip"}, {"A=", "LANG=C.UTF-8"}};
    std::string payload;
    check(encodeTask(command, payload));
    TaskCommand decoded;
    check(decodeTask(payload, decoded));
    check(decoded.path == command.path && decoded.directory == command.directory &&
          decoded.guestRoot == command.guestRoot && decoded.arguments == command.arguments &&
          decoded.environment == command.environment);
    check(!decodeTask(std::string_view(payload).substr(0, payload.size() - 1), decoded));
    check(!decodeTask(payload + 'x', decoded));
    command.arguments.emplace_back(64 * 1024, 'x');
    check(!encodeTask(command, payload));

    int control[2], data[2];
    check(socketpair(AF_UNIX, SOCK_SEQPACKET | SOCK_CLOEXEC, 0, control) == 0);
    check(pipe(data) == 0);
    std::array<int, taskDescriptors> attached{data[0], data[1], data[1], data[1]};
    check(!send(control[0], Message::runProbe, 1, payload, attached) && errno == EINVAL);
    check(!send(control[0], Message::taskLaunch, 1, payload) && errno == EINVAL);
    check(send(control[0], Message::taskLaunch, 1, payload, attached));
    Frame frame;
    std::array<int, taskDescriptors> received{};
    check(receive(control[1], frame, 1000, received));
    check(frame.type == Message::taskLaunch && frame.request == 1 && frame.payload == payload);
    close(data[0]);
    close(data[1]);
    for (const auto fd : received) check(fcntl(fd, F_GETFD) & FD_CLOEXEC);
    check(write(received[1], "x", 1) == 1);
    char value;
    check(read(received[0], &value, 1) == 1 && value == 'x');
    check(send(control[0], Message::taskLaunch, 2, payload, received));
    check(!receive(control[1], frame, 1000) && errno == EPROTO);
    check(send(control[0], Message::taskStarted, 0, "314", {&received[1], 1}));
    check(send(control[0], Message::taskReady, 0, {}));
    check(send(control[0], Message::taskExited, 0, "exit=17"));
    int handle = -1;
    check(receive(control[1], frame, 1000, {&handle, 1}) && frame.type == Message::taskStarted &&
          frame.payload == "314" && handle >= 0);
    check(write(handle, "y", 1) == 1);
    check(read(received[0], &value, 1) == 1 && value == 'y');
    close(handle);
    check(receive(control[1], frame, 1000) && frame.type == Message::taskReady && frame.payload.empty());
    check(receive(control[1], frame, 1000) && frame.type == Message::taskExited && frame.payload == "exit=17");
    check(!send(control[0], Message::taskReady, 0, {}, {&received[1], 1}) && errno == EINVAL);
    for (const auto fd : received) close(fd);
    check(send(control[0], Message::probeResult, 3, "exit=17"));
    check(receive(control[1], frame, 1000) && frame.type == Message::probeResult &&
          frame.request == 3 && frame.payload == "exit=17");
    close(control[0]);
    check(!receive(control[1], frame, 1000) && errno == ECONNRESET);
    close(control[1]);
}
