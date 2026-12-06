// SPDX-License-Identifier: MIT
#include "vm.hpp"
#include "ipc.hpp"
#include "darwin_errno.hpp"
#include "../launcher/supervisor.hpp"
#include <algorithm>
#include <cerrno>
#include <chrono>
#include <cctype>
#include <cstdio>
#include <cstdlib>
#include <cstring>
#include <fcntl.h>
#include <map>
#include <memory>
#include <mutex>
#include <sys/mman.h>
#include <sys/select.h>
#include <sys/stat.h>
#include <sys/uio.h>
#include <unistd.h>
#include <vector>
#include <type_traits>

#ifndef SEEK_DATA
#define SEEK_DATA 3
#define SEEK_HOLE 4
#endif

namespace mine {
namespace {
constexpr uintptr_t page_mask = 4095;
constexpr unsigned vm_tag_mask = 0xff000000U;
struct VmFailure {
    kern_return_t code;
};
uint64_t next_object_id = (uint64_t(1) << 56);
struct Object {
    uint64_t id = ++next_object_id;
    uintptr_t anchor = 0, size = 0;
    int extent_fd = -1;
    dev_t extent_device = 0;
    ino_t extent_inode = 0;
    bool matches_extent_fd(int fd) const {
        struct stat file{};
        return fd >= 0 && !fstat(fd, &file) && file.st_dev == extent_device && file.st_ino == extent_inode &&
               uint64_t(file.st_size) == size && fcntl(fd, F_GET_SEALS) ==
                   (F_SEAL_SHRINK | F_SEAL_GROW | F_SEAL_SEAL);
    }
    int purgeable_state = VM_PURGABLE_DENY;
    bool purgeable_heap = false, purge_on_volatile = false;
    ~Object() {
        if (matches_extent_fd(extent_fd)) close(extent_fd);
        if (size)
            munmap(reinterpret_cast<void *>(anchor), size);
    }
};
struct MemoryEntry {
    std::shared_ptr<Object> object;
    uintptr_t offset = 0, size = 0;
    vm_prot_t access = VM_PROT_NONE;
};
constexpr char memoryEntryDomain = 0;
struct Region {
    // Direct POSIX mappings have no aliasable Mach backing object.
    uintptr_t end, offset;
    std::shared_ptr<Object> object;
    vm_prot_t current, maximum;
    vm_inherit_t inheritance;
    unsigned tag = 0;
    bool loader_owned = false;
    bool translated = false;
    uint64_t posix_allocation = 0;
};
using Regions = std::map<uintptr_t, Region>;
using Pieces = std::vector<std::pair<uintptr_t, Region>>;
std::mutex mappings_mutex;
Regions mappings;
uint64_t mapping_generation = 1;
enum class GuestArena { Unknown, Off, Ready, Failed };
#if defined(__OHOS__)
GuestArena guest_arena = GuestArena::Off;
#else
GuestArena guest_arena = GuestArena::Unknown;
#endif
uintptr_t guest_arena_base = 0, guest_arena_size = 0;

bool vm_ranges_available() {
#if defined(__OHOS__)
    // OHOS intercepts Darwin SVC at the patched Mach-O instruction sites.
    // Its native mappings do not publish ranges to the Linux supervisor.
    return true;
#else
    return guest_ranges_available();
#endif
}

bool publish_executable_ranges(std::span<const GuestRange> ranges) {
#if defined(__OHOS__)
    (void)ranges;
    return true;
#else
    return replace_guest_ranges(ranges);
#endif
}

kern_return_t native_error(int error) {
    switch (error) {
    case ENOMEM:
    case EEXIST:
        return KERN_NO_SPACE;
    case EACCES:
    case EPERM:
        return KERN_PROTECTION_FAILURE;
    case EMFILE:
    case ENFILE:
    case ENOSPC:
        return KERN_RESOURCE_SHORTAGE;
    default:
        return KERN_INVALID_ARGUMENT;
    }
}
[[noreturn]] void inconsistent_mapping() {
    static constexpr char message[] =
        "{\"error\":\"vm_mapping\",\"category\":\"host\","
        "\"message\":\"unable to restore the native virtual memory map\"}\n";
    (void)write(2, message, sizeof(message) - 1);
    _exit(125);
}
bool round_size(uintptr_t size, uintptr_t &rounded) {
    if (size > UINTPTR_MAX - page_mask)
        return false;
    rounded = (size + page_mask) & ~page_mask;
    return true;
}
bool interval(uintptr_t address, uintptr_t size, uintptr_t &start, uintptr_t &end) {
    if (size > UINTPTR_MAX - address || !round_size(address + size, end))
        return false;
    start = address & ~page_mask;
    return true;
}
void ensure_guest_arena() {
    if (guest_arena == GuestArena::Ready || guest_arena == GuestArena::Off)
        return;
    if (guest_arena == GuestArena::Failed)
        throw VmFailure{KERN_NO_SPACE};
    const char *enabled = std::getenv("MINE_GUEST_VA_ARENA");
    // Default on. One interval is what lets inclusive SUD skip native SIGSYS.
    // =0 keeps the historical scattered maps and the exclusive fallback.
    if (enabled && !std::strcmp(enabled, "0")) {
        guest_arena = GuestArena::Off;
        return;
    }
    bool forced = enabled && !std::strcmp(enabled, "1");
    // Contiguous PROT_NONE claim. Native mmap(nullptr) cannot fill it.
    static constexpr uintptr_t darwin_commpage = 0x00007fffffe00000ull;
    static constexpr uintptr_t sizes[] = {uintptr_t(64) << 30, uintptr_t(32) << 30,
                                          uintptr_t(16) << 30, uintptr_t(8) << 30};
    static constexpr uintptr_t hints[] = {0x0000200000000000ull, 0x0000100000000000ull, 0};
    for (uintptr_t bytes : sizes) {
        for (uintptr_t hint : hints) {
            int flags = MAP_PRIVATE | MAP_ANONYMOUS | MAP_NORESERVE;
            if (hint)
                flags |= MAP_FIXED_NOREPLACE;
            void *p = mmap(reinterpret_cast<void *>(hint), bytes, PROT_NONE, flags, -1, 0);
            if (p == MAP_FAILED)
                continue;
            auto addr = reinterpret_cast<uintptr_t>(p);
            if ((hint && addr != hint) || (addr & page_mask) || addr > UINTPTR_MAX - bytes ||
                (addr <= darwin_commpage && darwin_commpage - addr < bytes)) {
                munmap(p, bytes);
                continue;
            }
            guest_arena_base = addr;
            guest_arena_size = bytes;
            guest_arena = GuestArena::Ready;
            return;
        }
    }
    if (forced) {
        guest_arena = GuestArena::Failed;
        throw VmFailure{KERN_NO_SPACE};
    }
    // Soft default: exclusive SUD still runs if the reservation cannot be placed.
    guest_arena = GuestArena::Off;
}
bool reserve_guest_arena(uintptr_t *base, uintptr_t *size) {
    try {
        ensure_guest_arena();
    } catch (...) {
        return false;
    }
    if (guest_arena != GuestArena::Ready)
        return false;
    if (base)
        *base = guest_arena_base;
    if (size)
        *size = guest_arena_size;
    return true;
}
bool inside_guest_arena(uintptr_t start, uintptr_t size) {
    if (guest_arena != GuestArena::Ready)
        return false;
    uintptr_t end = guest_arena_base + guest_arena_size;
    return start >= guest_arena_base && start < end && size <= end - start;
}
bool occupied_guest(uintptr_t start, uintptr_t end) {
    auto it = mappings.upper_bound(start);
    if (it != mappings.begin() && std::prev(it)->second.end > start)
        return true;
    return it != mappings.end() && it->first < end;
}
uintptr_t place_guest_arena(uintptr_t size, uintptr_t mask) {
    if (guest_arena != GuestArena::Ready || !size || size > guest_arena_size)
        return 0;
    const uintptr_t align = mask | page_mask;
    const uintptr_t limit = guest_arena_base + guest_arena_size;
    uintptr_t cursor = guest_arena_base;
    auto try_gap = [&](uintptr_t gap_start, uintptr_t gap_end) -> uintptr_t {
        if (gap_end <= gap_start || size > gap_end - gap_start)
            return 0;
        if (align > UINTPTR_MAX - gap_start)
            return 0;
        uintptr_t aligned = (gap_start + align) & ~align;
        if (aligned < gap_start || aligned >= gap_end || size > gap_end - aligned)
            return 0;
        return aligned;
    };
    for (const auto &[at, region] : mappings) {
        if (region.end <= cursor)
            continue;
        if (at >= limit)
            break;
        if (at > cursor)
            if (uintptr_t found = try_gap(cursor, at < limit ? at : limit))
                return found;
        if (region.end > cursor)
            cursor = region.end;
        if (cursor >= limit)
            return 0;
    }
    return try_gap(cursor, limit);
}
int cover_guest_arena(uintptr_t address, uintptr_t size) {
    void *p = mmap(reinterpret_cast<void *>(address), size, PROT_NONE,
                   MAP_PRIVATE | MAP_ANONYMOUS | MAP_FIXED | MAP_NORESERVE, -1, 0);
    if (p == MAP_FAILED)
        return -1;
    if (reinterpret_cast<uintptr_t>(p) != address) {
        munmap(p, size);
        errno = ENOMEM;
        return -1;
    }
    return 0;
}
std::shared_ptr<Object> make_object(uintptr_t size) {
    auto object = std::make_shared<Object>();
    // A retained descriptor lets fork enumerate sparse shmem data, including
    // swapped pages. Small VM objects keep the inexpensive fd-free path.
    constexpr uintptr_t sparseThreshold = 2 * 1024 * 1024;
    void *anchor = MAP_FAILED;
    if (size >= sparseThreshold) {
        int fd = memfd_create("mine-mach-vm", MFD_CLOEXEC | MFD_ALLOW_SEALING);
        if (fd >= 0) {
            struct stat file{};
            if (!ftruncate(fd, off_t(size)) && !fstat(fd, &file) && (file.st_mode & 0111) &&
                !fcntl(fd, F_ADD_SEALS, F_SEAL_SHRINK | F_SEAL_GROW | F_SEAL_SEAL)) {
                // Leave all select()-addressable guest descriptor numbers free.
                int retained = fcntl(fd, F_DUPFD_CLOEXEC, FD_SETSIZE);
                if (retained >= 0) {
                    anchor = mmap(nullptr, size, PROT_READ | PROT_WRITE, MAP_SHARED, retained, 0);
                    if (anchor == MAP_FAILED) close(retained);
                    else {
                        object->extent_fd = retained;
                        object->extent_device = file.st_dev;
                        object->extent_inode = file.st_ino;
                    }
                }
            }
            close(fd);
        }
    }
    if (anchor == MAP_FAILED)
        anchor = mmap(nullptr, size, PROT_READ | PROT_WRITE, MAP_SHARED | MAP_ANONYMOUS, -1, 0);
    if (anchor == MAP_FAILED)
        throw VmFailure{native_error(errno)};
    object->anchor = reinterpret_cast<uintptr_t>(anchor);
    object->size = size;
    // Guest aliases clone this stable shared mapping with old_size=0 mremap
    // and receive their own independent protections.
    return object;
}
bool covered(const Regions &regions, uintptr_t start, uintptr_t end, bool allow_loader = true) {
    auto it = regions.upper_bound(start);
    if (it != regions.begin())
        --it;
    while (start < end && it != regions.end() && it->first <= start && it->second.end > start) {
        if (!allow_loader && it->second.loader_owned)
            return false;
        start = it->second.end;
        ++it;
    }
    return start >= end;
}
void split(Regions &regions, uintptr_t address) {
    auto it = regions.upper_bound(address);
    if (it == regions.begin())
        return;
    --it;
    if (it->first == address || it->second.end <= address)
        return;
    Region right = it->second;
    right.offset += address - it->first;
    regions.emplace(address, std::move(right));
    it->second.end = address;
}
void erase_range(Regions &regions, uintptr_t start, uintptr_t end) {
    split(regions, start);
    split(regions, end);
    regions.erase(regions.lower_bound(start), regions.lower_bound(end));
}
Pieces pieces(uintptr_t start, uintptr_t end) {
    Pieces result;
    auto it = mappings.upper_bound(start);
    if (it != mappings.begin())
        --it;
    while (it != mappings.end() && it->first < end) {
        if (it->second.end > start) {
            auto at = std::max(start, it->first);
            Region part = it->second;
            part.offset += at - it->first;
            part.end = std::min(end, part.end);
            result.emplace_back(at, std::move(part));
        }
        ++it;
    }
    return result;
}
std::vector<GuestRange> executable_ranges(const Regions &regions) {
    if (!vm_ranges_available())
        throw VmFailure{KERN_FAILURE};
    std::vector<GuestRange> result;
    for (const auto &[start, region] : regions) {
        if (region.translated || !(region.current & VM_PROT_EXECUTE))
            continue;
        if (!result.empty() && result.back().end == start)
            result.back().end = region.end;
        else {
            if (result.size() == guest_range_capacity)
                throw VmFailure{KERN_RESOURCE_SHORTAGE};
            result.push_back({start, region.end});
        }
    }
    return result;
}
void commit(Regions &next, const std::vector<GuestRange> &executable) {
    mappings.swap(next);
    ++mapping_generation;
    if (!publish_executable_ranges(executable))
        inconsistent_mapping(); // Capacity and supervisor availability were checked before
                                // mutation.
}
struct TemporaryMap {
    uintptr_t address = 0, size = 0;
    bool retained = false;
    bool in_arena = false;
    ~TemporaryMap() {
        if (!size || retained)
            return;
        if (in_arena) {
            if (cover_guest_arena(address, size))
                inconsistent_mapping();
        } else
            munmap(reinterpret_cast<void *>(address), size);
    }
};
void reserve(TemporaryMap &mapping, uintptr_t requested, uintptr_t size, bool anywhere,
             uintptr_t mask = 0) {
    ensure_guest_arena();
    if (guest_arena == GuestArena::Ready) {
        uintptr_t start = requested;
        if (anywhere) {
            start = place_guest_arena(size, mask);
            if (!start)
                throw VmFailure{KERN_NO_SPACE};
        } else if (!inside_guest_arena(requested, size) ||
                   occupied_guest(requested, requested + size))
            throw VmFailure{KERN_NO_SPACE};
        mapping.address = start;
        mapping.size = size;
        mapping.in_arena = true;
        return;
    }
    uintptr_t reserve_size = size;
    if (anywhere && mask) {
        if (mask > UINTPTR_MAX - size || !round_size(size + mask, reserve_size))
            throw VmFailure{KERN_NO_SPACE};
    }
    void *p = mmap(reinterpret_cast<void *>(requested), reserve_size, PROT_NONE,
                   MAP_PRIVATE | MAP_ANONYMOUS | (anywhere ? 0 : MAP_FIXED_NOREPLACE), -1, 0);
    if (p == MAP_FAILED)
        throw VmFailure{native_error(errno)};
    mapping.address = reinterpret_cast<uintptr_t>(p);
    mapping.size = reserve_size;
    if (!anywhere && mapping.address != requested)
        throw VmFailure{
            KERN_NO_SPACE}; // Kernel ignored NOREPLACE; the RAII guard removes the wrong map.
    if (anywhere && mask) {
        uintptr_t aligned = (mapping.address + (mask | page_mask)) & ~(mask | page_mask);
        uintptr_t end = mapping.address + reserve_size;
        if (aligned < mapping.address || aligned > end || size > end - aligned)
            throw VmFailure{KERN_NO_SPACE};
        if (aligned > mapping.address)
            munmap(reinterpret_cast<void *>(mapping.address), aligned - mapping.address);
        if (end > aligned + size)
            munmap(reinterpret_cast<void *>(aligned + size), end - aligned - size);
        mapping.address = aligned;
        mapping.size = size;
    }
}
int native_protection(const Region &region) {
    return region.translated ? region.current & ~VM_PROT_EXECUTE : region.current;
}
bool map_piece(uintptr_t start, const Region &region) {
    void *mapped =
        mremap(reinterpret_cast<void *>(region.object->anchor + region.offset), 0,
               region.end - start, MREMAP_MAYMOVE | MREMAP_FIXED, reinterpret_cast<void *>(start));
    if (mapped == MAP_FAILED)
        return false;
    return mprotect(mapped, region.end - start, native_protection(region)) == 0;
}
void restore(const Pieces &original) {
    for (const auto &[start, region] : original)
        if (!map_piece(start, region))
            inconsistent_mapping();
}
std::shared_ptr<Object> snapshot_object(const Pieces &source, uintptr_t start, uintptr_t size) {
    auto object = make_object(size);
    for (const auto &[at, region] : source) {
        std::memcpy(reinterpret_cast<void *>(object->anchor + at - start),
                    reinterpret_cast<const void *>(region.object->anchor + region.offset),
                    region.end - at);
    }
    return object;
}
kern_return_t allocate_impl(vm_address_t *address, vm_size_t size, int flags,
                            vm_prot_t protection, bool loader_owned = false,
                            size_t alignment_mask = 0, bool purgeable_heap = false,
                            bool translated = false, const MemoryEntry *entry = nullptr,
                            uintptr_t entry_offset = 0, bool private_copy = false,
                            vm_prot_t maximum = VM_PROT_ALL, vm_inherit_t inheritance = VM_INHERIT_DEFAULT) {
    constexpr unsigned supported = VM_FLAGS_ANYWHERE | VM_FLAGS_OVERWRITE |
        VM_FLAGS_PURGABLE | vm_tag_mask;
    if (!address || (unsigned(flags) & ~supported))
        return KERN_INVALID_ARGUMENT;
    bool anywhere = flags & VM_FLAGS_ANYWHERE, overwrite = flags & VM_FLAGS_OVERWRITE;
    if (anywhere && overwrite)
        return KERN_INVALID_ARGUMENT;
    if (!size) {
        *address = 0;
        return KERN_SUCCESS;
    }
    if (!round_size(size, size))
        return KERN_INVALID_ARGUMENT;
    uintptr_t start = anywhere ? 0 : *address & ~page_mask;
    if (!anywhere && size > UINTPTR_MAX - start)
        return KERN_INVALID_ARGUMENT;
    try {
        std::lock_guard lock(mappings_mutex);
        ensure_guest_arena();
        if (!anywhere && guest_arena == GuestArena::Ready && !inside_guest_arena(start, size))
            return KERN_NO_SPACE;
        if (overwrite && !covered(mappings, start, start + size))
            return KERN_NOT_SUPPORTED;
        TemporaryMap target;
        if (!overwrite) {
            reserve(target, start, size, anywhere, alignment_mask);
            start = target.address;
        }
        // Reserve a requested guest address before an internal object mapping
        // can consume that same free interval.
        auto object = entry && !private_copy ? entry->object : make_object(size);
        uintptr_t offset = entry ? entry->offset + entry_offset : 0;
        if (entry && private_copy) {
            std::memcpy(reinterpret_cast<void *>(object->anchor),
                        reinterpret_cast<const void *>(entry->object->anchor + offset), size);
            offset = 0;
        }
        if (flags & VM_FLAGS_PURGABLE) {
            object->purgeable_state = VM_PURGABLE_NONVOLATILE;
            object->purgeable_heap = purgeable_heap;
        }
        Regions next = mappings;
        erase_range(next, start, start + size);
        Region region{start + size, offset, object, protection, maximum, inheritance,
                      unsigned(flags) >> 24, loader_owned, translated};
        next.emplace(start, region);
        auto executable = executable_ranges(next);
        auto original = overwrite ? pieces(start, start + size) : Pieces{};
        for (auto &[at, old] : original)
            if (!old.object) return KERN_NOT_SUPPORTED;
        if (!map_piece(start, region)) {
            int error = errno;
            if (overwrite)
                restore(original);
            return native_error(error);
        }
        target.retained = true;
        commit(next, executable);
        *address = start;
        return KERN_SUCCESS;
    } catch (const VmFailure &error) {
        return error.code;
    } catch (const std::bad_alloc &) {
        return KERN_RESOURCE_SHORTAGE;
    }
}
// Range transactions own only affected nodes. The fixed integer comparator and
// equal std::allocator node handles cannot allocate during publication.
void commit_interval(Regions::iterator first, Regions::iterator last, Regions &replacement,
                     const std::vector<GuestRange> *executable) noexcept {
    static_assert(std::allocator_traits<Regions::allocator_type>::is_always_equal::value);
    static_assert(std::is_nothrow_destructible_v<Region>);
    mappings.erase(first, last);
    while (!replacement.empty()) {
        auto node = replacement.extract(replacement.begin());
        if (!mappings.insert(std::move(node)).inserted)
            inconsistent_mapping(); // Prepared split keys cannot overlap unaffected nodes.
    }
    ++mapping_generation;
    if (executable && !publish_executable_ranges(*executable))
        inconsistent_mapping();
}
kern_return_t protect_impl(uintptr_t address, uintptr_t size, vm_prot_t protection,
                           bool set_maximum, int image_maximum = -1) {
    uintptr_t start, end;
    if ((protection & ~(VM_PROT_ALL | VM_PROT_COPY)) || size > UINTPTR_MAX - address)
        return KERN_INVALID_ARGUMENT;
    if (!size)
        return KERN_SUCCESS;
    const bool copy = (protection & VM_PROT_COPY) != 0;
    protection &= VM_PROT_ALL;
    if (!interval(address, size, start, end))
        return KERN_INVALID_ARGUMENT;
    try {
        std::lock_guard lock(mappings_mutex);
        if (!covered(mappings, start, end))
            return KERN_NOT_SUPPORTED;
        auto first = std::prev(mappings.upper_bound(start));
        auto last = mappings.lower_bound(end);
        auto original = pieces(start, end);
        if (copy) {
            for (const auto &[at, region] : original) {
                if (!region.object) return KERN_NOT_SUPPORTED;
#ifdef __OHOS__
                if (!region.translated || (region.current & VM_PROT_EXECUTE))
                    return KERN_PROTECTION_FAILURE;
#endif
            }
        }
        Regions next(first, last);
        split(next, start);
        split(next, end);
        // Reuse the independent backing used by mach_vm_remap(copy = TRUE).
        auto snapshot = copy ? snapshot_object(original, start, end - start) : nullptr;
        bool executableChanged = false;
        for (auto it = next.lower_bound(start); it != next.end() && it->first < end; ++it) {
            auto &region = it->second;
            const auto previous = region.current;
            if (snapshot) {
                region.object = snapshot;
                region.offset = it->first - start;
                region.maximum |= VM_PROT_WRITE;
                region.current &= protection;
            }
            if (protection & ~region.maximum)
                return KERN_PROTECTION_FAILURE;
            if (image_maximum >= 0) {
                if ((image_maximum & ~region.maximum) || (protection & ~image_maximum))
                    return KERN_PROTECTION_FAILURE;
                region.maximum = image_maximum;
                region.current = protection;
            } else if (set_maximum) {
                region.maximum = protection;
                region.current &= protection;
            } else
                region.current = protection;
            executableChanged |= !region.translated && ((previous ^ region.current) & VM_PROT_EXECUTE);
        }
        // Availability is still checked even when the native executable union
        // is unchanged. Translated ARM code deliberately stays outside it.
        if (!vm_ranges_available())
            return KERN_FAILURE;
        std::vector<GuestRange> executable;
        if (executableChanged) {
            auto append = [&](auto begin, auto limit) {
                for (auto it = begin; it != limit; ++it) {
                    const auto &[at, region] = *it;
                    if (region.translated || !(region.current & VM_PROT_EXECUTE)) continue;
                    if (!executable.empty() && executable.back().end == at)
                        executable.back().end = region.end;
                    else {
                        if (executable.size() == guest_range_capacity)
                            throw VmFailure{KERN_RESOURCE_SHORTAGE};
                        executable.push_back({at, region.end});
                    }
                }
            };
            append(mappings.begin(), first);
            append(next.begin(), next.end());
            append(last, mappings.end());
        }
        for (auto it = next.lower_bound(start); it != next.end() && it->first < end; ++it) {
            const bool applied = snapshot ? map_piece(it->first, it->second) :
                mprotect(reinterpret_cast<void *>(it->first), it->second.end - it->first,
                         native_protection(it->second)) == 0;
            if (!applied) {
                int error = errno;
                if (snapshot) {
                    restore(original);
                } else {
                    // mprotect can change a prefix before failing.
                    for (const auto &[at, region] : original)
                        if (mprotect(reinterpret_cast<void *>(at), region.end - at, native_protection(region)))
                            inconsistent_mapping();
                }
                return native_error(error);
            }
        }
        commit_interval(first, last, next, executableChanged ? &executable : nullptr);
        return KERN_SUCCESS;
    } catch (const VmFailure &error) {
        return error.code;
    } catch (const std::bad_alloc &) {
        return KERN_RESOURCE_SHORTAGE;
    }
}
kern_return_t remap_impl(task_t task, vm_address_t *address, vm_size_t size, vm_address_t mask,
                             int flags, task_t source_task, vm_address_t source, boolean_t copy,
                             vm_prot_t *current, vm_prot_t *maximum, vm_inherit_t inheritance,
                             size_t page_size) {
    constexpr unsigned supported =
        VM_FLAGS_ANYWHERE | VM_FLAGS_OVERWRITE | VM_FLAGS_RETURN_DATA_ADDR | vm_tag_mask;
    if (task != current_task_port || source_task != current_task_port || !address || !current ||
        !maximum || (unsigned(flags) & ~supported))
        return KERN_INVALID_ARGUMENT;
    *current = *maximum = VM_PROT_NONE;
    bool anywhere = flags & VM_FLAGS_ANYWHERE, overwrite = flags & VM_FLAGS_OVERWRITE;
    if (!size || (anywhere && overwrite) || inheritance < VM_INHERIT_SHARE ||
        inheritance > VM_INHERIT_NONE)
        return KERN_INVALID_ARGUMENT;
    const uintptr_t granule_mask = page_size - 1;
    uintptr_t source_start = source & ~granule_mask;
    uintptr_t offset = flags & VM_FLAGS_RETURN_DATA_ADDR ? source & granule_mask : 0;
    if (size > UINTPTR_MAX - offset - granule_mask)
        return KERN_INVALID_ARGUMENT;
    size = (size + offset + granule_mask) & ~granule_mask;
    if (size > UINTPTR_MAX - source_start)
        return KERN_INVALID_ARGUMENT;
    uintptr_t target_start = anywhere ? 0 : *address & ~granule_mask;
    if (!anywhere && (size > UINTPTR_MAX - target_start || (target_start & mask)))
        return KERN_INVALID_ARGUMENT;
    try {
        std::lock_guard lock(mappings_mutex);
        ensure_guest_arena();
        if (!anywhere && guest_arena == GuestArena::Ready &&
            !inside_guest_arena(target_start, size))
            return KERN_NO_SPACE;
        if (!covered(mappings, source_start, source_start + size) ||
            (overwrite && !covered(mappings, target_start, target_start + size)))
            return KERN_NOT_SUPPORTED;
        TemporaryMap target;
        Pieces original;
        if (!overwrite) {
            reserve(target, target_start, size, anywhere, mask | granule_mask);
            target_start = target.address;
        } else
            original = pieces(target_start, target_start + size);
        auto source_parts = pieces(source_start, source_start + size);
#ifdef __OHOS__
        // Native child VM calls operate on registered guest data pages only.
        for (const auto *parts : {&original, &source_parts})
            for (const auto &[at, region] : *parts)
                if (!region.translated || (region.current & VM_PROT_EXECUTE))
                    return KERN_PROTECTION_FAILURE;
#endif
        for (auto &[at, old] : original)
            if (!old.object) return KERN_NOT_SUPPORTED;
        vm_prot_t current_result = VM_PROT_ALL, maximum_result = VM_PROT_ALL;
        for (const auto &[at, region] : source_parts) {
            (void)at;
            if (!region.object || (inheritance == VM_INHERIT_SHARE && !copy &&
                                   region.object->purgeable_state != VM_PURGABLE_DENY))
                return KERN_NOT_SUPPORTED;
            current_result &= region.current;
            maximum_result &= region.maximum;
        }
        // copy=TRUE creates an independent snapshot. Sharing (copy=FALSE)
        // retains the exact same memory objects, including later writes.
        auto snapshot = copy ? snapshot_object(source_parts, source_start, size) : nullptr;
        Regions next = mappings;
        erase_range(next, target_start, target_start + size);
        Pieces replacements;
        for (const auto &[at, source_region] : source_parts) {
            uintptr_t relative = at - source_start, destination = target_start + relative;
            Region replacement = source_region;
            replacement.end = destination + source_region.end - at;
            replacement.inheritance = inheritance;
            if (copy) {
                replacement.object = snapshot;
                replacement.offset = relative;
            }
            next.emplace(destination, replacement);
            replacements.emplace_back(destination, std::move(replacement));
        }
        auto executable = executable_ranges(next);
        for (const auto &[at, region] : replacements) {
            if (!map_piece(at, region)) {
                int error = errno;
                if (overwrite)
                    restore(original);
                return native_error(error); // A new reservation is removed by its guard.
            }
        }
        target.retained = true;
        commit(next, executable);
        *address = target_start + offset;
        *current = current_result;
        *maximum = maximum_result;
        return KERN_SUCCESS;
    } catch (const VmFailure &error) {
        return error.code;
    } catch (const std::bad_alloc &) {
        return KERN_RESOURCE_SHORTAGE;
    }
}
struct NativeRegion {
    uintptr_t start, end, offset;
    vm_prot_t protection = 0, maximum = 0;
    bool shared = false, file = false;
    uint64_t id = 0, rss = 0, swap = 0, dirty = 0, lazy = 0, locked = 0, anonymous = 0;
};
struct MapSnapshot {
    using Events = std::vector<std::pair<uintptr_t, int>>;
    std::vector<NativeRegion> regions;
    std::map<const Object *, Events> aliases;
    uint64_t generation = 0;
    uintptr_t next = 0;
    std::chrono::steady_clock::time_point captured;
};
bool load_snapshot(MapSnapshot &snapshot) {
    // smaps supplies the real stack, heap and file VMAs as well as resident/dirty page totals.
    std::unique_ptr<FILE, decltype(&fclose)> file(fopen("/proc/self/smaps", "re"), &fclose);
    if (!file) return false;
    snapshot.regions.clear();
    char line[4096];
    NativeRegion *region = nullptr;
    while (fgets(line, sizeof(line), file.get())) {
        unsigned long start, end, offset, inode;
        unsigned major, minor;
        char mode[5];
        if (std::isxdigit(static_cast<unsigned char>(line[0])) &&
            sscanf(line, "%lx-%lx %4s %lx %x:%x %lu", &start, &end, mode, &offset, &major, &minor, &inode) == 7) {
            // The legacy Linux vsyscall mapping lies outside the userspace task map.
            if (start > INTPTR_MAX) { region = nullptr; continue; }
            snapshot.regions.push_back({start, end, offset});
            region = &snapshot.regions.back();
            region->protection = (mode[0] == 'r' ? VM_PROT_READ : 0) |
                (mode[1] == 'w' ? VM_PROT_WRITE : 0) | (mode[2] == 'x' ? VM_PROT_EXECUTE : 0);
            region->maximum = region->protection;
            region->shared = mode[3] == 's';
            region->file = inode && !strstr(line, "/dev/zero (deleted)");
            region->id = inode ? (inode ^ (uint64_t(major) << 40) ^ (uint64_t(minor) << 24)) :
                (uint64_t(start >> 12) | (uint64_t(1) << 60));
            continue;
        }
        if (!region) continue;
        if (!strncmp(line, "VmFlags:", 8)) {
            if (strstr(line, " mr ")) region->maximum |= VM_PROT_READ;
            if (strstr(line, " mw ")) region->maximum |= VM_PROT_WRITE;
            if (strstr(line, " me ")) region->maximum |= VM_PROT_EXECUTE;
            continue;
        }
        auto *colon = strchr(line, ':');
        if (!colon) continue;
        *colon = 0;
        uint64_t *counter = nullptr;
        if (!strcmp(line, "Rss")) counter = &region->rss;
        else if (!strcmp(line, "Swap")) counter = &region->swap;
        else if (!strcmp(line, "Private_Dirty") || !strcmp(line, "Shared_Dirty")) counter = &region->dirty;
        else if (!strcmp(line, "LazyFree")) counter = &region->lazy;
        else if (!strcmp(line, "Locked")) counter = &region->locked;
        else if (!strcmp(line, "Anonymous")) counter = &region->anonymous;
        if (counter) *counter += strtoull(colon + 1, nullptr, 10) / ((page_mask + 1) / 1024);
    }
    if (ferror(file.get()) || snapshot.regions.empty()) return false;
    snapshot.aliases.clear();
    // Count overlapping views of each Mach object at its byte offsets. Adjacent protection splits
    // are parts of the same view. A real vm_remap alias overlaps the original object interval.
    for (const auto &[at, record] : mappings) {
        if (!record.object) continue;
        auto &events = snapshot.aliases[record.object.get()];
        events.emplace_back(record.offset, 1);
        events.emplace_back(record.offset + record.end - at, -1);
    }
    for (auto &[object, events] : snapshot.aliases) {
        std::sort(events.begin(), events.end());
        int active = 0;
        for (auto &[at, delta] : events) { active += delta; delta = active; }
    }
    snapshot.generation = mapping_generation;
    snapshot.captured = std::chrono::steady_clock::now();
    return true;
}
unsigned resident_pages(uintptr_t at, uintptr_t end) {
    unsigned char state[1024];
    unsigned total = 0;
    while (at < end) {
        size_t pages = std::min<uintptr_t>((end - at) / (page_mask + 1), sizeof(state));
        if (mincore(reinterpret_cast<void *>(at), pages * (page_mask + 1), state) != 0) break;
        for (size_t i = 0; i < pages; ++i) total += state[i] & 1;
        at += pages * (page_mask + 1);
    }
    return total;
}
kern_return_t empty_purgeable(Object &object) {
    // Removing pages from the shared backing discards their contents across aliases.
    if (madvise(reinterpret_cast<void *>(object.anchor), object.size, MADV_REMOVE))
        return native_error(errno);
    object.purgeable_state = VM_PURGABLE_EMPTY;
    ++mapping_generation;
    return KERN_SUCCESS;
}
kern_return_t region_recurse(task_t task, mach_vm_address_t *address, mach_vm_size_t *length, natural_t *depth,
                             vm_region_recurse_info_t out, mach_msg_type_number_t *count,
                             bool collect_pages = true) {
    if (task != current_task_port) return KERN_INVALID_TASK;
    if (!address || !length || !depth || !out || !count) return KERN_INVALID_ARGUMENT;
    if (*count < VM_REGION_SUBMAP_SHORT_INFO_COUNT_64) return KERN_INVALID_ARGUMENT;
    try {
        thread_local MapSnapshot snapshot;
        std::lock_guard lock(mappings_mutex);
        if (snapshot.regions.empty() || snapshot.generation != mapping_generation || snapshot.next != *address ||
            std::chrono::steady_clock::now() - snapshot.captured > std::chrono::milliseconds(250))
            if (!load_snapshot(snapshot)) return KERN_FAILURE;
        auto native = std::lower_bound(snapshot.regions.begin(), snapshot.regions.end(), *address,
            [](const NativeRegion &r, uint64_t at) { return r.end <= at; });
        if (native == snapshot.regions.end()) return KERN_INVALID_ADDRESS;
        uintptr_t start = native->start, end = native->end, query = std::max<uint64_t>(start, *address);
        vm_region_submap_info_data_64_t info{};
        info.protection = native->protection; info.max_protection = native->maximum;
        info.inheritance = native->shared ? VM_INHERIT_SHARE : VM_INHERIT_DEFAULT;
        info.ref_count = 1; info.external_pager = native->file;
        info.share_mode = native->shared ? SM_SHARED : native->file ? SM_COW : SM_PRIVATE;
        info.object_id_full = native->id;
        auto after = mappings.upper_bound(query);
        if (after != mappings.end()) end = std::min(end, after->first);
        if (after != mappings.begin()) {
            auto record = std::prev(after);
            auto &r = record->second;
            if (r.end > query) {
                start = std::max(start, record->first); end = std::min(end, r.end);
                info.protection = r.current; info.max_protection &= r.maximum;
                info.inheritance = r.inheritance; info.user_tag = r.tag;
                info.offset = r.offset + start - record->first;
                if (r.object) {
                    info.object_id_full = r.object->id;
                    auto &events = snapshot.aliases.at(r.object.get());
                    auto next = std::upper_bound(events.begin(), events.end(), info.offset,
                        [](uintptr_t offset, const auto &event) { return offset < event.first; });
                    info.ref_count = std::prev(next)->second;
                    info.share_mode = info.ref_count > 1 ? SM_SHARED : SM_PRIVATE;
                    info.external_pager = 0;
                }
            } else { start = std::max(start, r.end); info.offset = native->offset + start - native->start; }
        } else info.offset = native->offset + start - native->start;
        info.object_id = static_cast<uint32_t>(info.object_id_full ^ (info.object_id_full >> 32));
        if (collect_pages && *count >= VM_REGION_SUBMAP_INFO_V0_COUNT_64) {
            if (start == native->start && end == native->end) {
                info.pages_resident = native->rss; info.pages_swapped_out = native->swap;
                info.pages_dirtied = native->dirty; info.pages_reusable = native->lazy;
                if (native->file && !native->shared) info.pages_shared_now_private = native->anonymous;
            } else {
                info.pages_resident = resident_pages(start, end);
                if (native->dirty == native->rss) info.pages_dirtied = info.pages_resident;
            }
        }
        info.user_wired_count = native->locked != 0;
        if (*count < VM_REGION_SUBMAP_INFO_V0_COUNT_64) {
            vm_region_submap_short_info_data_64_t sh{info.protection, info.max_protection, info.inheritance,
                info.offset, info.user_tag, info.ref_count, info.shadow_depth, info.external_pager, info.share_mode,
                info.is_submap, info.behavior, info.object_id, info.user_wired_count, info.flags};
            memcpy(out, &sh, sizeof(sh)); *count = VM_REGION_SUBMAP_SHORT_INFO_COUNT_64;
        } else {
            unsigned words = *count >= VM_REGION_SUBMAP_INFO_COUNT_64 ? VM_REGION_SUBMAP_INFO_COUNT_64 :
                *count >= VM_REGION_SUBMAP_INFO_V1_COUNT_64 ? VM_REGION_SUBMAP_INFO_V1_COUNT_64 : VM_REGION_SUBMAP_INFO_V0_COUNT_64;
            memcpy(out, &info, words * sizeof(natural_t)); *count = words;
        }
        *address = start; *length = end - start; *depth = 0; snapshot.next = end;
        return KERN_SUCCESS;
    } catch (const std::bad_alloc &) { return KERN_RESOURCE_SHORTAGE; }
}
kern_return_t region(task_t task, mach_vm_address_t *address, mach_vm_size_t *length,
                     vm_region_flavor_t flavor, vm_region_info_t out, mach_msg_type_number_t *count,
                     mach_port_t *object_name) {
    if (!address || !length || !out || !count || !object_name) return KERN_INVALID_ARGUMENT;
    const bool basic = flavor == VM_REGION_BASIC_INFO_64 || flavor == VM_REGION_BASIC_INFO;
    if (!basic && flavor != VM_REGION_EXTENDED_INFO) return KERN_INVALID_ARGUMENT;
    auto needed = basic ? VM_REGION_BASIC_INFO_COUNT_64 : VM_REGION_EXTENDED_INFO_COUNT;
    if (*count < needed) return KERN_INVALID_ARGUMENT;
    vm_region_submap_info_data_64_t info{};
    mach_msg_type_number_t words = VM_REGION_SUBMAP_INFO_COUNT_64;
    natural_t depth = 0;
    kern_return_t result = region_recurse(task, address, length, &depth,
                                          reinterpret_cast<vm_region_recurse_info_t>(&info), &words, !basic);
    if (result) return result;
    if (basic) {
        const boolean_t shared = info.share_mode == SM_SHARED || info.share_mode == SM_TRUESHARED ||
            info.share_mode == SM_SHARED_ALIASED;
        vm_region_basic_info_data_64_t value{};
        value.protection = info.protection;
        value.max_protection = info.max_protection;
        value.inheritance = info.inheritance;
        value.shared = shared;
        value.reserved = info.is_submap;
        value.offset = info.offset;
        value.behavior = info.behavior;
        value.user_wired_count = info.user_wired_count;
        memcpy(out, &value, sizeof(value));
    } else {
        vm_region_extended_info_data_t value{info.protection, info.user_tag, info.pages_resident,
            info.pages_shared_now_private, info.pages_swapped_out, info.pages_dirtied, info.ref_count,
            info.shadow_depth, info.external_pager, info.share_mode, info.pages_reusable};
        memcpy(out, &value, sizeof(value));
    }
    *count = needed;
    *object_name = MACH_PORT_NULL;
    return KERN_SUCCESS;
}
} // namespace
bool prepare_guest_arena(uintptr_t *base, uintptr_t *size) {
    return reserve_guest_arena(base, size);
}
struct VMForkState {
    Regions child_mappings;
    std::vector<GuestRange> executable;
};
// The destination is new zero-filled shared memory. SEEK_DATA/HOLE on tmpfs
// reflects file-backed pages from every alias, including swap entries. No
// resident-page test can establish that a nonresident page contains zeros.
static void fork_copy_object(Object &destination, const Object &source) {
    auto *to = reinterpret_cast<char *>(destination.anchor);
    auto *from = reinterpret_cast<const char *>(source.anchor);
    uintptr_t offset = 0;
    if (source.extent_fd >= 0) {
        // Pin the open file description for this scan, including when guest
        // descriptor actions have previously closed or replaced its number.
        int fd = fcntl(source.extent_fd, F_DUPFD_CLOEXEC, FD_SETSIZE);
        if (source.matches_extent_fd(fd)) {
            while (offset < source.size) {
                off_t data = lseek(fd, off_t(offset), SEEK_DATA);
                if (data < 0 && errno == ENXIO) { offset = source.size; break; }
                if (data < off_t(offset) || uint64_t(data) >= source.size) break;
                off_t hole = lseek(fd, data, SEEK_HOLE);
                if (hole <= data || uint64_t(hole) > source.size) break;
                std::memcpy(to + data, from + data, size_t(hole - data));
                offset = uintptr_t(hole);
            }
        }
        if (fd >= 0) close(fd);
    }
    // A kernel without extent enumeration, descriptor exhaustion, or an
    // unexpected seek result falls back for the entire unprocessed suffix.
    if (offset < source.size) std::memcpy(to + offset, from + offset, source.size - offset);
}
int vm_fork_prepare(VMForkState *&out) {
    mappings_mutex.lock();
    try {
        auto state = std::make_unique<VMForkState>();
        std::map<const Object *, std::shared_ptr<Object>> copies;
        for (const auto &[start, region] : mappings) {
            if (region.inheritance == VM_INHERIT_NONE)
                continue;
            auto &copy = state->child_mappings.emplace(start, region).first->second;
            if (!region.object || region.inheritance != VM_INHERIT_COPY)
                continue;
            auto &replacement = copies[region.object.get()];
            if (!replacement) {
                replacement = make_object(region.object->size);
                replacement->purgeable_state = region.object->purgeable_state;
                replacement->purgeable_heap = region.object->purgeable_heap;
                replacement->purge_on_volatile = region.object->purge_on_volatile;
                fork_copy_object(*replacement, *region.object);
            }
            copy.object = replacement;
        }
        state->executable = executable_ranges(state->child_mappings);
        out = state.release();
        return 0;
    } catch (const VmFailure &failure) {
        mappings_mutex.unlock();
        return failure.code == KERN_NO_SPACE ? ENOMEM : EAGAIN;
    } catch (const std::bad_alloc &) {
        mappings_mutex.unlock();
        return ENOMEM;
    }
}
void vm_fork_finish(VMForkState *prepared, bool child) {
    std::unique_ptr<VMForkState> state(prepared);
    if (!child) {
        state.reset();
        mappings_mutex.unlock();
        return;
    }

    // Backings are shared to support Mach aliases within a process. Replace
    // COPY views in the child, preserving aliases of each copied object.
    for (const auto &[start, region] : mappings) {
        if (region.inheritance == VM_INHERIT_NONE) {
            if (inside_guest_arena(start, region.end - start)) {
                if (cover_guest_arena(start, region.end - start))
                    inconsistent_mapping();
            } else if (munmap(reinterpret_cast<void *>(start), region.end - start))
                inconsistent_mapping();
        } else if (region.object && region.inheritance == VM_INHERIT_COPY) {
            if (!map_piece(start, state->child_mappings.at(start)))
                inconsistent_mapping();
        }
    }
    new (&mappings_mutex) std::mutex;
    commit(state->child_mappings, state->executable);
}
bool readonly_guest_vm(uintptr_t start, size_t length) {
    if (length > UINTPTR_MAX - start)
        return false;
    const uintptr_t end = start + length;
    std::lock_guard lock(mappings_mutex);
    auto it = mappings.upper_bound(start);
    if (it == mappings.begin())
        return false;
    --it;
    do {
        if (it == mappings.end() || it->first > start || it->second.end <= start ||
            (it->second.current & (VM_PROT_READ | VM_PROT_WRITE)) != VM_PROT_READ)
            return false;
        start = it->second.end;
        ++it;
    } while (start < end);
    return true;
}
bool guest_executable_matches(uintptr_t start, size_t length, std::span<const uint8_t> file) {
    if (!length || length > UINTPTR_MAX - start || file.size() > length)
        return false;
    const uintptr_t begin = start, end = start + length;
    std::lock_guard lock(mappings_mutex);
    auto it = mappings.upper_bound(start);
    if (it == mappings.begin()) return false;
    --it;
    while (start < end) {
        if (it == mappings.end() || it->first > start || it->second.end <= start ||
            !it->second.loader_owned || it->second.current != (VM_PROT_READ | VM_PROT_EXECUTE))
            return false;
        start = it->second.end;
        ++it;
    }
    const auto *mapped = reinterpret_cast<const uint8_t *>(begin);
    if (!file.empty() && std::memcmp(mapped, file.data(), file.size())) return false;
    return std::all_of(mapped + file.size(), mapped + length, [](uint8_t value) { return !value; });
}
bool translated_vm_region(uintptr_t address, uintptr_t &start, uintptr_t &end, unsigned &access) {
    std::lock_guard lock(mappings_mutex);
    auto it = mappings.upper_bound(address);
    if (it == mappings.begin())
        return false;
    --it;
    if (!it->second.translated || address >= it->second.end)
        return false;
    start = it->first;
    end = it->second.end;
    access = it->second.current;
    return true;
}
bool translated_vm_range(uintptr_t address, size_t size, unsigned required,
                         uintptr_t &start, uintptr_t &end, unsigned &access) {
    if (size > UINTPTR_MAX - address) return false;
    const uintptr_t limit = address + size;
    std::lock_guard lock(mappings_mutex);
    auto it = mappings.upper_bound(address);
    if (it == mappings.begin()) return false;
    --it;
    if (address >= it->second.end || !it->second.translated ||
        (it->second.current & required) != required)
        return false;

    const uintptr_t first = it->first;
    uintptr_t last = it->second.end;
    unsigned shared = it->second.current;
    while (last < limit) {
        ++it;
        if (it == mappings.end() || it->first != last || !it->second.translated ||
            (it->second.current & required) != required)
            return false;
        last = it->second.end;
        shared &= it->second.current;
    }
    start = first;
    end = last;
    access = shared;
    return true;
}
bool next_translated_vm_region(uintptr_t address, uintptr_t &start, uintptr_t &end) {
    std::lock_guard lock(mappings_mutex);
    auto next = mappings.upper_bound(address);
    if (next != mappings.begin() && std::prev(next)->second.end > address) --next;
    while (next != mappings.end() && !next->second.translated) ++next;
    if (next == mappings.end()) return false;
    start = next->first;
    end = next->second.end;
    return true;
}
kern_return_t remap_guest_vm(task_t task, vm_address_t *address, vm_size_t size, vm_address_t mask,
                             int flags, task_t source_task, vm_address_t source, boolean_t copy,
                             vm_prot_t *current, vm_prot_t *maximum, vm_inherit_t inheritance,
                             size_t page_size) {
    return remap_impl(task, address, size, mask, flags, source_task, source, copy, current, maximum,
                      inheritance, page_size);
}
kern_return_t make_memory_entry(task_t task, uint64_t *size, uint64_t offset, vm_prot_t options,
                                mach_port_t *handle, mach_port_t parent, size_t page_size) {
    if (task != current_task_port) return KERN_INVALID_TASK;
    if (!size || !handle || !*size) return KERN_INVALID_ARGUMENT;
    const auto mask = page_size - 1;
    if ((offset & mask) || *size > UINTPTR_MAX-mask) return KERN_INVALID_ARGUMENT;
    uintptr_t length = (*size + mask) & ~mask;
    constexpr vm_prot_t supported = VM_PROT_ALL | VM_PROT_IS_MASK | MAP_MEM_NAMED_CREATE | MAP_MEM_VM_COPY;
    if (options & ~supported) return KERN_NOT_SUPPORTED;
    vm_prot_t access = options & VM_PROT_ALL;
    try {
        auto entry = std::make_shared<MemoryEntry>();
        if (options & MAP_MEM_NAMED_CREATE) {
            if (parent || offset || (options & MAP_MEM_VM_COPY)) return KERN_INVALID_ARGUMENT;
            std::lock_guard lock(mappings_mutex);
            entry->object = make_object(length);
        } else if (parent) {
            auto original = std::static_pointer_cast<MemoryEntry>(ipc_owner(parent, &memoryEntryDomain));
            if (!original) return KERN_INVALID_RIGHT;
            if (offset > original->size || length > original->size - offset) return KERN_INVALID_ARGUMENT;
            if (options & VM_PROT_IS_MASK) access &= original->access;
            if (access & ~original->access) return KERN_PROTECTION_FAILURE;
            if (options & MAP_MEM_VM_COPY) return KERN_NOT_SUPPORTED;
            entry->object = original->object;
            entry->offset = original->offset + offset;
        } else {
            if (offset > UINTPTR_MAX - length) return KERN_INVALID_ARGUMENT;
            std::lock_guard lock(mappings_mutex);
            auto source = pieces(offset, offset + length);
            if (source.empty() || source.front().first != offset) return KERN_INVALID_ADDRESS;
            uintptr_t next = offset;
            const auto &first = source.front().second;
            entry->offset = first.offset;
            for (const auto &[at, part] : source) {
                if (at != next || !part.object) return KERN_INVALID_ADDRESS;
                if (part.translated != (page_size != page_mask+1)) return KERN_INVALID_ADDRESS;
                if (options & VM_PROT_IS_MASK) access &= part.current;
                if (access & ~part.current) return KERN_PROTECTION_FAILURE;
                if (!(options & MAP_MEM_VM_COPY) &&
                    (part.object != first.object || part.offset != first.offset + (at-offset)))
                    break;
                next = part.end;
            }
            if (options & MAP_MEM_VM_COPY) {
                if (next != offset + length) return KERN_INVALID_ADDRESS;
                entry->object = snapshot_object(source, offset, length);
                entry->offset = 0;
            } else {
                length = next-offset;
                entry->object = first.object;
            }
        }
        entry->size = length;
        entry->access = access;
        auto port = ipc_reference(&memoryEntryDomain, std::move(entry), IPC_OTYPE_NAMED_ENTRY);
        if (!port) return KERN_RESOURCE_SHORTAGE;
        *handle = port;
        *size = length;
        return KERN_SUCCESS;
    } catch (const VmFailure &failure) {
        return failure.code;
    } catch (const std::bad_alloc &) {
        return KERN_RESOURCE_SHORTAGE;
    }
}
kern_return_t map_memory_entry(task_t task, uintptr_t *address, uintptr_t size, uintptr_t mask,
                               int flags, mach_port_t handle, uint64_t offset, boolean_t copy,
                               vm_prot_t current, vm_prot_t maximum, vm_inherit_t inheritance,
                               size_t page_size) {
    if (task != current_task_port) return KERN_INVALID_TASK;
    const auto page = page_size - 1;
    if (!address || !size || size > UINTPTR_MAX-page || (offset & page) ||
        (mask & (mask+1)) || (current & ~VM_PROT_ALL) || (maximum & ~VM_PROT_ALL) ||
        inheritance < VM_INHERIT_SHARE || inheritance > VM_INHERIT_NONE)
        return KERN_INVALID_ARGUMENT;
    if (current & ~maximum) return KERN_PROTECTION_FAILURE;
    if (page_size != page_mask+1 && (current & (VM_PROT_WRITE|VM_PROT_EXECUTE)) ==
                                    (VM_PROT_WRITE|VM_PROT_EXECUTE)) return KERN_PROTECTION_FAILURE;
    size = (size+page) & ~page;
    bool anywhere = flags & VM_FLAGS_ANYWHERE;
    uintptr_t target = anywhere ? 0 : (*address & ~page);
    if (target & mask) return KERN_INVALID_ARGUMENT;
    auto entry = std::static_pointer_cast<MemoryEntry>(ipc_owner(handle, &memoryEntryDomain));
    if (handle) {
        if (!entry) return KERN_INVALID_RIGHT;
        if (flags & VM_FLAGS_PURGABLE) return KERN_INVALID_ARGUMENT;
        // The named entry is the authority for both shared and copied
        // mappings. Mach uses INVALID_RIGHT for permissions absent on it.
        if (maximum & ~entry->access) return KERN_INVALID_RIGHT;
        if (offset > entry->size || size > entry->size - offset) return KERN_INVALID_ARGUMENT;
        if (copy && !(entry->access & VM_PROT_READ)) return KERN_PROTECTION_FAILURE;
    } else if (offset) {
        return KERN_INVALID_ARGUMENT;
    }
    auto result = allocate_impl(&target, size, flags, current, false, mask | page, false,
                                page_size != page_mask+1, entry.get(), offset, copy, maximum, inheritance);
    if (result == KERN_SUCCESS) *address = target;
    return result;
}
kern_return_t allocate_guest_vm(task_t task, vm_address_t *address, vm_size_t size, int flags) {
    if (task != current_task_port)
        return KERN_INVALID_ARGUMENT;
    return allocate_impl(address, size, flags, VM_PROT_DEFAULT);
}
kern_return_t allocate_translated_vm(task_t task, vm_address_t *address, vm_size_t size, int flags) {
    if (task != current_task_port)
        return KERN_INVALID_TASK;
    if (!address || size > UINT64_MAX - 16383)
        return KERN_INVALID_ARGUMENT;
    if (!(flags & VM_FLAGS_ANYWHERE) && size) {
        const auto offset = *address & 16383;
        if (size > UINT64_MAX - offset - 16383)
            return KERN_INVALID_ARGUMENT;
        size += offset;
        vm_address_t aligned = *address & ~vm_address_t{16383};
        auto result = allocate_impl(&aligned, (size + 16383) & ~vm_size_t{16383}, flags,
                                    VM_PROT_DEFAULT, false, 16383, false, true);
        if (!result) *address = aligned;
        return result;
    }
    size = (size + 16383) & ~vm_size_t{16383};
    return allocate_impl(address, size, flags, VM_PROT_DEFAULT, false, 16383, false, true);
}
kern_return_t allocate_purgeable_heap(vm_address_t *address, vm_size_t size, size_t alignment, bool arm64) {
    constexpr size_t arm64_page_size = 16384;
    if (arm64) alignment = std::max(alignment, arm64_page_size);
    return allocate_impl(address, size, VM_FLAGS_ANYWHERE | VM_FLAGS_PURGABLE,
                         VM_PROT_DEFAULT, false, alignment ? alignment - 1 : 0, true, arm64);
}
size_t purge_volatile_mappings(bool heap_only, size_t goal) {
    std::lock_guard lock(mappings_mutex);
    size_t released = 0;
    for (auto &[_, region] : mappings) {
        auto &object = region.object;
        if (!object || object->purgeable_state != VM_PURGABLE_VOLATILE ||
            (heap_only && !object->purgeable_heap))
            continue;
        size_t bytes = heap_only ? resident_pages(object->anchor, object->anchor + object->size) *
                                   (page_mask + 1) : 0;
        if (!empty_purgeable(*object)) released += bytes;
        if (goal && released >= goal) break;
    }
    return released;
}
kern_return_t control_guest_purgeable(task_t task, mach_vm_address_t address, vm_purgable_t control,
                                       int *state) {
    if (task != current_task_port) return KERN_INVALID_ARGUMENT;
    if (control == VM_PURGABLE_PURGE_ALL) {
        purge_volatile_mappings(false, 0);
        return KERN_SUCCESS;
    }
    if (!state || (control != VM_PURGABLE_SET_STATE && control != VM_PURGABLE_GET_STATE))
        return KERN_INVALID_ARGUMENT;
    std::lock_guard lock(mappings_mutex);
    auto after = mappings.upper_bound(address);
    if (after == mappings.begin() || std::prev(after)->second.end <= address)
        return KERN_INVALID_ADDRESS;
    const auto &region = std::prev(after)->second;
    auto &object = region.object;
    if (!object || object->purgeable_state == VM_PURGABLE_DENY) return KERN_INVALID_ARGUMENT;
    const int old_state = object->purgeable_state;
    if (control == VM_PURGABLE_SET_STATE) {
        if (!(region.current & VM_PROT_WRITE)) return KERN_PROTECTION_FAILURE;
        constexpr int allowed = VM_PURGABLE_STATE_MASK | (1 << 4) | VM_PURGABLE_ORDERING_OBSOLETE |
            VM_PURGABLE_BEHAVIOR_LIFO | VM_VOLATILE_GROUP_MASK | VM_PURGABLE_DEBUG_EMPTY |
            VM_PURGABLE_DEBUG_FAULT | VM_PURGABLE_NO_AGING;
        int next = *state & VM_PURGABLE_STATE_MASK;
        if ((*state & ~allowed) || next == VM_PURGABLE_DENY) return KERN_INVALID_ARGUMENT;
        if (*state & VM_PURGABLE_DEBUG_FAULT) return KERN_NOT_SUPPORTED;
        const bool debug_empty = object->purge_on_volatile || (*state & VM_PURGABLE_DEBUG_EMPTY);
        if (next == VM_PURGABLE_VOLATILE && (old_state == VM_PURGABLE_EMPTY || debug_empty))
            next = VM_PURGABLE_EMPTY;
        if (next == VM_PURGABLE_EMPTY) {
            if (auto result = empty_purgeable(*object)) return result;
        } else {
            object->purgeable_state = next;
        }
        object->purge_on_volatile = debug_empty;
    }
    *state = old_state;
    return KERN_SUCCESS;
}
kern_return_t allocate_image_vm(vm_address_t *address, vm_size_t size, size_t alignment, bool translated) {
    return allocate_impl(address, size, VM_FLAGS_ANYWHERE, VM_PROT_NONE, true, alignment - 1,
                         false, translated);
}
kern_return_t protect_image_vm(vm_address_t address, vm_size_t size, vm_prot_t current,
                               vm_prot_t maximum) {
    if (maximum & ~VM_PROT_ALL)
        return KERN_INVALID_ARGUMENT;
    return protect_impl(address, size, current, false, maximum);
}
kern_return_t protect_guest_vm(task_t task, vm_address_t address, vm_size_t size, boolean_t maximum,
                               vm_prot_t protection) {
    if (task != current_task_port)
        return KERN_INVALID_ARGUMENT;
    return protect_impl(address, size, protection, maximum != 0);
}
static kern_return_t deallocate_locked(uintptr_t start, uintptr_t end) {
    if (start >= end) return KERN_INVALID_ARGUMENT;
    ensure_guest_arena();
    if (!covered(mappings, start, end)) return KERN_NOT_SUPPORTED;
    if (!vm_ranges_available()) return KERN_FAILURE;
    auto first = std::prev(mappings.upper_bound(start));
    auto last = mappings.lower_bound(end);
    const bool changesExecutable = std::any_of(first, last, [](const auto &entry) {
        const auto &region = entry.second;
        return !region.translated && (region.current & VM_PROT_EXECUTE);
    });
    Regions next;
    std::vector<GuestRange> executable;
    if (changesExecutable) {
        next = mappings;
        erase_range(next, start, end);
        executable = executable_ranges(next);
    } else {
        // Allocate the surviving fragments before changing any native mappings.
        if (first->first < start) {
            Region left = first->second;
            left.end = start;
            next.emplace(first->first, std::move(left));
        }
        const auto right = std::prev(last);
        if (right->second.end > end) {
            Region remainder = right->second;
            remainder.offset += end - right->first;
            next.emplace(end, std::move(remainder));
        }
    }
    if (guest_arena == GuestArena::Ready && inside_guest_arena(start, end - start)) {
        if (cover_guest_arena(start, end - start)) return native_error(errno);
    } else if (munmap(reinterpret_cast<void *>(start), end - start)) {
        return native_error(errno);
    }
    if (changesExecutable) commit(next, executable);
    else commit_interval(first, last, next, nullptr);
    return KERN_SUCCESS;
}
kern_return_t deallocate_guest_vm(task_t task, vm_address_t address, vm_size_t size) {
    if (task != current_task_port || size > UINTPTR_MAX - address)
        return KERN_INVALID_ARGUMENT;
    if (!size)
        return KERN_SUCCESS;
    uintptr_t start, end;
    if (!interval(address, size, start, end))
        return KERN_INVALID_ARGUMENT;
    try {
        std::lock_guard lock(mappings_mutex);
        return deallocate_locked(start, end);
    } catch (const VmFailure &error) {
        return error.code;
    } catch (const std::bad_alloc &) {
        return KERN_RESOURCE_SHORTAGE;
    }
}
struct IpcVmDiscard {
    uintptr_t start, end;
    Pieces source;
};
std::shared_ptr<const IpcVmDiscard> prepare_ipc_vm_discard(uintptr_t start, uintptr_t end) {
    std::lock_guard lock(mappings_mutex);
    if (!covered(mappings, start, end, false)) return {};
    return std::make_shared<IpcVmDiscard>(IpcVmDiscard{start, end, pieces(start, end)});
}
bool discard_ipc_vm_source(const IpcVmDiscard &discard) {
    try {
        std::lock_guard lock(mappings_mutex);
        auto current = pieces(discard.start, discard.end);
        if (current.size() != discard.source.size()) return false;
        for (size_t i = 0; i < current.size(); ++i) {
            const auto &[at, region] = current[i];
            const auto &[before, old] = discard.source[i];
            if (at != before || region.end != old.end || region.offset != old.offset ||
                region.object != old.object || region.posix_allocation != old.posix_allocation)
                return false;
        }
        return deallocate_locked(discard.start, discard.end) == KERN_SUCCESS;
    } catch (const VmFailure &) { return false; }
      catch (const std::bad_alloc &) { return false; }
}
static int posix_advise(void *address, size_t size, int advice) {
    int native = -1;
    switch (advice) {
    case 0: native = MADV_NORMAL; break;
    case 1: native = MADV_RANDOM; break;
    case 2: native = MADV_SEQUENTIAL; break;
    case 3: native = MADV_WILLNEED; break;
    case 4: native = MADV_DONTNEED; break;
    case 5: native = MADV_FREE; break;
    default:
        guest_errno = darwin_errno(EINVAL);
        return -1;
    }
    if (::madvise(address, size, native)) {
        guest_errno = darwin_errno(errno);
        return -1;
    }
    return 0;
}
static int posix_sync(void *address, size_t size, int flags) {
    constexpr int async = 0x01, invalidate = 0x02, sync = 0x10;
    if (!size || (reinterpret_cast<uintptr_t>(address) & page_mask) ||
        (flags & ~(async | invalidate | sync)) || ((flags & async) && (flags & sync))) {
        guest_errno = darwin_errno(EINVAL);
        return -1;
    }
    int native = (flags & async ? MS_ASYNC : MS_SYNC) | (flags & invalidate ? MS_INVALIDATE : 0);
    if (!::msync(address, size, native)) return 0;
    guest_errno = darwin_errno(errno);
    return -1;
}
static int posix_lock(const void *address, size_t size, int lock) {
    int result = lock ? ::mlock(address, size) : ::munlock(address, size);
    if (result < 0)
        guest_errno = darwin_errno(errno);
    return result;
}

int guest_memory_residency(uintptr_t address, size_t size, char *output, size_t guestPage) {
    auto fail = [](int error) {
        guest_errno = darwin_errno(error);
        return -1;
    };
    if (!size) return 0;
    if (!output) return fail(EFAULT);
    const size_t nativePage = ::getpagesize();
    if (!nativePage || guestPage < nativePage || guestPage % nativePage ||
        address % guestPage || size % guestPage || size > UINTPTR_MAX - address ||
        address + size > (uintptr_t{1} << 47))
        return fail(EINVAL);

    unsigned char pages[256];
    char residency[sizeof(pages)];
    const size_t subpages = guestPage / nativePage;
    if (subpages > sizeof(pages)) return fail(EINVAL);
    while (size) {
        const size_t count = std::min(size / guestPage, sizeof(pages) / subpages);
        if (::mincore(reinterpret_cast<void *>(address), count * guestPage, pages) == 0) {
            for (size_t page = 0; page < count; ++page) {
                const auto first = pages + page * subpages;
                residency[page] = std::all_of(first, first + subpages, [](auto state) { return state & 1; });
            }
        } else {
            if (errno != ENOMEM) return fail(errno);
            // Darwin reports zero for unmapped pages. Retry individual guest
            // pages where Linux rejected a batch containing a hole.
            for (size_t page = 0; page < count; ++page) {
                auto *start = reinterpret_cast<void *>(address + page * guestPage);
                const int result = ::mincore(start, guestPage, pages);
                if (result && errno != ENOMEM) return fail(errno);
                residency[page] = !result && std::all_of(pages, pages + subpages, [](auto state) { return state & 1; });
            }
        }
        iovec source{residency, count}, destination{output, count};
        ssize_t written;
        do {
            written = ::process_vm_writev(::getpid(), &source, 1, &destination, 1, 0);
        } while (written < 0 && errno == EINTR);
        if (written != static_cast<ssize_t>(count)) return fail(EFAULT);
        address += count * guestPage;
        size -= count * guestPage;
        output += count;
    }
    return 0;
}
static void *posix_map_impl(void *hint, size_t size, int prot, int flags, int fd, int64_t offset, bool translated) {
    constexpr int shared = 1, private_map = 2, fixed = 0x10, anonymous = 0x1000;
    auto fail = [](int error) { guest_errno = darwin_errno(error); return MAP_FAILED; };
    const uintptr_t alignment_mask = translated ? 16383 : page_mask;
    uintptr_t rounded;
    if (!size || size > UINTPTR_MAX - alignment_mask || (prot & ~VM_PROT_ALL) ||
        ((flags & 3) != shared && (flags & 3) != private_map) || offset < 0 || (offset & alignment_mask))
        return fail(EINVAL);
    rounded = (size + alignment_mask) & ~alignment_mask;
    if (translated && (prot & (VM_PROT_WRITE | VM_PROT_EXECUTE)) == (VM_PROT_WRITE | VM_PROT_EXECUTE))
        return fail(EACCES);
    if (flags & ~(shared | private_map | fixed | anonymous)) return fail(ENOTSUP);
    int native = flags & shared ? MAP_SHARED : MAP_PRIVATE;
    unsigned tag = 0;
    if (flags & anonymous) {
        if (offset || (fd != -1 && (unsigned(fd) & ~(vm_tag_mask | VM_FLAGS_PURGABLE))))
            return fail(EINVAL);
        if (fd != -1 && (fd & VM_FLAGS_PURGABLE)) {
            if ((flags & 3) != private_map || (flags & fixed)) return fail(ENOTSUP);
            vm_address_t address = 0;
            auto result = allocate_impl(&address, rounded, fd | VM_FLAGS_ANYWHERE, prot, false, alignment_mask, false, translated);
            if (result != KERN_SUCCESS) return fail(result == KERN_PROTECTION_FAILURE ? EACCES : ENOMEM);
            return reinterpret_cast<void *>(address);
        }
        if (fd != -1) tag = unsigned(fd) >> 24;
        fd = -1;
        native |= MAP_ANONYMOUS;
    }
    auto hint_addr = reinterpret_cast<uintptr_t>(hint);
    if ((flags & fixed) && ((hint_addr & alignment_mask) || rounded > UINTPTR_MAX - hint_addr))
        return fail(EINVAL);
    Region region{0, static_cast<uintptr_t>(offset), nullptr, prot, VM_PROT_ALL, VM_INHERIT_DEFAULT, tag, false, translated};
    const size_t native_size = translated ? rounded : size;
    try {
        std::lock_guard lock(mappings_mutex);
        ensure_guest_arena();
        region.posix_allocation = mapping_generation;
        if (flags & fixed) {
            region.end = hint_addr + rounded;
            // Guest POSIX and Mach allocations can be replaced. Native VMAs
            // and loader-owned images cannot be targets of guest MAP_FIXED.
            if (!covered(mappings, hint_addr, region.end, false)) return fail(ENOMEM);
            Regions next = mappings;
            erase_range(next, hint_addr, region.end);
            next.emplace(hint_addr, region);
            auto executable = executable_ranges(next);
            void *mapped = ::mmap(hint, native_size, native_protection(region), native | MAP_FIXED, fd, offset);
            if (mapped == MAP_FAILED) return fail(errno);
            commit(next, executable);
            return mapped;
        }
        void *mapped = MAP_FAILED;
        TemporaryMap mapping;
        if (guest_arena == GuestArena::Ready) {
            uintptr_t start = 0;
            if (hint && !(hint_addr & alignment_mask) && inside_guest_arena(hint_addr, rounded) &&
                !occupied_guest(hint_addr, hint_addr + rounded))
                start = hint_addr;
            else
                start = place_guest_arena(rounded, alignment_mask);
            if (!start)
                return fail(ENOMEM);
            mapped = ::mmap(reinterpret_cast<void *>(start), native_size, native_protection(region), native | MAP_FIXED, fd,
                            offset);
            if (mapped == MAP_FAILED)
                return fail(errno);
            if (mapped != reinterpret_cast<void *>(start)) {
                munmap(mapped, rounded);
                return fail(ENOMEM);
            }
            mapping.address = start;
            mapping.size = rounded;
            mapping.in_arena = true;
        } else if (translated) {
            // Reserve an aligned interval before replacing it with the actual
            // file or anonymous mapping. Executable ARM bytes stay non-executable
            // on the native CPU and are fetched only by the translator.
            reserve(mapping, hint_addr, rounded, true, alignment_mask);
            mapped = ::mmap(reinterpret_cast<void *>(mapping.address), native_size, native_protection(region), native | MAP_FIXED, fd, offset);
            if (mapped == MAP_FAILED) return fail(errno);
        } else {
            mapped = ::mmap(hint, size, prot, native, fd, offset);
            if (mapped == MAP_FAILED)
                return fail(errno);
            mapping.address = reinterpret_cast<uintptr_t>(mapped);
            mapping.size = rounded;
        }
        uintptr_t start = reinterpret_cast<uintptr_t>(mapped);
        region.end = start + rounded;
        if (region.translated || !(region.current & VM_PROT_EXECUTE)) {
            // A fresh non-executable mapping cannot change the native executable union.
            if (!vm_ranges_available() || !mappings.emplace(start, std::move(region)).second)
                return fail(ENOMEM);
            ++mapping_generation;
        } else {
            Regions next = mappings;
            next.emplace(start, region);
            auto executable = executable_ranges(next);
            commit(next, executable);
        }
        mapping.retained = true;
        return mapped;
    } catch (const std::bad_alloc &) { return fail(ENOMEM); }
      catch (const VmFailure &) { return fail(ENOMEM); }
}
static void *posix_map(void *hint, size_t size, int prot, int flags, int fd, int64_t offset) {
    return posix_map_impl(hint, size, prot, flags, fd, offset, false);
}
void *map_translated_posix(void *hint, size_t size, int prot, int flags, int fd, int64_t offset) {
    return posix_map_impl(hint, size, prot, flags, fd, offset, true);
}
uintptr_t map_ipc_vm_snapshot(int fd, size_t length, bool translated) {
    const int saved = guest_errno;
    void *mapping = posix_map_impl(nullptr, length, VM_PROT_DEFAULT, 2 /* MAP_PRIVATE */, fd, 0, translated);
    guest_errno = saved;
    return mapping == MAP_FAILED ? 0 : reinterpret_cast<uintptr_t>(mapping);
}
static int posix_unmap(void *address, size_t size) {
    uintptr_t start = reinterpret_cast<uintptr_t>(address);
    if (!size || (start & page_mask)) { guest_errno = darwin_errno(EINVAL); return -1; }
    auto result = deallocate_guest_vm(current_task_port, start, size);
    if (result == KERN_SUCCESS) return 0;
    guest_errno = darwin_errno(result == KERN_RESOURCE_SHORTAGE ? ENOMEM : EINVAL);
    return -1;
}
static int posix_protect(void *address, size_t size, int protection) {
    uintptr_t start = reinterpret_cast<uintptr_t>(address);
    if ((start & page_mask) || (protection & ~VM_PROT_ALL) || size > UINTPTR_MAX - start) {
        guest_errno = darwin_errno(EINVAL);
        return -1;
    }
    auto result = protect_guest_vm(current_task_port, start, size, false, protection);
    if (result == KERN_SUCCESS)
        return 0;
    int error = result == KERN_PROTECTION_FAILURE ? EACCES
                : result == KERN_NOT_SUPPORTED || result == KERN_INVALID_ADDRESS ||
                          result == KERN_NO_SPACE || result == KERN_RESOURCE_SHORTAGE
                    ? ENOMEM
                    : EINVAL;
    guest_errno = darwin_errno(error);
    return -1;
}
int unmap_translated_posix(void *address, size_t size) {
    constexpr uintptr_t mask = 16383;
    if (!size || (reinterpret_cast<uintptr_t>(address) & mask) || size > UINTPTR_MAX - mask) {
        guest_errno = darwin_errno(EINVAL);
        return -1;
    }
    return posix_unmap(address, (size + mask) & ~mask);
}
int protect_translated_posix(void *address, size_t size, int protection) {
    constexpr uintptr_t mask = 16383;
    if ((reinterpret_cast<uintptr_t>(address) & mask) || size > UINTPTR_MAX - mask) {
        guest_errno = darwin_errno(EINVAL);
        return -1;
    }
    if ((protection & (VM_PROT_WRITE | VM_PROT_EXECUTE)) == (VM_PROT_WRITE | VM_PROT_EXECUTE)) {
        guest_errno = darwin_errno(EACCES);
        return -1;
    }
    return posix_protect(address, (size + mask) & ~mask, protection);
}
int sync_translated_posix(void *address,size_t size,int flags) {
    constexpr uintptr_t mask=16383;
    const auto start=reinterpret_cast<uintptr_t>(address);
    if (!size || (start&mask) || size>UINTPTR_MAX-start) {
        guest_errno=darwin_errno(EINVAL);
        return -1;
    }
    std::lock_guard lock(mappings_mutex);
    if (!covered(mappings,start,start+size)) {
        guest_errno=darwin_errno(ENOMEM);
        return -1;
    }
    return posix_sync(address,size,flags);
}
uintptr_t vm_symbol(const std::string &name) {
    if (name == "_mine_host_vm_region_recurse") {
        static constexpr auto recurse = +[](task_t task, mach_vm_address_t *address, mach_vm_size_t *size,
            natural_t *depth, vm_region_recurse_info_t info, mach_msg_type_number_t *count) {
            return region_recurse(task, address, size, depth, info, count);
        };
        return reinterpret_cast<uintptr_t>(recurse);
    }
    if (name == "_mine_host_vm_region") return reinterpret_cast<uintptr_t>(&region);
    if (name == "_mine_host_vm_purgable_control")
        return reinterpret_cast<uintptr_t>(&control_guest_purgeable);
    if (name == "_mine_host_madvise") return reinterpret_cast<uintptr_t>(&posix_advise);
    if (name == "_mine_host_mincore") return reinterpret_cast<uintptr_t>(&guest_memory_residency);
    if (name == "_mine_host_msync") return reinterpret_cast<uintptr_t>(&posix_sync);
    if (name == "_mine_host_mlock") return reinterpret_cast<uintptr_t>(&posix_lock);
    if (name == "_mine_host_mmap") return reinterpret_cast<uintptr_t>(&posix_map);
    if (name == "_mine_host_munmap") return reinterpret_cast<uintptr_t>(&posix_unmap);
    if (name == "_mine_host_mprotect") return reinterpret_cast<uintptr_t>(&posix_protect);
    if (name == "_mine_host_make_memory_entry")
        return reinterpret_cast<uintptr_t>(+[](task_t t, uint64_t *size, uint64_t offset, vm_prot_t access,
                                              mach_port_t *port, mach_port_t parent) {
            return make_memory_entry(t, size, offset, access, port, parent, page_mask+1);
        });
    if (name == "_mine_host_map_memory_entry")
        return reinterpret_cast<uintptr_t>(+[](task_t t, uintptr_t *address, uintptr_t size, uintptr_t mask,
            int flags, mach_port_t object, uint64_t offset, boolean_t copy, vm_prot_t current,
            vm_prot_t maximum, vm_inherit_t inheritance) {
            return map_memory_entry(t, address, size, mask, flags, object, offset, copy, current,
                                    maximum, inheritance, page_mask+1);
        });
    if (name == "_mine_host_vm_allocate")
        return reinterpret_cast<uintptr_t>(&allocate_guest_vm);
    if (name == "_mine_host_vm_deallocate")
        return reinterpret_cast<uintptr_t>(&deallocate_guest_vm);
    if (name == "_mine_host_vm_protect")
        return reinterpret_cast<uintptr_t>(&protect_guest_vm);
    if (name == "_mine_host_vm_remap")
        return reinterpret_cast<uintptr_t>(+[](task_t task, vm_address_t *address, vm_size_t size,
            vm_address_t mask, int flags, task_t source_task, vm_address_t source, boolean_t copy,
            vm_prot_t *current, vm_prot_t *maximum, vm_inherit_t inheritance) {
                return remap_guest_vm(task, address, size, mask, flags, source_task, source,
                                      copy, current, maximum, inheritance);
            });
    return 0;
}
} // namespace mine
