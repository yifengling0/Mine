// SPDX-License-Identifier: MIT
#include "../bridge/darwin_errno.hpp"
#include "sync.hpp"
#include <cstdio>
#include <cstdlib>
#if !defined(__OHOS__)
#include "threads.hpp"
#endif
#include <algorithm>
#include <atomic>
#include <cerrno>
#include <cstring>
#include <mutex>
#include <pthread.h>
#include <time.h>
#include <climits>
#include <limits>
#include <memory>
#include <string>
#include <unordered_map>

namespace mine {
namespace {
constexpr uint64_t mutex_signature = 0x4d494e454d555458ull;
constexpr uint64_t cond_signature = 0x4d494e45434f4e44ull;
constexpr uint64_t rwlock_signature = 0x4d494e4552574c4bull;
struct Mutex {
    pthread_mutex_t native{};
    bool initialized = false;
    ~Mutex() {
        if (initialized)
            pthread_mutex_destroy(&native);
    }
};
struct ConditionWaiter {
    void *thread;
    ConditionWaiter *next = nullptr;
    pthread_cond_t native = PTHREAD_COND_INITIALIZER;
    int notification = 0;
    ~ConditionWaiter() { pthread_cond_destroy(&native); }
};
struct Condition {
    ConditionWaiter *first = nullptr;
    ConditionWaiter **tail = &first;

    void enqueue(ConditionWaiter &waiter) {
        *tail = &waiter;
        tail = &waiter.next;
    }
    void remove(ConditionWaiter &waiter) {
        auto **link = &first;
        while (*link != &waiter) link = &(*link)->next;
        *link = waiter.next;
        if (!*link) tail = link;
    }
    int signal(int operation, void *thread = nullptr) {
        for (auto *waiter = first; waiter; waiter = waiter->next) {
            if (waiter->notification || (thread && waiter->thread != thread)) continue;
            if (const int error = pthread_cond_signal(&waiter->native)) return error;
            waiter->notification = operation;
            if (operation != 5) break;
        }
        return 0;
    }
};
struct ReadWriteLock {
    pthread_rwlock_t native{};
    unsigned holders = 0, calls = 0; // Protected by the rwlock shard.
    bool initialized = false;
    ~ReadWriteLock() {
        if (initialized)
            pthread_rwlock_destroy(&native);
    }
};
/* One registry lock serialized every mutex, condition and rwlock operation in
 * the process. Pointer-sharded registries keep the exact map/shared_ptr
 * ownership semantics while letting unrelated objects proceed in parallel.
 * Lock order is always condition shard -> mutex shard; nothing takes them in
 * the opposite order. */
constexpr size_t registry_shard_count = 16;
size_t registry_index(const void *object) {
    uint64_t value = reinterpret_cast<uintptr_t>(object) >> 4;
    value ^= value >> 33;
    value *= UINT64_C(0xff51afd7ed558ccd);
    value ^= value >> 33;
    return size_t(value) & (registry_shard_count - 1);
}
struct MutexShard {
    // The registry only protects short lookups and nonblocking operations.
    // Avoid a second host pthread lock next to every guest mutex fast path.
    struct Lock {
        void lock() noexcept {
            uint32_t expected = unlocked;
            if (state.compare_exchange_strong(expected, locked, std::memory_order_acquire)) return;
            while (state.exchange(contended, std::memory_order_acquire) != unlocked)
                state.wait(contended, std::memory_order_relaxed);
        }
        void unlock() noexcept {
            if (state.exchange(unlocked, std::memory_order_release) == contended)
                state.notify_one();
        }
    private:
        static constexpr uint32_t unlocked = 0, locked = 1, contended = 2;
        std::atomic<uint32_t> state{unlocked};
    } mutex;
    std::unordered_map<void *, std::shared_ptr<Mutex>> objects;
};
struct ConditionShard {
    std::mutex mutex;
    std::unordered_map<void *, std::shared_ptr<Condition>> objects;
};
struct RwlockShard {
    std::mutex mutex;
    std::unordered_map<void *, std::shared_ptr<ReadWriteLock>> objects;
};
MutexShard mutex_shards[registry_shard_count];
ConditionShard condition_shards[registry_shard_count];
RwlockShard rwlock_shards[registry_shard_count];
uint64_t signature(void *object) {
    uint64_t value = 0;
    if (object)
        std::memcpy(&value, object, sizeof(value));
    return value;
}
void mark(void *object, uint64_t value) {
    std::memcpy(object, &value, sizeof(value));
}
int initialize_mutex_locked(MutexShard &shard, void *object, int type, int protocol = 0) {
    if (!object || type < 0 || type > 2 || protocol < 0 || protocol > 2)
        return 22;
    if (auto it = shard.objects.find(object); it != shard.objects.end()) {
        if (signature(object) == mutex_signature) {
            if (pthread_mutex_trylock(&it->second->native) != 0)
                return 16;
            pthread_mutex_unlock(&it->second->native);
        }
        shard.objects.erase(it);
    }
    auto record = std::make_shared<Mutex>();
    pthread_mutexattr_t attr;
    int result = pthread_mutexattr_init(&attr);
    if (result)
        return darwin_errno(result);
    const int native_type = type == 1   ? PTHREAD_MUTEX_ERRORCHECK
                            : type == 2 ? PTHREAD_MUTEX_RECURSIVE
                                        : PTHREAD_MUTEX_NORMAL;
    result = pthread_mutexattr_settype(&attr, native_type);
    const int native_protocol = protocol == 1 ? PTHREAD_PRIO_INHERIT
                                : protocol == 2 ? PTHREAD_PRIO_PROTECT : PTHREAD_PRIO_NONE;
    if (!result)
        result = pthread_mutexattr_setprotocol(&attr, native_protocol);
    if (!result)
        result = pthread_mutex_init(&record->native, &attr);
    pthread_mutexattr_destroy(&attr);
    if (result)
        return darwin_errno(result);
    record->initialized = true;
    shard.objects.emplace(object, std::move(record));
    mark(object, mutex_signature);
    return 0;
}
static inline Mutex *get_mutex_raw_locked(MutexShard &shard, void *object, int &error) {
    if (!object) {
        error = 22;
        return nullptr;
    }
    auto sig = signature(object);
    if (auto it = shard.objects.find(object); it != shard.objects.end()) {
        if (sig != mutex_signature) {
            error = 22;
            return nullptr;
        }
        return it->second.get();
    }
    int type = sig == 0x32aaaba7 ? 0 : sig == 0x32aaaba1 ? 1 : sig == 0x32aaaba2 ? 2 : -1;
    if (type < 0 || (error = initialize_mutex_locked(shard, object, type))) {
        if (!error)
            error = 22;
        return nullptr;
    }
    return shard.objects.at(object).get();
}
std::shared_ptr<Mutex> get_mutex_locked(MutexShard &shard, void *object, int &error) {
    if (!object) {
        error = 22;
        return {};
    }
    auto sig = signature(object);
    if (auto it = shard.objects.find(object); it != shard.objects.end()) {
        if (sig != mutex_signature) {
            error = 22;
            return {};
        }
        return it->second;
    }
    int type = sig == 0x32aaaba7 ? 0 : sig == 0x32aaaba1 ? 1 : sig == 0x32aaaba2 ? 2 : -1;
    if (type < 0 || (error = initialize_mutex_locked(shard, object, type))) {
        if (!error)
            error = 22;
        return {};
    }
    return shard.objects.at(object);
}
int initialize_condition_locked(ConditionShard &shard, void *object) {
    if (!object)
        return 22;
    if (auto it = shard.objects.find(object); it != shard.objects.end()) {
        if (signature(object) == cond_signature && it->second->first)
            return 16;
        shard.objects.erase(it);
    }
    auto record = std::make_shared<Condition>();
    shard.objects.emplace(object, std::move(record));
    mark(object, cond_signature);
    return 0;
}
std::shared_ptr<Condition> get_condition_locked(ConditionShard &shard, void *object, int &error) {
    if (!object) {
        error = 22;
        return {};
    }
    auto sig = signature(object);
    if (auto it = shard.objects.find(object); it != shard.objects.end()) {
        if (sig != cond_signature) {
            error = 22;
            return {};
        }
        return it->second;
    }
    if (sig != 0x3cb0b1bb || (error = initialize_condition_locked(shard, object))) {
        if (!error)
            error = 22;
        return {};
    }
    return shard.objects.at(object);
}
} // namespace

int host_mutexattr_protocol(int protocol) {
    if (protocol < 0 || protocol > 2) return 22;
    pthread_mutexattr_t attr;
    int result = pthread_mutexattr_init(&attr);
    if (result) return darwin_errno(result);
    const int native_protocol = protocol == 1 ? PTHREAD_PRIO_INHERIT
                                : protocol == 2 ? PTHREAD_PRIO_PROTECT : PTHREAD_PRIO_NONE;
    result = pthread_mutexattr_setprotocol(&attr, native_protocol);
    const int cleanup = pthread_mutexattr_destroy(&attr);
    return darwin_errno(result ? result : cleanup);
}
int host_mutex_init_protocol(void *object, int type, int protocol) {
    try {
        MutexShard &shard = mutex_shards[registry_index(object)];
        std::lock_guard lock(shard.mutex);
        return initialize_mutex_locked(shard, object, type, protocol);
    } catch (const std::bad_alloc &) {
        return 12;
    }
}
int host_mutex(int operation, void *object, int type) {
    try {
        std::shared_ptr<Mutex> record;
        MutexShard &shard = mutex_shards[registry_index(object)];
        {
            std::lock_guard lock(shard.mutex);
            if (!operation)
                return initialize_mutex_locked(shard, object, type);
            int error = 0;
            Mutex *raw = get_mutex_raw_locked(shard, object, error);
            if (!raw)
                return error;
            if (operation == 1) {
                int result = pthread_mutex_destroy(&raw->native);
                if (result)
                    return darwin_errno(result);
                raw->initialized = false;
                shard.objects.erase(object);
                mark(object, 0);
                return 0;
            }
            if (operation == 3)
                return darwin_errno(pthread_mutex_trylock(&raw->native));
            if (operation == 4)
                return darwin_errno(pthread_mutex_unlock(&raw->native));
            if (operation == 2) {
                int quick = pthread_mutex_trylock(&raw->native);
                if (quick != EBUSY)
                    return darwin_errno(quick);
                // Only pay shared_ptr refcount atomic ops when the lock is genuinely contended.
                record = shard.objects.at(object);
            } else {
                return 22;
            }
        }
        return darwin_errno(pthread_mutex_lock(&record->native));
    } catch (const std::bad_alloc &) {
        return 12;
    }
}
int host_mutex_trylock(void *object) {
    try {
        MutexShard &shard = mutex_shards[registry_index(object)];
        std::lock_guard lock(shard.mutex);
        int error = 0;
        Mutex *raw = get_mutex_raw_locked(shard, object, error);
        if (!raw)
            return error;
        return darwin_errno(pthread_mutex_trylock(&raw->native));
    } catch (const std::bad_alloc &) {
        return 12;
    }
}
static int condition_operation(int operation, void *object, void *mutex, long seconds, long nanoseconds,
                               bool (*pending)(const void *), const void *context, void *thread) {
    try {
        if (operation == 6) {
            timespec now{};
            if (clock_gettime(CLOCK_MONOTONIC, &now)) return darwin_errno(errno);
            if (seconds < 0 || nanoseconds < 0 || nanoseconds >= 1000000000) return 22;
            nanoseconds += now.tv_nsec;
            if (seconds > LONG_MAX - now.tv_sec - nanoseconds / 1000000000) return 22;
            seconds += now.tv_sec + nanoseconds / 1000000000;
            nanoseconds %= 1000000000;
        }
        ConditionShard &shard = condition_shards[registry_index(object)];
        std::unique_lock lock(shard.mutex);
        if (!operation) return initialize_condition_locked(shard, object);
        int error = 0;
        auto condition = get_condition_locked(shard, object, error);
        if (!condition) return error;
        if (operation == 1) {
            if (condition->first) return darwin_errno(EBUSY);
            shard.objects.erase(object);
            mark(object, 0);
            return 0;
        }
        if (operation == 4 || operation == 5 || operation == 7)
            return darwin_errno(condition->signal(operation, operation == 7 ? mutex : nullptr));
        if (operation != 2 && operation != 3 && operation != 6) return darwin_errno(EINVAL);
        if (operation == 3 && (nanoseconds < 0 || nanoseconds >= 1000000000)) return darwin_errno(EINVAL);

        std::shared_ptr<Mutex> lock_record;
        {
            MutexShard &mutex_shard = mutex_shards[registry_index(mutex)];
            std::lock_guard mutex_lock(mutex_shard.mutex);
            lock_record = get_mutex_locked(mutex_shard, mutex, error);
        }
        if (!lock_record) return error;

        // Register while holding the shard lock so a concurrent signal cannot
        // be lost between releasing the guest mutex and parking this waiter.
        ConditionWaiter waiter{thread};
        condition->enqueue(waiter);
        if (const int release = pthread_mutex_unlock(&lock_record->native)) {
            condition->remove(waiter);
            return darwin_errno(release);
        }
        int result = 0;
        const clockid_t clock = operation == 6 ? CLOCK_MONOTONIC : CLOCK_REALTIME;
        const timespec timeout{seconds, nanoseconds};
        while (!waiter.notification && !(pending && pending(context))) {
            if (!pending && operation == 2) {
                result = pthread_cond_wait(&waiter.native, shard.mutex.native_handle());
                if (result) break;
                continue;
            }
            auto deadline = timeout;
            bool final_deadline = !pending;
            if (pending) {
                // Poll for deferred guest cancellation without unwinding host frames.
                if (clock_gettime(clock, &deadline)) {
                    result = errno;
                    break;
                }
                deadline.tv_nsec += 20000000;
                if (deadline.tv_nsec >= 1000000000) {
                    ++deadline.tv_sec;
                    deadline.tv_nsec -= 1000000000;
                }
                final_deadline = operation != 2 && (seconds < deadline.tv_sec ||
                    (seconds == deadline.tv_sec && nanoseconds <= deadline.tv_nsec));
                if (final_deadline) deadline = timeout;
            }
            result = pthread_cond_clockwait(&waiter.native, shard.mutex.native_handle(), clock, &deadline);
            if (!result) continue;
            if (result != ETIMEDOUT || final_deadline)
                break;
            result = 0;
        }
        condition->remove(waiter);
        if (pending && pending(context)) {
            if (waiter.notification == 4) condition->signal(4);
            result = 0;
        } else if (waiter.notification) result = 0;
        lock.unlock();
        const int reacquire = pthread_mutex_lock(&lock_record->native);
        return darwin_errno(reacquire ? reacquire : result);
    } catch (const std::bad_alloc &) {
        return 12;
    }
}
#if !defined(__OHOS__)
int host_cond(int operation, void *object, void *mutex, long seconds, long nanoseconds) {
    return condition_operation(operation, object, mutex, seconds, nanoseconds,
                               [](const void *) { return thread_cancel_pending(); }, nullptr, guest_thread_identity());
}
#endif
int host_arm_cond(int operation, void *object, void *mutex, long seconds, long nanoseconds,
                  const std::atomic<bool> *cancel, void *thread) {
    auto pending = [](const void *state) { return static_cast<const std::atomic<bool> *>(state)->load(); };
    return condition_operation(operation, object, mutex, seconds, nanoseconds, cancel ? +pending : nullptr,
                               cancel, thread);
}
static void trace_clock(int clock, long seconds, long nanoseconds) {
    // Development probe: MINE_TRACE_CLOCKS records guest clock reads with the
    // resolved value so mixed time bases inside one guest become visible.
    clock &= ~0x10000;
    if (!std::getenv("MINE_TRACE_CLOCKS")) return;
    // CLOCK_MONOTONIC and the raw continuous clock are low-volume; unlimited
    // logging there catches every participant of a time-base mix.
    static std::atomic<unsigned> budget{0};
    if (clock != 4 && clock != 6 && budget.fetch_add(1) >= 200) return;
    std::fprintf(stderr, "{\"event\":\"clock_read\",\"clock\":%d,\"seconds\":%ld,\"nanoseconds\":%ld}\n",
                 clock, seconds, nanoseconds);
}
int host_clock(int clock, long *seconds, long *nanoseconds) {
    // The public clock_getres wrapper reuses this scalar-only bridge; query
    // the host resolution of the same mapped clock instead of inventing one.
    if (clock & 0x10000) {
        clock &= ~0x10000;
        clockid_t native;
        if (clock == 0) native = CLOCK_REALTIME;
        else if (clock == 4 || clock == 8) native = CLOCK_MONOTONIC_RAW;
        else if (clock == 6) native = CLOCK_BOOTTIME;
        else if (clock == 12) native = CLOCK_PROCESS_CPUTIME_ID;
        else if (clock == 16) native = CLOCK_THREAD_CPUTIME_ID;
        else return 22;
        timespec value{};
        if (clock_getres(native, &value)) return darwin_errno(errno);
        *seconds = value.tv_sec;
        *nanoseconds = value.tv_nsec;
        return 0;
    }
    if (clock == 4) {
        // Darwin's raw continuous clock runs at the raw rate but keeps counting
        // through suspend. The suspend offset only changes at a suspend/resume
        // boundary, so sample it at most once per millisecond and serve the
        // rest from the cached offset with a single MONOTONIC_RAW read. This
        // replaces a process-wide mutex plus four clock syscalls per call; the
        // returned value stays monotonic through a CAS clamp.
        auto ns = [](timespec value) { return value.tv_sec * 1000000000LL + value.tv_nsec; };
        static std::atomic<long long> cached_offset{0}, cached_at{std::numeric_limits<long long>::min()},
            previous{0};
        timespec raw{};
        if (clock_gettime(CLOCK_MONOTONIC_RAW, &raw))
            return darwin_errno(errno);
        const long long now = ns(raw);
        long long sampled = cached_at.load(std::memory_order_relaxed);
        long long offset = cached_offset.load(std::memory_order_relaxed);
        // A negative sentinel marks the never-sampled state; subtracting the
        // full LLONG_MIN would overflow and skip the first BOOTTIME sample,
        // losing suspend time from Darwin's continuous raw clock.
        if (sampled < 0 || now - sampled > 1000000 || now < sampled) {
            timespec continuous{};
            if (!clock_gettime(CLOCK_BOOTTIME, &continuous)) {
                offset = ns(continuous) - now;
                cached_offset.store(offset, std::memory_order_relaxed);
                cached_at.store(now, std::memory_order_relaxed);
            }
        }
        long long value = now + offset;
        long long prior = previous.load(std::memory_order_relaxed);
        while (value > prior &&
               !previous.compare_exchange_weak(prior, value, std::memory_order_relaxed))
            ;
        value = std::max(value, prior);
        *seconds = value / 1000000000LL;
        *nanoseconds = value % 1000000000LL;
        trace_clock(clock, *seconds, *nanoseconds);
        return 0;
    }
    clockid_t native;
    if (clock == 0)
        native = CLOCK_REALTIME;
    else if (clock == 6)
        // Darwin CLOCK_MONOTONIC is time since boot, including suspend.
        native = CLOCK_BOOTTIME;
    else if (clock == 8)
        native = CLOCK_MONOTONIC_RAW;
    else if (clock == 12)
        native = CLOCK_PROCESS_CPUTIME_ID;
    else if (clock == 16)
        native = CLOCK_THREAD_CPUTIME_ID;
    else
        return 22;
    timespec value{};
    if (clock_gettime(native, &value))
        return darwin_errno(errno);
    *seconds = value.tv_sec;
    *nanoseconds = value.tv_nsec;
    trace_clock(clock, *seconds, *nanoseconds);
    return 0;
}
int host_rwlock(int operation, void *object) {
    if (!object || operation < 0 || operation > 6)
        return 22;
    try {
        std::shared_ptr<ReadWriteLock> record;
        RwlockShard &shard = rwlock_shards[registry_index(object)];
        {
            std::lock_guard lock(shard.mutex);
            auto found = shard.objects.find(object);
            if (found != shard.objects.end() && !operation) {
                if (signature(object) == rwlock_signature && (found->second->holders || found->second->calls))
                    return 16;
                shard.objects.erase(found);
                found = shard.objects.end();
            }
            if (found == shard.objects.end()) {
                if (operation && signature(object) != 0x2da8b3b4)
                    return 22;
                record = std::make_shared<ReadWriteLock>();
                int error = pthread_rwlock_init(&record->native, nullptr);
                if (error)
                    return darwin_errno(error);
                record->initialized = true;
                shard.objects.emplace(object, record);
                mark(object, rwlock_signature);
                if (!operation)
                    return 0;
            } else {
                if (signature(object) != rwlock_signature)
                    return 22;
                record = found->second;
            }
            if (operation == 1) {
                if (record->holders || record->calls)
                    return 16;
                int error = pthread_rwlock_destroy(&record->native);
                if (error)
                    return darwin_errno(error);
                record->initialized = false;
                shard.objects.erase(object);
                mark(object, 0);
                return 0;
            }
            ++record->calls;
        }
        int error = 0;
        switch (operation) {
        case 2:
            error = pthread_rwlock_rdlock(&record->native);
            break;
        case 3:
            error = pthread_rwlock_tryrdlock(&record->native);
            break;
        case 4:
            error = pthread_rwlock_wrlock(&record->native);
            break;
        case 5:
            error = pthread_rwlock_trywrlock(&record->native);
            break;
        case 6:
            error = pthread_rwlock_unlock(&record->native);
            break;
        }
        {
            std::lock_guard lock(shard.mutex);
            --record->calls;
            if (!error) {
                if (operation != 6)
                    ++record->holders;
                else if (record->holders)
                    --record->holders;
            }
        }
        return darwin_errno(error);
    } catch (const std::bad_alloc &) {
        return 12;
    }
}
#if !defined(__OHOS__)
uintptr_t system_symbol(const std::string &name) {
    if (name == "_mine_host_mutexattr_protocol")
        return reinterpret_cast<uintptr_t>(&host_mutexattr_protocol);
    if (name == "_mine_host_mutex_init_protocol")
        return reinterpret_cast<uintptr_t>(&host_mutex_init_protocol);
    if (name == "_mine_host_mutex")
        return reinterpret_cast<uintptr_t>(&host_mutex);
    if (name == "_mine_host_cond")
        return reinterpret_cast<uintptr_t>(&host_cond);
    if (name == "_mine_host_clock")
        return reinterpret_cast<uintptr_t>(&host_clock);
    if (name == "_mine_host_rwlock")
        return reinterpret_cast<uintptr_t>(&host_rwlock);
    return 0;
}
#endif
} // namespace mine
