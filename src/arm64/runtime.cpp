// SPDX-License-Identifier: MIT
#include "../../sdk/include/mine/gamepad.h"
#include "../../sdk/include/mine/video_pixel_formats.h"
#include "cpu.hpp"
#include "../bridge/protocol_database.hpp"
#include "../bridge/accounts.hpp"
#include "../bridge/allocation.hpp"
#include "../bridge/catalog_search.hpp"
#include "../bridge/diagnostics.hpp"
#include "../bridge/dispatch_backend.hpp"
#include "../../sdk/include/mine/ioctl_abi.h"
#include "../bridge/dispatch_proc.hpp"
#include "../bridge/dispatch_resource.hpp"
#include "../bridge/file_abi.hpp"
#include "../bridge/filesystem.hpp"
#include "../bridge/guest_target.hpp"
#include "../bridge/ipc.hpp"
#include "../bridge/ifaddrs.hpp"
#include "../bridge/kqueue.hpp"
#include "../bridge/locale.hpp"
#include "../bridge/markdown.hpp"
#include "../bridge/namespace_path.hpp"
#include "../frameworks/AppKit/LinearLayout.hpp"
#include "../bridge/process.hpp"
#include "../bridge/process_snapshot.hpp"
#include "../bridge/streams.hpp"
#include "../bridge/sockets.hpp"
#include "../bridge/vm.hpp"
#include "../bridge/wide_format.hpp"
#include "../loader/common.hpp"
#include "../loader/loader.hpp"
#include "../launcher/supervisor.hpp"
#include "../platform/xml.hpp"
#include "../system/sync.hpp"
#include "../../sdk/include/mine/guest_identity.h"
#include "../../sdk/include/mine/crypto_abi.h"
#include "../../sdk/include/mine/kinfo_abi.h"
#include "../../sdk/include/sys/proc_info.h"
#include "../../sdk/include/mine/file_security.h"
#include "../../sdk/include/mine/distributed_abi.h"
#include "../../sdk/include/sys/event.h"
#include "../../sdk/include/mine/http_abi.h"
#include "../../sdk/include/mine/network_state_abi.h"
#include "../../sdk/include/mine/wifi_abi.h"
#include "../../sdk/include/mine/resolver_abi.h"
#include "../../sdk/include/mine/midi.h"
#include "../../sdk/include/mine/terminal_abi.h"
#include "../../sdk/include/mine/force_feedback.h"
#include "../../sdk/include/mine/speech_recognition_abi.h"
#include "../../sdk/include/mine/netservice_abi.h"
#include "../../sdk/include/mine/passwd_abi.h"
#include "../../sdk/include/mine/file_abi.h"
#include "../../sdk/include/mine/stdio_abi.h"
#include "../../sdk/include/mine/spawn_abi.h"
#include "../../sdk/include/mine/task_abi.h"
#include "../../sdk/include/mine/thread_abi.h"
#include "../../sdk/include/mine/unwind_abi.h"
#include "../../sdk/include/mine/workspace_abi.h"
#include "../../sdk/include/mine/app_discovery.h"
#include "../../sdk/include/mine/font_abi.h"
#include "../../sdk/include/mine/font_data_abi.h"
#include "../../sdk/include/mine/iokit_abi.h"
#include "../../sdk/include/mine/opengl_abi.h"
#include "../../sdk/include/mine/pasteboard_abi.h"
#include "../../sdk/include/mine/pdf_abi.h"
#include "../../sdk/include/mine/power_abi.h"
#include "../../sdk/include/mine/sound_abi.h"
#include "../../sdk/include/mine/sound_file_abi.h"
#include "../../sdk/include/mine/status_abi.h"
#include "../../sdk/include/mine/notification_abi.h"
#include "../../sdk/include/mine/ui_gpu_abi.h"
#include "../../sdk/include/mine/window_abi.h"
#include "../../sdk/include/mine/keyboard_abi.h"
#include "../../sdk/include/mine/display_abi.h"
#include "../../sdk/include/mine/fsevents_abi.h"
#include "../../sdk/include/mine/login_items_abi.h"
#include "../../sdk/include/xar/xar.h"
#undef READ
#undef WRITE
#include "../../sdk/include/mine/secret_abi.h"
#include "../../sdk/include/mine/gss_abi.h"
#include "../../sdk/include/mine/lapack.h"
#include "../../sdk/include/GSS/GSS.h"
#include "../../sdk/include/mine/trust_abi.h"
#include "../../sdk/include/mine/loaded_signature.h"
#include "../../sdk/include/mine/codesign_cms_abi.h"
#include "../../sdk/include/mine/asset_reader_abi.h"
#include "../../sdk/include/mine/asset_export_abi.h"
#include "../../sdk/include/mine/ycbcr_abi.h"
#include "../../sdk/include/mine/video_pixel_formats.h"
#include "../../sdk/include/mine/screen_capture_abi.h"
#include "../../sdk/include/mine/metal_abi.h"
#include "../../sdk/include/mine/web_abi.h"
#include "../../sdk/include/mine/web_session_abi.h"
#include "../../sdk/include/mine/web_frame_abi.h"
#include "../../experimental/metal/include/mine_gfx.h"
#include "../../experimental/metal/include/mine_tensor.h"
#include "../../sdk/include/mine/decode_abi.h"
#include "../../sdk/include/mine/encode_abi.h"
#include "../../sdk/include/sys/attr.h"
#include "../../sdk/include/sys/qos.h"
#include "../../sdk/include/mach/arm/thread_status.h"
#include "../../sdk/include/mach/host_info.h"
#include <algorithm>
#include <bit>
#include <cerrno>
#include <chrono>
#include <climits>
#include <cstdarg>
#include <cstdlib>
#include <cstdio>
#include <cstring>
#include <cwchar>
#include <sys/ioctl.h>
#include <sys/mman.h>
#include <fcntl.h>
#include <grp.h>
#include <iconv.h>
#include <linux/futex.h>
#include <memory>
#include <optional>
#include <poll.h>
#include <sys/eventfd.h>
#include <semaphore>
#include <type_traits>
#include <utility>
#include <sys/random.h>
#include <sys/file.h>
#include <sys/resource.h>
#include <sys/uio.h>
#include <sys/syscall.h>
#include <sys/time.h>
#include <sys/socket.h>
#include <time.h>
#include <string_view>
#include <unistd.h>

namespace mine {
extern thread_local int guest_errno;
// Shared host adapters reached only through their typed symbol tables. These
// tables map a fixed _mine_host_<name> to a function whose signature is
// declared by the corresponding sdk/include/mine/*_abi.h contract.
uintptr_t mach_statistics_symbol(const std::string &);
uintptr_t character_symbol(const std::string &);
uintptr_t catalog_symbol(const std::string &);
uintptr_t workspace_symbol(const std::string &);
uintptr_t filesystem_symbol(const std::string &);
uintptr_t task_symbol(const std::string &);
uintptr_t process_symbol(const std::string &);
uintptr_t account_symbol(const std::string &);
uintptr_t dnssd_symbol(const std::string &);
uintptr_t distributed_symbol(const std::string &);
uintptr_t network_state_symbol(const std::string &);
uintptr_t network_interfaces_symbol(const std::string &);
uintptr_t http_symbol(const std::string &);
// AppKit's platform boundary. Each of these is the same typed symbol table the
// x86_64 runtime resolves _mine_host_<name> through; the ARM handlers below are
// marshalling shims over the identical semantic implementation.
uintptr_t window_symbol(const std::string &);
uintptr_t ui_gpu_bridge_symbol(const std::string &);
uintptr_t opengl_symbol(const std::string &);
uintptr_t xar_symbol(const std::string &);
uintptr_t gss_symbol(const std::string &);
uintptr_t ldap_symbol(const std::string &);
uintptr_t opencl_symbol(const std::string &);
uintptr_t hypervisor_symbol(const std::string &);
uintptr_t commoncrypto_symbol(const std::string &);
uintptr_t javascriptcore_symbol(const std::string &);
uintptr_t format_symbol(const std::string &);
uintptr_t font_symbol(const std::string &);
uintptr_t pdf_symbol(const std::string &);
uintptr_t sound_symbol(const std::string &);
uintptr_t sound_file_symbol(const std::string &);
uintptr_t status_symbol(const std::string &);
uintptr_t user_notification_symbol(const std::string &);
uintptr_t displays_symbol(const std::string &);
uintptr_t pasteboard_symbol(const std::string &);
uintptr_t decode_symbol(const std::string &);
uintptr_t encode_symbol(const std::string &);
uintptr_t iokit_symbol(const std::string &);
uintptr_t power_symbol(const std::string &);
uintptr_t local_auth_symbol(const std::string &);
uintptr_t bluetooth_symbol(const std::string &);
uintptr_t midi_symbol(const std::string &);
uintptr_t force_feedback_symbol(const std::string &);
uintptr_t sandbox_symbol(const std::string &);
uintptr_t terminal_symbol(const std::string &name);
uintptr_t gamepad_symbol(const std::string &);
uintptr_t spelling_symbol(const std::string &);
uintptr_t token_watcher_symbol(const std::string &);
uintptr_t socket_symbol(const std::string &);
uintptr_t app_discovery_symbol(const std::string &);
uintptr_t metal_symbol(const std::string &);
size_t metal_tensor_element_size(uint64_t);
uintptr_t login_items_symbol(const std::string &);
uintptr_t dispatch_resource_symbol(const std::string &);
uintptr_t asset_reader_symbol(const std::string &);
uintptr_t asset_export_symbol(const std::string &);
uintptr_t capture_symbol(const std::string &);
uintptr_t commoncrypto_symbol(const std::string &);
uintptr_t multibyte_symbol(const std::string &);
uintptr_t spawn_symbol(const std::string &);
} // namespace mine
namespace mine::arm64 {
struct JscFinalizerJob {
    std::weak_ptr<JscFinalizers> queue;
    uint64_t deallocate, bytes, context;
    JscFinalizerJob *next = nullptr;
};

struct JscFinalizers {
    std::mutex lock;
    JscFinalizerJob *pending = nullptr;

    ~JscFinalizers() {
        while (pending) {
            std::unique_ptr<JscFinalizerJob> job(pending);
            pending = job->next;
        }
    }
};

void Cpu::drainJscFinalizers() {
    auto &queue = *process_.jscFinalizers;
    for (;;) {
        std::unique_ptr<JscFinalizerJob> job;
        {
            std::lock_guard lock(queue.lock);
            if (!queue.pending) return;
            job.reset(queue.pending);
            queue.pending = job->next;
        }
        const uint64_t arguments[] = {job->bytes, job->context};
        call(job->deallocate, arguments);
    }
}

static_assert(sizeof(mine_notification_event) == 1036 && offsetof(mine_notification_event, text) == 12);
static_assert(sizeof(mine_notification_media) == 16);
using namespace dispatch_bridge;
namespace { thread_local unsigned loaderDepth = 0; }
thread_local Cpu *Cpu::signalReceiver_ = nullptr;
struct Cpu::Thread {
    std::unique_ptr<Cpu> executor;
    std::binary_semaphore identified{0};
    uint64_t entry, argument;
    uint64_t result = 0;
    std::optional<mine_thread_schedule> schedule;
    int startError = 0;
    bool configureQos = false;
    bool detached, done = false, joining = false;
};
Cpu::Process::~Process() {
    static const auto closeCatalog = reinterpret_cast<int (*)(void *)>(catalog_symbol("_mine_host_catclose"));
    for (const auto &[token, catalog] : catalogs)
        closeCatalog(catalog);
    for (auto address : openStreams)
        close_stream(reinterpret_cast<mine_stdio_file *>(address));
    for (const auto &[address, handle] : openDirectories)
        guest_close_directory(handle);
    for (const auto &[id, thread] : threads) {
        ::pthread_detach(thread->executor->nativeThread_);
        delete thread;
    }
    for (const auto &[id, converter] : converters) ::iconv_close(converter);
    const auto releasePacket = reinterpret_cast<decltype(&mine_encode_packet_release)>(
        encode_symbol("_mine_host_encode_packet_release"));
    for (const auto &[id, data] : encodePackets) releasePacket(id);
    const auto destroyEncoder = reinterpret_cast<decltype(&mine_encode_destroy)>(
        encode_symbol("_mine_host_encode_destroy"));
    for (const auto &[token, encoder] : videoEncoders) destroyEncoder(encoder.native);
    for (const auto &[address, size] : allocations) std::free(reinterpret_cast<void *>(address));
    for (const auto &chunk : heapSlab.chunks)
        if (chunk->base) ::munmap(reinterpret_cast<void *>(chunk->base), chunk->size);
    heapSlab.chunks.clear();
    heapSlab.byBase.clear();
}
Cpu::~Cpu() {
    if (cancelEvent_ >= 0) ::close(cancelEvent_);
    if (signalReceiver_ == this) signalReceiver_ = nullptr;
}
uint64_t Cpu::guestThread() const { return threadPointer_ - mine_pthread_tsd_offset; }
void Cpu::clearThreadKey(unsigned key) {
    if (key < mine_pthread_dynamic_key_first || key >= mine_pthread_tsd_slots)
        return;
    for (auto *cpu : process_.processors)
        store(cpu->threadPointer() + key * sizeof(uint64_t), sizeof(uint64_t), 0);
}
void Cpu::initializeMainThread(uint64_t stackBase, size_t stackSize) {
    stackBase_ = stackBase;
    stackSize_ = stackSize;
    nativeThread_ = ::pthread_self();
    nativeThreadId_ = ::gettid();
    mine_thread_schedule initialSchedule{};
    guest_native_thread_get_schedule(nativeThreadId_, &nativeScheduling_, &initialSchedule);
    signalReceiver_ = this;
    threadPointer();
    process_.mainThread = guestThread();
}
Cpu *Cpu::threadFor(uint64_t thread) {
    if (thread == process_.mainThread)
        return process_.processors.front();
    auto item = process_.threads.find(thread);
    return item == process_.threads.end() || item->second->done ? nullptr : item->second->executor.get();
}
std::pair<uint32_t, int> Cpu::effectiveQos(const Cpu &thread, uint32_t qos, int relative) const {
    auto effective = std::pair(qos, relative);
    for (const auto &[token, item] : process_.qosOverrides)
        if (item.threadPort == thread.threadPort_ && item.nativeTid == thread.nativeThreadId_)
            effective = std::max(effective, std::pair(item.qos, item.relative));
    return effective;
}
int Cpu::applyQos(Cpu &thread, uint32_t qos, int relative) {
    const auto effective = effectiveQos(thread, qos, relative);
    return guest_native_thread_apply_qos(thread.nativeThreadId_, &thread.nativeScheduling_,
                                         effective.first, effective.second);
}
Cpu *Cpu::threadForPort(uint32_t port) {
    for (auto *cpu : process_.processors)
        if (cpu->threadPort_ == port) return cpu;
    return nullptr;
}
void Cpu::threadExit(uint64_t result) {
    if (std::getenv("MINE_TRACE_THREADS"))
        std::fprintf(stderr, "mine: thread-exit id=%llx result=%llx\n",
                     (unsigned long long)guestThread(), (unsigned long long)result);
    threadResult_ = result;
    threadExited_ = true;
}
void Cpu::stopThreads(int status, std::exception_ptr failure) {
    if (!process_.threaded.load(std::memory_order_acquire))
        return;
    std::unique_lock lock(process_.execution);
    process_.stopping.store(true, std::memory_order_release);
    if (process_.workers) {
        if (failure) {
            try { std::rethrow_exception(failure); }
            catch (const Error &error) {
                std::fprintf(stderr, "{\"error\":%s,\"category\":%s,\"message\":%s}\n",
                             json(error.code).c_str(), json(error.category).c_str(), json(error.what()).c_str());
            } catch (const std::exception &error) {
                std::fprintf(stderr, "{\"error\":\"runtime_error\",\"category\":\"implementation\",\"message\":%s}\n",
                             json(error.what()).c_str());
            }
        }
        // The process is ending. Native waits may still have active guest
        // stacks, so let the host retire them before their mappings disappear.
        report();
        std::fflush(nullptr);
        ::_exit(status & 255);
    }
}
void Cpu::resumeForFinalizers() {
    std::unique_lock lock(process_.execution, std::defer_lock);
    if (process_.threaded.load(std::memory_order_acquire)) lock.lock();
    process_.stopping.store(true, std::memory_order_release);
    process_.finalizeRequested.store(false, std::memory_order_release);
    process_.exitStatus.store(-1, std::memory_order_relaxed);
    clearExclusive();
    exited_ = finalize_ = false;
}
bool Cpu::finishMainThread(int &status) {
    if (!threadExited_)
        return false;
    threadExited_ = false;
    if (auto finish = threadFinalizer())
        call(finish, {});
    std::unique_lock lock(process_.execution);
    process_.workersChanged.wait(lock, [&] { return !process_.workers || exited(); });
    status = exitCode();
    return true;
}
int Cpu::createThread(uint64_t output, uint64_t entry, uint64_t argument,
                      size_t stackSize, size_t guardSize, bool detached,
                      const mine_thread_schedule *schedule, uint32_t qos, int relative, uint64_t stackBase) {
    constexpr size_t page = 16384;
    if (!output || !entry || (entry & 3) || stackSize < page ||
        ((stackSize | guardSize | stackBase) & (page - 1)) || guardSize > SIZE_MAX - stackSize ||
        stackBase > UINT64_MAX - stackSize)
        return darwin_errno(EINVAL);
    if (process_.stopping.load(std::memory_order_relaxed) || (loaderDepth &&
        !process_.threaded.load(std::memory_order_relaxed)))
        return darwin_errno(EAGAIN);
    auto *out = writable(output, sizeof(uint64_t));
    vm_address_t stack = stackBase;
    const auto size = stackSize + guardSize;
    if (stackBase) writable(stackBase, stackSize);
    else if (allocate_translated_vm(current_task_port, &stack, size, VM_FLAGS_ANYWHERE))
        return darwin_errno(EAGAIN);
    if (guardSize && protect_guest_vm(current_task_port, stack, guardSize, 0, VM_PROT_NONE)) {
        deallocate_guest_vm(current_task_port, stack, size);
        return darwin_errno(EAGAIN);
    }

    // Once the first host pthread starts, all translated threads use the
    // same executable-block cache. State, stack and TLV storage stay local.
    const bool first = !process_.threaded.load(std::memory_order_relaxed);
    std::unique_lock lock(process_.execution, std::defer_lock);
    if (first) lock.lock();
    uint64_t id = 0;
    std::unique_ptr<Thread> thread;
    int error = EAGAIN, startError = 0;
    try {
        if (process_.nextThreadPort == UINT32_MAX)
            throw std::bad_alloc();
        thread = std::make_unique<Thread>();
        auto &cpu = thread->executor;
        cpu.reset(new Cpu(process_, process_.nextThreadPort));
        cpu->nativeScheduling_ = nativeScheduling_;
        thread->configureQos = schedule || qos;
        for (const auto &[token, item] : process_.qosOverrides)
            if (item.threadPort == threadPort_ && item.nativeTid == nativeThreadId_)
                thread->configureQos = true;
        if (schedule) {
            thread->schedule = *schedule;
            cpu->nativeScheduling_.qos_class = 0;
            cpu->nativeScheduling_.qos_relative = 0;
        } else if (qos) {
            cpu->nativeScheduling_.qos_class = uint8_t(qos);
            cpu->nativeScheduling_.qos_relative = int8_t(relative);
        }
        process_.nextThreadPort += 2;
        cpu->stackBase_ = stack + guardSize;
        cpu->stackSize_ = stackSize;
        cpu->ownsStack_ = !stackBase;
        cpu->setStack(stack + size);
        cpu->threadPointer();
        id = cpu->guestThread();
        thread->entry = entry;
        thread->argument = argument;
        thread->detached = detached;
        process_.threads.emplace(id, thread.get());
        process_.processors.push_back(cpu.get());
        error = ::pthread_create(&cpu->nativeThread_, nullptr, [](void *argument) -> void * {
            auto *launch = static_cast<Thread *>(argument);
            auto &cpu = *launch->executor;
            auto &process = cpu.process_;
            cpu.nativeThreadId_ = ::gettid();
            signalReceiver_ = &cpu;
            if (launch->schedule)
                launch->startError = guest_native_thread_set_schedule(cpu.nativeThreadId_,
                    &cpu.nativeScheduling_, &*launch->schedule);
            // Linux inherits the creator's effective utilization clamps. Apply
            // this thread's requested class before publishing readiness, so a
            // temporary override on the creator cannot leak into its child.
            if (!launch->startError && launch->configureQos)
                launch->startError = guest_native_thread_apply_qos(cpu.nativeThreadId_,
                    &cpu.nativeScheduling_, cpu.nativeScheduling_.qos_class,
                    cpu.nativeScheduling_.qos_relative);
            if (launch->startError) {
                signalReceiver_ = nullptr;
                launch->identified.release();
                return nullptr; // The creator joins and frees the unpublished record.
            }
            std::unique_ptr<Thread> completed(launch);
            completed->identified.release();
            { std::shared_lock ready(process.execution); }
            try {
                if (std::getenv("MINE_TRACE_THREADS"))
                    std::fprintf(stderr, "mine: thread-start id=%llx entry=%llx\n",
                                 (unsigned long long)cpu.guestThread(),
                                 (unsigned long long)completed->entry);
                const uint64_t args[] = {completed->argument};
                const uint64_t result = cpu.call(completed->entry, args);
                if (!cpu.threadExited_)
                    cpu.threadResult_ = result;
                cpu.threadExited_ = false;
                if (auto finish = cpu.threadFinalizer())
                    cpu.call(finish, {});
            } catch (const std::exception &failure) {
                std::fprintf(stderr, "ARM64 guest thread: %s\n", failure.what());
                ::_exit(125);
            }

            std::lock_guard finish(process.execution);
            completed->result = cpu.threadResult_;
            completed->done = true;
            if (std::getenv("MINE_TRACE_THREADS"))
                std::fprintf(stderr, "mine: thread-done id=%llx result=%llx\n",
                             (unsigned long long)cpu.guestThread(),
                             (unsigned long long)completed->result);
            const auto references = cpu.threadPortRefs_ ? cpu.threadPortRefs_ - 1 : 0;
            if (references) process.deadThreadPorts.emplace(cpu.threadPort_, references);
            ipc_external_send_event(cpu.threadPort_, references ? SendRightEvent::dead : SendRightEvent::deleted);
            if (cpu.ownsStack_) {
                const auto base = cpu.stackBase_ - cpu.guardSize_;
                const auto size = cpu.stackSize_ + cpu.guardSize_;
                cpu.invalidateTranslations(base, size);
                deallocate_guest_vm(current_task_port, base, size);
            }
            for (uint64_t address : cpu.tlsBlocks_) cpu.release(address);
            cpu.release(cpu.errno_);
            cpu.release(cpu.loaderErrorAddress_);
            signalReceiver_ = nullptr;
            cpu.clearExclusive();
            std::erase(process.processors, &cpu);
            --process.workers;
            if (completed->detached) {
                process.threads.erase(cpu.guestThread());
                cpu.release(cpu.guestThread());
            } else {
                completed.release();
            }
            process.workersChanged.notify_all();
            return nullptr;
        }, thread.get());
        if (!error) {
            thread->identified.acquire();
            startError = thread->startError;
            if (!startError) {
                if (detached) ::pthread_detach(cpu->nativeThread_);
                cpu->guardSize_ = guardSize;
                thread.release();
                ++process_.workers;
                std::memcpy(out, &id, sizeof(id));
                if (std::getenv("MINE_TRACE_THREADS"))
                    std::fprintf(stderr, "mine: thread-create id=%llx entry=%llx detached=%d\n",
                                 (unsigned long long)id, (unsigned long long)entry, int(detached));
                process_.threaded.store(true, std::memory_order_release);
                return 0;
            }
            ::pthread_join(cpu->nativeThread_, nullptr);
        }
    } catch (const std::bad_alloc &) {
        error = EAGAIN;
    }
    if (thread && thread->executor) {
        auto &cpu = *thread->executor;
        std::erase(process_.processors, &cpu);
        if (id) {
            process_.threads.erase(id);
            release(id);
        }
        release(cpu.errno_);
    }
    if (!stackBase) {
        invalidateTranslations(stack, size);
        deallocate_guest_vm(current_task_port, stack, size);
    }
    return startError ? startError : darwin_errno(error);
}
int Cpu::joinThread(uint64_t id, uint64_t output, bool detach) {
    if (!detach && id == guestThread()) return darwin_errno(EDEADLK);
    if (!detach && loaderDepth) return darwin_errno(EDEADLK);
    auto item = process_.threads.find(id);
    if (item == process_.threads.end()) return darwin_errno(ESRCH);
    auto *thread = item->second;
    if (thread->detached || thread->joining) return darwin_errno(EINVAL);
    if (output) writable(output, sizeof(uint64_t));
    if (std::getenv("MINE_TRACE_THREADS"))
        std::fprintf(stderr, "mine: thread-join id=%llx detach=%d done=%d\n",
                     (unsigned long long)id, int(detach), int(thread->done));
    if (detach) {
        int error = ::pthread_detach(thread->executor->nativeThread_);
        if (error) return darwin_errno(error);
        thread->detached = true;
    } else {
        thread->joining = true;
        // Wait on the same predicate that publishes the guest result. A canceled
        // join leaves the target joinable and its return value unconsumed.
        std::unique_lock lock(process_.execution, std::adopt_lock);
        process_.workersChanged.wait(lock, [&] {
            return thread->done || (cancellationEnabled_ && cancellationRequested_);
        });
        lock.release(); // runBlock owns the outer write lock.
        if (cancellationEnabled_ && cancellationRequested_) {
            thread->joining = false;
            return 0; // pthread_join's guest cancellation point runs the cleanup stack.
        }
        int error = withoutExecutionLock([&] { return ::pthread_join(thread->executor->nativeThread_, nullptr); });
        thread->joining = false;
        if (error) return darwin_errno(error);
        if (std::getenv("MINE_TRACE_THREADS"))
            std::fprintf(stderr, "mine: thread-joined id=%llx\n", (unsigned long long)id);
        if (output) store(output, sizeof(uint64_t), thread->result);
    }
    if (thread->done) {
        process_.threads.erase(id);
        release(id);
        delete thread;
    }
    return 0;
}
void Cpu::queueSignal(int native) {
    static_assert(std::atomic<uint32_t>::is_always_lock_free);
    if (auto *cpu = signalReceiver_) {
        const int signal = guest_signal_number(native);
        if (signal > 0 && signal < int(cpu->process_.signalActions.size()))
            cpu->pendingSignals_.fetch_or(uint32_t{1} << (signal - 1), std::memory_order_relaxed);
    }
}
void Cpu::captureSignal(int native, siginfo_t *source, void *) {
    const int saved = errno;
    if (auto *cpu = signalReceiver_) {
        const int signal = guest_signal_number(native);
        if (signal > 0 && signal < int(cpu->signalInfo_.size())) {
            const uint32_t bit = uint32_t{1} << (signal - 1);
            // Ordinary POSIX signals coalesce. The host blocks this signal
            // during capture, and the receiver blocks it while taking the slot.
            if (!(cpu->pendingSignals_.load(std::memory_order_relaxed) & bit)) {
                guest_signal_info(native, source, cpu->signalInfo_[signal]);
                cpu->pendingSignals_.fetch_or(bit, std::memory_order_release);
            }
        }
    }
    errno = saved;
}
namespace {
struct Arm64SignalFrame {
    GuestSignalInfo info;
    struct {
        int32_t onStack;
        uint32_t mask;
        GuestAltStack stack;
        uint64_t link, machineSize, machineContext;
    } user;
    Arm64SignalContext machine;
};
static_assert(sizeof(decltype(Arm64SignalFrame::user)) == 56);
static_assert(offsetof(Arm64SignalFrame, machine) == 160);

void setGuestSignalMask(sigset_t &native, uint32_t guest) {
    for (int signal = 1; signal < 32; ++signal) {
        const int number = native_signal_number(signal);
        if (number <= 0) continue;
        if (guest & (uint32_t{1} << (signal - 1))) sigaddset(&native, number);
        else sigdelset(&native, number);
    }
}
} // namespace

bool Cpu::deliverSignal(const uint32_t *temporaryMask) {
    if (!pendingSignals_.load(std::memory_order_relaxed)) return false;
    uint32_t mask = 0;
    if (guest_signal_mask(3, nullptr, &mask)) return false;
    struct RestoreMask {
        sigset_t mask;
        bool armed = false;
        ~RestoreMask() { if (armed) ::pthread_sigmask(SIG_SETMASK, &mask, nullptr); }
    } restore{};
    sigset_t all = native_signal_set(0x7fffffff);
    if (::pthread_sigmask(SIG_BLOCK, &all, &restore.mask)) return false;
    restore.armed = true;
    const uint32_t activeMask = temporaryMask ? *temporaryMask : mask;
    const uint32_t ready = pendingSignals_.load(std::memory_order_acquire) & ~activeMask;
    if (!ready) return false;
    const unsigned signal = std::countr_zero(ready) + 1;
    const uint32_t bit = uint32_t{1} << (signal - 1);
    pendingSignals_.fetch_and(~bit, std::memory_order_relaxed);
    const auto info = signalInfo_[signal];
    const auto action = process_.signalActions[signal];
    const auto entry = reinterpret_cast<uintptr_t>(action.handler);
    if (entry <= 1) return false;
    clearExclusive();
    if (action.flags & 4) process_.signalActions[signal] = {};
    const uint32_t blocked = action.mask | ((action.flags & 16) ? 0 : bit);
    sigset_t applied = restore.mask;
    setGuestSignalMask(applied, activeMask | blocked);
    if (::pthread_sigmask(SIG_SETMASK, &applied, nullptr)) return false;
    if (!(action.flags & 0x40)) {
        const uint64_t arguments[] = {signal};
        call(entry, arguments);
        return true;
    }

    Arm64SignalFrame frame{};
    frame.info = info;
    frame.info.signo = int(signal);
    frame.user.mask = mask;
    host_signal_altstack(nullptr, &frame.user.stack);
    frame.user.onStack = (frame.user.stack.flags & 1) != 0;
    frame.user.machineSize = sizeof(frame.machine);
    frame.machine.es.fault = reinterpret_cast<uintptr_t>(info.addr);
    std::copy_n(state_.x.begin(), frame.machine.ss.x.size(), frame.machine.ss.x.begin());
    frame.machine.ss.fp = state_.x[29];
    frame.machine.ss.lr = state_.x[30];
    frame.machine.ss.sp = state_.sp;
    frame.machine.ss.pc = state_.pc;
    frame.machine.ss.cpsr = state_.nzcv;
    frame.machine.ns.v = state_.v;
    frame.machine.ns.fpcr = state_.fpcr;
    frame.machine.ns.fpsr = state_.fpsr;
    if (state_.sp < sizeof(frame))
        throw Error("arm64_signal_frame", "ARM64 signal stack is too small", "program");
    const uint64_t frameAddress = (state_.sp - sizeof(frame)) & ~uint64_t(15);
    frame.user.machineContext = frameAddress + offsetof(Arm64SignalFrame, machine);
    const uint64_t userAddress = frameAddress + offsetof(Arm64SignalFrame, user);
    write(frameAddress, &frame, sizeof(frame));
    {
        struct RestoreStack {
            uint64_t &sp, saved;
            ~RestoreStack() { sp = saved; }
        } stack{state_.sp, state_.sp};
        state_.sp = frameAddress;
        const uint64_t arguments[] = {signal, frameAddress + offsetof(Arm64SignalFrame, info), userAddress};
        call(entry, arguments);
    }
    if (exited() || threadExited_) return true;

    read(userAddress, &frame.user, sizeof(frame.user));
    if (frame.user.machineSize != sizeof(frame.machine) || !frame.user.machineContext)
        throw Error("arm64_signal_frame", "invalid ARM64 signal context", "program");
    read(frame.user.machineContext, &frame.machine, sizeof(frame.machine));
    const auto &resumed = frame.machine.ss;
    if (resumed.pc != state_.pc) {
        if (resumed.pc & 3)
            throw Error("arm64_signal_frame", "unaligned ARM64 signal return PC", "program");
        if (!hasBoundHostCall(resumed.pc)) region(resumed.pc, 4, Execute, true);
    }
    if (resumed.sp != state_.sp) {
        if ((resumed.sp & 15) || resumed.sp < 16)
            throw Error("arm64_signal_frame", "unaligned ARM64 signal return stack", "program");
        region(resumed.sp - 16, 16, Write);
    }
    std::copy(resumed.x.begin(), resumed.x.end(), state_.x.begin());
    state_.x[29] = resumed.fp;
    state_.x[30] = resumed.lr;
    state_.sp = resumed.sp;
    state_.pc = resumed.pc;
    state_.nzcv = resumed.cpsr & 0xf0000000u;
    state_.v = frame.machine.ns.v;
    state_.fpcr = frame.machine.ns.fpcr;
    state_.fpsr = frame.machine.ns.fpsr;
    setGuestSignalMask(restore.mask, frame.user.mask);
    return true;
}
uint32_t Cpu::threadPortRefs(uint32_t port, bool &dead) {
    auto terminated = process_.deadThreadPorts.find(port);
    dead = terminated != process_.deadThreadPorts.end();
    if (dead) return terminated->second;
    auto *thread = threadForPort(port);
    return thread ? thread->threadPortRefs_ : 0;
}
int Cpu::openThreadSendWatch(uint32_t port) {
    if (is_task_special_port(port)) return thread_open_send_watch(port);
    bool dead = false;
    if (threadPortRefs(port, dead) || port == MACH_PORT_DEAD)
        return ipc_attach_external_send_watch(port, dead || port == MACH_PORT_DEAD);
    guest_errno = darwin_errno(ENOENT);
    return -1;
}
int Cpu::modifyThreadPort(uint32_t port, uint32_t right, int32_t delta) {
    if (is_task_special_port(port)) return thread_modify_send_refs(port, right, delta);
    auto *thread = threadForPort(port);
    auto dead = process_.deadThreadPorts.find(port);
    const bool terminated = dead != process_.deadThreadPorts.end();
    if (!terminated && (!thread || !thread->threadPortRefs_)) return KERN_INVALID_NAME;
    if (right != (terminated ? MACH_PORT_RIGHT_DEAD_NAME : MACH_PORT_RIGHT_SEND)) return KERN_INVALID_RIGHT;
    uint32_t &references = terminated ? dead->second : thread->threadPortRefs_;
    const int64_t count = int64_t(references) + delta;
    if (count < 0) return KERN_INVALID_VALUE;
    if (count > UINT32_MAX) return KERN_UREFS_OVERFLOW;
    references = uint32_t(count);
    if (!references) {
        if (terminated) process_.deadThreadPorts.erase(dead);
        ipc_external_send_event(port, SendRightEvent::deleted);
    }
    return KERN_SUCCESS;
}
uint64_t Cpu::allocate(size_t size, bool clear) {
    size = std::max(size, size_t{1});
    const int cls = Process::HeapSlab::classIndex(size);
    if (cls >= 0) {
        auto &slab = process_.heapSlab;
        const uint32_t slotSize = Process::HeapSlab::classSize(cls);
        {
            std::lock_guard lock(slab.mutex);
            if (void *node = slab.freeLists[cls]) {
                slab.freeLists[cls] = *reinterpret_cast<void **>(node);
                if (clear) std::memset(node, 0, slotSize);
                slab.accountAllocation(slotSize);
                return reinterpret_cast<uintptr_t>(node);
            }
            if (auto *chunk = slab.active[cls]; chunk && chunk->bumped + slotSize <= chunk->size) {
                uint64_t addr = chunk->base + chunk->bumped;
                chunk->bumped += slotSize;
                slab.accountAllocation(slotSize);
                // Fresh mmap pages are already zero-initialized by the kernel.
                return addr;
            }
        }
        // Need a new slab chunk; growing process_.memory requires exclusive lease.
        if (sharedLease_) return uint64_t(trySharedRetry);
        void *mapped = ::mmap(nullptr, Process::HeapSlab::chunkSize, PROT_READ | PROT_WRITE,
                              MAP_PRIVATE | MAP_ANONYMOUS, -1, 0);
        if (mapped == MAP_FAILED) return 0;
        auto base = reinterpret_cast<uintptr_t>(mapped);
        try {
            addRegion(base, Process::HeapSlab::chunkSize, Read | Write);
        } catch (...) {
            ::munmap(mapped, Process::HeapSlab::chunkSize);
            throw;
        }
        auto chunk = std::make_unique<Process::HeapSlab::Chunk>();
        chunk->base = base;
        chunk->size = Process::HeapSlab::chunkSize;
        chunk->slotSize = slotSize;
        chunk->bumped = slotSize;
        auto *raw = chunk.get();
        {
            std::lock_guard lock(slab.mutex);
            slab.chunks.push_back(std::move(chunk));
            slab.active[cls] = raw;
            auto pos = std::lower_bound(slab.byBase.begin(), slab.byBase.end(), base,
                [](const std::pair<uint64_t, Process::HeapSlab::Chunk *> &a, uint64_t b) {
                    return a.first < b;
                });
            slab.byBase.emplace(pos, base, raw);
            slab.accountAllocation(slotSize);
        }
        return base;
    }
    if (sharedLease_) return uint64_t(trySharedRetry);
    return trackAllocation(clear ? std::calloc(1, size) : std::malloc(size), size);
}
uint64_t Cpu::trackAllocation(void *pointer, size_t size) {
    auto memory = std::unique_ptr<void, decltype(&std::free)>(pointer, std::free);
    if (!memory)
        return 0;
    auto address = reinterpret_cast<uintptr_t>(memory.get());
    auto &allocations = process_.allocations;
    auto entry = allocations.emplace(address, size);
    try {
        addRegion(address, size, Read | Write);
    } catch (...) {
        allocations.erase(entry.first);
        throw;
    }
    {
        auto &slab = process_.heapSlab;
        std::lock_guard lock(slab.mutex);
        slab.accountAllocation(size, true);
    }
    memory.release();
    return address;
}
uint64_t Cpu::registerTls(const void *source, size_t size, size_t alignment,
                          std::vector<uint64_t> initializers) {
    const auto *bytes = static_cast<const uint8_t *>(source);
    process_.tlsTemplates.push_back({{bytes, bytes + size}, alignment, std::move(initializers)});
    return process_.tlsTemplates.size();
}
uint64_t Cpu::tlsAddress(uint64_t descriptor) {
    uint64_t values[2];
    read(descriptor + sizeof(uint64_t), values, sizeof(values));
    auto [key, offset] = values;
    const auto &templates = process_.tlsTemplates;
    if (!key || key > templates.size() || offset >= templates[key - 1].bytes.size())
        throw Error("arm64_tls", "invalid ARM64 thread-local descriptor", "program");
    const auto &entry = templates[key - 1];
    if (tlsBlocks_.size() < key) tlsBlocks_.resize(key);
    auto &address = tlsBlocks_[key - 1];
    if (!address) {
        void *storage = nullptr;
        if (posix_memalign(&storage, entry.alignment, entry.bytes.size()))
            throw Error("arm64_tls", "cannot allocate ARM64 thread-local storage", "host");
        address = trackAllocation(storage, entry.bytes.size());
        write(address, entry.bytes.data(), entry.bytes.size());
        const auto initializers = entry.initializers;
        for (uint64_t fn : initializers) {
            if (fn) call(fn, {});
        }
    }
    return address + offset;
}
void Cpu::release(uint64_t address) {
    if (!address)
        return;
    {
        auto &slab = process_.heapSlab;
        std::lock_guard lock(slab.mutex);
        if (auto *chunk = slab.findChunkLocked(address)) {
            const uint64_t offset = address - chunk->base;
            if (offset < chunk->bumped && (offset % chunk->slotSize) == 0) {
                const int cls = Process::HeapSlab::classIndex(chunk->slotSize);
                void *node = reinterpret_cast<void *>(address);
                *reinterpret_cast<void **>(node) = slab.freeLists[cls];
                slab.freeLists[cls] = node;
                slab.accountFree(chunk->slotSize);
                return;
            }
            throw Error("arm64_allocation", "free of misaligned ARM64 slab address", "program");
        }
    }
    if (sharedLease_) {
        state_.x[0] = uint64_t(trySharedRetry);
        return;
    }
    auto allocation = process_.allocations.find(address);
    if (allocation == process_.allocations.end()) {
        auto *pointer = reinterpret_cast<void *>(address);
        if (const size_t size = guest_arm64_purgeable_size(pointer)) {
            guest_arm64_purgeable_free(pointer);
            invalidateTranslations(address, size);
            return;
        }
        throw Error("arm64_allocation", "free of an unallocated ARM64 address", "program");
    }
    removeRegion(address);
    {
        auto &slab = process_.heapSlab;
        std::lock_guard lock(slab.mutex);
        slab.accountFree(allocation->second, true);
    }
    process_.allocations.erase(allocation);
    std::free(reinterpret_cast<void *>(address));
}
uint64_t Cpu::resize(uint64_t address, size_t size) {
    const auto capacity = guest_good_size(size);
    if (!address)
        return allocate(capacity);
    size_t originalSize = 0;
    {
        auto &slab = process_.heapSlab;
        std::lock_guard lock(slab.mutex);
        if (auto *chunk = slab.findChunkLocked(address))
            originalSize = chunk->slotSize;
    }
    if (!originalSize) {
        const auto &allocations = process_.allocations;
        auto original = allocations.find(address);
        if (original == allocations.end()) {
            auto *pointer = reinterpret_cast<void *>(address);
            if (const size_t priorSize = guest_arm64_purgeable_size(pointer)) {
                auto *replacement = guest_arm64_purgeable_resize(pointer, size);
                if (replacement) invalidateTranslations(address, priorSize);
                return reinterpret_cast<uintptr_t>(replacement);
            }
            throw Error("arm64_allocation", "realloc of an unallocated ARM64 address", "program");
        }
        originalSize = original->second;
    }
    if (capacity <= originalSize && (originalSize <= Process::HeapSlab::maxSmall || capacity == originalSize))
        return address;
    auto copied = std::min(size, originalSize);
    auto replacement = allocate(capacity);
    if (replacement) {
        write(replacement, reinterpret_cast<const void *>(address), copied);
        release(address);
    }
    return replacement;
}
// CGL and other Darwin types are real host pointers. The guest must never hold
// one, so each host value is interned and the guest only ever sees the token.
// Re-interning the same host pointer returns the same token, which keeps
// pointer identity (CGLGetCurrentContext == CGLCreateContext output) intact.
uint64_t Cpu::internHostHandle(uintptr_t value) {
    if (!value)
        return 0;
    auto existing = process_.hostHandleTokens.find(value);
    if (existing != process_.hostHandleTokens.end())
        return existing->second;
    const uint64_t token = process_.nextHostHandle++;
    process_.hostHandles.emplace(token, value);
    process_.hostHandleTokens.emplace(value, token);
    return token;
}
uintptr_t Cpu::resolveHostHandle(uint64_t token) const {
    if (!token)
        return 0;
    auto item = process_.hostHandles.find(token);
    return item == process_.hostHandles.end() ? 0 : item->second;
}
void Cpu::releaseHostHandle(uint64_t token) {
    auto item = process_.hostHandles.find(token);
    if (item == process_.hostHandles.end())
        return;
    process_.hostHandleTokens.erase(item->second);
    process_.hostHandles.erase(item);
}
uint64_t Cpu::errorAddress() {
    if (!errno_) {
        errno_ = allocate(sizeof(int), true);
        if (!errno_)
            throw Error("arm64_allocation", "unable to allocate the ARM64 errno value", "host");
    }
    return errno_;
}
uint64_t Cpu::threadPointer() {
    if (!threadPointer_) {
        uint64_t error = errorAddress();
        uint64_t thread = allocate(sizeof(mine_pthread), true);
        if (!thread)
            throw Error("arm64_allocation", "unable to allocate the ARM64 thread-specific data table", "host");
        threadPointer_ = thread + mine_pthread_tsd_offset;
        const uint64_t initialSlots[] = {thread, error, 0, threadPort_};
        const uint64_t signature = 0x54485244;
        write(thread, &signature, sizeof(signature));
        write(threadPointer_, initialSlots, sizeof(initialSlots));
    }
    return threadPointer_;
}
uint64_t Cpu::internImageString(std::string_view value) {
    auto &imageStrings = process_.imageStrings;
    if (auto entry = imageStrings.find(value); entry != imageStrings.end())
        return entry->second;
    auto address = allocate(value.size() + 1, true);
    if (!address)
        throw Error("arm64_allocation", "unable to allocate an ARM64 image string", "host");
    write(address, value.data(), value.size());
    imageStrings.emplace(value, address);
    return address;
}
void Cpu::loaderError(std::string message) {
    loaderError_ = std::move(message);
}
uint64_t Cpu::takeLoaderError() {
    if (loaderError_.empty()) return 0;
    auto address = allocate(loaderError_.size() + 1);
    if (!address) return 0;
    write(address, loaderError_.c_str(), loaderError_.size() + 1);
    release(loaderErrorAddress_);
    loaderErrorAddress_ = address;
    loaderError_.clear();
    return address;
}
namespace {
constexpr uintptr_t translatedPageMask = 16383;
bool pageInterval(uintptr_t &address, size_t &size) {
    if (!size) return true;
    if (size > UINT64_MAX - address || address + size > UINT64_MAX - translatedPageMask)
        return false;
    uintptr_t end = (address + size + translatedPageMask) & ~translatedPageMask;
    address &= ~translatedPageMask;
    size = end - address;
    return true;
}
void setError(Cpu &cpu, int native) {
    int value = darwin_errno(native);
    cpu.write(cpu.errorAddress(), &value, sizeof(value));
}
template<class Operation> auto withDarwinErrno(Cpu &cpu, Operation operation) {
    struct RestoreErrno {
        int saved;
        ~RestoreErrno() { guest_errno = saved; }
    } restore{std::exchange(guest_errno, 0)};
    auto result = operation();
    if (const int error = guest_errno)
        cpu.write(cpu.errorAddress(), &error, sizeof(error));
    return result;
}
// Scalar arguments already have Darwin's declared widths. Pointer arguments
// are translated by the caller before reaching the shared process adapter.
template<class... Args>
int processCall(Cpu &cpu, const char *symbol, Args... args) {
    const auto function = reinterpret_cast<int (*)(Args...)>(process_symbol(symbol));
    return withDarwinErrno(cpu, [&] { return function(args...); });
}

mine_stdio_file *streamPointer(Cpu &cpu, uint64_t address) {
    return address ? static_cast<mine_stdio_file *>(cpu.writable(address, sizeof(mine_stdio_file)))
                   : nullptr;
}
void ioResult(Cpu &cpu, State &state, ssize_t result) {
    if (result < 0)
        setError(cpu, errno);
    state.x[0] = result;
}
std::wstring_view wideString(Cpu &cpu, uint64_t address) {
    if (address % alignof(wchar_t))
        throw Error("arm64_data_address", "unaligned wide string", "program");
    wchar_t c;
    size_t length = 0;
    do {
        cpu.read(address + length, &c, sizeof(c));
        length += sizeof(c);
    } while (c);
    return {static_cast<const wchar_t *>(cpu.readable(address, length)), length / sizeof(c) - 1};
}
template<class Character, class Parse>
void parseNumber(Cpu &cpu, State &state, const Character *text, Parse parse) {
    Character *end = const_cast<Character *>(text);
    if (state.x[1]) cpu.writable(state.x[1], sizeof(uint64_t));
    errno = 0;
    const uint64_t result = parse(&end);
    const int error = errno;
    if (state.x[1]) {
        const uint64_t address = reinterpret_cast<uintptr_t>(end);
        cpu.write(state.x[1], &address, sizeof(address));
    }
    if (error) setError(cpu, error);
    state.x[0] = result;
}
} // namespace
uint64_t Cpu::openConverter(uint64_t to, uint64_t from) {
    auto target = cString(to), source = cString(from);
    if (target.find('/') != target.npos || source.find('/') != source.npos || !process_.nextConverter) {
        setError(*this, EINVAL);
        return UINT64_MAX;
    }
    auto converter = ::iconv_open(target.empty() ? "UTF-8" : target.data(), source.empty() ? "UTF-8" : source.data());
    if (converter == reinterpret_cast<iconv_t>(-1)) {
        setError(*this, errno);
        return UINT64_MAX;
    }
    const auto id = process_.nextConverter++;
    try {
        process_.converters.emplace(id, converter);
    } catch (...) {
        ::iconv_close(converter);
        setError(*this, ENOMEM);
        return UINT64_MAX;
    }
    return id;
}
uint64_t Cpu::convert(uint64_t id, uint64_t input, uint64_t left, uint64_t output, uint64_t space) {
    auto converter = process_.converters.find(id);
    if (converter == process_.converters.end()) { setError(*this, EBADF); return UINT64_MAX; }
    try {
        // Darwin and the host use 64-bit slots, but all pointed-to guest
        // buffers are validated before calling the host converter.
        uint64_t in = input ? load(input, 8) : 0, out = output ? load(output, 8) : 0;
        if ((in && (!left || !out)) || (out && !space)) { setError(*this, EINVAL); return UINT64_MAX; }
        uint64_t remaining = in ? load(left, 8) : 0, capacity = out ? load(space, 8) : 0;
        if (in) { writable(input, 8); writable(left, 8); }
        if (out) { writable(output, 8); writable(space, 8); }
        char *source = in ? (remaining ? const_cast<char *>(static_cast<const char *>(readable(in, remaining)))
                                      : reinterpret_cast<char *>(in)) : nullptr;
        char *target = out ? (capacity ? static_cast<char *>(writable(out, capacity))
                                       : reinterpret_cast<char *>(out)) : nullptr;
        size_t result = ::iconv(converter->second, in ? &source : nullptr, in ? &remaining : nullptr,
                                out ? &target : nullptr, out ? &capacity : nullptr);
        int error = result == size_t(-1) ? errno : 0;
        if (in) { store(input, 8, uintptr_t(source)); store(left, 8, remaining); }
        if (out) { store(output, 8, uintptr_t(target)); store(space, 8, capacity); }
        if (error) setError(*this, error);
        return result;
    } catch (const Error &error) {
        if (error.code != "arm64_data_address") throw;
        setError(*this, EFAULT);
        return UINT64_MAX;
    }
}
int Cpu::closeConverter(uint64_t id) {
    auto converter = process_.converters.find(id);
    if (converter == process_.converters.end()) { setError(*this, EBADF); return -1; }
    ::iconv_close(converter->second);
    process_.converters.erase(converter);
    return 0;
}
int Cpu::openFile(int directory, uint64_t address, int flags, unsigned mode) {
    int native = native_open_flags(flags);
    if (native < 0) { errno = EINVAL; return -1; }
    std::string_view text;
    try {
        text = cString(address);
    } catch (const Error &error) {
        if (error.code != "arm64_data_address") throw;
        errno = EFAULT;
        return -1;
    }
    int fd = directory == -2 ? AT_FDCWD : directory; // Darwin AT_FDCWD.
    NamespacePath path(text.data(), fd, !(native & O_NOFOLLOW) && !((native & O_CREAT) && (native & O_EXCL)));
    if (path.error()) { errno = path.error(); return -1; }
    const int descriptor = ::openat(fd, path.get(), native, mode);
    if (descriptor < 0 || !(flags & 0x30)) return descriptor;
    auto takeLock = [&] { return native_open_lock(descriptor, flags); };
    return loaderDepth || (flags & 4) ? takeLock() : withoutExecutionLock(takeLock);
}
int Cpu::createPipe(uint64_t output) {
    int descriptors[2];
    auto *out = writable(output, sizeof(descriptors));
    if (::pipe(descriptors))
        return -1;
    std::memcpy(out, descriptors, sizeof(descriptors));
    return 0;
}
int64_t Cpu::transferDescriptor(int fd, uint64_t address, size_t length, bool reading, bool cancellable) {
    const bool cancelPoint = cancellable && !loaderDepth && cancellationEnabled_;
    if (cancelPoint && cancellationRequested_) { errno = EINTR; return -1; }
    if (length > size_t(SSIZE_MAX)) { errno = EINVAL; return -1; }
    void *buffer = nullptr;
    if (length)
        buffer = reading ? writable(address, length) : const_cast<void *>(readable(address, length));
    auto perform = [&] {
        return reading ? ::read(fd, buffer, length) : ::write(fd, buffer, length);
    };
    if (!cancelPoint || !process_.threaded.load(std::memory_order_acquire))
        return loaderDepth ? perform() : withoutExecutionLock(perform);
    // Publish before dropping the execution lock. Only a pending cancellation
    // arms a timer, including when it arrives just before entering read/write.
    static thread_local const int setupError = prepare_thread_cancel_interrupt();
    DescriptorWait wait{setupError};
    descriptorWait_ = &wait;
    auto result = withoutExecutionLock(perform);
    int error = errno;
    descriptorWait_ = nullptr;
    if (wait.armed) timer_delete(wait.timer);
    errno = error;
    return result;
}
int Cpu::waitUlock(uint64_t address, uint64_t expected, uint32_t micros, unsigned width) {
    if (!address || (address & (width - 1))) return EINVAL;
    if (load(address, width) != (width == 4 ? uint32_t(expected) : expected))
        return 0;
    if (loaderDepth || !process_.threaded.load(std::memory_order_relaxed)) return EDEADLK;
    const auto matching = process_.ulockWaiters.find(address);
    if (matching != process_.ulockWaiters.end() && matching->second->width != width)
        return EDOM;
    UlockWaiter waiter{{}, width, false};
    auto entry = process_.ulockWaiters.emplace(address, &waiter);
    std::unique_lock lock(process_.execution, std::adopt_lock);
    auto notified = [&] { return waiter.notified; };
    bool success;
    if (micros)
        success = waiter.ready.wait_for(lock, std::chrono::microseconds(micros), notified);
    else {
        waiter.ready.wait(lock, notified);
        success = true;
    }
    lock.release(); // Return the caller's exclusive lock still held.
    process_.ulockWaiters.erase(entry);
    return success ? 0 : ETIMEDOUT;
}
int Cpu::wakeUlock(uint64_t address, unsigned width, bool all) {
    auto [it, end] = process_.ulockWaiters.equal_range(address);
    if (it == end) return ENOENT;
    if (it->second->width != width) return EDOM;
    for (; it != end; ++it) {
        auto &waiter = *it->second;
        if (waiter.notified) continue;
        waiter.notified = true;
        waiter.ready.notify_one();
        if (!all) return 0;
    }
    return 0;
}
namespace {
template<class T> const T *inputPointer(Cpu &cpu, uint64_t address) {
    return address ? static_cast<const T *>(cpu.readable(address, sizeof(T))) : nullptr;
}
template<class T> T *outputPointer(Cpu &cpu, uint64_t address) {
    return address ? static_cast<T *>(cpu.writable(address, sizeof(T))) : nullptr;
}
struct MetalDeviceInfoOutput {
    mine_metal_device_info value{};
    void *region = nullptr;
    uint32_t length = 0;

    MetalDeviceInfoOutput(Cpu &cpu, uint64_t address) {
        if (!address) return;
        cpu.read(address, &length, sizeof(length));
        if (!mine_metal_device_info_size_valid(length)) return;
        region = cpu.writable(address, length);
        value.struct_size = length;
    }
    mine_metal_device_info *get() { return region ? &value : nullptr; }
    void publish() const {
        if (region) std::memcpy(region, &value, length);
    }
};
std::optional<mine_metal_archive_request> metalArchiveRequest(Cpu &cpu,uint64_t address) {
    const auto *guest=inputPointer<mine_metal_archive_request>(cpu,address);
    if (!guest) return {};
    auto request=*guest;
    if (request.archives && request.count && request.count<=MINE_METAL_ARCHIVE_MAX_SOURCES)
        request.archives=static_cast<const mine_metal_handle *>(cpu.readable(
            reinterpret_cast<uintptr_t>(request.archives),size_t(request.count)*sizeof(mine_metal_handle)));
    return request;
}
void *conversionState(Cpu &cpu, uint64_t address) {
    // Both Darwin guest ABIs use an opaque 128-byte, 8-aligned mbstate_t.
    // The shared converter owns its encoding; never substitute Linux mbstate_t.
    if (address % 8)
        throw Error("arm64_data_address", "unaligned Darwin mbstate_t", "program");
    return address ? cpu.writable(address, 128) : nullptr;
}
// The Wayland bitmap contains physical pixels while the window ABI takes points.
size_t windowBitmapBytes(int32_t width, int32_t height, int32_t scale) {
    if (width <= 0 || height <= 0 || scale < 1 || scale > 8) return 0;
    const uint64_t pixelWidth = uint64_t(width) * scale;
    const uint64_t pixelHeight = uint64_t(height) * scale;
    if (pixelWidth > (INT32_MAX / sizeof(uint32_t)) / pixelHeight) return 0;
    return size_t(pixelWidth * pixelHeight) * sizeof(uint32_t);
}
template<class T> std::span<const T> layoutArray(Cpu &cpu, uint64_t address, uint64_t count) {
    if (!count) return {};
    if (address % alignof(T) || count > PTRDIFF_MAX / sizeof(T))
        throw Error("arm64_data_address", "invalid layout array");
    return {static_cast<const T *>(cpu.readable(address, count * sizeof(T))), size_t(count)};
}
double doubleArgument(const State &state, unsigned index) {
    return std::bit_cast<double>(state.v[index][0]);
}
float floatArgument(const State &state, unsigned index) {
    return std::bit_cast<float>(uint32_t(state.v[index][0]));
}
template<class T> T stackArgument(Cpu &cpu, const State &state, size_t offset) {
    T value;
    cpu.read(state.sp + offset, &value, sizeof(value));
    return value;
}
const char *optionalString(Cpu &cpu, uint64_t address) {
    return address ? cpu.cString(address).data() : nullptr;
}
// A typed handler body that consumes guest memory may fault on an unmapped or
// wrong-size range. Report EFAULT instead of aborting the process, but let
// translator faults through: those mean the ARM instruction stream is wrong.
template<class Operation> void marshal(Cpu &cpu, State &state, int64_t failure, Operation operation) {
    try {
        operation();
    } catch (const Error &error) {
        if (error.code != "arm64_data_address") throw;
        setError(cpu, EFAULT);
        state.x[0] = uint64_t(failure);
    } catch (const std::bad_alloc &) {
        setError(cpu, ENOMEM);
        state.x[0] = uint64_t(failure);
    }
}
template<class Record>
void deliverDisplayRecords(Cpu &cpu, const std::vector<Record> &records,
                           uint64_t visitor, uint64_t context) {
    if (records.empty()) return;
    const uint64_t storage = cpu.allocate(sizeof(Record));
    if (!storage) throw std::bad_alloc();
    struct Scratch {
        Cpu &cpu;
        uint64_t address;
        ~Scratch() { cpu.release(address); }
    } scratch{cpu, storage};
    const std::array<uint64_t, 2> arguments{storage, context};
    for (const auto &record : records) {
        cpu.write(storage, &record, sizeof(record));
        cpu.call(visitor, arguments);
    }
}
template<class Record>
void collectDisplayRecord(const Record *record, void *opaque) {
    static_cast<std::vector<Record> *>(opaque)->push_back(*record);
}
#include "wide_format.inc"
// pthread APIs return Darwin error numbers directly and leave errno alone.
template<class Operation> void pthreadStatus(State &state, Operation operation) {
    const int saved = errno;
    try {
        state.x[0] = uint64_t(operation());
    } catch (const Error &error) {
        if (error.code != "arm64_data_address") throw;
        state.x[0] = 14;
    } catch (const std::bad_alloc &) {
        state.x[0] = 12;
    }
    errno = saved;
}
bool validQos(uint32_t qos, int relative, bool allowUnspecified = false) {
    return (allowUnspecified && qos == QOS_CLASS_UNSPECIFIED && !relative) ||
        (relative >= QOS_MIN_RELATIVE_PRIORITY && relative <= 0 &&
         (qos == QOS_CLASS_BACKGROUND || qos == QOS_CLASS_UTILITY || qos == QOS_CLASS_DEFAULT ||
          qos == QOS_CLASS_USER_INITIATED || qos == QOS_CLASS_USER_INTERACTIVE));
}
template<class Operation> void withIO(Cpu &cpu, State &state, Operation operation) {
    try {
        ioResult(cpu, state, operation(int(state.x[0]), state.x[1], size_t(state.x[2])));
    } catch (const Error &error) {
        if (error.code != "arm64_data_address")
            throw;
        setError(cpu, EFAULT);
        state.x[0] = UINT64_MAX;
    }
}
template<class Operation> void socketCall(Cpu &cpu,State &s,Operation operation,uint64_t failure=UINT64_MAX) {
    try { s.x[0]=withDarwinErrno(cpu,operation); }
    catch(const Error &error) {
        if(error.code!="arm64_data_address")throw;
        setError(cpu,EFAULT);s.x[0]=failure;
    }
}
const SocketAddress *socketInput(Cpu &cpu,uint64_t address,uint32_t length) {
    // decode() rejects these invalid lengths before inspecting the address.
    if(!address||length<2||length>sizeof(SocketAddress))return reinterpret_cast<const SocketAddress *>(address);
    return static_cast<const SocketAddress *>(cpu.readable(address,length));
}
SocketAddress *socketOutput(Cpu &cpu,uint64_t address,const uint32_t *length) {
    if(!address||!length||!*length)return reinterpret_cast<SocketAddress *>(address);
    return static_cast<SocketAddress *>(cpu.writable(address,std::min<size_t>(*length,sizeof(SocketAddress))));
}
const void *socketReadBytes(Cpu &cpu,uint64_t address,size_t length) {
    return address&&length?cpu.readable(address,length):reinterpret_cast<const void *>(address);
}
void *socketWriteBytes(Cpu &cpu,uint64_t address,size_t length) {
    return address&&length?cpu.writable(address,length):reinterpret_cast<void *>(address);
}
// Keep short vector lists on the stack and snapshot descriptors before a
// blocking syscall. The kernel touches only the checked payload ranges.
class SocketVectors {
    std::array<iovec, 8> local_;
    std::vector<iovec> large_;
  public:
    int prepare(Cpu &cpu, uint64_t address, int count, bool reading, int countError) {
        if (count < 0) return EINVAL;
        if (count > IOV_MAX) return countError;
        if (count > int(local_.size())) {
            large_.resize(count);
            entries = large_.data();
        }
        if (count) cpu.read(address, entries, size_t(count) * sizeof(iovec));
        size_t total = 0;
        for (int i = 0; i < count; ++i) {
            auto &entry = entries[i];
            if (entry.iov_len > size_t(SSIZE_MAX) - total) return EINVAL;
            total += entry.iov_len;
            if (!entry.iov_len) { entry.iov_base = nullptr; continue; }
            const uintptr_t base = reinterpret_cast<uintptr_t>(entry.iov_base);
            if (reading) cpu.writable(base, entry.iov_len);
            else cpu.readable(base, entry.iov_len);
        }
        return 0;
    }
    iovec *entries = local_.data();
};
static_assert(sizeof(iovec) == 16 && offsetof(iovec, iov_len) == 8);
struct SocketGuestAllocations {
    Cpu &cpu;
    std::vector<uint64_t> allocations;
    ~SocketGuestAllocations(){for(auto p:allocations)cpu.release(p);}
    uint64_t copy(const void *source,size_t length) {
        const uint64_t address=cpu.allocate(length);
        if(!address)throw std::bad_alloc();
        try{allocations.push_back(address);}catch(...){cpu.release(address);throw;}
        if(length)cpu.write(address,source,length);
        return address;
    }
};
template<class Blocking> int socketResolve(Cpu &cpu,State &s,Blocking blocking) {
    const char *host=optionalString(cpu,s.x[0]),*service=optionalString(cpu,s.x[1]);
    SocketInfo hints{};
    // Only the four scalar hint fields are inputs. Guest ai_next/ai_addr and
    // ai_canonname values are never treated as native pointers or traversed.
    if(s.x[2])cpu.read(s.x[2],&hints,4*sizeof(int32_t));
    auto *out=outputPointer<uint64_t>(cpu,s.x[3]);
    if(out)*out=0;
    SocketInfo *raw=nullptr;
    const int result=blocking([&]{return guest_getaddrinfo(host,service,s.x[2]?&hints:nullptr,out?&raw:nullptr);});
    std::unique_ptr<SocketInfo,decltype(&guest_freeaddrinfo)> source(raw,guest_freeaddrinfo);
    if(result)return result;
    try {
        SocketGuestAllocations owned{cpu,{}};
        uint64_t first=0,previous=0;
        for(const SocketInfo *node=source.get();node;node=node->next) {
            SocketInfo value{node->flags,node->family,node->type,node->protocol,node->length,nullptr,nullptr,nullptr};
            const uint64_t address=owned.copy(&value,sizeof(value));
            if(node->addr)value.addr=reinterpret_cast<SocketAddress *>(owned.copy(node->addr,node->length));
            if(node->name)value.name=reinterpret_cast<char *>(owned.copy(node->name,std::strlen(node->name)+1));
            cpu.write(address,&value,sizeof(value));
            if(previous)cpu.write(previous+offsetof(SocketInfo,next),&address,sizeof(address));
            else first=address;
            previous=address;
        }
        cpu.write(s.x[3],&first,sizeof(first));
        owned.allocations.clear(); // freeaddrinfo in the guest now owns every block.
        return 0;
    }catch(const std::bad_alloc &){return 6;} // Darwin EAI_MEMORY
}

// Reads a Darwin guest string vector (NULL-terminated char * array) without
// trusting its length: every element must be a mapped, terminated string and
// the terminating NULL must be readable. The result points at guest memory that
// stays valid for the duration of the call; the host adapter copies it.
std::vector<const char *> readStringVector(Cpu &cpu, uint64_t address, bool required) {
    std::vector<const char *> values;
    if (!address) {
        if (required) throw Error("arm64_data_address", "missing ARM64 argument vector", "program");
        return values;
    }
    for (uint64_t slot = address;; slot += sizeof(uint64_t)) {
        uint64_t element = 0;
        cpu.read(slot, &element, sizeof(element));
        if (!element) break;
        values.push_back(cpu.cString(element).data());
        if (values.size() > 4096)
            throw Error("arm64_data_address", "ARM64 argument vector is not terminated", "program");
    }
    return values;
}
mine_task_process taskProcessArgument(const State &state) {
    // The 16-byte guest aggregate is passed in two AArch64 argument registers.
    return std::bit_cast<mine_task_process>(std::array{state.x[0], state.x[1]});
}
// Darwin NSTask launch reaches the shared posix_spawn adapter with an explicit
// argv/env/cwd/descriptor triple. Paths are guest strings copied into a local
// vector for the call; no host pointer, host errno or host descriptor table is
// exposed to the guest.
void launchTask(Cpu &cpu, State &s, bool service) {
    const auto *path = optionalString(cpu, s.x[0]);
    auto *child = outputPointer<mine_task_process>(cpu, s.x[5]);
    if (!path || !child) { s.x[0] = darwin_errno(EINVAL); return; }
    mine_task_process result{};
    int descriptors[3] = {-1, -1, -1};
    if (s.x[4]) cpu.read(s.x[4], descriptors, sizeof(descriptors));
    try {
        auto arguments = readStringVector(cpu, s.x[1], true);
        auto environment = readStringVector(cpu, s.x[2], false);
        arguments.push_back(nullptr);
        environment.push_back(nullptr);
        const auto *cwd = s.x[3] ? cpu.cString(s.x[3]).data() : nullptr;
        using Launch = int (*)(const char *, const char *const[], const char *const[],
                               const char *, const int32_t[], mine_task_process *);
        const auto launch = reinterpret_cast<Launch>(
            task_symbol(service ? "_mine_host_task_launch_service" : "_mine_host_task_launch"));
        if (!launch) { s.x[0] = darwin_errno(ENOTSUP); return; }
        const int error = launch(path, arguments.data(), environment.data(), cwd, descriptors, &result);
        if (!error) cpu.write(s.x[5], &result, sizeof(result));
        s.x[0] = error;
    } catch (const Error &error) {
        if (error.code != "arm64_data_address") throw;
        setError(cpu, EFAULT);
        s.x[0] = darwin_errno(EFAULT);
    } catch (const std::bad_alloc &) { s.x[0] = darwin_errno(ENOMEM); }
}

// HTTP request marshalling. The guest passes a mine_http_request whose pointer
// fields refer to ARM addresses; every one is copied into host-owned storage
// before the transport sees it. A streaming client is adapted to guest calls
// through Cpu::call, so the callback address is translated code, not a host
// function pointer.
struct ArmHttpTransfer {
    uintptr_t native = 0;
    bool active = false;
};
void closeArmHttpTransfer(void *value) {
    std::unique_ptr<ArmHttpTransfer> transfer(static_cast<ArmHttpTransfer *>(value));
    if (!transfer->native) return;
    using Destroy = void (*)(uintptr_t);
    if (const auto destroy = reinterpret_cast<Destroy>(http_symbol("_mine_host_http_destroy")))
        destroy(transfer->native);
}
} // namespace

void Cpu::performHttp(State &s, bool streaming) {
    Cpu &cpu = *this;
    const uint64_t handle = s.x[0];
    auto *request = inputPointer<mine_http_request>(cpu, s.x[1]);
    auto *response = outputPointer<mine_http_response>(cpu, s.x[2]);
    const auto *entry = cpu.findAsset(handle, closeArmHttpTransfer);
    if (!request || !response || !entry) { s.x[0] = -1000; return; }
    const auto owner = entry->owner;
    auto &transfer = *static_cast<ArmHttpTransfer *>(owner.get());
    if (transfer.active) { s.x[0] = -1000; return; }
    transfer.active = true;
    struct Activity {
        bool &active;
        ~Activity() { active = false; }
    } activity{transfer.active};
    const bool unlockForIO = !loaderDepth && cpu.process_.threaded.load(std::memory_order_acquire);
    using Perform = int (*)(uintptr_t, const mine_http_request *, mine_http_response *,
                            const mine_http_client *);
    using PerformPlain = int (*)(uintptr_t, const mine_http_request *, mine_http_response *);
    try {
        std::string url = request->url ? cpu.cString(reinterpret_cast<uint64_t>(request->url)).data() : "";
        std::string method =
            request->method ? cpu.cString(reinterpret_cast<uint64_t>(request->method)).data() : "";
        std::string ca = request->ca_file ? cpu.cString(reinterpret_cast<uint64_t>(request->ca_file)).data() : "";
        std::string proxy =
            request->proxy_host ? cpu.cString(reinterpret_cast<uint64_t>(request->proxy_host)).data() : "";
        std::vector<mine_http_header> headers;
        std::vector<std::string> headerNames, headerValues;
        if (request->header_count) {
            if (request->header_count > 4096) { s.x[0] = -1000; return; }
            auto *source = static_cast<const mine_http_header *>(
                cpu.readable(reinterpret_cast<uint64_t>(request->headers),
                             request->header_count * sizeof(mine_http_header)));
            for (size_t i = 0; i < request->header_count; ++i) {
                headerNames.emplace_back(source[i].name
                                             ? cpu.cString(reinterpret_cast<uint64_t>(source[i].name)).data()
                                             : "");
                headerValues.emplace_back(source[i].value
                                              ? cpu.cString(reinterpret_cast<uint64_t>(source[i].value)).data()
                                              : "");
            }
            headers.resize(request->header_count);
            for (size_t i = 0; i < request->header_count; ++i) {
                headers[i] = {headerNames[i].c_str(), headerValues[i].c_str()};
            }
        }
        const void *body = request->length && request->body
                               ? cpu.readable(reinterpret_cast<uint64_t>(request->body), request->length)
                               : nullptr;
        if (request->length && !body) { s.x[0] = -1000; return; }
        std::vector<unsigned char> bodySnapshot;
        if (unlockForIO && request->length) {
            const auto *bytes = static_cast<const unsigned char *>(body);
            bodySnapshot.assign(bytes, bytes + request->length);
            body = bodySnapshot.data();
        }
        mine_http_request native{};
        native.url = url.c_str();
        native.method = method.c_str();
        native.headers = headers.empty() ? nullptr : headers.data();
        native.header_count = headers.size();
        native.body = body;
        native.length = request->length;
        native.has_body = request->has_body;
        native.output_fd = request->output_fd;
        native.timeout = request->timeout;
        native.ca_file = ca.empty() ? nullptr : ca.c_str();
        native.proxy_host = proxy.empty() ? nullptr : proxy.c_str();
        native.proxy_port = request->proxy_port;
        native.proxy_kind = request->proxy_kind;
        mine_http_response result{};
        result.expected_length = -1;
        if (streaming) {
            struct Client {
                Cpu &cpu;
                uint64_t context;
                uint64_t headersEntry;
                uint64_t dataEntry;
                bool relock;
            } client{cpu, s.x[3], 0, 0, unlockForIO};
            if (s.x[3]) {
                const auto *source = inputPointer<mine_http_client>(cpu, s.x[3]);
                if (!source) { s.x[0] = -1000; return; }
                client.context = reinterpret_cast<uint64_t>(source->context);
                client.headersEntry = reinterpret_cast<uint64_t>(source->receive_headers);
                client.dataEntry = reinterpret_cast<uint64_t>(source->receive_data);
            }
            mine_http_client adapter{};
            adapter.context = &client;
            adapter.receive_headers = [](void *context, const mine_http_response *response) -> int {
                auto &state = *static_cast<Client *>(context);
                if (!state.headersEntry) return 1;
                // Publish the header block into guest memory for the callback.
                Cpu &cpu = state.cpu;
                if (!response->headers || !response->header_length) return 1;
                std::unique_lock lease(cpu.process_.execution, std::defer_lock);
                if (state.relock) lease.lock();
                const uint64_t bytes = cpu.allocate(response->header_length);
                if (!bytes) return 0;
                std::memcpy(cpu.writable(bytes, response->header_length), response->headers,
                            response->header_length);
                mine_http_response guest{};
                guest.status = response->status;
                guest.expected_length = response->expected_length;
                guest.headers = reinterpret_cast<const char *>(bytes);
                guest.header_length = response->header_length;
                const uint64_t record = cpu.allocate(sizeof(guest));
                if (!record) { cpu.release(bytes); return 0; }
                std::memcpy(cpu.writable(record, sizeof(guest)), &guest, sizeof(guest));
                const std::array<uint64_t, 2> arguments{state.context, record};
                const int keep = int(cpu.call(state.headersEntry, arguments));
                cpu.release(record);
                cpu.release(bytes);
                return keep;
            };
            adapter.receive_data = [](void *context, const void *bytes, size_t length) -> int {
                auto &state = *static_cast<Client *>(context);
                if (!state.dataEntry) return 1;
                Cpu &cpu = state.cpu;
                std::unique_lock lease(cpu.process_.execution, std::defer_lock);
                if (state.relock) lease.lock();
                const uint64_t block = length ? cpu.allocate(length) : 0;
                if (length && !block) return 0;
                if (length) std::memcpy(cpu.writable(block, length), bytes, length);
                const std::array<uint64_t, 3> arguments{state.context, block, length};
                const int keep = int(cpu.call(state.dataEntry, arguments));
                if (block) cpu.release(block);
                return keep;
            };
            const auto perform = reinterpret_cast<Perform>(
                http_symbol("_mine_host_http_perform_stream"));
            if (!perform) { s.x[0] = -1000; return; }
            // Blocking socket I/O must not keep another guest thread from
            // cancelling the task. Translated callbacks reenter with the
            // exclusive lease and keep their existing nested-call semantics.
            auto run = [&] { return perform(transfer.native, &native, &result, &adapter); };
            s.x[0] = int64_t(unlockForIO ? cpu.withoutExecutionLock(run) : run());
        } else {
            const auto perform = reinterpret_cast<PerformPlain>(
                http_symbol("_mine_host_http_perform"));
            if (!perform) { s.x[0] = -1000; return; }
            auto run = [&] { return perform(transfer.native, &native, &result); };
            s.x[0] = int64_t(unlockForIO ? cpu.withoutExecutionLock(run) : run());
        }
        // Like the native provider, each handle owns its borrowed response
        // bytes until the next request on it or until destruction.
        auto *retiredEntry = cpu.findAsset(handle, closeArmHttpTransfer);
        if (!retiredEntry) { s.x[0] = -999; return; }
        const std::string_view diagnostic = result.diagnostic ? result.diagnostic : "";
        const size_t dataSize = result.data ? result.length : 0;
        const size_t headerSize = result.headers ? result.header_length : 0;
        const size_t diagnosticSize = diagnostic.empty() ? 0 : diagnostic.size() + 1;
        if (headerSize > SIZE_MAX - dataSize || diagnosticSize > SIZE_MAX - dataSize - headerSize) {
            s.x[0] = -1;
            return;
        }
        const size_t size = dataSize + headerSize + diagnosticSize;
        const uint64_t block = size ? cpu.allocate(size) : 0;
        if (size && !block) { s.x[0] = -1; return; }
        cpu.release(retiredEntry->configuration);
        retiredEntry->configuration = block;
        mine_http_response retired{};
        retired.expected_length = result.expected_length;
        if (dataSize) {
            cpu.write(block, result.data, dataSize);
            retired.data = reinterpret_cast<const void *>(block);
            retired.length = dataSize;
        }
        if (headerSize) {
            const uint64_t headers = block + dataSize;
            cpu.write(headers, result.headers, headerSize);
            retired.headers = reinterpret_cast<const char *>(headers);
            retired.header_length = headerSize;
        }
        if (diagnosticSize) {
            const uint64_t message = block + dataSize + headerSize;
            cpu.write(message, diagnostic.data(), diagnosticSize);
            retired.diagnostic = reinterpret_cast<const char *>(message);
        }
        retired.status = result.status;
        cpu.write(s.x[2], &retired, sizeof(retired));
    } catch (const Error &error) {
        if (error.code != "arm64_data_address") throw;
        setError(cpu, EFAULT);
        s.x[0] = -1000;
    } catch (const std::bad_alloc &) { s.x[0] = -1; }
}

namespace {

template<class Operation> void withLoader(Cpu &cpu, State &state, uint64_t failure, Operation operation) {
    struct Scope {
        Scope() { ++loaderDepth; }
        ~Scope() { --loaderDepth; }
    } scope;
    try {
        state.x[0] = operation();
    } catch (const Error &error) {
        if (cpu.exited() || error.code.starts_with("arm64_")) throw;
        if (std::getenv("MINE_TRACE_DLOPEN"))
            std::fprintf(stderr, "mine: ARM64 loader %s: %s\n", error.code.c_str(), error.what());
        cpu.loaderError(error.what());
        state.x[0] = failure;
    } catch (const std::exception &error) {
        if (std::getenv("MINE_TRACE_DLOPEN"))
            std::fprintf(stderr, "mine: ARM64 loader: %s\n", error.what());
        cpu.loaderError(error.what());
        state.x[0] = failure;
    }
}
} // namespace
// Register only the pixel or packet payload as guest data. Its native owner
// retains the allocation until the matching frame or packet release.
void Cpu::mapVideoBuffers(VideoBuffers &buffers, uintptr_t owner, const std::array<const void *, 2> &data,
                          const std::array<size_t, 2> &sizes, unsigned access) {
    if (!data[0]) return;
    auto [entry, fresh] = buffers.try_emplace(owner);
    auto &addresses = entry->second;
    try {
        for (size_t i = 0; i < addresses.size(); ++i) {
            if (!data[i] || !sizes[i]) continue;
            const uintptr_t address = reinterpret_cast<uintptr_t>(data[i]);
            if (fresh) {
                addRegion(address, sizes[i], access);
                addresses[i] = address;
            } else {
                auto &range = process_.memory.at(addresses[i]);
                if (range.start != address || range.end - range.start != sizes[i])
                    throw Error("arm64_memory", "mapped media buffer changed while retained");
                range.access |= access;
            }
        }
    } catch (...) {
        if (fresh) unmapVideoBuffers(buffers, owner);
        throw;
    }
}
void Cpu::unmapVideoBuffers(VideoBuffers &buffers, uintptr_t owner) {
    auto entry = buffers.find(owner);
    if (entry == buffers.end()) return;
    for (auto address : entry->second)
        if (address) removeRegion(address);
    buffers.erase(entry);
}
void Cpu::mapMetalBuffer(uint64_t handle, uintptr_t address, uint64_t length) {
    auto [owner, added] = process_.metalMappingHandles.try_emplace(handle, address);
    if (!added) return;
    try {
        auto [entry, fresh] = process_.metalMappingReferences.try_emplace(address, 0);
        if (fresh) {
            try { addRegion(address, length, Read | Write); }
            catch (...) { process_.metalMappingReferences.erase(entry); throw; }
        }
        ++entry->second;
    } catch (...) {
        process_.metalMappingHandles.erase(owner);
        throw;
    }
}
void Cpu::unmapMetalBuffer(uint64_t handle) {
    auto owner = process_.metalMappingHandles.find(handle);
    if (owner == process_.metalMappingHandles.end()) return;
    auto entry = process_.metalMappingReferences.find(owner->second);
    if (!--entry->second) {
        removeRegion(entry->first);
        process_.metalMappingReferences.erase(entry);
    }
    process_.metalMappingHandles.erase(owner);
}
void Cpu::mapDecodePlanes(const mine_decode_image &image, bool writable) {
    const std::array<size_t, 2> sizes{
        size_t(image.strides[0]) * image.height,
        size_t(image.strides[1]) * ((size_t(image.height) + 1) / 2),
    };
    mapVideoBuffers(process_.decodePlanes, image.frame, {image.planes[0], image.planes[1]},
                    sizes, writable ? Read | Write : Read);
}
uint64_t Cpu::storeAsset(void *native, void (*close)(void *)) {
    if (!native) return 0;
    std::shared_ptr<void> owner(native, close);
    const uint64_t token = process_.nextHostHandle++;
    process_.assetSessions.emplace(token, AssetSession{std::move(owner), close});
    return token;
}
Cpu::AssetSession *Cpu::findAsset(uint64_t token, void (*close)(void *)) {
    auto entry = process_.assetSessions.find(token);
    return entry != process_.assetSessions.end() && entry->second.close == close ? &entry->second : nullptr;
}
void Cpu::closeAsset(uint64_t token, void (*close)(void *)) {
    if (auto *session = findAsset(token, close)) {
        release(session->configuration);
        release(session->packet);
        process_.assetSessions.erase(token);
    }
}
namespace {
template<class T> T gssRead(Cpu &cpu, uint64_t address) {
    T value;
    cpu.read(address, &value, sizeof(value));
    return value;
}

void gssBytes(Cpu &cpu, const void *data, size_t length) {
    if (length) cpu.readable(reinterpret_cast<uintptr_t>(data), length);
}

void gssCheck(Cpu &cpu, const mine_gss_buffer &buffer) {
    gssBytes(cpu, buffer.value, buffer.length);
}
void gssCheck(Cpu &cpu, const mine_gss_oid &oid) {
    gssBytes(cpu, oid.elements, oid.length);
}
void gssCheck(Cpu &cpu, const mine_gss_oid_set &set) {
    if (set.count > PTRDIFF_MAX / sizeof(mine_gss_oid))
        throw Error("arm64_data_address", "invalid GSS mechanism array size", "program");
    gssBytes(cpu, set.elements, set.count * sizeof(mine_gss_oid));
    for (size_t i = 0; i < set.count; ++i) gssCheck(cpu, set.elements[i]);
}
void gssCheck(Cpu &cpu, const mine_gss_bindings &bindings) {
    gssCheck(cpu, bindings.initiator_address);
    gssCheck(cpu, bindings.acceptor_address);
    gssCheck(cpu, bindings.application_data);
}
template<class T> const T *gssInput(Cpu &cpu, uint64_t address) {
    const auto *input = inputPointer<T>(cpu, address);
    if (input) gssCheck(cpu, *input);
    return input;
}

// The host bridge's output buffer belongs to the native Mach-O allocator.
// Give the ARM guest its own allocation and release the native owner.
struct GssOutput {
    mine_gss_buffer value{};
    ~GssOutput() { guest_free(value.value); }
    void copyTo(Cpu &cpu, uint64_t address) const {
        if (!address) return;
        mine_gss_buffer translated{};
        if (value.value) {
            const size_t length = value.length;
            const uint64_t bytes = length != SIZE_MAX ? cpu.allocate(length + 1, true) : 0;
            if (!bytes) throw std::bad_alloc();
            cpu.write(bytes, value.value, length);
            translated = {length, reinterpret_cast<void *>(bytes)};
        }
        cpu.write(address, &translated, sizeof(translated));
    }
};

enum class GssHandleKind { Name, Credential, Context };
struct GssHandle { void *native = nullptr; };

template<GssHandleKind Kind> uint32_t closeNativeGss(uint32_t *minor, void **handle,
                                                     mine_gss_buffer *token = nullptr) {
    if constexpr (Kind == GssHandleKind::Context) {
        static const auto close = reinterpret_cast<decltype(&mine_host_gss_delete_sec_context)>(
            gss_symbol("_mine_host_gss_delete_sec_context"));
        return close(minor, handle, token);
    } else {
        static const auto close = reinterpret_cast<decltype(&mine_host_gss_release_name)>(
            gss_symbol(Kind == GssHandleKind::Name ? "_mine_host_gss_release_name" :
                                                   "_mine_host_gss_release_cred"));
        return close(minor, handle);
    }
}
template<GssHandleKind Kind> void closeGssHandle(void *value) {
    const std::unique_ptr<GssHandle> handle(static_cast<GssHandle *>(value));
    if (handle->native) {
        uint32_t minor = 0;
        closeNativeGss<Kind>(&minor, &handle->native);
    }
}
template<class Function> void gssInvoke(Cpu &cpu, State &state, Function invoke) {
    const uint64_t address = state.x[0];
    state.x[0] = GSS_S_CALL_INACCESSIBLE_WRITE;
    if (!address) return;
    try {
        cpu.writable(address, sizeof(uint32_t));
    } catch (const Error &error) {
        if (error.code != "arm64_data_address") throw;
        return;
    }
    uint32_t minor = 0;
    try {
        state.x[0] = invoke(&minor);
    } catch (const Error &error) {
        if (error.code != "arm64_data_address") throw;
        state.x[0] = GSS_S_FAILURE;
        minor = EFAULT;
    } catch (const std::bad_alloc &) {
        state.x[0] = GSS_S_FAILURE;
        minor = ENOMEM;
    }
    cpu.write(address, &minor, sizeof(minor));
}

constexpr int ldapParameterError=-9,ldapNotSupported=-12;
struct LdapConnection { void *native=nullptr; };
using LdapUnbind=int (*)(void *,void **,void **);
LdapUnbind ldapUnbindFunction() {
    static const auto call=reinterpret_cast<LdapUnbind>(ldap_symbol("_mine_host_ldap_ldap_unbind_ext_s"));
    return call;
}
void closeLdapConnection(void *value) {
    const std::unique_ptr<LdapConnection> connection(static_cast<LdapConnection *>(value));
    if (connection->native && ldapUnbindFunction())
        ldapUnbindFunction()(connection->native,nullptr,nullptr);
}
bool ldapScalarOption(int option) {
    switch (option) {
    case 0x0002: // LDAP_OPT_DEREF
    case 0x0003: // LDAP_OPT_SIZELIMIT
    case 0x0004: // LDAP_OPT_TIMELIMIT
    case 0x0011: // LDAP_OPT_PROTOCOL_VERSION
        return true;
    default:
        return false;
    }
}

template<class Function> Function jscFunction(const char *name) {
    const auto native = javascriptcore_symbol(std::string("_mine_host_jsc_") + name);
    if (!native)
        throw Error("javascriptcore_provider", std::string("GTK JavaScriptCore lacks ") + name);
    return reinterpret_cast<Function>(native);
}

struct JscString {
    void *native = nullptr;
    size_t references = 1;
};
void closeJscString(void *value) {
    const std::unique_ptr<JscString> string(static_cast<JscString *>(value));
    if (!string->native) return;
    static const auto release = jscFunction<void (*)(void *)>("JSStringRelease");
    release(string->native);
}

struct JscValues {
    void *owner = nullptr;
    std::unordered_map<const void *, uint64_t> tokens;
    std::unordered_map<uint64_t, const void *> values;
    std::unordered_map<const void *, size_t> pins;
    std::unordered_map<const void *, uint64_t> nameCallbacks;
    std::unordered_map<const void *, uint64_t> functionCallbacks;

    ~JscValues() {
        if (!owner) return;
        static const auto unprotect = jscFunction<void (*)(void *, const void *)>("JSValueUnprotect");
        static const auto release = jscFunction<void (*)(void *)>("JSGlobalContextRelease");
        for (const auto &[value, count] : pins)
            for (size_t i = 0; i < count; ++i) unprotect(owner, value);
        for (const auto &[_, value] : values) unprotect(owner, value);
        release(owner);
    }
};
struct JscContext {
    void *native = nullptr;
    size_t references = 1;
    uint64_t groupToken = 0;
    std::shared_ptr<JscValues> handles;

    const void *lookup(uint64_t token) const {
        auto found = handles->values.find(token);
        return found == handles->values.end() ? nullptr : found->second;
    }
    uint64_t remember(const void *value, uint64_t &nextToken) {
        if (!value) return 0;
        static const auto protect = jscFunction<void (*)(void *, const void *)>("JSValueProtect");
        static const auto retain = jscFunction<void *(*)(void *)>("JSGlobalContextRetain");
        auto &tokens = handles->tokens;
        auto [found, inserted] = tokens.try_emplace(value, nextToken);
        if (!inserted) return found->second;
        try {
            handles->values.emplace(nextToken, value);
        } catch (...) {
            tokens.erase(found);
            throw;
        }
        // The engine cannot discover opaque references on an ARM guest stack.
        // A retained context in the group owns these roots for the group's lifetime.
        if (!handles->owner) handles->owner = retain(native);
        protect(handles->owner, value);
        return nextToken++;
    }
};
struct JscGroup {
    void *native = nullptr;
    size_t references = 1;
    size_t contexts = 0;
    std::shared_ptr<JscValues> handles = std::make_shared<JscValues>();
};

// The engine may release buffers on its own thread. Run guest code only on
// the translated CPU when it returns from a JavaScriptCore call.
void jscFinalizeBytes(void *, void *value) noexcept {
    std::unique_ptr<JscFinalizerJob> job(static_cast<JscFinalizerJob *>(value));
    if (auto queue = job->queue.lock()) {
        std::lock_guard lock(queue->lock);
        job->next = queue->pending;
        queue->pending = job.release();
    }
}
void closeJscGroup(void *pointer) {
    std::unique_ptr<JscGroup> group(static_cast<JscGroup *>(pointer));
    if (group->native) {
        static const auto release = jscFunction<void (*)(void *)>("JSContextGroupRelease");
        release(group->native);
    }
}

using JscGetNames = void (*)(void *, const void *, void *);
struct JscClassDefinition {
    int version;
    unsigned attributes;
    const char *name;
    void *parent, *staticValues, *staticFunctions;
    void *initialize, *finalize, *hasProperty, *getProperty, *setProperty, *deleteProperty;
    JscGetNames getPropertyNames;
    void *callAsFunction, *callAsConstructor, *hasInstance, *convertToType;
};
static_assert(sizeof(JscClassDefinition) == 128);
struct JscClass {
    void *native = nullptr;
    uint64_t getNames = 0;
    size_t references = 1;
};
void closeJscClass(void *pointer) {
    std::unique_ptr<JscClass> definition(static_cast<JscClass *>(pointer));
    if (definition->native) {
        static const auto release = jscFunction<void (*)(void *)>("JSClassRelease");
        release(definition->native);
    }
}

struct JscCallbackFrame;
thread_local JscCallbackFrame *activeJscCallback;
struct JscCallbackFrame {
    Cpu &cpu;
    JscContext &context;
    uint64_t contextToken;
    uint64_t &nextToken;
    JscCallbackFrame *previous = std::exchange(activeJscCallback, this);
    void *accumulator = nullptr;
    uint64_t accumulatorToken = 0;
    std::exception_ptr failure;

    JscCallbackFrame(Cpu &cpu, JscContext &context, uint64_t token, uint64_t &next)
        : cpu(cpu), context(context), contextToken(token), nextToken(next) {}
    ~JscCallbackFrame() { activeJscCallback = previous; }
    void check() { if (failure) std::rethrow_exception(failure); }
};

void jscCollectNames(void *context, const void *object, void *accumulator) noexcept {
    auto *frame = activeJscCallback;
    if (!frame || frame->failure || context != frame->context.native) return;
    const auto &callbacks = frame->context.handles->nameCallbacks;
    const auto callback = callbacks.find(object);
    if (callback == callbacks.end() || frame->accumulator) return;
    try {
        frame->accumulator = accumulator;
        frame->accumulatorToken = frame->nextToken++;
        const uint64_t arguments[] = {
            frame->contextToken, frame->context.remember(object, frame->nextToken), frame->accumulatorToken
        };
        frame->cpu.call(callback->second, arguments);
    } catch (...) {
        frame->failure = std::current_exception();
    }
    frame->accumulator = nullptr;
    frame->accumulatorToken = 0;
}

using JscFunctionCallback = const void *(*)(void *, const void *, const void *, size_t,
                                           const void *const *, const void **);
const void *jscCallGuestFunction(void *context, const void *function, const void *receiver,
                                size_t count, const void *const *values, const void **error) noexcept {
    auto *frame = activeJscCallback;
    if (!frame || frame->failure || context != frame->context.native) return nullptr;
    const auto &callbacks = frame->context.handles->functionCallbacks;
    const auto entry = callbacks.find(function);
    if (entry == callbacks.end()) return nullptr;
    const auto callback = entry->second;
    try {
        if (count >= PTRDIFF_MAX / sizeof(uint64_t)) throw std::bad_alloc();
        std::vector<uint64_t> tokens(count + 1);
        for (size_t i = 0; i < count; ++i)
            tokens[i] = frame->context.remember(values[i], frame->nextToken);
        const auto storage = frame->cpu.allocate(tokens.size() * sizeof(uint64_t));
        if (!storage) throw std::bad_alloc();
        struct GuestArguments {
            Cpu &cpu;
            uint64_t address;
            ~GuestArguments() { cpu.release(address); }
        } arguments{frame->cpu, storage};
        frame->cpu.write(storage, tokens.data(), tokens.size() * sizeof(uint64_t));
        const auto exception = storage + count * sizeof(uint64_t);
        const uint64_t args[] = {
            frame->contextToken, frame->context.remember(function, frame->nextToken),
            frame->context.remember(receiver, frame->nextToken), count, count ? storage : 0, exception,
        };
        const auto result = frame->cpu.call(callback, args);
        if (error) {
            uint64_t token = 0;
            frame->cpu.read(exception, &token, sizeof(token));
            *error = frame->context.lookup(token);
        }
        return frame->context.lookup(result);
    } catch (...) {
        frame->failure = std::current_exception();
        return nullptr;
    }
}

struct JscNames {
    void *native = nullptr;
    std::unordered_map<size_t, uint64_t> ownedTokens;
};
void closeJscNames(void *pointer) {
    std::unique_ptr<JscNames> names(static_cast<JscNames *>(pointer));
    if (names->native) {
        static const auto release = jscFunction<void (*)(void *)>("JSPropertyNameArrayRelease");
        release(names->native);
    }
}

// Convert a contiguous ARM argument array into native opaque value handles.
class JscArguments {
    std::array<const void *, 8> small_;
    std::vector<const void *> spill_;
    size_t size_ = 0;

public:
    bool read(Cpu &cpu, const JscContext &context, size_t count, uint64_t address) {
        if (count > PTRDIFF_MAX / sizeof(uint64_t)) return false;
        if (!count) return true;
        const auto *bytes = static_cast<const uint8_t *>(
            cpu.readable(address, count * sizeof(uint64_t)));
        size_ = count;
        if (count > small_.size()) spill_.resize(count);
        auto *values = spill_.empty() ? small_.data() : spill_.data();
        for (size_t i = 0; i < count; ++i) {
            uint64_t token;
            std::memcpy(&token, bytes + i * sizeof(token), sizeof(token));
            values[i] = context.lookup(token);
            if (!values[i]) return false;
        }
        return true;
    }

    size_t size() const { return size_; }
    const void *const *data() const {
        if (!size_) return nullptr;
        return spill_.empty() ? small_.data() : spill_.data();
    }
};

uint64_t jscPropertyResult(JscContext &context, const void *value, uint64_t &nextToken) {
    return context.remember(value, nextToken);
}

uint64_t jscPropertyResult(JscContext &, bool value, uint64_t &) {
    return value;
}

void closeJscContext(void *value) {
    const std::unique_ptr<JscContext> context(static_cast<JscContext *>(value));
    if (!context->native) return;
    static const auto release = jscFunction<void (*)(void *)>("JSGlobalContextRelease");
    release(context->native);
}

// Asset reader data returned through guest free() belongs to the x86 guest
// allocator. Copy once into a translated allocation and release that owner.
uint64_t copyMediaBytes(Cpu &cpu, const void *data, size_t bytes) {
    if (!bytes) return 0;
    if (!data) throw Error("arm64_data_address", "missing media buffer");
    uint64_t block = cpu.allocate(bytes);
    if (!block) throw std::bad_alloc();
    std::memcpy(reinterpret_cast<void *>(block), data, bytes);
    return block;
}
struct MediaBytes {
    void *value;
    ~MediaBytes() { guest_free(value); }
};

template<class Storage>
void openAssetReaderTable(Cpu &cpu,State &s,const char *symbol,bool includeHDR) {
    marshal(cpu,s,MINE_READER_INVALID,[&] {
        using Open = int32_t (*)(int32_t,int32_t,Storage **,mine_reader_sample_table *,mine_hdr10_metadata *);
        auto open=reinterpret_cast<Open>(asset_reader_symbol(symbol));
        auto *storage=outputPointer<uint64_t>(cpu,s.x[2]);
        auto *info=outputPointer<mine_reader_sample_table>(cpu,s.x[3]);
        auto *hdr=includeHDR ? outputPointer<mine_hdr10_metadata>(cpu,s.x[4]) : nullptr;
        if (!open || !storage || !info) { s.x[0]=MINE_READER_INVALID;return; }
        *storage=0;
        Storage *source=nullptr;
        mine_reader_sample_table native{};
        int result=open(int32_t(s.x[0]),int32_t(s.x[1]),&source,&native,hdr);
        MediaBytes owner{source};
        if (!result) {
            const size_t offset=size_t(native.count)*sizeof(mine_reader_sample);
            *storage=copyMediaBytes(cpu,source,offset+native.configuration_length);
            native.configuration=native.configuration_length ? reinterpret_cast<const uint8_t *>(*storage+offset) : nullptr;
        }
        *info=native;
        s.x[0]=result;
    });
}

template<class Plane>
std::array<Plane, 3> outputPlanes(Cpu &cpu, uint64_t address) {
    std::array<Plane, 3> planes{};
    cpu.read(address, planes.data(), sizeof(planes));
    for (auto &plane : planes)
        if (plane.data && plane.capacity) cpu.writable(reinterpret_cast<uintptr_t>(plane.data), plane.capacity);
    return planes;
}
}
void Cpu::XarCloser::operator()(const void *archive) const {
    static const auto close = reinterpret_cast<decltype(&xar_close)>(xar_symbol("_mine_host_xar_close"));
    int result = close(static_cast<xar_t>(archive));
    if (status) *status = result;
}
uint64_t Cpu::xarEntry(const void *native, uint64_t archive, bool subdoc) {
    if (!native) return 0;
    for (auto &[id, entry] : process_.xarEntries)
        if (entry.native == native && entry.archive == archive && entry.subdoc == subdoc) return id;
    uint64_t id = process_.nextHostHandle++;
    process_.xarEntries.emplace(id, XarEntry{native, archive, subdoc});
    return id;
}
Cpu::XarEntry *Cpu::findXarEntry(uint64_t token, bool subdoc) {
    auto it = process_.xarEntries.find(token);
    return it == process_.xarEntries.end() || it->second.subdoc != subdoc ? nullptr : &it->second;
}
void Cpu::xarProperty(State &s, bool subdoc) {
    marshal(*this, s, -1, [&] {
        auto *output = outputPointer<uint64_t>(*this, s.x[2]);
        auto *entry = findXarEntry(s.x[0], subdoc);
        const char *value = nullptr;
        if (!output || !entry) { s.x[0] = uint64_t(-1); return; }
        const char *key = cString(s.x[1]).data();
        static const auto docGet = reinterpret_cast<decltype(&xar_subdoc_prop_get)>(xar_symbol("_mine_host_xar_subdoc_prop_get"));
        static const auto get = reinterpret_cast<decltype(&xar_prop_get)>(xar_symbol("_mine_host_xar_prop_get"));
        int result = subdoc ? docGet(static_cast<xar_subdoc_t>(entry->native),key,&value)
                            : get(static_cast<xar_file_t>(entry->native),key,&value);
        *output = !result && value ? internImageString(value) : 0;
        s.x[0] = uint64_t(int64_t(result));
    });
}
static void webRender(Cpu &cpu, State &s, uint32_t options) {
    marshal(cpu, s, -1, [&] {
        using Render = int (*)(const void *, size_t, const char *, int, int, uint32_t *, uint32_t);
        const auto render = reinterpret_cast<Render>(pdf_symbol("_mine_host_web_render_configured"));
        const uint64_t length = uint64_t(s.x[1]);
        if (!render) { s.x[0] = uint64_t(-1); setError(cpu, ENOTSUP); return; }
        if (length > MINE_WEB_MAX_BYTES) { s.x[0] = uint64_t(-1); setError(cpu, EINVAL); return; }
        const void *html = length ? cpu.readable(s.x[0], length) : nullptr;
        const char *base = optionalString(cpu, s.x[2]);
        const uint64_t width = uint64_t(s.x[3]), height = uint64_t(s.x[4]);
        if (!width || !height || width > MINE_WEB_MAX_SIDE || height > MINE_WEB_MAX_SIDE ||
            width * height > MINE_WEB_MAX_PIXELS) {
            s.x[0] = uint64_t(-1); setError(cpu, EINVAL); return;
        }
        auto *pixels = static_cast<uint32_t *>(
            cpu.writable(s.x[5], size_t(width * height) * sizeof(uint32_t)));
        s.x[0] = uint64_t(int64_t(render(html, size_t(length), base, int(width),
                                         int(height), pixels, options)));
    });
}

void Cpu::changeSignalAction(State &s, bool authenticated) {
    const int signal = int(s.x[0]);
    const auto *next = inputPointer<GuestSignalAction>(*this, s.x[1]);
    auto *out = outputPointer<GuestSignalAction>(*this, s.x[2]);
    auto action = next ? *next : GuestSignalAction{};
    const uint64_t handler = reinterpret_cast<uintptr_t>(action.handler);
    if (next && authenticated && handler > 1 && handler != UINTPTR_MAX) {
        const auto entry = authenticatePointer(0, handler, 0);
        if (!entry)
            throw Error("arm64_pointer_auth", "ARM64e signal handler authentication failed", "program");
        action.handler = reinterpret_cast<decltype(action.handler)>(*entry);
    }
    GuestSignalAction previous{};
    const int result = withDarwinErrno(*this, [&] {
        return translated_signal_action(signal, next ? &action : nullptr, out ? &previous : nullptr,
                                        &Cpu::queueSignal,
                                        pointerAuthenticationEnabled() ? nullptr : &Cpu::captureSignal);
    });
    if (!result && out) {
        // Linux omits SA_RESTART for a translated callback. Return the guest
        // disposition and sign a registered function for an ARM64e caller.
        const auto registered = process_.signalActions[signal];
        if (previous.handler == registered.handler && previous.handler) {
            previous.flags = registered.flags;
            const auto entry = reinterpret_cast<uintptr_t>(previous.handler);
            if (authenticated && entry > 1)
                previous.handler = reinterpret_cast<decltype(previous.handler)>(signPointer(0, entry, 0));
        }
        *out = previous;
    }
    if (!result && next) process_.signalActions[signal] = action;
    s.x[0] = result;
}

Cpu::HostCall Cpu::hostCall(std::string_view name) {
    static constexpr auto attachStream = [](Cpu &cpu, auto open) -> uint64_t {
        const uint64_t address = cpu.allocate(sizeof(mine_stdio_file), true);
        if (!address) { setError(cpu, ENOMEM); return 0; }
        auto *stream = streamPointer(cpu, address);
        try {
            cpu.process_.openStreams.insert(address);
        } catch (const std::bad_alloc &) {
            cpu.release(address);
            setError(cpu, ENOMEM);
            return 0;
        }
        if (withDarwinErrno(cpu, [&] { return open(stream); })) {
            cpu.process_.openStreams.erase(address);
            cpu.release(address);
            return 0;
        }
        return address;
    };
    static constexpr auto translatedRegion = [](Cpu &cpu, uintptr_t address, uintptr_t &start, uintptr_t &end) {
        const bool found = next_translated_vm_region(address, start, end);
        // Query only the guest extent of allocations in the shared host heap.
        const auto &heap = cpu.process_.memory;
        auto next = heap.upper_bound(address);
        if (next != heap.begin() && std::prev(next)->second.end > address) --next;
        if (next != heap.end() && (!found || next->first < start)) {
            start = next->first;
            end = next->second.end;
            return true;
        }
        return found;
    };
    static constexpr auto publishDNS = [](Cpu &cpu, State &s, uint32_t flags) {
        const auto *type = optionalString(cpu, s.x[0]);
        const auto *domain = optionalString(cpu, s.x[1]);
        const auto *name = optionalString(cpu, s.x[2]);
        const auto port = uint16_t(s.x[3]);
        const auto length = uint32_t(s.x[5]);
        if (length > 65535 || (length && !s.x[4])) { s.x[0] = 0; return; }
        const void *txt = length ? cpu.readable(s.x[4], length) : nullptr;
        auto start = [&] {
            return mine_dnssd_publish_with_options(type, domain, name, port, txt, length, flags);
        };
        s.x[0] = loaderDepth ? start() : cpu.withoutExecutionLock(start);
    };
    static constexpr auto launchSpawn = []<class Attributes>(Cpu &cpu, State &s) {
        // Both wire types are fixed. The original bridge reads the 16-byte
        // prefix only, including when a caller uses an older guest library.
        static_assert(sizeof(mine_spawn_action) == 32 && offsetof(mine_spawn_action, path) == 24);
        static_assert(sizeof(mine_spawn_attributes) == 16 && sizeof(pid_t) == 4);
        static_assert(sizeof(mine_spawn_attributes_csm) == 20 &&
                      offsetof(mine_spawn_attributes_csm, mitigations) == 16);
        using Spawn = int (*)(pid_t *, const char *, int, const mine_spawn_action *, size_t,
                             const Attributes *, char *const[], char *const[]);
        static const auto spawn = reinterpret_cast<Spawn>(spawn_symbol(
            std::is_same_v<Attributes, mine_spawn_attributes_csm> ?
                "_mine_host_posix_spawn_csm" : "_mine_host_posix_spawn"));
        try {
            const uint64_t output = s.x[0];
            if (output) cpu.writable(output, sizeof(pid_t));
            if (!s.x[1]) { s.x[0] = darwin_errno(EFAULT); return; }
            const std::string path(cpu.cString(s.x[1]));
            const int search = s.x[2];
            const auto source = layoutArray<mine_spawn_action>(cpu, s.x[3], s.x[4]);
            std::vector<mine_spawn_action> actions(source.begin(), source.end());
            std::vector<std::string> actionPaths(actions.size());
            for (size_t i = 0; i < actions.size(); ++i) {
                auto &action = actions[i];
                if (action.kind == MINE_SPAWN_OPEN) {
                    actionPaths[i] = cpu.cString(reinterpret_cast<uint64_t>(action.path));
                    action.path = actionPaths[i].c_str();
                } else action.path = nullptr;
            }
            Attributes attributes{};
            const bool hasAttributes = s.x[5] != 0;
            if (hasAttributes) cpu.read(s.x[5], &attributes, sizeof(attributes));
            const auto copyVector = [&](uint64_t address, std::vector<std::string> &storage) {
                const auto source = readStringVector(cpu, address, false);
                storage.reserve(source.size());
                for (const auto *text : source) storage.emplace_back(text);
                std::vector<char *> pointers;
                pointers.reserve(storage.size() + 1);
                for (auto &text : storage) pointers.push_back(text.data());
                pointers.push_back(nullptr);
                return pointers;
            };
            std::vector<std::string> arguments, environment;
            auto argv = copyVector(s.x[6], arguments), envp = copyVector(s.x[7], environment);
            pid_t pid = -1;
            const auto perform = [&] {
                return spawn(output ? &pid : nullptr, path.c_str(), search, actions.data(), actions.size(),
                             hasAttributes ? &attributes : nullptr, argv.data(), envp.data());
            };
            // Private snapshots remain valid while other guest threads run.
            const int error = loaderDepth ? perform() : cpu.withoutExecutionLock(perform);
            if (!error && output) cpu.write(output, &pid, sizeof(pid));
            s.x[0] = error;
        } catch (const Error &error) {
            if (error.code != "arm64_data_address") throw;
            s.x[0] = darwin_errno(EFAULT);
        } catch (const std::bad_alloc &) { s.x[0] = darwin_errno(ENOMEM); }
    };
    static constexpr auto jscString = [](Cpu &cpu, uint64_t token) {
        const auto *entry = cpu.findAsset(token, closeJscString);
        return entry ? static_cast<JscString *>(entry->owner.get()) : nullptr;
    };
    static constexpr auto jscContext = [](Cpu &cpu, uint64_t token) {
        const auto *entry = cpu.findAsset(token, closeJscContext);
        return entry ? static_cast<JscContext *>(entry->owner.get()) : nullptr;
    };
    static constexpr auto jscGroup = [](Cpu &cpu, uint64_t token) {
        const auto *entry = cpu.findAsset(token, closeJscGroup);
        return entry ? static_cast<JscGroup *>(entry->owner.get()) : nullptr;
    };
    static constexpr auto jscClass = [](Cpu &cpu, uint64_t token) {
        const auto *entry = cpu.findAsset(token, closeJscClass);
        return entry ? static_cast<JscClass *>(entry->owner.get()) : nullptr;
    };
    static constexpr auto jscGroupCreate = [](Cpu &cpu, size_t references) {
        static const auto create = jscFunction<void *(*)()>("JSContextGroupCreate");
        std::unique_ptr<JscGroup, decltype(&closeJscGroup)> group(new JscGroup, closeJscGroup);
        group->native = create();
        group->references = references;
        return group->native ? cpu.storeAsset(group.release(), closeJscGroup) : 0;
    };
    static constexpr auto jscContextCreate = [](Cpu &cpu, uint64_t groupToken, const JscClass *definition) -> uint64_t {
        static const auto create = jscFunction<void *(*)(void *, void *)>("JSGlobalContextCreateInGroup");
        const bool implicit = !groupToken;
        if (implicit) groupToken = jscGroupCreate(cpu, 0);
        auto *group = jscGroup(cpu, groupToken);
        if (!group) return 0;
        try {
            std::unique_ptr<JscContext, decltype(&closeJscContext)> context(new JscContext, closeJscContext);
            context->groupToken = groupToken;
            context->handles = group->handles;
            context->native = create(group->native, definition ? definition->native : nullptr);
            if (context->native) {
                if (definition && definition->getNames) {
                    static const auto global = jscFunction<const void *(*)(void *)>("JSContextGetGlobalObject");
                    context->handles->nameCallbacks.emplace(global(context->native), definition->getNames);
                }
                uint64_t token = cpu.storeAsset(context.release(), closeJscContext);
                ++group->contexts;
                return token;
            }
        } catch (...) {
            if (implicit) cpu.closeAsset(groupToken, closeJscGroup);
            throw;
        }
        if (implicit) cpu.closeAsset(groupToken, closeJscGroup);
        return 0;
    };
    static constexpr auto jscStringCreate = [](Cpu &cpu, auto create) -> uint64_t {
        std::unique_ptr<JscString, decltype(&closeJscString)> string(new JscString, closeJscString);
        string->native = create();
        return string->native ? cpu.storeAsset(string.release(), closeJscString) : 0;
    };
    static constexpr auto jscException = [](Cpu &cpu, JscContext &context, uint64_t output,
                                            const void *exception) {
        if (output && exception) {
            const uint64_t token = context.remember(exception, cpu.process_.nextHostHandle);
            cpu.write(output, &token, sizeof(token));
        }
    };
    static constexpr auto ldapConnection = [](Cpu &cpu,uint64_t token) {
        const auto *asset=cpu.findAsset(token,closeLdapConnection);
        return asset?static_cast<LdapConnection *>(asset->owner.get()):nullptr;
    };
    static constexpr auto ldapUnbind = [](Cpu &cpu,State &s,LdapUnbind call) {
        marshal(cpu,s,ldapParameterError,[&] {
            const auto token=s.x[0];
            auto *connection=ldapConnection(cpu,token);
            if (!connection) { s.x[0]=uint64_t(ldapParameterError); return; }
            if (!call || s.x[1] || s.x[2]) { s.x[0]=uint64_t(ldapNotSupported); return; }
            const int status=call(connection->native,nullptr,nullptr);
            connection->native=nullptr;
            cpu.closeAsset(token,closeLdapConnection);
            s.x[0]=uint64_t(status);
        });
    };
    static constexpr auto gssHandle = []<GssHandleKind Kind>(Cpu &cpu, uint64_t token,
                                                             std::integral_constant<GssHandleKind, Kind>) {
        const auto *entry = cpu.findAsset(token, closeGssHandle<Kind>);
        return entry ? static_cast<GssHandle *>(entry->owner.get()) : nullptr;
    };
    static constexpr auto gssCreate = []<GssHandleKind Kind>(Cpu &cpu, uint64_t address,
                                                             std::integral_constant<GssHandleKind, Kind>,
                                                             auto create) {
        std::unique_ptr<GssHandle, decltype(&closeGssHandle<Kind>)> handle(
            new GssHandle, closeGssHandle<Kind>);
        const uint32_t status = create(&handle->native);
        const uint64_t token = handle->native ? cpu.storeAsset(handle.release(), closeGssHandle<Kind>) : 0;
        cpu.write(address, &token, sizeof(token));
        return status;
    };
    static constexpr auto releaseGss = []<GssHandleKind Kind>(Cpu &cpu, uint64_t address,
                                                              uint32_t *minor, uint32_t unknown,
                                                              std::integral_constant<GssHandleKind, Kind>,
                                                              mine_gss_buffer *output = nullptr) {
        if (!address) return GSS_S_CALL_INACCESSIBLE_WRITE;
        cpu.writable(address, sizeof(uint64_t));
        const uint64_t token = gssRead<uint64_t>(cpu, address);
        auto *handle = gssHandle(cpu, token, std::integral_constant<GssHandleKind, Kind>{});
        if (token && !handle) return unknown;
        void *empty = nullptr;
        const uint32_t status = closeNativeGss<Kind>(minor, handle ? &handle->native : &empty, output);
        if (handle && !handle->native) {
            const uint64_t cleared = 0;
            cpu.write(address, &cleared, sizeof(cleared));
            cpu.closeAsset(token, closeGssHandle<Kind>);
        }
        return status;
    };
    static constexpr auto translatedKevent = []<class Record>(
        Cpu &cpu, State &s, uint64_t timeoutAddress, unsigned flags,
        int (*call)(int, const Record *, int, Record *, int, unsigned, const timespec *, int, const uint8_t *)) {
        const int nchanges = int(s.x[2]), nevents = int(s.x[4]);
        if (nchanges < 0 || nevents < 0) {
            setError(cpu, EINVAL);
            s.x[0] = UINT64_MAX;
            return;
        }
        marshal(cpu, s, -1, [&] {
            const auto *changes = nchanges && s.x[1]
                ? static_cast<const Record *>(cpu.readable(s.x[1], size_t(nchanges) * sizeof(Record)))
                : nullptr;
            std::vector<Record> checkedChanges;
            std::vector<uint8_t> checkedMachBuffers;
            if constexpr (std::is_same_v<Record, kevent64_s>) {
                auto registersMachBuffer = [](const kevent64_s &change) {
                    return change.filter == EVFILT_MACHPORT && (change.flags & EV_ADD) &&
                           !(change.flags & EV_DELETE) && (change.fflags & MACH_RCV_MSG);
                };
                if (changes && std::any_of(changes, changes + nchanges, registersMachBuffer)) {
                    try {
                        // Keep the checked descriptors stable when the call drops the execution lease.
                        checkedChanges.assign(changes, changes + nchanges);
                        changes = checkedChanges.data();
                        checkedMachBuffers.resize(nchanges);
                        for (int i = 0; i < nchanges; ++i) {
                            const auto &change = changes[i];
                            const auto [address, length] = change.ext;
                            if (!registersMachBuffer(change) || !address || !length ||
                                length > UINT32_MAX || length > UINT64_MAX - address)
                                continue;
                            try {
                                const uint64_t end = address + length;
                                for (uint64_t next = address; next < end;)
                                    next = cpu.region(next, 1, Write).end;
                                checkedMachBuffers[i] = 1;
                            } catch (const Error &error) {
                                if (error.code != "arm64_data_address") throw;
                            }
                        }
                    } catch (const std::bad_alloc &) {
                        setError(cpu, ENOMEM);
                        s.x[0] = UINT64_MAX;
                        return;
                    }
                }
            }
            auto *events = nevents && s.x[3]
                ? static_cast<Record *>(cpu.writable(s.x[3], size_t(nevents) * sizeof(Record)))
                : nullptr;
            const auto *guestTimeout = inputPointer<timespec>(cpu, timeoutAddress);
            const timespec timeout = guestTimeout ? *guestTimeout : timespec{};
            const int fd = int(s.x[0]);
            const bool mayWait = nevents && !loaderDepth &&
                !(flags & (KEVENT_FLAG_IMMEDIATE | KEVENT_FLAG_ERROR_EVENTS)) &&
                (!guestTimeout || timeout.tv_sec || timeout.tv_nsec);
            int cancelFd = -1;
            if (mayWait && cpu.cancellationEnabled_ && cpu.process_.threaded.load(std::memory_order_acquire)) {
                if (cpu.cancellationRequested_) { setError(cpu, EINTR); s.x[0] = UINT64_MAX; return; }
                if (cpu.cancelEvent_ < 0) cpu.cancelEvent_ = ::eventfd(0, EFD_CLOEXEC | EFD_NONBLOCK);
                if (cpu.cancelEvent_ < 0) { setError(cpu, errno); s.x[0] = UINT64_MAX; return; }
                cancelFd = cpu.cancelEvent_;
            }
            auto perform = [&] {
                return call(fd, changes, nchanges, events, nevents, flags,
                            guestTimeout ? &timeout : nullptr, cancelFd,
                            checkedMachBuffers.empty() ? nullptr : checkedMachBuffers.data());
            };
            s.x[0] = withDarwinErrno(cpu, [&] {
                return mayWait ? cpu.withoutExecutionLock(perform) : perform();
            });
        });
    };
    // Opaque notification sessions use the existing owned host-token store.
    // A local owner pins a transport while GDBus yields the execution lock.
    static constexpr auto sendNotification = [](Cpu &cpu, State &s, unsigned metadataWords) {
        marshal(cpu, s, MINE_NOTIFY_INVALID, [&] {
            static const auto close = reinterpret_cast<decltype(&mine_host_notification_close)>(
                user_notification_symbol("_mine_host_notification_close"));
            static const auto send = reinterpret_cast<decltype(&mine_host_notification_send_delivery)>(
                user_notification_symbol("_mine_host_notification_send_delivery"));
            const uint64_t identifierAddress = stackArgument<uint64_t>(cpu, s, 0);
            const uint64_t metadataAddress = metadataWords ? stackArgument<uint64_t>(cpu, s, 8) : 0;
            if (!identifierAddress) { s.x[0] = MINE_NOTIFY_INVALID; return; }
            cpu.writable(identifierAddress, sizeof(uint32_t));
            uint32_t identifier = 0;
            cpu.write(identifierAddress, &identifier, sizeof(identifier));
            auto *session = cpu.findAsset(s.x[0], close);
            if (!session || !s.x[1] || !s.x[3] || !s.x[4] || s.x[6] % 2 ||
                s.x[6] > PTRDIFF_MAX / sizeof(uint64_t) || (s.x[6] && !s.x[5])) {
                s.x[0] = MINE_NOTIFY_INVALID; return;
            }
            if (!close || !send) {
                s.x[0] = MINE_NOTIFY_UNAVAILABLE; return;
            }
            std::shared_ptr<void> owner = session->owner;
            const std::string app(cpu.cString(s.x[1]));
            const std::string title(cpu.cString(s.x[3]));
            const std::string body(cpu.cString(s.x[4]));
            const size_t count = size_t(s.x[6]);
            if (count) cpu.readable(s.x[5], count * sizeof(uint64_t));
            std::vector<std::string> values;
            values.reserve(count);
            for (size_t i = 0; i < count; ++i) {
                uint64_t address;
                cpu.read(s.x[5] + i * sizeof(address), &address, sizeof(address));
                if (!address) { s.x[0] = MINE_NOTIFY_INVALID; return; }
                values.emplace_back(cpu.cString(address));
            }
            std::vector<const char *> actions;
            actions.reserve(count);
            for (const auto &value : values) actions.push_back(value.c_str());
            std::array<std::string, 4> metadata;
            std::array<const char *, 4> fields{};
            if (metadataAddress) {
                std::array<uint64_t, 4> addresses{};
                cpu.read(metadataAddress, addresses.data(), metadataWords * sizeof(uint64_t));
                for (unsigned i = 0; i < metadataWords; ++i) {
                    if (!addresses[i]) continue;
                    metadata[i] = cpu.cString(addresses[i]);
                    fields[i] = metadata[i].c_str();
                }
            }
            const mine_notification_delivery delivery{{fields[0], fields[1]}, fields[2], fields[3]};
            const uint32_t replace = uint32_t(s.x[2]);
            const int32_t silent = int32_t(s.x[7]);
            auto perform = [&] {
                const int32_t result = send(owner.get(), app.c_str(), replace, title.c_str(), body.c_str(),
                    actions.data(), count, silent, &identifier, metadataAddress ? &delivery : nullptr);
                owner.reset();
                return result;
            };
            const int32_t result = loaderDepth ? perform() : cpu.withoutExecutionLock(perform);
            cpu.write(identifierAddress, &identifier, sizeof(identifier));
            s.x[0] = uint32_t(result);
        });
    };
    // The native context must outlive calls that yield the execution lock. A
    // concurrent invalidation drops the guest token while the in-flight call
    // still owns its decoder, just like the surface owns a completed frame.
    static constexpr auto decoderSession = [](Cpu &cpu, uint64_t token) {
        auto &decoders = cpu.process_.videoDecoders;
        auto entry = decoders.find(token);
        return entry == decoders.end() ? std::shared_ptr<void>{} : entry->second;
    };
    static constexpr auto createDecoder = [](Cpu &cpu, State &s, int fixedOutput) {
        marshal(cpu, s, MINE_DECODE_INVALID, [&] {
            static const auto create = reinterpret_cast<decltype(&mine_decode_create_video)>(
                decode_symbol("_mine_host_decode_create_video"));
            static const auto destroy = reinterpret_cast<decltype(&mine_decode_destroy)>(
                decode_symbol("_mine_host_decode_destroy"));
            const bool explicitCodec = fixedOutput < 0;
            const unsigned first = explicitCodec ? 2 : 0;
            const uint32_t codec = explicitCodec ? uint32_t(s.x[0]) : uint32_t(MINE_DECODE_AVC);
            const uint32_t output = explicitCodec ? uint32_t(s.x[1]) : uint32_t(fixedOutput);
            const uint64_t extraAddress = s.x[first];
            const uint32_t length = uint32_t(s.x[first + 1]);
            const uint32_t width = uint32_t(s.x[first + 2]);
            const uint32_t height = uint32_t(s.x[first + 3]);
            const uint64_t destination = s.x[first + 4];
            if (!destination) { s.x[0] = MINE_DECODE_INVALID; return; }
            const uint64_t empty = 0;
            cpu.write(destination, &empty, sizeof(empty));
            // Codec initialization may enter the driver, initialize a shared
            // GPU device and wait for native FFmpeg state. No guest memory or
            // state register may remain an input/output while that work yields.
            std::vector<uint8_t> extra;
            if (length) {
                const auto *bytes = static_cast<const uint8_t *>(cpu.readable(extraAddress, length));
                extra.assign(bytes, bytes + length);
            }
            uintptr_t handle = 0;
            auto closeSlot = [](uintptr_t *value) { if (*value) destroy(*value); };
            std::unique_ptr<uintptr_t, decltype(closeSlot)> created(&handle, closeSlot);
            auto initialize = [&] {
                return create(codec, output, extra.empty() ? nullptr : extra.data(), length,
                              width, height, &handle);
            };
            const int status = loaderDepth ? initialize() : cpu.withoutExecutionLock(initialize);
            auto close = [](void *pointer) { destroy(reinterpret_cast<uintptr_t>(pointer)); };
            std::unique_ptr<void, decltype(close)> pending(
                reinterpret_cast<void *>(std::exchange(handle, 0)), close);
            if (cpu.exited() || cpu.process_.stopping.load(std::memory_order_acquire)) {
                s.x[0] = uint64_t(MINE_DECODE_FAILED);
                return;
            }
            // A concurrent guest may have revoked/replaced the output mapping
            // while the native constructor ran. Revalidate even its failure
            // output, and keep the native handle owned until publication ends.
            cpu.write(destination, &empty, sizeof(empty));
            if (!status) {
                const auto native = reinterpret_cast<uintptr_t>(pending.get());
                std::shared_ptr<void> owner(std::move(pending));
                const uint64_t token = cpu.internHostHandle(native);
                try {
                    cpu.process_.videoDecoders.emplace(token, owner);
                    cpu.write(destination, &token, sizeof(token));
                } catch (...) {
                    cpu.process_.videoDecoders.erase(token);
                    cpu.releaseHostHandle(token);
                    throw;
                }
            }
            s.x[0] = status;
        });
    };
    static constexpr auto transferVectors = [](Cpu &cpu, State &s, bool reading, bool positioned) {
        const int fd=int(s.x[0]), count=int(s.x[2]);
        marshal(cpu,s,-1,[&] {
            SocketVectors vectors;
            if (const int error = vectors.prepare(cpu, s.x[1], count, reading, EINVAL)) {
                setError(cpu, error); s.x[0] = UINT64_MAX; return;
            }
            auto perform = [&] {
                if (positioned) {
                    const auto offset = int64_t(s.x[3]);
                    if (reading) return ::preadv(fd, vectors.entries, count, offset);
                    return ::pwritev(fd, vectors.entries, count, offset);
                }
                return reading ? ::readv(fd, vectors.entries, count) :
                    socket_aware_writev(fd, vectors.entries, count);
            };
            ioResult(cpu,s,loaderDepth ? perform() : cpu.withoutExecutionLock(perform));
        });
    };
    static constexpr auto transferMessage = [](Cpu &cpu, State &s, bool reading) {
        const int fd = int(s.x[0]), flags = int(s.x[2]);
        const uint64_t messageAddress = s.x[1];
        marshal(cpu, s, -1, [&] {
            SocketMessage message{};
            cpu.read(messageAddress, &message, sizeof(message));
            if (reading) cpu.writable(messageAddress, sizeof(message));
            // The shared socket backend rejects ancillary data before dereferencing it.
            if (message.control || message.controlLength) {
                const int error = darwin_socket_errno(EOPNOTSUPP);
                cpu.write(cpu.errorAddress(), &error, sizeof(error));
                s.x[0] = UINT64_MAX;
                return;
            }
            SocketVectors vectors;
            if (const int error = vectors.prepare(cpu, reinterpret_cast<uintptr_t>(message.vectors),
                                                  message.vectorCount, reading, EMSGSIZE)) {
                setError(cpu, error); s.x[0] = UINT64_MAX; return;
            }
            message.vectors = vectors.entries;
            SocketAddress address{};
            const uintptr_t guestName = reinterpret_cast<uintptr_t>(message.name);
            const uint32_t capacity = message.nameLength;
            if (guestName) {
                if (reading) socketOutput(cpu, guestName, &capacity);
                else if (capacity >= 2 && capacity <= sizeof(address)) cpu.read(guestName, &address, capacity);
                message.name = &address;
            }
            auto perform = [&] { return reading ? guest_recvmsg(fd, &message, flags) :
                guest_sendmsg(fd, &message, flags); };
            const ssize_t result = withDarwinErrno(cpu, [&] {
                return loaderDepth ? perform() : cpu.withoutExecutionLock(perform);
            });
            if (reading && result >= 0) {
                if (guestName) cpu.write(guestName, &address, std::min(capacity, message.nameLength));
                cpu.write(messageAddress + offsetof(SocketMessage, nameLength), &message.nameLength, sizeof(message.nameLength));
                cpu.write(messageAddress + offsetof(SocketMessage, controlLength), &message.controlLength, sizeof(message.controlLength));
                cpu.write(messageAddress + offsetof(SocketMessage, flags), &message.flags, sizeof(message.flags));
            }
            s.x[0] = result;
        });
    };

    static const auto openAssetReaderVideo=[](Cpu &cpu,State &s,bool includeHDR) {
        marshal(cpu,s,MINE_READER_INVALID,[&] {
            static const auto open=reinterpret_cast<decltype(&mine_host_asset_reader_video_open_with_hdr)>(
                asset_reader_symbol("_mine_host_asset_reader_video_open_with_hdr"));
            static const auto close=reinterpret_cast<decltype(&mine_host_asset_reader_video_close)>(
                asset_reader_symbol("_mine_host_asset_reader_video_close"));
            auto *token=outputPointer<uint64_t>(cpu,s.x[2]);
            if (!token) { s.x[0]=MINE_READER_INVALID;return; }
            *token=0;
            auto *config=outputPointer<mine_reader_video_config>(cpu,s.x[3]);
            auto *hdr=includeHDR ? outputPointer<mine_hdr10_metadata>(cpu,s.x[4]) : nullptr;
            if (!open || !config) { s.x[0]=MINE_READER_INVALID;return; }
            void *native=nullptr;
            mine_reader_video_config value{};
            int result=open(int32_t(s.x[0]),int32_t(s.x[1]),&native,&value,hdr);
            if (!result) {
                *token=cpu.storeAsset(native,close);
                try {
                    auto *session=cpu.findAsset(*token,close);
                    session->configuration=copyMediaBytes(cpu,value.configuration,value.length);
                    value.configuration=reinterpret_cast<const uint8_t *>(session->configuration);
                    *config=value;
                } catch (...) { cpu.closeAsset(*token,close);*token=0;throw; }
            }
            s.x[0]=result;
        });
    };

    // This table is a typed ISA boundary. These entries have explicit Darwin
    // scalar/pointer contracts and never execute an arbitrary host address.
    static const struct Entry { std::string_view name; HostCall call; } entries[] = {
        {"_mine_host_arm64_error", [](Cpu &cpu, State &s) { s.x[0] = cpu.errorAddress(); }},
        {"_mine_host_arm64_tlv", [](Cpu &cpu, State &s) { s.x[0] = cpu.tlsAddress(s.x[0]); }},
        {"_mine_host_arm64_resolve_stub", [](Cpu &cpu, State &s) {
            // x29/x30 were saved below the stub helper's offset and cookie.
            const auto offset = cpu.load(s.sp + 16, 8);
            const auto cookie = cpu.load(s.sp + 24, 8);
            s.x[16] = active_loader->resolve_stub(cookie, offset);
        }},
        {"_mine_host_arm64_current_kinfo", [](Cpu &cpu, State &s) {
            using Info = int (*)(kinfo_proc *);
            static const auto info = reinterpret_cast<Info>(process_symbol("_mine_host_current_kinfo"));
            auto *out = outputPointer<kinfo_proc>(cpu, s.x[0]);
            s.x[0] = out ? info(out) : EFAULT;
        }},
        {"_mine_host_arm64_kernel_uname", [](Cpu &cpu, State &s) {
            using Uname = int (*)(DarwinUname *);
            static const auto uname = reinterpret_cast<Uname>(kernel_identity_symbol("_mine_host_kernel_uname"));
            s.x[0] = withDarwinErrno(cpu, [&] { return uname(outputPointer<DarwinUname>(cpu, s.x[0])); });
        }},
        {"_mine_host_arm64_identity", [](Cpu &cpu, State &s) {
            if (!s.x[0] || s.x[1] != sizeof(mine_guest_identity)) { s.x[0] = EINVAL; return; }
            auto *out = static_cast<mine_guest_identity *>(cpu.writable(s.x[0], sizeof(mine_guest_identity)));
            s.x[0] = copy_guest_identity(out, sizeof(mine_guest_identity));
        }},
        {"_mine_host_arm64_markdown_parse", [](Cpu &cpu, State &s) {
            const size_t length = s.x[1], capacity = s.x[4];
            const uint32_t options = s.x[2];
            if (length > LONG_MAX || (options & ~15u)) { s.x[0] = uint64_t(-22); return; }
            try {
                const auto *input = s.x[0] && length ? static_cast<const char *>(cpu.readable(s.x[0], length)) : nullptr;
                auto *output = s.x[3] && capacity ? static_cast<char *>(cpu.writable(s.x[3], capacity)) : nullptr;
                auto parse = [&] { return guest_markdown_parse(input, length, options, output, capacity); };
                s.x[0] = loaderDepth ? parse() : cpu.withoutExecutionLock(parse);
            } catch (const Error &error) {
                if (error.code != "arm64_data_address") throw;
                s.x[0] = uint64_t(-14);
            }
        }},
        {"_mine_host_arm64_getenv", [](Cpu &cpu, State &s) {
            auto key = cpu.cString(s.x[0]);
            s.x[0] = 0;
            key=key.substr(0,key.find('='));
            if (key.empty())
                return;
            for (uint64_t slot = s.x[1] ? s.x[1] : cpu.environment(); slot; slot += 8) {
                uint64_t address = 0;
                cpu.read(slot, &address, sizeof(address));
                if (!address)
                    return;
                auto value = cpu.cString(address);
                if (value.starts_with(key) && value.size() > key.size() && value[key.size()] == '=') {
                    s.x[0] = address + key.size() + 1;
                    return;
                }
            }
        }},
        {"_mine_host_arm64_malloc", [](Cpu &cpu, State &s) {
            // Register the same accessible allocation size exposed by malloc_size.
            const uint64_t ptr = cpu.allocate(guest_good_size(s.x[0]));
            if (ptr == uint64_t(trySharedRetry)) { s.x[0] = ptr; return; }
            s.x[0] = ptr;
            if (!s.x[0]) setError(cpu, ENOMEM);
        }},
        {"_mine_host_arm64_calloc", [](Cpu &cpu, State &s) {
            size_t size;
            if (__builtin_mul_overflow(s.x[0], s.x[1], &size)) {
                s.x[0] = 0; setError(cpu, ENOMEM); return;
            }
            const uint64_t ptr = cpu.allocate(guest_good_size(size), true);
            if (ptr == uint64_t(trySharedRetry)) { s.x[0] = ptr; return; }
            s.x[0] = ptr;
            if (!s.x[0]) setError(cpu, ENOMEM);
        }},
        {"_mine_host_arm64_realloc", [](Cpu &cpu, State &s) {
            s.x[0] = cpu.resize(s.x[0], s.x[1]);
            if (!s.x[0]) setError(cpu, ENOMEM);
        }},
        {"_mine_host_arm64_free", [](Cpu &cpu, State &s) { cpu.release(s.x[0]); }},
        {"_mine_host_arm64_malloc_good_size", [](Cpu &, State &s) { s.x[0] = guest_good_size(s.x[0]); }},
        {"_mine_host_arm64_purgeable_allocate", [](Cpu &cpu, State &s) {
            s.x[0] = reinterpret_cast<uintptr_t>(guest_arm64_purgeable_allocate(s.x[0], s.x[1]));
            if (!s.x[0]) setError(cpu, ENOMEM);
        }},
        {"_mine_host_arm64_purgeable_size", [](Cpu &, State &s) {
            s.x[0] = guest_arm64_purgeable_size(reinterpret_cast<const void *>(s.x[0]));
        }},
        {"_mine_host_arm64_purgeable_statistics", [](Cpu &cpu, State &s) {
            if (s.x[0]) guest_arm64_purgeable_statistics(cpu.writable(s.x[0], 32));
        }},
        {"_mine_host_arm64_purgeable_pressure_relief", [](Cpu &, State &s) {
            s.x[0] = guest_purgeable_pressure_relief(s.x[0]);
        }},
        {"_mine_host_arm64_heap_statistics", [](Cpu &cpu, State &s) {
            struct Statistics {
                uint32_t blocks, padding;
                uint64_t live, peak, allocated;
            };
            auto *out = outputPointer<Statistics>(cpu, s.x[0]);
            if (!out) return;
            auto &slab = cpu.process_.heapSlab;
            std::lock_guard lock(slab.mutex);
            *out = {uint32_t(std::min<size_t>(slab.liveBlocks, UINT32_MAX)), 0,
                    slab.liveBytes, slab.peakBytes,
                    slab.directBytes + slab.chunks.size() * Cpu::Process::HeapSlab::chunkSize};
        }},
        {"_mine_host_arm64_malloc_size", [](Cpu &cpu, State &s) {
            {
                auto &slab = cpu.process_.heapSlab;
                std::lock_guard lock(slab.mutex);
                if (auto *chunk = slab.findChunkLocked(s.x[0])) {
                    s.x[0] = chunk->slotSize;
                    return;
                }
            }
            if (cpu.sharedLease_) { s.x[0] = uint64_t(trySharedRetry); return; }
            const auto &allocations = cpu.process_.allocations;
            auto item = allocations.find(s.x[0]);
            s.x[0] = item == allocations.end()
                ? guest_arm64_purgeable_size(reinterpret_cast<const void *>(s.x[0])) : item->second;
        }},
        {"_mine_host_arm64_posix_memalign", [](Cpu &cpu, State &s) {
            if (!s.x[0]) { s.x[0] = darwin_errno(EINVAL); return; }
            auto *out = cpu.writable(s.x[0], sizeof(uint64_t));
            void *pointer = nullptr;
            const size_t capacity = guest_good_size(s.x[2]);
            int error = ::posix_memalign(&pointer, s.x[1], capacity);
            if (!error) {
                auto address = cpu.trackAllocation(pointer, capacity);
                std::memcpy(out, &address, sizeof(address));
            }
            s.x[0] = darwin_errno(error);
        }},
        {"_mine_host_arm64_parse_integer", [](Cpu &cpu, State &s) {
            const auto *text = cpu.cString(s.x[0]).data();
            const int base = s.x[2];
            parseNumber(cpu, s, text, [&](char **end) {
                return s.x[3] ? uint64_t(::strtol(text, end, base)) : ::strtoul(text, end, base);
            });
        }},
        {"_mine_host_arm64_parse_wide_integer", [](Cpu &cpu, State &s) {
            const auto *text = wideString(cpu, s.x[0]).data();
            const int base = s.x[2];
            parseNumber(cpu, s, text, [&](wchar_t **end) {
                return s.x[3] ? uint64_t(::wcstol(text, end, base)) : ::wcstoul(text, end, base);
            });
        }},
        {"_mine_host_arm64_parse_real", [](Cpu &cpu, State &s) {
            if (s.x[2]) {
                const auto *text = wideString(cpu, s.x[0]).data();
                parseNumber(cpu, s, text, [&](wchar_t **end) -> uint64_t {
                    return s.x[3] ? std::bit_cast<uint32_t>(::wcstof(text, end))
                                  : std::bit_cast<uint64_t>(::wcstod(text, end));
                });
            } else {
                const auto *text = cpu.cString(s.x[0]).data();
                parseNumber(cpu, s, text, [&](char **end) -> uint64_t {
                    return s.x[3] ? std::bit_cast<uint32_t>(::strtof(text, end))
                                  : std::bit_cast<uint64_t>(::strtod(text, end));
                });
            }
        }},
        {"_mine_host_arm64_thread_slots", [](Cpu &cpu, State &s) {
            s.x[0] = cpu.threadPointer();
        }},
        {"_mine_host_arm64_thread_id", [](Cpu &cpu, State &s) {
            auto *thread = s.x[0] ? cpu.threadFor(s.x[0]) : &cpu;
            if (!thread || !s.x[1]) { s.x[0] = darwin_errno(thread ? EINVAL : ESRCH); return; }
            const uint64_t id = thread->nativeThreadId_;
            cpu.write(s.x[1], &id, sizeof(id));
            s.x[0] = 0;
        }},
        {"_mine_host_arm64_get_thread_name", [](Cpu &cpu, State &s) {
            auto *thread = cpu.threadFor(s.x[0]);
            auto *name = s.x[1] && s.x[2] ? static_cast<char *>(cpu.writable(s.x[1], s.x[2])) : nullptr;
            if (!thread || !name) { s.x[0] = darwin_errno(thread ? EINVAL : ESRCH); return; }
            char nativeName[16];
            int error = ::pthread_getname_np(thread->nativeThread_, nativeName, sizeof(nativeName));
            if (!error) {
                size_t length = std::strlen(nativeName) + 1;
                if (length > s.x[2]) error = ERANGE;
                else std::memcpy(name, nativeName, length);
            }
            s.x[0] = darwin_errno(error);
        }},
        {"_mine_host_arm64_set_thread_name", [](Cpu &cpu, State &s) {
            auto name = cpu.cString(s.x[0]);
            s.x[0] = darwin_errno(::pthread_setname_np(::pthread_self(), name.data()));
        }},
        {"_mine_host_arm64_thread_create", [](Cpu &cpu, State &s) {
            pthreadStatus(s, [&] {
                return cpu.createThread(s.x[0], s.x[1], s.x[2], s.x[3], s.x[4], s.x[5]);
            });
        }},
        {"_mine_host_arm64_thread_create_scheduled", [](Cpu &cpu, State &s) {
            pthreadStatus(s, [&] {
                if (!s.x[6]) return 22;
                mine_thread_schedule schedule{};
                cpu.read(s.x[6], &schedule, sizeof(schedule));
                return cpu.createThread(s.x[0], s.x[1], s.x[2], s.x[3], s.x[4], s.x[5], &schedule);
            });
        }},
        {"_mine_host_arm64_thread_create_qos", [](Cpu &cpu, State &s) {
            pthreadStatus(s, [&] {
                const uint32_t qos = uint32_t(s.x[6]);
                const int relative = int(s.x[7]);
                if (!validQos(qos, relative)) return 22;
                return cpu.createThread(s.x[0], s.x[1], s.x[2], s.x[3], s.x[4], s.x[5],
                                         nullptr, qos, relative);
            });
        }},
        {"_mine_host_arm64_thread_create_on_stack", [](Cpu &cpu, State &s) {
            pthreadStatus(s, [&] {
                mine_thread_stack stack{};
                if (!s.x[3]) return 22;
                cpu.read(s.x[3], &stack, sizeof(stack));
                if (!stack.base || (stack.detached != 1 && stack.detached != 2) ||
                    (stack.qos && !validQos(stack.qos, stack.relative_priority))) return 22;
                return cpu.createThread(s.x[0], s.x[1], s.x[2], stack.size, 0, stack.detached == 2,
                    stack.explicit_schedule ? &stack.schedule : nullptr, stack.qos, stack.relative_priority,
                    reinterpret_cast<uintptr_t>(stack.base));
            });
        }},
        {"_mine_host_arm64_thread_join", [](Cpu &cpu, State &s) {
            s.x[0] = cpu.joinThread(s.x[0], s.x[1], false);
        }},
        {"_mine_host_arm64_thread_detach", [](Cpu &cpu, State &s) {
            s.x[0] = cpu.joinThread(s.x[0], 0, true);
        }},
        {"_mine_host_arm64_thread_exit", [](Cpu &cpu, State &s) {
            cpu.threadExit(s.x[0]);
        }},
        {"_mine_host_arm64_thread_cancel", [](Cpu &cpu, State &s) {
            auto *target = cpu.threadFor(s.x[0]);
            if (!target) { s.x[0] = darwin_errno(ESRCH); return; }
            if (auto *wait = target->descriptorWait_; wait && !wait->armed) {
                int error = wait->setupError;
                if (!error) error = start_thread_cancel_interrupt(target->nativeThreadId_, wait->timer);
                if (error) { s.x[0] = error; return; }
                wait->armed = true;
            }
            target->cancellationRequested_ = true;
            if (target->cancellationEnabled_) cpu.process_.workersChanged.notify_all();
            if (target->cancellationEnabled_ && target->cancelEvent_ >= 0) {
                const uint64_t wake = 1;
                ssize_t written;
                do { written = ::write(target->cancelEvent_, &wake, sizeof(wake)); }
                while (written < 0 && errno == EINTR);
            }
            s.x[0] = 0;
        }},
        {"_mine_host_arm64_setcancelstate", [](Cpu &cpu, State &s) {
            if (s.x[0] > 1) { s.x[0] = darwin_errno(EINVAL); return; }
            marshal(cpu, s, darwin_errno(EFAULT), [&] {
                auto *old = outputPointer<int>(cpu, s.x[1]);
                if (old) *old = cpu.cancellationEnabled_;
                cpu.cancellationEnabled_ = s.x[0] == 1;
                s.x[0] = 0;
            });
        }},
        {"_mine_host_arm64_setcanceltype", [](Cpu &cpu, State &s) {
            constexpr int asynchronous=0,deferred=2;
            const int type=int(s.x[0]);
            if (type!=asynchronous && type!=deferred) { s.x[0]=darwin_errno(EINVAL); return; }
            marshal(cpu,s,darwin_errno(EFAULT),[&] {
                auto *old=outputPointer<int>(cpu,s.x[1]);
                if (old) *old=cpu.asyncCancelEntry_?asynchronous:deferred;
                cpu.asyncCancelEntry_=type==asynchronous?s.x[2]:0;
                s.x[0]=0;
            });
        }},
        {"_mine_host_arm64_cancel_pending", [](Cpu &cpu, State &s) {
            s.x[0] = cpu.cancellationEnabled_ && cpu.cancellationRequested_;
            if (s.x[0]) cpu.cancellationEnabled_ = false;
        }},
        {"_mine_host_arm64_thread_kill", [](Cpu &cpu, State &s) {
            auto *thread = cpu.threadFor(s.x[0]);
            const int signal = int(s.x[1]), native = native_signal_number(signal);
            const int error = !thread ? ESRCH : native < 0 ? (signal == 7 ? ENOTSUP : EINVAL)
                : ::pthread_kill(thread->nativeThread_, native);
            s.x[0] = darwin_errno(error);
        }},
        {"_mine_host_arm64_signal_kill", [](Cpu &cpu, State &s) {
            s.x[0] = withDarwinErrno(cpu, [&] { return guest_signal_kill(int(s.x[0]), int(s.x[1])); });
        }},
        {"_mine_host_arm64_signal_mask", [](Cpu &cpu, State &s) {
            const auto *mask = inputPointer<uint32_t>(cpu, s.x[1]);
            auto *old = outputPointer<uint32_t>(cpu, s.x[2]);
            s.x[0] = guest_signal_mask(int(s.x[0]), mask, old);
        }},
        {"_mine_host_arm64_signal_pending", [](Cpu &cpu, State &s) {
            marshal(cpu, s, -1, [&] {
                auto *out = outputPointer<uint32_t>(cpu, s.x[0]);
                const int result = withDarwinErrno(cpu, [&] { return guest_signal_pending(out); });
                const uint32_t queued = cpu.pendingSignals_.load(std::memory_order_relaxed);
                if (!result && queued) {
                    uint32_t blocked = 0;
                    if (!guest_signal_mask(3, nullptr, &blocked)) *out |= queued & blocked;
                }
                s.x[0] = result;
            });
        }},
        {"_mine_host_arm64_signal_wait", [](Cpu &cpu, State &s) {
            marshal(cpu, s, darwin_errno(EFAULT), [&] {
                const auto *set = inputPointer<uint32_t>(cpu, s.x[0]);
                if (!set || !outputPointer<int>(cpu, s.x[1])) {
                    s.x[0] = darwin_errno(EFAULT);
                    return;
                }
                const uint32_t mask = *set;
                // Once blocked, new signals stay in the kernel until consumed.
                // Include signals the trampoline had already queued before the wait.
                const auto native = native_signal_set(mask);
                sigset_t previous{};
                int error = ::pthread_sigmask(SIG_BLOCK, &native, &previous);
                if (error) { s.x[0] = darwin_errno(error); return; }
                struct Restore {
                    const sigset_t &mask;
                    ~Restore() { ::pthread_sigmask(SIG_SETMASK, &mask, nullptr); }
                } restore{previous};
                const uint32_t ready = cpu.pendingSignals_.load(std::memory_order_relaxed) & mask;
                int received = 0;
                if (ready) {
                    received = std::countr_zero(ready) + 1;
                    cpu.pendingSignals_.fetch_and(~(uint32_t{1} << (received - 1)), std::memory_order_relaxed);
                } else {
                    const bool cancellable = !loaderDepth && cpu.cancellationEnabled_ &&
                        cpu.process_.threaded.load(std::memory_order_acquire);
                    if (cancellable && cpu.cancellationRequested_) { s.x[0] = darwin_errno(EINTR); return; }
                    if (cancellable && cpu.cancelEvent_ < 0) {
                        cpu.cancelEvent_ = ::eventfd(0, EFD_CLOEXEC | EFD_NONBLOCK);
                        if (cpu.cancelEvent_ < 0) { s.x[0] = darwin_errno(errno); return; }
                    }
                    const int cancelFd = cancellable ? cpu.cancelEvent_ : -1;
                    auto waitForSignal = [&] { return guest_signal_wait(mask, &received, cancelFd); };
                    error = loaderDepth ? waitForSignal() : cpu.withoutExecutionLock(waitForSignal);
                }
                if (!error) cpu.write(s.x[1], &received, sizeof(received));
                s.x[0] = error;
            });
        }},
        {"_mine_host_arm64_signal_action", [](Cpu &cpu, State &s) {
            cpu.changeSignalAction(s, false);
        }},
        {"_mine_host_arm64_signal_action_authenticated", [](Cpu &cpu, State &s) {
            cpu.changeSignalAction(s, true);
        }},
        {"_mine_host_arm64_signal_altstack", [](Cpu &cpu, State &s) {
            const auto *next = inputPointer<GuestAltStack>(cpu, s.x[0]);
            auto *old = outputPointer<GuestAltStack>(cpu, s.x[1]);
            if (!next && !old) { s.x[0] = darwin_errno(EINVAL); return; }
            GuestAltStack previous{};
            auto apply = [&] {
                return host_signal_altstack(next, old ? &previous : nullptr);
            };
            const int result = loaderDepth ? apply() : cpu.withoutExecutionLock(apply);
            if (!result && old) cpu.write(s.x[1], &previous, sizeof(previous));
            s.x[0] = result;
        }},
        {"_mine_host_arm64_signal_suspend", [](Cpu &cpu, State &s) {
            const auto *mask = inputPointer<uint32_t>(cpu, s.x[0]);
            s.x[0] = withDarwinErrno(cpu, [&] {
                if (!mask) {
                    guest_errno = darwin_errno(EFAULT);
                    return -1;
                }
                const uint32_t value = *mask;
                const auto wait = [&] {
                    const sigset_t all = native_signal_set(0x7fffffff);
                    sigset_t saved;
                    const int error = ::pthread_sigmask(SIG_BLOCK, &all, &saved);
                    if (error) {
                        guest_errno = darwin_errno(error);
                        return -1;
                    }
                    // Block native delivery across the pending-bit check. The
                    // kernel atomically installs the requested mask and waits.
                    int result = -1;
                    int waitError = EINTR;
                    if (!(cpu.pendingSignals_.load(std::memory_order_acquire) & ~value)) {
                        sigset_t temporary = saved;
                        setGuestSignalMask(temporary, value);
                        result = ::sigsuspend(&temporary);
                        waitError = errno;
                    }
                    ::pthread_sigmask(SIG_SETMASK, &saved, nullptr);
                    if (cpu.pendingSignals_.load(std::memory_order_acquire) & ~value)
                        cpu.suspendDeliveryMask_ = value;
                    if (result) guest_errno = darwin_errno(waitError);
                    return result;
                };
                return loaderDepth ? wait() : cpu.withoutExecutionLock(wait);
            });
        }},
        {"_mine_host_arm64_main_thread", [](Cpu &cpu, State &s) { s.x[0] = cpu.process_.mainThread; }},
        {"_mine_host_arm64_is_threaded", [](Cpu &cpu, State &s) {
            s.x[0] = cpu.process_.threaded.load(std::memory_order_relaxed);
        }},
        {"_mine_host_arm64_thread_stack", [](Cpu &cpu, State &s) {
            auto *thread = cpu.threadFor(s.x[0]);
            s.x[0] = !thread ? 0 : s.x[1] ? thread->stackBase_ + thread->stackSize_ : thread->stackSize_;
        }},
        {"_mine_host_arm64_thread_port", [](Cpu &cpu, State &s) {
            auto *thread = cpu.threadFor(s.x[0]);
            s.x[0] = thread ? thread->threadPort_ : 0;
        }},
        {"_mine_host_arm64_thread_from_port", [](Cpu &cpu, State &s) {
            auto *thread = cpu.threadForPort(mach_port_t(s.x[0]));
            s.x[0] = thread && thread->threadPortRefs_ ? thread->guestThread() : 0;
        }},
        {"_mine_host_arm64_clear_thread_key", [](Cpu &cpu, State &s) { cpu.clearThreadKey(s.x[0]); }},
        {"_mine_host_arm64_posix_map", [](Cpu &cpu, State &s) {
            const size_t length = s.x[1];
            const int flags = int(s.x[3]);
            auto *mapped = withDarwinErrno(cpu, [&] {
                return map_translated_posix(reinterpret_cast<void *>(s.x[0]), length, int(s.x[2]), flags, int(s.x[4]), int64_t(s.x[5]));
            });
            s.x[0] = reinterpret_cast<uintptr_t>(mapped);
            if (s.x[0] != UINT64_MAX && (flags & 0x10)) {
                uintptr_t address = s.x[0]; size_t rounded = length;
                if (pageInterval(address, rounded)) cpu.invalidateTranslations(address, rounded);
            }
        }},
        {"_mine_host_arm64_posix_unmap", [](Cpu &cpu, State &s) {
            uintptr_t address = s.x[0]; size_t length = s.x[1];
            s.x[0] = withDarwinErrno(cpu, [&] { return unmap_translated_posix(reinterpret_cast<void *>(address), length); });
            if (!s.x[0] && pageInterval(address, length)) cpu.invalidateTranslations(address, length);
        }},
        {"_mine_host_arm64_posix_protect", [](Cpu &cpu, State &s) {
            uintptr_t address = s.x[0]; size_t length = s.x[1];
            s.x[0] = withDarwinErrno(cpu, [&] { return protect_translated_posix(reinterpret_cast<void *>(address), length, int(s.x[2])); });
            if (!s.x[0] && pageInterval(address, length)) cpu.invalidateTranslations(address, length);
        }},
        {"_mine_host_arm64_posix_sync", [](Cpu &cpu, State &s) {
            s.x[0]=withDarwinErrno(cpu,[&] {
                auto sync=[&] { return sync_translated_posix(reinterpret_cast<void *>(s.x[0]),s.x[1],int(s.x[2])); };
                return loaderDepth?sync():cpu.withoutExecutionLock(sync);
            });
        }},
        {"_mine_host_arm64_mach_port_peek", [](Cpu &cpu, State &s) {
            auto *sequence = outputPointer<mach_port_seqno_t>(cpu, s.x[3]);
            auto *size = outputPointer<mach_msg_size_t>(cpu, s.x[4]);
            auto *id = outputPointer<mach_msg_id_t>(cpu, s.x[5]);
            auto *count = outputPointer<mach_msg_type_number_t>(cpu, s.x[7]);
            auto *trailer = reinterpret_cast<mach_msg_trailer_info_t>(s.x[6]);
            if (trailer && count && *count >= sizeof(mach_msg_trailer_t))
                trailer = static_cast<mach_msg_trailer_info_t>(cpu.writable(s.x[6], sizeof(mach_msg_trailer_t)));
            s.x[0] = ipc_peek(task_t(s.x[0]), mach_port_t(s.x[1]), mach_msg_trailer_type_t(s.x[2]), sequence, size, id, trailer, count);
        }},
        {"_mine_host_arm64_bootstrap_service", [](Cpu &cpu, State &s) {
            using Fn=int(*)(unsigned,mach_port_t,const char *,mach_port_t *,mach_port_t);
            static auto service=reinterpret_cast<Fn>(ipc_symbol("_mine_host_bootstrap_service"));
            marshal(cpu,s,1104,[&] {
                if(!s.x[2]){s.x[0]=1104;return;}
                auto name=cpu.cString(s.x[2]);
                auto *port=outputPointer<mach_port_t>(cpu,s.x[3]);
                s.x[0]=service(s.x[0],s.x[1],name.data(),port,s.x[4]);
            });
        }},
        {"_mine_host_arm64_fileport_makeport", [](Cpu &cpu, State &s) {
            marshal(cpu, s, UINT32_MAX, [&] {
                auto *out = outputPointer<mach_port_t>(cpu, s.x[1]);
                s.x[0] = withDarwinErrno(cpu, [&] { return ipc_fileport_makeport(int(s.x[0]), out); });
            });
        }},
        {"_mine_host_arm64_fileport_makefd", [](Cpu &cpu, State &s) {
            s.x[0] = withDarwinErrno(cpu, [&] { return ipc_fileport_makefd(mach_port_t(s.x[0])); });
        }},
        {"_mine_host_arm64_make_memory_entry", [](Cpu &cpu, State &s) {
            marshal(cpu, s, KERN_INVALID_ADDRESS, [&] {
                auto *size = outputPointer<uint64_t>(cpu, s.x[1]);
                auto *handle = outputPointer<mach_port_t>(cpu, s.x[4]);
                if (!size || !handle) { s.x[0] = KERN_INVALID_ARGUMENT; return; }
                s.x[0] = make_memory_entry(s.x[0], size, s.x[2], s.x[3], handle, s.x[5],
                                           translatedPageMask+1);
            });
        }},
        {"_mine_host_arm64_map_memory_entry", [](Cpu &cpu, State &s) {
            marshal(cpu, s, KERN_INVALID_ADDRESS, [&] {
                if (!s.x[1]) { s.x[0] = KERN_INVALID_ARGUMENT; return; }
                const auto current = vm_prot_t(cpu.load(s.sp, 4));
                const auto maximum = vm_prot_t(cpu.load(s.sp+4, 4));
                const auto inheritance = vm_inherit_t(cpu.load(s.sp+8, 4));
                auto *out = outputPointer<uintptr_t>(cpu, s.x[1]);
                uintptr_t address = (s.x[4] & VM_FLAGS_ANYWHERE) ? 0 : *out;
                int result = map_memory_entry(s.x[0], &address, s.x[2], s.x[3], s.x[4], s.x[5], s.x[6],
                                              s.x[7], current, maximum, inheritance, translatedPageMask+1);
                if (!result) {
                    if (s.x[4] & VM_FLAGS_OVERWRITE)
                        cpu.invalidateTranslations(address, (s.x[2]+translatedPageMask)&~translatedPageMask);
                    cpu.write(s.x[1], &address, sizeof(address));
                }
                s.x[0] = result;
            });
        }},
        {"_mine_host_arm64_vm_allocate", [](Cpu &cpu, State &s) {
            if (!s.x[1]) { s.x[0] = KERN_INVALID_ARGUMENT; return; }
            cpu.writable(s.x[1], sizeof(vm_address_t));
            vm_address_t address = 0;
            const int flags = int(s.x[3]);
            if (!(flags & VM_FLAGS_ANYWHERE))
                cpu.read(s.x[1], &address, sizeof(address));
            uintptr_t replaced = address;
            size_t replacedSize = s.x[2];
            if ((flags & VM_FLAGS_OVERWRITE) && !pageInterval(replaced, replacedSize)) {
                s.x[0] = KERN_INVALID_ARGUMENT;
                return;
            }
            int result = allocate_translated_vm(task_t(s.x[0]), &address, s.x[2], flags);
            if (!result) {
                // New mappings cannot contain existing translations. Fixed
                // overwrite can replace old code and cached memory bounds.
                if ((flags & VM_FLAGS_OVERWRITE) && replacedSize)
                    cpu.invalidateTranslations(replaced, replacedSize);
                cpu.write(s.x[1], &address, sizeof(address));
            }
            s.x[0] = result;
        }},
        {"_mine_host_arm64_vm_deallocate", [](Cpu &cpu, State &s) {
            if (task_t(s.x[0]) != current_task_port) { s.x[0] = KERN_INVALID_TASK; return; }
            uintptr_t address = s.x[1];
            size_t size = s.x[2];
            int result = pageInterval(address, size)
                ? deallocate_guest_vm(current_task_port, address, size) : KERN_INVALID_ARGUMENT;
            if (!result && size) cpu.invalidateTranslations(address, size);
            s.x[0] = result;
        }},
        {"_mine_host_arm64_vm_purgable_control", [](Cpu &cpu, State &s) {
            const auto command = vm_purgable_t(s.x[2]);
            auto *state = s.x[3] && command != VM_PURGABLE_PURGE_ALL
                ? outputPointer<int>(cpu, s.x[3]) : nullptr;
            s.x[0] = control_guest_purgeable(task_t(s.x[0]), s.x[1], command, state);
        }},
        {"_mine_host_arm64_vm_protect", [](Cpu &cpu, State &s) {
            if (task_t(s.x[0]) != current_task_port) { s.x[0] = KERN_INVALID_TASK; return; }
            uintptr_t address = s.x[1];
            size_t size = s.x[2];
            const auto protection = vm_prot_t(s.x[4]);
            if (size && (protection & (Write | Execute)) == (Write | Execute)) {
                s.x[0] = KERN_PROTECTION_FAILURE;
                return;
            }
            int result = pageInterval(address, size)
                ? protect_guest_vm(current_task_port, address, size, boolean_t(s.x[3]), protection)
                : KERN_INVALID_ARGUMENT;
            if (!result && size) cpu.invalidateTranslations(address, size);
            s.x[0] = result;
        }},
        {"_mine_host_arm64_icache_invalidate", [](Cpu &cpu, State &s) {
            if (s.x[1] <= UINT64_MAX - s.x[0])
                cpu.invalidateTranslations(s.x[0], s.x[1]);
        }},
        {"_mine_host_arm64_vm_remap", [](Cpu &cpu, State &s) {
            if (task_t(s.x[0]) != current_task_port || task_t(s.x[5]) != current_task_port) {
                s.x[0] = KERN_INVALID_TASK;
                return;
            }
            const uint64_t currentAddress = cpu.load(s.sp, 8);
            const uint64_t maximumAddress = cpu.load(s.sp + 8, 8);
            const auto inheritance = vm_inherit_t(cpu.load(s.sp + 16, 4));
            if (!s.x[1] || !currentAddress || !maximumAddress) { s.x[0] = KERN_INVALID_ARGUMENT; return; }
            cpu.writable(s.x[1], sizeof(vm_address_t));
            auto *current = cpu.writable(currentAddress, sizeof(vm_prot_t));
            auto *maximum = cpu.writable(maximumAddress, sizeof(vm_prot_t));
            vm_address_t address = 0;
            vm_prot_t currentProtection = 0, maximumProtection = 0;
            const int flags = int(s.x[4]);
            if (!(flags & VM_FLAGS_ANYWHERE)) cpu.read(s.x[1], &address, sizeof(address));
            int result = remap_guest_vm(current_task_port, &address, s.x[2], s.x[3], flags,
                                       current_task_port, s.x[6], boolean_t(s.x[7]), &currentProtection,
                                       &maximumProtection, inheritance, translatedPageMask + 1);
            if (!result) {
                if (flags & VM_FLAGS_OVERWRITE) {
                    uintptr_t start = address;
                    size_t size = s.x[2];
                    pageInterval(start, size);
                    cpu.invalidateTranslations(start, size);
                }
                current = cpu.writable(currentAddress, sizeof(currentProtection));
                maximum = cpu.writable(maximumAddress, sizeof(maximumProtection));
                cpu.write(s.x[1], &address, sizeof(address));
            }
            std::memcpy(current, &currentProtection, sizeof(currentProtection));
            std::memcpy(maximum, &maximumProtection, sizeof(maximumProtection));
            s.x[0] = result;
        }},
        {"_mine_host_arm64_mach_host_self", [](Cpu &, State &s) {
            using Host = mach_port_t (*)();
            static const auto host = reinterpret_cast<Host>(thread_symbol("_mine_host_mach_host_self"));
            s.x[0] = host();
        }},
        {"_mine_host_arm64_host_page_size", [](Cpu &cpu, State &s) {
            if (!guest_host_port_valid(host_t(s.x[0]))) { s.x[0] = KERN_INVALID_HOST; return; }
            if (!s.x[1]) { s.x[0] = KERN_INVALID_ARGUMENT; return; }
            marshal(cpu, s, KERN_INVALID_ADDRESS, [&] {
                const vm_size_t bytes = translatedPageMask + 1;
                cpu.write(s.x[1], &bytes, sizeof(bytes));
                s.x[0] = KERN_SUCCESS;
            });
        }},
        {"_mine_host_arm64_host_statistics", [](Cpu &cpu, State &s) {
            using Stats = kern_return_t (*)(host_t, host_flavor_t, host_info_t,
                                            mach_msg_type_number_t *, uint64_t, bool);
            static const auto stats = reinterpret_cast<Stats>(
                mach_statistics_symbol("_mine_host_host_statistics_for_page_size"));
            marshal(cpu, s, KERN_INVALID_ADDRESS, [&] {
                const uint64_t output = s.x[2], outputCount = s.x[3];
                if (!output || !outputCount) { s.x[0] = KERN_INVALID_ARGUMENT; return; }
                const host_t port = s.x[0];
                const host_flavor_t flavor = s.x[1];
                const bool wide = s.x[4];
                std::array<integer_t, HOST_VM_INFO64_COUNT> words{};
                mach_msg_type_number_t length;
                cpu.read(outputCount, &length, sizeof(length));
                length = std::min<mach_msg_type_number_t>(length, words.size());
                auto snapshot = [&] {
                    return stats(port, flavor, words.data(), &length, translatedPageMask + 1, wide);
                };
                const int result = loaderDepth ? snapshot() : cpu.withoutExecutionLock(snapshot);
                if (!result) {
                    cpu.write(output, words.data(), length * sizeof(integer_t));
                    cpu.write(outputCount, &length, sizeof(length));
                }
                s.x[0] = result;
            });
        }},
        {"_mine_host_arm64_host_info", [](Cpu &cpu, State &s) {
            using Info = kern_return_t (*)(host_t,host_flavor_t,host_info_t,mach_msg_type_number_t *,cpu_type_t,cpu_subtype_t);
            static const auto info = reinterpret_cast<Info>(mach_statistics_symbol("_mine_host_host_info"));
            marshal(cpu, s, KERN_INVALID_ADDRESS, [&] {
                auto *count = outputPointer<mach_msg_type_number_t>(cpu,s.x[3]);
                if (!count || !s.x[2]) { s.x[0]=KERN_INVALID_ARGUMENT; return; }
                std::array<integer_t,HOST_BASIC_INFO_COUNT> words{};
                auto size = std::min<mach_msg_type_number_t>(*count,words.size());
                const int result = info(host_t(s.x[0]),host_flavor_t(s.x[1]),words.data(),&size,CPU_TYPE_ARM64,CPU_SUBTYPE_ARM64_ALL);
                if (!result) { cpu.write(s.x[2],words.data(),size*sizeof(integer_t)); *count=size; }
                s.x[0]=result;
            });
        }},
        {"_mine_host_arm64_host_processor_info", [](Cpu &cpu, State &s) {
            using Info = kern_return_t (*)(host_t, int, cpu_type_t, cpu_subtype_t, natural_t *,
                                           integer_t *, mach_msg_type_number_t *);
            static const auto info = reinterpret_cast<Info>(mach_statistics_symbol("_mine_host_host_processor_info"));
            marshal(cpu, s, KERN_INVALID_ADDRESS, [&] {
                auto *processors = outputPointer<natural_t>(cpu, s.x[2]);
                auto *output = outputPointer<vm_address_t>(cpu, s.x[3]);
                auto *count = outputPointer<mach_msg_type_number_t>(cpu, s.x[4]);
                if (!processors || !output || !count) { s.x[0] = KERN_INVALID_ARGUMENT; return; }
                *processors = 0;
                *output = 0;
                *count = 0;
                natural_t cpus = 0;
                mach_msg_type_number_t words = 0;
                auto copyInfo = [&](integer_t *buffer) {
                    return info(host_t(s.x[0]), int(s.x[1]), CPU_TYPE_ARM64, CPU_SUBTYPE_ARM64_ALL,
                                &cpus, buffer, &words);
                };
                auto result = copyInfo(nullptr);
                if (result || !words) { s.x[0] = result; return; }
                const vm_size_t bytes = size_t(words) * sizeof(integer_t);
                vm_address_t address = 0;
                result = allocate_translated_vm(current_task_port, &address, bytes, VM_FLAGS_ANYWHERE);
                if (result) { s.x[0] = result; return; }
                result = copyInfo(reinterpret_cast<integer_t *>(address));
                if (result) {
                    deallocate_guest_vm(current_task_port, address, (bytes + translatedPageMask) & ~translatedPageMask);
                } else {
                    *processors = cpus;
                    *output = address;
                    *count = words;
                }
                s.x[0] = result;
            });
        }},
        {"_mine_host_arm64_task_info", [](Cpu &cpu, State &s) {
            using Info = kern_return_t (*)(task_t, task_flavor_t, task_info_t, mach_msg_type_number_t *);
            static const auto info = reinterpret_cast<Info>(mach_statistics_symbol("_mine_host_task_info"));
            if (s.x[0] != current_task_port) { s.x[0] = KERN_INVALID_TASK; return; }
            marshal(cpu, s, KERN_INVALID_ADDRESS, [&] {
                auto *count = outputPointer<mach_msg_type_number_t>(cpu, s.x[3]);
                if (!s.x[2] || !count) { s.x[0] = KERN_INVALID_ARGUMENT; return; }
                std::array<integer_t, TASK_VM_INFO_COUNT> words{};
                auto length = std::min<mach_msg_type_number_t>(*count, words.size());
                int result = info(current_task_port, task_flavor_t(s.x[1]), words.data(), &length);
                if (!result) {
                    if (s.x[1] == TASK_VM_INFO)
                        words[offsetof(task_vm_info_data_t, page_size) / sizeof(integer_t)] = translatedPageMask + 1;
                    cpu.write(s.x[2], words.data(), length * sizeof(integer_t));
                    *count = length;
                }
                s.x[0] = result;
            });
        }},
        {"_mine_host_arm64_vm_region_recurse", [](Cpu &cpu, State &s) {
            using Recurse = kern_return_t (*)(task_t, mach_vm_address_t *, mach_vm_size_t *, natural_t *,
                                               vm_region_recurse_info_t, mach_msg_type_number_t *);
            static const auto recurse = reinterpret_cast<Recurse>(vm_symbol("_mine_host_vm_region_recurse"));
            if (s.x[0] != current_task_port) { s.x[0] = KERN_INVALID_TASK; return; }
            marshal(cpu, s, KERN_INVALID_ADDRESS, [&] {
                auto *address = outputPointer<mach_vm_address_t>(cpu, s.x[1]);
                auto *size = outputPointer<mach_vm_size_t>(cpu, s.x[2]);
                auto *depth = outputPointer<natural_t>(cpu, s.x[3]);
                auto *count = outputPointer<mach_msg_type_number_t>(cpu, s.x[5]);
                if (!address || !size || !depth || !s.x[4] || !count) { s.x[0] = KERN_INVALID_ARGUMENT; return; }
                uintptr_t start = 0, end = 0;
                if (!translatedRegion(cpu, *address, start, end)) { s.x[0] = KERN_INVALID_ADDRESS; return; }
                mach_vm_address_t at = std::max<mach_vm_address_t>(start, *address);
                mach_vm_size_t bytes = 0;
                natural_t levels = *depth;
                std::array<integer_t, VM_REGION_SUBMAP_INFO_COUNT_64> words{};
                auto length = std::min<mach_msg_type_number_t>(*count, words.size());
                int result = recurse(current_task_port, &at, &bytes, &levels, words.data(), &length);
                if (!result) {
                    const uint64_t lo = std::max<uint64_t>(at, start);
                    const uint64_t hi = std::min<uint64_t>(at + bytes, end);
                    if (hi <= lo) { s.x[0] = KERN_INVALID_ADDRESS; return; }
                    // The short and full records have the same offset prefix.
                    uint64_t offset;
                    auto *field = reinterpret_cast<char *>(words.data()) + offsetof(vm_region_submap_info_data_64_t, offset);
                    std::memcpy(&offset, field, sizeof(offset));
                    offset += lo - at;
                    std::memcpy(field, &offset, sizeof(offset));
                    cpu.write(s.x[4], words.data(), length * sizeof(integer_t));
                    *address = lo; *size = hi - lo; *depth = levels; *count = length;
                }
                s.x[0] = result;
            });
        }},
        {"_mine_host_arm64_vm_region", [](Cpu &cpu, State &s) {
            using Region = kern_return_t (*)(task_t, mach_vm_address_t *, mach_vm_size_t *, vm_region_flavor_t,
                                              vm_region_info_t, mach_msg_type_number_t *, mach_port_t *);
            static const auto region = reinterpret_cast<Region>(vm_symbol("_mine_host_vm_region"));
            if (s.x[0] != current_task_port) { s.x[0] = KERN_INVALID_TASK; return; }
            marshal(cpu, s, KERN_INVALID_ADDRESS, [&] {
                auto *address = outputPointer<mach_vm_address_t>(cpu, s.x[1]);
                auto *size = outputPointer<mach_vm_size_t>(cpu, s.x[2]);
                auto *count = outputPointer<mach_msg_type_number_t>(cpu, s.x[5]);
                auto *object = outputPointer<mach_port_t>(cpu, s.x[6]);
                if (!address || !size || !s.x[4] || !count || !object) { s.x[0] = KERN_INVALID_ARGUMENT; return; }
                uintptr_t start = 0, end = 0;
                if (!translatedRegion(cpu, *address, start, end)) { s.x[0] = KERN_INVALID_ADDRESS; return; }
                mach_vm_address_t at = std::max<mach_vm_address_t>(start, *address);
                mach_vm_size_t bytes = 0;
                const auto flavor = vm_region_flavor_t(s.x[3]);
                const bool basic = flavor == VM_REGION_BASIC_INFO_64 || flavor == VM_REGION_BASIC_INFO;
                constexpr auto maxWords = std::max(VM_REGION_BASIC_INFO_COUNT_64, VM_REGION_EXTENDED_INFO_COUNT);
                std::array<integer_t, maxWords> words{};
                auto length = std::min<mach_msg_type_number_t>(*count, words.size());
                mach_port_t name = MACH_PORT_NULL;
                const auto result = region(current_task_port, &at, &bytes, flavor, words.data(), &length, &name);
                if (!result) {
                    const auto low = std::max<uint64_t>(at, start);
                    const auto high = std::min<uint64_t>(at + bytes, end);
                    if (high <= low) { s.x[0] = KERN_INVALID_ADDRESS; return; }
                    if (basic) {
                        constexpr size_t offsetField = offsetof(vm_region_basic_info_data_64_t, offset);
                        auto *field = reinterpret_cast<char *>(words.data()) + offsetField;
                        uint64_t offset = 0;
                        std::memcpy(&offset, field, sizeof(offset));
                        offset += low - at;
                        std::memcpy(field, &offset, sizeof(offset));
                    }
                    cpu.write(s.x[4], words.data(), length * sizeof(integer_t));
                    *address = low;
                    *size = high - low;
                    *count = length;
                    *object = name;
                }
                s.x[0] = result;
            });
        }},
        {"_mine_host_arm64_vm_read", [](Cpu &cpu, State &s) {
            if (s.x[0] != current_task_port) { s.x[0] = KERN_INVALID_TASK; return; }
            const auto size = s.x[2];
            if (size > UINT32_MAX) { s.x[0] = KERN_INVALID_ARGUMENT; return; }
            marshal(cpu, s, KERN_INVALID_ADDRESS, [&] {
                auto *data = outputPointer<vm_offset_t>(cpu, s.x[3]);
                auto *count = outputPointer<mach_msg_type_number_t>(cpu, s.x[4]);
                if (!data || !count) { s.x[0] = KERN_INVALID_ARGUMENT; return; }
                vm_address_t copy = 0;
                if (size) {
                    if (s.x[1] > UINT64_MAX - size) { s.x[0] = KERN_INVALID_ADDRESS; return; }
                    for (size_t offset = 0; offset < size;) {
                        const auto address = s.x[1] + offset;
                        const auto range = cpu.region(address, 1, Read);
                        offset += std::min<uint64_t>(size - offset, range.end - address);
                    }
                    int result = allocate_translated_vm(current_task_port, &copy, size, VM_FLAGS_ANYWHERE);
                    if (result) { s.x[0] = result; return; }
                    std::memcpy(reinterpret_cast<void *>(copy), reinterpret_cast<const void *>(s.x[1]), size);
                }
                *data = copy; *count = mach_msg_type_number_t(size); s.x[0] = KERN_SUCCESS;
            });
        }},
        {"_mine_host_arm64_semaphore_create", [](Cpu &cpu, State &s) {
            using Create = kern_return_t (*)(task_t, semaphore_t *, int, int);
            static const auto create = reinterpret_cast<Create>(ipc_symbol("_mine_host_semaphore_create"));
            marshal(cpu, s, KERN_INVALID_ADDRESS, [&] {
                s.x[0] = create(task_t(s.x[0]), outputPointer<semaphore_t>(cpu, s.x[1]), int(s.x[2]), int(s.x[3]));
            });
        }},
        {"_mine_host_arm64_semaphore_destroy", [](Cpu &, State &s) {
            using Destroy = kern_return_t (*)(task_t, semaphore_t);
            static const auto destroy = reinterpret_cast<Destroy>(ipc_symbol("_mine_host_semaphore_destroy"));
            s.x[0] = destroy(task_t(s.x[0]), semaphore_t(s.x[1]));
        }},
        {"_mine_host_arm64_semaphore_signal", [](Cpu &, State &s) {
            using Signal = kern_return_t (*)(semaphore_t);
            static const auto signal = reinterpret_cast<Signal>(ipc_symbol("_mine_host_semaphore_signal"));
            s.x[0] = signal(semaphore_t(s.x[0]));
        }},
        {"_mine_host_arm64_semaphore_wait", [](Cpu &cpu, State &s) {
            using Wait = kern_return_t (*)(semaphore_t);
            static const auto wait = reinterpret_cast<Wait>(ipc_symbol("_mine_host_semaphore_wait"));
            const auto semaphore = semaphore_t(s.x[0]);
            s.x[0] = cpu.withoutExecutionLock([&] { return wait(semaphore); });
        }},
        {"_mine_host_arm64_semaphore_timedwait", [](Cpu &cpu, State &s) {
            using Wait = kern_return_t (*)(semaphore_t, mach_timespec_t);
            static const auto wait = reinterpret_cast<Wait>(ipc_symbol("_mine_host_semaphore_timedwait"));
            const auto semaphore = semaphore_t(s.x[0]);
            const auto timeout = std::bit_cast<mach_timespec_t>(s.x[1]);
            s.x[0] = cpu.withoutExecutionLock([&] { return wait(semaphore, timeout); });
        }},
        {"_mine_host_arm64_task_get_special_port", [](Cpu &cpu, State &s) {
            using GetPort = kern_return_t (*)(task_t, int, mach_port_t *);
            static const auto get = reinterpret_cast<GetPort>(thread_symbol("_mine_host_task_get_special_port"));
            s.x[0] = get(task_t(s.x[0]), int(s.x[1]), outputPointer<mach_port_t>(cpu, s.x[2]));
        }},
        {"_mine_host_arm64_mach_thread_self", [](Cpu &cpu, State &s) {
            if (cpu.threadPortRefs_ == UINT32_MAX) { s.x[0] = MACH_PORT_NULL; return; }
            ++cpu.threadPortRefs_;
            s.x[0] = cpu.threadPort_;
        }},
        {"_mine_host_arm64_mach_port_deallocate", [](Cpu &cpu, State &s) {
            auto port = mach_port_t(s.x[1]);
            if (task_t(s.x[0]) != current_task_port) s.x[0] = KERN_INVALID_TASK;
            else if (!MACH_PORT_VALID(port)) s.x[0] = KERN_SUCCESS;
            else if (ipc_name(port)) s.x[0] = ipc_drop_send(port);
            else s.x[0] = cpu.modifyThreadPort(port, cpu.process_.deadThreadPorts.contains(port)
                ? MACH_PORT_RIGHT_DEAD_NAME : MACH_PORT_RIGHT_SEND, -1);
        }},
        {"_mine_host_arm64_mach_port_allocate", [](Cpu &cpu, State &s) {
            s.x[0] = ipc_allocate(task_t(s.x[0]), mach_port_right_t(s.x[1]),
                                  outputPointer<mach_port_t>(cpu, s.x[2]));
        }},
        {"_mine_host_arm64_mach_port_construct", [](Cpu &cpu, State &s) {
            using Construct = kern_return_t (*)(task_t, const mach_port_options_t *,
                                                mach_port_context_t, mach_port_t *);
            static const auto construct = reinterpret_cast<Construct>(
                ipc_symbol("_mine_host_mach_port_construct"));
            marshal(cpu, s, KERN_INVALID_ADDRESS, [&] {
                s.x[0] = construct(task_t(s.x[0]), inputPointer<mach_port_options_t>(cpu, s.x[1]),
                                   mach_port_context_t(s.x[2]), outputPointer<mach_port_t>(cpu, s.x[3]));
            });
        }},
        {"_mine_host_arm64_mach_port_get_context", [](Cpu &cpu, State &s) {
            using GetContext = kern_return_t (*)(task_t, mach_port_t, mach_port_context_t *);
            static const auto getContext = reinterpret_cast<GetContext>(ipc_symbol("_mine_host_mach_port_get_context"));
            marshal(cpu, s, KERN_INVALID_ADDRESS, [&] {
                s.x[0] = getContext(task_t(s.x[0]), mach_port_t(s.x[1]),
                                    outputPointer<mach_port_context_t>(cpu, s.x[2]));
            });
        }},
        {"_mine_host_arm64_mach_port_set_context", [](Cpu &, State &s) {
            using SetContext = kern_return_t (*)(task_t, mach_port_t, mach_port_context_t);
            static const auto setContext = reinterpret_cast<SetContext>(ipc_symbol("_mine_host_mach_port_set_context"));
            s.x[0] = setContext(task_t(s.x[0]), mach_port_t(s.x[1]), mach_port_context_t(s.x[2]));
        }},
        {"_mine_host_arm64_mach_port_get_attributes", [](Cpu &cpu, State &s) {
            marshal(cpu, s, KERN_INVALID_ADDRESS, [&] {
                auto *count = outputPointer<mach_msg_type_number_t>(cpu, s.x[4]);
                if (!count || !s.x[3]) { s.x[0] = KERN_INVALID_ARGUMENT; return; }
                std::array<integer_t, MACH_PORT_INFO_EXT_COUNT> buffer{};
                auto words = std::min<mach_msg_type_number_t>(*count, buffer.size());
                s.x[0] = ipc_get_port_attributes(task_t(s.x[0]), mach_port_name_t(s.x[1]),
                                                mach_port_flavor_t(s.x[2]), buffer.data(), &words);
                if (!s.x[0]) {
                    cpu.write(s.x[3], buffer.data(), words * sizeof(integer_t));
                    *count = words;
                }
            });
        }},
        {"_mine_host_arm64_mach_port_set_attributes", [](Cpu &cpu, State &s) {
            marshal(cpu, s, KERN_INVALID_ADDRESS, [&] {
                if (s.x[4] != MACH_PORT_LIMITS_INFO_COUNT) { s.x[0] = KERN_INVALID_ARGUMENT; return; }
                integer_t limit = 0;
                if (s.x[3]) cpu.read(s.x[3], &limit, sizeof(limit));
                s.x[0] = ipc_set_port_attributes(task_t(s.x[0]), mach_port_name_t(s.x[1]),
                    mach_port_flavor_t(s.x[2]), s.x[3] ? &limit : nullptr, mach_msg_type_number_t(s.x[4]));
            });
        }},
        {"_mine_host_arm64_mach_port_get_set_status", [](Cpu &cpu, State &s) {
            marshal(cpu, s, KERN_INVALID_ADDRESS, [&] {
                s.x[0] = ipc_get_port_set_status(task_t(s.x[0]), mach_port_name_t(s.x[1]),
                    outputPointer<mach_port_name_array_t>(cpu, s.x[2]),
                    outputPointer<mach_msg_type_number_t>(cpu, s.x[3]), true);
            });
        }},
        {"_mine_host_arm64_mach_port_insert_right", [](Cpu &, State &s) {
            s.x[0] = ipc_insert_right(task_t(s.x[0]), mach_port_t(s.x[1]), mach_port_t(s.x[2]), unsigned(s.x[3]));
        }},
        {"_mine_host_arm64_mach_port_insert_member", [](Cpu &, State &s) {
            using Insert = kern_return_t (*)(task_t, mach_port_t, mach_port_t);
            static const auto insert = reinterpret_cast<Insert>(ipc_symbol("_mine_host_mach_port_insert_member"));
            s.x[0] = insert(task_t(s.x[0]), mach_port_t(s.x[1]), mach_port_t(s.x[2]));
        }},
        {"_mine_host_arm64_mach_port_extract_member", [](Cpu &, State &s) {
            using Extract = kern_return_t (*)(task_t, mach_port_t, mach_port_t);
            static const auto extract = reinterpret_cast<Extract>(ipc_symbol("_mine_host_mach_port_extract_member"));
            s.x[0] = extract(task_t(s.x[0]), mach_port_t(s.x[1]), mach_port_t(s.x[2]));
        }},
        {"_mine_host_arm64_mach_port_extract_right", [](Cpu &cpu, State &s) {
            s.x[0] = ipc_extract_right(task_t(s.x[0]), mach_port_t(s.x[1]), mach_msg_type_name_t(s.x[2]),
                                       outputPointer<mach_port_t>(cpu, s.x[3]),
                                       outputPointer<mach_msg_type_name_t>(cpu, s.x[4]));
        }},
        {"_mine_host_arm64_mach_port_request_notification", [](Cpu &cpu, State &s) {
            s.x[0] = ipc_request_notification(task_t(s.x[0]), mach_port_t(s.x[1]), mach_msg_id_t(s.x[2]),
                                              mach_port_mscount_t(s.x[3]), mach_port_t(s.x[4]),
                                              mach_msg_type_name_t(s.x[5]), outputPointer<mach_port_t>(cpu, s.x[6]));
        }},
        {"_mine_host_arm64_mach_port_destroy", [](Cpu &, State &s) {
            s.x[0] = ipc_destroy(task_t(s.x[0]), mach_port_t(s.x[1]));
        }},
        {"_mine_host_arm64_mach_port_mod_refs", [](Cpu &cpu, State &s) {
            const auto name = mach_port_t(s.x[1]);
            if (task_t(s.x[0]) != current_task_port) s.x[0] = KERN_INVALID_TASK;
            else if (ipc_name(name)) s.x[0] = ipc_modify_refs(current_task_port, name, s.x[2], s.x[3]);
            else s.x[0] = cpu.modifyThreadPort(name, s.x[2], s.x[3]);
        }},
        {"_mine_host_arm64_mach_port_type", [](Cpu &cpu, State &s) {
            const auto name = mach_port_t(s.x[1]);
            if (task_t(s.x[0]) != current_task_port) { s.x[0] = KERN_INVALID_TASK; return; }
            auto *out = outputPointer<mach_port_type_t>(cpu, s.x[2]);
            if (!out) { s.x[0] = KERN_INVALID_ARGUMENT; return; }
            if (is_task_special_port(name)) {
                using Type = kern_return_t (*)(task_t, mach_port_t, mach_port_type_t *);
                static const auto type = reinterpret_cast<Type>(thread_symbol("_mine_host_mach_port_type"));
                s.x[0] = type(current_task_port, name, out);
                return;
            }
            if (ipc_name(name)) { s.x[0] = ipc_type(name, out); return; }
            bool dead = false;
            if (!cpu.threadPortRefs(name, dead)) {
                s.x[0] = KERN_INVALID_NAME;
                return;
            }
            *out = dead ? MACH_PORT_TYPE_DEAD_NAME : MACH_PORT_TYPE_SEND;
            s.x[0] = KERN_SUCCESS;
        }},
        {"_mine_host_arm64_mach_port_get_refs", [](Cpu &cpu, State &s) {
            const auto name = mach_port_t(s.x[1]);
            const auto right = mach_port_right_t(s.x[2]);
            if (task_t(s.x[0]) != current_task_port) { s.x[0] = KERN_INVALID_TASK; return; }
            auto *out = outputPointer<mach_port_urefs_t>(cpu, s.x[3]);
            if (!out) { s.x[0] = KERN_INVALID_ARGUMENT; return; }
            if (right >= MACH_PORT_RIGHT_NUMBER) { s.x[0] = KERN_INVALID_VALUE; return; }
            if (is_task_special_port(name)) {
                using Refs = kern_return_t (*)(task_t, mach_port_t, mach_port_right_t, mach_port_urefs_t *);
                static const auto refs = reinterpret_cast<Refs>(thread_symbol("_mine_host_mach_port_get_refs"));
                s.x[0] = refs(current_task_port, name, right, out);
                return;
            }
            if (ipc_name(name)) { s.x[0] = ipc_refs(name, right, out); return; }
            bool dead = false;
            const auto count = cpu.threadPortRefs(name, dead);
            if (!count) { s.x[0] = KERN_INVALID_NAME; return; }
            *out = right == (dead ? MACH_PORT_RIGHT_DEAD_NAME : MACH_PORT_RIGHT_SEND) ? count : 0;
            s.x[0] = KERN_SUCCESS;
        }},
        {"_mine_host_arm64_mach_port_object_type", [](Cpu &cpu, State &s) {
            const auto name = mach_port_t(s.x[1]);
            if (task_t(s.x[0]) != current_task_port) { s.x[0] = KERN_INVALID_TASK; return; }
            auto *out = outputPointer<ipc_info_object_type_t>(cpu, s.x[2]);
            if (!out) { s.x[0] = KERN_INVALID_ARGUMENT; return; }
            if (is_task_special_port(name)) {
                using Type = kern_return_t (*)(task_t, mach_port_t, ipc_info_object_type_t *);
                static const auto type = reinterpret_cast<Type>(thread_symbol("_mine_host_mach_port_object_type"));
                s.x[0] = type(current_task_port, name, out);
                return;
            }
            if (ipc_name(name)) { s.x[0] = ipc_port_object_type(name, out); return; }
            bool dead = false;
            if (!cpu.threadPortRefs(name, dead)) { s.x[0] = KERN_INVALID_NAME; return; }
            if (dead) { s.x[0] = KERN_INVALID_RIGHT; return; }
            *out = IPC_OTYPE_THREAD_CONTROL;
            s.x[0] = KERN_SUCCESS;
        }},
        {"_mine_host_arm64_mach_msg", [](Cpu &cpu, State &s) {
            const int options = int(s.x[1]);
            const unsigned sending = options & MACH_SEND_MSG ? unsigned(s.x[2]) : 0;
            const unsigned receiving = options & MACH_RCV_MSG ? unsigned(s.x[3]) : 0;
            mach_msg_header_t *header = nullptr;
            if (s.x[0]) {
                try {
                    if (sending) cpu.readable(s.x[0], sending);
                    if (receiving) cpu.writable(s.x[0], receiving);
                } catch (const Error &error) {
                    if (error.code != "arm64_data_address") throw;
                    s.x[0] = sending ? MACH_SEND_INVALID_MEMORY : MACH_RCV_INVALID_DATA;
                    return;
                }
                header = reinterpret_cast<mach_msg_header_t *>(s.x[0]);
            }
            const IpcGuestMemory memory{&cpu,
                +[](void *context, uintptr_t address, void *out, size_t length) {
                    auto &caller = *static_cast<Cpu *>(context);
                    std::unique_lock lease(caller.process_.execution, std::defer_lock);
                    if (!loaderDepth && caller.process_.threaded.load(std::memory_order_acquire)) lease.lock();
                    try {
                        // A descriptor can span adjacent separately mapped areas.
                        for (size_t offset = 0; offset < length;) {
                            size_t chunk = std::min(length - offset, size_t(4096 - ((address + offset) & 4095)));
                            caller.readable(address + offset, chunk);
                            offset += chunk;
                        }
                        return ipc_copy_memory(address, out, length);
                    } catch (const Error &error) {
                        if (error.code != "arm64_data_address") throw;
                        return false;
                    }
                },
                +[](void *context, const IpcVmDiscard &discard, uintptr_t address, size_t length) {
                    auto &caller = *static_cast<Cpu *>(context);
                    std::unique_lock lease(caller.process_.execution, std::defer_lock);
                    if (!loaderDepth && caller.process_.threaded.load(std::memory_order_acquire)) lease.lock();
                    if (discard_ipc_vm_source(discard)) caller.invalidateTranslations(address, length);
                }};
            auto perform = [&] {
                return ipc_translated_message(header, options, s.x[2], s.x[3], s.x[4], s.x[5], s.x[6], memory);
            };
            s.x[0] = loaderDepth ? perform() : cpu.withoutExecutionLock(perform);
        }},
        {"_mine_host_arm64_task_threads", [](Cpu &cpu, State &s) {
            if (task_t(s.x[0]) != current_task_port) { s.x[0] = KERN_INVALID_TASK; return; }
            if (!s.x[1] || !s.x[2]) { s.x[0] = KERN_INVALID_ARGUMENT; return; }
            const auto &processors = cpu.process_.processors;
            std::vector<thread_t> ports;
            ports.reserve(processors.size());
            for (auto *thread : processors) {
                if (thread->threadPortRefs_ == UINT32_MAX) { s.x[0] = KERN_UREFS_OVERFLOW; return; }
                ports.push_back(thread->threadPort_);
            }
            auto *threads = cpu.writable(s.x[1], sizeof(vm_address_t));
            auto *count = cpu.writable(s.x[2], sizeof(mach_msg_type_number_t));
            vm_address_t list = 0;
            const auto bytes = ports.size() * sizeof(thread_t);
            int result = allocate_translated_vm(current_task_port, &list, bytes, VM_FLAGS_ANYWHERE);
            if (!result) {
                cpu.write(list, ports.data(), bytes);
                const mach_msg_type_number_t length = ports.size();
                std::memcpy(threads, &list, sizeof(list));
                std::memcpy(count, &length, sizeof(length));
                for (auto *thread : processors) ++thread->threadPortRefs_;
            }
            s.x[0] = result;
        }},
        {"_mine_host_arm64_thread_info", [](Cpu &cpu, State &s) {
            const auto port = mach_port_t(s.x[0]);
            const auto flavor = thread_flavor_t(s.x[1]);
            const auto words = native_thread_info_words(flavor);
            if (!words || !s.x[2] || !s.x[3]) { s.x[0] = KERN_INVALID_ARGUMENT; return; }
            try {
                if (cpu.load(s.x[3], sizeof(mach_msg_type_number_t)) < words) {
                    s.x[0] = KERN_INVALID_ARGUMENT;
                    return;
                }
                auto *target = cpu.threadForPort(port);
                if (!target || !target->threadPortRefs_) {
                    s.x[0] = cpu.process_.deadThreadPorts.contains(port) ? KERN_TERMINATED : MACH_SEND_INVALID_DEST;
                    return;
                }
                const auto tid = target->nativeThreadId_;
                NativeThreadStats stats{};
                if (flavor == THREAD_BASIC_INFO) {
                    auto measure = [&] { return sample_native_thread(tid, stats); };
                    const auto result = loaderDepth ? measure() : cpu.withoutExecutionLock(measure);
                    target = cpu.threadForPort(port);
                    if (!target || target->nativeThreadId_ != tid) { s.x[0] = KERN_TERMINATED; return; }
                    if (!target->threadPortRefs_) { s.x[0] = MACH_SEND_INVALID_DEST; return; }
                    if (result) { s.x[0] = result; return; }
                }
                const auto length = words * sizeof(integer_t);
                auto *output = cpu.writable(s.x[2], length);
                auto *count = cpu.writable(s.x[3], sizeof(mach_msg_type_number_t));
                integer_t info[THREAD_BASIC_INFO_COUNT];
                write_native_thread_info(flavor, tid, target->threadPointer_, stats, target->nativeUsage_, info);
                std::memcpy(output, info, length);
                const mach_msg_type_number_t actual = words;
                std::memcpy(count, &actual, sizeof(actual));
                s.x[0] = KERN_SUCCESS;
            } catch (const Error &error) {
                if (error.code != "arm64_data_address") throw;
                s.x[0] = KERN_INVALID_ARGUMENT;
            }
        }},
        {"_mine_host_arm64_thread_get_state", [](Cpu &cpu, State &s) {
            auto *thread = cpu.threadForPort(mach_port_t(s.x[0]));
            if (!thread || !thread->threadPortRefs_) {
                s.x[0] = MACH_SEND_INVALID_DEST;
                return;
            }
            if (int(s.x[1]) != ARM_THREAD_STATE64 || !s.x[2] || !s.x[3] ||
                cpu.load(s.x[3], 4) < ARM_THREAD_STATE64_COUNT) {
                s.x[0] = KERN_INVALID_ARGUMENT;
                return;
            }
            arm_thread_state64_t state{};
            const auto &registers = thread->state_;
            std::copy_n(registers.x.begin(), 29, state.__x);
            state.__fp = registers.x[29];
            state.__lr = registers.x[30];
            state.__sp = registers.sp;
            state.__pc = thread == &cpu ? s.x[30] : registers.pc;
            state.__cpsr = registers.nzcv;
            cpu.write(s.x[2], &state, sizeof(state));
            const mach_msg_type_number_t words = ARM_THREAD_STATE64_COUNT;
            cpu.write(s.x[3], &words, sizeof(words));
            s.x[0] = KERN_SUCCESS;
        }},
        {"_mine_host_arm64_thread_policy_set", [](Cpu &cpu, State &s) {
            auto *thread = cpu.threadForPort(mach_port_t(s.x[0]));
            if (!thread || !thread->threadPortRefs_) { s.x[0] = MACH_SEND_INVALID_DEST; return; }
            const auto flavor = thread_policy_flavor_t(s.x[1]);
            const auto count = mach_msg_type_number_t(s.x[3]);
            const auto words = native_thread_policy_words(flavor);
            integer_t data[THREAD_TIME_CONSTRAINT_POLICY_COUNT]{};
            const void *source = nullptr;
            try {
                const auto length = std::min(count, words) * sizeof(integer_t);
                if (s.x[2] && length) source = cpu.readable(s.x[2], length);
                if (source) std::memcpy(data, source, length);
            } catch (const Error &error) {
                if (error.code != "arm64_data_address") throw;
                s.x[0] = KERN_INVALID_ARGUMENT;
                return;
            }
            const auto [qos, relative] = cpu.effectiveQos(*thread, thread->nativeScheduling_.qos_class,
                                                          thread->nativeScheduling_.qos_relative);
            const auto result = guest_native_thread_set_policy(thread->nativeThreadId_, thread->nativeScheduling_,
                flavor, source ? data : nullptr, count, qos, relative);
            if (std::getenv("MINE_TRACE_THREADS"))
                std::fprintf(stderr, "mine: thread-policy flavor=%d count=%u result=%d\n", flavor, count, result);
            s.x[0] = result;
        }},
        {"_mine_host_arm64_thread_policy_get", [](Cpu &cpu, State &s) {
            auto *thread = cpu.threadForPort(mach_port_t(s.x[0]));
            if (!thread || !thread->threadPortRefs_) { s.x[0] = MACH_SEND_INVALID_DEST; return; }
            const auto flavor = thread_policy_flavor_t(s.x[1]);
            const auto words = native_thread_policy_words(flavor);
            const auto &schedule = thread->nativeScheduling_;
            if (!words) {
                s.x[0] = guest_native_thread_get_policy(thread->nativeThreadId_, schedule, flavor, nullptr,
                                                        nullptr, nullptr);
                return;
            }
            if (!s.x[2] || !s.x[3] || !s.x[4]) { s.x[0] = KERN_INVALID_ARGUMENT; return; }
            try {
                integer_t data[THREAD_TIME_CONSTRAINT_POLICY_COUNT];
                auto *count_address = cpu.writable(s.x[3], sizeof(mach_msg_type_number_t));
                auto *default_address = cpu.writable(s.x[4], sizeof(boolean_t));
                mach_msg_type_number_t count;
                boolean_t get_default;
                std::memcpy(&count, count_address, sizeof(count));
                std::memcpy(&get_default, default_address, sizeof(get_default));
                if (count < words) { s.x[0] = KERN_INVALID_ARGUMENT; return; }
                auto *policy = cpu.writable(s.x[2], words * sizeof(integer_t));
                const auto result = guest_native_thread_get_policy(thread->nativeThreadId_, schedule, flavor,
                                                                   data, &count, &get_default);
                if (result == KERN_SUCCESS) {
                    std::memcpy(policy, data, words * sizeof(integer_t));
                    std::memcpy(count_address, &count, sizeof(count));
                    std::memcpy(default_address, &get_default, sizeof(get_default));
                }
                s.x[0] = result;
            } catch (const Error &error) {
                if (error.code != "arm64_data_address") throw;
                s.x[0] = KERN_INVALID_ARGUMENT;
            }
        }},
        {"_mine_host_arm64_mutex", [](Cpu &cpu, State &s) {
            auto *mutex = s.x[1] ? cpu.writable(s.x[1], sizeof(uint64_t)) : nullptr;
            const int operation = int(s.x[0]), type = int(s.x[2]);
            if (cpu.sharedLease_ && (operation == 2 || operation == 3 || operation == 4)) {
                // Shared-lease path: try only. Contended lock requests a retry
                // on the exclusive path, which may block after dropping the
                // execution lock. Unlock never blocks.
                const int result = operation == 4 ? host_mutex(4, mutex, type)
                                                  : mine::host_mutex_trylock(mutex);
                s.x[0] = result == darwin_errno(EBUSY) ? uint64_t(trySharedRetry) : uint64_t(result);
                return;
            }
            if (operation != 2) {
                s.x[0] = host_mutex(operation, mutex, type);
                return;
            }
            // Uncontended locks never need the execution lease released. The
            // blocking path drops it so a mapping writer cannot be starved by
            // a thread parked in the kernel, but that round trip used to be
            // paid by every QMutex/QReadWriteLock acquisition in the guest.
            const int fast = mutex ? mine::host_mutex_trylock(mutex) : 22;
            if (!fast) {
                s.x[0] = 0;
                return;
            }
            if (fast != darwin_errno(EBUSY)) {
                s.x[0] = fast;
                return;
            }
            if (loaderDepth) {
                s.x[0] = darwin_errno(EDEADLK);
                return;
            }
            s.x[0] = cpu.withoutExecutionLock([&] { return host_mutex(operation, mutex, type); });
        }},
        {"_mine_host_arm64_mutexattr_protocol", [](Cpu &, State &s) {
            s.x[0] = host_mutexattr_protocol(int(s.x[0]));
        }},
        {"_mine_host_arm64_mutex_init_protocol", [](Cpu &cpu, State &s) {
            auto *mutex = s.x[0] ? cpu.writable(s.x[0], sizeof(uint64_t)) : nullptr;
            s.x[0] = host_mutex_init_protocol(mutex, int(s.x[1]), int(s.x[2]));
        }},
        {"_mine_host_arm64_cond", [](Cpu &cpu, State &s) {
            const int operation = int(s.x[0]);
            auto *cond = s.x[1] ? cpu.writable(s.x[1], sizeof(uint64_t)) : nullptr;
            auto *mutex = operation == 7 ? reinterpret_cast<void *>(s.x[2]) :
                          s.x[2] ? cpu.writable(s.x[2], sizeof(uint64_t)) : nullptr;
            const long seconds = s.x[3], nanoseconds = s.x[4];
            const auto *cancel = cpu.cancellationEnabled_ ? &cpu.cancellationRequested_ : nullptr;
            auto perform = [&] { return host_arm_cond(operation, cond, mutex, seconds, nanoseconds, cancel,
                                                      reinterpret_cast<void *>(cpu.guestThread())); };
            const bool wait = operation == 2 || operation == 3 || operation == 6;
            s.x[0] = wait ? (loaderDepth ? darwin_errno(EDEADLK) : cpu.withoutExecutionLock(perform))
                          : perform();
        }},
        {"_mine_host_arm64_rwlock", [](Cpu &cpu, State &s) {
            auto *lock = s.x[1] ? cpu.writable(s.x[1], sizeof(uint64_t)) : nullptr;
            const int operation = int(s.x[0]);
            auto perform = [&] { return host_rwlock(operation, lock); };
            const bool wait = operation == 2 || operation == 4;
            if (!wait)
                s.x[0] = perform();
            else if (loaderDepth) {
                const int error = host_rwlock(operation + 1, lock);
                s.x[0] = error == darwin_errno(EBUSY) ? darwin_errno(EDEADLK) : error;
            } else
                s.x[0] = cpu.withoutExecutionLock(perform);
        }},
        {"_mine_host_arm64_lock_wait", [](Cpu &cpu, State &s) {
            auto *word = cpu.writable(s.x[0], sizeof(uint32_t));
            if (loaderDepth) { s.x[0] = darwin_errno(EDEADLK); return; }
            auto value = cpu.withoutExecutionLock([&] {
                return ::syscall(SYS_futex, word, FUTEX_WAIT_PRIVATE, uint32_t(s.x[1]), nullptr, nullptr, 0);
            });
            s.x[0] = value < 0 && errno != EAGAIN && errno != EINTR ? darwin_errno(errno) : 0;
        }},
        {"_mine_host_arm64_lock_wake", [](Cpu &cpu, State &s) {
            auto *word = cpu.writable(s.x[0], sizeof(uint32_t));
            auto value = ::syscall(SYS_futex, word, FUTEX_WAKE_PRIVATE, 1, nullptr, nullptr, 0);
            s.x[0] = value < 0 ? darwin_errno(errno) : 0;
        }},
        {"_mine_host_arm64_lock_wake_all", [](Cpu &cpu, State &s) {
            auto *word = cpu.writable(s.x[0], sizeof(uint32_t));
            auto value = ::syscall(SYS_futex, word, FUTEX_WAKE_PRIVATE, INT_MAX, nullptr, nullptr, 0);
            s.x[0] = value < 0 ? darwin_errno(errno) : 0;
        }},
        {"_mine_host_arm64_atexit", [](Cpu &, State &s) {
            if (!s.x[0] || !active_loader) {
                s.x[0] = UINT32_MAX;
                return;
            }
            try {
                std::lock_guard lock(active_loader->mutex);
                active_loader->finalizers.push_back({reinterpret_cast<void (*)(void *)>(s.x[0]),
                                                      reinterpret_cast<void *>(s.x[1]),
                                                      reinterpret_cast<void *>(s.x[2]), bool(s.x[3])});
                s.x[0] = 0;
            } catch (const std::bad_alloc &) {
                s.x[0] = UINT32_MAX;
            }
        }},
        {"_mine_host_arm64_authenticate_callback", [](Cpu &cpu, State &s) {
            if (!s.x[0]) return; // A null optional callback has no signature.
            const auto entry = cpu.authenticatePointer(0, s.x[0], 0);
            if (!entry)
                throw Error("arm64_pointer_auth", "ARM64e C callback authentication failed", "program");
            s.x[0] = *entry;
        }},
        {"_mine_host_arm64_finalize", [](Cpu &, State &s) {
            active_loader->finalize(reinterpret_cast<void *>(s.x[0]));
        }},
        {"_mine_host_arm64_execute_header", [](Cpu &, State &s) {
            std::lock_guard lock(active_loader->mutex);
            s.x[0] = active_loader->images.front()->header;
        }},
        {"_mine_host_arm64_image_count", [](Cpu &, State &s) {
            std::lock_guard lock(active_loader->mutex);
            s.x[0] = unsigned(active_loader->images.size());
        }},
        {"_mine_host_arm64_image_header", [](Cpu &, State &s) {
            std::lock_guard lock(active_loader->mutex);
            const auto index = uint32_t(s.x[0]);
            s.x[0] = index < active_loader->images.size() ? active_loader->images[index]->header : 0;
        }},
        {"_mine_host_arm64_image_slide", [](Cpu &, State &s) {
            std::lock_guard lock(active_loader->mutex);
            const auto index = uint32_t(s.x[0]);
            s.x[0] = index < active_loader->images.size() ? active_loader->images[index]->slide : 0;
        }},
        {"_mine_host_arm64_image_name", [](Cpu &cpu, State &s) {
            std::lock_guard lock(active_loader->mutex);
            const auto index = uint32_t(s.x[0]);
            s.x[0] = index < active_loader->images.size()
                ? cpu.internImageString(active_loader->images[index]->file.path.native()) : 0;
        }},
        {"_mine_host_arm64_image_containing", [](Cpu &cpu, State &s) {
            std::lock_guard lock(active_loader->mutex);
            const auto *image = active_loader->image_containing(s.x[0]);
            if (!image) s.x[0] = 0;
            else s.x[0] = s.x[1] ? image->header : cpu.internImageString(image->file.path.native());
        }},
        {"_mine_host_arm64_image_immutable", [](Cpu &, State &s) {
            s.x[0] = active_loader->image_immutable(s.x[0], s.x[1]);
        }},
        {"_mine_host_loaded_signature", [](Cpu &cpu, State &s) {
            marshal(cpu, s, -50, [&] {
                if (!s.x[3]) { s.x[0] = uint64_t(-50); return; }
                const uint64_t guestResult = s.x[3];
                const size_t capacity = s.x[2];
                void *blob = s.x[1] && capacity ? cpu.writable(s.x[1], capacity) : nullptr;
                cpu.writable(guestResult, sizeof(mine_loaded_signature));
                mine_loaded_signature result{};
                const int32_t status = mine_host_loaded_signature(uint32_t(s.x[0]), blob, capacity, &result);
                cpu.write(guestResult, &result, sizeof(result));
                s.x[0] = uint64_t(int64_t(status));
            });
        }},
        {"_mine_host_codesign_verify_detached_cms", [](Cpu &cpu, State &s) {
            marshal(cpu, s, MINE_CODESIGN_INVALID_CMS, [&] {
                if (!s.x[4]) { s.x[0] = MINE_CODESIGN_INVALID_CMS; return; }
                const uint64_t output = s.x[4];
                const size_t cmsSize = s.x[1], directorySize = s.x[3];
                mine_codesign_cms_facts facts{};
                cpu.write(output, &facts, sizeof(facts));
                if (!s.x[0] || !cmsSize || cmsSize > MINE_CODESIGN_MAX_CMS_SIZE ||
                    !s.x[2] || !directorySize || directorySize > MINE_CODESIGN_MAX_DIRECTORY_SIZE) {
                    s.x[0] = MINE_CODESIGN_INVALID_CMS;
                    return;
                }
                const auto *cmsSource = static_cast<const uint8_t *>(cpu.readable(s.x[0], cmsSize));
                const auto *directorySource = static_cast<const uint8_t *>(cpu.readable(s.x[2], directorySize));
                const std::vector<uint8_t> cms(cmsSource, cmsSource + cmsSize);
                const std::vector<uint8_t> directory(directorySource, directorySource + directorySize);
                auto verify = [&] {
                    return mine_host_codesign_verify_detached_cms(cms.data(), cms.size(),
                                                                 directory.data(), directory.size(), &facts);
                };
                const int32_t status = loaderDepth ? verify() : cpu.withoutExecutionLock(verify);
                if (!status) cpu.write(output, &facts, sizeof(facts));
                s.x[0] = uint64_t(int64_t(status));
            });
        }},
        {"_mine_host_arm64_program_sdk_at_least", [](Cpu &, State &s) {
            if (uint32_t(s.x[0]) == UINT32_MAX)
                throw Error("dyld_version_set", "unknown dyld release-set query");
            std::lock_guard lock(active_loader->mutex);
            const auto &main = active_loader->images.front()->file;
            s.x[0] = uint32_t(s.x[0]) == main.platform && main.sdk && main.sdk >= uint32_t(s.x[1]);
        }},
        {"_mine_host_arm64_unwind_sections", [](Cpu &cpu, State &s) {
            dyld_unwind_sections info{};
            auto address = s.x[0];
            s.x[0] = false;
            if (s.x[1]) {
                s.x[0] = active_loader->find_unwind_sections(address, info);
                cpu.write(s.x[1], &info, sizeof(info));
            }
        }},
        {"_mine_host_arm64_dladdr", [](Cpu &cpu, State &s) {
            auto address = s.x[0];
            s.x[0] = 0;
            if (!s.x[1]) return;
            std::lock_guard lock(active_loader->mutex);
            uint64_t info[4]{};
            if (const auto *image = active_loader->image_containing(address)) {
                const auto [name, symbol] = image->symbol_at_address(address);
                info[0] = cpu.internImageString(image->file.path.native());
                info[1] = image->header;
                info[2] = name ? cpu.internImageString(name) : 0;
                info[3] = symbol;
                s.x[0] = 1;
            }
            cpu.write(s.x[1], info, sizeof(info));
        }},
        {"_mine_host_arm64_register_add_image", [](Cpu &, State &s) {
            active_loader->register_add_image(reinterpret_cast<Loader::ImageCallback>(s.x[0]));
        }},
        {"_mine_host_arm64_register_remove_image", [](Cpu &, State &s) {
            active_loader->register_remove_image(reinterpret_cast<Loader::ImageCallback>(s.x[0]));
        }},
        {"_mine_host_arm64_objc_notify_register", [](Cpu &, State &s) {
            active_loader->register_objc(reinterpret_cast<Loader::ObjcMapped>(s.x[0]),
                                         reinterpret_cast<Loader::ObjcImage>(s.x[1]),
                                         reinterpret_cast<Loader::ObjcImage>(s.x[2]));
        }},
        {"_mine_host_arm64_dlopen", [](Cpu &cpu, State &s) {
            withLoader(cpu, s, 0, [&] {
                const char *path = s.x[0] ? cpu.cString(s.x[0]).data() : nullptr;
                // The guest wrapper tail-calls this adapter, preserving the
                // caller that supplies the dyld @loader_path search context.
                return reinterpret_cast<uintptr_t>(active_loader->open(path, int(s.x[1]), s.x[30]));
            });
        }},
        {"_mine_host_arm64_dlsym", [](Cpu &cpu, State &s) {
            withLoader(cpu, s, 0, [&] {
                const auto name = cpu.cString(s.x[1]);
                return reinterpret_cast<uintptr_t>(active_loader->symbol(reinterpret_cast<void *>(s.x[0]),
                                                                          name.data(), s.x[2] != 0,
                                                                          s.x[30]));
            });
        }},
        {"_mine_host_arm64_dlclose", [](Cpu &cpu, State &s) {
            withLoader(cpu, s, UINT32_MAX, [&] {
                return uint32_t(active_loader->close(reinterpret_cast<void *>(s.x[0])));
            });
        }},
        {"_mine_host_arm64_dlerror", [](Cpu &cpu, State &s) { s.x[0] = cpu.takeLoaderError(); }},
        {"_mine_host_arm64_executable_path", [](Cpu &cpu, State &s) {
            auto &path = active_loader->executable.native();
            auto length = uint32_t(path.size() + 1);
            uint32_t capacity;
            cpu.read(s.x[1], &capacity, sizeof(capacity));
            if (!s.x[0] || capacity < length) {
                cpu.write(s.x[1], &length, sizeof(length));
                s.x[0] = UINT32_MAX;
                return;
            }
            cpu.write(s.x[0], path.c_str(), length);
            s.x[0] = 0;
        }},
        {"_mine_host_arm64_memcpy", [](Cpu &cpu, State &s) {
            if (s.x[2])
                std::memcpy(cpu.writable(s.x[0], s.x[2]), cpu.readable(s.x[1], s.x[2]), s.x[2]);
        }},
        {"_mine_host_arm64_memmove", [](Cpu &cpu, State &s) {
            if (s.x[2])
                std::memmove(cpu.writable(s.x[0], s.x[2]), cpu.readable(s.x[1], s.x[2]), s.x[2]);
        }},
        {"_mine_host_arm64_memset", [](Cpu &cpu, State &s) {
            if (s.x[2]) std::memset(cpu.writable(s.x[0], s.x[2]), int(s.x[1]), s.x[2]);
        }},
        {"_mine_host_arm64_memcmp", [](Cpu &cpu, State &s) {
            int value = s.x[2] ? std::memcmp(cpu.readable(s.x[0], s.x[2]), cpu.readable(s.x[1], s.x[2]), s.x[2]) : 0;
            s.x[0] = uint32_t(value);
        }},
        {"_mine_host_arm64_layout_equations", [](Cpu &cpu, State &s) {
            marshal(cpu, s, -1, [&] {
                const size_t variables = s.x[0];
                const uint64_t output = s.x[5];
                const auto input = layoutArray<layout::EquationView>(cpu, s.x[1], s.x[2]);
                const auto coefficients = layoutArray<layout::Term>(cpu, s.x[3], s.x[4]);
                s.x[0] = uint64_t(-1);
                if (variables > PTRDIFF_MAX / sizeof(double) || output % alignof(double)) return;
                if (variables) cpu.writable(output, variables * sizeof(double));
                for (const auto &row : input) {
                    if (row.first > coefficients.size() || row.count > coefficients.size() - row.first ||
                        row.relation < -1 || row.relation > 1 ||
                        (row.priority < 1000 ? row.error >= variables : row.error != SIZE_MAX)) return;
                }
                for (const auto &term : coefficients)
                    if (term.variable >= variables) return;
                std::vector<layout::EquationView> rows(input.begin(), input.end());
                layout::Terms terms(coefficients.begin(), coefficients.end());
                layout::Row values;
                auto solve = [&] {
                    layout::System system(variables, {}, {});
                    for (const auto &row : rows) {
                        auto first = terms.begin() + row.first;
                        system.addBounds({layout::Terms(first, first + row.count), int(row.relation),
                                          row.constant, row.priority}, row.error);
                    }
                    return system.solveLocal(values);
                };
                const bool feasible = loaderDepth ? solve() : cpu.withoutExecutionLock(solve);
                if (feasible) cpu.write(output, values.data(), values.size() * sizeof(double));
                s.x[0] = feasible;
            });
        }},
        {"_mine_host_arm64_layout_solve", [](Cpu &cpu, State &s) {
            marshal(cpu, s, -1, [&] {
                const size_t variables = s.x[0];
                const auto output = s.x[5];
                const auto rows = layoutArray<layout::BoundView>(cpu, s.x[1], s.x[2]);
                const auto priorities = layoutArray<layout::PriorityView>(cpu, s.x[3], s.x[4]);
                s.x[0] = uint64_t(-1);
                if (variables > PTRDIFF_MAX / sizeof(double) || output % alignof(double)) return;
                if (variables) cpu.writable(output, variables * sizeof(double));
                std::vector<layout::Bound> bounds;
                layout::Priorities tiers;
                bounds.reserve(rows.size());
                for (const auto &row : rows) {
                    const auto terms = layoutArray<layout::Term>(cpu, row.terms, row.count);
                    for (const auto &term : terms)
                        if (term.variable >= variables) return;
                    bounds.push_back({{terms.begin(), terms.end()}, row.limit});
                }
                for (const auto &tier : priorities) {
                    const auto errors = layoutArray<size_t>(cpu, tier.errors, tier.count);
                    for (const auto error : errors)
                        if (error >= variables) return;
                    tiers[tier.priority].assign(errors.begin(), errors.end());
                }
                // Guest threads can decode and deliver input while the numerical
                // solver uses its private snapshot. Revalidate the output on return.
                layout::System system(variables, std::move(bounds), std::move(tiers));
                layout::Row values;
                auto solve = [&] { return system.solveLocal(values); };
                const bool feasible = loaderDepth ? solve() : cpu.withoutExecutionLock(solve);
                if (feasible) cpu.write(output, values.data(), values.size() * sizeof(double));
                s.x[0] = feasible;
            });
        }},
        {"_mine_host_arm64_stdio_init", [](Cpu &cpu, State &s) {
            auto *input = streamPointer(cpu, s.x[0]);
            auto *output = streamPointer(cpu, s.x[1]);
            auto *error = streamPointer(cpu, s.x[2]);
            if (!input || !output || !error) { setError(cpu, EFAULT); s.x[0] = UINT64_MAX; return; }
            s.x[0] = withDarwinErrno(cpu, [&] { return attach_standard_streams(input, output, error); });
        }},
        {"_mine_host_arm64_fopen", [](Cpu &cpu, State &s) {
            auto path = s.x[0] ? cpu.cString(s.x[0]).data() : nullptr;
            const auto mode = cpu.cString(s.x[1]).data();
            const int fd = s.x[2], operation = s.x[3];
            s.x[0] = attachStream(cpu, [&](auto *stream) { return open_stream(path, mode, fd, operation, stream); });
        }},
        {"_mine_host_arm64_fmemopen", [](Cpu &cpu, State &s) {
            const char *mode = s.x[2] ? cpu.cString(s.x[2]).data() : nullptr;
            const size_t size = s.x[1];
            void *buffer = nullptr;
            if (mode && size && s.x[0]) {
                buffer = *mode == 'r' && !std::strchr(mode, '+')
                    ? const_cast<void *>(cpu.readable(s.x[0], size)) : cpu.writable(s.x[0], size);
            }
            s.x[0] = attachStream(cpu, [&](auto *stream) { return open_memory_stream(buffer, size, mode, stream); });
        }},
        {"_mine_host_arm64_fclose", [](Cpu &cpu, State &s) {
            auto *stream = streamPointer(cpu, s.x[0]);
            int result = withDarwinErrno(cpu, [&] { return close_stream(stream); });
            if (cpu.process_.openStreams.erase(s.x[0])) cpu.release(s.x[0]);
            s.x[0] = uint32_t(result);
        }},
        {"_mine_host_arm64_freopen", [](Cpu &cpu, State &s) {
            const char *path = s.x[0] ? cpu.cString(s.x[0]).data() : nullptr;
            const char *mode = cpu.cString(s.x[1]).data();
            const auto address = s.x[2];
            auto *stream = streamPointer(cpu, address);
            bool closed = false;
            const int error = withDarwinErrno(cpu, [&] { return reopen_stream(path, mode, stream, closed); });
            if (closed && cpu.process_.openStreams.erase(address)) cpu.release(address);
            s.x[0] = error ? 0 : address;
        }},
        {"_mine_host_arm64_pclose", [](Cpu &cpu, State &s) {
            const auto address = s.x[0];
            auto *stream = streamPointer(cpu, address);
            bool closed = false;
            const int status = withDarwinErrno(cpu, [&] { return close_pipe_stream(stream, closed); });
            if (closed && cpu.process_.openStreams.erase(address)) cpu.release(address);
            s.x[0] = uint32_t(status);
        }},
        {"_mine_host_arm64_fbuffer", [](Cpu &cpu, State &s) {
            auto *stream = streamPointer(cpu, s.x[0]);
            char *buffer = s.x[1] && s.x[3] ? static_cast<char *>(cpu.writable(s.x[1], s.x[3])) : nullptr;
            s.x[0] = withDarwinErrno(cpu, [&] { return set_stream_buffer(stream, buffer, int(s.x[2]), s.x[3]); });
        }},
        {"_mine_host_arm64_system", [](Cpu &cpu, State &s) {
            using System = int (*)(const char *);
            static auto invoke = reinterpret_cast<System>(process_symbol("_mine_host_system"));
            std::string command = s.x[0] ? std::string(cpu.cString(s.x[0])) : std::string();
            const char *text = s.x[0] ? command.c_str() : nullptr;
            const auto run = [&] { return invoke(text); };
            s.x[0] = withDarwinErrno(cpu, [&] { return loaderDepth ? run() : cpu.withoutExecutionLock(run); });
        }},
        {"_mine_host_arm64_fread", [](Cpu &cpu, State &s) {
            size_t bytes;
            if (__builtin_mul_overflow(s.x[1], s.x[2], &bytes)) {
                setError(cpu, EOVERFLOW);
                s.x[0] = 0;
                return;
            }
            auto *data = bytes ? cpu.writable(s.x[0], bytes) : nullptr;
            auto *stream = streamPointer(cpu, s.x[3]);
            s.x[0] = withDarwinErrno(cpu, [&] { return read_stream(data, s.x[1], s.x[2], stream); });
        }},
        {"_mine_host_arm64_fwrite", [](Cpu &cpu, State &s) {
            size_t bytes;
            if (__builtin_mul_overflow(s.x[1], s.x[2], &bytes)) {
                setError(cpu, EOVERFLOW);
                s.x[0] = 0;
                return;
            }
            auto *data = bytes ? cpu.readable(s.x[0], bytes) : nullptr;
            auto *stream = streamPointer(cpu, s.x[3]);
            s.x[0] = withDarwinErrno(cpu, [&] { return write_stream(data, s.x[1], s.x[2], stream); });
        }},
        {"_mine_host_arm64_fflush", [](Cpu &cpu, State &s) {
            auto *stream = streamPointer(cpu, s.x[0]);
            s.x[0] = withDarwinErrno(cpu, [&] { return flush_stream(stream); });
        }},
        {"_mine_host_arm64_fstatus", [](Cpu &cpu, State &s) {
            auto *stream = streamPointer(cpu, s.x[0]);
            s.x[0] = withDarwinErrno(cpu, [&] { return stream_status(stream, int(s.x[1])); });
        }},
        {"_mine_host_arm64_fcharacter", [](Cpu &cpu, State &s) {
            auto *stream = streamPointer(cpu, s.x[0]);
            const int value = s.x[1], operation = s.x[2];
            s.x[0] = uint32_t(withDarwinErrno(cpu, [&] {
                // A FILE-backed pipe can wait for another guest thread. Only
                // the host I/O runs without the guest execution lease.
                auto transfer = [&] { return stream_character(stream, value, operation); };
                int result = loaderDepth ? transfer() : cpu.withoutExecutionLock(transfer);
                sync_stream_character_status(stream);
                return result;
            }));
        }},
        {"_mine_host_arm64_wide_stream", [](Cpu &cpu, State &s) {
            marshal(cpu, s, -1, [&] {
                auto *stream = streamPointer(cpu, s.x[0]);
                s.x[0] = withDarwinErrno(cpu, [&] {
                    return stream_wide_character(stream, int(s.x[1]), int(s.x[2]),
                                                 reinterpret_cast<void *>(s.x[3]));
                });
            });
        }},
        {"_mine_host_arm64_vswprintf", translatedWideFormat},
        {"_mine_host_arm64_fposition", [](Cpu &cpu, State &s) {
            auto *stream = streamPointer(cpu, s.x[0]);
            s.x[0] = withDarwinErrno(cpu, [&] { return stream_position(stream, int(s.x[1]), int64_t(s.x[2]), int(s.x[3])); });
        }},
        {"_mine_host_arm64_strlen", [](Cpu &cpu, State &s) { s.x[0] = cpu.cString(s.x[0]).size(); }},
        {"_mine_host_arm64_current_locale", [](Cpu &, State &s) {
            s.x[0] = reinterpret_cast<uintptr_t>(current_locale_token());
        }},
        {"_mine_host_arm64_strcoll", [](Cpu &cpu, State &s) {
            using Compare = int (*)(const char *, const char *, void *);
            static auto compare = reinterpret_cast<Compare>(character_symbol("_mine_host_strcoll"));
            const auto *left = cpu.cString(s.x[0]).data(), *right = cpu.cString(s.x[1]).data();
            s.x[0] = withDarwinErrno(cpu, [&] { return compare(left, right, reinterpret_cast<void *>(s.x[2])); });
        }},
        {"_mine_host_arm64_wcscoll", [](Cpu &cpu, State &s) {
            marshal(cpu, s, 0, [&] {
                using Compare = int (*)(const wchar_t *, const wchar_t *, void *);
                static const auto compare = reinterpret_cast<Compare>(character_symbol("_mine_host_wcscoll"));
                const auto left = wideString(cpu, s.x[0]);
                const auto right = wideString(cpu, s.x[1]);
                s.x[0] = withDarwinErrno(cpu, [&] {
                    return compare(left.data(), right.data(), reinterpret_cast<void *>(s.x[2]));
                });
            });
        }},
        {"_mine_host_arm64_wcsxfrm", [](Cpu &cpu, State &s) {
            marshal(cpu, s, 0, [&] {
                using Transform = size_t (*)(wchar_t *, const wchar_t *, size_t, void *);
                static const auto transform = reinterpret_cast<Transform>(character_symbol("_mine_host_wcsxfrm"));
                const size_t count = s.x[2];
                if (count > PTRDIFF_MAX / sizeof(wchar_t)) { setError(cpu, EOVERFLOW); s.x[0] = 0; return; }
                const auto input = wideString(cpu, s.x[1]);
                auto *output = count ? static_cast<wchar_t *>(cpu.writable(s.x[0], count * sizeof(wchar_t))) : nullptr;
                s.x[0] = withDarwinErrno(cpu, [&] {
                    return transform(output, input.data(), count, reinterpret_cast<void *>(s.x[3]));
                });
            });
        }},
        {"_mine_host_arm64_classify", [](Cpu &, State &s) {
            using Classify = unsigned (*)(int, int, void *);
            static const auto classify = reinterpret_cast<Classify>(character_symbol("_mine_host_classify"));
            s.x[0] = classify(int(s.x[0]), int(s.x[1]), reinterpret_cast<void *>(s.x[2]));
        }},
        {"_mine_host_arm64_case", [](Cpu &, State &s) {
            using Case = int (*)(int, int, int, void *);
            static const auto convert = reinterpret_cast<Case>(character_symbol("_mine_host_case"));
            s.x[0] = convert(int(s.x[0]), int(s.x[1]), int(s.x[2]), reinterpret_cast<void *>(s.x[3]));
        }},
        {"_mine_host_arm64_wcwidth", [](Cpu &, State &s) {
            using Width = int (*)(wchar_t, void *);
            static const auto width = reinterpret_cast<Width>(character_symbol("_mine_host_wcwidth"));
            s.x[0] = width(wchar_t(s.x[0]), reinterpret_cast<void *>(s.x[1]));
        }},
        {"_mine_host_arm64_mb_cur_max", [](Cpu &cpu, State &s) {
            using Max = int (*)(void *);
            static const auto max = reinterpret_cast<Max>(locale_symbol("_mine_host_mb_cur_max"));
            s.x[0] = withDarwinErrno(cpu, [&] { return max(reinterpret_cast<void *>(s.x[0])); });
        }},
        {"_mine_host_arm64_mbrtowc", [](Cpu &cpu, State &s) {
            marshal(cpu, s, -1, [&] {
                using Convert = size_t (*)(wchar_t *, const char *, size_t, void *, void *, unsigned);
                static const auto convert = reinterpret_cast<Convert>(multibyte_symbol("_mine_host_mbrtowc"));
                void *state = conversionState(cpu, s.x[3]);
                void *locale = reinterpret_cast<void *>(s.x[4]);
                const unsigned slot = s.x[5];
                const uint64_t input = s.x[1];
                const size_t count = s.x[2];
                wchar_t value = 0;
                const auto result = withDarwinErrno(cpu, [&]() -> size_t {
                    if (!input || !count)
                        return convert(&value, reinterpret_cast<const char *>(input), count, state, locale, slot);
                    size_t consumed = 0;
                    while (consumed < count) {
                        const uint64_t position = input + consumed;
                        const auto range = cpu.region(position, 1, Read);
                        const size_t bytes = std::min(count - consumed, size_t(range.end - position));
                        const auto *text = static_cast<const char *>(cpu.readable(position, bytes));
                        const size_t used = convert(&value, text, bytes, state, locale, slot);
                        if (used != size_t(-2))
                            return used == size_t(-1) || !used ? used : consumed + used;
                        consumed += bytes;
                    }
                    return size_t(-2);
                });
                if (input && s.x[0] && result != size_t(-1) && result != size_t(-2))
                    cpu.write(s.x[0], &value, sizeof(value));
                s.x[0] = result;
            });
        }},
        {"_mine_host_arm64_wcrtomb", [](Cpu &cpu, State &s) {
            marshal(cpu, s, -1, [&] {
                using Convert = size_t (*)(char *, wchar_t, void *, void *, unsigned);
                static const auto convert = reinterpret_cast<Convert>(multibyte_symbol("_mine_host_wcrtomb"));
                void *state = conversionState(cpu, s.x[2]);
                char bytes[MB_LEN_MAX];
                const auto result = withDarwinErrno(cpu, [&] {
                    return convert(s.x[0] ? bytes : nullptr, wchar_t(s.x[1]), state,
                                   reinterpret_cast<void *>(s.x[3]), unsigned(s.x[4]));
                });
                if (s.x[0] && result != size_t(-1)) cpu.write(s.x[0], bytes, result);
                s.x[0] = result;
            });
        }},
        {"_mine_host_arm64_mbsinit", [](Cpu &cpu, State &s) {
            marshal(cpu, s, 0, [&] {
                using Initial = int (*)(const void *, void *);
                static const auto initial = reinterpret_cast<Initial>(multibyte_symbol("_mine_host_mbsinit"));
                const void *state = s.x[0] ? cpu.readable(s.x[0], 128) : nullptr;
                s.x[0] = uint64_t(int64_t(withDarwinErrno(cpu, [&] {
                    return initial(state, reinterpret_cast<void *>(s.x[1]));
                })));
            });
        }},
        {"_mine_host_arm64_mbsnrtowcs", [](Cpu &cpu, State &s) {
            marshal(cpu, s, -1, [&] {
                using Convert = size_t (*)(wchar_t *, const char **, size_t, size_t, void *, void *, unsigned);
                static const auto convert = reinterpret_cast<Convert>(multibyte_symbol("_mine_host_mbsnrtowcs"));
                uint64_t position;
                cpu.read(s.x[1], &position, sizeof(position));
                if (s.x[0]) cpu.writable(s.x[1], sizeof(position));
                void *state = conversionState(cpu, s.x[4]);
                void *locale = reinterpret_cast<void *>(s.x[5]);
                const unsigned slot = s.x[6];
                const auto result = withDarwinErrno(cpu, [&]() -> size_t {
                    size_t left = s.x[2], converted = 0;
                    uint64_t characterStart = position;
                    if (!left || (s.x[0] && !s.x[3])) {
                        const auto *text = reinterpret_cast<const char *>(position);
                        wchar_t value;
                        return convert(&value, &text, 0, 0, state, locale, slot);
                    }
                    while (left && (!s.x[0] || converted < s.x[3])) {
                        const auto range = cpu.region(position, 1, Read);
                        const size_t bytes = std::min(left, size_t(range.end - position));
                        const auto *text = static_cast<const char *>(cpu.readable(position, bytes));
                        const char *next = text;
                        wchar_t value = 0;
                        // A single scalar gives us an exact source cursor even
                        // for count-only calls, partial input and mapping edges.
                        const size_t used = convert(&value, &next, bytes, 1, state, locale, slot);
                        if (used == size_t(-1)) { position = characterStart; return used; }
                        if (!next) {
                            if (s.x[0]) cpu.write(s.x[0] + converted * sizeof(value), &value, sizeof(value));
                            position = 0;
                            return converted;
                        }
                        const size_t consumed = size_t(next - text);
                        position += consumed;
                        left -= consumed;
                        if (used) {
                            if (s.x[0]) cpu.write(s.x[0] + converted * sizeof(value), &value, sizeof(value));
                            converted += used;
                            characterStart = position;
                        }
                    }
                    return converted;
                });
                if (s.x[0]) cpu.write(s.x[1], &position, sizeof(position));
                s.x[0] = result;
            });
        }},
        {"_mine_host_arm64_wcsnrtombs", [](Cpu &cpu, State &s) {
            marshal(cpu, s, -1, [&] {
                using Convert = size_t (*)(char *, const wchar_t **, size_t, size_t, void *, void *, unsigned);
                static const auto convert = reinterpret_cast<Convert>(multibyte_symbol("_mine_host_wcsnrtombs"));
                uint64_t position;
                cpu.read(s.x[1], &position, sizeof(position));
                if (s.x[0]) cpu.writable(s.x[1], sizeof(position));
                void *state = conversionState(cpu, s.x[4]);
                void *locale = reinterpret_cast<void *>(s.x[5]);
                const unsigned slot = s.x[6];
                const auto result = withDarwinErrno(cpu, [&]() -> size_t {
                    size_t left = s.x[2], converted = 0;
                    if (!left || (s.x[0] && !s.x[3])) {
                        const auto *text = reinterpret_cast<const wchar_t *>(position);
                        char bytes[MB_LEN_MAX];
                        return convert(bytes, &text, 0, 0, state, locale, slot);
                    }
                    while (left && (!s.x[0] || converted < s.x[3])) {
                        wchar_t value;
                        cpu.read(position, &value, sizeof(value));
                        const wchar_t *next = &value;
                        char bytes[MB_LEN_MAX];
                        const size_t capacity = s.x[0] ? std::min(s.x[3] - converted, sizeof(bytes)) : sizeof(bytes);
                        const size_t used = convert(bytes, &next, 1, capacity, state, locale, slot);
                        if (used == size_t(-1)) return used;
                        if (!next) {
                            if (s.x[0]) cpu.write(s.x[0] + converted, bytes, 1);
                            position = 0;
                            return converted;
                        }
                        if (!used) break; // No room: shared converter restores its state.
                        if (s.x[0]) cpu.write(s.x[0] + converted, bytes, used);
                        position += sizeof(value);
                        --left;
                        converted += used;
                    }
                    return converted;
                });
                if (s.x[0]) cpu.write(s.x[1], &position, sizeof(position));
                s.x[0] = result;
            });
        }},
        {"_mine_host_arm64_mbreset", [](Cpu &cpu, State &s) {
            using Reset = int (*)(void *, unsigned);
            static const auto reset = reinterpret_cast<Reset>(multibyte_symbol("_mine_host_mbreset"));
            s.x[0] = uint64_t(int64_t(withDarwinErrno(cpu, [&] {
                return reset(reinterpret_cast<void *>(s.x[0]), unsigned(s.x[1]));
            })));
        }},
        {"_mine_host_arm64_querylocale", [](Cpu &cpu, State &s) {
            using Query = const char *(*)(int, void *);
            static const auto query = reinterpret_cast<Query>(locale_symbol("_mine_host_querylocale"));
            const auto *name = withDarwinErrno(cpu, [&] { return query(int(s.x[0]), reinterpret_cast<void *>(s.x[1])); });
            s.x[0] = name ? cpu.internImageString(name) : 0;
        }},
        {"_mine_host_arm64_umask", [](Cpu &,State &s) {s.x[0]=::umask(unsigned(s.x[0]));}},
        {"_mine_host_arm64_localeconv", [](Cpu &cpu,State &s) {
            marshal(cpu,s,-1,[&] {
                struct Wire {uint64_t strings[10];char values[16];};
                using Lookup=const void *(*)(void *);
                static auto lookup=reinterpret_cast<Lookup>(locale_symbol("_mine_host_localeconv"));
                auto *out=outputPointer<Wire>(cpu,s.x[1]);
                const void *raw=lookup(reinterpret_cast<void *>(s.x[0]));
                if(!raw||!out){s.x[0]=UINT64_MAX;return;}
                Wire result;std::memcpy(&result,raw,sizeof(result));
                for(auto &ptr:result.strings)if(ptr)ptr=cpu.internImageString(reinterpret_cast<const char *>(ptr));
                *out=result;s.x[0]=0;
            });
        }},
        {"_mine_host_arm64_openlog", [](Cpu &cpu, State &s) {
            using OpenLog = void (*)(const char *, int, int);
            static const auto openLog = reinterpret_cast<OpenLog>(bridge_symbol("_mine_host_openlog"));
            const auto identity = s.x[0] ? cpu.cString(s.x[0]) : std::string_view{};
            openLog(s.x[0] ? identity.data() : nullptr, int(s.x[1]), int(s.x[2]));
        }},
        {"_mine_host_arm64_closelog", [](Cpu &, State &) {
            static const auto closeLog = reinterpret_cast<void (*)()>(bridge_symbol("_mine_host_closelog"));
            closeLog();
        }},
        {"_mine_host_arm64_setlogmask", [](Cpu &, State &s) {
            static const auto setMask = reinterpret_cast<int (*)(int)>(bridge_symbol("_mine_host_setlogmask"));
            s.x[0] = setMask(int(s.x[0]));
        }},
        {"_mine_host_arm64_syslog", [](Cpu &cpu, State &s) {
            using Syslog = void (*)(int, const char *);
            static const auto logMessage = reinterpret_cast<Syslog>(bridge_symbol("_mine_host_syslog"));
            auto text = std::string(cpu.cString(s.x[1]));
            int priority = int(s.x[0]);
            cpu.withoutExecutionLock([&] { logMessage(priority, text.c_str()); });
        }},
        {"_mine_host_arm64_langinfo", [](Cpu &cpu, State &s) {
            using Info = char *(*)(int, void *);
            static const auto info = reinterpret_cast<Info>(locale_symbol("_mine_host_langinfo"));
            const auto *result = withDarwinErrno(cpu, [&] { return info(int(s.x[0]), reinterpret_cast<void *>(s.x[1])); });
            s.x[0] = result ? cpu.internImageString(result) : 0;
        }},
        {"_mine_host_arm64_newlocale", [](Cpu &cpu, State &s) {
            const auto *name = s.x[1] ? cpu.cString(s.x[1]).data() : nullptr;
            auto *locale = withDarwinErrno(cpu, [&] {
                return guest_newlocale(int(s.x[0]), name, reinterpret_cast<void *>(s.x[2]));
            });
            s.x[0] = reinterpret_cast<uintptr_t>(locale);
        }},
        {"_mine_host_arm64_duplocale", [](Cpu &cpu, State &s) {
            s.x[0] = reinterpret_cast<uintptr_t>(withDarwinErrno(cpu, [&] {
                return guest_duplocale(reinterpret_cast<void *>(s.x[0]));
            }));
        }},
        {"_mine_host_arm64_freelocale", [](Cpu &cpu, State &s) {
            s.x[0] = int64_t(withDarwinErrno(cpu, [&] {
                return guest_freelocale(reinterpret_cast<void *>(s.x[0]));
            }));
        }},
        {"_mine_host_arm64_uselocale", [](Cpu &cpu, State &s) {
            s.x[0] = reinterpret_cast<uintptr_t>(withDarwinErrno(cpu, [&] {
                return guest_uselocale(reinterpret_cast<void *>(s.x[0]));
            }));
        }},
        {"_mine_host_arm64_catopen", [](Cpu &cpu, State &s) {
            using Open = void *(*)(const char *, int);
            static const auto open = reinterpret_cast<Open>(catalog_symbol("_mine_host_catopen"));
            const std::string name = s.x[0] ? std::string(cpu.cString(s.x[0])) : std::string{};
            const bool named = s.x[0] != 0;
            const int mode = int(s.x[1]);
            auto *catalog = withDarwinErrno(cpu, [&] {
                return cpu.withoutExecutionLock([&] { return open(named ? name.c_str() : nullptr, mode); });
            });
            if (reinterpret_cast<uintptr_t>(catalog) == UINT64_MAX) { s.x[0] = UINT64_MAX; return; }
            const uint64_t token = cpu.process_.nextCatalog++;
            cpu.process_.catalogs.emplace(token, catalog);
            s.x[0] = token;
        }},
        {"_mine_host_arm64_catgets", [](Cpu &cpu, State &s) {
            using Get = const char *(*)(void *, int, int, const char *);
            static const auto get = reinterpret_cast<Get>(catalog_symbol("_mine_host_catgets"));
            auto entry = cpu.process_.catalogs.find(s.x[0]);
            if (entry == cpu.process_.catalogs.end()) { s.x[0] = s.x[3]; return; }
            const char *found = get(entry->second, int(s.x[1]), int(s.x[2]), nullptr);
            s.x[0] = found ? cpu.internImageString(found) : s.x[3];
        }},
        {"_mine_host_arm64_catclose", [](Cpu &cpu, State &s) {
            static const auto close = reinterpret_cast<int (*)(void *)>(catalog_symbol("_mine_host_catclose"));
            auto entry = cpu.process_.catalogs.find(s.x[0]);
            if (entry == cpu.process_.catalogs.end()) { setError(cpu, EBADF); s.x[0] = UINT64_MAX; return; }
            s.x[0] = withDarwinErrno(cpu, [&] { return close(entry->second); });
            cpu.process_.catalogs.erase(entry);
        }},
        {"_mine_host_arm64_strxfrm", [](Cpu &cpu, State &s) {
            using Transform = size_t (*)(char *, const char *, size_t, void *);
            static const auto transform = reinterpret_cast<Transform>(character_symbol("_mine_host_strxfrm"));
            auto *out = s.x[2] ? static_cast<char *>(cpu.writable(s.x[0], s.x[2])) : nullptr;
            const auto *text = cpu.cString(s.x[1]).data();
            s.x[0] = withDarwinErrno(cpu, [&] { return transform(out, text, s.x[2], reinterpret_cast<void *>(s.x[3])); });
        }},
        {"_mine_host_arm64_strtof_l", [](Cpu &cpu, State &s) {
            using Parse = float (*)(const char *, char **, void *);
            static const auto parse = reinterpret_cast<Parse>(character_symbol("_mine_host_strtof"));
            const auto *text = cpu.cString(s.x[0]).data();
            parseNumber(cpu, s, text, [&](char **end) {
                return std::bit_cast<uint32_t>(withDarwinErrno(cpu, [&] { return parse(text, end, reinterpret_cast<void *>(s.x[2])); }));
            });
        }},
        {"_mine_host_arm64_locale_integer", [](Cpu &cpu, State &s) {
            using Signed = long (*)(const char *, char **, int, void *);
            using Unsigned = unsigned long (*)(const char *, char **, int, void *);
            static const auto sign = reinterpret_cast<Signed>(character_symbol("_mine_host_strtol"));
            static const auto unsign = reinterpret_cast<Unsigned>(character_symbol("_mine_host_strtoul"));
            const auto *text = cpu.cString(s.x[0]).data();
            auto *locale = reinterpret_cast<void *>(s.x[3]);
            const int base = int(s.x[2]);
            parseNumber(cpu, s, text, [&](char **end) { return withDarwinErrno(cpu, [&] {
                return s.x[4] ? static_cast<uint64_t>(sign(text, end, base, locale)) : unsign(text, end, base, locale);
            }); });
        }},
        {"_mine_host_arm64_locale_printf_check", [](Cpu &cpu, State &s) {
            s.x[0] = int64_t(withDarwinErrno(cpu, [&] {
                return guest_locale_printf_check(reinterpret_cast<void *>(s.x[0]));
            }));
        }},
        {"_mine_host_arm64_strtod_l", [](Cpu &cpu, State &s) {
            const uint64_t input = s.x[0], output = s.x[1];
            const auto *text = cpu.cString(input).data();
            if (output) cpu.writable(output, sizeof(uint64_t));
            char *end = const_cast<char *>(text);
            const double result = withDarwinErrno(cpu, [&] {
                return guest_strtod_l(text, &end, reinterpret_cast<void *>(s.x[2]));
            });
            if (output) {
                const uint64_t address = input + uint64_t(end - text);
                cpu.write(output, &address, sizeof(address));
            }
            s.x[0] = std::bit_cast<uint64_t>(result);
        }},
        {"_mine_host_arm64_thread_get_schedule", [](Cpu &cpu, State &s) {
            auto *thread = cpu.threadFor(s.x[0]);
            if (!thread || !s.x[1]) { s.x[0] = thread ? 22 : 3; return; }
            cpu.writable(s.x[1], sizeof(mine_thread_schedule));
            mine_thread_schedule schedule{};
            const int error = guest_native_thread_get_schedule(thread->nativeThreadId_,
                                                               &thread->nativeScheduling_, &schedule);
            if (!error) cpu.write(s.x[1], &schedule, sizeof(schedule));
            s.x[0] = error;
        }},
        {"_mine_host_arm64_thread_set_schedule", [](Cpu &cpu, State &s) {
            auto *thread = cpu.threadFor(s.x[0]);
            if (!thread || !s.x[1]) { s.x[0] = thread ? 22 : 3; return; }
            mine_thread_schedule schedule{};
            cpu.read(s.x[1], &schedule, sizeof(schedule));
            s.x[0] = guest_native_thread_set_schedule(thread->nativeThreadId_,
                                                      &thread->nativeScheduling_, &schedule);
        }},
        {"_mine_host_arm64_thread_get_qos", [](Cpu &cpu, State &s) {
            pthreadStatus(s, [&] {
                auto *thread = cpu.threadFor(s.x[0]);
                if (!thread) return 3;
                if (s.x[1]) cpu.writable(s.x[1], sizeof(uint32_t));
                if (s.x[2]) cpu.writable(s.x[2], sizeof(int));
                const uint32_t qos = thread->nativeScheduling_.qos_class;
                const int relative = thread->nativeScheduling_.qos_relative;
                if (s.x[1]) cpu.write(s.x[1], &qos, sizeof(qos));
                if (s.x[2]) cpu.write(s.x[2], &relative, sizeof(relative));
                return 0;
            });
        }},
        {"_mine_host_arm64_thread_set_self_qos", [](Cpu &cpu, State &s) {
            pthreadStatus(s, [&] {
                const uint32_t qos = uint32_t(s.x[0]);
                const int relative = int(s.x[1]);
                if (!validQos(qos, relative)) return 22;
                if (cpu.nativeScheduling_.qos_class == qos && cpu.nativeScheduling_.qos_relative == relative)
                    return 0;
                if (const int error = cpu.applyQos(cpu, qos, relative)) return error;
                cpu.nativeScheduling_.qos_class = uint8_t(qos);
                cpu.nativeScheduling_.qos_relative = int8_t(relative);
                return 0;
            });
        }},
        {"_mine_host_arm64_thread_set_qos", [](Cpu &cpu, State &s) {
            pthreadStatus(s, [&] {
                const uint32_t qos = uint32_t(s.x[1]);
                const int relative = int(s.x[2]);
                if (!validQos(qos, relative, true)) return 22;
                auto *thread = cpu.threadFor(s.x[0]);
                if (!thread) return 3;
                if (thread->nativeScheduling_.qos_class == qos && thread->nativeScheduling_.qos_relative == relative)
                    return 0;
                if (const int error = cpu.applyQos(*thread, qos, relative)) return error;
                thread->nativeScheduling_.qos_class = uint8_t(qos);
                thread->nativeScheduling_.qos_relative = int8_t(relative);
                return 0;
            });
        }},
        {"_mine_host_arm64_thread_start_qos_override", [](Cpu &cpu, State &s) {
            const uint32_t qos = uint32_t(s.x[1]);
            const int relative = int(s.x[2]);
            auto *thread = cpu.threadFor(s.x[0]);
            if (!validQos(qos, relative) || !thread || !cpu.process_.nextQosOverride) { s.x[0] = 0; return; }
            const uint64_t token = cpu.process_.nextQosOverride++;
            try {
                cpu.process_.qosOverrides.emplace(token, QosOverride{
                    s.x[0], thread->nativeThreadId_, thread->threadPort_, qos, relative});
                if (cpu.applyQos(*thread, thread->nativeScheduling_.qos_class,
                                 thread->nativeScheduling_.qos_relative)) {
                    cpu.process_.qosOverrides.erase(token);
                    s.x[0] = 0;
                } else s.x[0] = token;
            } catch (const std::bad_alloc &) { s.x[0] = 0; }
        }},
        {"_mine_host_arm64_thread_end_qos_override", [](Cpu &cpu, State &s) {
            pthreadStatus(s, [&] {
                const auto entry = cpu.process_.qosOverrides.find(s.x[0]);
                if (entry == cpu.process_.qosOverrides.end()) return 22;
                const auto item = entry->second;
                cpu.process_.qosOverrides.erase(entry);
                auto *thread = cpu.threadFor(item.thread);
                if (!thread || thread->threadPort_ != item.threadPort || thread->nativeThreadId_ != item.nativeTid)
                    return 0;
                return cpu.applyQos(*thread, thread->nativeScheduling_.qos_class,
                                     thread->nativeScheduling_.qos_relative);
            });
        }},
        {"_mine_host_arm64_setlocale", [](Cpu &cpu, State &s) {
            auto name = s.x[1] ? cpu.cString(s.x[1]).data() : nullptr;
            const auto *result = withDarwinErrno(cpu, [&] { return guest_setlocale(int(s.x[0]), name); });
            s.x[0] = result ? cpu.internImageString(result) : 0;
        }},
        // Foundation platform services. Each call reaches one shared host
        // adapter through its typed symbol table (src/bridge/host.cpp table):
        // the signature is fixed by the sdk/include/mine/*_abi.h contract, so
        // no raw host address, host struct layout or host errno reaches the
        // guest. Results the adapter allocates belong to the x86_64 guest
        // allocator; they are copied into ARM-owned blocks and then released.
        {"_mine_host_arm64_environment", [](Cpu &cpu, State &s) {
            const int operation=int(s.x[0]);
            const auto entry=s.x[1] ? cpu.cString(s.x[1]) : std::string_view{};
            const auto equal=entry.find('=');
            const auto name=entry.substr(0,equal);
            if (name.empty() || operation<0 || operation>2 || ((operation==2)!=(equal!=entry.npos)) ||
                (!operation && !s.x[2]) || !s.x[4]) { setError(cpu,EINVAL);s.x[0]=UINT64_MAX;return; }
            const auto value=s.x[2] ? cpu.cString(s.x[2]) : std::string_view{};
            auto *guestSlot=outputPointer<uint64_t>(cpu,s.x[4]);
            std::vector<uint64_t> entries;
            size_t first=SIZE_MAX;
            for (uint64_t slot=*guestSlot;slot;slot+=sizeof(uint64_t)) {
                uint64_t address;cpu.read(slot,&address,sizeof(address));
                if (!address) break;
                auto existing=cpu.cString(address);
                const bool matches=existing.size()>name.size() && existing.starts_with(name) && existing[name.size()]=='=';
                if (matches) {
                    if (first==SIZE_MAX) first=entries.size();
                    if (operation==1) continue;
                }
                entries.push_back(address);
            }
            if ((!operation && first!=SIZE_MAX && !s.x[3]) || (operation==1 && first==SIZE_MAX)) {
                s.x[0]=0;return;
            }
            uint64_t string=0;
            if (operation!=1) {
                if (!operation) {
                    const std::string assigned=std::string(name)+"="+std::string(value);
                    string=cpu.allocate(assigned.size()+1);
                    if (!string) {setError(cpu,ENOMEM);s.x[0]=UINT64_MAX;return;}
                    cpu.write(string,assigned.c_str(),assigned.size()+1);
                }
                uint64_t replacement=operation==2 ? s.x[1] : string;
                if (first==SIZE_MAX) entries.push_back(replacement);
                else entries[first]=replacement;
            }
            entries.push_back(0);
            auto bytes=entries.size()*sizeof(uint64_t);
            uint64_t next=cpu.allocate(bytes);
            if (!next) {cpu.release(string);setError(cpu,ENOMEM);s.x[0]=UINT64_MAX;return;}
            cpu.write(next,entries.data(),bytes);
            int status=withDarwinErrno(cpu,[&] {
                return replace_translated_environment(operation,entry.data(),value.data(),int(s.x[3]),
                                                       reinterpret_cast<char **>(next));
            });
            if (status) {cpu.release(next);cpu.release(string);}
            else {
                *guestSlot=next;
                cpu.setEnvironment(next);
                cpu.release(std::exchange(cpu.process_.ownedEnvironment,next));
            }
            s.x[0]=status;
        }},
        {"_mine_host_arm64_text_language", [](Cpu &cpu, State &s) {
            const size_t length = s.x[1], capacity = s.x[3];
            const auto *text = s.x[0] && length ? static_cast<const char *>(cpu.readable(s.x[0], length)) : nullptr;
            auto *tag = s.x[2] && capacity ? static_cast<char *>(cpu.writable(s.x[2], capacity)) : nullptr;
            if (!text || !tag) { s.x[0] = 0; return; }
            using Classify = int (*)(const char *, size_t, char *, size_t);
            const auto classify = reinterpret_cast<Classify>(
                character_symbol("_mine_host_text_language"));
            if (!classify) { s.x[0] = 0; return; }
            auto run = [&] { return classify(text, length, tag, capacity); };
            s.x[0] = uint64_t(loaderDepth ? run() : cpu.withoutExecutionLock(run));
        }},
        {"_mine_host_arm64_workspace_file", [](Cpu &cpu, State &s) {
            const auto *path = optionalString(cpu, s.x[0]);
            auto *out = outputPointer<mine_workspace_info>(cpu, s.x[1]);
            if (!path || !out) { s.x[0] = darwin_errno(EINVAL); return; }
            using Lookup = int (*)(const char *, mine_workspace_info *);
            const auto lookup = reinterpret_cast<Lookup>(workspace_symbol("_mine_host_workspace_file"));
            if (!lookup) { s.x[0] = darwin_errno(ENOTSUP); return; }
            mine_workspace_info native{};
            auto query = [&] { return lookup(path, &native); };
            const int error = loaderDepth ? query() : cpu.withoutExecutionLock(query);
            // The adapter owns these four strings in the x86_64 guest
            // allocator. Copy each into an ARM block, then hand the originals
            // back so they do not leak.
            struct Transfer {
                Cpu &cpu;
                mine_workspace_info &native;
                std::vector<uint64_t> blocks{};
                ~Transfer() {
                    for (auto block : blocks) cpu.release(block);
                    if (native.name) guest_free(native.name);
                    if (native.mime) guest_free(native.mime);
                    if (native.filesystem) guest_free(native.filesystem);
                    if (native.volume) guest_free(native.volume);
                }
                char *copy(const char *text) {
                    if (!text) return nullptr;
                    const size_t bytes = std::strlen(text) + 1;
                    const uint64_t block = cpu.allocate(bytes);
                    if (!block) throw std::bad_alloc();
                    std::memcpy(cpu.writable(block, bytes), text, bytes);
                    blocks.push_back(block);
                    return reinterpret_cast<char *>(block);
                }
            } transfer{cpu, native, {}};
            if (error) { s.x[0] = error; return; }
            try {
                mine_workspace_info value{transfer.copy(native.name), transfer.copy(native.mime),
                                          transfer.copy(native.filesystem), transfer.copy(native.volume),
                                          native.flags};
                cpu.write(s.x[1], &value, sizeof(value));
                transfer.blocks.clear(); // The guest now owns every ARM block.
                s.x[0] = 0;
            } catch (const std::bad_alloc &) { s.x[0] = darwin_errno(ENOMEM); }
        }},
        {"_mine_host_arm64_workspace_volumes", [](Cpu &cpu, State &s) {
            auto *out = outputPointer<uint64_t>(cpu, s.x[0]);
            auto *count = outputPointer<size_t>(cpu, s.x[1]);
            if (!out || !count) { s.x[0] = darwin_errno(EINVAL); return; }
            *out = *count = 0;
            using List = int (*)(mine_workspace_volume **, size_t *);
            const auto list = reinterpret_cast<List>(workspace_symbol("_mine_host_workspace_volumes"));
            if (!list) { s.x[0] = darwin_errno(ENOTSUP); return; }
            mine_workspace_volume *values = nullptr;
            size_t n = 0;
            auto query = [&] { return list(&values, &n); };
            const int error = loaderDepth ? query() : cpu.withoutExecutionLock(query);
            struct Release {
                mine_workspace_volume *values;
                size_t n;
                ~Release() {
                    if (!values) return;
                    for (size_t i = 0; i < n; ++i) {
                        if (values[i].path) guest_free(values[i].path);
                        if (values[i].name) guest_free(values[i].name);
                    }
                    guest_free(values);
                }
            } release{values, n};
            s.x[0] = error;
            if (error || !n) return;
            try {
                struct Transfer {
                    Cpu &cpu;
                    std::vector<uint64_t> blocks;
                    ~Transfer() { for (auto block : blocks) cpu.release(block); }
                    char *copy(const char *text) {
                        if (!text) return nullptr;
                        const size_t length = std::strlen(text) + 1;
                        const uint64_t block = cpu.allocate(length);
                        if (!block) throw std::bad_alloc();
                        std::memcpy(cpu.writable(block, length), text, length);
                        blocks.push_back(block);
                        return reinterpret_cast<char *>(block);
                    }
                } transfer{cpu, {}};
                transfer.blocks.reserve(1 + 2 * n);
                const uint64_t address = cpu.allocate(n * sizeof(mine_workspace_volume));
                if (!address) { s.x[0] = darwin_errno(ENOMEM); return; }
                transfer.blocks.push_back(address);
                for (size_t i = 0; i < n; ++i) {
                    mine_workspace_volume value{transfer.copy(values[i].path),
                                                transfer.copy(values[i].name), values[i].flags};
                    cpu.write(address + i * sizeof(value), &value, sizeof(value));
                }
                transfer.blocks.clear();
                *out = address;
                *count = n;
            } catch (const std::bad_alloc &) { s.x[0] = darwin_errno(ENOMEM); }
        }},
        {"_mine_host_arm64_workspace_trash_item", [](Cpu &cpu, State &s) {
            const auto *path = optionalString(cpu, s.x[0]);
            if (!path || !s.x[1]) { s.x[0] = darwin_errno(EINVAL); return; }
            cpu.writable(s.x[1], sizeof(uint64_t));
            using Trash = int (*)(const char *, char **);
            const auto trash = reinterpret_cast<Trash>(workspace_symbol("_mine_host_workspace_trash_item"));
            if (!trash) { s.x[0] = darwin_errno(ENOTSUP); return; }
            char *result = nullptr;
            auto move = [&] { return trash(path, &result); };
            int error = loaderDepth ? move() : cpu.withoutExecutionLock(move);
            struct Free { char *value; ~Free() { if (value) guest_free(value); } } free{result};
            uint64_t address = 0;
            if (!error && result) {
                const size_t bytes = std::strlen(result) + 1;
                address = cpu.allocate(bytes);
                if (!address) error = darwin_errno(ENOMEM);
                else std::memcpy(cpu.writable(address, bytes), result, bytes);
            }
            if (!error) cpu.write(s.x[1], &address, sizeof(address));
            s.x[0] = error;
        }},
        {"_mine_host_arm64_file_security_read", [](Cpu &cpu, State &s) {
            const auto *path = optionalString(cpu, s.x[0]);
            auto *out = outputPointer<mine_file_security>(cpu, s.x[1]);
            const size_t capacity = s.x[3];
            auto *bytes = s.x[2] && capacity ? cpu.writable(s.x[2], capacity) : nullptr;
            if (!path || !out || (capacity && !bytes)) { s.x[0] = darwin_errno(EINVAL); return; }
            using Read = int (*)(const char *, mine_file_security *, void *, size_t, unsigned);
            const auto read = reinterpret_cast<Read>(filesystem_symbol("_mine_host_file_security_read"));
            if (!read) { s.x[0] = darwin_errno(ENOTSUP); return; }
            mine_file_security native{};
            auto query = [&] { return read(path, &native, bytes, capacity, unsigned(s.x[4])); };
            const int error = withDarwinErrno(cpu, [&] {
                return loaderDepth ? query() : cpu.withoutExecutionLock(query);
            });
            if (!error) cpu.write(s.x[1], &native, sizeof(native));
            s.x[0] = error;
        }},
        {"_mine_host_arm64_file_security_write", [](Cpu &cpu, State &s) {
            const auto *path = optionalString(cpu, s.x[0]);
            const auto *value = inputPointer<mine_file_security>(cpu, s.x[1]);
            if (!path || !value) { s.x[0] = darwin_errno(EINVAL); return; }
            if (value->acl_size && !s.x[2]) { s.x[0] = darwin_errno(EINVAL); return; }
            const void *bytes = value->acl_size ? cpu.readable(s.x[2], value->acl_size) : nullptr;
            using Write = int (*)(const char *, const mine_file_security *, const void *, unsigned);
            const auto write = reinterpret_cast<Write>(filesystem_symbol("_mine_host_file_security_write"));
            if (!write) { s.x[0] = darwin_errno(ENOTSUP); return; }
            mine_file_security native = *value;
            auto apply = [&] { return write(path, &native, bytes, unsigned(s.x[3])); };
            s.x[0] = withDarwinErrno(cpu, [&] {
                return loaderDepth ? apply() : cpu.withoutExecutionLock(apply);
            });
        }},
        {"_mine_host_arm64_task_physical_memory", [](Cpu &, State &s) {
            using Memory = uint64_t (*)(void);
            const auto memory = reinterpret_cast<Memory>(
                task_symbol("_mine_host_task_physical_memory"));
            s.x[0] = memory ? memory() : 0;
        }},
        {"_mine_host_arm64_task_environment", [](Cpu &cpu, State &s) {
            const size_t capacity = s.x[1];
            auto *buffer = s.x[0] && capacity ? static_cast<char *>(cpu.writable(s.x[0], capacity)) : nullptr;
            if (s.x[0] && !buffer) { s.x[0] = 0; return; }
            using Snapshot = size_t (*)(char *, size_t);
            const auto snapshot = reinterpret_cast<Snapshot>(
                process_symbol("_mine_host_task_environment"));
            if (!snapshot) { s.x[0] = 0; return; }
            auto query = [&] { return snapshot(buffer, capacity); };
            s.x[0] = loaderDepth ? query() : cpu.withoutExecutionLock(query);
        }},
        {"_mine_host_arm64_waitpid", [](Cpu &cpu, State &s) {
            auto *status = outputPointer<int32_t>(cpu, s.x[1]);
            using Wait = int32_t (*)(int32_t, int32_t *, int);
            const auto wait = reinterpret_cast<Wait>(task_symbol("_mine_host_waitpid"));
            if (!wait) { s.x[0] = int64_t(-1); setError(cpu, ENOSYS); return; }
            int32_t native = 0;
            auto query = [&] { return wait(int32_t(s.x[0]), &native, int(s.x[2])); };
            const int32_t result = loaderDepth ? query() : cpu.withoutExecutionLock(query);
            if (result > 0 && status) cpu.write(s.x[1], &native, sizeof(native));
            s.x[0] = int64_t(result);
        }},
        {"_mine_host_arm64_wait4", [](Cpu &cpu, State &s) {
            using Wait = int (*)(int, int *, int, DarwinRusage *);
            static const auto wait = reinterpret_cast<Wait>(task_symbol("_mine_host_wait4"));
            marshal(cpu, s, -1, [&] {
                auto *status = outputPointer<int>(cpu, s.x[1]);
                auto *usage = outputPointer<DarwinRusage>(cpu, s.x[3]);
                auto perform = [&] {
                    return withDarwinErrno(cpu, [&] { return wait(int(s.x[0]), status, int(s.x[2]), usage); });
                };
                s.x[0] = loaderDepth ? perform() : cpu.withoutExecutionLock(perform);
            });
        }},
        {"_mine_host_arm64_waitid", [](Cpu &cpu, State &s) {
            using Wait = int (*)(int, unsigned, void *, int);
            static const auto wait = reinterpret_cast<Wait>(task_symbol("_mine_host_waitid"));
            marshal(cpu, s, -1, [&] {
                constexpr size_t siginfoSize = 104;
                void *status = s.x[2] ? cpu.writable(s.x[2], siginfoSize) : nullptr;
                auto perform = [&] {
                    return withDarwinErrno(cpu, [&] { return wait(int(s.x[0]), unsigned(s.x[1]), status, int(s.x[3])); });
                };
                s.x[0] = loaderDepth ? perform() : cpu.withoutExecutionLock(perform);
            });
        }},
        {"_mine_host_arm64_posix_spawn", [](Cpu &cpu, State &s) {
            launchSpawn.operator()<mine_spawn_attributes>(cpu, s);
        }},
        {"_mine_host_arm64_posix_spawn_csm", [](Cpu &cpu, State &s) {
            launchSpawn.operator()<mine_spawn_attributes_csm>(cpu, s);
        }},
        {"_mine_host_arm64_dnssd_publish", [](Cpu &cpu, State &s) {
            publishDNS(cpu, s, MINE_DNSSD_NO_AUTO_RENAME);
        }},
        {"_mine_host_arm64_dnssd_publish_with_options", [](Cpu &cpu, State &s) {
            publishDNS(cpu, s, uint32_t(s.x[6]));
        }},
        {"_mine_host_arm64_dnssd_update_txt", [](Cpu &cpu, State &s) {
            const auto length = uint32_t(s.x[2]);
            if (length > 65535 || (length && !s.x[1])) { s.x[0] = 0; return; }
            const void *txt = length ? cpu.readable(s.x[1], length) : nullptr;
            s.x[0] = mine_dnssd_update_txt(s.x[0], txt, length);
        }},
        {"_mine_host_arm64_task_launch", [](Cpu &cpu, State &s) {
            if (loaderDepth) { launchTask(cpu, s, false); return; }
            cpu.withoutExecutionLock([&] { launchTask(cpu, s, false); });
        }},
        {"_mine_host_arm64_task_launch_service", [](Cpu &cpu, State &s) {
            if (loaderDepth) { launchTask(cpu, s, true); return; }
            cpu.withoutExecutionLock([&] { launchTask(cpu, s, true); });
        }},
        {"_mine_host_arm64_task_wait", [](Cpu &cpu, State &s) {
            auto *status = outputPointer<int32_t>(cpu, s.x[2]);
            auto *signaled = outputPointer<int32_t>(cpu, s.x[3]);
            if (!status || !signaled) { s.x[0] = darwin_errno(EINVAL); return; }
            const auto child = taskProcessArgument(s);
            using Wait = int (*)(mine_task_process, int32_t *, int32_t *);
            const auto wait = reinterpret_cast<Wait>(task_symbol("_mine_host_task_wait"));
            if (!wait) { s.x[0] = darwin_errno(ENOTSUP); return; }
            int32_t exitCode = 0, flag = 0;
            auto query = [&] { return wait(child, &exitCode, &flag); };
            const int error = loaderDepth ? query() : cpu.withoutExecutionLock(query);
            if (!error) {
                cpu.write(s.x[2], &exitCode, sizeof(exitCode));
                cpu.write(s.x[3], &flag, sizeof(flag));
            }
            s.x[0] = error;
        }},
        {"_mine_host_arm64_task_signal", [](Cpu &cpu, State &s) {
            const auto child = taskProcessArgument(s);
            using Signal = int (*)(mine_task_process, int32_t);
            const auto signal = reinterpret_cast<Signal>(task_symbol("_mine_host_task_signal"));
            if (!signal) { s.x[0] = darwin_errno(ENOTSUP); return; }
            auto send = [&] { return signal(child, int32_t(s.x[2])); };
            s.x[0] = loaderDepth ? send() : cpu.withoutExecutionLock(send);
        }},
        {"_mine_host_arm64_network_primary_ipv4", [](Cpu &cpu, State &s) {
            marshal(cpu, s, -1, [&] {
                auto *out = outputPointer<mine_primary_ipv4>(cpu, s.x[0]);
                using Primary = int (*)(mine_primary_ipv4 *);
                const auto primary = reinterpret_cast<Primary>(
                    network_state_symbol("_mine_host_network_primary_ipv4"));
                if (!out) { s.x[0] = uint64_t(-1); setError(cpu, EFAULT); return; }
                if (!primary) { s.x[0] = uint64_t(-1); setError(cpu, ENOTSUP); return; }
                mine_primary_ipv4 value{};
                const int result = primary(&value);
                if (!result) cpu.write(s.x[0], &value, sizeof(value));
                s.x[0] = uint64_t(int64_t(result));
            });
        }},
        {"_mine_host_arm64_network_path_snapshot", [](Cpu &cpu, State &s) {
            auto *header = outputPointer<mine_network_path>(cpu, s.x[0]);
            const uint32_t capacity = uint32_t(s.x[2]);
            if (!header) { s.x[0] = darwin_errno(EINVAL); return; }
            if (capacity > MINE_NETWORK_INTERFACE_LIMIT) {
                s.x[0] = darwin_errno(EINVAL);
                return;
            }
            auto *interfaces = capacity ? static_cast<mine_network_interface *>(
                cpu.writable(s.x[1], size_t(capacity) * sizeof(mine_network_interface)))
                                        : nullptr;
            if (capacity && !interfaces) { s.x[0] = darwin_errno(EFAULT); return; }
            using Snapshot = int (*)(mine_network_path *, mine_network_interface *, uint32_t);
            const auto snapshot = reinterpret_cast<Snapshot>(
                network_state_symbol("_mine_host_network_path_snapshot"));
            if (!snapshot) { s.x[0] = darwin_errno(ENOTSUP); return; }
            mine_network_path result{};
            auto query = [&] { return snapshot(&result, interfaces, capacity); };
            const int error = loaderDepth ? query() : cpu.withoutExecutionLock(query);
            if (!error) cpu.write(s.x[0], &result, sizeof(result));
            s.x[0] = uint64_t(int64_t(error < 0 ? darwin_errno(errno) : error));
        }},
        {"_mine_host_arm64_network_events_open", [](Cpu &cpu, State &s) {
            using Open = int (*)(void);
            const auto open = reinterpret_cast<Open>(network_state_symbol("_mine_host_network_events_open"));
            if (!open) { s.x[0] = uint64_t(-1); setError(cpu, ENOTSUP); return; }
            auto run = [&] { return open(); };
            s.x[0] = uint64_t(int64_t(loaderDepth ? run() : cpu.withoutExecutionLock(run)));
        }},
        {"_mine_host_arm64_network_events_drain", [](Cpu &cpu, State &s) {
            using Drain = int (*)(int);
            const auto drain = reinterpret_cast<Drain>(
                network_state_symbol("_mine_host_network_events_drain"));
            if (!drain) { s.x[0] = uint64_t(-1); setError(cpu, ENOTSUP); return; }
            s.x[0] = uint64_t(int64_t(drain(int(s.x[0]))));
        }},
        {"_mine_host_arm64_network_select", [](Cpu &cpu, State &s) {
            marshal(cpu, s, -1, [&] {
                // The shared adapter takes the Darwin fd_set bit words as
                // uint32_t*, not the host fd_set layout.
                // ABI-identical to src/bridge/network_state.cpp's GuestTimeval.
                struct Timeval { int64_t seconds; int32_t micros, padding; };
                using Select = int (*)(int, uint32_t *, uint32_t *, uint32_t *, const Timeval *);
                const auto selectFn = reinterpret_cast<Select>(
                    network_state_symbol("_mine_host_network_select"));
                const int count = int(s.x[0]);
                if (!selectFn) { s.x[0] = uint64_t(-1); setError(cpu, ENOTSUP); return; }
                if (count < 0 || count > 1024) { s.x[0] = uint64_t(-1); setError(cpu, EINVAL); return; }
                const size_t words = size_t((count + 31) / 32);
                const size_t bytes = words * sizeof(uint32_t);
                const std::array<uint64_t, 3> addresses{s.x[1], s.x[2], s.x[3]};
                std::array<std::array<uint32_t, 32>, 3> sets{};
                std::array<uint32_t *, 3> pointers{};
                for (size_t i = 0; i < addresses.size(); ++i) {
                    if (!addresses[i]) continue;
                    pointers[i] = sets[i].data();
                    // Preserve exact fd_set aliases without lending guest
                    // storage to the host while the execution lease is free.
                    for (size_t j = 0; j < i; ++j)
                        if (addresses[i] == addresses[j]) { pointers[i] = pointers[j]; break; }
                    if (bytes) {
                        cpu.writable(addresses[i], bytes);
                        cpu.read(addresses[i], pointers[i], bytes);
                    }
                }
                Timeval timeout{};
                const bool hasTimeout = s.x[4] != 0;
                if (hasTimeout) cpu.read(s.x[4], &timeout, sizeof(timeout));
                const bool immediate = hasTimeout && !timeout.seconds && !timeout.micros;
                auto wait = [&] {
                    return selectFn(count, pointers[0], pointers[1], pointers[2],
                                    hasTimeout ? &timeout : nullptr);
                };
                // A guest dispatch/pthread worker may be responsible for
                // making these descriptors ready. Let it run during the wait.
                const int result = withDarwinErrno(cpu, [&] {
                    return loaderDepth || immediate ? wait() : cpu.withoutExecutionLock(wait);
                });
                if (result >= 0 && bytes) {
                    // Mappings may have changed while select was waiting.
                    // Validate every destination again before copying results.
                    for (size_t i = 0; i < addresses.size(); ++i)
                        if (addresses[i]) cpu.writable(addresses[i], bytes);
                    for (size_t i = 0; i < addresses.size(); ++i)
                        if (addresses[i]) cpu.write(addresses[i], pointers[i], bytes);
                }
                s.x[0] = uint64_t(int64_t(result));
            });
        }},
        {"_mine_host_arm64_network_setpriority", [](Cpu &cpu, State &s) {
            using Priority = int (*)(int, unsigned int, int);
            const auto priority = reinterpret_cast<Priority>(
                network_state_symbol("_mine_host_network_setpriority"));
            if (!priority) { s.x[0] = uint64_t(-1); setError(cpu, ENOTSUP); return; }
            s.x[0] = uint64_t(int64_t(priority(int(s.x[0]), unsigned(s.x[1]), int(s.x[2]))));
        }},
        {"_mine_host_arm64_network_primary_ipv4", [](Cpu &cpu, State &s) {
            marshal(cpu, s, -1, [&] {
                auto *out = outputPointer<mine_primary_ipv4>(cpu, s.x[0]);
                using Primary = int (*)(mine_primary_ipv4 *);
                const auto primary = reinterpret_cast<Primary>(
                    network_state_symbol("_mine_host_network_primary_ipv4"));
                if (!out) { s.x[0] = uint64_t(-1); setError(cpu, EFAULT); return; }
                if (!primary) { s.x[0] = uint64_t(-1); setError(cpu, ENOTSUP); return; }
                mine_primary_ipv4 value{};
                const int result = primary(&value);
                if (!result) cpu.write(s.x[0], &value, sizeof(value));
                s.x[0] = uint64_t(int64_t(result));
            });
        }},
        {"_mine_host_arm64_network_path_snapshot", [](Cpu &cpu, State &s) {
            auto *header = outputPointer<mine_network_path>(cpu, s.x[0]);
            const uint32_t capacity = uint32_t(s.x[2]);
            if (!header) { s.x[0] = darwin_errno(EINVAL); return; }
            if (capacity > MINE_NETWORK_INTERFACE_LIMIT) {
                s.x[0] = darwin_errno(EINVAL);
                return;
            }
            auto *interfaces = s.x[1] && capacity
                                   ? static_cast<mine_network_interface *>(
                                         cpu.writable(s.x[1], capacity * sizeof(mine_network_interface)))
                                   : nullptr;
            if (capacity && !interfaces) { s.x[0] = darwin_errno(EINVAL); return; }
            using Snapshot = int (*)(mine_network_path *, mine_network_interface *, uint32_t);
            const auto snapshot = reinterpret_cast<Snapshot>(
                network_state_symbol("_mine_host_network_path_snapshot"));
            if (!snapshot) { s.x[0] = darwin_errno(ENOTSUP); return; }
            s.x[0] = snapshot(header, interfaces, capacity);
        }},
        // HTTP transport. The request and response are copied through the
        // versioned mine/http_abi.h contract. Streaming callbacks are guest
        // function pointers; they are invoked through Cpu::call, never as a
        // host address, and every buffer handed to them is guest memory.
        {"_mine_host_arm64_http_create", [](Cpu &cpu, State &s) {
            marshal(cpu, s, 0, [&] {
                using Create = uintptr_t (*)(void);
                static const auto create = reinterpret_cast<Create>(http_symbol("_mine_host_http_create"));
                std::unique_ptr<ArmHttpTransfer, decltype(&closeArmHttpTransfer)>
                    transfer(new ArmHttpTransfer, closeArmHttpTransfer);
                transfer->native = create ? create() : 0;
                s.x[0] = transfer->native ? cpu.storeAsset(transfer.release(), closeArmHttpTransfer) : 0;
            });
        }},
        {"_mine_host_arm64_http_destroy", [](Cpu &cpu, State &s) {
            cpu.closeAsset(s.x[0], closeArmHttpTransfer);
        }},
        {"_mine_host_arm64_http_cancel", [](Cpu &cpu, State &s) {
            using Cancel = void (*)(uintptr_t);
            static const auto cancel = reinterpret_cast<Cancel>(http_symbol("_mine_host_http_cancel"));
            if (auto *entry = cpu.findAsset(s.x[0], closeArmHttpTransfer); entry && cancel)
                cancel(static_cast<const ArmHttpTransfer *>(entry->owner.get())->native);
        }},
        {"_mine_host_arm64_http_perform", [](Cpu &cpu, State &s) {
            cpu.performHttp(s, false);
        }},
        {"_mine_host_arm64_http_perform_stream", [](Cpu &cpu, State &s) {
            cpu.performHttp(s, true);
        }},
        {"_mine_host_arm64_distributed_open", [](Cpu &cpu, State &s) {
            using Open = uintptr_t (*)(void);
            const auto open = reinterpret_cast<Open>(distributed_symbol("_mine_host_distributed_open"));
            if (!open) { s.x[0] = 0; return; }
            auto start = [&] { return open(); };
            s.x[0] = loaderDepth ? start() : cpu.withoutExecutionLock(start);
        }},
        {"_mine_host_arm64_distributed_fd", [](Cpu &, State &s) {
            using FD = int (*)(uintptr_t);
            const auto fd = reinterpret_cast<FD>(distributed_symbol("_mine_host_distributed_fd"));
            s.x[0] = fd ? int64_t(fd(s.x[0])) : -1;
        }},
        {"_mine_host_arm64_distributed_send", [](Cpu &cpu, State &s) {
            const size_t length = s.x[2];
            const void *bytes = length && s.x[1] ? cpu.readable(s.x[1], length) : nullptr;
            if (length && !bytes) { s.x[0] = darwin_errno(EINVAL); return; }
            using Send = int (*)(uintptr_t, const void *, size_t);
            const auto send = reinterpret_cast<Send>(distributed_symbol("_mine_host_distributed_send"));
            if (!send) { s.x[0] = darwin_errno(ENOTSUP); return; }
            auto write = [&] { return send(s.x[0], bytes, length); };
            s.x[0] = loaderDepth ? write() : cpu.withoutExecutionLock(write);
        }},
        {"_mine_host_arm64_distributed_receive", [](Cpu &cpu, State &s) {
            const size_t capacity = s.x[2];
            auto *bytes = capacity && s.x[1] ? cpu.writable(s.x[1], capacity) : nullptr;
            if (capacity && !bytes) { s.x[0] = darwin_errno(EINVAL); return; }
            using Receive = int (*)(uintptr_t, void *, size_t);
            const auto receive = reinterpret_cast<Receive>(
                distributed_symbol("_mine_host_distributed_receive"));
            if (!receive) { s.x[0] = darwin_errno(ENOTSUP); return; }
            // A blocked receive must not hold the code lock: another guest
            // thread is expected to publish into the same endpoint.
            s.x[0] = receive(s.x[0], bytes, capacity);
        }},
        {"_mine_host_arm64_distributed_close", [](Cpu &, State &s) {
            using Close = void (*)(uintptr_t);
            if (const auto close = reinterpret_cast<Close>(
                    distributed_symbol("_mine_host_distributed_close")))
                close(s.x[0]);
        }},
        {"_mine_host_arm64_dnssd_open", [](Cpu &cpu, State &s) {
            const auto *type = optionalString(cpu, s.x[1]);
            const auto *domain = optionalString(cpu, s.x[2]);
            const auto *name = optionalString(cpu, s.x[3]);
            using Open = uintptr_t (*)(uint32_t, const char *, const char *, const char *, int32_t,
                                       uint32_t, uint32_t);
            const auto open = reinterpret_cast<Open>(dnssd_symbol("_mine_host_dnssd_open"));
            if (!open) { s.x[0] = 0; return; }
            auto start = [&] {
                return open(uint32_t(s.x[0]), type, domain, name, int32_t(s.x[4]),
                            uint32_t(s.x[5]), uint32_t(s.x[6]));
            };
            s.x[0] = loaderDepth ? start() : cpu.withoutExecutionLock(start);
        }},
        {"_mine_host_arm64_dnssd_next", [](Cpu &cpu, State &s) {
            auto *event = outputPointer<mine_dnssd_event>(cpu, s.x[2]);
            if (!event) { s.x[0] = int64_t(-1); return; }
            using Next = int (*)(uintptr_t, int, mine_dnssd_event *);
            const auto next = reinterpret_cast<Next>(dnssd_symbol("_mine_host_dnssd_next"));
            if (!next) { s.x[0] = int64_t(-1); return; }
            auto poll = [&] { return next(s.x[0], int(s.x[1]), event); };
            s.x[0] = int64_t(loaderDepth ? poll() : cpu.withoutExecutionLock(poll));
        }},
        {"_mine_host_arm64_dnssd_cancel", [](Cpu &, State &s) {
            using Cancel = void (*)(uintptr_t);
            if (const auto cancel = reinterpret_cast<Cancel>(dnssd_symbol("_mine_host_dnssd_cancel")))
                cancel(s.x[0]);
        }},
        {"_mine_host_arm64_dnssd_close", [](Cpu &, State &s) {
            using Close = void (*)(uintptr_t);
            if (const auto close = reinterpret_cast<Close>(dnssd_symbol("_mine_host_dnssd_close")))
                close(s.x[0]);
        }},
        {"_mine_host_arm64_setpwent", [](Cpu &, State &) {
            static const auto reset = reinterpret_cast<void (*)()>(account_symbol("_mine_host_setpwent"));
            reset();
        }},
        {"_mine_host_arm64_endpwent", [](Cpu &, State &) {
            static const auto close = reinterpret_cast<void (*)()>(account_symbol("_mine_host_endpwent"));
            close();
        }},
        {"_mine_host_arm64_getpwent", [](Cpu &cpu, State &s) {
            using Next = mine_passwd *(*)();
            static const auto next = reinterpret_cast<Next>(account_symbol("_mine_host_getpwent"));
            marshal(cpu, s, 0, [&] {
                const auto *entry = withDarwinErrno(cpu, [&] { return next(); });
                s.x[0] = 0;
                if (!entry) return;
                auto result = *entry;
                const std::array fields{&result.name, &result.password, &result.login_class,
                                        &result.gecos, &result.directory, &result.shell};
                size_t bytes = sizeof(result);
                for (const auto field : fields) bytes += std::strlen(*field) + 1;
                const auto guest = cpu.allocate(bytes, false);
                if (!guest) { setError(cpu, ENOMEM); return; }
                auto offset = guest + sizeof(result);
                for (auto field : fields) {
                    const size_t length = std::strlen(*field) + 1;
                    cpu.write(offset, *field, length);
                    *field = reinterpret_cast<char *>(offset);
                    offset += length;
                }
                cpu.write(guest, &result, sizeof(result));
                s.x[0] = guest;
            });
        }},
        {"_mine_host_arm64_getpasswd_r", [](Cpu &cpu, State &s) {
            const auto *name = optionalString(cpu, s.x[1]);
            auto *entry = outputPointer<mine_passwd>(cpu, s.x[2]);
            auto *buffer = s.x[3] && s.x[4] ? static_cast<char *>(cpu.writable(s.x[3], s.x[4])) : nullptr;
            auto *found = outputPointer<int>(cpu, s.x[5]);
            if (!found) { s.x[0] = darwin_errno(EINVAL); return; }
            auto lookup = [&] { return guest_getpasswd_r(uint32_t(s.x[0]), name, entry, buffer, s.x[4], found); };
            s.x[0] = loaderDepth ? lookup() : cpu.withoutExecutionLock(lookup);
        }},
        {"_mine_host_arm64_getgroup_r", [](Cpu &cpu, State &s) {
            const auto *name = optionalString(cpu, s.x[1]);
            auto *entry = outputPointer<group>(cpu, s.x[2]);
            auto *buffer = s.x[3] && s.x[4] ? static_cast<char *>(cpu.writable(s.x[3], s.x[4])) : nullptr;
            auto *found = outputPointer<group *>(cpu, s.x[5]);
            auto lookup = [&] { return guest_getgroup_r(uint32_t(s.x[0]), name, entry, buffer, s.x[4], found); };
            s.x[0] = loaderDepth ? lookup() : cpu.withoutExecutionLock(lookup);
        }},
        {"_mine_host_arm64_getgrent_r", [](Cpu &cpu, State &s) {
            auto *entry = outputPointer<group>(cpu, s.x[0]);
            auto *buffer = s.x[1] && s.x[2] ? static_cast<char *>(cpu.writable(s.x[1], s.x[2])) : nullptr;
            auto *found = outputPointer<group *>(cpu, s.x[3]);
            auto next = [&] { return guest_getgrent_r(entry, buffer, s.x[2], found); };
            s.x[0] = loaderDepth ? next() : cpu.withoutExecutionLock(next);
        }},
        {"_mine_host_arm64_lookup_protocol", [](Cpu &cpu, State &s) {
            using Lookup = protoent *(*)(const char *, int);
            static const auto lookup = reinterpret_cast<Lookup>(network_interfaces_symbol("_mine_host_lookup_protocol"));
            const char *name = optionalString(cpu, s.x[0]);
            auto *entry = outputPointer<protoent>(cpu, s.x[2]);
            auto *buffer = s.x[3] && s.x[4] ? static_cast<char *>(cpu.writable(s.x[3], s.x[4])) : nullptr;
            auto fetch = [&] { return copy_protocol(lookup(name, int(s.x[1])), entry, buffer, s.x[4]); };
            s.x[0] = loaderDepth ? fetch() : cpu.withoutExecutionLock(fetch);
        }},
        {"_mine_host_arm64_setgrent", [](Cpu &cpu, State &) {
            if (loaderDepth) guest_setgrent();
            else cpu.withoutExecutionLock(guest_setgrent);
        }},
        {"_mine_host_arm64_endgrent", [](Cpu &cpu, State &) {
            if (loaderDepth) guest_endgrent();
            else cpu.withoutExecutionLock(guest_endgrent);
        }},
        // DOM addresses are opaque handles. Guest buffers and error records
        // are checked here; libxml2 nodes remain in the shared native backend.
        {"_mine_host_arm64_xml_parse", [](Cpu &cpu, State &s) {
            const auto *bytes = s.x[0] ? cpu.readable(s.x[0], s.x[1]) : nullptr;
            auto *error = outputPointer<mine_xml_error>(cpu, s.x[3]);
            auto parse = [&] { return xml_bridge::parse(bytes, s.x[1], s.x[2], error); };
            s.x[0] = loaderDepth ? parse() : cpu.withoutExecutionLock(parse);
        }},
        {"_mine_host_arm64_xml_destroy", [](Cpu &, State &s) { xml_bridge::destroy(s.x[0]); }},
        {"_mine_host_arm64_xml_root", [](Cpu &, State &s) { s.x[0] = xml_bridge::root(s.x[0]); }},
        {"_mine_host_arm64_xml_create_document", [](Cpu &, State &s) { s.x[0] = xml_bridge::create_document(s.x[0]); }},
        {"_mine_host_arm64_xml_dtd", [](Cpu &, State &s) { s.x[0] = xml_bridge::dtd(s.x[0]); }},
        {"_mine_host_arm64_xml_create_dtd", [](Cpu &cpu, State &s) {
            const auto *bytes = s.x[0] ? cpu.readable(s.x[0], s.x[1]) : nullptr;
            auto *error = outputPointer<mine_xml_error>(cpu, s.x[3]);
            auto parse = [&] { return xml_bridge::create_dtd(bytes, s.x[1], s.x[2], error); };
            s.x[0] = loaderDepth ? parse() : cpu.withoutExecutionLock(parse);
        }},
        {"_mine_host_arm64_xml_set_dtd", [](Cpu &cpu, State &s) {
            auto *detached = outputPointer<uintptr_t>(cpu, s.x[2]);
            s.x[0] = xml_bridge::set_dtd(s.x[0], s.x[1], detached);
        }},
        {"_mine_host_arm64_xml_destroy_dtd", [](Cpu &, State &s) { xml_bridge::destroy_dtd(s.x[0]); }},
        {"_mine_host_arm64_xml_set_text", [](Cpu &cpu, State &s) {
            auto *text = optionalString(cpu, s.x[2]);
            s.x[0] = xml_bridge::set_text(s.x[0], int32_t(s.x[1]), text);
        }},
        {"_mine_host_arm64_xml_validate", [](Cpu &cpu, State &s) {
            auto *error = outputPointer<mine_xml_error>(cpu, s.x[1]);
            auto validate = [&] { return xml_bridge::validate(s.x[0], error); };
            s.x[0] = loaderDepth ? validate() : cpu.withoutExecutionLock(validate);
        }},
        {"_mine_host_arm64_xml_serialize", [](Cpu &cpu, State &s) {
            auto *buffer = s.x[2] && s.x[3] ? static_cast<char *>(cpu.writable(s.x[2], s.x[3])) : nullptr;
            auto serialize = [&] { return xml_bridge::serialize(s.x[0], int32_t(s.x[1]), buffer, s.x[3]); };
            s.x[0] = loaderDepth ? serialize() : cpu.withoutExecutionLock(serialize);
        }},
        {"_mine_host_arm64_xml_serialize_data", [](Cpu &cpu, State &s) {
            auto *output = outputPointer<uint64_t>(cpu, s.x[2]);
            auto *length = outputPointer<uint64_t>(cpu, s.x[3]);
            if (!output || !length) { s.x[0] = UINT64_MAX; return; }
            *output = *length = 0;
            void *bytes = nullptr;
            size_t size = 0;
            auto serialize = [&] { return xml_bridge::serialize_data(s.x[0], int32_t(s.x[1]), &bytes, &size); };
            int result = loaderDepth ? serialize() : cpu.withoutExecutionLock(serialize);
            std::unique_ptr<void, decltype(&guest_free)> owned(bytes, guest_free);
            if (!result && size) {
                uint64_t address = cpu.allocate(size);
                if (!address) result = -1;
                else { cpu.write(address, bytes, size); *output = address; }
            }
            if (!result) *length = size;
            s.x[0] = result;
        }},
        {"_mine_host_arm64_xml_info", [](Cpu &cpu, State &s) {
            auto *info = static_cast<struct mine_xml_info *>(cpu.writable(s.x[1], sizeof(struct mine_xml_info)));
            xml_bridge::info(s.x[0], info);
        }},
        {"_mine_host_arm64_xml_text", [](Cpu &cpu, State &s) {
            auto *buffer = s.x[2] && s.x[3] ? static_cast<char *>(cpu.writable(s.x[2], s.x[3])) : nullptr;
            s.x[0] = xml_bridge::text(s.x[0], int32_t(s.x[1]), buffer, s.x[3]);
        }},
        {"_mine_host_arm64_xml_nodes", [](Cpu &cpu, State &s) {
            auto *value = optionalString(cpu, s.x[3]);
            auto *error = outputPointer<mine_xml_error>(cpu, s.x[6]);
            size_t bytes;
            if (__builtin_mul_overflow(s.x[5], sizeof(uintptr_t), &bytes)) {
                setError(cpu, EOVERFLOW);
                s.x[0] = UINT64_MAX;
                return;
            }
            auto *buffer = s.x[4] && bytes ? static_cast<uintptr_t *>(cpu.writable(s.x[4], bytes)) : nullptr;
            auto query = [&] { return xml_bridge::nodes(s.x[0], s.x[1], int32_t(s.x[2]), value, buffer, s.x[5], error); };
            s.x[0] = loaderDepth ? query() : cpu.withoutExecutionLock(query);
        }},
        {"_mine_host_arm64_time", [](Cpu &cpu, State &s) {
            auto *output = outputPointer<int64_t>(cpu, s.x[0]);
            auto now = ::time(nullptr);
            if (now != -1 && output) *output = now;
            ioResult(cpu, s, now);
        }},
        {"_mine_host_arm64_make_time", [](Cpu &cpu, State &s) {
            marshal(cpu, s, -1, [&] {
                auto *out = outputPointer<tm>(cpu, s.x[0]);
                if (!out) { setError(cpu, EFAULT); s.x[0] = UINT64_MAX; return; }
                // Darwin and glibc use nine ints followed by offset and zone.
                static_assert(sizeof(tm) == 56 && offsetof(tm, tm_zone) == 48);
                tm local = *out;
                local.tm_zone = nullptr;
                errno = 0;
                const time_t value = s.x[1] ? ::mktime(&local) : ::timegm(&local);
                if (value == -1 && errno) { ioResult(cpu, s, -1); return; }
                local.tm_zone = local.tm_zone ? reinterpret_cast<char *>(cpu.internImageString(local.tm_zone)) : nullptr;
                *out = local;
                s.x[0] = value;
            });
        }},
        {"_mine_host_arm64_strftime", [](Cpu &cpu, State &s) {
            marshal(cpu, s, 0, [&] {
                auto *out = static_cast<char *>(cpu.writable(s.x[0], s.x[1]));
                const auto *format = cpu.cString(s.x[2]).data();
                const auto *input = inputPointer<tm>(cpu, s.x[3]);
                if (!input) { setError(cpu, EFAULT); s.x[0] = 0; return; }
                tm value = *input;
                value.tm_zone = value.tm_zone ? cpu.cString(uintptr_t(value.tm_zone)).data() : nullptr;
                LocaleScope locale(reinterpret_cast<void *>(s.x[4]));
                s.x[0] = locale ? ::strftime(out, s.x[1], format, &value) : 0;
            });
        }},
        {"_mine_host_arm64_strptime", [](Cpu &cpu, State &s) {
            marshal(cpu, s, 0, [&] {
                if (!s.x[0] || !s.x[1] || !s.x[2]) {
                    setError(cpu, EINVAL);
                    s.x[0] = 0;
                    return;
                }
                const auto *input = cpu.cString(s.x[0]).data();
                const auto *format = cpu.cString(s.x[1]).data();
                auto *output = outputPointer<tm>(cpu, s.x[2]);
                tm value = *output;
                const auto guestZone = value.tm_zone;
                value.tm_zone = nullptr;
                LocaleScope locale(reinterpret_cast<void *>(s.x[3]));
                const char *end = locale ? ::strptime(input, format, &value) : nullptr;
                if (end) {
                    value.tm_zone = value.tm_zone
                        ? reinterpret_cast<const char *>(cpu.internImageString(value.tm_zone)) : guestZone;
                    *output = value;
                }
                s.x[0] = end ? s.x[0] + (end - input) : 0;
            });
        }},
        {"_mine_host_arm64_wcsftime", [](Cpu &cpu, State &s) {
            marshal(cpu, s, 0, [&] {
                const size_t count = s.x[1];
                if (count > PTRDIFF_MAX / sizeof(wchar_t)) {
                    setError(cpu, EOVERFLOW);
                    s.x[0] = 0;
                    return;
                }
                auto *output = count ? static_cast<wchar_t *>(cpu.writable(s.x[0], count * sizeof(wchar_t))) : nullptr;
                const auto *format = wideString(cpu, s.x[2]).data();
                const auto *input = inputPointer<tm>(cpu, s.x[3]);
                if (!input) { setError(cpu, EFAULT); s.x[0] = 0; return; }
                tm value = *input;
                value.tm_zone = value.tm_zone ? cpu.cString(uintptr_t(value.tm_zone)).data() : nullptr;
                LocaleScope locale(reinterpret_cast<void *>(s.x[4]));
                s.x[0] = count && locale ? ::wcsftime(output, count, format, &value) : 0;
            });
        }},
        {"_mine_host_arm64_calendar", [](Cpu &cpu, State &s) {
            struct Calendar {
                int32_t second, minute, hour, day, month, year, weekday, yearday, daylight;
                int64_t offset;
                uint64_t zone;
            };
            static_assert(sizeof(Calendar) == 56);
            auto *output = outputPointer<Calendar>(cpu, s.x[1]);
            time_t time = s.x[0];
            tm converted{};
            if (!output) { setError(cpu, EFAULT); s.x[0] = UINT64_MAX; return; }
            if (!(s.x[2] ? ::localtime_r(&time, &converted) : ::gmtime_r(&time, &converted))) {
                ioResult(cpu, s, -1);
                return;
            }
            *output = {converted.tm_sec, converted.tm_min, converted.tm_hour, converted.tm_mday,
                       converted.tm_mon, converted.tm_year, converted.tm_wday, converted.tm_yday,
                       converted.tm_isdst, converted.tm_gmtoff,
                       converted.tm_zone ? cpu.internImageString(converted.tm_zone) : 0};
            s.x[0] = 0;
        }},
        {"_mine_host_arm64_timezone", [](Cpu &cpu, State &s) {
            ::tzset();
            auto *offset = outputPointer<int64_t>(cpu, s.x[0]);
            auto *daylight = outputPointer<int32_t>(cpu, s.x[1]);
            auto *names = static_cast<uint64_t *>(cpu.writable(s.x[2], 2 * sizeof(uint64_t)));
            if (offset) *offset = ::timezone;
            if (daylight) *daylight = ::daylight;
            for (unsigned i = 0; i < 2; ++i)
                names[i] = ::tzname[i] ? cpu.internImageString(::tzname[i]) : 0;
        }},
        {"_mine_host_arm64_dup", [](Cpu &cpu, State &s) {
            ioResult(cpu, s, socket_aware_dup(int(s.x[0]), -1));
        }},
        {"_mine_host_arm64_dup2", [](Cpu &cpu, State &s) {
            ioResult(cpu, s, socket_aware_dup(int(s.x[0]), int(s.x[1])));
        }},
        {"_mine_host_arm64_kqueue", [](Cpu &cpu, State &s) {
            static const auto create = reinterpret_cast<decltype(&::kqueue)>(
                kqueue_symbol("_mine_host_kqueue"));
            s.x[0] = withDarwinErrno(cpu, create);
        }},
        {"_mine_host_arm64_kevent", [](Cpu &cpu, State &s) {
            translatedKevent(cpu, s, s.x[5], 0, kqueue_events);
        }},
        {"_mine_host_arm64_kevent64", [](Cpu &cpu, State &s) {
            translatedKevent(cpu, s, s.x[6], unsigned(s.x[5]), kqueue_events64);
        }},
        {"_mine_host_arm64_open_directory", [](Cpu &cpu, State &s) {
            const char *path = s.x[0] ? cpu.cString(s.x[0]).data() : nullptr;
            int fd = int(s.x[1]), descriptor = -1;
            auto address = cpu.allocate(MINE_DIRECTORY_PREFIX_SIZE + sizeof(mine_dirent64), true);
            s.x[0] = 0;
            if (!address) { setError(cpu, ENOMEM); return; }
            auto *native = withDarwinErrno(cpu, [&] { return guest_open_directory(path, fd, descriptor); });
            if (!native) { cpu.release(address); return; }
            try {
                cpu.process_.openDirectories.emplace(address, native);
            } catch (const std::bad_alloc &) {
                guest_close_directory(native);
                cpu.release(address);
                setError(cpu, ENOMEM);
                return;
            }
            cpu.write(address, &descriptor, sizeof(descriptor));
            s.x[0] = address;
        }},
        {"_mine_host_arm64_read_directory", [](Cpu &cpu, State &s) {
            auto directory = cpu.process_.openDirectories.find(s.x[0]);
            if (directory == cpu.process_.openDirectories.end()) {
                setError(cpu, EBADF);
                s.x[0] = 0;
                return;
            }
            const auto *entry = withDarwinErrno(cpu, [&] { return guest_read_directory(directory->second); });
            s.x[0] = entry ? s.x[0] + MINE_DIRECTORY_PREFIX_SIZE : 0;
            if (entry) cpu.write(s.x[0], entry, sizeof(*entry));
        }},
        {"_mine_host_arm64_close_directory", [](Cpu &cpu, State &s) {
            auto directory = cpu.process_.openDirectories.extract(s.x[0]);
            if (directory.empty()) { setError(cpu, EBADF); s.x[0] = UINT64_MAX; return; }
            cpu.release(s.x[0]);
            s.x[0] = withDarwinErrno(cpu, [&] { return guest_close_directory(directory.mapped()); });
        }},
        {"_mine_host_arm64_directory_position", [](Cpu &cpu, State &s) {
            auto directory = cpu.process_.openDirectories.find(s.x[0]);
            if (directory == cpu.process_.openDirectories.end()) {
                setError(cpu, EBADF);
                s.x[0] = UINT64_MAX;
                return;
            }
            s.x[0] = withDarwinErrno(cpu, [&] {
                return guest_directory_position(directory->second, int(s.x[1]), int64_t(s.x[2]));
            });
        }},
        {"_mine_host_arm64_readlink", [](Cpu &cpu, State &s) {
            auto path = cpu.cString(s.x[0]);
            auto *out = s.x[2] ? static_cast<char *>(cpu.writable(s.x[1], s.x[2])) : nullptr;
            s.x[0] = withDarwinErrno(cpu, [&] { return guest_readlink(path.data(), out, s.x[2]); });
        }},
        {"_mine_host_arm64_access", [](Cpu &cpu, State &s) {
            auto *path = optionalString(cpu, s.x[0]);
            s.x[0] = withDarwinErrno(cpu, [&] { return guest_access(path, int(s.x[1])); });
        }},
        {"_mine_host_arm64_faccessat", [](Cpu &cpu, State &s) {
            using Access = int (*)(int, const char *, int, int);
            static const auto access = reinterpret_cast<Access>(filesystem_symbol("_mine_host_faccessat"));
            marshal(cpu, s, -1, [&] {
                const auto *path = optionalString(cpu, s.x[1]);
                s.x[0] = withDarwinErrno(cpu, [&] { return access(s.x[0], path, s.x[2], s.x[3]); });
            });
        }},
        {"_mine_host_arm64_unlinkat", [](Cpu &cpu, State &s) {
            auto *path = optionalString(cpu, s.x[1]);
            s.x[0] = withDarwinErrno(cpu, [&] { return guest_unlinkat(int(s.x[0]), path, int(s.x[2])); });
        }},
        {"_mine_host_arm64_chdir", [](Cpu &cpu, State &s) {
            auto *path = optionalString(cpu, s.x[0]);
            s.x[0] = withDarwinErrno(cpu, [&] { return guest_chdir(path); });
        }},
        {"_mine_host_arm64_fchdir", [](Cpu &cpu, State &s) {
            using ChangeDirectory = int (*)(int);
            static const auto chdir = reinterpret_cast<ChangeDirectory>(filesystem_symbol("_mine_host_fchdir"));
            s.x[0] = withDarwinErrno(cpu, [&] { return chdir(s.x[0]); });
        }},
        {"_mine_host_arm64_pthread_chdir_np", [](Cpu &cpu, State &s) {
            const auto *path = optionalString(cpu, s.x[0]);
            s.x[0] = withDarwinErrno(cpu, [&] { return guest_pthread_chdir(path); });
        }},
        {"_mine_host_arm64_pthread_fchdir_np", [](Cpu &cpu, State &s) {
            s.x[0] = withDarwinErrno(cpu, [&] { return guest_pthread_fchdir(int(s.x[0])); });
        }},
        {"_mine_host_arm64_chown", [](Cpu &cpu, State &s) {
            auto *path = optionalString(cpu, s.x[0]);
            s.x[0] = withDarwinErrno(cpu, [&] { return guest_chown(path, s.x[1], s.x[2]); });
        }},
        {"_mine_host_arm64_fchownat", [](Cpu &cpu, State &s) {
            using ChangeOwner = int (*)(int, const char *, uid_t, gid_t, int);
            static const auto chown = reinterpret_cast<ChangeOwner>(filesystem_symbol("_mine_host_fchownat"));
            marshal(cpu, s, -1, [&] {
                const auto *path = optionalString(cpu, s.x[1]);
                s.x[0] = withDarwinErrno(cpu, [&] { return chown(s.x[0], path, s.x[2], s.x[3], s.x[4]); });
            });
        }},
        {"_mine_host_arm64_linkat", [](Cpu &cpu, State &s) {
            using Link = int (*)(int, const char *, int, const char *, int);
            static const auto link = reinterpret_cast<Link>(filesystem_symbol("_mine_host_linkat"));
            marshal(cpu, s, -1, [&] {
                const auto *source = optionalString(cpu, s.x[1]);
                const auto *dest = optionalString(cpu, s.x[3]);
                s.x[0] = withDarwinErrno(cpu, [&] { return link(s.x[0], source, s.x[2], dest, s.x[4]); });
            });
        }},
        {"_mine_host_arm64_symlinkat", [](Cpu &cpu, State &s) {
            using Symlink = int (*)(const char *, int, const char *);
            static const auto symlink = reinterpret_cast<Symlink>(filesystem_symbol("_mine_host_symlinkat"));
            marshal(cpu, s, -1, [&] {
                const auto *target = optionalString(cpu, s.x[0]);
                const auto *path = optionalString(cpu, s.x[2]);
                s.x[0] = withDarwinErrno(cpu, [&] { return symlink(target, s.x[1], path); });
            });
        }},
        {"_mine_host_arm64_readlinkat", [](Cpu &cpu, State &s) {
            using Readlink = ssize_t (*)(int, const char *, char *, size_t);
            static const auto readlink = reinterpret_cast<Readlink>(filesystem_symbol("_mine_host_readlinkat"));
            marshal(cpu, s, -1, [&] {
                const auto *path = optionalString(cpu, s.x[1]);
                auto *output = s.x[2] ? static_cast<char *>(cpu.writable(s.x[2], s.x[3])) : nullptr;
                s.x[0] = withDarwinErrno(cpu, [&] { return readlink(s.x[0], path, output, s.x[3]); });
            });
        }},
        {"_mine_host_arm64_mkdirat", [](Cpu &cpu, State &s) {
            auto *path = optionalString(cpu, s.x[1]);
            s.x[0] = withDarwinErrno(cpu, [&] { return guest_mkdirat(int(s.x[0]), path, s.x[2]); });
        }},
        {"_mine_host_arm64_renameatx", [](Cpu &cpu, State &s) {
            auto *from = optionalString(cpu, s.x[1]), *to = optionalString(cpu, s.x[3]);
            s.x[0] = withDarwinErrno(cpu, [&] { return guest_renameatx(int(s.x[0]), from, int(s.x[2]), to, s.x[4]); });
        }},
        {"_mine_host_arm64_chmodat", [](Cpu &cpu, State &s) {
            auto *path = optionalString(cpu, s.x[1]);
            s.x[0] = withDarwinErrno(cpu, [&] { return guest_chmodat(int(s.x[0]), path, s.x[2], int(s.x[3])); });
        }},
        {"_mine_host_arm64_link", [](Cpu &cpu, State &s) {
            auto *from = optionalString(cpu, s.x[0]), *to = optionalString(cpu, s.x[1]);
            s.x[0] = withDarwinErrno(cpu, [&] { return guest_link(from, to); });
        }},
        {"_mine_host_arm64_symlink", [](Cpu &cpu, State &s) {
            auto *from = optionalString(cpu, s.x[0]), *to = optionalString(cpu, s.x[1]);
            s.x[0] = withDarwinErrno(cpu, [&] { return guest_symlink(from, to); });
        }},
        {"_mine_host_arm64_statvfs", [](Cpu &cpu, State &s) {
            auto *path = optionalString(cpu, s.x[0]);
            auto *out = outputPointer<mine_statvfs>(cpu, s.x[2]);
            s.x[0] = withDarwinErrno(cpu, [&] { return guest_statvfs(path, int(s.x[1]), out); });
        }},
        {"_mine_host_arm64_fstatfs", [](Cpu &cpu, State &s) {
            auto *out = outputPointer<mine_statfs>(cpu, s.x[1]);
            s.x[0] = withDarwinErrno(cpu, [&] { return guest_fstatfs(int(s.x[0]), out); });
        }},
        {"_mine_host_arm64_statfs", [](Cpu &cpu, State &s) {
            marshal(cpu, s, -1, [&] {
                if (!s.x[0] || !s.x[1]) { setError(cpu, EFAULT); s.x[0] = UINT64_MAX; return; }
                const std::string path(cpu.cString(s.x[0]));
                const uint64_t output = s.x[1];
                mine_statfs stat{};
                cpu.writable(output, sizeof(stat));
                auto read = [&] { return guest_statfs(path.c_str(), &stat); };
                const auto result = withDarwinErrno(cpu, [&] {
                    return loaderDepth ? read() : cpu.withoutExecutionLock(read);
                });
                if (!result) cpu.write(output, &stat, sizeof(stat));
                s.x[0] = result;
            });
        }},
        {"_mine_host_getmntinfo", [](Cpu &cpu, State &s) {
            marshal(cpu, s, -1, [&] {
                // Darwin's $INODE64 spelling; CoreServices enumerates the mount
                // table through it. The shared adapter writes mine_statfs, which
                // sdk/include/sys/mount.h already declares layout-identical.
                using Info = int (*)(mine_statfs *, int);
                static const auto info = reinterpret_cast<Info>(filesystem_symbol("_mine_host_getmntinfo"));
                const int capacity = int(s.x[1]);
                if (!info) { s.x[0] = uint64_t(-1); setError(cpu, ENOTSUP); return; }
                auto *values = s.x[0]
                    ? static_cast<mine_statfs *>(cpu.writable(s.x[0],
                                                              size_t(capacity) * sizeof(mine_statfs)))
                    : nullptr;
                s.x[0] = withDarwinErrno(cpu, [&] { return info(values, capacity); });
            });
        }},
        {"_mine_host_arm64_flock", [](Cpu &cpu, State &s) {
            auto perform = [&] {
                return withDarwinErrno(cpu, [&] { return guest_flock(int(s.x[0]), int(s.x[1])); });
            };
            // Errno translation writes guest memory, so only the native wait
            // may run while the other guest threads hold the execution lock.
            const int operation = s.x[1];
            if (!loaderDepth && (operation == LOCK_SH || operation == LOCK_EX)) {
                auto lock = [&] { return ::flock(int(s.x[0]), operation); };
                ioResult(cpu, s, cpu.withoutExecutionLock(lock));
            } else s.x[0] = perform();
        }},
        {"_mine_host_arm64_fchown", [](Cpu &cpu, State &s) {
            // The shared filesystem adapter already exports a typed fchown; this
            // is the same entry the x86_64 runtime resolves by name.
            using Fchown = int (*)(int, uint32_t, uint32_t);
            const auto fchown = reinterpret_cast<Fchown>(filesystem_symbol("_mine_host_fchown"));
            if (!fchown) { s.x[0] = uint64_t(-1); setError(cpu, ENOTSUP); return; }
            s.x[0] = uint64_t(int64_t(fchown(int(s.x[0]), uint32_t(s.x[1]), uint32_t(s.x[2]))));
        }},
        {"_mine_host_arm64_utimensat", [](Cpu &cpu, State &s) {
            auto *path = optionalString(cpu, s.x[1]);
            using Times = mine_file_time[2];
            auto *times = inputPointer<Times>(cpu, s.x[2]);
            s.x[0] = withDarwinErrno(cpu, [&] {
                return guest_utimensat(int(s.x[0]), path, times ? *times : nullptr, int(s.x[3]));
            });
        }},
        {"_mine_host_arm64_getcwd", [](Cpu &cpu, State &s) {
            auto *buffer = s.x[1] && s.x[0] ? static_cast<char *>(cpu.writable(s.x[0], s.x[1])) : nullptr;
            if (!buffer) { setError(cpu, EINVAL); s.x[0] = 0; return; }
            s.x[0] = reinterpret_cast<uintptr_t>(withDarwinErrno(cpu, [&] { return guest_getcwd(buffer, s.x[1]); }));
        }},
        {"_mine_host_arm64_realpath", [](Cpu &cpu, State &s) {
            auto *path = optionalString(cpu, s.x[0]);
            auto *buffer = s.x[1] ? static_cast<char *>(cpu.writable(s.x[1], 1024)) : nullptr;
            if (!path || !buffer) { setError(cpu, EINVAL); s.x[0] = 0; return; }
            s.x[0] = reinterpret_cast<uintptr_t>(withDarwinErrno(cpu, [&] { return guest_realpath(path, buffer); }));
        }},
        {"_mine_host_arm64_temporary", [](Cpu &cpu, State &s) {
            if (!s.x[0]) { setError(cpu, EINVAL); s.x[0] = UINT64_MAX; return; }
            const auto length = cpu.cString(s.x[0]).size();
            auto *path = static_cast<char *>(cpu.writable(s.x[0], length + 1));
            s.x[0] = withDarwinErrno(cpu, [&] { return s.x[1] ? (guest_mkdtemp(path) ? 0 : -1) : guest_mkstemp(path); });
        }},
        {"_mine_host_arm64_fcopyfile", [](Cpu &cpu, State &s) {
            auto *copied = outputPointer<int64_t>(cpu, s.x[3]);
            s.x[0] = withDarwinErrno(cpu, [&] { return guest_fcopyfile(int(s.x[0]), int(s.x[1]), s.x[2], copied); });
        }},
        {"_mine_host_arm64_copyfile", [](Cpu &cpu, State &s) {
            marshal(cpu, s, -1, [&] {
                const char *source = optionalString(cpu, s.x[0]);
                const char *destination = optionalString(cpu, s.x[1]);
                auto *copied = outputPointer<int64_t>(cpu, s.x[3]);
                s.x[0] = withDarwinErrno(cpu, [&] { return guest_copyfile(source, destination, unsigned(s.x[2]), copied); });
            });
        }},
        {"_mine_host_arm64_truncate", [](Cpu &cpu, State &s) {
            const char *path = optionalString(cpu, s.x[0]);
            s.x[0] = withDarwinErrno(cpu, [&] { return guest_truncate(path, int64_t(s.x[1])); });
        }},
        {"_mine_host_arm64_mkfifoat", [](Cpu &cpu, State &s) {
            const char *path = optionalString(cpu, s.x[1]);
            s.x[0] = withDarwinErrno(cpu, [&] { return guest_mkfifoat(int(s.x[0]), path, unsigned(s.x[2])); });
        }},
        {"_mine_host_arm64_file_upload_snapshot", [](Cpu &cpu, State &s) {
            marshal(cpu, s, -1, [&] {
                auto *cancel = static_cast<const uint64_t *>(cpu.readable(s.x[3], sizeof(uint64_t)));
                const int source = s.x[0], destination = s.x[1], staging = s.x[2];
                const uint64_t generation = s.x[4];
                auto snapshot = [&] { return guest_file_upload_snapshot(source, destination, staging, cancel, generation); };
                // The coordinator stays alive for this call. Its atomic
                // cancellation word is also accessed by other guest threads.
                s.x[0] = withDarwinErrno(cpu, [&] {
                    return loaderDepth ? snapshot() : cpu.withoutExecutionLock(snapshot);
                });
            });
        }},
        {"_mine_host_arm64_clonefile", [](Cpu &cpu, State &s) {
            marshal(cpu, s, -1, [&] {
                auto *from = optionalString(cpu, s.x[1]);
                auto *to = optionalString(cpu, s.x[3]);
                s.x[0] = withDarwinErrno(cpu, [&] {
                    return guest_clonefile(int(s.x[0]), from, int(s.x[2]), to, unsigned(s.x[4]));
                });
            });
        }},
        {"_mine_host_arm64_xattr", [](Cpu &cpu, State &s) {
            marshal(cpu, s, -1, [&] {
                int operation = int(s.x[0]);
                const char *path = optionalString(cpu, s.x[1]);
                const char *name = optionalString(cpu, s.x[3]);
                void *data = nullptr;
                if (s.x[4] && s.x[5])
                    data = operation == 1 ? const_cast<void *>(cpu.readable(s.x[4], s.x[5]))
                                          : cpu.writable(s.x[4], s.x[5]);
                s.x[0] = withDarwinErrno(cpu, [&] {
                    return guest_xattr(operation, path, int(s.x[2]), name, data,
                                       s.x[5], uint32_t(s.x[6]), int(s.x[7]));
                });
            });
        }},
        {"_mine_host_arm64_file_set_birth_time", [](Cpu &cpu, State &s) {
            marshal(cpu,s,-1,[&] {
                const char *path=optionalString(cpu,s.x[0]);
                mine_file_time value{};
                if(s.x[1])cpu.read(s.x[1],&value,sizeof(value));
                s.x[0]=withDarwinErrno(cpu,[&] {
                    return guest_file_set_birth_time(path,s.x[1]?&value:nullptr,unsigned(s.x[2]));
                });
            });
        }},
        {"_mine_host_arm64_file_set_immutable", [](Cpu &cpu, State &s) {
            marshal(cpu,s,-1,[&] {
                const char *path=optionalString(cpu,s.x[0]);
                s.x[0]=withDarwinErrno(cpu,[&] {
                    return guest_file_set_immutable(path,unsigned(s.x[1]),unsigned(s.x[2]));
                });
            });
        }},
        {"_mine_host_arm64_file_reference_create", [](Cpu &cpu, State &s) {
            static_assert(sizeof(mine_file_reference)==32);
            marshal(cpu,s,-1,[&] {
                const auto pathAddress=s.x[0],outputAddress=s.x[1];
                std::string path;
                if (pathAddress) path=cpu.cString(pathAddress);
                mine_file_reference reference{};
                if (outputAddress) {
                    cpu.read(outputAddress,&reference,sizeof(reference));
                    cpu.writable(outputAddress,sizeof(reference));
                }
                const auto result=withDarwinErrno(cpu,[&] {
                    auto operation=[&] { return guest_file_reference_create(pathAddress?path.c_str():nullptr,
                                                          outputAddress?&reference:nullptr); };
                    return loaderDepth ? operation() : cpu.withoutExecutionLock(operation);
                });
                if (!result && outputAddress) cpu.write(outputAddress,&reference,sizeof(reference));
                s.x[0]=result;
            });
        }},
        {"_mine_host_arm64_file_reference_path", [](Cpu &cpu, State &s) {
            marshal(cpu,s,-1,[&] {
                const auto referenceAddress=s.x[0],outputAddress=s.x[1];
                mine_file_reference reference{};
                if (referenceAddress) cpu.read(referenceAddress,&reference,sizeof(reference));
                const auto capacity=s.x[2];
                char path[MINE_FILE_REFERENCE_PATH_CAPACITY];
                const auto localCapacity=std::min<uint64_t>(capacity,sizeof(path));
                if (outputAddress && capacity) cpu.writable(outputAddress,1);
                const auto result=withDarwinErrno(cpu,[&] {
                    auto operation=[&] { return guest_file_reference_path(referenceAddress?&reference:nullptr,
                        outputAddress&&capacity?path:nullptr,localCapacity); };
                    return loaderDepth ? operation() : cpu.withoutExecutionLock(operation);
                });
                if (result>0 && capacity && outputAddress) cpu.write(outputAddress,path,result);
                s.x[0]=result;
            });
        }},
        {"_mine_host_arm64_file_is_alias", [](Cpu &cpu, State &s) {
            auto *path = optionalString(cpu, s.x[0]);
            s.x[0] = withDarwinErrno(cpu, [&] { return guest_file_is_alias(path); });
        }},
        {"_mine_host_arm64_read_attribute", [](Cpu &cpu, State &s) {
            auto *path = optionalString(cpu, s.x[0]), *name = optionalString(cpu, s.x[1]);
            auto *data = s.x[3] && s.x[2] ? cpu.writable(s.x[2], s.x[3]) : nullptr;
            s.x[0] = withDarwinErrno(cpu, [&] { return guest_read_attribute(path, name, data, s.x[3], s.x[4]); });
        }},
        {"_mine_host_arm64_write_attribute", [](Cpu &cpu, State &s) {
            auto *path = optionalString(cpu, s.x[0]), *name = optionalString(cpu, s.x[1]);
            const auto *data = s.x[3] && s.x[2] ? cpu.readable(s.x[2], s.x[3]) : nullptr;
            s.x[0] = withDarwinErrno(cpu, [&] { return guest_write_attribute(path, name, data, s.x[3], s.x[4]); });
        }},
        {"_mine_host_arm64_remove_attribute", [](Cpu &cpu, State &s) {
            auto *path = optionalString(cpu, s.x[0]), *name = optionalString(cpu, s.x[1]);
            s.x[0] = withDarwinErrno(cpu, [&] { return guest_remove_attribute(path, name, s.x[2]); });
        }},
        {"_mine_host_arm64_read", [](Cpu &cpu, State &s) {
            withIO(cpu, s, [&](int fd, uint64_t ptr, size_t len) {
                return cpu.transferDescriptor(fd, ptr, len, true);
            });
        }},
        {"_mine_host_arm64_write", [](Cpu &cpu, State &s) {
            withIO(cpu, s, [&](int fd, uint64_t ptr, size_t len) {
                return cpu.transferDescriptor(fd, ptr, len, false);
            });
        }},
        {"_mine_host_arm64_pipe", [](Cpu &cpu, State &s) {
            if (s.x[0]) ioResult(cpu, s, cpu.createPipe(s.x[0]));
            else { setError(cpu, EFAULT); s.x[0] = UINT64_MAX; }
        }},
        {"_mine_host_arm64_ulock_wait", [](Cpu &cpu, State &s) {
            const uint32_t operation = s.x[0];
            const unsigned code = operation & 255;
            const bool noErrno = operation & 0x01000000;
            int error = EINVAL;
            if ((code == 1 || code == 5) && !(operation & ~0x010000ffu)) {
                try {
                    error = cpu.waitUlock(s.x[1], s.x[2], uint32_t(s.x[3]), code == 5 ? 8 : 4);
                } catch (const Error &failure) {
                    if (failure.code != "arm64_data_address") throw;
                    error = EFAULT;
                }
            }
            if (error && !noErrno) setError(cpu, error);
            s.x[0] = error ? int64_t(noErrno ? -darwin_errno(error) : -1) : 0;
        }},
        {"_mine_host_arm64_ulock_wake", [](Cpu &cpu, State &s) {
            const uint32_t operation = s.x[0];
            const unsigned code = operation & 255;
            const bool noErrno = operation & 0x01000000;
            int error = EINVAL;
            if ((code == 1 || code == 5) && !(operation & ~0x010001ffu) && s.x[1] &&
                !(s.x[1] & (code == 5 ? 7 : 3)))
                error = cpu.wakeUlock(s.x[1], code == 5 ? 8 : 4, operation & 0x100);
            if (error && !noErrno) setError(cpu, error);
            s.x[0] = error ? int64_t(noErrno ? -darwin_errno(error) : -1) : 0;
        }},
        {"_mine_host_arm64_openat", [](Cpu &cpu, State &s) {
            ioResult(cpu, s, cpu.openFile(int(s.x[0]), s.x[1], int(s.x[2]), unsigned(s.x[3])));
        }},
        {"_mine_host_arm64_stat_at", [](Cpu &cpu, State &s) {
            auto path = s.x[1] ? cpu.cString(s.x[1]).data() : nullptr;
            auto *out = s.x[2] ? static_cast<mine_stat64 *>(cpu.writable(s.x[2], sizeof(mine_stat64))) : nullptr;
            s.x[0] = withDarwinErrno(cpu, [&] { return guest_stat_at(int(s.x[0]), path, out, int(s.x[3])); });
        }},
        {"_mine_host_arm64_pread", [](Cpu &cpu, State &s) {
            withIO(cpu, s, [&](int fd, uint64_t address, size_t size) {
                auto *out = size ? cpu.writable(address, size) : nullptr;
                auto read = [&] { return ::pread(fd, out, size, int64_t(s.x[3])); };
                return loaderDepth ? read() : cpu.withoutExecutionLock(read);
            });
        }},
        {"_mine_host_arm64_pwrite", [](Cpu &cpu, State &s) {
            withIO(cpu, s, [&](int fd, uint64_t address, size_t size) {
                const auto *data = size ? cpu.readable(address, size) : nullptr;
                auto write = [&] { return ::pwrite(fd, data, size, int64_t(s.x[3])); };
                return loaderDepth ? write() : cpu.withoutExecutionLock(write);
            });
        }},
        {"_mine_host_arm64_lseek", [](Cpu &cpu, State &s) {
            int origin = int(s.x[2]);
            if (origin == 3) origin = SEEK_HOLE;
            else if (origin == 4) origin = SEEK_DATA;
            ioResult(cpu, s, ::lseek(int(s.x[0]), int64_t(s.x[1]), origin));
        }},
        {"_mine_host_arm64_fcntl", [](Cpu &cpu, State &s) {
            const int command = int(s.x[1]);
            auto argument = s.x[2];
            if (argument && command >= 7 && command <= 9)
                cpu.writable(argument, sizeof(mine_flock64));
            if (argument && command == 50) cpu.writable(argument, 1024);
            s.x[0] = withDarwinErrno(cpu, [&] {
                auto fcntl = [&] { return guest_fcntl(int(s.x[0]), command, argument); };
                return command == 9 && !loaderDepth ? cpu.withoutExecutionLock(fcntl) : fcntl();
            });
        }},
        {"_mine_host_arm64_fpathconf", [](Cpu &cpu, State &s) {
            s.x[0] = withDarwinErrno(cpu, [&] { return guest_fpathconf(int(s.x[0]), int(s.x[1])); });
        }},
        {"_mine_host_arm64_pathconf", [](Cpu &cpu, State &s) {
            using Pathconf = long (*)(const char *, int);
            static const auto query = reinterpret_cast<Pathconf>(filesystem_symbol("_mine_host_pathconf"));
            marshal(cpu, s, -1, [&] {
                const char *path = optionalString(cpu, s.x[0]);
                s.x[0] = withDarwinErrno(cpu, [&] { return query(path, int(s.x[1])); });
            });
        }},
        {"_mine_host_arm64_terminal_size", [](Cpu &cpu, State &s) {
            static_assert(sizeof(winsize) == 8);
            marshal(cpu, s, -1, [&] {
                ioResult(cpu, s, ::ioctl(int(s.x[0]), TIOCGWINSZ, outputPointer<winsize>(cpu, s.x[1])));
            });
        }},
        {"_mine_host_arm64_getattrlist", [](Cpu &cpu, State &s) {
            const auto *path = s.x[1] ? cpu.cString(s.x[1]).data() : nullptr;
            const auto *attrs = inputPointer<attrlist>(cpu, s.x[2]);
            auto *out = s.x[3] && s.x[4] ? cpu.writable(s.x[3], s.x[4]) : nullptr;
            s.x[0] = withDarwinErrno(cpu, [&] {
                return guest_getattrlist(int(s.x[0]), path, attrs, out, s.x[4], s.x[5]);
            });
        }},
        {"_mine_host_arm64_getattrlistbulk", [](Cpu &cpu, State &s) {
            const auto *attrs = inputPointer<attrlist>(cpu, s.x[1]);
            auto *out = s.x[2] && s.x[3] ? cpu.writable(s.x[2], s.x[3]) : nullptr;
            s.x[0] = withDarwinErrno(cpu, [&] {
                return guest_getattrlistbulk(int(s.x[0]), attrs, out, s.x[3], s.x[4]);
            });
        }},
        {"_mine_host_arm64_searchfs", [](Cpu &cpu, State &s) {
            const auto *path = optionalString(cpu, s.x[0]);
            const auto *input = inputPointer<CatalogSearchBlock>(cpu, s.x[1]);
            CatalogSearchBlock block{};
            if (input) {
                block = *input;
                block.returnattrs = inputPointer<attrlist>(cpu, reinterpret_cast<uintptr_t>(input->returnattrs));
                if (input->returnbuffer && input->returnbuffersize)
                    block.returnbuffer = cpu.writable(reinterpret_cast<uintptr_t>(input->returnbuffer), input->returnbuffersize);
                // Let searchfs reject oversized bounds before mapping them.
                if (input->searchparams1 && input->sizeofsearchparams1 && input->sizeofsearchparams1 <= SEARCHFS_MAX_SEARCHPARMS)
                    block.searchparams1 = cpu.readable(reinterpret_cast<uintptr_t>(input->searchparams1), input->sizeofsearchparams1);
                if (input->searchparams2 && input->sizeofsearchparams2 && input->sizeofsearchparams2 <= SEARCHFS_MAX_SEARCHPARMS)
                    block.searchparams2 = cpu.readable(reinterpret_cast<uintptr_t>(input->searchparams2), input->sizeofsearchparams2);
            }
            auto *matches = outputPointer<uint64_t>(cpu, s.x[2]);
            auto *state = outputPointer<CatalogSearchState>(cpu, s.x[5]);
            s.x[0] = withDarwinErrno(cpu, [&] {
                auto search = [&] { return guest_searchfs(path, input ? &block : nullptr, matches, s.x[3], s.x[4], state); };
                return loaderDepth ? search() : cpu.withoutExecutionLock(search);
            });
        }},
        {"_mine_host_searchfs_set_packages", [](Cpu &cpu, State &s) {
            const auto length = size_t(s.x[1]);
            const char *bytes = s.x[0] ? reinterpret_cast<const char *>(s.x[0]) : nullptr;
            if (bytes && length && length <= 1024 * 1024)
                bytes = static_cast<const char *>(cpu.readable(s.x[0], length));
            s.x[0] = withDarwinErrno(cpu, [&] { return guest_searchfs_set_packages(bytes, length); });
        }},
        {"_mine_host_arm64_fsgetpath", [](Cpu &cpu, State &s) {
            auto *out = s.x[0] && s.x[1] ? static_cast<char *>(cpu.writable(s.x[0], s.x[1])) : nullptr;
            const auto *id = inputPointer<mine_fsid>(cpu, s.x[2]);
            s.x[0] = withDarwinErrno(cpu, [&] { return guest_fsgetpath(out, s.x[1], id, s.x[3]); });
        }},
        {"_mine_host_arm64_ftruncate", [](Cpu &cpu, State &s) {
            ioResult(cpu, s, ::ftruncate(int(s.x[0]), int64_t(s.x[1])));
        }},
        {"_mine_host_arm64_fsync", [](Cpu &cpu, State &s) {
            ioResult(cpu, s, ::fsync(int(s.x[0])));
        }},
        {"_mine_host_arm64_issetugid", [](Cpu &, State &s) {
            s.x[0] = process_issetugid();
        }},
        {"_mine_host_arm64_sysconf", [](Cpu &cpu, State &s) {
            s.x[0] = withDarwinErrno(cpu, [&] { return guest_sysconf(int(s.x[0])); });
        }},
        {"_mine_host_arm64_dispatch_futex", [](Cpu &cpu, State &s) {
            const int operation = int(s.x[1]);
            const int command = operation & FUTEX_CMD_MASK;
            const bool waiting = command == FUTEX_WAIT || command == FUTEX_LOCK_PI || command == FUTEX_WAIT_BITSET;
            if (!waiting && command != FUTEX_WAKE && command != FUTEX_UNLOCK_PI) {
                setError(cpu, ENOSYS);
                s.x[0] = UINT64_MAX;
                return;
            }
            auto *address = outputPointer<uint32_t>(cpu, s.x[0]);
            auto *other = outputPointer<uint32_t>(cpu, s.x[4]);
            const auto *input = inputPointer<GuestTime>(cpu, s.x[3]);
            GuestTime timeout = input ? *input : GuestTime{};
            s.x[0] = withDarwinErrno(cpu, [&] {
                const auto futex = [&] { return host_dispatch_futex(address, operation, s.x[2],
                                                                    input ? &timeout : nullptr, other, s.x[5]); };
                if (waiting && loaderDepth) {
                    guest_errno = darwin_errno(EDEADLK);
                    return -1;
                }
                return waiting ? cpu.withoutExecutionLock(futex) : futex();
            });
        }},
        {"_mine_host_arm64_dispatch_gettid", [](Cpu &cpu, State &s) { s.x[0] = cpu.nativeThreadId_; }},
        {"_mine_host_arm64_dispatch_epoll_create1", [](Cpu &cpu, State &s) {
            s.x[0] = withDarwinErrno(cpu, [&] { return host_dispatch_epoll_create1(int(s.x[0])); });
        }},
        {"_mine_host_arm64_dispatch_epoll_ctl", [](Cpu &cpu, State &s) {
            const auto *event = inputPointer<GuestEvent>(cpu, s.x[3]);
            s.x[0] = withDarwinErrno(cpu, [&] {
                return host_dispatch_epoll_ctl(int(s.x[0]), int(s.x[1]), int(s.x[2]), event);
            });
        }},
        {"_mine_host_arm64_dispatch_epoll_wait", [](Cpu &cpu, State &s) {
            const int count = int(s.x[2]), timeout = int(s.x[3]);
            GuestEvent *events = nullptr;
            if (s.x[1] && count > 0 && count <= INT32_MAX / int(sizeof(GuestEvent)))
                events = static_cast<GuestEvent *>(cpu.writable(s.x[1], size_t(count) * sizeof(GuestEvent)));
            s.x[0] = withDarwinErrno(cpu, [&] {
                auto wait = [&] { return host_dispatch_epoll_wait(int(s.x[0]), events, count, timeout); };
                return loaderDepth || !timeout ? wait() : cpu.withoutExecutionLock(wait);
            });
        }},
        {"_mine_host_arm64_dispatch_eventfd", [](Cpu &cpu, State &s) {
            s.x[0] = withDarwinErrno(cpu, [&] { return host_dispatch_eventfd(unsigned(s.x[0]), int(s.x[1])); });
        }},
        {"_mine_host_arm64_dispatch_eventfd_read", [](Cpu &cpu, State &s) {
            auto *value = outputPointer<uint64_t>(cpu, s.x[1]);
            s.x[0] = withDarwinErrno(cpu, [&] {
                auto read = [&] { return host_dispatch_eventfd_read(int(s.x[0]), value); };
                return loaderDepth ? read() : cpu.withoutExecutionLock(read);
            });
        }},
        {"_mine_host_arm64_dispatch_eventfd_write", [](Cpu &cpu, State &s) {
            s.x[0] = withDarwinErrno(cpu, [&] {
                auto write = [&] { return host_dispatch_eventfd_write(int(s.x[0]), s.x[1]); };
                return loaderDepth ? write() : cpu.withoutExecutionLock(write);
            });
        }},
        {"_mine_host_arm64_dispatch_timerfd_create", [](Cpu &cpu, State &s) {
            s.x[0] = withDarwinErrno(cpu, [&] { return host_dispatch_timerfd_create(int(s.x[0]), int(s.x[1])); });
        }},
        {"_mine_host_arm64_dispatch_timerfd_settime", [](Cpu &cpu, State &s) {
            const auto *next = inputPointer<GuestTimer>(cpu, s.x[2]);
            auto *old = outputPointer<GuestTimer>(cpu, s.x[3]);
            s.x[0] = withDarwinErrno(cpu, [&] {
                return host_dispatch_timerfd_settime(int(s.x[0]), int(s.x[1]), next, old);
            });
        }},
        {"_mine_host_arm64_dispatch_signalfd", [](Cpu &cpu, State &s) {
            const auto *mask = inputPointer<uint32_t>(cpu, s.x[1]);
            s.x[0] = withDarwinErrno(cpu, [&] { return host_dispatch_signalfd(int(s.x[0]), mask, int(s.x[2])); });
        }},
        {"_mine_host_arm64_dispatch_ioctl", [](Cpu &cpu, State &s) {
            const auto request = s.x[1];
            if (request == MINE_DARWIN_TIOCSWINSZ) {
                auto *size = const_cast<winsize *>(inputPointer<winsize>(cpu, s.x[2]));
                s.x[0] = withDarwinErrno(cpu, [&] { return host_dispatch_ioctl(int(s.x[0]), request, size); });
                return;
            }
            const bool input = request == MINE_DARWIN_FIONBIO;
            if (!input && request != MINE_DARWIN_FIONREAD && request != 0x5411 && request != 0x541b) {
                setError(cpu, ENOTTY);
                s.x[0] = UINT64_MAX;
                return;
            }
            auto *value = input ? const_cast<int *>(inputPointer<int>(cpu, s.x[2])) :
                outputPointer<int>(cpu, s.x[2]);
            s.x[0] = withDarwinErrno(cpu, [&] { return host_dispatch_ioctl(int(s.x[0]), request, value); });
        }},
        {"_mine_host_arm64_dispatch_clock", [](Cpu &cpu, State &s) {
            auto *value = outputPointer<GuestTime>(cpu, s.x[1]);
            s.x[0] = withDarwinErrno(cpu, [&] { return host_dispatch_clock(int(s.x[0]), value); });
        }},
        {"_mine_host_arm64_dispatch_fadvise", [](Cpu &, State &s) {
            s.x[0] = host_dispatch_fadvise(int(s.x[0]), int64_t(s.x[1]), int64_t(s.x[2]), int(s.x[3]));
        }},
        {"_mine_host_arm64_poll", [](Cpu &cpu,State &s) {
            static_assert(sizeof(pollfd)==8 && offsetof(pollfd,events)==4 && offsetof(pollfd,revents)==6);
            const unsigned count=uint32_t(s.x[1]);
            const int timeout=int(s.x[2]);
            const uint64_t address=s.x[0];
            marshal(cpu,s,-1,[&] {
                if (count && !address) { setError(cpu,EFAULT); s.x[0]=UINT64_MAX; return; }
                rlimit limit{};
                if (!getrlimit(RLIMIT_NOFILE,&limit) && count>limit.rlim_cur) {
                    setError(cpu,EINVAL); s.x[0]=UINT64_MAX; return;
                }
                if (count) cpu.writable(address,size_t(count)*sizeof(pollfd));
                std::vector<pollfd> fds(count);
                if (count) cpu.read(address,fds.data(),size_t(count)*sizeof(pollfd));
                using Poll=int (*)(pollfd *,unsigned,int);
                static const auto pollFn=reinterpret_cast<Poll>(filesystem_symbol("_mine_host_poll"));
                const bool cancellable = timeout && !loaderDepth && cpu.cancellationEnabled_ &&
                    cpu.process_.threaded.load(std::memory_order_acquire);
                if (cancellable) {
                    if (cpu.cancellationRequested_) { setError(cpu,EINTR); s.x[0]=UINT64_MAX; return; }
                    if (cpu.cancelEvent_ < 0) cpu.cancelEvent_ = ::eventfd(0, EFD_CLOEXEC | EFD_NONBLOCK);
                    if (cpu.cancelEvent_ < 0) { ioResult(cpu,s,-1); return; }
                    fds.push_back({cpu.cancelEvent_, POLLIN, 0});
                }
                auto wait=[&] { return pollFn(fds.data(),unsigned(fds.size()),timeout); };
                int ready=withDarwinErrno(cpu,[&] { return loaderDepth || !timeout ? wait() : cpu.withoutExecutionLock(wait); });
                if (cancellable && cpu.cancellationRequested_) { setError(cpu,EINTR); s.x[0]=UINT64_MAX; return; }
                if (ready>=0 && count) {
                    auto *output=static_cast<std::byte *>(cpu.writable(address,size_t(count)*sizeof(pollfd)));
                    for (unsigned i=0;i<count;++i)
                        std::memcpy(output+i*sizeof(pollfd)+offsetof(pollfd,revents),&fds[i].revents,sizeof(short));
                }
                s.x[0]=int64_t(ready);
            });
        }},
        {"_mine_host_arm64_preadv", [](Cpu &cpu,State &s) { transferVectors(cpu,s,true,true); }},
        {"_mine_host_arm64_pwritev", [](Cpu &cpu,State &s) { transferVectors(cpu,s,false,true); }},
        {"_mine_host_arm64_mknodat", [](Cpu &cpu, State &s) {
            using MkNode = int (*)(int, const char *, mode_t, dev_t);
            static const auto create = reinterpret_cast<MkNode>(filesystem_symbol("_mine_host_mknodat"));
            marshal(cpu, s, -1, [&] {
                const char *path = optionalString(cpu, s.x[1]);
                s.x[0] = withDarwinErrno(cpu, [&] {
                    return create(int(s.x[0]), path, mode_t(uint16_t(s.x[2])), dev_t(uint32_t(s.x[3])));
                });
            });
        }},
        {"_mine_host_arm64_chroot", [](Cpu &cpu, State &s) {
            using ChangeRoot = int (*)(const char *);
            static const auto change = reinterpret_cast<ChangeRoot>(filesystem_symbol("_mine_host_chroot"));
            marshal(cpu, s, -1, [&] {
                const char *path = optionalString(cpu, s.x[0]);
                s.x[0] = withDarwinErrno(cpu, [&] { return change(path); });
            });
        }},
        {"_mine_host_arm64_sync", [](Cpu &cpu, State &) {
            if (loaderDepth) ::sync();
            else cpu.withoutExecutionLock([] { ::sync(); return 0; });
        }},
        {"_mine_host_arm64_madvise", [](Cpu &cpu, State &s) {
            using Advise = int (*)(void *, size_t, int);
            static const auto advise = reinterpret_cast<Advise>(vm_symbol("_mine_host_madvise"));
            marshal(cpu, s, -1, [&] {
                const size_t size = s.x[1];
                void *range = size ? const_cast<void *>(cpu.readable(s.x[0], size))
                                   : reinterpret_cast<void *>(s.x[0]);
                s.x[0] = withDarwinErrno(cpu, [&] { return advise(range, size, int(s.x[2])); });
            });
        }},
        {"_mine_host_arm64_mincore", [](Cpu &cpu, State &s) {
            marshal(cpu, s, -1, [&] {
                const size_t size = s.x[1];
                auto *output = static_cast<char *>(cpu.writable(s.x[2], size / 16384));
                s.x[0] = withDarwinErrno(cpu, [&] {
                    return guest_memory_residency(s.x[0], size, output, 16384);
                });
            });
        }},
        {"_mine_host_arm64_mlock", [](Cpu &cpu, State &s) {
            using Lock = int (*)(const void *, size_t, int);
            static const auto lock = reinterpret_cast<Lock>(vm_symbol("_mine_host_mlock"));
            marshal(cpu, s, -1, [&] {
                const size_t size = s.x[1];
                const void *range = size ? cpu.readable(s.x[0], size)
                                         : reinterpret_cast<const void *>(s.x[0]);
                s.x[0] = withDarwinErrno(cpu, [&] { return lock(range, size, int(s.x[2])); });
            });
        }},
        {"_mine_host_arm64_readv", [](Cpu &cpu,State &s) { transferVectors(cpu,s,true,false); }},
        {"_mine_host_arm64_writev", [](Cpu &cpu,State &s) { transferVectors(cpu,s,false,false); }},
        {"_mine_host_arm64_if_nametoindex", [](Cpu &cpu,State &s) {
            marshal(cpu,s,0,[&] {
                if (!s.x[0]) { setError(cpu,EFAULT); s.x[0]=0; return; }
                using Index=unsigned (*)(const char *);
                static const auto index=reinterpret_cast<Index>(network_interfaces_symbol("_mine_host_if_nametoindex"));
                const auto *name=cpu.cString(s.x[0]).data();
                s.x[0]=withDarwinErrno(cpu,[&] { return index(name); });
            });
        }},
        {"_mine_host_arm64_if_indextoname", [](Cpu &cpu, State &s) {
            using Name = char *(*)(unsigned, char *);
            static const auto name = reinterpret_cast<Name>(network_interfaces_symbol("_mine_host_if_indextoname"));
            marshal(cpu, s, 0, [&] {
                constexpr size_t darwinInterfaceNameSize = 16;
                auto *output = s.x[1] ? static_cast<char *>(cpu.writable(s.x[1], darwinInterfaceNameSize)) : nullptr;
                s.x[0] = reinterpret_cast<uintptr_t>(withDarwinErrno(cpu, [&] { return name(unsigned(s.x[0]), output); }));
            });
        }},
        {"_mine_host_arm64_inet_addr", [](Cpu &cpu, State &s) {
            using Address = uint32_t (*)(const char *);
            static const auto address = reinterpret_cast<Address>(network_interfaces_symbol("_mine_host_inet_addr"));
            s.x[0] = s.x[0] ? address(cpu.cString(s.x[0]).data()) : UINT32_MAX;
        }},
        {"_mine_host_arm64_inet_aton", [](Cpu &cpu, State &s) {
            using Parse = int (*)(const char *, void *);
            static const auto parse = reinterpret_cast<Parse>(network_interfaces_symbol("_mine_host_inet_aton"));
            const char *text = optionalString(cpu, s.x[0]);
            uint32_t address;
            const int valid = parse(text, &address);
            if (valid && s.x[1]) std::memcpy(cpu.writable(s.x[1], sizeof(address)), &address, sizeof(address));
            s.x[0] = valid;
        }},
        {"_mine_host_arm64_fnmatch", [](Cpu &cpu, State &s) {
            using Match = int (*)(const char *, const char *, int);
            static const auto match = reinterpret_cast<Match>(locale_symbol("_mine_host_fnmatch"));
            const char *pattern = optionalString(cpu, s.x[0]);
            const char *input = optionalString(cpu, s.x[1]);
            s.x[0] = withDarwinErrno(cpu, [&] { return match(pattern, input, int(s.x[2])); });
        }},
        {"_mine_host_arm64_socket",[](Cpu &cpu,State &s){socketCall(cpu,s,[&]{return guest_socket(int(s.x[0]),int(s.x[1]),int(s.x[2]));});}},
        {"_mine_host_arm64_socketpair",[](Cpu &cpu,State &s){socketCall(cpu,s,[&]{
            auto *out=s.x[3]?static_cast<int *>(cpu.writable(s.x[3],2*sizeof(int))):nullptr;
            return guest_socketpair(int(s.x[0]),int(s.x[1]),int(s.x[2]),out);
        });}},
        {"_mine_host_arm64_bind",[](Cpu &cpu,State &s){socketCall(cpu,s,[&]{
            const auto *address=socketInput(cpu,s.x[1],uint32_t(s.x[2]));
            auto operation=[&]{return guest_bind(int(s.x[0]),address,uint32_t(s.x[2]));};return loaderDepth?operation():cpu.withoutExecutionLock(operation);
        });}},
        {"_mine_host_arm64_connect",[](Cpu &cpu,State &s){socketCall(cpu,s,[&]{
            const auto *address=socketInput(cpu,s.x[1],uint32_t(s.x[2]));
            auto operation=[&]{return guest_connect(int(s.x[0]),address,uint32_t(s.x[2]));};return loaderDepth?operation():cpu.withoutExecutionLock(operation);
        });}},
        {"_mine_host_arm64_accept",[](Cpu &cpu,State &s){socketCall(cpu,s,[&]{
            auto *length=s.x[1]?outputPointer<uint32_t>(cpu,s.x[2]):nullptr;
            auto *address=socketOutput(cpu,s.x[1],length);
            auto operation=[&]{return guest_accept(int(s.x[0]),address,length);};return loaderDepth?operation():cpu.withoutExecutionLock(operation);
        });}},
        {"_mine_host_arm64_getsockname",[](Cpu &cpu,State &s){socketCall(cpu,s,[&]{
            auto *length=s.x[1]?outputPointer<uint32_t>(cpu,s.x[2]):nullptr;
            auto *address=socketOutput(cpu,s.x[1],length);
            return guest_getsockname(int(s.x[0]),address,length);
        });}},
        {"_mine_host_arm64_getpeername",[](Cpu &cpu,State &s){socketCall(cpu,s,[&]{
            auto *length=s.x[1]?outputPointer<uint32_t>(cpu,s.x[2]):nullptr;
            auto *address=socketOutput(cpu,s.x[1],length);
            return guest_getpeername(int(s.x[0]),address,length);
        });}},
        {"_mine_host_arm64_listen",[](Cpu &cpu,State &s){socketCall(cpu,s,[&]{return guest_listen(int(s.x[0]),int(s.x[1]));});}},
        {"_mine_host_arm64_shutdown",[](Cpu &cpu,State &s){socketCall(cpu,s,[&]{return guest_shutdown(int(s.x[0]),int(s.x[1]));});}},
        {"_mine_host_arm64_sendmsg", [](Cpu &cpu, State &s) { transferMessage(cpu, s, false); }},
        {"_mine_host_arm64_recvmsg", [](Cpu &cpu, State &s) { transferMessage(cpu, s, true); }},
        {"_mine_host_arm64_sendto",[](Cpu &cpu,State &s){socketCall(cpu,s,[&]{
            const auto *bytes=socketReadBytes(cpu,s.x[1],size_t(s.x[2]));
            const auto *address=socketInput(cpu,s.x[4],uint32_t(s.x[5]));
            auto operation=[&]{return guest_sendto(int(s.x[0]),bytes,size_t(s.x[2]),int(s.x[3]),address,uint32_t(s.x[5]));};return loaderDepth?operation():cpu.withoutExecutionLock(operation);
        });}},
        {"_mine_host_arm64_recvfrom",[](Cpu &cpu,State &s){socketCall(cpu,s,[&]{
            auto *bytes=socketWriteBytes(cpu,s.x[1],size_t(s.x[2]));
            auto *length=s.x[4]?outputPointer<uint32_t>(cpu,s.x[5]):nullptr;
            auto *address=socketOutput(cpu,s.x[4],length);
            auto operation=[&]{return guest_recvfrom(int(s.x[0]),bytes,size_t(s.x[2]),int(s.x[3]),address,length);};return loaderDepth?operation():cpu.withoutExecutionLock(operation);
        });}},
        {"_mine_host_arm64_setsockopt",[](Cpu &cpu,State &s){socketCall(cpu,s,[&]{
            const auto *value=socketReadBytes(cpu,s.x[3],uint32_t(s.x[4]));
            return guest_setsockopt(int(s.x[0]),int(s.x[1]),int(s.x[2]),value,uint32_t(s.x[4]));
        });}},
        {"_mine_host_arm64_getaddrinfo",[](Cpu &cpu,State &s){socketCall(cpu,s,[&]{return socketResolve(cpu,s,[&](auto operation){return loaderDepth?operation():cpu.withoutExecutionLock(operation);});},11);}},
        {"_mine_host_arm64_gai_strerror",[](Cpu &cpu,State &s){
            s.x[0]=cpu.internImageString(guest_gai_strerror(int(s.x[0])));
        }},
        {"_mine_host_arm64_getnameinfo",[](Cpu &cpu,State &s){socketCall(cpu,s,[&]{
            const auto *address=socketInput(cpu,s.x[0],uint32_t(s.x[1]));
            auto *host=static_cast<char *>(socketWriteBytes(cpu,s.x[2],uint32_t(s.x[3])));
            auto *service=static_cast<char *>(socketWriteBytes(cpu,s.x[4],uint32_t(s.x[5])));
            auto operation=[&]{return guest_getnameinfo(address,uint32_t(s.x[1]),host,uint32_t(s.x[3]),service,uint32_t(s.x[5]),int(s.x[6]));};return loaderDepth?operation():cpu.withoutExecutionLock(operation);
        },11);}},
        {"_mine_host_arm64_inet_pton",[](Cpu &cpu,State &s){socketCall(cpu,s,[&]{
            const int family=int(s.x[0]);
            if(family!=2&&family!=30)return guest_inet_pton(family,nullptr,nullptr);
            if(!s.x[1]||!s.x[2]){guest_errno=darwin_socket_errno(EFAULT);return -1;}
            const auto *text=optionalString(cpu,s.x[1]);
            auto *out=cpu.writable(s.x[2],family==2?4:16);
            return guest_inet_pton(family,text,out);
        });}},
        {"_mine_host_arm64_inet_ntop",[](Cpu &cpu,State &s){socketCall(cpu,s,[&]() -> uint64_t {
            const int family=int(s.x[0]);const uint64_t destination=s.x[2];
            const auto *address=family==2||family==30?socketReadBytes(cpu,s.x[1],family==2?4:16):nullptr;
            auto *buffer=static_cast<char *>(socketWriteBytes(cpu,destination,uint32_t(s.x[3])));
            return guest_inet_ntop(family,address,buffer,uint32_t(s.x[3]))?destination:0;
        },0);}},
        {"_mine_host_arm64_ifaddrs_create",[](Cpu &cpu,State &s){socketCall(cpu,s,[&]{
            auto *handle=outputPointer<uint64_t>(cpu,s.x[0]);
            auto *info=outputPointer<mine_ifaddrs_info>(cpu,s.x[1]);
            auto operation=[&]{return guest_ifaddrs_create(handle,info);};return loaderDepth?operation():cpu.withoutExecutionLock(operation);
        },14);}},
        {"_mine_host_arm64_ifaddrs_copy",[](Cpu &cpu,State &s){socketCall(cpu,s,[&]{
            const auto count=size_t(s.x[2]),bytes=size_t(s.x[4]);
            if(count>SIZE_MAX/sizeof(mine_ifaddr_record))return darwin_socket_errno(EOVERFLOW);
            auto *records=static_cast<mine_ifaddr_record *>(socketWriteBytes(cpu,s.x[1],count*sizeof(mine_ifaddr_record)));
            auto *names=static_cast<char *>(socketWriteBytes(cpu,s.x[3],bytes));
            return guest_ifaddrs_copy(s.x[0],records,count,names,bytes);
        },14);}},
        {"_mine_host_arm64_ifaddrs_release",[](Cpu &cpu,State &s){socketCall(cpu,s,[&]{return guest_ifaddrs_release(s.x[0]);},14);}},
        {"_mine_host_arm64_getsockopt", [](Cpu &cpu, State &s) {
            auto *size = outputPointer<unsigned>(cpu, s.x[4]);
            auto *buffer = s.x[3] && size && *size ? cpu.writable(s.x[3], *size) : nullptr;
            s.x[0] = withDarwinErrno(cpu, [&] { return host_getsockopt(int(s.x[0]), int(s.x[1]), int(s.x[2]), buffer, size); });
        }},
        {"_mine_host_arm64_dispatch_mach_recv_validate", [](Cpu &cpu, State &s) {
            s.x[0] = withDarwinErrno(cpu, [&] { return dispatch_mach_recv_validate(s.x[0]); });
        }},
        {"_mine_host_arm64_dispatch_mach_recv_open", [](Cpu &cpu, State &s) {
            s.x[0] = withDarwinErrno(cpu, [&] { return ipc_open_receive_watch(mach_port_t(s.x[0])); });
        }},
        {"_mine_host_arm64_dispatch_mach_recv_close", [](Cpu &cpu, State &s) {
            s.x[0] = withDarwinErrno(cpu, [&] { return ipc_close_receive_watch(int(s.x[0])); });
        }},
        {"_mine_host_arm64_dispatch_mach_send_open", [](Cpu &cpu, State &s) {
            s.x[0] = withDarwinErrno(cpu, [&] {
                if (s.x[0] > UINT32_MAX) { guest_errno = darwin_errno(EINVAL); return -1; }
                const auto name = mach_port_t(s.x[0]);
                return ipc_name(name) ? dispatch_mach_send_open(name) : cpu.openThreadSendWatch(name);
            });
        }},
        {"_mine_host_arm64_dispatch_mach_send_close", [](Cpu &cpu, State &s) {
            s.x[0] = withDarwinErrno(cpu, [&] { return dispatch_mach_send_close(mach_port_t(s.x[0]), int(s.x[1])); });
        }},
        {"_mine_host_arm64_dispatch_proc_open", [](Cpu &cpu, State &s) {
            s.x[0] = withDarwinErrno(cpu, [&] { return dispatch_proc_open(s.x[0], s.x[1]); });
        }},
        {"_mine_host_arm64_dispatch_proc_close", [](Cpu &cpu, State &s) {
            s.x[0] = withDarwinErrno(cpu, [&] { return dispatch_proc_close(int(s.x[0])); });
        }},
        {"_mine_host_arm64_dispatch_resource_open", [](Cpu &cpu, State &s) {
            s.x[0] = withDarwinErrno(cpu, [&] { return dispatch_resource_open(unsigned(s.x[0]), s.x[1]); });
        }},
        {"_mine_host_arm64_dispatch_resource_read", [](Cpu &cpu, State &s) {
            s.x[0] = withDarwinErrno(cpu, [&] { return dispatch_resource_read(int(s.x[0])); });
        }},
        {"_mine_host_arm64_dispatch_resource_close", [](Cpu &cpu, State &s) {
            s.x[0] = withDarwinErrno(cpu, [&] { return dispatch_resource_close(int(s.x[0])); });
        }},
        {"_mine_host_arm64_iconv_open", [](Cpu &cpu, State &s) { s.x[0] = cpu.openConverter(s.x[0], s.x[1]); }},
        {"_mine_host_arm64_iconv", [](Cpu &cpu, State &s) {
            s.x[0] = cpu.convert(s.x[0], s.x[1], s.x[2], s.x[3], s.x[4]);
        }},
        {"_mine_host_arm64_iconv_close", [](Cpu &cpu, State &s) { s.x[0] = uint32_t(cpu.closeConverter(s.x[0])); }},
        {"_mine_host_arm64_close", [](Cpu &cpu, State &s) { ioResult(cpu, s, socket_aware_close(int(s.x[0]))); }},
        {"_mine_host_arm64_guarded_close_np", [](Cpu &cpu, State &s) {
            marshal(cpu, s, UINT32_MAX, [&] {
                const auto *guard = s.x[1] ? static_cast<const uint64_t *>(cpu.readable(s.x[1], sizeof(uint64_t))) : nullptr;
                ioResult(cpu, s, guarded_close(int(s.x[0]), guard));
            });
        }},
        {"_mine_host_arm64_change_fdguard_np", [](Cpu &cpu, State &s) {
            marshal(cpu, s, UINT32_MAX, [&] {
                const auto *oldGuard = s.x[1] ? static_cast<const uint64_t *>(cpu.readable(s.x[1], sizeof(uint64_t))) : nullptr;
                const auto *newGuard = s.x[3] ? static_cast<const uint64_t *>(cpu.readable(s.x[3], sizeof(uint64_t))) : nullptr;
                auto *flags = outputPointer<int>(cpu, s.x[5]);
                ioResult(cpu, s, change_fdguard(int(s.x[0]), oldGuard, unsigned(s.x[2]), newGuard, unsigned(s.x[4]), flags));
            });
        }},
        {"_mine_host_arm64_exit", [](Cpu &cpu, State &s) { cpu.exit(int(s.x[0]), s.x[1] != 0); }},
        {"_mine_host_arm64_abort", [](Cpu &cpu, State &) { cpu.exit(134); }},
        {"_mine_host_arm64_abort_reason", [](Cpu &cpu, State &s) {
            const char *message = s.x[2] ? cpu.cString(s.x[2]).data() : nullptr;
            abort_guest_with_reason(uint32_t(s.x[0]), s.x[1], message, s.x[3]);
        }},
        {"_mine_host_arm64_simple_log", [](Cpu &cpu, State &s) {
            const char *facility = s.x[1] ? cpu.cString(s.x[1]).data() : nullptr;
            const char *message = s.x[2] ? cpu.cString(s.x[2]).data() : nullptr;
            const char *program = s.x[3] ? cpu.cString(s.x[3]).data() : nullptr;
            log_guest_message(int(s.x[0]), facility, message, program);
        }},
        {"_mine_host_arm64_random_buf", [](Cpu &cpu, State &s) {
            if (s.x[1]) ::arc4random_buf(cpu.writable(s.x[0], s.x[1]), s.x[1]);
        }},
        {"_mine_host_arm64_getrusage", [](Cpu &cpu, State &s) {
            using Usage = int (*)(int, DarwinRusage *);
            static const auto usage = reinterpret_cast<Usage>(process_symbol("_mine_host_getrusage"));
            marshal(cpu, s, -1, [&] {
                s.x[0] = withDarwinErrno(cpu, [&] {
                    return usage(int(s.x[0]), outputPointer<DarwinRusage>(cpu, s.x[1]));
                });
            });
        }},
        {"_mine_host_arm64_resource_limit", [](Cpu &cpu, State &s) {
            using Limit = int (*)(int, int, void *);
            static const auto limit = reinterpret_cast<Limit>(process_symbol("_mine_host_resource_limit"));
            marshal(cpu, s, darwin_errno(EFAULT), [&] {
                using Limits = uint64_t[2];
                const int operation = int(s.x[0]);
                void *address = operation
                    ? const_cast<Limits *>(inputPointer<Limits>(cpu, s.x[2]))
                    : outputPointer<Limits>(cpu, s.x[2]);
                s.x[0] = limit(operation, int(s.x[1]), address);
            });
        }},
        {"_mine_host_arm64_getpgrp", [](Cpu &cpu, State &s) {
            s.x[0] = processCall(cpu, "_mine_host_getpgrp");
        }},
        {"_mine_host_arm64_setsid", [](Cpu &cpu, State &s) {
            s.x[0] = processCall(cpu, "_mine_host_setsid");
        }},
        {"_mine_host_arm64_getpgid", [](Cpu &cpu, State &s) {
            s.x[0] = processCall(cpu, "_mine_host_getpgid", int(s.x[0]));
        }},
        {"_mine_host_arm64_getsid", [](Cpu &cpu, State &s) {
            s.x[0] = processCall(cpu, "_mine_host_getsid", int(s.x[0]));
        }},
        {"_mine_host_arm64_getpriority", [](Cpu &cpu, State &s) {
            s.x[0] = processCall(cpu, "_mine_host_getpriority", int(s.x[0]), unsigned(s.x[1]));
        }},
        {"_mine_host_arm64_nice", [](Cpu &cpu, State &s) {
            s.x[0] = processCall(cpu, "_mine_host_nice", int(s.x[0]));
        }},
        {"_mine_host_arm64_grantpt", [](Cpu &cpu, State &s) {
            s.x[0] = processCall(cpu, "_mine_host_grantpt", int(s.x[0]));
        }},
        {"_mine_host_arm64_posix_openpt", [](Cpu &cpu, State &s) {
            s.x[0] = processCall(cpu, "_mine_host_posix_openpt", int(s.x[0]));
        }},
        {"_mine_host_arm64_unlockpt", [](Cpu &cpu, State &s) {
            s.x[0] = processCall(cpu, "_mine_host_unlockpt", int(s.x[0]));
        }},
        {"_mine_host_arm64_tcgetpgrp", [](Cpu &cpu, State &s) {
            s.x[0] = processCall(cpu, "_mine_host_tcgetpgrp", int(s.x[0]));
        }},
        {"_mine_host_arm64_tcsetpgrp", [](Cpu &cpu, State &s) {
            s.x[0] = processCall(cpu, "_mine_host_tcsetpgrp", int(s.x[0]), int(s.x[1]));
        }},
        {"_mine_host_arm64_setpgid", [](Cpu &cpu, State &s) {
            s.x[0] = processCall(cpu, "_mine_host_setpgid", int(s.x[0]), int(s.x[1]));
        }},
        {"_mine_host_arm64_seteuid", [](Cpu &cpu, State &s) {
            s.x[0] = processCall(cpu, "_mine_host_seteuid", unsigned(s.x[0]));
        }},
        {"_mine_host_arm64_setegid", [](Cpu &cpu, State &s) {
            s.x[0] = processCall(cpu, "_mine_host_setegid", unsigned(s.x[0]));
        }},
        {"_mine_host_arm64_setreuid", [](Cpu &cpu, State &s) {
            s.x[0] = processCall(cpu, "_mine_host_setreuid", unsigned(s.x[0]), unsigned(s.x[1]));
        }},
        {"_mine_host_arm64_setregid", [](Cpu &cpu, State &s) {
            s.x[0] = processCall(cpu, "_mine_host_setregid", unsigned(s.x[0]), unsigned(s.x[1]));
        }},
        {"_mine_host_arm64_setgid", [](Cpu &cpu, State &s) {
            s.x[0] = processCall(cpu, "_mine_host_setgid", unsigned(s.x[0]));
        }},
        {"_mine_host_arm64_setuid", [](Cpu &cpu, State &s) {
            s.x[0] = processCall(cpu, "_mine_host_setuid", unsigned(s.x[0]));
        }},
        {"_mine_host_arm64_ttyname_r", [](Cpu &cpu, State &s) {
            marshal(cpu, s, darwin_errno(EFAULT), [&] {
                const size_t size = s.x[2];
                auto *out = s.x[1] && size ? static_cast<char *>(cpu.writable(s.x[1], size)) : nullptr;
                s.x[0] = processCall(cpu, "_mine_host_ttyname_r", int(s.x[0]), out, size);
            });
        }},
        {"_mine_host_arm64_ptsname_r", [](Cpu &cpu, State &s) {
            marshal(cpu, s, darwin_errno(EFAULT), [&] {
                const size_t size = s.x[2];
                auto *out = s.x[1] && size ? static_cast<char *>(cpu.writable(s.x[1], size)) : nullptr;
                s.x[0] = processCall(cpu, "_mine_host_ptsname_r", int(s.x[0]), out, size);
            });
        }},
        {"_mine_host_arm64_getlogin", [](Cpu &cpu, State &s) {
            marshal(cpu, s, -1, [&] {
                const size_t size = s.x[1];
                auto *out = s.x[0] && size ? static_cast<char *>(cpu.writable(s.x[0], size)) : nullptr;
                s.x[0] = processCall(cpu, "_mine_host_getlogin", out, size);
            });
        }},
        {"_mine_host_arm64_getgroups", [](Cpu &cpu, State &s) {
            marshal(cpu, s, -1, [&] {
                const int count = int(s.x[0]);
                auto *groups = count > 0 && s.x[1]
                    ? static_cast<gid_t *>(cpu.writable(s.x[1], size_t(count) * sizeof(gid_t))) : nullptr;
                s.x[0] = processCall(cpu, "_mine_host_getgroups", count, groups);
            });
        }},
        {"_mine_host_arm64_setgroups", [](Cpu &cpu, State &s) {
            marshal(cpu, s, -1, [&] {
                const int count = int(s.x[0]);
                const auto *groups = count > 0 && s.x[1]
                    ? static_cast<const gid_t *>(cpu.readable(s.x[1], size_t(count) * sizeof(gid_t))) : nullptr;
                s.x[0] = processCall(cpu, "_mine_host_setgroups", count, groups);
            });
        }},
        {"_mine_host_arm64_initgroups", [](Cpu &cpu, State &s) {
            marshal(cpu, s, -1, [&] {
                s.x[0] = processCall(cpu, "_mine_host_initgroups", optionalString(cpu, s.x[0]), gid_t(s.x[1]));
            });
        }},
        {"_mine_host_arm64_getgrouplist", [](Cpu &cpu, State &s) {
            marshal(cpu, s, -1, [&] {
                auto *count = outputPointer<int>(cpu, s.x[3]);
                const int capacity = count ? *count : 0;
                auto *groups = capacity > 0 && s.x[2]
                    ? static_cast<int *>(cpu.writable(s.x[2], size_t(capacity) * sizeof(int))) : nullptr;
                s.x[0] = processCall(cpu, "_mine_host_getgrouplist", optionalString(cpu, s.x[0]),
                                     int(s.x[1]), groups, count);
            });
        }},
        {"_mine_host_arm64_getitimer", [](Cpu &cpu, State &s) {
            marshal(cpu, s, -1, [&] {
                void *out = s.x[1] ? cpu.writable(s.x[1], 2 * sizeof(DarwinTimeval)) : nullptr;
                s.x[0] = processCall(cpu, "_mine_host_getitimer", int(s.x[0]), out);
            });
        }},
        {"_mine_host_arm64_setitimer", [](Cpu &cpu, State &s) {
            marshal(cpu, s, -1, [&] {
                const void *value = s.x[1] ? cpu.readable(s.x[1], 2 * sizeof(DarwinTimeval)) : nullptr;
                void *old = s.x[2] ? cpu.writable(s.x[2], 2 * sizeof(DarwinTimeval)) : nullptr;
                s.x[0] = processCall(cpu, "_mine_host_setitimer", int(s.x[0]), value, old);
            });
        }},
        {"_mine_host_arm64_getloadavg", [](Cpu &cpu, State &s) {
            marshal(cpu, s, -1, [&] {
                const int count = int(s.x[1]);
                double *out = count > 0 && count <= 3 && s.x[0]
                    ? static_cast<double *>(cpu.writable(s.x[0], count * sizeof(double))) : nullptr;
                s.x[0] = processCall(cpu, "_mine_host_getloadavg", out, count);
            });
        }},
        {"_mine_host_arm64_alarm", [](Cpu &, State &s) { s.x[0] = ::alarm(unsigned(s.x[0])); }},
        {"_mine_host_arm64_gethostuuid", [](Cpu &cpu, State &s) {
            using GetUUID = int (*)(unsigned char *);
            static const auto getUUID = reinterpret_cast<GetUUID>(process_symbol("_mine_host_gethostuuid"));
            marshal(cpu, s, -1, [&] {
                auto *out = s.x[0] ? static_cast<unsigned char *>(cpu.writable(s.x[0], 16)) : nullptr;
                s.x[0] = withDarwinErrno(cpu, [&] { return getUUID(out); });
            });
        }},
        {"_mine_host_arm64_getpid", [](Cpu &, State &s) { s.x[0] = ::getpid(); }},
        {"_mine_host_arm64_gethostname", [](Cpu &cpu, State &s) {
            auto *out = s.x[0] && s.x[1] ? static_cast<char *>(cpu.writable(s.x[0], s.x[1])) : nullptr;
            ioResult(cpu, s, ::gethostname(out, s.x[1]));
        }},
        {"_mine_host_arm64_getppid", [](Cpu &, State &s) { s.x[0] = ::getppid(); }},
        {"_mine_host_arm64_proc_name", [](Cpu &cpu, State &s) {
            using ProcessName = int (*)(int, void *, uint32_t);
            static const auto get = reinterpret_cast<ProcessName>(process_symbol("_mine_host_proc_name"));
            marshal(cpu, s, 0, [&] {
                constexpr uint32_t nameBytes = 32;
                const auto capacity = uint32_t(s.x[2]);
                auto *out = s.x[1] && capacity >= nameBytes ? cpu.writable(s.x[1], nameBytes) : nullptr;
                s.x[0] = withDarwinErrno(cpu, [&] { return get(int(s.x[0]), out, capacity); });
            });
        }},
        {"_mine_host_arm64_proc_pidinfo", [](Cpu &cpu, State &s) {
            using ProcessInfo = int (*)(int, int, uint64_t, void *, int);
            static const auto get = reinterpret_cast<ProcessInfo>(process_symbol("_mine_host_proc_pidinfo"));
            marshal(cpu, s, 0, [&] {
                const auto output = s.x[3];
                const int pid = s.x[0], flavor = s.x[1], capacity = s.x[4];
                const uint64_t arg = s.x[2];
                std::byte record[sizeof(proc_bsdinfo)];
                auto query = [&] { return get(pid, flavor, arg, output ? record : nullptr, capacity); };
                const int bytes = withDarwinErrno(cpu, [&] {
                    return loaderDepth ? query() : cpu.withoutExecutionLock(query);
                });
                if (bytes > 0) cpu.write(output, record, bytes);
                s.x[0] = bytes;
            });
        }},
        {"_mine_host_arm64_proc_pidpath", [](Cpu &cpu, State &s) {
            using ProcessPath = int (*)(int, void *, uint32_t);
            static const auto get = reinterpret_cast<ProcessPath>(process_symbol("_mine_host_proc_pidpath"));
            marshal(cpu, s, 0, [&] {
                const auto capacity = uint32_t(s.x[2]);
                if (s.x[1] && !capacity) {
                    setError(cpu, ENOMEM);
                    s.x[0] = 0;
                    return;
                }
                auto *out = s.x[1] ? cpu.writable(s.x[1], capacity) : nullptr;
                s.x[0] = withDarwinErrno(cpu, [&] { return get(int(s.x[0]), out, capacity); });
            });
        }},
        {"_mine_host_arm64_proc_pidfdinfo", [](Cpu &cpu, State &s) {
            marshal(cpu, s, 0, [&] {
                const int pid = int(s.x[0]), fd = int(s.x[1]), flavor = int(s.x[2]), capacity = int(s.x[4]);
                const auto output = s.x[3];
                std::array<std::byte, sizeof(vnode_fdinfowithpath)> record;
                const auto query = [&] {
                    return snapshot_proc_pidfdinfo(pid, fd, flavor, output ? record.data() : nullptr, capacity);
                };
                const int bytes = withDarwinErrno(cpu, [&] {
                    return loaderDepth ? query() : cpu.withoutExecutionLock(query);
                });
                if (bytes > 0) cpu.write(output, record.data(), bytes);
                s.x[0] = bytes;
            });
        }},
        {"_mine_host_arm64_proc_regionfilename", [](Cpu &cpu, State &s) {
            marshal(cpu, s, 0, [&] {
                const auto pid = int(s.x[0]);
                const auto address = s.x[1], output = s.x[2];
                const auto capacity = uint32_t(s.x[3]);
                std::array<char, PATH_MAX> path;
                const auto query = [&] {
                    return snapshot_proc_regionfilename(pid, address, output ? path.data() : nullptr,
                                                        std::min<uint32_t>(capacity, path.size()));
                };
                const int bytes = withDarwinErrno(cpu, [&] {
                    return loaderDepth ? query() : cpu.withoutExecutionLock(query);
                });
                if (bytes > 0) cpu.write(output, path.data(), size_t(bytes) + 1);
                s.x[0] = bytes;
            });
        }},
        {"_mine_host_arm64_proc_listpids", [](Cpu &cpu, State &s) {
            using ListPids = int (*)(uint32_t, uint32_t, void *, int);
            static const auto list = reinterpret_cast<ListPids>(process_symbol("_mine_host_proc_listpids"));
            marshal(cpu, s, 0, [&] {
                const int size = int(s.x[3]);
                constexpr int recordSize = sizeof(int32_t);
                if (s.x[2] && size < recordSize) {
                    setError(cpu, size < 0 ? EINVAL : ENOMEM);
                    s.x[0] = 0;
                    return;
                }
                auto *out = s.x[2] ? cpu.writable(s.x[2], size - size % recordSize) : nullptr;
                s.x[0] = withDarwinErrno(cpu, [&] { return list(s.x[0], s.x[1], out, size); });
            });
        }},
        {"_mine_host_arm64_getuid", [](Cpu &, State &s) { s.x[0] = ::getuid(); }},
        {"_mine_host_arm64_geteuid", [](Cpu &, State &s) { s.x[0] = ::geteuid(); }},
        {"_mine_host_arm64_getgid", [](Cpu &, State &s) { s.x[0] = ::getgid(); }},
        {"_mine_host_arm64_getegid", [](Cpu &, State &s) { s.x[0] = ::getegid(); }},
        {"_mine_host_arm64_isatty", [](Cpu &cpu, State &s) {
            int value = ::isatty(int(s.x[0]));
            if (!value) setError(cpu, errno);
            s.x[0] = value;
        }},
        {"_mine_host_arm64_entropy", [](Cpu &cpu, State &s) {
            size_t size = s.x[1];
            if (size > 256) {
                setError(cpu, EIO);
                s.x[0] = UINT64_MAX;
                return;
            }
            auto *buffer = size ? static_cast<char *>(cpu.writable(s.x[0], size)) : nullptr;
            int result = ::getentropy(buffer, size);
            ioResult(cpu, s, result);
        }},
        // The shared CommonCrypto guest code uses the same owned cryptor
        // registry and OpenSSL EVP implementation as the x86_64 ABI. Only the
        // guest's borrowed POD/buffer addresses are projected at this boundary.
        {"_mine_host_cc_sha256", [](Cpu &cpu, State &s) {
            marshal(cpu, s, 0, [&] {
                using Sha256 = int (*)(const void *, size_t, unsigned char *);
                static const auto digest = reinterpret_cast<Sha256>(commoncrypto_symbol("_mine_host_cc_sha256"));
                const void *input = s.x[1] ? cpu.readable(s.x[0], s.x[1]) : nullptr;
                auto *output = static_cast<unsigned char *>(cpu.writable(s.x[2], 32));
                s.x[0] = digest(input, s.x[1], output);
            });
        }},
        {"_mine_host_arm64_cc_create", [](Cpu &cpu, State &s) {
            marshal(cpu, s, kCCParamError, [&] {
                static const auto create = reinterpret_cast<decltype(&mine_host_cc_create)>(
                    commoncrypto_symbol("_mine_host_cc_create"));
                auto *out = outputPointer<uint64_t>(cpu, s.x[1]);
                if (out) *out = 0;
                if (!s.x[0] || !out) { s.x[0] = uint64_t(int64_t(kCCParamError)); return; }
                mine_cc_parameters parameters;
                cpu.read(s.x[0], &parameters, sizeof(parameters));
                if (parameters.key && parameters.key_length)
                    parameters.key = cpu.readable(reinterpret_cast<uintptr_t>(parameters.key),
                                                  parameters.key_length);
                if (parameters.iv && parameters.mode != kCCModeECB)
                    parameters.iv = cpu.readable(reinterpret_cast<uintptr_t>(parameters.iv), 16);
                s.x[0] = uint64_t(int64_t(create(&parameters, out)));
            });
        }},
        {"_mine_host_arm64_cc_update", [](Cpu &cpu, State &s) {
            marshal(cpu, s, kCCParamError, [&] {
                static const auto update = reinterpret_cast<decltype(&mine_host_cc_update)>(
                    commoncrypto_symbol("_mine_host_cc_update"));
                auto *moved = outputPointer<size_t>(cpu, s.x[5]);
                if (moved) *moved = 0;
                const void *input = s.x[2] ? cpu.readable(s.x[1], s.x[2]) : nullptr;
                void *output = s.x[4] ? cpu.writable(s.x[3], s.x[4]) : nullptr;
                s.x[0] = uint64_t(int64_t(update(s.x[0], input, s.x[2], output, s.x[4], moved)));
            });
        }},
        {"_mine_host_arm64_cc_final", [](Cpu &cpu, State &s) {
            marshal(cpu, s, kCCParamError, [&] {
                static const auto final = reinterpret_cast<decltype(&mine_host_cc_final)>(
                    commoncrypto_symbol("_mine_host_cc_final"));
                auto *moved = outputPointer<size_t>(cpu, s.x[3]);
                if (moved) *moved = 0;
                void *output = s.x[2] ? cpu.writable(s.x[1], s.x[2]) : nullptr;
                s.x[0] = uint64_t(int64_t(final(s.x[0], output, s.x[2], moved)));
            });
        }},
        {"_mine_host_arm64_cc_reset", [](Cpu &cpu, State &s) {
            marshal(cpu, s, kCCParamError, [&] {
                static const auto reset = reinterpret_cast<decltype(&mine_host_cc_reset)>(
                    commoncrypto_symbol("_mine_host_cc_reset"));
                const void *iv = s.x[1] ? cpu.readable(s.x[1], 16) : nullptr;
                s.x[0] = uint64_t(int64_t(reset(s.x[0], iv)));
            });
        }},
        {"_mine_host_arm64_cc_release", [](Cpu &, State &s) {
            static const auto release = reinterpret_cast<decltype(&mine_host_cc_release)>(
                commoncrypto_symbol("_mine_host_cc_release"));
            s.x[0] = uint64_t(int64_t(release(s.x[0])));
        }},
        {"_mine_host_arm64_cc_live_contexts", [](Cpu &, State &s) {
            static const auto live = reinterpret_cast<decltype(&mine_host_cc_live_contexts)>(
                commoncrypto_symbol("_mine_host_cc_live_contexts"));
            s.x[0] = live();
        }},
        {"_mine_host_arm64_clock", [](Cpu &cpu, State &s) {
            long seconds = 0, nanoseconds = 0;
            int result = host_clock(int(s.x[0]), &seconds, &nanoseconds);
            if (!result) {
                cpu.write(s.x[1], &seconds, sizeof(seconds));
                cpu.write(s.x[2], &nanoseconds, sizeof(nanoseconds));
            }
            s.x[0] = result;
        }},
        {"_mine_host_arm64_gettimeofday", [](Cpu &cpu, State &s) {
            struct GuestTimeval { int64_t seconds; int32_t micros, padding; };
            auto *out = outputPointer<GuestTimeval>(cpu, s.x[0]);
            auto *zone = outputPointer<struct timezone>(cpu, s.x[1]);
            timeval value{};
            int result = ::gettimeofday(&value, zone);
            if (!result && out) *out = {value.tv_sec, int32_t(value.tv_usec), 0};
            ioResult(cpu, s, result);
        }},
        {"_mine_host_arm64_sched_yield", [](Cpu &cpu, State &s) {
            ioResult(cpu, s, loaderDepth ? ::sched_yield()
                                         : cpu.withoutExecutionLock([] { return ::sched_yield(); }));
        }},
        {"_mine_host_arm64_nanosleep", [](Cpu &cpu, State &s) {
            if (!s.x[0]) { setError(cpu, EFAULT); s.x[0] = UINT64_MAX; return; }
            const int64_t seconds = int64_t(cpu.load(s.x[0], 8));
            const int64_t nanos = int64_t(cpu.load(s.x[0] + 8, 8));
            timespec duration{seconds, nanos}, remaining{};
            int result = loaderDepth ? ::nanosleep(&duration, &remaining)
                                     : cpu.withoutExecutionLock([&] { return ::nanosleep(&duration, &remaining); });
            const int error = errno;
            if (s.x[1] && result < 0 && error == EINTR) {
                const int64_t guest[] = {remaining.tv_sec, remaining.tv_nsec};
                cpu.write(s.x[1], guest, sizeof(guest));
            }
            if (result < 0) setError(cpu, error);
            s.x[0] = uint64_t(result);
        }},
        {"_mine_host_arm64_chkstk", [](Cpu &cpu, State &s) {
            size_t size = s.x[9];
            if (size > s.sp)
                throw Error("arm64_stack", "ARM64 stack probe exceeds the stack", "program");
            if (size) cpu.writable(s.sp - size, size);
        }},
        // ---- AppKit window host bridge -----------------------------------
        // The guest half is src/system/windows.c, the same file the x86_64
        // runtime links. Every entry below reaches the identical implementation
        // in src/platform/wayland.cpp through `window_symbol`, and marshals only
        // fixed scalars plus guest-owned buffers: window ids, geometry, and the
        // caller's mine_window_event / mine_window_popup_options records.
        {"_mine_host_arm64_window_keyboard_snapshot", [](Cpu &cpu, State &s) {
            marshal(cpu, s, 0, [&] {
                using Snapshot = size_t (*)(int32_t, void *, size_t);
                static const auto snapshot = reinterpret_cast<Snapshot>(
                    window_symbol("_mine_host_window_keyboard_snapshot"));
                const uint64_t capacity = uint64_t(s.x[2]);
                if (!snapshot) { s.x[0] = 0; setError(cpu, ENOTSUP); return; }
                if (capacity > (uint64_t{16} << 20)) {
                    s.x[0] = 0; setError(cpu, EINVAL); return;
                }
                void *buffer = capacity ? cpu.writable(s.x[1], size_t(capacity)) : nullptr;
                auto query = [&] { return snapshot(int32_t(s.x[0]), buffer, size_t(capacity)); };
                s.x[0] = uint64_t(loaderDepth ? query() : cpu.withoutExecutionLock(query));
            });
        }},
        {"_mine_host_arm64_window_open", [](Cpu &cpu, State &s) {
            marshal(cpu, s, -1, [&] {
                using Open = int (*)(int64_t, int32_t, int32_t, const char *);
                static const auto open = reinterpret_cast<Open>(window_symbol("_mine_host_window_open"));
                const char *title = optionalString(cpu, s.x[3]);
                if (!open) { s.x[0] = uint64_t(-1); setError(cpu, ENOTSUP); return; }
                s.x[0] = uint64_t(open(int64_t(s.x[0]), int32_t(s.x[1]), int32_t(s.x[2]), title));
            });
        }},
        {"_mine_host_arm64_window_display_fd", [](Cpu &cpu, State &s) {
            using Fd = int (*)(void);
            static const auto fd = reinterpret_cast<Fd>(window_symbol("_mine_host_window_display_fd"));
            if (!fd) { s.x[0] = uint64_t(-1); setError(cpu, ENOTSUP); return; }
            s.x[0] = uint64_t(fd());
        }},
        {"_mine_host_arm64_window_read", [](Cpu &cpu, State &s) {
            using Read = int (*)(void);
            static const auto read = reinterpret_cast<Read>(window_symbol("_mine_host_window_read"));
            if (!read) { s.x[0] = uint64_t(-1); setError(cpu, ENOTSUP); return; }
            // The reader blocks until the compositor has input, so it must not
            // hold the shared execution lock or guest worker threads stall.
            auto poll = [&] { return read(); };
            s.x[0] = uint64_t(loaderDepth ? poll() : cpu.withoutExecutionLock(poll));
        }},
        {"_mine_host_arm64_window_next", [](Cpu &cpu, State &s) {
            marshal(cpu, s, -1, [&] {
                using Next = int (*)(mine_window_event *);
                static const auto next = reinterpret_cast<Next>(window_symbol("_mine_host_window_next"));
                if (!next) { s.x[0] = uint64_t(-1); setError(cpu, ENOTSUP); return; }
                // The adapter fills the caller's struct in place. It is an ARM
                // block validated here, so no host pointer crosses the boundary
                // and no second copy is introduced.
                auto *event = outputPointer<mine_window_event>(cpu, s.x[0]);
                if (!event) { s.x[0] = uint64_t(-1); setError(cpu, EFAULT); return; }
                auto pump = [&] { return next(event); };
                s.x[0] = uint64_t(loaderDepth ? pump() : cpu.withoutExecutionLock(pump));
            });
        }},
        {"_mine_host_arm64_window_trace_input", [](Cpu &, State &s) {
            using Trace = void (*)(int64_t, uint32_t, uint64_t);
            if (static const auto trace = reinterpret_cast<Trace>(window_symbol("_mine_host_window_trace_input")); trace)
                trace(int64_t(s.x[0]), uint32_t(s.x[1]), s.x[2]);
        }},
        {"_mine_host_arm64_window_close", [](Cpu &, State &s) {
            using Close = void (*)(int64_t);
            if (static const auto close = reinterpret_cast<Close>(window_symbol("_mine_host_window_close")); close)
                close(int64_t(s.x[0]));
        }},
        {"_mine_host_arm64_window_title", [](Cpu &cpu, State &s) {
            marshal(cpu, s, -1, [&] {
                using Title = int (*)(int64_t, const char *);
                static const auto title = reinterpret_cast<Title>(window_symbol("_mine_host_window_title"));
                const char *value = optionalString(cpu, s.x[1]);
                if (!title) { s.x[0] = uint64_t(-1); setError(cpu, ENOTSUP); return; }
                s.x[0] = uint64_t(title(int64_t(s.x[0]), value));
            });
        }},
        {"_mine_host_arm64_window_parent", [](Cpu &cpu, State &s) {
            using Parent = int (*)(int64_t, int64_t);
            static const auto parent = reinterpret_cast<Parent>(window_symbol("_mine_host_window_parent"));
            if (!parent) { s.x[0] = uint64_t(-1); setError(cpu, ENOTSUP); return; }
            s.x[0] = uint64_t(parent(int64_t(s.x[0]), int64_t(s.x[1])));
        }},
        {"_mine_host_arm64_window_present", [](Cpu &cpu, State &s) {
            marshal(cpu, s, -1, [&] {
                using Present = int (*)(int64_t, int32_t, int32_t, const uint32_t *);
                static const auto present = reinterpret_cast<Present>(window_symbol("_mine_host_window_present"));
                if (!present) { s.x[0] = uint64_t(-1); setError(cpu, ENOTSUP); return; }
                const size_t bytes = windowBitmapBytes(int32_t(s.x[1]), int32_t(s.x[2]), 1);
                if (!bytes) { s.x[0] = uint64_t(-1); setError(cpu, EINVAL); return; }
                const auto *pixels = static_cast<const uint32_t *>(
                    cpu.readable(s.x[3], bytes));
                s.x[0] = uint64_t(present(int64_t(s.x[0]), int32_t(s.x[1]), int32_t(s.x[2]), pixels));
            });
        }},
        {"_mine_host_arm64_window_present_scaled", [](Cpu &cpu, State &s) {
            marshal(cpu, s, -1, [&] {
                using Present = int (*)(int64_t, int32_t, int32_t, int32_t, const uint32_t *);
                static const auto present = reinterpret_cast<Present>(
                    window_symbol("_mine_host_window_present_scaled"));
                if (!present) { s.x[0] = uint64_t(-1); setError(cpu, ENOTSUP); return; }
                if(int32_t(s.x[1])==0&&int32_t(s.x[2])==0&&!s.x[4]&&int32_t(s.x[3])>=1&&int32_t(s.x[3])<=8) {
                    s.x[0]=uint64_t(int64_t(present(int64_t(s.x[0]),0,0,int32_t(s.x[3]),nullptr)));return;
                }
                const size_t bytes = windowBitmapBytes(int32_t(s.x[1]), int32_t(s.x[2]), int32_t(s.x[3]));
                if (!bytes) { s.x[0] = uint64_t(-1); setError(cpu, EINVAL); return; }
                const auto *pixels = static_cast<const uint32_t *>(
                    cpu.readable(s.x[4], bytes));
                s.x[0] = uint64_t(present(int64_t(s.x[0]), int32_t(s.x[1]), int32_t(s.x[2]),
                                          int32_t(s.x[3]), pixels));
            });
        }},
        {"_mine_host_arm64_window_cursor", [](Cpu &cpu, State &s) {
            marshal(cpu, s, 0, [&] {
                using Cursor = void (*)(const char *, int);
                static const auto cursor = reinterpret_cast<Cursor>(window_symbol("_mine_host_window_cursor"));
                if (!cursor) { setError(cpu, ENOTSUP); return; }
                cursor(optionalString(cpu, s.x[0]), int(s.x[1]));
            });
        }},
        {"_mine_host_arm64_window_cursor_image", [](Cpu &cpu, State &s) {
            marshal(cpu, s, -1, [&] {
                using Cursor = int (*)(int32_t, int32_t, int32_t, int32_t, int32_t, const uint32_t *, int);
                static const auto cursor = reinterpret_cast<Cursor>(
                    window_symbol("_mine_host_window_cursor_image"));
                if (!cursor) { s.x[0] = uint64_t(-1); setError(cpu, ENOTSUP); return; }
                const int32_t width = s.x[0], height = s.x[1], scale = s.x[2];
                const int32_t hotX = s.x[3], hotY = s.x[4];
                // The cursor dimensions already describe physical pixels;
                // scale only converts the hotspot/surface to logical units.
                const size_t bytes = windowBitmapBytes(width, height, 1);
                if (!bytes || scale < 1 || scale > 8 || width % scale || height % scale ||
                    hotX < 0 || hotY < 0 || hotX >= width / scale || hotY >= height / scale) {
                    s.x[0] = uint64_t(-1); setError(cpu, EINVAL); return;
                }
                const auto *pixels = static_cast<const uint32_t *>(cpu.readable(s.x[5], bytes));
                s.x[0] = uint64_t(int64_t(cursor(width, height, scale, hotX, hotY, pixels, int(s.x[6]))));
            });
        }},
        {"_mine_host_arm64_window_output", [](Cpu &, State &s) {
            using Output = uint32_t (*)(int64_t);
            static const auto output = reinterpret_cast<Output>(window_symbol("_mine_host_window_output"));
            s.x[0] = output ? output(int64_t(s.x[0])) : 0;
        }},
        {"_mine_host_arm64_window_backing_scale", [](Cpu &, State &s) {
            using Scale = int (*)(int64_t);
            static const auto scale = reinterpret_cast<Scale>(window_symbol("_mine_host_window_backing_scale"));
            s.x[0] = scale ? uint64_t(int64_t(scale(int64_t(s.x[0])))) : 0;
        }},
        {"_mine_host_arm64_window_fullscreen_state", [](Cpu &, State &s) {
            using Query = int (*)(int64_t);
            static const auto query = reinterpret_cast<Query>(window_symbol("_mine_host_window_fullscreen_state"));
            s.x[0] = query ? uint64_t(int64_t(query(int64_t(s.x[0])))) : 0;
        }},
        {"_mine_host_arm64_window_on_active_space", [](Cpu &, State &s) {
            using Query = int (*)(int64_t);
            static const auto query = reinterpret_cast<Query>(window_symbol("_mine_host_window_on_active_space"));
            s.x[0] = query ? uint64_t(int64_t(query(int64_t(s.x[0])))) : uint64_t(-1);
        }},
        {"_mine_host_arm64_window_begin_move", [](Cpu &, State &s) {
            using Move = int (*)(int64_t, uint32_t);
            static const auto move = reinterpret_cast<Move>(window_symbol("_mine_host_window_begin_move"));
            s.x[0] = move ? uint64_t(int64_t(move(int64_t(s.x[0]), uint32_t(s.x[1])))) : uint64_t(-1);
        }},
        {"_mine_host_arm64_window_set_fullscreen", [](Cpu &, State &s) {
            using Set = int (*)(int64_t, int);
            static const auto set = reinterpret_cast<Set>(window_symbol("_mine_host_window_set_fullscreen"));
            s.x[0] = set ? uint64_t(int64_t(set(int64_t(s.x[0]), int(s.x[1])))) : uint64_t(-1);
        }},
        {"_mine_host_arm64_window_minimize", [](Cpu &, State &s) {
            using Minimize = int (*)(int64_t);
            static const auto minimize = reinterpret_cast<Minimize>(window_symbol("_mine_host_window_minimize"));
            s.x[0] = minimize ? uint64_t(int64_t(minimize(int64_t(s.x[0])))) : uint64_t(-1);
        }},
        {"_mine_host_arm64_window_set_maximized", [](Cpu &, State &s) {
            using Set = int (*)(int64_t, int);
            static const auto set = reinterpret_cast<Set>(window_symbol("_mine_host_window_set_maximized"));
            s.x[0] = set ? uint64_t(int64_t(set(int64_t(s.x[0]), int(s.x[1])))) : uint64_t(-1);
        }},
        {"_mine_host_arm64_window_maximized_state", [](Cpu &, State &s) {
            using Query = int (*)(int64_t);
            static const auto query = reinterpret_cast<Query>(window_symbol("_mine_host_window_maximized_state"));
            s.x[0] = query ? uint64_t(int64_t(query(int64_t(s.x[0])))) : 0;
        }},
        {"_mine_host_arm64_window_set_size_limits", [](Cpu &, State &s) {
            using Set = int (*)(int64_t, int32_t, int32_t, int32_t, int32_t);
            static const auto set = reinterpret_cast<Set>(window_symbol("_mine_host_window_set_size_limits"));
            s.x[0] = set ? uint64_t(int64_t(set(int64_t(s.x[0]), int32_t(s.x[1]), int32_t(s.x[2]),
                                                int32_t(s.x[3]), int32_t(s.x[4]))))
                         : uint64_t(-1);
        }},
        {"_mine_host_arm64_window_set_opaque", [](Cpu &, State &s) {
            using Set = int (*)(int64_t, int);
            static const auto set = reinterpret_cast<Set>(window_symbol("_mine_host_window_set_opaque"));
            s.x[0] = set ? uint64_t(int64_t(set(int64_t(s.x[0]), int(s.x[1])))) : uint64_t(-1);
        }},
        {"_mine_host_arm64_window_set_ignores_mouse", [](Cpu &, State &s) {
            using Set = int (*)(int64_t, int);
            static const auto set = reinterpret_cast<Set>(window_symbol("_mine_host_window_set_ignores_mouse"));
            s.x[0] = set ? uint64_t(int64_t(set(int64_t(s.x[0]), int(s.x[1])))) : uint64_t(-1);
        }},
        {"_mine_host_arm64_window_set_activation_token", [](Cpu &cpu, State &s) {
            marshal(cpu, s, 0, [&] {
                using Set = void (*)(const char *);
                static const auto set = reinterpret_cast<Set>(
                    window_symbol("_mine_host_window_set_activation_token"));
                if (set) set(optionalString(cpu, s.x[0]));
            });
        }},
        {"_mine_host_arm64_window_activate", [](Cpu &, State &s) {
            using Activate = int (*)(int64_t);
            static const auto activate = reinterpret_cast<Activate>(window_symbol("_mine_host_window_activate"));
            s.x[0] = activate ? uint64_t(int64_t(activate(int64_t(s.x[0])))) : uint64_t(-1);
        }},
        {"_mine_host_arm64_window_popup_open", [](Cpu &cpu, State &s) {
            marshal(cpu, s, -1, [&] {
                using Popup = int (*)(int64_t, int64_t, const mine_window_popup_options *);
                static const auto popup = reinterpret_cast<Popup>(window_symbol("_mine_host_window_popup_open"));
                if (!popup) { s.x[0] = uint64_t(-1); setError(cpu, ENOTSUP); return; }
                // The options record is a fixed POD layout. Read it out of ARM
                // memory into a host value so the compositor adapter never
                // dereferences a translated pointer.
                const auto *source = inputPointer<mine_window_popup_options>(cpu, s.x[2]);
                if (s.x[2] && !source) { s.x[0] = uint64_t(-1); setError(cpu, EFAULT); return; }
                const mine_window_popup_options options = source ? *source : mine_window_popup_options{};
                s.x[0] = uint64_t(popup(int64_t(s.x[0]), int64_t(s.x[1]), source ? &options : nullptr));
            });
        }},
        {"_mine_host_arm64_window_child_open", [](Cpu &, State &s) {
            using Open = int (*)(int64_t,int64_t,int32_t,int32_t,int32_t,int32_t,int);
            static const auto open = reinterpret_cast<Open>(window_symbol("_mine_host_window_child_open"));
            s.x[0] = open ? uint64_t(int64_t(open(int64_t(s.x[0]),int64_t(s.x[1]),int32_t(s.x[2]),int32_t(s.x[3]),int32_t(s.x[4]),int32_t(s.x[5]),int(s.x[6])))) : uint64_t(-1);
        }},
        {"_mine_host_arm64_window_child_place", [](Cpu &, State &s) {
            using Place = int (*)(int64_t,int64_t,int32_t,int32_t,int64_t,int);
            static const auto place = reinterpret_cast<Place>(window_symbol("_mine_host_window_child_place"));
            s.x[0] = place ? uint64_t(int64_t(place(int64_t(s.x[0]),int64_t(s.x[1]),int32_t(s.x[2]),int32_t(s.x[3]),int64_t(s.x[4]),int(s.x[5])))) : uint64_t(-1);
        }},
        {"_mine_host_arm64_window_sheet_open", [](Cpu &, State &s) {
            using Sheet = int (*)(int64_t, int64_t, int32_t, int32_t, int32_t, int32_t);
            static const auto sheet = reinterpret_cast<Sheet>(window_symbol("_mine_host_window_sheet_open"));
            s.x[0] = sheet ? uint64_t(int64_t(sheet(int64_t(s.x[0]), int64_t(s.x[1]), int32_t(s.x[2]),
                                                    int32_t(s.x[3]), int32_t(s.x[4]), int32_t(s.x[5]))))
                           : uint64_t(-1);
        }},
        {"_mine_host_arm64_window_sheet_place", [](Cpu &, State &s) {
            using Place = int (*)(int64_t, int64_t, int32_t, int32_t);
            static const auto place = reinterpret_cast<Place>(window_symbol("_mine_host_window_sheet_place"));
            s.x[0] = place ? uint64_t(int64_t(place(int64_t(s.x[0]), int64_t(s.x[1]),
                                                    int32_t(s.x[2]), int32_t(s.x[3]))))
                           : uint64_t(-1);
        }},
        {"_mine_host_arm64_window_sheet_size_matches", [](Cpu &, State &s) {
            using Matches = int (*)(int64_t, int32_t, int32_t);
            static const auto matches = reinterpret_cast<Matches>(
                window_symbol("_mine_host_window_sheet_size_matches"));
            s.x[0] = matches ? uint64_t(int64_t(matches(int64_t(s.x[0]), int32_t(s.x[1]),
                                                        int32_t(s.x[2]))))
                             : 0;
        }},
        {"_mine_host_arm64_window_pointer_associate", [](Cpu &, State &s) {
            using Associate = int (*)(int);
            static const auto associate = reinterpret_cast<Associate>(
                window_symbol("_mine_host_window_pointer_associate"));
            s.x[0] = associate ? uint64_t(int64_t(associate(int(s.x[0]))))
                               : MINE_WINDOW_POINTER_UNSUPPORTED;
        }},
        {"_mine_host_arm64_window_pointer_focused_window", [](Cpu &, State &s) {
            using Focused = int64_t (*)(void);
            static const auto focused = reinterpret_cast<Focused>(
                window_symbol("_mine_host_window_pointer_focused_window"));
            s.x[0] = focused ? uint64_t(focused()) : 0;
        }},
        {"_mine_host_arm64_window_pointer_warp", [](Cpu &, State &s) {
            using Warp = int (*)(int64_t, double, double);
            static const auto warp = reinterpret_cast<Warp>(window_symbol("_mine_host_window_pointer_warp"));
            if (!warp) { s.x[0] = MINE_WINDOW_POINTER_UNSUPPORTED; return; }
            s.x[0] = uint64_t(int64_t(warp(int64_t(s.x[0]), doubleArgument(s, 0),
                                           doubleArgument(s, 1))));
        }},
        {"_mine_host_arm64_window_pointer_delta", [](Cpu &cpu, State &s) {
            marshal(cpu, s, 0, [&] {
                using Delta = void (*)(double *, double *);
                static const auto delta = reinterpret_cast<Delta>(window_symbol("_mine_host_window_pointer_delta"));
                auto *dx = outputPointer<double>(cpu, s.x[0]);
                auto *dy = outputPointer<double>(cpu, s.x[1]);
                if (!dx || !dy) { setError(cpu, EFAULT); return; }
                double x = 0, y = 0;
                if (delta) delta(&x, &y);
                *dx = x;
                *dy = y;
            });
        }},
        {"_mine_host_arm64_window_key_is_pressed", [](Cpu &, State &s) {
            using Pressed = int (*)(uint32_t);
            static const auto pressed = reinterpret_cast<Pressed>(window_symbol("_mine_host_window_key_is_pressed"));
            s.x[0] = pressed ? uint64_t(int64_t(pressed(uint32_t(s.x[0])))) : 0;
        }},
        {"_mine_host_arm64_window_haptic_feedback", [](Cpu &, State &s) {
            using Haptic = int (*)(uint32_t);
            static const auto haptic = reinterpret_cast<Haptic>(window_symbol("_mine_host_window_haptic_feedback"));
            s.x[0] = haptic ? uint64_t(int64_t(haptic(uint32_t(s.x[0])))) : uint64_t(-1);
        }},
        {"_mine_host_arm64_ui_gpu_create", [](Cpu &cpu, State &s) {
            using Create = mine_ui_gpu_handle (*)(uint32_t, uint32_t, uint32_t);
            static const auto create = reinterpret_cast<Create>(ui_gpu_bridge_symbol("_mine_host_ui_gpu_create"));
            if (!create) { s.x[0] = 0; setError(cpu, ENOTSUP); return; }
            const uint32_t width=s.x[0], height=s.x[1], samples=s.x[2];
            auto allocate = [&] { return create(width, height, samples); };
            s.x[0] = loaderDepth ? allocate() : cpu.withoutExecutionLock(allocate);
        }},
        {"_mine_host_arm64_ui_gpu_window_create", [](Cpu &cpu, State &s) {
            using Create = mine_ui_gpu_handle (*)(int64_t, uint32_t, uint32_t, uint32_t, uint32_t);
            static const auto create = reinterpret_cast<Create>(
                ui_gpu_bridge_symbol("_mine_host_ui_gpu_window_create"));
            if (!create) { s.x[0] = 0; setError(cpu, ENOTSUP); return; }
            const int64_t window=s.x[0];
            const uint32_t width=s.x[1], height=s.x[2], scale=s.x[3], samples=s.x[4];
            auto allocate = [&] { return create(window, width, height, scale, samples); };
            s.x[0] = loaderDepth ? allocate() : cpu.withoutExecutionLock(allocate);
        }},
        {"_mine_host_arm64_ui_gpu_destroy", [](Cpu &cpu, State &s) {
            using Destroy = int (*)(mine_ui_gpu_handle);
            static const auto destroy = reinterpret_cast<Destroy>(ui_gpu_bridge_symbol("_mine_host_ui_gpu_destroy"));
            const uint64_t handle = s.x[0];
            auto work = [&] { return destroy ? destroy(handle) : -1; };
            s.x[0] = uint64_t(int64_t(loaderDepth ? work() : cpu.withoutExecutionLock(work)));
        }},
        {"_mine_host_arm64_ui_gpu_window_close", [](Cpu &cpu, State &s) {
            using Close = int (*)(mine_ui_gpu_handle,int64_t);
            static const auto close = reinterpret_cast<Close>(ui_gpu_bridge_symbol("_mine_host_ui_gpu_window_close"));
            const uint64_t handle=s.x[0];
            const int64_t number=int64_t(s.x[1]);
            auto work = [&] { return close ? close(handle,number) : -1; };
            s.x[0]=uint64_t(int64_t(loaderDepth ? work() : cpu.withoutExecutionLock(work)));
        }},
        {"_mine_host_arm64_ui_gpu_window_resize", [](Cpu &, State &s) {
            using Resize = int (*)(mine_ui_gpu_handle, uint32_t, uint32_t, uint32_t);
            static const auto resize = reinterpret_cast<Resize>(
                ui_gpu_bridge_symbol("_mine_host_ui_gpu_window_resize"));
            s.x[0] = resize ? uint64_t(int64_t(resize(s.x[0], uint32_t(s.x[1]), uint32_t(s.x[2]),
                                                      uint32_t(s.x[3]))))
                            : uint64_t(-1);
        }},
        {"_mine_host_arm64_ui_gpu_window_present", [](Cpu &cpu, State &s) {
            using Present = int (*)(mine_ui_gpu_handle);
            static const auto present = reinterpret_cast<Present>(
                ui_gpu_bridge_symbol("_mine_host_ui_gpu_window_present"));
            const uint64_t handle = s.x[0];
            auto work = [&] { return present ? present(handle) : -1; };
            s.x[0] = uint64_t(int64_t(loaderDepth ? work() : cpu.withoutExecutionLock(work)));
        }},
        {"_mine_host_arm64_ui_gpu_resize", [](Cpu &, State &s) {
            using Resize = int (*)(mine_ui_gpu_handle, uint32_t, uint32_t);
            static const auto resize = reinterpret_cast<Resize>(ui_gpu_bridge_symbol("_mine_host_ui_gpu_resize"));
            s.x[0] = resize ? uint64_t(int64_t(resize(s.x[0], uint32_t(s.x[1]), uint32_t(s.x[2]))))
                            : uint64_t(-1);
        }},
        {"_mine_host_arm64_ui_gpu_begin", [](Cpu &, State &s) {
            using Begin = int (*)(mine_ui_gpu_handle, uint32_t);
            static const auto begin = reinterpret_cast<Begin>(ui_gpu_bridge_symbol("_mine_host_ui_gpu_begin"));
            s.x[0] = begin ? uint64_t(int64_t(begin(s.x[0], uint32_t(s.x[1])))) : uint64_t(-1);
        }},
        {"_mine_host_arm64_ui_gpu_begin_region", [](Cpu &, State &s) {
            using Begin = int (*)(mine_ui_gpu_handle, uint32_t, int, int, int, int);
            static const auto begin = reinterpret_cast<Begin>(ui_gpu_bridge_symbol("_mine_host_ui_gpu_begin_region"));
            s.x[0] = begin ? uint64_t(int64_t(begin(s.x[0], uint32_t(s.x[1]), int32_t(s.x[2]),
                                                    int32_t(s.x[3]), int32_t(s.x[4]), int32_t(s.x[5])))) : uint64_t(-1);
        }},
        {"_mine_host_arm64_ui_gpu_rect", [](Cpu &cpu, State &s) {
            marshal(cpu, s, -1, [&] {
                using Rect = int (*)(mine_ui_gpu_handle, const mine_ui_gpu_state *,
                                     const struct mine_ui_gpu_rect *);
                static const auto rect = reinterpret_cast<Rect>(ui_gpu_bridge_symbol("_mine_host_ui_gpu_rect"));
                if (!rect) { s.x[0] = uint64_t(-1); setError(cpu, ENOTSUP); return; }
                const auto *state = inputPointer<mine_ui_gpu_state>(cpu, s.x[1]);
                const auto *record = inputPointer<struct mine_ui_gpu_rect>(cpu, s.x[2]);
                if (!state || !record) { s.x[0] = uint64_t(-1); setError(cpu, EFAULT); return; }
                s.x[0] = uint64_t(int64_t(rect(s.x[0], state, record)));
            });
        }},
        {"_mine_host_arm64_ui_gpu_image_upload", [](Cpu &cpu, State &s) {
            marshal(cpu, s, 0, [&] {
                using Upload = uint64_t (*)(mine_ui_gpu_handle, uint64_t, uint64_t, uint32_t,
                                            uint32_t, uint32_t, const uint32_t *);
                static const auto upload = reinterpret_cast<Upload>(
                    ui_gpu_bridge_symbol("_mine_host_ui_gpu_image_upload"));
                if (!upload) { s.x[0] = 0; setError(cpu, ENOTSUP); return; }
                const uint32_t width = uint32_t(s.x[3]), height = uint32_t(s.x[4]);
                const uint32_t stride = uint32_t(s.x[5]);
                const size_t rowBytes = size_t(width) * sizeof(uint32_t);
                if (!width || !height || stride < rowBytes || stride % sizeof(uint32_t)) {
                    s.x[0] = 0; setError(cpu, EINVAL); return;
                }
                const auto *pixels = static_cast<const uint32_t *>(
                    cpu.readable(s.x[6], (size_t(height) - 1) * stride + rowBytes));
                s.x[0] = upload(s.x[0], s.x[1], s.x[2], uint32_t(width), uint32_t(height),
                                uint32_t(stride), pixels);
            });
        }},
        {"_mine_host_arm64_ui_gpu_image_release", [](Cpu &, State &s) {
            using Release = int (*)(mine_ui_gpu_handle, uint64_t);
            static const auto release = reinterpret_cast<Release>(
                ui_gpu_bridge_symbol("_mine_host_ui_gpu_image_release"));
            s.x[0] = release ? uint64_t(int64_t(release(s.x[0], s.x[1]))) : uint64_t(-1);
        }},
        {"_mine_host_arm64_ui_gpu_image", [](Cpu &cpu, State &s) {
            marshal(cpu, s, -1, [&] {
                using Image = int (*)(mine_ui_gpu_handle, const mine_ui_gpu_state *, uint64_t,
                                      const struct mine_ui_gpu_rect *, const struct mine_ui_gpu_rect *,
                                      float, int, int);
                static const auto image = reinterpret_cast<Image>(ui_gpu_bridge_symbol("_mine_host_ui_gpu_image"));
                if (!image) { s.x[0] = uint64_t(-1); setError(cpu, ENOTSUP); return; }
                const auto *state = inputPointer<mine_ui_gpu_state>(cpu, s.x[1]);
                const auto *source = inputPointer<struct mine_ui_gpu_rect>(cpu, s.x[3]);
                const auto *destination = inputPointer<struct mine_ui_gpu_rect>(cpu, s.x[4]);
                if (!state || !source || !destination) {
                    s.x[0] = uint64_t(-1); setError(cpu, EFAULT); return;
                }
                s.x[0] = uint64_t(int64_t(image(s.x[0], state, s.x[2], source, destination,
                                                floatArgument(s, 0),
                                                int(s.x[5]), int(s.x[6]))));
            });
        }},
        {"_mine_host_arm64_ui_gpu_image_clamped", [](Cpu &cpu, State &s) {
            marshal(cpu, s, -1, [&] {
                using Image = int (*)(mine_ui_gpu_handle, const mine_ui_gpu_state *, uint64_t,
                                      const struct mine_ui_gpu_rect *, const struct mine_ui_gpu_rect *,
                                      float, int, int, const struct mine_ui_gpu_rect *);
                static const auto image = reinterpret_cast<Image>(
                    ui_gpu_bridge_symbol("_mine_host_ui_gpu_image_clamped"));
                if (!image) { s.x[0] = uint64_t(-1); setError(cpu, ENOTSUP); return; }
                const auto *state = inputPointer<mine_ui_gpu_state>(cpu, s.x[1]);
                const auto *source = inputPointer<struct mine_ui_gpu_rect>(cpu, s.x[3]);
                const auto *destination = inputPointer<struct mine_ui_gpu_rect>(cpu, s.x[4]);
                const auto *clamp = inputPointer<struct mine_ui_gpu_rect>(cpu, s.x[7]);
                if (!state || !source || !destination || !clamp) {
                    s.x[0] = uint64_t(-1); setError(cpu, EFAULT); return;
                }
                s.x[0] = uint64_t(int64_t(image(s.x[0], state, s.x[2], source, destination,
                                                floatArgument(s, 0),
                                                int(s.x[5]), int(s.x[6]), clamp)));
            });
        }},
        {"_mine_host_arm64_ui_gpu_image_sliced", [](Cpu &cpu, State &s) {
            marshal(cpu, s, -1, [&] {
                using Image = int (*)(mine_ui_gpu_handle, const mine_ui_gpu_state *, uint64_t,
                                      const struct mine_ui_gpu_rect *, float, int, int,
                                      const mine_ui_gpu_slices *);
                static const auto image = reinterpret_cast<Image>(
                    ui_gpu_bridge_symbol("_mine_host_ui_gpu_image_sliced"));
                if (!image) { s.x[0] = uint64_t(-1); setError(cpu, ENOTSUP); return; }
                const auto *state = inputPointer<mine_ui_gpu_state>(cpu, s.x[1]);
                const auto *destination = inputPointer<struct mine_ui_gpu_rect>(cpu, s.x[3]);
                const auto *slices = inputPointer<mine_ui_gpu_slices>(cpu, s.x[6]);
                if (!state || !destination || !slices) {
                    s.x[0] = uint64_t(-1); setError(cpu, EFAULT); return;
                }
                s.x[0] = uint64_t(int64_t(image(s.x[0], state, s.x[2], destination,
                                                floatArgument(s, 0),
                                                int(s.x[4]), int(s.x[5]), slices)));
            });
        }},
        {"_mine_host_arm64_ui_gpu_gradient", [](Cpu &cpu, State &s) {
            marshal(cpu, s, -1, [&] {
                using Gradient = int (*)(mine_ui_gpu_handle, const mine_ui_gpu_state *,
                                         const struct mine_ui_gpu_rect *, const struct mine_ui_gpu_gradient *,
                                         const mine_ui_gpu_gradient_stop *, uint32_t);
                static const auto gradient = reinterpret_cast<Gradient>(
                    ui_gpu_bridge_symbol("_mine_host_ui_gpu_gradient"));
                if (!gradient) { s.x[0] = uint64_t(-1); setError(cpu, ENOTSUP); return; }
                const auto *state = inputPointer<mine_ui_gpu_state>(cpu, s.x[1]);
                const auto *bounds = inputPointer<struct mine_ui_gpu_rect>(cpu, s.x[2]);
                const auto *value = inputPointer<struct mine_ui_gpu_gradient>(cpu, s.x[3]);
                const uint32_t count = uint32_t(s.x[5]);
                if (!state || !bounds || !value) { s.x[0] = uint64_t(-1); setError(cpu, EFAULT); return; }
                const auto *stops = count ? static_cast<const mine_ui_gpu_gradient_stop *>(
                    cpu.readable(s.x[4], size_t(count) * sizeof(mine_ui_gpu_gradient_stop)))
                                          : nullptr;
                if (count && !stops) { s.x[0] = uint64_t(-1); setError(cpu, EFAULT); return; }
                s.x[0] = uint64_t(int64_t(gradient(s.x[0], state, bounds, value, stops, count)));
            });
        }},
        {"_mine_host_arm64_ui_gpu_path", [](Cpu &cpu, State &s) {
            marshal(cpu, s, -1, [&] {
                using Path = int (*)(mine_ui_gpu_handle, const mine_ui_gpu_state *,
                                     const mine_ui_gpu_point *, uint32_t, const uint32_t *,
                                     uint32_t, uint32_t);
                static const auto path = reinterpret_cast<Path>(ui_gpu_bridge_symbol("_mine_host_ui_gpu_path"));
                if (!path) { s.x[0] = uint64_t(-1); setError(cpu, ENOTSUP); return; }
                const auto *state = inputPointer<mine_ui_gpu_state>(cpu, s.x[1]);
                const uint32_t points = uint32_t(s.x[3]), contours = uint32_t(s.x[5]);
                if (!state) { s.x[0] = uint64_t(-1); setError(cpu, EFAULT); return; }
                const auto *geometry = points ? static_cast<const mine_ui_gpu_point *>(
                    cpu.readable(s.x[2], size_t(points) * sizeof(mine_ui_gpu_point)))
                                              : nullptr;
                const auto *ends = contours ? static_cast<const uint32_t *>(
                    cpu.readable(s.x[4], size_t(contours) * sizeof(uint32_t)))
                                            : nullptr;
                if ((points && !geometry) || (contours && !ends)) {
                    s.x[0] = uint64_t(-1); setError(cpu, EFAULT); return;
                }
                s.x[0] = uint64_t(int64_t(path(s.x[0], state, geometry, points, ends, contours,
                                               uint32_t(s.x[6]))));
            });
        }},
        {"_mine_host_arm64_ui_gpu_clip_path", [](Cpu &cpu, State &s) {
            marshal(cpu, s, 0, [&] {
                using Clip = uint64_t (*)(mine_ui_gpu_handle, const mine_ui_gpu_state *,
                                          const mine_ui_gpu_point *, uint32_t, const uint32_t *,
                                          uint32_t, uint32_t);
                static const auto clip = reinterpret_cast<Clip>(
                    ui_gpu_bridge_symbol("_mine_host_ui_gpu_clip_path"));
                if (!clip) { s.x[0] = 0; setError(cpu, ENOTSUP); return; }
                const auto *state = inputPointer<mine_ui_gpu_state>(cpu, s.x[1]);
                const uint32_t points = uint32_t(s.x[3]), contours = uint32_t(s.x[5]);
                if (!state) { s.x[0] = 0; setError(cpu, EFAULT); return; }
                const auto *geometry = points ? static_cast<const mine_ui_gpu_point *>(
                    cpu.readable(s.x[2], size_t(points) * sizeof(mine_ui_gpu_point)))
                                              : nullptr;
                const auto *ends = contours ? static_cast<const uint32_t *>(
                    cpu.readable(s.x[4], size_t(contours) * sizeof(uint32_t)))
                                            : nullptr;
                if ((points && !geometry) || (contours && !ends)) {
                    s.x[0] = 0; setError(cpu, EFAULT); return;
                }
                const uint64_t handle = s.x[0];
                const uint32_t rule = uint32_t(s.x[6]);
                if (loaderDepth) { s.x[0] = clip(handle, state, geometry, points, ends, contours, rule); return; }
                // Command data belongs to the caller. Keep it stable while EGL
                // resolves the batch and other guest threads can change mappings.
                const mine_ui_gpu_state drawState = *state;
                std::vector<mine_ui_gpu_point> vertices;
                std::vector<uint32_t> contourEnds;
                if (points) vertices.assign(geometry, geometry + points);
                if (contours) contourEnds.assign(ends, ends + contours);
                s.x[0] = cpu.withoutExecutionLock([&] {
                    return clip(handle, &drawState, vertices.data(), points, contourEnds.data(), contours, rule);
                });
            });
        }},
        {"_mine_host_arm64_ui_gpu_clip_release", [](Cpu &cpu, State &s) {
            using Release = int (*)(mine_ui_gpu_handle, uint64_t);
            static const auto release = reinterpret_cast<Release>(
                ui_gpu_bridge_symbol("_mine_host_ui_gpu_clip_release"));
            // EGL and batch replay use host-owned resources on this renderer thread.
            const uint64_t handle = s.x[0], mask = s.x[1];
            auto work = [&] { return release ? release(handle, mask) : -1; };
            s.x[0] = uint64_t(int64_t(loaderDepth ? work() : cpu.withoutExecutionLock(work)));
        }},
        {"_mine_host_arm64_ui_gpu_glyph_mask", [](Cpu &cpu, State &s) {
            marshal(cpu, s, 0, [&] {
                using Mask = uint64_t (*)(mine_ui_gpu_handle, const mine_ui_gpu_glyph_key *,
                                          uint32_t, uint32_t, uint32_t, const uint8_t *);
                static const auto mask = reinterpret_cast<Mask>(
                    ui_gpu_bridge_symbol("_mine_host_ui_gpu_glyph_mask"));
                if (!mask) { s.x[0] = 0; setError(cpu, ENOTSUP); return; }
                const auto *key = inputPointer<mine_ui_gpu_glyph_key>(cpu, s.x[1]);
                const uint64_t height = uint64_t(s.x[3]), stride = uint64_t(s.x[4]);
                if (!key || !height || !stride || height * stride > (uint64_t{1} << 26)) {
                    s.x[0] = 0; setError(cpu, EFAULT); return;
                }
                const auto *coverage = static_cast<const uint8_t *>(
                    cpu.readable(s.x[5], size_t(height * stride)));
                s.x[0] = mask(s.x[0], key, uint32_t(s.x[2]), uint32_t(height), uint32_t(stride),
                              coverage);
            });
        }},
        {"_mine_host_arm64_ui_gpu_glyphs", [](Cpu &cpu, State &s) {
            marshal(cpu, s, -1, [&] {
                using Glyphs = int (*)(mine_ui_gpu_handle, const mine_ui_gpu_state *,
                                       const mine_ui_gpu_glyph_quad *, uint32_t);
                static const auto glyphs = reinterpret_cast<Glyphs>(
                    ui_gpu_bridge_symbol("_mine_host_ui_gpu_glyphs"));
                if (!glyphs) { s.x[0] = uint64_t(-1); setError(cpu, ENOTSUP); return; }
                const auto *state = inputPointer<mine_ui_gpu_state>(cpu, s.x[1]);
                const uint32_t count = uint32_t(s.x[3]);
                if (!state) { s.x[0] = uint64_t(-1); setError(cpu, EFAULT); return; }
                const auto *quads = count ? static_cast<const mine_ui_gpu_glyph_quad *>(
                    cpu.readable(s.x[2], size_t(count) * sizeof(mine_ui_gpu_glyph_quad)))
                                          : nullptr;
                s.x[0] = uint64_t(int64_t(glyphs(s.x[0], state, quads, count)));
            });
        }},
        {"_mine_host_arm64_ui_gpu_group_begin", [](Cpu &cpu, State &s) {
            using Begin = int (*)(mine_ui_gpu_handle);
            static const auto begin = reinterpret_cast<Begin>(ui_gpu_bridge_symbol("_mine_host_ui_gpu_group_begin"));
            const uint64_t handle = s.x[0];
            auto work = [&] { return begin ? begin(handle) : -1; };
            s.x[0] = uint64_t(int64_t(loaderDepth ? work() : cpu.withoutExecutionLock(work)));
        }},
        {"_mine_host_arm64_ui_gpu_group_end", [](Cpu &, State &s) {
            using End = int (*)(mine_ui_gpu_handle, float);
            static const auto end = reinterpret_cast<End>(ui_gpu_bridge_symbol("_mine_host_ui_gpu_group_end"));
            s.x[0] = end ? uint64_t(int64_t(end(s.x[0], floatArgument(s, 0))))
                         : uint64_t(-1);
        }},
        {"_mine_host_arm64_ui_gpu_raster_begin", [](Cpu &cpu, State &s) {
            using Begin = uint64_t (*)(mine_ui_gpu_handle, uint64_t, uint32_t, uint32_t);
            static const auto begin = reinterpret_cast<Begin>(ui_gpu_bridge_symbol("_mine_host_ui_gpu_raster_begin"));
            const uint64_t handle = s.x[0], raster = s.x[1];
            const uint32_t width = uint32_t(s.x[2]), height = uint32_t(s.x[3]);
            auto work = [&] { return begin ? begin(handle, raster, width, height) : 0; };
            s.x[0] = loaderDepth ? work() : cpu.withoutExecutionLock(work);
        }},
        {"_mine_host_arm64_ui_gpu_raster_end", [](Cpu &, State &s) {
            using End = int (*)(mine_ui_gpu_handle, uint64_t, int);
            static const auto end = reinterpret_cast<End>(ui_gpu_bridge_symbol("_mine_host_ui_gpu_raster_end"));
            s.x[0] = end ? uint64_t(int64_t(end(s.x[0], s.x[1], int(s.x[2])))) : uint64_t(-1);
        }},
        {"_mine_host_arm64_ui_gpu_raster_draw", [](Cpu &cpu, State &s) {
            marshal(cpu, s, -1, [&] {
                using Draw = int (*)(mine_ui_gpu_handle, const mine_ui_gpu_state *, uint64_t,
                                     const struct mine_ui_gpu_rect *, float, int, int);
                static const auto draw = reinterpret_cast<Draw>(ui_gpu_bridge_symbol("_mine_host_ui_gpu_raster_draw"));
                if (!draw) { s.x[0] = uint64_t(-1); setError(cpu, ENOTSUP); return; }
                const auto *state = inputPointer<mine_ui_gpu_state>(cpu, s.x[1]);
                const auto *rect = inputPointer<struct mine_ui_gpu_rect>(cpu, s.x[3]);
                if (!state || !rect) { s.x[0] = uint64_t(-1); setError(cpu, EFAULT); return; }
                s.x[0] = uint64_t(int64_t(draw(s.x[0], state, s.x[2], rect, floatArgument(s, 0),
                                              int(s.x[4]), int(s.x[5]))));
            });
        }},
        {"_mine_host_arm64_ui_gpu_raster_release", [](Cpu &, State &s) {
            using Release = int (*)(mine_ui_gpu_handle, uint64_t);
            static const auto release = reinterpret_cast<Release>(ui_gpu_bridge_symbol("_mine_host_ui_gpu_raster_release"));
            s.x[0] = release ? uint64_t(int64_t(release(s.x[0], s.x[1]))) : uint64_t(-1);
        }},
        {"_mine_host_arm64_ui_gpu_raster_get_stats", [](Cpu &cpu, State &s) {
            marshal(cpu, s, -1, [&] {
                static_assert(sizeof(mine_ui_gpu_raster_stats) == 48);
                using Stats = int (*)(mine_ui_gpu_handle, mine_ui_gpu_raster_stats *);
                static const auto stats = reinterpret_cast<Stats>(ui_gpu_bridge_symbol("_mine_host_ui_gpu_raster_get_stats"));
                auto *out = outputPointer<mine_ui_gpu_raster_stats>(cpu, s.x[1]);
                if (!out) { s.x[0] = uint64_t(-1); setError(cpu, EFAULT); return; }
                if (!stats) { s.x[0] = uint64_t(-1); setError(cpu, ENOTSUP); return; }
                mine_ui_gpu_raster_stats value{};
                const int result = stats(s.x[0], &value);
                if (!result) cpu.write(s.x[1], &value, sizeof(value));
                s.x[0] = uint64_t(int64_t(result));
            });
        }},
        {"_mine_host_arm64_ui_gpu_effect_begin", [](Cpu &cpu, State &s) {
            using Begin = int (*)(mine_ui_gpu_handle);
            static const auto begin = reinterpret_cast<Begin>(ui_gpu_bridge_symbol("_mine_host_ui_gpu_effect_begin"));
            const uint64_t handle = s.x[0];
            auto work = [&] { return begin ? begin(handle) : -1; };
            s.x[0] = uint64_t(int64_t(loaderDepth ? work() : cpu.withoutExecutionLock(work)));
        }},
        {"_mine_host_arm64_ui_gpu_effect_end", [](Cpu &cpu, State &s) {
            marshal(cpu, s, -1, [&] {
                using End = int (*)(mine_ui_gpu_handle, const mine_ui_gpu_state *,
                                    const mine_ui_gpu_effect *);
                static const auto end = reinterpret_cast<End>(ui_gpu_bridge_symbol("_mine_host_ui_gpu_effect_end"));
                if (!end) { s.x[0] = uint64_t(-1); setError(cpu, ENOTSUP); return; }
                const auto *state = inputPointer<mine_ui_gpu_state>(cpu, s.x[1]);
                const auto *effect = inputPointer<mine_ui_gpu_effect>(cpu, s.x[2]);
                if (effect && effect->kind == MINE_UI_EFFECT_PROJECTIVE)
                    effect = reinterpret_cast<const mine_ui_gpu_effect *>(inputPointer<mine_ui_gpu_projective_effect>(cpu, s.x[2]));
                if (effect && effect->kind==MINE_UI_EFFECT_COLOR)
                    effect=reinterpret_cast<const mine_ui_gpu_effect *>(inputPointer<mine_ui_gpu_color_effect>(cpu,s.x[2]));
                if (!state || !effect) { s.x[0] = uint64_t(-1); setError(cpu, EFAULT); return; }
                s.x[0] = uint64_t(int64_t(end(s.x[0], state, effect)));
            });
        }},
        {"_mine_host_arm64_ui_gpu_effect_cancel", [](Cpu &, State &s) {
            using Cancel = int (*)(mine_ui_gpu_handle);
            static const auto cancel = reinterpret_cast<Cancel>(ui_gpu_bridge_symbol("_mine_host_ui_gpu_effect_cancel"));
            s.x[0] = cancel ? uint64_t(int64_t(cancel(s.x[0]))) : uint64_t(-1);
        }},
        {"_mine_host_arm64_ui_gpu_get_stats", [](Cpu &cpu, State &s) {
            marshal(cpu, s, -1, [&] {
                using Stats = int (*)(mine_ui_gpu_handle, mine_ui_gpu_stats *);
                static const auto stats = reinterpret_cast<Stats>(ui_gpu_bridge_symbol("_mine_host_ui_gpu_get_stats"));
                auto *out = outputPointer<mine_ui_gpu_stats>(cpu, s.x[1]);
                if (!stats || !out) { s.x[0] = uint64_t(-1); setError(cpu, ENOTSUP); return; }
                mine_ui_gpu_stats value{};
                s.x[0] = uint64_t(int64_t(stats(s.x[0], &value)));
                if (!s.x[0]) cpu.write(s.x[1], &value, sizeof(value));
            });
        }},
        {"_mine_host_arm64_ui_gpu_readback", [](Cpu &cpu, State &s) {
            marshal(cpu, s, -1, [&] {
                using Readback = int (*)(mine_ui_gpu_handle, uint32_t *, uint32_t);
                static const auto readback = reinterpret_cast<Readback>(
                    ui_gpu_bridge_symbol("_mine_host_ui_gpu_readback"));
                const uint32_t count = uint32_t(s.x[2]);
                if (!readback) { s.x[0] = uint64_t(-1); setError(cpu, ENOTSUP); return; }
                auto *pixels = count ? static_cast<uint32_t *>(
                    cpu.writable(s.x[1], size_t(count) * sizeof(uint32_t)))
                                     : nullptr;
                if (count && !pixels) { s.x[0] = uint64_t(-1); setError(cpu, EFAULT); return; }
                s.x[0] = uint64_t(int64_t(readback(s.x[0], pixels, count)));
            });
        }},
        {"_mine_host_arm64_ui_gpu_font_draw", [](Cpu &cpu, State &s) {
            marshal(cpu, s, -1, [&] {
                using Draw = int (*)(mine_ui_gpu_handle, uint64_t, const mine_glyph *, uint32_t,
                                     const mine_text_target *, uint64_t);
                static const auto draw = reinterpret_cast<Draw>(
                    ui_gpu_bridge_symbol("_mine_host_ui_gpu_font_draw"));
                if (!draw) { s.x[0] = uint64_t(-1); setError(cpu, ENOTSUP); return; }
                const uint32_t count = uint32_t(s.x[3]);
                const auto *glyphs = count ? static_cast<const mine_glyph *>(
                    cpu.readable(s.x[2], size_t(count) * sizeof(mine_glyph)))
                                          : nullptr;
                const auto *target = inputPointer<mine_text_target>(cpu, s.x[4]);
                if (count && !glyphs) { s.x[0] = uint64_t(-1); setError(cpu, EFAULT); return; }
                if (!target || target->mask) {
                    // A bitmap target is optional, but a guest mask is not: the
                    // GPU path consumes an immutable atlas mask handle instead.
                    s.x[0] = uint64_t(-1); setError(cpu, EINVAL); return;
                }
                s.x[0] = uint64_t(int64_t(draw(s.x[0], s.x[1], glyphs, count, target, s.x[5])));
            });
        }},
        {"_mine_host_arm64_ui_gpu_batch_begin", [](Cpu &, State &s) {
            using Begin = int (*)(mine_ui_gpu_handle);
            static const auto begin = reinterpret_cast<Begin>(ui_gpu_bridge_symbol("_mine_host_ui_gpu_batch_begin"));
            s.x[0] = begin ? uint64_t(int64_t(begin(s.x[0]))) : uint64_t(-1);
        }},
        {"_mine_host_arm64_ui_gpu_batch_end", [](Cpu &cpu, State &s) {
            using End = int (*)(mine_ui_gpu_handle);
            static const auto end = reinterpret_cast<End>(ui_gpu_bridge_symbol("_mine_host_ui_gpu_batch_end"));
            const uint64_t handle = s.x[0];
            auto work = [&] { return end ? end(handle) : -1; };
            s.x[0] = uint64_t(int64_t(loaderDepth ? work() : cpu.withoutExecutionLock(work)));
        }},
        {"_mine_host_arm64_ui_gpu_batch_cancel", [](Cpu &, State &s) {
            using Cancel = int (*)(mine_ui_gpu_handle);
            static const auto cancel = reinterpret_cast<Cancel>(
                ui_gpu_bridge_symbol("_mine_host_ui_gpu_batch_cancel"));
            s.x[0] = cancel ? uint64_t(int64_t(cancel(s.x[0]))) : uint64_t(-1);
        }},
        // ---- OpenGL / CGL host bridge --------------------------------------
        // src/system/opengl.c is the identical guest file. Darwin's CGL handle
        // types are real pointers, so each host pointer is interned by
        // Cpu::internHostHandle and the guest only ever holds the token.
        {"_mine_host_arm64_cgl_choose", [](Cpu &cpu, State &s) {
            marshal(cpu, s, -1, [&] {
                using Choose = CGLError (*)(const CGLPixelFormatAttribute *, CGLPixelFormatObj *,
                                            GLint *);
                const auto choose = reinterpret_cast<Choose>(opengl_symbol("_mine_host_cgl_choose"));
                if (!choose) { s.x[0] = uint64_t(-1); setError(cpu, ENOTSUP); return; }
                // The attribute array is NULL-terminated; walk it on the ARM
                // side and republish into host storage before the call.
                std::array<CGLPixelFormatAttribute, 64> attributes{};
                bool takingValue = false;
                if (s.x[0]) {
                    for (size_t i = 0; i < attributes.size(); ++i) {
                        auto &a = attributes[i];
                        cpu.read(s.x[0] + i * sizeof(a), &a, sizeof(a));
                        if (takingValue) { takingValue = false; continue; }
                        if (!a) break;
                        takingValue = a == kCGLPFAColorSize || a == kCGLPFAAlphaSize ||
                                      a == kCGLPFADepthSize || a == kCGLPFAStencilSize || a == kCGLPFAOpenGLProfile;
                    }
                }
                auto *format = outputPointer<uint64_t>(cpu, s.x[1]);
                auto *count = outputPointer<GLint>(cpu, s.x[2]);
                CGLPixelFormatObj hostFormat = nullptr;
                GLint hostCount = 0;
                const CGLError error = choose(s.x[0] ? attributes.data() : nullptr,
                                              format ? &hostFormat : nullptr,
                                              count ? &hostCount : nullptr);
                if (format && count) {
                    *format = cpu.internHostHandle(reinterpret_cast<uintptr_t>(hostFormat));
                    *count = hostCount;
                }
                s.x[0] = uint64_t(int64_t(error));
            });
        }},
        {"_mine_host_arm64_cgl_describe", [](Cpu &cpu, State &s) {
            marshal(cpu, s, -1, [&] {
                using Describe = CGLError (*)(CGLPixelFormatObj, GLint, CGLPixelFormatAttribute,
                                              GLint *);
                const auto describe = reinterpret_cast<Describe>(
                    opengl_symbol("_mine_host_cgl_describe"));
                auto *value = outputPointer<GLint>(cpu, s.x[3]);
                if (!describe) { s.x[0] = uint64_t(-1); setError(cpu, ENOTSUP); return; }
                GLint result = 0;
                const CGLError error = describe(
                    reinterpret_cast<CGLPixelFormatObj>(cpu.resolveHostHandle(s.x[0])),
                    GLint(s.x[1]), CGLPixelFormatAttribute(s.x[2]), &result);
                if (!error && value) *value = result;
                s.x[0] = uint64_t(int64_t(error));
            });
        }},
        {"_mine_host_arm64_cgl_format_retain", [](Cpu &cpu, State &s) {
            using Retain = CGLPixelFormatObj (*)(CGLPixelFormatObj);
            const auto retain = reinterpret_cast<Retain>(
                opengl_symbol("_mine_host_cgl_format_retain"));
            if (!retain) { s.x[0] = 0; return; }
            s.x[0] = cpu.internHostHandle(reinterpret_cast<uintptr_t>(
                retain(reinterpret_cast<CGLPixelFormatObj>(cpu.resolveHostHandle(s.x[0])))));
        }},
        {"_mine_host_arm64_cgl_format_release", [](Cpu &cpu, State &s) {
            using Release = void (*)(CGLPixelFormatObj);
            const auto release = reinterpret_cast<Release>(
                opengl_symbol("_mine_host_cgl_format_release"));
            if (!release) return;
            release(reinterpret_cast<CGLPixelFormatObj>(cpu.resolveHostHandle(s.x[0])));
        }},
        {"_mine_host_arm64_cgl_create", [](Cpu &cpu, State &s) {
            marshal(cpu, s, -1, [&] {
                using Create = CGLError (*)(CGLPixelFormatObj, CGLContextObj, CGLContextObj *);
                const auto create = reinterpret_cast<Create>(opengl_symbol("_mine_host_cgl_create"));
                auto *out = outputPointer<uint64_t>(cpu, s.x[2]);
                if (!create || !out) { s.x[0] = uint64_t(-1); setError(cpu, ENOTSUP); return; }
                CGLContextObj context = nullptr;
                const CGLError error = create(
                    reinterpret_cast<CGLPixelFormatObj>(cpu.resolveHostHandle(s.x[0])),
                    reinterpret_cast<CGLContextObj>(cpu.resolveHostHandle(s.x[1])), &context);
                *out = cpu.internHostHandle(reinterpret_cast<uintptr_t>(context));
                s.x[0] = uint64_t(int64_t(error));
            });
        }},
        {"_mine_host_arm64_cgl_retain", [](Cpu &cpu, State &s) {
            using Retain = CGLContextObj (*)(CGLContextObj);
            const auto retain = reinterpret_cast<Retain>(opengl_symbol("_mine_host_cgl_retain"));
            if (!retain) { s.x[0] = 0; return; }
            s.x[0] = cpu.internHostHandle(reinterpret_cast<uintptr_t>(
                retain(reinterpret_cast<CGLContextObj>(cpu.resolveHostHandle(s.x[0])))));
        }},
        {"_mine_host_arm64_cgl_retain_count", [](Cpu &cpu, State &s) {
            using Count = GLuint (*)(CGLContextObj);
            const auto count = reinterpret_cast<Count>(opengl_symbol("_mine_host_cgl_retain_count"));
            s.x[0] = count ? uint64_t(count(reinterpret_cast<CGLContextObj>(
                                 cpu.resolveHostHandle(s.x[0]))))
                           : 0;
        }},
        {"_mine_host_arm64_cgl_release", [](Cpu &cpu, State &s) {
            using Release = void (*)(CGLContextObj);
            const auto release = reinterpret_cast<Release>(opengl_symbol("_mine_host_cgl_release"));
            if (!release) return;
            release(reinterpret_cast<CGLContextObj>(cpu.resolveHostHandle(s.x[0])));
        }},
        {"_mine_host_arm64_cgl_current_set", [](Cpu &cpu, State &s) {
            using Set = CGLError (*)(CGLContextObj);
            const auto set = reinterpret_cast<Set>(opengl_symbol("_mine_host_cgl_current_set"));
            if (!set) { s.x[0] = uint64_t(-1); setError(cpu, ENOTSUP); return; }
            s.x[0] = uint64_t(int64_t(set(reinterpret_cast<CGLContextObj>(
                cpu.resolveHostHandle(s.x[0])))));
        }},
        {"_mine_host_arm64_cgl_current_get", [](Cpu &cpu, State &s) {
            using Get = CGLContextObj (*)(void);
            const auto get = reinterpret_cast<Get>(opengl_symbol("_mine_host_cgl_current_get"));
            s.x[0] = get ? cpu.internHostHandle(reinterpret_cast<uintptr_t>(get())) : 0;
        }},
        {"_mine_host_arm64_cgl_format_get", [](Cpu &cpu, State &s) {
            using Get = CGLPixelFormatObj (*)(CGLContextObj);
            const auto get = reinterpret_cast<Get>(opengl_symbol("_mine_host_cgl_format_get"));
            if (!get) { s.x[0] = 0; return; }
            s.x[0] = cpu.internHostHandle(reinterpret_cast<uintptr_t>(
                get(reinterpret_cast<CGLContextObj>(cpu.resolveHostHandle(s.x[0])))));
        }},
        {"_mine_host_arm64_cgl_lock", [](Cpu &cpu, State &s) {
            using Lock = CGLError (*)(CGLContextObj);
            const auto lock = reinterpret_cast<Lock>(opengl_symbol("_mine_host_cgl_lock"));
            auto context = reinterpret_cast<CGLContextObj>(cpu.resolveHostHandle(s.x[0]));
            s.x[0] = lock ? uint64_t(int64_t(cpu.withoutExecutionLock([&] { return lock(context); })))
                            : uint64_t(-1);
        }},
        {"_mine_host_arm64_cgl_unlock", [](Cpu &cpu, State &s) {
            using Unlock = CGLError (*)(CGLContextObj);
            const auto unlock = reinterpret_cast<Unlock>(opengl_symbol("_mine_host_cgl_unlock"));
            s.x[0] = unlock ? uint64_t(int64_t(unlock(reinterpret_cast<CGLContextObj>(
                                 cpu.resolveHostHandle(s.x[0])))))
                            : uint64_t(-1);
        }},
        {"_mine_host_arm64_cgl_flush", [](Cpu &cpu, State &s) {
            using Flush = CGLError (*)(CGLContextObj);
            const auto flush = reinterpret_cast<Flush>(opengl_symbol("_mine_host_cgl_flush"));
            auto context = reinterpret_cast<CGLContextObj>(cpu.resolveHostHandle(s.x[0]));
            s.x[0] = flush ? uint64_t(int64_t(cpu.withoutExecutionLock([&] { return flush(context); })))
                            : uint64_t(-1);
        }},
        {"_mine_host_arm64_cgl_parameter", [](Cpu &cpu, State &s) {
            marshal(cpu, s, -1, [&] {
                using Parameter = CGLError (*)(CGLContextObj, CGLContextParameter, GLint *, int);
                const auto parameter = reinterpret_cast<Parameter>(
                    opengl_symbol("_mine_host_cgl_parameter"));
                if (!parameter) { s.x[0] = uint64_t(-1); setError(cpu, ENOTSUP); return; }
                GLint value = 0;
                if (s.x[2]) cpu.read(s.x[2], &value, sizeof(value));
                auto context = reinterpret_cast<CGLContextObj>(cpu.resolveHostHandle(s.x[0]));
                const CGLError error = cpu.withoutExecutionLock([&] {
                    return parameter(context, CGLContextParameter(s.x[1]), &value, int(s.x[3]));
                });
                if (!error && s.x[2]) cpu.write(s.x[2], &value, sizeof(value));
                s.x[0] = uint64_t(int64_t(error));
            });
        }},
        {"_mine_host_arm64_cgl_drawable", [](Cpu &cpu, State &s) {
            using Drawable = CGLError (*)(CGLContextObj, int32_t, int32_t, int);
            const auto drawable = reinterpret_cast<Drawable>(opengl_symbol("_mine_host_cgl_drawable"));
            auto context = reinterpret_cast<CGLContextObj>(cpu.resolveHostHandle(s.x[0]));
            s.x[0] = drawable ? uint64_t(int64_t(cpu.withoutExecutionLock([&] {
                return drawable(context, int32_t(s.x[1]), int32_t(s.x[2]), int(s.x[3]));
            }))) : uint64_t(-1);
        }},
        {"_mine_host_arm64_cgl_use_layer_context", [](Cpu &cpu, State &s) {
            using Use = void (*)(CGLContextObj);
            const auto use = reinterpret_cast<Use>(opengl_symbol("_mine_host_cgl_use_layer_context"));
            if (use) use(reinterpret_cast<CGLContextObj>(cpu.resolveHostHandle(s.x[0])));
        }},
        {"_mine_host_arm64_cgl_window", [](Cpu &cpu, State &s) {
            using Window = int (*)(CGLContextObj, int64_t, int32_t, int32_t, int32_t, int32_t,
                                   int32_t, int);
            const auto window = reinterpret_cast<Window>(opengl_symbol("_mine_host_cgl_window"));
            auto context = reinterpret_cast<CGLContextObj>(cpu.resolveHostHandle(s.x[0]));
            s.x[0] = window ? uint64_t(int64_t(cpu.withoutExecutionLock([&] {
                return window(context, int64_t(s.x[1]), int32_t(s.x[2]), int32_t(s.x[3]),
                              int32_t(s.x[4]), int32_t(s.x[5]), int32_t(s.x[6]), int(s.x[7]));
            }))) : uint64_t(-1);
        }},
        {"_mine_host_arm64_cgl_display", [](Cpu &cpu, State &s) {
            marshal(cpu, s, kCGLBadValue, [&] {
                using Display = CGLError (*)(CGLContextObj, CGLPixelFormatObj, uint32_t *);
                static const auto display = reinterpret_cast<Display>(opengl_symbol("_mine_host_cgl_display"));
                auto context = reinterpret_cast<CGLContextObj>(cpu.resolveHostHandle(s.x[0]));
                auto format = reinterpret_cast<CGLPixelFormatObj>(cpu.resolveHostHandle(s.x[1]));
                auto *out = outputPointer<uint32_t>(cpu, s.x[2]);
                uint32_t id = 0;
                auto result = cpu.withoutExecutionLock([&] { return display(context, format, out ? &id : nullptr); });
                if (!result && out) *out = id;
                s.x[0] = result;
            });
        }},
        {"_mine_host_arm64_cgl_direct", [](Cpu &cpu, State &s) {
            using Direct = int (*)(CGLContextObj);
            const auto direct = reinterpret_cast<Direct>(opengl_symbol("_mine_host_cgl_direct"));
            auto context = reinterpret_cast<CGLContextObj>(cpu.resolveHostHandle(s.x[0]));
            s.x[0] = direct ? uint64_t(int64_t(cpu.withoutExecutionLock([&] { return direct(context); })))
                            : uint64_t(-1);
        }},
        {"_mine_host_arm64_cgl_present_stats", [](Cpu &cpu, State &s) {
            marshal(cpu, s, -1, [&] {
                using Stats = int (*)(CGLContextObj, uint64_t *, uint64_t *);
                const auto stats = reinterpret_cast<Stats>(opengl_symbol("_mine_host_cgl_present_stats"));
                auto *direct = outputPointer<uint64_t>(cpu, s.x[1]);
                auto *fallback = outputPointer<uint64_t>(cpu, s.x[2]);
                if (!stats) { s.x[0] = uint64_t(-1); setError(cpu, ENOTSUP); return; }
                uint64_t first = 0, second = 0;
                const int result = stats(
                    reinterpret_cast<CGLContextObj>(cpu.resolveHostHandle(s.x[0])),
                    direct ? &first : nullptr, fallback ? &second : nullptr);
                if (!result) {
                    if (direct) *direct = first;
                    if (fallback) *fallback = second;
                }
                s.x[0] = uint64_t(int64_t(result));
            });
        }},
        {"_mine_host_arm64_cgl_copy_frame", [](Cpu &cpu, State &s) {
            marshal(cpu, s, -1, [&] {
                using Copy = int (*)(CGLContextObj, uint32_t *, size_t, int32_t *, int32_t *,
                                     uint64_t *);
                const auto copy = reinterpret_cast<Copy>(opengl_symbol("_mine_host_cgl_copy_frame"));
                const size_t capacity = size_t(s.x[2]);
                if (!copy) { s.x[0] = uint64_t(-1); setError(cpu, ENOTSUP); return; }
                if (capacity > SIZE_MAX / sizeof(uint32_t)) { s.x[0] = uint64_t(-1); setError(cpu, EOVERFLOW); return; }
                auto *pixels = capacity ? static_cast<uint32_t *>(
                    cpu.writable(s.x[1], capacity * sizeof(uint32_t)))
                                        : nullptr;
                auto *width = outputPointer<int32_t>(cpu, s.x[3]);
                auto *height = outputPointer<int32_t>(cpu, s.x[4]);
                auto *generation = outputPointer<uint64_t>(cpu, s.x[5]);
                if (capacity && !pixels) { s.x[0] = uint64_t(-1); setError(cpu, EFAULT); return; }
                int32_t w = 0, h = 0;
                uint64_t gen = 0;
                const int result = copy(
                    reinterpret_cast<CGLContextObj>(cpu.resolveHostHandle(s.x[0])), pixels, capacity,
                    width ? &w : nullptr, height ? &h : nullptr, generation ? &gen : nullptr);
                if (result != -1) {
                    if (width) *width = w;
                    if (height) *height = h;
                    if (generation) *generation = gen;
                }
                s.x[0] = uint64_t(int64_t(result));
            });
        }},
        {"_mine_host_arm64_gl_accelerated", [](Cpu &, State &s) {
            using Accelerated = int (*)(void);
            const auto accelerated = reinterpret_cast<Accelerated>(
                opengl_symbol("_mine_host_gl_accelerated"));
            s.x[0] = accelerated ? uint64_t(int64_t(accelerated())) : 0;
        }},
        {"_mine_host_arm64_gl_proc", [](Cpu &cpu, State &s) {
            marshal(cpu, s, 0, [&] {
                if (!s.x[0]) { s.x[0] = 0; return; }
                const auto entry = graphicsProc(cpu.cString(s.x[0]));
                s.x[0] = entry ? cpu.bindHostCall(entry) : 0;
            });
        }},
        {"_mine_host_arm64_glu_proc", [](Cpu &, State &s) { s.x[0] = 0; }},
        {"_mine_host_arm64_cgl_upload_2d", [](Cpu &cpu, State &s) {
            marshal(cpu, s, kCGLBadAddress, [&] {
                static const auto upload = reinterpret_cast<decltype(&mine_cgl_upload_2d)>(
                    opengl_symbol("_mine_host_cgl_upload_2d"));
                uint32_t stack[2]; // Darwin packs the two trailing uint32_t arguments together.
                cpu.read(s.sp, stack, sizeof(stack));
                const uint32_t stride = stack[0], elementBytes = stack[1];
                const GLsizei width = GLsizei(s.x[3]), height = GLsizei(s.x[4]);
                if (width <= 0 || height <= 0 || !elementBytes || uint64_t(width) * elementBytes > stride) {
                    s.x[0] = kCGLBadValue; return;
                }
                const size_t bytes = size_t(height - 1) * stride + size_t(width) * elementBytes;
                const void *pixels = s.x[7] ? cpu.readable(s.x[7], bytes) : nullptr;
                s.x[0] = upload(reinterpret_cast<CGLContextObj>(cpu.resolveHostHandle(s.x[0])),
                                GLenum(s.x[1]), GLenum(s.x[2]), width, height, GLenum(s.x[5]),
                                GLenum(s.x[6]), pixels, stride, elementBytes);
            });
        }},
        {"_mine_host_arm64_cgl_import_decode", [](Cpu &cpu, State &s) {
            marshal(cpu, s, -kCGLBadAddress, [&] {
                static const auto import = reinterpret_cast<decltype(&mine_cgl_import_decode)>(
                    opengl_symbol("_mine_host_cgl_import_decode"));
                uint32_t plane;
                cpu.read(s.sp, &plane, sizeof(plane));
                s.x[0] = import(reinterpret_cast<CGLContextObj>(cpu.resolveHostHandle(s.x[0])),
                                GLenum(s.x[1]), GLenum(s.x[2]), GLsizei(s.x[3]), GLsizei(s.x[4]),
                                GLenum(s.x[5]), GLenum(s.x[6]), uintptr_t(s.x[7]), plane);
            });
        }},
        {"_mine_host_arm64_cgl_video_stats", [](Cpu &cpu, State &s) {
            marshal(cpu, s, -1, [&] {
                using Stats = int (*)(CGLContextObj, mine_cgl_video_counters *);
                const auto stats = reinterpret_cast<Stats>(opengl_symbol("_mine_host_cgl_video_stats"));
                auto *out = outputPointer<mine_cgl_video_counters>(cpu, s.x[1]);
                if (!stats || !out) { s.x[0] = uint64_t(-1); setError(cpu, ENOTSUP); return; }
                mine_cgl_video_counters value{};
                value.size = sizeof(value);
                const int result = stats(
                    reinterpret_cast<CGLContextObj>(cpu.resolveHostHandle(s.x[0])), &value);
                if (!result) cpu.write(s.x[1], &value, sizeof(value));
                s.x[0] = uint64_t(int64_t(result));
            });
        }},
        // ---- font host bridge ---------------------------------------------
        // src/system/fonts.c and src/system/font_data.c are the identical guest
        // files. Font handles stay opaque uint64 values from the host FreeType
        // registry; every string/buffer output is the caller's ARM block, and
        // the UTF-16 text is read out of ARM memory before shaping.
        {"_mine_host_arm64_font_open", [](Cpu &cpu, State &s) {
            marshal(cpu, s, 0, [&] {
                using Open = uint64_t (*)(const char *, double, int, int, mine_font_info *);
                static const auto open = reinterpret_cast<Open>(font_symbol("_mine_host_font_open"));
                auto *info = outputPointer<mine_font_info>(cpu, s.x[3]);
                if (!open || !info) { s.x[0] = 0; setError(cpu, ENOTSUP); return; }
                const char *name = optionalString(cpu, s.x[0]);
                mine_font_info value{};
                const uint64_t handle = open(name, doubleArgument(s, 0), int(s.x[1]),
                                             int(s.x[2]), &value);
                if (handle) cpu.write(s.x[3], &value, sizeof(value));
                s.x[0] = handle;
            });
        }},
        {"_mine_host_arm64_font_open_traits", [](Cpu &cpu, State &s) {
            marshal(cpu, s, 0, [&] {
                using Open = uint64_t (*)(const char *, double, unsigned, mine_font_info *);
                static const auto open = reinterpret_cast<Open>(font_symbol("_mine_host_font_open_traits"));
                auto *info = outputPointer<mine_font_info>(cpu, s.x[2]);
                if (!open || !info) { s.x[0] = 0; setError(cpu, ENOTSUP); return; }
                mine_font_info value{};
                const uint64_t handle = open(optionalString(cpu, s.x[0]),
                                             doubleArgument(s, 0), unsigned(s.x[1]), &value);
                if (handle) cpu.write(s.x[2], &value, sizeof(value));
                s.x[0] = handle;
            });
        }},
        {"_mine_host_arm64_font_open_weight", [](Cpu &cpu, State &s) {
            marshal(cpu, s, 0, [&] {
                using Open = uint64_t (*)(const char *, double, double, mine_font_info *);
                static const auto open = reinterpret_cast<Open>(font_symbol("_mine_host_font_open_weight"));
                auto *info = outputPointer<mine_font_info>(cpu, s.x[1]);
                if (!open || !info) { s.x[0] = 0; setError(cpu, ENOTSUP); return; }
                mine_font_info value{};
                const uint64_t handle = open(optionalString(cpu, s.x[0]),
                                             doubleArgument(s, 0),
                                             doubleArgument(s, 1), &value);
                if (handle) cpu.write(s.x[1], &value, sizeof(value));
                s.x[0] = handle;
            });
        }},
        {"_mine_host_arm64_font_open_ui", [](Cpu &cpu, State &s) {
            marshal(cpu, s, 0, [&] {
                using Open = uint64_t (*)(const char *, double, double, mine_font_info *);
                static const auto open = reinterpret_cast<Open>(font_symbol("_mine_host_font_open_ui"));
                auto *info = outputPointer<mine_font_info>(cpu, s.x[1]);
                if (!open || !info) { s.x[0] = 0; setError(cpu, ENOTSUP); return; }
                mine_font_info value{};
                const uint64_t handle = open(optionalString(cpu, s.x[0]),
                                             doubleArgument(s, 0),
                                             doubleArgument(s, 1), &value);
                if (handle) cpu.write(s.x[1], &value, sizeof(value));
                s.x[0] = handle;
            });
        }},
        {"_mine_host_arm64_font_close", [](Cpu &, State &s) {
            using Close = void (*)(uint64_t);
            if (static const auto close = reinterpret_cast<Close>(font_symbol("_mine_host_font_close")); close)
                close(s.x[0]);
        }},
        {"_mine_host_arm64_font_traits", [](Cpu &, State &s) {
            using Traits = unsigned (*)(uint64_t);
            static const auto traits = reinterpret_cast<Traits>(font_symbol("_mine_host_font_traits"));
            s.x[0] = traits ? uint64_t(traits(s.x[0])) : 0;
        }},
        {"_mine_host_arm64_font_families", [](Cpu &cpu, State &s) {
            marshal(cpu, s, -1, [&] {
                using Families = int (*)(char *, uint32_t);
                static const auto families = reinterpret_cast<Families>(font_symbol("_mine_host_font_families"));
                const uint64_t capacity = uint64_t(s.x[1]);
                if (!families) { s.x[0] = uint64_t(-1); setError(cpu, ENOTSUP); return; }
                char *names = capacity ? static_cast<char *>(cpu.writable(s.x[0], capacity)) : nullptr;
                s.x[0] = uint64_t(int64_t(families(names, uint32_t(capacity))));
            });
        }},
        {"_mine_host_arm64_font_shape", [](Cpu &cpu, State &s) {
            marshal(cpu, s, -1, [&] {
                using Shape = int32_t (*)(uint64_t, const uint16_t *, uint32_t, mine_glyph *,
                                          uint32_t, double *);
                static const auto shape = reinterpret_cast<Shape>(font_symbol("_mine_host_font_shape"));
                const uint32_t length = uint32_t(s.x[2]), capacity = uint32_t(s.x[4]);
                if (!shape) { s.x[0] = uint64_t(-1); setError(cpu, ENOTSUP); return; }
                const auto *text_ = length ? static_cast<const uint16_t *>(
                    cpu.readable(s.x[1], size_t(length) * sizeof(uint16_t)))
                                          : nullptr;
                auto *glyphs = capacity ? static_cast<mine_glyph *>(
                    cpu.writable(s.x[3], size_t(capacity) * sizeof(mine_glyph)))
                                        : nullptr;
                auto *advance = outputPointer<double>(cpu, s.x[5]);
                if ((length && !text_) || (capacity && !glyphs)) {
                    s.x[0] = uint64_t(-1); setError(cpu, EFAULT); return;
                }
                double value = 0;
                const int32_t count = shape(s.x[0], text_, length, glyphs, capacity,
                                            advance ? &value : nullptr);
                if (advance) *advance = value;
                s.x[0] = uint64_t(int64_t(count));
            });
        }},
        {"_mine_host_arm64_font_draw", [](Cpu &cpu, State &s) {
            marshal(cpu, s, -1, [&] {
                using Draw = int (*)(uint64_t, const mine_glyph *, uint32_t, const mine_text_target *);
                static const auto draw = reinterpret_cast<Draw>(font_symbol("_mine_host_font_draw"));
                const uint32_t count = uint32_t(s.x[2]);
                const auto *glyphs = count ? static_cast<const mine_glyph *>(
                    cpu.readable(s.x[1], size_t(count) * sizeof(mine_glyph)))
                                          : nullptr;
                const auto *target = inputPointer<mine_text_target>(cpu, s.x[3]);
                if (!draw || !target) { s.x[0] = uint64_t(-1); setError(cpu, ENOTSUP); return; }
                if (count && !glyphs) { s.x[0] = uint64_t(-1); setError(cpu, EFAULT); return; }
                // The bitmap and mask are caller-owned ARM blocks; validate them
                // before the backend rasterizes into guest memory.
                mine_text_target host = *target;
                if (target->pixels && target->width && target->height) {
                    auto *pixels = static_cast<uint32_t *>(cpu.writable(
                        reinterpret_cast<uint64_t>(target->pixels),
                        size_t(target->width) * target->height * sizeof(uint32_t)));
                    host.pixels = pixels;
                }
                if (target->mask) {
                    host.mask = static_cast<const uint8_t *>(cpu.readable(
                        reinterpret_cast<uint64_t>(target->mask),
                        size_t(target->width) * size_t(target->height)));
                }
                s.x[0] = uint64_t(int64_t(draw(s.x[0], glyphs, count, &host)));
            });
        }},
        {"_mine_host_arm64_font_catalog_create", [](Cpu &cpu, State &s) {
            marshal(cpu, s, 0, [&] {
                using Create = uint64_t (*)(uint32_t, const char *);
                static const auto create = reinterpret_cast<Create>(
                    font_symbol("_mine_host_font_catalog_create"));
                if (!create) { s.x[0] = 0; setError(cpu, ENOTSUP); return; }
                s.x[0] = create(uint32_t(s.x[0]), optionalString(cpu, s.x[1]));
            });
        }},
        {"_mine_host_arm64_font_catalog_create_cascade", [](Cpu &cpu, State &s) {
            marshal(cpu, s, 0, [&] {
                using Create = uint64_t (*)(uint64_t, const char *const *, uint32_t);
                static const auto create = reinterpret_cast<Create>(
                    font_symbol("_mine_host_font_catalog_create_cascade"));
                if (!create) { s.x[0] = 0; setError(cpu, ENOTSUP); return; }
                const uint32_t count = uint32_t(s.x[2]);
                std::vector<const char *> languages;
                if (count) {
                    if (count > 1024) { s.x[0] = 0; setError(cpu, EINVAL); return; }
                    for (uint32_t i = 0; i < count; ++i) {
                        uint64_t address = 0;
                        cpu.read(s.x[1] + i * sizeof(uint64_t), &address, sizeof(address));
                        languages.push_back(address ? cpu.cString(address).data() : nullptr);
                    }
                }
                s.x[0] = create(s.x[0], languages.empty() ? nullptr : languages.data(), count);
            });
        }},
        {"_mine_host_arm64_font_catalog_count", [](Cpu &, State &s) {
            using Count = int32_t (*)(uint64_t);
            static const auto count = reinterpret_cast<Count>(font_symbol("_mine_host_font_catalog_count"));
            s.x[0] = uint64_t(int64_t(count ? count(s.x[0]) : -1));
        }},
        {"_mine_host_arm64_font_catalog_info", [](Cpu &cpu, State &s) {
            marshal(cpu, s, -1, [&] {
                using Info = int (*)(uint64_t, uint32_t, struct mine_font_descriptor_info *);
                static const auto info = reinterpret_cast<Info>(font_symbol("_mine_host_font_catalog_info"));
                auto *out = outputPointer<struct mine_font_descriptor_info>(cpu, s.x[2]);
                if (!info || !out) { s.x[0] = uint64_t(-1); setError(cpu, ENOTSUP); return; }
                struct mine_font_descriptor_info value{};
                const int result = info(s.x[0], uint32_t(s.x[1]), &value);
                if (!result) cpu.write(s.x[2], &value, sizeof(value));
                s.x[0] = uint64_t(int64_t(result));
            });
        }},
        {"_mine_host_arm64_font_catalog_string", [](Cpu &cpu, State &s) {
            marshal(cpu, s, -1, [&] {
                using String = int64_t (*)(uint64_t, uint32_t, uint32_t, char *, uint64_t);
                static const auto string = reinterpret_cast<String>(
                    font_symbol("_mine_host_font_catalog_string"));
                const uint64_t capacity = uint64_t(s.x[4]);
                if (!string) { s.x[0] = uint64_t(-1); setError(cpu, ENOTSUP); return; }
                char *bytes = capacity ? static_cast<char *>(cpu.writable(s.x[3], capacity)) : nullptr;
                s.x[0] = uint64_t(string(s.x[0], uint32_t(s.x[1]), uint32_t(s.x[2]), bytes, capacity));
            });
        }},
        {"_mine_host_arm64_font_catalog_destroy", [](Cpu &, State &s) {
            using Destroy = void (*)(uint64_t);
            if (static const auto destroy = reinterpret_cast<Destroy>(
                    font_symbol("_mine_host_font_catalog_destroy")); destroy)
                destroy(s.x[0]);
        }},
        {"_mine_host_font_file_fixed_pitch", [](Cpu &cpu, State &s) {
            marshal(cpu, s, uint64_t(-1), [&] {
                using Read = int (*)(const char *, int64_t);
                static const auto read = reinterpret_cast<Read>(font_symbol("_mine_host_font_file_fixed_pitch"));
                s.x[0] = read ? uint64_t(read(optionalString(cpu,s.x[0]),int64_t(s.x[1]))) : uint64_t(-1);
            });
        }},
        {"_mine_host_arm64_font_open_file", [](Cpu &cpu, State &s) {
            marshal(cpu, s, 0, [&] {
                using Open = uint64_t (*)(const char *, int64_t, double);
                static const auto open = reinterpret_cast<Open>(font_symbol("_mine_host_font_open_file"));
                if (!open) { s.x[0] = 0; setError(cpu, ENOTSUP); return; }
                s.x[0] = open(optionalString(cpu, s.x[0]), int64_t(s.x[1]),
                              doubleArgument(s, 0));
            });
        }},
        {"_mine_host_arm64_font_open_memory", [](Cpu &cpu, State &s) {
            marshal(cpu, s, 0, [&] {
                using Open = uint64_t (*)(const void *, uint64_t, int64_t, double);
                static const auto open = reinterpret_cast<Open>(font_symbol("_mine_host_font_open_memory"));
                const uint64_t length = uint64_t(s.x[1]);
                if (!open) { s.x[0] = 0; setError(cpu, ENOTSUP); return; }
                const void *bytes = length ? cpu.readable(s.x[0], length) : nullptr;
                if (length && !bytes) { s.x[0] = 0; setError(cpu, EFAULT); return; }
                s.x[0] = open(bytes, length, int64_t(s.x[2]), doubleArgument(s, 0));
            });
        }},
        {"_mine_host_arm64_font_copy_face", [](Cpu &, State &s) {
            using Copy = uint64_t (*)(uint64_t, uint32_t, double);
            static const auto copy = reinterpret_cast<Copy>(font_symbol("_mine_host_font_copy_face"));
            s.x[0] = copy ? copy(s.x[0], uint32_t(s.x[1]), doubleArgument(s, 0)) : 0;
        }},
        {"_mine_host_arm64_font_face_info", [](Cpu &cpu, State &s) {
            marshal(cpu, s, -1, [&] {
                using Info = int (*)(uint64_t, uint32_t, struct mine_font_face_info *);
                static const auto info = reinterpret_cast<Info>(font_symbol("_mine_host_font_face_info"));
                auto *out = outputPointer<struct mine_font_face_info>(cpu, s.x[2]);
                if (!info || !out) { s.x[0] = uint64_t(-1); setError(cpu, ENOTSUP); return; }
                struct mine_font_face_info value{};
                const int result = info(s.x[0], uint32_t(s.x[1]), &value);
                if (!result) cpu.write(s.x[2], &value, sizeof(value));
                s.x[0] = uint64_t(int64_t(result));
            });
        }},
        {"_mine_host_arm64_font_face_string", [](Cpu &cpu, State &s) {
            marshal(cpu, s, -1, [&] {
                using String = int64_t (*)(uint64_t, uint32_t, uint32_t, char *, uint64_t);
                static const auto string = reinterpret_cast<String>(font_symbol("_mine_host_font_face_string"));
                const uint64_t capacity = uint64_t(s.x[4]);
                if (!string) { s.x[0] = uint64_t(-1); setError(cpu, ENOTSUP); return; }
                char *bytes = capacity ? static_cast<char *>(cpu.writable(s.x[3], capacity)) : nullptr;
                s.x[0] = uint64_t(string(s.x[0], uint32_t(s.x[1]), uint32_t(s.x[2]), bytes, capacity));
            });
        }},
        {"_mine_host_arm64_font_table_tags", [](Cpu &cpu, State &s) {
            marshal(cpu, s, -1, [&] {
                using Tags = int32_t (*)(uint64_t, uint32_t *, uint32_t);
                static const auto tags = reinterpret_cast<Tags>(font_symbol("_mine_host_font_table_tags"));
                const uint32_t capacity = uint32_t(s.x[2]);
                if (!tags) { s.x[0] = uint64_t(-1); setError(cpu, ENOTSUP); return; }
                auto *values = capacity ? static_cast<uint32_t *>(
                    cpu.writable(s.x[1], size_t(capacity) * sizeof(uint32_t)))
                                        : nullptr;
                s.x[0] = uint64_t(int64_t(tags(s.x[0], values, capacity)));
            });
        }},
        {"_mine_host_arm64_font_copy_table", [](Cpu &cpu, State &s) {
            marshal(cpu, s, -1, [&] {
                using Copy = int64_t (*)(uint64_t, uint32_t, void *, uint64_t);
                static const auto copy = reinterpret_cast<Copy>(font_symbol("_mine_host_font_copy_table"));
                const uint64_t capacity = uint64_t(s.x[3]);
                if (!copy) { s.x[0] = uint64_t(-1); setError(cpu, ENOTSUP); return; }
                void *bytes = capacity ? cpu.writable(s.x[2], capacity) : nullptr;
                s.x[0] = uint64_t(copy(s.x[0], uint32_t(s.x[1]), bytes, capacity));
            });
        }},
        {"_mine_host_arm64_font_map_scalars", [](Cpu &cpu, State &s) {
            marshal(cpu, s, -1, [&] {
                using Map = int (*)(uint64_t, const uint32_t *, uint32_t, uint32_t *);
                static const auto map = reinterpret_cast<Map>(font_symbol("_mine_host_font_map_scalars"));
                const uint32_t count = uint32_t(s.x[2]);
                if (!map) { s.x[0] = uint64_t(-1); setError(cpu, ENOTSUP); return; }
                const auto *scalars = count ? static_cast<const uint32_t *>(
                    cpu.readable(s.x[1], size_t(count) * sizeof(uint32_t)))
                                            : nullptr;
                auto *glyphs = count ? static_cast<uint32_t *>(
                    cpu.writable(s.x[3], size_t(count) * sizeof(uint32_t)))
                                     : nullptr;
                if (count && (!scalars || !glyphs)) {
                    s.x[0] = uint64_t(-1); setError(cpu, EFAULT); return;
                }
                s.x[0] = uint64_t(int64_t(map(s.x[0], scalars, count, glyphs)));
            });
        }},
        {"_mine_host_arm64_font_cmap_ranges", [](Cpu &cpu, State &s) {
            marshal(cpu, s, -1, [&] {
                using Ranges = int32_t (*)(uint64_t, struct mine_font_cmap_range *, uint32_t);
                static const auto ranges = reinterpret_cast<Ranges>(
                    font_symbol("_mine_host_font_cmap_ranges"));
                const uint32_t capacity = uint32_t(s.x[2]);
                if (!ranges) { s.x[0] = uint64_t(-1); setError(cpu, ENOTSUP); return; }
                auto *values = capacity ? static_cast<struct mine_font_cmap_range *>(
                    cpu.writable(s.x[1], size_t(capacity) * sizeof(struct mine_font_cmap_range)))
                                        : nullptr;
                s.x[0] = uint64_t(int64_t(ranges(s.x[0], values, capacity)));
            });
        }},
        {"_mine_host_arm64_font_glyph_name", [](Cpu &cpu, State &s) {
            marshal(cpu, s, -1, [&] {
                using Name = int64_t (*)(uint64_t, uint32_t, char *, uint64_t);
                static const auto name = reinterpret_cast<Name>(font_symbol("_mine_host_font_glyph_name"));
                const uint64_t capacity = uint64_t(s.x[3]);
                if (!name) { s.x[0] = uint64_t(-1); setError(cpu, ENOTSUP); return; }
                char *bytes = capacity ? static_cast<char *>(cpu.writable(s.x[2], capacity)) : nullptr;
                s.x[0] = uint64_t(name(s.x[0], uint32_t(s.x[1]), bytes, capacity));
            });
        }},
        {"_mine_host_arm64_font_glyph_with_name", [](Cpu &cpu, State &s) {
            marshal(cpu, s, 0, [&] {
                using Glyph = uint32_t (*)(uint64_t, const char *);
                static const auto glyph = reinterpret_cast<Glyph>(
                    font_symbol("_mine_host_font_glyph_with_name"));
                if (!glyph) { s.x[0] = 0; setError(cpu, ENOTSUP); return; }
                s.x[0] = uint64_t(glyph(s.x[0], optionalString(cpu, s.x[1])));
            });
        }},
        {"_mine_host_arm64_font_glyph_metrics", [](Cpu &cpu, State &s) {
            marshal(cpu, s, -1, [&] {
                using Metrics = int (*)(uint64_t, const uint32_t *, uint32_t,
                                        struct mine_font_glyph_metrics *);
                static const auto metrics = reinterpret_cast<Metrics>(
                    font_symbol("_mine_host_font_glyph_metrics"));
                const uint32_t count = uint32_t(s.x[2]);
                if (!metrics) { s.x[0] = uint64_t(-1); setError(cpu, ENOTSUP); return; }
                const auto *glyphs = count ? static_cast<const uint32_t *>(
                    cpu.readable(s.x[1], size_t(count) * sizeof(uint32_t)))
                                          : nullptr;
                auto *out = count ? static_cast<struct mine_font_glyph_metrics *>(
                    cpu.writable(s.x[3], size_t(count) * sizeof(struct mine_font_glyph_metrics)))
                                 : nullptr;
                if (count && (!glyphs || !out)) { s.x[0] = uint64_t(-1); setError(cpu, EFAULT); return; }
                s.x[0] = uint64_t(int64_t(metrics(s.x[0], glyphs, count, out)));
            });
        }},
        {"_mine_host_arm64_font_glyph_outline", [](Cpu &cpu, State &s) {
            marshal(cpu, s, -1, [&] {
                using Outline = int32_t (*)(uint64_t, uint32_t, struct mine_font_path_element *, uint32_t);
                static const auto outline = reinterpret_cast<Outline>(
                    font_symbol("_mine_host_font_glyph_outline"));
                const uint32_t capacity = uint32_t(s.x[3]);
                if (!outline) { s.x[0] = uint64_t(-1); setError(cpu, ENOTSUP); return; }
                auto *elements = capacity ? static_cast<struct mine_font_path_element *>(
                    cpu.writable(s.x[2], size_t(capacity) * sizeof(struct mine_font_path_element)))
                                        : nullptr;
                s.x[0] = uint64_t(int64_t(outline(s.x[0], uint32_t(s.x[1]), elements, capacity)));
            });
        }},
        {"_mine_host_arm64_font_shape_with_options", [](Cpu &cpu, State &s) {
            marshal(cpu, s, -1, [&] {
                using Shape = int32_t (*)(uint64_t, const uint16_t *, uint32_t, uint32_t, uint32_t,
                                          const struct mine_font_shape_options *, mine_glyph *, uint32_t,
                                          double *);
                static const auto shape = reinterpret_cast<Shape>(
                    font_symbol("_mine_host_font_shape_with_options"));
                const uint32_t length = uint32_t(s.x[2]), count = uint32_t(s.x[4]);
                const uint32_t capacity = uint32_t(s.x[7]);
                if (!shape) { s.x[0] = uint64_t(-1); setError(cpu, ENOTSUP); return; }
                const auto *source = length ? static_cast<const uint16_t *>(
                    cpu.readable(s.x[1], size_t(length) * sizeof(uint16_t)))
                                            : nullptr;
                if (length && !source) { s.x[0] = uint64_t(-1); setError(cpu, EFAULT); return; }
                // The options record holds a guest language pointer and a guest
                // feature array; both are re-homed before the adapter sees them.
                struct mine_font_shape_options options{};
                std::string language;
                std::vector<struct mine_font_feature> features;
                const auto *guestOptions = inputPointer<struct mine_font_shape_options>(cpu, s.x[5]);
                if (s.x[5]) {
                    if (!guestOptions) { s.x[0] = uint64_t(-1); setError(cpu, EFAULT); return; }
                    options = *guestOptions;
                    if (guestOptions->language) {
                        language = cpu.cString(
                            reinterpret_cast<uint64_t>(guestOptions->language)).data();
                        options.language = language.c_str();
                    }
                    if (guestOptions->feature_count && guestOptions->features) {
                        if (guestOptions->feature_count > 4096) {
                            s.x[0] = uint64_t(-1); setError(cpu, EINVAL); return;
                        }
                        const auto *source_features = static_cast<const struct mine_font_feature *>(
                            cpu.readable(reinterpret_cast<uint64_t>(guestOptions->features),
                                         size_t(guestOptions->feature_count) *
                                             sizeof(struct mine_font_feature)));
                        features.assign(source_features,
                                        source_features + guestOptions->feature_count);
                        options.features = features.data();
                    } else {
                        options.features = nullptr;
                    }
                }
                auto *glyphs = capacity ? static_cast<mine_glyph *>(
                    cpu.writable(s.x[6], size_t(capacity) * sizeof(mine_glyph)))
                                        : nullptr;
                auto *advance = outputPointer<double>(cpu, stackArgument<uint64_t>(cpu, s, 0));
                if (capacity && !glyphs) { s.x[0] = uint64_t(-1); setError(cpu, EFAULT); return; }
                double value = 0;
                const int32_t result = shape(s.x[0], source, length, uint32_t(s.x[3]), count,
                                             s.x[5] ? &options : nullptr, glyphs, capacity,
                                             advance ? &value : nullptr);
                if (advance) *advance = value;
                s.x[0] = uint64_t(int64_t(result));
            });
        }},
        {"_mine_host_arm64_font_variations", [](Cpu &cpu, State &s) {
            marshal(cpu, s, -1, [&] {
                using Variations = int32_t (*)(uint64_t, struct mine_font_variation *, uint32_t);
                static const auto variations = reinterpret_cast<Variations>(
                    font_symbol("_mine_host_font_variations"));
                const uint32_t capacity = uint32_t(s.x[2]);
                if (!variations) { s.x[0] = uint64_t(-1); setError(cpu, ENOTSUP); return; }
                auto *values = capacity ? static_cast<struct mine_font_variation *>(
                    cpu.writable(s.x[1], size_t(capacity) * sizeof(struct mine_font_variation)))
                                        : nullptr;
                s.x[0] = uint64_t(int64_t(variations(s.x[0], values, capacity)));
            });
        }},
        {"_mine_host_arm64_font_copy_variations", [](Cpu &cpu, State &s) {
            marshal(cpu, s, 0, [&] {
                using Copy = uint64_t (*)(uint64_t, const struct mine_font_variation *, uint32_t, double);
                static const auto copy = reinterpret_cast<Copy>(
                    font_symbol("_mine_host_font_copy_variations"));
                const uint32_t count = uint32_t(s.x[2]);
                if (!copy) { s.x[0] = 0; setError(cpu, ENOTSUP); return; }
                const auto *values = count ? static_cast<const struct mine_font_variation *>(
                    cpu.readable(s.x[1], size_t(count) * sizeof(struct mine_font_variation)))
                                          : nullptr;
                if (count && !values) { s.x[0] = 0; setError(cpu, EFAULT); return; }
                s.x[0] = copy(s.x[0], values, count, doubleArgument(s, 0));
            });
        }},
        // ---- sound host bridge --------------------------------------------
        // src/system/sound.c is the identical guest file; hosts streams are
        // opaque uintptr tokens and PCM buffers are the caller's ARM blocks.
        // Audio-server requests can wait for the device, the queue or the guest
        // worker issuing a stop. Resolve host handles while holding the execution
        // lock, then let the other Darwin threads make progress during that wait.
        {"_mine_host_arm64_sound_default", [](Cpu &cpu, State &s) {
            marshal(cpu, s, -1, [&] {
                using Default = int (*)(uint32_t *);
                static const auto call = reinterpret_cast<Default>(sound_symbol("_mine_host_sound_default"));
                auto *out = outputPointer<uint32_t>(cpu, s.x[0]);
                if (!call || !out) { s.x[0] = uint64_t(-1); setError(cpu, ENOTSUP); return; }
                uint32_t value = 0;
                auto query = [&] { return call(&value); };
                const int result = loaderDepth ? query() : cpu.withoutExecutionLock(query);
                if (!result) *out = value;
                s.x[0] = uint64_t(int64_t(result));
            });
        }},
        {"_mine_host_arm64_sound_volume", [](Cpu &cpu, State &s) {
            marshal(cpu, s, -1, [&] {
                using Volume = int (*)(uint32_t, uint32_t, float *, int);
                static const auto call = reinterpret_cast<Volume>(sound_symbol("_mine_host_sound_volume"));
                auto *value = outputPointer<float>(cpu, s.x[2]);
                if (!call) { s.x[0] = uint64_t(-1); setError(cpu, ENOTSUP); return; }
                float level = value ? *value : 0;
                auto query = [&] { return call(uint32_t(s.x[0]), uint32_t(s.x[1]), &level, int(s.x[3])); };
                const int result = loaderDepth ? query() : cpu.withoutExecutionLock(query);
                if (!result && value) *value = level;
                s.x[0] = uint64_t(int64_t(result));
            });
        }},
        {"_mine_host_arm64_sound_devices", [](Cpu &cpu, State &s) {
            marshal(cpu, s, -1, [&] {
                using Devices = int (*)(uint32_t *, uint32_t *);
                static const auto call = reinterpret_cast<Devices>(sound_symbol("_mine_host_sound_devices"));
                auto *count = outputPointer<uint32_t>(cpu, s.x[1]);
                if (!call || !count) { s.x[0] = uint64_t(-1); setError(cpu, ENOTSUP); return; }
                uint32_t capacity = *count;
                auto *devices = s.x[0] && capacity ? static_cast<uint32_t *>(
                    cpu.writable(s.x[0], size_t(capacity) * sizeof(uint32_t)))
                                       : nullptr;
                auto query = [&] { return call(devices, &capacity); };
                const int result = loaderDepth ? query() : cpu.withoutExecutionLock(query);
                cpu.write(s.x[1], &capacity, sizeof(capacity));
                s.x[0] = uint64_t(int64_t(result));
            });
        }},
        {"_mine_host_arm64_sound_info", [](Cpu &cpu, State &s) {
            marshal(cpu, s, -1, [&] {
                using Info = int (*)(uint32_t, mine_sound_device_info *);
                static const auto call = reinterpret_cast<Info>(sound_symbol("_mine_host_sound_info"));
                auto *out = outputPointer<mine_sound_device_info>(cpu, s.x[1]);
                if (!call || !out) { s.x[0] = uint64_t(-1); setError(cpu, ENOTSUP); return; }
                mine_sound_device_info value{};
                auto query = [&] { return call(uint32_t(s.x[0]), &value); };
                const int result = loaderDepth ? query() : cpu.withoutExecutionLock(query);
                if (!result) cpu.write(s.x[1], &value, sizeof(value));
                s.x[0] = uint64_t(int64_t(result));
            });
        }},
        {"_mine_host_arm64_sound_open", [](Cpu &cpu, State &s) {
            marshal(cpu, s, -1, [&] {
                using Open = int (*)(uint32_t, uint32_t, uint32_t, uintptr_t *);
                static const auto call = reinterpret_cast<Open>(sound_symbol("_mine_host_sound_open"));
                auto *out = outputPointer<uint64_t>(cpu, s.x[3]);
                if (!call || !out) { s.x[0] = uint64_t(-1); setError(cpu, ENOTSUP); return; }
                uintptr_t stream = 0;
                auto open = [&] { return call(uint32_t(s.x[0]), uint32_t(s.x[1]), uint32_t(s.x[2]), &stream); };
                const int result = loaderDepth ? open() : cpu.withoutExecutionLock(open);
                if (!result) *out = cpu.internHostHandle(stream);
                s.x[0] = uint64_t(int64_t(result));
            });
        }},
        {"_mine_host_arm64_sound_write", [](Cpu &cpu, State &s) {
            marshal(cpu, s, -1, [&] {
                using Write = int (*)(uintptr_t, const void *, uint32_t);
                static const auto call = reinterpret_cast<Write>(sound_symbol("_mine_host_sound_write"));
                const uint32_t length = uint32_t(s.x[2]);
                if (!call) { s.x[0] = uint64_t(-1); setError(cpu, ENOTSUP); return; }
                const void *samples = length ? cpu.readable(s.x[1], length) : nullptr;
                if (length && !samples) { s.x[0] = uint64_t(-1); setError(cpu, EFAULT); return; }
                const uintptr_t stream = cpu.resolveHostHandle(s.x[0]);
                auto play = [&] { return call(stream, samples, length); };
                s.x[0] = uint64_t(int64_t(loaderDepth ? play() : cpu.withoutExecutionLock(play)));
            });
        }},
        {"_mine_host_arm64_sound_write_partial", [](Cpu &cpu, State &s) {
            marshal(cpu, s, -1, [&] {
                using Write = int (*)(uintptr_t, const void *, uint32_t, uint32_t *);
                static const auto call = reinterpret_cast<Write>(
                    sound_symbol("_mine_host_sound_write_partial"));
                const uint32_t length = uint32_t(s.x[2]);
                if (!call) { s.x[0] = uint64_t(-1); setError(cpu, ENOTSUP); return; }
                const void *samples = length ? cpu.readable(s.x[1], length) : nullptr;
                auto *accepted = outputPointer<uint32_t>(cpu, s.x[3]);
                if (length && !samples) { s.x[0] = uint64_t(-1); setError(cpu, EFAULT); return; }
                uint32_t count = 0;
                const uintptr_t stream = cpu.resolveHostHandle(s.x[0]);
                auto play = [&] { return call(stream, samples, length, accepted ? &count : nullptr); };
                const int result = loaderDepth ? play() : cpu.withoutExecutionLock(play);
                if (accepted) *accepted = count;
                s.x[0] = uint64_t(int64_t(result));
            });
        }},
        {"_mine_host_arm64_sound_latency", [](Cpu &cpu, State &s) {
            marshal(cpu, s, -1, [&] {
                using Latency = int (*)(uintptr_t, uint64_t *);
                static const auto call = reinterpret_cast<Latency>(sound_symbol("_mine_host_sound_latency"));
                auto *out = outputPointer<uint64_t>(cpu, s.x[1]);
                if (!call || !out) { s.x[0] = uint64_t(-1); setError(cpu, ENOTSUP); return; }
                uint64_t value = 0;
                const int result = call(cpu.resolveHostHandle(s.x[0]), &value);
                if (!result) *out = value;
                s.x[0] = uint64_t(int64_t(result));
            });
        }},
        {"_mine_host_arm64_sound_cancel", [](Cpu &cpu, State &s) {
            using Cancel = void (*)(uintptr_t);
            if (static const auto call = reinterpret_cast<Cancel>(sound_symbol("_mine_host_sound_cancel")); call)
                call(cpu.resolveHostHandle(s.x[0]));
        }},
        {"_mine_host_arm64_sound_interrupt", [](Cpu &cpu, State &s) {
            using Interrupt = void (*)(uintptr_t);
            if (static const auto call = reinterpret_cast<Interrupt>(
                    sound_symbol("_mine_host_sound_interrupt")); call)
                call(cpu.resolveHostHandle(s.x[0]));
        }},
        {"_mine_host_arm64_sound_close", [](Cpu &cpu, State &s) {
            using Close = void (*)(uintptr_t);
            static const auto call = reinterpret_cast<Close>(sound_symbol("_mine_host_sound_close"));
            if (!call) return;
            call(cpu.resolveHostHandle(s.x[0]));
            cpu.releaseHostHandle(s.x[0]);
        }},
        {"_mine_host_arm64_sound_open_routed", [](Cpu &cpu, State &s) {
            marshal(cpu, s, -1, [&] {
                using Open = int (*)(uint32_t, uint32_t, uint32_t, uintptr_t *);
                static const auto call = reinterpret_cast<Open>(sound_symbol("_mine_host_sound_open_routed"));
                auto *out = outputPointer<uint64_t>(cpu, s.x[3]);
                if (!call || !out) { s.x[0] = uint64_t(-1); setError(cpu, ENOTSUP); return; }
                uintptr_t stream = 0;
                auto open = [&] { return call(uint32_t(s.x[0]), uint32_t(s.x[1]), uint32_t(s.x[2]), &stream); };
                const int result = loaderDepth ? open() : cpu.withoutExecutionLock(open);
                if (!result) *out = cpu.internHostHandle(stream);
                s.x[0] = uint64_t(int64_t(result));
            });
        }},
        {"_mine_host_arm64_sound_open_layout", [](Cpu &cpu, State &s) {
            marshal(cpu, s, -1, [&] {
                using Open = int (*)(uint32_t, uint32_t, const mine_sound_layout *, uintptr_t *);
                static const auto call = reinterpret_cast<Open>(sound_symbol("_mine_host_sound_open_layout"));
                const auto *layout = inputPointer<mine_sound_layout>(cpu, s.x[2]);
                auto *out = outputPointer<uint64_t>(cpu, s.x[3]);
                if (!call || !layout || !out) { s.x[0] = uint64_t(-1); setError(cpu, ENOTSUP); return; }
                uintptr_t stream = 0;
                auto open = [&] { return call(uint32_t(s.x[0]), uint32_t(s.x[1]), layout, &stream); };
                const int result = loaderDepth ? open() : cpu.withoutExecutionLock(open);
                if (!result) *out = cpu.internHostHandle(stream);
                s.x[0] = uint64_t(int64_t(result));
            });
        }},
        {"_mine_host_arm64_sound_open_playback", [](Cpu &cpu, State &s) {
            marshal(cpu, s, -1, [&] {
                using Open = int (*)(uint32_t, double, const mine_sound_layout *, uint32_t,
                                     uintptr_t *);
                static const auto call = reinterpret_cast<Open>(
                    sound_symbol("_mine_host_sound_open_playback"));
                const auto *layout = inputPointer<mine_sound_layout>(cpu, s.x[1]);
                auto *out = outputPointer<uint64_t>(cpu, s.x[3]);
                if (!call || (!layout && !s.x[2]) || !out) { s.x[0] = uint64_t(-1); setError(cpu, ENOTSUP); return; }
                uintptr_t stream = 0;
                auto open = [&] { return call(uint32_t(s.x[0]), doubleArgument(s, 0), layout,
                                              uint32_t(s.x[2]), &stream); };
                const int result = loaderDepth ? open() : cpu.withoutExecutionLock(open);
                if (!result) *out = cpu.internHostHandle(stream);
                s.x[0] = uint64_t(int64_t(result));
            });
        }},
        {"_mine_host_arm64_sound_open_playback_uid", [](Cpu &cpu, State &s) {
            marshal(cpu, s, -1, [&] {
                using Open = int (*)(const char *, double, const mine_sound_layout *, uint32_t,
                                     uintptr_t *);
                static const auto call = reinterpret_cast<Open>(
                    sound_symbol("_mine_host_sound_open_playback_uid"));
                const auto *layout = inputPointer<mine_sound_layout>(cpu, s.x[1]);
                auto *out = outputPointer<uint64_t>(cpu, s.x[3]);
                if (!call || (!layout && !s.x[2]) || !out) { s.x[0] = uint64_t(-1); setError(cpu, ENOTSUP); return; }
                uintptr_t stream = 0;
                const char *uid = optionalString(cpu, s.x[0]);
                auto open = [&] { return call(uid, doubleArgument(s, 0), layout, uint32_t(s.x[2]), &stream); };
                const int result = loaderDepth ? open() : cpu.withoutExecutionLock(open);
                if (!result) *out = cpu.internHostHandle(stream);
                s.x[0] = uint64_t(int64_t(result));
            });
        }},
        {"_mine_host_arm64_sound_control", [](Cpu &cpu, State &s) {
            marshal(cpu, s, -1, [&] {
                using Control = int (*)(uintptr_t, uint32_t, double, uint64_t *);
                static const auto call = reinterpret_cast<Control>(sound_symbol("_mine_host_sound_control"));
                auto *out = outputPointer<uint64_t>(cpu, s.x[2]);
                if (!call) { s.x[0] = uint64_t(-1); setError(cpu, ENOTSUP); return; }
                uint64_t value = 0;
                const uintptr_t stream = cpu.resolveHostHandle(s.x[0]);
                auto control = [&] { return call(stream, uint32_t(s.x[1]), doubleArgument(s, 0),
                                                 out ? &value : nullptr); };
                const int result = loaderDepth ? control() : cpu.withoutExecutionLock(control);
                if (!result && out) *out = value;
                s.x[0] = uint64_t(int64_t(result));
            });
        }},
        {"_mine_host_arm64_sound_device_uid", [](Cpu &cpu, State &s) {
            marshal(cpu, s, -1, [&] {
                using Uid = int (*)(uint32_t, char *, uint32_t *);
                static const auto call = reinterpret_cast<Uid>(sound_symbol("_mine_host_sound_device_uid"));
                auto *size = outputPointer<uint32_t>(cpu, s.x[2]);
                if (!call || !size) { s.x[0] = uint64_t(-1); setError(cpu, ENOTSUP); return; }
                uint32_t capacity = *size;
                char *bytes = s.x[1] && capacity ? static_cast<char *>(cpu.writable(s.x[1], capacity)) : nullptr;
                auto query = [&] { return call(uint32_t(s.x[0]), bytes, &capacity); };
                const int result = loaderDepth ? query() : cpu.withoutExecutionLock(query);
                cpu.write(s.x[2], &capacity, sizeof(capacity));
                s.x[0] = uint64_t(int64_t(result));
            });
        }},
        {"_mine_host_arm64_sound_device_for_uid", [](Cpu &cpu, State &s) {
            marshal(cpu, s, -1, [&] {
                using Lookup = int (*)(const char *, uint32_t *);
                static const auto call = reinterpret_cast<Lookup>(
                    sound_symbol("_mine_host_sound_device_for_uid"));
                auto *out = outputPointer<uint32_t>(cpu, s.x[1]);
                if (!call || !out) { s.x[0] = uint64_t(-1); setError(cpu, ENOTSUP); return; }
                uint32_t device = 0;
                const char *uid = optionalString(cpu, s.x[0]);
                auto query = [&] { return call(uid, &device); };
                const int result = loaderDepth ? query() : cpu.withoutExecutionLock(query);
                if (!result) *out = device;
                s.x[0] = uint64_t(int64_t(result));
            });
        }},
        {"_mine_host_arm64_sound_move", [](Cpu &cpu, State &s) {
            marshal(cpu, s, -1, [&] {
                using Move = int (*)(uintptr_t, const char *);
                static const auto call = reinterpret_cast<Move>(sound_symbol("_mine_host_sound_move"));
                if (!call) { s.x[0] = uint64_t(-1); setError(cpu, ENOTSUP); return; }
                const uintptr_t stream = cpu.resolveHostHandle(s.x[0]);
                const char *uid = optionalString(cpu, s.x[1]);
                auto move = [&] { return call(stream, uid); };
                s.x[0] = uint64_t(int64_t(loaderDepth ? move() : cpu.withoutExecutionLock(move)));
            });
        }},
        {"_mine_host_arm64_sound_file_decode", [](Cpu &cpu, State &s) {
            marshal(cpu, s, -1, [&] {
                using Decode = int (*)(const uint8_t *, uint64_t, mine_sound_pcm *);
                const auto call = reinterpret_cast<Decode>(
                    sound_file_symbol("_mine_host_sound_file_decode"));
                const uint64_t length = uint64_t(s.x[1]);
                auto *out = outputPointer<mine_sound_pcm>(cpu, s.x[2]);
                if (!call || !out) { s.x[0] = uint64_t(-1); setError(cpu, ENOTSUP); return; }
                const auto *bytes = length ? static_cast<const uint8_t *>(
                    cpu.readable(s.x[0], length))
                                          : nullptr;
                if (length && !bytes) { s.x[0] = uint64_t(-1); setError(cpu, EFAULT); return; }
                mine_sound_pcm value{};
                auto decode = [&] { return call(bytes, length, &value); };
                const int result = loaderDepth ? decode() : cpu.withoutExecutionLock(decode);
                if (!result) {
                    // Decoded samples are owned by the host `owner` handle until
                    // release. Copy them into an ARM block so the guest owns
                    // contiguous memory, then publish the guest block address.
                    uint64_t samples = 0;
                    if (value.samples && value.frame_count) {
                        const uint64_t sampleBytes = value.frame_count * value.channels *
                                                     sizeof(float);
                        if (sampleBytes <= (uint64_t{1} << 30)) {
                            samples = cpu.allocate(size_t(sampleBytes));
                            if (samples) {
                                std::memcpy(cpu.writable(samples, size_t(sampleBytes)),
                                            value.samples, size_t(sampleBytes));
                            }
                        }
                    }
                    value.samples = reinterpret_cast<const float *>(samples);
                    value.owner = cpu.internHostHandle(value.owner);
                    cpu.write(s.x[2], &value, sizeof(value));
                }
                s.x[0] = uint64_t(int64_t(result));
            });
        }},
        {"_mine_host_arm64_sound_file_release", [](Cpu &cpu, State &s) {
            using Release = void (*)(uintptr_t);
            const auto call = reinterpret_cast<Release>(
                sound_file_symbol("_mine_host_sound_file_release"));
            if (!call) return;
            call(cpu.resolveHostHandle(s.x[0]));
            cpu.releaseHostHandle(s.x[0]);
        }},
        {"_mine_host_arm64_sound_file_layout", [](Cpu &cpu, State &s) {
            marshal(cpu, s, -1, [&] {
                using Layout = int (*)(uintptr_t, mine_sound_layout *);
                const auto call = reinterpret_cast<Layout>(
                    sound_file_symbol("_mine_host_sound_file_layout"));
                auto *out = outputPointer<mine_sound_layout>(cpu, s.x[1]);
                if (!call || !out) { s.x[0] = uint64_t(-1); setError(cpu, ENOTSUP); return; }
                mine_sound_layout value{};
                const int result = call(cpu.resolveHostHandle(s.x[0]), &value);
                if (!result) cpu.write(s.x[1], &value, sizeof(value));
                s.x[0] = uint64_t(int64_t(result));
            });
        }},
        {"_mine_host_arm64_sound_file_timing", [](Cpu &cpu, State &s) {
            marshal(cpu, s, -1, [&] {
                using Timing = int (*)(uintptr_t, mine_sound_timing *);
                const auto call = reinterpret_cast<Timing>(
                    sound_file_symbol("_mine_host_sound_file_timing"));
                auto *out = outputPointer<mine_sound_timing>(cpu, s.x[1]);
                if (!call || !out) { s.x[0] = uint64_t(-1); setError(cpu, ENOTSUP); return; }
                mine_sound_timing value{};
                value.struct_size = sizeof(value);
                const int result = call(cpu.resolveHostHandle(s.x[0]), &value);
                if (!result) cpu.write(s.x[1], &value, sizeof(value));
                s.x[0] = uint64_t(int64_t(result));
            });
        }},
        // ---- PDF host bridge ----------------------------------------------
        // ---- WebKit helper protocol ----------------------------------------
        // WebKit's WKWebView reaches these through src/system/web.c. The session
        // fd and nonce stay plain scalars; the packet record is read out of ARM
        // memory and the body is passed as a validated caller-owned block.
        {"_mine_host_arm64_web_render", [](Cpu &cpu, State &s) { webRender(cpu,s,0); }},
        {"_mine_host_arm64_web_render_configured", [](Cpu &cpu, State &s) { webRender(cpu,s,uint32_t(s.x[6])); }},
        {"_mine_host_arm64_web_frame_receive", [](Cpu &cpu, State &s) {
            marshal(cpu, s, -1, [&] {
                using Receive = int (*)(int, mine_web_frame *);
                using Release = void (*)(uint64_t);
                const auto receive = reinterpret_cast<Receive>(pdf_symbol("_mine_host_web_frame_receive"));
                const auto release = reinterpret_cast<Release>(pdf_symbol("_mine_host_web_frame_release"));
                if (!receive || !release) { s.x[0] = uint64_t(-1); setError(cpu, ENOTSUP); return; }
                const uint64_t destination = s.x[1];
                if (!destination) { s.x[0] = uint64_t(-1); setError(cpu, EFAULT); return; }
                cpu.writable(destination, sizeof(mine_web_frame));
                mine_web_frame frame{};
                auto call = [&] { return receive(int(s.x[0]), &frame); };
                const int result = loaderDepth ? call() : cpu.withoutExecutionLock(call);
                if (!result) {
                    // No guest pointer survives the blocking receive. Mapping
                    // changes are rechecked before transferring token ownership.
                    try { cpu.write(destination, &frame, sizeof(frame)); }
                    catch (...) { release(frame.token); throw; }
                }
                s.x[0] = uint64_t(int64_t(result));
            });
        }},
        {"_mine_host_arm64_web_frame_retain", [](Cpu &cpu, State &s) {
            using Retain = int (*)(uint64_t);
            const auto retain = reinterpret_cast<Retain>(pdf_symbol("_mine_host_web_frame_retain"));
            if (!retain) { s.x[0] = uint64_t(-1); setError(cpu, ENOTSUP); return; }
            s.x[0] = uint64_t(int64_t(retain(s.x[0])));
        }},
        {"_mine_host_arm64_web_frame_release", [](Cpu &, State &s) {
            using Release = void (*)(uint64_t);
            if (const auto release = reinterpret_cast<Release>(pdf_symbol("_mine_host_web_frame_release")))
                release(s.x[0]);
        }},
        {"_mine_host_arm64_web_frame_draw", [](Cpu &cpu, State &s) {
            marshal(cpu, s, -1, [&] {
                using Draw = int (*)(const struct mine_web_frame_draw *);
                const auto draw = reinterpret_cast<Draw>(pdf_symbol("_mine_host_web_frame_draw"));
                if (!draw) { s.x[0] = uint64_t(-1); setError(cpu, ENOTSUP); return; }
                if (!s.x[0]) { s.x[0] = uint64_t(-1); setError(cpu, EFAULT); return; }
                struct mine_web_frame_draw record{};
                cpu.read(s.x[0], &record, sizeof(record));
                // Renderer/token are already shared opaque uint64 handles.
                // GPU submission consumes only this host-owned POD snapshot.
                auto submit = [&] { return draw(&record); };
                s.x[0] = uint64_t(int64_t(loaderDepth ? submit() : cpu.withoutExecutionLock(submit)));
            });
        }},
        {"_mine_host_arm64_web_session_open", [](Cpu &cpu, State &s) {
            marshal(cpu, s, -1, [&] {
                using Open = int (*)(int, int, const char *, uint32_t, int32_t *);
                const auto open = reinterpret_cast<Open>(pdf_symbol("_mine_host_web_session_open"));
                if (!open) { s.x[0] = uint64_t(-1); setError(cpu, ENOTSUP); return; }
                const char *directory = optionalString(cpu, s.x[2]);
                auto *child = outputPointer<int32_t>(cpu, s.x[4]);
                int32_t pid = 0;
                const int result = open(int(s.x[0]), int(s.x[1]), directory, uint32_t(s.x[3]),
                                        child ? &pid : nullptr);
                if (child) *child = pid;
                s.x[0] = uint64_t(int64_t(result));
            });
        }},
        {"_mine_host_arm64_web_session_write", [](Cpu &cpu, State &s) {
            marshal(cpu, s, -1, [&] {
                using Write = int (*)(int, const struct mine_web_session_packet *, const void *);
                const auto write = reinterpret_cast<Write>(
                    pdf_symbol("_mine_host_web_session_write"));
                const auto *packet = inputPointer<struct mine_web_session_packet>(cpu, s.x[1]);
                if (!write || !packet) { s.x[0] = uint64_t(-1); setError(cpu, ENOTSUP); return; }
                if (packet->length > MINE_WEB_SESSION_MAX_BODY) {
                    s.x[0] = uint64_t(-1); setError(cpu, EINVAL); return;
                }
                const void *body = packet->length ? cpu.readable(s.x[2], packet->length) : nullptr;
                if (packet->length && !body) { s.x[0] = uint64_t(-1); setError(cpu, EFAULT); return; }
                s.x[0] = uint64_t(int64_t(write(int(s.x[0]), packet, body)));
            });
        }},
        {"_mine_host_arm64_web_session_read", [](Cpu &cpu, State &s) {
            marshal(cpu, s, -1, [&] {
                using Read = int (*)(int, void *, size_t);
                const auto read = reinterpret_cast<Read>(pdf_symbol("_mine_host_web_session_read"));
                const uint64_t length = uint64_t(s.x[2]);
                if (!read) { s.x[0] = uint64_t(-1); setError(cpu, ENOTSUP); return; }
                void *buffer = length ? cpu.writable(s.x[1], length) : nullptr;
                auto receive = [&] { return read(int(s.x[0]), buffer, size_t(length)); };
                s.x[0] = uint64_t(int64_t(loaderDepth ? receive()
                                                      : cpu.withoutExecutionLock(receive)));
            });
        }},
        {"_mine_host_arm64_web_session_shutdown", [](Cpu &, State &s) {
            using Shutdown = void (*)(int);
            if (const auto shutdown = reinterpret_cast<Shutdown>(
                    pdf_symbol("_mine_host_web_session_shutdown")))
                shutdown(int(s.x[0]));
        }},
        {"_mine_host_arm64_web_session_close", [](Cpu &, State &s) {
            using Close = void (*)(int, int32_t);
            if (const auto close = reinterpret_cast<Close>(
                    pdf_symbol("_mine_host_web_session_close")))
                close(int(s.x[0]), int32_t(s.x[1]));
        }},
        {"_mine_host_arm64_pdf_open", [](Cpu &cpu, State &s) {
            marshal(cpu, s, -1, [&] {
                using Open = int (*)(const void *, size_t, mine_pdf_info *);
                const auto call = reinterpret_cast<Open>(pdf_symbol("_mine_host_pdf_open"));
                const size_t length = size_t(s.x[1]);
                auto *out = outputPointer<mine_pdf_info>(cpu, s.x[2]);
                if (!call || !out || !length) { s.x[0] = uint64_t(-1); setError(cpu, ENOTSUP); return; }
                const void *bytes = cpu.readable(s.x[0], length);
                mine_pdf_info value{};
                auto open = [&] { return call(bytes, length, &value); };
                const int result = loaderDepth ? open() : cpu.withoutExecutionLock(open);
                if (result >= 0) cpu.write(s.x[2], &value, sizeof(value));
                s.x[0] = uint64_t(int64_t(result));
            });
        }},
        {"_mine_host_arm64_pdf_source", [](Cpu &cpu, State &s) {
            marshal(cpu, s, -1, [&] {
                using Source = int (*)(const void *, size_t);
                const auto call = reinterpret_cast<Source>(pdf_symbol("_mine_host_pdf_source"));
                const size_t length = size_t(s.x[1]);
                if (!call || !length || length > MINE_PDF_MAX_BYTES) {
                    s.x[0] = uint64_t(-1); setError(cpu, EINVAL); return;
                }
                const void *bytes = cpu.readable(s.x[0], length);
                auto copy = [&] { return call(bytes, length); };
                s.x[0] = uint64_t(int64_t(loaderDepth ? copy() : cpu.withoutExecutionLock(copy)));
            });
        }},
        {"_mine_host_arm64_pdf_info", [](Cpu &cpu, State &s) {
            marshal(cpu, s, -1, [&] {
                using Info = int (*)(int, int, mine_pdf_info *);
                const auto call = reinterpret_cast<Info>(pdf_symbol("_mine_host_pdf_info"));
                auto *out = outputPointer<mine_pdf_info>(cpu, s.x[2]);
                if (!call || !out) { s.x[0] = uint64_t(-1); setError(cpu, ENOTSUP); return; }
                mine_pdf_info value{};
                auto inspect = [&] { return call(int(s.x[0]), int(s.x[1]), &value); };
                const int result = loaderDepth ? inspect() : cpu.withoutExecutionLock(inspect);
                if (!result) cpu.write(s.x[2], &value, sizeof(value));
                s.x[0] = uint64_t(int64_t(result));
            });
        }},
        {"_mine_host_arm64_pdf_render", [](Cpu &cpu, State &s) {
            marshal(cpu, s, -1, [&] {
                using Render = int (*)(int, int, int, int, uint32_t *);
                const auto call = reinterpret_cast<Render>(pdf_symbol("_mine_host_pdf_render"));
                const uint64_t width = uint64_t(s.x[2]), height = uint64_t(s.x[3]);
                if (!call) { s.x[0] = uint64_t(-1); setError(cpu, ENOTSUP); return; }
                if (!width || !height || width > MINE_PDF_MAX_SIDE || height > MINE_PDF_MAX_SIDE ||
                    width * height > MINE_PDF_MAX_PIXELS) {
                    s.x[0] = uint64_t(-1); setError(cpu, EINVAL); return;
                }
                auto *pixels = static_cast<uint32_t *>(
                    cpu.writable(s.x[4], size_t(width * height) * sizeof(uint32_t)));
                auto render = [&] { return call(int(s.x[0]), int(s.x[1]), int(width), int(height), pixels); };
                s.x[0] = uint64_t(int64_t(loaderDepth ? render() : cpu.withoutExecutionLock(render)));
            });
        }},
        {"_mine_host_arm64_pdf_render_box", [](Cpu &cpu, State &s) {
            marshal(cpu, s, -1, [&] {
                using Render = int (*)(int, int, int, int, int, uint32_t *);
                const auto call = reinterpret_cast<Render>(
                    pdf_symbol("_mine_host_pdf_render_box"));
                const uint64_t width = uint64_t(s.x[3]), height = uint64_t(s.x[4]);
                if (!call) { s.x[0] = uint64_t(-1); setError(cpu, ENOTSUP); return; }
                if (!width || !height || width > MINE_PDF_MAX_SIDE || height > MINE_PDF_MAX_SIDE ||
                    width * height > MINE_PDF_MAX_PIXELS) {
                    s.x[0] = uint64_t(-1); setError(cpu, EINVAL); return;
                }
                auto *pixels = static_cast<uint32_t *>(
                    cpu.writable(s.x[5], size_t(width * height) * sizeof(uint32_t)));
                auto render = [&] { return call(int(s.x[0]), int(s.x[1]), int(s.x[2]),
                                                int(width), int(height), pixels); };
                s.x[0] = uint64_t(int64_t(loaderDepth ? render() : cpu.withoutExecutionLock(render)));
            });
        }},
        {"_mine_host_arm64_pdf_text", [](Cpu &cpu, State &s) {
            marshal(cpu, s, -1, [&] {
                using Text = int (*)(int, int, size_t, size_t *);
                const auto call = reinterpret_cast<Text>(pdf_symbol("_mine_host_pdf_text"));
                auto *out = outputPointer<size_t>(cpu, s.x[3]);
                if (!call || !out) { s.x[0] = uint64_t(-1); setError(cpu, EINVAL); return; }
                size_t length = 0;
                auto extract = [&] { return call(int(s.x[0]), int(s.x[1]), size_t(s.x[2]), &length); };
                const int fd = loaderDepth ? extract() : cpu.withoutExecutionLock(extract);
                if (fd >= 0) cpu.write(s.x[3], &length, sizeof(length));
                s.x[0] = uint64_t(int64_t(fd));
            });
        }},
        {"_mine_host_arm64_pdf_close", [](Cpu &, State &s) {
            using Close = void (*)(int);
            if (const auto call = reinterpret_cast<Close>(pdf_symbol("_mine_host_pdf_close")))
                call(int(s.x[0]));
        }},
        {"_mine_host_arm64_office_text", [](Cpu &cpu, State &s) {
            marshal(cpu, s, -1, [&] {
                using Text = int (*)(int, int, size_t, size_t *);
                const auto call = reinterpret_cast<Text>(pdf_symbol("_mine_host_office_text"));
                auto *out = outputPointer<size_t>(cpu, s.x[3]);
                if (!call || !out) { s.x[0] = uint64_t(-1); setError(cpu, EINVAL); return; }
                size_t length = 0;
                auto extract = [&] { return call(int(s.x[0]), int(s.x[1]), size_t(s.x[2]), &length); };
                const int fd = loaderDepth ? extract() : cpu.withoutExecutionLock(extract);
                if (fd >= 0) cpu.write(s.x[3], &length, sizeof(length));
                s.x[0] = uint64_t(int64_t(fd));
            });
        }},
        // ---- status item host bridge ---------------------------------------
        {"_mine_host_arm64_status_open", [](Cpu &cpu, State &s) {
            using Open = void *(*)(void);
            const auto call = reinterpret_cast<Open>(status_symbol("_mine_host_status_open"));
            s.x[0] = call ? cpu.internHostHandle(reinterpret_cast<uintptr_t>(call())) : 0;
        }},
        {"_mine_host_arm64_status_update", [](Cpu &cpu, State &s) {
            marshal(cpu, s, -1, [&] {
                using Update = int (*)(void *, const void *, size_t);
                const auto call = reinterpret_cast<Update>(status_symbol("_mine_host_status_update"));
                const size_t length = size_t(s.x[2]);
                if (!call) { s.x[0] = uint64_t(-1); setError(cpu, ENOTSUP); return; }
                const void *json = length ? cpu.readable(s.x[1], length) : nullptr;
                const uint64_t handle = s.x[0];
                auto apply = [&] {
                    return call(reinterpret_cast<void *>(cpu.resolveHostHandle(handle)), json, length);
                };
                s.x[0] = uint64_t(int64_t(loaderDepth ? apply() : cpu.withoutExecutionLock(apply)));
            });
        }},
        {"_mine_host_arm64_status_event", [](Cpu &cpu, State &s) {
            marshal(cpu, s, -1, [&] {
                using Event = int (*)(void *, int64_t *);
                const auto call = reinterpret_cast<Event>(status_symbol("_mine_host_status_event"));
                auto *action = outputPointer<int64_t>(cpu, s.x[1]);
                if (!call) { s.x[0] = uint64_t(-1); setError(cpu, ENOTSUP); return; }
                const uint64_t handle = s.x[0];
                int64_t value = 0;
                auto receive = [&] {
                    return call(reinterpret_cast<void *>(cpu.resolveHostHandle(handle)),
                                action ? &value : nullptr);
                };
                const int result = loaderDepth ? receive() : cpu.withoutExecutionLock(receive);
                if (action) *action = value;
                s.x[0] = uint64_t(int64_t(result));
            });
        }},
        {"_mine_host_arm64_status_event_fd", [](Cpu &cpu, State &s) {
            using Fd = int (*)(void *);
            const auto call = reinterpret_cast<Fd>(status_symbol("_mine_host_status_event_fd"));
            s.x[0] = call ? uint64_t(int64_t(call(
                                 reinterpret_cast<void *>(cpu.resolveHostHandle(s.x[0])))))
                          : uint64_t(-1);
        }},
        {"_mine_host_arm64_status_close", [](Cpu &cpu, State &s) {
            using Close = void (*)(void *);
            const auto call = reinterpret_cast<Close>(status_symbol("_mine_host_status_close"));
            if (!call) return;
            call(reinterpret_cast<void *>(cpu.resolveHostHandle(s.x[0])));
            cpu.releaseHostHandle(s.x[0]);
        }},
        // ---- shared legacy/modern user notification transport -------------
        {"_mine_host_notification_open", [](Cpu &cpu, State &s) {
            marshal(cpu, s, MINE_NOTIFY_INVALID, [&] {
                static const auto open = reinterpret_cast<decltype(&mine_host_notification_open)>(
                    user_notification_symbol("_mine_host_notification_open"));
                static const auto close = reinterpret_cast<decltype(&mine_host_notification_close)>(
                    user_notification_symbol("_mine_host_notification_close"));
                const uint64_t output = s.x[0], capsAddress = s.x[1], fdAddress = s.x[2];
                if (!output || !capsAddress || !fdAddress) { s.x[0] = MINE_NOTIFY_INVALID; return; }
                cpu.writable(output, sizeof(uint64_t));
                cpu.writable(capsAddress, sizeof(uint32_t));
                cpu.writable(fdAddress, sizeof(int32_t));
                uint64_t token = 0;
                uint32_t capabilities = 0;
                int32_t fd = -1;
                cpu.write(output, &token, sizeof(token));
                cpu.write(capsAddress, &capabilities, sizeof(capabilities));
                cpu.write(fdAddress, &fd, sizeof(fd));
                if (!open || !close) { s.x[0] = MINE_NOTIFY_UNAVAILABLE; return; }
                void *native = nullptr;
                auto perform = [&] { return open(&native, &capabilities, &fd); };
                const int32_t result = loaderDepth ? perform() : cpu.withoutExecutionLock(perform);
                std::unique_ptr<void, decltype(close)> owner(native, close);
                // Another guest thread may have unmapped output memory while
                // GDBus waited. Revalidate all outputs before publishing a token.
                cpu.writable(output, sizeof(token));
                cpu.writable(capsAddress, sizeof(capabilities));
                cpu.writable(fdAddress, sizeof(fd));
                if (result == MINE_NOTIFY_OK) token = cpu.storeAsset(owner.release(), close);
                cpu.write(output, &token, sizeof(token));
                cpu.write(capsAddress, &capabilities, sizeof(capabilities));
                cpu.write(fdAddress, &fd, sizeof(fd));
                s.x[0] = uint32_t(result);
            });
        }},
        {"_mine_host_notification_close", [](Cpu &cpu, State &s) {
            static const auto close = reinterpret_cast<decltype(&mine_host_notification_close)>(
                user_notification_symbol("_mine_host_notification_close"));
            auto *session = cpu.findAsset(s.x[0], close);
            if (!session) return;
            std::shared_ptr<void> owner = session->owner;
            cpu.closeAsset(s.x[0], close);
            auto release = [&] { owner.reset(); };
            if (loaderDepth) release(); else cpu.withoutExecutionLock(release);
        }},
        {"_mine_host_notification_send", [](Cpu &cpu, State &s) {
            sendNotification(cpu, s, 0);
        }},
        {"_mine_host_notification_send_media", [](Cpu &cpu, State &s) {
            sendNotification(cpu, s, 2);
        }},
        {"_mine_host_notification_send_delivery", [](Cpu &cpu, State &s) {
            sendNotification(cpu, s, 4);
        }},
        {"_mine_host_notification_remove", [](Cpu &cpu, State &s) {
            static const auto close = reinterpret_cast<decltype(&mine_host_notification_close)>(
                user_notification_symbol("_mine_host_notification_close"));
            static const auto remove = reinterpret_cast<decltype(&mine_host_notification_remove)>(
                user_notification_symbol("_mine_host_notification_remove"));
            auto *session = cpu.findAsset(s.x[0], close);
            if (!session) { s.x[0] = MINE_NOTIFY_INVALID; return; }
            if (!remove) { s.x[0] = MINE_NOTIFY_UNAVAILABLE; return; }
            std::shared_ptr<void> owner = session->owner;
            const uint32_t identifier = uint32_t(s.x[1]);
            auto perform = [&] { const int32_t result = remove(owner.get(), identifier); owner.reset(); return result; };
            s.x[0] = uint32_t(loaderDepth ? perform() : cpu.withoutExecutionLock(perform));
        }},
        {"_mine_host_notification_next", [](Cpu &cpu, State &s) {
            marshal(cpu, s, -1, [&] {
                static const auto close = reinterpret_cast<decltype(&mine_host_notification_close)>(
                    user_notification_symbol("_mine_host_notification_close"));
                static const auto next = reinterpret_cast<decltype(&mine_host_notification_next)>(
                    user_notification_symbol("_mine_host_notification_next"));
                auto *session = cpu.findAsset(s.x[0], close);
                if (!session || !s.x[1]) { s.x[0] = UINT64_MAX; setError(cpu, EINVAL); return; }
                if (!next) { s.x[0] = UINT64_MAX; setError(cpu, ENOTSUP); return; }
                const uint64_t output = s.x[1];
                cpu.writable(output, sizeof(mine_notification_event));
                std::shared_ptr<void> owner = session->owner;
                mine_notification_event event{};
                auto perform = [&] { const int32_t result = next(owner.get(), &event); owner.reset(); return result; };
                const int32_t result = loaderDepth ? perform() : cpu.withoutExecutionLock(perform);
                if (result > 0) cpu.write(output, &event, sizeof(event));
                s.x[0] = uint64_t(int64_t(result));
            });
        }},
        // ---- workspace extras ---------------------------------------------
        // src/system/workspace.c is shared; these entries cover the symbols the
        // AppKit sources additionally reach. Results the shared adapter
        // allocates in the x86_64 allocator are copied into ARM blocks.
        {"_mine_host_arm64_workspace_icon", [](Cpu &cpu, State &s) {
            marshal(cpu, s, -1, [&] {
                using Icon = int (*)(const char *, int, void **, size_t *);
                const auto icon = reinterpret_cast<Icon>(workspace_symbol("_mine_host_workspace_icon"));
                if (!icon) { s.x[0] = uint64_t(-1); setError(cpu, ENOTSUP); return; }
                void *png = nullptr;
                size_t length = 0;
                const char *value = optionalString(cpu, s.x[0]);
                auto query = [&] { return icon(value, int(s.x[1]), &png, &length); };
                const int error = loaderDepth ? query() : cpu.withoutExecutionLock(query);
                if (error) { s.x[0] = uint64_t(int64_t(error)); return; }
                const uint64_t block = length ? cpu.allocate(length) : 0;
                if (length && !block) { guest_free(png); s.x[0] = uint64_t(-1); setError(cpu, ENOMEM); return; }
                if (length) std::memcpy(cpu.writable(block, length), png, length);
                guest_free(png);
                if (s.x[2]) cpu.write(s.x[2], &block, sizeof(block));
                if (s.x[3]) cpu.write(s.x[3], &length, sizeof(length));
                s.x[0] = 0;
            });
        }},
        {"_mine_host_arm64_workspace_open", [](Cpu &cpu, State &s) {
            marshal(cpu, s, -1, [&] {
                using Open = int (*)(const char *);
                const auto open = reinterpret_cast<Open>(workspace_symbol("_mine_host_workspace_open"));
                if (!open) { s.x[0] = uint64_t(-1); setError(cpu, ENOTSUP); return; }
                const char *uri = optionalString(cpu, s.x[0]);
                auto apply = [&] { return open(uri); };
                s.x[0] = uint64_t(int64_t(loaderDepth ? apply() : cpu.withoutExecutionLock(apply)));
            });
        }},
        {"_mine_host_arm64_workspace_reveal", [](Cpu &cpu, State &s) {
            marshal(cpu, s, -1, [&] {
                using Reveal = int (*)(const char *const *, size_t);
                const auto reveal = reinterpret_cast<Reveal>(
                    workspace_symbol("_mine_host_workspace_reveal"));
                if (!reveal) { s.x[0] = uint64_t(-1); setError(cpu, ENOTSUP); return; }
                const size_t count = size_t(s.x[1]);
                std::vector<const char *> uris;
                for (size_t i = 0; i < count; ++i) {
                    if (i > 4096) { s.x[0] = uint64_t(-1); setError(cpu, EINVAL); return; }
                    uint64_t address = 0;
                    cpu.read(s.x[0] + i * sizeof(uint64_t), &address, sizeof(address));
                    uris.push_back(address ? cpu.cString(address).data() : nullptr);
                }
                auto apply = [&] { return reveal(uris.empty() ? nullptr : uris.data(), uris.size()); };
                s.x[0] = uint64_t(int64_t(loaderDepth ? apply() : cpu.withoutExecutionLock(apply)));
            });
        }},
        {"_mine_host_arm64_workspace_trash", [](Cpu &cpu, State &s) {
            marshal(cpu, s, -1, [&] {
                using Trash = int (*)(const char *);
                const auto trash = reinterpret_cast<Trash>(workspace_symbol("_mine_host_workspace_trash"));
                if (!trash) { s.x[0] = uint64_t(-1); setError(cpu, ENOTSUP); return; }
                const char *path = optionalString(cpu, s.x[0]);
                auto apply = [&] { return trash(path); };
                s.x[0] = uint64_t(int64_t(loaderDepth ? apply() : cpu.withoutExecutionLock(apply)));
            });
        }},
        {"_mine_host_arm64_workspace_eject", [](Cpu &cpu, State &s) {
            marshal(cpu, s, -1, [&] {
                using Eject = int (*)(const char *, int);
                const auto eject = reinterpret_cast<Eject>(workspace_symbol("_mine_host_workspace_eject"));
                if (!eject) { s.x[0] = uint64_t(-1); setError(cpu, ENOTSUP); return; }
                const char *path = optionalString(cpu, s.x[0]);
                auto apply = [&] { return eject(path, int(s.x[1])); };
                s.x[0] = uint64_t(int64_t(loaderDepth ? apply() : cpu.withoutExecutionLock(apply)));
            });
        }},
        {"_mine_host_arm64_workspace_monitor_open", [](Cpu &cpu, State &s) {
            using Open = void *(*)(void);
            const auto open = reinterpret_cast<Open>(workspace_symbol("_mine_host_workspace_monitor_open"));
            s.x[0] = open ? cpu.internHostHandle(reinterpret_cast<uintptr_t>(open())) : 0;
        }},
        {"_mine_host_arm64_workspace_monitor_poll", [](Cpu &cpu, State &s) {
            using Poll = unsigned (*)(void *);
            const auto poll = reinterpret_cast<Poll>(workspace_symbol("_mine_host_workspace_monitor_poll"));
            s.x[0] = poll ? uint64_t(poll(
                               reinterpret_cast<void *>(cpu.resolveHostHandle(s.x[0]))))
                          : 0;
        }},
        {"_mine_host_arm64_workspace_monitor_take_unmount", [](Cpu &cpu, State &s) {
            marshal(cpu, s, -1, [&] {
                using Take = int (*)(void *, char **, char **);
                const auto take = reinterpret_cast<Take>(
                    workspace_symbol("_mine_host_workspace_monitor_take_unmount"));
                if (!take) { s.x[0] = uint64_t(-1); setError(cpu, ENOTSUP); return; }
                char *path = nullptr, *name = nullptr;
                auto apply = [&] {
                    return take(reinterpret_cast<void *>(cpu.resolveHostHandle(s.x[0])),
                                &path, &name);
                };
                const int error = loaderDepth ? apply() : cpu.withoutExecutionLock(apply);
                // Both strings and the monitor's own storage belong to the
                // x86_64 allocator; copy them out and release the originals.
                uint64_t pathBlock = 0, nameBlock = 0;
                if (!error) {
                    if (path) {
                        const size_t length = std::strlen(path) + 1;
                        pathBlock = cpu.allocate(length);
                        if (pathBlock) std::memcpy(cpu.writable(pathBlock, length), path, length);
                    }
                    if (name) {
                        const size_t length = std::strlen(name) + 1;
                        nameBlock = cpu.allocate(length);
                        if (nameBlock) std::memcpy(cpu.writable(nameBlock, length), name, length);
                    }
                }
                if (path) guest_free(path);
                if (name) guest_free(name);
                if (!error) {
                    if (s.x[1]) cpu.write(s.x[1], &pathBlock, sizeof(pathBlock));
                    if (s.x[2]) cpu.write(s.x[2], &nameBlock, sizeof(nameBlock));
                }
                s.x[0] = uint64_t(int64_t(error));
            });
        }},
        {"_mine_host_arm64_workspace_monitor_close", [](Cpu &cpu, State &s) {
            using Close = void (*)(void *);
            const auto close = reinterpret_cast<Close>(
                workspace_symbol("_mine_host_workspace_monitor_close"));
            if (!close) return;
            close(reinterpret_cast<void *>(cpu.resolveHostHandle(s.x[0])));
            cpu.releaseHostHandle(s.x[0]);
        }},
        {"_mine_host_arm64_workspace_spaces_open", [](Cpu &cpu, State &s) {
            using Open = void *(*)(void);
            const auto open = reinterpret_cast<Open>(workspace_symbol("_mine_host_workspace_spaces_open"));
            s.x[0] = open ? cpu.internHostHandle(reinterpret_cast<uintptr_t>(open())) : 0;
        }},
        {"_mine_host_arm64_workspace_spaces_fd", [](Cpu &cpu, State &s) {
            using Fd = int (*)(void *);
            const auto fd = reinterpret_cast<Fd>(workspace_symbol("_mine_host_workspace_spaces_fd"));
            s.x[0] = fd ? uint64_t(int64_t(fd(
                             reinterpret_cast<void *>(cpu.resolveHostHandle(s.x[0])))))
                        : uint64_t(-1);
        }},
        {"_mine_host_arm64_workspace_spaces_close", [](Cpu &cpu, State &s) {
            using Close = void (*)(void *);
            const auto close = reinterpret_cast<Close>(
                workspace_symbol("_mine_host_workspace_spaces_close"));
            if (!close) return;
            close(reinterpret_cast<void *>(cpu.resolveHostHandle(s.x[0])));
            cpu.releaseHostHandle(s.x[0]);
        }},
        // Independent Wayland queries run without the execution lock. Only
        // the visitor runs translated code, on a copied record.
        {"_mine_host_arm64_visit_displays", [](Cpu &cpu, State &s) {
            marshal(cpu, s, -1, [&] {
                using Visit = int (*)(mine_display_visitor, void *);
                static const auto visit = reinterpret_cast<Visit>(displays_symbol("_mine_host_visit_displays"));
                if (!visit) { s.x[0] = uint64_t(-1); setError(cpu, ENOTSUP); return; }
                const auto collect = s.x[0] ? collectDisplayRecord<mine_display_info> : nullptr;
                std::vector<mine_display_info> records;
                auto query = [&] { return visit(collect, &records); };
                const int result = loaderDepth ? query() : cpu.withoutExecutionLock(query);
                if (!result) deliverDisplayRecords(cpu, records, s.x[0], s.x[1]);
                s.x[0] = uint64_t(int64_t(result));
            });
        }},
        {"_mine_host_arm64_visit_display_timings", [](Cpu &cpu, State &s) {
            marshal(cpu, s, -1, [&] {
                using Visit = int (*)(uint32_t, mine_display_timing_visitor, void *);
                static const auto visit = reinterpret_cast<Visit>(
                    displays_symbol("_mine_host_visit_display_timings"));
                if (!visit) { s.x[0] = uint64_t(-1); setError(cpu, ENOTSUP); return; }
                const uint32_t id = s.x[0];
                const auto collect = s.x[1] ? collectDisplayRecord<mine_display_timing> : nullptr;
                std::vector<mine_display_timing> records;
                auto query = [&] { return visit(id, collect, &records); };
                const int result = loaderDepth ? query() : cpu.withoutExecutionLock(query);
                if (!result) deliverDisplayRecords(cpu, records, s.x[1], s.x[2]);
                s.x[0] = uint64_t(int64_t(result));
            });
        }},
        {"_mine_host_arm64_get_display_mode", [](Cpu &cpu, State &s) {
            marshal(cpu, s, -1, [&] {
                using Mode = int (*)(uint32_t, mine_display_mode_info *);
                static const auto mode = reinterpret_cast<Mode>(
                    displays_symbol("_mine_host_get_display_mode"));
                if (!mode || !s.x[1]) { s.x[0] = uint64_t(-1); setError(cpu, ENOTSUP); return; }
                const uint32_t id = s.x[0];
                const uint64_t output = s.x[1];
                mine_display_mode_info value{};
                cpu.read(output, &value.struct_size, sizeof(value.struct_size));
                const auto size = value.struct_size;
                if (size != sizeof(value) && size != MINE_DISPLAY_MODE_INFO_V1_SIZE) {
                    s.x[0] = uint64_t(-1);
                    return;
                }
                cpu.writable(output, size);
                auto query = [&] { return mode(id, &value); };
                const int result = loaderDepth ? query() : cpu.withoutExecutionLock(query);
                if (!result) cpu.write(output, &value, size);
                s.x[0] = uint64_t(int64_t(result));
            });
        }},
        {"_mine_host_arm64_copy_display_presentation", [](Cpu &cpu, State &s) {
            marshal(cpu, s, -1, [&] {
                using Sample = int (*)(uint32_t, mine_display_presentation *);
                static const auto sample = reinterpret_cast<Sample>(
                    displays_symbol("_mine_host_copy_display_presentation"));
                const auto output = s.x[1];
                mine_display_presentation value{};
                cpu.writable(output, sizeof(value));
                const int result = sample(uint32_t(s.x[0]), &value);
                if (!result) cpu.write(output, &value, sizeof(value));
                s.x[0] = uint64_t(int64_t(result));
            });
        }},
        {"_mine_host_arm64_display_brightness", [](Cpu &cpu, State &s) {
            marshal(cpu, s, -1, [&] {
                using Brightness = int (*)(float *);
                const auto brightness = reinterpret_cast<Brightness>(
                    displays_symbol("_mine_host_display_brightness"));
                auto *out = outputPointer<float>(cpu, s.x[0]);
                if (!brightness || !out) { s.x[0] = uint64_t(-1); setError(cpu, ENOTSUP); return; }
                float value = 0;
                const int result = brightness(&value);
                if (!result) *out = value;
                s.x[0] = uint64_t(int64_t(result));
            });
        }},
        {"_mine_host_arm64_copy_display_uuid", [](Cpu &cpu, State &s) {
            marshal(cpu, s, -1, [&] {
                using Copy = int (*)(uint32_t, uint8_t *);
                static const auto copy = reinterpret_cast<Copy>(displays_symbol("_mine_host_copy_display_uuid"));
                const uint32_t id = s.x[0];
                const uint64_t output = s.x[1];
                if (!copy || !output) { s.x[0] = uint64_t(-1); return; }
                std::array<uint8_t, 16> bytes;
                cpu.writable(output, bytes.size());
                auto query = [&] { return copy(id, bytes.data()); };
                const int result = loaderDepth ? query() : cpu.withoutExecutionLock(query);
                if (!result) cpu.write(output, bytes.data(), bytes.size());
                s.x[0] = uint64_t(int64_t(result));
            });
        }},
        {"_mine_host_arm64_find_display_uuid", [](Cpu &cpu, State &s) {
            marshal(cpu, s, 0, [&] {
                using Find = uint32_t (*)(const uint8_t *);
                static const auto find = reinterpret_cast<Find>(displays_symbol("_mine_host_find_display_uuid"));
                if (!find || !s.x[0]) { s.x[0] = 0; return; }
                std::array<uint8_t, 16> bytes;
                cpu.read(s.x[0], bytes.data(), bytes.size());
                auto query = [&] { return find(bytes.data()); };
                s.x[0] = loaderDepth ? query() : cpu.withoutExecutionLock(query);
            });
        }},
        {"_mine_host_arm64_screen_pick_color", [](Cpu &cpu, State &s) {
            marshal(cpu, s, -1, [&] {
                using Picker = int (*)(double *);
                static const auto pick = reinterpret_cast<Picker>(displays_symbol("_mine_host_screen_pick_color"));
                if (!pick || !s.x[0]) { s.x[0] = uint64_t(-1); return; }
                double rgb[3];
                const uint64_t output = s.x[0];
                cpu.writable(output, sizeof(rgb));
                auto choose = [&] { return pick(rgb); };
                const int result = loaderDepth ? choose() : cpu.withoutExecutionLock(choose);
                if (!result) cpu.write(output, rgb, sizeof(rgb));
                s.x[0] = uint64_t(int64_t(result));
            });
        }},
        // ---- running applications ------------------------------------------
        {"_mine_host_arm64_visit_running_apps", [](Cpu &cpu, State &s) {
            marshal(cpu, s, 0, [&] {
                using Visit = void (*)(mine_app_visitor, void *);
                const auto visit = reinterpret_cast<Visit>(
                    app_discovery_symbol("_mine_host_visit_running_apps"));
                if (!visit) { setError(cpu, ENOTSUP); return; }
                struct Relay {
                    Cpu &cpu;
                    uint64_t entry;
                    uint64_t context;
                    int forward(const char *bundle, int pid) {
                        const size_t length = std::strlen(bundle) + 1;
                        const uint64_t text_ = cpu.allocate(length);
                        if (!text_) return 0;
                        std::memcpy(cpu.writable(text_, length), bundle, length);
                        const std::array<uint64_t, 3> arguments{text_, uint64_t(int64_t(pid)), context};
                        const int keep = int(cpu.call(entry, arguments));
                        cpu.release(text_);
                        return keep;
                    }
                } relay{cpu, s.x[0], s.x[1]};
                visit([](const char *bundle, int pid, void *context) {
                    return static_cast<Relay *>(context)->forward(bundle, pid);
                }, &relay);
            });
        }},
        {"_mine_host_arm64_app_start_ticks", [](Cpu &cpu, State &s) {
            using Ticks = uint64_t (*)(int);
            const auto ticks = reinterpret_cast<Ticks>(
                app_discovery_symbol("_mine_host_app_start_ticks"));
            s.x[0] = ticks ? ticks(int(s.x[0])) : 0;
        }},
        {"_mine_host_arm64_app_terminate", [](Cpu &cpu, State &s) {
            const auto terminate = reinterpret_cast<decltype(&mine_app_terminate)>(
                app_discovery_symbol("_mine_host_app_terminate"));
            const auto call = [&, pid = int(s.x[0]), start = s.x[1], wait = int(s.x[2])] {
                return terminate(pid, start, wait);
            };
            s.x[0] = s.x[2] ? cpu.withoutExecutionLock(call) : call();
        }},
        // ---- clipboard ------------------------------------------------------
        {"_mine_host_arm64_clipboard_set", [](Cpu &cpu, State &s) {
            marshal(cpu, s, -1, [&] {
                using Set = int64_t (*)(const struct mine_clip_entry *, size_t, int64_t);
                const auto set = reinterpret_cast<Set>(pasteboard_symbol("_mine_host_clipboard_set"));
                const size_t count = size_t(s.x[1]);
                if (!set) { s.x[0] = uint64_t(-1); setError(cpu, ENOTSUP); return; }
                std::vector<struct mine_clip_entry> entries;
                std::vector<std::string> mimes;
                entries.resize(count);
                mimes.reserve(count);
                for (size_t i = 0; i < count; ++i) {
                    if (i > 4096) { s.x[0] = uint64_t(-1); setError(cpu, EINVAL); return; }
                    struct mine_clip_entry entry{};
                    cpu.read(s.x[0] + i * sizeof(entry), &entry, sizeof(entry));
                    mimes.emplace_back(entry.mime
                                           ? cpu.cString(reinterpret_cast<uint64_t>(entry.mime)).data()
                                           : "");
                    entries[i].mime = mimes.back().c_str();
                    entries[i].length = entry.length;
                    entries[i].data = entry.length
                        ? cpu.readable(reinterpret_cast<uint64_t>(entry.data), entry.length)
                        : nullptr;
                }
                auto apply = [&] { return set(entries.empty() ? nullptr : entries.data(),
                                              entries.size(), int64_t(s.x[2])); };
                s.x[0] = uint64_t(loaderDepth ? apply() : cpu.withoutExecutionLock(apply));
            });
        }},
        {"_mine_host_arm64_clipboard_read", [](Cpu &cpu, State &s) {
            marshal(cpu, s, -1, [&] {
                using Read = int64_t (*)(const char *, void **, size_t *);
                const auto read = reinterpret_cast<Read>(pasteboard_symbol("_mine_host_clipboard_read"));
                if (!read) { s.x[0] = uint64_t(-1); setError(cpu, ENOTSUP); return; }
                std::string mime = s.x[0] ? cpu.cString(s.x[0]).data() : std::string{};
                void *bytes = nullptr;
                size_t length = 0;
                auto query = [&] { return read(mime.c_str(), &bytes, &length); };
                const int64_t result = loaderDepth ? query() : int64_t(cpu.withoutExecutionLock(query));
                const uint64_t block = result >= 0 && length ? cpu.allocate(length) : 0;
                if (length && !block) { if (bytes) guest_free(bytes); s.x[0] = uint64_t(-1); return; }
                if (length) std::memcpy(cpu.writable(block, length), bytes, length);
                if (bytes) guest_free(bytes);
                if (s.x[1]) cpu.write(s.x[1], &block, sizeof(block));
                if (s.x[2]) cpu.write(s.x[2], &length, sizeof(length));
                s.x[0] = uint64_t(result);
            });
        }},
        // ---- image decode ---------------------------------------------------
        // Session pointers are opaque. Codec frame IDs and packet correlation
        // tokens are integers shared with the render and compression backends.
        {"_mine_host_arm64_decode_cpu_maps", [](Cpu &, State &s) {
            using Maps = uint64_t (*)(void);
            static const auto maps = reinterpret_cast<Maps>(decode_symbol("_mine_host_decode_cpu_maps"));
            s.x[0] = maps ? maps() : 0;
        }},
        {"_mine_host_arm64_decode_create", [](Cpu &cpu, State &s) {
            createDecoder(cpu, s, MINE_DECODE_OUTPUT_DEFAULT);
        }},
        {"_mine_host_arm64_decode_create_gl", [](Cpu &cpu, State &s) {
            createDecoder(cpu, s, MINE_DECODE_OUTPUT_GL);
        }},
        {"_mine_host_arm64_decode_create_metal", [](Cpu &cpu, State &s) {
            createDecoder(cpu, s, MINE_DECODE_OUTPUT_METAL);
        }},
        {"_mine_host_arm64_decode_create_video", [](Cpu &cpu, State &s) {
            createDecoder(cpu, s, -1);
        }},
        {"_mine_host_arm64_decode_destroy", [](Cpu &cpu, State &s) {
            if (cpu.process_.videoDecoders.erase(s.x[0])) cpu.releaseHostHandle(s.x[0]);
        }},
        {"_mine_host_arm64_decode_send", [](Cpu &cpu, State &s) {
            marshal(cpu, s, -1, [&] {
                using Send = int (*)(uintptr_t, const uint8_t *, uint32_t, int64_t, int64_t,
                                     uint64_t);
                static const auto send = reinterpret_cast<Send>(decode_symbol("_mine_host_decode_send"));
                const uint32_t length = uint32_t(s.x[2]);
                if (!send) { s.x[0] = uint64_t(-1); setError(cpu, ENOTSUP); return; }
                const auto *data = length ? static_cast<const uint8_t *>(
                    cpu.readable(s.x[1], length))
                                          : nullptr;
                const auto session = decoderSession(cpu, s.x[0]);
                auto push = [&] {
                    return send(reinterpret_cast<uintptr_t>(session.get()), data, length, int64_t(s.x[3]),
                                int64_t(s.x[4]), uint64_t(s.x[5]));
                };
                s.x[0] = uint64_t(int64_t(loaderDepth ? push() : cpu.withoutExecutionLock(push)));
            });
        }},
        {"_mine_host_arm64_decode_receive", [](Cpu &cpu, State &s) {
            marshal(cpu, s, -1, [&] {
                using Receive = int (*)(uintptr_t, mine_decode_image *);
                static const auto receive = reinterpret_cast<Receive>(
                    decode_symbol("_mine_host_decode_receive"));
                auto *out = outputPointer<mine_decode_image>(cpu, s.x[1]);
                if (!receive || !out) { s.x[0] = uint64_t(-1); setError(cpu, ENOTSUP); return; }
                mine_decode_image value{};
                const auto session = decoderSession(cpu, s.x[0]);
                auto pull = [&] { return receive(reinterpret_cast<uintptr_t>(session.get()), &value); };
                const int result = loaderDepth ? pull() : cpu.withoutExecutionLock(pull);
                if (!result) {
                    try {
                        cpu.mapDecodePlanes(value, true);
                    } catch (...) {
                        const auto release = reinterpret_cast<void (*)(uintptr_t)>(
                            decode_symbol("_mine_host_decode_image_release"));
                        release(value.frame);
                        throw;
                    }
                }
                cpu.write(s.x[1], &value, sizeof(value));
                s.x[0] = uint64_t(int64_t(result));
            });
        }},
        {"_mine_host_arm64_decode_receive_surface", [](Cpu &cpu, State &s) {
            marshal(cpu, s, -1, [&] {
                using Receive = int (*)(uintptr_t, mine_decode_image *);
                static const auto receive = reinterpret_cast<Receive>(
                    decode_symbol("_mine_host_decode_receive_surface"));
                auto *out = outputPointer<mine_decode_image>(cpu, s.x[1]);
                if (!receive || !out) { s.x[0] = uint64_t(-1); setError(cpu, ENOTSUP); return; }
                mine_decode_image value{};
                const auto session = decoderSession(cpu, s.x[0]);
                auto pull = [&] { return receive(reinterpret_cast<uintptr_t>(session.get()), &value); };
                const int result = loaderDepth ? pull() : cpu.withoutExecutionLock(pull);
                cpu.write(s.x[1], &value, sizeof(value));
                s.x[0] = uint64_t(int64_t(result));
            });
        }},
        {"_mine_host_arm64_decode_image_copy_packed", [](Cpu &cpu, State &s) {
            marshal(cpu, s, MINE_DECODE_INVALID, [&] {
                static const auto copy = reinterpret_cast<decltype(&mine_decode_image_copy_packed)>(
                    decode_symbol("_mine_host_decode_image_copy_packed"));
                const uint64_t capacity = s.x[4];
                void *data = s.x[2] && capacity ? cpu.writable(s.x[2], capacity) : nullptr;
                s.x[0] = copy(s.x[0], uint32_t(s.x[1]), data, uint32_t(s.x[3]), capacity);
            });
        }},
        {"_mine_host_arm64_decode_image_map", [](Cpu &cpu, State &s) {
            marshal(cpu, s, -1, [&] {
                using Map = int (*)(uintptr_t, mine_decode_image *, uint32_t);
                static const auto map = reinterpret_cast<Map>(decode_symbol("_mine_host_decode_image_map"));
                auto *out = outputPointer<mine_decode_image>(cpu, s.x[1]);
                if (!map || !out) { s.x[0] = uint64_t(-1); setError(cpu, ENOTSUP); return; }
                mine_decode_image value{};
                const int result = map(s.x[0], &value, uint32_t(s.x[2]));
                if (!result) cpu.mapDecodePlanes(value, !(s.x[2] & 1));
                cpu.write(s.x[1], &value, sizeof(value));
                s.x[0] = uint64_t(int64_t(result));
            });
        }},
        {"_mine_host_arm64_decode_image_info", [](Cpu &cpu, State &s) {
            marshal(cpu, s, -1, [&] {
                using Info = int (*)(uintptr_t, mine_decode_image *);
                static const auto info = reinterpret_cast<Info>(decode_symbol("_mine_host_decode_image_info"));
                auto *out = outputPointer<mine_decode_image>(cpu, s.x[1]);
                if (!info || !out) { s.x[0] = uint64_t(-1); setError(cpu, ENOTSUP); return; }
                mine_decode_image value{};
                const int result = info(s.x[0], &value);
                if (!result) cpu.mapDecodePlanes(value, false);
                cpu.write(s.x[1], &value, sizeof(value));
                s.x[0] = uint64_t(int64_t(result));
            });
        }},
        {"_mine_host_arm64_decode_image_hardware", [](Cpu &, State &s) {
            using Hardware = int (*)(uintptr_t);
            static const auto hardware = reinterpret_cast<Hardware>(
                decode_symbol("_mine_host_decode_image_hardware"));
            s.x[0] = hardware ? uint64_t(int64_t(hardware(s.x[0])))
                              : uint64_t(0);
        }},
        {"_mine_host_arm64_decode_image_release", [](Cpu &cpu, State &s) {
            using Release = void (*)(uintptr_t);
            static const auto release = reinterpret_cast<Release>(
                decode_symbol("_mine_host_decode_image_release"));
            cpu.unmapVideoBuffers(cpu.process_.decodePlanes, s.x[0]);
            if (release) release(s.x[0]);
        }},
        {"_mine_host_arm64_decode_transfer_stats", [](Cpu &cpu, State &s) {
            marshal(cpu, s, 0, [&] {
                using Stats = void (*)(uint64_t *, uint64_t *, uint64_t *, uint64_t *, uint64_t *);
                static const auto stats = reinterpret_cast<Stats>(
                    decode_symbol("_mine_host_decode_transfer_stats"));
                if (!stats) { setError(cpu, ENOTSUP); return; }
                uint64_t values[5] = {0, 0, 0, 0, 0};
                stats(s.x[0] ? &values[0] : nullptr, s.x[1] ? &values[1] : nullptr,
                      s.x[2] ? &values[2] : nullptr, s.x[3] ? &values[3] : nullptr,
                      s.x[4] ? &values[4] : nullptr);
                for (int i = 0; i < 5; ++i)
                    if (s.x[i]) cpu.write(s.x[i], &values[i], sizeof(uint64_t));
            });
        }},
        {"_mine_host_arm64_decode_drain", [](Cpu &cpu, State &s) {
            using Drain = int (*)(uintptr_t);
            static const auto drain = reinterpret_cast<Drain>(decode_symbol("_mine_host_decode_drain"));
            s.x[0] = drain ? uint64_t(int64_t(drain(reinterpret_cast<uintptr_t>(decoderSession(cpu, s.x[0]).get())))) : uint64_t(-1);
        }},
        {"_mine_host_arm64_decode_output_pending", [](Cpu &cpu, State &s) {
            using Pending = int (*)(uintptr_t);
            static const auto pending = reinterpret_cast<Pending>(
                decode_symbol("_mine_host_decode_output_pending"));
            s.x[0] = pending ? uint64_t(int64_t(pending(reinterpret_cast<uintptr_t>(decoderSession(cpu, s.x[0]).get()))))
                             : uint64_t(-1);
        }},
        {"_mine_host_arm64_decode_flush", [](Cpu &cpu, State &s) {
            using Flush = void (*)(uintptr_t);
            if (static const auto flush = reinterpret_cast<Flush>(decode_symbol("_mine_host_decode_flush")); flush)
                flush(reinterpret_cast<uintptr_t>(decoderSession(cpu, s.x[0]).get()));
        }},
        {"_mine_host_arm64_decode_supported", [](Cpu &, State &s) {
            using Supported = int (*)(uint32_t);
            static const auto supported = reinterpret_cast<Supported>(
                decode_symbol("_mine_host_decode_supported"));
            s.x[0] = supported ? uint64_t(int64_t(supported(uint32_t(s.x[0])))) : 0;
        }},
        // ---- video compression ----------------------------------------------
        {"_mine_host_arm64_encode_register", [](Cpu &, State &s) {
            static const auto call = reinterpret_cast<decltype(&mine_encode_register)>(
                encode_symbol("_mine_host_encode_register"));
            s.x[0] = call();
        }},
        {"_mine_host_arm64_encode_create", [](Cpu &cpu, State &s) {
            marshal(cpu, s, MINE_ENCODE_INVALID, [&] {
                static const auto create = reinterpret_cast<decltype(&mine_encode_create)>(
                    encode_symbol("_mine_host_encode_create"));
                static const auto destroy = reinterpret_cast<decltype(&mine_encode_destroy)>(
                    encode_symbol("_mine_host_encode_destroy"));
                const auto *size = inputPointer<uint32_t>(cpu, s.x[0]);
                const auto *config = size && (*size == sizeof(mine_encode_config) ||
                                              *size == MINE_ENCODE_CONFIG_PRE_SLICE ||
                                              *size == MINE_ENCODE_CONFIG_PRE_HDR10)
                    ? static_cast<const mine_encode_config *>(cpu.readable(s.x[0], *size)) : nullptr;
                auto *out = outputPointer<uint64_t>(cpu, s.x[1]);
                uintptr_t session = 0;
                if (out) *out = 0;
                const int result = create(config, out ? &session : nullptr);
                if (!result) {
                    uint64_t token = 0;
                    try {
                        token = cpu.internHostHandle(session);
                        cpu.process_.videoEncoders.emplace(token, VideoEncoder{
                            session, config->width, config->height, config->pixel_format});
                    } catch (...) {
                        cpu.releaseHostHandle(token);
                        destroy(session);
                        throw;
                    }
                    *out = token;
                }
                s.x[0] = result;
            });
        }},
        {"_mine_host_arm64_encode_prepare", [](Cpu &cpu, State &s) {
            static const auto call = reinterpret_cast<decltype(&mine_encode_prepare)>(
                encode_symbol("_mine_host_encode_prepare"));
            auto found = cpu.process_.videoEncoders.find(s.x[0]);
            s.x[0] = found == cpu.process_.videoEncoders.end() ? MINE_ENCODE_INVALID :
                call(found->second.native);
        }},
        {"_mine_host_arm64_encode_send", [](Cpu &cpu, State &s) {
            marshal(cpu, s, MINE_ENCODE_INVALID, [&] {
                static const auto send = reinterpret_cast<decltype(&mine_encode_send)>(
                    encode_symbol("_mine_host_encode_send"));
                auto found = cpu.process_.videoEncoders.find(s.x[0]);
                const auto *source = inputPointer<mine_encode_input>(cpu, s.x[1]);
                if (!source || found == cpu.process_.videoEncoders.end()) {
                    s.x[0] = MINE_ENCODE_INVALID;
                    return;
                }
                const auto &encoder = found->second;
                mine_encode_input input = *source;
                if (input.flags & MINE_ENCODE_INPUT_SHARED_HOST) {
                    if (input.allocation_size && input.planes[0])
                        cpu.readable(reinterpret_cast<uintptr_t>(input.planes[0]), input.allocation_size);
                    input.planes[1] = nullptr;
                } else if (!input.gpu_frame) {
                    const bool packed4444 = encoder.pixelFormat == MINE_VIDEO_AYUV16_VIDEO_RANGE;
                    const bool uyvy = encoder.pixelFormat == MINE_VIDEO_UYVY;
                    const bool packed = encoder.pixelFormat == MINE_VIDEO_BGRA ||
                                        encoder.pixelFormat == MINE_VIDEO_V216_VIDEO_RANGE || packed4444 || uyvy;
                    const bool planar422 = encoder.pixelFormat == MINE_VIDEO_P210_VIDEO_RANGE;
                    const bool tenBit = encoder.pixelFormat == MINE_VIDEO_P010_VIDEO_RANGE ||
                                        encoder.pixelFormat == MINE_VIDEO_P010_FULL_RANGE || planar422;
                    for (unsigned n = 0; n < (packed ? 1u : 2u); ++n) {
                        const size_t rows = n && !planar422 ? encoder.height / 2 : encoder.height;
                        const size_t width = size_t(encoder.width) * (packed4444 ? 8 : uyvy ? 2 : packed ? 4 : tenBit ? 2 : 1);
                        if (!input.planes[n] || input.strides[n] < width) {
                            s.x[0] = MINE_ENCODE_INVALID;
                            return;
                        }
                        // The native scaler may read the entire final stride.
                        cpu.readable(reinterpret_cast<uintptr_t>(input.planes[n]),
                                     rows * input.strides[n]);
                    }
                    if (packed) input.planes[1] = nullptr;
                } else {
                    input.planes[0] = input.planes[1] = nullptr;
                }
                s.x[0] = send(encoder.native, &input);
            });
        }},
        {"_mine_host_arm64_encode_receive", [](Cpu &cpu, State &s) {
            marshal(cpu, s, MINE_ENCODE_INVALID, [&] {
                static const auto receive = reinterpret_cast<decltype(&mine_encode_receive)>(
                    encode_symbol("_mine_host_encode_receive"));
                static const auto release = reinterpret_cast<decltype(&mine_encode_packet_release)>(
                    encode_symbol("_mine_host_encode_packet_release"));
                auto found = cpu.process_.videoEncoders.find(s.x[0]);
                auto *out = outputPointer<mine_encode_packet>(cpu, s.x[1]);
                if (!out || found == cpu.process_.videoEncoders.end()) {
                    s.x[0] = MINE_ENCODE_INVALID;
                    return;
                }
                mine_encode_packet packet{};
                const int result = receive(found->second.native, &packet);
                if (!result) {
                    try {
                        cpu.mapVideoBuffers(cpu.process_.encodePackets, packet.handle,
                                            {packet.data, packet.avcc}, {packet.size, packet.avcc_size}, Read);
                    } catch (...) {
                        release(packet.handle);
                        throw;
                    }
                }
                *out = packet;
                s.x[0] = result;
            });
        }},
        {"_mine_host_arm64_encode_complete", [](Cpu &cpu, State &s) {
            static const auto call = reinterpret_cast<decltype(&mine_encode_complete)>(
                encode_symbol("_mine_host_encode_complete"));
            auto found = cpu.process_.videoEncoders.find(s.x[0]);
            s.x[0] = found == cpu.process_.videoEncoders.end() ? MINE_ENCODE_INVALID :
                call(found->second.native);
        }},
        {"_mine_host_arm64_encode_query", [](Cpu &cpu, State &s) {
            marshal(cpu, s, MINE_ENCODE_INVALID, [&] {
                static const auto call = reinterpret_cast<decltype(&mine_encode_query)>(
                    encode_symbol("_mine_host_encode_query"));
                auto found = cpu.process_.videoEncoders.find(s.x[0]);
                auto *out = outputPointer<mine_encode_state>(cpu, s.x[1]);
                s.x[0] = found == cpu.process_.videoEncoders.end() ? MINE_ENCODE_INVALID :
                    call(found->second.native, out);
            });
        }},
        {"_mine_host_arm64_encode_destroy", [](Cpu &cpu, State &s) {
            static const auto destroy = reinterpret_cast<decltype(&mine_encode_destroy)>(
                encode_symbol("_mine_host_encode_destroy"));
            auto found = cpu.process_.videoEncoders.find(s.x[0]);
            if (found == cpu.process_.videoEncoders.end()) return;
            destroy(found->second.native);
            cpu.process_.videoEncoders.erase(found);
            cpu.releaseHostHandle(s.x[0]);
        }},
        {"_mine_host_arm64_encode_packet_release", [](Cpu &cpu, State &s) {
            static const auto release = reinterpret_cast<decltype(&mine_encode_packet_release)>(
                encode_symbol("_mine_host_encode_packet_release"));
            if (!cpu.process_.encodePackets.contains(s.x[0])) return;
            cpu.unmapVideoBuffers(cpu.process_.encodePackets, s.x[0]);
            release(s.x[0]);
        }},
        // ---- IOKit ----------------------------------------------------------
        {"_mine_host_arm64_iokit_match", [](Cpu &cpu, State &s) {
            marshal(cpu, s, KERN_INVALID_ADDRESS, [&] {
                using Match = int (*)(const char *, const char *, const char *, const uint64_t *, uint32_t *);
                const auto match = reinterpret_cast<Match>(iokit_symbol("_mine_host_iokit_match"));
                auto *out = outputPointer<uint32_t>(cpu, s.x[4]);
                if (!out) { s.x[0] = KERN_INVALID_ARGUMENT; return; }
                uint64_t id = 0;
                if (s.x[3]) cpu.read(s.x[3], &id, sizeof(id));
                s.x[0] = uint64_t(int64_t(match(optionalString(cpu, s.x[0]), optionalString(cpu, s.x[1]),
                    optionalString(cpu, s.x[2]), s.x[3] ? &id : nullptr, out)));
            });
        }},
        {"_mine_host_arm64_iokit_get_platform", [](Cpu &cpu, State &s) {
            try {
                static_assert(sizeof(mine_iokit_platform_info) == 696 && alignof(mine_iokit_platform_info) == 4);
                constexpr auto badArgument = uint64_t(int64_t(int32_t(0xe00002c2u)));
                if (!s.x[1]) { s.x[0] = badArgument; return; }
                uint32_t schema[2];
                cpu.read(s.x[1], schema, sizeof(schema));
                if (schema[0] != sizeof(mine_iokit_platform_info) || schema[1] != 1) {
                    s.x[0] = badArgument; return;
                }
                outputPointer<mine_iokit_platform_info>(cpu, s.x[1]);
                using Get = int (*)(uint32_t, mine_iokit_platform_info *);
                const auto get = reinterpret_cast<Get>(iokit_symbol("_mine_host_iokit_get_platform"));
                if (!get) { s.x[0] = uint64_t(int64_t(int32_t(0xe00002c7u))); return; }
                mine_iokit_platform_info value{};
                value.struct_size = sizeof(value); value.version = 1;
                const int status = get(uint32_t(s.x[0]), &value);
                if (!status) cpu.write(s.x[1], &value, sizeof(value));
                s.x[0] = uint64_t(int64_t(status));
            } catch (const Error &error) {
                if (error.code != "arm64_data_address") throw;
                s.x[0] = KERN_INVALID_ADDRESS;
            } catch (const std::bad_alloc &) {
                s.x[0] = uint64_t(int64_t(int32_t(0xe00002bdu)));
            }
        }},
        {"_mine_host_arm64_iokit_get_pci", [](Cpu &cpu, State &s) {
            marshal(cpu, s, KERN_INVALID_ADDRESS, [&] {
                using Get = int (*)(uint32_t, mine_iokit_pci_info *);
                const auto get = reinterpret_cast<Get>(iokit_symbol("_mine_host_iokit_get_pci"));
                auto *out = outputPointer<mine_iokit_pci_info>(cpu, s.x[1]);
                s.x[0] = out ? uint64_t(int64_t(get(uint32_t(s.x[0]), out))) : KERN_INVALID_ARGUMENT;
            });
        }},
        {"_mine_host_arm64_iokit_query", [](Cpu &cpu, State &s) {
            marshal(cpu, s, -1, [&] {
                using Query = int (*)(const char *, const char *, uint32_t *);
                const auto query = reinterpret_cast<Query>(iokit_symbol("_mine_host_iokit_query"));
                auto *out = outputPointer<uint32_t>(cpu, s.x[2]);
                if (!query || !out) { s.x[0] = uint64_t(-1); setError(cpu, ENOTSUP); return; }
                uint32_t iterator = 0;
                const int result = query(optionalString(cpu, s.x[0]),
                                         optionalString(cpu, s.x[1]), &iterator);
                if (!result) *out = iterator;
                s.x[0] = uint64_t(int64_t(result));
            });
        }},
        {"_mine_host_arm64_iokit_main", [](Cpu &cpu, State &s) {
            marshal(cpu, s, -1, [&] {
                using Main = int (*)(uint32_t *);
                const auto main = reinterpret_cast<Main>(iokit_symbol("_mine_host_iokit_main"));
                auto *out = outputPointer<uint32_t>(cpu, s.x[0]);
                if (!main || !out) { s.x[0] = uint64_t(-1); setError(cpu, ENOTSUP); return; }
                uint32_t port = 0;
                const int result = main(&port);
                if (!result) *out = port;
                s.x[0] = uint64_t(int64_t(result));
            });
        }},
        {"_mine_host_arm64_iokit_valid_main", [](Cpu &, State &s) {
            using Valid = int (*)(uint32_t);
            const auto valid = reinterpret_cast<Valid>(iokit_symbol("_mine_host_iokit_valid_main"));
            s.x[0] = valid ? uint64_t(int64_t(valid(uint32_t(s.x[0])))) : 0;
        }},
        {"_mine_host_arm64_iokit_parent", [](Cpu &cpu, State &s) {
            marshal(cpu, s, -1, [&] {
                using Parent = int (*)(uint32_t, const char *, uint32_t *);
                const auto parent = reinterpret_cast<Parent>(iokit_symbol("_mine_host_iokit_parent"));
                auto *out = outputPointer<uint32_t>(cpu, s.x[2]);
                if (!parent || !out) { s.x[0] = uint64_t(-1); setError(cpu, ENOTSUP); return; }
                uint32_t value = 0;
                const int result = parent(uint32_t(s.x[0]), optionalString(cpu, s.x[1]), &value);
                if (!result) *out = value;
                s.x[0] = uint64_t(int64_t(result));
            });
        }},
        {"_mine_host_arm64_iokit_next", [](Cpu &, State &s) {
            using Next = uint32_t (*)(uint32_t);
            const auto next = reinterpret_cast<Next>(iokit_symbol("_mine_host_iokit_next"));
            s.x[0] = next ? uint64_t(next(uint32_t(s.x[0]))) : 0;
        }},
        {"_mine_host_arm64_iokit_info", [](Cpu &cpu, State &s) {
            marshal(cpu, s, -1, [&] {
                using Info = int (*)(uint32_t, struct mine_iokit_info *);
                const auto info = reinterpret_cast<Info>(iokit_symbol("_mine_host_iokit_info"));
                auto *out = outputPointer<struct mine_iokit_info>(cpu, s.x[1]);
                if (!info || !out) { s.x[0] = uint64_t(-1); setError(cpu, ENOTSUP); return; }
                struct mine_iokit_info value{};
                const int result = info(uint32_t(s.x[0]), &value);
                if (!result) cpu.write(s.x[1], &value, sizeof(value));
                s.x[0] = uint64_t(int64_t(result));
            });
        }},
        {"_mine_host_arm64_iokit_conforms", [](Cpu &cpu, State &s) {
            marshal(cpu, s, 0, [&] {
                using Conforms = int (*)(uint32_t, const char *);
                const auto conforms = reinterpret_cast<Conforms>(
                    iokit_symbol("_mine_host_iokit_conforms"));
                if (!conforms) { s.x[0] = 0; setError(cpu, ENOTSUP); return; }
                s.x[0] = uint64_t(int64_t(conforms(uint32_t(s.x[0]),
                                                   optionalString(cpu, s.x[1]))));
            });
        }},
        {"_mine_host_arm64_iokit_display_service", [](Cpu &cpu, State &s) {
            marshal(cpu, s, -1, [&] {
                using Service = int (*)(uint32_t, uint32_t *);
                const auto service = reinterpret_cast<Service>(
                    iokit_symbol("_mine_host_iokit_display_service"));
                auto *out = outputPointer<uint32_t>(cpu, s.x[1]);
                if (!service || !out) { s.x[0] = uint64_t(-1); setError(cpu, ENOTSUP); return; }
                uint32_t value = 0;
                const int result = service(uint32_t(s.x[0]), &value);
                if (!result) *out = value;
                s.x[0] = uint64_t(int64_t(result));
            });
        }},
        {"_mine_host_arm64_iokit_get_display", [](Cpu &cpu, State &s) {
            marshal(cpu, s, -1, [&] {
                using Display = int (*)(uint32_t, struct mine_iokit_display_info *);
                const auto display = reinterpret_cast<Display>(
                    iokit_symbol("_mine_host_iokit_get_display"));
                auto *out = outputPointer<struct mine_iokit_display_info>(cpu, s.x[1]);
                if (!display || !out) { s.x[0] = uint64_t(-1); setError(cpu, ENOTSUP); return; }
                struct mine_iokit_display_info value{};
                const int result = display(uint32_t(s.x[0]), &value);
                if (!result) cpu.write(s.x[1], &value, sizeof(value));
                s.x[0] = uint64_t(int64_t(result));
            });
        }},
        {"_mine_host_arm64_hardware_value", [](Cpu &cpu, State &s) {
            marshal(cpu, s, -1, [&] {
                using Value = int (*)(int32_t, void *, size_t *);
                const auto value = reinterpret_cast<Value>(process_symbol("_mine_host_hardware_value"));
                auto *length = outputPointer<size_t>(cpu, s.x[2]);
                if (!value || !length) { s.x[0] = uint64_t(-1); setError(cpu, ENOTSUP); return; }
                size_t capacity = s.x[1] ? *length : 0;
                // NULL output is a size query on both sides, so the guest pointer
                // address is only validated when the backend will write bytes.
                unsigned char empty = 0;
                void *output = s.x[1] ? (capacity ? cpu.writable(s.x[1], capacity) : &empty) : nullptr;
                const int error = value(int32_t(s.x[0]), output, &capacity);
                cpu.write(s.x[2], &capacity, sizeof(capacity));
                s.x[0] = uint64_t(int64_t(error));
            });
        }},
        // ---- CoreServices extras -------------------------------------------
        // FSEvents, login items, asset metadata and searchfs are reached from
        // CoreServices' shared sources. Each handler validates guest buffers and
        // re-homes adapter-allocated results into the ARM allocator.
        {"_mine_host_fsevents_open", [](Cpu &cpu, State &s) {
            marshal(cpu, s, 0, [&] {
                using Open = void *(*)(const char *const *, size_t, uint32_t, int *);
                const auto open = reinterpret_cast<Open>(dispatch_resource_symbol("_mine_host_fsevents_open"));
                auto *error = outputPointer<int>(cpu, s.x[3]);
                if (!open) { s.x[0] = 0; setError(cpu, ENOTSUP); return; }
                const size_t count = size_t(s.x[1]);
                if (count > 4096) { s.x[0] = 0; setError(cpu, EINVAL); return; }
                std::vector<std::string> owned;
                owned.reserve(count);
                std::vector<const char *> paths;
                paths.reserve(count);
                for (size_t i = 0; i < count; ++i) {
                    uint64_t address = 0;
                    cpu.read(s.x[0] + i * sizeof(uint64_t), &address, sizeof(address));
                    if (!address) { s.x[0] = 0; setError(cpu, EINVAL); return; }
                    owned.emplace_back(cpu.cString(address));
                    paths.push_back(owned.back().c_str());
                }
                int status = 0;
                const uint32_t flags = s.x[2];
                auto start = [&] { return open(paths.data(), paths.size(), flags, error ? &status : nullptr); };
                void *watch = loaderDepth ? start() : cpu.withoutExecutionLock(start);
                if (error) *error = status;
                s.x[0] = cpu.internHostHandle(reinterpret_cast<uintptr_t>(watch));
            });
        }},
        {"_mine_host_fsevents_close", [](Cpu &cpu, State &s) {
            using Close = void (*)(void *);
            const auto close = reinterpret_cast<Close>(dispatch_resource_symbol("_mine_host_fsevents_close"));
            if (!close) return;
            close(reinterpret_cast<void *>(cpu.resolveHostHandle(s.x[0])));
            cpu.releaseHostHandle(s.x[0]);
        }},
        {"_mine_host_fsevents_read", [](Cpu &cpu, State &s) {
            marshal(cpu, s, -1, [&] {
                using Read = int (*)(void *, mine_fs_change *);
                const auto read = reinterpret_cast<Read>(dispatch_resource_symbol("_mine_host_fsevents_read"));
                auto *change = outputPointer<mine_fs_change>(cpu, s.x[1]);
                if (!read || !change) { s.x[0] = uint64_t(-1); setError(cpu, ENOTSUP); return; }
                s.x[0] = uint64_t(int64_t(read(reinterpret_cast<void *>(cpu.resolveHostHandle(s.x[0])), change)));
            });
        }},
        {"_mine_host_fsevents_id", [](Cpu &, State &s) {
            using Id = uint64_t (*)(int);
            const auto id = reinterpret_cast<Id>(dispatch_resource_symbol("_mine_host_fsevents_id"));
            s.x[0] = id ? id(int(s.x[0])) : 0;
        }},
        {"_mine_host_login_items_read", [](Cpu &cpu, State &s) {
            marshal(cpu, s, -1, [&] {
                using Read = int (*)(const char *, const char *, const char *, const char *,
                                     mine_login_item **, uint64_t *);
                const auto read = reinterpret_cast<Read>(login_items_symbol("_mine_host_login_items_read"));
                auto *rows = outputPointer<uint64_t>(cpu, s.x[4]);
                auto *count = outputPointer<uint64_t>(cpu, s.x[5]);
                if (!read || !rows || !count) { s.x[0] = uint64_t(-1); setError(cpu, ENOTSUP); return; }
                mine_login_item *items = nullptr;
                uint64_t total = 0;
                const int error = read(optionalString(cpu, s.x[0]), optionalString(cpu, s.x[1]),
                                       optionalString(cpu, s.x[2]), optionalString(cpu, s.x[3]),
                                       &items, &total);
                if (error) { s.x[0] = uint64_t(int64_t(error)); return; }
                struct Transfer {
                    Cpu &cpu;
                    std::vector<uint64_t> blocks;
                    ~Transfer() { for (auto block : blocks) cpu.release(block); }
                    uint64_t copy(const char *text) {
                        if (!text) return 0;
                        const size_t length = std::strlen(text) + 1;
                        const uint64_t block = cpu.allocate(length);
                        if (!block) throw std::bad_alloc();
                        std::memcpy(cpu.writable(block, length), text, length);
                        blocks.push_back(block);
                        return block;
                    }
                } transfer{cpu, {}};
                uint64_t table = 0;
                if (total) {
                    table = cpu.allocate(size_t(total) * sizeof(mine_login_item));
                    if (!table) { if (items) guest_free(items); s.x[0] = uint64_t(-1); return; }
                    for (uint64_t i = 0; i < total; ++i) {
                        mine_login_item row{};
                        row.source_path = reinterpret_cast<char *>(transfer.copy(items[i].source_path));
                        row.target_path = reinterpret_cast<char *>(transfer.copy(items[i].target_path));
                        row.resolution_error = items[i].resolution_error;
                        row.flags = items[i].flags;
                        cpu.write(table + i * sizeof(row), &row, sizeof(row));
                    }
                }
                // The adapter's string table is x86-allocated; release it now that
                // every string has an ARM owner.
                if (items) guest_free(items);
                transfer.blocks.clear();
                *rows = table;
                *count = total;
                s.x[0] = 0;
            });
        }},
        {"_mine_host_login_items_release", [](Cpu &cpu, State &s) {
            marshal(cpu, s, -1, [&] {
                using Release = int (*)(mine_login_item *, uint64_t);
                const auto release = reinterpret_cast<Release>(
                    login_items_symbol("_mine_host_login_items_release"));
                const uint64_t total = uint64_t(s.x[1]);
                if (!release) { s.x[0] = uint64_t(-1); setError(cpu, ENOTSUP); return; }
                if (!total) { s.x[0] = 0; return; }
                // Free the ARM strings the guest owns, then hand the shared
                // adapter an empty table so it does not release x86 pointers.
                auto *rows = static_cast<mine_login_item *>(
                    cpu.writable(s.x[0], size_t(total) * sizeof(mine_login_item)));
                for (uint64_t i = 0; i < total; ++i) {
                    if (rows[i].source_path) cpu.release(uint64_t(rows[i].source_path));
                    if (rows[i].target_path) cpu.release(uint64_t(rows[i].target_path));
                }
                s.x[0] = uint64_t(int64_t(release(nullptr, 0)));
            });
        }},
        {"_mine_host_login_items_insert", [](Cpu &cpu, State &s) {
            marshal(cpu, s, -1, [&] {
                using Insert = int (*)(const char *, const char *, const char *, const char *,
                                       const char *, const char *, int, char **);
                const auto insert = reinterpret_cast<Insert>(
                    login_items_symbol("_mine_host_login_items_insert"));
                if (!insert) { s.x[0] = uint64_t(-1); setError(cpu, ENOTSUP); return; }
                char *token = nullptr;
                const int error = insert(optionalString(cpu, s.x[0]), optionalString(cpu, s.x[1]),
                                         optionalString(cpu, s.x[2]), optionalString(cpu, s.x[3]),
                                         optionalString(cpu, s.x[4]), optionalString(cpu, s.x[5]),
                                         int(s.x[6]), s.x[7] ? &token : nullptr);
                uint64_t block = 0;
                if (!error && token) {
                    const size_t length = std::strlen(token) + 1;
                    block = cpu.allocate(length);
                    if (block) std::memcpy(cpu.writable(block, length), token, length);
                    guest_free(token);
                }
                if (s.x[7]) cpu.write(s.x[7], &block, sizeof(block));
                s.x[0] = uint64_t(int64_t(error));
            });
        }},
        {"_mine_host_login_items_remove", [](Cpu &cpu, State &s) {
            marshal(cpu, s, -1, [&] {
                using Remove = int (*)(const char *, const char *, const char *);
                const auto remove = reinterpret_cast<Remove>(
                    login_items_symbol("_mine_host_login_items_remove"));
                if (!remove) { s.x[0] = uint64_t(-1); setError(cpu, ENOTSUP); return; }
                s.x[0] = uint64_t(int64_t(remove(optionalString(cpu, s.x[0]),
                                                 optionalString(cpu, s.x[1]),
                                                 optionalString(cpu, s.x[2]))));
            });
        }},
#include "xar.inc"
#include "gss.inc"
#include "jsc.inc"
#include "ldap.inc"
        {"_mine_host_hv_vm_create", [](Cpu &, State &s) {
            using Fn = int32_t (*)(uint64_t);
            static const auto call = reinterpret_cast<Fn>(hypervisor_symbol("_mine_host_hv_vm_create"));
            s.x[0] = call ? uint64_t(int64_t(call(s.x[0]))) : uint64_t(int64_t(0xfae9400f));
        }},
        {"_mine_host_hv_vm_destroy", [](Cpu &, State &s) {
            using Fn = int32_t (*)();
            static const auto call = reinterpret_cast<Fn>(hypervisor_symbol("_mine_host_hv_vm_destroy"));
            s.x[0] = call ? uint64_t(int64_t(call())) : uint64_t(int64_t(0xfae9400f));
        }},
        {"_mine_host_hv_vm_map", [](Cpu &cpu, State &s) {
            marshal(cpu, s, int32_t(0xfae94003), [&] {
                using Fn = int32_t (*)(void *, uint64_t, size_t, uint64_t);
                static const auto call = reinterpret_cast<Fn>(hypervisor_symbol("_mine_host_hv_vm_map"));
                void *uva = s.x[2] ? cpu.writable(s.x[0], size_t(s.x[2])) : nullptr;
                s.x[0] = call ? uint64_t(int64_t(call(uva, s.x[1], size_t(s.x[2]), s.x[3]))) : uint64_t(int64_t(0xfae9400f));
            });
        }},
        {"_mine_host_hv_vm_unmap", [](Cpu &, State &s) {
            using Fn = int32_t (*)(uint64_t, size_t);
            static const auto call = reinterpret_cast<Fn>(hypervisor_symbol("_mine_host_hv_vm_unmap"));
            s.x[0] = call ? uint64_t(int64_t(call(s.x[0], size_t(s.x[1])))) : uint64_t(int64_t(0xfae9400f));
        }},
        {"_mine_host_hv_vm_protect", [](Cpu &, State &s) {
            using Fn = int32_t (*)(uint64_t, size_t, uint64_t);
            static const auto call = reinterpret_cast<Fn>(hypervisor_symbol("_mine_host_hv_vm_protect"));
            s.x[0] = call ? uint64_t(int64_t(call(s.x[0], size_t(s.x[1]), s.x[2]))) : uint64_t(int64_t(0xfae9400f));
        }},
        {"_mine_host_hv_vcpu_create", [](Cpu &cpu, State &s) {
            marshal(cpu, s, int32_t(0xfae94003), [&] {
                using Fn = int32_t (*)(uint64_t *, uint64_t);
                static const auto call = reinterpret_cast<Fn>(hypervisor_symbol("_mine_host_hv_vcpu_create"));
                auto *out = outputPointer<uint64_t>(cpu, s.x[0]);
                s.x[0] = (call && out) ? uint64_t(int64_t(call(out, s.x[1]))) : uint64_t(int64_t(0xfae94003));
            });
        }},
        {"_mine_host_hv_vcpu_destroy", [](Cpu &, State &s) {
            using Fn = int32_t (*)(uint64_t);
            static const auto call = reinterpret_cast<Fn>(hypervisor_symbol("_mine_host_hv_vcpu_destroy"));
            s.x[0] = call ? uint64_t(int64_t(call(s.x[0]))) : uint64_t(int64_t(0xfae9400f));
        }},
        {"_mine_host_hv_vcpu_run", [](Cpu &cpu, State &s) {
            using Fn = int32_t (*)(uint64_t);
            static const auto call = reinterpret_cast<Fn>(hypervisor_symbol("_mine_host_hv_vcpu_run"));
            s.x[0] = call ? uint64_t(int64_t(cpu.withoutExecutionLock([&] { return call(s.x[0]); }))) : uint64_t(int64_t(0xfae9400f));
        }},
        {"_mine_host_hv_vcpu_read_register", [](Cpu &cpu, State &s) {
            marshal(cpu, s, int32_t(0xfae94003), [&] {
                using Fn = int32_t (*)(uint64_t, uint32_t, uint64_t *);
                static const auto call = reinterpret_cast<Fn>(hypervisor_symbol("_mine_host_hv_vcpu_read_register"));
                auto *out = outputPointer<uint64_t>(cpu, s.x[2]);
                s.x[0] = (call && out) ? uint64_t(int64_t(call(s.x[0], uint32_t(s.x[1]), out))) : uint64_t(int64_t(0xfae94003));
            });
        }},
        {"_mine_host_hv_vcpu_write_register", [](Cpu &, State &s) {
            using Fn = int32_t (*)(uint64_t, uint32_t, uint64_t);
            static const auto call = reinterpret_cast<Fn>(hypervisor_symbol("_mine_host_hv_vcpu_write_register"));
            s.x[0] = call ? uint64_t(int64_t(call(s.x[0], uint32_t(s.x[1]), s.x[2]))) : uint64_t(int64_t(0xfae9400f));
        }},
        {"_mine_host_hv_vcpu_get_exit_reason", [](Cpu &cpu, State &s) {
            marshal(cpu, s, int32_t(0xfae94003), [&] {
                using Fn = int32_t (*)(uint64_t, uint32_t *);
                static const auto call = reinterpret_cast<Fn>(hypervisor_symbol("_mine_host_hv_vcpu_get_exit_reason"));
                auto *out = outputPointer<uint32_t>(cpu, s.x[1]);
                s.x[0] = (call && out) ? uint64_t(int64_t(call(s.x[0], out))) : uint64_t(int64_t(0xfae94003));
            });
        }},
        {"_mine_host_hv_capability", [](Cpu &cpu, State &s) {
            marshal(cpu, s, int32_t(0xfae94003), [&] {
                using Fn = int32_t (*)(uint64_t, uint64_t *);
                static const auto call = reinterpret_cast<Fn>(hypervisor_symbol("_mine_host_hv_capability"));
                auto *out = outputPointer<uint64_t>(cpu, s.x[1]);
                s.x[0] = (call && out) ? uint64_t(int64_t(call(s.x[0], out))) : uint64_t(int64_t(0xfae94003));
            });
        }},
#include "opencl.inc"
        {"_mine_host_arm64_digest_create", [](Cpu &cpu, State &s) {
            marshal(cpu, s, -1, [&] {
                using Fn = int (*)(uint32_t, uint64_t *);
                static const auto call = reinterpret_cast<Fn>(commoncrypto_symbol("_mine_host_digest_create"));
                auto *out = outputPointer<uint64_t>(cpu, s.x[1]);
                s.x[0] = (call && out) ? uint64_t(int64_t(call(uint32_t(s.x[0]), out))) : uint64_t(-1);
            });
        }},
        {"_mine_host_arm64_digest_clone", [](Cpu &cpu, State &s) {
            marshal(cpu, s, -1, [&] {
                using Fn = int (*)(uint64_t, uint64_t *);
                static const auto call = reinterpret_cast<Fn>(commoncrypto_symbol("_mine_host_digest_clone"));
                auto *out = outputPointer<uint64_t>(cpu, s.x[1]);
                s.x[0] = (call && out) ? uint64_t(int64_t(call(s.x[0], out))) : uint64_t(-1);
            });
        }},
        {"_mine_host_arm64_digest_update", [](Cpu &cpu, State &s) {
            marshal(cpu, s, -1, [&] {
                using Fn = int (*)(uint64_t, const void *, size_t);
                static const auto call = reinterpret_cast<Fn>(commoncrypto_symbol("_mine_host_digest_update"));
                const void *buf = s.x[2] ? cpu.readable(s.x[1], size_t(s.x[2])) : nullptr;
                s.x[0] = call ? uint64_t(int64_t(call(s.x[0], buf, size_t(s.x[2])))) : uint64_t(-1);
            });
        }},
        {"_mine_host_arm64_digest_snapshot", [](Cpu &cpu, State &s) {
            marshal(cpu, s, -1, [&] {
                using Fn = int (*)(uint64_t, void *, size_t, size_t *);
                static const auto call = reinterpret_cast<Fn>(commoncrypto_symbol("_mine_host_digest_snapshot"));
                void *buf = s.x[2] ? cpu.writable(s.x[1], size_t(s.x[2])) : nullptr;
                auto *written = outputPointer<size_t>(cpu, s.x[3]);
                s.x[0] = call ? uint64_t(int64_t(call(s.x[0], buf, size_t(s.x[2]), written))) : uint64_t(-1);
            });
        }},
        {"_mine_host_arm64_digest_release", [](Cpu &cpu, State &s) {
            marshal(cpu, s, -1, [&] {
                using Fn = int (*)(uint64_t);
                static const auto call = reinterpret_cast<Fn>(commoncrypto_symbol("_mine_host_digest_release"));
                s.x[0] = call ? uint64_t(int64_t(call(s.x[0]))) : uint64_t(-1);
            });
        }},
        {"_mine_host_arm64_digest_live_contexts", [](Cpu &, State &s) {
            using Fn = uint64_t (*)();
            static const auto call = reinterpret_cast<Fn>(commoncrypto_symbol("_mine_host_digest_live_contexts"));
            s.x[0] = call ? call() : 0;
        }},
        {"_mine_host_sgemm", [](Cpu &cpu, State &s) {
            mine_sgemm_request request{};
            cpu.read(s.x[0], &request, sizeof(request));
            uint64_t sizes[3];
            if (!mine_sgemm_spans(request, sizes) || !sizes[2])
                return;
            if (sizes[0]) cpu.readable(reinterpret_cast<uintptr_t>(request.a), sizes[0]);
            if (sizes[1]) cpu.readable(reinterpret_cast<uintptr_t>(request.b), sizes[1]);
            auto output = reinterpret_cast<uintptr_t>(request.c);
            if (request.beta != 0) cpu.readable(output, sizes[2]);
            cpu.writable(output, sizes[2]);
            mine_host_sgemm(&request);
        }},
#include "avfoundation.inc"
#include "speech_recognition.inc"
        {"_mine_host_secret_request", [](Cpu &cpu, State &s) {
            marshal(cpu, s, MINE_SECRET_PARAM, [&] {
                auto *lease = outputPointer<uint64_t>(cpu, s.x[2]);
                auto *size = outputPointer<uint64_t>(cpu, s.x[3]);
                auto *bytes = static_cast<const uint8_t *>(cpu.readable(s.x[0], s.x[1]));
                s.x[0] = mine_host_secret_request(bytes, s.x[1], lease, size);
            });
        }},
        {"_mine_host_secret_copy_result", [](Cpu &cpu, State &s) {
            marshal(cpu, s, MINE_SECRET_PARAM, [&] {
                auto *bytes = static_cast<uint8_t *>(cpu.writable(s.x[1], s.x[2]));
                s.x[0] = mine_host_secret_copy_result(s.x[0], bytes, s.x[2]);
            });
        }},
        {"_mine_host_secret_release_result", [](Cpu &, State &s) { mine_host_secret_release_result(s.x[0]); }},
        {"_mine_host_trust_copy_anchors", [](Cpu &cpu, State &s) {
            marshal(cpu, s, -50, [&] {
                static_assert(sizeof(mine_trust_result) == 32);
                auto *out = outputPointer<mine_trust_result>(cpu, s.x[0]);
                auto *packet = outputPointer<uint64_t>(cpu, s.x[1]);
                if (!out || !packet) {
                    if (packet) *packet = 0;
                    s.x[0] = uint64_t(-50); return;
                }
                *out = {}; out->size = sizeof(*out); *packet = 0;
                mine_trust_result result{};
                MediaBytes native{};
                const int32_t status = mine_host_trust_copy_anchors(&result, &native.value);
                if (!status) {
                    uint64_t bytes = 0;
                    try { bytes = copyMediaBytes(cpu, native.value, size_t(result.packet_size)); }
                    catch (const std::bad_alloc &) { s.x[0] = uint64_t(-108); return; }
                    *out = result;
                    *packet = bytes;
                }
                s.x[0] = uint64_t(int64_t(status));
            });
        }},
        {"_mine_host_trust_evaluate", [](Cpu &cpu, State &s) {
            marshal(cpu, s, -50, [&] {
                auto *result = outputPointer<mine_trust_result>(cpu, s.x[1]);
                auto *packet = outputPointer<uint64_t>(cpu, s.x[2]);
                if (!result || !packet) { s.x[0] = uint64_t(-50); return; }
                *packet = 0; *result = {}; result->size = sizeof(*result);
                mine_trust_request request{};
                cpu.read(s.x[0], &request.size, sizeof(request.size));
                if (request.size != MINE_TRUST_REQUEST_V1_SIZE && request.size != MINE_TRUST_REQUEST_V2_SIZE) {
                    s.x[0] = uint64_t(-50); return;
                }
                cpu.read(s.x[0], &request, request.size);
                auto items = [&](const mine_trust_der *values, uint64_t n) {
                    std::vector<mine_trust_der> list;
                    if (!n) return list;
                    if (n > INT_MAX || !values) throw Error("arm64_data_address", "invalid certificate array");
                    const auto *mapped = static_cast<const mine_trust_der *>(cpu.readable(uintptr_t(values), n * sizeof(*values)));
                    list.assign(mapped, mapped + n);
                    for (auto &item : list) item.bytes = cpu.readable(uintptr_t(item.bytes), item.length);
                    return list;
                };
                auto certs = items(request.certificates, request.certificate_count);
                auto anchors = items(request.anchors, request.anchor_count);
                auto responses = items(request.ocsp_responses, request.ocsp_response_count);
                auto scts = items(request.scts, request.sct_count);
                request.certificates = certs.data(); request.anchors = anchors.data();
                request.ocsp_responses = responses.data(); request.scts = scts.data();
                if (request.hostname) request.hostname = cpu.cString(uintptr_t(request.hostname)).data();
                MediaBytes native{};
                int status = mine_host_trust_evaluate(&request, result, &native.value);
                if (!status) *packet = copyMediaBytes(cpu, native.value, result->packet_size);
                s.x[0] = uint64_t(int64_t(status));
            });
        }},
        {"_mine_host_pkcs12_decode", [](Cpu &cpu, State &s) {
            marshal(cpu, s, -50, [&] {
                static_assert(sizeof(mine_pkcs12_request) == 40 && sizeof(mine_pkcs12_result) == 32);
                auto *out = outputPointer<mine_pkcs12_result>(cpu, s.x[1]);
                auto *packet = outputPointer<uint64_t>(cpu, s.x[2]);
                if (!out || !packet || !s.x[0]) {
                    if (packet) *packet = 0;
                    s.x[0] = uint64_t(-50); return;
                }
                mine_pkcs12_request request{};
                cpu.read(s.x[0], &request.size, sizeof(request.size));
                if (request.size != sizeof(request)) {
                    *out = {}; out->size = sizeof(*out); *packet = 0;
                    s.x[0] = uint64_t(-50); return;
                }
                cpu.read(s.x[0], &request, sizeof(request));
                *out = {}; out->size = sizeof(*out); *packet = 0;
                if (request.flags || !request.encoded || !request.encoded_bytes ||
                    request.encoded_bytes > LONG_MAX || request.password_bytes > INT_MAX ||
                    (request.password_bytes && !request.password)) {
                    s.x[0] = uint64_t(-50); return;
                }
                request.encoded = cpu.readable(uintptr_t(request.encoded), size_t(request.encoded_bytes));
                request.password = request.password_bytes ? static_cast<const char *>(
                    cpu.readable(uintptr_t(request.password), size_t(request.password_bytes))) : nullptr;
                mine_pkcs12_result result{};
                MediaBytes native{};
                struct ErasePacket {
                    MediaBytes &owner;
                    const mine_pkcs12_result &result;
                    ~ErasePacket() {
                        if (owner.value) {
                            volatile uint8_t *bytes = static_cast<uint8_t *>(owner.value);
                            for (uint64_t i = 0; i < result.packet_size; ++i) bytes[i] = 0;
                        }
                    }
                } erase{native, result};
                const int32_t status = mine_host_pkcs12_decode(&request, &result, &native.value);
                if (!status) {
                    uint64_t bytes = 0;
                    try { bytes = copyMediaBytes(cpu, native.value, size_t(result.packet_size)); }
                    catch (const std::bad_alloc &) { s.x[0] = uint64_t(-108); return; }
                    *out = result;
                    *packet = bytes;
                }
                s.x[0] = uint64_t(int64_t(status));
            });
        }},
        {"_mine_host_asset_reader_metadata", [](Cpu &cpu, State &s) {
            marshal(cpu, s, -1, [&] {
                using Metadata = int32_t (*)(int32_t, mine_reader_metadata_track **, uint32_t *,
                                             void **, uint64_t *);
                const auto metadata = reinterpret_cast<Metadata>(
                    asset_reader_symbol("_mine_host_asset_reader_metadata"));
                auto *trackOut = outputPointer<uint64_t>(cpu, s.x[1]);
                auto *countOut = outputPointer<uint32_t>(cpu, s.x[2]);
                auto *tagOut = outputPointer<uint64_t>(cpu, s.x[3]);
                auto *tagLength = outputPointer<uint64_t>(cpu, s.x[4]);
                if (!metadata || !trackOut || !countOut) {
                    s.x[0] = uint64_t(-1); setError(cpu, ENOTSUP); return;
                }
                mine_reader_metadata_track *tracks = nullptr;
                uint32_t count = 0;
                void *tags = nullptr;
                uint64_t length = 0;
                const int32_t result = metadata(int32_t(s.x[0]), &tracks, &count, &tags, &length);
                uint64_t trackBlock = 0, tagBlock = 0;
                if (result >= 0) {
                    if (count && tracks) {
                        const size_t bytes = size_t(count) * sizeof(mine_reader_metadata_track);
                        trackBlock = cpu.allocate(bytes);
                        if (trackBlock)
                            std::memcpy(cpu.writable(trackBlock, bytes), tracks, bytes);
                    }
                    if (length && tags) {
                        tagBlock = cpu.allocate(size_t(length));
                        if (tagBlock)
                            std::memcpy(cpu.writable(tagBlock, size_t(length)), tags, size_t(length));
                    }
                }
                if (tracks) guest_free(tracks);
                if (tags) guest_free(tags);
                if (tagOut) *tagOut = tagBlock;
                if (tagLength) *tagLength = length;
                *trackOut = trackBlock;
                *countOut = count;
                s.x[0] = uint64_t(int64_t(result));
            });
        }},
        {"_mine_host_searchfs_set_packages", [](Cpu &cpu, State &s) {
            marshal(cpu, s, -1, [&] {
                using Set = int (*)(const char *, size_t);
                const auto set = reinterpret_cast<Set>(
                    filesystem_symbol("_mine_host_searchfs_set_packages"));
                const size_t length = size_t(s.x[1]);
                if (!set) { s.x[0] = uint64_t(-1); setError(cpu, ENOTSUP); return; }
                const char *bytes = length ? static_cast<const char *>(cpu.readable(s.x[0], length))
                                           : nullptr;
                if (length && !bytes) { s.x[0] = uint64_t(-1); setError(cpu, EFAULT); return; }
                s.x[0] = uint64_t(int64_t(set(bytes, length)));
            });
        }},
        // ---- Metal host bridge ----------------------------------------------
        // These are `mine_metal_handle` (uint64) opaque values and plain POD
        // records, so nothing here needs pointer interning; guest buffers are
        // validated and handed to the shared backend in place, and any output
        // handle block is the caller's ARM storage.
        {"_mine_host_metal_preferred_registry_id", [](Cpu &cpu, State &s) {
            marshal(cpu,s,0,[&]{
                auto preferred=reinterpret_cast<decltype(&mine_host_metal_preferred_registry_id)>(metal_symbol("_mine_host_metal_preferred_registry_id"));
                s.x[0]=preferred?preferred():0;
            });
        }},
        {"_mine_host_metal_device_list", [](Cpu &cpu, State &s) {
            marshal(cpu, s, -1, [&] {
                using List = int (*)(struct mine_gfx_adapter *, size_t, size_t *, char *, size_t);
                const auto list = reinterpret_cast<List>(metal_symbol("_mine_host_metal_device_list"));
                const size_t capacity = size_t(s.x[1]);
                if (!list) { s.x[0] = uint64_t(-1); setError(cpu, ENOTSUP); return; }
                // mine_gfx_adapter is an opaque host record; its size is not part
                // of this ABI, so the caller's array is passed through with the
                // element count it declared and no guest-side size arithmetic.
                auto *adapters = capacity
                    ? static_cast<struct mine_gfx_adapter *>(
                          cpu.writable(s.x[0], capacity * sizeof(mine_gfx_adapter)))
                    : nullptr;
                auto *count = outputPointer<size_t>(cpu, s.x[2]);
                const uint64_t diagCap = uint64_t(s.x[4]);
                char *diag = diagCap ? static_cast<char *>(cpu.writable(s.x[3], diagCap)) : nullptr;
                size_t total = 0;
                const int status = list(adapters, capacity, &total, diag,
                                        size_t(std::min<uint64_t>(diagCap, INT32_MAX)));
                if (count) *count = total;
                s.x[0] = uint64_t(int64_t(status));
            });
        }},
        {"_mine_host_metal_depth_format_supported", [](Cpu &, State &s) {
            using Supported = int (*)(mine_metal_handle, uint32_t);
            const auto supported = reinterpret_cast<Supported>(
                metal_symbol("_mine_host_metal_depth_format_supported"));
            s.x[0] = supported ? uint64_t(int64_t(supported(s.x[0], uint32_t(s.x[1]))))
                               : MINE_METAL_UNSUPPORTED;
        }},
        {"_mine_host_metal_binary_library_create", [](Cpu &cpu, State &s) {
            marshal(cpu, s, -1, [&] {
                using Create = int (*)(mine_metal_handle, const void *, size_t, mine_metal_handle *,
                                       char *, size_t);
                const auto create = reinterpret_cast<Create>(
                    metal_symbol("_mine_host_metal_binary_library_create"));
                const uint64_t length = uint64_t(s.x[2]);
                if (!create) { s.x[0] = uint64_t(-1); setError(cpu, ENOTSUP); return; }
                const void *bytes = length ? cpu.readable(s.x[1], length) : nullptr;
                auto *out = outputPointer<mine_metal_handle>(cpu, s.x[3]);
                const uint64_t diagCap = uint64_t(s.x[5]);
                char *diag = diagCap ? static_cast<char *>(cpu.writable(s.x[4], diagCap)) : nullptr;
                if (length && !bytes) { s.x[0] = uint64_t(-1); setError(cpu, EFAULT); return; }
                mine_metal_handle handle = 0;
                const int status = create(s.x[0], bytes, size_t(length), out ? &handle : nullptr,
                                          diag, size_t(diagCap));
                if (!status && out) *out = handle;
                s.x[0] = uint64_t(int64_t(status));
            });
        }},
        {"_mine_host_metal_binary_metadata", [](Cpu &cpu, State &s) {
            marshal(cpu, s, -1, [&] {
                const auto metadata = reinterpret_cast<decltype(&mine_host_metal_binary_metadata)>(
                    metal_symbol("_mine_host_metal_binary_metadata"));
                if (!metadata) { s.x[0] = uint64_t(-1); setError(cpu, ENOTSUP); return; }
                auto *kind = outputPointer<uint32_t>(cpu, s.x[2]);
                auto *dependencies = outputPointer<uint32_t>(cpu, s.x[3]);
                const size_t capacity = s.x[5];
                // A null name queries only metadata. A supplied empty buffer is too small even for the NUL.
                char emptyBuffer;
                char *name = nullptr;
                if (s.x[4])
                    name = capacity ? static_cast<char *>(cpu.writable(s.x[4], capacity)) : &emptyBuffer;
                s.x[0] = uint64_t(int64_t(metadata(s.x[0], uint32_t(s.x[1]), kind, dependencies, name, capacity)));
            });
        }},
        {"_mine_host_metal_function_link", [](Cpu &cpu, State &s) {
            marshal(cpu, s, -1, [&] {
                const auto link = reinterpret_cast<decltype(&mine_host_metal_function_link)>(
                    metal_symbol("_mine_host_metal_function_link"));
                if (!link) { s.x[0] = uint64_t(-1); setError(cpu, ENOTSUP); return; }
                const size_t count = s.x[2];
                if (count > SIZE_MAX / sizeof(mine_metal_handle)) {
                    s.x[0] = uint64_t(-1); setError(cpu, EOVERFLOW); return;
                }
                const auto *libraries = s.x[1] && count ? static_cast<const mine_metal_handle *>(
                    cpu.readable(s.x[1], count * sizeof(mine_metal_handle))) : nullptr;
                auto *out = outputPointer<mine_metal_handle>(cpu, s.x[3]);
                const size_t capacity = s.x[5];
                auto *diagnostic = s.x[4] && capacity ? static_cast<char *>(cpu.writable(s.x[4], capacity)) : nullptr;
                s.x[0] = uint64_t(int64_t(link(s.x[0], libraries, count, out, diagnostic, capacity)));
            });
        }},
        {"_mine_host_metal_argument_buffer_layout", [](Cpu &cpu, State &s) {
            marshal(cpu, s, -1, [&] {
                using Layout = int (*)(mine_metal_handle, uint32_t, mine_air_argument_buffer_info *,
                    mine_air_argument_buffer_member *, size_t, size_t *, char *, size_t);
                const auto layout = reinterpret_cast<Layout>(metal_symbol("_mine_host_metal_argument_buffer_layout"));
                if (!layout) { s.x[0] = uint64_t(-1); setError(cpu, ENOTSUP); return; }
                const size_t capacity = s.x[4];
                if (capacity > SIZE_MAX / sizeof(mine_air_argument_buffer_member)) {
                    s.x[0] = uint64_t(-1); setError(cpu, EOVERFLOW); return;
                }
                auto *info = outputPointer<mine_air_argument_buffer_info>(cpu, s.x[2]);
                mine_air_argument_buffer_member emptyBuffer{};
                mine_air_argument_buffer_member *members = nullptr;
                if (s.x[3]) {
                    members = capacity ? static_cast<mine_air_argument_buffer_member *>(
                        cpu.writable(s.x[3], capacity * sizeof(*members))) : &emptyBuffer;
                }
                auto *count = outputPointer<size_t>(cpu, s.x[5]);
                const size_t diagnosticCapacity = s.x[7];
                auto *diagnostic = s.x[6] && diagnosticCapacity
                    ? static_cast<char *>(cpu.writable(s.x[6], diagnosticCapacity)) : nullptr;
                s.x[0] = uint64_t(int64_t(layout(s.x[0], uint32_t(s.x[1]), info, members,
                    capacity, count, diagnostic, diagnosticCapacity)));
            });
        }},
        {"_mine_host_metal_compute_indirect_bindings", [](Cpu &cpu, State &s) {
            marshal(cpu, s, -1, [&] {
                const auto query = reinterpret_cast<decltype(&mine_host_metal_compute_indirect_bindings)>(
                    metal_symbol("_mine_host_metal_compute_indirect_bindings"));
                if (!query) { s.x[0] = uint64_t(-1); setError(cpu, ENOTSUP); return; }
                const size_t capacity = s.x[2];
                if (capacity > SIZE_MAX / sizeof(mine_metal_indirect_binding)) {
                    s.x[0] = uint64_t(-1); setError(cpu, EOVERFLOW); return;
                }
                mine_metal_indirect_binding emptyBuffer{};
                mine_metal_indirect_binding *out = nullptr;
                if (s.x[1]) {
                    out = capacity ? static_cast<mine_metal_indirect_binding *>(
                        cpu.writable(s.x[1], capacity * sizeof(*out))) : &emptyBuffer;
                }
                auto *count = outputPointer<size_t>(cpu, s.x[3]);
                const auto diagnosticCapacity = size_t(s.x[5]);
                auto *diagnostic = s.x[4] && diagnosticCapacity
                    ? static_cast<char *>(cpu.writable(s.x[4], diagnosticCapacity)) : nullptr;
                s.x[0] = uint64_t(int64_t(query(s.x[0], out, capacity, count, diagnostic, diagnosticCapacity)));
            });
        }},
        {"_mine_host_metal_render_pipeline_reflection", [](Cpu &cpu, State &s) {
            marshal(cpu, s, -1, [&] {
                using Reflect = int (*)(mine_metal_handle, uint32_t, size_t, size_t *,
                                        struct mine_shader_argument *, struct mine_shader_member *,
                                        size_t, char *, size_t);
                const auto reflect = reinterpret_cast<Reflect>(
                    metal_symbol("_mine_host_metal_render_pipeline_reflection"));
                if (!reflect) { s.x[0] = uint64_t(-1); setError(cpu, ENOTSUP); return; }
                const size_t index = s.x[2];
                const size_t memberCapacity = s.x[6];
                if (memberCapacity > SIZE_MAX / sizeof(mine_shader_member)) {
                    s.x[0] = uint64_t(-1); setError(cpu, EOVERFLOW); return;
                }
                auto *argumentOut = outputPointer<mine_shader_argument>(cpu, s.x[4]);
                mine_shader_member emptyMember{};
                mine_shader_member *memberOut = nullptr;
                if (s.x[5]) {
                    memberOut = memberCapacity ? static_cast<mine_shader_member *>(
                        cpu.writable(s.x[5], memberCapacity * sizeof(*memberOut))) : &emptyMember;
                }
                auto *countOut = outputPointer<size_t>(cpu, s.x[3]);
                const size_t diagCap = stackArgument<uint64_t>(cpu, s, 0);
                char *diag = s.x[7] && diagCap ? static_cast<char *>(cpu.writable(s.x[7], diagCap)) : nullptr;
                size_t total = 0;
                const int status = reflect(s.x[0], uint32_t(s.x[1]), index,
                                           countOut ? &total : nullptr, argumentOut, memberOut,
                                           memberCapacity, diag, diagCap);
                if (countOut) *countOut = total;
                s.x[0] = uint64_t(int64_t(status));
            });
        }},
        {"_mine_host_metal_function_color_program", [](Cpu &cpu, State &s) {
            marshal(cpu,s,-1,[&] {
                using Compile = int (*)(mine_metal_handle, mine_color_program *,char *,size_t);
                const auto compile=reinterpret_cast<Compile>(metal_symbol("_mine_host_metal_function_color_program"));
                if (!compile) { s.x[0]=uint64_t(-1);setError(cpu,ENOTSUP);return; }
                auto *out=outputPointer<mine_color_program>(cpu,s.x[1]);
                auto capacity=size_t(s.x[3]);
                auto *diag=capacity?static_cast<char *>(cpu.writable(s.x[2],capacity)):nullptr;
                s.x[0]=uint64_t(int64_t(compile(s.x[0],out,diag,capacity)));
            });
        }},
        {"_mine_host_metal_function_input_attributes", [](Cpu &cpu, State &s) {
            marshal(cpu, s, -1, [&] {
                using Inputs = int (*)(mine_metal_handle, struct mine_shader_input_attribute *,
                                       size_t, size_t *, char *, size_t);
                const auto inputs = reinterpret_cast<Inputs>(
                    metal_symbol("_mine_host_metal_function_input_attributes"));
                if (!inputs) { s.x[0] = uint64_t(-1); setError(cpu, ENOTSUP); return; }
                const size_t capacity = size_t(s.x[2]);
                auto *attributes = capacity ? static_cast<struct mine_shader_input_attribute *>(
                    cpu.writable(s.x[1], capacity * sizeof(struct mine_shader_input_attribute)))
                                            : nullptr;
                auto *count = outputPointer<size_t>(cpu, s.x[3]);
                const uint64_t diagCap = uint64_t(s.x[5]);
                char *diag = diagCap ? static_cast<char *>(cpu.writable(s.x[4], diagCap)) : nullptr;
                size_t total = 0;
                const int status = inputs(s.x[0], attributes, capacity, count ? &total : nullptr,
                                          diag, size_t(diagCap));
                if (count) *count = total;
                s.x[0] = uint64_t(int64_t(status));
            });
        }},
        {"_mine_host_metal_encoder_draw_indirect", [](Cpu &cpu, State &s) {
            marshal(cpu, s, -1, [&] {
                using Draw = int (*)(mine_metal_handle, mine_metal_handle, mine_metal_handle,
                                     uint64_t, mine_metal_handle, uint64_t, const void *, size_t,
                                     char *, size_t);
                const auto draw = reinterpret_cast<Draw>(
                    metal_symbol("_mine_host_metal_encoder_draw_indirect"));
                if (!draw) { s.x[0] = uint64_t(-1); setError(cpu, ENOTSUP); return; }
                const uint64_t length = uint64_t(s.x[7]);
                const void *fragment = length ? cpu.readable(s.x[6], length) : nullptr;
                const uint64_t diagCap = stackArgument<uint64_t>(cpu, s, 8);
                char *diag = diagCap ? static_cast<char *>(cpu.writable(stackArgument<uint64_t>(cpu, s, 0), diagCap)) : nullptr;
                s.x[0] = uint64_t(int64_t(draw(s.x[0], s.x[1], s.x[2], s.x[3], s.x[4], s.x[5],
                                               fragment, size_t(length), diag, size_t(diagCap))));
            });
        }},
        {"_mine_host_metal_encoder_draw_state", [](Cpu &cpu, State &s) {
            marshal(cpu, s, -1, [&] {
                using Draw = int (*)(mine_metal_handle, mine_metal_handle, mine_metal_handle,
                                     uint64_t, const mine_metal_render_draw *,
                                     const mine_metal_render_binding *, size_t, char *, size_t);
                const auto draw = reinterpret_cast<Draw>(
                    metal_symbol("_mine_host_metal_encoder_draw_state"));
                if (!draw) { s.x[0] = uint64_t(-1); setError(cpu, ENOTSUP); return; }
                const auto *state = inputPointer<mine_metal_render_draw>(cpu, s.x[4]);
                const size_t bindings = size_t(s.x[6]);
                if (bindings > MINE_METAL_RENDER_BINDING_LIMIT) {
                    s.x[0] = MINE_METAL_INVALID;
                    return;
                }
                const auto *bindingList = bindings ? static_cast<const mine_metal_render_binding *>(
                    cpu.readable(s.x[5], bindings * sizeof(mine_metal_render_binding)))
                                            : nullptr;
                for (const auto &entry : std::span(bindingList, bindings))
                    if (!entry.handle && entry.bytes && entry.length)
                        cpu.readable(reinterpret_cast<uint64_t>(entry.bytes), entry.length);
                const uint64_t diagCap = stackArgument<uint64_t>(cpu, s, 0);
                char *diag = diagCap ? static_cast<char *>(cpu.writable(s.x[7], diagCap)) : nullptr;
                if (!state) { s.x[0] = uint64_t(-1); setError(cpu, EFAULT); return; }
                s.x[0] = uint64_t(int64_t(draw(s.x[0], s.x[1], s.x[2], s.x[3], state, bindingList,
                                               bindings, diag, size_t(diagCap))));
            });
        }},
        {"_mine_host_metal_command_output_clone", [](Cpu &cpu, State &s) {
            marshal(cpu, s, -1, [&] {
                using Clone = int (*)(mine_metal_handle, mine_metal_handle, mine_metal_handle *,
                                      char *, size_t);
                const auto clone = reinterpret_cast<Clone>(
                    metal_symbol("_mine_host_metal_command_output_clone"));
                if (!clone) { s.x[0] = uint64_t(-1); setError(cpu, ENOTSUP); return; }
                auto *out = outputPointer<mine_metal_handle>(cpu, s.x[2]);
                const uint64_t diagCap = uint64_t(s.x[4]);
                char *diag = diagCap ? static_cast<char *>(cpu.writable(s.x[3], diagCap)) : nullptr;
                mine_metal_handle handle = 0;
                const int status = clone(s.x[0], s.x[1], out ? &handle : nullptr, diag,
                                         size_t(diagCap));
                if (!status && out) *out = handle;
                s.x[0] = uint64_t(int64_t(status));
            });
        }},
        {"_mine_host_metal_command_output_clone_current", [](Cpu &cpu, State &s) {
            marshal(cpu, s, -1, [&] {
                static const auto clone = reinterpret_cast<decltype(&mine_host_metal_command_output_clone_current)>(
                    metal_symbol("_mine_host_metal_command_output_clone_current"));
                if (!clone) { s.x[0] = MINE_METAL_UNSUPPORTED; return; }
                auto *out = outputPointer<mine_metal_handle>(cpu, s.x[2]);
                const size_t capacity = s.x[4];
                char *diag = capacity ? static_cast<char *>(cpu.writable(s.x[3], capacity)) : nullptr;
                mine_metal_handle handle = 0;
                const int status = clone(s.x[0], s.x[1], out ? &handle : nullptr, diag, capacity);
                if (out) *out = handle;
                s.x[0] = status;
            });
        }},
        {"_mine_host_metal_render_append_resolve", [](Cpu &cpu, State &s) {
            marshal(cpu, s, -1, [&] {
                using Append = int (*)(mine_metal_handle, mine_metal_handle, mine_metal_handle,
                                       mine_metal_handle, mine_metal_handle, uint32_t, uint32_t,
                                       const mine_metal_pass_options *,
                                       const mine_metal_depth_pass *, mine_metal_handle *,
                                       char *, size_t);
                const auto append = reinterpret_cast<Append>(
                    metal_symbol("_mine_host_metal_render_append_resolve"));
                if (!append) { s.x[0] = uint64_t(-1); setError(cpu, ENOTSUP); return; }
                const auto *pass = inputPointer<mine_metal_pass_options>(cpu, s.x[7]);
                const auto *depth = inputPointer<mine_metal_depth_pass>(cpu, stackArgument<uint64_t>(cpu, s, 0));
                auto *out = outputPointer<mine_metal_handle>(cpu, stackArgument<uint64_t>(cpu, s, 8));
                const uint64_t diagCap = stackArgument<uint64_t>(cpu, s, 24);
                char *diag = diagCap ? static_cast<char *>(cpu.writable(stackArgument<uint64_t>(cpu, s, 16), diagCap)) : nullptr;
                mine_metal_handle handle = 0;
                const int status = append(s.x[0], s.x[1], s.x[2], s.x[3], s.x[4], uint32_t(s.x[5]),
                                          uint32_t(s.x[6]), pass, depth, out ? &handle : nullptr,
                                          diag, size_t(diagCap));
                if (!status && out) *out = handle;
                s.x[0] = uint64_t(int64_t(status));
            });
        }},
        {"_mine_host_metal_command_readback_surface", [](Cpu &cpu, State &s) {
            marshal(cpu, s, -1, [&] {
                using Readback = int (*)(mine_metal_handle, mine_metal_handle, size_t, uint64_t,
                                         char *, size_t);
                const auto readback = reinterpret_cast<Readback>(
                    metal_symbol("_mine_host_metal_command_readback_surface"));
                if (!readback) { s.x[0] = uint64_t(-1); setError(cpu, ENOTSUP); return; }
                const uint64_t diagCap = uint64_t(s.x[5]);
                char *diag = diagCap ? static_cast<char *>(cpu.writable(s.x[4], diagCap)) : nullptr;
                s.x[0] = uint64_t(int64_t(readback(s.x[0], s.x[1], size_t(s.x[2]), s.x[3], diag,
                                                   size_t(diagCap))));
            });
        }},
        {"_mine_host_metal_surface_version", [](Cpu &, State &s) {
            using Version = uint64_t (*)(mine_metal_handle);
            const auto version = reinterpret_cast<Version>(
                metal_symbol("_mine_host_metal_surface_version"));
            s.x[0] = version ? version(s.x[0]) : 0;
        }},
        {"_mine_host_metal_texture_sharing", [](Cpu &cpu, State &s) {
            marshal(cpu, s, -1, [&] {
                using Sharing = int (*)(mine_metal_handle, uint32_t *, char *, size_t);
                const auto sharing = reinterpret_cast<Sharing>(
                    metal_symbol("_mine_host_metal_texture_sharing"));
                if (!sharing) { s.x[0] = uint64_t(-1); setError(cpu, ENOTSUP); return; }
                auto *value = outputPointer<uint32_t>(cpu, s.x[1]);
                const uint64_t diagCap = uint64_t(s.x[3]);
                char *diag = diagCap ? static_cast<char *>(cpu.writable(s.x[2], diagCap)) : nullptr;
                uint32_t shared = 0;
                const int status = sharing(s.x[0], value ? &shared : nullptr, diag,
                                           size_t(diagCap));
                if (value) *value = shared;
                s.x[0] = uint64_t(int64_t(status));
            });
        }},
        {"_mine_host_metal_texture_upload", [](Cpu &cpu, State &s) {
            marshal(cpu, s, -1, [&] {
                using Upload = int (*)(mine_metal_handle, const void *, size_t, size_t, char *,
                                       size_t);
                const auto upload = reinterpret_cast<Upload>(
                    metal_symbol("_mine_host_metal_texture_upload"));
                const uint64_t length = uint64_t(s.x[3]);
                if (!upload || !length) { s.x[0] = uint64_t(-1); setError(cpu, ENOTSUP); return; }
                const void *bytes = cpu.readable(s.x[1], length);
                const uint64_t diagCap = uint64_t(s.x[5]);
                char *diag = diagCap ? static_cast<char *>(cpu.writable(s.x[4], diagCap)) : nullptr;
                s.x[0] = uint64_t(int64_t(upload(s.x[0], bytes, size_t(s.x[2]), size_t(length), diag,
                                                 size_t(diagCap))));
            });
        }},
        {"_mine_host_metal_draw_surface_colorspace", [](Cpu &cpu, State &s) {
            marshal(cpu, s, -1, [&] {
                using Draw = int (*)(mine_metal_handle, uint64_t, const mine_ui_gpu_state *,
                                     const struct mine_ui_gpu_rect *,
                                     const struct mine_ui_gpu_rect *, float, int, int, uint32_t,
                                     char *, size_t);
                const auto draw = reinterpret_cast<Draw>(
                    metal_symbol("_mine_host_metal_draw_surface_colorspace"));
                if (!draw) { s.x[0] = uint64_t(-1); setError(cpu, ENOTSUP); return; }
                const auto *state = inputPointer<mine_ui_gpu_state>(cpu, s.x[2]);
                const auto *source = inputPointer<struct mine_ui_gpu_rect>(cpu, s.x[3]);
                const auto *destination = inputPointer<struct mine_ui_gpu_rect>(cpu, s.x[4]);
                const uint64_t diagCap = stackArgument<uint64_t>(cpu, s, 8);
                char *diag = diagCap ? static_cast<char *>(cpu.writable(stackArgument<uint64_t>(cpu, s, 0), diagCap)) : nullptr;
                if (!state || !source || !destination) {
                    s.x[0] = uint64_t(-1); setError(cpu, EFAULT); return;
                }
                s.x[0] = uint64_t(int64_t(draw(
                    s.x[0], s.x[1], state, source, destination,
                    floatArgument(s, 0), int(s.x[5]), int(s.x[6]),
                    uint32_t(s.x[7]), diag, size_t(diagCap))));
            });
        }},
        {"_mine_host_metal_scale_encode", [](Cpu &cpu, State &s) {
            marshal(cpu, s, -1, [&] {
                using Encode = int (*)(mine_metal_handle, mine_metal_handle, mine_metal_handle,
                                       mine_metal_handle, uint32_t, mine_metal_handle *, char *,
                                       size_t);
                const auto encode = reinterpret_cast<Encode>(
                    metal_symbol("_mine_host_metal_scale_encode"));
                if (!encode) { s.x[0] = uint64_t(-1); setError(cpu, ENOTSUP); return; }
                auto *out = outputPointer<mine_metal_handle>(cpu, s.x[5]);
                const uint64_t diagCap = uint64_t(s.x[7]);
                char *diag = diagCap ? static_cast<char *>(cpu.writable(s.x[6], diagCap)) : nullptr;
                mine_metal_handle handle = 0;
                const int status = encode(s.x[0], s.x[1], s.x[2], s.x[3], uint32_t(s.x[4]),
                                          out ? &handle : nullptr, diag, size_t(diagCap));
                if (!status && out) *out = handle;
                s.x[0] = uint64_t(int64_t(status));
            });
        }},
        {"_mine_host_metal_spatial_scale_encode", [](Cpu &cpu, State &s) {
            marshal(cpu, s, -1, [&] {
                using Encode = decltype(&mine_host_metal_spatial_scale_encode);
                const auto encode = reinterpret_cast<Encode>(metal_symbol("_mine_host_metal_spatial_scale_encode"));
                if (!encode) { s.x[0] = uint64_t(-1); setError(cpu, ENOTSUP); return; }
                auto *out = outputPointer<mine_metal_handle>(cpu, s.x[5]);
                const size_t capacity = s.x[7];
                char *diag = capacity ? static_cast<char *>(cpu.writable(s.x[6], capacity)) : nullptr;
                mine_metal_spatial_extent extent{};
                if (s.x[4]) cpu.read(s.x[4],&extent,sizeof(extent));
                mine_metal_handle handle = 0;
                const int status = encode(s.x[0], s.x[1], s.x[2], s.x[3], s.x[4] ? &extent : nullptr,
                                          out ? &handle : nullptr, diag, capacity);
                if (!status && out) *out = handle;
                s.x[0] = uint64_t(int64_t(status));
            });
        }},
        {"_mine_host_metal_temporal_supported", [](Cpu &, State &s) {
            const auto supported=reinterpret_cast<decltype(&mine_host_metal_temporal_supported)>(
                    metal_symbol("_mine_host_metal_temporal_supported"));
            s.x[0]=supported?supported(s.x[0]):0;
        }},
        {"_mine_host_metal_temporal_create", [](Cpu &cpu, State &s) {
            marshal(cpu, s, -1, [&] {
                const auto create=reinterpret_cast<decltype(&mine_host_metal_temporal_create)>(
                        metal_symbol("_mine_host_metal_temporal_create"));
                if (!create) { s.x[0]=uint64_t(-1); setError(cpu, ENOTSUP); return; }
                mine_metal_temporal_descriptor descriptor{};
                if (s.x[1]) cpu.read(s.x[1],&descriptor,sizeof(descriptor));
                auto *out=outputPointer<mine_metal_handle>(cpu,s.x[2]);
                const size_t capacity=s.x[4];
                auto *diag=capacity?static_cast<char *>(cpu.writable(s.x[3],capacity)):nullptr;
                mine_metal_handle handle=0;
                const auto status=create(s.x[0],s.x[1]?&descriptor:nullptr,out?&handle:nullptr,diag,capacity);
                if (out) *out=handle;
                s.x[0]=uint64_t(int64_t(status));
            });
        }},
        {"_mine_host_metal_temporal_encode", [](Cpu &cpu, State &s) {
            marshal(cpu, s, -1, [&] {
                const auto encode=reinterpret_cast<decltype(&mine_host_metal_temporal_encode)>(
                        metal_symbol("_mine_host_metal_temporal_encode"));
                if (!encode) { s.x[0]=uint64_t(-1); setError(cpu, ENOTSUP); return; }
                mine_metal_temporal_frame frame{};
                if (s.x[2]) cpu.read(s.x[2],&frame,sizeof(frame));
                auto *out=outputPointer<mine_metal_handle>(cpu,s.x[3]);
                const size_t capacity=s.x[5];
                auto *diag=capacity?static_cast<char *>(cpu.writable(s.x[4],capacity)):nullptr;
                mine_metal_handle handle=0;
                const auto status=encode(s.x[0],s.x[1],s.x[2]?&frame:nullptr,out?&handle:nullptr,diag,capacity);
                if (out) *out=handle;
                s.x[0]=uint64_t(int64_t(status));
            });
        }},
        {"_mine_host_metal_gaussian_encode", [](Cpu &cpu, State &s) {
            marshal(cpu, s, -1, [&] {
                using Encode = int (*)(mine_metal_handle, mine_metal_handle, mine_metal_handle,
                                       mine_metal_handle, const mine_metal_gaussian *, mine_metal_handle *, char *,
                                       size_t);
                const auto encode = reinterpret_cast<Encode>(
                    metal_symbol("_mine_host_metal_gaussian_encode"));
                if (!encode) { s.x[0] = uint64_t(-1); setError(cpu, ENOTSUP); return; }
                auto *out = outputPointer<mine_metal_handle>(cpu, s.x[5]);
                const uint64_t diagCap = uint64_t(s.x[7]);
                char *diag = diagCap ? static_cast<char *>(cpu.writable(s.x[6], diagCap)) : nullptr;
                mine_metal_handle handle = 0;
                mine_metal_gaussian settings{};
                if (s.x[4]) cpu.read(s.x[4],&settings,sizeof(settings));
                const int status = encode(s.x[0], s.x[1], s.x[2], s.x[3], s.x[4] ? &settings : nullptr,
                                          out ? &handle : nullptr, diag, size_t(diagCap));
                if (!status && out) *out = handle;
                s.x[0] = uint64_t(int64_t(status));
            });
        }},
        {"_mine_host_metal_tensor_upload", [](Cpu &cpu, State &s) {
            marshal(cpu, s, -1, [&] {
                using Upload = int (*)(mine_metal_handle, const void *, size_t, char *, size_t);
                const auto upload = reinterpret_cast<Upload>(
                    metal_symbol("_mine_host_metal_tensor_upload"));
                const uint64_t length = uint64_t(s.x[2]);
                if (!upload) { s.x[0] = uint64_t(-1); setError(cpu, ENOTSUP); return; }
                const void *bytes = length ? cpu.readable(s.x[1], length) : nullptr;
                const uint64_t diagCap = uint64_t(s.x[4]);
                char *diag = diagCap ? static_cast<char *>(cpu.writable(s.x[3], diagCap)) : nullptr;
                s.x[0] = uint64_t(int64_t(upload(s.x[0], bytes, size_t(length), diag,
                                                 size_t(diagCap))));
            });
        }},
        {"_mine_host_metal_tensor_encode", [](Cpu &cpu, State &s) {
            marshal(cpu, s, -1, [&] {
                using Encode = int (*)(mine_metal_handle, mine_metal_handle, mine_metal_handle,
                                       mine_metal_handle, const void *, const void *, size_t,
                                       mine_metal_handle *, char *, size_t);
                const auto encode = reinterpret_cast<Encode>(
                    metal_symbol("_mine_host_metal_tensor_encode"));
                if (!encode) { s.x[0] = uint64_t(-1); setError(cpu, ENOTSUP); return; }
                const size_t count = s.x[6];
                const size_t width = metal_tensor_element_size(s.x[2]);
                if (count && (!width || count > SIZE_MAX / width)) {
                    s.x[0] = MINE_METAL_INVALID;
                    return;
                }
                const void *bytes = count ? cpu.readable(s.x[5], count * width) : nullptr;
                auto *out = outputPointer<mine_metal_handle>(cpu, s.x[7]);
                const uint64_t diagCap = stackArgument<uint64_t>(cpu, s, 8);
                char *diag = diagCap ? static_cast<char *>(cpu.writable(stackArgument<uint64_t>(cpu, s, 0), diagCap)) : nullptr;
                mine_metal_handle handle = 0;
                const int status = encode(s.x[0], s.x[1], s.x[2], s.x[3],
                                          inputPointer<mine_tensor_options>(cpu, s.x[4]), bytes,
                                          count, out ? &handle : nullptr, diag,
                                          size_t(diagCap));
                if (!status && out) *out = handle;
                s.x[0] = uint64_t(int64_t(status));
            });
        }},
        {"_mine_host_metal_tensor_encode_binary", [](Cpu &cpu, State &s) {
            marshal(cpu, s, -1, [&] {
                using Encode = int (*)(mine_metal_handle, mine_metal_handle, mine_metal_handle,
                                       mine_metal_handle, mine_metal_handle, const void *,
                                       mine_metal_handle *, char *, size_t);
                const auto encode = reinterpret_cast<Encode>(
                    metal_symbol("_mine_host_metal_tensor_encode_binary"));
                if (!encode) { s.x[0] = uint64_t(-1); setError(cpu, ENOTSUP); return; }
                auto *out = outputPointer<mine_metal_handle>(cpu, s.x[6]);
                const uint64_t diagCap = stackArgument<uint64_t>(cpu, s, 0);
                char *diag = diagCap ? static_cast<char *>(cpu.writable(s.x[7], diagCap)) : nullptr;
                mine_metal_handle handle = 0;
                const int status = encode(s.x[0], s.x[1], s.x[2], s.x[3], s.x[4],
                                          inputPointer<mine_tensor_binary_options>(cpu, s.x[5]),
                                          out ? &handle : nullptr, diag, size_t(diagCap));
                if (!status && out) *out = handle;
                s.x[0] = uint64_t(int64_t(status));
            });
        }},
        {"_mine_host_metal_tensor_encode_rearrange", [](Cpu &cpu, State &s) {
            marshal(cpu, s, -1, [&] {
                using Encode = int (*)(mine_metal_handle, mine_metal_handle, mine_metal_handle,
                                       mine_metal_handle, const void *, mine_metal_handle *,
                                       char *, size_t);
                const auto encode = reinterpret_cast<Encode>(
                    metal_symbol("_mine_host_metal_tensor_encode_rearrange"));
                if (!encode) { s.x[0] = uint64_t(-1); setError(cpu, ENOTSUP); return; }
                auto *out = outputPointer<mine_metal_handle>(cpu, s.x[5]);
                const uint64_t diagCap = uint64_t(s.x[7]);
                char *diag = diagCap ? static_cast<char *>(cpu.writable(s.x[6], diagCap)) : nullptr;
                mine_metal_handle handle = 0;
                const int status = encode(s.x[0], s.x[1], s.x[2], s.x[3],
                                          inputPointer<mine_tensor_rearrange_options>(cpu, s.x[4]),
                                          out ? &handle : nullptr, diag, size_t(diagCap));
                if (!status && out) *out = handle;
                s.x[0] = uint64_t(int64_t(status));
            });
        }},
        {"_mine_host_metal_tensor_readback", [](Cpu &cpu, State &s) {
            marshal(cpu, s, -1, [&] {
                using Readback = int (*)(mine_metal_handle, void *, size_t, uint64_t, char *,
                                         size_t);
                const auto readback = reinterpret_cast<Readback>(
                    metal_symbol("_mine_host_metal_tensor_readback"));
                const uint64_t length = uint64_t(s.x[2]);
                if (!readback) { s.x[0] = uint64_t(-1); setError(cpu, ENOTSUP); return; }
                void *bytes = length ? cpu.writable(s.x[1], length) : nullptr;
                const uint64_t diagCap = uint64_t(s.x[5]);
                char *diag = diagCap ? static_cast<char *>(cpu.writable(s.x[4], diagCap)) : nullptr;
                s.x[0] = uint64_t(int64_t(readback(s.x[0], bytes, size_t(length), s.x[3], diag,
                                                   size_t(diagCap))));
            });
        }},
        {"_mine_host_metal_device_create", [](Cpu &cpu, State &s) {
            marshal(cpu, s, -1, [&] {
                using Create = int (*)(uint32_t, mine_metal_handle *, mine_metal_device_info *,
                                       char *, size_t);
                const auto create = reinterpret_cast<Create>(
                    metal_symbol("_mine_host_metal_device_create"));
                if (!create) { s.x[0] = uint64_t(-1); setError(cpu, ENOTSUP); return; }
                auto *out = outputPointer<mine_metal_handle>(cpu, s.x[1]);
                MetalDeviceInfoOutput info(cpu, s.x[2]);
                const uint64_t diagCap = uint64_t(s.x[4]);
                char *diag = diagCap ? static_cast<char *>(cpu.writable(s.x[3], diagCap)) : nullptr;
                mine_metal_handle handle = 0;
                const int status = create(uint32_t(s.x[0]), out ? &handle : nullptr, info.get(), diag,
                                          size_t(diagCap));
                if (!status) {
                    if (out) *out = handle;
                    info.publish();
                }
                s.x[0] = uint64_t(int64_t(status));
            });
        }},
        {"_mine_host_metal_device_create_adapter", [](Cpu &cpu, State &s) {
            marshal(cpu, s, -1, [&] {
                using Create = int (*)(const uint8_t *, mine_metal_handle *,
                                       mine_metal_device_info *, char *, size_t);
                const auto create = reinterpret_cast<Create>(
                    metal_symbol("_mine_host_metal_device_create_adapter"));
                if (!create) { s.x[0] = uint64_t(-1); setError(cpu, ENOTSUP); return; }
                const auto *uuid = static_cast<const uint8_t *>(cpu.readable(s.x[0], 16));
                auto *out = outputPointer<mine_metal_handle>(cpu, s.x[1]);
                MetalDeviceInfoOutput info(cpu, s.x[2]);
                const uint64_t diagCap = uint64_t(s.x[4]);
                char *diag = diagCap ? static_cast<char *>(cpu.writable(s.x[3], diagCap)) : nullptr;
                mine_metal_handle handle = 0;
                const int status = create(uuid, out ? &handle : nullptr, info.get(), diag, size_t(diagCap));
                if (!status) {
                    if (out) *out = handle;
                    info.publish();
                }
                s.x[0] = uint64_t(int64_t(status));
            });
        }},
        {"_mine_host_metal_device_info_get", [](Cpu &cpu, State &s) {
            marshal(cpu, s, -1, [&] {
                using Info = int (*)(mine_metal_handle, mine_metal_device_info *, char *, size_t);
                const auto info = reinterpret_cast<Info>(
                    metal_symbol("_mine_host_metal_device_info_get"));
                if (!info) { s.x[0] = uint64_t(-1); setError(cpu, ENOTSUP); return; }
                MetalDeviceInfoOutput value(cpu, s.x[1]);
                const uint64_t diagCap = uint64_t(s.x[3]);
                char *diag = diagCap ? static_cast<char *>(cpu.writable(s.x[2], diagCap)) : nullptr;
                const int status = info(s.x[0], value.get(), diag, size_t(diagCap));
                if (!status) value.publish();
                s.x[0] = uint64_t(int64_t(status));
            });
        }},
        {"_mine_host_metal_sample_count_supported", [](Cpu &, State &s) {
            using Supported = int (*)(mine_metal_handle, uint32_t);
            const auto supported = reinterpret_cast<Supported>(
                metal_symbol("_mine_host_metal_sample_count_supported"));
            s.x[0] = supported ? uint64_t(int64_t(supported(s.x[0], uint32_t(s.x[1]))))
                               : MINE_METAL_UNSUPPORTED;
        }},
        {"_mine_host_metal_device_sample_timestamps", [](Cpu &cpu, State &s) {
            marshal(cpu, s, -1, [&] {
                static const auto sample = reinterpret_cast<decltype(&mine_host_metal_device_sample_timestamps)>(
                    metal_symbol("_mine_host_metal_device_sample_timestamps"));
                auto *cpuTime = outputPointer<uint64_t>(cpu, s.x[1]);
                auto *gpuTime = outputPointer<uint64_t>(cpu, s.x[2]);
                s.x[0] = uint64_t(int64_t(sample(s.x[0], cpuTime, gpuTime)));
            });
        }},
        {"_mine_host_metal_device_allocated_size", [](Cpu &, State &s) {
            static const auto allocatedSize = reinterpret_cast<decltype(&mine_host_metal_device_allocated_size)>(
                metal_symbol("_mine_host_metal_device_allocated_size"));
            s.x[0] = allocatedSize ? allocatedSize(s.x[0]) : 0;
        }},
        {"_mine_host_metal_texture_create", [](Cpu &cpu, State &s) {
            marshal(cpu, s, -1, [&] {
                using Create = int (*)(mine_metal_handle, uint32_t, uint32_t, uint32_t,
                                       mine_metal_handle *, char *, size_t);
                const auto create = reinterpret_cast<Create>(
                    metal_symbol("_mine_host_metal_texture_create"));
                if (!create) { s.x[0] = uint64_t(-1); setError(cpu, ENOTSUP); return; }
                auto *out = outputPointer<mine_metal_handle>(cpu, s.x[4]);
                const uint64_t diagCap = uint64_t(s.x[6]);
                char *diag = diagCap ? static_cast<char *>(cpu.writable(s.x[5], diagCap)) : nullptr;
                mine_metal_handle handle = 0;
                const int status = create(s.x[0], uint32_t(s.x[1]), uint32_t(s.x[2]),
                                          uint32_t(s.x[3]), out ? &handle : nullptr, diag,
                                          size_t(diagCap));
                if (!status && out) *out = handle;
                s.x[0] = uint64_t(int64_t(status));
            });
        }},
        {"_mine_host_metal_mip_texture_create", [](Cpu &cpu, State &s) {
            marshal(cpu, s, -1, [&] {
                using Create = decltype(&mine_host_metal_mip_texture_create);
                const auto create = reinterpret_cast<Create>(metal_symbol("_mine_host_metal_mip_texture_create"));
                if (!create) { s.x[0] = uint64_t(-1); setError(cpu, ENOTSUP); return; }
                const auto *info = inputPointer<mine_metal_mip_texture>(cpu, s.x[1]);
                auto *out = outputPointer<mine_metal_handle>(cpu, s.x[2]);
                const size_t cap = size_t(s.x[4]);
                auto *diag = cap ? static_cast<char *>(cpu.writable(s.x[3], cap)) : nullptr;
                if (!info || !out) { s.x[0] = uint64_t(-1); setError(cpu, EFAULT); return; }
                mine_metal_handle handle = 0;
                const int status = create(s.x[0], info, &handle, diag, cap);
                if (!status) *out = handle;
                s.x[0] = uint64_t(int64_t(status));
            });
        }},
        {"_mine_host_metal_multisample_texture_create", [](Cpu &cpu, State &s) {
            marshal(cpu, s, -1, [&] {
                using Create = int (*)(mine_metal_handle, uint32_t, uint32_t, uint32_t, uint32_t,
                                       mine_metal_handle *, char *, size_t);
                const auto create = reinterpret_cast<Create>(
                    metal_symbol("_mine_host_metal_multisample_texture_create"));
                if (!create) { s.x[0] = uint64_t(-1); setError(cpu, ENOTSUP); return; }
                auto *out = outputPointer<mine_metal_handle>(cpu, s.x[5]);
                const uint64_t diagCap = uint64_t(s.x[7]);
                char *diag = diagCap ? static_cast<char *>(cpu.writable(s.x[6], diagCap)) : nullptr;
                mine_metal_handle handle = 0;
                const int status = create(s.x[0], uint32_t(s.x[1]), uint32_t(s.x[2]),
                                          uint32_t(s.x[3]), uint32_t(s.x[4]),
                                          out ? &handle : nullptr, diag, size_t(diagCap));
                if (!status && out) *out = handle;
                s.x[0] = uint64_t(int64_t(status));
            });
        }},
        {"_mine_host_metal_sampled_texture_create", [](Cpu &cpu, State &s) {
            marshal(cpu, s, -1, [&] {
                using Create = int (*)(mine_metal_handle, uint32_t, uint32_t, uint32_t,
                                       mine_metal_handle *, char *, size_t);
                const auto create = reinterpret_cast<Create>(
                    metal_symbol("_mine_host_metal_sampled_texture_create"));
                if (!create) { s.x[0] = uint64_t(-1); setError(cpu, ENOTSUP); return; }
                auto *out = outputPointer<mine_metal_handle>(cpu, s.x[4]);
                const uint64_t diagCap = uint64_t(s.x[6]);
                char *diag = diagCap ? static_cast<char *>(cpu.writable(s.x[5], diagCap)) : nullptr;
                mine_metal_handle handle = 0;
                const int status = create(s.x[0], uint32_t(s.x[1]), uint32_t(s.x[2]),
                                          uint32_t(s.x[3]), out ? &handle : nullptr, diag,
                                          size_t(diagCap));
                if (!status && out) *out = handle;
                s.x[0] = uint64_t(int64_t(status));
            });
        }},
        {"_mine_host_metal_texture_from_video", [](Cpu &cpu, State &s) {
            marshal(cpu, s, -1, [&] {
                using Create = int (*)(mine_metal_handle, uintptr_t, uint32_t, uint32_t, uint32_t,
                                       mine_metal_handle *, char *, size_t);
                const auto create = reinterpret_cast<Create>(
                    metal_symbol("_mine_host_metal_texture_from_video"));
                if (!create) { s.x[0] = uint64_t(-1); setError(cpu, ENOTSUP); return; }
                auto *out = outputPointer<mine_metal_handle>(cpu, s.x[5]);
                const uint64_t diagCap = uint64_t(s.x[7]);
                char *diag = diagCap ? static_cast<char *>(cpu.writable(s.x[6], diagCap)) : nullptr;
                mine_metal_handle handle = 0;
                const int status = create(s.x[0], uintptr_t(s.x[1]), uint32_t(s.x[2]),
                                          uint32_t(s.x[3]), uint32_t(s.x[4]),
                                          out ? &handle : nullptr, diag, size_t(diagCap));
                if (!status && out) *out = handle;
                s.x[0] = uint64_t(int64_t(status));
            });
        }},
        {"_mine_host_metal_render_sampler_create", [](Cpu &cpu, State &s) {
            marshal(cpu, s, -1, [&] {
                using Create = int (*)(mine_metal_handle, const mine_metal_render_sampler_options *,
                                       mine_metal_handle *, char *, size_t);
                const auto create = reinterpret_cast<Create>(
                    metal_symbol("_mine_host_metal_render_sampler_create"));
                if (!create) { s.x[0] = uint64_t(-1); setError(cpu, ENOTSUP); return; }
                const auto *options = inputPointer<mine_metal_render_sampler_options>(cpu, s.x[1]);
                auto *out = outputPointer<mine_metal_handle>(cpu, s.x[2]);
                const uint64_t diagCap = uint64_t(s.x[4]);
                char *diag = diagCap ? static_cast<char *>(cpu.writable(s.x[3], diagCap)) : nullptr;
                if (!options) { s.x[0] = uint64_t(-1); setError(cpu, EFAULT); return; }
                mine_metal_handle handle = 0;
                const int status = create(s.x[0], options, out ? &handle : nullptr, diag,
                                          size_t(diagCap));
                if (!status && out) *out = handle;
                s.x[0] = uint64_t(int64_t(status));
            });
        }},
        {"_mine_host_metal_handle_clone", [](Cpu &cpu, State &s) {
            marshal(cpu, s, -1, [&] {
                using Clone = int (*)(mine_metal_handle, mine_metal_handle *, char *, size_t);
                const auto clone = reinterpret_cast<Clone>(
                    metal_symbol("_mine_host_metal_handle_clone"));
                if (!clone) { s.x[0] = uint64_t(-1); setError(cpu, ENOTSUP); return; }
                auto *out = outputPointer<mine_metal_handle>(cpu, s.x[1]);
                const uint64_t diagCap = uint64_t(s.x[3]);
                char *diag = diagCap ? static_cast<char *>(cpu.writable(s.x[2], diagCap)) : nullptr;
                mine_metal_handle handle = 0;
                const int status = clone(s.x[0], out ? &handle : nullptr, diag, size_t(diagCap));
                if (!status && out) *out = handle;
                s.x[0] = uint64_t(int64_t(status));
            });
        }},
        {"_mine_host_metal_live_objects", [](Cpu &cpu, State &s) {
            marshal(cpu, s, -1, [&] {
                using Read = decltype(&mine_host_metal_live_objects);
                const auto read = reinterpret_cast<Read>(metal_symbol("_mine_host_metal_live_objects"));
                if (!read) { s.x[0] = uint64_t(-1); setError(cpu, ENOTSUP); return; }
                const size_t count = s.x[1], capacity = s.x[3];
                auto *values = count == 6 ? static_cast<uint64_t *>(cpu.writable(s.x[0],6*sizeof(uint64_t))) : nullptr;
                char *diag = capacity ? static_cast<char *>(cpu.writable(s.x[2],capacity)) : nullptr;
                s.x[0] = uint64_t(int64_t(read(values,count,diag,capacity)));
            });
        }},
        {"_mine_host_metal_stats_get", [](Cpu &cpu, State &s) {
            marshal(cpu, s, -1, [&] {
                using Stats = int (*)(mine_metal_handle, void *, size_t, char *, size_t);
                const auto stats = reinterpret_cast<Stats>(metal_symbol("_mine_host_metal_stats_get"));
                const uint64_t size = uint64_t(s.x[2]);
                if (!stats) { s.x[0] = uint64_t(-1); setError(cpu, ENOTSUP); return; }
                void *values = size ? cpu.writable(s.x[1], size) : nullptr;
                const uint64_t diagCap = uint64_t(s.x[4]);
                char *diag = diagCap ? static_cast<char *>(cpu.writable(s.x[3], diagCap)) : nullptr;
                s.x[0] = uint64_t(int64_t(stats(s.x[0], values, size_t(size), diag,
                                                 size_t(diagCap))));
            });
        }},
        {"_mine_host_metal_interop_stats_get", [](Cpu &cpu, State &s) {
            marshal(cpu, s, -1, [&] {
                using Stats = int (*)(mine_metal_handle, void *, size_t, char *, size_t);
                const auto stats = reinterpret_cast<Stats>(
                    metal_symbol("_mine_host_metal_interop_stats_get"));
                const uint64_t size = uint64_t(s.x[2]);
                if (!stats) { s.x[0] = uint64_t(-1); setError(cpu, ENOTSUP); return; }
                void *values = size ? cpu.writable(s.x[1], size) : nullptr;
                const uint64_t diagCap = uint64_t(s.x[4]);
                char *diag = diagCap ? static_cast<char *>(cpu.writable(s.x[3], diagCap)) : nullptr;
                s.x[0] = uint64_t(int64_t(stats(s.x[0], values, size_t(size), diag,
                                                 size_t(diagCap))));
            });
        }},
        {"_mine_host_metal_tensor_create", [](Cpu &cpu, State &s) {
            marshal(cpu, s, -1, [&] {
                using Create = int (*)(mine_metal_handle, uint32_t, uint32_t, uint32_t,
                                       mine_metal_handle *, char *, size_t);
                const auto create = reinterpret_cast<Create>(
                    metal_symbol("_mine_host_metal_tensor_create"));
                if (!create) { s.x[0] = uint64_t(-1); setError(cpu, ENOTSUP); return; }
                auto *out = outputPointer<mine_metal_handle>(cpu, s.x[4]);
                const uint64_t diagCap = uint64_t(s.x[6]);
                char *diag = diagCap ? static_cast<char *>(cpu.writable(s.x[5], diagCap)) : nullptr;
                mine_metal_handle handle = 0;
                const int status = create(s.x[0], uint32_t(s.x[1]), uint32_t(s.x[2]),
                                          uint32_t(s.x[3]), out ? &handle : nullptr, diag,
                                          size_t(diagCap));
                if (!status && out) *out = handle;
                s.x[0] = uint64_t(int64_t(status));
            });
        }},
        {"_mine_host_metal_tensor_create_format", [](Cpu &cpu, State &s) {
            marshal(cpu, s, -1, [&] {
                using Create = int (*)(mine_metal_handle, uint32_t, uint32_t, uint32_t, uint32_t,
                                       mine_metal_handle *, char *, size_t);
                const auto create = reinterpret_cast<Create>(
                    metal_symbol("_mine_host_metal_tensor_create_format"));
                if (!create) { s.x[0] = uint64_t(-1); setError(cpu, ENOTSUP); return; }
                auto *out = outputPointer<mine_metal_handle>(cpu, s.x[5]);
                const uint64_t diagCap = uint64_t(s.x[7]);
                char *diag = diagCap ? static_cast<char *>(cpu.writable(s.x[6], diagCap)) : nullptr;
                mine_metal_handle handle = 0;
                const int status = create(s.x[0], uint32_t(s.x[1]), uint32_t(s.x[2]),
                                          uint32_t(s.x[3]), uint32_t(s.x[4]),
                                          out ? &handle : nullptr, diag, size_t(diagCap));
                if (!status && out) *out = handle;
                s.x[0] = uint64_t(int64_t(status));
            });
        }},
        {"_mine_host_metal_half_create", [](Cpu &cpu, State &s) {
            marshal(cpu, s, -1, [&] {
                using Create = int (*)(mine_metal_handle, uint32_t, uint32_t, mine_metal_handle *,
                                       char *, size_t);
                const auto create = reinterpret_cast<Create>(
                    metal_symbol("_mine_host_metal_half_create"));
                if (!create) { s.x[0] = uint64_t(-1); setError(cpu, ENOTSUP); return; }
                auto *out = outputPointer<mine_metal_handle>(cpu, s.x[3]);
                const uint64_t diagCap = uint64_t(s.x[5]);
                char *diag = diagCap ? static_cast<char *>(cpu.writable(s.x[4], diagCap)) : nullptr;
                mine_metal_handle handle = 0;
                const int status = create(s.x[0], uint32_t(s.x[1]), uint32_t(s.x[2]),
                                          out ? &handle : nullptr, diag, size_t(diagCap));
                if (!status && out) *out = handle;
                s.x[0] = uint64_t(int64_t(status));
            });
        }},
        {"_mine_host_metal_archive_create", [](Cpu &cpu, State &s) {
            marshal(cpu,s,-1,[&] {
                using Create=decltype(&mine_host_metal_archive_create);
                auto create=reinterpret_cast<Create>(metal_symbol("_mine_host_metal_archive_create"));
                if (!create) { s.x[0]=uint64_t(-1);setError(cpu,ENOTSUP);return; }
                const size_t size=s.x[2], capacity=s.x[5];
                const void *data=size ? cpu.readable(s.x[1],size) : nullptr;
                auto *out=outputPointer<mine_metal_handle>(cpu,s.x[3]);
                char *diag=capacity ? static_cast<char *>(cpu.writable(s.x[4],capacity)) : nullptr;
                s.x[0]=uint64_t(int64_t(create(s.x[0],data,size,out,diag,capacity)));
            });
        }},
        {"_mine_host_metal_archive_data", [](Cpu &cpu, State &s) {
            marshal(cpu,s,-1,[&] {
                using Read=decltype(&mine_host_metal_archive_data);
                auto read=reinterpret_cast<Read>(metal_symbol("_mine_host_metal_archive_data"));
                if (!read) { s.x[0]=uint64_t(-1);setError(cpu,ENOTSUP);return; }
                const size_t size=s.x[2], capacity=s.x[5];
                void *data=size ? cpu.writable(s.x[1],size) : nullptr;
                auto *written=outputPointer<size_t>(cpu,s.x[3]);
                char *diag=capacity ? static_cast<char *>(cpu.writable(s.x[4],capacity)) : nullptr;
                s.x[0]=uint64_t(int64_t(read(s.x[0],data,size,written,diag,capacity)));
            });
        }},
        {"_mine_host_metal_compute_pipeline_archive", [](Cpu &cpu, State &s) {
            marshal(cpu,s,-1,[&] {
                using Create=decltype(&mine_host_metal_compute_pipeline_archive);
                auto create=reinterpret_cast<Create>(metal_symbol("_mine_host_metal_compute_pipeline_archive"));
                if (!create) { s.x[0]=uint64_t(-1);setError(cpu,ENOTSUP);return; }
                auto *out=outputPointer<mine_metal_handle>(cpu,s.x[2]);
                auto *info=outputPointer<mine_metal_compute_info>(cpu,s.x[3]);
                const size_t capacity=s.x[5];
                char *diag=capacity ? static_cast<char *>(cpu.writable(s.x[4],capacity)) : nullptr;
                const auto request=metalArchiveRequest(cpu,s.x[6]);
                s.x[0]=uint64_t(int64_t(create(s.x[0],s.x[1],out,info,diag,capacity,request ? &*request : nullptr)));
            });
        }},
        {"_mine_host_metal_compute_pipeline_create", [](Cpu &cpu, State &s) {
            marshal(cpu, s, -1, [&] {
                using Create = int (*)(mine_metal_handle, mine_metal_handle, mine_metal_handle *,
                                       mine_metal_compute_info *, char *, size_t);
                const auto create = reinterpret_cast<Create>(
                    metal_symbol("_mine_host_metal_compute_pipeline_create"));
                if (!create) { s.x[0] = uint64_t(-1); setError(cpu, ENOTSUP); return; }
                auto *out = outputPointer<mine_metal_handle>(cpu, s.x[2]);
                auto *info = outputPointer<mine_metal_compute_info>(cpu, s.x[3]);
                const uint64_t diagCap = uint64_t(s.x[5]);
                char *diag = diagCap ? static_cast<char *>(cpu.writable(s.x[4], diagCap)) : nullptr;
                mine_metal_handle handle = 0;
                const int status = create(s.x[0], s.x[1], out ? &handle : nullptr, info, diag,
                                          size_t(diagCap));
                if (!status && out) *out = handle;
                s.x[0] = uint64_t(int64_t(status));
            });
        }},
        {"_mine_host_metal_compute_command", [](Cpu &cpu, State &s) {
            marshal(cpu, s, -1, [&] {
                using Create = int (*)(mine_metal_handle, mine_metal_handle,
                                       mine_metal_handle *, char *, size_t);
                const auto create = reinterpret_cast<Create>(
                    metal_symbol("_mine_host_metal_compute_command"));
                if (!create) { s.x[0] = uint64_t(-1); setError(cpu, ENOTSUP); return; }
                auto *out = outputPointer<mine_metal_handle>(cpu, s.x[2]);
                const uint64_t diagCap = uint64_t(s.x[4]);
                char *diag = diagCap ? static_cast<char *>(cpu.writable(s.x[3], diagCap)) : nullptr;
                mine_metal_handle handle = 0;
                const int status = create(s.x[0], s.x[1], out ? &handle : nullptr, diag,
                                          size_t(diagCap));
                if (!status && out) *out = handle;
                s.x[0] = uint64_t(int64_t(status));
            });
        }},
        {"_mine_host_metal_compute_set_bytes", [](Cpu &cpu, State &s) {
            marshal(cpu, s, -1, [&] {
                using SetBytes = decltype(&mine_host_metal_compute_set_bytes);
                const auto setBytes = reinterpret_cast<SetBytes>(metal_symbol("_mine_host_metal_compute_set_bytes"));
                if (!setBytes) { s.x[0] = uint64_t(-1); setError(cpu, ENOTSUP); return; }
                const size_t length = size_t(s.x[2]);
                if (!length||length>4096) { s.x[0]=MINE_METAL_INVALID; return; }
                const auto *bytes = cpu.readable(s.x[1], length);
                auto *token = static_cast<uint64_t *>(cpu.writable(s.x[3], sizeof(uint64_t)));
                const size_t cap = size_t(s.x[5]);
                auto *diag = cap ? static_cast<char *>(cpu.writable(s.x[4], cap)) : nullptr;
                s.x[0] = uint64_t(int64_t(setBytes(s.x[0],bytes,length,token,diag,cap)));
            });
        }},
        {"_mine_host_metal_compute_dispatch", [](Cpu &cpu, State &s) {
            marshal(cpu, s, -1, [&] {
                using Dispatch = int (*)(mine_metal_handle, mine_metal_handle,
                                         const mine_metal_compute_grid *,
                                         const mine_metal_compute_binding *, size_t, char *,
                                         size_t);
                const auto dispatch = reinterpret_cast<Dispatch>(
                    metal_symbol("_mine_host_metal_compute_dispatch"));
                if (!dispatch) { s.x[0] = uint64_t(-1); setError(cpu, ENOTSUP); return; }
                const auto *grid = inputPointer<mine_metal_compute_grid>(cpu, s.x[2]);
                if (grid && grid->struct_size == sizeof(mine_metal_compute_indirect_grid)) {
                    const auto *indirect = inputPointer<mine_metal_compute_indirect_grid>(cpu, s.x[2]);
                    grid = indirect ? &indirect->grid : nullptr;
                } else if (grid && grid->struct_size == sizeof(mine_metal_compute_masked_grid)) {
                    const auto *masked = inputPointer<mine_metal_compute_masked_grid>(cpu, s.x[2]);
                    grid = masked ? &masked->grid : nullptr;
                }
                const size_t count = size_t(s.x[4]);
                if (count>MINE_METAL_MAX_COMPUTE_BINDINGS) { s.x[0]=uint64_t(-1);setError(cpu,EINVAL);return; }
                auto *bindings = count ? static_cast<mine_metal_compute_binding *>(
                    cpu.writable(s.x[3], count * sizeof(mine_metal_compute_binding)))
                                       : nullptr;
                const uint64_t diagCap = uint64_t(s.x[6]);
                char *diag = diagCap ? static_cast<char *>(cpu.writable(s.x[5], diagCap)) : nullptr;
                if (!grid) { s.x[0] = uint64_t(-1); setError(cpu, EFAULT); return; }
                s.x[0] = uint64_t(int64_t(dispatch(s.x[0], s.x[1], grid, bindings, count, diag,
                                                   size_t(diagCap))));
            });
        }},
        {"_mine_host_metal_compute_barrier", [](Cpu &cpu, State &s) {
            marshal(cpu, s, -1, [&] {
                using Barrier=decltype(&mine_host_metal_compute_barrier);
                const auto barrier=reinterpret_cast<Barrier>(metal_symbol("_mine_host_metal_compute_barrier"));
                if (!barrier) { s.x[0]=uint64_t(-1); setError(cpu, ENOTSUP); return; }
                const size_t capacity=s.x[2];
                auto *diagnostic=capacity ? static_cast<char *>(cpu.writable(s.x[1], capacity)) : nullptr;
                s.x[0]=uint64_t(int64_t(barrier(s.x[0],diagnostic,capacity)));
            });
        }},
        {"_mine_host_metal_compute_icb_range", [](Cpu &cpu, State &s) {
            marshal(cpu, s, -1, [&] {
                using Range=decltype(&mine_host_metal_compute_icb_range);
                const auto range=reinterpret_cast<Range>(metal_symbol("_mine_host_metal_compute_icb_range"));
                if (!range) { s.x[0]=uint64_t(-1); setError(cpu, ENOTSUP); return; }
                auto *selection=outputPointer<uint64_t>(cpu, s.x[4]);
                if (!selection) { s.x[0]=uint64_t(-1); setError(cpu, EFAULT); return; }
                const size_t capacity=s.x[6];
                auto *diagnostic=capacity ? static_cast<char *>(cpu.writable(s.x[5], capacity)) : nullptr;
                s.x[0]=uint64_t(int64_t(range(s.x[0],s.x[1],s.x[2],uint32_t(s.x[3]),selection,diagnostic,capacity)));
            });
        }},
        {"_mine_host_metal_compute_copy_buffer", [](Cpu &cpu, State &s) {
            marshal(cpu, s, -1, [&] {
                using Copy = decltype(&mine_host_metal_compute_copy_buffer);
                const auto copy = reinterpret_cast<Copy>(metal_symbol("_mine_host_metal_compute_copy_buffer"));
                if (!copy) { s.x[0] = uint64_t(-1); setError(cpu, ENOTSUP); return; }
                const auto *region = inputPointer<mine_metal_buffer_copy>(cpu, s.x[3]);
                const size_t cap = size_t(s.x[5]);
                auto *diag = cap ? static_cast<char *>(cpu.writable(s.x[4], cap)) : nullptr;
                if (!region) { s.x[0] = uint64_t(-1); setError(cpu, EFAULT); return; }
                s.x[0] = uint64_t(int64_t(copy(s.x[0], s.x[1], s.x[2], region, diag, cap)));
            });
        }},
        {"_mine_host_metal_compute_copy", [](Cpu &cpu, State &s) {
            marshal(cpu, s, -1, [&] {
                using Copy = int (*)(mine_metal_handle, mine_metal_handle, mine_metal_handle,
                                     const mine_metal_image_copy *, char *, size_t);
                const auto copy = reinterpret_cast<Copy>(
                    metal_symbol("_mine_host_metal_compute_copy"));
                if (!copy) { s.x[0] = uint64_t(-1); setError(cpu, ENOTSUP); return; }
                constexpr auto baseSize = offsetof(mine_metal_image_copy, level);
                const auto *size = inputPointer<uint32_t>(cpu, s.x[3]);
                if (!size || (*size != baseSize && *size != sizeof(mine_metal_image_copy))) {
                    s.x[0] = MINE_METAL_INVALID;
                    return;
                }
                const auto *info = static_cast<const mine_metal_image_copy *>(cpu.readable(s.x[3], *size));
                const uint64_t diagCap = uint64_t(s.x[5]);
                char *diag = diagCap ? static_cast<char *>(cpu.writable(s.x[4], diagCap)) : nullptr;
                if (!info) { s.x[0] = uint64_t(-1); setError(cpu, EFAULT); return; }
                s.x[0] = uint64_t(int64_t(copy(s.x[0], s.x[1], s.x[2], info, diag,
                                               size_t(diagCap))));
            });
        }},
        {"_mine_host_metal_compute_copy_texture", [](Cpu &cpu, State &s) {
            marshal(cpu, s, -1, [&] {
                using Copy = int (*)(mine_metal_handle, mine_metal_handle, mine_metal_handle,
                                     uint32_t, uint32_t, uint32_t, uint32_t, uint32_t, uint32_t,
                                     char *, size_t);
                const auto copy = reinterpret_cast<Copy>(
                    metal_symbol("_mine_host_metal_compute_copy_texture"));
                if (!copy) { s.x[0] = uint64_t(-1); setError(cpu, ENOTSUP); return; }
                const uint64_t diagCap = stackArgument<uint64_t>(cpu, s, 16);
                char *diag = diagCap ? static_cast<char *>(cpu.writable(stackArgument<uint64_t>(cpu, s, 8), diagCap)) : nullptr;
                s.x[0] = uint64_t(int64_t(copy(
                    s.x[0], s.x[1], s.x[2], uint32_t(s.x[3]), uint32_t(s.x[4]), uint32_t(s.x[5]),
                    uint32_t(s.x[6]), uint32_t(s.x[7]), stackArgument<uint32_t>(cpu, s, 0), diag,
                    size_t(diagCap))));
            });
        }},
        {"_mine_host_metal_compute_copy_texture_region", [](Cpu &cpu, State &s) {
            marshal(cpu, s, -1, [&] {
                using Copy = decltype(&mine_host_metal_compute_copy_texture_region);
                const auto copy = reinterpret_cast<Copy>(metal_symbol("_mine_host_metal_compute_copy_texture_region"));
                if (!copy) { s.x[0] = uint64_t(-1); setError(cpu, ENOTSUP); return; }
                const auto *region = inputPointer<mine_metal_texture_copy>(cpu, s.x[3]);
                const size_t cap = size_t(s.x[5]);
                auto *diag = cap ? static_cast<char *>(cpu.writable(s.x[4], cap)) : nullptr;
                if (!region) { s.x[0] = uint64_t(-1); setError(cpu, EFAULT); return; }
                s.x[0] = uint64_t(int64_t(copy(s.x[0], s.x[1], s.x[2], region, diag, cap)));
            });
        }},
        {"_mine_host_metal_compute_mipmaps", [](Cpu &cpu, State &s) {
            marshal(cpu, s, -1, [&] {
                using Generate = decltype(&mine_host_metal_compute_mipmaps);
                const auto generate = reinterpret_cast<Generate>(metal_symbol("_mine_host_metal_compute_mipmaps"));
                if (!generate) { s.x[0] = uint64_t(-1); setError(cpu, ENOTSUP); return; }
                const size_t cap = size_t(s.x[3]);
                auto *diag = cap ? static_cast<char *>(cpu.writable(s.x[2], cap)) : nullptr;
                s.x[0] = uint64_t(int64_t(generate(s.x[0], s.x[1], diag, cap)));
            });
        }},
        {"_mine_host_metal_queue_create", [](Cpu &cpu, State &s) {
            marshal(cpu, s, -1, [&] {
                using Create = int (*)(mine_metal_handle, mine_metal_handle *, char *, size_t);
                const auto create = reinterpret_cast<Create>(
                    metal_symbol("_mine_host_metal_queue_create"));
                if (!create) { s.x[0] = uint64_t(-1); setError(cpu, ENOTSUP); return; }
                auto *out = outputPointer<mine_metal_handle>(cpu, s.x[1]);
                const uint64_t diagCap = uint64_t(s.x[3]);
                char *diag = diagCap ? static_cast<char *>(cpu.writable(s.x[2], diagCap)) : nullptr;
                mine_metal_handle handle = 0;
                const int status = create(s.x[0], out ? &handle : nullptr, diag, size_t(diagCap));
                if (!status && out) *out = handle;
                s.x[0] = uint64_t(int64_t(status));
            });
        }},
        {"_mine_host_metal_library_create_options", [](Cpu &cpu, State &s) {
            marshal(cpu, s, -1, [&] {
                using Create = int (*)(mine_metal_handle, const void *, size_t,
                                       const mine_metal_source_options *, mine_metal_handle *,
                                       char *, size_t);
                const auto create = reinterpret_cast<Create>(
                    metal_symbol("_mine_host_metal_library_create_options"));
                const uint64_t length = uint64_t(s.x[2]);
                if (!create) { s.x[0] = uint64_t(-1); setError(cpu, ENOTSUP); return; }
                const void *source = length ? cpu.readable(s.x[1], length) : nullptr;
                const auto *options = inputPointer<mine_metal_source_options>(cpu, s.x[3]);
                auto *out = outputPointer<mine_metal_handle>(cpu, s.x[4]);
                const uint64_t diagCap = uint64_t(s.x[6]);
                char *diag = diagCap ? static_cast<char *>(cpu.writable(s.x[5], diagCap)) : nullptr;
                mine_metal_handle handle = 0;
                const int status = create(s.x[0], source, size_t(length), options,
                                          out ? &handle : nullptr, diag, size_t(diagCap));
                if (!status && out) *out = handle;
                s.x[0] = uint64_t(int64_t(status));
            });
        }},
        {"_mine_host_metal_library_create", [](Cpu &cpu, State &s) {
            marshal(cpu, s, -1, [&] {
                using Create = int (*)(mine_metal_handle, const void *, size_t,
                                       mine_metal_handle *, char *, size_t);
                const auto create = reinterpret_cast<Create>(
                    metal_symbol("_mine_host_metal_library_create"));
                const uint64_t length = uint64_t(s.x[2]);
                if (!create) { s.x[0] = uint64_t(-1); setError(cpu, ENOTSUP); return; }
                const void *source = length ? cpu.readable(s.x[1], length) : nullptr;
                auto *out = outputPointer<mine_metal_handle>(cpu, s.x[3]);
                const uint64_t diagCap = uint64_t(s.x[5]);
                char *diag = diagCap ? static_cast<char *>(cpu.writable(s.x[4], diagCap)) : nullptr;
                mine_metal_handle handle = 0;
                const int status = create(s.x[0], source, size_t(length), out ? &handle : nullptr,
                                          diag, size_t(diagCap));
                if (!status && out) *out = handle;
                s.x[0] = uint64_t(int64_t(status));
            });
        }},
        {"_mine_host_metal_library_count", [](Cpu &cpu, State &s) {
            marshal(cpu, s, -1, [&] {
                using Count = int (*)(mine_metal_handle, uint64_t *, char *, size_t);
                const auto count = reinterpret_cast<Count>(
                    metal_symbol("_mine_host_metal_library_count"));
                if (!count) { s.x[0] = uint64_t(-1); setError(cpu, ENOTSUP); return; }
                auto *value = outputPointer<uint64_t>(cpu, s.x[1]);
                const uint64_t diagCap = uint64_t(s.x[3]);
                char *diag = diagCap ? static_cast<char *>(cpu.writable(s.x[2], diagCap)) : nullptr;
                s.x[0] = uint64_t(int64_t(count(s.x[0], value, diag, size_t(diagCap))));
            });
        }},
        {"_mine_host_metal_library_entry", [](Cpu &cpu, State &s) {
            marshal(cpu, s, -1, [&] {
                using Entry = int (*)(mine_metal_handle, uint64_t, mine_metal_function_info *,
                                      char *, size_t);
                const auto entry = reinterpret_cast<Entry>(
                    metal_symbol("_mine_host_metal_library_entry"));
                if (!entry) { s.x[0] = uint64_t(-1); setError(cpu, ENOTSUP); return; }
                auto *info = outputPointer<mine_metal_function_info>(cpu, s.x[2]);
                const uint64_t diagCap = uint64_t(s.x[4]);
                char *diag = diagCap ? static_cast<char *>(cpu.writable(s.x[3], diagCap)) : nullptr;
                s.x[0] = uint64_t(int64_t(entry(s.x[0], s.x[1], info, diag, size_t(diagCap))));
            });
        }},
        {"_mine_host_metal_function_create", [](Cpu &cpu, State &s) {
            marshal(cpu, s, -1, [&] {
                using Create = int (*)(mine_metal_handle, const char *, mine_metal_handle *,
                                       mine_metal_function_info *, char *, size_t);
                const auto create = reinterpret_cast<Create>(
                    metal_symbol("_mine_host_metal_function_create"));
                if (!create) { s.x[0] = uint64_t(-1); setError(cpu, ENOTSUP); return; }
                const char *name = cpu.cString(s.x[1]).data();
                auto *out = outputPointer<mine_metal_handle>(cpu, s.x[2]);
                auto *info = outputPointer<mine_metal_function_info>(cpu, s.x[3]);
                const uint64_t diagCap = uint64_t(s.x[5]);
                char *diag = diagCap ? static_cast<char *>(cpu.writable(s.x[4], diagCap)) : nullptr;
                mine_metal_handle handle = 0;
                const int status = create(s.x[0], name, out ? &handle : nullptr, info, diag,
                                          size_t(diagCap));
                if (!status && out) *out = handle;
                s.x[0] = uint64_t(int64_t(status));
            });
        }},
        {"_mine_host_metal_function_create_constants", [](Cpu &cpu, State &s) {
            marshal(cpu, s, -1, [&] {
                using Create = int (*)(mine_metal_handle, const char *, const mine_shader_constant *, size_t,
                                       mine_metal_handle *, mine_metal_function_info *, char *, size_t);
                const auto create = reinterpret_cast<Create>(metal_symbol("_mine_host_metal_function_create_constants"));
                if (!create) { s.x[0] = uint64_t(-1); setError(cpu, ENOTSUP); return; }
                const auto count = uint64_t(s.x[3]);
                if (count > SIZE_MAX / sizeof(mine_shader_constant)) {
                    s.x[0] = uint64_t(-1); setError(cpu, EOVERFLOW); return;
                }
                const auto name = cpu.cString(s.x[1]);
                const auto *values = count ? static_cast<const mine_shader_constant *>(
                    cpu.readable(s.x[2], size_t(count) * sizeof(mine_shader_constant))) : nullptr;
                auto *out = outputPointer<mine_metal_handle>(cpu, s.x[4]);
                auto *info = outputPointer<mine_metal_function_info>(cpu, s.x[5]);
                const auto diagCap = uint64_t(s.x[7]);
                char *diag = diagCap ? static_cast<char *>(cpu.writable(s.x[6], diagCap)) : nullptr;
                mine_metal_handle handle = 0;
                const int status = create(s.x[0], name.data(), values, size_t(count), out ? &handle : nullptr,
                                          info, diag, size_t(diagCap));
                if (!status && out) *out = handle;
                s.x[0] = uint64_t(int64_t(status));
            });
        }},
        {"_mine_host_metal_function_words", [](Cpu &cpu, State &s) {
            marshal(cpu, s, -1, [&] {
                using Words = int (*)(mine_metal_handle, uint32_t *, uint64_t, uint64_t *, char *,
                                      size_t);
                const auto words = reinterpret_cast<Words>(
                    metal_symbol("_mine_host_metal_function_words"));
                if (!words) { s.x[0] = uint64_t(-1); setError(cpu, ENOTSUP); return; }
                const uint64_t capacity = uint64_t(s.x[2]);
                auto *buffer = capacity ? static_cast<uint32_t *>(
                    cpu.writable(s.x[1], capacity * sizeof(uint32_t)))
                                       : nullptr;
                auto *count = outputPointer<uint64_t>(cpu, s.x[3]);
                const uint64_t diagCap = uint64_t(s.x[5]);
                char *diag = diagCap ? static_cast<char *>(cpu.writable(s.x[4], diagCap)) : nullptr;
                uint64_t total = 0;
                const int status = words(s.x[0], buffer, capacity, count ? &total : nullptr, diag,
                                         size_t(diagCap));
                if (count) *count = total;
                s.x[0] = uint64_t(int64_t(status));
            });
        }},
        {"_mine_host_metal_function_metrics", [](Cpu &cpu, State &s) {
            marshal(cpu, s, -1, [&] {
                using Metrics = int (*)(mine_metal_handle, mine_metal_compile_metrics *, char *,
                                        size_t);
                const auto metrics = reinterpret_cast<Metrics>(
                    metal_symbol("_mine_host_metal_function_metrics"));
                if (!metrics) { s.x[0] = uint64_t(-1); setError(cpu, ENOTSUP); return; }
                auto *value = outputPointer<mine_metal_compile_metrics>(cpu, s.x[1]);
                const uint64_t diagCap = uint64_t(s.x[3]);
                char *diag = diagCap ? static_cast<char *>(cpu.writable(s.x[2], diagCap)) : nullptr;
                s.x[0] = uint64_t(int64_t(metrics(s.x[0], value, diag, size_t(diagCap))));
            });
        }},
        {"_mine_host_metal_render_pipeline_archive", [](Cpu &cpu, State &s) {
            marshal(cpu,s,-1,[&] {
                using Create=decltype(&mine_host_metal_render_pipeline_archive);
                auto create=reinterpret_cast<Create>(metal_symbol("_mine_host_metal_render_pipeline_archive"));
                if (!create) { s.x[0]=uint64_t(-1);setError(cpu,ENOTSUP);return; }
                const auto *options=inputPointer<mine_metal_render_options>(cpu,s.x[2]);
                if (!options || options->attribute_count>31) { s.x[0]=uint64_t(-1);setError(cpu,EFAULT);return; }
                const auto *attributes=options->attribute_count ? static_cast<const mine_metal_vertex_attribute *>(
                    cpu.readable(s.x[3],size_t(options->attribute_count)*sizeof(mine_metal_vertex_attribute))) : nullptr;
                auto *out=outputPointer<mine_metal_handle>(cpu,s.x[4]);
                const size_t capacity=s.x[6];
                char *diag=capacity ? static_cast<char *>(cpu.writable(s.x[5],capacity)) : nullptr;
                const auto request=metalArchiveRequest(cpu,s.x[7]);
                s.x[0]=uint64_t(int64_t(create(s.x[0],s.x[1],options,attributes,out,diag,capacity,
                                              request ? &*request : nullptr)));
            });
        }},
        {"_mine_host_metal_render_pipeline_create", [](Cpu &cpu, State &s) {
            marshal(cpu, s, -1, [&] {
                using Create = int (*)(mine_metal_handle, mine_metal_handle,
                                       const mine_metal_render_options *,
                                       const mine_metal_vertex_attribute *,
                                       mine_metal_handle *, char *, size_t);
                const auto create = reinterpret_cast<Create>(
                    metal_symbol("_mine_host_metal_render_pipeline_create"));
                if (!create) { s.x[0] = uint64_t(-1); setError(cpu, ENOTSUP); return; }
                const auto *options = inputPointer<mine_metal_render_options>(cpu, s.x[2]);
                const uint32_t attributes = options ? options->attribute_count : 0;
                const auto *vertex = attributes ? static_cast<const mine_metal_vertex_attribute *>(
                    cpu.readable(s.x[3], size_t(attributes) * sizeof(mine_metal_vertex_attribute)))
                                               : nullptr;
                auto *out = outputPointer<mine_metal_handle>(cpu, s.x[4]);
                const uint64_t diagCap = uint64_t(s.x[6]);
                char *diag = diagCap ? static_cast<char *>(cpu.writable(s.x[5], diagCap)) : nullptr;
                if (!options || (attributes && !vertex)) {
                    s.x[0] = uint64_t(-1); setError(cpu, EFAULT); return;
                }
                mine_metal_handle handle = 0;
                const int status = create(s.x[0], s.x[1], options, vertex,
                                          out ? &handle : nullptr, diag, size_t(diagCap));
                if (!status && out) *out = handle;
                s.x[0] = uint64_t(int64_t(status));
            });
        }},
        {"_mine_host_metal_buffer_create", [](Cpu &cpu, State &s) {
            marshal(cpu, s, -1, [&] {
                using Create = int (*)(mine_metal_handle, uint64_t, uint32_t,
                                       mine_metal_handle *, char *, size_t);
                const auto create = reinterpret_cast<Create>(
                    metal_symbol("_mine_host_metal_buffer_create"));
                if (!create) { s.x[0] = uint64_t(-1); setError(cpu, ENOTSUP); return; }
                auto *out = outputPointer<mine_metal_handle>(cpu, s.x[3]);
                const uint64_t diagCap = uint64_t(s.x[5]);
                char *diag = diagCap ? static_cast<char *>(cpu.writable(s.x[4], diagCap)) : nullptr;
                mine_metal_handle handle = 0;
                const int status = create(s.x[0], s.x[1], uint32_t(s.x[2]),
                                          out ? &handle : nullptr, diag, size_t(diagCap));
                if (!status && out) *out = handle;
                s.x[0] = uint64_t(int64_t(status));
            });
        }},
        {"_mine_host_metal_buffer_contents", [](Cpu &cpu, State &s) {
            marshal(cpu, s, 0, [&] {
                using Contents = void *(*)(mine_metal_handle, void **, uint64_t *, char *, size_t);
                static const auto contents = reinterpret_cast<Contents>(metal_symbol("_mine_host_metal_buffer_mapping_span"));
                if (!contents) { s.x[0] = 0; setError(cpu, ENOTSUP); return; }
                const uint64_t diagCap = uint64_t(s.x[2]);
                char *diag = diagCap ? static_cast<char *>(cpu.writable(s.x[1], diagCap)) : nullptr;
                void *base = nullptr;
                uint64_t length = 0;
                const auto address = reinterpret_cast<uintptr_t>(contents(s.x[0], &base, &length, diag, size_t(diagCap)));
                if (address) cpu.mapMetalBuffer(s.x[0], reinterpret_cast<uintptr_t>(base), length);
                s.x[0] = address;
            });
        }},
        {"_mine_host_metal_heap_operation", [](Cpu &cpu, State &s) {
            marshal(cpu, s, -1, [&] {
                static const auto operation = reinterpret_cast<decltype(&mine_host_metal_heap_operation)>(
                    metal_symbol("_mine_host_metal_heap_operation"));
                if (!operation) { s.x[0] = MINE_METAL_UNSUPPORTED; return; }
                const auto *input = inputPointer<mine_metal_heap_request>(cpu, s.x[1]);
                auto *out = outputPointer<mine_metal_heap_result>(cpu, s.x[2]);
                const size_t capacity = s.x[4];
                auto *diag = capacity ? static_cast<char *>(cpu.writable(s.x[3], capacity)) : nullptr;
                mine_metal_heap_result result{};
                s.x[0] = operation(s.x[0], input, out ? &result : nullptr, diag, capacity);
                if (out) *out = result;
            });
        }},
        {"_mine_host_metal_queue_marker", [](Cpu &cpu, State &s) {
            marshal(cpu, s, -1, [&] {
                static const auto create = reinterpret_cast<decltype(&mine_host_metal_queue_marker)>(
                    metal_symbol("_mine_host_metal_queue_marker"));
                if (!create) { s.x[0] = MINE_METAL_UNSUPPORTED; return; }
                auto *out = outputPointer<mine_metal_handle>(cpu, s.x[1]);
                const size_t capacity = s.x[3];
                char *diag = capacity ? static_cast<char *>(cpu.writable(s.x[2], capacity)) : nullptr;
                mine_metal_handle handle = 0;
                const int status = create(s.x[0], out ? &handle : nullptr, diag, capacity);
                if (out) *out = handle;
                s.x[0] = status;
            });
        }},
        {"_mine_host_metal_pass_fence_create", [](Cpu &cpu, State &s) {
            marshal(cpu,s,-1,[&] {
                static const auto create=reinterpret_cast<decltype(&mine_host_metal_pass_fence_create)>(
                    metal_symbol("_mine_host_metal_pass_fence_create"));
                if (!create) { s.x[0]=MINE_METAL_UNSUPPORTED; return; }
                auto *out=outputPointer<mine_metal_handle>(cpu,s.x[1]);
                const size_t capacity=s.x[3];
                char *diag=capacity?static_cast<char *>(cpu.writable(s.x[2],capacity)):nullptr;
                mine_metal_handle handle=0;
                s.x[0]=create(s.x[0],out?&handle:nullptr,diag,capacity);
                if (out) *out=handle;
            });
        }},
        {"_mine_host_metal_pass_fence_encode", [](Cpu &cpu, State &s) {
            marshal(cpu,s,-1,[&] {
                static const auto encode=reinterpret_cast<decltype(&mine_host_metal_pass_fence_encode)>(
                    metal_symbol("_mine_host_metal_pass_fence_encode"));
                if (!encode) { s.x[0]=MINE_METAL_UNSUPPORTED; return; }
                const size_t capacity=s.x[5];
                char *diag=capacity?static_cast<char *>(cpu.writable(s.x[4],capacity)):nullptr;
                s.x[0]=encode(s.x[0],s.x[1],uint32_t(s.x[2]),uint32_t(s.x[3]),diag,capacity);
            });
        }},
        {"_mine_host_metal_event_create", [](Cpu &cpu, State &s) {
            marshal(cpu, s, -1, [&] {
                static const auto create = reinterpret_cast<decltype(&mine_host_metal_event_create)>(
                    metal_symbol("_mine_host_metal_event_create"));
                if (!create) { s.x[0] = MINE_METAL_UNSUPPORTED; return; }
                auto *out = outputPointer<mine_metal_handle>(cpu, s.x[1]);
                const size_t capacity = s.x[3];
                char *diag = capacity ? static_cast<char *>(cpu.writable(s.x[2], capacity)) : nullptr;
                mine_metal_handle handle = 0;
                const int status = create(s.x[0], out ? &handle : nullptr, diag, capacity);
                if (out) *out = handle;
                s.x[0] = status;
            });
        }},
        {"_mine_host_metal_shared_event_create", [](Cpu &cpu, State &s) {
            marshal(cpu, s, -1, [&] {
                static const auto create = reinterpret_cast<decltype(&mine_host_metal_shared_event_create)>(
                    metal_symbol("_mine_host_metal_shared_event_create"));
                if (!create) { s.x[0] = MINE_METAL_UNSUPPORTED; return; }
                auto *out = outputPointer<mine_metal_handle>(cpu, s.x[1]);
                const auto capacity = s.x[3];
                auto *diag = capacity ? static_cast<char *>(cpu.writable(s.x[2], capacity)) : nullptr;
                mine_metal_handle result = 0;
                s.x[0] = create(s.x[0], out ? &result : nullptr, diag, capacity);
                if (out) *out = result;
            });
        }},
        {"_mine_host_metal_event_handle_create", [](Cpu &cpu, State &s) {
            marshal(cpu, s, -1, [&] {
                static const auto create = reinterpret_cast<decltype(&mine_host_metal_event_handle_create)>(
                    metal_symbol("_mine_host_metal_event_handle_create"));
                if (!create) { s.x[0] = MINE_METAL_UNSUPPORTED; return; }
                auto *out = outputPointer<mine_metal_handle>(cpu, s.x[1]);
                const auto capacity = s.x[3];
                auto *diag = capacity ? static_cast<char *>(cpu.writable(s.x[2], capacity)) : nullptr;
                mine_metal_handle result = 0;
                s.x[0] = create(s.x[0], out ? &result : nullptr, diag, capacity);
                if (out) *out = result;
            });
        }},
        {"_mine_host_metal_event_handle_encode", [](Cpu &cpu, State &s) {
            marshal(cpu, s, -1, [&] {
                static const auto encode = reinterpret_cast<decltype(&mine_host_metal_event_handle_encode)>(
                    metal_symbol("_mine_host_metal_event_handle_encode"));
                if (!encode) { s.x[0] = MINE_METAL_UNSUPPORTED; return; }
                auto *out = outputPointer<mine_metal_event_token>(cpu, s.x[1]);
                const auto capacity = s.x[3];
                auto *diag = capacity ? static_cast<char *>(cpu.writable(s.x[2], capacity)) : nullptr;
                mine_metal_event_token token{};
                s.x[0] = encode(s.x[0], out ? &token : nullptr, diag, capacity);
                if (out && s.x[0] == MINE_METAL_OK) *out = token;
            });
        }},
        {"_mine_host_metal_event_handle_decode", [](Cpu &cpu, State &s) {
            marshal(cpu, s, -1, [&] {
                static const auto decode = reinterpret_cast<decltype(&mine_host_metal_event_handle_decode)>(
                    metal_symbol("_mine_host_metal_event_handle_decode"));
                if (!decode) { s.x[0] = MINE_METAL_UNSUPPORTED; return; }
                const auto *input = inputPointer<mine_metal_event_token>(cpu, s.x[0]);
                const auto token = input ? *input : mine_metal_event_token{};
                const bool hasOutput = outputPointer<mine_metal_handle>(cpu, s.x[1]) != nullptr;
                char diag[256]{};
                const auto capacity = std::min<size_t>(s.x[3], sizeof(diag));
                if (capacity) cpu.writable(s.x[2], capacity);
                mine_metal_handle result = 0;
                auto perform = [&] { return decode(input ? &token : nullptr, hasOutput ? &result : nullptr,
                                                   diag, capacity); };
                const int status = loaderDepth ? perform() : cpu.withoutExecutionLock(perform);
                if (hasOutput) cpu.write(s.x[1], &result, sizeof(result));
                if (capacity) cpu.write(s.x[2], diag, std::min(capacity, std::strlen(diag) + 1));
                s.x[0] = status;
            });
        }},
        {"_mine_host_metal_event_handle_open", [](Cpu &cpu, State &s) {
            marshal(cpu, s, -1, [&] {
                static const auto open = reinterpret_cast<decltype(&mine_host_metal_event_handle_open)>(
                    metal_symbol("_mine_host_metal_event_handle_open"));
                if (!open) { s.x[0] = MINE_METAL_UNSUPPORTED; return; }
                auto *out = outputPointer<mine_metal_handle>(cpu, s.x[2]);
                const auto capacity = s.x[4];
                auto *diag = capacity ? static_cast<char *>(cpu.writable(s.x[3], capacity)) : nullptr;
                mine_metal_handle result = 0;
                s.x[0] = open(s.x[0], s.x[1], out ? &result : nullptr, diag, capacity);
                if (out) *out = result;
            });
        }},
        {"_mine_host_metal_event_encode", [](Cpu &cpu, State &s) {
            marshal(cpu, s, -1, [&] {
                static const auto encode = reinterpret_cast<decltype(&mine_host_metal_event_encode)>(
                    metal_symbol("_mine_host_metal_event_encode"));
                if (!encode) { s.x[0] = MINE_METAL_UNSUPPORTED; return; }
                auto *out = outputPointer<mine_metal_handle>(cpu, s.x[4]);
                const size_t capacity = s.x[6];
                char *diag = capacity ? static_cast<char *>(cpu.writable(s.x[5], capacity)) : nullptr;
                mine_metal_handle handle = 0;
                const int status = encode(s.x[0], s.x[1], s.x[2], static_cast<uint32_t>(s.x[3]),
                                          out ? &handle : nullptr, diag, capacity);
                if (out) *out = handle;
                s.x[0] = status;
            });
        }},
        {"_mine_host_metal_event_encode_on_device", [](Cpu &cpu, State &s) {
            marshal(cpu, s, -1, [&] {
                static const auto encode = reinterpret_cast<decltype(&mine_host_metal_event_encode_on_device)>(
                    metal_symbol("_mine_host_metal_event_encode_on_device"));
                if (!encode) { s.x[0] = MINE_METAL_UNSUPPORTED; return; }
                auto *out = outputPointer<mine_metal_handle>(cpu, s.x[5]);
                const size_t capacity = s.x[7];
                auto *diag = capacity ? static_cast<char *>(cpu.writable(s.x[6], capacity)) : nullptr;
                mine_metal_handle result = 0;
                s.x[0] = encode(s.x[0], s.x[1], s.x[2], s.x[3], static_cast<uint32_t>(s.x[4]),
                                out ? &result : nullptr, diag, capacity);
                if (out) *out = result;
            });
        }},
        {"_mine_host_metal_event_get_value", [](Cpu &cpu, State &s) {
            marshal(cpu, s, -1, [&] {
                static const auto fn = reinterpret_cast<decltype(&mine_host_metal_event_get_value)>(
                    metal_symbol("_mine_host_metal_event_get_value"));
                if (!fn) { s.x[0] = MINE_METAL_UNSUPPORTED; return; }
                auto *out = outputPointer<uint64_t>(cpu, s.x[1]);
                const size_t capacity = s.x[3];
                char *diag = capacity ? static_cast<char *>(cpu.writable(s.x[2], capacity)) : nullptr;
                uint64_t value = 0;
                const int status = fn(s.x[0], out ? &value : nullptr, diag, capacity);
                if (out) *out = value;
                s.x[0] = status;
            });
        }},
        {"_mine_host_metal_event_set_value", [](Cpu &cpu, State &s) {
            marshal(cpu, s, -1, [&] {
                static const auto fn = reinterpret_cast<decltype(&mine_host_metal_event_set_value)>(
                    metal_symbol("_mine_host_metal_event_set_value"));
                if (!fn) { s.x[0] = MINE_METAL_UNSUPPORTED; return; }
                char diag[256]{};
                const auto capacity = std::min<size_t>(s.x[3], sizeof(diag));
                if (capacity) cpu.writable(s.x[2], capacity);
                auto perform = [&] { return fn(s.x[0], s.x[1], diag, capacity); };
                const int status = loaderDepth ? perform() : cpu.withoutExecutionLock(perform);
                if (capacity) cpu.write(s.x[2], diag, std::min(capacity, std::strlen(diag) + 1));
                s.x[0] = status;
            });
        }},
        {"_mine_host_metal_event_wait_value", [](Cpu &cpu, State &s) {
            marshal(cpu, s, -1, [&] {
                static const auto fn = reinterpret_cast<decltype(&mine_host_metal_event_wait_value)>(
                    metal_symbol("_mine_host_metal_event_wait_value"));
                if (!fn) { s.x[0] = MINE_METAL_UNSUPPORTED; return; }
                const bool hasOutput = outputPointer<uint64_t>(cpu, s.x[3]) != nullptr;
                char diag[256]{};
                const auto capacity = std::min<size_t>(s.x[5], sizeof(diag));
                if (capacity) cpu.writable(s.x[4], capacity);
                uint64_t signaled = 0;
                auto perform = [&] {
                    return fn(s.x[0], s.x[1], s.x[2], hasOutput ? &signaled : nullptr, diag, capacity);
                };
                // The signaling command may still need to be encoded by
                // another guest thread while this listener is waiting.
                const int status = loaderDepth || !s.x[2] ? perform() : cpu.withoutExecutionLock(perform);
                if (hasOutput) cpu.write(s.x[3], &signaled, sizeof(signaled));
                if (capacity) cpu.write(s.x[4], diag, std::min(capacity, std::strlen(diag) + 1));
                s.x[0] = status;
            });
        }},
        {"_mine_host_metal_command_create", [](Cpu &cpu, State &s) {
            marshal(cpu, s, -1, [&] {
                using Create = int (*)(mine_metal_handle, uint32_t, uint32_t,
                                       const mine_metal_pass_options *, mine_metal_handle *,
                                       char *, size_t);
                const auto create = reinterpret_cast<Create>(
                    metal_symbol("_mine_host_metal_command_create"));
                if (!create) { s.x[0] = uint64_t(-1); setError(cpu, ENOTSUP); return; }
                const auto *pass = inputPointer<mine_metal_pass_options>(cpu, s.x[3]);
                auto *out = outputPointer<mine_metal_handle>(cpu, s.x[4]);
                const uint64_t diagCap = uint64_t(s.x[6]);
                char *diag = diagCap ? static_cast<char *>(cpu.writable(s.x[5], diagCap)) : nullptr;
                mine_metal_handle handle = 0;
                const int status = create(s.x[0], uint32_t(s.x[1]), uint32_t(s.x[2]), pass,
                                          out ? &handle : nullptr, diag, size_t(diagCap));
                if (!status && out) *out = handle;
                s.x[0] = uint64_t(int64_t(status));
            });
        }},
        {"_mine_host_metal_encoder_draw", [](Cpu &cpu, State &s) {
            marshal(cpu, s, -1, [&] {
                using Draw = int (*)(mine_metal_handle, mine_metal_handle, mine_metal_handle,
                                     uint64_t, const void *, size_t, uint32_t, uint32_t, char *,
                                     size_t);
                const auto draw = reinterpret_cast<Draw>(
                    metal_symbol("_mine_host_metal_encoder_draw"));
                const uint64_t length = uint64_t(s.x[5]);
                if (!draw) { s.x[0] = uint64_t(-1); setError(cpu, ENOTSUP); return; }
                const void *fragment = length ? cpu.readable(s.x[4], length) : nullptr;
                const uint64_t diagCap = stackArgument<uint64_t>(cpu, s, 8);
                char *diag = diagCap ? static_cast<char *>(cpu.writable(stackArgument<uint64_t>(cpu, s, 0), diagCap)) : nullptr;
                s.x[0] = uint64_t(int64_t(draw(s.x[0], s.x[1], s.x[2], s.x[3], fragment,
                                               size_t(length), uint32_t(s.x[6]),
                                               uint32_t(s.x[7]), diag, size_t(diagCap))));
            });
        }},
        {"_mine_host_metal_command_commit", [](Cpu &cpu, State &s) {
            marshal(cpu, s, -1, [&] {
                using Commit = int (*)(mine_metal_handle, char *, size_t);
                const auto commit = reinterpret_cast<Commit>(
                    metal_symbol("_mine_host_metal_command_commit"));
                if (!commit) { s.x[0] = uint64_t(-1); setError(cpu, ENOTSUP); return; }
                const uint64_t diagCap = uint64_t(s.x[2]);
                char *diag = diagCap ? static_cast<char *>(cpu.writable(s.x[1], diagCap)) : nullptr;
                s.x[0] = uint64_t(int64_t(commit(s.x[0], diag, size_t(diagCap))));
            });
        }},
        {"_mine_host_metal_command_commit_ordered", [](Cpu &cpu, State &s) {
            marshal(cpu, s, -1, [&] {
                static const auto commit = reinterpret_cast<decltype(&mine_host_metal_command_commit_ordered)>(
                    metal_symbol("_mine_host_metal_command_commit_ordered"));
                if (!commit) { s.x[0] = MINE_METAL_UNSUPPORTED; return; }
                auto *out = outputPointer<uint32_t>(cpu, s.x[2]);
                const size_t capacity = s.x[4];
                char *diag = capacity ? static_cast<char *>(cpu.writable(s.x[3], capacity)) : nullptr;
                uint32_t scheduled = 0;
                const int status = commit(s.x[0], s.x[1], out ? &scheduled : nullptr, diag, capacity);
                if (out) *out = scheduled;
                s.x[0] = status;
            });
        }},
        {"_mine_host_metal_command_wait_scheduled", [](Cpu &cpu, State &s) {
            marshal(cpu, s, -1, [&] {
                static const auto wait = reinterpret_cast<decltype(&mine_host_metal_command_wait_scheduled)>(
                    metal_symbol("_mine_host_metal_command_wait_scheduled"));
                if (!wait) { s.x[0] = MINE_METAL_UNSUPPORTED; return; }
                char diag[2048]{};
                const size_t capacity = std::min<size_t>(s.x[3], sizeof(diag));
                if (capacity) cpu.writable(s.x[2], capacity);
                auto perform = [&] { return wait(s.x[0], s.x[1], diag, capacity); };
                const int status = loaderDepth ? perform() : cpu.withoutExecutionLock(perform);
                if (capacity) cpu.write(s.x[2], diag, std::min(capacity, std::strlen(diag) + 1));
                s.x[0] = status;
            });
        }},
        {"_mine_host_metal_command_finish", [](Cpu &cpu, State &s) {
            marshal(cpu, s, -1, [&] {
                using Finish = int (*)(mine_metal_handle, uint64_t, char *, size_t);
                const auto finish = reinterpret_cast<Finish>(
                    metal_symbol("_mine_host_metal_command_finish"));
                if (!finish) { s.x[0] = uint64_t(-1); setError(cpu, ENOTSUP); return; }
                char diag[2048]{};
                const size_t capacity = std::min<size_t>(s.x[3], sizeof(diag));
                if (capacity) cpu.writable(s.x[2], capacity);
                auto perform = [&] { return finish(s.x[0], s.x[1], diag, capacity); };
                const int status = loaderDepth ? perform() : cpu.withoutExecutionLock(perform);
                if (capacity) cpu.write(s.x[2], diag, std::min(capacity, std::strlen(diag) + 1));
                s.x[0] = status;
            });
        }},
        {"_mine_host_metal_command_readback", [](Cpu &cpu, State &s) {
            marshal(cpu, s, -1, [&] {
                using Readback = int (*)(mine_metal_handle, void *, size_t, uint64_t, char *,
                                         size_t);
                const auto readback = reinterpret_cast<Readback>(
                    metal_symbol("_mine_host_metal_command_readback"));
                const uint64_t length = uint64_t(s.x[2]);
                if (!readback) { s.x[0] = uint64_t(-1); setError(cpu, ENOTSUP); return; }
                void *bytes = length ? cpu.writable(s.x[1], length) : nullptr;
                const uint64_t diagCap = uint64_t(s.x[5]);
                char *diag = diagCap ? static_cast<char *>(cpu.writable(s.x[4], diagCap)) : nullptr;
                s.x[0] = uint64_t(int64_t(readback(s.x[0], bytes, size_t(length), s.x[3], diag,
                                                   size_t(diagCap))));
            });
        }},
        {"_mine_host_metal_command_state", [](Cpu &cpu, State &s) {
            marshal(cpu, s, -1, [&] {
                using State_ = int (*)(mine_metal_handle, char *, size_t);
                const auto state = reinterpret_cast<State_>(
                    metal_symbol("_mine_host_metal_command_state"));
                if (!state) { s.x[0] = uint64_t(-1); setError(cpu, ENOTSUP); return; }
                const uint64_t diagCap = uint64_t(s.x[2]);
                char *diag = diagCap ? static_cast<char *>(cpu.writable(s.x[1], diagCap)) : nullptr;
                s.x[0] = uint64_t(int64_t(state(s.x[0], diag, size_t(diagCap))));
            });
        }},
        {"_mine_host_metal_handle_release", [](Cpu &cpu, State &s) {
            marshal(cpu, s, -1, [&] {
                using Release = int (*)(mine_metal_handle, char *, size_t);
                const auto release = reinterpret_cast<Release>(
                    metal_symbol("_mine_host_metal_handle_release"));
                if (!release) { s.x[0] = uint64_t(-1); setError(cpu, ENOTSUP); return; }
                const uint64_t diagCap = uint64_t(s.x[2]);
                char *diag = diagCap ? static_cast<char *>(cpu.writable(s.x[1], diagCap)) : nullptr;
                const int status = release(s.x[0], diag, size_t(diagCap));
                if (!status) cpu.unmapMetalBuffer(s.x[0]);
                s.x[0] = uint64_t(int64_t(status));
            });
        }},
        // ---- font file registration ----------------------------------------
        // CoreText's CTFontManagerRegisterFontsForURL reaches these. There is no
        // host implementation on either architecture (the x86_64 image imports
        // them through a .tbd whose bridge lookup returns zero), so reporting a
        // launch-time success would be a lie: return the documented "failed"
        // status and leave the font catalog untouched.
        {"_mine_host_font_register_file", [](Cpu &cpu, State &s) {
            (void)optionalString(cpu, s.x[0]);
            s.x[0] = 8; // MINE_FONT_REGISTER_FAILED
        }},
        {"_mine_host_font_unregister_file", [](Cpu &cpu, State &s) {
            (void)optionalString(cpu, s.x[0]);
            s.x[0] = 9; // MINE_FONT_REGISTER_NOT_REGISTERED
        }},
        // CoreVideo returns a lease for each import. Identical GPU surfaces can
        // share a GLuint while each returned lease is released independently.
        {"_mine_host_cgl_cv_texture_write", [](Cpu &cpu, State &s) {
            marshal(cpu, s, kCGLBadAddress, [&] {
                static const auto write = reinterpret_cast<decltype(&mine_host_cgl_cv_texture_write)>(
                    opengl_symbol("_mine_host_cgl_cv_texture_write"));
                auto *identity = outputPointer<uint64_t>(cpu, s.x[5]);
                auto *name = outputPointer<GLuint>(cpu, s.x[6]);
                if (!identity || !name) { s.x[0] = kCGLBadAddress; return; }
                *name = 0;
                const GLsizei width = s.x[1], height = s.x[2];
                const uint32_t row = s.x[4];
                if (width <= 0 || height <= 0 || uint64_t(width) * 4 > row) { s.x[0] = kCGLBadValue; return; }
                const auto size = uint64_t(height - 1) * row + uint64_t(width) * 4;
                const void *pixels = cpu.readable(s.x[3], size);
                auto it = cpu.process_.cvTextures.find(*identity);
                if (*identity && it == cpu.process_.cvTextures.end()) { s.x[0] = kCGLBadValue; return; }
                uintptr_t texture = *identity ? it->second : 0;
                auto context = reinterpret_cast<CGLContextObj>(cpu.resolveHostHandle(s.x[0]));
                s.x[0] = write(context, width, height, pixels, row, &texture, name);
                if (!s.x[0] && !*identity) {
                    const auto lease = cpu.process_.nextHostHandle++;
                    cpu.process_.cvTextures.emplace(lease, texture); *identity = lease;
                }
            });
        }},
        {"_mine_host_cgl_cv_texture_import", [](Cpu &cpu, State &s) {
            marshal(cpu, s, kCGLBadAddress, [&] {
                static const auto import = reinterpret_cast<decltype(&mine_host_cgl_cv_texture_import)>(
                    opengl_symbol("_mine_host_cgl_cv_texture_import"));
                auto *identity = outputPointer<uint64_t>(cpu, s.x[2]);
                auto *name = outputPointer<GLuint>(cpu, s.x[3]);
                if (!identity || !name || *identity) { s.x[0] = kCGLBadValue; return; }
                uintptr_t texture = 0;
                auto context = reinterpret_cast<CGLContextObj>(cpu.resolveHostHandle(s.x[0]));
                s.x[0] = import(context, s.x[1], &texture, name);
                if (!s.x[0]) {
                    auto lease = cpu.process_.nextHostHandle++;
                    cpu.process_.cvTextures.emplace(lease, texture); *identity = lease;
                }
            });
        }},
        {"_mine_host_cgl_cv_texture_release", [](Cpu &cpu, State &s) {
            static const auto release = reinterpret_cast<decltype(&mine_host_cgl_cv_texture_release)>(
                opengl_symbol("_mine_host_cgl_cv_texture_release"));
            auto it = cpu.process_.cvTextures.find(s.x[1]);
            if (it == cpu.process_.cvTextures.end()) return;
            release(reinterpret_cast<CGLContextObj>(cpu.resolveHostHandle(s.x[0])), it->second);
            cpu.process_.cvTextures.erase(it);
        }},
        // ---- IOSurface host memory -----------------------------------------
        // The Metal registry supplies the same numeric lifetime handle used by
        // readback commands. Only the allocation itself is guest-addressable.
        {"_mine_host_metal_surface_memory_create", [](Cpu &cpu, State &s) {
            marshal(cpu, s, -1, [&] {
                using Create = int (*)(size_t, uint64_t *, void **, size_t *);
                using Release = void (*)(uint64_t);
                static const auto create = reinterpret_cast<Create>(
                    metal_symbol("_mine_host_metal_surface_memory_create"));
                static const auto release = reinterpret_cast<Release>(
                    metal_symbol("_mine_host_metal_surface_memory_release"));
                if (!create || !release) { s.x[0] = uint64_t(-1); setError(cpu, ENOTSUP); return; }
                auto *owner = outputPointer<uint64_t>(cpu, s.x[1]);
                auto *base = outputPointer<uint64_t>(cpu, s.x[2]);
                auto *capacity = outputPointer<uint64_t>(cpu, s.x[3]);
                if (!owner || !base || !capacity) { s.x[0] = MINE_METAL_INVALID; return; }
                *owner = *base = *capacity = 0;
                uint64_t handle = 0;
                void *address = nullptr;
                size_t allocation = 0;
                const int status = create(size_t(s.x[0]), &handle, &address, &allocation);
                if (!status) {
                    const auto mapped = reinterpret_cast<uintptr_t>(address);
                    try {
                        cpu.mapMetalBuffer(handle, mapped, allocation);
                    } catch (...) {
                        release(handle);
                        throw;
                    }
                    *owner = handle;
                    *base = mapped;
                    *capacity = allocation;
                }
                s.x[0] = uint64_t(int64_t(status));
            });
        }},
        {"_mine_host_metal_surface_memory_wait", [](Cpu &cpu, State &s) {
            using Wait = int (*)(uint64_t, uint64_t);
            static const auto wait = reinterpret_cast<Wait>(
                metal_symbol("_mine_host_metal_surface_memory_wait"));
            if (!wait) { s.x[0] = uint64_t(-1); setError(cpu, ENOTSUP); return; }
            s.x[0] = uint64_t(int64_t(wait(s.x[0], s.x[1])));
        }},
        {"_mine_host_metal_surface_memory_release", [](Cpu &cpu, State &s) {
            using Release = void (*)(uint64_t);
            static const auto release = reinterpret_cast<Release>(
                metal_symbol("_mine_host_metal_surface_memory_release"));
            if (!release) return;
            cpu.unmapMetalBuffer(s.x[0]);
            release(s.x[0]);
        }},
        // ---- power assertions / sleep notifications -------------------------
        {"_mine_host_arm64_resolver_snapshot", [](Cpu &cpu, State &s) {
            marshal(cpu,s,-1,[&] {
                auto snapshot = reinterpret_cast<int (*)(mine_resolver_config *)>(socket_symbol("_mine_host_resolver_snapshot"));
                auto *out = outputPointer<mine_resolver_config>(cpu,s.x[0]);
                if (!out) {setError(cpu,EFAULT);s.x[0]=uint64_t(-1);return;}
                mine_resolver_config value{};
                int result=snapshot(&value);
                if (!result) cpu.write(s.x[0],&value,sizeof(value));
                s.x[0]=uint64_t(int64_t(result));
            });
        }},
        {"_mine_host_arm64_sandbox_profile", [](Cpu &cpu,State &s) {
            marshal(cpu,s,14,[&] {
                using Apply=int(*)(int,const char *);
                static auto apply=reinterpret_cast<Apply>(sandbox_symbol("_mine_host_sandbox_profile"));
                const auto *temporary=optionalString(cpu,s.x[1]);
                s.x[0]=apply(int(s.x[0]),temporary);
            });
        }},
        {"_mine_host_arm64_terminal", [](Cpu &cpu,State &s) {
            marshal(cpu,s,22,[&] {
                auto terminal=reinterpret_cast<int (*)(int,int,mine_terminal_attributes *)>(terminal_symbol("_mine_host_terminal"));
                uint64_t address=s.x[2];int action=int(s.x[1]);
                mine_terminal_attributes wire{};
                if(!address) {s.x[0]=14;return;}
                if(action>=0)std::memcpy(&wire,cpu.readable(address,sizeof(wire)),sizeof(wire));
                else (void)cpu.writable(address,sizeof(wire));
                int fd=int(s.x[0]);int result=action<0?terminal(fd,action,&wire):
                    cpu.withoutExecutionLock([&]{return terminal(fd,action,&wire);});
                if(!result && action<0)std::memcpy(cpu.writable(address,sizeof(wire)),&wire,sizeof(wire));
                s.x[0]=result;
            });
        }},
        {"_mine_host_arm64_terminal_control", [](Cpu &cpu, State &s) {
            using Control = int (*)(int, int, int);
            static const auto control =
                reinterpret_cast<Control>(terminal_symbol("_mine_host_terminal_control"));
            const int fd = int(s.x[0]);
            const int operation = int(s.x[1]);
            const int argument = int(s.x[2]);
            s.x[0] = cpu.withoutExecutionLock([&] { return control(fd, operation, argument); });
        }},
        {"_mine_host_arm64_gamepads", [](Cpu &cpu,State &s) {
            marshal(cpu,s,-EFAULT,[&] {
                static auto call=reinterpret_cast<int(*)(mine_gamepad_info *,unsigned)>(gamepad_symbol("_mine_host_gamepads"));
                if(s.x[1]>4096){s.x[0]=uint64_t(int64_t(-EINVAL));return;}
                unsigned count=s.x[1];uint64_t address=s.x[0];std::vector<mine_gamepad_info> devices(address?count:0);
                int n=cpu.withoutExecutionLock([&]{return call(devices.data(),devices.size());});
                if(address && n>0 && count){size_t bytes=std::min(unsigned(n),count)*sizeof(mine_gamepad_info);std::memcpy(cpu.writable(address,bytes),devices.data(),bytes);}
                s.x[0]=uint64_t(int64_t(n));
            });
        }},
        {"_mine_host_arm64_gamepad_state_read", [](Cpu &cpu,State &s) {
            marshal(cpu,s,-EFAULT,[&] {
                static auto call=reinterpret_cast<int(*)(const mine_gamepad_info *,mine_gamepad_state *)>(gamepad_symbol("_mine_host_gamepad_state_read"));
                s.x[0]=uint64_t(int64_t(call(inputPointer<mine_gamepad_info>(cpu,s.x[0]),outputPointer<mine_gamepad_state>(cpu,s.x[1]))));
            });
        }},
        {"_mine_host_arm64_spelling", [](Cpu &cpu,State &s) {
            marshal(cpu,s,-EFAULT,[&] {
                using Request=int(*)(unsigned,const char *,const char *,char *,uint32_t);
                static auto spelling=reinterpret_cast<Request>(spelling_symbol("_mine_host_spelling"));
                unsigned op=s.x[0];uint64_t address=s.x[3],capacity=s.x[4];
                if(capacity>16*1024*1024){s.x[0]=uint64_t(int64_t(-EINVAL));return;}
                std::string lang=s.x[1]?std::string(cpu.cString(s.x[1])):std::string();
                std::string word=s.x[2]?std::string(cpu.cString(s.x[2])):std::string();
                std::vector<char> data(address?capacity:0);
                int n=cpu.withoutExecutionLock([&]{return spelling(op,lang.c_str(),word.c_str(),data.data(),data.size());});
                if(address && n>0 && size_t(n)<=data.size())std::memcpy(cpu.writable(address,n),data.data(),n);
                s.x[0]=uint64_t(int64_t(n));
            });
        }},
        {"_mine_host_arm64_token_snapshot", [](Cpu &cpu,State &s) {
            marshal(cpu,s,-EFAULT,[&] {
                static auto snapshot=reinterpret_cast<int (*)(char *,uint32_t)>(token_watcher_symbol("_mine_host_token_snapshot"));
                unsigned n=unsigned(s.x[1]);auto *out=s.x[0] && n?static_cast<char *>(cpu.writable(s.x[0],n)):nullptr;
                s.x[0]=uint64_t(int64_t(snapshot(out,n)));
            });
        }},
        {"_mine_host_arm64_ff_open", [](Cpu &cpu,State &s) {
            marshal(cpu,s,-EFAULT,[&] {
                static auto open=reinterpret_cast<int (*)(unsigned,unsigned *,unsigned *)>(force_feedback_symbol("_mine_host_ff_open"));
                s.x[0]=uint64_t(int64_t(open(unsigned(s.x[0]),outputPointer<unsigned>(cpu,s.x[1]),outputPointer<unsigned>(cpu,s.x[2]))));
            });
        }},
        {"_mine_host_arm64_ff_upload", [](Cpu &cpu,State &s) {
            marshal(cpu,s,-EFAULT,[&] {
                static auto upload=reinterpret_cast<int (*)(int,mine_ff_parameters *)>(force_feedback_symbol("_mine_host_ff_upload"));
                s.x[0]=uint64_t(int64_t(upload(int(s.x[0]),outputPointer<mine_ff_parameters>(cpu,s.x[1]))));
            });
        }},
        {"_mine_host_arm64_ff_command", [](Cpu &,State &s) {
            static auto command=reinterpret_cast<int (*)(int,int,int)>(force_feedback_symbol("_mine_host_ff_command"));
            s.x[0]=uint64_t(int64_t(command(int(s.x[0]),int(s.x[1]),int(s.x[2]))));
        }},
        {"_mine_host_arm64_midi_endpoints", [](Cpu &cpu,State &s) {
            marshal(cpu,s,-1,[&] {
                static auto enumerate=reinterpret_cast<int (*)(int,mine_midi_endpoint *,unsigned)>(midi_symbol("_mine_host_midi_endpoints"));
                uint32_t n=uint32_t(s.x[2]);
                auto *out=s.x[1] && n ? static_cast<mine_midi_endpoint *>(cpu.writable(s.x[1],size_t(n)*sizeof(mine_midi_endpoint))) : nullptr;
                s.x[0]=uint64_t(int64_t(enumerate(int(s.x[0]),out,n)));
            });
        }},
        {"_mine_host_arm64_midi_open", [](Cpu &cpu,State &s) {
            marshal(cpu,s,0,[&] {
                static auto open=reinterpret_cast<unsigned (*)(const char *,int,int *)>(midi_symbol("_mine_host_midi_open"));
                auto *fd=outputPointer<int>(cpu,s.x[2]);
                s.x[0]=open(optionalString(cpu,s.x[0]),int(s.x[1]),fd);
            });
        }},
        {"_mine_host_arm64_midi_close", [](Cpu &,State &s) {
            static auto close=reinterpret_cast<void (*)(unsigned)>(midi_symbol("_mine_host_midi_close"));
            close(unsigned(s.x[0]));
        }},
        {"_mine_host_arm64_midi_connect", [](Cpu &,State &s) {
            static auto connect=reinterpret_cast<int (*)(unsigned,unsigned,int)>(midi_symbol("_mine_host_midi_connect"));
            s.x[0]=uint64_t(int64_t(connect(unsigned(s.x[0]),unsigned(s.x[1]),int(s.x[2]))));
        }},
        {"_mine_host_arm64_midi_send", [](Cpu &cpu,State &s) {
            marshal(cpu,s,-1,[&] {
                static auto send=reinterpret_cast<int (*)(unsigned,unsigned,uint64_t,const void *,unsigned)>(midi_symbol("_mine_host_midi_send"));
                unsigned n=unsigned(s.x[4]);const void *data=n&&s.x[3]?cpu.readable(s.x[3],n):nullptr;
                s.x[0]=uint64_t(int64_t(send(unsigned(s.x[0]),unsigned(s.x[1]),s.x[2],data,n)));
            });
        }},
        {"_mine_host_arm64_midi_receive", [](Cpu &cpu,State &s) {
            marshal(cpu,s,-1,[&] {
                static auto receive=reinterpret_cast<int (*)(unsigned,unsigned *,void *,unsigned)>(midi_symbol("_mine_host_midi_receive"));
                unsigned n=unsigned(s.x[3]);auto *source=outputPointer<unsigned>(cpu,s.x[1]);
                void *out=n&&s.x[2]?cpu.writable(s.x[2],n):nullptr;
                s.x[0]=uint64_t(int64_t(receive(unsigned(s.x[0]),source,out,n)));
            });
        }},
        {"_mine_host_arm64_bt_snapshot", [](Cpu &cpu, State &s) {
            marshal(cpu,s,-EFAULT,[&] {
                auto snapshot=reinterpret_cast<int (*)(char *,uint32_t)>(bluetooth_symbol("_mine_host_bt_snapshot"));
                uint32_t capacity=uint32_t(s.x[1]);
                char *out=s.x[0] && capacity ? static_cast<char *>(cpu.writable(s.x[0],capacity)) : nullptr;
                s.x[0]=uint64_t(int64_t(snapshot(out,capacity)));
            });
        }},
        {"_mine_host_arm64_bt_open_channel", [](Cpu &cpu, State &s) {
            marshal(cpu, s, -EFAULT, [&] {
                if (!s.x[0]) { s.x[0] = uint64_t(-EINVAL); return; }
                using Open = int (*)(const char *, int, unsigned);
                static const auto open = reinterpret_cast<Open>(bluetooth_symbol("_mine_host_bt_open_channel"));
                const std::string address(cpu.cString(s.x[0]));
                const int kind = int(s.x[1]);
                const unsigned port = unsigned(s.x[2]);
                auto connect = [&] { return open(address.c_str(), kind, port); };
                s.x[0] = uint64_t(int64_t(loaderDepth ? connect() : cpu.withoutExecutionLock(connect)));
            });
        }},
        {"_mine_host_arm64_bt_channel_mtu", [](Cpu &, State &s) {
            using Mtu = int (*)(int, int);
            static const auto mtu = reinterpret_cast<Mtu>(bluetooth_symbol("_mine_host_bt_channel_mtu"));
            s.x[0] = uint64_t(int64_t(mtu(int(s.x[0]), int(s.x[1]))));
        }},
        {"_mine_host_arm64_bt_service_ports", [](Cpu &cpu, State &s) {
            marshal(cpu, s, -EFAULT, [&] {
                if (!s.x[0] || !s.x[1] || !s.x[2]) { s.x[0] = uint64_t(-EINVAL); return; }
                using Ports = int (*)(const char *, const char *, unsigned *);
                static const auto query = reinterpret_cast<Ports>(bluetooth_symbol("_mine_host_bt_service_ports"));
                const std::string address(cpu.cString(s.x[0])), uuid(cpu.cString(s.x[1]));
                const uint64_t output = s.x[2];
                unsigned ports[2]{};
                cpu.writable(output, sizeof(ports));
                auto lookup = [&] { return query(address.c_str(), uuid.c_str(), ports); };
                const int result = loaderDepth ? lookup() : cpu.withoutExecutionLock(lookup);
                if (!result) cpu.write(output, ports, sizeof(ports));
                s.x[0] = uint64_t(int64_t(result));
            });
        }},
        {"_mine_host_arm64_bt_operation", [](Cpu &cpu, State &s) {
            marshal(cpu,s,-EFAULT,[&] {
                auto operation=reinterpret_cast<int (*)(int,const char *,const char *,int)>(bluetooth_symbol("_mine_host_bt_operation"));
                int command=int(s.x[0]),dup=int(s.x[3]);
                const char *rawPath=optionalString(cpu,s.x[1]),*rawList=optionalString(cpu,s.x[2]);
                if (!rawPath) {s.x[0]=uint64_t(-EINVAL);return;}
                std::string path(rawPath),list(rawList ? rawList : "");
                auto run=[&]{return operation(command,path.c_str(),list.c_str(),dup);};
                s.x[0]=uint64_t(int64_t(loaderDepth ? run() : cpu.withoutExecutionLock(run)));
            });
        }},
        {"_mine_host_arm64_auth_context", [](Cpu &, State &s) {
            auto create = reinterpret_cast<uint32_t (*)()>(local_auth_symbol("_mine_host_auth_context"));
            s.x[0] = create();
        }},
        {"_mine_host_wifi_interfaces", [](Cpu &cpu, State &s) {
            marshal(cpu, s, 0, [&] {
                const char *guest_name = optionalString(cpu, s.x[0]);
                const std::string name = guest_name ? guest_name : "";
                const char *filter = guest_name ? name.c_str() : nullptr;
                const uint64_t output = s.x[1];
                const size_t capacity = s.x[2];
                mine_wifi_interface one;
                std::vector<mine_wifi_interface> snapshot;
                auto query = [&] {
                    if (!output) return mine_host_wifi_interfaces(filter, nullptr, 0);
                    if (!capacity) return size_t(0);
                    if (capacity == 1) return mine_host_wifi_interfaces(filter, &one, 1);
                    const auto available = mine_host_wifi_interfaces(filter, nullptr, 0);
                    snapshot.resize(std::min(available, capacity));
                    return snapshot.empty() ? 0 : mine_host_wifi_interfaces(filter, snapshot.data(), snapshot.size());
                };
                const size_t count = loaderDepth ? query() : cpu.withoutExecutionLock(query);
                if (output && count)
                    cpu.write(output, capacity == 1 ? &one : snapshot.data(), count * sizeof(one));
                s.x[0] = count;
            });
        }},
        {"_mine_host_arm64_auth_invalidate", [](Cpu &, State &s) {
            auto invalidate = reinterpret_cast<void (*)(uint32_t)>(local_auth_symbol("_mine_host_auth_invalidate"));
            invalidate(uint32_t(s.x[0]));
        }},
        {"_mine_host_arm64_auth_check", [](Cpu &cpu, State &s) {
            auto check = reinterpret_cast<int (*)(uint32_t,int)>(local_auth_symbol("_mine_host_auth_check"));
            uint32_t handle=uint32_t(s.x[0]);int policy=int(s.x[1]);
            auto run=[&]{ return check(handle,policy); };
            s.x[0]=uint64_t(int64_t(loaderDepth ? run() : cpu.withoutExecutionLock(run)));
        }},
        {"_mine_host_arm64_auth_evaluate", [](Cpu &cpu, State &s) {
            marshal(cpu,s,-10,[&] {
                auto evaluate = reinterpret_cast<int (*)(uint32_t,int,const char *)>(local_auth_symbol("_mine_host_auth_evaluate"));
                const char *argument=optionalString(cpu,s.x[2]);
                if (!argument) {s.x[0]=uint64_t(-10);return;}
                std::string reason(argument);
                uint32_t handle=uint32_t(s.x[0]);int policy=int(s.x[1]);
                auto run=[&]{ return evaluate(handle,policy,reason.c_str()); };
                s.x[0]=uint64_t(int64_t(loaderDepth ? run() : cpu.withoutExecutionLock(run)));
            });
        }},
        {"_mine_host_arm64_power_create", [](Cpu &cpu, State &s) {
            marshal(cpu, s, -1, [&] {
                using Create = int32_t (*)(uint32_t, uint32_t, const char *, uint32_t *);
                const auto create = reinterpret_cast<Create>(power_symbol("_mine_host_power_create"));
                auto *out = outputPointer<uint32_t>(cpu, s.x[3]);
                if (!create || !out) { s.x[0] = uint64_t(-1); setError(cpu, ENOTSUP); return; }
                uint32_t assertion = 0;
                const int32_t result = create(uint32_t(s.x[0]), uint32_t(s.x[1]),
                                              optionalString(cpu, s.x[2]), &assertion);
                if (result >= 0) *out = assertion;
                s.x[0] = uint64_t(int64_t(result));
            });
        }},
        {"_mine_host_arm64_power_release", [](Cpu &, State &s) {
            using Release = int32_t (*)(uint32_t);
            const auto release = reinterpret_cast<Release>(power_symbol("_mine_host_power_release"));
            s.x[0] = uint64_t(int64_t(release ? release(uint32_t(s.x[0])) : -1));
        }},
        {"_mine_host_arm64_power_activity", [](Cpu &cpu, State &s) {
            marshal(cpu, s, -1, [&] {
                using Activity = int32_t (*)(const char *, int32_t, uint32_t *);
                const auto activity = reinterpret_cast<Activity>(
                    power_symbol("_mine_host_power_activity"));
                auto *out = outputPointer<uint32_t>(cpu, s.x[2]);
                if (!activity || !out) { s.x[0] = uint64_t(-1); setError(cpu, ENOTSUP); return; }
                uint32_t token = *out;
                const int32_t result = activity(optionalString(cpu, s.x[0]), int32_t(s.x[1]),
                                                &token);
                *out = token;
                s.x[0] = uint64_t(int64_t(result));
            });
        }},
        {"_mine_host_arm64_power_time_remaining", [](Cpu &, State &s) {
            using Remaining = double (*)(void);
            const auto remaining = reinterpret_cast<Remaining>(
                power_symbol("_mine_host_power_time_remaining"));
            s.x[0] = std::bit_cast<uint64_t>(remaining ? remaining() : -1.0);
        }},
        {"_mine_host_arm64_power_sources", [](Cpu &cpu, State &s) {
            marshal(cpu, s, -1, [&] {
                using Sources = int (*)(struct mine_power_source *, uint32_t);
                const auto sources = reinterpret_cast<Sources>(power_symbol("_mine_host_power_sources"));
                const uint32_t capacity = uint32_t(s.x[1]);
                if (!sources) { s.x[0] = uint64_t(-1); setError(cpu, ENOTSUP); return; }
                auto *values = capacity ? static_cast<struct mine_power_source *>(
                    cpu.writable(s.x[0], size_t(capacity) * sizeof(struct mine_power_source)))
                                        : nullptr;
                s.x[0] = uint64_t(int64_t(sources(values, capacity)));
            });
        }},
        {"_mine_host_arm64_power_external_adapter", [](Cpu &cpu, State &s) {
            marshal(cpu, s, -1, [&] {
                using Query = int (*)(struct mine_power_adapter *);
                const auto query = reinterpret_cast<Query>(power_symbol("_mine_host_power_external_adapter"));
                auto *adapter = outputPointer<struct mine_power_adapter>(cpu, s.x[0]);
                s.x[0] = uint64_t(int64_t(query ? query(adapter) : -1));
            });
        }},
        {"_mine_host_arm64_power_watch_open", [](Cpu &, State &s) {
            using Open = int (*)(void);
            const auto open = reinterpret_cast<Open>(power_symbol("_mine_host_power_watch_open"));
            s.x[0] = open ? uint64_t(int64_t(open())) : uint64_t(-1);
        }},
        {"_mine_host_arm64_power_watch_drain", [](Cpu &, State &s) {
            using Drain = int (*)(int);
            const auto drain = reinterpret_cast<Drain>(power_symbol("_mine_host_power_watch_drain"));
            s.x[0] = drain ? uint64_t(int64_t(drain(int(s.x[0])))) : uint64_t(-1);
        }},
        {"_mine_host_arm64_power_sleep_open", [](Cpu &cpu, State &s) {
            marshal(cpu, s, -1, [&] {
                using Open = int32_t (*)(uint32_t *, uint32_t *, int *);
                const auto open = reinterpret_cast<Open>(power_symbol("_mine_host_power_sleep_open"));
                auto *connection = outputPointer<uint32_t>(cpu, s.x[0]);
                auto *notifier = outputPointer<uint32_t>(cpu, s.x[1]);
                auto *fd = outputPointer<int>(cpu, s.x[2]);
                if (!open || !connection || !notifier || !fd) {
                    s.x[0] = uint64_t(-1); setError(cpu, ENOTSUP); return;
                }
                uint32_t c = 0, n = 0;
                int descriptor = -1;
                const int32_t result = open(&c, &n, &descriptor);
                if (result >= 0) {
                    *connection = c;
                    *notifier = n;
                    *fd = descriptor;
                }
                s.x[0] = uint64_t(int64_t(result));
            });
        }},
        {"_mine_host_arm64_power_sleep_read", [](Cpu &cpu, State &s) {
            marshal(cpu, s, -1, [&] {
                using Read = int (*)(uint32_t, struct mine_sleep_change *);
                const auto read = reinterpret_cast<Read>(power_symbol("_mine_host_power_sleep_read"));
                auto *out = outputPointer<struct mine_sleep_change>(cpu, s.x[1]);
                if (!read || !out) { s.x[0] = uint64_t(-1); setError(cpu, ENOTSUP); return; }
                struct mine_sleep_change value{};
                const int result = read(uint32_t(s.x[0]), &value);
                if (!result) cpu.write(s.x[1], &value, sizeof(value));
                s.x[0] = uint64_t(int64_t(result));
            });
        }},
        {"_mine_host_arm64_power_sleep_deregister", [](Cpu &, State &s) {
            using Deregister = int32_t (*)(uint32_t);
            const auto deregister = reinterpret_cast<Deregister>(
                power_symbol("_mine_host_power_sleep_deregister"));
            s.x[0] = uint64_t(int64_t(deregister ? deregister(uint32_t(s.x[0])) : -1));
        }},
        {"_mine_host_arm64_power_sleep_acknowledge", [](Cpu &, State &s) {
            using Acknowledge = int32_t (*)(uint32_t, uintptr_t);
            const auto acknowledge = reinterpret_cast<Acknowledge>(
                power_symbol("_mine_host_power_sleep_acknowledge"));
            s.x[0] = uint64_t(int64_t(acknowledge ? acknowledge(uint32_t(s.x[0]), uintptr_t(s.x[1]))
                                                 : -1));
        }},
    };
    static const auto byName = [] {
        std::unordered_map<std::string_view, HostCall> table;
        table.reserve(std::size(entries));
        for (const auto &entry : entries) table.emplace(entry.name, entry.call);
        table.emplace("_mine_host_window_keyboard_snapshot",
                      table.at("_mine_host_arm64_window_keyboard_snapshot"));
        return table;
    }();
    const auto found = byName.find(name);
    return found == byName.end() ? nullptr : found->second;
}
} // namespace mine::arm64
