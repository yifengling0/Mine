// SPDX-License-Identifier: MIT
#pragma once
#include <cstddef>
#include <cstdint>
#include <memory>
#include <span>
#include <string>
#include <sys/types.h>
#include <unistd.h>
#include <utility>
namespace mine {
struct BootstrapDescriptor {
    int value = -1;
    explicit BootstrapDescriptor(int fd = -1) : value(fd) {}
    BootstrapDescriptor(BootstrapDescriptor &&other) noexcept : value(other.release()) {}
    BootstrapDescriptor &operator=(BootstrapDescriptor &&other) noexcept {
        std::swap(value, other.value);
        return *this;
    }
    ~BootstrapDescriptor() { if (value >= 0) close(value); }
    int release() { return std::exchange(value, -1); }
};
struct BootstrapChannel;
using BootstrapRef = std::shared_ptr<BootstrapChannel>;
constexpr size_t bootstrap_max_rights = 18;
using BootstrapInput = void (*)(uint32_t, const void *, size_t, pid_t, uid_t, gid_t,
                               std::span<BootstrapDescriptor>);
int bootstrap_bind(const char *, uint32_t, BootstrapInput, BootstrapRef &);
int bootstrap_connect(const char *, BootstrapRef &);
bool bootstrap_channel_names_service(const BootstrapRef &, const char *);
void bootstrap_unbind(const BootstrapRef &);
int bootstrap_port_channel(uint32_t, BootstrapInput, BootstrapRef &listener, BootstrapRef &sender);
void bootstrap_stop_port_channel(const BootstrapRef &listener);
BootstrapRef bootstrap_import_channel(BootstrapDescriptor &);
int bootstrap_channel_fd(const BootstrapRef &);
int bootstrap_send(const BootstrapRef &, const void *, size_t, std::span<const int>, int timeout_ms);
void bootstrap_set_directory(std::string);
}
