// SPDX-License-Identifier: MIT
// Focused regression against the real decoder, dispatcher and native code.
// Test-TU access only: the production Cpu layout/API is unchanged.
#include <bits/stdc++.h>
#define private public
#include "../../src/arm64/cpu.hpp"
#undef private
#include "../../src/loader/common.hpp"

using namespace mine::arm64;

static void require(bool value, const char *message) {
    if (!value) throw std::runtime_error(message);
}

struct EdgeFixture {
    alignas(16) std::array<uint32_t, EdgeTable::count * 2 + 64> code{};
    size_t collision = 64;
    alignas(16) uint64_t value = 17;
    Cpu cpu;

    EdgeFixture() {
        const auto slot = EdgeTable::slot(address(16));
        while (collision + 1 < code.size() && EdgeTable::slot(address(collision)) != slot)
            ++collision;
        require(collision + 1 < code.size(), "could not find a real edge-table collision");
        code[0] = 0x14000010;   // b to ordinary target
        code[1] = 0x1400001f;   // b to exclusive target
        code[2] = 0x1400002e;   // b to surviving ordinary target
        code[3] = 0x14000000 | uint32_t(collision - 3);
        code[4] = 0xd61f0080;  // br x4
        code[16] = 0x91000463;  // add x3,x3,#1
        code[17] = 0xd65f03c0;  // ret
        code[32] = 0xf8e18002;  // swpal x1,x2,[x0]
        code[33] = 0xd65f03c0;
        code[48] = 0x91001063;  // add x3,x3,#4
        code[49] = 0xd65f03c0;
        code[56] = 0x91002063;  // add x3,x3,#8 (cold reset trigger)
        code[57] = 0xd65f03c0;
        code[collision] = 0x91000863; // add x3,x3,#2
        code[collision + 1] = 0xd65f03c0;
        cpu.addRegion(address(0), sizeof(code), Read | Execute);
        cpu.addRegion(data(), sizeof(value), Read | Write);
    }
    uint64_t address(size_t index) const { return reinterpret_cast<uint64_t>(code.data() + index); }
    uint64_t data() const { return reinterpret_cast<uint64_t>(&value); }
    void reset(size_t index) {
        cpu.state_ = {};
        cpu.state_.pc = address(index);
        cpu.state_.x[0] = data();
        cpu.state_.x[1] = 29;
        cpu.state_.x[3] = 40;
        cpu.state_.x[4] = address(16);
        cpu.state_.x[30] = returnAddress;
        cpu.state_.nzcv = 0xb0000000;
    }
    void warm(size_t index) {
        for (unsigned iteration = 0; iteration < 5; ++iteration) {
            reset(index);
            for (unsigned count = 0; cpu.state_.pc != returnAddress; ++count) {
                require(count < 8, "edge warmup did not return");
                cpu.runBlock();
            }
        }
        require(bool(cpu.findBlock(address(index)).native), "edge warmup did not compile");
    }
    EdgeEntry &slot(size_t index) {
        return cpu.process_.edges.entries[EdgeTable::slot(address(index))];
    }
    void requireEdge(size_t index) {
        require(slot(index).pc.load() == address(index) &&
                slot(index).code.load() == cpu.findBlock(address(index)).native.code(),
                "eligible native edge missing or stale");
    }
    auto snapshot() const {
        std::vector<std::pair<uint64_t, void *>> result;
        for (const auto &entry : cpu.process_.edges.entries)
            result.emplace_back(entry.pc.load(), entry.code.load());
        return result;
    }
    void requireValidEdges() const {
        for (const auto &entry : cpu.process_.edges.entries) {
            const auto pc = entry.pc.load();
            if (!pc) continue;
            const auto found = cpu.process_.blocks.find(pc);
            require(found != cpu.process_.blocks.end() && found->second.native &&
                    !found->second.native.requiresExclusive() &&
                    entry.code.load() == found->second.native.code(),
                    "edge published stale or exclusive native code");
        }
    }
    void requireChain(size_t index, uint64_t result) {
        reset(index);
        cpu.runNative(cpu.findBlock(address(index)));
        require(cpu.state_.pc == returnAddress && cpu.state_.x[3] == result,
                "ordinary native chain did not complete");
        require(cpu.state_.nzcv == 0xb0000000, "edge changed guest NZCV");
    }
};

static void loopExitEdges() {
    EdgeFixture f;
    f.code[8] = 0xd1000421;  // sub x1,x1,#1
    f.code[9] = 0xb5ffffe1;  // cbnz x1,back
    f.code[10] = 0x91000463; // add x3,x3,#1
    f.code[11] = 0xd65f03c0; // ret
    f.warm(10);
    f.warm(8);
    auto &cpu = f.cpu;
    auto run = [&](unsigned trips, unsigned budget) {
        f.reset(8);
        cpu.state_.x[1] = trips;
        cpu.chainBudgetLimit_ = budget;
        cpu.runNative(cpu.findBlock(f.address(8)));
    };
    run(3, 8);
    require(cpu.state_.pc == returnAddress && cpu.state_.x[1] == 0 &&
            cpu.state_.x[3] == 41 && cpu.state_.nzcv == 0xb0000000,
            "short loop failed to chain through its exit with the guest state intact");
    run(8, 8);
    require(cpu.state_.pc == f.address(10) && cpu.state_.x[3] == 40,
            "local iterations did not count towards the direct edge budget");
    run(129, 256);
    require(cpu.state_.pc == f.address(8) && cpu.state_.x[1] == 1,
            "exhausted local back-edge failed to yield");
}

static void patchStaticJump() {
    EdgeFixture f;
    auto &cpu = f.cpu;
    auto &cache = cpu.process_.code;
    // Compile the predecessor without dispatching its as-yet cold target.
    for (unsigned i = 0; i < 5; ++i) {
        f.reset(0);
        cpu.runBlock();
        require(cpu.state_.pc == f.address(16), "cold static edge lost its guest destination");
    }
    require(bool(cpu.findBlock(f.address(0)).native), "static predecessor did not compile");
    if (!cache.canPatch()) return; // The remaining edge tests cover the indirect fallback.
    const auto &incoming = cache.links_.at(f.address(16)).incoming;
    require(incoming.size() == 1, "static predecessor did not record one relocation");
    const auto patch = incoming.front();
    const auto destination = [&]() -> uintptr_t {
        int32_t displacement;
        require(patch.next[-5] == 0xe9, "static predecessor did not emit a rel32 jump");
        std::memcpy(&displacement, patch.next - sizeof(displacement), sizeof(displacement));
        return displacement ? uintptr_t(patch.next) + displacement : 0;
    };
    require(!destination(), "uncompiled static target was linked");
    f.warm(16);
    require(destination() == uintptr_t(cpu.findBlock(f.address(16)).native.code()),
            "compiled successor did not patch its predecessor");
    f.requireChain(0, 41);
    cpu.invalidateTranslations(f.address(16), sizeof(uint32_t));
    require(!destination(), "code invalidation did not unpatch its predecessor");
    f.reset(0);
    cpu.runNative(cpu.findBlock(f.address(0)));
    require(cpu.state_.pc == f.address(16) && cpu.state_.x[3] == 40,
            "unpatched jump did not return to the dispatcher");
    cache.publishLink(f.address(16), reinterpret_cast<void *>(uintptr_t(patch.next) + (1ull << 32)));
    require(!destination(), "out-of-range jump did not keep its dispatcher exit");
    cache.unlink(f.address(16));
    f.code[16] = 0x91001c63; // add x3,x3,#7
    f.warm(16);
    require(destination() == uintptr_t(cpu.findBlock(f.address(16)).native.code()),
            "recompiled successor did not retarget the original jump");
    f.requireChain(0, 47);
}

static void indirectStaticJumpWithoutDualMapping() {
    EdgeFixture f;
    auto &cpu = f.cpu;
    auto &cache = cpu.process_.code;
    cache.dualMappingUnavailable_ = true;
    f.warm(16);
    f.warm(0);
    require(cache.links_.at(f.address(16)).incoming.empty(),
            "single-mapped code recorded a writable relocation");
    f.requireChain(0, 41);
    cpu.invalidateTranslations(f.address(16), sizeof(uint32_t));
    f.reset(0);
    cpu.runNative(cpu.findBlock(f.address(0)));
    require(cpu.state_.pc == f.address(16) && cpu.state_.x[3] == 40,
            "indirect fallback entered an invalidated translation");
}

static void fusedFlagsAtNativeExit() {
    EdgeFixture f;
    auto &cpu = f.cpu;
    f.code[8] = 0xf1000421;  // subs x1,x1,#1
    f.code[9] = 0x54ffffe1;  // b.ne back
    f.code[10] = 0xd65f03c0; // ret
    f.warm(8);
    f.reset(8);
    cpu.state_.x[1] = 129;
    cpu.chainBudgetLimit_ = 256;
    cpu.runNative(cpu.findBlock(f.address(8)));
    require(cpu.state_.pc == f.address(8) && cpu.state_.x[1] == 1 &&
            cpu.state_.nzcv == 0x20000000, "fused loop yield lost NZCV");

    f.code[24] = 0xf100003f; // cmp x1,#0
    f.code[25] = 0x9a811063; // csel x3,x3,x1,ne
    f.code[26] = 0xf9400004; // ldr x4,[x0]
    f.code[27] = 0xf100005f; // cmp x2,#0
    f.code[28] = 0xd65f03c0; // ret
    f.code[48] = 0x17ffffe8; // b to instruction 24
    f.warm(24);
    f.warm(48);
    f.reset(48);
    cpu.state_.x[0] = 0;
    cpu.state_.x[1] = 0;
    cpu.state_.chainBudget = 8;
    const bool stayedNative = cpu.findBlock(f.address(48)).native(cpu.state_, cpu.dataRanges_);
    require(!stayedNative && cpu.state_.pc == f.address(26) && cpu.state_.x[3] == 0 &&
            cpu.state_.blockStart == f.address(24) && cpu.state_.nzcv == 0x60000000,
            "chained guard exit lost the block owner or NZCV");
}

static void invalidationEdges() {
    EdgeFixture fixture;
    auto &cpu = fixture.cpu;
    for (auto index : {16, 0, 32, 1, 48, 2}) fixture.warm(index);
    fixture.requireValidEdges();
    const auto before = fixture.snapshot();
    const auto compiled = cpu.process_.compiled;
    void *survivor = cpu.findBlock(fixture.address(48)).native.code();
    cpu.readable(fixture.data(), sizeof(fixture.value));
    cpu.writable(fixture.data(), sizeof(fixture.value));
    cpu.invalidateTranslations(fixture.data(), sizeof(fixture.value));
    require(fixture.snapshot() == before && cpu.process_.compiled == compiled,
            "data-only invalidation lost native edges");
    for (const auto *cache : {&cpu.dataRanges_.read, &cpu.dataRanges_.write})
        for (const auto &range : *cache)
            require(!range.start && !range.end, "data invalidation retained a checked range");
    for (const auto *pages : {&cpu.dataRanges_.readPages, &cpu.dataRanges_.writePages})
        for (const auto &range : *pages)
            require(!range.start && !range.end, "data invalidation retained a checked page");
    cpu.invalidateTranslations(fixture.address(16), 0);
    cpu.invalidateTranslations(fixture.address(18), 4); // exactly after a decoded block
    require(fixture.snapshot() == before, "non-overlapping invalidation changed edges");
    fixture.requireChain(0, 41);
    cpu.process_.edges.blocked.store(1);
    fixture.reset(0);
    cpu.runNative(cpu.findBlock(fixture.address(0)));
    require(cpu.state_.pc == fixture.address(16) && cpu.state_.x[3] == 40,
            "blocked static edge entered native code");
    cpu.process_.edges.blocked.store(0);
    fixture.code[16] = 0x91001c63; // add x3,x3,#7
    cpu.invalidateTranslations(fixture.address(16), 4);
    require(cpu.process_.blocks.find(fixture.address(16)) == cpu.process_.blocks.end(),
            "code invalidation retained decoded instructions");
    require(fixture.slot(16).pc.load() != fixture.address(16), "invalidated target still published");
    require(cpu.process_.compiled == compiled - 1 &&
            cpu.findBlock(fixture.address(48)).native.code() == survivor,
            "code invalidation discarded a surviving translation");
    fixture.requireEdge(48);
    fixture.requireChain(2, 44); // must recover before the survivor reenters runBlock
    fixture.reset(0);
    cpu.runNative(cpu.findBlock(fixture.address(0)));
    require(cpu.state_.pc == fixture.address(16) && cpu.state_.x[3] == 40,
            "native edge entered invalidated code");
    fixture.warm(16);
    fixture.requireChain(0, 47);
    fixture.requireValidEdges();
    fixture.value = 17;
    fixture.reset(1);
    cpu.runNative(cpu.findBlock(fixture.address(1)));
    // The LSE atomic takes the shared lease and publishes its edge, so the
    // recovered chain runs straight through the exchange.
    // The earlier data invalidation left the write range cold, so the first
    // native pass bails at the SWPAL guard and the interpreter completes it;
    // dispatching onward must run the exchange and return.
    for (unsigned steps = 0; cpu.state_.pc != returnAddress; ++steps) {
        require(steps < 8, "recovered SWPAL chain did not return");
        cpu.runBlock();
    }
    require(fixture.value == 29 && cpu.state_.x[2] == 17,
            "recovered edge did not chain through the shared-lease SWPAL");

    fixture.warm(4);
    fixture.warm(fixture.collision);
    fixture.warm(3);
    fixture.requireEdge(fixture.collision);
    fixture.requireChain(0, 47);
    fixture.reset(4);
    cpu.runNative(cpu.findBlock(fixture.address(4)));
    require(cpu.state_.pc == fixture.address(16) && cpu.state_.x[3] == 40,
            "computed edge took a colliding native target");
    const auto collisionCompiled = cpu.process_.compiled;
    void *original = cpu.findBlock(fixture.address(16)).native.code();
    const auto collisionPc = fixture.slot(16).pc.load();
    void *collisionCode = fixture.slot(16).code.load();
    cpu.process_.threaded.store(true);
    fixture.reset(16);
    cpu.executeParallelBlock();
    require(cpu.state_.pc == returnAddress && cpu.state_.x[3] == 47,
            "shared dispatcher did not run a colliding native block");
    require(fixture.slot(16).pc.load() == collisionPc && fixture.slot(16).code.load() == collisionCode,
            "shared native execution republished a colliding edge");
    fixture.reset(16);
    {
        std::lock_guard lock(cpu.process_.execution);
        cpu.runBlock();
    }
    fixture.requireEdge(16);
    require(cpu.process_.compiled == collisionCompiled &&
            cpu.findBlock(fixture.address(16)).native.code() == original,
            "collision recovery recompiled a surviving block");
    cpu.process_.threaded.store(false);
    fixture.requireChain(0, 47);
    fixture.reset(fixture.collision);
    cpu.runBlock();
    fixture.requireEdge(fixture.collision);
    fixture.requireChain(3, 42);
    // Invalidate the colliding owner's final instruction, not its entry PC.
    cpu.invalidateTranslations(fixture.address(fixture.collision + 1), 4);
    fixture.requireEdge(16);
    fixture.requireChain(0, 47);
    fixture.reset(3);
    cpu.runNative(cpu.findBlock(fixture.address(3)));
    require(cpu.state_.pc == fixture.address(fixture.collision) && cpu.state_.x[3] == 40,
            "collision invalidation entered stale code");
    fixture.requireValidEdges();

    // Force the existing capacity path without allocating 32 MiB of test code.
    cpu.process_.code.publishedBytes_ = NativeCodeCache::maximumBytes;
    fixture.warm(56);
    require(cpu.process_.compiled == 1 && !cpu.findBlock(fixture.address(16)).native &&
            !cpu.findBlock(fixture.address(0)).native && fixture.slot(16).pc.load() == 0,
            "code-cache reset retained old native edges");
    require(cpu.process_.code.publishedBytes_ > 0 && !cpu.process_.code.full(),
            "code-cache capacity reset did not release old code");
    fixture.requireEdge(56);
    fixture.requireValidEdges();
    fixture.warm(16);
    fixture.warm(0);
    fixture.requireChain(0, 47);
    cpu.removeRegion(fixture.address(0));
    require(cpu.process_.blocks.empty() && !cpu.process_.compiled && !cpu.process_.code.publishedBytes_,
            "executable unmap did not reset translations and code");
    for (const auto &entry : cpu.process_.edges.entries)
        require(entry.pc.load() == 0, "executable unmap retained native edge");
    fixture.code[16] = 0x91002463; // add x3,x3,#9 at the reused guest address
    cpu.addRegion(fixture.address(0), sizeof(fixture.code), Read | Execute);
    fixture.warm(16);
    fixture.warm(0);
    fixture.requireChain(0, 49);
    fixture.requireValidEdges();
}

static void invalidateSpanningDataRanges() {
    constexpr size_t pageSize = 1 << DataRanges::pageShift;
    alignas(pageSize) std::array<std::byte, 3 * pageSize> data;
    const auto base = reinterpret_cast<uint64_t>(data.data());
    const auto adjacent = base + 2 * pageSize;
    const auto slot = (base >> DataRanges::pageShift) & (std::tuple_size_v<DataRanges::Pages> - 1);
    const auto adjacentSlot = (slot + 2) % std::tuple_size_v<DataRanges::Pages>;
    Cpu owner;
    Cpu other(owner.process_, 2);
    owner.process_.processors.push_back(&other);
    owner.addRegion(base, 2 * pageSize, Read | Write);
    owner.addRegion(adjacent, pageSize, Read | Write);
    for (auto *cpu : {&owner, &other}) {
        cpu->readable(adjacent, 1);
        cpu->writable(adjacent, 1);
        cpu->readable(base, 1);
        cpu->writable(base, 1);
        require(cpu->recentDataRegion_.start == base, "data region lookup was not cached");
    }
    // Only the interior page changed. Entries indexed by the first page
    // still cover it and must be invalidated on both processors.
    owner.invalidateTranslations(base + pageSize, pageSize);
    for (const auto *cpu : {&owner, &other}) {
        require(cpu->recentDataRegion_.end == 0, "VM change retained a stale data region");
        require(!cpu->dataRanges_.readPages[slot].end && !cpu->dataRanges_.writePages[slot].end,
                "VM change retained a page slot for a spanning region");
        require(cpu->dataRanges_.readPages[adjacentSlot].start == adjacent &&
                    cpu->dataRanges_.writePages[adjacentSlot].start == adjacent,
                "VM change discarded a valid adjacent slot");
    }
}

static void sharedInterpreterLease() {
    const uint32_t instructions[] = {
        0x1adf4020, // crc32b w0,w1,wzr (IEEE polynomial, interpreter)
        0xd65f03c0, // ret
        0xd4001001, // svc #0x80
    };
    const auto address = reinterpret_cast<uint64_t>(instructions);
    Cpu cpu;
    cpu.addRegion(address, sizeof(instructions), Read | Execute);
    const auto reset = [&] {
        cpu.state_.pc = address;
        cpu.state_.x[1] = 1;
        cpu.state_.x[30] = returnAddress;
        cpu.state_.nzcv = 1u << 29;
    };
    for (unsigned i = 0; i < 6; ++i) {
        reset();
        cpu.runBlock();
    }
    require(!cpu.findBlock(address).native, "fixture no longer exercises the interpreter");
    require(!cpu.findBlock(address + 8).canInterpretShared, "syscall marked for shared interpretation");
    cpu.process_.threaded.store(true);
    cpu.metrics_ = true;
    reset();
    cpu.executeParallelBlock();
    require(cpu.state_.x[0] == 0x77073096 && cpu.state_.pc == returnAddress,
            "shared interpreter produced a different result");
    require(cpu.sharedLeases_ == 1 && cpu.exclusiveLeases_ == 0,
            "hot interpreter block acquired an exclusive lease");
}

static void carryArithmetic() {
    constexpr auto carryWord = [](bool wide, bool sub, bool flags, unsigned d, unsigned n, unsigned m) {
        return 0x1a000000u | (unsigned(wide) << 31) | (unsigned(sub) << 30) |
            (unsigned(flags) << 29) | (m << 16) | (n << 5) | d;
    };
    constexpr uint32_t ret = 0xd65f03c0;
    constexpr struct { unsigned d, n, m; } registers[] = {
        {3, 1, 2}, {1, 1, 2}, {2, 1, 2}, {1, 1, 1}, {31, 1, 2}, {3, 31, 2}, {3, 1, 31}, {3, 31, 31},
    };
    std::vector<uint32_t> code;
    for (bool wide : {false, true}) for (bool sub : {false, true}) for (bool flags : {false, true})
        for (auto [d, n, m] : registers) {
            code.push_back(carryWord(wide, sub, flags, d, n, m));
            code.push_back(ret);
        }
    const size_t mixedStart = code.size();
    code.insert(code.end(), {
        0xb1000484,                             // adds x4,x4,#1
        carryWord(true, false, true, 0, 0, 31), // adcs x0,x0,xzr
        carryWord(false, true, true, 1, 31, 1), // sbcs w1,wzr,w1
        carryWord(true, false, true, 2, 2, 31), // adcs x2,x2,xzr
        carryWord(true, true, false, 3, 3, 31), // sbc x3,x3,xzr (keeps NZCV)
        carryWord(true, false, true, 5, 5, 31), // adcs x5,x5,xzr
        0x9a8690a6,                             // csel x6,x5,x6,ls (after add)
        carryWord(true, true, true, 7, 7, 31),  // sbcs x7,x7,xzr
        0x54000043,                             // b.lo +8 (after sub)
        ret, ret,
    });
    const auto mixedEnd = code.size();
    code.insert(code.end(), {
        0xea040084,                             // ands x4,x4,x4 (sets C=0)
        carryWord(true, true, true, 4, 4, 31),  // sbcs x4,x4,xzr
        ret,
    });
    Cpu cpu;
    const auto base = reinterpret_cast<uint64_t>(code.data());
    cpu.addRegion(base, code.size() * sizeof(uint32_t), Read | Execute);
    auto check = [&](size_t index, bool mixed) {
        const uint64_t pc = base + sizeof(uint32_t) * index;
        auto &block = cpu.findBlock(pc);
        require(mixed || (block.operations.size() == 2 && block.operations[0].opcode == Opcode::AddCarry),
                "carry arithmetic did not decode as AddCarry");
        auto native = NativeBlock::compile(cpu.process_.code, pc, block.operations);
        require(bool(native), "carry arithmetic did not enter the native block");
        const uint64_t inputs[] = {0, 1, 0x7fffffffu, 0x80000000u, 0xffffffffu,
            0x7fffffffffffffffull, 0x8000000000000000ull, UINT64_MAX, 0x3d902236b9a6d273ull};
        for (uint64_t left : inputs) for (uint64_t right : inputs) for (unsigned flags = 0; flags < 16; ++flags) {
            State state{};
            state.pc = pc;
            state.sp = 0x42;
            state.x[0] = right;
            state.x[1] = left;
            state.x[2] = right;
            state.x[3] = ~left;
            state.x[4] = left;
            state.x[5] = right;
            state.x[6] = ~right;
            state.x[7] = left;
            state.x[30] = returnAddress;
            state.nzcv = flags << 28;
            cpu.state_ = state;
            cpu.interpretBlock(block);
            require(native(state, cpu.dataRanges_) && state.x == cpu.state_.x &&
                    state.sp == cpu.state_.sp && state.nzcv == cpu.state_.nzcv && state.pc == cpu.state_.pc,
                    "native carry arithmetic differed from the checked interpreter");
        }
    };
    for (size_t i = 0; i < mixedStart; i += 2) check(i, false);
    check(mixedStart, true);
    check(mixedEnd, true);
}

static void directHostCalls() {
    Cpu cpu;
    struct RunningScope {
        Cpu *previous;
        ~RunningScope() { Cpu::running_ = previous; }
    } scope{std::exchange(Cpu::running_, &cpu)};
    std::array<char, 8192> source, destination;
    source.fill('a');
    destination.fill('b');
    source.back() = '\0';
    const auto src = reinterpret_cast<uint64_t>(source.data());
    const auto dst = reinterpret_cast<uint64_t>(destination.data());
    cpu.addRegion(src, source.size(), Read);
    cpu.addRegion(dst, destination.size(), Read | Write);
    cpu.readable(src, 1);
    cpu.readable(dst, 1);
    cpu.writable(dst, 1);

    const auto copy = cpu.bindHostCall(Cpu::hostCall("_mine_host_arm64_memcpy"));
    const auto move = cpu.bindHostCall(Cpu::hostCall("_mine_host_arm64_memmove"));
    const auto set = cpu.bindHostCall(Cpu::hostCall("_mine_host_arm64_memset"));
    const auto compare = cpu.bindHostCall(Cpu::hostCall("_mine_host_arm64_memcmp"));
    const auto length = cpu.bindHostCall(Cpu::hostCall("_mine_host_arm64_strlen"));
    constexpr uint64_t pc = 0x1000;
    const Operation instructions[] = {{Opcode::BranchRegister, 0xd61f00c0, true}}; // br x6
    auto native = NativeBlock::compile(cpu.process_.code, pc, instructions, &cpu.process_.edges);
    require(bool(native), "host-call predecessor did not compile");
    auto run = [&](uint64_t token, uint64_t first, uint64_t second, size_t count) -> const State & {
        auto &state = cpu.state_;
        state = {};
        state.pc = pc;
        state.chainBudget = 8;
        state.x[0] = first;
        state.x[1] = second;
        state.x[2] = count;
        state.x[6] = token;
        state.x[19] = 0x1234;
        state.x[30] = returnAddress;
        state.nzcv = 0xb0000000;
        require(native(state, cpu.dataRanges_) && state.x[19] == 0x1234 &&
                    state.x[30] == returnAddress && state.nzcv == 0xb0000000,
                "host-call trampoline changed live guest state");
        return state;
    };
    require(run(copy, dst, src, 12).pc == returnAddress && destination[11] == 'a' && destination[12] == 'b',
            "cached copy missed the trampoline or copied the wrong range");
    require(run(set, dst, 'd', 1).pc == returnAddress && destination[0] == 'd',
            "cached set missed the trampoline");
    require(run(move, dst + 1, dst, 12).pc == returnAddress && destination[1] == 'd' && destination[2] == 'a',
            "cached move did not preserve overlapping contents");
    require(run(compare, src, dst, 1).pc == returnAddress && int32_t(cpu.state_.x[0]) < 0,
            "cached compare lost the sign of its return value");
    require(run(compare, 0, 0, 0).pc == returnAddress && cpu.state_.x[0] == 0,
            "zero-length compare touched an argument address");
    require(run(length, src + source.size() - 13, 0, 0).pc == returnAddress && cpu.state_.x[0] == 12,
            "cached strlen did not find the terminator at the end of its mapping");
    require(run(length, src, 0, 0).pc == length && cpu.state_.x[0] == src,
            "long strlen did not defer to the checked dispatcher");
    require(run(copy, dst, src, 4097).pc == copy && destination[0] == 'd',
            "large memory call entered the bounded trampoline");

    cpu.pendingSignals_.store(1);
    require(run(set, dst, 's', 1).pc == set && destination[0] == 'd',
            "memory trampoline ran with a pending signal");
    cpu.pendingSignals_.store(0);
    cpu.asyncCancelEntry_ = pc;
    cpu.cancellationRequested_.store(true);
    require(run(set, dst, 'c', 1).pc == set && destination[0] == 'd',
            "memory trampoline ran with pending asynchronous cancellation");
    cpu.cancellationRequested_.store(false);
    cpu.process_.exclusiveWaiters.store(1);
    require(run(set, dst, 'w', 1).pc == set && destination[0] == 'd',
            "memory trampoline bypassed a waiting execution writer");
    cpu.process_.exclusiveWaiters.store(0);
    cpu.beginReservation(dst, 0, 4);
    require(run(set, dst, 'r', 1).pc == set && destination[0] == 'd',
            "memory trampoline ran with a live reservation");
    cpu.clearExclusive();
    require(run(copy, dst, UINT64_MAX, 1).pc == copy && destination[0] == 'd',
            "unmapped copy source was dereferenced on the trampoline path");
    cpu.removeRegion(dst);
    cpu.addRegion(dst, destination.size(), Read);
    require(run(set, dst, 'm', 1).pc == set && destination[0] == 'd',
            "memory trampoline kept write access after remapping");

    uint64_t mutexSignature = 0x32aaaba7;
    const auto mutexAddress = reinterpret_cast<uint64_t>(&mutexSignature);
    const auto mutex = cpu.bindHostCall(Cpu::hostCall("_mine_host_arm64_mutex"));
    cpu.addRegion(mutexAddress, sizeof(mutexSignature), Read | Write);
    require(run(mutex, 2, mutexAddress, 0).pc == mutex,
            "cold mutex address bypassed the checked dispatcher");
    cpu.runBlock();
    require(cpu.state_.pc == returnAddress && cpu.state_.x[0] == 0,
            "checked dispatcher could not initialize and lock a static mutex");
    require(run(mutex, 3, mutexAddress, 0).pc == returnAddress && cpu.state_.x[0] == 16,
            "native trylock did not return Darwin EBUSY");
    require(run(mutex, 2, mutexAddress, 0).pc == mutex && cpu.state_.x[0] == 2,
            "contended lock did not preserve its operation for the dispatcher");
    require(run(mutex, 4, mutexAddress, 0).pc == returnAddress && cpu.state_.x[0] == 0,
            "native unlock failed");
    require(run(mutex, 2, mutexAddress, 0).pc == returnAddress && cpu.state_.x[0] == 0,
            "warm uncontended lock did not chain");
    require(run(mutex, 4, mutexAddress, 0).pc == returnAddress && cpu.state_.x[0] == 0,
            "warm unlock did not chain");
    require(run(mutex, 1, mutexAddress, 0).pc == mutex,
            "mutex destruction bypassed the checked dispatcher");
    cpu.runBlock();
    require(cpu.state_.pc == returnAddress && cpu.state_.x[0] == 0, "mutex destruction failed");

    const auto requireMutexFault = [&](uint64_t address) {
        require(run(mutex, 2, address, 0).pc == mutex && cpu.state_.x[0] == 2,
                "invalid mutex did not defer to the checked dispatcher");
        try {
            cpu.runBlock();
        } catch (const mine::Error &error) {
            require(error.code == "arm64_data_address", "mutex reported the wrong guest fault");
            return;
        }
        throw std::runtime_error("invalid mutex did not report a guest fault");
    };
    requireMutexFault(8);
    cpu.removeRegion(mutexAddress);
    cpu.addRegion(mutexAddress, sizeof(mutexSignature), Read);
    requireMutexFault(mutexAddress);
}

static void vectorLaneTransfers() {
    Cpu cpu;
    std::array<uint8_t, 64> data;
    const auto address = reinterpret_cast<uint64_t>(data.data());
    cpu.addRegion(address, data.size(), Read | Write);
    cpu.readable(address, 1);
    cpu.writable(address, 1);
    const struct {
        uint32_t word;
        unsigned count, bytes, lane, base, increment;
    } fixtures[] = {
        {0x4dc01fff, 1, 1, 15, 31, 7}, // ld1 {v31.b}[15], [sp], x0
        {0x4dbf5bff, 2, 2, 14, 31, 4}, // st2 {v31.h,v0.h}[7], [sp], #4
        {0x4d40a11f, 3, 4, 8, 8, 0},   // ld3 {v31.s,v0.s,v1.s}[2], [x8]
        {0x4dbfa51f, 4, 8, 8, 8, 32},  // st4 {v31.d,v0.d,v1.d,v2.d}[1], [x8], #32
    };
    constexpr uint64_t pc = 0x1000;
    for (auto fixture : fixtures) for (bool read : {false, true}) {
        const auto word = (fixture.word & ~(1u << 22)) | (unsigned(read) << 22);
        const Operation operations[] = {{Opcode::VectorLaneStructure, word, false},
                                        {Opcode::Branch, 0x14000001, true}};
        auto native = NativeBlock::compile(cpu.process_.code, pc, operations);
        require(bool(native), "vector lane transfer did not compile");
        State state{};
        state.pc = pc;
        state.nzcv = 0xa0000000;
        state.fpsr = 0x08000010;
        state.x[0] = 7;
        auto base = [&](State &s) -> uint64_t & {
            return fixture.base == 31 ? s.sp : s.x[fixture.base];
        };
        base(state) = address;
        for (unsigned i = 0; i < data.size(); ++i) data[i] = uint8_t(i + 192);
        for (unsigned i = 0; i < state.v.size(); ++i)
            state.v[i] = {0x1234567801020304ull + i, 0x8877665511223300ull + i};
        const auto initial = state;
        const auto initialData = data;
        auto expected = state;
        auto expectedData = data;
        base(expected) += fixture.increment;
        for (unsigned i = 0; i < fixture.count; ++i) {
            auto *reg = reinterpret_cast<uint8_t *>(expected.v[(31 + i) % 32].data()) + fixture.lane;
            auto *value = expectedData.data() + i * fixture.bytes;
            if (read) std::memcpy(reg, value, fixture.bytes);
            else std::memcpy(value, reg, fixture.bytes);
        }
        require(native(state, cpu.dataRanges_) && state.pc == pc + 8 && state.v == expected.v &&
                    state.x == expected.x && state.sp == expected.sp && state.nzcv == expected.nzcv &&
                    state.fpsr == expected.fpsr && data == expectedData,
                "vector lane transfer changed another lane or produced wrong writeback");

        data = initialData;
        state = initial;
        base(state) = address + data.size() - fixture.count * fixture.bytes + 1;
        const auto guarded = state;
        require(!native(state, cpu.dataRanges_) && state.pc == pc && state.blockStart == pc &&
                    state.v == guarded.v && state.x == guarded.x && state.sp == guarded.sp &&
                    data == initialData,
                "failed vector lane transfer partially changed guest state");
        if (!read) {
            state = initial;
            cpu.beginReservation(address, 0, 4);
            const bool completed = native(state, cpu.dataRanges_);
            cpu.clearExclusive();
            require(!completed && state.pc == pc && state.v == initial.v && state.x == initial.x &&
                        state.sp == initial.sp && data == initialData,
                    "vector lane store bypassed a live reservation");
        }
    }

    const Operation hints[] = {{Opcode::LoadLiteral, 0xd8000000, false},
                               {Opcode::LoadStore, 0xf9800021, false},
                               {Opcode::LoadStore, 0xf8a26821, false},
                               {Opcode::LoadStore, 0xf89ff100, false},
                               {Opcode::Branch, 0x14000001, true}};
    auto native = NativeBlock::compile(cpu.process_.code, pc, hints);
    State state{};
    state.x[1] = UINT64_MAX;
    state.x[2] = 0xab;
    state.x[8] = 8;
    const auto registers = state.x;
    require(bool(native) && native(state, DataRanges{}) && state.pc == pc + sizeof(uint32_t) * std::size(hints) &&
                state.x == registers,
            "prefetch hints did not chain over unvalidated addresses");
}

static void indexedVectorMultiply() {
    constexpr uint32_t opcodes[] = {0x4f008000, 0x6f000000, 0x6f004000}; // MUL, MLA, MLS
    constexpr uint64_t pc = 0x1000;
    NativeCodeCache cache;
    uint64_t seed = 0x1473390aa51b4003;
    auto random = [&] {
        seed ^= seed << 13;
        seed ^= seed >> 7;
        seed ^= seed << 17;
        return seed;
    };
    for (unsigned bits : {16u, 32u}) {
        if (bits == 32 && !__builtin_cpu_supports("sse4.1")) continue;
        const unsigned size = bits == 16 ? 1 : 2;
        const unsigned lanes = 128 / bits;
        const uint64_t mask = (uint64_t{1} << bits) - 1;
        for (unsigned lane = 0; lane < lanes; ++lane)
        for (unsigned kind = 0; kind < std::size(opcodes); ++kind)
        for (unsigned alias = 0; alias < 4; ++alias) {
            const unsigned left = 13, right = alias == 3 ? left : (bits == 16 ? 15 : 29);
            const unsigned target = alias == 2 ? right : (alias ? left : 7);
            const uint32_t index = bits == 16 ? ((lane & 3) << 20) | ((lane >> 2) << 11)
                                               : ((lane & 1) << 21) | ((lane >> 1) << 11);
            const uint32_t word = opcodes[kind] | (size << 22) | index | (right << 16) | (left << 5) | target;
            const Operation operations[] = {{Opcode::VectorIndexedMultiply, word, false},
                                            {Opcode::Branch, 0x14000001, true}};
            auto native = NativeBlock::compile(cache, pc, operations);
            require(bool(native), "indexed multiply did not compile");
            for (unsigned trial = 0; trial < 16; ++trial) {
                State state{};
                state.pc = pc;
                state.nzcv = 0xa0000000;
                state.fpsr = 0x08000010;
                for (auto &value : state.v) value = {random(), random()};
                auto laneAt = [&](unsigned reg, unsigned index) {
                    return (state.v[reg][index * bits / 64] >> (index * bits % 64)) & mask;
                };
                const uint64_t scalar = laneAt(right, lane);
                auto expected = state.v;
                expected[target] = {};
                for (unsigned i = 0; i < lanes; ++i) {
                    const uint64_t product = laneAt(left, i) * scalar;
                    const uint64_t accumulator = laneAt(target, i);
                    const uint64_t value = kind == 0 ? product :
                                           kind == 1 ? accumulator + product : accumulator - product;
                    expected[target][i * bits / 64] |= (value & mask) << (i * bits % 64);
                }
                require(native(state, DataRanges{}) && state.pc == pc + 8 && state.v == expected &&
                            state.nzcv == 0xa0000000 && state.fpsr == 0x08000010,
                        "indexed multiply used the wrong lane or accumulator");
            }
        }
    }
}

static void bitfieldMerge() {
    std::vector<uint32_t> code;
    constexpr std::pair<unsigned, unsigned> registers[] = {{21, 22}, {21, 21}, {31, 22}, {21, 31}, {31, 31}};
    for (bool wide : {false, true}) {
        const unsigned bits = wide ? 64 : 32;
        for (unsigned rotate = 0; rotate < bits; ++rotate) for (unsigned end = 0; end < bits; ++end)
        for (const auto &[source, dest] : registers) {
            code.push_back((wide ? 0xb3400000u : 0x33000000u) | (rotate << 16) | (end << 10) |
                           (source << 5) | dest);
            code.push_back(0xd65f03c0); // ret
        }
    }
    Cpu cpu;
    const auto base = reinterpret_cast<uint64_t>(code.data());
    cpu.addRegion(base, code.size() * sizeof(uint32_t), Read | Execute);
    constexpr uint64_t patterns[] = {0x8b5d793ea179c4d3, 0x2d381f6d80e4528c, 0, UINT64_MAX};
    for (size_t i = 0; i < code.size(); i += 2) {
        const uint64_t pc = base + i * sizeof(uint32_t);
        const auto &operations = cpu.findBlock(pc).operations;
        require(operations.size() == 2 && operations.front().opcode == Opcode::Bitfield,
                "bitfield merge fixture did not decode as BFM");
        auto native = NativeBlock::compile(cpu.process_.code, pc, operations);
        require(bool(native), "bitfield merge did not compile");
        const uint32_t word = code[i];
        const unsigned bits = word >> 31 ? 64 : 32, start = word >> 16 & 63, end = word >> 10 & 63;
        const unsigned source = word >> 5 & 31, dest = word & 31;
        const unsigned skip = end >= start ? start : 0, lsb = end >= start ? 0 : bits - start;
        const unsigned width = end - skip + 1;
        const uint64_t field = width == 64 ? UINT64_MAX : (uint64_t{1} << width) - 1;
        for (unsigned seed = 0; seed < std::size(patterns); ++seed) {
            State state{};
            state.pc = pc;
            state.x[21] = patterns[seed];
            state.x[22] = patterns[(seed + 1) % std::size(patterns)];
            state.x[30] = returnAddress;
            state.sp = 0x23456;
            state.nzcv = 0xb0000000;
            state.fpsr = 0x08000010;
            cpu.state_ = state;
            cpu.interpretBlock(cpu.findBlock(pc));
            auto expected = state.x;
            if (dest != 31) {
                const uint64_t value = source == 31 ? 0 : state.x[source];
                uint64_t merged = (expected[dest] & ~(field << lsb)) | ((value >> skip & field) << lsb);
                expected[dest] = bits == 32 ? uint32_t(merged) : merged;
            }
            require(native(state, DataRanges{}) && state.pc == returnAddress && state.pc == cpu.state_.pc &&
                    state.x == expected && state.x == cpu.state_.x && state.sp == cpu.state_.sp &&
                    state.nzcv == 0xb0000000 && state.nzcv == cpu.state_.nzcv &&
                    state.fpsr == 0x08000010 && state.fpsr == cpu.state_.fpsr,
                    "bitfield merge native, interpreter or independent field result differed");
        }
    }
}

static void vectorBitSelect() {
    struct Registers { unsigned left, right, dest; };
    constexpr Registers registers[] = {{15, 31, 7}, {7, 31, 7}, {15, 7, 7}, {15, 15, 7}, {7, 7, 7}};
    std::vector<uint32_t> code;
    for (bool wide : {false, true}) for (unsigned variant : {1u, 2u, 3u})
    for (const auto &[left, right, dest] : registers) {
        code.push_back(0x2e201c00u | (unsigned(wide) << 30) | (variant << 22) |
                       (right << 16) | (left << 5) | dest);
        code.push_back(0xd65f03c0); // ret
    }
    Cpu cpu;
    const auto base = reinterpret_cast<uint64_t>(code.data());
    cpu.addRegion(base, code.size() * sizeof(uint32_t), Read | Execute);
    uint64_t random = 0xf06941ad7316c8eb;
    const auto next = [&] {
        random ^= random << 13;
        random ^= random >> 7;
        random ^= random << 17;
        return random;
    };
    for (size_t i = 0; i < code.size(); i += 2) {
        const uint64_t pc = base + i * sizeof(uint32_t);
        auto &block = cpu.findBlock(pc);
        require(block.operations.size() == 2 && block.operations.front().opcode == Opcode::VectorInsertBits,
                "bit selection did not decode as BSL/BIT/BIF");
        auto native = NativeBlock::compile(cpu.process_.code, pc, block.operations);
        require(bool(native), "bit selection did not compile");
        const uint32_t word = code[i];
        const unsigned left = word >> 5 & 31, right = word >> 16 & 31, dest = word & 31;
        const unsigned variant = word >> 22 & 3, halves = word & (1u << 30) ? 2 : 1;
        const unsigned mask = variant == 1 ? dest : right;
        const unsigned chosen = variant == 3 ? dest : left;
        const unsigned other = variant == 1 ? right : variant == 2 ? dest : left;
        for (unsigned seed = 0; seed < 64; ++seed) {
            State state{};
            state.pc = pc;
            state.x[30] = returnAddress;
            state.nzcv = 0xb0000000;
            state.fpsr = 0x08000010;
            for (auto &vector : state.v) vector = {next(), next()};
            auto expected = state.v;
            expected[dest] = {};
            for (unsigned half = 0; half < halves; ++half) {
                // BIF selects the source when the mask bit is false.
                const uint64_t a = state.v[chosen][half];
                const uint64_t b = state.v[other][half];
                const uint64_t select = state.v[mask][half];
                expected[dest][half] = (a & select) | (b & ~select);
            }
            cpu.state_ = state;
            cpu.interpretBlock(block);
            require(native(state, DataRanges{}) && state.pc == returnAddress && state.pc == cpu.state_.pc &&
                    state.v == expected && state.v == cpu.state_.v &&
                    state.nzcv == 0xb0000000 && state.nzcv == cpu.state_.nzcv &&
                    state.fpsr == 0x08000010 && state.fpsr == cpu.state_.fpsr,
                    "bit selection differed in its mask, overlap, high half or flags");
        }
    }
}

static void scalarImmediatesAndExtract() {
    std::vector<uint32_t> code;
    const auto emit = [&](uint32_t word) {
        code.push_back(word);
        code.push_back(0xd65f03c0); // ret
    };
    struct Registers { unsigned left, right, dest; };
    constexpr Registers registers[] = {
        {21, 22, 7}, {21, 22, 21}, {21, 22, 22}, {21, 21, 7}, {21, 21, 21},
        {31, 22, 7}, {21, 31, 7}, {31, 31, 7}, {21, 22, 31}
    };
    for (bool wide : {false, true}) {
        for (unsigned imm = 0; imm < 256; ++imm)
            emit(0x1e201000u | (unsigned(wide) << 22) | (imm << 13) | (imm & 31));
    }
    const size_t extractStart = code.size();
    for (bool wide : {false, true})
        for (unsigned amount = 0; amount < (wide ? 64 : 32); ++amount)
            for (const auto &[left, right, dest] : registers)
                emit(0x13800000u | (wide ? 0x80400000u : 0u) | (right << 16) |
                     (amount << 10) | (left << 5) | dest);
    const size_t invalidStart = code.size();
    emit(0x1380801fu); // EXTR WZR with a reserved shift of 32
    emit(0x9380001fu); // EXTR XZR with N != sf
    emit(0x1ea01000u); // FMOV with a reserved floating type
    Cpu cpu;
    const auto base = reinterpret_cast<uint64_t>(code.data());
    cpu.addRegion(base, code.size() * sizeof(uint32_t), Read | Execute);
    for (size_t i = 0; i < invalidStart; i += 2) {
        const bool extract = i >= extractStart;
        const uint32_t word = code[i];
        const bool wide = word >> 22 & 1;
        const unsigned dest = word & 31;
        const auto pc = base + i * sizeof(uint32_t);
        auto &block = cpu.findBlock(pc);
        require(block.operations.size() == 2 &&
                block.operations.front().opcode == (extract ? Opcode::Extract : Opcode::FloatingImmediate),
                "scalar immediate or extract did not use the expected decoder opcode");
        auto native = NativeBlock::compile(cpu.process_.code, pc, block.operations);
        require(bool(native), "scalar immediate or extract did not compile");
        State state{};
        state.pc = pc;
        state.sp = 0x23456;
        state.x.fill(0x53f95d4b0834cf3full);
        state.x[22] = ~state.x[21];
        state.x[30] = returnAddress;
        state.v.fill({UINT64_MAX, UINT64_MAX});
        state.nzcv = 0xb0000000;
        state.fpsr = 0x08000010;
        state.fpcr = 0x01400000;
        auto expected = state;
        if (!extract) {
            const unsigned imm = word >> 13 & 255;
            const int power = imm >> 4 & 7;
            const int exponent = power >= 4 ? power - 7 : power + 1;
            const auto value = std::ldexp(double(16 + (imm & 15)), exponent - 4);
            const auto signedValue = imm & 128 ? -value : value;
            expected.v[dest] = {wide ? std::bit_cast<uint64_t>(signedValue) :
                                      std::bit_cast<uint32_t>(float(signedValue)), 0};
        } else if (dest != 31) {
            const unsigned left = word >> 5 & 31, right = word >> 16 & 31;
            const unsigned amount = word >> 10 & 63, bits = wide ? 64 : 32;
            const auto reg = [&](unsigned index) { return index == 31 ? 0 : state.x[index]; };
            const uint64_t mask = wide ? UINT64_MAX : UINT32_MAX;
            const auto joined = (__uint128_t(reg(left) & mask) << bits) | (reg(right) & mask);
            expected.x[dest] = uint64_t(joined >> amount) & mask;
        }
        cpu.state_ = state;
        cpu.interpretBlock(block);
        require(native(state, DataRanges{}) && state.pc == returnAddress && state.pc == cpu.state_.pc &&
                state.x == expected.x && state.x == cpu.state_.x && state.v == expected.v &&
                state.v == cpu.state_.v && state.sp == expected.sp && state.sp == cpu.state_.sp &&
                state.nzcv == expected.nzcv && state.nzcv == cpu.state_.nzcv &&
                state.fpsr == expected.fpsr && state.fpsr == cpu.state_.fpsr &&
                state.fpcr == expected.fpcr && state.fpcr == cpu.state_.fpcr,
                "scalar immediate or extract differed in result, zero extension, aliases or flags");
    }
    for (size_t i = invalidStart; i < code.size(); i += 2) {
        const auto pc = base + i * sizeof(uint32_t);
        auto &block = cpu.findBlock(pc);
        require(!NativeBlock::compile(cpu.process_.code, pc, block.operations),
                "reserved scalar immediate or extract compiled");
        cpu.state_.pc = pc;
        try {
            cpu.interpretBlock(block);
        } catch (const mine::Error &error) {
            require(error.code == "arm64_instruction", "reserved instruction reported the wrong guest fault");
            continue;
        }
        throw std::runtime_error("reserved scalar immediate or extract did not fault");
    }
}

static void floatingAbsoluteDifferenceAndConversion() {
    struct Difference { uint32_t base; unsigned bits, lanes; };
    constexpr Difference differences[] = {
        {0x7ea0d400u, 32, 1}, {0x7ee0d400u, 64, 1},
        {0x2ea0d400u, 32, 2}, {0x6ea0d400u, 32, 4}, {0x6ee0d400u, 64, 2}
    };
    const double inf = std::numeric_limits<double>::infinity();
    const double nan = std::bit_cast<double>(0xfff8000000001234ull);
    const double signal = std::bit_cast<double>(0x7ff0000000005678ull);
    const double inputs[] = {
        0., -0., 3.75, -3.75, 0.875, -0.875, 0x1p-148, -0x1p-148,
        0x1p24, 0x1p24 + 1, -0x1p31, std::nextafter(-0x1p31, -inf), -0x1p31 - 1,
        std::nextafter(0x1p31, -inf), 0x1p31, -0x1p63, std::nextafter(-0x1p63, -inf),
        std::nextafter(0x1p63, -inf), 0x1p63, -inf, inf, nan, signal
    };
    const auto compile = [](Cpu &cpu, const std::array<uint32_t, 2> &code, Opcode opcode) {
        const auto pc = reinterpret_cast<uint64_t>(code.data());
        cpu.addRegion(pc, sizeof(code), Read | Execute);
        auto &block = cpu.findBlock(pc);
        require(block.operations.size() == 2 && block.operations.front().opcode == opcode,
                "floating hot path decoded to the wrong operation");
        auto result = NativeBlock::compile(cpu.process_.code, pc, block.operations);
        require(bool(result), "floating hot path did not compile");
        return result;
    };
    const auto compare = [](Cpu &cpu, const NativeBlock &native, State &state, const State &expected) {
        cpu.state_ = state;
        cpu.interpretBlock(cpu.findBlock(state.pc));
        require(native(state, DataRanges{}) && state.pc == returnAddress && state.pc == cpu.state_.pc &&
                state.x == expected.x && state.x == cpu.state_.x && state.sp == expected.sp &&
                state.sp == cpu.state_.sp && state.v == expected.v && state.v == cpu.state_.v &&
                state.nzcv == expected.nzcv && state.nzcv == cpu.state_.nzcv &&
                state.fpsr == expected.fpsr && state.fpsr == cpu.state_.fpsr &&
                state.fpcr == expected.fpcr && state.fpcr == cpu.state_.fpcr,
                "floating hot path differed in its result, inactive lanes or flags");
    };
    for (const auto &[base, bits, lanes] : differences) for (unsigned dest : {5u, 7u, 9u}) {
        const std::array<uint32_t, 2> code{base | (9u << 16) | (7u << 5) | dest, 0xd65f03c0};
        Cpu cpu;
        const auto native = compile(cpu, code, Opcode::FloatingAbsDifference);
        for (unsigned i = 0; i < std::size(inputs); ++i) {
            State state{};
            state.pc = reinterpret_cast<uint64_t>(code.data());
            state.x[30] = returnAddress;
            state.v.fill({UINT64_MAX, UINT64_MAX});
            state.nzcv = 0xa0000000;
            state.fpsr = 0x08000015;
            state.fpcr = 0x01400000;
            std::array<uint64_t, 2> result{};
            const auto writeLane = [](auto &vector, unsigned bits, unsigned lane, uint64_t value) {
                const unsigned bit = (lane * bits) % 64, half = lane * bits / 64;
                const uint64_t mask = bits == 64 ? UINT64_MAX : UINT32_MAX;
                vector[half] = (vector[half] & ~(mask << bit)) | (value << bit);
            };
            for (unsigned lane = 0; lane < lanes; ++lane) {
                const double a = inputs[(i + lane) % std::size(inputs)];
                const double b = inputs[(i * 3 + lane + 3) % std::size(inputs)];
                if (bits == 64) {
                    writeLane(state.v[7], bits, lane, std::bit_cast<uint64_t>(a));
                    writeLane(state.v[9], bits, lane, std::bit_cast<uint64_t>(b));
                    writeLane(result, bits, lane, std::bit_cast<uint64_t>(std::fabs(a - b)));
                } else {
                    const float x = float(a), y = float(b);
                    writeLane(state.v[7], bits, lane, std::bit_cast<uint32_t>(x));
                    writeLane(state.v[9], bits, lane, std::bit_cast<uint32_t>(y));
                    writeLane(result, bits, lane, std::bit_cast<uint32_t>(std::fabs(x - y)));
                }
            }
            auto expected = state;
            expected.v[dest] = result;
            compare(cpu, native, state, expected);
        }
    }
    for (bool fp64 : {false, true}) for (bool integer64 : {false, true}) for (unsigned dest : {7u, 31u}) {
        const std::array<uint32_t, 2> code{0x1e380000u | (uint32_t(fp64) << 22) |
            (uint32_t(integer64) << 31) | (9u << 5) | dest, 0xd65f03c0};
        Cpu cpu;
        const auto native = compile(cpu, code, Opcode::FloatingConvert);
        for (unsigned i = 0; i < std::size(inputs); ++i) {
            State state{};
            state.pc = reinterpret_cast<uint64_t>(code.data());
            state.x.fill(UINT64_MAX);
            state.x[30] = returnAddress;
            state.sp = 0x98760;
            state.nzcv = 0xb0000000;
            state.fpsr = 0x08000004 | (i % 3 == 1 ? 16 : i % 3 == 2 ? 1 : 0);
            state.fpcr = 0x01400000;
            const double value = inputs[i];
            const float single = float(value);
            state.v[9] = {fp64 ? std::bit_cast<uint64_t>(value) :
                                  0x5a5a5a5a00000000ull | std::bit_cast<uint32_t>(single), UINT64_MAX};
            auto expected = state;
            const long double original = fp64 ? value : single;
            const long double bound = integer64 ? 0x1p63L : 0x1p31L;
            const long double rounded = std::trunc(original);
            uint64_t output = 0;
            if (std::isnan(rounded)) expected.fpsr |= 1;
            else if (rounded < -bound || rounded >= bound) {
                output = rounded < 0 ? (integer64 ? uint64_t{1} << 63 : uint64_t{1} << 31) :
                                       (integer64 ? INT64_MAX : INT32_MAX);
                expected.fpsr |= 1;
            } else {
                output = uint64_t(int64_t(rounded));
                if (rounded != original) expected.fpsr |= 16;
            }
            if (dest != 31) expected.x[dest] = integer64 ? output : uint32_t(output);
            compare(cpu, native, state, expected);
        }
    }
}

static void authenticatedNativeEdges() {
    Cpu cpu;
    cpu.enablePointerAuthentication();
    struct RestoreCpu {
        Cpu *previous;
        ~RestoreCpu() { Cpu::running_ = previous; }
    } restore{std::exchange(Cpu::running_, &cpu)};
    constexpr uint64_t pc = 0x1000, destination = 0x3000, modifier = 0x45a39;
    constexpr Operation branch[] = {{Opcode::BranchRegister, 0xd73f08c7, true}}; // BLRAA x6,x7
    auto nativeBranch = NativeBlock::compile(cpu.process_.code, pc, branch, nullptr, true);
    require(bool(nativeBranch), "authenticated branch did not lower");
    State state{};
    state.x[6] = cpu.signPointer(0, destination, modifier);
    state.x[7] = modifier;
    require(nativeBranch(state, DataRanges{}) && state.pc == destination && state.x[30] == pc + 4,
            "authenticated native branch did not preserve target and link");
    state.x[6] ^= uint64_t{1} << 48;
    state.x[30] = returnAddress;
    require(!nativeBranch(state, DataRanges{}) && state.pc == pc && state.x[30] == returnAddress,
            "failed native branch authentication changed the link register");

    constexpr Operation load[] = {{Opcode::LoadAuth, 0xf8fffc20, false},   // LDRAB x0,[x1,#-8]!
                                  {Opcode::BranchRegister, 0xd65f03c0, true}};
    auto nativeLoad = NativeBlock::compile(cpu.process_.code, pc, load, nullptr, true);
    require(bool(nativeLoad), "authenticated load did not lower");
    const uint64_t data[] = {2837, 9345};
    const auto address = reinterpret_cast<uint64_t>(data);
    DataRanges ranges{};
    ranges.read[0] = {address, address + sizeof(data)};
    const auto base = cpu.signPointer(3, address + sizeof(data[0]), 0);
    state.x[1] = base;
    require(nativeLoad(state, ranges) && state.pc == returnAddress && state.x[0] == data[0] && state.x[1] == address,
            "native authenticated load did not load or write back the authenticated address");
    state.x[0] = 17;
    state.x[1] = base ^ (uint64_t{1} << 48);
    require(!nativeLoad(state, ranges) && state.pc == pc && state.x[0] == 17 &&
                state.x[1] == (base ^ (uint64_t{1} << 48)),
            "failed native load authentication changed a register");
}

static void signalAtHostCallBoundary() {
    const uint32_t code[] = {
        0xd63f03c0, 0xd65f03c0, // blr x30; ret
        0xd61f00a0, 0xd65f03c0, // br x5; ret
        0xf9401849,             // ldr x9,[x2,#48]  (uc_mcontext)
        0xf940892a,             // ldr x10,[x9,#272] (interrupted PC)
        0xf940812b,             // ldr x11,[x9,#256] (incoming LR)
        0xf940092c,             // ldr x12,[x9,#16]  (interrupted x0)
        0xa9002d8a,             // stp x10,x11,[x12]
        0xf940098d, 0xb400004d, // ldr x13,[x12,#16]; cbz x13,ret
        0xf900892d, 0xd65f03c0  // str x13,[x9,#272]; ret
    };
    struct Record { uint64_t pc, lr, replacement; } seen{};
    alignas(16) std::array<std::byte, 4096> stack{};
    const auto base = reinterpret_cast<uint64_t>(code);
    const auto stackBase = reinterpret_cast<uint64_t>(stack.data());
    constexpr unsigned signal = 30; // Darwin SIGUSR1.
    constexpr uint32_t bit = uint32_t{1} << (signal - 1);
    struct RestoreMask {
        uint32_t previous = 0;
        ~RestoreMask() { mine::guest_signal_mask(3, &previous, nullptr); }
    } restore;
    require(!mine::guest_signal_mask(2, &bit, &restore.previous), "could not unblock fixture signal");
    for (bool native : {false, true}) {
        Cpu cpu;
        cpu.jit_ = false;
        cpu.addRegion(base, sizeof(code), Read | Execute);
        cpu.addRegion(stackBase, stack.size(), Read | Write);
        cpu.addRegion(reinterpret_cast<uint64_t>(&seen), sizeof(seen), Read | Write);
        cpu.setStack(stackBase + stack.size());
        cpu.process_.signalActions[signal] = {reinterpret_cast<void (*)(int)>(base + 16), 0, 0x40};
        const auto token = cpu.bindHostCall(+[](Cpu &, State &s) { ++s.x[6]; });
        for (bool link : {false, true}) {
            const uint64_t site = base + (link ? 0 : 8);
            const uint64_t lr = link ? token : base + 12;
            const uint64_t returnPC = link ? site + 4 : lr;
            if (native) {
                auto &block = cpu.findBlock(site);
                auto compiled = NativeBlock::compile(cpu.process_.code, site, block.operations);
                require(bool(compiled), "host-site branch did not lower");
                block.native.swap(compiled);
            }
            for (unsigned mode = 0; mode < 3; ++mode) {
                const bool redirect = mode == 1, masked = mode == 2;
                seen = {0, 0, redirect ? base + 12 : 0};
                cpu.state_ = {};
                cpu.state_.pc = site;
                cpu.state_.sp = stackBase + stack.size();
                cpu.state_.x[0] = reinterpret_cast<uint64_t>(&seen);
                cpu.state_.x[5] = token;
                cpu.state_.x[30] = lr;
                cpu.runBlock();
                require(cpu.state_.pc == token && cpu.state_.x[30] == returnPC,
                        "fixture did not reach synthetic host target");
                if (masked) require(!mine::guest_signal_mask(1, &bit, nullptr), "could not block fixture signal");
                cpu.pendingSignals_.store(bit, std::memory_order_release);
                cpu.runBlock();
                if (masked) {
                    require(cpu.pendingSignals_.exchange(0) == bit && seen.pc == 0 &&
                            cpu.state_.pc == returnPC && cpu.state_.x[6] == 1,
                            "masked pending signal prevented the adapter from completing");
                    require(!mine::guest_signal_mask(2, &bit, nullptr), "could not unblock fixture signal");
                    continue;
                }
                require(seen.pc == site && seen.lr == lr && cpu.state_.x[6] == 0,
                        "handler did not see pre-branch guest context");
                require(cpu.state_.pc == (redirect ? seen.replacement : site) && cpu.state_.x[30] == lr,
                        "handler-selected PC was not preserved");
                if (!redirect) {
                    cpu.runBlock();
                    cpu.runBlock();
                    require(cpu.state_.pc == returnPC && cpu.state_.x[6] == 1,
                            "returning handler did not replay the pending branch exactly once");
                }
            }
        }
    }
}

static uint64_t referenceVariableShift(uint64_t lane, unsigned bits, int shift, bool sign, bool round) {
    const __int128 modulus = __int128{1} << bits;
    if (shift >= 0) return shift < int(bits) ? uint64_t((lane << shift) & uint64_t(modulus - 1)) : 0;
    const __int128 divisor = __int128{1} << std::min(-shift, 65);
    __int128 value = sign && lane >= modulus / 2 ? lane - modulus : __int128(lane);
    if (round) value += divisor / 2;
    const __int128 quotient = value / divisor - (value % divisor < 0);
    return uint64_t(quotient) & uint64_t(modulus - 1);
}

static std::pair<unsigned, unsigned> variableVectorShifts() {
    constexpr unsigned left = 31, right = 17, separate = 7;
    std::array<uint32_t, 8 * 2 * 2 * 5 * 2> code{};
    unsigned words = 0, checks = 0, nativeChecks = 0;
    Cpu cpu;
    cpu.jit_ = false;
    cpu.addRegion(reinterpret_cast<uint64_t>(code.data()), sizeof(code), Read | Execute);
    uint64_t random = 0xc95d43686c926f5bull;
    for (unsigned size = 0; size < 4; ++size) for (unsigned form = 0; form < 3; ++form) {
        const bool scalar = form == 2, wide = form == 1;
        if ((scalar && size != 3) || (!form && size == 3)) continue;
        const unsigned bits = 8u << size;
        const uint64_t mask = UINT64_MAX >> (64 - bits);
        const uint64_t boundary[] = {0, 1, mask >> 1, (mask >> 1) + 1, mask - 1, mask};
        for (bool sign : {false, true}) for (bool round : {false, true}) for (unsigned alias = 0; alias < 5; ++alias) {
            const unsigned count = alias >= 3 ? left : right;
            const unsigned target = alias == 1 || alias == 4 ? left : alias == 2 ? right : separate;
            const uint32_t word = (scalar ? 0x5e204400u : 0x0e204400u) | (unsigned(wide) << 30) |
                                  (unsigned(!sign) << 29) | (size << 22) | (count << 16) |
                                  (unsigned(round) << 12) | (left << 5) | target;
            const auto entry = reinterpret_cast<uint64_t>(code.data() + words);
            code[words++] = word;
            code[words++] = 0xd65f03c0; // RET
            const bool supportsNative = round && (size == 1 || size == 2) && __builtin_cpu_supports("avx2");
            const Operation operations[] = {{Opcode::VectorShift, word, false},
                                            {Opcode::BranchRegister, 0xd65f03c0, true}};
            auto native = supportsNative ? NativeBlock::compile(cpu.process_.code, entry, operations) : NativeBlock{};
            require(!supportsNative || bool(native), "rounded halfword/dword SIMD shift did not lower");
            for (unsigned trial = 0; trial < 8 * 256; ++trial) {
                State input{};
                input.pc = entry;
                input.x[30] = returnAddress;
                input.nzcv = 0xb0000000u;
                input.fpcr = 0x00c00000u;
                input.fpsr = 0x08000010u;
                input.v[target] = {UINT64_MAX, UINT64_MAX};
                for (unsigned half = 0; half < 2; ++half) for (unsigned offset = 0; offset < 64; offset += bits) {
                    random ^= random << 13;
                    random ^= random >> 7;
                    random ^= random << 17;
                    const unsigned sample = (trial / 256 + half + offset / bits) & 7;
                    const uint64_t lane = sample < std::size(boundary) ? boundary[sample] : random & mask;
                    const uint8_t shift = uint8_t(trial + 17 * half + 37 * offset / bits);
                    input.v[left][half] = (input.v[left][half] & ~(mask << offset)) | (lane << offset);
                    const uint64_t countLane = ((~random & mask) & ~255ull) | shift;
                    input.v[count][half] = (input.v[count][half] & ~(mask << offset)) | (countLane << offset);
                }
                State expected = input;
                expected.v[target] = {};
                for (unsigned half = 0; half < (wide ? 2u : 1u); ++half) for (unsigned offset = 0; offset < 64; offset += bits) {
                    const uint64_t lane = (input.v[left][half] >> offset) & mask;
                    const int raw = (input.v[count][half] >> offset) & 255;
                    const int shift = raw < 128 ? raw : raw - 256;
                    expected.v[target][half] |= referenceVariableShift(lane, bits, shift, sign, round) << offset;
                }
                cpu.state_ = input;
                cpu.runBlock();
                require(cpu.state_.pc == returnAddress && cpu.state_.v == expected.v && cpu.state_.x == expected.x &&
                        cpu.state_.nzcv == input.nzcv && cpu.state_.fpcr == input.fpcr && cpu.state_.fpsr == input.fpsr,
                        "variable SIMD shift diverged from the independent arithmetic oracle");
                ++checks;
                if (native) {
                    require(native(input, DataRanges{}) && input.pc == returnAddress && input.v == expected.v &&
                            input.x == expected.x && input.nzcv == expected.nzcv && input.fpcr == expected.fpcr &&
                            input.fpsr == expected.fpsr,
                            "native rounded SIMD shift diverged from the independent arithmetic oracle");
                    ++nativeChecks;
                }
            }
        }
    }
    return {checks, nativeChecks};
}

static void vectorMinMaxAcrossLanes() {
    EdgeFixture f;
    f.code[9] = 0xd65f03c0; // ret
    for (bool wide : {false, true})
    for (unsigned size = 0; size < (wide ? 3u : 2u); ++size)
    for (bool unsignedLanes : {false, true})
    for (bool minimum : {false, true}) {
        constexpr unsigned source = 5;
        const unsigned bits = 8u << size;
        const uint64_t sign = uint64_t{1} << (bits - 1);
        f.code[8] = 0x0e30a800 | (uint32_t(wide) << 30) | (uint32_t(unsignedLanes) << 29) |
                    (size << 22) | (uint32_t(minimum) << 16) | (source << 5) | source;
        f.cpu.invalidateTranslations(f.address(8), sizeof(uint32_t));
        f.reset(8);
        const uint64_t mask = (sign << 1) - 1;
        // The upper half contains the unsigned maximum and signed maximum.
        f.cpu.state_.v[source] = {1 | (sign << bits), mask | ((sign - 1) << bits)};
        f.cpu.runBlock();
        const uint64_t expected = unsignedLanes ? (minimum ? uint64_t(size == 2) : wide ? mask : sign)
                                                 : (minimum ? sign : wide ? sign - 1 : 1);
        require(f.cpu.state_.v[source] == std::array<uint64_t, 2>{expected, 0},
                "SIMD min/max reduction selected the wrong lane or left stale upper bits");
        require(f.cpu.state_.nzcv == 0xb0000000, "SIMD min/max reduction changed NZCV");
    }
}

int main() {
    try {
        alignas(16) std::array<uint32_t, 48> code{};
        // A tiny ordinary predecessor jumps to a separately compiled SWPAL.
        code[0] = 0x14000010;   // b +64
        code[16] = 0xf8e18002; // swpal x1,x2,[x0]
        code[17] = 0xd65f03c0; // ret
        // The unaffected control edge jumps to an ordinary integer block.
        code[1] = 0x1400001f;  // b +124
        code[32] = 0x91000463; // add x3,x3,#1
        code[33] = 0xd65f03c0; // ret
        Cpu cpu;
        alignas(16) uint64_t value = 17;
        const auto base = reinterpret_cast<uint64_t>(code.data());
        const auto data = reinterpret_cast<uint64_t>(&value);
        cpu.addRegion(base, sizeof(code), Read | Execute);
        cpu.addRegion(data, sizeof(value), Read | Write);
        cpu.readable(data, sizeof(value));
        cpu.writable(data, sizeof(value));
        const auto reset = [&](uint64_t pc) {
            cpu.state_ = {};
            cpu.state_.pc = pc;
            cpu.state_.x[0] = data;
            cpu.state_.x[1] = 29;
            cpu.state_.x[30] = returnAddress;
            cpu.state_.nzcv = 0xb0000000;
        };
        const auto warm = [&](uint64_t pc) {
            for (unsigned iteration = 0; iteration < 5; ++iteration) {
                reset(pc);
                for (unsigned count = 0; cpu.state_.pc != returnAddress; ++count) {
                    require(count < 8, "warmup did not return");
                    cpu.runBlock();
                }
            }
            require(bool(cpu.findBlock(pc).native), "warmup did not compile block");
        };
        warm(base + 64);
        // LSE atomics take the shared lease by design: a LOCK exchange needs
        // no reservation state, so the block must chain instead of parking
        // on the exclusive dispatcher.
        require(!cpu.findBlock(base + 64).native.requiresExclusive(),
                "LSE atomic still demands an exclusive lease");
        warm(base);
        value = 17;
        reset(base);
        cpu.runNative(cpu.findBlock(base));
        require(cpu.state_.pc == returnAddress && value == 29 && cpu.state_.x[2] == 17,
                "shared-lease atomic did not chain and complete");
        require(cpu.state_.nzcv == 0xb0000000, "guest NZCV changed");
        warm(base + 128);
        warm(base + 4);
        reset(base + 4);
        cpu.state_.x[3] = 40;
        cpu.runNative(cpu.findBlock(base + 4));
        require(cpu.state_.pc == returnAddress && cpu.state_.x[3] == 41,
                "ordinary native edge lost direct dispatch");
        loopExitEdges();
        patchStaticJump();
        indirectStaticJumpWithoutDualMapping();
        fusedFlagsAtNativeExit();
        invalidationEdges();
        invalidateSpanningDataRanges();
        sharedInterpreterLease();
        carryArithmetic();
        directHostCalls();
        vectorLaneTransfers();
        indexedVectorMultiply();
        vectorMinMaxAcrossLanes();
        bitfieldMerge();
        vectorBitSelect();
        scalarImmediatesAndExtract();
        floatingAbsoluteDifferenceAndConversion();
        authenticatedNativeEdges();
        signalAtHostCallBoundary();
        const auto [shiftChecks, nativeShiftChecks] = variableVectorShifts();
        std::printf("{\"lse_shared_lease_chained\":true,\"atomic_completed\":true,"
                  "\"ordinary_direct_edge_completed\":true,\"guest_NZCV_preserved\":true,"
                  "\"data_invalidation_retained_edges\":true,\"code_invalidation_stopped_stale_edges\":true,"
                  "\"surviving_edges_recovered\":true,\"static_edge_survived_hash_collision\":true,"
                  "\"shared_execution_did_not_publish\":true,\"cache_reset_recovered\":true,"
                  "\"executable_mapping_reuse_recovered\":true,\"bounded_memory_calls_chained\":true,"
                  "\"mutex_calls_chained_with_checked_fallback\":true,"
                  "\"native_carry_arithmetic_exact\":true,"
                  "\"vector_lane_transfers_and_prefetch_chained\":true,"
                  "\"indexed_vector_multiply_exact\":true,\"bitfield_merge_exact\":true,"
                  "\"vector_bit_selection_exact\":true,\"scalar_immediates_and_extract_exact\":true,"
                  "\"floating_absolute_difference_and_conversion_exact\":true,"
                  "\"native_authenticated_edges_checked\":true,\"variable_simd_shift_cases\":%u,"
                  "\"native_rounded_simd_shift_cases\":%u,\"host_call_signal_pc_checked\":true}\n",
                  shiftChecks, nativeShiftChecks);
        return 0;
    } catch (const std::exception &failure) {
        std::fprintf(stderr, "%s\n", failure.what());
        return 1;
    }
}
