// SPDX-License-Identifier: MIT
#pragma once
#include <cstdint>
#include <span>
#include <string>
#include <string_view>
#include <vector>

namespace mine::session {
enum class Message : uint16_t {
    hello = 1,
    helloReply,
    runProbe,
    probeResult,
    openUrl = 16,
    revealFile,
    appleEvent,
    mainMenuSync,
    menuAction,
    statusItemSync,
    pasteboardSync,
    appLifecycle,
    taskLaunch,
    taskStarted,
    taskExited,
    taskReady,
};
struct Frame {
    Message type;
    uint64_t request;
    std::string payload;
};
inline constexpr size_t taskDescriptors = 4;
struct TaskCommand {
    std::string path, directory, guestRoot;
    std::vector<std::string> arguments, environment;
};
bool encodeTask(const TaskCommand &task, std::string &payload);
bool decodeTask(std::string_view payload, TaskCommand &task);
bool send(int descriptor, Message type, uint64_t request, std::string_view payload,
          std::span<const int> attachments = {});
bool receive(int descriptor, Frame &frame, int timeoutMs, std::span<int> attachments = {});
}
