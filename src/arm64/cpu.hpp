// SPDX-License-Identifier: MIT
#pragma once
#include "../bridge/signals.hpp"
#include "../system/threads.hpp"
#include <algorithm>
#include <array>
#include <exception>
#include <atomic>
#include <condition_variable>
#include <cstddef>
#include <cstdint>
#include <map>
#include <memory>
#include <mutex>
#include <list>
#include <optional>
#include <pthread.h>
#include <shared_mutex>
#include <span>
#include <string>
#include <string_view>
#include <unordered_map>
#include <unordered_set>
#include <vector>

struct mine_decode_image;
namespace mine { struct Image; }
namespace mine::arm64 {
inline constexpr uint64_t returnAddress = 1;
// Returned by a TryShared host call that must be repeated under the exclusive
// execution lease. Never a Darwin errno value.
inline constexpr int64_t trySharedRetry = 0x7fffffff;
enum Access : unsigned { Read = 1, Write = 2, Execute = 4 };
struct MemoryRange { uint64_t start = 0, end = 0; unsigned access = 0; };
struct CheckedRange { uint64_t start = 0, end = 0; };
struct JscFinalizers;
struct DataRanges {
    using Cache = std::array<CheckedRange, 4>;
    using Pages = std::array<CheckedRange, 64>;
    static constexpr size_t pageShift = 12;
    Cache read, write;
    Pages readPages{}, writePages{};
    // Per-thread input: never embed this value into a shared native block.
    uint64_t threadPointer = 0;
    // Native stores use this to skip reservation checks when none are live.
    std::atomic<unsigned> *reservations = nullptr;
    // Entries spanning more than one page may have been cached using any
    // page in the range. Include these slots in narrow invalidations.
    uint64_t spanningReadPages = 0, spanningWritePages = 0;
};

// Apple function arguments and Darwin syscall arguments use different
// registers for the selector. Keep the guest architectural state independent
// of the host calling convention.
struct State {
    std::array<uint64_t, 31> x{};
    uint64_t sp = 0, pc = 0;
    uint32_t nzcv = 0;
    std::array<std::array<uint64_t, 2>, 32> v{};
    uint32_t fpcr = 0, fpsr = 0;
    // Guest start of the native block that owns the current instruction. A
    // chained block updates it before jumping, so a guarded-load/store miss
    // can find the owning operations after several direct edges.
    uint64_t blockStart = 0;
    // Bounds a run of direct edges so mapping changes and signals get a turn.
    uint32_t chainBudget = 0;
    // Keep the architectural guest branch until the adapter actually runs.
    // Its low bit marks a linking branch whose incoming LR was replaced.
    uint64_t hostCallSite = 0, hostCallIncomingLR = 0;
};

void executePackedFloating(State *, uint32_t word);
uint64_t truncateFloatToSignedInteger(State *, uint32_t word);

constexpr uint64_t expandFloatImmediate(uint8_t encoded, bool wide) {
    const unsigned exponentBits = wide ? 11 : 8, fractionBits = wide ? 52 : 23;
    const bool repeat = encoded & 0x40;
    uint64_t exponent = uint64_t(!repeat) << (exponentBits - 1);
    if (repeat) exponent |= ((uint64_t{1} << (exponentBits - 3)) - 1) << 2;
    exponent |= encoded >> 4 & 3;
    return (uint64_t(encoded >> 7) << (exponentBits + fractionBits)) |
           (exponent << fractionBits) | (uint64_t(encoded & 15) << (fractionBits - 4));
}

enum class Opcode : uint8_t {
    Address, AddImmediate, MoveWide, LogicalImmediate, Bitfield, Extract,
    AddRegister, AddCarry, LogicalRegister, ConditionalSelect, ConditionalCompare, Multiply,
    DivideShift, IntegerUnary, Floating, FloatingConvert, FloatingFixedConvert, FloatingFused, FloatingImmediate,
    FloatingUnary, FloatingScalarConvert,
    Branch, BranchRegister, ConditionalBranch, CompareBranch, TestBranch, Supervisor,
    LoadLiteral, LoadStore, LoadPair, Atomic, VectorImmediate, VectorLogical, SystemRegister, Hint, Unknown,
    PointerAuth, LoadAuth, FloatingConditionalCompare, VectorPermute, FloatingAbsDifference, VectorCopy,
    PackedFloating, VectorRoundAway, VectorNarrowWiden, VectorCompare, VectorInteger, VectorWidenShift,
    VectorCountBits, VectorSum, VectorMinMax, VectorReverse, VectorReverseBits, VectorSaturatingNarrow,
    VectorExtract, VectorShift, VectorNarrowShift, VectorImmediateShift,
    VectorAbsNeg, VectorStructure, VectorReplicate, IndexedFloating, CRC, VectorPairAdd, VectorLaneStructure, VectorWideAdd,
    VectorWideMultiply, PolynomialMultiply, VectorThreeInputBits, VectorSaturatingAdd,
    VectorHalving, VectorDoubleMultiplyHigh, VectorWidenPairAdd, VectorTableLookup, VectorNot,
    VectorAbsoluteDifference, AesRound, Sha1, Sha256, VectorSaturatingNarrowShift, VectorInsertBits, VectorIndexedMultiply,
};
enum class LaneComparison { Equal, Greater, GreaterEqual, Less, LessEqual, Higher, HigherSame, Test };
std::optional<LaneComparison> decodeLaneComparison(uint32_t word);
struct Operation {
    Opcode opcode{};
    uint32_t word = 0;
    bool terminates = false;
};
constexpr bool plainRegisterBranch(uint32_t word) {
    const auto form = word & 0xfffffc1f;
    return form == 0xd61f0000 || form == 0xd63f0000 || form == 0xd65f0000;
}
constexpr bool authenticatedReturn(uint32_t word) {
    return word == 0xd65f0bff || word == 0xd65f0fff;
}
constexpr bool authenticatedRegisterBranch(uint32_t word) {
    const auto form = word & 0xfffff800;
    const auto zero = word & 0xfffff81f;
    return authenticatedReturn(word) || form == 0xd71f0800 || form == 0xd73f0800 ||
           zero == 0xd61f081f || zero == 0xd63f081f;
}
constexpr int32_t authenticatedLoadOffset(uint32_t word) {
    return (int32_t(word >> 12 & 511) - (word & (1u << 22) ? 512 : 0)) * 8;
}
struct BitMasks { uint64_t write, test; };
std::optional<BitMasks> decodeBitMasks(unsigned n, unsigned s, unsigned r, unsigned bits, bool logical);
constexpr bool conditionHolds(uint32_t flags, unsigned code) {
    const bool n = flags >> 31, z = flags >> 30 & 1, c = flags >> 29 & 1, v = flags >> 28 & 1;
    const bool results[] = {z, c, n, v, c && !z, n == v, !z && n == v, true};
    return results[code >> 1] != ((code & 1) && code != 15);
}

// Computed native edges use this bounded cache. Entries are published with
// exclusive execution access and rebuilt from survivors after code invalidation.
struct EdgeEntry {
    std::atomic<uint64_t> pc{0};
    std::atomic<void *> code{nullptr};
};
struct EdgeTable {
    // Nonzero while a guest LDXR reservation exists: native stores must go
    // through the checked interpreter path, so chaining is disabled.
    std::atomic<uint32_t> blocked{0};
    uint32_t reserved = 0;
    static constexpr size_t count = 16384;
    static constexpr size_t slot(uint64_t pc) {
        return ((pc >> 2) ^ (pc >> 13)) & (count - 1);
    }
    EdgeEntry entries[count];
};

class NativeBlock {
  public:
    NativeBlock() = default;
    NativeBlock(NativeBlock &&) noexcept;
    NativeBlock &operator=(NativeBlock &&) = delete;
    explicit operator bool() const { return code_ != nullptr; }
    bool mayStore() const { return mayStore_; }
    bool requiresExclusive() const { return requiresExclusive_; }
    void *code() const { return code_; }
    using Entry = bool (*)(State *, const DataRanges *);
    void swap(NativeBlock &) noexcept;
    bool operator()(State &state, const DataRanges &) const;
    static NativeBlock compile(class NativeCodeCache &, uint64_t pc, std::span<const Operation> operations,
                               const EdgeTable *edges = nullptr, bool pointerAuthentication = false);
    static void *compileHostCallTrampoline(class NativeCodeCache &, uint32_t index,
                                           bool (*helper)(State *, uint32_t), const EdgeTable *edges);

  private:
    void *code_ = nullptr;
    bool mayStore_ = false;
    bool requiresExclusive_ = false;
};

class NativeCodeCache {
  public:
    using Link = std::atomic<NativeBlock::Entry>;
    struct Relocation { uint64_t target; size_t offset; };
    void *publish(std::span<const uint8_t> code, std::span<const Relocation> relocations = {});
    void reset();
    bool full() const { return publishedBytes_ >= maximumBytes; }
    bool canPatch() const { return !dualMappingUnavailable_; }
    const Link *link(uint64_t pc);
    void publishLink(uint64_t pc, void *code);
    void unlink(uint64_t pc);

  private:
    static constexpr size_t maximumBytes = size_t{32} << 20;
    struct Slab {
        ~Slab();
        void *write = nullptr, *execute = nullptr;
        size_t size = 0, used = 0;
    };
    std::list<Slab> slabs_;
    struct Patch { uint8_t *write; const uint8_t *next; };
    struct LinkTarget {
        Link entry{nullptr};
        std::vector<Patch> incoming;
    };
    static bool patchJump(Patch, NativeBlock::Entry);
    void retarget(LinkTarget &, NativeBlock::Entry);
    // RX and RW addresses in incoming patches stay valid until reset. The
    // indirect fallback embeds stable pointers to LinkTarget::entry.
    std::unordered_map<uint64_t, LinkTarget> links_;
    NativeBlock::Entry coldExit_ = nullptr;
    size_t publishedBytes_ = 0;
    bool dualMappingUnavailable_ = false;
};

class Cpu {
  public:
    Cpu();
    ~Cpu();
    using HostCall = void (*)(Cpu &, State &);
    static HostCall hostCall(std::string_view name);
    uint64_t bindHostCall(HostCall function, std::string_view name = {});
    bool hasBoundHostCall(uint64_t address) const noexcept;
    void enablePointerAuthentication();
    bool pointerAuthenticationEnabled() const noexcept { return process_.pointerKeys.has_value(); }
    uint64_t signPointer(unsigned key, uint64_t pointer, uint64_t modifier) const noexcept;
    std::optional<uint64_t> authenticatePointer(unsigned key, uint64_t pointer, uint64_t modifier) const noexcept;
    static void nativePointerAuth(State *, uint32_t word) noexcept;
    static uint64_t nativeAuthenticatedTarget(State *, uint32_t word) noexcept;
    static uint64_t nativeAuthenticatedLoadBase(State *, uint32_t word) noexcept;
    void read(uint64_t address, void *destination, size_t size);
    const void *readable(uint64_t address, size_t size);
    std::string_view cString(uint64_t address);
    void *writable(uint64_t address, size_t size);
    void write(uint64_t address, const void *source, size_t size);
    void setStack(uint64_t address);
    void report() const;
    void drainJscFinalizers();
    uint64_t call(uint64_t entry, std::span<const uint64_t> arguments);
    int start(uint64_t entry, uint64_t stack);
    bool exited() const { return exited_ || process_.exitStatus.load(std::memory_order_acquire) >= 0; }
    int exitCode() const {
        int status = process_.exitStatus.load(std::memory_order_acquire);
        return status >= 0 ? status : exitCode_;
    }
    void exit(int status, bool finalize = false);
    bool shouldFinalize() const {
        return finalize_ || process_.finalizeRequested.load(std::memory_order_acquire);
    }
    void resumeForFinalizers();
    void invalidateTranslations(uint64_t address, size_t length);
    uint64_t allocate(size_t size, bool clear = false);
    void release(uint64_t address);
    uint64_t resize(uint64_t address, size_t size);
    // Exchanges an opaque host pointer for a guest-visible token and back. The
    // guest never sees a host address, and a stale token resolves to nothing.
    uint64_t internHostHandle(uintptr_t value);
    uintptr_t resolveHostHandle(uint64_t token) const;
    void releaseHostHandle(uint64_t token);
    uint64_t errorAddress();
    uint64_t registerTls(const void *bytes, size_t size, size_t alignment,
                         std::vector<uint64_t> initializers = {});
    void loaderError(std::string message);
    uint64_t takeLoaderError();
    int openFile(int directory, uint64_t address, int flags, unsigned mode);
    uint64_t openConverter(uint64_t to, uint64_t from);
    uint64_t convert(uint64_t id, uint64_t input, uint64_t left, uint64_t output, uint64_t space);
    int closeConverter(uint64_t id);
    void setEnvironment(uint64_t address) { process_.environment = address; }
    uint64_t environment() const { return process_.environment; }
    uint64_t threadPointer();
    uint64_t internImageString(std::string_view value);
    uint64_t storeGraphicsSync(uintptr_t sync);
    uintptr_t graphicsSync(uint64_t token, bool remove = false);
    Cpu &current();
    void initializeMainThread(uint64_t stackBase, size_t stackSize);
    void stopThreads(int status, std::exception_ptr failure = {});
    bool finishMainThread(int &status);
    uintptr_t threadFinalizer() const { return process_.threadFinalizer; }
    void setThreadFinalizer(uintptr_t entry) { process_.threadFinalizer = entry; }

  private:
    using Region = MemoryRange;
    struct Block {
        std::vector<Operation> operations;
        NativeBlock native;
        uint64_t end = 0;
        unsigned hits = 0;
        bool canInterpretShared = true;
    };
    struct TlsTemplate {
        std::vector<uint8_t> bytes;
        size_t alignment;
        std::vector<uint64_t> initializers;
    };
    struct Thread;
    struct UlockWaiter {
        std::condition_variable_any ready;
        unsigned width;
        bool notified = false;
    };
    using VideoBuffers = std::unordered_map<uintptr_t, std::array<uintptr_t, 2>>;
    struct VideoEncoder {
        uintptr_t native;
        uint32_t width, height, pixelFormat;
    };
    struct XarIterator { std::shared_ptr<const void> owner; uint64_t archive; };
    struct XarEntry { const void *native; uint64_t archive; bool subdoc; };
    struct XarCloser { int *status = nullptr; void operator()(const void *) const; };
    struct AssetSession {
        std::shared_ptr<void> owner;
        void (*close)(void *);
        uint64_t configuration = 0, packet = 0;
        uint32_t channels = 0;
    };
    struct QosOverride {
        uint64_t thread, nativeTid;
        uint32_t threadPort, qos;
        int relative;
    };
    enum class HostCallAccess : uint8_t {
        Exclusive, Shared, TryShared, Mutex, MemoryCopy, MemoryMove, MemorySet, MemoryCompare, StringLength,
    };
    static constexpr bool memoryTransfer(HostCallAccess access) {
        return access >= HostCallAccess::MemoryCopy && access <= HostCallAccess::MemoryCompare;
    }
    struct BoundHostCall { HostCall function; HostCallAccess access; std::string name; void *trampoline = nullptr; };
    struct Process {
        ~Process();
        // Cold instructions and mapping changes take the exclusive lock.
        // Previously compiled blocks run concurrently under a shared lock.
        std::shared_mutex execution;
        // Writer-fairness hint: incremented while a thread is waiting for the
        // exclusive execution lock so shared loops yield promptly instead of
        // starving cold compilation or mapping updates (e.g. LSE spin loops).
        std::atomic<uint32_t> exclusiveWaiters{0};
        std::condition_variable_any workersChanged;
        std::map<uint64_t, Region> memory;
        NativeCodeCache code;
        std::unordered_map<uint64_t, Block> blocks;
        uint64_t decodedStart = UINT64_MAX, decodedEnd = 0;
        unsigned compiled = 0;
        EdgeTable edges;
        std::vector<BoundHostCall> calls;
        // Optional stall diagnostics: a per-block progress counter and the
        // host call each processor is currently executing.
        std::atomic<uint64_t> progress{0};
        bool watchdogEnabled = false;
        std::atomic<uint64_t> satNarrowOps{0}, shiftInsertOps{0}, indexedMulOps{0};
        std::unordered_map<HostCall, uint64_t> callTokens;
        // Fast slab allocator for small/medium guest heap allocations (<= 4096B).
        // Each slab is a single large Read|Write mmap region registered once in
        // process_.memory, avoiding per-malloc std::map inserts and cross-CPU
        // DataRanges invalidation. Protected by slabMutex so malloc/free can run
        // under the shared execution lease without contending on execution lock.
        struct HeapSlab {
            static constexpr size_t numClasses = 10; // 16, 32, 64, 128, 256, 512, 1024, 2048, 4096
            static constexpr size_t maxSmall = 4096;
            static constexpr size_t chunkSize = 2u << 20; // 2 MiB per slab chunk
            struct Chunk {
                uint64_t base = 0;
                size_t size = 0;
                uint32_t slotSize = 0;
                uint32_t bumped = 0;
            };
            std::mutex mutex;
            std::array<void *, numClasses> freeLists{};
            std::array<Chunk *, numClasses> active{};
            std::vector<std::unique_ptr<Chunk>> chunks;
            size_t liveBlocks = 0, liveBytes = 0, peakBytes = 0, directBytes = 0;
            void accountAllocation(size_t bytes, bool direct = false) {
                ++liveBlocks;
                liveBytes += bytes;
                peakBytes = std::max(peakBytes, liveBytes);
                if (direct) directBytes += bytes;
            }
            void accountFree(size_t bytes, bool direct = false) {
                --liveBlocks;
                liveBytes -= bytes;
                if (direct) directBytes -= bytes;
            }
            // Sorted base addresses for fast O(log N) chunk ownership lookup.
            std::vector<std::pair<uint64_t, Chunk *>> byBase;
            static int classIndex(size_t size) {
                if (size > maxSmall) return -1;
                if (size <= 16) return 0;
                if (size <= 32) return 1;
                if (size <= 64) return 2;
                if (size <= 128) return 3;
                if (size <= 256) return 4;
                if (size <= 512) return 5;
                if (size <= 1024) return 6;
                if (size <= 2048) return 7;
                return 8;
            }
            static uint32_t classSize(int idx) { return uint32_t{16} << idx; }
            Chunk *findChunkLocked(uint64_t address) const {
                auto it = std::upper_bound(byBase.begin(), byBase.end(), address,
                    [](uint64_t a, const std::pair<uint64_t, Chunk *> &b) { return a < b.first; });
                if (it == byBase.begin()) return nullptr;
                --it;
                return (address >= it->second->base && address < it->second->base + it->second->size)
                    ? it->second : nullptr;
            }
        } heapSlab;
        std::unordered_map<uint64_t, size_t> allocations;
        std::map<std::string, uint64_t, std::less<>> imageStrings;
        std::unordered_set<uint64_t> openStreams;
        std::unordered_map<uint64_t, void *> openDirectories;
        std::unordered_map<uint64_t, void *> converters;
        std::unordered_map<uint64_t, void *> catalogs;
        uint64_t nextCatalog = 1;
        // Opaque host pointers handed to the guest. Darwin's CGL types are
        // real pointers, so publishing the host address into translated memory
        // would hand the guest a callable host pointer. Intern each one and
        // exchange only the token.
        std::unordered_map<uint64_t, uintptr_t> hostHandles;
        std::unordered_map<uintptr_t, uint64_t> hostHandleTokens;
        std::unordered_map<uint64_t, uintptr_t> graphicsSyncs, cvTextures;
        std::unordered_map<uint64_t, uintptr_t> metalMappingHandles;
        std::unordered_map<uintptr_t, size_t> metalMappingReferences;
        std::unordered_map<uint64_t, AssetSession> assetSessions;
        uint64_t jscBorrowedBuffer = 0;
        std::shared_ptr<JscFinalizers> jscFinalizers;
        std::unordered_map<uint64_t, std::shared_ptr<const void>> xarArchives;
        std::unordered_map<uint64_t, XarIterator> xarIterators;
        std::unordered_map<uint64_t, XarEntry> xarEntries;
        VideoBuffers screenPlanes;
        VideoBuffers decodePlanes, encodePackets;
        std::unordered_map<uint64_t, VideoEncoder> videoEncoders;
        std::unordered_map<uint64_t, std::shared_ptr<void>> videoDecoders;
        uint64_t nextHostHandle = 1;
        uint64_t nextConverter = 1;
        std::vector<TlsTemplate> tlsTemplates;
        std::unordered_map<uint64_t, Thread *> threads;
        std::unordered_map<uint32_t, uint32_t> deadThreadPorts;
        std::multimap<uint64_t, UlockWaiter *> ulockWaiters;
        std::vector<Cpu *> processors;
        std::array<GuestSignalAction, 32> signalActions{};
        std::optional<std::array<std::array<uint64_t, 2>, 5>> pointerKeys;
        uint64_t environment = 0, mainThread = 0;
        uint64_t ownedEnvironment = 0;
        uintptr_t threadFinalizer = 0;
        uint32_t nextThreadPort = 0x105;
        std::atomic<bool> threaded = false;
        std::atomic<bool> stopping = false;
        std::atomic<bool> finalizeRequested = false;
        std::atomic<int> exitStatus = -1;
        unsigned workers = 0;
        std::atomic<unsigned> reservations{0};
        std::unordered_map<uint64_t, QosOverride> qosOverrides;
        uint64_t nextQosOverride = 1;
    };
    explicit Cpu(Process &process, uint32_t threadPort);
    void pointerAuth(State &, uint32_t word) const noexcept;
    std::optional<uint64_t> authenticatedTarget(const State &, uint32_t word) const noexcept;
    static thread_local Cpu *running_;
    static thread_local Cpu *signalReceiver_;
    static void queueSignal(int native);
    static void captureSignal(int native, siginfo_t *, void *);
    void changeSignalAction(State &, bool authenticated);
    std::unique_ptr<Process> owner_;
    Process &process_;
    State state_;
    struct RecentBlock { uint64_t address = 0; Block *block = nullptr; };
    std::array<RecentBlock, 2048> recentBlocks_{};
    RecentBlock &recentBlockSlot(uint64_t pc) {
        // Dylibs can have hot functions at the same page-relative offsets.
        return recentBlocks_[((pc >> 2) ^ (pc >> 13)) & (recentBlocks_.size() - 1)];
    }
    Region recentDataRegion_{};
    std::vector<uint64_t> tlsBlocks_;
    DataRanges dataRanges_{};
    struct ExclusiveAccess {
        // Address and size are cleared from foreign threads on a granule
        // collision, so they must be atomic. The loaded value is only read
        // by the owning thread's STXR and stays plain.
        std::atomic<uint64_t> address{0};
        uint64_t value = 0;
        std::atomic<unsigned> size{0};
    };
    ExclusiveAccess exclusive_{};
    uint64_t stack_ = 0, stackBase_ = 0, stackSize_ = 0, guardSize_ = 0, errno_ = 0;
    bool ownsStack_ = true;
    uint64_t threadPointer_ = 0;
    pthread_t nativeThread_{};
    bool cancellationEnabled_ = true;
    std::atomic<bool> cancellationRequested_{false};
    uint64_t asyncCancelEntry_ = 0;
    int cancelEvent_ = -1;
    uint64_t nativeThreadId_ = 0;
    NativeThreadScheduleState nativeScheduling_{};
    NativeThreadUsage nativeUsage_{};
    uint32_t threadPort_;
    uint32_t threadPortRefs_ = 1;
    uint64_t loaderErrorAddress_ = 0;
    std::string loaderError_;
    std::array<GuestSignalInfo, 32> signalInfo_{};
    std::atomic<uint32_t> pendingSignals_ = 0;
    std::optional<uint32_t> suspendDeliveryMask_;
    uint64_t nativeExecutions_ = 0;
    uint64_t nativeMemoryMisses_ = 0;
    uint64_t sharedLeases_ = 0, exclusiveLeases_ = 0, sharedHostCalls_ = 0;
    uint64_t breakCold_ = 0, breakExclusive_ = 0, breakInterpreter_ = 0;
    uint64_t decoded_ = 0;
    bool metrics_ = false;
    // Set only while a TryShared host call runs under the shared lease. Such a
    // handler must never block or take the execution lock; it reports
    // trySharedRetry when the operation has to fall back to the exclusive path.
    bool sharedLease_ = false;
    bool inSharedLease_ = false;
    static bool fastSharedHostCall(State *state, uint32_t index);
    bool tryBoundedMemoryHostCall(State &state, HostCallAccess access) const noexcept;
    void publishHostCallEdges();
    uint32_t chainBudgetLimit_ = 1024;
    // Set while a host call runs so the stall dumper can name the blocking API.
    const char *activeHostCall_ = nullptr;
    bool jit_ = true;
    bool exited_ = false, finalize_ = false;
    int exitCode_ = 0;
    bool threadExited_ = false;
    uint64_t threadResult_ = 0;

    Region region(uint64_t address, size_t size, unsigned access, bool fetch = false);
    void checkDataRange(DataRanges::Cache &cache, uint64_t address, size_t size, unsigned access);
    void addRegion(uint64_t address, uint64_t size, unsigned access);
    void removeRegion(uint64_t address);
    void mapVideoBuffers(VideoBuffers &buffers, uintptr_t owner, const std::array<const void *, 2> &data,
                         const std::array<size_t, 2> &sizes, unsigned access);
    void unmapVideoBuffers(VideoBuffers &buffers, uintptr_t owner);
    void mapMetalBuffer(uint64_t handle, uintptr_t address, uint64_t length);
    void unmapMetalBuffer(uint64_t handle);
    uint64_t xarEntry(const void *native, uint64_t archive, bool subdoc);
    XarEntry *findXarEntry(uint64_t token, bool subdoc);
    void xarProperty(State &, bool subdoc);
    uint64_t storeAsset(void *owner, void (*close)(void *));
    AssetSession *findAsset(uint64_t token, void (*close)(void *));
    void performHttp(State &s, bool streaming);
    void closeAsset(uint64_t token, void (*close)(void *));
    void mapDecodePlanes(const ::mine_decode_image &image, bool writable);
    uint64_t load(uint64_t address, unsigned size);
    uint64_t tlsAddress(uint64_t descriptor);
    uint64_t trackAllocation(void *memory, size_t size);
    void captureCallers(std::span<uint64_t> callers) const;
    void store(uint64_t address, unsigned size, uint64_t value);
    Block &translate(uint64_t address);
    Block &findBlock(uint64_t address);
    Block *cachedBlock(uint64_t address);
    void run();
    void runBlock(bool allowAsyncCancel = true);
    bool asyncCancellationPending() const {
        return asyncCancelEntry_ && cancellationEnabled_ &&
               cancellationRequested_.load(std::memory_order_relaxed);
    }
    void interpretBlock(const Block &);
    bool deliverSignal(const uint32_t *temporaryMask = nullptr);
    void executeParallelBlock();
    bool runSharedHostCall();
    bool canRunNative(const Block &) const;
    // Translated LDXR/STXR bodies called directly from native blocks. The
    // first parameter is the block's live State pointer in rdi.
public:
    static uint64_t reservationLoad(void *state, uint64_t address, unsigned bytes);
    static uint64_t reservationStore(void *state, uint64_t address, uint64_t value, unsigned bytes);
private:
    void publishEdge(uint64_t pc, const NativeBlock &);
    void clearEdges();
    void runNative(const Block &);
    void clearTranslations(uint64_t address, size_t length);
    void invalidateData(uint64_t address, size_t length);
    void clearExclusive();
    void beginReservation(uint64_t address, uint64_t value, unsigned size);
    void invalidateReservations(uint64_t address, size_t size);
    int createThread(uint64_t output, uint64_t entry, uint64_t argument,
                     size_t stackSize, size_t guardSize, bool detached,
                     const mine_thread_schedule *schedule = nullptr, uint32_t qos = 0, int relative = 0,
                     uint64_t stackBase = 0);
    int joinThread(uint64_t thread, uint64_t output, bool detach);
    int openThreadSendWatch(uint32_t port);
    int modifyThreadPort(uint32_t port, uint32_t right, int32_t delta);
    uint32_t threadPortRefs(uint32_t port, bool &dead);
    void clearThreadKey(unsigned key);
    Cpu *threadFor(uint64_t thread);
    int applyQos(Cpu &thread, uint32_t qos, int relative);
    std::pair<uint32_t, int> effectiveQos(const Cpu &thread, uint32_t qos, int relative) const;
    Cpu *threadForPort(uint32_t port);
    uint64_t guestThread() const;
    void threadExit(uint64_t result);
    int createPipe(uint64_t output);
    int64_t transferDescriptor(int fd, uint64_t buffer, size_t length, bool read, bool cancellable = true);
    int waitUlock(uint64_t address, uint64_t expected, uint32_t micros, unsigned width);
    int wakeUlock(uint64_t address, unsigned width, bool all);
    template<class Function> auto withoutExecutionLock(Function function) {
        if (!process_.threaded.load(std::memory_order_acquire))
            return function();
        struct Relock {
            std::shared_mutex &mutex;
            ~Relock() { mutex.lock(); }
        } relock{process_.execution};
        process_.execution.unlock();
        return function();
    }
    void execute(const Operation &operation);
    void supervisorCall(uint32_t word);
    [[noreturn]] void unsupported(uint32_t word) const;
    struct DescriptorWait {
        int setupError;
        timer_t timer{};
        bool armed = false;
    };
    DescriptorWait *descriptorWait_ = nullptr; // Protected by the process execution lock.
};
Cpu::HostCall graphicsProc(std::string_view name);
} // namespace mine::arm64
