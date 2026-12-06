// SPDX-License-Identifier: MIT
#include "allocation.hpp"
#include "vm.hpp"
#include "darwin_errno.hpp"
#include <algorithm>
#include <cerrno>
#include <cstdlib>
#include <cstring>
#include <malloc.h>
#include <mutex>
#include <memory>
#include <new>
#include <unordered_map>

namespace mine {
namespace {
constexpr uintptr_t default_zone = 1;
constexpr uintptr_t purgeable_zone = 2;
constexpr uintptr_t arm64_purgeable_zone = 3;
bool is_purgeable(uintptr_t zone) {
    return zone == purgeable_zone || zone == arm64_purgeable_zone;
}
constexpr size_t purgeable_threshold = 32 * 1024;
constexpr size_t page_mask = 4095;
struct Allocation {
    size_t size;
    uintptr_t zone;
};
struct Counters {
    size_t blocks = 0, bytes = 0, peak = 0;
};
struct GuestStatistics {
    uint32_t blocks;
    size_t bytes, peak, reserved;
};
static_assert(sizeof(GuestStatistics) == 32 && offsetof(GuestStatistics, bytes) == 8);
struct AllocationNode {
    const void *pointer;
    Allocation allocation;
    AllocationNode *next = nullptr;
};
/* Freed metadata nodes are recycled per thread. The registry keeps exact
 * ownership and statistics; only the host allocator round trip for the node
 * itself leaves the hot path. Each thread owns at most 96 nodes and returns
 * them at thread exit, so nothing leaks for short-lived worker threads. */
struct NodeCache {
    AllocationNode *head = nullptr;
    unsigned count = 0;
    ~NodeCache() {
        while (head) {
            auto *next = head->next;
            delete head;
            head = next;
        }
    }
};
thread_local NodeCache node_cache;
AllocationNode *acquire_node(const void *pointer, Allocation allocation) {
    if (auto *node = node_cache.head) {
        node_cache.head = node->next;
        --node_cache.count;
        node->pointer = pointer;
        node->allocation = allocation;
        node->next = nullptr;
        return node;
    }
    return new AllocationNode{pointer, allocation};
}
void release_node(AllocationNode *node) noexcept {
    if (!node)
        return;
    if (node_cache.count < 96) {
        node->pointer = nullptr;
        node->next = node_cache.head;
        node_cache.head = node;
        ++node_cache.count;
        return;
    }
    delete node;
}
/* Intrusive nodes keep host allocation outside heap_mutex. Bucket lookup uses
 * one mixed pointer hash and a mask; erase unlinks the located slot directly.
 * All mutation still uses the same heap lock and exact ownership registry. */
class AllocationTable {
  public:
    using Buckets = std::unique_ptr<AllocationNode *[]>;
    ~AllocationTable() {
        for (size_t i = 0; i < capacity_; ++i)
            while (buckets_[i]) {
                auto *node = buckets_[i];
                buckets_[i] = node->next;
                delete node;
            }
    }
    AllocationNode **find_slot(const void *pointer) noexcept {
        auto **slot = &buckets_[hash(pointer) & (capacity_ - 1)];
        while (*slot && (*slot)->pointer != pointer)
            slot = &(*slot)->next;
        return slot;
    }
    AllocationNode *find(const void *pointer) noexcept { return *find_slot(pointer); }
    AllocationNode *detach(AllocationNode **slot) noexcept {
        auto *node = *slot;
        *slot = node->next;
        node->next = nullptr;
        --count_;
        return node;
    }
    void insert(AllocationNode *node) noexcept {
        auto **slot = find_slot(node->pointer);
        if (*slot)
            std::abort();
        *slot = node;
        node->next = nullptr;
        ++count_;
    }
    /* The caller retains the returned old bucket storage until after unlocking.
     * Losing a resize race releases unused storage outside the lock as well. */
    void ensure_insert_capacity(std::unique_lock<std::mutex> &lock, Buckets &retired) {
        while (count_ + 1 > capacity_ - capacity_ / 4) {
            size_t requested = capacity_;
            while (count_ + 1 > requested - requested / 4) {
                if (requested > (SIZE_MAX / sizeof(AllocationNode *)) / 2)
                    throw std::bad_alloc();
                requested *= 2;
            }
            lock.unlock();
            Buckets grown(new AllocationNode *[requested]());
            lock.lock();
            if (capacity_ >= requested ||
                count_ + 1 <= capacity_ - capacity_ / 4 ||
                count_ + 1 > requested - requested / 4) {
                lock.unlock();
                grown.reset();
                lock.lock();
                continue;
            }
            for (size_t i = 0; i < capacity_; ++i) {
                auto *node = buckets_[i];
                while (node) {
                    auto *next = node->next;
                    const size_t index = hash(node->pointer) & (requested - 1);
                    node->next = grown[index];
                    grown[index] = node;
                    node = next;
                }
            }
            retired = std::move(storage_);
            storage_ = std::move(grown);
            buckets_ = storage_.get();
            capacity_ = requested;
        }
    }
    AllocationNode *detach_zone(uintptr_t zone) noexcept {
        AllocationNode *retired = nullptr;
        for (size_t i = 0; i < capacity_; ++i) {
            auto **slot = &buckets_[i];
            while (*slot) {
                if ((*slot)->allocation.zone != zone) {
                    slot = &(*slot)->next;
                    continue;
                }
                auto *node = detach(slot);
                node->next = retired;
                retired = node;
            }
        }
        return retired;
    }
  private:
    static size_t hash(const void *pointer) noexcept {
        uint64_t value = reinterpret_cast<uintptr_t>(pointer) >> 4;
        value ^= value >> 27;
        value *= UINT64_C(0x9e3779b97f4a7c15);
        return static_cast<size_t>(value ^ (value >> 32));
    }
    AllocationNode *initial_[64]{};
    Buckets storage_;
    AllocationNode **buckets_ = initial_;
    size_t capacity_ = 64, count_ = 0;
};
/* One registry lock serialized every guest allocation and free. Under a
 * multi-threaded editor a single contended acquisition was observed holding
 * the main thread for tens of milliseconds. Shard by pointer instead: each
 * shard keeps its own table, lock and zone counters, so unrelated allocations
 * proceed in parallel. Statistics sum the shards under their own locks. */
// Linux threads often allocate from distinct arenas at the same page offset.
// Use enough independent page locks for those arenas under mixed-thread load.
constexpr size_t heap_shard_count = 64;
// Small default-zone allocations are 16-byte aligned. Record their usable
// size at the offset within the page, so a free or malloc_size can check an
// exact base address without following a chain of heap metadata nodes.
class SmallAllocationIndex {
    static constexpr unsigned alignment = 16;
    struct Page {
        uint8_t units[4096 / alignment]{};
        unsigned live = 0;
    };
    struct CachedPage { uintptr_t key = 0; Page *page = nullptr; };
    std::unordered_map<uintptr_t, Page> pages_;
    CachedPage recent_[16]{};

    Page *page_for(uintptr_t address, bool create) {
        const auto key = address >> 12;
        auto &recent = recent_[(key ^ (key >> 9)) & 15];
        if (recent.page && recent.key == key) return recent.page;
        auto it = pages_.find(key);
        if (it == pages_.end()) {
            if (!create) return nullptr;
            it = pages_.try_emplace(key).first;
        }
        // Keep a bounded number of empty pages for repeated malloc/free
        // cycles. Map element addresses stay stable across rehashing.
        if (recent.page && !recent.page->live) pages_.erase(recent.key);
        recent = {key, &it->second};
        return recent.page;
    }
  public:
    static bool fits(const void *pointer, size_t size) {
        return !(reinterpret_cast<uintptr_t>(pointer) % alignment) &&
               size && !(size % alignment) && size / alignment <= UINT8_MAX;
    }
    void insert(const void *pointer, size_t size) {
        const auto addr = reinterpret_cast<uintptr_t>(pointer);
        auto *page = page_for(addr, true);
        auto &units = page->units[(addr & page_mask) / alignment];
        if (units) std::abort();
        units = static_cast<uint8_t>(size / alignment);
        ++page->live;
    }
    size_t lookup(const void *pointer, bool take = false) {
        const auto addr = reinterpret_cast<uintptr_t>(pointer);
        if (addr % alignment) return 0;
        auto *page = page_for(addr, false);
        if (!page) return 0;
        auto &units = page->units[(addr & page_mask) / alignment];
        size_t size = size_t(units) * alignment;
        if (take && size) {
            units = 0;
            --page->live;
        }
        return size;
    }
};
struct alignas(64) HeapShard {
    std::mutex mutex;
    AllocationTable table;
    SmallAllocationIndex small;
    Counters ordinary, purgeable;
    std::unordered_map<uintptr_t, Counters> other_zones;

    Counters &counters_for(uintptr_t zone) {
        if (zone == default_zone) return ordinary;
        if (is_purgeable(zone)) return purgeable;
        return other_zones[zone];
    }
};
HeapShard heap_shards[heap_shard_count];
/* The shard count is a runtime knob only so an A/B run can prove the effect
 * on the same binary; production keeps all shards. */
unsigned active_shard_count() {
    static const unsigned count = [] {
        const char *option = std::getenv("MINE_HEAP_SHARDS");
        if (!option) return unsigned(heap_shard_count);
        long value = std::strtol(option, nullptr, 10);
        if (value < 1) value = 1;
        if (value > long(heap_shard_count)) value = long(heap_shard_count);
        // Keep the mask cheap; the A/B knob only needs powers of two.
        unsigned power = 1;
        while (power * 2 <= unsigned(value)) power *= 2;
        return power;
    }();
    return count;
}
size_t shard_index(const void *pointer) noexcept {
    uint64_t value = reinterpret_cast<uintptr_t>(pointer) >> 12;
    value ^= value >> 33;
    value *= UINT64_C(0xff51afd7ed558ccd);
    value ^= value >> 33;
    return size_t(value) & (active_shard_count() - 1);
}

void account(Counters &state, size_t old_size, size_t new_size) {
    state.bytes = state.bytes - old_size + new_size;
    state.peak = std::max(state.peak, state.bytes);
}
size_t rounded_capacity(size_t size) {
    if (size > SIZE_MAX - 15)
        return 0;
    return (std::max(size, size_t{1}) + 15) & ~size_t{15};
}
void release_allocation(void *pointer, Allocation allocation) {
    if (is_purgeable(allocation.zone)) {
        if (deallocate_guest_vm(current_task_port, reinterpret_cast<vm_address_t>(pointer),
                                allocation.size) != KERN_SUCCESS)
            std::abort();
    } else {
        std::free(pointer);
    }
}
void *record(void *pointer, uintptr_t zone, size_t size, bool fresh) {
    if (!pointer) {
        guest_errno = 12;
        return nullptr;
    }
    try {
        HeapShard &shard = heap_shards[shard_index(pointer)];
        if (zone == default_zone && SmallAllocationIndex::fits(pointer, size)) {
            std::lock_guard lock(shard.mutex);
            if (!fresh && shard.table.find(pointer)) std::abort();
            shard.small.insert(pointer, size);
            ++shard.ordinary.blocks;
            account(shard.ordinary, 0, size);
            return pointer;
        }
        AllocationNode *prepared = acquire_node(pointer, {size, zone});
        AllocationTable::Buckets retired;
        try {
            std::unique_lock lock(shard.mutex);
            shard.table.ensure_insert_capacity(lock, retired);
            auto &state = shard.counters_for(zone);
            if (!fresh && shard.small.lookup(pointer)) std::abort();
            shard.table.insert(prepared);
            ++state.blocks;
            account(state, 0, size);
        } catch (...) {
            release_node(prepared);
            throw;
        }
        return pointer;
    } catch (const std::bad_alloc &) {
        release_allocation(pointer, {size, zone});
        guest_errno = 12;
        return nullptr;
    }
}
uintptr_t allocation_zone(uintptr_t requested, size_t size) {
    return requested == purgeable_zone && size <= purgeable_threshold ? default_zone : requested;
}
size_t zone_capacity(uintptr_t zone, size_t size) {
    if (!is_purgeable(zone)) return rounded_capacity(size);
    const size_t mask = zone == arm64_purgeable_zone ? 16383 : page_mask;
    return size > SIZE_MAX - mask ? 0 : (std::max(size, size_t{1}) + mask) & ~mask;
}
void *allocate_memory(uintptr_t zone, size_t size, size_t alignment, bool zero) {
    if (is_purgeable(zone)) {
        vm_address_t address = 0;
        if (allocate_purgeable_heap(&address, size, alignment, zone == arm64_purgeable_zone) != KERN_SUCCESS) {
            guest_errno = 12;
            return nullptr;
        }
        return reinterpret_cast<void *>(address);
    }
    void *pointer = nullptr;
    if (alignment) {
        int error = ::posix_memalign(&pointer, alignment, size);
        if (error) {
            guest_errno = error == EINVAL ? 22 : 12;
            return nullptr;
        }
        if (zero)
            std::memset(pointer, 0, size);
    } else {
        pointer = zero ? std::calloc(1, size) : std::malloc(size);
    }
    if (!pointer) guest_errno = 12;
    return pointer;
}
void *zone_allocate(uintptr_t zone, size_t count, size_t size, size_t alignment, int zero) {
    if (count && size > SIZE_MAX / count) {
        guest_errno = 12;
        return nullptr;
    }
    size *= count;
    zone = allocation_zone(zone, size);
    size = zone_capacity(zone, size);
    if (!size) {
        guest_errno = 12;
        return nullptr;
    }
    return record(allocate_memory(zone, size, alignment, zero), zone, size, true);
}
bool accepts_zone(uintptr_t requested, uintptr_t owner) {
    return !requested || owner == requested || (requested == purgeable_zone && owner == default_zone);
}
bool detach_allocation(uintptr_t zone, void *pointer, Allocation &allocation,
                       AllocationNode *&retired) {
    HeapShard &shard = heap_shards[shard_index(pointer)];
    std::lock_guard lock(shard.mutex);
    if (accepts_zone(zone, default_zone)) {
        if (size_t size = shard.small.lookup(pointer, true)) {
            allocation = {size, default_zone};
            --shard.ordinary.blocks;
            account(shard.ordinary, size, 0);
            return true;
        }
    }
    auto **slot = shard.table.find_slot(pointer);
    if (!*slot || !accepts_zone(zone, (*slot)->allocation.zone))
        return false;
    allocation = (*slot)->allocation;
    auto &state = shard.counters_for(allocation.zone);
    --state.blocks;
    account(state, allocation.size, 0);
    retired = shard.table.detach(slot);
    return true;
}
void zone_free(uintptr_t zone, void *pointer) {
    if (!pointer)
        return;
    Allocation allocation;
    AllocationNode *retired = nullptr;
    if (!detach_allocation(zone,pointer,allocation,retired))
        std::abort();
    release_allocation(pointer, allocation);
    // The extracted node returns to this thread's cache outside heap_mutex.
    release_node(retired);
}
void *zone_realloc(uintptr_t zone, void *pointer, size_t size) {
    if (!pointer)
        return zone_allocate(zone ? zone : default_zone, 1, size, 0, 0);
    const size_t source_shard = shard_index(pointer);
    AllocationNode *node = nullptr;
    {
        HeapShard &shard = heap_shards[source_shard];
        AllocationTable::Buckets retired;
        std::unique_lock lock(shard.mutex);
        if (size_t small = shard.small.lookup(pointer)) {
            if (!accepts_zone(zone, default_zone)) std::abort();
            // The existing realloc path can move an ownership node between
            // shards even if the underlying allocator has already moved the
            // block. Reserve the node before touching the original pointer.
            try {
                shard.table.ensure_insert_capacity(lock, retired);
                auto *promoted = acquire_node(pointer, {small, default_zone});
                shard.table.insert(promoted);
                shard.small.lookup(pointer, true);
            } catch (const std::bad_alloc &) {
                guest_errno = 12;
                return nullptr;
            }
        }
        auto **slot = shard.table.find_slot(pointer);
        if (!*slot || !accepts_zone(zone, (*slot)->allocation.zone))
            std::abort();
        const Allocation old = (*slot)->allocation;
        const uintptr_t target = allocation_zone(zone ? zone : old.zone, size);
        const size_t capacity = zone_capacity(target, size);
        if (!capacity) {
            guest_errno = 12;
            return nullptr;
        }
        try {
            shard.counters_for(target);
        } catch (const std::bad_alloc &) {
            guest_errno = 12;
            return nullptr;
        }
        // Darwin realloc(p, 0) returns a minimum-sized allocation, unlike glibc's
        // free-and-NULL behavior. An allocation failure still retains the old block.
        const bool mapped = is_purgeable(old.zone) || is_purgeable(target);
        void *replacement = mapped ? allocate_memory(target, capacity, 0, false) :
                                    std::realloc(pointer, capacity);
        if (!replacement) {
            guest_errno = 12;
            return nullptr;
        }
        if (mapped) {
            if (is_purgeable(old.zone)) {
                int state = VM_PURGABLE_NONVOLATILE;
                control_guest_purgeable(current_task_port, reinterpret_cast<vm_address_t>(pointer),
                                        VM_PURGABLE_SET_STATE, &state);
            }
            std::memcpy(replacement, pointer, std::min(old.size, size));
            release_allocation(pointer, old);
        }
        node = shard.table.detach(slot);
        auto &previous = shard.counters_for(old.zone);
        --previous.blocks;
        account(previous, old.size, 0);
        node->allocation = {capacity, target};
        node->pointer = replacement;
        if (shard_index(replacement) == source_shard) {
            auto &next = shard.counters_for(target);
            ++next.blocks;
            account(next, 0, capacity);
            shard.table.insert(node);
            return replacement;
        }
    }
    // A moved block belongs to the destination shard. Only one registry lock
    // is ever held, so no lock-order exchange is possible.
    HeapShard &destination = heap_shards[shard_index(node->pointer)];
    AllocationTable::Buckets dest_retired;
    {
        std::unique_lock lock(destination.mutex);
        try {
            destination.table.ensure_insert_capacity(lock, dest_retired);
        } catch (const std::bad_alloc &) {
            // Keep tracking the moved block even if bucket growth fails.
        }
        auto &next = destination.counters_for(node->allocation.zone);
        ++next.blocks;
        account(next, 0, node->allocation.size);
        destination.table.insert(node);
    }
    return const_cast<void *>(node->pointer);
}
size_t allocation_size(uintptr_t zone, const void *pointer) {
    HeapShard &shard = heap_shards[shard_index(pointer)];
    std::lock_guard lock(shard.mutex);
    if (!zone || zone == default_zone)
        if (size_t size = shard.small.lookup(pointer)) return size;
    auto *found = shard.table.find(pointer);
    return !found || (zone && found->allocation.zone != zone) ? 0 : found->allocation.size;
}
uintptr_t allocation_owner(const void *pointer) {
    HeapShard &shard = heap_shards[shard_index(pointer)];
    std::lock_guard lock(shard.mutex);
    if (shard.small.lookup(pointer)) return default_zone;
    auto *found = shard.table.find(pointer);
    return found ? found->allocation.zone : 0;
}
size_t good_size(size_t size) {
    size_t capacity = rounded_capacity(size);
    return capacity ? capacity : size;
}
size_t purgeable_good_size(size_t size) {
    const size_t capacity = zone_capacity(allocation_zone(purgeable_zone, size), size);
    return capacity ? capacity : size;
}
void zone_destroy(uintptr_t zone) {
    if (zone <= arm64_purgeable_zone)
        std::abort();
    for (auto &shard : heap_shards) {
        AllocationNode *retired;
        {
            std::lock_guard lock(shard.mutex);
            retired = shard.table.detach_zone(zone);
            for (auto *node = retired; node; node = node->next)
                std::free(const_cast<void *>(node->pointer));
            shard.other_zones.erase(zone);
        }
        while (retired) {
            auto *next = retired->next;
            release_node(retired);
            retired = next;
        }
    }
}
void zone_statistics(uintptr_t zone, GuestStatistics *out) {
    Counters result;
    for (auto &shard : heap_shards) {
        std::lock_guard lock(shard.mutex);
        auto add = [&](const Counters &state) {
            result.blocks += state.blocks;
            result.bytes += state.bytes;
            result.peak += state.peak;
        };
        if (!zone || zone == default_zone) add(shard.ordinary);
        if (!zone || is_purgeable(zone)) add(shard.purgeable);
        if (!zone) {
            for (const auto &entry : shard.other_zones)
                add(entry.second);
        } else if (auto it = shard.other_zones.find(zone); it != shard.other_zones.end()) {
            add(it->second);
        }
    }
    *out = {static_cast<uint32_t>(std::min(result.blocks, size_t(UINT32_MAX))), result.bytes,
            result.peak, result.bytes};
}
} // namespace
void allocation_fork_prepare() {
    for (auto &shard : heap_shards)
        shard.mutex.lock();
}
void allocation_fork_finish(bool child) {
    if (child) {
        for (auto &shard : heap_shards)
            new (&shard.mutex) std::mutex;
        return;
    }
    for (size_t i = heap_shard_count; i-- > 0;)
        heap_shards[i].mutex.unlock();
}
size_t guest_good_size(size_t size) { return good_size(size); }
size_t guest_allocation_size(const void *pointer) { return allocation_size(0, pointer); }
void guest_allocation_statistics(void *out) {
    if (out) zone_statistics(default_zone, static_cast<GuestStatistics *>(out));
}
void *guest_malloc(size_t size) {
    return zone_allocate(default_zone, 1, size, 0, 0);
}
void *guest_calloc(size_t count, size_t size) {
    return zone_allocate(default_zone, count, size, 0, 1);
}
void *guest_realloc(void *pointer, size_t size) {
    return zone_realloc(0, pointer, size);
}
void guest_free(void *pointer) {
    zone_free(0, pointer);
}
void *guest_arm64_purgeable_allocate(size_t size, size_t alignment) {
    return zone_allocate(arm64_purgeable_zone, 1, size, alignment, 0);
}
size_t guest_arm64_purgeable_size(const void *pointer) {
    return allocation_size(arm64_purgeable_zone, pointer);
}
void *guest_arm64_purgeable_resize(void *pointer, size_t size) {
    return zone_realloc(arm64_purgeable_zone, pointer, size);
}
void guest_arm64_purgeable_free(void *pointer) {
    zone_free(arm64_purgeable_zone, pointer);
}
void guest_arm64_purgeable_statistics(void *out) {
    if (out) zone_statistics(arm64_purgeable_zone, static_cast<GuestStatistics *>(out));
}
size_t guest_purgeable_pressure_relief(size_t goal) {
    return purge_volatile_mappings(true, goal);
}
int guest_try_free(void *pointer) {
    if (!pointer)
        return 1;
    Allocation allocation;
    AllocationNode *retired = nullptr;
    if (!detach_allocation(0,pointer,allocation,retired))
        return 0;
    release_allocation(pointer, allocation);
    release_node(retired);
    return 1;
}
int guest_posix_memalign(void **out, size_t alignment, size_t size) {
    if (!out || alignment < sizeof(void *) || (alignment & (alignment - 1)))
        return 22;
    int previous = guest_errno;
    void *pointer = zone_allocate(default_zone, 1, size, alignment, 0);
    int error = pointer ? 0 : guest_errno;
    guest_errno = previous;
    if (!error)
        *out = pointer;
    return error;
}
void *adopt_guest_allocation(void *pointer) {
    if (!pointer)
        return nullptr;
    // Native allocating libc calls may return an 8-byte-offset size bucket.
    // Resize before transfer so every advertised guest byte really exists.
    size_t size = rounded_capacity(::malloc_usable_size(pointer));
    void *replacement = size ? std::realloc(pointer, size) : nullptr;
    if (!replacement)
        std::free(pointer);
    return record(replacement, default_zone, size, false);
}
uintptr_t allocation_symbol(const std::string &name) {
#define ALLOCATION(symbol, function)                                                               \
    if (name == "_mine_host_" symbol)                                                              \
    return reinterpret_cast<uintptr_t>(&function)
    ALLOCATION("malloc", guest_malloc);
    ALLOCATION("calloc", guest_calloc);
    ALLOCATION("realloc", guest_realloc);
    ALLOCATION("free", guest_free);
    ALLOCATION("try_free", guest_try_free);
    ALLOCATION("posix_memalign", guest_posix_memalign);
    ALLOCATION("zone_allocate", zone_allocate);
    ALLOCATION("zone_free", zone_free);
    ALLOCATION("zone_realloc", zone_realloc);
    ALLOCATION("zone_destroy", zone_destroy);
    ALLOCATION("allocation_size", allocation_size);
    ALLOCATION("allocation_owner", allocation_owner);
    ALLOCATION("malloc_good_size", good_size);
    ALLOCATION("purgeable_good_size", purgeable_good_size);
    ALLOCATION("purgeable_pressure_relief", guest_purgeable_pressure_relief);
    ALLOCATION("zone_statistics", zone_statistics);
#undef ALLOCATION
    return 0;
}
} // namespace mine
